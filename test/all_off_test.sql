-- =============================================================================
-- The CANARY: a studio that has turned NOTHING on. Migration-independent.
-- UUID space 0ff0. Run after `supabase db reset`.
-- =============================================================================
-- Two defaults have already leaked — core_unmet_pay_pct at 50 for every studio,
-- and record_class_pay writing records for studios that never configured
-- payroll. Both were defaults that DID something rather than sat there. This
-- studio is the standing proof against the next one: it inserts studio_settings
-- with ONLY its studio_id, so every opt-in flag takes its default, and it
-- carries a real substrate — instructors, a timetable with a cancelled and a
-- past class, members with bookings, a silent roster past its deadline. Then
-- every feature sweep is run against it, and the assertion is that the whole
-- opt-in surface is inert: no pay, no periods, no roster written, no infraction,
-- no peak, nothing in reporting about instructor cost, and the Pay surfaces off.
--
-- If a future default starts DOING something to a studio that opted into
-- nothing, one of these assertions breaks. That is the point of it.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin if actual then raise notice 'PASS  %', label; else raise exception 'FAIL  %  expected true', label; end if; end $$;
-- Runs a sweep and fails the suite loudly if it raises — a cron that errors on an
-- untouched studio is exactly the kind of thing this canary is here to catch.
create or replace function run_sweep(label text, sql text) returns void language plpgsql as $$
begin execute sql; raise notice 'RAN   %', label;
exception when others then raise exception 'SWEEP FAILED %: %', label, sqlerrm; end $$;

-- --- The untouched studio -----------------------------------------------------
insert into studios (id,name,slug,timezone,currency,status) values
  ('0ff00ff0-0000-0000-0000-000000000001','All Off','0ff0-a','UTC','USD','active');
-- ONLY the studio_id: every opt-in flag defaults, nothing is turned on.
insert into studio_settings (studio_id) values ('0ff00ff0-0000-0000-0000-000000000001');
insert into locations (id,studio_id,name,is_primary) values
  ('0ff00ff0-0000-0000-0000-00000000000a','0ff00ff0-0000-0000-0000-000000000001','Main',true);
-- Instructors with NO logins (the ordinary case) — so staffing sweeps have
-- somebody to consider but nobody to email.
insert into instructors (id,studio_id,display_name,status) values
  ('0ff00ff0-0000-0000-0000-0000000d0001','0ff00ff0-0000-0000-0000-000000000001','Ada','active'),
  ('0ff00ff0-0000-0000-0000-0000000d0002','0ff00ff0-0000-0000-0000-000000000001','Bea','active');
insert into class_types (id,studio_id,name,duration_minutes,default_capacity) values
  ('0ff00ff0-0000-0000-0000-0000000cc001','0ff00ff0-0000-0000-0000-000000000001','Reformer',50,8);
insert into rooms (id,studio_id,location_id,name,capacity) values
  ('0ff00ff0-0000-0000-0000-0000000ee001','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-00000000000a','R1',8);
-- A timetable: a class that already ran, one cancelled by the studio, one ahead.
insert into class_occurrences (id,studio_id,location_id,class_type_id,room_id,instructor_id,name,starts_at,ends_at,capacity,booked_count,status) values
  ('0ff00ff0-0000-0000-0000-00000000c001','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-00000000000a','0ff00ff0-0000-0000-0000-0000000cc001','0ff00ff0-0000-0000-0000-0000000ee001','0ff00ff0-0000-0000-0000-0000000d0001','Ran', now()-interval '2 days', now()-interval '2 days'+interval '50 min',8,1,'scheduled'),
  ('0ff00ff0-0000-0000-0000-00000000c002','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-00000000000a','0ff00ff0-0000-0000-0000-0000000cc001','0ff00ff0-0000-0000-0000-0000000ee001','0ff00ff0-0000-0000-0000-0000000d0001','Ahead', now()+interval '2 days', now()+interval '2 days'+interval '50 min',8,1,'scheduled');
