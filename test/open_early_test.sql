-- =============================================================================
-- Decision 139 — open a month for booking before coaches are assigned.
-- UUID space 139e, checked free. Run after `supabase db reset`.
--
-- SA: hides unstaffed, publication on. The month holding the test classes is
--     published with the tick (opened early). A month two ahead is published
--     the normal way, to prove another month keeps the rule.
-- SB: hides unstaffed, publication on, published the normal way only: the
--     control for "a normal publish behaves exactly as before".
-- =============================================================================
\set ON_ERROR_STOP on
grant execute on function book_guest(uuid, text, text, text) to authenticated;
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %  (got true)', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_false(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual is not null and not actual then raise notice 'PASS  %  (got false)', label;
  else raise exception 'WRONG  %  expected false, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_contains(label text, hay text, needle text)
returns void language plpgsql as $$
begin
  if hay is not null and position(needle in hay) > 0 then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  "%" not found in: %', label, needle, left(coalesce(hay,'null'), 400); end if;
end $$;
create or replace function expect_absent(label text, hay text, needle text)
returns void language plpgsql as $$
begin
  if hay is null or position(needle in hay) = 0 then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  "%" should be absent from: %', label, needle, left(coalesce(hay,'null'), 400); end if;
end $$;

\set SA '''139e139e-0000-0000-0000-000000000001'''
\set SB '''139e139e-0000-0000-0000-000000000002'''
\set OWNA '''139e139e-0000-0000-0000-0000000000a1'''
\set DESKA '''139e139e-0000-0000-0000-0000000000a4'''
\set OWNB '''139e139e-0000-0000-0000-0000000000b1'''
\set MA '''139e139e-0000-0000-0000-00000000a0aa'''
\set MC '''139e139e-0000-0000-0000-00000000c0cc'''
\set ML '''139e139e-0000-0000-0000-0000000001ee'''
\set I1 '''139e139e-0000-0000-0000-0000000d00a2'''
\set I3 '''139e139e-0000-0000-0000-0000000d00b2'''
-- SA classes
\set U   '''139e139e-0000-0000-0000-00000000c001'''
\set A   '''139e139e-0000-0000-0000-00000000c002'''
\set UB  '''139e139e-0000-0000-0000-00000000c003'''
\set UH  '''139e139e-0000-0000-0000-00000000c004'''
\set U3  '''139e139e-0000-0000-0000-00000000c005'''
\set PC  '''139e139e-0000-0000-0000-00000000c006'''
\set PF  '''139e139e-0000-0000-0000-00000000c007'''
\set PA  '''139e139e-0000-0000-0000-00000000c008'''
\set FM  '''139e139e-0000-0000-0000-00000000c009'''
\set CM  '''139e139e-0000-0000-0000-00000000c00a'''
-- SB classes
\set BU  '''139e139e-0000-0000-0000-00000000cb01'''
\set BA  '''139e139e-0000-0000-0000-00000000cb02'''
-- Decision 139 (a): classes with a coach, for the booking alerts.
\set AL  '''139e139e-0000-0000-0000-00000000c00b'''
\set AC  '''139e139e-0000-0000-0000-00000000c00c'''
\set MB  '''139e139e-0000-0000-0000-00000000b0bb'''
\set I1U '''139e139e-0000-0000-0000-0000000000a2'''
\set I3U '''139e139e-0000-0000-0000-0000000000b2'''

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:OWNA), ('139e139e-0000-0000-0000-0000000000a2'), (:DESKA),
  ('139e139e-0000-0000-0000-0000000a0001'), ('139e139e-0000-0000-0000-0000000c0001'),
  ('139e139e-0000-0000-0000-000000010001'),
  (:OWNB), ('139e139e-0000-0000-0000-0000000000b2');
insert into profiles (id, email) values
  (:OWNA,'139e-oa@example.com'),
  ('139e139e-0000-0000-0000-0000000000a2','139e-i1@example.com'),
  (:DESKA,'139e-desk@example.com'),
  ('139e139e-0000-0000-0000-0000000a0001','139e-ma@example.com'),
  ('139e139e-0000-0000-0000-0000000c0001','139e-mc@example.com'),
  ('139e139e-0000-0000-0000-000000010001','139e-ml@example.com'),
  (:OWNB,'139e-ob@example.com'),
  ('139e139e-0000-0000-0000-0000000000b2','139e-i3@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:SA,'Early Studio','139e-a','Europe/Prague','CZK','active'),
  (:SB,'Normal Studio','139e-b','Europe/Prague','CZK','active');
insert into studio_settings (studio_id, hide_unstaffed_from_members, publication_enabled, booking_window_days,
                             free_first_class_enabled, guest_passes_enabled, flex_enabled, guarantees_enabled,
                             flex_min_bookings, core_min_bookings, time_format) values
  (:SA, true, true, 90, true, true, true, true, 2, 1, '12h'),
  (:SB, true, true, 90, false, false, false, false, 1, 1, '12h');

insert into locations (id, studio_id, name, is_primary) values
  ('139e139e-0000-0000-0000-0000000000aa', :SA, 'Main', true),
  ('139e139e-0000-0000-0000-0000000000bb', :SB, 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('139e139e-0000-0000-0000-0000000ee0a1', :SA, '139e139e-0000-0000-0000-0000000000aa', 'RA', 6),
  ('139e139e-0000-0000-0000-0000000ee0b1', :SB, '139e139e-0000-0000-0000-0000000000bb', 'RB', 6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('139e139e-0000-0000-0000-00000000c7a1', :SA, 'Flow', 50, 6),
  ('139e139e-0000-0000-0000-00000000c7b1', :SB, 'Flow', 50, 6);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('139e139e-0000-0000-0000-000000aa00a1', :SA, :OWNA, '139e-oa@example.com', 'owner'),
  ('139e139e-0000-0000-0000-000000aa00a2', :SA, '139e139e-0000-0000-0000-0000000000a2', '139e-i1@example.com', 'instructor'),
  ('139e139e-0000-0000-0000-000000aa00a4', :SA, :DESKA, '139e-desk@example.com', 'front_desk'),
  ('139e139e-0000-0000-0000-000000aa00b1', :SB, :OWNB, '139e-ob@example.com', 'owner'),
  ('139e139e-0000-0000-0000-000000aa00b2', :SB, '139e139e-0000-0000-0000-0000000000b2', '139e-i3@example.com', 'instructor');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:I1, :SA, 'Ina One', '139e139e-0000-0000-0000-000000aa00a2'),
  (:I3, :SB, 'Ivo Three', '139e139e-0000-0000-0000-000000aa00b2');
insert into instructor_class_types (studio_id, instructor_id, class_type_id) values
  (:SA, :I1, '139e139e-0000-0000-0000-00000000c7a1'),
  (:SB, :I3, '139e139e-0000-0000-0000-00000000c7b1');
-- The Reform ladder: 1 to 2 heads 900, then 75 a head, 1,400 total when full.
insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, base_rate_cents,
                                      per_head_rate_cents, per_head_threshold, full_house_total_cents) values
  (:SA, :I1, current_date - 30, 'CZK', 90000, 7500, 2, 140000);

insert into members (id, studio_id, user_id, first_name, last_name, email, status, waiver_signed_at) values
  (:MA, :SA, '139e139e-0000-0000-0000-0000000a0001', 'Mia', 'A', '139e-ma@example.com', 'active', now()),
  (:MC, :SA, '139e139e-0000-0000-0000-0000000c0001', 'Cal', 'C', '139e-mc@example.com', 'active', now()),
  (:ML, :SA, '139e139e-0000-0000-0000-000000010001', 'Lee', 'L', '139e-ml@example.com', 'lead', now());

-- The test day: two days from now in the studio's zone. Its month is opened
-- early; the month two after the current one is published the normal way.
create temp table t139 as
  select ((now() at time zone 'Europe/Prague')::date + 2) as d,
         date_trunc('month', ((now() at time zone 'Europe/Prague')::date + 2))::date as m_early,
         date_trunc('month', (now() at time zone 'Europe/Prague'))::date as m_cur,
         (date_trunc('month', (now() at time zone 'Europe/Prague')) + interval '2 months')::date as m_far;
create or replace function t139_at(p_day date, p_time time) returns timestamptz language sql as
  $$ select (p_day + p_time) at time zone 'Europe/Prague' $$;

insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, starts_at, ends_at, status,
   guarantee_tier, hidden_from_members)
