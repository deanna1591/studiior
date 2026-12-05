-- =============================================================================
-- Decision 105 (a) — dashboard member links show the members they counted.
-- For every filter a dashboard or banner link passes, members_list lists exactly
-- as many members as the count that links to it, on one fixture that holds a
-- test account, a creator-only member and a deleted member (each left out of
-- both). An unknown value lists everyone and says so. UUID space d105a000,
-- checked free. Run after `supabase db reset`.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'BAD  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %', label;
  else raise exception 'BAD  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_raises(label text, stmt text, want_sqlstate text)
returns void language plpgsql as $$
begin
  execute stmt; raise exception 'BAD  %  expected % but nothing was raised', label, want_sqlstate;
exception when others then
  if sqlstate = want_sqlstate then raise notice 'PASS  %  (got %)', label, sqlstate;
  elsif sqlstate = 'P0001' and sqlerrm like 'BAD%' then raise;
  else raise exception 'BAD  %  expected %, got % (%)', label, want_sqlstate, sqlstate, sqlerrm; end if;
end $$;

-- How many members members_list lists for a filter, and whether a member is among them.
create or replace function t105a_total(filt text) returns bigint language sql stable as $$
  select (members_list('d105a000-0000-0000-0000-0000000000a1', '', filt, 'attention', 1) ->> 'total')::bigint;
$$;
create or replace function t105a_has(filt text, member uuid) returns boolean language sql stable as $$
  select exists (select 1 from jsonb_array_elements(
    members_list('d105a000-0000-0000-0000-0000000000a1', '', filt, 'attention', 1) -> 'rows') r
    where (r ->> 'id')::uuid = member);
$$;
-- The tile counts, read from the dashboard functions as they render.
create or replace function t105a_card() returns jsonb language sql stable as $$
  select c from jsonb_array_elements(dashboard_kpis('d105a000-0000-0000-0000-0000000000a1') -> 'cards') c
   where c ->> 'key' = 'active_members';
$$;
create or replace function t105a_link(href text) returns bigint language sql stable as $$
  select split_part(l ->> 'label', ' ', 1)::bigint from jsonb_array_elements(t105a_card() -> 'links') l
   where l ->> 'href' = href;
$$;
create or replace function t105a_task(k text) returns bigint language sql stable as $$
  select coalesce((select (t ->> 'count')::bigint
                     from jsonb_array_elements(dashboard_tasks('d105a000-0000-0000-0000-0000000000a1') -> 'tasks') t
                    where t ->> 'key' = k), 0);
$$;
create or replace function t105a_band(b text) returns bigint language sql stable as $$
  select (x ->> 'count')::bigint from jsonb_array_elements(dashboard_health('d105a000-0000-0000-0000-0000000000a1') -> 'bands') x
   where x ->> 'band' = b;
$$;
create or replace function t105a_banner(k text) returns bigint language sql stable as $$
  select (staff_banner_member_counts('d105a000-0000-0000-0000-0000000000a1') ->> k)::bigint;
$$;

-- --- Fixtures ----------------------------------------------------------------
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('d105a000-0000-0000-0000-0000000000a1','Links A','d105a-la','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id) values ('d105a000-0000-0000-0000-0000000000a1');

insert into auth.users (id) values
  ('d105a000-0000-0000-0000-0000000000f1'),  -- owner
  ('d105a000-0000-0000-0000-0000000000f2'),  -- an instructor
  ('d105a000-0000-0000-0000-0000000000f4');  -- member D's login
insert into profiles (id, email) values
  ('d105a000-0000-0000-0000-0000000000f1','d105a-owner@example.com'),
  ('d105a000-0000-0000-0000-0000000000f2','d105a-teach@example.com'),
  ('d105a000-0000-0000-0000-0000000000f4','d105a-d@example.com');
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('d105a000-0000-0000-0000-00000005f001','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000000f1','d105a-owner@example.com','owner'),
  ('d105a000-0000-0000-0000-00000005f002','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000000f2','d105a-teach@example.com','instructor');

insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, restrictions) values
  ('d105a000-0000-0000-0000-0000000a1001','d105a000-0000-0000-0000-0000000000a1','5-Pack','class_pack',500000,'PHP',5,60,'public','active', '{}'::jsonb),
  ('d105a000-0000-0000-0000-0000000a1002','d105a000-0000-0000-0000-0000000000a1','Creator tryout','class_pack',0,'PHP',1,365,'hidden','active',
   jsonb_build_object('creator_campaign_id','d105a000-0000-0000-0000-00000000cc01'));

