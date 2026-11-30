-- =============================================================================
-- Step 16: Decisions 90 (a), 118 (b), 123 (a), 35 (c), 75 (m), 49 (a).
-- UUID space: 1600
-- =============================================================================
\set ON_ERROR_STOP on
\set S   '''16000000-0000-0000-0000-000000000001'''
\set LOC '''16000000-0000-0000-0000-00000000000a'''
\set R1  '''16000000-0000-0000-0000-0000000000b1'''
\set R2  '''16000000-0000-0000-0000-0000000000b2'''
\set CT  '''16000000-0000-0000-0000-0000000000c1'''
\set IN  '''16000000-0000-0000-0000-0000000000d1'''
\set UO  '''16000000-0000-0000-0000-0000000000f1'''
\set UF  '''16000000-0000-0000-0000-0000000000f2'''
\set PK  '''16000000-0000-0000-0000-000000000201'''
\set INTRO '''16000000-0000-0000-0000-000000000202'''
\set UNL '''16000000-0000-0000-0000-000000000203'''
\set LIM '''16000000-0000-0000-0000-000000000204'''
\set DI  '''16000000-0000-0000-0000-000000000205'''

create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want::text,'null'), coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_txt(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_raises(label text, sql text, code text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL  %  expected %, nothing raised', label, code;
exception when others then
  if sqlstate = code then raise notice 'PASS  %  (got %)', label, code;
  else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if;
end $$;
grant execute on function expect_true(text, boolean), expect_num(text, bigint, bigint),
  expect_txt(text, text, text), expect_raises(text, text, text) to authenticated;

-- A class start N days from now at H o'clock Manila.
create or replace function t16_at(d int, h int) returns timestamptz language sql as $$
  select (date_trunc('day', now() at time zone 'Asia/Manila') + make_interval(days => d, hours => h))
           at time zone 'Asia/Manila' $$;

-- A friend signs the waiver when they set up their account (claim).
create or replace function t16_sign(b uuid) returns void language sql security definer set search_path = public as $$
  update members set waiver_signed_at = now() where id = (select member_id from bookings where id = b);
  update guest_passes set status = 'confirmed', waiver_signed_at = now() where guest_booking_id = b;
$$;
grant execute on function t16_sign(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------------
insert into studios (id, name, slug, timezone, currency, country, status)
values (:S, 'Step Sixteen', 'step16', 'Asia/Manila', 'PHP', 'PH', 'active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_reservation_fee_cents,
                             free_first_reservation_from, booking_cutoff_minutes, cancellation_cutoff_minutes,
                             suspension_enabled, finalise_attendance, guest_passes_enabled, flex_enabled,
                             free_first_seats_per_class)
values (:S, false, true, 50000, current_date - 30, 60, 720, true, true, true, true, 6);
insert into locations (id, studio_id, name, is_primary) values (:LOC, :S, 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  (:R1, :S, :LOC, 'Room 1', 6), (:R2, :S, :LOC, 'Room 2', 6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT, :S, 'Reformer', 50, 6);
insert into instructors (id, studio_id, display_name, status) values (:IN, :S, 'Ada Coach', 'active');
insert into auth.users (id, email, email_confirmed_at) values
  (:UO, '1600-owner@example.com', now()), (:UF, '1600-desk@example.com', now());
insert into profiles (id, email, full_name) values
  (:UO, '1600-owner@example.com', 'Olga Owner'), (:UF, '1600-desk@example.com', 'Fe Desk');
insert into studio_staff (studio_id, user_id, email, role) values
  (:S, :UO, '1600-owner@example.com', 'owner'), (:S, :UF, '1600-desk@example.com', 'front_desk');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, billing_interval, credits_per_period, visibility, status) values
  (:PK, :S, '10 Pack', 'class_pack', 900000, 'PHP', 10, 90, null, null, 'public', 'active'),
  (:INTRO, :S, 'Intro Offer', 'trial', 143900, 'PHP', 3, 14, null, null, 'public', 'active'),
  (:UNL, :S, 'Unlimited', 'recurring', 667500, 'PHP', null, null, 'month', null, 'public', 'active'),
  (:LIM, :S, '8 a month', 'recurring', 500000, 'PHP', null, null, 'month', 8, 'public', 'active'),
  (:DI, :S, 'Drop-in', 'drop_in', 105000, 'PHP', 1, 30, null, null, 'public', 'active');

-- Hosts with a login and a pack: H1..H9. H0 has a login and no plan.
insert into auth.users (id, email, email_confirmed_at)
select ('16000000-0000-0000-0000-0000000e00' || lpad(i::text, 2, '0'))::uuid, '1600-h' || i || '@example.com', now()
  from generate_series(0, 9) i;
insert into profiles (id, email, full_name)
select ('16000000-0000-0000-0000-0000000e00' || lpad(i::text, 2, '0'))::uuid, '1600-h' || i || '@example.com', 'Host ' || i
  from generate_series(0, 9) i;
insert into members (id, studio_id, user_id, first_name, last_name, email, status)
select ('16000000-0000-0000-0000-0000000a00' || lpad(i::text, 2, '0'))::uuid, :S,
       ('16000000-0000-0000-0000-0000000e00' || lpad(i::text, 2, '0'))::uuid,
       'Host' || i, 'H', '1600-h' || i || '@example.com', 'active'
  from generate_series(0, 9) i;
do $$
declare i int;
begin
  for i in 1..9 loop
    perform activate_purchase('16000000-0000-0000-0000-000000000001',
      ('16000000-0000-0000-0000-0000000a00' || lpad(i::text, 2, '0'))::uuid,
      '16000000-0000-0000-0000-000000000201', 900000, 'PHP');
  end loop;
end $$;

-- Classes three days out, one per host flow (no host books two at once).
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, instructor_id, name, starts_at, ends_at, capacity, status, staffing)
select ('16000000-0000-0000-0000-00000000c0' || lpad(i::text, 2, '0'))::uuid, '16000000-0000-0000-0000-000000000001',
       '16000000-0000-0000-0000-0000000000c1', '16000000-0000-0000-0000-0000000000b1', '16000000-0000-0000-0000-00000000000a',
       '16000000-0000-0000-0000-0000000000d1', 'Reformer Flow',
       t16_at(3 + i, 10), t16_at(3 + i, 10) + interval '50 minutes', 6, 'scheduled', 'assigned'
  from generate_series(1, 12) i;

-- =============================================================================
-- 1. Decision 90 (a): a friend is booked with the fee due online
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0001","role":"authenticated"}', false);
select set_config('t.f1', book_friend('16000000-0000-0000-0000-00000000c001', 'Fia', 'Friend', 'Fia.Friend@example.com', '09171234561')::text, false);
reset role;
select expect_true('the friend is booked', (current_setting('t.f1')::jsonb ->> 'ok')::boolean);
select set_config('t.fb1', current_setting('t.f1')::jsonb ->> 'booking_id', false);
select expect_true('the friend is a lead brought by the host',
  exists (select 1 from members m join bookings b on b.member_id = m.id
           where b.id = current_setting('t.fb1')::uuid and m.status = 'lead' and m.source = 'friend_of_member'
             and m.referred_by = '16000000-0000-0000-0000-0000000a0001'));
select expect_true('the seat is a free first class brought by the host',
  exists (select 1 from bookings b where b.id = current_setting('t.fb1')::uuid and b.status = 'booked'
            and b.payment_source = 'comp' and b.brought_by_member_id = '16000000-0000-0000-0000-0000000a0001')
  and exists (select 1 from guest_passes gp where gp.guest_booking_id = current_setting('t.fb1')::uuid and gp.host_member_id is null));
select expect_true('the host was booked into the class too',
  exists (select 1 from bookings where occurrence_id = '16000000-0000-0000-0000-00000000c001'
            and member_id = '16000000-0000-0000-0000-0000000a0001' and status = 'booked'));
select expect_txt('the fee is asked for (not yet paid)',
  free_seat_reservation_state_run(current_setting('t.fb1')::uuid) ->> 'state', 'not_asked');
select expect_true('the invite email carries the fee and returns to the fee checkout',
  exists (select 1 from notifications where template_key = 'friend_invite'
            and payload ->> 'claim_url' like '%/claim/%?next=/reserve/16000000-0000-0000-0000-00000000c001'
            and payload ->> 'fee_line' like '%₱500%'));
select expect_num('the due email is queued once', (select count(*) from notifications
  where template_key = 'free_reservation_due' and dedupe_key = 'free_reservation_due:' || current_setting('t.fb1')), 1);
select expect_true('audit friend.booked with both names',
  exists (select 1 from audit_logs where action = 'friend.booked' and entity_id = current_setting('t.fb1')::uuid
            and after ->> 'host_first' = 'Host1' and after ->> 'friend_first' = 'Fia'));
select expect_true('the Journey shows it on the host and on the friend',
  exists (select 1 from member_activity('16000000-0000-0000-0000-0000000a0001', current_date - 1, current_date + 30)
           where kind = 'friend_brought' and title like 'Brought Fia%')
  and exists (select 1 from member_activity((select member_id from bookings where id = current_setting('t.fb1')::uuid), current_date - 1, current_date + 30)
           where kind = 'friend_brought' and title like 'Invited by Host1%'));

-- Pays online, attends: the fee comes back as credit on the friend's account.
insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, provider, kind, description, paid_at)
select :S, member_id, id, 50000, 'PHP', 'succeeded', 'xendit', 'reservation_fee', 'Reservation fee', now()
  from bookings where id = current_setting('t.fb1')::uuid;
select expect_txt('paid online', free_seat_reservation_state_run(current_setting('t.fb1')::uuid) ->> 'state', 'paid');
update class_occurrences set starts_at = now() - interval '2 hours', ends_at = now() - interval '70 minutes'
 where id = '16000000-0000-0000-0000-00000000c001';
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select t16_sign(current_setting('t.fb1')::uuid);
select staff_mark_attended(current_setting('t.fb1')::uuid) as _;
reset role;
select expect_num('attended: one ₱500 reservation credit on the friend',
  (select sum(amount_cents) from member_credits where booking_id = current_setting('t.fb1')::uuid
     and reason = 'reservation_credit' and voided_at is null), 50000);

-- =============================================================================
-- 2. Pays at the studio (staff only), counts, never released, paid in either order
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0002","role":"authenticated"}', false);
select set_config('t.f2', book_friend('16000000-0000-0000-0000-00000000c002', 'Gio', 'Friend', 'gio.friend@example.com')::text, false);
select set_config('t.fb2', current_setting('t.f2')::jsonb ->> 'booking_id', false);
select expect_raises('a member cannot mark Pays at the studio',
  format('select set_free_fee_choice(%L, %L, null)', current_setting('t.fb2'), 'studio'), 'PT403');
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select set_free_fee_choice(current_setting('t.fb2')::uuid, 'studio', null) as _;
reset role;
select expect_txt('marked Pays at the studio', free_seat_reservation_state_run(current_setting('t.fb2')::uuid) ->> 'state', 'at_studio');
select expect_true('the seat is settled', free_seat_fee_settled_run(current_setting('t.fb2')::uuid));
update class_occurrences set flex = true, minimum_bookings = 2 where id = '16000000-0000-0000-0000-00000000c002';
select expect_num('it counts toward the flex minimum (host + friend)',
  occurrence_paid_count_run('16000000-0000-0000-0000-00000000c002'), 2);
select sweep_free_reservation_dues(t16_at(5, 10) - interval '11 hours') as _;
select expect_txt('never released at the reservation cut-off',
  (select status::text from bookings where id = current_setting('t.fb2')::uuid), 'booked');
-- Paid at studio, then attended.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select record_reservation_paid_at_studio(current_setting('t.fb2')::uuid, 'cash', null) as _;
reset role;
update class_occurrences set starts_at = now() - interval '3 hours', ends_at = now() - interval '130 minutes', flex = false
 where id = '16000000-0000-0000-0000-00000000c002';
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select t16_sign(current_setting('t.fb2')::uuid);
select staff_mark_attended(current_setting('t.fb2')::uuid) as _;
reset role;
select expect_num('paid at studio then attended: credit returned',
  (select sum(amount_cents) from member_credits where booking_id = current_setting('t.fb2')::uuid and voided_at is null), 50000);

-- Attended first, then paid at studio.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0003","role":"authenticated"}', false);
select set_config('t.fb3', book_friend('16000000-0000-0000-0000-00000000c003', 'Hana', 'Friend', 'hana.friend@example.com')::jsonb ->> 'booking_id', false);
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select set_free_fee_choice(current_setting('t.fb3')::uuid, 'studio', null) as _;
reset role;
update class_occurrences set starts_at = now() - interval '4 hours', ends_at = now() - interval '190 minutes'
 where id = '16000000-0000-0000-0000-00000000c003';
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select t16_sign(current_setting('t.fb3')::uuid);
select staff_mark_attended(current_setting('t.fb3')::uuid) as _;
select record_reservation_paid_at_studio(current_setting('t.fb3')::uuid, 'gcash', 'ref-1') as _;
reset role;
select expect_num('attended then paid at studio: credit returned',
  (select sum(amount_cents) from member_credits where booking_id = current_setting('t.fb3')::uuid and voided_at is null), 50000);

-- =============================================================================
-- 3. A friend no-show keeps the fee; an unsettled seat is released, host told
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0004","role":"authenticated"}', false);
select set_config('t.fb4', book_friend('16000000-0000-0000-0000-00000000c004', 'Ivy', 'Friend', 'ivy.friend@example.com')::jsonb ->> 'booking_id', false);
reset role;
insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, provider, kind, description, paid_at)
select :S, member_id, id, 50000, 'PHP', 'succeeded', 'xendit', 'reservation_fee', 'Reservation fee', now()
  from bookings where id = current_setting('t.fb4')::uuid;
