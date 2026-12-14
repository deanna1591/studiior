-- creates: pay_line_state_run(uuid), auto_confirm_class_pay_run(uuid), pay_check_items(uuid), pay_did_not_teach(uuid, text), pay_taught_by(uuid, uuid)
-- re-issues: close_pay_period(uuid), studio_unconfirmed_pay_count(uuid), resolve_unrecorded_all_ran(uuid), finalise_attendance_sweep(), pay_statement(uuid, uuid), instructor_pay_summary(uuid), pay_period_export(uuid), daily_money_check(uuid), tg_stamp_assignment_request()
--
-- 420, Decision 141: coaches no longer confirm classes for pay.
--
-- A class pay line is still written unconfirmed when the class is decided. It is
-- now confirmed automatically once attendance is finalised when a member was
-- checked in or marked attended, when the line has no heads (a holding fee), or
-- when it is a private session that has ended. A class with heads and nobody
-- checked in becomes a "Check this class" item for the manager. Only those
-- items block a period close. Amounts are not touched (75 (l)).
--
-- Re-issues are the live definitions (hosted drift in step on 14 Dec 2026) with
-- only the marked lines changed; daily_money_check is from migration 419.
-- record_class_pay, confirm_class_for_pay and resolve_unrecorded_class are not
-- re-issued. instructor_confirm_class is closed to client roles and kept.

-- ---------------------------------------------------------------------------
-- pay_line_state_run: confirmed, pending, ready (the sweep confirms it), check
-- ---------------------------------------------------------------------------
create or replace function pay_line_state_run(p_record_id uuid)
returns text
language sql
stable security definer
set search_path to 'public'
as $fn$
  select case
    when r.type <> 'class' or r.confirmed_at is not null or o.id is null then 'confirmed'
    when o.status = 'cancelled' then 'ready'
    when coalesce(o.is_private, false) then case when o.ends_at <= now() then 'ready' else 'pending' end
    when coalesce(o.attendance_finalised_at, o.ends_at + interval '1 day') > now() then 'pending'
    when coalesce((r.basis ->> 'holding_fee')::boolean, false)
      or exists (select 1 from check_ins c where c.occurrence_id = o.id)
      or exists (select 1 from bookings b where b.occurrence_id = o.id and b.status = 'attended') then 'ready'
    else 'check' end
    from instructor_pay_records r
    left join class_occurrences o on o.id = r.occurrence_id
   where r.id = p_record_id
$fn$;

-- ---------------------------------------------------------------------------
-- auto_confirm_class_pay_run: confirm every ready line (one studio, or all)
-- ---------------------------------------------------------------------------
create or replace function auto_confirm_class_pay_run(p_studio_id uuid default null)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare n int;
begin
  update instructor_pay_records r
     set confirmed_at = now(), confirm_method = 'auto',
         confirm_note = 'Confirmed automatically'
   where r.type = 'class' and r.confirmed_at is null
     and (p_studio_id is null or r.studio_id = p_studio_id)
     and pay_line_state_run(r.id) = 'ready';
  get diagnostics n = row_count;
  return n;
end $fn$;

-- ---------------------------------------------------------------------------
-- pay_check_items: the "Check this class" list for a period (manager-up)
-- ---------------------------------------------------------------------------
create or replace function pay_check_items(p_period_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare p pay_periods%rowtype; v_tz text;
begin
  select * into p from pay_periods where id = p_period_id;
  if not found then raise exception 'no such period' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(p.studio_id), false) then
    raise exception 'only owners and managers see pay' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p.studio_id;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'occurrence_id', o.id,
             'name', o.name,
             'when', to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon') || ' ' || fmt_clock_s(o.starts_at, p.studio_id),
             'instructor', i.display_name,
             'amount_cents', r.amount_cents,
             'booked', (select count(*) from bookings b where b.occurrence_id = o.id
                         and b.status in ('booked','attended','pending_payment','waitlisted'))) order by o.starts_at)
      from instructor_pay_records r
      join class_occurrences o on o.id = r.occurrence_id
      join instructors i on i.id = r.instructor_id
     where r.period_id = p_period_id and r.type = 'class' and r.confirmed_at is null
       and pay_line_state_run(r.id) = 'check'), '[]'::jsonb);
end $fn$;

-- ---------------------------------------------------------------------------
-- pay_did_not_teach: the coach did not teach; the line pays nothing
-- ---------------------------------------------------------------------------
create or replace function pay_did_not_teach(p_occurrence_id uuid, p_note text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare o class_occurrences%rowtype; v_rec instructor_pay_records%rowtype; v_status text;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change pay' using errcode = 'PT403';
  end if;
  if coalesce(btrim(p_note), '') = '' then
    raise exception 'add a note saying what happened' using errcode = 'PT422';
  end if;
  select * into v_rec from instructor_pay_records where occurrence_id = p_occurrence_id and type = 'class';
  if not found then raise exception 'no pay record for that class' using errcode = 'PT404'; end if;
  select status into v_status from pay_periods where id = v_rec.period_id;
  if coalesce(v_status, 'closed') <> 'open' then
    raise exception 'that pay period is closed' using errcode = 'PT409';
  end if;
  if coalesce((v_rec.basis ->> 'did_not_teach')::boolean, false) then
    raise exception 'that class is already marked did not teach' using errcode = 'PT409';
  end if;

  update instructor_pay_records
     set amount_cents = 0,
         basis = coalesce(basis, '{}'::jsonb)
                 || jsonb_build_object('did_not_teach', true, 'amount_before_cents', v_rec.amount_cents),
         confirmed_at = coalesce(confirmed_at, now()),
         confirmed_by = coalesce(confirmed_by, auth.uid()),
         confirm_method = 'manager',
         confirm_note = 'Did not teach: ' || btrim(p_note)
   where id = v_rec.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'pay.did_not_teach', 'instructor_pay_records', v_rec.id,
    jsonb_build_object('amount_cents', v_rec.amount_cents),
    jsonb_build_object('occurrence_id', p_occurrence_id, 'instructor_id', v_rec.instructor_id,
                       'amount_cents', 0, 'note', btrim(p_note)));
  return jsonb_build_object('ok', true);
