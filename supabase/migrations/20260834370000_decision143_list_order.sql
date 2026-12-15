-- re-issues: instructor_week(uuid, date), instructor_week(uuid, date, date), instructor_pending_claims(uuid), instructor_assignment_requests(uuid), instructor_open_classes(uuid), instructor_claimable(uuid, date), instructor_time_off_classes(date, date), my_month_roster(uuid, date), cover_available_to(uuid), schedule_range(uuid, date, date), member_book_list(uuid, uuid, timestamptz, timestamptz, timestamptz, timestamptz, date, date), dashboard_today_classes(uuid, date), dashboard_occupancy_30d(uuid), flex_pending(uuid), availability_conflicts(uuid), demand_slot_classes(uuid), creator_home_run(uuid, uuid)
--
-- 425, Decision 143: dated lists are ordered by start time, then id. Each body is
-- the newest definition with only its ORDER BY changed: a unique last key is added
-- (flex_pending, which had no ORDER BY, gains one). No row, column or value
-- changes. CREATE OR REPLACE keeps every grant; the block at the end proves the
-- grants and the anon surface are exactly as they were.

create temporary table d143_acl on commit drop as
  select p.oid::regprocedure::text as sig, p.proacl::text as acl, p.prosecdef, p.provolatile, p.proconfig
    from pg_proc p where p.pronamespace = 'public'::regnamespace;