-- A: on a plan, came 2 days ago, joined this month, healthy, active, no login,
--    an email, never invited.
-- B: a TEST ACCOUNT that matches every filter. Left out of every count and list.
-- C: CREATOR-ONLY (only the tryout plan) and matching every filter. Left out.
-- D: two failed payments in the last 30 days (one member), at risk, a login,
--    came 60 days ago, joined last year.
-- E: a failed payment 40 days ago (outside the window), a past due membership,
--    drifting, invited already.
-- F: a lead, band new.  G: insufficient history.
-- H: DELETED, at risk, a failed payment. Left out.
insert into members (id, studio_id, first_name, last_name, email, status, user_id, joined_on, last_visit_at, health_band, is_test_account, deleted_at) values
  ('d105a000-0000-0000-0000-0000000e000a','d105a000-0000-0000-0000-0000000000a1','Ana','A','a@example.com','active',null,
     (now() at time zone 'Asia/Manila')::date, now() - interval '2 days','healthy', false, null),
  ('d105a000-0000-0000-0000-0000000e000b','d105a000-0000-0000-0000-0000000000a1','Ben','B','b@example.com','active',null,
     (now() at time zone 'Asia/Manila')::date, now() - interval '2 days','healthy', true, null),
  ('d105a000-0000-0000-0000-0000000e000c','d105a000-0000-0000-0000-0000000000a1','Cai','C','c@example.com','active',null,
     (now() at time zone 'Asia/Manila')::date, now() - interval '2 days','healthy', false, null),
  ('d105a000-0000-0000-0000-0000000e000d','d105a000-0000-0000-0000-0000000000a1','Dee','D','d@example.com','active','d105a000-0000-0000-0000-0000000000f4',
     '2025-01-10', now() - interval '60 days','at_risk', false, null),
  ('d105a000-0000-0000-0000-0000000e000e','d105a000-0000-0000-0000-0000000000a1','Eli','E','e@example.com','active',null,
     '2025-02-10', null,'drifting', false, null),
  ('d105a000-0000-0000-0000-0000000e000f','d105a000-0000-0000-0000-0000000000a1','Fey','F','f@example.com','lead',null,
     '2025-03-10', null,'new', false, null),
  ('d105a000-0000-0000-0000-0000000e0010','d105a000-0000-0000-0000-0000000000a1','Gus','G','g@example.com','active',null,
     '2025-03-10', null,'insufficient_history', false, null),
  ('d105a000-0000-0000-0000-0000000e0011','d105a000-0000-0000-0000-0000000000a1','Hal','H','h@example.com','active',null,
     (now() at time zone 'Asia/Manila')::date, now() - interval '2 days','at_risk', false, now());

insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, credits_remaining) values
  ('d105a000-0000-0000-0000-00000000cd0a','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000a','d105a000-0000-0000-0000-0000000a1001','active',500000,'PHP',(now() at time zone 'Asia/Manila')::date,(now() at time zone 'Asia/Manila')::date + 60, 5),
  ('d105a000-0000-0000-0000-00000000cd0b','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000b','d105a000-0000-0000-0000-0000000a1001','active',500000,'PHP',(now() at time zone 'Asia/Manila')::date,(now() at time zone 'Asia/Manila')::date + 60, 5),
  ('d105a000-0000-0000-0000-00000000cd1b','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000b','d105a000-0000-0000-0000-0000000a1001','past_due',500000,'PHP',(now() at time zone 'Asia/Manila')::date - 40,(now() at time zone 'Asia/Manila')::date + 20, 0),
  ('d105a000-0000-0000-0000-00000000cd0c','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000c','d105a000-0000-0000-0000-0000000a1002','active',0,'PHP',(now() at time zone 'Asia/Manila')::date,(now() at time zone 'Asia/Manila')::date + 365, 1),
  ('d105a000-0000-0000-0000-00000000cd1c','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000c','d105a000-0000-0000-0000-0000000a1002','past_due',0,'PHP',(now() at time zone 'Asia/Manila')::date - 40,(now() at time zone 'Asia/Manila')::date + 20, 0),
  ('d105a000-0000-0000-0000-00000000cd0e','d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000e','d105a000-0000-0000-0000-0000000a1001','past_due',500000,'PHP',(now() at time zone 'Asia/Manila')::date - 40,(now() at time zone 'Asia/Manila')::date + 20, 0);

