-- =============================================================================
-- public_schedule(slug) — the tenth pre-login surface (migration 147)
-- =============================================================================
-- UUID space ec40, checked free. Run after `supabase db reset`.
--
-- The endpoint a studio embeds on its marketing site. It is ANON, so the whole
-- test is about what a stranger may and may not see:
--   * published months only (Decision 25) — an unpublished month is absent;
--   * no member data — a booked member's name is nowhere in the payload;
--   * a cancelled or not-running class is absent, like the member app;
--   * instructor FIRST NAME and photo only — no surname, no bio, no contact;
--   * spaces derived from capacity and booked_count, clamped;
--   * two studios return their own schedules;
--   * it is anon-reachable AND the anon surface is now exactly TEN, no more.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_false(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual is not null and not actual then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected false, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;

-- --- Fixtures ----------------------------------------------------------------
-- Two Prague studios. A does not use publication (everything published); B does.
insert into studios (id, name, slug, timezone, currency, status, accent_color, theme_preset, logo_url) values
  ('ec40ec40-0000-0000-0000-0000000000a1','Alpha Studio','ec40-alpha','Europe/Prague','CZK','active','#123456','warm','alpha/logo.png'),
  ('ec40ec40-0000-0000-0000-0000000000b1','Bravo Studio','ec40-bravo','Europe/Prague','CZK','active','#ABCDEF','calm',null);
insert into studio_settings (studio_id) values
  ('ec40ec40-0000-0000-0000-0000000000a1'),
  ('ec40ec40-0000-0000-0000-0000000000b1');
-- B uses publication; its months are drafts until published.
update studio_settings set publication_enabled = true where studio_id = 'ec40ec40-0000-0000-0000-0000000000b1';

insert into locations (id, studio_id, name, is_primary) values
  ('ec40ec40-0000-0000-0000-00000000000a','ec40ec40-0000-0000-0000-0000000000a1','Main',true),
  ('ec40ec40-0000-0000-0000-00000000000b','ec40ec40-0000-0000-0000-0000000000b1','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('ec40ec40-0000-0000-0000-000000ee00a1','ec40ec40-0000-0000-0000-0000000000a1','ec40ec40-0000-0000-0000-00000000000a','Studio A Room',10),
  ('ec40ec40-0000-0000-0000-000000ee00b1','ec40ec40-0000-0000-0000-0000000000b1','ec40ec40-0000-0000-0000-00000000000b','Studio B Room',10);
insert into class_types (id, studio_id, name, description, color, duration_minutes, default_capacity) values
  ('ec40ec40-0000-0000-0000-0000cccc00a1','ec40ec40-0000-0000-0000-0000000000a1','Alpha Flow','Alpha class description.','#2F4F4F',50,10),
  ('ec40ec40-0000-0000-0000-0000cccc00b1','ec40ec40-0000-0000-0000-0000000000b1','Bravo Barre','Bravo class description.','#B85C38',45,10);
-- Instructor: FIRST name must survive, surname and bio must NOT appear anywhere.
insert into instructors (id, studio_id, display_name, bio) values
  ('ec40ec40-0000-0000-0000-0000dddd00a1','ec40ec40-0000-0000-0000-0000000000a1','Xavier SURNAMELEAK','BIOLEAK should never be public.'),
  ('ec40ec40-0000-0000-0000-0000dddd00b1','ec40ec40-0000-0000-0000-0000000000b1','Yolanda Bravoson',null);

-- A member of studio A with a DISTINCTIVE name, booked into a returned class,
-- so "no member data" is a real test rather than a vacuous one.
insert into members (id, studio_id, first_name, last_name, email, joined_on, status) values
  ('ec40ec40-0000-0000-0000-00000aaaa0a1'::uuid,'ec40ec40-0000-0000-0000-0000000000a1','MEMBERLEAK','Nope','ec40-m1@example.com', current_date-10,'active');

-- Occurrences in the window (2 days out, at fixed local hours). All Prague.
-- A1: normal, one seat taken (spaces 9). A2: cancelled. A3: not-running flex.
-- A4: full. B1: in the current local month, publication ON but unpublished.
insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, booked_count,
   starts_at, ends_at, status, cancellation_cause)
values
  ('ec40ec40-0000-0000-0000-00000cccc0a1','ec40ec40-0000-0000-0000-0000000000a1','ec40ec40-0000-0000-0000-00000000000a',
   'ec40ec40-0000-0000-0000-0000cccc00a1','ec40ec40-0000-0000-0000-000000ee00a1','ec40ec40-0000-0000-0000-0000dddd00a1',
   'Alpha Flow',10,1,
   ((current_date+2)+time '07:00') at time zone 'Europe/Prague', ((current_date+2)+time '07:50') at time zone 'Europe/Prague','scheduled',null),
  ('ec40ec40-0000-0000-0000-00000cccc0a2','ec40ec40-0000-0000-0000-0000000000a1','ec40ec40-0000-0000-0000-00000000000a',
   'ec40ec40-0000-0000-0000-0000cccc00a1','ec40ec40-0000-0000-0000-000000ee00a1','ec40ec40-0000-0000-0000-0000dddd00a1',
   'Alpha Flow',10,0,
   ((current_date+2)+time '09:00') at time zone 'Europe/Prague', ((current_date+2)+time '09:50') at time zone 'Europe/Prague','cancelled',null),
  ('ec40ec40-0000-0000-0000-00000cccc0a3','ec40ec40-0000-0000-0000-0000000000a1','ec40ec40-0000-0000-0000-00000000000a',
   'ec40ec40-0000-0000-0000-0000cccc00a1','ec40ec40-0000-0000-0000-000000ee00a1','ec40ec40-0000-0000-0000-0000dddd00a1',
   'Alpha Flow',10,0,
   ((current_date+2)+time '11:00') at time zone 'Europe/Prague', ((current_date+2)+time '11:50') at time zone 'Europe/Prague','cancelled','unmet_minimum'),
  ('ec40ec40-0000-0000-0000-00000cccc0a4','ec40ec40-0000-0000-0000-0000000000a1','ec40ec40-0000-0000-0000-00000000000a',
   'ec40ec40-0000-0000-0000-0000cccc00a1','ec40ec40-0000-0000-0000-000000ee00a1','ec40ec40-0000-0000-0000-0000dddd00a1',
   'Alpha Flow',10,10,
   ((current_date+3)+time '07:00') at time zone 'Europe/Prague', ((current_date+3)+time '07:50') at time zone 'Europe/Prague','scheduled',null),
  ('ec40ec40-0000-0000-0000-00000cccc0b1','ec40ec40-0000-0000-0000-0000000000b1','ec40ec40-0000-0000-0000-00000000000b',
   'ec40ec40-0000-0000-0000-0000cccc00b1','ec40ec40-0000-0000-0000-000000ee00b1','ec40ec40-0000-0000-0000-0000dddd00b1',
   'Bravo Barre',10,2,
   ((current_date+2)+time '18:00') at time zone 'Europe/Prague', ((current_date+2)+time '18:45') at time zone 'Europe/Prague','scheduled',null);

-- The member's booking into A1 (direct, so no book_class side effects).
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at) values
  ('ec40ec40-0000-0000-0000-0000bbbb00a1','ec40ec40-0000-0000-0000-0000000000a1','ec40ec40-0000-0000-0000-00000cccc0a1',
   'ec40ec40-0000-0000-0000-00000aaaa0a1'::uuid,'booked','drop_in', now());

