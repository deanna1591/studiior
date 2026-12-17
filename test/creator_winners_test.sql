-- =============================================================================
-- Step 32: Decision 134 (c), scoring, winners, the prize, the per-visit Reel,
-- and staying in the running.
-- UUID space c134c000, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
-- Rounds are relative to today in studio time, with selection day 1, so the
-- suite holds on any date: R (two months ago, open to confirm), R1 (last
-- month, closed beforehand, so the next open round skips it) and R2 (this
-- month, the next open round; its selection day is still to come).
--   0. The prize plan at campaign save, kept in step; existing grants keep theirs.
--   1. Scoring: 1 to 5 and a note, re-scoring replaces, the creator must be in
--      the round, managers only (desk, an outsider), never visible to creators.
--   2. The leaderboard: lists, the order (not scored first, then score,
--      reach, views, earliest post), the reasons, PT403 for desk.
--   3. Confirming: each refusal (before the selection day, over the cap, no
--      insights, not eligible, not in the round, a closed round, desk), then
--      the confirm: winners with the prize (credits, end date), everyone else
--      carried to the next OPEN round with the lock and selection date
--      following, a creator in a closed round rolled forward, the emails only
--      to eligible creators, the promo line, the round closed, one audit row.
--   4. After: never eligible again, creator_set_decision refuses winner and
--      leaves a winner's decision alone, scoring a closed round refused, the
--      carried-over creator scored again in the new round.
--   5. The prize: books an ordinary class (as a lead), never a creator
--      session; each attended visit makes one Reel row; the statuses; the
--      creator's link (own, Instagram rule); used up with the last Reel still
--      due; prize_ended; expiry.
--   6. Reminders for a visit's Reel: two days before and on the due day,
--      once each, never after the link is in.
--   7. Withdraw prize: a note, managers only, the membership ended without
--      membership_ended, the email, the audit row, once.
--   8. RLS on the two tables; creator-only unchanged; the emails render with
--      no placeholder left; anon is sixteen.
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
create or replace function t134c_as(uid text, sql text) returns jsonb language plpgsql as $$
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
create or replace function t134c_at(p text) returns timestamptz language sql as $$
  select p::timestamp at time zone 'Asia/Manila' $$;

