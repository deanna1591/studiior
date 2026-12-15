-- Decision 144: member_bootstrap says whether the waiver banner shows.
-- Decision 145: no reservation fee for staff and complimentary members, and a
-- class their complimentary plan covers is booked on the plan.
-- creates: reservation_fee_exempt_run(uuid), comp_plan_covers_run(uuid, uuid)
-- re-issues: free_first_eligibility(uuid, uuid, uuid),
-- re-issues: free_first_eligible_classes_run(uuid, uuid, integer),
-- re-issues: book_first_free(uuid, uuid, text, text),
-- re-issues: reserve_free_first(uuid),
-- re-issues: xendit_begin_reservation(uuid, uuid),
-- re-issues: member_reservation_dues(uuid),
-- re-issues: sweep_free_reservation_dues(timestamp with time zone),
-- re-issues: free_seat_reservation_state_run(uuid),
-- re-issues: free_seat_fee_settled_run(uuid),
-- re-issues: tg_free_seat_settled(),
-- re-issues: reservation_fee_terms(uuid, uuid),
-- re-issues: staff_book_member(uuid, uuid, jsonb, text),
-- re-issues: staff_booking_options(uuid, uuid),
-- re-issues: convert_booking_to_free_first(uuid, text, text),
-- re-issues: member_class_sheet(uuid),
-- re-issues: add_walk_in(uuid, text, text, text),
-- re-issues: member_bootstrap(text)

-- 145 (1): an active staff or coach record here, or an active complimentary
-- plan. A creator campaign's tryout or prize is not one (Decision 134 (g)).
create function reservation_fee_exempt_run(p_member_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from members m
      join studio_staff ss on ss.user_id = m.user_id and ss.studio_id = m.studio_id
                          and ss.status = 'active'
     where m.id = p_member_id)
  or exists (
    select 1 from members m
      join studios s on s.id = m.studio_id
      join memberships ms on ms.member_id = m.id and ms.studio_id = m.studio_id
      join membership_plans mp on mp.id = ms.plan_id
     where m.id = p_member_id and coalesce(ms.complimentary, false)
       and ms.status in ('active', 'trialing')
       and (ms.expires_on is null or ms.expires_on >= (now() at time zone s.timezone)::date)
       and mp.restrictions ->> 'creator_campaign_id' is null
       and not exists (select 1 from creator_campaigns c where c.tryout_plan_id = mp.id));
$$;

-- 145 (2): does an active complimentary plan cover this class, by the rules
-- book_class uses? With no class: does one cover every class, with no end date,
-- no credit count, no freeze and no class types.
create function comp_plan_covers_run(p_member_id uuid, p_occurrence_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from members m
      join studios s on s.id = m.studio_id
      join memberships ms on ms.member_id = m.id and ms.studio_id = m.studio_id
      join membership_plans mp on mp.id = ms.plan_id
      left join class_occurrences o on o.id = p_occurrence_id and o.studio_id = m.studio_id
     cross join lateral (select (now() at time zone s.timezone)::date as today,
                                (coalesce(o.starts_at, now()) at time zone s.timezone)::date as class_day) d
     cross join lateral (select coalesce(mp.type = 'recurring' and mp.credits_per_period is null
                                         and ms.credits_remaining is null, false) as unlimited,
                                (jsonb_typeof(mp.restrictions -> 'class_type_ids') is distinct from 'array'
                                 or jsonb_array_length(mp.restrictions -> 'class_type_ids') = 0) as any_type) r
     where m.id = p_member_id and coalesce(ms.complimentary, false)
       and ms.status in ('active', 'trialing')
       and not coalesce(mp.private_pack, false)
       and mp.restrictions ->> 'creator_campaign_id' is null
       and not exists (select 1 from creator_campaigns c where c.tryout_plan_id = mp.id)
       and case when p_occurrence_id is null then
             r.unlimited and r.any_type and ms.expires_on is null
             and (ms.freeze_end is null or ms.freeze_end < d.today)
           else
             o.id is not null and o.creator_campaign_id is null and not coalesce(o.is_private, false)
             and (r.unlimited or coalesce(ms.credits_remaining, 0) > 0)
             and (ms.expires_on is null or ms.expires_on >= greatest(d.today, d.class_day))
             and not (ms.freeze_start is not null and ms.freeze_end is not null
                      and (d.today between ms.freeze_start and ms.freeze_end
                           or d.class_day between ms.freeze_start and ms.freeze_end))
             and (r.any_type or (o.class_type_id is not null
                   and jsonb_exists(mp.restrictions -> 'class_type_ids', o.class_type_id::text)))
           end);
$$;

CREATE OR REPLACE FUNCTION public.free_first_eligibility(p_studio_id uuid, p_member_id uuid, p_exclude_booking uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member members%rowtype;
begin
  select * into v_member from members where id = p_member_id;
  if not found or v_member.studio_id <> p_studio_id then
    raise exception 'no such member here' using errcode = 'PT404';
  end if;
  -- Self, desk-up, or a background job (migration 056): the grant is not the guard.
  if not (coalesce(v_member.user_id = auth.uid(), false)
          or coalesce(is_desk_up(p_studio_id), false)
          or is_service_context()) then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  -- Decision 145 (2): a complimentary plan that covers every class is used
  -- instead, and the free first class is kept. The _run twin stays plan-blind.
  if coalesce((free_first_eligibility_run(p_studio_id, p_member_id, p_exclude_booking) ->> 'ok')::boolean, false)
     and comp_plan_covers_run(p_member_id, null) then
    return jsonb_build_object('ok', false, 'reason', 'covered_by_plan');
  end if;
  return free_first_eligibility_run(p_studio_id, p_member_id, p_exclude_booking);
end $function$;

CREATE OR REPLACE FUNCTION public.free_first_eligible_classes_run(p_studio_id uuid, p_member_id uuid, p_min_headcount integer DEFAULT 0)
 RETURNS TABLE(occurrence_id uuid, name text, starts_at timestamp with time zone, duration_min integer, room_name text, instructor_first text, instructor_avatar text, headcount integer, capacity integer, free_bookable boolean, occ_flex boolean, occ_paid_count integer, occ_min integer, occ_reached_minimum boolean, occ_committed boolean, occ_book_by text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare st studio_settings%rowtype; v_elig jsonb;
begin
  select * into st from studio_settings where studio_id = p_studio_id;
  v_elig := free_first_eligibility(p_studio_id, p_member_id);
  if not coalesce((v_elig ->> 'ok')::boolean, false) then return; end if;

  return query
  select o.id, o.name, o.starts_at,
         coalesce(ct.duration_minutes, 0),
         (select r.name from rooms r where r.id = o.room_id),
         -- Decision 139 (3): no coach yet in a month opened early.
         coalesce((select split_part(i.display_name, ' ', 1) from instructors i where i.id = o.instructor_id),
                  case when o.instructor_id is null and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)
                       then 'Coach to be announced' end),
         (select i.avatar_url from instructors i where i.id = o.instructor_id),
         coalesce(o.booked_count, 0), o.capacity,
         ( o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id) >= 1
           and (st.free_first_seats_per_class is null
                or (select count(*) from bookings b
                     where b.occurrence_id = o.id and b.status = 'booked'
                       and b.payment_source = 'comp'
                       and exists (select 1 from guest_passes gp
                                    where gp.guest_booking_id = b.id and gp.host_member_id is null))
                    < st.free_first_seats_per_class) ),
         coalesce((fsx.fs ->> 'flex')::boolean, false),
         (fsx.fs ->> 'paid_count')::int, (fsx.fs ->> 'min_bookings')::int,
         (fsx.fs ->> 'reached_minimum')::boolean, (fsx.fs ->> 'committed')::boolean,
         fsx.fs ->> 'book_by'
    from class_occurrences o
    cross join lateral (select occurrence_flex_state_run(o.id) as fs) fsx
    left join class_series ser on ser.id = o.series_id
    left join class_types  ct  on ct.id  = o.class_type_id
   where o.studio_id = p_studio_id
     and o.status = 'scheduled' and not o.hidden_from_members
     and o.starts_at > now()
     and o.starts_at <= now() + make_interval(days => coalesce(st.booking_window_days, 30))
     and o.starts_at >= now() + make_interval(mins => coalesce(st.booking_cutoff_minutes, 0))
     and occurrence_member_visible_run(o.id, p_member_id)
     and o.free_first_override is distinct from 'closed'
     and (o.free_first_override = 'open' or (
            (not coalesce(st.free_first_core_only, false)
             or coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end,
                         ser.guarantee_tier, case when ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier) = 'core')
            and (o.series_id is null or coalesce(ser.free_first_allowed, true))
          ))
     and not (not coalesce(st.free_first_peak_allowed, true) and occurrence_is_peak(o.id))
     and coalesce(o.booked_count, 0) >= p_min_headcount
     and not comp_plan_covers_run(p_member_id, o.id)  -- Decision 145 (2)
   order by coalesce(o.booked_count, 0) desc, o.starts_at;
end $function$;

