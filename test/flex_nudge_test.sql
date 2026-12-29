-- =============================================================================
-- Decision 154: flex rescue, one honest nudge and a move that makes a class run.
-- UUID space: f154
-- =============================================================================
\set A   '''f1540000-0000-0000-0000-000000000001'''
\set B   '''f1540000-0000-0000-0000-000000000002'''
\set OWN '''f1540000-0000-0000-0000-0000000000a1'''
\set FD  '''f1540000-0000-0000-0000-0000000000f1'''
\set OWB '''f1540000-0000-0000-0000-0000000000b1'''
\set STR '''f1540000-0000-0000-0000-0000000000c9'''
\set U1  '''f1540000-0000-0000-0000-0000000000e1'''
\set U2  '''f1540000-0000-0000-0000-0000000000e2'''
\set U3  '''f1540000-0000-0000-0000-0000000000e3'''
\set U7  '''f1540000-0000-0000-0000-0000000000e7'''
\set M1  '''f1540000-0000-0000-0000-0000000dd001'''
\set M2  '''f1540000-0000-0000-0000-0000000dd002'''
\set M3  '''f1540000-0000-0000-0000-0000000dd003'''
\set M4  '''f1540000-0000-0000-0000-0000000dd004'''
\set M5  '''f1540000-0000-0000-0000-0000000dd005'''
\set M6  '''f1540000-0000-0000-0000-0000000dd006'''
\set M7  '''f1540000-0000-0000-0000-0000000dd007'''
\set M8  '''f1540000-0000-0000-0000-0000000dd008'''
\set SRC   '''f1540000-0000-0000-0000-00000000c001'''
\set CORE  '''f1540000-0000-0000-0000-00000000c002'''
\set CONF  '''f1540000-0000-0000-0000-00000000c003'''
\set ONE   '''f1540000-0000-0000-0000-00000000c004'''
\set NEXT  '''f1540000-0000-0000-0000-00000000c005'''
\set FULL  '''f1540000-0000-0000-0000-00000000c006'''
\set HID   '''f1540000-0000-0000-0000-00000000c007'''
\set PRIV  '''f1540000-0000-0000-0000-00000000c008'''
\set CRE   '''f1540000-0000-0000-0000-00000000c009'''
\set TWO   '''f1540000-0000-0000-0000-00000000c00a'''
\set BARRE '''f1540000-0000-0000-0000-00000000c00b'''
\set CAN   '''f1540000-0000-0000-0000-00000000c00c'''
\set DEC   '''f1540000-0000-0000-0000-00000000c00d'''
\set OB    '''f1540000-0000-0000-0000-00000000c0bb'''
\set LOC   '''f1540000-0000-0000-0000-00000000000a'''
\set CT1   '''f1540000-0000-0000-0000-0000000cc001'''
\set CT2   '''f1540000-0000-0000-0000-0000000cc002'''
\set RM    '''f1540000-0000-0000-0000-0000000ee001'''
\set INS   '''f1540000-0000-0000-0000-0000000111e1'''
\set MS1   '''f1540000-0000-0000-0000-000000005001'''
\set MS7   '''f1540000-0000-0000-0000-000000005007'''
\set B1  '''f1540000-0000-0000-0000-0000000b0001'''
\set B2  '''f1540000-0000-0000-0000-0000000b0002'''
\set B3  '''f1540000-0000-0000-0000-0000000b0003'''
\set B4  '''f1540000-0000-0000-0000-0000000b0004'''
\set B5  '''f1540000-0000-0000-0000-0000000b0005'''
\set B7  '''f1540000-0000-0000-0000-0000000b0007'''
\set B8  '''f1540000-0000-0000-0000-0000000b0008'''

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want::text,'null'), coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_raises(label text, sql text, code text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL  %  expected %, nothing raised', label, code;
exception when others then
  if sqlstate = code then raise notice 'PASS  %  (got %)', label, code;
  elsif sqlerrm like 'FAIL  %' then raise;
  else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if;
end $$;
-- Run one statement as a signed-in user, then come back.
create or replace function as_user(p_user uuid, p_sql text)
returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claim.sub', '', true);
  return v;
exception when others then
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claim.sub', '', true);
  raise;
end $$;
create or replace function t_today() returns date language sql stable as
$$ select (now() at time zone 'Asia/Manila')::date $$;
-- a studio-local time on a day counted from today, as an instant
create or replace function t_at(p_days int, p_time time) returns timestamptz language sql stable as
$$ select ((t_today() + p_days) + p_time) at time zone 'Asia/Manila' $$;
create or replace function t_mail(p_member uuid, p_key text) returns bigint language sql stable as
$$ select count(*) from notifications where member_id = p_member and template_key = p_key $$;
create or replace function t_opts(p_booking uuid) returns text language sql stable as
$$ select string_agg(e ->> 'name', ' | ' order by ord)
     from jsonb_array_elements(flex_nudge_state_run(p_booking) -> 'options') with ordinality as x(e, ord) $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values (:OWN), (:FD), (:OWB), (:STR), (:U1), (:U2), (:U3), (:U7);
insert into profiles (id, email) values
  (:OWN,'f154-owner@example.com'), (:FD,'f154-desk@example.com'),
  (:OWB,'f154-ownerb@example.com'), (:STR,'f154-stranger@example.com'),
  (:U1,'f154-m1@example.com'), (:U2,'f154-m2@example.com'),
  (:U3,'f154-m3@example.com'), (:U7,'f154-m7@example.com');
insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Rescue A','f154-a','Asia/Manila','PHP','active'),
  (:B,'Rescue B','f154-b','Asia/Manila','PHP','active');
-- The nudge hour is the hour it is now, so "before the hour" and "at the hour"
-- can both be shown without waiting.
insert into studio_settings (studio_id, require_waiver, flex_enabled, flex_min_bookings,
       flex_deadline_mode, flex_deadline_hours, flex_rescue_hours_before, free_first_class_enabled,
       flex_nudge_enabled, flex_nudge_hour) values
  (:A, false, true, 2, 'hours_before', 1, 3, true, true,
   extract(hour from (now() at time zone 'Asia/Manila'))::int),
  (:B, false, true, 2, 'hours_before', 1, 3, true, null, null);
insert into locations (id, studio_id, name, is_primary) values
  (:LOC, :A, 'Main', true),
  ('f1540000-0000-0000-0000-00000000000b', :B, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('f1540000-0000-0000-0000-00000000aa01', :A, :OWN, 'f154-owner@example.com', 'owner'),
  ('f1540000-0000-0000-0000-00000000aa02', :A, :FD,  'f154-desk@example.com',  'front_desk'),
  ('f1540000-0000-0000-0000-00000000bb01', :B, :OWB, 'f154-ownerb@example.com','owner');
insert into rooms (id, studio_id, location_id, name, capacity) values
  (:RM, :A, :LOC, 'R1', 20),
  ('f1540000-0000-0000-0000-0000000ee002', :B, 'f1540000-0000-0000-0000-00000000000b', 'R1', 20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, status) values
  (:CT1, :A, 'Reformer', 50, 20, 'active'),
  (:CT2, :A, 'Barre', 50, 20, 'active'),
  ('f1540000-0000-0000-0000-0000000cc003', :B, 'Reformer', 50, 20, 'active');
insert into instructors (id, studio_id, display_name, status) values (:INS, :A, 'Ada Coach', 'active');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, status, visibility, credits, restrictions) values
  ('f1540000-0000-0000-0000-00000000a101', :A, 'Any Pack', 'class_pack', 500000, 'PHP', 'active', 'public', 10, '{}'::jsonb),
  ('f1540000-0000-0000-0000-00000000a102', :A, 'Reformer Pack', 'class_pack', 500000, 'PHP', 'active', 'public', 10,
   jsonb_build_object('class_type_ids', jsonb_build_array('f1540000-0000-0000-0000-0000000cc001')));
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  (:M1, :A, :U1, 'Mia', 'One',   'f154-m1@example.com', 'active'),
  (:M2, :A, :U2, 'Noa', 'Two',   'f154-m2@example.com', 'active'),
  (:M3, :A, :U3, 'Ola', 'Three', 'f154-m3@example.com', 'active'),
  (:M4, :A, null, 'Pia', 'Four',  'f154-m4@example.com', 'lead'),
  (:M5, :A, null, 'Rae', 'Five',  'f154-m5@example.com', 'active'),
  (:M6, :A, null, 'Sky', 'Six',   'f154-m6@example.com', 'active'),
  (:M7, :A, :U7, 'Tess', 'Seven', 'f154-m7@example.com', 'active'),
  (:M8, :A, null, 'Uma', 'Eight', 'f154-m8@example.com', 'active');
insert into device_tokens (user_id, studio_id, platform, token) values (:U1, :A, 'ios', 'f154-device-token');
insert into memberships (id, studio_id, member_id, plan_id, status, credits_remaining, price_cents, currency, starts_on) values
  (:MS1, :A, :M1, 'f1540000-0000-0000-0000-00000000a101', 'active', 9, 500000, 'PHP', current_date - 5),
  (:MS7, :A, :M7, 'f1540000-0000-0000-0000-00000000a102', 'active', 9, 500000, 'PHP', current_date - 5);
insert into creator_campaigns (id, studio_id, name) values ('f1540000-0000-0000-0000-00000000cc99', :A, 'Creators');

-- The member's class is tomorrow at noon, a flex class that needs six.
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity,
                               minimum_bookings, flex, committed_at, starts_at, ends_at, status,
                               hidden_from_members, is_private, creator_campaign_id) values
  (:SRC,  :A, :LOC, :CT1, null, null, 'Flex Source',     10, 6,    true,  null,  t_at(1, '12:00'), t_at(1, '12:50'), 'scheduled', false, false, null),
  (:CORE, :A, :LOC, :CT1, null, null, 'Core One',         5, null, false, null,  t_at(1, '13:00'), t_at(1, '13:50'), 'scheduled', false, false, null),
  (:CONF, :A, :LOC, :CT1, null, null, 'Flex Confirmed',   5, 1,    true,  null,  t_at(1, '10:00'), t_at(1, '10:50'), 'scheduled', false, false, null),
  (:ONE,  :A, :LOC, :CT1, null, null, 'Flex One Short',   5, 2,    true,  null,  t_at(1, '15:00'), t_at(1, '15:50'), 'scheduled', false, false, null),
  (:NEXT, :A, :LOC, :CT1, null, null, 'Core Next Day',    5, null, false, null,  t_at(2, '12:00'), t_at(2, '12:50'), 'scheduled', false, false, null),
  (:FULL, :A, :LOC, :CT1, null, null, 'Core Full',        1, null, false, null,  t_at(1, '12:30'), t_at(1, '13:20'), 'scheduled', false, false, null),
  (:HID,  :A, :LOC, :CT1, null, null, 'Core Hidden',      5, null, false, null,  t_at(1, '12:15'), t_at(1, '13:05'), 'scheduled', true,  false, null),
  (:PRIV, :A, :LOC, :CT1, null, null, 'Core Private',     5, null, false, null,  t_at(1, '12:20'), t_at(1, '13:10'), 'scheduled', false, true,  null),
  (:CRE,  :A, :LOC, :CT1, null, null, 'Creator Session',  5, null, false, null,  t_at(1, '12:25'), t_at(1, '13:15'), 'scheduled', true,  false, 'f1540000-0000-0000-0000-00000000cc99'),
  (:TWO,  :A, :LOC, :CT1, null, null, 'Flex Two Short',   5, 3,    true,  null,  t_at(1, '11:30'), t_at(1, '12:20'), 'scheduled', false, false, null),
  (:BARRE,:A, :LOC, :CT2, null, null, 'Core Barre',       5, null, false, null,  t_at(2, '12:05'), t_at(2, '12:55'), 'scheduled', false, false, null),
  (:CAN,  :A, :LOC, :CT1, null, null, 'Flex Cancelled',   5, 2,    true,  null,  t_at(1, '17:00'), t_at(1, '17:50'), 'cancelled', false, false, null),
  (:DEC,  :A, :LOC, :CT1, null, null, 'Flex Decided',     5, 2,    true,  now(), t_at(1, '18:00'), t_at(1, '18:50'), 'scheduled', false, false, null),
  (:OB,   :B, 'f1540000-0000-0000-0000-00000000000b', 'f1540000-0000-0000-0000-0000000cc003', 'f1540000-0000-0000-0000-0000000ee002', null, 'Other Studio Core', 5, null, false, null, t_at(1, '13:00'), t_at(1, '13:50'), 'scheduled', false, false, null);

