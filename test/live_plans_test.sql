-- =============================================================================
-- Decision 122 — members see every live plan, and intro offers expire.
-- UUID space: 122a
--
-- member_live_plans returns every live plan in book_class order (unlimited,
-- limited recurring, packs/intro/drop-in; soonest expiry first, no expiry last,
-- then oldest) with the one the next booking uses marked used_first; a frozen
-- plan is listed last. Buying a pack while an intro has credits leaves the
-- intro untouched, and booking uses the soonest-expiring first. The sweep ends
-- an expired TRIALING intro (write-off, event, audit, no email) and never a
-- live one or a no-expiry one. A Maxine-shaped case is ended by the backfill.
-- =============================================================================
\set A    '''122a0000-0000-0000-0000-000000000001'''
\set B    '''122a0000-0000-0000-0000-000000000002'''
\set T    '''122a0000-0000-0000-0000-000000000101'''
\set PACK '''122a0000-0000-0000-0000-000000000102'''
\set OPEN '''122a0000-0000-0000-0000-000000000103'''
\set UNL  '''122a0000-0000-0000-0000-000000000104'''
\set OCC1 '''122a0000-0000-0000-0000-0000000c0001'''
\set OCC2 '''122a0000-0000-0000-0000-0000000c0002'''
\set M1   '''122a0000-0000-0000-0000-00000000a001'''
\set M2   '''122a0000-0000-0000-0000-00000000a002'''
\set M3   '''122a0000-0000-0000-0000-00000000a003'''
\set M4   '''122a0000-0000-0000-0000-00000000a004'''
\set M5   '''122a0000-0000-0000-0000-00000000a005'''
\set M6   '''122a0000-0000-0000-0000-00000000a006'''
\set M7   '''122a0000-0000-0000-0000-00000000a007'''
\set M8   '''122a0000-0000-0000-0000-00000000a008'''
\set MB   '''122a0000-0000-0000-0000-00000000b001'''

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want::text,'null'), coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_raises(label text, sql text, code text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL  %  expected %, nothing raised', label, code;
exception when others then
  if sqlstate = code then raise notice 'PASS  %  (got %)', label, code;
  else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if;
end $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  ('122a0000-0000-0000-0000-0000000000e1'),   -- M1 login
  ('122a0000-0000-0000-0000-0000000000e2');   -- M2 login (another member)
insert into profiles (id, email) values
  ('122a0000-0000-0000-0000-0000000000e1','122a-m1@example.com'),
  ('122a0000-0000-0000-0000-0000000000e2','122a-m2@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Plans A','plans-a','Asia/Manila','PHP','active'),
  (:B,'Plans B','plans-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver) values (:A, false), (:B, false);
insert into locations (id, studio_id, name, is_primary) values
  ('122a0000-0000-0000-0000-00000000000a',:A,'Main',true),
  ('122a0000-0000-0000-0000-00000000000b',:B,'Main',true);

insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  (:T,   :A,'Intro Offer',  'trial',     179900,'PHP', 3, 14,   'public','active'),
  (:PACK,:A,'10-Class Pack','class_pack',680000,'PHP',10, 60,   'public','active'),
  (:OPEN,:A,'Open Pack',    'class_pack',500000,'PHP', 5, null, 'public','active');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, visibility, status) values
  (:UNL, :A,'Unlimited',    'recurring', 900000,'PHP','month','public','active');

insert into members (id, studio_id, first_name, last_name, email, status, user_id) values
  (:M1,:A,'Eleonor','Shape','122a-ms1@example.com','active','122a0000-0000-0000-0000-0000000000e1'),
  (:M2,:A,'Other','Login','122a-ms2@example.com','active','122a0000-0000-0000-0000-0000000000e2'),
  (:M3,:A,'Unl','Pack','122a-ms3@example.com','active',null),
  (:M4,:A,'Frozen','Pack','122a-ms4@example.com','active',null),
  (:M5,:A,'Open','Intro','122a-ms5@example.com','active',null),
  (:M6,:A,'Lapsed','Intro','122a-ms6@example.com','active',null),
  (:M7,:A,'Live','Intro','122a-ms7@example.com','active',null),
  (:M8,:A,'Maxine','Shape','122a-ms8@example.com','active',null),
  (:MB,:B,'Bee','B','122a-msb@example.com','active',null);

insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('122a0000-0000-0000-0000-0000000000f1',:A,'Reformer',50,6);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('122a0000-0000-0000-0000-00000000b0a1',:A,'122a0000-0000-0000-0000-00000000000a','Room 1',6),
  ('122a0000-0000-0000-0000-00000000b0a2',:A,'122a0000-0000-0000-0000-00000000000a','Room 2',6);
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, name,
                               starts_at, ends_at, capacity, status)
