-- =============================================================================
-- Step 42: Decision 134 (j), creators are reminded, and a late cancel forfeits
-- the free class. UUID space c1349a00, checked free. Run after `supabase db
-- reset` (run-suites gives it its own database).
-- =============================================================================
--   1. A creator booking gets creator_session_reminder 24 hours before, in the
--      class reminder's slot, once, with its push; never the generic one. A
--      plain member still gets the generic reminder. The pending email and the
--      reminder carry the cancel line; the reminder says "We'll confirm by"
--      while undecided, with the coach and the address.
--   2. The session fills and commits: creator_session_confirmed, not the flex
--      email; the reminder is filled again when it goes out and drops the line.
--   3. Booking a session already confirmed: creator_session_confirmed, not
--      booking_confirmed.
--   4. An on-time cancel returns the free class, cancels the reminder and its
--      push, and the creator books again.
--   5. A late cancel uses the free class: late_cancelled on the roster, the
--      coach's head kept, the status late_cancelled, no rebook, the Intro Offer
--      card with missed.
--   6. A no-show the same, status no_show; no-show wins over a late cancel.
--   7. cancel_by: the studio cut-off, or a later free_cancel_until; the staff
--      rows read both statuses.
--   8. Security: the four helpers are closed to client roles; anon is sixteen.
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
create or replace function t134j_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134j_mem(uid text) returns uuid language sql as $$
  select id from members where user_id = uid::uuid and studio_id = 'c1349a00-0000-0000-0000-000000000001' $$;
create or replace function t134j_book(uid text, p_occ uuid) returns jsonb language sql as $$
  select t134j_as(uid, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))', p_occ, t134j_mem(uid)));
$$;
create or replace function t134j_bk(uid text, p_occ uuid) returns uuid language sql as $$
  select id from bookings where occurrence_id = p_occ and member_id = t134j_mem(uid) order by booked_at desc limit 1 $$;
create or replace function t134j_cancel(uid text, p_booking uuid) returns jsonb language sql as $$
  select t134j_as(uid, format('select to_jsonb(cancel_booking(%L::uuid))', p_booking));
$$;
create or replace function t134j_credits(uid text) returns int language sql as $$
  select coalesce(sum(ms.credits_remaining), 0)::int from memberships ms
   where ms.member_id = t134j_mem(uid) and ms.status in ('active', 'trialing') $$;

