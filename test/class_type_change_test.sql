-- =============================================================================
-- Decision 42 (c) (Step 50): change class type for this class only.
-- UUID space 42c0, checked free. After `supabase db reset`.
--
--  A weekly Flow series from tomorrow. Class A has two bookings: Mia on a pack
--  that only covers Flow, Nia on a pack with no restriction. Class B has none.
--  A started class and a cancelled class are one-offs.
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

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id) values
  ('42c00000-0000-0000-0000-00000000a0a1'), ('42c00000-0000-0000-0000-00000000a0a2'),
  ('42c00000-0000-0000-0000-00000000a0a3'), ('42c00000-0000-0000-0000-00000000a0a4'),
  ('42c00000-0000-0000-0000-00000000a0a5');
insert into profiles (id, email, full_name) values
  ('42c00000-0000-0000-0000-00000000a0a1','own@42c.example','Olive Owner'),
  ('42c00000-0000-0000-0000-00000000a0a2','fd@42c.example','Fran Desk'),
  ('42c00000-0000-0000-0000-00000000a0a3','out@42c.example','Otto Outsider'),
  ('42c00000-0000-0000-0000-00000000a0a4','mgr@42c.example','Max Manager'),
  ('42c00000-0000-0000-0000-00000000a0a5','coach@42c.example','Cora Coach');
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('42c00000-0000-0000-0000-0000000000a1','Type Studio','42c-type','Asia/Manila','PHP','PH','active'),
  ('42c00000-0000-0000-0000-0000000000a2','Other Studio','42c-other','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, occurrence_horizon_days) values
  ('42c00000-0000-0000-0000-0000000000a1', 30), ('42c00000-0000-0000-0000-0000000000a2', 30);
insert into locations (id, studio_id, name, is_primary) values
  ('42c00000-0000-0000-0000-00000000a0cc','42c00000-0000-0000-0000-0000000000a1','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('42c00000-0000-0000-0000-00000000a0dd','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000a0cc','Room',8);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('42c00000-0000-0000-0000-00000000aa01','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000a0a1','own@42c.example','owner','active'),
  ('42c00000-0000-0000-0000-00000000aa02','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000a0a2','fd@42c.example','front_desk','active'),
  ('42c00000-0000-0000-0000-00000000aa03','42c00000-0000-0000-0000-0000000000a2','42c00000-0000-0000-0000-00000000a0a3','out@42c.example','owner','active'),
  ('42c00000-0000-0000-0000-00000000aa04','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000a0a4','mgr@42c.example','manager','active'),
  ('42c00000-0000-0000-0000-00000000aa05','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000a0a5','coach@42c.example','instructor','active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('42c00000-0000-0000-0000-0000000001a1','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000aa05','Cora Coach','active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, status, session_kind) values
  ('42c00000-0000-0000-0000-00000000cc01','42c00000-0000-0000-0000-0000000000a1','Flow',50,8,'active','group'),
  ('42c00000-0000-0000-0000-00000000cc02','42c00000-0000-0000-0000-0000000000a1','Burn',50,8,'active','group'),
  ('42c00000-0000-0000-0000-00000000cc03','42c00000-0000-0000-0000-0000000000a1','Private 1:1',50,1,'active','private'),
  ('42c00000-0000-0000-0000-00000000cc04','42c00000-0000-0000-0000-0000000000a1','Old Type',50,8,'archived','group'),
  ('42c00000-0000-0000-0000-00000000cc05','42c00000-0000-0000-0000-0000000000a2','Elsewhere',50,8,'active','group');
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('42c00000-0000-0000-0000-0000000000d1','42c00000-0000-0000-0000-0000000000a1','Mia','Flowonly','mia@42c.example','active'),
  ('42c00000-0000-0000-0000-0000000000d2','42c00000-0000-0000-0000-0000000000a1','Nia','Open','nia@42c.example','active'),
  ('42c00000-0000-0000-0000-0000000000d3','42c00000-0000-0000-0000-0000000000a1','Ola','Unbooked','ola@42c.example','active');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, restrictions) values
  ('42c00000-0000-0000-0000-0000000000e1','42c00000-0000-0000-0000-0000000000a1','Flow 5','class_pack',500000,'PHP',5,60,'public','active',
   jsonb_build_object('class_type_ids', jsonb_build_array('42c00000-0000-0000-0000-00000000cc01'))),
  ('42c00000-0000-0000-0000-0000000000e2','42c00000-0000-0000-0000-0000000000a1','Any 5','class_pack',500000,'PHP',5,60,'public','active', '{}'::jsonb);
insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on) values
  ('42c00000-0000-0000-0000-0000000000f1','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-0000000000d1','42c00000-0000-0000-0000-0000000000e1','active',500000,'PHP',current_date,4,current_date+60),
  ('42c00000-0000-0000-0000-0000000000f2','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-0000000000d2','42c00000-0000-0000-0000-0000000000e2','active',500000,'PHP',current_date,4,current_date+60);

