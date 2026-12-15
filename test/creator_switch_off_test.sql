-- =============================================================================
-- Step 61: Decision 134 (k), a creator session switched off is decided again,
-- and Decision 101 (c), coach cancellation emails name the time.
-- UUID space c134eb00, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
--   1. Grants: one set_creator_session, with the confirm parameter; signed-in
--      staff only; a stranger and front desk are refused.
--   2. Own tier core or always: a committed creator session with no bookings
--      switches off back to its tier, still committed, nothing cancelled.
--   3. Before the flex cut-off: a committed creator session with no bookings
--      switches off to an ordinary undecided flex class, pay line gone, no notice.
--   4. A creator session with a creator booked refuses the switch-off as before.
--   5. The 11 Dec sequence: cancelled at the cut-off, restored, booking removed,
--      switched off. Without the confirm nothing changes; with it the class is
--      cancelled as minimum not met, marks cleared, pay 0, one coach notice
--      naming the time.
--   6. The senders: {when} carries the time in the 12 hour and the 24 hour clock
--      for flex_emptied_run and for the studio cancel; the "still runs" coach
--      notice follows the clock setting.
--   7. Anon is sixteen.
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
create or replace function t134k_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134k_book(uid text, p_occ uuid) returns jsonb language sql as $$
  select t134k_as(uid, format('select to_jsonb(book_class(%L::uuid, (select id from members where user_id = %L::uuid and studio_id = %L::uuid), ''member''))',
                              p_occ, uid, 'c134eb00-0000-0000-0000-000000000001'));
$$;
create or replace function t134k_plain(p_occ uuid, p_member uuid) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (v, (select studio_id from class_occurrences where id = p_occ), p_occ, p_member, 'booked', 'comp', now());
  update class_occurrences set booked_count = booked_count + 1 where id = p_occ;
  return v;
end $$;
-- The coach's class notices for one class, newest first.
create or replace function t134k_when(p_occ uuid, p_key text) returns text language sql as $$
  select string_agg(n.payload ->> 'when', ' | ' order by n.created_at)
    from notifications n
   where n.template_key = p_key and n.recipient_type = 'staff'
     and n.user_id = 'c134eb00-0000-0000-0000-0000000000c1'
     and (n.payload ->> 'occurrence_id' = p_occ::text or p_key = 'booking_cancelled_committed');
$$;

