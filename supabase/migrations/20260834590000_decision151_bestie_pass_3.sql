-- =============================================================================
-- 447: Decision 151, build 3. Bestie Pass: the cut-off, settling the price,
-- releasing unclaimed seats, "Pay the difference", "Owes" at the desk, the ID
-- check at the door and the host's cancel.
-- creates: tg_bestie_group_prices(), bestie_cutoff_run(uuid), bestie_settle_amount_run(uuid), bestie_balance_run(uuid, text), bestie_settle_run(uuid), bestie_topup_paid_run(uuid, uuid), bestie_settle_sweep(), bestie_group_money(uuid), bestie_topup_begin(uuid), bestie_cancel_group(uuid), bestie_mark_collected(uuid, text, text), bestie_door_check(uuid, boolean)
-- re-issues: bestie_activate_run(uuid, uuid)
-- =============================================================================
-- Nothing here is reachable by anon: anon still reaches exactly sixteen
-- functions. Every read of a setting is wrapped in coalesce. The one re-issue is
-- the newest definition with one branch added ("Decision 151, build 3").
--
-- Money. The database fixes every amount. The higher price is never charged
-- first and refunded: at the cut-off an unverified student counts as if the
-- desk will approve the ID (3 (g) as amended), so only what is certain is asked
-- for. Nothing is ever returned as money, only as studio credit.

-- ---- 1. What a group remembers about its money ---------------------------------
alter table bestie_groups
  -- The three prices, fixed when the group is created (a price is snapshotted).
  add column pair_cents       integer,
  add column group_cents      integer,
  add column regular_cents    integer,
  add column settled_at       timestamptz,
  add column settle_kind      text check (settle_kind in ('evening', 'hour', 'start')),
  add column settled_cents    integer,
  add column extra_paid_cents integer not null default 0 check (extra_paid_cents >= 0),
  add column credited_cents   integer not null default 0 check (credited_cents >= 0),
  add column owed_cents       integer not null default 0 check (owed_cents >= 0),
  add column released_seats   integer not null default 0,
  add column reminder_at      timestamptz,
  add column reminder_sent_at timestamptz,
  add column cancelled_at     timestamptz,
  add column cancelled_by     uuid;

alter table bestie_groups drop constraint bestie_groups_status_check;
alter table bestie_groups add constraint bestie_groups_status_check
  check (status in ('pending', 'paid', 'failed', 'abandoned', 'credited', 'cancelled'));

create index bestie_groups_unsettled_idx on bestie_groups (studio_id)
  where status = 'paid' and settled_at is null;

-- The desk's check of an ID at the door, per seat.
alter table bestie_seats
  add column door_check text check (door_check in ('ok', 'rejected')),
  add column door_by    uuid,
  add column door_at    timestamptz;

-- The prices are copied onto the group the moment it is created, so a later
-- change to the settings never reprices a group already bought. bestie_begin is
-- not touched. With no drop-in plan on sale the regular price falls back to the
-- pair price.
create function tg_bestie_group_prices()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare v_pair int; v_group int; v_reg int;
begin
  select coalesce(ss.bestie_price_pair_cents, 0), coalesce(ss.bestie_price_group_cents, 0)
    into v_pair, v_group
    from studio_settings ss where ss.studio_id = new.studio_id;
  v_reg := bestie_regular_price_run(new.studio_id);
  new.pair_cents    := coalesce(new.pair_cents, nullif(v_pair, 0), new.price_each_cents);
  new.group_cents   := coalesce(new.group_cents, nullif(v_group, 0), new.price_each_cents);
  new.regular_cents := coalesce(new.regular_cents, v_reg, greatest(new.pair_cents, new.group_cents));
  return new;
end $$;
create trigger bestie_groups_prices before insert on bestie_groups
  for each row execute function tg_bestie_group_prices();

-- ---- 2. The cut-off (3 (c), 6 (d)) ---------------------------------------------
-- The evening before, at the moment the studio decides flex classes, for core
-- and flex alike. A group paid after that settles 1 hour before the class, and
-- one paid inside the last hour settles when the class starts.
create function bestie_cutoff_run(p_group_id uuid)
returns table(cutoff_at timestamptz, kind text, reminder_at timestamptz)
language plpgsql stable security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; o class_occurrences%rowtype; s studio_settings%rowtype;
        v_tz text; v_evening timestamptz; v_paid timestamptz;
