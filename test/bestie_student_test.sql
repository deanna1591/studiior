-- =============================================================================
-- Decision 151, build 2 — the student ID check. UUID space: c151.
--
-- Covers: closed while Bestie Pass is off; a member starts only their own
-- check (a caller the studio has never seen, another studio's member); three
-- tries a day; who may start the AI call; a signed pass, the earlier of the
-- two dates; a forged pass is not believed; anything but a clean answer is
-- unsure; an expired ID; the bucket rules for a member, a coach, the front
-- desk and another studio; approve and reject; a photo is forgotten only once
-- it is really gone; the nightly sweep marks and deletes nothing; verified
-- members on the class list; a deleted account; anon stays SIXTEEN.
-- =============================================================================
\set A   '''c1510000-0000-0000-0000-000000000001'''
\set B   '''c1510000-0000-0000-0000-000000000002'''
\set CT  '''c1510000-0000-0000-0000-0000000000c1'''
\set LOC '''c1510000-0000-0000-0000-00000000000c'''
\set RM  '''c1510000-0000-0000-0000-000000000b01'''
\set M1  '''c1510000-0000-0000-0000-00000000a001'''
\set M2  '''c1510000-0000-0000-0000-00000000a002'''
\set M3  '''c1510000-0000-0000-0000-00000000a003'''
\set M4  '''c1510000-0000-0000-0000-00000000a004'''
\set M5  '''c1510000-0000-0000-0000-00000000a005'''
\set OTH '''c1510000-0000-0000-0000-00000000a009'''
\set O1  '''c1510000-0000-0000-0000-00000000e001'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_try(sql text) returns text language plpgsql as $$
begin execute sql; return 'ok';
exception when others then return sqlstate; end $$;
grant execute on function expect_try(text) to authenticated;

-- The server's signature, made here with the same key the studio holds.
create or replace function t_sig(p_id uuid, p_result text, p_school text, p_expires date, p_ts bigint)
returns text language sql security definer as $$
  select push_sign(repeat('cd', 32), p_ts,
    p_id::text || '|' || coalesce(p_result,'') || '|' || coalesce(p_school,'') || '|' || coalesce(p_expires::text,''));
$$;
grant execute on function t_sig(uuid, text, text, date, bigint) to authenticated;
create or replace function t_now() returns bigint language sql as $$ select extract(epoch from now())::bigint $$;
grant execute on function t_now() to authenticated;
-- Act as a signed-in person: run one statement, give back its text result.
create or replace function t_as(p_user text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', p_user, true);
  set local role authenticated;
  begin
    execute p_sql into r;
  exception when others then
    r := 'ERR ' || sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  return r;
end $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  ('c1510000-0000-0000-0000-0000000000a1'),  -- owner of A
  ('c1510000-0000-0000-0000-0000000000a2'),  -- front desk of A
  ('c1510000-0000-0000-0000-0000000000a3'),  -- coach of A
  ('c1510000-0000-0000-0000-0000000000b1'),  -- owner of B
  ('c1510000-0000-0000-0000-00000000a001'),
  ('c1510000-0000-0000-0000-00000000a002'),
  ('c1510000-0000-0000-0000-00000000a003'),
  ('c1510000-0000-0000-0000-00000000a004'),
  ('c1510000-0000-0000-0000-00000000a005'),
  ('c1510000-0000-0000-0000-00000000a009'),  -- member of studio B only
  ('c1510000-0000-0000-0000-00000000a0ff');  -- signed in, a member of nothing
insert into profiles (id, email) values
  ('c1510000-0000-0000-0000-0000000000a1','c151-owner@example.com'),
  ('c1510000-0000-0000-0000-0000000000a2','c151-desk@example.com'),
  ('c1510000-0000-0000-0000-0000000000a3','c151-coach@example.com'),
  ('c1510000-0000-0000-0000-0000000000b1','c151-ownerb@example.com'),
  ('c1510000-0000-0000-0000-00000000a001','c151-m1@example.com'),
  ('c1510000-0000-0000-0000-00000000a002','c151-m2@example.com'),
  ('c1510000-0000-0000-0000-00000000a003','c151-m3@example.com'),
  ('c1510000-0000-0000-0000-00000000a004','c151-m4@example.com'),
  ('c1510000-0000-0000-0000-00000000a005','c151-m5@example.com'),
  ('c1510000-0000-0000-0000-00000000a009','c151-oth@example.com'),
  ('c1510000-0000-0000-0000-00000000a0ff','c151-nobody@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Student Studio','c151-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','c151-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, checkin_window_enforced, booking_window_days) values
  (:A, true, false, 60), (:B, true, false, 60);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c1510000-0000-0000-0000-0000000aa0a1',:A,'c1510000-0000-0000-0000-0000000000a1','c151-owner@example.com','owner','active'),
  ('c1510000-0000-0000-0000-0000000aa0a2',:A,'c1510000-0000-0000-0000-0000000000a2','c151-desk@example.com','front_desk','active'),
  ('c1510000-0000-0000-0000-0000000aa0a3',:A,'c1510000-0000-0000-0000-0000000000a3','c151-coach@example.com','instructor','active'),
  ('c1510000-0000-0000-0000-0000000aa0b1',:B,'c1510000-0000-0000-0000-0000000000b1','c151-ownerb@example.com','owner','active');

insert into members (id, studio_id, first_name, last_name, email, status, user_id, waiver_signed_at) values
  (:M1,:A,'Ana','Uno','c151-m1@example.com','active','c1510000-0000-0000-0000-00000000a001', now()),
  (:M2,:A,'Bea','Dos','c151-m2@example.com','active','c1510000-0000-0000-0000-00000000a002', now()),
  (:M3,:A,'Cai','Tres','c151-m3@example.com','active','c1510000-0000-0000-0000-00000000a003', now()),
  (:M4,:A,'Dee','Kuatro','c151-m4@example.com','active','c1510000-0000-0000-0000-00000000a004', now()),
  (:M5,:A,'Eve','Singko','c151-m5@example.com','active','c1510000-0000-0000-0000-00000000a005', now()),
  (:OTH,:B,'Olli','Other','c151-oth@example.com','active','c1510000-0000-0000-0000-00000000a009', now());

insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values (:RM,:A,:LOC,'Studio A',20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT,:A,'Reformer',50,6);
insert into class_occurrences
  (id, studio_id, class_type_id, location_id, room_id, name, starts_at, ends_at, capacity, booked_count, status)
values (:O1,:A,:CT,:LOC,:RM,'Reformer', now()+interval '5 days', now()+interval '5 days'+interval '50 min', 6, 0, 'scheduled');
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:A,:O1,:M1,'booked','group'), (:A,:O1,:M2,'booked','group');

select t_as('c1510000-0000-0000-0000-0000000000a1',
  'select set_push_dispatch_key(''c1510000-0000-0000-0000-000000000001'', repeat(''cd'', 32))::text');
select expect_true('the key reads back', push_dispatch_key(:A) = repeat('cd', 32));

\set U1 '''c1510000-0000-0000-0000-00000000a001'''
\set U2 '''c1510000-0000-0000-0000-00000000a002'''
\set U3 '''c1510000-0000-0000-0000-00000000a003'''
\set U4 '''c1510000-0000-0000-0000-00000000a004'''
\set U5 '''c1510000-0000-0000-0000-00000000a005'''
\set UOTH '''c1510000-0000-0000-0000-00000000a009'''
\set UNOBODY '''c1510000-0000-0000-0000-00000000a0ff'''
\set UOWNER '''c1510000-0000-0000-0000-0000000000a1'''
\set UDESK '''c1510000-0000-0000-0000-0000000000a2'''
\set UCOACH '''c1510000-0000-0000-0000-0000000000a3'''
\set UOWNERB '''c1510000-0000-0000-0000-0000000000b1'''
\set BEGIN_A 'select student_check_begin(''c1510000-0000-0000-0000-000000000001'', ''Ateneo de Manila'')::text'

-- ============================================================================
-- 1. Closed while Bestie Pass is off
-- ============================================================================
select expect_text('begin is refused while Bestie Pass is off', t_as(:U1, :'BEGIN_A'), 'ERR PT409');
select expect_text('the member status reads off',
  (t_as(:U1, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'on'), 'false');
update studio_settings set bestie_enabled = true, bestie_verify_until = date '2027-07-31' where studio_id = :A;
select expect_text('nothing sent yet, so the next step waits',
  (t_as(:U1, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'uploaded'), 'false');

-- ============================================================================
-- 2. Only your own check
-- ============================================================================
select expect_text('a caller the studio has never seen is refused', t_as(:UNOBODY, :'BEGIN_A'), 'ERR PT403');
select expect_text('another studio''s member is refused', t_as(:UOTH, :'BEGIN_A'), 'ERR PT403');
select expect_text('the owner, who is not a member, is refused', t_as(:UOWNER, :'BEGIN_A'), 'ERR PT403');
select expect_text('a school is required',
  t_as(:U1, 'select student_check_begin(''c1510000-0000-0000-0000-000000000001'', '' '')::text'), 'ERR PT409');

select set_config('t.c1', t_as(:U1, :'BEGIN_A'), false);
select expect_true('a member begins their own check', (current_setting('t.c1')::jsonb ->> 'id') is not null);
select expect_text('the photo path is the studio, the member, the check',
  current_setting('t.c1')::jsonb ->> 'path',
  'c1510000-0000-0000-0000-000000000001/c1510000-0000-0000-0000-00000000a001/' || (current_setting('t.c1')::jsonb ->> 'id') || '.jpg');
select expect_text('the name the AI compares is the account name', current_setting('t.c1')::jsonb ->> 'name', 'Ana Uno');

-- ============================================================================
-- 3. Who may start the AI call
-- ============================================================================
select expect_text('the member with a check may start the AI call',
  t_as(:U1, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''student_id'', 6000) ->> ''ok'')'), 'true');
select expect_text('a member with no check may not',
  t_as(:U2, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''student_id'', 6000) ->> ''ok'')'), 'ERR PT403');
select expect_text('a caller the studio has never seen may not',
  t_as(:UNOBODY, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''student_id'', 6000) ->> ''ok'')'), 'ERR PT403');
select expect_text('the owner has no check, so may not start a student check',
  t_as(:UOWNER, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''student_id'', 6000) ->> ''ok'')'), 'ERR PT403');
select expect_text('a member still cannot start any other AI feature',
  t_as(:U1, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''post_edit'', 6000) ->> ''ok'')'), 'ERR PT403');
select expect_text('nor the brand kit',
  t_as(:U1, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''brand_kit'', 6000) ->> ''ok'')'), 'ERR PT403');
select expect_text('the owner still starts the brand kit as before',
  t_as(:UOWNER, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''brand_kit'', 6000) ->> ''ok'')'), 'true');
-- One check allows one call, plus the one of slack the rule tolerates.
select t_as(:U1, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''student_id'', 6000) ->> ''ok'')');
select expect_text('a member cannot spend the cap by calling again and again',
  t_as(:U1, 'select (ai_call_begin(''c1510000-0000-0000-0000-000000000001'', ''student_id'', 6000) ->> ''ok'')'), 'ERR PT403');
select expect_num('the calls are in the usage log', (select count(*) from ai_usage_log where studio_id = :A and feature = 'student_id'), 2);
select expect_text('the check uses the model the image features use',
  (select model from ai_features where feature = 'student_id'), (select model from ai_features where feature = 'post_edit'));

-- ============================================================================
-- 4. A signed pass, and the earlier of the two dates
-- ============================================================================
select expect_text('another member cannot finish this check',
  t_as(:U2, format('select student_check_finish(%L, ''pass'', ''X'', null, null, t_now(), t_sig(%L, ''pass'', ''X'', null, t_now()))::text',
       current_setting('t.c1')::jsonb ->> 'id', current_setting('t.c1')::jsonb ->> 'id')), 'ERR PT403');
select set_config('t.f1', t_as(:U1, format(
  'select student_check_finish(%L, ''pass'', ''Ateneo de Manila University'', date ''2027-03-31'', null, t_now(), t_sig(%L, ''pass'', ''Ateneo de Manila University'', date ''2027-03-31'', t_now()))::text',
  current_setting('t.c1')::jsonb ->> 'id', current_setting('t.c1')::jsonb ->> 'id')), false);
select expect_text('a signed pass is a pass', current_setting('t.f1')::jsonb ->> 'result', 'pass');
select expect_text('verified until the ID''s own expiry when that is earlier', current_setting('t.f1')::jsonb ->> 'verified_until', '2027-03-31');
select expect_true('the member is verified', student_verified_run(:M1));
select expect_text('the school kept is the one on the ID', (select school from member_students where member_id = :M1), 'Ateneo de Manila University');
select expect_text('a check cannot be answered twice',
  t_as(:U1, format('select student_check_finish(%L, ''fail'', null, null, null, t_now(), t_sig(%L, ''fail'', null, null, t_now()))::text',
       current_setting('t.c1')::jsonb ->> 'id', current_setting('t.c1')::jsonb ->> 'id')), 'ERR PT409');
select expect_text('a verified student is not asked again', t_as(:U1, :'BEGIN_A'), 'ERR PT409');
select expect_text('their status says verified, and cannot upload',
  (t_as(:U1, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'verified')
  || '/' || (t_as(:U1, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'can_upload'), 'true/false');

-- The studio date wins when the ID runs longer.
select set_config('t.c2', t_as(:U2, :'BEGIN_A'), false);
select set_config('t.f2', t_as(:U2, format(
  'select student_check_finish(%L, ''pass'', ''UP Diliman'', date ''2029-05-31'', null, t_now(), t_sig(%L, ''pass'', ''UP Diliman'', date ''2029-05-31'', t_now()))::text',
  current_setting('t.c2')::jsonb ->> 'id', current_setting('t.c2')::jsonb ->> 'id')), false);
select expect_text('verified until the studio date when the ID runs longer', current_setting('t.f2')::jsonb ->> 'verified_until', '2027-07-31');
select expect_text('with no expiry on the ID, the studio date', student_verify_until_run(:A, null)::text, '2027-07-31');

-- ============================================================================
-- 5. A forged answer is not believed
-- ============================================================================
select set_config('t.c3', t_as(:U3, :'BEGIN_A'), false);
select set_config('t.f3', t_as(:U3, format(
  'select student_check_finish(%L, ''pass'', ''Made Up'', null, null, t_now(), repeat(''ab'', 32))::text',
  current_setting('t.c3')::jsonb ->> 'id')), false);
select expect_text('a pass with a wrong signature and no photo goes to the desk', current_setting('t.f3')::jsonb ->> 'result', 'desk');
select expect_true('and the member is not verified', not student_verified_run(:M3));
select expect_num('and nothing is kept about them', (select count(*) from member_students where member_id = :M3), 0);

-- An old signature is not believed either.
select set_config('t.c3b', t_as(:U3, :'BEGIN_A'), false);
select set_config('t.f3b', t_as(:U3, format(
  'select student_check_finish(%L, ''pass'', ''Made Up'', null, null, t_now() - 600, t_sig(%L, ''pass'', ''Made Up'', null, t_now() - 600))::text',
  current_setting('t.c3b')::jsonb ->> 'id', current_setting('t.c3b')::jsonb ->> 'id')), false);
select expect_text('a ten minute old signature is not believed', current_setting('t.f3b')::jsonb ->> 'result', 'desk');

-- A signature for one answer does not carry another.
select set_config('t.c3c', t_as(:U3, :'BEGIN_A'), false);
select set_config('t.f3c', t_as(:U3, format(
  'select student_check_finish(%L, ''pass'', ''Made Up'', null, null, t_now(), t_sig(%L, ''fail'', ''Made Up'', null, t_now()))::text',
  current_setting('t.c3c')::jsonb ->> 'id', current_setting('t.c3c')::jsonb ->> 'id')), false);
select expect_text('a signature made for a refusal does not carry a pass', current_setting('t.f3c')::jsonb ->> 'result', 'desk');

-- ============================================================================
-- 6. Three tries a day
-- ============================================================================
select expect_text('the fourth try of the day is refused', t_as(:U3, :'BEGIN_A'), 'ERR PT409');
select expect_text('a refused photo still counts as sent',
  (t_as(:U3, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'uploaded'), 'true');
select expect_text('the status shows no tries left',
  (t_as(:U3, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'tries_left'), '0');
update student_checks set created_at = created_at - interval '2 days' where member_id = :M3;
select expect_text('the next day the tries are back',
  (t_as(:U3, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'tries_left'), '3');

-- ============================================================================
-- 7. Anything but a clean answer is unsure; an expired ID is not a pass
-- ============================================================================
select set_config('t.c4', t_as(:U4, :'BEGIN_A'), false);
select set_config('t.f4', t_as(:U4, format(
  'select student_check_finish(%L, ''approved by admin'', ''X'', null, null, t_now(), t_sig(%L, ''approved by admin'', ''X'', null, t_now()))::text',
  current_setting('t.c4')::jsonb ->> 'id', current_setting('t.c4')::jsonb ->> 'id')), false);
select expect_text('a signed answer outside the three clean words is never a pass', current_setting('t.f4')::jsonb ->> 'result', 'desk');
select expect_true('and that member is not verified', not student_verified_run(:M4));

select set_config('t.c4b', t_as(:U4, :'BEGIN_A'), false);
select set_config('t.f4b', t_as(:U4, format(
  'select student_check_finish(%L, ''pass'', ''Old School'', date ''2020-01-31'', null, t_now(), t_sig(%L, ''pass'', ''Old School'', date ''2020-01-31'', t_now()))::text',
  current_setting('t.c4b')::jsonb ->> 'id', current_setting('t.c4b')::jsonb ->> 'id')), false);
select expect_text('a pass on an ID that has expired is refused', current_setting('t.f4b')::jsonb ->> 'result', 'fail');
select expect_text('a refusal says how many tries are left', current_setting('t.f4b')::jsonb ->> 'tries_left', '1');

-- ============================================================================
-- 8. The bucket
-- ============================================================================
select set_config('t.c5', t_as(:U5, :'BEGIN_A'), false);
select set_config('t.p5', current_setting('t.c5')::jsonb ->> 'path', false);
select expect_text('a member cannot add a file at somebody else''s path',
  t_as(:U5, format('insert into storage.objects (bucket_id, name) values (''student-ids'', %L) returning ''ok''',
       replace(current_setting('t.p5'), 'a005', 'a004'))), 'ERR 42501');
