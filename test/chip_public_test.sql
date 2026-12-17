-- Decision 22 (h) (Step 14e): public_schedule returns the same chip as the member
-- app for every state. The table is test/chip-states.json, the same file the
-- node test runs memberClassChip against, so the SQL and the app cannot drift.
-- UUID space 14e0. Run from the repository root (run-suites does).
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %  (got true)', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;

-- =============================================================================
-- 1. member_chip gives every state's settled words and tone (the shared table).
-- =============================================================================
\set states `cat test/chip-states.json`
select set_config('t.states', :'states', false);
do $$
declare st jsonb; c jsonb; n int := 0;
begin
  for st in select jsonb_array_elements(current_setting('t.states')::jsonb) loop
    c := member_chip(st ->> 'tier', (st ->> 'paid')::int, (st ->> 'min')::int,
                     (st ->> 'reached')::boolean, (st ->> 'committed')::boolean, (st ->> 'spots')::int,
                     st ->> 'bookBy');
    if (c ->> 'label') is distinct from (st ->> 'label') or (c ->> 'tone') is distinct from (st ->> 'tone') then
      raise exception 'FAIL  1 % : expected %/%, got %/%', st ->> 'name', st ->> 'label', st ->> 'tone',
        c ->> 'label', c ->> 'tone';
    end if;
    n := n + 1;
  end loop;
  if n < 10 then raise exception 'FAIL  1 the shared table did not load (% rows)', n; end if;
  raise notice 'PASS  1 member_chip matches the shared table for all % states', n;
end $$;

-- =============================================================================
-- 2. End to end: the classes a stranger sees through public_schedule carry the
--    chip the member app draws for the same class.
-- =============================================================================
insert into studios (id, name, slug, timezone, currency, country, status, accent_color) values
  ('14e00000-0000-0000-0000-000000000001','Chip Studio','chip14e','Asia/Manila','PHP','PH','active','#F0127A');
insert into studio_settings (studio_id, require_waiver, guarantees_enabled, flex_enabled, flex_min_bookings)
  values ('14e00000-0000-0000-0000-000000000001', false, true, true, 2);
insert into locations (id, studio_id, name, is_primary) values
  ('14e00000-0000-0000-0000-00000000000a','14e00000-0000-0000-0000-000000000001','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('14e00000-0000-0000-0000-00000000b001','14e00000-0000-0000-0000-000000000001','14e00000-0000-0000-0000-00000000000a','Studio',6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('14e00000-0000-0000-0000-0000000c0001','14e00000-0000-0000-0000-000000000001','Reformer',50,6);
insert into members (id, studio_id, first_name, last_name, email, status)
  select ('14e00000-0000-0000-0000-0000000d00' || lpad(g::text, 2, '0'))::uuid,
         '14e00000-0000-0000-0000-000000000001', 'M' || g, 'Chip', 'm' || g || '@chip14e.example.com', 'active'
    from generate_series(1, 20) g;

-- One class per state, an hour apart tomorrow (studio time), 6 places each.
create or replace function t_occ(p_n int, p_name text, p_tier text, p_min int, p_booked int, p_reached boolean)
returns uuid language plpgsql as $$
declare v uuid := ('14e00000-0000-0000-0000-0000000e00' || lpad(p_n::text, 2, '0'))::uuid; i int;
        v_at timestamptz := (((now() at time zone 'Asia/Manila')::date + 1) + make_time(6 + p_n, 0, 0)) at time zone 'Asia/Manila';
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, booked_count,
                                 starts_at, ends_at, status, flex, minimum_bookings, guarantee_tier, flex_reached_minimum_at)
  values (v, '14e00000-0000-0000-0000-000000000001', '14e00000-0000-0000-0000-00000000000a',
          '14e00000-0000-0000-0000-0000000c0001', '14e00000-0000-0000-0000-00000000b001', p_name, 6, 0,
          v_at, v_at + interval '50 min', 'scheduled', p_tier = 'flex', case when p_tier = 'flex' then p_min end,
          p_tier::guarantee_tier, case when p_reached then now() end);
  for i in 1 .. p_booked loop
    insert into bookings (studio_id, occurrence_id, member_id, status, payment_source)
    values ('14e00000-0000-0000-0000-000000000001', v,
            ('14e00000-0000-0000-0000-0000000d00' || lpad((p_n * 3 + i)::text, 2, '0'))::uuid, 'booked', 'comp');
  end loop;
  update class_occurrences set booked_count = p_booked where id = v;
  return v;
