-- =============================================================================
-- Decision 137, Phase B (Step 46): timetable demand insights.
-- UUID space 137d, checked free. After `supabase db reset`.
--
-- A fixture shaped like Reform: launch week five weeks back (opened_on), four
-- complete weeks after it, a class next week in every slot. Each rule fires on
-- one slot and stays quiet on a slot one week short of it. Also: a slot whose
-- tier switches week to week (judged per week), a coach change inside a slot
-- (one slot, two coaches), a hidden week (excluded), a launch week that would
-- tip a rule if counted (excluded), what counts as booked, the one-tap actions
-- with their evidence and the hard budget, the signal writer, the purge, who
-- may read, and anon sixteen.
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
create or replace function expect_raise(label text, code text, sql text)
returns void language plpgsql as $$ begin
  begin execute sql; raise exception 'FAIL  %  expected %, no error', label, code;
  exception when others then
    if sqlstate = code then raise notice 'PASS  %  (%)', label, code;
    else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if; end; end $$;

-- --- helpers --------------------------------------------------------------------
create or replace function t137_w0() returns date language sql stable as $$
  select date_trunc('week', now() at time zone 'Asia/Manila')::date $$;
create or replace function t137_at(weekoff int, dow int, hr int) returns timestamptz language sql stable as $$
  select ((t137_w0() + 7 * weekoff + (dow - 1))::timestamp + make_interval(hours => hr)) at time zone 'Asia/Manila' $$;
create or replace function t137_m(i int) returns uuid language sql immutable as $$
  select ('137d0000-0000-0000-0000-0000000d00' || lpad(i::text, 2, '0'))::uuid $$;
create or replace function t137_s(i int) returns uuid language sql immutable as $$
  select ('137d0000-0000-0000-0000-00000000a0' || lpad(i::text, 2, '0'))::uuid $$;
-- one class of a slot in a given week; returns its id
create or replace function t137_occ(sid uuid, weekoff int, dow int, hr int, tier text,
                                    instr uuid, status text default 'scheduled', hidden boolean default false,
                                    ctype uuid default '137d0000-0000-0000-0000-00000000c7a1')
returns uuid language plpgsql as $$
declare v uuid; st timestamptz := t137_at(weekoff, dow, hr); ser class_series%rowtype;
begin
  select * into ser from class_series where id = sid;
  insert into class_occurrences (studio_id, location_id, class_type_id, room_id, name, capacity, booked_count,
         starts_at, ends_at, status, cancellation_cause, series_id, instructor_id, flex, guarantee_tier,
         hidden_from_members, minimum_bookings)
  values (ser.studio_id, ser.location_id, ctype, ser.room_id, ser.name, 8, 0, st, st + interval '50 min',
          status::occurrence_status, case when status = 'cancelled' then 'unmet_minimum'::cancellation_cause end,
          sid, instr, tier = 'flex', tier::guarantee_tier, hidden, case when tier = 'flex' then 2 end)
  returning id into v;
  return v;
end $$;
create or replace function t137_book(occ uuid, mi int, status text default 'attended', cby uuid default null,
                                     wl int default null)
returns uuid language plpgsql as $$
declare v uuid; o class_occurrences%rowtype;
begin
  select * into o from class_occurrences where id = occ;
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at,
                        cancelled_at, cancelled_by, waitlist_position, is_late_cancel)
  values (o.studio_id, occ, t137_m(mi), status::booking_status, 'membership', o.starts_at - interval '1 day',
          case when status in ('cancelled','late_cancelled') then o.starts_at - interval '2 hours' end,
          cby, wl, status = 'late_cancelled')
  returning id into v;
  return v;
end $$;
create or replace function t137_books(occ uuid, n int, first_member int default 1) returns void language plpgsql as $$
declare j int; begin
  for j in 0 .. n - 1 loop perform t137_book(occ, first_member + j); end loop; end $$;
create or replace function t137_hold(occ uuid, instr uuid) returns void language plpgsql as $$
begin
  insert into instructor_pay_records (studio_id, instructor_id, period_id, occurrence_id, type, amount_cents, currency, basis)
  values ('137d0000-0000-0000-0000-0000000000a1', instr, '137d0000-0000-0000-0000-00000000aa01', occ, 'class', 40000, 'PHP',
          '{"kind":"group","tier":"core","outcome":"not_running","holding_model":"flat","holding_flat_cents":40000}'::jsonb);