\set S '''c134c000-0000-0000-0000-000000000001'''
\set OWN '''c134c000-0000-0000-0000-0000000000a1'''
\set DESK '''c134c000-0000-0000-0000-0000000000a2'''
\set OUT '''c134c000-0000-0000-0000-0000000000a3'''
\set U1 '''c134c000-0000-0000-0000-0000000000e1'''
\set U2 '''c134c000-0000-0000-0000-0000000000e2'''
\set U3 '''c134c000-0000-0000-0000-0000000000e3'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134c000-0000-0000-0000-0000000000a1', 'c134c-own@example.com', now()),
  ('c134c000-0000-0000-0000-0000000000a2', 'c134c-desk@example.com', now()),
  ('c134c000-0000-0000-0000-0000000000a3', 'c134c-out@example.com', now()),
  ('c134c000-0000-0000-0000-0000000000e1', 'c134c-ana@creator.example', now()),
  ('c134c000-0000-0000-0000-0000000000e2', 'c134c-bea@creator.example', now()),
  ('c134c000-0000-0000-0000-0000000000e3', 'c134c-cy@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134c000%';
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Creator Winners Studio', 'c134c-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes) values
  (:S, false, '12h', 30, 0);
insert into locations (id, studio_id, name, is_primary) values
  ('c134c000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134c000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134c-own@example.com', 'owner', 'active'),
  ('c134c000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134c-desk@example.com', 'front_desk', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134c000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
insert into promo_codes (id, studio_id, code, discount_type, discount_value, status) values
  ('c134c000-0000-0000-0000-00000000d001', :S, 'THANKS20', 'percent', 20, 'active');

-- The rounds, relative to today in studio time.
create temp table t134c_r as
select (date_trunc('month', studio_today(:S)::timestamp) - interval '2 months')::date as r,
       (date_trunc('month', studio_today(:S)::timestamp) - interval '1 month')::date as r1,
       date_trunc('month', studio_today(:S)::timestamp)::date as r2,
       studio_today(:S) as today;
grant select on t134c_r to authenticated;

-- =============================================================================
-- 0. The prize plan
-- =============================================================================
create temp table t134c_c as
select (t134c_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
          '{"name":"Collab","deliverables":["reel"],"posting_days":7,"insights_days":7,"selection_day":1,"winners_per_round":2,"prize_classes":3,"prize_validity_days":30}')) ->> 'id')::uuid as id;
grant select on t134c_c to authenticated;
select expect_true('0 a new campaign has its prize plan',
  (select prize_plan_id is not null from creator_campaigns where id = (select id from t134c_c)));
select expect_true('0 the prize plan: hidden, ₱0, prize_classes credits, prize + campaign restriction, not a conversion',
  (select mp.visibility = 'hidden' and mp.price_cents = 0 and mp.credits = 3 and mp.type = 'class_pack'
          and mp.restrictions ->> 'prize' = 'true' and mp.restrictions ->> 'creator_campaign_id' = c.id::text
          and not mp.counts_for_conversion and mp.validity_days is null
     from creator_campaigns c join membership_plans mp on mp.id = c.prize_plan_id where c.id = (select id from t134c_c)));
select expect_true('0 the tryout and the prize are two plans',
  (select tryout_plan_id <> prize_plan_id from creator_campaigns where id = (select id from t134c_c)));

create or replace function t134c_session(p_id text, p_at timestamptz, p_creator boolean default true) returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at,
                                 capacity, status, staffing, name, creator_campaign_id, hidden_from_members)
  values (p_id::uuid, 'c134c000-0000-0000-0000-000000000001', 'c134c000-0000-0000-0000-00000000000a',
          'c134c000-0000-0000-0000-00000000cc01', p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned',
          case when p_creator then 'Creator session' else 'Reformer Flow' end,
          case when p_creator then (select id from t134c_c) end, p_creator);
  return p_id::uuid;
end $$;
create or replace function t134c_mem(p_app uuid) returns uuid language sql as $$
  select member_id from creator_applicants where id = p_app $$;
create or replace function t134c_attend(p_book text, p_occ uuid, p_app uuid) returns void language plpgsql as $$
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (p_book::uuid, 'c134c000-0000-0000-0000-000000000001', p_occ, t134c_mem(p_app), 'attended', 'comp', now());
end $$;
create or replace function t134c_ins(p_app uuid, p_reach int, p_views int, p_post timestamptz) returns void language plpgsql as $$
begin
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, first_submitted_at)
  values ('c134c000-0000-0000-0000-000000000001', (select id from t134c_c), p_app, 'post',
          'https://www.instagram.com/reel/' || left(p_app::text, 4) || '/', p_post);
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reach, views, first_submitted_at)
  values ('c134c000-0000-0000-0000-000000000001', (select id from t134c_c), p_app, 'insights', p_reach, p_views, p_post + interval '1 day');
end $$;

insert into creator_applicants (id, studio_id, campaign_id, name, email, instagram_handle)
select v.id::uuid, :S, (select id from t134c_c), v.n, v.e, v.h
  from (values ('c134c000-0000-0000-0000-0000000f0001', 'Ana', 'c134c-ana@creator.example', '@ana'),
               ('c134c000-0000-0000-0000-0000000f0002', 'Bea', 'c134c-bea@creator.example', '@bea'),
               ('c134c000-0000-0000-0000-0000000f0003', 'Cy',  'c134c-cy@creator.example', '@cy'),
               ('c134c000-0000-0000-0000-0000000f0004', 'Dee', 'c134c-dee@creator.example', '@dee'),
               ('c134c000-0000-0000-0000-0000000f0005', 'Eve', 'c134c-eve@creator.example', '@eve'),
               ('c134c000-0000-0000-0000-0000000f0006', 'Una', 'c134c-una@creator.example', '@una'),
               ('c134c000-0000-0000-0000-0000000f0007', 'Fay', 'c134c-fay@creator.example', '@fay'),
               ('c134c000-0000-0000-0000-0000000f0008', 'Gus', 'c134c-gus@creator.example', '@gus')) v(id, n, e, h);
\set ANA '''c134c000-0000-0000-0000-0000000f0001'''
\set BEA '''c134c000-0000-0000-0000-0000000f0002'''
\set CY '''c134c000-0000-0000-0000-0000000f0003'''
\set DEE '''c134c000-0000-0000-0000-0000000f0004'''
\set EVE '''c134c000-0000-0000-0000-0000000f0005'''
\set UNA '''c134c000-0000-0000-0000-0000000f0006'''
\set FAY '''c134c000-0000-0000-0000-0000000f0007'''
\set GUS '''c134c000-0000-0000-0000-0000000f0008'''
select expect_text('0 fixture: eight creators invited',
  (select x ->> 'sent' from (select t134c_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     array[:ANA, :BEA, :CY, :DEE, :EVE, :UNA, :FAY, :GUS]::uuid[])) x) y), '8');
update members set user_id = u.id
  from auth.users u where lower(members.email) = lower(u.email) and members.studio_id = :S and u.id in (:U1, :U2, :U3);

-- Sessions: R (day 10) for six of them, R1 (day 10) for Gus, R2 (now) for Fay.
select t134c_session('c134c000-0000-0000-0000-0000000c0001', ((select r from t134c_r) + 9 + time '10:00') at time zone 'Asia/Manila');
select t134c_session('c134c000-0000-0000-0000-0000000c0002', ((select r1 from t134c_r) + 9 + time '10:00') at time zone 'Asia/Manila');
select t134c_session('c134c000-0000-0000-0000-0000000c0003',
  greatest((((select r2 from t134c_r)) + time '00:01') at time zone 'Asia/Manila', now() - interval '1 hour'));
select t134c_attend('c134c000-0000-0000-0000-0000000b0001', 'c134c000-0000-0000-0000-0000000c0001', :ANA);
select t134c_attend('c134c000-0000-0000-0000-0000000b0002', 'c134c000-0000-0000-0000-0000000c0001', :BEA);
select t134c_attend('c134c000-0000-0000-0000-0000000b0003', 'c134c000-0000-0000-0000-0000000c0001', :CY);
select t134c_attend('c134c000-0000-0000-0000-0000000b0004', 'c134c000-0000-0000-0000-0000000c0001', :DEE);
select t134c_attend('c134c000-0000-0000-0000-0000000b0005', 'c134c000-0000-0000-0000-0000000c0001', :EVE);
select t134c_attend('c134c000-0000-0000-0000-0000000b0006', 'c134c000-0000-0000-0000-0000000c0001', :UNA);
select t134c_attend('c134c000-0000-0000-0000-0000000b0007', 'c134c000-0000-0000-0000-0000000c0003', :FAY);
select t134c_attend('c134c000-0000-0000-0000-0000000b0008', 'c134c000-0000-0000-0000-0000000c0002', :GUS);
-- Insights: Ana reach 500; Bea and Cy reach 900 (Bea 200 views, Cy 100); Una
-- reach 100; Eve reach 950 but marked not eligible. Dee posts, no insights.
select t134c_ins(:ANA, 500, 300, ((select r from t134c_r) + 11 + time '09:00') at time zone 'Asia/Manila');
select t134c_ins(:BEA, 900, 200, ((select r from t134c_r) + 12 + time '09:00') at time zone 'Asia/Manila');
select t134c_ins(:CY,  900, 100, ((select r from t134c_r) + 11 + time '09:00') at time zone 'Asia/Manila');
select t134c_ins(:UNA, 100,  50, ((select r from t134c_r) + 13 + time '09:00') at time zone 'Asia/Manila');
select t134c_ins(:EVE, 950, 999, ((select r from t134c_r) + 11 + time '09:00') at time zone 'Asia/Manila');
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, first_submitted_at)
values (:S, (select id from t134c_c), :DEE, 'post', 'https://www.instagram.com/reel/DEE/', now() - interval '20 days');
update creator_applicants set eligibility_override = false, eligibility_reason = 'Not a fit' where id = :EVE;
-- Decision 134 (p): the readings behind the rank. Bea and Cy tie on 120 points and
-- Cy posted first; Ana 50; Una 10; Dee has none.
insert into creator_post_readings (studio_id, campaign_id, applicant_id, post_key, url, status, source, views, likes, comments, shares, reposts, read_at)
select d.studio_id, d.campaign_id, d.applicant_id, creator_post_key(d.reel_url), d.reel_url, 'ok', 'reader', v.views, v.likes, 0, 0, 0,
       d.first_submitted_at + interval '8 days'
  from creator_deliverables d
  join (values (:ANA::uuid, 0, 50), (:BEA::uuid, 2000, 100), (:CY::uuid, 0, 120), (:UNA::uuid, 0, 10)) v(id, views, likes) on v.id = d.applicant_id
 where d.kind = 'post';
-- R1 is closed already (an earlier confirm), so Gus rolls into R2.
insert into creator_rounds (campaign_id, studio_id, month, closed_at)
values ((select id from t134c_c), :S, (select r1 from t134c_r), now() - interval '10 days');
delete from notifications where studio_id = :S;

select expect_text('0 Ana is in R', (select creator_round_of_run(:ANA)::text), (select r::text from t134c_r));
select expect_text('0 Gus, whose round is closed, rolls forward to R2',
  (select creator_round_of_run(:GUS)::text), (select r2::text from t134c_r));

-- =============================================================================
-- 1. Scoring
-- =============================================================================
select expect_text('1 a desk cannot score',
  t134c_as(:DESK, format('select creator_score(%L, %L, 4, null)', :ANA, (select r from t134c_r))) ->> 'err', 'PT403');
select expect_text('1 nor a signed-in stranger',
  t134c_as(:OUT, format('select creator_score(%L, %L, 4, null)', :ANA, (select r from t134c_r))) ->> 'err', 'PT403');
select expect_text('1 a score is 1 to 5',
  t134c_as(:OWN, format('select creator_score(%L, %L, 6, null)', :ANA, (select r from t134c_r))) ->> 'err', 'PT400');
select expect_text('1 the creator must be in that round',
  t134c_as(:OWN, format('select creator_score(%L, %L, 4, null)', :FAY, (select r from t134c_r))) ->> 'err', 'PT409');
select expect_text('1 Ana scored 2 with a note',
  t134c_as(:OWN, format('select creator_score(%L, %L, 2, %L)', :ANA, (select r from t134c_r), 'Lovely light')) ->> 'score', '2');
select expect_text('1 re-scoring replaces the score and note',
  t134c_as(:OWN, format('select creator_score(%L, %L, 3, %L)', :ANA, (select r from t134c_r), 'Better on a second look')) ->> 'note',
  'Better on a second look');
select expect_num('1 one score row for Ana in R', (select count(*) from creator_scores where applicant_id = :ANA), 1);
select t134c_as(:OWN, format('select creator_score(%L, %L, 5, null)', :BEA, (select r from t134c_r)));
select t134c_as(:OWN, format('select creator_score(%L, %L, 5, null)', :CY, (select r from t134c_r)));
select expect_num('1 every score is audited', (select count(*) from audit_logs where studio_id = :S and action = 'creator.scored'), 4);
select expect_num('1 a creator never sees a score (RLS)',
  (t134c_as(:U1, 'select to_jsonb(count(*)) from creator_scores') #>> '{}')::bigint, 0);
select expect_num('1 the owner sees them', (t134c_as(:OWN, 'select to_jsonb(count(*)) from creator_scores') #>> '{}')::bigint, 3);

-- =============================================================================
-- 2. The leaderboard
-- =============================================================================
select expect_text('2 a desk cannot read the leaderboard',
  t134c_as(:DESK, format('select creator_leaderboard(%L, %L)', (select id from t134c_c), (select r from t134c_r))) ->> 'err', 'PT403');
create temp table t134c_lb as
select t134c_as(:OWN, format('select creator_leaderboard(%L, %L)', (select id from t134c_c), (select r from t134c_r))) as j;
select expect_text('2 eligible, in order: engagement points, a tie to the earlier post, then who has no reading (134 (p)); the scores change nothing',
  (select string_agg(x ->> 'name', ',' order by o) from t134c_lb, jsonb_array_elements(j -> 'rows') with ordinality t(x, o)
    where x ->> 'list' = 'eligible'), 'Cy,Bea,Ana,Una,Dee');
select expect_text('2 the top two are suggested once the round has locked',
  (select string_agg(x ->> 'name', ',' order by o) from t134c_lb, jsonb_array_elements(j -> 'rows') with ordinality t(x, o)
    where (x ->> 'suggested')::boolean), 'Cy,Bea');
select expect_text('2 not eligible yet: Eve (marked), with the reason; the Reel from Dee is in',
  (select string_agg((x ->> 'name') || ':' || coalesce(x ->> 'ineligible_reason', x ->> 'status'), ',' order by x ->> 'name')
     from t134c_lb, jsonb_array_elements(j -> 'rows') x where x ->> 'list' = 'not_eligible'),
  'Eve:Marked not eligible');
select expect_true('2 Fay and Gus are not in R',
  (select not exists (select 1 from t134c_lb, jsonb_array_elements(j -> 'rows') x where x ->> 'name' in ('Fay', 'Gus'))));
select expect_true('2 the round: confirmable, next open round R2, the rubric headings as text, the promo line null',
  (select (j -> 'round' ->> 'can_confirm')::boolean and (j -> 'round' ->> 'next_round')::date = (select r2 from t134c_r)
          and jsonb_array_length(j -> 'campaign' -> 'rubric') = 5 and j -> 'campaign' ->> 'rubric' like '%Content quality%'
          and j -> 'campaign' ->> 'not_selected_line' is null from t134c_lb));

-- =============================================================================
-- 3. Confirming
-- =============================================================================
select expect_text('3 a desk cannot confirm',
  t134c_as(:DESK, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r from t134c_r), array[:BEA]::uuid[])) ->> 'err', 'PT403');
select expect_text('3 not before the round''s selection day (R2 is chosen next month)',
  t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r2 from t134c_r), array[:FAY]::uuid[])) ->> 'err', 'PT409');
select expect_text('3 up to winners_per_round',
  t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r from t134c_r), array[:BEA, :CY, :ANA]::uuid[])) ->> 'err', 'PT400');
update creator_deliverables set reel_url = null where applicant_id = :DEE and kind = 'post';
select expect_text('3 not without a Reel link',
  t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r from t134c_r), array[:DEE]::uuid[])) ->> 'msg', 'Dee has not sent their Reel link yet.');
update creator_deliverables set reel_url = 'https://www.instagram.com/reel/DEE/' where applicant_id = :DEE and kind = 'post';
select expect_text('3 not someone marked not eligible',
  t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r from t134c_r), array[:EVE]::uuid[])) ->> 'msg', 'Eve is not eligible.');
select expect_text('3 not someone in another round',
  t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r from t134c_r), array[:FAY]::uuid[])) ->> 'err', 'PT409');
select expect_text('3 not into a closed round',
  t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r1 from t134c_r), array[:GUS]::uuid[])) ->> 'err', 'PT409');
select expect_true('3 nothing changed by the refusals',
  (select count(*) = 0 from creator_applicants where campaign_id = (select id from t134c_c) and (decision is not null or round_override is not null))
  and (select count(*) = 0 from notifications where studio_id = :S));
-- The promo line, then the confirm.
update creator_campaigns set not_selected_promo_id = 'c134c000-0000-0000-0000-00000000d001' where id = (select id from t134c_c);
create temp table t134c_cf as
select t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r from t134c_r), array[:BEA, :CY]::uuid[])) as j;
select expect_true('3 confirmed as suggested, no reason asked: 2 winners, 4 moved on (Ana, Dee, Eve, Una), 3 emailed',
  (select (j ->> 'winners')::int = 2 and (j ->> 'moved')::int = 4 and (j ->> 'emailed')::int = 3
          and (j ->> 'next_round')::date = (select r2 from t134c_r) from t134c_cf));
select expect_true('3 Bea and Cy are winners of R with a prize membership',
  (select count(*) = 2 from creator_applicants
    where id in (:BEA, :CY) and decision = 'winner' and decision_round = (select r from t134c_r) and prize_membership_id is not null));
select expect_true('3 the prize: prize_classes credits, complimentary, ending prize_validity_days after today',
  (select ms.credits_remaining = 3 and ms.complimentary and ms.status = 'active'
          and ms.expires_on = (select today from t134c_r) + 30
          and ms.plan_id = (select prize_plan_id from creator_campaigns where id = (select id from t134c_c))
     from creator_applicants a join memberships ms on ms.id = a.prize_membership_id where a.id = :BEA));
select expect_num('3 the credits arrive through the ledger',
  (select coalesce(sum(delta), 0) from credit_ledger l join creator_applicants a on a.prize_membership_id = l.membership_id where a.id = :BEA), 3);
select expect_true('3 everyone else moved to R2 (the next open round), carried from R, never not_selected',
  (select count(*) = 4 from creator_applicants
    where id in (:ANA, :DEE, :EVE, :UNA) and decision is null
      and round_override = (select r2 from t134c_r) and round_override_from = (select r from t134c_r)));
select expect_true('3 the lock and the selection date follow the new round',
  (select (p ->> 'round')::date = (select r2 from t134c_r)
          and (p ->> 'selection_date')::date = (select r2 from t134c_r) + interval '1 month'
          and (p ->> 'locked') = 'false' and (p ->> 'carried_from')::date = (select r from t134c_r)
          and p ->> 'status' = 'insights_in'
     from (select creator_progress_run(:ANA, now()) as p) x));
select expect_true('3 the round is closed, by the owner',
  (select closed_at is not null and closed_by = :OWN::uuid from creator_rounds
    where campaign_id = (select id from t134c_c) and month = (select r from t134c_r)));
select expect_num('3 one audit row', (select count(*) from audit_logs where studio_id = :S and action = 'creator.winners_confirmed'), 1);
select expect_text('3 creator_winner to each winner',
  (select string_agg(a.name, ',' order by a.name) from notifications n join creator_applicants a on a.member_id = n.member_id
    where n.studio_id = :S and n.template_key = 'creator_winner'), 'Bea,Cy');
select expect_text('3 creator_not_selected only to the eligible creators not picked (the Go amendment)',
  (select string_agg(a.name, ',' order by a.name) from notifications n join creator_applicants a on a.member_id = n.member_id
    where n.studio_id = :S and n.template_key = 'creator_not_selected'), 'Ana,Dee,Una');
select expect_true('3 the not-selected line: the code and what it gives',
  (select payload ->> 'not_selected_line' = E'As a thank you, here''s a code for you: THANKS20, for 20% off.\n\n'
          and payload ->> 'next_month' = to_char((select r2 from t134c_r), 'FMMonth')
          and payload ->> 'selection_day' = '1st'
     from notifications where studio_id = :S and template_key = 'creator_not_selected' and member_id = t134c_mem(:ANA)));
select expect_true('3 the winner email carries the prize',
  (select payload ->> 'prize_classes' = '3' and payload ->> 'prize_validity_days' = '30' and payload ->> 'book_url' like '%/book'
     from notifications where studio_id = :S and template_key = 'creator_winner' and member_id = t134c_mem(:BEA)));
select expect_text('3 a closed round cannot be confirmed again',
  t134c_as(:OWN, format('select creator_confirm_winners(%L, %L, %L::uuid[])', (select id from t134c_c), (select r from t134c_r), array[:ANA]::uuid[])) ->> 'msg',
  'The ' || to_char((select r from t134c_r), 'FMMonth') || ' round is closed.');

-- =============================================================================
-- 4. After the confirm
-- =============================================================================
select expect_true('4 a winner is never eligible again', not creator_eligible_run(:BEA));
select expect_true('4 a carried-over creator stays eligible', creator_eligible_run(:ANA));
select expect_text('4 creator_set_decision refuses winner',
  t134c_as(:OWN, format('select creator_set_decision(%L::uuid[], ''winner'', %L)', array[:ANA]::uuid[], (select r2 from t134c_r))) ->> 'err', 'PT409');
select expect_text('4 and leaves a winner''s decision alone',
  t134c_as(:OWN, format('select creator_set_decision(%L::uuid[], null, null)', array[:BEA]::uuid[])) ->> 'err', 'PT409');
select expect_text('4 scoring a closed round is refused',
  t134c_as(:OWN, format('select creator_score(%L, %L, 4, null)', :ANA, (select r from t134c_r))) ->> 'err', 'PT409');
select expect_text('4 Ana is scored again in R2',
  t134c_as(:OWN, format('select creator_score(%L, %L, 4, null)', :ANA, (select r2 from t134c_r))) ->> 'score', '4');
select expect_num('4 R''s score stays with R', (select count(*) from creator_scores where applicant_id = :ANA), 2);
create temp table t134c_lb2 as
select t134c_as(:OWN, format('select creator_leaderboard(%L, %L)', (select id from t134c_c), (select r2 from t134c_r))) as j;
select expect_text('4 R2: eligible Ana, Una and Dee, still ranked on their Reels; a score changes nothing',
  (select string_agg(x ->> 'name', ',' order by o) from t134c_lb2, jsonb_array_elements(j -> 'rows') with ordinality t(x, o)
    where x ->> 'list' = 'eligible'), 'Ana,Una,Dee');
select expect_text('4 R2 not eligible yet: Eve, Fay, Gus',
  (select string_agg(x ->> 'name', ',' order by x ->> 'name') from t134c_lb2, jsonb_array_elements(j -> 'rows') x
    where x ->> 'list' = 'not_eligible'), 'Eve,Fay,Gus');
select expect_text('4 R (closed) lists the winners and who moved on',
  (select string_agg((x ->> 'list') || ':' || (x ->> 'name'), ',' order by o)
     from (select t134c_as(:OWN, format('select creator_leaderboard(%L, %L)', (select id from t134c_c), (select r from t134c_r))) as j) y,
          jsonb_array_elements(j -> 'rows') with ordinality t(x, o)),
  'winner:Bea,winner:Cy,moved_on:Ana,moved_on:Dee,moved_on:Eve,moved_on:Una');
select expect_true('4 the overview lists the rounds and counts the scored',
  (select jsonb_array_length(o -> 'judging') >= 3
          and exists (select 1 from jsonb_array_elements(o -> 'judging') j
                       where (j ->> 'month')::date = (select r from t134c_r) and j ->> 'closed_at' is not null
                         and (j ->> 'winners')::int = 2)
          and (o -> 'funnel' ->> 'scored')::int = 3
     from (select t134c_as(:OWN, format('select creator_campaign_overview(%L)', (select id from t134c_c))) as o) x));

-- =============================================================================
-- 5. The prize and the per-visit Reel
-- =============================================================================
select expect_text('5 a winner with nothing booked yet', creator_status_run(:BEA), 'winner');
select t134c_session('c134c000-0000-0000-0000-0000000c0010', now() + interval '1 day', false);
select t134c_session('c134c000-0000-0000-0000-0000000c0011', now() + interval '2 days', false);
select t134c_session('c134c000-0000-0000-0000-0000000c0012', now() + interval '3 days', true);
create temp table t134c_bk as
select t134c_as(:U2, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))',
         'c134c000-0000-0000-0000-0000000c0010', t134c_mem(:BEA))) as j;
select expect_true('5 the prize books an ordinary class (Bea is a lead)',
  (select j ->> 'failure_reason' is null and j ->> 'booking_id' is not null from t134c_bk));
select expect_true('5 paid by the prize, one credit spent',
  (select b.membership_id = a.prize_membership_id and ms.credits_remaining = 2
     from bookings b join creator_applicants a on a.id = :BEA join memberships ms on ms.id = a.prize_membership_id
    where b.id = (select (j ->> 'booking_id')::uuid from t134c_bk)));
update memberships set credits_remaining = 1 where id = (select tryout_membership_id from creator_applicants where id = :BEA);
select expect_text('5 the prize never books a creator session',
  (select x ->> 'failure_reason' from (select to_jsonb(book_class('c134c000-0000-0000-0000-0000000c0012'::uuid, t134c_mem(:BEA), 'staff',
     null, null, (select prize_membership_id from creator_applicants where id = :BEA))) x) y), 'creator_only');
update memberships set credits_remaining = 0 where id = (select tryout_membership_id from creator_applicants where id = :BEA);
select expect_text('5 booked ahead, nothing attended: winner', creator_status_run(:BEA), 'winner');
update bookings set status = 'attended' where id = (select (j ->> 'booking_id')::uuid from t134c_bk);
select expect_num('5 an attended prize visit makes one Reel row', (select count(*) from creator_visit_reels where applicant_id = :BEA), 1);
select expect_true('5 due posting_days after the class day',
  (select v.due_on = v.class_day + 7 and v.class_day = ((now() + interval '1 day') at time zone 'Asia/Manila')::date
          and v.class_name = 'Reformer Flow'
     from creator_visit_reels v where applicant_id = :BEA));
select expect_num('5 a creator-session visit makes none',
  (select count(*) from creator_visit_reels v join bookings b on b.id = v.booking_id where b.payment_source = 'comp'), 0);
select expect_text('5 a Reel due', creator_status_run(:BEA), 'winner_reel_due');
select expect_text('5 overdue the day after its due day',
  creator_status_run(:BEA, (((select due_on from creator_visit_reels where applicant_id = :BEA) + 1 + time '09:00') at time zone 'Asia/Manila')),
  'winner_overdue');
update bookings set status = 'booked' where id = (select (j ->> 'booking_id')::uuid from t134c_bk);
select expect_num('5 attendance undone takes back a row with no link', (select count(*) from creator_visit_reels where applicant_id = :BEA), 0);
update bookings set status = 'attended' where id = (select (j ->> 'booking_id')::uuid from t134c_bk);
select expect_text('5 another creator cannot add Bea''s Reel',
  t134c_as(:U1, format('select creator_submit_visit_reel(%L, %L)', (select id from creator_visit_reels where applicant_id = :BEA),
     'https://www.instagram.com/reel/XYZ/')) ->> 'err', 'PT403');
select expect_text('5 the link rule (Decision 134 (n) as amended): an address is not a web link',
  t134c_as(:U2, format('select creator_submit_visit_reel(%L, %L)', (select id from creator_visit_reels where applicant_id = :BEA),
     'bea@example.com')) ->> 'reason', 'creator_bad_link');
select expect_text('5 134i the prize reel refuses with the post step''s sentence',
  t134c_as(:U2, format('select creator_submit_visit_reel(%L, %L)', (select id from creator_visit_reels where applicant_id = :BEA),
     'my reel')) ->> 'msg', 'Your Reel link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.');
select expect_text('5 Bea adds her Reel: winner_reel_in',
  t134c_as(:U2, format('select creator_submit_visit_reel(%L, %L)', (select id from creator_visit_reels where applicant_id = :BEA),
     'instagram.com/reel/BEA1/')) ->> 'status', 'winner_reel_in');
select expect_text('5 the link is normalised', (select reel_url from creator_visit_reels where applicant_id = :BEA), 'https://instagram.com/reel/BEA1/');
select expect_text('5 134i a TikTok video link is taken for the prize reel',
  t134c_as(:U2, format('select creator_submit_visit_reel(%L, %L)', (select id from creator_visit_reels where applicant_id = :BEA),
     'https://www.tiktok.com/@bea.moves/video/7412345678901234567')) ->> 'status', 'winner_reel_in');
select expect_text('5 134i stored as given', (select reel_url from creator_visit_reels where applicant_id = :BEA),
  'https://www.tiktok.com/@bea.moves/video/7412345678901234567');
-- Back to the Instagram link the rest of this section expects.
select t134c_as(:U2, format('select creator_submit_visit_reel(%L, %L)', (select id from creator_visit_reels where applicant_id = :BEA),
  'instagram.com/reel/BEA1/')) is not null as restored;
-- A second visit, then the credits spent down so it is the last one.
select t134c_as(:U2, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))', 'c134c000-0000-0000-0000-0000000c0011', t134c_mem(:BEA)));
update memberships set credits_remaining = 0 where id = (select prize_membership_id from creator_applicants where id = :BEA);
select expect_text('5 0 credits but a class booked ahead: not used up yet', creator_status_run(:BEA), 'winner_reel_in');
update bookings set status = 'attended' where occurrence_id = 'c134c000-0000-0000-0000-0000000c0011' and member_id = t134c_mem(:BEA);
select expect_text('5 used up: the last visit''s Reel still falls due', creator_status_run(:BEA), 'winner_reel_due');
select expect_true('5 the creator page sees the prize and both visits',
  (select p -> 'prize' ->> 'credits_left' = '0' and (p -> 'prize' ->> 'used_up')::boolean and jsonb_array_length(p -> 'visits') = 2
     from (select creator_progress_run(:BEA, now()) as p) x));

-- =============================================================================
-- 6. Reminders for the last visit's Reel
-- =============================================================================
create temp table t134c_v2 as
select id, due_on from creator_visit_reels where applicant_id = :BEA and reel_url is null;
create or replace function t134c_rem() returns bigint language sql as $$
  select count(*) from notifications where studio_id = 'c134c000-0000-0000-0000-000000000001'
     and template_key = 'creator_post_reminder' and dedupe_key like 'creator_visit_reel_reminder:%' $$;
select sweep_creator_reminders((((select due_on from t134c_v2) - 3 + time '10:30') at time zone 'Asia/Manila'));
select expect_num('6 nothing three days before', t134c_rem(), 0);
select sweep_creator_reminders((((select due_on from t134c_v2) - 2 + time '09:30') at time zone 'Asia/Manila'));
select expect_num('6 nothing before 10:00', t134c_rem(), 0);
select sweep_creator_reminders((((select due_on from t134c_v2) - 2 + time '10:30') at time zone 'Asia/Manila'));
select expect_num('6 two days before', t134c_rem(), 1);
select sweep_creator_reminders((((select due_on from t134c_v2) - 2 + time '11:30') at time zone 'Asia/Manila'));
select expect_num('6 once', t134c_rem(), 1);
select expect_true('6 the visit variant of the post reminder',
  (select payload ->> 'deliverables_line' like 'your Reel link for your Reformer Flow class on %'
          and payload ->> 'due_when' like 'on %' and payload ->> 'push_body' like 'Your Reel for Reformer Flow on %'
     from notifications where studio_id = :S and dedupe_key like 'creator_visit_reel_reminder:%:before'));
select sweep_creator_reminders((((select due_on from t134c_v2) + time '10:30') at time zone 'Asia/Manila'));
select expect_num('6 and on the due day', t134c_rem(), 2);
-- A Reel that is in gets no reminder: a third visit, its link in before the day.
insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at, capacity, status, staffing, name)
values ('c134c000-0000-0000-0000-0000000c0013', :S, 'c134c000-0000-0000-0000-00000000000a', 'c134c000-0000-0000-0000-00000000cc01',
        now() - interval '2 hours', now() - interval '70 minutes', 6, 'scheduled', 'assigned', 'Reformer Flow');
insert into bookings (id, studio_id, occurrence_id, member_id, membership_id, status, payment_source, booked_at)
values ('c134c000-0000-0000-0000-0000000b0013', :S, 'c134c000-0000-0000-0000-0000000c0013', t134c_mem(:BEA),
        (select prize_membership_id from creator_applicants where id = :BEA), 'attended', 'class_pack', now());
select t134c_as(:U2, format('select creator_submit_visit_reel(%L, %L)',
  (select id from creator_visit_reels where booking_id = 'c134c000-0000-0000-0000-0000000b0013'), 'https://www.instagram.com/reel/BEA3/'));
select sweep_creator_reminders((((select due_on from creator_visit_reels where booking_id = 'c134c000-0000-0000-0000-0000000b0013') + time '10:30') at time zone 'Asia/Manila'));
select expect_num('6 never after the link is in',
  (select count(*) from notifications where studio_id = :S and dedupe_key like 'creator_visit_reel_reminder:'
     || (select id from creator_visit_reels where booking_id = 'c134c000-0000-0000-0000-0000000b0013') || ':%'), 0);
select t134c_as(:U2, format('select creator_submit_visit_reel(%L, %L)', (select id from t134c_v2), 'https://www.instagram.com/reel/BEA2/'));
select expect_text('6 the last Reel in: prize_ended', creator_status_run(:BEA), 'prize_ended');
update creator_visit_reels set reel_url = null where id = (select id from t134c_v2);
select expect_text('6 or the last Reel past its due day: prize_ended',
  creator_status_run(:BEA, (((select due_on from t134c_v2) + 1 + time '09:00') at time zone 'Asia/Manila')), 'prize_ended');
update creator_visit_reels set reel_url = 'https://www.instagram.com/reel/BEA2/' where id = (select id from t134c_v2);
-- Expiry ends a prize too (Cy, nothing booked, never visited).
update memberships set expires_on = (select today from t134c_r) - 1
 where id = (select prize_membership_id from creator_applicants where id = :CY);
select expect_text('6 an expired prize with nothing due: prize_ended', creator_status_run(:CY), 'prize_ended');
update memberships set expires_on = (select today from t134c_r) + 30
 where id = (select prize_membership_id from creator_applicants where id = :CY);
select expect_text('6 back in date: winner', creator_status_run(:CY), 'winner');

-- =============================================================================
-- 7. Withdraw prize
-- =============================================================================
delete from notifications where studio_id = :S;
select expect_text('7 a desk cannot withdraw',
  t134c_as(:DESK, format('select creator_withdraw_prize(%L, %L)', :CY, 'x')) ->> 'err', 'PT403');
select expect_text('7 a note is needed',
  t134c_as(:OWN, format('select creator_withdraw_prize(%L, %L)', :CY, '  ')) ->> 'err', 'PT400');
select expect_text('7 not for someone who did not win',
  t134c_as(:OWN, format('select creator_withdraw_prize(%L, %L)', :ANA, 'x')) ->> 'err', 'PT409');
select expect_text('7 withdrawn, unused credits forfeited',
  t134c_as(:OWN, format('select creator_withdraw_prize(%L, %L)', :CY, 'The posts did not go up.')) ->> 'credits_forfeited', '3');
select expect_true('7 the prize membership ended, with nothing left',
  (select ms.status = 'cancelled' and ms.credits_remaining = 0
     from creator_applicants a join memberships ms on ms.id = a.prize_membership_id where a.id = :CY));
select expect_text('7 creator_prize_withdrawn, and no membership_ended',
  (select string_agg(template_key, ',' order by template_key) from notifications where studio_id = :S), 'creator_prize_withdrawn');
select expect_num('7 audited', (select count(*) from audit_logs where studio_id = :S and action = 'creator.prize_withdrawn'), 1);
select expect_text('7 prize_ended', creator_status_run(:CY), 'prize_ended');
select expect_text('7 still a winner: the round is not chosen again', (select decision from creator_applicants where id = :CY), 'winner');
select expect_text('7 once', t134c_as(:OWN, format('select creator_withdraw_prize(%L, %L)', :CY, 'again')) ->> 'err', 'PT409');

-- =============================================================================
-- 8. RLS, creator-only, the emails, anon
-- =============================================================================
select expect_num('8 a creator reads only her own visits',
  (t134c_as(:U2, 'select to_jsonb(count(*)) from creator_visit_reels') #>> '{}')::bigint, 3);
select expect_num('8 another creator reads none of them',
  (t134c_as(:U1, 'select to_jsonb(count(*)) from creator_visit_reels') #>> '{}')::bigint, 0);
select expect_num('8 staff of the studio read them',
  (t134c_as(:DESK, 'select to_jsonb(count(*)) from creator_visit_reels') #>> '{}')::bigint, 3);
select expect_text('8 nobody writes a visit directly',
  t134c_as(:U2, 'update creator_visit_reels set reel_url = null where true returning to_jsonb(id)') ->> 'err', '42501');
select expect_true('8 a winner on the prize plan is still creator-only', member_is_creator_only(t134c_mem(:BEA)));
select expect_true('8 so out of the members list',
  (select (x -> 'counts' ->> 'creators')::int >= 8
     from (select t134c_as(:OWN, format('select members_list(%L, '''', ''all'')', :S)) x) y));
