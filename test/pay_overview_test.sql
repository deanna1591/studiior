-- =============================================================================
-- Decision 146 — Pay totals and owner pay dashboard. UUID space c146.
--
-- A Manila studio on 20 June 2026, 12:00 local. The totals are the sum of the
-- pay lines; months are Manila months; the breakdown adds up to the total; the
-- projection counts only classes still scheduled this month; an empty month is
-- 0; only an owner or a manager may read any of it, and reading writes nothing.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual numeric, want numeric)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual,'null'); end if;
end $$;
create or replace function t_as(uid text, sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', uid, true); set local role authenticated;
  begin execute sql into r; return coalesce(r,'null'); exception when others then return 'ERR:'||sqlstate; end;
end $$;
revoke all on function t_as(text, text) from public, anon, authenticated;

insert into auth.users (id) values ('c1460000-0000-0000-0000-0000000000a1'), ('c1460000-0000-0000-0000-0000000000a2'), ('c1460000-0000-0000-0000-0000000000a3'), ('c1460000-0000-0000-0000-0000000000a4'), ('c1460000-0000-0000-0000-0000000000a5'), ('c1460000-0000-0000-0000-0000000000a6');
insert into profiles (id, email) select id, id::text||'@example.com' from auth.users where id::text like 'c1460000%';
insert into studios (id, name, slug, timezone, currency, status) values ('c1460000-0000-0000-0000-000000000001','Pay 146','c146-a','Asia/Manila','PHP','active'), ('c1460000-0000-0000-0000-000000000002','Other 146','c146-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, guarantees_enabled, flex_enabled, core_unmet_pay_cents, pay_period_mode) values ('c1460000-0000-0000-0000-000000000001', true, true, 40000, 'semimonthly'), ('c1460000-0000-0000-0000-000000000002', true, true, 40000, 'semimonthly');
insert into locations (id, studio_id, name, is_primary) values ('c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000001','Main',true);
insert into studio_staff (studio_id, user_id, email, role) values ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000a1','c146-a1@example.com','owner'), ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000a2','c146-a2@example.com','manager'), ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000a3','c146-a3@example.com','front_desk'), ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000a4','c146-a4@example.com','instructor'), ('c1460000-0000-0000-0000-000000000002','c1460000-0000-0000-0000-0000000000a6','c146-a6@example.com','owner');
insert into instructors (id, studio_id, display_name, status) values ('c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-000000000001','Ana','active'), ('c1460000-0000-0000-0000-0000000000d2','c1460000-0000-0000-0000-000000000001','Ben','active'), ('c1460000-0000-0000-0000-0000000000d3','c1460000-0000-0000-0000-000000000001','Cy NoRate','active');
insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, base_rate_cents, per_head_rate_cents, per_head_threshold, full_house_total_cents) values ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','2026-01-01','PHP',90000,7500,2,140000), ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d2','2026-01-01','PHP',90000,7500,2,140000);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values ('c1460000-0000-0000-0000-000000000cc1','c1460000-0000-0000-0000-000000000001','Reformer',50,6);
insert into private_session_types (id, studio_id, name, price_cents, people, duration_min, coach_pay_cents) values ('c1460000-0000-0000-0000-0000000000f1','c1460000-0000-0000-0000-000000000001','Private',300000,1,50,100000);
insert into rooms (id, studio_id, location_id, name, capacity) select ('c1460000-0000-0000-0000-000000000e'||lpad(n::text,2,'0'))::uuid, 'c1460000-0000-0000-0000-000000000001', 'c1460000-0000-0000-0000-00000000000a', 'R'||n, 6 from generate_series(1,30) n;
insert into pay_periods (id, studio_id, starts_on, ends_on) values ('c1460000-0000-0000-0000-00000000009a','c1460000-0000-0000-0000-000000000001','2026-05-16','2026-05-31'), ('c1460000-0000-0000-0000-00000000009b','c1460000-0000-0000-0000-000000000001','2026-06-01','2026-06-15'), ('c1460000-0000-0000-0000-00000000009c','c1460000-0000-0000-0000-000000000001','2026-06-16','2026-06-30'), ('c1460000-0000-0000-0000-00000000009d','c1460000-0000-0000-0000-000000000001','2025-12-16','2025-12-31');