-- Booked two days ago: M1 (plan), M7 (Reformer-only plan), M3 (complimentary),
-- M4 (free first class) in the source class; M5 alone in the class one short.
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, membership_id, booked_at, created_at) values
  (:B1, :A, :SRC, :M1, 'booked', 'class_pack', :MS1, now() - interval '2 days', now() - interval '2 days'),
  (:B7, :A, :SRC, :M7, 'booked', 'class_pack', :MS7, now() - interval '2 days', now() - interval '2 days'),
  (:B3, :A, :SRC, :M3, 'booked', 'comp', null, now() - interval '2 days', now() - interval '2 days'),
  (:B4, :A, :SRC, :M4, 'booked', 'comp', null, now() - interval '2 days', now() - interval '2 days'),
  (:B5, :A, :ONE, :M5, 'booked', 'comp', null, now() - interval '2 days', now() - interval '2 days'),
  ('f1540000-0000-0000-0000-0000000b0061', :A, :CONF, :M6, 'booked', 'comp', null, now() - interval '2 days', now() - interval '2 days'),
  ('f1540000-0000-0000-0000-0000000b0062', :A, :FULL, :M6, 'booked', 'comp', null, now() - interval '2 days', now() - interval '2 days'),
  ('f1540000-0000-0000-0000-0000000b0081', :A, :CAN,  :M8, 'booked', 'comp', null, now() - interval '2 days', now() - interval '2 days'),
  (:B8, :A, :DEC, :M8, 'booked', 'comp', null, now() - interval '2 days', now() - interval '2 days');
