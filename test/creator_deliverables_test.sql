-- =============================================================================
-- Step 30: Decision 134 (b), creator deliverables, reminders, insights, and
-- creators are not members.
-- UUID space c134b000, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
--   1. Every status in order on fixed dates (session 28 Jan 2026, studio time),
--      due days across the month boundary, the post day, the lock at the start
--      of the selection day, the stored decisions; a late-night session counts
--      on its studio-local day.
--   2. Submitting: not attended, someone else's entry, a bad link, a missing
--      item, insights before the post, a path outside the creator's folder, a
--      good post (link normalised, story stored, received email once), an edit
--      keeps the first submitted time; insights (1 to 4 screenshots, numbers),
--      received once; the lock refuses with the closed line.
--   3. Every deliverable on the campaign's list is required; a reel-only
--      campaign needs only the reel.
--   4. Reminders: 10:00 studio time, two days before and on the due day, once
--      each, never after the step is in.
--   5. Needs a fix: desk-up only, audited, the email, status unchanged.
--   6. RLS: a creator reads only their own deliverables, uploads and files;
--      staff of the studio read them; nobody writes the tables directly.
--   7. Creator-only: one assertion per reader, then back in once the creator
--      buys a real plan (and joined_on moves to that day).
--   8. The staff rows and funnel; anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
-- Decision 134 (p): this suite covers the rounds with an insights step, whatever
-- today is. The links-only rounds are in test/creator_numbers_test.sql.
alter table creator_campaigns alter column links_only_from set default date '2099-01-01';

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
create or replace function t134b_as(uid text, sql text) returns jsonb language plpgsql as $$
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
-- Local time in Manila to timestamptz.
create or replace function t134b_at(p text) returns timestamptz language sql as $$
  select p::timestamp at time zone 'Asia/Manila' $$;