end $fn$;

-- ---------------------------------------------------------------------------
-- pay_taught_by: another coach taught it; the class and the line move to them
-- ---------------------------------------------------------------------------
create or replace function pay_taught_by(p_occurrence_id uuid, p_instructor_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare o class_occurrences%rowtype; v_rec instructor_pay_records%rowtype; v_status text; c jsonb;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change pay' using errcode = 'PT403';
  end if;
  select * into v_rec from instructor_pay_records where occurrence_id = p_occurrence_id and type = 'class';
  if not found then raise exception 'no pay record for that class' using errcode = 'PT404'; end if;
  select status into v_status from pay_periods where id = v_rec.period_id;
  if coalesce(v_status, 'closed') <> 'open' then
    raise exception 'that pay period is closed' using errcode = 'PT409';
  end if;
  if not exists (select 1 from instructors i where i.id = p_instructor_id
                  and i.studio_id = o.studio_id and i.status = 'active') then
    raise exception 'choose an active coach of this studio' using errcode = 'PT422';
  end if;
  if p_instructor_id = v_rec.instructor_id then
    raise exception 'that coach already has this class' using errcode = 'PT409';
  end if;

  -- The class already happened: nobody is asked to confirm the assignment.
  perform set_config('studiior.pay_taught_by', '1', true);
  update class_occurrences set instructor_id = p_instructor_id where id = p_occurrence_id;
  perform set_config('studiior.pay_taught_by', '', true);

  -- The same heads, on the new coach's rate card (75 (l)).
  c := compute_class_pay_run(p_occurrence_id, nullif(v_rec.basis ->> 'booked_paid', '')::int);
  if not coalesce((c ->> 'ok')::boolean, false) then
    raise exception 'that coach has no rate on file for that date' using errcode = 'PT409';
  end if;

  update instructor_pay_records
     set instructor_id = p_instructor_id,
         amount_cents = (c ->> 'amount_cents')::int,
         rate_version_id = (c ->> 'rate_version_id')::uuid,
         basis = (c -> 'basis') || jsonb_build_object(
                   'taught_by_moved_from', v_rec.instructor_id,
                   'amount_before_cents', v_rec.amount_cents)
   where id = v_rec.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'pay.taught_by', 'instructor_pay_records', v_rec.id,
    jsonb_build_object('instructor_id', v_rec.instructor_id, 'amount_cents', v_rec.amount_cents),
    jsonb_build_object('occurrence_id', p_occurrence_id, 'instructor_id', p_instructor_id,
                       'amount_cents', (c ->> 'amount_cents')::int));
  return jsonb_build_object('ok', true, 'amount_cents', (c ->> 'amount_cents')::int);
end $fn$;

-- ---------------------------------------------------------------------------
-- Re-issues (live definitions; only the Decision 141 lines differ)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.close_pay_period(p_period_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p pay_periods%rowtype; n int; v_total bigint; v_tz text; v_classes jsonb;
begin
  select * into p from pay_periods where id = p_period_id;
  if not found then raise exception 'no such period' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(p.studio_id), false) then
    raise exception 'only owners and managers close a period' using errcode = 'PT403';
  end if;
  if p.status = 'closed' then
    raise exception 'that period is already closed' using errcode = 'PT409';
  end if;

  select timezone into v_tz from studios where id = p.studio_id;
  select jsonb_agg(jsonb_build_object(
           'occurrence_id', o.id,
           'name', o.name,
           'when', to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon') || ' ' || fmt_clock_s(o.starts_at, p.studio_id),
           'instructor', i.display_name,
           'booked', (select count(*) from bookings b where b.occurrence_id = o.id
                       and b.status in ('booked','attended','pending_payment','waitlisted'))) order by o.starts_at)
    into v_classes
    from instructor_pay_records r
    join class_occurrences o on o.id = r.occurrence_id
    join instructors i on i.id = r.instructor_id
   where r.period_id = p_period_id and r.type = 'class' and r.confirmed_at is null
     -- Decision 141 (8), (12): only a "Check this class" item blocks the close.
     and pay_line_state_run(r.id) = 'check';
  if v_classes is not null then
    return jsonb_build_object('ok', false, 'reason', 'held_records', 'classes', v_classes);
  end if;

  select count(*), coalesce(sum(amount_cents), 0) into n, v_total
    from instructor_pay_records where period_id = p_period_id;

  update pay_periods set status = 'closed', closed_at = now(), closed_by = auth.uid()
   where id = p_period_id;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p.studio_id, auth.uid(), 'pay_period.closed', 'pay_periods', p_period_id,
          jsonb_build_object('records', n, 'total_cents', v_total,
                             'starts_on', p.starts_on, 'ends_on', p.ends_on));

  return jsonb_build_object('ok', true, 'period_id', p_period_id,
    'records', n, 'total_cents', v_total,
    'note', 'Closed. Corrections from here are adjustments in the next period.');
end $function$;

CREATE OR REPLACE FUNCTION public.studio_unconfirmed_pay_count(p_studio_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not coalesce(is_manager_up(p_studio_id), false) and not is_service_context() then
    raise exception 'not authorised' using errcode = 'PT403';
  end if;
  return (select count(*)::int from instructor_pay_records pr
            join class_occurrences o on o.id = pr.occurrence_id
           where pr.studio_id = p_studio_id and pr.type = 'class'
             and pr.confirmed_at is null and o.status <> 'cancelled'
             -- Decision 141: the count is the "Check this class" items.
             and pay_line_state_run(pr.id) = 'check');
end $function$;

CREATE OR REPLACE FUNCTION public.resolve_unrecorded_all_ran(p_period_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p pay_periods%rowtype; r record; v_n int := 0;
begin
  select * into p from pay_periods where id = p_period_id;
  if not found then raise exception 'no such period' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(p.studio_id), false) then
    raise exception 'only owners and managers resolve a period' using errcode = 'PT403';
  end if;
  for r in
    select rec.occurrence_id from instructor_pay_records rec
     where rec.period_id = p_period_id and rec.type = 'class' and rec.confirmed_at is null
       and pay_line_state_run(rec.id) = 'check'  -- Decision 141
  loop
    perform resolve_unrecorded_class(r.occurrence_id, 'ran');
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'resolved', v_n);
end $function$;

