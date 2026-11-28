-- Decision 121 (Step 14d): credit on desk sales, transfer / add / remove credit,
-- and the plan_purchased email. UUID space 1210.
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

create or replace function t_as(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, false);
  perform set_config('role', 'authenticated', false);
end $$;
create or replace function t_reset() returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', false);
  perform set_config('request.jwt.claim.sub', '', false);
end $$;
create or replace function t_today() returns date language sql stable as $$
  select (now() at time zone 'Asia/Manila')::date $$;
create or replace function t_avail(p_member uuid) returns bigint language sql stable as $$
  select coalesce(sum(amount_cents - used_cents), 0) from member_credits
   where member_id = p_member and voided_at is null $$;
-- A desk sale as a given user; returns the payment id, or ERR:<sqlstate>:<message>.
create or replace function t_sell(p_user uuid, p_member uuid, p_plan uuid, p_amount int, p_method text,
                                  p_credit int, p_code text default null) returns text language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  set local role authenticated;
  v := record_manual_payment('12100000-0000-0000-0000-000000000001', p_member, 'plan', p_amount, p_method,
         p_plan, null, null, null, 'ref-121', now(), null, p_code, p_credit);
  reset role;
  return v ->> 'payment_id';
exception when others then
  return 'ERR:' || sqlstate || ':' || sqlerrm;
end $$;
-- Call a credit function as a user; returns 'ok' or ERR:<sqlstate>.
create or replace function t_call(p_user uuid, p_sql text) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  set local role authenticated;
  execute p_sql;
  reset role;
  return 'ok';
exception when others then
  return 'ERR:' || sqlstate;
end $$;
create or replace function t_emails(p_member uuid, p_key text) returns bigint language sql stable as $$
  select count(*) from notifications where member_id = p_member and template_key = p_key $$;
create or replace function t_payload(p_member uuid, p_key text, p_field text) returns text language sql stable as $$
  select payload ->> p_field from notifications where member_id = p_member and template_key = p_key
   order by created_at desc limit 1 $$;