update class_occurrences set starts_at = now() - interval '5 hours', ends_at = now() - interval '250 minutes'
 where id = '16000000-0000-0000-0000-00000000c004';
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select staff_mark_no_show(current_setting('t.fb4')::uuid) as _;
reset role;
select expect_num('a friend no-show keeps the fee (no credit)',
  (select count(*) from member_credits where booking_id = current_setting('t.fb4')::uuid), 0);

set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0005","role":"authenticated"}', false);
select set_config('t.fb5', book_friend('16000000-0000-0000-0000-00000000c005', 'Jo', 'Friend', 'jo.friend@example.com')::jsonb ->> 'booking_id', false);
reset role;
update notifications set status = 'sent', sent_at = now() - interval '1 day', created_at = now() - interval '1 day'
 where dedupe_key = 'free_reservation_due:' || current_setting('t.fb5');
select sweep_free_reservation_dues((select starts_at from class_occurrences where id = '16000000-0000-0000-0000-00000000c005') - interval '11 hours') as _;
select expect_txt('an unsettled friend seat is released at the reservation cut-off',
  (select status::text from bookings where id = current_setting('t.fb5')::uuid), 'cancelled');
select expect_true('the host is told',
  exists (select 1 from notifications where template_key = 'friend_released_host'
            and member_id = '16000000-0000-0000-0000-0000000a0005' and payload ->> 'friend_first_name' = 'Jo'));
