-- =============================================================================
-- Step 25: Decision 132 (a plan's sale window), Decision 133 (coaches join a
-- class, never lead it) and Decision 133 (a) (members cannot write booking rows
-- directly). UUID space c1330000, checked free.
-- Run after `supabase db reset` (run-suites gives it its own database).
-- =============================================================================
--   1. 132: plan_sale_refusal_run says nothing inside the window and the right
--      sentence before and after it; studio_by_slug carries sale_line; the
--      window check constraint holds.
--   2. 132: xendit_begin_purchase and plan_buy_begin refuse outside the window
--      with PT461 and the sentence; a hold begun inside the window activates
--      after the end; a member cannot switch to an ended plan; a membership on
--      an ended plan is untouched.
--   3. 133: a coach (or a Complimentary Team member) is refused on an empty
--      class, on a class with only an unpaid drop-in or a hold, and on their
--      own class; allowed once one member has paid.
--   4. 133: a join booking never counts toward the minimum, the paid count,
--      the start heads or pay heads.
--   5. 133: when the last paying member cancels or moves away, every join seat
--      is released on time, with one join_released email each and an audit
--      row; nothing is owed.
--   6. 133: the waitlist wins the last seat, and a paying member waiting is
--      offered before a coach waiting.
--   7. 133: staff adding a coach to the roster is unchanged (not a join).
--   8. 133: a coach's free first class follows the same rule.
--   9. 133 (a): a member's direct insert is refused and a direct update
--      changes nothing.
--  10. Nothing new is client-reachable; anon is sixteen.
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
-- Run a statement as a signed-in user; returns its jsonb, or {err, msg}.
create or replace function t133_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
-- Same, as anon.
create or replace function t133_anon(sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  set local role anon;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
-- A member's own booking, as book_class returns it.
create or replace function t133_book(p_occ uuid, p_member uuid) returns jsonb language sql as $$
  select to_jsonb(book_class(p_occ, p_member, 'member'));
$$;
create or replace function t133_bk(p_occ uuid, p_member uuid) returns uuid language sql stable as $$
  select id from bookings where occurrence_id = p_occ and member_id = p_member order by booked_at desc limit 1;
$$;

\set S '''c1330000-0000-0000-0000-000000000001'''

insert into auth.users (id) values
  ('c1330000-0000-0000-0000-0000000000a1'),  -- owner
  ('c1330000-0000-0000-0000-0000000000c1'),  -- coach Ana (has a member row and an Unlimited plan)
  ('c1330000-0000-0000-0000-0000000000c2'),  -- coach Bea (a lead, for the free first class)
  ('c1330000-0000-0000-0000-0000000000e1'),  -- Uma, a paying member
  ('c1330000-0000-0000-0000-0000000000e2'),  -- Ula, a paying member
  ('c1330000-0000-0000-0000-0000000000e3'),  -- Tess, on the Complimentary Team plan, not a coach
  ('c1330000-0000-0000-0000-0000000000e4'),  -- Wren, a paying member who waits
  ('c1330000-0000-0000-0000-0000000000e5');  -- Liv, a lead (unpaid drop-in and hold fixtures)
insert into profiles (id, email) select id, id::text || '@example.com' from auth.users where id::text like 'c1330000%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Join Studio', 'c133-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, flex_enabled, flex_min_bookings, time_format,
                             free_first_class_enabled, booking_window_days, waitlist_enabled) values
  (:S, false, true, 2, '12h', true, 30, true);
insert into locations (id, studio_id, name, is_primary) values
  ('c1330000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c1330000-0000-0000-0000-0000000aa0a1', :S, 'c1330000-0000-0000-0000-0000000000a1', 'c133-own@example.com', 'owner', 'active'),
  ('c1330000-0000-0000-0000-0000000aa0c1', :S, 'c1330000-0000-0000-0000-0000000000c1', 'c133-c1@example.com', 'instructor', 'active'),
  ('c1330000-0000-0000-0000-0000000aa0c2', :S, 'c1330000-0000-0000-0000-0000000000c2', 'c133-c2@example.com', 'instructor', 'active'),
  ('c1330000-0000-0000-0000-0000000aa0c3', :S, null, 'c133-c3@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c1330000-0000-0000-0000-0000000d0001', :S, 'c1330000-0000-0000-0000-0000000aa0c1', 'Ana Coach', 'active'),
  ('c1330000-0000-0000-0000-0000000d0002', :S, 'c1330000-0000-0000-0000-0000000aa0c2', 'Bea Coach', 'active'),
  ('c1330000-0000-0000-0000-0000000d0003', :S, 'c1330000-0000-0000-0000-0000000aa0c3', 'Cy Coach', 'active');
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('c1330000-0000-0000-0000-0000000b0001', :S, 'c1330000-0000-0000-0000-00000000000a', 'Studio A', 6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c1330000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);