CREATE OR REPLACE FUNCTION public.book_first_free(p_occurrence_id uuid, p_member_id uuid DEFAULT NULL::uuid, p_fee_choice text DEFAULT NULL::text, p_fee_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_join   boolean := false;  -- Decision 133
  v_occ    class_occurrences%rowtype;
  v_member members%rowtype;
  v_set    studio_settings%rowtype;
  v_ser    class_series%rowtype;
  v_cfg_tier guarantee_tier;
  v_tz     text;
  v_elig   jsonb;
  v_free   int;
  v_head   int;
  v_cut    timestamptz;
  v_prov   boolean;
  v_booking uuid;
  v_pass    uuid;
  v_fee_req boolean := false;
  v_covers  boolean := false;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  -- Decision 100: staff may book a member's free first class (desk-up). Self when
  -- p_member_id is null, which is how the member's own call resolves.
  if p_member_id is not null then
    if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
            or coalesce(current_setting('studiior.late_add', true) = '1', false)
            -- Decision 90 (a): book_friend books the friend's free first class.
            or coalesce(current_setting('studiior.friend_booking', true) = '1', false)) then
      return jsonb_build_object('ok', false, 'reason', 'not_authorised');
    end if;
    select * into v_member from members
     where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  else
    select * into v_member from members
     where studio_id = v_occ.studio_id and user_id = auth.uid();
  end if;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 100 amendment (b): a late add by the class's own instructor is not
  -- desk-up, so use the unguarded eligibility twin under the flag (the picker
  -- already offered free first after its own check).
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.friend_booking', true) = '1', false) then
    v_elig := free_first_eligibility_run(v_occ.studio_id, v_member.id, null);
  else
    v_elig := free_first_eligibility(v_occ.studio_id, v_member.id);
  end if;
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;
  -- Decision 145 (2): their complimentary plan covers it, so it is not a free class.
  if comp_plan_covers_run(v_member.id, p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'covered_by_plan');
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_ended'); end if;
  elsif v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published');
  end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet');
  end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden');
  end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window');
  end if;
  -- Decision 100 (c): a staff add is not bound by the booking cut-off.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    return jsonb_build_object('ok', false, 'reason', 'past_booking_cutoff');
  end if;

  -- Decision 30 amendment (b): a per-class override. 'closed' = never, whatever
  -- the rules say; 'open' skips core_only and the series switch below (seat cap
  -- and peak still apply).
  if v_occ.free_first_override = 'closed' then
    return jsonb_build_object('ok', false, 'reason', 'free_first_closed_here');
  end if;

  if not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'peak_not_allowed');
  end if;

  if v_occ.series_id is not null then
    select * into v_ser from class_series where id = v_occ.series_id;
  end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier,
                         case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier,
                         case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  if coalesce(v_set.free_first_core_only, false) and v_cfg_tier <> 'core'
     and v_occ.free_first_override is distinct from 'open'
     and coalesce(current_setting('studiior.free_on_flex', true), '') is distinct from '1' then
    return jsonb_build_object('ok', false, 'reason', 'flex_not_allowed');
  end if;
  if v_occ.series_id is not null
     and not coalesce(v_ser.free_first_allowed, true)
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'not_trial_class');
  end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked'
             and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp
                          where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full');
  end if;

  -- Decision 133: a coach's own free first class joins, never leads.
  if p_member_id is null and coalesce(booking_is_join_run(v_member.id, v_occ.studio_id, 'comp'::payment_source, null), false) then
    if coalesce(join_coach_teaches_run(v_member.id, p_occurrence_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'coach_own_class'); end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return jsonb_build_object('ok', false, 'reason', 'coach_join_first'); end if;
    v_join := true;
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  v_head := occurrence_seats_taken(p_occurrence_id) + 1;
  select cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id);
  v_prov := v_set.free_first_confirm_at is not null
            and v_cut is not null
            and v_head < v_set.free_first_confirm_at;

  -- Decision 103 (k): a studio call (p_member_id set) must choose due or waive
  -- while the studio's fee is above zero, the class is on or after the
  -- applies-from date and the member is not waived. A member's own call is
  -- unchanged (the app's reserve path takes the fee).
  if p_member_id is not null then
    -- A late add (Decision 100 b) asks whenever a fee is set, whatever the
    -- applies-from date, as it always has.
    v_fee_req := coalesce(v_set.free_first_reservation_fee_cents, 0) > 0
                 and v_member.reservation_fee_waived_at is null
                 and not reservation_fee_exempt_run(v_member.id)  -- Decision 145 (1)
                 and (coalesce(current_setting('studiior.late_add', true) = '1', false)
                      or (v_set.free_first_reservation_from is not null
                          and (v_occ.starts_at at time zone v_tz)::date >= v_set.free_first_reservation_from));
    -- Decision 103 (l): credit that covers the fee is used; no choice is asked.
    v_covers := v_fee_req and reservation_credit_available(v_occ.studio_id, v_member.id)
                              >= coalesce(v_set.free_first_reservation_fee_cents, 0);
    if v_fee_req and not v_covers and coalesce(p_fee_choice, '') not in ('due', 'waive', 'studio') then
      return jsonb_build_object('ok', false, 'reason', 'fee_choice_required');
    end if;
  end if;

  -- Mark this seat a free first class for the AFTER-INSERT notification trigger,
  -- which fires before the guest_passes row below is written.
  perform set_config('studiior.free_first', '1', true);

  insert into bookings (studio_id, occurrence_id, member_id, status, source,
                        payment_source, provisional, confirmed_at, is_join)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'booked', 'member', 'comp',
          v_prov, case when v_prov then null else now() end, v_join)
  returning id into v_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  -- The shared once-ever ledger row. Decision 78: a no-show member's rebook
  -- REUSES this row (upsert on the once-ever index) rather than inserting a
  -- second — the index and its hard guarantee are untouched; the member's comp
  -- no_show bookings are what count the attempts.
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                            occurrence_id, guest_booking_id, status, waiver_signed_at)
  values (v_occ.studio_id, null, v_member.id, lower(btrim(v_member.email)),
          p_occurrence_id, v_booking,
          case when v_member.waiver_signed_at is not null then 'confirmed' else 'invited' end,
          v_member.waiver_signed_at)
  on conflict (studio_id, normalize_email_key(guest_email)) do update
    set host_member_id   = excluded.host_member_id,
        guest_member_id  = excluded.guest_member_id,
        occurrence_id    = excluded.occurrence_id,
        guest_booking_id = excluded.guest_booking_id,
        status           = excluded.status,
        waiver_signed_at = excluded.waiver_signed_at
  returning id into v_pass;

  perform confirm_provisional_seats_run(p_occurrence_id);

  if v_fee_req then
    perform apply_free_fee_choice(v_booking, case when v_covers then 'credit' else p_fee_choice end, p_fee_note);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', v_booking,
    'guest_pass_id', v_pass, 'provisional', v_prov, 'credit_covered', v_covers);
end $function$;

CREATE OR REPLACE FUNCTION public.reserve_free_first(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_join boolean := false;  -- Decision 133
  v_occ class_occurrences%rowtype; v_member members%rowtype; v_set studio_settings%rowtype;
  v_ser class_series%rowtype; v_cfg_tier guarantee_tier; v_elig jsonb; v_free int; v_booking uuid;
  v_credit int;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select * into v_member from members where studio_id = v_occ.studio_id and user_id = auth.uid();
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 103a: a waived member never needs the fee path; the app routes them
  -- to the ordinary free book, and this is the belt if reached directly.
  if v_member.reservation_fee_waived_at is not null
     or reservation_fee_exempt_run(v_member.id) then  -- Decision 145 (1)
    return jsonb_build_object('ok', false, 'reason', 'fee_waived');
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  if coalesce(v_set.free_first_reservation_fee_cents, 0) <= 0 then
    return jsonb_build_object('ok', false, 'reason', 'no_reservation_fee');
  end if;

  v_elig := free_first_eligibility(v_occ.studio_id, v_member.id);
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published'); end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet'); end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden'); end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window'); end if;
  if v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    return jsonb_build_object('ok', false, 'reason', 'past_booking_cutoff'); end if;
  if v_occ.free_first_override = 'closed' then
    return jsonb_build_object('ok', false, 'reason', 'free_first_closed_here'); end if;
  if not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'peak_not_allowed'); end if;

  if v_occ.series_id is not null then select * into v_ser from class_series where id = v_occ.series_id; end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier,
                         case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier,
                         case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  if coalesce(v_set.free_first_core_only, false) and v_cfg_tier <> 'core'
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'flex_not_allowed'); end if;
  if v_occ.series_id is not null and not coalesce(v_ser.free_first_allowed, true)
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'not_trial_class'); end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked'
             and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp
                          where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full'); end if;

  -- Decision 133: a coach's own free first class joins, never leads.
  if coalesce(booking_is_join_run(v_member.id, v_occ.studio_id, 'comp'::payment_source, null), false) then
    if coalesce(join_coach_teaches_run(v_member.id, p_occurrence_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'coach_own_class'); end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return jsonb_build_object('ok', false, 'reason', 'coach_join_first'); end if;
    v_join := true;
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id) - occurrence_seats_held(p_occurrence_id);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  -- Hold the seat: a comp booking in pending_payment, no guest_passes yet. The
  -- AFTER-INSERT notification trigger sends nothing (status <> 'booked'), and the
  -- existing sweep_unpaid_dropins (status='pending_payment' and hold_until is null)
  -- frees it if the member abandons Xendit.
  -- Decision 103(e): reservation credit of at least the fee covers it directly,
  -- with no Xendit page. Book the free class now and consume the credit; the audit
  -- row drives the "Credit used for a reservation" Journey line and the app's
  -- confirmation. This is how a kept credit (on-time cancel, lost seat, refund) is
  -- spent on the next free class.
  v_credit := reservation_credit_available(v_occ.studio_id, v_member.id);
  if v_credit >= v_set.free_first_reservation_fee_cents then
    insert into bookings (studio_id, occurrence_id, member_id, status, source,
                          payment_source, provisional, confirmed_at, booked_at,
                          reservation_credit_covered, is_join)
    values (v_occ.studio_id, p_occurrence_id, v_member.id, 'pending_payment', 'member', 'comp',
            false, null, now(), true, v_join)
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (v_occ.studio_id, auth.uid(), 'reservation.credit_used', 'bookings', v_booking,
            jsonb_build_object('fee_cents', v_set.free_first_reservation_fee_cents));
    perform consume_reservation_credit(v_occ.studio_id, v_member.id,
                                       v_set.free_first_reservation_fee_cents);
    perform book_first_free_run(v_booking);
    return jsonb_build_object('ok', true, 'booking_id', v_booking, 'credit_covered', true,
      'fee_cents', v_set.free_first_reservation_fee_cents);
  end if;

  insert into bookings (studio_id, occurrence_id, member_id, status, source,
                        payment_source, provisional, confirmed_at, booked_at, is_join)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'pending_payment', 'member', 'comp',
          false, null, now(), v_join)
  returning id into v_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  return jsonb_build_object('ok', true, 'booking_id', v_booking,
    'fee_cents', v_set.free_first_reservation_fee_cents);