select expect_num('never a strike', (select count(*) from member_infractions
  where booking_id = current_setting('t.fb5')::uuid), 0);
-- A released friend does not use up the host's one friend.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0005","role":"authenticated"}', false);
select expect_true('after a release the host can bring a friend again',
  (book_friend('16000000-0000-0000-0000-00000000c006', 'Kai', 'Friend', 'kai.friend@example.com') ->> 'ok')::boolean);
reset role;

-- =============================================================================
-- 4. Every refusal, in the database, with its sentence
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0001","role":"authenticated"}', false);
select expect_txt('one friend per host for life',
  book_friend('16000000-0000-0000-0000-00000000c007', 'Lea', 'Two', 'lea.two@example.com') ->> 'reason', 'already_brought');
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0000","role":"authenticated"}', false);
select expect_txt('a host with no pack or membership cannot bring a friend',
  book_friend('16000000-0000-0000-0000-00000000c007', 'Lea', 'Two', 'lea.two@example.com') ->> 'reason', 'host_not_eligible');
reset role;
-- An existing active member.
insert into members (id, studio_id, first_name, last_name, email, status)
values ('16000000-0000-0000-0000-0000000a0f01', :S, 'Max', 'Member', 'max.member@example.com', 'active');
-- A lead already booked at the same time (Room 2) and a lead already in the class.
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, name, starts_at, ends_at, capacity, status)
select '16000000-0000-0000-0000-00000000c0f1', :S, :CT, :R2, :LOC, 'Barre', starts_at, ends_at, 6, 'scheduled'
  from class_occurrences where id = '16000000-0000-0000-0000-00000000c007';
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('16000000-0000-0000-0000-0000000a0f02', :S, 'Ola', 'Lead', 'ola.lead@example.com', 'lead'),
  ('16000000-0000-0000-0000-0000000a0f03', :S, 'Pia', 'Lead', 'pia.lead@example.com', 'lead');
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:S, '16000000-0000-0000-0000-00000000c0f1', '16000000-0000-0000-0000-0000000a0f02', 'booked', 'drop_in'),
  (:S, '16000000-0000-0000-0000-00000000c007', '16000000-0000-0000-0000-0000000a0f03', 'booked', 'drop_in');
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0006","role":"authenticated"}', false);
select expect_txt('an existing member: "has already had their free class"',
  book_friend('16000000-0000-0000-0000-00000000c007', 'Max', 'M', 'MAX.member@example.com') ->> 'message',
  'Max has already had their free class at Step Sixteen. They can book from their own account.');
