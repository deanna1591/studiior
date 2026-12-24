-- =============================================================================
-- Decision 152, build 1: Wrapped, the data and the readers. UUID space: f152.
--
-- Covers who gets a Wrapped (1 or more checked-in classes; never a no-show, a
-- late cancel, a cancelled booking, a test account, a class before the studio
-- opened; a staff login gets none but still fills a spot for the coach); each
-- member figure and each tie-break; the short version cut and the Top X% rule;
-- each coach figure, covers, regulars and their last initials, first-timers;
-- the season states (draft, published, paused, past its last day); privacy
-- (another member, another coach, another studio, nobody, anon); the grants;
-- anon stays SIXTEEN.
--
-- The season is in 2024 so every class is in the past whatever the clock says.
-- 4 Nov 2024 is a Monday. Times are studio time (Asia/Manila).
-- =============================================================================
\set A   '''f1520000-0000-0000-0000-000000000001'''
\set B   '''f1520000-0000-0000-0000-000000000002'''
\set LOC '''f1520000-0000-0000-0000-00000000000c'''
\set SA  '''f1520000-0000-0000-0000-0000000005a1'''
\set SB  '''f1520000-0000-0000-0000-0000000005b1'''
\set M1  '''f1520000-0000-0000-0000-00000000a001'''
\set M2  '''f1520000-0000-0000-0000-00000000a002'''
\set M3  '''f1520000-0000-0000-0000-00000000a003'''
\set M4  '''f1520000-0000-0000-0000-00000000a004'''
\set M5  '''f1520000-0000-0000-0000-00000000a005'''
\set M6  '''f1520000-0000-0000-0000-00000000a006'''
\set M7  '''f1520000-0000-0000-0000-00000000a007'''
\set M8  '''f1520000-0000-0000-0000-00000000a008'''
\set M9  '''f1520000-0000-0000-0000-00000000a009'''
\set OTH '''f1520000-0000-0000-0000-00000000a00b'''
\set C1  '''f1520000-0000-0000-0000-0000000d00d1'''
\set C2  '''f1520000-0000-0000-0000-0000000d00d2'''
\set C3  '''f1520000-0000-0000-0000-0000000d00d3'''
\set UOWNER  '''f1520000-0000-0000-0000-0000000000a1'''
\set UC1     '''f1520000-0000-0000-0000-0000000000a2'''
\set UC2     '''f1520000-0000-0000-0000-0000000000a3'''
\set UC3     '''f1520000-0000-0000-0000-0000000000a4'''
\set UOWNERB '''f1520000-0000-0000-0000-0000000000b1'''
\set UNOBODY '''f1520000-0000-0000-0000-00000000a0ff'''
\set ASOF  '''2025-02-01 00:00+08'''
\set UPFROM '''2025-01-01 00:00+08'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
-- Act as a signed-in person: run one statement, give back its text result.
create or replace function t_as(p_user uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  set local role authenticated;
  begin
    execute p_sql into r;
  exception when others then
    r := 'ERR ' || sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  return r;
end $$;
-- A class at a studio-time moment, in its own room so none overlap.
create or replace function t_cls(p_n int, p_local timestamp, p_type uuid, p_coach uuid,
                                 p_cap int default 6, p_mins int default 50, p_hidden boolean default false)
returns uuid language plpgsql as $$
declare v uuid := ('f1520000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid;
        v_room uuid := ('f1520000-0000-0000-0000-0000000b' || lpad(p_n::text, 4, '0'))::uuid;
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, 'f1520000-0000-0000-0000-000000000001', 'f1520000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  values (v, 'f1520000-0000-0000-0000-000000000001', p_type, 'f1520000-0000-0000-0000-00000000000c', v_room,
          p_coach, 'Class', p_local at time zone 'Asia/Manila',
          (p_local + make_interval(mins => p_mins)) at time zone 'Asia/Manila', p_cap, 0, 'scheduled', p_hidden);
  return v;
end $$;
create or replace function t_k(p_n int) returns uuid language sql as $$
  select ('f1520000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid $$;
-- A booking with a status, booked p_order minutes after a fixed moment.
create or replace function t_book(p_n int, p_member uuid, p_status text, p_order int default 0, p_prov boolean default false)
returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values ('f1520000-0000-0000-0000-000000000001', t_k(p_n), p_member, p_status::booking_status,
          timestamptz '2024-09-01 00:00+08' + make_interval(mins => p_order), p_prov);
end $$;
-- One member's row, one coach's row, as jsonb, so a figure reads as m('x').
create or replace function t_m(p_member uuid, p_as_of timestamptz default '2025-02-01 00:00+08') returns jsonb language sql as $$
  select to_jsonb(r) from wrapped_member_rows_run('f1520000-0000-0000-0000-000000000001',
    'f1520000-0000-0000-0000-0000000005a1', p_as_of, '2025-01-01 00:00+08') r where r.member_id = p_member $$;
create or replace function t_c(p_coach uuid, p_as_of timestamptz default '2025-02-01 00:00+08') returns jsonb language sql as $$
  select to_jsonb(r) from wrapped_coach_rows_run('f1520000-0000-0000-0000-000000000001',
    'f1520000-0000-0000-0000-0000000005a1', p_as_of, '2025-01-01 00:00+08') r where r.instructor_id = p_coach $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UC1), (:UC2), (:UC3), (:UOWNERB), (:UNOBODY),
  (:M1), (:M2), (:M3), (:M4), (:M5), (:M6), (:M7), (:M8), (:M9), (:OTH);
insert into profiles (id, email) values
  (:UOWNER,'f152-owner@example.com'), (:UC1,'f152-c1@example.com'), (:UC2,'f152-c2@example.com'),
  (:UC3,'f152-c3@example.com'), (:UOWNERB,'f152-ownerb@example.com'), (:UNOBODY,'f152-nobody@example.com'),
  (:M1,'f152-m1@example.com'), (:M2,'f152-m2@example.com'), (:M3,'f152-m3@example.com'),
  (:M4,'f152-m4@example.com'), (:M5,'f152-m5@example.com'), (:M6,'f152-m6@example.com'),
  (:M7,'f152-m7@example.com'), (:M8,'f152-m8@example.com'), (:M9,'f152-m9@example.com'),
  (:OTH,'f152-oth@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Wrapped Studio','f152-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','f152-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, opened_on) values (:A, date '2024-10-01'), (:B, null);
-- M5 is the manager: a staff login that also takes classes.
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1520000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f152-owner@example.com','owner','active'),
  ('f1520000-0000-0000-0000-0000000aa0a2',:A,:UC1,'f152-c1@example.com','instructor','active'),
  ('f1520000-0000-0000-0000-0000000aa0a3',:A,:UC2,'f152-c2@example.com','instructor','active'),
  ('f1520000-0000-0000-0000-0000000aa0a4',:A,:UC3,'f152-c3@example.com','instructor','active'),
  ('f1520000-0000-0000-0000-0000000aa0a5',:A,:M5,'f152-m5@example.com','manager','active'),
  ('f1520000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f152-ownerb@example.com','owner','active');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:C1,:A,'Ana','f1520000-0000-0000-0000-0000000aa0a2'),
  (:C2,:A,'Ben','f1520000-0000-0000-0000-0000000aa0a3'),
  (:C3,:A,'Cy','f1520000-0000-0000-0000-0000000aa0a4');
-- Members use their user id as their member id here, to keep the cases short.
insert into members (id, studio_id, first_name, last_name, email, status, user_id, is_test_account) values
  (:M1,:A,'Maxi','One','f152-m1@example.com','active',:M1,false),
  (:M2,:A,'Solo','Two','f152-m2@example.com','active',:M2,false),
  (:M3,:A,'Nina','Three','f152-m3@example.com','active',:M3,false),
  (:M4,:A,'Tess','Four','f152-m4@example.com','active',:M4,true),
  (:M5,:A,'Mara','Five','f152-m5@example.com','active',:M5,false),
  (:M6,:A,'Tia','Reyes','f152-m6@example.com','active',:M6,false),
  (:M7,:A,'Early','Seven','f152-m7@example.com','active',:M7,false),
  (:M8,:A,'Old','Eight','f152-m8@example.com','active',:M8,false),
  (:M9,:A,'Tia','Cruz','f152-m9@example.com','active',:M9,false),
  (:OTH,:B,'Olli','Other','f152-oth@example.com','active',:OTH,false);
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
-- Power has no burn rate on purpose: it must read as 0 flames, never null.
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  ('f1520000-0000-0000-0000-0000000000c1',:A,'Flow',50,6,2),
  ('f1520000-0000-0000-0000-0000000000c2',:A,'Sculpt',50,6,3),
  ('f1520000-0000-0000-0000-0000000000c3',:A,'Burn',50,6,4),
  ('f1520000-0000-0000-0000-0000000000c4',:A,'Power',50,6,null);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status, billing_interval) values
  ('f1520000-0000-0000-0000-0000000000d1',:A,'10-Class Pack','class_pack',900000,'PHP',10,'public','active',null),
  ('f1520000-0000-0000-0000-0000000000d2',:A,'Unlimited Monthly','recurring',1200000,'PHP',null,'public','active','month'),
  ('f1520000-0000-0000-0000-0000000000d3',:A,'Team','class_pack',0,'PHP',10,'hidden','active',null),
  ('f1520000-0000-0000-0000-0000000000d4',:A,'Founding','recurring',1000000,'PHP',null,'public','active','month');

select expect_true('a season is a draft unless told otherwise',
  (select column_default like '%draft%' from information_schema.columns
    where table_name = 'wrapped_seasons' and column_name = 'status'));
insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on, badge_plan_ids) values
  (:SA,:A,'Season Test', date '2024-11-04', date '2024-12-31', array['f1520000-0000-0000-0000-0000000000d4']::uuid[]),
  (:SB,:B,'Other Season', date '2024-11-04', date '2024-12-31', null);
select expect_text('the new season is a draft', (select status from wrapped_seasons where id = :SA), 'draft');

-- The classes. K0 is before the studio opened, K1 before the season.
select t_cls(0, '2024-09-20 10:00', 'f1520000-0000-0000-0000-0000000000c1', :C1);
select t_cls(1, '2024-10-15 10:00', 'f1520000-0000-0000-0000-0000000000c1', :C1);
select t_cls(2, '2024-11-04 07:00', 'f1520000-0000-0000-0000-0000000000c1', :C1);
select t_cls(3, '2024-11-06 18:00', 'f1520000-0000-0000-0000-0000000000c2', :C2, 3);
select t_cls(4, '2024-11-11 07:00', 'f1520000-0000-0000-0000-0000000000c2', :C1);
select t_cls(5, '2024-11-18 07:00', 'f1520000-0000-0000-0000-0000000000c3', :C1, 6, 60);
select t_cls(6, '2024-12-04 18:00', 'f1520000-0000-0000-0000-0000000000c3', :C2);
select t_cls(7, '2024-12-06 12:00', 'f1520000-0000-0000-0000-0000000000c4', :C3);
select t_cls(8, '2024-12-09 09:00', 'f1520000-0000-0000-0000-0000000000c1', :C2);
-- January: U1 Monday 07:00, U2 Wednesday 17:00, U3 Wednesday 08:00, U4 Monday 09:00 hidden.
select t_cls(11, '2025-01-06 07:00', 'f1520000-0000-0000-0000-0000000000c1', :C1);
select t_cls(12, '2025-01-08 17:00', 'f1520000-0000-0000-0000-0000000000c2', :C2);
select t_cls(13, '2025-01-08 08:00', 'f1520000-0000-0000-0000-0000000000c1', :C2);
select t_cls(14, '2025-01-06 09:00', 'f1520000-0000-0000-0000-0000000000c1', :C2, 6, 50, true);
-- K8 was Ana's; Ben covered it.
insert into cover_requests (studio_id, occurrence_id, instructor_id, status)
values (:A, t_k(8), :C1, 'approved');

select t_book(0, :M8, 'attended', 1);
select t_book(1, :M7, 'attended', 2);
select t_book(2, :M1, 'attended', 3);
select t_book(2, :M6, 'attended', 4);
select t_book(3, :M1, 'attended', 5);
select t_book(3, :M5, 'attended', 6);
select t_book(3, :M9, 'attended', 7);
select t_book(4, :M1, 'attended', 8);
select t_book(4, :M7, 'attended', 9);
select t_book(5, :M1, 'attended', 10, true);   -- still flagged provisional: counted
select t_book(5, :M2, 'attended', 11);
select t_book(5, :M4, 'attended', 12);         -- a test account
select t_book(5, :M3, 'no_show', 13);
select t_book(6, :M1, 'attended', 14);
select t_book(6, :M6, 'attended', 15);
select t_book(6, :M9, 'attended', 16);
select t_book(7, :M6, 'late_cancelled', 17);
select t_book(7, :M3, 'cancelled', 18);
select t_book(8, :M1, 'attended', 19);
select t_book(8, :M6, 'attended', 20);
select t_book(11, :M9, 'booked', 21);

insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, credits_remaining,
                         starts_on, expires_on, complimentary, created_at) values
  ('f1520000-0000-0000-0000-0000000f0001',:A,:M1,'f1520000-0000-0000-0000-0000000000d3','active',0,'PHP',4,
     date '2024-11-01', date '2099-12-31', true,  '2024-11-01 09:00+08'),
  ('f1520000-0000-0000-0000-0000000f0002',:A,:M1,'f1520000-0000-0000-0000-0000000000d1','active',900000,'PHP',5,
     date '2025-01-10', date '2099-12-31', false, '2025-01-10 09:00+08'),
  ('f1520000-0000-0000-0000-0000000f0003',:A,:M2,'f1520000-0000-0000-0000-0000000000d2','active',1200000,'PHP',null,
     date '2024-11-20', date '2099-12-31', false, '2024-11-20 09:00+08'),
  ('f1520000-0000-0000-0000-0000000f0004',:A,:M6,'f1520000-0000-0000-0000-0000000000d1','active',900000,'PHP',0,
     date '2024-10-30', date '2099-12-31', false, '2024-10-30 09:00+08'),
  ('f1520000-0000-0000-0000-0000000f0005',:A,:M7,'f1520000-0000-0000-0000-0000000000d4','cancelled',1000000,'PHP',null,
     date '2024-10-01', date '2024-10-31', false, '2024-10-01 09:00+08');

-- =============================================================================
-- 1. Who gets a Wrapped
-- =============================================================================
select expect_num('five members are eligible',
  (select count(*) from wrapped_member_rows_run(:A, :SA, :ASOF, :UPFROM)), 5);
select expect_true('only a no-show and a cancelled booking: none', t_m(:M3) is null);
select expect_true('a test account: none', t_m(:M4) is null);
select expect_true('a staff login: none', t_m(:M5) is null);
select expect_true('only a class before the studio opened: none', t_m(:M8) is null);
select expect_num('a late cancel is not a class', (t_m(:M6) ->> 'classes')::int, 3);
select expect_num('a class still flagged provisional counts', (t_m(:M1) ->> 'classes')::int, 6);
select expect_num('a class before the season is not in the season', (t_m(:M7) ->> 'classes')::int, 1);
select expect_num('a class after the cut-off is not counted',
  (t_m(:M1, '2024-11-12 00:00+08') ->> 'classes')::int, 3);
select expect_true('nobody is eligible before the first class',
  not exists (select 1 from wrapped_member_rows_run(:A, :SA, '2024-11-01 00:00+08', :UPFROM)));
select expect_true('another studio has nobody',
  not exists (select 1 from wrapped_member_rows_run(:B, :SB, :ASOF, :UPFROM)));
select expect_true('a season asked for under the wrong studio gives nothing',
  not exists (select 1 from wrapped_member_rows_run(:B, :SA, :ASOF, :UPFROM)));

-- =============================================================================
-- 2. Member figures and tie-breaks (Maxi)
-- =============================================================================
select expect_num('minutes use the real length of each class', (t_m(:M1) ->> 'minutes')::int, 310);
select expect_text('first class date', t_m(:M1) ->> 'first_class_date', '2024-11-04');
select expect_text('first class time', t_m(:M1) ->> 'first_class_time', '07:00');
select expect_text('first class type', t_m(:M1) ->> 'first_class_type', 'Flow');
select expect_text('first class coach', t_m(:M1) ->> 'first_class_coach', 'Ana');
select expect_text('favourite type: three tied, the most recent wins', t_m(:M1) ->> 'favourite_type', 'Flow');
select expect_num('favourite type count', (t_m(:M1) ->> 'favourite_type_count')::int, 2);
select expect_num('flames add the burn rate of each class', (t_m(:M1) ->> 'flames')::int, 18);
select expect_text('top coach: two tied, the most recent wins', t_m(:M1) ->> 'coach_1', 'Ben');
select expect_num('top coach count', (t_m(:M1) ->> 'coach_1_classes')::int, 3);
select expect_text('second coach', t_m(:M1) ->> 'coach_2', 'Ana');
select expect_true('no third coach when only two taught them', (t_m(:M1) ->> 'coach_3') is null);
select expect_text('most active weekday', t_m(:M1) ->> 'most_active_weekday', 'Monday');
select expect_num('most active hour', (t_m(:M1) ->> 'most_active_hour')::int, 7);
select expect_text('persona by time band', t_m(:M1) ->> 'persona', 'The Early Riser');
select expect_num('longest weekly streak', (t_m(:M1) ->> 'longest_weekly_streak')::int, 3);
select expect_true('streak alive the week after the last class',
  (t_m(:M1, '2024-12-20 00:00+08') ->> 'streak_alive')::boolean);
select expect_true('streak not alive two weeks on',
  not (t_m(:M1, '2024-12-31 00:00+08') ->> 'streak_alive')::boolean);
select expect_text('full version at 2 or more classes', t_m(:M1) ->> 'version', 'full');
select expect_num('top percent', (t_m(:M1) ->> 'top_percent')::int, 20);
select expect_num('eligible members counted once each', (t_m(:M1) ->> 'eligible_members')::int, 5);

-- Tia Reyes: 07:00, 18:00 and 09:00 once each.
select expect_text('persona: three bands tied, the most recent wins', t_m(:M6) ->> 'persona', 'The Morning Mover');
select expect_num('hour: three tied, the most recent wins', (t_m(:M6) ->> 'most_active_hour')::int, 9);
select expect_text('weekday', t_m(:M6) ->> 'most_active_weekday', 'Monday');
select expect_num('a gap of weeks breaks the streak', (t_m(:M6) ->> 'longest_weekly_streak')::int, 2);
select expect_text('a later hour is its own band', t_m(:M9) ->> 'persona', 'The After-Work Stretcher');
select expect_num('a class with no burn rate adds no flames, never null',
  (select coalesce(sum(burn), -1) from wrapped_attended_run(:A, :ASOF) where type_name = 'Power'), -1);
select expect_num('flames are a number for everyone',
  (select count(*) from wrapped_member_rows_run(:A, :SA, :ASOF, :UPFROM) where flames is null), 0);

-- Day One: by the first class ever, then by who booked first. Staff are out.
select expect_num('Day One 1: the first class ever, before the season', (t_m(:M7) ->> 'day_one_number')::int, 1);
select expect_num('Day One 2: same class, booked first', (t_m(:M1) ->> 'day_one_number')::int, 2);
select expect_num('Day One 3: same class, booked second', (t_m(:M6) ->> 'day_one_number')::int, 3);
select expect_num('Day One 4: the staff member ahead is not counted', (t_m(:M9) ->> 'day_one_number')::int, 4);
select expect_num('Day One 5', (t_m(:M2) ->> 'day_one_number')::int, 5);

-- The short version and Top X%.
select expect_text('exactly 1 class is the short version', t_m(:M2) ->> 'version', 'short');
select expect_text('2 classes is the full version', t_m(:M9) ->> 'version', 'full');
select expect_num('rank is shared by a tie', (t_m(:M2) ->> 'rank_in_studio')::int, (t_m(:M7) ->> 'rank_in_studio')::int);
select expect_num('top percent of the second', (t_m(:M6) ->> 'top_percent')::int, 40);
select expect_num('top percent of the third', (t_m(:M9) ->> 'top_percent')::int, 60);

-- Plans and the badge.
select expect_text('active paid plan with credits', t_m(:M1) ->> 'paid_plan_name', '10-Class Pack');
select expect_num('its credits', (t_m(:M1) ->> 'paid_plan_credits')::int, 5);
select expect_text('its end date', t_m(:M1) ->> 'paid_plan_ends', '2099-12-31');
select expect_true('a paid plan bought after the cut-off day is still read from today, by its dates',
  (t_m(:M1) ->> 'paid_plan_unlimited') = 'false');
select expect_true('unlimited reads as unlimited', (t_m(:M2) ->> 'paid_plan_unlimited')::boolean);
select expect_true('a paid plan with no credits left is not an active plan', (t_m(:M6) ->> 'paid_plan_name') is null);
select expect_true('no plan: none', (t_m(:M9) ->> 'paid_plan_name') is null);
select expect_true('held the badge plan once: badge', (t_m(:M7) ->> 'founding_badge')::boolean);
select expect_true('never held it: no badge', not (t_m(:M1) ->> 'founding_badge')::boolean);

-- The usual spot.
select expect_text('usual spot: the class at their weekday and hour', t_m(:M1) ->> 'spot_occurrence_id', t_k(11)::text);
select expect_true('and it is an exact match', (t_m(:M1) ->> 'spot_exact')::boolean);
select expect_text('its date', t_m(:M1) ->> 'spot_date', '2025-01-06');
select expect_text('its time', t_m(:M1) ->> 'spot_time', '07:00');
select expect_text('its coach', t_m(:M1) ->> 'spot_coach', 'Ana');
select expect_num('spaces left count the seat already booked', (t_m(:M1) ->> 'spot_spaces_left')::int, 5);
select expect_text('no class at their hour: the nearest that day', t_m(:M9) ->> 'spot_occurrence_id', t_k(12)::text);
select expect_true('and it is not an exact match', not (t_m(:M9) ->> 'spot_exact')::boolean);
select expect_text('a hidden class is never the usual spot', t_m(:M6) ->> 'spot_occurrence_id', t_k(11)::text);

-- =============================================================================
-- 3. Coach figures
-- =============================================================================
select expect_num('two coaches taught a class somebody checked in to',
  (select count(*) from wrapped_coach_rows_run(:A, :SA, :ASOF, :UPFROM)), 2);
select expect_true('a coach whose only class had nobody checked in: none', t_c(:C3) is null);
select expect_num('Ana: classes taught', (t_c(:C1) ->> 'classes_taught')::int, 3);
select expect_num('Ana: check-ins, the test account left out', (t_c(:C1) ->> 'checkins_total')::int, 6);
select expect_num('Ana: different members', (t_c(:C1) ->> 'unique_members')::int, 4);
select expect_num('Ana: minutes', (t_c(:C1) ->> 'minutes_taught')::int, 160);
select expect_text('Ana: first class', (t_c(:C1) ->> 'first_class_date') || ' ' || (t_c(:C1) ->> 'first_class_time'), '2024-11-04 07:00');
select expect_text('Ana: signature type, three tied, the most recent wins', t_c(:C1) ->> 'signature_type', 'Burn');
select expect_num('Ana: flames lit', (t_c(:C1) ->> 'flames_lit')::int, 18);
select expect_text('Ana: busiest weekday', t_c(:C1) ->> 'busiest_weekday', 'Monday');
select expect_num('Ana: busiest hour', (t_c(:C1) ->> 'busiest_hour')::int, 7);
select expect_text('Ana: persona', t_c(:C1) ->> 'persona', 'The Early Riser');
select expect_text('Ana: biggest class, tied, the most recent wins', t_c(:C1) ->> 'biggest_class_date', '2024-11-18');
select expect_num('Ana: biggest class size', (t_c(:C1) ->> 'biggest_class_size')::int, 2);
select expect_num('Ana: against the room', (t_c(:C1) ->> 'biggest_class_capacity')::int, 6);
select expect_text('Ana: one regular, first name only', t_c(:C1) ->> 'regular_1', 'Maxi');
select expect_num('Ana: the regular''s classes', (t_c(:C1) ->> 'regular_1_classes')::int, 3);
select expect_true('Ana: one class together is not a regular', (t_c(:C1) ->> 'regular_2') is null);
select expect_num('Ana: first-timers welcomed, a first class before the season left out',
  (t_c(:C1) ->> 'first_timers_welcomed')::int, 3);
select expect_num('Ana: came back', (t_c(:C1) ->> 'first_timers_returned')::int, 2);
select expect_num('Ana: bought a pack within 30 days after the first class (build 6c: a plan paid before it no longer counts); never later, never a free plan',
  (t_c(:C1) ->> 'first_timers_bought')::int, 1);
select expect_num('Ana: no covers', (t_c(:C1) ->> 'covers_taken')::int, 0);
select expect_num('Ana: weekly teaching streak', (t_c(:C1) ->> 'longest_weekly_streak')::int, 3);
select expect_text('Ana: next class', t_c(:C1) ->> 'next_occurrence_id', t_k(11)::text);
select expect_num('Ana: its booked count', (t_c(:C1) ->> 'next_class_booked')::int, 1);

select expect_num('Ben: a staff member''s check-in still fills a spot', (t_c(:C2) ->> 'checkins_total')::int, 8);
select expect_num('Ben: different members', (t_c(:C2) ->> 'unique_members')::int, 4);
select expect_num('Ben: the class he covered counts as a cover', (t_c(:C2) ->> 'covers_taken')::int, 1);
select expect_num('Ben: the covered class is his class', (t_c(:C2) ->> 'classes_taught')::int, 3);
select expect_text('Ben: signature type', t_c(:C2) ->> 'signature_type', 'Flow');
select expect_text('Ben: persona', t_c(:C2) ->> 'persona', 'The After-Work Stretcher');
select expect_text('Ben: biggest class', t_c(:C2) ->> 'biggest_class_date', '2024-12-04');
select expect_num('Ben: a class as full as its room', (t_c(:C2) ->> 'full_houses')::int, 1);
select expect_text('Ben: top regular', t_c(:C2) ->> 'regular_1', 'Maxi');
select expect_text('Ben: two regulars share a first name, so a last initial', t_c(:C2) ->> 'regular_2', 'Tia R.');
select expect_text('Ben: and the other', t_c(:C2) ->> 'regular_3', 'Tia C.');
select expect_num('Ben: first-timers welcomed', (t_c(:C2) ->> 'first_timers_welcomed')::int, 2);
select expect_num('Ben: came back', (t_c(:C2) ->> 'first_timers_returned')::int, 1);
select expect_num('Ben: bought', (t_c(:C2) ->> 'first_timers_bought')::int, 0);
select expect_num('Ben: streak broken by a gap', (t_c(:C2) ->> 'longest_weekly_streak')::int, 2);
select expect_text('Ben: next class is his earliest, even one hidden from members', t_c(:C2) ->> 'next_occurrence_id', t_k(14)::text);
select expect_true('no pay figure anywhere in a coach row',
  not exists (select 1 from jsonb_object_keys(t_c(:C2)) k where k ~ '(pay|rate|cents|peso|rank)'));

-- =============================================================================
-- 4. Draft: nothing for anybody but an owner or manager's preview
-- =============================================================================
select expect_true('draft: a member gets nothing', t_as(:M1, format('select my_wrapped(%L)::text', :A)) is null);
select expect_true('draft: a coach gets nothing', t_as(:UC1, format('select my_coach_wrapped(%L)::text', :A)) is null);
select expect_text('draft: the owner previews a member',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L) #>> %L', :SA, 'member', :M1, '{figures,classes}')), '6');
select expect_text('draft: the manager previews a coach',
  t_as(:M5, format('select wrapped_preview(%L, %L, %L) #>> %L', :SA, 'coach', :C2, '{figures,classes_taught}')), '3');
select expect_text('a coach cannot preview', t_as(:UC1, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('a member cannot preview', t_as(:M1, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('another studio''s owner cannot preview', t_as(:UOWNERB, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('somebody with no studio cannot preview', t_as(:UNOBODY, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('a season that does not exist is refused the same way',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L)::text', gen_random_uuid(), 'member', :M1)), 'ERR PT403');
select expect_text('a preview of neither kind is refused', t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'studio', :M1)), 'ERR PT400');
select expect_true('the owner cannot preview a member of another studio through their own season',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :OTH)) is null);

-- =============================================================================
-- 5. Published: each person reads their own and only their own
-- =============================================================================
-- Build 6: the coach version has its own state, published here beside the member one.
update wrapped_seasons set status = 'published', shown_until = date '2099-12-31', coach_published_at = now() where id = :SA;

select expect_text('a member reads their own', t_as(:M1, format('select my_wrapped(%L) #>> %L', :A, '{figures,member_id}')), (:M1)::text);
select expect_text('their version', t_as(:M1, format('select my_wrapped(%L) ->> %L', :A, 'version')), 'full');
select expect_text('their Top X%', t_as(:M1, format('select my_wrapped(%L) #>> %L', :A, '{figures,top_percent}')), '20');
select expect_text('Top X% shown at 50 or less', t_as(:M6, format('select my_wrapped(%L) #>> %L', :A, '{figures,top_percent}')), '40');
select expect_true('Top X% hidden above 50, even on the full version',
  t_as(:M9, format('select my_wrapped(%L) #>> %L', :A, '{figures,top_percent}')) is null);
select expect_text('and that member still has the full version', t_as(:M9, format('select my_wrapped(%L) ->> %L', :A, 'version')), 'full');
select expect_text('one class: the short version', t_as(:M2, format('select my_wrapped(%L) ->> %L', :A, 'version')), 'short');
select expect_true('one class: no Top X%', t_as(:M2, format('select my_wrapped(%L) #>> %L', :A, '{figures,top_percent}')) is null);
select expect_text('the anonymous total', t_as(:M2, format('select my_wrapped(%L) #>> %L', :A, '{totals,eligible_members}')), '5');
select expect_true('a card never carries the rank',
  t_as(:M1, format('select my_wrapped(%L)::text', :A)) not like '%rank_in_studio%');
select expect_true('a card never carries another member',
  t_as(:M1, format('select my_wrapped(%L)::text', :A)) not like '%' || (:M6)::text || '%'
  and t_as(:M1, format('select my_wrapped(%L)::text', :A)) not like '%Tia%');
select expect_true('not eligible: nothing', t_as(:M3, format('select my_wrapped(%L)::text', :A)) is null);
select expect_true('a test account: nothing', t_as(:M4, format('select my_wrapped(%L)::text', :A)) is null);
select expect_true('a staff login: nothing', t_as(:M5, format('select my_wrapped(%L)::text', :A)) is null);
select expect_true('a member of another studio: nothing', t_as(:OTH, format('select my_wrapped(%L)::text', :A)) is null);
select expect_true('a member asking about another studio: nothing', t_as(:M1, format('select my_wrapped(%L)::text', :B)) is null);
select expect_true('somebody with no studio: nothing', t_as(:UNOBODY, format('select my_wrapped(%L)::text', :A)) is null);

select expect_text('a coach reads their own', t_as(:UC1, format('select my_coach_wrapped(%L) #>> %L', :A, '{figures,instructor_id}')), (:C1)::text);
select expect_text('the other coach reads theirs', t_as(:UC2, format('select my_coach_wrapped(%L) #>> %L', :A, '{figures,regular_2}')), 'Tia R.');
select expect_true('a coach never reads another coach''s regulars',
  t_as(:UC1, format('select my_coach_wrapped(%L)::text', :A)) not like '%Tia%');
select expect_true('a coach with no checked-in class: nothing', t_as(:UC3, format('select my_coach_wrapped(%L)::text', :A)) is null);
select expect_true('a member is not a coach: nothing', t_as(:M1, format('select my_coach_wrapped(%L)::text', :A)) is null);
select expect_true('the owner is not a coach: nothing', t_as(:UOWNER, format('select my_coach_wrapped(%L)::text', :A)) is null);
select expect_true('a coach asking about another studio: nothing', t_as(:UC1, format('select my_coach_wrapped(%L)::text', :B)) is null);
select expect_true('a coach has no member Wrapped', t_as(:UC1, format('select my_wrapped(%L)::text', :A)) is null);

-- Paused, and past its last day.
update wrapped_seasons set status = 'paused', coach_paused_at = now() where id = :SA;
select expect_true('paused: a member gets nothing', t_as(:M1, format('select my_wrapped(%L)::text', :A)) is null);
select expect_true('paused: a coach gets nothing', t_as(:UC1, format('select my_coach_wrapped(%L)::text', :A)) is null);
update wrapped_seasons set status = 'published', shown_until = null, coach_paused_at = null where id = :SA;
select expect_true('a month after the season ended: nothing', t_as(:M1, format('select my_wrapped(%L)::text', :A)) is null);
update wrapped_seasons set shown_until = date '2099-12-31' where id = :SA;
select expect_true('shown again while its last day is ahead', t_as(:M1, format('select my_wrapped(%L)::text', :A)) is not null);

-- =============================================================================
-- 6. Grants, the table and the anon surface
-- =============================================================================
select expect_text('a member cannot run the calculation itself',
  t_as(:M1, format('select count(*)::text from wrapped_member_rows_run(%L, %L, now())', :A, :SA)), 'ERR 42501');
select expect_text('nor the coach one',
  t_as(:UC1, format('select count(*)::text from wrapped_coach_rows_run(%L, %L, now())', :A, :SA)), 'ERR 42501');
select expect_text('nor another member''s card',
  t_as(:M1, format('select wrapped_member_card_run(%L, %L, %L, now())::text', :A, :SA, :M6)), 'ERR 42501');
select expect_text('nor the check-in list',
  t_as(:M1, format('select count(*)::text from wrapped_attended_run(%L, now())', :A)), 'ERR 42501');
select expect_text('a member sees no season row', t_as(:M1, 'select count(*)::text from wrapped_seasons'), '0');
select expect_text('a coach sees no season row', t_as(:UC1, 'select count(*)::text from wrapped_seasons'), '0');
select expect_text('the owner sees their own season only', t_as(:UOWNER, 'select count(*)::text from wrapped_seasons'), '1');
select expect_text('nobody writes a season from the app',
  t_as(:UOWNER, format('update wrapped_seasons set status = %L where id = %L returning status', 'published', :SA)), 'ERR 42501');
select expect_true('anon cannot read or write seasons',
  not has_table_privilege('anon', 'wrapped_seasons', 'select')
  and not has_table_privilege('anon', 'wrapped_seasons', 'insert'));
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
-- Four since build 2 (migration 451, the staff picker list); eight since build 3
-- (migration 452: my_wrapped_home, my_wrapped_selling, my_wrapped_open, wrapped_preview_selling);
-- sixteen since build 4 (migration 453: the staff page, the settings and the extras).
select expect_num('signed-in people reach exactly twenty-four (seven more since build 6, one more in build 6b)',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')), 24);
do $$ begin
  begin
    update class_types set burn_rate = -1 where id = 'f1520000-0000-0000-0000-0000000000c1';
    raise exception 'WRONG  a burn rate below zero was accepted';
  exception when check_violation then
    raise notice 'PASS  a burn rate below zero is refused';
  end;
end $$;
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_test: all checks passed'; end $$;
