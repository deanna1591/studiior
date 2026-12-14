-- =============================================================================
-- Decision 141 — Coaches no longer confirm classes for pay. UUID space 141c.
--
-- A class pay line is confirmed automatically once attendance is finalised when
-- a member was checked in or marked attended, when it has no heads (a holding
-- fee), or when it is a private session that has ended. A class with heads and
-- nobody checked in is a "Check this class" item: only those block the close,
-- count on the Pay page and show in the daily check. The manager settles one as
-- ran (the amount stands) or did not run (Decision 115's guard), marks a class
-- did not teach, or moves it to the coach who taught it on that coach's rate
-- card. A closed period is refused. The coach's own check-in is closed.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label; else raise exception 'WRONG  %  expected true', label; end if; end $$;
create or replace function as_state(uid text, sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', uid, true); set local role authenticated;
  begin execute sql into r; return coalesce(r,'null'); exception when others then return 'ERR:'||sqlstate; end;
end $$;
create or replace function st(p_occ uuid) returns text language sql stable as $$
  select pay_line_state_run(r.id) from instructor_pay_records r where r.occurrence_id = p_occ and r.type = 'class' $$;
create or replace function amt(p_occ uuid) returns bigint language sql stable as $$
  select amount_cents::bigint from instructor_pay_records r where r.occurrence_id = p_occ and r.type = 'class' $$;
create or replace function per(p_occ uuid) returns uuid language sql stable as $$
  select period_id from instructor_pay_records r where r.occurrence_id = p_occ and r.type = 'class' $$;
revoke all on function as_state(text, text), st(uuid), amt(uuid), per(uuid) from public, anon, authenticated;

insert into auth.users (id) values ('141c0000-0000-0000-0000-0000000000a1'), ('141c0000-0000-0000-0000-0000000000f1'), ('141c0000-0000-0000-0000-0000000000e1');
insert into profiles (id, email) select id, id::text||'@example.com' from auth.users where id::text like '141c0000%';
insert into studios (id, name, slug, timezone, currency, status) values ('141c0000-0000-0000-0000-000000000001','Pay 141','141c-a','UTC','USD','active');
insert into studio_settings (studio_id, guarantees_enabled, checkin_window_enforced, pay_period_anchor) values ('141c0000-0000-0000-0000-000000000001', true, false, (now() - interval '5 days')::date);
insert into locations (id, studio_id, name, is_primary) values ('141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000001','Main',true);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('141c0000-0000-0000-0000-000000000aa1','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-0000000000a1','141c-own@example.com','owner'),
  ('141c0000-0000-0000-0000-000000000aa2','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-0000000000f1','141c-fd@example.com','front_desk');
insert into instructors (id, studio_id, display_name, status) values
  ('141c0000-0000-0000-0000-0000000000d1','141c0000-0000-0000-0000-000000000001','Kai One','active'), ('141c0000-0000-0000-0000-0000000000d2','141c0000-0000-0000-0000-000000000001','Migs Two','active'), ('141c0000-0000-0000-0000-0000000000d3','141c0000-0000-0000-0000-000000000001','No Rate','active');
insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, base_rate_cents, full_house_total_cents) values
  ('141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-0000000000d1', current_date - 30, 'USD', 5000, 9000),
  ('141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-0000000000d2', current_date - 30, 'USD', 7000, 9500);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values ('141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000001','Reformer',50,8);
insert into rooms (id, studio_id, location_id, name, capacity)
select ('141c0000-0000-0000-0000-000000000ee'||n)::uuid, '141c0000-0000-0000-0000-000000000001', '141c0000-0000-0000-0000-00000000000a', 'R'||n, 8 from generate_series(1,9) n;
insert into members (id, studio_id, first_name, last_name, email, status, waiver_signed_at) values
  ('141c0000-0000-0000-0000-00000000a0e1','141c0000-0000-0000-0000-000000000001','M','One','141c-m1@example.com','active',now()),
  ('141c0000-0000-0000-0000-00000000a0e2','141c0000-0000-0000-0000-000000000001','M','Two','141c-m2@example.com','active',now());

-- All ended about 3 hours ago except FUT (starts in 2 hours). Heads at the cut-off as shown.
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, name,
       starts_at, ends_at, capacity, booked_count, booked_at_cutoff, status) values
  ('141c0000-0000-0000-0000-000000000c01','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee1','141c0000-0000-0000-0000-0000000000d1','Checked', now()-interval '6 hours', now()-interval '5 hours', 8, 2, 2, 'scheduled'),
  ('141c0000-0000-0000-0000-000000000c02','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee2','141c0000-0000-0000-0000-0000000000d1','Nobody', now()-interval '8 hours', now()-interval '7 hours', 8, 2, 2, 'scheduled'),
  ('141c0000-0000-0000-0000-000000000c03','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee3','141c0000-0000-0000-0000-0000000000d1','Holding', now()-interval '10 hours', now()-interval '9 hours', 8, 0, 0, 'scheduled'),
  ('141c0000-0000-0000-0000-000000000c04','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee4','141c0000-0000-0000-0000-0000000000d1','Future', now()+interval '2 hours', now()+interval '3 hours', 8, 1, 1, 'scheduled'),
  ('141c0000-0000-0000-0000-000000000c05','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee5','141c0000-0000-0000-0000-0000000000d1','Private', now()-interval '12 hours', now()-interval '11 hours', 1, 1, 1, 'scheduled'),
  ('141c0000-0000-0000-0000-000000000c06','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee6','141c0000-0000-0000-0000-0000000000d1','Empty', now()-interval '14 hours', now()-interval '13 hours', 8, 2, 2, 'scheduled'),
  ('141c0000-0000-0000-0000-000000000c07','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee7','141c0000-0000-0000-0000-0000000000d1','Moved', now()-interval '16 hours', now()-interval '15 hours', 8, 2, 2, 'scheduled'),
  ('141c0000-0000-0000-0000-000000000c08','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-00000000000a','141c0000-0000-0000-0000-000000000cc1','141c0000-0000-0000-0000-000000000ee8','141c0000-0000-0000-0000-0000000000d1','Absent', now()-interval '4 hours', now()-interval '3 hours', 8, 2, 2, 'scheduled');