-- Render the three emails (the default wording here) with no placeholder left.
select queue_notification(:S, t134c_mem(:UNA), 'creator_not_selected',
  jsonb_build_object('round_month', 'May', 'next_month', 'June', 'selection_day', '5th', 'next_selection', 'Sunday 5 July',
                     'creator_url', 'https://x.example/creator', 'not_selected_line', '', 'not_selected_html', '',
                     'push_body', 'x'), 'c134c-render-ns');
select expect_true('8 the not-selected email with no promo line renders clean',
  (select r.text_body !~ '\{[a-z_]+\}' and r.html_body !~ '\{[a-z_]+\}' and r.text_body like '%Your creator page: https://x.example/creator%'
          and r.text_body not like E'%\n\n\n%'
     from notifications n cross join lateral render_notification(n.id) r where n.dedupe_key = 'c134c-render-ns'));
select queue_notification(:S, t134c_mem(:BEA), 'creator_winner',
  jsonb_build_object('round_month', 'May', 'prize_classes', '3', 'prize_validity_days', '30', 'valid_until', 'Friday 4 June',
                     'posting_days', '7', 'book_url', 'https://x.example/book', 'creator_url', 'https://x.example/creator',
                     'push_body', 'x'), 'c134c-render-win');
select expect_true('8 the winner and withdrawn emails render clean',
  (select bool_and(r.subject !~ '\{[a-z_]+\}' and r.text_body !~ '\{[a-z_]+\}' and r.html_body !~ '\{[a-z_]+\}')
     from notifications n cross join lateral render_notification(n.id) r
    where n.studio_id = :S and n.template_key in ('creator_prize_withdrawn', 'creator_winner')
      having count(*) = 2));
select expect_true('8 no em dash in the new templates',
  (select bool_and(position('—' in subject || text_body || html_body) = 0) from notification_templates
    where key in ('creator_winner', 'creator_not_selected', 'creator_prize_withdrawn')));
select expect_num('8 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134c\_%' and p.proname <> 'call_jsonb'), 16);