select expect_txt('already booked at that time',
  book_friend('16000000-0000-0000-0000-00000000c007', 'Ola', 'L', 'ola.lead@example.com') ->> 'message',
  'Ola is already booked at that time.');
select expect_txt('already in this class',
  book_friend('16000000-0000-0000-0000-00000000c007', 'Pia', 'L', 'pia.lead@example.com') ->> 'message',
  'Pia is already in this class.');
reset role;
update class_occurrences set capacity = 3 where id = '16000000-0000-0000-0000-00000000c008';
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:S, '16000000-0000-0000-0000-00000000c008', '16000000-0000-0000-0000-0000000a0f01', 'booked', 'drop_in'),
  (:S, '16000000-0000-0000-0000-00000000c008', '16000000-0000-0000-0000-0000000a0f02', 'booked', 'drop_in');
update class_occurrences set booked_count = 2 where id = '16000000-0000-0000-0000-00000000c008';
update class_occurrences set starts_at = now() + interval '30 minutes', ends_at = now() + interval '80 minutes'
 where id = '16000000-0000-0000-0000-00000000c009';
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0006","role":"authenticated"}', false);
select expect_txt('fewer than two seats left',
  book_friend('16000000-0000-0000-0000-00000000c008', 'Quinn', 'Q', 'quinn@example.com') ->> 'reason', 'two_seats');
select expect_txt('past the booking cut-off',
  book_friend('16000000-0000-0000-0000-00000000c009', 'Quinn', 'Q', 'quinn@example.com') ->> 'reason', 'past_cutoff');
reset role;
update studio_settings set free_first_seats_per_class = 1 where studio_id = :S;
insert into members (id, studio_id, first_name, last_name, email, status)
values ('16000000-0000-0000-0000-0000000a0f04', :S, 'Rae', 'Free', 'rae.free@example.com', 'lead');
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source)
values ('16000000-0000-0000-0000-0000000bf004', :S, '16000000-0000-0000-0000-00000000c010', '16000000-0000-0000-0000-0000000a0f04', 'booked', 'comp');
insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, guest_booking_id, status)
values (:S, null, '16000000-0000-0000-0000-0000000a0f04', 'rae.free@example.com', '16000000-0000-0000-0000-00000000c010',
        '16000000-0000-0000-0000-0000000bf004', 'invited');
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0006","role":"authenticated"}', false);
select expect_txt('over the free seats cap',
  book_friend('16000000-0000-0000-0000-00000000c010', 'Sam', 'S', 'sam@example.com') ->> 'reason', 'free_seats_full');
reset role;
update studio_settings set free_first_seats_per_class = 6 where studio_id = :S;
select expect_num('no refusal wrote a member or a booking',
  (select count(*) from members where email in ('lea.two@example.com', 'quinn@example.com', 'sam@example.com')), 0);

-- The host cancelling cancels the friend's seat, on time, and does not use the friend up.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0007","role":"authenticated"}', false);
select set_config('t.fb7', book_friend('16000000-0000-0000-0000-00000000c011', 'Tia', 'Friend', 'tia.friend@example.com')::jsonb ->> 'booking_id', false);
select cancel_booking((select id from bookings where occurrence_id = '16000000-0000-0000-0000-00000000c011'
                         and member_id = '16000000-0000-0000-0000-0000000a0007' and status = 'booked')) as _;
reset role;
select expect_txt('the host cancelled: the friend''s seat is cancelled on time',
  (select status::text from bookings where id = current_setting('t.fb7')::uuid), 'cancelled');
select expect_true('the friend is told',
  exists (select 1 from notifications where template_key = 'friend_seat_cancelled'
            and dedupe_key = 'friend_seat_cancelled:' || current_setting('t.fb7')));
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000e0007","role":"authenticated"}', false);
select expect_true('a host-cancelled friend does not use the friend up',
  (book_friend('16000000-0000-0000-0000-00000000c012', 'Uma', 'Friend', 'uma.friend@example.com') ->> 'ok')::boolean);
reset role;