values
  (:OCC1,:A,'122a0000-0000-0000-0000-0000000000f1','122a0000-0000-0000-0000-00000000b0a1','122a0000-0000-0000-0000-00000000000a','Reformer Flow',
   now() + interval '2 days', now() + interval '2 days 50 minutes', 6, 'scheduled'),
  (:OCC2,:A,'122a0000-0000-0000-0000-0000000000f1','122a0000-0000-0000-0000-00000000b0a2','122a0000-0000-0000-0000-00000000000a','Reformer Burn',
   now() + interval '3 days', now() + interval '3 days 50 minutes', 6, 'scheduled');

reset role;

-- =============================================================================
-- 1. Eleonor shape: an intro with credits, then a pack. Nothing is removed.
-- =============================================================================
select activate_purchase(:A, :M1, :T, 179900, 'PHP') as _;
update memberships set credits_remaining = 1 where member_id = :M1 and plan_id = :T;
insert into credit_ledger (studio_id, member_id, membership_id, delta, reason, balance_after)
select :A, :M1, id, -2, 'booking', 1 from memberships where member_id = :M1 and plan_id = :T;

create temp table _before as
  select id, credits_remaining, status,
         (select count(*) from credit_ledger l where l.membership_id = ms.id) as ledger_rows,
         (select count(*) from membership_events e where e.membership_id = ms.id) as events
    from memberships ms where member_id = :M1 and plan_id = :T;

select activate_purchase(:A, :M1, :PACK, 680000, 'PHP') as _;

select expect_true('buying a pack leaves the intro credits untouched',
  (select ms.credits_remaining = b.credits_remaining from memberships ms join _before b on b.id = ms.id));
select expect_true('buying a pack leaves the intro status untouched',
  (select ms.status = b.status from memberships ms join _before b on b.id = ms.id));
select expect_true('buying a pack writes no ledger row on the intro',
  (select (select count(*) from credit_ledger l where l.membership_id = b.id) = b.ledger_rows from _before b));
select expect_true('buying a pack writes no event on the intro',
  (select (select count(*) from membership_events e where e.membership_id = b.id) = b.events from _before b));

select expect_num('reader: two live plans', (select count(*) from member_live_plans(:M1)), 2);
select expect_text('reader: the intro (soonest expiry) is first',
  (select plan_name from member_live_plans(:M1) where position = 1), 'Intro Offer');
select expect_true('reader: the intro is used first',
  (select used_first from member_live_plans(:M1) where plan_name = 'Intro Offer'));
select expect_true('reader: the pack is not used first',
  (select not used_first from member_live_plans(:M1) where plan_name = '10-Class Pack'));
select expect_num('reader: total across live plans is 11',
  (select sum(credits_remaining) from member_live_plans(:M1) where not frozen), 11);

select book_class(:OCC1, :M1, 'member') as _;
select expect_true('booking uses the soonest-expiring plan (the intro)',
  (select b.membership_id = (select id from memberships where member_id = :M1 and plan_id = :T)
     from bookings b where b.occurrence_id = :OCC1 and b.member_id = :M1));
select expect_num('the intro is down to 0', (select credits_remaining from memberships where member_id = :M1 and plan_id = :T), 0);
select expect_num('the pack keeps 10', (select credits_remaining from memberships where member_id = :M1 and plan_id = :PACK), 10);
select expect_true('the reader now marks the pack used first',
  (select used_first from member_live_plans(:M1) where plan_name = '10-Class Pack'));

