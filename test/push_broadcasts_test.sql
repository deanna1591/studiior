-- =============================================================================
-- Step 37: Decision 135, studio push broadcasts.
-- UUID space c135b000, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
--   1. Audiences: everyone, active, no plan, free class done no plan, a
--      weekly-campaign audience (its conditions, bounced excluded), holders of
--      a plan, instructors (a coach only with a qualifying member row). Every
--      one excludes no push, no consent, unsubscribed, Offers and news off,
--      do-not-chase, test accounts, creator-only, deleted and demo rows.
--   2. The link allow-list in the database.
--   3. Quiet hours: push_quiet_shift on fixed times, Send now inside quiet
--      hours queued for 08:00, a scheduled time inside them moved.
--   4. Send now: outbox rows by broadcast, the 24-hour limit (skipped and
--      counted), the fourth broadcast of the studio day refused.
--   5. Schedule, Cancel (and Cancel refused once gone), audit rows.
--   6. The sweep: a member who no longer qualifies skipped, one who does sent.
--   7. Delivery numbers by broadcast; status sending then sent.
--   8. A tap recorded once, for the caller's own row only.
--   9. Offers and news: the switch writes the column and an audit row; a
--      direct member update of the column is refused.
--  10. Refused: front desk, a coach, an outsider, a member. Grants: anon is
--      sixteen; the internals are closed.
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
create or replace function t135_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
-- The live count for an audience, as the owner.
create or replace function t135_count(aud text) returns int language sql as $$
  select (t135_as('c135b000-0000-0000-0000-0000000000a1',
    format('select push_broadcast_preview(''c135b000-0000-0000-0000-000000000001'', %L::jsonb)', aud)) ->> 'count')::int;
$$;
-- Puts the studio's clock at a chosen local hour, using a fixed-offset zone.
create or replace function t135_tz_for_hour(p_hour int) returns text language plpgsql as $$
declare n int := p_hour - extract(hour from now() at time zone 'UTC')::int;
begin
  if n > 14 then n := n - 24; end if;
  if n < -12 then n := n + 24; end if;
  return case when n = 0 then 'Etc/GMT' when n > 0 then 'Etc/GMT-' || n else 'Etc/GMT+' || (-n) end;
end $$;
create or replace function t135_send(aud text, p_at timestamptz default null, p_kind text default 'home', p_val text default null)
returns jsonb language sql as $$
  select t135_as('c135b000-0000-0000-0000-0000000000a1',
    format('select push_broadcast_send(''c135b000-0000-0000-0000-000000000001'', ''Saturday is open'', ''Two spots left at 9:00 😊'', %L, %L, %L::jsonb, %L::timestamptz)',
           p_kind, p_val, aud, p_at));
$$;

revoke execute on function t135_as(text, text), t135_count(text), t135_tz_for_hour(int),
  t135_send(text, timestamptz, text, text) from public, anon, authenticated;

\set S '''c135b000-0000-0000-0000-000000000001'''
\set OWN '''c135b000-0000-0000-0000-0000000000a1'''

insert into auth.users (id, email, email_confirmed_at)
select ('c135b000-0000-0000-0000-0000000000' || x)::uuid, 'c135-' || x || '@example.com', now()
  from unnest(array['a1','a2','a3','a4','a5','a6','a7','b1','b2','b3','b4','b5','b6','b7','b8','b9','c0','c1','c2','c3','c4','c5']) x;
insert into profiles (id, email) select id, email from auth.users where id::text like 'c135b000%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Push Studio', 'c135-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver) values (:S, false);
insert into locations (id, studio_id, name, is_primary) values
  ('c135b000-0000-0000-0000-00000000000a', :S, 'Main', true);