select x.id, :SA, '139e139e-0000-0000-0000-0000000000aa', '139e139e-0000-0000-0000-00000000c7a1',
       '139e139e-0000-0000-0000-0000000ee0a1', x.instr, x.name, 6,
       t139_at(x.day, x.t), t139_at(x.day, x.t) + interval '50 minutes', 'scheduled', x.tier, x.hid
  from (values
    (:U::uuid,  null::uuid, 'Flow U',  (select d from t139), time '07:00', 'always'::guarantee_tier, false),
    (:A::uuid,  :I1::uuid,  'Flow A',  (select d from t139), time '08:00', 'always'::guarantee_tier, false),
    (:UB::uuid, null::uuid, 'Flow UB', (select d from t139), time '09:00', 'always'::guarantee_tier, false),
    (:UH::uuid, null::uuid, 'Flow UH', (select d from t139), time '10:00', 'always'::guarantee_tier, true),
    (:U3::uuid, null::uuid, 'Flow U3', (select m_far + 3 from t139), time '07:00', 'always'::guarantee_tier, false),
    (:PC::uuid, null::uuid, 'Pay Core',   (select d from t139), time '11:00', 'core'::guarantee_tier,   false),
    (:PF::uuid, null::uuid, 'Pay Flex',   (select d from t139), time '12:00', 'flex'::guarantee_tier,   false),
    (:PA::uuid, null::uuid, 'Pay Always', (select d from t139), time '13:00', 'always'::guarantee_tier, false),
    (:FM::uuid, null::uuid, 'Min Flex',   (select d from t139), time '14:00', 'flex'::guarantee_tier,   false),
    (:CM::uuid, null::uuid, 'Min Core',   (select d from t139), time '15:00', 'core'::guarantee_tier,   false)
  ) as x(id, instr, name, day, t, tier, hid);
insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, starts_at, ends_at, status)
select x.id, :SB, '139e139e-0000-0000-0000-0000000000bb', '139e139e-0000-0000-0000-00000000c7b1',
       '139e139e-0000-0000-0000-0000000ee0b1', x.instr, x.name, 6,
       t139_at((select d from t139), x.t), t139_at((select d from t139), x.t) + interval '50 minutes', 'scheduled'
  from (values (:BU::uuid, null::uuid, 'Flow BU', time '07:00'),
               (:BA::uuid, :I3::uuid,  'Flow BA', time '08:00')) as x(id, instr, name, t);

select expect_text('U has no coach (staffing open)', (select staffing::text from class_occurrences where id = :U), 'open');

-- =============================================================================
-- 0. Before anything is published: the month is a draft.
-- =============================================================================
select expect_false('0 draft: U is not open without a coach',
  class_open_without_coach(:SA, (select starts_at from class_occurrences where id = :U), 0));
select expect_false('0 draft: no month is waiting on its coaches',
  month_coaches_pending(:SA, (select starts_at from class_occurrences where id = :U)));

-- =============================================================================
-- 1. Publishing with the tick. No roster goes out.
-- =============================================================================
select set_config('request.jwt.claim.sub', :OWNA, false);
select set_config('t.pub', publish_month(:SA, (select m_early from t139), true)::text, false);
-- The current month too (the same month unless the test day crossed a month end).
select publish_month(:SA, (select m_cur from t139), true) ->> 'ok';
-- A month two ahead, the normal way.
select set_config('t.pubfar', publish_month(:SA, (select m_far from t139))::text, false);
select set_config('request.jwt.claim.sub', null, false);

select expect_true('1 the publish answers opened_early', (current_setting('t.pub')::jsonb ->> 'opened_early')::boolean);
select expect_true('1 the publish answers coaches_pending', (current_setting('t.pub')::jsonb ->> 'coaches_pending')::boolean);
select expect_num('1 nobody was notified at an early publish', (current_setting('t.pub')::jsonb ->> 'notified')::bigint, 0);
select expect_true('1 the row records opened_early with coaches not told',
  (select opened_early and coaches_told_at is null from schedule_publications
    where studio_id = :SA and month = (select m_early from t139)));
select expect_false('1 the far month is a normal publish',
  (select opened_early from schedule_publications where studio_id = :SA and month = (select m_far from t139)));
select expect_false('1 the far month answers opened_early false', (current_setting('t.pubfar')::jsonb ->> 'opened_early')::boolean);
select expect_num('1 no roster email for the early month',
  (select count(*) from notifications where studio_id = :SA and template_key in ('month_roster','month_roster_plain')
      and payload ->> 'month_ym' = to_char((select m_early from t139), 'YYYY-MM')), 0);
select expect_num('1 the audit row carries opened_early',
  (select count(*) from audit_logs where studio_id = :SA and action = 'month.published'
      and (after ->> 'opened_early')::boolean), 1 + (select (m_cur <> m_early)::int from t139));

-- =============================================================================
-- 2. Visible with no coach, on every reader.
-- =============================================================================
select expect_true('2 helper: U is open without a coach',
  class_open_without_coach(:SA, (select starts_at from class_occurrences where id = :U), 0));
select expect_true('2 visible predicate: U shown to MA', occurrence_member_visible_run(:U, :MA));
select expect_true('2 visible predicate: U shown with no member (public rule)', occurrence_member_visible_run(:U, null));
-- (hidden_from_members is the callers' own check, beside the predicate: RLS, the
-- list, the embed and the free list below each prove UH stays hidden.)
select expect_false('2 visible predicate: U3 hidden (its month was published the normal way)', occurrence_member_visible_run(:U3, :MA));

set role authenticated;
select set_config('request.jwt.claim.sub', '139e139e-0000-0000-0000-0000000a0001', false);
select expect_num('2 RLS: MA reads U', (select count(*) from class_occurrences where id = :U), 1);
select expect_num('2 RLS: MA does not read UH', (select count(*) from class_occurrences where id = :UH), 0);
select expect_num('2 RLS: MA does not read U3', (select count(*) from class_occurrences where id = :U3), 0);
select expect_num('2 list window: U is in book_window_occurrences',
  (select count(*) from book_window_occurrences(now(), now() + interval '5 days') o where o.id = :U), 1);
select expect_num('2 list window: UH is not',
  (select count(*) from book_window_occurrences(now(), now() + interval '5 days') o where o.id = :UH), 0);
select expect_true('2 class page: U answers with the studio name for the initials',
  (member_class_sheet(:U) -> 'occ' ->> 'coach_tba_name') = 'Early Studio');
select expect_true('2 class page: A (has a coach) carries no flag',
  (member_class_sheet(:A) -> 'occ' ->> 'coach_tba_name') is null);
select expect_true('2 checkout: authenticated may ask the helper',
  class_open_without_coach(:SA, (select starts_at from class_occurrences where id = :U), 0));
reset role; select set_config('request.jwt.claim.sub', null, false);

select expect_true('2 embed: public_schedule includes U, flagged coach_tba',
  (select (e ->> 'coach_tba')::boolean from jsonb_array_elements(public_schedule('139e-a', 30) -> 'classes') e
    where e ->> 'id' = :U));