-- ---- Fixtures ------------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at) values
  ('12100000-0000-0000-0000-0000000000a1','owner121@example.com', now()),
  ('12100000-0000-0000-0000-0000000000a2','desk121@example.com', now()),
  ('12100000-0000-0000-0000-0000000000a3','mgr121b@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e1','m1@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e2','m2@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e3','m3@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e4','m4@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e5','m5@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e6','m6@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e8','m8@example.com', now()),
  ('12100000-0000-0000-0000-0000000000e9','m9@example.com', now()),
  ('12100000-0000-0000-0000-0000000000ea','m10@example.com', now()),
  ('12100000-0000-0000-0000-0000000000eb','m11@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like '12100000%';

insert into studios (id, name, slug, timezone, currency, country, status) values
  ('12100000-0000-0000-0000-000000000001','Credit Studio','credit121','Asia/Manila','PHP','PH','active'),
  ('12100000-0000-0000-0000-000000000002','Other Studio','other121','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, require_waiver) values
  ('12100000-0000-0000-0000-000000000001', false), ('12100000-0000-0000-0000-000000000002', false);
insert into locations (id, studio_id, name, is_primary) values
  ('12100000-0000-0000-0000-00000000000a','12100000-0000-0000-0000-000000000001','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('12100000-0000-0000-0000-00000000b001','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000000a','Studio',8);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('12100000-0000-0000-0000-0000000005a1','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000a1','owner121@example.com','owner'),
  ('12100000-0000-0000-0000-0000000005a2','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000a2','desk121@example.com','front_desk'),
  ('12100000-0000-0000-0000-0000000005a3','12100000-0000-0000-0000-000000000002','12100000-0000-0000-0000-0000000000a3','mgr121b@example.com','manager');
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  ('12100000-0000-0000-0000-000000000001','xendit','v1.x','v1.y', encode(digest('tok121','sha256'),'hex'),
   'tok0', true, '12100000-0000-0000-0000-0000000000a1');

insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days,
                              credits_per_period, billing_interval, visibility, status, max_sold) values
  ('12100000-0000-0000-0000-0000000cc001','12100000-0000-0000-0000-000000000001','Intro Offer','trial',179900,'PHP',3,14,null,null,'public','active',null),
  ('12100000-0000-0000-0000-0000000cc002','12100000-0000-0000-0000-000000000001','10-Class Pack','class_pack',100000,'PHP',10,60,null,null,'public','active',null),
  ('12100000-0000-0000-0000-0000000cc003','12100000-0000-0000-0000-000000000001','Unlimited Monthly','recurring',200000,'PHP',null,null,null,'month','public','active',null),
  ('12100000-0000-0000-0000-0000000cc004','12100000-0000-0000-0000-000000000001','Drop-in','drop_in',15000,'PHP',1,30,null,null,'public','active',null),
  ('12100000-0000-0000-0000-0000000cc005','12100000-0000-0000-0000-000000000001','Founding','class_pack',50000,'PHP',5,30,null,null,'public','active',1);
-- Decision 117: 20% off the Intro Offer (179900 -> 143900, ₱360 off).
insert into plan_promotions (studio_id, name, pct, starts_on, ends_on, plan_ids) values
  ('12100000-0000-0000-0000-000000000001','Launch',20, t_today() - 1, t_today() + 10,
   array['12100000-0000-0000-0000-0000000cc001']::uuid[]);

insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('12100000-0000-0000-0000-00000000dd01','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e1','Mari','One','m1@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd02','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e2','Bea','Two','m2@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd03','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e3','Cai','Three','m3@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd04','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e4','Dia','Four','m4@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd05','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e5','Eli','Five','m5@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd06','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e6','Fay','Six','m6@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd07','12100000-0000-0000-0000-000000000001',null,'Gus','Walkin','m7@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e8','Francis','Eight','m8@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd09','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000e9','Vargas','Nine','m9@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd0a','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000ea','Ivo','Ten','m10@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd0b','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000000eb','Joy','Eleven','m11@example.com','active'),
  ('12100000-0000-0000-0000-00000000dd99','12100000-0000-0000-0000-000000000002',null,'Ola','Elsewhere','o99@example.com','active');

-- Credits: reservation and gift.
insert into member_credits (studio_id, member_id, amount_cents, currency, reason, created_at) values
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd01',50000,'PHP','reservation_credit', now() - interval '3 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd01',50000,'PHP','reservation_credit', now() - interval '2 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd02',20000,'PHP','reservation_credit', now() - interval '2 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd03',100000,'PHP','gift_credit', now() - interval '2 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd04',10000,'PHP','reservation_credit', now() - interval '2 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd05',200000,'PHP','reservation_credit', now() - interval '2 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd08',50000,'PHP','reservation_credit', now() - interval '5 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd08',30000,'PHP','gift_credit', now() - interval '4 days'),
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd0a',200000,'PHP','reservation_credit', now() - interval '2 days');

-- Codes: 10% shared on the pack, and a 100% shared on the pack (online only).
select t_as('12100000-0000-0000-0000-0000000000a1');
select set_config('t.code10', (discount_code_create_shared('12100000-0000-0000-0000-000000000001','DESK10','Desk ten',10,
  t_today() - 1, t_today() + 10, array['12100000-0000-0000-0000-0000000cc002']::uuid[], 20) ->> 'batch_id'), false);
select set_config('t.code100', (discount_code_create_shared('12100000-0000-0000-0000-000000000001','FREE100','All free',100,
  t_today() - 1, t_today() + 10, array['12100000-0000-0000-0000-0000000cc002']::uuid[], 20) ->> 'batch_id'), false);
select t_reset();

-- =============================================================================
-- 1. The Mari case: Intro Offer on sale, ₱1,000 credit, ₱439 GCash.
-- =============================================================================
select set_config('t.p1', t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd01',
  '12100000-0000-0000-0000-0000000cc001', 43900, 'gcash', 100000), false);
select expect_true('1 the sale is recorded', current_setting('t.p1') not like 'ERR:%');
select expect_num('1 the payment is the rest collected (₱439)', (select amount_cents from payments where id = current_setting('t.p1')::uuid), 43900);
select expect_num('1 the credit used is on the payment', (select credit_applied_cents from payments where id = current_setting('t.p1')::uuid), 100000);
select expect_text('1 GCash is the method', (select method from payments where id = current_setting('t.p1')::uuid), 'gcash');
select expect_true('1 the promotion is recorded even though credit paid part of it',
  (select promotion_id is not null and discount_cents = 36000 and list_price_cents = 179900 from payments where id = current_setting('t.p1')::uuid));
select expect_num('1 the membership price is the sale price', (select ms.price_cents from payments p join memberships ms on ms.id = p.membership_id where p.id = current_setting('t.p1')::uuid), 143900);
select expect_num('1 the credit is spent', t_avail('12100000-0000-0000-0000-00000000dd01'), 0);
select expect_num('1 one plan_purchased email', t_emails('12100000-0000-0000-0000-00000000dd01','plan_purchased'), 1);
select expect_text('1 the paid line', t_payload('12100000-0000-0000-0000-00000000dd01','plan_purchased','paid_line'),
  'Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)');
select expect_text('1 a new plan reads ready', t_payload('12100000-0000-0000-0000-00000000dd01','plan_purchased','plan_status'), 'ready 🎀');
select expect_text('1 the credits line', t_payload('12100000-0000-0000-0000-00000000dd01','plan_purchased','credits_line'), '3 classes');
select expect_true('1 the valid line', t_payload('12100000-0000-0000-0000-00000000dd01','plan_purchased','valid_line') like 'Valid from % to %');
select expect_true('1 the receipt link', t_payload('12100000-0000-0000-0000-00000000dd01','plan_purchased','receipt_url') like '%/receipts/' || current_setting('t.p1') || '.pdf');
select expect_num('1 the member wallet shows the credit used',
  (select (x ->> 'credit_applied_cents')::int from jsonb_array_elements(
     (select member_wallet('12100000-0000-0000-0000-000000000001') from (select t_as('12100000-0000-0000-0000-0000000000e1')) s) -> 'payments') x
    where x ->> 'id' = current_setting('t.p1')), 100000);
select t_reset();
select expect_num('1 Sales counts the credit used',
  (select (sales_totals('12100000-0000-0000-0000-000000000001', t_today() - 1, t_today() + 1, null) -> 'credit_used' ->> 'total_cents')::int
     from (select t_as('12100000-0000-0000-0000-0000000000a1')) s), 100000);
select t_reset();

-- Intro eligibility still refuses with credit (Decision 62), and nothing is spent.
insert into member_credits (studio_id, member_id, amount_cents, currency, reason) values
  ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd01',30000,'PHP','reservation_credit');
select expect_true('1 a second intro offer is still refused',
  t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd01',
    '12100000-0000-0000-0000-0000000cc001', 113900, 'gcash', 30000) like 'ERR:PT409:%');
