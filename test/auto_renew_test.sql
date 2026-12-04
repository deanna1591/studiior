-- =============================================================================
-- Step 24: Decision 131, recurring plans renew automatically from a saved card
-- or Maya. UUID space c1310000, checked free. Xendit is mocked: its webhook
-- events are called directly, and the charge route's answers are fake pg_net
-- responses. Run after `supabase db reset` (run-suites gives it its own db).
-- =============================================================================
--   1. Checkout saves a method and sets auto-renew; a pack cannot save.
--   2. A save-only session stores the method, charges nothing, emails nothing.
--   3. Renewal creates the new period and one payment row (source auto_renew);
--      the sweep never charges twice; a webhook replay changes nothing.
--   4. Failure on day 0, 2 and 5; active and bookable until the third, then
--      past_due with booking blocked; not expired by the period sweep.
--   5. Paying by hand clears past_due and starts the new period.
--   6. Retry charges at once; never two pending; another member is refused.
--   7. Cancel at period end: no charge and no reminder.
--   8. Frozen: skipped, then charged once unfrozen.
--   9. Switch: the charge is the new plan's price and starts the new plan.
--  10. The reminder goes once, three days before.
--  11. Unpaid 30 days after the third failure: expired, one email, no charge.
--  12. The invite: once, to members already on a recurring plan; the Home card
--      shows once and goes when a method is saved.
--  13. A member cannot read another member's method; staff guards hold.
--  14. A new Xendit account makes saved methods unusable and asks to re-link.
--  15. Nothing new is anon-reachable; anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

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
create or replace function t131_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t131_anon(sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  set local role anon;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
-- The newest automatic charge on a membership.
create or replace function t131_last(p_ms uuid) returns uuid language sql stable as $$
  select id from xendit_purchases where auto_membership_id = p_ms and kind = 'renewal'
   order by created_at desc, attempt desc nulls last limit 1;
$$;
create or replace function t131_charges(p_ms uuid) returns bigint language sql stable as $$
  select count(*) from xendit_purchases where auto_membership_id = p_ms and kind = 'renewal';
$$;
-- Mock the charge route's answer for one pending charge, then reconcile.
create or replace function t131_answer(p_purchase uuid, p_status text, p_code text default null) returns jsonb
language plpgsql as $$
declare v_id bigint := 9131000 + (select count(*) from net._http_response where id between 9131000 and 9131999);
begin
  update xendit_purchases set net_request_id = v_id where id = p_purchase;
  insert into net._http_response (id, status_code, content_type, headers, content, timed_out, error_msg, created)
  values (v_id, 200, 'application/json', '{}',
          jsonb_build_object('results', jsonb_build_array(jsonb_build_object(
            'id', p_purchase, 'ok', true, 'status', p_status, 'payment_request_id', 'pr-' || left(p_purchase::text, 8),
            'payment_id', case when p_status = 'SUCCEEDED' then 'py-' || left(p_purchase::text, 8) end,
            'failure_code', p_code)))::text, false, null, now());
  return auto_renew_reconcile_run();
end $$;
-- Move a membership's renewal day back by n days (as if n days had passed),
-- keeping its failed-charge count: the reset trigger is held for the move.
create or replace function t131_age(p_ms uuid, n int) returns void language plpgsql as $$
begin
  alter table memberships disable trigger memberships_renewal_reset;
  update memberships set current_period_end = current_period_end - make_interval(days => n),
                         current_period_start = current_period_start - make_interval(days => n),
                         renews_on = renews_on - n,
                         last_charge_at = last_charge_at - make_interval(days => n),
                         renewal_blocked_at = renewal_blocked_at - make_interval(days => n)
   where id = p_ms;
  update xendit_purchases set auto_period_end = auto_period_end - make_interval(days => n),
                              created_at = created_at - make_interval(days => n)
   where auto_membership_id = p_ms;
  alter table memberships enable trigger memberships_renewal_reset;
end $$;

-- The studio sits in a fixed-offset zone where it is about noon right now, so
-- the 9:00 charge hour and the studio day are the same whenever this runs.
select set_config('t.tz', 'Etc/GMT' || case when 12 - extract(hour from now() at time zone 'UTC')::int > 0 then '-' else '+' end
                         || abs(12 - extract(hour from now() at time zone 'UTC')::int)::text, false);
select set_config('t.tz', 'Etc/GMT', false) where current_setting('t.tz') in ('Etc/GMT-0', 'Etc/GMT+0');

\set S '''c1310000-0000-0000-0000-000000000001'''

insert into auth.users (id) values
  ('c1310000-0000-0000-0000-0000000000a1'),  -- owner
  ('c1310000-0000-0000-0000-0000000000d1'),  -- front desk
  ('c1310000-0000-0000-0000-0000000000e1'),  -- Amy: renews fine
  ('c1310000-0000-0000-0000-0000000000e2'),  -- Bea: buys at checkout and saves
  ('c1310000-0000-0000-0000-0000000000e3'),  -- Cara: three failures, then pays
  ('c1310000-0000-0000-0000-0000000000e4'),  -- Dan: retries
  ('c1310000-0000-0000-0000-0000000000e5'),  -- Eve: cancelling
  ('c1310000-0000-0000-0000-0000000000e6'),  -- Fay: frozen
  ('c1310000-0000-0000-0000-0000000000e7'),  -- Gus: switching
  ('c1310000-0000-0000-0000-0000000000e8'),  -- Hal: invited, saves later
  ('c1310000-0000-0000-0000-0000000000e9'),  -- Ivy: reminder
  ('c1310000-0000-0000-0000-0000000000ea');  -- Jo: unpaid 30 days
insert into profiles (id, email) select id, id::text || '@example.com' from auth.users where id::text like 'c1310000%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Renew Studio', 'c131-s', current_setting('t.tz'), 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, payment_grace_days) values
  (:S, false, '12h', 30, 7);
