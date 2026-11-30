-- creates: friend_refusal_sentence(text, text, text), book_friend(uuid, text, text, text, text), tg_friend_host_cancelled(), tg_friend_released_tell_host(), claim_guest_purchase_run(uuid, uuid), staff_attach_guest_purchase(uuid, uuid), attendance_correction_history_run(uuid, text, text, text), pay_period_history(uuid), run_cron_group(text[])
-- re-issues: book_first_free(uuid, uuid, text, text), xendit_activate_success_internal(uuid, text, text), claim_waiting_plans_run(uuid, uuid, text), plan_buy_begin(uuid, uuid, text, text, text, text, boolean), tg_public_schedule_bust(), staff_mark_no_show(uuid, text), staff_mark_attended(uuid, text), pay_statement(uuid, uuid), sales_history(uuid, date, date, uuid, text), member_plan_overview(uuid), member_activity(uuid, date, date)
--
-- Step 16: Decisions 90 (a), 118 (b), 123 (a), 35 (c), 75 (m), 122 (a) and 49 (a).
-- Every re-issue is the TRUE newest definition with only the edit its comment
-- names (create or replace keeps every ACL; plan_buy_begin is dropped and
-- recreated for its new output column and its anon grant re-asserted).
--   book_first_free                20260833760000  + honours studiior.friend_booking (book_friend)
--   xendit_activate_success_internal 20260833800000 + 118 (b): one verified normalised match, intro decided now
--   claim_waiting_plans_run        20260833710000  loop body moved into claim_guest_purchase_run
--   plan_buy_begin                 20260833740000  + account_exists on the preview, rate limited
--   tg_public_schedule_bust        20260833840000  - the delete (123 (a)): mark only
--   staff_mark_no_show             20260833690000  + 35 (c): manager corrects attended to no-show
--   staff_mark_attended            20260833640000  + 35 (c): un-voids a corrected credit, closed history
--   pay_statement                  20260833630000  + occurrence_id on class lines (75 (m))
--   sales_history                  20260833710000  49 (a): Expiring = last 3 days
--   member_plan_overview           20260833440000  49 (a): Expiring = last 3 days
--   member_activity                20260833840000  + friend and pays-at-studio rows
-- No new anon function: anon stays EXACTLY FIFTEEN.

-- =============================================================================
-- DECISION 90 (a): a brought friend pays the first-timer reservation fee and
-- gets it back on attendance
-- =============================================================================

-- Who brought whom. No foreign keys on purpose: a second members FK on bookings
-- (or a self-FK on members) makes every PostgREST embed of members ambiguous.
-- book_friend writes both, checked in the function.
alter table members  add column if not exists referred_by uuid;
alter table bookings add column if not exists brought_by_member_id uuid;
create index if not exists bookings_brought_by_idx on bookings (brought_by_member_id)
  where brought_by_member_id is not null;

