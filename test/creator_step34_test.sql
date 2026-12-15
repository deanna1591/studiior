-- =============================================================================
-- Step 34: Decision 80 (g), 134 (d), 134 (e) and the 134 (c) note.
-- UUID space c134d000, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
--   1. 80 (g): "Send me a test" of each of the fourteen creator emails (eleven, and 134 (j)'s two) returns ok
--      with nothing stripped and no {token} left, from an open campaign and,
--      at a studio with none, from placeholders; the values come from the
--      campaign; existing keys keep their values.
--   2. 134 (d): renaming through creator_campaign_save renames both plans and
--      writes one creator.campaign_renamed row (before and after); a save that
--      keeps the name writes none; desk and an outsider are refused.
--   3. 134 (e): creator_applicant_add normalises the handle and email, lands as
--      source manual with no review and an audit row; duplicates by handle and
--      by email, a bad handle, a bad email, no name and bad followers are
--      refused with their sentences; desk and an outsider are refused; the row
--      can be invited at once; the importer still skips it as a duplicate.
--   4. 134 (c) note: a carried-over creator's round, selection date and lock
--      come from the new round in creator_progress_run and creator_home.
--   5. Grants: the helper is internal; anon is sixteen.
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
create or replace function t34_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then
    reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm);
  end;
end $$;