-- The classes are put in with the pay trigger standing aside; the lines are written below by hand.
select set_config('studiior.pay_resolve','1',false);
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, staffing, name, starts_at, ends_at, capacity, booked_count, booked_at_cutoff, status, cancellation_cause, guarantee_tier, is_private, private_type_id, hidden_from_members) values
  ('c1460000-0000-0000-0000-000000000c01','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e01')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','Ran',timestamp '2026-06-10 09:00' at time zone 'Asia/Manila',timestamp '2026-06-10 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,2,2,'scheduled',null,'always',false,null,false),
  ('c1460000-0000-0000-0000-000000000c02','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e02')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','Core did not run',timestamp '2026-06-11 09:00' at time zone 'Asia/Manila',timestamp '2026-06-11 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,0,0,'cancelled','unmet_minimum','core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c03','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e03')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','Ran empty',timestamp '2026-06-12 09:00' at time zone 'Asia/Manila',timestamp '2026-06-12 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,0,0,'scheduled',null,'always',false,null,false),
  ('c1460000-0000-0000-0000-000000000c04','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e04')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','Private',timestamp '2026-06-13 09:00' at time zone 'Asia/Manila',timestamp '2026-06-13 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,1,1,'scheduled',null,'always',true,'c1460000-0000-0000-0000-0000000000f1',true),
  ('c1460000-0000-0000-0000-000000000c05','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e05')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','Cancelled but paid',timestamp '2026-06-14 09:00' at time zone 'Asia/Manila',timestamp '2026-06-14 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,0,0,'cancelled','studio_fault','core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c06','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e06')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','Flex did not run',timestamp '2026-06-15 09:00' at time zone 'Asia/Manila',timestamp '2026-06-15 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,0,0,'cancelled','unmet_minimum','flex',false,null,false),
  ('c1460000-0000-0000-0000-000000000c07','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e07')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','Last of May',timestamp '2026-05-31 23:30' at time zone 'Asia/Manila',timestamp '2026-05-31 23:30' at time zone 'Asia/Manila' + interval '50 minutes',6,3,3,'scheduled',null,'always',false,null,false),
  ('c1460000-0000-0000-0000-000000000c08','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e08')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','First of June',timestamp '2026-06-01 00:30' at time zone 'Asia/Manila',timestamp '2026-06-01 00:30' at time zone 'Asia/Manila' + interval '50 minutes',6,2,2,'scheduled',null,'always',false,null,false),
  ('c1460000-0000-0000-0000-000000000c09','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e09')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','Too old',timestamp '2025-12-31 23:00' at time zone 'Asia/Manila',timestamp '2025-12-31 23:00' at time zone 'Asia/Manila' + interval '50 minutes',6,2,2,'scheduled',null,'always',false,null,false),
  ('c1460000-0000-0000-0000-000000000c11','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e10')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','Three booked',timestamp '2026-06-25 09:00' at time zone 'Asia/Manila',timestamp '2026-06-25 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,3,3,'scheduled',null,'core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c12','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e11')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','Empty core',timestamp '2026-06-26 09:00' at time zone 'Asia/Manila',timestamp '2026-06-26 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,0,0,'scheduled',null,'core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c13','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e12')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','Empty flex',timestamp '2026-06-27 09:00' at time zone 'Asia/Manila',timestamp '2026-06-27 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,0,0,'scheduled',null,'flex',false,null,false),
  ('c1460000-0000-0000-0000-000000000c14','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e13')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','Cancelled',timestamp '2026-06-28 09:00' at time zone 'Asia/Manila',timestamp '2026-06-28 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,2,2,'cancelled','studio_fault','core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c15','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e14')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','Last of June',timestamp '2026-06-30 23:30' at time zone 'Asia/Manila',timestamp '2026-06-30 23:30' at time zone 'Asia/Manila' + interval '50 minutes',6,1,1,'scheduled',null,'core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c16','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e15')::uuid,'c1460000-0000-0000-0000-0000000000d2','assigned','July',timestamp '2026-07-01 00:30' at time zone 'Asia/Manila',timestamp '2026-07-01 00:30' at time zone 'Asia/Manila' + interval '50 minutes',6,6,6,'scheduled',null,'core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c17','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e16')::uuid,null,'open','No coach',timestamp '2026-06-29 09:00' at time zone 'Asia/Manila',timestamp '2026-06-29 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,0,0,'scheduled',null,'core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c18','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e17')::uuid,'c1460000-0000-0000-0000-0000000000d3','assigned','No rate',timestamp '2026-06-29 11:00' at time zone 'Asia/Manila',timestamp '2026-06-29 11:00' at time zone 'Asia/Manila' + interval '50 minutes',6,2,2,'scheduled',null,'core',false,null,false),
  ('c1460000-0000-0000-0000-000000000c19','c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-00000000000a','c1460000-0000-0000-0000-000000000cc1',('c1460000-0000-0000-0000-000000000e18')::uuid,'c1460000-0000-0000-0000-0000000000d1','assigned','Already has a line',timestamp '2026-06-24 09:00' at time zone 'Asia/Manila',timestamp '2026-06-24 09:00' at time zone 'Asia/Manila' + interval '50 minutes',6,2,2,'scheduled',null,'core',false,null,false);