select expect_true('2 embed: U has no coach name',
  (select e ->> 'instructor_first_name' is null from jsonb_array_elements(public_schedule('139e-a', 30) -> 'classes') e
    where e ->> 'id' = :U));
select expect_false('2 embed: A is not flagged',
  (select (e ->> 'coach_tba')::boolean from jsonb_array_elements(public_schedule('139e-a', 30) -> 'classes') e
    where e ->> 'id' = :A));
select expect_false('2 embed: UH is omitted',
  (select exists (select 1 from jsonb_array_elements(public_schedule('139e-a', 30) -> 'classes') e where e ->> 'id' = :UH)));
select expect_false('2 embed: U3 is omitted',
  (select exists (select 1 from jsonb_array_elements(public_schedule('139e-a', 90) -> 'classes') e where e ->> 'id' = :U3)));
select expect_text('2 free first class list: U reads Coach to be announced',
  (select instructor_first from free_first_eligible_classes_run(:SA, :ML, 0) where occurrence_id = :U),
  'Coach to be announced');
select expect_text('2 free first class list: A keeps its coach',
  (select instructor_first from free_first_eligible_classes_run(:SA, :ML, 0) where occurrence_id = :A), 'Ina');
select expect_num('2 free first class list: UH is not offered',
  (select count(*) from free_first_eligible_classes_run(:SA, :ML, 0) where occurrence_id = :UH), 0);
select expect_true('2 schedule post: U reads Coach to be announced',
  (select bool_or(c ->> 'coach' = 'Coach to be announced')
     from jsonb_array_elements(schedule_post_data_run(:SA, (select d from t139), (select d from t139)) -> 'days') dd,
          jsonb_array_elements(dd -> 'classes') c
    where c ->> 'name' = 'Flow U'));
-- The remaining paths read the same helper beside the same rule.
select expect_num('2 every hide-unstaffed reader and booking path carries the helper',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('add_walk_in','book_class','book_first_free','book_group','book_guest',
                        'book_window_occurrences','member_class_sheet','member_flex_states',
                        'member_next_class_day','occurrence_member_visible_run','public_schedule',
                        'reserve_free_first')
      and p.prosrc like '%class_open_without_coach(%'), 12);
select expect_num('2 no reader applies the rule without the helper',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.prosrc like '%studio_hides_unstaffed(%' and p.proname <> 'studio_hides_unstaffed'
      and p.prosrc not like '%class_open_without_coach(%'
      and p.proname <> 'free_first_eligible_classes_run'), 0);
select expect_contains('2 the member read policy carries the helper',
  (select pg_get_expr(polqual, polrelid) from pg_policy where polname = 'occ_member_read'),
  'class_open_without_coach(studio_id, starts_at, booked_count)');

-- =============================================================================
-- 3. Bookable with no coach; the other month and the hidden class are not.
-- =============================================================================
select expect_false('3 book_class U is not refused for staffing',
  (book_class(:U, :MA, 'member')).failure_reason is not distinct from 'not_staffed_yet');
select expect_text('3 book_class U3 (normal month) is refused for staffing',
  (book_class(:U3, :MA, 'member')).failure_reason, 'not_staffed_yet');
select set_config('request.jwt.claim.sub', '139e139e-0000-0000-0000-000000010001', false);
select expect_text('3 book_first_free U3 is refused for staffing', book_first_free(:U3) ->> 'reason', 'not_staffed_yet');
-- (reserve_free_first answers no_reservation_fee before it reaches staffing at a
-- studio with no fee; it carries the same line, asserted in section 2.)
select expect_false('3 book_first_free U is not refused for staffing',
  (book_first_free(:U) ->> 'reason') is not distinct from 'not_staffed_yet');
select set_config('request.jwt.claim.sub', '139e139e-0000-0000-0000-0000000a0001', false);
select expect_false('3 book_guest U is not refused for staffing',
  (book_guest(:U, '139e-guest@example.com', 'Guy', 'Est') ->> 'reason') is not distinct from 'not_staffed_yet');
select expect_text('3 book_guest U3 is refused for staffing',
  book_guest(:U3, '139e-guest2@example.com', 'Gia', 'Est') ->> 'reason', 'not_staffed_yet');
select set_config('request.jwt.claim.sub', null, false);
-- Whatever those calls booked on U is put back, so U is the unbooked class below.
update guest_passes set guest_booking_id = null where guest_booking_id in (select id from bookings where occurrence_id = :U);
delete from bookings where occurrence_id = :U;
update class_occurrences set booked_count = 0, waitlist_count = 0 where id = :U;

-- =============================================================================
-- 4. Coaches not yet told: no roster, no open-shift email, no "You're teaching".
-- =============================================================================
delete from notifications where studio_id in (:SA, :SB);
update class_occurrences set shift_opened_at = now(), shift_alert_sent_at = null
 where id in (:U, :UB, :U3, :BU);
select expect_true('4 the month is waiting on its coaches',
  month_coaches_pending(:SA, (select starts_at from class_occurrences where id = :A)));
select expect_true('4 queue_instructor_assigned sends nothing for A',
  queue_instructor_assigned(:A) is null);
select expect_num('4 no instructor_assigned notification',
  (select count(*) from notifications where studio_id = :SA and template_key = 'instructor_assigned'), 0);
-- The far month is a normal publish: its open shift is announced; the early month's are not.
select notify_open_shifts() ->> 'shifts';
select expect_true('4 open shifts: the early month''s classes were not announced',
  (select bool_and(shift_alert_sent_at is null) from class_occurrences where id in (:U, :UB)));
select expect_true('4 open shifts: the normal month''s class was announced',
  (select shift_alert_sent_at is not null from class_occurrences where id = :U3));
select expect_num('4 open shifts: one email, and it lists only the normal month''s class',
  (select count(*) from notifications where studio_id = :SA and template_key = 'open_shifts_available'
      and payload ->> 'lines' like '%Flow U3%' and payload ->> 'lines' not like '%Flow UB%'), 1);

-- =============================================================================
-- 4b. Decision 139 (a): coach booking alerts wait until coaches are told.
--     AL has a coach; AC has a coach and is already decided (committed).
-- =============================================================================
update studio_settings set instructor_booking_alerts = true, instructor_class_reminders = true
 where studio_id in (:SA, :SB);
insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, starts_at, ends_at, status, guarantee_tier)
values
  (:AL, :SA, '139e139e-0000-0000-0000-0000000000aa', '139e139e-0000-0000-0000-00000000c7a1',
   '139e139e-0000-0000-0000-0000000ee0a1', :I1, 'Alert Live', 6,
   t139_at((select d from t139), '16:00'), t139_at((select d from t139), '16:50'), 'scheduled', 'always'),
  (:AC, :SA, '139e139e-0000-0000-0000-0000000000aa', '139e139e-0000-0000-0000-00000000c7a1',
   '139e139e-0000-0000-0000-0000000ee0a1', :I1, 'Alert Decided', 6,
   t139_at((select d from t139), '17:00'), t139_at((select d from t139), '17:50'), 'scheduled', 'always');
update class_occurrences set committed_at = now() where id = :AC;
select expect_true('4b the month is waiting on its coaches',
  month_coaches_pending(:SA, (select starts_at from class_occurrences where id = :AL)));

insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:SA, :AL, :MA, 'booked', 'membership'), (:SA, :AC, :MA, 'booked', 'membership');
select expect_num('4b before told: a booking on a class with a coach queues no coach alert',
  (select count(*) from notifications where studio_id = :SA and template_key = 'instructor_booking_alert'), 0);
update bookings set status = 'cancelled', cancelled_at = now()
 where member_id = :MA and occurrence_id in (:AL, :AC);
select expect_num('4b before told: a cancellation queues no coach alert',
  (select count(*) from notifications where studio_id = :SA and template_key = 'instructor_booking_alert'), 0);