-- Charlie: a studio whose timetable starts 30 days out (opening / sparse), with
-- the one class UNASSIGNED — proves the look-ahead (upcoming) AND that a null
-- instructor is omitted, never advertised. Delta: no classes at all (empty).
insert into studios (id, name, slug, timezone, currency, status) values
  ('ec40ec40-0000-0000-0000-0000000000c1','Charlie Studio','ec40-charlie','Europe/Prague','CZK','active'),
  ('ec40ec40-0000-0000-0000-0000000000d1','Delta Studio','ec40-delta','Europe/Prague','CZK','active');
insert into studio_settings (studio_id) values
  ('ec40ec40-0000-0000-0000-0000000000c1'), ('ec40ec40-0000-0000-0000-0000000000d1');
insert into locations (id, studio_id, name, is_primary) values
  ('ec40ec40-0000-0000-0000-00000000000c','ec40ec40-0000-0000-0000-0000000000c1','Main',true);
insert into class_types (id, studio_id, name, description, color, duration_minutes, default_capacity) values
  ('ec40ec40-0000-0000-0000-0000cccc00c1','ec40ec40-0000-0000-0000-0000000000c1','Charlie Flow','Later.','#654321',50,10);
insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, booked_count, starts_at, ends_at, status)
values
  ('ec40ec40-0000-0000-0000-00000cccc0c1','ec40ec40-0000-0000-0000-0000000000c1','ec40ec40-0000-0000-0000-00000000000c',
   'ec40ec40-0000-0000-0000-0000cccc00c1', null, null, 'Charlie Flow', 10, 0,
   ((current_date+30)+time '09:00') at time zone 'Europe/Prague', ((current_date+30)+time '09:50') at time zone 'Europe/Prague','scheduled');