select expect_text('nor at a path that is not their check',
  t_as(:U5, 'insert into storage.objects (bucket_id, name) values (''student-ids'', ''c1510000-0000-0000-0000-000000000001/c1510000-0000-0000-0000-00000000a005/other.jpg'') returning ''ok'''), 'ERR 42501');
select expect_text('another member cannot add a file to this check',
  t_as(:U4, format('insert into storage.objects (bucket_id, name) values (''student-ids'', %L) returning ''ok''', current_setting('t.p5'))), 'ERR 42501');
select expect_text('a caller the studio has never seen cannot add a file',
  t_as(:UNOBODY, format('insert into storage.objects (bucket_id, name) values (''student-ids'', %L) returning ''ok''', current_setting('t.p5'))), 'ERR 42501');
-- The upload itself, as the member (no RETURNING: the member may not read it back).
select set_config('request.jwt.claim.sub', 'c1510000-0000-0000-0000-00000000a005', false);
set role authenticated;
insert into storage.objects (bucket_id, name) values ('student-ids', current_setting('t.p5'));
reset role;
select set_config('request.jwt.claim.sub', '', false);
select expect_num('the member adds the photo of their own check', (select count(*) from storage.objects where bucket_id = 'student-ids' and name = current_setting('t.p5')), 1);

