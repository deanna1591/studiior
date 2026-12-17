-- =============================================================================
-- creator_numbers_test.sql — Decision 134 (p), migration 431
-- =============================================================================
-- Creator Collab public numbers and automatic ranking. UUID space c134a000.
--   0. Which post a link is, and the points (the formula, the rounding, a
--      missing number never 0).
--   1. The schedule: every 2 days, the final read the day before the lock, none
--      after; a missed clock; a campaign with nothing to read.
--   2. One read from start to stored numbers: the signed call, running, the
--      numbers, a post the main reader misses goes to the backup, a link that is
--      not a post is never sent, a dead answer marks the read and the Morning
--      summary says so. Nothing is ever emailed.
--   3. "Can't read this link" after two reads in a row; the last good numbers kept.
--   4. Which reading scores: day 7, the final read when there is none, so far;
--      numbers filled from an earlier reading; numbers typed in by the studio.
--   5. The rank: points, a tie to the earlier post, who is ranked.
--   6. Read now: once a day, managers only, not while one is under way.
--   7. The suggestion, the confirm, and somebody else with a reason.
--   8. A links-only round: no story needed, no insights, the new email; a round
--      before it still asks for insights.
--   9. Grants, RLS, the clock, anon sixteen.
-- No real call is made: a suite's own database has no worker to send one.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual numeric, want numeric)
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
create or replace function t134p_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb; v_detail text;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then
    get stacked diagnostics v_detail = pg_exception_detail;
    reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm, 'reason', v_detail);
  end;
end $$;
create or replace function t134p_at(p text) returns timestamptz language sql as $$
  select p::timestamp at time zone 'Asia/Manila' $$;

\set S '''c134a000-0000-0000-0000-000000000001'''
\set OWN '''c134a000-0000-0000-0000-0000000000a1'''
\set DESK '''c134a000-0000-0000-0000-0000000000a2'''
\set OUT '''c134a000-0000-0000-0000-0000000000a3'''
\set U1 '''c134a000-0000-0000-0000-0000000000e1'''
\set U2 '''c134a000-0000-0000-0000-0000000000e2'''

-- =============================================================================
-- 0. Links and points
-- =============================================================================
select expect_text('0 ' || v.u, creator_post_key(v.u), v.k) from (values
  ('https://www.instagram.com/reel/Dg9lhh8hQv8/?igsh=abc', 'ig:Dg9lhh8hQv8'),
  ('https://www.instagram.com/somebody/reel/Dg9lhh8hQv8/', 'ig:Dg9lhh8hQv8'),
  ('instagram.com/p/Dg9lhh8hQv8', 'ig:Dg9lhh8hQv8'),
  ('https://instagram.com/reels/Dg9_h-8hQv8/', 'ig:Dg9_h-8hQv8'),
  ('https://www.instagram.com/share/reel/BAxyz12/?x=1', 'igshare:reel/BAxyz12'),
  ('https://www.instagram.com/somebody/', 'other:www.instagram.com/somebody'),
  ('https://www.tiktok.com/@a.b/video/7412345678901234567?is=1', 'tt:7412345678901234567'),
  ('https://vt.tiktok.com/ZSabc12/', 'ttshort:ZSabc12'),
  ('https://example.com/My/Post?x=1', 'other:example.com/my/post')) v(u, k);
select expect_text('0 no link, no post', creator_post_key('  '), null);
select expect_num('0 the formula: 51 + 2x5 + 4x4 + 4x3 + 3169/100 = 120.69, to one decimal', creator_points(3169, 51, 5, 4, 3), 120.7);
select expect_num('0 a half rounds up', creator_points(5, 0, 0, 0, 0), 0.1);
select expect_num('0 a number not available is left out', creator_points(null, 10, 1, null, null), 12.0);
select expect_num('0 a real 0 is a number', creator_points(0, 0, 0, 0, 0), 0);
select expect_num('0 nothing known is no points, never 0', creator_points(null, null, null, null, null), null);

-- =============================================================================
-- Fixtures: a December 2026 round that locks on 5 January 2027
-- =============================================================================
insert into auth.users (id, email, email_confirmed_at) values
  (:OWN, 'c134p-own@example.com', now()), (:DESK, 'c134p-desk@example.com', now()), (:OUT, 'c134p-out@example.com', now()),
  (:U1, 'c134p-ivy@creator.example', now()), (:U2, 'c134p-jan@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134a000%';
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Creator Numbers Studio', 'c134p-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes) values
  (:S, false, '12h', 30, 0);
insert into locations (id, studio_id, name, is_primary) values ('c134a000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134a000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134p-own@example.com', 'owner', 'active'),
  ('c134a000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134p-desk@example.com', 'front_desk', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134a000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);

create temp table t134p_c as
select n, (t134p_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
   json_build_object('name', n, 'deliverables', array['reel','feed_post','story'], 'posting_days', 7, 'insights_days', 7,
                     'selection_day', case n when 'Past' then 1 else 5 end, 'winners_per_round', 1, 'prize_classes', 3, 'prize_validity_days', 30))) ->> 'id')::uuid as id
  from (values ('Main'), ('Past'), ('Links')) v(n);
grant select on t134p_c to authenticated;
create or replace function t134p_c(p text) returns uuid language sql as $$ select id from t134p_c where n = p $$;
select expect_text('0 a new campaign is links only in every round',
  (select links_only_from::text from creator_campaigns where id = t134p_c('Main')), '2020-01-01');
select expect_true('0 the default terms say the numbers are read',
  (select rights_text like '%We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.'
     from creator_campaigns where id = t134p_c('Main')));

-- One creator: a member, an attended creator session at p_at, and their post.
create or replace function t134p_creator(p_no int, p_campaign text, p_name text, p_at timestamptz, p_sent timestamptz,
                                         p_reel text, p_feed text default null, p_user uuid default null, p_status text default 'attended')
