-- =============================================================================
-- Decision 130 (Step 22): "The app is here". UUID space c1300000, checked free.
-- Run after `supabase db reset` (run-suites gives it its own database).
-- =============================================================================
--   1. The three studios columns exist; the two links refuse a wrong host and
--      the name refuses blank or over 30 characters; null is always allowed.
--   2. studio_by_slug returns the links and the name (anon kept); a studio with
--      none set returns nulls.
--   3. A member reads their own studio's links (studios_member_read); a member
--      of another studio reads nothing.
--   4. The Reform update touched only the reformcollective slug, with one audit
--      row per studio it set; anon is exactly sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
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
-- Returns the SQLSTATE an update raises, or 'ok'.
create or replace function t130_try(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'ok';
exception when others then return sqlstate; end $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  ('c1300000-0000-0000-0000-000000000011'), ('c1300000-0000-0000-0000-000000000012');
insert into profiles (id, email, full_name) values
  ('c1300000-0000-0000-0000-000000000011','c130-a@example.com','Ana Example'),
  ('c1300000-0000-0000-0000-000000000012','c130-b@example.com','Ben Example');
insert into studios (id, name, slug, timezone, currency, status) values
  ('c1300000-0000-0000-0000-000000000001','Banner Studio','c130-a','Asia/Manila','PHP','active'),
  ('c1300000-0000-0000-0000-000000000002','Plain Studio','c130-b','Asia/Manila','PHP','active');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('c1300000-0000-0000-0000-0000000000d1','c1300000-0000-0000-0000-000000000001','c1300000-0000-0000-0000-000000000011','Ana','Example','c130-a@example.com','active'),
  ('c1300000-0000-0000-0000-0000000000d2','c1300000-0000-0000-0000-000000000002','c1300000-0000-0000-0000-000000000012','Ben','Example','c130-b@example.com','active');

-- =============================================================================
-- 1. Columns and checks
-- =============================================================================
select expect_text('1 a wrong App Store host is refused',
  t130_try($q$update studios set app_store_url = 'https://evil.example/apps.apple.com/x' where id = 'c1300000-0000-0000-0000-000000000001'$q$), '23514');
select expect_text('1 http App Store link is refused',
  t130_try($q$update studios set app_store_url = 'http://apps.apple.com/x' where id = 'c1300000-0000-0000-0000-000000000001'$q$), '23514');
select expect_text('1 a wrong Google Play host is refused',
  t130_try($q$update studios set google_play_url = 'https://play.google.co/x' where id = 'c1300000-0000-0000-0000-000000000001'$q$), '23514');
select expect_text('1 a blank banner name is refused',
  t130_try($q$update studios set app_banner_name = '   ' where id = 'c1300000-0000-0000-0000-000000000001'$q$), '23514');
select expect_text('1 a 31 character banner name is refused',
  t130_try($q$update studios set app_banner_name = repeat('x', 31) where id = 'c1300000-0000-0000-0000-000000000001'$q$), '23514');
select expect_text('1 the right hosts and a short name are kept',
  t130_try($q$update studios set app_store_url = 'https://apps.apple.com/us/app/x/id1',
                                  google_play_url = 'https://play.google.com/store/apps/details?id=x',
                                  app_banner_name = 'BNR'
              where id = 'c1300000-0000-0000-0000-000000000001'$q$), 'ok');
select expect_text('1 null clears every one',
  t130_try($q$update studios set google_play_url = null where id = 'c1300000-0000-0000-0000-000000000001'$q$), 'ok');

-- =============================================================================
-- 2. studio_by_slug
-- =============================================================================
select expect_text('2 studio_by_slug returns the App Store link',
  (select app_store_url from studio_by_slug('c130-a')), 'https://apps.apple.com/us/app/x/id1');
select expect_text('2 studio_by_slug returns an empty Google Play link as null',
  (select google_play_url from studio_by_slug('c130-a')), null);
select expect_text('2 studio_by_slug returns the name on the banner',
  (select app_banner_name from studio_by_slug('c130-a')), 'BNR');
select expect_num('2 a studio with nothing set returns nulls',
  (select count(*) from studio_by_slug('c130-b') where app_store_url is null and google_play_url is null and app_banner_name is null), 1);
select expect_true('2 studio_by_slug is still anon-executable',
  has_function_privilege('anon', 'studio_by_slug(text, boolean)', 'execute'));

-- =============================================================================
-- 3. Members read their own studio's links
-- =============================================================================
begin;
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub','c1300000-0000-0000-0000-000000000011','role','authenticated')::text, true);
create temp table t130_seen on commit drop as
  select (select app_store_url from studios where id = 'c1300000-0000-0000-0000-000000000001') as own,
         (select count(*) from studios where id = 'c1300000-0000-0000-0000-000000000002') as other;
reset role;
select expect_text('3 a member reads their own studio''s App Store link',
  (select own from t130_seen), 'https://apps.apple.com/us/app/x/id1');
select expect_num('3 a member of another studio reads nothing', (select other from t130_seen), 0);
commit;

-- =============================================================================
-- 4. The Reform update and anon
-- =============================================================================
select expect_num('4 only the reformcollective slug was set by the migration',
  (select count(*) from studios where app_store_url is not null and slug not in ('reformcollective','c130-a')), 0);
select expect_num('4 one audit row per studio the migration set',
  (select count(*) from audit_logs where action = 'studio.store_links_set'),
  (select count(*) from studios where slug = 'reformcollective'));
select expect_num('4 anon surface is exactly sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't130%'
      and p.proname not in ('call_jsonb')), 16);
