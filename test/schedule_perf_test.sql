-- =============================================================================
-- Decision 123 (3): the performance suite. UUID space: 123f
--
-- A realistic studio: 60 days, 13 classes a day (780), three bookings a class,
-- a flex and core mix, private and hidden classes. As anon under hosted's 3 s
-- statement_timeout, a COLD public_schedule must take under 300 ms (Decision
-- 123 (d); the bar was 1.0 s while the build called a helper per class), and no
-- per-class helper runs at all: the month flags are read once per month. As authenticated under hosted's
-- 8 s timeout, member_bootstrap, a week of schedule_range, the member Book list
-- reads and member_live_plans each take under 1.5 s. Any regression fails.
-- =============================================================================
\set S  '''123f0000-0000-0000-0000-000000000001'''
\set UM '''123f0000-0000-0000-0000-0000000000e1'''
\set UO '''123f0000-0000-0000-0000-0000000000f1'''

create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;

insert into auth.users (id) values (:UM), (:UO);
insert into profiles (id, email) values (:UM,'123f-m@example.com'), (:UO,'123f-o@example.com');
insert into studios (id, name, slug, timezone, currency, status) values (:S,'Perf Studio','perf-studio','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, flex_enabled, guarantees_enabled, booking_window_days, flex_min_bookings, core_min_bookings)
values (:S, false, true, true, 60, 3, 1);
insert into locations (id, studio_id, name, is_primary) values ('123f0000-0000-0000-0000-00000000000a',:S,'Main',true);
insert into studio_staff (id, studio_id, user_id, email, role) values ('123f0000-0000-0000-0000-0000000005f1',:S,:UO,'123f-o@example.com','owner');
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('123f0000-0000-0000-0000-00000000b0a1',:S,'123f0000-0000-0000-0000-00000000000a','Room 1',8);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('123f0000-0000-0000-0000-0000000000c1',:S,'Reformer',50,8),
  ('123f0000-0000-0000-0000-0000000000c2',:S,'Barre',50,8);
insert into instructors (id, studio_id, display_name, status)
select ('123f0000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, :S, 'Coach ' || i, 'active'
  from generate_series(1, 3) i;
insert into members (id, studio_id, first_name, last_name, email, status, user_id)
select ('123f0000-0000-0000-0000-00000000a' || lpad(i::text, 3, '0'))::uuid, :S, 'Member', i::text,
       '123f-' || i || '@example.com', 'active', case when i = 1 then :UM::uuid end
  from generate_series(1, 300) i;  -- Decision 126: about as many members as Reform (291)
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, visibility, status)
values ('123f0000-0000-0000-0000-000000000201',:S,'Unlimited','recurring',900000,'PHP','month','public','active');
select activate_purchase(:S, '123f0000-0000-0000-0000-00000000a001', '123f0000-0000-0000-0000-000000000201', 900000, 'PHP') as _;

-- 60 days x 13 classes, hourly from 06:00 in one room, three coaches in turn.
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, instructor_id, name,
                               starts_at, ends_at, capacity, status, flex, minimum_bookings,
                               is_private, hidden_from_members)
select gen_random_uuid(), :S,
       case when h % 2 = 0 then '123f0000-0000-0000-0000-0000000000c1'::uuid else '123f0000-0000-0000-0000-0000000000c2'::uuid end,
       '123f0000-0000-0000-0000-00000000b0a1', '123f0000-0000-0000-0000-00000000000a',
       ('123f0000-0000-0000-0000-0000000001' || lpad((1 + (h % 3))::text, 2, '0'))::uuid,
       case when h % 2 = 0 then 'Reformer Flow' else 'Barre Burn' end,
       (date_trunc('day', now() at time zone 'Asia/Manila') + make_interval(days => d, hours => 6 + h)) at time zone 'Asia/Manila',
       (date_trunc('day', now() at time zone 'Asia/Manila') + make_interval(days => d, hours => 6 + h, mins => 50)) at time zone 'Asia/Manila',
       8, 'scheduled', (d * 13 + h) % 3 = 0, case when (d * 13 + h) % 3 = 0 then 3 end,
       (d * 13 + h) % 20 = 0, (d * 13 + h) % 15 = 0 or (d * 13 + h) % 20 = 0
  from generate_series(0, 59) d, generate_series(0, 12) h;

-- Three bookings a class.
insert into bookings (studio_id, member_id, occurrence_id, status, payment_source)
select :S, ('123f0000-0000-0000-0000-00000000a' || lpad((1 + ((rn * 3 + k) % 40))::text, 3, '0'))::uuid,
       o.id, 'booked', 'drop_in'
  from (select id, row_number() over (order by starts_at) as rn from class_occurrences where studio_id = :S) o,
       generate_series(0, 2) k;
update class_occurrences set booked_count = 3 where studio_id = :S;
select expect_true('seeded 780 classes', (select count(*) = 780 from class_occurrences where studio_id = :S));

-- ---- 1. Cold public_schedule as anon, 3 s timeout, under 300 ms ---------------
delete from public_schedule_cache where slug = 'perf-studio';
begin;
set local track_functions = 'all';
set local role anon;
set local statement_timeout = '3s';
do $$
declare t0 timestamptz; ms int; n int;
begin
  t0 := clock_timestamp();
  select jsonb_array_length(coalesce(public_schedule('perf-studio')->'classes', '[]'::jsonb)) into n;
  ms := (extract(epoch from (clock_timestamp() - t0)) * 1000)::int;
  perform set_config('perf.classes', n::text, true);
  if ms >= 300 then raise exception 'FAIL  cold public_schedule took % ms (limit 300)', ms; end if;
  raise notice 'PASS  cold public_schedule as anon: % ms for % classes', ms, n;
end $$;
reset role;
select expect_true('public_schedule returned classes', current_setting('perf.classes')::int > 300);
-- Decision 123 (d): the build is one pass. If a helper call per class comes
-- back, these counts rise from zero (or from a handful per month) to hundreds.
select expect_true('one pass: no per-class flex, paid-count, book-by or seats-held helper ran',
  coalesce((select sum(calls) from pg_stat_xact_user_functions
             where funcname in ('occurrence_flex_state_run', 'occurrence_guarantee_run', 'occurrence_paid_count_run',
                                'late_flex_book_by_run', 'occurrence_seats_held')), 0) = 0);