insert into instructor_pay_records (studio_id, instructor_id, period_id, type, occurrence_id, amount_cents, currency, basis, created_at, source_id, note) values
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-00000000009b','class','c1460000-0000-0000-0000-000000000c01',90000,'PHP','{"kind":"group","holding_fee":false}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-00000000009b','class','c1460000-0000-0000-0000-000000000c02',40000,'PHP','{"kind":"group","outcome":"not_running","tier":"core"}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d2','c1460000-0000-0000-0000-00000000009b','class','c1460000-0000-0000-0000-000000000c03',40000,'PHP','{"kind":"group","holding_fee":true}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d2','c1460000-0000-0000-0000-00000000009b','class','c1460000-0000-0000-0000-000000000c04',100000,'PHP','{"kind":"private","private":true}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d2','c1460000-0000-0000-0000-00000000009b','class','c1460000-0000-0000-0000-000000000c05',90000,'PHP','{"kind":"group","outcome":"cancelled"}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-00000000009b','class','c1460000-0000-0000-0000-000000000c06',0,'PHP','{"kind":"group","outcome":"not_running","tier":"flex"}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-00000000009a','class','c1460000-0000-0000-0000-000000000c07',97500,'PHP','{"kind":"group","holding_fee":false}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-00000000009b','class','c1460000-0000-0000-0000-000000000c08',90000,'PHP','{"kind":"group","holding_fee":false}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d2','c1460000-0000-0000-0000-00000000009d','class','c1460000-0000-0000-0000-000000000c09',90000,'PHP','{"kind":"group","holding_fee":false}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-00000000009c','class','c1460000-0000-0000-0000-000000000c19',90000,'PHP','{"kind":"group","holding_fee":false}','2026-06-18 00:00+00',null,null),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d1','c1460000-0000-0000-0000-00000000009b','conversion',null,50000,'PHP','{"member_name":"M"}',timestamp '2026-06-09 12:00' at time zone 'Asia/Manila',gen_random_uuid(),'By hand'),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000d2','c1460000-0000-0000-0000-00000000009b','adjustment',null,-10000,'PHP','{}',timestamp '2026-06-12 12:00' at time zone 'Asia/Manila',gen_random_uuid(),'By hand');
select set_config('studiior.pay_resolve','',false);

