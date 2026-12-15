-- =============================================================================
-- creator_no_insights_test.sql — Decision 134 (p) amended, migration 432
-- =============================================================================
-- No insights in any round, December 2026 included. UUID space c1346000.
--   1. December and January rounds: done once the post is in, and nothing due.
--   2. The creator: links are enough, the story is optional, insights refused.
--   3. Staff: the counts, the board, the audiences, Add for them, Needs a fix.
--   4. Reminders: a waiting insights one is cancelled with its audit row, the
--      sweep creates none, a post reminder still goes.
--   5. Insights sent before stay on record, and the rank does not move.
--   6. Who may do what, and the grants.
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
create or replace function t134n_as(uid text, sql text) returns jsonb language plpgsql as $$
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
create or replace function t134n_at(p text) returns timestamptz language sql as $$
  select p::timestamp at time zone 'Asia/Manila' $$;

\set S '''c1346000-0000-0000-0000-000000000001'''
\set OWN '''c1346000-0000-0000-0000-0000000000a1'''
\set DESK '''c1346000-0000-0000-0000-0000000000a2'''
\set OUT '''c1346000-0000-0000-0000-0000000000a3'''
\set U1 '''c1346000-0000-0000-0000-0000000000e1'''
\set U2 '''c1346000-0000-0000-0000-0000000000e2'''

insert into auth.users (id, email, email_confirmed_at) values
  (:OWN, 'c134n-own@example.com', now()), (:DESK, 'c134n-desk@example.com', now()), (:OUT, 'c134n-out@example.com', now()),
  (:U1, 'c134n-ivy@creator.example', now()), (:U2, 'c134n-jan@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c1346000%';
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'No Insights Studio', 'c134n-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes) values
  (:S, false, '12h', 30, 0);
insert into locations (id, studio_id, name, is_primary) values ('c1346000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c1346000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134n-own@example.com', 'owner', 'active'),
  ('c1346000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134n-desk@example.com', 'front_desk', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c1346000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);

create temp table t134n_c as
select n, (t134n_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
   json_build_object('name', n, 'deliverables', array['reel','feed_post','story'], 'posting_days', 7, 'insights_days', 7,
                     'selection_day', case n when 'Past' then 1 else 5 end, 'winners_per_round', 1, 'prize_classes', 3, 'prize_validity_days', 30))) ->> 'id')::uuid as id
  from (values ('Main'), ('Now'), ('Copy')) v(n);
grant select on t134n_c to authenticated;
create or replace function t134n_c(p text) returns uuid language sql as $$ select id from t134n_c where n = p $$;
-- One creator: a member, an attended creator session at p_at, and their post.
create or replace function t134n_creator(p_no int, p_campaign text, p_name text, p_at timestamptz, p_sent timestamptz,
                                         p_reel text, p_feed text default null, p_user uuid default null, p_status text default 'attended')
returns uuid language plpgsql as $$
declare v_app uuid := ('c1346000-0000-0000-0000-0000000f' || lpad(p_no::text, 4, '0'))::uuid;
        v_mem uuid := ('c1346000-0000-0000-0000-0000000d' || lpad(p_no::text, 4, '0'))::uuid;
        v_occ uuid := ('c1346000-0000-0000-0000-0000000c' || lpad(p_no::text, 4, '0'))::uuid;
begin
  insert into members (id, studio_id, first_name, last_name, email, user_id, status)
  values (v_mem, 'c1346000-0000-0000-0000-000000000001', p_name, 'Test', 'c134n-' || lower(p_name) || '@creator.example', p_user, 'active');
  insert into creator_applicants (id, studio_id, campaign_id, name, email, instagram_handle, member_id, invited_at)
  values (v_app, 'c1346000-0000-0000-0000-000000000001', t134n_c(p_campaign), p_name, 'c134n-' || lower(p_name) || '@creator.example',
          '@' || lower(p_name), v_mem, p_at - interval '10 days');
  insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at, capacity, status, staffing, name, creator_campaign_id, hidden_from_members)
  values (v_occ, 'c1346000-0000-0000-0000-000000000001', 'c1346000-0000-0000-0000-00000000000a', 'c1346000-0000-0000-0000-00000000cc01',
          p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned', 'Creator session', t134n_c(p_campaign), true);
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values ('c1346000-0000-0000-0000-000000000001', v_occ, v_mem, p_status::booking_status, 'comp', p_at - interval '1 day');
  if p_sent is not null then
    insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url, first_submitted_at)
    values ('c1346000-0000-0000-0000-000000000001', t134n_c(p_campaign), v_app, 'post', p_reel, p_feed, p_sent);
  end if;
  return v_app;