select expect_true('one pass: month_published ran once per month, not once per class',
  coalesce((select calls from pg_stat_xact_user_functions where funcname = 'month_published'), 0) between 1 and 8);
select expect_true('one pass: class_open_without_coach ran per month, not per class',
  coalesce((select calls from pg_stat_xact_user_functions where funcname = 'class_open_without_coach'), 0) between 1 and 16);
select expect_true('one pass: the hide-unstaffed switch was read once',
  coalesce((select calls from pg_stat_xact_user_functions where funcname = 'studio_hides_unstaffed'), 0) = 1);
commit;

-- A warm call is the cache: no per-class helper runs at all. One repeatable-read
-- transaction, so a background cron clearing the cache cannot interleave.
begin isolation level repeatable read;
set local track_functions = 'all';
select (public_schedule('perf-studio')->>'found')::boolean as _;
select set_config('perf.before', coalesce((select sum(calls) from pg_stat_xact_user_functions
  where funcname in ('occurrence_flex_state_run', 'occurrence_seats_held')), 0)::text, true);
set local role anon;
set local statement_timeout = '3s';
select (public_schedule('perf-studio')->>'found')::boolean as _;
reset role;
select expect_true('a warm call runs no per-class helper (it is the cache)',
  coalesce((select sum(calls) from pg_stat_xact_user_functions
             where funcname in ('occurrence_flex_state_run', 'occurrence_seats_held')), 0)
    = current_setting('perf.before')::numeric);
commit;

-- ---- 2. Authenticated readers, 8 s timeout, each under 1.5 s ----------------------
create or replace function perf_time(label text, sql text, limit_ms int default 1500)
returns void language plpgsql as $$
declare t0 timestamptz; ms int;
begin
  t0 := clock_timestamp();
  execute sql;
  ms := (extract(epoch from (clock_timestamp() - t0)) * 1000)::int;
  if ms >= limit_ms then raise exception 'FAIL  % took % ms (limit %)', label, ms, limit_ms; end if;
  raise notice 'PASS  % in % ms', label, ms;
end $$;
grant execute on function perf_time(text, text, int) to authenticated;

begin;
set local role authenticated;
set local statement_timeout = '8s';
select set_config('request.jwt.claims', '{"sub":"123f0000-0000-0000-0000-0000000000e1","role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', '123f0000-0000-0000-0000-0000000000e1', true);
select perf_time('member_bootstrap', $q$select * from member_bootstrap('perf-studio')$q$);
select perf_time('member_live_plans', $q$select * from member_live_plans('123f0000-0000-0000-0000-00000000a001')$q$);
select perf_time('Book list: a week of classes under RLS', $q$
  select o.id, o.starts_at, o.name, o.capacity, o.booked_count from class_occurrences o
   where o.studio_id = '123f0000-0000-0000-0000-000000000001'
     and o.starts_at >= now() and o.starts_at < now() + interval '7 days'
   order by o.starts_at$q$);
select perf_time('Book list: the member''s bookings', $q$
  select b.occurrence_id, b.status from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.member_id = '123f0000-0000-0000-0000-00000000a001'
     and o.starts_at >= now() and o.starts_at < now() + interval '7 days'$q$);
select perf_time('Book list: member_peak_slots', $q$select * from member_peak_slots('123f0000-0000-0000-0000-000000000001', now(), now() + interval '7 days')$q$);
select perf_time('Book list: occurrence_holds', $q$select * from occurrence_holds('123f0000-0000-0000-0000-000000000001', now(), now() + interval '7 days')$q$);
select perf_time('Book list: member_flex_states', $q$select * from member_flex_states('123f0000-0000-0000-0000-000000000001', now(), now() + interval '7 days')$q$);
-- Decision 126: the one sheet call, the one list call, and a member's read of
-- their own rows (row security worked out once, not once per member).
select perf_time('member_class_sheet', $q$select member_class_sheet((select id from class_occurrences where studio_id = '123f0000-0000-0000-0000-000000000001' and starts_at > now() + interval '1 day' and not is_private and not hidden_from_members order by starts_at limit 1))$q$, 150);
select perf_time('member_book_list (120 days)', $q$select member_book_list('123f0000-0000-0000-0000-000000000001', '123f0000-0000-0000-0000-00000000a001', now(), now() + interval '120 days', now() - interval '28 days', now() + interval '56 days', current_date - 28, current_date + 56)$q$, 300);
select perf_time('a member reads their own bookings', $q$select id, status from bookings where member_id = '123f0000-0000-0000-0000-00000000a001'$q$, 20);
commit;

begin;
set local role authenticated;
set local statement_timeout = '8s';
select set_config('request.jwt.claims', '{"sub":"123f0000-0000-0000-0000-0000000000f1","role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', '123f0000-0000-0000-0000-0000000000f1', true);
select perf_time('schedule_range for a week (staff)', $q$select * from schedule_range('123f0000-0000-0000-0000-000000000001', current_date, current_date + 6)$q$);
commit;

-- ---- 3. Decision 126: the batched flex states equal the per-class function ----
-- member_flex_states is one set-based query; occurrence_flex_state_run is the
-- per-class definition the chips have always used. Vary every rule first: paid
-- seats (a plan seat, a paid drop-in), a series that is flex, an occurrence
-- override to core and to flex, the latch and commit stamps, an unstaffed class
-- the studio hides unless the member holds it.
insert into class_series (id, studio_id, location_id, name, capacity, duration_minutes, rrule, starts_on,
                          time_of_day, status, flex, minimum_bookings)
values ('123f0000-0000-0000-0000-0000000005e1', :S, '123f0000-0000-0000-0000-00000000000a', 'Flex Series', 8, 50,
        'FREQ=WEEKLY;BYDAY=MO', current_date, '06:00', 'ended', true, 2);