CREATE OR REPLACE FUNCTION public.finalise_attendance_sweep()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_marked int := 0; v_occs int := 0; r record; v_n int; v_tz text; v_fname text; v_when text; v_morning timestamptz; v_bk uuid;
begin
  if not is_service_context() then
    raise exception 'the finalisation sweep is a background job' using errcode = 'PT403';
  end if;

  for r in
    select o.id, o.studio_id, o.name, o.starts_at, o.ends_at, o.instructor_id, s.timezone as tz, s.name as studio_name
      from class_occurrences o
      join studios s on s.id = o.studio_id
      join studio_settings ss on ss.studio_id = o.studio_id
     where ss.finalise_attendance
       and o.status = 'scheduled'
       and o.attendance_finalised_at is null
       and o.ends_at < now()
       and now() >= (((o.ends_at at time zone s.timezone)::date + ss.finalise_days_after)::timestamp at time zone s.timezone)
  loop
    -- Decision 75(f): a scanned/desk check-in leaves the booking 'booked'. Flip
    -- every booked booking that HAS a check_in to attended first, then no_show
    -- only the remainder.
    update bookings set status = 'attended', updated_at = now()
     where occurrence_id = r.id and status = 'booked'
       and exists (select 1 from check_ins ci where ci.booking_id = bookings.id);

    -- Decision 35 (b): one booking at a time through mark_no_show_run, the same
    -- body Mark no-show uses on the roster.
    v_n := 0;
    for v_bk in select id from bookings where occurrence_id = r.id and status = 'booked' order by booked_at, id loop
      perform mark_no_show_run(v_bk, null);
      v_n := v_n + 1;
    end loop;

    update class_occurrences set attendance_finalised_at = now(), updated_at = now() where id = r.id;

    -- Decision 75(g): true up the pay line on checked-in heads (self-guarded).
    perform finalise_pay_true_up(r.id);

    v_occs := v_occs + 1;
    v_marked := v_marked + v_n;

    if v_n > 0 and r.instructor_id is not null and instructor_user_id(r.instructor_id) is not null then
      v_tz := r.tz;
      select split_part(coalesce(i.display_name, ''), ' ', 1) into v_fname
        from instructors i where i.id = r.instructor_id;
      v_when := to_char(r.starts_at at time zone v_tz, 'FMDay FMDD FMMon, HH24:MI');
      v_morning := (date_trunc('day', now() at time zone v_tz) + interval '8 hours') at time zone v_tz;
      insert into notifications (studio_id, recipient_type, user_id, template_key, channel,
                                 payload, dedupe_key, scheduled_for, status)
      values (r.studio_id, 'staff', instructor_user_id(r.instructor_id), 'instructor_unmarked_bookings', 'email',
              jsonb_build_object('first_name', coalesce(nullif(v_fname, ''), 'there'),
                                 'count', v_n, 'class_name', r.name, 'when', v_when,
                                 'studio_name', r.studio_name),
              'unmarked:' || r.id::text, v_morning, 'scheduled')
      on conflict (dedupe_key) do nothing;
    end if;
  end loop;

  -- Decision 141 (2): confirm for pay every class line that is ready.
  perform auto_confirm_class_pay_run(null);

  insert into job_runs (job_key, run_for, status, finished_at)
  values ('finalise_attendance', current_date, 'done', now())
  on conflict (job_key, run_for) do update
     set attempts = job_runs.attempts + 1, started_at = now(), status = 'done', finished_at = now();

  return jsonb_build_object('occurrences', v_occs, 'marked', v_marked);
end $function$;