returns uuid language plpgsql as $$
declare v_app uuid := ('c134a000-0000-0000-0000-0000000f' || lpad(p_no::text, 4, '0'))::uuid;
        v_mem uuid := ('c134a000-0000-0000-0000-0000000d' || lpad(p_no::text, 4, '0'))::uuid;
        v_occ uuid := ('c134a000-0000-0000-0000-0000000c' || lpad(p_no::text, 4, '0'))::uuid;
begin
  insert into members (id, studio_id, first_name, last_name, email, user_id, status)
  values (v_mem, 'c134a000-0000-0000-0000-000000000001', p_name, 'Test', 'c134p-' || lower(p_name) || '@creator.example', p_user, 'active');
  insert into creator_applicants (id, studio_id, campaign_id, name, email, instagram_handle, member_id, invited_at)
  values (v_app, 'c134a000-0000-0000-0000-000000000001', t134p_c(p_campaign), p_name, 'c134p-' || lower(p_name) || '@creator.example',
          '@' || lower(p_name), v_mem, p_at - interval '10 days');
  insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at, capacity, status, staffing, name, creator_campaign_id, hidden_from_members)
  values (v_occ, 'c134a000-0000-0000-0000-000000000001', 'c134a000-0000-0000-0000-00000000000a', 'c134a000-0000-0000-0000-00000000cc01',
          p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned', 'Creator session', t134p_c(p_campaign), true);
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values ('c134a000-0000-0000-0000-000000000001', v_occ, v_mem, p_status::booking_status, 'comp', p_at - interval '1 day');
  if p_sent is not null then
    insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url, first_submitted_at)
    values ('c134a000-0000-0000-0000-000000000001', t134p_c(p_campaign), v_app, 'post', p_reel, p_feed, p_sent);
  end if;
  return v_app;
end $$;
-- One reading put straight in, for the scoring rules.
create or replace function t134p_read(p_app uuid, p_at timestamptz, p_views bigint, p_likes bigint, p_comments bigint, p_shares bigint,
                                      p_reposts bigint, p_posted timestamptz default null, p_status text default 'ok')
returns void language sql as $$
  insert into creator_post_readings (studio_id, campaign_id, applicant_id, post_key, url, status, source, views, likes, comments, shares, reposts, posted_at, read_at)
  select d.studio_id, d.campaign_id, d.applicant_id, creator_post_key(d.reel_url), d.reel_url, p_status, 'reader',
         p_views, p_likes, p_comments, p_shares, p_reposts, p_posted, p_at
    from creator_deliverables d where d.applicant_id = p_app and d.kind = 'post';
$$;

select t134p_creator(1, 'Main', 'Jus', t134p_at('2026-12-12 10:00'), t134p_at('2026-12-15 17:00'),
                     'https://www.instagram.com/jus/reel/AAA111/', 'https://www.instagram.com/jus/reel/AAA111/');
select t134p_creator(2, 'Main', 'Mia', t134p_at('2026-12-12 10:00'), t134p_at('2026-12-15 18:00'),
                     'https://www.instagram.com/reel/BBB222/', 'https://www.instagram.com/p/BBB333/');
select t134p_creator(3, 'Main', 'Tik', t134p_at('2026-12-12 10:00'), t134p_at('2026-12-15 19:00'),
                     'https://www.tiktok.com/@tik/video/7412345678901234567', 'https://www.example.com/tik');
select t134p_creator(4, 'Main', 'Noa', t134p_at('2026-12-12 10:00'), null, null);
\set JUS '''c134a000-0000-0000-0000-0000000f0001'''
\set MIA '''c134a000-0000-0000-0000-0000000f0002'''
\set TIK '''c134a000-0000-0000-0000-0000000f0003'''
\set NOA '''c134a000-0000-0000-0000-0000000f0004'''
delete from notifications where studio_id = :S;

-- =============================================================================
-- 1. The schedule
-- =============================================================================
select expect_text('1 the round locks on 5 January', creator_round_lock_run(t134p_c('Main'), '2026-12-01')::text, '2027-01-05');
select expect_text('1 every submitted post, the Reel and the feed post, one row a post',
  (select string_agg(i.post_key, ',' order by i.applicant_id, i.post_key) from creator_read_items_run(:S, t134p_at('2026-12-16 05:01')) i),
  'ig:AAA111,ig:BBB222,ig:BBB333,other:www.example.com/tik,tt:7412345678901234567');

-- The studio is connected; the address is a dead one, and nothing here sends it.
select expect_text('1 the dispatch key is saved',
  t134p_as(:OWN, format('select to_jsonb(set_push_dispatch_key(%L, repeat(''cd'', 32)))', :S)) ->> 'err', null);
insert into notification_config (key, value) values ('creator_read_url', 'http://127.0.0.1:9/never')
on conflict (key) do update set value = excluded.value;

create temp table t134p_days (d date, at time, kind text);
do $$
declare v_day date; v_at time; v_kind text; v_before int;
begin
  for v_day in select g::date from generate_series(date '2026-12-16', date '2027-01-08', interval '1 day') g loop
    foreach v_at in array array['04:59'::time, '05:01', '09:00'] loop
      select count(*) into v_before from creator_read_runs;
      perform sweep_creator_reads((v_day + v_at) at time zone 'Asia/Manila');
      insert into t134p_days select r.run_date, v_at, r.kind from creator_read_runs r where r.status = 'running';
      update creator_read_jobs set state = 'done', net_request_id = null where state in ('starting', 'running');
      -- The late reads after a final read are covered on their own below.
      insert into creator_post_readings (studio_id, campaign_id, applicant_id, run_id, post_key, url, status, source, likes)
      select i.studio_id, i.campaign_id, i.applicant_id, r.id, i.k, i.k, 'ok', 'reader', 1
        from creator_read_runs r, lateral (select 'c134a000-0000-0000-0000-000000000001'::uuid as studio_id, x.campaign_id, x.applicant_id, x.post_key as k
                                             from creator_read_items_run(r.studio_id, (v_day + v_at) at time zone 'Asia/Manila') x) i
       where r.status = 'running' on conflict do nothing;
      update creator_read_runs set status = 'done', finished_at = now() where status = 'running';
    end loop;
  end loop;
