-- Decision 142: the come back offer after a first class. UUID space 1420.
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %  (got true)', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;

create or replace function t142_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, false);
  perform set_config('role', 'authenticated', false);
end $$;
create or replace function t142_reset() returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', false);
  perform set_config('request.jwt.claim.sub', '', false);
end $$;
-- A Manila wall-clock time N days from today.
create or replace function t142_at(p_days int, p_time time) returns timestamptz language sql stable as $$
  select (((now() at time zone 'Asia/Manila')::date + p_days) + p_time) at time zone 'Asia/Manila' $$;
-- The reason a code check gives for a member, at a time.
create or replace function t142_check(p_code text, p_plan uuid, p_member uuid, p_at timestamptz default now())
returns text language sql as $$
  select coalesce(r ->> 'reason', 'ok') from (select discount_code_check_run('14200000-0000-0000-0000-000000000001',
    p_code, p_plan, false, p_member, null, 100000, p_at) r) x $$;
create or replace function t142_code(p_member uuid) returns text language sql stable as $$
  select c.code from first_class_offers f join discount_codes c on c.id = f.code_id where f.member_id = p_member $$;

-- ---- Fixtures ------------------------------------------------------------------
-- S1 Manila studio; S2 another studio (an owner of S2 is a stranger to S1).
insert into auth.users (id, email, email_confirmed_at) values
  ('14200000-0000-0000-0000-0000000000a1','owner142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000a2','desk142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000a3','coach142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000a4','owner2142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000e1','ana142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000e2','ben142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000e3','cai142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000e4','dia142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000e5','eli142@example.com', now()),
  ('14200000-0000-0000-0000-0000000000e9','fay142@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like '14200000%';

insert into studios (id, name, slug, timezone, currency, country, status) values
  ('14200000-0000-0000-0000-000000000001','Offer Studio','offer142','Asia/Manila','PHP','PH','active'),
  ('14200000-0000-0000-0000-000000000002','Other Studio','other142','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, require_waiver) values
  ('14200000-0000-0000-0000-000000000001', false), ('14200000-0000-0000-0000-000000000002', false);
insert into locations (id, studio_id, name, is_primary) values
  ('14200000-0000-0000-0000-00000000000a','14200000-0000-0000-0000-000000000001','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('14200000-0000-0000-0000-00000000b001','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000000a','Studio',8);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('14200000-0000-0000-0000-0000000ce001','14200000-0000-0000-0000-000000000001','Reformer',50,8);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('14200000-0000-0000-0000-0000000005a1','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000a1','owner142@example.com','owner'),
  ('14200000-0000-0000-0000-0000000005a2','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000a2','desk142@example.com','front_desk'),
  ('14200000-0000-0000-0000-0000000005a3','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000a3','coach142@example.com','instructor'),
  ('14200000-0000-0000-0000-0000000005a4','14200000-0000-0000-0000-000000000002','14200000-0000-0000-0000-0000000000a4','owner2142@example.com','owner');

insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, private_pack) values
  ('14200000-0000-0000-0000-0000000cc001','14200000-0000-0000-0000-000000000001','Intro Offer','trial',179900,'PHP',3,14,'public','active',false),
  ('14200000-0000-0000-0000-0000000cc002','14200000-0000-0000-0000-000000000001','10-Class Pack','class_pack',850000,'PHP',10,60,'public','active',false),
  ('14200000-0000-0000-0000-0000000cc003','14200000-0000-0000-0000-000000000001','Single Drop-in','drop_in',105000,'PHP',1,1,'public','active',false);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, billing_interval_count, visibility, status) values
  ('14200000-0000-0000-0000-0000000cc004','14200000-0000-0000-0000-000000000001','8 Classes Monthly','recurring',600000,'PHP','month',1,'public','active'),
  ('14200000-0000-0000-0000-0000000cc005','14200000-0000-0000-0000-000000000001','Team','recurring',100000,'PHP','month',1,'staff_only','active');

-- Members. Consent yes unless noted.
--  ana  first class ended 3 h ago            -> gets the offer
--  ben  no consent                           -> nothing
--  cai  already bought a paid pack           -> nothing
--  dia  attended an earlier class            -> nothing (not her first)
--  eli  test account                         -> nothing
--  fay  first class ended 1 h ago            -> not yet
--  gus  staff login (front desk)             -> nothing
--  hal  creator collab                       -> nothing
--  ivy  never booked (campaign: never_booked)
--  jon  lapsed (attended 30 days ago, nothing since, nothing booked)
--  kim  unfinished checkout 5 days ago, nothing bought since
insert into members (id, studio_id, user_id, first_name, last_name, email, status, marketing_opt_in, source, is_test_account) values
  ('14200000-0000-0000-0000-00000000dd01','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000e1','Ana','One','ana142@example.com','active',true,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd02','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000e2','Ben','Two','ben142@example.com','active',false,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd03','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000e3','Cai','Three','cai142@example.com','active',true,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd04','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000e4','Dia','Four','dia142@example.com','active',true,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd05','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000e5','Eli','Five','eli142@example.com','active',true,'self_signup',true),
  ('14200000-0000-0000-0000-00000000dd09','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000e9','Fay','Nine','fay142@example.com','active',true,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd0a','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000000a2','Gus','Desk','desk142@example.com','active',true,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd0b','14200000-0000-0000-0000-000000000001',null,'Hal','Creator','hal142@example.com','active',true,'creator_collab',false),
  ('14200000-0000-0000-0000-00000000dd0c','14200000-0000-0000-0000-000000000001',null,'Ivy','Never','ivy142@example.com','active',true,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd0d','14200000-0000-0000-0000-000000000001',null,'Jon','Lapsed','jon142@example.com','active',true,'self_signup',false),
  ('14200000-0000-0000-0000-00000000dd0e','14200000-0000-0000-0000-000000000001',null,'Kim','Checkout','kim142@example.com','active',true,'self_signup',false);

insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on) values
  ('14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000dd03','14200000-0000-0000-0000-0000000cc002','active',850000,'PHP',current_date);

-- Classes: recent (ended 3 h ago), very recent (ended 1 h ago), an old one (30 days ago).
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, starts_at, ends_at, capacity, status) values
  ('14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000000a','14200000-0000-0000-0000-0000000ce001','14200000-0000-0000-0000-00000000b001','Reformer Flow', now() - interval '230 minutes', now() - interval '180 minutes', 8, 'scheduled'),
  ('14200000-0000-0000-0000-0000000ac002','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000000a','14200000-0000-0000-0000-0000000ce001','14200000-0000-0000-0000-00000000b001','Reformer Burn', now() - interval '110 minutes', now() - interval '60 minutes', 8, 'scheduled'),
  ('14200000-0000-0000-0000-0000000ac003','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000000a','14200000-0000-0000-0000-0000000ce001','14200000-0000-0000-0000-00000000b001','Reformer Old', now() - interval '30 days', now() - interval '30 days' + interval '50 minutes', 8, 'scheduled');
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, payment_source) values
  ('14200000-0000-0000-0000-0000000bb001','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-00000000dd01','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb002','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-00000000dd02','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb003','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-00000000dd03','attended','member','class_pack'),
  ('14200000-0000-0000-0000-0000000bb004','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-00000000dd04','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb014','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac003','14200000-0000-0000-0000-00000000dd04','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb005','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-00000000dd05','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb009','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac002','14200000-0000-0000-0000-00000000dd09','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb00a','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-00000000dd0a','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb00b','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac001','14200000-0000-0000-0000-00000000dd0b','attended','member','comp'),
  ('14200000-0000-0000-0000-0000000bb00d','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac003','14200000-0000-0000-0000-00000000dd0d','attended','member','comp');