end $function$;

CREATE OR REPLACE FUNCTION public.xendit_begin_reservation(p_studio_id uuid, p_booking_id uuid)
 RETURNS TABLE(purchase_id uuid, amount_cents integer, currency character)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; b bookings%rowtype; v_fee int; v_ccy char(3); v_id uuid;
begin
  select id into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  if not exists (select 1 from studio_payment_providers where studio_id = p_studio_id and provider = 'xendit') then
    raise exception 'this studio is not set up to take online payments' using errcode = 'PT409';
  end if;

  select * into b from bookings where id = p_booking_id;
  if b.id is null or b.member_id <> v_member or b.studio_id <> p_studio_id
     or b.payment_source <> 'comp' then
    raise exception 'that is not a held reservation' using errcode = 'PT409';
  end if;

  -- Decision 103(a) note, 19 Nov 2026: a waived member (or a grandfathered
  -- booking) never starts a reservation payment.
  if exists (select 1 from members m where m.id = v_member and m.reservation_fee_waived_at is not null)
     or coalesce(b.reservation_fee_waived, false)
     or reservation_fee_exempt_run(v_member) then  -- Decision 145 (1)
    raise exception 'fee_waived' using errcode = 'PT409',
      detail = 'the reservation fee is waived for this member';
  end if;

  -- A seat that is already booked is paid for only when it has an open
  -- reservation due (member_reservation_dues' predicate).
  if b.status = 'booked' and not exists (
       select 1
         from class_occurrences o
         join studio_settings st on st.studio_id = b.studio_id
         join studios s          on s.id = b.studio_id
        where o.id = b.occurrence_id
          and not coalesce(b.reservation_credit_covered, false)
          and coalesce(st.free_first_reservation_fee_cents, 0) > 0
          and st.free_first_reservation_from is not null
          and (o.starts_at at time zone s.timezone)::date >= st.free_first_reservation_from
          and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()) then
    raise exception 'not_due' using errcode = 'PT409',
      detail = 'this booking is already booked and has no reservation due';
  end if;

  -- Already reserved (the fee is paid): nothing to begin.
  if exists (select 1 from payments p
              where p.booking_id = b.id and p.kind = 'reservation_fee'
                and p.status in ('succeeded', 'partially_refunded')) then
    raise exception 'this booking is already reserved' using errcode = 'PT409';
  end if;

  -- Accept either a NEW hold (pending_payment, from reserve_free_first) or an
  -- EXISTING free first class (a booked comp booking carrying the once-ever
  -- host-null guest pass). Both are the member's own free seat; neither needs an
  -- eligibility check, which is for a brand-new first-timer.
  if not (
    b.status = 'pending_payment'
    or (b.status = 'booked'
        and exists (select 1 from guest_passes gp
                     where gp.guest_booking_id = b.id and gp.host_member_id is null))
  ) then
    raise exception 'that is not a held reservation' using errcode = 'PT409';
  end if;

  select ss.free_first_reservation_fee_cents into v_fee from studio_settings ss where ss.studio_id = p_studio_id;
  if coalesce(v_fee, 0) <= 0 then
    raise exception 'this studio has no reservation fee' using errcode = 'PT409';
  end if;
  select st.currency into v_ccy from studios st where st.id = p_studio_id;

  insert into xendit_purchases (studio_id, member_id, booking_id, amount_cents, currency)
  values (p_studio_id, v_member, p_booking_id, v_fee, v_ccy)
  returning id into v_id;

  -- Decision 103(e): the hold lasts as long as the invoice (30 minutes); the app
  -- sets the Xendit session to expire at the same moment.
  update bookings set hold_until = now() + interval '30 minutes', hold_reason = 'reservation'
   where id = p_booking_id;

  return query select v_id, v_fee, v_ccy;
end $function$;

CREATE OR REPLACE FUNCTION public.member_reservation_dues(p_studio_id uuid)
 RETURNS TABLE(occurrence_id uuid, booking_id uuid, class_name text, starts_at timestamp with time zone, fee_cents integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select o.id, b.id, o.name, o.starts_at, st.free_first_reservation_fee_cents
    from bookings b
    join members m             on m.id = b.member_id
    join class_occurrences o   on o.id = b.occurrence_id
    join studio_settings st    on st.studio_id = b.studio_id
    join studios s             on s.id = b.studio_id
   where m.user_id = auth.uid() and b.studio_id = p_studio_id
     and m.reservation_fee_waived_at is null
     and not reservation_fee_exempt_run(m.id)  -- Decision 145 (1)
     and not b.reservation_fee_waived
     and not coalesce(b.reservation_pay_at_studio, false)  -- Decision 103 (n)
     and b.status = 'booked' and b.payment_source = 'comp'
     and not coalesce(b.reservation_credit_covered, false)  -- Decision 103(h): covered bookings are paid
     and coalesce(st.free_first_reservation_fee_cents, 0) > 0
     and st.free_first_reservation_from is not null
     and (o.starts_at at time zone s.timezone)::date >= st.free_first_reservation_from
     and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()
     and exists (select 1 from guest_passes gp
                  where gp.guest_booking_id = b.id and gp.host_member_id is null)
     and not exists (select 1 from payments p
                      where p.booking_id = b.id and p.kind = 'reservation_fee'
                        and p.status in ('succeeded','partially_refunded'))
   order by o.starts_at;
$function$;

CREATE OR REPLACE FUNCTION public.sweep_free_reservation_dues(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; v_asked int := 0; v_released int := 0; v_kept int := 0; v_nudged int := 0; v_last int := 0;
        v_tz text; v_s studios%rowtype; v_payload jsonb;
        v_deadline timestamptz; v_day text; v_fmt text; v_res cancel_result;
begin
  if not is_service_context() then
    raise exception 'the reservation-dues sweep runs as the backend, not as a user'
      using errcode = 'PT403';
  end if;

  for r in
    select b.id as booking_id, b.studio_id, b.member_id, o.id as occ_id, o.name as cname,
           o.starts_at, st.cancellation_cutoff_minutes, st.free_first_reservation_fee_cents,
           st.free_first_reservation_from
      from bookings b
      join class_occurrences o   on o.id = b.occurrence_id
      join studio_settings st    on st.studio_id = b.studio_id
      join members mb            on mb.id = b.member_id
     where b.status = 'booked' and b.payment_source = 'comp'
       and not coalesce(b.reservation_credit_covered, false)  -- Decision 103(h): covered bookings are paid
       and mb.reservation_fee_waived_at is null
       and not reservation_fee_exempt_run(mb.id)  -- Decision 145 (1)
       and not b.reservation_fee_waived
       and not coalesce(b.reservation_pay_at_studio, false)  -- Decision 103 (n)
       and st.free_first_reservation_from is not null
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and exists (select 1 from guest_passes gp
                    where gp.guest_booking_id = b.id and gp.host_member_id is null)
       and not exists (select 1 from payments p
                        where p.booking_id = b.id and p.kind = 'reservation_fee'
                          and p.status in ('succeeded','partially_refunded'))
  loop
    select timezone into v_tz from studios where id = r.studio_id;
    v_fmt := coalesce((select time_format from studio_settings where studio_id = r.studio_id), '24h');
    -- Only classes on/after the applies-from date (studio-local).
    if (r.starts_at at time zone v_tz)::date < r.free_first_reservation_from then
      continue;
    end if;
    v_deadline := r.starts_at - make_interval(mins => coalesce(r.cancellation_cutoff_minutes, 0));
    v_day := to_char(r.starts_at at time zone v_tz, 'FMDay FMDD FMMonth');

    v_payload := jsonb_build_object(
              'class_name', r.cname, 'day', v_day,
              'time', fmt_clock(r.starts_at, v_tz, v_fmt),
              'fee', fmt_money(r.free_first_reservation_fee_cents,
                               (select currency from studios where id = r.studio_id)),
              'from_date', to_char(r.free_first_reservation_from, 'FMDD Mon'),
              'deadline', fmt_clock(v_deadline, v_tz, v_fmt) || ' on '
                          || to_char(v_deadline at time zone v_tz, 'FMDay FMDD FMMonth'),
              'pay_url', member_portal_url(r.studio_id, '/class/' || r.occ_id),
              'cancel_url', member_portal_url(r.studio_id, '/class/' || r.occ_id),
              'occurrence_id', r.occ_id);

    if p_now < v_deadline then
      -- Ask once. The cut-off (deadline) has not passed.
      if queue_notification(r.studio_id, r.member_id, 'free_reservation_due', v_payload,
            'free_reservation_due:' || r.booking_id) is not null then
        v_asked := v_asked + 1;
      end if;
      -- Decision 103 (j): the nudge 24 hours before the class and the last call
      -- 3 hours before the deadline, once each per booking.
      if p_now >= r.starts_at - interval '24 hours' then
        if queue_notification(r.studio_id, r.member_id, 'free_reservation_nudge', v_payload,
              'free_reservation_nudge:' || r.booking_id) is not null then
          v_nudged := v_nudged + 1;
        end if;
      end if;
      if p_now >= v_deadline - interval '3 hours' then
        if queue_notification(r.studio_id, r.member_id, 'free_reservation_last_call', v_payload,
              'free_reservation_last_call:' || r.booking_id) is not null then
          v_last := v_last + 1;
        end if;
      end if;
    else
      -- Decision 103 (j): release ONLY when a due email for this booking (the
      -- original or a resend) was actually SENT, and sent before the deadline.
      -- A due that failed or never went out keeps the seat; the daily check
      -- lists it.
      if free_due_sent(r.booking_id, v_deadline) then
        -- On-time path: set free_cancel_until so cancel_booking does not mark it
        -- a late cancel. The free class stays available (a cancelled comp seat
        -- remains free-first eligible, Decision 30d).
        update bookings set free_cancel_until = p_now + interval '1 hour' where id = r.booking_id;
        v_res := cancel_booking(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, 'free_reservation_released',
          jsonb_build_object('class_name', r.cname, 'day', v_day,
                             'book_url', member_portal_url(r.studio_id, '/book')),
          'free_reservation_released:' || r.booking_id);
        v_released := v_released + 1;
      elsif exists (select 1 from notifications n
                     where n.dedupe_key = 'free_reservation_due:' || r.booking_id
                        or n.dedupe_key like 'free_reservation_due:' || r.booking_id || ':%') then
        v_kept := v_kept + 1;
      end if;
    end if;
  end loop;

  return jsonb_build_object('asked', v_asked, 'released', v_released, 'kept_unsent', v_kept,
                            'nudged', v_nudged, 'last_call', v_last);
end $function$;

CREATE OR REPLACE FUNCTION public.free_seat_reservation_state_run(p_booking_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b bookings%rowtype; o class_occurrences%rowtype; st studio_settings%rowtype;
        s studios%rowtype; m members%rowtype; v_dead timestamptz; v_amt int; v_state text;
begin
  select * into b from bookings where id = p_booking_id;
  if not found or b.payment_source is distinct from 'comp' then
    return jsonb_build_object('state', null);
  end if;
  if not exists (select 1 from guest_passes gp
                  where gp.guest_booking_id = b.id and gp.host_member_id is null) then
    return jsonb_build_object('state', null);
  end if;
  select * into o from class_occurrences where id = b.occurrence_id;
  select * into st from studio_settings where studio_id = b.studio_id;
  select * into s from studios where id = b.studio_id;
  select * into m from members where id = b.member_id;
  if coalesce(st.free_first_reservation_fee_cents, 0) <= 0
     or st.free_first_reservation_from is null
     or (o.starts_at at time zone s.timezone)::date < st.free_first_reservation_from then
    return jsonb_build_object('state', null);
  end if;
  v_dead := o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0));
  select p.amount_cents into v_amt from payments p
   where p.booking_id = b.id and p.kind = 'reservation_fee'
     and p.status in ('succeeded','partially_refunded')
   order by p.created_at desc limit 1;
  v_state := case
    when v_amt is not null then 'paid'
    when coalesce(b.reservation_credit_covered, false) then 'covered'
    when coalesce(b.reservation_pay_at_studio, false) then 'at_studio'  -- Decision 103 (n)
    when m.reservation_fee_waived_at is not null or coalesce(b.reservation_fee_waived, false)
         or reservation_fee_exempt_run(m.id) then 'waived'  -- Decision 145 (1)
    when free_due_sent(b.id) then 'due'
    else 'not_asked' end;
  return jsonb_build_object(
    'state', v_state,
    'booking_id', b.id,
    'fee_cents', coalesce(v_amt, st.free_first_reservation_fee_cents),
    'currency', s.currency,
    'deadline_at', v_dead,
    'deadline_label', fmt_clock(v_dead, s.timezone, coalesce(st.time_format, '24h'))
                      || ' ' || to_char(v_dead at time zone s.timezone, 'FMDy FMDD FMMon'));
end $function$;

CREATE OR REPLACE FUNCTION public.free_seat_fee_settled_run(p_booking_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((
    select b.payment_source = 'comp' and (
             coalesce(b.reservation_credit_covered, false)
          or coalesce(b.reservation_fee_waived, false)
          or coalesce(b.reservation_pay_at_studio, false)
          or m.reservation_fee_waived_at is not null
          or reservation_fee_exempt_run(m.id)  -- Decision 145 (1)
          or exists (select 1 from payments p where p.booking_id = b.id and p.kind = 'reservation_fee'
                      and p.status in ('succeeded','partially_refunded')))
      from bookings b join members m on m.id = b.member_id
     where b.id = p_booking_id), false);
$function$;

CREATE OR REPLACE FUNCTION public.tg_free_seat_settled()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if coalesce(new.provisional, false) and new.payment_source = 'comp' and new.status = 'booked'
     and (coalesce(new.reservation_credit_covered, false)
          or coalesce(new.reservation_fee_waived, false)
          or coalesce(new.reservation_pay_at_studio, false)
          or exists (select 1 from members m where m.id = new.member_id and m.reservation_fee_waived_at is not null)
          or reservation_fee_exempt_run(new.member_id)  -- Decision 145 (1)
          or (tg_op = 'UPDATE' and exists (select 1 from payments p where p.booking_id = new.id
                and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded')))) then
    new.provisional := false;
    new.confirmed_at := coalesce(new.confirmed_at, now());
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.reservation_fee_terms(p_occurrence_id uuid, p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; st studio_settings%rowtype; s studios%rowtype;
        m members%rowtype; v_dead timestamptz; v_req boolean; v_late boolean; v_fmt text;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not (coalesce(is_desk_up(o.studio_id), false) or is_service_context()
          or coalesce(is_this_instructor(o.instructor_id), false)) then
    raise exception 'that is not your class' using errcode = 'PT403';
  end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  select * into s from studios where id = o.studio_id;
  select * into m from members where id = p_member_id and studio_id = o.studio_id;
  v_fmt := coalesce(st.time_format, '24h');
  v_late := now() >= o.starts_at;
  v_req := coalesce(st.free_first_reservation_fee_cents, 0) > 0
           and st.free_first_reservation_from is not null
           and (o.starts_at at time zone s.timezone)::date >= st.free_first_reservation_from
           and m.reservation_fee_waived_at is null
           and not reservation_fee_exempt_run(m.id);  -- Decision 145 (1)
  v_dead := o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0));
  return jsonb_build_object(
    'required', coalesce(v_req, false),
    'fee_cents', coalesce(st.free_first_reservation_fee_cents, 0),
    'fee_text', fmt_money(coalesce(st.free_first_reservation_fee_cents, 0), s.currency),
    'member_waived', m.reservation_fee_waived_at is not null or reservation_fee_exempt_run(m.id),
    -- Decision 103 (l): unused reservation credit covers the fee.
    'credit_covers', coalesce(v_req, false) and m.id is not null
                     and reservation_credit_available(o.studio_id, m.id) >= coalesce(st.free_first_reservation_fee_cents, 0),
    'deadline_label', case
       when v_late then 'the end of today'
       when v_dead <= now() then 'class time'
       else fmt_clock(v_dead, s.timezone, v_fmt) || ' ' || to_char(v_dead at time zone s.timezone, 'FMDy FMDD FMMon') end);
end $function$;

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

CREATE OR REPLACE FUNCTION public.staff_booking_options(p_member_id uuid, p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_occ    class_occurrences%rowtype;
  v_set    studio_settings%rowtype;
  v_member members%rowtype;
  v_tz     text;
  v_today  date;
  v_mgr    boolean;
  v_opts   jsonb := '[]'::jsonb;
  v_preselect int := 0;
  v_idx    int := 0;
  v_first_plan int := null;
  v_cand   record;
  v_covers boolean;
  v_label  text;
  v_total  int;
  v_dropin int;
  v_unpaid int;
  v_cap    int;
  v_blocked boolean;
  v_elig   jsonb;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  -- Decision 100 amendment (b): desk-up, or the class's own instructor.
  if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
          or coalesce(is_this_instructor(v_occ.instructor_id), false)) then
    raise exception 'only the desk and up, or the class instructor, book for a member' using errcode = 'PT403';
  end if;
  select * into v_member from members where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  if not found then raise exception 'no such member' using errcode = 'PT404'; end if;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;
  v_today := (now() at time zone v_tz)::date;
  v_mgr := coalesce(is_manager_up(v_occ.studio_id), false) or is_service_context();

  -- Covering plans and passes, in book_class's own priority order.
  for v_cand in
    select ms.id, ms.credits_remaining, ms.expires_on, mp.name, mp.restrictions,
           mp.type, mp.credits, mp.credits_per_period,
           case
             when mp.type = 'recurring' and mp.credits_per_period is null
                  and ms.credits_remaining is null then 1
             when mp.type = 'recurring' and coalesce(ms.credits_remaining,0) > 0 then 2
             when mp.type in ('class_pack','drop_in','trial') and coalesce(ms.credits_remaining,0) > 0 then 3
             else 99 end as priority
      from memberships ms join membership_plans mp on mp.id = ms.plan_id
     where ms.member_id = p_member_id and ms.studio_id = v_occ.studio_id
       and (ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                -- Decision 131: after the third failed automatic charge, no grace.
                and ms.renewal_blocked_at is null
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_set.payment_grace_days)))
       and not (ms.freeze_start is not null and ms.freeze_end is not null
                and v_today between ms.freeze_start and ms.freeze_end)
       and (ms.expires_on is null or ms.expires_on >= v_today)
     order by priority, ms.expires_on asc nulls last, ms.created_at asc
  loop
    continue when v_cand.priority = 99;
    v_covers := (v_cand.restrictions -> 'class_type_ids') is null
             or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
             or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
             or (v_occ.class_type_id is not null
                 and jsonb_exists(v_cand.restrictions -> 'class_type_ids', v_occ.class_type_id::text));
    continue when not v_covers;
    if v_cand.priority = 1 then
      v_label := v_cand.name;
    else
      v_total := coalesce(v_cand.credits, v_cand.credits_per_period);
      v_label := v_cand.name || ', ' || coalesce(v_cand.credits_remaining,0)::text
                 || coalesce(' of ' || v_total::text, '') || ' credits'
                 || coalesce(', valid to ' || to_char(v_cand.expires_on, 'FMDD FMMon'), '');
    end if;
    v_opts := v_opts || jsonb_build_object('kind','plan','membership_id',v_cand.id,'label',v_label);
    if v_first_plan is null then v_first_plan := v_idx; end if;
    v_idx := v_idx + 1;
  end loop;

  -- Free first class, or the manager-up override when not eligible.
  -- the unguarded twin: this definer is desk-up itself (checked above).
  v_elig := free_first_eligibility_run(v_occ.studio_id, p_member_id);
  if (v_elig ->> 'ok')::boolean
     and not comp_plan_covers_run(p_member_id, p_occurrence_id) then  -- Decision 145 (2)
    v_opts := v_opts || jsonb_build_object('kind','free_first','label','Free first class');
    v_idx := v_idx + 1;
  elsif v_mgr then
    v_opts := v_opts || jsonb_build_object('kind','free_first_override','label','Free first class (override)');
    v_idx := v_idx + 1;
  end if;

  -- Drop-in, paid at the studio. The price is the cheapest active public drop-in plan.
  select min(price_cents) into v_dropin from membership_plans
   where studio_id = v_occ.studio_id and type = 'drop_in'
     and status = 'active' and visibility = 'public';
  v_opts := v_opts || jsonb_build_object('kind','drop_in_paid',
             'label','Drop-in, paid at the studio','price_cents',v_dropin);
  v_idx := v_idx + 1;

  -- Drop-in, pay later — only when the unpaid cap allows and desk pay is not blocked.
  v_cap := v_set.max_unpaid_bookings;
  v_blocked := exists (select 1 from members dm where dm.id = p_member_id and dm.desk_pay_blocked_at is not null)
               and coalesce(v_set.desk_pay_mode,'earned') = 'earned';
  select count(*) into v_unpaid from bookings b
   where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
     and b.payment_source = 'drop_in' and b.status in ('booked','pending_payment')
     and not exists (select 1 from payments p where p.booking_id = b.id
                       and p.status in ('succeeded','partially_refunded'));
  if not v_blocked and (v_cap is null or v_unpaid < v_cap) then
    v_opts := v_opts || jsonb_build_object('kind','drop_in_later','label','Drop-in, pay later');
    v_idx := v_idx + 1;
  end if;

  -- Complimentary — manager-up.
  if v_mgr then
    v_opts := v_opts || jsonb_build_object('kind','complimentary','label','Complimentary');
    v_idx := v_idx + 1;
  end if;

  v_preselect := coalesce(v_first_plan, 0);

  return jsonb_build_object(
    'member_first', v_member.first_name,
    'class_name', coalesce((select name from class_types where id = v_occ.class_type_id), v_occ.name, 'a class'),
    'starts_at', v_occ.starts_at,
    'ends_at', v_occ.ends_at,
    'late_add', now() >= v_occ.starts_at,
    'ended', now() >= v_occ.ends_at,
    'method', case when coalesce(is_this_instructor(v_occ.instructor_id), false)
                     and not coalesce(is_desk_up(v_occ.studio_id), false)
                   then 'instructor' else 'staff' end,
    'reservation_fee_cents', coalesce(v_set.free_first_reservation_fee_cents, 0),
    'member_fee_waived', v_member.reservation_fee_waived_at is not null or reservation_fee_exempt_run(v_member.id),
    'options', v_opts,
    'preselect', v_preselect);
end $function$;

CREATE OR REPLACE FUNCTION public.convert_booking_to_free_first(p_booking_id uuid, p_fee_choice text DEFAULT NULL::text, p_fee_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_b    bookings%rowtype;
  v_occ  class_occurrences%rowtype;
  v_m    members%rowtype;
  v_s    studios%rowtype;
  v_st   studio_settings%rowtype;
  v_elig jsonb;
  v_fmt  text;
  v_manage text;
  v_cancel_deadline text;
  v_pass uuid;
  v_fee_req boolean := false;
  v_covers  boolean := false;
begin
  select * into v_b from bookings where id = p_booking_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  -- Owner/manager of the booking's studio, or a background job.
  if not (coalesce(is_manager_up(v_b.studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers do this' using errcode = 'PT403';
  end if;

  if v_b.status in ('cancelled','late_cancelled') then
    return jsonb_build_object('ok', false, 'reason', 'booking is cancelled');
  end if;
  if v_b.payment_source <> 'drop_in' then
    return jsonb_build_object('ok', false, 'reason', 'not a drop-in booking');
  end if;
  if exists (select 1 from payments p
              where p.booking_id = p_booking_id and p.status in ('succeeded','partially_refunded')) then
    return jsonb_build_object('ok', false, 'reason', 'booking is paid');
  end if;

  -- Free-first eligibility judged as if this booking did not exist (answer 1): the
  -- drop-in being converted is excluded from the qualifying-booking counts. Any
  -- other reason (already_had_free via a real free class / membership / guest pass,
  -- already_member, missed, not_first via another paid class, not_enabled) refuses
  -- with the helper's own wording.
  --
  -- Decision 30 (d, continued): a late cancel uses the free class, BUT staff may
  -- still grant another by hand — so a 'late_cancel' refusal is OVERRIDDEN here
  -- (this convert IS that by-hand grant). It re-points the once-ever pass at the
  -- new seat, which is the one allowed reuse after a late cancel.
  v_elig := free_first_eligibility(v_b.studio_id, v_b.member_id, p_booking_id);
  if not (v_elig ->> 'ok')::boolean and (v_elig ->> 'reason') not in ('late_cancel', 'duplicate') then
    return v_elig;
  end if;

  -- The class must be open to first-timers (Decision 30 amendment b).
  if not coalesce((effective_free_first(v_b.occurrence_id) ->> 'effective_open')::boolean, false) then
    return jsonb_build_object('ok', false, 'reason', 'class is not open to first-timers');
  end if;

  select * into v_occ from class_occurrences where id = v_b.occurrence_id for update;
  select * into v_m from members where id = v_b.member_id;
  select * into v_s from studios where id = v_b.studio_id;
  select * into v_st from studio_settings where studio_id = v_b.studio_id;
  v_fmt := coalesce(v_st.time_format, '24h');

  -- Decision 103 (k): the studio chooses due or waive while a fee applies.
  v_fee_req := coalesce(v_st.free_first_reservation_fee_cents, 0) > 0
               and v_st.free_first_reservation_from is not null
               and (v_occ.starts_at at time zone v_s.timezone)::date >= v_st.free_first_reservation_from
               and v_m.reservation_fee_waived_at is null
               and not reservation_fee_exempt_run(v_m.id);  -- Decision 145 (1)
  -- Decision 103 (l): credit that covers the fee is used; no choice is asked.
  v_covers := v_fee_req and reservation_credit_available(v_b.studio_id, v_b.member_id)
                            >= coalesce(v_st.free_first_reservation_fee_cents, 0);
  if v_fee_req and not v_covers and coalesce(p_fee_choice, '') not in ('due', 'waive', 'studio') then
    return jsonb_build_object('ok', false, 'reason', 'fee_choice_required');
  end if;

  -- Mark the seat a free first class (harmless on an UPDATE, consistent with
  -- book_first_free). The seat is CONFIRMED and non-provisional whatever
  -- free_first_confirm_at is, so release_provisional_seats_run never touches it.
  perform set_config('studiior.free_first', '1', true);

  update bookings
     set payment_source = 'comp',
         provisional    = false,
         confirmed_at    = now(),
         status          = 'booked',
         updated_at      = now()
   where id = p_booking_id;
  -- booked_count is unchanged: a booked drop-in already occupies the seat; only the
  -- payment source changes.

  -- The shared once-ever ledger row, written/reused exactly as book_first_free's
  -- upsert on the once-ever index (the nine already have a host-null row — it is
  -- re-pointed at this booking; a late-cancel member's row is likewise re-pointed,
  -- which is the by-hand reuse this amendment allows).
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                            occurrence_id, guest_booking_id, status, waiver_signed_at)
  values (v_b.studio_id, null, v_m.id, lower(btrim(v_m.email)),
          v_b.occurrence_id, p_booking_id,
          case when v_m.waiver_signed_at is not null then 'confirmed' else 'invited' end,
          v_m.waiver_signed_at)
  on conflict (studio_id, normalize_email_key(guest_email)) do update
    set host_member_id   = excluded.host_member_id,
        guest_member_id  = excluded.guest_member_id,
        occurrence_id    = excluded.occurrence_id,
        guest_booking_id = excluded.guest_booking_id,
        status           = excluded.status,
        waiver_signed_at = excluded.waiver_signed_at
  returning id into v_pass;

  v_manage := 'https://' || v_s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/class/' || v_occ.id;
  v_cancel_deadline :=
    fmt_clock(v_occ.starts_at - make_interval(mins => coalesce(v_st.cancellation_cutoff_minutes, 0)), v_s.timezone, v_fmt)
    || ' on ' || to_char(
      (v_occ.starts_at - make_interval(mins => coalesce(v_st.cancellation_cutoff_minutes, 0)))
        at time zone v_s.timezone, 'FMDay FMDD FMMonth YYYY');

  perform queue_notification(v_b.studio_id, v_b.member_id, 'free_booking_confirmed',
    jsonb_build_object('class_name', v_occ.name,
      'day',  to_char(v_occ.starts_at at time zone v_s.timezone, 'FMDay FMDD FMMonth'),
      'time', fmt_clock(v_occ.starts_at, v_s.timezone, v_fmt),
      'cancel_deadline', v_cancel_deadline,
      'manage_link', v_manage,
      'occurrence_id', v_occ.id),
    'free_booking_confirmed:' || p_booking_id);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (v_b.studio_id, auth.uid(), 'booking.converted_to_free_first', 'bookings', p_booking_id,
          jsonb_build_object('occurrence_id', v_occ.id, 'member_id', v_b.member_id));

  if v_fee_req then
    perform apply_free_fee_choice(p_booking_id, case when v_covers then 'credit' else p_fee_choice end, p_fee_note);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', p_booking_id, 'guest_pass_id', v_pass);
end $function$;

CREATE OR REPLACE FUNCTION public.member_class_sheet(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  o class_occurrences%rowtype;
  v_member members%rowtype;
  v_slug text;
  v_staff boolean;
  v_desk boolean;
  v_mstudio boolean;
  v_live boolean;
  v_visible boolean;
  v_boot jsonb;
  v_booking jsonb;
  v_n int;
  v_elig jsonb;
  v_group jsonb;
  v_guests int := 0;
begin
  if v_uid is null then return null; end if;
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return null; end if;

  select * into v_member from members
   where user_id = v_uid and studio_id = o.studio_id and deleted_at is null
   order by created_at limit 1;
  if not found then return null; end if;

  v_staff   := o.studio_id in (select auth_staff_studios());
  v_desk    := o.studio_id in (select auth_desk_studios());
  v_mstudio := o.studio_id in (select auth_member_studios());
  v_live    := o.studio_id in (select auth_member_live_studios());

  v_visible :=
       (v_mstudio and o.status = 'scheduled' and month_published(o.studio_id, o.starts_at)
          and (o.staffing = 'assigned' or not studio_hides_unstaffed(o.studio_id)
               or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))
          and not o.hidden_from_members)
    or exists (select 1 from bookings b where b.occurrence_id = o.id and b.member_id in (select auth_member_ids()))
    or exists (select 1 from check_ins c where c.occurrence_id = o.id and c.member_id in (select auth_member_ids()))
    or (v_staff and (v_desk or month_published(o.studio_id, o.starts_at)))
    or o.studio_id in (select auth_manager_studios());
  if not coalesce(v_visible, false) then return null; end if;

  select slug into v_slug from studios where id = o.studio_id;
  select to_jsonb(b) into v_boot from member_bootstrap(v_slug) b limit 1;

  -- The booking: maybeSingle semantics (two rows read as none).
  select count(*) into v_n from bookings
   where member_id = v_member.id and occurrence_id = o.id
     and status in ('booked', 'waitlisted', 'attended', 'no_show');
  if v_n = 1 then
    select jsonb_build_object('id', id, 'status', status, 'waitlist_position', waitlist_position,
             'provisional', provisional, 'payment_source', payment_source, 'credit_entry_id', credit_entry_id)
      into v_booking from bookings
     where member_id = v_member.id and occurrence_id = o.id
       and status in ('booked', 'waitlisted', 'attended', 'no_show');
  end if;

  if coalesce((v_boot->>'guest_passes_enabled')::boolean, false) then
    select count(*) into v_guests from guest_passes
     where host_member_id = v_member.id and status in ('invited', 'confirmed');
  end if;

  if coalesce((select free_first_class_enabled from studio_settings where studio_id = o.studio_id), false)
     and not exists (select 1 from bookings b where b.member_id = v_member.id and b.studio_id = o.studio_id
                       and b.status in ('booked', 'waitlisted', 'attended', 'no_show', 'pending_payment')) then
    v_elig := free_first_eligibility_run(o.studio_id, v_member.id, null);
    -- Decision 145 (2): their complimentary plan covers it, so Book uses the plan.
    if coalesce((v_elig ->> 'ok')::boolean, false) and comp_plan_covers_run(v_member.id, o.id) then
      v_elig := jsonb_build_object('ok', false, 'reason', 'covered_by_plan');
    end if;
  else
    v_elig := jsonb_build_object('ok', false, 'reason', 'skipped');
  end if;

  if exists (select 1 from group_bookings where member_id = v_member.id) then
    select jsonb_build_object('is_host', gb.is_host, 'group_purchases', jsonb_build_object(
             'id', gp.id, 'occurrence_id', gp.occurrence_id,
             'members', (select jsonb_build_object('first_name', hm.first_name) from members hm
                          where hm.id = gp.host_member_id
                            and (hm.user_id = v_uid or hm.studio_id in (select auth_staff_studios()))),
             'membership_plans', (select jsonb_build_object('name', mp.name) from membership_plans mp
                          where mp.id = gp.plan_id
                            and ((mp.studio_id in (select auth_member_studios()) and mp.visibility = 'public')
                              or exists (select 1 from memberships ms where ms.plan_id = mp.id
                                           and ms.member_id in (select auth_member_ids()))
                              or (mp.studio_id in (select auth_staff_studios())
                                  and auth_role_in(mp.studio_id) <> 'instructor')))))
      into v_group
      from group_bookings gb
      join group_purchases gp on gp.id = gb.group_purchase_id
     where gb.member_id = v_member.id and gp.occurrence_id = o.id
       and (gp.host_member_id in (select auth_member_ids()) or gp.studio_id in (select auth_desk_studios()))
     limit 1;
  end if;

  return jsonb_build_object(
    'occ', jsonb_build_object(
      'id', o.id, 'studio_id', o.studio_id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
      'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
      'status', o.status, 'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
      -- Decision 139 (3): no coach yet in a month opened early. Carries the studio's
      -- name, whose initials stand in for the coach photo; null otherwise.
      'coach_tba_name', case when o.instructor_id is null and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)
                             then (select s2.name from studios s2 where s2.id = o.studio_id) end,
      'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'is_private', o.is_private,
      'rooms', (select jsonb_build_object('name', r.name) from rooms r where r.id = o.room_id
                  and (v_staff or (v_mstudio and r.status <> 'archived'))),
      'instructors', (select jsonb_build_object('display_name', i.display_name, 'bio', i.bio,
                        'avatar_url', i.avatar_url, 'certifications', i.certifications)
                        from instructors i where i.id = o.instructor_id
                         and (v_staff or (v_mstudio and i.status <> 'archived'))),
      'class_series', (select jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex)
                         from class_series cs where cs.id = o.series_id and (v_staff or v_live)),
      'locations', (select jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
                      'self_checkin_requires_location', l.self_checkin_requires_location)
                      from locations l where l.id = o.location_id and (v_staff or v_mstudio))),
    'type', (select jsonb_build_object('name', ct.name, 'description', ct.description, 'image_url', ct.image_url,
                     'image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y)
               from class_types ct where ct.id = o.class_type_id
                and (v_staff or (v_mstudio and ct.status <> 'archived'))),
    'booking', v_booking,
    'active_guests', v_guests,
    -- Decision 90 (b): Bring a friend, one invite per active paid package.
    'friend_invite', friend_invite_card_run(v_member.id),
    'elig', v_elig,
    'free_count', (select count(*) from guest_passes
                    where guest_member_id = v_member.id and occurrence_id = o.id and host_member_id is null),
    'pend', (select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) from flex_deadline_for_run(o.id) d),
    'checkin', (select jsonb_build_object('checked_in_at', c.checked_in_at) from check_ins c
                 where c.member_id = v_member.id and c.occurrence_id = o.id
                 order by c.checked_in_at desc limit 1),
    'paid_count', (select count(*) from payments p join bookings b on b.id = p.booking_id
                    where p.member_id = v_member.id and b.occurrence_id = o.id
                      and p.status in ('succeeded', 'partially_refunded')),
    'group', v_group,
    'cover', member_covers_occurrence(o.id),
    'held_dup', (select case when count(*) = 1 then jsonb_build_object('hold_until', max(hold_until)) end
                   from bookings where member_id = v_member.id and occurrence_id = o.id
                    and status = 'pending_payment' and hold_reason = 'free_class_duplicate'),
    'pend_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                    from member_pending_bookings(o.studio_id) x where x.occurrence_id = o.id),
    'due_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                   from member_reservation_dues(o.studio_id) x where x.occurrence_id = o.id),
    'flex_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                    from member_flex_states(o.studio_id, '-infinity', 'infinity', o.id) x),
    'waiver', current_waiver(o.studio_id),
    'boot', v_boot,
    'member_id', v_member.id);
end $function$;

CREATE OR REPLACE FUNCTION public.add_walk_in(p_occurrence uuid, p_name text, p_email text, p_mobile text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_scope   text;
  v_occ     class_occurrences%rowtype;
  v_set     studio_settings%rowtype;
  v_ser     class_series%rowtype;
  v_s       studios%rowtype;
  v_tz      text;
  v_today   date;
  v_email   text;
  v_key     text;
  v_member  members%rowtype;
  v_new     boolean := false;
  v_first   text;
  v_last    text;
  v_token   text;
  v_claim   text;
  v_elig    jsonb;
  v_cfg_tier guarantee_tier;
  v_open    boolean;
  v_free    int;
  v_seat    text;
  v_booking uuid;
  v_due     int := null;
  -- plan pick (book_class §2.2)
  v_cand    record;
  v_covers  boolean;
  v_pay     payment_source;
  v_membership uuid;
  v_consume boolean := false;
  v_balance int;
  v_ledger  uuid;
  -- booked elsewhere / alternatives
  v_other   record;
  v_alts    jsonb;
  v_class_when text;
  v_ci      jsonb;
  v_checked boolean := false;
  v_ci_reason text := null;
begin
  v_scope := instructor_scope(p_occurrence);
  if v_scope is not null then
    return jsonb_build_object('ok', false, 'reason', v_scope);
  end if;

  select * into v_occ from class_occurrences where id = p_occurrence for update;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select * into v_s   from studios where id = v_occ.studio_id;
  v_tz := v_s.timezone;
  v_today := (now() at time zone v_tz)::date;

  if v_occ.status <> 'scheduled' then
    return jsonb_build_object('ok', false, 'reason', 'class is not open for booking');
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'reason', 'a valid email is needed');
  end if;
  if coalesce(btrim(p_name), '') = '' then
    return jsonb_build_object('ok', false, 'reason', 'a name is needed');
  end if;
  v_key := normalize_email_key(v_email);

  -- Match by normalized email in this studio, else create an unclaimed member.
  select * into v_member from members
   where studio_id = v_occ.studio_id and normalize_email_key(email) = v_key
   order by created_at limit 1;

  if not found then
    v_first := split_part(btrim(p_name), ' ', 1);
    v_last  := btrim(substr(btrim(p_name), length(v_first) + 1));
    insert into members (studio_id, first_name, last_name, email, phone, source, status)
    values (v_occ.studio_id, v_first, v_last, v_email, nullif(btrim(coalesce(p_mobile,'')), ''),
            'front_desk', 'active')
    returning * into v_member;
    v_new := true;

    -- Mint the invite token the way create_member_invite does, WITHOUT sending
    -- member_invite (walk_in_welcome carries the claim link instead). Inlined
    -- because create_member_invite guards is_desk_up and the caller is an
    -- instructor.
    v_token := encode(gen_random_bytes(24), 'hex');
    delete from member_invites where member_id = v_member.id and accepted_at is null;
    insert into member_invites (studio_id, member_id, email, token_hash, expires_at, created_by)
    values (v_occ.studio_id, v_member.id, v_email,
            encode(digest(v_token, 'sha256'), 'hex'), now() + make_interval(days => 14), auth.uid());
    v_claim := 'https://' || v_s.slug || '.'
               || coalesce(notification_setting('member_app_domain'), 'studiior.app')
               || '/claim/' || v_token;
  end if;

  -- Already in this class?
  if exists (select 1 from bookings
              where occurrence_id = p_occurrence and member_id = v_member.id
                and status in ('booked','attended','pending_payment','waitlisted')) then
    return jsonb_build_object('ok', false, 'reason', 'member already has a seat in this class');
  end if;

  -- A live booking for ANOTHER class today → offer Move here, do not book.
  select b.id as booking_id, o2.name as class_name, o2.starts_at
    into v_other
    from bookings b join class_occurrences o2 on o2.id = b.occurrence_id
   where b.member_id = v_member.id and b.studio_id = v_occ.studio_id
     and b.occurrence_id <> p_occurrence
     and b.status in ('booked','attended')
     and (o2.starts_at at time zone v_tz)::date = v_today
   order by o2.starts_at limit 1;
  if found then
    return jsonb_build_object('ok', false, 'reason', 'booked elsewhere today',
      'booking_id', v_other.booking_id, 'class_name', v_other.class_name,
      'when', fmt_clock(v_other.starts_at, v_tz, coalesce(v_set.time_format,'24h')),
      'member_id', v_member.id, 'new_member', v_new);
  end if;

  -- Capacity.
  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence) - occurrence_seats_held(p_occurrence);
  if v_free < 1 then
    select jsonb_agg(jsonb_build_object(
             'occurrence_id', x.id, 'name', x.name, 'start', x.starts_at,
             'seats_left', x.capacity - occurrence_seats_taken(x.id) - occurrence_seats_held(x.id))
             order by x.starts_at)
      into v_alts
      from (select o3.* from class_occurrences o3
             where o3.studio_id = v_occ.studio_id and o3.status = 'scheduled'
               and o3.id <> p_occurrence
               and o3.starts_at > now()
               and (o3.starts_at at time zone v_tz)::date between v_today and v_today + 1
               and month_published(o3.studio_id, o3.starts_at)
               and (not studio_hides_unstaffed(o3.studio_id) or o3.staffing = 'assigned'
                    or class_open_without_coach(o3.studio_id, o3.starts_at, o3.booked_count))
               and o3.capacity - occurrence_seats_taken(o3.id) - occurrence_seats_held(o3.id) > 0
             order by o3.starts_at limit 3) x;
    return jsonb_build_object('ok', false, 'reason', 'class is full',
      'alternatives', coalesce(v_alts, '[]'::jsonb), 'member_id', v_member.id, 'new_member', v_new);
  end if;

  -- ---- seat kind: free first class, else a covering plan, else drop-in -------
  if v_occ.series_id is not null then select * into v_ser from class_series where id = v_occ.series_id; end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier, case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier, case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  -- The class is open to first-timers iff book_first_free's gates pass.
  v_open := coalesce(v_set.free_first_class_enabled, false)
    and v_occ.free_first_override is distinct from 'closed'
    and (coalesce(v_occ.free_first_override = 'open', false)
         or ((not coalesce(v_set.free_first_core_only, false) or v_cfg_tier = 'core')
             and (v_occ.series_id is null or coalesce(v_ser.free_first_allowed, true))))
    and not (not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence))
    and not (v_set.free_first_seats_per_class is not null
             and (select count(*) from bookings b
                   where b.occurrence_id = p_occurrence and b.status = 'booked'
                     and b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp
                                  where gp.guest_booking_id = b.id and gp.host_member_id is null))
                 >= v_set.free_first_seats_per_class);

  v_elig := free_first_eligibility_run(v_occ.studio_id, v_member.id);

  if v_new then perform set_config('studiior.suppress_booking_email', '1', true); end if;

  if (v_elig ->> 'ok')::boolean and v_open
     and not comp_plan_covers_run(v_member.id, p_occurrence) then  -- Decision 145 (2)
    -- A comp free-first seat, written as book_first_free writes it. A walk-in is
    -- checked in at once, so the seat is CONFIRMED (non-provisional).
    v_seat := 'free_first';
    perform set_config('studiior.free_first', '1', true);
    insert into bookings (studio_id, occurrence_id, member_id, status, source,
                          payment_source, provisional, confirmed_at)
    values (v_occ.studio_id, p_occurrence, v_member.id, 'booked', 'front_desk', 'comp', false, now())
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence;
    insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                              occurrence_id, guest_booking_id, status, waiver_signed_at)
    values (v_occ.studio_id, null, v_member.id, lower(btrim(v_member.email)),
            p_occurrence, v_booking,
            case when v_member.waiver_signed_at is not null then 'confirmed' else 'invited' end,
            v_member.waiver_signed_at)
    on conflict (studio_id, normalize_email_key(guest_email)) do update
      set host_member_id   = excluded.host_member_id,
          guest_member_id  = excluded.guest_member_id,
          occurrence_id    = excluded.occurrence_id,
          guest_booking_id = excluded.guest_booking_id,
          status           = excluded.status,
          waiver_signed_at = excluded.waiver_signed_at;
    perform confirm_provisional_seats_run(p_occurrence);
  else
    -- A covering plan with credit (book_class §2.2 pick), else an unpaid drop-in.
    for v_cand in
      select ms.id, ms.credits_remaining, mp.restrictions,
             case when mp.type = 'recurring' and mp.credits_per_period is null and ms.credits_remaining is null then 1
                  when mp.type = 'recurring' and coalesce(ms.credits_remaining,0) > 0 then 2
                  when mp.type in ('class_pack','drop_in','trial') and coalesce(ms.credits_remaining,0) > 0 then 3
                  else 99 end as priority
        from memberships ms join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = v_member.id and ms.studio_id = v_occ.studio_id
         and (ms.status in ('active','trialing')
              or (ms.status = 'past_due'
                  -- Decision 131: after the third failed automatic charge, no grace.
                  and ms.renewal_blocked_at is null
                  and now() < coalesce(ms.current_period_end, now()) + make_interval(days => v_set.payment_grace_days)))
         and not (ms.freeze_start is not null and ms.freeze_end is not null and v_today between ms.freeze_start and ms.freeze_end)
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority, ms.expires_on asc nulls last, ms.created_at asc
    loop
      exit when v_cand.priority = 99;
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids', v_occ.class_type_id::text));
      if not v_covers then continue; end if;
      v_pay        := case when v_cand.priority in (1,2) then 'membership'::payment_source else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2,3);
      exit;
    end loop;

    if v_pay is null then
      v_pay := 'drop_in';
      v_seat := 'drop_in';
      select price_cents into v_due from membership_plans
       where studio_id = v_occ.studio_id and type = 'drop_in'
         and visibility = 'public' and status = 'active'
       order by price_cents asc limit 1;
    else
      v_seat := 'plan';
    end if;

    insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source, membership_id)
    values (v_occ.studio_id, p_occurrence, v_member.id, 'booked', 'front_desk', v_pay,
            case when v_pay in ('membership','class_pack') then v_membership end)
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence;

    if v_consume then
      select coalesce(sum(delta), 0) into v_balance from credit_ledger
       where studio_id = v_occ.studio_id and member_id = v_member.id;
      insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                 booking_id, balance_after, expires_at, actor_user_id)
      select v_occ.studio_id, v_member.id, v_membership, -1, 'booking', v_booking, v_balance - 1,
             case when ms.expires_on is not null then (ms.expires_on + 1)::timestamp at time zone v_tz end,
             auth.uid()
        from memberships ms where ms.id = v_membership
      returning id into v_ledger;
      update memberships set credits_remaining = credits_remaining - 1 where id = v_membership;
      update bookings set credit_entry_id = v_ledger where id = v_booking;
    end if;
  end if;

  -- Checked in at once (method 'instructor'). The §8 window + waiver triggers
  -- fire; if they refuse (window shut, waiver unsigned) the seat stands and the
  -- result says it was not checked in.
  begin
    v_ci := record_check_in(v_booking, 'instructor');
    v_checked := coalesce((v_ci ->> 'ok')::boolean, false);
    if not v_checked then v_ci_reason := v_ci ->> 'reason'; end if;
  exception when others then
    v_checked := false; v_ci_reason := 'check-in not available yet';
  end;

  -- Email. A new member → one combined walk_in_welcome (the booking email was
  -- suppressed above). An existing member → the normal booking email from the
  -- insert trigger; nothing extra here.
  if v_new then
    v_class_when := to_char(v_occ.starts_at at time zone v_tz, 'FMDay FMDD FMMonth, ')
                    || fmt_clock(v_occ.starts_at, v_tz, coalesce(v_set.time_format,'24h'));
    perform queue_notification(v_occ.studio_id, v_member.id, 'walk_in_welcome',
      jsonb_build_object('claim_url', v_claim, 'class_name', v_occ.name,
        'class_when', v_class_when,
        'due_line', case when v_seat = 'drop_in' and v_due is not null
                         then 'Pay ' || fmt_money(v_due, v_s.currency) || ' at the desk today.' else '' end),
      'walk_in_welcome:' || v_booking);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'member_id', v_member.id,
    'seat', v_seat, 'due_cents', v_due, 'new_member', v_new,
    'checked_in', v_checked, 'checkin_reason', v_ci_reason);