end $$;
select expect_text('1 every 2 days from 16 December, the final read on 4 January (the lock date minus one), none after',
  (select string_agg(to_char(d, 'FMDD/FMMM') || case when kind = 'final' then ' final' else '' end, ' ' order by d, at) from t134p_days),
  '16/12 18/12 20/12 22/12 24/12 26/12 28/12 30/12 1/1 3/1 4/1 final');
select expect_text('1 all of them early in the morning', (select string_agg(distinct at::text, ',') from t134p_days), '05:01:00');
delete from creator_post_readings where true; delete from creator_read_runs where true;

select expect_text('1 the 16th is due, and the page names it the day before',
  creator_read_next_run(:S, t134p_at('2026-12-15 20:00'))::text, '2026-12-16');
insert into creator_read_runs (studio_id, kind, run_date, status, started_at) values (:S, 'scheduled', '2026-12-16', 'done', now() - interval '3 days');
select expect_text('1 the next date after a read', creator_read_next_run(:S, t134p_at('2026-12-16 09:00'))::text, '2026-12-18');
select expect_text('1 not due the day after', creator_read_due_run(:S, t134p_at('2026-12-17 06:00')), null);
insert into creator_read_runs (studio_id, kind, run_date, status) values (:S, 'manual', '2026-12-17', 'done');
select expect_text('1 a Read now does not move the schedule', creator_read_due_run(:S, t134p_at('2026-12-18 06:00')), 'scheduled');
select expect_num('1 after noon a missed morning waits for tomorrow',
  (sweep_creator_reads(t134p_at('2026-12-18 12:30')) ->> 'started')::int, 0);
select expect_text('1 a skipped read is in the Morning summary',
  creator_read_alert_run(:S, t134p_at('2026-12-18 12:30')),
  'Creator Collab: this morning''s read of the post numbers was skipped. Open the round page and press Read now.');
select expect_text('1 nothing to say on a day with no read due', creator_read_alert_run(:S, t134p_at('2026-12-17 08:30')), null);
delete from creator_read_runs where true;

-- =============================================================================
-- 2. One read, from start to stored numbers
-- =============================================================================
create or replace function t134p_answer(p_reader text, p_body jsonb, p_code int default 200) returns jsonb language plpgsql as $$
begin
  insert into net._http_response (id, status_code, content_type, headers, content, timed_out, error_msg, created)
  select j.net_request_id, p_code, 'application/json', '{}', p_body::text, false, null, now()
    from creator_read_jobs j where j.reader = p_reader and j.state in ('starting', 'running');
  return sweep_creator_reads(t134p_at('2026-12-17 09:00'));
end $$;
select expect_num('2 the sweep starts the read', (sweep_creator_reads(t134p_at('2026-12-16 05:01')) ->> 'started')::int, 1);
select expect_text('2 one Instagram and one TikTok job', (select string_agg(reader || ':' || state, ',' order by reader) from creator_read_jobs), 'instagram:starting,tiktok:starting');
select expect_true('2 the call: purpose, step and the posts, each once; no token in it',
  (select b ->> 'purpose' = 'creator_read' and b ->> 'step' = 'start' and b ->> 'reader' = 'instagram'
          and (select string_agg(i ->> 'id', ',' order by i ->> 'id') from jsonb_array_elements(b -> 'items') i) = 'ig:AAA111,ig:BBB222,ig:BBB333'
          and b::text !~* 'token|apify_api'
     from (select convert_from(q.body, 'UTF8')::jsonb as b from net.http_request_queue q
             join creator_read_jobs j on j.net_request_id = q.id where j.reader = 'instagram') x));
select expect_true('2 signed with the studio''s dispatch key',
  (select q.headers ->> 'x-studiior-signature' = push_sign(repeat('cd', 32), (q.headers ->> 'x-studiior-timestamp')::bigint, convert_from(q.body, 'UTF8'))
     from net.http_request_queue q join creator_read_jobs j on j.net_request_id = q.id where j.reader = 'instagram'));
select expect_text('2 a link that is not a post is marked at once and sent nowhere',
  (select string_agg(post_key || ':' || status || ':' || reason, ',') from creator_post_readings), 'other:www.example.com/tik:unreadable:not a post');
select t134p_answer('instagram', '{"state":"running","outside_run_id":"RUN1abc"}') is not null as ig_started;
select t134p_answer('tiktok', '{"state":"running","outside_run_id":"RUN2abc"}') is not null as tt_started;
select expect_true('2 the next call asks for the result of that run',
  (select b ->> 'step' = 'collect' and b ->> 'outside_run_id' = 'RUN1abc'
     from (select convert_from(q.body, 'UTF8')::jsonb as b from net.http_request_queue q
             join creator_read_jobs j on j.net_request_id = q.id where j.reader = 'instagram') x));
select t134p_answer('instagram', '{"state":"done","results":[
  {"id":"ig:AAA111","ok":true,"posted_at":"2026-12-15T08:20:05.000Z","numbers":{"views":3169,"likes":51,"comments":5,"shares":4,"reposts":3},
   "parts":{"instagram":{"views":2794,"likes":42,"comments":4},"facebook":{"views":375,"likes":9,"comments":1}}},
  {"id":"ig:BBB222","ok":true,"posted_at":"2026-12-15T09:00:00.000Z","numbers":{"views":1000,"likes":20,"comments":0,"shares":null,"reposts":0},"parts":{}},
  {"id":"ig:BBB333","ok":false,"reason":"could not be read"}]}') is not null as ig_done;
select expect_true('2 the numbers are stored with their parts, the posted time and the read time',
  (select views = 3169 and likes = 51 and comments = 5 and shares = 4 and reposts = 3 and source = 'reader' and status = 'ok'
          and parts -> 'facebook' ->> 'views' = '375' and posted_at = '2026-12-15T08:20:05Z' and read_at is not null
     from creator_post_readings where applicant_id = :JUS));
select expect_true('2 a number not given is stored as not available, a real 0 as 0',
  (select shares is null and comments = 0 and reposts = 0 from creator_post_readings where applicant_id = :MIA and post_key = 'ig:BBB222'));
