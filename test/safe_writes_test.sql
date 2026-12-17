-- =============================================================================
-- Decision 135 (a): no DELETE or UPDATE without a WHERE, with hosted's own
-- protection on. UUID space c135a000, checked free. Run it through
-- scripts/run-suites.sh, which loads safeupdate on the suite's database.
--   1. The protection is on: a whole-table delete and update are refused, and
--      one inside a SECURITY DEFINER function too.
--   2. Two studios' pushes fired in one sweep reach only their own members.
--   3. The open shift alert, twice over two studios in one transaction.
--   4. The commitments pass, twice in one transaction.
--   5. The schedule queue: what waits is rebuilt and cleared.
--   6. Nobody who signs in can call any of the four.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
create or replace function expect_eq(label text, actual text, want text) returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual, 'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want, 'null'), coalesce(actual, 'null'); end if;
end $$;
create or replace function t_msg(sql text) returns text language plpgsql as $$
begin execute sql; return 'ran'; exception when others then return sqlerrm; end $$;

-- ---------------------------------------------------------------- 1. protection
create temp table scratch as select 1 as a;
select expect_eq('1a a delete of everything is refused', t_msg('delete from scratch'), 'DELETE requires a WHERE clause');
select expect_eq('1b an update of everything is refused', t_msg('update scratch set a = 2'), 'UPDATE requires a WHERE clause');
create function t_inside() returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin delete from scratch; end $$;
select expect_eq('1c and inside a definer function', t_msg('select t_inside()'), 'DELETE requires a WHERE clause');
select expect_eq('1d nothing was removed', (select count(*)::text from scratch), '1');

-- ---------------------------------------------------------------- fixtures: two studios alike
insert into auth.users (id, email, email_confirmed_at)
select ('c135a000-0000-0000-0000-0000000000' || x)::uuid, 'c135a-' || x || '@example.com', now()
  from unnest(array['a1','a2','b1','b2','b3','c1','c2']) x;
insert into profiles (id, email) select id, email from auth.users where id::text like 'c135a000%';
insert into studios (id, name, slug, timezone, currency, status)
select ('c135a000-0000-0000-0000-00000000000' || n)::uuid, 'Safe ' || n, 'c135a-' || n, 'Asia/Manila', 'PHP', 'active' from generate_series(1, 2) n;
insert into studio_settings (studio_id, require_waiver, flex_enabled, guarantees_enabled)
select id, false, true, true from studios where slug like 'c135a-%';
insert into locations (id, studio_id, name, is_primary)
select ('c135a000-0000-0000-0000-00000000001' || n)::uuid, ('c135a000-0000-0000-0000-00000000000' || n)::uuid, 'Main', true from generate_series(1, 2) n;
insert into class_types (id, studio_id, name, duration_minutes, default_capacity)
select ('c135a000-0000-0000-0000-00000000002' || n)::uuid, ('c135a000-0000-0000-0000-00000000000' || n)::uuid, 'Reformer ' || n, 50, 6 from generate_series(1, 2) n;
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c135a000-0000-0000-0000-0000000000f1', 'c135a000-0000-0000-0000-000000000001', 'c135a000-0000-0000-0000-0000000000a1', 'c135a-a1@example.com', 'owner', 'active'),
  ('c135a000-0000-0000-0000-0000000000f2', 'c135a000-0000-0000-0000-000000000002', 'c135a000-0000-0000-0000-0000000000a2', 'c135a-a2@example.com', 'owner', 'active'),
  ('c135a000-0000-0000-0000-0000000000f3', 'c135a000-0000-0000-0000-000000000001', 'c135a000-0000-0000-0000-0000000000c1', 'c135a-c1@example.com', 'instructor', 'active'),
  ('c135a000-0000-0000-0000-0000000000f4', 'c135a000-0000-0000-0000-000000000002', 'c135a000-0000-0000-0000-0000000000c2', 'c135a-c2@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c135a000-0000-0000-0000-000000000031', 'c135a000-0000-0000-0000-000000000001', 'c135a000-0000-0000-0000-0000000000f3', 'Coach One', 'active'),
  ('c135a000-0000-0000-0000-000000000032', 'c135a000-0000-0000-0000-000000000002', 'c135a000-0000-0000-0000-0000000000f4', 'Coach Two', 'active');
insert into instructor_class_types (studio_id, instructor_id, class_type_id)
select ('c135a000-0000-0000-0000-00000000000' || n)::uuid, ('c135a000-0000-0000-0000-00000000003' || n)::uuid, ('c135a000-0000-0000-0000-00000000002' || n)::uuid from generate_series(1, 2) n;
-- b1 and b2 are studio 1's, b3 is studio 2's.
insert into members (id, studio_id, user_id, first_name, last_name, email, status, source, marketing_opt_in)
select ('c135a000-0000-0000-0000-0000000000e' || n)::uuid, ('c135a000-0000-0000-0000-00000000000' || case when n = 3 then 2 else 1 end)::uuid,
       ('c135a000-0000-0000-0000-0000000000b' || n)::uuid, 'M' || n, 'Safe', 'c135a-b' || n || '@example.com', 'active', 'walk_in', true
  from generate_series(1, 3) n;
