-- creates: public_schedule_rebuild_run(text), warm_public_schedules(), rebuild_dirty_public_schedules(), public_schedule_alarm_record_run(uuid, boolean, int, text, text, timestamptz), sweep_public_schedule_alarm(), plan_change_eligible(uuid), plan_rescue_kind(uuid), plan_change_cancel_bookings_run(uuid, date, date), plan_change_shift_period_run(uuid, int), plan_change_run(uuid, text, jsonb, text), member_plan_change(uuid, text, jsonb), staff_plan_change(uuid, text, jsonb), member_plan_change_options(uuid), staff_plan_changes(uuid), plan_change_sweep_run(), unfreeze_membership_run(uuid)
-- re-issues: public_schedule(text, integer), tg_public_schedule_bust(), sweep_membership_expiring(), advance_membership_period_run(uuid), sweep_membership_periods(), member_activity(uuid, date, date), unfreeze_membership(uuid)
--
-- Step 15: Decision 123 (the public schedule never fails for a visitor) and
-- Decision 124 (members change, cancel or freeze a recurring membership).
--
-- Re-issued byte-faithfully from their TRUE newest definitions, each with one
-- addition (create or replace keeps every ACL):
--   public_schedule                20260833820000  + offset 0 on the chip lateral, so occurrence_seats_held
--                                                  runs once per class, not twice (the perf suite caught it)
--   tg_public_schedule_bust        20260833770000  + marks the studio for the 10-second rebuild
--   sweep_membership_expiring      20260832610000  + no reminder after a cancel or switch, or while frozen
--   advance_membership_period_run  20260832340000  + a rescue's free class lands after the reset
--   sweep_membership_periods       20260833830000  + runs plan_change_sweep_run first
--   member_activity                20260833800000  + a plan_change Journey arm (membership_events)
--   unfreeze_membership            20260832150000  split into unfreeze_membership_run (body) + thin guarded wrapper
-- No new anon function: anon stays EXACTLY FIFTEEN.

-- =============================================================================
-- DECISION 123: the public schedule never fails for a visitor
-- =============================================================================

-- Studios whose cache a 22 (g) change cleared, waiting for the 10-second job.
create table if not exists public_schedule_dirty (
  slug      text primary key,
  marked_at timestamptz not null default now()
);
alter table public_schedule_dirty enable row level security;
revoke all on public_schedule_dirty from anon, authenticated;

-- The alarm's state, one row per studio.
create table if not exists public_schedule_health (
  studio_id       uuid primary key references studios(id) on delete cascade,
  failing         boolean not null default false,
  failing_since   timestamptz,
  last_alert_at   timestamptz,
  last_checked_at timestamptz,
  last_ms         int,
  last_error      text,
  last_mode       text
);
alter table public_schedule_health enable row level security;
revoke all on public_schedule_health from anon, authenticated;
drop policy if exists public_schedule_health_manager_read on public_schedule_health;
create policy public_schedule_health_manager_read on public_schedule_health
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
grant select on public_schedule_health to authenticated;

-- HTTP probes in flight (pg_net is asynchronous: sent on one pass, read on the next).
create table if not exists public_schedule_probes (
  id         bigserial primary key,
  studio_id  uuid not null references studios(id) on delete cascade,
  request_id bigint not null,
  sent_at    timestamptz not null default now(),
  done       boolean not null default false
);
alter table public_schedule_probes enable row level security;
revoke all on public_schedule_probes from anon, authenticated;

-- One studio's cache rebuilt now, as the owner (no anon time limit). Delete and
-- build in one transaction, so a visitor keeps reading the old copy until the
-- new one commits.
create or replace function public_schedule_rebuild_run(p_slug text)
returns boolean
language plpgsql security definer set search_path = public as $$
begin
  delete from public_schedule_cache where slug = p_slug;
  perform public_schedule(p_slug, null);
  return true;
end $$;
revoke execute on function public_schedule_rebuild_run(text) from public, anon, authenticated;
grant  execute on function public_schedule_rebuild_run(text) to service_role;

-- Every 4 minutes: every active studio, before the 5-minute expiry.
create or replace function warm_public_schedules()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; f int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for r in select slug from studios where status = 'active' order by slug loop
    begin
      perform public_schedule_rebuild_run(r.slug);
      n := n + 1;
    exception when others then
      f := f + 1;
    end;
  end loop;
  delete from public_schedule_dirty d
   where exists (select 1 from studios s where s.slug = d.slug and s.status = 'active');
  return jsonb_build_object('rebuilt', n, 'failed', f);
end $$;
revoke execute on function warm_public_schedules() from public, anon, authenticated;
grant  execute on function warm_public_schedules() to service_role;

-- Every 10 seconds: the studios a change just cleared.
create or replace function rebuild_dirty_public_schedules()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for r in delete from public_schedule_dirty returning slug loop
    begin
      if exists (select 1 from studios where slug = r.slug and status = 'active') then
        perform public_schedule_rebuild_run(r.slug);
        n := n + 1;
      end if;
    exception when others then
      null;
    end;
  end loop;
  return jsonb_build_object('rebuilt', n);
end $$;
revoke execute on function rebuild_dirty_public_schedules() from public, anon, authenticated;
grant  execute on function rebuild_dirty_public_schedules() to service_role;