-- One sentence a host reads when a friend cannot be booked.
create or replace function friend_refusal_sentence(p_reason text, p_first text, p_studio text)
returns text language sql immutable set search_path = public as $$
  select case p_reason
    when 'not_enabled'       then 'Free first classes are not on at ' || p_studio || '.'
    when 'host_not_eligible' then 'Bringing a friend is for members with a class pack or membership.'
    when 'already_brought'   then 'You have already brought a friend to ' || p_studio || '. Each member can bring one.'
    when 'had_free'          then p_first || ' has already had their free class at ' || p_studio || '. They can book from their own account.'
    when 'overlap'           then p_first || ' is already booked at that time.'
    when 'already_in_class'  then p_first || ' is already in this class.'
    when 'two_seats'         then 'There are not two seats left in this class.'
    when 'past_cutoff'       then 'Booking has closed for this class.'
    when 'free_seats_full'   then 'This class has no free first class seats left.'
    when 'host_not_booked'   then 'We could not book you into this class, so ' || p_first || ' cannot be booked either.'
    when 'no_email'          then 'Add ' || p_first || '''s email so we can send their invite.'
    when 'class_not_bookable' then 'This class cannot be booked.'
    else 'That did not work. Please try again.' end
$$;
revoke execute on function friend_refusal_sentence(text, text, text) from public, anon, authenticated;
grant  execute on function friend_refusal_sentence(text, text, text) to service_role;

-- book_friend: the host (the signed-in member) books a friend's free first
-- class. Every check runs here, not only on the screen. The seat is created by
-- book_first_free itself (same seat, same cap, same fee as any first-timer),
-- with the fee due online (Decision 103). All-or-nothing: a refusal after the
-- host's own seat was booked rolls that back too.
create or replace function book_friend(p_occurrence_id uuid, p_first text, p_last text,
                                       p_email text, p_mobile text default null)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_occ class_occurrences%rowtype; v_set studio_settings%rowtype; v_studio studios%rowtype;
  v_host members%rowtype; v_friend members%rowtype;
  v_first text := coalesce(nullif(btrim(coalesce(p_first, '')), ''), 'Your friend');
  v_last  text := coalesce(btrim(coalesce(p_last, '')), '');
  v_email text := lower(nullif(btrim(coalesce(p_email, '')), ''));
  v_phone text; v_today date; v_free int; v_host_booking uuid; v_res record;
  v_book jsonb; v_booking uuid; v_token text; v_url text; v_fee int; v_fee_due boolean;
  v_reason text; v_class text; v_when text;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  select * into v_host from members
   where studio_id = v_occ.studio_id and user_id = auth.uid() and deleted_at is null;
  if v_host.id is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select * into v_studio from studios where id = v_occ.studio_id;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  v_today := (now() at time zone v_studio.timezone)::date;
  v_class := coalesce(v_occ.name, (select name from class_types where id = v_occ.class_type_id), 'your class');

  if not coalesce(v_set.free_first_class_enabled, false) then v_reason := 'not_enabled';
  elsif v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_reason := 'no_email';
  elsif v_occ.status <> 'scheduled' or v_occ.starts_at <= now() or v_occ.hidden_from_members
        or v_occ.is_private then v_reason := 'class_not_bookable';
  elsif v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    v_reason := 'past_cutoff';
  -- The host holds a class pack or membership (not an intro offer, a drop-in or a
  -- free first class).
  elsif not exists (
      select 1 from memberships ms join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = v_host.id and ms.status in ('active', 'trialing', 'past_due')
         and mp.type in ('recurring', 'class_pack') and not plan_is_intro_offer(mp.id)
         and (mp.type = 'recurring' or coalesce(ms.credits_remaining, 0) > 0)
         and (ms.expires_on is null or ms.expires_on >= v_today)) then
    v_reason := 'host_not_eligible';
  -- One brought friend per host for life. A seat released unclaimed or cancelled
  -- (by the host or anyone) does not use it up.
  elsif exists (select 1 from bookings b where b.brought_by_member_id = v_host.id
                  and b.status in ('booked', 'pending_payment', 'attended', 'no_show', 'late_cancelled')) then
    v_reason := 'already_brought';
  end if;
  if v_reason is not null then
    return jsonb_build_object('ok', false, 'reason', v_reason,
      'message', friend_refusal_sentence(v_reason, v_first, v_studio.name));
  end if;

  -- Identity: normalised email, and the mobile when given.
  v_phone := nullif(btrim(coalesce(normalise_phone(p_mobile, v_studio.country), '')), '');
  select * into v_friend from members m
   where m.studio_id = v_occ.studio_id and m.deleted_at is null
     and (normalize_email_key(m.email) = normalize_email_key(v_email)
          or (v_phone is not null and m.phone = v_phone))
   order by (normalize_email_key(m.email) = normalize_email_key(v_email)) desc, m.created_at
   limit 1;
  if v_friend.id is not null then
    if v_friend.id = v_host.id then v_reason := 'already_in_class';
    elsif v_friend.status <> 'lead' then v_reason := 'had_free';
    elsif member_has_had_free(v_occ.studio_id, v_friend.id)
          or exists (select 1 from guest_passes gp join bookings b on b.id = gp.guest_booking_id
                      where gp.guest_member_id = v_friend.id and gp.host_member_id is null
                        and b.status in ('booked', 'pending_payment')) then
      v_reason := 'had_free';
    elsif exists (select 1 from bookings b where b.member_id = v_friend.id
                    and b.occurrence_id = p_occurrence_id
                    and b.status in ('booked', 'pending_payment', 'attended', 'waitlisted')) then
      v_reason := 'already_in_class';
    elsif exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                   where b.member_id = v_friend.id and o.studio_id = v_occ.studio_id
                     and b.status in ('booked', 'pending_payment', 'attended')
                     and o.status = 'scheduled'
                     and tstzrange(o.starts_at, o.ends_at) && tstzrange(v_occ.starts_at, v_occ.ends_at)) then
      v_reason := 'overlap';
    end if;
    if v_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_reason,
        'message', friend_refusal_sentence(v_reason, coalesce(nullif(v_friend.first_name, ''), v_first), v_studio.name));
    end if;
  end if;

  -- Two seats left (the host's and the friend's when the host is not yet in).
  select id into v_host_booking from bookings
   where occurrence_id = p_occurrence_id and member_id = v_host.id and status = 'booked';
  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id) - occurrence_seats_held(p_occurrence_id);
  if v_free < 2 then
    return jsonb_build_object('ok', false, 'reason', 'two_seats',
      'message', friend_refusal_sentence('two_seats', v_first, v_studio.name));
  end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked' and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full',
      'message', friend_refusal_sentence('free_seats_full', v_first, v_studio.name));
  end if;

  begin
    if v_host_booking is null then
      v_res := book_class(p_occurrence_id, v_host.id, 'member');
      if v_res.failure_reason is not null or v_res.status <> 'booked' then
        raise exception 'host_not_booked' using errcode = 'PT499';
      end if;
      v_host_booking := v_res.booking_id;
    end if;

    if v_friend.id is null then
      insert into members (studio_id, first_name, last_name, email, phone, status, source, referred_by)
      values (v_occ.studio_id, v_first, v_last, v_email, v_phone, 'lead', 'friend_of_member', v_host.id)
      returning * into v_friend;
    else
      update members set referred_by = coalesce(referred_by, v_host.id),
                         phone = coalesce(nullif(btrim(coalesce(phone, '')), ''), v_phone),
                         updated_at = now()
       where id = v_friend.id;
    end if;

    -- The friend's seat is their free first class, booked exactly as the free
    -- first path books one, with the fee due online.
    perform set_config('studiior.friend_booking', '1', true);
    v_book := book_first_free(p_occurrence_id, v_friend.id, 'due', null);
    perform set_config('studiior.friend_booking', '', true);
    if not coalesce((v_book ->> 'ok')::boolean, false) then
      raise exception '%', coalesce(v_book ->> 'reason', 'error') using errcode = 'PT499';
    end if;
    v_booking := (v_book ->> 'booking_id')::uuid;
    update bookings set brought_by_member_id = v_host.id where id = v_booking;
  exception when sqlstate 'PT499' then
    v_reason := case sqlerrm
                  when 'host_not_booked' then 'host_not_booked'
                  when 'free_seats_full' then 'free_seats_full'
                  when 'past_booking_cutoff' then 'past_cutoff'
                  when 'class_full' then 'two_seats'
                  when 'already_had_free' then 'had_free'
                  when 'not_first' then 'had_free'
                  when 'already_member' then 'had_free'
                  when 'missed' then 'had_free'
                  when 'duplicate' then 'had_free'
                  when 'late_cancel' then 'had_free'
                  else 'error' end;
    return jsonb_build_object('ok', false, 'reason', v_reason,
      'message', friend_refusal_sentence(v_reason, v_first, v_studio.name));
  end;

  -- The invite: set a password, sign the waiver, then pay the fee. The link
  -- returns them to the fee checkout when a fee is due.
  v_fee := coalesce(v_set.free_first_reservation_fee_cents, 0);
  v_fee_due := coalesce(free_seat_reservation_state_run(v_booking) ->> 'state', '') in ('due', 'not_asked');
  v_token := encode(gen_random_bytes(24), 'hex');
  insert into member_invites (studio_id, member_id, email, token_hash, expires_at, created_by)
  values (v_occ.studio_id, v_friend.id, v_email,
          encode(digest(v_token, 'sha256'), 'hex'), now() + interval '14 days', auth.uid());
  v_url := 'https://' || v_studio.slug || '.'
           || coalesce(notification_setting('member_app_domain'), 'studiior.app')
           || '/claim/' || v_token
           || case when v_fee_due then '?next=' || '/reserve/' || p_occurrence_id::text else '' end;
  v_when := to_char(v_occ.starts_at at time zone v_studio.timezone, 'FMDay FMDD FMMonth YYYY') || ', '
            || fmt_clock_s(v_occ.starts_at, v_occ.studio_id);
  perform queue_notification(v_occ.studio_id, v_friend.id, 'friend_invite',
    jsonb_build_object('first_name', v_friend.first_name, 'host_first_name', v_host.first_name,
                       'class_name', v_class, 'when', v_when, 'claim_url', v_url,
                       'fee', case when v_fee_due then fmt_money(v_fee, v_studio.currency) else '' end,
                       'fee_line', case when v_fee_due
                         then 'Your class is free. A ' || fmt_money(v_fee, v_studio.currency)
                              || ' reservation fee holds your spot, and it comes back to you as studio credit when you come to class.'
                         else '' end,
                       'occurrence_id', p_occurrence_id),
    'friend_invite:' || v_booking);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (v_occ.studio_id, auth.uid(), 'friend.booked', 'bookings', v_booking,
          jsonb_build_object('host_member_id', v_host.id, 'friend_member_id', v_friend.id,
                             'host_first', v_host.first_name, 'friend_first', v_friend.first_name,
                             'class_name', v_class, 'occurrence_id', p_occurrence_id,
                             'host_booking_id', v_host_booking, 'fee_due', v_fee_due));

  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'friend_member_id', v_friend.id,
    'host_booking_id', v_host_booking, 'fee_due', v_fee_due,
    'message', v_friend.first_name || ' is booked. We have emailed them a link to set up their account'
      || case when v_fee_due then ' and pay the ' || fmt_money(v_fee, v_studio.currency)
              || ' reservation fee, which comes back to them as credit when they come.'
              else '.' end);
end $$;
revoke execute on function book_friend(uuid, text, text, text, text) from public, anon;
grant  execute on function book_friend(uuid, text, text, text, text) to authenticated, service_role;

-- A host cancelling their own seat cancels the friend's seat with it (Decision
-- 90), on time, so the friend keeps their free class and any paid fee comes back
-- as credit (103). The friend is told. Never a strike.
create or replace function tg_friend_host_cancelled()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record; v_tz text; v_name text; v_n int;
begin
  for r in select b.id, b.member_id, b.occurrence_id, o.starts_at, o.studio_id,
                  coalesce(o.name, ct.name, 'your class') as cname
             from bookings b join class_occurrences o on o.id = b.occurrence_id
             left join class_types ct on ct.id = o.class_type_id
            where b.brought_by_member_id = new.member_id and b.occurrence_id = new.occurrence_id
              and b.status in ('booked', 'pending_payment')
  loop
    update bookings set free_cancel_until = now() + interval '1 hour', status = 'cancelled',
                        cancelled_at = now(), updated_at = now()
     where id = r.id;
    get diagnostics v_n = row_count;
    if v_n > 0 then
      update class_occurrences set booked_count = greatest(booked_count - 1, 0) where id = r.occurrence_id;
      perform offer_waitlist_seat(r.occurrence_id);
      select timezone into v_tz from studios where id = r.studio_id;
      select first_name into v_name from members where id = new.member_id;
      perform queue_notification(r.studio_id, r.member_id, 'friend_seat_cancelled',
        jsonb_build_object('host_first_name', coalesce(v_name, 'Your friend'), 'class_name', r.cname,
                           'when', to_char(r.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY') || ', '
                                   || fmt_clock_s(r.starts_at, r.studio_id),
                           'book_url', member_portal_url(r.studio_id, '/book')),
        'friend_seat_cancelled:' || r.id);
    end if;
  end loop;
  return null;
end $$;
revoke execute on function tg_friend_host_cancelled() from public, anon, authenticated;
drop trigger if exists bookings_friend_host_cancelled on bookings;
create trigger bookings_friend_host_cancelled
  after update of status on bookings
  for each row
  when (new.status in ('cancelled', 'late_cancelled') and old.status in ('booked', 'pending_payment'))
  execute function tg_friend_host_cancelled();

-- An unsettled friend seat released at the reservation cut-off (103 (e)/(j)):
-- the host is told. Keyed on the release email the sweep sends, so the sweep
-- itself is unchanged.
create or replace function tg_friend_released_tell_host()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_booking uuid; b bookings%rowtype; v_host members%rowtype; v_friend text;
        v_class text; v_tz text; o class_occurrences%rowtype;
begin
  begin
    v_booking := split_part(new.dedupe_key, ':', 2)::uuid;
  exception when others then return null;
  end;
  select * into b from bookings where id = v_booking;
  if b.id is null or b.brought_by_member_id is null then return null; end if;
  select * into v_host from members where id = b.brought_by_member_id and deleted_at is null;
  if v_host.id is null then return null; end if;
  select first_name into v_friend from members where id = b.member_id;
  select * into o from class_occurrences where id = b.occurrence_id;
  select timezone into v_tz from studios where id = o.studio_id;
  v_class := coalesce(o.name, (select name from class_types where id = o.class_type_id), 'the class');
  perform queue_notification(b.studio_id, v_host.id, 'friend_released_host',
    jsonb_build_object('first_name', v_host.first_name, 'friend_first_name', coalesce(v_friend, 'Your friend'),
                       'class_name', v_class,
                       'when', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY') || ', '
                               || fmt_clock_s(o.starts_at, o.studio_id)),
    'friend_released_host:' || b.id);
  return null;
end $$;
revoke execute on function tg_friend_released_tell_host() from public, anon, authenticated;
drop trigger if exists notifications_friend_released on notifications;
create trigger notifications_friend_released
  after insert on notifications
  for each row
  when (new.template_key = 'free_reservation_released')
  execute function tg_friend_released_tell_host();

-- ---- book_first_free: re-issued (20260833760000), the friend flag ----------------
CREATE OR REPLACE FUNCTION public.book_first_free(p_occurrence_id uuid, p_member_id uuid DEFAULT NULL::uuid, p_fee_choice text DEFAULT NULL::text, p_fee_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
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

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_ended'); end if;
  elsif v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published');
  end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned' then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet');
  end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden');
  end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window');
  end if;
  if current_setting('studiior.late_add', true) = '1' then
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
                        payment_source, provisional, confirmed_at)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'booked', 'member', 'comp',
          v_prov, case when v_prov then null else now() end)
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

-- ---- xendit_activate_success_internal: re-issued (20260833800000), 118 (b) -------
CREATE OR REPLACE FUNCTION public.xendit_activate_success_internal(p_purchase_id uuid, p_payment_id text, p_source text DEFAULT 'xendit'::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p xendit_purchases%rowtype; v_ms uuid; v_prior text;
        v_group uuid; v_is_group boolean;
        o product_orders%rowtype; prod products%rowtype;
        v_b bookings%rowtype; v_occ class_occurrences%rowtype; v_free int; v_pay_id uuid;
        gc gift_cards%rowtype; v_code text; v_prov payment_provider; v_src text; v_ref text; v_send timestamptz;
        v_held boolean := false; v_guest uuid; v_attached boolean := false; v_act jsonb;
begin
  select * into p from xendit_purchases where id = p_purchase_id for update;
  if p.id is null then return 'unknown_purchase'; end if;
  if p.status = 'succeeded' then return 'already_succeeded'; end if;
  v_prior := p.status;

  -- A full-credit (Decision 103(f)) completion: the payment row is source credit,
  -- provider manual, no processor reference.
  v_prov := case when p_source = 'credit' then 'manual'::payment_provider else 'xendit'::payment_provider end;
  v_src  := nullif(p_source, 'xendit');
  v_ref  := case when p_source = 'credit' then null else nullif(p_payment_id, '') end;

  if p.booking_id is not null then
    insert into payments (studio_id, member_id, booking_id, kind, amount_cents, currency,
                          status, provider, source, reference, description, paid_at)
    values (p.studio_id, p.member_id, p.booking_id, 'reservation_fee', p.amount_cents, p.currency,
            'succeeded', v_prov, v_src, v_ref, 'Reservation fee', now())
    returning id into v_pay_id;
    select * into v_b from bookings where id = p.booking_id;
    if v_b.status in ('booked', 'pending_payment') then
      perform book_first_free_run(p.booking_id);
    else
      select * into v_occ from class_occurrences where id = v_b.occurrence_id;
      v_free := coalesce(v_occ.capacity, 0) - occurrence_seats_taken(v_occ.id)
                - occurrence_seats_held(v_occ.id);
      if v_occ.id is not null and v_occ.status = 'scheduled'
         and v_occ.starts_at > now() and v_free >= 1 then
        perform restore_reservation_booking(p.booking_id);
      else
        insert into member_credits (studio_id, member_id, amount_cents, currency, reason,
                                    payment_id, booking_id)
        values (p.studio_id, p.member_id, p.amount_cents, p.currency, 'reservation_lost_seat',
                v_pay_id, p.booking_id);
        perform queue_notification(p.studio_id, p.member_id, 'free_reservation_lost_seat',
          jsonb_build_object('fee', fmt_money(p.amount_cents, p.currency),
            'class_name', coalesce(v_occ.name, 'a class'),
            'plans_url', member_portal_url(p.studio_id, '/account/plan')),
          'free_reservation_lost_seat:' || p.booking_id::text);
      end if;
    end if;

  elsif p.gift_card_id is not null then
    -- Decision 110: issue the gift card. Mint the code, record the sale (a real
    -- payment, so it counts in revenue once; linked by gift_card_id). Email the
    -- buyer at once; schedule the recipient for the delivery date (now when none).
    select * into gc from gift_cards where id = p.gift_card_id for update;
    v_code := gift_code(p.studio_id);
    -- Decision 110(a): the composited card image (amount + code over the studio's
    -- card) is served by the member host's next/og route; its path is stored on
    -- the card at issue and carried on gift_card_sent.
    update gift_cards set status = 'active', code = v_code, issued_at = now(),
           card_image_path = '/giftcard/' || gc.id::text || '/' || v_code || '/' || gc.amount_cents::text
     where id = gc.id and status in ('pending', 'active');

    insert into payments (studio_id, member_id, gift_card_id, kind, amount_cents, currency,
                          status, provider, source, reference, description, paid_at)
    values (p.studio_id, p.member_id, gc.id, 'gift_card', p.amount_cents, p.currency,
            'succeeded', v_prov, v_src, v_ref, 'Gift card', now());

    perform queue_notification(p.studio_id, gc.buyer_member_id, 'gift_card_receipt',
      jsonb_build_object('to_email', gc.buyer_email, 'buyer_name', coalesce(gc.buyer_name, 'there'),
        'recipient_name', coalesce(gc.recipient_name, 'your friend'),
        'code', v_code, 'amount', fmt_money(p.amount_cents, p.currency),
        'studio_name', (select name from studios where id = p.studio_id)),
      'gift_card_receipt:' || gc.id::text);

    v_send := case
      when gc.delivery_date is null then now()
      else greatest(now(),
        ((gc.delivery_date::text || ' 08:00')::timestamp
          at time zone (select timezone from studios where id = p.studio_id))) end;
    perform queue_notification(p.studio_id, gc.redeemed_by_member_id, 'gift_card_sent',
      jsonb_build_object('to_email', gc.recipient_email,
        'recipient_name', coalesce(gc.recipient_name, 'there'),
        'buyer_name', coalesce(gc.buyer_name, 'A friend'),
        'code', v_code, 'amount', fmt_money(p.amount_cents, p.currency),
        'message', coalesce(gc.message, ''),
        'message_html', case when coalesce(btrim(gc.message), '') = '' then ''
          else '<p style="font-style:italic;color:#57534e">&ldquo;' || replace(replace(replace(gc.message, '&', '&amp;'), '<', '&lt;'), '>', '&gt;') || '&rdquo;</p>' end,
        'card_image_url', member_portal_url(p.studio_id,
          '/giftcard/' || gc.id::text || '/' || v_code || '/' || gc.amount_cents::text),
        'redeem_url', member_portal_url(p.studio_id, '/account/redeem'),
        'studio_name', (select name from studios where id = p.studio_id)),
      'gift_card_sent:' || gc.id::text, v_send);

  elsif p.private_occurrence_id is not null then
    -- Decision 116: a full-paid private. Record the 'private' payment against the
    -- booker's seat (so Sales buckets it by the occurrence), then confirm the
    -- session at once (commit, flip seats, tell everyone, write the flat pay line).
    insert into payments (studio_id, member_id, booking_id, kind, amount_cents, currency,
                          status, provider, source, reference, description, paid_at,
                          list_price_cents, discount_cents, discount_code_use_id, credit_applied_cents)
    select p.studio_id, p.member_id, (select b.id from bookings b
             where b.occurrence_id = p.private_occurrence_id and b.payment_source = 'private'
             order by b.created_at limit 1),
           'private', p.amount_cents, p.currency, 'succeeded', v_prov, v_src, v_ref,
           'Private session', now(), p.list_price_cents, p.discount_cents, p.discount_code_use_id,
           p.credit_applied_cents
    returning id into v_pay_id;
    select * into v_occ from class_occurrences where id = p.private_occurrence_id;
    if v_occ.status = 'scheduled' and v_occ.starts_at > now() then
      perform private_confirm_run(p.private_occurrence_id);
    else
      -- a late success on a private already released (expired session): the
      -- money is never lost, it lands as account credit (the 103(e) rule).
      insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
      values (p.studio_id, p.member_id, p.amount_cents, p.currency, 'private_refund', v_pay_id);
    end if;

  elsif p.product_order_id is not null then
    select * into o from product_orders where id = p.product_order_id for update;
    select * into prod from products where id = o.product_id for update;

    update product_orders set status = 'paid' where id = o.id and status in ('reserved', 'pending');

    if prod.track_stock then
      update products set stock = stock + o.quantity where id = prod.id;
      insert into stock_movements (studio_id, product_id, delta, reason, order_id)
      values (p.studio_id, prod.id, o.quantity, 'release', o.id);
      update products set stock = stock - o.quantity where id = prod.id;
      insert into stock_movements (studio_id, product_id, delta, reason, order_id)
      values (p.studio_id, prod.id, -o.quantity, 'sale', o.id);
    end if;

    insert into payments (studio_id, member_id, product_order_id, amount_cents, currency,
                          status, provider, source, reference, description, paid_at, credit_applied_cents)
    values (p.studio_id, p.member_id, o.id, p.amount_cents, p.currency, 'succeeded', v_prov,
            v_src, v_ref, prod.name || ' ×' || o.quantity, now(), p.credit_applied_cents);

    perform queue_notification(
      p.studio_id, p.member_id, 'product_order_paid',
      jsonb_build_object('product', prod.name, 'quantity', o.quantity),
      'product_order_paid:' || o.id::text);

  else
    -- Decision 118: a plan bought by somebody without an account. An existing
    -- account with that email (a login, in this studio) gets the plan at once,
    -- unless it is an intro offer, whose eligibility is decided at claim, signed
    -- in. Everyone else's plan is held under the email until they claim it.
    if p.member_id is null and p.buyer_email is not null then
      -- The login's own email must match and be verified (claim requires a
      -- verified email; an unverified sign-up never receives a paid plan).
      -- Decision 118 (b): the buyer's normalised email (Gmail dots and plus-tags
      -- removed) must match exactly ONE verified login at this studio.
      select case when count(*) = 1 then min(m.id::text)::uuid end into v_guest
        from members m
        join auth.users u on u.id = m.user_id
       where m.studio_id = p.studio_id and m.deleted_at is null
         and u.email_confirmed_at is not null
         and normalize_email_key(u.email) = normalize_email_key(p.buyer_email);
      if v_guest is not null and not plan_is_intro_offer(p.plan_id) then
        p.member_id := v_guest;
        update xendit_purchases
           set member_id = v_guest, guest_status = 'claimed', claimed_at = now(), claimed_member_id = v_guest
         where id = p.id;
        -- The buyer's phone fills an empty phone, which runs the free-first
        -- same-person check (members_phone_recheck), as at claim.
        update members set phone = p.buyer_phone
         where id = v_guest and nullif(btrim(coalesce(phone, '')), '') is null;
        v_attached := true;
      else
        insert into payments (studio_id, member_id, amount_cents, currency,
                              status, provider, source, reference, description, paid_at,
                              list_price_cents, promotion_id, discount_cents, discount_code_use_id,
                              credit_applied_cents)
        select p.studio_id, null, p.amount_cents, p.currency, 'succeeded', v_prov,
               v_src, v_ref, mp.name, now(), p.list_price_cents, p.promotion_id, p.discount_cents, p.discount_code_use_id,
               p.credit_applied_cents
          from membership_plans mp where mp.id = p.plan_id
        returning id into v_pay_id;
        update xendit_purchases set guest_status = 'held', guest_payment_id = v_pay_id where id = p.id;
        if v_guest is not null then
          -- Decision 118 (b): an intro offer bought by a verified member is decided
          -- now, through the claim (Decisions 62 and 78). Eligible: attached, one
          -- plan_in_account. Not eligible: refund_pending, the 118 refund path.
          perform claim_guest_purchase_run(p.id, v_guest);
          if exists (select 1 from xendit_purchases where id = p.id and guest_status = 'claimed') then
            perform queue_notification(p.studio_id, v_guest, 'plan_in_account',
              plan_guest_email_payload(p.id), 'plan_in_account:' || p.id::text);
          end if;
        else
          perform queue_notification(p.studio_id, null, 'plan_waiting_claim',
            plan_guest_email_payload(p.id), 'plan_waiting_claim:' || p.id::text);
        end if;
        v_held := true;
      end if;
    end if;

    if not v_held then
      v_act := plan_purchase_activate_run(p.id, p.member_id);
      v_group := nullif(v_act ->> 'group_purchase_id', '')::uuid;
      v_ms := nullif(v_act ->> 'membership_id', '')::uuid;
      if v_group is not null then
        insert into payments (studio_id, member_id, group_purchase_id, amount_cents, currency,
                              status, provider, source, reference, description, paid_at,
                              list_price_cents, promotion_id, discount_cents, discount_code_use_id,
                              credit_applied_cents)
        select p.studio_id, p.member_id, v_group, p.amount_cents, p.currency, 'succeeded', v_prov,
               v_src, v_ref, mp.name, now(), p.list_price_cents, p.promotion_id, p.discount_cents, p.discount_code_use_id,
               p.credit_applied_cents
          from membership_plans mp where mp.id = p.plan_id;
      else
        insert into payments (studio_id, member_id, membership_id, amount_cents, currency,
                              status, provider, source, reference, description, paid_at,
                              list_price_cents, promotion_id, discount_cents, discount_code_use_id,
                              credit_applied_cents)
        select p.studio_id, p.member_id, v_ms, p.amount_cents, p.currency, 'succeeded', v_prov,
               v_src, v_ref, mp.name, now(), p.list_price_cents, p.promotion_id, p.discount_cents, p.discount_code_use_id,
               p.credit_applied_cents
          from membership_plans mp where mp.id = p.plan_id
        returning id into v_pay_id;
        -- Decision 121: one plan_purchased email for a member's own checkout
        -- (online, renewal, 100% code, full credit). The guest /buy flows keep
        -- their own emails (118), so an attached guest purchase sends none.
        if not v_attached and v_ms is not null then
          perform queue_plan_purchased_run(v_pay_id,
            p.renews_membership_id is not null and v_ms = p.renews_membership_id);
        end if;
      end if;
      if v_attached then
        perform queue_notification(p.studio_id, p.member_id, 'plan_in_account',
          plan_guest_email_payload(p.id), 'plan_in_account:' || p.id::text);
      end if;
    end if;
  end if;

  -- ONE consume: a plan/product (and reservation, when not via reserve_free_first)
  -- purchase consumes any reservation/gift credit applied at begin. A gift sale
  -- never carries credit_applied, so this is a no-op there.
  if p.credit_applied_cents > 0 then
    perform consume_reservation_credit(p.studio_id, p.member_id, p.credit_applied_cents);
  end if;

  if v_prior = 'expired' then
    insert into audit_logs (studio_id, action, entity_table, entity_id, after)
    values (p.studio_id, 'xendit.expiry_overridden', 'xendit_purchases', p.id,
            jsonb_build_object('prior_status', v_prior,
                               'payment_id', nullif(p_payment_id, ''),
                               'note', 'paid after local expiry'));
  end if;

  update xendit_purchases
     set status = 'succeeded', xendit_payment_id = nullif(p_payment_id, ''),
         completed_at = now(), failure_reason = null, updated_at = now()
   where id = p_purchase_id;

  return case when v_prior = 'expired' then 'activated_after_expiry' else 'activated' end;
end $function$;

-- ---- claim_guest_purchase_run (new) and claim_waiting_plans_run (re-issued, 20260833710000) ----
-- Decision 118 (b): the claim of ONE held purchase for a member, the body of
-- claim_waiting_plans_run's loop moved here unchanged so the sign-in claim, the
-- webhook and staff "Attach to member" are one path.
create or replace function claim_guest_purchase_run(p_purchase_id uuid, p_member_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare xp xendit_purchases%rowtype; v_act jsonb; v_ms uuid; v_group uuid; v_name text;
        p_studio_id uuid; v_claimed jsonb := '[]'::jsonb;
begin
  select * into xp from xendit_purchases where id = p_purchase_id and guest_status = 'held' for update;
  if xp.id is null then return jsonb_build_object('ok', false, 'reason', 'not_held'); end if;
  p_studio_id := xp.studio_id;
  loop
    select name into v_name from membership_plans where id = xp.plan_id;
    if exists (select 1 from payment_refunds pr where pr.payment_id = xp.guest_payment_id) then
      return jsonb_build_object('ok', false, 'reason', 'refunded', 'plan_name', v_name);
    end if;
    if plan_guest_intro_ok(xp.plan_id, p_member_id) then
      -- Decision 15 makes a lead active when a membership is created; the
      -- member is the caller here, so the guard needs the narrow claim flag.
      perform set_config('studiior.plan_claim', '1', true);
      v_act := plan_purchase_activate_run(xp.id, p_member_id);
      perform set_config('studiior.plan_claim', '', true);
      v_ms := nullif(v_act ->> 'membership_id', '')::uuid;
      v_group := nullif(v_act ->> 'group_purchase_id', '')::uuid;
      update payments set member_id = p_member_id, membership_id = v_ms, group_purchase_id = v_group
       where id = xp.guest_payment_id;
      update xendit_purchases
         set member_id = p_member_id, guest_status = 'claimed', claimed_at = now(),
             claimed_member_id = p_member_id, updated_at = now()
       where id = xp.id;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (p_studio_id, auth.uid(), 'plan.guest_claimed', 'xendit_purchases', xp.id,
              jsonb_build_object('member_id', p_member_id, 'plan_id', xp.plan_id,
                                 'membership_id', v_ms, 'group_purchase_id', v_group));
      v_claimed := v_claimed || jsonb_build_object('purchase_id', xp.id, 'plan_name', v_name);
    else
      update xendit_purchases set guest_status = 'refund_pending', claimed_member_id = p_member_id,
             updated_at = now()
       where id = xp.id;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (p_studio_id, auth.uid(), 'plan.guest_intro_refused', 'xendit_purchases', xp.id,
              jsonb_build_object('member_id', p_member_id, 'plan_id', xp.plan_id));
    end if;
    exit;
  end loop;
  return jsonb_build_object('ok', true, 'plan_name', v_name,
    'claimed', exists (select 1 from xendit_purchases where id = p_purchase_id and guest_status = 'claimed'));
end $$;
revoke execute on function claim_guest_purchase_run(uuid, uuid) from public, anon, authenticated;
grant  execute on function claim_guest_purchase_run(uuid, uuid) to service_role;

create or replace function claim_waiting_plans_run(p_member_id uuid, p_studio_id uuid, p_email text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare xp xendit_purchases%rowtype; v_claimed jsonb := '[]'::jsonb; v_refunds jsonb := '[]'::jsonb;
        v_act jsonb; v_ms uuid; v_group uuid; v_phone text; v_name text; v_one jsonb;
begin
  if p_email is null then return jsonb_build_object('claimed', v_claimed, 'refunds', v_refunds); end if;
  for xp in
    select * from xendit_purchases
     where studio_id = p_studio_id and guest_status = 'held' and lower(buyer_email) = lower(p_email)
     order by completed_at nulls last, created_at
     for update
  loop
    v_one := claim_guest_purchase_run(xp.id, p_member_id);
    if coalesce((v_one ->> 'claimed')::boolean, false) then
      v_claimed := v_claimed || jsonb_build_object('purchase_id', xp.id, 'plan_name', v_one ->> 'plan_name');
    end if;
    v_phone := coalesce(v_phone, xp.buyer_phone);
  end loop;

  -- Every intro offer still waiting for its refund for this buyer (this claim's,
  -- and one whose earlier refund did not go through).
  select coalesce(jsonb_agg(jsonb_build_object(
           'purchase_id', x.id, 'payment_id', x.guest_payment_id,
           'xendit_payment_id', x.xendit_payment_id, 'amount_cents', x.amount_cents,
           'currency', x.currency, 'plan_name', mp.name) order by x.created_at), '[]'::jsonb)
    into v_refunds
    from xendit_purchases x join membership_plans mp on mp.id = x.plan_id
   where x.studio_id = p_studio_id and x.guest_status = 'refund_pending'
     and lower(x.buyer_email) = lower(p_email);

  if v_phone is not null then
    update members set phone = v_phone
     where id = p_member_id and nullif(btrim(coalesce(phone, '')), '') is null;
  end if;

  return jsonb_build_object('claimed', v_claimed, 'refunds', v_refunds);
end $$;

-- ---- 118 (b): plan_buy_begin re-issued (20260833740000) with account_exists ----
create table if not exists buy_account_checks (
  id bigserial primary key,
  studio_id uuid not null,
  email text not null,
  at timestamptz not null default now()
);
create index if not exists buy_account_checks_recent on buy_account_checks (studio_id, at);
alter table buy_account_checks enable row level security;
revoke all on buy_account_checks from anon, authenticated;
drop function if exists plan_buy_begin(uuid, uuid, text, text, text, text, boolean);
create function plan_buy_begin(
  p_studio_id uuid, p_plan_id uuid,
  p_buyer_name text default null, p_buyer_email text default null, p_buyer_phone text default null,
  p_code text default null, p_preview boolean default false
) returns table(purchase_id uuid, amount_cents int, currency char(3),
                secret_key_ciphertext text, test_mode boolean, apple_pay_verified boolean, plan_name text,
                list_cents int, discount_cents int, code_applied boolean, code text, code_message text,
                account_exists boolean)
language plpgsql security definer set search_path = public as $$
declare mp membership_plans%rowtype; ss studio_settings%rowtype; v_country text;
        v_email text; v_name text; v_phone text; v_pr jsonb; v_price int; v_promo uuid;
        v_list int; v_disc int; v_id uuid; v_use uuid; v_has_code boolean; v_acct boolean;
begin
  if not exists (select 1 from studios where id = p_studio_id and status = 'active') then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;
  if not exists (select 1 from studio_payment_providers where studio_id = p_studio_id and provider = 'xendit') then
    raise exception 'this studio is not set up to take online payments' using errcode = 'PT409';
  end if;
  select * into mp from membership_plans where id = p_plan_id and studio_id = p_studio_id;
  if mp.id is null or mp.status <> 'active' or mp.visibility <> 'public'
     or mp.type not in ('class_pack', 'drop_in', 'trial', 'recurring', 'group') then
    raise exception 'that plan is not on sale' using errcode = 'PT404';
  end if;
  select * into ss from studio_settings where studio_id = p_studio_id;
  if mp.max_active_members is not null and coalesce(ss.seat_caps_enabled, false)
     and plan_seats_taken(mp.id) >= mp.max_active_members then
    raise exception '% is full.', mp.name using errcode = 'PT409';
  end if;

  v_name := nullif(btrim(coalesce(p_buyer_name, '')), '');
  v_email := lower(nullif(btrim(coalesce(p_buyer_email, '')), ''));
  v_has_code := nullif(btrim(coalesce(p_code, '')), '') is not null;

  if not coalesce(p_preview, false) then
    if v_name is null or length(v_name) > 120 then
      raise exception 'a name is needed' using errcode = 'PT422';
    end if;
    if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 254 then
      raise exception 'an email address is needed' using errcode = 'PT422';
    end if;
    select country into v_country from studios where id = p_studio_id;
    v_phone := normalise_phone(p_buyer_phone, v_country);
    if nullif(btrim(coalesce(v_phone, '')), '') is null
       or (v_country = 'PH' and v_phone !~ '^\+639[0-9]{9}$')
       or (coalesce(v_country,'') <> 'PH'
           and length(regexp_replace(coalesce(v_phone,''), '[^0-9]', '', 'g')) not between 7 and 15) then
      raise exception 'that does not look like a mobile number' using errcode = 'PT422';
    end if;

    if (select count(*) from xendit_purchases xp where xp.studio_id = p_studio_id
          and xp.buyer_email is not null and xp.created_at > now() - interval '1 minute') >= 10 then
      raise exception 'too many right now, try again in a minute' using errcode = 'PT429';
    end if;
    if (select count(*) from xendit_purchases xp where xp.studio_id = p_studio_id
          and lower(xp.buyer_email) = v_email and xp.created_at > now() - interval '1 minute') >= 3 then
      raise exception 'too many right now, try again in a minute' using errcode = 'PT429';
    end if;
  elsif v_email is not null and (v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 254) then
    v_email := null;
  end if;

  -- Decision 118 (b): on the preview, say whether this email already has an
  -- account here, so /buy can offer a log in. Rate limited (10 an email and 60 a
  -- studio in 10 minutes); over the limit it says nothing.
  if coalesce(p_preview, false) and v_email is not null then
    if (select count(*) from buy_account_checks c where c.studio_id = p_studio_id
          and c.at > now() - interval '10 minutes') < 60
       and (select count(*) from buy_account_checks c where c.studio_id = p_studio_id
          and c.email = v_email and c.at > now() - interval '10 minutes') < 10 then
      insert into buy_account_checks (studio_id, email) values (p_studio_id, v_email);
      v_acct := exists (select 1 from members m where m.studio_id = p_studio_id and m.deleted_at is null
                          and normalize_email_key(m.email) = normalize_email_key(v_email));
    end if;
  end if;

  -- Decision 117: the price is fixed now, from the promotion in force.
  -- Decision 120: with a code, the lower of the sale and the code price.
  if v_has_code then
    v_pr := discount_code_price_run(p_plan_id, p_code, null, v_email, now());
    if not coalesce((v_pr ->> 'code_ok')::boolean, false) then
      if coalesce(p_preview, false) then
        return query select null::uuid, (v_pr ->> 'price_cents')::int, mp.currency, null::text, null::boolean,
                            null::boolean, mp.name, (v_pr ->> 'list_cents')::int,
                            (v_pr ->> 'discount_cents')::int, false, null::text, v_pr ->> 'code_message', v_acct;
        return;
      end if;
      raise exception '%', v_pr ->> 'code_message' using errcode = 'PT460';
    end if;
  else
    v_pr := plan_price_now_run(p_plan_id, now());
  end if;
  v_price := (v_pr ->> 'price_cents')::int;
  v_promo := nullif(v_pr ->> 'promotion_id', '')::uuid;
  v_list  := case when v_promo is not null then (v_pr ->> 'list_cents')::int end;
  v_disc  := case when v_promo is not null then (v_pr ->> 'discount_cents')::int end;
  if coalesce((v_pr ->> 'code_applied')::boolean, false) then
    v_list := (v_pr ->> 'list_cents')::int;
    v_disc := (v_pr ->> 'discount_cents')::int;
  end if;

  if coalesce(p_preview, false) then
    return query select null::uuid, v_price, mp.currency, null::text, null::boolean, null::boolean, mp.name,
                        (v_pr ->> 'list_cents')::int, coalesce(v_disc, 0),
                        coalesce((v_pr ->> 'code_applied')::boolean, false), v_pr ->> 'code',
                        v_pr ->> 'code_message', v_acct;
    return;
  end if;

  if coalesce((v_pr ->> 'code_applied')::boolean, false) then
    v_use := discount_code_hold_run(p_studio_id, (v_pr ->> 'code_id')::uuid, (v_pr ->> 'batch_id')::uuid,
               null, v_email, p_plan_id, null, v_list, v_disc);
  end if;

  insert into xendit_purchases (studio_id, member_id, plan_id, amount_cents, currency,
                                list_price_cents, promotion_id, discount_cents,
                                buyer_email, buyer_name, buyer_phone, discount_code_use_id)
  values (p_studio_id, null, p_plan_id, v_price, mp.currency, v_list, v_promo, v_disc,
          v_email, v_name, v_phone, v_use)
  returning id into v_id;
  update discount_code_uses set purchase_id = v_id where id = v_use;

  -- Decision 120(a): a code that brings the price to 0 needs no checkout. The
  -- purchase completes through the full-credit path; a guest's plan is held for
  -- claim exactly as a paid one (Decision 118).
  if v_price = 0 then
    perform xendit_activate_success_internal(v_id, null, 'credit');
  end if;

  return query
    select v_id, v_price, mp.currency, spp.secret_key_ciphertext, spp.test_mode,
           coalesce(ss.gift_apple_pay_verified, false), mp.name,
           (v_pr ->> 'list_cents')::int, coalesce(v_disc, 0),
           coalesce((v_pr ->> 'code_applied')::boolean, false), v_pr ->> 'code', v_pr ->> 'code_message',
           null::boolean
      from studio_payment_providers spp
     where spp.studio_id = p_studio_id and spp.provider = 'xendit';
end $$;
revoke execute on function plan_buy_begin(uuid, uuid, text, text, text, text, boolean) from public;
grant  execute on function plan_buy_begin(uuid, uuid, text, text, text, text, boolean) to anon, authenticated, service_role;

-- ---- 118 (b): staff "Attach to member" (manager-up) ----------------------------
create or replace function staff_attach_guest_purchase(p_purchase_id uuid, p_member_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare xp xendit_purchases%rowtype; m members%rowtype; v jsonb;
begin
  select * into xp from xendit_purchases where id = p_purchase_id;
  if xp.id is null then raise exception 'no such purchase' using errcode = 'PT404'; end if;
  if not (coalesce(is_manager_up(xp.studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers attach a purchase' using errcode = 'PT403';
  end if;
  select * into m from members where id = p_member_id and studio_id = xp.studio_id and deleted_at is null;
  if m.id is null then raise exception 'no such member here' using errcode = 'PT404'; end if;
  if xp.guest_status is distinct from 'held' then
    return jsonb_build_object('ok', false, 'reason', 'not_waiting',
      'message', 'This purchase is not waiting for an account any more.');
  end if;
  v := claim_guest_purchase_run(p_purchase_id, p_member_id);
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (xp.studio_id, auth.uid(), 'plan.guest_attached_by_staff', 'xendit_purchases', xp.id,
          jsonb_build_object('buyer_email', xp.buyer_email),
          jsonb_build_object('member_id', p_member_id, 'claimed', v -> 'claimed'));
  if coalesce((v ->> 'claimed')::boolean, false) then
    perform queue_notification(xp.studio_id, p_member_id, 'plan_in_account',
      plan_guest_email_payload(xp.id), 'plan_in_account:' || xp.id::text);
    return jsonb_build_object('ok', true, 'claimed', true,
      'message', 'Attached to ' || m.first_name || '. Their ' || coalesce(v ->> 'plan_name', 'plan') || ' is in their account.');
  end if;
  return jsonb_build_object('ok', true, 'claimed', false,
    'message', m.first_name || ' has had the intro offer, so it was not attached. Refund it from this page.');
end $$;
revoke execute on function staff_attach_guest_purchase(uuid, uuid) from public, anon;
grant  execute on function staff_attach_guest_purchase(uuid, uuid) to authenticated, service_role;

-- ---- tg_public_schedule_bust: re-issued (20260833840000), 123 (a) ---------------
create or replace function tg_public_schedule_bust()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_studio uuid;
begin
  if tg_op = 'DELETE' then v_studio := old.studio_id; else v_studio := new.studio_id; end if;
  -- Decision 123 (a): the old copy stays readable; the studio is only marked,
  -- and the 10-second job swaps the new copy in one step. A change never makes
  -- a visitor build the schedule cold.
  insert into public_schedule_dirty (slug)
  select s.slug from studios s where s.id = v_studio
  on conflict (slug) do update set marked_at = now();
  return null;
end $$;

-- =============================================================================
-- DECISION 35 (c): attendance can be corrected for reconciliation
-- =============================================================================

-- A correction to a class whose pay period is closed is recorded on that
-- period's history. It never reopens the period and never changes pay.
create or replace function attendance_correction_history_run(
  p_booking_id uuid, p_from text, p_to text, p_reason text)
returns uuid
language plpgsql security definer set search_path = public as $$
declare b bookings%rowtype; o class_occurrences%rowtype; v_period uuid; v_member text;
        v_class text; v_who text; v_line text; v_id uuid;
begin
  select * into b from bookings where id = p_booking_id;
  select * into o from class_occurrences where id = b.occurrence_id;
  select r.period_id into v_period
    from instructor_pay_records r join pay_periods pp on pp.id = r.period_id
   where r.occurrence_id = o.id and r.type = 'class' and pp.status = 'closed'
   order by r.created_at limit 1;
  if v_period is null then return null; end if;
  select trim(coalesce(first_name, '') || ' ' || coalesce(last_name, '')) into v_member from members where id = b.member_id;
  v_class := coalesce(o.name, (select name from class_types where id = o.class_type_id), 'a class')
             || ' ' || to_char(o.starts_at at time zone (select timezone from studios where id = o.studio_id), 'FMDy FMDD FMMon');
  select split_part(coalesce(full_name, ''), ' ', 1) into v_who from profiles where id = auth.uid();
  v_line := 'Attendance corrected after close: ' || coalesce(nullif(v_member, ''), 'a member') || ', ' || v_class
            || ', ' || p_from || ' to ' || p_to || ', ' || coalesce(p_reason, 'no reason given')
            || ', ' || coalesce(nullif(v_who, ''), 'the studio');
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (b.studio_id, auth.uid(), 'pay_period.attendance_corrected', 'pay_periods', v_period,
          jsonb_build_object('line', v_line, 'booking_id', b.id, 'member_id', b.member_id,
                             'occurrence_id', o.id, 'from', p_from, 'to', p_to, 'reason', p_reason))
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function attendance_correction_history_run(uuid, text, text, text) from public, anon, authenticated;
grant  execute on function attendance_correction_history_run(uuid, text, text, text) to service_role;

-- The closed period's history, for the staff period page (audit_logs is owner-only).
create or replace function pay_period_history(p_period_id uuid)
returns table(at timestamptz, line text)
language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from pay_periods where id = p_period_id;
  if v_studio is null then raise exception 'no such period' using errcode = 'PT404'; end if;
  if not (coalesce(is_manager_up(v_studio), false) or is_service_context()) then
    raise exception 'only owners and managers read pay history' using errcode = 'PT403';
  end if;
  return query
    select a.created_at, a.after ->> 'line'
      from audit_logs a
     where a.entity_table = 'pay_periods' and a.entity_id = p_period_id
       and a.action = 'pay_period.attendance_corrected'
     order by a.created_at;
end $$;
revoke execute on function pay_period_history(uuid) from public, anon;
grant  execute on function pay_period_history(uuid) to authenticated, service_role;

-- ---- staff_mark_no_show: re-issued (20260833690000), 35 (c) --------------------
create or replace function staff_mark_no_show(p_booking_id uuid, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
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
end $$;

-- ---- staff_mark_attended: re-issued (20260833640000), 35 (c) -------------------
create or replace function staff_mark_attended(p_booking_id uuid, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  b bookings%rowtype; o class_occurrences%rowtype;
  v_final boolean; v_coach boolean; v_desk boolean; v_mgr boolean;
  v_voided int := 0; v_ci boolean := false; v_strike boolean := false;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_prev text;
  v_hist uuid;
begin
  select * into b from bookings where id = p_booking_id for update;
  if not found then raise exception 'no such booking' using errcode = 'PT404'; end if;
  select * into o from class_occurrences where id = b.occurrence_id;

  v_desk  := coalesce(is_desk_up(b.studio_id), false);
  v_mgr   := coalesce(is_manager_up(b.studio_id), false);
  v_coach := o.instructor_id is not null and coalesce(is_this_instructor(o.instructor_id), false);
  v_final := o.attendance_finalised_at is not null;

  if b.status not in ('booked', 'no_show') then
    raise exception 'only a booked or no-show booking can be marked attended' using errcode = 'PT409';
  end if;
  if b.status = 'booked' and o.starts_at > now() then
    raise exception 'the class has not started yet' using errcode = 'PT409';
  end if;
  if b.status = 'booked' and v_final then
    raise exception 'the day is finalised; this booking is not booked any more' using errcode = 'PT409';
  end if;

  if v_final then
    if not v_mgr and not is_service_context() then
      raise exception 'only owners and managers correct a finalised day' using errcode = 'PT403';
    end if;
    if v_reason is null then
      raise exception 'say why this member is being marked attended' using errcode = 'PT400';
    end if;
  elsif not (v_desk or v_coach or is_service_context()) then
    raise exception 'only staff or the class''s instructor mark attendance' using errcode = 'PT403';
  end if;

  v_prev := b.status::text;

  -- The visit itself, at the class start, if there is none yet.
  if not exists (select 1 from check_ins where booking_id = b.id) then
    insert into check_ins (studio_id, booking_id, member_id, occurrence_id, checked_in_at,
                           method, checked_in_by)
    values (b.studio_id, b.id, b.member_id, o.id, o.starts_at,
            (case when v_coach and not v_desk then 'instructor' else 'staff' end)::checkin_method,
            auth.uid());
    v_ci := true;
  end if;

  -- Decision 35 (c): a reservation credit taken back by an attendance
  -- correction comes back (the trigger below finds the row and writes nothing).
  update member_credits set voided_at = null, void_reason = null
   where booking_id = b.id and reason = 'reservation_credit'
     and void_reason = 'attendance_corrected' and coalesce(used_cents, 0) = 0;

  update bookings set status = 'attended', updated_at = now() where id = b.id;

  if v_prev = 'no_show' then
    update member_infractions
       set status = 'voided', voided_at = now(), voided_by = auth.uid(),
           voided_reason = coalesce(v_reason, 'Marked attended')
     where booking_id = b.id and status = 'active';
    get diagnostics v_voided = row_count;

    -- The desk-pay strike, only if this no-show caused it and nothing else would.
    if b.payment_source = 'drop_in'
       and exists (select 1 from members m where m.id = b.member_id
                    and m.desk_pay_blocked_at is not null and m.desk_pay_blocked_reason = 'no_show')
       and not exists (
         select 1 from bookings x
          where x.member_id = b.member_id and x.id <> b.id
            and x.status in ('no_show', 'late_cancelled')
            and x.payment_source = 'drop_in'
            and not exists (select 1 from payments p where p.booking_id = x.id
                             and p.status in ('succeeded', 'partially_refunded'))) then
      perform set_config('studiior.desk_pay_system', '1', true);
      update members set desk_pay_blocked_at = null, desk_pay_blocked_reason = null, updated_at = now()
       where id = b.member_id;
      perform set_config('studiior.desk_pay_system', '', true);
      v_strike := true;
    end if;

    -- Pay does not move (a no-show seat was already paid under 75(j)); the
    -- true-up is idempotent and manager/service only, so it runs only there.
    if v_mgr or is_service_context() then
      perform finalise_pay_true_up(o.id);
    end if;
  end if;

  if v_final then
    v_hist := attendance_correction_history_run(b.id, v_prev, 'attended', v_reason);
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (b.studio_id, auth.uid(), 'booking.marked_attended', 'bookings', b.id,
          jsonb_build_object('status', v_prev),
          jsonb_build_object('status', 'attended', 'reason', v_reason, 'finalised', v_final,
                             'by', case when v_coach and not v_desk then 'instructor' else 'staff' end,
                             'check_in_written', v_ci, 'infractions_voided', v_voided,
                             'desk_pay_restored', v_strike));

  return jsonb_build_object('ok', true, 'from', v_prev, 'infractions_voided', v_voided,
                            'desk_pay_restored', v_strike, 'check_in_written', v_ci,
                            -- member_suspension is desk-up guarded; a coach gets null.
                            'suspension', case when v_desk or is_service_context()
                                               then member_suspension(b.member_id) end);
end $$;

-- ---- pay_statement: re-issued (20260833630000), 75 (m) occurrence_id -----------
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

-- ---- sales_history: re-issued (20260833710000), 49 (a) --------------------------
create or replace function sales_history(
  p_studio_id uuid, p_from date, p_to date,
  p_plan_id uuid default null, p_status text default null
) returns table (
  membership_id uuid, member_id uuid, member_name text,
  plan_id uuid, plan_name text, plan_type text,
  amount_cents int, currency char(3), payment_source text,
  bought_on timestamptz, starts_on date, expires_on date, sale_status text,
  is_renewal boolean,
  discount_cents int, discount_pct int
)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare v_tz text; v_today date; v_f0 timestamptz; v_t1 timestamptz;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'sales are for owners and managers' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios s where s.id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;
  select day_start into v_f0 from studio_day_bounds(p_studio_id, p_from);
  select day_start into v_t1 from studio_day_bounds(p_studio_id, p_to + 1);

  return query
  with pay as (
    select distinct on (p.membership_id)
           p.membership_id, p.amount_cents, p.currency, p.provider, p.method, p.status as pstatus,
           p.discount_cents, p.promotion_id,
           coalesce(p.paid_at, p.created_at) as paid_ts
      from payments p
     where p.studio_id = p_studio_id and p.membership_id is not null
     order by p.membership_id, coalesce(p.paid_at, p.created_at) desc
  )
  select ms.id, ms.member_id,
         (m.first_name || ' ' || m.last_name) as member_name,
         ms.plan_id, mp.name, mp.type::text,
         coalesce(pay.amount_cents, ms.price_cents) as amount_cents,
         ms.currency,
         coalesce(
           case when pay.provider = 'stripe' then 'Card (Stripe)'
                when pay.provider = 'xendit' then 'Card (Xendit)'
                when pay.method = 'gcash' then 'GCash'
                when pay.method = 'bank_transfer' then 'Bank transfer'
                when pay.method = 'card_terminal' then 'Card (terminal)'
                when pay.method = 'cash' then 'Cash'
                when pay.method = 'other' then 'Other'
                when pay.membership_id is not null then 'Recorded'
           end, 'Unpaid') as payment_source,
         coalesce(pay.paid_ts, ms.created_at) as bought_on,
         ms.starts_on, ms.expires_on,
         (case
            when pay.pstatus = 'refunded' then 'refunded'
            when ms.status = 'frozen' then 'frozen'
            when pay.membership_id is null or pay.pstatus = 'pending' then 'unpaid'
            when ms.status in ('cancelled', 'expired') then 'expired'
            when (case when mp.type = 'recurring' then coalesce(ms.renews_on, ms.expires_on) else ms.expires_on end)
                 between v_today and v_today + 2 then 'expiring'
            else 'active'
          end) as sale_status,
         (select count(*) from payments p2
           where p2.membership_id = ms.id
             and p2.status in ('succeeded', 'partially_refunded')) > 1 as is_renewal,
         pay.discount_cents,
         (select pp.pct from plan_promotions pp where pp.id = pay.promotion_id) as discount_pct
    from memberships ms
    join members m on m.id = ms.member_id
    join membership_plans mp on mp.id = ms.plan_id
    left join pay on pay.membership_id = ms.id
   where ms.studio_id = p_studio_id
     and not coalesce(ms.complimentary, false)
     and coalesce(pay.paid_ts, ms.created_at) >= v_f0
     and coalesce(pay.paid_ts, ms.created_at) <  v_t1
     and (p_plan_id is null or ms.plan_id = p_plan_id)
     and (p_status  is null or p_status = (case
            when pay.pstatus = 'refunded' then 'refunded'
            when ms.status = 'frozen' then 'frozen'
            when pay.membership_id is null or pay.pstatus = 'pending' then 'unpaid'
            when ms.status in ('cancelled', 'expired') then 'expired'
            when (case when mp.type = 'recurring' then coalesce(ms.renews_on, ms.expires_on) else ms.expires_on end)
                 between v_today and v_today + 2 then 'expiring'
            else 'active' end))

  union all

  select null::uuid, p.member_id,
         coalesce(m.first_name || ' ' || m.last_name, 'Walk-in') as member_name,
         null::uuid, (pr.name || ' ×' || po.quantity) as plan_name, 'merch' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               when p.method = 'gcash' then 'GCash'
               when p.method = 'bank_transfer' then 'Bank transfer'
               when p.method = 'card_terminal' then 'Card (terminal)'
               when p.method = 'cash' then 'Cash'
               when p.method = 'other' then 'Other'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    join product_orders po on po.id = p.product_order_id
    join products pr on pr.id = po.product_id
    left join members m on m.id = p.member_id
   where p.studio_id = p_studio_id and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  select null::uuid, p.member_id,
         coalesce(m.first_name || ' ' || m.last_name, 'Walk-in') as member_name,
         null::uuid, ('Reservation · ' || coalesce(o.name, 'a class')) as plan_name,
         'reservation_fee' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               when p.method = 'gcash' then 'GCash'
               when p.method = 'card_terminal' then 'Card (terminal)'
               when p.method = 'cash' then 'Cash'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    left join bookings b on b.id = p.booking_id
    left join class_occurrences o on o.id = b.occurrence_id
    left join members m on m.id = p.member_id
   where p.studio_id = p_studio_id and p.kind = 'reservation_fee'
     and coalesce(p.method, '') <> 'reservation_credit'
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  -- Decision 110: a gift card SALE (real cash; counted once, here). plan_type
  -- 'gift'; no membership, never a renewal. The redemption is NOT a sale.
  select null::uuid, p.member_id,
         coalesce(gc.buyer_name, 'Gift purchase') as member_name,
         null::uuid, ('Gift card · ' || coalesce(gc.recipient_name, gc.recipient_email, 'a friend')) as plan_name,
         'gift' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    join gift_cards gc on gc.id = p.gift_card_id
   where p.studio_id = p_studio_id and p.gift_card_id is not null
     and coalesce(p.source, '') <> 'credit'
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  -- Decision 116: a private session sale (the booker's 'private' payment, cash
  -- or card; a source-credit rebook is not a sale). plan_type 'private'.
  select null::uuid, p.member_id,
         coalesce(m.first_name || ' ' || m.last_name, 'Walk-in') as member_name,
         null::uuid, ('Private · ' || coalesce(pst.name, 'session')) as plan_name,
         'private' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               when p.method = 'gcash' then 'GCash'
               when p.method = 'bank_transfer' then 'Bank transfer'
               when p.method = 'card_terminal' then 'Card (terminal)'
               when p.method = 'cash' then 'Cash'
               when p.method = 'other' then 'Other'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         (o.starts_at at time zone v_tz)::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    join bookings b on b.id = p.booking_id
    join class_occurrences o on o.id = b.occurrence_id
    left join private_session_types pst on pst.id = o.private_type_id
    left join members m on m.id = p.member_id
   where p.studio_id = p_studio_id and p.kind = 'private'
     and coalesce(p.source, '') <> 'credit'
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  -- Decision 118: a plan bought without an account and not yet claimed. Shown
  -- the day it was paid, marked waiting for account; once claimed the payment
  -- carries the membership and the first arm shows it instead.
  select null::uuid, null::uuid,
         coalesce(xp.buyer_name, xp.buyer_email) as member_name,
         mp.id, mp.name, mp.type::text,
         p.amount_cents, p.currency,
         'Card (Xendit)'::text as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'waiting_account' end) as sale_status,
         false as is_renewal, p.discount_cents,
         (select pp.pct from plan_promotions pp where pp.id = p.promotion_id) as discount_pct
    from xendit_purchases xp
    join payments p on p.id = xp.guest_payment_id
    join membership_plans mp on mp.id = xp.plan_id
   where xp.studio_id = p_studio_id and xp.claimed_at is null
     and p.membership_id is null and p.group_purchase_id is null
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and (p_plan_id is null or mp.id = p_plan_id)
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'waiting_account' end))

  order by bought_on desc;
end $$;

-- ---- member_plan_overview: re-issued (20260833440000), 49 (a) ------------------
create or replace function member_plan_overview(p_studio_id uuid)
returns table (
  id uuid, first_name text, last_name text, email text, status text,
  lifetime_visits int, last_visit_at timestamptz,
  health_band text, health_reason text, user_id uuid,
  membership_id uuid, current_plan_name text, plan_type text,
  membership_status text, expires_on date, credits_remaining int,
  had_free_class boolean, has_ever_paid boolean, plan_state text,
  complimentary boolean, free_stage text, has_unpaid_booking boolean,
  joined_on date, desk_pay_blocked boolean, reservation_credit_cents int,
  reservation_fee_waived boolean
)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare v_tz text; v_today date;
  v_cutover constant timestamptz := '2026-11-09 00:00:00+00';
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s members' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios s where s.id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  return query
  with mem as (
    select m.id, m.first_name, m.last_name, m.email, m.status::text as status,
           m.lifetime_visits, m.last_visit_at,
           m.health_band::text as health_band, m.health_reason, m.user_id,
           m.joined_on, m.desk_pay_blocked_at, m.reservation_fee_waived_at
      from members m
     where m.studio_id = p_studio_id and m.status <> 'archived'
       and m.deleted_at is null
  ),
  live as (
    select distinct on (ms.member_id)
           ms.member_id, ms.id as membership_id, ms.status as ms_status,
           ms.expires_on, ms.credits_remaining, mp.name as plan_name, mp.type as plan_type,
           ms.renews_on,
           ms.complimentary,
           (ms.status in ('active','trialing','past_due','frozen')
            and (mp.type = 'recurring'
                 or coalesce(ms.credits_remaining,0) > 0)
            and (ms.expires_on is null or ms.expires_on >= v_today)) as usable
      from memberships ms
      join membership_plans mp on mp.id = ms.plan_id
     where ms.studio_id = p_studio_id and ms.status <> 'cancelled'
     order by ms.member_id,
              (ms.status in ('active','trialing','past_due','frozen')) desc,
              ms.expires_on desc nulls first, ms.created_at desc
  ),
  paid as (
    select distinct member_id from payments
     where studio_id = p_studio_id and status in ('succeeded','partially_refunded')
  ),
  freebie as (
    select distinct guest_member_id as member_id from guest_passes
     where studio_id = p_studio_id
  ),
  comp as (
    select b.member_id,
           bool_or(b.status = 'attended') as any_attended,
           bool_or(b.status = 'booked')   as any_booked,
           bool_or(b.status = 'no_show')  as any_no_show,
           bool_or(b.status = 'late_cancelled'
                   and b.cancelled_at >= v_cutover) as any_late_cancel,
           max(o.starts_at) filter (where b.status = 'no_show') as last_no_show_at
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id
       and b.payment_source = 'comp'
       and b.status in ('booked','attended','no_show','late_cancelled')
     group by b.member_id
  ),
  unpaid as (
    select distinct b.member_id
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id
       and b.payment_source = 'drop_in'
       and b.status in ('booked','pending_payment')
       and o.starts_at > now()
       and not exists (select 1 from payments p
                        where p.booking_id = b.id
                          and p.status in ('succeeded','partially_refunded'))
  ),
  rescred as (
    select member_id, sum(amount_cents - used_cents)::int as cents
      from member_credits
     where studio_id = p_studio_id and voided_at is null and amount_cents > used_cents
     group by member_id
  )
  select mem.id, mem.first_name, mem.last_name, mem.email, mem.status,
         mem.lifetime_visits, mem.last_visit_at, mem.health_band, mem.health_reason, mem.user_id,
         live.membership_id, live.plan_name, live.plan_type::text,
         live.ms_status::text, live.expires_on, live.credits_remaining,
         (freebie.member_id is not null) as had_free_class,
         (paid.member_id is not null) as has_ever_paid,
         case
           when coalesce(live.usable, false) then
             case when (case when live.plan_type = 'recurring' then coalesce(live.renews_on, live.expires_on)
                             else live.expires_on end) between v_today and v_today + 2
                  then 'expiring' else 'on_plan' end
           when paid.member_id is not null then 'expired'
           when freebie.member_id is not null then 'free_only'
           else 'none'
         end as plan_state,
         coalesce(live.complimentary, false) as complimentary,
         case
           when comp.any_attended then 'taken'
           when comp.any_booked   then 'booked'
           when comp.any_no_show
                and not exists (
                  select 1 from bookings b2
                  join class_occurrences o2 on o2.id = b2.occurrence_id
                  where b2.member_id = mem.id and b2.studio_id = p_studio_id
                    and b2.status not in ('cancelled','late_cancelled')
                    and o2.starts_at > comp.last_no_show_at
                ) then 'missed'
           when comp.any_late_cancel then 'late_cancel'
           else null
         end as free_stage,
         (unpaid.member_id is not null) as has_unpaid_booking,
         mem.joined_on,
         (mem.desk_pay_blocked_at is not null) as desk_pay_blocked,
         coalesce(rescred.cents, 0) as reservation_credit_cents,
         (mem.reservation_fee_waived_at is not null) as reservation_fee_waived
    from mem
    left join live    on live.member_id = mem.id
    left join paid    on paid.member_id = mem.id
    left join freebie on freebie.member_id = mem.id
    left join comp    on comp.member_id = mem.id
    left join unpaid  on unpaid.member_id = mem.id
    left join rescred on rescred.member_id = mem.id;
end $$;

-- ---- member_activity: re-issued (20260833840000), 90 (a) rows ------------------
CREATE OR REPLACE FUNCTION public.member_activity(p_member_id uuid, p_from date, p_to date)
 RETURNS TABLE(at timestamp with time zone, kind text, title text, detail text, credit_delta integer, balance_after integer, amount_cents integer, currency text, occurrence_id uuid, booking_id uuid, membership_id uuid, plan_name text, due_cents integer, is_free_first boolean, occurrence_start timestamp with time zone, instructor_first text, credits_left_after integer, payment_method text, recorded_by_name text, plan_classes integer, plan_valid_to date, unused_credits integer, payment_source text, is_paid boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_studio uuid; v_is_staff boolean; v_owns boolean;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  v_owns := exists (select 1 from members m where m.id = p_member_id and m.user_id = auth.uid());
  v_is_staff := coalesce(is_desk_up(v_studio), false) or is_service_context();
  if not (v_owns or v_is_staff) then
    raise exception 'that is not your statement' using errcode = 'PT403';
  end if;

  return query
  with led as (
    select cl.id, cl.delta, cl.reason::text as reason, cl.booking_id, cl.membership_id,
           cl.created_at,
           (sum(cl.delta) over (order by cl.created_at, cl.id))::int as bal,
           (sum(cl.delta) over (partition by cl.membership_id order by cl.created_at, cl.id))::int as membership_bal
      from credit_ledger cl
     where cl.member_id = p_member_id
  ),
  -- A purchase payment claims the Nth 'purchase' ledger row of its membership;
  -- a refunded payment claims the Nth negative 'manual' row of its membership.
  -- Rank joins, so each ledger id is claimed at most once; a grant with no
  -- payment (e.g. a complimentary membership) stays unclaimed and surfaces as its
  -- own "Credits added" line.
  purch_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'purchase' and membership_id is not null),
  purch_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.paid_at, p.created_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and p.status in ('succeeded', 'partially_refunded')),
  pay_grant as (
    select pp.payment_id, pl.id as ledger_id
      from purch_pay pp join purch_led pl on pl.membership_id = pp.membership_id and pl.rn = pp.rn),
  forfeit_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'manual' and delta < 0 and membership_id is not null),
  refund_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.refunded_at, p.updated_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and (p.refunded_at is not null or p.status in ('refunded', 'partially_refunded'))),
  pay_forfeit as (
    select rp.payment_id, fl.id as ledger_id
      from refund_pay rp join forfeit_led fl on fl.membership_id = rp.membership_id and fl.rn = rp.rn),
  ev as (
    -- Decision 95: a flex-rescue email was sent (staff only).
    select coalesce(nt.sent_at, nt.scheduled_for, nt.created_at) as at,
           'rescue_email' as kind, 'Rescue email sent' as title,
           case when nt.template_key = 'flex_rescue_2days'
                then 'Flex class still needs numbers'
                else 'Last call to move the booking' end as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from notifications nt
     where nt.member_id = p_member_id and v_is_staff
       and nt.template_key in ('flex_rescue_2days','flex_rescue_final','free_rescue_2days','free_rescue_final')
    union all
    -- joined (staff only)
    select m.joined_on::timestamptz as at, 'joined' as kind, 'Joined the studio' as title,
           nullif('Came via ' || coalesce(m.source, ''), 'Came via ') as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from members m where m.id = p_member_id and v_is_staff and m.joined_on is not null
    union all
    -- Decision 97: invited a guest (this member is the host). Derived from
    -- the invite snapshot, so it survives the guest's deletion or merge.
    select gp.invited_at as at, 'invited_guest' as kind,
           'Invited ' || coalesce(g.first_name, 'a guest') || ' to ' || coalesce(o.name, ct.name, 'a class') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
      join class_occurrences o on o.id = gp.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
      left join members g on g.id = gp.guest_member_id
     where gp.host_member_id = p_member_id and gp.invited_at is not null
    union all
    -- Decision 97: invited by a host (this member is the guest). The host
    -- name is the invite snapshot, surviving the host's deletion or merge.
    select gp.invited_at as at, 'invited_by' as kind,
           'Invited by ' || coalesce(gp.host_name_at_invite, 'a member') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
     where gp.guest_member_id = p_member_id and gp.host_member_id is not null and gp.invited_at is not null
    union all
    -- Decision 124: a member's own plan change (cancel, switch, freeze, undo,
    -- rescue). From membership_events, which carry the sentence as the title.
    select me.created_at as at, 'plan_change' as kind,
           coalesce(me.metadata->>'title', 'Plan changed') as title,
           nullif(me.metadata->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, me.membership_id
      from membership_events me
      join memberships msx on msx.id = me.membership_id
     where msx.member_id = p_member_id
       and me.type in ('plan_cancel_requested','plan_cancel_undone','plan_switch_requested',
                       'plan_switch_undone','plan_rescue_accepted','member_frozen',
                       'member_freeze_changed','member_unfrozen','member_freeze_called_off',
                       'plan_ended_as_asked')
    union all
    -- Decision 97 (a): a member merged into this account (staff only). Read from
    -- the member.merged audit row so a past merge shows and the removed email survives.
    select al.created_at as at, 'merged' as kind,
           'Merged ' || coalesce(al.before->>'removed_email', 'an account') || ' into this account' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'member.merged' and v_is_staff
       and (al.after->>'merged_into')::uuid = p_member_id
    union all
    -- Decision 100: a staff member booked a class for this member (staff only).
    -- Read from the booking.booked_by_staff audit row so the attribution survives.
    select al.created_at as at, 'booked_by_staff' as kind,
           'Booked by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(' with ' || (al.after->>'source'), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'booking.booked_by_staff' and v_is_staff
       and al.entity_id = p_member_id
    union all
    -- Decision 90 (a): a friend brought to a class, on the host and on the
    -- friend, from the friend.booked audit row so the names survive.
    select al.created_at as at, 'friend_brought' as kind,
           case when (al.after->>'host_member_id')::uuid = p_member_id
                then 'Brought ' || coalesce(al.after->>'friend_first', 'a friend') || ' to ' || coalesce(al.after->>'class_name', 'a class')
                else 'Invited by ' || coalesce(al.after->>'host_first', 'a member') || ' to ' || coalesce(al.after->>'class_name', 'a class') end as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'friend.booked'
       and ((al.after->>'host_member_id')::uuid = p_member_id
            or (al.after->>'friend_member_id')::uuid = p_member_id)
    union all
    -- Decision 90 (a) / 103 (n): the studio marked the reservation fee to be paid at the studio.
    select al.created_at as at, 'fee_pay_at_studio' as kind,
           'Pays the reservation fee at the studio' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
      join bookings bx on bx.id = al.entity_id
     where al.action = 'reservation.pay_at_studio' and al.entity_table = 'bookings'
       and bx.member_id = p_member_id
    union all
    -- Decision 92 (b): removed from a class by staff. From the audit row, so the
    -- class name and the staff first name survive.
    select al.created_at as at, 'removed_by_studio' as kind,
           'Removed from ' || coalesce(al.after->>'class_name', 'a class')
             || ' by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.removed_by_staff' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 121: studio credit added, sent, received or removed (from the audit).
    select al.created_at as at,
           case al.action when 'member.credit_added' then 'credit_added_studio'
                          when 'member.credit_transferred_out' then 'credit_sent'
                          when 'member.credit_transferred_in' then 'credit_received'
                          else 'credit_removed' end as kind,
           case al.action when 'member.credit_added' then 'Studio credit added'
                          when 'member.credit_transferred_out' then 'Credit sent to ' || coalesce(al.after->>'to_first', 'another member')
                          when 'member.credit_transferred_in' then 'Credit from ' || coalesce(al.after->>'from_first', 'another member')
                          else 'Credit removed' end as title,
           case when v_is_staff then coalesce(nullif(al.after->>'reason', ''), nullif(al.after->>'note', '')) end as detail,
           null::uuid, coalesce((al.after->>'amount_cents')::int, (al.before->>'amount_cents')::int),
           (select s.currency::text from studios s where s.id = v_studio),
           null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.entity_id = p_member_id
       and al.action in ('member.credit_added', 'member.credit_transferred_out',
                         'member.credit_transferred_in', 'member.credit_removed')
    union all
    -- Decision 36 (a): staff returned what a late cancel took (staff only). The
    -- credit itself rides the cancellation row, which claims its ledger entry.
    select al.created_at as at, 'credit_returned' as kind,
           'Credit returned by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(': ' || nullif(al.after->>'note', ''), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.credit_returned_by_studio' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 35 (b): marked a no-show from the roster (staff only).
    select al.created_at as at, 'marked_no_show' as kind,
           'Marked no-show by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           nullif(al.after->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.marked_no_show' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id

    union all
    -- booked / waitlisted / free first
    select b.booked_at,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'reservation_hold'
                when b.status = 'waitlisted' then 'waitlisted'
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'free_first'
                else 'booked' end,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'Payment pending for ' || coalesce(o.name, 'a class')
                when b.status = 'waitlisted' then 'Joined the waitlist for ' || coalesce(o.name, 'a class')
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'Booked a free first class — ' || coalesce(o.name, 'a class')
                when b.payment_source = 'group' then
                     (select case when gb.is_host
                                  then 'Group booking — ' || coalesce(o.name, 'a class') || ' · ' || mp.name
                                  else 'Booked by ' || hm.first_name || ' · ' || mp.name end
                        from group_bookings gb
                        join group_purchases gpu on gpu.id = gb.group_purchase_id
                        join membership_plans mp on mp.id = gpu.plan_id
                        join members hm on hm.id = gpu.host_member_id
                       where gb.booking_id = b.id)
                else 'Booked ' || coalesce(o.name, 'a class') end,
           case when b.payment_source = 'group' then
                  (select case when gb.is_host then (
                            select string_agg(coalesce(nullif(m2.first_name,''), m2.email), ', ')
                              from group_bookings gb2 join members m2 on m2.id = gb2.member_id
                             where gb2.group_purchase_id = gb.group_purchase_id and not gb2.is_host)
                          end
                     from group_bookings gb where gb.booking_id = b.id)
                when exists (select 1 from waitlist_offers wo where wo.booking_id = b.id and wo.outcome = 'accepted')
                then 'From the waitlist' end,
           b.credit_entry_id, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.status in ('booked','attended','no_show','cancelled','late_cancelled','waitlisted','pending_payment')
    union all
    -- cancelled (carries the cancellation_refund, or 0 "class used")
    select b.cancelled_at,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'hold_released_staff' else 'hold_released' end)
                when b.release_reason = 'studio_released' then 'studio_cancelled'
                when b.status = 'late_cancelled' or b.is_late_cancel then 'late_cancelled'
                else 'cancelled' end,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'Hold released by the studio' else 'Hold released, not paid' end)
                when b.release_reason = 'studio_released' then 'Studio cancelled ' || coalesce(o.name, 'a class')
                when b.status = 'late_cancelled' or b.is_late_cancel then 'Cancelled late — ' || coalesce(o.name, 'a class')
                else 'Cancelled ' || coalesce(o.name, 'a class') end,
           case when b.release_reason = 'studio_released' then 'Credit returned'
                when (b.status = 'late_cancelled' or b.is_late_cancel)
                     and not exists (select 1 from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund')
                then 'Class used' end,
           (select cl.id from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund' order by cl.created_at, cl.id limit 1),
           null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from audit_logs al
                        where al.action = 'booking.removed_by_staff' and al.entity_id = b.id)
    union all
    -- checked in / attended
    select ci.checked_in_at, 'attended',
           case when o.id is null then 'Attended a class (imported)' else 'Attended ' || o.name end,
           null, null::uuid, null, null, ci.occurrence_id, ci.booking_id, null
      from check_ins ci left join class_occurrences o on o.id = ci.occurrence_id
     where ci.member_id = p_member_id
    union all
    -- no-show
    select coalesce(b.no_show_at, o.ends_at, b.updated_at), 'no_show',
           'Did not attend ' || coalesce(o.name, 'a class'), null,
           null::uuid, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status = 'no_show'
    union all
    -- purchase / refund / failed payment (carries the matched grant/forfeit)
    select coalesce(p.paid_at, p.created_at),
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'refund'
                when p.status = 'failed' then 'payment_failed'
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'reservation_fee_kept'
                when p.kind = 'reservation_fee' then 'reservation_fee_paid'
                else 'purchase' end,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'Refund — ' || coalesce(p.description, 'a payment')
                when p.status = 'failed' then 'Payment failed — ' || coalesce(p.description, 'a payment')
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'Reservation fee kept'
                when p.kind = 'reservation_fee' then 'Reservation fee paid'
                else 'Bought ' || coalesce(p.description, 'a plan') end,
           null,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded')
                then (select ledger_id from pay_forfeit pf where pf.payment_id = p.id)
                when p.status = 'failed' then null
                else (select ledger_id from pay_grant pg where pg.payment_id = p.id) end,
           case when p.refunded_at is not null then coalesce(p.refunded_cents, p.amount_cents) else p.amount_cents end,
           p.currency, null::uuid, p.booking_id, p.membership_id
      from payments p where p.member_id = p_member_id
    union all
    -- rescheduled / instructor changed, for occurrences the member holds a live booking on
    select oe.at,
           case when oe.kind = 'moved' then 'rescheduled' else 'instructor_changed' end,
           case when oe.kind = 'moved' then 'Class rescheduled — ' || coalesce(o.name, 'a class')
                else 'Instructor changed — ' || coalesce(o.name, 'a class') end,
           null, null::uuid, null, null, oe.occurrence_id, null, null
      from occurrence_events oe left join class_occurrences o on o.id = oe.occurrence_id
     where oe.kind in ('moved','instructor_changed')
       and exists (select 1 from bookings b where b.occurrence_id = oe.occurrence_id
                    and b.member_id = p_member_id and b.status <> 'cancelled')
    union all
    -- message_sent (staff only)
    select coalesce(msg.sent_at, msg.updated_at), 'message_sent', 'Message sent', msg.subject,
           null::uuid, null, null, null, null, null
      from messages msg
     where msg.member_id = p_member_id and v_is_staff and msg.status in ('queued','sent')
    union all
    -- contacted (staff only) — a task contacted the old way (no member_contacts
    -- row). A task linked to a contact (contact_id set) shows via the arm below.
    select mt.contacted_at, 'contacted', 'Contacted', mt.reason,
           null::uuid, null, null, null, null, null
      from member_tasks mt
     where mt.member_id = p_member_id and v_is_staff
       and mt.status = 'contacted' and mt.contacted_at is not null
       and mt.contact_id is null
    union all
    -- Decision 79: retention outreach logged in member_contacts (staff only).
    select mc.contacted_at, 'contacted',
           case when mc.method = 'email' then 'Emailed'
                when mc.method = 'viber' then 'Contacted (Viber)'
                when mc.method = 'call'  then 'Called'
                else 'Contacted (in person)' end
             || coalesce(' by ' || nullif(pr.full_name, ''), ''),
           mc.subject,
           null::uuid, null, null, null, null, null
      from member_contacts mc
      left join profiles pr on pr.id = mc.staff_id
     where mc.member_id = p_member_id and v_is_staff
    union all
    -- Decision 83 (a): a plan that ended (expired, or ended by staff) — NOT
    -- a refund, which tells its own story. Claims the end-forfeit ledger row
    -- so it is not also a bare "Credit adjustment"; unused = classes forfeited.
    select coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz), 'plan_ended', 'Plan ended', null,
           (select cl.id from led cl
             where cl.membership_id = ms2.id and cl.reason = 'manual' and cl.delta < 0
               and cl.id not in (select ledger_id from pay_forfeit)
             order by cl.created_at desc, cl.id desc limit 1),
           null, null, null::uuid, null, ms2.id
      from memberships ms2
     where ms2.member_id = p_member_id
       and ms2.status in ('cancelled','expired')
       and coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz) is not null
       and not exists (select 1 from payments p where p.membership_id = ms2.id
                        and (p.refunded_at is not null or p.status in ('refunded','partially_refunded')))
    union all
    -- Decision 103(e): reservation credit granted (attended, on-time cancel, or a
    -- lost seat). From member_credits, which the Journey did not read before.
    select mc.created_at, 'reservation_credit_back', 'Fee credited back', null::text,
           null::uuid, mc.amount_cents, mc.currency::text, null::uuid, mc.booking_id, null::uuid
      from member_credits mc
     where mc.member_id = p_member_id and mc.voided_at is null
       and mc.reason in ('reservation_credit', 'reservation_lost_seat')
    union all
    -- Decision 103(e): a released hold re-booked after the payment, or a
    -- reservation covered by credit. From audit_logs (entity = the booking).
    select al.created_at,
           case when al.action = 'reservation.credit_used' then 'reservation_credit_used'
                else 'reservation_restored' end,
           case when al.action = 'reservation.credit_used' then 'Credit used for a reservation'
                else 'Seat restored after payment' end,
           null::text, null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.entity_table = 'bookings'
       and al.action in ('reservation.restored', 'reservation.repaired', 'reservation.credit_used')
       and exists (select 1 from bookings b where b.id = al.entity_id and b.member_id = p_member_id)
  ),
  claimed as (select distinct ledger_id from ev where ledger_id is not null),
  -- ledger rows no event claims: complimentary grants, manual adjustments,
  -- lockout, merch. Shown as their own credit lines.
  adj as (
    select l.created_at as at,
           case when l.reason = 'booking' then 'credit_used'
                when l.delta >= 0 then 'credits_added' else 'credit_adjustment' end as kind,
           case when l.reason = 'booking' then 'Class credit used'
                when l.reason = 'cancellation_refund' then 'Credit returned'
                when l.delta >= 0 then 'Credits added' else 'Credit adjustment' end as title,
           null::text as detail, l.id as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, l.booking_id, l.membership_id
      from led l where l.id not in (select ledger_id from claimed where ledger_id is not null)
  ),
  all_rows as (
    select * from ev
    union all
    select * from adj
  )
  select
    x.at, x.kind, x.title, x.detail,
    coalesce(l.delta, 0) as credit_delta,
    coalesce(l.bal,
             (select l2.bal from led l2 where l2.created_at <= x.at order by l2.created_at desc, l2.id desc limit 1),
             0) as balance_after,
    x.amount_cents, x.currency, x.occurrence_id, x.booking_id, x.membership_id,
    -- Decision 83. plan_name: the plan a booking drew from, a cancellation or a
    -- no-show consumed/returned to, or the ended plan. null on every other kind.
    case when x.kind in ('booked','cancelled','late_cancelled','studio_cancelled','no_show','plan_ended')
         then mp.name end as plan_name,
    -- due_cents: a LIVE unpaid drop-in booking only — the cheapest active public
    -- drop_in plan price, what Pay-now charges (bookings store no per-row price).
    case when x.kind = 'booked' and exists (
           select 1 from bookings b
            where b.id = x.booking_id and b.payment_source = 'drop_in' and b.status = 'booked'
              and not exists (select 1 from payments p
                               where p.booking_id = b.id and p.status in ('succeeded','partially_refunded')))
         then (select dp.price_cents from membership_plans dp
                where dp.studio_id = v_studio and dp.type = 'drop_in'
                  and dp.visibility = 'public' and dp.status = 'active'
                order by dp.price_cents asc, dp.sort_order asc, dp.id limit 1)
         end as due_cents,
    -- is_free_first: true on a free-first comp booking AND on its later cancel /
    -- no-show rows, so the helper can say "Free class used" / "Free class kept".
    (x.booking_id is not null and exists (
       select 1 from bookings b join guest_passes gp on gp.guest_booking_id = b.id
        where b.id = x.booking_id and b.payment_source = 'comp' and gp.host_member_id is null))
      as is_free_first,
    -- Decision 83 (a): the class instant + instructor, for the "{Day} {date},
    -- {time} with {instructor}" line (rowLine renders in the studio timezone).
    occ.starts_at as occurrence_start,
    nullif(split_part(coalesce(inst.display_name, ''), ' ', 1), '') as instructor_first,
    -- credits_left_after: the plan balance after this row. A no-show and a late
    -- cancel that used the credit carry no ledger of their own (the credit was
    -- spent at booking), so read that booking's consume row; a late cancel that
    -- refunded (consumes-off) has a refund ledger row, so coalesce keeps it. null
    -- = no plan credit touched (free first, unlimited, drop-in, money rows).
    case when x.kind in ('no_show','late_cancelled')
         then coalesce(l.membership_bal,
                       (select l2.membership_bal from led l2 join bookings b2 on b2.credit_entry_id = l2.id
                         where b2.id = x.booking_id))
         else l.membership_bal end as credits_left_after,
    -- payment_method / recorded_by_name: the money row's own payment (lateral,
    -- keyed on member + the arm's `at`). recorded_by is null for an online
    -- payment, so recorded_by_name is null unless it was taken at the desk.
    pm.method as payment_method,
    rec.full_name as recorded_by_name,
    case when x.kind = 'purchase' then coalesce(mp.credits, mp.credits_per_period) end as plan_classes,
    case when x.kind = 'purchase' then ms.expires_on end as plan_valid_to,
    case when x.kind = 'plan_ended' then abs(coalesce(l.delta, 0)) end as unused_credits,
    -- Decision 83 (a) follow-up: the booking's own payment_source (comp / drop_in /
    -- class_pack / membership / group), null for a non-booking row; and whether a
    -- booking row has a succeeded or partially_refunded payment, null otherwise.
    -- rowLine reads these to say "Complimentary" vs "Drop-in, paid" vs "due".
    (select b.payment_source::text from bookings b where b.id = x.booking_id) as payment_source,
    case when x.booking_id is not null
         then exists (select 1 from payments p
                       where p.booking_id = x.booking_id and p.status in ('succeeded','partially_refunded'))
         end as is_paid
  from all_rows x
  left join led l on l.id = x.ledger_id
  left join memberships ms on ms.id = x.membership_id
  left join membership_plans mp on mp.id = ms.plan_id
  left join class_occurrences occ on occ.id = x.occurrence_id
  left join instructors inst on inst.id = occ.instructor_id
  left join lateral (
    select p2.method, p2.recorded_by
      from payments p2
     where x.kind in ('purchase','refund','payment_failed')
       and p2.member_id = p_member_id
       and coalesce(p2.paid_at, p2.created_at) = x.at
     order by p2.id limit 1) pm on true
  left join profiles rec on rec.id = pm.recorded_by
  where x.at is not null and x.at::date between p_from and p_to
  order by x.at desc, x.kind;
end $function$;

-- =============================================================================
-- Emails: the friend's invite, the host cancelling, the host told of a release
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('friend_invite', '{host_first_name} booked you a free class at {studio_name}',
 E'Hi {first_name},\n\n{host_first_name} booked you a free first class at {studio_name}: {class_name}, {when}.\n\n{fee_line}\n\nSet up your account, sign the waiver and confirm your spot here: {claim_url}\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>{host_first_name} booked you a free first class at {studio_name}: {class_name}, {when}.</p>
<p>{fee_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{claim_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Confirm my spot</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 90 (a)'),
('friend_seat_cancelled', '{host_first_name} can''t make {class_name}, your free class is open again',
 E'Hi {first_name},\n\n{host_first_name} can''t make {class_name} on {when}, so your free class is open again. Book it from your own account whenever you like: {book_url}\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>{host_first_name} can''t make {class_name} on {when}, so your free class is open again. Book it from your own account whenever you like.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 90 (a)'),
('friend_released_host', '{friend_first_name}''s spot in {class_name} was released',
 E'Hi {first_name},\n\n{friend_first_name} did not confirm their free class, {class_name} on {when}, before the reservation cut-off, so the spot was released. Your own booking is unchanged, and you can still bring a friend another time.\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>{friend_first_name} did not confirm their free class, {class_name} on {when}, before the reservation cut-off, so the spot was released. Your own booking is unchanged, and you can still bring a friend another time.</p>
<p>{studio_name}</p>', 'Decision 90 (a)')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, v.key, v.subject, v.body, v.body_html
  from studios s,
  (values
   ('friend_invite', '{host_first_name} booked you a free class at RPC',
    E'Hi {first_name},\n\nGood news! {host_first_name} booked you a free first class: {class_name}, {when}.\n\n{fee_line}\n\nSet up your account, sign the waiver and confirm your spot.\n\n[Confirm my spot]({claim_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>Good news! {host_first_name} booked you a free first class: {class_name}, {when}.</p>
<p>{fee_line}</p>
<p>Set up your account, sign the waiver and confirm your spot.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{claim_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Confirm my spot</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('friend_seat_cancelled', '{host_first_name} can''t make {class_name}, your free class is open again',
    E'Hi {first_name},\n\n{host_first_name} can''t make {class_name} on {when}, so your free class is open again. Book it from your own account whenever you like.\n\n[Book a class]({book_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>{host_first_name} can''t make {class_name} on {when}, so your free class is open again. Book it from your own account whenever you like.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('friend_released_host', '{friend_first_name}''s spot in {class_name} was released',
    E'Hi {first_name},\n\n{friend_first_name} didn''t confirm their free class, {class_name} on {when}, before the reservation cut-off, so the spot was released. Your own booking is unchanged, and you can still bring a friend another time.\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>{friend_first_name} didn''t confirm their free class, {class_name} on {when}, before the reservation cut-off, so the spot was released. Your own booking is unchanged, and you can still bring a friend another time.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
  ) as v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- DECISION 123 (a): spread the cron jobs (at most 3 starts in any minute)
-- =============================================================================
-- Light jobs that ran at the same frequency now run as one job, each call in its
-- own subtransaction so one failing never stops the others. Each keeps its
-- frequency. The warm job (every 4 minutes) and the 10-second rebuild keep their
-- schedules. Orderings kept: the generator before the booked-count reconcile,
-- membership periods (which runs the plan-change sweep first) before membership
-- expiring, the morning brief before the dashboard narratives.
create or replace function run_cron_group(p_fns text[])
returns jsonb
language plpgsql security definer set search_path = public as $$
declare f text; v_failed text[] := '{}';
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  foreach f in array p_fns loop
    if f !~ '^[a-z_]+$' then continue; end if;
    begin
      execute format('select %I()', f);
    exception when others then
      v_failed := v_failed || f;
      raise warning 'cron group: % failed: %', f, sqlerrm;
    end;
  end loop;
  return jsonb_build_object('ran', array_length(p_fns, 1), 'failed', v_failed);
end $$;
revoke execute on function run_cron_group(text[]) from public, anon, authenticated;
grant  execute on function run_cron_group(text[]) to service_role;

do $$
declare j record;
begin
  perform cron.unschedule(jobid) from cron.job where jobname in ('studiior-send-notifications','studiior-reconcile-notifications','studiior-resend-webhooks','studiior-notifications');
  perform cron.schedule('studiior-notifications', '* * * * *', 'select run_cron_group(array[''send_due_notifications'',''reconcile_notification_sends'',''sweep_resend_webhooks''])');
  perform cron.unschedule(jobid) from cron.job where jobname in ('studiior-sweep-unpaid-dropins','studiior-dashboard-narratives-reconcile','studiior-every-2-min');
  perform cron.schedule('studiior-every-2-min', '1-59/2 * * * *', 'select run_cron_group(array[''sweep_unpaid_dropins'',''reconcile_dashboard_narratives''])');
  perform cron.unschedule(jobid) from cron.job where jobname in ('studiior-waitlist','studiior-cover-escalations','studiior-every-5-min');
  perform cron.schedule('studiior-every-5-min', '0-59/5 * * * *', 'select run_cron_group(array[''sweep_waitlist'',''sweep_cover_escalations''])');
  perform cron.unschedule(jobid) from cron.job where jobname in ('studiior-challenges','studiior-instructor-confirmations','studiior-every-30-min');
  perform cron.schedule('studiior-every-30-min', '1,31 * * * *', 'select run_cron_group(array[''sweep_challenges'',''sweep_instructor_confirmations''])');
  perform cron.unschedule(jobid) from cron.job where jobname in ('studiior-instructor-reminders','studiior-peak-cutoff-reminders','studiior-reminders');
  perform cron.schedule('studiior-reminders', '14,29,44,59 * * * *', 'select run_cron_group(array[''sweep_instructor_class_reminders'',''sweep_peak_cutoff_reminders''])');
  for j in select jobid from cron.job where jobname = 'studiior-morning-brief' loop perform cron.alter_job(j.jobid, schedule := '2,17,32,47 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-dashboard-narratives' loop perform cron.alter_job(j.jobid, schedule := '3,18,33,48 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-commitments' loop perform cron.alter_job(j.jobid, schedule := '4,19,34,49 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-daily-money-check' loop perform cron.alter_job(j.jobid, schedule := '6,21,36,51 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-open-shifts' loop perform cron.alter_job(j.jobid, schedule := '8,23,38,53 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-checkout-rescue' loop perform cron.alter_job(j.jobid, schedule := '9,24,39,54 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-class-ended-unmarked' loop perform cron.alter_job(j.jobid, schedule := '11,26,41,56 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-free-reservation-dues' loop perform cron.alter_job(j.jobid, schedule := '12,27,42,57 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-guest-waivers' loop perform cron.alter_job(j.jobid, schedule := '13,28,43,58 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-convert-keep' loop perform cron.alter_job(j.jobid, schedule := '2 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-flex-rescue' loop perform cron.alter_job(j.jobid, schedule := '6 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-weekly-campaigns' loop perform cron.alter_job(j.jobid, schedule := '10 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-growth-insights' loop perform cron.alter_job(j.jobid, schedule := '14 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-credit-expiry' loop perform cron.alter_job(j.jobid, schedule := '16 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-free-duplicate-holds' loop perform cron.alter_job(j.jobid, schedule := '18 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-finalise-attendance' loop perform cron.alter_job(j.jobid, schedule := '22 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-plan-claim-reminders' loop perform cron.alter_job(j.jobid, schedule := '26 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-availability-reminders' loop perform cron.alter_job(j.jobid, schedule := '30 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-no-shows' loop perform cron.alter_job(j.jobid, schedule := '34 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-week-confirmations' loop perform cron.alter_job(j.jobid, schedule := '38 * * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-generate-occurrences' loop perform cron.alter_job(j.jobid, schedule := '42 3 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-roster-carry' loop perform cron.alter_job(j.jobid, schedule := '46 3 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-platform-billing' loop perform cron.alter_job(j.jobid, schedule := '50 3 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-membership-periods' loop perform cron.alter_job(j.jobid, schedule := '54 3 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-xendit-reconcile' loop perform cron.alter_job(j.jobid, schedule := '58 3 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-membership-expiring' loop perform cron.alter_job(j.jobid, schedule := '42 4 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-retention-outcomes' loop perform cron.alter_job(j.jobid, schedule := '46 4 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-group-expiry' loop perform cron.alter_job(j.jobid, schedule := '50 4 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-reconcile-booked-counts' loop perform cron.alter_job(j.jobid, schedule := '54 4 * * *'); end loop;
  for j in select jobid from cron.job where jobname = 'studiior-public-schedule-alarm' loop perform cron.alter_job(j.jobid, schedule := '7,22,37,52 * * * *'); end loop;
end $$;

-- Grants for the re-issued functions dropped and recreated above are inline;
-- create or replace kept the rest. Anon stays exactly fifteen.
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%';
  if n <> 15 then raise exception 'anon surface is %, expected 15', n; end if;
end $$;
