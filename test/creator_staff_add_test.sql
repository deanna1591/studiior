-- =============================================================================
-- Step 76: Decision 134 (o), staff can add a creator's post or insights.
-- UUID space c1345000. Needs no seed. Run after `supabase db reset`.
-- =============================================================================
--   1. Who: owner, manager, front desk. A creator, an instructor, a stranger, a
--      signed-out caller and staff of another studio are refused. The board too.
--   2. The post: link rule, story optional, Posted on (not ahead, not before the
--      session), status, due days, the reminder stops, the audit, one email.
--   3. The insights: through the creator's own submission, at least one picture.
--   4. Edits: staff edit what staff added, never what the creator sent; the
--      creator replaces it until the round locks; Needs a fix works.
--   5. Switches, files, the board, and the surface.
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
create or replace function t134o_as(uid text, sql text) returns jsonb language plpgsql as $$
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
create or replace function t134o_at(p text) returns timestamptz language sql as $$
  select p::timestamp at time zone 'Asia/Manila' $$;

\set S '''c1345000-0000-0000-0000-000000000001'''
\set OWN '''c1345000-0000-0000-0000-0000000000a1'''
\set DESK '''c1345000-0000-0000-0000-0000000000a2'''
\set OUT '''c1345000-0000-0000-0000-0000000000a3'''
\set U1 '''c1345000-0000-0000-0000-0000000000e1'''
\set U2 '''c1345000-0000-0000-0000-0000000000e2'''
\set U3 '''c1345000-0000-0000-0000-0000000000e3'''
\set R '''c1345000-0000-0000-0000-00000000ae01'''
\set PLAN '''c1345000-0000-0000-0000-00000000b001'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c1345000-0000-0000-0000-0000000000a1', 'c134o-own@example.com', now()),
  ('c1345000-0000-0000-0000-0000000000a2', 'c134o-desk@example.com', now()),
  ('c1345000-0000-0000-0000-0000000000a3', 'c134o-out@example.com', now()),
  ('c1345000-0000-0000-0000-0000000000e1', 'c134o-one@creator.example', now()),
  ('c1345000-0000-0000-0000-0000000000e2', 'c134o-two@creator.example', now()),
  ('c1345000-0000-0000-0000-0000000000e3', 'c134o-three@creator.example', now()),
  ('c1345000-0000-0000-0000-0000000000e4', 'c134o-four@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c1345000%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Staff Add Studio', 'c134o-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             retention_tasks_enabled, free_first_class_enabled, guest_passes_enabled) values
  (:S, false, '12h', 30, 0, true, true, true);
insert into locations (id, studio_id, name, is_primary) values
  ('c1345000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c1345000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134o-own@example.com', 'owner', 'active'),
  ('c1345000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134o-desk@example.com', 'front_desk', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c1345000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
-- R: an ordinary member on a real plan, the control for every reader.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status) values
  (:PLAN, :S, '10 Class Pack', 'class_pack', 500000, 'PHP', 10, 'public', 'active');
insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in, joined_on) values
  (:R, :S, 'Rae', 'Regular', 'c134o-rae@example.com', 'active', true, (now() at time zone 'Asia/Manila')::date);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on)
values (:S, :R, :PLAN, 'active', 500000, 'PHP', current_date - 1, 5, (now() at time zone 'Asia/Manila')::date + 3);

-- The campaign: reel, feed post and story; 7 and 7 days; selection day 5.
-- A manager, an instructor and another studio's owner.
\set MGR '''c1345000-0000-0000-0000-0000000000a4'''
\set INS '''c1345000-0000-0000-0000-0000000000a5'''
\set OWN2 '''c1345000-0000-0000-0000-0000000000a6'''
\set S2 '''c1345000-0000-0000-0000-000000000002'''
insert into auth.users (id, email, email_confirmed_at) values
  (:MGR, 'c134o-mgr@example.com', now()), (:INS, 'c134o-ins@example.com', now()), (:OWN2, 'c134o-own2@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id in (:MGR, :INS, :OWN2);
insert into studios (id, name, slug, timezone, currency, status) values (:S2, 'Other Studio', 'c134o-s2', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id) values (:S2);
insert into studio_staff (studio_id, user_id, email, role, status) values
  (:S, :MGR, 'c134o-mgr@example.com', 'manager', 'active'), (:S, :INS, 'c134o-ins@example.com', 'instructor', 'active'),
  (:S2, :OWN2, 'c134o-own2@example.com', 'owner', 'active');

create temp table t134o_c as
select (t134o_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
          '{"name":"Collab","deliverables":["reel","feed_post","story"],"posting_days":7,"insights_days":7,"selection_day":28}')) ->> 'id')::uuid as id;
grant select on t134o_c to authenticated;
\set A1 '''c1345000-0000-0000-0000-0000000f0001'''
\set A2 '''c1345000-0000-0000-0000-0000000f0002'''
\set A3 '''c1345000-0000-0000-0000-0000000f0003'''
\set A4 '''c1345000-0000-0000-0000-0000000f0004'''
insert into creator_applicants (id, studio_id, campaign_id, name, email, instagram_handle)
select v.id::uuid, :S, (select id from t134o_c), v.n, v.e, v.h
  from (values (:A1, 'One Creator', 'c134o-one@creator.example', '@one'), (:A2, 'Two Creator', 'c134o-two@creator.example', '@two'),
               (:A3, 'Three Creator', 'c134o-three@creator.example', '@three'), (:A4, 'Four Creator', 'c134o-four@creator.example', '@four')) v(id, n, e, h);
select expect_text('0 fixture: four creators invited',
  (select x ->> 'sent' from (select t134o_as(:OWN, format('select creator_invite(%L::uuid[], false)', array[:A1, :A2, :A3, :A4]::uuid[])) x) y), '4');
update members set user_id = u.id from auth.users u
 where lower(members.email) = lower(u.email) and members.studio_id = :S and u.email like 'c134o-%@creator.example';

-- Every session was N studio days ago at 10:00; the round locks on the 28th of the
-- month after, so nothing here is locked unless a test makes it so.
create or replace function t134o_day(n int) returns date language sql as $$ select studio_today('c1345000-0000-0000-0000-000000000001') - n $$;
create or replace function t134o_attend(p_app uuid, n int) returns void language plpgsql as $$
declare o uuid;
begin
  insert into class_occurrences (studio_id, location_id, class_type_id, starts_at, ends_at, capacity, status, staffing, name, creator_campaign_id, hidden_from_members)
  values ('c1345000-0000-0000-0000-000000000001', 'c1345000-0000-0000-0000-00000000000a', 'c1345000-0000-0000-0000-00000000cc01',
          (t134o_day(n) + time '10:00') at time zone 'Asia/Manila', (t134o_day(n) + time '10:50') at time zone 'Asia/Manila',
          6, 'scheduled', 'assigned', 'Creator session', (select id from t134o_c), true) returning id into o;
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  select 'c1345000-0000-0000-0000-000000000001', o, member_id, 'attended', 'comp', now() from creator_applicants where id = p_app;
end $$;
select t134o_attend(:A1, 10); select t134o_attend(:A2, 10); select t134o_attend(:A3, 10);
delete from notifications where studio_id = :S;

create or replace function t134o_add(uid text, p_app text, p_fields text) returns jsonb language sql as $$
  select t134o_as(uid, format('select creator_staff_submit(%L, %L)', p_app, p_fields)) $$;
create or replace function t134o_post(p_on date, p_feed text default 'https://www.instagram.com/one?jplx=d2') returns text language sql as $$
  select jsonb_build_object('post', jsonb_build_object('reel_url', 'https://www.instagram.com/share/IlcrMTqia', 'post_url', p_feed, 'posted_on', p_on))::text $$;

-- =============================================================================
-- 1. Who may
-- =============================================================================
select expect_text('1 the creator is refused', t134o_add(:U1, :A1, t134o_post(t134o_day(3))) ->> 'err', 'PT403');
select expect_text('1 another creator is refused', t134o_add(:U2, :A1, t134o_post(t134o_day(3))) ->> 'err', 'PT403');
select expect_text('1 an instructor is refused', t134o_add(:INS, :A1, t134o_post(t134o_day(3))) ->> 'err', 'PT403');
select expect_text('1 a signed-in stranger is refused', t134o_add(:OUT, :A1, t134o_post(t134o_day(3))) ->> 'err', 'PT403');
select expect_text('1 another studio''s owner is refused', t134o_add(:OWN2, :A1, t134o_post(t134o_day(3))) ->> 'err', 'PT403');
select expect_text('1 the board refuses a creator', t134o_as(:U1, format('select creator_staff_add_board(%L)', :S)) ->> 'err', 'PT403');
select expect_text('1 the board refuses an instructor', t134o_as(:INS, format('select creator_staff_add_board(%L)', :S)) ->> 'err', 'PT403');
select expect_num('1 nothing was saved by any of them', (select count(*) from creator_deliverables where studio_id = :S), 0);
select expect_text('1 a creator who has not attended', t134o_add(:DESK, :A4, t134o_post(t134o_day(0))) ->> 'reason', 'creator_not_attended');

-- =============================================================================
-- 2. The post
-- =============================================================================
select expect_text('2 the post is overdue before', creator_status_run(:A1), 'overdue_post');
select expect_text('2 owed: a post reminder', creator_owes_run(:A1), 'post');
select expect_text('2 the board lists the three who attended, by session then id',
  (select string_agg(r ->> 'name', ',') from jsonb_array_elements(t134o_as(:DESK, format('select creator_staff_add_board(%L)', :S)) -> 'rows') r),
  'One Creator,Two Creator,Three Creator');
select expect_true('2 the board carries no email, score or note',
  not (t134o_as(:DESK, format('select creator_staff_add_board(%L)', :S)) -> 'rows' -> 0) ?| array['email', 'score', 'note', 'member_id']);
select expect_text('2 not in the future', t134o_add(:DESK, :A1, t134o_post(t134o_day(-1))) ->> 'msg', 'Posted on cannot be in the future.');
select expect_true('2 not before the session', t134o_add(:DESK, :A1, t134o_post(t134o_day(11))) ->> 'msg' like 'Posted on cannot be before their session on %');
select expect_text('2 not a date', t134o_add(:DESK, :A1, '{"post":{"posted_on":"yesterday"}}') ->> 'msg', 'Posted on is a date.');
select expect_text('2 the same link rule', t134o_add(:DESK, :A1, t134o_post(t134o_day(3), 'my page')) ->> 'msg',
  'Your feed post link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.');
select expect_text('2 every link is still needed', t134o_add(:DESK, :A1, t134o_post(t134o_day(3), '')) ->> 'reason', 'creator_incomplete');
select expect_text('2 nothing to add', t134o_add(:DESK, :A1, '{}') ->> 'err', 'PT400');
select expect_num('2 no refusal left anything behind', (select count(*) from creator_deliverables where studio_id = :S), 0);
select expect_num('2 nor an email', (select count(*) from notifications where studio_id = :S), 0);

select expect_text('2 front desk adds it, posted 3 days ago, no story: insights due',
  t134o_add(:DESK, :A1, t134o_post(t134o_day(3))) ->> 'status', 'insights_due');
select expect_text('2 the links are stored, a profile and a share link alike',
  (select reel_url || ' ' || post_url from creator_deliverables where applicant_id = :A1 and kind = 'post'),
  'https://www.instagram.com/share/IlcrMTqia https://www.instagram.com/one?jplx=d2');
select expect_text('2 Posted on is the post day and drives the insights day',
  (select concat_ws('/', p ->> 'post_day', p ->> 'insights_due') from (select creator_progress_run(:A1) p) x),
  t134o_day(3) || '/' || t134o_day(-4));
select expect_text('2 the page says who: added by the studio', creator_progress_run(:A1) -> 'post' ->> 'added_by_studio', 'true');
select expect_true('2 who and when are kept',
  (select added_by = :DESK::uuid and added_at is not null from creator_deliverables where applicant_id = :A1 and kind = 'post'));
select expect_text('2 the post is no longer owed', creator_owes_run(:A1), 'insights');
select expect_num('2 one audit row, by the desk',
  (select count(*) from audit_logs where studio_id = :S and action = 'creator.deliverable_recorded_by_staff' and actor_user_id = :DESK::uuid
     and after ->> 'kind' = 'post' and after ->> 'applicant_id' = :A1 and after ->> 'posted_on' = t134o_day(3)::text), 1);
select expect_text('2 one email, the new one, and not the creator''s own receipt',
  (select string_agg(template_key, ',') from notifications where studio_id = :S and channel = 'email'), 'creator_deliverable_added');
create temp table t134o_mail as
select x.* from notifications n cross join lateral render_notification(n.id) x
 where n.studio_id = :S and n.template_key = 'creator_deliverable_added' and n.channel = 'email';
select expect_text('2 the subject', (select subject from t134o_mail), 'One, we''ve added your post for you');
select expect_true('2 the text: insights day and the link, no token left, no em dash',
  (select m.text_body like '%Your insights are due on ' || to_char(t134o_day(-4), 'FMDay FMDD FMMonth') || '.%'
      and m.text_body like '%Submit my insights: http%/creator?open=insights%' and m.text_body !~ '[{}—]' and m.text_body !~ '<' from t134o_mail m));
select expect_true('2 the html: a Submit my insights button, no token left',
  (select m.html_body like '%/creator?open=insights"%>Submit my insights</a>%' and m.html_body !~ '\{[a-z_]+\}' from t134o_mail m));

-- =============================================================================
-- 4. Edits
-- =============================================================================
select expect_text('4 a manager edits what staff added: the new day counts',
  t134o_add(:MGR, :A1, t134o_post(t134o_day(9), 'https://www.instagram.com/p/right/')) ->> 'status', 'overdue_insights');
select expect_num('4 no second email', (select count(*) from notifications where studio_id = :S and channel = 'email'), 1);
select expect_num('4 the edit is audited with what it was',
  (select count(*) from audit_logs where studio_id = :S and action = 'creator.deliverable_recorded_by_staff'
     and (after ->> 'edit')::boolean and before ->> 'post_url' = 'https://www.instagram.com/one?jplx=d2'), 1);
select expect_text('4 Needs a fix works on it', t134o_as(:DESK, format('select creator_request_fix(%L, ''post'', ''The feed post link, please'')', :A1)) ->> 'err', null);
select expect_text('4 the fix is owed', creator_owes_run(:A1), 'fix');
-- Time passes between the fix and the creator's answer (one transaction clock each).
update creator_deliverables set fix_requested_at = now() - interval '1 minute', updated_at = now() - interval '2 minutes' where applicant_id = :A1;
select storage_put from (select t134o_as(:U1, format(
  'with x as (insert into storage.objects (bucket_id, name, owner, metadata) values (''creator-uploads'', %L, %L::uuid, ''{"size": 1000, "mimetype": "image/jpeg"}'') returning 1) select to_jsonb(count(*)) from x',
  :S || '/' || (select id from t134o_c) || '/' || :A1 || '/story.jpg', :U1)) as storage_put) q;
select expect_text('4 the creator still needs their story',
  t134o_as(:U1, format('select creator_submit_post(%L, %L, %L, null)', :A1, 'https://www.instagram.com/reel/mine/', 'https://www.instagram.com/p/mine/')) ->> 'reason', 'creator_incomplete');
select expect_text('4 the creator replaces it from their own form',
  t134o_as(:U1, format('select creator_submit_post(%L, %L, %L, %L)', :A1, 'https://www.instagram.com/reel/mine/', 'https://www.instagram.com/p/mine/',
    :S || '/' || (select id from t134o_c) || '/' || :A1 || '/story.jpg')) -> 'post' ->> 'added_by_studio', 'false');
select expect_true('4 it is theirs now, and the day first posted stays',
  (select added_by is null and added_at is null and reel_url = 'https://www.instagram.com/reel/mine/'
      and (first_submitted_at at time zone 'Asia/Manila')::date = t134o_day(9) from creator_deliverables where applicant_id = :A1 and kind = 'post'));
select expect_text('4 the fix is answered', creator_owes_run(:A1), 'insights');
select expect_text('4 staff cannot edit what the creator sent',
  t134o_add(:OWN, :A1, t134o_post(t134o_day(2))) ->> 'msg', 'They sent this post themselves. Use Needs a fix to ask for a change.');

-- =============================================================================
-- 3. The insights
-- =============================================================================
create or replace function t134o_ins(p_app text, p_views int, p_pics int) returns jsonb language sql as $$
  select jsonb_build_object('paths', (select coalesce(jsonb_agg('c1345000-0000-0000-0000-000000000001/' || (select id from t134o_c) || '/' || p_app || '/insight-' || g || '.jpg'), '[]')
                                        from generate_series(1, p_pics) g), 'views', p_views, 'reach', 80, 'likes', null, 'saves', null, 'shares', 2) $$;
-- The desk uploads into the creator's folder; a creator or another studio cannot.
create or replace function t134o_up(uid text, p_path text) returns jsonb language sql as $$
  select t134o_as(uid, format('with x as (insert into storage.objects (bucket_id, name, owner, metadata) values (''creator-uploads'', %L, %L::uuid, ''{"size": 1000, "mimetype": "image/jpeg"}'') returning 1) select to_jsonb(count(*)) from x', p_path, uid)) $$;
select expect_text('3 the desk uploads the screenshot',
  t134o_up(:DESK, :S || '/' || (select id from t134o_c) || '/' || :A1 || '/insight-1.jpg')::text, '1');
select expect_text('3 another studio''s owner cannot', t134o_up(:OWN2, :S || '/' || (select id from t134o_c) || '/' || :A1 || '/x.jpg') ->> 'err', '42501');
select expect_text('3 nor an instructor', t134o_up(:INS, :S || '/' || (select id from t134o_c) || '/' || :A1 || '/y.jpg') ->> 'err', '42501');
select expect_text('3 nor a stranger', t134o_up(:OUT, :S || '/' || (select id from t134o_c) || '/' || :A1 || '/z.jpg') ->> 'err', '42501');
select expect_text('3 at least one screenshot', t134o_add(:DESK, :A1, jsonb_build_object('insights', t134o_ins(:A1, 900, 0))::text) ->> 'err', 'PT400');
select expect_text('3 the insights go in: insights_in',
  t134o_add(:DESK, :A1, jsonb_build_object('insights', t134o_ins(:A1, 900, 1))::text) ->> 'status', 'insights_in');
select expect_text('3 nothing is owed', creator_owes_run(:A1), null);
select expect_text('3 the creator gets the existing insights email',
  (select string_agg(template_key, ',' order by template_key) from notifications where studio_id = :S and channel = 'email' and template_key like 'creator_%received'), 'creator_insights_received');
select expect_text('3 and it is on the leaderboard with its numbers',
  (select r ->> 'views' from jsonb_array_elements(t134o_as(:OWN, format('select creator_leaderboard(%L, %L)', (select id from t134o_c),
     creator_progress_run(:A1) ->> 'round')) -> 'rows') r where r ->> 'id' = :A1), '900');
-- Post and insights in one go: one email, and nothing about insights in it.
select t134o_up(:DESK, :S || '/' || (select id from t134o_c) || '/' || :A2 || '/insight-1.jpg') is not null as up;
select expect_text('3 post and insights together',
  t134o_add(:OWN, :A2, (t134o_post(t134o_day(0))::jsonb || jsonb_build_object('insights', t134o_ins(:A2, 50, 1)))::text) ->> 'status', 'insights_in');
select expect_text('3 one email for both',
  (select string_agg(n.template_key, ',') from notifications n join creator_applicants a on a.member_id = n.member_id where a.id = :A2 and n.channel = 'email'), 'creator_deliverable_added');
select expect_true('3 it does not ask for insights',
  (select x.text_body not like '%insights%' and x.html_body not like '%insights%' and x.text_body !~ '[{}]'
     from notifications n join creator_applicants a on a.member_id = n.member_id cross join lateral render_notification(n.id) x
    where a.id = :A2 and n.channel = 'email'));

-- =============================================================================
-- 5. The flags, the lock, the switch, the surface
-- =============================================================================
select expect_text('5 the flags are cleared: a creator alone still needs the story',
  t134o_as(:U3, format('select creator_submit_post(%L, %L, %L, null)', :A3, 'https://www.instagram.com/reel/c/', 'https://www.instagram.com/p/c/')) ->> 'reason', 'creator_incomplete');
select set_config('studiior.creator_staff_add', :A3, false) is not null as forged;
select expect_text('5 the flag alone gives a stranger nothing',
  t134o_as(:OUT, format('select creator_submit_post(%L, %L, %L, null)', :A3, 'https://www.instagram.com/reel/c/', 'https://www.instagram.com/p/c/')) ->> 'err', 'PT403');
select expect_text('5 nor does it spare a creator their story',
  t134o_as(:U3, format('select creator_submit_post(%L, %L, %L, null)', :A3, 'https://www.instagram.com/reel/c/', 'https://www.instagram.com/p/c/')) ->> 'reason', 'creator_incomplete');
select set_config('studiior.creator_staff_add', '', false) is not null as cleared;
update studio_settings set disabled_templates = coalesce(disabled_templates, '{}') || array['creator_deliverable_added'] where studio_id = :S;
select expect_text('5 with the email switched off the post still saves',
  t134o_add(:DESK, :A3, t134o_post(t134o_day(0))) ->> 'status', 'posted');
select expect_num('5 and no email goes',
  (select count(*) from notifications n join creator_applicants a on a.member_id = n.member_id
    where a.id = :A3), 0);
update class_occurrences set starts_at = starts_at - interval '100 days', ends_at = ends_at - interval '100 days'
 where id = (select b.occurrence_id from bookings b join creator_applicants a on a.member_id = b.member_id where a.id = :A3);
select expect_text('5 the round lock holds for staff too', t134o_add(:OWN, :A3, t134o_post(t134o_day(0))) ->> 'err', 'PT409');
select expect_true('5 a locked creator leaves the board',
  (t134o_as(:DESK, format('select creator_staff_add_board(%L)', :S)) ->> 'rows') not like '%Three Creator%');
select expect_true('5 signed out: neither function',
  not has_function_privilege('anon', 'creator_staff_submit(uuid, jsonb)', 'execute')
  and not has_function_privilege('anon', 'creator_staff_add_board(uuid)', 'execute'));
select expect_true('5 the template is a push template', 'creator_deliverable_added' = any (push_templates()));