with c as (select id, row_number() over (order by starts_at) rn from class_occurrences
            where studio_id = :S and starts_at > now() and not flex)
update class_occurrences o set series_id = '123f0000-0000-0000-0000-0000000005e1'
  from c where c.id = o.id and c.rn % 17 = 0;
with c as (select id, row_number() over (order by starts_at) rn from class_occurrences
            where studio_id = :S and starts_at > now() and flex)
update class_occurrences o set guarantee_tier = 'core' from c where c.id = o.id and c.rn % 11 = 0;
with c as (select id, row_number() over (order by starts_at) rn from class_occurrences
            where studio_id = :S and starts_at > now() and not flex)
update class_occurrences o set guarantee_tier = 'flex', minimum_bookings = 4 from c where c.id = o.id and c.rn % 13 = 0;
with c as (select id, row_number() over (order by starts_at) rn from class_occurrences
            where studio_id = :S and starts_at > now())
update class_occurrences o set flex_reached_minimum_at = now() from c where c.id = o.id and c.rn % 7 = 0;
with c as (select id, row_number() over (order by starts_at) rn from class_occurrences
            where studio_id = :S and starts_at > now())
update class_occurrences o set committed_at = now() from c where c.id = o.id and c.rn % 9 = 0;
with c as (select id, row_number() over (order by occurrence_id, id) rn from bookings where studio_id = :S)
update bookings b set payment_source = 'class_pack' from c where c.id = b.id and c.rn % 4 = 0;
insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status)
select :S, b.member_id, b.id, 50000, 'PHP', 'succeeded'
  from (select id, member_id, row_number() over (order by occurrence_id, id) rn from bookings
         where studio_id = :S and payment_source = 'drop_in') b
 where b.rn % 5 = 0;
-- Hide unstaffed classes; open some, and book the member into one of them.
update studio_settings set hide_unstaffed_from_members = true where studio_id = :S;
with c as (select id, row_number() over (order by starts_at) rn from class_occurrences
            where studio_id = :S and starts_at > now() and flex and not is_private and not hidden_from_members)
update class_occurrences o set instructor_id = null from c where c.id = o.id and c.rn % 6 = 0;
insert into bookings (studio_id, member_id, occurrence_id, status, payment_source)
select :S, '123f0000-0000-0000-0000-00000000a001', o.id, 'booked', 'drop_in'
  from class_occurrences o
 where o.studio_id = :S and o.staffing <> 'assigned' and o.starts_at > now()
   and not exists (select 1 from bookings b where b.occurrence_id = o.id and b.member_id = '123f0000-0000-0000-0000-00000000a001')
 order by o.starts_at limit 1;

create temp table flex_batched as select * from member_flex_states(:S, now(), now()) limit 0;
grant all on flex_batched to authenticated;
begin;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"123f0000-0000-0000-0000-0000000000e1","role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', '123f0000-0000-0000-0000-0000000000e1', true);
insert into flex_batched select * from member_flex_states(:S, now(), now() + interval '120 days');
commit;

create temp table flex_per_class as
select o.id as occurrence_id, (f->>'paid_count')::int as paid_count, (f->>'min_bookings')::int as min_bookings,
       (f->>'reached_minimum')::boolean as reached_minimum, (f->>'committed')::boolean as committed,
       f->>'book_by' as book_by  -- Decision 129
  from class_occurrences o
  cross join lateral occurrence_flex_state_run(o.id) f
 where o.studio_id = :S and o.starts_at >= now() and o.starts_at < now() + interval '120 days'
   and o.status = 'scheduled' and not o.hidden_from_members and not coalesce(o.is_private, false)
   and (f->>'flex')::boolean
   and occurrence_member_visible_run(o.id, '123f0000-0000-0000-0000-00000000a001');

select expect_true('flex parity: the range has flex classes to compare', (select count(*) > 100 from flex_per_class));
select expect_true('flex parity: some classes hidden as unstaffed are left out',
  (select count(*) > 0 from class_occurrences o cross join lateral occurrence_flex_state_run(o.id) f
    where o.studio_id = :S and o.starts_at > now() and (f->>'flex')::boolean
      and not occurrence_member_visible_run(o.id, '123f0000-0000-0000-0000-00000000a001')));
select expect_true('flex parity: paid counts vary (plan seats, paid drop-ins)',
  (select count(distinct paid_count) > 1 from flex_per_class));
select expect_true('flex parity: the batched states equal occurrence_flex_state_run for every class in range',
  not exists ((select * from flex_batched except select * from flex_per_class)
              union all
              (select * from flex_per_class except select * from flex_batched)));
select expect_true('flex parity: same row count', (select count(*) from flex_batched) = (select count(*) from flex_per_class));

-- ---- 4. Decision 126 (b): a studio shaped like Reform on hosted -----------------
-- About 1,400 classes in the Book window (28 days back, 92 ahead): 400 live in
-- published months (about 290 of them flex), 500 cancelled, 500 in months not
-- yet published; 300 members; coach and class photo URLs as long as hosted's.
-- Published: every month before the one that holds now + 62 days, so the
-- unpublished tail always spans at least 30 days whatever today's date.
\set H  '''123f0000-0000-0000-0002-000000000001'''
\set HM '''123f0000-0000-0000-0002-0000000000e1'''
\set HD '''123f0000-0000-0000-0002-0000000000d1'''
\set HG '''123f0000-0000-0000-0002-0000000000a1'''
\set HI '''123f0000-0000-0000-0002-0000000000b1'''
\set HX '''123f0000-0000-0000-0002-0000000000c1'''
insert into auth.users (id) values (:HM), (:HD), (:HG), (:HI), (:HX);
insert into profiles (id, email) values (:HM,'123f-hm@example.com'), (:HD,'123f-hd@example.com'),
  (:HG,'123f-hg@example.com'), (:HI,'123f-hi@example.com'), (:HX,'123f-hx@example.com');