insert into xendit_purchases (studio_id, member_id, plan_id, amount_cents, currency, status, kind, created_at, failure_reason) values
  ('14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000dd0e','14200000-0000-0000-0000-0000000cc002',850000,'PHP','failed','checkout', now() - interval '5 days','payment_session.expired');

-- =============================================================================
-- 1. Off by default: the sweep writes nothing, convert_after_class is untouched.
-- =============================================================================
select expect_text('1 the switch is off by default', (select first_class_offer_enabled::text from studio_settings where studio_id = '14200000-0000-0000-0000-000000000001'), 'false');
select expect_text('1 off: the sweep sends nothing', (first_class_offer_sweep('14200000-0000-0000-0000-000000000001') ->> 'sent'), '0');
select expect_num('1 off: no offer rows', (select count(*) from first_class_offers), 0);
select expect_text('1 off: convert_after_class is not taken over', first_class_offer_takes_over_run('14200000-0000-0000-0000-00000000dd01','14200000-0000-0000-0000-0000000bb001')::text, 'false');

-- =============================================================================
-- 2. Settings: manager-up only; the plan rule; validation.
-- =============================================================================
select t142_as('14200000-0000-0000-0000-0000000000a2');
do $$ begin
  perform first_class_offer_settings_save('14200000-0000-0000-0000-000000000001', true, 'percent', 15, null, null, 72);
  raise exception 'FAIL  front desk saved the offer setting';