insert into guest_passes (id, studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, guest_booking_id, status) values
  ('f1540000-0000-0000-0000-00000000a001', :A, null, :M4, 'f154-m4@example.com', :SRC, :B4, 'confirmed');
update class_occurrences o set booked_count = (select count(*) from bookings b where b.occurrence_id = o.id and b.status = 'booked')
 where o.studio_id in (:A, :B);
select expect_true('fixture: the confirmed flex class is confirmed, the others are not',
  (select flex_reached_minimum_at is not null from class_occurrences where id = :CONF)
  and (select count(*) = 0 from class_occurrences where id in (:SRC, :ONE, :TWO) and flex_reached_minimum_at is not null));

select set_config('t.jobs0', (select count(*)::text from cron.job), false);
select set_config('t.pay0',  (select count(*)::text from payments where studio_id = :A), false);
select set_config('t.led0',  (select count(*)::text from credit_ledger where studio_id = :A), false);

-- =============================================================================
-- 1. What is offered, and in what order.
-- =============================================================================
select expect_num('the source class needs two more', (flex_nudge_state_run(:B1) ->> 'n_more')::bigint, 2);
select expect_text('three classes, nearest in time first',
  t_opts(:B1), 'Core One | Flex Confirmed | Flex One Short');
select expect_text('each kind of class that will run',
  (select string_agg(kind, ',' order by starts_at) from flex_move_options_run(:M1, :SRC, :B1, 3)),
  'confirmed,core,makes_it_run');
