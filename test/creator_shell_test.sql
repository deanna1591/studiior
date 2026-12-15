-- =============================================================================
-- Step 35: Decision 134 (f), a creator-only account lives in a creator shell.
-- UUID space c134f000, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
--   1. member_bootstrap carries creator_shell and has_creator: a creator-only
--      member (creator), a prize-only winner (prize), a creator with a bought
--      plan and one on Complimentary Team (member), a plain member (member);
--      a prize plan alone keeps creator-only.
--   2. Decision 129 never applies to a creator session: straight after a
--      running class with the same coach, minimum 2, with 0, 1 and 2 paid
--      bookings at the flex cut-off: cancelled, cancelled, runs; never held
--      open. A members' flex class after a running creator session is still
--      held open.
--   3. The Intro Offer card: shown to a creator-only account that came to
--      class, falling back to the Intro Offer; the setting picks another plan;
--      hidden with no plan, a plan not on sale or not public, no online
--      payments, before attending, and for a creator with a real plan.
--   4. Check-in for a creator session: ok inside the window with no waiver
--      due; refused outside the window and without the waiver.
--   5. Preview as creator: owner and manager read the creator's page;
--      front desk, an instructor and an outsider are refused.
--   6. Grants: the internals are closed; anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
-- Decision 134 (p): this suite covers the rounds with an insights step, whatever
-- today is. The links-only rounds are in test/creator_numbers_test.sql.
alter table creator_campaigns alter column links_only_from set default date '2099-01-01';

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
create or replace function t134f_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134f_boot(uid text) returns jsonb language sql as $$
  select t134f_as(uid, 'select to_jsonb(b) from member_bootstrap(''c134f-s'') b limit 1');
$$;
-- A plain booking (comp, a paid seat), moving booked_count as booking does.
create or replace function t134f_plain(p_occ uuid, p_member uuid, p_status text default 'booked') returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (v, (select studio_id from class_occurrences where id = p_occ), p_occ, p_member, p_status::booking_status, 'comp', now());
  update class_occurrences set booked_count = booked_count + 1 where id = p_occ;
  return v;
end $$;