exception when sqlstate 'PT403' then raise notice 'PASS  2 front desk cannot change the setting';
end $$;
select t142_as('14200000-0000-0000-0000-0000000000a4');
do $$ begin
  perform first_class_offer_settings('14200000-0000-0000-0000-000000000001');
  raise exception 'FAIL  another studio''s owner read the setting';
exception when sqlstate 'PT403' then raise notice 'PASS  2 another studio''s owner cannot read the setting';
end $$;
select t142_as('14200000-0000-0000-0000-0000000000a1');
select expect_text('2 a drop-in is refused as an offer plan', first_class_offer_settings_save('14200000-0000-0000-0000-000000000001', true, 'percent', 15, null,
  array['14200000-0000-0000-0000-0000000cc003']::uuid[], 72) ->> 'ok', 'false');
select expect_text('2 owner turns it on, 15%, 72 hours, the default plans', first_class_offer_settings_save('14200000-0000-0000-0000-000000000001', true, 'percent', 15, null, null, 72) ->> 'ok', 'true');
select expect_text('2 the offer line names the Intro Offer, class packs and memberships',
  first_class_offer_settings('14200000-0000-0000-0000-000000000001') ->> 'offer_line',
  '15% off the Intro Offer, class packs and memberships');
select t142_reset();
select expect_num('2 the default plans: Intro Offer, pack, monthly (not drop-in, not staff-only)',
  (select count(*) from unnest(first_class_offer_plan_ids_run('14200000-0000-0000-0000-000000000001')) x
    where x in ('14200000-0000-0000-0000-0000000cc001','14200000-0000-0000-0000-0000000cc002','14200000-0000-0000-0000-0000000cc004')), 3);
select expect_num('2 the drop-in and staff-only plans are never in it',
  (select count(*) from unnest(first_class_offer_plan_ids_run('14200000-0000-0000-0000-000000000001')) x
    where x in ('14200000-0000-0000-0000-0000000cc003','14200000-0000-0000-0000-0000000cc005')), 0);
select expect_num('2 the save is audited', (select count(*) from audit_logs where action = 'first_class_offer.settings_saved'), 1);

-- =============================================================================
-- 3. Times: about 2 hours after; 21:00 to 09:00 waits; the reminder's 20:00.
-- =============================================================================
select expect_text('3 a class ending 10:00 sends at 12:00',
  to_char(first_class_offer_send_at(t142_at(0, '10:00'), 'Asia/Manila') at time zone 'Asia/Manila', 'HH24:MI'), '12:00');
select expect_text('3 a class ending 19:30 sends 09:00 next morning',
  to_char(first_class_offer_send_at(t142_at(0, '19:30'), 'Asia/Manila') at time zone 'Asia/Manila', 'DD HH24:MI'),
  to_char(t142_at(1, '09:00') at time zone 'Asia/Manila', 'DD HH24:MI'));
select expect_text('3 a reminder due at 23:00 goes at 20:00 that evening',
  to_char(first_class_offer_remind_at(t142_at(1, '11:00'), 'Asia/Manila') at time zone 'Asia/Manila', 'DD HH24:MI'),
  to_char(t142_at(0, '20:00') at time zone 'Asia/Manila', 'DD HH24:MI'));