end $function$;

drop function member_bootstrap(text);
CREATE OR REPLACE FUNCTION public.member_bootstrap(p_slug text)
 RETURNS TABLE(member_id uuid, studio_id uuid, first_name text, last_name text, preferred_name text, avatar_path text, status member_status, current_streak integer, lifetime_visits integer, studio_name text, studio_timezone text, logo_url text, theme_preset theme_preset, accent_color text, checkin_opens_minutes_before integer, checkin_closes_minutes_after integer, cancellation_cutoff_minutes integer, booking_cutoff_minutes integer, waitlist_enabled boolean, billing_status platform_status, billing_locked boolean, open_offers integer, guest_passes_enabled boolean, has_payment_provider boolean, booking_window_days integer, how_to_buy text, studio_contact_email text, xendit_enabled boolean, time_format text, trial_used boolean, messages_enabled boolean, has_unread_studio_message boolean, desk_pay_available boolean, payee_notice_name text, has_phone boolean, country text, free_first_reservation_fee_cents integer, currency text, fee_waived boolean, reservation_credit_cents integer, free_first_core_only boolean, guarantees_enabled boolean, can_invite_guest boolean, gift_credit_cents integer, private_sessions_enabled boolean, gift_enabled boolean, private_pack_credits integer, private_lead_time_hours integer, creator_shell text, has_creator boolean, creator_open boolean, ask_marketing boolean, waiver_needed boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    m.id, m.studio_id, m.first_name, m.last_name, m.preferred_name, m.avatar_url,
    m.status, coalesce(m.current_streak, 0), coalesce(m.lifetime_visits, 0),
    s.name, s.timezone, s.logo_url, s.theme_preset, s.accent_color,
    coalesce(st.checkin_opens_minutes_before, 60),
    coalesce(st.checkin_closes_minutes_after, 30),
    coalesce(st.cancellation_cutoff_minutes, 720),
    coalesce(st.booking_cutoff_minutes, 0),
    coalesce(st.waitlist_enabled, true),
    ps.status,
    coalesce(ps.status = 'locked', false),
    (select count(*)::int from waitlist_offers wo
       join bookings b on b.id = wo.booking_id
      where b.member_id = m.id
        and wo.responded_at is null
        and wo.expires_at > now()),
    coalesce(st.guest_passes_enabled, false),
    (s.stripe_account_id is not null),
    member_booking_window_days(m.id),
    st.how_to_buy,
    s.contact_email,
    exists (select 1 from studio_payment_providers spp
             where spp.studio_id = m.studio_id and spp.provider = 'xendit'),
    coalesce(st.time_format, '24h'),
    exists (select 1 from memberships ms
              join membership_plans mp on mp.id = ms.plan_id
             where ms.member_id = m.id and mp.type = 'trial'),
    coalesce(st.messages_enabled, false),
    coalesce(st.messages_enabled, false) and exists (
      select 1 from message_threads mt
        join thread_messages msg on msg.thread_id = mt.id
       where mt.member_id = m.id and msg.sender_kind = 'staff'
         and msg.created_at > coalesce(mt.last_member_read_at, 'epoch'::timestamptz)),
    not (
      coalesce(st.desk_pay_mode, 'earned') = 'staff_only'
      or (coalesce(st.desk_pay_mode, 'earned') = 'earned' and m.desk_pay_blocked_at is not null)
      or (coalesce(st.desk_pay_mode, 'earned') = 'first_visit_only'
          and exists (select 1 from bookings bdp
                       where bdp.member_id = m.id and bdp.studio_id = m.studio_id
                         and bdp.payment_source = 'drop_in' and bdp.status <> 'cancelled'))
    ),
    st.payee_notice_name,
    (nullif(btrim(coalesce(m.phone, '')), '') is not null),
    s.country,
    coalesce(st.free_first_reservation_fee_cents, 0),
    s.currency,
    (m.reservation_fee_waived_at is not null or reservation_fee_exempt_run(m.id)),  -- Decision 145 (1)
    coalesce((select sum(mc.amount_cents - mc.used_cents)::int from member_credits mc
               where mc.studio_id = m.studio_id and mc.member_id = m.id and mc.voided_at is null), 0),
    coalesce(st.free_first_core_only, false),
    -- Decision 22 amendment: the member Book and class readers tint a core
    -- class only when the studio runs guarantees.
    coalesce(st.guarantees_enabled, false),
    -- Decision 26(c): the member may invite a guest when the studio does not
    -- gate invites, or when they hold a usable plan.
    ((not coalesce(st.guest_invites_members_only, false))
      or exists (select 1 from memberships ms2
                  where ms2.member_id = m.id and ms2.status in ('active', 'trialing')
                    and (ms2.credits_remaining is null or ms2.credits_remaining > 0))),
    -- Decision 110(a): the Account Credits card names gift credit apart from the
    -- reservation and refund credit (reservation_credit_cents stays the TOTAL the
    -- checkout applies).
    coalesce((select sum(mc.amount_cents - mc.used_cents)::int from member_credits mc
               where mc.studio_id = m.studio_id and mc.member_id = m.id and mc.voided_at is null
                 and mc.reason = 'gift_credit'), 0),
    -- Decision 116: the Book tab offers Private sessions when the studio does.
    coalesce(st.private_sessions_enabled, false)
      and exists (select 1 from private_session_types pst where pst.studio_id = m.studio_id and pst.active),
    coalesce(st.gift_enabled, false),
    coalesce((select sum(ms3.credits_remaining)::int from memberships ms3
               join membership_plans mp3 on mp3.id = ms3.plan_id
              where ms3.member_id = m.id and mp3.private_pack
                and ms3.status in ('active', 'trialing') and coalesce(ms3.credits_remaining, 0) > 0
                and (ms3.expires_on is null or ms3.expires_on >= (now() at time zone s.timezone)::date)), 0),
    coalesce(st.private_lead_time_hours, 24),
    -- Decision 134 (f): which shell the member app draws (member, creator or
    -- prize), and whether a member-shell account also has a Creator Collab page.
    member_creator_shell_run(m.id),
    exists (select 1 from creator_applicants ca
              join creator_campaigns cc on cc.id = ca.campaign_id
             where ca.member_id = m.id and ca.invited_at is not null
               and cc.status in ('open', 'paused') and coalesce(ca.decision, '') <> 'withdrawn'),
    -- Decision 134 (g): an open creator item, so a cold start opens the creator side.
    coalesce(member_creator_open_run(m.id), false),
    -- Decision 114 (a) (3): Home asks the one news and offers question.
    coalesce(member_ask_marketing_run(m.id), false),
    -- Decision 144: the waiver banner, on the rule the check-in door uses.
    not coalesce(member_waiver_current(m.id, m.studio_id), true)
  from members m
  join studios s on s.id = m.studio_id
  left join studio_settings st on st.studio_id = m.studio_id
  left join platform_subscriptions ps on ps.studio_id = m.studio_id
  where m.user_id = auth.uid()
    and s.slug = p_slug
  limit 1
$function$;

-- Grants: the helpers are internal; member_bootstrap was dropped and recreated.
revoke execute on function reservation_fee_exempt_run(uuid) from public, anon, authenticated;
revoke execute on function comp_plan_covers_run(uuid, uuid) from public, anon, authenticated;
grant  execute on function reservation_fee_exempt_run(uuid) to service_role;
grant  execute on function comp_plan_covers_run(uuid, uuid) to service_role;
revoke execute on function member_bootstrap(text) from public, anon;
grant  execute on function member_bootstrap(text) to authenticated, service_role;

do $$
begin
  if has_function_privilege('anon', 'member_bootstrap(text)', 'execute')
     or has_function_privilege('authenticated', 'reservation_fee_exempt_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'comp_plan_covers_run(uuid, uuid)', 'execute')
     or has_function_privilege('anon', 'reservation_fee_exempt_run(uuid)', 'execute')
     or has_function_privilege('anon', 'comp_plan_covers_run(uuid, uuid)', 'execute') then
    raise exception 'Decision 145: a function is open to a role it should not be';
  end if;
end $$;
