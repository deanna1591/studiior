-- =============================================================================
-- Step 53 (migration 405): the P2 bundle from the Step 51 audit.
--  134 (c) note  creator_not_selected's Intro Offer line and button, from the plan
--  134 (e) note  creator_import keeps follower_count
--  137 (c)       a hidden slot stays reachable; Unhide
--  35 (e)        the coach switches a no-show back before finalisation
--  101 (b)       the digest's class lists as tables
-- UUID space 53b0, checked free. After `supabase db reset`.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$ begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_refusal(label text, code text, msg_like text, sql text)
returns void language plpgsql as $$ begin
  begin execute sql; raise exception 'FAIL  %  expected %, no error', label, code;
  exception when others then
    if sqlstate = code and sqlerrm like msg_like then raise notice 'PASS  %  (% %)', label, code, sqlerrm;
    else raise exception 'FAIL  %  expected % "%", got % (%)', label, code, msg_like, sqlstate, sqlerrm; end if; end; end $$;

create or replace function t53_w0() returns date language sql stable as $$
  select date_trunc('week', now() at time zone 'Asia/Manila')::date $$;
create or replace function t53_at(weekoff int, dow int, hr int) returns timestamptz language sql stable as $$
  select ((t53_w0() + 7 * weekoff + (dow - 1))::timestamp + make_interval(hours => hr)) at time zone 'Asia/Manila' $$;

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id) values
  ('53b00000-0000-0000-0000-00000000a0a1'), ('53b00000-0000-0000-0000-00000000a0f1'),
  ('53b00000-0000-0000-0000-00000000a0c1'), ('53b00000-0000-0000-0000-00000000a0c2'),
  ('53b00000-0000-0000-0000-00000000a0e1');
insert into profiles (id, email, full_name) values
  ('53b00000-0000-0000-0000-00000000a0a1','own@53b.example','Olive Owner'),
  ('53b00000-0000-0000-0000-00000000a0f1','fd@53b.example','Fran Desk'),
  ('53b00000-0000-0000-0000-00000000a0c1','ada@53b.example','Ada Coach'),
  ('53b00000-0000-0000-0000-00000000a0c2','bo@53b.example','Bo Coach'),
  ('53b00000-0000-0000-0000-00000000a0e1','x@53b.example','Xavier Nobody');
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('53b00000-0000-0000-0000-0000000000a1','Bundle Studio','53b-bundle','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, flex_min_bookings, core_min_bookings, flex_enabled, guarantees_enabled, opened_on)
values ('53b00000-0000-0000-0000-0000000000a1', 2, 1, true, true, t53_w0() - 70);
insert into locations (id, studio_id, name, is_primary) values
  ('53b00000-0000-0000-0000-00000000a0cc','53b00000-0000-0000-0000-0000000000a1','Main',true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('53b00000-0000-0000-0000-0000000005a1','53b00000-0000-0000-0000-0000000000a1','53b00000-0000-0000-0000-00000000a0a1','own@53b.example','owner','active'),
  ('53b00000-0000-0000-0000-0000000005f1','53b00000-0000-0000-0000-0000000000a1','53b00000-0000-0000-0000-00000000a0f1','fd@53b.example','front_desk','active'),
  ('53b00000-0000-0000-0000-0000000005c1','53b00000-0000-0000-0000-0000000000a1','53b00000-0000-0000-0000-00000000a0c1','ada@53b.example','instructor','active'),
  ('53b00000-0000-0000-0000-0000000005c2','53b00000-0000-0000-0000-0000000000a1','53b00000-0000-0000-0000-00000000a0c2','bo@53b.example','instructor','active');
insert into instructors (id, studio_id, display_name, status, staff_id, core_classes_per_week) values
  ('53b00000-0000-0000-0000-0000000001c1','53b00000-0000-0000-0000-0000000000a1','Ada Coach','active','53b00000-0000-0000-0000-0000000005c1', 21),
  ('53b00000-0000-0000-0000-0000000001c2','53b00000-0000-0000-0000-0000000000a1','Bo Coach','active','53b00000-0000-0000-0000-0000000005c2', 21);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, status, session_kind) values
  ('53b00000-0000-0000-0000-00000000c7a1','53b00000-0000-0000-0000-0000000000a1','Reformer',50,8,'active','group');
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('53b00000-0000-0000-0000-0000000000d1','53b00000-0000-0000-0000-0000000000a1','Nina','Creator','nina@53b.example','active'),
  ('53b00000-0000-0000-0000-0000000000d2','53b00000-0000-0000-0000-0000000000a1','Tess','Trialled','tess@53b.example','active'),
  ('53b00000-0000-0000-0000-0000000000d3','53b00000-0000-0000-0000-0000000000a1','Mia','Missed','mia@53b.example','active'),
  ('53b00000-0000-0000-0000-0000000000d4','53b00000-0000-0000-0000-0000000000a1','Moe','Missed','moe@53b.example','active');

-- the plans: the intro offer (a trial, 3 in 14 days) and an upsell plan
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, status, visibility) values
  ('53b00000-0000-0000-0000-0000000000e1','53b00000-0000-0000-0000-0000000000a1','Intro Offer','trial',150000,'PHP',3,14,'active','public'),
  ('53b00000-0000-0000-0000-0000000000e2','53b00000-0000-0000-0000-0000000000a1','Starter & Co','class_pack',400000,'PHP',5,30,'active','public');
