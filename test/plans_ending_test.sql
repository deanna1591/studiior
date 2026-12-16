-- =============================================================================
-- Decision 149 (b): the list of plans ending soon, its email, the facts a draft may
-- use, and where each Do it now goes. UUID space 1540. After `supabase db reset`. Sends nothing.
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


create or replace function t54(k text, n int default 0) returns uuid language sql immutable as $$
  select ('15400000-0000-0000-' || lpad(to_hex(ascii(k)), 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
create or replace function t54_as(who int, sql text) returns jsonb language plpgsql as $$
declare v jsonb; begin
  perform set_config('request.jwt.claims', json_build_object('sub', t54('u', who), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into v; exception when others then v := jsonb_build_object('err', sqlstate); end;
  reset role; perform set_config('request.jwt.claims', '', true);
  return v; end $$;
-- Days from today in Manila.
create or replace function t54_d(n int) returns date language sql stable as $$ select (now() at time zone 'Asia/Manila')::date + n $$;
create or replace function t54_next() returns date language sql stable as $$ select (date_trunc('month', t54_d(0)) + interval '1 month')::date $$;
create or replace function t54_ms(n int, member int, plan int, ends date, st text default 'active', price int default 100000, renew boolean default false, comp boolean default false) returns void language sql as $$
  insert into memberships (id, studio_id, member_id, plan_id, status, starts_on, expires_on, credits_remaining, price_cents, currency, auto_renew, complimentary)
  values (t54('h', n), t54('s', 1), t54('m', member), t54('p', plan), st::membership_status, t54_d(-30), ends, case when plan = 1 then 1 end, price, 'PHP', renew, comp) $$;
create or replace function t54_list() returns jsonb language sql as $$ select t54_as(1, format('select plans_ending(%L)', t54('s', 1))) -> 'rows' $$;
create or replace function t54_who() returns text language sql as $$ select string_agg(r ->> 'first_name', ',' order by o) from jsonb_array_elements(t54_list()) with ordinality x(r, o) $$;
create or replace function t54_fact(k text) returns text language sql as $$ select t54_as(3, format('select draft_facts(%L)', t54('s', 1))) ->> k $$;

insert into auth.users (id) select t54('u', n) from generate_series(1, 6) n;
insert into profiles (id, email, full_name) select t54('u', n), 'u' || n || '@1540.example', 'Person ' || n from generate_series(1, 6) n;
insert into studios (id, name, slug, timezone, currency, country, status)
select t54('s', s), 'End Studio ' || s, '1540-end-' || s, 'Asia/Manila', 'PHP', 'PH', 'active' from generate_series(1, 2) s;
insert into studio_settings (studio_id) select t54('s', s) from generate_series(1, 2) s;
update studio_settings set booking_window_days = 90, publication_enabled = true where studio_id = t54('s', 1);
insert into studio_staff (studio_id, user_id, email, role, status) values
  (t54('s', 1), t54('u', 1), 'u1@1540.example', 'owner', 'active'), (t54('s', 1), t54('u', 2), 'u2@1540.example', 'manager', 'active'),
  (t54('s', 1), t54('u', 3), 'u3@1540.example', 'front_desk', 'active'), (t54('s', 1), t54('u', 4), 'u4@1540.example', 'instructor', 'active'),
  (t54('s', 2), t54('u', 6), 'u6@1540.example', 'owner', 'active');
insert into locations (id, studio_id, name, is_primary) values (t54('l'), t54('s', 1), 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values (t54('r'), t54('s', 1), t54('l'), 'Room', 8);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (t54('t', 1), t54('s', 1), 'Reformer FLOW', 50, 6), (t54('t', 2), t54('s', 1), 'Mat', 50, 6);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, billing_interval) values
  (t54('p', 1), t54('s', 1), 'Five Pack', 'class_pack', 100000, 'PHP', 5, null), (t54('p', 2), t54('s', 1), 'Monthly', 'recurring', 100000, 'PHP', null, 'month'),
  (t54('p', 3), t54('s', 1), 'One Class', 'drop_in', 100000, 'PHP', 1, null);
insert into members (id, studio_id, first_name, last_name, email, phone, status, marketing_opt_in)
select t54('m', n), t54('s', 1), chr(64 + n), 'Member', 'm' || n || '@1540.example', '+63 917 000 00' || n, 'active', true from generate_series(1, 9) n;

\echo '== 1. who is on the list, and in what order'
select expect_num('nobody yet', jsonb_array_length(t54_list()), 0);
select t54_ms(1, 1, 1, t54_d(9));
select t54_ms(2, 2, 2, t54_d(3));
select t54_ms(3, 3, 1, t54_d(30));
select t54_ms(4, 4, 1, t54_d(31));
select t54_ms(5, 5, 1, t54_d(-1));
select t54_ms(6, 6, 3, t54_d(5));
select t54_ms(7, 7, 1, t54_d(5), 'cancelled');
select t54_ms(8, 8, 1, t54_d(5), 'active', 0);
select t54_ms(9, 9, 1, t54_d(5), 'active', 100000, false, true);
select expect_text('paid plans that end in 30 days, earliest first', t54_who(), 'B,A,C');
select expect_text('with the plan, the day, what is left and how to reach them',
  (t54_list() -> 1) ->> 'plan' || ' ' || ((t54_list() -> 1) ->> 'ends_on' = t54_d(9)::text)::text || ' ' || ((t54_list() -> 1) ->> 'left') || ' ' || ((t54_list() -> 1) ->> 'phone') || ' ' || ((t54_list() -> 1) ->> 'email'),
  'Five Pack true 1 +63 917 000 001 m1@1540.example');
select expect_true('a monthly plan has no classes to count', (t54_list() -> 0) ->> 'left' is null);
select expect_true('nobody is marked yet', not jsonb_path_exists(t54_list(), '$[*] ? (@.next != null)'));
select t54_ms(10, 1, 1, t54_d(60));
select expect_text('one who has the next plan is marked', (t54_list() -> 1) ->> 'next', 'has_next');
update memberships set auto_renew = true where id = t54('h', 2);
select expect_text('and one whose plan renews by itself', (t54_list() -> 0) ->> 'next', 'renews');
update members set is_test_account = true where id = t54('m', 3);
select expect_text('a test account is not on it', t54_who(), 'B,A');
update members set is_test_account = false where id = t54('m', 3);
update memberships set expires_on = t54_d(3) where id in (t54('h', 1), t54('h', 3));
select expect_text('the same day, by name', t54_who(), 'A,B,C');

\echo '== 2. who may see it'
select expect_num('owner and manager read it', (select count(*) from unnest(array[1, 2]) w where jsonb_typeof(t54_as(w, format('select plans_ending(%L)', t54('s', 1))) -> 'rows') = 'array'), 2);
select expect_num('front desk, coach, stranger and another owner do not', (select count(*) from unnest(array[3, 4, 5, 6]) w where t54_as(w, format('select plans_ending(%L)', t54('s', 1))) ->> 'err' = 'PT403'), 4);
select expect_num('the facts are for the desk and up', (select count(*) from unnest(array[1, 2, 3]) w where t54_as(w, format('select draft_facts(%L)', t54('s', 1))) ->> 'err' is null), 3);
select expect_num('and for nobody else', (select count(*) from unnest(array[4, 5, 6]) w where t54_as(w, format('select draft_facts(%L)', t54('s', 1))) ->> 'err' = 'PT403'), 3);

\echo '== 3. what a draft may say'
create or replace function t54_class(n int, d date, cap int, ty int default 1, priv boolean default false) returns void language sql as $$
  insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, starts_at, ends_at, status, is_private)
  values (t54('o', n), t54('s', 1), t54('l'), t54('t', ty), t54('r'), 'Class', cap, (d + time '23:00') at time zone 'Asia/Manila', (d + time '23:50') at time zone 'Asia/Manila', 'scheduled', priv) $$;
select expect_true('no classes, nothing to say', t54_fact('places') is null and t54_fact('month') is null);
select t54_class(1, t54_next(), 6);
select expect_text('every class the same size, all on the reformer', t54_fact('places'), '6 reformers');
select expect_true('next month is not published, so it is not open', t54_fact('month') is null);
insert into schedule_publications (studio_id, month, published_at) values (t54('s', 1), t54_next(), now());
select expect_text('published and bookable, so it is', t54_fact('month'), btrim(to_char(t54_next(), 'Month')));
update studio_settings set booking_window_days = 0 where studio_id = t54('s', 1);
select expect_true('members cannot book that far yet, so it is not', t54_fact('month') is null);
update studio_settings set booking_window_days = 90 where studio_id = t54('s', 1);
select t54_class(2, t54_next() + 1, 1, 1, true);
select expect_text('a private class does not count', t54_fact('places'), '6 reformers');
select t54_class(3, t54_next() + 2, 6, 2);
select expect_text('not all on the reformer, so places', t54_fact('places'), '6 places');
select t54_class(4, t54_next() + 3, 8);
select expect_true('two sizes, so no figure', t54_fact('places') is null);

\echo '== 4. the email to the ones ticked: a test, then approve and send'
create or replace function t54_send(who int, n int) returns jsonb language sql as $$
  select t54_as(who, format('select retention_group_send(%L, %L, %L, %L, %L, %L, %L, %L, true, null)', t54('z', n), t54('s', 1), 'ending', array[t54('m', 1), t54('m', 2)], '{first_name}, hello', 'Hi', '<p>Hi</p>', 'Hi')) $$;
select expect_num('two people to look over', (select jsonb_array_length(t54_as(2, format('select retention_group_open(%L, %L, %L)', t54('s', 1), array[t54('m', 1), t54('m', 2)], 'expiring')) -> 'people')), 2);
select expect_true('with nobody named it answers with the offer only', (select a ->> 'err' is null and jsonb_array_length(a -> 'people') = 0 and a ? 'offer' from t54_as(2, format('select retention_group_open(%L, %L::uuid[], %L)', t54('s', 1), '{}', 'expiring')) a));
select expect_num('nothing is sent or saved by looking', (select count(*) from campaigns where studio_id = t54('s', 1)) + (select count(*) from notifications where studio_id = t54('s', 1) and template_key = 'campaign') + (select count(*) from member_contacts where studio_id = t54('s', 1)), 0);
select expect_num('front desk, coach, stranger and another owner cannot send', (select count(*) from unnest(array[3, 4, 5, 6]) w where t54_send(w, 1) ->> 'err' = 'PT403'), 4);
select expect_text('approved', t54_send(1, 1) ->> 'count', '2');
select expect_text('listed by its group', (select picked_group || ' ' || recipient_count from campaigns where id = t54('z', 1)), 'ending 2');
select expect_num('each marked as contacted about a plan ending', (select count(*) from member_contacts where studio_id = t54('s', 1) and situation = 'expiring' and method = 'email'), 2);
select expect_text('a second tap sends nothing', t54_send(1, 1) ->> 'err', 'PT409');

\echo '== 5. where the action goes'
select expect_text('the action about plans ending opens its list', (select jsonb_path_query_first(owner_choices_run(t54('s', 1), now()), '$.** ? (@.key == "renewal").do_it.page') #>> '{}'), 'ending');
select expect_num('the AI is told about that page, and may choose it', (position('ending (Plans ending soon' in owner_review_prompt()) > 0)::int + (owner_review_schema()::text like '%"ending"%')::int, 2);

\echo '== 6. the surface'
select expect_num('nothing new for a visitor', (select count(*) from pg_proc where proname in ('plans_ending', 'draft_facts') and has_function_privilege('anon', oid, 'execute')), 0);
\echo 'plans_ending_test: done'