end $$;
-- One reading put straight in, for the scoring rules.
create or replace function t134n_read(p_app uuid, p_at timestamptz, p_views bigint, p_likes bigint, p_comments bigint, p_shares bigint,
                                      p_reposts bigint, p_posted timestamptz default null, p_status text default 'ok')
returns void language sql as $$
  insert into creator_post_readings (studio_id, campaign_id, applicant_id, post_key, url, status, source, views, likes, comments, shares, reposts, posted_at, read_at)
  select d.studio_id, d.campaign_id, d.applicant_id, creator_post_key(d.reel_url), d.reel_url, p_status, 'reader',
         p_views, p_likes, p_comments, p_shares, p_reposts, p_posted, p_at
    from creator_deliverables d where d.applicant_id = p_app and d.kind = 'post';
$$;


-- =============================================================================
-- 1. December 2026 and January 2027
-- =============================================================================
select expect_text('1 a new campaign is links only in every round',
  (select string_agg(distinct links_only_from::text, ',') from creator_campaigns where studio_id = :S), '2020-01-01');
select t134n_creator(1, 'Main', 'Dee', t134n_at('2026-12-12 10:00'), t134n_at('2026-12-15 17:00'), 'https://www.instagram.com/reel/DEE111/', 'https://www.instagram.com/p/DEE112/');
select t134n_creator(2, 'Main', 'Eli', t134n_at('2026-12-12 10:00'), t134n_at('2026-12-16 17:00'), 'https://www.instagram.com/reel/ELI111/', 'https://www.instagram.com/p/ELI112/');
select t134n_creator(3, 'Main', 'Fay', t134n_at('2027-01-09 10:00'), t134n_at('2027-01-12 17:00'), 'https://www.instagram.com/reel/FAY111/', 'https://www.instagram.com/p/FAY112/');
\set DEE '''c1346000-0000-0000-0000-0000000f0001'''
\set ELI '''c1346000-0000-0000-0000-0000000f0002'''
\set FAY '''c1346000-0000-0000-0000-0000000f0003'''
select expect_text('1 ' || v.l, (select concat_ws('/', p ->> 'status', p ->> 'insights_step', coalesce(p ->> 'insights_due', 'none'), coalesce(creator_owes_run(v.a::uuid, t134n_at(v.t)), 'nothing'))
    from creator_progress_run(v.a::uuid, t134n_at(v.t)) p), v.w)
  from (values
    ('December, before the post: post overdue and owed', :DEE, '2026-12-14 09:00', null),
    ('December, the day it is sent', :DEE, '2026-12-15 18:00', 'posted/false/none/nothing'),
    ('December, the next day', :DEE, '2026-12-16 09:00', 'posted/false/none/nothing'),
    ('December, past where the insights were due', :DEE, '2026-12-29 09:00', 'posted/false/none/nothing'),
    ('January, the next day', :FAY, '2027-01-13 09:00', 'posted/false/none/nothing'),
    ('January, two weeks on', :FAY, '2027-01-27 09:00', 'posted/false/none/nothing')) v(l, a, t, w)
 where v.w is not null;

-- =============================================================================
-- 2. The creator, in a round that is open today
-- =============================================================================
select t134n_creator(5, 'Now', 'Ivy', greatest(date_trunc('month', now() at time zone 'Asia/Manila') at time zone 'Asia/Manila' + interval '1 minute', now() - interval '1 hour'),
                     null, null, null, :U1);
select t134n_creator(6, 'Now', 'Jan', greatest(date_trunc('month', now() at time zone 'Asia/Manila') at time zone 'Asia/Manila' + interval '1 minute', now() - interval '1 hour'),
                     null, null, null, :U2);
\set IVY '''c1346000-0000-0000-0000-0000000f0005'''
\set JAN '''c1346000-0000-0000-0000-0000000f0006'''
delete from notifications where studio_id = :S;
select expect_text('2 before the post they owe the post', creator_owes_run(:IVY), 'post');
select expect_text('2 and the reminder asks for the links, not the story',
  creator_remind_payload_run(:IVY, now()) -> 'payload' ->> 'deliverables_line', 'your Reel link and your feed post link');
select expect_text('2 both links are needed',
  t134n_as(:U1, format('select creator_submit_post(%L, ''instagram.com/reel/IVY1'')', :IVY)) ->> 'reason', 'creator_incomplete');
select expect_text('2 the links are enough, no story',
  t134n_as(:U1, format('select creator_submit_post(%L, ''instagram.com/reel/IVY1'', ''instagram.com/p/IVY2'')', :IVY)) ->> 'status', 'posted');
