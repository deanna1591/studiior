-- =============================================================================
-- 445: Decision 151, build 1. Bestie Pass: settings, the group checkout with
-- held seats, the share link, the claim with waiver, the first-class rule.
-- creates: bestie_seats_held_run(uuid), bestie_when_run(timestamptz, uuid), bestie_on_run(uuid), bestie_on(uuid), bestie_price_each_run(uuid, integer), bestie_regular_price_run(uuid), bestie_release_free_first_run(uuid, uuid), bestie_free_first_pending_run(uuid, uuid), bestie_offer(uuid), bestie_begin(uuid, uuid, integer), bestie_free_note_run(jsonb, text), bestie_activate_run(uuid, uuid), bestie_group_view(text), bestie_claim(text), bestie_my_groups(uuid), tg_bestie_seat_no_self_cancel()
-- re-issues: occurrence_seats_held(uuid, uuid), offer_waitlist_seat(uuid), sweep_waitlist(), member_has_had_free(uuid, uuid), xendit_activate_success_internal(uuid, text, text), xendit_fail_purchase_internal(uuid, text, text), daily_money_check(uuid), public_schedule(text, integer)
-- =============================================================================
-- Bestie Pass is OFF by default and every read of its settings is wrapped in
-- coalesce. No new anon grant: anon still reaches exactly sixteen functions.
-- The eight re-issues are the newest definitions with only the marked lines
-- changed ("Decision 151"). create or replace keeps each function's grants.

-- ---- 1. Settings: off by default, every read wrapped in coalesce ---------------
alter table studio_settings
  add column bestie_enabled           boolean not null default false,
  add column bestie_starts_on         date,
  add column bestie_ends_on           date,
  add column bestie_price_pair_cents     integer not null default 89000 check (bestie_price_pair_cents > 0),
  add column bestie_price_group_cents integer not null default 45000 check (bestie_price_group_cents > 0),
  add column bestie_verify_until      date default date '2027-07-31';

alter table studio_settings
  add constraint studio_settings_bestie_dates_ordered
  check (bestie_starts_on is null or bestie_ends_on is null or bestie_ends_on >= bestie_starts_on);

-- ---- 2. The group and its seats ------------------------------------------------
create table bestie_groups (
  id               uuid primary key default gen_random_uuid(),
  studio_id        uuid not null references studios(id) on delete cascade,
  host_member_id   uuid references members(id) on delete set null,
  occurrence_id    uuid not null references class_occurrences(id) on delete cascade,
  group_size       integer not null check (group_size between 2 and 6),
  price_each_cents integer not null check (price_each_cents > 0),
  amount_cents     integer not null check (amount_cents > 0),
  currency         char(3) not null,
  -- pending: checkout open, seats held until hold_until. paid: seats held until
  -- claimed. failed / abandoned: the checkout ended unpaid. credited: paid after
  -- the hold lapsed and the class had filled, so the amount became studio credit.
  status           text not null default 'pending'
                   check (status in ('pending', 'paid', 'failed', 'abandoned', 'credited')),
  hold_until       timestamptz,
  share_token      text unique,
  payment_id       uuid references payments(id) on delete set null,
  paid_at          timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index bestie_groups_occurrence_idx on bestie_groups (occurrence_id);
create index bestie_groups_host_idx on bestie_groups (host_member_id);

create table bestie_seats (
  id         uuid primary key default gen_random_uuid(),
  studio_id  uuid not null references studios(id) on delete cascade,
  group_id   uuid not null references bestie_groups(id) on delete cascade,
  seat_no    integer not null check (seat_no between 1 and 6),
  is_host    boolean not null default false,
  -- Null until a bestie claims the seat. A held seat has no name on it.
  booking_id uuid unique references bookings(id) on delete cascade,
  member_id  uuid references members(id) on delete set null,
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (group_id, seat_no)
);
create index bestie_seats_group_idx on bestie_seats (group_id);

alter table bestie_groups enable row level security;
alter table bestie_seats  enable row level security;
revoke all on bestie_groups, bestie_seats from public, anon, authenticated;
grant select on bestie_groups, bestie_seats to authenticated;
grant all on bestie_groups, bestie_seats to service_role;

-- Staff read them for the class list. Members reach their own through functions.
create policy bestie_groups_staff on bestie_groups for select to authenticated
  using (studio_id in (select auth_desk_studios()));
create policy bestie_seats_staff on bestie_seats for select to authenticated
  using (studio_id in (select auth_desk_studios()));

alter table xendit_purchases add column bestie_group_id uuid references bestie_groups(id) on delete set null;
alter table payments         add column bestie_group_id uuid references bestie_groups(id) on delete set null;

-- A purchase still has exactly one target (none for a save-only session). The
-- Bestie group joins the list, as each new target has before it.
alter table xendit_purchases drop constraint if exists xendit_purchases_one_target;
alter table xendit_purchases add constraint xendit_purchases_one_target check (
  (case when plan_id is not null then 1 else 0 end
 + case when product_order_id is not null then 1 else 0 end
 + case when booking_id is not null then 1 else 0 end
 + case when gift_card_id is not null then 1 else 0 end
 + case when private_occurrence_id is not null then 1 else 0 end
 + case when bestie_group_id is not null then 1 else 0 end)
  = case when kind = 'save' then 0 else 1 end);
create index payments_bestie_group_idx on payments (bestie_group_id) where bestie_group_id is not null;

-- A change to a hold changes "spaces left" on the public schedule (4 (a)).
create trigger bestie_groups_public_schedule_bust
  after insert or update or delete on bestie_groups
  for each row execute function tg_public_schedule_bust();
create trigger bestie_seats_public_schedule_bust
  after insert or update or delete on bestie_seats
  for each row execute function tg_public_schedule_bust();

-- ---- 3. Small readers ----------------------------------------------------------
-- The seats a Bestie group holds on a class with nobody on them yet: every
-- unclaimed seat of a paid group, and of a checkout still inside its 30 minutes.
create function bestie_seats_held_run(p_occurrence_id uuid)
returns integer language sql stable security definer set search_path to 'public' as $$
  select count(*)::int
    from bestie_groups g
    join bestie_seats bs on bs.group_id = g.id
   where g.occurrence_id = p_occurrence_id
     and bs.booking_id is null
     and (g.status = 'paid' or (g.status = 'pending' and g.hold_until > now()));
$$;

-- "Saturday 2 January at 7:00 AM", in the studio's own time and clock format.
create function bestie_when_run(p_ts timestamptz, p_studio_id uuid)
returns text language sql stable security definer set search_path to 'public' as $$
  select to_char(p_ts at time zone s.timezone, 'FMDay FMDD FMMonth') || ' at ' || fmt_clock_s(p_ts, p_studio_id)
    from studios s where s.id = p_studio_id;
$$;

-- On, and today is inside the dates a pass can be bought (4 (i)). Null is off.
create function bestie_on_run(p_studio_id uuid)
returns boolean language sql stable security definer set search_path to 'public' as $$
  select coalesce((
    select coalesce(ss.bestie_enabled, false)
           and (ss.bestie_starts_on is null or studio_today(p_studio_id) >= ss.bestie_starts_on)
           and (ss.bestie_ends_on   is null or studio_today(p_studio_id) <= ss.bestie_ends_on)
      from studio_settings ss where ss.studio_id = p_studio_id), false);
$$;

-- The price each, by group size. The database fixes it; nothing is typed.
create function bestie_price_each_run(p_studio_id uuid, p_size integer)
returns integer language sql stable security definer set search_path to 'public' as $$
  select case when p_size = 2 then coalesce(ss.bestie_price_pair_cents, 89000)
              else coalesce(ss.bestie_price_group_cents, 45000) end
    from studio_settings ss where ss.studio_id = p_studio_id;
$$;

-- 4 (d): the regular price is the studio's drop-in plan on sale now. Null when
-- there is none, and the page then hides the comparison.
create function bestie_regular_price_run(p_studio_id uuid)
returns integer language sql stable security definer set search_path to 'public' as $$
  select coalesce((plan_price_now_run(mp.id, now()) ->> 'list_cents')::int, mp.price_cents)
    from membership_plans mp
   where mp.studio_id = p_studio_id and mp.type = 'drop_in'
     and mp.status = 'active' and mp.visibility = 'public'
     and mp.restrictions ->> 'creator_campaign_id' is null
     and (mp.sale_starts_at is null or mp.sale_starts_at <= now())
     and (mp.sale_ends_at   is null or mp.sale_ends_at   >  now())
   order by mp.price_cents desc, mp.id
   limit 1;
$$;

-- 3 (i): a free first class the member has already booked is cancelled without
-- a fee. It is never a late cancel. A paid reservation fee becomes reservation
-- credit through the existing booking trigger (tg_reservation_credit).
create function bestie_release_free_first_run(p_studio_id uuid, p_member_id uuid)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare r record; n int := 0; v_fee int := 0; v_name text;
begin
  for r in
    select b.id, b.occurrence_id, o.name
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.studio_id = p_studio_id
       and b.payment_source = 'comp'
       and b.status in ('booked', 'pending_payment')
       and o.starts_at > now()
       and exists (select 1 from guest_passes gp
                    where gp.guest_booking_id = b.id and gp.host_member_id is null)
     order by o.starts_at, b.id
  loop
    v_fee := v_fee + coalesce((select sum(p.amount_cents - coalesce(p.refunded_cents, 0))::int
                                 from payments p
                                where p.booking_id = r.id and p.kind = 'reservation_fee'
                                  and p.status in ('succeeded', 'partially_refunded')), 0);
    update bookings
       set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid(),
           is_late_cancel = false
     where id = r.id;
    update class_occurrences set booked_count = greatest(0, booked_count - 1)
     where id = r.occurrence_id;
    n := n + 1;
    v_name := coalesce(v_name, r.name);
    perform offer_waitlist_seat(r.occurrence_id);
  end loop;
  return jsonb_build_object('cancelled', n, 'class_name', v_name, 'fee_kept_cents', v_fee);
end $$;

-- What a claim would cancel, for the screen. Reads only.
create function bestie_free_first_pending_run(p_studio_id uuid, p_member_id uuid)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object(
    'count', count(*)::int,
    'class_name', (array_agg(o.name order by o.starts_at, b.id))[1],
    'fee_cents', coalesce(sum((select sum(p.amount_cents - coalesce(p.refunded_cents, 0))
                                 from payments p
                                where p.booking_id = b.id and p.kind = 'reservation_fee'
                                  and p.status in ('succeeded', 'partially_refunded'))), 0)::int)
    from bookings b
    join class_occurrences o on o.id = b.occurrence_id
   where b.member_id = p_member_id and b.studio_id = p_studio_id
     and b.payment_source = 'comp'
     and b.status in ('booked', 'pending_payment')
     and o.starts_at > now()
     and exists (select 1 from guest_passes gp
                  where gp.guest_booking_id = b.id and gp.host_member_id is null);
$$;

-- ---- 4. The offer, for the Bestie Pass page ------------------------------------
-- For the member home: is the pass on sale right now. One cheap read.
create function bestie_on(p_studio_id uuid)
returns boolean language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not exists (select 1 from members m
                  where m.studio_id = p_studio_id and m.user_id = auth.uid()) then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  return bestie_on_run(p_studio_id);
end $$;

create function bestie_offer(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_member members%rowtype; v_set studio_settings%rowtype; v_ccy char(3); v_hide boolean;
begin
  select * into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member.id is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select * into v_set from studio_settings where studio_id = p_studio_id;
  select st.currency into v_ccy from studios st where st.id = p_studio_id;
  v_hide := coalesce(studio_hides_unstaffed(p_studio_id), false);

  if not bestie_on_run(p_studio_id) then
    return jsonb_build_object('on', false);
  end if;

  return jsonb_build_object(
    'on', true,
    'currency', v_ccy,
    'price_pair_cents', bestie_price_each_run(p_studio_id, 2),
    'price_group_cents', bestie_price_each_run(p_studio_id, 3),
    'regular_cents', bestie_regular_price_run(p_studio_id),
    'ends_on', v_set.bestie_ends_on,
    'waiver_ok', coalesce(member_waiver_current(v_member.id, p_studio_id), false),
    'online', exists (select 1 from studio_payment_providers
                       where studio_id = p_studio_id and provider = 'xendit'),
    'classes', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', c.id, 'name', c.name, 'starts_at', c.starts_at,
               'instructor', c.instructor, 'free', c.free)
               order by c.starts_at, c.id), '[]'::jsonb)
        from (
          select o.id, o.name, o.starts_at,
                 split_part(coalesce(i.display_name, ''), ' ', 1) as instructor,
                 o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id) as free
            from class_occurrences o
            left join instructors i on i.id = o.instructor_id
           where o.studio_id = p_studio_id
             and o.status = 'scheduled'
             and o.starts_at > now()
             and o.starts_at < now() + interval '45 days'
             and not coalesce(o.is_private, false)
             and not coalesce(o.hidden_from_members, false)
             and o.creator_campaign_id is null
             and month_published(p_studio_id, o.starts_at)
             and (not v_hide or o.staffing = 'assigned'
                  or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))
             and not exists (select 1 from bookings b
                              where b.occurrence_id = o.id and b.member_id = v_member.id
                                and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                                and b.payment_source is distinct from 'comp')
        ) c
       where c.free >= 2));
