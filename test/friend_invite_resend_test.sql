-- =============================================================================
-- Decision 90 (d): staff resend a brought friend's own invite. Migration 411.
-- UUID space: 90d0
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin
  if coalesce(actual, false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text, 'null'); end if;
end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text, 'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text, 'null'); end if;
end $$;
create or replace function expect_txt(label text, actual text, want text) returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual, 'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want, 'null'), coalesce(actual, 'null'); end if;
end $$;

\set S '''90d00000-0000-0000-0000-000000000001'''
insert into studios (id, name, slug, timezone, currency, country, status)
values (:S, 'Ninety D', 'n90d', 'Asia/Manila', 'PHP', 'PH', 'active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_reservation_fee_cents,
  free_first_reservation_from, booking_cutoff_minutes, cancellation_cutoff_minutes, guest_passes_enabled,
  booking_window_days, late_cancel_consumes_credit)
values (:S, false, true, 50000, current_date - 30, 60, 720, true, 200, true);
insert into locations (id, studio_id, name, is_primary) values ('90d00000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity)
values ('90d00000-0000-0000-0000-0000000000b1', :S, '90d00000-0000-0000-0000-00000000000a', 'Room 1', 8);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity)
values ('90d00000-0000-0000-0000-0000000000c1', :S, 'Reformer', 50, 8);
insert into instructors (id, studio_id, display_name, status) values ('90d00000-0000-0000-0000-0000000000d1', :S, 'Ada Coach', 'active');
insert into auth.users (id, email, email_confirmed_at) values ('90d00000-0000-0000-0000-0000000000f1', 'owner@90d.example', now()),
  ('90d00000-0000-0000-0000-0000000000f2', 'desk@90d.example', now()), ('90d00000-0000-0000-0000-0000000000f3', 'coach@90d.example', now());
insert into profiles (id, email, full_name) values ('90d00000-0000-0000-0000-0000000000f1', 'owner@90d.example', 'Olga Owner'),
  ('90d00000-0000-0000-0000-0000000000f2', 'desk@90d.example', 'Fe Desk'), ('90d00000-0000-0000-0000-0000000000f3', 'coach@90d.example', 'Co Coach')
  on conflict (id) do nothing;
insert into studio_staff (studio_id, user_id, email, role) values (:S, '90d00000-0000-0000-0000-0000000000f1', 'owner@90d.example', 'owner'),
  (:S, '90d00000-0000-0000-0000-0000000000f2', 'desk@90d.example', 'front_desk'), (:S, '90d00000-0000-0000-0000-0000000000f3', 'coach@90d.example', 'instructor');

create table t90_plans (k text primary key, id uuid not null default gen_random_uuid());
insert into t90_plans (k) values ('five'), ('ten'), ('flash'), ('eight'), ('founding'), ('dropin'), ('intro'), ('team'),
  ('tryout'), ('prize'), ('private'), ('group'), ('introset');
