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
delete from public_schedule_dirty where true;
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
-- 3. The alarm (123 (b)): an email only for a real outage. Three bad checks in
--    a row send one alert, never repeated; one recovery after an alert; a blip
--    sends nothing; every check is recorded for 7 days.
-- =============================================================================
create temp table t0 as select now() as at;
create or replace function alerts(s uuid) returns bigint language sql as $f$
  select count(*) from notifications where studio_id = s and template_key = 'public_schedule_alert' $f$;
create or replace function recoveries(s uuid) returns bigint language sql as $f$
  select count(*) from notifications where studio_id = s and template_key = 'public_schedule_recovered' $f$;
select public_schedule_alarm_record_run(:A, false, null, 'it timed out', 'http', (select at from t0)) as _;
select expect_num('one bad check: nothing sent', alerts(:A), 0);
select public_schedule_alarm_record_run(:A, true, 2600, null, 'http', (select at from t0) + interval '15 minutes') as _;
select expect_num('two bad checks (one slow): still nothing', alerts(:A), 0);
select public_schedule_alarm_record_run(:A, false, null, 'it timed out', 'http', (select at from t0) + interval '30 minutes') as _;
select expect_num('the third bad check in a row sends one alert', alerts(:A), 1);
select public_schedule_alarm_record_run(:A, false, null, 'it timed out', 'http', (select at from t0) + interval '45 minutes') as _;
select public_schedule_alarm_record_run(:A, false, null, 'it timed out', 'http', (select at from t0) + interval '95 minutes') as _;
select public_schedule_alarm_record_run(:A, true, 3100, null, 'http', (select at from t0) + interval '150 minutes') as _;
select expect_num('further bad checks send nothing, not even hourly', alerts(:A), 1);
select expect_num('no recovery while it is down', recoveries(:A), 0);
select public_schedule_alarm_record_run(:A, true, 300, null, 'http', (select at from t0) + interval '165 minutes') as _;
select expect_num('the first good check after an alert sends one recovery', recoveries(:A), 1);
select public_schedule_alarm_record_run(:A, true, 280, null, 'http', (select at from t0) + interval '180 minutes') as _;
select expect_num('still fine: no second recovery', recoveries(:A), 1);
-- A blip: one or two bad checks, then good, send nothing at all.
select public_schedule_alarm_record_run(:A, true, 4700, null, 'http', (select at from t0) + interval '195 minutes') as _;
select public_schedule_alarm_record_run(:A, true, 250, null, 'http', (select at from t0) + interval '210 minutes') as _;
select public_schedule_alarm_record_run(:A, false, null, 'no answer', 'http', (select at from t0) + interval '225 minutes') as _;
select public_schedule_alarm_record_run(:A, false, null, 'no answer', 'http', (select at from t0) + interval '240 minutes') as _;
select public_schedule_alarm_record_run(:A, true, 260, null, 'http', (select at from t0) + interval '255 minutes') as _;
select expect_num('a blip sends no alert', alerts(:A), 1);
select expect_num('and no recovery', recoveries(:A), 1);
select expect_true('the alert goes to the owner''s login',
  (select bool_and(user_id = '12300000-0000-0000-0000-0000000000f1') from notifications
    where studio_id = :A and template_key in ('public_schedule_alert','public_schedule_recovered')));
select expect_true('the alert reads "Your website schedule is down" and the recovery "is back"',
  (select bool_and(case n.template_key when 'public_schedule_alert' then o.subject = 'Your website schedule is down'
                                       else o.subject = 'Your website schedule is back' end)
     from notifications n, render_notification(n.id) o
    where n.studio_id = :A and n.template_key in ('public_schedule_alert','public_schedule_recovered')));
select expect_true('health is not failing now', (select not failing and bad_streak = 0 and not alerted
                                                  from public_schedule_health where studio_id = :A));
select expect_num('every check is recorded', (select count(*) from public_schedule_checks where studio_id = :A), 13);
select expect_text('the 7-day reader says ok, slow and failed',
  (select string_agg(distinct x ->> 'result', ',' order by x ->> 'result')
     from jsonb_array_elements(public_schedule_checks_recent(:A)) x), 'failed,ok,slow');
select public_schedule_alarm_record_run(:A, true, 200, null, 'http', (select at from t0) + interval '8 days') as _;
select expect_num('checks older than 7 days are dropped',
  (select count(*) from public_schedule_checks where studio_id = :A), 1);
-- Over 2 s counts as a failure even with HTTP 200.
select public_schedule_alarm_record_run(:B, true, 2100, null, 'http') as _;
select expect_true('over 2 s is a failure', (select failing from public_schedule_health where studio_id = :B));
select expect_num('but one slow check emails nobody', alerts(:B), 0);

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
-- 4. Every job is service-only; anon is sixteen (Decision 125).
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"12300000-0000-0000-0000-0000000000f1","role":"authenticated"}', false);
select expect_raises('a signed-in user cannot run the warm job', 'select warm_public_schedules()', '42501');
select expect_raises('a signed-in user cannot run the alarm', 'select sweep_public_schedule_alarm()', '42501');
select expect_raises('a signed-in user cannot read the checks of a studio they do not run',
  $q$select public_schedule_checks_recent('12300000-0000-0000-0000-000000000002')$q$, 'PT403');
select expect_raises('a signed-in user cannot rebuild a studio', $q$select public_schedule_rebuild_run('warm-a')$q$, '42501');
reset role;
select set_config('request.jwt.claims', '', false);
select expect_num('anon surface is exactly sixteen',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not in ('alerts','recoveries')), 16);

select 'schedule_never_fails_test: ALL PASSED' as result;