select expect_text('the labels a member reads',
  (select string_agg(label, ' | ' order by starts_at) from flex_move_options_run(:M1, :SRC, :B1, 3)),
  'Confirmed | Always runs | Runs when you join');
select expect_text('with more room: the same day first, then the day after',
  (select string_agg(name, ' | ' order by rn) from (
     select name, row_number() over () rn from flex_move_options_run(:M1, :SRC, :B1, 10)) x),
  'Core One | Flex Confirmed | Flex One Short | Flex Decided | Core Next Day | Core Barre');
select expect_num('never full, hidden, private, a creator session or two short',
  (select count(*) from flex_move_options_run(:M1, :SRC, :B1, 10)
    where name in ('Core Full', 'Core Hidden', 'Core Private', 'Creator Session', 'Flex Two Short', 'Other Studio Core')), 0);
select expect_num('a plan that does not cover a class never sees it',
  (select count(*) from flex_move_options_run(:M7, :SRC, :B7, 10) where name = 'Core Barre'), 0);
select expect_num('that plan still sees the classes it covers',
  (select count(*) from flex_move_options_run(:M7, :SRC, :B7, 10)), 5);
select expect_text('a complimentary seat keeps the word credit', flex_nudge_state_run(:B3) ->> 'seat_words', 'credit');
select expect_text('a free first class is called that', flex_nudge_state_run(:B4) ->> 'seat_words', 'free class');
update studio_settings set free_first_core_only = true where studio_id = :A;
select expect_text('free first class, core only: only core classes',
  (select string_agg(distinct kind, ',') from flex_move_options_run(:M4, :SRC, :B4, 10)), 'core');