select expect_num('1 the refused sale spent no credit', t_avail('12100000-0000-0000-0000-00000000dd01'), 30000);

-- =============================================================================
-- 2. Code plus partial credit.
-- =============================================================================
select set_config('t.p2', t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd02',
  '12100000-0000-0000-0000-0000000cc002', 0, 'cash', 20000, 'DESK10'), false);
select expect_true('2 the code sale is recorded', current_setting('t.p2') not like 'ERR:%');
select expect_num('2 credit comes off after the code (₱900 less ₱200)', (select amount_cents from payments where id = current_setting('t.p2')::uuid), 70000);
select expect_true('2 the code is recorded on the payment',
  (select discount_code_use_id is not null and discount_cents = 10000 and credit_applied_cents = 20000 from payments where id = current_setting('t.p2')::uuid));
select expect_text('2 the paid line', t_payload('12100000-0000-0000-0000-00000000dd02','plan_purchased','paid_line'),
  'Paid ₱700 in cash, with ₱200 credit and code DESK10 (₱100 off)');

-- =============================================================================
-- 3. Full credit: a credit-sourced payment with no method.
-- =============================================================================
select set_config('t.p3', t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd03',
  '12100000-0000-0000-0000-0000000cc002', 0, 'cash', 100000), false);
select expect_true('3 full credit: source credit, no method, amount the price',
  (select source = 'credit' and method is null and amount_cents = 100000 and credit_applied_cents = 100000
     from payments where id = current_setting('t.p3')::uuid));