begin
  select * into g from bestie_groups where id = p_group_id;
  select * into o from class_occurrences where id = g.occurrence_id;
  if g.id is null or o.id is null then
    return query select null::timestamptz, null::text, null::timestamptz;
    return;
  end if;
  select * into s from studio_settings where studio_id = g.studio_id;
  select st.timezone into v_tz from studios st where st.id = g.studio_id;
  v_evening := case
    when coalesce(s.flex_deadline_mode, 'previous_day_at') = 'hours_before'
      then o.starts_at - make_interval(hours => coalesce(s.flex_deadline_hours, 12))
    else ((((o.starts_at at time zone v_tz)::date - 1) + coalesce(s.flex_deadline_time, time '20:00'))
          at time zone v_tz) end;
  v_paid := coalesce(g.paid_at, g.created_at);
  if v_paid < v_evening then
    return query select v_evening, 'evening'::text, o.starts_at - interval '3 hours';
  elsif v_paid < o.starts_at - interval '1 hour' then
    return query select o.starts_at - interval '1 hour', 'hour'::text, o.starts_at - interval '30 minutes';
  else
    return query select o.starts_at, 'start'::text, null::timestamptz;
  end if;
end $$;

-- ---- 3. The settled price ------------------------------------------------------
-- Students who have claimed and were not rejected at the door count: 3 or more
-- pay the group price each, exactly 2 the pair price each, and one alone the
-- regular price (3 (f)). A seat rejected at the door is the regular price.
-- A seat nobody claimed, or one whose booking was cancelled, costs nothing.
create function bestie_settle_amount_run(p_group_id uuid)
returns integer language sql stable security definer set search_path to 'public' as $$
  with g as (select * from bestie_groups where id = p_group_id),
       seats as (
         select coalesce(bs.door_check, '') = 'rejected' as rejected
           from bestie_seats bs
           join bookings b on b.id = bs.booking_id
          where bs.group_id = p_group_id
            and b.status in ('booked', 'attended', 'no_show')),
       n as (select count(*) filter (where not rejected)::int as students,
                    count(*) filter (where rejected)::int as rejected from seats)
  select (n.students * case when n.students >= 3 then g.group_cents
                            when n.students = 2 then g.pair_cents
                            else g.regular_cents end
          + n.rejected * g.regular_cents)::int
    from g, n;
$$;

-- One net figure (6 (b)): what was paid, less any credit already given back, is
-- compared with the settled price. More paid becomes studio credit; less paid
-- is owed. Returns the credit given now, in cents.
create function bestie_balance_run(p_group_id uuid, p_reason text)
returns integer language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; v_settled int; v_net int; v_credit int := 0;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null or g.status <> 'paid' then return 0; end if;
  v_settled := coalesce(bestie_settle_amount_run(g.id), 0);
  v_net := g.amount_cents + g.extra_paid_cents - g.credited_cents - v_settled;
  if v_net > 0 and g.host_member_id is not null then
    v_credit := v_net;
    insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
    values (g.studio_id, g.host_member_id, v_credit, g.currency, p_reason, g.payment_id);
  end if;
  update bestie_groups
     set settled_cents = v_settled,
         credited_cents = credited_cents + v_credit,
         owed_cents = greatest(0, -v_net),
         updated_at = now()
   where id = g.id;
  return v_credit;
end $$;

-- ---- 4. Settling at the cut-off (3 (c), 3 (d), 3 (e)) --------------------------
-- Once per group. Unclaimed seats go back to the class and the waitlist is
-- offered them. No seat is ever cancelled for an unpaid difference.
create function bestie_settle_run(p_group_id uuid)
returns text language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; o class_occurrences%rowtype; c record;
        v_released int := 0; v_credit int; v_claimed int;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null then return 'unknown_group'; end if;
  if g.status <> 'paid' then return 'not_paid'; end if;
  if g.settled_at is not null then return 'already_settled'; end if;
  select * into c from bestie_cutoff_run(g.id);
  if c.cutoff_at is null or c.cutoff_at > now() then return 'not_yet'; end if;
  select * into o from class_occurrences where id = g.occurrence_id for update;

  delete from bestie_seats where group_id = g.id and booking_id is null;
  get diagnostics v_released = row_count;

  update bestie_groups
     set settled_at = now(), settle_kind = c.kind, released_seats = v_released,
         reminder_at = c.reminder_at, updated_at = now()
   where id = g.id;
  v_credit := bestie_balance_run(g.id, 'bestie_settled');
  select * into g from bestie_groups where id = p_group_id;

  select count(*) into v_claimed
    from bestie_seats bs join bookings b on b.id = bs.booking_id
   where bs.group_id = g.id and b.status in ('booked', 'attended', 'no_show');

  if g.host_member_id is not null then
    if v_credit > 0 then
      perform queue_notification(g.studio_id, g.host_member_id, 'bestie_credit_back',
        jsonb_build_object(
          'class_name', coalesce(o.name, 'your class'),
          'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
          'students', v_claimed::text,
          'released', v_released::text,
          'settled', fmt_money(g.settled_cents, g.currency),
          'amount', fmt_money(v_credit, g.currency)),
        'bestie_credit_back:' || g.id::text);
    elsif g.owed_cents > 0 and c.kind <> 'start' then
      perform queue_notification(g.studio_id, g.host_member_id, 'bestie_pay_difference',
        jsonb_build_object(
          'class_name', coalesce(o.name, 'your class'),
          'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
          'students', v_claimed::text,
          'settled', fmt_money(g.settled_cents, g.currency),
          'paid', fmt_money(g.amount_cents + g.extra_paid_cents - g.credited_cents, g.currency),
          'amount', fmt_money(g.owed_cents, g.currency),
          'pay_url', member_portal_url(g.studio_id, '/bestie')),
        'bestie_pay_difference:' || g.id::text);
    end if;
  end if;

  if v_released > 0 and o.id is not null and o.status = 'scheduled' and o.starts_at > now() then
    perform offer_waitlist_seat(o.id);
  end if;
  return 'settled';