\set S '''c134d000-0000-0000-0000-000000000001'''
\set S2 '''c134d000-0000-0000-0000-000000000002'''
\set OWN '''c134d000-0000-0000-0000-0000000000a1'''
\set DESK '''c134d000-0000-0000-0000-0000000000a2'''
\set OUT '''c134d000-0000-0000-0000-0000000000a3'''
\set OWN2 '''c134d000-0000-0000-0000-0000000000a4'''
\set U1 '''c134d000-0000-0000-0000-0000000000e1'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134d000-0000-0000-0000-0000000000a1', 'c134d-own@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000a2', 'c134d-desk@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000a3', 'c134d-out@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000a4', 'c134d-own2@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000e1', 'c134d-ana@creator.example', now());
insert into profiles (id, email, full_name) select id, email, 'Dana Owner' from auth.users where id::text like 'c134d000%';
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Step 34 Studio', 'c134d-s', 'Asia/Manila', 'PHP', 'active'),
  (:S2, 'No Campaign Studio', 'c134d-s2', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes) values
  (:S, false, '12h', 30, 0), (:S2, false, '24h', 30, 0);
insert into locations (id, studio_id, name, is_primary) values
  ('c134d000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134d000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134d-own@example.com', 'owner', 'active'),
  ('c134d000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134d-desk@example.com', 'front_desk', 'active'),
  ('c134d000-0000-0000-0000-0000000aa0a4', :S2, :OWN2, 'c134d-own2@example.com', 'owner', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134d000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);

create temp table t34_c as
select (t34_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
          '{"name":"Glow Collab","deliverables":["reel","feed_post"],"posting_days":5,"insights_days":7,"selection_day":3,"winners_per_round":2,"prize_classes":8,"prize_validity_days":45,"monthly_cap":12}')) ->> 'id')::uuid as id;
grant select on t34_c to authenticated;
select expect_true('setup: the campaign exists', (select id is not null from t34_c));

-- =============================================================================
-- 1. 80 (g): the fourteen creator emails in "Send me a test"
-- =============================================================================
create temp table t34_keys(k text);
insert into t34_keys values ('creator_invitation'), ('creator_session_pending'), ('creator_session_not_running'),
  ('creator_post_reminder'), ('creator_post_received'), ('creator_insights_reminder'), ('creator_insights_received'),
  ('creator_fix_requested'), ('creator_winner'), ('creator_not_selected'), ('creator_prize_withdrawn'),
  -- Decision 134 (j): the creator reminder and confirmation.
  ('creator_session_reminder'), ('creator_session_confirmed'),
  -- Decision 134 (o): staff added the post.
  ('creator_deliverable_added');
grant select on t34_keys to authenticated;

create temp table t34_sent as
select k, t34_as(:OWN, format('select send_template_test(%L, %L)', :S, k)) as r from t34_keys;
select expect_num('1 all fourteen test sends return ok (no missing-token refusal)',
  (select count(*) from t34_sent where r ->> 'ok' = 'true'), 14);
select expect_text('1 no test send was refused',
  (select string_agg(k || ': ' || coalesce(r ->> 'msg', ''), '; ') from t34_sent where r ->> 'ok' is distinct from 'true'), null);
select expect_num('1 fourteen test notifications kept (a stripped token deletes the row)',
  (select count(*) from notifications where studio_id = :S and dedupe_key like 'tpl_test:creator_%'), 14);
select expect_num('1 no unfilled {token} in any subject, text or html',
  (select count(*) from notifications n cross join lateral render_notification(n.id) x
    where n.studio_id = :S and n.dedupe_key like 'tpl_test:creator_%'
      and (coalesce(x.subject, '') ~ '\{[a-z_0-9]+\}' or coalesce(x.text_body, '') ~ '\{[a-z_0-9]+\}'
           or coalesce(x.html_body, '') ~ '\{[a-z_0-9]+\}')), 0);
select expect_true('1 the invitation names the campaign and its numbers',
  (select x.subject like '%Glow Collab%' and x.text_body like '%Glow Collab%'
     from notifications n cross join lateral render_notification(n.id) x
    where n.studio_id = :S and n.dedupe_key like 'tpl_test:creator_invitation:%'));
select expect_true('1 the sample values come from the open campaign',
  (select j ->> 'campaign_name' = 'Glow Collab' and j ->> 'cap' = '12' and j ->> 'winners' = '2'
          and j ->> 'posting_days' = '5' and j ->> 'prize_classes' = '8' and j ->> 'prize_validity_days' = '45'
          and j ->> 'selection_day' = '3rd'
          and j ->> 'creator_url' like '%/creator' and j ->> 'invite_url' like '%/creator/sample'
     from (select template_sample_context(:S, 'x@example.com', 'Sam') j) q));
select expect_true('1 an existing key keeps its value (month, time, book_url unchanged)',
  (select (j ->> 'time') is not null and (j ->> 'book_url') like '%/book%' and (j ->> 'month') is not null
     from (select template_sample_context(:S, 'x@example.com', 'Sam') j) q));

-- A studio with no campaign: placeholders. (The test-send dedupe key carries the
-- clock second, so the second batch waits one second.)
select pg_sleep(1.1);
create temp table t34_sent2 as
select k, t34_as(:OWN2, format('select send_template_test(%L, %L)', :S2, k)) as r from t34_keys;
select expect_num('1 with no campaign, all fourteen still send ok from placeholders',
  (select count(*) from t34_sent2 where r ->> 'ok' = 'true'), 14);
select expect_true('1 the placeholders',
  (select j ->> 'campaign_name' = 'Creator Collab' and j ->> 'cap' = '24' and j ->> 'winners' = '3'
          and j ->> 'prize_classes' = '10' and j ->> 'rights' like '%No Campaign Studio may reshare%'
     from (select template_sample_context(:S2, 'x@example.com', 'Sam') j) q));
select expect_true('1 the desk cannot send a test (unchanged)',
  (t34_as(:DESK, format('select send_template_test(%L, %L)', :S, 'creator_invitation')) ->> 'err') = 'PT403');

-- =============================================================================
-- 2. 134 (d): renaming the campaign
-- =============================================================================
create temp table t34_plans as
select c.tryout_plan_id as t, c.prize_plan_id as p from creator_campaigns c where c.id = (select id from t34_c);
select expect_true('2 rename by the owner',
  (t34_as(:OWN, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t34_c), '{"name":"RPC Studio | Glow"}')) ->> 'ok') = 'true');
select expect_text('2 the campaign name', (select name from creator_campaigns where id = (select id from t34_c)), 'RPC Studio | Glow');
select expect_text('2 the tryout plan follows', (select name from membership_plans where id = (select t from t34_plans)), 'RPC Studio | Glow tryout');
select expect_text('2 the prize plan follows', (select name from membership_plans where id = (select p from t34_plans)), 'RPC Studio | Glow prize');
select expect_num('2 one creator.campaign_renamed row',
  (select count(*) from audit_logs where entity_id = (select id from t34_c) and action = 'creator.campaign_renamed'), 1);
select expect_true('2 the audit row holds the names before and after',
  (select before ->> 'name' = 'Glow Collab' and before ->> 'tryout_plan' = 'Glow Collab tryout'
          and before ->> 'prize_plan' = 'Glow Collab prize'
          and after ->> 'name' = 'RPC Studio | Glow' and after ->> 'tryout_plan' = 'RPC Studio | Glow tryout'
          and after ->> 'prize_plan' = 'RPC Studio | Glow prize' and actor_user_id = :OWN::uuid
     from audit_logs where entity_id = (select id from t34_c) and action = 'creator.campaign_renamed'));
select expect_true('2 a save that keeps the name',
  (t34_as(:OWN, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t34_c), '{"name":"RPC Studio | Glow","monthly_cap":13}')) ->> 'ok') = 'true');
select expect_num('2 ... writes no second rename row',
  (select count(*) from audit_logs where entity_id = (select id from t34_c) and action = 'creator.campaign_renamed'), 1);
select expect_text('2 the desk is refused',
  t34_as(:DESK, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t34_c), '{"name":"Desk Name"}')) ->> 'err', 'PT403');
select expect_text('2 an outsider is refused',
  t34_as(:OUT, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t34_c), '{"name":"Out Name"}')) ->> 'err', 'PT403');
select expect_text('2 the name is unchanged by the refusals', (select name from creator_campaigns where id = (select id from t34_c)), 'RPC Studio | Glow');
select expect_true('2 the invitation sample follows the new name',
  (select template_sample_context(:S, 'x@example.com', 'Sam') ->> 'campaign_name' = 'RPC Studio | Glow'));

-- =============================================================================
-- 3. 134 (e): add a creator by hand
-- =============================================================================
create temp table t34_add as
select t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
  '{"name":"  Mika Reyes ","instagram_handle":" @Mika.Moves ","email":" Mika@Example.COM ","follower_count":"4200","sample_link":"https://www.instagram.com/reel/x/","collab_style":"Reel","notes":"Love reformer."}')) as r;
select expect_true('3 the owner adds a creator', (select r ->> 'ok' = 'true' from t34_add));
create temp table t34_a as select (r ->> 'id')::uuid as id from t34_add;
grant select on t34_a to authenticated;
select expect_true('3 normalised: name trimmed, handle and email lower case',
  (select name = 'Mika Reyes' and instagram_handle = '@mika.moves' and email = 'mika@example.com'
     from creator_applicants where id = (select id from t34_a)));
select expect_true('3 the row: source manual, no review, not invited, applied now, the optional fields',
  (select source = 'manual' and not needs_review and review_reason is null and invited_at is null
          and applied_at > now() - interval '1 minute' and follower_count = 4200
          and sample_link = 'https://www.instagram.com/reel/x/' and collab_style = 'Reel' and notes = 'Love reformer.'
     from creator_applicants where id = (select id from t34_a)));
select expect_num('3 one creator.applicant_added audit row',
  (select count(*) from audit_logs where entity_id = (select id from t34_a) and action = 'creator.applicant_added'), 1);
select expect_text('3 duplicate handle refused',
  t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"Other","instagram_handle":"@MIKA.moves","email":"other@example.com"}')) ->> 'msg',
  '@mika.moves is already in this campaign.');
select expect_text('3 duplicate email refused',
  t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"Other","instagram_handle":"@other.one","email":"MIKA@example.com"}')) ->> 'msg',
  'mika@example.com is already in this campaign.');
select expect_text('3 duplicate is PT409',
  t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"Other","instagram_handle":"@mika.moves","email":"x2@example.com"}')) ->> 'err', 'PT409');
select expect_text('3 no name refused',
  t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"  ","instagram_handle":"@new.one","email":"new@example.com"}')) ->> 'msg', 'Add the creator''s name.');
select expect_text('3 a bad handle refused',
  t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"New","instagram_handle":"not a handle!","email":"new@example.com"}')) ->> 'msg', 'Enter an Instagram handle like @name.');
select expect_text('3 a bad email refused',
  t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"New","instagram_handle":"@new.one","email":"new-at-example"}')) ->> 'msg', 'Enter a valid email.');
select expect_text('3 bad followers refused',
  t34_as(:OWN, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"New","instagram_handle":"@new.one","email":"new@example.com","follower_count":"4.2k"}')) ->> 'msg', 'Followers must be a whole number.');
select expect_text('3 the desk is refused',
  t34_as(:DESK, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"New","instagram_handle":"@new.one","email":"new@example.com"}')) ->> 'err', 'PT403');
select expect_text('3 an outsider is refused',
  t34_as(:OUT, format('select creator_applicant_add(%L, %L)', (select id from t34_c),
    '{"name":"New","instagram_handle":"@new.one","email":"new@example.com"}')) ->> 'err', 'PT403');
select expect_num('3 the refusals added nothing',
  (select count(*) from creator_applicants where campaign_id = (select id from t34_c)), 1);
select expect_true('3 the importer still skips it as a duplicate, by handle and by email',
  (select (t34_as(:OWN, format('select creator_import(%L, %L)', (select id from t34_c),
     '[{"name":"A","email":"a1@example.com","instagram_handle":"@mika.moves"},{"name":"B","email":"mika@example.com","instagram_handle":"@b.one"},{"name":"C","email":"c1@example.com","instagram_handle":"@c.one"}]'))) @> '{"added":1,"skipped":2}'));
select expect_true('3 imported rows are source import',
  (select source = 'import' from creator_applicants where campaign_id = (select id from t34_c) and instagram_handle = '@c.one'));
select expect_true('3 the added creator can be invited at once',
  (select (t34_as(:OWN, format('select creator_invite(%L::uuid[], false)', array[(select id from t34_a)]::text))) ->> 'sent' = '1'));
select expect_true('3 ... and is invited, with the invitation queued',
  (select invited_at is not null from creator_applicants where id = (select id from t34_a))
  and exists (select 1 from notifications where studio_id = :S and template_key = 'creator_invitation'
                and payload ->> 'campaign_name' = 'RPC Studio | Glow'));

-- =============================================================================
-- 4. 134 (c) note: a carried-over creator's dates follow the new round
-- =============================================================================
create temp table t34_r as
select (date_trunc('month', studio_today(:S)::timestamp) - interval '1 month')::date as r1,
       date_trunc('month', studio_today(:S)::timestamp)::date as r2;
insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at, capacity, status, staffing,
                               name, creator_campaign_id, hidden_from_members)
select 'c134d000-0000-0000-0000-0000000000c1', :S, 'c134d000-0000-0000-0000-00000000000a', 'c134d000-0000-0000-0000-00000000cc01',
       ((r1 + 9) + time '10:00') at time zone 'Asia/Manila', ((r1 + 9) + time '10:50') at time zone 'Asia/Manila',
       6, 'scheduled', 'assigned', 'Creator session', (select id from t34_c), true from t34_r;
-- Mika links to a member (the invite made one), attends last month, and is carried to this month.
update members set user_id = :U1 where id = (select member_id from creator_applicants where id = (select id from t34_a));
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
select :S, 'c134d000-0000-0000-0000-0000000000c1', member_id, 'attended', 'comp', now() - interval '40 days'
  from creator_applicants where id = (select id from t34_a);
update creator_applicants set round_override = (select r2 from t34_r), round_override_from = (select r1 from t34_r)
 where id = (select id from t34_a);
create temp table t34_p as select creator_progress_run((select id from t34_a), now()) as p;
select expect_text('4 the round is the new round', (select p ->> 'round' from t34_p), (select r2::text from t34_r));
select expect_text('4 the selection date is the new round''s (next month, day 3)',
  (select p ->> 'selection_date' from t34_p), (select ((r2 + interval '1 month')::date + 2)::text from t34_r));
select expect_true('4 the lock follows: not locked before the new selection day', (select (p ->> 'locked')::boolean = false from t34_p));
select expect_text('4 creator_home gives the same round and selection date to the page',
  (select string_agg((x -> 'progress' ->> 'round') || ' ' || (x -> 'progress' ->> 'selection_date'), ',')
     from jsonb_array_elements(t34_as(:U1, format('select creator_home(%L)', :S)) -> 'campaigns') x),
  (select r2::text || ' ' || ((r2 + interval '1 month')::date + 2)::text from t34_r));

-- =============================================================================
-- 5. Grants
-- =============================================================================
select expect_true('5 the check helper is internal',
  not has_function_privilege('authenticated', 'creator_applicant_check_run(uuid, text, text)', 'execute')
  and not has_function_privilege('anon', 'creator_applicant_check_run(uuid, text, text)', 'execute'));
select expect_true('5 creator_applicant_add: authenticated, not anon',
  has_function_privilege('authenticated', 'creator_applicant_add(uuid, jsonb)', 'execute')
  and not has_function_privilege('anon', 'creator_applicant_add(uuid, jsonb)', 'execute'));
select expect_num('5 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect%' and p.proname not like 't34\_%' and p.proname <> 'call_jsonb'), 16);

select 'creator_step34_test: ALL PASSED';