-- One cancelled by the studio: the shape that leaked in 139 (a cancel writing a
-- pay record). With no payroll AND no rate on file it must write nothing.
insert into class_occurrences (id,studio_id,location_id,class_type_id,room_id,instructor_id,name,starts_at,ends_at,capacity,booked_count,status,cancellation_cause,cancelled_at) values
  ('0ff00ff0-0000-0000-0000-00000000c003','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-00000000000a','0ff00ff0-0000-0000-0000-0000000cc001','0ff00ff0-0000-0000-0000-0000000ee001','0ff00ff0-0000-0000-0000-0000000d0001','Off', now()-interval '1 day', now()-interval '1 day'+interval '50 min',8,0,'cancelled','studio_fault', now());
insert into members (id,studio_id,first_name,last_name,email) values
  ('0ff00ff0-0000-0000-0000-0000000ba001','0ff00ff0-0000-0000-0000-000000000001','Mel',' Off','0ff0-m1@example.com'),
  ('0ff00ff0-0000-0000-0000-0000000ba002','0ff00ff0-0000-0000-0000-000000000001','Nia','Off','0ff0-m2@example.com');
-- A booking on the class that ran, left 'booked' and never checked in — the
-- absence a no-show sweep would mark IF suspension were on.
insert into bookings (id,studio_id,occurrence_id,member_id,status) values
  ('0ff00ff0-0000-0000-0000-0000000b0001','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-00000000c001','0ff00ff0-0000-0000-0000-0000000ba001','booked'),
  ('0ff00ff0-0000-0000-0000-0000000b0002','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-00000000c002','0ff00ff0-0000-0000-0000-0000000ba002','booked');
-- A silent instructor past a roster deadline — carry-forward must not fire.
insert into roster_confirmations (studio_id,instructor_id,month,notified_at,confirmed_at) values
  ('0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-0000000d0001','2026-11-01', now()-interval '40 days', now()-interval '35 days'),
  ('0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-0000000d0001','2026-12-01', now()-interval '20 days', null);

-- Ada gets a LOGIN, a class next week, and the studio's ask/due days are set to
-- TODAY — so the weekly-confirmation and availability sweeps WOULD email her if
-- the gates weren't holding. That is what makes "0 notifications" mean the
-- switch, not the absence of somebody to email.
insert into auth.users (id) values ('0ff00ff0-0000-0000-0000-0000000000a1');
insert into profiles (id, email) values ('0ff00ff0-0000-0000-0000-0000000000a1','0ff0-ada@example.com');
insert into studio_staff (id,studio_id,user_id,email,role) values
  ('0ff00ff0-0000-0000-0000-0000000aa001','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-0000000000a1','0ff0-ada@example.com','instructor');
update instructors set staff_id='0ff00ff0-0000-0000-0000-0000000aa001' where id='0ff00ff0-0000-0000-0000-0000000d0001';
insert into class_occurrences (id,studio_id,location_id,class_type_id,room_id,instructor_id,name,starts_at,ends_at,capacity,booked_count,status) values
  ('0ff00ff0-0000-0000-0000-00000000c004','0ff00ff0-0000-0000-0000-000000000001','0ff00ff0-0000-0000-0000-00000000000a','0ff00ff0-0000-0000-0000-0000000cc001','0ff00ff0-0000-0000-0000-0000000ee001','0ff00ff0-0000-0000-0000-0000000d0001','Next week', now()+interval '8 days', now()+interval '8 days'+interval '50 min',8,0,'scheduled');
update studio_settings set
  week_confirm_ask_dow = extract(dow from (now())::date)::int,
  availability_due_day = greatest(1, least(28, extract(day from (now())::date)::int))
 where studio_id = '0ff00ff0-0000-0000-0000-000000000001';

