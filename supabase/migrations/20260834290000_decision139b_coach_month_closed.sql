-- re-issues: submit_availability(uuid, date, jsonb, boolean), instructor_open_classes(uuid), apply_for_shift(uuid, text, boolean), accept_cover(uuid), cover_available_to(uuid), approve_shift_application(uuid), decline_shift_application(uuid, text)
--
-- 417, Decision 139 (b): an early-opened month is closed to coach applications
-- until coaches are told, and its availability form stays open.
--
-- Decision 139 lets a month open for member booking before coaches are told.
-- Two things followed that nobody chose. The coach app's open-classes list and
-- apply function looked only at "published", so three coaches applied for
-- January and 56 approvals each sent a shift-approved email. And Decision 46
-- locks a published month's availability form, so the nine coaches with no
-- approved January submission could not send one, a week before it was due.
--
-- Every function below is the live definition taken with pg_get_functiondef,
-- with only the lines marked "Decision 139 (b)" added. Bases (the migration
-- that last defined each):
--   submit_availability        20260833620000_decision116c_18c_18d
--   instructor_open_classes    20260832190000_instructor_portal_58
--   apply_for_shift            20260832140000_instructor_portal_polish
--   accept_cover               20260832270000_cover_directed_flow
--   cover_available_to         20260832190000_instructor_portal_58
--   approve_shift_application  20260832140000_instructor_portal_polish
--   decline_shift_application  20260832140000_instructor_portal_polish
--
-- month_coaches_pending (migration 20260834250000) is the one test, always in
-- coalesce. Managers are unchanged throughout. request_cover, the two withdraw
-- functions and approve_cover_request are not touched: asking out of a class
-- works as today, and approve_cover_request's assignment notice already goes
-- through queue_instructor_assigned, which holds for such a month since 139.
-- No row is written, no notice is queued and nothing is sent later.
-- create or replace keeps each function's grants (authenticated and
-- service_role, never anon); the block at the end asserts that.

