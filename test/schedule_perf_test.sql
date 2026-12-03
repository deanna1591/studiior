-- =============================================================================
-- Decision 123 (3): the performance suite. UUID space: 123f
--
-- A realistic studio: 60 days, 13 classes a day (780), three bookings a class,
-- a flex and core mix, private and hidden classes. As anon under hosted's 3 s
-- statement_timeout, a COLD public_schedule must take under 1.0 s, and each
-- per-class helper runs at most once per class. As authenticated under hosted's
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

-- ---- 1. Cold public_schedule as anon, 3 s timeout, under 1.0 s ----------------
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
  if ms >= 1000 then raise exception 'FAIL  cold public_schedule took % ms (limit 1000)', ms; end if;
  raise notice 'PASS  cold public_schedule as anon: % ms for % classes', ms, n;
end $$;
reset role;
select expect_true('public_schedule returned classes', current_setting('perf.classes')::int > 300);
select expect_true('occurrence_flex_state_run ran at most once per class',
  coalesce((select calls from pg_stat_xact_user_functions where funcname = 'occurrence_flex_state_run'), 0)
    <= current_setting('perf.classes')::int);
select expect_true('occurrence_seats_held ran at most once per class',
  coalesce((select calls from pg_stat_xact_user_functions where funcname = 'occurrence_seats_held'), 0)
    <= current_setting('perf.classes')::int);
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

select 'schedule_perf_test: ALL PASSED' as result;