-- Baseline notifications for this studio (fixtures may queue booking confirms);
-- what matters is that the SWEEPS add none.
create temp table _off_base as
  select count(*) c from notifications where studio_id = '0ff00ff0-0000-0000-0000-000000000001';

-- --- Run every feature sweep --------------------------------------------------
select run_sweep('no_shows',              'select sweep_no_shows()');
select run_sweep('roster_carry',          'select sweep_roster_carry()');
select run_sweep('commitments',           'select sweep_commitments()');
select run_sweep('week_confirmations',    'select sweep_week_confirmations()');
select run_sweep('availability_reminders','select sweep_availability_reminders()');
select run_sweep('challenges',            'select sweep_challenges()');
select run_sweep('guest_waivers',         'select sweep_guest_waivers()');
select run_sweep('peak_cutoff_reminders', 'select sweep_peak_cutoff_reminders()');
select run_sweep('instructor_confirms',   'select sweep_instructor_confirmations()');
select run_sweep('waitlist',              'select sweep_waitlist()');
select run_sweep('cover_escalations',     'select sweep_cover_escalations()');
select run_sweep('instructor_reminders',  'select sweep_instructor_class_reminders()');
select run_sweep('class_ended_unmarked',  'select sweep_class_ended_unmarked()');

-- =============================================================================
-- Inert: the whole opt-in surface wrote nothing for this studio.
-- =============================================================================
\set S '0ff00ff0-0000-0000-0000-000000000001'
select expect_num('no instructor pay records',
  (select count(*) from instructor_pay_records where studio_id = :'S'), 0);
select expect_num('no pay periods',
  (select count(*) from pay_periods where studio_id = :'S'), 0);
select expect_num('no pay settlements',
  (select count(*) from instructor_pay_settlements where studio_id = :'S'), 0);
select expect_num('no rate versions (none were ever created)',
  (select count(*) from instructor_rate_versions where studio_id = :'S'), 0);
select expect_num('no occurrence was ever committed (guarantees off)',
  (select count(*) from class_occurrences where studio_id = :'S' and committed_at is not null), 0);
select expect_num('no peak allowance rows',
  (select count(*) from peak_allowance_ledger where studio_id = :'S'), 0);
select expect_num('no infractions',
  (select count(*) from member_infractions where studio_id = :'S'), 0);
select expect_num('the absent member was NOT marked no-show (suspension off gates the sweep)',
  (select count(*) from bookings where studio_id = :'S' and status = 'no_show'), 0);
select expect_num('no challenges',
  (select count(*) from challenges where studio_id = :'S'), 0);
select expect_num('no challenge participants',
  (select count(*) from challenge_participants where studio_id = :'S'), 0);
select expect_num('no guest passes',
  (select count(*) from guest_passes where studio_id = :'S'), 0);
select expect_num('no publication rows',
  (select count(*) from schedule_publications where studio_id = :'S'), 0);
select expect_num('no roster was carried (carry-forward off)',
  (select count(*) from roster_confirmations where studio_id = :'S' and carried_at is not null), 0);
select expect_num('the silent instructor is not even DUE a carry (the switch is off)',
  (select count(*) from roster_carry_due(:'S', date '2026-12-01')), 0);
select expect_num('the sweeps queued no notifications for this studio (a login instructor, an in-window class, and still nothing)',
  (select count(*) from notifications where studio_id = :'S') - (select c from _off_base), 0);
-- Decision 38: assignment confirmations default OFF. Ada is a login instructor
-- assigned to real classes, and still no request is recorded and no email queued.
select expect_true('assignment_confirmations defaults off',
  (select not assignment_confirmations from studio_settings where studio_id = :'S'));
select expect_num('no assignment was requested (a login instructor assigned, switch off)',
  (select count(*) from class_occurrences where studio_id = :'S' and assignment_requested_at is not null), 0);
select expect_num('no assignment-confirmation email was queued',
  (select count(*) from notifications where studio_id = :'S' and template_key = 'assignment_confirmation_request'), 0);