insert into studios (id, name, slug, timezone, currency, status) values (:H,'Shape Studio','shape-studio','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, flex_enabled, guarantees_enabled, booking_window_days, flex_min_bookings, core_min_bookings, publication_enabled)
values (:H, false, true, true, 60, 2, 1, true);
insert into locations (id, studio_id, name, is_primary) values ('123f0000-0000-0000-0002-00000000000a',:H,'Main',true);
insert into studio_staff (studio_id, user_id, email, role) values
  (:H, :HD, '123f-hd@example.com', 'front_desk'), (:H, :HG, '123f-hg@example.com', 'manager'),
  (:H, :HI, '123f-hi@example.com', 'instructor');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, image_url)
select ('123f0000-0000-0000-0002-0000000000f' || i)::uuid, :H, 'Type ' || i, 50, 6,
       'https://peostgzlhcssohjeikkf.supabase.co/storage/v1/object/public/class-images/' || i || '/a1b2c3d4-e5f6-7890-abcd-ef1234567890-1733300000000-reformer-flow-hero-photo.jpg'
  from generate_series(1, 4) i;
insert into instructors (id, studio_id, display_name, status, avatar_url)
select ('123f0000-0000-0000-0002-0000000001' || lpad(i::text, 2, '0'))::uuid, :H, 'Coach Shape ' || i, 'active',
       'https://peostgzlhcssohjeikkf.supabase.co/storage/v1/object/public/instructor-photos/' || i || '/b2c3d4e5-f6a7-8901-bcde-f12345678901-1733300000000-portrait.jpg'
  from generate_series(1, 11) i;
insert into members (id, studio_id, first_name, last_name, email, status, user_id)
select ('123f0000-0000-0000-0002-00000000a' || lpad(i::text, 3, '0'))::uuid, :H, 'Shape', i::text,
       '123f-h' || i || '@example.com', 'active', case when i = 1 then :HM::uuid end
  from generate_series(1, 300) i;
select set_config('perf.pub_end',
  (date_trunc('month', (now() + interval '62 days') at time zone 'Asia/Manila') at time zone 'Asia/Manila')::text, false);
insert into schedule_publications (studio_id, month, published_at, auto, classes, open_shifts)
select :H, m::date, now(), false, 0, 0
  from generate_series(date_trunc('month', (now() - interval '60 days') at time zone 'Asia/Manila'),
                       (current_setting('perf.pub_end')::timestamptz at time zone 'Asia/Manila') - interval '1 month',
                       interval '1 month') m;
-- 900 in published months (400 live, 500 cancelled), then 500 in the unpublished tail.
insert into class_occurrences (id, studio_id, class_type_id, location_id, instructor_id, name,
                               starts_at, ends_at, capacity, status, flex, minimum_bookings, staffing)
select gen_random_uuid(), :H,
       ('123f0000-0000-0000-0002-0000000000f' || (1 + k % 4))::uuid, '123f0000-0000-0000-0002-00000000000a',
       ('123f0000-0000-0000-0002-0000000001' || lpad((1 + k % 11)::text, 2, '0'))::uuid,
       'Shape class ' || (k % 7),
       t.at, t.at + interval '50 minutes', 6,
       case when k < 900 and k % 9 >= 4 then 'cancelled' else 'scheduled' end::occurrence_status,
       k < 900 and k % 9 < 4 and (k / 9) % 100 < 73, null, 'assigned'
  from generate_series(0, 1399) k
  cross join lateral (select case
           when k < 900 then (now() - interval '28 days')
                             + (current_setting('perf.pub_end')::timestamptz - (now() - interval '28 days') - interval '1 hour') * (k / 900.0)
           else current_setting('perf.pub_end')::timestamptz
                + ((now() + interval '91 days') - current_setting('perf.pub_end')::timestamptz) * ((k - 900) / 500.0)
         end as at) t;
-- 430 bookings over the live classes, one member with a booking in an
-- unpublished month, in a cancelled class and in a hidden class.
insert into bookings (studio_id, member_id, occurrence_id, status, payment_source)
select :H, ('123f0000-0000-0000-0002-00000000a' || lpad((2 + ((o.rn * 2 + g) * 7) % 299)::text, 3, '0'))::uuid, o.id,
       case when o.starts_at < now() then 'attended' else 'booked' end::booking_status, 'comp'
  from (select id, starts_at, row_number() over (order by starts_at) as rn from class_occurrences
         where studio_id = :H and status = 'scheduled' and starts_at < current_setting('perf.pub_end')::timestamptz) o,
       generate_series(0, 1) g where (o.rn + g) % 15 <> 0 and o.rn * 2 + g < 860;
update class_occurrences o set hidden_from_members = true
 where id = (select id from class_occurrences where studio_id = :H and status = 'scheduled' and starts_at > now() + interval '3 days'
              and starts_at < current_setting('perf.pub_end')::timestamptz order by starts_at limit 1);
insert into bookings (studio_id, member_id, occurrence_id, status, payment_source)
select :H, '123f0000-0000-0000-0002-00000000a001', x.id, 'booked', 'comp' from (
  (select id from class_occurrences where studio_id = :H and starts_at >= current_setting('perf.pub_end')::timestamptz order by starts_at limit 1)
  union all (select id from class_occurrences where studio_id = :H and status = 'cancelled' and starts_at > now() order by starts_at limit 1)
  union all (select id from class_occurrences where studio_id = :H and hidden_from_members limit 1)) x;
update class_occurrences o set booked_count = (select count(*) from bookings b where b.occurrence_id = o.id and b.status in ('booked','attended'))
 where o.studio_id = :H;
-- Decision 129: two classes held open, so the book-by time is in the output.
update class_occurrences set held_open_until = starts_at - interval '30 minutes'
 where id in (select id from class_occurrences where studio_id = :H and status = 'scheduled' and flex
                and starts_at > now() + interval '1 day' order by starts_at limit 2);

select expect_true('shape: about 1,400 classes in the Book window', (select count(*) between 1350 and 1450 from class_occurrences
  where studio_id = :H and starts_at >= now() - interval '28 days' and starts_at < now() + interval '92 days'));
select expect_true('shape: 500 in months not yet published', (select count(*) = 500 from class_occurrences
  where studio_id = :H and not month_published(studio_id, starts_at)));