-- The reader's guard: the member themselves, never another member.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"122a0000-0000-0000-0000-0000000000e1","role":"authenticated"}', false);
select expect_num('a member reads their own live plans', (select count(*) from member_live_plans(:M1)), 2);
select set_config('request.jwt.claims', '{"sub":"122a0000-0000-0000-0000-0000000000e2","role":"authenticated"}', false);
select expect_raises('another member is refused', $$select * from member_live_plans('122a0000-0000-0000-0000-00000000a001')$$, 'PT403');
reset role;
select set_config('request.jwt.claims', '', false);

-- =============================================================================
-- 2. Unlimited plus a pack: unlimited first and used first.
-- =============================================================================
select activate_purchase(:A, :M3, :PACK, 680000, 'PHP') as _;
select activate_purchase(:A, :M3, :UNL, 900000, 'PHP') as _;
select expect_true('unlimited row first', (select unlimited from member_live_plans(:M3) where position = 1));
select expect_true('unlimited used first', (select used_first from member_live_plans(:M3) where unlimited));
select book_class(:OCC1, :M3, 'member') as _;
select expect_true('booking draws on the unlimited plan, the pack keeps 10',
  (select credits_remaining = 10 from memberships where member_id = :M3 and plan_id = :PACK));

-- =============================================================================
-- 3. A frozen plan is listed last and never used first.
-- =============================================================================
select activate_purchase(:A, :M4, :PACK, 680000, 'PHP') as _;
select activate_purchase(:A, :M4, :T, 179900, 'PHP') as _;
update memberships set status = 'frozen', freeze_start = studio_today(:A) - 1, freeze_end = studio_today(:A) + 10
 where member_id = :M4 and plan_id = :T;
select expect_text('the frozen intro is listed last',
  (select plan_name from member_live_plans(:M4) where position = 2), 'Intro Offer');
select expect_true('the frozen intro is flagged frozen',
  (select frozen and not used_first from member_live_plans(:M4) where plan_name = 'Intro Offer'));
select expect_true('the live pack is used first',
  (select used_first from member_live_plans(:M4) where plan_name = '10-Class Pack'));

-- =============================================================================
-- 4. No-expiry pack plus a dated intro: dated first, booking uses it first,
--    and the sweep never ends the no-expiry plan.
-- =============================================================================
select activate_purchase(:A, :M5, :OPEN, 500000, 'PHP') as _;
select activate_purchase(:A, :M5, :T, 179900, 'PHP') as _;
select expect_true('the open pack has no expiry date',
  (select expires_on is null from memberships where member_id = :M5 and plan_id = :OPEN));
select expect_text('dated intro first', (select plan_name from member_live_plans(:M5) where position = 1), 'Intro Offer');
select expect_true('open pack listed after it, with no expiry',
  (select expires_on is null from member_live_plans(:M5) where position = 2));
select expect_num('total is 8', (select sum(credits_remaining) from member_live_plans(:M5) where not frozen), 8);
select book_class(:OCC2, :M5, 'member') as _;
select expect_true('booking uses the dated intro first',
  (select b.membership_id = (select id from memberships where member_id = :M5 and plan_id = :T)
     from bookings b where b.occurrence_id = :OCC2 and b.member_id = :M5));
select sweep_membership_periods() as _;
select expect_text('the sweep never ends a no-expiry plan',
  (select status::text from memberships where member_id = :M5 and plan_id = :OPEN), 'active');

-- =============================================================================
-- 5. The sweep ends an expired TRIALING intro and not a live one.
-- =============================================================================
select activate_purchase(:A, :M6, :T, 179900, 'PHP') as _;
update memberships set expires_on = studio_today(:A) - 1 where member_id = :M6 and plan_id = :T;
select activate_purchase(:A, :M7, :T, 179900, 'PHP') as _;
create temp table _notif as select count(*) n from notifications where member_id in (:M6, :M7);

select sweep_membership_periods() as _;
select expect_text('expired trialing intro is ended',
  (select status::text from memberships where member_id = :M6 and plan_id = :T), 'expired');
select expect_num('its credits are written off', (select credits_remaining from memberships where member_id = :M6 and plan_id = :T), 0);
select expect_num('one expiry ledger row of -3',
  (select sum(delta) from credit_ledger where member_id = :M6 and reason = 'expiry'), -3);
