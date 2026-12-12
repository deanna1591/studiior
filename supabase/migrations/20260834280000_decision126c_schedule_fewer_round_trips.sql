-- creates: schedule_class_popup(uuid), insight_thresholds(uuid, text[])
--
-- 416, Decision 126 (c): the staff Schedule makes fewer round trips.
--
-- schedule_class_popup is the class popup's one read. It replaces three server
-- calls made one after another when a class is opened on the staff Schedule:
-- the creator card (creator_session_state), the class type list (two table
-- reads), and the coach list, which asked three questions per active coach
-- (instructor_valid_on, instructor_qualified, instructor_available_at), 33
-- requests for Reform's 11 coaches. The coach list is now one statement over
-- every active coach of the class's studio, with the same three answers:
--
--   * valid: instructor_valid_on's rule (a coach with no weekly hours on file
--     is valid; otherwise a weekly row must be in effect on the class's date);
--   * qualified: instructor_qualified's rule;
--   * free: instructor_available_at_run's rule, step for step (a standalone
--     dated row first, then an approved month, then Decision 46's switch, then
--     the standing weekly pattern).
--
-- Permissions are what the three reads had. The popup is staff only: front
-- desk and up, PT403 for anyone else (instructor, member, another studio's
-- staff, no session) and for a class that does not exist. The creator card comes from creator_session_state
-- itself, which answers owners and managers only. instructor_available_at
-- answers owners and managers and refuses front desk, and the app read a
-- refusal as "available", so for a front desk caller every coach is free here
-- too: nothing a caller could see changes.
--
-- insight_thresholds returns several insight_threshold values in one call (the
-- Schedule asked for three, one request each). It calls insight_threshold for
-- each key, so the answers are the same.
--
-- Nothing is re-issued. The three old reads stay for the roster page.