select expect_text('3 a reminder due at 02:00 goes at 20:00 the evening before',
  to_char(first_class_offer_remind_at(t142_at(1, '14:00'), 'Asia/Manila') at time zone 'Asia/Manila', 'DD HH24:MI'),
  to_char(t142_at(0, '20:00') at time zone 'Asia/Manila', 'DD HH24:MI'));
select expect_text('3 a reminder due at 15:00 stays at 15:00',
  to_char(first_class_offer_remind_at(t142_at(2, '03:00'), 'Asia/Manila') at time zone 'Asia/Manila', 'HH24:MI'), '15:00');

-- =============================================================================
-- 4. Who gets it.
-- =============================================================================
-- t.now is never after now(): a daytime now itself, else noon today (evening) or noon yesterday (early morning),
-- so the class, the send and Fay's later send all fall between 09:00 and 21:00.
select set_config('t.now', (case when (now() at time zone 'Asia/Manila')::time between time '11:00' and time '19:30' then now()
                                 when (now() at time zone 'Asia/Manila')::time > time '19:30' then t142_at(0, '12:00')
                                 else t142_at(-1, '12:00') end)::text, false);
-- the sweep needs every class to have ended 2 to 36 hours before p_now; move the two classes relative to p_now
update class_occurrences set starts_at = current_setting('t.now')::timestamptz - interval '230 minutes',
                             ends_at   = current_setting('t.now')::timestamptz - interval '180 minutes'
 where id = '14200000-0000-0000-0000-0000000ac001';
update class_occurrences set starts_at = current_setting('t.now')::timestamptz - interval '110 minutes',
                             ends_at   = current_setting('t.now')::timestamptz - interval '60 minutes'
 where id = '14200000-0000-0000-0000-0000000ac002';
select expect_true('4 convert_after_class steps aside for an eligible first-timer',
  first_class_offer_takes_over_run('14200000-0000-0000-0000-00000000dd01','14200000-0000-0000-0000-0000000bb001'));
select expect_text('4 the sweep sends exactly one offer', first_class_offer_sweep('14200000-0000-0000-0000-000000000001', current_setting('t.now')::timestamptz) ->> 'sent', '1');
select expect_num('4 Ana has the offer', (select count(*) from first_class_offers where member_id = '14200000-0000-0000-0000-00000000dd01'), 1);
select expect_num('4 nobody else: no consent, paid pack, second class, test, too soon, staff, creator',
  (select count(*) from first_class_offers where member_id <> '14200000-0000-0000-0000-00000000dd01'), 0);
select expect_num('4 the email is queued for Ana', (select count(*) from notifications where template_key = 'first_class_offer'
  and member_id = '14200000-0000-0000-0000-00000000dd01'), 1);
select expect_text('4 the email carries the offer line', (select payload ->> 'offer_line' from notifications where template_key = 'first_class_offer'),
  '15% off the Intro Offer, class packs and memberships');
select expect_true('4 the email carries the unsubscribe link', (select payload ->> 'unsubscribe_url' like '%/unsubscribe/%' from notifications where template_key = 'first_class_offer'));
select expect_num('4 the Journey says it was sent', (select count(*) from member_activity('14200000-0000-0000-0000-00000000dd01', current_date - 2, current_date + 2) a where a.kind = 'offer_sent'), 1);
select expect_text('4 the code is bound to Ana', (select c.member_id::text from first_class_offers f join discount_codes c on c.id = f.code_id), '14200000-0000-0000-0000-00000000dd01');
select expect_num('4 it lasts 72 hours', (select extract(epoch from expires_at - sent_at)::bigint / 3600 from first_class_offers), 72);
select expect_text('4 a test account is refused by notification_wanted', notification_wanted('14200000-0000-0000-0000-00000000dd05','first_class_offer')::text, 'false');
select expect_text('4 no consent is refused by notification_wanted', notification_wanted('14200000-0000-0000-0000-00000000dd02','first_class_offer')::text, 'false');

