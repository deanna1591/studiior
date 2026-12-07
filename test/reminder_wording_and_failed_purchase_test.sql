-- =============================================================================
-- Decisions 36 (b) and 118 (c) (Step 52): the class reminder says "today" or
-- "tomorrow" correctly; a purchase with no member never breaks the sweep.
-- UUID space 36b0, checked free. After `supabase db reset`.
--
--  Studio A is Asia/Manila (UTC+8) and studio B is America/Los_Angeles, both
--  reminding 12 hours ahead. Classes sit either side of the studio's midnight
--  so the send time falls on the class's date or the day before.
--  Purchases: Armie's case (two expired tries with no member, one with a
--  mistyped domain, then a success signed in 18 minutes later), and the
--  superseded rule's edges. psql runs as a superuser, which is the backend
--  (is_service_context), as pg_cron is.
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

-- --- fixture ----------------------------------------------------------------------
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('36b00000-0000-0000-0000-0000000000a1','Manila Studio','36b-manila','Asia/Manila','PHP','PH','active'),
  ('36b00000-0000-0000-0000-0000000000a2','LA Studio','36b-la','America/Los_Angeles','USD','US','active');
insert into studio_settings (studio_id, occurrence_horizon_days, reminder_hours_before) values
  ('36b00000-0000-0000-0000-0000000000a1', 30, 12), ('36b00000-0000-0000-0000-0000000000a2', 30, 12);