create function schedule_class_popup(p_occurrence_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o        class_occurrences%rowtype;
  v_tz     text;
  v_date   date;
  v_dow    int;
  v_from   time;
  v_to     time;
  v_mgr    boolean;
  v_strict boolean;
  v_name   text;
  v_pending int;
  v_kind   text;
  v_cands  jsonb := '[]'::jsonb;
  v_types  jsonb;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  -- One refusal for "not yours" and "no such class", so an id that exists
  -- cannot be told from one that does not by somebody who is not staff here.
  if o.id is null or not coalesce(is_desk_up(o.studio_id), false) then
    raise exception 'only studio staff open a class from the schedule' using errcode = 'PT403';
  end if;
  v_mgr := coalesce(is_manager_up(o.studio_id), false);

  select s.timezone into v_tz from studios s where s.id = o.studio_id;
  select coalesce(ss.assign_requires_availability, false) into v_strict
    from studio_settings ss where ss.studio_id = o.studio_id;
  v_strict := coalesce(v_strict, false);

  if o.instructor_id is not null then
    select i.display_name into v_name from instructors i where i.id = o.instructor_id;
  end if;
  select count(*) into v_pending from shift_applications a
   where a.occurrence_id = o.id and a.status = 'pending';

  -- The coach list: a still-scheduled class has candidates, a cancelled one none.
  if o.status = 'scheduled' then
    v_date := (o.starts_at at time zone v_tz)::date;
    v_dow  := extract(dow from (o.starts_at at time zone v_tz))::int;
    v_from := (o.starts_at at time zone v_tz)::time;
    v_to   := (o.ends_at   at time zone v_tz)::time;

    select coalesce(jsonb_agg(jsonb_build_object(
             'id', c.id, 'display_name', c.display_name,
             'qualified', c.qualified, 'free', c.free) order by c.display_name, c.id), '[]'::jsonb)
      into v_cands
      from (
        select i.id, i.display_name,
               -- instructor_valid_on: no weekly hours on file is valid; otherwise
               -- a weekly row must be in effect on the class's date.
               case
                 when not exists (select 1 from instructor_availability a
                                   where a.instructor_id = i.id and a.day_of_week is not null)
                   then true
                 else exists (select 1 from instructor_availability a
                               where a.instructor_id = i.id
                                 and a.day_of_week is not null
                                 and (a.effective_from is null or a.effective_from <= v_date)
                                 and (a.effective_to   is null or a.effective_to   >= v_date))
               end as valid,
               -- instructor_qualified (the app asked only when the class has a type).
               case when o.class_type_id is null then false
                    else exists (select 1 from instructor_class_types t
                                  where t.instructor_id = i.id
                                    and t.class_type_id = o.class_type_id)
               end as qualified,
               -- instructor_available_at_run, step for step. A caller the guarded
               -- function refused (front desk) was shown every coach as free.
               case
                 when not v_mgr then true
                 -- 1. A standalone dated row wins over everything (Decision 18 (d)).
                 when exists (select 1 from instructor_availability a
                               where a.instructor_id = i.id and a.exception_date = v_date
                                 and a.submission_id is null)
                   then exists (select 1 from instructor_availability a
                                 where a.instructor_id = i.id
                                   and a.exception_date = v_date
                                   and a.submission_id is null
                                   and a.is_available
                                   and (a.starts_at_time is null or a.starts_at_time <= v_from)
                                   and (a.ends_at_time   is null or a.ends_at_time   >= v_to))
                 -- 2. An approved submission whose month covers this date answers alone.
                 when sub.id is not null then
                   case
                     when exists (select 1 from instructor_availability a
                                   where a.submission_id = sub.id and a.exception_date = v_date
                                     and a.approval_status = 'approved')
                       then exists (select 1 from instructor_availability a
                                     where a.submission_id = sub.id
                                       and a.exception_date = v_date
                                       and a.approval_status = 'approved'
                                       and a.is_available
                                       and (a.starts_at_time is null or a.starts_at_time <= v_from)
                                       and (a.ends_at_time   is null or a.ends_at_time   >= v_to))
                     else exists (select 1 from instructor_availability a
                                   where a.submission_id = sub.id
                                     and a.day_of_week = v_dow
                                     and a.approval_status = 'approved'
                                     and a.is_available
                                     and (a.starts_at_time is null or a.starts_at_time <= v_from)
                                     and (a.ends_at_time   is null or a.ends_at_time   >= v_to))
                   end
                 -- 3. Nothing on file is available, unless Decision 46's switch is on.
                 when not v_strict
                      and not exists (select 1 from instructor_availability a
                                       where a.instructor_id = i.id
                                         and a.day_of_week is not null
                                         and a.submission_id is null
                                         and a.approval_status = 'approved')
                   then true
                 -- 4. The standing weekly pattern.
                 else exists (select 1 from instructor_availability a
                               where a.instructor_id = i.id
                                 and a.day_of_week = v_dow
                                 and a.submission_id is null
                                 and a.approval_status = 'approved'
                                 and a.is_available
                                 and (a.effective_from is null or a.effective_from <= v_date)
                                 and (a.effective_to   is null or a.effective_to   >= v_date)
                                 and (a.starts_at_time is null or a.starts_at_time <= v_from)
                                 and (a.ends_at_time   is null or a.ends_at_time   >= v_to))
               end as free
          from instructors i
          left join lateral (
            select s.id from availability_submissions s
             where s.instructor_id = i.id
               and s.status = 'approved'
               and v_date between s.period_start
                              and (s.period_start + interval '1 month' - interval '1 day')::date
             order by s.period_start desc
             limit 1) sub on true
         where i.studio_id = o.studio_id and i.status = 'active'
      ) c
     where c.valid;
  end if;

  -- The class types of the same session kind, for "Change class type".
  select ct.session_kind::text into v_kind from class_types ct where ct.id = o.class_type_id;
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name) order by t.name), '[]'::jsonb)
    into v_types
    from class_types t
   where t.studio_id = o.studio_id and t.status = 'active'
     and (v_kind is null or t.session_kind::text = v_kind);

  return jsonb_build_object(
    'status', o.status,
    'current', jsonb_build_object(
      'instructor_id', o.instructor_id,
      'instructor_name', v_name,
      'staffing', o.staffing,
      'booked_count', o.booked_count,
      'capacity', o.capacity,
      'waitlist_count', o.waitlist_count),
    'pending_applications', v_pending,
    'requires_availability', v_strict,
    'candidates', v_cands,
    -- Owners and managers only; null for front desk, as creator_session_state answers.
    'creator', creator_session_state(o.id),
    'class_type', jsonb_build_object('current_id', o.class_type_id, 'options', v_types));
end $$;

create function insight_thresholds(p_studio_id uuid, p_keys text[])
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_object_agg(k, insight_threshold(p_studio_id, k)), '{}'::jsonb)
    from unnest(coalesce(p_keys, '{}'::text[])) k
$$;

-- New functions are born open on hosted. Closed by OID, then opened to exactly
-- who needs them: signed-in staff (each function guards itself or returns what
-- insight_threshold already returns to the same roles) and the service role.
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('schedule_class_popup', 'insight_thresholds') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to authenticated, service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'Decision 126 (c): expected 2 new functions, found %', n; end if;
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('schedule_class_popup', 'insight_thresholds')
              and has_function_privilege('anon', p.oid, 'execute') loop
    raise exception 'Decision 126 (c): % is open to anon', r.sig;
  end loop;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'Decision 126 (c): anon surface is %, expected 16', n; end if;
end $$;
