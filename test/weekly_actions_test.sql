-- =============================================================================
-- Decision 149: the weekly review, "This week's actions", the number check,
-- skip memory, carry-over, predicted vs actual, the chart notes and the Monday
-- block. UUID space 1510. After `supabase db reset`. No real AI call: the app
-- server's address is a dead local one and every answer is typed in here.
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

create or replace function t51(k text, n int default 0) returns uuid language sql immutable as $$
  select ('15100000-0000-0000-' || lpad(to_hex(ascii(k)), 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
create or replace function t51_w0() returns date language sql stable as $$
  select date_trunc('week', now() at time zone 'Asia/Manila')::date $$;
create or replace function t51_today() returns date language sql stable as $$ select (now() at time zone 'Asia/Manila')::date $$;
create or replace function t51_as(who int, sql text) returns jsonb language plpgsql as $$
declare v jsonb; begin
  perform set_config('request.jwt.claims', json_build_object('sub', t51('u', who), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into v; exception when others then v := jsonb_build_object('err', sqlstate); end;
  reset role; perform set_config('request.jwt.claims', '', true);
  return v; end $$;
create or replace function t51_review(s int default 1) returns owner_reviews language sql stable as $$
  select r from owner_reviews r where studio_id = t51('s', s) order by created_at desc, id limit 1 $$;
-- The AI's answer, typed in and read back by the two-minute job.
create or replace function t51_answer(s int, answer jsonb, code int default 200, notes boolean default false, raw text default null) returns void language plpgsql as $$
declare r owner_reviews := t51_review(s); v bigint := (select coalesce(max(id), 9151000) + 1 from net._http_response where id >= 9151000);
begin
  if notes then update owner_reviews set notes_status = 'pending', notes_request_id = v where id = r.id;
  else update owner_reviews set status = 'pending', net_request_id = v where id = r.id; end if;
  insert into net._http_response (id, status_code, content_type, headers, content, timed_out, error_msg, created)
  values (v, code, 'application/json', '{}', coalesce(raw, jsonb_build_object('stop_reason', 'end_turn', 'content', jsonb_build_array(
    jsonb_build_object('type', 'thinking', 'thinking', ''), jsonb_build_object('type', 'text', 'text', answer::text)))::text), false, null, now());
  perform reconcile_dashboard_narratives();
end $$;
create or replace function t51_act(ref text, kind text, title text, why text, step text default 'Open the page and read it.', page text default 'campaigns', do_it text default 'email')
returns jsonb language sql immutable as $$
  select jsonb_build_object('ref', ref, 'kind', kind, 'title', title, 'why', why, 'steps', jsonb_build_array(jsonb_build_object('page', page, 'text', step)),
                            'effort', '30m', 'due_in_days', 4, 'do_it', do_it, 'audience', 'everyone') $$;
create or replace function t51_gain(s int, k text) returns text language sql stable as $$
  select gain_low_cents || ' to ' || gain_high_cents from owner_actions where studio_id = t51('s', s) and key = k order by created_at desc, id limit 1 $$;

-- --- fixture: studio 1 has history, studio 2 has none, studio 3 is at its cap ---------
insert into auth.users (id) select t51('u', n) from generate_series(1, 6) n;
insert into profiles (id, email, full_name) values
  (t51('u', 1), 'own@1510.example', 'Olive Owner'), (t51('u', 2), 'man@1510.example', 'Max Manager'), (t51('u', 3), 'fd@1510.example', 'Fran Desk'),
  (t51('u', 4), 'coach@1510.example', 'Corazon Coachname'), (t51('u', 5), 'none@1510.example', 'No Body'), (t51('u', 6), 'other@1510.example', 'Other Owner');
insert into studios (id, name, slug, timezone, currency, country, status)
select t51('s', s), 'Action Studio ' || s, '1510-act-' || s, 'Asia/Manila', 'PHP', 'PH', 'active' from generate_series(1, 3) s;
insert into studio_settings (studio_id, flex_min_bookings, core_min_bookings, flex_enabled, guarantees_enabled, opened_on, core_unmet_pay_cents, time_format, flex_deadline_mode, flex_deadline_hours)
select t51('s', s), 2, 1, true, true, t51_w0() - 210, 40000, '12h', 'hours_before', 12 from generate_series(1, 3) s;
insert into locations (id, studio_id, name, is_primary) select t51('l', s), t51('s', s), 'Main', true from generate_series(1, 3) s;
insert into rooms (id, studio_id, location_id, name, capacity) select t51('r', s), t51('s', s), t51('l', s), 'Room', 60 from generate_series(1, 3) s;
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) select t51('t', s), t51('s', s), 'SCULPT', 50, 60 from generate_series(1, 3) s;
insert into studio_staff (studio_id, user_id, email, role, status) values
  (t51('s', 1), t51('u', 1), 'own@1510.example', 'owner', 'active'), (t51('s', 1), t51('u', 2), 'man@1510.example', 'manager', 'active'),
  (t51('s', 1), t51('u', 3), 'fd@1510.example', 'front_desk', 'active'), (t51('s', 1), t51('u', 4), 'coach@1510.example', 'instructor', 'active'),
  (t51('s', 2), t51('u', 6), 'other@1510.example', 'owner', 'active'), (t51('s', 3), t51('u', 6), 'other@1510.example', 'owner', 'active');
insert into instructors (id, studio_id, display_name, status, core_classes_per_week) select t51('i', s), t51('s', s), 'Corazon Coachname', 'active', 3 from generate_series(1, 3) s;
insert into pay_periods (id, studio_id, starts_on, ends_on, status) values (t51('z', 1), t51('s', 1), t51_w0() - 210, t51_w0() + 210, 'open');

create or replace function t51_occ(day date, hr int, booked int, pay int, holding boolean default false) returns uuid language plpgsql as $$
declare v uuid; a timestamptz := (day::timestamp + make_interval(hours => hr)) at time zone 'Asia/Manila'; begin
  insert into class_occurrences (studio_id, location_id, class_type_id, room_id, name, capacity, booked_count, starts_at, ends_at, status, instructor_id, flex, guarantee_tier, minimum_bookings, committed_at)
  values (t51('s', 1), t51('l', 1), t51('t', 1), t51('r', 1), 'SCULPT', 60, booked, a, a + interval '50 min', 'scheduled', t51('i', 1), false, 'core', 1, a - interval '12 hours')
  returning id into v;
  insert into instructor_pay_records (studio_id, period_id, instructor_id, type, occurrence_id, amount_cents, currency, basis)
  values (t51('s', 1), t51('z', 1), t51('i', 1), 'class', v, pay, 'PHP', jsonb_build_object('heads_paid', booked, 'holding_fee', holding, 'tier', 'core'));
  return v; end $$;

-- Four old weeks of 10 free first-timers; 1, 1, 1 and 3 of them bought for 1,000
-- a week later. Then 12 people free three days ago, who have not bought.
do $$ declare w date; k int := 0; i int; m int := 0; v uuid; buys int[] := array[1, 1, 1, 3]; begin
  foreach w in array owner_weeks_run(t51('s', 1), t51_w0() - 14, -1, 4) loop
    k := k + 1;
    v := t51_occ(w + 2, 10, 10, 140000);
    for i in 1..10 loop
      m := m + 1;
      insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in)
      values (t51('m', m), t51('s', 1), 'Zaldana' || m, 'Quimby', 'zq' || m || '@1510.example', 'active', i <= 6);
      insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at) values (t51('s', 1), v, t51('m', m), 'attended', 'comp', (w::timestamp) at time zone 'Asia/Manila');
      if i <= buys[k] then
        insert into payments (studio_id, member_id, amount_cents, currency, status, kind, paid_at)
        values (t51('s', 1), t51('m', m), 100000, 'PHP', 'succeeded', 'private', ((w + 9)::timestamp + interval '10 hours') at time zone 'Asia/Manila');
      end if;
    end loop;
  end loop;
  v := t51_occ(t51_today() - 3, 10, 12, 140000);
  for i in 1..12 loop
    m := m + 1;
    insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in)
    values (t51('m', m), t51('s', 1), 'Zaldana' || m, 'Quimby', 'zq' || m || '@1510.example', 'active', true);
    insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at) values (t51('s', 1), v, t51('m', m), 'attended', 'comp', now() - interval '4 days');
  end loop;
  -- A holding fee on 3 classes nobody booked in each of the last 4 usable weeks.
  foreach w in array owner_weeks_run(t51('s', 1), t51_w0(), -1, 4) loop
    for i in 1..3 loop perform t51_occ(w + i, 6, 0, 40000, true); end loop;
  end loop;