CREATE OR REPLACE FUNCTION public.submit_availability(p_instructor_id uuid, p_period_start date, p_days jsonb, p_submit boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio uuid;
  v_tz     text;
  v_today  date;
  v_end    date;
  v_status text;
  v_sub    availability_submissions%rowtype;
  v_is_mgr boolean;
  d jsonb; r jsonb; v_day int; n int := 0; v_date date;
begin
  select i.studio_id, s.timezone into v_studio, v_tz
    from instructors i join studios s on s.id = i.studio_id
   where i.id = p_instructor_id;
  if v_studio is null then
    raise exception 'no such instructor' using errcode = 'PT404';
  end if;

  v_is_mgr := coalesce(is_manager_up(v_studio), false);
  if not v_is_mgr and p_instructor_id is distinct from auth_instructor_id(v_studio) then
    raise exception 'only the studio or the instructor may submit their availability'
      using errcode = 'PT403';
  end if;

  if p_period_start <> date_trunc('month', p_period_start)::date then
    raise exception 'a submission covers a whole month, so it starts on the 1st'
      using errcode = 'PT422';
  end if;
  v_today := (now() at time zone v_tz)::date;
  if p_period_start < date_trunc('month', v_today)::date then
    raise exception 'that month has already been and gone' using errcode = 'PT422';
  end if;

  -- Decision 46: once this month's schedule is published the studio is
  -- scheduling around what was submitted, so the instructor cannot change it;
  -- staff still can (the manager path). Gated on publication_enabled because
  -- month_published() answers true for every month when publication is off.
  if not v_is_mgr and publication_enabled(v_studio)
     and month_published(v_studio, (p_period_start + 15)::timestamp at time zone v_tz)
     -- Decision 139 (b) part 10: for availability only, a month opened early
     -- whose coaches are not yet told is treated as not published. The lock is
     -- back from "Send this month's schedule to instructors".
     and not coalesce(month_coaches_pending(v_studio, (p_period_start + 15)::timestamp at time zone v_tz), false) then
    raise exception 'This month''s schedule is already published — ask the studio if something has changed.'
      using errcode = 'PT409';
  end if;

  v_end := (p_period_start + interval '1 month' - interval '1 day')::date;

  v_status := case
    when v_is_mgr then 'approved'
    when p_submit then 'submitted'
    else 'draft' end;

  insert into availability_submissions
    (studio_id, instructor_id, period_start, status, submitted_at,
     reviewed_by, reviewed_at, created_by, note)
  values (v_studio, p_instructor_id, p_period_start, v_status,
          case when v_status in ('submitted','approved') then now() end,
          case when v_status = 'approved' then auth.uid() end,
          case when v_status = 'approved' then now() end,
          auth.uid(), null)
  on conflict (instructor_id, period_start) do update
    set status = excluded.status,
        submitted_at = excluded.submitted_at,
        reviewed_by = excluded.reviewed_by,
        reviewed_at = excluded.reviewed_at,
        note = null,
        updated_at = now()
  returning * into v_sub;

  if v_sub.id is null then
    raise exception 'that submission is not yours' using errcode = 'PT403';
  end if;
  if v_sub.status = 'approved' and not v_is_mgr then
    raise exception 'that month is already approved — ask the studio to reopen it'
      using errcode = 'PT409';
  end if;

  delete from instructor_availability where submission_id = v_sub.id;

  for d in select * from jsonb_array_elements(p_days) loop
    -- Decision 18(d): a specific date carries its own hours, or is marked off.
    if d ? 'date' then
      v_date := (d ->> 'date')::date;
      if v_date < p_period_start or v_date > v_end then
        raise exception 'a date must fall inside the month, got %', v_date using errcode = 'PT422';
      end if;
      if coalesce((d ->> 'unavailable')::boolean, false) then
        insert into instructor_availability
          (studio_id, instructor_id, exception_date, is_available, created_by,
           submission_id, approval_status)
        values (v_studio, p_instructor_id, v_date, false, auth.uid(), v_sub.id, v_sub.status);
        n := n + 1;
      else
        for r in select * from jsonb_array_elements(coalesce(d -> 'ranges', '[]'::jsonb)) loop
          if (r ->> 'to')::time <= (r ->> 'from')::time then
            raise exception 'a range must end after it starts (%, % to %)',
              v_date, r ->> 'from', r ->> 'to' using errcode = 'PT422';
          end if;
          insert into instructor_availability
            (studio_id, instructor_id, exception_date, starts_at_time, ends_at_time,
             is_available, created_by, submission_id, approval_status)
          values (v_studio, p_instructor_id, v_date, (r ->> 'from')::time, (r ->> 'to')::time,
                  true, auth.uid(), v_sub.id, v_sub.status);
          n := n + 1;
        end loop;
      end if;
      continue;
    end if;
    v_day := (d ->> 'day')::int;
    if v_day is null or v_day < 0 or v_day > 6 then
      raise exception 'day_of_week must be 0-6, got %', d ->> 'day' using errcode = 'PT422';
    end if;
    for r in select * from jsonb_array_elements(coalesce(d -> 'ranges', '[]'::jsonb)) loop
      if (r ->> 'to')::time <= (r ->> 'from')::time then
        raise exception 'a range must end after it starts (day %, % to %)',
          v_day, r ->> 'from', r ->> 'to' using errcode = 'PT422';
      end if;
      insert into instructor_availability
        (studio_id, instructor_id, day_of_week, starts_at_time, ends_at_time,
         effective_from, effective_to, is_available, created_by,
         submission_id, approval_status)
      values (v_studio, p_instructor_id, v_day,
              (r ->> 'from')::time, (r ->> 'to')::time,
              p_period_start, v_end, true, auth.uid(),
              v_sub.id, v_sub.status);
      n := n + 1;
    end loop;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (v_studio, auth.uid(), 'availability.submitted', 'instructors', p_instructor_id,
          jsonb_build_object('period', p_period_start, 'status', v_sub.status,
                             'ranges', n));

  -- Decision 43: only let the engine fill when the studio's switch is on.
  if v_sub.status = 'approved' and auto_assign_enabled(v_studio) then
    perform assign_instructors_run(v_studio);
  end if;

  return jsonb_build_object(
    'submission_id', v_sub.id, 'status', v_sub.status,
    'period_start', p_period_start, 'period_end', v_end,
    'ranges', n,
    'auto_approved', v_is_mgr);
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

  select coalesce(jsonb_agg(x order by x.starts_at), '[]'::jsonb) into v_res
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
     order by o.starts_at
     limit 40
  ) x;

  -- Decision 58: cover requests DIRECTED to this instructor — "{Name} asked you
  -- to cover …". Covers directed to someone else are hidden until they open.
  select coalesce(jsonb_agg(x order by x.starts_at), '[]'::jsonb) into v_directed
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