end $$;

-- A payment that lands on a group already paid: the difference, by link.
-- Anything paid beyond what is owed becomes studio credit. A payment on a group
-- the host has cancelled becomes studio credit in full.
create function bestie_topup_paid_run(p_group_id uuid, p_payment_id uuid)
returns text language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; v_amt int; v_ccy char(3); o class_occurrences%rowtype;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  select amount_cents, currency into v_amt, v_ccy from payments where id = p_payment_id;
  if g.id is null or coalesce(v_amt, 0) <= 0 then return 'nothing'; end if;
  if g.status = 'cancelled' then
    if g.host_member_id is not null then
      insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
      values (g.studio_id, g.host_member_id, v_amt, g.currency, 'bestie_group_cancelled', p_payment_id);
    end if;
    return 'credited';
  end if;
  update bestie_groups set extra_paid_cents = extra_paid_cents + v_amt, updated_at = now()
   where id = g.id;
  perform bestie_balance_run(g.id, 'bestie_settled');
  select * into o from class_occurrences where id = g.occurrence_id;
  if g.host_member_id is not null then
    perform queue_notification(g.studio_id, g.host_member_id, 'bestie_difference_paid',
      jsonb_build_object(
        'class_name', coalesce(o.name, 'your class'),
        'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
        'amount', fmt_money(v_amt, g.currency)),
      'bestie_difference_paid:' || p_payment_id::text);
  end if;
  return 'topup';
end $$;

-- The 5-minute job: settle every group whose cut-off has come, and send the
-- one reminder. Bounded to recent classes. Service only.
create function bestie_settle_sweep()
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare r record; v_settled int := 0; v_reminded int := 0; o class_occurrences%rowtype;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for r in
    select g.id from bestie_groups g
      join class_occurrences oc on oc.id = g.occurrence_id
     where g.status = 'paid' and g.settled_at is null
       and oc.starts_at > now() - interval '2 days'
       and (select c.cutoff_at from bestie_cutoff_run(g.id) c) <= now()
     order by oc.starts_at, g.id
  loop
    if bestie_settle_run(r.id) = 'settled' then v_settled := v_settled + 1; end if;
  end loop;

  for r in
    select g.* from bestie_groups g
      join class_occurrences oc on oc.id = g.occurrence_id
     where g.status = 'paid' and g.settled_at is not null and g.owed_cents > 0
       and g.reminder_at is not null and g.reminder_at <= now()
       and g.reminder_sent_at is null and oc.starts_at > now()
       and g.host_member_id is not null
     order by oc.starts_at, g.id
  loop
    select * into o from class_occurrences where id = r.occurrence_id;
    perform queue_notification(r.studio_id, r.host_member_id, 'bestie_pay_difference_reminder',
      jsonb_build_object(
        'class_name', coalesce(o.name, 'your class'),
        'bestie_when', bestie_when_run(o.starts_at, r.studio_id),
        'amount', fmt_money(r.owed_cents, r.currency),
        'pay_url', member_portal_url(r.studio_id, '/bestie')),
      'bestie_pay_difference_reminder:' || r.id::text);
    update bestie_groups set reminder_sent_at = now(), updated_at = now() where id = r.id;
    v_reminded := v_reminded + 1;
  end loop;
  return jsonb_build_object('settled', v_settled, 'reminded', v_reminded);
end $$;