insert into members (id, studio_id, user_id, first_name, last_name, email, status, joined_on, source, waiver_signed_at) values
  ('c1330000-0000-0000-0000-00000000ad01', :S, 'c1330000-0000-0000-0000-0000000000c1', 'Ana', 'Coach', 'c133-c1@example.com', 'active', current_date - 30, 'walk_in', now()),
  ('c1330000-0000-0000-0000-00000000ad02', :S, 'c1330000-0000-0000-0000-0000000000c2', 'Bea', 'Coach', 'c133-c2@example.com', 'lead', current_date, 'self_signup', now()),
  ('c1330000-0000-0000-0000-00000000ae01', :S, 'c1330000-0000-0000-0000-0000000000e1', 'Uma', 'Paid', 'c133-e1@example.com', 'active', current_date - 30, 'walk_in', now()),
  ('c1330000-0000-0000-0000-00000000ae02', :S, 'c1330000-0000-0000-0000-0000000000e2', 'Ula', 'Paid', 'c133-e2@example.com', 'active', current_date - 30, 'walk_in', now()),
  ('c1330000-0000-0000-0000-00000000ae03', :S, 'c1330000-0000-0000-0000-0000000000e3', 'Tess', 'Team', 'c133-e3@example.com', 'active', current_date - 30, 'walk_in', now()),
  ('c1330000-0000-0000-0000-00000000ae04', :S, 'c1330000-0000-0000-0000-0000000000e4', 'Wren', 'Waits', 'c133-e4@example.com', 'active', current_date - 30, 'walk_in', now()),
  ('c1330000-0000-0000-0000-00000000ae05', :S, 'c1330000-0000-0000-0000-0000000000e5', 'Liv', 'Lead', 'c133-e5@example.com', 'lead', current_date, 'self_signup', now());

-- Plans: Unlimited (no window), the Complimentary Team plan (staff only, free),
-- and four windowed packs: on sale inside a window, not yet, ended, and one the
-- hold test ends mid-checkout.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, credits, validity_days, visibility, status, sale_starts_at, sale_ends_at) values
  ('c1330000-0000-0000-0000-0000000f0001', :S, 'Unlimited', 'recurring', 500000, 'PHP', 'month', null, null, 'public', 'active', null, null),
  ('c1330000-0000-0000-0000-0000000f0002', :S, 'Complimentary Team', 'recurring', 0, 'PHP', 'month', null, null, 'staff_only', 'active', null, null),
  ('c1330000-0000-0000-0000-0000000f0003', :S, 'Holiday Pack', 'class_pack', 300000, 'PHP', null, 5, 60, 'public', 'active', now() - interval '1 day', now() + interval '10 days'),
  ('c1330000-0000-0000-0000-0000000f0004', :S, 'New Year Pack', 'class_pack', 300000, 'PHP', null, 5, 60, 'public', 'active',
     ((((now() at time zone 'Asia/Manila')::date + 10) + time '09:00') at time zone 'Asia/Manila'), null),
  ('c1330000-0000-0000-0000-0000000f0005', :S, 'Summer Pack', 'class_pack', 300000, 'PHP', null, 5, 60, 'public', 'active', now() - interval '30 days', now() - interval '1 day'),
  ('c1330000-0000-0000-0000-0000000f0006', :S, 'Flash Pack', 'class_pack', 300000, 'PHP', null, 5, 60, 'public', 'active', null, now() + interval '1 day');

insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on) values
  ('c1330000-0000-0000-0000-0000000f1001', :S, 'c1330000-0000-0000-0000-00000000ad01', 'c1330000-0000-0000-0000-0000000f0001', 'active', 500000, 'PHP', current_date - 30, null, null),
  ('c1330000-0000-0000-0000-0000000f1002', :S, 'c1330000-0000-0000-0000-00000000ae01', 'c1330000-0000-0000-0000-0000000f0001', 'active', 500000, 'PHP', current_date - 30, null, null),
  ('c1330000-0000-0000-0000-0000000f1003', :S, 'c1330000-0000-0000-0000-00000000ae02', 'c1330000-0000-0000-0000-0000000f0001', 'active', 500000, 'PHP', current_date - 30, null, null),
  ('c1330000-0000-0000-0000-0000000f1004', :S, 'c1330000-0000-0000-0000-00000000ae03', 'c1330000-0000-0000-0000-0000000f0002', 'active', 0, 'PHP', current_date - 30, null, null),
  ('c1330000-0000-0000-0000-0000000f1005', :S, 'c1330000-0000-0000-0000-00000000ae04', 'c1330000-0000-0000-0000-0000000f0001', 'active', 500000, 'PHP', current_date - 30, null, null),
  -- Ula also holds the ended Summer Pack: it must stay exactly as it was.
  ('c1330000-0000-0000-0000-0000000f1006', :S, 'c1330000-0000-0000-0000-00000000ae02', 'c1330000-0000-0000-0000-0000000f0005', 'active', 300000, 'PHP', current_date - 20, 5, current_date + 40);

insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  (:S, 'xendit', 'v1.opaque-secret', 'v1.opaque-token',
   encode(digest('goodtoken133', 'sha256'), 'hex'), 'tok3', true, 'c1330000-0000-0000-0000-0000000000a1');

