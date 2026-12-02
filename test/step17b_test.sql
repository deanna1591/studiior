-- Step 17b (migration 20260833880000), UUID space 17b0.
--   125 (a): an email reply keeps only what the person wrote.
--   75 (n): a rate card's full house is the TOTAL; a new card needs one.
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_eq(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual,'null'); end if;
end $$;
create or replace function expect_err(label text, sql text, code text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL  %  expected error %, got none', label, code;
exception when others then
  if sqlstate = code then raise notice 'PASS  %  (raised %)', label, code;
  else raise exception 'FAIL  %  expected %, got % %', label, code, sqlstate, sqlerrm; end if;
end $$;

-- =============================================================================
-- 125 (a): the quoted-text cut
-- =============================================================================
-- The exact text Gmail sent on 2 Dec (Deanna's reply on thread 913c8231):
-- the attribution is wrapped inside the angle brackets.
select expect_eq('Gmail: a wrapped attribution is cut, only the typed line is kept',
  inbound_reply_body(E'test mailbox\n\nOn Tue, Dec 1, 2026 at 5:56 PM RPC Pilates Studio <\nnotifications@studiior.app> wrote:\n\n> [image: RPC Pilates Studio]\n>\n> Hi Deanna,\n>\n> Deanna from RPC replied to your message:\n>\n> Test'),
  'test mailbox');
select expect_eq('Gmail: an attribution on one line is cut too',
  inbound_reply_body(E'See you Saturday!\r\n\r\nOn Tue, Dec 1, 2026 at 5:56 PM RPC Pilates Studio <notifications@studiior.app> wrote:\r\n> Hi'),
  'See you Saturday!');
select expect_eq('Gmail: an attribution wrapped over three lines is cut',
  inbound_reply_body(E'Thanks\n\nOn Tue, Dec 1, 2026 at 5:56 PM\nRPC Pilates Studio <notifications@studiior.app>\nwrote:\n\n> Hi'),
  'Thanks');
select expect_eq('Apple Mail: the "On …, at …, … wrote:" attribution is cut, two lines kept',
  inbound_reply_body(E'Can I move to the 9am?\nThank you\n\n\nOn 2 Dec 2026, at 09:15, RPC Pilates Studio <notifications@studiior.app> wrote:\n\n\xef\xbb\xbf\n> Hi Deanna,'),
  E'Can I move to the 9am?\nThank you');
select expect_eq('Outlook: the separator and header block are cut',
  inbound_reply_body(E'Yes please book me in.\n\n________________________________\nFrom: RPC Pilates Studio <notifications@studiior.app>\nSent: Wednesday, December 2, 2026 9:15 AM\nTo: Deanna <deanna@example.com>\nSubject: Re: your message to RPC\n\nHi Deanna,'),
  'Yes please book me in.');
select expect_eq('Outlook: an -----Original Message----- block is cut',
  inbound_reply_body(E'Noted\n-----Original Message-----\nFrom: RPC\nSent: today'),
  'Noted');
select expect_eq('a typed line that starts with "On" but is no attribution is kept',
  inbound_reply_body(E'On Monday I can come at 7.\nSee you then\n\nOn Tue, Dec 1, 2026 at 5:56 PM RPC Pilates Studio <\nnotifications@studiior.app> wrote:\n> x'),
  E'On Monday I can come at 7.\nSee you then');
select expect_eq('a reply with no quote at all is kept whole, trailing blanks trimmed',
  inbound_reply_body(E'Just this\n\n\n'), 'Just this');

-- =============================================================================
-- 75 (n): the rate card
-- =============================================================================
insert into auth.users (id) values ('17b00000-0000-0000-0000-0000000000a1'), ('17b00000-0000-0000-0000-0000000000f1');
insert into profiles (id, email, full_name) values
  ('17b00000-0000-0000-0000-0000000000a1','17b0-owner@example.com','Olive Owner'),
  ('17b00000-0000-0000-0000-0000000000f1','17b0-desk@example.com','Dee Desk');
insert into studios (id, name, slug, timezone, currency, status) values
  ('17b00000-0000-0000-0000-0000000000a0','Card Studio','17b0-s','UTC','PHP','active');
insert into studio_settings (studio_id, guarantees_enabled, flex_enabled, core_min_bookings, checkin_window_enforced)
values ('17b00000-0000-0000-0000-0000000000a0', true, false, 1, false);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('17b00000-0000-0000-0000-0000000005a1','17b00000-0000-0000-0000-0000000000a0','17b00000-0000-0000-0000-0000000000a1','17b0-owner@example.com','owner'),
  ('17b00000-0000-0000-0000-0000000005f1','17b00000-0000-0000-0000-0000000000a0','17b00000-0000-0000-0000-0000000000f1','17b0-desk@example.com','front_desk');
insert into locations (id, studio_id, name, is_primary) values
  ('17b00000-0000-0000-0000-00000000010c','17b00000-0000-0000-0000-0000000000a0','Main', true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, session_kind) values
  ('17b00000-0000-0000-0000-0000000cc001','17b00000-0000-0000-0000-0000000000a0','Reformer',50,6,'group');
insert into instructors (id, studio_id, display_name, status) values
  ('17b00000-0000-0000-0000-0000000a00c1','17b00000-0000-0000-0000-0000000000a0','Anna New','active'),
  ('17b00000-0000-0000-0000-0000000a00c2','17b00000-0000-0000-0000-0000000000a0','Bea Copy','active'),
  ('17b00000-0000-0000-0000-0000000a00c3','17b00000-0000-0000-0000-0000000000a0','Cy Third','active');

-- A card made the way the "Set a new rate" form makes it: the 6th argument is
-- the full-house TOTAL.
select set_config('request.jwt.claim.sub','17b00000-0000-0000-0000-0000000000a1',false);
set role authenticated;
select expect_eq('the form path sets a card',
  set_instructor_rate('17b00000-0000-0000-0000-0000000a00c1', current_date - 30,
    90000, 7500, 2, 140000, 100000, 140000, 160000) ->> 'ok', 'true');
select expect_err('a card with no total is refused by set_instructor_rate',
  $$ select set_instructor_rate('17b00000-0000-0000-0000-0000000a00c3', current_date - 30, 90000, 7500, 2) $$, 'PT422');
reset role;
select expect_eq('...and it stores the total, with no bonus on top',
  (select full_house_total_cents::text || '/' || full_house_bonus_cents::text from instructor_rate_versions
    where instructor_id = '17b00000-0000-0000-0000-0000000a00c1'), '140000/0');
select expect_err('a new card with no total is refused from any path (the table rule)',
  $$ insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, base_rate_cents, full_house_bonus_cents)
     values ('17b00000-0000-0000-0000-0000000000a0','17b00000-0000-0000-0000-0000000a00c3', current_date - 30, 'PHP', 90000, 140000) $$, 'PT422');
select expect_eq('...and nothing was written',
  (select count(*)::text from instructor_rate_versions where instructor_id = '17b00000-0000-0000-0000-0000000a00c3'), '0');
insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, base_rate_cents,
       per_head_rate_cents, per_head_threshold)