insert into locations (id, studio_id, name, is_primary) values
  ('c1310000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c1310000-0000-0000-0000-0000000aa0a1', :S, 'c1310000-0000-0000-0000-0000000000a1', 'c131-own@example.com', 'owner', 'active'),
  ('c1310000-0000-0000-0000-0000000aa0d1', :S, 'c1310000-0000-0000-0000-0000000000d1', 'c131-desk@example.com', 'front_desk', 'active'),
  ('c1310000-0000-0000-0000-0000000aa0c1', :S, null, 'c131-coach@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c1310000-0000-0000-0000-0000000d0001', :S, 'c1310000-0000-0000-0000-0000000aa0c1', 'Cy Coach', 'active');
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('c1310000-0000-0000-0000-0000000b0001', :S, 'c1310000-0000-0000-0000-00000000000a', 'Studio A', 6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c1310000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, starts_at, ends_at, capacity, status, staffing, name) values
  ('c1310000-0000-0000-0000-0000000c0001', :S, 'c1310000-0000-0000-0000-00000000000a', 'c1310000-0000-0000-0000-00000000cc01', 'c1310000-0000-0000-0000-0000000b0001', 'c1310000-0000-0000-0000-0000000d0001', now() + interval '2 days', now() + interval '2 days 50 min', 6, 'scheduled', 'assigned', 'Reformer'),
  ('c1310000-0000-0000-0000-0000000c0002', :S, 'c1310000-0000-0000-0000-00000000000a', 'c1310000-0000-0000-0000-00000000cc01', 'c1310000-0000-0000-0000-0000000b0001', 'c1310000-0000-0000-0000-0000000d0001', now() + interval '3 days', now() + interval '3 days 50 min', 6, 'scheduled', 'assigned', 'Reformer'),
  ('c1310000-0000-0000-0000-0000000c0003', :S, 'c1310000-0000-0000-0000-00000000000a', 'c1310000-0000-0000-0000-00000000cc01', 'c1310000-0000-0000-0000-0000000b0001', 'c1310000-0000-0000-0000-0000000d0001', now() + interval '4 days', now() + interval '4 days 50 min', 6, 'scheduled', 'assigned', 'Reformer');

-- Xendit connected (the callback token is "goodtoken"), and the charge route
-- pointed at a dead local port so nothing reaches production.
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  (:S, 'xendit', 'v1.opaque-secret', 'v1.opaque-token', encode(digest('goodtoken','sha256'),'hex'),
   'tok0', true, 'c1310000-0000-0000-0000-0000000000a1');
update notification_config set value = 'http://127.0.0.1:9/auto-renew-charge-test' where key = 'auto_renew_charge_url';
select expect_text('0 the owner connects the dispatch key',
  t131_as('c1310000-0000-0000-0000-0000000000a1',
    $q$select to_jsonb(set_push_dispatch_key('c1310000-0000-0000-0000-000000000001', repeat('cd',32)))$q$) ->> 'err', null);

insert into members (id, studio_id, user_id, first_name, last_name, email, status, joined_on, source, waiver_signed_at) values
  ('c1310000-0000-0000-0000-00000000ae01', :S, 'c1310000-0000-0000-0000-0000000000e1', 'Amy', 'Renews', 'c131-e1@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae02', :S, 'c1310000-0000-0000-0000-0000000000e2', 'Bea', 'Buys', 'c131-e2@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae03', :S, 'c1310000-0000-0000-0000-0000000000e3', 'Cara', 'Fails', 'c131-e3@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae04', :S, 'c1310000-0000-0000-0000-0000000000e4', 'Dan', 'Retries', 'c131-e4@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae05', :S, 'c1310000-0000-0000-0000-0000000000e5', 'Eve', 'Stops', 'c131-e5@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae06', :S, 'c1310000-0000-0000-0000-0000000000e6', 'Fay', 'Frozen', 'c131-e6@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae07', :S, 'c1310000-0000-0000-0000-0000000000e7', 'Gus', 'Switches', 'c131-e7@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae08', :S, 'c1310000-0000-0000-0000-0000000000e8', 'Hal', 'Invited', 'c131-e8@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae09', :S, 'c1310000-0000-0000-0000-0000000000e9', 'Ivy', 'Reminded', 'c131-e9@example.com', 'active', current_date - 60, 'walk_in', now()),
  ('c1310000-0000-0000-0000-00000000ae0a', :S, 'c1310000-0000-0000-0000-0000000000ea', 'Jo', 'Unpaid', 'c131-ea@example.com', 'active', current_date - 60, 'walk_in', now());

insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, credits, validity_days, visibility, status) values
  ('c1310000-0000-0000-0000-0000000f0001', :S, 'Unlimited', 'recurring', 450000, 'PHP', 'month', null, null, 'public', 'active'),
  ('c1310000-0000-0000-0000-0000000f0002', :S, 'Unlimited Plus', 'recurring', 600000, 'PHP', 'month', null, null, 'public', 'active'),
  ('c1310000-0000-0000-0000-0000000f0003', :S, '5 Class Pack', 'class_pack', 300000, 'PHP', null, 5, 60, 'public', 'active');