select expect_num('3 the gift credit is spent', t_avail('12100000-0000-0000-0000-00000000dd03'), 0);
select expect_text('3 the paid line', t_payload('12100000-0000-0000-0000-00000000dd03','plan_purchased','paid_line'), 'Paid with ₱1,000 credit');

-- =============================================================================
-- 4. Credit never exceeds the balance or the price; caps still refuse.
-- =============================================================================
select expect_true('4 more credit than the balance is refused',
  t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd04',
    '12100000-0000-0000-0000-0000000cc002', 80000, 'cash', 20000) like 'ERR:PT409:They have only%');
select expect_true('4 more credit than the code price is refused',
  t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd05',
    '12100000-0000-0000-0000-0000000cc002', 0, 'cash', 95000, 'DESK10') like 'ERR:PT400:%');
select expect_num('4 nothing spent on a refusal', t_avail('12100000-0000-0000-0000-00000000dd05'), 200000);
-- Decision 24 (a): Founding is capped at one ever sold.
select expect_true('4 the first Founding sells', t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd06',
  '12100000-0000-0000-0000-0000000cc005', 50000, 'cash', 0) not like 'ERR:%');
select expect_true('4 a sold-out plan is refused even with credit',
  t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd05',
    '12100000-0000-0000-0000-0000000cc005', 0, 'cash', 50000) like 'ERR:PT410:%');
select expect_num('4 still nothing spent', t_avail('12100000-0000-0000-0000-00000000dd05'), 200000);

-- =============================================================================
-- 5. Renewal: a second recurring payment renews; the email says renewed.
-- =============================================================================
select set_config('t.r1', t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd06',
  '12100000-0000-0000-0000-0000000cc003', 200000, 'cash', 0), false);
select set_config('t.r2', t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd06',
  '12100000-0000-0000-0000-0000000cc003', 200000, 'cash', 0), false);
select expect_num('5 one email per purchase (Founding + two monthly)', t_emails('12100000-0000-0000-0000-00000000dd06','plan_purchased'), 3);
select expect_text('5 the renewal says renewed',
  (select payload ->> 'plan_status' from notifications where dedupe_key = 'plan_purchased:' || current_setting('t.r2')), 'renewed');
select expect_text('5 the first monthly says ready',
  (select payload ->> 'plan_status' from notifications where dedupe_key = 'plan_purchased:' || current_setting('t.r1')), 'ready 🎀');
select expect_text('5 unlimited credits line', (select payload ->> 'credits_line' from notifications where dedupe_key = 'plan_purchased:' || current_setting('t.r1')), 'Unlimited classes');
select expect_true('5 a recurring plan says when it renews',
  (select payload ->> 'valid_line' from notifications where dedupe_key = 'plan_purchased:' || current_setting('t.r1')) like 'Renews %');
select expect_text('5 the renewal subject renders',
  (select r.subject from notifications n, render_notification(n.id) r where n.dedupe_key = 'plan_purchased:' || current_setting('t.r2')),
  'Your Unlimited Monthly is renewed');
select expect_true('5 the new-plan subject renders with nothing stripped',
  (select r.subject = 'Your Unlimited Monthly is ready 🎀' and coalesce(array_length(r.stripped, 1), 0) = 0
     from notifications n, render_notification(n.id) r where n.dedupe_key = 'plan_purchased:' || current_setting('t.r1')));
-- A member with no account gets no email.
select t_sell('12100000-0000-0000-0000-0000000000a2','12100000-0000-0000-0000-00000000dd07',
  '12100000-0000-0000-0000-0000000cc002', 100000, 'cash', 0);
select expect_num('5 no email to a member without an account', t_emails('12100000-0000-0000-0000-00000000dd07','plan_purchased'), 0);
select expect_num('5 never twice for one payment',
  (select max(c) from (select count(*) c from notifications where template_key = 'plan_purchased'
      and studio_id = '12100000-0000-0000-0000-000000000001' group by dedupe_key) x), 1);