end $$;

-- ---- 5. Begin: the host starts the checkout ------------------------------------
-- The amount is fixed here. The seats are held from this moment for 30 minutes
-- (4 (b)), the same length as the Xendit session the app opens.
create function bestie_begin(p_studio_id uuid, p_occurrence_id uuid, p_size integer)
returns table(purchase_id uuid, group_id uuid, amount_cents integer, currency character)
language plpgsql security definer set search_path to 'public' as $$
declare v_member members%rowtype; v_occ class_occurrences%rowtype;
        v_each int; v_amount int; v_ccy char(3); v_free int; v_gid uuid; v_pid uuid; i int;
begin
  select * into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member.id is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  if not bestie_on_run(p_studio_id) then
    raise exception 'Bestie Pass is not available right now.' using errcode = 'PT409';
  end if;
  if not exists (select 1 from studio_payment_providers
                  where studio_id = p_studio_id and provider = 'xendit') then
    raise exception 'This studio is not set up to take online payments.' using errcode = 'PT409';
  end if;
  if p_size is null or p_size < 2 or p_size > 6 then
    raise exception 'A Bestie group is 2 to 6 students.' using errcode = 'PT409';
  end if;
  -- 4 (e): the host takes seat one, so the host signs first.
  if not coalesce(member_waiver_current(v_member.id, p_studio_id), false) then
    raise exception 'Please sign the waiver first.' using errcode = 'PT409', detail = 'waiver';
  end if;

  -- One open checkout per host: an older one stops holding seats.
  update bestie_groups set status = 'abandoned', hold_until = null, updated_at = now()
   where host_member_id = v_member.id and status = 'pending';

  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if v_occ.id is null or v_occ.studio_id <> p_studio_id then
    raise exception 'We could not find that class.' using errcode = 'PT404';
  end if;
  if v_occ.status <> 'scheduled' or v_occ.starts_at <= now()
     or coalesce(v_occ.is_private, false) or coalesce(v_occ.hidden_from_members, false)
     or v_occ.creator_campaign_id is not null
     or not month_published(p_studio_id, v_occ.starts_at) then
    raise exception 'That class cannot be booked.' using errcode = 'PT409';
  end if;
  if coalesce(studio_hides_unstaffed(p_studio_id), false) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    raise exception 'That class cannot be booked yet.' using errcode = 'PT409';
  end if;
  -- A free first class on this class is replaced by the Bestie seat (3 (i)).
  if exists (select 1 from bookings b
              where b.occurrence_id = p_occurrence_id and b.member_id = v_member.id
                and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                and b.payment_source is distinct from 'comp') then
    raise exception 'You are already booked on that class.' using errcode = 'PT409';
  end if;
  if exists (select 1 from bestie_groups g
              where g.occurrence_id = p_occurrence_id and g.host_member_id = v_member.id
                and g.status = 'paid') then
    raise exception 'You already have a Bestie group on that class.' using errcode = 'PT409';
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < p_size then
    raise exception 'That class has % spaces left, and your group needs %.', greatest(v_free, 0), p_size
      using errcode = 'PT409';
  end if;

  v_each   := bestie_price_each_run(p_studio_id, p_size);
  v_amount := v_each * p_size;
  select st.currency into v_ccy from studios st where st.id = p_studio_id;
  if coalesce(v_amount, 0) <= 0 then
    raise exception 'Bestie Pass has no price set.' using errcode = 'PT409';
  end if;

  insert into bestie_groups (studio_id, host_member_id, occurrence_id, group_size,
                             price_each_cents, amount_cents, currency, status, hold_until)
  values (p_studio_id, v_member.id, p_occurrence_id, p_size, v_each, v_amount, v_ccy,
          'pending', now() + interval '30 minutes')
  returning id into v_gid;
  for i in 1 .. p_size loop
    insert into bestie_seats (studio_id, group_id, seat_no, is_host)
    values (p_studio_id, v_gid, i, i = 1);
  end loop;

  insert into xendit_purchases (studio_id, member_id, amount_cents, currency, bestie_group_id)
  values (p_studio_id, v_member.id, v_amount, v_ccy, v_gid)
  returning id into v_pid;

  return query select v_pid, v_gid, v_amount, v_ccy;