-- Recurring memberships, all bought before the studio switched auto-renew on.
-- "due" = the period ended an hour ago (day 0 today); "soon" = renews in 3 days.
insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on,
                         current_period_start, current_period_end, renews_on, created_at) values
  ('c1310000-0000-0000-0000-0000000f1001', :S, 'c1310000-0000-0000-0000-00000000ae01', 'c1310000-0000-0000-0000-0000000f0001', 'active', 450000, 'PHP', current_date - 30, now() - interval '30 days 1 hour', now() - interval '1 hour', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f1003', :S, 'c1310000-0000-0000-0000-00000000ae03', 'c1310000-0000-0000-0000-0000000f0001', 'active', 450000, 'PHP', current_date - 30, now() - interval '30 days 1 hour', now() - interval '1 hour', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f1004', :S, 'c1310000-0000-0000-0000-00000000ae04', 'c1310000-0000-0000-0000-0000000f0001', 'active', 450000, 'PHP', current_date - 30, now() - interval '30 days 1 hour', now() - interval '1 hour', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f1005', :S, 'c1310000-0000-0000-0000-00000000ae05', 'c1310000-0000-0000-0000-0000000f0001', 'active', 450000, 'PHP', current_date - 30, now() - interval '30 days 1 hour', now() - interval '1 hour', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f1006', :S, 'c1310000-0000-0000-0000-00000000ae06', 'c1310000-0000-0000-0000-0000000f0001', 'frozen', 450000, 'PHP', current_date - 30, now() - interval '30 days 1 hour', now() - interval '1 hour', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f1007', :S, 'c1310000-0000-0000-0000-00000000ae07', 'c1310000-0000-0000-0000-0000000f0001', 'active', 450000, 'PHP', current_date - 30, now() - interval '30 days 1 hour', now() - interval '1 hour', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f1008', :S, 'c1310000-0000-0000-0000-00000000ae08', 'c1310000-0000-0000-0000-0000000f0001', 'active', 450000, 'PHP', current_date - 10, now() - interval '10 days', now() + interval '20 days', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f1009', :S, 'c1310000-0000-0000-0000-00000000ae09', 'c1310000-0000-0000-0000-0000000f0001', 'active', 450000, 'PHP', current_date - 27, now() - interval '27 days', now() + interval '3 days', null, now() - interval '40 days'),
  ('c1310000-0000-0000-0000-0000000f100a', :S, 'c1310000-0000-0000-0000-00000000ae0a', 'c1310000-0000-0000-0000-0000000f0001', 'past_due', 450000, 'PHP', current_date - 70, now() - interval '70 days', now() - interval '40 days', null, now() - interval '80 days');
-- renews_on is the studio day of the period end (as advance_membership_period_run sets it).
update memberships ms set renews_on = (ms.current_period_end at time zone current_setting('t.tz'))::date
 where ms.studio_id = 'c1310000-0000-0000-0000-000000000001';
update memberships set cancel_at_period_end = true where id = 'c1310000-0000-0000-0000-0000000f1005';
update memberships set freeze_start = current_date - 1, freeze_end = current_date + 5 where id = 'c1310000-0000-0000-0000-0000000f1006';
update memberships set switch_to_plan_id = 'c1310000-0000-0000-0000-0000000f0002' where id = 'c1310000-0000-0000-0000-0000000f1007';

-- The studio switches auto-renew on now: the trigger stamps when.
update studio_settings set auto_renew_enabled = true where studio_id = :S;
select expect_true('0 turning the switch on stamps auto_renew_enabled_at',
  (select auto_renew_enabled_at > now() - interval '1 minute' from studio_settings where studio_id = :S));

-- ---------------------------------------------------------------------------
-- 15 (first): no invite before any method is saved at the studio.
-- ---------------------------------------------------------------------------
select sweep_auto_renew();
select expect_num('12 no invite goes out before the first method is saved',
  (select count(*) from auto_renew_invites where studio_id = :S), 0);

-- ---------------------------------------------------------------------------
-- 1. Checkout saves a method and sets auto-renew. Bea buys Unlimited.
-- ---------------------------------------------------------------------------
select set_config('t.bea_p', (t131_as('c1310000-0000-0000-0000-0000000000e2',
  $q$select to_jsonb(x) from xendit_begin_purchase('c1310000-0000-0000-0000-000000000001','c1310000-0000-0000-0000-0000000f0001') x$q$) ->> 'purchase_id'), false);
select expect_true('1 Bea begins a checkout', current_setting('t.bea_p') <> '');
select expect_text('1 she keeps "Save this method" ticked',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    format($q$select xendit_purchase_set_save(%L, true)$q$, current_setting('t.bea_p'))) ->> 'ok', 'true');
select expect_text('1 another member cannot set it on her purchase',
  t131_as('c1310000-0000-0000-0000-0000000000e1',
    format($q$select xendit_purchase_set_save(%L, true)$q$, current_setting('t.bea_p'))) ->> 'err', 'PT403');
update xendit_purchases set payment_session_id = 'ps-bea' where id = current_setting('t.bea_p')::uuid;
select expect_text('1 the paid session (with its token) activates',
  xendit_webhook(jsonb_build_object('event', 'payment_session.completed', 'data', jsonb_build_object(
    'payment_session_id', 'ps-bea', 'reference_id', current_setting('t.bea_p'), 'status', 'COMPLETED',
    'amount', 4500, 'currency', 'PHP', 'payment_id', 'py-bea-1', 'payment_token_id', 'pt-bea',
    'channel_code', 'CARDS', 'metadata', jsonb_build_object('purchase_id', current_setting('t.bea_p')))), 'goodtoken') ->> 'result',
  'processed');
select expect_num('1 her method is stored, active, server-side',
  (select count(*) from member_payment_methods where member_id = 'c1310000-0000-0000-0000-00000000ae02'
      and token_id = 'pt-bea' and status = 'active'), 1);
select expect_true('1 her new membership renews automatically',
  (select auto_renew from memberships where member_id = 'c1310000-0000-0000-0000-00000000ae02' and status = 'active'));