select expect_text('2 one thank you, with no insights in it',
  (select string_agg(template_key || ':' || (payload::text ilike '%insight%'), ',') from notifications where studio_id = :S), 'creator_post_in:false');
select expect_text('2 nothing more is owed', creator_owes_run(:IVY), null);
select expect_true('2 and the creator side has nothing open',
  not coalesce(member_creator_open_run((select member_id from creator_applicants where id = :IVY)), false));
select expect_text('2 insights are refused, in words',
  t134n_as(:U1, format('select creator_submit_insights(%L, array[''x''], 1, 1, 1, 1, 1)', :IVY)) ->> 'reason', 'creator_no_insights');
select expect_num('2 and nothing is stored', (select count(*) from creator_deliverables where applicant_id = :IVY and kind = 'insights'), 0);

-- =============================================================================
-- 3. Staff
-- =============================================================================
create temp table t134n_o as select t134n_as(:OWN, format('select creator_campaign_overview(%L)', t134n_c('Now'))) as o;
select expect_text('3 the counts: one done, one with the post owed, no insights status',
  (select string_agg(r ->> 'name' || ':' || (r ->> 'status' ~ 'insights'), ',' order by r ->> 'name') from t134n_o, jsonb_array_elements(o -> 'applicants') r), 'Ivy:false,Jan:false');
select expect_text('3 the owing audience holds only who owes the post',
  (select string_agg(x ->> 'id', ',') from jsonb_array_elements(t134n_as(:OWN, format('select creator_reminder_state(%L)', t134n_c('Now'))) -> 'rows') x where x ->> 'owes' is not null), :JAN);
select expect_text('3 a done creator is not on the Add for them board',
  (select string_agg(r ->> 'name', ',') from jsonb_array_elements(t134n_as(:DESK, format('select creator_staff_add_board(%L)', :S)) -> 'rows') r where r ->> 'campaign_name' = 'Now'), 'Jan');
select expect_text('3 the desk adds a post with links and a day, no story',
  t134n_as(:DESK, format('select creator_staff_submit(%L, %L)', :JAN, jsonb_build_object('post', jsonb_build_object('reel_url', 'instagram.com/reel/JAN1',
    'post_url', 'instagram.com/p/JAN2', 'posted_on', studio_today(:S))))) ->> 'status', 'posted');
select expect_text('3 that email asks for nothing more',
  (select (payload ->> 'insights_text') || '|' || (payload ->> 'push_body') from notifications where studio_id = :S and template_key = 'creator_deliverable_added'),
  '|We''ve added your post for you. Thank you!');
select expect_text('3 staff cannot add insights',
  t134n_as(:DESK, format('select creator_staff_submit(%L, ''{"insights":{"paths":["x"],"views":5}}'')', :JAN)) ->> 'reason', 'creator_no_insights');
select expect_text('3 nor ask for a fix of them',
  t134n_as(:OWN, format('select creator_request_fix(%L, ''insights'', ''x'')', :IVY)) ->> 'msg', 'This round has no insights step.');
select expect_text('3 the Templates page preview of that email has none either',
  (select (j ->> 'insights_text') || (j ->> 'insights_html') from (select to_jsonb(template_sample_context(:S, 'creator_deliverable_added', null)) j) x), '');

-- =============================================================================
-- 4. Reminders
-- =============================================================================
delete from notifications where studio_id = :S;
insert into notifications (studio_id, recipient_type, member_id, template_key, channel, payload, dedupe_key, scheduled_for, status)
select :S, 'member', a.member_id, v.k, 'email', '{}', 't134n:' || v.k || v.st, now() + interval '2 days', v.st::notif_status
  from creator_applicants a, (values ('creator_insights_reminder', 'scheduled'), ('creator_insights_reminder', 'sent'), ('creator_post_reminder', 'scheduled')) v(k, st)
 where a.id = :DEE;
-- The migration's own statement, word for word (test/creator-staff-add.test.mjs compares them).
-- cancel:start
with gone as (
  update notifications set status = 'cancelled'
   where template_key = 'creator_insights_reminder' and status = 'scheduled'
  returning id, studio_id, member_id, scheduled_for)
insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
select g.studio_id, null, 'creator.insights_reminder_cancelled', 'notifications', g.id,
       jsonb_build_object('status', 'scheduled', 'scheduled_for', g.scheduled_for),
       jsonb_build_object('status', 'cancelled', 'member_id', g.member_id, 'reason', 'Decision 134 (p) amended: no insights in any round')
  from gone g;
-- cancel:end
select expect_text('4 the waiting insights reminder is cancelled, nothing else is touched',
  (select string_agg(template_key || ':' || status, ',' order by template_key, status::text) from notifications where studio_id = :S),
  'creator_insights_reminder:cancelled,creator_insights_reminder:sent,creator_post_reminder:scheduled');