update class_occurrences set is_private = true, hidden_from_members = true where id = '141c0000-0000-0000-0000-000000000c05';
update class_occurrences set committed_at = now() - interval '20 hours' where studio_id = '141c0000-0000-0000-0000-000000000001';

-- Bookings: CHK has one checked-in member; NONE has one member still booked;
-- MOVE and DNT each have an attended booking; EMPTY has none.
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, payment_source, booked_at) values
  ('141c0000-0000-0000-0000-0000000000b1','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-000000000c01','141c0000-0000-0000-0000-00000000a0e1','attended','member','comp', now()-interval '2 days'),
  ('141c0000-0000-0000-0000-0000000000b2','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-000000000c02','141c0000-0000-0000-0000-00000000a0e1','booked','member','comp', now()-interval '2 days'),
  ('141c0000-0000-0000-0000-0000000000b3','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-000000000c07','141c0000-0000-0000-0000-00000000a0e1','attended','member','comp', now()-interval '2 days'),
  ('141c0000-0000-0000-0000-0000000000b4','141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-000000000c08','141c0000-0000-0000-0000-00000000a0e2','attended','member','comp', now()-interval '2 days');
insert into check_ins (studio_id, booking_id, member_id, occurrence_id, method, checked_in_at) values
  ('141c0000-0000-0000-0000-000000000001','141c0000-0000-0000-0000-0000000000b1','141c0000-0000-0000-0000-00000000a0e1','141c0000-0000-0000-0000-000000000c01','instructor', now()-interval '4 hours');

