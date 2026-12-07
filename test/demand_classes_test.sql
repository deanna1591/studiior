-- =============================================================================
-- Decision 137 (b) (Step 48): an action shows the classes it will change.
-- UUID space 137b, checked free. After `supabase db reset`.
--
--  S2 Fri + Sat 14:00 flex (two weekdays): Sat wk3 already core, Sat wk2 with two
--     bookings. The list, the other-weekday rows, a mixed tick set applied per
--     class, the series row untouched, a greyed class refused, the repeat rule,
--     the series tick refused on two weekdays, Hide per class.
--  S1 Mon 07:00 flex (one weekday, Ann, budget 1): Make core with the series tick.
--  S5 Tue 09:00 flex (one weekday, Ann): the budget refused for a named week.
--  S3 Thu 18:00 core (one weekday): Switch to flex, the booked members told once.
--  One-off core class tomorrow, 1 booked, past its flex cut-off: the 21 (h) ask,
--     then confirmed.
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

-- --- helpers --------------------------------------------------------------------
create or replace function t37b_w0() returns date language sql stable as $$
  select date_trunc('week', now() at time zone 'Asia/Manila')::date $$;
create or replace function t37b_at(weekoff int, dow int, hr int) returns timestamptz language sql stable as $$
  select ((t37b_w0() + 7 * weekoff + (dow - 1))::timestamp + make_interval(hours => hr)) at time zone 'Asia/Manila' $$;
create or replace function t37b_s(n int) returns uuid language sql immutable as $$
  select ('137b0000-0000-0000-0000-00000000a00' || n)::uuid $$;
create or replace function t37b_m(i int) returns uuid language sql immutable as $$
  select ('137b0000-0000-0000-0000-0000000d00' || lpad(i::text, 2, '0'))::uuid $$;
create or replace function t37b_occ(sid uuid, weekoff int, dow int, hr int, tier text default null) returns uuid
language plpgsql as $$
declare v uuid; st timestamptz := t37b_at(weekoff, dow, hr); ser class_series%rowtype;
begin
  select * into ser from class_series where id = sid;
  insert into class_occurrences (studio_id, location_id, class_type_id, room_id, name, capacity, booked_count,
         starts_at, ends_at, status, series_id, instructor_id, flex, guarantee_tier, minimum_bookings, updated_at)
  values (ser.studio_id, ser.location_id, ser.class_type_id, ser.room_id, ser.name, 8, 0, st, st + interval '50 min',
          'scheduled', sid, ser.instructor_id, coalesce(tier, ser.guarantee_tier::text) = 'flex',
          coalesce(tier, ser.guarantee_tier::text)::guarantee_tier, 2, now() - interval '1 day')
  returning id into v;
  return v;
end $$;
create or replace function t37b_book(occ uuid, mi int) returns void language plpgsql as $$
declare o class_occurrences%rowtype;
begin
  select * into o from class_occurrences where id = occ;
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (o.studio_id, occ, t37b_m(mi), 'booked', 'membership', now() - interval '1 hour');
  update class_occurrences set booked_count = booked_count + 1 where id = occ;
end $$;
create or replace function t37b_find(sid uuid, weekoff int, dow int) returns uuid language sql stable as $$
  select id from class_occurrences where series_id = sid
     and (starts_at at time zone 'Asia/Manila')::date = t37b_w0() + 7 * weekoff + (dow - 1) $$;
create or replace function t37b_tier(occ uuid) returns text language sql stable as $$
  select g.tier::text from occurrence_guarantee_run(occ) g $$;
create or replace function t37b_cls(j jsonb, occ uuid) returns jsonb language sql as $$
  select c from jsonb_array_elements(j->'classes') c where (c->>'occurrence_id')::uuid = occ $$;

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id) values
  ('137b0000-0000-0000-0000-00000000a0a1'), ('137b0000-0000-0000-0000-00000000a0f1');
insert into profiles (id, email, full_name) values
  ('137b0000-0000-0000-0000-00000000a0a1','own@137b.example','Olive Owner'),
  ('137b0000-0000-0000-0000-00000000a0f1','fd@137b.example','Fran Desk');
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('137b0000-0000-0000-0000-0000000000a1','Classes Studio','137b-classes','Asia/Manila','PHP','PH','active');
-- flex cut-off 48 hours before, so tomorrow's class is past it
insert into studio_settings (studio_id, flex_min_bookings, core_min_bookings, flex_enabled, guarantees_enabled, opened_on,
                             flex_deadline_mode, flex_deadline_hours)