select expect_text('2 only the post it missed goes to the official reader',
  (select string_agg(i ->> 'post_key', ',') from creator_read_jobs, jsonb_array_elements(items) i where reader = 'instagram_backup'), 'ig:BBB333');
select t134p_answer('instagram_backup', '{"state":"running","outside_run_id":"RUN3abc"}') is not null as bk_started;
select t134p_answer('instagram_backup', '{"state":"done","results":[{"id":"ig:BBB333","ok":true,"posted_at":null,"numbers":{"views":null,"likes":7,"comments":1,"shares":null,"reposts":null},"parts":{}}]}') is not null as bk_done;
select expect_text('2 the backup''s numbers say where they came from',
  (select source || ':' || likes from creator_post_readings where post_key = 'ig:BBB333'), 'backup:7');
select expect_text('2 the read is still open while TikTok is out', (select status from creator_read_runs), 'running');
select expect_text('2 meanwhile nothing new starts', creator_read_begin_run(:S, 'scheduled', null, t134p_at('2026-12-18 06:00'))::text, null);
select t134p_answer('tiktok', '{"state":"done","results":[{"id":"tt:7412345678901234567","ok":true,"posted_at":"2026-12-15T10:00:00.000Z","numbers":{"views":500,"likes":10,"comments":2,"shares":1,"reposts":null},"parts":{}}]}') is not null as tt_done;
select expect_text('2 then it is done', (select status || ':' || kind || ':' || run_date from creator_read_runs), 'done:scheduled:2026-12-16');
select expect_num('2 one row a post for this read', (select count(*) from creator_post_readings), 5);
select expect_num('2 the same answer twice changes nothing',
  (select count(*) from creator_post_readings r, lateral (select creator_read_apply_run((select id from creator_read_jobs where reader = 'tiktok'), 200, '{"state":"done","results":[]}')) z), 5);

-- A read that gets no answer: tried again, up to three times that morning, and said.
select expect_num('2 the next read starts', (sweep_creator_reads(t134p_at('2026-12-18 05:01')) ->> 'started')::int, 1);
select t134p_answer('instagram', '{"state":"failed","error":"Apify is not connected"}') is not null as a;
select t134p_answer('instagram_backup', '{"state":"failed","error":"Apify is not connected"}') is not null as b;
select t134p_answer('tiktok', '{"state":"failed","error":"Apify is not connected"}') is not null as c;
select expect_text('2 marked, with the reason', (select status || ':' || note from creator_read_runs where run_date = '2026-12-18'), 'failed:Apify is not connected');
select expect_num('2 no post is called unreadable for it', (select count(*) from creator_post_readings where status = 'unreadable' and reason <> 'not a post'), 0);
select expect_text('2 the Morning summary says so', creator_read_alert_run(:S, t134p_at('2026-12-18 08:30')),
  'Creator Collab: this morning''s read of the post numbers did not work (Apify is not connected). Open the round page and press Read now.');
select expect_num('2 not tried again straight away', (sweep_creator_reads(t134p_at('2026-12-18 05:20')) ->> 'started')::int, 0);
update creator_read_runs set started_at = started_at - interval '31 minutes' where run_date = '2026-12-18';
select expect_num('2 tried again half an hour later', (sweep_creator_reads(t134p_at('2026-12-18 05:40')) ->> 'started')::int, 1);
update creator_read_jobs set state = 'failed', note = 'no answer' where state in ('starting', 'running');
update creator_read_runs set status = 'failed', note = 'no answer', started_at = started_at - interval '31 minutes' where status = 'running';
select expect_num('2 and a third time', (sweep_creator_reads(t134p_at('2026-12-18 06:20')) ->> 'started')::int, 1);
update creator_read_jobs set state = 'failed', note = 'no answer' where state in ('starting', 'running');
update creator_read_runs set status = 'failed', note = 'no answer', started_at = started_at - interval '31 minutes' where status = 'running';
select expect_num('2 never a fourth', (sweep_creator_reads(t134p_at('2026-12-18 07:00')) ->> 'started')::int, 0);
-- The summary itself carries the line (today, for real).
insert into creator_read_runs (studio_id, kind, run_date, status, note) values (:S, 'scheduled', studio_today(:S), 'failed', 'no answer');
select expect_true('2 the Morning summary carries the line', daily_money_check(:S)::text like '%read of the post numbers did not work (no answer)%');
delete from creator_read_runs where run_date = studio_today(:S) and kind = 'scheduled' and note = 'no answer';
-- Not connected: the read is marked, nothing is called.
delete from vault.secrets where name = 'push_dispatch:' || :S;
select creator_read_begin_run(:S, 'scheduled', null, t134p_at('2026-12-20 05:01')) is not null as started;
select expect_text('2 without the dispatch key it is marked not connected',
  (select status || ':' || note from creator_read_runs where run_date = '2026-12-20'), 'failed:not connected');
select set_push_dispatch_key(:S, repeat('cd', 32)) from (select set_config('request.jwt.claims', json_build_object('sub', :OWN, 'role', 'authenticated')::text, true)) z;
select expect_num('2 no read ever emails or pushes anybody', (select count(*) from notifications where studio_id = :S), 0);
delete from creator_post_readings where true; delete from creator_read_runs where true;

-- A post sent after the final read is read later that same day.
insert into creator_read_runs (studio_id, kind, run_date, status, started_at) values (:S, 'final', '2027-01-04', 'done', now() - interval '5 hours');
select t134p_read(:JUS, t134p_at('2027-01-04 05:05'), 1, 1, 1, 1, 1);
select expect_num('2 on the final day a post not yet read gets its own read',
  (sweep_creator_reads(t134p_at('2027-01-04 15:00')) ->> 'started')::int, 1);
select expect_true('2 only the posts never read',
  (select r.kind = 'late' and not exists (select 1 from creator_read_jobs j, jsonb_array_elements(j.items) i where j.run_id = r.id and i ->> 'post_key' = 'ig:AAA111')
          and exists (select 1 from creator_read_jobs j, jsonb_array_elements(j.items) i where j.run_id = r.id and i ->> 'post_key' = 'ig:BBB222')
     from creator_read_runs r where r.status = 'running'));