-- a1 owner, a2 front desk, a3 coach with a member row, a4 coach with none,
-- a5 coach whose member row has no consent; a6 an outsider; a7 a manager.
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c135b000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c135-a1@example.com', 'owner', 'active'),
  ('c135b000-0000-0000-0000-0000000aa0a2', :S, 'c135b000-0000-0000-0000-0000000000a2', 'c135-a2@example.com', 'front_desk', 'active'),
  ('c135b000-0000-0000-0000-0000000aa0a3', :S, 'c135b000-0000-0000-0000-0000000000a3', 'c135-a3@example.com', 'instructor', 'active'),
  ('c135b000-0000-0000-0000-0000000aa0a4', :S, 'c135b000-0000-0000-0000-0000000000a4', 'c135-a4@example.com', 'instructor', 'active'),
  ('c135b000-0000-0000-0000-0000000aa0a5', :S, 'c135b000-0000-0000-0000-0000000000a5', 'c135-a5@example.com', 'instructor', 'active'),
  ('c135b000-0000-0000-0000-0000000aa0a7', :S, 'c135b000-0000-0000-0000-0000000000a7', 'c135-a7@example.com', 'manager', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c135b000-0000-0000-0000-0000000d0003', :S, 'c135b000-0000-0000-0000-0000000aa0a3', 'Kai Coach', 'active'),
  ('c135b000-0000-0000-0000-0000000d0004', :S, 'c135b000-0000-0000-0000-0000000aa0a4', 'Lou Coach', 'active'),
  ('c135b000-0000-0000-0000-0000000d0005', :S, 'c135b000-0000-0000-0000-0000000aa0a5', 'Mo Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c135b000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, restrictions) values
  ('c135b000-0000-0000-0000-0000000f0001', :S, '10 Class Pack', 'class_pack', 500000, 'PHP', 10, 60, 'public', 'active', '{}'),
  ('c135b000-0000-0000-0000-0000000f0002', :S, 'Staff Pack', 'class_pack', 100, 'PHP', 10, 60, 'private', 'active', '{}'),
  ('c135b000-0000-0000-0000-0000000f0003', :S, 'Creator Tryout', 'class_pack', 0, 'PHP', 1, 30, 'private', 'active',
   '{"creator_campaign_id": "c135b000-0000-0000-0000-0000000ccccc"}');

-- b1 plan holder, b2 no plan, b3 free class done, b4 no token, b5 no consent,
-- b6 unsubscribed, b7 Offers and news off, b8 do-not-chase, b9 test account,
-- c0 creator-only, c1 bounced (no plan), c2 deleted, c3 demo; a3 and a5 coaches.
insert into members (id, studio_id, user_id, first_name, last_name, email, status, source,
                     marketing_opt_in, marketing_unsubscribed_at, do_not_chase, is_test_account, deleted_at, is_demo) values
  ('c135b000-0000-0000-0000-00000000eb01', :S, 'c135b000-0000-0000-0000-0000000000b1', 'Pia', 'Plan', 'c135-b1@example.com', 'active', 'walk_in', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb02', :S, 'c135b000-0000-0000-0000-0000000000b2', 'Nia', 'Noplan', 'c135-b2@example.com', 'active', 'walk_in', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb03', :S, 'c135b000-0000-0000-0000-0000000000b3', 'Fe', 'Free', 'c135-b3@example.com', 'active', 'walk_in', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb04', :S, 'c135b000-0000-0000-0000-0000000000b4', 'Tia', 'Notoken', 'c135-b4@example.com', 'active', 'walk_in', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb05', :S, 'c135b000-0000-0000-0000-0000000000b5', 'Cai', 'Noconsent', 'c135-b5@example.com', 'active', 'walk_in', false, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb06', :S, 'c135b000-0000-0000-0000-0000000000b6', 'Una', 'Unsub', 'c135-b6@example.com', 'active', 'walk_in', true, now(), false, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb07', :S, 'c135b000-0000-0000-0000-0000000000b7', 'Ofa', 'Offersoff', 'c135-b7@example.com', 'active', 'walk_in', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb08', :S, 'c135b000-0000-0000-0000-0000000000b8', 'Dan', 'Dnc', 'c135-b8@example.com', 'active', 'walk_in', true, null, true, false, null, false),
  ('c135b000-0000-0000-0000-00000000eb09', :S, 'c135b000-0000-0000-0000-0000000000b9', 'Tess', 'Testacct', 'c135-b9@example.com', 'active', 'walk_in', true, null, false, true, null, false),
  ('c135b000-0000-0000-0000-00000000ec00', :S, 'c135b000-0000-0000-0000-0000000000c0', 'Cora', 'Creator', 'c135-c0@example.com', 'active', 'website', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000ec01', :S, 'c135b000-0000-0000-0000-0000000000c1', 'Bo', 'Bounced', 'c135-c1@example.com', 'active', 'walk_in', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000ec02', :S, 'c135b000-0000-0000-0000-0000000000c2', 'Del', 'Deleted', 'c135-c2@example.com', 'active', 'walk_in', true, null, false, false, now(), false),
  ('c135b000-0000-0000-0000-00000000ec03', :S, 'c135b000-0000-0000-0000-0000000000c3', 'Demi', 'Demo', 'c135-c3@example.com', 'active', 'walk_in', true, null, false, false, null, true),
  ('c135b000-0000-0000-0000-00000000ea03', :S, 'c135b000-0000-0000-0000-0000000000a3', 'Kai', 'Coach', 'c135-a3@example.com', 'active', 'walk_in', true, null, false, false, null, false),
  ('c135b000-0000-0000-0000-00000000ea05', :S, 'c135b000-0000-0000-0000-0000000000a5', 'Mo', 'Coach', 'c135-a5@example.com', 'active', 'walk_in', false, null, false, false, null, false);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on) values
  (:S, 'c135b000-0000-0000-0000-00000000eb01', 'c135b000-0000-0000-0000-0000000f0001', 'active', 500000, 'PHP', current_date, 10, current_date + 60),
  (:S, 'c135b000-0000-0000-0000-00000000ec00', 'c135b000-0000-0000-0000-0000000f0003', 'active', 0, 'PHP', current_date, 1, current_date + 30);
-- b3's free class.
insert into class_occurrences (id, studio_id, class_type_id, location_id, name, starts_at, ends_at, capacity, status)
values ('c135b000-0000-0000-0000-0000000c0001', :S, 'c135b000-0000-0000-0000-00000000cc01',
        'c135b000-0000-0000-0000-00000000000a', 'Reformer', now() - interval '3 days', now() - interval '3 days' + interval '50 minutes', 6, 'scheduled');
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
values (:S, 'c135b000-0000-0000-0000-0000000c0001', 'c135b000-0000-0000-0000-00000000eb03', 'attended', 'comp', now() - interval '4 days');
-- c1's bounced email.
insert into notifications (studio_id, member_id, recipient_type, template_key, channel, dedupe_key, scheduled_for, bounced_at)
values (:S, 'c135b000-0000-0000-0000-00000000ec01', 'member', 'class_reminder', 'email', 'c135-bounce', now() - interval '9 days', now() - interval '9 days');
-- Live tokens for everyone but b4 (and a3 / a5 via their logins).
insert into device_tokens (user_id, studio_id, platform, token)
select ('c135b000-0000-0000-0000-0000000000' || x)::uuid, :S, 'ios', 'tok-c135-' || x
  from unnest(array['b1','b2','b3','b5','b6','b7','b8','b9','c0','c1','c2','c3','a3','a4','a5']) x;
-- A weekly-campaign audience on "no plan".
insert into campaign_audiences (id, studio_id, name, conditions, template_keys, send_dow, priority, status)
values ('c135b000-0000-0000-0000-0000000ca001', :S, 'Lapsed', '{"has_plan": false}', '{}', 2, 1, 'active');

-- b7 turns Offers and news off through the switch (part 9 checks the audit).
select t135_as('c135b000-0000-0000-0000-0000000000b7', 'select to_jsonb(member_set_push_offers(false))');

-- ---------------------------------------------------------------- 1. audiences
-- Qualifying base: b1, b2, b3, c1 and the coach a3's member row.
select expect_num('1a everyone with push on', t135_count('{"kind":"everyone"}'), 5);
select expect_num('1b active members (a current plan)', t135_count('{"kind":"active"}'), 1);
select expect_num('1c members with no plan', t135_count('{"kind":"no_plan"}'), 4);
select expect_num('1d free class done, no plan', t135_count('{"kind":"free_no_plan"}'), 1);
select expect_num('1e weekly audience: conditions, bounced c1 excluded',
  t135_count('{"kind":"campaign","id":"c135b000-0000-0000-0000-0000000ca001"}'), 3);
select expect_num('1f holders of the 10 Class Pack', t135_count('{"kind":"plan","id":"c135b000-0000-0000-0000-0000000f0001"}'), 1);
select expect_num('1g instructors: only a3 (a4 has no member row, a5 no consent)', t135_count('{"kind":"instructors"}'), 1);
select expect_true('1h none of the excluded members is in Everyone', not exists (
  select 1 from push_broadcast_audience_run(:S, '{"kind":"everyone"}') a
   where a.member_id in ('c135b000-0000-0000-0000-00000000eb04', 'c135b000-0000-0000-0000-00000000eb05',
                         'c135b000-0000-0000-0000-00000000eb06', 'c135b000-0000-0000-0000-00000000eb07',
                         'c135b000-0000-0000-0000-00000000eb08', 'c135b000-0000-0000-0000-00000000eb09',
                         'c135b000-0000-0000-0000-00000000ec00', 'c135b000-0000-0000-0000-00000000ec02',
                         'c135b000-0000-0000-0000-00000000ec03', 'c135b000-0000-0000-0000-00000000ea05')));
select expect_true('1i a bounced address does not stop a push outside a weekly audience', exists (
  select 1 from push_broadcast_audience_run(:S, '{"kind":"no_plan"}') a where a.member_id = 'c135b000-0000-0000-0000-00000000ec01'));
select expect_text('1j an unknown audience is refused',
  t135_as(:OWN, format('select push_broadcast_preview(%L, ''{"kind":"nobody"}''::jsonb)', :S)) ->> 'msg', 'Pick who should receive it.');
select expect_text('1k another studio''s plan is refused',
  t135_as(:OWN, format('select push_broadcast_preview(%L, ''{"kind":"plan","id":"11111111-0000-0000-0000-000000000001"}''::jsonb)', :S)) ->> 'msg', 'Pick who should receive it.');

-- ---------------------------------------------------------------- 2. links
select expect_text('2a book', push_broadcast_link_run(:S, 'book', null) ->> 'url', 'https://c135-s.studiior.app/book');
select expect_text('2b my plan', push_broadcast_link_run(:S, 'plan', null) ->> 'url', 'https://c135-s.studiior.app/account/plan');
select expect_text('2c a plan on sale', push_broadcast_link_run(:S, 'buy', 'c135b000-0000-0000-0000-0000000f0001') ->> 'url',
  'https://c135-s.studiior.app/buy/c135b000-0000-0000-0000-0000000f0001');
select expect_text('2d a private plan is not on sale',
  t135_send('{"kind":"everyone"}', null, 'buy', 'c135b000-0000-0000-0000-0000000f0002') ->> 'msg', 'Pick a plan that is on sale.');
select expect_text('2e custom on the member host', push_broadcast_link_run(:S, 'custom', 'https://c135-s.studiior.app/challenges') ->> 'url',
  'https://c135-s.studiior.app/challenges');
select expect_text('2f custom elsewhere refused', t135_send('{"kind":"everyone"}', null, 'custom', 'https://evil.example/x') ->> 'msg',
  'Links must open a page of your member app.');
select expect_text('2g http refused', t135_send('{"kind":"everyone"}', null, 'custom', 'http://c135-s.studiior.app/book') ->> 'msg',
  'Links must open a page of your member app.');
select expect_text('2h a lookalike host refused', t135_send('{"kind":"everyone"}', null, 'custom', 'https://c135-s.studiior.app.evil.example/') ->> 'msg',
  'Links must open a page of your member app.');
select expect_num('2i nothing was written by a refused send', (select count(*) from push_broadcasts where studio_id = :S), 0);

-- ---------------------------------------------------------------- 3. quiet hours
select expect_text('3a 21:30 moves to 08:00 next day',
  (push_quiet_shift('Asia/Manila', '2026-12-05 21:30+08') at time zone 'Asia/Manila')::text, '2026-12-06 08:00:00');
select expect_text('3b 07:15 moves to 08:00 the same day',
  (push_quiet_shift('Asia/Manila', '2026-12-05 07:15+08') at time zone 'Asia/Manila')::text, '2026-12-05 08:00:00');
select expect_text('3c 20:59 stays', (push_quiet_shift('Asia/Manila', '2026-12-05 20:59+08') at time zone 'Asia/Manila')::text, '2026-12-05 20:59:00');
select expect_text('3d 08:00 stays', (push_quiet_shift('Asia/Manila', '2026-12-05 08:00+08') at time zone 'Asia/Manila')::text, '2026-12-05 08:00:00');
select expect_text('3e Prague across DST (21:00 CEST on 28 March moves to 08:00 CEST on 29 March)',
  (push_quiet_shift('Europe/Prague', '2027-03-28 21:00+02') at time zone 'UTC')::text, '2027-03-29 06:00:00');

-- ---------------------------------------------------------------- 4. send now
-- The studio's clock at noon.
update studios set timezone = t135_tz_for_hour(12) where id = :S;
create temp table t135_r (k text primary key, r jsonb);
insert into t135_r values ('b1', t135_send('{"kind":"active"}'));
select expect_text('4a send now to Active members goes at once', (select r ->> 'status' from t135_r where k = 'b1'), 'sent');
select expect_num('4b sent to 1', (select (r ->> 'sent')::int from t135_r where k = 'b1'), 1);
select expect_true('4c one outbox row carrying the broadcast id, title and link', (
  select count(*) = 1 and bool_and(o.template_key = 'broadcast' and o.payload ->> 'title' = 'Saturday is open'
                                   and o.payload ->> 'body' = 'Two spots left at 9:00 😊'
                                   and o.payload ->> 'url' = 'https://c135-s.studiior.app/'
                                   and o.user_id = 'c135b000-0000-0000-0000-0000000000b1'
                                   and o.notification_id is null)
    from push_outbox o where o.broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b1')));
select expect_num('4d no email for a broadcast',
  (select count(*) from notifications where studio_id = :S and dedupe_key <> 'c135-bounce'), 0);

insert into t135_r values ('b2', t135_send('{"kind":"everyone"}', null, 'book'));
select expect_num('4e Everyone: 4 sent', (select (r ->> 'sent')::int from t135_r where k = 'b2'), 4);
select expect_num('4f b1 had one in the last 24 hours: skipped and counted', (select (r ->> 'skipped')::int from t135_r where k = 'b2'), 1);
select expect_text('4g with the reason', (select skip_reason from push_broadcast_recipients
  where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b2') and member_id = 'c135b000-0000-0000-0000-00000000eb01'),
  'had a push in the last 24 hours');
select expect_num('4h outbox rows for the second broadcast', (select count(*) from push_outbox
  where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b2')), 4);
-- A booking push for b2 is not held back and does not count.
select push_enqueue_run(:S, null, 'class_reminder', 'c135b000-0000-0000-0000-00000000eb02', null, '{}'::jsonb, 'c135-booking', now());
select expect_num('4i booking pushes still go', (select count(*) from push_outbox where dedupe_key = 'c135-booking:push'), 1);

insert into t135_r values ('b3', t135_send('{"kind":"instructors"}'));
select expect_num('4j third of the day: the coach had one, skipped', (select (r ->> 'skipped')::int from t135_r where k = 'b3'), 1);
select expect_text('4k the fourth broadcast of the day is refused', t135_send('{"kind":"everyone"}') ->> 'msg',
  'You can send 3 pushes a day. Pick another day.');
select expect_true('4l the preview says the day is full',
  (t135_as(:OWN, format('select push_broadcast_preview(%L, ''{"kind":"everyone"}''::jsonb)', :S)) ->> 'day_full')::boolean);
select expect_num('4m three audit rows for sent', (select count(*) from audit_logs where studio_id = :S and action = 'push_broadcast.sent'), 3);

-- ---------------------------------------------------------------- 5. schedule and cancel
-- Tomorrow at 12:00 studio time.
insert into t135_r values ('b5', t135_send('{"kind":"no_plan"}',
  (((now() at time zone t135_tz_for_hour(12))::date + 1) + time '12:00') at time zone t135_tz_for_hour(12)));
select expect_text('5a scheduled', (select r ->> 'status' from t135_r where k = 'b5'), 'scheduled');
select expect_num('5b four pending recipients', (select count(*) from push_broadcast_recipients
  where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b5') and outcome = 'pending'), 4);
select expect_num('5c no outbox row yet', (select count(*) from push_outbox where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b5')), 0);
select expect_num('5d audit row for scheduled', (select count(*) from audit_logs where studio_id = :S and action = 'push_broadcast.scheduled'), 1);
select expect_text('5e front desk cannot cancel',
  t135_as('c135b000-0000-0000-0000-0000000000a2', format('select to_jsonb(push_broadcast_cancel(%L))', (select r ->> 'id' from t135_r where k = 'b5'))) ->> 'err', 'PT403');
select t135_as('c135b000-0000-0000-0000-0000000000a7', format('select to_jsonb(push_broadcast_cancel(%L))', (select r ->> 'id' from t135_r where k = 'b5')));
select expect_text('5f a manager cancels it', (select status from push_broadcasts where id = (select (r ->> 'id')::uuid from t135_r where k = 'b5')), 'cancelled');
select expect_num('5g audit row for cancelled', (select count(*) from audit_logs where studio_id = :S and action = 'push_broadcast.cancelled'), 1);
select expect_text('5h a sent one cannot be cancelled',
  t135_as(:OWN, format('select to_jsonb(push_broadcast_cancel(%L))', (select r ->> 'id' from t135_r where k = 'b1'))) ->> 'msg', 'This push has already gone.');
-- Tomorrow at 22:30 studio time is inside quiet hours.
insert into t135_r values ('b5q', t135_send('{"kind":"everyone"}',
  (((now() at time zone t135_tz_for_hour(12))::date + 1) + time '22:30') at time zone t135_tz_for_hour(12)));
select expect_text('5i a time inside quiet hours moves to 08:00',
  (select to_char(((r ->> 'send_at')::timestamptz) at time zone t135_tz_for_hour(12), 'HH24:MI') from t135_r where k = 'b5q'), '08:00');
select expect_true('5i2 flagged quiet', (select (r ->> 'quiet')::boolean from t135_r where k = 'b5q'));

-- Send now in quiet hours: the studio's clock at 23:00.
update studios set timezone = t135_tz_for_hour(23) where id = :S;
insert into t135_r values ('b6', t135_send('{"kind":"no_plan"}'));
select expect_text('5j send now in quiet hours is scheduled', (select r ->> 'status' from t135_r where k = 'b6'), 'scheduled');
select expect_true('5k flagged quiet', (select (r ->> 'quiet')::boolean from t135_r where k = 'b6'));
select expect_text('5l for 08:00 studio time', (select to_char(((r ->> 'send_at')::timestamptz) at time zone t135_tz_for_hour(23), 'HH24:MI') from t135_r where k = 'b6'), '08:00');
select expect_true('5m the preview says quiet', (t135_as(:OWN,
  format('select push_broadcast_preview(%L, ''{"kind":"everyone"}''::jsonb)', :S)) ->> 'quiet')::boolean);

-- ---------------------------------------------------------------- 6. the sweep
-- b2 stops qualifying (do-not-chase); b3's last broadcast is 25 hours old; c1 and a3 still within 24 h.
update members set do_not_chase = true where id = 'c135b000-0000-0000-0000-00000000eb02';
update push_broadcast_recipients set decided_at = now() - interval '25 hours'
 where member_id = 'c135b000-0000-0000-0000-00000000eb03' and outcome = 'queued';
update push_broadcasts set send_at = now() - interval '1 minute' where id = (select (r ->> 'id')::uuid from t135_r where k = 'b6');
select expect_true('6a a user cannot run the sweep',
  t135_as(:OWN, 'select sweep_push_broadcasts()') ->> 'err' is not null);
select expect_num('6b the sweep fires it', (sweep_push_broadcasts() ->> 'fired')::int, 1);
select expect_text('6c b2 no longer qualifies', (select skip_reason from push_broadcast_recipients
  where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b6') and member_id = 'c135b000-0000-0000-0000-00000000eb02'),
  'no longer qualifies');
select expect_text('6d b3 is sent', (select outcome from push_broadcast_recipients
  where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b6') and member_id = 'c135b000-0000-0000-0000-00000000eb03'), 'queued');
select expect_num('6e sent 1, skipped 3', (select sent_count * 10 + skipped_count from push_broadcasts
  where id = (select (r ->> 'id')::uuid from t135_r where k = 'b6')), 13);
select expect_num('6f a second sweep fires nothing', (sweep_push_broadcasts() ->> 'fired')::int, 0);

-- ---------------------------------------------------------------- 7. delivery numbers
-- Two devices accepted, one refused, for the Everyone broadcast.
insert into push_deliveries (studio_id, outbox_id, device_token_id, collapse_key, status, finished_at)
select :S, o.id, t.id, 'broadcast:' || o.id, case when o.user_id = 'c135b000-0000-0000-0000-0000000000c1' then 'failed' else 'sent' end, now()
  from push_outbox o join device_tokens t on t.user_id = o.user_id and t.studio_id = o.studio_id
 where o.broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b2')
   and o.user_id in ('c135b000-0000-0000-0000-0000000000b2', 'c135b000-0000-0000-0000-0000000000b3', 'c135b000-0000-0000-0000-0000000000c1');
create temp table t135_h as
select * from jsonb_to_recordset(t135_as(:OWN, format('select jsonb_agg(to_jsonb(h)) from push_broadcast_history(%L) h', :S)))
  as x(id uuid, status text, sent int, delivered int, failed int, tapped int, skipped int);
select expect_text('7a still sending while an outbox row waits', (select status from t135_h where id = (select (r ->> 'id')::uuid from t135_r where k = 'b2')), 'sending');
select expect_num('7b delivered 2', (select delivered from t135_h where id = (select (r ->> 'id')::uuid from t135_r where k = 'b2')), 2);
select expect_num('7c failed 1', (select failed from t135_h where id = (select (r ->> 'id')::uuid from t135_r where k = 'b2')), 1);
select expect_num('7d sent 4, skipped 1', (select sent * 10 + skipped from t135_h where id = (select (r ->> 'id')::uuid from t135_r where k = 'b2')), 41);
select expect_text('7e cancelled shows cancelled', (select status from t135_h where id = (select (r ->> 'id')::uuid from t135_r where k = 'b5')), 'cancelled');
select expect_num('7f history lists all six', (select count(*) from t135_h), 6);
update push_outbox set status = 'done', done_at = now() where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b2');
select expect_text('7g sent once nothing waits', (select x.status from jsonb_to_recordset(t135_as(:OWN,
  format('select jsonb_agg(to_jsonb(h)) from push_broadcast_history(%L) h', :S))) as x(id uuid, status text)
  where x.id = (select (r ->> 'id')::uuid from t135_r where k = 'b2')), 'sent');

-- ---------------------------------------------------------------- 8. taps
select t135_as('c135b000-0000-0000-0000-0000000000b3', format('select to_jsonb(push_broadcast_tap(%L))', (select r ->> 'id' from t135_r where k = 'b2')));
select t135_as('c135b000-0000-0000-0000-0000000000b3', format('select to_jsonb(push_broadcast_tap(%L))', (select r ->> 'id' from t135_r where k = 'b2')));
-- b5 never received it; b1 was skipped.
select t135_as('c135b000-0000-0000-0000-0000000000b5', format('select to_jsonb(push_broadcast_tap(%L))', (select r ->> 'id' from t135_r where k = 'b2')));
select t135_as('c135b000-0000-0000-0000-0000000000b1', format('select to_jsonb(push_broadcast_tap(%L))', (select r ->> 'id' from t135_r where k = 'b2')));
select expect_num('8a one tap, recorded once', (select count(*) from push_broadcast_recipients
  where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b2') and tapped_at is not null), 1);
select expect_true('8b the tap is b3''s', (select tapped_at is not null from push_broadcast_recipients
  where broadcast_id = (select (r ->> 'id')::uuid from t135_r where k = 'b2') and member_id = 'c135b000-0000-0000-0000-00000000eb03'));

-- ---------------------------------------------------------------- 9. Offers and news
select expect_true('9a b7 switched off', (select push_marketing_opt_out from members where id = 'c135b000-0000-0000-0000-00000000eb07'));
select expect_num('9b with an audit row', (select count(*) from audit_logs where action = 'member.push_offers_off'
  and entity_id = 'c135b000-0000-0000-0000-00000000eb07'), 1);
select t135_as('c135b000-0000-0000-0000-0000000000b7', 'select to_jsonb(member_set_push_offers(true))');
select expect_true('9c back on', not (select push_marketing_opt_out from members where id = 'c135b000-0000-0000-0000-00000000eb07'));
select expect_num('9d audit row for on', (select count(*) from audit_logs where action = 'member.push_offers_on'
  and entity_id = 'c135b000-0000-0000-0000-00000000eb07'), 1);
select expect_text('9e a member cannot set the column directly',
  t135_as('c135b000-0000-0000-0000-0000000000b7',
    'with u as (update members set push_marketing_opt_out = true where id = ''c135b000-0000-0000-0000-00000000eb07'' returning 1) select to_jsonb(count(*)) from u') ->> 'err', 'PT403');
select expect_true('9f a signed-out caller is refused', (
  select (r ->> 'err') is not null from (select t135_as('', 'select to_jsonb(member_set_push_offers(false))') r) z));

-- ---------------------------------------------------------------- 10. refused, grants
select expect_text('10a front desk cannot preview', t135_as('c135b000-0000-0000-0000-0000000000a2',
  format('select push_broadcast_preview(%L, ''{"kind":"everyone"}''::jsonb)', :S)) ->> 'err', 'PT403');
select expect_text('10b a coach cannot send', t135_as('c135b000-0000-0000-0000-0000000000a3',
  format('select push_broadcast_send(%L, ''a'', ''b'', ''home'', null, ''{"kind":"everyone"}''::jsonb, null)', :S)) ->> 'err', 'PT403');
select expect_text('10c an outsider cannot read the history', t135_as('c135b000-0000-0000-0000-0000000000a6',
  format('select jsonb_agg(to_jsonb(h)) from push_broadcast_history(%L) h', :S)) ->> 'err', 'PT403');
select expect_text('10d a member cannot send', t135_as('c135b000-0000-0000-0000-0000000000b1',
  format('select push_broadcast_send(%L, ''a'', ''b'', ''home'', null, ''{"kind":"everyone"}''::jsonb, null)', :S)) ->> 'err', 'PT403');
select expect_num('10e a member reads no broadcast rows', (t135_as('c135b000-0000-0000-0000-0000000000b1',
  'select to_jsonb(count(*)) from push_broadcasts') #>> '{}')::int, 0);
select expect_num('10f front desk reads no broadcast rows', (t135_as('c135b000-0000-0000-0000-0000000000a2',
  'select to_jsonb(count(*)) from push_broadcast_recipients') #>> '{}')::int, 0);
select expect_num('10g the owner reads them', (t135_as(:OWN, 'select to_jsonb(count(*)) from push_broadcasts where studio_id = ''c135b000-0000-0000-0000-000000000001''') #>> '{}')::int, 6);
select expect_true('10h the internals are closed', not (
  has_function_privilege('authenticated', 'push_broadcast_fire_run(uuid)', 'execute')
  or has_function_privilege('authenticated', 'push_broadcast_audience_run(uuid,jsonb)', 'execute')
  or has_function_privilege('authenticated', 'push_broadcast_link_run(uuid,text,text)', 'execute')
  or has_function_privilege('authenticated', 'sweep_push_broadcasts()', 'execute')
  or has_function_privilege('anon', 'push_broadcast_tap(uuid)', 'execute')
  or has_function_privilege('anon', 'member_set_push_offers(boolean)', 'execute')));
select expect_num('10i anon is exactly sixteen', (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb'), 16);
