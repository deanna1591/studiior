-- Decision 143: every list of dated items comes back in start order, ties broken
-- by id. UUID space 1430. The larger id of each same-start pair is inserted FIRST,
-- so a missing tiebreak returns the pair the wrong way round.
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, actual;
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function t143_as(p_user uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false); end $$;

-- A list is right when it has the rows expected and reads in (start, id) order.
create or replace function t143_order(label text, arr jsonb, idk text, n int, ties int) returns void language plpgsql security definer set search_path = public as $$
declare v_got text; v_want text; v_n int; v_ties int;
begin
  select string_agg(e ->> idk, ',' order by i),
         string_agg(e ->> idk, ',' order by (select o.starts_at from class_occurrences o where o.id = coalesce(e ->> 'occurrence_id', e ->> 'occ_id', e ->> 'id')::uuid), (e ->> idk)::uuid),
         count(*)
    into v_got, v_want, v_n from jsonb_array_elements(arr) with ordinality x(e, i);
  select coalesce(sum(c - 1), 0) into v_ties from (
    select count(*) c from jsonb_array_elements(arr) e
      join class_occurrences o on o.id = coalesce(e ->> 'occurrence_id', e ->> 'occ_id', e ->> 'id')::uuid group by o.starts_at) z;
  if v_n < n then raise exception 'FAIL  %  expected at least % rows, got %', label, n, v_n; end if;
  if v_ties < ties then raise exception 'FAIL  %  expected at least % same-start rows, got %', label, ties, v_ties; end if;
  if v_got is distinct from v_want then raise exception 'FAIL  %  out of order: got %, want %', label, v_got, v_want; end if;
  raise notice 'PASS  %  (% rows, % at a shared start)', label, v_n, v_ties;
end $$;

\set S '''14300000-0000-0000-0000-000000000001'''
\set OWN '''14300000-0000-0000-0000-0000000000a1'''
\set UA '''14300000-0000-0000-0000-0000000000a2'''
\set UM '''14300000-0000-0000-0000-0000000000a5'''
\set IA '''14300000-0000-0000-0000-0000000001a2'''
\set IC '''14300000-0000-0000-0000-0000000001a3'''
\set IDD '''14300000-0000-0000-0000-0000000001a4'''
\set M '''14300000-0000-0000-0000-0000000002a5'''
\set CT '''14300000-0000-0000-0000-0000000000c1'''

insert into auth.users (id, email) values (:OWN,'t143-o@example.com'),(:UA,'t143-a@example.com'),
  ('14300000-0000-0000-0000-0000000000a3','t143-c@example.com'),('14300000-0000-0000-0000-0000000000a4','t143-d@example.com'),(:UM,'t143-m@example.com');
insert into profiles (id, email) select id, email from auth.users where id::text like '14300000%' on conflict do nothing;
insert into studios (id, name, slug, timezone, currency, status) values (:S,'Order','order143','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, time_format, assignment_confirmations, cover_auto_accept_enabled, flex_enabled,
                             flex_min_bookings, flex_deadline_mode, flex_deadline_hours, booking_window_days, cover_escalation_hours)
values (:S,'12h',true,true,true,2,'hours_before',2,60,200)
on conflict (studio_id) do update set time_format='12h', assignment_confirmations=true, cover_auto_accept_enabled=true,
  cover_escalation_hours=200, flex_enabled=true, flex_min_bookings=2, flex_deadline_mode='hours_before', flex_deadline_hours=2, booking_window_days=60;