\set S '''c134eb00-0000-0000-0000-000000000001'''
\set OWN '''c134eb00-0000-0000-0000-0000000000a1'''
\set DESK '''c134eb00-0000-0000-0000-0000000000a2'''
\set STR '''c134eb00-0000-0000-0000-0000000000a3'''
\set COACH '''c134eb00-0000-0000-0000-0000000000c1'''
\set U1 '''c134eb00-0000-0000-0000-0000000000e1'''
\set U2 '''c134eb00-0000-0000-0000-0000000000e2'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134eb00-0000-0000-0000-0000000000a1', 'c134k-own@example.com', now()),
  ('c134eb00-0000-0000-0000-0000000000a2', 'c134k-desk@example.com', now()),
  ('c134eb00-0000-0000-0000-0000000000a3', 'c134k-stranger@example.com', now()),
  ('c134eb00-0000-0000-0000-0000000000c1', 'c134k-coach@example.com', now()),
  ('c134eb00-0000-0000-0000-0000000000e1', 'c134k-one@creator.example', now()),
  ('c134eb00-0000-0000-0000-0000000000e2', 'c134k-two@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134eb00%';

-- S runs flex (cut-off 24 hours before, minimum 2) and core, 12 hour clock.
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Switch Off Studio', 'c134k-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             flex_enabled, guarantees_enabled, flex_min_bookings, flex_deadline_mode,
                             flex_deadline_hours, core_cutoff_hours, late_flex_cutoff_minutes) values
  (:S, false, '12h', 30, 0, true, true, 2, 'hours_before', 24, 24, 60);
insert into locations (id, studio_id, name, is_primary) values
  ('c134eb00-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134eb00-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134k-own@example.com', 'owner', 'active'),
  ('c134eb00-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134k-desk@example.com', 'front_desk', 'active'),
  ('c134eb00-0000-0000-0000-0000000aa0c1', :S, :COACH, 'c134k-coach@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c134eb00-0000-0000-0000-0000000d0001', :S, 'c134eb00-0000-0000-0000-0000000aa0c1', 'Kai Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134eb00-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('c134eb00-0000-0000-0000-00000000ae01', :S, 'Mo', 'Member', 'c134k-mo@example.com', 'active'),
  ('c134eb00-0000-0000-0000-00000000ae02', :S, 'Lu', 'Member', 'c134k-lu@example.com', 'active');

-- The term sheet ladder for Kai: 1 to 2 pax 900, then 75 a head.
alter table instructor_rate_versions disable trigger tg_rate_version_require_total;
insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, pay_tier,
    base_rate_cents, per_head_rate_cents, per_head_threshold, full_house_bonus_cents,
    private_rate_cents, duo_rate_cents, trio_rate_cents, created_by)
values (:S, 'c134eb00-0000-0000-0000-0000000d0001', current_date - 60, 'PHP', 'senior',
        90000, 7500, 2, 0, 100000, 140000, 160000, :OWN);
alter table instructor_rate_versions enable trigger tg_rate_version_require_total;

-- Classes on day D (three days from today, studio time), Kai teaching.
create temp table t134k_d as
select ((now() at time zone 'Asia/Manila')::date + 3) as d;
create or replace function t134k_occ(p_id text, p_hhmm text, p_tier text, p_min int)
returns uuid language plpgsql as $$
declare v_at timestamptz := ((select d from t134k_d) + p_hhmm::time) at time zone 'Asia/Manila';
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name, flex, guarantee_tier, minimum_bookings)
  values (p_id::uuid, 'c134eb00-0000-0000-0000-000000000001', 'c134eb00-0000-0000-0000-00000000000a',
          'c134eb00-0000-0000-0000-00000000cc01', 'c134eb00-0000-0000-0000-0000000d0001',
          v_at, v_at + interval '50 minutes', 6, 'scheduled', 'assigned', 'Reformer',
          p_tier = 'flex', p_tier::guarantee_tier, p_min);
  return p_id::uuid;
end $$;

\set KC '''c134eb00-0000-0000-0000-0000000c0001'''
\set KA '''c134eb00-0000-0000-0000-0000000c0002'''
\set KF '''c134eb00-0000-0000-0000-0000000c0003'''
\set KB '''c134eb00-0000-0000-0000-0000000c0004'''
\set KX '''c134eb00-0000-0000-0000-0000000c0005'''
\set P1 '''c134eb00-0000-0000-0000-0000000c0006'''
\set P2 '''c134eb00-0000-0000-0000-0000000c0007'''
\set Q1 '''c134eb00-0000-0000-0000-0000000c0008'''
\set Q2 '''c134eb00-0000-0000-0000-0000000c0009'''
\set R1 '''c134eb00-0000-0000-0000-0000000c000a'''

select t134k_occ('c134eb00-0000-0000-0000-0000000c0001', '07:00', 'core', null);
select t134k_occ('c134eb00-0000-0000-0000-0000000c0002', '08:00', 'always', null);
select t134k_occ('c134eb00-0000-0000-0000-0000000c0003', '09:00', 'flex', 3);
select t134k_occ('c134eb00-0000-0000-0000-0000000c0004', '10:00', 'flex', 2);
select t134k_occ('c134eb00-0000-0000-0000-0000000c0005', '19:00', 'flex', 2);

create temp table t134k_c as
select (t134k_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Collab"}')) ->> 'id')::uuid as id;
grant select on t134k_c, t134k_d to authenticated;
insert into creator_applicants (studio_id, campaign_id, name, email, instagram_handle)
select :S, (select id from t134k_c), v.n, v.e, v.h
  from (values ('One Creator', 'c134k-one@creator.example', '@one'),
               ('Two Creator', 'c134k-two@creator.example', '@two')) v(n, e, h);
select expect_text('0 fixture: two creators invited',
  (select x ->> 'sent' from (select t134k_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     (select array_agg(id) from creator_applicants where campaign_id = (select id from t134k_c)))) x) y), '2');
update members set user_id = u.id
  from auth.users u where lower(members.email) = lower(u.email) and members.studio_id = :S and u.id::text like 'c134eb00-0000-0000-0000-0000000000e%';

select expect_true('0 fixture: five classes become creator sessions',
  (select bool_and((t134k_as(:OWN, format('select set_creator_session(%L, %L)', o, (select id from t134k_c))) ->> 'ok')::boolean)
     from unnest(array[:KC, :KA, :KF, :KB, :KX]::uuid[]) o));
delete from notifications where studio_id = :S;

-- =============================================================================
-- 1. Grants and who may switch
-- =============================================================================
select expect_num('1 one set_creator_session, and it takes the confirm',
  (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'set_creator_session'
      and pg_get_function_identity_arguments(oid) = 'p_occurrence_id uuid, p_campaign_id uuid, p_confirm boolean'), 1);
select expect_num('1 the old two-argument one is gone',
  (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname = 'set_creator_session'), 1);
select expect_text('1 anon cannot call it, signed-in staff and the service can',
  concat_ws('/', has_function_privilege('anon', 'set_creator_session(uuid, uuid, boolean)', 'execute'),
                 has_function_privilege('authenticated', 'set_creator_session(uuid, uuid, boolean)', 'execute'),
                 has_function_privilege('service_role', 'set_creator_session(uuid, uuid, boolean)', 'execute')), 'f/t/t');
select expect_true('1 the three re-issued senders stay closed to client roles',
  (select bool_and(not has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('authenticated', p.oid, 'execute'))
     from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('flex_emptied_run', 'cancel_occurrences_for_period_run', 'tg_notify_committed_cancel')));
select expect_text('1 a stranger (staff of no studio) is refused',
  t134k_as(:STR, format('select set_creator_session(%L, null, true)', :KC)) ->> 'err', 'PT403');
select expect_text('1 front desk is refused',
  t134k_as(:DESK, format('select set_creator_session(%L, null, true)', :KC)) ->> 'err', 'PT403');

-- =============================================================================
-- 2. Own tier core or always: back to the tier, nothing cancelled
-- =============================================================================
update class_occurrences set committed_at = now(), flex_reached_minimum_at = now(), booked_at_cutoff = 0
 where id in (:KC, :KA);
select expect_num('2 fixture: both committed classes have a pay line',
  (select count(*) from instructor_pay_records where occurrence_id in (:KC, :KA) and type = 'class'), 2);
select expect_text('2 the core one switches off with no confirm and no decision',
  (select (j ->> 'ok') || '/' || coalesce(j ->> 'decided', '-')
     from (select t134k_as(:OWN, format('select set_creator_session(%L, null)', :KC)) j) x), 'true/-');
select expect_text('2 it is core again, still scheduled and committed',
  (select concat_ws('/', flex, guarantee_tier, status, committed_at is not null, creator_campaign_id is null)
     from class_occurrences where id = :KC), 'f/core/scheduled/t/t');
select expect_text('2 the always-runs one too',
  (select (j ->> 'ok') || '/' || coalesce(j ->> 'decided', '-')
     from (select t134k_as(:OWN, format('select set_creator_session(%L, null)', :KA)) j) x), 'true/-');
select expect_text('2 it is always again, still scheduled and committed',
  (select concat_ws('/', flex, guarantee_tier, status, committed_at is not null)
     from class_occurrences where id = :KA), 'f/always/scheduled/t');
select expect_num('2 both pay lines are still there',
  (select count(*) from instructor_pay_records where occurrence_id in (:KC, :KA) and type = 'class'), 2);

-- =============================================================================
-- 3. Before the flex cut-off: undecided flex again
-- =============================================================================
update class_occurrences set committed_at = now(), flex_reached_minimum_at = now(), core_reached_minimum_at = now(),
       booked_at_cutoff = 0 where id = :KF;
select expect_num('3 fixture: the committed class has a held pay line',
  (select count(*) from instructor_pay_records where occurrence_id = :KF and type = 'class'), 1);
select expect_text('3 it switches off with no confirm, decided as undecided',
  (select (j ->> 'ok') || '/' || coalesce(j ->> 'decided', '-')
     from (select t134k_as(:OWN, format('select set_creator_session(%L, null)', :KF)) j) x), 'true/undecided');
select expect_text('3 flex with its own minimum of 3, scheduled, every mark cleared',
  (select concat_ws('/', flex, guarantee_tier, minimum_bookings, status, committed_at is null,
                    flex_reached_minimum_at is null, core_reached_minimum_at is null, coalesce(booked_at_cutoff::text, '-'),
                    creator_campaign_id is null, hidden_from_members)
     from class_occurrences where id = :KF), 't/flex/3/scheduled/t/t/t/-/t/f');
select expect_num('3 the held pay line is gone',
  (select count(*) from instructor_pay_records where occurrence_id = :KF and type = 'class'), 0);
select expect_num('3 nobody was told anything', (select count(*) from notifications where studio_id = :S), 0);
select expect_text('3 the audit row says how it was decided',
  (select after ->> 'decided' from audit_logs where entity_id = :KF and action = 'occurrence.creator_session'
    order by created_at desc limit 1), 'undecided');
select expect_true('3 it is pending at the cut-off like any flex class',
  exists (select 1 from occurrence_guarantee_run(:KF) g where g.tier = 'flex' and g.minimum = 3 and g.cutoff_at > now()));

-- =============================================================================
-- 4. A creator booked: the switch-off is refused as before
-- =============================================================================
select expect_text('4 creator two books KB', t134k_book(:U2, :KB) ->> 'status', 'booked');
select expect_text('4 switching off is refused, with or without the confirm',
  (t134k_as(:OWN, format('select set_creator_session(%L, null)', :KB)) ->> 'msg') || ' | '
    || (t134k_as(:OWN, format('select set_creator_session(%L, null, true)', :KB)) ->> 'msg'),
  'Creators are booked on this class. It stays a creator session while they are. | Creators are booked on this class. It stays a creator session while they are.');
select expect_true('4 and it is still a creator session',
  (select creator_campaign_id is not null and status = 'scheduled' from class_occurrences where id = :KB));

-- =============================================================================
-- 5. The 11 Dec sequence
-- =============================================================================
select expect_text('5 creator one books KX alone', t134k_book(:U1, :KX) ->> 'status', 'booked');
-- Time passes: every class's flex and core cut-off is now behind us.
update studio_settings set flex_deadline_hours = 168, core_cutoff_hours = 168 where studio_id = :S;
select sweep_commitments();
select expect_text('5 KX did not reach 2: cancelled at the cut-off as minimum not met',
  (select status::text || '/' || cancellation_cause::text from class_occurrences where id = :KX), 'cancelled/unmet_minimum');
select expect_text('5 the owner runs it anyway: one seat restored',
  (select (j ->> 'ok') || '/' || (j ->> 'restored')
     from (select t134k_as(:OWN, format('select run_cancelled_class_anyway(%L)', :KX)) j) x), 'true/1');
select expect_text('5 it is committed, pinned to run, with a 900 pay line',
  (select concat_ws('/', o.status, o.guarantee_tier, o.committed_at is not null, o.flex_reached_minimum_at is not null,
            (select amount_cents from instructor_pay_records where occurrence_id = o.id and type = 'class'))
     from class_occurrences o where o.id = :KX), 'scheduled/always/t/t/90000');
select expect_true('5 the owner removes the booking',
  coalesce((t134k_as(:OWN, format('select to_jsonb(staff_remove_booking(%L))',
     (select id from bookings where occurrence_id = :KX and status = 'booked')))) ->> 'err', '') = '');
select expect_text('5 pinned and empty, it is left alone: still running, still 900',
  (select concat_ws('/', o.status, o.guarantee_tier, o.committed_at is not null,
            (select count(*) from bookings b where b.occurrence_id = o.id and b.status in ('booked','attended','pending_payment')),
            (select amount_cents from instructor_pay_records where occurrence_id = o.id and type = 'class'))
     from class_occurrences o where o.id = :KX), 'scheduled/always/t/0/90000');
delete from notifications where studio_id = :S;
delete from push_outbox where studio_id = :S;

select expect_text('5 switching off without the confirm asks first',
  (select (j ->> 'ok') || '/' || (j ->> 'reason') || '/' || ((j ->> 'occurrence_id') = :KX::text)
     from (select t134k_as(:OWN, format('select set_creator_session(%L, null)', :KX)) j) x), 'false/confirm_cancel/true');
select expect_text('5 and changes nothing: still a creator session, pinned, committed, 900',
  (select concat_ws('/', o.creator_campaign_id is not null, o.hidden_from_members, o.status, o.guarantee_tier,
            o.committed_at is not null, o.creator_tier_saved is not null,
            (select amount_cents from instructor_pay_records where occurrence_id = o.id and type = 'class'))
     from class_occurrences o where o.id = :KX), 't/t/scheduled/always/t/t/90000');
select expect_num('5 nobody was told', (select count(*) from notifications where studio_id = :S), 0);
select expect_text('5 a false confirm is the same',
  t134k_as(:OWN, format('select set_creator_session(%L, null, false)', :KX)) ->> 'reason', 'confirm_cancel');

select expect_text('5 with the confirm it switches off and is cancelled',
  (select (j ->> 'ok') || '/' || (j ->> 'decided')
     from (select t134k_as(:OWN, format('select set_creator_session(%L, null, true)', :KX)) j) x), 'true/cancelled');
select expect_text('5 cancelled as minimum not met, an ordinary flex class, every mark cleared',
  (select concat_ws('/', status, cancellation_cause, flex, guarantee_tier, minimum_bookings, creator_campaign_id is null,
                    committed_at is null, flex_reached_minimum_at is null, core_reached_minimum_at is null, booked_at_cutoff)
     from class_occurrences where id = :KX), 'cancelled/unmet_minimum/t/flex/2/t/t/t/t/0');
select expect_text('5 the pay line is 0 with no holding fee',
  (select amount_cents || '/' || coalesce(basis ->> 'holding_fee', 'false') || '/' || (basis ->> 'flex_emptied')
     from instructor_pay_records where occurrence_id = :KX and type = 'class'), '0/false/true');
select expect_num('5 the coach gets one cancellation notice',
  (select count(*) from notifications where studio_id = :S and template_key = 'instructor_class_cancelled'
      and recipient_type = 'staff' and user_id = :COACH), 1);
select expect_num('5 and nobody else gets anything',
  (select count(*) from notifications where studio_id = :S and template_key <> 'instructor_class_cancelled'), 0);
select expect_text('5 it names the time with the date, 12 hour clock',
  t134k_when(:KX, 'instructor_class_cancelled'),
  to_char((select d from t134k_d), 'FMDay FMDD FMMonth YYYY') || ', 7:00 PM');
select expect_text('5 the platform subject reads with the time',
  (select r.subject from notifications n, lateral render_notification(n.id) r
    where n.studio_id = :S and n.template_key = 'instructor_class_cancelled'),
  'Reformer on ' || to_char((select d from t134k_d), 'FMDay FMDD FMMonth YYYY') || ', 7:00 PM was cancelled');
select expect_text('5 the audit trail: decided cancelled, emptied, pay corrected',
  (select string_agg(action || coalesce(':' || (after ->> 'decided'), ''), ' | ' order by action)
     from audit_logs where studio_id = :S and created_at >= (select cancelled_at from class_occurrences where id = :KX)
      and action in ('occurrence.creator_session', 'occurrence.flex_emptied', 'pay.line_corrected')
      and (entity_id = :KX or after ->> 'occurrence_id' = :KX::text)),
  'occurrence.creator_session:cancelled | occurrence.flex_emptied | pay.line_corrected');

-- =============================================================================
-- 6. The senders
-- =============================================================================
-- These classes are made now, after the cut-off sweep above has run.
select t134k_occ('c134eb00-0000-0000-0000-0000000c0006', '12:00', 'flex', 2);
select t134k_occ('c134eb00-0000-0000-0000-0000000c0007', '13:00', 'flex', 2);
select t134k_occ('c134eb00-0000-0000-0000-0000000c0008', '14:00', 'core', null);
select t134k_occ('c134eb00-0000-0000-0000-0000000c0009', '15:00', 'core', null);
select t134k_occ('c134eb00-0000-0000-0000-0000000c000a', '16:00', 'core', null);
delete from notifications where studio_id = :S;
-- flex_emptied_run, 24 hour clock: a committed plain flex class with nobody on it.
update class_occurrences set committed_at = now(), flex_reached_minimum_at = now(), booked_at_cutoff = 1 where id in (:P1, :P2);
update studio_settings set time_format = '24h' where studio_id = :S;
select expect_true('6 flex_emptied_run cancels the empty committed class (24 hour clock)',
  (flex_emptied_run(:P1) ->> 'cancelled')::boolean);
select expect_text('6 its notice names the time, 24 hour',
  t134k_when(:P1, 'instructor_class_cancelled'),
  to_char((select d from t134k_d), 'FMDay FMDD FMMonth YYYY') || ', 12:00');
update studio_settings set time_format = '12h' where studio_id = :S;
select expect_true('6 and again in the 12 hour clock',
  (flex_emptied_run(:P2) ->> 'cancelled')::boolean);
select expect_text('6 its notice names the time, 12 hour',
  t134k_when(:P2, 'instructor_class_cancelled'),
  to_char((select d from t134k_d), 'FMDay FMDD FMMonth YYYY') || ', 1:00 PM');

-- The studio cancel from the Schedule or roster.
select expect_text('6 the owner cancels a class (12 hour clock)',
  t134k_as(:OWN, format('select cancel_occurrences_for_period(%L, ''one'', ''studio_fault'', ''Burst pipe'')', :Q1)) ->> 'cancelled', '1');
select expect_text('6 the coach notice names the time, 12 hour',
  t134k_when(:Q1, 'instructor_class_cancelled'),
  to_char((select d from t134k_d), 'FMDay FMDD FMMonth YYYY') || ', 2:00 PM');
update studio_settings set time_format = '24h' where studio_id = :S;
select expect_text('6 the owner cancels another (24 hour clock)',
  t134k_as(:OWN, format('select cancel_occurrences_for_period(%L, ''one'', ''studio_fault'', ''Burst pipe'')', :Q2)) ->> 'cancelled', '1');
select expect_text('6 the coach notice names the time, 24 hour',
  t134k_when(:Q2, 'instructor_class_cancelled'),
  to_char((select d from t134k_d), 'FMDay FMDD FMMonth YYYY') || ', 15:00');

-- "A member cancelled, but it still runs": a committed class loses one of two.
create temp table t134k_b as
select t134k_plain(:R1, 'c134eb00-0000-0000-0000-00000000ae01') as b1,
       t134k_plain(:R1, 'c134eb00-0000-0000-0000-00000000ae02') as b2;
update class_occurrences set committed_at = coalesce(committed_at, now()), booked_at_cutoff = 2 where id = :R1;
delete from notifications where studio_id = :S;
update bookings set status = 'cancelled', cancelled_at = now() where id = (select b1 from t134k_b);
select expect_text('6 the still-runs notice follows the 24 hour clock',
  t134k_when(:R1, 'booking_cancelled_committed'),
  to_char((select d from t134k_d), 'FMDay FMDD FMMon') || ', 16:00');
update studio_settings set time_format = '12h' where studio_id = :S;
delete from notifications where studio_id = :S;
update bookings set status = 'cancelled', cancelled_at = now() where id = (select b2 from t134k_b);
select expect_text('6 and the 12 hour clock',
  t134k_when(:R1, 'booking_cancelled_committed'),
  to_char((select d from t134k_d), 'FMDay FMDD FMMon') || ', 4:00 PM');

-- =============================================================================
-- 7. Anon
-- =============================================================================
select expect_num('7 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134k\_%' and p.proname <> 'call_jsonb'), 16);