end $$;
select t_occ(1, 'Core open',      'core', null, 0, false);
select t_occ(2, 'Core last',      'core', null, 5, false);
select t_occ(3, 'Flex empty',     'flex', 2,    0, false);
select t_occ(4, 'Flex one',       'flex', 3,    1, false);
select t_occ(5, 'Flex confirmed', 'flex', 2,    2, true);
delete from public_schedule_cache where true;

do $$
declare c jsonb; v_app jsonb; n int := 0;
begin
  for c in select jsonb_array_elements(public_schedule('chip14e') -> 'classes') loop
    if c ->> 'class_name' is null then continue; end if;
    -- What the member app computes for the same class (memberClassChip's inputs).
    v_app := member_chip(case when (c ->> 'flex')::boolean then 'flex' else c ->> 'tier' end,
                         coalesce((c ->> 'paid_count')::int, 0), coalesce((c ->> 'min_bookings')::int, 0),
                         coalesce((c ->> 'reached_minimum')::boolean, false), coalesce((c ->> 'committed')::boolean, false),
                         (c ->> 'spaces_left')::int, c ->> 'book_by');
    if (c ->> 'chip') is distinct from (v_app ->> 'label') then
      raise exception 'FAIL  2 % : public chip % but the app reads %', c ->> 'class_name', c ->> 'chip', v_app ->> 'label';
    end if;
    n := n + 1;
  end loop;
  if n <> 5 then raise exception 'FAIL  2 expected 5 public classes, got %', n; end if;
  raise notice 'PASS  2 every public class carries the app''s chip (% classes)', n;
end $$;
select expect_text('2 core with places reads Always runs',
  (select c ->> 'chip' from jsonb_array_elements(public_schedule('chip14e') -> 'classes') c where c ->> 'class_name' = 'Reformer' and c ->> 'id' = '14e00000-0000-0000-0000-0000000e0001'), 'Always runs');
select expect_text('2 core with one place reads Last spot',
  (select c ->> 'chip' from jsonb_array_elements(public_schedule('chip14e') -> 'classes') c where c ->> 'id' = '14e00000-0000-0000-0000-0000000e0002'), 'Last spot');
select expect_text('2 flex with nobody booked reads Spots open',
  (select c ->> 'chip' from jsonb_array_elements(public_schedule('chip14e') -> 'classes') c where c ->> 'id' = '14e00000-0000-0000-0000-0000000e0003'), 'Spots open');
select expect_text('2 flex 1 of 3 reads 2 more to go',
  (select c ->> 'chip' from jsonb_array_elements(public_schedule('chip14e') -> 'classes') c where c ->> 'id' = '14e00000-0000-0000-0000-0000000e0004'), '2 more to go');
select expect_text('2 flex at its minimum reads ✓ Class confirmed',
  (select c ->> 'chip' from jsonb_array_elements(public_schedule('chip14e') -> 'classes') c where c ->> 'id' = '14e00000-0000-0000-0000-0000000e0005'), '✓ Class confirmed');
select expect_text('2 the tone travels too',
  (select c ->> 'chip_tone' from jsonb_array_elements(public_schedule('chip14e') -> 'classes') c where c ->> 'id' = '14e00000-0000-0000-0000-0000000e0002'), 'scarce');
select expect_true('2 public_schedule is still anon-reachable',
  has_function_privilege('anon', 'public_schedule(text, integer)', 'execute'));
select expect_true('2 member_chip is not anon-reachable',
  not has_function_privilege('anon', 'member_chip(text, integer, integer, boolean, boolean, integer, text)', 'execute'));

\echo 'chip_public_test: all assertions passed'