insert into locations (id, studio_id, name, is_primary) values ('14300000-0000-0000-0000-0000000000d1',:S,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity)
  select ('14300000-0000-0000-0000-0000000000e' || n)::uuid, :S, '14300000-0000-0000-0000-0000000000d1', 'R' || n, 10 from generate_series(1,5) n;
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT,:S,'Reformer',50,10);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('14300000-0000-0000-0000-0000000003a1',:S,:OWN,'t143-o@example.com','owner','active'),
  ('14300000-0000-0000-0000-0000000003a2',:S,:UA,'t143-a@example.com','instructor','active'),
  ('14300000-0000-0000-0000-0000000003a3',:S,'14300000-0000-0000-0000-0000000000a3','t143-c@example.com','instructor','active'),
  ('14300000-0000-0000-0000-0000000003a4',:S,'14300000-0000-0000-0000-0000000000a4','t143-d@example.com','instructor','active');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:IA,:S,'Ana A','14300000-0000-0000-0000-0000000003a2'),(:IC,:S,'Cy C','14300000-0000-0000-0000-0000000003a3'),(:IDD,:S,'Di D','14300000-0000-0000-0000-0000000003a4');
insert into instructor_class_types (studio_id, instructor_id, class_type_id) select :S, i, :CT from unnest(array[:IA::uuid,:IC::uuid,:IDD::uuid]) i;
insert into instructor_availability (instructor_id, studio_id, day_of_week, starts_at_time, ends_at_time, approval_status)
  select :IA::uuid, :S::uuid, d, '00:00'::time, '23:59'::time, 'approved' from generate_series(0,6) d
  union all select i, :S::uuid, d, '05:00'::time, '06:00'::time, 'approved' from unnest(array[:IC::uuid,:IDD::uuid]) i, generate_series(0,6) d;
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values (:M,:S,:UM,'Mia','M','t143-m@example.com','active');
insert into creator_campaigns (id, studio_id, name, status) values ('14300000-0000-0000-0000-0000000000f1',:S,'Creators','open');
insert into creator_applicants (id, studio_id, campaign_id, member_id, name, email, instagram_handle, invited_at)
  values ('14300000-0000-0000-0000-0000000000f2',:S,'14300000-0000-0000-0000-0000000000f1',:M,'Mia M','t143-m@example.com','@mia143',now());

-- The day: three days from now, in the studio's zone, kept inside one month.
select case when extract(day from d + 1) = 1 then d + 1 else d end as dd
  from (select (now() at time zone 'Asia/Manila')::date + 3 as d) x \gset
create or replace function t143_at(d date, t time) returns timestamptz language sql as $$ select (d + t) at time zone 'Asia/Manila' $$;

create or replace function t143_class(p_id text, p_at timestamptz, p_room int, p_coach uuid, p_staffing text, p_status text default 'scheduled', p_creator boolean default false)
returns void language sql as $$
  insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, staffing, name, capacity,
      booked_count, starts_at, ends_at, status, cancellation_cause, flex, hidden_from_members, creator_campaign_id, assignment_requested_at)
  values (('14300000-0000-0000-0000-00000000' || p_id)::uuid, '14300000-0000-0000-0000-000000000001', '14300000-0000-0000-0000-0000000000d1',
      '14300000-0000-0000-0000-0000000000c1', ('14300000-0000-0000-0000-0000000000e' || p_room)::uuid, p_coach, p_staffing::staffing_state, 'Reformer', 10,
      0, p_at, p_at + interval '50 min', p_status::occurrence_status,
      (case when p_status = 'cancelled' then 'unmet_minimum' end)::cancellation_cause, not p_creator, p_creator,
      case when p_creator then '14300000-0000-0000-0000-0000000000f1'::uuid end,
      case when p_coach is not null then now() end) $$;