select expect_num('4 with one audit row', (select count(*) from audit_logs where studio_id = :S and action = 'creator.insights_reminder_cancelled'
   and after ->> 'member_id' = (select member_id::text from creator_applicants where id = :DEE)), 1);
delete from notifications where studio_id = :S;
select t134n_creator(7, 'Main', 'Gus', t134n_at('2026-12-12 10:00'), null, null);
select sweep_creator_reminders(t134n_at('2026-12-10 10:30') + make_interval(days => d)) is not null as swept from generate_series(1, 60) d;
select expect_num('4 sixty mornings create no insights reminder, for either round',
  (select count(*) from notifications where studio_id = :S and template_key = 'creator_insights_reminder'), 0);
select expect_text('4 the post reminders still go, to who owes a post',
  (select string_agg(distinct m.first_name, ',') from notifications n join members m on m.id = n.member_id where n.studio_id = :S and n.template_key = 'creator_post_reminder'), 'Gus');
select expect_true('4 and they ask for the links only',
  (select bool_and(payload ->> 'deliverables_line' = 'your Reel link and your feed post link' and payload ->> 'push_body' not ilike '%insight%') from notifications where studio_id = :S and template_key = 'creator_post_reminder'));

-- =============================================================================
-- 5. On record, and the rank
-- =============================================================================
select t134n_read(:DEE, t134n_at('2026-12-24 05:01'), 1000, 50, 5, 1, 1, t134n_at('2026-12-15 16:00'));
select t134n_read(:ELI, t134n_at('2026-12-24 05:01'), 2000, 90, 5, 1, 1, t134n_at('2026-12-16 16:00'));
create temp table t134n_before as select string_agg(applicant_id || ':' || place || ':' || points, ',' order by place) r from creator_round_ranking_run(t134n_c('Main'), '2026-12-01', t134n_at('2026-12-25 10:00'));
select expect_true('5 the December round ranks on the public numbers', (select r like '%f0002:1:%' and r like '%f0001:2:%' from t134n_before));
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, views, reach, likes, first_submitted_at, updated_at)
values (:S, t134n_c('Main'), :DEE, 'insights', 999999, 999999, 999999, t134n_at('2026-12-20 10:00'), t134n_at('2026-12-20 10:00'));
select expect_text('5 insights on record change no status', creator_progress_run(:DEE, t134n_at('2026-12-21 10:00')) ->> 'status', 'posted');
select expect_true('5 nor the rank', (select r = (select string_agg(applicant_id || ':' || place || ':' || points, ',' order by place)
    from creator_round_ranking_run(t134n_c('Main'), '2026-12-01', t134n_at('2026-12-25 10:00'))) from t134n_before));
select expect_text('5 they are kept, and staff can still see them',
  (select r -> 'deliverables' -> 'insights' ->> 'views' from jsonb_array_elements(t134n_as(:OWN, format('select creator_campaign_overview(%L)', t134n_c('Main'))) -> 'applicants') r
    where r ->> 'id' = :DEE), '999999');
select expect_text('5 the final read and the lock have not moved',
  (creator_round_lock_run(t134n_c('Main'), '2026-12-01') - 1)::text || '/' || creator_round_lock_run(t134n_c('Main'), '2026-12-01'), '2027-01-04/2027-01-05');

-- =============================================================================
-- 6. Who may do what
-- =============================================================================
select expect_text('6 somebody else cannot send for a creator',
  t134n_as(:U2, format('select creator_submit_post(%L, ''instagram.com/reel/X1'', ''instagram.com/p/X2'')', :IVY)) ->> 'err', 'PT403');
select expect_text('6 a stranger cannot add for them',
  t134n_as(:OUT, format('select creator_staff_submit(%L, ''{"post":{"reel_url":"instagram.com/reel/a","post_url":"instagram.com/p/b"}}'')', :JAN)) ->> 'err', 'PT403');
select expect_text('6 nor read the board', t134n_as(:OUT, format('select creator_staff_add_board(%L)', :S)) ->> 'err', 'PT403');
select expect_text('6 the preview sample stays backend only', t134n_as(:OWN, format('select to_jsonb(template_sample_context(%L, ''creator_post_in'', null))', :S)) ->> 'err', '42501');
select expect_num('6 anon is sixteen', (select count(*) from pg_proc q where q.pronamespace = 'public'::regnamespace and has_function_privilege('anon', q.oid, 'execute')
     and q.proname not like 'expect\_%' and q.proname not like 't134n\_%'), 16);
