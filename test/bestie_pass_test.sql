-- =============================================================================
-- Decision 151, build 1 — Bestie Pass. UUID space: b151.
--
-- Covers: off by default and outside the buying dates; the amount fixed by
-- group size; who may begin; held seats count against capacity (the helper
-- every booking path reads, the waitlist, a second group, the public
-- schedule); a tampered amount is refused by the callback; the payment books
-- the host only; the claim (sign-in, waiver, a caller the studio has never
-- seen, no seats left); only claimed seats reach booked_count; the first-class
-- rule (the member, a twin account, a free class already booked, the
-- reservation credit); the cancel guard; a checkout that ends unpaid; a
-- payment that lands after the class filled; the daily money check; anon
-- stays SIXTEEN.
-- =============================================================================
\set A   '''b1510000-0000-0000-0000-000000000001'''
\set B   '''b1510000-0000-0000-0000-000000000002'''
\set CT  '''b1510000-0000-0000-0000-0000000000c1'''
\set LOC '''b1510000-0000-0000-0000-00000000000c'''
\set RM  '''b1510000-0000-0000-0000-000000000b01'''
\set H   '''b1510000-0000-0000-0000-00000000a001'''
\set B1  '''b1510000-0000-0000-0000-00000000a002'''
\set B2  '''b1510000-0000-0000-0000-00000000a003'''
\set B3  '''b1510000-0000-0000-0000-00000000a004'''
\set B4  '''b1510000-0000-0000-0000-00000000a005'''
\set H2  '''b1510000-0000-0000-0000-00000000a006'''
\set TW  '''b1510000-0000-0000-0000-00000000a007'''
\set W1  '''b1510000-0000-0000-0000-00000000a008'''
\set OTH '''b1510000-0000-0000-0000-00000000a009'''
\set O1  '''b1510000-0000-0000-0000-00000000e001'''
\set O2  '''b1510000-0000-0000-0000-00000000e002'''
\set O3  '''b1510000-0000-0000-0000-00000000e003'''
\set O4  '''b1510000-0000-0000-0000-00000000e004'''
\set O5  '''b1510000-0000-0000-0000-00000000e005'''
\set O6  '''b1510000-0000-0000-0000-00000000e006'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
-- Runs a statement as the current role and returns its SQLSTATE, or 'ok'.
create or replace function expect_try(sql text) returns text language plpgsql as $$
begin execute sql; return 'ok';
exception when others then return sqlstate; end $$;
grant execute on function expect_try(text) to authenticated;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  ('b1510000-0000-0000-0000-0000000000a1'),  -- owner
  ('b1510000-0000-0000-0000-00000000a001'),  -- host H
  ('b1510000-0000-0000-0000-00000000a002'),  -- bestie B1
  ('b1510000-0000-0000-0000-00000000a003'),  -- bestie B2 (waiver not signed)
  ('b1510000-0000-0000-0000-00000000a004'),  -- bestie B3 (has a free first class)
  ('b1510000-0000-0000-0000-00000000a005'),  -- bestie B4
  ('b1510000-0000-0000-0000-00000000a006'),  -- host H2
  ('b1510000-0000-0000-0000-00000000a007'),  -- twin of B1
  ('b1510000-0000-0000-0000-00000000a009'),  -- member of studio B only
  ('b1510000-0000-0000-0000-00000000a0ff');  -- signed in, a member of nothing
insert into profiles (id, email) values
  ('b1510000-0000-0000-0000-0000000000a1','b151-owner@example.com'),
  ('b1510000-0000-0000-0000-00000000a001','b151-host@example.com'),
  ('b1510000-0000-0000-0000-00000000a002','b151-b1@example.com'),
  ('b1510000-0000-0000-0000-00000000a003','b151-b2@example.com'),
  ('b1510000-0000-0000-0000-00000000a004','b151-b3@example.com'),
  ('b1510000-0000-0000-0000-00000000a005','b151-b4@example.com'),
  ('b1510000-0000-0000-0000-00000000a006','b151-h2@example.com'),
  ('b1510000-0000-0000-0000-00000000a007','b151-tw@example.com'),
  ('b1510000-0000-0000-0000-00000000a009','b151-oth@example.com'),
  ('b1510000-0000-0000-0000-00000000a0ff','b151-nobody@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Bestie Studio','b151-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','b151-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_peak_allowed,
                             checkin_window_enforced, booking_window_days) values
  (:A, true, true, true, false, 60),
  (:B, true, false, true, false, 60);
insert into waiver_versions (studio_id, format, body, content_hash) values (:A, 'text', 'Waiver', 'b151hash');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('b1510000-0000-0000-0000-0000000aa0a1',:A,'b1510000-0000-0000-0000-0000000000a1','b151-owner@example.com','owner','active');
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  (:A,'xendit','v1.opaque-secret','v1.opaque-token',
   encode(extensions.digest('goodtoken','sha256'),'hex'), 'tok0', true, 'b1510000-0000-0000-0000-0000000000a1');

insert into members (id, studio_id, first_name, last_name, email, status, user_id, waiver_signed_at) values
  (:H ,:A,'Hana','Host','b151-host@example.com','active','b1510000-0000-0000-0000-00000000a001', now()),
  (:B1,:A,'Bea','Uno','b151-b1@example.com','active','b1510000-0000-0000-0000-00000000a002', now()),
  (:B2,:A,'Cora','Dos','b151-b2@example.com','active','b1510000-0000-0000-0000-00000000a003', null),
  (:B3,:A,'Dani','Tres','b151-b3@example.com','active','b1510000-0000-0000-0000-00000000a004', now()),
  (:B4,:A,'Elle','Kuatro','b151-b4@example.com','active','b1510000-0000-0000-0000-00000000a005', now()),
  (:H2,:A,'Fia','Hosttwo','b151-h2@example.com','active','b1510000-0000-0000-0000-00000000a006', now()),
  (:TW,:A,'Bea','Uno','b151-tw@example.com','active','b1510000-0000-0000-0000-00000000a007', now()),
  (:W1,:A,'Gigi','Waits','b151-w1@example.com','active', null, now()),
  (:OTH,:B,'Olli','Other','b151-oth@example.com','active','b1510000-0000-0000-0000-00000000a009', now());

insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values (:RM,:A,:LOC,'Studio A',20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT,:A,'Reformer',50,6);
insert into class_occurrences
  (id, studio_id, class_type_id, location_id, room_id, name, starts_at, ends_at, capacity, booked_count, status)
values
  (:O1,:A,:CT,:LOC,:RM,'Reformer', now()+interval '5 days', now()+interval '5 days'+interval '50 min', 4, 0, 'scheduled'),
  (:O2,:A,:CT,:LOC,:RM,'Reformer', now()+interval '6 days', now()+interval '6 days'+interval '50 min', 6, 0, 'scheduled'),
  (:O3,:A,:CT,:LOC,:RM,'Reformer', now()+interval '7 days', now()+interval '7 days'+interval '50 min', 6, 0, 'scheduled'),
  (:O4,:A,:CT,:LOC,:RM,'Reformer', now()+interval '8 days', now()+interval '8 days'+interval '50 min', 2, 0, 'scheduled'),
  (:O5,:A,:CT,:LOC,:RM,'Reformer', now()+interval '9 days', now()+interval '9 days'+interval '50 min', 6, 0, 'scheduled'),
  (:O6,:A,:CT,:LOC,:RM,'Reformer', now()+interval '10 days', now()+interval '10 days'+interval '50 min', 6, 0, 'scheduled');

-- A drop-in plan: the regular price the page shows for comparison (4 (d)).
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status) values
  ('b1510000-0000-0000-0000-0000000000d1',:A,'Single Drop-in','drop_in',105000,'PHP',1,'public','active');

select set_config('t.a',:A,false), set_config('t.h',:H,false), set_config('t.b1',:B1,false),
       set_config('t.b3',:B3,false), set_config('t.tw',:TW,false);

-- =============================================================================
-- 1. OFF by default, and off outside the buying dates.
-- =============================================================================
select expect_true('Bestie Pass is off by default', not (select bestie_enabled from studio_settings where studio_id=:A));
select expect_true('a studio with no settings row reads as off',
  not bestie_on_run('00000000-0000-0000-0000-00000000dead'));

set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a001',false);
select set_config('t.off_offer', (bestie_offer(:A) ->> 'on'), false);
select set_config('t.off_home', bestie_on(:A)::text, false);
select set_config('t.off_begin', expect_try(format('select * from bestie_begin(%L, %L, 2)', :A, :O2)), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('the offer reads off', current_setting('t.off_offer'), 'false');
select expect_text('the home page reads off', current_setting('t.off_home'), 'false');
select expect_text('begin is refused while off (PT409)', current_setting('t.off_begin'), 'PT409');

update studio_settings set bestie_enabled = true, bestie_starts_on = studio_today(:A) + 1 where studio_id=:A;
select expect_true('on, but before the start date, is off', not bestie_on_run(:A));
update studio_settings set bestie_starts_on = null, bestie_ends_on = studio_today(:A) - 1 where studio_id=:A;
select expect_true('on, but after the end date, is off', not bestie_on_run(:A));
update studio_settings set bestie_starts_on = studio_today(:A), bestie_ends_on = studio_today(:A) where studio_id=:A;
select expect_true('on and inside the dates is on (both ends included)', bestie_on_run(:A));
-- 4 (i): the dates are buying dates. Every class here is after the end date.

-- =============================================================================
-- 2. The offer, the amount by group size, and who may begin.
-- =============================================================================
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a001',false);
select set_config('t.offer', bestie_offer(:A)::text, false);
select set_config('t.size1', expect_try(format('select * from bestie_begin(%L, %L, 1)', :A, :O2)), false);
select set_config('t.size7', expect_try(format('select * from bestie_begin(%L, %L, 7)', :A, :O2)), false);
select set_config('t.amt6', (select amount_cents::text from bestie_begin(:A, :O2, 6)), false);
select set_config('t.amt3', (select amount_cents::text from bestie_begin(:A, :O2, 3)), false);
select set_config('t.pid2', (select purchase_id::text from bestie_begin(:A, :O2, 2)), false);
select set_config('request.jwt.claim.sub','',false); reset role;

select expect_num('the offer shows the 2-student price', (current_setting('t.offer')::jsonb ->> 'price_pair_cents')::bigint, 89000);
select expect_num('the offer shows the 3 to 6 price', (current_setting('t.offer')::jsonb ->> 'price_group_cents')::bigint, 45000);
select expect_num('the regular price is the drop-in plan price', (current_setting('t.offer')::jsonb ->> 'regular_cents')::bigint, 105000);
select expect_num('the offer lists the six classes, in order', jsonb_array_length(current_setting('t.offer')::jsonb -> 'classes'), 6);
select expect_text('the first class listed is the earliest',
  current_setting('t.offer')::jsonb -> 'classes' -> 0 ->> 'id', 'b1510000-0000-0000-0000-00000000e001');
select expect_text('a group of 1 is refused (PT409)', current_setting('t.size1'), 'PT409');
select expect_text('a group of 7 is refused (PT409)', current_setting('t.size7'), 'PT409');
select expect_num('6 students pay 6 x 450', current_setting('t.amt6')::bigint, 270000);
select expect_num('3 students pay 3 x 450', current_setting('t.amt3')::bigint, 135000);
select expect_num('2 students pay 2 x 890',
  (select amount_cents from xendit_purchases where id=current_setting('t.pid2')::uuid)::bigint, 178000);
select expect_num('a new checkout replaces the host''s older one: two abandoned',
  (select count(*) from bestie_groups where host_member_id=:H and status='abandoned'), 2);
select expect_num('only the newest checkout holds seats', occurrence_seats_held(:O2), 2);

-- The waiver (4 (e)), a caller the studio has never seen, another studio's member.
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a003',false);
select set_config('t.unsigned', expect_try(format('select * from bestie_begin(%L, %L, 2)', :A, :O3)), false);
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a0ff',false);
select set_config('t.nobody', expect_try(format('select * from bestie_begin(%L, %L, 2)', :A, :O3)), false);
select set_config('t.nobody_offer', expect_try(format('select bestie_offer(%L)', :A)), false);
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a009',false);
select set_config('t.other', expect_try(format('select * from bestie_begin(%L, %L, 2)', :A, :O3)), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('a host who has not signed the waiver is refused (PT409)', current_setting('t.unsigned'), 'PT409');
select expect_text('a signed-in person with no member row is refused (PT403)', current_setting('t.nobody'), 'PT403');
select expect_text('and cannot read the offer (PT403)', current_setting('t.nobody_offer'), 'PT403');
select expect_text('another studio''s member is refused (PT403)', current_setting('t.other'), 'PT403');
select expect_num('none of those refusals left a group behind',
  (select count(*) from bestie_groups where occurrence_id=:O3), 0);

-- =============================================================================
-- 3. Held seats count against capacity. O1 has 4 seats.
-- =============================================================================
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a006',false);
select set_config('t.g1pid', (select purchase_id::text from bestie_begin(:A, :O1, 3)), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select set_config('t.g1', (select bestie_group_id::text from xendit_purchases where id=current_setting('t.g1pid')::uuid), false);

select expect_num('three seats are held from the start of the checkout', occurrence_seats_held(:O1), 3);
select expect_num('a held seat has no booking and no name', (select count(*) from bookings where occurrence_id=:O1), 0);
select expect_num('held seats never enter booked_count (flex minimum, coach pay)',
  (select booked_count from class_occurrences where id=:O1), 0);
select expect_true('the hold lasts 30 minutes',
  (select hold_until between now()+interval '29 minutes' and now()+interval '31 minutes'
     from bestie_groups where id=current_setting('t.g1')::uuid));

-- A second group of 2 does not fit in the 1 space left.
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a001',false);
select set_config('t.nofit', expect_try(format('select * from bestie_begin(%L, %L, 2)', :A, :O1)), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('a second group that does not fit is refused (PT409)', current_setting('t.nofit'), 'PT409');

-- The public schedule (the embed) lowers spaces left by the held seats (4 (a)).
select set_config('t.ps', (
  select c::text from jsonb_array_elements(public_schedule('b151-a', 30) -> 'classes') c
   where c ->> 'id' = 'b1510000-0000-0000-0000-00000000e001'), false);
select expect_num('the embed shows 1 space left, not 4', (current_setting('t.ps')::jsonb ->> 'spaces_left')::bigint, 1);
select expect_text('and the class is not shown as full', current_setting('t.ps')::jsonb ->> 'full', 'false');

-- The waitlist is not offered a held seat. One real seat plus three held = full.
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, payment_source) values
  ('b1510000-0000-0000-0000-0000000b0001',:A,:O1,:B4,'booked','front_desk','drop_in');
update class_occurrences set booked_count = 1 where id=:O1;
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, waitlist_position) values
  ('b1510000-0000-0000-0000-0000000b0002',:A,:O1,:W1,'waitlisted','front_desk',1);
update class_occurrences set waitlist_count = 1 where id=:O1;
select expect_true('the waitlist is not offered a seat a Bestie group holds', not offer_waitlist_seat(:O1));

-- The hold lapses by itself after its 30 minutes (4 (b)).
update bestie_groups set hold_until = now() - interval '1 minute' where id=current_setting('t.g1')::uuid;
select expect_num('a lapsed, unpaid hold holds nothing', occurrence_seats_held(:O1), 0);
select expect_true('and the waitlist is offered the seat again', offer_waitlist_seat(:O1));
delete from waitlist_offers where occurrence_id=:O1;
delete from bookings where id='b1510000-0000-0000-0000-0000000b0002';
update class_occurrences set waitlist_count = 0 where id=:O1;

-- =============================================================================
-- 4. The payment. A tampered amount is refused; the right one books the host.
--    O2: host H, a group of 2 (t.pid2).
-- =============================================================================
select set_config('t.g2', (select bestie_group_id::text from xendit_purchases where id=current_setting('t.pid2')::uuid), false);
select set_config('t.bad', (xendit_webhook(jsonb_build_object('event','payment.succeeded',
  'data', jsonb_build_object('reference_id', current_setting('t.pid2'), 'payment_id','py-b151-bad',
     'status','SUCCEEDED','amount',900,'currency','PHP')), 'goodtoken')) ->> 'reason', false);
select expect_text('a payment of the wrong amount is refused', current_setting('t.bad'), 'amount_mismatch');
select expect_text('and the group is still unpaid', (select status from bestie_groups where id=current_setting('t.g2')::uuid), 'pending');

select set_config('t.good', (xendit_webhook(jsonb_build_object('event','payment.succeeded',
  'data', jsonb_build_object('reference_id', current_setting('t.pid2'), 'payment_id','py-b151-ok',
     'status','SUCCEEDED','amount',1780,'currency','PHP')), 'goodtoken')) ->> 'result', false);
select expect_text('the right amount is processed', current_setting('t.good'), 'processed');
select expect_text('the group is paid', (select status from bestie_groups where id=current_setting('t.g2')::uuid), 'paid');
select expect_true('the share link exists', (select share_token is not null from bestie_groups where id=current_setting('t.g2')::uuid));
select set_config('t.tok2', (select share_token from bestie_groups where id=current_setting('t.g2')::uuid), false);
select expect_num('the host is booked as a group seat',
  (select count(*) from bookings where occurrence_id=:O2 and member_id=:H and status='booked' and payment_source='group'), 1);
select expect_num('one head is on the class', (select booked_count from class_occurrences where id=:O2), 1);
select expect_num('the other seat is held, with no name', occurrence_seats_held(:O2), 1);
select expect_num('one payment, linked to the group',
  (select count(*) from payments where bestie_group_id=current_setting('t.g2')::uuid
      and kind='bestie' and status='succeeded' and amount_cents=178000 and member_id=:H), 1);
select expect_num('the host is emailed once, with the share link',
  (select count(*) from notifications where member_id=:H and template_key='bestie_host_paid'
      and payload ->> 'share_url' like '%/bestie/join/' || current_setting('t.tok2')), 1);
select expect_text('the amount in the email comes from the payment',
  (select payload ->> 'amount' from notifications where member_id=:H and template_key='bestie_host_paid'), fmt_money(178000,'PHP'));
select xendit_webhook(jsonb_build_object('event','payment.succeeded',
  'data', jsonb_build_object('reference_id', current_setting('t.pid2'), 'payment_id','py-b151-ok',
     'status','SUCCEEDED','amount',1780,'currency','PHP')), 'goodtoken') ->> 'result' as second_callback;
select expect_num('the same callback twice books nobody twice', (select count(*) from bookings where occurrence_id=:O2), 1);
select expect_num('and takes one payment', (select count(*) from payments where bestie_group_id=current_setting('t.g2')::uuid), 1);
select expect_true('the daily money check does not report the Bestie payment',
  daily_money_check(:A)::text not like '%attached to nothing%');
select expect_num('no reservation fee is charged on a Bestie seat',
  (select count(*) from payments where kind='reservation_fee' and studio_id=:A), 0);

-- =============================================================================
-- 5. The claim.
-- =============================================================================
-- Signed in but not signed in: no session.
set role authenticated; select set_config('request.jwt.claim.sub','',false);
select set_config('t.nosession', expect_try(format('select bestie_claim(%L)', current_setting('t.tok2'))), false);
select set_config('t.nosession_view', expect_try(format('select bestie_group_view(%L)', current_setting('t.tok2'))), false);
-- A signed-in person the studio has never seen.
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a0ff',false);
select set_config('t.c_nobody', bestie_claim(current_setting('t.tok2')) ->> 'reason', false);
-- Another studio's member.
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a009',false);
select set_config('t.c_other', bestie_claim(current_setting('t.tok2')) ->> 'reason', false);
-- A wrong link.
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a002',false);
select set_config('t.c_wrong', bestie_claim('not-a-real-link') ->> 'reason', false);
select set_config('t.c_blank', bestie_claim('') ->> 'reason', false);
-- The waiver is not signed (3 (j)).
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a003',false);
select set_config('t.v_unsigned', bestie_group_view(current_setting('t.tok2')) ->> 'waiver_ok', false);
select set_config('t.c_unsigned', bestie_claim(current_setting('t.tok2')) ->> 'reason', false);
select set_config('request.jwt.claim.sub','',false); reset role;

select expect_text('no session is refused (PT401)', current_setting('t.nosession'), 'PT401');
select expect_text('no session cannot view the group (PT401)', current_setting('t.nosession_view'), 'PT401');
select expect_text('a person with no member row is told to join first', current_setting('t.c_nobody'), 'no_member');
select expect_text('another studio''s member is told the same', current_setting('t.c_other'), 'no_member');
select expect_text('a wrong link finds nothing', current_setting('t.c_wrong'), 'not_found');
select expect_text('a blank link finds nothing', current_setting('t.c_blank'), 'not_found');
select expect_text('the view says the waiver is not signed', current_setting('t.v_unsigned'), 'false');
select expect_text('the claim refuses until the waiver is signed', current_setting('t.c_unsigned'), 'waiver');
select expect_num('none of those took the seat', occurrence_seats_held(:O2), 1);

-- The twin account is eligible for a free class BEFORE Bea claims (the control).
select expect_text('control: the twin may have a free first class before the claim',
  free_first_eligibility_run(:A, :TW) ->> 'ok', 'true');
select expect_text('control: Bea may have a free first class before the claim',
  free_first_eligibility_run(:A, :B1) ->> 'ok', 'true');

-- Bea signs in and claims.
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a002',false);
select set_config('t.v_b1', bestie_group_view(current_setting('t.tok2'))::text, false);
select set_config('t.c_b1', bestie_claim(current_setting('t.tok2'))::text, false);
select set_config('t.c_b1_again', bestie_claim(current_setting('t.tok2'))::text, false);
-- A member cannot cancel their own Bestie seat (4 (h)).
select set_config('t.selfcancel', expect_try(format('select cancel_booking(%L)', current_setting('t.c_b1')::jsonb ->> 'booking_id')), false);
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a005',false);
select set_config('t.c_b4', bestie_claim(current_setting('t.tok2')) ->> 'reason', false);
select set_config('request.jwt.claim.sub','',false); reset role;

select expect_num('the view shows one seat left before the claim', (current_setting('t.v_b1')::jsonb ->> 'seats_left')::bigint, 1);
select expect_text('the view names the host', current_setting('t.v_b1')::jsonb ->> 'host_name', 'Hana');
select expect_text('Bea claims the seat', current_setting('t.c_b1')::jsonb ->> 'ok', 'true');
select expect_num('her seat is an ordinary group booking',
  (select count(*) from bookings where occurrence_id=:O2 and member_id=:B1 and status='booked' and payment_source='group'), 1);
select expect_num('two heads are on the class: only claimed seats count', (select booked_count from class_occurrences where id=:O2), 2);
select expect_num('nothing is held any more', occurrence_seats_held(:O2), 0);
select expect_text('claiming twice changes nothing', current_setting('t.c_b1_again')::jsonb ->> 'already', 'true');
select expect_num('and she still has one seat', (select count(*) from bookings where occurrence_id=:O2 and member_id=:B1), 1);
select expect_text('a fourth person finds no seat left', current_setting('t.c_b4'), 'no_seats');
select expect_text('a bestie cannot cancel her own seat (PT409)', current_setting('t.selfcancel'), 'PT409');
select expect_num('Bea is emailed once',
  (select count(*) from notifications where member_id=:B1 and template_key='bestie_seat_claimed'), 1);
select expect_text('with nothing about a free class, because she had none',
  (select payload ->> 'free_note_text' from notifications where member_id=:B1 and template_key='bestie_seat_claimed'), '');

-- =============================================================================
-- 6. The first-class rule (3 (i)).
-- =============================================================================
select expect_true('a Bestie seat counts as the first class', member_has_had_free(:A, :B1));
select expect_text('Bea can no longer have a free first class',
  free_first_eligibility_run(:A, :B1) ->> 'ok', 'false');
select expect_text('nor can her second account',
  free_first_eligibility_run(:A, :TW) ->> 'reason', 'duplicate');
select expect_true('someone who is not a bestie is untouched', not member_has_had_free(:A, :B2));
select expect_text('and may still have a free first class',
  free_first_eligibility_run(:A, :B2) ->> 'ok', 'true');

-- Staff may cancel a Bestie seat from the class list. The seat is not re-held.
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-0000000000a1',false);
select set_config('t.staffcancel', expect_try(format('select cancel_booking(%L)', current_setting('t.c_b1')::jsonb ->> 'booking_id')), false);
select set_config('t.staff_seats', (select count(*)::text from bestie_seats), false);
select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a005',false);
select set_config('t.member_seats', (select count(*)::text from bestie_seats), false);
select set_config('t.member_groups', (select count(*)::text from bestie_groups), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('staff can cancel a Bestie seat', current_setting('t.staffcancel'), 'ok');
select expect_num('the cancelled seat is a free seat again, not a held one', occurrence_seats_held(:O2), 0);
select expect_num('and one head is left', (select booked_count from class_occurrences where id=:O2), 1);
select expect_true('staff can read the seats for the class list', current_setting('t.staff_seats')::int > 0);
select expect_num('a member cannot read the seat table', current_setting('t.member_seats')::bigint, 0);
select expect_num('nor the group table', current_setting('t.member_groups')::bigint, 0);

-- A free first class already booked is cancelled without a fee, and a paid
-- reservation fee stays as reservation credit. Dani has a free class on O5.
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, payment_source) values
  ('b1510000-0000-0000-0000-0000000b0003',:A,:O5,:B3,'booked','member','comp');
update class_occurrences set booked_count = 1 where id=:O5;
insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, guest_booking_id, status)
values (:A, null, :B3, 'b151-b3@example.com', :O5, 'b1510000-0000-0000-0000-0000000b0003', 'confirmed');
insert into payments (studio_id, member_id, booking_id, kind, amount_cents, currency, status, provider, description, paid_at)
values (:A, :B3, 'b1510000-0000-0000-0000-0000000b0003', 'reservation_fee', 50000, 'PHP', 'succeeded', 'xendit', 'Reservation fee', now());

-- Host H2 pays for a group of 3 on O3; Dani claims.
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a006',false);
select set_config('t.pid3', (select purchase_id::text from bestie_begin(:A, :O3, 3)), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('the payment for three is activated',
  xendit_activate_success_internal(current_setting('t.pid3')::uuid, 'py-b151-3'), 'activated');
select set_config('t.tok3', (select g.share_token from bestie_groups g join xendit_purchases x on x.bestie_group_id=g.id
                              where x.id=current_setting('t.pid3')::uuid), false);
select expect_num('three students at 450 each', (select amount_cents from payments where description='Bestie Pass' and member_id=:H2)::bigint, 135000);

set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a004',false);
select set_config('t.v_b3', bestie_group_view(current_setting('t.tok3'))::text, false);
select set_config('t.c_b3', bestie_claim(current_setting('t.tok3'))::text, false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_num('the claim screen knows a free class will be cancelled', (current_setting('t.v_b3')::jsonb ->> 'free_first_count')::bigint, 1);
select expect_num('and the fee that was paid', (current_setting('t.v_b3')::jsonb ->> 'free_first_fee_cents')::bigint, 50000);
select expect_text('Dani claims', current_setting('t.c_b3')::jsonb ->> 'ok', 'true');
select expect_text('her free first class is cancelled, never as a late cancel',
  (select status::text || '/' || coalesce(is_late_cancel,false)::text from bookings where id='b1510000-0000-0000-0000-0000000b0003'), 'cancelled/false');
select expect_num('its seat is given back', (select booked_count from class_occurrences where id=:O5), 0);
select expect_true('the reservation fee stays on her account as credit',
  reservation_credit_available(:A, :B3) >= 50000);
select expect_true('her email says the free class was cancelled and the fee is kept',
  (select payload ->> 'free_note_text' like '%free first class has been cancelled at no charge%'
          and payload ->> 'free_note_text' like '%stays on your account as reservation credit%'
     from notifications where member_id=:B3 and template_key='bestie_seat_claimed'));
select expect_text('and she cannot book a free first class afterwards',
  free_first_eligibility_run(:A, :B3) ->> 'ok', 'false');

-- =============================================================================
-- 7. A checkout that ends unpaid (4 (f)).
-- =============================================================================
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a001',false);
select set_config('t.pid6', (select purchase_id::text from bestie_begin(:A, :O6, 4)), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_num('four seats held while the checkout is open', occurrence_seats_held(:O6), 4);
select xendit_fail_purchase_internal(current_setting('t.pid6')::uuid, 'expired', 'SESSION_EXPIRED');
select expect_num('the hold is released at once', occurrence_seats_held(:O6), 0);
select expect_text('the group is marked unpaid',
  (select g.status from bestie_groups g join xendit_purchases x on x.bestie_group_id=g.id where x.id=current_setting('t.pid6')::uuid), 'failed');
select expect_text('the existing email names Bestie Pass',
  (select payload ->> 'plan_name' from notifications
    where member_id=:H and template_key='xendit_purchase_failed'
      and dedupe_key = 'xendit_failed:' || current_setting('t.pid6')), 'Bestie Pass');
select expect_num('nobody was booked', (select count(*) from bookings where occurrence_id=:O6), 0);

-- =============================================================================
-- 8. The payment lands after the hold lapsed and the class has filled (4 (b)).
--    O4 has 2 seats.
-- =============================================================================
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a001',false);
select set_config('t.pid4', (select purchase_id::text from bestie_begin(:A, :O4, 2)), false);
select set_config('request.jwt.claim.sub','',false); reset role;
select set_config('t.g4', (select bestie_group_id::text from xendit_purchases where id=current_setting('t.pid4')::uuid), false);
update bestie_groups set hold_until = now() - interval '5 minutes' where id=current_setting('t.g4')::uuid;
insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source) values
  (:A,:O4,:B4,'booked','front_desk','drop_in'), (:A,:O4,:W1,'booked','front_desk','drop_in');
update class_occurrences set booked_count = 2 where id=:O4;

select expect_text('the late payment is still recorded',
  xendit_activate_success_internal(current_setting('t.pid4')::uuid, 'py-b151-4'), 'activated');
select expect_text('the group is credited, not booked', (select status from bestie_groups where id=current_setting('t.g4')::uuid), 'credited');
select expect_num('the class is not oversold', (select count(*) from bookings where occurrence_id=:O4 and status='booked'), 2);
select expect_num('the host is not booked', (select count(*) from bookings where occurrence_id=:O4 and member_id=:H), 0);
select expect_num('the whole amount is studio credit',
  (select amount_cents from member_credits where member_id=:H and reason='bestie_lost_seat')::bigint, 178000);
select expect_num('one email says so',
  (select count(*) from notifications where member_id=:H and template_key='bestie_lost_seat'), 1);
select expect_true('a credited group has no share link', (select share_token is null from bestie_groups where id=current_setting('t.g4')::uuid));
select expect_true('the daily money check does not report that payment either',
  daily_money_check(:A)::text not like '%attached to nothing%');

-- The host's own page lists her groups in class order.
set role authenticated; select set_config('request.jwt.claim.sub','b1510000-0000-0000-0000-00000000a001',false);
select set_config('t.mine', bestie_my_groups(:A)::text, false);
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_num('the host sees her paid group and her credited one', jsonb_array_length(current_setting('t.mine')::jsonb), 2);
select expect_text('earliest class first', current_setting('t.mine')::jsonb -> 0 ->> 'occurrence_id', 'b1510000-0000-0000-0000-00000000e002');

-- =============================================================================
-- 9. Templates and the surface.
-- =============================================================================
select expect_num('three Bestie emails exist',
  (select count(*) from notification_templates where key in ('bestie_host_paid','bestie_seat_claimed','bestie_lost_seat')), 3);
select expect_num('none of them carries an em dash',
  (select count(*) from notification_templates
    where key like 'bestie%' and (subject || text_body || html_body) like '%' || chr(8212) || '%'), 0);
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute') and p.proname not like 'expect\_%'), 16);
select expect_num('no Bestie function is reachable by anon',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%bestie%' and has_function_privilege('anon', p.oid, 'execute')), 0);
-- Six from build 1, the five build 3 added (money view, pay the difference,
-- cancel the group, mark collected, the ID at the door), and the two build 4
-- added (note the flyer tag, the Sales card), and the one build 5 added (Top
-- schools).
select expect_num('signed-in people reach exactly the fourteen Bestie functions meant for them',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%bestie%' and has_function_privilege('authenticated', p.oid, 'execute')), 14);
select expect_num('anon cannot read the Bestie tables',
  (select count(*) from information_schema.role_table_grants
    where table_name in ('bestie_groups','bestie_seats') and grantee='anon' and privilege_type='SELECT'), 0);

select 'bestie_pass_test: all checks passed' as result;
