-- re-issues: public_schedule(text, integer)
--
-- 415, Decision 123 (d): the public timetable build computes flex state in one pass.
--
-- Since January went public the cold build of public_schedule spent about three
-- quarters of its time in occurrence_flex_state_run, called once per class, and
-- most of the rest in month_published, studio_hides_unstaffed and
-- class_open_without_coach, also called per class. The build now reads them
-- set-based:
--
--   * the month-published and opened-early flags once per month that has a
--     class in range (the same helpers, called per month, not per class);
--   * the hide-unstaffed switch and the flex and core settings once per build;
--   * the paid count and the held waitlist seats of every class in one grouped
--     read each;
--   * the tier, minimum and book-by time of every class in one pass, with
--     occurrence_guarantee_run's and late_flex_book_by_run's own expressions.
--
-- The output is the same for the same data: every field, chip, chip tone,
-- book_by and coach_tba. member_flex_states is not reused because it differs in
-- three ways: it is guarded to a signed-in member, it returns flex classes only
-- and nothing when flex is off (the public build needs every class's tier and
-- minimum for the chip), and its held-open minimum looks at committed_at where
-- occurrence_guarantee_run, which the public build has always used, does not.
--
-- public_schedule is re-issued from migration 413 (20260834250000, Decision
-- 139), its newest definition. Nothing else is touched: the warm-cache job
-- (warm_public_schedules) and the change-triggered rebuild
-- (rebuild_dirty_public_schedules) both build through public_schedule_rebuild_run,
-- which calls this function, so they use the same reader. The per-class helpers
-- stay as they are for their other callers.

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
  -- Decision 123 (d): read once for the whole build, not once per class.
  v_hide     boolean;     -- studio_hides_unstaffed, as the helper returns it
  v_flex_on  boolean;     -- flex_enabled (Decision 21's switch)
  v_flex_min int;         -- the studio's flex minimum
  v_core_min int;         -- the studio's core minimum
  v_in       boolean;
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
  select coalesce(flex_enabled, false), flex_min_bookings, core_min_bookings
    into v_flex_on, v_flex_min, v_core_min
    from studio_settings where studio_id = v_studio.id;
  v_flex_on := coalesce(v_flex_on, false);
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

  v_hide := studio_hides_unstaffed(v_studio.id);

  with base as materialized (
      select o.starts_at, o.staffing, o.booked_count,
             date_trunc('month', o.starts_at at time zone v_tz) as m
        from class_occurrences o
       where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
         and o.starts_at >= v_from and o.starts_at < v_to),
    pm as materialized (
      -- Decision 123 (d): the month-published and opened-early flags, read once
      -- per month that has a class in range. class_open_without_coach depends
      -- on the month and on whether anyone is booked, so it is read for both.
      select b.m,
             month_published(v_studio.id, min(b.starts_at))             as pub,
             class_open_without_coach(v_studio.id, min(b.starts_at), 0) as open_empty,
             class_open_without_coach(v_studio.id, min(b.starts_at), 1) as open_booked
        from base b group by b.m)
  select exists (
    select 1 from base b join pm on pm.m = b.m
     where pm.pub
       and (b.staffing = 'assigned' or not v_hide
            or case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end))
    into v_in;

  if v_in then
    v_state := 'in_window';
  else
    with base as materialized (
        select o.starts_at, o.staffing, o.booked_count,
               date_trunc('month', o.starts_at at time zone v_tz) as m
          from class_occurrences o
         where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
           and o.starts_at >= v_to),
      pm as materialized (
      -- Decision 123 (d): the month-published and opened-early flags, read once
      -- per month that has a class in range. class_open_without_coach depends
      -- on the month and on whether anyone is booked, so it is read for both.
      select b.m,
             month_published(v_studio.id, min(b.starts_at))             as pub,
             class_open_without_coach(v_studio.id, min(b.starts_at), 0) as open_empty,
             class_open_without_coach(v_studio.id, min(b.starts_at), 1) as open_booked
        from base b group by b.m)
    select min(b.starts_at) into v_next_pub
      from base b join pm on pm.m = b.m
     where pm.pub
       and (b.staffing = 'assigned' or not v_hide
            or case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end);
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
    with base as materialized (
        select o.*, date_trunc('month', o.starts_at at time zone v_tz) as m
          from class_occurrences o
         where o.studio_id = v_studio.id
           and o.status = 'scheduled' and not o.hidden_from_members
           and o.starts_at >= v_from
           and (v_state = 'upcoming' or o.starts_at < v_to)),
      pm as materialized (
      -- Decision 123 (d): the month-published and opened-early flags, read once
      -- per month that has a class in range. class_open_without_coach depends
      -- on the month and on whether anyone is booked, so it is read for both.
      select b.m,
             month_published(v_studio.id, min(b.starts_at))             as pub,
             class_open_without_coach(v_studio.id, min(b.starts_at), 0) as open_empty,
             class_open_without_coach(v_studio.id, min(b.starts_at), 1) as open_booked
        from base b group by b.m),
      sel as materialized (
        select b.*,
               case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end as open_nc
          from base b join pm on pm.m = b.m
         where pm.pub
       and (b.staffing = 'assigned' or not v_hide
            or case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end)
         order by b.starts_at
         limit case when v_state = 'upcoming' then v_limit else null end),
      paid as (
        -- Every class's paid count in one grouped read (occurrence_paid_count_run's rule).
        select b.occurrence_id as occ, count(*)::int as n
          from bookings b
          join sel on sel.id = b.occurrence_id
         where b.status in ('booked','attended','no_show','pending_payment')
           -- Decision 133: a coach's join booking never counts.
           and not coalesce(b.is_join, false)
           and not (coalesce(b.payment_source = 'drop_in', false)
                    and not exists (select 1 from payments pmt
                                     where pmt.booking_id = b.id
                                       and pmt.status in ('succeeded','partially_refunded')))
         group by b.occurrence_id),
      held as (
        -- Every class's held waitlist seats in one grouped read (occurrence_seats_held's rule).
        select w.occurrence_id as occ, count(*)::int as n
          from waitlist_offers w
          join bookings b on b.id = w.booking_id
          join sel on sel.id = w.occurrence_id
         where w.outcome is null
           and w.expires_at > now()
         group by w.occurrence_id),
      fx as (
        -- The flex state of every class in one pass: occurrence_guarantee_run's
        -- tier and minimum, and late_flex_book_by_run's book-by time, as
        -- occurrence_flex_state_run returned them one class at a time.
        select t.id,
               (t.eff = 'flex')                                      as is_flex,
               coalesce(paid.n, 0)                                   as paid_count,
               case
                 when t.eff = 'always' then 0
                 when t.eff = 'core'
                   then coalesce(t.core_min_bookings, t.ser_core_min, v_core_min, 1)
                 -- Decision 129: a class held open behind a running class has a minimum of 1.
                 when t.held_open_until is not null then 1
                 else coalesce(t.minimum_bookings, t.ser_min, v_flex_min, 1)
               end                                                   as min_bookings,
               (t.flex_reached_minimum_at is not null)               as reached_minimum,
               (t.committed_at is not null)                          as committed,
               case when t.held_open_until is not null and t.committed_at is null
                    then fmt_clock(t.held_open_until, v_tz, v_fmt) end as book_by,
               coalesce(held.n, 0)                                   as seats_held
          from (
            select s.id, s.core_min_bookings, s.minimum_bookings, s.held_open_until,
                   s.flex_reached_minimum_at, s.committed_at,
                   ser.core_min_bookings as ser_core_min, ser.minimum_bookings as ser_min,
                   -- A tier whose switch is off resolves to always (occurrence_guarantee_run).
                   case
                     when r.tier0 = 'core' and not v_guar    then 'always'::guarantee_tier
                     when r.tier0 = 'flex' and not v_flex_on then 'always'::guarantee_tier
                     else r.tier0
                   end as eff
              from sel s
              left join class_series ser on ser.id = s.series_id
              cross join lateral (select coalesce(
                  s.guarantee_tier,
                  case when s.flex then 'flex'::guarantee_tier end,
                  ser.guarantee_tier,
                  case when ser.flex then 'flex'::guarantee_tier end,
                  'core'::guarantee_tier) as tier0) r
          ) t
          left join paid on paid.occ = t.id
          left join held on held.occ = t.id)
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
        -- Decision 139 (3): no coach yet, so the embed says "Coach to be announced".
        (o.instructor_id is null and o.open_nc)                          as coach_tba,
        r.name                                                         as room,
        o.capacity,
        greatest(o.capacity - o.booked_count, 0)                       as spaces_left,
        -- Decision 22(f): the flex state for the chip (null when not flex).
        case when fx.is_flex then fx.paid_count end                    as paid_count,
        case when fx.is_flex then fx.min_bookings end                  as min_bookings,
        case when fx.is_flex then fx.reached_minimum end               as reached_minimum,
        case when fx.is_flex then fx.committed end                     as committed,
        case when fx.is_flex then fx.book_by end                       as book_by,
        coalesce(fx.is_flex, false)                                    as flex,
        (o.booked_count >= o.capacity)                                 as full,
        -- Decision 22 (h): the member chip, the same words and tone the app
        -- draws (lib/flex-state.mjs memberClassChip, mirrored by member_chip).
        chx.chip ->> 'label'                                           as chip,
        chx.chip ->> 'tone'                                            as chip_tone,
        'https://' || v_studio.slug || '.studiior.app/class/' || o.id  as book_url
      from sel o
      join fx on fx.id = o.id
      join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join instructors i on i.id = o.instructor_id
      left join rooms r on r.id = o.room_id
      cross join lateral (select member_chip(
          case when fx.is_flex then 'flex'
               when not v_guar then null
               else case
                 when o.guarantee_tier is not null then o.guarantee_tier::text
                 when o.flex then 'flex'
                 when cs.guarantee_tier is not null then cs.guarantee_tier::text
                 when cs.flex then 'flex'
                 else 'core'
               end
          end,
          coalesce(fx.paid_count, 0),
          coalesce(fx.min_bookings, 0),
          coalesce(fx.reached_minimum, false),
          coalesce(fx.committed, false),
          greatest(o.capacity - o.booked_count - fx.seats_held, 0),
          fx.book_by) as chip offset 0) chx
      order by o.starts_at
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

-- create or replace keeps the ACL; the grant is re-applied exactly as before.
grant  execute on function public_schedule(text, integer) to anon, authenticated, service_role;

do $$
declare n int; v_def text;
begin
  if not has_function_privilege('anon', 'public_schedule(text, integer)'::regprocedure, 'execute')
     or not has_function_privilege('authenticated', 'public_schedule(text, integer)'::regprocedure, 'execute') then
    raise exception 'Decision 123 (d): public_schedule lost its anon or authenticated grant';
  end if;
  -- No per-class helper call may remain in the build.
  select pg_get_functiondef('public_schedule(text, integer)'::regprocedure) into v_def;
  if v_def ~ 'occurrence_flex_state_run\s*\(' or v_def ~ 'occurrence_seats_held\s*\(' then
    raise exception 'Decision 123 (d): a per-class helper call is still in public_schedule';
  end if;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'Decision 123 (d): anon surface is %, expected 16', n; end if;
end $$;