update studio_settings set free_first_core_only = false where studio_id = :A;
select expect_num('someone else''s booking gives no list',
  (select count(*) from flex_move_options_run(:M2, :SRC, :B1, 10)), 0);

-- =============================================================================
-- 2. The nudge: at the hour in studio time, once.
-- =============================================================================
select expect_num('before the hour nothing is sent',
  flex_nudge_sweep_run(date_trunc('hour', now()) - interval '1 minute'), 0);
select expect_num('no email yet', t_mail(:M1, 'flex_nudge'), 0);
select expect_num('at the hour, one per booking in a class still short',
  (sweep_flex_rescue(now()) ->> 'nudged')::bigint, 5);
select expect_num('M1 got one email', t_mail(:M1, 'flex_nudge'), 1);
select expect_num('M7 got one email', t_mail(:M7, 'flex_nudge'), 1);
select expect_num('the free first class got one too', t_mail(:M4, 'flex_nudge'), 1);
select expect_num('the member alone in the class one short got one', t_mail(:M5, 'flex_nudge'), 1);
select expect_num('a class at its minimum: none', t_mail(:M6, 'flex_nudge'), 0);
select expect_num('a cancelled class and a decided class: none', t_mail(:M8, 'flex_nudge'), 0);
select expect_num('run again: nothing more', flex_nudge_sweep_run(now()), 0);
select expect_num('still one email', t_mail(:M1, 'flex_nudge'), 1);
select expect_num('five rows marked sent', (select count(*) from flex_nudges where studio_id = :A and sent_at is not null), 5);
select expect_true('the email carries the count, the decision time and Move me',
  (select (payload ->> 'n_more') = '2' and (payload ->> 'decision_time') like '% at %'
          and (payload ->> 'offer_block') like '%Move me%'
          and (payload ->> 'offer_block') like '%from=email%'
          and (payload ->> 'offer_block_text') like '%Core One%'
     from notifications where member_id = :M1 and template_key = 'flex_nudge'));
select expect_true('the free first class email says free class',
  (select (payload ->> 'offer_block') like '%Your free class moves with you%'
     from notifications where member_id = :M4 and template_key = 'flex_nudge'));
select expect_true('the email is never held past the decision',
  (select n.scheduled_for < (flex_nudge_state_run(:B1) ->> 'decision_at')::timestamptz
     from notifications n where n.member_id = :M1 and n.template_key = 'flex_nudge'));
select expect_num('M1 has push on and got one push', (select count(*) from push_outbox
   where user_id = :U1 and dedupe_key like 'flex_nudge:%'), 1);
select expect_text('the push says what is true',
  (select (payload ->> 'title') || '|' || (payload ->> 'body') from push_outbox
    where user_id = :U1 and dedupe_key like 'flex_nudge:%'),
  'Flex Source needs 2 more|We decide on ' || (flex_nudge_state_run(:B1) ->> 'decision_time') || '. You can move to a class that will run.');
select expect_num('the older rescue emails are not sent while the nudge is on',
  (select count(*) from notifications where studio_id = :A and template_key like '%rescue_%'), 0);

-- A booking made after the hour: no email, the same offer in the app.
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source) values (:B2, :A, :SRC, :M2, 'booked', 'comp');
update class_occurrences set booked_count = booked_count + 1 where id = :SRC;
select expect_num('a late booking is not emailed', flex_nudge_sweep_run(now()), 0);
select expect_num('no email for the late booking', t_mail(:M2, 'flex_nudge'), 0);
select expect_true('the late booking sees the offer in the app',
  (as_user(:U2, format('select flex_move_offer(%L)', :B2)) ->> 'show')::boolean);
select expect_num('and the class now needs one more',
  (as_user(:U2, format('select flex_move_offer(%L)', :B2)) ->> 'n_more')::bigint, 1);

-- =============================================================================
-- 3. The offer and the funnel: only the member's own.
-- =============================================================================
select expect_num('M1 sees three classes in the app',
  jsonb_array_length(as_user(:U1, format('select flex_move_offer(%L)', :B1)) -> 'options'), 3);
select expect_true('the desk may read it', (as_user(:FD, format('select flex_move_offer(%L)', :B1)) ->> 'show')::boolean);
select expect_raises('another member cannot read it',
  format('select as_user(%L, $q$select flex_move_offer(%L)$q$)', :U2, :B1), 'PT403');
select expect_raises('a signed-in stranger cannot read it',
  format('select as_user(%L, $q$select flex_move_offer(%L)$q$)', :STR, :B1), 'PT403');