-- =============================================================================
-- 1. THE ENDPOINT IS ANON-REACHABLE, and returns Alpha's own schedule
-- =============================================================================
set role anon;
select set_config('request.jwt.claim.sub', null, true);

select set_config('t.a', public_schedule('ec40-alpha', 7)::text, false);
select expect_true('anon can read the public schedule',
  (current_setting('t.a')::jsonb ->> 'found')::boolean);
-- A1 and A4 are the only visible ones: A2 (cancelled), A3 (not-running) absent.
select expect_num('Alpha returns its two visible classes (cancelled + not-running absent)',
  jsonb_array_length(current_setting('t.a')::jsonb -> 'classes'), 2);

-- The cancelled and not-running ids must not be anywhere in the payload.
select expect_false('the cancelled class is absent',
  current_setting('t.a') like '%ec40ec40-0000-0000-0000-00000cccc0a2%');
select expect_false('the not-running flex class is absent',
  current_setting('t.a') like '%ec40ec40-0000-0000-0000-00000cccc0a3%');

-- =============================================================================
-- 2. NO MEMBER DATA, and spaces derived from capacity - booked_count
-- =============================================================================
select expect_false('the booked member name is NOT in the payload',
  current_setting('t.a') like '%MEMBERLEAK%');
-- A1: capacity 10, one booked -> 9 spaces, not full.
select set_config('t.a1', (
  select c::text from jsonb_array_elements(current_setting('t.a')::jsonb -> 'classes') c
   where c ->> 'id' = 'ec40ec40-0000-0000-0000-00000cccc0a1'), false);
select expect_num('A1 spaces_left = capacity - booked_count',
  (current_setting('t.a1')::jsonb ->> 'spaces_left')::bigint, 9);
select expect_false('A1 is not full', (current_setting('t.a1')::jsonb ->> 'full')::boolean);

-- A4: full house -> full true, spaces clamped to 0. A "full 7am" still shows.
select set_config('t.a4', (
  select c::text from jsonb_array_elements(current_setting('t.a')::jsonb -> 'classes') c
   where c ->> 'id' = 'ec40ec40-0000-0000-0000-00000cccc0a4'), false);
select expect_true('A4 (full house) still appears', current_setting('t.a4') is not null);
select expect_true('A4 reads full', (current_setting('t.a4')::jsonb ->> 'full')::boolean);
select expect_num('A4 spaces clamped to 0', (current_setting('t.a4')::jsonb ->> 'spaces_left')::bigint, 0);

-- =============================================================================
-- 3. INSTRUCTOR: first name and photo only — no surname, no bio, no contact
-- =============================================================================
select expect_text('instructor first name only',
  current_setting('t.a1')::jsonb ->> 'instructor_first_name', 'Xavier');
select expect_false('the surname never appears', current_setting('t.a') like '%SURNAMELEAK%');
select expect_false('the bio never appears', current_setting('t.a') like '%BIOLEAK%');