-- =============================================================================
-- 5. One per member ever.
-- =============================================================================
select expect_text('5 a second sweep sends nothing more', first_class_offer_sweep('14200000-0000-0000-0000-000000000001', current_setting('t.now')::timestamptz + interval '1 minute') ->> 'sent', '0');
do $$ begin
  insert into first_class_offers (studio_id, member_id, batch_id, code_id, kind, offer_line, sent_at, expires_at)
  select studio_id, member_id, batch_id, code_id, kind, offer_line, now(), now() from first_class_offers;
  raise exception 'FAIL  a second offer row was accepted';
exception when unique_violation then raise notice 'PASS  5 the table refuses a second offer for a member';
end $$;
-- Fay's class ends 2 hours before a later sweep: she gets hers, once.
select expect_text('5 Fay gets hers once her class is 2 hours over', first_class_offer_sweep('14200000-0000-0000-0000-000000000001', current_setting('t.now')::timestamptz + interval '65 minutes') ->> 'sent', '1');

-- =============================================================================
-- 6. The code: Intro Offer yes, drop-in no, only Ana, 72 hours, better price wins.
-- =============================================================================
select set_config('t.code', t142_code('14200000-0000-0000-0000-00000000dd01'), false);
select expect_text('6 the Intro Offer is covered', t142_check(current_setting('t.code'), '14200000-0000-0000-0000-0000000cc001', '14200000-0000-0000-0000-00000000dd01'), 'ok');
select expect_text('6 the Intro Offer at 15% off is 1,529 pesos', (discount_code_price_run('14200000-0000-0000-0000-0000000cc001', current_setting('t.code'),
  '14200000-0000-0000-0000-00000000dd01', null) ->> 'price_cents'), '152900');
select expect_text('6 the drop-in is not covered', t142_check(current_setting('t.code'), '14200000-0000-0000-0000-0000000cc003', '14200000-0000-0000-0000-00000000dd01'), 'not_this_plan');
select expect_text('6 another member cannot use Ana''s code', t142_check(current_setting('t.code'), '14200000-0000-0000-0000-0000000cc002', '14200000-0000-0000-0000-00000000dd02'), 'invalid');
select expect_text('6 an hour before the end it still works', t142_check(current_setting('t.code'), '14200000-0000-0000-0000-0000000cc002', '14200000-0000-0000-0000-00000000dd01',
  (select expires_at - interval '1 hour' from first_class_offers where member_id = '14200000-0000-0000-0000-00000000dd01')), 'ok');
select expect_text('6 a minute after 72 hours it has expired', t142_check(current_setting('t.code'), '14200000-0000-0000-0000-0000000cc002', '14200000-0000-0000-0000-00000000dd01',
  (select expires_at + interval '1 minute' from first_class_offers where member_id = '14200000-0000-0000-0000-00000000dd01')), 'expired');
select expect_num('6 Ana''s own checks are not logged as guesses', (select count(*) from discount_code_checks where member_id = '14200000-0000-0000-0000-00000000dd01'), 0);
insert into plan_promotions (studio_id, name, pct, starts_on, ends_on, plan_ids) values
  ('14200000-0000-0000-0000-000000000001','Big Sale',25, current_date - 1, current_date + 5, array['14200000-0000-0000-0000-0000000cc002']::uuid[]),
  ('14200000-0000-0000-0000-000000000001','Small Sale',10, current_date - 1, current_date + 5, array['14200000-0000-0000-0000-0000000cc004']::uuid[]);
select expect_text('6 a 25% sale beats the 15% offer, the sale price applies', (discount_code_price_run('14200000-0000-0000-0000-0000000cc002', current_setting('t.code'),
  '14200000-0000-0000-0000-00000000dd01', null) ->> 'code_applied'), 'false');
select expect_text('6 the 15% offer beats a 10% sale', (discount_code_price_run('14200000-0000-0000-0000-0000000cc004', current_setting('t.code'),
  '14200000-0000-0000-0000-00000000dd01', null) ->> 'price_cents'), '510000');
select expect_num('6 the offer batch is not listed with the staff code batches', (select jsonb_array_length(discount_code_batches_list('14200000-0000-0000-0000-000000000001'))), 0);