-- The series, created as the owner so it materialises its classes (Decision 37).
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a1',false);
insert into class_series
  (id, studio_id, location_id, class_type_id, name, room_id, capacity, duration_minutes, rrule, starts_on, time_of_day)
values ('42c00000-0000-0000-0000-00000000b001','42c00000-0000-0000-0000-0000000000a1',
        '42c00000-0000-0000-0000-00000000a0cc','42c00000-0000-0000-0000-00000000cc01','Flow',
        '42c00000-0000-0000-0000-00000000a0dd', 8, 50,
        'FREQ=WEEKLY;BYDAY=' || (array['SU','MO','TU','WE','TH','FR','SA'])[extract(dow from studio_today('42c00000-0000-0000-0000-0000000000a1') + 2)::int + 1],
        studio_today('42c00000-0000-0000-0000-0000000000a1') + 1, '09:00');
reset role;

select (select id from class_occurrences where series_id = '42c00000-0000-0000-0000-00000000b001' order by starts_at limit 1) as occ_a,
       (select id from class_occurrences where series_id = '42c00000-0000-0000-0000-00000000b001' order by starts_at offset 1 limit 1) as occ_b
\gset
select expect_true('0a the series made at least three classes',
  (select count(*) >= 3 from class_occurrences where series_id = '42c00000-0000-0000-0000-00000000b001'));

insert into bookings (studio_id, occurrence_id, member_id, membership_id, status, payment_source, booked_at) values
  ('42c00000-0000-0000-0000-0000000000a1', :'occ_a', '42c00000-0000-0000-0000-0000000000d1', '42c00000-0000-0000-0000-0000000000f1', 'booked', 'membership', now()),
  ('42c00000-0000-0000-0000-0000000000a1', :'occ_a', '42c00000-0000-0000-0000-0000000000d2', '42c00000-0000-0000-0000-0000000000f2', 'booked', 'membership', now());
update class_occurrences set booked_count = 2 where id = :'occ_a';

-- A started class and a cancelled class, one-offs.
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, starts_at, ends_at, status) values
  ('42c00000-0000-0000-0000-0000000000b8','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000a0cc',
   '42c00000-0000-0000-0000-00000000cc01','42c00000-0000-0000-0000-00000000a0dd','Flow',8, now() - interval '10 minutes', now() + interval '40 minutes','scheduled'),
  ('42c00000-0000-0000-0000-0000000000b9','42c00000-0000-0000-0000-0000000000a1','42c00000-0000-0000-0000-00000000a0cc',
   '42c00000-0000-0000-0000-00000000cc01','42c00000-0000-0000-0000-00000000a0dd','Flow',8, now() + interval '3 days', now() + interval '3 days 50 minutes','cancelled');
delete from public_schedule_dirty where slug = '42c-type';

-- =============================================================================
-- 1. Who may
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a2',false);
select expect_refusal('1a front desk is refused', 'PT403', 'Only an owner or manager%',
  format($q$select change_occurrence_type(%L, '42c00000-0000-0000-0000-00000000cc02', true)$q$, :'occ_b'));
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a5',false);
select expect_refusal('1b an instructor is refused', 'PT403', 'Only an owner or manager%',
  format($q$select change_occurrence_type(%L, '42c00000-0000-0000-0000-00000000cc02', true)$q$, :'occ_b'));
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a3',false);
select expect_refusal('1c the owner of another studio is refused', 'PT403', 'Only an owner or manager%',
  format($q$select change_occurrence_type(%L, '42c00000-0000-0000-0000-00000000cc02', true)$q$, :'occ_b'));
select set_config('request.jwt.claim.sub', null, false);
select expect_refusal('1d a signed-in user with no staff row is refused', 'PT403', 'Only an owner or manager%',
  format($q$select change_occurrence_type(%L, '42c00000-0000-0000-0000-00000000cc02', true)$q$, :'occ_b'));