end $$;
insert into instructor_pay_records (studio_id, period_id, instructor_id, type, source_id, amount_cents, currency, basis, created_at)
values (t51('s', 1), t51('z', 1), t51('i', 1), 'conversion', t51('x', 1), 50000, 'PHP', '{}', ((owner_weeks_run(t51('s', 1), t51_w0(), -1, 4))[1] + 1)::timestamp at time zone 'Asia/Manila');
-- The signing key, and an address that goes nowhere.
do $$ declare n int; begin
  for n in 1..3 loop perform vault.create_secret(repeat('ab', 32), 'push_dispatch:' || t51('s', n)::text); end loop;
end $$;
insert into notification_config (key, value) values ('ai_run_url', 'http://127.0.0.1:9/never') on conflict (key) do update set value = excluded.value;

\echo '== 1. the choices and their figures'
select expect_num('four whole weeks are used', cardinality(owner_weeks_run(t51('s', 1), t51_w0(), -1, 4)), 4);
select expect_true('no week with Christmas or New Year in it', not exists (
  select 1 from unnest(owner_weeks_run(t51('s', 1), date '2027-02-01', -1, 8)) w where w in (date '2026-12-21', date '2026-12-28')));
select expect_text('a check skips those weeks too', (select string_agg(w::text, ' ' order by w) from unnest(owner_weeks_run(t51('s', 1), date '2026-12-14', 1, 4)) w), '2026-12-14 2027-01-04 2027-01-11 2027-01-18');
do $$ declare c jsonb := owner_choices_run(t51('s', 1), now()); e jsonb; begin
  select v into e from jsonb_array_elements(c -> 'choices') v where v ->> 'key' = 'convert';
  -- 12 people, 15 percent usual, 30 percent at best, 10 at worst, 1,000 a first purchase.
  perform expect_text('convert: 12 people x 15 points x 1,000', (e ->> 'low') || ' to ' || (e ->> 'high'), '0 to 180000');
  perform expect_text('40 people stand behind it, so the weeks that disagree make it low', e ->> 'confidence', 'low');
  perform expect_text('the marker reads as money', c #>> '{nums,first_gain}', '₱0 to ₱1,800 a month');
  perform expect_text('the usual rate', c #>> '{nums,first_rate}', '15%');
  select v into e from jsonb_array_elements(c -> 'choices') v where v ->> 'key' = 'coach:holding';
  perform expect_text('holding fees: 3 x 400 a week', (e ->> 'low') || ' to ' || (e ->> 'high'), '520000 to 520000');
  perform expect_text('and it is the owner''s choice', e ->> 'needs_choice', 'true');
  select v into e from jsonb_array_elements(c -> 'choices') v where v ->> 'key' = 'winback';
  perform expect_true('nobody written to yet: an idea with no figure', e is not null and not e ? 'high' and not e ? 'confidence');
  select v into e from jsonb_array_elements(c -> 'choices') v where v ->> 'key' = 'price';
  perform expect_true('a price change is always an idea', e is not null and not e ? 'high');
  c := owner_choices_run(t51('s', 2), now());
  perform expect_num('a studio with no history gets no figure at all', (select count(*) from jsonb_array_elements(c -> 'choices') v where v ? 'high'), 0);
end $$;

\echo '== 2. the weekly review'
select expect_true('it is not run before 5:00 on Monday', sweep_owner_reviews((t51_w0()::timestamp + interval '4 hours 50 min') at time zone 'Asia/Manila') is not null
  and not exists (select 1 from owner_reviews where studio_id = t51('s', 1)));
select sweep_owner_reviews(((t51_w0() + 1)::timestamp + interval '9 hours') at time zone 'Asia/Manila');
select expect_num('nor on a Tuesday', (select count(*) from owner_reviews where studio_id = t51('s', 1)), 0);
select expect_true('it starts for the studio', (owner_review_start_run(t51('s', 1), 'timed') ->> 'ok')::boolean);
select expect_text('once a week', owner_review_start_run(t51('s', 1), 'timed') ->> 'reason', 'already_run');
select expect_text('it waits for the AI', (t51_review()).status, 'pending');
select expect_num('the list stands meanwhile, in the app''s own words', (select count(*) from owner_actions where studio_id = t51('s', 1) and status = 'open' and words = 'written'), 5);
select expect_true('never more than two of a kind', not exists (select 1 from owner_actions where studio_id = t51('s', 1) and status = 'open' group by kind having count(*) > 2));
select expect_num('one Opus call in the log', (select count(*) from ai_usage_log where studio_id = t51('s', 1) and feature = 'weekly_review' and model = 'claude-opus-5-5'), 1);
do $$ declare t text := owner_review_input_run(t51_review())::text; q text; begin
  perform expect_true('no member, coach or address goes to the AI', t !~* 'zaldana|quimby|corazon|coachname|olive|@');
  perform expect_true('nor any id', t !~ '[0-9a-f]{8}-[0-9a-f]{4}');
  perform expect_true('the choices and their markers do', t like '%first_gain%' and t like '%[new_free]%');
  select convert_from(body, 'UTF8') into q from net.http_request_queue order by id desc limit 1;
  perform expect_true('the request, when still queued, names nobody either', q is null or q !~* 'zaldana|quimby|corazon|coachname');
end $$;

\echo '== 3. the answer, checked number by number'
select t51_answer(1, jsonb_build_object('summary', 'You had [new_free] new people. Income will hit 999,999 soon.', 'actions', jsonb_build_array(
  t51_act('convert', 'conversion', 'Write to your newest guests', '[new_free] people came free — and have not bought. The usual rate is [first_rate].'),
  t51_act('winback', 'retention', 'Ask your quiet members back', '[lapsed] people stopped coming. You will earn 45,000 from this.'),
  t51_act('coach:holding', 'coach', 'Cut twelve core classes', 'Nobody booked [held_classes] of them.', 'Open class 7 of 12.', 'schedule', 'page'),
  t51_act('new', 'pricing', 'Add a lunchtime pass for offices', 'Midday seats stay empty.', 'Open Plans.', 'plans', 'page'),
  t51_act('new', 'pricing', 'Offer a family bundle', 'It brings [made_up] a month.', 'Open Plans.', 'plans', 'page'),
  t51_act('post', 'promo', 'Post the quiet hours', 'Most seats are free.', 'Open Schedule posts.', 'posts', 'post'))));
select expect_text('the review is ready', (t51_review()).status, 'ready');
select expect_text('the invented figure in the summary is gone', (t51_review()).summary, 'You had 12 new people.');
select expect_text('a marker becomes the app''s figure, and the dash goes', (select why from owner_actions where studio_id = t51('s', 1) and key = 'convert' and status = 'open'),
  '12 people came free, and have not bought. The usual rate is 15%.');
select expect_text('its gain is the app''s', t51_gain(1, 'convert'), '0 to 180000');
select expect_true('an invented figure is cut out and the action is an idea', (select why like '% people stopped coming.' and gain_high_cents is null and confidence is null
  from owner_actions where studio_id = t51('s', 1) and key = 'winback' and status = 'open'));
select expect_true('a typed number word in a title brings back the app''s title, and takes the gain away', (select title = 'Look at the core classes nobody books' and gain_high_cents is null
  from owner_actions where studio_id = t51('s', 1) and key = 'coach:holding' and status = 'open'));
select expect_text('a step with typed numbers is replaced by the app''s', (select steps #>> '{0,page}' from owner_actions where studio_id = t51('s', 1) and key = 'coach:holding' and status = 'open'), 'growth');
select expect_true('an idea of its own has no figure', (select gain_high_cents is null and words = 'ai' from owner_actions where studio_id = t51('s', 1) and title = 'Add a lunchtime pass for offices' and status = 'open'));
select expect_num('an idea resting on a marker that does not exist is dropped', (select count(*) from owner_actions where title = 'Offer a family bundle'), 0);
select expect_num('five at most', (select count(*) from owner_actions where studio_id = t51('s', 1) and status = 'open'), 5);
select expect_true('what was cut is kept for checking', (t51_review()).removed::text like '%999,999%' and (t51_review()).removed::text like '%45,000%');
select expect_true('no action holds a digit the app did not work out', not exists (
  select 1 from owner_actions a cross join lateral unnest(narrative_numbers(a.title || ' ' || a.why)) n
   where a.studio_id = t51('s', 1) and a.status = 'open' and a.words = 'ai'
     and n not in (select unnest(narrative_numbers(e.value)) from jsonb_each_text((t51_review()).facts -> 'nums') e)));
do $$ declare w record; begin
  select * into w from owner_words_run('About [a]% of [b].', '{"a":"15%","b":"₱1,800"}');
  perform expect_text('a doubled percent sign is tidied', w.words, 'About 15% of ₱1,800.');
  select * into w from owner_words_run('Two people said so. All good.', '{}');
  perform expect_true('a typed small count goes, and the rest stays', w.words = 'All good.' and not w.bad);
  select * into w from owner_words_run('[n] people came in the last two weeks and have not bought. They have been away for four weeks.', '{"n":"11"}');
  perform expect_text('the app''s own spans of time stay', w.words, '11 people came in the last two weeks and have not bought. They have been away for four weeks.');
  select * into w from owner_words_run('Four weeks from now three people will buy.', '{}');
  perform expect_true('any other small count still goes', w.words is null);
  select * into w from owner_words_run('Earn fifty percent more.', '{}');
  perform expect_true('an invented number in words goes too', w.words is null and w.bad);
end $$;

-- The totals are the money chart's: a bonus paid outside the classes counts.
do $$ begin
  perform expect_text('the review and the projection rest on the same result', fmt_money(abs((t51_as(1, format('select owner_actions_list(%L)', t51('s', 1))) #>> '{projection,base_cents}')::bigint)::int, 'PHP'),
    (t51_review()).facts #>> '{nums,net_month}');
end $$;
begin;
do $$ declare w date; v uuid; b uuid; i int; f jsonb; o jsonb; begin
  foreach w in array owner_weeks_run(t51('s', 1), t51_w0(), -1, 4) loop  -- an hour that earns
    v := t51_occ(w + 4, 18, 8, 90000);
    for i in 1..8 loop
      insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at) values (t51('s', 1), v, t51('m', i), 'attended', 'drop_in', (w::timestamp) at time zone 'Asia/Manila') returning id into b;
      insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, paid_at) values (t51('s', 1), t51('m', i), b, 65000, 'PHP', 'succeeded', (w::timestamp) at time zone 'Asia/Manila');
    end loop;
  end loop;
  perform demand_rollup_run(t51('s', 1));
  f := owner_chart_facts_run(t51('s', 1), now()); o := class_overview_run(t51('s', 1), now());
  raise notice 'labels %', (select jsonb_object_agg(l, n) from (select v2 ->> 'label' l, count(*) n from jsonb_array_elements(o -> 'hours') v2 group by 1) z);
  perform expect_text('the hour note counts what the map on the screen shows', (f #>> '{hours,hours_earning}') || ' and ' || (f #>> '{hours,hours_losing}'), '1 and 3');
end $$;
rollback;

\echo '== 4. skip, carry over, refresh'
select expect_text('the owner skips the first-timers: not now', t51_as(1, format('select owner_action_set(%L, ''skip'', ''not_now'')', (select id from owner_actions where studio_id = t51('s', 1) and key = 'convert' and status = 'open'))) ->> 'ok', 'true');
select expect_text('the manager says the quiet members do not suit', t51_as(2, format('select owner_action_set(%L, ''skip'', ''not_us'')', (select id from owner_actions where studio_id = t51('s', 1) and key = 'winback' and status = 'open'))) ->> 'ok', 'true');
select expect_true('a skipped idea stays away', not owner_may_offer_run(t51('s', 1), 'convert', 90000, t51_today()));
select expect_true('also when its gain doubles but by less than 500', not owner_may_offer_run(t51('s', 1), 'convert', 139000, t51_today()));
select expect_true('it returns when the gain doubles and is 500 higher', owner_may_offer_run(t51('s', 1), 'convert', 180000, t51_today()));
select expect_true('or after 8 weeks', owner_may_offer_run(t51('s', 1), 'convert', 90000, t51_today() + 57) and not owner_may_offer_run(t51('s', 1), 'convert', 90000, t51_today() + 55));
select expect_true('"does not suit us" never returns by itself', not owner_may_offer_run(t51('s', 1), 'winback', 99900000, t51_today() + 900));
select expect_num('it is on the list the owner can clear', jsonb_array_length(t51_as(1, format('select owner_actions_list(%L)', t51('s', 1))) -> 'never'), 1);
select expect_text('the owner asks for a new review', t51_as(1, format('select owner_review_refresh(%L)', t51('s', 1))) ->> 'ok', 'true');
select expect_text('while it is being written there is no second one', t51_as(1, format('select owner_review_refresh(%L)', t51('s', 1))) ->> 'reason', 'running');
select t51_answer(1, jsonb_build_object('summary', 'Fine.', 'actions', jsonb_build_array(
  t51_act('convert', 'conversion', 'Write to your newest guests', 'They came.'),
  t51_act('new', 'retention', 'Ask quiet members to come back', 'They stopped.'),
  t51_act('push', 'conversion', 'Send one push', 'It is quick.', 'Open Push.', 'push', 'push'))));
select expect_num('the skipped two did not come back, even in other words', (select count(*) from owner_actions where studio_id = t51('s', 1) and status = 'open' and (key in ('convert', 'winback') or title ilike 'ask quiet%')), 0);
select expect_true('the open ones were kept and the list filled up', (select count(*) between 4 and 5 from owner_actions where studio_id = t51('s', 1) and status = 'open')
  and exists (select 1 from owner_actions where studio_id = t51('s', 1) and status = 'open' and key = 'push') and exists (select 1 from owner_actions where studio_id = t51('s', 1) and status = 'open' and title = 'Add a lunchtime pass for offices'));
select expect_text('once a day', t51_as(1, format('select owner_review_refresh(%L)', t51('s', 1))) ->> 'reason', 'already_run');
select expect_text('the list says so', t51_as(1, format('select owner_actions_list(%L)', t51('s', 1))) ->> 'can_refresh', 'false');
select expect_text('cleared, it may be suggested again', t51_as(1, format('select owner_action_set(%L, ''clear'')', (select id from owner_actions where studio_id = t51('s', 1) and key = 'winback' and status = 'skipped'))) ->> 'ok', 'true');
select expect_true('and only then', owner_may_offer_run(t51('s', 1), 'winback', null, t51_today()));
begin;
update owner_actions set week = t51_w0() - 14 where studio_id = t51('s', 1) and key = 'post' and status = 'open';
select owner_actions_settle_run(t51('s', 1));
select expect_num('two weeks old: still there', (select count(*) from owner_actions where studio_id = t51('s', 1) and key = 'post' and status = 'open'), 1);
select expect_true('and marked as carried over', exists (select 1 from jsonb_array_elements(t51_as(1, format('select owner_actions_list(%L)', t51('s', 1))) -> 'actions') a where (a ->> 'carried')::boolean));
update owner_actions set week = t51_w0() - 21 where studio_id = t51('s', 1) and key = 'post' and status = 'open';
select owner_actions_settle_run(t51('s', 1));
select expect_num('three weeks old: it leaves as expired', (select count(*) from owner_actions where studio_id = t51('s', 1) and key = 'post' and status = 'expired'), 1);
rollback;

\echo '== 5. cap, no answer, bad answer'
insert into ai_caps (studio_id, cap_cents) values (t51('s', 3), 0) on conflict (studio_id) do update set cap_cents = 0;
select owner_review_start_run(t51('s', 3), 'timed');
select expect_text('at the cap there is no call', (t51_review(3)).error, 'ai_cap');
select expect_text('and the written list stands', (t51_review(3)).status, 'written');
select expect_true('three to five actions all the same', (select count(*) between 3 and 5 from owner_actions where studio_id = t51('s', 3) and status = 'open' and words = 'written'));
select expect_num('nothing was sent or logged', (select count(*) from ai_usage_log where studio_id = t51('s', 3)), 0);
select owner_review_start_run(t51('s', 2), 'timed');
select t51_answer(2, null, 502);
select expect_true('a failed call is tried once more', (t51_review(2)).status = 'pending' and (t51_review(2)).attempts = 2);
select t51_answer(2, null, 200, false, '{"stop_reason":"max_tokens","content":[{"type":"text","text":"{\"summary\":"}]}');
select expect_text('then the written list stands', (t51_review(2)).status, 'written');
select expect_true('with its actions', (select count(*) >= 3 from owner_actions where studio_id = t51('s', 2) and status = 'open'));

\echo '== 6. done, by itself and by hand, predicted and actual'
do $$ declare a uuid := (select id from owner_actions where studio_id = t51('s', 1) and key = 'push' and status = 'open'); c uuid; begin
  perform t51_as(1, format('select to_jsonb(1) from (select owner_action_drafted(%L, ''{"title":"Hi"}'')) x', a));
  insert into push_broadcasts (studio_id, title, body, link_url, audience, audience_label, send_at, created_by)
  values (t51('s', 1), 'Hi', 'There', 'https://x.example/', '{"kind":"everyone"}', 'Everyone', now(), t51('u', 2));
  perform owner_actions_settle_run(t51('s', 1));
  perform expect_text('a push that was sent marks itself done', (select status || ' ' || done_how from owner_actions where id = a), 'done auto');
  -- an email draft, then sent
  insert into owner_actions (studio_id, key, kind, title, why, effort, do_it, words, gain_low_cents, gain_high_cents, confidence, metric, week, due_on)
  values (t51('s', 1), 'mail-test', 'conversion', 'Mail them', 'Because.', '30m', '{"kind":"email"}', 'ai', 0, 180000, 'low', '{"kind":"first_buys"}', t51_w0(), t51_today()) returning id into a;
  insert into campaigns (studio_id, subject, body, audience, status, created_by, drafted_by_ai) values (t51('s', 1), 'Hi', 'There', '{}', 'draft', t51('u', 1), true) returning id into c;
  perform t51_as(1, format('select to_jsonb(1) from (select owner_action_drafted(%L, ''{}'', %L)) x', a, c));
  perform owner_actions_settle_run(t51('s', 1));
  perform expect_text('a draft is not done', (select status from owner_actions where id = a), 'open');
  update campaigns set status = 'sent', sent_at = now() where id = c;
  perform owner_actions_settle_run(t51('s', 1));
  perform expect_text('sent, it is', (select status || ' ' || done_how from owner_actions where id = a), 'done auto');
  perform expect_true('the four weeks before were fixed then', (select (measure_before ->> 'weeks')::int = 4 and measure_before ? 'month_cents' from owner_actions where id = a));
  -- Pretend it was done ten weeks ago: one purchase of 1,000 in the 4 weeks before, 4 after.
  update owner_actions set closed_at = now() - interval '70 days', result = null,
         measure_before = '{"month_cents": 100000, "n": 25, "enough": true}' where id = a;
  perform owner_actions_settle_run(t51('s', 1));
  perform expect_true('it is measured on four whole weeks after', (select result ? 'change_cents' and measured_at is not null
     and (result ->> 'change_cents')::bigint = (result ->> 'after_cents')::bigint - 100000 from owner_actions where id = a));
  update owner_actions set result = null, measure_before = '{"month_cents": 0, "n": 2, "enough": false}' where id = a;
  perform owner_actions_settle_run(t51('s', 1));
  perform expect_text('too few people: it says so', (select result ->> 'enough' from owner_actions where id = a), 'false');
  perform expect_text('done by hand works too', t51_as(2, format('select owner_action_set(%L, ''done'')', (select id from owner_actions where studio_id = t51('s', 1) and key = 'post' and status = 'open'))) ->> 'ok', 'true');
  update owner_actions set status = 'expired', closed_at = now() where studio_id = t51('s', 1) and status = 'open';  -- room on the list
  perform owner_review_start_run(t51('s', 1), 'asked', null, now() + interval '1 day');
  update owner_reviews set created_at = now() + interval '1 second' where studio_id = t51('s', 1) and asked_on = t51_today() + 1;
  perform expect_true('the next review is told what happened', (t51_review()).facts -> 'past' @> '[{"title": "Mail them", "what_happened": "too few to tell"}]');
end $$;
select expect_true('the projection is the last 4 weeks, and the low end is never below it',
  (select (p ->> 'low_cents')::int >= 0 and (p ->> 'high_cents')::int >= (p ->> 'low_cents')::int and jsonb_array_length(p -> 'months') = 3 and p ? 'base_cents'
     from (select t51_as(1, format('select owner_actions_list(%L)', t51('s', 1))) -> 'projection' p) x));

\echo '== 7. the notes under the charts'
do $$ declare f jsonb := owner_chart_facts_run(t51('s', 1), now()); begin
  perform expect_true('each chart has its own figures, as words', f -> 'money' ? 'money_income' and f ? 'members' and f::text !~* 'zaldana|coachname|@');
  update owner_reviews set facts = facts || jsonb_build_object('charts', f) where id = (t51_review()).id;
end $$;
select t51_answer(1, '{"notes":[{"chart":"money","text":"The last week ended with [money_result]."},{"chart":"members","text":"You gained 88 people."}]}', 200, true);
select expect_true('a good note is kept with the app''s figure', (select note like 'The last week ended with a % of ₱%.' from owner_chart_notes where studio_id = t51('s', 1) and chart = 'money'));
select expect_num('a note with an invented figure is not', (select count(*) from owner_chart_notes where studio_id = t51('s', 1) and chart = 'members'), 0);
select expect_true('the owner reads it', t51_as(1, format('select owner_chart_notes_list(%L)', t51('s', 1))) ? 'money');

\echo '== 8. the Monday block'
do $$ declare b jsonb := owner_monday_block_run(t51('s', 1), t51_w0()); t jsonb := owner_monday_block_run(t51('s', 1), t51_w0() + 1); begin
  perform expect_true('the actions, numbered, and last week', b ->> 'actions_text' like E'This week''s actions\n1. %' and b ->> 'actions_text' like E'%Last week''s results\nClasses brought in ₱%');
  perform expect_true('three at most', b ->> 'actions_text' !~ E'\n4\\. ');
  perform expect_true('the same in the html part', b ->> 'actions_html' like '<p>This week''s actions</p>%');
  perform expect_true('names nobody', b::text !~* 'zaldana|quimby|coachname');
  perform expect_text('nothing on a Tuesday', (t ->> 'actions_text') || (t ->> 'actions_html'), '');
end $$;
select expect_text('a studio at the AI cap still gets its three', (select count(*)::text from regexp_matches(owner_monday_block_run(t51('s', 3), t51_w0()) ->> 'actions_text', E'\n[123]\\. ', 'g')), '3');
select expect_num('the summary has one place for it', (select count(*) from notification_templates where key = 'owner_daily_check'
  and text_body like E'%{deciding_text}\n\n{actions_text}\n\nNeeds your attention%' and html_body like '%{deciding_html}{actions_html}<p>Needs your attention%'), 1);
do $$ declare r record; begin
  select * into r from render_email(t51('s', 1), 'owner_daily_check', 'staff', 'x', (select text_body from notification_templates where key = 'owner_daily_check'), '<p></p>',
    jsonb_build_object('actions_text', owner_monday_block_run(t51('s', 1), t51_w0()) ->> 'actions_text', 'deciding_text', '', 'schedule_text', 'S', 'attention_text', 'A', 'dashboard_url', 'https://x.example/'), 'Olive', 'owner');
  perform expect_true('the email reads in order', r.text_body like E'%Today''s schedule\nS\n\nThis week''s actions\n1. %Needs your attention\nA%');
end $$;

\echo '== 9. who may'
do $$ declare a uuid := (select id from owner_actions where studio_id = t51('s', 1) order by created_at, id limit 1); w int; f text; begin
  foreach w in array array[3, 4, 5, 6] loop
    foreach f in array array['owner_actions_list', 'owner_review_refresh', 'owner_chart_notes_list'] loop
      perform expect_text(format('person %s may not call %s', w, f), t51_as(w, format('select %I(%L)', f, t51('s', 1))) ->> 'err', 'PT403');
    end loop;
    perform expect_text(format('person %s cannot close an action', w), t51_as(w, format('select owner_action_set(%L, ''done'')', a)) ->> 'err', 'PT404');
    perform expect_true(format('person %s reads no action', w), t51_as(w, format('select owner_action_get(%L)', a)) is null);
    perform expect_text(format('person %s cannot draft', w), t51_as(w, format('select ai_call_begin(%L, ''action_draft'', 100)', t51('s', 1))) ->> 'err', 'PT403');
  end loop;
  perform expect_text('a manager can draft', t51_as(2, format('select ai_call_begin(%L, ''action_draft'', 100)', t51('s', 1))) ->> 'ok', 'true');
  foreach f in array array['owner_reviews', 'owner_actions', 'owner_chart_notes'] loop
    perform expect_text(format('%s is closed to a signed-in owner directly', f), t51_as(1, format('select to_jsonb(count(*)) from %I', f)) ->> 'err', '42501');
  end loop;
  foreach f in array array['owner_choices_run(uuid,timestamptz)', 'owner_review_start_run(uuid,text,uuid,timestamptz)', 'owner_review_apply_run(uuid,jsonb)', 'owner_people_run(uuid,timestamptz)'] loop
    perform expect_true(f || ' is internal', not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'));
  end loop;
end $$;
select expect_num('anon reaches exactly sixteen functions', (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
  and p.proname !~ '^(expect_|t51)'), 16);
select expect_num('no new schedule', (select count(*) from cron.job where command like '%owner_review%' or command like '%owner_action%'), 0);

\echo '== 10. nothing was sent or changed'
select expect_num('no message to anybody', (select count(*) from notifications where studio_id in (t51('s', 1), t51('s', 2), t51('s', 3)) and template_key <> 'campaign'), 0);
select expect_num('no class moved', (select count(*) from class_occurrences where studio_id = t51('s', 1) and status = 'cancelled'), 0);
\echo 'weekly_actions_test: done'
