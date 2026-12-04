-- =============================================================================
-- Step 23: Decision 129 (a) (reopen a late class that did not fill, for a
-- walk-in) and Decision 128 (a) (coach push). UUID space c129a000, checked free.
-- Run after `supabase db reset` (run-suites gives it its own database).
-- =============================================================================
--   1. my_push_state says coach for an active coach, not for a member; a
--      coach-only account registers a device token.
--   2. Reopen is refused for a member, another coach, a class cancelled any
--      other way, and after the start; allowed for the class's coach.
--   3. After reopening: scheduled and committed, reopened_at stamped, the
--      walk-in booked, the cut-off count cleared, a refused walk-in reopens
--      nothing, and the follower stays cancelled.
--   4. Pay at the start counts the walk-in: one paying walk-in pays 900.
--   5. The "back on" notice is queued once per reopening with its push twin;
--      the audit row is written; front desk can reopen too.
--   6. Nothing new is client-reachable but reopen_for_walk_in; anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'BAD  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %  (got true)', label;
  else raise exception 'BAD  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function t129a_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;

-- A zone where "now + 2 hours" is still today, so the coach's "today" scope holds.
create temp table t129a_tz as
  select z from unnest(array['UTC','Asia/Manila','Europe/Prague','America/New_York','Pacific/Honolulu','Asia/Tokyo','America/Los_Angeles']) z
   where ((now() + interval '2 hours') at time zone z)::date = (now() at time zone z)::date
     and extract(hour from now() at time zone z) >= 1
   limit 1;

insert into auth.users (id) values
  ('c129a000-0000-0000-0000-0000000000a1'),  -- coach A (teaches the classes), coach only
  ('c129a000-0000-0000-0000-0000000000a2'),  -- coach B
  ('c129a000-0000-0000-0000-0000000000a3'),  -- front desk
  ('c129a000-0000-0000-0000-0000000000a4');  -- a member
insert into profiles (id, email) select id, id::text || '@example.com' from auth.users where id::text like 'c129a000%';

insert into studios (id, name, slug, timezone, currency, status)
  select 'c129a000-0000-0000-0000-000000000001', 'Reopen Studio', 'c129a-s', z, 'PHP', 'active' from t129a_tz;
insert into studio_settings (studio_id, require_waiver, guarantees_enabled, flex_enabled, flex_min_bookings, late_flex_cutoff_minutes, time_format)
  values ('c129a000-0000-0000-0000-000000000001', false, true, true, 2, 60, '12h');