reset role;
select expect_true('1e anon cannot call it, authenticated can (manager-up inside)',
  not has_function_privilege('anon', 'change_occurrence_type(uuid,uuid,boolean)', 'execute')
  and has_function_privilege('authenticated', 'change_occurrence_type(uuid,uuid,boolean)', 'execute'));
select expect_text('1f nothing changed for the refused callers',
  (select ct.name from class_occurrences o join class_types ct on ct.id = o.class_type_id where o.id = :'occ_b'), 'Flow');

-- =============================================================================
-- 2. Which types, which classes
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a1',false);
select expect_refusal('2a an archived type is refused', 'PT404', 'no such class type',
  format($q$select change_occurrence_type(%L, '42c00000-0000-0000-0000-00000000cc04', true)$q$, :'occ_b'));
select expect_refusal('2b another studio''s type is refused', 'PT404', 'no such class type',
  format($q$select change_occurrence_type(%L, '42c00000-0000-0000-0000-00000000cc05', true)$q$, :'occ_b'));
select expect_refusal('2c a group class cannot become a private type', 'PT409', 'Choose a class type of the same kind%',
  format($q$select change_occurrence_type(%L, '42c00000-0000-0000-0000-00000000cc03', true)$q$, :'occ_b'));
select expect_refusal('2d a class that has started is refused', 'PT409', 'This class has started%',
  $q$select change_occurrence_type('42c00000-0000-0000-0000-0000000000b8', '42c00000-0000-0000-0000-00000000cc02', true)$q$);
select expect_refusal('2e a cancelled class is refused', 'PT409', 'Only a scheduled class%',
  $q$select change_occurrence_type('42c00000-0000-0000-0000-0000000000b9', '42c00000-0000-0000-0000-00000000cc02', true)$q$);
select expect_text('2f choosing the current type does nothing',
  change_occurrence_type(:'occ_b', '42c00000-0000-0000-0000-00000000cc01', true) ->> 'changed', 'false');
reset role;
select expect_num('2g ...and writes no audit row',
  (select count(*) from audit_logs where entity_id = :'occ_b' and action = 'occurrence.type_changed'), 0);

-- =============================================================================
-- 3. A class with bookings asks first, naming who their plan would not cover
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a4',false);   -- a manager
create temp table r3 on commit preserve rows as
  select change_occurrence_type(:'occ_a', '42c00000-0000-0000-0000-00000000cc02', false) as j;
reset role;
select expect_text('3a without confirming it asks', (select j ->> 'needs_confirm' from r3), 'true');
select expect_num('3b with the booked count', (select (j ->> 'booked')::int from r3), 2);
select expect_text('3c and names Mia, whose pack covers only Flow (Nia''s covers any class)',
  (select (j -> 'uncovered')::text from r3), '["Mia Flowonly"]');
select expect_text('3d the new name is in the answer', (select j ->> 'class_name' from r3), 'Burn');
select expect_text('3e and nothing changed yet',
  (select o.name || ' ' || o.is_exception::text from class_occurrences o where o.id = :'occ_a'), 'Flow false');
select expect_num('3f no notice queued yet',
  (select count(*) from notifications where template_key = 'class_type_changed'), 0);

-- =============================================================================
-- 4. Confirmed: the type, the name, is_exception; bookings kept; members told
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a4',false);
create temp table r4 on commit preserve rows as
  select change_occurrence_type(:'occ_a', '42c00000-0000-0000-0000-00000000cc02', true) as j;
reset role;
select expect_text('4a changed', (select j ->> 'changed' from r4), 'true');
select expect_text('4b the class is now Burn, by type and by its own name',
  (select ct.name || ' / ' || o.name from class_occurrences o join class_types ct on ct.id = o.class_type_id where o.id = :'occ_a'),
  'Burn / Burn');
select expect_true('4c and marked is_exception', (select is_exception from class_occurrences where id = :'occ_a'));
select expect_num('4d both bookings are kept, Mia''s included',
  (select count(*) from bookings where occurrence_id = :'occ_a' and status = 'booked'), 2);
select expect_text('4e time, room, capacity and series untouched',
  (select (o.starts_at = s.starts_at)::text || (o.room_id = '42c00000-0000-0000-0000-00000000a0dd')::text
          || o.capacity::text || (o.series_id = '42c00000-0000-0000-0000-00000000b001')::text
     from class_occurrences o, (select starts_at from class_occurrences where id = :'occ_a') s where o.id = :'occ_a'),
  'truetrue8true');