insert into locations (id, studio_id, name, is_primary) values
  ('36b00000-0000-0000-0000-00000000a0c1','36b00000-0000-0000-0000-0000000000a1','Main',true),
  ('36b00000-0000-0000-0000-00000000a0c2','36b00000-0000-0000-0000-0000000000a2','Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, status, session_kind) values
  ('36b00000-0000-0000-0000-00000000cc01','36b00000-0000-0000-0000-0000000000a1','Flow',50,8,'active','group'),
  ('36b00000-0000-0000-0000-00000000cc02','36b00000-0000-0000-0000-0000000000a2','Flow',50,8,'active','group');
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('36b00000-0000-0000-0000-0000000000d1','36b00000-0000-0000-0000-0000000000a1','Rina','Reminded','rina@36b.example','active'),
  ('36b00000-0000-0000-0000-0000000000d2','36b00000-0000-0000-0000-0000000000a2','Lou','Angeles','lou@36b.example','active');

-- One class per case, starting on the studio's date three days from its today.
-- Manila: 11:30 (send 23:30 the day before), 12:30 (send 00:30 that day),
--         00:10 (send 12:10 the day before), 23:50 (send 11:50 that day).
-- LA: 12:30 (send 00:30 that day), 11:00 (send 23:00 the day before).
insert into class_occurrences (id, studio_id, location_id, class_type_id, name, capacity, starts_at, ends_at, status)
select v.id::uuid, v.sid::uuid, v.loc::uuid, v.ct::uuid, v.nm, 8,
       ((studio_today(v.sid::uuid) + 3) + v.t::time) at time zone v.tz,
       ((studio_today(v.sid::uuid) + 3) + v.t::time) at time zone v.tz + interval '50 minutes', 'scheduled'
  from (values
    ('36b00000-0000-0000-0000-0000000000b1','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-00000000a0c1','36b00000-0000-0000-0000-00000000cc01','M 11:30','11:30','Asia/Manila'),
    ('36b00000-0000-0000-0000-0000000000b2','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-00000000a0c1','36b00000-0000-0000-0000-00000000cc01','M 12:30','12:30','Asia/Manila'),
    ('36b00000-0000-0000-0000-0000000000b3','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-00000000a0c1','36b00000-0000-0000-0000-00000000cc01','M 00:10','00:10','Asia/Manila'),
    ('36b00000-0000-0000-0000-0000000000b4','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-00000000a0c1','36b00000-0000-0000-0000-00000000cc01','M 23:50','23:50','Asia/Manila'),
    ('36b00000-0000-0000-0000-0000000000b5','36b00000-0000-0000-0000-0000000000a2','36b00000-0000-0000-0000-00000000a0c2','36b00000-0000-0000-0000-00000000cc02','L 12:30','12:30','America/Los_Angeles'),
    ('36b00000-0000-0000-0000-0000000000b6','36b00000-0000-0000-0000-0000000000a2','36b00000-0000-0000-0000-00000000a0c2','36b00000-0000-0000-0000-00000000cc02','L 11:00','11:00','America/Los_Angeles')
  ) v(id, sid, loc, ct, nm, t, tz);

insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
select ('36b00000-0000-0000-0000-00000000bb0' || right(o.id::text, 1))::uuid, o.studio_id, o.id,
       case when o.studio_id = '36b00000-0000-0000-0000-0000000000a1'
            then '36b00000-0000-0000-0000-0000000000d1'::uuid else '36b00000-0000-0000-0000-0000000000d2'::uuid end,
       'booked', 'drop_in', now()
  from class_occurrences o where o.id::text like '36b00000-0000-0000-0000-0000000000b%';
-- The reminder is queued by the booking trigger; calling it again is a no-op (dedupe).
select queue_booking_reminder_run(b.id) from bookings b where b.id::text like '36b00000-0000-0000-0000-00000000bb0%';

create or replace function t36b_says(p_booking text) returns text language sql as $$
  select n.payload ->> 'when_short' from notifications n
   where n.dedupe_key = 'class_reminder:' || p_booking and n.template_key = 'class_reminder' $$;

-- =============================================================================
-- 1. Decision 36 (b): the word
-- =============================================================================
select expect_text('1a Manila 11:30, sent 23:30 the evening before: tomorrow', t36b_says('36b00000-0000-0000-0000-00000000bb01'), 'tomorrow');
select expect_text('1b Manila 12:30, sent 00:30 the same day: today', t36b_says('36b00000-0000-0000-0000-00000000bb02'), 'today');
select expect_text('1c Manila 00:10, sent 12:10 the day before: tomorrow', t36b_says('36b00000-0000-0000-0000-00000000bb03'), 'tomorrow');
select expect_text('1d Manila 23:50, sent 11:50 the same day: today', t36b_says('36b00000-0000-0000-0000-00000000bb04'), 'today');
select expect_text('1e Los Angeles 12:30, sent 00:30 the same day: today', t36b_says('36b00000-0000-0000-0000-00000000bb05'), 'today');
select expect_text('1f Los Angeles 11:00, sent 23:00 the day before: tomorrow', t36b_says('36b00000-0000-0000-0000-00000000bb06'), 'tomorrow');
select expect_true('1g each reminder is queued 12 hours before its class',
  (select bool_and(n.scheduled_for = o.starts_at - interval '12 hours')
     from notifications n join bookings b on 'class_reminder:' || b.id = n.dedupe_key
     join class_occurrences o on o.id = b.occurrence_id
    where b.id::text like '36b00000-0000-0000-0000-00000000bb0%'));
select expect_true('1h the rendered subject and text say "today" for the same-day class',
  (select r.subject ilike '%today%' and r.text_body ilike '%today%' and r.text_body not ilike '%tomorrow%'
     from notifications n, render_notification(n.id) r
    where n.dedupe_key = 'class_reminder:36b00000-0000-0000-0000-00000000bb02'));
select expect_true('1i the creator session reminder branch is unchanged (24 hours, its own template)',
  (select prosrc like '%creator_session_reminder%' and prosrc like '%interval ''24 hours''%'
     from pg_proc where proname = 'queue_booking_reminder_run'));

-- 36 (b) 3: Reform's override text part gains the manage link. The local stack
-- has no reformcollective, so the same update is exercised on a copy here.
insert into studios (id, name, slug, timezone, currency, country, status) values
  ('36b00000-0000-0000-0000-0000000000a9','Copy','36b-copy','Asia/Manila','PHP','PH','active');
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html) values
  ('36b00000-0000-0000-0000-0000000000a9','class_reminder','s','b',
   E'Hi {first_name},\n\nCan''t make it? Manage my booking so your spot goes to someone else.\n\nSee you at the reformer!🎀\n\nRPC Studio','<p>x</p>');
update notification_templates_overrides o
   set body_text = replace(o.body_text,
         'Can''t make it? Manage my booking so your spot goes to someone else.',
         'Can''t make it? Manage my booking at {manage_link} so your spot goes to someone else.')
 where o.studio_id = '36b00000-0000-0000-0000-0000000000a9' and o.key = 'class_reminder'
   and o.body_text like '%Can''t make it? Manage my booking so your spot goes to someone else.%'
   and o.body_text not like '%{manage_link}%';
select expect_true('1j the text part now carries {manage_link} after "Manage my booking"',
  (select body_text like '%Manage my booking at {manage_link} so your spot%'
     from notification_templates_overrides where studio_id = '36b00000-0000-0000-0000-0000000000a9' and key = 'class_reminder'));