select expect_raises('another studio''s owner cannot read it',
  format('select as_user(%L, $q$select flex_move_offer(%L)$q$)', :OWB, :B1), 'PT403');
select expect_true('opening from the email is recorded',
  (as_user(:U1, format('select to_jsonb(flex_offer_opened(%L, ''email''))', :B1)))::text = 'true');
select expect_true('a later open changes nothing',
  (as_user(:U1, format('select to_jsonb(flex_offer_opened(%L, ''app''))', :B1)))::text = 'true');
select expect_text('the first source is kept', (select opened_via from flex_nudges where booking_id = :B1), 'email');
select expect_raises('another member cannot record an open',
  format('select as_user(%L, $q$select to_jsonb(flex_offer_opened(%L, ''app''))$q$)', :U2, :B1), 'PT403');
select expect_true('the late booker''s open is recorded',
  (as_user(:U2, format('select to_jsonb(flex_offer_opened(%L, ''app''))', :B2)))::text = 'true');
select expect_true('it makes a row with no sent time',
  (select sent_at is null and opened_via = 'app' from flex_nudges where booking_id = :B2));

-- =============================================================================
-- 4. The move.
-- =============================================================================
select expect_raises('another member cannot move the booking',
  format('select as_user(%L, $q$select flex_move(%L, %L)$q$)', :U2, :B1, :CORE), 'PT403');
select expect_raises('a stranger cannot move it',
  format('select as_user(%L, $q$select flex_move(%L, %L)$q$)', :STR, :B1, :CORE), 'PT403');
select expect_text('a spot that went while deciding: told it is full',
  as_user(:U1, format('select flex_move(%L, %L)', :B1, :FULL)) ->> 'reason', 'class_full');
select expect_num('and shown what is still open',
  jsonb_array_length(as_user(:U1, format('select flex_move(%L, %L)', :B1, :FULL)) -> 'options'), 3);
select expect_text('a hidden class is not a move',
  as_user(:U1, format('select flex_move(%L, %L)', :B1, :HID)) ->> 'reason', 'not_offered');
select expect_text('a class two short is not a move',
  as_user(:U1, format('select flex_move(%L, %L)', :B1, :TWO)) ->> 'reason', 'not_offered');
select expect_text('another studio''s class is not a move',
  as_user(:U1, format('select flex_move(%L, %L)', :B1, :OB)) ->> 'reason', 'not_offered');
select expect_text('a class the plan does not cover is not a move',
  as_user(:U7, format('select flex_move(%L, %L)', :B7, :BARRE)) ->> 'reason', 'not_offered');
select expect_num('nothing moved so far', (select count(*) from flex_nudges where moved_at is not null), 0);

-- M1 moves into the class one short: it is confirmed by the move.
select expect_true('the move goes through',
  (as_user(:U1, format('select flex_move(%L, %L)', :B1, :ONE)) ->> 'ok')::boolean);
select expect_true('the booking is in the new class, still booked',
  (select occurrence_id = :ONE and status = 'booked' from bookings where id = :B1));
select expect_true('the same plan use travelled with it',
  (select membership_id = :MS1 and payment_source = 'class_pack' from bookings where id = :B1));
select expect_num('nothing was charged', (select count(*) from payments where studio_id = :A), current_setting('t.pay0')::bigint);
select expect_num('no credit was taken or returned', (select count(*) from credit_ledger where studio_id = :A), current_setting('t.led0')::bigint);
select expect_num('no cancellation and no strike on the member',
  (select count(*) from bookings where member_id = :M1 and status <> 'booked'), 0);
select expect_true('the class one short is confirmed by the move',
  (select flex_reached_minimum_at is not null from class_occurrences where id = :ONE));
select expect_num('the normal rebooked email went once', t_mail(:M1, 'booking_rebooked'), 1);
select expect_true('the class left behind is still open and still short',
  (select status = 'scheduled' and flex_reached_minimum_at is null and booked_count = 4 from class_occurrences where id = :SRC));
select expect_true('the move is on the nudge row',
  (select moved_at is not null and moved_to_occurrence_id = :ONE and moved_from_occurrence_id = :SRC
          and moved_from_name like 'Flex Source, %' from flex_nudges where booking_id = :B1));
select expect_text('a booking in a confirmed class has nothing to move',
  as_user(:U1, format('select flex_move(%L, %L)', :B1, :CORE)) ->> 'reason', 'source_confirmed');