-- =============================================================================
-- 5. Decision 118 (b): a /buy purchase attaches at once when it safely can
-- =============================================================================
insert into auth.users (id, email, email_confirmed_at) values
  ('16000000-0000-0000-0000-0000000e0b01', 'ana.buyer@gmail.com', now()),
  ('16000000-0000-0000-0000-0000000e0b02', 'ben.buyer@example.com', now()),
  ('16000000-0000-0000-0000-0000000e0b03', 'cy.buyer@example.com', null),
  ('16000000-0000-0000-0000-0000000e0b04', 'dee.buyer@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like '16000000-0000-0000-0000-0000000e0b0%';
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('16000000-0000-0000-0000-0000000a0b01', :S, '16000000-0000-0000-0000-0000000e0b01', 'Ana', 'Buyer', 'ana.buyer@gmail.com', 'lead'),
  ('16000000-0000-0000-0000-0000000a0b02', :S, '16000000-0000-0000-0000-0000000e0b02', 'Ben', 'Buyer', 'ben.buyer@example.com', 'lead'),
  ('16000000-0000-0000-0000-0000000a0b03', :S, '16000000-0000-0000-0000-0000000e0b03', 'Cy', 'Buyer', 'cy.buyer@example.com', 'lead'),
  ('16000000-0000-0000-0000-0000000a0b04', :S, '16000000-0000-0000-0000-0000000e0b04', 'Dee', 'Buyer', 'dee.buyer@example.com', 'active');
-- Dee has had the intro offer.
select activate_purchase(:S, '16000000-0000-0000-0000-0000000a0b04', :INTRO, 143900, 'PHP') as _;
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, buyer_email, buyer_name, buyer_phone) values
  ('16000000-0000-0000-0000-0000000ab001', :S, null, :PK,    900000, 'PHP', 'a.na.buyer+x@gmail.com', 'Ana', '+639170000001'),
  ('16000000-0000-0000-0000-0000000ab002', :S, null, :INTRO, 143900, 'PHP', 'ben.buyer@example.com', 'Ben', '+639170000002'),
  ('16000000-0000-0000-0000-0000000ab003', :S, null, :INTRO, 143900, 'PHP', 'dee.buyer@example.com', 'Dee', '+639170000003'),
  ('16000000-0000-0000-0000-0000000ab004', :S, null, :PK,    900000, 'PHP', 'cy.buyer@example.com', 'Cy', '+639170000004'),
  ('16000000-0000-0000-0000-0000000ab005', :S, null, :PK,    900000, 'PHP', 'nobody@example.com', 'Nob', '+639170000005');
select xendit_activate_success_internal('16000000-0000-0000-0000-0000000ab001', 'py-1') as _;
select xendit_activate_success_internal('16000000-0000-0000-0000-0000000ab002', 'py-2') as _;
select xendit_activate_success_internal('16000000-0000-0000-0000-0000000ab003', 'py-3') as _;
select xendit_activate_success_internal('16000000-0000-0000-0000-0000000ab004', 'py-4') as _;
select xendit_activate_success_internal('16000000-0000-0000-0000-0000000ab005', 'py-5') as _;
select expect_txt('a verified single match (Gmail dots and plus-tag) attaches at once',
  (select guest_status from xendit_purchases where id = '16000000-0000-0000-0000-0000000ab001'), 'claimed');
select expect_true('and the plan is in that member''s account',
  exists (select 1 from memberships where member_id = '16000000-0000-0000-0000-0000000a0b01' and plan_id = :PK));
select expect_num('plan_in_account once', (select count(*) from notifications
  where template_key = 'plan_in_account' and member_id = '16000000-0000-0000-0000-0000000a0b01'), 1);
select expect_txt('an eligible intro offer attaches at once',
  (select guest_status from xendit_purchases where id = '16000000-0000-0000-0000-0000000ab002'), 'claimed');
select expect_num('with plan_in_account once', (select count(*) from notifications
  where template_key = 'plan_in_account' and member_id = '16000000-0000-0000-0000-0000000a0b02'), 1);
select expect_txt('an intro offer the member has had goes to the refund path',
  (select guest_status from xendit_purchases where id = '16000000-0000-0000-0000-0000000ab003'), 'refund_pending');
select expect_txt('an unverified login keeps "Waiting for account"',
  (select guest_status from xendit_purchases where id = '16000000-0000-0000-0000-0000000ab004'), 'held');
select expect_txt('no match keeps "Waiting for account"',
  (select guest_status from xendit_purchases where id = '16000000-0000-0000-0000-0000000ab005'), 'held');
-- Two verified logins on one normalised email: kept waiting.
insert into auth.users (id, email, email_confirmed_at) values
  ('16000000-0000-0000-0000-0000000e0b05', 'twin@gmail.com', now()),
  ('16000000-0000-0000-0000-0000000e0b06', 't.win@gmail.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text in ('16000000-0000-0000-0000-0000000e0b05','16000000-0000-0000-0000-0000000e0b06');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('16000000-0000-0000-0000-0000000a0b05', :S, '16000000-0000-0000-0000-0000000e0b05', 'Tw', 'In', 'twin@gmail.com', 'lead'),
  ('16000000-0000-0000-0000-0000000a0b06', :S, '16000000-0000-0000-0000-0000000e0b06', 'Tw', 'Two', 't.win@gmail.com', 'lead');
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, buyer_email, buyer_name, buyer_phone)
values ('16000000-0000-0000-0000-0000000ab006', :S, null, :PK, 900000, 'PHP', 'twin@gmail.com', 'Tw', '+639170000006');
select xendit_activate_success_internal('16000000-0000-0000-0000-0000000ab006', 'py-6') as _;
select expect_txt('more than one match keeps "Waiting for account"',
  (select guest_status from xendit_purchases where id = '16000000-0000-0000-0000-0000000ab006'), 'held');