insert into payments (studio_id, member_id, amount_cents, currency, status, created_at) values
  ('d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000b',500000,'PHP','failed', now() - interval '3 days'),
  ('d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000c',500000,'PHP','failed', now() - interval '3 days'),
  ('d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000d',500000,'PHP','failed', now() - interval '3 days'),
  ('d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000d',500000,'PHP','failed', now() - interval '5 days'),
  ('d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000e',500000,'PHP','failed', now() - interval '40 days'),
  ('d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e0011',500000,'PHP','failed', now() - interval '3 days');

insert into member_invites (studio_id, member_id, email, token_hash, expires_at) values
  ('d105a000-0000-0000-0000-0000000000a1','d105a000-0000-0000-0000-0000000e000e','e@example.com','d105a-hash', now() + interval '7 days');

-- =============================================================================
-- As the OWNER.
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','d105a000-0000-0000-0000-0000000000f1',false);

-- 1. The Active members card and its two lines.
select expect_num('can_book: the card counts A only', (t105a_card() ->> 'value')::bigint, 1);
select expect_num('can_book: the list equals the card', t105a_total('can_book'), (t105a_card() ->> 'value')::bigint);
select expect_num('attended_30d: the line counts A only', t105a_link('/members?filter=attended_30d'), 1);
select expect_num('attended_30d: the list equals the line', t105a_total('attended_30d'), t105a_link('/members?filter=attended_30d'));
select expect_num('joined_month: the line counts A only', t105a_link('/members?filter=joined_month'), 1);
select expect_num('joined_month: the list equals the line', t105a_total('joined_month'), t105a_link('/members?filter=joined_month'));
select expect_true('the card still links to can_book', t105a_card() ->> 'href' = '/members?filter=can_book');

-- 2. The tasks.
select expect_num('payment_failed: the task counts D once, not her two payments', t105a_task('payments_failed'), 1);
select expect_num('payment_failed: the list equals the task', t105a_total('payment_failed'), t105a_task('payments_failed'));
select expect_true('payment_failed: the task says members',
  (select t ->> 'title' from jsonb_array_elements(dashboard_tasks('d105a000-0000-0000-0000-0000000000a1') -> 'tasks') t
    where t ->> 'key' = 'payments_failed') = '1 member has a failed payment');
select expect_true('payment_failed: a payment 40 days ago is outside the window', not t105a_has('payment_failed', 'd105a000-0000-0000-0000-0000000e000e'));
select expect_num('never_invited: the task counts A and G', t105a_task('never_invited'), 2);
select expect_num('never_invited: the list equals the task', t105a_total('never_invited'), t105a_task('never_invited'));
select expect_true('never_invited: the task links to its filter',
  (select t ->> 'href' from jsonb_array_elements(dashboard_tasks('d105a000-0000-0000-0000-0000000000a1') -> 'tasks') t
    where t ->> 'key' = 'never_invited') = '/members?filter=never_invited');

-- 3. The banner.
select expect_num('payment: the banner counts D', t105a_banner('payment_failed'), 1);
select expect_num('payment: the list equals the banner', t105a_total('payment'), t105a_banner('payment_failed'));
select expect_num('past_due: the banner counts E', t105a_banner('past_due'), 1);
select expect_num('past_due: the list equals the banner', t105a_total('past_due'), t105a_banner('past_due'));

