-- =============================================================================
-- Decision 123 (e) — The cron run history keeps seven days, and a slow database
-- is reported.
--
-- prune_cron_history deletes run history older than seven days in batches and
-- never less than seven days back; cron_slow_count_run counts the runs that
-- could not start; the daily money check says so above 3 and is silent at 3 or
-- fewer; both new functions are closed to client roles; the daily job exists.
-- Rows use jobid 990123 so they are told apart from anything else.
-- =============================================================================
create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want::text,'null'), coalesce(actual::text,'null'); end if; end $$;

create or replace function slow_line(p_studio uuid) returns text language sql as $$
  select x from jsonb_array_elements_text(daily_money_check(p_studio) -> 'items') x where x like 'The database was slow%' limit 1 $$;
-- The suite's role may not use cron's own sequence, so it numbers its rows.
create sequence if not exists cron_history_test_seq start 990123000000;
create or replace function hist(p_age interval, p_status text, p_msg text, p_n int) returns void language sql as $$
  insert into cron.job_run_details (jobid, runid, status, return_message, start_time, end_time)
  select 990123, nextval('cron_history_test_seq'), p_status, p_msg, now() - p_age, now() - p_age from generate_series(1, p_n) $$;

revoke all on function slow_line(uuid), hist(interval, text, text, int) from public, anon, authenticated;

delete from cron.job_run_details where true;
select id as studio from studios order by created_at limit 1 \gset

-- 1. The slow count and the money check line
select expect_num('no runs, no slow count', cron_slow_count_run(now() - interval '1 day'), 0);
select hist(interval '2 hours', 'failed', 'job startup timeout', 3);
select hist(interval '2 hours', 'failed', 'ERROR: something else', 5);
select hist(interval '2 hours', 'succeeded', '1 row', 5);
select hist(interval '2 days', 'failed', 'job startup timeout', 9);
select expect_num('only runs that could not start in the last day count', cron_slow_count_run(now() - interval '1 day'), 3);
select expect_true('three slow runs say nothing', slow_line(:'studio') is null);
select hist(interval '3 hours', 'failed', 'job startup timeout', 1);
select expect_true('four slow runs add the line',
  slow_line(:'studio') = 'The database was slow 4 times yesterday.');
select expect_true('the line is counted with the other items',
  (daily_money_check(:'studio') ->> 'n')::int >= 1);

-- 2. The prune keeps seven days and works in batches
delete from cron.job_run_details where true;
select hist(interval '8 days', 'succeeded', '1 row', 25);
select hist(interval '6 days', 'succeeded', '1 row', 5);
select hist(interval '1 hour', 'succeeded', '1 row', 2);
select expect_num('two batches of ten remove twenty', prune_cron_history(7, 10, 2), 20);
select expect_num('the next run removes the last five', prune_cron_history(7, 10, 2), 5);
select expect_num('a third run finds nothing', prune_cron_history(), 0);
select expect_num('rows inside seven days stay', (select count(*) from cron.job_run_details where jobid = 990123), 7);
select expect_num('asking for less than seven days still keeps seven', prune_cron_history(1, 10, 2), 0);
select expect_num('and the six-day rows are still there',
  (select count(*) from cron.job_run_details where jobid = 990123 and start_time < now() - interval '5 days'), 5);
select expect_num('null arguments use the defaults', prune_cron_history(null, null, null), 0);

-- 3. Closed to client roles; the daily job
select expect_true('the prune is closed to anon and authenticated',
  not has_function_privilege('anon', 'prune_cron_history(integer,integer,integer)', 'execute')
  and not has_function_privilege('authenticated', 'prune_cron_history(integer,integer,integer)', 'execute'));
select expect_true('the slow count is closed to anon and authenticated',
  not has_function_privilege('anon', 'cron_slow_count_run(timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'cron_slow_count_run(timestamptz)', 'execute'));
select expect_true('the money check is still closed to client roles',
  not has_function_privilege('anon', 'daily_money_check(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'daily_money_check(uuid)', 'execute'));
do $$
declare v_refused boolean := false;
begin
  set local role authenticated;
  begin perform prune_cron_history();
  exception when insufficient_privilege then v_refused := true; end;
  reset role;
  perform expect_true('a signed-in caller is refused the prune', v_refused);
end $$;
select expect_true('the daily prune runs at 19:50 UTC',
  exists (select 1 from cron.job where jobname = 'studiior-prune-cron-history'
           and schedule = '50 19 * * *' and command = 'select prune_cron_history()'));
select expect_num('the anon surface is sixteen', (select count(*) from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb'), 16);

delete from cron.job_run_details where jobid = 990123;