-- The log-in hint on /buy: preview says whether the email has an account, never blocks.
insert into studio_payment_providers (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256, key_last4, test_mode)
values (:S, 'xendit', 'v1.x', 'v1.y', 'abc', '1234', true);
set role anon;
select expect_true('the preview says an existing email has an account',
  (select account_exists from plan_buy_begin(:S, :PK, null, 'Ben.Buyer@example.com', null, null, true)));
select expect_true('and a new email has not, and the preview still prices the plan',
  (select account_exists = false and amount_cents = 900000 from plan_buy_begin(:S, :PK, null, 'brand.new@example.com', null, null, true)));
reset role;
-- Staff attach a waiting purchase to a member who used a different email.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select expect_raises('front desk cannot attach a purchase',
  $q$select staff_attach_guest_purchase('16000000-0000-0000-0000-0000000ab005', '16000000-0000-0000-0000-0000000a0b02')$q$, 'PT403');
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select set_config('t.att', staff_attach_guest_purchase('16000000-0000-0000-0000-0000000ab005', '16000000-0000-0000-0000-0000000a0b02')::text, false);
reset role;
select expect_true('the owner attaches it', (current_setting('t.att')::jsonb ->> 'claimed')::boolean);
select expect_txt('it is claimed by that member',
  (select claimed_member_id::text from xendit_purchases where id = '16000000-0000-0000-0000-0000000ab005'),
  '16000000-0000-0000-0000-0000000a0b02');
select expect_true('and audited', exists (select 1 from audit_logs where action = 'plan.guest_attached_by_staff'
  and entity_id = '16000000-0000-0000-0000-0000000ab005'));

-- =============================================================================
-- 6. Decision 123 (a): the cache stays readable; cron spread; alarm minutes
-- =============================================================================
update class_occurrences set name = 'Reformer Flow' where id = '16000000-0000-0000-0000-00000000c012';
delete from public_schedule_dirty;
select public_schedule('step16', null) as _;
update class_occurrences set capacity = 5 where id = '16000000-0000-0000-0000-00000000c012';
select expect_num('a class change leaves the copy readable', (select count(*) from public_schedule_cache where slug = 'step16'), 1);
select expect_true('and marks the studio', exists (select 1 from public_schedule_dirty where slug = 'step16'));
select rebuild_dirty_public_schedules() as _;
select expect_true('one 10-second tick swaps in the new copy',
  exists (select 1 from public_schedule_cache c, jsonb_array_elements(c.payload -> 'classes') x
           where c.slug = 'step16' and (x ->> 'capacity')::int = 5));
select expect_true('the alarm runs at :07, :22, :37 and :52',
  exists (select 1 from cron.job where jobname = 'studiior-public-schedule-alarm' and schedule = '7,22,37,52 * * * *'));
select expect_true('the warm job and the 10-second rebuild keep their schedules',
  exists (select 1 from cron.job where jobname = 'studiior-public-schedule-warm' and schedule = '*/4 * * * *')
  and exists (select 1 from cron.job where jobname = 'studiior-public-schedule-dirty' and schedule = '10 seconds'));
select expect_num('no minute of any hour has more than 3 job starts', (
  with j as (select schedule from cron.job where schedule !~ 'second'),
       mm as (select generate_series(0, 59) m), hh as (select generate_series(0, 23) h)
  select max(n) from (
    select h, m, count(*) n from hh, mm, j
     where (split_part(schedule, ' ', 2) = '*' or split_part(schedule, ' ', 2)::int = h)
       and (case
            when split_part(schedule, ' ', 1) = '*' then true
            when split_part(schedule, ' ', 1) ~ '^\d+-\d+/\d+$'
              then m >= split_part(split_part(schedule, ' ', 1), '-', 1)::int
               and (m - split_part(split_part(schedule, ' ', 1), '-', 1)::int)
                   % split_part(split_part(schedule, ' ', 1), '/', 2)::int = 0
            when split_part(schedule, ' ', 1) ~ '^\*/\d+$'
              then m % split_part(split_part(schedule, ' ', 1), '/', 2)::int = 0
            else m = any (string_to_array(split_part(schedule, ' ', 1), ',')::int[]) end)
     group by h, m) x), 3);

-- =============================================================================
-- 7. Decision 35 (c): a no-show costs the same whenever it is marked
-- =============================================================================
-- Two past classes, finalised by the sweep: PA (reconciled) and PB (swept).
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, instructor_id, name, starts_at, ends_at, capacity, status, staffing, committed_at) values
  ('16000000-0000-0000-0000-00000000ca01', :S, :CT, :R1, :LOC, :IN, 'Past A', t16_at(-3, 9), t16_at(-3, 9) + interval '50 minutes', 12, 'scheduled', 'assigned', t16_at(-3, 9)),
  ('16000000-0000-0000-0000-00000000cb01', :S, :CT, :R2, :LOC, :IN, 'Past B', t16_at(-3, 11), t16_at(-3, 11) + interval '50 minutes', 12, 'scheduled', 'assigned', t16_at(-3, 11));
-- Seven members, one per payment source, each with a booking in A and in B.
insert into members (id, studio_id, first_name, last_name, email, status)
select ('16000000-0000-0000-0000-0000000a0d0' || i)::uuid, :S, 'Src' || i, 'S', '1600-src' || i || '@example.com', 'active'
  from generate_series(1, 7) i;
