-- =============================================================================
-- Decision 123: the public schedule never fails for a visitor. UUID space: 1230
--
-- The warm job rebuilds every active studio before the 5-minute expiry; a 22 (g)
-- change marks the studio and the 10-second job rebuilds it; the alarm sends one
-- email an hour while failing and one on recovery; the jobs are service-only and
-- scheduled.
-- =============================================================================
\set A  '''12300000-0000-0000-0000-000000000001'''
\set B  '''12300000-0000-0000-0000-000000000002'''
\set UO '''12300000-0000-0000-0000-0000000000f1'''
\set OCC '''12300000-0000-0000-0000-0000000c0001'''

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
create or replace function expect_raises(label text, sql text, code text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL  %  expected %, nothing raised', label, code;
exception when others then
  if sqlstate = code then raise notice 'PASS  %  (got %)', label, code;
  else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if;
end $$;

insert into auth.users (id) values (:UO);
insert into profiles (id, email) values (:UO, '1230-owner@example.com');
insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Warm A','warm-a','Asia/Manila','PHP','active'),
  (:B,'Warm B','warm-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id) values (:A), (:B);
insert into locations (id, studio_id, name, is_primary) values
  ('12300000-0000-0000-0000-00000000000a',:A,'Main',true);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('12300000-0000-0000-0000-0000000005f1',:A,:UO,'1230-owner@example.com','owner');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('12300000-0000-0000-0000-0000000000c1',:A,'Reformer',50,6);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('12300000-0000-0000-0000-00000000b0a1',:A,'12300000-0000-0000-0000-00000000000a','Room 1',6);
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, name, starts_at, ends_at, capacity, status)
values (:OCC,:A,'12300000-0000-0000-0000-0000000000c1','12300000-0000-0000-0000-00000000b0a1','12300000-0000-0000-0000-00000000000a',
        'Reformer Flow', now() + interval '2 days', now() + interval '2 days 50 minutes', 6, 'scheduled');

-- =============================================================================
-- 1. The warm job rebuilds before the expiry.
-- =============================================================================
delete from public_schedule_cache where slug in ('warm-a','warm-b');
select expect_true('the warm job reports rebuilds', (warm_public_schedules()->>'rebuilt')::int >= 2);
select expect_true('studio A has a fresh copy',
  exists (select 1 from public_schedule_cache where slug = 'warm-a' and computed_at > now() - interval '1 minute'));
select expect_true('studio B has a fresh copy',
  exists (select 1 from public_schedule_cache where slug = 'warm-b' and computed_at > now() - interval '1 minute'));
-- An old copy is replaced, not left to expire.
update public_schedule_cache set computed_at = now() - interval '4 minutes 30 seconds' where slug = 'warm-a';
select warm_public_schedules() as _;
select expect_true('an aging copy is rebuilt before it expires',
  exists (select 1 from public_schedule_cache where slug = 'warm-a' and computed_at > now() - interval '1 minute'));
select expect_true('the warm job runs every 4 minutes',
  exists (select 1 from cron.job where jobname = 'studiior-public-schedule-warm' and schedule = '*/4 * * * *'));
select expect_true('the dirty job runs every 10 seconds',
  exists (select 1 from cron.job where jobname = 'studiior-public-schedule-dirty' and schedule = '10 seconds'));
select expect_true('the alarm runs at :07, :22, :37 and :52 (123 (a))',
  exists (select 1 from cron.job where jobname = 'studiior-public-schedule-alarm' and schedule = '7,22,37,52 * * * *'));

-- =============================================================================
-- 2. A change clears the cache, marks the studio, and the rebuild refills it.
-- =============================================================================
delete from public_schedule_dirty;
update class_occurrences set capacity = 5 where id = :OCC;
-- Decision 123 (a): the change no longer empties the cache; the old copy stays
-- readable until the rebuild swaps it in one step.
select expect_num('the change leaves A''s old copy readable', (select count(*) from public_schedule_cache where slug = 'warm-a'), 1);
select expect_true('and it is still the old copy until the rebuild',
  exists (select 1 from public_schedule_cache where slug = 'warm-a'
           and (payload->'classes'->0->>'capacity')::int = 6));
select expect_true('and marked A for a rebuild', exists (select 1 from public_schedule_dirty where slug = 'warm-a'));
select expect_true('B''s copy is untouched', exists (select 1 from public_schedule_cache where slug = 'warm-b'));
select rebuild_dirty_public_schedules() as _;
select expect_true('the rebuild refilled A',
  exists (select 1 from public_schedule_cache where slug = 'warm-a'
           and (payload->'classes'->0->>'capacity')::int = 5));
select expect_num('and cleared the mark', (select count(*) from public_schedule_dirty where slug = 'warm-a'), 0);

-- =============================================================================
-- 3. The alarm: once an hour while failing, once on recovery.
-- =============================================================================
create temp table t0 as select now() as at;
select public_schedule_alarm_record_run(:A, false, null, 'it timed out', 'http', (select at from t0)) as _;
select expect_num('first failure: one alert',
  (select count(*) from notifications where studio_id = :A and template_key = 'public_schedule_alert'), 1);
select public_schedule_alarm_record_run(:A, true, 2600, null, 'http', (select at from t0) + interval '15 minutes') as _;
select expect_num('still failing (slow) 15 minutes later: no second alert',
  (select count(*) from notifications where studio_id = :A and template_key = 'public_schedule_alert'), 1);
select public_schedule_alarm_record_run(:A, false, null, 'it timed out', 'http', (select at from t0) + interval '45 minutes') as _;
select expect_num('45 minutes in: still one alert',
  (select count(*) from notifications where studio_id = :A and template_key = 'public_schedule_alert'), 1);
select public_schedule_alarm_record_run(:A, false, null, 'it timed out', 'http', (select at from t0) + interval '61 minutes') as _;
select expect_num('an hour in: a second alert',
  (select count(*) from notifications where studio_id = :A and template_key = 'public_schedule_alert'), 2);
select public_schedule_alarm_record_run(:A, true, 300, null, 'http', (select at from t0) + interval '75 minutes') as _;
select expect_num('back to normal: one recovery email',
  (select count(*) from notifications where studio_id = :A and template_key = 'public_schedule_recovered'), 1);
select public_schedule_alarm_record_run(:A, true, 280, null, 'http', (select at from t0) + interval '90 minutes') as _;
select expect_num('still fine: no second recovery email',
  (select count(*) from notifications where studio_id = :A and template_key = 'public_schedule_recovered'), 1);
select expect_true('the alert goes to the owner''s login',
  (select bool_and(user_id = '12300000-0000-0000-0000-0000000000f1') from notifications
    where studio_id = :A and template_key in ('public_schedule_alert','public_schedule_recovered')));
select expect_true('health is not failing now', (select not failing from public_schedule_health where studio_id = :A));
-- Over 2 s counts as a failure even with HTTP 200.
select public_schedule_alarm_record_run(:B, true, 2100, null, 'http') as _;
select expect_true('over 2 s is a failure', (select failing from public_schedule_health where studio_id = :B));

-- Rendered with nothing left over.
do $$
declare r record; o record;
begin
  for r in select id, template_key from notifications
            where studio_id = '12300000-0000-0000-0000-000000000001'
              and template_key in ('public_schedule_alert','public_schedule_recovered') loop
    select * into o from render_notification(r.id);
    if position('{' in coalesce(o.text_body,'')) > 0 then raise exception 'FAIL  % left a token', r.template_key; end if;
  end loop;
  raise notice 'PASS  the alarm emails render with no token left';
end $$;

-- In-database mode (no publishable key stored): the sweep checks each studio.
select expect_true('the sweep checks in the database when no key is stored',
  (sweep_public_schedule_alarm()->>'checked_in_db')::int >= 2);
select expect_true('and records a mode', (select last_mode = 'sql' from public_schedule_health where studio_id = :A));

-- =============================================================================
-- 4. Every job is service-only; anon stays fifteen.
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"12300000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select expect_raises('a signed-in user cannot run the warm job', 'select warm_public_schedules()', '42501');
select expect_raises('a signed-in user cannot run the alarm', 'select sweep_public_schedule_alarm()', '42501');
select expect_raises('a signed-in user cannot rebuild a studio', $q$select public_schedule_rebuild_run('warm-a')$q$, '42501');
reset role;
select set_config('request.jwt.claims', '', false);
select expect_num('anon surface is exactly fifteen',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%'), 15);

select 'schedule_never_fails_test: ALL PASSED' as result;