CREATE OR REPLACE FUNCTION public.instructor_week(p_instructor_id uuid, p_week_start date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_tz text; v_week date; v_fmt text; v_conf boolean;
begin
  select i.studio_id, s.timezone into v_studio, v_tz
    from instructors i join studios s on s.id = i.studio_id where i.id = p_instructor_id;
  if v_studio is null then
    raise exception 'no such instructor' using errcode = 'PT404';
  end if;
  if not coalesce(is_manager_up(v_studio), false)
     and p_instructor_id is distinct from auth_instructor_id(v_studio)
     and not is_service_context() then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  select coalesce(time_format, '24h'), coalesce(assignment_confirmations, false)
    into v_fmt, v_conf from studio_settings where studio_id = v_studio;
  v_fmt := coalesce(v_fmt, '24h');

  v_week := coalesce(p_week_start,
                     studio_week_start(v_studio, (now() at time zone v_tz)::date));

  return jsonb_build_object(
    'instructor_id', p_instructor_id,
    'week_start', v_week,
    'week_end', v_week + 6,
    'confirmations_on', v_conf,
    'classes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'occurrence_id', o.id,
               'name', o.name,
               'starts_at', o.starts_at,
               'local', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock(o.starts_at, v_tz, v_fmt),
               'booked', o.booked_count,
               'confirmed', o.instructor_confirmed_at is not null,
               'cover_status', cr.status)
             order by o.starts_at, o.id)
        from class_occurrences o
        left join lateral (
          select status from cover_requests c
           where c.occurrence_id = o.id and c.status in ('pending','approved')
           order by c.requested_at desc limit 1) cr on true
       where o.instructor_id = p_instructor_id
         and o.status = 'scheduled'
         and (o.starts_at at time zone v_tz)::date between v_week and v_week + 6
         and month_published(v_studio, o.starts_at)
    ), '[]'::jsonb),
    'unanswered', (
      select count(*) from class_occurrences o
       where o.instructor_id = p_instructor_id
         and o.status = 'scheduled'
         and o.instructor_confirmed_at is null
         and (o.starts_at at time zone v_tz)::date between v_week and v_week + 6
         and month_published(v_studio, o.starts_at)
         and not exists (select 1 from cover_requests c
                          where c.occurrence_id = o.id and c.status in ('pending','approved'))));
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_week(p_instructor_id uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_tz text; v_rows jsonb; v_opens int; v_closes int; v_enforced boolean; v_fmt text; v_conf boolean;
begin
  select i.studio_id into v_studio from instructors i where i.id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  if not (is_this_instructor(p_instructor_id) or is_manager_up(v_studio)) then
    raise exception 'that is somebody else''s week' using errcode = 'PT403';
  end if;
  select s.timezone into v_tz from studios s where s.id = v_studio;
  select coalesce(checkin_opens_minutes_before, 60), coalesce(checkin_closes_minutes_after, 30),
         coalesce(checkin_window_enforced, true), coalesce(time_format, '24h'),
         coalesce(assignment_confirmations, false)
    into v_opens, v_closes, v_enforced, v_fmt, v_conf from studio_settings where studio_id = v_studio;
  v_fmt := coalesce(v_fmt, '24h');

  select coalesce(jsonb_agg(to_jsonb(x) order by x.starts_at, x.occurrence_id), '[]'::jsonb)
    into v_rows from (
    select o.id as occurrence_id, o.name, o.starts_at, o.ends_at,
           (o.starts_at at time zone v_tz)::date as local_date,
           fmt_clock(o.starts_at, v_tz, v_fmt) as local_start,
           fmt_clock(o.ends_at,   v_tz, v_fmt) as local_end,
           r.name as room_name, o.capacity, o.booked_count, o.waitlist_count,
           o.status::text as status, o.cancellation_reason,
           o.cancellation_cause::text as cancellation_cause,
           o.flex, o.minimum_bookings, o.committed_at is not null as committed,
           (select g.tier::text from occurrence_guarantee_run(o.id) g) as tier,
           (select case when d.deadline_at is null then null
                        else fmt_clock(d.deadline_at, v_tz, v_fmt)
                             || ' ' || to_char(d.deadline_at at time zone v_tz, 'FMDy') end
              from flex_deadline_for_run(o.id) d) as flex_deadline_short,
           o.instructor_confirmed_at is not null as confirmed,
           o.instructor_checked_in_at is not null as checked_in,
           -- Decision 82 STEP 2(b): how many members are checked in, shown once
           -- check-in has opened. booked_count is already above.
           (select count(*) from check_ins ci where ci.occurrence_id = o.id)::int as checkin_count,
           (not coalesce(v_enforced, true)
            or (now() >= o.starts_at - make_interval(mins => coalesce(v_opens,60))
                and now() <= o.ends_at + make_interval(mins => coalesce(v_closes,30)))) as checkin_open,
           exists (select 1 from cover_requests c
                    where c.occurrence_id = o.id and c.status in ('pending','accepted_pending')) as cover_requested
      from class_occurrences o
      left join rooms r on r.id = o.room_id
     where o.studio_id = v_studio and o.instructor_id = p_instructor_id
       and (o.starts_at at time zone v_tz)::date between p_from and p_to
       and month_published(v_studio, o.starts_at)) x;

  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'timezone', v_tz, 'classes', v_rows,
    'confirmations_on', v_conf,
    -- Decision 82 STEP 1: the first week from this one onward holding a class,
    -- so /instructor/schedule needs no separate instructor_next_teaching_week
    -- wave — it lands the current week and only queries again when it is empty.
    -- Inlined (not a call to the guarded instructor_next_teaching_week) so this
    -- adds no subject-identity guard inside instructor_week: studio_week_start of
    -- the earliest future published scheduled class for this instructor.
    'next_teaching_week', (
      select case when min((o.starts_at at time zone v_tz)::date) is null then null
                  else studio_week_start(v_studio, min((o.starts_at at time zone v_tz)::date)) end
        from class_occurrences o
       where o.instructor_id = p_instructor_id and o.status = 'scheduled'
         and (o.starts_at at time zone v_tz)::date >= studio_week_start(v_studio, (now() at time zone v_tz)::date)
         and month_published(v_studio, o.starts_at)),
    'state', case when jsonb_array_length(v_rows) = 0 then 'empty' else 'ok' end,
    'empty_hint', 'Classes you''re down to teach appear here as soon as the studio schedules them; open classes you can take are under Open classes.');
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_pending_claims(p_instructor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_tz text;
begin
  select i.studio_id, s.timezone into v_studio, v_tz
    from instructors i join studios s on s.id = i.studio_id
   where i.id = p_instructor_id;
  if v_studio is null then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  if not is_manager_up(v_studio)
     and p_instructor_id is distinct from auth_instructor_id(v_studio)
     and not is_service_context() then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'occurrence_id', o.id,
      'name', o.name,
      'local_date',  to_char((o.starts_at at time zone v_tz)::date, 'YYYY-MM-DD'),
      'local_start', to_char(o.starts_at at time zone v_tz, 'HH24:MI'),
      'local_end',   to_char(o.ends_at   at time zone v_tz, 'HH24:MI'),
      'room_name',   r.name,
      'capacity',    o.capacity,
      'booked_count', o.booked_count
    ) order by o.starts_at, o.id)
    from shift_applications sa
    join class_occurrences o on o.id = sa.occurrence_id
    left join rooms r on r.id = o.room_id
   where sa.instructor_id = p_instructor_id
     and sa.status = 'pending'
     and o.status = 'scheduled'
     and o.starts_at >= now()
  ), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_assignment_requests(p_instructor_id uuid)
 RETURNS TABLE(occurrence_id uuid, name text, local_date date, local_start text, local_end text, room_name text, series_id uuid, series_name text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_tz text;
begin
  select studio_id into v_studio from instructors where id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(v_studio), false)
     and p_instructor_id is distinct from auth_instructor_id(v_studio)
     and not is_service_context() then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  -- Decision 58: the switch silences the whole confirmation surface. Nothing is
  -- deleted; turning it back on resumes exactly where it left off.
  if not coalesce((select assignment_confirmations from studio_settings where studio_id = v_studio), false) then
    return;
  end if;
  select timezone into v_tz from studios where id = v_studio;
  return query
  select o.id, o.name, (o.starts_at at time zone v_tz)::date,
         to_char(o.starts_at at time zone v_tz, 'HH24:MI'),
         to_char(o.ends_at   at time zone v_tz, 'HH24:MI'),
         r.name, o.series_id, ser.name
    from class_occurrences o
    left join rooms r on r.id = o.room_id
    left join class_series ser on ser.id = o.series_id
   where o.instructor_id = p_instructor_id and o.status = 'scheduled'
     and o.starts_at > now()
     and o.assignment_requested_at is not null and o.assignment_confirmed_at is null
     and month_published(v_studio, o.starts_at)
   order by o.starts_at, o.id;
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_open_classes(p_instructor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_tz text; v_fmt text; v_res jsonb; v_directed jsonb;
begin
  select studio_id into v_studio from instructors where id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  if not (is_manager_up(v_studio) or is_this_instructor(p_instructor_id) or is_service_context()) then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = v_studio;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = v_studio;
  v_fmt := coalesce(v_fmt, '24h');

  select coalesce(jsonb_agg(x order by x.starts_at, x.occurrence_id), '[]'::jsonb) into v_res
  from (
    select o.id as occurrence_id, o.name, o.starts_at,
           (o.starts_at at time zone v_tz)::date as local_date,
           fmt_clock(o.starts_at, v_tz, v_fmt) as local_start,
           to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon')
             || ', ' || fmt_clock(o.starts_at, v_tz, v_fmt) as when_label,
           r.name as room_name, o.booked_count, o.capacity,
           (select g.tier::text from occurrence_guarantee_run(o.id) g) as tier,
           (select case when d.deadline_at is null then null
                        else fmt_clock(d.deadline_at, v_tz, v_fmt)
                             || ' ' || to_char(d.deadline_at at time zone v_tz, 'FMDy') end
              from flex_deadline_for_run(o.id) d) as flex_deadline_short
      from class_occurrences o
      left join rooms r on r.id = o.room_id
     where o.studio_id = v_studio and o.staffing = 'open' and o.status = 'scheduled'
       and o.starts_at > now()
       and month_published(v_studio, o.starts_at)
       -- Decision 139 (b) part 1: closed to coaches until they are told.
       and not coalesce(month_coaches_pending(v_studio, o.starts_at), false)
     order by o.starts_at, o.id
     limit 40
  ) x;

  -- Decision 58: cover requests DIRECTED to this instructor — "{Name} asked you
  -- to cover …". Covers directed to someone else are hidden until they open.
  select coalesce(jsonb_agg(x order by x.starts_at, x.request_id), '[]'::jsonb) into v_directed
  from (
    select cr.id as request_id, o.id as occurrence_id, o.name, o.starts_at,
           (o.starts_at at time zone v_tz)::date as local_date,
           fmt_clock(o.starts_at, v_tz, v_fmt) as local_start,
           to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon')
             || ', ' || fmt_clock(o.starts_at, v_tz, v_fmt) as when_label,
           rm.name as room_name, o.booked_count, o.capacity,
           req.display_name as asked_by_name,
           (select g.tier::text from occurrence_guarantee_run(o.id) g) as tier,
           (select case when d.deadline_at is null then null
                        else fmt_clock(d.deadline_at, v_tz, v_fmt)
                             || ' ' || to_char(d.deadline_at at time zone v_tz, 'FMDy') end
              from flex_deadline_for_run(o.id) d) as flex_deadline_short
      from cover_requests cr
      join class_occurrences o on o.id = cr.occurrence_id
      join instructors req on req.id = cr.instructor_id
      left join rooms rm on rm.id = o.room_id
     where cr.studio_id = v_studio and cr.status = 'pending'
       and cr.asked_instructor_id = p_instructor_id
       and o.status = 'scheduled' and o.starts_at > now()
       and month_published(v_studio, o.starts_at)
       -- Decision 139 (b) part 1: closed to coaches until they are told.
       and not coalesce(month_coaches_pending(v_studio, o.starts_at), false)
     order by o.starts_at
  ) x;

  -- Decision 139 (b): the months this coach is being kept out of, by name, so
  -- the screen can say so instead of showing an empty list with no reason.
  return jsonb_build_object('classes', v_res, 'directed_covers', v_directed,
    'closed_months', coalesce((
      select jsonb_agg(to_char(sp.month, 'FMMonth') order by sp.month)
        from schedule_publications sp
       where sp.studio_id = v_studio
         and coalesce(sp.opened_early, false) and sp.coaches_told_at is null
         and sp.month >= date_trunc('month', now() at time zone v_tz)::date), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_claimable(p_instructor_id uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio uuid; v_tz text; v_from timestamptz; v_to timestamptz; v_list jsonb;
begin
  select studio_id into v_studio from instructors where id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  if not (is_manager_up(v_studio) or is_this_instructor(p_instructor_id) or is_service_context()) then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = v_studio;

  if not instructor_can_claim_month(p_instructor_id, p_month) then
    return jsonb_build_object('can_claim', false, 'reason', 'no_availability',
      'month', to_char(p_month, 'YYYY-MM'),
      'standing', instructor_week_claim_load(p_instructor_id, now()));
  end if;

  v_from := greatest(now(), (date_trunc('month', p_month))::date::timestamp at time zone v_tz);
  v_to   := (date_trunc('month', p_month) + interval '1 month')::date::timestamp at time zone v_tz;

  select coalesce(jsonb_agg(x order by x.starts_at, x.id), '[]'::jsonb) into v_list
  from (
    select
      o.id, o.starts_at,
      to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD') as date,
      to_char(o.starts_at at time zone v_tz, 'HH24:MI')    as time,
      ct.name as class_name, ct.duration_minutes, r.name as room,
      greatest(o.capacity - o.booked_count, 0) as spaces_left, o.capacity,
      occurrence_claim_tier(o.id) as tier,
      instructor_qualified(p_instructor_id, o.class_type_id) as qualified,
      instructor_available_at(p_instructor_id, o.starts_at, o.ends_at) as available,
      instructor_valid_on(p_instructor_id, (o.starts_at at time zone v_tz)::date) as valid,
      -- The class's OWN studio week: core held-or-claimed, for the confirm popup.
      (instructor_week_claim_load(p_instructor_id, o.starts_at) ->> 'core')::int as week_core,
      exists (select 1 from shift_applications sa
               where sa.occurrence_id = o.id and sa.instructor_id = p_instructor_id
                 and sa.status in ('pending','approved')) as mine,
      exists (
        select 1 from class_occurrences h
         where h.id <> o.id and h.status = 'scheduled'
           and tstzrange(h.starts_at, h.ends_at) && tstzrange(o.starts_at, o.ends_at)
           and (h.instructor_id = p_instructor_id
                or exists (select 1 from shift_applications sa2
                            where sa2.occurrence_id = h.id and sa2.instructor_id = p_instructor_id
                              and sa2.status = 'pending'))
      ) as clashes
    from class_occurrences o
    join class_types ct on ct.id = o.class_type_id
    left join rooms r on r.id = o.room_id
    where o.studio_id = v_studio and o.status = 'scheduled' and o.staffing = 'open'
      and o.starts_at >= v_from and o.starts_at < v_to
      and month_published(v_studio, o.starts_at)
      and instructor_valid_on(p_instructor_id, (o.starts_at at time zone v_tz)::date)
  ) x;

  return jsonb_build_object(
    'can_claim', true,
    'month', to_char(p_month, 'YYYY-MM'),
    'standing', instructor_week_claim_load(p_instructor_id, now()),
    'core_cap', instructor_core_cap(p_instructor_id),
    'classes', v_list);
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_time_off_classes(p_from date, p_to date)
 RETURNS TABLE(occurrence_id uuid, class_name text, when_label text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_instr uuid; v_tz text; v_fmt text;
begin
  select i.id, i.studio_id into v_instr, v_studio
    from instructors i join studio_staff s on s.id = i.staff_id
   where s.user_id = auth.uid() and s.status = 'active' limit 1;
  if v_instr is null then
    raise exception 'only an instructor can read this' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = v_studio;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = v_studio;
  v_fmt := coalesce(v_fmt, '24h');
  return query
    select o.id,
           coalesce((select name from class_types where id = o.class_type_id), o.name, 'a class'),
           to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon ') || fmt_clock(o.starts_at, v_tz, v_fmt)
      from class_occurrences o
     where o.instructor_id = v_instr and o.status = 'scheduled'
       and o.starts_at > now()
       and (o.starts_at at time zone v_tz)::date between p_from and p_to
     order by o.starts_at, o.id;
end $function$;

CREATE OR REPLACE FUNCTION public.my_month_roster(p_instructor_id uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio uuid; v_tz text; v_month date; v_from timestamptz; v_to timestamptz;
  rc roster_confirmations%rowtype; v_rows jsonb; v_added int; v_fmt text; v_conf boolean;
begin
  select i.studio_id, s.timezone into v_studio, v_tz
    from instructors i join studios s on s.id = i.studio_id where i.id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  select coalesce(time_format, '24h'), coalesce(assignment_confirmations, false)
    into v_fmt, v_conf from studio_settings where studio_id = v_studio;
  v_fmt := coalesce(v_fmt, '24h');
  if not (coalesce(is_this_instructor(p_instructor_id), false) or coalesce(is_manager_up(v_studio), false)) then
    raise exception 'that is somebody else''s month' using errcode = 'PT403';
  end if;

  v_month := date_trunc('month', p_month)::date;
  v_from  := (v_month::timestamp) at time zone v_tz;
  v_to    := ((v_month + interval '1 month')::timestamp) at time zone v_tz;

  select * into rc from roster_confirmations
   where studio_id = v_studio and instructor_id = p_instructor_id and month = v_month;

  if not month_published(v_studio, v_from) then
    return jsonb_build_object(
      'month', v_month, 'label', to_char(v_month, 'FMMonth YYYY'),
      'state', 'draft', 'classes', '[]'::jsonb, 'count', 0,
      'confirmations_on', v_conf,
      'notified_at', null, 'confirmed_at', null, 'added_since', 0,
      'empty_hint', 'The studio has not published ' || to_char(v_month, 'FMMonth') || ' yet. Your classes appear here, and you get an email, as soon as it does.');
  end if;

  select coalesce(jsonb_agg(to_jsonb(x) order by x.starts_at, x.occurrence_id), '[]'::jsonb),
         coalesce(count(*) filter (where x.added_after_roster), 0)::int
    into v_rows, v_added
    from (
      select o.id as occurrence_id, o.name, o.starts_at,
             (o.starts_at at time zone v_tz)::date as local_date,
             fmt_clock(o.starts_at, v_tz, v_fmt) as local_start,
             fmt_clock(o.ends_at, v_tz, v_fmt) as local_end,
             r.name as room_name, o.capacity, o.booked_count,
             o.status::text as status,
             (select g.tier::text from occurrence_guarantee_run(o.id) g) as tier,
             (select case when d.deadline_at is null then null
                          else fmt_clock(d.deadline_at, v_tz, v_fmt)
                               || ' ' || to_char(d.deadline_at at time zone v_tz, 'FMDy') end
                from flex_deadline_for_run(o.id) d) as flex_deadline_short,
             (select c.status::text from cover_requests c
               where c.occurrence_id = o.id and c.status in ('pending','accepted_pending','approved')
               order by c.requested_at desc limit 1) as cover_status,
             rc.notified_at is not null and o.created_at > rc.notified_at as added_after_roster
        from class_occurrences o
        left join rooms r on r.id = o.room_id
       where o.studio_id = v_studio and o.instructor_id = p_instructor_id
         and o.status = 'scheduled'
         and o.starts_at >= v_from and o.starts_at < v_to) x;

  return jsonb_build_object(
    'month', v_month, 'label', to_char(v_month, 'FMMonth YYYY'),
    'state', case when jsonb_array_length(v_rows) = 0 then 'empty'
                  when rc.confirmed_at is not null then 'confirmed'
                  else 'unconfirmed' end,
    'classes', v_rows, 'count', jsonb_array_length(v_rows),
    'confirmations_on', v_conf,
    'notified_at', rc.notified_at, 'confirmed_at', rc.confirmed_at,
    'added_since', v_added,
    'empty_hint', 'Nothing of yours in ' || to_char(v_month, 'FMMonth') || '. Classes you are given after publication appear here and you are emailed about each one.');
end $function$;

CREATE OR REPLACE FUNCTION public.cover_available_to(p_instructor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_tz text; v_res jsonb; v_fmt text;
begin
  select studio_id into v_studio from instructors where id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  if not (is_manager_up(v_studio) or is_this_instructor(p_instructor_id) or is_service_context()) then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  if not coalesce((select cover_auto_accept_enabled from studio_settings where studio_id = v_studio), false) then
    return jsonb_build_object('classes', '[]'::jsonb);
  end if;
  select timezone into v_tz from studios where id = v_studio;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = v_studio;
  v_fmt := coalesce(v_fmt, '24h');

  select coalesce(jsonb_agg(x order by x.starts_at, x.id), '[]'::jsonb) into v_res
  from (
    select o.id, o.starts_at,
           to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD') as date,
           fmt_clock(o.starts_at, v_tz, v_fmt) as time,
           o.name as class_name, ct.duration_minutes, r.name as room, o.booked_count as booked, o.capacity,
           (select g.tier::text from occurrence_guarantee_run(o.id) g) as tier,
           (select case when d.deadline_at is null then null
                        else fmt_clock(d.deadline_at, v_tz, v_fmt)
                             || ' ' || to_char(d.deadline_at at time zone v_tz, 'FMDy') end
              from flex_deadline_for_run(o.id) d) as flex_deadline_short
      from cover_requests cr
      join class_occurrences o on o.id = cr.occurrence_id
      join class_types ct on ct.id = o.class_type_id
      join studios s on s.id = o.studio_id
      left join studio_settings st on st.studio_id = o.studio_id
      left join rooms r on r.id = o.room_id
     where cr.studio_id = v_studio and cr.status = 'pending'
       and cr.asked_instructor_id is null
       and o.status = 'scheduled' and o.starts_at > now()
       -- Decision 139 (b) part 7: not on offer until coaches are told.
       and not coalesce(month_coaches_pending(o.studio_id, o.starts_at), false)
       and cr.instructor_id <> p_instructor_id
       and o.starts_at <= now() + make_interval(hours => coalesce(st.cover_escalation_hours, 4))
       and instructor_qualified(p_instructor_id, o.class_type_id)
       and instructor_valid_on(p_instructor_id, (o.starts_at at time zone v_tz)::date)
       and instructor_available_at(p_instructor_id, o.starts_at, o.ends_at)
       and not exists (
         select 1 from class_occurrences h
          where h.id <> o.id and h.instructor_id = p_instructor_id and h.status = 'scheduled'
            and tstzrange(h.starts_at, h.ends_at) && tstzrange(o.starts_at, o.ends_at))
  ) x;

  return jsonb_build_object('classes', v_res);
end $function$;

CREATE OR REPLACE FUNCTION public.schedule_range(p_studio_id uuid, p_from date, p_to date)
 RETURNS TABLE(occ_id uuid, occ_name text, starts_at timestamp with time zone, ends_at timestamp with time zone, local_date date, local_start text, local_end text, start_minutes integer, end_minutes integer, occ_instructor_id uuid, room_name text, occ_capacity integer, occ_booked integer, occ_waitlist integer, occ_staffing text, occ_status text, occ_flex boolean, occ_confirmed boolean, occ_tier text, occ_standalone boolean, occ_series_tier text, occ_minimum integer, occ_cancellation_cause text, occ_assignment_requested boolean, occ_assignment_confirmed boolean, occ_free_first jsonb, occ_hidden boolean, occ_is_private boolean, occ_reached_minimum boolean, occ_paid_count integer, occ_unpaid_count integer, has_growth_suggestion boolean, growth_suggestion jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_ff boolean; v_growth jsonb; v_today date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) and not is_service_context() then
    raise exception 'the timetable is the owner''s and managers'' to see'
      using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  if v_tz is null then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;
  if p_to < p_from then
    raise exception 'that range ends before it starts' using errcode = 'PT400';
  end if;
  if p_to - p_from > 62 then
    raise exception 'ask for at most 62 days at a time' using errcode = 'PT422';
  end if;

  -- Decision 30 amendment (b) follow-up: only compute the per-class free-first
  -- state when the studio uses the feature — otherwise it is null and the popup
  -- card and the "Trials" marker are hidden.
  select free_first_class_enabled into v_ff from studio_settings where studio_id = p_studio_id;

  -- Decision 106(a): the latest weekly growth review's live proposals, keyed on
  -- series plus weekday, minus the ones a manager dismissed.
  v_today := (now() at time zone v_tz)::date;
  select coalesce(jsonb_object_agg((s ->> 'series_id') || '|' || (s ->> 'dow'), s), '{}'::jsonb)
    into v_growth
    from (select action_payload from ai_insights
           where studio_id = p_studio_id and type = 'growth' and subject_id is null
           order by for_date desc, created_at desc limit 1) gi
    cross join lateral jsonb_array_elements(coalesce(gi.action_payload -> 'coaches', '[]'::jsonb)) c
    cross join lateral jsonb_array_elements(coalesce(c -> 'days', '[]'::jsonb)) d
    cross join lateral jsonb_array_elements(coalesce(d -> 'slots', '[]'::jsonb)) s
   where s ->> 'action' is not null and s ? 'dow'
     and not exists (select 1 from growth_dismissals gd
                      where gd.series_id = (s ->> 'series_id')::uuid
                        and gd.dow = (s ->> 'dow')::int and gd.expires_on > v_today);

  return query
  select o.id, o.name, o.starts_at, o.ends_at,
         (o.starts_at at time zone v_tz)::date,
         to_char(o.starts_at at time zone v_tz, 'HH24:MI'),
         to_char(o.ends_at   at time zone v_tz, 'HH24:MI'),
         (extract(hour from o.starts_at at time zone v_tz) * 60
          + extract(minute from o.starts_at at time zone v_tz))::int,
         (extract(hour from o.ends_at at time zone v_tz) * 60
          + extract(minute from o.ends_at at time zone v_tz))::int,
         o.instructor_id, r.name, o.capacity, o.booked_count, o.waitlist_count,
         o.staffing::text, o.status::text,
         o.flex, o.committed_at is not null,
         g.tier::text,
         (g.tier = 'flex' and not occurrence_is_adjacent_run(o.id)),
         coalesce(
           o.guarantee_tier,
           case when o.flex then 'flex'::guarantee_tier end,
           ser.guarantee_tier,
           case when ser.flex then 'flex'::guarantee_tier end,
           'core'::guarantee_tier)::text,
         g.minimum,
         o.cancellation_cause::text,
         o.assignment_requested_at is not null,
         o.assignment_confirmed_at is not null,
         case when coalesce(v_ff, false) then effective_free_first(o.id) else null end,
         o.hidden_from_members,
         coalesce(o.is_private, false),
         -- Decision 22(e): the running latch and the count it uses (paid seats;
         -- an unpaid drop-in does not count, Decision 81b), plus the unpaid seats.
         o.flex_reached_minimum_at is not null,
         pc.paid, pc.unpaid,
         gs.sug is not null,
         gs.sug
    from class_occurrences o
    cross join lateral (
      select count(*) filter (where not unpaid_dropin)::int as paid,
             count(*) filter (where unpaid_dropin)::int as unpaid
        from (select coalesce(b.payment_source = 'drop_in', false)
                     and not exists (select 1 from payments pmt
                                      where pmt.booking_id = b.id
                                        and pmt.status in ('succeeded','partially_refunded')) as unpaid_dropin
                from bookings b
               where b.occurrence_id = o.id
                 and b.status in ('booked','attended','no_show','pending_payment')
                 -- Decision 133: a coach's join booking never counts.
                 and not coalesce(b.is_join, false)) bb) pc
    cross join lateral occurrence_guarantee_run(o.id) g
    left join class_series ser on ser.id = o.series_id
    left join lateral (
      select case
               when o.series_id is null or o.status <> 'scheduled' or o.starts_at <= now() then null
               when sg is null then null
               -- Already the tier the review proposes: nothing to suggest.
               when coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end,
                             ser.guarantee_tier, case when ser.flex then 'flex'::guarantee_tier end,
                             'core'::guarantee_tier)::text
                    = (sg ->> 'proposed_tier') then null
               else sg || jsonb_build_object('class_occurrence_id', o.id,
                      'budget', (select core_classes_per_week from instructors where id = o.instructor_id))
             end as sug
        from (select v_growth -> (o.series_id::text || '|'
                                  || extract(isodow from o.starts_at at time zone v_tz)::int::text) as sg) z
    ) gs on true
    left join rooms r on r.id = o.room_id
   where o.studio_id = p_studio_id
     and (o.status <> 'cancelled'
          or (not coalesce(o.is_private, false)
              and o.cancellation_cause in ('unmet_minimum','no_instructor','studio_fault','force_majeure','replaced_by_private')))
     and (o.starts_at at time zone v_tz)::date between p_from and p_to
   order by o.starts_at, o.id;
end $function$;

CREATE OR REPLACE FUNCTION public.member_book_list(p_studio_id uuid, p_member_id uuid, p_from timestamp with time zone, p_to timestamp with time zone, p_week_from timestamp with time zone, p_week_to timestamp with time zone, p_week_start date, p_week_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare
  r jsonb := '{}'::jsonb;
  v jsonb;
  v_occ class_occurrences[];
begin
  -- Decision 126 (b): ONE read of the classes, for the window and the week.
  begin
    select coalesce(array_agg(x), '{}') into v_occ
      from book_window_occurrences(least(p_from, p_week_from), greatest(p_to, p_week_to)) x;
  exception when others then v_occ := null; end;

  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', o.id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
             'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
             'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
             'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'location_id', l.id,
             'instructors', case when i.id is null then null else jsonb_build_object('display_name', i.display_name) end,
             -- Decision 139 (3): no coach yet in a month opened early.
             'coach_tba', (o.instructor_id is null and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)),
             'class_types', case when ct.id is null then null else jsonb_build_object('image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y) end,
             'class_series', case when cs.id is null then null else jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex) end,
             'rooms', case when rm.id is null then null else jsonb_build_object('name', rm.name) end)
             order by o.starts_at, o.id), '[]'::jsonb),
           jsonb_build_object(
             'coaches', coalesce(jsonb_object_agg(i.id, i.avatar_url) filter (where i.id is not null and i.avatar_url is not null), '{}'::jsonb),
             'class_types', coalesce(jsonb_object_agg(ct.id, ct.image_url) filter (where ct.id is not null and ct.image_url is not null), '{}'::jsonb))
      into v, r
      from unnest(v_occ) o
      left join instructors i on i.id = o.instructor_id
      left join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join rooms rm on rm.id = o.room_id
      left join locations l on l.id = o.location_id
     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to;
    r := jsonb_build_object('occurrences', v, 'photos', r);
  exception when others then r := jsonb_build_object('occurrences', null, 'photos', '{}'::jsonb); end;

  -- Each location once, not once per class.
  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_object_agg(l.id, jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
             'self_checkin_requires_location', l.self_checkin_requires_location)), '{}'::jsonb)
      into v from locations l
     where l.id in (select o.location_id from unnest(v_occ) o
                     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to);
    r := r || jsonb_build_object('locations', v);
  exception when others then r := r || jsonb_build_object('locations', '{}'::jsonb); end;

  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'starts_at', o.starts_at)), '[]'::jsonb) into v
      from unnest(v_occ) o where o.starts_at >= p_week_from and o.starts_at < p_week_to;
    r := r || jsonb_build_object('week', v);
  exception when others then r := r || jsonb_build_object('week', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]'::jsonb) into v
      from class_types where status = 'active';
    r := r || jsonb_build_object('types', v);
  exception when others then r := r || jsonb_build_object('types', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'display_name', display_name) order by display_name), '[]'::jsonb) into v
      from instructors where status = 'active';
    r := r || jsonb_build_object('instructors', v);
  exception when others then r := r || jsonb_build_object('instructors', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'status', status, 'occurrence_id', occurrence_id,
             'waitlist_position', waitlist_position)), '[]'::jsonb) into v
      from bookings where member_id = p_member_id and status in ('booked', 'waitlisted', 'attended');
    r := r || jsonb_build_object('mine', v);
  exception when others then r := r || jsonb_build_object('mine', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('starts_on', starts_on, 'ends_on', ends_on,
             'starts_at_time', starts_at_time, 'ends_at_time', ends_at_time, 'reason', reason)), '[]'::jsonb) into v
      from studio_closures where starts_on <= p_week_end and ends_on >= p_week_start;
    r := r || jsonb_build_object('closures', v);
  exception when others then r := r || jsonb_build_object('closures', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_peak_slots(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('peak', v);
  exception when others then r := r || jsonb_build_object('peak', null); end;

  begin r := r || jsonb_build_object('horizon', timetable_horizon(p_studio_id));
  exception when others then r := r || jsonb_build_object('horizon', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from occurrence_holds(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('holds', v);
  exception when others then r := r || jsonb_build_object('holds', null); end;

  begin r := r || jsonb_build_object('free_elig', free_first_eligibility(p_studio_id, p_member_id));
  exception when others then r := r || jsonb_build_object('free_elig', null); end;

  begin r := r || jsonb_build_object('announcements', member_announcements(p_studio_id));
  exception when others then r := r || jsonb_build_object('announcements', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from free_first_class_list(p_studio_id) x;
    r := r || jsonb_build_object('free_list', v);
  exception when others then r := r || jsonb_build_object('free_list', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('occurrence_id', occurrence_id)), '[]'::jsonb) into v
      from check_ins where member_id = p_member_id and checked_in_at >= p_from and checked_in_at < p_to;
    r := r || jsonb_build_object('checkins', v);
  exception when others then r := r || jsonb_build_object('checkins', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_pending_bookings(p_studio_id) x;
    r := r || jsonb_build_object('pending', v);
  exception when others then r := r || jsonb_build_object('pending', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_reservation_dues(p_studio_id) x;
    r := r || jsonb_build_object('dues', v);
  exception when others then r := r || jsonb_build_object('dues', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_flex_states(p_studio_id, p_from, p_to, null) x;
    r := r || jsonb_build_object('flex', v);
  exception when others then r := r || jsonb_build_object('flex', null); end;

  begin r := r || jsonb_build_object('coverage', member_coverage_window(p_studio_id, p_from, p_to));
  exception when others then r := r || jsonb_build_object('coverage', null); end;

  select to_jsonb(greatest(
           (select max(updated_at) from bookings where member_id = p_member_id),
           (select max(updated_at) from payments where member_id = p_member_id),
           (select max(updated_at) from memberships where member_id = p_member_id),
           (select max(updated_at) from xendit_purchases where member_id = p_member_id)))
    into v;
  r := r || jsonb_build_object('last_action', v);
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_today_classes(p_studio_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_t0 timestamptz; v_t1 timestamptz;
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s schedule' using errcode = 'PT403';
  end if;
  select day_start, day_end into v_t0, v_t1 from studio_day_bounds(p_studio_id, p_date);

  return (
    select coalesce(jsonb_agg(c order by c_starts, c ->> 'occurrence_id'), '[]'::jsonb)
    from (
      select o.starts_at as c_starts,
             jsonb_build_object(
               'occurrence_id', o.id,
               'name', coalesce(o.name, ct.name, 'Class'),
               'starts_at', o.starts_at,
               'ends_at', o.ends_at,
               'room', rm.name,
               'instructor', split_part(coalesce(i.display_name, ''), ' ', 1),
               'capacity', o.capacity,
               'booked', o.booked_count,
               'status', o.status::text,
               'ended', (o.ends_at <= now()),
               'members', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'booking_id', b.id,
                          'member_id', b.member_id,
                          'name', (m.first_name || ' ' || m.last_name),
                          'seat_kind', case
                            when exists (select 1 from guest_passes gp
                                          where gp.guest_booking_id = b.id) then 'free_first'
                            when b.payment_source = 'comp' then 'complimentary'
                            when b.payment_source = 'drop_in'
                                 and exists (select 1 from payments p
                                              where p.booking_id = b.id
                                                and p.status in ('succeeded','partially_refunded'))
                                 then 'drop_in_paid'
                            when b.payment_source = 'drop_in' then 'drop_in_unpaid'
                            else 'plan'
                          end,
                          'checked_in', (b.status = 'attended'
                            or exists (select 1 from check_ins ci where ci.booking_id = b.id)),
                          'state', case
                            when b.status = 'attended' then 'attended'
                            when b.status = 'no_show' then 'no_show'
                            when b.status = 'pending_payment' then 'pending'
                            else 'booked'
                          end)
                        order by m.first_name, m.last_name)
                   from bookings b
                   join members m on m.id = b.member_id
                  where b.occurrence_id = o.id
                    and b.status in ('booked','attended','no_show','pending_payment')
               ), '[]'::jsonb)
             ) as c
        from class_occurrences o
        left join class_types ct on ct.id = o.class_type_id
        left join rooms rm       on rm.id = o.room_id
        left join instructors i  on i.id = o.instructor_id
       where o.studio_id = p_studio_id
         and o.status <> 'cancelled'
         and o.starts_at >= v_t0 and o.starts_at < v_t1
    ) q);
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_occupancy_30d(p_studio_id uuid)
 RETURNS TABLE(occurrence_id uuid, name text, starts_at timestamp with time zone, room text, instructor text, booked integer, capacity integer, pct integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_today date; v_t0 timestamptz; v_t1 timestamptz;
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s classes' using errcode = 'PT403';
  end if;
  v_today := studio_today(p_studio_id);
  select day_start into v_t0 from studio_day_bounds(p_studio_id, v_today);

  return query
  select o.id, coalesce(o.name, ct.name, 'Class'), o.starts_at, rm.name,
         split_part(coalesce(i.display_name, ''), ' ', 1),
         o.booked_count, o.capacity,
         (round(100.0 * o.booked_count / nullif(o.capacity, 0)))::int as pct
    from class_occurrences o
    left join class_types ct on ct.id = o.class_type_id
    left join rooms rm       on rm.id = o.room_id
    left join instructors i  on i.id = o.instructor_id
   where o.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_t0 - interval '30 days'
     and o.starts_at <= least((select day_end from studio_day_bounds(p_studio_id, v_today)), now())
   order by pct asc nulls first, o.starts_at, o.id;
end $function$;

CREATE OR REPLACE FUNCTION public.flex_pending(p_studio_id uuid)
 RETURNS TABLE(occ_id uuid, occ_name text, starts_at timestamp with time zone, local_when text, booked integer, minimum integer, short_by integer, due_at timestamp with time zone, past_due boolean, reached_minimum boolean, paid_count integer, unpaid_count integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- DEPRECATED: commitment_pending() is the one to call. This exists only so
  -- the existing flex screen does not break in the same migration that changes
  -- what it is a view of.
  -- Decision 22(e): the latch and the paid / unpaid counts for the state chip.
  select cp.occ_id, cp.occ_name, cp.starts_at, cp.local_when, cp.booked, cp.minimum, cp.short_by,
         cp.due_at, cp.past_due,
         (o.flex_reached_minimum_at is not null or o.committed_at is not null),
         (select count(*)::int from bookings b where b.occurrence_id = cp.occ_id
             and b.status in ('booked','attended','no_show','pending_payment')
             -- Decision 133: a coach's join booking never counts.
             and not coalesce(b.is_join, false)
             and not (coalesce(b.payment_source = 'drop_in', false)
                      and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                                        and pmt.status in ('succeeded','partially_refunded')))),
         (select count(*)::int from bookings b where b.occurrence_id = cp.occ_id
             and b.status in ('booked','attended','no_show','pending_payment')
             and coalesce(b.payment_source = 'drop_in', false)
             and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                               and pmt.status in ('succeeded','partially_refunded')))
    from commitment_pending(p_studio_id) cp
    join class_occurrences o on o.id = cp.occ_id
   where cp.tier = 'flex'
   order by cp.starts_at, cp.occ_id;
$function$;

CREATE OR REPLACE FUNCTION public.availability_conflicts(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_res jsonb;
begin
  if not coalesce(is_manager_up(p_studio_id), false) and not is_service_context() then
    raise exception 'only owners and managers see availability conflicts' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;

  select coalesce(jsonb_agg(x order by x.starts_at, x.occurrence_id), '[]'::jsonb) into v_res
  from (
    select o.id as occurrence_id, o.name, o.starts_at, o.booked_count as booked,
           to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth, HH24:MI') as local_when,
           o.instructor_id, i.display_name as instructor_name, r.name as room
      from class_occurrences o
      join instructors i on i.id = o.instructor_id
      left join rooms r on r.id = o.room_id
     where o.studio_id = p_studio_id and o.status = 'scheduled'
       and o.instructor_id is not null and o.starts_at > now()
       and not instructor_available_at(o.instructor_id, o.starts_at, o.ends_at)
  ) x;

  return jsonb_build_object('conflicts', v_res, 'count', jsonb_array_length(v_res));
end $function$;

CREATE OR REPLACE FUNCTION public.demand_slot_classes(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; st studio_settings%rowtype; v_tz text; v_dow int; v_hr int; v_key text;
        v_name text; v_week date; v_days jsonb; v_one boolean; v_classes jsonb; v_applied jsonb; v_legacy jsonb;
        v_series_from date; v_series_tier text; v_flex_min int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers see demand' using errcode = 'PT403';
  end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  select timezone into v_tz from studios where id = o.studio_id;
  v_flex_min := coalesce(st.flex_min_bookings, 2);
  v_dow := extract(isodow from o.starts_at at time zone v_tz)::int;
  v_hr  := extract(hour from o.starts_at at time zone v_tz)::int;
  select coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))), coalesce(ct.name, o.name)
    into v_key, v_name from class_types ct right join (select 1) one on ct.id = o.class_type_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;

  -- The classes an action could change: this one-off, or every future,
  -- scheduled, undecided class of the series (creator sessions never).
  select coalesce(jsonb_agg(jsonb_build_object(
           'occurrence_id', w.id, 'starts_at', w.starts_at,
           'date', (w.starts_at at time zone v_tz)::date,
           'dow', extract(isodow from w.starts_at at time zone v_tz)::int,
           'hr', extract(hour from w.starts_at at time zone v_tz)::int,
           'own', extract(isodow from w.starts_at at time zone v_tz)::int = v_dow
                  and extract(hour from w.starts_at at time zone v_tz)::int = v_hr,
           'coach', i.display_name, 'instructor_id', w.instructor_id,
           'booked', w.booked_count, 'paid', coalesce(occurrence_paid_count_run(w.id), 0), 'capacity', w.capacity,
           'tier', g.tier::text, 'hidden', coalesce(w.hidden_from_members, false),
           -- 21 (h) for Switch to flex: past the flex cut-off and under the minimum
           'late_flex', g.tier <> 'flex'
                        and now() >= case when st.flex_deadline_mode = 'hours_before'
                                            then w.starts_at - make_interval(hours => coalesce(st.flex_deadline_hours, 0))
                                          else ((((w.starts_at at time zone v_tz)::date - 1) + coalesce(st.flex_deadline_time, '20:00'::time))
                                                at time zone v_tz) end
                        and coalesce(occurrence_paid_count_run(w.id), 0) < v_flex_min)
         order by w.starts_at, w.id), '[]')
    into v_classes
    from class_occurrences w
    left join instructors i on i.id = w.instructor_id
    cross join lateral occurrence_guarantee_run(w.id) g
   where w.studio_id = o.studio_id and w.status = 'scheduled' and w.starts_at > now()
     and w.committed_at is null and w.creator_campaign_id is null
     and (w.id = o.id or (o.series_id is not null and w.series_id = o.series_id));

  if o.series_id is not null then
    select coalesce(jsonb_agg(distinct extract(isodow from w.starts_at at time zone v_tz)::int), '[]')
      into v_days from class_occurrences w
     where w.series_id = o.series_id and w.status = 'scheduled' and w.starts_at > now();
    select not (coalesce(rrule_part(cs.rrule, 'BYDAY'), '') like '%,%'), coalesce(cs.guarantee_tier::text, case when cs.flex then 'flex' else 'core' end)
      into v_one, v_series_tier from class_series cs where cs.id = o.series_id;
    v_one := coalesce(v_one, false) and not exists (
      select 1 from class_occurrences w
       where w.series_id = o.series_id and w.status = 'scheduled' and w.starts_at > now()
         and (extract(isodow from w.starts_at at time zone v_tz)::int <> v_dow
              or extract(hour from w.starts_at at time zone v_tz)::int <> v_hr));
    select max((w.starts_at at time zone v_tz)::date) + 1 into v_series_from
      from class_occurrences w where w.series_id = o.series_id and w.status = 'scheduled';
    v_series_from := greatest(coalesce(v_series_from, (now() at time zone v_tz)::date), (now() at time zone v_tz)::date);
  end if;

  -- What each action has already been applied to this week (137 (a) and (b)).
  select coalesce(jsonb_object_agg(x.act, x.ids), '{}') into v_applied
    from (select a.after->>'action' as act, jsonb_agg(distinct c->>'id') as ids
            from audit_logs a, jsonb_array_elements(a.after->'classes') c
           where a.studio_id = o.studio_id and a.action = 'demand.action' and a.after->>'week' = v_week::text
             and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
             and a.after->'slot'->>'type_key' = v_key
           group by 1) x;
  select coalesce(jsonb_agg(distinct a.after->>'action'), '[]') into v_legacy
    from audit_logs a
   where a.studio_id = o.studio_id and a.action = 'demand.action' and a.after->>'week' = v_week::text
     and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
     and a.after->'slot'->>'type_key' = v_key and a.after->'classes' is null;

  return jsonb_build_object(
    'occurrence_id', o.id, 'timezone', v_tz, 'week', v_week, 'flex_min', v_flex_min,
    'slot', jsonb_build_object('dow', v_dow, 'hr', v_hr, 'type_key', v_key, 'type_name', v_name),
    'series_id', o.series_id, 'series_days', coalesce(v_days, '[]'), 'one_weekday', coalesce(v_one, false),
    'series_tier', v_series_tier, 'series_from', v_series_from,
    'classes', v_classes, 'applied', v_applied, 'done_whole_slot', v_legacy);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_home_run(p_studio_id uuid, p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m members%rowtype; v_tz text; v_tf text; v_today date; v_this date; v_next date;
  v_set studio_settings%rowtype; out jsonb; v_waiver boolean;
begin
  -- Decision 134 (f): the body of creator_home, for one member, so the staff
  -- preview reads exactly what the creator sees. Internal; callers guard.
  select * into m from members
   where studio_id = p_studio_id and id = p_member_id and deleted_at is null limit 1;
  if not found then return jsonb_build_object('campaigns', '[]'::jsonb); end if;
  select timezone into v_tz from studios where id = p_studio_id;
  select * into v_set from studio_settings where studio_id = p_studio_id;
  v_tf := coalesce(v_set.time_format, '12h');
  v_today := studio_today(p_studio_id);
  v_this := date_trunc('month', v_today::timestamp)::date;
  v_next := (v_this + interval '1 month')::date;
  v_waiver := coalesce(v_set.require_waiver, false) and m.waiver_signed_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'applicant_id', a.id,
    'campaign_id', c.id,
    'campaign_name', c.name,
    'status', c.status,
    'rights', c.rights_text,
    'follower_count', a.follower_count,
    'posting_days', coalesce(c.posting_days, 7),
    'insights_days', coalesce(c.insights_days, 7),
    'selection_day', coalesce(c.selection_day, 5),
    'deliverables', to_jsonb(c.deliverables),
    'credits_left', coalesce((select ms.credits_remaining from memberships ms
                               where ms.id = a.tryout_membership_id and ms.status in ('active', 'trialing')
                                 and (ms.expires_on is null or ms.expires_on >= v_today)), 0),
    'decision', a.decision,
    -- Decision 134 (b): status, due days, the lock and what is in.
    'progress', creator_progress_run(a.id, now()),
    'rounds', (select jsonb_agg(jsonb_build_object(
                  'month', rm.month,
                  'cap', coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = rm.month), c.monthly_cap, 24),
                  'taken', creator_round_taken_run(c.id, rm.month),
                  'opens_on', (rm.month - interval '1 month')::date) order by rm.month)
                 from (values (v_this), (v_next), ((v_next + interval '1 month')::date)) rm(month)),
    'sessions', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', o.id, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
                    'name', coalesce(o.name, ct.name),
                    'instructor', i.display_name,
                    'seats_left', greatest(o.capacity - o.booked_count, 0),
                    'month', date_trunc('month', o.starts_at at time zone v_tz)::date) order by o.starts_at, o.id), '[]'::jsonb)
                   from class_occurrences o
                   left join class_types ct on ct.id = o.class_type_id
                   left join instructors i on i.id = o.instructor_id
                  where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > now()
                    and date_trunc('month', o.starts_at at time zone v_tz)::date in (v_this, v_next)),
    'booking', (select jsonb_build_object('id', b.id, 'occurrence_id', o.id, 'status', b.status,
                                          'starts_at', o.starts_at, 'ends_at', o.ends_at,
                                          'name', coalesce(o.name, ct.name),
                                          -- Decision 134 (j): the last moment to cancel and get the class back.
                                          'cancel_by', creator_cancel_by_run(b.id),
                                          -- Decision 134 (a): confirmed, or how many more it waits for
                                          -- (the minimum less the paid seats, the member chip's count).
                                          'confirmed', (o.status = 'scheduled' and (o.committed_at is not null
                                                        or o.flex_reached_minimum_at is not null)),
                                          'waiting_for', case
                                            when o.status = 'scheduled' and o.committed_at is null
                                             and o.flex_reached_minimum_at is null and o.held_open_until is null
                                             and coalesce(o.flex, false)
                                            then greatest(coalesce(o.minimum_bookings, 1)
                                                          - coalesce(occurrence_paid_count_run(o.id), 0), 0) end)
                  from bookings b
                  join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = c.id
                  left join class_types ct on ct.id = o.class_type_id
                 where b.member_id = m.id and b.status <> 'cancelled'
                 order by (b.status in ('booked', 'pending_payment', 'waitlisted')) desc, o.starts_at desc
                 limit 1)
  ) order by a.invited_at desc), '[]'::jsonb) into out
    from creator_applicants a
    join creator_campaigns c on c.id = a.campaign_id
   where a.member_id = m.id and a.invited_at is not null and c.status in ('open', 'paused')
     and coalesce(a.decision, '') <> 'withdrawn';

  return jsonb_build_object('campaigns', out, 'timezone', v_tz, 'time_format', v_tf,
                            'today', v_today, 'first_name', m.first_name,
                            'member_id', m.id, 'waiver_needed', v_waiver,
                            -- Decision 134 (f): the Intro Offer card, or null.
                            'upsell', creator_upsell_run(m.id));
end $function$;

do $$
declare v_bad int; v_anon int; v_n int;
begin
  select count(*) into v_bad from (
    select p.oid::regprocedure::text, p.proacl::text, p.prosecdef, p.provolatile, p.proconfig
      from pg_proc p where p.pronamespace = 'public'::regnamespace
    except select sig, acl, prosecdef, provolatile, proconfig from d143_acl) x;
  select count(*) - (select count(*) from d143_acl) into v_n
    from pg_proc where pronamespace = 'public'::regnamespace;
  if v_bad <> 0 or v_n <> 0 then
    raise exception 'Decision 143: % functions changed their grants or settings, % were added', v_bad, v_n;
  end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if v_anon <> 16 then raise exception 'Decision 143: the anon surface must stay sixteen, found %', v_anon; end if;
end $$;
