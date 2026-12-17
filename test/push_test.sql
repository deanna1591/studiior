-- =============================================================================
-- STUDIIOR — PUSH NOTIFICATIONS (Decision 128, migration 20260833890000)
--
--   device_tokens RLS parity and the two RPCs; an outbox row beside each listed
--   email event and never otherwise; dispatch signs and posts, a dead token is
--   revoked from the route's answer, duplicates within a minute coalesce; the
--   owner panel, the test push and the delete scrub; anon stays sixteen.
--
--   The dispatch URL is pointed at a dead local port, so nothing leaves the box.
-- =============================================================================

\set ON_ERROR_STOP on
set client_min_messages = notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual,'null'); end if;
end $$;
-- Run a statement as a signed-in user; return the SQLSTATE it raised, or 'ok'.
create or replace function expect_call(p_uid text, p_sql text)
returns text language plpgsql as $$
declare v text := 'ok';
begin
  perform set_config('request.jwt.claim.sub', p_uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute p_sql;
  exception when others then
    v := sqlstate;
  end;
  execute 'reset role';
  return v;
end $$;

update notification_config set value = 'http://127.0.0.1:9/push-dispatch-test' where key = 'push_dispatch_url';

-- --- Fixtures: 1280 ---------------------------------------------------------
insert into auth.users (id) values
  ('12800000-0000-0000-0000-0000000000a1'),   -- owner of studio 1
  ('12800000-0000-0000-0000-0000000000a2'),   -- member A
  ('12800000-0000-0000-0000-0000000000a3'),   -- member B
  ('12800000-0000-0000-0000-0000000000a4'),   -- nobody at studio 1
  ('12800000-0000-0000-0000-0000000000a5'),   -- owner of studio 2
  ('12800000-0000-0000-0000-0000000000a6');   -- member C, no device
insert into profiles (id, email) values
  ('12800000-0000-0000-0000-0000000000a1','pu-owner@example.com'),
  ('12800000-0000-0000-0000-0000000000a2','pu-a@example.com'),
  ('12800000-0000-0000-0000-0000000000a3','pu-b@example.com'),
  ('12800000-0000-0000-0000-0000000000a4','pu-nobody@example.com'),
  ('12800000-0000-0000-0000-0000000000a5','pu-owner2@example.com'),
  ('12800000-0000-0000-0000-0000000000a6','pu-c@example.com');
insert into studios (id, name, slug, timezone, currency, status) values
  ('12800000-0000-0000-0000-000000000001','Push Studio','push-test','Asia/Manila','PHP','active'),
  ('12800000-0000-0000-0000-000000000002','Other Studio','push-other','Asia/Manila','PHP','active');
insert into studio_settings (studio_id) values
  ('12800000-0000-0000-0000-000000000001'), ('12800000-0000-0000-0000-000000000002');
insert into studio_staff (studio_id, user_id, email, role) values
  ('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-0000000000a1','pu-owner@example.com','owner'),
  ('12800000-0000-0000-0000-000000000002','12800000-0000-0000-0000-0000000000a5','pu-owner2@example.com','owner');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('12800000-0000-0000-0000-00000000aa02','12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-0000000000a2','Ana','A','pu-a@example.com','active'),
  ('12800000-0000-0000-0000-00000000aa03','12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-0000000000a3','Bea','B','pu-b@example.com','active'),
  ('12800000-0000-0000-0000-00000000aa06','12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-0000000000a6','Cy','C','pu-c@example.com','active');

-- === 1. Tokens: register, RLS parity, refusals ================================
select expect_text('member A registers an iPhone token',
  expect_call('12800000-0000-0000-0000-0000000000a2',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','ios','tokA-ios-0000000001','1.1.0')$q$), 'ok');
select expect_text('member B registers an Android token',
  expect_call('12800000-0000-0000-0000-0000000000a3',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','android','tokB-and-0000000001','1.1.0')$q$), 'ok');
select expect_text('the owner registers a phone too',
  expect_call('12800000-0000-0000-0000-0000000000a1',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','ios','tokO-ios-0000000001','1.1.0')$q$), 'ok');

-- RLS parity: each sees only their own row.
begin;
select set_config('request.jwt.claim.sub','12800000-0000-0000-0000-0000000000a3',true);
set local role authenticated;
select expect_num('member B sees exactly one token (her own)', (select count(*) from device_tokens), 1);
select expect_num('member B cannot see member A''s token',
  (select count(*) from device_tokens where token = 'tokA-ios-0000000001'), 0);
commit;
begin;
select set_config('request.jwt.claim.sub','12800000-0000-0000-0000-0000000000a1',true);
set local role authenticated;
select expect_num('the owner cannot read members'' tokens either', (select count(*) from device_tokens), 1);
commit;
select expect_text('anon has no grant on device_tokens at all',
  has_table_privilege('anon','device_tokens','select')::text, 'false');

-- Writes only through the RPCs: no direct insert or update grant.
select expect_text('member B cannot insert a token row directly',
  expect_call('12800000-0000-0000-0000-0000000000a3',
    $q$insert into device_tokens (user_id, studio_id, platform, token) values ('12800000-0000-0000-0000-0000000000a3','12800000-0000-0000-0000-000000000001','ios','direct-000000001')$q$), '42501');
select expect_text('member B cannot update a token row directly',
  expect_call('12800000-0000-0000-0000-0000000000a3',
    $q$update device_tokens set revoked_at = now() where true$q$), '42501');

-- Revoke: own only.
select expect_text('member B revoking member A''s token returns 0',
  expect_call('12800000-0000-0000-0000-0000000000a3',
    $q$do $d$ begin if revoke_device_token('tokA-ios-0000000001') <> 0 then raise exception 'revoked someone else''s'; end if; end $d$$q$), 'ok');
select expect_num('member A''s token is still live',
  (select count(*) from device_tokens where token = 'tokA-ios-0000000001' and revoked_at is null), 1);

-- A caller the check has never seen, and staff of another studio.
select expect_text('a user with no member or staff row at the studio is refused PT403',
  expect_call('12800000-0000-0000-0000-0000000000a4',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','ios','tokN-ios-0000000001','1.1.0')$q$), 'PT403');
select expect_text('the owner of another studio is refused PT403',
  expect_call('12800000-0000-0000-0000-0000000000a5',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','ios','tokX-ios-0000000001','1.1.0')$q$), 'PT403');
select expect_text('a bad platform is refused PT400',
  expect_call('12800000-0000-0000-0000-0000000000a2',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','web','tokA-web-0000000001','1.1.0')$q$), 'PT400');
select expect_text('anon cannot execute register_device_token',
  has_function_privilege('anon','register_device_token(uuid,text,text,text)','execute')::text, 'false');

-- A token signed in by someone else on the same phone moves to them.
select expect_text('member C signs in on member B''s phone',
  expect_call('12800000-0000-0000-0000-0000000000a6',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','android','tokB-and-0000000001','1.1.0')$q$), 'ok');
select expect_text('the token now belongs to member C',
  (select user_id::text from device_tokens where token = 'tokB-and-0000000001'), '12800000-0000-0000-0000-0000000000a6');
select expect_text('member B signs back in on it',
  expect_call('12800000-0000-0000-0000-0000000000a3',
    $q$select register_device_token('12800000-0000-0000-0000-000000000001','android','tokB-and-0000000001','1.1.0')$q$), 'ok');

-- my_push_state: the studio id and the booking count; signed-in only.
select expect_text('my_push_state answers a member',
  expect_call('12800000-0000-0000-0000-0000000000a2', $q$select my_push_state('push-test')$q$), 'ok');
select expect_text('anon cannot execute my_push_state',
  has_function_privilege('anon','my_push_state(text)','execute')::text, 'false');

-- === 2. The outbox beside each listed email event ============================
do $$
declare k text; v uuid;
begin
  foreach k in array array['booking_confirmed','flex_booking_pending','flex_booking_confirmed',
      'free_booking_confirmed','class_cancelled','flex_booking_not_confirmed','waitlist_offer',
      'class_reminder','credit_expiry','membership_expiring','plan_purchased','product_order_paid'] loop
    v := queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
           k, jsonb_build_object('manage_link','https://push-test.studiior.app/class/x','occurrence_id', k || '-occ'),
           'pt:' || k, now());
    perform expect_num('email row written for ' || k, (select count(*) from notifications where id = v), 1);
    perform expect_num('push outbox row written beside ' || k,
      (select count(*) from push_outbox where dedupe_key = 'pt:' || k || ':push'
          and notification_id = v and user_id = '12800000-0000-0000-0000-0000000000a2'), 1);
  end loop;
  foreach k in array array['message_to_studio','website_message_to_studio'] loop
    v := queue_shift_notice('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-0000000000a1',
           k, jsonb_build_object('reply_url','https://app.studiior.com/messages/x'), 'pt:' || k);
    perform expect_num('push outbox row written beside staff ' || k,
      (select count(*) from push_outbox where dedupe_key = 'pt:' || k || ':push'
          and user_id = '12800000-0000-0000-0000-0000000000a1'), 1);
  end loop;
end $$;

-- Not for another template; not when the email is stopped; not with no device.
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
  'challenge_joined', '{}'::jsonb, 'pt:challenge_joined', now());
select expect_num('a template outside the push list writes no outbox row',
  (select count(*) from push_outbox where dedupe_key = 'pt:challenge_joined:push'), 0);

insert into notification_preferences (studio_id, member_id, booking_email)
values ('12800000-0000-0000-0000-000000000001', '12800000-0000-0000-0000-00000000aa03', false)
on conflict (member_id) do update set booking_email = false;
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa03',
  'booking_confirmed', '{}'::jsonb, 'pt:pref-off', now());
select expect_num('a member preference that stops the email stops the push',
  (select count(*) from push_outbox where dedupe_key = 'pt:pref-off:push'), 0);

update studio_settings set disabled_templates = array['class_reminder']
 where studio_id = '12800000-0000-0000-0000-000000000001';
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
  'class_reminder', '{}'::jsonb, 'pt:studio-off', now());
select expect_num('a studio switch that stops the email stops the push',
  (select count(*) from push_outbox where dedupe_key = 'pt:studio-off:push'), 0);
update studio_settings set disabled_templates = '{}' where studio_id = '12800000-0000-0000-0000-000000000001';

update device_tokens set revoked_at = now() where user_id = '12800000-0000-0000-0000-0000000000a6';
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa06',
  'booking_confirmed', '{}'::jsonb, 'pt:no-device', now());
select expect_num('a member with no live device gets the email and no outbox row',
  (select count(*) from push_outbox where dedupe_key = 'pt:no-device:push'), 0);

select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
  'booking_confirmed', '{}'::jsonb, 'pt:booking_confirmed', now());
select expect_num('the same email event twice writes one outbox row',
  (select count(*) from push_outbox where dedupe_key = 'pt:booking_confirmed:push'), 1);

-- === 3. Signing ===============================================================
select expect_text('push_sign matches the route''s HMAC vector (test/push.test.mjs)',
  push_sign(repeat('ab', 32), 1764720000, '{"a": 1, "b": "é"}'),
  '511c7fa62d39953588e3994d7ef09a5416ada333aa203bfd508e8c4a9ab4ebe9');
select expect_text('authenticated cannot execute push_sign',
  has_function_privilege('authenticated','push_sign(text,bigint,text)','execute')::text, 'false');
select expect_text('authenticated cannot execute dispatch_push',
  has_function_privilege('authenticated','dispatch_push()','execute')::text, 'false');
select expect_text('authenticated cannot execute push_dispatch_key',
  has_function_privilege('authenticated','push_dispatch_key(uuid)','execute')::text, 'false');

-- === 4. Not connected: the outbox is skipped, nothing is posted ===============
select dispatch_push();
select expect_num('with no dispatch key every due row is skipped',
  (select count(*) from push_outbox where studio_id = '12800000-0000-0000-0000-000000000001'
      and status = 'skipped' and skip_reason = 'not connected'), 14);
select expect_num('and no delivery was attempted', (select count(*) from push_deliveries), 0);

-- === 5. Connect: owner only ===================================================
select expect_text('a member cannot set the dispatch key (PT403)',
  expect_call('12800000-0000-0000-0000-0000000000a2',
    $q$select set_push_dispatch_key('12800000-0000-0000-0000-000000000001', repeat('cd',32))$q$), 'PT403');
select expect_text('the other studio''s owner cannot set it (PT403)',
  expect_call('12800000-0000-0000-0000-0000000000a5',
    $q$select set_push_dispatch_key('12800000-0000-0000-0000-000000000001', repeat('cd',32))$q$), 'PT403');
select expect_text('a malformed key is refused (PT400)',
  expect_call('12800000-0000-0000-0000-0000000000a1',
    $q$select set_push_dispatch_key('12800000-0000-0000-0000-000000000001', 'not-hex')$q$), 'PT400');
select expect_text('the owner connects',
  expect_call('12800000-0000-0000-0000-0000000000a1',
    $q$select set_push_dispatch_key('12800000-0000-0000-0000-000000000001', repeat('cd',32))$q$), 'ok');
select expect_text('connecting again replaces the key',
  expect_call('12800000-0000-0000-0000-0000000000a1',
    $q$select set_push_dispatch_key('12800000-0000-0000-0000-000000000001', repeat('ef',32))$q$), 'ok');
select expect_num('one Vault secret for the studio',
  (select count(*) from vault.secrets where name = 'push_dispatch:12800000-0000-0000-0000-000000000001'), 1);
select expect_text('the stored key is the latest', push_dispatch_key('12800000-0000-0000-0000-000000000001'), repeat('ef',32));

-- === 6. Dispatch, coalescing and the route's answer ===========================
-- Two events for member A on the same class a moment apart, and one for B.
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
  'class_reminder', jsonb_build_object('occurrence_id','12800000-0000-0000-0000-00000000c001'), 'pt:dup-1', now());
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
  'class_reminder', jsonb_build_object('occurrence_id','12800000-0000-0000-0000-00000000c001'), 'pt:dup-2', now());
update notification_preferences set booking_email = true where member_id = '12800000-0000-0000-0000-00000000aa03';
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa03',
  'booking_confirmed', jsonb_build_object('occurrence_id','12800000-0000-0000-0000-00000000c002'), 'pt:b-1', now());

select dispatch_push();
select expect_num('member A''s first reminder is sent to the device',
  (select count(*) from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.dedupe_key = 'pt:dup-1:push' and d.status = 'sending' and d.net_request_id is not null), 1);
select expect_num('the duplicate within a minute is coalesced, not sent',
  (select count(*) from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.dedupe_key = 'pt:dup-2:push' and d.status = 'coalesced'), 1);
select expect_num('member B''s booking push is in flight',
  (select count(*) from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.dedupe_key = 'pt:b-1:push' and d.status = 'sending'), 1);
select expect_num('dispatched outbox rows are done',
  (select count(*) from push_outbox where dedupe_key in ('pt:dup-1:push','pt:dup-2:push','pt:b-1:push') and status = 'done'), 3);
select dispatch_push();
select expect_num('a second dispatch sends nothing again (one push per event per device)',
  (select count(*) from push_deliveries where outbox_id in
     (select id from push_outbox where dedupe_key in ('pt:dup-1:push','pt:b-1:push'))), 2);

-- The route's answer: A sent; B's token is dead (APNs 410 / FCM UNREGISTERED).
update push_deliveries set net_request_id = 12899001 where status = 'sending';
insert into net._http_response (id, status_code, content, headers, timed_out, created)
select 12899001, 200, jsonb_build_object('results', jsonb_build_array(
         jsonb_build_object('id', (select d.id from push_deliveries d join push_outbox o on o.id = d.outbox_id where o.dedupe_key = 'pt:dup-1:push'), 'ok', true),
         jsonb_build_object('id', (select d.id from push_deliveries d join push_outbox o on o.id = d.outbox_id where o.dedupe_key = 'pt:b-1:push'), 'ok', false, 'reason', 'UNREGISTERED', 'dead', true)))::text,
       '{}'::jsonb, false, now();
select reconcile_push_sends();
select expect_text('member A''s delivery row says sent',
  (select d.status from push_deliveries d join push_outbox o on o.id = d.outbox_id where o.dedupe_key = 'pt:dup-1:push'), 'sent');
select expect_text('member B''s delivery row says failed with the provider reason',
  (select d.status || ' ' || d.reason from push_deliveries d join push_outbox o on o.id = d.outbox_id where o.dedupe_key = 'pt:b-1:push'), 'failed UNREGISTERED');
select expect_num('the dead token is revoked',
  (select count(*) from device_tokens where token = 'tokB-and-0000000001' and revoked_at is not null), 1);

-- A refused request (the route said 401): every row in it fails, none is retried.
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
  'plan_purchased', '{}'::jsonb, 'pt:refused', now());
select dispatch_push();
update push_deliveries set net_request_id = 12899002 where status = 'sending';
insert into net._http_response (id, status_code, content, headers, timed_out, created)
values (12899002, 401, '{"error":"unauthorised"}', '{}'::jsonb, false, now());
select reconcile_push_sends();
select expect_text('a 401 from the route fails the delivery with the reason',
  (select d.status || ' ' || left(d.reason, 8) from push_deliveries d join push_outbox o on o.id = d.outbox_id where o.dedupe_key = 'pt:refused:push'), 'failed HTTP 401');
select expect_num('and the token is not revoked for it',
  (select count(*) from device_tokens where token = 'tokA-ios-0000000001' and revoked_at is null), 1);

-- A row that will not render still goes out (no subject), and does not stop the rest.
select queue_notification('12800000-0000-0000-0000-000000000001','12800000-0000-0000-0000-00000000aa02',
  'class_reminder', jsonb_build_object('occurrence_id','not-a-uuid'), 'pt:unrenderable', now());
select dispatch_push();
select expect_num('an unrenderable row is still dispatched',
  (select count(*) from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.dedupe_key = 'pt:unrenderable:push' and d.status = 'sending'), 1);
update push_deliveries set status = 'failed', reason = 'suite', net_request_id = null where status = 'sending';

-- === 7. The panel and the test push ===========================================
select expect_text('a member cannot read the push panel (PT403)',
  expect_call('12800000-0000-0000-0000-0000000000a2',
    $q$select push_status('12800000-0000-0000-0000-000000000001')$q$), 'PT403');
select expect_text('the owner reads the push panel',
  expect_call('12800000-0000-0000-0000-0000000000a1',
    $q$do $d$ begin if not (push_status('12800000-0000-0000-0000-000000000001') ->> 'connected')::boolean then raise exception 'not connected'; end if; end $d$$q$), 'ok');
select expect_text('the panel lists the five delivery rows so far, newest first',
  expect_call('12800000-0000-0000-0000-0000000000a1',
    $q$do $d$ declare j jsonb := push_status('12800000-0000-0000-0000-000000000001'); begin
         if jsonb_array_length(j -> 'deliveries') <> 5 then raise exception 'got %', jsonb_array_length(j -> 'deliveries'); end if;
         if (j ->> 'devices')::int <> 2 then raise exception 'devices %', j ->> 'devices'; end if;
       end $d$$q$), 'ok');
select expect_text('a member cannot send a test push (PT403)',
  expect_call('12800000-0000-0000-0000-0000000000a2',
    $q$select push_test_send('12800000-0000-0000-0000-000000000001')$q$), 'PT403');
select expect_text('the owner sends a test push to her devices',
  expect_call('12800000-0000-0000-0000-0000000000a1',
    $q$select push_test_send('12800000-0000-0000-0000-000000000001')$q$), 'ok');
select expect_num('the test push is in the outbox for the owner',
  (select count(*) from push_outbox where template_key = 'push_test'
      and user_id = '12800000-0000-0000-0000-0000000000a1' and status = 'scheduled'), 1);
select dispatch_push();
select expect_num('and goes to the owner''s phone',
  (select count(*) from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.template_key = 'push_test' and d.status = 'sending'), 1);

-- === 8. Account deletion revokes the person's installs ========================
select delete_member_run('12800000-0000-0000-0000-00000000aa02', false, null);
select expect_num('deleting member A revokes her tokens at that studio',
  (select count(*) from device_tokens where user_id = '12800000-0000-0000-0000-0000000000a2' and revoked_at is null), 0);

-- === 9. The anon surface ======================================================
select expect_num('anon surface is exactly sixteen (suite helpers excluded)',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
       and p.proname not like 'expect\_%'), 16);

drop function expect_num(text,bigint,bigint); drop function expect_text(text,text,text);
drop function expect_call(text,text);
select 'push_test OK' as result;
