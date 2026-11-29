-- Decision 121 (a) (Step 14e): a Barkada (group) purchase sends plan_purchased
-- to the buyer once, with {group_line}; every other plan renders {group_line}
-- empty with no leftover token. UUID space 14e1.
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

-- A desk sale as the front desk; returns the payment id, or ERR:<sqlstate>:<message>.
create or replace function t_sell(p_member uuid, p_plan uuid, p_amount int) returns text language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claim.sub', '14e10000-0000-0000-0000-0000000000a2', true);
  set local role authenticated;
  v := record_manual_payment('14e10000-0000-0000-0000-000000000001', p_member, 'plan', p_amount, 'cash',
         p_plan, null, null, null, 'ref-14e', now(), null, null, 0);
  reset role;
  return v ->> 'payment_id';
exception when others then
  return 'ERR:' || sqlstate || ':' || sqlerrm;
end $$;

-- ---- Fixtures ----------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at) values
  ('14e10000-0000-0000-0000-0000000000a2','desk14e@example.com', now()),
  ('14e10000-0000-0000-0000-0000000000e1','host14e@example.com', now()),
  ('14e10000-0000-0000-0000-0000000000e2','pack14e@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like '14e10000%';
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('14e10000-0000-0000-0000-000000000001','Group Studio','group14e','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, require_waiver) values ('14e10000-0000-0000-0000-000000000001', false);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('14e10000-0000-0000-0000-0000000005a2','14e10000-0000-0000-0000-000000000001',
   '14e10000-0000-0000-0000-0000000000a2','desk14e@example.com','front_desk');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days,
                              group_size, group_book_within_days, visibility, status) values
  ('14e10000-0000-0000-0000-0000000cc001','14e10000-0000-0000-0000-000000000001','Barkada 3','group',300000,'PHP',null,null,3,30,'public','active'),
  ('14e10000-0000-0000-0000-0000000cc002','14e10000-0000-0000-0000-000000000001','10-Class Pack','class_pack',100000,'PHP',10,60,null,30,'public','active');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('14e10000-0000-0000-0000-00000000dd01','14e10000-0000-0000-0000-000000000001','14e10000-0000-0000-0000-0000000000e1','Hana','Host','host14e@example.com','active'),
  ('14e10000-0000-0000-0000-00000000dd02','14e10000-0000-0000-0000-000000000001','14e10000-0000-0000-0000-0000000000e2','Pia','Pack','pack14e@example.com','active'),
  ('14e10000-0000-0000-0000-00000000dd03','14e10000-0000-0000-0000-000000000001',null,'Walk','In','walk14e@example.com','active');

-- =============================================================================
-- 1. A Barkada sold at the desk: exactly one plan_purchased with {group_line}.
-- =============================================================================
select set_config('t.g1', t_sell('14e10000-0000-0000-0000-00000000dd01','14e10000-0000-0000-0000-0000000cc001', 300000), false);
select expect_true('1 the Barkada sale is recorded', current_setting('t.g1') not like 'ERR:%');
select expect_true('1 the payment is a group payment',
  (select group_purchase_id is not null and membership_id is null from payments where id = current_setting('t.g1')::uuid));
select expect_num('1 exactly one plan_purchased to the buyer',
  (select count(*) from notifications where member_id = '14e10000-0000-0000-0000-00000000dd01' and template_key = 'plan_purchased'), 1);
select expect_text('1 deduped on the payment',
  (select dedupe_key from notifications where member_id = '14e10000-0000-0000-0000-00000000dd01' and template_key = 'plan_purchased'),
  'plan_purchased:' || current_setting('t.g1'));
select expect_true('1 the group line names the people and the group page',
  (select payload ->> 'group_line' like E'\n\nYour Barkada covers 3 people: you and 2 friends.%'
          and payload ->> 'group_line' like '%/group/%'
     from notifications where member_id = '14e10000-0000-0000-0000-00000000dd01' and template_key = 'plan_purchased'));
select expect_text('1 the credits line',
  (select payload ->> 'credits_line' from notifications where member_id = '14e10000-0000-0000-0000-00000000dd01' and template_key = 'plan_purchased'),
  'One class together for 3 people');
-- Rendered: the line is in both parts, nothing stripped, no token left.
select expect_true('1 rendered text carries the group line, no token left',
  (select r.text_body like '%Your Barkada covers 3 people%' and r.text_body not like '%{%'
          and coalesce(array_length(r.stripped, 1), 0) = 0
     from notifications n, render_notification(n.id) r
    where n.member_id = '14e10000-0000-0000-0000-00000000dd01' and n.template_key = 'plan_purchased'));
select expect_true('1 rendered html carries the group page link, no token left',
  (select r.html_body like '%your group page</a>%' and r.html_body not like '%{group%'
     from notifications n, render_notification(n.id) r
    where n.member_id = '14e10000-0000-0000-0000-00000000dd01' and n.template_key = 'plan_purchased'));
-- Updating the payment status again does not send a second email.
update payments set status = 'succeeded', updated_at = now() where id = current_setting('t.g1')::uuid;
select expect_num('1 still exactly one after another status write',
  (select count(*) from notifications where member_id = '14e10000-0000-0000-0000-00000000dd01' and template_key = 'plan_purchased'), 1);

-- =============================================================================
-- 2. A non-group plan renders {group_line} empty with no leftover token.
-- =============================================================================
select set_config('t.p1', t_sell('14e10000-0000-0000-0000-00000000dd02','14e10000-0000-0000-0000-0000000cc002', 100000), false);
select expect_num('2 one plan_purchased for the pack',
  (select count(*) from notifications where member_id = '14e10000-0000-0000-0000-00000000dd02' and template_key = 'plan_purchased'), 1);
select expect_text('2 group_line is empty',
  (select payload ->> 'group_line' from notifications where member_id = '14e10000-0000-0000-0000-00000000dd02' and template_key = 'plan_purchased'), '');
select expect_true('2 rendered with no group words, no token, nothing stripped',
  (select r.text_body not like '%Barkada%' and r.text_body not like '%{%'
          and r.html_body not like '%{group%' and r.html_body not like '%Barkada%'
          and coalesce(array_length(r.stripped, 1), 0) = 0
     from notifications n, render_notification(n.id) r
    where n.member_id = '14e10000-0000-0000-0000-00000000dd02' and n.template_key = 'plan_purchased'));

-- =============================================================================
-- 3. A Barkada for a member with no account sends nothing; the template has the token.
-- =============================================================================
select t_sell('14e10000-0000-0000-0000-00000000dd03','14e10000-0000-0000-0000-0000000cc001', 300000);
select expect_num('3 no email to a member without an account',
  (select count(*) from notifications where member_id = '14e10000-0000-0000-0000-00000000dd03' and template_key = 'plan_purchased'), 0);
select expect_true('3 the platform default carries {group_line} in both parts',
  (select text_body like '%{group_line}%' and html_body like '%{group_line}%' from notification_templates where key = 'plan_purchased'));
select expect_true('3 the sample context fills group_line (Templates preview renders clean)',
  (template_sample_context('14e10000-0000-0000-0000-000000000001', 'x@example.com', 'X') ? 'group_line'));

\echo 'barkada_email_test: all assertions passed'