-- =============================================================================
-- 7. The reminder: 12 hours before the end, once, only if unused.
-- =============================================================================
select expect_text('7 no reminder a day before the end', first_class_offer_sweep('14200000-0000-0000-0000-000000000001',
  (select expires_at - interval '30 hours' from first_class_offers where member_id = '14200000-0000-0000-0000-00000000dd01')) ->> 'reminded', '0');
-- Fay's offer is used: her code is redeemed.
insert into discount_code_uses (studio_id, code_id, batch_id, member_id, plan_id, status, list_cents, amount_off_cents)
select f.studio_id, f.code_id, f.batch_id, f.member_id, '14200000-0000-0000-0000-0000000cc001', 'held', 179900, 26985
  from first_class_offers f where f.member_id = '14200000-0000-0000-0000-00000000dd09';
update discount_code_uses set status = 'redeemed', redeemed_at = now()
 where member_id = '14200000-0000-0000-0000-00000000dd09';
select expect_true('7 a redeemed code stamps the offer used', (select used_at is not null from first_class_offers where member_id = '14200000-0000-0000-0000-00000000dd09'));
select expect_num('7 the Journey says it was used', (select count(*) from audit_logs where action = 'first_class_offer.used' and entity_id = '14200000-0000-0000-0000-00000000dd09'), 1);
select expect_text('7 at the reminder time Ana is reminded, Fay (used) is not', first_class_offer_sweep('14200000-0000-0000-0000-000000000001',
  (select expires_at - interval '11 hours' from first_class_offers where member_id = '14200000-0000-0000-0000-00000000dd09')) ->> 'reminded', '1');
select expect_num('7 the reminder went to Ana', (select count(*) from notifications where template_key = 'first_class_offer_reminder'
  and member_id = '14200000-0000-0000-0000-00000000dd01'), 1);
select expect_text('7 a later sweep sends no second reminder', first_class_offer_sweep('14200000-0000-0000-0000-000000000001',
  (select expires_at - interval '2 hours' from first_class_offers where member_id = '14200000-0000-0000-0000-00000000dd01')) ->> 'reminded', '0');

-- =============================================================================
-- 8. Readers and permissions.
-- =============================================================================
select t142_as('14200000-0000-0000-0000-0000000000e1');
select expect_text('8 Ana sees her own live offer', my_first_class_offer('14200000-0000-0000-0000-000000000001') ->> 'code', current_setting('t.code'));
select t142_as('14200000-0000-0000-0000-0000000000e2');
select expect_text('8 Ben has none', my_first_class_offer('14200000-0000-0000-0000-000000000001')::text, null);
do $$ begin
  perform member_first_class_offer('14200000-0000-0000-0000-00000000dd01');
  raise exception 'FAIL  a member read another member''s offer';
exception when sqlstate 'PT403' then raise notice 'PASS  8 a member cannot read another member''s offer';
end $$;
select t142_as('14200000-0000-0000-0000-0000000000a2');
select expect_text('8 front desk sees Ana''s offer for a desk sale', member_first_class_offer('14200000-0000-0000-0000-00000000dd01') ->> 'code', current_setting('t.code'));
do $$ begin
  perform first_class_offer_stats('14200000-0000-0000-0000-000000000001');
  raise exception 'FAIL  front desk read the offer results';
exception when sqlstate 'PT403' then raise notice 'PASS  8 front desk cannot read the offer results';
end $$;
select t142_as('14200000-0000-0000-0000-0000000000a4');
do $$ begin
  perform member_first_class_offer('14200000-0000-0000-0000-00000000dd01');
  raise exception 'FAIL  a stranger read the offer';
exception when sqlstate 'PT403' then raise notice 'PASS  8 another studio''s owner cannot read a member''s offer';
end $$;
select expect_num('8 another studio''s owner sees no offer rows', (select count(*) from first_class_offers), 0);
select t142_as('14200000-0000-0000-0000-0000000000a1');
select expect_text('8 the owner sees 2 sent, 1 used', (select (s ->> 'sent') || '/' || (s ->> 'used') from (select first_class_offer_stats('14200000-0000-0000-0000-000000000001') s) x), '2/1');
select t142_reset();

