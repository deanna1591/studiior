-- =============================================================================
-- Step 75: Decision 103 (q), the staff sheet books with the member's credit and
-- asks nothing. Through staff_book_member, as the sheet does. UUID space 1039.
--   1. Covered: no choice asked, booked once, credit used once, nothing charged.
--   2. A second try is refused and takes no more credit.
--   3. The owner's override takes the same path.
--   4. Not covered (none, too little, voided): the choice is required, and
--      Due online, Pays at the studio and Waive work as before.
--   5. A stranger and anon stay refused.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
create or replace function expect(label text, actual text, want text) returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual, 'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want, 'null'), coalesce(actual, 'null'); end if;
end $$;
\set S '''10390000-0000-0000-0000-000000000001'''
\set OWN '''10390000-0000-0000-0000-0000000000a1'''
\set DESK '''10390000-0000-0000-0000-0000000000a2'''
\set OUT '''10390000-0000-0000-0000-0000000000a3'''
insert into auth.users (id, email, email_confirmed_at) values
  (:OWN, 't1039-own@example.com', now()), (:DESK, 't1039-desk@example.com', now()), (:OUT, 't1039-out@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like '10390000%';
insert into studios (id, name, slug, timezone, currency, country, status) values (:S, 'Credit Sheet Studio', 't1039', 'Asia/Manila', 'PHP', 'PH', 'active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_reservation_fee_cents, free_first_reservation_from, booking_window_days)
values (:S, false, true, 50000, (now() at time zone 'Asia/Manila')::date - 30, 30);
insert into locations (id, studio_id, name, is_primary) values ('10390000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (studio_id, user_id, email, role, status) values
  (:S, :OWN, 't1039-own@example.com', 'owner', 'active'), (:S, :DESK, 't1039-desk@example.com', 'front_desk', 'active');
insert into instructors (id, studio_id, display_name, status) values ('10390000-0000-0000-0000-0000000001c1', :S, 'Ines', 'active');
insert into rooms (id, studio_id, location_id, name, capacity) values ('10390000-0000-0000-0000-00000000b001', :S, '10390000-0000-0000-0000-00000000000a', 'Studio', 8);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values ('10390000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 8);
insert into class_occurrences (id, studio_id, location_id, class_type_id, name, instructor_id, room_id, capacity, starts_at, ends_at) values
  ('10390000-0000-0000-0000-0000000000c1', :S, '10390000-0000-0000-0000-00000000000a', '10390000-0000-0000-0000-00000000cc01', 'Reformer',
   '10390000-0000-0000-0000-0000000001c1', '10390000-0000-0000-0000-00000000b001', 8,
   ((now() at time zone 'Asia/Manila')::date + 4 + time '10:00') at time zone 'Asia/Manila',
   ((now() at time zone 'Asia/Manila')::date + 4 + time '10:50') at time zone 'Asia/Manila');
insert into members (id, studio_id, first_name, last_name, email, status)
select ('10390000-0000-0000-0000-0000000000d' || n)::uuid, :S, f, 'Test', lower(f) || '-1039@example.org', 'lead'
  from (values (1, 'Cara'), (2, 'Olga'), (3, 'Nina'), (4, 'Petra'), (5, 'Vera'), (6, 'Wanda')) v(n, f);
-- Cara and Olga hold 500 from a paid reservation cancelled on time; Petra holds
-- only 300; Vera's was voided; Nina and Wanda have none.
insert into member_credits (studio_id, member_id, amount_cents, currency, reason, voided_at) values
  (:S, '10390000-0000-0000-0000-0000000000d1', 50000, 'PHP', 'reservation_credit', null),
  (:S, '10390000-0000-0000-0000-0000000000d2', 50000, 'PHP', 'reservation_credit', null),
  (:S, '10390000-0000-0000-0000-0000000000d4', 30000, 'PHP', 'reservation_credit', null),
  (:S, '10390000-0000-0000-0000-0000000000d5', 50000, 'PHP', 'reservation_credit', now());

create or replace function t1039(p_uid text, p_member int, p_source jsonb) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', p_uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    r := staff_book_member(('10390000-0000-0000-0000-0000000000d' || p_member)::uuid, '10390000-0000-0000-0000-0000000000c1', p_source);
    reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate); end;
end $$;
-- booked seats / credit covered / credit used / payments / checkouts / fee emails
create or replace function t1039_state(p_member int) returns text language sql as $$
  with m as (select ('10390000-0000-0000-0000-0000000000d' || p_member)::uuid as id)
  select concat_ws('/',
    (select count(*) from bookings b, m where b.member_id = m.id and b.status = 'booked'),
    (select coalesce(bool_or(b.reservation_credit_covered), false)::text from bookings b, m where b.member_id = m.id),
    (select coalesce(sum(c.used_cents), 0) from member_credits c, m where c.member_id = m.id),
    (select count(*) from payments p, m where p.member_id = m.id),
    (select count(*) from xendit_purchases x, m where x.member_id = m.id),
    (select count(*) from notifications n, m where n.member_id = m.id and n.template_key = 'free_reservation_due')) $$;

-- 1 and 2
select expect('1 covered: the desk books with no choice asked', t1039(:DESK, 1, '{"kind":"free_first"}') ->> 'ok', 'true');
select expect('1 one seat, covered, 500 used once, no payment, checkout or fee email', t1039_state(1), '1/true/50000/0/0/0');
select expect('1 the seat reads covered', (select free_seat_reservation_state_run(id) ->> 'state' from bookings where member_id = '10390000-0000-0000-0000-0000000000d1'), 'covered');
select expect('1 the credit is logged once', (select count(*)::text from audit_logs where action = 'reservation.credit_used' and studio_id = :S), '1');
select expect('2 a second try does not book', t1039(:DESK, 1, '{"kind":"free_first"}') ->> 'ok', 'false');
select expect('2 and takes nothing more', t1039_state(1), '1/true/50000/0/0/0');
-- 3
select expect('3 the owner override books with the credit too', t1039(:OWN, 2, '{"kind":"free_first_override"}') ->> 'ok', 'true');
select expect('3 once', t1039_state(2), '1/true/50000/0/0/0');
-- 4
select expect('4 no credit: the choice is required', t1039(:DESK, 3, '{"kind":"free_first"}') ->> 'reason', 'fee_choice_required');
select expect('4 too little credit: the choice is required', t1039(:DESK, 4, '{"kind":"free_first"}') ->> 'reason', 'fee_choice_required');
select expect('4 voided credit does not count', t1039(:DESK, 5, '{"kind":"free_first"}') ->> 'reason', 'fee_choice_required');
select expect('4 the override asks too', t1039(:OWN, 3, '{"kind":"free_first_override"}') ->> 'reason', 'fee_choice_required');
select expect('4 a refusal writes nothing', concat_ws(' ', t1039_state(3), t1039_state(4), t1039_state(5)), '0/false/0/0/0/0 0/false/0/0/0/0 0/false/0/0/0/0');
select expect('4 Due online books', t1039(:DESK, 3, '{"kind":"free_first","fee_choice":"due"}') ->> 'ok', 'true');
select expect('4 ...and asks for the fee', t1039_state(3), '1/false/0/0/0/1');
select expect('4 Waive books', t1039(:DESK, 4, '{"kind":"free_first","fee_choice":"waive"}') ->> 'ok', 'true');
select expect('4 ...and leaves the part credit alone', t1039_state(4), '1/false/0/0/0/0');
select expect('4 Pays at the studio books', t1039(:DESK, 5, '{"kind":"free_first","fee_choice":"studio"}') ->> 'ok', 'true');
select expect('4 ...and is marked so', (select reservation_pay_at_studio::text from bookings where member_id = '10390000-0000-0000-0000-0000000000d5'), 'true');
-- 5
select expect('5 a stranger is refused', t1039(:OUT, 6, '{"kind":"free_first"}') ->> 'err', 'PT403');
select expect('5 anon cannot call it', has_function_privilege('anon', 'staff_book_member(uuid,uuid,jsonb,text)', 'execute')::text, 'false');