values ('137b0000-0000-0000-0000-0000000000a1', 2, 1, true, true, t37b_w0() - 70, 'hours_before', 48);
insert into locations (id, studio_id, name, is_primary) values
  ('137b0000-0000-0000-0000-00000000a0cc','137b0000-0000-0000-0000-0000000000a1','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('137b0000-0000-0000-0000-00000000a0dd','137b0000-0000-0000-0000-0000000000a1','137b0000-0000-0000-0000-00000000a0cc','Room',8);
insert into studio_staff (studio_id, user_id, email, role, status) values
  ('137b0000-0000-0000-0000-0000000000a1','137b0000-0000-0000-0000-00000000a0a1','own@137b.example','owner','active'),
  ('137b0000-0000-0000-0000-0000000000a1','137b0000-0000-0000-0000-00000000a0f1','fd@137b.example','front_desk','active');
insert into instructors (id, studio_id, display_name, status, core_classes_per_week) values
  ('137b0000-0000-0000-0000-0000000001a1','137b0000-0000-0000-0000-0000000000a1','Ann Coach','active', 1),
  ('137b0000-0000-0000-0000-0000000002a1','137b0000-0000-0000-0000-0000000000a1','Ben Coach','active', 21);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('137b0000-0000-0000-0000-00000000c7a1','137b0000-0000-0000-0000-0000000000a1','Reformer',50,8);
do $$ declare i int; begin
  for i in 1..6 loop
    insert into members (id, studio_id, first_name, last_name, email, status)
    values (t37b_m(i), '137b0000-0000-0000-0000-0000000000a1', 'Mem' || i, 'Pool', 'mem' || i || '@137b.example', 'active');
  end loop;
end $$;

insert into class_series (id, studio_id, location_id, class_type_id, room_id, name, capacity, duration_minutes,
                          rrule, starts_on, time_of_day, status, instructor_id, guarantee_tier, flex, minimum_bookings)
select t37b_s(n), '137b0000-0000-0000-0000-0000000000a1', '137b0000-0000-0000-0000-00000000a0cc',
       '137b0000-0000-0000-0000-00000000c7a1', '137b0000-0000-0000-0000-00000000a0dd', nm, 8, 50, rr,
       current_date + 400, make_time(hr, 0, 0), 'active', coach::uuid, tier::guarantee_tier, tier = 'flex', 2
  from (values (1, 'S1 Mon 7',      'FREQ=WEEKLY;BYDAY=MO',    7,  'flex', '137b0000-0000-0000-0000-0000000001a1'),
               (2, 'S2 Fri Sat 14', 'FREQ=WEEKLY;BYDAY=FR,SA', 14, 'flex', '137b0000-0000-0000-0000-0000000002a1'),
               (3, 'S3 Thu 18',     'FREQ=WEEKLY;BYDAY=TH',    18, 'core', '137b0000-0000-0000-0000-0000000002a1'),
               (5, 'S5 Tue 9',      'FREQ=WEEKLY;BYDAY=TU',    9,  'flex', '137b0000-0000-0000-0000-0000000001a1'))
       t(n, nm, rr, hr, tier, coach);

do $$ declare k int; begin
  for k in 2..4 loop
    perform t37b_occ(t37b_s(1), k, 1, 7);
    perform t37b_occ(t37b_s(2), k, 5, 14);
    perform t37b_occ(t37b_s(2), k, 6, 14, case when k = 3 then 'core' end);   -- Sat wk3 already core
    perform t37b_occ(t37b_s(3), k, 4, 18);
    perform t37b_occ(t37b_s(5), k, 2, 9);
  end loop;
  perform t37b_book(t37b_find(t37b_s(2), 2, 6), 1);   -- Sat wk2: two booked
  perform t37b_book(t37b_find(t37b_s(2), 2, 6), 2);
  perform t37b_book(t37b_find(t37b_s(3), 2, 4), 3);   -- Thu wk2: two booked
  perform t37b_book(t37b_find(t37b_s(3), 2, 4), 4);
end $$;

-- the one-off core class tomorrow with one booking: past its 48-hour flex cut-off
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, booked_count,
       starts_at, ends_at, status, instructor_id, flex, guarantee_tier, minimum_bookings)