create or replace function pl(text) returns uuid language sql as $$ select id from t90_plans where k = $1 $$;
insert into private_session_types (id, studio_id, name, price_cents, people, duration_min, coach_pay_cents)
values ('90d00000-0000-0000-0000-0000000000a1', :S, 'Solo', 220000, 1, 50, 100000);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, billing_interval, credits_per_period, private_pack, private_session_type_id, restrictions, visibility, status) values
  (pl('five'),     :S, '5-Class Pack', 'class_pack', 475000, 'PHP', 5, 30, null, null, false, null, '{}', 'public', 'active'),
  (pl('ten'),      :S, '10-Class Pack', 'class_pack', 850000, 'PHP', 10, 60, null, null, false, null, '{}', 'public', 'active'),
  (pl('flash'),    :S, '6 Classes for the Price of 5', 'class_pack', 475000, 'PHP', 6, 30, null, null, false, null, '{}', 'public', 'active'),
  (pl('eight'),    :S, '8 Classes Monthly', 'recurring', 600000, 'PHP', null, null, 'month', 8, false, null, '{}', 'public', 'active'),
  (pl('founding'), :S, 'Founding Unlimited (Limited to the first 20 founding members only)', 'recurring', 890000, 'PHP', null, null, 'month', null, false, null, '{}', 'public', 'active'),
  (pl('dropin'),   :S, 'Single Drop-in', 'drop_in', 105000, 'PHP', 1, 30, null, null, false, null, '{}', 'public', 'active'),
  (pl('intro'),    :S, 'Intro Offer', 'trial', 179900, 'PHP', 3, 14, null, null, false, null, '{}', 'public', 'active'),
  (pl('team'),     :S, 'Complimentary Team', 'recurring', 0, 'PHP', null, null, 'month', null, false, null, '{}', 'staff_only', 'active'),
  (pl('tryout'),   :S, 'Creator tryout', 'class_pack', 10000, 'PHP', 1, 30, null, null, false, null, '{"creator_campaign_id":"90d00000-0000-0000-0000-00000000cc01"}', 'hidden', 'active'),
  (pl('prize'),    :S, 'Creator prize', 'class_pack', 10000, 'PHP', 10, null, null, null, false, null, '{"prize":true}', 'hidden', 'active'),
  (pl('private'),  :S, 'Private 5', 'class_pack', 1050000, 'PHP', 5, 30, null, null, true, '90d00000-0000-0000-0000-0000000000a1', '{}', 'public', 'active'),
  (pl('introset'), :S, 'Starter Pack', 'class_pack', 179900, 'PHP', 3, 30, null, null, false, null, '{}', 'public', 'active');

create or replace function t90_as(uid uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role;
  exception when others then reset role; r := jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
  return r;
end $$;
-- A host with a login. The member id is the login id.
create or replace function t90_host(n text) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, email_confirmed_at) values (v, n || '@90d.example', now());
  insert into profiles (id, email, full_name) values (v, n || '@90d.example', n) on conflict (id) do nothing;
  insert into members (id, studio_id, user_id, first_name, last_name, email, status)
  values (v, '90d00000-0000-0000-0000-000000000001', v, initcap(n), 'Host', n || '@90d.example', 'active');
  return v;
end $$;
-- A membership row straight in: the rule reads the row, whoever sold it.
create or replace function t90_buy(m uuid, k text, p_days int default 30) returns uuid language plpgsql as $$
declare v uuid; p membership_plans%rowtype;
begin
  select * into p from membership_plans where id = pl(k);
  insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on,
                           credits_remaining, current_period_start, current_period_end, complimentary, created_at)
  values (p.studio_id, m, p.id, 'active', p.price_cents, 'PHP', current_date - 5,
          case when p.type <> 'recurring' then current_date + p_days end,
          coalesce(p.credits, p.credits_per_period), now() - interval '5 days',
          case when p.type = 'recurring' then now() + make_interval(days => p_days) end, p.price_cents = 0, now() - interval '5 days')
  returning id into v;
  return v;
end $$;
-- A new class, each on its own day.
create sequence t90_day start 3;
create or replace function t90_class() returns uuid language plpgsql as $$
declare v uuid; t timestamptz := (date_trunc('day', now() at time zone 'Asia/Manila') + make_interval(days => nextval('t90_day')::int, hours => 10)) at time zone 'Asia/Manila';
begin
  insert into class_occurrences (studio_id, class_type_id, room_id, location_id, instructor_id, name, starts_at, ends_at, capacity, status, staffing)
  values ('90d00000-0000-0000-0000-000000000001', '90d00000-0000-0000-0000-0000000000c1', '90d00000-0000-0000-0000-0000000000b1',
          '90d00000-0000-0000-0000-00000000000a', '90d00000-0000-0000-0000-0000000000d1', 'Reformer Flow', t, t + interval '50 minutes', 8, 'scheduled', 'assigned')
  returning id into v;
  return v;