-- Decision 48: hide_unstaffed_from_members defaults OFF, so an unstaffed class
-- stays visible and bookable — nothing hidden for a studio that opted into nothing.
select expect_true('hide_unstaffed_from_members defaults off',
  (select not hide_unstaffed_from_members from studio_settings where studio_id = :'S'));
select expect_true('an unstaffed class is NOT hidden at the canary studio',
  not studio_hides_unstaffed(:'S'));

-- The three gates 142 added, at their defaults for a studio that inserted only
-- its studio_id.
select expect_true('weekly confirmation is OFF by default (142 flipped it)',
  (select coalesce(week_confirm_enabled, true) from studio_settings where studio_id = :'S') = false);
select expect_true('availability reminders are OFF by default (their own new switch)',
  (select coalesce(availability_reminders_enabled, true) from studio_settings where studio_id = :'S') = false);
select expect_true('studio_uses_seat_caps is false — no seat-cap UI',
  studio_uses_seat_caps(:'S') = false);
-- Decision 39: instructor class reminders default OFF, so the reminders sweep
-- (run above) queued nothing — folded into the aggregate "no notifications".
select expect_true('instructor class reminders are OFF by default',
  (select coalesce(instructor_class_reminders, true) from studio_settings where studio_id = :'S') = false);

-- =============================================================================
-- Invisible: reporting says nothing about the features it never turned on.
-- =============================================================================
select expect_true('studio_uses_payroll is false (no Pay in the rail, no pay tab in the portal)',
  studio_uses_payroll(:'S') = false);
select expect_true('the guest KPI is null (absent from the dashboard, not zero)',
  dashboard_guest_kpi(:'S') is null);
select expect_true('the challenge KPI is null (absent, not zero)',
  dashboard_challenge_kpi(:'S') is null);
-- Decision 30 (free first class): off by default, no trace. Eligibility refuses
-- with not_enabled before anything else, the KPI is absent (not zero), and no
-- free-first ledger row (a host-null guest pass) exists for a studio that never
-- turned it on.
select expect_true('free_first_eligibility refuses with not_enabled',
  free_first_eligibility(:'S', '0ff00ff0-0000-0000-0000-0000000ba002') ->> 'reason' = 'not_enabled');
select expect_true('the free-first KPI is null (absent, not zero)',
  dashboard_free_first_kpi(:'S') is null);
select expect_num('no free-first ledger row (host-null guest pass) exists',
  (select count(*) from guest_passes where studio_id = :'S' and host_member_id is null), 0);

-- =============================================================================
-- Teeth: the switch is the only thing holding the silence. Turn guarantees ON,
-- put a rate on file, and the SAME kind of cancellation now writes a record —
-- so every zero above was the opt-in being off, not an empty studio.
-- =============================================================================
insert into instructor_rate_versions (studio_id,instructor_id,effective_from,currency,base_rate_cents, full_house_total_cents) values
  (:'S','0ff00ff0-0000-0000-0000-0000000d0001', current_date-10,'USD',90000, 90000);
update studio_settings set guarantees_enabled = true where studio_id = :'S';
insert into class_occurrences (id,studio_id,location_id,class_type_id,room_id,instructor_id,name,starts_at,ends_at,capacity,booked_count,status) values
  ('0ff00ff0-0000-0000-0000-00000000c009',:'S','0ff00ff0-0000-0000-0000-00000000000a','0ff00ff0-0000-0000-0000-0000000cc001','0ff00ff0-0000-0000-0000-0000000ee001','0ff00ff0-0000-0000-0000-0000000d0001','Teeth', now()+interval '5 days', now()+interval '5 days'+interval '50 min',8,0,'scheduled');
update class_occurrences set status='cancelled', cancellation_cause='studio_fault', cancelled_at=now()
 where id='0ff00ff0-0000-0000-0000-00000000c009';