update members set waiver_signed_at = now() where id::text like '16000000-0000-0000-0000-0000000a0d0%';
select activate_purchase(:S, '16000000-0000-0000-0000-0000000a0d02', :PK, 900000, 'PHP') as _;
select activate_purchase(:S, '16000000-0000-0000-0000-0000000a0d03', :INTRO, 143900, 'PHP') as _;
select activate_purchase(:S, '16000000-0000-0000-0000-0000000a0d04', :LIM, 500000, 'PHP') as _;
select activate_purchase(:S, '16000000-0000-0000-0000-0000000a0d05', :UNL, 667500, 'PHP') as _;
-- 1 free first with fee paid, 2 pack, 3 intro, 4 limited, 5 unlimited, 6 paid drop-in, 7 comp.
do $$
declare i int; occ uuid; b uuid; src payment_source; ms uuid; pfx text;
begin
  for i in 1..7 loop
    foreach pfx in array array['ca', 'cb'] loop
      occ := ('16000000-0000-0000-0000-00000000' || pfx || '01')::uuid;
      src := case i when 1 then 'comp' when 2 then 'class_pack' when 3 then 'class_pack' when 4 then 'membership'
                    when 5 then 'membership' when 6 then 'drop_in' else 'comp' end;
      select id into ms from memberships where member_id = ('16000000-0000-0000-0000-0000000a0d0' || i)::uuid limit 1;
      insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, membership_id)
      values ('16000000-0000-0000-0000-000000000001', occ, ('16000000-0000-0000-0000-0000000a0d0' || i)::uuid, 'booked', src, ms)
      returning id into b;
      if ms is not null and i in (2, 3, 4) then
        insert into credit_ledger (studio_id, member_id, membership_id, delta, reason, booking_id, balance_after)
        values ('16000000-0000-0000-0000-000000000001', ('16000000-0000-0000-0000-0000000a0d0' || i)::uuid, ms, -1, 'booking', b, 0);
      end if;
      if i = 1 then
        insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, guest_booking_id, status)
        values ('16000000-0000-0000-0000-000000000001', null, ('16000000-0000-0000-0000-0000000a0d0' || i)::uuid,
                case pfx when 'ca' then '1600-src1@example.com' else '1600-src1b@example.com' end, occ, b, 'confirmed');
      end if;
      if i in (1, 6) then
        insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, provider, kind, description, paid_at)
        values ('16000000-0000-0000-0000-000000000001', ('16000000-0000-0000-0000-0000000a0d0' || i)::uuid, b,
                case i when 1 then 50000 else 105000 end, 'PHP', 'succeeded', 'xendit',
                case i when 1 then 'reservation_fee' else 'plan' end, 'x', now());
      end if;
      perform set_config('t.' || pfx || i, b::text, false);
    end loop;
  end loop;
end $$;
-- The class pay line sits in a CLOSED period; it must never move.
insert into pay_periods (id, studio_id, starts_on, ends_on, status, closed_at)
values ('16000000-0000-0000-0000-0000000aaa01', :S, current_date - 10, current_date - 1, 'open', null);
insert into instructor_pay_records (studio_id, instructor_id, period_id, type, occurrence_id, amount_cents, currency, basis, confirmed_at, confirm_method)
values (:S, :IN, '16000000-0000-0000-0000-0000000aaa01', 'class', '16000000-0000-0000-0000-00000000ca01', 105000, 'PHP',
        jsonb_build_object('heads_paid', 7, 'finalised_at', now()), now(), 'auto');
update pay_periods set status = 'closed', closed_at = now() where id = '16000000-0000-0000-0000-0000000aaa01';
create temp table t16_pay as
  select amount_cents, basis from instructor_pay_records where occurrence_id = '16000000-0000-0000-0000-00000000ca01';

-- Everyone in A is checked in; everyone in B is not. Then the sweep finalises both.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select staff_mark_attended(current_setting('t.ca' || i)::uuid) from generate_series(1, 7) i;
reset role;
select finalise_attendance_sweep() as _;
select expect_num('the sweep set every B booking to no-show',
  (select count(*) from bookings where occurrence_id = '16000000-0000-0000-0000-00000000cb01' and status = 'no_show'), 7);
select expect_num('A was finalised as attended',
  (select count(*) from bookings where occurrence_id = '16000000-0000-0000-0000-00000000ca01' and status = 'attended'), 7);
select expect_num('the free first seat in A had its fee returned as credit',
  (select count(*) from member_credits where booking_id = current_setting('t.ca1')::uuid and voided_at is null), 1);

-- Snapshot each member's money state, then reconcile A to no-show.
create temp table t16_before as
  select m.id as member_id,
         (select count(*) from credit_ledger cl where cl.member_id = m.id) as ledger_rows,
         (select coalesce(sum(credits_remaining), 0) from memberships ms where ms.member_id = m.id) as credits,
         (select count(*) from payments p where p.member_id = m.id and p.status = 'succeeded') as paid
    from members m where m.id::text like '16000000-0000-0000-0000-0000000a0d0%';

set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f2","role":"authenticated"}', false);
select expect_raises('front desk cannot turn an attended booking into a no-show',
  format('select staff_mark_no_show(%L, %L)', current_setting('t.ca2'), 'x'), 'PT409');
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select expect_raises('a manager must give a reason',
  format('select staff_mark_no_show(%L)', current_setting('t.ca2')), 'PT400');
select set_config('t.rc1', staff_mark_no_show(current_setting('t.ca1')::uuid, 'Reconciliation: not in the room')::text, false);
select staff_mark_no_show(current_setting('t.ca' || i)::uuid, 'Reconciliation') from generate_series(2, 7) i;
reset role;

select expect_num('every A booking is now a no-show',
  (select count(*) from bookings where occurrence_id = '16000000-0000-0000-0000-00000000ca01' and status = 'no_show'), 7);
select expect_txt('the returned reservation credit was unused, so it is voided',
  current_setting('t.rc1')::jsonb ->> 'credit', 'voided');