-- =============================================================================
-- 3b. Decision 51: public_instructor_name = 'full' names the whole display_name
--     on the website schedule; 'first' (the default) keeps the first word.
-- =============================================================================
-- Writes and direct studio_settings reads need a privileged role; this section
-- sits inside the suite's `set role anon` block, so step out and back.
reset role;
select expect_text('default public_instructor_name is first',
  (select public_instructor_name from studio_settings where studio_id='ec40ec40-0000-0000-0000-0000000000a1'), 'first');
-- Switch Alpha to full names and bust the 5-minute cache so the next read recomputes.
update studio_settings set public_instructor_name = 'full' where studio_id='ec40ec40-0000-0000-0000-0000000000a1';
delete from public_schedule_cache where slug = 'ec40-alpha';
select set_config('t.af', public_schedule('ec40-alpha', 7)::text, false);
select set_config('t.af1', (
  select c::text from jsonb_array_elements(current_setting('t.af')::jsonb -> 'classes') c
   where c ->> 'id' = 'ec40ec40-0000-0000-0000-00000cccc0a1'), false);
select expect_text('full: the instructor name is the whole display_name',
  current_setting('t.af1')::jsonb ->> 'instructor_first_name', 'Xavier SURNAMELEAK');
select expect_true('full: the surname now appears (the studio chose to show it)',
  current_setting('t.af') like '%SURNAMELEAK%');
select expect_false('full: the bio STILL never appears', current_setting('t.af') like '%BIOLEAK%');
-- Back to first-name-only and bust the cache again.
update studio_settings set public_instructor_name = 'first' where studio_id='ec40ec40-0000-0000-0000-0000000000a1';
delete from public_schedule_cache where slug = 'ec40-alpha';
select set_config('t.ag', public_schedule('ec40-alpha', 7)::text, false);
select set_config('t.ag1', (
  select c::text from jsonb_array_elements(current_setting('t.ag')::jsonb -> 'classes') c
   where c ->> 'id' = 'ec40ec40-0000-0000-0000-00000cccc0a1'), false);
select expect_text('first again: back to the first word only',
  current_setting('t.ag1')::jsonb ->> 'instructor_first_name', 'Xavier');
select expect_false('first again: the surname is gone from the payload',
  current_setting('t.ag') like '%SURNAMELEAK%');
-- This section recomputed the alpha cache; re-seed t.a from the current cached
-- payload so section 6's "served from cache" comparison stays valid.
select set_config('t.a', public_schedule('ec40-alpha', 7)::text, false);
set role anon;   -- restore the block the rest of this section expects

-- =============================================================================
-- 4. PUBLISHED MONTHS ONLY — Bravo's unpublished month is absent, then present
-- =============================================================================
select set_config('t.b', public_schedule('ec40-bravo', 7)::text, false);
select expect_num('Bravo (publication on, month unpublished) returns nothing',
  jsonb_array_length(current_setting('t.b')::jsonb -> 'classes'), 0);
-- ...and SAYS it is unpublished, not merely empty — this is the case a studio
-- pasting the embed before publishing must be able to read.
select expect_text('...with state=unpublished',
  current_setting('t.b')::jsonb ->> 'state', 'unpublished');

reset role;
-- Publish Bravo's month (the class's own local month), the way the studio would.
insert into schedule_publications (studio_id, month, published_at, auto)
values ('ec40ec40-0000-0000-0000-0000000000b1',
        date_trunc('month', ((current_date+2)::timestamp) )::date, now(), false);
-- The unpublished result was cached (5 min TTL) — real behaviour, so bust it to
-- see the publish immediately, as a studio would after the window elapses.
delete from public_schedule_cache where slug = 'ec40-bravo';

set role anon;
select set_config('t.b2', public_schedule('ec40-bravo', 7)::text, false);
select expect_num('once the month is published, Bravo returns its class',
  jsonb_array_length(current_setting('t.b2')::jsonb -> 'classes'), 1);
select expect_text('...and state is in_window', current_setting('t.b2')::jsonb ->> 'state', 'in_window');