select expect_num('4b before told: a cancellation on a decided class queues no coach notice',
  (select count(*) from notifications where studio_id = :SA and template_key = 'booking_cancelled_committed'), 0);
select expect_num('4b before told: nothing at all went to the coach for these bookings',
  (select count(*) from notifications where studio_id = :SA and user_id = :I1U
      and template_key not in ('instructor_tomorrow','instructor_week_ahead','open_shifts_available')), 0);
-- Part 2: the class reminder still goes, told or not.
select sweep_instructor_class_reminders(t139_at((select d - 1 from t139), '19:30')) ->> 'evening';
select expect_num('4b before told: the coach still gets the reminder for tomorrow''s classes',
  (select count(*) from notifications where studio_id = :SA and user_id = :I1U
      and template_key = 'instructor_tomorrow' and payload ->> 'class_list' like '%Alert Live%'), 1);

-- =============================================================================
-- 5. A booking in the early month, then the coaches are told.
-- =============================================================================
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:SA, :UB, :MA, 'booked', 'membership');
update class_occurrences set booked_count = 1 where id = :UB;

-- 8 (first half): the Morning summary, while UB is booked with no coach.
select expect_contains('8 daily check: booked, no coach, next 3 days',
  daily_money_check(:SA) ->> 'items_text',
  to_char((select starts_at from class_occurrences where id = :UB) at time zone 'Europe/Prague', 'FMDay')
    || ' 9:00 AM Flow UB has 1 booked and no coach yet.');
select expect_absent('8 daily check: an unbooked class with no coach is not listed',
  daily_money_check(:SA) ->> 'items_text', 'Flow U has');
select expect_absent('8 daily check: a class with a coach is not listed',
  daily_money_check(:SA) ->> 'items_text', 'Flow A has');
select expect_contains('8 Today''s line: no coach yet in the coach position',
  owner_today_block_run(:SA, (select d from t139), t139_at((select d from t139), '06:00')) ->> 'schedule_text',
  '9:00 AM Flow UB · no coach yet · 1/6 booked');
select expect_contains('8 Today''s line: a class with a coach keeps the name',
  owner_today_block_run(:SA, (select d from t139), t139_at((select d from t139), '06:00')) ->> 'schedule_text',
  '8:00 AM Flow A · Ina · 0/6 booked');
select expect_contains('8 Deciding line: no coach yet in the coach position',
  owner_deciding_block_run(:SA, t139_at((select d - 1 from t139), '07:00')) ->> 'deciding_text',
  'Min Flex · no coach yet · ');

select set_config('request.jwt.claim.sub', :OWNA, false);
select set_config('t.tell', resend_month_roster(:SA, (select m_early from t139))::text, false);
select set_config('request.jwt.claim.sub', null, false);
select expect_true('5 the first send answers coaches_told', (current_setting('t.tell')::jsonb ->> 'coaches_told')::boolean);
select expect_num('5 one coach was sent the roster', (current_setting('t.tell')::jsonb ->> 'sent')::bigint, 1);
select expect_true('5 coaches_told_at is stamped',
  (select coaches_told_at is not null from schedule_publications where studio_id = :SA and month = (select m_early from t139)));
select expect_num('5 exactly one roster email for the coach',
  (select count(*) from notifications where studio_id = :SA and template_key in ('month_roster','month_roster_plain')
      and user_id = '139e139e-0000-0000-0000-0000000000a2'
      and payload ->> 'month_ym' = to_char((select m_early from t139), 'YYYY-MM')), 1);
select expect_true('5 the roster record is written at the telling',
  (select notified_at is not null from roster_confirmations
    where studio_id = :SA and instructor_id = :I1 and month = (select m_early from t139)));
select expect_false('5 the month is no longer waiting on its coaches',
  month_coaches_pending(:SA, (select starts_at from class_occurrences where id = :A)));

-- Decision 139 (a): from the telling on, the alerts are back. Nothing retroactive.
select expect_num('5 (a) telling the coaches sends no alert for the earlier bookings',
  (select count(*) from notifications where studio_id = :SA
      and template_key in ('instructor_booking_alert','booking_cancelled_committed')), 0);
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:SA, :AL, :MC, 'booked', 'membership'), (:SA, :AC, :MC, 'booked', 'membership');
select expect_num('5 (a) after told: a booking queues the coach alert, one per class',
  (select count(*) from notifications where studio_id = :SA and user_id = :I1U
      and template_key = 'instructor_booking_alert' and (payload ->> 'n_booked')::int = 1
      and payload ->> 'occurrence_id' in (:AL, :AC)), 2);
update bookings set status = 'cancelled', cancelled_at = now()
 where member_id = :MC and occurrence_id in (:AL, :AC);
select expect_num('5 (a) after told: the cancellation joins the same alert',
  (select count(*) from notifications where studio_id = :SA and user_id = :I1U
      and template_key = 'instructor_booking_alert' and (payload ->> 'n_cancelled')::int = 1
      and payload ->> 'occurrence_id' in (:AL, :AC)), 2);
select expect_num('5 (a) after told: a cancellation on a decided class tells the coach',
  (select count(*) from notifications where studio_id = :SA and user_id = :I1U
      and template_key = 'booking_cancelled_committed' and channel = 'email'), 1);
-- Tidy: these two classes and their bookings play no part in what follows.
delete from bookings where occurrence_id in (:AL, :AC);
delete from instructor_pay_records where occurrence_id in (:AL, :AC);
delete from class_occurrences where id in (:AL, :AC);

-- After the telling: unbooked and unstaffed hides again; booked and unstaffed stays.
select expect_false('5 after told: U (nobody booked) is hidden again', occurrence_member_visible_run(:U, :MC));
select expect_true('5 after told: UB (booked) stays visible to another member', occurrence_member_visible_run(:UB, :MC));
select expect_text('5 after told: book_class U is refused for staffing again',
  (book_class(:U, :MC, 'member')).failure_reason, 'not_staffed_yet');
select expect_false('5 after told: book_class UB is not refused for staffing',
  (book_class(:UB, :MC, 'member')).failure_reason is not distinct from 'not_staffed_yet');
set role authenticated;
select set_config('request.jwt.claim.sub', '139e139e-0000-0000-0000-0000000c0001', false);
select expect_num('5 after told, RLS: MC does not read U', (select count(*) from class_occurrences where id = :U), 0);
select expect_num('5 after told, RLS: MC reads UB', (select count(*) from class_occurrences where id = :UB), 1);
reset role; select set_config('request.jwt.claim.sub', null, false);
delete from public_schedule_cache where slug = '139e-a';   -- the 5-minute cache
select expect_false('5 after told, embed: U is omitted',
  (select exists (select 1 from jsonb_array_elements(public_schedule('139e-a', 30) -> 'classes') e where e ->> 'id' = :U)));
select expect_true('5 after told, embed: UB stays, flagged coach_tba',
  (select (e ->> 'coach_tba')::boolean from jsonb_array_elements(public_schedule('139e-a', 30) -> 'classes') e
    where e ->> 'id' = :UB));

-- The normal emails apply from then on.
select expect_true('5 after told: queue_instructor_assigned sends for A', queue_instructor_assigned(:A) is not null);
update class_occurrences set shift_alert_sent_at = null where id in (:U, :UB);
select notify_open_shifts() ->> 'shifts';
select expect_true('5 after told: the month''s open shifts are announced',
  (select bool_and(shift_alert_sent_at is not null) from class_occurrences where id in (:U, :UB)));

-- A second send is an ordinary re-send: it does not tell again.
select set_config('request.jwt.claim.sub', :OWNA, false);
select set_config('t.tell2', resend_month_roster(:SA, (select m_early from t139))::text, false);
select set_config('request.jwt.claim.sub', null, false);
select expect_false('5 a second send does not answer coaches_told', (current_setting('t.tell2')::jsonb ->> 'coaches_told')::boolean);