select expect_num('free first: the fee is kept, no live credit (same as the sweep)',
  (select count(*) from member_credits where booking_id in (current_setting('t.ca1')::uuid, current_setting('t.cb1')::uuid)
     and voided_at is null), 0);
select expect_true('pack, intro, limited, unlimited: no credit returned and none consumed again; drop-in payment kept',
  not exists (select 1 from t16_before b
               where b.ledger_rows <> (select count(*) from credit_ledger cl where cl.member_id = b.member_id)
                  or b.credits <> (select coalesce(sum(credits_remaining), 0) from memberships ms where ms.member_id = b.member_id)
                  or b.paid <> (select count(*) from payments p where p.member_id = b.member_id and p.status = 'succeeded')));
select expect_true('each source: the reconciled no-show has the same strike as the swept one',
  not exists (select 1 from generate_series(1, 7) i
               where (select count(*) from member_infractions where booking_id = current_setting('t.ca' || i)::uuid and status = 'active')
                  <> (select count(*) from member_infractions where booking_id = current_setting('t.cb' || i)::uuid and status = 'active')));
select expect_num('and the strike is there', (select count(*) from member_infractions
  where booking_id = current_setting('t.ca2')::uuid and status = 'active'), 1);
select expect_num('the check-in went with the correction',
  (select count(*) from check_ins where occurrence_id = '16000000-0000-0000-0000-00000000ca01'), 0);
select expect_true('the coach''s pay line is identical (heads under 75 (l))',
  exists (select 1 from instructor_pay_records r, t16_pay t
           where r.occurrence_id = '16000000-0000-0000-0000-00000000ca01' and r.amount_cents = t.amount_cents and r.basis = t.basis));
select expect_txt('the closed period stays closed',
  (select status::text from pay_periods where id = '16000000-0000-0000-0000-0000000aaa01'), 'closed');
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select expect_true('and the correction is on its history',
  exists (select 1 from pay_period_history('16000000-0000-0000-0000-0000000aaa01')
           where line like 'Attendance corrected after close: Src2 S, Past A %, attended to no-show, Reconciliation, Olga'));
reset role;

-- Mark attended reverses it: credit back, strike voided, consumed credit stays consumed.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select staff_mark_attended(current_setting('t.ca1')::uuid, 'Was there after all') as _;
select staff_mark_attended(current_setting('t.ca2')::uuid, 'Was there after all') as _;
reset role;
select expect_num('the free first credit is back',
  (select count(*) from member_credits where booking_id = current_setting('t.ca1')::uuid and voided_at is null), 1);
select expect_num('the strike is voided',
  (select count(*) from member_infractions where booking_id = current_setting('t.ca2')::uuid and status = 'active'), 0);
select expect_true('the pack credit stays consumed',
  (select ledger_rows from t16_before where member_id = '16000000-0000-0000-0000-0000000a0d02')
    = (select count(*) from credit_ledger where member_id = '16000000-0000-0000-0000-0000000a0d02'));
select expect_true('the pay line is still identical',
  exists (select 1 from instructor_pay_records r, t16_pay t
           where r.occurrence_id = '16000000-0000-0000-0000-00000000ca01' and r.amount_cents = t.amount_cents and r.basis = t.basis));

-- A returned credit that was already spent: nothing is clawed back.
update member_credits set used_cents = amount_cents where booking_id = current_setting('t.ca1')::uuid and voided_at is null;
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select expect_txt('a spent credit: "Credit already used", nothing clawed back',
  staff_mark_no_show(current_setting('t.ca1')::uuid, 'Reconciliation again') ->> 'credit', 'already_used');
reset role;
select expect_num('the spent credit is not voided',
  (select count(*) from member_credits where booking_id = current_setting('t.ca1')::uuid and voided_at is null), 1);

-- =============================================================================
-- 8. Decision 75 (m): a class pay line carries its occurrence for the roster link
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select expect_txt('a class line carries its occurrence',
  (select l ->> 'occurrence_id' from jsonb_array_elements(pay_statement('16000000-0000-0000-0000-0000000000d1',
     '16000000-0000-0000-0000-0000000aaa01') -> 'lines') l where l ->> 'type' = 'class' limit 1),
  '16000000-0000-0000-0000-00000000ca01');
reset role;

-- =============================================================================
-- 9. Decision 49 (a): "Expiring" means the last 3 days
-- =============================================================================
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('16000000-0000-0000-0000-0000000a0e01', :S, 'New', 'Intro', '1600-new@example.com', 'active'),
  ('16000000-0000-0000-0000-0000000a0e02', :S, 'Old', 'Intro', '1600-old@example.com', 'active');
select activate_purchase(:S, '16000000-0000-0000-0000-0000000a0e01', :INTRO, 143900, 'PHP') as _;
select activate_purchase(:S, '16000000-0000-0000-0000-0000000a0e02', :INTRO, 143900, 'PHP') as _;
update memberships set expires_on = current_date + 2 where member_id = '16000000-0000-0000-0000-0000000a0e02';
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"16000000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select expect_txt('a new 14-day intro offer is not "Expiring"',
  (select plan_state from member_plan_overview(:S) where id = '16000000-0000-0000-0000-0000000a0e01'), 'on_plan');
select expect_txt('in its last 3 days it is',
  (select plan_state from member_plan_overview(:S) where id = '16000000-0000-0000-0000-0000000a0e02'), 'expiring');
reset role;

-- =============================================================================
-- 10. Anon stays fifteen
-- =============================================================================
select expect_num('anon surface is exactly fifteen',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't16\_%'), 15);

select 'step16_test: ALL PASSED' as result;