select expect_num('teeth: with guarantees ON and a rate on file, the identical cancellation DOES write a record',
  (select count(*) from instructor_pay_records where studio_id = :'S'), 1);

-- Teeth for the weekly-confirmation gate: turn it ON and the login instructor
-- with an in-window class on the ask day IS asked — so the zero above was the
-- switch being off, not the sweep having nobody to email. Decision 58 recouples
-- the weekly sweep to assignment_confirmations (confirmations off silences the
-- whole confirmation surface), so the teeth now sets BOTH switches.
update studio_settings set week_confirm_enabled = true, assignment_confirmations = true where studio_id = :'S';
select run_sweep('week_confirmations (on)', 'select sweep_week_confirmations()');
select expect_num('teeth: with weekly confirmation ON, the login instructor IS asked to confirm',
  (select count(*) from notifications where studio_id = :'S' and template_key = 'week_confirm_ask'), 1);
-- Back to the inert defaults for the rest of the canary.
update studio_settings set week_confirm_enabled = false, assignment_confirmations = false where studio_id = :'S';

-- =============================================================================
-- Decision 33 amendment (167): the instructor booking alert. On defaults
-- (instructor_booking_alerts OFF) a booking on the login instructor's in-window
-- class queues NOTHING; a positive control flips it ON and gets exactly one.
-- =============================================================================
insert into members (id,studio_id,first_name,last_name,email,status,joined_on,source) values
  ('0ff00ff0-0000-0000-0000-0000000bf001',:'S','Zoe','Off','0ff0-z1@example.com','active',current_date,'walk_in'),
  ('0ff00ff0-0000-0000-0000-0000000bf002',:'S','Zed','Off','0ff0-z2@example.com','active',current_date,'walk_in');
-- Defaults (switch off): a booking on Ada's in-window published class => no alert.
insert into bookings (studio_id, occurrence_id, member_id, status) values
  (:'S','0ff00ff0-0000-0000-0000-00000000c004','0ff00ff0-0000-0000-0000-0000000bf001','booked');
select expect_num('defaults: a booking on the login instructor''s class queues no alert',
  (select count(*) from notifications where template_key='instructor_booking_alert' and studio_id=:'S'), 0);
-- Positive control: switch ON => exactly one alert for a new booking.
update studio_settings set instructor_booking_alerts=true where studio_id=:'S';
insert into bookings (studio_id, occurrence_id, member_id, status) values
  (:'S','0ff00ff0-0000-0000-0000-00000000c004','0ff00ff0-0000-0000-0000-0000000bf002','booked');
select expect_num('switch ON: exactly one instructor alert for a booking on their class',
  (select count(*) from notifications where template_key='instructor_booking_alert' and studio_id=:'S'), 1);
update studio_settings set instructor_booking_alerts=false where studio_id=:'S';

-- =============================================================================
-- Decision 38: assignment confirmations. Defaults => nothing; a positive control
-- flips it ON and assigning the login instructor a class records a request and
-- queues exactly one digest.
-- =============================================================================
update studio_settings set assignment_confirmations = true where studio_id = :'S';
insert into class_occurrences (id,studio_id,location_id,class_type_id,room_id,instructor_id,name,starts_at,ends_at,capacity,booked_count,status) values
  ('0ff00ff0-0000-0000-0000-00000000c038',:'S','0ff00ff0-0000-0000-0000-00000000000a','0ff00ff0-0000-0000-0000-0000000cc001','0ff00ff0-0000-0000-0000-0000000ee001','0ff00ff0-0000-0000-0000-0000000d0001','Confirm me', now()+interval '9 days', now()+interval '9 days'+interval '50 min',8,0,'scheduled');
select expect_true('teeth: with assignment confirmations ON, assigning a login instructor records a request',
  (select assignment_requested_at is not null from class_occurrences where id='0ff00ff0-0000-0000-0000-00000000c038'));