values ('17b00000-0000-0000-0000-0000000000a0','17b00000-0000-0000-0000-0000000a00c1', current_date + 400, 'PHP', 90000, 7500, 2);
select expect_eq('a later card with no total still carries the instructor''s earlier total',
  (select full_house_total_cents::text from instructor_rate_versions
    where instructor_id = '17b00000-0000-0000-0000-0000000a00c1' and effective_from = current_date + 400), '140000');

-- A class priced on the form-made card: 6, 4 and 1 heads.
insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, name,
       starts_at, ends_at, capacity, booked_count, status, committed_at, booked_at_cutoff, guarantee_tier, flex)
values ('17b00000-0000-0000-0000-00000000c001','17b00000-0000-0000-0000-0000000000a0','17b00000-0000-0000-0000-00000000010c',
        '17b00000-0000-0000-0000-0000000cc001','17b00000-0000-0000-0000-0000000a00c1','Full',
        now() - interval '3 days', now() - interval '3 days' + interval '50 min', 6, 6, 'scheduled',
        now() - interval '4 days', 6, 'core', false);
select expect_eq('a card from the form prices 6 heads at ₱1,400',
  (compute_class_pay_run('17b00000-0000-0000-0000-00000000c001', 6) ->> 'amount_cents'), '140000');
select expect_eq('...4 heads at ₱1,050',
  (compute_class_pay_run('17b00000-0000-0000-0000-00000000c001', 4) ->> 'amount_cents'), '105000');
select expect_eq('...1 head at ₱900',
  (compute_class_pay_run('17b00000-0000-0000-0000-00000000c001', 1) ->> 'amount_cents'), '90000');

-- "Copy this rate to all" copies the total: the action reads the source card's
-- total and gives it to each colleague through set_instructor_rate.
select set_config('request.jwt.claim.sub','17b00000-0000-0000-0000-0000000000a1',false);
set role authenticated;
select set_instructor_rate('17b00000-0000-0000-0000-0000000a00c2', rv.effective_from, rv.base_rate_cents,
         rv.per_head_rate_cents, rv.per_head_threshold, rv.full_house_total_cents, rv.private_rate_cents,
         rv.duo_rate_cents, rv.trio_rate_cents, rv.pay_tier, 'Copied from a colleague''s rate')
  from instructor_rate_versions rv
 where rv.instructor_id = '17b00000-0000-0000-0000-0000000a00c1' and rv.effective_from = current_date - 30;
reset role;
select expect_eq('Copy to all copies the total (and no bonus)',
  (select full_house_total_cents::text || '/' || full_house_bonus_cents::text from instructor_rate_versions
    where instructor_id = '17b00000-0000-0000-0000-0000000a00c2'), '140000/0');

-- The standard card the form pre-fills.
select set_config('request.jwt.claim.sub','17b00000-0000-0000-0000-0000000000a1',false);
set role authenticated;
select expect_eq('the studio''s standard card is 900 / 75 above 2 / 1,400 / 1,000 / 1,400 / 1,600',
  (select concat_ws('/', r->>'base_rate_cents', r->>'per_head_rate_cents', r->>'per_head_threshold',
          r->>'full_house_total_cents', r->>'private_rate_cents', r->>'duo_rate_cents', r->>'trio_rate_cents', r->>'instructors')
     from studio_standard_rate('17b00000-0000-0000-0000-0000000000a0') r),
  '90000/7500/2/140000/100000/140000/160000/2');
select set_config('request.jwt.claim.sub','17b00000-0000-0000-0000-0000000000f1',false);
select expect_err('front desk cannot read the standard card',
  $$ select studio_standard_rate('17b00000-0000-0000-0000-0000000000a0') $$, 'PT403');
reset role;

-- The anon surface is unchanged: exactly sixteen (the suite's helpers aside).
select expect_eq('anon surface is exactly sixteen',
  (select count(*)::text from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%'), '16');

do $$ begin raise notice 'step17b_test: all assertions passed'; end $$;
