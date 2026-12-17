-- =============================================================================
-- Decision 90 (b): one friend per active paid package. Migration 410.
-- UUID space: 90b0
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin
  if coalesce(actual, false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text, 'null'); end if;
end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text, 'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text, 'null'); end if;
end $$;
create or replace function expect_txt(label text, actual text, want text) returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual, 'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want, 'null'), coalesce(actual, 'null'); end if;
end $$;

\set S '''90b00000-0000-0000-0000-000000000001'''
insert into studios (id, name, slug, timezone, currency, country, status)
values (:S, 'Ninety B', 'n90b', 'Asia/Manila', 'PHP', 'PH', 'active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_reservation_fee_cents,
  free_first_reservation_from, booking_cutoff_minutes, cancellation_cutoff_minutes, guest_passes_enabled,
  booking_window_days, late_cancel_consumes_credit)
values (:S, false, true, 50000, current_date - 30, 60, 720, true, 200, true);
insert into locations (id, studio_id, name, is_primary) values ('90b00000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity)
values ('90b00000-0000-0000-0000-0000000000b1', :S, '90b00000-0000-0000-0000-00000000000a', 'Room 1', 8);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity)
values ('90b00000-0000-0000-0000-0000000000c1', :S, 'Reformer', 50, 8);
insert into instructors (id, studio_id, display_name, status) values ('90b00000-0000-0000-0000-0000000000d1', :S, 'Ada Coach', 'active');
insert into auth.users (id, email, email_confirmed_at) values ('90b00000-0000-0000-0000-0000000000f1', 'owner@90b.example', now()),
  ('90b00000-0000-0000-0000-0000000000f2', 'desk@90b.example', now()), ('90b00000-0000-0000-0000-0000000000f3', 'coach@90b.example', now());
insert into profiles (id, email, full_name) values ('90b00000-0000-0000-0000-0000000000f1', 'owner@90b.example', 'Olga Owner'),
  ('90b00000-0000-0000-0000-0000000000f2', 'desk@90b.example', 'Fe Desk'), ('90b00000-0000-0000-0000-0000000000f3', 'coach@90b.example', 'Co Coach')
  on conflict (id) do nothing;
insert into studio_staff (studio_id, user_id, email, role) values (:S, '90b00000-0000-0000-0000-0000000000f1', 'owner@90b.example', 'owner'),
  (:S, '90b00000-0000-0000-0000-0000000000f2', 'desk@90b.example', 'front_desk'), (:S, '90b00000-0000-0000-0000-0000000000f3', 'coach@90b.example', 'instructor');

create table t90_plans (k text primary key, id uuid not null default gen_random_uuid());
insert into t90_plans (k) values ('five'), ('ten'), ('flash'), ('eight'), ('founding'), ('dropin'), ('intro'), ('team'),
  ('tryout'), ('prize'), ('private'), ('group'), ('introset');