end $$;
create sequence t90_f;
create or replace function t90_friend(h uuid, c uuid) returns jsonb language plpgsql as $$
declare n int := nextval('t90_f');
begin
  return t90_as(h, format('select book_friend(%L, %L, %L, %L)', c, 'Friend' || n, 'Pal' || n, 'friend' || n || '@90d.example'));
end $$;
create or replace function t90_card(h uuid) returns jsonb language sql as $$
  select t90_as(h, 'select my_friend_invite(''90d00000-0000-0000-0000-000000000001'')') $$;
create or replace function t90_state(b text) returns text language sql as $$
  select state from friend_invites where booking_id = b::uuid $$;
create or replace function t90_audit(b text) returns text language sql as $$
  select string_agg(replace(action, 'friend_invite.', ''), ',' order by ctid) from audit_logs
   where action like 'friend_invite.%' and after ->> 'booking_id' = b $$;
create or replace function t90_pay(b text) returns void language sql as $$
  insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, provider, kind, description, paid_at)
  select studio_id, member_id, id, 50000, 'PHP', 'succeeded', 'xendit', 'reservation_fee', 'Reservation fee', now() from bookings where id = b::uuid $$;
create or replace function t90_hostseat(h uuid, c uuid) returns uuid language sql as $$
  select id from bookings where member_id = h and occurrence_id = c and status = 'booked' $$;

-- A second studio's front desk, and a signed-in person who is staff nowhere.
insert into studios (id, name, slug, timezone, currency, country, status)
values ('90d00000-0000-0000-0000-000000000002', 'Other', 'n90dx', 'Asia/Manila', 'PHP', 'PH', 'active');
insert into auth.users (id, email, email_confirmed_at) values ('90d00000-0000-0000-0000-0000000000e1', 'otherdesk@90d.example', now()),
  ('90d00000-0000-0000-0000-0000000000e2', 'nobody@90d.example', now());
insert into profiles (id, email, full_name) values ('90d00000-0000-0000-0000-0000000000e1', 'otherdesk@90d.example', 'Other Desk'),
  ('90d00000-0000-0000-0000-0000000000e2', 'nobody@90d.example', 'No Body') on conflict (id) do nothing;
insert into studio_staff (studio_id, user_id, email, role)
values ('90d00000-0000-0000-0000-000000000002', '90d00000-0000-0000-0000-0000000000e1', 'otherdesk@90d.example', 'front_desk');

create or replace function t9d_resend(uid uuid, m text) returns jsonb language sql as $$
  select t90_as(uid, format('select resend_friend_invite(%L)', m)) $$;
create or replace function t9d_desk(m text) returns jsonb language sql as $$
  select t9d_resend('90d00000-0000-0000-0000-0000000000f2', m) $$;
create or replace function t9d_last(m text) returns jsonb language sql as $$
  -- The resend's own email (one transaction shares one clock, so not by time).
  select payload from notifications where member_id = m::uuid and template_key = 'friend_invite'
     and dedupe_key like 'friend_invite_resend:%' limit 1 $$;
create or replace function t9d_sent(m text) returns bigint language sql as $$
  select count(*) from notifications where member_id = m::uuid and template_key = 'friend_invite' $$;
create or replace function t9d_audits(m text) returns bigint language sql as $$
  select count(*) from audit_logs where action = 'friend_invite.resent' and entity_id = m::uuid $$;
-- Give a friend an account, as claiming does.
create or replace function t9d_account(m text) returns void language plpgsql as $$
declare v uuid := gen_random_uuid(); e text;
begin
  select email into e from members where id = m::uuid;
  insert into auth.users (id, email, email_confirmed_at) values (v, e, now());
  insert into profiles (id, email, full_name) values (v, e, 'Friend') on conflict (id) do nothing;
  update members set user_id = v where id = m::uuid;
  update member_invites set accepted_at = now() where member_id = m::uuid and accepted_at is null;
end $$;