delete from creator_post_readings where true; delete from creator_read_runs where true;

-- =============================================================================
-- 3. Can't read this link
-- =============================================================================
select t134p_read(:MIA, t134p_at('2026-12-16 05:05'), 100, 10, 1, 1, 1, t134p_at('2026-12-15 17:00'));
select t134p_read(:MIA, t134p_at('2026-12-18 05:05'), null, null, null, null, null, null, 'unreadable');
select expect_true('3 one unreadable read is not flagged, and the last good numbers stay',
  (select not (s ->> 'cant_read')::boolean and s -> 'latest' ->> 'likes' = '10' and s ->> 'last_failed_at' is not null
     from creator_reel_score_run(:MIA, t134p_at('2026-12-18 09:00')) s));
select t134p_read(:MIA, t134p_at('2026-12-20 05:05'), null, null, null, null, null, null, 'unreadable');
select expect_true('3 two in a row are', (creator_reel_score_run(:MIA, t134p_at('2026-12-20 09:00')) ->> 'cant_read')::boolean);
select expect_text('3 and the points stay on the last good reading', creator_reel_score_run(:MIA, t134p_at('2026-12-20 09:00')) ->> 'points', '21.0');
select t134p_read(:MIA, t134p_at('2026-12-22 05:05'), 200, 12, 1, 1, 1);
select expect_true('3 a good read clears the flag', not (creator_reel_score_run(:MIA, t134p_at('2026-12-22 09:00')) ->> 'cant_read')::boolean);
delete from creator_post_readings where true;

-- =============================================================================
-- 4. Which reading scores
-- =============================================================================
-- Jus posted 15 December 16:20; day 7 is 22 December 16:20.
select t134p_read(:JUS, t134p_at('2026-12-16 05:05'), 3169, 51, 5, 4, 3, '2026-12-15T08:20:05Z');
select expect_true('4 before day 7: so far, on the latest reading',
  (select s ->> 'basis' = 'so_far' and s ->> 'points' = '120.7' from creator_reel_score_run(:JUS, t134p_at('2026-12-16 09:00')) s));
select t134p_read(:JUS, t134p_at('2026-12-22 05:05'), 5000, 70, 6, 5, 4);
select expect_text('4 a reading on the seventh day but before the hour does not count as day 7',
  creator_reel_score_run(:JUS, t134p_at('2026-12-23 09:00')) ->> 'basis', 'so_far');
select t134p_read(:JUS, t134p_at('2026-12-24 05:05'), 6000, 80, 7, 6, 5);
select t134p_read(:JUS, t134p_at('2026-12-26 05:05'), 9000, 200, 20, 20, 20);
select expect_true('4 the first reading 7 or more days after the post scores, later ones do not',
  (select s ->> 'basis' = 'day7' and s ->> 'points' = '198.0' and (s -> 'used' ->> 'read_at')::timestamptz = t134p_at('2026-12-24 05:05')
          and s -> 'latest' ->> 'likes' = '200'
     from creator_reel_score_run(:JUS, t134p_at('2026-12-27 09:00')) s));
-- A day-7 reading with a gap gives way to the next whole one.
update creator_post_readings set shares = null where applicant_id = :JUS and read_at = t134p_at('2026-12-24 05:05');
select expect_text('4 a whole reading goes before one with a gap',
  (creator_reel_score_run(:JUS, t134p_at('2026-12-27 09:00')) -> 'used' ->> 'likes'), '200');
update creator_post_readings set shares = null where applicant_id = :JUS and read_at = t134p_at('2026-12-26 05:05');
select expect_true('4 with none whole, the gap takes this Reel''s last known number and says so',
  (select s -> 'used' ->> 'likes' = '80' and s -> 'used' ->> 'shares' = '5' and s ->> 'filled' = '["shares"]' and s ->> 'points' = '194.0'
     from creator_reel_score_run(:JUS, t134p_at('2026-12-27 09:00')) s));
update creator_post_readings set shares = null where applicant_id = :JUS;
select expect_true('4 never known: left out of the points and named, not counted as 0',
  (select s ->> 'missing' = '["shares"]' and s -> 'used' ->> 'shares' is null and s ->> 'points' = '174.0'
     from creator_reel_score_run(:JUS, t134p_at('2026-12-27 09:00')) s));
-- Mia posted 30 December: no day-7 reading before the round locks.
update creator_deliverables set first_submitted_at = t134p_at('2026-12-30 18:00') where applicant_id = :MIA;
select t134p_read(:MIA, t134p_at('2027-01-03 05:05'), 100, 10, 1, 1, 1, t134p_at('2026-12-30 17:00'));
select expect_text('4 still so far on the 3rd', creator_reel_score_run(:MIA, t134p_at('2027-01-03 09:00')) ->> 'basis', 'so_far');
select t134p_read(:MIA, t134p_at('2027-01-04 05:05'), 300, 30, 1, 1, 1);
select expect_true('4 with no day-7 reading the final read scores',
  (select s ->> 'basis' = 'final' and s ->> 'points' = '43.0' from creator_reel_score_run(:MIA, t134p_at('2027-01-04 09:00')) s));
select t134p_read(:MIA, t134p_at('2027-01-07 05:05'), 99999, 999, 99, 99, 99);
select expect_text('4 a reading after the lock changes nothing', creator_reel_score_run(:MIA, t134p_at('2027-01-08 09:00')) ->> 'points', '43.0');
-- TikTok gives no reposts: whole without them.
select t134p_read(:TIK, t134p_at('2026-12-24 05:05'), 500, 10, 2, 1, null, t134p_at('2026-12-15 18:00'));
select expect_true('4 a TikTok Reel is whole without reposts',
  (select s ->> 'basis' = 'day7' and s ->> 'missing' = '[]' and s ->> 'points' = '23.0' from creator_reel_score_run(:TIK, t134p_at('2026-12-24 09:00')) s));