-- Classes, all taught by Cy unless named. Flex classes have a minimum of 2.
--   J1 flex: the join rule and the release on cancel.   J2 flex: release on a move.
--   J3 flex: the move's target.                          J4 core cap 2: the waitlist.
--   J5 core cap 2: waitlist order.                       OWN: Ana teaches it.
--   F1 core: free first class (empty).                   F2 core: free first (Uma paid).
--   FB core: Bea teaches it.                             SD core: staff add.
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, starts_at, ends_at, capacity, status, staffing, name, flex, minimum_bookings) values
  ('c1330000-0000-0000-0000-0000000c0001', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '3 days', now() + interval '3 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', true, 2),
  ('c1330000-0000-0000-0000-0000000c0002', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '4 days', now() + interval '4 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', true, 2),
  ('c1330000-0000-0000-0000-0000000c0003', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '5 days', now() + interval '5 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', true, 2),
  ('c1330000-0000-0000-0000-0000000c0004', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '6 days', now() + interval '6 days 50 min', 2, 'scheduled', 'assigned', 'Reformer', false, null),
  ('c1330000-0000-0000-0000-0000000c0005', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '7 days', now() + interval '7 days 50 min', 2, 'scheduled', 'assigned', 'Reformer', false, null),
  ('c1330000-0000-0000-0000-000000000c0a', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0001', now() + interval '8 days', now() + interval '8 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', false, null),
  ('c1330000-0000-0000-0000-0000000000f1', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '9 days', now() + interval '9 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', false, null),
  ('c1330000-0000-0000-0000-0000000000f2', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '10 days', now() + interval '10 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', false, null),
  ('c1330000-0000-0000-0000-0000000000fb', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0002', now() + interval '11 days', now() + interval '11 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', false, null),
  ('c1330000-0000-0000-0000-0000000000d1', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() + interval '12 days', now() + interval '12 days 50 min', 6, 'scheduled', 'assigned', 'Reformer', false, null);

-- =============================================================================
-- 1. 132: the refusal sentence, sale_line and the window check
-- =============================================================================
select expect_text('1 a plan with no window is on sale',
  plan_sale_refusal_run('c1330000-0000-0000-0000-0000000f0001'), null);
select expect_text('1 a plan inside its window is on sale',
  plan_sale_refusal_run('c1330000-0000-0000-0000-0000000f0003'), null);
select expect_text('1 a plan past its end says the offer has ended',
  plan_sale_refusal_run('c1330000-0000-0000-0000-0000000f0005'), 'This offer has ended.');
select expect_text('1 a plan before its start says when it starts, in studio time',
  plan_sale_refusal_run('c1330000-0000-0000-0000-0000000f0004'),
  'This offer starts '
  || to_char((now() at time zone 'Asia/Manila')::date + 10, 'FMDD Mon')
  || case when extract(year from (now() at time zone 'Asia/Manila')::date + 10)
               <> extract(year from now() at time zone 'Asia/Manila')
          then to_char((now() at time zone 'Asia/Manila')::date + 10, ' YYYY') else '' end
  || ' at 9:00 AM.');

create temp table t133_slug as select buy as j from studio_by_slug('c133-s', true);
select expect_text('1 studio_by_slug gives an ended plan its sale_line',
  (select p ->> 'sale_line' from t133_slug, jsonb_array_elements(j -> 'plans') p
    where p ->> 'id' = 'c1330000-0000-0000-0000-0000000f0005'), 'This offer has ended.');
select expect_true('1 studio_by_slug gives an on-sale plan no sale_line',
  (select (p -> 'sale_line') = 'null'::jsonb from t133_slug, jsonb_array_elements(j -> 'plans') p
    where p ->> 'id' = 'c1330000-0000-0000-0000-0000000f0003'));
select expect_true('1 studio_by_slug never lists the staff-only Team plan',
  not exists (select 1 from t133_slug, jsonb_array_elements(j -> 'plans') p
               where p ->> 'id' = 'c1330000-0000-0000-0000-0000000f0002'));

do $$ begin
  update membership_plans set sale_starts_at = now() + interval '2 days', sale_ends_at = now() + interval '1 day'
   where id = 'c1330000-0000-0000-0000-0000000f0001';
  raise exception 'BAD  1 an end before the start was accepted';
exception when check_violation then raise notice 'PASS  1 an end before the start is refused by the window check';
end $$;

-- =============================================================================
-- 2. 132: the purchase paths
-- =============================================================================
select expect_text('2 a member buying an ended plan is refused PT461',
  t133_as('c1330000-0000-0000-0000-0000000000e1',
    $q$ select to_jsonb(x) from xendit_begin_purchase('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000f0005') x $q$) ->> 'err', 'PT461');
select expect_text('2 and told the offer has ended',
  t133_as('c1330000-0000-0000-0000-0000000000e1',
    $q$ select to_jsonb(x) from xendit_begin_purchase('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000f0005') x $q$) ->> 'msg', 'This offer has ended.');
select expect_true('2 a member buying a plan not yet on sale is told when it starts',
  (t133_as('c1330000-0000-0000-0000-0000000000e1',
    $q$ select to_jsonb(x) from xendit_begin_purchase('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000f0004') x $q$) ->> 'msg') like 'This offer starts % at 9:00 AM.');
select expect_text('2 a guest buying an ended plan is refused PT461',
  t133_anon($q$ select to_jsonb(x) from plan_buy_begin('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000f0005','Gia Guest','c133-gia@example.com','09171234567') x $q$) ->> 'err', 'PT461');
select expect_text('2 a guest buying a plan not yet on sale is refused PT461',
  t133_anon($q$ select to_jsonb(x) from plan_buy_begin('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000f0004','Gia Guest','c133-gia@example.com','09171234567') x $q$) ->> 'err', 'PT461');
select expect_true('2 a guest can begin a plan inside its window',
  (t133_anon($q$ select to_jsonb(x) from plan_buy_begin('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000f0003','Gia Guest','c133-gia@example.com','09171234567') x $q$) ->> 'purchase_id') is not null);

-- A hold begun inside the window completes after the window ends (88 (e)).
create temp table t133_hold as
  select t133_as('c1330000-0000-0000-0000-0000000000e1',
    $q$ select to_jsonb(x) from xendit_begin_purchase('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000f0006') x $q$) as j;
select expect_true('2 a member begins the Flash Pack while it is on sale',
  (select j ->> 'purchase_id' from t133_hold) is not null);
update membership_plans set sale_ends_at = now() - interval '1 minute'
 where id = 'c1330000-0000-0000-0000-0000000f0006';
select expect_text('2 the Flash Pack has now ended',
  plan_sale_refusal_run('c1330000-0000-0000-0000-0000000f0006'), 'This offer has ended.');
select t133_anon(format($q$ select xendit_webhook(jsonb_build_object('event','payment.succeeded',
   'data', jsonb_build_object('reference_id', %L, 'payment_id', 'c133-pay-1', 'status','SUCCEEDED',
     'amount', %s, 'currency','PHP')), 'goodtoken133') $q$,
   (select j ->> 'purchase_id' from t133_hold),
   (select (j ->> 'amount_cents')::int / 100.0 from t133_hold)));
select expect_num('2 the hold begun inside the window activates after the end',
  (select count(*) from memberships where member_id = 'c1330000-0000-0000-0000-00000000ae01'
      and plan_id = 'c1330000-0000-0000-0000-0000000f0006' and status = 'active'), 1);

select expect_text('2 a member cannot switch to an ended plan',
  plan_change_run('c1330000-0000-0000-0000-0000000f1002', 'switch',
    jsonb_build_object('plan_id', 'c1330000-0000-0000-0000-0000000f0005'), 'member') ->> 'reason', 'plan_not_available');
select expect_true('2 a membership on an ended plan is untouched',
  exists (select 1 from memberships where id = 'c1330000-0000-0000-0000-0000000f1006'
             and status = 'active' and credits_remaining = 5 and price_cents = 300000));

-- =============================================================================
-- 3. 133: who may join, and when
-- =============================================================================
select expect_text('3 a coach is refused on an empty class',
  t133_book('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ad01') ->> 'failure_reason', 'coach_join_first');
select expect_text('3 a Team plan member is refused on an empty class',
  t133_book('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ae03') ->> 'failure_reason', 'coach_join_first');

-- An unpaid drop-in and a checkout hold hold seats but are not paid members.
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, payment_source) values
  ('c1330000-0000-0000-0000-00000000bb01', :S, 'c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ae05', 'booked', 'member', 'drop_in');
select expect_text('3 a coach is refused on a class with only an unpaid drop-in',
  t133_book('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ad01') ->> 'failure_reason', 'coach_join_first');
update bookings set status = 'pending_payment', payment_source = 'drop_in' where id = 'c1330000-0000-0000-0000-00000000bb01';
select expect_text('3 a coach is refused on a class with only a checkout hold',
  t133_book('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ad01') ->> 'failure_reason', 'coach_join_first');
update bookings set status = 'booked' where id = 'c1330000-0000-0000-0000-00000000bb01';

select expect_text('3 a coach cannot join their own class',
  t133_book('c1330000-0000-0000-0000-000000000c0a', 'c1330000-0000-0000-0000-00000000ad01') ->> 'failure_reason', 'coach_own_class');

select expect_text('3 a paying member books the class',
  t133_book('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ae01') ->> 'status', 'booked');
select expect_text('3 the coach can now join',
  t133_book('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ad01') ->> 'status', 'booked');
select expect_text('3 and so can the Team plan member',
  t133_book('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ae03') ->> 'status', 'booked');
select expect_num('3 both are stamped as join bookings, the paying member is not',
  (select count(*) from bookings where occurrence_id = 'c1330000-0000-0000-0000-0000000c0001' and is_join), 2);
select expect_true('3 the paying member is not a join booking',
  not (select is_join from bookings where id = t133_bk('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ae01')));

-- =============================================================================
-- 4. 133: a join booking never counts
-- =============================================================================
select expect_num('4 the paid count is the one paying member',
  occurrence_paid_count_run('c1330000-0000-0000-0000-0000000c0001'), 1);
select expect_num('4 the member paid count is the one paying member',
  occurrence_member_paid_run('c1330000-0000-0000-0000-0000000c0001'), 1);
select expect_true('4 two joins and one member do not reach a minimum of two',
  (select flex_reached_minimum_at is null from class_occurrences where id = 'c1330000-0000-0000-0000-0000000c0001'));
select expect_num('4 pay heads count the one paying member',
  class_seats_used_run('c1330000-0000-0000-0000-0000000c0001'), 1);
-- The start snapshot runs on a committed class that has started: SH began ten
-- minutes ago with one paying member and one join booking.
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, starts_at, ends_at, capacity, status, staffing, name, flex, committed_at) values
  ('c1330000-0000-0000-0000-0000000000e9', :S, 'c1330000-0000-0000-0000-00000000000a', 'c1330000-0000-0000-0000-00000000cc01', 'c1330000-0000-0000-0000-0000000b0001', 'c1330000-0000-0000-0000-0000000d0003', now() - interval '10 min', now() + interval '40 min', 6, 'scheduled', 'assigned', 'Reformer', false, now() - interval '1 day');
insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source, membership_id, is_join) values
  (:S, 'c1330000-0000-0000-0000-0000000000e9', 'c1330000-0000-0000-0000-00000000ae01', 'booked', 'member', 'membership', 'c1330000-0000-0000-0000-0000000f1002', false),
  (:S, 'c1330000-0000-0000-0000-0000000000e9', 'c1330000-0000-0000-0000-00000000ad01', 'booked', 'member', 'membership', 'c1330000-0000-0000-0000-0000000f1001', true);
select snapshot_start_headcount('c1330000-0000-0000-0000-0000000000e9');
select expect_num('4 the start heads count the one paying member',
  (select booked_at_start from class_occurrences where id = 'c1330000-0000-0000-0000-0000000000e9'), 1);
-- Even marked attended, a join seat adds nothing to pay.
update bookings set status = 'attended' where id = t133_bk('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ad01');
select expect_num('4 an attended join booking adds nothing to pay heads',
  class_seats_used_run('c1330000-0000-0000-0000-0000000c0001'), 1);
update bookings set status = 'booked' where id = t133_bk('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ad01');

-- =============================================================================
-- 5. 133: the last paying member leaves
-- =============================================================================
delete from notifications where studio_id = :S;
select expect_true('5 the paying member cancels her own booking',
  (t133_as('c1330000-0000-0000-0000-0000000000e1',
    format($q$ select to_jsonb(cancel_booking(%L)) $q$,
      t133_bk('c1330000-0000-0000-0000-0000000c0001', 'c1330000-0000-0000-0000-00000000ae01'))) ->> 'err') is null);