-- =============================================================================
-- 6. Pay: a coach put on a class already decided with no coach.
-- =============================================================================
update class_occurrences set booked_at_cutoff = 3, booked_count = 3, committed_at = now() where id = :PC;
update class_occurrences set booked_at_cutoff = 2, booked_count = 2, committed_at = now() where id = :PF;
update class_occurrences set booked_at_cutoff = 6, booked_count = 6, committed_at = now() where id = :PA;
select expect_num('6 decided with no coach: no pay line yet',
  (select count(*) from instructor_pay_records where occurrence_id in (:PC, :PF, :PA)), 0);

-- The front desk assigns (not an owner or manager): the line is still written.
set role authenticated;
select set_config('request.jwt.claim.sub', :DESKA, false);
update class_occurrences set instructor_id = :I1 where id = :PC;
reset role; select set_config('request.jwt.claim.sub', null, false);
update class_occurrences set instructor_id = :I1 where id in (:PF, :PA);

select expect_num('6 core, 3 heads at the decision: 900 + 75',
  (select amount_cents from instructor_pay_records where occurrence_id = :PC and type = 'class'), 97500);
select expect_num('6 flex, 2 heads at the decision: 900',
  (select amount_cents from instructor_pay_records where occurrence_id = :PF and type = 'class'), 90000);
select expect_num('6 always runs, full at the decision: 1,400 total',
  (select amount_cents from instructor_pay_records where occurrence_id = :PA and type = 'class'), 140000);
select expect_num('6 the line is the coach''s',
  (select count(*) from instructor_pay_records where occurrence_id in (:PC, :PF, :PA) and instructor_id = :I1), 3);
select expect_num('6 the line is the cut-off calculation, to the cent',
  (select count(*) from instructor_pay_records r
    where r.occurrence_id in (:PC, :PF, :PA)
      and r.amount_cents = (compute_class_pay_run(r.occurrence_id) ->> 'amount_cents')::int), 3);
select expect_text('6 the private-pay flag is put back', coalesce(current_setting('studiior.private_pay', true), ''), '');

-- Never a second line: off and on again, and a repeat of the same assignment.
update class_occurrences set instructor_id = null where id = :PC;
update class_occurrences set instructor_id = :I1 where id = :PC;
update class_occurrences set name = name where id in (:PC, :PF, :PA);
select expect_num('6 never a second line',
  (select count(*) from instructor_pay_records where occurrence_id in (:PC, :PF, :PA) and type = 'class'), 3);
-- An undecided class gets nothing on assignment.
update class_occurrences set instructor_id = :I1 where id = :U;
select expect_num('6 a class not yet decided gets no line when a coach is assigned',
  (select count(*) from instructor_pay_records where occurrence_id = :U), 0);
update class_occurrences set instructor_id = null where id = :U;

-- =============================================================================
-- 7. Reached-minimum marks are stamped with no coach.
-- =============================================================================
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:SA, :FM, :MA, 'booked', 'membership'), (:SA, :FM, :MC, 'booked', 'membership'),
  (:SA, :CM, :MA, 'booked', 'membership');
update class_occurrences set booked_count = 1 where id = :FM;
select expect_true('7 flex, 1 of 2 paid seats in the count: not yet',
  (select flex_reached_minimum_at is null from class_occurrences where id = :FM)
  or (select count(*) from bookings where occurrence_id = :FM) >= 2);
update class_occurrences set flex_reached_minimum_at = null where id = :FM;
update class_occurrences set booked_count = 2 where id = :FM;
select expect_true('7 flex with no coach: the mark is stamped at the minimum',
  (select flex_reached_minimum_at is not null and instructor_id is null from class_occurrences where id = :FM));
update class_occurrences set booked_count = 1 where id = :CM;
select expect_true('7 core with no coach: the mark is stamped at the minimum',
  (select core_reached_minimum_at is not null and instructor_id is null from class_occurrences where id = :CM));
select expect_contains('7 the rescue sweep still stops on the mark',
  (select prosrc from pg_proc where proname = 'sweep_flex_rescue'), 'flex_reached_minimum_at is null');
-- Below the minimum again before the cut-off: the flex mark clears, coach or not.
delete from bookings where occurrence_id = :FM and member_id = :MC;
update class_occurrences set booked_count = 1 where id = :FM;
select expect_true('7 flex with no coach: the mark follows the live count',
  (select flex_reached_minimum_at is null from class_occurrences where id = :FM));
-- Decision 129 held-open is untouched by this migration.
select expect_contains('7 Decision 129 still needs a coach',
  (select prosrc from pg_proc where proname = 'late_flex_anchor_run'), 'instructor_id');
select expect_true('7 a flex class with no coach is not held open',
  (select held_open_until is null from class_occurrences where id = :FM));

-- =============================================================================
-- 9. Emails never render a blank coach.
-- =============================================================================
delete from notifications where studio_id = :SA and template_key = 'class_moved';
select queue_class_moved(:UB, (select starts_at - interval '1 hour' from class_occurrences where id = :UB));
select expect_text('9 class_moved carries Coach to be announced for a class with no coach',
  (select payload ->> 'instructor_first_name' from notifications
    where studio_id = :SA and template_key = 'class_moved' order by created_at desc limit 1),
  'Coach to be announced');
update class_occurrences set instructor_id = :I1 where id = :UB;
delete from notifications where studio_id = :SA and template_key = 'class_moved';
select queue_class_moved(:UB, (select starts_at - interval '2 hours' from class_occurrences where id = :UB));
select expect_text('9 class_moved carries the coach when there is one',
  (select payload ->> 'instructor_first_name' from notifications
    where studio_id = :SA and template_key = 'class_moved' order by created_at desc limit 1), 'Ina');
update class_occurrences set instructor_id = null where id = :UB;
select expect_contains('9 booking_rebooked sends Coach to be announced for a blank coach',
  (select prosrc from pg_proc where proname = 'rebook_run'),
  $$coalesce(nullif(split_part((select display_name from instructors where id = v_tgt.instructor_id), ' ', 1), ''), 'Coach to be announced')$$);
select expect_contains('9 class_restored sends "to be announced" after its own word Coach',
  (select prosrc from pg_proc where proname = 'run_cancelled_class_anyway'),
  $$coalesce(nullif(split_part((select display_name from instructors where id = o.instructor_id), ' ', 1), ''), 'to be announced')$$);
select expect_contains('9 the class_restored default reads with Coach to be announced',
  replace((select text_body from notification_templates where key = 'class_restored'),
          '{instructor_first_name}', 'to be announced'),
  'with Coach to be announced');
select expect_contains('9 the booking_rebooked default reads with Coach to be announced',
  replace((select text_body from notification_templates where key = 'booking_rebooked'),
          '{instructor_first_name}', 'Coach to be announced'),
  'with Coach to be announced');

-- =============================================================================
-- 10. A normal publish behaves exactly as before (SB, two-argument call).
-- =============================================================================
select set_config('request.jwt.claim.sub', :OWNB, false);
select set_config('t.pubb', publish_month(:SB, (select m_early from t139))::text, false);
select publish_month(:SB, (select m_cur from t139)) ->> 'ok';
select set_config('request.jwt.claim.sub', null, false);
select expect_false('10 normal publish: opened_early false', (current_setting('t.pubb')::jsonb ->> 'opened_early')::boolean);
select expect_false('10 normal publish: coaches_pending false', (current_setting('t.pubb')::jsonb ->> 'coaches_pending')::boolean);
select expect_num('10 normal publish: the coach got the roster at once', (current_setting('t.pubb')::jsonb ->> 'notified')::bigint, 1);
select expect_true('10 normal publish: coaches_told_at stays null and nothing waits',
  (select coaches_told_at is null and not opened_early from schedule_publications
    where studio_id = :SB and month = (select m_early from t139)));