insert into device_tokens (user_id, studio_id, platform, token)
select user_id, studio_id, 'ios', 'tok-' || id from members where id::text like 'c135a000%';

-- ---------------------------------------------------------------- 2. two pushes in one sweep
insert into push_broadcasts (id, studio_id, title, body, link_kind, link_url, audience, audience_label, send_at, created_by)
select ('c135a000-0000-0000-0000-00000000004' || n)::uuid, ('c135a000-0000-0000-0000-00000000000' || n)::uuid, 'T' || n, 'B' || n, 'home', 'https://c135a-' || n || '.studiior.app/',
       '{"kind": "everyone"}', 'Everyone with push on', now() - interval '2 minutes', ('c135a000-0000-0000-0000-0000000000a' || n)::uuid
  from generate_series(1, 2) n;
select expect_eq('2a both go out in one sweep', sweep_push_broadcasts() ->> 'fired', '2');
select expect_eq('2b each reaches only its own members', (select string_agg(b.title || ':' || m.first_name, ' ' order by b.title, m.first_name)
  from push_broadcast_recipients r join push_broadcasts b on b.id = r.broadcast_id join members m on m.id = r.member_id
  where b.id::text like 'c135a000%' and r.outcome = 'queued'), 'T1:M1 T1:M2 T2:M3');
select expect_eq('2c nobody is marked as no longer qualifying', (select string_agg(title || ' ' || sent_count || '/' || skipped_count, ', ' order by title)
  from push_broadcasts where id::text like 'c135a000%'), 'T1 2/0, T2 1/0');
select expect_eq('2d one outbox row a person', (select count(*)::text from push_outbox where broadcast_id::text like 'c135a000%'), '3');

-- ---------------------------------------------------------------- 3. open shifts
insert into class_occurrences (id, studio_id, class_type_id, location_id, name, starts_at, ends_at, capacity, status, staffing, shift_opened_at)
select ('c135a000-0000-0000-0000-00000000005' || n)::uuid, ('c135a000-0000-0000-0000-00000000000' || n)::uuid,
       ('c135a000-0000-0000-0000-00000000002' || n)::uuid, ('c135a000-0000-0000-0000-00000000001' || n)::uuid, 'Open ' || n,
       now() + interval '5 days', now() + interval '5 days 50 minutes', 6, 'scheduled', 'open', now()
  from generate_series(1, 2) n;
begin;
create temp table t_os on commit preserve rows as select notify_open_shifts() as r;
update class_occurrences set shift_alert_sent_at = null where id = 'c135a000-0000-0000-0000-000000000051';
insert into t_os select notify_open_shifts();
commit;
select expect_eq('3a two shifts, then only the one put back', (select string_agg(r ->> 'shifts', ',' order by (r ->> 'shifts')::int desc) from t_os), '2,1');
select expect_eq('3b each coach hears only of their own studio', (select string_agg(user_id::text || (payload ->> 'lines' ~ 'Open 1')::text || (payload ->> 'lines' ~ 'Open 2')::text, ' ' order by user_id)
  from notifications where template_key = 'open_shifts_available' and studio_id::text like 'c135a000%'),
  'c135a000-0000-0000-0000-0000000000c1truefalse c135a000-0000-0000-0000-0000000000c2falsetrue');

-- ---------------------------------------------------------------- 4. commitments
begin;
select expect_eq('4a the pass runs over both studios', ((sweep_commitments() ->> 'studios')::int >= 2)::text, 'true');
select expect_eq('4b and again in the same transaction', ((sweep_commitments() ->> 'studios')::int >= 2)::text, 'true');
commit;

-- ---------------------------------------------------------------- 5. the schedule queue
insert into public_schedule_dirty (slug) values ('c135a-1'), ('c135a-2'), ('c135a-gone') on conflict do nothing;
select rebuild_dirty_public_schedules();
select expect_eq('5a the queue is empty', (select count(*)::text from public_schedule_dirty), '0');
select expect_eq('5b both studios are built', (select count(*)::text from public_schedule_cache where slug in ('c135a-1', 'c135a-2')), '2');
select expect_eq('5c an empty queue rebuilds nothing', rebuild_dirty_public_schedules() ->> 'rebuilt', '0');

-- ---------------------------------------------------------------- 6. grants
select expect_eq('6 closed to anon and to every sign-in', (select string_agg(p.proname, ',') from pg_proc p
  where p.proname in ('push_broadcast_fire_run', 'notify_open_shifts', 'sweep_commitments', 'rebuild_dirty_public_schedules')
    and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))), null);
\echo 'safe writes: done'