select expect_num('5 both join seats are released',
  (select count(*) from bookings where occurrence_id = 'c1330000-0000-0000-0000-0000000c0001' and is_join and status = 'cancelled'), 2);
select expect_num('5 neither is a late cancel',
  (select count(*) from bookings where occurrence_id = 'c1330000-0000-0000-0000-0000000c0001' and is_join and status = 'late_cancelled'), 0);
select expect_num('5 the unpaid drop-in is not a join and stays booked',
  (select count(*) from bookings where id = 'c1330000-0000-0000-0000-00000000bb01' and status = 'booked'), 1);
select expect_num('5 one join_released email to the coach',
  (select count(*) from notifications where member_id = 'c1330000-0000-0000-0000-00000000ad01'
      and template_key = 'join_released' and channel = 'email'), 1);
select expect_num('5 one join_released email to the Team plan member',
  (select count(*) from notifications where member_id = 'c1330000-0000-0000-0000-00000000ae03'
      and template_key = 'join_released' and channel = 'email'), 1);
select expect_text('5 the email names the class',
  (select payload ->> 'class_name' from notifications where member_id = 'c1330000-0000-0000-0000-00000000ad01'
      and template_key = 'join_released' and channel = 'email'), 'Reformer');
select expect_num('5 two audit rows say why',
  (select count(*) from audit_logs where studio_id = :S and action = 'booking.join_released'), 2);
select expect_num('5 the paying member got no join email',
  (select count(*) from notifications where member_id = 'c1330000-0000-0000-0000-00000000ae01' and template_key = 'join_released'), 0);
select expect_true('5 the release template signs off as the team emails do',
  exists (select 1 from notification_templates where key = 'join_released'
             and text_body like '%no longer has members booked, so your spot was released.%'
             and text_body like '%Thank you!%'));

-- A move away is the same: Ula pays into J2, Ana joins, Ula moves to J3.
select t133_book('c1330000-0000-0000-0000-0000000c0002', 'c1330000-0000-0000-0000-00000000ae02');
select expect_text('5 the coach joins J2',
  t133_book('c1330000-0000-0000-0000-0000000c0002', 'c1330000-0000-0000-0000-00000000ad01') ->> 'status', 'booked');
update bookings set occurrence_id = 'c1330000-0000-0000-0000-0000000c0003'
 where id = t133_bk('c1330000-0000-0000-0000-0000000c0002', 'c1330000-0000-0000-0000-00000000ae02');
select expect_text('5 the coach is released when the last paying member moves away',
  (select status::text from bookings where id = t133_bk('c1330000-0000-0000-0000-0000000c0002', 'c1330000-0000-0000-0000-00000000ad01')), 'cancelled');
select expect_num('5 one more join_released email for the coach',
  (select count(*) from notifications where member_id = 'c1330000-0000-0000-0000-00000000ad01'
      and template_key = 'join_released' and channel = 'email'), 2);