-- =============================================================================
-- 5. TWO STUDIOS RETURN DIFFERENT SCHEDULES
-- =============================================================================
select expect_text('Alpha names itself',
  current_setting('t.a')::jsonb -> 'studio' ->> 'name', 'Alpha Studio');
select expect_text('Bravo names itself',
  current_setting('t.b2')::jsonb -> 'studio' ->> 'name', 'Bravo Studio');
select expect_false('Bravo does not carry any of Alpha''s classes',
  current_setting('t.b2') like '%Alpha Flow%');
select expect_true('Bravo carries its own class', current_setting('t.b2') like '%Bravo Barre%');
-- The branding the embed reads is each studio's own.
select expect_text('Alpha accent', current_setting('t.a')::jsonb -> 'studio' ->> 'accent_color', '#123456');
select expect_text('Bravo accent', current_setting('t.b2')::jsonb -> 'studio' ->> 'accent_color', '#ABCDEF');

-- =============================================================================
-- 6. UNKNOWN SLUG reveals nothing; the CACHE serves a repeat hit
-- =============================================================================
select expect_false('an unknown slug is not found',
  (public_schedule('no-such-studio', 7)::jsonb ->> 'found')::boolean);

-- Two calls in the TTL return the byte-identical payload (generated_at frozen).
select expect_text('a repeat hit is served from cache (same generated_at)',
  public_schedule('ec40-alpha', 7)::jsonb ->> 'generated_at',
  current_setting('t.a')::jsonb ->> 'generated_at');
reset role;

-- =============================================================================
-- 7. THE ANON SURFACE IS NOW EXACTLY ELEVEN — public_schedule + calendar_feed
-- =============================================================================
-- Eleven pre-login surfaces — the nine, plus public_schedule (147) and
-- calendar_feed (162, Decision 33 Part B: the subscribable calendar feed), and
-- nothing else. The `expect_%` helpers this suite defines are PUBLIC-executable
-- by Postgres default (harmless in a test DB), so they are excluded; every other
-- anon-executable function is a real surface and must be one of the eleven. (The
-- hosted advisor is the true gate — local and hosted ACLs differ — but this
-- catches a stray grant before it ships.)
select expect_num('exactly sixteen real functions are executable by anon',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%')::bigint, 16);
select expect_true('public_schedule is one of them',
  has_function_privilege('anon', 'public_schedule(text,int)'::regprocedure, 'execute'));
select expect_true('calendar_feed is one of them',
  has_function_privilege('anon', 'calendar_feed(text)'::regprocedure, 'execute'));
-- Decision 40: xendit_webhook is the twelfth.
select expect_true('xendit_webhook is one of them',
  has_function_privilege('anon', 'xendit_webhook(jsonb, text)'::regprocedure, 'execute'));
-- The cache table is closed to clients.
select expect_false('anon cannot read the cache table directly',
  has_table_privilege('anon', 'public_schedule_cache', 'select'));

-- =============================================================================
-- 8. STATES — in_window / upcoming (look-ahead) / empty, and a null instructor
--    is OMITTED, never "TBC"
-- =============================================================================
set role anon;
select set_config('t.cha', public_schedule('ec40-charlie', 7)::text, false);
select expect_text('Alpha this week -> in_window',
  current_setting('t.a')::jsonb ->> 'state', 'in_window');
select expect_text('Charlie (classes 30 days out) -> upcoming',
  current_setting('t.cha')::jsonb ->> 'state', 'upcoming');
select expect_true('...upcoming carries next_from',
  (current_setting('t.cha')::jsonb ->> 'next_from') is not null);
select expect_num('...and returns the next class rather than nothing',
  jsonb_array_length(current_setting('t.cha')::jsonb -> 'classes'), 1);
-- Charlie's class is unassigned: the instructor line is null (omitted by the
-- embed), never advertised as "TBC" (Decision 17).
select expect_true('an unassigned class exposes a NULL instructor (nothing to advertise)',
  ((current_setting('t.cha')::jsonb -> 'classes') -> 0 ->> 'instructor_first_name') is null);
select expect_true('...and no avatar either',
  ((current_setting('t.cha')::jsonb -> 'classes') -> 0 ->> 'instructor_avatar_url') is null);