-- Money taken: in June two things that count and one that does not; one
-- payment at 00:30 on 1 June Manila, which is still 31 May in UTC; one at 23:30 on 31 May.
insert into members (id, studio_id, first_name, last_name, email, status) values ('c1460000-0000-0000-0000-0000000000b1','c1460000-0000-0000-0000-000000000001','M','One','c146-m1@example.com','active');
insert into payments (studio_id, member_id, amount_cents, currency, status, kind, paid_at) values
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000b1',600000,'PHP','succeeded','reservation_fee', timestamp '2026-06-05 10:00' at time zone 'Asia/Manila'),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000b1',200000,'PHP','succeeded','private', timestamp '2026-06-01 00:30' at time zone 'Asia/Manila'),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000b1',195000,'PHP','succeeded','reservation_fee', timestamp '2026-05-31 23:30' at time zone 'Asia/Manila'),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000b1',777700,'PHP','succeeded',null, timestamp '2026-06-06 10:00' at time zone 'Asia/Manila'),
  ('c1460000-0000-0000-0000-000000000001','c1460000-0000-0000-0000-0000000000b1',888800,'PHP','failed','reservation_fee', timestamp '2026-06-06 10:00' at time zone 'Asia/Manila');

select md5(string_agg(r::text, '|' order by r.id)) as lines_before from instructor_pay_records r where studio_id = 'c1460000-0000-0000-0000-000000000001' \gset
select md5(string_agg(p::text, '|' order by p.id)) as periods_before from pay_periods p where studio_id = 'c1460000-0000-0000-0000-000000000001' \gset
create temp table o as select pay_overview_run('c1460000-0000-0000-0000-000000000001', timestamp '2026-06-20 12:00' at time zone 'Asia/Manila') as j;
create temp table mo as select e from o, jsonb_array_elements(j -> 'months') e;

-- 1. Months, in Manila time
select expect_num('six months are shown', (select count(*) from mo), 6);
select expect_text('the first is January', (select min(e ->> 'month') from mo), '2026-01-01');
select expect_text('the last is June', (select max(e ->> 'month') from mo), '2026-06-01');
select expect_num('June is the sum of its lines', (select (e ->> 'total_cents')::int from mo where e ->> 'month' = '2026-06-01'), 580000);
select expect_num('May holds the class at 23:30 on the 31st', (select (e ->> 'total_cents')::int from mo where e ->> 'month' = '2026-05-01'), 97500);
select expect_num('an empty month is 0', (select (e ->> 'total_cents')::int from mo where e ->> 'month' = '2026-03-01'), 0);
select expect_num('an empty month has 0 classes', (select (e ->> 'paid_classes')::int from mo where e ->> 'month' = '2026-03-01'), 0);
select expect_text('an empty month has no average', (select e ->> 'average_cents' from mo where e ->> 'month' = '2026-03-01'), null);
select expect_num('December 2025 is outside the six months', (select sum((e ->> 'total_cents')::int) from mo), 677500);

-- 2. What it went on
select expect_num('classes that ran', (select (e ->> 'ran_cents')::int from mo where e ->> 'month' = '2026-06-01'), 270000);
select expect_num('holding fees: a core class that did not run and one that ran empty', (select (e ->> 'holding_cents')::int from mo where e ->> 'month' = '2026-06-01'), 80000);
select expect_num('private sessions', (select (e ->> 'private_cents')::int from mo where e ->> 'month' = '2026-06-01'), 100000);
select expect_num('other: a bonus, an adjustment and a cancelled class that was paid', (select (e ->> 'other_cents')::int from mo where e ->> 'month' = '2026-06-01'), 130000);
select expect_num('the parts add up to the total in every month',
  (select count(*) from mo where (e ->> 'ran_cents')::int + (e ->> 'holding_cents')::int + (e ->> 'private_cents')::int + (e ->> 'other_cents')::int = (e ->> 'total_cents')::int), 6);
select expect_num('paid classes leave out the 0 line, the bonus and the adjustment', (select (e ->> 'paid_classes')::int from mo where e ->> 'month' = '2026-06-01'), 7);
select expect_num('the average is paid classes only', (select (e ->> 'average_cents')::int from mo where e ->> 'month' = '2026-06-01'), 77143);

-- 3. By coach
select expect_num('the coaches of a month add up to it',
  (select sum((e ->> 'total_cents')::int) from o, jsonb_array_elements(j -> 'rows') e where e ->> 'month' = '2026-06-01'), 580000);