\echo '--- 1. who may resend ---'
do $$
declare h uuid; c uuid; r jsonb; f text; x jsonb;
begin
  h := t90_host('one'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  perform expect_true('1 the friend is booked with the fee due', (r ->> 'ok')::boolean and (r ->> 'fee_due')::boolean);
  perform expect_num('1 book_friend sent one invite', t9d_sent(f), 1);

  perform expect_txt('1 a signed-in person who is staff nowhere is refused',
    t9d_resend('90d00000-0000-0000-0000-0000000000e2', f) ->> 'err', 'PT403');
  perform expect_txt('1 another studio''s front desk is refused',
    t9d_resend('90d00000-0000-0000-0000-0000000000e1', f) ->> 'err', 'PT403');
  perform expect_txt('1 a member (the host) is refused', t9d_resend(h, f) ->> 'err', 'PT403');
  perform expect_txt('1 a coach is refused', t9d_resend('90d00000-0000-0000-0000-0000000000f3', f) ->> 'err', 'PT403');
  perform expect_num('1 the refusals sent nothing', t9d_sent(f), 1);
  perform expect_num('1 and audited nothing', t9d_audits(f), 0);
  perform expect_txt('1 an unknown member is PT404 for the desk',
    t9d_desk(gen_random_uuid()::text) ->> 'err', 'PT404');
  perform expect_true('1 anon cannot execute it', not has_function_privilege('anon', 'resend_friend_invite(uuid)', 'execute'));
  perform expect_true('1 signed-in staff can', has_function_privilege('authenticated', 'resend_friend_invite(uuid)', 'execute'));
  x := t9d_resend('90d00000-0000-0000-0000-0000000000f1', f);
  perform expect_true('1 the owner is allowed', (x ->> 'ok')::boolean);
end $$;

\echo '--- 2. no account: a fresh claim link, the class and the fee ---'
do $$
declare h uuid; c uuid; r jsonb; f text; x jsonb; p jsonb; old_hash text; new_hash text;
begin
  h := t90_host('two'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  select token_hash into old_hash from member_invites where member_id = f::uuid and accepted_at is null;
  x := t9d_desk(f);
  perform expect_true('2 front desk is allowed', (x ->> 'ok')::boolean);
  perform expect_txt('2 the link is a claim link', x ->> 'link', 'claim');
  perform expect_txt('2 it returns the email', x ->> 'email', (select email from members where id = f::uuid));
  perform expect_num('2 one open claim link', (select count(*) from member_invites where member_id = f::uuid and accepted_at is null), 1);
  select token_hash into new_hash from member_invites where member_id = f::uuid and accepted_at is null;
  perform expect_true('2 and it is a new one', new_hash is distinct from old_hash);
  perform expect_true('2 good for 14 days', (select expires_at > now() + interval '13 days' from member_invites where member_id = f::uuid and accepted_at is null));
  perform expect_num('2 a second friend_invite is queued', t9d_sent(f), 2);
  p := t9d_last(f);
  perform expect_txt('2 it names the class', p ->> 'class_name', 'Reformer Flow');
  perform expect_true('2 and the time', coalesce(p ->> 'when', '') <> '');
  perform expect_txt('2 and the host', p ->> 'host_first_name', 'Two');
  perform expect_txt('2 and the fee', p ->> 'fee', '₱500');
  perform expect_true('2 with the fee sentence', (p ->> 'fee_line') like 'Your class is free. A ₱500 reservation fee holds your spot%');
  perform expect_true('2 the link claims then goes to the fee checkout',
    (p ->> 'claim_url') like 'https://n90d.%/claim/%?next=/reserve/' || c::text);
  perform expect_txt('2 the class id rides along', p ->> 'occurrence_id', c::text);
  perform expect_true('2 the same fields book_friend sends',
    (select array_agg(k order by k) from jsonb_object_keys(p) k)
    = (select array_agg(k order by k) from jsonb_object_keys(
         (select payload from notifications where member_id = f::uuid and template_key = 'friend_invite' and dedupe_key not like 'friend_invite_resend:%')) k));
  perform expect_num('2 one audit row', t9d_audits(f), 1);
  perform expect_txt('2 saying which link', (select after ->> 'link' from audit_logs where action = 'friend_invite.resent' and entity_id = f::uuid), 'claim');
  perform expect_txt('2 and who pressed', (select actor_user_id::text from audit_logs where action = 'friend_invite.resent' and entity_id = f::uuid),
    '90d00000-0000-0000-0000-0000000000f2');

  -- The 10 minute limit.
  x := t9d_desk(f);
  perform expect_txt('2 a second press is too soon', x ->> 'reason', 'too_soon');
  perform expect_txt('2 with the sentence', x ->> 'message', 'An invite was sent a few minutes ago. Try again shortly.');
  perform expect_num('2 nothing more was sent', t9d_sent(f), 2);
  perform expect_num('2 nor audited', t9d_audits(f), 1);
  perform expect_txt('2 the owner is held to it too', t9d_resend('90d00000-0000-0000-0000-0000000000f1', f) ->> 'reason', 'too_soon');
  set local session_replication_role = replica;
  update audit_logs set created_at = now() - interval '11 minutes' where action = 'friend_invite.resent' and entity_id = f::uuid;
  set local session_replication_role = origin;
  x := t9d_desk(f);
  perform expect_true('2 after ten minutes it sends again', (x ->> 'ok')::boolean);
  perform expect_num('2 a third email', t9d_sent(f), 3);
  perform expect_num('2 a second audit row', t9d_audits(f), 2);
end $$;

\echo '--- 3. an account, the fee still due: straight to the fee checkout ---'
do $$
declare h uuid; c uuid; r jsonb; f text; x jsonb; p jsonb; n_inv bigint;
begin
  h := t90_host('three'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  perform t9d_account(f);
  select count(*) into n_inv from member_invites where member_id = f::uuid;
  x := t9d_desk(f);
  perform expect_true('3 it sends', (x ->> 'ok')::boolean);
  perform expect_txt('3 the link is the checkout', x ->> 'link', 'checkout');
  p := t9d_last(f);
  perform expect_true('3 the email link is the fee checkout for the class',
    (p ->> 'claim_url') like 'https://n90d.%/reserve/' || c::text and (p ->> 'claim_url') not like '%/claim/%');
  perform expect_txt('3 with the fee', p ->> 'fee', '₱500');
  perform expect_num('3 no claim link was minted', (select count(*) from member_invites where member_id = f::uuid), n_inv);
  perform expect_num('3 and none is open', (select count(*) from member_invites where member_id = f::uuid and accepted_at is null), 0);
  perform expect_txt('3 the audit row says checkout', (select after ->> 'link' from audit_logs where action = 'friend_invite.resent' and entity_id = f::uuid), 'checkout');

  -- Paid: an account and nothing due.
  set local session_replication_role = replica;
  update audit_logs set created_at = now() - interval '11 minutes' where action = 'friend_invite.resent' and entity_id = f::uuid;
  set local session_replication_role = origin;
  perform t90_pay((r ->> 'booking_id'));
  x := t9d_desk(f);
  perform expect_txt('3 account set up and nothing due is refused', x ->> 'reason', 'nothing_to_send');
  perform expect_true('3 with a sentence', (x ->> 'message') like '% has set up their account and nothing is due.');
  perform expect_num('3 nothing more was sent', t9d_sent(f), 2);
end $$;

\echo '--- 4. no account, the fee paid: a claim link with no pay step ---'
do $$
declare h uuid; c uuid; r jsonb; f text; x jsonb; p jsonb;
begin
  h := t90_host('four'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  perform t90_pay((r ->> 'booking_id'));
  x := t9d_desk(f);
  perform expect_true('4 it sends', (x ->> 'ok')::boolean);
  p := t9d_last(f);
  perform expect_true('4 a claim link with no pay step', (p ->> 'claim_url') like '%/claim/%' and (p ->> 'claim_url') not like '%next=%');
  perform expect_txt('4 no fee sentence', p ->> 'fee_line', '');
  perform expect_txt('4 no fee', p ->> 'fee', '');
end $$;

\echo '--- 5. seats that are not live ---'
do $$
declare h uuid; c uuid; r jsonb; f text; x jsonb;
begin
  -- Cancelled.
  h := t90_host('fivea'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  update bookings set status = 'cancelled', cancelled_at = now() where id = (r ->> 'booking_id')::uuid;
  x := t9d_desk(f);
  perform expect_txt('5 a cancelled seat is refused', x ->> 'reason', 'no_live_seat');
  perform expect_true('5 with a sentence', (x ->> 'message') like '% has no upcoming class as a friend.');
  -- Released for the unpaid fee.
  h := t90_host('fiveb'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  update bookings set status = 'cancelled', cancelled_at = now(), release_reason = 'studio_released' where id = (r ->> 'booking_id')::uuid;
  perform expect_txt('5 a released seat is refused', t9d_desk(f) ->> 'reason', 'no_live_seat');
  -- The class has started.
  h := t90_host('fivec'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  update class_occurrences set starts_at = now() - interval '10 minutes', ends_at = now() + interval '40 minutes' where id = c;
  perform expect_txt('5 a class that has started is refused', t9d_desk(f) ->> 'reason', 'no_live_seat');
  -- The class was cancelled.
  h := t90_host('fived'); perform t90_buy(h, 'ten'); c := t90_class();
  r := t90_friend(h, c); f := r ->> 'friend_member_id';
  set local session_replication_role = replica;
  update class_occurrences set status = 'cancelled' where id = c;
  set local session_replication_role = origin;
  perform expect_txt('5 a cancelled class is refused', t9d_desk(f) ->> 'reason', 'no_live_seat');
  perform expect_num('5 none of these sent anything', (select count(*) from audit_logs where action = 'friend_invite.resent'
    and entity_id in (select id from members where first_name like 'Friend%' and referred_by in
      (select id from members where first_name in ('Fivea', 'Fiveb', 'Fivec', 'Fived')))), 0);
end $$;

\echo '--- 6. people who are not friends ---'
do $$
declare h uuid; c uuid; g uuid := gen_random_uuid(); x jsonb;
begin
  h := t90_host('six'); perform t90_buy(h, 'ten'); c := t90_class();
  x := t9d_desk(h::text);
  perform expect_txt('6 an ordinary member is not a friend', x ->> 'reason', 'not_friend');
  perform expect_txt('6 with a sentence', x ->> 'message', 'Six was not brought by a member as a friend.');
  -- An old Decision 26 guest: a guest pass that names a host, no friend seat.
  insert into members (id, studio_id, first_name, last_name, email, status) values (g, '90d00000-0000-0000-0000-000000000001', 'Gwen', 'Guest', 'gwen@90d.example', 'lead');
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, status)
  values ('90d00000-0000-0000-0000-000000000001', h, g, 'gwen@90d.example', c, 'invited');
  x := t9d_desk(g::text);
  perform expect_txt('6 an old guest is refused', x ->> 'reason', 'old_guest');
  perform expect_txt('6 and pointed at the guest invite', x ->> 'message', 'Use the guest invite for this person.');
  perform expect_num('6 nothing was sent', (select count(*) from notifications where member_id = g and template_key = 'friend_invite'), 0);
end $$;

\echo '--- 7. the surface ---'
do $$
begin
  perform expect_num('7 the anon surface is sixteen', (select count(*) from pg_proc where pronamespace = 'public'::regnamespace
    and has_function_privilege('anon', oid, 'execute') and proname not like 'expect\_%' and proname not like 't90\_%'
    and proname not like 't9d\_%' and proname not in ('pl', 'call_jsonb')), 16);
  perform expect_true('7 public cannot execute it', not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
    where p.proname = 'resend_friend_invite' and a.grantee = 0 and a.privilege_type = 'EXECUTE'));
end $$;
\echo 'friend_invite_resend_test: all assertions passed'