-- 4. The health bands.
select expect_num('band healthy: A', t105a_band('healthy'), 1);
select expect_num('band healthy: the list equals the widget', t105a_total('band:healthy'), t105a_band('healthy'));
select expect_num('band new: F', t105a_band('new'), 1);
select expect_num('band new: the list equals the widget', t105a_total('band:new'), t105a_band('new'));
select expect_num('band drifting: E', t105a_band('drifting'), 1);
select expect_num('band drifting: the list equals the widget', t105a_total('band:drifting'), t105a_band('drifting'));
select expect_num('band at_risk: D, not deleted H', t105a_band('at_risk'), 1);
select expect_num('band at_risk: the list equals the widget', t105a_total('band:at_risk'), t105a_band('at_risk'));
select expect_num('band insufficient_history: G', t105a_band('insufficient_history'), 1);
select expect_num('band insufficient_history: the list equals the widget', t105a_total('band:insufficient_history'), t105a_band('insufficient_history'));
select expect_true('every band links to its band= list',
  (select bool_and(x ->> 'href' = '/members?band=' || (x ->> 'band'))
     from jsonb_array_elements(dashboard_health('d105a000-0000-0000-0000-0000000000a1') -> 'bands') x));
select expect_num('the widget total leaves out the test account, the creator and the deleted member',
  (dashboard_health('d105a000-0000-0000-0000-0000000000a1') ->> 'total')::bigint, 5);

-- 5. The test account and the creator-only member are in no link list.
select expect_true('the test account is in no link list',
  not (t105a_has('can_book','d105a000-0000-0000-0000-0000000e000b') or t105a_has('attended_30d','d105a000-0000-0000-0000-0000000e000b')
       or t105a_has('joined_month','d105a000-0000-0000-0000-0000000e000b') or t105a_has('payment_failed','d105a000-0000-0000-0000-0000000e000b')
       or t105a_has('past_due','d105a000-0000-0000-0000-0000000e000b') or t105a_has('never_invited','d105a000-0000-0000-0000-0000000e000b')
       or t105a_has('band:healthy','d105a000-0000-0000-0000-0000000e000b')));
select expect_true('the creator-only member is in no link list',
  not (t105a_has('can_book','d105a000-0000-0000-0000-0000000e000c') or t105a_has('attended_30d','d105a000-0000-0000-0000-0000000e000c')
       or t105a_has('joined_month','d105a000-0000-0000-0000-0000000e000c') or t105a_has('payment_failed','d105a000-0000-0000-0000-0000000e000c')
       or t105a_has('past_due','d105a000-0000-0000-0000-0000000e000c') or t105a_has('never_invited','d105a000-0000-0000-0000-0000000e000c')
       or t105a_has('band:healthy','d105a000-0000-0000-0000-0000000e000c')));
select expect_true('the creator-only member is still on the Creators chip', t105a_has('creators','d105a000-0000-0000-0000-0000000e000c'));

-- 6. Known and unknown values.
select expect_true('a link filter is known',
  (members_list('d105a000-0000-0000-0000-0000000000a1','','can_book','attention',1) ->> 'filter_known')::boolean);
select expect_true('the page chips are known',
  (select bool_and((members_list('d105a000-0000-0000-0000-0000000000a1','',f,'attention',1) ->> 'filter_known')::boolean)
     from unnest(array['all','active','leads','unpaid','free_pending','attention','creators','deleted']) f));
select expect_true('an unknown value is reported as unknown and as all',
  (select not (r ->> 'filter_known')::boolean and r ->> 'filter' = 'all'
     from (select members_list('d105a000-0000-0000-0000-0000000000a1','','nonsense','attention',1) r) x));
select expect_num('an unknown value lists the All set', t105a_total('nonsense'), t105a_total('all'));
select expect_num('an unknown band lists the All set', t105a_total('band:purple'), t105a_total('all'));
select expect_true('an unknown band is reported as unknown',
  not (members_list('d105a000-0000-0000-0000-0000000000a1','','band:purple','attention',1) ->> 'filter_known')::boolean);
reset role;

-- =============================================================================
-- 7. Who may call what.
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claim.sub','d105a000-0000-0000-0000-0000000000f2',false);
select expect_raises('an instructor cannot read the banner counts',
  $$ select staff_banner_member_counts('d105a000-0000-0000-0000-0000000000a1') $$, 'PT403');
select expect_raises('a client cannot call the shared rows',
  $$ select * from member_link_flags_run('d105a000-0000-0000-0000-0000000000a1') $$, '42501');
select set_config('request.jwt.claim.sub','d105a000-0000-0000-0000-0000000000f4',false);
select expect_raises('a member with no staff row cannot read the banner counts',
  $$ select staff_banner_member_counts('d105a000-0000-0000-0000-0000000000a1') $$, 'PT403');
reset role;

select 'members_list_filters_test: all assertions passed' as done;
