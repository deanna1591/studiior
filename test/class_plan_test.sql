-- =============================================================================
-- Decision 147: profit per slot, the count-neutral moves, the one-tap swap and
-- the weekly summary. UUID space 1470. After `supabase db reset`.
--
--  Studio 1: seat values on one Wednesday class; a weak core slot (Thu 5 PM, Ann)
--    and a stronger flex slot (Tue 11 AM, Ben, budget 1, one week already full);
--    a free-class slot (Sat 9 AM); an empty flex slot (Mon 6 AM); six weak core
--    slots and six strong flex ones to prove the top five.
--  Studio 2: an earning Friday evening, so a type change and a move are offered.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$ begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_refusal(label text, code text, msg_like text, sql text)
returns void language plpgsql as $$ begin
  begin execute sql; raise exception 'FAIL  %  expected %, no error', label, code;
  exception when others then
    if sqlstate = code and sqlerrm like msg_like then raise notice 'PASS  %  (% %)', label, code, sqlerrm;
    else raise exception 'FAIL  %  expected % "%", got % (%)', label, code, msg_like, sqlstate, sqlerrm; end if; end; end $$;

create or replace function t47(k text, n int default 0) returns uuid language sql immutable as $$
  select ('14700000-0000-0000-' || lpad(to_hex(ascii(k)), 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
create or replace function t47_w0() returns date language sql stable as $$
  select date_trunc('week', now() at time zone 'Asia/Manila')::date $$;
-- The i-th usable week back (1 is the latest), as the reader picks them.
create or replace function t47_wk(i int) returns date language sql stable as $$
  select w from (select t47_w0() - 7 * g as w from generate_series(1, 12) g) x
   where not exists (select 1 from generate_series(0, 6) d where to_char(w + d, 'MMDD') in ('1225', '0101'))
   order by w desc offset i - 1 limit 1 $$;
create or replace function t47_at(wk date, dow int, hr int) returns timestamptz language sql stable as $$
  select ((wk + dow - 1)::timestamp + make_interval(hours => hr)) at time zone 'Asia/Manila' $$;

-- A class. Past ones carry a coach pay line; a past flex one with nobody is cancelled.
create or replace function t47_occ(st int, wk date, dow int, hr int, ty int, tier text, coach uuid default null,
                                   booked int default 0, pay int default null, sid uuid default null) returns uuid
language plpgsql as $$
declare v uuid; a timestamptz := t47_at(wk, dow, hr); past boolean := t47_at(wk, dow, hr) < now(); c uuid := coalesce(coach, t47('i', st * 10));
begin
  insert into class_occurrences (studio_id, location_id, class_type_id, room_id, name, capacity, booked_count, starts_at, ends_at,
         status, cancellation_cause, series_id, instructor_id, flex, guarantee_tier, minimum_bookings, committed_at)
  values (t47('s', st), t47('l', st), t47('t', st * 10 + ty), t47('r', st), (array['REFORMER','POWER'])[ty], 6, booked, a, a + interval '50 min',
          (case when past and booked = 0 then 'cancelled' else 'scheduled' end)::occurrence_status,
          case when past and booked = 0 then 'unmet_minimum'::cancellation_cause end,
          sid, case when past then c else coach end, tier = 'flex', tier::guarantee_tier, 2, case when past then a - interval '12 hours' end)
  returning id into v;
  if past then
    insert into instructor_pay_records (studio_id, period_id, instructor_id, type, occurrence_id, amount_cents, currency, basis)
    values (t47('s', st), t47('z', st), c, 'class', v, coalesce(pay, 0), 'PHP',
            jsonb_build_object('heads_paid', booked, 'holding_fee', booked = 0 and tier = 'core', 'tier', tier));
  end if;
  return v;
end $$;
create or replace function t47_seat(occ uuid, mi int, ms uuid, st text default 'attended', src text default 'membership') returns uuid
language plpgsql as $$ declare v uuid; begin
  insert into bookings (studio_id, occurrence_id, member_id, membership_id, status, payment_source, booked_at)
  select o.studio_id, occ, t47('m', (case o.studio_id when t47('s', 1) then 100 else 200 end) + mi), ms, st::booking_status, src::payment_source, o.starts_at - interval '2 days'
    from class_occurrences o where o.id = occ returning id into v;
  return v; end $$;

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id) values (t47('u', 1)), (t47('u', 2)), (t47('u', 3)), (t47('u', 4)), (t47('u', 5)), (t47('u', 6));
insert into profiles (id, email, full_name) values
  (t47('u', 1), 'own@1470.example', 'Olive Owner'), (t47('u', 2), 'man@1470.example', 'Max Manager'), (t47('u', 3), 'fd@1470.example', 'Fran Desk'),
  (t47('u', 4), 'ann@1470.example', 'Ann Coach'), (t47('u', 5), 'ben@1470.example', 'Ben Coach'), (t47('u', 6), 'none@1470.example', 'No Body');
do $$ declare s int; i int; begin
  for s in 1..2 loop
    insert into studios (id, name, slug, timezone, currency, country, status)
    values (t47('s', s), 'Plan Studio ' || s, '1470-plan-' || s, 'Asia/Manila', 'PHP', 'PH', 'active');
    insert into studio_settings (studio_id, flex_min_bookings, core_min_bookings, flex_enabled, guarantees_enabled, opened_on,
                                 flex_deadline_mode, flex_deadline_hours, core_unmet_pay_cents, time_format)
    values (t47('s', s), 2, 1, true, true, t47_w0() - 140, 'hours_before', 12, 40000, '12h');
    insert into locations (id, studio_id, name, is_primary) values (t47('l', s), t47('s', s), 'Main', true);
    insert into rooms (id, studio_id, location_id, name, capacity) values (t47('r', s), t47('s', s), t47('l', s), 'Room', 6);
    insert into pay_periods (id, studio_id, starts_on, ends_on, status) values (t47('z', s), t47('s', s), t47_w0() - 140, t47_w0() + 140, 'open');
    insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
      (t47('t', s * 10 + 1), t47('s', s), 'REFORMER', 50, 6), (t47('t', s * 10 + 2), t47('s', s), 'POWER', 50, 6);
    insert into studio_staff (studio_id, user_id, email, role, status) values
      (t47('s', s), t47('u', 1), 'own@1470.example', 'owner', 'active'), (t47('s', s), t47('u', 2), 'man@1470.example', 'manager', 'active'),
      (t47('s', s), t47('u', 3), 'fd@1470.example', 'front_desk', 'active');
    insert into instructors (id, studio_id, display_name, status, core_classes_per_week) values (t47('i', s * 10), t47('s', s), 'Past Coach', 'active', 21);
    for i in 1..20 loop
      insert into members (id, studio_id, first_name, last_name, email, status)
      values (t47('m', s * 100 + i), t47('s', s), 'Mem' || i, 'Pool', 'mem' || i || '@1470-' || s || '.example', 'active');
    end loop;
    insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, credits_per_period, billing_interval, status) values
      (t47('p', s * 10 + 1), t47('s', s), 'Five Pack', 'class_pack', 450000, 'PHP', 5, null, null, 'active'),
      (t47('p', s * 10 + 2), t47('s', s), 'Unlimited', 'recurring', 890000, 'PHP', null, null, 'month', 'active'),
      (t47('p', s * 10 + 3), t47('s', s), 'Eight', 'recurring', 600000, 'PHP', null, 8, 'month', 'active'),
      (t47('p', s * 10 + 4), t47('s', s), 'Single', 'drop_in', 105000, 'PHP', 1, null, null, 'active');
  end loop;
  insert into studio_staff (id, studio_id, user_id, email, role, status) values
    (t47('f', 4), t47('s', 1), t47('u', 4), 'ann@1470.example', 'instructor', 'active'),
    (t47('f', 5), t47('s', 1), t47('u', 5), 'ben@1470.example', 'instructor', 'active');
  insert into instructors (id, studio_id, staff_id, display_name, status, core_classes_per_week) values
    (t47('i', 11), t47('s', 1), t47('f', 4), 'Ann Coach', 'active', 3), (t47('i', 12), t47('s', 1), t47('f', 5), 'Ben Coach', 'active', 1);
  -- memberships: a pack bought with 500 of reservation credit, an unlimited begun
  -- this month, an unlimited three months old, an eight, a complimentary one.
  insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on, complimentary) values
    (t47('k', 1), t47('s', 1), t47('m', 101), t47('p', 11), 'active', 400000, 'PHP', t47_w0() - 60, false),
    (t47('k', 2), t47('s', 1), t47('m', 102), t47('p', 12), 'active', 890000, 'PHP', (now() at time zone 'Asia/Manila')::date - 20, false),
    (t47('k', 3), t47('s', 1), t47('m', 103), t47('p', 13), 'active', 600000, 'PHP', t47_w0() - 60, false),
    (t47('k', 4), t47('s', 1), t47('m', 104), t47('p', 12), 'active', 890000, 'PHP', t47_w0() - 60, true),
    (t47('k', 5), t47('s', 2), t47('m', 201), t47('p', 21), 'active', 450000, 'PHP', t47_w0() - 60, false);
  insert into payments (studio_id, member_id, membership_id, amount_cents, currency, status, credit_applied_cents, paid_at)
  values (t47('s', 1), t47('m', 101), t47('k', 1), 400000, 'PHP', 'succeeded', 50000, now() - interval '60 days');