create or replace function pl(text) returns uuid language sql as $$ select id from t90_plans where k = $1 $$;
insert into private_session_types (id, studio_id, name, price_cents, people, duration_min, coach_pay_cents)
values ('90b00000-0000-0000-0000-0000000000a1', :S, 'Solo', 220000, 1, 50, 100000);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, billing_interval, credits_per_period, private_pack, private_session_type_id, restrictions, visibility, status) values
  (pl('five'),     :S, '5-Class Pack', 'class_pack', 475000, 'PHP', 5, 30, null, null, false, null, '{}', 'public', 'active'),
  (pl('ten'),      :S, '10-Class Pack', 'class_pack', 850000, 'PHP', 10, 60, null, null, false, null, '{}', 'public', 'active'),
  (pl('flash'),    :S, '6 Classes for the Price of 5', 'class_pack', 475000, 'PHP', 6, 30, null, null, false, null, '{}', 'public', 'active'),
  (pl('eight'),    :S, '8 Classes Monthly', 'recurring', 600000, 'PHP', null, null, 'month', 8, false, null, '{}', 'public', 'active'),
  (pl('founding'), :S, 'Founding Unlimited (Limited to the first 20 founding members only)', 'recurring', 890000, 'PHP', null, null, 'month', null, false, null, '{}', 'public', 'active'),
  (pl('dropin'),   :S, 'Single Drop-in', 'drop_in', 105000, 'PHP', 1, 30, null, null, false, null, '{}', 'public', 'active'),
  (pl('intro'),    :S, 'Intro Offer', 'trial', 179900, 'PHP', 3, 14, null, null, false, null, '{}', 'public', 'active'),
  (pl('team'),     :S, 'Complimentary Team', 'recurring', 0, 'PHP', null, null, 'month', null, false, null, '{}', 'staff_only', 'active'),
  (pl('tryout'),   :S, 'Creator tryout', 'class_pack', 10000, 'PHP', 1, 30, null, null, false, null, '{"creator_campaign_id":"90b00000-0000-0000-0000-00000000cc01"}', 'hidden', 'active'),
  (pl('prize'),    :S, 'Creator prize', 'class_pack', 10000, 'PHP', 10, null, null, null, false, null, '{"prize":true}', 'hidden', 'active'),
  (pl('private'),  :S, 'Private 5', 'class_pack', 1050000, 'PHP', 5, 30, null, null, true, '90b00000-0000-0000-0000-0000000000a1', '{}', 'public', 'active'),
  (pl('introset'), :S, 'Starter Pack', 'class_pack', 179900, 'PHP', 3, 30, null, null, false, null, '{}', 'public', 'active');

create or replace function t90_as(uid uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role;
  exception when others then reset role; r := jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
  return r;
end $$;
-- A host with a login. The member id is the login id.
create or replace function t90_host(n text) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, email_confirmed_at) values (v, n || '@90b.example', now());
  insert into profiles (id, email, full_name) values (v, n || '@90b.example', n) on conflict (id) do nothing;
  insert into members (id, studio_id, user_id, first_name, last_name, email, status)
  values (v, '90b00000-0000-0000-0000-000000000001', v, initcap(n), 'Host', n || '@90b.example', 'active');
  return v;
end $$;
-- A membership row straight in: the rule reads the row, whoever sold it.
create or replace function t90_buy(m uuid, k text, p_days int default 30) returns uuid language plpgsql as $$
declare v uuid; p membership_plans%rowtype;
begin
  select * into p from membership_plans where id = pl(k);
  insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on,
                           credits_remaining, current_period_start, current_period_end, complimentary, created_at)
  values (p.studio_id, m, p.id, 'active', p.price_cents, 'PHP', current_date - 5,
          case when p.type <> 'recurring' then current_date + p_days end,
          coalesce(p.credits, p.credits_per_period), now() - interval '5 days',
          case when p.type = 'recurring' then now() + make_interval(days => p_days) end, p.price_cents = 0, now() - interval '5 days')
  returning id into v;
  return v;
end $$;
-- A new class, each on its own day.
create sequence t90_day start 3;
create or replace function t90_class() returns uuid language plpgsql as $$
declare v uuid; t timestamptz := (date_trunc('day', now() at time zone 'Asia/Manila') + make_interval(days => nextval('t90_day')::int, hours => 10)) at time zone 'Asia/Manila';
begin
  insert into class_occurrences (studio_id, class_type_id, room_id, location_id, instructor_id, name, starts_at, ends_at, capacity, status, staffing)
  values ('90b00000-0000-0000-0000-000000000001', '90b00000-0000-0000-0000-0000000000c1', '90b00000-0000-0000-0000-0000000000b1',
          '90b00000-0000-0000-0000-00000000000a', '90b00000-0000-0000-0000-0000000000d1', 'Reformer Flow', t, t + interval '50 minutes', 8, 'scheduled', 'assigned')
  returning id into v;
  return v;