CREATE OR REPLACE FUNCTION public.pay_statement(p_instructor_id uuid, p_period_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  p pay_periods%rowtype; v_studio uuid; v_tz text; v_name text; v_cur char(3);
  v_lines jsonb; v_sub jsonb; v_total bigint; v_self boolean; v_conf bigint; v_held bigint;
  v_settle_dow int; v_settle_offset int; v_held_count int;
  v_paid_on date; v_method text; v_reference text; v_status text;
begin
  select * into p from pay_periods where id = p_period_id;
  if not found then raise exception 'no such period' using errcode = 'PT404'; end if;
  v_studio := p.studio_id;

  select exists (select 1 from instructors i join studio_staff ss on ss.id = i.staff_id
                  where i.id = p_instructor_id and ss.user_id = auth.uid())
    into v_self;
  if not coalesce(is_manager_up(v_studio), false) and not coalesce(v_self, false) then
    raise exception 'that is not your statement' using errcode = 'PT403';
  end if;

  select timezone, currency into v_tz, v_cur from studios where id = v_studio;
  select pay_settle_dow, pay_settle_offset_days into v_settle_dow, v_settle_offset
    from studio_settings where studio_id = v_studio;
  select display_name into v_name from instructors where id = p_instructor_id;

  -- Paid = a settlement row for this instructor and period (the money moved
  -- elsewhere and the studio recorded it). That is the third header state.
  select paid_on, method, reference into v_paid_on, v_method, v_reference
    from instructor_pay_settlements
   where period_id = p_period_id and instructor_id = p_instructor_id;
  v_status := case when v_paid_on is not null then 'paid' else p.status::text end;

  select jsonb_agg(l order by l ->> 'sort'), coalesce(sum(amt), 0)
    into v_lines, v_total
  from (
    select
      jsonb_build_object(
        'sort', coalesce(to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD HH24:MI'),
                         to_char(r.created_at at time zone v_tz, 'YYYY-MM-DD HH24:MI')),
        'type', r.type,
        -- Decision 75 (m): a class line opens its roster.
        'occurrence_id', case when r.type = 'class' then r.occurrence_id end,
        'date', coalesce(to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMon'),
                         to_char(r.created_at at time zone v_tz, 'FMDay FMDD FMMon')),
        'time', fmt_clock_s(o.starts_at, v_studio),
        'name', case r.type
                  when 'class' then o.name
                  when 'conversion' then 'Conversion — ' || coalesce(r.basis ->> 'member_name', 'a member')
                                          || ' (' || coalesce(r.basis ->> 'plan_name', 'a plan') || ')'
                  else coalesce(r.note, 'Adjustment') end,
        'status', case
                    when r.type <> 'class' then null
                    when o.status <> 'cancelled' then 'ran'
                    when o.cancellation_cause = 'unmet_minimum' then 'did not run'
                    else 'cancelled — ' || o.cancellation_cause::text end,
        -- Decision 75(i): booked at cutoff, and the checked-in count once the
        -- class has been finalised (null before — "awaiting attendance").
        'booked', case when r.type = 'class' then o.booked_at_cutoff end,
        'checked_in', case when r.type = 'class' then (r.basis ->> 'checked_in')::int end,
        'heads_paid', case when r.type = 'class' then coalesce((r.basis ->> 'heads_paid')::int, (r.basis ->> 'checked_in')::int) end,
        'finalised', case when r.type = 'class' then (r.basis ? 'finalised_at') else null end,
        'headcount', case when r.type = 'class' then o.booked_at_cutoff end,
        -- Decision 129: a held-open class's final cut-off (its pay cut-off, 75 (l)).
        'held_open_until', case when r.type = 'class' and o.held_open_until is not null
                                then fmt_clock_s(o.held_open_until, v_studio) end,
        -- DECISION 32 note, now a detail line: a late booker after the cutoff.
        'headcount_note', case
            when (r.basis ->> 'booked_at_start') is not null
             and (r.basis ->> 'booked_at_start')::int
                 > coalesce((r.basis ->> 'booked_at_cutoff')::int, 0)
            then coalesce(r.basis ->> 'booked_at_cutoff', '0') || ' at cutoff, '
                 || (r.basis ->> 'booked_at_start') || ' at start'
            when r.type = 'adjustment' and (r.basis ->> 'true_up_of') is not null
            then coalesce(r.basis ->> 'booked_at_cutoff', '0') || ' at cutoff, '
                 || coalesce(r.basis ->> 'booked_at_start', '0') || ' at start'
            else null end,
        -- A class or adjustment carried from a now-closed period (straggler /
        -- finalise true-up) is tagged "from the previous period".
        'from_previous_period', ((r.basis ->> 'original_period') is not null
                                 and (r.basis ->> 'original_period') <> p_period_id::text),
        -- A conversion bonus can land in a period after the class that earned
        -- it; show that first-class date so the line reads sensibly.
        'first_class_on', case when r.type = 'conversion' then r.basis ->> 'first_class_on' end,
        'capacity',  case when r.type = 'class' then o.capacity end,
        'amount_cents', r.amount_cents,
        'confirmed', r.confirmed_at is not null,
        'state', pay_line_state_run(r.id),  -- Decision 141
        'payable', r.type <> 'class' or r.confirmed_at is not null,
        'note', r.note,
        'basis', r.basis) as l,
      r.amount_cents as amt
      from instructor_pay_records r
      left join class_occurrences o on o.id = r.occurrence_id
     where r.instructor_id = p_instructor_id and r.period_id = p_period_id
  ) x;

  select coalesce(sum(amount_cents) filter (where type <> 'class' or confirmed_at is not null), 0),
         coalesce(sum(amount_cents) filter (where type = 'class' and confirmed_at is null), 0),
         count(*) filter (where type = 'class' and confirmed_at is null)
    into v_conf, v_held, v_held_count
    from instructor_pay_records where instructor_id = p_instructor_id and period_id = p_period_id;

  select jsonb_object_agg(t, s) into v_sub from (
    select type::text as t, sum(amount_cents) as s
      from instructor_pay_records
     where instructor_id = p_instructor_id and period_id = p_period_id
     group by type) y;

  return jsonb_build_object('ok', true,
    'instructor_id', p_instructor_id, 'instructor_name', v_name,
    'period_id', p.id, 'starts_on', p.starts_on, 'ends_on', p.ends_on,
    'status', v_status, 'currency', v_cur,
    'settle_on', pay_settle_on(p.ends_on, v_settle_dow, v_settle_offset),
    'paid_on', v_paid_on, 'paid_method', v_method, 'paid_reference', v_reference,
    'lines', coalesce(v_lines, '[]'::jsonb),
    'subtotals', coalesce(v_sub, '{}'::jsonb),
    'total_cents', v_total,
    'confirmed_cents', v_conf, 'held_cents', v_held, 'held_count', v_held_count);
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_pay_summary(p_instructor_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_tz text; v_cur char(3); v_period pay_periods%rowtype; v_rows jsonb;
        v_settle_dow int; v_settle_offset int;
begin
  select i.studio_id into v_studio from instructors i where i.id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  if not (is_this_instructor(p_instructor_id) or is_manager_up(v_studio)) then
    raise exception 'that is somebody else''s pay' using errcode = 'PT403';
  end if;
  select s.timezone, s.currency into v_tz, v_cur from studios s where s.id = v_studio;
  select pay_settle_dow, pay_settle_offset_days into v_settle_dow, v_settle_offset
    from studio_settings where studio_id = v_studio;

  select * into v_period from pay_periods
   where studio_id = v_studio and status = 'open'
   order by starts_on limit 1;

  if v_period.id is null then
    return jsonb_build_object('state', 'no_period', 'currency', v_cur,
      'empty_hint', 'Your studio has not opened a pay period yet. Once it does, every class you teach lands here with what it paid.');
  end if;

  select coalesce(jsonb_agg(to_jsonb(x) order by x.starts_at desc), '[]'::jsonb)
    into v_rows from (
    select pr.id, pr.occurrence_id, o.name, o.starts_at,
           to_char(o.starts_at at time zone v_tz, 'DD Mon ') || fmt_clock_s(o.starts_at, v_studio) as local_when,
           pr.amount_cents,
           coalesce((pr.basis ->> 'base_cents')::int, 0) as base_cents,
           coalesce((pr.basis ->> 'per_head_cents')::int, 0) as per_head_cents,
           coalesce((pr.basis ->> 'full_house_bonus_cents')::int, 0) as bonus_cents,
           coalesce((pr.basis ->> 'booked_at_cutoff')::int, 0) as head_count,
           pr.type::text as kind,
           o.status::text as occurrence_status,
           o.cancellation_cause::text as cancellation_cause,
           o.status = 'cancelled' as did_not_run,
           pr.confirmed_at is not null as confirmed,
           pay_line_state_run(pr.id) as state,  -- Decision 141
           (pr.type = 'class' and pr.confirmed_at is null) as held
      from instructor_pay_records pr
      left join class_occurrences o on o.id = pr.occurrence_id
     where pr.instructor_id = p_instructor_id and pr.period_id = v_period.id) x;

  return jsonb_build_object(
    'state', case when jsonb_array_length(v_rows) = 0 then 'empty' else 'ok' end,
    'currency', v_cur,
    'period', jsonb_build_object('id', v_period.id, 'starts_on', v_period.starts_on,
                                 'ends_on', v_period.ends_on, 'status', v_period.status,
                                 'settle_on', pay_settle_on(v_period.ends_on, v_settle_dow, v_settle_offset)),
    'total_cents', (select coalesce(sum((r ->> 'amount_cents')::bigint), 0)
                      from jsonb_array_elements(v_rows) r),
    'classes_paid', (select count(*) from jsonb_array_elements(v_rows) r
                      where (r ->> 'did_not_run')::boolean is not true),
    'not_running_paid', (select count(*) from jsonb_array_elements(v_rows) r
                          where (r ->> 'did_not_run')::boolean),
    'held_cents', (select coalesce(sum((r ->> 'amount_cents')::bigint), 0)
                     from jsonb_array_elements(v_rows) r where (r ->> 'held')::boolean),
    'records', v_rows,
    'empty_hint', 'Nothing in this period yet. A class pays once it is done, so today''s classes appear tonight.',
    'read_only', 'These are the studio''s figures. If something looks wrong, tell them — nothing here can be edited from this screen.');
end $function$;

CREATE OR REPLACE FUNCTION public.pay_period_export(p_period_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare pr pay_periods%rowtype; v_tz text; v_cur char(3); v_rows jsonb; v_sum jsonb;
        v_settle_dow int; v_settle_offset int;
begin
  select * into pr from pay_periods where id = p_period_id;
  if not found then raise exception 'no such period' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(pr.studio_id), false) then
    raise exception 'only owners and managers export payroll' using errcode = 'PT403';
  end if;
  select timezone, currency into v_tz, v_cur from studios where id = pr.studio_id;
  select pay_settle_dow, pay_settle_offset_days into v_settle_dow, v_settle_offset
    from studio_settings where studio_id = pr.studio_id;

  select jsonb_agg(l order by l ->> 'instructor_name', l ->> 'sort') into v_rows from (
    select jsonb_build_object(
      'instructor_id', r.instructor_id,
      'instructor_name', i.display_name,
      'sort', coalesce(to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD HH24:MI'),
                       to_char(r.created_at at time zone v_tz, 'YYYY-MM-DD HH24:MI')),
      'date', to_char(coalesce(o.starts_at, r.created_at) at time zone v_tz, 'YYYY-MM-DD'),
      'time', to_char(o.starts_at at time zone v_tz, 'HH24:MI'),
      'name', case r.type
                when 'class' then o.name
                when 'conversion' then 'Conversion — ' || coalesce(r.basis ->> 'member_name', 'a member')
                else coalesce(r.note, 'Adjustment') end,
      'status', case
                  when r.type <> 'class' then null
                  when o.status <> 'cancelled' then 'ran'
                  when o.cancellation_cause = 'unmet_minimum' then 'did not run'
                  else 'cancelled — ' || o.cancellation_cause::text end,
      'headcount', case when r.type = 'class' then o.booked_at_cutoff end,
      -- DECISION 32: identical note to pay_statement, from the same basis.
      'headcount_note', case
          when (r.basis ->> 'booked_at_start') is not null
           and (r.basis ->> 'booked_at_start')::int
               > coalesce((r.basis ->> 'booked_at_cutoff')::int, 0)
          then coalesce(r.basis ->> 'booked_at_cutoff', '0') || ' at cutoff, '
               || (r.basis ->> 'booked_at_start') || ' at start'
          when r.type = 'adjustment' and (r.basis ->> 'true_up_of') is not null
          then coalesce(r.basis ->> 'booked_at_cutoff', '0') || ' at cutoff, '
               || coalesce(r.basis ->> 'booked_at_start', '0') || ' at start'
          else null end,
      'rate_version_id', r.rate_version_id,
      'amount_cents', r.amount_cents,
      'category', case r.type
                    when 'conversion' then 'bonus'
                    when 'adjustment' then 'adjustment'
                    else case when o.status <> 'cancelled' then 'taught'
                              when o.cancellation_cause = 'unmet_minimum' then 'not run'
                              else 'cancelled' end end,
      'confirmed', r.confirmed_at is not null,
      'state', pay_line_state_run(r.id)) as l  -- Decision 141
      from instructor_pay_records r
      join instructors i on i.id = r.instructor_id
      left join class_occurrences o on o.id = r.occurrence_id
     where r.period_id = p_period_id) x;

  select jsonb_agg(s order by s ->> 'instructor_name') into v_sum from (
    select jsonb_build_object('instructor_id', r.instructor_id, 'instructor_name', i.display_name,
      'total_cents', sum(r.amount_cents),
      'held_cents', coalesce(sum(r.amount_cents) filter (where r.type='class' and r.confirmed_at is null), 0)) as s
      from instructor_pay_records r join instructors i on i.id = r.instructor_id
     where r.period_id = p_period_id group by r.instructor_id, i.display_name) y;

  return jsonb_build_object('ok', true, 'period_id', pr.id,
    'starts_on', pr.starts_on, 'ends_on', pr.ends_on, 'status', pr.status, 'currency', v_cur,
    'settle_on', pay_settle_on(pr.ends_on, v_settle_dow, v_settle_offset),
    'rows', coalesce(v_rows, '[]'::jsonb), 'summary', coalesce(v_sum, '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION public.daily_money_check(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_items jsonb := '[]'::jsonb; v_html text := ''; v_text text := '';
  r record; v_n int; v_line text;
begin
  if not is_service_context() then
    raise exception 'the daily check runs as the backend' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;

  for r in
    -- 1. reservation fee paid, no seat, no credit
    select mname(b.member_id) || ': paid a reservation fee for ' || cname(b.occurrence_id)
           || ' but has no seat and no credit' as line
      from payments p
      join bookings b on b.id = p.booking_id
     where p.studio_id = p_studio_id and p.kind = 'reservation_fee'
       and p.status in ('succeeded','partially_refunded')
       and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from member_credits mc
                        where mc.booking_id = b.id and mc.reason = 'reservation_credit' and mc.voided_at is null)
    union all
    -- 2. a hold older than its window
    select mname(b.member_id) || ': the hold on ' || cname(b.occurrence_id)
           || ' expired ' || ago(b.hold_until) || ' and is still open'
      from bookings b
     where b.studio_id = p_studio_id and b.hold_until is not null and b.hold_until < now()
       and b.status in ('booked','pending_payment')
    union all
    -- 3. a succeeded payment attached to nothing
    select mname(p.member_id) || ': a succeeded payment of ' || money_txt(p.amount_cents, p.currency)
           || ' is attached to nothing'
      from payments p
     where p.studio_id = p_studio_id and p.status = 'succeeded'
       and p.membership_id is null and p.booking_id is null
       and p.product_order_id is null and p.group_purchase_id is null
       -- Decision 108 (b): a member-less payment (a gift card) is attached to its card.
       and p.member_id is not null
    union all
    -- 4. a member with an active plan still marked lead
    select mname(m.id) || ': has an active plan but is still marked lead'
      from members m
     where m.studio_id = p_studio_id and m.status = 'lead' and m.deleted_at is null and not m.is_test_account
       and exists (select 1 from memberships ms where ms.member_id = m.id and ms.status = 'active')
    union all
    -- 5. a live booking in a cancelled or ended class
    select mname(b.member_id) || ': booked in ' || cname(b.occurrence_id)
           || case when o.status = 'cancelled' then ' which was cancelled' else ' which has already ended' end
      from bookings b join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id and b.status in ('booked','pending_payment')
       and (o.status = 'cancelled' or (o.status = 'scheduled' and o.ends_at < now()))
    union all
    -- 6. a member double-booked in one class
    select mname(x.member_id) || ': booked twice in ' || cname(x.occurrence_id)
      from (select member_id, occurrence_id from bookings
             where studio_id = p_studio_id and status in ('booked','attended','pending_payment')
             group by member_id, occurrence_id having count(*) > 1) x
    union all
    -- 7. a notification unsent for more than an hour
    select (select count(*) from notifications n
             where n.studio_id = p_studio_id and n.status = 'scheduled'
               and n.scheduled_for < now() - interval '1 hour')::text
           || ' emails have been waiting over an hour to send'
     where exists (select 1 from notifications n
                    where n.studio_id = p_studio_id and n.status = 'scheduled'
                      and n.scheduled_for < now() - interval '1 hour')
    union all
    -- 8. an attended booking with no signed waiver
    select mname(b.member_id) || ': attended ' || cname(b.occurrence_id) || ' without signing the waiver'
      from bookings b join members m on m.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'attended'
       and coalesce((select require_waiver from studio_settings where studio_id = p_studio_id), false)
       and exists (select 1 from waiver_versions wv where wv.studio_id = p_studio_id)
       and m.waiver_signed_at is null and not m.is_test_account
    union all
    -- 9. emails that failed in the last day, with the reason
    select count(*)::text || ' emails failed: ' || coalesce(nullif(btrim(fx.reason), ''), 'no reason given')
      from (select coalesce(split_part(error, ':', 1), 'unknown') as reason
              from notifications
             where studio_id = p_studio_id and status = 'failed'
               and coalesce(failed_at, created_at) > now() - interval '1 day') fx
     group by fx.reason
    union all
    -- 10. Decision 103(h): a credit-covered booking the owing shape would dun
    -- (the covered marker is missing). The belt against a covered booking being
    -- reported as due; member_reservation_dues excludes covered bookings.
    select mname(b.member_id) || ': covered booking ' || cname(b.occurrence_id)
           || ' is reported as owing the fee'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
     where b.studio_id = p_studio_id
       and not coalesce(b.reservation_credit_covered, false)
       and exists (select 1 from audit_logs a where a.action = 'reservation.credit_used'
                    and a.entity_table = 'bookings' and a.entity_id = b.id)
       and b.status = 'booked' and b.payment_source = 'comp'
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
    union all
    -- 11. Decision 108 (a): a flex class before its cut-off carrying a
    -- reached-minimum mark with fewer paid seats than its minimum.
    select cname(o.id) || ' is marked as reached its minimum with '
           || pc.paid || ' paid of ' || o.minimum_bookings
      from class_occurrences o
      cross join lateral (select count(*)::int as paid from bookings b
             where b.occurrence_id = o.id
               and b.status in ('booked','attended','no_show','pending_payment')
               and not (coalesce(b.payment_source = 'drop_in', false)
                        and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) pc
     where o.studio_id = p_studio_id and o.status = 'scheduled'
       and coalesce(o.flex, false) and o.committed_at is null
       and (o.flex_reached_minimum_at is not null or o.core_reached_minimum_at is not null)
       and o.minimum_bookings is not null and pc.paid < o.minimum_bookings
       and now() < coalesce((select g.cutoff_at from occurrence_guarantee_run(o.id) g), o.starts_at)
    union all
    -- 12. Decision 108 (a) and (c): a pay line whose amount does not match its
    -- own recorded basis, read at the tier the class had when it was decided.
    -- Settled lines (corrected, voided, restored) are skipped.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency) || ' but its basis gives '
           || money_txt((rv ->> 'basis_expected')::int, ipr.currency)
      from instructor_pay_records ipr
      cross join lateral pay_line_review_run(ipr.id) rv
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'basis_expected') is not null
       and (rv ->> 'basis_expected')::int <> ipr.amount_cents
    union all
    -- 12b. Decision 108 (b) and (c): a pay line on a decided class whose amount
    -- differs from 75 (l). Settled lines are skipped, and a class whose tier
    -- changed since it was decided is left to item 12's basis check.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency)
           || case when x.expected = 0 and o.status = 'cancelled'
                   then ' but the class did not run and pays nothing'
                   else ' but the rules give ' || money_txt(x.expected, ipr.currency) end
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
      join class_occurrences o on o.id = ipr.occurrence_id
      cross join lateral pay_line_review_run(ipr.id) rv
      cross join lateral (select (compute_class_pay_run(o.id) ->> 'amount_cents')::int as expected) x
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and (o.status = 'cancelled' or o.attendance_finalised_at is not null)
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'decision_tier') is not distinct from (rv ->> 'today_tier')
       and x.expected is not null and x.expected <> ipr.amount_cents
    union all
    -- 13. Decision 103 (j): a free first class seat past its deadline that was
    -- kept because its due email was never sent.
    select mname(b.member_id) || ': ' || cname(b.occurrence_id)
           || ' was kept because the pay-to-keep email never reached them'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
      join members mb on mb.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'booked' and b.payment_source = 'comp'
       and o.starts_at > now() - interval '1 day'
       and not coalesce(b.reservation_credit_covered, false)
       and mb.reservation_fee_waived_at is null and not coalesce(b.reservation_fee_waived, false)
       and not mb.is_test_account
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) <= now()
       and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
       and exists (select 1 from notifications n
                    where n.dedupe_key = 'free_reservation_due:' || b.id
                       or n.dedupe_key like 'free_reservation_due:' || b.id || ':%')
       and not free_due_sent(b.id, o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)))
    union all
    -- 14. Decision 108 (b): a class that ran with no pay line.
    select coalesce(cname(o.id), 'A class') || ' ran with no pay line'
      from class_occurrences o
      join studio_settings st on st.studio_id = o.studio_id
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is not null
       and (coalesce(st.guarantees_enabled, false) or coalesce(st.flex_enabled, false))
       and o.ends_at < now() - interval '1 hour' and o.starts_at > now() - interval '14 days'
       and not exists (select 1 from instructor_pay_records ipr2 where ipr2.occurrence_id = o.id)
    union all
    -- 15. Decision 108 (b): an always-runs class past its start never committed.
    select coalesce(cname(o.id), 'An always-runs class') || ' started and was never committed'
      from class_occurrences o
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.studio_id = p_studio_id and o.status = 'scheduled' and g.tier = 'always'
       and o.committed_at is null
       and o.starts_at < now() - interval '30 minutes' and o.starts_at > now() - interval '14 days'
    union all
    -- 16. Decision 141 (6): a class that ran with nobody checked in.
    select 'Check this class: ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' with '
           || coalesce((select display_name from instructors where id = ipr.instructor_id), 'a coach')
           || ' had nobody checked in. Settle it on the Pay page'
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
     where ipr.studio_id = p_studio_id and ipr.type = 'class' and ipr.confirmed_at is null
       and pay_line_state_run(ipr.id) = 'check'
    union all
    -- 17. Decision 118: a plan bought without an account, not claimed in 30 days.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' bought, not yet claimed for 30 days'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'held'
       and xp.completed_at < now() - interval '30 days'
    union all
    -- 18. Decision 118: an intro offer refund at claim that did not go through.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': the refund for '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' did not go through. Refund it from Bought, not yet claimed'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'refund_pending'
       and xp.updated_at < now() - interval '1 hour'
    union all
    -- 19. Decision 108 (d): a flex class cancelled at the cut-off while it held
    -- first-timers whose fee was settled (103 (m)). Run it anyway brings it back.
    select 'Flex class cancelled at the cut-off with first-timers whose fee was settled: '
           || cname(o.id)
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'cancelled'
       and o.cancellation_cause = 'unmet_minimum'
       and o.cancelled_at > now() - interval '2 days'
       and exists (select 1 from bookings b
                    where b.occurrence_id = o.id and b.status = 'cancelled'
                      and b.payment_source = 'comp'
                      and b.release_reason in ('trial_not_confirmed','studio_released')
                      and (coalesce(b.reservation_credit_covered, false)
                              or coalesce(b.reservation_fee_waived, false)
                              or coalesce(b.reservation_pay_at_studio, false)
                              or exists (select 1 from members m2 where m2.id = b.member_id and m2.reservation_fee_waived_at is not null)
                              or exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee'
                                          and p2.status in ('succeeded','partially_refunded'))))
    union all
    -- 20. Decision 103 (n): the fee was to be paid at the studio and is not recorded.
    select 'Reservation fee to collect at the studio: ' || mname(b.member_id) || ', ' || cname(b.occurrence_id)
      from bookings b
     where b.studio_id = p_studio_id and coalesce(b.reservation_pay_at_studio, false)
       and b.status in ('attended','no_show')
       and not exists (select 1 from payments p where p.booking_id = b.id and p.kind = 'reservation_fee'
                        and p.status in ('succeeded','partially_refunded'))
    union all
    -- 21. Decision 139 (8): booked, no coach, in the next 3 days.
    select to_char(o.starts_at at time zone v_tz, 'FMDay') || ' ' || fmt_clock_s(o.starts_at, o.studio_id) || ' ' || o.name
           || ' has ' || o.booked_count || ' booked and no coach yet.'
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is null
       and coalesce(o.booked_count, 0) > 0
       and o.starts_at > now() and o.starts_at < now() + interval '3 days'
    union all
    -- 22. Decision 123 (e): the database was slow (cron runs that could not start).
    select 'The database was slow ' || c.n || ' times yesterday.'
      from (select coalesce(cron_slow_count_run(now() - interval '1 day'), 0) as n) c
     where c.n > 3
  loop
    -- Decision 108 (b): one null line must never wipe the list.
    v_line := coalesce(r.line, 'An item with a missing name');
    v_items := v_items || to_jsonb(v_line);
    v_html  := v_html  || '<li>' || replace(replace(v_line, '&', '&amp;'), '<', '&lt;') || '</li>';
    v_text  := v_text  || '- ' || v_line || E'\n';
  end loop;

  v_n := jsonb_array_length(v_items);
  return jsonb_build_object(
    'n', v_n,
    'all_clear', v_n = 0,
    'items', v_items,
    'items_html', case when v_n = 0 then '<p>All clear.</p>' else '<ul>' || v_html || '</ul>' end,
    'items_text', case when v_n = 0 then 'All clear.' else v_text end,
    'count_label', case when v_n = 0 then 'all clear'
                        else v_n::text || ' item' || case when v_n = 1 then '' else 's' end end);