end $$;

do $$ declare k int; h int; v uuid; b uuid; sa uuid := t47('e', 1); sb uuid := t47('e', 2); begin
  insert into class_series (id, studio_id, location_id, class_type_id, room_id, name, capacity, duration_minutes, rrule, starts_on, time_of_day,
                            status, instructor_id, guarantee_tier, flex, minimum_bookings)
  values (sa, t47('s', 1), t47('l', 1), t47('t', 11), t47('r', 1), 'REFORMER', 6, 50, 'FREQ=WEEKLY;BYDAY=TH', current_date + 400, '17:00', 'active', t47('i', 11), 'core', false, 2),
         (sb, t47('s', 1), t47('l', 1), t47('t', 11), t47('r', 1), 'REFORMER', 6, 50, 'FREQ=WEEKLY;BYDAY=TU', current_date + 400, '11:00', 'active', t47('i', 12), 'flex', true, 2);
  -- studio 1, the past
  for k in 1..4 loop
    v := t47_occ(1, t47_wk(k), 4, 17, 1, 'core', null, case when k = 4 then 1 else 0 end, case when k = 4 then 90000 else 40000 end);
    if k = 4 then perform t47_seat(v, 1, t47('k', 1)); end if;
    v := t47_occ(1, t47_wk(k), 2, 11, 1, 'flex', null, 2, 90000);
    perform t47_seat(v, 1, t47('k', 1)); perform t47_seat(v, 3, t47('k', 3));
    v := t47_occ(1, t47_wk(k), 6, 9, 1, 'flex', null, 3, 97500);
    perform t47_seat(v, 4 + k * 3, null, 'attended', 'comp'); perform t47_seat(v, 5 + k * 3, null, 'attended', 'comp'); perform t47_seat(v, 6 + k * 3, null, 'attended', 'comp');
    perform t47_occ(1, t47_wk(k), 1, 6, 1, 'flex');
  end loop;
  -- one Wednesday class with every kind of seat
  v := t47_occ(1, t47_wk(1), 3, 10, 2, 'flex', null, 8, 140000);
  perform t47_seat(v, 1, t47('k', 1)); perform t47_seat(v, 2, t47('k', 2)); perform t47_seat(v, 3, t47('k', 3));
  perform t47_seat(v, 4, t47('k', 4));
  b := t47_seat(v, 5, null, 'attended', 'drop_in');
  insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, paid_at) values (t47('s', 1), t47('m', 105), b, 105000, 'PHP', 'succeeded', now());
  b := t47_seat(v, 6, null, 'no_show', 'comp');
  insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, kind, paid_at) values (t47('s', 1), t47('m', 106), b, 50000, 'PHP', 'succeeded', 'reservation_fee', now());
  b := t47_seat(v, 7, null, 'attended', 'comp');
  insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, kind, paid_at) values (t47('s', 1), t47('m', 107), b, 50000, 'PHP', 'succeeded', 'reservation_fee', now());
  perform t47_seat(v, 8, null, 'cancelled', 'comp');
  -- studio 1, the coming weeks 2 to 7
  for k in 2..7 loop
    perform t47_occ(1, t47_w0() + 7 * k, 4, 17, 1, 'core', t47('i', 11), 0, null, sa);
    perform t47_occ(1, t47_w0() + 7 * k, 2, 11, 1, 'flex', t47('i', 12), 0, null, sb);
  end loop;
  perform t47_occ(1, t47_w0() + 28, 5, 18, 2, 'core', t47('i', 12));          -- Ben's budget of 1 is spent in week 4
  v := (select id from class_occurrences where series_id = sa and starts_at = t47_at(t47_w0() + 21, 4, 17));
  insert into bookings (studio_id, occurrence_id, member_id, membership_id, status, payment_source, booked_at) values (t47('s', 1), v, t47('m', 103), t47('k', 3), 'booked', 'membership', now());
  update class_occurrences set booked_count = 1 where id = v;
  -- studio 2, the past: Friday evening earns with POWER
  for k in 1..4 loop
    v := t47_occ(2, t47_wk(k), 5, 19, 2, 'flex', null, 4, 105000);
    for h in 1..4 loop perform t47_seat(v, h, t47('k', 5)); end loop;
    perform t47_occ(2, t47_wk(k), 5, 20, 1, 'flex');
    perform t47_occ(2, t47_wk(k), 1, 9, 1, 'flex');
    perform t47_occ(2, t47_wk(k), 2, 9, 2, 'flex');
  end loop;
  for k in 2..7 loop
    perform t47_occ(2, t47_w0() + 7 * k, 5, 19, 2, 'flex'); perform t47_occ(2, t47_w0() + 7 * k, 5, 20, 1, 'flex');
    perform t47_occ(2, t47_w0() + 7 * k, 1, 9, 1, 'flex'); perform t47_occ(2, t47_w0() + 7 * k, 2, 9, 2, 'flex');
  end loop;
  v := (select id from class_occurrences where studio_id = t47('s', 2) and starts_at = t47_at(t47_w0() + 14, 5, 20));
  insert into bookings (studio_id, occurrence_id, member_id, membership_id, status, payment_source, booked_at) values (t47('s', 2), v, t47('m', 201), t47('k', 5), 'booked', 'membership', now());
  update class_occurrences set booked_count = 1 where id = v;