-- ---- 5. What the host sees ------------------------------------------------------
create function bestie_group_money(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_member uuid;
begin
  select id into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', g.id,
             'cutoff_at', c.cutoff_at,
             'cutoff_when', bestie_when_run(c.cutoff_at, g.studio_id),
             'settled', g.settled_at is not null,
             'settled_cents', g.settled_cents,
             'paid_cents', g.amount_cents + g.extra_paid_cents - g.credited_cents,
             'owed_cents', g.owed_cents,
             'credited_cents', g.credited_cents,
             'released_seats', g.released_seats,
             'can_pay', g.settled_at is not null and g.owed_cents > 0
                        and exists (select 1 from studio_payment_providers pp
                                     where pp.studio_id = g.studio_id and pp.provider = 'xendit'),
             'can_cancel', g.settled_at is null and c.cutoff_at > now() and o.starts_at > now(),
             'currency', g.currency)
             order by o.starts_at, g.id), '[]'::jsonb)
      from bestie_groups g
      join class_occurrences o on o.id = g.occurrence_id
      cross join lateral bestie_cutoff_run(g.id) c
     where g.studio_id = p_studio_id and g.host_member_id = v_member
       and g.status = 'paid'
       and o.starts_at > now() - interval '1 day');
end $$;

-- ---- 6. "Pay the difference" (3 (e)) -------------------------------------------
-- The amount is what the database says is owed. Nothing is typed.
create function bestie_topup_begin(p_group_id uuid)
returns table(purchase_id uuid, amount_cents integer, currency character)
language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; v_pid uuid;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null or not exists (
       select 1 from members m where m.id = g.host_member_id and m.user_id = auth.uid()) then
    raise exception 'that is not your group' using errcode = 'PT403';
  end if;
  if g.status <> 'paid' or g.settled_at is null or g.owed_cents <= 0 then
    raise exception 'Nothing is owed on that group.' using errcode = 'PT409';
  end if;
  if not exists (select 1 from studio_payment_providers
                  where studio_id = g.studio_id and provider = 'xendit') then
    raise exception 'This studio is not set up to take online payments.' using errcode = 'PT409';
  end if;
  insert into xendit_purchases (studio_id, member_id, amount_cents, currency, bestie_group_id)
  values (g.studio_id, g.host_member_id, g.owed_cents, g.currency, g.id)
  returning id into v_pid;
  return query select v_pid, g.owed_cents, g.currency;
end $$;

-- ---- 7. The host's cancel (3 (o), 6 (e), 6 (i)) --------------------------------
-- Before the cut-off only. Every seat goes back to the class and the whole
-- amount returns as studio credit. The seats stop being Bestie seats, so they
-- do not count as anybody's first class.
create function bestie_cancel_group(p_group_id uuid)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; o class_occurrences%rowtype; c record; r record;
        v_ids uuid[]; v_host_name text; n int := 0;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null then raise exception 'no such group' using errcode = 'PT404'; end if;
  if not (exists (select 1 from members m where m.id = g.host_member_id and m.user_id = auth.uid())
          or coalesce(is_desk_up(g.studio_id), false)) then
    raise exception 'that is not your group' using errcode = 'PT403';
  end if;
  select * into c from bestie_cutoff_run(g.id);
  select * into o from class_occurrences where id = g.occurrence_id for update;
  if g.status <> 'paid' or g.settled_at is not null
     or c.cutoff_at is null or c.cutoff_at <= now() or o.starts_at <= now() then
    raise exception 'This group can no longer be cancelled.' using errcode = 'PT409';
  end if;

  select coalesce(array_agg(b.id order by bs.seat_no), '{}') into v_ids
    from bestie_seats bs join bookings b on b.id = bs.booking_id
   where bs.group_id = g.id and b.status in ('booked', 'pending_payment');
  select coalesce(nullif(m.preferred_name, ''), m.first_name) into v_host_name
    from members m where m.id = g.host_member_id;

  -- The seats are let go first, so the bookings below are ordinary bookings.
  delete from bestie_seats where group_id = g.id;

  for r in select b.id, b.member_id from bookings b where b.id = any (v_ids) loop
    update bookings set status = 'cancelled', cancelled_at = now(),
           cancelled_by = auth.uid(), is_late_cancel = false
     where id = r.id;
    update class_occurrences set booked_count = greatest(0, booked_count - 1) where id = o.id;
    n := n + 1;
    if r.member_id is distinct from g.host_member_id then
      perform queue_notification(g.studio_id, r.member_id, 'bestie_group_cancelled_bestie',
        jsonb_build_object(
          'class_name', coalesce(o.name, 'your class'),
          'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
          'host_name', coalesce(v_host_name, 'your host')),
        'bestie_group_cancelled_bestie:' || r.id::text);
    end if;
  end loop;

  update bestie_groups
     set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid(),
         share_token = null, credited_cents = credited_cents + amount_cents, owed_cents = 0,
         updated_at = now()
   where id = g.id;
  if g.host_member_id is not null then
    insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
    values (g.studio_id, g.host_member_id, g.amount_cents, g.currency, 'bestie_group_cancelled', g.payment_id);
    perform queue_notification(g.studio_id, g.host_member_id, 'bestie_group_cancelled',
      jsonb_build_object(
        'class_name', coalesce(o.name, 'your class'),
        'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
        'amount', fmt_money(g.amount_cents, g.currency)),
      'bestie_group_cancelled:' || g.id::text);
  end if;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (g.studio_id, auth.uid(), 'bestie.group_cancelled', 'bestie_groups', g.id,
          jsonb_build_object('seats', n, 'credit_cents', g.amount_cents));

  perform offer_waitlist_seat(o.id);
  return jsonb_build_object('ok', true, 'cancelled', n, 'credit_cents', g.amount_cents);
