-- Decision 103 (q): the staff sheet books with the member's credit and asks nothing.
-- re-issues: staff_book_member(uuid, uuid, jsonb, text)

-- Only the credit test (and its comment) in the early fee check is new.
-- book_first_free and convert_booking_to_free_first already use the credit, once.
CREATE OR REPLACE FUNCTION public.staff_book_member(p_member_id uuid, p_occurrence_id uuid, p_source jsonb, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_occ    class_occurrences%rowtype;
  v_set    studio_settings%rowtype;
  v_member members%rowtype;
  v_mgr    boolean;
  v_kind   text;
  v_res    book_class_result;
  v_booking uuid;
  v_conv   jsonb;
  v_pay    jsonb;
  v_staff_first text;
  v_cap    int;
  v_unpaid int;
  v_label  text;
  v_late   boolean;
  v_method text;
  v_tz     text;
  v_fmt    text;
  v_fee    int;
  v_waive  boolean;
  v_deadline timestamptz;
  v_choice text;
  v_fnote  text;
  v_inside boolean;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  -- Decision 100 amendment (b): desk-up adds any member; the class's own
  -- instructor may add a member to THAT class only.
  if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
          or coalesce(is_this_instructor(v_occ.instructor_id), false)) then
    raise exception 'only the desk and up, or the class instructor, book for a member' using errcode = 'PT403';
  end if;
  select * into v_member from members where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  if not found then raise exception 'no such member' using errcode = 'PT404'; end if;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  v_mgr := coalesce(is_manager_up(v_occ.studio_id), false) or is_service_context();
  v_staff_first := coalesce(
    nullif(split_part((select full_name from profiles where id = auth.uid()), ' ', 1), ''),
    'the studio');
  v_kind := p_source ->> 'kind';
  v_label := p_source ->> 'kind';

  -- Decision 100 amendment (b): a late add books into a class that has
  -- started; after it ends the roster offers no add.
  select timezone into v_tz from studios where id = v_occ.studio_id;
  v_fmt  := v_set.time_format;
  v_late := now() >= v_occ.starts_at;
  if v_late and now() >= v_occ.ends_at then
    return jsonb_build_object('ok', false, 'reason', 'class_ended', 'member_first', v_member.first_name);
  end if;
  v_method := case when coalesce(is_this_instructor(v_occ.instructor_id), false)
                     and not coalesce(is_desk_up(v_occ.studio_id), false)
                   then 'instructor' else 'staff' end;
  if v_late then perform set_config('studiior.late_add', '1', true); end if;
  -- Decision 100 (c): staff never hit the booking cut-off. Before the class
  -- starts, inside booking_cutoff_minutes, the add goes through (the flag is
  -- read by book_class and book_first_free rule 2.1.3 only).
  v_inside := not v_late
              and v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0));
  if v_inside then perform set_config('studiior.staff_add', '1', true); end if;

  -- Decision 103 (k): the fee choice for a free first class, read from the
  -- sheet ('due' or 'waive', and a note). A late add keeps Decision 100 (b):
  -- staff default waive, the class's instructor is always due.
  v_choice := nullif(p_source ->> 'fee_choice', '');
  v_fnote  := nullif(btrim(coalesce(p_source ->> 'fee_note', '')), '');
  if v_late and v_choice is null then
    v_choice := case when coalesce((p_source ->> 'waive_fee')::boolean, true) then 'waive' else 'due' end;
  end if;
  if v_method = 'instructor' and v_choice is not null then v_choice := 'due'; end if;
  -- Refuse before any write (the override path books a drop-in first).
  if v_kind in ('free_first','free_first_override')
     and coalesce(v_set.free_first_reservation_fee_cents, 0) > 0
     and v_set.free_first_reservation_from is not null
     and (v_occ.starts_at at time zone v_tz)::date >= v_set.free_first_reservation_from
     and v_member.reservation_fee_waived_at is null
     and not reservation_fee_exempt_run(v_member.id)  -- Decision 145 (1)
     -- Decision 103 (q): credit that covers the fee is used; no choice is asked.
     and reservation_credit_available(v_occ.studio_id, v_member.id)
         < coalesce(v_set.free_first_reservation_fee_cents, 0)
     and coalesce(v_choice, '') not in ('due', 'waive', 'studio') then
    return jsonb_build_object('ok', false, 'reason', 'fee_choice_required', 'member_first', v_member.first_name);
  end if;

  if v_kind in ('free_first_override','complimentary') and not v_mgr then
    raise exception 'only owners and managers do this' using errcode = 'PT403';
  end if;

  if v_kind = 'plan' then
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null,
                        (p_source ->> 'membership_id')::uuid);
    v_label := 'a plan';

  elsif v_kind = 'free_first' then
    -- Decision 30(e): a manager may allow this one free class on a flex class.
    if coalesce((p_source ->> 'allow_free_on_flex')::boolean, false) then
      if not v_mgr then
        raise exception 'only owners and managers do this' using errcode = 'PT403';
      end if;
      perform set_config('studiior.free_on_flex', '1', true);
    end if;
    v_conv := book_first_free(p_occurrence_id, p_member_id, v_choice, v_fnote);
    if not (v_conv ->> 'ok')::boolean then
      return jsonb_build_object('ok', false, 'reason', v_conv ->> 'reason', 'member_first', v_member.first_name);
    end if;
    v_booking := (v_conv ->> 'booking_id')::uuid;
    if coalesce((p_source ->> 'allow_free_on_flex')::boolean, false) then
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (v_occ.studio_id, auth.uid(), 'booking.free_on_flex', 'bookings', v_booking,
              jsonb_build_object('occurrence_id', v_occ.id));
    end if;
    v_label := 'a free first class';

  elsif v_kind = 'free_first_override' then
    -- Book a drop-in, then convert it (overrides the eligibility refusal).
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null, null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    if v_res.payment_source is distinct from 'drop_in' then
      return jsonb_build_object('ok', false, 'reason', 'plan_not_covering', 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_conv := convert_booking_to_free_first(v_booking, v_choice, v_fnote);
    if not (v_conv ->> 'ok')::boolean then
      return jsonb_build_object('ok', false, 'reason', v_conv ->> 'reason', 'member_first', v_member.first_name);
    end if;
    v_label := 'a free first class (override)';

  elsif v_kind = 'drop_in_paid' then
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null, null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_pay := record_desk_dropin_paid(v_booking, coalesce(p_source ->> 'method','cash'),
               (p_source ->> 'amount_cents')::int, nullif(p_source ->> 'reference',''),
               nullif(p_source ->> 'credit_cents','')::int);
    if not coalesce((v_pay ->> 'ok')::boolean, true) then
      return jsonb_build_object('ok', false, 'reason', v_pay ->> 'reason', 'member_first', v_member.first_name);
    end if;
    v_label := 'a drop-in, paid at the studio';

  elsif v_kind = 'drop_in_later' then
    -- Enforce the unpaid cap here, because a desk booking bypasses book_class's.
    v_cap := v_set.max_unpaid_bookings;
    select count(*) into v_unpaid from bookings b
     where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
       and b.payment_source = 'drop_in' and b.status in ('booked','pending_payment')
       and not exists (select 1 from payments p where p.booking_id = b.id
                         and p.status in ('succeeded','partially_refunded'));
    if v_cap is not null and v_unpaid >= v_cap then
      return jsonb_build_object('ok', false, 'reason', 'pay_first', 'member_first', v_member.first_name);
    end if;
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null, null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_label := 'a drop-in, pay later';

  elsif v_kind = 'complimentary' then
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk',
                        coalesce(nullif(btrim(coalesce(p_note,'')), ''), 'staff_comp'), 'comp', null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_label := 'a complimentary seat';

  else
    raise exception 'unknown booking source' using errcode = 'PT400';
  end if;

  -- The plan / drop-in / comp paths return through v_res; carry its refusal.
  if v_kind in ('plan') and v_res.failure_reason is not null then
    return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
  end if;
  if v_kind = 'plan' then v_booking := v_res.booking_id; end if;

  -- Decision 100 amendment (b): a late add is marked attended at once. The
  -- reservation fee choice is applied inside book_first_free /
  -- convert_booking_to_free_first (Decision 103 (k)).
  if v_late and v_booking is not null then
    perform record_check_in(v_booking, v_method);
  end if;

  -- The attribution: one audit row (booking.late_add for a late add, else
  -- booking.booked_by_staff, read back by member_activity's Journey arm).
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (v_occ.studio_id, auth.uid(),
            case when v_late then 'booking.late_add' else 'booking.booked_by_staff' end,
            'members', p_member_id,
            jsonb_build_object('staff_first', v_staff_first, 'source', v_label,
                               'occurrence_id', p_occurrence_id, 'booking_id', v_booking,
                               'late', coalesce(v_late, false), 'method', v_method,
                               'inside_cutoff', coalesce(v_inside, false),
                               'note', nullif(btrim(coalesce(p_note,'')), '')));

  perform set_config('studiior.staff_add', '', true);
  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'source', v_label,
                            'late', coalesce(v_late, false), 'member_first', v_member.first_name);
end $function$;

-- Grants, exactly as before.
revoke execute on function staff_book_member(uuid, uuid, jsonb, text) from public, anon;
grant execute on function staff_book_member(uuid, uuid, jsonb, text) to authenticated, service_role;

do $$
begin
  if has_function_privilege('anon', 'staff_book_member(uuid, uuid, jsonb, text)', 'execute')
     or not has_function_privilege('authenticated', 'staff_book_member(uuid, uuid, jsonb, text)', 'execute') then
    raise exception 'staff_book_member grants moved';
  end if;
end $$;
