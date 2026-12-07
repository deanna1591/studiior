-- =============================================================================
-- Decision 137 (a) (Step 47): a demand action is done once a week.
-- UUID space 137a, checked free. After `supabase db reset`.
--
--  1. A slot acted on this week leaves This week's actions; done_this_week holds
--     one line per slot and action, the latest, with who.
--  2. demand_act refuses a repeat of the same action on the same slot in the
--     same week, "Already done." (PT409), and changes nothing: no audit row, the
--     classes' updated_at unmoved. A different action is not a repeat; last
--     week's action is not a repeat; another scope is still a repeat.
--  3. Outcomes: one entry per week, slot and action, the latest, over two
--     identical rows written straight into the audit log (as on hosted).
--  5. A series that runs on two weekdays changes only the slot's weekday (Make
--     core and Switch to flex), the series row untouched; a one-weekday series
--     still goes through set_series_guarantee and its series row changes.
-- Plus the sheet's inputs (done_all, series_days), the helper closed, anon 16.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$ begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
-- the code AND the sentence
create or replace function expect_refusal(label text, code text, msg text, sql text)
returns void language plpgsql as $$ begin
  begin execute sql; raise exception 'FAIL  %  expected %, no error', label, code;
  exception when others then
    if sqlstate = code and sqlerrm = msg then raise notice 'PASS  %  (% %)', label, code, sqlerrm;
    else raise exception 'FAIL  %  expected % "%", got % (%)', label, code, msg, sqlstate, sqlerrm; end if; end; end $$;

-- --- helpers --------------------------------------------------------------------
create or replace function t37a_w0() returns date language sql stable as $$
  select date_trunc('week', now() at time zone 'Asia/Manila')::date $$;
create or replace function t37a_at(weekoff int, dow int, hr int) returns timestamptz language sql stable as $$
  select ((t37a_w0() + 7 * weekoff + (dow - 1))::timestamp + make_interval(hours => hr)) at time zone 'Asia/Manila' $$;
create or replace function t37a_occ(sid uuid, weekoff int, dow int, hr int) returns uuid language plpgsql as $$
declare v uuid; st timestamptz := t37a_at(weekoff, dow, hr); ser class_series%rowtype;
begin
  select * into ser from class_series where id = sid;
  insert into class_occurrences (studio_id, location_id, class_type_id, room_id, name, capacity, booked_count,
         starts_at, ends_at, status, series_id, instructor_id, flex, guarantee_tier, minimum_bookings, updated_at)
  values (ser.studio_id, ser.location_id, ser.class_type_id, ser.room_id, ser.name, 8, 0, st, st + interval '50 min',
          'scheduled', sid, ser.instructor_id, ser.flex, ser.guarantee_tier, case when ser.flex then 2 end,
          now() - interval '1 day')
  returning id into v;
  return v;
end $$;
create or replace function t37a_audits() returns bigint language sql stable as $$
  select count(*) from audit_logs where studio_id = '137a0000-0000-0000-0000-0000000000a1' and action = 'demand.action' $$;
create or replace function t37a_slot(j jsonb, dow int, hr int) returns jsonb language sql as $$
  select s from jsonb_array_elements(j->'slots') s where (s->>'dow')::int = dow and (s->>'hr')::int = hr limit 1 $$;

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id) values
  ('137a0000-0000-0000-0000-00000000a0a1'),  -- owner
  ('137a0000-0000-0000-0000-00000000a0f1');  -- front desk