values ('137b0000-0000-0000-0000-0000000000f1', '137b0000-0000-0000-0000-0000000000a1', '137b0000-0000-0000-0000-00000000a0cc',
        '137b0000-0000-0000-0000-00000000c7a1', '137b0000-0000-0000-0000-00000000a0dd', 'Late one-off', 8, 0,
        date_trunc('hour', now()) + interval '26 hours', date_trunc('hour', now()) + interval '26 hours 50 minutes',
        'scheduled', '137b0000-0000-0000-0000-0000000002a1', false, 'core', 2);
select t37b_book('137b0000-0000-0000-0000-0000000000f1', 5);

insert into demand_runs (studio_id, week, ms, slot_weeks, recommendations)
values ('137b0000-0000-0000-0000-0000000000a1', t37b_w0(), 1, 0, 0);

select t37b_find(t37b_s(2), 2, 6) as sat2, t37b_find(t37b_s(2), 3, 6) as sat3, t37b_find(t37b_s(2), 4, 6) as sat4,
       t37b_find(t37b_s(2), 2, 5) as fri2, t37b_find(t37b_s(2), 3, 5) as fri3, t37b_find(t37b_s(2), 4, 5) as fri4,
       t37b_find(t37b_s(1), 2, 1) as mon2, t37b_find(t37b_s(1), 3, 1) as mon3, t37b_find(t37b_s(1), 4, 1) as mon4,
       t37b_find(t37b_s(5), 2, 2) as tue2, t37b_find(t37b_s(5), 3, 2) as tue3,
       t37b_find(t37b_s(3), 2, 4) as thu2, t37b_find(t37b_s(3), 3, 4) as thu3
\gset

-- =============================================================================
-- 1. The list the sheet shows
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
create temp table r1 on commit preserve rows as select demand_slot_classes(:'sat2') as j;
reset role;
select expect_num('1a six future classes in the Fri and Sat series', jsonb_array_length((select j from r1)->'classes'), 6);
select expect_num('1b three of them are the slot''s own (Sat 14), the ones the sheet pre-ticks',
  (select count(*) from r1, jsonb_array_elements(j->'classes') c where (c->>'own')::boolean), 3);
select expect_num('1c three are Fridays, for Also in this series',
  (select count(*) from r1, jsonb_array_elements(j->'classes') c where not (c->>'own')::boolean and (c->>'dow')::int = 5), 3);
select expect_text('1d Sat wk3 reads core (greyed for Make core)', (select t37b_cls(j, :'sat3')->>'tier' from r1), 'core');
select expect_num('1e Sat wk2 shows its two bookings', (select (t37b_cls(j, :'sat2')->>'booked')::int from r1), 2);
select expect_text('1f the coach is on each row', (select t37b_cls(j, :'fri2')->>'coach' from r1), 'Ben Coach');
select expect_text('1g the series runs on Fri and Sat, not one weekday',
  (select (j->'series_days')::text || ' ' || (j->>'one_weekday') from r1), '[5, 6] false');
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_true('1h a one-weekday series says so, with the series tick''s start date (the day after its last class)',
  (select (j->>'one_weekday')::boolean and (j->>'series_from')::date = t37b_w0() + 28 + 1
     from (select demand_slot_classes(:'mon2') j) x));
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0f1',false);
select expect_refusal('1i front desk cannot read the list', 'PT403', 'only owners and managers%',
  format($$select demand_slot_classes(%L)$$, :'sat2'));
reset role;

-- =============================================================================
-- 2. A mixed tick set, per class; the series row untouched
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_refusal('2a a greyed class (already core) is refused', 'PT409', '% is already core.',
  format($$select demand_act(%L, 'make_core', 'series', null, false, array[%L]::uuid[])$$, :'sat2', :'sat3'));
select expect_refusal('2b the series tick is refused on a two-weekday series', 'PT422', 'Only a one-weekday series%',
  format($$select demand_act(%L, 'make_core', 'series', null, false, array[%L]::uuid[], true)$$, :'sat2', :'sat2'));
create temp table r2 on commit preserve rows as
  select demand_act(:'sat2', 'make_core', 'series', null, false, array[:'sat2', :'sat4', :'fri3']::uuid[]) as j;
reset role;
select expect_num('2c three ticked classes applied', ((select j from r2)->'result'->>'count')::int, 3);
select expect_text('2d Sat wk2, Sat wk4 and the ticked Friday are core',
  t37b_tier(:'sat2') || ',' || t37b_tier(:'sat4') || ',' || t37b_tier(:'fri3'), 'core,core,core');