select expect_true('and its offer is gone', not (as_user(:U1, format('select flex_move_offer(%L)', :B1)) ->> 'show')::boolean);

-- A complimentary seat moves as a complimentary seat.
select expect_true('the complimentary seat moves',
  (as_user(:U3, format('select flex_move(%L, %L)', :B3, :CORE)) ->> 'ok')::boolean);
select expect_true('and stays complimentary',
  (select occurrence_id = :CORE and payment_source = 'comp' and membership_id is null from bookings where id = :B3));
-- The free first class travels with its pass.
select expect_true('the free first class moves (as the service, the member has no login)',
  (flex_move(:B4, :CORE) ->> 'ok')::boolean);
select expect_true('its pass moved with it',
  (select occurrence_id = :CORE from guest_passes where guest_booking_id = :B4));

-- =============================================================================
-- 5. Staff: the roster marks and the month's funnel.
-- =============================================================================
select expect_text('the roster of the new class says where the booking came from',
  as_user(:OWN, format('select to_jsonb(x) from roster_flex_marks(%L) x where booking_id = %L', :ONE, :B1)) ->> 'moved_from',
  (select moved_from_name from flex_nudges where booking_id = :B1));
select expect_true('the roster of the source class says nudged',
  (as_user(:FD, format('select to_jsonb(x) from roster_flex_marks(%L) x where booking_id = %L', :SRC, :B7)) ->> 'nudged')::boolean);
select expect_raises('a stranger cannot read roster marks',
  format('select as_user(%L, $q$select to_jsonb(x) from roster_flex_marks(%L) x limit 1$q$)', :STR, :SRC), 'PT403');
select expect_raises('another studio''s owner cannot read roster marks',
  format('select as_user(%L, $q$select to_jsonb(x) from roster_flex_marks(%L) x limit 1$q$)', :OWB, :SRC), 'PT403');
select expect_text('the funnel for the month: sent, opened, moved, saved',
  (select (v ->> 'sent') || '/' || (v ->> 'opened') || '/' || (v ->> 'moved') || '/' || (v ->> 'saved')
     from as_user(:OWN, format('select flex_moves_saved(%L)', :A)) v), '5/4/3/3');
select expect_true('the funnel carries no names',
  (select not (v::text ilike '%mia%' or v::text ilike '%example.com%')
     from as_user(:OWN, format('select flex_moves_saved(%L)', :A)) v));
select expect_raises('the front desk cannot read the funnel',
  format('select as_user(%L, $q$select flex_moves_saved(%L)$q$)', :FD, :A), 'PT403');
select expect_raises('another studio''s owner cannot read the funnel',
  format('select as_user(%L, $q$select flex_moves_saved(%L)$q$)', :OWB, :A), 'PT403');
update bookings set status = 'cancelled' where id = :B3;
select expect_text('a moved booking cancelled later is no longer counted as saved',
  (select (v ->> 'moved') || '/' || (v ->> 'saved') from as_user(:OWN, format('select flex_moves_saved(%L)', :A)) v), '3/2');

-- =============================================================================
-- 6. Nothing to offer: said plainly, with one real way to help.
-- =============================================================================
select expect_true('no class to offer: no Move me, a class to share',
  (select b.html not like '%Move me%' and b.html like '%Share this class%'
          and b.html like '%There is no other class we can move you to around that time.%'
          and b.txt like '%Share this class: %'
     from flex_nudge_block_run(:B7, flex_nudge_state_run(:B7) || jsonb_build_object('options', '[]'::jsonb, 'friend_available', false)) b));
select expect_true('with a friend invite to give: bring a friend',
  (select b.html like '%Bring a friend%' and b.html not like '%Share this class%'
     from flex_nudge_block_run(:B7, flex_nudge_state_run(:B7) || jsonb_build_object('options', '[]'::jsonb, 'friend_available', true)) b));
select expect_true('one class to offer reads as one',
  (select b.html like '%you can move to this one.%'
     from flex_nudge_block_run(:B7, jsonb_set(flex_nudge_state_run(:B7), '{options}',
            jsonb_build_array(flex_nudge_state_run(:B7) -> 'options' -> 0))) b));
select expect_true('the nudge wording: no "no pressure", no em dash',
  (select text_body not ilike '%no pressure%' and html_body not ilike '%no pressure%' and text_body not like '%—%'
     from notification_templates where key = 'flex_nudge'));