end $$;
create sequence t90_f;
create or replace function t90_friend(h uuid, c uuid) returns jsonb language plpgsql as $$
declare n int := nextval('t90_f');
begin
  return t90_as(h, format('select book_friend(%L, %L, %L, %L)', c, 'Friend' || n, 'Pal' || n, 'friend' || n || '@90b.example'));
end $$;
create or replace function t90_card(h uuid) returns jsonb language sql as $$
  select t90_as(h, 'select my_friend_invite(''90b00000-0000-0000-0000-000000000001'')') $$;
create or replace function t90_state(b text) returns text language sql as $$
  select state from friend_invites where booking_id = b::uuid $$;
create or replace function t90_audit(b text) returns text language sql as $$
  select string_agg(replace(action, 'friend_invite.', ''), ',' order by ctid) from audit_logs
   where action like 'friend_invite.%' and after ->> 'booking_id' = b $$;
create or replace function t90_pay(b text) returns void language sql as $$
  insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, provider, kind, description, paid_at)
  select studio_id, member_id, id, 50000, 'PHP', 'succeeded', 'xendit', 'reservation_fee', 'Reservation fee', now() from bookings where id = b::uuid $$;
create or replace function t90_hostseat(h uuid, c uuid) returns uuid language sql as $$
  select id from bookings where member_id = h and occurrence_id = c and status = 'booked' $$;

\echo '--- 1. which plans carry an invite ---'
do $$
declare k text; h uuid; r jsonb; ms uuid;
begin
  foreach k in array array['five','ten','flash','eight','founding'] loop
    h := t90_host('q' || k); perform t90_buy(h, k);
    perform expect_txt('1 ' || k || ' carries an invite', t90_card(h) ->> 'state', 'available');
    r := t90_friend(h, t90_class());
    perform expect_true('1 ' || k || ' brings a friend', (r ->> 'ok')::boolean);
  end loop;
  update studio_settings set intro_offer_plan_id = pl('introset') where studio_id = '90b00000-0000-0000-0000-000000000001';
  foreach k in array array['dropin','intro','introset','team','tryout','prize','private'] loop
    h := t90_host('n' || k); perform t90_buy(h, k);
    perform expect_txt('1 ' || k || ' carries none', t90_card(h) ->> 'state', 'no_package');
    r := t90_friend(h, t90_class());
    perform expect_txt('1 ' || k || ' is refused', r ->> 'reason', 'no_package');
  end loop;
  perform expect_txt('1 the sentence', r ->> 'message', 'Bring a friend comes with a class pack or membership.');
  -- A paid plan given free.
  h := t90_host('ncomp'); ms := t90_buy(h, 'ten'); update memberships set complimentary = true, price_cents = 0 where id = ms;
  perform expect_txt('1 a complimentary pack carries none', t90_card(h) ->> 'state', 'no_package');
  h := t90_host('nnone');
  perform expect_txt('1 no plan at all', t90_card(h) ->> 'state', 'no_package');
  -- A group package is a group_purchases row and never a membership of its own.
  perform expect_true('1 a group plan is outside the two qualifying types',
    (select prosrc ~ 'mp.type in \(''class_pack'', ''recurring''\)' from pg_proc where proname = 'friend_packages_run'));
end $$;