select expect_text('the member cannot read their own photo back',
  t_as(:U5, 'select count(*)::text from storage.objects where bucket_id = ''student-ids'''), '0');
select expect_text('a coach cannot see it',
  t_as(:UCOACH, 'select count(*)::text from storage.objects where bucket_id = ''student-ids'''), '0');
select expect_text('another studio''s owner cannot see it',
  t_as(:UOWNERB, 'select count(*)::text from storage.objects where bucket_id = ''student-ids'''), '0');
select expect_text('a caller the studio has never seen cannot see it',
  t_as(:UNOBODY, 'select count(*)::text from storage.objects where bucket_id = ''student-ids'''), '0');
select expect_text('the front desk sees it',
  t_as(:UDESK, 'select count(*)::text from storage.objects where bucket_id = ''student-ids'''), '1');
select expect_text('the owner sees it',
  t_as(:UOWNER, 'select count(*)::text from storage.objects where bucket_id = ''student-ids'''), '1');
select set_config('storage.allow_delete_query', 'true', false);
select expect_text('the member cannot delete it',
  t_as(:U5, 'with d as (delete from storage.objects where bucket_id = ''student-ids'' and name like ''c151%'' returning 1) select count(*)::text from d'), '0');
select expect_text('a coach cannot delete it',
  t_as(:UCOACH, 'with d as (delete from storage.objects where bucket_id = ''student-ids'' and name like ''c151%'' returning 1) select count(*)::text from d'), '0');