insert into profiles (id, email, full_name) values
  ('137a0000-0000-0000-0000-00000000a0a1','own@137a.example','Olive Owner'),
  ('137a0000-0000-0000-0000-00000000a0f1','fd@137a.example','Fran Desk');
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('137a0000-0000-0000-0000-0000000000a1','Once Studio','137a-once','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, flex_min_bookings, core_min_bookings, flex_enabled, guarantees_enabled, opened_on)
values ('137a0000-0000-0000-0000-0000000000a1', 3, 1, true, true, t37a_w0() - 70);
insert into locations (id, studio_id, name, is_primary) values
  ('137a0000-0000-0000-0000-00000000a0cc','137a0000-0000-0000-0000-0000000000a1','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('137a0000-0000-0000-0000-00000000a0dd','137a0000-0000-0000-0000-0000000000a1','137a0000-0000-0000-0000-00000000a0cc','Room',8);
insert into studio_staff (studio_id, user_id, email, role, status) values
  ('137a0000-0000-0000-0000-0000000000a1','137a0000-0000-0000-0000-00000000a0a1','own@137a.example','owner','active'),
  ('137a0000-0000-0000-0000-0000000000a1','137a0000-0000-0000-0000-00000000a0f1','fd@137a.example','front_desk','active');
insert into instructors (id, studio_id, display_name, status, core_classes_per_week) values
  ('137a0000-0000-0000-0000-0000000001a1','137a0000-0000-0000-0000-0000000000a1','Ben Coach','active', 21);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('137a0000-0000-0000-0000-00000000c7a1','137a0000-0000-0000-0000-0000000000a1','Reformer',50,8);

-- Four series, starts_on far out so the generator leaves them alone:
--   S1 Mon 7 flex, one weekday;   S2 Fri+Sat 14 flex (the Reform shape);
--   S3 Tue+Thu 18 core;           S4 Wed 9 flex, only recommended, never acted on.
insert into class_series (id, studio_id, location_id, class_type_id, room_id, name, capacity, duration_minutes,
                          rrule, starts_on, time_of_day, status, instructor_id, guarantee_tier, flex, minimum_bookings)
select ('137a0000-0000-0000-0000-00000000a00' || n)::uuid, '137a0000-0000-0000-0000-0000000000a1',
       '137a0000-0000-0000-0000-00000000a0cc', '137a0000-0000-0000-0000-00000000c7a1',
       '137a0000-0000-0000-0000-00000000a0dd', nm, 8, 50, rr, current_date + 400, make_time(hr, 0, 0), 'active',
       '137a0000-0000-0000-0000-0000000001a1', tier::guarantee_tier, tier = 'flex', 2
  from (values (1, 'S1 Mon 7', 'FREQ=WEEKLY;BYDAY=MO', 7, 'flex'),
               (2, 'S2 Fri Sat 14', 'FREQ=WEEKLY;BYDAY=FR,SA', 14, 'flex'),
               (3, 'S3 Tue Thu 18', 'FREQ=WEEKLY;BYDAY=TU,TH', 18, 'core'),
               (4, 'S4 Wed 9', 'FREQ=WEEKLY;BYDAY=WE', 9, 'flex')) t(n, nm, rr, hr, tier);

do $$
declare k int;
begin
  for k in 1..2 loop
    perform t37a_occ('137a0000-0000-0000-0000-00000000a001', k, 1, 7);
    perform t37a_occ('137a0000-0000-0000-0000-00000000a002', k, 5, 14);
    perform t37a_occ('137a0000-0000-0000-0000-00000000a002', k, 6, 14);
    perform t37a_occ('137a0000-0000-0000-0000-00000000a003', k, 2, 18);
    perform t37a_occ('137a0000-0000-0000-0000-00000000a003', k, 4, 18);
    perform t37a_occ('137a0000-0000-0000-0000-00000000a004', k, 3, 9);
  end loop;
end $$;

-- This week's roll-up is in place (so demand_layer does not recompute), one
-- slot-week per slot last week, and a recommendation per slot.
insert into demand_runs (studio_id, week, ms, slot_weeks, recommendations)
values ('137a0000-0000-0000-0000-0000000000a1', t37a_w0(), 1, 6, 5);
insert into demand_slot_weeks (studio_id, week, dow, hr, type_key, type_name, tier, n_classes, ran, booked, capacity)
select '137a0000-0000-0000-0000-0000000000a1', t37a_w0() - 7, dow, hr, '137a0000-0000-0000-0000-00000000c7a1',
       'Reformer', tier, 1, 1, 3, 8
  from (values (1, 7, 'flex'), (5, 14, 'flex'), (6, 14, 'flex'), (2, 18, 'core'), (4, 18, 'core'), (3, 9, 'flex')) t(dow, hr, tier);
insert into demand_recommendations (studio_id, week, dow, hr, type_key, type_name, rule, evidence)
select '137a0000-0000-0000-0000-0000000000a1', t37a_w0(), dow, hr, '137a0000-0000-0000-0000-00000000c7a1',
       'Reformer', rule, '{"n_weeks":4}'::jsonb
  from (values (1, 7, 'make_core'), (6, 14, 'make_core'), (2, 18, 'flex_it'), (3, 9, 'make_core'), (4, 18, 'flex_it')) t(dow, hr, rule);

-- Last week, the owner switched Tue 18 to flex: an old row this week's press must not trip on.
insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
values ('137a0000-0000-0000-0000-0000000000a1', '137a0000-0000-0000-0000-00000000a0a1', 'demand.action',
        'class_occurrences', null,
        jsonb_build_object('action', 'switch_flex', 'scope', 'series', 'week', t37a_w0() - 7, 'rule', 'flex_it',
          'slot', jsonb_build_object('dow', 2, 'hr', 18, 'type_key', '137a0000-0000-0000-0000-00000000c7a1', 'type_name', 'Reformer')),
        now() - interval '7 days');

-- Two identical rows six weeks back (a double press before this step), one a minute after the other.
insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
select '137a0000-0000-0000-0000-0000000000a1', '137a0000-0000-0000-0000-00000000a0a1', 'demand.action',
       'class_occurrences', null,
       jsonb_build_object('action', 'make_core', 'scope', 'series', 'week', t37a_w0() - 42, 'rule', 'make_core',
         'slot', jsonb_build_object('dow', 3, 'hr', 9, 'type_key', '137a0000-0000-0000-0000-00000000c7a1', 'type_name', 'Reformer')),
       t37a_at(-6, 2, 10) + make_interval(mins => m)
  from generate_series(0, 1) m;

-- the next classes, by slot
select (select id from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a001' order by starts_at limit 1) as s1,
       (select id from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a002'
         and extract(isodow from starts_at at time zone 'Asia/Manila') = 6 order by starts_at limit 1) as s2sat,
       (select id from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a003'
         and extract(isodow from starts_at at time zone 'Asia/Manila') = 2 order by starts_at limit 1) as s3tue,
       (select id from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a003'
         and extract(isodow from starts_at at time zone 'Asia/Manila') = 4 order by starts_at limit 1) as s3thu
\gset

-- =============================================================================
-- 0. Before anything is pressed
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0a1',false);
create temp table l0 on commit preserve rows as select demand_layer('137a0000-0000-0000-0000-0000000000a1') as j;
select expect_num('0a five actions this week before any press', jsonb_array_length((select j from l0)->'actions'), 5);
select expect_num('0b nothing done this week yet', jsonb_array_length((select j from l0)->'done_this_week'), 0);
select expect_text('0c the Fri and Sat series reports both its weekdays',
  (select (t37a_slot(j, 6, 14)->'next'->'series_days')::text from l0), '[5, 6]');
select expect_text('0d a one-weekday series reports one',
  (select (t37a_slot(j, 1, 7)->'next'->'series_days')::text from l0), '[1]');
reset role;

-- =============================================================================
-- 5. A series on two weekdays changes only the slot's weekday
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0a1',false);
create temp table r5 on commit preserve rows as
  select demand_act(:'s2sat', 'make_core', 'series', t37a_w0() + 7) as j;
reset role;
select expect_true('5a Make core on Sat 14 of the Fri and Sat series', ((select j from r5)->>'ok')::boolean);
select expect_true('5b it went the weekday-only way', ((select j from r5)->'result'->>'weekday_only')::boolean);
select expect_num('5c both Saturdays are core',
  (select count(*) from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a002'
     and extract(isodow from starts_at at time zone 'Asia/Manila') = 6 and guarantee_tier = 'core' and not flex), 2);
select expect_num('5d both Fridays are still flex, untouched',
  (select count(*) from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a002'
     and extract(isodow from starts_at at time zone 'Asia/Manila') = 5 and guarantee_tier = 'flex' and flex
     and updated_at < now() - interval '1 hour'), 2);
select expect_text('5e the series row is still flex (so later Fridays are made flex)',
  (select guarantee_tier::text || '/' || flex::text || '/' || coalesce(tier_from::text, 'none')
     from class_series where id = '137a0000-0000-0000-0000-00000000a002'), 'flex/true/none');
select expect_text('5f the result says through the last Saturday on the timetable',
  (select j->'result'->>'through' from r5), (t37a_w0() + 14 + 5)::text);

reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0a1',false);
create temp table r5b on commit preserve rows as
  select demand_act(:'s3tue', 'switch_flex', 'series', t37a_w0() + 7) as j;
reset role;
select expect_true('5g Switch to flex on Tue 18 of the Tue and Thu series, last week''s identical press no bar',
  ((select j from r5b)->>'ok')::boolean);
select expect_num('5h both Tuesdays are flex at the studio flex minimum (3)',
  (select count(*) from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a003'
     and extract(isodow from starts_at at time zone 'Asia/Manila') = 2 and guarantee_tier = 'flex' and flex
     and minimum_bookings = 3), 2);
select expect_num('5i both Thursdays are still core, untouched',
  (select count(*) from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a003'
     and extract(isodow from starts_at at time zone 'Asia/Manila') = 4 and guarantee_tier = 'core'
     and updated_at < now() - interval '1 hour'), 2);
select expect_text('5j the Tue and Thu series row is still core',
  (select guarantee_tier::text from class_series where id = '137a0000-0000-0000-0000-00000000a003'), 'core');

reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0a1',false);
create temp table r5c on commit preserve rows as
  select demand_act(:'s1', 'make_core', 'series', t37a_w0() + 7) as j;
reset role;
select expect_true('5k a one-weekday series goes through set_series_guarantee (no weekday_only)',
  ((select j from r5c)->>'ok')::boolean and (select j from r5c)->'result'->>'weekday_only' is null);
select expect_text('5l and its series row is core from the date',
  (select guarantee_tier::text || '/' || tier_from::text from class_series where id = '137a0000-0000-0000-0000-00000000a001'),
  'core/' || (t37a_w0() + 7)::text);

-- =============================================================================
-- 2. One press per slot, action and week
-- =============================================================================
create temp table snap on commit preserve rows as
  select id, updated_at from class_occurrences where series_id = '137a0000-0000-0000-0000-00000000a001';
select t37a_audits() as audits_before \gset

reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0a1',false);
select expect_refusal('2a Make core again on Mon 7 this week', 'PT409', 'Already done.',
  format($$select demand_act(%L, 'make_core', 'series', %L::date)$$, :'s1', t37a_w0() + 7));
select expect_refusal('2b the same action at class scope is still a repeat', 'PT409', 'Already done.',
  format($$select demand_act(%L, 'make_core', 'class')$$, :'s1'));
reset role;
select expect_num('2c no second audit row', t37a_audits(), :audits_before);
select expect_num('2d the repeat rewrote no class (updated_at unmoved)',
  (select count(*) from class_occurrences o join snap s on s.id = o.id where o.updated_at <> s.updated_at), 0);

reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0a1',false);
select expect_true('2e a different action on the same slot is not a repeat (Hide)',
  (demand_act(:'s1', 'hide', 'class')->>'ok')::boolean);
select expect_true('2f a push is logged once', (demand_act(:'s3thu', 'push', 'class')->>'ok')::boolean);
select expect_refusal('2g and a second push on that slot is a repeat', 'PT409', 'Already done.',
  format($$select demand_act(%L, 'push', 'class')$$, :'s3thu'));
select expect_refusal('2h Switch to flex again on Tue 18', 'PT409', 'Already done.',
  format($$select demand_act(%L, 'switch_flex', 'series')$$, :'s3tue'));
reset role;
select expect_num('2i five rows this week: three tier changes, a hide, a push',
  (select count(*) from audit_logs where studio_id = '137a0000-0000-0000-0000-0000000000a1' and action = 'demand.action'
     and created_at > now() - interval '1 hour'), 5);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0f1',false);
select expect_refusal('2j front desk is still refused before the repeat check', 'PT403', 'only owners and managers change the timetable',
  format($$select demand_act(%L, 'hide', 'class')$$, :'s3thu'));
reset role;

-- =============================================================================
-- 1, 3 and the sheet: what demand_layer returns now
-- =============================================================================
reset role; set role authenticated; select set_config('request.jwt.claim.sub','137a0000-0000-0000-0000-00000000a0a1',false);
create temp table l1 on commit preserve rows as select demand_layer('137a0000-0000-0000-0000-0000000000a1') as j;
reset role;
select expect_text('1a only the slot nobody acted on is left in This week''s actions (Wed 9)',
  (select string_agg((a->>'dow') || '-' || (a->>'hr'), ',') from l1, jsonb_array_elements(j->'actions') a), '3-9');
select expect_num('1b done this week: Sat 14 core, Tue 18 flex, Mon 7 core, Mon 7 hide, Thu 18 push',
  jsonb_array_length((select j from l1)->'done_this_week'), 5);
select expect_text('1c each done line says who', (select string_agg(distinct d->>'who', ',') from l1, jsonb_array_elements(j->'done_this_week') d), 'Olive');
select expect_text('1d the done lines carry their action and slot, in the order pressed',
  (select string_agg((d->>'action') || '@' || (d->'slot'->>'dow') || '-' || (d->'slot'->>'hr'), ',' order by ord)
     from l1, jsonb_array_elements(j->'done_this_week') with ordinality x(d, ord)),
  'make_core@6-14,switch_flex@2-18,make_core@1-7,hide@1-7,push@4-18');
select expect_text('1e the Mon 7 sheet knows both its actions are done',
  (select string_agg(x->>'action', ',' order by x->>'action') from l1, jsonb_array_elements(t37a_slot(j, 1, 7)->'done_all') x),
  'hide,make_core');
select expect_num('3a outcomes: one per week, slot and action (the double press shows once)',
  (select count(*) from l1, jsonb_array_elements(j->'outcomes') o
    where (o->'slot'->>'dow')::int = 3 and (o->'slot'->>'hr')::int = 9 and o->>'action' = 'make_core'), 1);
select expect_true('3b and it is the later of the two',
  (select (o->>'at')::timestamptz = t37a_at(-6, 2, 10) + interval '1 minute'
     from l1, jsonb_array_elements(j->'outcomes') o
    where (o->'slot'->>'dow')::int = 3 and (o->'slot'->>'hr')::int = 9));
select expect_num('3c the two rows are both still in the audit log',
  (select count(*) from audit_logs where studio_id = '137a0000-0000-0000-0000-0000000000a1' and action = 'demand.action'
     and (after->'slot'->>'dow')::int = 3), 2);
select expect_num('3d outcomes hold seven entries: this week''s five, last week''s one, the deduplicated one',
  jsonb_array_length((select j from l1)->'outcomes'), 7);

-- =============================================================================
-- The helper is internal; the surface is unchanged
-- =============================================================================
select expect_true('h1 demand_weekday_tier_run is closed to anon and authenticated',
  not has_function_privilege('anon', 'demand_weekday_tier_run(uuid,int,int,guarantee_tier,int,date)', 'execute')
  and not has_function_privilege('authenticated', 'demand_weekday_tier_run(uuid,int,int,guarantee_tier,int,date)', 'execute'));
select expect_true('h2 demand_act and demand_layer are still authenticated, never anon',
  has_function_privilege('authenticated', 'demand_act(uuid,text,text,date,boolean,uuid[],boolean)', 'execute')
  and not has_function_privilege('anon', 'demand_act(uuid,text,text,date,boolean,uuid[],boolean)', 'execute')
  and has_function_privilege('authenticated', 'demand_layer(uuid)', 'execute')
  and not has_function_privilege('anon', 'demand_layer(uuid)', 'execute'));
select expect_num('h3 anon surface is sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb' and p.proname not like 't37a\_%'), 16);