\set S '''c134b000-0000-0000-0000-000000000001'''
\set OWN '''c134b000-0000-0000-0000-0000000000a1'''
\set DESK '''c134b000-0000-0000-0000-0000000000a2'''
\set OUT '''c134b000-0000-0000-0000-0000000000a3'''
\set U1 '''c134b000-0000-0000-0000-0000000000e1'''
\set U2 '''c134b000-0000-0000-0000-0000000000e2'''
\set U3 '''c134b000-0000-0000-0000-0000000000e3'''
\set R '''c134b000-0000-0000-0000-00000000ae01'''
\set PLAN '''c134b000-0000-0000-0000-00000000b001'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134b000-0000-0000-0000-0000000000a1', 'c134b-own@example.com', now()),
  ('c134b000-0000-0000-0000-0000000000a2', 'c134b-desk@example.com', now()),
  ('c134b000-0000-0000-0000-0000000000a3', 'c134b-out@example.com', now()),
  ('c134b000-0000-0000-0000-0000000000e1', 'c134b-one@creator.example', now()),
  ('c134b000-0000-0000-0000-0000000000e2', 'c134b-two@creator.example', now()),
  ('c134b000-0000-0000-0000-0000000000e3', 'c134b-three@creator.example', now()),
  ('c134b000-0000-0000-0000-0000000000e4', 'c134b-four@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134b000%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Creator Deliverables Studio', 'c134b-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             retention_tasks_enabled, free_first_class_enabled, guest_passes_enabled) values
  (:S, false, '12h', 30, 0, true, true, true);
insert into locations (id, studio_id, name, is_primary) values
  ('c134b000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134b000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134b-own@example.com', 'owner', 'active'),
  ('c134b000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134b-desk@example.com', 'front_desk', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134b000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
-- R: an ordinary member on a real plan, the control for every reader.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status) values
  (:PLAN, :S, '10 Class Pack', 'class_pack', 500000, 'PHP', 10, 'public', 'active');
insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in, joined_on) values
  (:R, :S, 'Rae', 'Regular', 'c134b-rae@example.com', 'active', true, (now() at time zone 'Asia/Manila')::date);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on)
values (:S, :R, :PLAN, 'active', 500000, 'PHP', current_date - 1, 5, (now() at time zone 'Asia/Manila')::date + 3);

-- The campaign: reel, feed post and story; 7 and 7 days; selection day 5.
create temp table t134b_c as
select (t134b_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
          '{"name":"Collab","deliverables":["reel","feed_post","story"],"posting_days":7,"insights_days":7,"selection_day":5}')) ->> 'id')::uuid as id;
grant select on t134b_c to authenticated;
select expect_true('0 fixture: campaign saved', (select id is not null from t134b_c));
insert into creator_applicants (id, studio_id, campaign_id, name, email, instagram_handle)
select v.id::uuid, :S, (select id from t134b_c), v.n, v.e, v.h
  from (values ('c134b000-0000-0000-0000-0000000f0001', 'One Creator', 'c134b-one@creator.example', '@one'),
               ('c134b000-0000-0000-0000-0000000f0002', 'Two Creator', 'c134b-two@creator.example', '@two'),
               ('c134b000-0000-0000-0000-0000000f0003', 'Three Creator', 'c134b-three@creator.example', '@three'),
               ('c134b000-0000-0000-0000-0000000f0004', 'Four Creator', 'c134b-four@creator.example', '@four'),
               ('c134b000-0000-0000-0000-0000000f0005', 'Five Creator', 'c134b-five@creator.example', '@five'),
               ('c134b000-0000-0000-0000-0000000f0006', 'Six Creator', 'c134b-six@creator.example', '@six'),
               ('c134b000-0000-0000-0000-0000000f0007', 'Seven Imported', 'c134b-seven@creator.example', '@seven')) v(id, n, e, h);
\set A1 '''c134b000-0000-0000-0000-0000000f0001'''
\set A2 '''c134b000-0000-0000-0000-0000000f0002'''
\set A3 '''c134b000-0000-0000-0000-0000000f0003'''
\set A4 '''c134b000-0000-0000-0000-0000000f0004'''
\set A5 '''c134b000-0000-0000-0000-0000000f0005'''
\set A6 '''c134b000-0000-0000-0000-0000000f0006'''
\set A7 '''c134b000-0000-0000-0000-0000000f0007'''
select expect_text('0 fixture: six creators invited (the seventh stays imported)',
  (select x ->> 'sent' from (select t134b_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     array[:A1, :A2, :A3, :A4, :A5, :A6]::uuid[])) x) y), '6');
-- One, three and four log in; two logs in later (signed_in in part 1).
update members set user_id = u.id
  from auth.users u where lower(members.email) = lower(u.email) and members.studio_id = :S
   and u.id in (:U1, :U3);
create temp table t134b_m as
select a.id as applicant_id, a.member_id from creator_applicants a where a.studio_id = :S;
grant select on t134b_m to authenticated;
create or replace function t134b_mem(p_app uuid) returns uuid language sql as $$
  select member_id from creator_applicants where id = p_app $$;
-- Creator sessions and a booking on one, as the creator's own.
create or replace function t134b_session(p_id text, p_at timestamptz) returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at,
                                 capacity, status, staffing, name, creator_campaign_id, hidden_from_members)
  values (p_id::uuid, 'c134b000-0000-0000-0000-000000000001', 'c134b000-0000-0000-0000-00000000000a',
          'c134b000-0000-0000-0000-00000000cc01', p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned',
          'Creator session', (select id from t134b_c), true);
  return p_id::uuid;
end $$;
create or replace function t134b_book(p_id text, p_occ uuid, p_app uuid, p_status text) returns uuid language plpgsql as $$
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (p_id::uuid, 'c134b000-0000-0000-0000-000000000001', p_occ, t134b_mem(p_app), p_status::booking_status, 'comp', now());
  return p_id::uuid;
end $$;
delete from notifications where studio_id = :S;

-- =============================================================================
-- 1. Statuses, in order, on fixed dates
-- =============================================================================
select expect_text('1 imported: never invited', creator_status_run(:A7), 'imported');
select expect_text('1 invited: invited, no login yet', creator_status_run(:A2), 'invited');
update members set user_id = :U2 where id = t134b_mem(:A2);
select expect_text('1 signed_in: their member has a login', creator_status_run(:A2), 'signed_in');
select t134b_session('c134b000-0000-0000-0000-0000000c0001', t134b_at('2026-01-28 10:00'));
select t134b_book('c134b000-0000-0000-0000-0000000b0001', 'c134b000-0000-0000-0000-0000000c0001', :A2, 'waitlisted');
select expect_text('1 booked: a waitlisted booking shows as booked', creator_status_run(:A2), 'booked');
update bookings set status = 'booked' where id = 'c134b000-0000-0000-0000-0000000b0001';
select expect_text('1 booked: a live booking', creator_status_run(:A2), 'booked');
update bookings set status = 'late_cancelled', cancelled_at = now() where id = 'c134b000-0000-0000-0000-0000000b0001';
select expect_text('1 late_cancelled: a late cancel reads apart (Decision 134 (j))', creator_status_run(:A2), 'late_cancelled');
update bookings set status = 'no_show' where id = 'c134b000-0000-0000-0000-0000000b0001';
select expect_text('1 no_show', creator_status_run(:A2), 'no_show');
update bookings set status = 'attended' where id = 'c134b000-0000-0000-0000-0000000b0001';
select expect_text('1 attended: the session day itself', creator_status_run(:A2, t134b_at('2026-01-28 18:00')), 'attended');
select expect_text('1 post_due: from the day after', creator_status_run(:A2, t134b_at('2026-01-29 00:05')), 'post_due');
select expect_text('1 the post is due 4 Feb (7 days, across the month)',
  creator_progress_run(:A2, t134b_at('2026-01-29 09:00')) ->> 'post_due', '2026-02-04');
select expect_text('1 post_due still on the due day, to its last minute', creator_status_run(:A2, t134b_at('2026-02-04 23:59')), 'post_due');
select expect_text('1 overdue_post: the day after the due day', creator_status_run(:A2, t134b_at('2026-02-05 00:01')), 'overdue_post');
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url, first_submitted_at)
values (:S, (select id from t134b_c), :A2, 'post', 'https://www.instagram.com/reel/AAA/', 'https://www.instagram.com/p/BBB/',
        t134b_at('2026-02-03 15:00'));
select expect_text('1 posted: the day the post went in', creator_status_run(:A2, t134b_at('2026-02-03 18:00')), 'posted');
select expect_text('1 insights_due: the day after', creator_status_run(:A2, t134b_at('2026-02-04 08:00')), 'insights_due');
select expect_text('1 insights are due 10 Feb (7 days from the post day)',
  creator_progress_run(:A2, t134b_at('2026-02-04 08:00')) ->> 'insights_due', '2026-02-10');
select expect_text('1 insights_due on its due day', creator_status_run(:A2, t134b_at('2026-02-10 23:00')), 'insights_due');
select expect_text('1 overdue_insights: the day after', creator_status_run(:A2, t134b_at('2026-02-11 09:00')), 'overdue_insights');
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, views, first_submitted_at)
values (:S, (select id from t134b_c), :A2, 'insights', 900, t134b_at('2026-02-11 10:00'));
select expect_text('1 insights_in', creator_status_run(:A2, t134b_at('2026-02-11 11:00')), 'insights_in');
select expect_text('1 the January round closes on 5 Feb',
  creator_progress_run(:A2, t134b_at('2026-02-01 09:00')) ->> 'selection_date', '2026-02-05');
select expect_text('1 not locked at 23:59 on 4 Feb',
  creator_progress_run(:A2, t134b_at('2026-02-04 23:59')) ->> 'locked', 'false');
select expect_text('1 locked from the start of 5 Feb, studio time',
  creator_progress_run(:A2, t134b_at('2026-02-05 00:00')) ->> 'locked', 'true');
update creator_applicants set decision = 'not_selected' where id = :A2;
select expect_text('1 not_selected (a stored decision) comes first', creator_status_run(:A2, t134b_at('2026-02-11 11:00')), 'not_selected');
update creator_applicants set decision = 'withdrawn' where id = :A2;
select expect_text('1 withdrawn comes first', creator_status_run(:A2, t134b_at('2026-02-11 11:00')), 'withdrawn');
update creator_applicants set decision = 'winner', decision_round = '2026-01-01' where id = :A2;
select expect_text('1 a stored winner with no prize yet reads winner (Decision 134 (c))', creator_status_run(:A2, t134b_at('2026-02-11 11:00')), 'winner');
update creator_applicants set decision = null, decision_round = null where id = :A2;
-- 07:00 on 28 Feb in Manila is 23:00 on 27 Feb UTC: the studio day counts.
select t134b_session('c134b000-0000-0000-0000-0000000c0003', t134b_at('2026-02-28 07:00'));
select t134b_book('c134b000-0000-0000-0000-0000000b0003', 'c134b000-0000-0000-0000-0000000c0003', :A3, 'attended');
select expect_text('1 a 07:00 session counts on its studio day (28 Feb), due 7 Mar, closes 5 Mar',
  (select concat_ws('/', p ->> 'session_day', p ->> 'post_due', p ->> 'selection_date')
     from (select creator_progress_run(:A3, t134b_at('2026-02-28 09:00')) as p) x),
  '2026-02-28/2026-03-07/2026-03-05');

-- =============================================================================
-- 2. Submitting (creator one, a session yesterday)
-- =============================================================================
\set P1 '''c134b000-0000-0000-0000-000000000001/'''
select t134b_session('c134b000-0000-0000-0000-0000000c0010', now() + interval '2 days');
select t134b_book('c134b000-0000-0000-0000-0000000b0010', 'c134b000-0000-0000-0000-0000000c0010', :A1, 'booked');
select expect_text('2 nothing to submit before the session (creator_not_attended)',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://www.instagram.com/reel/abc/', 'https://www.instagram.com/p/def/')) ->> 'reason', 'creator_not_attended');
select t134b_session('c134b000-0000-0000-0000-0000000c0011', now() - interval '1 day');
select t134b_book('c134b000-0000-0000-0000-0000000b0011', 'c134b000-0000-0000-0000-0000000c0011', :A1, 'attended');
update bookings set status = 'cancelled', cancelled_at = now() where id = 'c134b000-0000-0000-0000-0000000b0010';
select expect_text('2 a creator cannot submit for someone else',
  t134b_as(:U3, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://www.instagram.com/reel/abc/', 'https://www.instagram.com/p/def/')) ->> 'err', 'PT403');
select expect_text('2 nor can a stranger',
  t134b_as(:OUT, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://www.instagram.com/reel/abc/', 'https://www.instagram.com/p/def/')) ->> 'err', 'PT403');
select expect_text('2 text that is not a web link is refused (Decision 134 (n) as amended)',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'my reel', 'https://www.instagram.com/p/def/')) ->> 'msg',
  'Your Reel link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.');
select expect_text('2 a link with no address is refused (creator_bad_link)',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://', 'https://www.instagram.com/p/def/')) ->> 'reason', 'creator_bad_link');
-- Decision 134 (i): the link rule, each accepted shape and each refused one.
select expect_true('2 134i an Instagram reel link is accepted', creator_link_ok('https://www.instagram.com/reel/DdsSgqeyHcT/?evlk=x'));
select expect_true('2 134i an Instagram post link is accepted', creator_link_ok('instagram.com/p/Abc_1/'));
select expect_true('2 134i a TikTok video link is accepted', creator_link_ok('https://www.tiktok.com/@kai.x_chan/video/7412345678901234567?lang=en'));
select expect_true('2 134i an m.tiktok.com video link is accepted', creator_link_ok('m.tiktok.com/@kai/video/1'));
select expect_true('2 134i a vt.tiktok.com share link is accepted', creator_link_ok('https://vt.tiktok.com/ZSp78UXcC/'));
select expect_true('2 134i a tiktok.com/t share link is accepted', creator_link_ok('tiktok.com/t/ZT8abc'));
select expect_true('2 134n any other web link is accepted too, a profile included',
  creator_link_ok('https://linktr.ee/kai') and creator_link_ok('https://www.tiktok.com/@kai')
  and creator_link_ok('https://instagram.com/kai') and not creator_link_ok('kai') and not creator_link_ok(null));
select expect_text('2 an address in the feed post field is refused (creator_bad_link)',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://www.instagram.com/reel/abc/', 'one@example.com')) ->> 'reason', 'creator_bad_link');
select expect_text('2 every link is needed (creator_incomplete)',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, null, null)', :A1,
    'https://www.instagram.com/reel/abc/')) ->> 'reason', 'creator_incomplete');
select expect_text('2 the story screenshot is needed too',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://www.instagram.com/reel/abc/', 'https://www.instagram.com/p/def/')) ->> 'msg',
  'Add a screenshot of your story before you submit.');
select expect_text('2 insights before the post are refused (creator_post_first)',
  t134b_as(:U1, format('select creator_submit_insights(%L, %L::text[], 10, null, null, null, null)', :A1,
    array[:P1 || (select id from t134b_c)::text || '/' || :A1 || '/i1.jpg'])) ->> 'reason', 'creator_post_first');

-- Files: the creator uploads under their own folder (storage RLS), not another's.
create or replace function t134b_put(uid text, p_path text, p_size int) returns jsonb language sql as $$
  select t134b_as(uid, format(
    'with x as (insert into storage.objects (bucket_id, name, owner, metadata) values (%L, %L, %L::uuid, %L::jsonb) returning 1) select to_jsonb(count(*)) from x',
    'creator-uploads', p_path, uid, json_build_object('size', p_size, 'mimetype', 'image/jpeg')::text));
$$;
create temp table t134b_p as
select (:P1 || (select id from t134b_c)::text || '/' || :A1 || '/') as one,
       (:P1 || (select id from t134b_c)::text || '/' || :A3 || '/') as three;
grant select on t134b_p to authenticated;
select expect_text('2 creator one uploads a story into her own folder',
  t134b_put(:U1, (select one from t134b_p) || 'story.jpg', 240000)::text, '1');
select expect_text('2 but not into creator three''s folder',
  t134b_put(:U1, (select three from t134b_p) || 'story.jpg', 240000) ->> 'err', '42501');
select expect_text('2 nor can a stranger upload into hers',
  t134b_put(:OUT, (select one from t134b_p) || 'x.jpg', 240000) ->> 'err', '42501');
insert into storage.objects (bucket_id, name, metadata) values
  ('creator-uploads', (select three from t134b_p) || 'story.jpg', '{"size": 1000}');
select expect_text('2 a path outside her folder is refused (creator_bad_upload)',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, %L)', :A1,
    'https://www.instagram.com/reel/abc/', 'https://www.instagram.com/p/def/',
    (select three from t134b_p) || 'story.jpg')) ->> 'reason', 'creator_bad_upload');
select expect_text('2 a file that never finished uploading is refused',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, %L)', :A1,
    'https://www.instagram.com/reel/abc/', 'https://www.instagram.com/p/def/',
    (select one from t134b_p) || 'missing.jpg')) ->> 'msg', 'That screenshot did not finish uploading. Try it again.');
select expect_text('2 the post goes in',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, %L)', :A1,
    'instagram.com/reel/Abc_1-2/?igsh=xyz', 'https://www.instagram.com/p/def/',
    (select one from t134b_p) || 'story.jpg')) ->> 'status', 'posted');
select expect_text('2 a link without https is stored with it',
  (select reel_url from creator_deliverables where applicant_id = :A1 and kind = 'post'),
  'https://instagram.com/reel/Abc_1-2/?igsh=xyz');
select expect_text('2 the story screenshot is stored with its size',
  (select u.kind || '/' || u.bytes from creator_uploads u join creator_deliverables d on d.id = u.deliverable_id
    where d.applicant_id = :A1), 'story/240000');
select expect_num('2 the received email is queued once',
  (select count(*) from notifications where member_id = t134b_mem(:A1) and template_key = 'creator_post_received'), 1);
create temp table t134b_first as
select first_submitted_at as f from creator_deliverables where applicant_id = :A1 and kind = 'post';
update creator_deliverables set first_submitted_at = first_submitted_at - interval '1 minute',
                                updated_at = updated_at - interval '1 minute'
 where applicant_id = :A1 and kind = 'post';
select expect_text('2 an edit saves',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://www.instagram.com/reels/NEW/', 'https://www.instagram.com/p/def/')) ->> 'status', 'posted');
select expect_true('2 the edit keeps the first submitted time and moves updated_at',
  (select d.first_submitted_at = f.f - interval '1 minute' and d.updated_at > d.first_submitted_at
     from creator_deliverables d, t134b_first f where d.applicant_id = :A1 and d.kind = 'post'));
-- Decision 134 (n): a fix re-sent with a username link and a share link, text around one of them.
select expect_text('2 134n a username Reel link and a share link save',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'My Reel: https://www.instagram.com/one.moves/reel/DSabc123/?igsh=MWxy== ', 'instagram.com/share/p/BAP9x2kQmZ')) ->> 'status', 'posted');
select expect_text('2 134n stored as pasted, trimmed',
  (select reel_url || ' ' || post_url from creator_deliverables where applicant_id = :A1 and kind = 'post'),
  'https://www.instagram.com/one.moves/reel/DSabc123/?igsh=MWxy== https://instagram.com/share/p/BAP9x2kQmZ');
select expect_text('2 134n a refused feed post link is named',
  t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
    'https://www.instagram.com/reel/abc/', 'see my page')) ->> 'msg',
  'Your feed post link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.');
-- Back to the links the later sections expect.
select t134b_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1,
  'https://www.instagram.com/reels/NEW/', 'https://www.instagram.com/p/def/')) is not null as restored;
select expect_true('2 the story is kept when the edit sends no new one',
  (select count(*) = 1 from creator_uploads u join creator_deliverables d on d.id = u.deliverable_id where d.applicant_id = :A1));
select expect_num('2 and no second received email',
  (select count(*) from notifications where member_id = t134b_mem(:A1) and template_key = 'creator_post_received'), 1);

select t134b_put(:U1, (select one from t134b_p) || 'i' || g || '.jpg', 100000 + g) from generate_series(1, 5) g;
select expect_text('2 five insight screenshots are refused',
  t134b_as(:U1, format('select creator_submit_insights(%L, %L::text[], null, null, null, null, null)', :A1,
    (select array_agg((select one from t134b_p) || 'i' || g || '.jpg') from generate_series(1, 5) g))) ->> 'msg', 'Up to 4 screenshots.');
select expect_text('2 none is refused',
  t134b_as(:U1, format('select creator_submit_insights(%L, %L::text[], null, null, null, null, null)', :A1,
    array[]::text[])) ->> 'msg', 'Add at least one screenshot of your insights.');
select expect_text('2 a negative number is refused',
  t134b_as(:U1, format('select creator_submit_insights(%L, %L::text[], -1, null, null, null, null)', :A1,
    array[(select one from t134b_p) || 'i1.jpg'])) ->> 'reason', 'creator_bad_number');
select expect_text('2 the insights go in with one screenshot and the numbers',
  t134b_as(:U1, format('select creator_submit_insights(%L, %L::text[], 1200, 900, 80, 12, 5)', :A1,
    array[(select one from t134b_p) || 'i1.jpg'])) ->> 'status', 'insights_in');
select expect_text('2 the numbers are stored',
  (select concat_ws('/', views, reach, likes, saves, shares) from creator_deliverables where applicant_id = :A1 and kind = 'insights'),
  '1200/900/80/12/5');
select expect_text('2 an edit to three screenshots (one dropped, two added)',
  t134b_as(:U1, format('select creator_submit_insights(%L, %L::text[], 1300, null, null, null, null)', :A1,
    array[(select one from t134b_p) || 'i2.jpg', (select one from t134b_p) || 'i3.jpg', (select one from t134b_p) || 'i4.jpg'])) ->> 'status', 'insights_in');
select expect_text('2 the insights now carry exactly those three',
  (select string_agg(regexp_replace(u.storage_path, '^.*/', ''), ',' order by u.storage_path)
     from creator_uploads u join creator_deliverables d on d.id = u.deliverable_id
    where d.applicant_id = :A1 and d.kind = 'insights'), 'i2.jpg,i3.jpg,i4.jpg');
select expect_num('2 the insights received email is queued once',
  (select count(*) from notifications where member_id = t134b_mem(:A1) and template_key = 'creator_insights_received'), 1);

-- The lock: move creator three's session two months back; her round is closed.
update class_occurrences set starts_at = date_trunc('month', now()) - interval '40 days',
                             ends_at = date_trunc('month', now()) - interval '40 days' + interval '50 minutes'
 where id = 'c134b000-0000-0000-0000-0000000c0003';
select expect_text('2 a closed round refuses the post with the closed line',
  t134b_as(:U3, format('select creator_submit_post(%L, %L, %L, %L)', :A3,
    'https://www.instagram.com/reel/abc/', 'https://www.instagram.com/p/def/', (select three from t134b_p) || 'story.jpg')) ->> 'msg',
  (select 'Submissions for ' || to_char(d, 'FMMonth') || ' closed on 5 ' || to_char(d + interval '1 month', 'FMMonth') || '.'
     from (select ((date_trunc('month', now()) - interval '40 days') at time zone 'Asia/Manila')::date as d) x));
select expect_text('2 and the insights (creator_locked)',
  t134b_as(:U3, format('select creator_submit_insights(%L, %L::text[], 1, null, null, null, null)', :A3,
    array[(select three from t134b_p) || 'story.jpg'])) ->> 'reason', 'creator_locked');

-- =============================================================================
-- 3. The campaign's list decides what is required
-- =============================================================================
update creator_campaigns set deliverables = array['reel'] where id = (select id from t134b_c);
select t134b_session('c134b000-0000-0000-0000-0000000c0014', now() - interval '1 day' - interval '2 hours');
select t134b_book('c134b000-0000-0000-0000-0000000b0014', 'c134b000-0000-0000-0000-0000000c0014', :A4, 'attended');
update members set user_id = 'c134b000-0000-0000-0000-0000000000e4' where id = t134b_mem(:A4);
select expect_text('3 a reel-only campaign takes the reel alone',
  t134b_as('c134b000-0000-0000-0000-0000000000e4', format('select creator_submit_post(%L, %L, null, null)', :A4,
    'https://www.instagram.com/reel/only/')) ->> 'status', 'posted');
select expect_true('3 and stores no feed post link',
  (select post_url is null from creator_deliverables where applicant_id = :A4 and kind = 'post'));
select expect_text('3 134i a TikTok video link is taken as the reel (an edit)',
  t134b_as('c134b000-0000-0000-0000-0000000000e4', format('select creator_submit_post(%L, %L, null, null)', :A4,
    'vt.tiktok.com/ZSp78UXcC/')) ->> 'status', 'posted');
select expect_text('3 134i and stored as given, with https added as for Instagram',
  (select reel_url from creator_deliverables where applicant_id = :A4 and kind = 'post'), 'https://vt.tiktok.com/ZSp78UXcC/');
update creator_campaigns set deliverables = array['reel','feed_post','story'] where id = (select id from t134b_c);

-- =============================================================================
-- 4. Reminders (creator five, session 2 Mar 2026: post due 9 Mar, closes 5 Apr)
-- =============================================================================
select t134b_session('c134b000-0000-0000-0000-0000000c0015', t134b_at('2026-03-02 09:00'));
select t134b_book('c134b000-0000-0000-0000-0000000b0015', 'c134b000-0000-0000-0000-0000000c0015', :A5, 'attended');
create or replace function t134b_rem(p_kind text) returns bigint language sql as $$
  select count(*) from notifications where member_id = t134b_mem('c134b000-0000-0000-0000-0000000f0005')
     and template_key = 'creator_' || p_kind || '_reminder' $$;
select sweep_creator_reminders(t134b_at('2026-03-07 09:00'));
select expect_num('4 before 10:00 on 7 Mar: nothing yet', t134b_rem('post'), 0);
select sweep_creator_reminders(t134b_at('2026-03-07 10:01'));
select expect_num('4 at 10:00 two days before: the post reminder', t134b_rem('post'), 1);
select expect_text('4 it says the day',
  (select payload ->> 'due_when' from notifications where member_id = t134b_mem(:A5) and template_key = 'creator_post_reminder'),
  'on Monday 9 March');
select expect_text('4 and what to add (the campaign''s list)',
  (select payload ->> 'deliverables_line' from notifications where member_id = t134b_mem(:A5) and template_key = 'creator_post_reminder'),
  'your Reel link, your feed post link and a screenshot of your story');
select sweep_creator_reminders(t134b_at('2026-03-07 15:00'));
select sweep_creator_reminders(t134b_at('2026-03-08 10:30'));
select expect_num('4 once per day: none again on 7 Mar, none on 8 Mar', t134b_rem('post'), 1);
select sweep_creator_reminders(t134b_at('2026-03-09 10:00'));
select sweep_creator_reminders(t134b_at('2026-03-09 18:00'));
select expect_num('4 on the due day: the second, once', t134b_rem('post'), 2);
select expect_text('4 it says today',
  (select payload ->> 'due_when' from notifications where member_id = t134b_mem(:A5) and template_key = 'creator_post_reminder'
     and dedupe_key like '%:due'), 'today');
select sweep_creator_reminders(t134b_at('2026-03-10 10:30'));
select expect_num('4 none once it is overdue', t134b_rem('post'), 2);
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url, first_submitted_at)
values (:S, (select id from t134b_c), :A5, 'post', 'https://www.instagram.com/reel/F/', 'https://www.instagram.com/p/F/',
        t134b_at('2026-03-10 12:00'));
select sweep_creator_reminders(t134b_at('2026-03-15 10:05'));
select expect_num('4 insights two days before 17 Mar', t134b_rem('insights'), 1);
select expect_num('4 and never a post reminder after the post is in', t134b_rem('post'), 2);
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, first_submitted_at)
values (:S, (select id from t134b_c), :A5, 'insights', t134b_at('2026-03-16 12:00'));
select sweep_creator_reminders(t134b_at('2026-03-17 10:05'));
select expect_num('4 no insights reminder once they are in', t134b_rem('insights'), 1);
select expect_text('4 the sweep is a background job',
  t134b_as(:OWN, 'select to_jsonb(sweep_creator_reminders(now()))') ->> 'err', '42501');
select expect_true('4 it runs in the every-minute notifications group',
  (select command like '%''sweep_creator_reminders''%' from cron.job where jobname = 'studiior-notifications'));

-- =============================================================================
-- 5. Needs a fix
-- =============================================================================
select expect_text('5 a stranger cannot ask for a fix',
  t134b_as(:OUT, format('select creator_request_fix(%L, ''post'', ''Tag the studio'')', :A1)) ->> 'err', 'PT403');
select expect_text('5 nor can the creator',
  t134b_as(:U1, format('select creator_request_fix(%L, ''post'', ''Tag the studio'')', :A1)) ->> 'err', 'PT403');
select expect_text('5 nothing to fix before it is submitted',
  t134b_as(:DESK, format('select creator_request_fix(%L, ''insights'', ''Add reach'')', :A3)) ->> 'err', 'PT409');
select expect_text('5 the front desk asks; the status is unchanged',
  t134b_as(:DESK, format('select creator_request_fix(%L, ''post'', %L)', :A1, 'Please tag @studio in the caption & add <the> location.')) ->> 'status',
  'insights_in');
select expect_true('5 the note, the time and who asked are stored',
  (select fix_note = 'Please tag @studio in the caption & add <the> location.' and fix_requested_at is not null
          and fix_requested_by = :DESK
     from creator_deliverables where applicant_id = :A1 and kind = 'post'));
select expect_num('5 an audit row', (select count(*) from audit_logs where studio_id = :S and action = 'creator.fix_requested'), 1);
select expect_true('5 the email carries the note, escaped for HTML',
  (select payload ->> 'fix_note_text' = 'Please tag @studio in the caption & add <the> location.'
          and payload ->> 'fix_note_html' like '%&amp; add &lt;the&gt;%' and payload ->> 'step_name' = 'post'
     from notifications where member_id = t134b_mem(:A1) and template_key = 'creator_fix_requested'));
select expect_true('5 the email renders with the note and the sign-off',
  (select r.text_body like E'%Here is the note from the studio:\n\nPlease tag @studio%'
          and r.html_body like '%&amp; add &lt;the&gt;%' and r.text_body like '%See you soon!%'
     from notifications n join notification_templates t on t.key = n.template_key
     cross join lateral render_email(:S, 'creator_fix_requested', 'member', t.subject, t.text_body, t.html_body,
                                     n.payload, 'One', 'member') r
    where n.member_id = t134b_mem(:A1) and n.template_key = 'creator_fix_requested'));

-- =============================================================================
-- 6. RLS
-- =============================================================================
select expect_text('6 creator one reads her own two deliverables',
  t134b_as(:U1, format('select to_jsonb(count(*)) from creator_deliverables where applicant_id = %L', :A1))::text, '2');
select expect_text('6 and none of anyone else''s',
  t134b_as(:U1, 'select to_jsonb(count(*)) from creator_deliverables where applicant_id <> ''c134b000-0000-0000-0000-0000000f0001''')::text, '0');