select expect_text('2e the unticked Fridays stay flex', t37b_tier(:'fri2') || ',' || t37b_tier(:'fri4'), 'flex,flex');
select expect_text('2f the series row is untouched (flex, no tier_from)',
  (select guarantee_tier::text || '/' || flex::text || '/' || coalesce(tier_from::text, 'none') from class_series where id = t37b_s(2)),
  'flex/true/none');
select expect_num('2g the audit row lists the three classes',
  (select jsonb_array_length(after->'classes') from audit_logs where studio_id = '137b0000-0000-0000-0000-0000000000a1'
     and action = 'demand.action' order by created_at desc limit 1), 3);

-- =============================================================================
-- 3. The repeat rule
-- =============================================================================
select count(*) as audits_before from audit_logs where studio_id = '137b0000-0000-0000-0000-0000000000a1' and action = 'demand.action' \gset
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_refusal('3a the same ticks again: Already done.', 'PT409', 'Already done.',
  format($$select demand_act(%L, 'make_core', 'series', null, false, array[%L, %L]::uuid[])$$, :'sat2', :'sat2', :'fri3'));
create temp table r3 on commit preserve rows as
  select demand_act(:'sat2', 'make_core', 'series', null, false, array[:'sat2', :'fri2']::uuid[]) as j;
reset role;
select expect_num('3b one class not yet applied: only that one changes', ((select j from r3)->'result'->>'count')::int, 1);
select expect_text('3c and it is the Friday', ((select j from r3)->'result'->'classes'->0->>'id'), :'fri2');
select expect_num('3d one new audit row, none for the refused press',
  (select count(*) from audit_logs where studio_id = '137b0000-0000-0000-0000-0000000000a1' and action = 'demand.action'),
  :audits_before + 1);

-- =============================================================================
-- 4. Hide per class
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_true('4a Hide the ticked Friday only',
  ((demand_act(:'sat2', 'hide', 'series', null, false, array[:'fri4']::uuid[]))->'result'->>'count')::int = 1);
reset role;
select expect_text('4b Fri wk4 hidden, Sat wk4 still visible',
  (select string_agg(hidden_from_members::text, ',' order by starts_at) from class_occurrences where id in (:'fri4', :'sat4')),
  'true,false');
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_text('4c the list now shows Fri wk4 hidden (greyed for Hide)',
  (select t37b_cls(demand_slot_classes(:'sat2'), :'fri4')->>'hidden'), 'true');
select expect_refusal('4d hiding it again is refused (already applied)', 'PT409', 'Already done.',
  format($$select demand_act(%L, 'hide', 'series', null, false, array[%L]::uuid[])$$, :'sat2', :'fri4'));
reset role;

-- =============================================================================
-- 5. One weekday: the series tick; the budget week by week
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
create temp table r5 on commit preserve rows as
  select demand_act(:'mon2', 'make_core', 'series', null, false, array[:'mon2', :'mon3']::uuid[], true) as j;
reset role;
select expect_text('5a the two ticked Mondays are core, the unticked one stays flex',
  t37b_tier(:'mon2') || ',' || t37b_tier(:'mon3') || ',' || t37b_tier(:'mon4'), 'core,core,flex');
select expect_text('5b the series row is core from the day after its last class',
  (select guarantee_tier::text || '/' || tier_from::text from class_series where id = t37b_s(1)),
  'core/' || (t37b_w0() + 28 + 1)::text);
select expect_true('5c the audit row records the series tick', ((select j from r5)->'result'->>'set_series')::boolean);

reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_refusal('5d Ann (budget 1) already core on Mon wk2: Tue wk2 refused, the week named', 'PT409',
  'Ann Coach would hold 2 core classes in the week of ' || to_char(t37b_w0() + 14, 'FMDD Mon') || ', budget 1. Raise the budget on their profile first.',
  format($$select demand_act(%L, 'make_core', 'series', null, false, array[%L, %L]::uuid[])$$, :'tue2', :'tue2', :'tue3'));
reset role;
select expect_text('5e the whole press refused: Tue wk3 (within budget) unchanged too',
  t37b_tier(:'tue2') || ',' || t37b_tier(:'tue3'), 'flex,flex');

-- =============================================================================
-- 6. Switch to flex: the booked members told, once per member per class
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_true('6a Switch Thu wk2 to flex (two booked)',
  ((demand_act(:'thu2', 'switch_flex', 'series', null, false, array[:'thu2']::uuid[]))->>'ok')::boolean);
reset role;
select expect_text('6b Thu wk2 flex at the studio minimum, Thu wk3 still core',
  t37b_tier(:'thu2') || '/' || (select minimum_bookings from class_occurrences where id = :'thu2') || ',' || t37b_tier(:'thu3'),
  'flex/2,core');