-- =============================================================================
-- 9. Campaign audiences (part 7).
-- =============================================================================
select expect_true('9 Ivy never booked', campaign_situation_run('14200000-0000-0000-0000-00000000dd0c','never_booked'));
select expect_true('9 Ana has booked', not campaign_situation_run('14200000-0000-0000-0000-00000000dd01','never_booked'));
select expect_true('9 Jon is lapsed', campaign_situation_run('14200000-0000-0000-0000-00000000dd0d','lapsed'));
select expect_true('9 Ana is not lapsed', not campaign_situation_run('14200000-0000-0000-0000-00000000dd01','lapsed'));
select expect_true('9 Kim has an unfinished checkout', campaign_situation_run('14200000-0000-0000-0000-00000000dd0e','unfinished_checkout'));
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, starts_at, ends_at, capacity, status) values
  ('14200000-0000-0000-0000-0000000ac004','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000000a','14200000-0000-0000-0000-0000000ce001','14200000-0000-0000-0000-00000000b001','Reformer Next', now() + interval '2 days', now() + interval '2 days 50 minutes', 8, 'scheduled');
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, payment_source) values
  ('14200000-0000-0000-0000-0000000bb0d2','14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-0000000ac004','14200000-0000-0000-0000-00000000dd0d','booked','member','drop_in');
select expect_true('9 an upcoming booking ends lapsed', not campaign_situation_run('14200000-0000-0000-0000-00000000dd0d','lapsed'));
insert into payments (studio_id, member_id, amount_cents, currency, status, paid_at, provider, method) values
  ('14200000-0000-0000-0000-000000000001','14200000-0000-0000-0000-00000000dd0e',105000,'PHP','succeeded', now() - interval '1 day','manual','cash');
select expect_true('9 a purchase since ends unfinished checkout', not campaign_situation_run('14200000-0000-0000-0000-00000000dd0e','unfinished_checkout'));
select t142_as('14200000-0000-0000-0000-0000000000a1');
select expect_num('9 the composer audience: never booked (Ivy, Kim), consent yes', (select count(*) from campaign_audience('14200000-0000-0000-0000-000000000001','{"situation":"never_booked"}'::jsonb)), 2);
select expect_text('9 the owner reads the three counts', campaign_situation_counts('14200000-0000-0000-0000-000000000001') ->> 'never_booked', '2');
select t142_as('14200000-0000-0000-0000-0000000000a2');
do $$ begin
  perform campaign_situation_counts('14200000-0000-0000-0000-000000000001');
  raise exception 'FAIL  front desk read campaign counts';
exception when sqlstate 'PT403' then raise notice 'PASS  9 front desk cannot read campaign counts';
end $$;
select t142_reset();

-- =============================================================================
-- 10. Push: the template list, and the member's marketing push switch.
-- =============================================================================
select expect_true('10 the offer and the reminder are push templates', 'first_class_offer' = any (push_templates()) and 'first_class_offer_reminder' = any (push_templates()));

-- =============================================================================
-- 11. Grants: the internals are closed; anon is sixteen.
-- =============================================================================
select expect_num('11 the internals are closed to clients', (select count(*) from pg_proc p where pronamespace = 'public'::regnamespace
  and proname in ('first_class_offer_send_at','first_class_offer_remind_at','first_class_offer_plan_ids_run','first_class_offer_line_run',
                  'first_class_offer_core_ok_run','first_class_offer_takes_over_run','first_class_offer_live_run',
                  'first_class_offer_sweep','first_class_offer_sweep_all','tg_first_class_offer_used','campaign_situation_run')
  and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))), 0);
select expect_num('11 the readers are for signed-in callers only', (select count(*) from pg_proc p where pronamespace = 'public'::regnamespace
  and proname in ('my_first_class_offer','member_first_class_offer','first_class_offer_settings','first_class_offer_settings_save',
                  'first_class_offer_stats','campaign_situation_counts')
  and has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute')), 6);
select expect_num('11 the anon surface is exactly sixteen', (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
  and has_function_privilege('anon', p.oid, 'execute') and p.proname not like 'expect\_%' and p.proname not like 't142\_%'), 16);
\echo '--- first_class_offer_test complete ---'
