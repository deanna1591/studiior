-- creates: wrapped_coach_live_season_run(uuid), wrapped_coach_extras_run(uuid, uuid, uuid, uuid), my_coach_wrapped_extras(uuid, uuid), wrapped_coach_preview_extras(uuid, uuid, uuid), my_coach_wrapped_home(uuid), wrapped_coach_set_goal(uuid, text, integer), wrapped_coach_targets_run(uuid, uuid), wrapped_coach_queue_run(uuid, boolean), wrapped_coach_set_status(uuid, text, boolean), wrapped_coach_admin(uuid), wrapped_coach_send_test(uuid)
-- re-issues: my_coach_wrapped(uuid), wrapped_coach_card_run(uuid, uuid, uuid, timestamptz)
-- =============================================================================
-- Decision 152, build 6 of 8: Wrapped, the coach version.
--
-- The coach version gets its own publish state on the season, separate from
-- the member state: three new columns, never read by a member function.
-- Two new tables: the goal a coach picks for next year, and the record of the
-- one email and one push each coach is sent.
--
-- Two functions from build 1 are re-issued (approved by Deanna, 23 Dec 2026),
-- each word for word from migration 450 with one line changed, marked
-- "Build 6": my_coach_wrapped reads the coach state in place of the member
-- state, and wrapped_coach_card_run asks for the next class from the later of
-- now and the day after the season ends. create or replace keeps their grants;
-- the block at the end asserts it. No other existing function changes.
-- No pay figure is read anywhere here. Nothing is added to anon (still exactly
-- sixteen). No job. Nothing here publishes a season or sends anything.
-- =============================================================================

-- ---- 1. The coach state on the season ------------------------------------------------
-- Draft while coach_published_at is null; paused while coach_paused_at is set.
alter table wrapped_seasons
  add column coach_published_at timestamptz,
  add column coach_published_by uuid,
  add column coach_paused_at    timestamptz;

-- ---- 2. The goal a coach picks ---------------------------------------------------------
create table wrapped_coach_goals (
  id            uuid primary key default gen_random_uuid(),
  studio_id     uuid not null references studios (id) on delete cascade,
  season_id     uuid not null references wrapped_seasons (id) on delete cascade,
  instructor_id uuid not null references instructors (id) on delete cascade,
  kind          text not null check (kind in ('full_houses', 'first_timers', 'classes')),
  target        int not null check (target between 1 and 9999),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (season_id, instructor_id)
);
alter table wrapped_coach_goals enable row level security;
create policy wrapped_coach_goals_manager_read on wrapped_coach_goals for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
revoke all on wrapped_coach_goals from public, anon, authenticated;
grant select on wrapped_coach_goals to authenticated;
grant all on wrapped_coach_goals to service_role;

-- ---- 3. What each coach was sent --------------------------------------------------------
-- One row per coach, season and channel, the wrapped_sends shape. Publish writes
-- it once; Resume only sends again a message Pause stopped before it left.
create table wrapped_coach_sends (
  id              uuid primary key default gen_random_uuid(),
  studio_id       uuid not null references studios (id) on delete cascade,
  season_id       uuid not null references wrapped_seasons (id) on delete cascade,
  instructor_id   uuid not null references instructors (id) on delete cascade,
  channel         text not null check (channel in ('email', 'push')),
  state           text not null default 'queued' check (state in ('queued', 'held', 'skipped')),
  attempt         int not null default 1,
  dedupe_key      text not null,
  notification_id uuid references notifications (id) on delete set null,
  queued_at       timestamptz not null default now(),
  unique (season_id, instructor_id, channel)
);
create index wrapped_coach_sends_season on wrapped_coach_sends (season_id, channel, state);
alter table wrapped_coach_sends enable row level security;
create policy wrapped_coach_sends_manager_read on wrapped_coach_sends for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
revoke all on wrapped_coach_sends from public, anon, authenticated;
grant select on wrapped_coach_sends to authenticated;
grant all on wrapped_coach_sends to service_role;