select expect_text('6 her own uploads only',
  t134b_as(:U1, 'select to_jsonb(count(*)) from creator_uploads')::text, '4');
select expect_text('6 a stranger reads nothing',
  t134b_as(:OUT, 'select to_jsonb(count(*)) from creator_deliverables')::text, '0');
select expect_true('6 the desk reads every deliverable in the studio',
  (t134b_as(:DESK, 'select to_jsonb(count(*)) from creator_deliverables')::text)::int >= 6);
select expect_text('6 the creator reads her own files, not another''s',
  t134b_as(:U1, 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''creator-uploads''')::text, '6');
select expect_true('6 the desk reads every file in the studio',
  (t134b_as(:DESK, 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''creator-uploads''')::text)::int = 7);
select expect_text('6 nobody writes the table directly',
  t134b_as(:U1, format('update creator_deliverables set views = 1 where applicant_id = %L returning to_jsonb(1)', :A1)) ->> 'err', '42501');
select expect_text('6 nor inserts an upload row',
  t134b_as(:U1, format('insert into creator_uploads (studio_id, deliverable_id, kind, storage_path, bytes) values (%L, (select id from creator_deliverables where applicant_id = %L and kind = ''post''), ''story'', ''x'', 1) returning to_jsonb(1)', :S, :A1)) ->> 'err', '42501');