select expect_text('1 she sees auto-renew on through my_auto_renew',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) #>> '{memberships,0,auto_renew}', 'true');
select expect_text('1 the studio now offers the checkout box',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) ->> 'checkout_save', 'true');
select set_config('t.pack_p', (t131_as('c1310000-0000-0000-0000-0000000000e2',
  $q$select to_jsonb(x) from xendit_begin_purchase('c1310000-0000-0000-0000-000000000001','c1310000-0000-0000-0000-0000000f0003') x$q$) ->> 'purchase_id'), false);
select expect_text('1 a pack cannot save a method',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    format($q$select xendit_purchase_set_save(%L, true)$q$, current_setting('t.pack_p'))) ->> 'reason', 'not_recurring');

-- Methods for the members whose renewals are tested below (as if saved before).
insert into member_payment_methods (studio_id, member_id, token_id, channel, brand, last4) values
  (:S, 'c1310000-0000-0000-0000-00000000ae01', 'pt-amy', 'CARDS', 'Visa', '4242'),
  (:S, 'c1310000-0000-0000-0000-00000000ae03', 'pt-cara', 'PAYMAYA', 'Maya', '1234'),
  (:S, 'c1310000-0000-0000-0000-00000000ae04', 'pt-dan', 'CARDS', 'Mastercard', '5555'),
  (:S, 'c1310000-0000-0000-0000-00000000ae05', 'pt-eve', 'CARDS', 'Visa', '1111'),
  (:S, 'c1310000-0000-0000-0000-00000000ae06', 'pt-fay', 'CARDS', 'Visa', '2222'),
  (:S, 'c1310000-0000-0000-0000-00000000ae07', 'pt-gus', 'CARDS', 'Visa', '3333'),
  (:S, 'c1310000-0000-0000-0000-00000000ae09', 'pt-ivy', 'CARDS', 'Visa', '9999'),
  (:S, 'c1310000-0000-0000-0000-00000000ae0a', 'pt-jo', 'CARDS', 'Visa', '0000');
update memberships set auto_renew = true where studio_id = :S and member_id <> 'c1310000-0000-0000-0000-00000000ae08';
update memberships set renewal_attempts = 3, renewal_blocked_at = now() - interval '31 days'
 where id = 'c1310000-0000-0000-0000-0000000f100a';

-- ---------------------------------------------------------------------------
-- 2. A save-only session (Profile, Add a payment method). Hal saves later in
--    test 12; first an abandoned one: it expires and nobody is emailed.
-- ---------------------------------------------------------------------------
select set_config('t.hal_s1', (t131_as('c1310000-0000-0000-0000-0000000000e8',
  $q$select to_jsonb(payment_method_begin('c1310000-0000-0000-0000-000000000001'))$q$) #>> '{}'), false);
select expect_text('2 a save session is kind save, amount 0',
  (select kind || ':' || amount_cents from xendit_purchases where id = current_setting('t.hal_s1')::uuid), 'save:0');
select xendit_webhook(jsonb_build_object('event', 'payment_session.expired', 'data', jsonb_build_object(
  'reference_id', current_setting('t.hal_s1'), 'status', 'EXPIRED',
  'metadata', jsonb_build_object('purchase_id', current_setting('t.hal_s1')))), 'goodtoken');
select expect_text('2 an abandoned save session just ends',
  (select status from xendit_purchases where id = current_setting('t.hal_s1')::uuid), 'failed');
select expect_num('2 and emails nobody',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae08'
      and template_key = 'xendit_purchase_failed'), 0);

-- ---------------------------------------------------------------------------
-- 3. Renewal, and the sweep (it is about noon, studio time).
-- ---------------------------------------------------------------------------
select set_config('t.sw1', sweep_auto_renew()::text, false);
select expect_num('3 Amy is charged once on day 0', t131_charges('c1310000-0000-0000-0000-0000000f1001'), 1);
select expect_text('3 at the list price, attempt 1, pending',
  (select amount_cents || ':' || attempt || ':' || status || ':' || (renews_membership_id = auto_membership_id)
     from xendit_purchases where id = t131_last('c1310000-0000-0000-0000-0000000f1001')), '450000:1:pending:true');
select expect_true('3 the charge was posted (pg_net request id kept)',
  (select net_request_id is not null from xendit_purchases where id = t131_last('c1310000-0000-0000-0000-0000000f1001')));
select set_config('t.amy_x', t131_last('c1310000-0000-0000-0000-0000000f1001')::text, false);
select set_config('t.amy_end0', (select current_period_end::text from memberships where id = 'c1310000-0000-0000-0000-0000000f1001'), false);
select t131_answer(current_setting('t.amy_x')::uuid, 'SUCCEEDED');
select expect_text('3 the charge succeeded', (select status from xendit_purchases where id = current_setting('t.amy_x')::uuid), 'succeeded');
select expect_true('3 a new period starts from the old end, active',
  (select status = 'active' and current_period_start = current_setting('t.amy_end0')::timestamptz
          and current_period_end > now() + interval '25 days'
     from memberships where id = 'c1310000-0000-0000-0000-0000000f1001'));
select expect_num('3 one payment row, source auto_renew',
  (select count(*) from payments where membership_id = 'c1310000-0000-0000-0000-0000000f1001'
      and source = 'auto_renew' and amount_cents = 450000 and status = 'succeeded'), 1);
select expect_num('3 the receipt goes out (plan_purchased)',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae01'
      and template_key = 'plan_purchased' and channel = 'email'), 1);
select expect_true('3 last charge recorded as ok',
  (select last_charge_ok and renewal_attempts = 0 from memberships where id = 'c1310000-0000-0000-0000-0000000f1001'));