select expect_true('shape: 500 cancelled', (select count(*) = 500 from class_occurrences where studio_id = :H and status = 'cancelled'));
select expect_true('shape: 300 members', (select count(*) = 300 from members where studio_id = :H));

-- The one read equals the row-security read, for every kind of caller.
create temp table shape_parity (who text, via text, id uuid);
grant all on shape_parity to authenticated;
create or replace function shape_parity_collect(p_who text, p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  insert into shape_parity select p_who, 'rls', o.id from class_occurrences o
   where o.starts_at >= now() - interval '28 days' and o.starts_at < now() + interval '92 days';
  insert into shape_parity select p_who, 'one read', x.id
    from book_window_occurrences(now() - interval '28 days', now() + interval '92 days') x;
end $$;
grant execute on function shape_parity_collect(text, uuid) to authenticated;
begin;
set local role authenticated;
select shape_parity_collect('member with bookings in unpublished, cancelled and hidden classes', '123f0000-0000-0000-0002-0000000000e1');
select shape_parity_collect('member of the other studio', '123f0000-0000-0000-0000-0000000000e1');
select shape_parity_collect('front desk', '123f0000-0000-0000-0002-0000000000d1');
select shape_parity_collect('manager', '123f0000-0000-0000-0002-0000000000a1');
select shape_parity_collect('owner of the other studio', '123f0000-0000-0000-0000-0000000000f1');
select shape_parity_collect('instructor', '123f0000-0000-0000-0002-0000000000b1');
select shape_parity_collect('stranger', '123f0000-0000-0000-0002-0000000000c1');
commit;
select expect_true('one read: the member sees their unpublished, cancelled and hidden bookings and no other unpublished class',
  (select count(*) from shape_parity p join class_occurrences o on o.id = p.id
    where p.who like 'member with%' and p.via = 'one read' and o.studio_id = :H
      and (not month_published(o.studio_id, o.starts_at) or o.status = 'cancelled' or o.hidden_from_members)) = 3);
select expect_true('one read: front desk sees the unpublished months, a member does not',
  (select count(*) from shape_parity where who = 'front desk' and via = 'one read')
  > (select count(*) from shape_parity where who like 'member with%' and via = 'one read'));
select expect_true('one read: a stranger sees nothing', not exists (select 1 from shape_parity where who = 'stranger'));
select expect_true('one read: equals the row-security read for all seven callers',
  not exists ((select who, id from shape_parity where via = 'rls' except select who, id from shape_parity where via = 'one read')
              union all
              (select who, id from shape_parity where via = 'one read' except select who, id from shape_parity where via = 'rls')));

-- Bars on the shape studio: member_book_list under 200 ms, member_flex_states
-- under 50 ms. Best of three, so four suites running at once on the gate do not
-- decide a speed bar (the plain 300 ms bar above stays a single call).
create or replace function perf_best(label text, sql text, limit_ms int) returns void language plpgsql as $$
declare t0 timestamptz; ms int; best int := null;
begin
  for i in 1..3 loop
    t0 := clock_timestamp();
    execute sql;
    ms := (extract(epoch from (clock_timestamp() - t0)) * 1000)::int;
    best := least(coalesce(best, ms), ms);
  end loop;
  if best >= limit_ms then raise exception 'FAIL  % took % ms at best (limit %)', label, best, limit_ms; end if;
  raise notice 'PASS  % in % ms (best of three)', label, best;
end $$;
grant execute on function perf_best(text, text, int) to authenticated;
create temp table shape_out (k text, n int);
grant all on shape_out to authenticated;
begin;
set local role authenticated;
set local statement_timeout = '8s';
select set_config('request.jwt.claims', '{"sub":"123f0000-0000-0000-0002-0000000000e1","role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', '123f0000-0000-0000-0002-0000000000e1', true);
select perf_best('shape: member_book_list (120 days, about 1,400 classes)', $q$select member_book_list('123f0000-0000-0000-0002-000000000001', '123f0000-0000-0000-0002-00000000a001', now() - interval '28 days', now() + interval '92 days', now() - interval '28 days', now() + interval '56 days', current_date - 28, current_date + 56)$q$, 200);
select perf_best('shape: member_flex_states (120 days)', $q$select * from member_flex_states('123f0000-0000-0000-0002-000000000001', now() - interval '28 days', now() + interval '92 days')$q$, 50);
insert into shape_out
select k, n from (select member_book_list('123f0000-0000-0000-0002-000000000001', '123f0000-0000-0000-0002-00000000a001', now() - interval '28 days', now() + interval '92 days', now() - interval '28 days', now() + interval '56 days', current_date - 28, current_date + 56) j) x,
  lateral (values ('classes', jsonb_array_length(j->'occurrences')), ('flex', jsonb_array_length(j->'flex')),
                  ('book_by', (select count(*)::int from jsonb_array_elements(j->'flex') f where f->>'book_by' is not null)),
                  ('bytes', length(j::text)), ('photo rows', (select count(*)::int from jsonb_array_elements(j->'occurrences') o
                                                               where o->'instructors' ? 'avatar_url' or o->'class_types' ? 'image_url')),
                  ('coaches', (select count(*)::int from jsonb_object_keys(j->'photos'->'coaches')))) v(k, n);
commit;
select expect_true('shape: the member sees about 400 live classes', (select n between 380 and 420 from shape_out where k = 'classes'));
select expect_true('shape: about 290 flex rows', (select n between 270 and 310 from shape_out where k = 'flex'));
select expect_true('shape: held-open classes carry their book-by time', (select n = 2 from shape_out where k = 'book_by'));
select expect_true('shape: no row carries a photo URL; the lookup does', (select n = 0 from shape_out where k = 'photo rows')
  and (select n = 11 from shape_out where k = 'coaches'));
do $$ begin raise notice 'INFO  shape: member_book_list payload % bytes', (select n from shape_out where k = 'bytes'); end $$;

-- ---- Decision 139: a month opened early, every future class with no coach ----
-- The worst case for the new helper: the shape studio hides unstaffed classes,
-- every published month is opened early with the coaches not yet told, and no
-- future class has a coach, so class_open_without_coach decides every row. The
-- list and the cold embed must stay inside the bars they already hold.
update studio_settings set hide_unstaffed_from_members = true where studio_id = :H;
update schedule_publications set opened_early = true, coaches_told_at = null where studio_id = :H;
update class_occurrences set instructor_id = null, staffing = 'open'
 where studio_id = :H and status = 'scheduled' and starts_at > now();
create temp table early_out (k text, n int);
grant all on early_out to authenticated, anon;
begin;
set local role authenticated;
set local statement_timeout = '8s';
select set_config('request.jwt.claims', '{"sub":"123f0000-0000-0000-0002-0000000000e1","role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', '123f0000-0000-0000-0002-0000000000e1', true);
select perf_best('opened early: member_book_list with no coach on any future class', $q$select member_book_list('123f0000-0000-0000-0002-000000000001', '123f0000-0000-0000-0002-00000000a001', now() - interval '28 days', now() + interval '92 days', now() - interval '28 days', now() + interval '56 days', current_date - 28, current_date + 56)$q$, 200);
select perf_best('opened early: member_flex_states', $q$select * from member_flex_states('123f0000-0000-0000-0002-000000000001', now() - interval '28 days', now() + interval '92 days')$q$, 50);
insert into early_out
select 'tba', count(*)::int
  from jsonb_array_elements(member_book_list('123f0000-0000-0000-0002-000000000001', '123f0000-0000-0000-0002-00000000a001', now() - interval '28 days', now() + interval '92 days', now() - interval '28 days', now() + interval '56 days', current_date - 28, current_date + 56) -> 'occurrences') o
 where (o ->> 'coach_tba')::boolean and (o ->> 'starts_at')::timestamptz > now();
insert into early_out
select 'future', count(*)::int
  from jsonb_array_elements(member_book_list('123f0000-0000-0000-0002-000000000001', '123f0000-0000-0000-0002-00000000a001', now() - interval '28 days', now() + interval '92 days', now() - interval '28 days', now() + interval '56 days', current_date - 28, current_date + 56) -> 'occurrences') o
 where (o ->> 'starts_at')::timestamptz > now() + interval '1 minute';
commit;
do $$ begin raise notice 'INFO  opened early: % future classes, % flagged', (select n from early_out where k = 'future'), (select n from early_out where k = 'tba'); end $$;
select expect_true('opened early: the member still sees the future classes, each flagged coach to be announced',
  (select n from early_out where k = 'future') > 150
  -- (All but the member's own booking in an unpublished month, which is not opened early.)
  and (select n from early_out where k = 'tba') >= (select n from early_out where k = 'future') - 2);
delete from public_schedule_cache where slug = 'shape-studio';
begin;
set local role anon;
set local statement_timeout = '3s';
select set_config('perf.t0', clock_timestamp()::text, true);
select (public_schedule('shape-studio')->>'found')::boolean as _;
insert into early_out select 'cold_ms', (extract(epoch from (clock_timestamp() - current_setting('perf.t0')::timestamptz)) * 1000)::int;
insert into early_out select 'embed_tba', count(*)::int
  from jsonb_array_elements(public_schedule('shape-studio') -> 'classes') c where (c ->> 'coach_tba')::boolean;
commit;
do $$ begin raise notice 'INFO  opened early: public_schedule cold as anon in % ms, % classes flagged',
  (select n from early_out where k = 'cold_ms'), (select n from early_out where k = 'embed_tba'); end $$;
select expect_true('opened early: public_schedule cold as anon under 300 ms', (select n < 300 from early_out where k = 'cold_ms'));
select expect_true('opened early: the embed carries the unstaffed classes, flagged', (select n > 100 from early_out where k = 'embed_tba'));

-- =============================================================================
-- Decision 123 (d): the one-pass public build returns exactly what the
-- per-class build returned. The reference is migration 413's public_schedule,
-- kept in test/lib. Both are built cold for the same instant (one transaction,
-- cache cleared between) for every studio and several window lengths, and the
-- md5 of the whole payload must match, state after state.
-- =============================================================================
\ir lib/public_schedule_ref_413.sql
-- This database is a throwaway copy: the overlap constraints go so the states
-- below can move classes and coaches about freely. Triggers are off for the
-- same reason (the states are written directly, as the sweeps would leave them).
alter table class_occurrences drop constraint occ_room_no_overlap;
alter table class_occurrences drop constraint occ_instructor_no_overlap;
set session_replication_role = replica;
create table one_pass_orig as select id, instructor_id, status::text as status from class_occurrences;
create table one_pass_tally (label text, compared int);

create or replace function one_pass_same(p_label text) returns void language plpgsql as $$
declare r record; a jsonb; b jsonb; d int; n int := 0; i int; k text;
begin
  for r in select slug from studios where status = 'active' order by slug loop
    foreach d in array array[null, 1, 7, 30, 59] loop
      delete from public_schedule_cache where slug = r.slug;
      a := public_schedule_ref_413(r.slug, d);
      delete from public_schedule_cache where slug = r.slug;
      b := public_schedule(r.slug, d);
      n := n + 1;
      if md5(a::text) is distinct from md5(b::text) then
        -- Name the first class and field that differ.
        select x.ord, y.key into i, k
          from jsonb_array_elements(a -> 'classes') with ordinality x(c, ord)
          left join jsonb_array_elements(b -> 'classes') with ordinality z(c, ord) on z.ord = x.ord
          cross join lateral jsonb_each(x.c) y
         where y.value is distinct from z.c -> y.key
         order by x.ord limit 1;
        raise exception 'FAIL  one pass (%): % with % days differs; state % against %, % classes against %, first difference at class % field %',
          p_label, r.slug, coalesce(d::text, 'all'), a ->> 'state', b ->> 'state',
          jsonb_array_length(a -> 'classes'), jsonb_array_length(b -> 'classes'), i, k;
      end if;
    end loop;
  end loop;
  insert into one_pass_tally values (p_label, n);
  raise notice 'PASS  one pass, same output as the per-class build: % (% builds compared)', p_label, n;
end $$;

-- Bookings that count: some drop-ins are paid, and a few seats are held for the waitlist.
insert into payments (studio_id, booking_id, amount_cents, currency, status, description)
select b.studio_id, b.id, 1000, 'PHP', 'succeeded', 'one pass'
  from (select b.*, row_number() over (order by b.id) as rn from bookings b) b where b.rn % 3 <> 0;
insert into waitlist_offers (studio_id, booking_id, occurrence_id, expires_at, outcome)
select b.studio_id, b.id, b.occurrence_id,
       now() + case when b.rn % 2 = 0 then interval '30 minutes' else - interval '30 minutes' end,
       case when b.rn % 5 = 0 then 'accepted' end
  from (select b.*, row_number() over (order by b.id) as rn from bookings b) b where b.rn % 7 = 0;

select one_pass_same('a month opened early, no coach on any future class');

-- A normally published month beside an opened-early one: this month is
-- published the ordinary way, and two classes in three get their coach back.
update schedule_publications set opened_early = false
 where month = date_trunc('month', now() at time zone 'Asia/Manila')::date;
update class_occurrences o set instructor_id = z.ins, staffing = 'assigned'
  from (select f.id, coalesce(f.instructor_id,
                 (select i.id from instructors i where i.studio_id = c.studio_id order by i.id limit 1)) as ins,
               row_number() over (order by f.id) as rn
          from one_pass_orig f join class_occurrences c on c.id = f.id) z
 where z.id = o.id and z.rn % 3 <> 0 and z.ins is not null;
select one_pass_same('a normally published month beside an opened-early month');
update schedule_publications set coaches_told_at = now()
 where month = (date_trunc('month', now() at time zone 'Asia/Manila') + interval '1 month')::date;
select one_pass_same('an opened-early month after the coaches are told');

-- A class at each tier, set on the class and left to the studio default.
update class_occurrences o set
  guarantee_tier = (array[null, 'core', 'flex', 'always'])[1 + (z.rn % 4)]::guarantee_tier,
  flex = z.rn % 3 = 0,
  minimum_bookings = (array[null, 1, 2, 4])[1 + (z.rn % 4)],
  core_min_bookings = (array[null, 2, 3])[1 + (z.rn % 3)],
  booked_count = (z.rn % (o.capacity + 1))
  from (select id, row_number() over (order by id) as rn from class_occurrences) z where z.id = o.id;
update class_series s set
  guarantee_tier = (array['core', 'flex', 'always'])[1 + (z.rn % 3)]::guarantee_tier,
  flex = z.rn % 2 = 0, minimum_bookings = (array[null, 2, 5])[1 + (z.rn % 3)],
  core_min_bookings = (array[null, 4])[1 + (z.rn % 2)]
  from (select id, row_number() over (order by id) as rn from class_series) z where z.id = s.id;
select one_pass_same('a class at each tier, before any flex cut-off');

-- After a flex cut-off: tomorrow's and the day after's flex classes are decided,
-- some running (committed, minimum reached), the rest cancelled.
update class_occurrences o set
  committed_at = case when z.rn % 2 = 0 then now() end,
  flex_reached_minimum_at = case when z.rn % 2 = 0 then now() - interval '3 hours' end,
  status = case when z.rn % 2 = 0 then 'scheduled' else 'cancelled' end::occurrence_status
  from (select id, row_number() over (order by id) as rn from class_occurrences
         where status = 'scheduled' and starts_at > now() and starts_at < now() + interval '3 days'
           and coalesce(guarantee_tier::text, case when flex then 'flex' end, 'core') = 'flex') z
 where z.id = o.id;
select one_pass_same('after a flex cut-off: some committed, some cancelled');

-- Inside a held-open window (Decision 129): open, past its final time, and committed.
update class_occurrences o set
  held_open_until = case z.rn % 3 when 0 then now() + interval '40 minutes'
                                  when 1 then now() - interval '10 minutes'
                                  else now() + interval '2 hours' end,
  committed_at = case when z.rn % 3 = 2 then now() end
  from (select id, row_number() over (order by starts_at, id) as rn from class_occurrences
         where status = 'scheduled' and starts_at > now() and committed_at is null
           and coalesce(guarantee_tier::text, case when flex then 'flex' end, 'core') = 'flex'
         order by starts_at, id limit 60) z
 where z.id = o.id;
select one_pass_same('inside a held-open window');

-- Creator sessions: hidden from members and pinned to run; and one switched back off.
update class_occurrences o set creator_campaign_id = gen_random_uuid(), hidden_from_members = true,
       guarantee_tier = 'always'
  from (select id, row_number() over (order by id) as rn from class_occurrences
         where status = 'scheduled' and starts_at > now()) z
 where z.id = o.id and z.rn % 25 = 0;
select one_pass_same('with creator sessions');
update class_occurrences set creator_campaign_id = null, hidden_from_members = false, guarantee_tier = 'flex'
 where id in (select id from class_occurrences where creator_campaign_id is not null order by id limit 5);
select one_pass_same('a creator session switched back off');

-- Each switch off in turn.
update studio_settings set flex_enabled = false where true;
select one_pass_same('flex switched off');
update studio_settings set flex_enabled = true, guarantees_enabled = false where true;
select one_pass_same('guarantees switched off');
update studio_settings set guarantees_enabled = true, hide_unstaffed_from_members = false, time_format = '12h' where true;
select one_pass_same('unstaffed classes shown, 12-hour clock');
update studio_settings set hide_unstaffed_from_members = true, publication_enabled = true where true;
delete from schedule_publications where month >= date_trunc('month', now() at time zone 'Asia/Manila')::date;
select one_pass_same('no month published');
insert into schedule_publications (studio_id, month, opened_early)
select id, (date_trunc('month', now() at time zone 'Asia/Manila') + interval '3 months')::date, true from studios;
select one_pass_same('only a later month published');
insert into schedule_publications (studio_id, month, opened_early, coaches_told_at)
select s.id, (date_trunc('month', now() at time zone 'Asia/Manila') + make_interval(months => g))::date, g = 1,
       case when g = 1 then null else now() end
  from studios s, generate_series(0, 2) g;

-- The clock: every class moved 30 hours 7 minutes earlier (the cut-offs and the
-- window have moved on), then 61 hours later.
update class_occurrences set starts_at = starts_at - interval '30 hours 7 minutes', ends_at = ends_at - interval '30 hours 7 minutes' where true;
select one_pass_same('the clock 30 hours on');
update class_occurrences set starts_at = starts_at + interval '61 hours', ends_at = ends_at + interval '61 hours' where true;
select one_pass_same('the clock 31 hours back');

-- Randomised states, the same every run (seeded): tiers, minimums, decided and
-- held-open classes, coaches, seats, bookings, payments, waitlist holds, every
-- switch, the published months and the clock.
create or replace function one_pass_shuffle(p_seed float8) returns void language plpgsql as $$
declare shift_m int;
begin
  perform setseed(p_seed);
  shift_m := ((random() * 96)::int - 48) * 60 + 7;
  update class_occurrences set starts_at = starts_at + make_interval(mins => shift_m),
                               ends_at   = ends_at   + make_interval(mins => shift_m) where true;
  update class_occurrences o set
    guarantee_tier = (array[null, null, 'core', 'flex', 'always'])[1 + floor(random()*5)::int]::guarantee_tier,
    flex = random() < 0.4,
    minimum_bookings = (array[null, 1, 2, 3, 4])[1 + floor(random()*5)::int],
    core_min_bookings = (array[null, null, 1, 2, 3])[1 + floor(random()*5)::int],
    committed_at = case when random() < 0.25 then now() - interval '1 hour' end,
    flex_reached_minimum_at = case when random() < 0.3 then now() - interval '2 hours' end,
    held_open_until = case when random() < 0.15 then now() + make_interval(mins => (random()*600)::int - 200) end,
    booked_count = floor(random() * (o.capacity + 2))::int,
    hidden_from_members = random() < 0.1,
    status = case when (select z.status from one_pass_orig z where z.id = o.id) = 'cancelled' then 'cancelled'
                  else (array['scheduled','scheduled','scheduled','scheduled','cancelled','completed'])[1 + floor(random()*6)::int] end::occurrence_status,
    creator_campaign_id = null where true;
  update class_occurrences o set
    instructor_id = z.ins,
    staffing = case when z.ins is not null then 'assigned'
                    else (array['open','pending_approval'])[1 + floor(random()*2)::int] end::staffing_state,
    creator_campaign_id = z.cc,
    hidden_from_members = o.hidden_from_members or z.cc is not null
    from (select f.id, case when random() < 0.35 then null else f.instructor_id end as ins,
                 case when random() < 0.05 then gen_random_uuid() end as cc from one_pass_orig f) z
   where z.id = o.id;
  update class_series set
    guarantee_tier = (array['core', 'flex', 'always'])[1 + floor(random()*3)::int]::guarantee_tier,
    flex = random() < 0.4,
    minimum_bookings = (array[null, 1, 2, 5])[1 + floor(random()*4)::int],
    core_min_bookings = (array[null, 1, 2, 4])[1 + floor(random()*4)::int] where true;
  update bookings set
    status = (enum_range(null::booking_status))[1 + floor(random()*7)::int],
    payment_source = case when random() < 0.1 then null else (enum_range(null::payment_source))[1 + floor(random()*7)::int] end,
    is_join = random() < 0.08 where true;
  delete from payments where description = 'one pass';
  insert into payments (studio_id, booking_id, amount_cents, currency, status, description)
  select b.studio_id, b.id, 1000, 'PHP',
         (enum_range(null::payment_status))[1 + floor(random() * array_length(enum_range(null::payment_status), 1))::int],
         'one pass'
    from bookings b where random() < 0.5;
  delete from waitlist_offers where true;
  insert into waitlist_offers (studio_id, booking_id, occurrence_id, expires_at, outcome)
  select b.studio_id, b.id, b.occurrence_id, now() + make_interval(mins => (random()*120)::int - 40),
         case when random() < 0.3 then 'accepted' end
    from bookings b where random() < 0.15;
  update studio_settings set
    flex_enabled = random() < 0.7, guarantees_enabled = random() < 0.7,
    hide_unstaffed_from_members = random() < 0.6, publication_enabled = random() < 0.7,
    time_format = (array['12h','24h'])[1 + floor(random()*2)::int],
    public_instructor_name = (array['first','full'])[1 + floor(random()*2)::int],
    flex_min_bookings = 1 + floor(random()*4)::int, core_min_bookings = 1 + floor(random()*3)::int,
    booking_window_days = (array[7, 30, 60, 90])[1 + floor(random()*4)::int] where true;
  delete from schedule_publications where true;
  insert into schedule_publications (studio_id, month, opened_early, coaches_told_at)
  select s.id, (date_trunc('month', now()) + make_interval(months => g))::date, random() < 0.5,
         case when random() < 0.5 then now() end
    from studios s, generate_series(-1, 6) g where random() < 0.6;
end $$;
do $$
begin
  for i in 1..8 loop
    perform one_pass_shuffle(i / 100.0);
    perform one_pass_same('randomised state ' || i);
  end loop;
end $$;
set session_replication_role = origin;
-- The anon surface is still exactly sixteen (this suite's own helpers aside),
-- and public_schedule is still one of them.
select expect_true('anon surface is exactly sixteen',
  (select count(*) = 16 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 'perf\_%'
      and p.proname not like 'shape\_%' and p.proname not like 'one\_pass\_%'));
select expect_true('public_schedule is open to anon and to signed-in members',
  has_function_privilege('anon', 'public_schedule(text,int)'::regprocedure, 'execute')
  and has_function_privilege('authenticated', 'public_schedule(text,int)'::regprocedure, 'execute'));
select expect_true('one pass: every state compared, none different',
  (select count(*) = 23 and sum(compared) >= 23 * 10 from one_pass_tally));

select 'schedule_perf_test: ALL PASSED' as result;