-- ---- 4. The season coaches can see right now ----------------------------------------------
-- The coach twin of wrapped_live_season_run: published to coaches, not paused,
-- and still inside the shown-until window.
create function wrapped_coach_live_season_run(p_studio_id uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select w.id
    from wrapped_seasons w
    join studios s on s.id = w.studio_id
   where w.studio_id = p_studio_id
     and w.coach_published_at is not null
     and w.coach_paused_at is null
     and (now() at time zone s.timezone)::date
           <= coalesce(w.shown_until, (w.ends_on + interval '1 month')::date)
   order by w.ends_on desc, w.id
   limit 1;
$$;

-- ---- 5. The two build 1 functions, one line each -------------------------------------------
create or replace function public.my_coach_wrapped(p_studio_id uuid)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare v_instructor uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  v_instructor := auth_instructor_id(p_studio_id);
  if v_instructor is null then return null; end if;
  v_season := wrapped_coach_live_season_run(p_studio_id);  -- Build 6: the coach state
  if v_season is null then return null; end if;
  return wrapped_coach_card_run(p_studio_id, v_season, v_instructor, now());
end $function$;

create or replace function public.wrapped_coach_card_run(p_studio_id uuid, p_season_id uuid, p_instructor_id uuid, p_as_of timestamp with time zone)
 returns jsonb
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select jsonb_build_object(
           'kind', 'coach',
           'season', jsonb_build_object('id', w.id, 'name', w.name, 'starts_on', w.starts_on,
                                        'ends_on', w.ends_on, 'status', coalesce(w.status, 'draft')),
           'figures', to_jsonb(r))
    from wrapped_seasons w,
         wrapped_coach_rows_run(p_studio_id, p_season_id, p_as_of, greatest(now(), (select (x.ends_on + 1)::timestamp at time zone s.timezone from wrapped_seasons x join studios s on s.id = x.studio_id where x.id = p_season_id))) r  -- Build 6: next class from the later of now and the day after the season ends
   where w.id = p_season_id and w.studio_id = p_studio_id and r.instructor_id = p_instructor_id;
$function$;

-- ---- 6. What the coach page needs beside the figures ----------------------------------------
-- The coach's own name, photo, poster and Pink or Silver choice, the thank-you
-- sign-off, the studio font, the goal already saved, and how many reformers the
-- next class has. The next class id comes from the figures; it only counts when
-- it is that coach's own class at that studio.
create function wrapped_coach_extras_run(p_studio_id uuid, p_season_id uuid, p_instructor_id uuid, p_next_occurrence_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'coach', jsonb_build_object(
             'id', i.id, 'name', i.display_name,
             'first_name', coalesce(nullif(split_part(btrim(i.display_name), ' ', 1), ''), 'Coach'),
             'photo', i.avatar_url, 'poster', i.wrapped_poster_url,
             'silver', coalesce(i.wrapped_style, 'pink') = 'silver'),
           'studio_name', s.name,
           'thanks_from', ws.thanks_from,
           'font', (select jsonb_build_object('regular', f.regular_path, 'italic', f.italic_path)
                      from wrapped_fonts f where f.studio_id = p_studio_id),
           'goal', (select jsonb_build_object('kind', g.kind, 'target', g.target)
                      from wrapped_coach_goals g
                     where g.season_id = ws.id and g.instructor_id = i.id),
           'next_capacity', (select o.capacity from class_occurrences o
                              where o.id = p_next_occurrence_id and o.studio_id = p_studio_id
                                and o.instructor_id = i.id))
    from wrapped_seasons ws
    join studios s on s.id = ws.studio_id
    join instructors i on i.studio_id = s.id and i.id = p_instructor_id
   where ws.id = p_season_id and ws.studio_id = p_studio_id;
$$;

create function my_coach_wrapped_extras(p_studio_id uuid, p_next_occurrence_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_instructor uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  v_instructor := auth_instructor_id(p_studio_id);
  if v_instructor is null then return null; end if;
  v_season := wrapped_coach_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  return wrapped_coach_extras_run(p_studio_id, v_season, v_instructor, p_next_occurrence_id);
end $$;

create function wrapped_coach_preview_extras(p_season_id uuid, p_instructor_id uuid, p_next_occurrence_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager previews Wrapped' using errcode = 'PT403';
  end if;
  return wrapped_coach_extras_run(v_studio, p_season_id, p_instructor_id, p_next_occurrence_id);
end $$;

-- ---- 7. The banner on the coach app's home ---------------------------------------------------
-- Null unless the caller is a coach with figures in a season that is published
-- to coaches and not paused.
create function my_coach_wrapped_home(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_instructor uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  v_instructor := auth_instructor_id(p_studio_id);
  if v_instructor is null then return null; end if;
  v_season := wrapped_coach_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  if not exists (select 1 from wrapped_coach_rows_run(p_studio_id, v_season, now()) r
                  where r.instructor_id = v_instructor) then
    return null;
  end if;
  return (select jsonb_build_object('kind', 'coach',
            'season', jsonb_build_object('id', w.id, 'name', w.name, 'starts_on', w.starts_on, 'ends_on', w.ends_on))
            from wrapped_seasons w where w.id = v_season);
end $$;

-- ---- 8. The coach saves a goal ---------------------------------------------------------------
-- The coach's own, for the season they can see. One row per coach and season;
-- saving again changes it.
create function wrapped_coach_set_goal(p_studio_id uuid, p_kind text, p_target integer)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_instructor uuid; v_season uuid;
begin
  if auth.uid() is null then
    raise exception 'sign in to set a goal' using errcode = 'PT401';
  end if;
  v_instructor := auth_instructor_id(p_studio_id);
  v_season := wrapped_coach_live_season_run(p_studio_id);
  if v_instructor is null or v_season is null
     or not exists (select 1 from wrapped_coach_rows_run(p_studio_id, v_season, now()) r
                     where r.instructor_id = v_instructor) then
    raise exception 'Your Wrapped is not open right now.' using errcode = 'PT403';
  end if;
  if p_kind is null or p_kind not in ('full_houses', 'first_timers', 'classes') then
    raise exception 'Pick full houses, first-timers or classes.' using errcode = 'PT422';
  end if;
  if p_target is null or p_target < 1 or p_target > 9999 then
    raise exception 'Pick a target of at least 1.' using errcode = 'PT422';
  end if;
  insert into wrapped_coach_goals (studio_id, season_id, instructor_id, kind, target)
  values (p_studio_id, v_season, v_instructor, p_kind, p_target)
  on conflict (season_id, instructor_id)
  do update set kind = excluded.kind, target = excluded.target, updated_at = now();
  return jsonb_build_object('kind', p_kind, 'target', p_target);
end $$;

-- ---- 9. Who is told ----------------------------------------------------------------------------
-- Every coach with figures in the season. The email needs a login with an email
-- on the staff row; the push needs a live device at this studio.
create function wrapped_coach_targets_run(p_studio_id uuid, p_season_id uuid)
returns table (instructor_id uuid, coach text, first_name text, classes integer, members integer,
               user_id uuid, email_ok boolean, push_ok boolean)
language sql stable security definer set search_path = public as $$
  select r.instructor_id, r.coach,
         coalesce(nullif(split_part(btrim(r.coach), ' ', 1), ''), 'Coach'),
         r.classes_taught, r.unique_members,
         u.user_id,
         u.user_id is not null and nullif(btrim(coalesce(u.email, '')), '') is not null,
         u.user_id is not null
           and exists (select 1 from device_tokens t
                        where t.user_id = u.user_id and t.studio_id = p_studio_id and t.revoked_at is null)
    from wrapped_coach_rows_run(p_studio_id, p_season_id, now()) r
    left join lateral (
      select ss.user_id, ss.email::text as email
        from instructors i
        join studio_staff ss on ss.id = i.staff_id
       where i.id = r.instructor_id and ss.status = 'active' and ss.user_id is not null
       limit 1) u on true
   order by r.coach, r.instructor_id;
$$;

-- ---- 10. Queue the email and the push ------------------------------------------------------------
-- Publish writes one wrapped_coach_sends row per coach and channel and never a
-- second; Resume only sends again what Pause held.
create function wrapped_coach_queue_run(p_season_id uuid, p_resume boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare ws wrapped_seasons%rowtype; s studios%rowtype; r record; ch text; v_ok boolean;
        v_dedupe text; v_nid uuid; v_tok jsonb; v_title text; v_body text; k text;
        v_psub text; v_pbody text; v_push_on boolean; v_email_on boolean; v_url text;
        n_email int := 0; n_push int := 0;
begin
  select * into ws from wrapped_seasons where id = p_season_id;
  if not found then return null; end if;
  select * into s from studios where id = ws.studio_id;
  select m.subject, m.body into v_psub, v_pbody from wrapped_message_run(ws.studio_id, 'wrapped_coach_ready_push') m;
  v_push_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_coach_ready_push'), true)
               and nullif(btrim(coalesce(v_psub, '')), '') is not null;
  v_email_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_coach_ready'), true);
  v_url := member_portal_url(ws.studio_id, '/instructor/wrapped');

  for r in select t.* from wrapped_coach_targets_run(ws.studio_id, ws.id) t loop
    foreach ch in array array['email', 'push'] loop
      v_ok := case ch when 'email' then r.email_ok and v_email_on else r.push_ok and v_push_on end;
      continue when not coalesce(v_ok, false);
      v_dedupe := null;
      if coalesce(p_resume, false) then
        update wrapped_coach_sends x
           set state = 'queued', attempt = x.attempt + 1, queued_at = now(),
               dedupe_key = 'wrapped_coach_ready:' || ws.id::text || ':' || r.instructor_id::text || ':' || ch || ':' || (x.attempt + 1)::text
         where x.season_id = ws.id and x.instructor_id = r.instructor_id and x.channel = ch and x.state = 'held'
        returning x.dedupe_key into v_dedupe;
      else
        insert into wrapped_coach_sends (studio_id, season_id, instructor_id, channel, dedupe_key)
        values (ws.studio_id, ws.id, r.instructor_id, ch,
                'wrapped_coach_ready:' || ws.id::text || ':' || r.instructor_id::text || ':' || ch || ':1')
        on conflict (season_id, instructor_id, channel) do nothing
        returning dedupe_key into v_dedupe;
      end if;
      continue when v_dedupe is null;

      v_tok := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'classes', r.classes::text, 'classes_word', case when r.classes = 1 then 'class' else 'classes' end,
        'members', r.members::text, 'members_word', case when r.members = 1 then 'member' else 'members' end);
      if ch = 'email' then
        v_nid := null;
        insert into notifications (studio_id, recipient_type, user_id, template_key, channel,
                                   payload, dedupe_key, scheduled_for, status)
        values (ws.studio_id, 'staff', r.user_id, 'wrapped_coach_ready', 'email',
                v_tok || jsonb_build_object('wrapped_url', v_url), v_dedupe, now(), 'scheduled')
        on conflict (dedupe_key) do nothing
        returning id into v_nid;
        if v_nid is null then
          update wrapped_coach_sends set state = 'skipped'
           where season_id = ws.id and instructor_id = r.instructor_id and channel = 'email';
        else
          update wrapped_coach_sends set notification_id = v_nid
           where season_id = ws.id and instructor_id = r.instructor_id and channel = 'email';
          n_email := n_email + 1;
        end if;
      else
        v_title := v_psub; v_body := coalesce(v_pbody, '');
        for k in select jsonb_object_keys(v_tok) loop
          v_title := replace(v_title, '{' || k || '}', v_tok ->> k);
          v_body := replace(v_body, '{' || k || '}', v_tok ->> k);
        end loop;
        -- the template-less push: its own title, message and link, held to
        -- 8:00 when it is quiet hours in the studio
        perform push_enqueue_run(ws.studio_id, null, 'broadcast', null, r.user_id,
                  jsonb_build_object('title', btrim(v_title), 'body', btrim(v_body), 'url', v_url),
                  v_dedupe, push_quiet_shift(s.timezone, now()));
        n_push := n_push + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('emails', n_email, 'pushes', n_push);
end $$;

-- ---- 11. Publish to coaches, pause, resume --------------------------------------------------------
-- Only the three coach columns are written. The member state is never read or
-- changed here.
create function wrapped_coach_set_status(p_season_id uuid, p_action text, p_confirm_early boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_sent jsonb := '{}'::jsonb; v_held int := 0; v_early boolean; n int; v_state text;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager changes Wrapped' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id for update;
  select * into s from studios where id = v_studio;
  v_state := case when ws.coach_published_at is null then 'draft'
                  when ws.coach_paused_at is not null then 'paused' else 'published' end;

  if p_action = 'publish' then
    if v_state <> 'draft' then
      raise exception 'This season is already published to coaches.' using errcode = 'PT409';
    end if;
    v_early := (now() at time zone s.timezone)::date <= ws.ends_on;
    if v_early and not (coalesce(p_confirm_early, false) and coalesce(is_owner(v_studio), false)) then
      raise exception 'The season has not ended yet. Only the owner can publish it early, after confirming a second time.'
        using errcode = 'PT422';
    end if;
    update wrapped_seasons
       set coach_published_at = now(), coach_published_by = auth.uid(), coach_paused_at = null, updated_at = now()
     where id = p_season_id;
    v_sent := wrapped_coach_queue_run(p_season_id, false);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (v_studio, auth.uid(), 'wrapped_season.coach_published', 'wrapped_seasons', p_season_id,
            jsonb_build_object('coach_status', 'draft'),
            jsonb_build_object('coach_status', 'published', 'early', v_early) || v_sent);

  elsif p_action = 'pause' then
    if v_state <> 'published' then
      raise exception 'Only a season published to coaches can be paused.' using errcode = 'PT409';
    end if;
    update wrapped_seasons set coach_paused_at = now(), updated_at = now() where id = p_season_id;
    -- a push or an email still waiting to leave is held, not sent to a page that is hidden
    update push_outbox o
       set status = 'skipped', skip_reason = 'Wrapped paused', done_at = now()
      from wrapped_coach_sends x
     where x.season_id = p_season_id and x.channel = 'push' and x.state = 'queued'
       and o.dedupe_key = x.dedupe_key || ':push' and o.status = 'scheduled';
    update wrapped_coach_sends x set state = 'held'
     where x.season_id = p_season_id and x.channel = 'push' and x.state = 'queued'
       and exists (select 1 from push_outbox o
                    where o.dedupe_key = x.dedupe_key || ':push' and o.status = 'skipped'
                      and o.skip_reason = 'Wrapped paused');
    get diagnostics v_held = row_count;
    update notifications nt
       set status = 'cancelled'
      from wrapped_coach_sends x
     where x.season_id = p_season_id and x.channel = 'email' and x.state = 'queued'
       and nt.id = x.notification_id and nt.status = 'scheduled';
    update wrapped_coach_sends x set state = 'held'
     where x.season_id = p_season_id and x.channel = 'email' and x.state = 'queued'
       and exists (select 1 from notifications nt where nt.id = x.notification_id and nt.status = 'cancelled');
    get diagnostics n = row_count;
    v_held := v_held + n;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (v_studio, auth.uid(), 'wrapped_season.coach_paused', 'wrapped_seasons', p_season_id,
            jsonb_build_object('coach_status', 'published'), jsonb_build_object('coach_status', 'paused', 'held', v_held));

  elsif p_action = 'resume' then
    if v_state <> 'paused' then
      raise exception 'Only a paused coach version can be resumed.' using errcode = 'PT409';
    end if;
    update wrapped_seasons set coach_paused_at = null, updated_at = now() where id = p_season_id;
    v_sent := wrapped_coach_queue_run(p_season_id, true);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (v_studio, auth.uid(), 'wrapped_season.coach_resumed', 'wrapped_seasons', p_season_id,
            jsonb_build_object('coach_status', 'paused'), jsonb_build_object('coach_status', 'published') || v_sent);
  else
    raise exception 'unknown action' using errcode = 'PT422';
  end if;

  return jsonb_build_object(
           'coach_status', (select case when w.coach_published_at is null then 'draft'
                                        when w.coach_paused_at is not null then 'paused' else 'published' end
                              from wrapped_seasons w where w.id = p_season_id),
           'held', v_held) || v_sent;
end $$;

-- ---- 12. The Coaches block on the staff page -------------------------------------------------------
create function wrapped_coach_admin(p_season_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager opens Wrapped' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id;
  select * into s from studios where id = v_studio;
  return jsonb_build_object(
    'coach_status', case when ws.coach_published_at is null then 'draft'
                         when ws.coach_paused_at is not null then 'paused' else 'published' end,
    'coach_published_at', ws.coach_published_at,
    'coach_paused_at', ws.coach_paused_at,
    'before_end', (now() at time zone s.timezone)::date <= ws.ends_on,
    'is_owner', coalesce(is_owner(v_studio), false),
    'coaches', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.instructor_id, 'name', t.coach, 'classes', t.classes,
               'email_ok', t.email_ok, 'push_ok', t.push_ok)
             order by t.coach, t.instructor_id)
        from wrapped_coach_targets_run(v_studio, p_season_id) t), '[]'::jsonb),
    'counts', jsonb_build_object(
      'emailed', (select count(*) from wrapped_coach_sends x where x.season_id = p_season_id and x.channel = 'email' and x.state = 'queued'),
      'pushed', (select count(*) from wrapped_coach_sends x where x.season_id = p_season_id and x.channel = 'push' and x.state = 'queued'),
      'held', (select count(*) from wrapped_coach_sends x where x.season_id = p_season_id and x.state = 'held'),
      'goals', (select count(*) from wrapped_coach_goals g where g.season_id = p_season_id)),
    'test_email', (select ss.email from studio_staff ss
                    where ss.studio_id = v_studio and ss.user_id = auth.uid() and ss.status = 'active'
                    order by ss.id limit 1));
end $$;

-- ---- 13. "Send me a test email", the coach email ----------------------------------------------------
-- To the sender only, with sample figures. It writes no wrapped_coach_sends row.
create function wrapped_coach_send_test(p_season_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_email text; v_fname text; v_notif uuid; v_stripped text[];
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager sends a test' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id;
  select * into s from studios where id = v_studio;
  select ss.email, split_part(coalesce(pr.full_name, ss.email), ' ', 1)
    into v_email, v_fname
    from studio_staff ss left join profiles pr on pr.id = ss.user_id
   where ss.studio_id = v_studio and ss.user_id = auth.uid() and ss.status = 'active'
   order by ss.id limit 1;
  if coalesce(v_email, '') = '' then
    raise exception 'no email on file for your account' using errcode = 'PT422';
  end if;

  insert into notifications (studio_id, recipient_type, member_id, template_key, channel,
                             payload, dedupe_key, scheduled_for, status)
  values (v_studio, 'member', null, 'wrapped_coach_ready', 'email',
          jsonb_build_object(
            'to_email', v_email, 'first_name', coalesce(nullif(v_fname, ''), 'there'),
            'studio_name', s.name, 'season_name', ws.name,
            'classes', '24', 'classes_word', 'classes',
            'members', '60', 'members_word', 'members',
            'wrapped_url', member_portal_url(v_studio, '/instructor/wrapped')),
          'wrapped_coach_test:' || p_season_id::text || ':' || auth.uid()::text || ':'
            || (extract(epoch from clock_timestamp()) * 1000)::bigint,
          now(), 'scheduled')
  returning id into v_notif;

  select r.stripped into v_stripped from render_notification(v_notif) r;
  if v_stripped is not null and array_length(v_stripped, 1) > 0 then
    delete from notifications where id = v_notif;
    raise exception 'This test needs data we could not fill: %',
      array_to_string(v_stripped, ', ') using errcode = 'PT422';
  end if;
  return jsonb_build_object('ok', true, 'to_email', v_email, 'classes', 24, 'sample', true);
end $$;

-- ---- 14. The two templates ----------------------------------------------------------------------------
-- wrapped_coach_ready is the email. wrapped_coach_ready_push is the push that
-- goes with it: its subject is the push's title and its body the push's message.
insert into notification_templates (key, subject, text_body, html_body, note) values
('wrapped_coach_ready', '{first_name}, the coach edition of {season_name} is here',
'Hi {first_name},

The coach edition of {season_name} is ready. You taught {classes} {classes_word} this season for {members} {members_word}.

We put your season together for you: your classes, your first-timers and your signature class.

[Open my Wrapped]({wrapped_url}){button}

Thank you!

{studio_name}',
'<p>Hi {first_name},</p><p>The coach edition of {season_name} is ready. You taught {classes} {classes_word} this season for {members} {members_word}.</p><p>We put your season together for you: your classes, your first-timers and your signature class.</p><p><a href="{wrapped_url}">Open my Wrapped</a></p><p>Thank you!</p><p>{studio_name}</p>',
'Decision 152. Once per coach per season, when the studio publishes Wrapped to coaches. Coaches with a login and classes in the season.'),
('wrapped_coach_ready_push', 'The coach edition of {season_name} is here',
'{first_name}, you taught {classes} {classes_word} this season. Open your Wrapped.',
'<p>{first_name}, you taught {classes} {classes_word} this season. Open your Wrapped.</p>',
'Decision 152. The push sent with the coach Wrapped email. The subject is the push title, the body is the push message.');

-- Reform's own wording, approved by Deanna on 23 Dec 2026.
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body_text, v.body_html
  from studios s
 cross join (values
  ('wrapped_coach_ready', '{first_name}, your RPC Wrapped: Coach Edition is here!',
'Hi Coach {first_name},

Your RPC Wrapped: Coach Edition is ready! You taught {classes} {classes_word} this season and moved {members} {members_word} on the reformer.

We put your whole season together for you: your classes, your first-timers and your signature class.

[Open my Wrapped]({wrapped_url}){button}

Thank you!

RPC Studio',
'Hi Coach {first_name},

Your RPC Wrapped: Coach Edition is ready! You taught {classes} {classes_word} this season and moved {members} {members_word} on the reformer.

We put your whole season together for you: your classes, your first-timers and your signature class.

Open my Wrapped: {wrapped_url}

Thank you!

RPC Studio',
'<p>Hi Coach {first_name},</p>
<p>Your RPC Wrapped: Coach Edition is ready! You taught {classes} {classes_word} this season and moved {members} {members_word} on the reformer.</p>
<p>We put your whole season together for you: your classes, your first-timers and your signature class.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{wrapped_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my Wrapped</a></td></tr></table>
<p>Thank you!</p>
<p>RPC Studio</p>'),
  ('wrapped_coach_ready_push', 'Your RPC Wrapped: Coach Edition is here!🎀',
'Coach {first_name}, you taught {classes} {classes_word} this season. Tap to open your Wrapped.',
'Coach {first_name}, you taught {classes} {classes_word} this season. Tap to open your Wrapped.',
'<p>Coach {first_name}, you taught {classes} {classes_word} this season. Tap to open your Wrapped.</p>')
 ) as v (key, subject, body, body_text, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 15. Grants, by OID, and what must be true afterwards --------------------------------------------
do $$
declare f record; n int := 0;
        v_open text[] := array['my_coach_wrapped_extras', 'wrapped_coach_preview_extras', 'my_coach_wrapped_home',
                               'wrapped_coach_set_goal', 'wrapped_coach_set_status', 'wrapped_coach_admin',
                               'wrapped_coach_send_test'];
        v_closed text[] := array['wrapped_coach_live_season_run', 'wrapped_coach_extras_run',
                                 'wrapped_coach_targets_run', 'wrapped_coach_queue_run'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname = any (v_open || v_closed)
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any (v_open) then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 11 then raise exception 'expected 11 new functions, found %', n; end if;

  -- the two re-issued functions keep exactly the grants build 1 gave them
  if has_function_privilege('anon', 'my_coach_wrapped(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'my_coach_wrapped(uuid)', 'execute')
     or not has_function_privilege('service_role', 'my_coach_wrapped(uuid)', 'execute') then
    raise exception 'my_coach_wrapped must stay open to signed-in people only';
  end if;
  if has_function_privilege('anon', 'wrapped_coach_card_run(uuid, uuid, uuid, timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'wrapped_coach_card_run(uuid, uuid, uuid, timestamptz)', 'execute')
     or not has_function_privilege('service_role', 'wrapped_coach_card_run(uuid, uuid, uuid, timestamptz)', 'execute') then
    raise exception 'wrapped_coach_card_run must stay closed to client roles';
  end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 23 then raise exception 'signed-in people should reach exactly twenty-three Wrapped functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;

  if has_table_privilege('anon', 'wrapped_coach_goals', 'select') or has_table_privilege('anon', 'wrapped_coach_sends', 'select')
     or has_table_privilege('authenticated', 'wrapped_coach_goals', 'insert')
     or has_table_privilege('authenticated', 'wrapped_coach_sends', 'insert') then
    raise exception 'the two coach tables are written only through functions';
  end if;
  if (select count(*) from notification_templates where key in ('wrapped_coach_ready', 'wrapped_coach_ready_push')) <> 2 then
    raise exception 'the two coach templates must exist';
  end if;
  -- nothing here publishes: every season is still draft to coaches
  if exists (select 1 from wrapped_seasons where coach_published_at is not null or coach_paused_at is not null) then
    raise exception 'no season may be published to coaches by this migration';
  end if;
end $$;