select sweep_auto_renew();
select expect_num('3 the sweep never charges a paid period again', t131_charges('c1310000-0000-0000-0000-0000000f1001'), 1);
select expect_text('3 a webhook for the same charge is idempotent',
  xendit_webhook(jsonb_build_object('event', 'payment.capture', 'data', jsonb_build_object(
    'payment_id', 'py-amy-x', 'reference_id', current_setting('t.amy_x'), 'status', 'SUCCEEDED',
    'request_amount', 4500, 'currency', 'PHP', 'metadata', jsonb_build_object('purchase_id', current_setting('t.amy_x')))), 'goodtoken') ->> 'result',
  'processed');
select expect_text('3 the replay of that event is a duplicate',
  xendit_webhook(jsonb_build_object('event', 'payment.capture', 'data', jsonb_build_object(
    'payment_id', 'py-amy-x', 'reference_id', current_setting('t.amy_x'), 'status', 'SUCCEEDED',
    'request_amount', 4500, 'currency', 'PHP', 'metadata', jsonb_build_object('purchase_id', current_setting('t.amy_x')))), 'goodtoken') ->> 'result',
  'duplicate');
select expect_num('3 still one payment row', (select count(*) from payments where membership_id = 'c1310000-0000-0000-0000-0000000f1001'), 1);
select expect_text('3 Sales shows it as Auto-renew',
  (select payment_source from sales_history(:S, current_date - 1, current_date + 1)
    where membership_id = 'c1310000-0000-0000-0000-0000000f1001'), 'Auto-renew (Xendit)');

-- ---------------------------------------------------------------------------
-- 4. Cara: failure on day 0, 2 and 5.
-- ---------------------------------------------------------------------------
select expect_num('4 Cara was charged on day 0', t131_charges('c1310000-0000-0000-0000-0000000f1003'), 1);
select t131_answer(t131_last('c1310000-0000-0000-0000-0000000f1003'), 'FAILED', 'INSUFFICIENT_BALANCE');
select expect_text('4 one failure counted, still active and bookable',
  (select renewal_attempts || ':' || status || ':' || (renewal_blocked_at is null) from memberships where id = 'c1310000-0000-0000-0000-0000000f1003'),
  '1:active:true');
select expect_num('4 one warm email, not the checkout failure email',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae03'
      and template_key = 'auto_renew_failed' and channel = 'email'), 1);
select expect_num('4 the checkout failure email is not sent',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae03' and template_key = 'xendit_purchase_failed'), 0);
select expect_text('4 the email names Maya and the next try',
  (select (payload ->> 'method') || '|' || (payload ->> 'next_try' <> '') from notifications
    where member_id = 'c1310000-0000-0000-0000-00000000ae03' and template_key = 'auto_renew_failed' and channel = 'email' limit 1),
  'Maya account|true');
select sweep_membership_periods();
select expect_text('4 the period sweep does not mark it past_due while retries run',
  (select status::text from memberships where id = 'c1310000-0000-0000-0000-0000000f1003'), 'active');
select sweep_auto_renew();
select expect_num('4 no second try on day 0', t131_charges('c1310000-0000-0000-0000-0000000f1003'), 1);
select t131_age('c1310000-0000-0000-0000-0000000f1003', 1);
select sweep_auto_renew();
select expect_num('4 no try on day 1', t131_charges('c1310000-0000-0000-0000-0000000f1003'), 1);
select t131_age('c1310000-0000-0000-0000-0000000f1003', 1);
select sweep_auto_renew();
select expect_num('4 the second try on day 2', t131_charges('c1310000-0000-0000-0000-0000000f1003'), 2);
select t131_answer(t131_last('c1310000-0000-0000-0000-0000000f1003'), 'FAILED', 'CARD_DECLINED');
select expect_num('4 two failures', (select renewal_attempts from memberships where id = 'c1310000-0000-0000-0000-0000000f1003'), 2);
select t131_age('c1310000-0000-0000-0000-0000000f1003', 2);
select sweep_auto_renew();
select expect_num('4 no try on day 4', t131_charges('c1310000-0000-0000-0000-0000000f1003'), 2);
select expect_text('4 still bookable on her plan before the third failure',
  (select coalesce(r ->> 'failure_reason', '') || ':' || (r ->> 'payment_source')
     from (select to_jsonb(book_class('c1310000-0000-0000-0000-0000000c0001', 'c1310000-0000-0000-0000-00000000ae03', 'member')) r) x),
  ':membership');
select t131_age('c1310000-0000-0000-0000-0000000f1003', 1);
select sweep_auto_renew();
select expect_num('4 the third try on day 5', t131_charges('c1310000-0000-0000-0000-0000000f1003'), 3);
select t131_answer(t131_last('c1310000-0000-0000-0000-0000000f1003'), 'FAILED', 'CARD_DECLINED');
select expect_text('4 after the third failure: past_due, blocked',
  (select status || ':' || renewal_attempts || ':' || (renewal_blocked_at is not null) from memberships where id = 'c1310000-0000-0000-0000-0000000f1003'),
  'past_due:3:true');
select expect_num('4 three warm emails in all',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae03'
      and template_key = 'auto_renew_failed' and channel = 'email'), 3);
select expect_true('4 her plan no longer books (no grace after the third failure)',
  (select r ->> 'failure_reason' is not null or coalesce(r ->> 'payment_source', '') <> 'membership'
     from (select to_jsonb(book_class('c1310000-0000-0000-0000-0000000c0002', 'c1310000-0000-0000-0000-00000000ae03', 'member')) r) x));