end $$;
delete from notifications where studio_id in (t47('s', 1), t47('s', 2));   -- the fixture's own

create or replace function t47_as(u int) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', json_build_object('sub', t47('u', u), 'role', 'authenticated')::text, true); end $$;
create or replace function t47_slot(j jsonb, d int, h int) returns jsonb language sql as $$
  select s from jsonb_array_elements(j -> 'slots') s where (s ->> 'dow')::int = d and (s ->> 'hr')::int = h $$;
create or replace function t47_counts(st int) returns text language sql stable as $$
  select string_agg(w || ':' || n || ':' || c, ' ' order by w) from (
    select date_trunc('week', starts_at at time zone 'Asia/Manila')::date w, count(*) n, count(*) filter (where guarantee_tier <> 'flex') c
      from class_occurrences where studio_id = t47('s', st) and status = 'scheduled' and starts_at > now() group by 1) x $$;

-- =============================================================================
\echo '== 1. who may see it'
-- =============================================================================
begin; select t47_as(3); set local role authenticated;
select expect_refusal('front desk cannot read the plan', 'PT403', '%owners and managers%', format('select class_plan(%L)', t47('s', 1)));
select expect_refusal('front desk cannot apply a move', 'PT403', 'Owners and managers only.', format('select class_plan_apply(%L, %L)', t47('s', 1), 'x'));
rollback;
begin; select t47_as(4); set local role authenticated;
select expect_refusal('a coach cannot read the plan', 'PT403', '%owners and managers%', format('select class_plan(%L)', t47('s', 1)));
rollback;
begin; select t47_as(6); set local role authenticated;
select expect_refusal('a signed-in stranger cannot read the plan', 'PT403', '%owners and managers%', format('select class_plan(%L)', t47('s', 1)));
select expect_refusal('a signed-in stranger cannot apply', 'PT403', 'Owners and managers only.', format('select class_plan_apply(%L, %L)', t47('s', 1), 'x'));
select expect_refusal('the unguarded reader is closed', '42501', '%permission denied%', format('select * from class_plan_moves_run(%L)', t47('s', 1)));
rollback;
begin; set local role anon;
select expect_refusal('anon cannot read the plan', '42501', '%permission denied%', format('select class_plan(%L)', t47('s', 1)));
rollback;

