-- creates: friend_plan_name(text), friend_packages_run(uuid), friend_invite_state_run(uuid), friend_invite_claim_run(uuid, uuid, timestamptz, boolean), friend_invite_sync_run(uuid), friend_invite_card_run(uuid), my_friend_invite(uuid), member_friend_invites(uuid), tg_friend_invite_booking(), tg_friend_invite_payment(), tg_friend_invite_waiver(), friend_invite_backfill_run(), friend_refusal_sentence(text, text, text, text)
-- re-issues: book_friend(uuid, text, text, text, text), tg_friend_host_cancelled(), member_class_sheet(uuid)
--
-- 410, Decision 90 (b): one friend per active paid package.
--
-- Decision 90 (a) allowed one brought friend per host for life. Now each active
-- paid package (and each period of a recurring one) carries one friend invite.
--
-- WHY A TABLE, and not two columns on bookings: "one invite holds at most one
-- friend seat at a time" has to be true when two bookings race, and a partial
-- unique index on (package, period) is the only thing that says so. It also
-- keeps held, used and returned as facts with times, so the audit writes on a
-- change of state and never twice. Only friend seats get a row: an available
-- invite is the absence of one, so a purchase, a renewal and an expiry write
-- nothing here and cannot drift.
--
-- The host is reached through the membership, so a merge needs no change.

create table friend_invites (
  id            uuid primary key default gen_random_uuid(),
  studio_id     uuid not null references studios(id) on delete cascade,
  membership_id uuid not null references memberships(id) on delete cascade,
  -- The billing period of a recurring plan; null for a pack (one for its life).
  period_start  timestamptz,
  booking_id    uuid not null unique references bookings(id) on delete cascade,
  state         text not null check (state in ('held', 'used', 'returned')),
  held_at       timestamptz,
  used_at       timestamptz,
  returned_at   timestamptz,
  created_at    timestamptz not null default now()
);
create unique index friend_invites_one_live on friend_invites (membership_id, period_start)
  nulls not distinct where state in ('held', 'used');
create index friend_invites_studio_idx on friend_invites (studio_id);

alter table friend_invites enable row level security;
revoke all on friend_invites from public, anon, authenticated;
grant select on friend_invites to authenticated;
grant all on friend_invites to service_role;
create policy friend_invites_desk_read on friend_invites for select to authenticated
  using (studio_id in (select auth_desk_studios()));

-- (14): "Founding Unlimited (Limited to the first 20 ...)" reads "Founding Unlimited".
create function friend_plan_name(p_name text) returns text
language sql immutable set search_path = public as $$
  select coalesce(nullif(btrim(regexp_replace(p_name, '\s*\([^()]*\)\s*$', '')), ''), p_name)
$$;

-- The one rule for which packages carry an invite (1), in the order they are
-- used (4): soonest ending first, no end last, then oldest (Decision 122).
-- Credits left are not looked at (12). A frozen plan waits until it is back.
create function friend_packages_run(p_member_id uuid)
returns table (membership_id uuid, plan_name text, plan_type plan_type, period_start timestamptz,
               ends_at timestamptz, state text, booking_id uuid, pos int)
language sql stable security definer set search_path = public as $$
  with pk as (
    select ms.id, friend_plan_name(mp.name) as pname, mp.type as ptype,
           case when mp.type = 'recurring' then coalesce(ms.current_period_start, ms.created_at) end as ps,
           least(case when ms.expires_on is not null
                      then (ms.expires_on + 1)::timestamp at time zone s.timezone end,
                 case when mp.type = 'recurring' then ms.current_period_end end) as ends,
           ms.created_at as cat
      from memberships ms
      join membership_plans mp on mp.id = ms.plan_id
      join studios s on s.id = ms.studio_id
     where ms.member_id = p_member_id
       and ms.status in ('active', 'trialing', 'past_due')
       and mp.type in ('class_pack', 'recurring')
       and coalesce(ms.price_cents, 0) > 0
       and not coalesce(ms.complimentary, false)
       and not coalesce(plan_is_intro_offer(mp.id), false)
       and not coalesce(mp.private_pack, false)
       and coalesce(mp.restrictions ->> 'creator_campaign_id', '') = ''
       and coalesce(mp.restrictions ->> 'prize', 'false') <> 'true'
       and not coalesce(membership_frozen_now(ms.id), false)
       and coalesce(ms.starts_on, '-infinity'::date) <= (now() at time zone s.timezone)::date
  )
  select pk.id, pk.pname, pk.ptype, pk.ps, pk.ends, coalesce(fi.state, 'available'), fi.booking_id,
         (row_number() over (order by pk.ends asc nulls last, pk.cat, pk.id))::int
    from pk
    left join friend_invites fi on fi.membership_id = pk.id
         and fi.period_start is not distinct from pk.ps and fi.state in ('held', 'used')
   where pk.ends is null or pk.ends > now()