-- =============================================================================
-- 1. Written unconfirmed; pending until attendance is finalised
-- =============================================================================
select expect_num('eight class lines were written', (select count(*) from instructor_pay_records where studio_id = '141c0000-0000-0000-0000-000000000001' and type = 'class'), 8);
select expect_num('none is confirmed by a coach tap', (select count(*) from instructor_pay_records where studio_id = '141c0000-0000-0000-0000-000000000001' and confirmed_at is not null), 0);
select expect_true('a class not finished is pending', st('141c0000-0000-0000-0000-000000000c04') = 'pending');
select expect_true('an ended class is pending until attendance is finalised', st('141c0000-0000-0000-0000-000000000c01') = 'pending');
select expect_true('a private session that has ended is ready with no check-in', st('141c0000-0000-0000-0000-000000000c05') = 'ready');
select expect_num('nothing pending is a Check this class item', studio_unconfirmed_pay_count('141c0000-0000-0000-0000-000000000001'), 0);
select amt('141c0000-0000-0000-0000-000000000c01') as a_chk, amt('141c0000-0000-0000-0000-000000000c02') as a_none, amt('141c0000-0000-0000-0000-000000000c03') as a_hold, amt('141c0000-0000-0000-0000-000000000c05') as a_priv, amt('141c0000-0000-0000-0000-000000000c07') as a_move \gset
select expect_true('the holding line is the no-heads line', (select coalesce((basis ->> 'holding_fee')::boolean, false) from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c03'));

-- Finalise attendance (what the sweep stamps), leaving FUT alone.
update class_occurrences set attendance_finalised_at = now() where studio_id = '141c0000-0000-0000-0000-000000000001' and ends_at < now() and not is_private;
select expect_true('checked in: ready', st('141c0000-0000-0000-0000-000000000c01') = 'ready');
select expect_true('attended booking: ready', st('141c0000-0000-0000-0000-000000000c07') = 'ready');
select expect_true('holding fee, nobody booked: ready', st('141c0000-0000-0000-0000-000000000c03') = 'ready');
select expect_true('heads but nobody checked in: check', st('141c0000-0000-0000-0000-000000000c02') = 'check');
select expect_true('the future class is still pending', st('141c0000-0000-0000-0000-000000000c04') = 'pending');

-- =============================================================================
-- 2. The automatic confirmation
-- =============================================================================
select finalise_attendance_sweep() as _;
select expect_num('the attendance sweep confirms the five ready lines',
  (select count(*) from instructor_pay_records where studio_id = '141c0000-0000-0000-0000-000000000001' and confirm_method = 'auto'), 5);
select expect_num('a second run confirms nothing', auto_confirm_class_pay_run(null), 0);
select expect_true('checked-in class confirmed, method auto',
  (select confirmed_at is not null and confirm_method = 'auto' and confirmed_by is null from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c01'));
select expect_true('holding fee confirmed', (select confirmed_at is not null from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c03'));
select expect_true('private confirmed', (select confirmed_at is not null from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c05'));
select expect_true('nobody checked in: not confirmed', (select confirmed_at is null from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c02'));
select expect_true('future class: not confirmed', (select confirmed_at is null from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c04'));
select expect_true('amounts did not move', amt('141c0000-0000-0000-0000-000000000c01') = :a_chk and amt('141c0000-0000-0000-0000-000000000c03') = :a_hold and amt('141c0000-0000-0000-0000-000000000c05') = :a_priv and amt('141c0000-0000-0000-0000-000000000c02') = :a_none);
select expect_true('EMPTY is a check item', st('141c0000-0000-0000-0000-000000000c06') = 'check');

-- =============================================================================
-- 3. Check this class: count, list, daily check, period close
-- =============================================================================
select expect_num('two Check this class items', studio_unconfirmed_pay_count('141c0000-0000-0000-0000-000000000001'), 2);
select expect_num('the manager list has the two',
  (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select jsonb_array_length(pay_check_items('$$ || per('141c0000-0000-0000-0000-000000000c02') || $$'))::text $$))::bigint, 2);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('front desk is refused the list',
  as_state('141c0000-0000-0000-0000-0000000000f1', $$ select pay_check_items('$$ || per('141c0000-0000-0000-0000-000000000c02') || $$')::text $$) = 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('a stranger is refused the list',
  as_state('141c0000-0000-0000-0000-0000000000e1', $$ select pay_check_items('$$ || per('141c0000-0000-0000-0000-000000000c02') || $$')::text $$) = 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_num('the daily check lists both', (select count(*) from jsonb_array_elements_text(daily_money_check('141c0000-0000-0000-0000-000000000001') -> 'items') x
  where x like 'Check this class: %had nobody checked in. Settle it on the Pay page'), 2);
select expect_num('and no old held wording', (select count(*) from jsonb_array_elements_text(daily_money_check('141c0000-0000-0000-0000-000000000001') -> 'items') x
  where x like '%has been held for%'), 0);
select expect_true('the close is refused and names only the check items',
  (select (j ->> 'reason') = 'held_records' and jsonb_array_length(j -> 'classes') = 2
     from (select as_state('141c0000-0000-0000-0000-0000000000a1', $$ select close_pay_period('$$ || per('141c0000-0000-0000-0000-000000000c02') || $$')::text $$)::jsonb j) x));
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('statement lines carry the state',
  (select count(*) = 2 from jsonb_array_elements(
     (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_statement('141c0000-0000-0000-0000-0000000000d1', '$$ || per('141c0000-0000-0000-0000-000000000c02') || $$')::text $$))::jsonb -> 'lines') l
    where l ->> 'state' = 'check'));
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('the export rows carry the state',
  (select count(*) = 1 from jsonb_array_elements(
     (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_period_export('$$ || per('141c0000-0000-0000-0000-000000000c02') || $$')::text $$))::jsonb -> 'rows') l
    where l ->> 'state' = 'pending'));
select set_config('request.jwt.claim.sub','',false); reset role;

-- =============================================================================
-- 4. The manager's two choices
-- =============================================================================
select expect_true('It did not run is refused while members are booked (Decision 115)',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select resolve_unrecorded_class('141c0000-0000-0000-0000-000000000c02', 'did_not_run')::text $$) = 'ERR:PT409');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('It ran, pay the coach',
  (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select resolve_unrecorded_class('141c0000-0000-0000-0000-000000000c02', 'ran')::text $$)::jsonb ->> 'ok')::boolean);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('confirmed by the manager at the amount already on the line',
  (select confirmed_at is not null and confirm_method = 'manager' from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c02')
  and amt('141c0000-0000-0000-0000-000000000c02') = :a_none);
select expect_true('It did not run on an empty class',
  (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select resolve_unrecorded_class('141c0000-0000-0000-0000-000000000c06', 'did_not_run')::text $$)::jsonb ->> 'ok')::boolean);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_num('its line is gone', (select count(*) from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c06'), 0);
select expect_num('no check items remain', studio_unconfirmed_pay_count('141c0000-0000-0000-0000-000000000001'), 0);

-- =============================================================================
-- 5. Did not teach
-- =============================================================================
select expect_true('a note is required',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_did_not_teach('141c0000-0000-0000-0000-000000000c08', '  ')::text $$) = 'ERR:PT422');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('front desk is refused',
  as_state('141c0000-0000-0000-0000-0000000000f1', $$ select pay_did_not_teach('141c0000-0000-0000-0000-000000000c08', 'x')::text $$) = 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('a stranger is refused',
  as_state('141c0000-0000-0000-0000-0000000000e1', $$ select pay_did_not_teach('141c0000-0000-0000-0000-000000000c08', 'x')::text $$) = 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('the manager marks did not teach',
  (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_did_not_teach('141c0000-0000-0000-0000-000000000c08', 'Was away, class covered informally')::text $$)::jsonb ->> 'ok')::boolean);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('the line pays nothing, with the note and the amount before',
  (select amount_cents = 0 and confirm_note = 'Did not teach: Was away, class covered informally'
          and (basis ->> 'amount_before_cents')::int = 5000 and confirmed_at is not null
     from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c08'));
select expect_num('audited', (select count(*) from audit_logs where studio_id = '141c0000-0000-0000-0000-000000000001' and action = 'pay.did_not_teach'), 1);
select expect_true('a second time is refused',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_did_not_teach('141c0000-0000-0000-0000-000000000c08', 'again')::text $$) = 'ERR:PT409');
select set_config('request.jwt.claim.sub','',false); reset role;

-- =============================================================================
-- 6. Taught by another coach
-- =============================================================================
select count(*) as notif_before from notifications where studio_id = '141c0000-0000-0000-0000-000000000001' \gset
select expect_true('the same coach is refused',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_taught_by('141c0000-0000-0000-0000-000000000c07', '141c0000-0000-0000-0000-0000000000d1')::text $$) = 'ERR:PT409');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('a coach with no rate is refused and nothing moves',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_taught_by('141c0000-0000-0000-0000-000000000c07', '141c0000-0000-0000-0000-0000000000d3')::text $$) = 'ERR:PT409'
  and (select instructor_id = '141c0000-0000-0000-0000-0000000000d1' from class_occurrences where id = '141c0000-0000-0000-0000-000000000c07'));
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('front desk is refused',
  as_state('141c0000-0000-0000-0000-0000000000f1', $$ select pay_taught_by('141c0000-0000-0000-0000-000000000c07', '141c0000-0000-0000-0000-0000000000d2')::text $$) = 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('the manager moves it',
  (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_taught_by('141c0000-0000-0000-0000-000000000c07', '141c0000-0000-0000-0000-0000000000d2')::text $$)::jsonb ->> 'ok')::boolean);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('the line is the new coach''s, on their rate card, still confirmed',
  (select instructor_id = '141c0000-0000-0000-0000-0000000000d2' and amount_cents = 7000 and confirmed_at is not null
          and (basis ->> 'taught_by_moved_from') = '141c0000-0000-0000-0000-0000000000d1' and (basis ->> 'amount_before_cents')::int = :a_move
     from instructor_pay_records where occurrence_id = '141c0000-0000-0000-0000-000000000c07'));
select expect_true('the class shows the new coach', (select instructor_id = '141c0000-0000-0000-0000-0000000000d2' from class_occurrences where id = '141c0000-0000-0000-0000-000000000c07'));
select expect_num('audited', (select count(*) from audit_logs where studio_id = '141c0000-0000-0000-0000-000000000001' and action = 'pay.taught_by'), 1);
select expect_num('nobody was notified', (select count(*) from notifications where studio_id = '141c0000-0000-0000-0000-000000000001'), :notif_before);

-- =============================================================================
-- 7. The close: a pending line does not block; a closed period is refused
-- =============================================================================
select per('141c0000-0000-0000-0000-000000000c04') = per('141c0000-0000-0000-0000-000000000c01') as same_period \gset
select expect_true('the future class is still pending', st('141c0000-0000-0000-0000-000000000c04') = 'pending');
select expect_true('the period closes with a pending line in it',
  (as_state('141c0000-0000-0000-0000-0000000000a1', $$ select close_pay_period('$$ || per('141c0000-0000-0000-0000-000000000c01') || $$')::text $$)::jsonb ->> 'ok')::boolean);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('did not teach is refused on a closed period',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_did_not_teach('141c0000-0000-0000-0000-000000000c01', 'late')::text $$) = 'ERR:PT409');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('taught by is refused on a closed period',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select pay_taught_by('141c0000-0000-0000-0000-000000000c01', '141c0000-0000-0000-0000-0000000000d2')::text $$) = 'ERR:PT409');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('the closed period''s amounts are untouched', amt('141c0000-0000-0000-0000-000000000c01') = :a_chk and amt('141c0000-0000-0000-0000-000000000c03') = :a_hold);

-- =============================================================================
-- 8. The coach's check-in for pay is closed; surface
-- =============================================================================
select expect_true('a signed-in caller cannot call the coach check-in for pay',
  as_state('141c0000-0000-0000-0000-0000000000a1', $$ select instructor_confirm_class('141c0000-0000-0000-0000-000000000c04')::text $$) = 'ERR:42501');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_true('internal functions are closed to client roles',
  not has_function_privilege('authenticated', 'pay_line_state_run(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'auto_confirm_class_pay_run(uuid)', 'execute')
  and not has_function_privilege('anon', 'pay_check_items(uuid)', 'execute')
  and not has_function_privilege('anon', 'pay_did_not_teach(uuid,text)', 'execute')
  and not has_function_privilege('anon', 'pay_taught_by(uuid,uuid)', 'execute'));
select expect_num('the anon surface is sixteen', (select count(*) from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb'), 16);