-- =============================================================================
-- 5. The rank
-- =============================================================================
select expect_text('5 by points, highest first; nobody without a Reel link',
  (select string_agg(r.place || ':' || a.name || ':' || r.points, ' ' order by r.place)
     from creator_round_ranking_run(t134p_c('Main'), '2026-12-01', t134p_at('2027-01-05 09:00')) r join creator_applicants a on a.id = r.applicant_id),
  '1:Jus:174.0 2:Mia:43.0 3:Tik:23.0');
update creator_post_readings set likes = 30 where applicant_id = :TIK;
select expect_text('5 a tie goes to the earlier posted time (Tik 15 December, Mia 30 December)',
  (select string_agg(r.place || ':' || a.name || ':' || r.points, ' ' order by r.place)
     from creator_round_ranking_run(t134p_c('Main'), '2026-12-01', t134p_at('2027-01-05 09:00')) r join creator_applicants a on a.id = r.applicant_id),
  '1:Jus:174.0 2:Tik:43.0 3:Mia:43.0');
update bookings set status = 'no_show' where member_id = (select member_id from creator_applicants where id = :TIK);
select expect_num('5 only creators who attended are ranked',
  (select count(*) from creator_round_ranking_run(t134p_c('Main'), '2026-12-01', t134p_at('2027-01-05 09:00')) r where r.applicant_id = :TIK), 0);
update bookings set status = 'attended' where member_id = (select member_id from creator_applicants where id = :TIK);
update creator_applicants set eligibility_override = false, eligibility_reason = 'x' where id = :MIA;
select expect_num('5 nor anybody marked not eligible',
  (select count(*) from creator_round_ranking_run(t134p_c('Main'), '2026-12-01', t134p_at('2027-01-05 09:00')) r where r.applicant_id = :MIA), 0);
update creator_applicants set eligibility_override = null, eligibility_reason = null where id = :MIA;
select expect_true('5 nobody is suggested before the final read is in',
  not creator_suggest_open_run(t134p_c('Main'), '2026-12-01', t134p_at('2027-01-04 04:00')));
insert into creator_read_runs (studio_id, kind, run_date, status) values (:S, 'final', '2027-01-04', 'done');
select expect_true('5 then somebody is', creator_suggest_open_run(t134p_c('Main'), '2026-12-01', t134p_at('2027-01-04 06:00')));
select expect_true('5 and from the lock day whatever the read did',
  creator_suggest_open_run(t134p_c('Main'), '2026-12-01', t134p_at('2027-01-05 00:01')));
delete from creator_read_runs where true;

-- Numbers typed in by the studio are a reading like any other.
select expect_text('5 a desk cannot type numbers', t134p_as(:DESK, format('select creator_numbers_enter(%L, ''{"likes":"5"}'')', :MIA)) ->> 'err', 'PT403');
select expect_text('5 nor a stranger', t134p_as(:OUT, format('select creator_numbers_enter(%L, ''{"likes":"5"}'')', :MIA)) ->> 'err', 'PT403');
select expect_text('5 not without a Reel link', t134p_as(:OWN, format('select creator_numbers_enter(%L, ''{"likes":"5"}'')', :NOA)) ->> 'err', 'PT409');
select expect_text('5 whole numbers only', t134p_as(:OWN, format('select creator_numbers_enter(%L, ''{"likes":"-5"}'')', :MIA)) ->> 'err', 'PT400');
select expect_text('5 at least one', t134p_as(:OWN, format('select creator_numbers_enter(%L, ''{"likes":""}'')', :MIA)) ->> 'err', 'PT400');
select expect_text('5 the owner can', t134p_as(:OWN, format('select creator_numbers_enter(%L, ''{"likes":"500","views":""}'')', :MIA)) ->> 'err', null);
select expect_true('5 marked as the studio''s, a blank as not available, and audited',
  (select r.source = 'studio' and r.likes = 500 and r.views is null and r.entered_by = :OWN::uuid from creator_post_readings r where r.applicant_id = :MIA and r.source = 'studio')
  and (select count(*) = 1 from audit_logs where studio_id = :S and action = 'creator.numbers_entered'));
select t134p_as(:OWN, format('select creator_numbers_enter(%L, ''{"likes":"600"}'')', :MIA)) is not null as again;
select expect_text('5 typing again replaces it and keeps the old one on record',
  (select string_agg(likes || case when superseded_at is null then '' else ' (replaced)' end, ',' order by likes) from creator_post_readings where applicant_id = :MIA and source = 'studio'),
  '500 (replaced),600');

-- =============================================================================
-- 6. Read now
-- =============================================================================
delete from creator_post_readings where true; delete from creator_read_runs where true;
-- A round open today, whatever today is.
select t134p_creator(5, 'Links', 'Ivy', greatest(date_trunc('month', now() at time zone 'Asia/Manila') at time zone 'Asia/Manila' + interval '1 minute', now() - interval '1 hour'),
                     null, null, null, :U1);
\set IVY '''c134a000-0000-0000-0000-0000000f0005'''
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, first_submitted_at)
values (:S, t134p_c('Links'), :IVY, 'post', 'https://www.instagram.com/reel/IVY1/', now());
select expect_text('6 a desk cannot', t134p_as(:DESK, format('select creator_read_now(%L)', t134p_c('Links'))) ->> 'err', 'PT403');
select expect_text('6 nor a stranger', t134p_as(:OUT, format('select creator_read_now(%L)', t134p_c('Links'))) ->> 'err', 'PT403');
select expect_text('6 the owner can', t134p_as(:OWN, format('select creator_read_now(%L)', t134p_c('Links'))) ->> 'status', 'running');
select expect_text('6 not while one is under way', t134p_as(:OWN, format('select creator_read_now(%L)', t134p_c('Links'))) ->> 'msg',
  'The numbers are being read right now. Give it a few minutes.');
select expect_true('6 the round page says it is reading, and Read now is off',
  (select (j -> 'round' ->> 'reading_now')::boolean and not (j -> 'round' ->> 'can_read_now')::boolean
     from (select t134p_as(:OWN, format('select creator_leaderboard(%L, %L)', t134p_c('Links'), date_trunc('month', studio_today(:S))::date)) as j) x));