select expect_num('teeth: and queues exactly one digest for that instructor',
  (select count(*) from notifications where studio_id=:'S' and template_key='assignment_confirmation_request'
     and user_id='0ff00ff0-0000-0000-0000-0000000000a1'), 1);
update studio_settings set assignment_confirmations = false where studio_id = :'S';

-- =============================================================================
-- Decision 39: instructor class reminders. Default OFF => the reminders sweep
-- queued nothing above (folded into the aggregate assertion). A positive control
-- flips it ON and fires the evening-before sweep the night before Ada's in-window
-- class — she gets exactly one reminder, so the zero was the switch being off.
-- =============================================================================
update studio_settings set instructor_class_reminders = true where studio_id = :'S';
select sweep_instructor_class_reminders(
  ((((now() + interval '8 days') at time zone 'UTC')::date - 1) + time '19:00') at time zone 'UTC');
select expect_num('teeth: with reminders ON, the evening-before sweep queues one reminder for the login instructor',
  (select count(*) from notifications where studio_id = :'S' and template_key = 'instructor_tomorrow'
     and user_id = '0ff00ff0-0000-0000-0000-0000000000a1'), 1);
update studio_settings set instructor_class_reminders = false where studio_id = :'S';

-- =============================================================================
-- Decision 43: automatic assignment is off by default. A fresh studio with
-- defaults creates a series and every occurrence materialises open/unassigned
-- (Decision 17). A positive control flips it on and re-fires the trigger: the
-- engine fills the open occurrences — so the open-ness was the switch being off.
-- =============================================================================
insert into instructor_class_types (studio_id, instructor_id, class_type_id) values
  (:'S','0ff00ff0-0000-0000-0000-0000000d0001','0ff00ff0-0000-0000-0000-0000000cc001');
insert into class_series (id, studio_id, location_id, class_type_id, name, room_id, instructor_id,
   capacity, duration_minutes, rrule, starts_on, time_of_day)
values ('0ff00ff0-0000-0000-0000-000000005043',:'S','0ff00ff0-0000-0000-0000-00000000000a',
        '0ff00ff0-0000-0000-0000-0000000cc001','Auto Off Series','0ff00ff0-0000-0000-0000-0000000ee001', null,
        8,50,'FREQ=WEEKLY;BYDAY=MO,TH', current_date + 1, '06:00');
select expect_true('defaults: a materialised series is ALL open, nobody assigned',
  (select count(*) > 0 and count(*) = count(*) filter (where instructor_id is null and staffing = 'open')
     from class_occurrences where series_id = '0ff00ff0-0000-0000-0000-000000005043'));
-- teeth: auto ON, re-fire the series trigger (status is in its column list) → the
-- engine assigns the qualified instructor to the open occurrences.
update studio_settings set auto_assign_open_classes = true where studio_id = :'S';
update class_series set status = 'active' where id = '0ff00ff0-0000-0000-0000-000000005043';
select expect_true('teeth: with auto-assign ON, the engine fills the open occurrences',
  (select count(*) filter (where instructor_id is not null) > 0
     from class_occurrences where series_id = '0ff00ff0-0000-0000-0000-000000005043'));
update studio_settings set auto_assign_open_classes = false where studio_id = :'S';

-- Decision 55: a studio that turns nothing on shows times exactly as before —
-- time_format defaults to '24h', so the whole clock-format feature is inert.
select expect_true('time_format defaults to 24h (the clock is unchanged)',
  (select time_format = '24h' from studio_settings where studio_id = :'S'));

-- Decision 46: "no availability means not available" defaults OFF, so an
-- instructor with nothing on file is still available and the engine assigns as
-- before (instructor_available_at_run's step 3 is unchanged when the switch is off).
select expect_true('assign_requires_availability defaults false (availability reads unchanged)',
  (select assign_requires_availability = false from studio_settings where studio_id = :'S'));

do $$ begin raise notice 'all_off_test: all assertions passed'; end $$;