select expect_true('6 the bucket is private, 1 MB, images only',
  (select not public and file_size_limit = 1048576 and allowed_mime_types = array['image/jpeg','image/png','image/webp']
     from storage.buckets where id = 'creator-uploads'));

-- =============================================================================
-- 7. Creator-only: left out of every reader, back in after a real plan
-- =============================================================================
-- CX is creator six: invited, never logged in, on the tryout only. Shape her
-- like R for each reader: an old join date (the trigger moves it later), a
-- tryout ending in 3 days, marketing consent, a payment, attended visits long
-- ago, a free first class, a contact this month.
\set CX '''c134b000-0000-0000-0000-0000000f0006'''
create temp table t134b_x as select t134b_mem(:A6) as cx;
grant select on t134b_x to authenticated;
update members set marketing_opt_in = true, joined_on = (now() at time zone 'Asia/Manila')::date - 40
 where id = (select cx from t134b_x);
update members set joined_on = (now() at time zone 'Asia/Manila')::date - 40 where id = :R;
update memberships set expires_on = (now() at time zone 'Asia/Manila')::date + 3
 where member_id = (select cx from t134b_x);
insert into payments (studio_id, member_id, amount_cents, currency, status, paid_at) values
  (:S, (select cx from t134b_x), 900000, 'PHP', 'succeeded', now() - interval '10 days'),
  (:S, :R, 50000, 'PHP', 'succeeded', now() - interval '10 days');