select expect_num('4f each booked member gets one notice',
  (select count(*) from notifications where template_key = 'class_type_changed' and channel = 'email'
     and member_id in ('42c00000-0000-0000-0000-0000000000d1','42c00000-0000-0000-0000-0000000000d2')), 2);
select expect_num('4g and nobody else', (select count(*) from notifications where template_key = 'class_type_changed' and channel = 'email'), 2);
select expect_text('4h the notice says the new name, and its push sentence',
  (select payload ->> 'class_name' from notifications where template_key = 'class_type_changed'
     and member_id = '42c00000-0000-0000-0000-0000000000d1' and channel = 'email'), 'Burn');
select expect_true('4i the push sentence reads "Your {time} class on {date} is now Burn."',
  (select payload ->> 'push_body' like 'Your % class on % is now Burn.' from notifications
    where template_key = 'class_type_changed' and member_id = '42c00000-0000-0000-0000-0000000000d1' and channel = 'email'));
select expect_true('4j class_type_changed is a push template', 'class_type_changed' = any(push_templates()));
select expect_num('4k one audit row', (select count(*) from audit_logs where entity_id = :'occ_a' and action = 'occurrence.type_changed'), 1);
select expect_text('4l the audit row has before and after, the count and the named member',
  (select (before ->> 'class_type') || '>' || (after ->> 'class_type') || ' ' || (after ->> 'bookings') || ' ' || (after -> 'uncovered')::text
     from audit_logs where entity_id = :'occ_a' and action = 'occurrence.type_changed'),
  'Flow>Burn 2 ["Mia Flowonly"]');
select expect_true('4m the actor is the manager',
  (select actor_user_id = '42c00000-0000-0000-0000-00000000a0a4' from audit_logs where entity_id = :'occ_a' and action = 'occurrence.type_changed'));
select expect_num('4n the public timetable is marked for refresh (no manual clear)',
  (select count(*) from public_schedule_dirty where slug = '42c-type'), 1);

-- =============================================================================
-- 5. A class with no bookings changes at once, and tells nobody
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a1',false);
select expect_text('5a no bookings, no confirmation needed',
  change_occurrence_type(:'occ_b', '42c00000-0000-0000-0000-00000000cc02', false) ->> 'changed', 'true');
reset role;
select expect_text('5b B is Burn', (select name from class_occurrences where id = :'occ_b'), 'Burn');
select expect_num('5c no new notice', (select count(*) from notifications where template_key = 'class_type_changed' and channel = 'email'), 2);
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a1',false);
select expect_text('5d and back to Flow',
  change_occurrence_type(:'occ_b', '42c00000-0000-0000-0000-00000000cc01', false) ->> 'class_name', 'Flow');
reset role;

-- =============================================================================
-- 6. A later series edit leaves the changed class alone
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','42c00000-0000-0000-0000-00000000a0a1',false);
select set_config('t.ser', (select update_series(s.id, 'Flow Renamed', s.class_type_id, s.room_id, null, s.capacity,
         s.duration_minutes, s.rrule, s.starts_on, s.ends_on, s.time_of_day, s.description, null, true)::text
   from class_series s where s.id = '42c00000-0000-0000-0000-00000000b001'), false);
reset role;
select expect_text('6a the changed class keeps its type and name',
  (select ct.name || ' / ' || o.name from class_occurrences o join class_types ct on ct.id = o.class_type_id where o.id = :'occ_a'),
  'Burn / Burn');
select expect_num('6b the series'' untouched future classes took the new name',
  (select count(*) from class_occurrences where series_id = '42c00000-0000-0000-0000-00000000b001'
     and id not in (:'occ_a', :'occ_b') and starts_at > now() and status = 'scheduled' and name <> 'Flow Renamed'), 0);
select expect_text('6c B, changed by the action (to Burn and back), is an exception too and keeps its own name',
  (select name || ' ' || is_exception::text from class_occurrences where id = :'occ_b'), 'Flow true');

-- =============================================================================
-- 7. The template, and the anon surface
-- =============================================================================
select expect_true('7a the default template exists with no em dash',
  (select text_body not like '%—%' and subject = 'Your {time} class on {date} is now {class_name}'
     from notification_templates where key = 'class_type_changed'));
select expect_num('7b anon surface is still sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb'), 16);