insert into locations (id, studio_id, name, is_primary) values
  ('c129a000-0000-0000-0000-00000000000a','c129a000-0000-0000-0000-000000000001','Main',true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c129a000-0000-0000-0000-0000000aa0a1','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-0000000000a1','c129a-a1@example.com','instructor','active'),
  ('c129a000-0000-0000-0000-0000000aa0a2','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-0000000000a2','c129a-a2@example.com','instructor','active'),
  ('c129a000-0000-0000-0000-0000000aa0a3','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-0000000000a3','c129a-a3@example.com','front_desk','active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c129a000-0000-0000-0000-0000000d0001','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-0000000aa0a1','Ana Coach','active'),
  ('c129a000-0000-0000-0000-0000000d0002','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-0000000aa0a2','Bea Coach','active');
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('c129a000-0000-0000-0000-0000000b0001','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000000a','Studio A',6),
  ('c129a000-0000-0000-0000-0000000b0002','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000000a','Studio B',6),
  ('c129a000-0000-0000-0000-0000000b0003','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000000a','Studio C',6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c129a000-0000-0000-0000-00000000cc01','c129a000-0000-0000-0000-000000000001','Reformer',50,6);
insert into members (id, studio_id, user_id, first_name, last_name, email, status, waiver_signed_at) values
  ('c129a000-0000-0000-0000-00000000ad04','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-0000000000a4','Mia','Member','c129a-m@example.com','active', now());

-- X: a late class that did not fill (held open, then cancelled unmet_minimum), in 90 minutes.
-- F: its follower, cancelled with the chain. P: cancelled by the studio (closure).
-- S: a late class that did not fill but has already started.
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, starts_at, ends_at, capacity, status, staffing, name, flex) values
  ('c129a000-0000-0000-0000-0000000000c1','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000000a','c129a000-0000-0000-0000-00000000cc01','c129a000-0000-0000-0000-0000000b0001','c129a000-0000-0000-0000-0000000d0001', now() + interval '90 min', now() + interval '140 min', 6, 'scheduled','assigned','Reformer', true),
  ('c129a000-0000-0000-0000-0000000000c2','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000000a','c129a000-0000-0000-0000-00000000cc01','c129a000-0000-0000-0000-0000000b0002','c129a000-0000-0000-0000-0000000d0001', now() + interval '150 min', now() + interval '200 min', 6, 'scheduled','assigned','Reformer', true),
  ('c129a000-0000-0000-0000-0000000000c3','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000000a','c129a000-0000-0000-0000-00000000cc01','c129a000-0000-0000-0000-0000000b0003','c129a000-0000-0000-0000-0000000d0001', now() + interval '210 min', now() + interval '260 min', 6, 'scheduled','assigned','Reformer', true),
  ('c129a000-0000-0000-0000-0000000000c4','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000000a','c129a000-0000-0000-0000-00000000cc01','c129a000-0000-0000-0000-0000000b0003','c129a000-0000-0000-0000-0000000d0001', now() - interval '5 min', now() + interval '45 min', 6, 'scheduled','assigned','Reformer', true);
update class_occurrences set held_open_until = starts_at - interval '60 min', booked_at_cutoff = 0
 where id in ('c129a000-0000-0000-0000-0000000000c1','c129a000-0000-0000-0000-0000000000c2','c129a000-0000-0000-0000-0000000000c4');
update class_occurrences set held_open_anchor_id = 'c129a000-0000-0000-0000-0000000000c1'
 where id = 'c129a000-0000-0000-0000-0000000000c2';
select cancel_occurrence(id, 'Did not reach its minimum by the cutoff', 'unmet_minimum')
  from class_occurrences where id in ('c129a000-0000-0000-0000-0000000000c1','c129a000-0000-0000-0000-0000000000c2','c129a000-0000-0000-0000-0000000000c4');
select cancel_occurrence('c129a000-0000-0000-0000-0000000000c3', 'Studio closed', 'closure');
delete from notifications where studio_id = 'c129a000-0000-0000-0000-000000000001';

-- =============================================================================
-- 1. Coach push
-- =============================================================================
select expect_text('1 my_push_state says coach for an active coach',
  t129a_as('c129a000-0000-0000-0000-0000000000a1', $q$ select my_push_state('c129a-s') $q$) ->> 'coach', 'true');
select expect_text('1 my_push_state says not a coach for a member',
  t129a_as('c129a000-0000-0000-0000-0000000000a4', $q$ select my_push_state('c129a-s') $q$) ->> 'coach', 'false');
select t129a_as('c129a000-0000-0000-0000-0000000000a1',
  $q$ select to_jsonb(register_device_token('c129a000-0000-0000-0000-000000000001', 'ios', 'c129a-token-coach-a-0001', '1.1.0')) $q$);
select expect_num('1 a coach-only account registers a device token',
  (select count(*) from device_tokens where user_id = 'c129a000-0000-0000-0000-0000000000a1' and revoked_at is null), 1);

-- =============================================================================
-- 2. Who and when
-- =============================================================================
select expect_text('2 a member cannot reopen',
  t129a_as('c129a000-0000-0000-0000-0000000000a4',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c1','Wally Walk','c129a-w1@example.com','') $q$) ->> 'ok', 'false');
select expect_text('2 another coach cannot reopen',
  t129a_as('c129a000-0000-0000-0000-0000000000a2',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c1','Wally Walk','c129a-w1@example.com','') $q$) ->> 'reason', 'not your class');
select expect_text('2 a class cancelled any other way cannot be reopened',
  t129a_as('c129a000-0000-0000-0000-0000000000a1',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c3','Wally Walk','c129a-w1@example.com','') $q$) ->> 'ok', 'false');
select expect_text('2 a class that has started cannot be reopened',
  t129a_as('c129a000-0000-0000-0000-0000000000a1',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c4','Wally Walk','c129a-w1@example.com','') $q$) ->> 'reason', 'the class has started');
select expect_text('2 the refused class is still cancelled',
  (select status::text from class_occurrences where id = 'c129a000-0000-0000-0000-0000000000c1'), 'cancelled');

-- A refused walk-in reopens nothing: a bad email is refused by the walk-in path.
create temp table t129a_bad as
  select t129a_as('c129a000-0000-0000-0000-0000000000a1',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c1','','','') $q$) as r;
select expect_text('3 a refused walk-in is refused', (select coalesce(r ->> 'ok', r::text) from t129a_bad), 'false');
select expect_text('3 a refused walk-in leaves the class cancelled',
  (select status::text from class_occurrences where id = 'c129a000-0000-0000-0000-0000000000c1'), 'cancelled');

-- The class's own coach reopens it with a paying member as the walk-in: give
-- the member a pack so the walk-in is on their plan and counts for pay.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('c129a000-0000-0000-0000-00000000a0ca','c129a000-0000-0000-0000-000000000001','5-Class Pack','class_pack',475000,'PHP',5,30,'public','active');
insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, credits_remaining, starts_on, expires_on) values
  ('c129a000-0000-0000-0000-00000000e501','c129a000-0000-0000-0000-000000000001','c129a000-0000-0000-0000-00000000ad04','c129a000-0000-0000-0000-00000000a0ca','active',475000,'PHP',5, current_date, current_date + 30);

create temp table t129a_r as
  select t129a_as('c129a000-0000-0000-0000-0000000000a1',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c1','Mia Member','c129a-m@example.com','') $q$) as r;
select expect_text('2 the class''s coach reopens it', (select r ->> 'ok' from t129a_r), 'true');

-- =============================================================================
-- 3. After reopening
-- =============================================================================
select expect_true('3 scheduled, committed, reopened_at stamped, cause cleared',
  (select status = 'scheduled' and committed_at is not null and reopened_at is not null
          and cancellation_cause is null and cancelled_at is null
     from class_occurrences where id = 'c129a000-0000-0000-0000-0000000000c1'));
select expect_true('3 the cut-off count is cleared so the start count governs',
  (select booked_at_cutoff is null from class_occurrences where id = 'c129a000-0000-0000-0000-0000000000c1'));
select expect_num('3 the walk-in is booked on their plan',
  (select count(*) from bookings where occurrence_id = 'c129a000-0000-0000-0000-0000000000c1'
      and member_id = 'c129a000-0000-0000-0000-00000000ad04' and status in ('booked','attended')
      and payment_source = 'class_pack'), 1);
select expect_text('3 the follower stays cancelled',
  (select status::text from class_occurrences where id = 'c129a000-0000-0000-0000-0000000000c2'), 'cancelled');
select expect_text('3 a reopened class cannot be reopened again',
  t129a_as('c129a000-0000-0000-0000-0000000000a1',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c1','Mia Member','c129a-m@example.com','') $q$) ->> 'ok', 'false');
select expect_num('3 the late flex sweep leaves it alone',
  (select count(*) from class_occurrences where id = 'c129a000-0000-0000-0000-0000000000c1'
      and status = 'scheduled' and (select (sweep_late_flex() is not null)) ), 1);

-- =============================================================================
-- 4. Pay at the start
-- =============================================================================
-- The term sheet ladder: 1 to 2 pax 900, then 75 a head.
alter table instructor_rate_versions disable trigger tg_rate_version_require_total;
insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, pay_tier,
    base_rate_cents, per_head_rate_cents, per_head_threshold, full_house_bonus_cents,
    private_rate_cents, duo_rate_cents, trio_rate_cents, created_by)
values ('c129a000-0000-0000-0000-000000000001', 'c129a000-0000-0000-0000-0000000d0001', current_date - 60, 'PHP', 'senior',
        90000, 7500, 2, 0, 100000, 140000, 160000, 'c129a000-0000-0000-0000-0000000000a3');
alter table instructor_rate_versions enable trigger tg_rate_version_require_total;
update class_occurrences set starts_at = now() - interval '1 min', ends_at = now() + interval '49 min'
 where id = 'c129a000-0000-0000-0000-0000000000c1';
select snapshot_start_headcount('c129a000-0000-0000-0000-0000000000c1');
select expect_num('4 the start count includes the walk-in',
  (select booked_at_start from class_occurrences where id = 'c129a000-0000-0000-0000-0000000000c1'), 1);
select expect_num('4 pay heads are the start count (greater-of, cut-off cleared)',
  (select (compute_class_pay_run('c129a000-0000-0000-0000-0000000000c1', null) -> 'basis' ->> 'booked_paid')::bigint), 1);
select expect_num('4 one walk-in pays 900 (1 to 2 pax)',
  (select (compute_class_pay_run('c129a000-0000-0000-0000-0000000000c1', null) ->> 'amount_cents')::bigint), 90000);

-- =============================================================================
-- 5. Notice, push, audit, front desk
-- =============================================================================
select expect_num('5 the "back on" notice is queued once',
  (select count(*) from notifications where template_key = 'instructor_late_flex_back_on'
      and user_id = 'c129a000-0000-0000-0000-0000000000a1'), 1);
select expect_text('5 it reads "is back on, 1 pax"',
  (select payload ->> 'heads' from notifications where template_key = 'instructor_late_flex_back_on'), '1');
select expect_num('5 with its push twin to the coach''s phone',
  (select count(*) from push_outbox where template_key = 'instructor_late_flex_back_on'
      and user_id = 'c129a000-0000-0000-0000-0000000000a1'), 1);
select expect_num('5 the audit row is written',
  (select count(*) from audit_logs where action = 'occurrence.reopened_walk_in'
      and entity_id = 'c129a000-0000-0000-0000-0000000000c1' and after ->> 'by' = 'coach'), 1);
select expect_text('5 front desk can reopen the follower',
  t129a_as('c129a000-0000-0000-0000-0000000000a3',
    $q$ select reopen_for_walk_in('c129a000-0000-0000-0000-0000000000c2','Wally Walk','c129a-w2@example.com','') $q$) ->> 'ok', 'true');
select expect_num('5 the desk reopen is audited as staff',
  (select count(*) from audit_logs where action = 'occurrence.reopened_walk_in'
      and entity_id = 'c129a000-0000-0000-0000-0000000000c2' and after ->> 'by' = 'staff'), 1);

-- =============================================================================
-- 6. Grants
-- =============================================================================
select expect_true('6 reopen_for_walk_in is callable by a signed-in user, not anon',
  has_function_privilege('authenticated', 'reopen_for_walk_in(uuid, text, text, text)', 'execute')
  and not has_function_privilege('anon', 'reopen_for_walk_in(uuid, text, text, text)', 'execute'));
select expect_true('6 the notice step is not client-reachable',
  not has_function_privilege('authenticated', 'late_flex_back_on_run(uuid, uuid)', 'execute')
  and not has_function_privilege('anon', 'late_flex_back_on_run(uuid, uuid)', 'execute'));
select expect_num('6 anon surface is exactly sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't129a%'
      and p.proname not in ('call_jsonb')), 16);