select expect_text('Delta (no classes) -> empty',
  public_schedule('ec40-delta', 7)::jsonb ->> 'state', 'empty');
reset role;

-- =============================================================================
-- 9. THE WINDOW IS THE STUDIO'S BOOKING WINDOW (152), never a hardcoded fortnight
-- =============================================================================
reset role;
update studio_settings set booking_window_days = 21
  where studio_id = (select id from studios where slug = 'ec40-alpha');
delete from public_schedule_cache where slug = 'ec40-alpha';  -- window changed
set role anon;
select expect_num('default window (no p_days) is the studio''s booking window',
  (public_schedule('ec40-alpha')::jsonb ->> 'window_days')::int, 21);
select expect_num('a larger p_days is clamped DOWN to the booking window',
  (public_schedule('ec40-alpha', 90)::jsonb ->> 'window_days')::int, 21);
select expect_num('a smaller p_days is honoured (a studio may show fewer days)',
  (public_schedule('ec40-alpha', 3)::jsonb ->> 'window_days')::int, 3);
reset role;

-- =============================================================================
-- 10. THE IN-WINDOW LIST IS UNCAPPED; the 40-cap bites only on 'upcoming'
-- =============================================================================
-- Migration 20260832510000. The single `limit v_limit` truncated a busy
-- in-window week at 40. Echo: 50 scheduled, published, assigned classes all
-- INSIDE a 30-day window -> in_window returns all 50. Foxtrot: 45 classes 30+
-- days out with a 7-day window -> the primary window is empty, the 'upcoming'
-- fallback (no upper date bound) still caps at 40.
reset role;
insert into studios (id, name, slug, timezone, currency, status) values
  ('ec40ec40-0000-0000-0000-0000000000e1','Echo Studio','ec40-echo','Europe/Prague','CZK','active'),
  ('ec40ec40-0000-0000-0000-0000000000f1','Foxtrot Studio','ec40-foxtrot','Europe/Prague','CZK','active');
insert into studio_settings (studio_id, booking_window_days) values
  ('ec40ec40-0000-0000-0000-0000000000e1', 30),   -- wide window, so 50 classes fit in-window
  ('ec40ec40-0000-0000-0000-0000000000f1', 7);    -- narrow window, so 30-days-out is 'upcoming'
insert into locations (id, studio_id, name, is_primary) values
  ('ec40ec40-0000-0000-0000-0000000000ee','ec40ec40-0000-0000-0000-0000000000e1','Main',true),
  ('ec40ec40-0000-0000-0000-0000000000ff','ec40ec40-0000-0000-0000-0000000000f1','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('ec40ec40-0000-0000-0000-000000ee00e1','ec40ec40-0000-0000-0000-0000000000e1','ec40ec40-0000-0000-0000-0000000000ee','Echo Room',10),
  ('ec40ec40-0000-0000-0000-000000ff00f1','ec40ec40-0000-0000-0000-0000000000f1','ec40ec40-0000-0000-0000-0000000000ff','Foxtrot Room',10);
insert into class_types (id, studio_id, name, description, color, duration_minutes, default_capacity) values
  ('ec40ec40-0000-0000-0000-0000cccc00e1','ec40ec40-0000-0000-0000-0000000000e1','Echo Flow','E.','#2F4F4F',50,10),
  ('ec40ec40-0000-0000-0000-0000cccc00f1','ec40ec40-0000-0000-0000-0000000000f1','Foxtrot Flow','F.','#2F4F4F',50,10);
-- Echo: 50 assigned classes, 70 min apart from local tomorrow (no room overlap,
-- all within the 30-day window).
insert into instructors (id, studio_id, display_name) values
  ('ec40ec40-0000-0000-0000-0000dddd00e1','ec40ec40-0000-0000-0000-0000000000e1','Echo Coach');
insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, booked_count, starts_at, ends_at, status)
select
  ('ec40ec40-0000-0000-0000-0000' || lpad(n::text,6,'0') || 'e1')::uuid,
  'ec40ec40-0000-0000-0000-0000000000e1','ec40ec40-0000-0000-0000-0000000000ee',
  'ec40ec40-0000-0000-0000-0000cccc00e1','ec40ec40-0000-0000-0000-000000ee00e1','ec40ec40-0000-0000-0000-0000dddd00e1',
  'Echo Flow',10,0,
  ((date_trunc('day', now() at time zone 'Europe/Prague') + interval '1 day') at time zone 'Europe/Prague') + make_interval(mins => (n-1)*70),
  ((date_trunc('day', now() at time zone 'Europe/Prague') + interval '1 day') at time zone 'Europe/Prague') + make_interval(mins => (n-1)*70 + 50),
  'scheduled'