-- The alarm's state machine for one studio and one check. Separate from the
-- probe so the once-an-hour and recovery rules are testable without HTTP.
create or replace function public_schedule_alarm_record_run(
  p_studio_id uuid, p_ok boolean, p_ms int, p_error text, p_mode text, p_now timestamptz default now()
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  h public_schedule_health%rowtype;
  v_fail boolean := not coalesce(p_ok, false) or coalesce(p_ms, 0) > 2000;
  v_owner uuid; v_name text; v_sent text := null;
  v_problem text;
begin
  insert into public_schedule_health (studio_id) values (p_studio_id)
  on conflict (studio_id) do nothing;
  select * into h from public_schedule_health where studio_id = p_studio_id for update;

  select ss.user_id into v_owner from studio_staff ss
   where ss.studio_id = p_studio_id and ss.role = 'owner' and ss.status = 'active'
     and ss.user_id is not null
   order by ss.created_at limit 1;
  select name into v_name from studios where id = p_studio_id;
  v_problem := case when not coalesce(p_ok, false)
                    then coalesce(nullif(p_error, ''), 'it did not load')
                    else 'it took ' || round(coalesce(p_ms, 0) / 1000.0, 1) || ' seconds to load' end;

  if v_fail then
    if not h.failing then
      h.failing := true; h.failing_since := p_now;
    end if;
    if h.last_alert_at is null or h.last_alert_at <= p_now - interval '1 hour' then
      if v_owner is not null then
        perform queue_shift_notice(p_studio_id, v_owner, 'public_schedule_alert',
          jsonb_build_object('studio_name', v_name, 'problem', v_problem,
                             'since', fmt_clock_s(h.failing_since, p_studio_id)),
          'public_schedule_alert:' || p_studio_id::text || ':' || extract(epoch from p_now)::bigint);
      end if;
      h.last_alert_at := p_now; v_sent := 'alert';
    end if;
  elsif h.failing then
    if v_owner is not null then
      perform queue_shift_notice(p_studio_id, v_owner, 'public_schedule_recovered',
        jsonb_build_object('studio_name', v_name),
        'public_schedule_recovered:' || p_studio_id::text || ':' || extract(epoch from p_now)::bigint);
    end if;
    h.failing := false; h.failing_since := null; h.last_alert_at := null; v_sent := 'recovered';
  end if;

  update public_schedule_health
     set failing = h.failing, failing_since = h.failing_since, last_alert_at = h.last_alert_at,
         last_checked_at = p_now, last_ms = p_ms, last_error = case when v_fail then v_problem end,
         last_mode = p_mode
   where studio_id = p_studio_id;
  return jsonb_build_object('failing', h.failing, 'sent', v_sent);
end $$;
revoke execute on function public_schedule_alarm_record_run(uuid, boolean, int, text, text, timestamptz) from public, anon, authenticated;
grant  execute on function public_schedule_alarm_record_run(uuid, boolean, int, text, text, timestamptz) to service_role;

-- Every 15 minutes. Over HTTP with the publishable key when notification_config
-- carries public_api_url and public_api_key; otherwise it calls public_schedule
-- in the database (same function, checks anon may call it) and says so.
create or replace function sweep_public_schedule_alarm()
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  r record; v_url text; v_key text; v_req bigint; v_t0 timestamptz; v_ms int;
  n_sent int := 0; n_read int := 0; n_sql int := 0;
  v_status int; v_err text; v_timed boolean; v_created timestamptz;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  select nullif(btrim(value), '') into v_url from notification_config where key = 'public_api_url';
  select nullif(btrim(value), '') into v_key from notification_config where key = 'public_api_key';

  -- 1. Read the answers to the last pass's probes.
  for r in select p.* from public_schedule_probes p where not p.done order by p.id loop
    v_status := null; v_err := null; v_timed := null; v_created := null;
    begin
      execute 'select status_code, error_msg, timed_out, created from net._http_response where id = $1'
        into v_status, v_err, v_timed, v_created using r.request_id;
    exception when others then
      v_err := 'response table unreadable';
    end;
    if v_created is not null or v_err is not null then
      v_ms := case when v_created is not null
                   then greatest(0, (extract(epoch from (v_created - r.sent_at)) * 1000)::int) end;
      perform public_schedule_alarm_record_run(r.studio_id,
        v_status = 200 and not coalesce(v_timed, false) and v_err is null, v_ms,
        case when coalesce(v_timed, false) then 'it timed out'
             when v_err is not null then v_err
             when v_status <> 200 then 'it answered HTTP ' || v_status end, 'http');
      update public_schedule_probes set done = true where id = r.id;
      n_read := n_read + 1;
    elsif r.sent_at < now() - interval '2 minutes' then
      perform public_schedule_alarm_record_run(r.studio_id, false, null, 'no answer', 'http');
      update public_schedule_probes set done = true where id = r.id;
      n_read := n_read + 1;
    end if;
  end loop;
  delete from public_schedule_probes where done and sent_at < now() - interval '1 day';

  -- 2. Ask again.
  for r in select id, slug from studios where status = 'active' order by slug loop
    if v_url is not null and v_key is not null then
      begin
        v_req := net.http_post(
          url := rtrim(v_url, '/') || '/rest/v1/rpc/public_schedule',
          body := jsonb_build_object('p_slug', r.slug),
          headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', v_key),
          timeout_milliseconds := 5000);
        insert into public_schedule_probes (studio_id, request_id) values (r.id, v_req);
        n_sent := n_sent + 1;
      exception when others then
        perform public_schedule_alarm_record_run(r.id, false, null, 'the check could not be sent', 'http');
      end;
    else
      begin
        if not has_function_privilege('anon', 'public_schedule(text, integer)', 'execute') then
          raise exception 'visitors cannot call it';
        end if;
        v_t0 := clock_timestamp();
        perform public_schedule(r.slug, null);
        v_ms := (extract(epoch from (clock_timestamp() - v_t0)) * 1000)::int;
        perform public_schedule_alarm_record_run(r.id, true, v_ms, null, 'sql');
      exception when others then
        perform public_schedule_alarm_record_run(r.id, false, null, sqlerrm, 'sql');
      end;
      n_sql := n_sql + 1;
    end if;
  end loop;
  return jsonb_build_object('sent', n_sent, 'read', n_read, 'checked_in_db', n_sql);
end $$;
revoke execute on function sweep_public_schedule_alarm() from public, anon, authenticated;
grant  execute on function sweep_public_schedule_alarm() to service_role;

insert into notification_templates (key, subject, text_body, html_body, note) values
('public_schedule_alert', 'Your website schedule is not loading',
 E'Hi,\n\nThe class schedule on {studio_name}''s website is having trouble: {problem}. It started at {since}.\n\nVisitors still see the last schedule their device loaded, and we keep checking every 15 minutes. You will get one email an hour while it lasts, and one when it is back to normal.\n\n{studio_name}',
 '<p>Hi,</p>
<p>The class schedule on {studio_name}''s website is having trouble: {problem}. It started at {since}.</p>
<p>Visitors still see the last schedule their device loaded, and we keep checking every 15 minutes. You will get one email an hour while it lasts, and one when it is back to normal.</p>
<p>{studio_name}</p>', 'Decision 123'),
('public_schedule_recovered', 'Your website schedule is back to normal',
 E'Hi,\n\nThe class schedule on {studio_name}''s website is loading normally again.\n\n{studio_name}',
 '<p>Hi,</p>
<p>The class schedule on {studio_name}''s website is loading normally again.</p>
<p>{studio_name}</p>', 'Decision 123')
on conflict (key) do nothing;

-- The jobs.
do $$
begin
  perform cron.unschedule(jobid) from cron.job
   where jobname in ('studiior-public-schedule-warm', 'studiior-public-schedule-dirty',
                     'studiior-public-schedule-alarm');
  perform cron.schedule('studiior-public-schedule-warm', '*/4 * * * *',
                        'select warm_public_schedules()');
  perform cron.schedule('studiior-public-schedule-dirty', '10 seconds',
                        'select rebuild_dirty_public_schedules()');
  perform cron.schedule('studiior-public-schedule-alarm', '*/15 * * * *',
                        'select sweep_public_schedule_alarm()');
end $$;

-- ---- Decision 123 (3) re-issue: one occurrence_seats_held per class ----------
CREATE OR REPLACE FUNCTION public.public_schedule(p_slug text, p_days integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio   studios%rowtype;
  v_tz       text;
  v_window   int;
  v_days     int;
  v_from     timestamptz;
  v_to       timestamptz;
  v_cached   jsonb;
  v_payload  jsonb;
  v_classes  jsonb;
  v_state    text;
  v_next_pub timestamptz;
  v_next_any timestamptz;
  v_next_from text;
  v_limit    int := 40;   -- the fallback's "next N classes" cap (bounded for anon)
  v_name_mode text;
  v_fmt text;
  v_guar boolean;         -- 22c: does the studio run guarantees (drives the embed tint)
  v_gift boolean;
  v_priv boolean;         -- 116(c): the embed links to the private sessions page         -- 110(a): the embed links to the gift page when gift cards are on
begin
  select * into v_studio from studios where slug = lower(p_slug) and status = 'active';
  if not found then
    return jsonb_build_object('found', false);
  end if;
  v_tz := v_studio.timezone;

  select coalesce(booking_window_days, 30) into v_window
    from studio_settings where studio_id = v_studio.id;
  v_window := coalesce(v_window, 30);
  select coalesce(public_instructor_name, 'first') into v_name_mode
    from studio_settings where studio_id = v_studio.id;
  v_name_mode := coalesce(v_name_mode, 'first');
  select coalesce(time_format, '24h') into v_fmt
    from studio_settings where studio_id = v_studio.id;
  v_fmt := coalesce(v_fmt, '24h');
  select coalesce(guarantees_enabled, false) into v_guar
    from studio_settings where studio_id = v_studio.id;
  v_guar := coalesce(v_guar, false);
  select coalesce(gift_enabled, false) into v_gift
    from studio_settings where studio_id = v_studio.id;
  v_gift := coalesce(v_gift, false);
  select coalesce(private_sessions_enabled, false) into v_priv
    from studio_settings where studio_id = v_studio.id;
  v_priv := coalesce(v_priv, false);
  v_days := least(greatest(coalesce(p_days, v_window), 1), v_window);

  select payload into v_cached
    from public_schedule_cache
   where slug = v_studio.slug and days = v_days
     and computed_at > now() - interval '5 minutes';
  if v_cached is not null then
    return v_cached;
  end if;

  v_from := (date_trunc('day', now() at time zone v_tz)) at time zone v_tz;
  v_to   := (date_trunc('day', now() at time zone v_tz) + make_interval(days => v_days)) at time zone v_tz;

  if exists (
    select 1 from class_occurrences o
     where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
       and o.starts_at >= v_from and o.starts_at < v_to
       and month_published(v_studio.id, o.starts_at)
       and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id))
  ) then
    v_state := 'in_window';
  else
    select min(o.starts_at) into v_next_pub
      from class_occurrences o
     where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
       and o.starts_at >= v_to
       and month_published(v_studio.id, o.starts_at)
       and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id));
    if v_next_pub is not null then
      v_state    := 'upcoming';
      v_next_from := to_char(v_next_pub at time zone v_tz, 'YYYY-MM-DD');
    else
      select min(o.starts_at) into v_next_any
        from class_occurrences o
       where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
         and o.starts_at >= v_from;
      if v_next_any is not null then
        v_state    := 'unpublished';
        v_next_from := to_char(v_next_any at time zone v_tz, 'YYYY-MM-DD');
      else
        v_state := 'empty';
      end if;
    end if;
  end if;

  if v_state in ('in_window', 'upcoming') then
    select coalesce(jsonb_agg(c order by c.starts_at), '[]'::jsonb) into v_classes
    from (
      select
        o.id,
        to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD')            as date,
        to_char(o.starts_at at time zone v_tz, 'HH24:MI')              as time,
        o.starts_at,
        ct.duration_minutes,
        ct.name                                                        as class_name,
        ct.description,
        ct.color,
        -- Decision 22(c): the effective tier, resolved the same way the member
        -- Book tab and occurrence_guarantee_run do (occurrence first, then the
        -- series, then core). The embed draws core and always with the tint and
        -- the "Always runs" chip; flex is plain.
        case when not v_guar then null
          else case
            when o.guarantee_tier is not null then o.guarantee_tier::text
            when o.flex then 'flex'
            when cs.guarantee_tier is not null then cs.guarantee_tier::text
            when cs.flex then 'flex'
            else 'core'
          end
        end                                                            as tier,
        case when o.instructor_id is null then null
             when v_name_mode = 'full' then i.display_name
             else split_part(i.display_name, ' ', 1) end              as instructor_first_name,
        i.avatar_url                                                   as instructor_avatar_url,
        r.name                                                         as room,
        o.capacity,
        greatest(o.capacity - o.booked_count, 0)                       as spaces_left,
        -- Decision 22(f): the flex state for the chip (null when not flex).
        case when (fs ->> 'flex')::boolean then (fs ->> 'paid_count')::int end       as paid_count,
        case when (fs ->> 'flex')::boolean then (fs ->> 'min_bookings')::int end     as min_bookings,
        case when (fs ->> 'flex')::boolean then (fs ->> 'reached_minimum')::boolean end as reached_minimum,
        case when (fs ->> 'flex')::boolean then (fs ->> 'committed')::boolean end    as committed,
        coalesce((fs ->> 'flex')::boolean, false)                     as flex,
        (o.booked_count >= o.capacity)                                 as full,
        -- Decision 22 (h): the member chip, the same words and tone the app
        -- draws (lib/flex-state.mjs memberClassChip, mirrored by member_chip).
        chx.chip ->> 'label'                                           as chip,
        chx.chip ->> 'tone'                                            as chip_tone,
        'https://' || v_studio.slug || '.studiior.app/class/' || o.id  as book_url
      from class_occurrences o
      join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join instructors i on i.id = o.instructor_id
      left join rooms r on r.id = o.room_id
      cross join lateral (select occurrence_flex_state_run(o.id) as fs offset 0) fsx
      cross join lateral (select member_chip(
          case when (fs ->> 'flex')::boolean then 'flex'
               when not v_guar then null
               else case
                 when o.guarantee_tier is not null then o.guarantee_tier::text
                 when o.flex then 'flex'
                 when cs.guarantee_tier is not null then cs.guarantee_tier::text
                 when cs.flex then 'flex'
                 else 'core'
               end
          end,
          coalesce((fs ->> 'paid_count')::int, 0),
          coalesce((fs ->> 'min_bookings')::int, 0),
          coalesce((fs ->> 'reached_minimum')::boolean, false),
          coalesce((fs ->> 'committed')::boolean, false),
          greatest(o.capacity - o.booked_count - occurrence_seats_held(o.id, null), 0)) as chip offset 0) chx
      where o.studio_id = v_studio.id
        and o.status = 'scheduled' and not o.hidden_from_members
        and o.starts_at >= v_from
        and (v_state = 'upcoming' or o.starts_at < v_to)
        and month_published(v_studio.id, o.starts_at)
        and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id))
      order by o.starts_at
      limit case when v_state = 'upcoming' then v_limit else null end
    ) c;
  else
    v_classes := '[]'::jsonb;
  end if;

  v_payload := jsonb_build_object(
    'found', true,
    'state', v_state,
    'next_from', v_next_from,
    'window_days', v_days,
    'generated_at', now(),
    'studio', jsonb_build_object(
      'name',               v_studio.name,
      'slug',               v_studio.slug,
      'timezone',           v_tz,
      'accent_color',       v_studio.accent_color,
      'theme_preset',       v_studio.theme_preset,
      'logo_url',           v_studio.logo_url,
      'app_origin',         'https://' || v_studio.slug || '.studiior.app',
      'time_format',        v_fmt,
      'guarantees_enabled', v_guar,
      'gift_enabled',       v_gift,
      'gift_url',           case when v_gift then 'https://' || v_studio.slug || '.studiior.app/gift' end,
      'private_enabled',    v_priv,
      'private_url',        case when v_priv then 'https://' || v_studio.slug || '.studiior.app/book/private' end
    ),
    'classes', v_classes
  );

  insert into public_schedule_cache (slug, days, payload, computed_at)
  values (v_studio.slug, v_days, v_payload, now())
  on conflict (slug, days) do update
    set payload = excluded.payload, computed_at = excluded.computed_at;

  return v_payload;
end $function$;


revoke execute on function public_schedule(text, integer) from public;
grant  execute on function public_schedule(text, integer) to anon, authenticated, service_role;
delete from public_schedule_cache;

-- ---- Decision 123 re-issue: the 22 (g) trigger also marks the studio ----------
create or replace function tg_public_schedule_bust()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_studio uuid;
begin
  if tg_op = 'DELETE' then v_studio := old.studio_id; else v_studio := new.studio_id; end if;
  delete from public_schedule_cache c
   using studios s where s.id = v_studio and c.slug = s.slug;
  -- Decision 123: mark the studio so the 10-second job rebuilds it at once,
  -- rather than leaving the next visitor to build it cold.
  insert into public_schedule_dirty (slug)
  select s.slug from studios s where s.id = v_studio
  on conflict (slug) do update set marked_at = now();
  return null;
end $$;


-- =============================================================================
-- DECISION 124: members change, cancel or freeze a recurring membership
-- =============================================================================