select expect_text('another studio''s owner cannot delete it',
  t_as(:UOWNERB, 'with d as (delete from storage.objects where bucket_id = ''student-ids'' and name like ''c151%'' returning 1) select count(*)::text from d'), '0');
select expect_num('the photo is still there', (select count(*) from storage.objects where bucket_id = 'student-ids'), 1);
select expect_text('the bucket is private', (select public::text from storage.buckets where id = 'student-ids'), 'false');

select expect_text('the yes or no rule says nothing about somebody else''s check',
  t_as(:U4, format('select student_may_add_photo(%L)::text', current_setting('t.p5'))), 'false');

-- ============================================================================
-- 9. Unsure goes to the staff list
-- ============================================================================
select set_config('t.f5', t_as(:U5, format(
  'select student_check_finish(%L, ''unsure'', ''X'', null, ''ai_unsure'', t_now(), t_sig(%L, ''unsure'', ''X'', null, t_now()))::text',
  current_setting('t.c5')::jsonb ->> 'id', current_setting('t.c5')::jsonb ->> 'id')), false);
select expect_text('unsure with a photo waits for staff', current_setting('t.f5')::jsonb ->> 'result', 'unsure');
select expect_text('the member is told the team is looking',
  (t_as(:U5, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'waiting'), 'true');
select expect_text('and cannot upload another meanwhile', t_as(:U5, :'BEGIN_A'), 'ERR PT409');
select expect_text('1 (e): after sending, the member can book right away',
  (t_as(:U5, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'uploaded'), 'true');
select expect_text('once a check has its photo, no second file can be added',
  t_as(:U5, format('insert into storage.objects (bucket_id, name) values (''student-ids'', %L) returning ''ok''', current_setting('t.p5') || 'x')), 'ERR 42501');

select expect_text('a member cannot read the staff list',
  t_as(:U5, 'select student_checks_list(''c1510000-0000-0000-0000-000000000001'')::text'), 'ERR PT403');
select expect_text('a coach cannot read the staff list',
  t_as(:UCOACH, 'select student_checks_list(''c1510000-0000-0000-0000-000000000001'')::text'), 'ERR PT403');
select expect_text('another studio''s owner cannot read the staff list',
  t_as(:UOWNERB, 'select student_checks_list(''c1510000-0000-0000-0000-000000000001'')::text'), 'ERR PT403');
select set_config('t.list', t_as(:UDESK, 'select student_checks_list(''c1510000-0000-0000-0000-000000000001'')::text'), false);
select expect_num('the front desk sees one ID waiting', jsonb_array_length(current_setting('t.list')::jsonb -> 'waiting'), 1);
select expect_text('with the student''s name', current_setting('t.list')::jsonb -> 'waiting' -> 0 ->> 'name', 'Eve Singko');
select expect_text('a member cannot read the tables either',
  t_as(:U5, 'select (select count(*) from student_checks)::text || ''/'' || (select count(*) from member_students)::text'), '0/0');

-- ============================================================================
-- 10. Approve, and the photo is forgotten only once it is really gone
-- ============================================================================
select expect_text('a member cannot approve their own ID',
  t_as(:U5, format('select student_check_decide(%L, true)::text', current_setting('t.c5')::jsonb ->> 'id')), 'ERR PT403');
select expect_text('a coach cannot approve',
  t_as(:UCOACH, format('select student_check_decide(%L, true)::text', current_setting('t.c5')::jsonb ->> 'id')), 'ERR PT403');
select expect_text('another studio''s owner cannot approve',
  t_as(:UOWNERB, format('select student_check_decide(%L, true)::text', current_setting('t.c5')::jsonb ->> 'id')), 'ERR PT403');
select set_config('t.d5', t_as(:UDESK, format('select student_check_decide(%L, true)::text', current_setting('t.c5')::jsonb ->> 'id')), false);
select expect_text('the front desk approves in one call', current_setting('t.d5')::jsonb ->> 'approved', 'true');
select expect_text('and is handed the photo to delete', current_setting('t.d5')::jsonb ->> 'photo_path', current_setting('t.p5'));
select expect_true('the student is verified', student_verified_run(:M5));
select expect_text('until the studio date', (select verified_until::text from member_students where member_id = :M5), '2027-07-31');
select expect_text('the school kept is the one they typed', (select school from member_students where member_id = :M5), 'Ateneo de Manila');
select expect_num('one email tells them', (select count(*) from notifications where member_id = :M5 and template_key = 'student_id_approved'), 1);
select expect_text('deciding twice is refused',
  t_as(:UDESK, format('select student_check_decide(%L, false)::text', current_setting('t.c5')::jsonb ->> 'id')), 'ERR PT409');

select expect_text('the list counts one photo waiting to be deleted',
  (t_as(:UDESK, 'select student_checks_list(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'to_delete'), '1');
select expect_text('saying it is deleted while it is still there forgets nothing',
  t_as(:UDESK, format('select student_photos_cleared(''c1510000-0000-0000-0000-000000000001'', array[%L])::text', current_setting('t.p5'))), '0');
select expect_true('the path is still known', (select photo_path is not null from student_checks where id = (current_setting('t.c5')::jsonb ->> 'id')::uuid));
select expect_text('the front desk deletes the photo',
  t_as(:UDESK, 'with d as (delete from storage.objects where bucket_id = ''student-ids'' and name like ''c151%'' returning 1) select count(*)::text from d'), '1');
select expect_text('now it is forgotten',
  t_as(:UDESK, format('select student_photos_cleared(''c1510000-0000-0000-0000-000000000001'', array[%L])::text', current_setting('t.p5'))), '1');
select expect_text('and nothing waits to be deleted',
  (t_as(:UDESK, 'select student_checks_list(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'to_delete'), '0');
select expect_text('a member cannot call the clean-up',
  t_as(:U5, 'select student_checks_tidy(''c1510000-0000-0000-0000-000000000001'')::text'), 'ERR PT403');

-- ============================================================================
-- 11. Reject, and the next upload is tomorrow
-- ============================================================================
update student_checks set created_at = created_at - interval '2 days' where member_id = :M4;
select set_config('t.c6', t_as(:U4, :'BEGIN_A'), false);
select set_config('request.jwt.claim.sub', 'c1510000-0000-0000-0000-00000000a004', false);
set role authenticated;
insert into storage.objects (bucket_id, name) values ('student-ids', current_setting('t.c6')::jsonb ->> 'path');
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- The AI could not be reached: no signature at all, and it still reaches staff.
select set_config('t.f6', t_as(:U4, format('select student_check_finish(%L, ''unsure'', null, null, ''ai_unavailable'', null, null)::text',
  current_setting('t.c6')::jsonb ->> 'id')), false);
select expect_text('with the AI unavailable the ID goes to the staff list', current_setting('t.f6')::jsonb ->> 'result', 'unsure');
select expect_text('and the list says why', (select staff_reason from student_checks where id = (current_setting('t.c6')::jsonb ->> 'id')::uuid), 'ai_unavailable');
select set_config('t.d6', t_as(:UOWNER, format('select student_check_decide(%L, false)::text', current_setting('t.c6')::jsonb ->> 'id')), false);
select expect_text('the owner rejects in one call', current_setting('t.d6')::jsonb ->> 'approved', 'false');
select expect_true('the student is not verified', not student_verified_run(:M4));
select expect_num('one email tells them', (select count(*) from notifications where member_id = :M4 and template_key = 'student_id_rejected'), 1);
select expect_text('they cannot upload again today', t_as(:U4, :'BEGIN_A'), 'ERR PT409');
select expect_text('their status says so',
  (t_as(:U4, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'rejected_today'), 'true');
update student_checks set created_at = created_at - interval '2 days', decided_at = decided_at - interval '2 days' where member_id = :M4;
select expect_text('the next day they can',
  (t_as(:U4, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'can_upload'), 'true');
select expect_num('two decisions are in the audit log', (select count(*) from audit_logs where studio_id = :A and action like 'student_id.%'), 2);

-- ============================================================================
-- 12. The nightly sweep marks, and deletes nothing
-- ============================================================================
select set_config('t.c7', t_as(:U3, :'BEGIN_A'), false);
select set_config('request.jwt.claim.sub', 'c1510000-0000-0000-0000-00000000a003', false);
set role authenticated;
insert into storage.objects (bucket_id, name) values ('student-ids', current_setting('t.c7')::jsonb ->> 'path');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select t_as(:U3, format('select student_check_finish(%L, ''unsure'', null, null, ''ai_cap'', null, null)::text', current_setting('t.c7')::jsonb ->> 'id'));
select expect_text('the cap reached also reaches staff', (select status || '/' || staff_reason from student_checks where id = (current_setting('t.c7')::jsonb ->> 'id')::uuid), 'unsure/ai_unavailable');
select set_config('t.objs', (select count(*)::text from storage.objects where bucket_id = 'student-ids'), false);
select expect_num('a week has not passed, so the sweep leaves it', student_checks_sweep(), 0);
update student_checks set photo_at = now() - interval '8 days', created_at = now() - interval '8 days'
 where id = (current_setting('t.c7')::jsonb ->> 'id')::uuid;
insert into student_checks (studio_id, member_id, school, created_at) values (:A, :M2, 'Never answered', now() - interval '2 days');
select expect_num('the sweep expires the week old ID and the unanswered check', student_checks_sweep(), 2);
select expect_text('the week old ID reads expired', (select status from student_checks where id = (current_setting('t.c7')::jsonb ->> 'id')::uuid), 'expired');
select expect_num('the sweep deleted no file', (select count(*) from storage.objects where bucket_id = 'student-ids'), current_setting('t.objs')::bigint);
select expect_true('and the path is still known, so it can be deleted',
  (select photo_path is not null from student_checks where id = (current_setting('t.c7')::jsonb ->> 'id')::uuid));
select expect_true('that student is not verified, so the desk checks the ID', not student_verified_run(:M3));
select expect_text('a signed-in person cannot run the sweep',
  t_as(:UOWNER, 'select student_checks_sweep()::text'), 'ERR 42501');
select set_config('t.tidy', t_as(:UDESK, 'select student_checks_tidy(''c1510000-0000-0000-0000-000000000001'')::text'), false);
select expect_num('opening the list hands staff both photos to delete', jsonb_array_length(current_setting('t.tidy')::jsonb), 2);

-- Opening the list itself expires a week old ID the sweep has not reached yet.
update student_checks set created_at = created_at - interval '2 days' where member_id = :M3;
select set_config('t.c8', t_as(:U3, :'BEGIN_A'), false);
select set_config('request.jwt.claim.sub', 'c1510000-0000-0000-0000-00000000a003', false);
set role authenticated;
insert into storage.objects (bucket_id, name) values ('student-ids', current_setting('t.c8')::jsonb ->> 'path');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select t_as(:U3, format('select student_check_finish(%L, ''unsure'', null, null, null, null, null)::text', current_setting('t.c8')::jsonb ->> 'id'));
update student_checks set photo_at = now() - interval '8 days' where id = (current_setting('t.c8')::jsonb ->> 'id')::uuid;
select expect_num('opening the list clears a photo older than 7 days',
  jsonb_array_length(t_as(:UDESK, 'select student_checks_tidy(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb), 3);
select expect_text('the front desk deletes them all',
  t_as(:UDESK, 'with d as (delete from storage.objects where bucket_id = ''student-ids'' and name like ''c151%'' returning 1) select count(*)::text from d'), '3');
select expect_text('and all three are forgotten',
  t_as(:UDESK, format('select student_photos_cleared(''c1510000-0000-0000-0000-000000000001'', array(select jsonb_array_elements_text(%L::jsonb)))::text',
       t_as(:UDESK, 'select student_checks_tidy(''c1510000-0000-0000-0000-000000000001'')::text'))), '3');
select expect_num('no photo path is left anywhere', (select count(*) from student_checks where photo_path is not null), 0);
select expect_num('and the bucket is empty', (select count(*) from storage.objects where bucket_id = 'student-ids'), 0);

-- ============================================================================
-- 13. The class list
-- ============================================================================
select expect_text('the front desk reads the verified students on the class',
  (select count(*)::text from jsonb_array_elements(t_as(:UDESK, 'select student_verified_members(''c1510000-0000-0000-0000-00000000e001'')::text')::jsonb)), '2');
select expect_text('a coach reads none',
  t_as(:UCOACH, 'select student_verified_members(''c1510000-0000-0000-0000-00000000e001'')::text'), '[]');
select expect_text('a member reads none',
  t_as(:U1, 'select student_verified_members(''c1510000-0000-0000-0000-00000000e001'')::text'), '[]');
select expect_text('another studio''s owner reads none',
  t_as(:UOWNERB, 'select student_verified_members(''c1510000-0000-0000-0000-00000000e001'')::text'), '[]');
-- Past the verified-until date the student is asked again.
update member_students set verified_until = studio_today(:A) - 1 where member_id = :M2;
select expect_true('past the date the student is no longer verified', not student_verified_run(:M2));
select expect_text('and only one shows as verified on the class',
  (select count(*)::text from jsonb_array_elements(t_as(:UDESK, 'select student_verified_members(''c1510000-0000-0000-0000-00000000e001'')::text')::jsonb)), '1');
update student_checks set created_at = created_at - interval '2 days' where member_id = :M2;
select expect_text('and may upload again',
  (t_as(:U2, 'select student_my_status(''c1510000-0000-0000-0000-000000000001'')::text')::jsonb ->> 'can_upload'), 'true');

-- ============================================================================
-- 14. A member cannot write the facts, and a deleted account keeps none
-- ============================================================================
select expect_text('a member cannot make themselves verified',
  t_as(:U3, 'insert into member_students (member_id, studio_id, verified, verified_until) values (''c1510000-0000-0000-0000-00000000a003'', ''c1510000-0000-0000-0000-000000000001'', true, date ''2030-01-01'') returning ''ok'''), 'ERR 42501');
select expect_text('nor change a check',
  t_as(:U3, 'with u as (update student_checks set status = ''pass'' where member_id = ''c1510000-0000-0000-0000-00000000a003'' returning 1) select count(*)::text from u'), 'ERR 42501');
update members set deleted_at = now() where id = :M5;
select expect_num('a deleted account keeps no student facts', (select count(*) from member_students where member_id = :M5), 0);
select expect_num('and no school on its checks', (select count(*) from student_checks where member_id = :M5 and school is not null), 0);

-- ============================================================================
-- 15. Wording and the surfaces
-- ============================================================================
select expect_num('the two emails exist', (select count(*) from notification_templates where key in ('student_id_approved','student_id_rejected')), 2);
select expect_num('with no em dash', (select count(*) from notification_templates
  where key like 'student_id_%' and (subject || text_body || html_body) like '%' || chr(8212) || '%'), 0);
select expect_num('the nightly job is scheduled once', (select count(*) from cron.job where jobname = 'studiior-student-checks' and schedule = '42 20 * * *'), 1);
select expect_num('no other job starts in that minute', (select count(*) from cron.job where schedule ~ '^42 20 ' ), 1);
select expect_num('anon still reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);
select expect_num('no student function is reachable by anon',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'student%' and has_function_privilege('anon', p.oid, 'execute')), 0);
-- Nine from build 2, and the one build 5 added (the school list).
select expect_num('signed-in people reach exactly the ten student functions meant for them',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'student%' and has_function_privilege('authenticated', p.oid, 'execute')), 10);
select expect_true('the AI permission rule itself is not callable by a client',
  not has_function_privilege('authenticated', 'ai_may_call_run(uuid,text)'::regprocedure, 'execute'));
select expect_true('anon cannot touch the tables',
  not has_table_privilege('anon', 'student_checks', 'select') and not has_table_privilege('anon', 'member_students', 'select'));

\echo 'bestie_student_test: all checks passed'
