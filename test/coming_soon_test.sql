-- =============================================================================
-- Step 26: Decision 132 (a), the Coming soon card on /buy, and the Decision 131
-- placement note. UUID space c132a000, checked free.
-- Run after `supabase db reset` (run-suites gives it its own database).
-- =============================================================================
--   1. studio_by_slug (anon) carries sale_starts_at and sale_ends_at for every
--      plan, and start_price (the price at the start) only while it is ahead;
--      a promotion that begins with the window shows in start_price.
--   2. A plan with no window carries nulls and is otherwise unchanged.
--   3. Once the start passes, start_price is gone and sale_line is null.
--   4. The failed-charge and invite links point to How you pay.
--   5. studio_by_slug keeps its grants; anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'BAD  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %  (got true)', label;
  else raise exception 'BAD  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
-- studio_by_slug's buy list as anon would read it.
create or replace function t132a_plan(p_id uuid) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  set local role anon;
  select x into r from studio_by_slug('c132a-s', true) s, jsonb_array_elements(s.buy -> 'plans') x
   where x ->> 'id' = p_id::text;
  reset role;
  return r;
end $$;

\set S '''c132a000-0000-0000-0000-000000000001'''

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Soon Studio', 'c132a-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, time_format) values (:S, '12h');

-- Soon: on sale from midnight Manila in ten days to 23:59 that day.
-- Promo: the same window, with a 20% promotion that begins that day.
-- Live: no window. Gone: ended yesterday.
insert into membership_plans (id, studio_id, name, badge, description, type, price_cents, currency, credits, validity_days, visibility, status, sale_starts_at, sale_ends_at) values
  ('c132a000-0000-0000-0000-0000000000b1', :S, '12 Classes for the Price of 10', '12.12 Flash Deal', 'Flash sale, today only!
Get 12 classes.', 'class_pack', 850000, 'PHP', 12, 60, 'public', 'active',
   ((current_date + 10)::timestamp at time zone 'Asia/Manila'),
   ((current_date + 10)::timestamp + interval '23 hours 59 minutes') at time zone 'Asia/Manila'),
  ('c132a000-0000-0000-0000-0000000000b2', :S, 'Promo Pack', null, null, 'class_pack', 500000, 'PHP', 5, 30, 'public', 'active',
   ((current_date + 10)::timestamp at time zone 'Asia/Manila'),
   ((current_date + 11)::timestamp at time zone 'Asia/Manila')),
  ('c132a000-0000-0000-0000-0000000000b3', :S, 'Live Pack', null, null, 'class_pack', 300000, 'PHP', 3, 30, 'public', 'active', null, null),
  ('c132a000-0000-0000-0000-0000000000b4', :S, 'Gone Pack', null, null, 'class_pack', 300000, 'PHP', 3, 30, 'public', 'active',
   now() - interval '3 days', now() - interval '1 day');
insert into plan_promotions (studio_id, name, pct, starts_on, ends_on, plan_ids) values
  (:S, 'Launch', 20, current_date + 10, current_date + 11, array['c132a000-0000-0000-0000-0000000000b2'::uuid]);

-- 1. The window and the price at the start
select expect_true('1 a coming-soon plan carries its sale start',
  (t132a_plan('c132a000-0000-0000-0000-0000000000b1') ->> 'sale_starts_at')::timestamptz
    = ((current_date + 10)::timestamp at time zone 'Asia/Manila'));
select expect_true('1 and its sale end',
  (t132a_plan('c132a000-0000-0000-0000-0000000000b1') ->> 'sale_ends_at')::timestamptz
    = ((current_date + 10)::timestamp + interval '23 hours 59 minutes') at time zone 'Asia/Manila');
select expect_num('1 start_price is the list price with no promotion',
  (t132a_plan('c132a000-0000-0000-0000-0000000000b1') -> 'start_price' ->> 'price_cents')::bigint, 850000);
select expect_text('1 it still carries the starts sentence for /buy/{plan}',
  left(t132a_plan('c132a000-0000-0000-0000-0000000000b1') ->> 'sale_line', 17), 'This offer starts');
select expect_num('1 a promotion beginning with the window shows in start_price',
  (t132a_plan('c132a000-0000-0000-0000-0000000000b2') -> 'start_price' ->> 'price_cents')::bigint, 400000);
select expect_num('1 while today''s price is still the list price',
  (t132a_plan('c132a000-0000-0000-0000-0000000000b2') -> 'price' ->> 'price_cents')::bigint, 500000);
select expect_text('1 the description keeps its line break for the first line',
  split_part(t132a_plan('c132a000-0000-0000-0000-0000000000b1') ->> 'description', E'\n', 1), 'Flash sale, today only!');

-- 2. No window: nulls, nothing else changes
select expect_true('2 a plan with no window has no start, end or start_price',
  (select j ->> 'sale_starts_at' is null and j ->> 'sale_ends_at' is null
          and j -> 'start_price' = 'null'::jsonb and j ->> 'sale_line' is null
     from (select t132a_plan('c132a000-0000-0000-0000-0000000000b3') j) x));
select expect_num('2 and keeps today''s price',
  (t132a_plan('c132a000-0000-0000-0000-0000000000b3') -> 'price' ->> 'price_cents')::bigint, 300000);
select expect_text('2 an ended plan still says so (the app drops it)',
  t132a_plan('c132a000-0000-0000-0000-0000000000b4') ->> 'sale_line', 'This offer has ended.');
select expect_true('2 an ended plan has no start_price',
  t132a_plan('c132a000-0000-0000-0000-0000000000b4') -> 'start_price' = 'null'::jsonb);

-- 3. After the start
update membership_plans set sale_starts_at = now() - interval '1 minute'
 where id = 'c132a000-0000-0000-0000-0000000000b1';
select expect_true('3 once the start passes, start_price is gone and the plan is on sale',
  (select j -> 'start_price' = 'null'::jsonb and j ->> 'sale_line' is null
     from (select t132a_plan('c132a000-0000-0000-0000-0000000000b1') j) x));

-- 4. The links point to How you pay
select expect_true('4 the failed-charge email links to How you pay',
  (select prosrc like '%/account/pay#payment-method%' and prosrc not like '%/account/profile%'
     from pg_proc where oid = 'auto_renew_failed_run(uuid, text)'::regprocedure));
select expect_true('4 the invite email links to How you pay',
  (select prosrc like '%/account/pay#payment-method%' and prosrc not like '%/account/profile%'
     from pg_proc where oid = 'sweep_auto_renew()'::regprocedure));

-- 5. Grants
select expect_true('5 studio_by_slug is still anon and authenticated',
  has_function_privilege('anon', 'studio_by_slug(text, boolean)', 'execute')
  and has_function_privilege('authenticated', 'studio_by_slug(text, boolean)', 'execute'));
select expect_true('5 the two re-issued internals stay closed to clients',
  not has_function_privilege('authenticated', 'auto_renew_failed_run(uuid, text)', 'execute')
  and not has_function_privilege('anon', 'sweep_auto_renew()', 'execute'));
select expect_num('5 anon can still reach exactly sixteen functions',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't132a\_%' and p.proname <> 'call_jsonb'), 16);