from generate_series(1,50) n;
-- Foxtrot: 45 assigned classes, all 30+ days out (beyond the 7-day window).
insert into instructors (id, studio_id, display_name) values
  ('ec40ec40-0000-0000-0000-0000dddd00f1','ec40ec40-0000-0000-0000-0000000000f1','Foxtrot Coach');
insert into class_occurrences
  (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, capacity, booked_count, starts_at, ends_at, status)
select
  ('ec40ec40-0000-0000-0000-0000' || lpad(n::text,6,'0') || 'f1')::uuid,
  'ec40ec40-0000-0000-0000-0000000000f1','ec40ec40-0000-0000-0000-0000000000ff',
  'ec40ec40-0000-0000-0000-0000cccc00f1','ec40ec40-0000-0000-0000-000000ff00f1','ec40ec40-0000-0000-0000-0000dddd00f1',
  'Foxtrot Flow',10,0,
  ((date_trunc('day', now() at time zone 'Europe/Prague') + interval '30 days') at time zone 'Europe/Prague') + make_interval(mins => (n-1)*70),
  ((date_trunc('day', now() at time zone 'Europe/Prague') + interval '30 days') at time zone 'Europe/Prague') + make_interval(mins => (n-1)*70 + 50),
  'scheduled'
from generate_series(1,45) n;

set role anon;
select set_config('t.echo', public_schedule('ec40-echo', 30)::text, false);
select set_config('t.fox',  public_schedule('ec40-foxtrot', 7)::text, false);
reset role;
select expect_text('Echo (50 classes inside a 30-day window) -> in_window',
  current_setting('t.echo')::jsonb ->> 'state', 'in_window');
select expect_num('...and ALL 50 are returned (in-window is uncapped)',
  jsonb_array_length(current_setting('t.echo')::jsonb -> 'classes'), 50);
select expect_text('Foxtrot (45 classes 30 days out, 7-day window) -> upcoming',
  current_setting('t.fox')::jsonb ->> 'state', 'upcoming');
select expect_true('...and the upcoming fallback is capped at <= 40',
  jsonb_array_length(current_setting('t.fox')::jsonb -> 'classes') <= 40);
select expect_num('...exactly 40 of the 45 (the cap still bites)',
  jsonb_array_length(current_setting('t.fox')::jsonb -> 'classes'), 40);

-- =============================================================================
-- 11. TIER (Decision 22 c): public_schedule carries each class's effective tier,
--     but only when the studio runs guarantees — guarantees off -> null. The
--     embed draws core/always tinted; flex plain.
-- =============================================================================
-- Golf runs guarantees; Alpha (section 1) does not.
insert into studios (id, name, slug, timezone, currency, status) values
  ('ec40ec40-0000-0000-0000-00000000f001','Golf','ec40-golf','Europe/Prague','CZK','active');
insert into studio_settings (studio_id, guarantees_enabled) values
  ('ec40ec40-0000-0000-0000-00000000f001', true);