-- The coach's join booking moves only where a paying member is.
select expect_text('5 the coach joins J3, where the paying member now is',
  t133_book('c1330000-0000-0000-0000-0000000c0003', 'c1330000-0000-0000-0000-00000000ad01') ->> 'status', 'booked');
select expect_text('5 a join booking cannot be moved into a class with no paying member',
  t133_as('c1330000-0000-0000-0000-0000000000c1',
    format($q$ select move_booking(%L, 'c1330000-0000-0000-0000-0000000c0001') $q$,
      t133_bk('c1330000-0000-0000-0000-0000000c0003', 'c1330000-0000-0000-0000-00000000ad01'))) ->> 'reason',
  'coach_join_first');

-- =============================================================================
-- 6. 133: the waitlist wins the last seat
-- =============================================================================
select t133_book('c1330000-0000-0000-0000-0000000c0004', 'c1330000-0000-0000-0000-00000000ae01');
select t133_book('c1330000-0000-0000-0000-0000000c0004', 'c1330000-0000-0000-0000-00000000ae02');
select expect_text('6 a paying member waits for the full class',
  t133_book('c1330000-0000-0000-0000-0000000c0004', 'c1330000-0000-0000-0000-00000000ae04') ->> 'status', 'waitlisted');
select expect_text('6 a coach cannot take a place while a paying member waits',
  t133_book('c1330000-0000-0000-0000-0000000c0004', 'c1330000-0000-0000-0000-00000000ad01') ->> 'failure_reason', 'join_last_seat');

-- Order: Ana joins J5's waitlist first, Wren after; the freed seat goes to Wren.
select t133_book('c1330000-0000-0000-0000-0000000c0005', 'c1330000-0000-0000-0000-00000000ae01');
select t133_book('c1330000-0000-0000-0000-0000000c0005', 'c1330000-0000-0000-0000-00000000ae02');
select expect_text('6 the coach joins the waitlist when nobody paying waits',
  t133_book('c1330000-0000-0000-0000-0000000c0005', 'c1330000-0000-0000-0000-00000000ad01') ->> 'status', 'waitlisted');
select expect_text('6 a paying member waits behind her',
  t133_book('c1330000-0000-0000-0000-0000000c0005', 'c1330000-0000-0000-0000-00000000ae04') ->> 'status', 'waitlisted');
select cancel_booking(t133_bk('c1330000-0000-0000-0000-0000000c0005', 'c1330000-0000-0000-0000-00000000ae02'));
select expect_true('6 the freed seat is offered to the paying member, not the coach',
  exists (select 1 from waitlist_offers wo
           where wo.occurrence_id = 'c1330000-0000-0000-0000-0000000c0005'
             and wo.booking_id = t133_bk('c1330000-0000-0000-0000-0000000c0005', 'c1330000-0000-0000-0000-00000000ae04'))
  and not exists (select 1 from waitlist_offers wo
           where wo.occurrence_id = 'c1330000-0000-0000-0000-0000000c0005'
             and wo.booking_id = t133_bk('c1330000-0000-0000-0000-0000000c0005', 'c1330000-0000-0000-0000-00000000ad01')));

-- =============================================================================
-- 7. 133: staff adding a coach to the roster is unchanged
-- =============================================================================
select expect_text('7 the desk can add a coach to an empty class',
  (to_jsonb(book_class('c1330000-0000-0000-0000-0000000000d1', 'c1330000-0000-0000-0000-00000000ad01', 'front_desk'))) ->> 'status', 'booked');
select expect_true('7 and it is not a join booking',
  not (select is_join from bookings where id = t133_bk('c1330000-0000-0000-0000-0000000000d1', 'c1330000-0000-0000-0000-00000000ad01')));
select expect_num('7 so it counts as today',
  occurrence_paid_count_run('c1330000-0000-0000-0000-0000000000d1'), 1);

-- =============================================================================
-- 8. 133: a coach's free first class follows the same rule
-- =============================================================================
select expect_text('8 a coach cannot take a free first class on an empty class',
  t133_as('c1330000-0000-0000-0000-0000000000c2', $q$ select book_first_free('c1330000-0000-0000-0000-0000000000f1') $q$) ->> 'reason', 'coach_join_first');
select expect_text('8 nor a free first class in her own class',
  t133_as('c1330000-0000-0000-0000-0000000000c2', $q$ select book_first_free('c1330000-0000-0000-0000-0000000000fb') $q$) ->> 'reason', 'coach_own_class');