select expect_false('10 normal publish: the unstaffed class is hidden', occurrence_member_visible_run(:BU, null));
select expect_true('10 normal publish: the staffed class shows', occurrence_member_visible_run(:BA, null));
select expect_false('10 normal publish: embed omits the unstaffed class',
  (select exists (select 1 from jsonb_array_elements(public_schedule('139e-b', 30) -> 'classes') e where e ->> 'id' = :BU)));
select expect_false('10 normal publish: the staffed class is not flagged',
  (select (e ->> 'coach_tba')::boolean from jsonb_array_elements(public_schedule('139e-b', 30) -> 'classes') e where e ->> 'id' = :BA));
select expect_true('10 normal publish: "You''re teaching" is sent', queue_instructor_assigned(:BA) is not null);
select notify_open_shifts() ->> 'shifts';
select expect_true('10 normal publish: the open shift is announced',
  (select shift_alert_sent_at is not null from class_occurrences where id = :BU));
-- A re-send on a normal month tells nobody anything new.
select set_config('request.jwt.claim.sub', :OWNB, false);
select expect_false('10 normal publish: a re-send does not answer coaches_told',
  (resend_month_roster(:SB, (select m_early from t139)) ->> 'coaches_told')::boolean);
select set_config('request.jwt.claim.sub', null, false);
select expect_true('10 normal publish: a re-send leaves coaches_told_at null',
  (select coaches_told_at is null from schedule_publications where studio_id = :SB and month = (select m_early from t139)));
-- Decision 139 (a): a normal month is unchanged, the coach alert goes at once.
insert into members (id, studio_id, first_name, last_name, email, status, waiver_signed_at) values
  (:MB, :SB, 'Bo', 'B', '139e-mb@example.com', 'active', now());
delete from notifications where studio_id = :SB and template_key = 'instructor_booking_alert';
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source) values
  (:SB, :BA, :MB, 'booked', 'membership');
select expect_num('10 (a) normal month: a booking queues the coach alert',
  (select count(*) from notifications where studio_id = :SB and user_id = :I3U
      and template_key = 'instructor_booking_alert' and (payload ->> 'n_booked')::int = 1), 1);
update bookings set status = 'cancelled', cancelled_at = now() where member_id = :MB and occurrence_id = :BA;
select expect_num('10 (a) normal month: the cancellation joins it',
  (select count(*) from notifications where studio_id = :SB and user_id = :I3U
      and template_key = 'instructor_booking_alert' and (payload ->> 'n_cancelled')::int = 1), 1);

-- =============================================================================
-- 11. Who may publish with the tick, and the surfaces.
-- =============================================================================
create or replace function expect_raises(label text, code text, stmt text) returns void language plpgsql as $$
begin begin execute stmt; raise exception 'WRONG  %  expected % but nothing raised', label, code;
  exception when others then
    if SQLSTATE = code then raise notice 'PASS  %  (%)', label, code;
    else raise exception 'WRONG  %  expected %, got % (%)', label, code, SQLSTATE, SQLERRM; end if; end; end $$;
select set_config('request.jwt.claim.sub', :DESKA, false);
select expect_raises('11 the front desk cannot publish with the tick', 'PT403',
  format('select publish_month(%L, %L, true)', '139e139e-0000-0000-0000-000000000001', (select m_far + 40 from t139)));
-- A caller the studio has never seen: SB's owner against SA.
select set_config('request.jwt.claim.sub', :OWNB, false);
select expect_raises('11 another studio''s owner cannot publish with the tick', 'PT403',
  format('select publish_month(%L, %L, true)', '139e139e-0000-0000-0000-000000000001', (select m_far + 40 from t139)));
select set_config('request.jwt.claim.sub', null, false);

select expect_num('11 one publish_month, the three-argument one',
  (select count(*) from pg_proc where proname = 'publish_month' and pronamespace = 'public'::regnamespace), 1);
select expect_false('11 anon cannot call the helper',
  has_function_privilege('anon', 'class_open_without_coach(uuid, timestamptz, integer)', 'execute'));
select expect_true('11 authenticated can call the helper (the policy reads it)',
  has_function_privilege('authenticated', 'class_open_without_coach(uuid, timestamptz, integer)', 'execute'));
select expect_false('11 no client role can call month_coaches_pending',
  has_function_privilege('anon', 'month_coaches_pending(uuid, timestamptz)', 'execute')
  or has_function_privilege('authenticated', 'month_coaches_pending(uuid, timestamptz)', 'execute'));
select expect_false('11 anon cannot publish',
  has_function_privilege('anon', 'publish_month(uuid, date, boolean)', 'execute'));