update studio_settings set intro_offer_plan_id = '53b00000-0000-0000-0000-0000000000e1'
 where studio_id = '53b00000-0000-0000-0000-0000000000a1';
insert into studio_payment_providers (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256)
values ('53b00000-0000-0000-0000-0000000000a1', 'xendit', 'x', 'x', 'x');
-- Tess has had the intro offer
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, credits_remaining, starts_on, expires_on)
values ('53b00000-0000-0000-0000-0000000000a1','53b00000-0000-0000-0000-0000000000d2','53b00000-0000-0000-0000-0000000000e1',
        'expired', 150000, 'PHP', 0, current_date - 40, current_date - 26);

-- the not-selected email, rendered from the platform default the way deliver does
create or replace function t53_ns(p_member uuid default null) returns table(text_body text, html_body text, stripped text[])
language sql as $$
  select r.text_body, r.html_body, r.stripped
    from notification_templates t,
         render_email('53b00000-0000-0000-0000-0000000000a1', 'creator_not_selected', 'member', t.subject, t.text_body, t.html_body,
           jsonb_build_object('round_month', 'December', 'next_month', 'January', 'selection_day', '5th',
                              'next_selection', 'Tuesday 5 January', 'creator_url', 'https://53b-bundle.studiior.app/creator',
                              'not_selected_line', '', 'not_selected_html', '')
           || creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1', p_member), 'Nina') r
   where t.key = 'creator_not_selected' $$;

-- =============================================================================
-- 1. 134 (c) note: the Intro Offer line and button
-- =============================================================================
select expect_text('1a the line comes from the plan (name, credits, days)',
  creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1') ->> 'intro_offer_line',
  E'Loved your class and want to keep going? Our Intro Offer gives you 3 classes in 14 days.\n\n');
select expect_true('1b the button goes to the plan''s own buy page',
  (creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1') ->> 'intro_offer_button_html')
    like '%href="https://53b-bundle.%/buy/53b00000-0000-0000-0000-0000000000e1"%See the Intro Offer</a>%');
select expect_true('1c rendered, on sale: the text part has the line and the link',
  (select text_body like '%Our Intro Offer gives you 3 classes in 14 days.%'
          and text_body like '%See the Intro Offer: https://53b-bundle.%/buy/53b00000-0000-0000-0000-0000000000e1%' from t53_ns()));
select expect_true('1d rendered, on sale: the HTML part has the line and a real button (no placeholder)',
  (select html_body like '%<p>Loved your class and want to keep going? Our Intro Offer gives you 3 classes in 14 days.</p>%'
          and html_body like '%<a href="https://53b-bundle.%/buy/53b00000-0000-0000-0000-0000000000e1"%See the Intro Offer</a>%'
          and html_body not like '%{intro_offer%' and html_body not like '%INTRO_BUY_LINK%' from t53_ns()));
select expect_num('1e rendered, on sale: no token left unfilled', (select cardinality(stripped) from t53_ns()), 0);

update membership_plans set sale_ends_at = now() - interval '1 day' where id = '53b00000-0000-0000-0000-0000000000e1';
select expect_text('1f off sale (its sale window ended): no line', creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1') ->> 'intro_offer_line', '');
select expect_true('1g rendered, off sale: neither line nor button, and no blank gap',
  (select text_body not like '%Loved your class%' and text_body not like '%/buy/%' and text_body not like E'%\n\n\n%'
          and html_body not like '%Loved your class%' and html_body not like '%/buy/%' from t53_ns()));
update membership_plans set sale_ends_at = null, status = 'archived' where id = '53b00000-0000-0000-0000-0000000000e1';
select expect_text('1h an inactive plan: no line', creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1') ->> 'intro_offer_button', '');
update membership_plans set status = 'active' where id = '53b00000-0000-0000-0000-0000000000e1';
update studio_settings set intro_offer_plan_id = null where studio_id = '53b00000-0000-0000-0000-0000000000a1';
select expect_true('1i no plan set: no line, no button, nothing unfilled',
  (select text_body not like '%Loved your class%' and html_body not like '%/buy/%' and cardinality(stripped) = 0 from t53_ns()));
update studio_settings set creator_upsell_plan_id = '53b00000-0000-0000-0000-0000000000e2'
 where studio_id = '53b00000-0000-0000-0000-0000000000a1';
select expect_text('1j the creator upsell plan wins when set (134 (f) part 3)',
  creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1') ->> 'intro_offer_line',
  E'Loved your class and want to keep going? Our Starter & Co gives you 5 classes in 30 days.\n\n');
select expect_true('1k the plan name is escaped in the HTML button',
  (creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1') ->> 'intro_offer_button_html') like '%See the Starter &amp; Co</a>%');
update studio_settings set creator_upsell_plan_id = null, intro_offer_plan_id = '53b00000-0000-0000-0000-0000000000e1'
 where studio_id = '53b00000-0000-0000-0000-0000000000a1';
select expect_text('1l a creator who has had the trial is not offered it again',
  creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1', '53b00000-0000-0000-0000-0000000000d2') ->> 'intro_offer_line', '');
select expect_true('1m a creator who has not had it is offered it',
  (creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1', '53b00000-0000-0000-0000-0000000000d1') ->> 'intro_offer_line') like 'Loved your class%');
select expect_true('1n the platform default carries both tokens and no placeholder',
  (select text_body like '%{intro_offer_line}{intro_offer_button}%' and html_body like '%{intro_offer_line}{intro_offer_button}%'
          and text_body not like '%INTRO_BUY_LINK%' from notification_templates where key = 'creator_not_selected'));
select expect_true('1o a test send fills both tokens (template_sample_context)',
  (select (j ->> 'intro_offer_line') like 'Loved your class%' and (j ->> 'intro_offer_button_html') like '%/buy/%'
     from (select template_sample_context('53b00000-0000-0000-0000-0000000000a1', 'own@53b.example', 'Olive') j) x));
select expect_true('1p confirming winners adds the tokens to each not-selected email',
  (select prosrc like '%creator_intro_offer_run(a.studio_id, a.member_id)%' from pg_proc where proname = 'creator_confirm_winners'));

-- Reform's override as the migration rewrites it (the same text, on this studio)
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
values ('53b00000-0000-0000-0000-0000000000a1', 'creator_not_selected', 'Thank you for {round_month}',
 E'Hi {first_name},\n\nWinners are chosen on the {selection_day} of each month.\n\n{intro_offer_line}{intro_offer_button}{not_selected_line}\n\n[Open my creator page]({creator_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
 E'Hi {first_name},\n\nWinners are chosen on the {selection_day} of each month.\n\n{intro_offer_line}{intro_offer_button}{not_selected_line}\n\nOpen my creator page: {creator_url}\n\nSee you at the reformer!🎀\n\nRPC Studio',
 E'<p>Hi {first_name},</p>\n<p>Winners are chosen on the {selection_day} of each month.</p>\n{intro_offer_line}{intro_offer_button}<p>{not_selected_line}</p>\n<p>See you at the reformer!🎀</p>\n<p>RPC Studio</p>');
create or replace function t53_nso() returns table(text_body text, html_body text, stripped text[]) language sql as $$
  select r.text_body, r.html_body, r.stripped
    from notification_templates_overrides o,
         render_email(o.studio_id, o.key, 'member', o.subject, o.body, o.body_html,
           jsonb_build_object('round_month', 'December', 'selection_day', '5th', 'creator_url', 'https://x.example/creator',
                              'not_selected_line', '', 'not_selected_html', '')
           || creator_intro_offer_run(o.studio_id, '53b00000-0000-0000-0000-0000000000d1'), 'Nina') r
   where o.studio_id = '53b00000-0000-0000-0000-0000000000a1' and o.key = 'creator_not_selected' $$;
select expect_true('1q the rewritten override: line and link in the text part, button in the HTML part',
  (select text_body like E'%each month.\n\nLoved your class and want to keep going? Our Intro Offer gives you 3 classes in 14 days.\n\nSee the Intro Offer: https://%'
          and html_body like '%See the Intro Offer</a>%' and cardinality(stripped) = 0 from t53_nso()));
select expect_refusal('1r client roles cannot call the helper', '42501', '%permission denied%',
  $$set local role authenticated; select creator_intro_offer_run('53b00000-0000-0000-0000-0000000000a1')$$);
reset role;

-- =============================================================================
-- 2. 134 (e) note: the importer keeps the follower count
-- =============================================================================
insert into creator_campaigns (id, studio_id, name, status)
values ('53b00000-0000-0000-0000-00000000ca01', '53b00000-0000-0000-0000-0000000000a1', 'Bundle Collab', 'open');
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0a1',false);
create temp table imp on commit preserve rows as
select creator_import('53b00000-0000-0000-0000-00000000ca01', jsonb_build_array(
  jsonb_build_object('name','Fay Followers','email','fay@53b.example','instagram_handle','@fay53b','follower_count',1300),
  jsonb_build_object('name','Gus Comma','email','gus@53b.example','instagram_handle','@gus53b','follower_count','1,250'),
  jsonb_build_object('name','Hal Words','email','hal@53b.example','instagram_handle','@hal53b','follower_count','lots'),
  jsonb_build_object('name','Ivy Blank','email','ivy@53b.example','instagram_handle','@ivy53b'))) j;
reset role;
select expect_num('2a four creators added', (select (j->>'added')::int from imp), 4);
select expect_num('2b a number is stored', (select follower_count from creator_applicants where email = 'fay@53b.example'), 1300);
select expect_num('2c commas are allowed', (select follower_count from creator_applicants where email = 'gus@53b.example'), 1250);
select expect_true('2d an unreadable count stores nothing and does not send the row to review',
  (select follower_count is null and not needs_review from creator_applicants where email = 'hal@53b.example'));
select expect_true('2e no Followers column: null, otherwise as before',
  (select follower_count is null and not needs_review and instagram_handle = '@ivy53b' from creator_applicants where email = 'ivy@53b.example'));
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0f1',false);
select expect_refusal('2f front desk cannot import', 'PT403', '%owner''s or a manager''s%',
  $$select creator_import('53b00000-0000-0000-0000-00000000ca01', '[]'::jsonb)$$);
reset role;

-- =============================================================================
-- 3. 137 (c): a hidden slot stays reachable; Unhide
-- =============================================================================
insert into class_series (id, studio_id, location_id, class_type_id, name, capacity, duration_minutes,
                          rrule, starts_on, time_of_day, status, instructor_id, guarantee_tier, flex, minimum_bookings)
values ('53b00000-0000-0000-0000-00000000a5e1', '53b00000-0000-0000-0000-0000000000a1', '53b00000-0000-0000-0000-00000000a0cc',
        '53b00000-0000-0000-0000-00000000c7a1', 'Mon 7 Reformer', 8, 50, 'FREQ=WEEKLY;BYDAY=MO',
        current_date + 400, '07:00', 'active', '53b00000-0000-0000-0000-0000000001c1', 'flex', true, 2);
insert into class_occurrences (id, studio_id, location_id, class_type_id, name, capacity, booked_count, starts_at, ends_at,
                               status, series_id, instructor_id, flex, guarantee_tier, minimum_bookings, hidden_from_members)
select ('53b00000-0000-0000-0000-0000000007' || lpad(k::text, 2, '0'))::uuid, '53b00000-0000-0000-0000-0000000000a1',
       '53b00000-0000-0000-0000-00000000a0cc', '53b00000-0000-0000-0000-00000000c7a1', 'Mon 7 Reformer', 8, 0,
       t53_at(k, 1, 7), t53_at(k, 1, 7) + interval '50 min', 'scheduled', '53b00000-0000-0000-0000-00000000a5e1',
       '53b00000-0000-0000-0000-0000000001c1', true, 'flex', 2, k <= 4
  from generate_series(1, 5) k;   -- weeks 1 to 4 hidden, week 5 visible
insert into demand_slot_weeks (studio_id, week, dow, hr, type_key, type_name, tier, n_classes, ran, booked, capacity)
values ('53b00000-0000-0000-0000-0000000000a1', t53_w0() - 7, 1, 7, '53b00000-0000-0000-0000-00000000c7a1', 'Reformer', 'flex', 1, 0, 0, 8);
insert into demand_runs (studio_id, week, ms, slot_weeks, recommendations)
values ('53b00000-0000-0000-0000-0000000000a1', t53_w0(), 1, 1, 0);

create or replace function t53_slot(j jsonb) returns jsonb language sql as $$
  select s from jsonb_array_elements(j->'slots') s where (s->>'dow')::int = 1 and (s->>'hr')::int = 7 $$;
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0a1',false);
create temp table l1 on commit preserve rows as select t53_slot(demand_layer('53b00000-0000-0000-0000-0000000000a1')) s;
reset role;
select expect_true('3a every class in the next three weeks hidden: the sheet still has its next class',
  (select s->'next'->>'occurrence_id' = '53b00000-0000-0000-0000-000000000701' from l1));
select expect_true('3b it is marked hidden', (select (s->'next'->>'hidden')::boolean from l1));
select expect_true('3c hidden until the slot''s last hidden class (week 4)',
  (select (s->'next'->>'hidden_until')::timestamptz = t53_at(4, 1, 7) from l1));

reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0a1',false);
create temp table u1 on commit preserve rows as
select demand_act('53b00000-0000-0000-0000-000000000701', 'unhide', 'class', null, false,
                  array['53b00000-0000-0000-0000-000000000701', '53b00000-0000-0000-0000-000000000702']::uuid[], false) j;
reset role;
select expect_num('3d Unhide changes the two ticked classes', (select (j->'result'->>'count')::int from u1), 2);
select expect_num('3e they are visible again',
  (select count(*) from class_occurrences where id in ('53b00000-0000-0000-0000-000000000701', '53b00000-0000-0000-0000-000000000702')
                                           and not hidden_from_members), 2);
select expect_num('3f the unticked weeks stay hidden',
  (select count(*) from class_occurrences where id in ('53b00000-0000-0000-0000-000000000703', '53b00000-0000-0000-0000-000000000704')
                                           and hidden_from_members), 2);
select expect_true('3g the series row is untouched (still flex, still visible to members)',
  (select guarantee_tier::text = 'flex' and status::text = 'active' from class_series where id = '53b00000-0000-0000-0000-00000000a5e1'));
select expect_num('3h one demand audit row, action unhide, with its classes',
  (select count(*) from audit_logs where studio_id = '53b00000-0000-0000-0000-0000000000a1' and action = 'demand.action'
      and after->>'action' = 'unhide' and jsonb_array_length(after->'classes') = 2), 1);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0a1',false);
select expect_refusal('3i a repeat this week is refused', 'PT409', 'Already done.',
  $$select demand_act('53b00000-0000-0000-0000-000000000701', 'unhide', 'class', null, false,
                      array['53b00000-0000-0000-0000-000000000701']::uuid[], false)$$);
select expect_refusal('3j a class already visible is refused', 'PT409', '%is already visible.',
  $$select demand_act('53b00000-0000-0000-0000-000000000701', 'unhide', 'class', null, false,
                      array['53b00000-0000-0000-0000-000000000705']::uuid[], false)$$);
select expect_refusal('3k Unhide needs a ticked list', 'PT422', 'Tick at least one class.',
  $$select demand_act('53b00000-0000-0000-0000-000000000703', 'unhide', 'series', null, false, null, false)$$);
select expect_refusal('3l the series tick is refused for Unhide', 'PT422', 'Only a one-weekday series%',
  $$select demand_act('53b00000-0000-0000-0000-000000000703', 'unhide', 'class', null, false,
                      array['53b00000-0000-0000-0000-000000000703']::uuid[], true)$$);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0f1',false);
select expect_refusal('3m front desk cannot unhide', 'PT403', 'only owners and managers%',
  $$select demand_act('53b00000-0000-0000-0000-000000000703', 'unhide', 'class', null, false,
                      array['53b00000-0000-0000-0000-000000000703']::uuid[], false)$$);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0e1',false);
select expect_refusal('3n a caller with no staff row cannot unhide', 'PT403', 'only owners and managers%',
  $$select demand_act('53b00000-0000-0000-0000-000000000703', 'unhide', 'class', null, false,
                      array['53b00000-0000-0000-0000-000000000703']::uuid[], false)$$);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0a1',false);
create temp table l2 on commit preserve rows as select t53_slot(demand_layer('53b00000-0000-0000-0000-0000000000a1')) s;
reset role;
select expect_true('3o with week 1 visible again, the next class is visible and not marked hidden',
  (select s->'next'->>'occurrence_id' = '53b00000-0000-0000-0000-000000000701'
          and not (s->'next'->>'hidden')::boolean and s->'next'->'hidden_until' = 'null'::jsonb from l2));
select expect_true('3p the done line counts Unhide as this week''s action',
  (select exists (select 1 from jsonb_array_elements(s->'done_all') d where d->>'action' = 'unhide') from l2));

-- =============================================================================
-- 4. 35 (e): the coach switches a no-show back before finalisation
-- =============================================================================
insert into class_occurrences (id, studio_id, location_id, class_type_id, name, capacity, booked_count, starts_at, ends_at,
                               status, instructor_id, flex, guarantee_tier, minimum_bookings)
values ('53b00000-0000-0000-0000-0000000008a1', '53b00000-0000-0000-0000-0000000000a1', '53b00000-0000-0000-0000-00000000a0cc',
        '53b00000-0000-0000-0000-00000000c7a1', 'Ada class', 8, 2, now() - interval '2 hours', now() - interval '70 minutes',
        'scheduled', '53b00000-0000-0000-0000-0000000001c1', false, 'core', 1);
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at) values
  ('53b00000-0000-0000-0000-0000000008b1','53b00000-0000-0000-0000-0000000000a1','53b00000-0000-0000-0000-0000000008a1',
   '53b00000-0000-0000-0000-0000000000d3','no_show','drop_in', now() - interval '1 day'),
  ('53b00000-0000-0000-0000-0000000008b2','53b00000-0000-0000-0000-0000000000a1','53b00000-0000-0000-0000-0000000008a1',
   '53b00000-0000-0000-0000-0000000000d4','no_show','drop_in', now() - interval '1 day');
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0c2',false);
select expect_refusal('4a a coach of another class cannot switch it back', 'PT403', 'only staff or the class''s instructor%',
  $$select staff_mark_attended('53b00000-0000-0000-0000-0000000008b1')$$);
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0c1',false);
select staff_mark_attended('53b00000-0000-0000-0000-0000000008b1');
reset role;
select expect_text('4b the class''s coach switches a no-show back to attended, before finalisation',
  (select status::text from bookings where id = '53b00000-0000-0000-0000-0000000008b1'), 'attended');
select expect_num('4c one audit row, booking.marked_attended, by the coach',
  (select count(*) from audit_logs where entity_id = '53b00000-0000-0000-0000-0000000008b1' and action = 'booking.marked_attended'
      and actor_user_id = '53b00000-0000-0000-0000-00000000a0c1'), 1);
update class_occurrences set attendance_finalised_at = now() where id = '53b00000-0000-0000-0000-0000000008a1';
reset role; set role authenticated; select set_config('request.jwt.claim.sub','53b00000-0000-0000-0000-00000000a0c1',false);
select expect_refusal('4d after finalisation the coach is refused', 'PT403', 'only owners and managers correct a finalised day',
  $$select staff_mark_attended('53b00000-0000-0000-0000-0000000008b2')$$);
reset role;
select expect_text('4e and the no-show stays as it was', (select status::text from bookings where id = '53b00000-0000-0000-0000-0000000008b2'), 'no_show');

-- =============================================================================
-- 5. 101 (b): the digest's class lists as tables
-- =============================================================================
insert into class_occurrences (id, studio_id, location_id, class_type_id, name, capacity, booked_count, booked_at_cutoff,
                               starts_at, ends_at, status, instructor_id, flex, guarantee_tier, minimum_bookings,
                               committed_at, cancellation_cause)
select v.id::uuid, '53b00000-0000-0000-0000-0000000000a1', '53b00000-0000-0000-0000-00000000a0cc',
       '53b00000-0000-0000-0000-00000000c7a1', v.nm, 6, v.bk, v.bk,
       ((current_date + 2) + v.t::time) at time zone 'Asia/Manila',
       ((current_date + 2) + v.t::time) at time zone 'Asia/Manila' + interval '50 min',
       v.st::occurrence_status, '53b00000-0000-0000-0000-0000000001c2', true, 'flex', 2,
       case when v.st = 'scheduled' then now() end, case when v.st = 'cancelled' then 'unmet_minimum'::cancellation_cause end
  from (values ('53b00000-0000-0000-0000-0000000009a1', 'Flow AM', '07:00', 4, 'scheduled'),
               ('53b00000-0000-0000-0000-0000000009a2', 'Flow PM', '19:00', 3, 'scheduled'),
               ('53b00000-0000-0000-0000-0000000009a3', 'Power', '09:00', 1, 'cancelled'),
               ('53b00000-0000-0000-0000-0000000009a4', 'Stretch', '18:00', 0, 'cancelled')) v(id, nm, t, bk, st);
create temp table dg on commit preserve rows as
select instructor_digest_block('53b00000-0000-0000-0000-0000000000a1', '53b00000-0000-0000-0000-0000000001c2', current_date + 2) j;
select expect_num('5a going ahead, HTML: a table with two class rows',
  (select (length(j->>'going_ahead_table_html') - length(replace(j->>'going_ahead_table_html', '<tr><td style=', ''))) / length('<tr><td style=') from dg), 2);
select expect_num('5b cancelled, HTML: a table with two class rows',
  (select (length(j->>'cancelled_table_html') - length(replace(j->>'cancelled_table_html', '<tr><td style=', ''))) / length('<tr><td style=') from dg), 2);
select expect_true('5c going ahead, text: one class per line',
  (select j->>'going_ahead_table' like E'Running\n  %Flow AM  4 of 6\n  %Flow PM  3 of 6' from dg));
select expect_true('5d cancelled, text: one class per line',
  (select j->>'cancelled_table' like E'Cancelled, not enough bookings\n  %Power  1 of 2 needed\n  %Stretch  0 of 2 needed' from dg));
select expect_true('5e the _text twins are unchanged', (select j->>'going_ahead_text' = j->>'going_ahead_table' from dg));

-- Reform's override as the migration rewrites it (the same text, on this studio)
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
values ('53b00000-0000-0000-0000-0000000000a1', 'instructor_daily_digest', 'Your classes for {day}: {n_running} running, {n_cancelled} cancelled',
 E'Hi Coach {first_name},\n\nYour classes for {day}:\n\n{going_ahead_table}\n\n{cancelled_table}\n\n{pay_line}\n\n[See my schedule]({schedule_link}){button}\n\nThank you!\n\nRPC Studio',
 E'Hi Coach {first_name},\n\nYour classes for {day}:\n\n{going_ahead_table}\n\n{cancelled_table}\n\n{pay_line}\n\nSee my schedule: {schedule_link}\n\nThank you!\n\nRPC Studio',
 E'<p>Hi Coach {first_name},</p>\n<p>Your classes for {day}:</p>\n{going_ahead_table}\n{cancelled_table}\n<p>{pay_line}</p>\n<p>Thank you!</p>\n<p>RPC Studio</p>');
create temp table dr on commit preserve rows as
select r.* from notification_templates_overrides o, dg,
       render_email(o.studio_id, o.key, 'staff', o.subject, o.body, o.body_html,
                    dg.j || jsonb_build_object('pay_line', 'You''re paid on who''s checked in.', 'instructor_name', 'Bo Coach'), 'Bo') r
 where o.studio_id = '53b00000-0000-0000-0000-0000000000a1' and o.key = 'instructor_daily_digest';
select expect_num('5f rendered: nothing left unfilled', (select cardinality(stripped) from dr), 0);
select expect_num('5g rendered HTML: two list tables',
  (select (length(html_body) - length(replace(html_body, '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse">', '')))
          / length('<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse">') from dr), 2);
select expect_true('5h rendered HTML: four class rows, one class per row',
  (select html_body like '%>Flow AM</td>%' and html_body like '%>Flow PM</td>%' and html_body like '%>Power</td>%'
          and html_body like '%>Stretch</td>%' from dr));
select expect_true('5i rendered text: one class per line',
  (select text_body like E'%Running\n  %Flow AM  4 of 6\n  %Flow PM  3 of 6%'
          and text_body like E'%Cancelled, not enough bookings\n  %Power  1 of 2 needed\n  %Stretch  0 of 2 needed%' from dr));
select expect_true('5j a blank line between the sign-off lines, in both parts',
  (select text_body like E'%Thank you!\n\nRPC Studio%' and html_body like E'%<p>Thank you!</p>\n<p>RPC Studio</p>%' from dr));
select expect_true('5k no HTML in the text part', (select text_body not like '%<table%' and text_body not like '%<tr>%' from dr));
create temp table dg2 on commit preserve rows as
select instructor_digest_block('53b00000-0000-0000-0000-0000000000a1', '53b00000-0000-0000-0000-0000000001c1', current_date + 2) j;
select expect_true('5l an empty list is one line in both parts',
  (select j->>'cancelled_table' = 'Nothing cancelled.' and j->>'cancelled_table_html' like '%Nothing cancelled.%'
          and j->>'going_ahead_table' = 'Nothing running.' from dg2));

-- =============================================================================
-- 6. Surface
-- =============================================================================
select expect_num('6a anon can call exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb'
      and p.proname not like 't53\_%'), 16);