select expect_num('4 the class she booked before still stands',
  (select count(*) from bookings where occurrence_id = 'c1310000-0000-0000-0000-0000000c0001'
      and member_id = 'c1310000-0000-0000-0000-00000000ae03' and status = 'booked'), 1);
select sweep_auto_renew();
select expect_num('4 no fourth try', t131_charges('c1310000-0000-0000-0000-0000000f1003'), 3);
select expect_text('4 she sees it blocked in my_auto_renew',
  t131_as('c1310000-0000-0000-0000-0000000000e3',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) #>> '{memberships,0,blocked}', 'true');
select expect_text('4 it is in the retention view',
  t131_as('c1310000-0000-0000-0000-0000000000a1',
    $q$select to_jsonb(count(*)) from retention_payment_failed('c1310000-0000-0000-0000-000000000001')
        where member_id = 'c1310000-0000-0000-0000-00000000ae03' and blocked$q$) #>> '{}', '1');

-- ---------------------------------------------------------------------------
-- 5. Cara pays by hand (Pay now): past_due clears, the new period starts.
-- ---------------------------------------------------------------------------
select set_config('t.cara_p', (t131_as('c1310000-0000-0000-0000-0000000000e3',
  $q$select to_jsonb(x) from xendit_begin_purchase('c1310000-0000-0000-0000-000000000001','c1310000-0000-0000-0000-0000000f0001') x$q$) ->> 'purchase_id'), false);
select expect_text('5 Pay now renews the same membership',
  (select renews_membership_id::text from xendit_purchases where id = current_setting('t.cara_p')::uuid),
  'c1310000-0000-0000-0000-0000000f1003');
select xendit_webhook(jsonb_build_object('event', 'payment.capture', 'data', jsonb_build_object(
  'payment_id', 'py-cara-hand', 'reference_id', current_setting('t.cara_p'), 'status', 'SUCCEEDED',
  'request_amount', 4500, 'currency', 'PHP', 'metadata', jsonb_build_object('purchase_id', current_setting('t.cara_p')))), 'goodtoken');
select expect_text('5 active again, failures cleared',
  (select status || ':' || renewal_attempts || ':' || (renewal_blocked_at is null) from memberships where id = 'c1310000-0000-0000-0000-0000000f1003'),
  'active:0:true');
select expect_num('5 one membership, not two',
  (select count(*) from memberships where member_id = 'c1310000-0000-0000-0000-00000000ae03'), 1);
select expect_text('5 and she books on her plan again',
  (select coalesce(r ->> 'failure_reason', '') || ':' || (r ->> 'payment_source')
     from (select to_jsonb(book_class('c1310000-0000-0000-0000-0000000c0003', 'c1310000-0000-0000-0000-00000000ae03', 'member')) r) x),
  ':membership');

-- ---------------------------------------------------------------------------
-- 6. Dan: one failure, then Retry.
-- ---------------------------------------------------------------------------
select t131_answer(t131_last('c1310000-0000-0000-0000-0000000f1004'), 'FAILED', 'CARD_DECLINED');
select expect_text('6 another member cannot retry Dan''s plan',
  t131_as('c1310000-0000-0000-0000-0000000000e1',
    $q$select auto_renew_retry('c1310000-0000-0000-0000-0000000f1004')$q$) ->> 'err', 'PT403');
select expect_text('6 Dan retries: charged at once',
  t131_as('c1310000-0000-0000-0000-0000000000e4',
    $q$select auto_renew_retry('c1310000-0000-0000-0000-0000000f1004')$q$) ->> 'ok', 'true');
select expect_text('6 never two pending at once',
  t131_as('c1310000-0000-0000-0000-0000000000e4',
    $q$select auto_renew_retry('c1310000-0000-0000-0000-0000000f1004')$q$) ->> 'reason', 'pending');
select expect_text('6 the desk is refused while it is pending too',
  t131_as('c1310000-0000-0000-0000-0000000000d1',
    $q$select staff_auto_renew_retry('c1310000-0000-0000-0000-0000000f1004')$q$) ->> 'reason', 'pending');
select t131_answer(t131_last('c1310000-0000-0000-0000-0000000f1004'), 'SUCCEEDED');
select expect_text('6 the retry renewed it',
  (select status || ':' || renewal_attempts || ':' || last_charge_ok from memberships where id = 'c1310000-0000-0000-0000-0000000f1004'),
  'active:0:true');

-- ---------------------------------------------------------------------------
-- 7. Eve asked to stop at the period end: never charged.
-- ---------------------------------------------------------------------------
select expect_num('7 a cancelling plan is not charged', t131_charges('c1310000-0000-0000-0000-0000000f1005'), 0);
select expect_text('7 even by Retry now',
  t131_as('c1310000-0000-0000-0000-0000000000d1',
    $q$select staff_auto_renew_retry('c1310000-0000-0000-0000-0000000f1005')$q$) ->> 'reason', 'cancelling');

-- ---------------------------------------------------------------------------
-- 8. Fay is frozen: skipped, then charged once the freeze ends.
-- ---------------------------------------------------------------------------
select expect_num('8 a frozen plan is not charged', t131_charges('c1310000-0000-0000-0000-0000000f1006'), 0);
update memberships set status = 'active', freeze_start = null, freeze_end = null where id = 'c1310000-0000-0000-0000-0000000f1006';
select sweep_auto_renew();
select expect_num('8 back from the freeze, it is charged', t131_charges('c1310000-0000-0000-0000-0000000f1006'), 1);

-- ---------------------------------------------------------------------------
-- 9. Gus switches to Unlimited Plus at renewal.
-- ---------------------------------------------------------------------------
select expect_text('9 the charge is the new plan, at its price, as a new membership',
  (select plan_id::text || ':' || amount_cents || ':' || (renews_membership_id is null)
     from xendit_purchases where id = t131_last('c1310000-0000-0000-0000-0000000f1007')),
  'c1310000-0000-0000-0000-0000000f0002:600000:true');
select t131_answer(t131_last('c1310000-0000-0000-0000-0000000f1007'), 'SUCCEEDED');
select expect_true('9 the new plan starts with auto-renew on',
  (select auto_renew from memberships where member_id = 'c1310000-0000-0000-0000-00000000ae07'
      and plan_id = 'c1310000-0000-0000-0000-0000000f0002' and status = 'active'));
select plan_change_sweep_run();
select expect_text('9 the old plan ends as switched',
  (select status || ':' || cancellation_reason from memberships where id = 'c1310000-0000-0000-0000-0000000f1007'),
  'cancelled:switched plan');

-- ---------------------------------------------------------------------------
-- 10. Ivy renews in three days: one reminder.
-- ---------------------------------------------------------------------------
select expect_num('10 one reminder three days before',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae09'
      and template_key = 'auto_renew_reminder' and channel = 'email'), 1);
select expect_text('10 it says the amount',
  (select payload ->> 'amount' from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae09'
      and template_key = 'auto_renew_reminder' and channel = 'email' limit 1), fmt_money(450000, 'PHP'));
select sweep_auto_renew();
select expect_num('10 and only once', (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae09'
      and template_key = 'auto_renew_reminder' and channel = 'email'), 1);
select expect_num('10 Ivy is not charged early', t131_charges('c1310000-0000-0000-0000-0000000f1009'), 0);

-- ---------------------------------------------------------------------------
-- 11. Jo: blocked 31 days ago, still unpaid. It ends; one email; no charge.
-- ---------------------------------------------------------------------------
select expect_text('11 it ends (expired)', (select status::text from memberships where id = 'c1310000-0000-0000-0000-0000000f100a'), 'expired');
select expect_num('11 one "has ended" email',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae0a'
      and template_key = 'auto_renew_ended' and channel = 'email'), 1);
