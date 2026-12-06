-- creates: checkin_refused_run(uuid, text, text, jsonb)
-- re-issues: record_check_in(uuid, text), self_check_in(uuid, double precision, double precision, double precision), finalise_pay_true_up(uuid), staff_mark_no_show(uuid, text)
-- =============================================================================
-- Migration 395, Step 40: Decision 35 (d), a late attendance refreshes the
-- line, and a refused check-in leaves a trace.
--   - checkin_refused_run (internal): one audit row checkin.refused (reason,
--     path desk/qr/instructor/self, member, occurrence, the actor), then the
--     refusal jsonb. Revoked from public, anon and authenticated.
--   - record_check_in: not_booked and the window/waiver trigger refusals
--     (PT422, caught) go through it and are RETURNED as reasons, with the
--     trigger's own sentence as message, so the row survives. PT403 (not staff
--     at that studio) still raises and writes nothing.
--   - self_check_in: every reason refusal goes through it; the waiver refusal
--     and a trigger PT422 are returned as reasons instead of raised. PT403
--     (not your booking) still raises; not_found has no booking, no row.
--   - finalise_pay_true_up: in the already-finalised branch, a line finalised
--     in place in an OPEN period gets only basis.checked_in rewritten from
--     check_ins. Amount, heads and seats untouched; closed never touched.
--   - staff_mark_no_show: on a finalised day it now calls
--     finalise_pay_true_up as staff_mark_attended does, so the count follows a
--     correction either way.
-- Re-issued byte-faithfully from the live definitions, only the marked lines
-- changed. create or replace keeps each ACL. anon stays exactly sixteen.
-- =============================================================================