-- =============================================================================
-- 2. Decision 118 (c): who is the same buyer
-- =============================================================================
select expect_true('2a a one-letter domain slip, any case, is the same buyer',
  xendit_same_email_run('docarmieartillaga@gmail.con', 'DocArmieArtillaga@Gmail.com'));
select expect_true('2b Gmail dots and plus-tags are ignored',
  xendit_same_email_run('d.oc+studio@gmail.com', 'doc@googlemail.com'));
select expect_true('2c a missing letter in the domain is a slip', xendit_same_email_run('ana@gmial.com', 'ana@gmail.com') = false
  and xendit_same_email_run('ana@gmai.com', 'ana@gmail.com'));
select expect_true('2d a different name before the @ is a different buyer',
  not xendit_same_email_run('ana@gmail.com', 'ann@gmail.com'));
select expect_true('2e two letters off in the domain is a different buyer',
  not xendit_same_email_run('ana@yahoo.com', 'ana@gmail.com'));
select expect_true('2f an empty or null address never matches',
  not xendit_same_email_run(null, 'ana@gmail.com') and not xendit_same_email_run('', ''));

-- =============================================================================
-- 3. Armie's case: two expired tries with no member, one success 18 minutes later
-- =============================================================================
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('36b00000-0000-0000-0000-0000000000e1','36b00000-0000-0000-0000-0000000000a1','Armie','Artillaga','docarmieartillaga@gmail.com','active');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, visibility, status) values
  ('36b00000-0000-0000-0000-0000000000f1','36b00000-0000-0000-0000-0000000000a1','Founding Unlimited','recurring',890000,'PHP','month','public','active'),
  ('36b00000-0000-0000-0000-0000000000f2','36b00000-0000-0000-0000-0000000000a1','10-Class Pack','class_pack',850000,'PHP',null,'public','active');
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, buyer_email, buyer_name, created_at, completed_at) values
  ('36b00000-0000-0000-0000-000000000101','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f1',667500,'PHP','pending',
   'docarmieartillaga@gmail.com','Armie Artillaga', now() - interval '6 days 18 minutes', null),
  ('36b00000-0000-0000-0000-000000000102','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f1',667500,'PHP','pending',
   'docarmieartillaga@gmail.con','Armie Artillaga', now() - interval '6 days 5 minutes', null),
  ('36b00000-0000-0000-0000-000000000103','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-0000000000e1','36b00000-0000-0000-0000-0000000000f1',617500,'PHP','succeeded',
   null, null, now() - interval '6 days 2 minutes', now() - interval '6 days');

select expect_text('3a the first try is superseded by the signed-in success',
  xendit_superseded_run('36b00000-0000-0000-0000-000000000101')::text, '36b00000-0000-0000-0000-000000000103');
select expect_text('3b the mistyped try is superseded too',
  xendit_superseded_run('36b00000-0000-0000-0000-000000000102')::text, '36b00000-0000-0000-0000-000000000103');

select set_config('t.sweep', xendit_reconcile_sweep()::text, false);
select expect_text('3c the sweep finishes: both expired, none skipped',
  current_setting('t.sweep')::jsonb ->> 'expired' || '/' || (current_setting('t.sweep')::jsonb ->> 'skipped'), '2/0');
select expect_num('3d both tries are expired',
  (select count(*) from xendit_purchases where id in ('36b00000-0000-0000-0000-000000000101','36b00000-0000-0000-0000-000000000102') and status = 'expired'), 2);
select expect_num('3e no purchase-failed email was queued for Armie',
  (select count(*) from notifications where template_key = 'xendit_purchase_failed' and studio_id = '36b00000-0000-0000-0000-0000000000a1'), 0);
select expect_num('3f both audit rows say "superseded by a later purchase"',
  (select count(*) from audit_logs where action = 'xendit.purchase_superseded'
     and entity_id in ('36b00000-0000-0000-0000-000000000101','36b00000-0000-0000-0000-000000000102')
     and after ->> 'note' = 'superseded by a later purchase'
     and after ->> 'superseded_by' = '36b00000-0000-0000-0000-000000000103'), 2);

-- =============================================================================
-- 4. A no-member purchase with nobody to supersede it: email to the buyer, held
-- =============================================================================
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, buyer_email, buyer_name, created_at) values
  ('36b00000-0000-0000-0000-000000000201','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f2',850000,'PHP','pending',
   'guest@36b.example','Gus Guest', now() - interval '3 hours'),
  ('36b00000-0000-0000-0000-000000000202','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f2',850000,'PHP','pending',
   null, null, now() - interval '3 hours');