-- =============================================================================
-- 6. The online paths: checkout, full credit, 100% code, guest, gift.
-- =============================================================================
-- Member online checkout (Ivo has ₱2,000 credit; buys the pack partly by credit, online).
select t_as('12100000-0000-0000-0000-0000000000eb');
select set_config('t.x1', (select purchase_id::text from xendit_begin_purchase('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000cc002')), false);
select t_reset();
select xendit_activate_success_internal(current_setting('t.x1')::uuid, 'py_121_1');
select expect_num('6 online checkout: one plan_purchased', t_emails('12100000-0000-0000-0000-00000000dd0b','plan_purchased'), 1);
select expect_text('6 online paid line', t_payload('12100000-0000-0000-0000-00000000dd0b','plan_purchased','paid_line'), 'Paid ₱1,000 online');
select xendit_activate_success_internal(current_setting('t.x1')::uuid, 'py_121_1');
select expect_num('6 a replayed success sends no second email', t_emails('12100000-0000-0000-0000-00000000dd0b','plan_purchased'), 1);
-- Full credit online (Ivo10 has ₱2,000 credit).
select t_as('12100000-0000-0000-0000-0000000000ea');
select xendit_begin_purchase('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000cc002');
select t_reset();
select expect_num('6 full-credit completion: one plan_purchased', t_emails('12100000-0000-0000-0000-00000000dd0a','plan_purchased'), 1);
select expect_true('6 full credit: the payment records the credit used',
  (select credit_applied_cents = 100000 and source = 'credit' from payments where member_id = '12100000-0000-0000-0000-00000000dd0a'));
select expect_text('6 full credit paid line', t_payload('12100000-0000-0000-0000-00000000dd0a','plan_purchased','paid_line'), 'Paid with ₱1,000 credit');
-- 100% code online (Mari, no credit left beyond ₱300 used first? use Bea's leftover = 0).
select t_as('12100000-0000-0000-0000-0000000000e2');
select xendit_begin_purchase('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000cc002','FREE100');
select t_reset();
select expect_num('6 a 100% code sends one plan_purchased', t_emails('12100000-0000-0000-0000-00000000dd02','plan_purchased'), 2);
select expect_text('6 the 100% code paid line', t_payload('12100000-0000-0000-0000-00000000dd02','plan_purchased','paid_line'),
  'Free with code FREE100 (₱1,000 off)');
-- Guest /buy: held under the email, no plan_purchased.
insert into xendit_purchases (id, studio_id, plan_id, amount_cents, currency, status, buyer_email, buyer_name)
values ('12100000-0000-0000-0000-0000000fa001','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000cc002',
        100000,'PHP','pending','newguest121@example.com','New Guest');
select xendit_activate_success_internal('12100000-0000-0000-0000-0000000fa001', 'py_121_g');
select expect_num('6 a guest /buy sends no plan_purchased',
  (select count(*) from notifications where template_key = 'plan_purchased' and payload ->> 'plan_name' = '10-Class Pack'
      and member_id is null), 0);
select expect_num('6 the guest gets the waiting email',
  (select count(*) from notifications where dedupe_key = 'plan_waiting_claim:12100000-0000-0000-0000-0000000fa001'), 1);
-- Guest /buy matching an existing account: plan_in_account, not plan_purchased.
insert into xendit_purchases (id, studio_id, plan_id, amount_cents, currency, status, buyer_email, buyer_name)
values ('12100000-0000-0000-0000-0000000fa002','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-0000000cc002',
        100000,'PHP','pending','m9@example.com','Vargas Nine');
select xendit_activate_success_internal('12100000-0000-0000-0000-0000000fa002', 'py_121_h');
select expect_num('6 an attached guest buy sends plan_in_account', t_emails('12100000-0000-0000-0000-00000000dd09','plan_in_account'), 1);
select expect_num('6 and no plan_purchased', t_emails('12100000-0000-0000-0000-00000000dd09','plan_purchased'), 0);
-- Gift: the gift emails only.
insert into gift_cards (id, studio_id, amount_cents, currency, status, buyer_email, buyer_name, recipient_email, recipient_name, buyer_member_id)
values ('12100000-0000-0000-0000-0000000fb001','12100000-0000-0000-0000-000000000001',100000,'PHP','pending',
        'm6@example.com','Fay','friend121@example.com','Friend','12100000-0000-0000-0000-00000000dd06');
insert into xendit_purchases (id, studio_id, member_id, gift_card_id, amount_cents, currency, status)
values ('12100000-0000-0000-0000-0000000fa003','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000dd06',
        '12100000-0000-0000-0000-0000000fb001',100000,'PHP','pending');
select xendit_activate_success_internal('12100000-0000-0000-0000-0000000fa003', 'py_121_gift');
select expect_num('6 a gift sends the gift receipt', t_emails('12100000-0000-0000-0000-00000000dd06','gift_card_receipt'), 1);
select expect_num('6 and no plan_purchased for the gift', t_emails('12100000-0000-0000-0000-00000000dd06','plan_purchased'), 3);

-- =============================================================================
-- 7. The instructor desk sale and the staff booking sheet drop-in (Dia has no
--    plan, so book_class makes her seat a drop-in).
-- =============================================================================
insert into class_occurrences (id, studio_id, location_id, room_id, name, capacity, starts_at, ends_at, status)
values ('12100000-0000-0000-0000-00000000c001','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000000a',
        '12100000-0000-0000-0000-00000000b001','Reformer Flow',8, now() + interval '3 hours', now() + interval '4 hours','scheduled'),
       ('12100000-0000-0000-0000-00000000c002','12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000000a',
        '12100000-0000-0000-0000-00000000b001','Reformer Sculpt',8, now() + interval '5 hours', now() + interval '6 hours','scheduled');
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source)
values ('12100000-0000-0000-0000-000000000001','12100000-0000-0000-0000-00000000c001','12100000-0000-0000-0000-00000000dd05','booked','drop_in');
select t_as('12100000-0000-0000-0000-0000000000a1');
select expect_num('7 the desk reader returns the member credit',
  desk_member_credit('12100000-0000-0000-0000-00000000c001','12100000-0000-0000-0000-00000000dd05'), 200000);