-- Coach Ana, scrambled: 1 PM, 10:30 PM, 10 AM, 8 PM, 9 AM, and a cancelled class
-- at 1 PM whose id is smaller but which is inserted later.
select t143_class('1005', t143_at(:'dd','13:00'), 1, :IA, 'assigned');
select t143_class('1003', t143_at(:'dd','22:30'), 1, :IA, 'assigned');
select t143_class('1004', t143_at(:'dd','10:00'), 1, :IA, 'assigned');
select t143_class('1002', t143_at(:'dd','20:00'), 1, :IA, 'assigned');
select t143_class('1006', t143_at(:'dd','09:00'), 1, :IA, 'assigned');
select t143_class('1001', t143_at(:'dd','13:00'), 2, :IA, 'assigned', 'cancelled');
-- Cy and Di at the same start, both outside their hours.
select t143_class('2002', t143_at(:'dd','13:00'), 3, :IC, 'assigned');
select t143_class('2001', t143_at(:'dd','13:00'), 4, :IDD, 'assigned');
select t143_class('2003', t143_at(:'dd','10:00'), 3, :IC, 'assigned');
-- Two more at 6:30 PM, when Ana is free to cover.
select t143_class('2005', t143_at(:'dd','18:30'), 3, :IC, 'assigned');
select t143_class('2004', t143_at(:'dd','18:30'), 4, :IDD, 'assigned');
-- Open classes, two at 11 AM.
select t143_class('3004', t143_at(:'dd','15:00'), 3, null, 'open');
select t143_class('3003', t143_at(:'dd','11:00'), 4, null, 'open');
select t143_class('3002', t143_at(:'dd','11:00'), 3, null, 'open');
select t143_class('3001', t143_at(:'dd','08:00'), 3, null, 'open');
-- Creator sessions, two at 5 PM.
select t143_class('4003', t143_at(:'dd','17:00'), 4, :IC, 'assigned', 'scheduled', true);
select t143_class('4002', t143_at(:'dd','17:00'), 5, :IDD, 'assigned', 'scheduled', true);
select t143_class('4001', t143_at(:'dd','12:00'), 5, :IDD, 'assigned', 'scheduled', true);
-- Yesterday, for the 30 day occupancy list.
select t143_class('5002', t143_at(:'dd' ::date - 4,'10:00'), 1, :IA, 'assigned');
select t143_class('5001', t143_at(:'dd' ::date - 4,'10:00'), 2, :IC, 'assigned');
insert into shift_applications (studio_id, occurrence_id, instructor_id, status)
  select :S, ('14300000-0000-0000-0000-00000000' || x)::uuid, :IA, 'pending' from unnest(array['3004','3003','3002','3001']) x;
insert into cover_requests (studio_id, occurrence_id, instructor_id, status, reason)
  values (:S,'14300000-0000-0000-0000-000000002002',:IC,'pending','away'),
         (:S,'14300000-0000-0000-0000-000000002001',:IDD,'pending','away'),
         (:S,'14300000-0000-0000-0000-000000002003',:IC,'pending','away'),
         (:S,'14300000-0000-0000-0000-000000002005',:IC,'pending','away'),
         (:S,'14300000-0000-0000-0000-000000002004',:IDD,'pending','away');
insert into cover_requests (studio_id, occurrence_id, instructor_id, asked_instructor_id, status, reason)
  values (:S,'14300000-0000-0000-0000-000000004003',:IC,:IA,'pending','away'),
         (:S,'14300000-0000-0000-0000-000000004002',:IDD,:IA,'pending','away');

-- ---- Coach lists, read as Ana ------------------------------------------------
select t143_as(:UA);
select t143_order('My schedule (instructor_week)', instructor_week(:IA::uuid, :'dd'::date, :'dd'::date) -> 'classes', 'occurrence_id', 6, 1);
select expect_text('My schedule: 10 AM comes before 1 PM, in the 12 hour clock',
  (select string_agg(e ->> 'local_start', ', ' order by i)
     from jsonb_array_elements(instructor_week(:IA::uuid, :'dd'::date, :'dd'::date) -> 'classes') with ordinality x(e, i)),
  '9:00 AM, 10:00 AM, 1:00 PM, 1:00 PM, 8:00 PM, 10:30 PM');
select expect_text('My schedule: the 10:30 PM class stays on its Manila day',
  (select e ->> 'local_date' from jsonb_array_elements(instructor_week(:IA::uuid, :'dd'::date, :'dd'::date) -> 'classes') e
    where e ->> 'local_start' = '10:30 PM'), :'dd');
select expect_text('My schedule: 5 reads, 1 order',
  (select count(distinct md5((instructor_week(:IA::uuid, :'dd'::date, :'dd'::date) -> 'classes')::text))::text from generate_series(1,5)), '1');
