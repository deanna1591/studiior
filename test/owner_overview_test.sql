-- =============================================================================
-- Decision 148: the owner overview charts. UUID space 1480. After `supabase db reset`.
-- Fixed dates: opened Monday 2 March 2026 in Manila, read on 15 April at 07:30
-- there, which is still 14 April in UTC. Every total is worked out by hand.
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
create or replace function expect_refusal(label text, code text, sql text)
returns void language plpgsql as $$ begin
  begin execute sql; raise exception 'FAIL  %  expected %, no error', label, code;
  exception when others then
    if sqlstate = code then raise notice 'PASS  %  (% %)', label, code, sqlerrm;
    else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if; end; end $$;

create or replace function t48(k text, n int default 0) returns uuid language sql immutable as $$
  select ('14800000-0000-0000-' || lpad(to_hex(ascii(k)), 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
create or replace function t48_at(d text) returns timestamptz language sql immutable as $$ select d::timestamp at time zone 'Asia/Manila' $$;
create or replace function t48_now() returns timestamptz language sql immutable as $$ select t48_at('2026-04-15 07:30') $$;

insert into auth.users (id) values (t48('u', 1)), (t48('u', 2)), (t48('u', 3)), (t48('u', 4)), (t48('u', 5)), (t48('u', 6));
insert into profiles (id, email, full_name) values
  (t48('u', 1), 'own@1480.example', 'Olive Owner'), (t48('u', 2), 'man@1480.example', 'Max Manager'), (t48('u', 3), 'fd@1480.example', 'Fran Desk'),
  (t48('u', 4), 'ann@1480.example', 'Ann Coach'), (t48('u', 5), 'none@1480.example', 'No Body'), (t48('u', 6), 'other@1480.example', 'Other Owner');

-- Studio 1 is the one measured, 2 has just opened with nothing in it, 3 has not opened.
insert into studios (id, name, slug, timezone, currency, country, status)
select t48('s', s), 'Chart Studio ' || s, '1480-chart-' || s, 'Asia/Manila', 'PHP', 'PH', 'active' from generate_series(1, 3) s;
insert into studio_settings (studio_id, opened_on, flex_min_bookings, core_min_bookings)
values (t48('s', 1), '2026-03-02', 2, 1), (t48('s', 2), '2026-04-13', 2, 1), (t48('s', 3), null, 2, 1);
insert into studio_staff (studio_id, user_id, email, role, status) values
  (t48('s', 1), t48('u', 1), 'own@1480.example', 'owner', 'active'), (t48('s', 1), t48('u', 2), 'man@1480.example', 'manager', 'active'),
  (t48('s', 1), t48('u', 3), 'fd@1480.example', 'front_desk', 'active'), (t48('s', 1), t48('u', 4), 'ann@1480.example', 'instructor', 'active'),
  (t48('s', 2), t48('u', 6), 'other@1480.example', 'owner', 'active');
insert into locations (id, studio_id, name, is_primary) values (t48('l', 1), t48('s', 1), 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values (t48('r', 1), t48('s', 1), t48('l', 1), 'Room', 6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (t48('t', 1), t48('s', 1), 'REFORMER', 50, 6);
insert into instructors (id, studio_id, display_name, status) values (t48('i', 1), t48('s', 1), 'Ann Coach', 'active');
insert into pay_periods (id, studio_id, starts_on, ends_on, status) values (t48('z', 1), t48('s', 1), '2026-02-01', '2026-05-31', 'open');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, billing_interval, status, restrictions) values
  (t48('p', 1), t48('s', 1), 'Five Pack', 'class_pack', 450000, 'PHP', 5, null, 'active', '{}'),
  (t48('p', 2), t48('s', 1), 'Intro Offer', 'trial', 150000, 'PHP', 3, null, 'active', '{}'),
  (t48('p', 3), t48('s', 1), 'Creator tryout', 'class_pack', 0, 'PHP', 1, null, 'active', jsonb_build_object('creator_campaign_id', t48('x', 1)));

-- 1 Ana buys and comes back; 2 Bea came once; 3 Cai came, fee only; 4 Dee booked
-- and cancelled; 5 Eli only signed up; 6 Fay bought and has not come. Then the
-- people who never count: 11 creator by source, 12 creator by plan, 13 staff,
-- 14 test, 15 merged, 16 demo.
insert into members (id, studio_id, first_name, last_name, email, status, source, created_at, is_test_account, is_demo, merged_into) values
  (t48('m', 1), t48('s', 1), 'Ana', 'A', 'ana@1480.example', 'active', 'self_signup', t48_at('2026-03-01 10:00'), false, false, null),
  (t48('m', 2), t48('s', 1), 'Bea', 'B', 'bea@1480.example', 'active', 'self_signup', t48_at('2026-03-09 05:00'), false, false, null),
  (t48('m', 3), t48('s', 1), 'Cai', 'C', 'cai@1480.example', 'active', null, t48_at('2026-04-01 05:00'), false, false, null),
  (t48('m', 4), t48('s', 1), 'Dee', 'D', 'dee@1480.example', 'lead', 'self_signup', t48_at('2026-04-02 10:00'), false, false, null),
  (t48('m', 5), t48('s', 1), 'Eli', 'E', 'eli@1480.example', 'lead', 'self_signup', t48_at('2026-04-03 10:00'), false, false, null),
  (t48('m', 6), t48('s', 1), 'Fay', 'F', 'fay@1480.example', 'active', 'self_signup', t48_at('2026-04-10 10:00'), false, false, null),
  (t48('m', 11), t48('s', 1), 'Cre', 'One', 'c1@1480.example', 'active', 'creator_collab', t48_at('2026-04-03 10:00'), false, false, null),
  (t48('m', 12), t48('s', 1), 'Cre', 'Two', 'c2@1480.example', 'active', 'self_signup', t48_at('2026-04-03 10:00'), false, false, null),
  (t48('m', 13), t48('s', 1), 'Ann', 'Coach', 'ANN@1480.example', 'active', 'self_signup', t48_at('2026-04-03 10:00'), false, false, null),
  (t48('m', 14), t48('s', 1), 'Test', 'T', 'test@1480.example', 'active', 'self_signup', t48_at('2026-04-03 10:00'), true, false, null),
  (t48('m', 15), t48('s', 1), 'Dup', 'D', 'dup@1480.example', 'archived', 'self_signup', t48_at('2026-04-03 10:00'), false, false, t48('m', 1)),
  (t48('m', 16), t48('s', 1), 'Demo', 'D', 'demo@1480.example', 'active', 'self_signup', t48_at('2026-04-03 10:00'), false, true, null);
insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, cancelled_at, complimentary) values
  (t48('k', 1), t48('s', 1), t48('m', 1), t48('p', 1), 'active', 450000, 'PHP', '2026-03-10', '2026-05-10', null, false),
  (t48('k', 2), t48('s', 1), t48('m', 2), t48('p', 2), 'expired', 150000, 'PHP', '2026-04-08', '2026-04-12', t48_at('2026-04-13 01:00'), false),
  (t48('k', 3), t48('s', 1), t48('m', 6), t48('p', 2), 'trialing', 150000, 'PHP', '2026-04-10', '2026-04-24', null, false),
  (t48('k', 4), t48('s', 1), t48('m', 12), t48('p', 3), 'active', 0, 'PHP', '2026-04-03', null, null, true),
  (t48('k', 5), t48('s', 1), t48('m', 14), t48('p', 1), 'active', 450000, 'PHP', '2026-04-03', null, null, false);

create or replace function t48_class(n int, at text, pay int, st text default 'scheduled', private boolean default false, hidden boolean default false) returns uuid
language plpgsql as $$ begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, starts_at, ends_at, status, cancellation_cause,
                                 instructor_id, flex, guarantee_tier, is_private, hidden_from_members)
  values (t48('o', n), t48('s', 1), t48('l', 1), t48('t', 1), t48('r', 1), 'REFORMER', 6, t48_at(at), t48_at(at) + interval '50 min', st::occurrence_status,
          case when st = 'cancelled' then 'unmet_minimum'::cancellation_cause end, t48('i', 1), true, 'flex', private, hidden);
  if pay is not null then
    insert into instructor_pay_records (studio_id, period_id, instructor_id, type, occurrence_id, amount_cents, currency, basis)
    values (t48('s', 1), t48('z', 1), t48('i', 1), 'class', t48('o', n), pay, 'PHP', jsonb_build_object('heads_paid', 1));
  end if;
  return t48('o', n);
end $$;
create or replace function t48_seat(o int, mi int, st text, src text default 'comp', ms uuid default null) returns uuid
language plpgsql as $$ declare v uuid; begin
  insert into bookings (studio_id, occurrence_id, member_id, membership_id, status, payment_source, booked_at)
  select t48('s', 1), t48('o', o), t48('m', mi), ms, st::booking_status, src::payment_source, c.starts_at - interval '2 days'
    from class_occurrences c where c.id = t48('o', o) returning id into v; return v; end $$;

do $$ declare b uuid; begin
  perform t48_class(1, '2026-02-20 09:00', null);              -- before opening: a test, never a first class
  perform t48_seat(1, 2, 'attended');
  perform t48_class(2, '2026-03-03 09:00', 90000);             -- launch week
  perform t48_seat(2, 1, 'attended');
  perform t48_class(3, '2026-03-09 06:00', 90000);             -- Monday 06:00 in Manila is still Sunday in UTC
  perform t48_seat(3, 2, 'attended');
  perform t48_class(4, '2026-04-01 06:00', 90000);             -- 1 April in Manila, 31 March in UTC
  perform t48_seat(4, 1, 'attended', 'class_pack', t48('k', 1));
  perform t48_class(5, '2026-04-07 18:00', 97500);
  perform t48_seat(5, 3, 'attended');
  b := t48_seat(5, 6, 'no_show');                              -- a fee kept: income of 500
  insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, kind, paid_at) values (t48('s', 1), t48('m', 6), b, 50000, 'PHP', 'succeeded', 'reservation_fee', t48_at('2026-04-05 10:00'));
  perform t48_class(6, '2026-04-08 18:00', 40000, 'cancelled');-- nobody came: the holding fee
  perform t48_seat(6, 4, 'cancelled');
  perform t48_class(7, '2026-04-09 18:00', 180000, 'scheduled', false, true);   -- hidden: pay counts, the timetable counts do not
  perform t48_class(8, '2026-04-16 18:00', null);              -- still to come this week
  perform t48_seat(8, 1, 'booked', 'class_pack', t48('k', 1));
  insert into payments (studio_id, member_id, booking_id, membership_id, amount_cents, currency, status, kind, source, paid_at) values
    (t48('s', 1), t48('m', 1), null, t48('k', 1), 450000, 'PHP', 'succeeded', null, null, t48_at('2026-03-10 10:00')),
    (t48('s', 1), t48('m', 1), null, t48('k', 1), 450000, 'PHP', 'succeeded', null, null, t48_at('2026-04-01 05:00')),      -- April in Manila, March in UTC
    (t48('s', 1), t48('m', 2), null, t48('k', 2), 150000, 'PHP', 'succeeded', null, null, t48_at('2026-04-08 10:00')),      -- day 30: not within 4 weeks
    (t48('s', 1), t48('m', 6), null, t48('k', 3), 150000, 'PHP', 'succeeded', null, null, t48_at('2026-04-10 10:00')),
    (t48('s', 1), t48('m', 5), null, null, 99900, 'PHP', 'succeeded', 'gift_card', null, t48_at('2026-04-10 10:00')),       -- a credit and a gift are not plans
    (t48('s', 1), t48('m', 3), null, t48('k', 1), 70000, 'PHP', 'succeeded', null, 'credit', t48_at('2026-04-10 10:00')),
    (t48('s', 1), t48('m', 3), null, t48('k', 1), 70000, 'PHP', 'failed', null, null, t48_at('2026-04-10 10:00'));
  insert into instructor_pay_records (studio_id, period_id, instructor_id, type, amount_cents, currency, basis, created_at)
  values (t48('s', 1), t48('z', 1), t48('i', 1), 'adjustment', 35000, 'PHP', '{}', t48_at('2026-04-02 10:00'));
