-- =============================================================================
-- Step 27: Decision 134, Creator Collab, Build A. UUID space c1340000, checked free.
-- Run after `supabase db reset` (run-suites gives it its own database).
-- =============================================================================
--   1. Campaign settings validation, defaults and the tryout plan.
--   2. Import: needs-review rows, member linking, idempotent re-import.
--   3. Invite: lead row, the tryout granted once with its restriction, the
--      email and link; re-send grants nothing new.
--   4. The Creator session switch: refused with bookings, hidden, cannot be
--      unhidden, staff only.
--   5. Members and guests cannot see or book a creator session.
--   6. A creator books only their campaign's sessions, and only once.
--   7. Monthly rounds: cap per month, next month bookable, month after not,
--      the full state, the cap edit rules.
--   8. Derived statuses, roster attendance, the funnel and the round dates.
--   9. Eligibility: winners never again, unselected carry over, the override.
--  10. Paused and closed; switching back.
--  11. The creator's own functions: claim, home, followers.
--  12. Grants: anon is sixteen, nothing creator is anon.
--  13. Decision 134 (i): a review note never refuses an invite; a bad email does.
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
create or replace function t134_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134_anon(sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  set local role anon;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134_book(uid text, p_occ uuid, p_member uuid) returns jsonb language sql as $$
  select t134_as(uid, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))', p_occ, p_member));
$$;

