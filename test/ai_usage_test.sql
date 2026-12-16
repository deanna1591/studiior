-- =============================================================================
-- Decision 150 (parts 2 to 4): the AI usage log, the monthly cap, the timed calls
-- through the app server. UUID space 1500. After `supabase db reset`. No real
-- call: the app server's address is a dead local one and answers are typed in.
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
create or replace function expect_refusal(label text, code text, sql text)
returns void language plpgsql as $$ begin
  begin execute sql; raise exception 'FAIL  %  expected %, no error', label, code;
  exception when others then
    if sqlstate = code then raise notice 'PASS  %  (% %)', label, code, sqlerrm;
    else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if; end; end $$;

create or replace function t50(k text, n int default 0) returns uuid language sql immutable as $$
  select ('15000000-0000-0000-' || lpad(to_hex(ascii(k)), 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
-- One statement as a signed-in person, rolled back to nobody after.
create or replace function t50_as(who int, sql text) returns jsonb language plpgsql as $$
declare v jsonb; begin
  perform set_config('request.jwt.claims', json_build_object('sub', t50('u', who), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into v; exception when others then v := jsonb_build_object('err', sqlstate); end;
  reset role; perform set_config('request.jwt.claims', '', true);
  return v; end $$;

insert into auth.users (id) select t50('u', n) from generate_series(1, 5) n;
insert into profiles (id, email, full_name) values
  (t50('u', 1), 'own@1500.example', 'Olive Owner'), (t50('u', 2), 'man@1500.example', 'Max Manager'),
  (t50('u', 3), 'fd@1500.example', 'Fran Desk'), (t50('u', 4), 'other@1500.example', 'Other Owner'), (t50('u', 5), 'none@1500.example', 'No Body');
insert into studios (id, name, slug, timezone, currency, country, status)
select t50('s', s), 'AI Studio ' || s, '1500-ai-' || s, 'Asia/Manila', 'PHP', 'PH', 'active' from generate_series(1, 3) s;
insert into studio_settings (studio_id) select t50('s', s) from generate_series(1, 3) s;
insert into studio_staff (studio_id, user_id, email, role, status) values
  (t50('s', 1), t50('u', 1), 'own@1500.example', 'owner', 'active'), (t50('s', 1), t50('u', 2), 'man@1500.example', 'manager', 'active'),
  (t50('s', 1), t50('u', 3), 'fd@1500.example', 'front_desk', 'active'), (t50('s', 2), t50('u', 4), 'other@1500.example', 'owner', 'active');
insert into notification_config (key, value) values ('ai_run_url', 'http://127.0.0.1:9/never')
  on conflict (key) do update set value = excluded.value;

\echo '== 1. the key is out of reach'
select expect_num('the function that read the key is gone', (select count(*) from pg_proc where proname = 'anthropic_api_key'), 0);
select expect_num('no database function names the AI or its key header', (select count(*) from pg_proc
  where pronamespace = 'public'::regnamespace and (prosrc ilike '%anthropic%' or prosrc ilike '%x-api-key%')), 0);
select expect_num('and no setting holds the AI address', (select count(*) from dashboard_ai_config where value ilike '%anthropic%'), 0);

\echo '== 2. the arithmetic and the models'
select expect_num('1,000 in and 500 out on the small model is 350 millionths', ai_cost_micros_run('claude-haiku-5-5', 1000, 500), 350);
select expect_num('the same on the strong model is 14,000', ai_cost_micros_run('claude-opus-5-5', 1000, 500), 14000);
select expect_num('a part of a millionth rounds up', ai_cost_micros_run('claude-haiku-5-5', 1, 0), 1);
select expect_text('daily sentences use the small model', (select model from ai_features where feature = 'daily_sentence'), 'claude-haiku-5-5');
select expect_text('the weekly review and Ask use the strong one',
  (select string_agg(distinct model, ',') from ai_features where feature in ('weekly_summary', 'weekly_review', 'ask_studio')), 'claude-opus-5-5');
select expect_text('drafts and designs stay on Sonnet 5.5',
  (select string_agg(distinct model, ',') from ai_features where feature in ('retention_draft', 'brand_kit', 'post_edit')), 'claude-sonnet-5-5');

\echo '== 3. the cap'
select expect_num('20 dollars when nobody has set one', (ai_month_run(t50('s', 1)) ->> 'cap_cents')::int, 2000);
select expect_text('a manager reads the line', t50_as(2, format('select ai_usage(%L)', t50('s', 1))) ->> 'can_change', 'false');
select expect_text('the owner may change it', t50_as(1, format('select ai_usage(%L)', t50('s', 1))) ->> 'can_change', 'true');
select expect_text('front desk may not read it', t50_as(3, format('select ai_usage(%L)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('nor a person of no studio', t50_as(5, format('select ai_usage(%L)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('nor the owner of another', t50_as(4, format('select ai_usage(%L)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('a manager may not set it', t50_as(2, format('select ai_cap_set(%L, 5000)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('nor front desk', t50_as(3, format('select ai_cap_set(%L, 5000)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('nor another owner', t50_as(4, format('select ai_cap_set(%L, 5000)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('nor a manager through the table', coalesce(t50_as(2, format(
  'insert into ai_caps (studio_id, cap_cents) values (%L, 9000) returning to_jsonb(cap_cents)', t50('s', 1))) ->> 'err', 'saved'), '42501');
select expect_text('over 100 dollars is refused', t50_as(1, format('select ai_cap_set(%L, 10001)', t50('s', 1))) ->> 'err', 'PT400');
select expect_text('so is less than nothing', t50_as(1, format('select ai_cap_set(%L, -1)', t50('s', 1))) ->> 'err', 'PT400');
select expect_text('and no amount at all', t50_as(1, format('select ai_cap_set(%L, null)', t50('s', 1))) ->> 'err', 'PT400');
select expect_text('the owner sets 10 cents', t50_as(1, format('select ai_cap_set(%L, 10)', t50('s', 1))) ->> 'cap_cents', '10');
select expect_text('and it is in the audit log', (select (before ->> 'cap_cents') || ' to ' || (after ->> 'cap_cents')
  from audit_logs where studio_id = t50('s', 1) and action = 'ai_cap.changed'), '2000 to 10');

\echo '== 4. a call from a screen: set aside, then the real cost'
create temp table c50 (n int, j jsonb);
grant all on c50 to authenticated;
insert into c50 select 1, t50_as(3, format('select ai_call_begin(%L, ''post_edit'', 1000)', t50('s', 1)));
select expect_text('front desk may edit a post', (select j ->> 'model' from c50 where n = 1), 'claude-sonnet-5-5');
select expect_num('the most it can cost is set aside: 1,000 in and 4,000 out', (select cost_micros from ai_usage_log where id = (select (j ->> 'id')::uuid from c50 where n = 1)), 42000);
select expect_text('front desk may not learn the brand', t50_as(3, format('select ai_call_begin(%L, ''brand_kit'', 1)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('a stranger may start nothing', t50_as(5, format('select ai_call_begin(%L, ''post_edit'', 1)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('nobody starts a timed one by hand', t50_as(1, format('select ai_call_begin(%L, ''daily_sentence'', 1)', t50('s', 1))) ->> 'err', 'PT403');
select expect_text('another studio may not close it', t50_as(4, format('select to_jsonb(ai_call_finish(%L, true, 1, 1, null)::text)', (select j ->> 'id' from c50 where n = 1))) ->> 'err', 'PT403');
select t50_as(3, format('select to_jsonb(ai_call_finish(%L, true, 800, 300, null)::text)', (select j ->> 'id' from c50 where n = 1)));
select expect_text('closed with its tokens and its cost', (select concat_ws(' ', status, input_tokens, output_tokens, cost_micros, error)
  from ai_usage_log where id = (select (j ->> 'id')::uuid from c50 where n = 1)), 'ok 800 300 4600');
select t50_as(3, format('select to_jsonb(ai_call_finish(%L, true, 1, 1, null)::text)', (select j ->> 'id' from c50 where n = 1)));
select expect_num('and only once', (select cost_micros from ai_usage_log where id = (select (j ->> 'id')::uuid from c50 where n = 1)), 4600);

-- Two at once: the second sees what the first set aside.
insert into c50 select 2, t50_as(3, format('select ai_call_begin(%L, ''post_edit'', 1000)', t50('s', 1)));
insert into c50 select 3, t50_as(3, format('select ai_call_begin(%L, ''post_edit'', 1000)', t50('s', 1)));
insert into c50 select 4, t50_as(3, format('select ai_call_begin(%L, ''post_edit'', 1000)', t50('s', 1)));
select expect_text('two fit under 10 cents', (select string_agg(j ->> 'ok', ' ' order by n) from c50 where n in (2, 3)), 'true true');
select expect_text('the third does not', (select (j ->> 'ok') || ' ' || (j ->> 'reason') from c50 where n = 4), 'false ai_cap');
select expect_num('a refused call leaves no row', (select count(*) from ai_usage_log where studio_id = t50('s', 1)), 3);
select t50_as(3, format('select to_jsonb(ai_call_finish(%L, false, null, null, ''ai_500'')::text)', (select j ->> 'id' from c50 where n = 2)));
select expect_text('an error at the AI is logged and costs nothing', (select concat_ws(' ', status, cost_micros, error) from ai_usage_log
  where id = (select (j ->> 'id')::uuid from c50 where n = 2)), 'failed 0 ai_500');
select t50_as(3, format('select to_jsonb(ai_call_finish(%L, false, null, null, ''timeout'')::text)', (select j ->> 'id' from c50 where n = 3)));
select expect_text('one with no answer may have been charged, so it keeps the amount', (select concat_ws(' ', status, cost_micros, error) from ai_usage_log
  where id = (select (j ->> 'id')::uuid from c50 where n = 3)), 'failed 42000 timeout');
select expect_text('once reached, every call waits, even a small one', t50_as(3, format('select ai_call_begin(%L, ''post_edit'', 0)', t50('s', 1))) ->> 'reason', 'ai_cap');
select expect_text('the line says so, with the count and the sum', (select concat_ws(' ', j ->> 'paused', j ->> 'calls', j ->> 'spent_micros')
  from (select t50_as(2, format('select ai_usage(%L)', t50('s', 1))) j) x), 'true 3 46600');
select expect_text('another studio is not affected', ai_call_begin_run(t50('s', 2), 'check', 10) ->> 'ok', 'true');

\echo '== 5. the morning summary says it once'
update ai_caps set capped_at = (studio_today(t50('s', 1)) + time '06:00') at time zone 'Asia/Manila' where studio_id = t50('s', 1);
select expect_num('reached before 7:00 today: today says it', (select count(*) from jsonb_array_elements_text(daily_money_check(t50('s', 1)) -> 'items') i where i like 'AI reached its $0.10%'), 1);
update ai_caps set capped_at = capped_at + interval '2 hours' where studio_id = t50('s', 1);
select expect_num('reached after 7:00: not today', (select count(*) from jsonb_array_elements_text(daily_money_check(t50('s', 1)) -> 'items') i where i like 'AI reached%'), 0);
update ai_caps set capped_at = capped_at - interval '1 day' where studio_id = t50('s', 1);
select expect_num('but the next morning', (select count(*) from jsonb_array_elements_text(daily_money_check(t50('s', 1)) -> 'items') i where i like 'AI reached%'), 1);
update ai_caps set capped_at = capped_at - interval '1 day' where studio_id = t50('s', 1);
select expect_num('and never again', (select count(*) from jsonb_array_elements_text(daily_money_check(t50('s', 1)) -> 'items') i where i like 'AI reached%'), 0);

\echo '== 6. a new month, a new cap, AI off'
select expect_num('in the next month the count starts again', (ai_month_run(t50('s', 1), now() + interval '1 month') ->> 'calls')::int, 0);
insert into ai_usage_log (studio_id, feature, model, cost_micros, status, created_at) values
  (t50('s', 3), 'check', 'claude-haiku-5-5', 100, 'ok', '2026-04-30 15:59:59+00'), (t50('s', 3), 'check', 'claude-haiku-5-5', 20, 'ok', '2026-04-30 16:00:00+00');
select expect_text('the month turns at midnight in Manila, not in UTC', (select concat_ws(' ', j ->> 'month', j ->> 'spent_micros', j ->> 'resumes_on')
  from (select ai_month_run(t50('s', 3), '2026-04-30 17:00+00') j) x), '2026-05-01 20 2026-06-01');
update ai_caps set capped_at = now() where studio_id = t50('s', 1);
select expect_text('a higher cap lifts the pause at once', t50_as(1, format('select ai_cap_set(%L, 2000)', t50('s', 1))) ->> 'paused', 'false');
select expect_text('and calls run again', t50_as(3, format('select ai_call_begin(%L, ''post_edit'', 10)', t50('s', 1))) ->> 'ok', 'true');
select expect_text('0 turns AI off', t50_as(4, format('select ai_cap_set(%L, 0)', t50('s', 2))) ->> 'paused', 'true');
select expect_text('so nothing runs', ai_call_begin_run(t50('s', 2), 'check', 10) ->> 'reason', 'ai_cap');
select expect_num('and no summary line nags about it', (select count(*) from ai_caps where studio_id = t50('s', 2) and capped_at is not null), 0);

\echo '== 7. the timed sentences go to the app server'
-- Give studio 1 something to say: one plan paid for this month.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, status)
  values (t50('p', 1), t50('s', 1), 'Five Pack', 'class_pack', 450000, 'PHP', 5, 'active');
insert into members (id, studio_id, first_name, last_name, email, status) values (t50('m', 1), t50('s', 1), 'Ana', 'A', 'ana@1500.example', 'active');
insert into payments (studio_id, member_id, amount_cents, currency, status, method, paid_at)
  values (t50('s', 1), t50('m', 1), 450000, 'PHP', 'succeeded', 'cash', now() - interval '2 days');
select set_config('t50.n', queue_dashboard_narrative(t50('s', 1), 'revenue')::text, false);
select expect_text('not connected is an ordinary state', (select status || ': ' || error from dashboard_narratives where id = current_setting('t50.n')::uuid),
  'failed: This studio is not connected to the app server. The written figures stand.');
select t50_as(1, format('select to_jsonb(set_push_dispatch_key(%L, repeat(''cd'', 32))::text)', t50('s', 1)));

begin;
select set_config('t50.n', queue_dashboard_narrative(t50('s', 1), 'revenue')::text, true);
select expect_text('connected: it waits for an answer', (select status || ' ' || model from dashboard_narratives where id = current_setting('t50.n')::uuid), 'pending claude-haiku-5-5');
create temp table q50 as select q.url, q.headers, convert_from(q.body, 'UTF8') as raw, convert_from(q.body, 'UTF8')::jsonb as b
  from net.http_request_queue q where q.id = (select net_request_id from dashboard_narratives where id = current_setting('t50.n')::uuid);
select expect_text('it goes to the app server, never to the AI', (select url from q50), 'http://127.0.0.1:9/never');
select expect_text('signed the Decision 128 way', (select (headers ->> 'x-studiior-signature') = push_sign(repeat('cd', 32), (headers ->> 'x-studiior-timestamp')::bigint, raw) from q50)::text, 'true');
select expect_num('with no key of any kind in it', (select count(*) from q50 where raw ~* 'sk-ant|api[-_]key' or headers::text ~* 'x-api-key|authorization'), 0);
select expect_text('the request has the same shape as before', (select string_agg(k, ',' order by k) from q50, jsonb_object_keys(b -> 'request') k), 'max_tokens,messages,model,output_config,system');
select expect_text('the same instruction and the same facts', (select ((b #>> '{request,system}') = narrative_prompt('revenue')
  and (b #>> '{request,messages,0,content}') = (select jsonb_pretty(facts - 'fallback') from dashboard_narratives where id = current_setting('t50.n')::uuid))::text from q50), 'true');
select expect_text('the log row is open and holds no words', (select concat_ws(' ', l.feature, l.status, l.net_request_id = n.net_request_id)
  from ai_usage_log l join dashboard_narratives n on n.net_request_id = l.net_request_id where n.id = current_setting('t50.n')::uuid), 'daily_sentence started t');
insert into net._http_response (id, status_code, content_type, headers, content, timed_out, error_msg, created)
select net_request_id, 200, 'application/json', '{}', jsonb_build_object('model', 'claude-haiku-5-5', 'stop_reason', 'end_turn',
  'usage', jsonb_build_object('input_tokens', 900, 'output_tokens', 260),
  'content', jsonb_build_array(jsonb_build_object('type', 'thinking', 'thinking', ''), jsonb_build_object('type', 'text', 'text', '{"text":"Packs carried the month."}')))::text, false, null, now()
  from dashboard_narratives where id = current_setting('t50.n')::uuid;
select reconcile_dashboard_narratives();
select expect_text('the sentence lands as it always did', (select status || ': ' || body from dashboard_narratives where id = current_setting('t50.n')::uuid), 'ready: Packs carried the month.');
select expect_text('and the call is priced: 900 in, 260 out', (select concat_ws(' ', l.status, l.input_tokens, l.output_tokens, l.cost_micros)
  from ai_usage_log l join dashboard_narratives n on n.net_request_id = l.net_request_id where n.id = current_setting('t50.n')::uuid), 'ok 900 260 220');
rollback;

begin;
select set_config('t50.n', queue_dashboard_narrative(t50('s', 1), 'revenue')::text, true);
insert into net._http_response (id, status_code, content_type, headers, content, timed_out, error_msg, created)
select net_request_id, 502, 'application/json', '{}', '{"error":"ai_529"}', false, null, now() from dashboard_narratives where id = current_setting('t50.n')::uuid;
select reconcile_dashboard_narratives();
select expect_text('an outage keeps the written sentence', (select concat_ws(' ', status, error, length(fallback) > 20) from dashboard_narratives where id = current_setting('t50.n')::uuid), 'failed HTTP 502 t');
select expect_text('and is logged by its short code, at no cost', (select concat_ws(' ', l.status, l.error, l.cost_micros)
  from ai_usage_log l join dashboard_narratives n on n.net_request_id = l.net_request_id where n.id = current_setting('t50.n')::uuid), 'failed ai_529 0');
rollback;

begin;
update ai_caps set capped_at = now() where studio_id = t50('s', 1);
select set_config('t50.n', queue_dashboard_narrative(t50('s', 1), 'revenue')::text, true);
select expect_text('past the cap the written sentence stands', (select concat_ws(' ', status, error, net_request_id is null, length(fallback) > 20) from dashboard_narratives
  where id = current_setting('t50.n')::uuid), 'failed The monthly AI cap is reached. The written figures stand. t t');
select expect_num('and nothing is sent', (select count(*) from net.http_request_queue where url = 'http://127.0.0.1:9/never'), 0);
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', t50('u', 1), 'role', 'authenticated')::text, true);
select expect_text('the screen still has its words', (n ->> 'source') || ' ' || (length(n ->> 'text') > 20), 'written true')
  from (select dashboard_narrative(t50('s', 1), 'revenue') n) x;
rollback;

select set_config('request.jwt.claims', '', false);
insert into ai_usage_log (id, studio_id, feature, model, cost_micros, created_at) values (t50('g', 1), t50('s', 3), 'check', 'claude-haiku-5-5', 500, now() - interval '20 minutes');
select ai_usage_collect_run();
select expect_text('a call nobody closed is closed after 15 minutes, at its most', (select concat_ws(' ', status, error, cost_micros) from ai_usage_log where id = t50('g', 1)), 'failed no_answer 500');
select expect_text('the check needs a connected studio', ai_check_run(t50('s', 3)) ->> 'reason', 'not_connected');

\echo '== 8. who may reach it'
select expect_text('a manager reads their own log and no other', t50_as(2, 'select jsonb_agg(distinct studio_id) from ai_usage_log')::text, jsonb_build_array(t50('s', 1))::text);
select expect_text('front desk reads none', coalesce(t50_as(3, 'select jsonb_agg(studio_id) from ai_usage_log')::text, 'null'), 'null');
select expect_text('nobody writes it', t50_as(1, format('insert into ai_usage_log (studio_id, feature, model) values (%L, ''check'', ''x'') returning to_jsonb(id)', t50('s', 1))) ->> 'err', '42501');
select expect_text('prices are closed', t50_as(1, 'select to_jsonb(count(*)) from ai_models') ->> 'err', '42501');
select expect_text('the inside functions are closed', (select string_agg(distinct t50_as(1, q) ->> 'err', ',') from unnest(array[
  format('select ai_call_begin_run(%L, ''check'', 1)', t50('s', 1)), format('select ai_month_run(%L)', t50('s', 1)),
  format('select ai_check_run(%L)', t50('s', 1)), 'select to_jsonb(ai_usage_collect_run())',
  format('select to_jsonb(ai_post_run(%L, %L, ''check'', ''{}''))', t50('s', 1), t50('g', 1))]) q), '42501');
select expect_num('no column could hold a prompt, a reply or a person', (select count(*) from information_schema.columns
  where table_name = 'ai_usage_log' and column_name ~ 'prompt|body|reply|content|member|user|staff|email|name'), 0);
select expect_num('anon stays sixteen', (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname !~ '^(t50|expect_)' and has_function_privilege('anon', p.oid, 'execute')), 16);
\echo 'ai_usage_test: all passed'