-- =============================================================================
-- 7. When the studio does cancel the class.
-- =============================================================================
select expect_true('the suggestions are classes that will run',
  (select txt like '%Core One (always runs)%' from flex_cancel_suggestions_run(:M7, :SRC)));
select queue_occurrence_cancelled(:SRC, 'unmet_minimum');
select expect_true('the not-confirmed email carries them',
  (select (payload ->> 'next_three_line') like '%(always runs)%' and (payload ->> 'next_three_html') like '%/class/%'
     from notifications where member_id = :M7 and template_key = 'flex_booking_not_confirmed'));
update class_occurrences set status = 'cancelled', cancellation_cause = 'unmet_minimum' where id = :SRC;
update bookings set status = 'cancelled' where id = :B7;
select expect_true('the cancelled booking shows them in the app',
  (select (v ->> 'show')::boolean and (v ->> 'cancelled')::boolean and jsonb_array_length(v -> 'options') >= 1
     from as_user(:U7, format('select flex_move_offer(%L)', :B7)) v));
select expect_text('a cancelled booking cannot be moved',
  as_user(:U7, format('select flex_move(%L, %L)', :B7, :CORE)) ->> 'reason', 'booking_not_live');

-- =============================================================================
-- 8. The setting. Off or empty: exactly as before.
-- =============================================================================
select expect_raises('the hour must be a real hour',
  format('update studio_settings set flex_nudge_hour = 24 where studio_id = %L', :A), '23514');
update studio_settings set flex_nudge_hour = null where studio_id = :A;
update class_occurrences set committed_at = null where id = :DEC;
select expect_num('an empty hour: the nudge moment is noon the day before',
  extract(hour from ((flex_nudge_state_run(:B8) ->> 'nudge_at')::timestamptz at time zone 'Asia/Manila'))::bigint, 12);
update studio_settings set flex_nudge_enabled = null, flex_rescue_hours_before = 72 where studio_id = :A;
select expect_true('switch empty: no offer', not (flex_nudge_state_run(:B8) ->> 'eligible')::boolean);
select expect_num('switch empty: no nudge', flex_nudge_sweep_run(now()), 0);
select expect_num('switch empty: the older rescue email is sent as before',
  (sweep_flex_rescue(now()) ->> 'final')::bigint, 1);
select expect_num('and it is the older template', t_mail(:M8, 'flex_rescue_final'), 1);
select expect_text('switch empty: a move through the new path is refused',
  flex_move(:B8, :CORE) ->> 'reason', 'source_confirmed');
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source) values
  ('f1540000-0000-0000-0000-0000000b0055', :A, :TWO, :M5, 'booked', 'comp');
select queue_occurrence_cancelled(:TWO, 'unmet_minimum');
select expect_true('switch empty: the not-confirmed email lists classes the old way',
  (select coalesce(payload ->> 'next_three_line', '') not like '%(always runs)%'
     from notifications where member_id = :M5 and template_key = 'flex_booking_not_confirmed'));

-- =============================================================================
-- 9. The surface.
-- =============================================================================
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect%' and p.proname not in ('as_user', 't_today', 't_at', 't_mail', 't_opts')), 16);
select expect_num('no flex rescue function is open to anon',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and (p.proname like 'flex_nudge%' or p.proname like 'flex_move%'
          or p.proname in ('flex_offer_opened', 'flex_cancel_suggestions_run', 'roster_flex_marks'))
      and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('the internal ones are closed to signed-in users',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('flex_move_options_run', 'flex_nudge_state_run', 'flex_nudge_block_run',
          'flex_nudge_sweep_run', 'flex_cancel_suggestions_run')
      and has_function_privilege('authenticated', p.oid, 'execute')), 0);
select expect_true('anon cannot read the nudge table', not has_table_privilege('anon', 'flex_nudges', 'select'));
select expect_true('a signed-in user cannot write the nudge table',
  not has_table_privilege('authenticated', 'flex_nudges', 'insert')
  and not has_table_privilege('authenticated', 'flex_nudges', 'update'));
select expect_num('no new cron job', (select count(*) from cron.job), current_setting('t.jobs0')::bigint);
select expect_num('the three templates exist',
  (select count(*) from notification_templates where key in ('flex_nudge', 'flex_nudge_push', 'flex_nudge_push_none')), 3);