alter table memberships
  add column if not exists cancel_at_period_end boolean not null default false,
  add column if not exists cancel_reason text,
  add column if not exists cancel_requested_at timestamptz,
  -- No foreign key on purpose: a second memberships -> membership_plans FK makes
  -- every PostgREST embed of membership_plans from memberships ambiguous.
  -- plan_change_run checks the plan (same studio, active, the right type).
  add column if not exists switch_to_plan_id uuid,
  add column if not exists switch_requested_at timestamptz,
  add column if not exists rescue_shown_at timestamptz,
  add column if not exists rescue_free_class_pending boolean not null default false,
  add column if not exists freeze_by_member boolean not null default false,
  add column if not exists member_freeze_last_start date;

alter table membership_plans
  add column if not exists rescue_offer text not null default 'free_class';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'membership_plans_rescue_offer_check') then
    alter table membership_plans add constraint membership_plans_rescue_offer_check
      check (rescue_offer in ('freeze', 'free_class'));
  end if;
end $$;

-- Founding Unlimited offers a freeze instead of a free class.
update membership_plans mp set rescue_offer = 'freeze'
  from studios s
 where s.id = mp.studio_id and s.slug = 'reformcollective'
   and mp.type = 'recurring' and mp.name ilike 'Founding Unlimited%';

-- A membership this can apply to: recurring, paid each period, never
-- complimentary or a private pack.
create or replace function plan_change_eligible(p_membership_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((
    select pl.type = 'recurring'
       and not coalesce(ms.complimentary, false)
       and not coalesce(pl.private_pack, false)
       and ms.status in ('active', 'past_due', 'frozen')
      from memberships ms join membership_plans pl on pl.id = ms.plan_id
     where ms.id = p_membership_id), false)
$$;
revoke execute on function plan_change_eligible(uuid) from public, anon, authenticated;
grant  execute on function plan_change_eligible(uuid) to service_role;

-- The rescue a plan offers: freeze, free_class or none.
create or replace function plan_rescue_kind(p_plan_id uuid)
returns text
language sql stable security definer set search_path = public as $$
  select case
    when coalesce(pl.rescue_offer, 'free_class') = 'freeze' and coalesce(pl.freeze_allowed, false) then 'freeze'
    when pl.credits_per_period is null then
      case when coalesce(pl.freeze_allowed, false) then 'freeze' else 'none' end
    else 'free_class' end
    from membership_plans pl where pl.id = p_plan_id
$$;
revoke execute on function plan_rescue_kind(uuid) from public, anon, authenticated;
grant  execute on function plan_rescue_kind(uuid) to service_role;

-- Cancels this membership's classes on studio-local days [p_from, p_to] on time,
-- credit back (free_cancel_until, the delete_member_run shape). p_to null = open.
create or replace function plan_change_cancel_bookings_run(p_membership_id uuid, p_from date, p_to date)
returns int
language plpgsql security definer set search_path = public as $$
declare b record; n int := 0; v_tz text;
begin
  select s.timezone into v_tz from memberships ms join studios s on s.id = ms.studio_id
   where ms.id = p_membership_id;
  for b in
    select bk.id from bookings bk join class_occurrences o on o.id = bk.occurrence_id
     where bk.membership_id = p_membership_id
       and bk.status in ('booked', 'waitlisted', 'pending_payment')
       and o.starts_at > now()
       and (o.starts_at at time zone v_tz)::date >= p_from
       and (p_to is null or (o.starts_at at time zone v_tz)::date <= p_to)
  loop
    update bookings set free_cancel_until = now() + interval '1 hour' where id = b.id;
    perform cancel_booking(b.id);
    n := n + 1;
  end loop;
  return n;
end $$;
revoke execute on function plan_change_cancel_bookings_run(uuid, date, date) from public, anon, authenticated;
grant  execute on function plan_change_cancel_bookings_run(uuid, date, date) to service_role;

-- Moves the period end and renewal date together by p_days (studio-local days,
-- so a clock change never moves the hour).
create or replace function plan_change_shift_period_run(p_membership_id uuid, p_days int)
returns void
language plpgsql security definer set search_path = public as $$
declare v_tz text;
begin
  if coalesce(p_days, 0) = 0 then return; end if;
  select s.timezone into v_tz from memberships ms join studios s on s.id = ms.studio_id
   where ms.id = p_membership_id;
  update memberships
     set current_period_end = case when current_period_end is null then null
           else ((current_period_end at time zone v_tz) + make_interval(days => p_days)) at time zone v_tz end,
         renews_on = case when renews_on is null then null else renews_on + p_days end,
         updated_at = now()
   where id = p_membership_id;
end $$;
revoke execute on function plan_change_shift_period_run(uuid, int) from public, anon, authenticated;
grant  execute on function plan_change_shift_period_run(uuid, int) to service_role;

-- THE ONE IMPLEMENTATION. The member and staff wrappers check who may act and
-- delegate here. Refusals are reasons, never raises.
create or replace function plan_change_run(
  p_membership_id uuid, p_action text, p_args jsonb, p_actor text
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  ms memberships%rowtype; pl membership_plans%rowtype; np membership_plans%rowtype;
  v_tz text; v_today date; v_end date; v_url text; v_args jsonb := coalesce(p_args, '{}'::jsonb);
  v_reason text; v_start date; v_ret date; v_len int; v_max int; v_old_ret date; v_delta int;
  v_old_renew date; v_n int := 0; v_prev date; v_long text;
  v_actor_name text := case when p_actor = 'staff' then 'the studio' else 'you' end;
begin
  select * into ms from memberships where id = p_membership_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_membership'); end if;
  select * into pl from membership_plans where id = ms.plan_id;
  select timezone into v_tz from studios where id = ms.studio_id;
  v_today := (now() at time zone v_tz)::date;
  v_end := coalesce(ms.renews_on, (ms.current_period_end at time zone v_tz)::date);
  v_url := member_portal_url(ms.studio_id, '/account/plan');
  v_reason := nullif(btrim(coalesce(v_args->>'reason', '')), '');
  v_long := 'FMDD FMMonth YYYY';

  if not plan_change_eligible(p_membership_id) then
    return jsonb_build_object('ok', false, 'reason', 'not_eligible');
  end if;

  if p_action = 'cancel' then
    if ms.cancel_at_period_end then return jsonb_build_object('ok', false, 'reason', 'already_cancelling'); end if;
    if v_end is null then return jsonb_build_object('ok', false, 'reason', 'no_period'); end if;
    update memberships
       set cancel_at_period_end = true, cancel_reason = v_reason, cancel_requested_at = now(),
           switch_to_plan_id = null, switch_requested_at = null, updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_cancel_requested', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Asked to stop ' || pl.name || ' on ' || to_char(v_end, v_long),
                               'reason', v_reason, 'ends_on', v_end, 'by', p_actor));
    perform queue_notification(ms.studio_id, ms.member_id, 'plan_cancel_confirmed',
      jsonb_build_object('plan_name', pl.name, 'end_date', to_char(v_end, v_long), 'plan_url', v_url),
      'plan_cancel_confirmed:' || ms.id::text || ':' || extract(epoch from now())::bigint);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.cancel_requested', 'memberships', ms.id,
            jsonb_build_object('cancel_at_period_end', false),
            jsonb_build_object('cancel_at_period_end', true, 'reason', v_reason, 'ends_on', v_end, 'by', p_actor));
    return jsonb_build_object('ok', true, 'ends_on', v_end);

  elsif p_action = 'undo_cancel' then
    if not ms.cancel_at_period_end then return jsonb_build_object('ok', false, 'reason', 'not_cancelling'); end if;
    update memberships set cancel_at_period_end = false, cancel_reason = null, cancel_requested_at = null,
           updated_at = now() where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_cancel_undone', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Kept ' || pl.name || case when p_actor = 'staff' then ', undone by the studio' else '' end, 'by', p_actor));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.cancel_undone', 'memberships', ms.id,
            jsonb_build_object('cancel_at_period_end', true, 'reason', ms.cancel_reason),
            jsonb_build_object('cancel_at_period_end', false, 'by', p_actor));
    return jsonb_build_object('ok', true);

  elsif p_action = 'switch' then
    select * into np from membership_plans where id = nullif(v_args->>'plan_id', '')::uuid;
    if not found or np.studio_id <> ms.studio_id or np.status <> 'active'
       or np.type not in ('recurring', 'class_pack') or coalesce(np.private_pack, false)
       or np.id = ms.plan_id or (p_actor = 'member' and np.visibility <> 'public') then
      return jsonb_build_object('ok', false, 'reason', 'plan_not_available');
    end if;
    if v_end is null then return jsonb_build_object('ok', false, 'reason', 'no_period'); end if;
    update memberships
       set switch_to_plan_id = np.id, switch_requested_at = now(),
           cancel_at_period_end = false, cancel_reason = v_reason, cancel_requested_at = null,
           updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_switch_requested', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Switching from ' || pl.name || ' to ' || np.name || ' on ' || to_char(v_end, v_long),
                               'reason', v_reason, 'plan_id', np.id, 'starts_on', v_end, 'by', p_actor));
    perform queue_notification(ms.studio_id, ms.member_id, 'plan_switch_confirmed',
      jsonb_build_object('plan_name', pl.name, 'new_plan_name', np.name,
                         'start_date', to_char(v_end, v_long), 'plan_url', v_url),
      'plan_switch_confirmed:' || ms.id::text || ':' || extract(epoch from now())::bigint);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.switch_requested', 'memberships', ms.id,
            jsonb_build_object('switch_to_plan_id', ms.switch_to_plan_id),
            jsonb_build_object('switch_to_plan_id', np.id, 'starts_on', v_end, 'reason', v_reason, 'by', p_actor));
    return jsonb_build_object('ok', true, 'starts_on', v_end, 'plan_name', np.name);

  elsif p_action = 'undo_switch' then
    if ms.switch_to_plan_id is null then return jsonb_build_object('ok', false, 'reason', 'not_switching'); end if;
    update memberships set switch_to_plan_id = null, switch_requested_at = null, cancel_reason = null,
           updated_at = now() where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_switch_undone', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Kept ' || pl.name || ', switch called off'
                               || case when p_actor = 'staff' then ' by the studio' else '' end, 'by', p_actor));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.switch_undone', 'memberships', ms.id,
            jsonb_build_object('switch_to_plan_id', ms.switch_to_plan_id),
            jsonb_build_object('switch_to_plan_id', null, 'by', p_actor));
    return jsonb_build_object('ok', true);

  elsif p_action = 'rescue_seen' then
    if ms.rescue_shown_at is not null then
      return jsonb_build_object('ok', true, 'show', false, 'offer', plan_rescue_kind(pl.id));
    end if;
    update memberships set rescue_shown_at = now() where id = ms.id;
    return jsonb_build_object('ok', true, 'show', plan_rescue_kind(pl.id) <> 'none',
                              'offer', plan_rescue_kind(pl.id));

  elsif p_action = 'rescue_free_class' then
    if plan_rescue_kind(pl.id) <> 'free_class' then
      return jsonb_build_object('ok', false, 'reason', 'no_free_class_offer');
    end if;
    if ms.rescue_free_class_pending then return jsonb_build_object('ok', false, 'reason', 'already_accepted'); end if;
    update memberships set rescue_free_class_pending = true, cancel_at_period_end = false,
           cancel_reason = null, cancel_requested_at = null, updated_at = now() where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_rescue_accepted', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Kept ' || pl.name || ', a free class added to the next ' || coalesce(pl.billing_interval::text, 'period'),
                               'offer', 'free_class', 'reason', v_reason));
    perform queue_notification(ms.studio_id, ms.member_id, 'rescue_accepted',
      jsonb_build_object('plan_name', pl.name, 'period', coalesce(pl.billing_interval::text, 'period'),
                         'renews_on', to_char(v_end, v_long), 'plan_url', v_url),
      'rescue_accepted:' || ms.id::text);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.rescue_accepted', 'memberships', ms.id, null,
            jsonb_build_object('offer', 'free_class', 'reason', v_reason));
    return jsonb_build_object('ok', true);

  elsif p_action = 'freeze' then
    v_start := nullif(v_args->>'start', '')::date;
    v_ret := nullif(v_args->>'return', '')::date;
    v_max := coalesce(pl.max_freeze_days, 60);
    if not coalesce(pl.freeze_allowed, false) then return jsonb_build_object('ok', false, 'reason', 'freeze_not_allowed'); end if;
    if ms.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'not_active'); end if;
    if ms.cancel_at_period_end then return jsonb_build_object('ok', false, 'reason', 'cancelling'); end if;
    if ms.freeze_start is not null and ms.freeze_end is not null and ms.freeze_end >= v_today then
      return jsonb_build_object('ok', false, 'reason', 'already_frozen');
    end if;
    if v_start is null or v_start < v_today + 1 or v_start > v_today + 14 then
      return jsonb_build_object('ok', false, 'reason', 'start_window');
    end if;
    if v_ret is null or v_ret <= v_start then return jsonb_build_object('ok', false, 'reason', 'return_before_start'); end if;
    v_len := v_ret - v_start;
    if v_len > v_max then return jsonb_build_object('ok', false, 'reason', 'too_long', 'max_days', v_max); end if;
    if ms.member_freeze_last_start is not null and v_start < (ms.member_freeze_last_start + interval '6 months')::date then
      return jsonb_build_object('ok', false, 'reason', 'freeze_recent',
                                'next_on', (ms.member_freeze_last_start + interval '6 months')::date);
    end if;
    if v_end is null or v_start >= v_end then return jsonb_build_object('ok', false, 'reason', 'after_renewal'); end if;
    v_old_renew := v_end; v_prev := ms.member_freeze_last_start;
    update memberships
       set freeze_start = v_start, freeze_end = v_ret - 1, freeze_by_member = true,
           member_freeze_last_start = v_start, updated_at = now()
     where id = ms.id;
    perform plan_change_shift_period_run(ms.id, v_len);
    v_n := plan_change_cancel_bookings_run(ms.id, v_start, v_ret - 1);
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'member_frozen', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Froze ' || pl.name || ' from ' || to_char(v_start, v_long)
                                 || ' until ' || to_char(v_ret, v_long),
                               'start', v_start, 'return', v_ret, 'days', v_len,
                               'old_renews_on', v_old_renew, 'new_renews_on', v_old_renew + v_len,
                               'cancelled_bookings', v_n, 'prev_last_start', v_prev, 'by', p_actor));
    if coalesce((v_args->>'from_rescue')::boolean, false) then
      insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
      values (ms.studio_id, ms.id, 'plan_rescue_accepted', ms.status, ms.status, auth.uid(),
              jsonb_build_object('title', 'Froze instead of cancelling', 'offer', 'freeze', 'reason', v_reason));
    end if;
    perform queue_notification(ms.studio_id, ms.member_id, 'membership_frozen',
      jsonb_build_object('plan_name', pl.name, 'until', to_char(v_ret, v_long),
                         'start_date', to_char(v_start, v_long),
                         'renews_on', to_char(v_old_renew + v_len, v_long), 'plan_url', v_url),
      'membership_frozen:' || ms.id::text || ':' || v_ret::text);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.member_frozen', 'memberships', ms.id,
            jsonb_build_object('renews_on', v_old_renew),
            jsonb_build_object('start', v_start, 'return', v_ret, 'renews_on', v_old_renew + v_len, 'by', p_actor));
    return jsonb_build_object('ok', true, 'start', v_start, 'return', v_ret,
                              'old_renews_on', v_old_renew, 'new_renews_on', v_old_renew + v_len,
                              'cancelled_bookings', v_n);

  elsif p_action = 'change_return' then
    if not ms.freeze_by_member or ms.freeze_end is null or ms.freeze_end < v_today then
      return jsonb_build_object('ok', false, 'reason', 'not_frozen');
    end if;
    v_ret := nullif(v_args->>'return', '')::date;
    v_old_ret := ms.freeze_end + 1;
    v_max := coalesce(pl.max_freeze_days, 60);
    if v_ret is null or v_ret <= greatest(ms.freeze_start, v_today) then
      return jsonb_build_object('ok', false, 'reason', 'return_before_start');
    end if;
    if v_ret - ms.freeze_start > v_max then return jsonb_build_object('ok', false, 'reason', 'too_long', 'max_days', v_max); end if;
    v_delta := v_ret - v_old_ret;
    update memberships set freeze_end = v_ret - 1, updated_at = now() where id = ms.id;
    perform plan_change_shift_period_run(ms.id, v_delta);
    if v_delta > 0 then v_n := plan_change_cancel_bookings_run(ms.id, v_old_ret, v_ret - 1); end if;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'member_freeze_changed', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Changed the return date to ' || to_char(v_ret, v_long),
                               'old_return', v_old_ret, 'return', v_ret, 'by', p_actor));
    return jsonb_build_object('ok', true, 'return', v_ret, 'new_renews_on', v_end + v_delta, 'cancelled_bookings', v_n);

  elsif p_action = 'unfreeze' then
    if not ms.freeze_by_member or ms.freeze_end is null or ms.freeze_end < v_today then
      return jsonb_build_object('ok', false, 'reason', 'not_frozen');
    end if;
    v_old_ret := ms.freeze_end + 1;
    if v_today < ms.freeze_start then
      -- Called off before it started: the whole freeze comes back off the renewal.
      v_len := v_old_ret - ms.freeze_start;
      select (metadata->>'prev_last_start')::date into v_prev from membership_events
       where membership_id = ms.id and type = 'member_frozen' order by created_at desc limit 1;
      update memberships set freeze_start = null, freeze_end = null, freeze_by_member = false,
             member_freeze_last_start = v_prev, updated_at = now() where id = ms.id;
      perform plan_change_shift_period_run(ms.id, -v_len);
      insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
      values (ms.studio_id, ms.id, 'member_freeze_called_off', ms.status, ms.status, auth.uid(),
              jsonb_build_object('title', 'Called off the freeze' || case when p_actor = 'staff' then ', undone by the studio' else '' end, 'by', p_actor));
      return jsonb_build_object('ok', true, 'new_renews_on', v_end - v_len);
    end if;
    -- Back early: the renewal moves back by the days not used.
    v_delta := v_old_ret - v_today;
    update memberships
       set status = case when status = 'frozen' then 'active'::membership_status else status end,
           freeze_start = null, freeze_end = null, freeze_by_member = false,
           freeze_days_used = coalesce(freeze_days_used, 0) + (v_today - ms.freeze_start),
           updated_at = now()
     where id = ms.id;
    perform plan_change_shift_period_run(ms.id, -v_delta);
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'member_unfrozen', ms.status, 'active', auth.uid(),
            jsonb_build_object('title', 'Came back early from the freeze' || case when p_actor = 'staff' then ', by the studio' else '' end,
                               'frozen_days', v_today - ms.freeze_start, 'by', p_actor));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.member_unfrozen', 'memberships', ms.id,
            jsonb_build_object('return', v_old_ret), jsonb_build_object('back_on', v_today, 'by', p_actor));
    return jsonb_build_object('ok', true, 'new_renews_on', v_end - v_delta);
  end if;

  return jsonb_build_object('ok', false, 'reason', 'unknown_action');