select expect_num('Ana in June', (select (e ->> 'total_cents')::int from o, jsonb_array_elements(j -> 'rows') e where e ->> 'month' = '2026-06-01' and e ->> 'name' = 'Ana'), 360000);
select expect_num('Ana average leaves her bonus out', (select (e ->> 'average_cents')::int from o, jsonb_array_elements(j -> 'rows') e where e ->> 'month' = '2026-06-01' and e ->> 'name' = 'Ana'), 77500);
select expect_num('a coach with no pay has no row', (select count(*) from o, jsonb_array_elements(j -> 'rows') e where e ->> 'name' = 'Cy NoRate'), 0);

-- 4. The projection: still scheduled, this month, no line yet
select expect_num('six classes are still to come in June', (select (j #>> '{projection,classes}')::int from o), 6);
select expect_num('three of them pay as they stand', (select (j #>> '{projection,expected_paid}')::int from o), 3);
select expect_num('three booked 975, an empty core class 400, an empty flex class 0, one booked 900', (select (j #>> '{projection,remaining_cents}')::int from o), 227500);
select expect_num('projected is so far plus expected', (select (j #>> '{projection,projected_cents}')::int from o), 807500);
select expect_num('one has no coach', (select (j #>> '{projection,no_coach}')::int from o), 1);
select expect_num('one has no rate', (select (j #>> '{projection,no_rate}')::int from o), 1);
select expect_num('on 1 July June is last month and the July class is the projection',
  (select (pay_overview_run('c1460000-0000-0000-0000-000000000001', timestamp '2026-07-01 00:10' at time zone 'Asia/Manila') #>> '{projection,remaining_cents}')::int), 140000);

-- 5. Share of class income
select expect_num('June class income leaves out money that is not for classes', (select (j #>> '{share,0,income_cents}')::int from o), 800000);
select expect_num('June pay is 72.5 percent of it', (select (j #>> '{share,0,pct}')::numeric from o), 72.5);
select expect_num('May class income is the 23:30 payment', (select (j #>> '{share,1,income_cents}')::int from o), 195000);
select expect_num('May pay is 50 percent', (select (j #>> '{share,1,pct}')::numeric from o), 50.0);
select expect_num('the listed income adds up', (select sum((e ->> 'cents')::int) from o, jsonb_array_elements(j #> '{share,0,sources}') e), 800000);

-- 6. A studio with nothing in it
select expect_num('an empty studio: six months of 0', (select sum((e ->> 'total_cents')::int) from jsonb_array_elements(pay_overview_run('c1460000-0000-0000-0000-000000000002') -> 'months') e), 0);
select expect_text('an empty studio: no share, not an error', (select pay_overview_run('c1460000-0000-0000-0000-000000000002') #>> '{share,0,pct}'), null);
select expect_num('an empty studio: projected 0', (select (pay_overview_run('c1460000-0000-0000-0000-000000000002') #>> '{projection,projected_cents}')::int), 0);

-- 7. One pay period
create temp table pt as select t_as('c1460000-0000-0000-0000-0000000000a1', $$ select pay_period_totals('c1460000-0000-0000-0000-00000000009b') $$)::jsonb as j;
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_num('the period total is the sum of its lines', (select (j ->> 'total_cents')::numeric from pt), (select sum(amount_cents) from instructor_pay_records where period_id = 'c1460000-0000-0000-0000-00000000009b'));
select expect_num('paid classes in the period', (select (j ->> 'paid_classes')::int from pt), 6);
select expect_num('average per class in the period', (select (j ->> 'average_cents')::int from pt), 75000);
select expect_num('each coach total is the sum of their lines',
  (select count(*) from pt, jsonb_array_elements(j -> 'coaches') c where (c ->> 'total_cents')::bigint = (select sum(amount_cents) from instructor_pay_records r where r.period_id = 'c1460000-0000-0000-0000-00000000009b' and r.instructor_id = (c ->> 'instructor_id')::uuid)), 2);
select expect_num('Ana taught two', (select (c ->> 'taught')::int from pt, jsonb_array_elements(j -> 'coaches') c where c ->> 'instructor_id' = 'c1460000-0000-0000-0000-0000000000d1'), 2);
select expect_num('Ana has one holding fee', (select (c ->> 'holding')::int from pt, jsonb_array_elements(j -> 'coaches') c where c ->> 'instructor_id' = 'c1460000-0000-0000-0000-0000000000d1'), 1);
select expect_num('Ben taught the private', (select (c ->> 'taught')::int from pt, jsonb_array_elements(j -> 'coaches') c where c ->> 'instructor_id' = 'c1460000-0000-0000-0000-0000000000d2'), 1);

-- 8. Who may read it
select expect_text('the owner: overview', t_as('c1460000-0000-0000-0000-0000000000a1', $$ select pay_overview('c1460000-0000-0000-0000-000000000001') ->> 'currency' $$), 'PHP');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('the owner: period totals', t_as('c1460000-0000-0000-0000-0000000000a1', $$ select pay_period_totals('c1460000-0000-0000-0000-00000000009b') ->> 'currency' $$), 'PHP');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('a manager: overview', t_as('c1460000-0000-0000-0000-0000000000a2', $$ select pay_overview('c1460000-0000-0000-0000-000000000001') ->> 'currency' $$), 'PHP');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('a manager: period totals', t_as('c1460000-0000-0000-0000-0000000000a2', $$ select pay_period_totals('c1460000-0000-0000-0000-00000000009b') ->> 'currency' $$), 'PHP');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('front desk: overview', t_as('c1460000-0000-0000-0000-0000000000a3', $$ select pay_overview('c1460000-0000-0000-0000-000000000001') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('front desk: period totals', t_as('c1460000-0000-0000-0000-0000000000a3', $$ select pay_period_totals('c1460000-0000-0000-0000-00000000009b') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('an instructor: overview', t_as('c1460000-0000-0000-0000-0000000000a4', $$ select pay_overview('c1460000-0000-0000-0000-000000000001') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('an instructor: period totals', t_as('c1460000-0000-0000-0000-0000000000a4', $$ select pay_period_totals('c1460000-0000-0000-0000-00000000009b') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('somebody with no role here: overview', t_as('c1460000-0000-0000-0000-0000000000a5', $$ select pay_overview('c1460000-0000-0000-0000-000000000001') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('somebody with no role here: period totals', t_as('c1460000-0000-0000-0000-0000000000a5', $$ select pay_period_totals('c1460000-0000-0000-0000-00000000009b') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('the owner of another studio: overview', t_as('c1460000-0000-0000-0000-0000000000a6', $$ select pay_overview('c1460000-0000-0000-0000-000000000001') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('the owner of another studio: period totals', t_as('c1460000-0000-0000-0000-0000000000a6', $$ select pay_period_totals('c1460000-0000-0000-0000-00000000009b') ->> 'currency' $$), 'ERR:PT403');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_text('nobody reads the unguarded one', t_as('c1460000-0000-0000-0000-0000000000a1', $$ select pay_overview_run('c1460000-0000-0000-0000-000000000001') ->> 'currency' $$), 'ERR:42501');
select set_config('request.jwt.claim.sub','',false); reset role;
select expect_num('anon may call none of them', (select count(*) from pg_proc where proname in ('pay_overview','pay_overview_run','pay_period_totals','pay_line_facts_run') and has_function_privilege('anon', oid, 'execute')), 0);

-- 9. Nothing moved
select expect_text('no pay line changed', (select md5(string_agg(r::text, '|' order by r.id)) from instructor_pay_records r where studio_id = 'c1460000-0000-0000-0000-000000000001'), :'lines_before');
select expect_text('no period changed', (select md5(string_agg(p::text, '|' order by p.id)) from pay_periods p where studio_id = 'c1460000-0000-0000-0000-000000000001'), :'periods_before');
select expect_num('all four functions are read only', (select count(*) from pg_proc where proname in ('pay_overview','pay_overview_run','pay_period_totals','pay_line_facts_run') and provolatile = 's'), 4);