select t134b_session('c134b000-0000-0000-0000-0000000c002' || g, now() - interval '60 days' - g * interval '1 day')
  from generate_series(0, 3) g;
update class_occurrences set creator_campaign_id = null, hidden_from_members = false
 where id::text like 'c134b000-0000-0000-0000-0000000c002_';
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
select :S, ('c134b000-0000-0000-0000-0000000c002' || g)::uuid, m, 'attended', 'comp', now() - interval '65 days'
  from (values ((select cx from t134b_x)), (:R::uuid)) v(m), generate_series(0, 3) g;
insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, status)
select :S, null, m, e, 'c134b000-0000-0000-0000-0000000c0020', 'attended'
  from (values ((select cx from t134b_x), 'c134b-six@creator.example'), (:R::uuid, 'c134b-rae@example.com')) v(m, e);
insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, status)
values (:S, :R, (select cx from t134b_x), 'c134b-cx-guest@example.org', 'c134b000-0000-0000-0000-0000000c0021', 'attended');
insert into member_contacts (studio_id, member_id, situation, method, contacted_at)
values (:S, (select cx from t134b_x), 'drifting', 'viber', now()), (:S, :R, 'drifting', 'viber', now());
insert into campaign_audiences (studio_id, name, conditions, template_keys, send_dow, status)
values (:S, 'Everyone', '{}'::jsonb, array['campaign_try_format'], 1, 'active');
update members set health_band = 'at_risk', health_reason = 'stale' where id in ((select cx from t134b_x), :R);