select expect_num('6c one day_tier_flex notice per booked member',
  (select count(*) from notifications where studio_id = '137b0000-0000-0000-0000-0000000000a1'
     and template_key = 'day_tier_flex' and dedupe_key like 'day_flex:' || :'thu2' || ':%'), 2);
select expect_text('6d the series row is still core', (select guarantee_tier::text from class_series where id = t37b_s(3)), 'core');

-- =============================================================================
-- 7. 21 (h): past the flex cut-off and under the minimum
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_true('7a the list flags it',
  (select (t37b_cls(demand_slot_classes('137b0000-0000-0000-0000-0000000000f1'), '137b0000-0000-0000-0000-0000000000f1')->>'late_flex')::boolean));
create temp table r7 on commit preserve rows as
  select demand_act('137b0000-0000-0000-0000-0000000000f1', 'switch_flex', 'class', null, false,
                    array['137b0000-0000-0000-0000-0000000000f1']::uuid[]) as j;
reset role;
select expect_text('7b unconfirmed: the 21 (h) answer, booked 1 of minimum 2',
  (select (j->>'reason') || ' ' || (j->>'booked') || '/' || (j->>'min') from r7), 'confirm_cancel 1/2');
select expect_text('7c and nothing changed', t37b_tier('137b0000-0000-0000-0000-0000000000f1'), 'core');
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_true('7d confirmed: it goes through',
  ((demand_act('137b0000-0000-0000-0000-0000000000f1', 'switch_flex', 'class', null, true,
               array['137b0000-0000-0000-0000-0000000000f1']::uuid[]))->>'ok')::boolean);
reset role;
select expect_text('7e and the 21 (h) path cancelled it (under the minimum, past the cut-off)',
  (select status::text from class_occurrences where id = '137b0000-0000-0000-0000-0000000000f1'), 'cancelled');

-- =============================================================================
-- 8. The done line: the count and the dates
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
create temp table l8 on commit preserve rows as select demand_layer('137b0000-0000-0000-0000-0000000000a1') as j;
reset role;
select expect_text('8a Sat 14 Made core: 4 classes, first Fri wk2, last Sat wk4',
  (select (d->>'count') || ' ' || (d->>'first') || ' ' || (d->>'last') from l8, jsonb_array_elements(j->'done_this_week') d
    where d->>'action' = 'make_core' and (d->'slot'->>'dow')::int = 6),
  '4 ' || (t37b_w0() + 14 + 4)::text || ' ' || (t37b_w0() + 28 + 5)::text);
select expect_num('8b the outcome for it carries the same count',
  (select (o->>'count')::int from l8, jsonb_array_elements(j->'outcomes') o
    where o->>'action' = 'make_core' and (o->'slot'->>'dow')::int = 6), 4);

-- =============================================================================
-- 9. The 137 (a) path still works, and a whole-slot press blocks the class list
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137b0000-0000-0000-0000-00000000a0a1',false);
select expect_true('9a the old call shape (no ids) still hides the slot', ((demand_act(:'thu3', 'hide', 'class'))->>'ok')::boolean);
select expect_refusal('9b then a ticked Hide on that slot this week is Already done.', 'PT409', 'Already done.',
  format($$select demand_act(%L, 'hide', 'series', null, false, array[%L]::uuid[])$$, :'thu3', :'thu3'));
reset role;

-- =============================================================================
-- The surface
-- =============================================================================
select expect_num('h1 one demand_act signature', (select count(*) from pg_proc where proname = 'demand_act'), 1);
select expect_true('h2 the flex helper is closed to client roles',
  not has_function_privilege('anon', 'demand_flex_class_run(uuid,int)', 'execute')
  and not has_function_privilege('authenticated', 'demand_flex_class_run(uuid,int)', 'execute'));
select expect_true('h3 the reader and demand_act: authenticated, never anon',
  has_function_privilege('authenticated', 'demand_slot_classes(uuid)', 'execute')
  and not has_function_privilege('anon', 'demand_slot_classes(uuid)', 'execute')
  and has_function_privilege('authenticated', 'demand_act(uuid,text,text,date,boolean,uuid[],boolean)', 'execute')
  and not has_function_privilege('anon', 'demand_act(uuid,text,text,date,boolean,uuid[],boolean)', 'execute'));
select expect_num('h4 anon surface is sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb' and p.proname not like 't37b\_%'), 16);