$$;

-- What a friend's seat does to its invite: (5), (10), (11) and (13). A seat that
-- is cancelled gives it back; a late cancel or a no-show keeps it.
create function friend_invite_state_run(p_booking_id uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
           when b.status = 'cancelled' then 'returned'
           when b.status in ('attended', 'no_show', 'late_cancelled') then 'used'
           when b.status = 'booked'
                and coalesce(free_seat_reservation_state_run(b.id) ->> 'state', '') not in ('due', 'not_asked') then 'used'
           when coalesce(free_seat_fee_settled_run(b.id), false) then 'used'
           else 'held' end
    from bookings b where b.id = p_booking_id
$$;

-- Takes a package's invite for a friend's seat. False when it is already taken.
create function friend_invite_claim_run(p_booking_id uuid, p_membership_id uuid,
                                        p_period_start timestamptz, p_backfill boolean)
returns boolean
language plpgsql security definer set search_path = public as $$
declare b bookings%rowtype; v_state text := friend_invite_state_run(p_booking_id);
begin
  select * into b from bookings where id = p_booking_id;
  if b.id is null or p_membership_id is null or v_state = 'returned' then return false; end if;
  begin
    insert into friend_invites (studio_id, membership_id, period_start, booking_id, state, held_at, used_at)
    values (b.studio_id, p_membership_id, p_period_start, b.id, v_state,
            case when v_state = 'held' then now() end, case when v_state = 'used' then now() end);
  exception when unique_violation then return false;
  end;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (b.studio_id, auth.uid(), 'friend_invite.' || v_state, 'memberships', p_membership_id,
          jsonb_build_object('membership_id', p_membership_id, 'period_start', p_period_start,
                             'booking_id', b.id, 'host_member_id', b.brought_by_member_id,
                             'friend_member_id', b.member_id)
          || case when coalesce(p_backfill, false) then jsonb_build_object('backfill', true) else '{}'::jsonb end);
  return true;
end $$;

-- Moves an invite with its seat and audits each change once. A used invite never
-- goes back to held. A seat that comes back (a late payment, a class run after
-- all) takes its invite again, unless another friend has it by then: the seat
-- stands and the invite stays with the other friend.
create function friend_invite_sync_run(p_booking_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare i friend_invites%rowtype; b bookings%rowtype; v_state text;
begin
  select * into i from friend_invites where booking_id = p_booking_id for update;
  if not found then return; end if;
  v_state := friend_invite_state_run(p_booking_id);
  if v_state = i.state or (i.state = 'used' and v_state = 'held') then return; end if;
  begin
    update friend_invites
       set state = v_state,
           held_at     = case when v_state = 'held' then now() else held_at end,
           used_at     = case when v_state = 'used' then now() else used_at end,
           returned_at = case when v_state = 'returned' then now() else null end
     where id = i.id;
  exception when unique_violation then return;
  end;
  select * into b from bookings where id = p_booking_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (i.studio_id, auth.uid(), 'friend_invite.' || v_state, 'memberships', i.membership_id,
          jsonb_build_object('state', i.state),
          jsonb_build_object('membership_id', i.membership_id, 'period_start', i.period_start,
                             'booking_id', b.id, 'host_member_id', b.brought_by_member_id,
                             'friend_member_id', b.member_id, 'seat', b.status));
end $$;

create function tg_friend_invite_booking() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform friend_invite_sync_run(new.id);
  return null;
end $$;
create trigger bookings_friend_invite
  after update of status, reservation_credit_covered, reservation_fee_waived, reservation_pay_at_studio on bookings
  for each row when (new.brought_by_member_id is not null) execute function tg_friend_invite_booking();

create function tg_friend_invite_payment() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform friend_invite_sync_run(new.booking_id);
  return null;
end $$;
create trigger payments_friend_invite
  after insert or update of status on payments
  for each row when (new.kind = 'reservation_fee' and new.booking_id is not null)
  execute function tg_friend_invite_payment();

create function tg_friend_invite_waiver() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select fi.booking_id from friend_invites fi join bookings b on b.id = fi.booking_id
            where b.member_id = new.id and fi.state = 'held' loop
    perform friend_invite_sync_run(r.booking_id);
  end loop;
  return null;
end $$;
create trigger members_friend_invite_waiver
  after update of reservation_fee_waived_at on members
  for each row when (new.reservation_fee_waived_at is not null and old.reservation_fee_waived_at is null)
  execute function tg_friend_invite_waiver();

-- What the class page and the checkout show (7), (15).
create function friend_invite_card_run(p_member_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  with p as (select * from friend_packages_run(p_member_id))
  select jsonb_build_object(
    'enabled', coalesce(st.guest_passes_enabled, false) and coalesce(st.free_first_class_enabled, false),
    'state', case when exists (select 1 from p where state = 'available') then 'available'
                  when exists (select 1 from p) then 'used'
                  else 'no_package' end,
    'available', (select count(*) from p where state = 'available'),
    'plan_name', coalesce((select plan_name from p where state = 'available' order by pos limit 1),
                          (select plan_name from p order by pos limit 1)))
    from members m left join studio_settings st on st.studio_id = m.studio_id
   where m.id = p_member_id
$$;

create function my_friend_invite(p_studio_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select friend_invite_card_run(m.id) from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null
   order by m.created_at limit 1
$$;

-- The staff profile: every active package's invite, and any package or period
-- that had a friend on it. Owner, manager and front desk.
create function member_friend_invites(p_member_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  if not (coalesce(is_desk_up(v_studio), false) or is_service_context()) then
    raise exception 'only studio staff see friend invites' using errcode = 'PT403';
  end if;
  return coalesce((
    with act as (select * from friend_packages_run(p_member_id)),
    hist as (
      select fi.membership_id, fi.period_start, fi.state, b.member_id as friend_id, o.starts_at, fi.created_at
        from friend_invites fi
        join memberships ms on ms.id = fi.membership_id and ms.member_id = p_member_id
        join bookings b on b.id = fi.booking_id
        join class_occurrences o on o.id = b.occurrence_id),
    keys as (
      select membership_id, period_start from act
      union select membership_id, period_start from hist)
    select jsonb_agg(jsonb_build_object(
             'membership_id', k.membership_id,
             'plan_name', friend_plan_name(mp.name),
             'period_start', k.period_start,
             'ends_at', a.ends_at,
             'active', a.membership_id is not null,
             'state', coalesce(l.state, a.state, 'ended'),
             'friend_first', (select first_name from members where id = l.friend_id),
             'class_at', l.starts_at,
             'returned', (select count(*) from hist h where h.membership_id = k.membership_id
                            and h.period_start is not distinct from k.period_start and h.state = 'returned'))
           order by (a.membership_id is null), a.pos, k.period_start desc nulls last, ms.created_at desc)
      from keys k
      join memberships ms on ms.id = k.membership_id
      join membership_plans mp on mp.id = ms.plan_id
      left join act a on a.membership_id = k.membership_id and a.period_start is not distinct from k.period_start
      left join hist l on l.membership_id = k.membership_id
            and l.period_start is not distinct from k.period_start and l.state in ('held', 'used')
  ), '[]'::jsonb);
end $$;

-- The refusal sentences, with the plan's name for no_invite (a new parameter).
drop function friend_refusal_sentence(text, text, text);
create function friend_refusal_sentence(p_reason text, p_first text, p_studio text, p_plan text default null)
returns text language sql immutable set search_path = public as $$
  select case p_reason
    when 'not_enabled'       then 'Free first classes are not on at ' || p_studio || '.'
    when 'no_package'        then 'Bring a friend comes with a class pack or membership.'
    when 'no_invite'         then 'Your friend invite for ' || coalesce(friend_plan_name(p_plan), 'your package')
                                  || ' is used. Buy your next package to bring another friend.'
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

CREATE OR REPLACE FUNCTION public.book_friend(p_occurrence_id uuid, p_first text, p_last text, p_email text, p_mobile text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_occ class_occurrences%rowtype; v_set studio_settings%rowtype; v_studio studios%rowtype;
  v_host members%rowtype; v_friend members%rowtype;
  v_first text := coalesce(nullif(btrim(coalesce(p_first, '')), ''), 'Your friend');
  v_last  text := coalesce(btrim(coalesce(p_last, '')), '');
  v_email text := lower(nullif(btrim(coalesce(p_email, '')), ''));
  v_phone text; v_today date; v_free int; v_host_booking uuid; v_res record;
  v_book jsonb; v_booking uuid; v_token text; v_url text; v_fee int; v_fee_due boolean;
  v_reason text; v_class text; v_when text;
  v_pkg record; v_first_pkg record;  -- Decision 90 (b)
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

  -- Decision 90 (b): one friend booking at a time per host, so two taps cannot
  -- both read the same invite as free. The soonest-ending package goes first.
  perform pg_advisory_xact_lock(hashtextextended('friend_invite:' || v_host.id, 0));
  select * into v_first_pkg from friend_packages_run(v_host.id) order by pos limit 1;
  select * into v_pkg from friend_packages_run(v_host.id) where state = 'available' order by pos limit 1;

  if not coalesce(v_set.free_first_class_enabled, false) then v_reason := 'not_enabled';
  elsif v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_reason := 'no_email';
  elsif v_occ.status <> 'scheduled' or v_occ.starts_at <= now() or v_occ.hidden_from_members
        or v_occ.is_private then v_reason := 'class_not_bookable';
  elsif v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    v_reason := 'past_cutoff';
  -- Decision 90 (b): the host holds an active paid package, and one of them has
  -- its friend invite free. friend_packages_run is the one rule.
  elsif v_first_pkg.membership_id is null then v_reason := 'no_package';
  elsif v_pkg.membership_id is null then v_reason := 'no_invite';
  end if;
  if v_reason is not null then
    return jsonb_build_object('ok', false, 'reason', v_reason,
      'message', friend_refusal_sentence(v_reason, v_first, v_studio.name, v_first_pkg.plan_name));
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
    -- Decision 90 (b) (10), (11): held while the fee is due, used when there is
    -- nothing to pay. The unique index is the last word on one friend at a time.
    if not friend_invite_claim_run(v_booking, v_pkg.membership_id, v_pkg.period_start, false) then
      raise exception 'no_invite' using errcode = 'PT499';
    end if;
  exception when sqlstate 'PT499' then
    v_reason := case sqlerrm
                  when 'host_not_booked' then 'host_not_booked'
                  when 'no_invite' then 'no_invite'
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
      'message', friend_refusal_sentence(v_reason, v_first, v_studio.name, v_pkg.plan_name));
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
                             'host_booking_id', v_host_booking, 'fee_due', v_fee_due,
                             'membership_id', v_pkg.membership_id));

  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'friend_member_id', v_friend.id,
    'host_booking_id', v_host_booking, 'fee_due', v_fee_due,
    'message', v_friend.first_name || ' is booked. We have emailed them a link to set up their account'
      || case when v_fee_due then ' and pay the ' || fmt_money(v_fee, v_studio.currency)
              || ' reservation fee, which comes back to them as credit when they come.'
              else '.' end);
end $function$;

CREATE OR REPLACE FUNCTION public.tg_friend_host_cancelled()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; v_tz text; v_name text; v_n int;
begin
  -- Decision 90 (b) (13): when the studio cancels the class, cancel_occurrence
  -- cancels every seat itself, the friend's included. Cancelling it here too made
  -- that loop meet a seat already cancelled, and the whole cancellation stopped.
  if exists (select 1 from class_occurrences o
              where o.id = new.occurrence_id and o.status = 'cancelled') then
    return null;
  end if;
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
          and (o.staffing = 'assigned' or not studio_hides_unstaffed(o.studio_id))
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

-- (16): the Decision 26 guest path is closed to members. No screen calls it; a
-- signed-in member could, and it booked a guest with no fee and no invite.
revoke execute on function book_guest(uuid, text, text, text) from public, anon, authenticated;

-- (8): a friend brought under 90 (a) uses the invite of the package that was
-- active when they were booked, if that package (or period) is still active.
-- A function so the suite runs the same lines; it records nothing twice.
create function friend_invite_backfill_run() returns int
language plpgsql security definer set search_path = public as $$
declare r record; v record; n int := 0;
begin
  for r in select b.id, b.brought_by_member_id as host, b.created_at from bookings b
            where b.brought_by_member_id is not null
              and b.status in ('booked', 'pending_payment', 'attended', 'no_show', 'late_cancelled')
              and not exists (select 1 from friend_invites fi where fi.booking_id = b.id)
            order by b.created_at loop
    select p.* into v from friend_packages_run(r.host) p join memberships ms on ms.id = p.membership_id
     where p.state = 'available' and coalesce(p.period_start, ms.created_at) <= r.created_at
     order by p.pos limit 1;
    if v.membership_id is not null and friend_invite_claim_run(r.id, v.membership_id, v.period_start, true) then
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
do $$ begin
  raise notice 'Decision 90 (b): % past friend(s) recorded against a package', friend_invite_backfill_run();
end $$;

-- Grants, by OID.
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('friend_plan_name', 'friend_packages_run', 'friend_invite_state_run',
                'friend_invite_claim_run', 'friend_invite_sync_run', 'friend_invite_card_run', 'my_friend_invite',
                'member_friend_invites', 'tg_friend_invite_booking', 'tg_friend_invite_payment',
                'tg_friend_invite_waiver', 'friend_refusal_sentence', 'friend_invite_backfill_run') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    if r.proname in ('my_friend_invite', 'member_friend_invites') then
      execute format('grant execute on function %s to authenticated', r.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 13 then raise exception 'Decision 90 (b): expected 13 functions to grant, found %', n; end if;
  if has_function_privilege('authenticated', 'book_guest(uuid,text,text,text)', 'execute') then
    raise exception 'Decision 90 (b): book_guest is still open to members';
  end if;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'Decision 90 (b): anon surface is %, expected 16', n; end if;
end $$;