end $$;

-- ---- 8. The desk: "Mark collected" (3 (e), 6 (f)) ------------------------------
create function bestie_mark_collected(p_group_id uuid, p_method text, p_note text default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; v_pay uuid; v_amt int;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null then raise exception 'no such group' using errcode = 'PT404'; end if;
  if not coalesce(is_desk_up(g.studio_id), false) then
    raise exception 'front desk, managers and owners only' using errcode = 'PT403';
  end if;
  if g.status <> 'paid' or g.owed_cents <= 0 then
    raise exception 'Nothing is owed on that group.' using errcode = 'PT409';
  end if;
  if coalesce(p_method, '') not in ('cash', 'bank_transfer', 'card_terminal', 'gcash', 'other') then
    raise exception 'Choose how it was paid.' using errcode = 'PT409';
  end if;
  v_amt := g.owed_cents;
  insert into payments (studio_id, member_id, bestie_group_id, kind, amount_cents, currency,
                        status, provider, method, method_note, description, paid_at, recorded_by)
  values (g.studio_id, g.host_member_id, g.id, 'bestie', v_amt, g.currency,
          'succeeded', 'manual', p_method, nullif(btrim(coalesce(p_note, '')), ''),
          'Bestie Pass, the difference', now(), auth.uid())
  returning id into v_pay;
  update bestie_groups set extra_paid_cents = extra_paid_cents + v_amt, updated_at = now()
   where id = g.id;
  perform bestie_balance_run(g.id, 'bestie_settled');
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (g.studio_id, auth.uid(), 'bestie.difference_collected', 'bestie_groups', g.id,
          jsonb_build_object('amount_cents', v_amt, 'method', p_method, 'payment_id', v_pay));
  return jsonb_build_object('ok', true, 'amount_cents', v_amt, 'payment_id', v_pay);
end $$;

-- ---- 9. The desk: the ID at the door (3 (g) as amended, 6 (a), 6 (j)) ----------
-- "ID checked" saves the student as verified until the studio date, exactly like
-- a staff approval in build 2. "Not a student" makes that seat the regular price.
create function bestie_door_check(p_booking_id uuid, p_ok boolean)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare bs bestie_seats%rowtype; g bestie_groups%rowtype; v_until date; v_ok boolean := coalesce(p_ok, false);
begin
  select * into bs from bestie_seats where booking_id = p_booking_id for update;
  if bs.id is null then raise exception 'That is not a Bestie Pass seat.' using errcode = 'PT404'; end if;
  if not coalesce(is_desk_up(bs.studio_id), false) then
    raise exception 'front desk, managers and owners only' using errcode = 'PT403';
  end if;
  select * into g from bestie_groups where id = bs.group_id for update;
  if g.status <> 'paid' or bs.member_id is null then
    raise exception 'That seat is no longer part of a Bestie group.' using errcode = 'PT409';
  end if;

  update bestie_seats
     set door_check = case when v_ok then 'ok' else 'rejected' end,
         door_by = auth.uid(), door_at = now()
   where id = bs.id;

  if v_ok then
    v_until := student_verify_until_run(bs.studio_id, null);
    insert into member_students as ms (member_id, studio_id, verified, school, verified_until)
    values (bs.member_id, bs.studio_id, true, null, v_until)
    on conflict (member_id) do update
      set verified = true, verified_until = excluded.verified_until,
          studio_id = excluded.studio_id, updated_at = now();
    update student_checks
       set status = 'pass', decided_via = 'staff', decided_by = auth.uid(), decided_at = now(),
           verified_until = v_until
     where member_id = bs.member_id and status = 'unsure';
  else
    update member_students set verified = false, updated_at = now()
     where member_id = bs.member_id and verified;
    update student_checks
       set status = 'fail', decided_via = 'staff', decided_by = auth.uid(), decided_at = now()
     where member_id = bs.member_id and status = 'unsure';
  end if;

  -- Before the cut-off the answer simply waits for it. After, the price follows.
  if g.settled_at is not null then
    perform bestie_balance_run(g.id, 'bestie_settled');
  end if;
  select * into g from bestie_groups where id = bs.group_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (bs.studio_id, auth.uid(),
          case when v_ok then 'bestie.door_id_ok' else 'bestie.door_id_rejected' end,
          'bestie_seats', bs.id, jsonb_build_object('member_id', bs.member_id, 'group_id', g.id));
  return jsonb_build_object('ok', true, 'approved', v_ok, 'owed_cents', g.owed_cents,
                            'verified_until', v_until);
end $$;

-- ---- 10. Re-issued: bestie_activate_run, newest definition, one branch added ---
CREATE OR REPLACE FUNCTION public.bestie_activate_run(p_group_id uuid, p_payment_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare g bestie_groups%rowtype; v_occ class_occurrences%rowtype; v_host members%rowtype;
        v_own int; v_free int; v_bk uuid; v_rel jsonb; v_token text; v_freed int := 0;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null then return 'unknown_group'; end if;
  -- Decision 151, build 3: a payment on a group that is already settled is the
  -- difference (3 (e)); one on a group the host cancelled becomes studio credit.
  if g.status = 'cancelled' or (g.status = 'paid' and g.settled_at is not null) then
    return bestie_topup_paid_run(g.id, p_payment_id);
  end if;
  if g.status in ('paid', 'credited') then return 'already_' || g.status; end if;

  select * into v_occ from class_occurrences where id = g.occurrence_id for update;
  select * into v_host from members where id = g.host_member_id;

  -- This group's own live hold is already inside occurrence_seats_held.
  v_own := case when g.status = 'pending' and g.hold_until > now() then g.group_size else 0 end;
  v_free := coalesce(v_occ.capacity, 0) - occurrence_seats_taken(v_occ.id)
            - occurrence_seats_held(v_occ.id) + v_own;
  -- The host's own free first class on this class gives its seat back.
  if v_host.id is not null and exists (
       select 1 from bookings b
        where b.occurrence_id = v_occ.id and b.member_id = v_host.id
          and b.payment_source = 'comp' and b.status in ('booked', 'pending_payment')
          and exists (select 1 from guest_passes gp
                       where gp.guest_booking_id = b.id and gp.host_member_id is null)) then
    v_freed := 1;
  end if;

  if v_host.id is null or v_occ.id is null or v_occ.status <> 'scheduled'
     or v_occ.starts_at <= now() or v_free + v_freed < g.group_size
     or exists (select 1 from bookings b
                 where b.occurrence_id = v_occ.id and b.member_id = v_host.id
                   and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                   and b.payment_source is distinct from 'comp') then
    update bestie_groups
       set status = 'credited', hold_until = null, payment_id = p_payment_id,
           paid_at = now(), updated_at = now()
     where id = g.id;
    if v_host.id is not null then
      insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
      values (g.studio_id, v_host.id, g.amount_cents, g.currency, 'bestie_lost_seat', p_payment_id);
      perform queue_notification(g.studio_id, v_host.id, 'bestie_lost_seat',
        jsonb_build_object('amount', fmt_money(g.amount_cents, g.currency),
          'class_name', coalesce(v_occ.name, 'your class')),
        'bestie_lost_seat:' || g.id::text);
    end if;
    return 'credited';
  end if;

  v_token := encode(gen_random_bytes(18), 'hex');
  update bestie_groups
     set status = 'paid', hold_until = null, share_token = v_token,
         payment_id = p_payment_id, paid_at = now(), updated_at = now()
   where id = g.id;

  v_rel := bestie_release_free_first_run(g.studio_id, v_host.id);

  insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source)
  values (g.studio_id, v_occ.id, v_host.id, 'booked', 'member'::booking_source, 'group')
  returning id into v_bk;
  update bestie_seats
     set booking_id = v_bk, member_id = v_host.id, claimed_at = now()
   where group_id = g.id and seat_no = 1;
  update class_occurrences set booked_count = booked_count + 1 where id = v_occ.id;
  perform confirm_provisional_seats_run(v_occ.id);

  perform queue_notification(g.studio_id, v_host.id, 'bestie_host_paid',
    jsonb_build_object(
      'class_name', v_occ.name,
      'bestie_when', bestie_when_run(v_occ.starts_at, g.studio_id),
      'group_size', g.group_size::text,
      'amount', fmt_money(g.amount_cents, g.currency),
      'price_each', fmt_money(g.price_each_cents, g.currency),
      'share_url', member_portal_url(g.studio_id, '/bestie/join/' || v_token),
      'free_note_text', case when bestie_free_note_run(v_rel, g.currency) = '' then ''
                             else E'\n\n' || bestie_free_note_run(v_rel, g.currency) end,
      'free_note_html', case when bestie_free_note_run(v_rel, g.currency) = '' then ''
                             else '<p>' || bestie_free_note_run(v_rel, g.currency) || '</p>' end),
    'bestie_host_paid:' || g.id::text);
  return 'paid';
end $function$;

-- ---- 11. Emails ------------------------------------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('bestie_pay_difference', 'A small balance on your Bestie Pass, {first_name}',
'Hi {first_name},

Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group. The price for your group comes to {settled}, and you have paid {paid}.

That leaves {amount} to pay. You can pay it here:

{pay_url}

Everyone keeps their seat. If it is easier, you can also pay at the front desk before class.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group. The price for your group comes to {settled}, and you have paid {paid}.</p><p>That leaves {amount} to pay. You can pay it here:</p><p>{pay_url}</p><p>Everyone keeps their seat. If it is easier, you can also pay at the front desk before class.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 3. To the host at the cut-off when the settled price is more than was paid. Carries the pay link.'),
('bestie_pay_difference_reminder', 'A quick reminder about your Bestie Pass, {first_name}',
'Hi {first_name},

A quick reminder that {amount} is still to pay on your Bestie Pass for {class_name} on {bestie_when}. You can pay it here:

{pay_url}

Everyone keeps their seat. If it is not paid online, we will collect it at the front desk before class.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>A quick reminder that {amount} is still to pay on your Bestie Pass for {class_name} on {bestie_when}. You can pay it here:</p><p>{pay_url}</p><p>Everyone keeps their seat. If it is not paid online, we will collect it at the front desk before class.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 3. To the host once, before class, while the difference is still unpaid.'),
('bestie_difference_paid', 'Thank you, {first_name}. Your Bestie Pass is all paid',
'Hi {first_name},

Thank you! We have received {amount} for your Bestie Pass for {class_name} on {bestie_when}.

Your group is all set.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you! We have received {amount} for your Bestie Pass for {class_name} on {bestie_when}.</p><p>Your group is all set.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 3. To the host when the difference is paid by link.'),
('bestie_credit_back', 'Studio credit from your Bestie Pass, {first_name}',
'Hi {first_name},

Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group, and the price comes to {settled}.

You paid more than that, so {amount} is back on your account as studio credit. You can use it on your next class or plan.

Seats nobody claimed have gone back to the class.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group, and the price comes to {settled}.</p><p>You paid more than that, so {amount} is back on your account as studio credit. You can use it on your next class or plan.</p><p>Seats nobody claimed have gone back to the class.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 3. To the host at the cut-off when more was paid than the settled price. Studio credit, never money.'),
('bestie_group_cancelled', 'Your Bestie Pass group is cancelled, {first_name}',
'Hi {first_name},

Your Bestie Pass group for {class_name} on {bestie_when} is cancelled, as you asked.

The {amount} you paid is back on your account as studio credit. You can use it on your next class or plan.

We have let your besties know.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Your Bestie Pass group for {class_name} on {bestie_when} is cancelled, as you asked.</p><p>The {amount} you paid is back on your account as studio credit. You can use it on your next class or plan.</p><p>We have let your besties know.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 3. To the host when they cancel the group before the cut-off.'),
('bestie_group_cancelled_bestie', 'Your Bestie Pass class is cancelled, {first_name}',
'Hi {first_name},

{host_name} has cancelled the Bestie Pass group for {class_name} on {bestie_when}, so your seat is no longer booked.

There is nothing you need to do. We hope to see you in another class soon.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>{host_name} has cancelled the Bestie Pass group for {class_name} on {bestie_when}, so your seat is no longer booked.</p><p>There is nothing you need to do. We hope to see you in another class soon.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 3. To each bestie who had claimed a seat when the host cancels the group.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body, v.body_html
  from studios s
 cross join (values
  ('bestie_pay_difference', 'A small balance on your Bestie Pass, {first_name}',
'Hi {first_name},

Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group. The price for your group comes to {settled}, and you have paid {paid}.

That leaves {amount} to pay. You can pay it here:

{pay_url}

Everyone keeps their seat. If it is easier, you can also pay at the front desk before class.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group. The price for your group comes to {settled}, and you have paid {paid}.</p>
<p>That leaves {amount} to pay. You can pay it here:</p>
<p>{pay_url}</p>
<p>Everyone keeps their seat. If it is easier, you can also pay at the front desk before class.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('bestie_pay_difference_reminder', 'A quick reminder about your Bestie Pass, {first_name}',
'Hi {first_name},

A quick reminder that {amount} is still to pay on your Bestie Pass for {class_name} on {bestie_when}. You can pay it here:

{pay_url}

Everyone keeps their seat. If it is not paid online, we will collect it at the front desk before class.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>A quick reminder that {amount} is still to pay on your Bestie Pass for {class_name} on {bestie_when}. You can pay it here:</p>
<p>{pay_url}</p>
<p>Everyone keeps their seat. If it is not paid online, we will collect it at the front desk before class.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('bestie_difference_paid', 'Thank you, {first_name}. Your Bestie Pass is all paid',
'Hi {first_name},

Thank you! We have received {amount} for your Bestie Pass for {class_name} on {bestie_when}.

Your group is all set.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Thank you! We have received {amount} for your Bestie Pass for {class_name} on {bestie_when}.</p>
<p>Your group is all set.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('bestie_credit_back', 'Studio credit from your Bestie Pass, {first_name}',
'Hi {first_name},

Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group, and the price comes to {settled}.

You paid more than that, so {amount} is back on your account as studio credit. You can use it on your next class or plan.

Seats nobody claimed have gone back to the class.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Your Bestie Pass for {class_name} on {bestie_when} is now settled with {students} in your group, and the price comes to {settled}.</p>
<p>You paid more than that, so {amount} is back on your account as studio credit. You can use it on your next class or plan.</p>
<p>Seats nobody claimed have gone back to the class.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('bestie_group_cancelled', 'Your Bestie Pass group is cancelled, {first_name}',
'Hi {first_name},

Your Bestie Pass group for {class_name} on {bestie_when} is cancelled, as you asked.

The {amount} you paid is back on your account as studio credit. You can use it on your next class or plan.

We have let your besties know.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Your Bestie Pass group for {class_name} on {bestie_when} is cancelled, as you asked.</p>
<p>The {amount} you paid is back on your account as studio credit. You can use it on your next class or plan.</p>
<p>We have let your besties know.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('bestie_group_cancelled_bestie', 'Your Bestie Pass class is cancelled, {first_name}',
'Hi {first_name},

{host_name} has cancelled the Bestie Pass group for {class_name} on {bestie_when}, so your seat is no longer booked.

There is nothing you need to do. We hope to see you in another class soon.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>{host_name} has cancelled the Bestie Pass group for {class_name} on {bestie_when}, so your seat is no longer booked.</p>
<p>There is nothing you need to do. We hope to see you in another class soon.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
 ) v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 12. The job: joins the existing 5-minute group, so no new job start ------------
do $$
declare j bigint; v_cmd text;
begin
  select jobid, command into j, v_cmd from cron.job where jobname = 'studiior-every-5-min';
  if j is null then raise exception 'the 5-minute job is missing'; end if;
  if v_cmd <> 'select run_cron_group(array[''sweep_waitlist'',''sweep_cover_escalations''])' then
    raise exception 'the 5-minute job is not what this migration expects: %', v_cmd;
  end if;
  perform cron.alter_job(j, command :=
    'select run_cron_group(array[''sweep_waitlist'',''sweep_cover_escalations'',''bestie_settle_sweep''])');
end $$;

-- ---- 13. Grants, by OID. Nothing here is reachable by anon. -------------------------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('tg_bestie_group_prices', 'bestie_cutoff_run', 'bestie_settle_amount_run',
                                'bestie_balance_run', 'bestie_settle_run', 'bestie_topup_paid_run',
                                'bestie_settle_sweep', 'bestie_group_money', 'bestie_topup_begin',
                                'bestie_cancel_group', 'bestie_mark_collected', 'bestie_door_check',
                                'bestie_activate_run')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('bestie_group_money', 'bestie_topup_begin', 'bestie_cancel_group',
                     'bestie_mark_collected', 'bestie_door_check') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 13 then raise exception 'expected 13 functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like 'bestie%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Bestie function is reachable by anon';
  end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('bestie_activate_run', 'bestie_settle_run', 'bestie_balance_run',
                                'bestie_topup_paid_run', 'bestie_settle_sweep', 'bestie_cutoff_run',
                                'bestie_settle_amount_run')
              and has_function_privilege('authenticated', p.oid, 'execute')) then
    raise exception 'an internal Bestie function is reachable by a signed-in user';
  end if;
  if exists (select 1 from studio_settings where coalesce(bestie_enabled, false)) then
    raise exception 'Bestie Pass must be off for every studio after this migration';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