select set_config('t.s1', (sell_plan_at_desk('12100000-0000-0000-0000-00000000c001','12100000-0000-0000-0000-00000000dd05',
  '12100000-0000-0000-0000-0000000cc002','gcash','g-121',false,null,30000) ->> 'payment_id'), false);
select t_reset();
select expect_true('7 the desk sale used the credit and collected the rest',
  (select credit_applied_cents = 30000 and amount_cents = 70000 from payments where id = current_setting('t.s1')::uuid));
select expect_num('7 the desk sale sent one email',
  (select count(*) from notifications where dedupe_key = 'plan_purchased:' || current_setting('t.s1')), 1);
select t_as('12100000-0000-0000-0000-0000000000a2');
select expect_true('7 the booking sheet drop-in books',
  (staff_book_member('12100000-0000-0000-0000-00000000dd04','12100000-0000-0000-0000-00000000c002',
     jsonb_build_object('kind','drop_in_paid','method','cash','amount_cents',5000,'credit_cents',10000)) ->> 'ok')::boolean);
select t_reset();
select expect_true('7 the drop-in payment carries the credit',
  (select credit_applied_cents = 10000 and amount_cents = 5000 from payments p join bookings b on b.id = p.booking_id
    where b.occurrence_id = '12100000-0000-0000-0000-00000000c002'));
select expect_num('7 the drop-in sends no plan email',
  (select count(*) from notifications n join payments p on n.dedupe_key = 'plan_purchased:' || p.id::text
     join bookings b on b.id = p.booking_id where b.occurrence_id = '12100000-0000-0000-0000-00000000c002'), 0);

-- =============================================================================
-- 8. Transfer credit.
-- =============================================================================
select expect_text('8 front desk cannot transfer', t_call('12100000-0000-0000-0000-0000000000a2',
  $q$select credit_transfer('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-00000000dd09',10000,'x')$q$), 'ERR:PT403');