select t143_order('Staff screen of a coach''s week', instructor_week(:IA::uuid, studio_week_start(:S, :'dd'::date)) -> 'classes', 'occurrence_id', 5, 0);
select t143_order('Pending claims', instructor_pending_claims(:IA), 'occurrence_id', 4, 1);
select t143_order('Classes to confirm', (select jsonb_agg(to_jsonb(r) order by n) from (select row_number() over () n, f.* from instructor_assignment_requests(:IA) f) r), 'occurrence_id', 5, 0);
select t143_order('Open classes', instructor_open_classes(:IA) -> 'classes', 'occurrence_id', 4, 1);
select t143_order('Covers asked of this coach', instructor_open_classes(:IA) -> 'directed_covers', 'request_id', 2, 1);
select t143_order('Open classes calendar', instructor_claimable(:IA, :'dd'::date) -> 'classes', 'id', 4, 1);
select t143_order('Classes during time off', (select jsonb_agg(to_jsonb(r) order by n) from (select row_number() over () n, f.* from instructor_time_off_classes(:'dd'::date, :'dd'::date) f) r), 'occurrence_id', 5, 0);
select t143_order('My month', my_month_roster(:IA, date_trunc('month', :'dd'::date)::date) -> 'classes', 'occurrence_id', 5, 0);
select t143_order('Covers on Home', cover_available_to(:IA) -> 'classes', 'id', 2, 1);

-- ---- Staff lists, read as the owner ------------------------------------------
select t143_as(:OWN);
select t143_order('Schedule day and week', (select jsonb_agg(to_jsonb(r) order by n) from (select row_number() over () n, f.* from schedule_range(:S, :'dd'::date, :'dd'::date) f) r), 'occ_id', 16, 5);
select expect_text('Schedule: the 10:30 PM class stays on its Manila day',
  (select count(*)::text from schedule_range(:S, :'dd'::date, :'dd'::date) f where f.start_minutes = 1350 and f.local_date = :'dd'::date), '1');
select t143_order('Dashboard, the day''s classes', coalesce(dashboard_today_classes(:S, :'dd'::date) -> 'classes', dashboard_today_classes(:S, :'dd'::date)), 'occurrence_id', 15, 4);
select t143_order('Occupancy, last 30 days', (select jsonb_agg(to_jsonb(r) order by n) from (select row_number() over () n, f.* from dashboard_occupancy_30d(:S) f) r), 'occurrence_id', 2, 1);
select t143_order('Flex pending', (select jsonb_agg(to_jsonb(r) order by n) from (select row_number() over () n, f.* from flex_pending(:S) f) r), 'occ_id', 10, 3);
select t143_order('Availability conflicts', availability_conflicts(:S) -> 'conflicts', 'occurrence_id', 4, 1);
select t143_order('Demand, the classes behind a slot', demand_slot_classes('14300000-0000-0000-0000-000000001005') -> 'classes', 'occurrence_id', 1, 0);

-- ---- Member lists, read as Mia -----------------------------------------------
select t143_as(:UM);
set role authenticated;
select t143_order('Member Book', member_book_list(:S, :M, t143_at(:'dd','00:00'), t143_at(:'dd'::date + 1,'00:00'),
    t143_at(:'dd','00:00'), t143_at(:'dd'::date + 1,'00:00'), :'dd'::date, :'dd'::date) -> 'occurrences', 'id', 5, 1);
select t143_order('Creator sessions', creator_home(:S) -> 'campaigns' -> 0 -> 'sessions', 'id', 3, 1);
reset role;

-- ---- The public schedule: read only here, its start order is unchanged --------
select expect_text('Public schedule reads in start order',
  (select (array_agg(e ->> 'starts_at' order by i) = array_agg(e ->> 'starts_at' order by (e ->> 'starts_at')::timestamptz))::text
     from jsonb_array_elements(public_schedule('order143', 14) -> 'classes') with ordinality x(e, i)), 'true');

-- ---- Nothing else moved --------------------------------------------------------
select expect_text('anon surface EXACTLY SIXTEEN',
  (select count(*)::text from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname not like 't143%' and p.proname not like 'expect%' and has_function_privilege('anon', p.oid, 'execute')), '16');