end $$;
revoke execute on function plan_change_run(uuid, text, jsonb, text) from public, anon, authenticated;
grant  execute on function plan_change_run(uuid, text, jsonb, text) to service_role;

-- The member's own wrapper: their membership only.
create or replace function member_plan_change(p_membership_id uuid, p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from memberships ms join members m on m.id = ms.member_id
                  where ms.id = p_membership_id and m.user_id = auth.uid() and m.deleted_at is null) then
    raise exception 'that is not your membership' using errcode = 'PT403';
  end if;
  if p_action not in ('cancel','undo_cancel','switch','undo_switch','rescue_seen','rescue_free_class',
                      'freeze','change_return','unfreeze') then
    return jsonb_build_object('ok', false, 'reason', 'unknown_action');
  end if;
  return plan_change_run(p_membership_id, p_action, p_args, 'member');
end $$;
revoke execute on function member_plan_change(uuid, text, jsonb) from public, anon;
grant  execute on function member_plan_change(uuid, text, jsonb) to authenticated, service_role;

-- Staff undo for the member (manager-up).
create or replace function staff_plan_change(p_membership_id uuid, p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from memberships where id = p_membership_id;
  if v_studio is null then raise exception 'no such membership' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(v_studio), false) then
    raise exception 'undoing a member''s plan change is the owner''s or a manager''s to do' using errcode = 'PT403';
  end if;
  if p_action not in ('undo_cancel', 'undo_switch', 'unfreeze') then
    return jsonb_build_object('ok', false, 'reason', 'unknown_action');
  end if;
  return plan_change_run(p_membership_id, p_action, p_args, 'staff');
end $$;
revoke execute on function staff_plan_change(uuid, text, jsonb) from public, anon;
grant  execute on function staff_plan_change(uuid, text, jsonb) to authenticated, service_role;