select expect_text('8 another studio''s manager cannot transfer', t_call('12100000-0000-0000-0000-0000000000a3',
  $q$select credit_transfer('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-00000000dd09',10000,'x')$q$), 'ERR:PT403');
select expect_text('8 it cannot cross studios', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_transfer('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-00000000dd99',10000,'x')$q$), 'ERR:PT403');
select expect_text('8 a reason is required', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_transfer('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-00000000dd09',10000,'  ')$q$), 'ERR:PT400');
select expect_text('8 it cannot exceed the balance', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_transfer('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-00000000dd09',90000,'at her request')$q$), 'ERR:PT409');
select expect_text('8 the owner transfers ₱600', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_transfer('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-00000000dd09',60000,'at her request')$q$), 'ok');
select expect_num('8 the sender keeps ₱200', t_avail('12100000-0000-0000-0000-00000000dd08'), 20000);
select expect_num('8 the receiver has ₱600', t_avail('12100000-0000-0000-0000-00000000dd09'), 60000);
select expect_true('8 the types move with the credit (₱500 reservation, ₱100 gift)',
  (select array_agg(reason || ':' || amount_cents order by reason) = array['gift_credit:10000','reservation_credit:50000']
     from member_credits where member_id = '12100000-0000-0000-0000-00000000dd09' and voided_at is null));
select expect_true('8 the receiver rows link back to the voided originals',
  (select bool_and(src.voided_at is not null and src.member_id = '12100000-0000-0000-0000-00000000dd08')
     from member_credits mc join member_credits src on src.id = mc.source_credit_id
    where mc.member_id = '12100000-0000-0000-0000-00000000dd09'));
select expect_true('8 the sender remainder is a re-issue of the gift credit',
  (select count(*) = 1 from member_credits where member_id = '12100000-0000-0000-0000-00000000dd08'
      and voided_at is null and reason = 'gift_credit' and amount_cents = 20000 and source_credit_id is not null));
select expect_true('8 no credit row was edited down (only voided or new)',
  (select bool_and(used_cents = 0) from member_credits where member_id in
     ('12100000-0000-0000-0000-00000000dd08','12100000-0000-0000-0000-00000000dd09')));
select expect_num('8 audit out and in',
  (select count(*) from audit_logs where action in ('member.credit_transferred_out','member.credit_transferred_in')
      and studio_id = '12100000-0000-0000-0000-000000000001'), 2);
select expect_num('8 the sender is emailed', t_emails('12100000-0000-0000-0000-00000000dd08','credit_transferred_out'), 1);
select expect_num('8 the receiver is emailed', t_emails('12100000-0000-0000-0000-00000000dd09','credit_transferred_in'), 1);
select expect_true('8 the transfer emails render with nothing stripped',
  (select bool_and(coalesce(array_length(r.stripped, 1), 0) = 0) from notifications n, render_notification(n.id) r
    where n.template_key in ('credit_transferred_out','credit_transferred_in') and n.studio_id = '12100000-0000-0000-0000-000000000001'));
select expect_text('8 the out subject',
  (select r.subject from notifications n, render_notification(n.id) r
    where n.template_key = 'credit_transferred_out' and n.member_id = '12100000-0000-0000-0000-00000000dd08'),
  'Your ₱600 credit has been sent to Vargas');

-- =============================================================================
-- 9. Add and remove credit.
-- =============================================================================
select expect_text('9 front desk cannot add', t_call('12100000-0000-0000-0000-0000000000a2',
  $q$select credit_add('12100000-0000-0000-0000-00000000dd09',25000,'goodwill')$q$), 'ERR:PT403');
select expect_text('9 a reason is required to add', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_add('12100000-0000-0000-0000-00000000dd09',25000,'')$q$), 'ERR:PT400');
select expect_text('9 the owner adds ₱250', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_add('12100000-0000-0000-0000-00000000dd09',25000,'goodwill','Thank you for your patience.')$q$), 'ok');
select expect_num('9 studio credit is stored', (select sum(amount_cents) from member_credits
  where member_id = '12100000-0000-0000-0000-00000000dd09' and reason = 'studio_credit'), 25000);