-- =============================================================================
\echo '== 2. profit from real seat values'
-- =============================================================================
select t47_as(1);
create temp table plan1 as select null::jsonb j; grant all on plan1 to public;
begin; select t47_as(2); set local role authenticated; update plan1 set j = class_plan(t47('s', 1)) where true; commit;
-- pack (4,000 + 500 credit) / 5 = 900; unlimited 8,900 / 12 = 741.67; eight 750; drop-in 1,050; kept fee 500; the rest nothing
select expect_num('seat values add up on one class', (t47_slot(j, 3, 10) ->> 'income_cents')::int, 394167) from plan1;
select expect_num('a cancelled booking is not a seat', (t47_slot(j, 3, 10) ->> 'seats')::int, 7) from plan1;
select expect_num('free and complimentary seats are counted apart', (t47_slot(j, 3, 10) ->> 'free_seats')::int, 3) from plan1;
select expect_num('coach pay is the pay line itself', (t47_slot(j, 3, 10) ->> 'pay_cents')::int, 140000) from plan1;
select expect_text('one week is not enough to judge', t47_slot(j, 3, 10) ->> 'label', 'early') from plan1;
select expect_num('Tuesday 11 income, (900 + 750) over 4 weeks', (t47_slot(j, 2, 11) ->> 'income_cents')::int, 660000) from plan1;
select expect_num('Tuesday 11 profit per class', (t47_slot(j, 2, 11) ->> 'per_class_cents')::int, 75000) from plan1;
select expect_num('Tuesday 11 profit per month', (t47_slot(j, 2, 11) ->> 'per_month_cents')::int, 325000) from plan1;
select expect_text('Tuesday 11 earns', t47_slot(j, 2, 11) ->> 'label', 'earning') from plan1;
select expect_text('Thursday 5 PM loses', t47_slot(j, 4, 17) ->> 'label', 'losing') from plan1;
select expect_num('its holding fees are shown', (t47_slot(j, 4, 17) ->> 'holding_cents')::int, 120000) from plan1;
select expect_text('Saturday 9 loses', t47_slot(j, 6, 9) ->> 'label', 'losing') from plan1;
select expect_num('and shows the new people it brought', (t47_slot(j, 6, 9) ->> 'new_people')::int, 12) from plan1;
-- part 4: flex with nobody
select expect_num('an empty flex slot cost the coach line nothing', (t47_slot(j, 1, 6) ->> 'pay_cents')::int, 0) from plan1;
select expect_text('and is called idle, not losing', t47_slot(j, 1, 6) ->> 'label', 'idle') from plan1;
select expect_num('totals are the slots added up', (j -> 'totals' ->> 'income_cents')::int,
  (select sum((s ->> 'income_cents')::int) from jsonb_array_elements(j -> 'slots') s)) from plan1;