select expect_num('the member balance is back to 0',
  (select sum(delta) from credit_ledger where member_id = :M6), 0);
select expect_num('one membership_expired event from trialing',
  (select count(*) from membership_events e join memberships ms on ms.id = e.membership_id
    where ms.member_id = :M6 and e.type = 'membership_expired' and e.from_status = 'trialing'), 1);
select expect_num('one membership.expired audit row',
  (select count(*) from audit_logs a join memberships ms on ms.id = a.entity_id
    where ms.member_id = :M6 and a.action = 'membership.expired'), 1);
select expect_text('the live intro is untouched',
  (select status::text from memberships where member_id = :M7 and plan_id = :T), 'trialing');
select expect_num('the live intro keeps its credits', (select credits_remaining from memberships where member_id = :M7 and plan_id = :T), 3);
select expect_true('no email is queued by the sweep',
  (select count(*) from notifications where member_id in (:M6, :M7)) = (select n from _notif));
select expect_num('a second sweep changes nothing',
  (select (sweep_membership_periods() ->> 'non_recurring_expired')::int), 0);

-- =============================================================================
-- 6. A Maxine-shaped case (intro at 0, expired, still trialing, plus a live
--    recurring) and a stale expired drop-in are handled by the backfill.
-- =============================================================================
select activate_purchase(:A, :M8, :T, 179900, 'PHP') as _;
update memberships set credits_remaining = 0, expires_on = studio_today(:A) - 2
 where member_id = :M8 and plan_id = :T;
insert into credit_ledger (studio_id, member_id, membership_id, delta, reason, balance_after)
select :A, :M8, id, -3, 'booking', 0 from memberships where member_id = :M8 and plan_id = :T;
select activate_purchase(:A, :M8, :UNL, 900000, 'PHP') as _;
-- A drop-in some earlier path expired without writing off its 1 credit.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('122a0000-0000-0000-0000-000000000105', :B, 'Single Drop-in', 'drop_in', 100000, 'PHP', 1, 30, 'public', 'active');
select activate_purchase(:B, :MB, '122a0000-0000-0000-0000-000000000105', 100000, 'PHP') as _;
update memberships set status = 'expired', expires_on = studio_today(:B) - 5 where member_id = :MB;

create temp table _n8 as select count(*) n from notifications where member_id in (:M8, :MB);
select expect_text('backfill ends the Maxine shape and writes off the stale credit',
  expire_lapsed_memberships_run('Decision 122 backfill', true)::text, '{"ended": 1, "written_off": 1}');
select expect_text('the Maxine-shaped intro is expired',
  (select status::text from memberships where member_id = :M8 and plan_id = :T), 'expired');
select expect_num('no ledger row for an intro already at 0',
  (select count(*) from credit_ledger where member_id = :M8 and reason = 'expiry'), 0);
select expect_text('the live recurring plan is untouched',
  (select status::text from memberships where member_id = :M8 and plan_id = :UNL), 'active');
select expect_num('the stale drop-in credit is written off',
  (select credits_remaining from memberships where member_id = :MB), 0);
select expect_num('one expiry ledger row of -1 for it',
  (select sum(delta) from credit_ledger where member_id = :MB and reason = 'expiry'), -1);
select expect_true('the backfill queues no email',
  (select count(*) from notifications where member_id in (:M8, :MB)) = (select n from _n8));

-- =============================================================================
-- 7. Grants.
-- =============================================================================
select expect_true('expire_membership_run is service-only',
  not has_function_privilege('authenticated', 'expire_membership_run(uuid,text,text)', 'execute'));
select expect_true('expire_lapsed_memberships_run is service-only',
  not has_function_privilege('authenticated', 'expire_lapsed_memberships_run(text,boolean)', 'execute'));
select expect_true('member_live_plans is not anon',
  not has_function_privilege('anon', 'member_live_plans(uuid)', 'execute'));
select expect_num('anon surface is exactly sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%'), 16);

do $$ begin raise notice 'live_plans_test: all assertions passed'; end $$;