-- What My plan needs to draw the change, cancel and freeze controls.
create or replace function member_plan_change_options(p_member_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  m members%rowtype; ms memberships%rowtype; pl membership_plans%rowtype; v_tz text; v_today date;
  v_end date; v_switch_name text; v_ended record; v_next date;
begin
  select * into m from members where id = p_member_id;
  if not found then raise exception 'no such member' using errcode = 'PT404'; end if;
  if not (coalesce(m.user_id = auth.uid(), false) or coalesce(is_desk_up(m.studio_id), false)
          or is_service_context()) then
    raise exception 'that is not your plan' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = m.studio_id;
  v_today := (now() at time zone v_tz)::date;

  select ms2.* into ms from memberships ms2 join membership_plans p2 on p2.id = ms2.plan_id
   where ms2.member_id = p_member_id and p2.type = 'recurring'
     and ms2.status in ('active', 'past_due', 'frozen')
     and not coalesce(ms2.complimentary, false) and not coalesce(p2.private_pack, false)
   order by ms2.created_at desc limit 1;

  if not found then
    -- A switched plan that has already ended, with the new plan not bought yet.
    select ms3.id, ms3.cancelled_at, sp.id as plan_id, sp.name as plan_name into v_ended
      from memberships ms3 join membership_plans sp on sp.id = ms3.switch_to_plan_id
     where ms3.member_id = p_member_id and ms3.status = 'cancelled'
       and ms3.cancelled_at > now() - interval '30 days'
       and not exists (select 1 from memberships n where n.member_id = p_member_id
                         and n.plan_id = sp.id and n.created_at > ms3.cancelled_at)
     order by ms3.cancelled_at desc limit 1;
    return jsonb_build_object('eligible', false, 'today', v_today,
      'ended_switch', case when v_ended.id is not null then
        jsonb_build_object('plan_id', v_ended.plan_id, 'plan_name', v_ended.plan_name,
                           'ended_on', (v_ended.cancelled_at at time zone v_tz)::date) end);
  end if;

  select * into pl from membership_plans where id = ms.plan_id;
  v_end := coalesce(ms.renews_on, (ms.current_period_end at time zone v_tz)::date);
  select name into v_switch_name from membership_plans where id = ms.switch_to_plan_id;
  v_next := case when ms.member_freeze_last_start is not null
                 then (ms.member_freeze_last_start + interval '6 months')::date end;

  return jsonb_build_object(
    'eligible', true, 'today', v_today,
    'membership_id', ms.id, 'plan_id', pl.id, 'plan_name', pl.name, 'status', ms.status,
    'price_cents', ms.price_cents, 'currency', ms.currency,
    'period', coalesce(pl.billing_interval::text, 'period'),
    'renews_on', v_end,
    'cancel_at_period_end', ms.cancel_at_period_end, 'cancel_reason', ms.cancel_reason,
    'switch_to_plan_id', ms.switch_to_plan_id, 'switch_plan_name', v_switch_name,
    'rescue_shown', ms.rescue_shown_at is not null,
    'rescue_offer', plan_rescue_kind(pl.id),
    'rescue_free_class_pending', ms.rescue_free_class_pending,
    'sold_cap', pl.max_sold,
    'freeze', jsonb_build_object(
      'allowed', coalesce(pl.freeze_allowed, false),
      'max_days', coalesce(pl.max_freeze_days, 60),
      'earliest_start', v_today + 1,
      'latest_start', least(v_today + 14, v_end - 1),
      'next_allowed_start', v_next,
      'by_member', ms.freeze_by_member,
      'start', case when ms.freeze_end >= v_today then ms.freeze_start end,
      'return', case when ms.freeze_end >= v_today then ms.freeze_end + 1 end,
      'running', ms.freeze_start is not null and ms.freeze_end is not null
                 and v_today between ms.freeze_start and ms.freeze_end,
      'scheduled', ms.freeze_start is not null and ms.freeze_start > v_today));
end $$;
revoke execute on function member_plan_change_options(uuid) from public, anon;
grant  execute on function member_plan_change_options(uuid) to authenticated, service_role;

-- The Members "Cancelling and frozen" list (desk-up).
create or replace function staff_plan_changes(p_studio_id uuid)
returns table (membership_id uuid, member_id uuid, member_name text, plan_name text,
               kind text, on_date date, reason text, new_plan_name text)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare v_tz text; v_today date;
begin
  if not (coalesce(is_desk_up(p_studio_id), false) or is_service_context()) then
    raise exception 'staff only' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;
  return query
  select ms.id, m.id, btrim(m.first_name || ' ' || coalesce(m.last_name, '')), pl.name,
         case when ms.cancel_at_period_end then 'cancelling'
              when ms.switch_to_plan_id is not null then 'switching'
              when ms.freeze_start > v_today then 'freeze_scheduled'
              else 'frozen' end,
         case when ms.cancel_at_period_end or ms.switch_to_plan_id is not null
              then coalesce(ms.renews_on, (ms.current_period_end at time zone v_tz)::date)
              when ms.freeze_start > v_today then ms.freeze_start
              else ms.freeze_end + 1 end,
         ms.cancel_reason, sp.name
    from memberships ms
    join members m on m.id = ms.member_id
    join membership_plans pl on pl.id = ms.plan_id
    left join membership_plans sp on sp.id = ms.switch_to_plan_id
   where ms.studio_id = p_studio_id and m.deleted_at is null
     and ms.status in ('active', 'past_due', 'frozen')
     and (ms.cancel_at_period_end or ms.switch_to_plan_id is not null
          or (ms.freeze_end is not null and ms.freeze_end >= v_today))
   order by 6, 3;
end $$;
revoke execute on function staff_plan_changes(uuid) from public, anon;
grant  execute on function staff_plan_changes(uuid) to authenticated, service_role;

-- Daily, from sweep_membership_periods: freezes start and end, freeze-ending
-- emails, and a cancel or switch ends at its period end.
create or replace function plan_change_sweep_run()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; n_start int := 0; n_end int := 0; n_soon int := 0; n_stop int := 0;
        v_bal int; v_take int;
begin
  -- 1. A member freeze that starts today: frozen, and anything booked inside it
  --    since the freeze was set is cancelled on time.
  for r in
    select ms.id, ms.freeze_start, ms.freeze_end, ms.status from memberships ms join studios s on s.id = ms.studio_id
     where ms.freeze_by_member and ms.status in ('active', 'past_due')
       and ms.freeze_start <= (now() at time zone s.timezone)::date
       and ms.freeze_end >= (now() at time zone s.timezone)::date
  loop
    update memberships set status = 'frozen', updated_at = now() where id = r.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, metadata)
    select studio_id, id, 'frozen', r.status, 'frozen', jsonb_build_object('by', 'member_freeze_start')
      from memberships where id = r.id;
    perform plan_change_cancel_bookings_run(r.id, r.freeze_start, r.freeze_end);
    n_start := n_start + 1;
  end loop;

  -- 2. A freeze whose last day has passed ends by itself (member and staff).
  for r in
    select ms.id, ms.freeze_by_member, ms.freeze_start, ms.freeze_end, ms.studio_id, pl.name as plan_name
      from memberships ms join studios s on s.id = ms.studio_id join membership_plans pl on pl.id = ms.plan_id
     where ms.status = 'frozen' and ms.freeze_end is not null
       and ms.freeze_end < (now() at time zone s.timezone)::date
  loop
    if r.freeze_by_member then
      update memberships
         set status = 'active', freeze_start = null, freeze_end = null, freeze_by_member = false,
             freeze_days_used = coalesce(freeze_days_used, 0) + (r.freeze_end + 1 - r.freeze_start),
             updated_at = now()
       where id = r.id;
      insert into membership_events (studio_id, membership_id, type, from_status, to_status, metadata)
      values (r.studio_id, r.id, 'member_unfrozen', 'frozen', 'active',
              jsonb_build_object('title', 'Back from the freeze on ' || to_char(r.freeze_end + 1, 'FMDD FMMonth YYYY')));
    else
      perform unfreeze_membership_run(r.id);
    end if;
    n_end := n_end + 1;
  end loop;

  -- 3. Three days before a member freeze ends.
  for r in
    select ms.id, ms.studio_id, ms.member_id, ms.freeze_end, pl.name as plan_name
      from memberships ms join studios s on s.id = ms.studio_id join membership_plans pl on pl.id = ms.plan_id
     where ms.freeze_by_member and ms.freeze_end is not null
       and ms.freeze_end + 1 - 3 = (now() at time zone s.timezone)::date
  loop
    perform queue_notification(r.studio_id, r.member_id, 'freeze_ending_soon',
      jsonb_build_object('plan_name', r.plan_name,
                         'return_date', to_char(r.freeze_end + 1, 'FMDD FMMonth YYYY'),
                         'book_url', member_portal_url(r.studio_id, '/book')),
      'freeze_ending_soon:' || r.id::text || ':' || (r.freeze_end + 1)::text);
    n_soon := n_soon + 1;
  end loop;

  -- 4. A cancel or a switch ends at the period end, as the member asked.
  for r in
    select ms.*, pl.name as plan_name, s.timezone as tz
      from memberships ms join membership_plans pl on pl.id = ms.plan_id join studios s on s.id = ms.studio_id
     where pl.type = 'recurring'
       and (ms.cancel_at_period_end or ms.switch_to_plan_id is not null)
       and ms.status in ('active', 'past_due')
       and ms.current_period_end is not null and ms.current_period_end <= now()
  loop
    v_take := 0;
    if coalesce(r.credits_remaining, 0) > 0 then
      select coalesce(sum(delta), 0) into v_bal from credit_ledger where member_id = r.member_id;
      v_take := least(r.credits_remaining, greatest(v_bal, 0));
      if v_take > 0 then
        insert into credit_ledger (studio_id, member_id, membership_id, delta, reason, balance_after)
        values (r.studio_id, r.member_id, r.id, -v_take, 'expiry', v_bal - v_take);
      end if;
    end if;
    update memberships
       set status = 'cancelled', cancelled_at = now(),
           credits_remaining = case when credits_remaining is null then null else 0 end,
           cancellation_reason = coalesce(r.cancel_reason,
             case when r.switch_to_plan_id is not null then 'switched plan' else 'cancelled by member' end),
           updated_at = now()
     where id = r.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, metadata)
    values (r.studio_id, r.id, 'plan_ended_as_asked', r.status, 'cancelled',
            jsonb_build_object('title', r.plan_name || ' ended, as asked', 'reason', r.cancel_reason,
                               'credits_forfeited', v_take));
    perform plan_change_cancel_bookings_run(r.id, (r.current_period_end at time zone r.tz)::date, null);
    n_stop := n_stop + 1;
  end loop;

  return jsonb_build_object('freezes_started', n_start, 'freezes_ended', n_end,
                            'ending_soon', n_soon, 'plans_ended', n_stop);
end $$;
revoke execute on function plan_change_sweep_run() from public, anon, authenticated;
grant  execute on function plan_change_sweep_run() to service_role;