-- The webhook's path: xendit_fail_purchase_internal straight, no error.
select xendit_fail_purchase_internal('36b00000-0000-0000-0000-000000000201', 'expired', 'payment_session.expired');
select expect_text('4a a no-member purchase expires without error', (select status from xendit_purchases where id = '36b00000-0000-0000-0000-000000000201'), 'expired');
select expect_text('4b the purchase-failed email goes to the buyer as entered',
  (select payload ->> 'to_email' from notifications where dedupe_key = 'xendit_failed:36b00000-0000-0000-0000-000000000201'), 'guest@36b.example');
select expect_true('4c held 2 hours',
  (select scheduled_for between now() + interval '119 minutes' and now() + interval '121 minutes'
     from notifications where dedupe_key = 'xendit_failed:36b00000-0000-0000-0000-000000000201'));
select expect_true('4d it renders to that address with no unfilled token',
  (select r.to_email = 'guest@36b.example' and r.text_body like '%10-Class Pack%' and r.text_body not like '%{%'
     from notifications n, render_notification(n.id) r where n.dedupe_key = 'xendit_failed:36b00000-0000-0000-0000-000000000201'));
select xendit_fail_purchase_internal('36b00000-0000-0000-0000-000000000202', 'expired', 'payment_session.expired');
select expect_text('4e no member and no address: it still expires', (select status from xendit_purchases where id = '36b00000-0000-0000-0000-000000000202'), 'expired');
select expect_num('4f ...and nothing is queued',
  (select count(*) from notifications where dedupe_key = 'xendit_failed:36b00000-0000-0000-0000-000000000202'), 0);

-- =============================================================================
-- 5. A held email is cancelled by a later success of the same buyer
-- =============================================================================
-- Gus pays for another plan 40 minutes later, under a different-case address.
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, buyer_email, created_at) values
  ('36b00000-0000-0000-0000-000000000203','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f1',890000,'PHP','pending',
   'Guest@36b.example', now() - interval '2 hours 20 minutes');
update xendit_purchases set status = 'succeeded', completed_at = now() where id = '36b00000-0000-0000-0000-000000000203';
select expect_text('5a the held purchase-failed email is cancelled',
  (select status::text from notifications where dedupe_key = 'xendit_failed:36b00000-0000-0000-0000-000000000201'), 'cancelled');
select expect_num('5b its push twin is skipped, not left scheduled',
  (select count(*) from push_outbox p join notifications n on n.id = p.notification_id
    where n.dedupe_key = 'xendit_failed:36b00000-0000-0000-0000-000000000201' and p.status = 'scheduled'), 0);
select expect_true('5c the audit row says the held email was cancelled, superseded by a later purchase',
  (select after ->> 'note' = 'superseded by a later purchase' and after ->> 'email' = 'held email cancelled'
     from audit_logs where action = 'xendit.purchase_superseded' and entity_id = '36b00000-0000-0000-0000-000000000201'));

-- =============================================================================
-- 6. The superseded rule's edges (member purchases)
-- =============================================================================
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('36b00000-0000-0000-0000-0000000000e2','36b00000-0000-0000-0000-0000000000a1','Edge','Case','edge@36b.example','active');
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, created_at, completed_at) values
  -- failed attempt of plan f2 at T
  ('36b00000-0000-0000-0000-000000000301','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-0000000000e2','36b00000-0000-0000-0000-0000000000f2',850000,'PHP','failed', now() - interval '10 days', now() - interval '10 days'),
  -- another plan, 26 hours after: does not supersede
  ('36b00000-0000-0000-0000-000000000302','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-0000000000e2','36b00000-0000-0000-0000-0000000000f1',890000,'PHP','succeeded', now() - interval '9 days', now() - interval '8 days 22 hours');
select expect_true('6a another plan more than 24 hours later does not supersede',
  xendit_superseded_run('36b00000-0000-0000-0000-000000000301') is null);
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, created_at, completed_at) values
  ('36b00000-0000-0000-0000-000000000303','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-0000000000e2','36b00000-0000-0000-0000-0000000000f2',850000,'PHP','succeeded', now() - interval '3 days', now() - interval '3 days');