\set S '''c1349a00-0000-0000-0000-000000000001'''
\set OWN '''c1349a00-0000-0000-0000-0000000000a1'''
\set U1 '''c1349a00-0000-0000-0000-0000000000e1'''
\set U2 '''c1349a00-0000-0000-0000-0000000000e2'''
\set U3 '''c1349a00-0000-0000-0000-0000000000e3'''
\set U4 '''c1349a00-0000-0000-0000-0000000000e4'''
\set MO '''c1349a00-0000-0000-0000-00000000ae01'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c1349a00-0000-0000-0000-0000000000a1', 'c1349a-own@example.com', now()),
  ('c1349a00-0000-0000-0000-0000000000e1', 'c1349a-one@creator.example', now()),
  ('c1349a00-0000-0000-0000-0000000000e2', 'c1349a-two@creator.example', now()),
  ('c1349a00-0000-0000-0000-0000000000e3', 'c1349a-three@creator.example', now()),
  ('c1349a00-0000-0000-0000-0000000000e4', 'c1349a-four@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c1349a00%';

-- Flex decided 16 hours before (so a reminder 24 hours before finds it undecided),
-- a 12-hour cancellation cut-off, a late cancel uses the class, 12h clock.
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Creator Reminder Studio', 'c1349a-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             flex_enabled, guarantees_enabled, flex_min_bookings, flex_deadline_mode,
                             flex_deadline_hours, core_cutoff_hours, late_flex_cutoff_minutes,
                             cancellation_cutoff_minutes, late_cancel_consumes_credit, reminder_hours_before) values
  (:S, false, '12h', 30, 0, true, true, 2, 'hours_before', 16, 24, 60, 720, true, 12);
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256, key_last4, test_mode, connected_by)
values (:S, 'xendit', 'v1.opaque-secret', 'v1.opaque-token', encode(digest('c1349a-token','sha256'),'hex'), '1234', true, :OWN);
insert into locations (id, studio_id, name, is_primary, address) values
  ('c1349a00-0000-0000-0000-00000000000a', :S, 'Main', true, '{"line1": "12 Reformer Street", "city": "Makati"}');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c1349a00-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c1349a-own@example.com', 'owner', 'active'),
  ('c1349a00-0000-0000-0000-0000000aa0c1', :S, null, 'c1349a-coach@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c1349a00-0000-0000-0000-0000000d0001', :S, 'c1349a00-0000-0000-0000-0000000aa0c1', 'Kai Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c1349a00-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
insert into members (id, studio_id, first_name, last_name, email, status) values
  (:MO, :S, 'Mo', 'Member', 'c1349a-mo@example.com', 'active');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('c1349a00-0000-0000-0000-0000000f0001', :S, 'Intro Offer', 'trial', 179900, 'PHP', 3, 14, 'public', 'active');
update studio_settings set intro_offer_plan_id = 'c1349a00-0000-0000-0000-0000000f0001' where studio_id = :S;

-- Classes on day D (three days from today, studio time), Kai teaching.
create temp table t134j_d as select ((now() at time zone 'Asia/Manila')::date + 3) as d;
create or replace function t134j_occ(p_id text, p_at text, p_tier text, p_min int) returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name, flex, guarantee_tier, minimum_bookings)
  values (p_id::uuid, 'c1349a00-0000-0000-0000-000000000001', 'c1349a00-0000-0000-0000-00000000000a',
          'c1349a00-0000-0000-0000-00000000cc01', 'c1349a00-0000-0000-0000-0000000d0001',
          ((select d from t134j_d) + p_at::time) at time zone 'Asia/Manila',
          ((select d from t134j_d) + p_at::time) at time zone 'Asia/Manila' + interval '50 minutes',
          6, 'scheduled', 'assigned', 'Reformer', p_tier = 'flex', p_tier::guarantee_tier, p_min);
  return p_id::uuid;
end $$;
\set A '''c1349a00-0000-0000-0000-0000000c0001'''
\set B '''c1349a00-0000-0000-0000-0000000c0002'''
\set C '''c1349a00-0000-0000-0000-0000000c0003'''
\set X '''c1349a00-0000-0000-0000-0000000c0004'''
select t134j_occ('c1349a00-0000-0000-0000-0000000c0001', '10:00', 'core', null);
select t134j_occ('c1349a00-0000-0000-0000-0000000c0002', '12:00', 'core', null);
select t134j_occ('c1349a00-0000-0000-0000-0000000c0003', '14:00', 'core', null);
select t134j_occ('c1349a00-0000-0000-0000-0000000c0004', '17:00', 'core', null);

create temp table t134j_c as
select (t134j_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Collab"}')) ->> 'id')::uuid as id;
grant select on t134j_c, t134j_d to authenticated;
select expect_true('0 A, B and C become creator sessions',
  (select bool_and((t134j_as(:OWN, format('select set_creator_session(%L, %L)', o, (select id from t134j_c))) ->> 'ok')::boolean)
     from unnest(array[:A, :B, :C]::uuid[]) o));
insert into creator_applicants (studio_id, campaign_id, name, email, instagram_handle)
select :S, (select id from t134j_c), v.n, v.e, v.h
  from (values ('One Creator', 'c1349a-one@creator.example', '@one'),
               ('Two Creator', 'c1349a-two@creator.example', '@two'),
               ('Three Creator', 'c1349a-three@creator.example', '@three'),
               ('Four Creator', 'c1349a-four@creator.example', '@four')) v(n, e, h);
select expect_text('0 four creators invited',
  (select x ->> 'sent' from (select t134j_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     (select array_agg(id) from creator_applicants where campaign_id = (select id from t134j_c)))) x) y), '4');
update members set user_id = u.id
  from auth.users u where lower(members.email) = lower(u.email) and members.studio_id = :S and u.id::text like 'c1349a00-0000-0000-0000-0000000000e%';
insert into device_tokens (user_id, studio_id, platform, token) values
  (:U1, :S, 'ios', 'c1349a-token-one'), (:U3, :S, 'ios', 'c1349a-token-three');
delete from notifications where studio_id = :S;
create temp table t134j_w as
select to_char((select d from t134j_d), 'FMDay FMDD FMMonth') as d0,
       to_char((select d from t134j_d) - 1, 'FMDay FMDD FMMonth') as d1;

-- =============================================================================
-- 1. The creator reminder, once, instead of the class reminder
-- =============================================================================
select expect_text('1 creator one books A', t134j_book(:U1, :A) ->> 'status', 'booked');
select expect_num('1 one reminder in the slot',
  (select count(*) from notifications where dedupe_key = 'class_reminder:' || t134j_bk(:U1, :A)), 1);
select expect_text('1 it is the creator reminder, 24 hours before',
  (select template_key || ' / ' || (scheduled_for = (select starts_at from class_occurrences where id = :A) - interval '24 hours')::text
     from notifications where dedupe_key = 'class_reminder:' || t134j_bk(:U1, :A)),
  'creator_session_reminder / true');
select expect_num('1 never the generic class reminder for a creator',
  (select count(*) from notifications where member_id = t134j_mem(:U1) and template_key = 'class_reminder'), 0);
select expect_text('1 its push: the same slot, its own sentence',
  (select template_key || ' | ' || (payload ->> 'push_body') from push_outbox
    where dedupe_key = 'class_reminder:' || t134j_bk(:U1, :A) || ':push'),
  'creator_session_reminder | Your creator session is tomorrow at 10:00 AM. Cancel by 10:00 PM on '
    || (select d1 from t134j_w) || ' if you cannot make it.');
select t134j_as(:OWN, 'select null::jsonb');
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
values (:S, :X, :MO, 'booked', 'comp', now());
select expect_num('1 a plain member still gets the generic class reminder',
  (select count(*) from notifications where member_id = :MO and template_key = 'class_reminder'), 1);
select expect_num('1 and never the creator one',
  (select count(*) from notifications where member_id = :MO and template_key like 'creator%'), 0);

select expect_true('1 the pending email carries the cancel line',
  (select r.text_body like '%Cancel by 10:00 PM on ' || (select d1 from t134j_w)
          || ' on your creator page if you cannot make it. After that, or if you do not come, your free creator class is used and cannot be rebooked.%'
     from notifications n, lateral render_notification(n.id) r
    where n.member_id = t134j_mem(:U1) and n.template_key = 'creator_session_pending'));
select expect_text('1 the reminder subject',
  (select r.subject from notifications n, lateral render_notification(n.id) r
    where n.member_id = t134j_mem(:U1) and n.template_key = 'creator_session_reminder'),
  'Your creator session is tomorrow at 10:00 AM');
select expect_text('1 the reminder: date, time, coach, undecided, the address',
  (select split_part(r.text_body, E'\n\n', 2) from notifications n, lateral render_notification(n.id) r
    where n.member_id = t134j_mem(:U1) and n.template_key = 'creator_session_reminder'),
  'Your creator session is tomorrow, ' || (select d0 from t134j_w) || ' at 10:00 AM with Kai. We''ll confirm by 6:00 PM on '
    || (select d1 from t134j_w) || '. The studio is at 12 Reformer Street, Makati.');
-- Decision 136: "Get directions" follows the address, from the address (no coordinates).
select expect_text('1 the reminder: Get directions',
  (select split_part(r.text_body, E'\n\n', 3) from notifications n, lateral render_notification(n.id) r
    where n.member_id = t134j_mem(:U1) and n.template_key = 'creator_session_reminder'),
  'Get directions: https://www.google.com/maps/search/?api=1&query=12%20Reformer%20Street%2C%20Makati');
select expect_text('1 the reminder: the cancel line',
  (select split_part(r.text_body, E'\n\n', 4) from notifications n, lateral render_notification(n.id) r
    where n.member_id = t134j_mem(:U1) and n.template_key = 'creator_session_reminder'),
  'Cancel by 10:00 PM on ' || (select d1 from t134j_w)
    || ' on your creator page if you cannot make it. After that, or if you do not come, your free creator class is used and cannot be rebooked.');
select expect_num('1 nothing was stripped from either email',
  (select count(*) from notifications n, lateral render_notification(n.id) r
    where n.studio_id = :S and n.template_key like 'creator%' and coalesce(array_length(r.stripped, 1), 0) > 0), 0);
select expect_true('1 the reminder is filled again when it goes out',
  pg_get_functiondef('deliver_notification(uuid)'::regprocedure)
    like '%n.template_key = ''creator_session_reminder''%creator_reminder_payload_run((n.payload ->> ''booking_id'')::uuid)%');

-- =============================================================================
-- 2. The session fills and commits
-- =============================================================================
select expect_text('2 creator two books A', t134j_book(:U2, :A) ->> 'status', 'booked');
select expect_text('2 at its minimum the reminder no longer says it will confirm',
  creator_reminder_payload_run(t134j_bk(:U1, :A)) ->> 'confirm_line', '');
-- The flex cut-off moved behind us for the commit, then back.
update studio_settings set flex_deadline_hours = 100 where studio_id = :S;
select evaluate_commitment(:A);
update studio_settings set flex_deadline_hours = 16 where studio_id = :S;
select expect_true('2 A is committed', (select committed_at is not null from class_occurrences where id = :A));
select expect_num('2 both creators get the creator confirmation',
  (select count(*) from notifications where member_id in (t134j_mem(:U1), t134j_mem(:U2))
     and template_key = 'creator_session_confirmed'), 2);
select expect_num('2 and not the flex one',
  (select count(*) from notifications where studio_id = :S and template_key = 'flex_booking_confirmed'), 0);
select expect_text('2 its words',
  (select split_part(r.text_body, E'\n\n', 2) || ' | ' || split_part(r.text_body, E'\n\n', 3)
     from notifications n, lateral render_notification(n.id) r
    where n.member_id = t134j_mem(:U1) and n.template_key = 'creator_session_confirmed'),
  'Good news, your creator session at 10:00 AM on ' || (select d0 from t134j_w) || ' with Kai is going ahead. | '
    || 'Cancel by 10:00 PM on ' || (select d1 from t134j_w)
    || ' on your creator page if you cannot make it. After that, or if you do not come, your free creator class is used and cannot be rebooked.');
-- What deliver_notification does first, then the email.
update notifications set payload = payload || creator_reminder_payload_run(t134j_bk(:U1, :A))
 where dedupe_key = 'class_reminder:' || t134j_bk(:U1, :A);
select expect_text('2 filled again, the reminder drops "We''ll confirm by"',
  (select split_part(r.text_body, E'\n\n', 2) from notifications n, lateral render_notification(n.id) r
    where n.member_id = t134j_mem(:U1) and n.template_key = 'creator_session_reminder'),
  'Your creator session is tomorrow, ' || (select d0 from t134j_w) || ' at 10:00 AM with Kai. The studio is at 12 Reformer Street, Makati.');

-- =============================================================================
-- 3. Booking a session already confirmed
-- =============================================================================
update class_occurrences set committed_at = now() where id = :C;
select expect_text('3 creator three books C, already confirmed', t134j_book(:U3, :C) ->> 'status', 'booked');
select expect_text('3 the creator confirmation, in the confirmation slot',
  (select string_agg(template_key, ',' order by template_key) from notifications
    where dedupe_key = 'booking_confirmed:' || t134j_bk(:U3, :C)), 'creator_session_confirmed');
select expect_num('3 no generic booking email and no pending one',
  (select count(*) from notifications where member_id = t134j_mem(:U3)
     and template_key in ('booking_confirmed', 'creator_session_pending', 'flex_booking_pending')), 0);

-- =============================================================================
-- 4. An on-time cancel
-- =============================================================================
select expect_num('4 creator three holds no credit while booked', t134j_credits(:U3), 0);
select expect_text('4 she cancels C in time: the class comes back',
  (select (j ->> 'status') || '/' || (j ->> 'credit_returned') from (select t134j_cancel(:U3, t134j_bk(:U3, :C)) j) x), 'cancelled/true');
select expect_num('4 the free class is back', t134j_credits(:U3), 1);
select expect_text('4 the reminder is cancelled',
  (select status::text from notifications where dedupe_key = 'class_reminder:' || t134j_bk(:U3, :C)), 'cancelled');
select expect_text('4 and its push is skipped',
  (select status || '/' || skip_reason from push_outbox where dedupe_key = 'class_reminder:' || t134j_bk(:U3, :C) || ':push'),
  'skipped/booking_cancelled');
select expect_text('4 her status is back to signed in',
  creator_status_run((select id from creator_applicants where member_id = t134j_mem(:U3))), 'signed_in');
select expect_text('4 she books B', t134j_book(:U3, :B) ->> 'status', 'booked');

-- =============================================================================
-- 5. A late cancel
-- =============================================================================
update studio_settings set cancellation_cutoff_minutes = 14 * 24 * 60 where studio_id = :S;  -- now is past the cut-off
select expect_text('5 the page has no Cancel once past the cut-off: cancel_by is past',
  (select ((j -> 'campaigns' -> 0 -> 'booking' ->> 'cancel_by')::timestamptz < now())::text
     from (select t134j_as(:U3, format('select creator_home(%L)', :S)) j) x), 'true');
select expect_text('5 she cancels B late: the class is used',
  (select (j ->> 'status') || '/' || (j ->> 'credit_returned') || '/' || (j ->> 'reason')
     from (select t134j_cancel(:U3, t134j_bk(:U3, :B)) j) x),
  'late_cancelled/false/Cancelled inside the notice period, so the class is used.');
update studio_settings set cancellation_cutoff_minutes = 720 where studio_id = :S;
select expect_num('5 the free class is used', t134j_credits(:U3), 0);
select expect_text('5 the booking stays on the roster as late cancelled',
  (select status::text from bookings where id = t134j_bk(:U3, :B)), 'late_cancelled');
select expect_num('5 the coach keeps the head', class_seats_used_run(:B), 1);
select expect_text('5 her status is late_cancelled',
  creator_status_run((select id from creator_applicants where member_id = t134j_mem(:U3))), 'late_cancelled');
select expect_text('5 she cannot book another session', t134j_book(:U3, :A) ->> 'failure_reason', 'creator_only');
select expect_text('5 nor B again', t134j_book(:U3, :B) ->> 'failure_reason', 'creator_only');
select expect_text('5 the Intro Offer card, marked missed',
  (select (j -> 'upsell' ->> 'name') || '/' || (j -> 'upsell' ->> 'missed')
     from (select t134j_as(:U3, format('select creator_home(%L)', :S)) j) x), 'Intro Offer/true');
select expect_num('5 no fee was charged', (select count(*) from payments where booking_id = t134j_bk(:U3, :B)), 0);

-- =============================================================================
-- 6. A no-show
-- =============================================================================
select expect_text('6 creator four books A', t134j_book(:U4, :A) ->> 'status', 'booked');
select expect_text('6 she got the creator confirmation for a confirmed session',
  (select template_key from notifications where dedupe_key = 'booking_confirmed:' || t134j_bk(:U4, :A)), 'creator_session_confirmed');
update bookings set status = 'no_show' where id = t134j_bk(:U4, :A);
select expect_num('6 the free class is used', t134j_credits(:U4), 0);
select expect_text('6 her status is no_show',
  creator_status_run((select id from creator_applicants where member_id = t134j_mem(:U4))), 'no_show');
select expect_num('6 the coach keeps every head: three', class_seats_used_run(:A), 3);
select expect_text('6 she cannot book another session', t134j_book(:U4, :B) ->> 'failure_reason', 'creator_only');
select expect_text('6 the Intro Offer card, missed',
  (select t134j_as(:U4, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'missed'), 'true');
-- No-show wins over a late cancel (a second booking, written as the roster would).
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at, cancelled_at)
values (:S, :C, t134j_mem(:U4), 'late_cancelled', 'membership', now(), now());
select expect_text('6 a no-show and a late cancel read no_show',
  creator_status_run((select id from creator_applicants where member_id = t134j_mem(:U4))), 'no_show');
update bookings set status = 'attended' where id = t134j_bk(:U1, :A);
select expect_text('6 a creator who came: the card is not missed',
  (select t134j_as(:U1, format('select creator_home(%L)', :S)) -> 'upsell' ->> 'missed'), 'false');

-- =============================================================================
-- 7. cancel_by, and the staff rows
-- =============================================================================
select expect_true('7 cancel_by is the studio cut-off',
  creator_cancel_by_run(t134j_bk(:U2, :A)) = (select starts_at from class_occurrences where id = :A) - interval '720 minutes');
update bookings set free_cancel_until = (select starts_at from class_occurrences where id = :A) - interval '1 hour'
 where id = t134j_bk(:U2, :A);
select expect_true('7 a later free_cancel_until wins',
  creator_cancel_by_run(t134j_bk(:U2, :A)) = (select starts_at from class_occurrences where id = :A) - interval '1 hour');
select expect_text('7 the page reads the same moment',
  (select (j -> 'campaigns' -> 0 -> 'booking' ->> 'cancel_by')::timestamptz = (select starts_at from class_occurrences where id = :A) - interval '1 hour'
     from (select t134j_as(:U2, format('select creator_home(%L)', :S)) j) x)::text, 'true');
create temp table t134j_rows as
select x from (select t134j_as(:OWN, format('select creator_applicant_rows(%L)', (select id from t134j_c))) j) y,
       jsonb_array_elements(y.j) x;
select expect_text('7 the staff rows read both statuses apart',
  (select string_agg((x ->> 'name') || '=' || (x ->> 'status'), ', ' order by x ->> 'name') from t134j_rows
    where x ->> 'name' in ('Three Creator', 'Four Creator')),
  'Four Creator=no_show, Three Creator=late_cancelled');

-- =============================================================================
-- 8. Security
-- =============================================================================
select expect_num('8 the four helpers are closed to client roles',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('creator_cancel_by_run', 'creator_cancel_line_run', 'creator_confirmed_payload_run', 'creator_reminder_payload_run')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))), 0);
select expect_num('8 anon is exactly sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not like 't134j\_%' and p.proname <> 'call_jsonb'), 16);