-- ---- Emails: platform defaults + Reform overrides (RPC voice) -----------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('plan_cancel_confirmed', 'Your {plan_name} stops on {end_date}',
 E'Hi {first_name},\n\nYour {plan_name} at {studio_name} stops on {end_date}, as you asked. You can keep booking until then. You won''t be asked to renew, and nothing else is charged.\n\nChanged your mind? You can keep your plan any time before {end_date}: {plan_url}\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>Your {plan_name} at {studio_name} stops on {end_date}, as you asked. You can keep booking until then. You won''t be asked to renew, and nothing else is charged.</p>
<p>Changed your mind? You can keep your plan any time before {end_date}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plan_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">My plan</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 124'),
('plan_switch_confirmed', 'Your switch to {new_plan_name} is set',
 E'Hi {first_name},\n\nYour {new_plan_name} at {studio_name} starts on {start_date}, when your {plan_name} ends. You pay for it then, not before.\n\nYou can change your mind any time before {start_date}: {plan_url}\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>Your {new_plan_name} at {studio_name} starts on {start_date}, when your {plan_name} ends. You pay for it then, not before.</p>
<p>You can change your mind any time before {start_date}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plan_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">My plan</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 124'),
('freeze_ending_soon', 'You''re back on {return_date}',
 E'Hi {first_name},\n\nYour {plan_name} at {studio_name} picks up again on {return_date}. You can book classes from that day.\n\nBook a class: {book_url}\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>Your {plan_name} at {studio_name} picks up again on {return_date}. You can book classes from that day.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 124'),
('rescue_accepted', 'A free class is on us',
 E'Hi {first_name},\n\nThank you for staying with {studio_name}. When your {plan_name} renews on {renews_on}, your next {period} has one extra class, on us.\n\nMy plan: {plan_url}\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>Thank you for staying with {studio_name}. When your {plan_name} renews on {renews_on}, your next {period} has one extra class, on us.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plan_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">My plan</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 124')
on conflict (key) do nothing;

-- membership_frozen is re-used for a member freeze; its default loses its em dash.
update notification_templates
   set text_body = replace(text_body, ' — it picks up where it left off.', '. It picks up where it left off.'),
       html_body = replace(html_body, ' — it picks up where it left off.', '. It picks up where it left off.')
 where key = 'membership_frozen';

insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, v.key, v.subject, v.body, v.body_html
  from studios s,
  (values
   ('plan_cancel_confirmed', 'Your {plan_name} stops on {end_date}',
    E'Hi {first_name},\n\nWe''re sad to see you go! Your {plan_name} stops on {end_date}, just as you asked. Keep booking until then. You won''t be asked to renew, and nothing else is charged.\n\nChanged your mind? You can keep your plan any time before {end_date}.\n\n[My plan]({plan_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>We''re sad to see you go! Your {plan_name} stops on {end_date}, just as you asked. Keep booking until then. You won''t be asked to renew, and nothing else is charged.</p>
<p>Changed your mind? You can keep your plan any time before {end_date}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plan_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">My plan</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('plan_switch_confirmed', 'Your switch to {new_plan_name} is set',
    E'Hi {first_name},\n\nAll set! Your {new_plan_name} starts on {start_date}, when your {plan_name} ends. You pay for it then, not before.\n\nYou can change your mind any time before {start_date}.\n\n[My plan]({plan_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>All set! Your {new_plan_name} starts on {start_date}, when your {plan_name} ends. You pay for it then, not before.</p>
<p>You can change your mind any time before {start_date}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plan_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">My plan</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('membership_frozen', 'Your {plan_name} is frozen until {until}',
    E'Hi {first_name},\n\nYour {plan_name} is frozen until {until}. Nothing is charged while you''re away, and you can book classes again from {until}.\n\nWe''ll miss you! Rest well.\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>Your {plan_name} is frozen until {until}. Nothing is charged while you''re away, and you can book classes again from {until}.</p>
<p>We''ll miss you! Rest well.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('freeze_ending_soon', 'You''re back on {return_date}',
    E'Hi {first_name},\n\nWe can''t wait to see you! Your {plan_name} picks up again on {return_date}, and you can book classes from that day.\n\n[Book a class]({book_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>We can''t wait to see you! Your {plan_name} picks up again on {return_date}, and you can book classes from that day.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('rescue_accepted', 'A free class is on us',
    E'Hi {first_name},\n\nThank you so much for staying with us! When your {plan_name} renews on {renews_on}, your next {period} has one extra class, on us.\n\n[My plan]({plan_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>Thank you so much for staying with us! When your {plan_name} renews on {renews_on}, your next {period} has one extra class, on us.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plan_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">My plan</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
  ) as v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- Re-issues (Decision 124) ------------------------------------------------
create or replace function unfreeze_membership_run(p_membership_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  ms      memberships%rowtype;
  v_tz    text; v_today date; v_days int; v_new_exp date; v_new_renew date;
begin
  select * into ms from memberships where id = p_membership_id for update;
  if not found then raise exception 'no such membership' using errcode = 'PT404'; end if;
  if ms.status <> 'frozen' then
    raise exception 'this membership is not paused' using errcode = 'PT409';
  end if;
  select timezone into v_tz from studios where id = ms.studio_id;
  v_today := (now() at time zone v_tz)::date;

  -- The days actually paused: from the freeze start to today, never past the
  -- date it was due to end. Expiry and renewal move by exactly those days.
  v_days := greatest(0, least(coalesce(ms.freeze_end, v_today), v_today) - coalesce(ms.freeze_start, v_today));
  v_new_exp   := case when ms.expires_on is not null then ms.expires_on + v_days else null end;
  v_new_renew := case when ms.renews_on  is not null then ms.renews_on  + v_days else null end;

  update memberships
     set status = 'active', freeze_start = null, freeze_end = null,
         freeze_days_used = coalesce(freeze_days_used, 0) + v_days,
         expires_on = v_new_exp, renews_on = v_new_renew, updated_at = now()
   where id = ms.id;

  insert into membership_events (studio_id, membership_id, type, from_status, to_status,
                                 actor_user_id, metadata)
  values (ms.studio_id, ms.id, 'unfrozen', 'frozen', 'active', auth.uid(),
          jsonb_build_object('paused_days', v_days, 'new_expires_on', v_new_exp));

  return jsonb_build_object('ok', true, 'sentence',
    'Unpaused.'
    || case when v_days > 0 and v_new_exp is not null
            then ' Expiry moved to ' || to_char(v_new_exp, 'FMDD FMMon YYYY') || '.' else '' end);
end $$;

revoke execute on function unfreeze_membership_run(uuid) from public, anon, authenticated;
grant  execute on function unfreeze_membership_run(uuid) to service_role;

create or replace function unfreeze_membership(p_membership_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from memberships where id = p_membership_id;
  if v_studio is null then raise exception 'no such membership' using errcode = 'PT404'; end if;
  if not is_manager_up(v_studio) then
    raise exception 'unpausing a membership is the owner''s or a manager''s to do' using errcode = 'PT403';
  end if;
  return unfreeze_membership_run(p_membership_id);
end $$;

create or replace function sweep_membership_expiring()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;

  for r in
    select ms.id, ms.studio_id, ms.member_id, s.name as studio_name,
           pl.name as plan_name, s.timezone as tz,
           (ms.current_period_end at time zone s.timezone)::date as end_date
      from memberships ms
      join membership_plans pl on pl.id = ms.plan_id
      join studios s on s.id = ms.studio_id
     where pl.type = 'recurring'
       and ms.status = 'active'
       and ms.auto_renew = false
       and ms.stripe_subscription_id is null
       and ms.current_period_end is not null
       -- Decision 124: no reminder once the member has asked to stop or switch,
       -- or while the membership is frozen.
       and not coalesce(ms.cancel_at_period_end, false)
       and ms.switch_to_plan_id is null
       and not membership_frozen_now(ms.id)
       -- Decision 78b: the keep sequence replaces this reminder for its studio.
       and not coalesce((select ss.keep_sequence_enabled from studio_settings ss
                          where ss.studio_id = ms.studio_id), false)
       and (ms.current_period_end at time zone s.timezone)::date
             between (now() at time zone s.timezone)::date
                 and (now() at time zone s.timezone)::date + 7
  loop
    perform queue_notification(
      r.studio_id, r.member_id, 'membership_expiring',
      jsonb_build_object(
        'plan_name', r.plan_name,
        'ends_on', to_char(r.end_date, 'FMDD Mon YYYY'),
        'renew_url', member_portal_url(r.studio_id, '/account/plan')),
      'membership_expiring:' || r.id::text || ':' || r.end_date::text);
    n := n + 1;
  end loop;

  return jsonb_build_object('queued', n);
end $$;


create or replace function advance_membership_period_run(p_membership_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  ms memberships%rowtype; pl membership_plans%rowtype;
  v_from timestamptz; v_end timestamptz; v_tz text; v_status membership_status;
begin
  select * into ms from memberships where id = p_membership_id;
  if not found then
    raise exception 'no such membership' using errcode = 'PT404';
  end if;
  select * into pl from membership_plans where id = ms.plan_id;
  if pl.type <> 'recurring' then
    raise exception 'only a recurring membership has a period to advance'
      using errcode = 'PT422';
  end if;
  if ms.status not in ('active', 'past_due') or membership_frozen_now(p_membership_id) then
    raise exception 'a % membership is not renewed by taking a payment',
      case when membership_frozen_now(p_membership_id) then 'frozen' else ms.status::text end
      using errcode = 'PT409',
            hint = 'Frozen, cancelled and expired memberships are each their own decision.';
  end if;

  select s.timezone into v_tz from studios s where s.id = ms.studio_id;
  -- Extend from the OLD end (Decision 66: an early renewal never shortens the
  -- period); a membership with no end (pre-periods) starts now.
  v_from := coalesce(ms.current_period_end, now());
  v_end  := plan_period_end(pl.id, v_from);

  v_status := case when v_end > now() then 'active' else 'past_due' end::membership_status;

  update memberships
     set current_period_start = v_from,
         current_period_end   = v_end,
         renews_on            = (v_end at time zone v_tz)::date,
         status               = v_status,
         -- Decision 3: reset, never add.
         credits_remaining    = case when pl.credits_per_period is not null
                                     then pl.credits_per_period
                                     else credits_remaining end,
         credits_reset_at     = case when pl.credits_per_period is not null
                                     then v_end end
   where id = p_membership_id;

  -- Decision 124: a rescue's free class lands on the new period, after the
  -- Decision 3 reset, and only on a plan with a per-period allowance.
  if coalesce(ms.rescue_free_class_pending, false) and pl.credits_per_period is not null then
    update memberships
       set credits_remaining = coalesce(credits_remaining, 0) + 1,
           rescue_free_class_pending = false
     where id = p_membership_id;
    insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                               balance_after, actor_user_id)
    values (ms.studio_id, ms.member_id, p_membership_id, 1, 'manual',
            (select coalesce(sum(delta), 0) from credit_ledger where member_id = ms.member_id) + 1,
            auth.uid());
  end if;

  insert into membership_events
    (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
  values (ms.studio_id, p_membership_id, 'renewed', ms.status, v_status, auth.uid(),
          jsonb_build_object('period_start', v_from, 'period_end', v_end));

  return jsonb_build_object(
    'membership_id', p_membership_id,
    'period_start', v_from,
    'period_end', v_end,
    'renews_on', (v_end at time zone v_tz)::date,
    'status', v_status,
    'still_owing', v_end <= now(),
    'periods_behind', case when v_end > now() then 0
      else greatest(1, ceil(extract(epoch from (now() - v_end)) /
        nullif(extract(epoch from (v_end - v_from)), 0))::int) end);
end $$;


CREATE OR REPLACE FUNCTION public.sweep_membership_periods()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n_due int := 0; n_rolled int := 0; n_ended int := 0; n_expired int := 0; r record;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;

  -- Decision 124: member plan changes first (freezes start and end, a cancel or
  -- switch ends at its period end), so a plan that stops is never marked past due.
  perform plan_change_sweep_run();

  with lapsed as (
    update memberships ms
       set status = 'past_due'
      from membership_plans pl
     where pl.id = ms.plan_id and pl.type = 'recurring'
       and ms.status = 'active'
       and ms.stripe_subscription_id is null
       and ms.current_period_end is not null
       and ms.current_period_end <= now()
       -- §7.4: a frozen membership is not overdue, it is paused. Its period
       -- end is meaningless while the freeze runs.
       and not membership_frozen_now(ms.id)
       -- Decision 61: a complimentary membership is never "due" — handled below.
       and not coalesce(ms.complimentary, false)
    returning ms.id, ms.studio_id, ms.status)
  insert into membership_events (studio_id, membership_id, type, from_status, to_status)
  select l.studio_id, l.id, 'period_lapsed', 'active', 'past_due' from lapsed l;
  get diagnostics n_due = row_count;

  -- Decision 61: a complimentary recurring membership whose period has ended
  -- either ENDS (its granted end date, expires_on, has passed) or ROLLS to the
  -- next period with no payment due. Never past_due.
  for r in
    select ms.id, ms.studio_id,
           (ms.expires_on is not null
            and ms.expires_on < studio_today(ms.studio_id)) as past_end
      from memberships ms
      join membership_plans pl on pl.id = ms.plan_id
     where pl.type = 'recurring'
       and ms.status = 'active'
       and coalesce(ms.complimentary, false)
       and ms.current_period_end is not null
       and ms.current_period_end <= now()
       and not membership_frozen_now(ms.id)
  loop
    if r.past_end then
      update memberships set status = 'expired', cancelled_at = now(),
             cancellation_reason = 'complimentary period ended'
       where id = r.id;
      insert into membership_events (studio_id, membership_id, type, from_status, to_status)
      values (r.studio_id, r.id, 'complimentary_ended', 'active', 'expired');
      n_ended := n_ended + 1;
    else
      perform advance_membership_period(r.id);
      n_rolled := n_rolled + 1;
    end if;
  end loop;

  -- Audit (Decision 23 follow-up): a NON-recurring membership (pack, intro,
  -- drop-in, trial) whose validity date has passed is expired. Nothing did this
  -- before, so an expired pack sat 'active' forever and still read as "on a plan".
  -- Recurring memberships are handled above.
  -- Decision 122: ANY live status (trialing, active, past_due, frozen once the
  -- freeze has ended), not only active, so an intro offer (created trialing)
  -- ends too. A plan with no expiry date is never ended. Unused credits are
  -- written off with an 'expiry' ledger row (Business Rules §6) by the one
  -- writer, expire_membership_run, through the one selection,
  -- expire_lapsed_memberships_run.
  n_expired := coalesce((expire_lapsed_memberships_run(null, false) ->> 'ended')::int, 0);

  return jsonb_build_object('marked_past_due', n_due,
                            'complimentary_rolled', n_rolled,
                            'complimentary_ended', n_ended,
                            'non_recurring_expired', n_expired);
end $function$;


CREATE OR REPLACE FUNCTION public.member_activity(p_member_id uuid, p_from date, p_to date)
 RETURNS TABLE(at timestamp with time zone, kind text, title text, detail text, credit_delta integer, balance_after integer, amount_cents integer, currency text, occurrence_id uuid, booking_id uuid, membership_id uuid, plan_name text, due_cents integer, is_free_first boolean, occurrence_start timestamp with time zone, instructor_first text, credits_left_after integer, payment_method text, recorded_by_name text, plan_classes integer, plan_valid_to date, unused_credits integer, payment_source text, is_paid boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_studio uuid; v_is_staff boolean; v_owns boolean;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  v_owns := exists (select 1 from members m where m.id = p_member_id and m.user_id = auth.uid());
  v_is_staff := coalesce(is_desk_up(v_studio), false) or is_service_context();
  if not (v_owns or v_is_staff) then
    raise exception 'that is not your statement' using errcode = 'PT403';
  end if;

  return query
  with led as (
    select cl.id, cl.delta, cl.reason::text as reason, cl.booking_id, cl.membership_id,
           cl.created_at,
           (sum(cl.delta) over (order by cl.created_at, cl.id))::int as bal,
           (sum(cl.delta) over (partition by cl.membership_id order by cl.created_at, cl.id))::int as membership_bal
      from credit_ledger cl
     where cl.member_id = p_member_id
  ),
  -- A purchase payment claims the Nth 'purchase' ledger row of its membership;
  -- a refunded payment claims the Nth negative 'manual' row of its membership.
  -- Rank joins, so each ledger id is claimed at most once; a grant with no
  -- payment (e.g. a complimentary membership) stays unclaimed and surfaces as its
  -- own "Credits added" line.
  purch_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'purchase' and membership_id is not null),
  purch_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.paid_at, p.created_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and p.status in ('succeeded', 'partially_refunded')),
  pay_grant as (
    select pp.payment_id, pl.id as ledger_id
      from purch_pay pp join purch_led pl on pl.membership_id = pp.membership_id and pl.rn = pp.rn),
  forfeit_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'manual' and delta < 0 and membership_id is not null),
  refund_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.refunded_at, p.updated_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and (p.refunded_at is not null or p.status in ('refunded', 'partially_refunded'))),
  pay_forfeit as (
    select rp.payment_id, fl.id as ledger_id
      from refund_pay rp join forfeit_led fl on fl.membership_id = rp.membership_id and fl.rn = rp.rn),
  ev as (
    -- Decision 95: a flex-rescue email was sent (staff only).
    select coalesce(nt.sent_at, nt.scheduled_for, nt.created_at) as at,
           'rescue_email' as kind, 'Rescue email sent' as title,
           case when nt.template_key = 'flex_rescue_2days'
                then 'Flex class still needs numbers'
                else 'Last call to move the booking' end as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from notifications nt
     where nt.member_id = p_member_id and v_is_staff
       and nt.template_key in ('flex_rescue_2days','flex_rescue_final','free_rescue_2days','free_rescue_final')
    union all
    -- joined (staff only)
    select m.joined_on::timestamptz as at, 'joined' as kind, 'Joined the studio' as title,
           nullif('Came via ' || coalesce(m.source, ''), 'Came via ') as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from members m where m.id = p_member_id and v_is_staff and m.joined_on is not null
    union all
    -- Decision 97: invited a guest (this member is the host). Derived from
    -- the invite snapshot, so it survives the guest's deletion or merge.
    select gp.invited_at as at, 'invited_guest' as kind,
           'Invited ' || coalesce(g.first_name, 'a guest') || ' to ' || coalesce(o.name, ct.name, 'a class') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
      join class_occurrences o on o.id = gp.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
      left join members g on g.id = gp.guest_member_id
     where gp.host_member_id = p_member_id and gp.invited_at is not null
    union all
    -- Decision 97: invited by a host (this member is the guest). The host
    -- name is the invite snapshot, surviving the host's deletion or merge.
    select gp.invited_at as at, 'invited_by' as kind,
           'Invited by ' || coalesce(gp.host_name_at_invite, 'a member') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
     where gp.guest_member_id = p_member_id and gp.host_member_id is not null and gp.invited_at is not null
    union all
    -- Decision 124: a member's own plan change (cancel, switch, freeze, undo,
    -- rescue). From membership_events, which carry the sentence as the title.
    select me.created_at as at, 'plan_change' as kind,
           coalesce(me.metadata->>'title', 'Plan changed') as title,
           nullif(me.metadata->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, me.membership_id
      from membership_events me
      join memberships msx on msx.id = me.membership_id
     where msx.member_id = p_member_id
       and me.type in ('plan_cancel_requested','plan_cancel_undone','plan_switch_requested',
                       'plan_switch_undone','plan_rescue_accepted','member_frozen',
                       'member_freeze_changed','member_unfrozen','member_freeze_called_off',
                       'plan_ended_as_asked')
    union all
    -- Decision 97 (a): a member merged into this account (staff only). Read from
    -- the member.merged audit row so a past merge shows and the removed email survives.
    select al.created_at as at, 'merged' as kind,
           'Merged ' || coalesce(al.before->>'removed_email', 'an account') || ' into this account' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'member.merged' and v_is_staff
       and (al.after->>'merged_into')::uuid = p_member_id
    union all
    -- Decision 100: a staff member booked a class for this member (staff only).
    -- Read from the booking.booked_by_staff audit row so the attribution survives.
    select al.created_at as at, 'booked_by_staff' as kind,
           'Booked by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(' with ' || (al.after->>'source'), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'booking.booked_by_staff' and v_is_staff
       and al.entity_id = p_member_id
    union all
    -- Decision 92 (b): removed from a class by staff. From the audit row, so the
    -- class name and the staff first name survive.
    select al.created_at as at, 'removed_by_studio' as kind,
           'Removed from ' || coalesce(al.after->>'class_name', 'a class')
             || ' by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.removed_by_staff' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 121: studio credit added, sent, received or removed (from the audit).
    select al.created_at as at,
           case al.action when 'member.credit_added' then 'credit_added_studio'
                          when 'member.credit_transferred_out' then 'credit_sent'
                          when 'member.credit_transferred_in' then 'credit_received'
                          else 'credit_removed' end as kind,
           case al.action when 'member.credit_added' then 'Studio credit added'
                          when 'member.credit_transferred_out' then 'Credit sent to ' || coalesce(al.after->>'to_first', 'another member')
                          when 'member.credit_transferred_in' then 'Credit from ' || coalesce(al.after->>'from_first', 'another member')
                          else 'Credit removed' end as title,
           case when v_is_staff then coalesce(nullif(al.after->>'reason', ''), nullif(al.after->>'note', '')) end as detail,
           null::uuid, coalesce((al.after->>'amount_cents')::int, (al.before->>'amount_cents')::int),
           (select s.currency::text from studios s where s.id = v_studio),
           null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.entity_id = p_member_id
       and al.action in ('member.credit_added', 'member.credit_transferred_out',
                         'member.credit_transferred_in', 'member.credit_removed')
    union all
    -- Decision 36 (a): staff returned what a late cancel took (staff only). The
    -- credit itself rides the cancellation row, which claims its ledger entry.
    select al.created_at as at, 'credit_returned' as kind,
           'Credit returned by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(': ' || nullif(al.after->>'note', ''), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.credit_returned_by_studio' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 35 (b): marked a no-show from the roster (staff only).
    select al.created_at as at, 'marked_no_show' as kind,
           'Marked no-show by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           nullif(al.after->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.marked_no_show' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id

    union all
    -- booked / waitlisted / free first
    select b.booked_at,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'reservation_hold'
                when b.status = 'waitlisted' then 'waitlisted'
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'free_first'
                else 'booked' end,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'Payment pending for ' || coalesce(o.name, 'a class')
                when b.status = 'waitlisted' then 'Joined the waitlist for ' || coalesce(o.name, 'a class')
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'Booked a free first class — ' || coalesce(o.name, 'a class')
                when b.payment_source = 'group' then
                     (select case when gb.is_host
                                  then 'Group booking — ' || coalesce(o.name, 'a class') || ' · ' || mp.name
                                  else 'Booked by ' || hm.first_name || ' · ' || mp.name end
                        from group_bookings gb
                        join group_purchases gpu on gpu.id = gb.group_purchase_id
                        join membership_plans mp on mp.id = gpu.plan_id
                        join members hm on hm.id = gpu.host_member_id
                       where gb.booking_id = b.id)
                else 'Booked ' || coalesce(o.name, 'a class') end,
           case when b.payment_source = 'group' then
                  (select case when gb.is_host then (
                            select string_agg(coalesce(nullif(m2.first_name,''), m2.email), ', ')
                              from group_bookings gb2 join members m2 on m2.id = gb2.member_id
                             where gb2.group_purchase_id = gb.group_purchase_id and not gb2.is_host)
                          end
                     from group_bookings gb where gb.booking_id = b.id)
                when exists (select 1 from waitlist_offers wo where wo.booking_id = b.id and wo.outcome = 'accepted')
                then 'From the waitlist' end,
           b.credit_entry_id, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.status in ('booked','attended','no_show','cancelled','late_cancelled','waitlisted','pending_payment')
    union all
    -- cancelled (carries the cancellation_refund, or 0 "class used")
    select b.cancelled_at,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'hold_released_staff' else 'hold_released' end)
                when b.release_reason = 'studio_released' then 'studio_cancelled'
                when b.status = 'late_cancelled' or b.is_late_cancel then 'late_cancelled'
                else 'cancelled' end,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'Hold released by the studio' else 'Hold released, not paid' end)
                when b.release_reason = 'studio_released' then 'Studio cancelled ' || coalesce(o.name, 'a class')
                when b.status = 'late_cancelled' or b.is_late_cancel then 'Cancelled late — ' || coalesce(o.name, 'a class')
                else 'Cancelled ' || coalesce(o.name, 'a class') end,
           case when b.release_reason = 'studio_released' then 'Credit returned'
                when (b.status = 'late_cancelled' or b.is_late_cancel)
                     and not exists (select 1 from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund')
                then 'Class used' end,
           (select cl.id from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund' order by cl.created_at, cl.id limit 1),
           null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from audit_logs al
                        where al.action = 'booking.removed_by_staff' and al.entity_id = b.id)
    union all
    -- checked in / attended
    select ci.checked_in_at, 'attended',
           case when o.id is null then 'Attended a class (imported)' else 'Attended ' || o.name end,
           null, null::uuid, null, null, ci.occurrence_id, ci.booking_id, null
      from check_ins ci left join class_occurrences o on o.id = ci.occurrence_id
     where ci.member_id = p_member_id
    union all
    -- no-show
    select coalesce(b.no_show_at, o.ends_at, b.updated_at), 'no_show',
           'Did not attend ' || coalesce(o.name, 'a class'), null,
           null::uuid, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status = 'no_show'
    union all
    -- purchase / refund / failed payment (carries the matched grant/forfeit)
    select coalesce(p.paid_at, p.created_at),
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'refund'
                when p.status = 'failed' then 'payment_failed'
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'reservation_fee_kept'
                when p.kind = 'reservation_fee' then 'reservation_fee_paid'
                else 'purchase' end,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'Refund — ' || coalesce(p.description, 'a payment')
                when p.status = 'failed' then 'Payment failed — ' || coalesce(p.description, 'a payment')
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'Reservation fee kept'
                when p.kind = 'reservation_fee' then 'Reservation fee paid'
                else 'Bought ' || coalesce(p.description, 'a plan') end,
           null,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded')
                then (select ledger_id from pay_forfeit pf where pf.payment_id = p.id)
                when p.status = 'failed' then null
                else (select ledger_id from pay_grant pg where pg.payment_id = p.id) end,
           case when p.refunded_at is not null then coalesce(p.refunded_cents, p.amount_cents) else p.amount_cents end,
           p.currency, null::uuid, p.booking_id, p.membership_id
      from payments p where p.member_id = p_member_id
    union all
    -- rescheduled / instructor changed, for occurrences the member holds a live booking on
    select oe.at,
           case when oe.kind = 'moved' then 'rescheduled' else 'instructor_changed' end,
           case when oe.kind = 'moved' then 'Class rescheduled — ' || coalesce(o.name, 'a class')
                else 'Instructor changed — ' || coalesce(o.name, 'a class') end,
           null, null::uuid, null, null, oe.occurrence_id, null, null
      from occurrence_events oe left join class_occurrences o on o.id = oe.occurrence_id
     where oe.kind in ('moved','instructor_changed')
       and exists (select 1 from bookings b where b.occurrence_id = oe.occurrence_id
                    and b.member_id = p_member_id and b.status <> 'cancelled')
    union all
    -- message_sent (staff only)
    select coalesce(msg.sent_at, msg.updated_at), 'message_sent', 'Message sent', msg.subject,
           null::uuid, null, null, null, null, null
      from messages msg
     where msg.member_id = p_member_id and v_is_staff and msg.status in ('queued','sent')
    union all
    -- contacted (staff only) — a task contacted the old way (no member_contacts
    -- row). A task linked to a contact (contact_id set) shows via the arm below.
    select mt.contacted_at, 'contacted', 'Contacted', mt.reason,
           null::uuid, null, null, null, null, null
      from member_tasks mt
     where mt.member_id = p_member_id and v_is_staff
       and mt.status = 'contacted' and mt.contacted_at is not null
       and mt.contact_id is null
    union all
    -- Decision 79: retention outreach logged in member_contacts (staff only).
    select mc.contacted_at, 'contacted',
           case when mc.method = 'email' then 'Emailed'
                when mc.method = 'viber' then 'Contacted (Viber)'
                when mc.method = 'call'  then 'Called'
                else 'Contacted (in person)' end
             || coalesce(' by ' || nullif(pr.full_name, ''), ''),
           mc.subject,
           null::uuid, null, null, null, null, null
      from member_contacts mc
      left join profiles pr on pr.id = mc.staff_id
     where mc.member_id = p_member_id and v_is_staff
    union all
    -- Decision 83 (a): a plan that ended (expired, or ended by staff) — NOT
    -- a refund, which tells its own story. Claims the end-forfeit ledger row
    -- so it is not also a bare "Credit adjustment"; unused = classes forfeited.
    select coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz), 'plan_ended', 'Plan ended', null,
           (select cl.id from led cl
             where cl.membership_id = ms2.id and cl.reason = 'manual' and cl.delta < 0
               and cl.id not in (select ledger_id from pay_forfeit)
             order by cl.created_at desc, cl.id desc limit 1),
           null, null, null::uuid, null, ms2.id
      from memberships ms2
     where ms2.member_id = p_member_id
       and ms2.status in ('cancelled','expired')
       and coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz) is not null
       and not exists (select 1 from payments p where p.membership_id = ms2.id
                        and (p.refunded_at is not null or p.status in ('refunded','partially_refunded')))
    union all
    -- Decision 103(e): reservation credit granted (attended, on-time cancel, or a
    -- lost seat). From member_credits, which the Journey did not read before.
    select mc.created_at, 'reservation_credit_back', 'Fee credited back', null::text,
           null::uuid, mc.amount_cents, mc.currency::text, null::uuid, mc.booking_id, null::uuid
      from member_credits mc
     where mc.member_id = p_member_id and mc.voided_at is null
       and mc.reason in ('reservation_credit', 'reservation_lost_seat')
    union all
    -- Decision 103(e): a released hold re-booked after the payment, or a
    -- reservation covered by credit. From audit_logs (entity = the booking).
    select al.created_at,
           case when al.action = 'reservation.credit_used' then 'reservation_credit_used'
                else 'reservation_restored' end,
           case when al.action = 'reservation.credit_used' then 'Credit used for a reservation'
                else 'Seat restored after payment' end,
           null::text, null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.entity_table = 'bookings'
       and al.action in ('reservation.restored', 'reservation.repaired', 'reservation.credit_used')
       and exists (select 1 from bookings b where b.id = al.entity_id and b.member_id = p_member_id)
  ),
  claimed as (select distinct ledger_id from ev where ledger_id is not null),
  -- ledger rows no event claims: complimentary grants, manual adjustments,
  -- lockout, merch. Shown as their own credit lines.
  adj as (
    select l.created_at as at,
           case when l.reason = 'booking' then 'credit_used'
                when l.delta >= 0 then 'credits_added' else 'credit_adjustment' end as kind,
           case when l.reason = 'booking' then 'Class credit used'
                when l.reason = 'cancellation_refund' then 'Credit returned'
                when l.delta >= 0 then 'Credits added' else 'Credit adjustment' end as title,
           null::text as detail, l.id as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, l.booking_id, l.membership_id
      from led l where l.id not in (select ledger_id from claimed where ledger_id is not null)
  ),
  all_rows as (
    select * from ev
    union all
    select * from adj
  )
  select
    x.at, x.kind, x.title, x.detail,
    coalesce(l.delta, 0) as credit_delta,
    coalesce(l.bal,
             (select l2.bal from led l2 where l2.created_at <= x.at order by l2.created_at desc, l2.id desc limit 1),
             0) as balance_after,
    x.amount_cents, x.currency, x.occurrence_id, x.booking_id, x.membership_id,
    -- Decision 83. plan_name: the plan a booking drew from, a cancellation or a
    -- no-show consumed/returned to, or the ended plan. null on every other kind.
    case when x.kind in ('booked','cancelled','late_cancelled','studio_cancelled','no_show','plan_ended')
         then mp.name end as plan_name,
    -- due_cents: a LIVE unpaid drop-in booking only — the cheapest active public
    -- drop_in plan price, what Pay-now charges (bookings store no per-row price).
    case when x.kind = 'booked' and exists (
           select 1 from bookings b
            where b.id = x.booking_id and b.payment_source = 'drop_in' and b.status = 'booked'
              and not exists (select 1 from payments p
                               where p.booking_id = b.id and p.status in ('succeeded','partially_refunded')))
         then (select dp.price_cents from membership_plans dp
                where dp.studio_id = v_studio and dp.type = 'drop_in'
                  and dp.visibility = 'public' and dp.status = 'active'
                order by dp.price_cents asc, dp.sort_order asc, dp.id limit 1)
         end as due_cents,
    -- is_free_first: true on a free-first comp booking AND on its later cancel /
    -- no-show rows, so the helper can say "Free class used" / "Free class kept".
    (x.booking_id is not null and exists (
       select 1 from bookings b join guest_passes gp on gp.guest_booking_id = b.id
        where b.id = x.booking_id and b.payment_source = 'comp' and gp.host_member_id is null))
      as is_free_first,
    -- Decision 83 (a): the class instant + instructor, for the "{Day} {date},
    -- {time} with {instructor}" line (rowLine renders in the studio timezone).
    occ.starts_at as occurrence_start,
    nullif(split_part(coalesce(inst.display_name, ''), ' ', 1), '') as instructor_first,
    -- credits_left_after: the plan balance after this row. A no-show and a late
    -- cancel that used the credit carry no ledger of their own (the credit was
    -- spent at booking), so read that booking's consume row; a late cancel that
    -- refunded (consumes-off) has a refund ledger row, so coalesce keeps it. null
    -- = no plan credit touched (free first, unlimited, drop-in, money rows).
    case when x.kind in ('no_show','late_cancelled')
         then coalesce(l.membership_bal,
                       (select l2.membership_bal from led l2 join bookings b2 on b2.credit_entry_id = l2.id
                         where b2.id = x.booking_id))
         else l.membership_bal end as credits_left_after,
    -- payment_method / recorded_by_name: the money row's own payment (lateral,
    -- keyed on member + the arm's `at`). recorded_by is null for an online
    -- payment, so recorded_by_name is null unless it was taken at the desk.
    pm.method as payment_method,
    rec.full_name as recorded_by_name,
    case when x.kind = 'purchase' then coalesce(mp.credits, mp.credits_per_period) end as plan_classes,
    case when x.kind = 'purchase' then ms.expires_on end as plan_valid_to,
    case when x.kind = 'plan_ended' then abs(coalesce(l.delta, 0)) end as unused_credits,
    -- Decision 83 (a) follow-up: the booking's own payment_source (comp / drop_in /
    -- class_pack / membership / group), null for a non-booking row; and whether a
    -- booking row has a succeeded or partially_refunded payment, null otherwise.
    -- rowLine reads these to say "Complimentary" vs "Drop-in, paid" vs "due".
    (select b.payment_source::text from bookings b where b.id = x.booking_id) as payment_source,
    case when x.booking_id is not null
         then exists (select 1 from payments p
                       where p.booking_id = x.booking_id and p.status in ('succeeded','partially_refunded'))
         end as is_paid
  from all_rows x
  left join led l on l.id = x.ledger_id
  left join memberships ms on ms.id = x.membership_id
  left join membership_plans mp on mp.id = ms.plan_id
  left join class_occurrences occ on occ.id = x.occurrence_id
  left join instructors inst on inst.id = occ.instructor_id
  left join lateral (
    select p2.method, p2.recorded_by
      from payments p2
     where x.kind in ('purchase','refund','payment_failed')
       and p2.member_id = p_member_id
       and coalesce(p2.paid_at, p2.created_at) = x.at
     order by p2.id limit 1) pm on true
  left join profiles rec on rec.id = pm.recorded_by
  where x.at is not null and x.at::date between p_from and p_to
  order by x.at desc, x.kind;
end $function$;


-- ---- The anon surface stays EXACTLY FIFTEEN -----------------------------------
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('t_late_cancel');
  if n <> 15 then
    raise exception 'anon surface is %, expected exactly 15', n;
  end if;
end $$;