select expect_num('11 no charge for it', t131_charges('c1310000-0000-0000-0000-0000000f100a'), 0);
select sweep_auto_renew();
select expect_num('11 and the email is not repeated',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae0a' and template_key = 'auto_renew_ended'), 1);

-- ---------------------------------------------------------------------------
-- 12. Hal, on a recurring plan from before the switch: one invite and a Home
--     card; saving a method closes it and turns auto-renew on.
-- ---------------------------------------------------------------------------
select expect_num('12 Hal gets one invite email',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae08'
      and template_key = 'auto_renew_invite' and channel = 'email'), 1);
select expect_num('12 Bea, who bought after the switch, gets none',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae02' and template_key = 'auto_renew_invite'), 0);
select expect_num('12 members with a method get none',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae01' and template_key = 'auto_renew_invite'), 0);
select expect_text('12 his Home card shows',
  t131_as('c1310000-0000-0000-0000-0000000000e8',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) ->> 'invite_open', 'true');
select sweep_auto_renew();
select expect_num('12 the invite is sent once',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae08' and template_key = 'auto_renew_invite'), 1);
select set_config('t.hal_s2', (t131_as('c1310000-0000-0000-0000-0000000000e8',
  $q$select to_jsonb(payment_method_begin('c1310000-0000-0000-0000-000000000001'))$q$) #>> '{}'), false);
select expect_text('12 the save session completes through the webhook',
  xendit_webhook(jsonb_build_object('event', 'payment_session.completed', 'data', jsonb_build_object(
    'reference_id', current_setting('t.hal_s2'), 'status', 'COMPLETED', 'amount', 0, 'currency', 'PHP',
    'payment_token_id', 'pt-hal', 'metadata', jsonb_build_object('purchase_id', current_setting('t.hal_s2')))), 'goodtoken') ->> 'result',
  'processed');
select expect_text('12 his return adds brand and last four',
  t131_as('c1310000-0000-0000-0000-0000000000e8',
    format($q$select payment_method_return_apply(%L, 'COMPLETED', 'pt-hal', 'CARDS', 'Visa', '4111111111114242')$q$,
           current_setting('t.hal_s2'))) ->> 'ok', 'true');
select expect_text('12 he sees "Visa" ending 4242 and nothing more',
  (t131_as('c1310000-0000-0000-0000-0000000000e8',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) -> 'method')::text,
  '{"brand": "Visa", "last4": "4242", "channel": "CARDS"}');
select expect_text('12 the card goes once a method is saved',
  t131_as('c1310000-0000-0000-0000-0000000000e8',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) ->> 'invite_open', 'false');
select expect_true('12 and his plan now renews automatically',
  (select auto_renew from memberships where id = 'c1310000-0000-0000-0000-0000000f1008'));
select expect_num('12 the save charged nothing and sent no receipt',
  (select count(*) from notifications where member_id = 'c1310000-0000-0000-0000-00000000ae08' and template_key in ('plan_purchased', 'xendit_purchase_failed')), 0);
select expect_text('12 the save session is marked succeeded',
  (select status from xendit_purchases where id = current_setting('t.hal_s2')::uuid), 'succeeded');
-- Replace: a second save retires the first token.
select set_config('t.hal_s3', (t131_as('c1310000-0000-0000-0000-0000000000e8',
  $q$select to_jsonb(payment_method_begin('c1310000-0000-0000-0000-000000000001'))$q$) #>> '{}'), false);
select expect_text('12 replacing returns the old token to cancel on Xendit',
  t131_as('c1310000-0000-0000-0000-0000000000e8',
    format($q$select payment_method_return_apply(%L, 'COMPLETED', 'pt-hal-2', 'PAYMAYA', 'Maya', '09171234567')$q$,
           current_setting('t.hal_s3'))) ->> 'replaced_token_id', 'pt-hal');
select expect_num('12 one active method per member',
  (select count(*) from member_payment_methods where member_id = 'c1310000-0000-0000-0000-00000000ae08' and status = 'active'), 1);
-- Remove turns auto-renew off and hands back the token.
select expect_text('12 remove hands back the token',
  t131_as('c1310000-0000-0000-0000-0000000000e8',
    $q$select payment_method_remove('c1310000-0000-0000-0000-000000000001')$q$) ->> 'token_id', 'pt-hal-2');
select expect_true('12 and turns auto-renew off',
  (select not auto_renew from memberships where id = 'c1310000-0000-0000-0000-0000000f1008'));
select expect_text('12 auto-renew cannot be switched on without a method',
  t131_as('c1310000-0000-0000-0000-0000000000e8',
    $q$select set_auto_renew('c1310000-0000-0000-0000-0000000f1008', true)$q$) ->> 'reason', 'no_method');

-- ---------------------------------------------------------------------------
-- 13. Nobody reads another member's method; staff guards hold.
-- ---------------------------------------------------------------------------
select expect_text('13 a member cannot read the methods table',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    $q$select to_jsonb(count(*)) from member_payment_methods$q$) ->> 'err', '42501');
select expect_text('13 my_auto_renew shows only her own method',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) #>> '{method,last4}', null);
select expect_text('13 a member cannot read the staff view of another member',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    $q$select staff_auto_renew('c1310000-0000-0000-0000-00000000ae01')$q$) ->> 'err', 'PT403');
select expect_text('13 a member cannot turn off another member''s auto-renew',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    $q$select set_auto_renew('c1310000-0000-0000-0000-0000000f1001', false)$q$) ->> 'err', 'PT403');
select expect_text('13 nor through the staff function',
  t131_as('c1310000-0000-0000-0000-0000000000e2',
    $q$select staff_auto_renew_off('c1310000-0000-0000-0000-0000000f1001')$q$) ->> 'err', 'PT403');
select expect_text('13 a signed-in stranger is refused my_auto_renew',
  t131_as('c1310000-0000-0000-0000-0000000000a1',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) ->> 'err', 'PT403');
select expect_text('13 the desk sees brand and last four only',
  (t131_as('c1310000-0000-0000-0000-0000000000d1',
    $q$select staff_auto_renew('c1310000-0000-0000-0000-00000000ae01')$q$) -> 'method')::text,
  '{"brand": "Visa", "last4": "4242", "channel": "CARDS"}');
select expect_text('13 the desk turns auto-renew off (audited)',
  t131_as('c1310000-0000-0000-0000-0000000000d1',
    $q$select staff_auto_renew_off('c1310000-0000-0000-0000-0000000f1004')$q$) ->> 'ok', 'true');
select expect_num('13 with an audit row',
  (select count(*) from audit_logs where entity_id = 'c1310000-0000-0000-0000-0000000f1004'
      and action = 'membership.auto_renew_set' and actor_user_id = 'c1310000-0000-0000-0000-0000000000d1'), 1);
select expect_text('13 the filter reads on and off (Cara paid, nobody is failing now)',
  t131_as('c1310000-0000-0000-0000-0000000000d1',
    $q$select to_jsonb(string_agg(state, ',' order by state)) from (select distinct state
        from staff_auto_renew_states('c1310000-0000-0000-0000-000000000001')) x$q$) #>> '{}', 'off,on');
select expect_text('13 a member cannot call the staff filter',
  t131_as('c1310000-0000-0000-0000-0000000000e1',
    $q$select to_jsonb(count(*)) from staff_auto_renew_states('c1310000-0000-0000-0000-000000000001')$q$) ->> 'err', 'PT403');
select expect_text('13 anon cannot call any of it',
  t131_anon($q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) ->> 'err', '42501');

-- ---------------------------------------------------------------------------
-- 14. The Xendit account moves (a different key): methods unusable, re-link.
-- ---------------------------------------------------------------------------
update studio_payment_providers set key_last4 = 'new1' where studio_id = :S and provider = 'xendit';
select expect_num('14 no saved method stays usable',
  (select count(*) from member_payment_methods where studio_id = :S and status = 'active'), 0);
select expect_num('14 auto-renew is off everywhere',
  (select count(*) from memberships where studio_id = :S and auto_renew), 0);
select expect_text('14 Amy is asked to add her method again',
  t131_as('c1310000-0000-0000-0000-0000000000e1',
    $q$select my_auto_renew('c1310000-0000-0000-0000-000000000001')$q$) ->> 'relink', 'true');

-- ---------------------------------------------------------------------------
-- 15. Grants.
-- ---------------------------------------------------------------------------
select expect_num('15 anon surface is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't131\_%' and p.proname <> 'call_jsonb'), 16);
select expect_num('15 no internal auto-renew function is client-reachable',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute')
      and p.proname in ('auto_renew_charge_run', 'auto_renew_failed_run', 'auto_renew_reconcile_run',
                        'sweep_auto_renew', 'auto_renew_method_saved_run', 'xendit_note_token_run',
                        'auto_renew_managed_run', 'auto_renew_due_date_run')), 0);
select expect_true('15 the methods table is closed to every client role',
  not has_table_privilege('authenticated', 'member_payment_methods', 'select')
  and not has_table_privilege('anon', 'member_payment_methods', 'select')
  and not has_table_privilege('authenticated', 'auto_renew_invites', 'select'));

select 'auto_renew_test: all assertions passed' as result;