-- One reading per reader, before and after.
create or replace function t134b_read() returns jsonb language plpgsql as $$
declare s uuid := 'c134b000-0000-0000-0000-000000000001'; cx uuid := (select cx from t134b_x);
        r uuid := 'c134b000-0000-0000-0000-00000000ae01'; o jsonb := '{}'::jsonb;
begin
  o := o || jsonb_build_object(
    'overview', (select creator_only from member_plan_overview(s) where id = cx),
    'is_creator_only', member_is_creator_only(cx),
    'kpis_active', (select (c ->> 'value')::int from jsonb_array_elements(dashboard_kpis(s) -> 'cards') c where c ->> 'key' = 'active_members'),
    'health_total', (dashboard_health(s) ->> 'total')::int,
    'never_invited', coalesce((select (t ->> 'count')::int from jsonb_array_elements(dashboard_tasks(s) -> 'tasks') t where t ->> 'key' = 'never_invited'), 0),
    'spend_rank_r', (dashboard_facts(s, 'draft', null, r) -> 'figures' -> 'spend_rank' ->> 'n')::int,
    'band', member_health(cx) ->> 'band',
    'refresh', refresh_studio_health(s),
    'retention_board', exists (select 1 from retention_board(s) b where b.member_id = cx),
    'retention_contacted', (retention_outcomes(s) ->> 'contacted')::int,
    'campaign_audience_for', campaign_audience_for(s, cx, now()) is not null,
    'growth_nudge', exists (select 1 from jsonb_array_elements(growth_insights(s, null) -> 'nudge') n where (n ->> 'member_id')::uuid = cx),
    'members_list_all', exists (select 1 from jsonb_array_elements(members_list(s, '', 'all', 'name', 1) -> 'rows') x where (x ->> 'id')::uuid = cx),
    'members_list_creators', (members_list(s, '', 'creators', 'name', 1) -> 'counts' ->> 'creators')::int,
    'ff_kpi', (dashboard_free_first_kpi(s) ->> 'value')::int,
    'ff_members', (select (x ->> 'converted')::boolean from jsonb_array_elements(dashboard_free_first_members(s) -> 'members') x where (x ->> 'member_id')::uuid = cx),
    'guest_kpi', (dashboard_guest_kpi(s) ->> 'value')::int,
    'guest_report', (guest_pass_report(s) ->> 'converted')::int,
    'ff_report', (free_first_report(s) ->> 'converted')::int,
    'r_board', exists (select 1 from retention_board(s) b where b.member_id = r),
    'r_nudge', exists (select 1 from jsonb_array_elements(growth_insights(s, null) -> 'nudge') n where (n ->> 'member_id')::uuid = r),
    'r_audience_for', campaign_audience_for(s, r, now()) is not null,
    'wanted_keep', notification_wanted(cx, 'keep_drifting'),
    'wanted_convert', notification_wanted(cx, 'convert_book_first'),
    'wanted_challenge', notification_wanted(cx, 'challenge_opening'),
    'wanted_announce', notification_wanted(cx, 'announcement_posted'),
    'wanted_creator', notification_wanted(cx, 'creator_post_reminder'),
    'wanted_booking', notification_wanted(cx, 'booking_confirmed'));
  return o;