update creator_read_jobs set state = 'done' where true; update creator_read_runs set status = 'done' where true;
select expect_text('6 once a day', t134p_as(:OWN, format('select creator_read_now(%L)', t134p_c('Links'))) ->> 'msg',
  'Read now works once a day, and it was used today.');
update creator_read_runs set status = 'failed', note = 'no answer' where true;
select expect_true('6 a Read now that did not work can be pressed again',
  (select (j -> 'round' ->> 'can_read_now')::boolean
     from (select t134p_as(:OWN, format('select creator_leaderboard(%L, %L)', t134p_c('Links'), date_trunc('month', studio_today(:S))::date)) as j) x));
update creator_read_runs set status = 'done', note = null where true;
update creator_read_runs set run_date = run_date - 1 where true;
select expect_text('6 again the next day', t134p_as(:OWN, format('select creator_read_now(%L)', t134p_c('Links'))) ->> 'status', 'running');
select expect_num('6 each is audited', (select count(*) from audit_logs where studio_id = :S and action = 'creator.numbers_read_now'), 2);
delete from creator_post_readings where true; delete from creator_read_runs where true;

-- =============================================================================
-- 7. The suggestion, the confirm, somebody else with a reason
-- =============================================================================
create temp table t134p_r as select (date_trunc('month', studio_today(:S)::timestamp) - interval '2 months')::date as r;
grant select on t134p_r to authenticated;
select t134p_creator(6, 'Past', 'Kit', ((select r from t134p_r) + 9 + time '10:00') at time zone 'Asia/Manila', ((select r from t134p_r) + 11 + time '09:00') at time zone 'Asia/Manila', 'https://www.instagram.com/reel/KIT1/');
select t134p_creator(7, 'Past', 'Lou', ((select r from t134p_r) + 9 + time '10:00') at time zone 'Asia/Manila', ((select r from t134p_r) + 11 + time '09:00') at time zone 'Asia/Manila', 'https://www.instagram.com/reel/LOU1/');
select t134p_creator(8, 'Past', 'Max', ((select r from t134p_r) + 9 + time '10:00') at time zone 'Asia/Manila', null, null);
\set KIT '''c134a000-0000-0000-0000-0000000f0006'''
\set LOU '''c134a000-0000-0000-0000-0000000f0007'''
\set MAX '''c134a000-0000-0000-0000-0000000f0008'''
select t134p_read(:KIT, ((select r from t134p_r) + 19 + time '05:05') at time zone 'Asia/Manila', 0, 90, 0, 0, 0);
select t134p_read(:LOU, ((select r from t134p_r) + 19 + time '05:05') at time zone 'Asia/Manila', 0, 80, 0, 0, 0);
-- A manual score from before is kept and changes nothing.
insert into creator_scores (studio_id, campaign_id, applicant_id, round, score, scored_by)
values (:S, t134p_c('Past'), :LOU, (select r from t134p_r), 5, :OWN);
create temp table t134p_lb as select t134p_as(:OWN, format('select creator_leaderboard(%L, %L)', t134p_c('Past'), (select r from t134p_r))) as j;
select expect_text('7 the leaderboard: the rank, the points, one suggested winner; an old score changes nothing',
  (select string_agg((x ->> 'place') || ':' || (x ->> 'name') || ':' || (x ->> 'points') || ':' || (x ->> 'suggested') || ':' || coalesce(x ->> 'score', '-'), ' ' order by o)
     from t134p_lb, jsonb_array_elements(j -> 'rows') with ordinality t(x, o) where x ->> 'list' = 'eligible'),
  '1:Kit:90.0:true:- 2:Lou:80.0:false:5');
select expect_num('7 nothing is sent by suggesting', (select count(*) from notifications where studio_id = :S), 0);
select expect_text('7 somebody else needs a reason',
  t134p_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', t134p_c('Past'), (select r from t134p_r), array[:LOU]::uuid[])) ->> 'reason', 'creator_reason_needed');
select expect_text('7 so does nobody at all',
  t134p_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[], ''  '')', t134p_c('Past'), (select r from t134p_r), array[]::uuid[])) ->> 'reason', 'creator_reason_needed');
select expect_text('7 a reason never makes somebody without a Reel link a winner',
  t134p_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[], ''Because'')', t134p_c('Past'), (select r from t134p_r), array[:MAX]::uuid[])) ->> 'msg', 'Max has not sent their Reel link yet.');
select expect_text('7 a desk still cannot confirm',
  t134p_as(:DESK, format('select creator_confirm_winners(%L, %L, %L::uuid[])', t134p_c('Past'), (select r from t134p_r), array[:KIT]::uuid[])) ->> 'err', 'PT403');
select expect_num('7 the refusals sent nothing', (select count(*) from notifications where studio_id = :S), 0);
select expect_text('7 with a reason it goes through',
  t134p_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[], ''Kit asked to step aside'')', t134p_c('Past'), (select r from t134p_r), array[:LOU]::uuid[])) ->> 'winners', '1');
select expect_true('7 audited: the suggestion, the choice, the reason and the ranking',
  (select after -> 'suggested' ->> 0 = :KIT and after ->> 'reason' = 'Kit asked to step aside' and jsonb_array_length(after -> 'ranking') = 2
          and after -> 'ranking' -> 0 ->> 'points' = '90.0'
     from audit_logs where studio_id = :S and action = 'creator.winners_confirmed'));
select expect_text('7 the emails as before: the winner, and the other with a Reel in',
  (select string_agg(n.template_key || ':' || m.first_name, ',' order by n.template_key desc) from notifications n join members m on m.id = n.member_id where n.studio_id = :S),
  'creator_winner:Lou,creator_not_selected:Kit');
delete from notifications where studio_id = :S;

-- =============================================================================
-- 8. A links-only round, and one before it
-- =============================================================================
delete from creator_deliverables where applicant_id = :IVY;
update creator_campaigns set links_only_from = date '2099-01-01' where id = t134p_c('Links');
select expect_text('8 before it: the story is still asked for',
  t134p_as(:U1, format('select creator_submit_post(%L, ''instagram.com/reel/IVY1'', ''instagram.com/p/IVY2'')', :IVY)) ->> 'reason', 'creator_incomplete');
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url, first_submitted_at)
values (:S, t134p_c('Links'), :IVY, 'post', 'https://www.instagram.com/reel/IVY1/', 'https://www.instagram.com/p/IVY2/', now());
select expect_true('8 before it: the insights step stays, with its date',
  (select (p ->> 'insights_step')::boolean and p ->> 'insights_due' is not null and creator_owes_run(:IVY) = 'insights'
     from creator_progress_run(:IVY, now()) p));