end $$;
create or replace function t137_layer_slot(j jsonb, dow int, hr int, tkey text) returns jsonb language sql as $$
  select s from jsonb_array_elements(j->'slots') s
   where (s->>'dow')::int = dow and (s->>'hr')::int = hr and s->>'type_key' = tkey limit 1 $$;

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id) values
  ('137d0000-0000-0000-0000-00000000a0a1'),  -- owner
  ('137d0000-0000-0000-0000-00000000a0f1'),  -- front desk
  ('137d0000-0000-0000-0000-00000000a0e1'),  -- stranger: no staff or member row anywhere
  ('137d0000-0000-0000-0000-00000000c002'),  -- member 2
  ('137d0000-0000-0000-0000-00000000c005'),  -- member 5
  ('137d0000-0000-0000-0000-00000000c020');  -- member 20 (signals)
insert into profiles (id, email, full_name) values
  ('137d0000-0000-0000-0000-00000000a0a1','own@137d.example','Olive Owner'),
  ('137d0000-0000-0000-0000-00000000a0f1','fd@137d.example','Fran Desk'),
  ('137d0000-0000-0000-0000-00000000a0e1','x@137d.example','Stan Ger'),
  ('137d0000-0000-0000-0000-00000000c002','m2@137d.example','Mem Two'),
  ('137d0000-0000-0000-0000-00000000c005','m5@137d.example','Mem Five'),
  ('137d0000-0000-0000-0000-00000000c020','m20@137d.example','Mem Twenty');
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('137d0000-0000-0000-0000-0000000000a1','Demand Studio','137d-demand','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, flex_min_bookings, core_min_bookings, flex_enabled, guarantees_enabled, opened_on)
values ('137d0000-0000-0000-0000-0000000000a1', 2, 1, true, true, t137_w0() - 34);  -- a Tuesday in week -5
insert into locations (id, studio_id, name, is_primary) values
  ('137d0000-0000-0000-0000-00000000a0cc','137d0000-0000-0000-0000-0000000000a1','Main',true);
insert into studio_staff (studio_id, user_id, email, role, status) values
  ('137d0000-0000-0000-0000-0000000000a1','137d0000-0000-0000-0000-00000000a0a1','own@137d.example','owner','active'),
  ('137d0000-0000-0000-0000-0000000000a1','137d0000-0000-0000-0000-00000000a0f1','fd@137d.example','front_desk','active');
insert into instructors (id, studio_id, display_name, status, core_classes_per_week) values
  ('137d0000-0000-0000-0000-0000000001a1','137d0000-0000-0000-0000-0000000000a1','Ann Coach','active', 1),
  ('137d0000-0000-0000-0000-0000000002a1','137d0000-0000-0000-0000-0000000000a1','Ben Coach','active', 21),
  ('137d0000-0000-0000-0000-0000000003a1','137d0000-0000-0000-0000-0000000000a1','Cy Coach','active', 21);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('137d0000-0000-0000-0000-00000000c7a1','137d0000-0000-0000-0000-0000000000a1','Reformer',50,8),
  ('137d0000-0000-0000-0000-00000000c7a2','137d0000-0000-0000-0000-0000000000a1','Mat',50,8);
insert into pay_periods (id, studio_id, starts_on, ends_on)
values ('137d0000-0000-0000-0000-00000000aa01','137d0000-0000-0000-0000-0000000000a1', t137_w0() - 70, t137_w0() + 30);
do $$ declare i int; begin
  for i in 1..20 loop
    insert into members (id, studio_id, first_name, last_name, email, status, user_id)
    values (t137_m(i), '137d0000-0000-0000-0000-0000000000a1', 'Mem' || i, 'Pool', 'mem' || i || '@137d.example', 'active',
            case i when 2 then '137d0000-0000-0000-0000-00000000c002'::uuid
                   when 5 then '137d0000-0000-0000-0000-00000000c005'::uuid
                   when 20 then '137d0000-0000-0000-0000-00000000c020'::uuid end);
  end loop;
end $$;

-- the slots: (n, name, dow, hr, tier now, coach of next week's class, class type)
do $$
declare r record; rm uuid;
  st uuid := '137d0000-0000-0000-0000-0000000000a1'; loc uuid := '137d0000-0000-0000-0000-00000000a0cc';
  ann uuid := '137d0000-0000-0000-0000-0000000001a1'; ben uuid := '137d0000-0000-0000-0000-0000000002a1';
  cy uuid := '137d0000-0000-0000-0000-0000000003a1';
begin
  for r in select * from (values
    (1,'A Mon 7',1,7,'flex','ann','r'), (2,'A2 Mon 8',1,8,'flex','ben','r'),
    (3,'L Tue 7',2,7,'flex','ben','r'), (4,'N Wed 7',3,7,'flex','ann','r'),
    (5,'T Thu 7',4,7,'core','ben','r'), (6,'T2 Thu 8',4,8,'core','ben','r'),
    (7,'P Fri 7',5,7,'core','ben','r'), (8,'P2 Fri 8',5,8,'core','ben','r'),
    (9,'C Sat 7',6,7,'core','ben','r'), (10,'C2 Sat 8',6,8,'core','ben','r'),
    (11,'C3 Sat 10',6,10,'core','ben','r'), (12,'C4 Sat 11',6,11,'core','ben','r'),
    (13,'B Sun 7',7,7,'core','ben','m'), (14,'BR Sun 7',7,7,'core','cy','r')
  ) t(n, name, dow, hr, tier, coach, ct) loop
    insert into rooms (studio_id, location_id, name, capacity) values (st, loc, 'Room ' || r.n, 8) returning id into rm;
    insert into class_series (id, studio_id, location_id, class_type_id, room_id, name, capacity, duration_minutes,
                              rrule, starts_on, time_of_day, status, instructor_id, guarantee_tier, flex)
    values (t137_s(r.n), st, loc,
            case r.ct when 'm' then '137d0000-0000-0000-0000-00000000c7a2'::uuid else '137d0000-0000-0000-0000-00000000c7a1'::uuid end,
            rm, r.name, 8, 50, 'FREQ=WEEKLY;BYDAY=MO', current_date + 400, make_time(r.hr, 0, 0), 'active',
            case r.coach when 'ann' then ann when 'cy' then cy else ben end, r.tier::guarantee_tier, r.tier = 'flex');
    -- next week's class, the one the actions act on
    perform t137_occ(t137_s(r.n), 1, r.dow, r.hr, r.tier, case r.coach when 'ann' then ann when 'cy' then cy else ben end,
                     ctype => case r.ct when 'm' then '137d0000-0000-0000-0000-00000000c7a2'::uuid
                                        else '137d0000-0000-0000-0000-00000000c7a1'::uuid end);
  end loop;
end $$;

-- history (week -5 is launch week)
do $$
declare ann uuid := '137d0000-0000-0000-0000-0000000001a1'; ben uuid := '137d0000-0000-0000-0000-0000000002a1';
        o uuid; b uuid; k int; cnt int[];
        own uuid := '137d0000-0000-0000-0000-00000000a0a1';
begin
  -- A Mon 7, flex, make core: 3,4,3,1 newest first (3 of 4 at 3+); Ann last week, Ben before; launch 8.
  cnt := array[3,4,3,1];
  for k in 1..4 loop
    o := t137_occ(t137_s(1), -k, 1, 7, 'flex', case when k = 1 then ann else ben end);
    perform t137_books(o, cnt[k]);
  end loop;
  o := t137_occ(t137_s(1), -5, 1, 7, 'flex', ben); perform t137_books(o, 8);
  -- A2 Mon 8, flex, one week short: 3,3,1,1.
  cnt := array[3,3,1,1];
  for k in 1..4 loop o := t137_occ(t137_s(2), -k, 1, 8, 'flex', ben); perform t137_books(o, cnt[k]); end loop;
  -- L Tue 7, flex: 3,3,1, no class in week -4, launch week 4. Counting launch would make it 3 of 4.
  cnt := array[3,3,1];
  for k in 1..3 loop o := t137_occ(t137_s(3), -k, 2, 7, 'flex', ben); perform t137_books(o, cnt[k]); end loop;
  o := t137_occ(t137_s(3), -5, 2, 7, 'flex', ben); perform t137_books(o, 4);
  -- N Wed 7, flex: 3,3, HIDDEN week -3 (5 booked, excluded), 3; launch 0. Make core on 3 of 3 weeks with data.
  o := t137_occ(t137_s(4), -1, 3, 7, 'flex', ben); perform t137_books(o, 3);
  o := t137_occ(t137_s(4), -2, 3, 7, 'flex', ben); perform t137_books(o, 3);
  o := t137_occ(t137_s(4), -3, 3, 7, 'flex', ben, hidden => true); perform t137_books(o, 5);
  o := t137_occ(t137_s(4), -4, 3, 7, 'flex', ben); perform t137_books(o, 3);
  o := t137_occ(t137_s(4), -5, 3, 7, 'flex', ben);
  -- T Thu 7, the tier switches every week: core empty + holding (-4), flex lost 0 (-3),
  -- core empty + holding (-2), flex lost with 1 booked (-1). Flex it: 2 core weeks paid for nobody.
  o := t137_occ(t137_s(5), -4, 4, 7, 'core', ben, 'cancelled'); perform t137_hold(o, ben);
  o := t137_occ(t137_s(5), -3, 4, 7, 'flex', ben, 'cancelled');
  o := t137_occ(t137_s(5), -2, 4, 7, 'core', ben, 'cancelled'); perform t137_hold(o, ben);
  o := t137_occ(t137_s(5), -1, 4, 7, 'flex', ben, 'cancelled');
  perform t137_book(o, 6, 'cancelled', null);  -- cancelled with the class: still booked
  -- T2 Thu 8, core: holding for nobody only last week, 2 booked the others. One week short.
  o := t137_occ(t137_s(6), -1, 4, 8, 'core', ben, 'cancelled'); perform t137_hold(o, ben);
  for k in 2..4 loop o := t137_occ(t137_s(6), -k, 4, 8, 'core', ben); perform t137_books(o, 2); end loop;
  -- P Fri 7, core, 2 booked a week. Wanted: waitlist m10 (-1), abandoned checkout m11 (-2),
  -- a page open m12 (-3), and an open by m1 who booked that week (-4, not counted).
  for k in 1..4 loop
    o := t137_occ(t137_s(7), -k, 5, 7, 'core', ben); perform t137_books(o, 2);
    if k = 1 then perform t137_book(o, 10, 'waitlisted', null, 1); end if;
    if k = 2 then
      b := t137_book(o, 11, 'cancelled', null);
      insert into xendit_purchases (studio_id, member_id, kind, status, booking_id, amount_cents, currency)
      values ('137d0000-0000-0000-0000-0000000000a1', t137_m(11), 'checkout', 'failed', b, 90000, 'PHP');
    end if;
    if k = 3 then
      insert into demand_signals (studio_id, member_id, occurrence_id, kind, created_at)
      values ('137d0000-0000-0000-0000-0000000000a1', t137_m(12), o, 'open', now() - interval '20 days');
    end if;
    if k = 4 then
      insert into demand_signals (studio_id, member_id, occurrence_id, kind, created_at)
      values ('137d0000-0000-0000-0000-0000000000a1', t137_m(1), o, 'open', now() - interval '27 days');
    end if;
  end loop;
  -- P2 Fri 8, core, 2 booked a week. Wanted: refused tap m13 (-1), waitlist m14 (-2). One short.
  for k in 1..4 loop
    o := t137_occ(t137_s(8), -k, 5, 8, 'core', ben); perform t137_books(o, 2);
    if k = 1 then
      insert into demand_signals (studio_id, member_id, occurrence_id, kind, reason, created_at)
      values ('137d0000-0000-0000-0000-0000000000a1', t137_m(13), o, 'refused', 'full', now() - interval '6 days');
    end if;
    if k = 2 then perform t137_book(o, 14, 'waitlisted', null, 1); end if;
  end loop;
  -- C Sat 7, core, nobody in 4 weeks, no holding recorded, no waitlist: consolidate into Sat 8.
  for k in 1..4 loop perform t137_occ(t137_s(9), -k, 6, 7, 'core', ben); end loop;
  -- C2 Sat 8, core, 4 a week (the hour that fills).
  for k in 1..4 loop o := t137_occ(t137_s(10), -k, 6, 8, 'core', ben); perform t137_books(o, 4); end loop;
  -- C3 Sat 10, core, zero except 1 in week -2. One short.
  for k in 1..4 loop o := t137_occ(t137_s(11), -k, 6, 10, 'core', ben); if k = 2 then perform t137_books(o, 1); end if; end loop;
  -- C4 Sat 11, core, zero but a waitlist row last week: not consolidate (and 1 wanted is not promote).
  for k in 1..4 loop o := t137_occ(t137_s(12), -k, 6, 11, 'core', ben); if k = 1 then perform t137_book(o, 15, 'waitlisted', null, 1); end if; end loop;
  -- B Sun 7 Mat, what counts as booked, last week: m1 attended (yes), m2 cancelled herself (no),
  -- m3 cancelled by the owner (yes), m4 cancelled by nobody on a running class, an expired
  -- checkout hold (no, and wanted), m5 late-cancelled herself (no). 2 booked the other weeks.
  o := t137_occ(t137_s(13), -1, 7, 7, 'core', ben, ctype => '137d0000-0000-0000-0000-00000000c7a2');
  perform t137_book(o, 1);
  perform t137_book(o, 2, 'cancelled', '137d0000-0000-0000-0000-00000000c002');
  perform t137_book(o, 3, 'cancelled', own);
  b := t137_book(o, 4, 'cancelled', null);
  insert into xendit_purchases (studio_id, member_id, kind, status, booking_id, amount_cents, currency)
  values ('137d0000-0000-0000-0000-0000000000a1', t137_m(4), 'checkout', 'expired', b, 90000, 'PHP');
  perform t137_book(o, 5, 'late_cancelled', '137d0000-0000-0000-0000-00000000c005');
  for k in 2..4 loop
    o := t137_occ(t137_s(13), -k, 7, 7, 'core', ben, ctype => '137d0000-0000-0000-0000-00000000c7a2');
    perform t137_books(o, 2);
  end loop;
  -- BR Sun 7 Reformer: same hour, another type, its own slot. 1 booked last week.
  o := t137_occ(t137_s(14), -1, 7, 7, 'core', '137d0000-0000-0000-0000-0000000003a1'); perform t137_books(o, 1, 7);
end $$;

-- =============================================================================
-- 1. The roll-up and the ledger
-- =============================================================================
select expect_true('1a roll-up runs as the backend', (demand_rollup_run('137d0000-0000-0000-0000-0000000000a1')->>'ok')::boolean);
select expect_text('1b launch week is the week of opened_on (week -5)',
  (select week::text from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1' and is_launch limit 1),
  (t137_w0() - 35)::text);
select expect_num('1c launch week rows are flagged and only those',
  (select count(*) from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1' and is_launch
      and week <> t137_w0() - 35), 0);
select expect_num('1d one record per slot-week: A Mon 7 has 5 past weeks',
  (select count(*) from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 1 and hr = 7), 5);
select expect_num('1e the hidden week of N is left out',
  (select count(*) from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 3 and hr = 7 and week = t137_w0() - 21), 0);
select expect_num('1f the no-class week of L is left out (no row in week -4)',
  (select count(*) from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 2 and hr = 7 and week = t137_w0() - 28), 0);
select expect_text('1g tier is read per week (T: flex, core, flex, core newest first)',
  (select string_agg(tier, ',' order by week desc) from demand_slot_weeks
    where studio_id = '137d0000-0000-0000-0000-0000000000a1' and dow = 4 and hr = 7 and week < t137_w0()),
  'flex,core,flex,core');
select expect_text('1h a coach change stays one slot, the coach is evidence (A: Ann last week, Ben before)',
  (select string_agg(array_to_string(coaches, '+'), ',' order by week desc) from demand_slot_weeks
    where studio_id = '137d0000-0000-0000-0000-0000000000a1' and dow = 1 and hr = 7 and week between t137_w0() - 14 and t137_w0() - 7),
  'Ann Coach,Ben Coach');
select expect_num('1i booked: attended and a staff cancel count; own cancel, own late cancel and a swept hold do not',
  (select booked from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 7 and hr = 7 and type_key = '137d0000-0000-0000-0000-00000000c7a2' and week = t137_w0() - 7), 2);
select expect_num('1j the same hour with another class type is its own slot',
  (select count(distinct type_key) from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 7 and hr = 7 and week = t137_w0() - 7), 2);
select expect_num('1k a booking cancelled with its class counts (T last week: 1)',
  (select booked from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 4 and hr = 7 and week = t137_w0() - 7), 1);
select expect_true('1l the swept hold is wanted, not booked (B last week, checkout m4)',
  (select t137_m(4) = any(wanted_checkout) and not (t137_m(4) = any(booked_members))
     from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 7 and hr = 7 and type_key = '137d0000-0000-0000-0000-00000000c7a2' and week = t137_w0() - 7));
select expect_num('1m a page open by a member who booked that week is not wanted (P week -4)',
  (select cardinality(wanted_open) from demand_slot_weeks where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and dow = 5 and hr = 7 and week = t137_w0() - 28), 0);

-- =============================================================================
-- 2. The rules
-- =============================================================================
create or replace function t137_rule(dow int, hr int) returns text language sql as $$
  select rule from demand_recommendations
   where studio_id = '137d0000-0000-0000-0000-0000000000a1' and week = t137_w0() and dow = $1 and hr = $2
     and type_key = '137d0000-0000-0000-0000-00000000c7a1' $$;
select expect_text('2a Make core: A flex, 3+ in 3 of the last 4', t137_rule(1, 7), 'make_core');
select expect_text('2b one short: A2 3+ in 2 of 4, no rule', t137_rule(1, 8), null);
select expect_text('2c launch week excluded: L would be 3 of 4 with it, is 2 of 3 without', t137_rule(2, 7), null);
select expect_text('2d hidden week excluded: N is 3 of 3 weeks with data', t137_rule(3, 7), 'make_core');
select expect_num('2e N has 3 weeks with data',
  (select (evidence->>'n_weeks')::int from demand_recommendations where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and week = t137_w0() and dow = 3 and hr = 7), 3);
select expect_text('2f Flex it on a slot that switched tier: T, 2 core weeks paid for nobody', t137_rule(4, 7), 'flex_it');
select expect_num('2g T counted its core weeks only',
  (select (evidence->>'core_empty_paid')::int from demand_recommendations where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and week = t137_w0() and dow = 4 and hr = 7), 2);
select expect_text('2h one short: T2 paid for nobody once, no rule', t137_rule(4, 8), null);
select expect_text('2i Promote: P, 3 members wanted it, seats free', t137_rule(5, 7), 'promote');
select expect_num('2j P wanted: waitlist, checkout, open = 3',
  (select (evidence->>'wanted')::int from demand_recommendations where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and week = t137_w0() and dow = 5 and hr = 7), 3);
select expect_text('2k one short: P2 2 wanted, no rule', t137_rule(5, 8), null);
select expect_text('2l Consolidate: C nobody in 4 weeks, no waitlist', t137_rule(6, 7), 'consolidate');
select expect_num('2m C merges into Sat 8, the hour that fills',
  (select (evidence->'merge_into'->>'hr')::int from demand_recommendations where studio_id = '137d0000-0000-0000-0000-0000000000a1'
      and week = t137_w0() and dow = 6 and hr = 7), 8);
select expect_text('2n one short: C3 one booking in 4 weeks, no rule', t137_rule(6, 10), null);
select expect_text('2o a waitlist blocks Consolidate: C4, no rule', t137_rule(6, 11), null);
select expect_text('2p the hour that fills has no rule: C2', t137_rule(6, 8), null);
select expect_num('2q five recommendations in all',
  (select count(*) from demand_recommendations where studio_id = '137d0000-0000-0000-0000-0000000000a1' and week = t137_w0()), 5);

-- =============================================================================
-- 3. The Demand layer read, the strip, who may read
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0a1',false);
create temp table t137_layer as select demand_layer('137d0000-0000-0000-0000-0000000000a1') as j;
select expect_num('3a strip: last week bookings', (select (j->'strip'->>'bookings')::int from t137_layer), 24);
select expect_num('3b strip: wanted (waitlist + checkout) last week', (select (j->'strip'->>'wanted')::int from t137_layer), 3);
select expect_num('3c strip: wanted from the signals last week', (select (j->'strip'->>'wanted_signals')::int from t137_layer), 1);
select expect_num('3d strip: flex lost with 1 booked', (select (j->'strip'->>'flex_lost_1')::int from t137_layer), 1);
select expect_num('3e strip: holding fees on empty cores (cents)', (select (j->'strip'->>'holding_cents')::int from t137_layer), 40000);
select expect_num('3f strip: classes ran', (select (j->'strip'->>'ran')::int from t137_layer), 12);
select expect_num('3g strip: classes scheduled', (select (j->'strip'->>'scheduled')::int from t137_layer), 14);
select expect_text('3h strip: busiest window is Sat 8',
  (select (j->'strip'->'busiest'->>'dow') || ' ' || (j->'strip'->'busiest'->>'hr') from t137_layer), '6 8');
select expect_num('3i five actions', (select jsonb_array_length(j->'actions') from t137_layer), 5);
select expect_text('3j actions in order: make core first', (select j->'actions'->0->>'rule' from t137_layer), 'make_core');
select expect_true('3k launch week is shown apart on the slot (L)',
  (select t137_layer_slot(j, 2, 7, '137d0000-0000-0000-0000-00000000c7a1')->'launch' is not null from t137_layer));
select expect_num('3l L shows 3 weeks of evidence, launch not among them',
  (select jsonb_array_length(t137_layer_slot(j, 2, 7, '137d0000-0000-0000-0000-00000000c7a1')->'weeks') from t137_layer), 3);
select expect_num('3m the sheet shows the coach budget (Ann: 1)',
  (select (t137_layer_slot(j, 1, 7, '137d0000-0000-0000-0000-00000000c7a1')->'next'->'budget'->>'budget')::int from t137_layer), 1);
select expect_true('3n signals are not yet ready (under 4 weeks)', (select not (j->>'signals_ready')::boolean from t137_layer));

reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0f1',false);
select expect_raise('3o front desk gets nothing', 'PT403', $$select demand_layer('137d0000-0000-0000-0000-0000000000a1')$$);
select expect_num('3p front desk reads no ledger rows', (select count(*) from demand_slot_weeks), 0);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0e1',false);
select expect_raise('3q a caller with no staff row gets nothing', 'PT403', $$select demand_layer('137d0000-0000-0000-0000-0000000000a1')$$);
select expect_raise('3r the roll-up is not callable by a client role', '42501',
  $$select demand_rollup_run('137d0000-0000-0000-0000-0000000000a1')$$);
select expect_raise('3s the sweep is not callable by a client role', '42501', $$select demand_rollup_sweep_all()$$);
reset role;

-- =============================================================================
-- 4. One tap: the existing functions, the evidence, the hard budget
-- =============================================================================
create or replace function t137_next(sn int) returns uuid language sql as $$
  select id from class_occurrences where series_id = t137_s(sn) and starts_at > now() order by starts_at limit 1 $$;
select t137_next(1) as n1, t137_next(4) as n4, t137_next(5) as n5, t137_next(7) as n7,
       t137_next(8) as n8, t137_next(9) as n9 \gset
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0f1',false);
select expect_raise('4a front desk cannot act', 'PT403', format($$select demand_act(%L, 'hide', 'class')$$, :'n9'));
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0e1',false);
select expect_raise('4b a stranger cannot act', 'PT403', format($$select demand_act(%L, 'hide', 'class')$$, :'n9'));
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0a1',false);
select expect_true('4c Make core from next week on A (Ann, budget 1, holds 0)',
  (demand_act(:'n1', 'make_core', 'series', t137_w0() + 7)->>'ok')::boolean);
reset role;
select expect_text('4d A next week is core now', (select g.tier::text from occurrence_guarantee_run(:'n1') g), 'core');
select expect_text('4e A series is core', (select guarantee_tier::text from class_series where id = t137_s(1)), 'core');
select expect_text('4f the audit row carries the rule as evidence',
  (select after->>'rule' from audit_logs where action = 'demand.action' and entity_id = :'n1'), 'make_core');
select expect_num('4g and the weeks behind it',
  (select (after->'evidence'->>'flex3')::int from audit_logs where action = 'demand.action' and entity_id = :'n1'), 3);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0a1',false);
select expect_raise('4h Make core is refused past the coach budget (N, Ann already holds 1 of 1)', 'PT409',
  format($$select demand_act(%L, 'make_core', 'class')$$, :'n4'));
reset role;
select expect_text('4i N is untouched', (select g.tier::text from occurrence_guarantee_run(:'n4') g), 'flex');
select expect_num('4j and nothing was logged for it',
  (select count(*) from audit_logs where action = 'demand.action' and entity_id = :'n4'), 0);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0a1',false);
select expect_true('4k Switch to flex on T', (demand_act(:'n5', 'switch_flex', 'series')->>'ok')::boolean);
select expect_true('4l Hide this slot on C (the class)', (demand_act(:'n9', 'hide', 'class')->>'ok')::boolean);
select expect_true('4m Send a push on P changes nothing and prefills',
  (demand_act(:'n7', 'push', 'class')->'result'->'prefill'->>'free_seats')::int = 8);
reset role;
select expect_text('4n T next week is flex', (select g.tier::text from occurrence_guarantee_run(:'n5') g), 'flex');
select expect_true('4o C next week is hidden', (select hidden_from_members from class_occurrences where id = :'n9'));
select expect_text('4p the four audit rows carry their rules',
  (select string_agg(after->>'rule', ',' order by after->>'rule') from audit_logs
    where action = 'demand.action' and studio_id = '137d0000-0000-0000-0000-0000000000a1'),
  'consolidate,flex_it,make_core,promote');
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0a1',false);
select expect_true('4q the layer marks an acted slot done',
  (select t137_layer_slot(demand_layer('137d0000-0000-0000-0000-0000000000a1'), 1, 7, '137d0000-0000-0000-0000-00000000c7a1')->'done' is not null));
reset role;

-- outcome: an action five weeks ago on B shows bookings before against after
insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
values ('137d0000-0000-0000-0000-0000000000a1', '137d0000-0000-0000-0000-00000000a0a1', 'demand.action', 'class_occurrences',
        t137_next(13), jsonb_build_object('action', 'make_core', 'rule', null,
          'slot', jsonb_build_object('dow', 7, 'hr', 7, 'type_key', '137d0000-0000-0000-0000-00000000c7a2', 'type_name', 'Mat')),
        t137_at(-5, 3, 12));
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0a1',false);
create temp table t137_out as
  select o from jsonb_array_elements(demand_layer('137d0000-0000-0000-0000-0000000000a1')->'outcomes') o
   where o->'slot'->>'type_key' = '137d0000-0000-0000-0000-00000000c7a2';
select expect_true('4r an action four full weeks old is ready', (select (o->>'ready')::boolean from t137_out));
select expect_num('4s its after line: bookings in the four weeks after', (select (o->>'after')::int from t137_out), 8);
reset role;

-- =============================================================================
-- 5. The signal writer, the purge, anon sixteen
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000c020',false);
select expect_true('5a a member records a page open', demand_signal_record(:'n8', 'open'));
select expect_true('5b a second open inside 30 minutes is dropped', not demand_signal_record(:'n8', 'open'));
select expect_true('5c a refused tap is recorded with its code', demand_signal_record(:'n8', 'refused', 'full'));
select expect_true('5d an unknown kind is dropped', not demand_signal_record(:'n8', 'booked'));
select expect_raise('5e the member cannot write the table directly', '42501',
  format($$insert into demand_signals (studio_id, member_id, occurrence_id, kind) values ('137d0000-0000-0000-0000-0000000000a1', %L, %L, 'open')$$,
         t137_m(20), :'n8'));
select expect_raise('5f nor read it', '42501', $$select count(*) from demand_signals$$);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137d0000-0000-0000-0000-00000000a0e1',false);
select expect_true('5g a caller with no member row is dropped', not demand_signal_record(:'n8', 'open'));
reset role; set role authenticated; select set_config('request.jwt.claim.sub','',false);
select expect_true('5h a signed-out caller is dropped', not demand_signal_record(:'n8', 'open'));
reset role; set role anon;
select expect_raise('5i anon cannot call the writer', '42501', format($$select demand_signal_record(%L, 'open')$$, :'n8'));
reset role;
select expect_num('5j exactly two signals were written for the member',
  (select count(*) from demand_signals where member_id = t137_m(20)), 2);
select expect_text('5k the refusal code is kept',
  (select reason from demand_signals where member_id = t137_m(20) and kind = 'refused'), 'full');

insert into demand_signals (studio_id, member_id, occurrence_id, kind, created_at)
values ('137d0000-0000-0000-0000-0000000000a1', t137_m(19), t137_next(8), 'open', now() - interval '91 days');
select expect_true('5l the sweep purges signals older than 90 days', (demand_rollup_sweep_all()->>'purged')::int >= 1);
select expect_num('5m the old one is gone', (select count(*) from demand_signals where member_id = t137_m(19)), 0);
select expect_num('5n the recent ones stay', (select count(*) from demand_signals where member_id = t137_m(20)), 2);

select expect_num('5o anon surface is exactly sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb' and p.proname not like 't137\_%'), 16);
select expect_true('5p demand_signals has no foreign key to class_occurrences',
  not exists (select 1 from pg_constraint where conrelid = 'demand_signals'::regclass and contype = 'f'));