select expect_num('9 the balance includes it', t_avail('12100000-0000-0000-0000-00000000dd09'), 85000);
select expect_num('9 the added email', t_emails('12100000-0000-0000-0000-00000000dd09','credit_added'), 1);
select expect_text('9 the added subject',
  (select r.subject from notifications n, render_notification(n.id) r
    where n.template_key = 'credit_added' and n.member_id = '12100000-0000-0000-0000-00000000dd09'),
  '₱250 studio credit has been added to your account');
select expect_true('9 the note reaches the member',
  (select r.html_body like '%Thank you for your patience.%' from notifications n, render_notification(n.id) r
    where n.template_key = 'credit_added' and n.member_id = '12100000-0000-0000-0000-00000000dd09'));
select expect_text('9 front desk cannot remove', t_call('12100000-0000-0000-0000-0000000000a2',
  $q$select credit_remove('12100000-0000-0000-0000-00000000dd09',10000,'mistake')$q$), 'ERR:PT403');
select expect_text('9 a reason is required to remove', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_remove('12100000-0000-0000-0000-00000000dd09',10000,null)$q$), 'ERR:PT400');
select expect_text('9 cannot remove more than is unused', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_remove('12100000-0000-0000-0000-00000000dd09',90000,'mistake')$q$), 'ERR:PT409');
select expect_text('9 the owner removes ₱100', t_call('12100000-0000-0000-0000-0000000000a1',
  $q$select credit_remove('12100000-0000-0000-0000-00000000dd09',10000,'typed twice')$q$), 'ok');
select expect_num('9 the balance drops by ₱100', t_avail('12100000-0000-0000-0000-00000000dd09'), 75000);
select expect_num('9 remove sends no email',
  (select count(*) from notifications where member_id = '12100000-0000-0000-0000-00000000dd09'
      and template_key not in ('credit_transferred_in','credit_added','plan_in_account')), 0);
-- Spent credit cannot be removed: Mari's spent credits stay spent.
select expect_num('9 used credit is never voided by remove',
  (select count(*) from member_credits where voided_at is not null and used_cents > 0
      and studio_id = '12100000-0000-0000-0000-000000000001'), 0);

-- =============================================================================
-- 10. The Journey shows the credit rows.
-- =============================================================================
select t_as('12100000-0000-0000-0000-0000000000a1');
select expect_true('10 Journey: received, added and removed rows',
  (select count(*) filter (where kind = 'credit_received') = 1
      and count(*) filter (where kind = 'credit_added_studio') = 1
      and count(*) filter (where kind = 'credit_removed') = 1
     from member_activity('12100000-0000-0000-0000-00000000dd09', t_today() - 30, t_today() + 1)));
select expect_text('10 the sender row names the receiver',
  (select title from member_activity('12100000-0000-0000-0000-00000000dd08', t_today() - 30, t_today() + 1) where kind = 'credit_sent'),
  'Credit sent to Vargas');
select t_reset();
select t_as('12100000-0000-0000-0000-0000000000e9');
select expect_true('10 the member sees the row without the staff reason',
  (select detail is null and amount_cents = 60000 from member_activity('12100000-0000-0000-0000-00000000dd09', t_today() - 30, t_today() + 1)
    where kind = 'credit_received'));
select t_reset();

-- =============================================================================
-- 11. Anon stays exactly fifteen.
-- =============================================================================
select expect_num('11 anon surface EXACTLY FIFTEEN',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%' and p.proname not in ('call_jsonb')), 15);
select expect_true('11 the new functions are not anon',
  not has_function_privilege('anon', 'credit_transfer(uuid,uuid,integer,text)', 'execute')
  and not has_function_privilege('anon', 'credit_add(uuid,integer,text,text)', 'execute')
  and not has_function_privilege('anon', 'desk_member_credit(uuid,uuid)', 'execute')
  and not has_function_privilege('authenticated', 'queue_plan_purchased_run(uuid,boolean)', 'execute'));

select 'desk_credit_test PASS' as result;