\set S '''c134f000-0000-0000-0000-000000000001'''
\set OWN '''c134f000-0000-0000-0000-0000000000a1'''
\set MGR '''c134f000-0000-0000-0000-0000000000a2'''
\set DESK '''c134f000-0000-0000-0000-0000000000a3'''
\set COACH '''c134f000-0000-0000-0000-0000000000a4'''
\set OUT '''c134f000-0000-0000-0000-0000000000a5'''
\set U1 '''c134f000-0000-0000-0000-0000000000e1'''
\set U2 '''c134f000-0000-0000-0000-0000000000e2'''
\set U3 '''c134f000-0000-0000-0000-0000000000e3'''
\set U4 '''c134f000-0000-0000-0000-0000000000e4'''
\set UM '''c134f000-0000-0000-0000-0000000000e5'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134f000-0000-0000-0000-0000000000a1', 'c134f-own@example.com', now()),
  ('c134f000-0000-0000-0000-0000000000a2', 'c134f-mgr@example.com', now()),
  ('c134f000-0000-0000-0000-0000000000a3', 'c134f-desk@example.com', now()),
  ('c134f000-0000-0000-0000-0000000000a4', 'c134f-coach@example.com', now()),
  ('c134f000-0000-0000-0000-0000000000a5', 'c134f-out@example.com', now()),
  ('c134f000-0000-0000-0000-0000000000e1', 'c134f-one@creator.example', now()),
  ('c134f000-0000-0000-0000-0000000000e2', 'c134f-two@creator.example', now()),
  ('c134f000-0000-0000-0000-0000000000e3', 'c134f-three@creator.example', now()),
  ('c134f000-0000-0000-0000-0000000000e4', 'c134f-four@creator.example', now()),
  ('c134f000-0000-0000-0000-0000000000e5', 'c134f-mem@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134f000%';

-- Flex (cut-off 24 hours before, minimum 2), core, late flex 60 minutes, Xendit connected.
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Creator Shell Studio', 'c134f-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             flex_enabled, guarantees_enabled, flex_min_bookings, flex_deadline_mode,
                             flex_deadline_hours, core_cutoff_hours, late_flex_cutoff_minutes) values
  (:S, false, '12h', 30, 0, true, true, 2, 'hours_before', 24, 24, 60);
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256, key_last4, test_mode, connected_by)
values (:S, 'xendit', 'v1.opaque-secret', 'v1.opaque-token', encode(digest('c134f-token','sha256'),'hex'), '1234', true, :OWN);
insert into locations (id, studio_id, name, is_primary, self_checkin_requires_location) values
  ('c134f000-0000-0000-0000-00000000000a', :S, 'Main', true, false);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134f000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134f-own@example.com', 'owner', 'active'),
  ('c134f000-0000-0000-0000-0000000aa0a2', :S, :MGR, 'c134f-mgr@example.com', 'manager', 'active'),
  ('c134f000-0000-0000-0000-0000000aa0a3', :S, :DESK, 'c134f-desk@example.com', 'front_desk', 'active'),
  ('c134f000-0000-0000-0000-0000000aa0a4', :S, :COACH, 'c134f-coach@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c134f000-0000-0000-0000-0000000d0001', :S, 'c134f000-0000-0000-0000-0000000aa0a4', 'Kai Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134f000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('c134f000-0000-0000-0000-00000000ae01', :S, null, 'Mo', 'Member', 'c134f-mo@example.com', 'active'),
  ('c134f000-0000-0000-0000-00000000ae02', :S, null, 'Lu', 'Member', 'c134f-lu@example.com', 'active'),
  ('c134f000-0000-0000-0000-00000000ae05', :S, :UM, 'Pat', 'Plain', 'c134f-mem@example.com', 'active');
-- Plans: the Intro Offer (trial, 3 classes in 14 days), a pack, Complimentary Team.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('c134f000-0000-0000-0000-0000000f0001', :S, 'Intro Offer', 'trial', 179900, 'PHP', 3, 14, 'public', 'active'),
  ('c134f000-0000-0000-0000-0000000f0002', :S, '10 Class Pack', 'class_pack', 500000, 'PHP', 10, 60, 'public', 'active'),
  ('c134f000-0000-0000-0000-0000000f0003', :S, 'Complimentary Team', 'class_pack', 0, 'PHP', 99, 365, 'hidden', 'active');
update studio_settings set intro_offer_plan_id = 'c134f000-0000-0000-0000-0000000f0001' where studio_id = :S;

-- Classes on day D (three days from today, studio time), Kai teaching.
create temp table t134f_d as select ((now() at time zone 'Asia/Manila')::date + 3) as d;
create or replace function t134f_occ(p_id text, p_at timestamptz, p_tier text, p_min int)
returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name, flex, guarantee_tier, minimum_bookings)
  values (p_id::uuid, 'c134f000-0000-0000-0000-000000000001', 'c134f000-0000-0000-0000-00000000000a',
          'c134f000-0000-0000-0000-00000000cc01', 'c134f000-0000-0000-0000-0000000d0001',
          p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned', 'Reformer',
          p_tier = 'flex', p_tier::guarantee_tier, p_min);
  return p_id::uuid;
end $$;
create or replace function t134f_at(p_hhmm text) returns timestamptz language sql as $$
  select ((select d from t134f_d) + p_hhmm::time) at time zone 'Asia/Manila' $$;

\set A0 '''c134f000-0000-0000-0000-0000000c0001'''
\set C0 '''c134f000-0000-0000-0000-0000000c0002'''
\set A1 '''c134f000-0000-0000-0000-0000000c0003'''
\set C1 '''c134f000-0000-0000-0000-0000000c0004'''
\set A2 '''c134f000-0000-0000-0000-0000000c0005'''
\set C2 '''c134f000-0000-0000-0000-0000000c0006'''
\set F2 '''c134f000-0000-0000-0000-0000000c0007'''
\set PAST '''c134f000-0000-0000-0000-0000000c0008'''
\set NOW1 '''c134f000-0000-0000-0000-0000000c0009'''
\set LATER '''c134f000-0000-0000-0000-0000000c000a'''
\set NOW2 '''c134f000-0000-0000-0000-0000000c000b'''

-- Three pairs: a running core class (one booking) and, 10 minutes after it
-- ends, a creator session. Then a members' flex class straight after C2.
select t134f_occ('c134f000-0000-0000-0000-0000000c0001', t134f_at('07:00'), 'core', null);
select t134f_occ('c134f000-0000-0000-0000-0000000c0002', t134f_at('08:00'), 'core', null);
select t134f_occ('c134f000-0000-0000-0000-0000000c0003', t134f_at('10:00'), 'core', null);
select t134f_occ('c134f000-0000-0000-0000-0000000c0004', t134f_at('11:00'), 'core', null);
select t134f_occ('c134f000-0000-0000-0000-0000000c0005', t134f_at('13:00'), 'core', null);
select t134f_occ('c134f000-0000-0000-0000-0000000c0006', t134f_at('14:00'), 'core', null);
select t134f_occ('c134f000-0000-0000-0000-0000000c0007', t134f_at('15:00'), 'flex', 2);

-- The campaign and four invited creators, linked to their logins.
create temp table t134f_c as
select (t134f_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Glow Collab"}')) ->> 'id')::uuid as id;
grant select on t134f_c, t134f_d to authenticated;
insert into creator_applicants (studio_id, campaign_id, name, email, instagram_handle)
select :S, (select id from t134f_c), v.n, v.e, v.h
  from (values ('One Creator', 'c134f-one@creator.example', '@one'),
               ('Two Creator', 'c134f-two@creator.example', '@two'),
               ('Three Creator', 'c134f-three@creator.example', '@three'),
               ('Four Creator', 'c134f-four@creator.example', '@four')) v(n, e, h);
select expect_text('0 fixture: four creators invited',
  (select x ->> 'sent' from (select t134f_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     (select array_agg(id) from creator_applicants where campaign_id = (select id from t134f_c)))) x) y), '4');
update members set user_id = u.id
  from auth.users u where lower(members.email) = lower(u.email) and members.studio_id = :S
   and u.id::text like 'c134f000-0000-0000-0000-0000000000e%' and members.user_id is null;
create temp table t134f_m as
select (select id from members where user_id = :U1) as m1, (select id from members where user_id = :U2) as m2,
       (select id from members where user_id = :U3) as m3, (select id from members where user_id = :U4) as m4;

-- U2 wins: a live prize plan. U3 buys a pack; U4 is put on Complimentary Team.
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on)
values (:S, (select m2 from t134f_m), creator_prize_plan_run((select id from t134f_c)), 'active', 0, 'PHP', current_date, 10, current_date + 30),
       (:S, (select m3 from t134f_m), 'c134f000-0000-0000-0000-0000000f0002', 'active', 500000, 'PHP', current_date, 10, current_date + 60),
       (:S, (select m4 from t134f_m), 'c134f000-0000-0000-0000-0000000f0003', 'active', 0, 'PHP', current_date, 99, current_date + 365);

-- =============================================================================
-- 1. The bootstrap names the shell
-- =============================================================================
select expect_text('1 a creator-only member gets the creator shell', t134f_boot(:U1) ->> 'creator_shell', 'creator');
select expect_text('1 a prize-only winner gets the prize shell', t134f_boot(:U2) ->> 'creator_shell', 'prize');
select expect_text('1 a creator who bought a pack gets the member shell', t134f_boot(:U3) ->> 'creator_shell', 'member');
select expect_text('1 a creator on Complimentary Team gets the member shell', t134f_boot(:U4) ->> 'creator_shell', 'member');
select expect_text('1 a plain member gets the member shell', t134f_boot(:UM) ->> 'creator_shell', 'member');
select expect_true('1 a prize plan alone keeps creator-only',
  member_is_creator_only((select m2 from t134f_m)) and not member_is_creator_only((select m3 from t134f_m)));
select expect_text('1 has_creator: the real-plan creator yes, the plain member no',
  (t134f_boot(:U3) ->> 'has_creator') || '/' || (t134f_boot(:UM) ->> 'has_creator'), 'true/false');
update memberships set expires_on = current_date - 1 where member_id = (select m2 from t134f_m) and price_cents = 0
  and plan_id = (select prize_plan_id from creator_campaigns where id = (select id from t134f_c));
select expect_text('1 once the prize ends, the winner is back in the creator shell', t134f_boot(:U2) ->> 'creator_shell', 'creator');
update memberships set expires_on = current_date + 30 where member_id = (select m2 from t134f_m)
  and plan_id = (select prize_plan_id from creator_campaigns where id = (select id from t134f_c));

-- =============================================================================
-- 2. Decision 129 never applies to a creator session
-- =============================================================================
select expect_true('2 C0, C1 and C2 become creator sessions',
  (select bool_and((t134f_as(:OWN, format('select set_creator_session(%L, %L)', o, (select id from t134f_c))) ->> 'ok')::boolean)
     from unnest(array[:C0, :C1, :C2]::uuid[]) o));
select expect_true('2 each with the campaign minimum of 2',
  (select bool_and(flex and minimum_bookings = 2) from class_occurrences where id in (:C0, :C1, :C2)));
-- Each anchor runs (one member booked); C1 gets 1 paid seat, C2 gets 2.
select t134f_plain(o, 'c134f000-0000-0000-0000-00000000ae01') from unnest(array[:A0, :A1, :A2]::uuid[]) o;
select t134f_plain(:C1, 'c134f000-0000-0000-0000-00000000ae01');
select t134f_plain(:C2, 'c134f000-0000-0000-0000-00000000ae01');
select t134f_plain(:C2, 'c134f000-0000-0000-0000-00000000ae02');
-- Time passes: every class's normal cut-off is behind us; the final cut-offs are not.
update studio_settings set flex_deadline_hours = 168, core_cutoff_hours = 168 where studio_id = :S;
select sweep_commitments();
select expect_true('2 the three anchors run', (select bool_and(committed_at is not null) from class_occurrences where id in (:A0, :A1, :A2)));
select expect_text('2 0 bookings: cancelled as minimum not met, never held open',
  (select status::text || '/' || coalesce(cancellation_cause::text, '-') || '/' || coalesce(held_open_until::text, 'never held')
     from class_occurrences where id = :C0), 'cancelled/unmet_minimum/never held');
select expect_text('2 1 booking: cancelled as minimum not met, not confirmed on one',
  (select status::text || '/' || coalesce(cancellation_cause::text, '-') || '/' || coalesce(held_open_until::text, 'never held')
     from class_occurrences where id = :C1), 'cancelled/unmet_minimum/never held');
select expect_text('2 2 bookings: runs on the campaign minimum',
  (select status::text || '/' || (committed_at is not null)::text || '/' || booked_at_cutoff from class_occurrences where id = :C2),
  'scheduled/true/2');
select expect_true('2 a members'' flex class straight after the running creator session is still held open',
  (select held_open_until is not null and status = 'scheduled' and committed_at is null from class_occurrences where id = :F2));

-- =============================================================================
-- 3. The Intro Offer card
-- =============================================================================
-- U1 came to a creator session last week.
select t134f_occ('c134f000-0000-0000-0000-0000000c0008', now() - interval '7 days', 'core', null);
update class_occurrences set creator_campaign_id = (select id from t134f_c), hidden_from_members = true where id = :PAST;
select expect_text('3 before attending, no card', (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell')::text, 'null');
select t134f_plain(:PAST, (select m1 from t134f_m), 'attended');
select expect_text('3 after attending, the Intro Offer (the fallback)',
  (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'name') || ' / '
  || (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'credits') || ' / '
  || (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'validity_days'), 'Intro Offer / 3 / 14');
update studio_settings set creator_upsell_plan_id = 'c134f000-0000-0000-0000-0000000f0002' where studio_id = :S;
select expect_text('3 the setting picks another plan',
  t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'name', '10 Class Pack');
update studio_settings set creator_upsell_plan_id = null where studio_id = :S;
update membership_plans set sale_ends_at = now() - interval '1 hour' where id = 'c134f000-0000-0000-0000-0000000f0001';
select expect_text('3 a plan whose sale has ended: no card', (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell')::text, 'null');
update membership_plans set sale_ends_at = null, visibility = 'hidden' where id = 'c134f000-0000-0000-0000-0000000f0001';
select expect_text('3 a plan that is not public: no card', (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell')::text, 'null');
update membership_plans set visibility = 'public' where id = 'c134f000-0000-0000-0000-0000000f0001';
update studio_settings set intro_offer_plan_id = null where studio_id = :S;
select expect_text('3 no plan set: no card', (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell')::text, 'null');
update studio_settings set intro_offer_plan_id = 'c134f000-0000-0000-0000-0000000f0001' where studio_id = :S;
delete from studio_payment_providers where studio_id = :S;
select expect_text('3 no online payments: no card', (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell')::text, 'null');
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256, key_last4, test_mode, connected_by)
values (:S, 'xendit', 'v1.opaque-secret', 'v1.opaque-token', encode(digest('c134f-token','sha256'),'hex'), '1234', true, :OWN);
select expect_true('3 back on: the card again', (t134f_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'name') = 'Intro Offer');
select t134f_plain(:PAST, (select m3 from t134f_m), 'attended');
select expect_text('3 a creator with a real plan who came to class: no card',
  (t134f_as(:U3, format('select creator_home(%L)', :S)) -> 'upsell')::text, 'null');
select t134f_plain(:PAST, (select m2 from t134f_m), 'attended');
select expect_true('3 a prize-only winner who came to class sees it',
  (t134f_as(:U2, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'name') = 'Intro Offer');

-- =============================================================================
-- 4. Check-in for a creator session
-- =============================================================================
select t134f_occ('c134f000-0000-0000-0000-0000000c0009', now() + interval '10 minutes', 'core', null);
select t134f_occ('c134f000-0000-0000-0000-0000000c000a', now() + interval '5 hours', 'core', null);
-- Two sessions so close together cannot share a coach (occ_instructor_no_overlap).
update class_occurrences set instructor_id = null, staffing = 'open' where id = :NOW1;
select t134f_occ('c134f000-0000-0000-0000-0000000c000b', now() + interval '20 minutes', 'core', null);
update class_occurrences set creator_campaign_id = (select id from t134f_c), hidden_from_members = true
 where id in (:NOW1, :LATER, :NOW2);
create temp table t134f_b as
select t134f_plain(:NOW1, (select m1 from t134f_m)) as b_now, t134f_plain(:LATER, (select m1 from t134f_m)) as b_later,
       t134f_plain(:NOW2, (select m2 from t134f_m)) as b_now2;
grant select on t134f_b to authenticated;
select expect_text('4 inside the window, no waiver due: checked in',
  t134f_as(:U1, format('select self_check_in(%L, null, null, null)', (select b_now from t134f_b))) ->> 'ok', 'true');
select expect_text('4 outside the window: refused',
  t134f_as(:U1, format('select self_check_in(%L, null, null, null)', (select b_later from t134f_b))) ->> 'reason', 'window_closed');
update studio_settings set require_waiver = true where studio_id = :S;
insert into waiver_versions (studio_id, format, body, content_hash) values
  (:S, 'text', 'Creator Shell Studio waiver.', encode(digest('Creator Shell Studio waiver.','sha256'),'hex'));
-- Decision 35 (d): the waiver refusal is returned as a reason, not raised.
select expect_text('4 without the waiver: refused as for any member',
  t134f_as(:U2, format('select self_check_in(%L, null, null, null)', (select b_now2 from t134f_b))) ->> 'reason', 'waiver');
update studio_settings set require_waiver = false where studio_id = :S;

-- =============================================================================
-- 5. Preview as creator
-- =============================================================================
create temp table t134f_a as
select id from creator_applicants where member_id = (select m1 from t134f_m);
grant select on t134f_a, t134f_m to authenticated;
select expect_true('5 the owner sees the creator''s page, with the shell and the card',
  (select (x -> 'campaigns' -> 0 ->> 'campaign_name') = 'Glow Collab' and x ->> 'shell' = 'creator'
          and x ->> 'applicant_name' = 'One Creator' and (x -> 'upsell' ->> 'name') = 'Intro Offer'
     from (select t134f_as(:OWN, format('select creator_home_preview(%L)', (select id from t134f_a))) x) q));
select expect_true('5 it is the same page the creator reads',
  (select (t134f_as(:OWN, format('select creator_home_preview(%L)', (select id from t134f_a)))
           - 'applicant_name' - 'shell')
        = t134f_as(:U1, format('select creator_home(%L)', :S)) - 'campaign_plan_ids'));   -- Step 54 (5): Home's list, not the page
select expect_true('5 a manager sees it too',
  (t134f_as(:MGR, format('select creator_home_preview(%L)', (select id from t134f_a))) ->> 'err') is null);
select expect_text('5 the front desk is refused',
  t134f_as(:DESK, format('select creator_home_preview(%L)', (select id from t134f_a))) ->> 'err', 'PT403');
select expect_text('5 an instructor is refused',
  t134f_as(:COACH, format('select creator_home_preview(%L)', (select id from t134f_a))) ->> 'err', 'PT403');
select expect_text('5 an outsider is refused',
  t134f_as(:OUT, format('select creator_home_preview(%L)', (select id from t134f_a))) ->> 'err', 'PT403');
select expect_text('5 a creator cannot preview another creator',
  t134f_as(:U3, format('select creator_home_preview(%L)', (select id from t134f_a))) ->> 'err', 'PT403');

-- =============================================================================
-- 6. Grants
-- =============================================================================
select expect_true('6 the internals are closed to client roles',
  not has_function_privilege('authenticated', 'member_creator_shell_run(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'creator_upsell_run(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'creator_home_run(uuid,uuid)', 'execute')
  and not has_function_privilege('anon', 'creator_home_preview(uuid)', 'execute')
  and not has_function_privilege('anon', 'member_bootstrap(text)', 'execute'));
select expect_num('6 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134f\_%' and p.proname <> 'call_jsonb'), 16);

select 'creator_shell_test: ALL PASSED';