\echo '--- 2. held, then paid; the used line; one friend at a time ---'
do $$
declare h uuid; ms uuid; r jsonb; b text; c uuid;
begin
  h := t90_host('founder'); ms := t90_buy(h, 'founding');
  perform expect_txt('2 the bracket is dropped', t90_card(h) ->> 'plan_name', 'Founding Unlimited');
  perform expect_num('2 one left', (t90_card(h) ->> 'available')::int, 1);
  c := t90_class(); r := t90_friend(h, c); b := r ->> 'booking_id';
  perform expect_txt('2 held while the fee is due', t90_state(b), 'held');
  r := t90_friend(h, t90_class());
  perform expect_txt('2 a second friend is refused while held', r ->> 'reason', 'no_invite');
  perform expect_txt('2 the sentence', r ->> 'message',
    'Your friend invite for Founding Unlimited is used. Buy your next package to bring another friend.');
  perform expect_num('2 the refusal wrote nothing', (select count(*) from members where referred_by = h), 1);
  perform t90_pay(b);
  perform expect_txt('2 paid: used', t90_state(b), 'used');
  perform expect_txt('2 one audit row for each change', t90_audit(b), 'held,used');
  perform expect_num('2 the audit names the package', (select count(*) from audit_logs where action like 'friend_invite.%' and entity_id = ms and entity_table = 'memberships'), 2);
  perform expect_txt('2 the card says used', t90_card(h) ->> 'state', 'used');
  -- The class page reads the same card.
  perform expect_txt('2 the class sheet carries it',
    t90_as(h, format('select member_class_sheet(%L)', c)) #>> '{friend_invite,state}', 'used');
  -- A renewal is a new period with its own invite.
  perform advance_membership_period(ms);
  perform expect_txt('2 renewed: a new invite', t90_card(h) ->> 'state', 'available');
  perform expect_true('2 and it brings a friend', (t90_friend(h, t90_class()) ->> 'ok')::boolean);
  perform expect_num('2 two periods, two invites', (select count(*) from friend_invites where membership_id = ms and state in ('held','used')), 2);
end $$;

\echo '--- 3. the other ways a fee is settled ---'
do $$
declare h uuid; b text; m uuid;
begin
  h := t90_host('desk1'); perform t90_buy(h, 'ten'); b := t90_friend(h, t90_class()) ->> 'booking_id';
  perform t90_as('90b00000-0000-0000-0000-0000000000f2', format('select to_jsonb(set_free_fee_choice(%L, %L, null))', b, 'studio'));
  perform expect_txt('3 Pays at the studio: used', t90_state(b), 'used');
  h := t90_host('waive1'); perform t90_buy(h, 'ten'); b := t90_friend(h, t90_class()) ->> 'booking_id';
  perform t90_as('90b00000-0000-0000-0000-0000000000f1', format('select to_jsonb(staff_set_reservation_fee_waiver(%L, true, null))', (select member_id from bookings where id = b::uuid)));
  perform expect_txt('3 the fee waived later: used', t90_state(b), 'used');
  -- Waived before: the friend is a lead the studio already excused.
  h := t90_host('waive2'); perform t90_buy(h, 'ten');
  insert into members (studio_id, first_name, last_name, email, status, reservation_fee_waived_at)
  values ('90b00000-0000-0000-0000-000000000001', 'Wai', 'Ved', 'waived@90b.example', 'lead', now()) returning id into m;
  b := t90_as(h, format('select book_friend(%L, %L, %L, %L)', t90_class(), 'Wai', 'Ved', 'waived@90b.example')) ->> 'booking_id';
  perform expect_txt('3 waived at booking: used at once', t90_state(b), 'used');
  perform expect_txt('3 never held', t90_audit(b), 'used');
  -- The friend's own credit covers the fee at booking.
  h := t90_host('credit1'); perform t90_buy(h, 'ten');
  insert into members (studio_id, first_name, last_name, email, status)
  values ('90b00000-0000-0000-0000-000000000001', 'Cre', 'Dit', 'credit@90b.example', 'lead') returning id into m;
  insert into member_credits (studio_id, member_id, amount_cents, currency, reason)
  values ('90b00000-0000-0000-0000-000000000001', m, 50000, 'PHP', 'reservation_credit');
  b := t90_as(h, format('select book_friend(%L, %L, %L, %L)', t90_class(), 'Cre', 'Dit', 'credit@90b.example')) ->> 'booking_id';
  perform expect_txt('3 credit covers it at booking: used at once', t90_state(b), 'used');
  -- A studio with no fee.
  update studio_settings set free_first_reservation_fee_cents = 0 where studio_id = '90b00000-0000-0000-0000-000000000001';
  h := t90_host('nofee'); perform t90_buy(h, 'ten'); b := t90_friend(h, t90_class()) ->> 'booking_id';
  perform expect_txt('3 no studio fee: used at once', t90_state(b), 'used');
  update studio_settings set free_first_reservation_fee_cents = 50000 where studio_id = '90b00000-0000-0000-0000-000000000001';
end $$;

\echo '--- 4. the invite comes back ---'
do $$
declare h uuid; c uuid; b text; r jsonb; m uuid;
begin
  -- Released unpaid at the reservation cut-off.
  h := t90_host('rel'); perform t90_buy(h, 'ten'); c := t90_class(); b := t90_friend(h, c) ->> 'booking_id';
  update notifications set status = 'sent', sent_at = now() - interval '1 day', created_at = now() - interval '1 day'
   where dedupe_key = 'free_reservation_due:' || b;
  perform sweep_free_reservation_dues((select starts_at from class_occurrences where id = c) - interval '11 hours');
  perform expect_txt('4 released unpaid: returned', t90_state(b), 'returned');
  perform expect_txt('4 audited', t90_audit(b), 'held,returned');
  perform expect_true('4 and a new friend can come', (t90_friend(h, t90_class()) ->> 'ok')::boolean);
  -- A late payment restores the released seat; the invite is with the new friend now.
  perform restore_reservation_booking(b::uuid);
  perform expect_txt('4 a restored seat never takes another friend''s invite', t90_state(b), 'returned');
  perform expect_txt('4 and the seat stands', (select status::text from bookings where id = b::uuid), 'booked');

  -- Restored with the invite still free: it is taken again.
  h := t90_host('rest'); perform t90_buy(h, 'ten'); b := t90_friend(h, t90_class()) ->> 'booking_id';
  perform t90_pay(b);
  m := (select member_id from bookings where id = b::uuid);
  update members set user_id = null where id = m;
  update bookings set free_cancel_until = now() + interval '1 hour' where id = b::uuid;
  perform cancel_booking(b::uuid);
  perform expect_txt('4 friend cancels on time after paying: returned', t90_state(b), 'returned');
  perform restore_reservation_booking(b::uuid);
  perform expect_txt('4 restored: used again', t90_state(b), 'used');

  -- The host cancels on time.
  h := t90_host('hot'); perform t90_buy(h, 'ten'); c := t90_class(); b := t90_friend(h, c) ->> 'booking_id'; perform t90_pay(b);
  perform t90_as(h, format('select to_jsonb(cancel_booking(%L))', t90_hostseat(h, c)));
  perform expect_txt('4 host cancels on time: returned', t90_state(b), 'returned');

  -- The host cancels late.
  h := t90_host('hlate'); perform t90_buy(h, 'ten'); c := t90_class(); b := t90_friend(h, c) ->> 'booking_id'; perform t90_pay(b);
  update class_occurrences set starts_at = now() + interval '3 hours', ends_at = now() + interval '4 hours' where id = c;
  perform t90_as(h, format('select to_jsonb(cancel_booking(%L))', t90_hostseat(h, c)));
  perform expect_num('4 the host''s cancel was late', (select count(*) from bookings where member_id = h and status = 'late_cancelled'), 1);
  perform expect_txt('4 host cancels late: returned', t90_state(b), 'returned');
  perform expect_txt('4 the card has it back', t90_card(h) ->> 'state', 'available');
  delete from bookings where occurrence_id = c; delete from class_occurrences where id = c;

  -- The studio cancels the class, the host's seat first in the queue.
  h := t90_host('scan'); perform t90_buy(h, 'ten'); c := t90_class(); b := t90_friend(h, c) ->> 'booking_id'; perform t90_pay(b);
  update bookings set booked_at = now() - interval '1 hour' where id = t90_hostseat(h, c);
  r := t90_as('90b00000-0000-0000-0000-0000000000f1', format('select cancel_occurrence(%L, %L)', c, 'Coach ill'));
  perform expect_true('4 the studio can cancel a class with a host and a friend', (r ->> 'ok')::boolean);
  perform expect_txt('4 studio cancels: returned', t90_state(b), 'returned');
  perform expect_num('4 the friend is not told the host cancelled',
    (select count(*) from notifications where dedupe_key = 'friend_seat_cancelled:' || b), 0);

  -- The desk takes the friend off, without penalty.
  h := t90_host('rem'); perform t90_buy(h, 'ten'); b := t90_friend(h, t90_class()) ->> 'booking_id'; perform t90_pay(b);
  r := t90_as('90b00000-0000-0000-0000-0000000000f2', format('select staff_remove_booking(%L, true, null)', b));
  perform expect_txt('4 removed without penalty: returned', t90_state(b), 'returned');
end $$;

\echo '--- 5. the invite stays used ---'
do $$
declare h uuid; c uuid; b text;
begin
  h := t90_host('flate'); perform t90_buy(h, 'ten'); c := t90_class(); b := t90_friend(h, c) ->> 'booking_id'; perform t90_pay(b);
  update class_occurrences set starts_at = now() + interval '3 hours', ends_at = now() + interval '4 hours' where id = c;
  perform cancel_booking(b::uuid);
  perform expect_txt('5 the friend cancelled late', (select status::text from bookings where id = b::uuid), 'late_cancelled');
  perform expect_txt('5 friend late cancel: still used', t90_state(b), 'used');
  perform expect_txt('5 a late cancel writes no second row', t90_audit(b), 'held,used');
  delete from bookings where occurrence_id = c and id <> b::uuid;
  update class_occurrences set starts_at = now() - interval '9 hours', ends_at = now() - interval '8 hours' where id = c;

  h := t90_host('fns'); perform t90_buy(h, 'ten'); c := t90_class(); b := t90_friend(h, c) ->> 'booking_id'; perform t90_pay(b);
  update class_occurrences set starts_at = now() - interval '5 hours', ends_at = now() - interval '4 hours' where id = c;
  perform t90_as('90b00000-0000-0000-0000-0000000000f2', format('select to_jsonb(staff_mark_no_show(%L))', b));
  perform expect_txt('5 marked a no-show', (select status::text from bookings where id = b::uuid), 'no_show');
  perform expect_txt('5 no-show: still used', t90_state(b), 'used');
  perform expect_txt('5 and the host has none', t90_card(h) ->> 'state', 'used');
end $$;

\echo '--- 6. two packages, the last class, the end of a package ---'
do $$
declare h uuid; a uuid; z uuid; b text; c uuid; r jsonb;
begin
  h := t90_host('two'); z := t90_buy(h, 'ten', 60); a := t90_buy(h, 'five', 10);
  perform expect_num('6 two packages, two invites', (t90_card(h) ->> 'available')::int, 2);
  perform expect_txt('6 the soonest to end is named', t90_card(h) ->> 'plan_name', '5-Class Pack');
  b := t90_friend(h, t90_class()) ->> 'booking_id';
  perform expect_true('6 and used first', (select membership_id = a from friend_invites where booking_id = b::uuid));
  perform expect_txt('6 the other is next', t90_card(h) ->> 'plan_name', '10-Class Pack');
  b := t90_friend(h, t90_class()) ->> 'booking_id';
  perform expect_true('6 the second friend uses it', (select membership_id = z from friend_invites where booking_id = b::uuid));
  perform expect_txt('6 a third is refused', t90_friend(h, t90_class()) ->> 'reason', 'no_invite');

  h := t90_host('last'); a := t90_buy(h, 'five'); update memberships set credits_remaining = 1 where id = a;
  c := t90_class(); r := t90_friend(h, c);
  perform expect_true('6 the last class of a pack, with a friend', (r ->> 'ok')::boolean);
  perform expect_num('6 the pack is empty', (select credits_remaining from memberships where id = a), 0);
  h := t90_host('last2'); a := t90_buy(h, 'five'); update memberships set credits_remaining = 1 where id = a;
  c := t90_class(); perform t90_as(h, format('select to_jsonb(book_class(%L, %L, %L))', c, h, 'member'));
  perform expect_txt('6 the last class already booked: the invite is still there', t90_card(h) ->> 'state', 'available');
  perform expect_true('6 and works', (t90_friend(h, c) ->> 'ok')::boolean);

  h := t90_host('over'); a := t90_buy(h, 'five');
  update memberships set expires_on = current_date - 2 where id = a;
  perform expect_txt('6 a pack past its end: the unused invite is gone', t90_card(h) ->> 'state', 'no_package');
  h := t90_host('over2'); a := t90_buy(h, 'eight');
  update memberships set current_period_end = now() - interval '1 hour' where id = a;
  perform expect_txt('6 a period past its end: gone until it renews', t90_card(h) ->> 'state', 'no_package');
  h := t90_host('froz'); a := t90_buy(h, 'eight');
  update memberships set freeze_start = current_date - 1, freeze_end = current_date + 5 where id = a;
  perform expect_txt('6 frozen: waits', t90_card(h) ->> 'state', 'no_package');
  update memberships set freeze_start = null, freeze_end = null where id = a;
  perform expect_txt('6 back from the freeze: there again', t90_card(h) ->> 'state', 'available');

  begin
    insert into friend_invites (studio_id, membership_id, period_start, booking_id, state)
    select studio_id, membership_id, period_start, (select id from bookings where id not in (select booking_id from friend_invites) limit 1), 'held'
      from friend_invites where state = 'used' and period_start is null limit 1;
    raise exception 'FAIL  6 the index let a second friend onto one package';
  exception when unique_violation then raise notice 'PASS  6 the index holds one live friend to a package';
  end;
end $$;

\echo '--- 7. the staff profile, and who may read it ---'
do $$
declare h uuid; b text; j jsonb; o uuid := '90b00000-0000-0000-0000-0000000000f1'; c uuid;
begin
  h := t90_host('prof'); perform t90_buy(h, 'five', 10); perform t90_buy(h, 'founding', 25);
  c := t90_class(); b := t90_friend(h, c) ->> 'booking_id';
  perform t90_as(h, format('select to_jsonb(cancel_booking(%L))', t90_hostseat(h, c)));
  b := t90_friend(h, t90_class()) ->> 'booking_id'; perform t90_pay(b);
  j := t90_as('90b00000-0000-0000-0000-0000000000f2', format('select member_friend_invites(%L)', h));
  perform expect_num('7 one row per package', jsonb_array_length(j), 2);
  perform expect_txt('7 the pack is used', j #>> '{0,state}', 'used');
  perform expect_true('7 by the friend, by name', (j #>> '{0,friend_first}') like 'Friend%');
  perform expect_num('7 and was returned once', (j #>> '{0,returned}')::int, 1);
  perform expect_txt('7 the membership is available', j #>> '{1,state}', 'available');
  update memberships set status = 'expired' where member_id = h and expires_on is not null;
  j := t90_as(o, format('select member_friend_invites(%L)', h));
  perform expect_true('7 an ended package keeps its record, last', (j #>> '{1,active}') = 'false' and (j #>> '{1,state}') = 'used');
  perform expect_txt('7 a coach is refused', t90_as('90b00000-0000-0000-0000-0000000000f3', format('select member_friend_invites(%L)', h)) ->> 'err', 'PT403');
  perform expect_txt('7 the member is refused', t90_as(h, format('select member_friend_invites(%L)', h)) ->> 'err', 'PT403');
  perform expect_txt('7 a stranger is refused', t90_as(gen_random_uuid(), format('select member_friend_invites(%L)', h)) ->> 'err', 'PT403');
  perform expect_true('7 a stranger has no card', t90_card(gen_random_uuid()) is null);
  perform expect_num('7 a member reads no invite rows', (t90_as(h, 'select to_jsonb(count(*)) from friend_invites'))::text::int, 0);
  perform expect_txt('7 nobody signed in writes one', t90_as(o, 'update friend_invites set state = ''returned'' where true returning to_jsonb(id)') ->> 'err', '42501');
end $$;

\echo '--- 8. past friends (the backfill) ---'
do $$
declare h uuid; a uuid; b text; n int; x uuid; y uuid; w uuid;
begin
  -- Friends as 90 (a) left them: a seat with a host and no invite row.
  h := t90_host('old1'); a := t90_buy(h, 'founding'); b := t90_friend(h, t90_class()) ->> 'booking_id'; perform t90_pay(b);
  x := b::uuid; delete from friend_invites where booking_id = x;
  -- One whose package has ended.
  h := t90_host('old2'); a := t90_buy(h, 'five'); b := t90_friend(h, t90_class()) ->> 'booking_id';
  y := b::uuid; delete from friend_invites where booking_id = y; update memberships set status = 'expired' where id = a;
  -- One brought before the package now active was bought.
  h := t90_host('old3'); a := t90_buy(h, 'ten'); b := t90_friend(h, t90_class()) ->> 'booking_id';
  w := b::uuid; delete from friend_invites where booking_id = w; update bookings set created_at = now() - interval '40 days' where id = w;
  -- A cancelled one uses nothing.
  perform expect_num('8 exactly the friend with a live package is recorded', friend_invite_backfill_run(), 1);
  perform expect_txt('8 as used', t90_state(x::text), 'used');
  perform expect_true('8 the audit says backfill', exists (select 1 from audit_logs where action = 'friend_invite.used'
    and after ->> 'booking_id' = x::text and after ->> 'backfill' = 'true'));
  perform expect_txt('8 that host has none left this period', t90_card((select id from members where email = 'old1@90b.example')) ->> 'state', 'used');
  perform expect_true('8 an ended package gets no row', t90_state(y::text) is null);
  perform expect_txt('8 a package bought since has its invite', t90_card(h) ->> 'state', 'available');
  perform expect_num('8 running it again records nothing', friend_invite_backfill_run(), 0);
end $$;

\echo '--- 9. the older guest path and the surface ---'
do $$
declare h uuid; c uuid := t90_class(); k text; u uuid;
begin
  h := t90_host('guest'); perform t90_buy(h, 'ten');
  perform expect_txt('9 a member cannot call book_guest',
    t90_as(h, format('select book_guest(%L, %L, %L, %L)', c, 'g@90b.example', 'Gwen', 'Guest')) ->> 'err', '42501');
  perform expect_txt('9 nor can staff', t90_as('90b00000-0000-0000-0000-0000000000f1',
    format('select book_guest(%L, %L, %L, %L)', c, 'g@90b.example', 'Gwen', 'Guest')) ->> 'err', '42501');
  perform expect_num('9 and no guest was made', (select count(*) from members where email = 'g@90b.example'), 0);
  perform expect_num('9 the _run functions are closed to members', (select count(*) from pg_proc
    where pronamespace = 'public'::regnamespace and proname ~ '^friend_' and has_function_privilege('authenticated', oid, 'execute')), 0);
  perform expect_num('9 the anon surface is sixteen', (select count(*) from pg_proc where pronamespace = 'public'::regnamespace
    and has_function_privilege('anon', oid, 'execute') and proname not like 'expect\_%' and proname not like 't90\_%' and proname not in ('pl', 'call_jsonb')), 16);
  perform expect_true('9 anon reads no invites', not has_table_privilege('anon', 'friend_invites', 'select'));
end $$;