end $$;

-- The sentence about a cancelled free first class, or nothing. One wording for
-- both emails, so the screen and the email say the same thing.
create function bestie_free_note_run(p_rel jsonb, p_currency text)
returns text language sql immutable set search_path to 'public' as $$
  select case
    when coalesce((p_rel ->> 'cancelled')::int, 0) = 0 then ''
    when coalesce((p_rel ->> 'fee_kept_cents')::int, 0) > 0 then
      'Your free first class has been cancelled at no charge, because Bestie Pass takes its place. '
      || 'The ' || fmt_money((p_rel ->> 'fee_kept_cents')::int, p_currency)
      || ' reservation fee you paid stays on your account as reservation credit.'
    else
      'Your free first class has been cancelled at no charge, because Bestie Pass takes its place.'
  end;
$$;

-- ---- 6. Activate: the payment landed -------------------------------------------
-- Internal. Called by xendit_activate_success_internal, which has already
-- written the payment. Books the host as seat one, keeps the other seats held
-- and makes the share link. If the hold lapsed and the class has since filled,
-- nobody is booked and the amount becomes studio credit (4 (b)).
create function bestie_activate_run(p_group_id uuid, p_payment_id uuid)
returns text language plpgsql security definer set search_path to 'public', 'extensions' as $$
declare g bestie_groups%rowtype; v_occ class_occurrences%rowtype; v_host members%rowtype;
        v_own int; v_free int; v_bk uuid; v_rel jsonb; v_token text; v_freed int := 0;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null then return 'unknown_group'; end if;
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
end $$;

-- ---- 7. The share link: view and claim -----------------------------------------
-- Signed-in only. The link itself opens a page that asks for sign-in first.
create function bestie_group_view(p_token text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; v_occ class_occurrences%rowtype; v_member members%rowtype;
        v_left int; v_pending jsonb;
begin
  if auth.uid() is null then
    raise exception 'sign in first' using errcode = 'PT401';
  end if;
  select * into g from bestie_groups
   where share_token = nullif(btrim(coalesce(p_token, '')), '') and status = 'paid';
  if g.id is null then return jsonb_build_object('found', false); end if;

  select * into v_occ from class_occurrences where id = g.occurrence_id;
  select * into v_member from members where studio_id = g.studio_id and user_id = auth.uid();
  select count(*)::int into v_left from bestie_seats where group_id = g.id and booking_id is null;
  if v_member.id is not null then
    v_pending := bestie_free_first_pending_run(g.studio_id, v_member.id);
  end if;

  return jsonb_build_object(
    'found', true,
    'group_id', g.id,
    'class_name', v_occ.name,
    'starts_at', v_occ.starts_at,
    'class_when', bestie_when_run(v_occ.starts_at, g.studio_id),
    'host_name', (select first_name from members where id = g.host_member_id),
    'group_size', g.group_size,
    'seats_left', v_left,
    'open', (v_occ.status = 'scheduled' and v_occ.starts_at > now()),
    'is_member', v_member.id is not null,
    'waiver_ok', case when v_member.id is null then false
                      else coalesce(member_waiver_current(v_member.id, g.studio_id), false) end,
    'mine', case when v_member.id is null then false else exists (
              select 1 from bestie_seats bs join bookings b on b.id = bs.booking_id
               where bs.group_id = g.id and bs.member_id = v_member.id
                 and b.status in ('booked','attended','no_show')) end,
    'already_booked', case when v_member.id is null then false else exists (
              select 1 from bookings b
               where b.occurrence_id = g.occurrence_id and b.member_id = v_member.id
                 and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                 and b.payment_source is distinct from 'comp'
                 and not exists (select 1 from bestie_seats bs where bs.booking_id = b.id)) end,
    'free_first_count', coalesce((v_pending ->> 'count')::int, 0),
    'free_first_fee_cents', coalesce((v_pending ->> 'fee_cents')::int, 0),
    'currency', g.currency);
end $$;

-- A bestie claims one held seat. Every refusal is decided before any write.
create function bestie_claim(p_token text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; v_occ class_occurrences%rowtype; v_member members%rowtype;
        v_seat bestie_seats%rowtype; v_bk uuid; v_rel jsonb;
begin
  if auth.uid() is null then
    raise exception 'sign in first' using errcode = 'PT401';
  end if;
  select * into g from bestie_groups
   where share_token = nullif(btrim(coalesce(p_token, '')), '') and status = 'paid'
   for update;
  if g.id is null then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select * into v_member from members where studio_id = g.studio_id and user_id = auth.uid();
  if v_member.id is null then
    return jsonb_build_object('ok', false, 'reason', 'no_member');
  end if;

  select * into v_occ from class_occurrences where id = g.occurrence_id for update;
  if v_occ.id is null or v_occ.status <> 'scheduled' or v_occ.starts_at <= now() then
    return jsonb_build_object('ok', false, 'reason', 'class_closed');
  end if;

  -- Already in this group: say so, change nothing.
  if exists (select 1 from bestie_seats bs join bookings b on b.id = bs.booking_id
              where bs.group_id = g.id and bs.member_id = v_member.id
                and b.status in ('booked','attended','no_show')) then
    return jsonb_build_object('ok', true, 'already', true, 'group_id', g.id);
  end if;

  -- 3 (j): the claim refuses until the waiver is signed.
  if not coalesce(member_waiver_current(v_member.id, g.studio_id), false) then
    return jsonb_build_object('ok', false, 'reason', 'waiver');
  end if;

  -- A seat on this class that is not their free first class stays as it is.
  if exists (select 1 from bookings b
              where b.occurrence_id = g.occurrence_id and b.member_id = v_member.id
                and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                and b.payment_source is distinct from 'comp') then
    return jsonb_build_object('ok', false, 'reason', 'already_booked');
  end if;
  -- A comp seat that is not a free first class (a staff comp) stays too.
  if exists (select 1 from bookings b
              where b.occurrence_id = g.occurrence_id and b.member_id = v_member.id
                and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                and b.payment_source = 'comp'
                and not exists (select 1 from guest_passes gp
                                 where gp.guest_booking_id = b.id and gp.host_member_id is null)) then
    return jsonb_build_object('ok', false, 'reason', 'already_booked');
  end if;

  select * into v_seat from bestie_seats
   where group_id = g.id and booking_id is null
   order by seat_no limit 1
   for update;
  if v_seat.id is null then
    return jsonb_build_object('ok', false, 'reason', 'no_seats');
  end if;

  -- Writes. 3 (i): a free first class already booked is cancelled without a fee.
  v_rel := bestie_release_free_first_run(g.studio_id, v_member.id);

  insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source)
  values (g.studio_id, g.occurrence_id, v_member.id, 'booked', 'member'::booking_source, 'group')
  returning id into v_bk;
  update bestie_seats
     set booking_id = v_bk, member_id = v_member.id, claimed_at = now()
   where id = v_seat.id;
  update class_occurrences set booked_count = booked_count + 1 where id = g.occurrence_id;
  update bestie_groups set updated_at = now() where id = g.id;
  perform confirm_provisional_seats_run(g.occurrence_id);

  perform queue_notification(g.studio_id, v_member.id, 'bestie_seat_claimed',
    jsonb_build_object(
      'class_name', v_occ.name,
      'bestie_when', bestie_when_run(v_occ.starts_at, g.studio_id),
      'host_name', coalesce((select first_name from members where id = g.host_member_id), 'your host'),
      'class_url', member_portal_url(g.studio_id, '/class/' || g.occurrence_id::text),
      'free_note_text', case when bestie_free_note_run(v_rel, g.currency) = '' then ''
                             else E'\n\n' || bestie_free_note_run(v_rel, g.currency) end,
      'free_note_html', case when bestie_free_note_run(v_rel, g.currency) = '' then ''
                             else '<p>' || bestie_free_note_run(v_rel, g.currency) || '</p>' end),
    'bestie_seat_claimed:' || g.id::text || ':' || v_member.id::text);

  return jsonb_build_object('ok', true, 'group_id', g.id, 'booking_id', v_bk,
    'free_first_cancelled', coalesce((v_rel ->> 'cancelled')::int, 0),
    'fee_kept_cents', coalesce((v_rel ->> 'fee_kept_cents')::int, 0));
end $$;

-- ---- 8. The host's groups -----------------------------------------------------
create function bestie_my_groups(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_member uuid;
begin
  select id into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', g.id, 'status', g.status,
             'class_name', o.name, 'starts_at', o.starts_at,
             'class_when', bestie_when_run(o.starts_at, g.studio_id),
             'occurrence_id', o.id,
             'group_size', g.group_size,
             'amount_cents', g.amount_cents, 'price_each_cents', g.price_each_cents,
             'currency', g.currency,
             'share_url', case when g.status = 'paid'
                               then member_portal_url(g.studio_id, '/bestie/join/' || g.share_token) end,
             'claimed', (select coalesce(jsonb_agg(jsonb_build_object(
                                  'name', coalesce(nullif(m.preferred_name, ''), m.first_name),
                                  'is_host', bs.is_host) order by bs.seat_no), '[]'::jsonb)
                           from bestie_seats bs
                           join bookings b on b.id = bs.booking_id
                           join members m on m.id = bs.member_id
                          where bs.group_id = g.id and b.status in ('booked','attended','no_show')),
             'seats_left', (select count(*)::int from bestie_seats bs
                             where bs.group_id = g.id and bs.booking_id is null))
             order by o.starts_at, g.id), '[]'::jsonb)
      from bestie_groups g
      join class_occurrences o on o.id = g.occurrence_id
     where g.studio_id = p_studio_id and g.host_member_id = v_member
       and g.status in ('paid', 'credited')
       and o.starts_at > now() - interval '1 day');