-- ---------------------------------------------------------------- checkin_refused_run (new)
CREATE OR REPLACE FUNCTION public.checkin_refused_run(p_booking_id uuid, p_path text, p_reason text, p_extra jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Decision 35 (d): one audit row per refused check-in, then the refusal the
-- caller returns. Internal: called only by record_check_in and self_check_in,
-- after their own guards, never by a client. Changes no booking.
declare b bookings%rowtype;
begin
  select * into b from bookings where id = p_booking_id;
  if found then
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (b.studio_id, auth.uid(), 'checkin.refused', 'bookings', b.id,
            jsonb_build_object('reason', p_reason, 'path', p_path,
                               'member_id', b.member_id, 'occurrence_id', b.occurrence_id)
            || coalesce(p_extra, '{}'::jsonb));
  end if;
  return jsonb_build_object('ok', false, 'reason', p_reason) || coalesce(p_extra, '{}'::jsonb);
end $function$;

-- ---------------------------------------------------------------- record_check_in (re-issued)
CREATE OR REPLACE FUNCTION public.record_check_in(p_booking_id uuid, p_method text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_b bookings%rowtype; v_o class_occurrences%rowtype;
  -- Decision 35 (d): the path a refusal is recorded under.
  v_path text := case p_method when 'staff' then 'desk' else p_method end;
begin
  if p_method not in ('staff','qr','instructor') then
    raise exception 'unknown check-in method' using errcode = 'PT400';
  end if;

  select * into v_b from bookings where id = p_booking_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select * into v_o from class_occurrences where id = v_b.occurrence_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  -- The checkins_staff boundary, in the function because DEFINER bypasses RLS.
  if not (v_o.studio_id in (select auth_staff_studios()) or is_service_context()) then
    raise exception 'you cannot check members in at that studio' using errcode = 'PT403';
  end if;

  if v_b.status not in ('booked', 'attended') then
    return checkin_refused_run(v_b.id, v_path, 'not_booked');  -- Decision 35 (d)
  end if;

  -- The window trigger and the waiver trigger fire on this insert and raise
  -- PT422 if the window is shut or the member has not signed — the caller maps
  -- those to a sentence, exactly as the direct inserts did.
  begin
    insert into check_ins (studio_id, booking_id, member_id, occurrence_id,
                           method, checked_in_by)
    values (v_o.studio_id, v_b.id, v_b.member_id, v_o.id, p_method::checkin_method, auth.uid());
  exception when unique_violation then
    -- Already has a check_in. Flip the booking in case an older direct-insert
    -- path left it 'booked' (this is the repair for a row the backfill would
    -- otherwise have to catch), then report success.
    update bookings set status = 'attended', updated_at = now()
     where id = v_b.id and status = 'booked';
    return jsonb_build_object('ok', true, 'already', true);
  when sqlstate 'PT422' then
    -- Decision 35 (d): the window or waiver trigger refused. Returned as a
    -- reason (with the trigger's own sentence) so the audit row survives.
    return checkin_refused_run(v_b.id, v_path,
      case when sqlerrm like 'check-in %' then 'window' else 'waiver' end,
      jsonb_build_object('message', sqlerrm));
  end;

  update bookings set status = 'attended', updated_at = now()
   where id = v_b.id and status = 'booked';

  return jsonb_build_object('ok', true, 'checked_in', true);
end $function$;

-- ---------------------------------------------------------------- self_check_in (re-issued)
CREATE OR REPLACE FUNCTION public.self_check_in(p_booking_id uuid, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_accuracy_m double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_b   bookings%rowtype;
  v_m   members%rowtype;
  v_o   class_occurrences%rowtype;
  v_l   locations%rowtype;
  v_set studio_settings%rowtype;
  v_now timestamptz := now();
  v_dist double precision;
  v_cap  int;
  v_eff  double precision;
begin
  select * into v_b from bookings where id = p_booking_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select * into v_m from members where id = v_b.member_id;
  -- Own booking only. A NULL user_id (unclaimed) can never match auth.uid().
  if not coalesce(v_m.user_id = auth.uid(), false) then
    raise exception 'that is not your booking' using errcode = 'PT403';
  end if;

  if v_b.status not in ('booked', 'attended') then
    return checkin_refused_run(v_b.id, 'self', 'not_booked');
  end if;

  select * into v_o from class_occurrences where id = v_b.occurrence_id;
  if v_o.status <> 'scheduled' then
    return checkin_refused_run(v_b.id, 'self', 'class_not_scheduled');
  end if;

  -- Decision 25: only a published month is checkable.
  if not month_published(v_o.studio_id, v_o.starts_at) then
    return checkin_refused_run(v_b.id, 'self', 'month_not_published');
  end if;

  -- §8 window (respecting the escape hatch). The trigger enforces it too; this
  -- pre-check gives a clean sentence rather than a raw trigger error.
  select * into v_set from studio_settings where studio_id = v_o.studio_id;
  if coalesce(v_set.checkin_window_enforced, true) then
    if v_now < v_o.starts_at - make_interval(mins => v_set.checkin_opens_minutes_before)
       or v_now > coalesce(v_o.ends_at, v_o.starts_at) + make_interval(mins => v_set.checkin_closes_minutes_after) then
      return checkin_refused_run(v_b.id, 'self', 'window_closed');
    end if;
  end if;

  -- Waiver at the door (belt-and-braces with the trigger). PT422 like a guest.
  -- Decision 35 (d): returned as a reason, not raised, so the audit row survives.
  if not member_waiver_current(v_m.id, v_o.studio_id) then
    return checkin_refused_run(v_b.id, 'self', 'waiver');
  end if;

  -- Geofence, against the OCCURRENCE's own location.
  select * into v_l from locations where id = v_o.location_id;
  v_cap := coalesce(v_l.self_checkin_accuracy_cap_m, 150);
  if coalesce(v_l.self_checkin_requires_location, true) then
    if v_l.latitude is null or v_l.longitude is null then
      return checkin_refused_run(v_b.id, 'self', 'studio_has_no_location');
    end if;
    if p_lat is null or p_lng is null then
      return checkin_refused_run(v_b.id, 'self', 'no_location');
    end if;
    -- Accuracy is client-supplied: cap it FIRST, or a phone reporting 5000 m
    -- passes from anywhere. Over the cap is its own refusal.
    if p_accuracy_m is not null and p_accuracy_m > v_cap then
      return checkin_refused_run(v_b.id, 'self', 'low_accuracy');
    end if;
    v_dist := earth_distance_m(v_l.latitude, v_l.longitude, p_lat, p_lng);
    v_eff  := least(coalesce(p_accuracy_m, 0), v_cap);
    if v_dist > coalesce(v_l.self_checkin_radius_m, 200) + v_eff then
      return checkin_refused_run(v_b.id, 'self', 'too_far', jsonb_build_object('distance_m', round(v_dist)::int));
    end if;
  else
    -- Trust-based: geofence off. Record a distance only if we have both ends.
    if v_l.latitude is not null and v_l.longitude is not null and p_lat is not null and p_lng is not null then
      v_dist := earth_distance_m(v_l.latitude, v_l.longitude, p_lat, p_lng);
    end if;
  end if;

  -- Write. Idempotent: a second call for the same booking is the same success.
  -- The AFTER-insert health trigger (health_on_check_in -> refresh_member_health)
  -- writes members.health_*; here auth.uid() IS the member, so guard_member_self_update
  -- would block that system cascade (a desk check-in is exempt via is_desk_up).
  -- The flag exempts the health refresh only, the sign_waiver pattern — a client
  -- cannot set it (only this SECURITY DEFINER function does).
  begin
    perform set_config('studiior.checkin_health', '1', true);
    insert into check_ins (studio_id, booking_id, member_id, occurrence_id,
                           method, checked_in_by, distance_m, accuracy_m)
    values (v_o.studio_id, v_b.id, v_m.id, v_o.id, 'self',
            (select id from profiles where id = auth.uid()),
            case when v_dist is not null then round(v_dist)::int else null end,
            case when p_accuracy_m is not null then round(p_accuracy_m)::int else null end);
    update bookings set status = 'attended' where id = v_b.id and status = 'booked';
    perform set_config('studiior.checkin_health', '', true);
  exception when unique_violation then
    perform set_config('studiior.checkin_health', '', true);
    return jsonb_build_object('ok', true, 'already', true);
  when sqlstate 'PT422' then
    -- Decision 35 (d): a trigger refused (window or waiver); recorded, not raised.
    perform set_config('studiior.checkin_health', '', true);
    return checkin_refused_run(v_b.id, 'self',
      case when sqlerrm like 'check-in %' then 'window' else 'waiver' end,
      jsonb_build_object('message', sqlerrm));
  end;

  return jsonb_build_object('ok', true, 'checked_in', true,
    'distance_m', case when v_dist is not null then round(v_dist)::int else null end);
end $function$;

-- ---------------------------------------------------------------- finalise_pay_true_up (re-issued)
CREATE OR REPLACE FUNCTION public.finalise_pay_true_up(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o class_occurrences%rowtype; v_rec instructor_pay_records%rowtype;
  s studio_settings%rowtype; v_kind session_kind; c jsonb;
  v_heads int; v_checked int; v_consumed int; v_cut int; v_basis text; v_new int; v_delta int; p pay_periods%rowtype; v_id uuid;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not is_service_context() and not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'the finalisation true-up is a background job' using errcode = 'PT403';
  end if;

  -- Only when the studio pays on attendance. OFF => the booked basis stands.
  select * into s from studio_settings where studio_id = o.studio_id;
  if not coalesce(s.finalise_attendance, false) then
    return jsonb_build_object('ok', true, 'skipped', 'finalisation_off');
  end if;

  -- Only a committed, still-scheduled class trues up on heads. A not_running or
  -- otherwise cancelled class is paid by its cancellation rule, not a count.
  if o.committed_at is null or o.status <> 'scheduled' then
    return jsonb_build_object('ok', true, 'skipped', 'not a committed running class');
  end if;

  -- A private/duo/trio is a flat line, untouched by headcount.
  select coalesce(ct.session_kind, 'group') into v_kind
    from class_types ct where ct.id = o.class_type_id;
  if coalesce(v_kind, 'group') <> 'group' then
    return jsonb_build_object('ok', true, 'skipped', 'flat_rate');
  end if;

  select * into v_rec from instructor_pay_records
   where occurrence_id = p_occurrence_id and type = 'class';
  if not found then
    return jsonb_build_object('ok', true, 'record', 'none');
  end if;

  -- Idempotent: the in-place path stamps basis.finalised_at; the closed path
  -- leaves an adjustment keyed on finalise_of. Either means we are done.
  if (v_rec.basis ? 'finalised_at')
     or exists (select 1 from instructor_pay_records
                 where type = 'adjustment' and basis ->> 'finalise_of' = p_occurrence_id::text) then
    -- Decision 35 (d): a late attendance correction refreshes ONLY the stored
    -- checked-in count on a line finalised in place whose period is still
    -- open. Amount, heads and seats stay; a closed period is never touched.
    if (v_rec.basis ? 'finalised_at')
       and exists (select 1 from pay_periods pp where pp.id = v_rec.period_id and pp.status = 'open') then
      select count(distinct member_id)::int into v_checked
        from check_ins where occurrence_id = p_occurrence_id;
      update instructor_pay_records
         set basis = jsonb_set(basis, '{checked_in}', to_jsonb(v_checked))
       where id = v_rec.id;
      return jsonb_build_object('ok', true, 'already', 'finalised', 'checked_in', v_checked);
    end if;
    return jsonb_build_object('ok', true, 'already', 'finalised');
  end if;

  -- Decision 75(j): pay follows the seat, not the body. Seats consumed are
  -- attended, no-show and late cancelled (a late cancel is after the cut-off by
  -- definition); a still-booked seat at finalisation is one the sweep is about
  -- to mark attended or no-show, so it counts too. An on-time cancel never
  -- counts. The heads paid are the greater of the count at the cut-off and the
  -- seats consumed, so pay never drops below the cut-off promise (Decision 32).
  -- checked_in is still recorded so the statement can say "M checked in".
  select count(distinct member_id)::int into v_checked
    from check_ins where occurrence_id = p_occurrence_id;
  -- Decision 75 (l): the seats used, one per member, never a released hold
  -- or a provisional free seat (class_seats_used_run, the one definition).
  v_consumed := class_seats_used_run(p_occurrence_id);
  v_cut := coalesce(o.booked_at_cutoff, 0);
  v_heads := greatest(v_cut, v_consumed);
  v_basis := case when v_consumed > v_cut then 'consumed' else 'cutoff' end;

  c := compute_class_pay_run(p_occurrence_id, v_heads);
  if not (c ->> 'ok')::boolean then
    return jsonb_build_object('ok', true, 'recompute', c);
  end if;
  v_new := (c ->> 'amount_cents')::int;
  v_delta := v_new - v_rec.amount_cents;

  select * into p from pay_periods where id = v_rec.period_id;

  if p.status = 'open' then
    -- Raise OR lower in place, re-copy the instructor from the occurrence (an
    -- accepted cover is paid for the class they taught), and record what the
    -- line now rests on so the statement can say "M checked in · paid on H".
    update instructor_pay_records
       set amount_cents  = v_new,
           instructor_id = o.instructor_id,
           basis = (c -> 'basis')
                   || jsonb_build_object('finalise_of', p_occurrence_id,
                                         'checked_in', v_checked,
                                         'heads_consumed', v_consumed,
                                         'heads_basis', v_basis,
                                         'heads_paid', v_heads,
                                         'finalised_at', now())
     where id = v_rec.id;
    return jsonb_build_object('ok', true, 'trued_up', 'in_place',
      'checked_in', v_checked, 'heads_consumed', v_consumed, 'heads_basis', v_basis,
      'heads_paid', v_heads, 'delta_cents', v_delta, 'amount_cents', v_new);
  end if;

  -- The period is CLOSED — immutable, already paid. The difference goes in the
  -- next open period as an adjustment (signed; it may claw back), naming the
  -- class and the period it came from so the statement can label it "from the
  -- previous period". delta 0 needs no adjustment.
  if v_delta = 0 then
    return jsonb_build_object('ok', true, 'closed', true, 'checked_in', v_checked, 'heads_consumed', v_consumed,
      'heads_basis', v_basis, 'heads_paid', v_heads, 'delta_cents', 0);
  end if;
  p := next_open_pay_period(o.studio_id);
  insert into instructor_pay_records (
    studio_id, instructor_id, period_id, type, amount_cents, currency,
    rate_version_id, basis, note, created_by)
  values (o.studio_id, o.instructor_id, p.id, 'adjustment', v_delta, (c ->> 'currency'),
          (c ->> 'rate_version_id')::uuid,
          jsonb_build_object('finalise_of', p_occurrence_id, 'original_period', v_rec.period_id,
            'checked_in', v_checked, 'heads_consumed', v_consumed, 'heads_basis', v_basis,
            'heads_paid', v_heads, 'booked_at_cutoff', v_cut,
            'reason', 'attendance correction'),
          o.name || ': attendance correction (from the previous period)', auth.uid())
  returning id into v_id;
  return jsonb_build_object('ok', true, 'trued_up', 'adjustment',
    'adjustment_id', v_id, 'checked_in', v_checked, 'heads_consumed', v_consumed,
    'heads_basis', v_basis, 'heads_paid', v_heads, 'delta_cents', v_delta);
end $function$;

-- ---------------------------------------------------------------- staff_mark_no_show (re-issued)
CREATE OR REPLACE FUNCTION public.staff_mark_no_show(p_booking_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  b bookings%rowtype; o class_occurrences%rowtype;
  v_final boolean; v_coach boolean; v_desk boolean; v_mgr boolean;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_first text;
  v_from_attended boolean := false; v_mc member_credits%rowtype; v_credit text;
  v_hist uuid;
begin
  select * into b from bookings where id = p_booking_id for update;
  if not found then raise exception 'no such booking' using errcode = 'PT404'; end if;
  select * into o from class_occurrences where id = b.occurrence_id;

  v_desk  := coalesce(is_desk_up(b.studio_id), false);
  v_mgr   := coalesce(is_manager_up(b.studio_id), false);
  v_coach := o.instructor_id is not null and coalesce(is_this_instructor(o.instructor_id), false);
  v_final := o.attendance_finalised_at is not null;

  if not (v_desk or v_coach or is_service_context()) then
    raise exception 'only staff or the class''s instructor mark attendance' using errcode = 'PT403';
  end if;
  if b.status = 'no_show' then
    raise exception 'this booking is already a no-show' using errcode = 'PT409';
  end if;
  if b.status = 'attended' or exists (select 1 from check_ins where booking_id = b.id) then
    -- Decision 35 (c): a manager or owner corrects an attended booking to a
    -- no-show after the class, with a reason. Everyone else keeps 35 (b).
    if not (v_mgr or is_service_context()) then
      raise exception 'this member is already checked in' using errcode = 'PT409';
    end if;
    if o.ends_at > now() then
      raise exception 'the class has not finished yet' using errcode = 'PT409';
    end if;
    if v_reason is null then
      raise exception 'say why this member is being marked a no-show' using errcode = 'PT400';
    end if;
    v_from_attended := true;
  elsif b.status <> 'booked' then
    raise exception 'only a booked member can be marked a no-show' using errcode = 'PT409';
  end if;
  if o.starts_at > now() then
    raise exception 'the class has not started yet' using errcode = 'PT409';
  end if;
  if v_final then
    if not v_mgr and not is_service_context() then
      raise exception 'only owners and managers correct a finalised day' using errcode = 'PT403';
    end if;
    if v_reason is null then
      raise exception 'say why this member is being marked a no-show' using errcode = 'PT400';
    end if;
  end if;

  if v_from_attended then
    -- The visit goes with the correction; the seat stays a head under 75 (l),
    -- so pay is not touched.
    delete from check_ins where booking_id = b.id;
    update bookings set status = 'no_show', no_show_at = now(), no_show_by = auth.uid(), updated_at = now()
     where id = b.id;
    -- A reservation credit returned for this class is taken back only if unused.
    select * into v_mc from member_credits
     where booking_id = b.id and reason = 'reservation_credit' and voided_at is null;
    if v_mc.id is not null then
      if coalesce(v_mc.used_cents, 0) = 0 then
        update member_credits set voided_at = now(), void_reason = 'attendance_corrected'
         where id = v_mc.id;
        v_credit := 'voided';
      else
        v_credit := 'already_used';
      end if;
    end if;
  else
    perform mark_no_show_run(b.id, auth.uid());
  end if;
  -- Decision 35 (d): a finalised day's line follows the correction (the count
  -- only; pay is not touched). Manager or service, as staff_mark_attended.
  if v_final and (v_mgr or is_service_context()) then
    perform finalise_pay_true_up(o.id);
  end if;
  if v_final or v_from_attended then
    v_hist := attendance_correction_history_run(b.id, case when v_from_attended then 'attended' else 'booked' end,
                                                'no-show', v_reason);
  end if;

  if v_coach and not v_desk then
    select split_part(coalesce(display_name, ''), ' ', 1) into v_first from instructors where id = o.instructor_id;
  else
    select split_part(coalesce(full_name, ''), ' ', 1) into v_first from profiles where id = auth.uid();
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (b.studio_id, auth.uid(), 'booking.marked_no_show', 'bookings', b.id,
          jsonb_build_object('status', case when v_from_attended then 'attended' else 'booked' end,
                             'member_id', b.member_id, 'occurrence_id', o.id),
          jsonb_build_object('status', 'no_show', 'reason', v_reason, 'finalised', v_final,
                             'staff_first', nullif(v_first, ''),
                             'by', case when v_coach and not v_desk then 'instructor' else 'staff' end,
                             'credit', v_credit, 'closed_period_history', v_hist));
  return jsonb_build_object('ok', true, 'status', 'no_show', 'credit', v_credit,
                            'closed_period', v_hist is not null);
end $function$;

-- ---------------------------------------------------------------- grants
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as f from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname = 'checkin_refused_run' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.f);
    execute format('grant execute on function %s to service_role', r.f);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'expected 1 function to revoke, matched %', n; end if;
end $$;

-- ---------------------------------------------------------------- asserts
do $$
declare v_anon int;
begin
  if has_function_privilege('authenticated', 'public.checkin_refused_run(uuid,text,text,jsonb)'::regprocedure, 'execute') then
    raise exception 'checkin_refused_run is open to authenticated';
  end if;
  if not has_function_privilege('authenticated', 'public.record_check_in(uuid,text)'::regprocedure, 'execute')
     or not has_function_privilege('authenticated', 'public.self_check_in(uuid,double precision,double precision,double precision)'::regprocedure, 'execute')
     or not has_function_privilege('authenticated', 'public.staff_mark_no_show(uuid,text)'::regprocedure, 'execute') then
    raise exception 'a check-in function lost its authenticated grant';
  end if;
  select count(*) into v_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected exactly sixteen', v_anon; end if;
end $$;