delete from creator_deliverables where applicant_id = :IVY;

update creator_campaigns set links_only_from = date_trunc('month', studio_today(:S))::date where id = t134p_c('Links');
select expect_true('8 a links-only round has no insights step or date',
  (select not (p ->> 'insights_step')::boolean and p ->> 'insights_due' is null from creator_progress_run(:IVY, now()) p));
select expect_true('8 the post reminder asks for the links only, no story',
  creator_remind_payload_run(:IVY, now()) -> 'payload' ->> 'deliverables_line' = 'your Reel link and your feed post link');
select expect_text('8 links are enough: posted, and that is all',
  t134p_as(:U1, format('select creator_submit_post(%L, ''instagram.com/reel/IVY1'', ''instagram.com/p/IVY2'')', :IVY)) ->> 'status', 'posted');
select expect_text('8 both links are still needed',
  t134p_as(:U1, format('select creator_submit_post(%L, ''instagram.com/reel/IVY1'')', :IVY)) ->> 'reason', 'creator_incomplete');
select expect_text('8 one email, the new one, with no insights in it',
  (select string_agg(template_key || ':' || (payload::text ilike '%insights%'), ',') from notifications where studio_id = :S), 'creator_post_in:false');
select expect_text('8 nothing more is owed', creator_owes_run(:IVY), null);
select expect_true('8 and nothing is open on the creator page''s reminder', not coalesce(member_creator_open_run((select member_id from creator_applicants where id = :IVY)), false));
select expect_text('8 insights are refused, in words',
  t134p_as(:U1, format('select creator_submit_insights(%L, array[''x''], 1, 1, 1, 1, 1)', :IVY)) ->> 'reason', 'creator_no_insights');
select expect_text('8 and staff cannot ask for a fix of them',
  t134p_as(:OWN, format('select creator_request_fix(%L, ''insights'', ''x'')', :IVY)) ->> 'msg', 'This round has no insights step.');
select sweep_creator_reminders(now() + make_interval(days => d)) is not null as swept from generate_series(1, 9) d;
select expect_num('8 no reminder follows', (select count(*) from notifications where studio_id = :S and template_key in ('creator_insights_reminder', 'creator_post_reminder')
  and member_id = (select member_id from creator_applicants where id = :IVY)), 0);
select expect_text('8 Needs a fix on the post still goes through',
  t134p_as(:OWN, format('select creator_request_fix(%L, ''post'', ''Please make it public'')', :IVY)) ->> 'err', null);
select expect_text('8 and is owed', creator_owes_run(:IVY), 'fix');
select expect_true('8 the new email renders with nothing left unfilled, for a studio on the default wording',
  (select not (x.body ~ '\{[a-z_]+\}') and x.body like '%rank the round automatically by them.%'
     from (select replace(replace(replace(replace(replace(t.text_body, '{first_name}', 'Ivy'), '{round_month}', n.payload ->> 'round_month'),
                          '{selection_date}', n.payload ->> 'selection_date'), '{creator_url}', n.payload ->> 'creator_url'), '{studio_name}', 'S') as body
             from notification_templates t join notifications n on n.template_key = t.key and n.studio_id = :S
            where t.key = 'creator_post_in') x));
select expect_true('8 no em dash in it', (select subject || text_body || html_body not like '%—%' from notification_templates where key = 'creator_post_in'));

-- =============================================================================
-- 9. Grants, RLS, the clock
-- =============================================================================
select expect_num('9 a desk reads no readings', (t134p_as(:DESK, 'select to_jsonb(count(*)) from creator_post_readings') #>> '{}')::int, 0);
select expect_num('9 nor a creator', (t134p_as(:U1, 'select to_jsonb(count(*)) from creator_post_readings') #>> '{}')::int, 0);
select expect_true('9 the owner does', (t134p_as(:OWN, 'select to_jsonb(count(*)) from creator_post_readings') #>> '{}')::int > 0);
select expect_text('9 nobody signed in writes one', t134p_as(:OWN, 'insert into creator_post_readings default values returning ''null''::jsonb') ->> 'err', '42501');
select expect_text('9 the jobs are the backend''s alone', t134p_as(:OWN, 'select to_jsonb(count(*)) from creator_read_jobs') ->> 'err', '42501');
select expect_num('9 only the three staff functions are open to a signed-in user',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('authenticated', p.oid, 'execute')
     and p.proname in ('creator_post_key', 'creator_points', 'creator_link_unreadable_run', 'creator_round_lock_run', 'creator_reel_score_run',
       'creator_round_ranking_run', 'creator_suggest_open_run', 'creator_read_items_run', 'creator_read_due_run', 'creator_read_post_run',
       'creator_read_finish_run', 'creator_read_begin_run', 'creator_read_apply_run', 'sweep_creator_reads', 'creator_read_next_run',
       'creator_read_alert_run', 'creator_read_now', 'creator_numbers_enter', 'creator_confirm_winners')), 3);
select expect_text('9 the sweep is in the existing every-2-minutes group, no new start',
  (select string_agg(jobname, ',') from cron.job where command like '%sweep_creator_reads%'), 'studiior-every-2-min');
select expect_num('9 anon is sixteen', (select count(*) from pg_proc q where q.pronamespace = 'public'::regnamespace and has_function_privilege('anon', q.oid, 'execute')
     and q.proname not like 'expect\_%' and q.proname not like 't134p\_%'), 16);