CREATE OR REPLACE FUNCTION public.apply_for_shift(p_occurrence_id uuid, p_note text DEFAULT NULL::text, p_over_cap_ack boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  occ class_occurrences%rowtype;
  v_instructor uuid;
  v_app uuid;
  v_available boolean;
  v_when text; v_tz text;
  v_tier text; v_cap int; v_core int; v_over boolean := false;
  v_load jsonb;
begin
  select * into occ from class_occurrences where id = p_occurrence_id for update;
  if not found then
    raise exception 'no such class' using errcode = 'PT404';
  end if;

  v_instructor := auth_instructor_id(occ.studio_id);
  if v_instructor is null then
    raise exception 'only an instructor at this studio can apply for a shift'
      using errcode = 'PT403';
  end if;
  if studio_is_locked(occ.studio_id) then
    raise exception 'this studio''s Studiior subscription is not active'
      using errcode = 'PT402';
  end if;
  if occ.staffing = 'assigned' then
    raise exception 'that class already has an instructor' using errcode = 'PT409';
  end if;
  if occ.status <> 'scheduled' then
    raise exception 'that class is %', occ.status using errcode = 'PT409';
  end if;
  if occ.starts_at < now() then
    raise exception 'that class has already happened' using errcode = 'PT409';
  end if;

  select s.timezone into v_tz from studios s where s.id = occ.studio_id;

  -- Decision 139 (b) part 1: a month opened early is closed to coach
  -- applications until coaches are told. Every studio, claiming or not.
  if coalesce(month_coaches_pending(occ.studio_id, occ.starts_at), false) then
    raise exception '%', to_char(occ.starts_at at time zone v_tz, 'FMMonth')
      || '''s classes open to coaches soon. You will get your schedule by email.'
      using errcode = 'PT409';
  end if;

  -- CLAIMING gates — only when this studio uses claiming. Cover-shift applies at
  -- an assigned-model studio are untouched.
  if claiming_enabled(occ.studio_id) then
    -- Publishing is the reveal: an unpublished month is not claimable.
    if not month_published(occ.studio_id, occ.starts_at) then
      raise exception 'that class is not published yet' using errcode = 'PT409';
    end if;
    -- HARD: you cannot claim in a month you gave no availability for, nor outside
    -- your validity dates (Decision 18). Availability HOURS stay a soft warning.
    if not instructor_can_claim_month(v_instructor, (date_trunc('month', occ.starts_at at time zone v_tz))::date)
       or not instructor_valid_on(v_instructor, (occ.starts_at at time zone v_tz)::date) then
      return jsonb_build_object('ok', false, 'reason', 'outside_validity');
    end if;
    -- CORE cap: soft. Refuse the self-claim past it with the numbers, and offer
    -- "ask anyway" (p_over_cap_ack) which records the over-cap flag for staff.
    v_tier := occurrence_claim_tier(occ.id);
    if v_tier = 'core' then
      v_cap  := instructor_core_cap(v_instructor);
      v_load := instructor_week_claim_load(v_instructor, occ.starts_at);
      v_core := (v_load ->> 'core')::int;
      if v_core >= v_cap and not p_over_cap_ack then
        return jsonb_build_object('ok', false, 'reason', 'over_cap',
                                  'tier', 'core', 'current', v_core, 'cap', v_cap);
      end if;
      v_over := v_core >= v_cap;   -- true only when they asked anyway
    end if;
  end if;

  insert into shift_applications (studio_id, occurrence_id, instructor_id, note, over_cap)
  values (occ.studio_id, occ.id, v_instructor, p_note, v_over)
  on conflict (occurrence_id, instructor_id) where status = 'pending'
  do nothing
  returning id into v_app;

  if v_app is null then
    raise exception 'you have already applied for that shift' using errcode = 'PT409';
  end if;

  update class_occurrences set staffing = 'pending_approval', updated_at = now()
   where id = occ.id and staffing = 'open';

  v_available := instructor_available_at(v_instructor, occ.starts_at, occ.ends_at);
  v_when := to_char(occ.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock_s(occ.starts_at, occ.studio_id);

  perform queue_shift_notice_to_staff(occ.studio_id, 'shift_application_received',
    jsonb_build_object(
      'class_name', occ.name,
      'when', v_when,
      'instructor_name', (select display_name from instructors where id = v_instructor),
      'availability_note', case when v_available then ''
        else 'This is outside the availability they have given us. ' end,
      'applications_url', coalesce(nullif(notification_setting('staff_app_origin'), ''),
                                   'https://app.studiior.com') || '/shifts/applications'),
    'shift_applied:' || v_app);

  return jsonb_build_object('ok', true, 'application_id', v_app,
                            'outside_availability', not v_available,
                            'tier', v_tier, 'over_cap', v_over,
                            'standing', case when claiming_enabled(occ.studio_id)
                              then jsonb_build_object('core', coalesce((instructor_week_claim_load(v_instructor, occ.starts_at) ->> 'core')::int, 0),
                                                      'cap', instructor_core_cap(v_instructor),
                                                      'flex', coalesce((instructor_week_claim_load(v_instructor, occ.starts_at) ->> 'flex')::int, 0))
                              else null end);
end $function$;

CREATE OR REPLACE FUNCTION public.accept_cover(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o class_occurrences%rowtype; s studios%rowtype; st studio_settings%rowtype; req cover_requests%rowtype;
  v_taker uuid; v_hours numeric; v_old text; v_new text; v_subs int := 0;
  v_cut timestamptz; v_user uuid; v_asked_name text; v_when text; v_day text;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  select * into s  from studios where id = o.studio_id;
  v_taker := auth_instructor_id(o.studio_id);
  if v_taker is null then
    raise exception 'only an instructor at this studio can take a cover' using errcode = 'PT403';
  end if;
  -- Decision 139 (b) part 7: no cover is taken in a month opened early until
  -- coaches are told. Asking out of a class already held is request_cover, unchanged.
  if coalesce(month_coaches_pending(o.studio_id, o.starts_at), false) then
    raise exception '%', to_char(o.starts_at at time zone s.timezone, 'FMMonth')
      || '''s classes open to coaches soon. You will get your schedule by email.'
      using errcode = 'PT409';
  end if;
  v_when := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock_s(o.starts_at, o.studio_id);
  v_day  := to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon');

  -- A request DIRECTED to the caller takes precedence.
  select * into req from cover_requests
   where occurrence_id = o.id and status = 'pending' and asked_instructor_id = v_taker
   order by created_at limit 1;

  if found then
    if o.status <> 'scheduled' or o.starts_at <= now() then
      raise exception 'that class is not open to take' using errcode = 'PT422';
    end if;
    select display_name into v_old from instructors where id = req.instructor_id;
    select display_name into v_new from instructors where id = v_taker;

    if coalesce(st.cover_auto_accept_enabled, false) then
      -- FINAL now. The two agreed and the studio chose the switch, so the
      -- close-enough rule and the qualified/valid/available gates do NOT apply
      -- to a directed accept; the exclusion constraint stays the hard gate.
      begin
        update class_occurrences
           set instructor_id = v_taker, assigned_by = auth.uid(), updated_at = now()
         where id = o.id;
      exception when exclusion_violation then
        return jsonb_build_object('ok', false, 'reason', 'instructor_busy');
      end;
      update cover_requests
         set status = 'approved', resolution = 'assigned', covered_by = v_taker,
             decided_by = null, decided_at = now()
       where id = req.id;
      if o.booked_count > 0 then
        v_subs := queue_substitution(o.id, v_old, v_new);
        v_cut := o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0));
        if now() > v_cut and coalesce(st.sub_late_free_cancel, true) then
          update bookings set free_cancel_until = o.starts_at
           where occurrence_id = o.id and status = 'booked';
        end if;
      end if;
      -- Decision 58 amendment: tell the requester it is covered and they are off.
      v_user := instructor_user_id(req.instructor_id);
      if v_user is not null then
        perform queue_shift_notice(o.studio_id, v_user, 'cover_asked_confirmed',
          jsonb_build_object('instructor_name', coalesce(v_old, 'there'), 'studio_name', s.name,
            'class_name', o.name, 'day', v_day,
            'message', coalesce(v_new, 'Someone') || ' is covering ' || o.name || ' on ' || v_day || ' — you''re off it.'),
          'cover_asked_confirmed:' || req.id);
      end if;
      perform queue_shift_notice_to_staff(o.studio_id, 'cover_auto_covered',
        jsonb_build_object('taker_name', coalesce(v_new, 'An instructor'),
          'requester_name', coalesce(v_old, 'an instructor'), 'class_name', o.name, 'when', v_when),
        'cover_auto:' || req.id);
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (o.studio_id, auth.uid(), 'cover.auto_covered', 'cover_requests', req.id,
              jsonb_build_object('covered_by', v_taker, 'members_told', v_subs, 'directed', true));
      return jsonb_build_object('ok', true, 'final', true, 'covered_by', coalesce(v_new, 'you'), 'members_told', v_subs);
    else
      -- Auto-accept OFF: record the agreement; staff approve (Decision 18).
      update cover_requests set status = 'accepted_pending', covered_by = v_taker where id = req.id;
      perform queue_shift_notice_to_staff(o.studio_id, 'cover_needs_approval',
        jsonb_build_object('taker_name', coalesce(v_new, 'An instructor'),
          'requester_name', coalesce(v_old, 'an instructor'), 'class_name', o.name,
          'when', v_when, 'studio_name', s.name, 'cover_url', '/shifts/cover'),
        'cover_pending:' || req.id);
      -- Decision 58 amendment: tell the requester the colleague agreed; it awaits
      -- the studio's approval (nothing is final yet — Decision 18).
      v_user := instructor_user_id(req.instructor_id);
      if v_user is not null then
        perform queue_shift_notice(o.studio_id, v_user, 'cover_asked_confirmed',
          jsonb_build_object('instructor_name', coalesce(v_old, 'there'), 'studio_name', s.name,
            'class_name', o.name, 'day', v_day,
            'message', coalesce(v_new, 'Someone') || ' agreed to cover ' || o.name || ' on ' || v_day || '; the studio will confirm.'),
          'cover_asked_confirmed:' || req.id);
      end if;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (o.studio_id, auth.uid(), 'cover.accepted_pending', 'cover_requests', req.id,
              jsonb_build_object('covered_by', v_taker, 'directed', true));
      return jsonb_build_object('ok', true, 'final', false, 'pending', true, 'covered_by', coalesce(v_new, 'you'));
    end if;
  end if;

  -- Not directed to the caller. A request still directed to SOMEONE ELSE is not
  -- theirs to take while it is directed.
  if exists (select 1 from cover_requests
              where occurrence_id = o.id and status = 'pending' and asked_instructor_id is not null) then
    select i.display_name into v_asked_name
      from cover_requests c join instructors i on i.id = c.asked_instructor_id
     where c.occurrence_id = o.id and c.status = 'pending' and c.asked_instructor_id is not null
     limit 1;
    raise exception '% was asked first — it opens to everyone if they can''t.',
      coalesce(v_asked_name, 'Someone') using errcode = 'PT403';
  end if;

  -- EVERYONE path — today's rule unchanged (auto-accept + close-enough).
  if not coalesce(st.cover_auto_accept_enabled, false) then
    raise exception 'this studio approves cover itself' using errcode = 'PT409';
  end if;
  select * into req from cover_requests
   where occurrence_id = o.id and status = 'pending' and asked_instructor_id is null
   order by created_at limit 1;
  if not found then raise exception 'no cover is open on that class' using errcode = 'PT409'; end if;
  if req.instructor_id = v_taker then raise exception 'that is your own class' using errcode = 'PT409'; end if;
  if o.status <> 'scheduled' or o.starts_at <= now() then
    raise exception 'that class is not open to take' using errcode = 'PT422';
  end if;
  v_hours := extract(epoch from o.starts_at - now()) / 3600;
  if v_hours > coalesce(st.cover_escalation_hours, 4) then
    raise exception 'that class is not close enough to take without the studio — it needs approving'
      using errcode = 'PT409';
  end if;
  if not instructor_qualified(v_taker, o.class_type_id) then
    raise exception 'you are not down to teach this class' using errcode = 'PT403';
  end if;
  if not instructor_valid_on(v_taker, (o.starts_at at time zone s.timezone)::date) then
    raise exception 'that class is outside the dates you have agreed to work' using errcode = 'PT409';
  end if;
  if not instructor_available_at(v_taker, o.starts_at, o.ends_at) then
    raise exception 'that is outside the hours you gave us' using errcode = 'PT409';
  end if;

  begin
    update class_occurrences
       set instructor_id = v_taker, assigned_by = auth.uid(), updated_at = now()
     where id = o.id;
  exception when exclusion_violation then
    return jsonb_build_object('ok', false, 'reason', 'instructor_busy');
  end;

  update cover_requests
     set status = 'approved', resolution = 'assigned', covered_by = v_taker,
         decided_by = null, decided_at = now()
   where id = req.id;

  select display_name into v_old from instructors where id = req.instructor_id;
  select display_name into v_new from instructors where id = v_taker;

  if o.booked_count > 0 then
    v_subs := queue_substitution(o.id, v_old, v_new);
    v_cut := o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0));
    if now() > v_cut and coalesce(st.sub_late_free_cancel, true) then
      update bookings set free_cancel_until = o.starts_at
       where occurrence_id = o.id and status = 'booked';
    end if;
  end if;

  v_user := instructor_user_id(req.instructor_id);
  if v_user is not null then
    perform queue_shift_notice(o.studio_id, v_user, 'cover_approved',
      jsonb_build_object('class_name', o.name, 'when', v_when,
        'cover_line', coalesce(v_new, 'Someone else') || ' is taking it.'),
      'cover_approved:' || req.id);
  end if;
  perform queue_shift_notice_to_staff(o.studio_id, 'cover_auto_covered',
    jsonb_build_object('taker_name', coalesce(v_new, 'An instructor'),
      'requester_name', coalesce(v_old, 'an instructor'), 'class_name', o.name, 'when', v_when),
    'cover_auto:' || req.id);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(), 'cover.auto_covered', 'cover_requests', req.id,
          jsonb_build_object('covered_by', v_taker, 'members_told', v_subs));

  return jsonb_build_object('ok', true, 'final', true, 'covered_by', coalesce(v_new, 'you'), 'members_told', v_subs);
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

  select coalesce(jsonb_agg(x order by x.starts_at), '[]'::jsonb) into v_res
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