end $$;

do $$
declare j jsonb := owner_overview_run(t48('s', 1), t48_now()); k jsonb; w jsonb; c jsonb; x jsonb;
begin
  raise notice '--- the cards, in Manila days';
  perform expect_text('A1 the day is Manila''s', j ->> 'today', '2026-04-15');
  k := j -> 'now';
  perform expect_text('A2 this month so far', (k ->> 'from') || ' ' || (k ->> 'to'), '2026-04-01 2026-04-15');
  perform expect_num('A3 class income: one pack seat and one kept fee', (k ->> 'income_cents')::bigint, 90000 + 50000);
  perform expect_num('A4 coach pay: classes, the holding fee, the hidden class and the adjustment', (k ->> 'pay_cents')::bigint, 90000 + 97500 + 40000 + 180000 + 35000);
  perform expect_num('A5 coach pay is the Pay page''s own total for the month', (k ->> 'pay_cents')::bigint,
    (select (m ->> 'total_cents')::bigint from jsonb_array_elements(pay_overview_run(t48('s', 1), t48_now()) -> 'months') m where m ->> 'month' = '2026-04-01'));
  perform expect_num('A6 money received, no gift card, credit or declined payment', (k ->> 'received_cents')::bigint, 450000 + 150000 + 150000 + 50000);
  perform expect_num('A7 new sign-ups, without creators, staff, test, merged or demo', (k ->> 'signups')::bigint, 4);
  perform expect_num('A8 active paying: the pack and the intro offer', (k ->> 'paying')::bigint, 2);
  perform expect_num('A9 one of them on an intro offer', (k ->> 'intro')::bigint, 1);
  perform expect_text('A10 first class to paid: one of two, the other bought on day 30', (k ->> 'paid_n') || '/' || (k ->> 'paid_of'), '1/2');
  perform expect_text('A11 nobody is 8 weeks in yet', (k ->> 'stay_n') || '/' || (k ->> 'stay_of'), '0/0');
  perform expect_text('A12 and it can be from 8 weeks after opening', j ->> 'stay_from', '2026-04-27');
  k := j -> 'before';
  perform expect_text('A13 the same days of last month, 14 of them open', (k ->> 'from') || ' ' || (k ->> 'to') || ' ' || (k ->> 'open_days'), '2026-03-01 2026-03-15 14');
  perform expect_text('A14 last month: income, pay, received, sign-ups, paying', concat_ws(' ', k ->> 'income_cents', k ->> 'pay_cents', k ->> 'received_cents', k ->> 'signups', k ->> 'paying'), '0 180000 450000 2 1');

  raise notice '--- the weeks';
  w := j -> 'weeks';
  perform expect_text('B1 every week from launch, in order', (select string_agg(e ->> 'week', ' ' order by n) from jsonb_array_elements(w) with ordinality t(e, n)),
    '2026-03-02 2026-03-09 2026-03-16 2026-03-23 2026-03-30 2026-04-06 2026-04-13');
  perform expect_text('B2 launch and running are marked', concat_ws(' ', w -> 0 ->> 'launch', w -> 1 ->> 'launch', w -> 6 ->> 'running', w -> 5 ->> 'running'), 'true false true false');
  perform expect_num('B3 a Monday 06:00 class belongs to that Monday''s week', (w -> 1 ->> 'new')::bigint, 1);
  perform expect_num('B4 the week of 30 March holds the 1 April class', (w -> 4 ->> 'income_cents')::bigint, 90000);
  perform expect_num('B5 the week of 6 April pay', (w -> 5 ->> 'pay_cents')::bigint, 97500 + 40000 + 180000);
  perform expect_num('B6 weekly pay adds up to the pay lines', (select sum((e ->> 'pay_cents')::bigint)::bigint from jsonb_array_elements(w) e),
    (select sum(amount_cents)::bigint from instructor_pay_records where studio_id = t48('s', 1)));
  perform expect_num('B7 weekly income adds up to the classes', (select sum((e ->> 'income_cents')::bigint)::bigint from jsonb_array_elements(w) e),
    (select sum(income_cents)::bigint from class_money_run(t48('s', 1), '2026-03-02')));
  perform expect_text('B8 active, lapsed and paying at the end of 12 April', concat_ws(' ', w -> 5 ->> 'active', w -> 5 ->> 'lapsed', w -> 5 ->> 'paying'), '2 0 3');
  perform expect_text('B9 Bea lapses once the plan has ended', concat_ws(' ', w -> 6 ->> 'active', w -> 6 ->> 'lapsed'), '2 1');
  perform expect_text('B10 nobody lapses in the first weeks', concat_ws(' ', w -> 0 ->> 'lapsed', w -> 3 ->> 'lapsed'), '0 0');

  raise notice '--- the funnel and the plans';
  perform expect_text('C1 signed up, booked, came, bought, again', concat_ws(' ', j #>> '{funnel,signed}', j #>> '{funnel,booked}', j #>> '{funnel,came}', j #>> '{funnel,bought}', j #>> '{funnel,again}'), '6 5 3 2 1');
  perform expect_num('C2 one bought and has not come', (j #>> '{funnel,bought_not_came}')::bigint, 1);
  perform expect_text('C3 the months, from opening', (select string_agg((e ->> 'month') || '=' || (e ->> 'total_cents'), ' ' order by n) from jsonb_array_elements(j -> 'months') with ordinality t(e, n)),
    '2026-03-01=450000 2026-04-01=800000');
  perform expect_num('C4 the plans add up to the month', (select sum((e ->> 'cents')::bigint)::bigint from jsonb_array_elements(j -> 'plans') e where e ->> 'month' = '2026-04-01'), 800000);
  perform expect_num('C5 and are the Pay page''s class income', 800000,
    (select (s ->> 'income_cents')::bigint from jsonb_array_elements(pay_overview_run(t48('s', 1), t48_now()) -> 'share') s where s ->> 'month' = '2026-04-01'));

  raise notice '--- eight weeks on';
  k := owner_overview_run(t48('s', 1), t48_at('2026-05-04 12:00')) -> 'now';
  perform expect_text('D1 one of two came again in weeks 5 to 8', (k ->> 'stay_n') || '/' || (k ->> 'stay_of'), '1/2');
  k := owner_overview_run(t48('s', 1), t48_at('2026-12-30 12:00'));
  perform expect_num('D2 later, the last 26 weeks', jsonb_array_length(k -> 'weeks'), 26);
  perform expect_text('D3 and the page offers the rest', k ->> 'more', 'true');
  perform expect_num('D4 which is every week', jsonb_array_length(owner_overview_run(t48('s', 1), t48_at('2026-12-30 12:00'), true) -> 'weeks'), 44);
  perform expect_text('D5 the Christmas and New Year weeks are marked', (select string_agg(e ->> 'week', ' ' order by e ->> 'week') from jsonb_array_elements(k -> 'weeks') e where (e ->> 'holiday')::boolean), '2026-12-21 2026-12-28');

  raise notice '--- the class overview';
  c := class_overview_run(t48('s', 1), t48_now()); w := c -> 'weeks';
  perform expect_text('E1 the week of 6 April: scheduled, ran, cancelled, booked', concat_ws(' ', w -> 5 ->> 'sched', w -> 5 ->> 'ran', w -> 5 ->> 'cancelled', w -> 5 ->> 'booked'), '2 1 1 3');
  perform expect_text('E2 this week so far: one still to come', concat_ws(' ', w -> 6 ->> 'sched', w -> 6 ->> 'ran', w -> 6 ->> 'coming', w -> 6 ->> 'booked'), '1 0 1 1');

  raise notice '--- new and unopened studios';
  x := owner_overview_run(t48('s', 2), t48_now());
  perform expect_text('F1 a new studio gets its one week and zeros', concat_ws(' ', x ->> 'state', jsonb_array_length(x -> 'weeks'), x #>> '{now,income_cents}', x #>> '{now,paying}', x #>> '{funnel,signed}', jsonb_array_length(x -> 'plans')), 'ok 1 0 0 0 0');
  x := class_overview_run(t48('s', 2), t48_now());
  perform expect_text('F2 and no hours or slots', concat_ws(' ', x ->> 'state', jsonb_array_length(x -> 'hours'), jsonb_array_length(x -> 'best'), jsonb_array_length(x -> 'worst'), x #>> '{weeks,0,booked}'), 'ok 0 0 0 0');
  perform expect_text('F3 a studio not open yet says so', (owner_overview_run(t48('s', 3), t48_now()) ->> 'state') || (class_overview_run(t48('s', 3), t48_now()) ->> 'state'), 'emptyempty');
end $$;

\echo '--- who may look'
create or replace function t48_as(u int) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', json_build_object('sub', t48('u', u), 'role', 'authenticated')::text, true); end $$;
grant execute on function t48(text, int), t48_as(int), expect_refusal(text, text, text), expect_text(text, text, text) to authenticated, anon;
begin;
set local role authenticated;
do $$ declare u int; begin
  foreach u in array array[1, 2] loop
    perform t48_as(u);
    perform expect_text('G1 owner and manager read both, caller ' || u, (owner_overview(t48('s', 1)) ->> 'state') || (class_overview(t48('s', 1)) ->> 'state'), 'okok');
  end loop;
  foreach u in array array[3, 4, 5, 6] loop
    perform t48_as(u);
    perform expect_refusal('G2 front desk, a coach, nobody''s staff and another studio''s owner cannot, caller ' || u, 'PT403', format('select owner_overview(%L)', t48('s', 1)));
    perform expect_refusal('G3 nor the class overview, caller ' || u, 'PT403', format('select class_overview(%L)', t48('s', 1)));
  end loop;
  perform t48_as(1);
  perform expect_refusal('G4 the unguarded readers are closed', '42501', format('select owner_overview_run(%L, now())', t48('s', 1)));
  perform expect_refusal('G5 and the class money', '42501', format('select * from class_money_run(%L, current_date)', t48('s', 1)));
end $$;
rollback;
begin;
set local role anon;
select expect_refusal('G6 anon cannot', '42501', format('select owner_overview(%L)', t48('s', 1)));
select expect_refusal('G7 anon cannot read the class overview', '42501', format('select class_overview(%L)', t48('s', 1)));
rollback;

\echo 'Decision 148: the owner overview suite passed'