insert into locations (id, studio_id, name, is_primary) values
  ('ec40ec40-0000-0000-0000-00000000f00a','ec40ec40-0000-0000-0000-00000000f001','Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('ec40ec40-0000-0000-0000-0000000c7f01','ec40ec40-0000-0000-0000-00000000f001','Reformer',50,10);
-- Three classes 2 days out (inside the 7-day window): a core, an always, a flex.
insert into class_occurrences
  (id, studio_id, location_id, class_type_id, name, capacity, starts_at, ends_at, status, guarantee_tier, flex)
values
  ('ec40ec40-0000-0000-0000-00000000cf01','ec40ec40-0000-0000-0000-00000000f001','ec40ec40-0000-0000-0000-00000000f00a','ec40ec40-0000-0000-0000-0000000c7f01','Core One',10,
    now() + interval '2 days', now() + interval '2 days' + interval '50 min','scheduled','core', false),
  ('ec40ec40-0000-0000-0000-00000000cf02','ec40ec40-0000-0000-0000-00000000f001','ec40ec40-0000-0000-0000-00000000f00a','ec40ec40-0000-0000-0000-0000000c7f01','Always One',10,
    now() + interval '2 days' + interval '1 hour', now() + interval '2 days' + interval '1 hour 50 min','scheduled','always', false),
  ('ec40ec40-0000-0000-0000-00000000cf03','ec40ec40-0000-0000-0000-00000000f001','ec40ec40-0000-0000-0000-00000000f00a','ec40ec40-0000-0000-0000-0000000c7f01','Flex One',10,
    now() + interval '2 days' + interval '2 hours', now() + interval '2 days' + interval '2 hours 50 min','scheduled', null, true);

set role anon;
select set_config('t.golf', public_schedule('ec40-golf', 7)::text, false);
reset role;
select expect_text('Golf (guarantees on) -> in_window',
  current_setting('t.golf')::jsonb ->> 'state', 'in_window');
select expect_true('Golf payload carries guarantees_enabled = true',
  (current_setting('t.golf')::jsonb -> 'studio' ->> 'guarantees_enabled')::boolean);
-- (class_name is the class-type name, so the three are told apart by tier.)
select expect_num('exactly one Golf class carries tier = core',
  (select count(*) from jsonb_array_elements(current_setting('t.golf')::jsonb -> 'classes') c where c->>'tier' = 'core')::bigint, 1);
select expect_num('exactly one Golf class carries tier = always',
  (select count(*) from jsonb_array_elements(current_setting('t.golf')::jsonb -> 'classes') c where c->>'tier' = 'always')::bigint, 1);
select expect_num('exactly one Golf class carries tier = flex',
  (select count(*) from jsonb_array_elements(current_setting('t.golf')::jsonb -> 'classes') c where c->>'tier' = 'flex')::bigint, 1);
-- Alpha runs no guarantees -> every class's tier is null, and the flag is false.
select set_config('t.a', public_schedule('ec40-alpha', 7)::text, false);
select expect_false('Alpha (guarantees off) carries guarantees_enabled = false',
  (current_setting('t.a')::jsonb -> 'studio' ->> 'guarantees_enabled')::boolean);
select expect_true('Alpha (guarantees off) -> every class tier is null',
  (select bool_and((c->>'tier') is null) from jsonb_array_elements(current_setting('t.a')::jsonb -> 'classes') c));

-- =============================================================================
-- Decision 116(c): private_enabled + private_url (on for Golf, off for Alpha)
-- =============================================================================
update studio_settings set private_sessions_enabled = true
 where studio_id = (select id from studios where slug = 'ec40-golf');
update studio_settings set private_sessions_enabled = false
 where studio_id = (select id from studios where slug = 'ec40-alpha');
delete from public_schedule_cache where true;
set role anon;
select set_config('t.gp', public_schedule('ec40-golf', 7)::text, false);
select set_config('t.ap', public_schedule('ec40-alpha', 7)::text, false);
reset role;
select expect_true('private sessions on -> private_enabled true',
  (current_setting('t.gp')::jsonb -> 'studio' ->> 'private_enabled')::boolean);
select expect_text('...and private_url points at the member app private page',
  current_setting('t.gp')::jsonb -> 'studio' ->> 'private_url', 'https://ec40-golf.studiior.app/book/private');
select expect_false('private sessions off -> private_enabled false',
  (current_setting('t.ap')::jsonb -> 'studio' ->> 'private_enabled')::boolean);
select expect_true('...and no private_url',
  (current_setting('t.ap')::jsonb -> 'studio' ->> 'private_url') is null);

select 'public_schedule_test: all assertions passed' as done;