select t133_book('c1330000-0000-0000-0000-0000000000f2', 'c1330000-0000-0000-0000-00000000ae01');
select expect_text('8 once a member has paid, her free first class joins',
  t133_as('c1330000-0000-0000-0000-0000000000c2', $q$ select book_first_free('c1330000-0000-0000-0000-0000000000f2') $q$) ->> 'ok', 'true');
select expect_true('8 and it is a join booking',
  (select is_join from bookings where id = t133_bk('c1330000-0000-0000-0000-0000000000f2', 'c1330000-0000-0000-0000-00000000ad02')));
select expect_num('8 that never counts',
  occurrence_paid_count_run('c1330000-0000-0000-0000-0000000000f2'), 1);
-- The same with a reservation fee on.
update studio_settings set free_first_reservation_fee_cents = 50000,
       free_first_reservation_from = (now() at time zone 'Asia/Manila')::date where studio_id = :S;
update bookings set status = 'cancelled' where id = t133_bk('c1330000-0000-0000-0000-0000000000f2', 'c1330000-0000-0000-0000-00000000ad02');
-- Decision 145 (1): a coach never pays the fee, so she never reaches the reservation;
-- the free path she takes instead still holds the join rule.
select expect_text('8 a coach never reaches the reservation path',
  t133_as('c1330000-0000-0000-0000-0000000000c2', $q$ select reserve_free_first('c1330000-0000-0000-0000-0000000000f1') $q$) ->> 'reason', 'fee_waived');
select expect_text('8 and with the fee on, the free path refuses her on an empty class',
  t133_as('c1330000-0000-0000-0000-0000000000c2', $q$ select book_first_free('c1330000-0000-0000-0000-0000000000f1') $q$) ->> 'reason', 'coach_join_first');
update studio_settings set free_first_reservation_fee_cents = 0 where studio_id = :S;

-- =============================================================================
-- 9. 133 (a): members cannot write booking rows directly
-- =============================================================================
select expect_text('9 a member''s direct insert is refused',
  t133_as('c1330000-0000-0000-0000-0000000000e4',
    $q$ insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source)
        values ('c1330000-0000-0000-0000-000000000001','c1330000-0000-0000-0000-0000000000d1',
                'c1330000-0000-0000-0000-00000000ae04','booked','member','comp')
        returning to_jsonb(bookings.*) $q$) ->> 'err', '42501');
select expect_num('9 and wrote nothing',
  (select count(*) from bookings where occurrence_id = 'c1330000-0000-0000-0000-0000000000d1'
      and member_id = 'c1330000-0000-0000-0000-00000000ae04'), 0);
select expect_text('9 a member''s direct update of her own booking changes nothing',
  t133_as('c1330000-0000-0000-0000-0000000000e1',
    format($q$ with u as (update bookings set status = 'attended', is_join = false where id = %L returning 1)
               select to_jsonb(count(*)) from u $q$,
      t133_bk('c1330000-0000-0000-0000-0000000c0004', 'c1330000-0000-0000-0000-00000000ae01'))) #>> '{}', '0');
select expect_text('9 the booking is still booked',
  (select status::text from bookings where id = t133_bk('c1330000-0000-0000-0000-0000000c0004', 'c1330000-0000-0000-0000-00000000ae01')), 'booked');
select expect_true('9 she can still read her own booking',
  (t133_as('c1330000-0000-0000-0000-0000000000e1',
    format($q$ select to_jsonb(count(*)) from bookings where id = %L $q$,
      t133_bk('c1330000-0000-0000-0000-0000000c0004', 'c1330000-0000-0000-0000-00000000ae01'))) #>> '{}') = '1');
select expect_num('9 neither booking self-write policy exists',
  (select count(*) from pg_policies where tablename = 'bookings' and policyname in ('bookings_self_insert', 'bookings_self_update')), 0);

-- =============================================================================
-- 10. Privileges
-- =============================================================================
select expect_num('10 no new helper is callable by anon or authenticated',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('plan_sale_refusal_run', 'booking_is_join_run', 'join_coach_teaches_run',
                        'occurrence_member_paid_run', 'release_join_bookings_run', 'tg_join_release')
      and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))), 0);
select expect_num('10 anon can still reach exactly sixteen functions',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't133\_%' and p.proname <> 'call_jsonb'), 16);