-- =============================================================================
\echo '== 3. the swap'
-- =============================================================================
select expect_num('one swap is offered', jsonb_array_length(j -> 'moves'), 1) from plan1;
select expect_text('the weak core slot', j #>> '{moves,0,a,dow}' || ' ' || (j #>> '{moves,0,a,hr}'), '4 17') from plan1;
select expect_text('the stronger flex slot', j #>> '{moves,0,b,dow}' || ' ' || (j #>> '{moves,0,b,hr}'), '2 11') from plan1;
select expect_num('the week Ben is at his budget is left out', (j #>> '{moves,0,count}')::int, 5) from plan1;
-- three empty weeks at 400, and one week with one person at 900 less a paid seat, over 4 weeks, a month, 5 of 6 weeks
select expect_num('the gain is the fees saved and the one-person week', (j #>> '{moves,0,gain_cents}')::int,
  round((120000 + 90000 - s.seat) / 4 * 52 / 12 * 5 / 6)::int)
  from plan1, lateral (select (j #>> '{totals,income_cents}')::numeric / ((j #>> '{totals,seats}')::int - (j #>> '{totals,free_seats}')::int) as seat) s;
create temp table c0 as select t47_counts(1) c; grant select on c0 to public;
select expect_num('reading the plan tells nobody', (select count(*) from notifications where studio_id = t47('s', 1)), 0);

begin; select t47_as(1); set local role authenticated;
select expect_refusal('a stale or made-up suggestion changes nothing', 'PT409', 'This suggestion has changed.%', format('select class_plan_apply(%L, %L)', t47('s', 1), 'nope'));
select expect_refusal('a date after the last class', 'PT422', 'There are no classes%',
  format('select class_plan_apply(%L, %L, %L)', t47('s', 1), j #>> '{moves,0,key}', t47_w0() + 200)) from plan1;
rollback;
-- from week 3: a date the owner picks
create temp table res1 as select null::jsonb r; grant all on res1 to public;
begin; select t47_as(1); set local role authenticated;
update res1 set r = class_plan_apply(t47('s', 1), (select j #>> '{moves,0,key}' from plan1), t47_w0() + 21) where true; commit;
select expect_num('four weeks changed, from the picked date', (r ->> 'count')::int, 4) from res1;
select expect_text('classes and core classes a week are the same', t47_counts(1), c) from c0;
select expect_num('Thursday 5 PM is flex in those weeks', (select count(*) from class_occurrences where series_id = t47('e', 1) and guarantee_tier = 'flex' and flex), 4);
select expect_num('Tuesday 11 is core in those weeks', (select count(*) from class_occurrences where series_id = t47('e', 2) and guarantee_tier = 'core' and not flex), 4);
select expect_text('week 2, before the date, is untouched', (select guarantee_tier::text from class_occurrences where series_id = t47('e', 1) and starts_at = t47_at(t47_w0() + 14, 4, 17)), 'core');
select expect_text('week 4, over budget, is untouched', (select guarantee_tier::text from class_occurrences where series_id = t47('e', 2) and starts_at = t47_at(t47_w0() + 28, 2, 11)), 'flex');
select expect_num('the booking stays', (select count(*) from bookings b join class_occurrences o on o.id = b.occurrence_id where o.series_id = t47('e', 1) and b.status = 'booked'), 1);
select expect_num('the one booked member is told once', (select count(*) from notifications where studio_id = t47('s', 1) and template_key = 'day_tier_flex' and channel = 'email'), 1);
select expect_num('each coach is told once', (select count(*) from notifications where studio_id = t47('s', 1) and template_key = 'instructor_class_tier'), 2);
select expect_num('and nobody else', (select count(*) from notifications where studio_id = t47('s', 1) and template_key not in ('day_tier_flex', 'instructor_class_tier')), 0);
select expect_text('later classes follow on both sides', (select string_agg(guarantee_tier::text, ' ' order by id) from class_series where studio_id = t47('s', 1)), 'flex core');
select expect_num('one audit row', (select count(*) from audit_logs where studio_id = t47('s', 1) and action = 'class_plan.applied' and actor_user_id = t47('u', 1)), 1);
begin; select t47_as(1); set local role authenticated;
select expect_true('the swap leaves the list and shows as done', jsonb_array_length(class_plan(t47('s', 1)) -> 'done') = 1);
rollback;
select expect_true('every label the coach email uses is filled', not exists (
  select 1 from notifications n, notification_templates t, regexp_matches(t.subject || t.text_body || t.html_body, '\{([a-z_]+)\}', 'g') m
   where n.studio_id = t47('s', 1) and n.template_key = 'instructor_class_tier' and t.key = n.template_key and not n.payload ? m[1]));

-- =============================================================================
\echo '== 4. at most five, by gain'
-- =============================================================================
do $$ declare k int; h int; v uuid; begin
  for h in 7..13 loop
    for k in 1..4 loop
      perform t47_occ(1, t47_wk(k), 7, h, 1, 'core', null, 0, 40000);
      v := t47_occ(1, t47_wk(k), 3, h + 7, 1, 'flex', null, 2, 90000);
      perform t47_seat(v, 1, t47('k', 1)); perform t47_seat(v, 3, t47('k', 3));
    end loop;
    for k in 2..(1 + least(h - 2, 8)) loop
      if h <= 12 or k <= 5 then perform t47_occ(1, t47_w0() + 7 * k, 7, h, 1, 'core'); perform t47_occ(1, t47_w0() + 7 * k, 3, h + 7, 1, 'flex'); end if;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true);
  perform demand_rollup_run(t47('s', 1), null);
end $$;
update plan1 set j = (select jsonb_agg(to_jsonb(m) order by m.rank) from class_plan_moves_run(t47('s', 1)) m) where true;
select expect_num('five at most', jsonb_array_length(j), 5) from plan1;
select expect_true('largest gain first', not exists (select 1 from jsonb_array_elements(j) with ordinality a(v, o) join jsonb_array_elements(j) with ordinality b(v, o) on b.o = a.o + 1
  where (b.v ->> 'gain_cents')::int > (a.v ->> 'gain_cents')::int)) from plan1;
select expect_num('no slot is in two moves', (select count(distinct x) from jsonb_array_elements(j) m, lateral (values (concat(m #>> '{slot_a,dow}', '-', m #>> '{slot_a,hr}')), (concat(m #>> '{slot_b,dow}', '-', m #>> '{slot_b,hr}'))) z(x)), 10) from plan1;

-- =============================================================================
\echo '== 5. a type change and a move'
-- =============================================================================
create temp table plan2 as select null::jsonb j; grant all on plan2 to public;
-- Friday 5 PM and 6 PM taken every week, and one 10 PM class left in one week: no move to 9 PM.
begin;
do $$ declare k int; h int; begin
  for k in 2..7 loop for h in 17..18 loop perform t47_occ(2, t47_w0() + 7 * k, 5, h, 2, 'flex'); end loop; end loop;
  perform t47_occ(2, t47_w0() + 14, 6, 22, 2, 'flex');
  perform set_config('request.jwt.claims', '', true); perform demand_rollup_run(t47('s', 2), null);
end $$;
select expect_true('the plan is read with suggestions in it', exists (select 1 from class_plan_moves_run(t47('s', 2))));
select expect_num('an hour only one coming week uses is not moved into', (select count(*) from class_plan_moves_run(t47('s', 2)) m where m.kind = 'move' and (m.slot_b ->> 'hr')::int > 20), 0);
rollback;
begin; select t47_as(1); set local role authenticated; update plan2 set j = class_plan(t47('s', 2)) where true; commit;
-- POWER on Friday evening makes 2,550 a class; half of that, a month, 5 of 5 weeks from the first empty one
select expect_text('the type change comes first', j #>> '{moves,0,kind}' || ' ' || (j #>> '{moves,0,a,hr}') || ' ' || (j #>> '{moves,0,b,type_name}'), 'type 20 POWER') from plan2;
select expect_num('half of what the stronger type makes', (j #>> '{moves,0,gain_cents}')::int, round(0.5 * 255000 * 52 / 12)::int) from plan2;
select expect_num('only from the first week with nobody booked', (j #>> '{moves,0,count}')::int, 5) from plan2;
select expect_text('a move goes to an empty hour that evening', j #>> '{moves,1,kind}' || ' ' || (j #>> '{moves,1,b,dow}') || ' ' || (j #>> '{moves,1,b,hr}'), 'move 5 17') from plan2;
select expect_num('two moves never take the same hour', (select count(*) - count(distinct concat(m #>> '{b,dow}', '-', m #>> '{b,hr}')) from jsonb_array_elements(j -> 'moves') m where m ->> 'kind' = 'move'), 0) from plan2;
create temp table c2 as select t47_counts(2) c; grant select on c2 to public;
begin; select t47_as(1); set local role authenticated;
select expect_num('the type change is applied', (class_plan_apply(t47('s', 2), j #>> '{moves,0,key}') ->> 'count')::int, 5) from plan2; commit;
begin; select t47_as(2); set local role authenticated;
update plan2 set j = class_plan(t47('s', 2)) where true; commit;
begin; select t47_as(2); set local role authenticated;
select expect_true('a move is applied', (select (class_plan_apply(t47('s', 2), m ->> 'key') ->> 'ok')::boolean from jsonb_array_elements(j -> 'moves') m where m ->> 'kind' = 'move' limit 1)) from plan2; commit;
select expect_text('the week is still the same size', t47_counts(2), c) from c2;
select expect_num('the booked class kept its type', (select count(*) from class_occurrences where studio_id = t47('s', 2) and starts_at = t47_at(t47_w0() + 14, 5, 20) and class_type_id = t47('t', 21)), 1);
select expect_num('no member was told', (select count(*) from notifications where studio_id = t47('s', 2) and recipient_type = 'member'), 0);

-- =============================================================================
\echo '== 6. the AI reader and the weekly summary'
-- =============================================================================
select expect_text('the answer after the reasoning', narrative_answer_run('{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"text\": \"Up.\"}"}]}', 'revenue') ->> 'text', 'Up.');
select expect_text('a fenced answer', narrative_answer_run(jsonb_build_object('content', jsonb_build_array(jsonb_build_object('type', 'text', 'text', E'```json\n{"text": "Up."}\n```')))::text, 'revenue') ->> 'text', 'Up.');
select expect_text('a plain sentence is an answer', narrative_answer_run('{"content":[{"type":"text","text":"Revenue rose 12 percent."}]}', 'revenue') ->> 'text', 'Revenue rose 12 percent.');
select expect_refusal('an answer cut off at the limit is refused', 'P0001', 'the answer was cut off', $q$select narrative_answer_run('{"stop_reason":"max_tokens","content":[{"type":"text","text":"Half a"}]}', 'plan')$q$);
select expect_refusal('reasoning with no answer is refused', 'P0001', 'no answer', $q$select narrative_answer_run('{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""}]}', 'plan')$q$);
select expect_refusal('chat with no figure is not an answer', 'P0001', 'not the JSON%', $q$select narrative_answer_run('{"content":[{"type":"text","text":"Here you go."}]}', 'plan')$q$);
select expect_text('JSON with words round it', narrative_answer_run('{"content":[{"type":"text","text":"Sure: {\"text\": \"Up.\"} Done."}]}', 'plan') ->> 'text', 'Up.');
select expect_refusal('the lead needs its id, so prose is refused', 'P0001', 'not the JSON%', $q$select narrative_answer_run('{"content":[{"type":"text","text":"Look at Ann."}]}', 'lead')$q$);
select expect_true('the summary is told its numbers cover several weeks', narrative_prompt('plan') like '%together, never one week%' and narrative_prompt('revenue') not like '%weeks_covered%');
select expect_true('room for the reasoning and the answer', (select max_tokens >= 4000 and timeout_ms >= 50000 from ai_features where feature = 'weekly_summary'));

select set_config('request.jwt.claims', '', false);
-- Decision 149 (point 20): the weekly review writes these words now, so the job queues none.
select run_due_dashboard_narratives();
select expect_num('the weekly summary is no longer queued', (select count(*) from dashboard_narratives where studio_id = t47('s', 1) and kind = 'plan'), 0);
select queue_dashboard_narrative(t47('s', 1), 'plan', null, t47_w0());
select expect_num('its reader still works for the ones already written', (select count(*) from dashboard_narratives where studio_id = t47('s', 1) and kind = 'plan'), 1);

-- Decision 149: each move is an action, with a range round its own gain.
do $$ declare st int; m record; c jsonb; n int := 0; begin
  for st in 1..2 loop
    c := owner_choices_run(t47('s', st), now());
    for m in select * from class_plan_moves_run(t47('s', st), null) order by rank limit 4 loop
      n := n + 1;
      perform expect_true(format('move %s of studio %s is offered, with its range round %s', m.rank, st, m.gain_cents), exists (
        select 1 from jsonb_array_elements(c -> 'choices') e where e ->> 'key' = 'plan:' || m.move_key and e ->> 'kind' = 'timetable'
           and (e ->> 'low')::int between 0 and m.gain_cents + 2500 and (e ->> 'high')::int >= m.gain_cents - 2500
           and (e ->> 'low')::int % 5000 = 0 and (e ->> 'high')::int % 5000 = 0 and e ->> 'confidence' in ('low', 'medium')));
    end loop;
  end loop;
  perform expect_true('both studios had moves to check', n >= 5);
end $$;
select expect_num('for the Monday of this week', (select count(*) from dashboard_narratives where studio_id = t47('s', 1) and kind = 'plan' and for_date = t47_w0()), 1);
begin; select t47_as(1); set local role authenticated;
select expect_true('with no AI the written numbers stand', (n ->> 'source') = 'written' and (n ->> 'text') like 'In the last 4 weeks, classes brought in % PHP and coaches cost % PHP, a %')
  from (select dashboard_narrative(t47('s', 1), 'plan', null, t47_w0()) n) x;
rollback;
-- a good answer, then one with a number nobody computed
update dashboard_narratives set status = 'pending', net_request_id = 9147001, queued_at = now() where studio_id = t47('s', 1) and kind = 'plan';
insert into net._http_response (id, status_code, content_type, headers, content, timed_out, error_msg, created)
select 9147001, 200, 'application/json', '{}', jsonb_build_object('stop_reason', 'end_turn', 'content', jsonb_build_array(
  jsonb_build_object('type', 'thinking', 'thinking', ''),
  jsonb_build_object('type', 'text', 'text', jsonb_build_object('text', 'Coaches cost ' || (facts #>> '{figures,coach_pay}') || ' this time.')::text)))::text, false, null, now()
  from dashboard_narratives where studio_id = t47('s', 1) and kind = 'plan';
select reconcile_dashboard_narratives();
begin; select t47_as(1); set local role authenticated;
select expect_text('the AI summary is shown', dashboard_narrative(t47('s', 1), 'plan', null, t47_w0()) ->> 'source', 'ai');
rollback;
update dashboard_narratives set status = 'pending', net_request_id = 9147002, queued_at = now() where studio_id = t47('s', 1) and kind = 'plan';
insert into net._http_response (id, status_code, content_type, headers, content, timed_out, error_msg, created)
values (9147002, 200, 'application/json', '{}', '{"content":[{"type":"text","text":"{\"text\": \"You could earn 987654 more.\"}"}]}', false, null, now());
select reconcile_dashboard_narratives();
select expect_text('a number it was not given is refused', (select status from dashboard_narratives where studio_id = t47('s', 1) and kind = 'plan'), 'rejected');
begin; select t47_as(1); set local role authenticated;
select expect_text('and the written version is shown', dashboard_narrative(t47('s', 1), 'plan', null, t47_w0()) ->> 'source', 'written');
rollback;
select expect_num('the summary told nobody', (select count(*) from notifications where studio_id = t47('s', 2) and recipient_type = 'member'), 0);

-- Decision 148: the overview charts read the same classes and come to the same totals.
do $$ declare st int; j jsonb; a record; b record; lo date; hi date; begin
  for st in 1..2 loop
    perform demand_rollup_run(t47('s', st), null);
    select min(wk), max(wk) + 7 into lo, hi from (select t47_wk(i) as wk from generate_series(1, 4) i) x;
    select sum(seats) as seats, sum(free_seats) as free, sum(income_cents) as inc, sum(pay_cents) as pay into a from class_plan_slots_run(t47('s', st));
    select sum(seats) as seats, sum(free_seats) as free, round(sum(income_cents)) as inc into b from class_money_run(t47('s', st), lo) where day < hi;
    perform expect_num('148: seats used agree, studio ' || st, b.seats, a.seats);
    perform expect_num('148: free seats agree, studio ' || st, b.free, a.free);
    perform expect_num('148: class income agrees, studio ' || st, b.inc::bigint, a.inc);
    j := class_overview_run(t47('s', st), now());
    perform expect_num('148: the heat map adds up to the slots, studio ' || st, (select sum((h ->> 'income_cents')::bigint - (h ->> 'pay_cents')::bigint)::bigint from jsonb_array_elements(j -> 'hours') h), a.inc - a.pay);
    perform expect_num('148: bookings by week are the Demand view''s, studio ' || st, (select sum((w ->> 'booked')::bigint)::bigint from jsonb_array_elements(j -> 'weeks') w),
      (select sum(booked) from demand_slot_weeks where studio_id = t47('s', st) and week >= date_trunc('week', (j ->> 'opened_on')::date)));
    perform expect_num('148: classes by week are the Demand view''s, studio ' || st, (select sum((w ->> 'sched')::bigint)::bigint from jsonb_array_elements(j -> 'weeks') w),
      (select sum(n_classes) from demand_slot_weeks where studio_id = t47('s', st)));
    perform expect_num('148: and what ran, studio ' || st, (select sum((w ->> 'ran')::bigint)::bigint from jsonb_array_elements(j -> 'weeks') w),
      (select sum(ran) from demand_slot_weeks where studio_id = t47('s', st)));
  end loop;
  j := class_overview_run(t47('s', 2), now());
  perform expect_text('148: Friday 7 PM is the best slot and earns', (j #>> '{best,0,dow}') || ' ' || (j #>> '{best,0,hr}') || ' ' ||
    (select h ->> 'label' from jsonb_array_elements(j -> 'hours') h where h ->> 'dow' = '5' and h ->> 'hr' = '19'), '5 19 earning');
  perform expect_true('148: the empty flex hour cost and earned nothing', exists (select 1 from jsonb_array_elements(class_overview_run(t47('s', 1), now()) -> 'hours') h
    where h ->> 'dow' = '1' and h ->> 'hr' = '6' and h ->> 'label' = 'idle' and (h ->> 'capacity')::int = 24));
end $$;

select expect_num('anon stays sixteen', (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname !~ '^(t47|expect_)' and has_function_privilege('anon', p.oid, 'execute')), 16);
\echo '== class plan: all clean'