CREATE OR REPLACE FUNCTION public.approve_shift_application(p_application_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  app  shift_applications%rowtype;
  occ  class_occurrences%rowtype;
  r    record;
  v_tz text; v_when text; v_where text;
  n_declined int := 0;
  v_res jsonb;
begin
  select * into app from shift_applications where id = p_application_id for update;
  if not found then
    raise exception 'no such application' using errcode = 'PT404';
  end if;
  if not is_manager_up(app.studio_id) then
    raise exception 'approving a shift is the owner''s or a manager''s to do'
      using errcode = 'PT403';
  end if;
  if app.status <> 'pending' then
    raise exception 'that application is already %', app.status using errcode = 'PT409';
  end if;

  select * into occ from class_occurrences where id = app.occurrence_id for update;

  v_res := move_occurrence(occ.id, null, null, app.instructor_id, null, true);
  if not (v_res ->> 'ok')::boolean then
    raise exception 'cannot assign them: %', v_res ->> 'reason'
      using errcode = 'PT409',
            hint = 'They are teaching something else at that time.';
  end if;

  update shift_applications
     set status = 'approved', approved_at = now(), decided_by = auth.uid(), decided_at = now()
   where id = p_application_id;

  select s.timezone into v_tz from studios s where s.id = occ.studio_id;
  v_when  := to_char(occ.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock_s(occ.starts_at, occ.studio_id);
  v_where := coalesce((select ', in ' || rm.name from rooms rm where rm.id = occ.room_id), '');

  -- Decision 139 (b) parts 2 and 8: in a month opened early the approval is
  -- recorded but nobody is told until the roster email; nothing is sent later.
  if not coalesce(month_coaches_pending(occ.studio_id, occ.starts_at), false) then
  perform queue_shift_notice(
    occ.studio_id,
    instructor_user_id(app.instructor_id),
    'shift_approved',
    jsonb_build_object('class_name', occ.name, 'when', v_when, 'where_line', v_where),
    'shift_approved:' || app.id);
  end if;

  for r in
    select sa.*, instructor_user_id(sa.instructor_id) as staff_user
      from shift_applications sa
     where sa.occurrence_id = occ.id and sa.status = 'pending' and sa.id <> app.id
    for update
  loop
    update shift_applications
       set status = 'declined', decided_by = auth.uid(), decided_at = now()
     where id = r.id;
    if not coalesce(month_coaches_pending(occ.studio_id, occ.starts_at), false) then
    perform queue_shift_notice(occ.studio_id, r.staff_user, 'shift_declined',
      jsonb_build_object('class_name', occ.name, 'when', v_when,
        'shifts_url', instructor_portal_url(occ.studio_id, '/instructor/shifts')),
      'shift_declined:' || r.id);
    end if;
    n_declined := n_declined + 1;
  end loop;

  return jsonb_build_object('approved', app.id, 'auto_declined', n_declined,
                            'warnings', v_res -> 'warnings');
end $function$;

CREATE OR REPLACE FUNCTION public.decline_shift_application(p_application_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare app shift_applications%rowtype; occ class_occurrences%rowtype; v_tz text; v_when text;
begin
  select * into app from shift_applications where id = p_application_id for update;
  if not found then
    raise exception 'no such application' using errcode = 'PT404';
  end if;
  if not is_manager_up(app.studio_id) then
    raise exception 'declining a shift is the owner''s or a manager''s to do'
      using errcode = 'PT403';
  end if;
  if app.status <> 'pending' then
    raise exception 'that application is already %', app.status using errcode = 'PT409';
  end if;

  update shift_applications
     set status = 'declined', decided_by = auth.uid(), decided_at = now()
   where id = p_application_id;

  select * into occ from class_occurrences where id = app.occurrence_id;
  select s.timezone into v_tz from studios s where s.id = occ.studio_id;
  v_when := to_char(occ.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock_s(occ.starts_at, occ.studio_id);

  -- Decision 139 (b) part 8: held in a month opened early, never sent later.
  if not coalesce(month_coaches_pending(occ.studio_id, occ.starts_at), false) then
  perform queue_shift_notice(occ.studio_id,
    instructor_user_id(app.instructor_id),
    'shift_declined',
    jsonb_build_object('class_name', occ.name, 'when', v_when,
      'shifts_url', instructor_portal_url(occ.studio_id, '/instructor/shifts')),
    'shift_declined:' || app.id);
  end if;

  -- Back to open if that was the last one waiting.
  update class_occurrences set staffing = 'open', updated_at = now()
   where id = occ.id and staffing = 'pending_approval'
     and not exists (select 1 from shift_applications sa
                      where sa.occurrence_id = occ.id and sa.status = 'pending');

  return jsonb_build_object('declined', app.id);
end $function$;

do $$
declare r record; n int := 0;
begin
  for r in select p.oid, p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('submit_availability', 'instructor_open_classes', 'apply_for_shift',
                                'accept_cover', 'cover_available_to',
                                'approve_shift_application', 'decline_shift_application') loop
    if has_function_privilege('anon', r.oid, 'execute') then
      raise exception 'Decision 139 (b): % is open to anon', r.sig;
    end if;
    if not has_function_privilege('authenticated', r.oid, 'execute')
       or not has_function_privilege('service_role', r.oid, 'execute') then
      raise exception 'Decision 139 (b): % lost a grant', r.sig;
    end if;
    n := n + 1;
  end loop;
  if n <> 7 then raise exception 'Decision 139 (b): expected 7 functions, found %', n; end if;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'Decision 139 (b): anon surface is %, expected 16', n; end if;
end $$;