\set S '''c1340000-0000-0000-0000-000000000001'''
\set OWN '''c1340000-0000-0000-0000-0000000000a1'''
\set DESK '''c1340000-0000-0000-0000-0000000000a2'''
\set NOBODY '''c1340000-0000-0000-0000-0000000000a9'''
\set MIA '''c1340000-0000-0000-0000-0000000000e1'''
\set BEA '''c1340000-0000-0000-0000-0000000000e2'''
\set CARA '''c1340000-0000-0000-0000-0000000000e3'''
\set DEV '''c1340000-0000-0000-0000-0000000000e4'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c1340000-0000-0000-0000-0000000000a1', 'c134-own@example.com', now()),
  ('c1340000-0000-0000-0000-0000000000a2', 'c134-desk@example.com', now()),
  ('c1340000-0000-0000-0000-0000000000a9', 'c134-nobody@example.com', now()),
  ('c1340000-0000-0000-0000-0000000000e1', 'c134-mia@example.com', now()),
  ('c1340000-0000-0000-0000-0000000000e2', 'bea@creator.example', now()),
  ('c1340000-0000-0000-0000-0000000000e3', 'cara@creator.example', now()),
  ('c1340000-0000-0000-0000-0000000000e4', 'dev@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c1340000%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Creator Studio', 'c134-s', 'Asia/Manila', 'PHP', 'active');
-- Decision 134 (a): creator sessions run as flex classes, so the studio runs
-- flex; the cut-off is an hour before each class so the switch can happen.
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, waitlist_enabled, booking_cutoff_minutes,
                             flex_enabled, flex_deadline_mode, flex_deadline_hours) values
  (:S, false, '12h', 14, true, 0, true, 'hours_before', 1);
insert into locations (id, studio_id, name, is_primary) values
  ('c1340000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c1340000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134-own@example.com', 'owner', 'active'),
  ('c1340000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134-desk@example.com', 'front_desk', 'active'),
  ('c1340000-0000-0000-0000-0000000aa0c1', :S, null, 'c134-coach@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c1340000-0000-0000-0000-0000000d0001', :S, 'c1340000-0000-0000-0000-0000000aa0c1', 'Ana Coach', 'active');
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('c1340000-0000-0000-0000-0000000b0001', :S, 'c1340000-0000-0000-0000-00000000000a', 'Studio A', 6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c1340000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);

-- Mia: an ordinary member with Unlimited. Bea: already a member (Unlimited too),
-- who applies as a creator under the same email.
insert into members (id, studio_id, user_id, first_name, last_name, email, status, joined_on, source, waiver_signed_at) values
  ('c1340000-0000-0000-0000-00000000ae01', :S, :MIA, 'Mia', 'Member', 'c134-mia@example.com', 'active', current_date - 30, 'walk_in', now()),
  ('c1340000-0000-0000-0000-00000000ae02', :S, :BEA, 'Bea', 'Already', 'bea@creator.example', 'active', current_date - 30, 'walk_in', now());
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, visibility, status) values
  ('c1340000-0000-0000-0000-0000000f0001', :S, 'Unlimited', 'recurring', 500000, 'PHP', 'month', 'public', 'active');
insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on) values
  ('c1340000-0000-0000-0000-0000000f1001', :S, 'c1340000-0000-0000-0000-00000000ae01', 'c1340000-0000-0000-0000-0000000f0001', 'active', 500000, 'PHP', current_date - 30),
  ('c1340000-0000-0000-0000-0000000f1002', :S, 'c1340000-0000-0000-0000-00000000ae02', 'c1340000-0000-0000-0000-0000000f0001', 'active', 500000, 'PHP', current_date - 30);

-- Classes. Month A is this month (studio time), B next month, C the month after.
--   A1, A2, A3: this month, five, ten and fifteen minutes from now.
--   B1, B2: the 3rd and 4th of next month. C1: the 3rd of the month after.
--   ORD: an ordinary class tomorrow-ish that stays visible. BK: has a booking.
create temp table t134_m as
select date_trunc('month', (now() at time zone 'Asia/Manila'))::date as a,
       (date_trunc('month', (now() at time zone 'Asia/Manila')) + interval '1 month')::date as b,
       (date_trunc('month', (now() at time zone 'Asia/Manila')) + interval '2 months')::date as c;
grant select on t134_m to authenticated, anon;

insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, starts_at, ends_at, capacity, status, staffing, name)
select v.id::uuid, :S, 'c1340000-0000-0000-0000-00000000000a', 'c1340000-0000-0000-0000-00000000cc01',
       null, 'c1340000-0000-0000-0000-0000000d0001',
       v.st, v.st + interval '4 minutes', 6, 'scheduled', 'assigned', 'Reformer'
  from t134_m m, lateral (values
    -- Two hours out so they can be switched before their flex cut-off; moved
    -- to five, ten and fifteen minutes from now after section 4 (time passes).
    ('c1340000-0000-0000-0000-0000000c00a1', now() + interval '2 hours 5 minutes'),
    ('c1340000-0000-0000-0000-0000000c00a2', now() + interval '2 hours 10 minutes'),
    ('c1340000-0000-0000-0000-0000000c00a3', now() + interval '2 hours 15 minutes'),
    ('c1340000-0000-0000-0000-0000000c00b1', ((m.b + 2) + time '10:00') at time zone 'Asia/Manila'),
    ('c1340000-0000-0000-0000-0000000c00b2', ((m.b + 3) + time '10:00') at time zone 'Asia/Manila'),
    ('c1340000-0000-0000-0000-0000000c00c1', ((m.c + 2) + time '10:00') at time zone 'Asia/Manila'),
    ('c1340000-0000-0000-0000-0000000c0010', now() + interval '20 minutes'),
    ('c1340000-0000-0000-0000-0000000c00bb', now() + interval '25 minutes')) v(id, st);

\set A1 '''c1340000-0000-0000-0000-0000000c00a1'''
\set A2 '''c1340000-0000-0000-0000-0000000c00a2'''
\set A3 '''c1340000-0000-0000-0000-0000000c00a3'''
\set B1 '''c1340000-0000-0000-0000-0000000c00b1'''
\set B2 '''c1340000-0000-0000-0000-0000000c00b2'''
\set C1 '''c1340000-0000-0000-0000-0000000c00c1'''
\set ORD '''c1340000-0000-0000-0000-0000000c0010'''
\set BK '''c1340000-0000-0000-0000-0000000c00bb'''

-- Mia books BK, so it cannot become a creator session.
select expect_text('0 fixture: Mia books the class that will refuse the switch',
  t134_book(:MIA, :BK, 'c1340000-0000-0000-0000-00000000ae01') ->> 'status', 'booked');

-- =============================================================================
-- 1. Settings validation and defaults
-- =============================================================================
select expect_text('1 a desk user cannot create a campaign',
  t134_as(:DESK, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"X"}')) ->> 'err', 'PT403');
select expect_text('1 a signed-in user with no staff row cannot either',
  t134_as(:NOBODY, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"X"}')) ->> 'err', 'PT403');
select expect_text('1 a blank name is refused',
  t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"  "}')) ->> 'err', 'PT400');
select expect_text('1 rubric weights must add to 100',
  t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
    '{"name":"X","rubric":[{"label":"A","weight":50},{"label":"B","weight":49}]}')) ->> 'msg',
  'Rubric weights must add up to 100 (they add up to 99).');
select expect_text('1 selection day 29 is refused',
  t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"X","selection_day":29}')) ->> 'err', 'PT400');
select expect_text('1 a cap of 0 is refused',
  t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"X","monthly_cap":0}')) ->> 'err', 'PT400');
select expect_text('1 a 61-day deadline is refused',
  t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"X","posting_days":61}')) ->> 'err', 'PT400');
select expect_text('1 a judge who is not staff is refused',
  t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
    '{"name":"X","judge_user_ids":["c1340000-0000-0000-0000-0000000000e1"]}')) ->> 'err', 'PT400');
select expect_text('1 an unknown deliverable is refused',
  t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"X","deliverables":["tiktok"]}')) ->> 'err', 'PT400');
select expect_num('1 nothing was written by the refusals',
  (select count(*) from creator_campaigns where studio_id = :S), 0);

create temp table t134_c as
select (t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Creator Collab 2026"}')) ->> 'id')::uuid as id;
grant select on t134_c to authenticated, anon;
select expect_true('1 the campaign is created with the defaults',
  (select status = 'open' and free_classes = 1 and monthly_cap = 24 and selection_day = 5 and posting_days = 7
          and insights_days = 7 and winners_per_round = 3 and prize_classes = 10 and prize_validity_days = 30
          and deliverables = array['reel','feed_post']
          and (select sum((x ->> 'weight')::int) from jsonb_array_elements(rubric) x) = 100
          and jsonb_array_length(rubric) = 5
     from creator_campaigns where id = (select id from t134_c)));
select expect_true('1 the owner is the judge by default',
  (select judge_user_ids = array['c1340000-0000-0000-0000-0000000000a1'::uuid] from creator_campaigns where id = (select id from t134_c)));
select expect_true('1 the rights paragraph has its default text',
  (select rights_text like 'Your posts carry Instagram''s paid partnership or collab label.%rank the round automatically by them.'
     from creator_campaigns where id = (select id from t134_c)));
select expect_true('1 the tryout plan: hidden, free, one credit, no expiry, restricted to the campaign',
  (select mp.name = 'Creator Collab 2026 tryout' and mp.visibility = 'hidden' and mp.price_cents = 0
          and mp.type = 'class_pack' and mp.credits = 1 and mp.validity_days is null and mp.status = 'active'
          and mp.restrictions ->> 'creator_campaign_id' = c.id::text
     from creator_campaigns c join membership_plans mp on mp.id = c.tryout_plan_id
    where c.id = (select id from t134_c)));
select expect_true('1 an edit is saved',
  (t134_as(:OWN, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t134_c), '{"monthly_cap":30}')) ->> 'ok')::boolean);
select expect_true('1 and keeps the rest',
  (select monthly_cap = 30 and selection_day = 5 from creator_campaigns where id = (select id from t134_c)));
select expect_text('1 an edit is validated the same way',
  t134_as(:OWN, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t134_c), '{"selection_day":0}')) ->> 'err', 'PT400');
update creator_campaigns set monthly_cap = 24 where id = (select id from t134_c);

-- =============================================================================
-- 2. Import (rows as lib/creator-import.mjs hands them over)
-- =============================================================================
create temp table t134_rows as select '[
  {"name":"Bea Already","email":"Bea@Creator.example","instagram_handle":"@bea.moves","instagram_raw":"https://www.instagram.com/bea.moves/?igsh=x","applied_at":"2026-11-02T03:00:00Z","collab_style":"Reel","notes":"Pitch B"},
  {"name":"Cara New","email":"cara@creator.example","instagram_handle":"@cara","instagram_raw":"@cara","applied_at":"2026-11-03T03:00:00Z"},
  {"name":"Dev New","email":"dev@creator.example","instagram_handle":"@dev_","instagram_raw":"dev_","applied_at":"2026-11-04T03:00:00Z"},
  {"name":"Eve New","email":"eve@creator.example","instagram_handle":"@eve","instagram_raw":"@eve","applied_at":"2026-11-05T03:00:00Z"},
  {"name":"Flag Reel","email":"flag@creator.example","instagram_handle":null,"instagram_raw":"https://www.instagram.com/reel/Cxyz/","needs_review":true,"review_reason":"A reel or post link, not a profile"},
  {"name":"Bad Email","email":"not-an-email","instagram_handle":"@bademail","instagram_raw":"@bademail"},
  {"name":"No Handle","email":"nohandle@creator.example","instagram_handle":null,"instagram_raw":""}
]'::jsonb as r;
grant select on t134_rows to authenticated;

select expect_text('2 a desk user cannot import',
  t134_as(:DESK, format('select creator_import(%L, %L)', (select id from t134_c), (select r from t134_rows))) ->> 'err', 'PT403');
select expect_true('2 seven rows: all added, three need review',
  (select x ->> 'added' = '7' and x ->> 'needs_review' = '3' and x ->> 'skipped' = '0'
     from (select t134_as(:OWN, format('select creator_import(%L, %L)', (select id from t134_c), (select r from t134_rows))) x) y));
select expect_text('2 the reel link row keeps its reason',
  (select review_reason from creator_applicants where name = 'Flag Reel'), 'A reel or post link, not a profile');
select expect_text('2 the invalid email row is flagged',
  (select review_reason from creator_applicants where name = 'Bad Email'), 'Invalid email');
select expect_text('2 the row with no handle is flagged',
  (select review_reason from creator_applicants where name = 'No Handle'), 'Missing Instagram handle');
select expect_true('2 Bea is linked to her member row by email, lowercased',
  (select member_id = 'c1340000-0000-0000-0000-00000000ae02' and email = 'bea@creator.example'
     from creator_applicants where name = 'Bea Already'));
select expect_num('2 no member row is made at import',
  (select count(*) from members where studio_id = :S and source = 'creator_collab'), 0);
select expect_true('2 re-importing the same export adds nothing',
  (select x ->> 'added' = '0' and x ->> 'skipped' = '7'
     from (select t134_as(:OWN, format('select creator_import(%L, %L)', (select id from t134_c), (select r from t134_rows))) x) y));
select expect_true('2 a longer export adds only the new row',
  (select x ->> 'added' = '1' and x ->> 'skipped' = '7'
     from (select t134_as(:OWN, format('select creator_import(%L, %L)', (select id from t134_c),
             (select r || '[{"name":"Gia Late","email":"gia@creator.example","instagram_handle":"@gia","instagram_raw":"@gia"}]'::jsonb from t134_rows))) x) y));
select expect_num('2 eight applicants in all', (select count(*) from creator_applicants where campaign_id = (select id from t134_c)), 8);

-- =============================================================================
-- 3. Invite
-- =============================================================================
create temp table t134_ids as
select (select id from creator_applicants where name = 'Bea Already') bea,
       (select id from creator_applicants where name = 'Cara New') cara,
       (select id from creator_applicants where name = 'Dev New') dev,
       (select id from creator_applicants where name = 'Eve New') eve,
       (select id from creator_applicants where name = 'Flag Reel') flag,
       (select id from creator_applicants where name = 'Bad Email') bad,
       (select id from creator_applicants where name = 'Gia Late') gia;
grant select on t134_ids to authenticated;

select expect_text('3 a desk user cannot invite',
  t134_as(:DESK, format('select creator_invite(%L::uuid[], false)', (select array[bea] from t134_ids))) ->> 'err', 'PT403');
-- Decision 134 (i): the review note no longer refuses; the flagged reel row is
-- invited in section 13 on its own campaign, so these counts stay as they were.
select expect_true('3 invite four: three sent, the bad-email row skipped for its email',
  (select x ->> 'sent' = '3' and jsonb_array_length(x -> 'skipped') = 1
          and x -> 'skipped' -> 0 ->> 'reason' = 'no valid email'
     from (select t134_as(:OWN, format('select creator_invite(%L::uuid[], false)',
             (select array[bea, cara, dev, bad] from t134_ids))) x) y));
select expect_true('3 Cara and Dev got member rows with source creator_collab (active once the tryout is granted, Decision 15)',
  (select count(*) = 2 and bool_and(status = 'active')
     from members where studio_id = :S and source = 'creator_collab'
      and lower(email) in ('cara@creator.example', 'dev@creator.example')));
select expect_true('3 Bea keeps her own member row',
  (select member_id = 'c1340000-0000-0000-0000-00000000ae02' from creator_applicants where id = (select bea from t134_ids)));
select expect_true('3 each got the tryout: complimentary, one credit, no expiry',
  (select count(*) = 3 and bool_and(ms.complimentary and ms.credits_remaining = 1 and ms.expires_on is null
                                     and ms.plan_id = c.tryout_plan_id and ms.status = 'active'
                                     and ms.complimentary_reason = 'Creator Collab invite')
     from creator_applicants a join memberships ms on ms.id = a.tryout_membership_id
     join creator_campaigns c on c.id = a.campaign_id
    where a.id in (select bea from t134_ids union select cara from t134_ids union select dev from t134_ids)));
select expect_num('3 three invitation emails queued',
  (select count(*) from notifications where studio_id = :S and template_key = 'creator_invitation'), 3);
-- Decision 134 (g): Bea already signs in, so her email links to sign in and then
-- Creator Collab; the others get their personal /creator/{token} link.
select expect_true('3 the link is the member host /creator/{token} (Bea: /login?next=/creator)',
  (select bool_and(case when member_id = 'c1340000-0000-0000-0000-00000000ae02'
                        then payload ->> 'invite_url' like '%/login?next=/creator'
                        else payload ->> 'invite_url' ~ '/creator/[0-9a-f]{48}$' end
                   and payload ->> 'rights' like 'Your posts carry%' and payload ->> 'cap' = '24')
     from notifications where studio_id = :S and template_key = 'creator_invitation'));
select expect_num('3 tokens are stored hashed (none equals a link token)',
  (select count(*) from creator_invite_tokens t join notifications n
      on n.payload ->> 'invite_url' like '%' || t.token_sha256 where n.studio_id = :S), 0);
select expect_true('3 inviting again without re-send is skipped as already invited',
  (select x ->> 'sent' = '0' and x -> 'skipped' -> 0 ->> 'reason' = 'already invited'
     from (select t134_as(:OWN, format('select creator_invite(%L::uuid[], false)', (select array[cara] from t134_ids))) x) y));
select expect_true('3 re-send sends one',
  (select x ->> 'sent' = '1' from (select t134_as(:OWN, format('select creator_invite(%L::uuid[], true)', (select array[cara] from t134_ids))) x) y));
select expect_true('3 re-send: a new email and link, no second tryout',
  (select count(*) = 1 from memberships ms join creator_campaigns c on c.tryout_plan_id = ms.plan_id
        where ms.member_id = (select member_id from creator_applicants where id = (select cara from t134_ids)))
  and (select invite_count = 2 from creator_applicants where id = (select cara from t134_ids))
  and (select count(*) = 2 from creator_invite_tokens where applicant_id = (select cara from t134_ids))
  and (select count(*) = 4 from notifications where studio_id = :S and template_key = 'creator_invitation'));
select expect_true('3 re-send to someone never invited is skipped',
  (select x -> 'skipped' -> 0 ->> 'reason' = 'not invited yet'
     from (select t134_as(:OWN, format('select creator_invite(%L::uuid[], true)', (select array[eve] from t134_ids))) x) y));

-- Link Cara and Dev to their logins, as the auth callback does on sign-in.
update members set user_id = :CARA where lower(email) = 'cara@creator.example' and studio_id = :S;
update members set user_id = :DEV where lower(email) = 'dev@creator.example' and studio_id = :S;

-- =============================================================================
-- 4. The Creator session switch
-- =============================================================================
select expect_text('4 a desk user cannot switch it on',
  t134_as(:DESK, format('select set_creator_session(%L, %L)', :A1, (select id from t134_c))) ->> 'err', 'PT403');
select expect_text('4 a class with a booking is refused',
  t134_as(:OWN, format('select set_creator_session(%L, %L)', :BK, (select id from t134_c))) ->> 'msg',
  'This class has bookings. A creator session must start empty.');
select expect_true('4 six empty classes become creator sessions (one call each)',
  (select bool_and((t134_as(:OWN, format('select set_creator_session(%L, %L)', o, (select id from t134_c))) ->> 'ok')::boolean)
     from unnest(array[:A1, :A2, :A3, :B1, :B2, :C1]::uuid[]) o));
select expect_true('4 they are hidden and tagged',
  (select bool_and(hidden_from_members and creator_campaign_id = (select id from t134_c))
     from class_occurrences where id in (:A1, :A2, :A3, :B1, :B2, :C1)));
-- Time passes: A1, A2 and A3 are now five, ten and fifteen minutes away.
update class_occurrences set starts_at = now() + interval '5 minutes', ends_at = now() + interval '9 minutes' where id = :A1;
update class_occurrences set starts_at = now() + interval '10 minutes', ends_at = now() + interval '14 minutes' where id = :A2;
update class_occurrences set starts_at = now() + interval '15 minutes', ends_at = now() + interval '19 minutes' where id = :A3;
select expect_text('4 a creator session cannot be made visible to members',
  t134_as(:OWN, format('select set_occurrence_visibility(%L, true)', :A3)) ->> 'err', 'PT409');
select expect_true('4 the popup state names the campaign',
  (t134_as(:OWN, format('select creator_session_state(%L)', :A1)) ->> 'creator_campaign_id') = (select id::text from t134_c));
select expect_true('4 and is empty for a desk user',
  t134_as(:DESK, format('select creator_session_state(%L)', :A1)) = 'null'::jsonb
  or t134_as(:DESK, format('select creator_session_state(%L)', :A1)) is null);

-- =============================================================================
-- 5. Members and guests
-- =============================================================================
select expect_text('5 a member with Unlimited cannot book a creator session',
  t134_book(:MIA, :A1, 'c1340000-0000-0000-0000-00000000ae01') ->> 'failure_reason', 'creator_only');
select expect_true('5 the public schedule and embed show the ordinary class, not the creator sessions',
  (select s::text like '%c1340000-0000-0000-0000-0000000c0010%'
          and s::text not like '%c1340000-0000-0000-0000-0000000c00a1%'
          and s::text not like '%c1340000-0000-0000-0000-0000000c00b1%'
     from (select t134_anon('select public_schedule(''c134-s'', 60)') s) x));
select expect_true('5 the member Book list does not carry a creator session',
  (select j::text like '%c1340000-0000-0000-0000-0000000c0010%' and j::text not like '%c1340000-0000-0000-0000-0000000c00a1%'
     from (select t134_as(:MIA, format('select member_book_list(%L, %L, now(), now() + interval ''70 days'', now(), now() + interval ''7 days'', current_date, current_date + 6)',
             :S, 'c1340000-0000-0000-0000-00000000ae01')) j) x));
select expect_true('5 the class sheet does not open it for a member',
  coalesce((t134_as(:MIA, format('select member_class_sheet(%L)', :A1)))::text, '') not like '%"bookable": true%');

-- =============================================================================
-- 6. A creator books only their campaign's sessions, and only once
-- =============================================================================
create temp table t134_mem as
select (select id from members where lower(email) = 'cara@creator.example' and studio_id = :S) cara,
       (select id from members where lower(email) = 'dev@creator.example' and studio_id = :S) dev;
grant select on t134_mem to authenticated;

select expect_text('6 Cara (a lead) books A1 with her tryout',
  t134_book(:CARA, :A1, (select cara from t134_mem)) ->> 'status', 'booked');
select expect_true('6 paid by the tryout credit, which is now spent',
  (select b.payment_source = 'class_pack' and b.membership_id = a.tryout_membership_id and ms.credits_remaining = 0
     from bookings b join creator_applicants a on a.member_id = b.member_id
     join memberships ms on ms.id = a.tryout_membership_id
    where b.occurrence_id = :A1 and a.id = (select cara from t134_ids)));
-- Decision 134 (a): a creator session is flex, so one booking under its
-- minimum of 2 gets the creator waiting email, not the plain confirmation.
select expect_true('6 the creator waiting email is queued for her',
  exists (select 1 from notifications where member_id = (select cara from t134_mem) and template_key = 'creator_session_pending')
  and not exists (select 1 from notifications where member_id = (select cara from t134_mem) and template_key = 'booking_confirmed'));
select expect_text('6 a second creator session is refused: one free class',
  t134_book(:CARA, :B1, (select cara from t134_mem)) ->> 'failure_reason', 'creator_only');
select expect_true('6 her tryout never pays for an ordinary class',
  coalesce(t134_book(:CARA, :ORD, (select cara from t134_mem)) ->> 'payment_source', '') <> 'class_pack');
select expect_text('6 Bea books with her tryout, not her Unlimited',
  t134_book(:BEA, :B1, 'c1340000-0000-0000-0000-00000000ae02') ->> 'payment_source', 'class_pack');
select expect_true('6 and the membership used is the tryout',
  (select b.membership_id = a.tryout_membership_id from bookings b join creator_applicants a on a.member_id = b.member_id
    where b.occurrence_id = :B1 and a.id = (select bea from t134_ids)));

-- A second campaign's session is closed to this campaign's tryout.
create temp table t134_c2 as
select (t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Second"}')) ->> 'id')::uuid as id;
grant select on t134_c2 to authenticated;
select expect_true('6 a class becomes the second campaign''s session',
  (t134_as(:OWN, format('select set_creator_session(%L, %L)', :A3, (select id from t134_c2))) ->> 'ok')::boolean);
select expect_text('6 Dev cannot book another campaign''s session with his tryout',
  t134_book(:DEV, :A3, (select dev from t134_mem)) ->> 'failure_reason', 'creator_only');

-- =============================================================================
-- 7. Monthly rounds
-- =============================================================================
select expect_text('7 the month after next is not open yet',
  t134_book(:DEV, :C1, (select dev from t134_mem)) ->> 'failure_reason', 'creator_month_not_open');
select expect_text('7 a cap of 0 is refused',
  t134_as(:OWN, format('select creator_round_set_cap(%L, %L, 0)', (select id from t134_c), (select a from t134_m))) ->> 'err', 'PT400');
select expect_text('7 the month after next cannot be edited',
  t134_as(:OWN, format('select creator_round_set_cap(%L, %L, 5)', (select id from t134_c), (select c from t134_m))) ->> 'err', 'PT400');
select expect_true('7 this month''s cap set to 1',
  (t134_as(:OWN, format('select creator_round_set_cap(%L, %L, 1)', (select id from t134_c), (select a from t134_m))) ->> 'ok')::boolean);
select expect_text('7 this month is full for Dev',
  t134_book(:DEV, :A2, (select dev from t134_mem)) ->> 'failure_reason', 'creator_round_full');
select expect_true('7 the creator page shows this month full and next month open',
  (select (r -> 0 ->> 'taken')::int = 1 and (r -> 0 ->> 'cap')::int = 1
          and (r -> 1 ->> 'month')::date = (select b from t134_m) and (r -> 1 ->> 'taken')::int = 1
          and (r -> 1 ->> 'cap')::int = 24
          and (r -> 1 ->> 'opens_on')::date = (select a from t134_m)
     from (select t134_as(:DEV, format('select creator_home(%L)', :S)) -> 'campaigns' -> 0 -> 'rounds' r) x));
select expect_text('7 next month is bookable now, under its own cap',
  t134_book(:DEV, :B2, (select dev from t134_mem)) ->> 'status', 'booked');
select expect_true('7 the next month cap counts separately (2 of 24)',
  (select creator_round_taken_run((select id from t134_c), (select b from t134_m)) = 2));
select expect_text('7 a cap below taken is refused with a sentence',
  t134_as(:OWN, format('select creator_round_set_cap(%L, %L, 1)', (select id from t134_c), (select b from t134_m))) ->> 'err', 'PT409');
-- A late cancel releases its seat in the round (then put back for section 8).
update bookings set status = 'late_cancelled' where occurrence_id = :B1 and member_id = 'c1340000-0000-0000-0000-00000000ae02';
select expect_num('7 a late cancel frees its seat in the round',
  creator_round_taken_run((select id from t134_c), (select b from t134_m)), 1);
update bookings set status = 'booked' where occurrence_id = :B1 and member_id = 'c1340000-0000-0000-0000-00000000ae02';

-- =============================================================================
-- 8. Derived statuses, the roster, the funnel, round dates
-- =============================================================================
select expect_true('8 Cara is checked in from the roster',
  (t134_as(:OWN, format('select record_check_in(%L, ''staff'')',
     (select id from bookings where occurrence_id = :A1 and member_id = (select cara from t134_mem)))) ->> 'ok')::boolean);
update bookings set status = 'no_show' where occurrence_id = :B1 and member_id = 'c1340000-0000-0000-0000-00000000ae02';
create temp table t134_rowsout as
select x from (select t134_as(:OWN, format('select creator_applicant_rows(%L)', (select id from t134_c))) j) y,
       jsonb_array_elements(y.j) x;
select expect_text('8 Cara: attended', (select x ->> 'status' from t134_rowsout where x ->> 'name' = 'Cara New'), 'attended');
select expect_true('8 her posting deadline is seven days after the class',
  (select (x ->> 'posting_due')::date = ((select starts_at from class_occurrences where id = :A1) at time zone 'Asia/Manila')::date + 7
     from t134_rowsout where x ->> 'name' = 'Cara New'));
select expect_text('8 Bea: no_show', (select x ->> 'status' from t134_rowsout where x ->> 'name' = 'Bea Already'), 'no_show');
select expect_text('8 Dev: booked', (select x ->> 'status' from t134_rowsout where x ->> 'name' = 'Dev New'), 'booked');
-- Decision 134 (b): never invited reads imported (was applied).
select expect_text('8 Eve: imported', (select x ->> 'status' from t134_rowsout where x ->> 'name' = 'Eve New'), 'imported');
select expect_true('8 Dev''s round is next month', (select (x ->> 'round')::date = (select b from t134_m) from t134_rowsout where x ->> 'name' = 'Dev New'));
select expect_true('8 review flags show in the table',
  (select bool_and((x ->> 'needs_review')::boolean) from t134_rowsout where x ->> 'name' in ('Flag Reel', 'Bad Email', 'No Handle')));
create temp table t134_ov as select t134_as(:OWN, format('select creator_campaign_overview(%L)', (select id from t134_c))) o;
select expect_true('8 the funnel: 8 applied, 3 invited, 1 booked this round, 1 attended, 0 submitted, 0 scored',
  (select (o -> 'funnel') - 'by_status' = '{"applied":8,"invited":3,"booked_this_round":1,"attended":1,"submitted":0,"insights_in":0,"scored":0,"winners_this_round":0}'::jsonb from t134_ov));
select expect_true('8 the round: this month, cap 1, 1 taken, selection on the 5th of next month',
  (select (o -> 'round' ->> 'month')::date = (select a from t134_m) and (o -> 'round' ->> 'cap')::int = 1
          and (o -> 'round' ->> 'taken')::int = 1
          and (o -> 'round' ->> 'selection_date')::date = (select b + 4 from t134_m) from t134_ov));

-- =============================================================================
-- 9. Eligibility
-- =============================================================================
-- Decision 134 (c): only Confirm winners sets winner (creator_winners_test.sql);
-- creator_set_decision refuses it. Cara is stored as a winner the way it does.
select expect_text('9 creator_set_decision refuses winner (Decision 134 (c))',
  t134_as(:OWN, format('select creator_set_decision(%L::uuid[], ''winner'', %L)', (select array[cara] from t134_ids), (select a from t134_m))) ->> 'err', 'PT409');
update creator_applicants set decision = 'winner', decision_round = (select a from t134_m), decision_at = now()
 where id = (select cara from t134_ids);
select expect_true('9 Cara is this month''s winner',
  (select decision = 'winner' from creator_applicants where id = (select cara from t134_ids)));
select expect_true('9 a winner is not eligible again',
  not creator_eligible_run((select cara from t134_ids)));
-- Cara applies to the second campaign: still not eligible there.
insert into creator_applicants (studio_id, campaign_id, member_id, name, email, instagram_handle)
values (:S, (select id from t134_c2), (select cara from t134_mem), 'Cara New', 'cara@creator.example', '@cara');
select expect_true('9 nor in another campaign',
  not creator_eligible_run((select id from creator_applicants where campaign_id = (select id from t134_c2) and name = 'Cara New')));
select expect_true('9 so an invite there skips her',
  (select x -> 'skipped' -> 0 ->> 'reason' = 'not eligible'
     from (select t134_as(:OWN, format('select creator_invite(%L::uuid[], false)',
             (select array[id] from creator_applicants where campaign_id = (select id from t134_c2) and name = 'Cara New'))) x) y));
select expect_true('9 Eve, with no seat, carries over: still eligible', creator_eligible_run((select eve from t134_ids)));
select expect_true('9 Dev, booked but not picked, stays eligible', creator_eligible_run((select dev from t134_ids)));
select expect_true('9 Gia is marked not selected',
  (t134_as(:OWN, format('select creator_set_decision(%L::uuid[], ''not_selected'', null)', (select array[gia] from t134_ids))) ->> 'ok')::boolean);
select expect_true('9 and is not eligible', not creator_eligible_run((select gia from t134_ids)));
select expect_text('9 an override needs a reason',
  t134_as(:OWN, format('select creator_applicant_update(%L, %L)', (select gia from t134_ids), '{"eligibility_override":true}')) ->> 'err', 'PT400');
select expect_true('9 an override on, with a reason',
  (t134_as(:OWN, format('select creator_applicant_update(%L, %L)', (select gia from t134_ids),
     '{"eligibility_override":true,"eligibility_reason":"Asked to try again"}')) ->> 'ok')::boolean);
select expect_true('9 makes Gia eligible', creator_eligible_run((select gia from t134_ids)));
select expect_true('9 an override off on Eve',
  (t134_as(:OWN, format('select creator_applicant_update(%L, %L)', (select eve from t134_ids),
     '{"eligibility_override":false,"eligibility_reason":"Not a fit"}')) ->> 'ok')::boolean);
select expect_true('9 makes her ineligible', not creator_eligible_run((select eve from t134_ids)));
select expect_true('9 clearing the override',
  (t134_as(:OWN, format('select creator_applicant_update(%L, %L)', (select eve from t134_ids), '{"eligibility_override":null}')) ->> 'ok')::boolean);
select expect_true('9 returns her to eligible', creator_eligible_run((select eve from t134_ids)));
-- Withdraw ends an unused tryout. Invite Eve, then withdraw her.
select expect_text('9 Eve is invited',
  t134_as(:OWN, format('select creator_invite(%L::uuid[], false)', (select array[eve] from t134_ids))) ->> 'sent', '1');
select expect_true('9 then withdrawn',
  (t134_as(:OWN, format('select creator_set_decision(%L::uuid[], ''withdrawn'', null)', (select array[eve] from t134_ids))) ->> 'ok')::boolean);
select expect_true('9 withdrawing ends her unused tryout',
  (select ms.status = 'cancelled' from memberships ms join creator_applicants a on a.tryout_membership_id = ms.id
        where a.id = (select eve from t134_ids)));
select expect_true('9 a staff edit is saved',
  (t134_as(:OWN, format('select creator_applicant_update(%L, %L)', (select flag from t134_ids),
     '{"instagram_handle":"flag.real","needs_review":false,"follower_count":4200}')) ->> 'ok')::boolean);
select expect_true('9 it sets followers and the handle and clears the review flag',
  (select instagram_handle = '@flag.real' and not needs_review and review_reason is null and follower_count = 4200
         from creator_applicants where id = (select flag from t134_ids)));

-- =============================================================================
-- 10. Paused, closed, switching back
-- =============================================================================
select expect_true('10 paused',
  (t134_as(:OWN, format('select creator_campaign_set_status(%L, ''paused'')', (select id from t134_c))) ->> 'ok')::boolean);
select expect_true('10 a paused campaign takes no invites',
  (select x -> 'skipped' -> 0 ->> 'reason' = 'campaign not open'
     from (select t134_as(:OWN, format('select creator_invite(%L::uuid[], false)', (select array[flag] from t134_ids))) x) y));
select expect_text('10 nor bookings',
  t134_book(:DEV, :A2, (select dev from t134_mem)) ->> 'failure_reason', 'creator_campaign_closed');
select expect_true('10 back to open', (t134_as(:OWN, format('select creator_campaign_set_status(%L, ''open'')', (select id from t134_c))) ->> 'ok')::boolean);
select expect_text('10 switching back is refused while creators are booked',
  t134_as(:OWN, format('select set_creator_session(%L, null)', :B1)) ->> 'err', 'PT409');
select expect_true('10 an empty creator session switches back',
  (t134_as(:OWN, format('select set_creator_session(%L, null)', :C1)) ->> 'ok')::boolean);
select expect_true('10 and is visible again',
  (select not hidden_from_members and creator_campaign_id is null from class_occurrences where id = :C1));
select expect_text('10 closing the second campaign (no tryouts granted) ends none',
  t134_as(:OWN, format('select creator_campaign_set_status(%L, ''closed'')', (select id from t134_c2))) ->> 'tryouts_ended', '0');

-- =============================================================================
-- 11. The creator's own functions
-- =============================================================================
create temp table t134_tok as
select substring(payload ->> 'invite_url' from '/creator/([0-9a-f]+)$') tok
  from notifications where template_key = 'creator_invitation'
   and member_id = (select dev from t134_mem) order by created_at limit 1;
grant select on t134_tok to authenticated;
select expect_true('11 Dev claims his link',
  (t134_as(:DEV, format('select creator_claim(%L)', (select tok from t134_tok))) ->> 'ok')::boolean);
select expect_text('11 another login cannot use it',
  t134_as(:MIA, format('select creator_claim(%L)', (select tok from t134_tok))) ->> 'reason', 'other_email');
select expect_text('11 an unknown token is refused',
  t134_as(:DEV, 'select creator_claim(''deadbeef'')') ->> 'reason', 'unknown');
select expect_text('11 anon cannot call it',
  t134_anon(format('select creator_claim(%L)', (select tok from t134_tok))) ->> 'err', '42501');
select expect_true('11 Dev''s home: his campaign, his booking, no credits left',
  (select h -> 'campaigns' -> 0 ->> 'campaign_name' = 'Creator Collab 2026'
          and h -> 'campaigns' -> 0 -> 'booking' ->> 'occurrence_id' = 'c1340000-0000-0000-0000-0000000c00b2'
          and (h -> 'campaigns' -> 0 ->> 'credits_left')::int = 0
          and jsonb_array_length(h -> 'campaigns' -> 0 -> 'sessions') >= 3
     from (select t134_as(:DEV, format('select creator_home(%L)', :S)) h) x));
select expect_num('11 a member who is not a creator sees no campaign',
  jsonb_array_length(t134_as(:MIA, format('select creator_home(%L)', :S)) -> 'campaigns'), 0);
select expect_true('11 Dev sets his follower count',
  (t134_as(:DEV, format('select creator_set_followers(%L, 1500)', (select dev from t134_ids))) ->> 'ok')::boolean);
select expect_true('11 and it is stored',
  (select follower_count = 1500 from creator_applicants where id = (select dev from t134_ids)));
select expect_text('11 but not Bea''s',
  t134_as(:DEV, format('select creator_set_followers(%L, 9)', (select bea from t134_ids))) ->> 'err', 'PT403');
select expect_text('11 tokens are not readable by a signed-in user',
  t134_as(:DEV, 'select to_jsonb(count(*)) from creator_invite_tokens') ->> 'err', '42501');
select expect_num('11 a creator cannot read the applicant table directly',
  (t134_as(:DEV, 'select to_jsonb(count(*)) from creator_applicants'))::text::bigint, 0);

select expect_text('11 closing the campaign ends the three live tryouts today',
  t134_as(:OWN, format('select creator_campaign_set_status(%L, ''closed'')', (select id from t134_c))) ->> 'tryouts_ended', '3');
select expect_true('11 their expiry is today',
  (select bool_and(ms.expires_on = studio_today(:S)) from memberships ms
    where ms.plan_id = (select tryout_plan_id from creator_campaigns where id = (select id from t134_c)) and ms.status = 'active'));
select expect_text('11 a closed campaign''s link no longer works',
  t134_as(:DEV, format('select creator_claim(%L)', (select tok from t134_tok))) ->> 'reason', 'closed');
select expect_num('11 and the creator page no longer shows it',
  jsonb_array_length(t134_as(:DEV, format('select creator_home(%L)', :S)) -> 'campaigns'), 0);

-- =============================================================================
-- 12. Grants
-- =============================================================================
select expect_num('12 the anon surface is exactly sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134\_%' and p.proname <> 'call_jsonb'), 16);
select expect_num('12 no creator function is anon',
  (select count(*) from pg_proc p where p.proname like '%creator%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_true('12 the internals are closed to signed-in users',
  not has_function_privilege('authenticated', 'creator_round_taken_run(uuid, date)', 'execute')
  and not has_function_privilege('authenticated', 'creator_eligible_run(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'creator_campaign_validate_run(uuid, jsonb)', 'execute'));

-- =============================================================================
-- 13. Decision 134 (i): a review note never blocks an invite
-- =============================================================================
create temp table t134i_c as
select (t134_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Third"}')) ->> 'id')::uuid as id;
grant select on t134i_c to authenticated;
select expect_true('13 three flagged rows imported to the third campaign',
  (select x ->> 'added' = '3' and x ->> 'needs_review' = '3'
     from (select t134_as(:OWN, format('select creator_import(%L, %L)', (select id from t134i_c), '[
  {"name":"Tia Tok","email":"tia@creator.example","instagram_handle":null,"instagram_raw":"https://www.tiktok.com/@tiatok","sample_link":"https://vt.tiktok.com/ZSp78UXcC/","needs_review":true,"review_reason":"Not an Instagram profile link"},
  {"name":"Rey Reel","email":"rey@creator.example","instagram_handle":"@rey","instagram_raw":"https://www.instagram.com/reel/DdsSgqeyHcT/?evlk=x","needs_review":true,"review_reason":"A reel or post link, not a profile"},
  {"name":"Nia Bad","email":"nia-at-example","instagram_handle":"@nia","instagram_raw":"@nia","needs_review":true,"review_reason":"Invalid email"}
]')) x) y));
create temp table t134i_ids as
select (select id from creator_applicants where campaign_id = (select id from t134i_c) and name = 'Tia Tok') tia,
       (select id from creator_applicants where campaign_id = (select id from t134i_c) and name = 'Rey Reel') rey,
       (select id from creator_applicants where campaign_id = (select id from t134i_c) and name = 'Nia Bad') nia;
grant select on t134i_ids to authenticated;
create temp table t134i_inv as
select t134_as(:OWN, format('select creator_invite(%L::uuid[], false)', (select array[tia, rey, nia] from t134i_ids))) x;
select expect_text('13 the TikTok-link row and the reel-link row are invited, the bad email is not',
  (select x ->> 'sent' from t134i_inv), '2');
select expect_true('13 the TikTok-link row is invited (needs review is informational)',
  (select invited_at is not null and needs_review from creator_applicants where id = (select tia from t134i_ids)));
select expect_true('13 the reel-link row is invited',
  (select invited_at is not null and needs_review from creator_applicants where id = (select rey from t134i_ids)));
select expect_true('13 the bad email is refused with its reason, as today',
  (select jsonb_array_length(x -> 'skipped') = 1 and x -> 'skipped' -> 0 ->> 'reason' = 'no valid email'
          and x -> 'skipped' -> 0 ->> 'name' = 'Nia Bad' from t134i_inv));
select expect_true('13 nobody is skipped for a review note any more',
  (select not exists (select 1 from jsonb_array_elements(x -> 'skipped') s where s ->> 'reason' = 'needs review') from t134i_inv));
select expect_text('13 the note stays on the row until staff edit it',
  (select review_reason from creator_applicants where id = (select tia from t134i_ids)), 'Not an Instagram profile link');
select expect_true('13 the bad-email row is not invited',
  (select invited_at is null from creator_applicants where id = (select nia from t134i_ids)));