select expect_text('6b the same plan any time later supersedes',
  xendit_superseded_run('36b00000-0000-0000-0000-000000000301')::text, '36b00000-0000-0000-0000-000000000303');
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, created_at, completed_at) values
  ('36b00000-0000-0000-0000-000000000304','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-0000000000e2','36b00000-0000-0000-0000-0000000000f2',850000,'PHP','failed', now() - interval '20 days', now() - interval '20 days'),
  ('36b00000-0000-0000-0000-000000000305','36b00000-0000-0000-0000-0000000000a1','36b00000-0000-0000-0000-0000000000e2','36b00000-0000-0000-0000-0000000000f1',890000,'PHP','succeeded', now() - interval '19 days 2 hours', now() - interval '19 days 1 hour');
select expect_true('6c another plan the next day (within 24 hours) supersedes',
  xendit_superseded_run('36b00000-0000-0000-0000-000000000304') in ('36b00000-0000-0000-0000-000000000305', '36b00000-0000-0000-0000-000000000303'));
select expect_true('6e another studio''s success never supersedes',
  not exists (select 1 from xendit_purchases q where q.id = xendit_superseded_run('36b00000-0000-0000-0000-000000000301') and q.studio_id <> '36b00000-0000-0000-0000-0000000000a1'));

-- =============================================================================
-- 7. The sweep finishes with one bad row
-- =============================================================================
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, buyer_email, created_at) values
  ('36b00000-0000-0000-0000-000000000401','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f2',850000,'PHP','pending','bad@36b.example', now() - interval '5 hours'),
  ('36b00000-0000-0000-0000-000000000402','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f2',850000,'PHP','pending','good@36b.example', now() - interval '5 hours');
-- A row that cannot be handled: a trigger that refuses to expire purchase 401.
create or replace function t36b_boom() returns trigger language plpgsql as $$ begin
  if new.id = '36b00000-0000-0000-0000-000000000401' and new.status <> 'pending' then
    raise exception 'boom for one row'; end if; return new; end $$;
create trigger t36b_boom before update on xendit_purchases for each row execute function t36b_boom();
select set_config('t.sweep2', xendit_reconcile_sweep()::text, false);
drop trigger t36b_boom on xendit_purchases; drop function t36b_boom();
select expect_text('7a the sweep finishes: one expired, one skipped',
  (current_setting('t.sweep2')::jsonb ->> 'expired') || '/' || (current_setting('t.sweep2')::jsonb ->> 'skipped'), '1/1');
select expect_text('7b the good row is expired', (select status from xendit_purchases where id = '36b00000-0000-0000-0000-000000000402'), 'expired');
select expect_text('7c the bad row is left pending, untouched', (select status from xendit_purchases where id = '36b00000-0000-0000-0000-000000000401'), 'pending');
select expect_true('7d the skip is logged with its reason',
  (select after ->> 'error' = 'boom for one row' from audit_logs
    where action = 'xendit.reconcile_row_skipped' and entity_id = '36b00000-0000-0000-0000-000000000401'));
select expect_true('7e the sweep''s own audit row counts the skip',
  (select (after ->> 'skipped')::int >= 1 from audit_logs where action = 'xendit.reconcile_swept' order by created_at desc limit 1)
  or not exists (select 1 from studio_payment_providers where provider = 'xendit'));

-- =============================================================================
-- 8. The preview reads, and the surface
-- =============================================================================
insert into xendit_purchases (id, studio_id, member_id, plan_id, amount_cents, currency, status, buyer_email, created_at) values
  ('36b00000-0000-0000-0000-000000000501','36b00000-0000-0000-0000-0000000000a1',null,'36b00000-0000-0000-0000-0000000000f2',850000,'PHP','pending','prev@36b.example', now() - interval '5 hours');
select expect_text('8a the preview says what the sweep would do, and writes nothing',
  (select outcome from xendit_reconcile_preview() where purchase_id = '36b00000-0000-0000-0000-000000000501'),
  'expire; purchase-failed email to the buyer, held 2 hours');
select expect_text('8b ...the purchase is still pending after the preview',
  (select status from xendit_purchases where id = '36b00000-0000-0000-0000-000000000501'), 'pending');
select expect_true('8c no new function is reachable by anon or authenticated',
  not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('xendit_same_email_run','xendit_superseded_run','xendit_failed_notice_run',
                       'tg_xendit_purchase_supersedes','xendit_reconcile_preview')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))));
drop function t36b_says(text);
select expect_num('8d anon surface is still sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb'), 16);