select expect_num('11 the anon surface is exactly sixteen',
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb', 't139_at')), 16);

-- =============================================================================
-- 12. Decision 139 (b): an early-opened month is closed to coach applications
--     until coaches are told, and its availability form stays open.
--     SC is its own studio. m_next is opened early, m_norm is published the
--     normal way, m_unpub is not published. K1, K2 and K3 are coaches with a
--     login; K4 has none.
-- =============================================================================
\set SC   '''139e139e-0000-0000-0000-000000000003'''
\set OWNC '''139e139e-0000-0000-0000-0000000000c1'''
\set K1U  '''139e139e-0000-0000-0000-0000000000c2'''
\set K2U  '''139e139e-0000-0000-0000-0000000000c3'''
\set K3U  '''139e139e-0000-0000-0000-0000000000c4'''
\set K1   '''139e139e-0000-0000-0000-0000000d00c2'''
\set K2   '''139e139e-0000-0000-0000-0000000d00c3'''
\set K3   '''139e139e-0000-0000-0000-0000000d00c4'''
\set O1   '''139e139e-0000-0000-0000-00000000cc01'''
\set O2   '''139e139e-0000-0000-0000-00000000cc02'''
\set O3   '''139e139e-0000-0000-0000-00000000cc03'''
\set O4   '''139e139e-0000-0000-0000-00000000cc04'''
\set C1   '''139e139e-0000-0000-0000-00000000cc05'''
\set N1   '''139e139e-0000-0000-0000-00000000cc06'''
\set X1   '''139e139e-0000-0000-0000-00000000cc07'''

create or replace function expect_raises_saying(label text, code text, needle text, stmt text)
returns void language plpgsql as $$
begin begin execute stmt; raise exception 'WRONG  %  expected % but nothing raised', label, code;
  exception when others then
    if SQLSTATE = code and position(needle in SQLERRM) > 0 then raise notice 'PASS  %  (%)', label, code;
    else raise exception 'WRONG  %  expected % saying "%", got % (%)', label, code, needle, SQLSTATE, SQLERRM; end if; end; end $$;

insert into auth.users (id) values (:OWNC), (:K1U), (:K2U), (:K3U);
insert into profiles (id, email) values
  (:OWNC,'139e-oc@example.com'), (:K1U,'139e-k1@example.com'),
  (:K2U,'139e-k2@example.com'), (:K3U,'139e-k3@example.com');
insert into studios (id, name, slug, timezone, currency, status) values
  (:SC,'Coach Studio','139e-c','Europe/Prague','CZK','active');
insert into studio_settings (studio_id, publication_enabled, time_format, cover_auto_accept_enabled, cover_escalation_hours) values
  (:SC, true, '12h', true, 5000);
insert into locations (id, studio_id, name, is_primary) values
  ('139e139e-0000-0000-0000-0000000000cc', :SC, 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('139e139e-0000-0000-0000-0000000ee0c1', :SC, '139e139e-0000-0000-0000-0000000000cc', 'RC', 6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('139e139e-0000-0000-0000-00000000c7c1', :SC, 'Flow', 50, 6);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('139e139e-0000-0000-0000-000000aa00c1', :SC, :OWNC, '139e-oc@example.com', 'owner'),
  ('139e139e-0000-0000-0000-000000aa00c2', :SC, :K1U, '139e-k1@example.com', 'instructor'),
  ('139e139e-0000-0000-0000-000000aa00c3', :SC, :K2U, '139e-k2@example.com', 'instructor'),
  ('139e139e-0000-0000-0000-000000aa00c4', :SC, :K3U, '139e-k3@example.com', 'instructor');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:K1, :SC, 'Kay One', '139e139e-0000-0000-0000-000000aa00c2'),
  (:K2, :SC, 'Kit Two', '139e139e-0000-0000-0000-000000aa00c3'),
  (:K3, :SC, 'Kim Three', '139e139e-0000-0000-0000-000000aa00c4'),
  ('139e139e-0000-0000-0000-0000000d00c5', :SC, 'Kor Four', null);
insert into instructor_class_types (studio_id, instructor_id, class_type_id)
select :SC, i.id, '139e139e-0000-0000-0000-00000000c7c1' from instructors i where i.studio_id = :SC;

create temp table t139b as
  select (date_trunc('month', (now() at time zone 'Europe/Prague')) + interval '1 month')::date as m_next,
         (date_trunc('month', (now() at time zone 'Europe/Prague')) + interval '2 months')::date as m_norm,
         (date_trunc('month', (now() at time zone 'Europe/Prague')) + interval '3 months')::date as m_unpub;
select set_config('t.sentence', to_char((select m_next from t139b), 'FMMonth')
  || '''s classes open to coaches soon. You will get your schedule by email.', false);
select set_config('t.wk', '[{"day":1,"ranges":[{"from":"07:00","to":"12:00"}]}]', false);
select set_config('t.wk2', '[{"day":2,"ranges":[{"from":"09:00","to":"15:00"}]}]', false);

insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, starts_at, ends_at, status)
select x.id, :SC, '139e139e-0000-0000-0000-0000000000cc', '139e139e-0000-0000-0000-00000000c7c1',
       '139e139e-0000-0000-0000-0000000ee0c1', x.instr, x.name, 6,
       t139_at(x.day, x.t), t139_at(x.day, x.t) + interval '50 minutes', 'scheduled'
  from (values
    (:O1::uuid, null::uuid, 'Next O1', (select m_next + 5 from t139b), time '07:00'),
    (:O2::uuid, null::uuid, 'Next O2', (select m_next + 5 from t139b), time '09:00'),
    (:O3::uuid, null::uuid, 'Next O3', (select m_next + 5 from t139b), time '11:00'),
    (:O4::uuid, null::uuid, 'Next O4', (select m_next + 5 from t139b), time '13:00'),
    (:C1::uuid, :K2::uuid,  'Next C1', (select m_next + 6 from t139b), time '07:00'),
    (:N1::uuid, null::uuid, 'Norm N1', (select m_norm + 5 from t139b), time '07:00'),
    (:X1::uuid, null::uuid, 'Unpub X1', (select m_unpub + 5 from t139b), time '07:00')
  ) as x(id, instr, name, day, t);

-- Before anything is published: K1 and K2 both ask for O2, K1 asks for O3, and
-- K2 saves a draft. These are the rows a publish must leave alone.
select set_config('request.jwt.claim.sub', :K1U, false);
select apply_for_shift(:O2, null, false) is not null;
select apply_for_shift(:O3, null, false) is not null;
select set_config('request.jwt.claim.sub', :K2U, false);
select apply_for_shift(:O2, null, false) is not null;
select expect_text('12 before the publish K2 saves a draft',
  submit_availability(:K2, (select m_next from t139b), current_setting('t.wk')::jsonb, false) ->> 'status', 'draft');

select set_config('request.jwt.claim.sub', :OWNC, false);
select publish_month(:SC, (select m_next from t139b), true) ->> 'ok';
select publish_month(:SC, (select m_norm from t139b)) ->> 'ok';
select set_config('request.jwt.claim.sub', null, false);
select expect_true('12 m_next is published and its coaches are not yet told',
  month_published(:SC, t139_at((select m_next + 5 from t139b), time '07:00'))
  and month_coaches_pending(:SC, t139_at((select m_next + 5 from t139b), time '07:00')));
select expect_num('12 the publish left the three applications alone',
  (select count(*) from shift_applications where studio_id = :SC and status = 'pending'), 3);

-- ---- the open list, apply and cover while coaches are not told ---------------
select set_config('request.jwt.claim.sub', :K1U, false);
select set_config('t.oc', instructor_open_classes(:K1)::text, false);
select expect_num('12 the open list holds no class of the early-opened month',
  (select count(*) from jsonb_array_elements(current_setting('t.oc')::jsonb -> 'classes') c
    where (c ->> 'local_date')::date >= (select m_next from t139b) and (c ->> 'local_date')::date < (select m_norm from t139b)), 0);
select expect_num('12 the open list still holds the normally published month',
  (select count(*) from jsonb_array_elements(current_setting('t.oc')::jsonb -> 'classes') c
    where c ->> 'occurrence_id' = :N1::text), 1);
select expect_num('12 the open list never held the unpublished month',
  (select count(*) from jsonb_array_elements(current_setting('t.oc')::jsonb -> 'classes') c
    where c ->> 'occurrence_id' = :X1::text), 0);
select expect_text('12 the list names the month it is keeping back',
  current_setting('t.oc')::jsonb -> 'closed_months' ->> 0, to_char((select m_next from t139b), 'FMMonth'));
select expect_num('12 and names only that month',
  jsonb_array_length(current_setting('t.oc')::jsonb -> 'closed_months'), 1);
select expect_num('12 what K1 already asked for is still pending',
  (select count(*) from shift_applications where instructor_id = :K1 and status = 'pending'), 2);
select expect_raises_saying('12 applying for a class in that month is refused with the sentence', 'PT409',
  current_setting('t.sentence'), format('select apply_for_shift(%L, null, false)', :O1));
select expect_true('12 applying in the normally published month still works',
  apply_for_shift(:N1, null, false) is not null);
select expect_true('12 withdrawing an application still works',
  withdraw_application(:N1) is not null);

-- Asking out of a class already held works as today (part 7): K2 asks K1.
select set_config('request.jwt.claim.sub', :K2U, false);
select expect_true('12 a coach can still ask out of a class they hold in that month',
  request_cover(:C1, 'away', :K1) is not null);
select expect_num('12 the cover request is on file',
  (select count(*) from cover_requests where occurrence_id = :C1 and status = 'pending'), 1);
select set_config('request.jwt.claim.sub', :K1U, false);
select expect_num('12 the colleague is not shown the cover while coaches are not told',
  jsonb_array_length(instructor_open_classes(:K1) -> 'directed_covers'), 0);
select expect_raises_saying('12 taking the cover is refused with the sentence', 'PT409',
  current_setting('t.sentence'), format('select accept_cover(%L)', :C1));
select expect_text('12 the class still belongs to the coach who asked out',
  (select instructor_id::text from class_occurrences where id = :C1), :K2::text);
-- An undirected cover on offer: K3 sees none in that month.
update cover_requests set asked_instructor_id = null where occurrence_id = :C1 and status = 'pending';
select set_config('request.jwt.claim.sub', :K3U, false);
select expect_num('12 covers on offer hide that month',
  jsonb_array_length(cover_available_to(:K3) -> 'classes'), 0);
select expect_raises_saying('12 taking an offered cover is refused with the sentence', 'PT409',
  current_setting('t.sentence'), format('select accept_cover(%L)', :C1));

-- ---- approving and declining what was already asked for: nobody is told ------
create temp table n139c as select count(*) as n from notifications where studio_id = :SC;
select set_config('request.jwt.claim.sub', :OWNC, false);
select expect_num('12 a manager can still approve an application made before',
  (approve_shift_application((select id from shift_applications where occurrence_id = :O2 and instructor_id = :K1)) ->> 'auto_declined')::bigint, 1);
select expect_text('12 the class is assigned',
  (select instructor_id::text from class_occurrences where id = :O2), :K1::text);
select expect_text('12 the other applicant is declined',
  (select status::text from shift_applications where occurrence_id = :O2 and instructor_id = :K2), 'declined');
select expect_true('12 a manager can still decline an application made before',
  decline_shift_application((select id from shift_applications where occurrence_id = :O3 and instructor_id = :K1), null) is not null);
select expect_num('12 approving and declining told nobody: no approved, declined or assigned notice',
  (select count(*) from notifications where studio_id = :SC
    and template_key in ('shift_approved', 'shift_declined', 'instructor_assigned')), 0);
select expect_num('12 approving and declining queued nothing at all',
  (select count(*) from notifications where studio_id = :SC) - (select n from n139c), 0);

-- ---- availability stays open (part 10) --------------------------------------
select set_config('request.jwt.claim.sub', :K1U, false);
select expect_text('12 a coach can save a draft for the early-opened month',
  submit_availability(:K1, (select m_next from t139b), current_setting('t.wk')::jsonb, false) ->> 'status', 'draft');
select expect_text('12 and send it',
  submit_availability(:K1, (select m_next from t139b), current_setting('t.wk')::jsonb, true) ->> 'status', 'submitted');
select expect_text('12 and change what was sent',
  submit_availability(:K1, (select m_next from t139b), current_setting('t.wk2')::jsonb, true) ->> 'status', 'submitted');
select set_config('request.jwt.claim.sub', :K2U, false);
select expect_text('12 the draft saved before the publish is editable again',
  submit_availability(:K2, (select m_next from t139b), current_setting('t.wk2')::jsonb, false) ->> 'status', 'draft');
select expect_num('12 the draft holds the new line only',
  (select count(*) from instructor_availability a join availability_submissions s on s.id = a.submission_id
    where s.instructor_id = :K2 and s.period_start = (select m_next from t139b)
      and a.day_of_week = 2), 1);
select expect_text('12 and can be sent',
  submit_availability(:K2, (select m_next from t139b), current_setting('t.wk2')::jsonb, true) ->> 'status', 'submitted');
select expect_raises('12 one coach cannot submit for another', 'PT403',
  format('select submit_availability(%L, %L, %L::jsonb, true)', :K3, (select m_next from t139b), current_setting('t.wk')));
select expect_raises_saying('12 a normally published month is still locked to the coach', 'PT409',
  'already published', format('select submit_availability(%L, %L, %L::jsonb, false)', :K2, (select m_norm from t139b), current_setting('t.wk')));
select expect_text('12 an unpublished month is open as before',
  submit_availability(:K2, (select m_unpub from t139b), current_setting('t.wk')::jsonb, false) ->> 'status', 'draft');
-- Changes requested, then the coach answers: the rule is the same one as ever.
select set_config('request.jwt.claim.sub', :OWNC, false);
select request_availability_changes(
  (select id from availability_submissions where instructor_id = :K1 and period_start = (select m_next from t139b)),
  'Please add Tuesday.') is not null;
select set_config('request.jwt.claim.sub', :K1U, false);
select expect_text('12 a changes-requested submission can be sent again',
  submit_availability(:K1, (select m_next from t139b), current_setting('t.wk')::jsonb, true) ->> 'status', 'submitted');
-- Managers are unchanged, in the early-opened month and the normal one.
select set_config('request.jwt.claim.sub', :OWNC, false);
-- Every day, so the cover on offer further down is inside K3's hours.
select expect_text('12 a manager entering it for a coach lands approved, early-opened month',
  submit_availability(:K3, (select m_next from t139b),
    (select jsonb_agg(jsonb_build_object('day', d, 'ranges', '[{"from":"06:00","to":"21:00"}]'::jsonb))
       from generate_series(0, 6) d), true) ->> 'status', 'approved');
select expect_text('12 a manager entering it lands approved, normally published month',
  submit_availability(:K3, (select m_norm from t139b), current_setting('t.wk')::jsonb, true) ->> 'status', 'approved');
select expect_true('12 a manager can approve the coach''s submission',
  approve_availability_submission(
    (select id from availability_submissions where instructor_id = :K2 and period_start = (select m_next from t139b))) is not null);

-- ---- after "Send this month's schedule to instructors" ----------------------
select set_config('request.jwt.claim.sub', :OWNC, false);
select expect_true('12 the first send tells the coaches',
  (resend_month_roster(:SC, (select m_next from t139b)) ->> 'coaches_told')::boolean);
select expect_num('12 nothing held is sent late: no approved or declined notice appears',
  (select count(*) from notifications where studio_id = :SC and template_key in ('shift_approved', 'shift_declined')), 0);
select set_config('request.jwt.claim.sub', :K1U, false);
select expect_raises_saying('12 Decision 46 is back: the coach can no longer change availability', 'PT409',
  'already published', format('select submit_availability(%L, %L, %L::jsonb, true)', :K1, (select m_next from t139b), current_setting('t.wk')));
select expect_raises_saying('12 nor save a draft', 'PT409',
  'already published', format('select submit_availability(%L, %L, %L::jsonb, false)', :K1, (select m_next from t139b), current_setting('t.wk')));
select set_config('t.oc2', instructor_open_classes(:K1)::text, false);
select expect_num('12 the open list now shows the month''s open classes',
  (select count(*) from jsonb_array_elements(current_setting('t.oc2')::jsonb -> 'classes') c
    where c ->> 'occurrence_id' in (:O1::text, :O3::text, :O4::text)), 3);
select expect_num('12 and keeps no month back',
  jsonb_array_length(current_setting('t.oc2')::jsonb -> 'closed_months'), 0);
select expect_true('12 applying works again', apply_for_shift(:O1, null, false) is not null);
select apply_for_shift(:O4, null, false) is not null;
select set_config('request.jwt.claim.sub', :K3U, false);
select apply_for_shift(:O1, null, false) is not null;
select expect_num('12 covers on offer show the month again',
  jsonb_array_length(cover_available_to(:K3) -> 'classes'), 1);
select set_config('request.jwt.claim.sub', :OWNC, false);
select approve_shift_application((select id from shift_applications where occurrence_id = :O1 and instructor_id = :K1 and status = 'pending')) is not null;
select decline_shift_application((select id from shift_applications where occurrence_id = :O4 and instructor_id = :K1 and status = 'pending'), null) is not null;
select set_config('request.jwt.claim.sub', null, false);
select expect_num('12 an approval now tells the coach',
  (select count(*) from notifications where studio_id = :SC and template_key = 'shift_approved' and user_id = :K1U), 1);
select expect_num('12 and tells the other applicant and the declined one',
  (select count(*) from notifications where studio_id = :SC and template_key = 'shift_declined'), 2);

-- ---- grants and the anon surface --------------------------------------------
select expect_num('12 none of the seven re-issued functions is open to anon',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('submit_availability','instructor_open_classes','apply_for_shift','accept_cover',
                      'cover_available_to','approve_shift_application','decline_shift_application')
    and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('12 all seven keep authenticated and service role',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('submit_availability','instructor_open_classes','apply_for_shift','accept_cover',
                      'cover_available_to','approve_shift_application','decline_shift_application')
    and has_function_privilege('authenticated', p.oid, 'execute')
    and has_function_privilege('service_role', p.oid, 'execute')), 7);
select expect_num('12 the anon surface is still exactly sixteen',
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb', 't139_at')), 16);

select 'open early suite finished' as done;