end $$;

-- ---- 9. The cancel guard (4 (h)) -----------------------------------------------
-- cancel_booking is not touched. A member cannot cancel their own Bestie seat;
-- staff, the studio's own jobs and an account deletion still can.
create function tg_bestie_seat_no_self_cancel()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.status in ('cancelled', 'late_cancelled')
     and old.status is distinct from new.status
     and exists (select 1 from bestie_seats bs where bs.booking_id = new.id)
     and exists (select 1 from members m where m.id = new.member_id and m.user_id = auth.uid())
     and not coalesce(is_desk_up(new.studio_id), false)
     and not is_service_context()
     and coalesce(current_setting('studiior.account_deleting', true), '') <> '1' then
    raise exception 'A Bestie Pass seat cannot be cancelled here. Please ask the front desk.'
      using errcode = 'PT409';
  end if;
  return new;
end $$;
create trigger bookings_bestie_no_self_cancel
  before update of status on bookings
  for each row execute function tg_bestie_seat_no_self_cancel();

-- ---- 10. Re-issued functions: newest definitions, only the marked lines changed ----
CREATE OR REPLACE FUNCTION public.occurrence_seats_held(p_occurrence_id uuid, p_exclude_member uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select (select count(*)::int
    from waitlist_offers w
    join bookings b on b.id = w.booking_id
   where w.occurrence_id = p_occurrence_id
     and w.outcome is null
     and w.expires_at > now()
     and (p_exclude_member is null or b.member_id <> p_exclude_member))
         -- Decision 151, 3 (b): plus the seats a Bestie group holds with nobody on them yet.
         + bestie_seats_held_run(p_occurrence_id);
$function$;

CREATE OR REPLACE FUNCTION public.offer_waitlist_seat(p_occurrence_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare occ class_occurrences%rowtype; st studio_settings%rowtype; v_next bookings%rowtype;
  v_mins int; v_window int;
begin
  select * into occ from class_occurrences where id = p_occurrence_id for update;
  if not found or occ.status <> 'scheduled' then return false; end if;
  select * into st from studio_settings where studio_id = occ.studio_id;
  if not coalesce(st.waitlist_enabled, true) then return false; end if;

  -- One offer at a time: a pending offer already holds this occurrence's turn.
  if exists (select 1 from waitlist_offers
              where occurrence_id = occ.id and outcome is null) then
    return false;
  end if;
  -- Only when a seat is actually free.
  -- Decision 151, 3 (b): a seat a Bestie group holds is not free.
  if occurrence_seats_taken(occ.id) + bestie_seats_held_run(occ.id) >= occ.capacity then return false; end if;

  select * into v_next from bookings
   where occurrence_id = occ.id and status = 'waitlisted'
   -- Decision 133: a paying member waiting goes before a coach's join.
   order by coalesce(is_join, false), waitlist_position
   limit 1;
  if not found then return false; end if;

  -- §4.3: min(window, minutes_to_start − cutoff); under 15 no offer is made.
  v_mins   := floor(extract(epoch from occ.starts_at - now()) / 60)::int;
  v_window := least(coalesce(st.waitlist_offer_window_minutes, 120),
                    v_mins - coalesce(st.waitlist_cutoff_minutes, 60));
  if v_window < 15 then
    return false;   -- a ten-minute window at 6am is not a real opportunity
  end if;

  insert into waitlist_offers (studio_id, booking_id, occurrence_id, expires_at)
  values (occ.studio_id, v_next.id, occ.id, now() + make_interval(mins => v_window));
  return true;   -- the insert trigger sends the offer
end $function$;

CREATE OR REPLACE FUNCTION public.sweep_waitlist()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; v_expired int := 0; v_closed int := 0; v_offered int := 0;
begin
  if not is_service_context() then
    raise exception 'the waitlist sweep is a background job' using errcode = 'PT403';
  end if;

  -- 1. EXPIRE (§4.2 step 5). A pending offer past its window closes, and the
  --    member who let it pass leaves the front — the same effect as a decline,
  --    so FIFO moves on rather than re-offering the same person forever.
  for r in
    select w.id as offer_id, w.booking_id, w.occurrence_id
      from waitlist_offers w
     where w.outcome is null and w.expires_at < now()
  loop
    update waitlist_offers set outcome = 'expired', responded_at = now() where id = r.offer_id;
    update bookings set status = 'cancelled', cancelled_at = now()
     where id = r.booking_id and status = 'waitlisted';
    update class_occurrences set waitlist_count = greatest(0, waitlist_count - 1)
     where id = r.occurrence_id;
    v_expired := v_expired + 1;
  end loop;

  -- 2. CUTOFF (§4.4). Inside waitlist_cutoff_minutes, promotions stop: every
  --    remaining waitlisted entry is closed with a "didn't get in" notice, and
  --    any still-pending offer is voided. The seat is already open to general
  --    booking (there is no hold), so that half of §4.4 is a no-op today.
  for r in
    select b.id as booking_id, b.occurrence_id
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      left join studio_settings st on st.studio_id = b.studio_id
     where b.status = 'waitlisted'
       and o.status = 'scheduled'
       and now() >= o.starts_at - make_interval(mins => coalesce(st.waitlist_cutoff_minutes, 60))
       and now() <  o.starts_at + interval '2 hours'
  loop
    perform queue_waitlist_missed(r.booking_id);
    update bookings set status = 'cancelled', cancelled_at = now() where id = r.booking_id;
    update class_occurrences set waitlist_count = greatest(0, waitlist_count - 1)
     where id = r.occurrence_id;
    update waitlist_offers set outcome = 'closed', responded_at = now()
     where occurrence_id = r.occurrence_id and outcome is null;
    v_closed := v_closed + 1;
  end loop;

  -- 3. PROMOTE (§4.2 cascade). A free seat with waiters and no pending offer,
  --    OUTSIDE the cutoff, gets the next offer. This is how an expiry and a
  --    decline cascade, and how a capacity increase is picked up.
  for r in
    select distinct o.id as occurrence_id
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      left join studio_settings st on st.studio_id = o.studio_id
     where b.status = 'waitlisted'
       and o.status = 'scheduled'
       -- Decision 151, 3 (b): a seat a Bestie group holds is not free.
       and occurrence_seats_taken(o.id) + bestie_seats_held_run(o.id) < o.capacity
       and now() < o.starts_at - make_interval(mins => coalesce(st.waitlist_cutoff_minutes, 60))
       and not exists (select 1 from waitlist_offers w
                        where w.occurrence_id = o.id and w.outcome is null)
  loop
    if offer_waitlist_seat(r.occurrence_id) then v_offered := v_offered + 1; end if;
  end loop;

  insert into job_runs (job_key, run_for, status, finished_at)
  values ('waitlist', current_date, 'done', now())
  on conflict (job_key, run_for) do update
     set attempts = job_runs.attempts + 1, started_at = now(),
         status = 'done', finished_at = now();

  return jsonb_build_object('expired', v_expired, 'closed', v_closed, 'offered', v_offered);
end $function$;

CREATE OR REPLACE FUNCTION public.member_has_had_free(p_studio_id uuid, p_member_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- "Had a free class" is a comp seat the member actually holds or used: a free
  -- first class is a comp booking (book_first_free writes both the comp booking
  -- AND the host-null pass), so the comp booking in a used state IS the test. A
  -- TIMELY-cancelled comp ('cancelled') is not counted — the gate restores it —
  -- so a lingering host-null pass must NOT be read as "had free" on its own.
  -- Decision 36 (a): a late-cancelled comp seat the studio returned is not counted.
  select exists (
    select 1 from bookings b
     where b.member_id = p_member_id and b.studio_id = p_studio_id
       and b.payment_source = 'comp'
       and b.status in ('booked','attended','no_show','late_cancelled')
       and not (b.status = 'late_cancelled'
                and exists (select 1 from credit_ledger cl where cl.booking_id = b.id
                             and cl.reason = 'cancellation_refund')))
  -- Decision 134 (g): a creator session booked, attended or missed is the
  -- person's free class. Cancelled, or a session that did not run, is not.
  or exists (
    select 1 from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.studio_id = p_studio_id
       and o.creator_campaign_id is not null
       and b.status in ('booked','attended','no_show'))
  -- Decision 151, 3 (i): a Bestie seat booked, attended or missed is the
  -- person's first class, so a second account cannot claim a free class.
  or exists (
    select 1 from bookings b
      join bestie_seats bs on bs.booking_id = b.id
     where b.member_id = p_member_id and b.studio_id = p_studio_id
       and b.status in ('booked','attended','no_show'));
$function$;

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

  -- Decision 131: a save-only session buys nothing. Its token was noted
  -- (xendit_note_token_run) before this call.
  if p.kind = 'save' then
    update xendit_purchases
       set status = 'succeeded', xendit_payment_id = nullif(p_payment_id, ''),
           completed_at = now(), failure_reason = null, updated_at = now()
     where id = p_purchase_id;
    return 'saved';
  end if;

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

  elsif p.bestie_group_id is not null then
    -- Decision 151: a Bestie Pass group. The payment is linked to its group
    -- (4 (g)); bestie_activate_run books the host and keeps the other seats held.
    insert into payments (studio_id, member_id, bestie_group_id, kind, amount_cents, currency,
                          status, provider, source, reference, description, paid_at)
    values (p.studio_id, p.member_id, p.bestie_group_id, 'bestie', p.amount_cents, p.currency,
            'succeeded', v_prov, v_src, v_ref, 'Bestie Pass', now())
    returning id into v_pay_id;
    perform bestie_activate_run(p.bestie_group_id, v_pay_id);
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
        -- Decision 131: an automatic renewal, or a checkout that saved its
        -- method, renews automatically from here on.
        if v_ms is not null and (p.kind = 'renewal' or coalesce(p.save_method, false)) then
          update memberships
             set auto_renew = auto_renew or exists (
                   select 1 from member_payment_methods pm
                    where pm.studio_id = p.studio_id and pm.member_id = p.member_id
                      and pm.status = 'active'),
                 last_charge_at = case when p.kind = 'renewal' then now() else last_charge_at end,
                 last_charge_ok = case when p.kind = 'renewal' then true else last_charge_ok end,
                 last_charge_note = case when p.kind = 'renewal' then null else last_charge_note end,
                 updated_at = now()
           where id = v_ms;
          if p.kind = 'renewal' then
            update payments set source = 'auto_renew' where id = v_pay_id;
          end if;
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

CREATE OR REPLACE FUNCTION public.xendit_fail_purchase_internal(p_purchase_id uuid, p_status text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p xendit_purchases%rowtype; o product_orders%rowtype; prod products%rowtype; n int;
begin
  select * into p from xendit_purchases where id = p_purchase_id for update;
  if p.id is null or p.status in ('succeeded') then return; end if;

  update xendit_purchases
     set status = p_status, failure_reason = p_reason, completed_at = now(), updated_at = now()
   where id = p_purchase_id and status = 'pending';

  -- Decision 131: a save-only session buys nothing; nobody is emailed.
  if p.kind = 'save' then
    return;
  end if;
  -- Decision 131: a failed automatic charge is counted and told once, by
  -- auto_renew_failed_run (never the checkout's xendit_purchase_failed).
  if p.kind = 'renewal' then
    if p.status = 'pending' then
      perform auto_renew_failed_run(p.id, p_reason);
    end if;
    return;
  end if;

  if p.booking_id is not null then
    -- Decision 103(e): release the held seat at once rather than waiting for the
    -- sweep. No email (the class page tells the member "Your spot wasn't held.").
    if exists (select 1 from bookings b where b.id = p.booking_id and b.status = 'pending_payment') then
      perform set_config('studiior.hold_release', '1', true);
      perform cancel_booking(p.booking_id);
      perform set_config('studiior.hold_release', '', true);
    end if;
    return;
  elsif p.private_occurrence_id is not null then
    -- Decision 116: an unpaid private is released (room and coach freed). No email.
    perform private_release_run(p.private_occurrence_id);
    return;
  elsif p.gift_card_id is not null then
    -- Decision 110: the gift was never issued (payment failed). Void the pending
    -- card so a later card is minted fresh; nobody is emailed.
    update gift_cards set status = 'void', voided_at = now(), void_reason = coalesce(p_reason, 'payment failed')
     where id = p.gift_card_id and status = 'pending';
    return;
  elsif p.bestie_group_id is not null then
    -- Decision 151, 4 (f): the hold is released at once, and the host gets the
    -- same failed email, named.
    update bestie_groups set status = 'failed', hold_until = null, updated_at = now()
     where id = p.bestie_group_id and status = 'pending';
    perform xendit_failed_notice_run(p_purchase_id, 'Bestie Pass');
    return;
  elsif p.product_order_id is not null then
    select * into o from product_orders where id = p.product_order_id for update;
    update product_orders set status = 'cancelled'
     where id = p.product_order_id and status in ('reserved', 'pending');
    get diagnostics n = row_count;
    if n = 1 then
      select * into prod from products where id = o.product_id for update;
      if prod.track_stock then
        update products set stock = stock + o.quantity where id = prod.id;
        insert into stock_movements (studio_id, product_id, delta, reason, order_id)
        values (p.studio_id, prod.id, o.quantity, 'release', o.id);
      end if;
    end if;
    -- Decision 118 (c): a recipient or nothing, held 2 hours.
    perform xendit_failed_notice_run(p_purchase_id, (select name from products where id = o.product_id));
  else
    -- Decision 88 (e): the checkout's held seat goes with its checkout, unless
    -- a newer checkout for the same seat is still open.
    if p.hold_booking_id is not null
       and exists (select 1 from bookings b where b.id = p.hold_booking_id
                     and b.status = 'pending_payment' and b.hold_reason = 'checkout')
       and not exists (select 1 from xendit_purchases x2
                        where x2.hold_booking_id = p.hold_booking_id
                          and x2.id <> p.id and x2.status = 'pending') then
      perform set_config('studiior.hold_release', '1', true);
      perform cancel_booking(p.hold_booking_id);
      perform set_config('studiior.hold_release', '', true);
    end if;
    -- Decision 118 (c): a recipient or nothing, held 2 hours, never when superseded.
    perform xendit_failed_notice_run(p_purchase_id, (select name from membership_plans where id = p.plan_id));
  end if;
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
       -- Decision 151, 4 (g): a Bestie payment is attached to its group.
       and p.bestie_group_id is null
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
    union all
    -- 23. Decision 134 (p) part 9: a creator read that did not work or did not run.
    select z.x from (select creator_read_alert_run(p_studio_id, now()) as x) z where z.x is not null
    union all
    -- 24. Decision 150 (3): the AI cap was reached since yesterday's 7:00. Said once.
    select 'AI reached its $' || to_char(c.cap_cents / 100.0, 'FM990.00') || ' for the month, so the app shows its own wording. You can change the cap in Settings, Communications.'
      from ai_caps c join studios st on st.id = c.studio_id
     where c.studio_id = p_studio_id and c.cap_cents > 0
       and c.capped_at <= (studio_today(p_studio_id) + time '07:00') at time zone st.timezone
       and c.capped_at >  (studio_today(p_studio_id) - 1 + time '07:00') at time zone st.timezone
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

CREATE OR REPLACE FUNCTION public.public_schedule(p_slug text, p_days integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio   studios%rowtype;
  v_tz       text;
  v_window   int;
  v_days     int;
  v_from     timestamptz;
  v_to       timestamptz;
  v_cached   jsonb;
  v_payload  jsonb;
  v_classes  jsonb;
  v_state    text;
  v_next_pub timestamptz;
  v_next_any timestamptz;
  v_next_from text;
  v_limit    int := 40;   -- the fallback's "next N classes" cap (bounded for anon)
  v_name_mode text;
  v_fmt text;
  v_guar boolean;         -- 22c: does the studio run guarantees (drives the embed tint)
  v_gift boolean;
  v_priv boolean;         -- 116(c): the embed links to the private sessions page         -- 110(a): the embed links to the gift page when gift cards are on
  -- Decision 123 (d): read once for the whole build, not once per class.
  v_hide     boolean;     -- studio_hides_unstaffed, as the helper returns it
  v_flex_on  boolean;     -- flex_enabled (Decision 21's switch)
  v_flex_min int;         -- the studio's flex minimum
  v_core_min int;         -- the studio's core minimum
  v_in       boolean;
begin
  select * into v_studio from studios where slug = lower(p_slug) and status = 'active';
  if not found then
    return jsonb_build_object('found', false);
  end if;
  v_tz := v_studio.timezone;

  select coalesce(booking_window_days, 30) into v_window
    from studio_settings where studio_id = v_studio.id;
  v_window := coalesce(v_window, 30);
  select coalesce(public_instructor_name, 'first') into v_name_mode
    from studio_settings where studio_id = v_studio.id;
  v_name_mode := coalesce(v_name_mode, 'first');
  select coalesce(time_format, '24h') into v_fmt
    from studio_settings where studio_id = v_studio.id;
  v_fmt := coalesce(v_fmt, '24h');
  select coalesce(guarantees_enabled, false) into v_guar
    from studio_settings where studio_id = v_studio.id;
  v_guar := coalesce(v_guar, false);
  select coalesce(gift_enabled, false) into v_gift
    from studio_settings where studio_id = v_studio.id;
  v_gift := coalesce(v_gift, false);
  select coalesce(private_sessions_enabled, false) into v_priv
    from studio_settings where studio_id = v_studio.id;
  v_priv := coalesce(v_priv, false);
  select coalesce(flex_enabled, false), flex_min_bookings, core_min_bookings
    into v_flex_on, v_flex_min, v_core_min
    from studio_settings where studio_id = v_studio.id;
  v_flex_on := coalesce(v_flex_on, false);
  v_days := least(greatest(coalesce(p_days, v_window), 1), v_window);

  select payload into v_cached
    from public_schedule_cache
   where slug = v_studio.slug and days = v_days
     and computed_at > now() - interval '5 minutes';
  if v_cached is not null then
    return v_cached;
  end if;

  v_from := (date_trunc('day', now() at time zone v_tz)) at time zone v_tz;
  v_to   := (date_trunc('day', now() at time zone v_tz) + make_interval(days => v_days)) at time zone v_tz;

  v_hide := studio_hides_unstaffed(v_studio.id);

  with base as materialized (
      select o.starts_at, o.staffing, o.booked_count,
             date_trunc('month', o.starts_at at time zone v_tz) as m
        from class_occurrences o
       where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
         and o.starts_at >= v_from and o.starts_at < v_to),
    pm as materialized (
      -- Decision 123 (d): the month-published and opened-early flags, read once
      -- per month that has a class in range. class_open_without_coach depends
      -- on the month and on whether anyone is booked, so it is read for both.
      select b.m,
             month_published(v_studio.id, min(b.starts_at))             as pub,
             class_open_without_coach(v_studio.id, min(b.starts_at), 0) as open_empty,
             class_open_without_coach(v_studio.id, min(b.starts_at), 1) as open_booked
        from base b group by b.m)
  select exists (
    select 1 from base b join pm on pm.m = b.m
     where pm.pub
       and (b.staffing = 'assigned' or not v_hide
            or case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end))
    into v_in;

  if v_in then
    v_state := 'in_window';
  else
    with base as materialized (
        select o.starts_at, o.staffing, o.booked_count,
               date_trunc('month', o.starts_at at time zone v_tz) as m
          from class_occurrences o
         where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
           and o.starts_at >= v_to),
      pm as materialized (
      -- Decision 123 (d): the month-published and opened-early flags, read once
      -- per month that has a class in range. class_open_without_coach depends
      -- on the month and on whether anyone is booked, so it is read for both.
      select b.m,
             month_published(v_studio.id, min(b.starts_at))             as pub,
             class_open_without_coach(v_studio.id, min(b.starts_at), 0) as open_empty,
             class_open_without_coach(v_studio.id, min(b.starts_at), 1) as open_booked
        from base b group by b.m)
    select min(b.starts_at) into v_next_pub
      from base b join pm on pm.m = b.m
     where pm.pub
       and (b.staffing = 'assigned' or not v_hide
            or case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end);
    if v_next_pub is not null then
      v_state    := 'upcoming';
      v_next_from := to_char(v_next_pub at time zone v_tz, 'YYYY-MM-DD');
    else
      select min(o.starts_at) into v_next_any
        from class_occurrences o
       where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
         and o.starts_at >= v_from;
      if v_next_any is not null then
        v_state    := 'unpublished';
        v_next_from := to_char(v_next_any at time zone v_tz, 'YYYY-MM-DD');
      else
        v_state := 'empty';
      end if;
    end if;
  end if;

  if v_state in ('in_window', 'upcoming') then
    with base as materialized (
        select o.*, date_trunc('month', o.starts_at at time zone v_tz) as m
          from class_occurrences o
         where o.studio_id = v_studio.id
           and o.status = 'scheduled' and not o.hidden_from_members
           and o.starts_at >= v_from
           and (v_state = 'upcoming' or o.starts_at < v_to)),
      pm as materialized (
      -- Decision 123 (d): the month-published and opened-early flags, read once
      -- per month that has a class in range. class_open_without_coach depends
      -- on the month and on whether anyone is booked, so it is read for both.
      select b.m,
             month_published(v_studio.id, min(b.starts_at))             as pub,
             class_open_without_coach(v_studio.id, min(b.starts_at), 0) as open_empty,
             class_open_without_coach(v_studio.id, min(b.starts_at), 1) as open_booked
        from base b group by b.m),
      sel as materialized (
        select b.*,
               case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end as open_nc
          from base b join pm on pm.m = b.m
         where pm.pub
       and (b.staffing = 'assigned' or not v_hide
            or case when coalesce(b.booked_count, 0) > 0 then pm.open_booked else pm.open_empty end)
         order by b.starts_at
         limit case when v_state = 'upcoming' then v_limit else null end),
      paid as (
        -- Every class's paid count in one grouped read (occurrence_paid_count_run's rule).
        select b.occurrence_id as occ, count(*)::int as n
          from bookings b
          join sel on sel.id = b.occurrence_id
         where b.status in ('booked','attended','no_show','pending_payment')
           -- Decision 133: a coach's join booking never counts.
           and not coalesce(b.is_join, false)
           and not (coalesce(b.payment_source = 'drop_in', false)
                    and not exists (select 1 from payments pmt
                                     where pmt.booking_id = b.id
                                       and pmt.status in ('succeeded','partially_refunded')))
         group by b.occurrence_id),
      held as (
        -- Every class's held waitlist seats in one grouped read (occurrence_seats_held's rule).
        select w.occurrence_id as occ, count(*)::int as n
          from waitlist_offers w
          join bookings b on b.id = w.booking_id
          join sel on sel.id = w.occurrence_id
         where w.outcome is null
           and w.expires_at > now()
         group by w.occurrence_id),
      bheld as (
        -- Decision 151, 4 (a): every class's Bestie held seats in one grouped
        -- read (bestie_seats_held_run's rule).
        select g.occurrence_id as occ, count(*)::int as n
          from bestie_groups g
          join bestie_seats bs on bs.group_id = g.id
          join sel on sel.id = g.occurrence_id
         where bs.booking_id is null
           and (g.status = 'paid' or (g.status = 'pending' and g.hold_until > now()))
         group by g.occurrence_id),
      fx as (
        -- The flex state of every class in one pass: occurrence_guarantee_run's
        -- tier and minimum, and late_flex_book_by_run's book-by time, as
        -- occurrence_flex_state_run returned them one class at a time.
        select t.id,
               (t.eff = 'flex')                                      as is_flex,
               coalesce(paid.n, 0)                                   as paid_count,
               case
                 when t.eff = 'always' then 0
                 when t.eff = 'core'
                   then coalesce(t.core_min_bookings, t.ser_core_min, v_core_min, 1)
                 -- Decision 129: a class held open behind a running class has a minimum of 1.
                 when t.held_open_until is not null then 1
                 else coalesce(t.minimum_bookings, t.ser_min, v_flex_min, 1)
               end                                                   as min_bookings,
               (t.flex_reached_minimum_at is not null)               as reached_minimum,
               (t.committed_at is not null)                          as committed,
               case when t.held_open_until is not null and t.committed_at is null
                    then fmt_clock(t.held_open_until, v_tz, v_fmt) end as book_by,
               coalesce(held.n, 0)                                   as seats_held,
               coalesce(bheld.n, 0)                                  as bestie_held
          from (
            select s.id, s.core_min_bookings, s.minimum_bookings, s.held_open_until,
                   s.flex_reached_minimum_at, s.committed_at,
                   ser.core_min_bookings as ser_core_min, ser.minimum_bookings as ser_min,
                   -- A tier whose switch is off resolves to always (occurrence_guarantee_run).
                   case
                     when r.tier0 = 'core' and not v_guar    then 'always'::guarantee_tier
                     when r.tier0 = 'flex' and not v_flex_on then 'always'::guarantee_tier
                     else r.tier0
                   end as eff
              from sel s
              left join class_series ser on ser.id = s.series_id
              cross join lateral (select coalesce(
                  s.guarantee_tier,
                  case when s.flex then 'flex'::guarantee_tier end,
                  ser.guarantee_tier,
                  case when ser.flex then 'flex'::guarantee_tier end,
                  'core'::guarantee_tier) as tier0) r
          ) t
          left join paid on paid.occ = t.id
          left join held on held.occ = t.id
          left join bheld on bheld.occ = t.id)
    select coalesce(jsonb_agg(c order by c.starts_at), '[]'::jsonb) into v_classes
    from (
      select
        o.id,
        to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD')            as date,
        to_char(o.starts_at at time zone v_tz, 'HH24:MI')              as time,
        o.starts_at,
        ct.duration_minutes,
        ct.name                                                        as class_name,
        ct.description,
        ct.color,
        -- Decision 22(c): the effective tier, resolved the same way the member
        -- Book tab and occurrence_guarantee_run do (occurrence first, then the
        -- series, then core). The embed draws core and always with the tint and
        -- the "Always runs" chip; flex is plain.
        case when not v_guar then null
          else case
            when o.guarantee_tier is not null then o.guarantee_tier::text
            when o.flex then 'flex'
            when cs.guarantee_tier is not null then cs.guarantee_tier::text
            when cs.flex then 'flex'
            else 'core'
          end
        end                                                            as tier,
        case when o.instructor_id is null then null
             when v_name_mode = 'full' then i.display_name
             else split_part(i.display_name, ' ', 1) end              as instructor_first_name,
        i.avatar_url                                                   as instructor_avatar_url,
        -- Decision 139 (3): no coach yet, so the embed says "Coach to be announced".
        (o.instructor_id is null and o.open_nc)                          as coach_tba,
        r.name                                                         as room,
        o.capacity,
        greatest(o.capacity - o.booked_count - fx.bestie_held, 0)      as spaces_left,
        -- Decision 22(f): the flex state for the chip (null when not flex).
        case when fx.is_flex then fx.paid_count end                    as paid_count,
        case when fx.is_flex then fx.min_bookings end                  as min_bookings,
        case when fx.is_flex then fx.reached_minimum end               as reached_minimum,
        case when fx.is_flex then fx.committed end                     as committed,
        case when fx.is_flex then fx.book_by end                       as book_by,
        coalesce(fx.is_flex, false)                                    as flex,
        (o.booked_count + fx.bestie_held >= o.capacity)                as full,
        -- Decision 22 (h): the member chip, the same words and tone the app
        -- draws (lib/flex-state.mjs memberClassChip, mirrored by member_chip).
        chx.chip ->> 'label'                                           as chip,
        chx.chip ->> 'tone'                                            as chip_tone,
        'https://' || v_studio.slug || '.studiior.app/class/' || o.id  as book_url
      from sel o
      join fx on fx.id = o.id
      join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join instructors i on i.id = o.instructor_id
      left join rooms r on r.id = o.room_id
      cross join lateral (select member_chip(
          case when fx.is_flex then 'flex'
               when not v_guar then null
               else case
                 when o.guarantee_tier is not null then o.guarantee_tier::text
                 when o.flex then 'flex'
                 when cs.guarantee_tier is not null then cs.guarantee_tier::text
                 when cs.flex then 'flex'
                 else 'core'
               end
          end,
          coalesce(fx.paid_count, 0),
          coalesce(fx.min_bookings, 0),
          coalesce(fx.reached_minimum, false),
          coalesce(fx.committed, false),
          greatest(o.capacity - o.booked_count - fx.seats_held - fx.bestie_held, 0),
          fx.book_by) as chip offset 0) chx
      order by o.starts_at
    ) c;
  else
    v_classes := '[]'::jsonb;
  end if;

  v_payload := jsonb_build_object(
    'found', true,
    'state', v_state,
    'next_from', v_next_from,
    'window_days', v_days,
    'generated_at', now(),
    'studio', jsonb_build_object(
      'name',               v_studio.name,
      'slug',               v_studio.slug,
      'timezone',           v_tz,
      'accent_color',       v_studio.accent_color,
      'theme_preset',       v_studio.theme_preset,
      'logo_url',           v_studio.logo_url,
      'app_origin',         'https://' || v_studio.slug || '.studiior.app',
      'time_format',        v_fmt,
      'guarantees_enabled', v_guar,
      'gift_enabled',       v_gift,
      'gift_url',           case when v_gift then 'https://' || v_studio.slug || '.studiior.app/gift' end,
      'private_enabled',    v_priv,
      'private_url',        case when v_priv then 'https://' || v_studio.slug || '.studiior.app/book/private' end
    ),
    'classes', v_classes
  );

  insert into public_schedule_cache (slug, days, payload, computed_at)
  values (v_studio.slug, v_days, v_payload, now())
  on conflict (slug, days) do update
    set payload = excluded.payload, computed_at = excluded.computed_at;

  return v_payload;
end $function$;

-- ---- 11. Emails ----------------------------------------------------------------
-- Three, all to members. The studio-neutral wording first, then Reform's own.
insert into notification_templates (key, subject, text_body, html_body, note) values
('bestie_host_paid', 'Your Bestie Pass is booked, {first_name}',
'Hi {first_name},

Your Bestie Pass is paid. Your group of {group_size} is in for {class_name} on {bestie_when}. You paid {amount}, which is {price_each} each.

Your own seat is booked. Share this link with your besties so each of them can claim a seat:

{share_url}

Each bestie signs in or creates an account, signs the waiver, and claims a seat. Please bring your student IDs, we check them at the front desk before class.{free_note_text}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Your Bestie Pass is paid. Your group of {group_size} is in for {class_name} on {bestie_when}. You paid {amount}, which is {price_each} each.</p><p>Your own seat is booked. Share this link with your besties so each of them can claim a seat:</p><p><a href="{share_url}">{share_url}</a></p><p>Each bestie signs in or creates an account, signs the waiver, and claims a seat. Please bring your student IDs, we check them at the front desk before class.</p>{free_note_html}<p>See you soon!</p><p>{studio_name}</p>',
'Decision 151. To the host when a Bestie Pass group is paid. Carries the share link.'),
('bestie_seat_claimed', 'You''re in, {first_name}. Your Bestie Pass seat is booked',
'Hi {first_name},

You''re in! Your Bestie Pass seat for {class_name} on {bestie_when} is booked, with {host_name}''s group.

Please bring your student ID, we check it at the front desk before class. Arriving about 10 minutes early gives us time for that.{free_note_text}

See your class: {class_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>You''re in! Your Bestie Pass seat for {class_name} on {bestie_when} is booked, with {host_name}''s group.</p><p>Please bring your student ID, we check it at the front desk before class. Arriving about 10 minutes early gives us time for that.</p>{free_note_html}<p><a href="{class_url}">See your class</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151. To a bestie when they claim a seat from the share link.'),
('bestie_lost_seat', 'Your {amount} is now credit at {studio_name}',
'Hi {first_name},

We are so sorry. {class_name} filled up before your Bestie Pass payment arrived, so we could not hold your group''s seats. Nothing is lost: your {amount} is on your account as studio credit, and it comes off your next purchase in the app.

If you would like help booking your group into another class, just reply to this email.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>We are so sorry. {class_name} filled up before your Bestie Pass payment arrived, so we could not hold your group''s seats. Nothing is lost: your {amount} is on your account as studio credit, and it comes off your next purchase in the app.</p><p>If you would like help booking your group into another class, just reply to this email.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, 4 (b). To the host when the payment landed after the hold lapsed and the class had filled.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body, v.body_html
  from studios s
 cross join (values
  ('bestie_host_paid', 'Your Bestie Pass is booked, {first_name}!',
'Hi {first_name},

Your Bestie Pass is paid! Your group of {group_size} is in for {class_name} on {bestie_when}. You paid {amount}, which is {price_each} each.

Your own seat is booked. Share this link with your besties so each of them can claim a seat:

{share_url}

Each bestie signs in or creates an account, signs the waiver, and claims a seat. Please bring your student IDs, we check them at the front desk before class.{free_note_text}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Your Bestie Pass is paid! Your group of {group_size} is in for {class_name} on {bestie_when}. You paid {amount}, which is {price_each} each.</p>
<p>Your own seat is booked. Share this link with your besties so each of them can claim a seat:</p>
<p><a href="{share_url}">{share_url}</a></p>
<p>Each bestie signs in or creates an account, signs the waiver, and claims a seat. Please bring your student IDs, we check them at the front desk before class.</p>
{free_note_html}
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('bestie_seat_claimed', 'You''re in, {first_name}! Your Bestie Pass seat is booked',
'Hi {first_name},

You''re in! Your Bestie Pass seat for {class_name} on {bestie_when} is booked, with {host_name}''s group.

Please bring your student ID, we check it at the front desk before class. Arriving about 10 minutes early gives us time for that.{free_note_text}

See your class: {class_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>You''re in! Your Bestie Pass seat for {class_name} on {bestie_when} is booked, with {host_name}''s group.</p>
<p>Please bring your student ID, we check it at the front desk before class. Arriving about 10 minutes early gives us time for that.</p>
{free_note_html}
<p><a href="{class_url}">See your class</a></p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('bestie_lost_seat', 'Your {amount} is now credit at RPC Studio',
'Hi {first_name},

We are so sorry! {class_name} filled up before your Bestie Pass payment arrived, so we could not hold your group''s seats. Nothing is lost: your {amount} is on your account as studio credit, and it comes off your next purchase in the app.

If you would like help booking your group into another class, just reply to this email and we will sort it out together.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>We are so sorry! {class_name} filled up before your Bestie Pass payment arrived, so we could not hold your group''s seats. Nothing is lost: your {amount} is on your account as studio credit, and it comes off your next purchase in the app.</p>
<p>If you would like help booking your group into another class, just reply to this email and we will sort it out together.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
 ) v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 12. Grants, by OID. Nothing here is reachable by anon. --------------------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('bestie_seats_held_run', 'bestie_when_run', 'bestie_on_run', 'bestie_price_each_run',
                                'bestie_regular_price_run', 'bestie_release_free_first_run',
                                'bestie_free_first_pending_run', 'bestie_free_note_run', 'bestie_activate_run',
                                'tg_bestie_seat_no_self_cancel',
                                'bestie_on', 'bestie_offer', 'bestie_begin', 'bestie_group_view', 'bestie_claim',
                                'bestie_my_groups')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('bestie_on', 'bestie_offer', 'bestie_begin', 'bestie_group_view', 'bestie_claim',
                     'bestie_my_groups') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 16 then raise exception 'expected 16 Bestie functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like 'bestie%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Bestie function is reachable by anon';
  end if;
  if exists (select 1 from studio_settings where coalesce(bestie_enabled, false)) then
    raise exception 'Bestie Pass must be off for every studio after this migration';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