end $$;
-- campaign_audience is manager-only; read it as the owner.
create or replace function t134b_aud() returns boolean language sql as $$
  select (t134b_as('c134b000-0000-0000-0000-0000000000a1',
    format('select to_jsonb(exists (select 1 from campaign_audience(%L, ''{}''::jsonb) a where a.member_id = %L))',
           'c134b000-0000-0000-0000-000000000001', (select cx from t134b_x))))::text::boolean $$;
create temp table t134b_before as select t134b_read() as r, t134b_aud() as aud;

select expect_true('7 member_plan_overview marks her creator_only', (select (r ->> 'overview')::boolean from t134b_before));
select expect_true('7 member_is_creator_only is true for her and false for R',
  (select (r ->> 'is_creator_only')::boolean from t134b_before) and not member_is_creator_only(:R));
select expect_true('7 a member with no memberships is not creator-only',
  not member_is_creator_only((select id from members where studio_id = :S and email = 'c134b-seven@creator.example'))
  or not exists (select 1 from members where studio_id = :S and email = 'c134b-seven@creator.example'));
select expect_true('7 member_health gives her no band', (select r -> 'band' = 'null'::jsonb from t134b_before));
select expect_true('7 retention_board leaves her out (R, expiring the same way, is on it)',
  (select not (r ->> 'retention_board')::boolean and (r ->> 'r_board')::boolean from t134b_before));
select expect_true('7 growth_insights does not nudge her (R is nudged)',
  (select not (r ->> 'growth_nudge')::boolean and (r ->> 'r_nudge')::boolean from t134b_before));
select expect_true('7 campaign_audience_for skips her (R matches)',
  (select not (r ->> 'campaign_audience_for')::boolean and (r ->> 'r_audience_for')::boolean from t134b_before));
select expect_true('7 campaign_audience leaves her out', (select not aud from t134b_before));
select expect_true('7 members_list: not in the default list; the Creators chip counts the six',
  (select not (r ->> 'members_list_all')::boolean and (r ->> 'members_list_creators')::int = 6 from t134b_before));
select expect_true('7 dashboard_free_first_members: her tryout is not a conversion',
  (select not (r ->> 'ff_members')::boolean from t134b_before));
select expect_true('7 notification_wanted refuses keep, convert, challenge opening and announcements',
  (select not (r ->> 'wanted_keep')::boolean and not (r ->> 'wanted_convert')::boolean
          and not (r ->> 'wanted_challenge')::boolean and not (r ->> 'wanted_announce')::boolean from t134b_before));
select expect_true('7 and still sends her creator and booking emails',
  (select (r ->> 'wanted_creator')::boolean and (r ->> 'wanted_booking')::boolean from t134b_before));

-- Readers with side effects: the keep sweep's at-risk tasks, the brief's
-- stalled new member, the challenge opening email.
update members set joined_on = (now() at time zone 'Asia/Manila')::date - 3, lifetime_visits = 0
 where id in ((select cx from t134b_x), :R);
update studio_settings set keep_sequence_enabled = true where studio_id = :S;
update memberships set expires_on = (now() at time zone 'Asia/Manila')::date + 2
 where member_id in ((select cx from t134b_x), :R);
select convert_keep_sweep(:S, now());
select expect_true('7 convert_keep_sweep sends R the pack-ending email, not her',
  exists (select 1 from notifications where member_id = :R and template_key = 'keep_credits_2')
  and not exists (select 1 from notifications where member_id = (select cx from t134b_x) and template_key like 'keep\_%'));
update memberships set expires_on = (now() at time zone 'Asia/Manila')::date + 3
 where member_id in ((select cx from t134b_x), :R);
select generate_morning_brief(:S, (now() at time zone 'Asia/Manila')::date);
select expect_true('7 the Morning Brief calls R a stalled new member, not her',
  exists (select 1 from ai_insights where studio_id = :S and type = 'new_member_stalled' and subject_id = :R)
  and not exists (select 1 from ai_insights where studio_id = :S and subject_id = (select cx from t134b_x)));
insert into challenges (id, studio_id, title, audience, type, goal_value, starts_on, ends_on, join_deadline, status)
values ('c134b000-0000-0000-0000-0000000d0001', :S, 'Ten in December', 'member', 'class_count', 10,
        current_date, current_date + 30, current_date + 7, 'active');
select queue_challenge_opening('c134b000-0000-0000-0000-0000000d0001');
select expect_true('7 queue_challenge_opening emails R, not her',
  exists (select 1 from notifications where member_id = :R and template_key = 'challenge_opening')
  and not exists (select 1 from notifications where member_id = (select cx from t134b_x) and template_key = 'challenge_opening'));
update members set joined_on = (now() at time zone 'Asia/Manila')::date - 40 where id in ((select cx from t134b_x), :R);

-- She buys a real plan: back in everywhere, new from today.
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on)
values (:S, (select cx from t134b_x), :PLAN, 'active', 500000, 'PHP', current_date, 10,
        (now() at time zone 'Asia/Manila')::date + 5);
select expect_true('7 she is no longer creator-only', not member_is_creator_only((select cx from t134b_x)));
select expect_text('7 she counts as new from today (joined_on moves)',
  (select joined_on::text from members where id = (select cx from t134b_x)), (now() at time zone 'Asia/Manila')::date::text);
select expect_num('7 with an audit row', (select count(*) from audit_logs where action = 'member.creator_joined' and entity_id = (select cx from t134b_x)), 1);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on)
values (:S, :R, :PLAN, 'cancelled', 500000, 'PHP', current_date, 0, current_date);
select expect_true('7 a member''s second real plan does not move their join date',
  (select joined_on = (now() at time zone 'Asia/Manila')::date - 40 from members where id = :R)
  and not exists (select 1 from audit_logs where action = 'member.creator_joined' and entity_id = :R));
create temp table t134b_after as select t134b_read() as r, t134b_aud() as aud;
create or replace function t134b_delta(k text) returns int language sql as $$
  select (a.r ->> k)::int - (b.r ->> k)::int from t134b_after a, t134b_before b $$;