end $function$;

CREATE OR REPLACE FUNCTION public.tg_stamp_assignment_request()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_on boolean;
begin
  if tg_op = 'UPDATE' and new.instructor_id is not distinct from old.instructor_id then
    return new;
  end if;
  -- Decision 141 (14): "Taught by" moves a class already taught; nobody is
  -- asked to confirm it.
  if coalesce(current_setting('studiior.pay_taught_by', true), '') = '1' then
    new.assignment_requested_at := null;
    return new;
  end if;
  -- The arrangement changed: a prior confirmation no longer holds.
  new.assignment_confirmed_at := null;
  new.assignment_confirmed_by := null;
  new.assignment_requested_at := null;
  if new.instructor_id is not null then
    select assignment_confirmations into v_on from studio_settings where studio_id = new.studio_id;
    if coalesce(v_on, false) and instructor_user_id(new.instructor_id) is not null then
      new.assignment_requested_at := now();
    end if;
  end if;
  return new;
end $function$;


-- ---------------------------------------------------------------------------
-- Grants. New internal functions closed; manager functions authenticated only.
-- The coach's check-in for pay is closed to client roles (Decision 141 (15)).
-- ---------------------------------------------------------------------------
revoke all on function pay_line_state_run(uuid) from public, anon, authenticated;
revoke all on function auto_confirm_class_pay_run(uuid) from public, anon, authenticated;
revoke all on function pay_check_items(uuid) from public, anon;
revoke all on function pay_did_not_teach(uuid, text) from public, anon;
revoke all on function pay_taught_by(uuid, uuid) from public, anon;
grant execute on function pay_check_items(uuid) to authenticated;
grant execute on function pay_did_not_teach(uuid, text) to authenticated;
grant execute on function pay_taught_by(uuid, uuid) to authenticated;
revoke all on function instructor_confirm_class(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- One-time release: lines held only for lack of the coach's confirmation, in
-- OPEN periods, by the same rules. Each is audited. Closed periods untouched.
-- ---------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in
    select ipr.id, ipr.studio_id, ipr.occurrence_id, ipr.instructor_id, ipr.amount_cents
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
     where ipr.type = 'class' and ipr.confirmed_at is null
       and pay_line_state_run(ipr.id) = 'ready'
  loop
    update instructor_pay_records
       set confirmed_at = now(), confirm_method = 'auto',
           confirm_note = 'Confirmed automatically (Decision 141 release)'
     where id = r.id;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (r.studio_id, null, 'pay_record.auto_released', 'instructor_pay_records', r.id,
      jsonb_build_object('occurrence_id', r.occurrence_id, 'instructor_id', r.instructor_id,
                         'amount_cents', r.amount_cents, 'reason', 'Decision 141'));
    n := n + 1;
  end loop;
  raise notice 'Decision 141 release confirmed % lines', n;
end $$;

-- ---------------------------------------------------------------------------
-- Assertions
-- ---------------------------------------------------------------------------
do $$
declare f text; n int;
begin
  foreach f in array array[
    'pay_line_state_run(uuid)', 'auto_confirm_class_pay_run(uuid)',
    'instructor_confirm_class(uuid)', 'daily_money_check(uuid)', 'finalise_attendance_sweep()'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then
      raise exception '% is reachable by a client role', f;
    end if;
  end loop;
  foreach f in array array[
    'pay_check_items(uuid)', 'pay_did_not_teach(uuid,text)', 'pay_taught_by(uuid,uuid)',
    'close_pay_period(uuid)', 'studio_unconfirmed_pay_count(uuid)', 'resolve_unrecorded_all_ran(uuid)',
    'pay_statement(uuid,uuid)', 'instructor_pay_summary(uuid)', 'pay_period_export(uuid)'] loop
    if has_function_privilege('anon', f, 'execute') then raise exception '% is anon-callable', f; end if;
    if not has_function_privilege('authenticated', f, 'execute') then
      raise exception '% lost its authenticated grant', f;
    end if;
  end loop;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
end $$;
