-- =============================================================================
-- 444: Decision 135 (a). No delete without a WHERE.
-- re-issues: push_broadcast_fire_run(uuid), notify_open_shifts(), sweep_commitments(), rebuild_dirty_public_schedules()
-- =============================================================================
-- The app's connection refuses a DELETE or UPDATE without a WHERE, inside
-- functions too, so Send now failed. Each scratch list now carries the id it
-- belongs to, and every delete and read names it. Same results, same grants.

CREATE OR REPLACE FUNCTION public.push_broadcast_fire_run(p_broadcast_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b push_broadcasts%rowtype; r record; v_sent int := 0; v_skipped int := 0;
begin
  select * into b from push_broadcasts where id = p_broadcast_id and status = 'scheduled' for update skip locked;
  if not found then return null; end if;

  create temp table if not exists _pb_now (broadcast_id uuid, member_id uuid, user_id uuid, primary key (broadcast_id, member_id)) on commit drop;
  delete from _pb_now where broadcast_id = b.id;
  insert into _pb_now select b.id, a.member_id, a.user_id from push_broadcast_audience_run(b.studio_id, b.audience) a
  on conflict do nothing;

  update push_broadcast_recipients pr set outcome = 'skipped', skip_reason = 'no longer qualifies', decided_at = now()
   where pr.broadcast_id = b.id and pr.outcome = 'pending'
     and not exists (select 1 from _pb_now n where n.broadcast_id = b.id and n.member_id = pr.member_id);
  insert into push_broadcast_recipients (broadcast_id, studio_id, member_id, user_id)
  select b.id, b.studio_id, n.member_id, n.user_id from _pb_now n where n.broadcast_id = b.id
  on conflict (broadcast_id, member_id) do nothing;

  for r in select pr.member_id, coalesce(n.user_id, pr.user_id) as user_id
             from push_broadcast_recipients pr join _pb_now n on n.broadcast_id = b.id and n.member_id = pr.member_id
            where pr.broadcast_id = b.id and pr.outcome = 'pending'
  loop
    if exists (select 1 from push_broadcast_recipients o
                where o.member_id = r.member_id and o.outcome = 'queued' and o.broadcast_id <> b.id
                  and o.decided_at > now() - interval '24 hours') then
      update push_broadcast_recipients set outcome = 'skipped', skip_reason = 'had a push in the last 24 hours',
             decided_at = now() where broadcast_id = b.id and member_id = r.member_id;
      continue;
    end if;
    update push_broadcast_recipients set outcome = 'queued', user_id = r.user_id, decided_at = now()
     where broadcast_id = b.id and member_id = r.member_id;
    perform push_enqueue_run(b.studio_id, null, 'broadcast', r.member_id, r.user_id,
      jsonb_build_object('broadcast_id', b.id, 'title', b.title, 'body', b.body, 'url', b.link_url),
      'broadcast:' || b.id::text || ':' || r.member_id::text, now());
  end loop;

  select count(*) filter (where outcome = 'queued')::int, count(*) filter (where outcome = 'skipped')::int
    into v_sent, v_skipped from push_broadcast_recipients where broadcast_id = b.id;
  update push_broadcasts set status = 'sent', fired_at = now(), sent_count = v_sent, skipped_count = v_skipped,
         updated_at = now() where id = b.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (b.studio_id, b.created_by, 'push_broadcast.sent', 'push_broadcasts', b.id,
          jsonb_build_object('title', b.title, 'audience', b.audience_label, 'count', v_sent,
                             'skipped', v_skipped, 'sent_at', now()));
  return jsonb_build_object('sent', v_sent, 'skipped', v_skipped);
end $function$;

CREATE OR REPLACE FUNCTION public.notify_open_shifts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  st record; d record; v_tz text;
  n_studios int := 0; n_told int := 0; n_shifts int := 0;
  v_uncontactable jsonb := '[]'::jsonb;
begin
  if not is_service_context() then
    raise exception 'the open-shift alert is a background job' using errcode = 'PT403';
  end if;

  for st in
    select s.id, s.name, s.timezone from studios s where s.status = 'active' order by s.id
  loop
    v_tz := st.timezone;
    create temporary table if not exists _os (studio_id uuid, occ_id uuid, occ_name text, class_type_id uuid,
                                              starts_at timestamptz, ends_at timestamptz, local_when text, booked int)
      on commit drop;
    delete from _os where studio_id = st.id;
    insert into _os
    select st.id, o.id, o.name, o.class_type_id, o.starts_at, o.ends_at,
           to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock_s(o.starts_at, st.id), o.booked_count
      from class_occurrences o
     where o.studio_id = st.id
       and o.status = 'scheduled'
       and o.staffing = 'open'
       and o.starts_at > now()
       and o.shift_opened_at is not null
       and o.shift_alert_sent_at is null
       and month_published(o.studio_id, o.starts_at)   -- 149: never email a draft month
       and not coalesce(month_coaches_pending(o.studio_id, o.starts_at), false);   -- 139 (4)

    if not exists (select 1 from _os where studio_id = st.id) then continue; end if;
    n_shifts := n_shifts + (select count(*) from _os where studio_id = st.id);

    for d in
      select i.id as instructor_id, i.display_name,
             instructor_user_id(i.id) as user_id,
             string_agg(
               case when av.ok
                 then '  ' || _os.local_when || ' — ' || _os.occ_name
                      || case when _os.booked > 0 then ' (' || _os.booked || ' booked)' else '' end
                 else '  ' || _os.local_when || ' — ' || _os.occ_name
                      || ' — outside the hours you gave us'
               end,
               E'\n' order by av.ok desc, _os.starts_at) as lines,
             count(*) as n,
             md5(string_agg(_os.occ_id::text, ',' order by _os.occ_id)) as fingerprint
        from instructors i
        join _os on _os.studio_id = st.id and instructor_qualified(i.id, _os.class_type_id)
        cross join lateral (
          select instructor_valid_on(i.id, (_os.starts_at at time zone v_tz)::date)
                 and instructor_available_at(i.id, _os.starts_at, _os.ends_at) as ok
        ) av
       where i.studio_id = st.id and i.status = 'active'
       group by i.id, i.display_name
    loop
      if d.user_id is null then
        v_uncontactable := v_uncontactable || jsonb_build_object(
          'studio_id', st.id, 'name', d.display_name);
        continue;
      end if;
      if queue_shift_notice(st.id, d.user_id, 'open_shifts_available',
           jsonb_build_object('instructor_name', d.display_name, 'studio_name', st.name,
             'count', d.n, 'plural', case when d.n = 1 then '' else 'es' end, 'lines', d.lines,
             'href', coalesce(nullif(notification_setting('member_app_origin'), ''),
                              'https://' || (select slug from studios where id = st.id) || '.studiior.app')
                     || '/instructor/shifts'),
           'open_shifts:' || d.instructor_id || ':' || d.fingerprint) is not null
      then
        n_told := n_told + 1;
      end if;
    end loop;
    update class_occurrences set shift_alert_sent_at = now()
     where studio_id = st.id and staffing = 'open' and shift_alert_sent_at is null
       and starts_at > now() and month_published(studio_id, starts_at)
       and not coalesce(month_coaches_pending(studio_id, starts_at), false);
    n_studios := n_studios + 1;
  end loop;

  return jsonb_build_object('studios', n_studios, 'shifts', n_shifts,
                            'told', n_told, 'uncontactable', v_uncontactable);
end $function$;

CREATE OR REPLACE FUNCTION public.sweep_commitments()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  st record; r record; d record; v_job uuid; v_tz text;
  n_comm int := 0; n_not int := 0; n_studios int := 0; n_told int := 0; n_start int := 0;
  n_held int := 0;
  v_res jsonb; v_key text; v_block jsonb; v_payload jsonb;
  v_maxcut timestamptz; v_sched timestamptz;
begin
  if not is_service_context() then
    raise exception 'the commitment sweep is a background job' using errcode = 'PT403';
  end if;

  for st in
    select s.id, s.name, s.timezone
      from studios s
      join studio_settings cfg on cfg.studio_id = s.id
     where s.status = 'active'
       and (coalesce(cfg.guarantees_enabled, false) or coalesce(cfg.flex_enabled, false))
     order by s.id
  loop
    n_studios := n_studios + 1;
    v_tz := st.timezone;

    -- job_runs RECORDS the pass and counts attempts. It does not gate it: core's
    -- cutoff is a rolling offset, so there is a decision point at every hour of
    -- the day, and a once-a-day claim would answer only the first of them. The
    -- idempotency is each occurrence's own state.
    insert into job_runs (job_key, run_for, status)
    values ('commitments:' || st.id, (now() at time zone v_tz)::date, 'running')
    on conflict (job_key, run_for) do update
       set attempts = job_runs.attempts + 1, started_at = now(), status = 'running'
    returning id into v_job;

    -- What this pass decided, per instructor and per the class's STUDIO-LOCAL
    -- START DATE — so the digest is one email per instructor per day (Decision
    -- 101), not one per pass. occ_date is the day the digest is "for".
    create temporary table if not exists _decided (
      studio_id uuid, instructor_id uuid, user_id uuid, occ_id uuid, occ_date date, decision text
    ) on commit drop;
    delete from _decided where studio_id = st.id;

    -- Decision 129: a held-open class's FINAL cut-off is the minute sweep's
    -- (sweep_late_flex), never this pass's, so the digest is not rebuilt then.
    for r in select * from commitment_pending(st.id)
              where past_due and cutoff_shape is distinct from 'late_flex' loop
      v_res := evaluate_commitment(r.occ_id);
      if v_res ? 'decision' then
        if v_res ->> 'decision' = 'committed' then n_comm := n_comm + 1;
        elsif v_res ->> 'decision' = 'held_open' then n_held := n_held + 1;
        else n_not := n_not + 1; end if;
        insert into _decided values (
          st.id, r.instructor_id, instructor_user_id(r.instructor_id), r.occ_id,
          (select (o.starts_at at time zone v_tz)::date
             from class_occurrences o where o.id = r.occ_id),
          v_res ->> 'decision');
      end if;
    end loop;

    -- Decision 101: ONE instructor_daily_digest per instructor with a login per
    -- class-start date that had a class decided this pass. The payload is rebuilt
    -- from the full picture for that (instructor, date) — committed classes and
    -- unmet-minimum cancellations — so later passes that decide another class on
    -- the same day refresh a still-pending digest rather than sending a second.
    -- DEDUPED ON (instructor, date). Scheduled for the LATEST cut-off among the
    -- instructor's classes that day, so it delivers once, complete, after the
    -- last class is decided (the evening-before shape lands in one pass; the
    -- rolling-core shape fills in across passes and delivers at the last cutoff).
    for d in
      select distinct instructor_id, user_id, occ_date
        from _decided _d
       where studio_id = st.id and user_id is not null and occ_date is not null
    loop
      v_block := instructor_digest_block(st.id, d.instructor_id, d.occ_date);

      select max(g.cutoff_at) into v_maxcut
        from class_occurrences o
        cross join lateral occurrence_guarantee_run(o.id) g
       where o.studio_id = st.id and o.instructor_id = d.instructor_id
         and (o.starts_at at time zone v_tz)::date = d.occ_date
         and o.status in ('scheduled','cancelled')
         and g.cutoff_at is not null
         -- Decision 129: a final cut-off never delays the digest.
         and g.cutoff_shape is distinct from 'late_flex';
      v_sched := greatest(now(), coalesce(v_maxcut, now()));

      v_payload := v_block || jsonb_build_object(
        'instructor_name', coalesce((select display_name from instructors i where i.id = d.instructor_id), 'there'),
        'studio_name', st.name,
        -- The pay line already used today ("you're paid on who's checked in").
        'pay_line', 'You''re paid on who''s checked in.',
        'schedule_link', instructor_portal_url(st.id, '/instructor/schedule'));

      v_key := 'instructor_digest:' || d.instructor_id || ':' || d.occ_date;
      if studio_template_enabled(st.id, 'instructor_daily_digest') then
        insert into notifications (studio_id, recipient_type, user_id, template_key,
                                   channel, payload, dedupe_key, scheduled_for, status)
        values (st.id, 'staff', d.user_id, 'instructor_daily_digest', 'email',
                v_payload, v_key, v_sched, 'scheduled')
        on conflict (dedupe_key) do update
           set payload = excluded.payload, scheduled_for = excluded.scheduled_for
         where notifications.status = 'scheduled';
        n_told := n_told + 1;
      end if;
    end loop;

    -- DECISION 32: true up committed classes that have started. A late booker
    -- after the pay cutoff adds a body the commit snapshot never saw; the
    -- greater-of pays for them. Stamped once (booked_at_start null is the gate),
    -- so a re-run is a no-op. `always` classes match too and cost nothing — their
    -- cutoff count already IS the start count, so the delta is zero.
    for r in
      select o.id
        from class_occurrences o
       where o.studio_id = st.id
         and o.status = 'scheduled'
         and o.committed_at is not null
         and o.booked_at_start is null
         and o.starts_at <= now()
    loop
      perform snapshot_start_headcount(r.id);
      n_start := n_start + 1;
    end loop;

    update job_runs set status = 'done', finished_at = now(), error = null where id = v_job;
  end loop;

  return jsonb_build_object('studios', n_studios, 'committed', n_comm,
                            'not_running', n_not, 'held_open', n_held, 'instructors_told', n_told,
                            'start_snapshots', n_start);
end $function$;

CREATE OR REPLACE FUNCTION public.rebuild_dirty_public_schedules()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; n int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for r in delete from public_schedule_dirty
            where slug in (select q.slug from public_schedule_dirty q) returning slug loop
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
end $function$;

do $$
declare f text;
begin
  foreach f in array array['push_broadcast_fire_run(uuid)', 'notify_open_shifts()', 'sweep_commitments()',
                           'rebuild_dirty_public_schedules()'] loop
    if has_function_privilege('anon', f::regprocedure, 'execute')
       or has_function_privilege('authenticated', f::regprocedure, 'execute') then
      raise exception '444: % is reachable by a client role', f;
    end if;
  end loop;
end $$;