select expect_true('7 member_plan_overview: creator_only is false now', (select not (r ->> 'overview')::boolean from t134b_after));
select expect_num('7 dashboard_kpis active members: she is counted', t134b_delta('kpis_active'), 1);
select expect_num('7 dashboard_health: she is counted', t134b_delta('health_total'), 1);
select expect_num('7 dashboard_tasks never invited: she is counted', t134b_delta('never_invited'), 1);
select expect_num('7 dashboard_facts: she outspends R, so R ranks second', (select (r ->> 'spend_rank_r')::int from t134b_after), 2);
select expect_true('7 member_health gives her a band', (select r -> 'band' <> 'null'::jsonb from t134b_after));
select expect_num('7 refresh_studio_health: she is refreshed', t134b_delta('refresh'), 1);
select expect_true('7 retention_board: she is on it', (select (r ->> 'retention_board')::boolean from t134b_after));
select expect_num('7 retention_outcomes: her contact counts', t134b_delta('retention_contacted'), 1);
select expect_true('7 campaign_audience_for: she matches', (select (r ->> 'campaign_audience_for')::boolean from t134b_after));
select expect_true('7 campaign_audience: she is in it', (select aud from t134b_after));
select expect_true('7 growth_insights: she is nudged', (select (r ->> 'growth_nudge')::boolean from t134b_after));
select expect_true('7 members_list: in the default list, and the Creators chip drops to five',
  (select (r ->> 'members_list_all')::boolean and (r ->> 'members_list_creators')::int = 5 from t134b_after));
select expect_num('7 dashboard_free_first_kpi: now converted', t134b_delta('ff_kpi'), 1);
select expect_true('7 dashboard_free_first_members: now converted', (select (r ->> 'ff_members')::boolean from t134b_after));
select expect_num('7 dashboard_guest_kpi: now converted', t134b_delta('guest_kpi'), 1);
select expect_num('7 guest_pass_report: now converted', t134b_delta('guest_report'), 1);
select expect_num('7 free_first_report: now converted', t134b_delta('ff_report'), 1);
select expect_true('7 notification_wanted: keep and challenge emails go to her now',
  (select (r ->> 'wanted_keep')::boolean and (r ->> 'wanted_challenge')::boolean from t134b_after));
update memberships set expires_on = (now() at time zone 'Asia/Manila')::date + 2
 where member_id = (select cx from t134b_x) and plan_id = :PLAN;
update memberships set status = 'expired', expires_on = current_date - 1   -- the tryout is used up
 where member_id = (select cx from t134b_x) and plan_id <> :PLAN;
select convert_keep_sweep(:S, now());
select expect_true('7 convert_keep_sweep: her pack-ending email now',
  exists (select 1 from notifications where member_id = (select cx from t134b_x) and template_key = 'keep_credits_2'));
update members set joined_on = (now() at time zone 'Asia/Manila')::date - 3 where id = (select cx from t134b_x);
delete from ai_insights where studio_id = :S;
select generate_morning_brief(:S, (now() at time zone 'Asia/Manila')::date);
select expect_true('7 the Morning Brief: she is a stalled new member now',
  exists (select 1 from ai_insights where studio_id = :S and type = 'new_member_stalled' and subject_id = (select cx from t134b_x)));
insert into challenges (id, studio_id, title, audience, type, goal_value, starts_on, ends_on, join_deadline, status)
values ('c134b000-0000-0000-0000-0000000d0002', :S, 'Five more', 'member', 'class_count', 5,
        current_date, current_date + 30, current_date + 7, 'active');
select queue_challenge_opening('c134b000-0000-0000-0000-0000000d0002');
select expect_true('7 queue_challenge_opening: she is emailed now',
  exists (select 1 from notifications where member_id = (select cx from t134b_x) and template_key = 'challenge_opening'));

-- =============================================================================
-- 8. The staff rows, funnel, creator page and grants
-- =============================================================================
select expect_text('8 the staff rows carry the derived status',
  (select string_agg((x ->> 'name') || '=' || (x ->> 'status'), ', ' order by x ->> 'name')
     from jsonb_array_elements(t134b_as(:OWN, format('select creator_applicant_rows(%L)', (select id from t134b_c)))) x),
  (select string_agg(a.name || '=' || creator_status_run(a.id), ', ' order by a.name)
     from creator_applicants a where a.campaign_id = (select id from t134b_c)));
select expect_true('8 a row carries the post links, the uploads and the due days',
  (select x -> 'deliverables' -> 'post' ->> 'reel_url' = 'https://www.instagram.com/reels/NEW/'
          and jsonb_array_length(x -> 'deliverables' -> 'insights' -> 'uploads') = 3
          and x ->> 'posting_due' is not null and x ->> 'selection_date' is not null
     from jsonb_array_elements(t134b_as(:OWN, format('select creator_applicant_rows(%L)', (select id from t134b_c)))) x
    where x ->> 'id' = :A1));
select expect_true('8 the funnel counts every status and the submissions',
  (select (f -> 'by_status' ->> 'insights_in')::int >= 2 and (f -> 'by_status' ->> 'imported')::int = 1
          and (f ->> 'submitted')::int >= 4 and (f ->> 'insights_in')::int >= 3
     from (select t134b_as(:OWN, format('select creator_campaign_overview(%L)', (select id from t134b_c))) -> 'funnel' as f) y));
select expect_text('8 the creator page carries her progress',
  (select c -> 'progress' ->> 'status'
     from jsonb_array_elements(t134b_as(:U1, format('select creator_home(%L)', :S)) -> 'campaigns') c), 'insights_in');
select expect_text('8 the desk cannot read the staff rows (the screens stay manager-up)',
  t134b_as(:DESK, format('select creator_applicant_rows(%L)', (select id from t134b_c))) ->> 'err', 'PT403');
select expect_true('8 the internal functions are closed to clients',
  not has_function_privilege('authenticated', 'creator_progress_run(uuid, timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'member_is_creator_only(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'sweep_creator_reminders(timestamptz)', 'execute')
  and has_function_privilege('authenticated', 'creator_submit_post(uuid, text, text, text)', 'execute')
  and not has_function_privilege('anon', 'creator_submit_post(uuid, text, text, text)', 'execute'));
select expect_true('8 the five templates exist with Reform-style overrides available',
  (select count(*) = 5 from notification_templates where key in ('creator_post_reminder', 'creator_insights_reminder',
     'creator_post_received', 'creator_insights_received', 'creator_fix_requested')));
select expect_true('8 each has a push twin',
  push_templates() @> array['creator_post_reminder', 'creator_insights_reminder', 'creator_post_received',
                            'creator_insights_received', 'creator_fix_requested']);
select expect_num('8 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134b\_%' and p.proname <> 'call_jsonb'), 16);

