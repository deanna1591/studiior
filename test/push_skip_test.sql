-- =============================================================================
-- Step 43: Decision 128 (c), a cancelled booking's push is skipped, and a
-- rebook moves its reminder to the new class. UUID space 128c0000, checked
-- free. Run after `supabase db reset` (run-suites gives it its own database).
-- =============================================================================
--   0. A new booking queues its confirmation and reminder, email and push, at
--      the studio's reminder offset, exactly as before (the reminder helper).
--   1. The member's own cancel skips the booking's unsent pushes.
--   2. A late cancel the same.
--   3. Staff removal the same.
--   4. A cancelled class: every booking's pushes skipped, its class_cancelled
--      push still scheduled.
--   5. rebook_run: the old reminder (email and push) is cancelled and its key
--      retired; a new reminder, email and push, for the new class at the
--      offset; the confirmation push is untouched. Twice, and then a cancel.
--   6. move_booking_here (the same-day move): a new reminder, email and push,
--      for the new class; the confirmation push untouched.
--   7. A live, attended or no-show booking keeps its pushes; another member in
--      the same class is untouched.
--   8. dispatch_push never posts a skipped row; reconcile_push_sends writes no
--      delivery for one.
--   9. Security: the helper is closed to client roles; anon is sixteen.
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
create or replace function t128c_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
-- The push rows of a booking, by state: 'kind:status:reason', sorted.
create or replace function t128c_push(p_booking uuid) returns text language sql as $$
  select string_agg(split_part(dedupe_key, ':', 1) || ':' || status || ':' || coalesce(skip_reason, '-'), ' ' order by dedupe_key)
    from push_outbox where split_part(dedupe_key, ':', 2) = p_booking::text $$;
create or replace function t128c_bk(p_member uuid, p_occ uuid) returns uuid language sql as $$
  select id from bookings where member_id = p_member and occurrence_id = p_occ order by booked_at desc limit 1 $$;
create or replace function t128c_book(p_member uuid, p_occ uuid) returns uuid language sql as $$
  insert into bookings (studio_id, occurrence_id, member_id)
  values ('128c0000-0000-0000-0000-000000000001', p_occ, p_member) returning id $$;

update notification_config set value = 'http://127.0.0.1:9/push-dispatch-test' where key = 'push_dispatch_url';

\set S '''128c0000-0000-0000-0000-000000000001'''
\set OWN '''128c0000-0000-0000-0000-0000000000a1'''

insert into auth.users (id, email, email_confirmed_at)
select ('128c0000-0000-0000-0000-0000000000' || x)::uuid, 'c128c-' || x || '@example.com', now()
  from unnest(array['a1','e1','e2','e3','e4','e5','e6','e7','e8','e9','ea']) x;
insert into profiles (id, email) select id, email from auth.users where id::text like '128c0000%';

-- A 12-hour late-cancel window and a 2-hour reminder, so a class six hours out
-- is late to cancel and still has a reminder ahead.
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Push Skip Studio', 'c128c-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             cancellation_cutoff_minutes, late_cancel_consumes_credit, reminder_hours_before) values
  (:S, false, '12h', 30, 0, 720, true, 2);
insert into locations (id, studio_id, name, is_primary) values
  ('128c0000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (studio_id, user_id, email, role, status) values
  (:S, :OWN, 'c128c-a1@example.com', 'owner', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('128c0000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 8);
insert into members (id, studio_id, user_id, first_name, last_name, email, status)
select ('128c0000-0000-0000-0000-00000000ae' || x)::uuid, :S, ('128c0000-0000-0000-0000-0000000000' || x)::uuid,
       'M' || x, 'Member', 'c128c-' || x || '@example.com', 'active'
  from unnest(array['e1','e2','e3','e4','e5','e6','e7','e8','e9','ea']) x;
update notification_preferences set booking_email = true
 where member_id in (select id from members where studio_id = :S);
insert into device_tokens (user_id, studio_id, platform, token, last_seen_at)
select user_id, :S, 'ios', 'tok-128c-' || right(id::text, 2), now() from members where studio_id = :S;

-- K1 three days out, K2 four days out, K3 five days out, LATE six hours out.
create or replace function t128c_occ(p_id text, p_at timestamptz) returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at, capacity, status, name)
  values (p_id::uuid, '128c0000-0000-0000-0000-000000000001', '128c0000-0000-0000-0000-00000000000a',
          '128c0000-0000-0000-0000-00000000cc01', p_at, p_at + interval '50 minutes', 8, 'scheduled', 'Reformer');
  return p_id::uuid;
end $$;
\set K1 '''128c0000-0000-0000-0000-0000000c0001'''
\set K2 '''128c0000-0000-0000-0000-0000000c0002'''
\set K3 '''128c0000-0000-0000-0000-0000000c0003'''
\set LT '''128c0000-0000-0000-0000-0000000c0004'''
select t128c_occ('128c0000-0000-0000-0000-0000000c0001', date_trunc('hour', now()) + interval '3 days');
select t128c_occ('128c0000-0000-0000-0000-0000000c0002', date_trunc('hour', now()) + interval '4 days');
select t128c_occ('128c0000-0000-0000-0000-0000000c0003', date_trunc('hour', now()) + interval '5 days');
select t128c_occ('128c0000-0000-0000-0000-0000000c0004', date_trunc('hour', now()) + interval '6 hours');
-- move_booking_here moves only a booking in today's class: T1 started two
-- minutes ago (five minutes ahead just after midnight), T2 is four hours out.
\set T1 '''128c0000-0000-0000-0000-0000000c0005'''
\set T2 '''128c0000-0000-0000-0000-0000000c0006'''
select t128c_occ('128c0000-0000-0000-0000-0000000c0005',
  case when (now() at time zone 'Asia/Manila')::time < '00:05' then now() + interval '5 minutes'
       else now() - interval '2 minutes' end);
select t128c_occ('128c0000-0000-0000-0000-0000000c0006', now() + interval '4 hours');

\set M1 '''128c0000-0000-0000-0000-00000000aee1'''
\set M2 '''128c0000-0000-0000-0000-00000000aee2'''
\set M3 '''128c0000-0000-0000-0000-00000000aee3'''
\set M4 '''128c0000-0000-0000-0000-00000000aee4'''
\set M5 '''128c0000-0000-0000-0000-00000000aee5'''
\set M6 '''128c0000-0000-0000-0000-00000000aee6'''
\set M7 '''128c0000-0000-0000-0000-00000000aee7'''
\set M8 '''128c0000-0000-0000-0000-00000000aee8'''
\set M9 '''128c0000-0000-0000-0000-00000000aee9'''
\set MA '''128c0000-0000-0000-0000-00000000aeea'''

select t128c_book(:M1, :K1); select t128c_book(:M2, :LT); select t128c_book(:M3, :K1);
select t128c_book(:M4, :K3); select t128c_book(:M5, :K3); select t128c_book(:M6, :K1);
select t128c_book(:M7, :T1); select t128c_book(:M8, :K1); select t128c_book(:M9, :K2);
select t128c_book(:MA, :K2);

-- === 0. A new booking, as before ============================================
select expect_text('0 a booking queues its confirmation and reminder push',
  t128c_push(t128c_bk(:M1, :K1)), 'booking_confirmed:scheduled:- class_reminder:scheduled:-');
select expect_true('0 the reminder email is the class reminder, two hours before (the offset)',
  (select template_key = 'class_reminder' and scheduled_for = (select starts_at from class_occurrences where id = :K1) - interval '2 hours'
     from notifications where dedupe_key = 'class_reminder:' || t128c_bk(:M1, :K1)));
select expect_true('0 and its push goes at the same time',
  (select scheduled_for = (select starts_at from class_occurrences where id = :K1) - interval '2 hours'
     from push_outbox where dedupe_key = 'class_reminder:' || t128c_bk(:M1, :K1) || ':push'));
select expect_num('0 ten bookings, nineteen pushes (T1 has started, so no reminder)',
  (select count(*) from push_outbox where studio_id = :S), 19);

-- === 1. The member's own cancel ==============================================
select t128c_as('128c0000-0000-0000-0000-0000000000e1', format('select to_jsonb(cancel_booking(%L::uuid))', t128c_bk(:M1, :K1)));
select expect_text('1 the booking is cancelled', (select status::text from bookings where id = t128c_bk(:M1, :K1)), 'cancelled');
select expect_text('1 both pushes are skipped, booking_cancelled',
  t128c_push(t128c_bk(:M1, :K1)), 'booking_confirmed:skipped:booking_cancelled class_reminder:skipped:booking_cancelled');
select expect_text('1 the email reminder is cancelled',
  (select status::text from notifications where dedupe_key = 'class_reminder:' || t128c_bk(:M1, :K1)), 'cancelled');

-- === 2. A late cancel ========================================================
select t128c_as('128c0000-0000-0000-0000-0000000000e2', format('select to_jsonb(cancel_booking(%L::uuid))', t128c_bk(:M2, :LT)));
select expect_text('2 six hours out is a late cancel', (select status::text from bookings where id = t128c_bk(:M2, :LT)), 'late_cancelled');
select expect_text('2 both pushes are skipped',
  t128c_push(t128c_bk(:M2, :LT)), 'booking_confirmed:skipped:booking_cancelled class_reminder:skipped:booking_cancelled');

-- === 3. Staff removal ========================================================
select expect_text('3 the owner removes a booking',
  t128c_as(:OWN, format('select staff_remove_booking(%L::uuid, true, null) ->> ''ok''', t128c_bk(:M3, :K1)))::text, 'true');
select expect_text('3 both pushes are skipped',
  t128c_push(t128c_bk(:M3, :K1)), 'booking_confirmed:skipped:booking_cancelled class_reminder:skipped:booking_cancelled');

-- === 4. A cancelled class ====================================================
select expect_text('4 the owner cancels K3',
  t128c_as(:OWN, format('select cancel_occurrence(%L::uuid, ''Teacher ill'') ->> ''ok''', :K3))::text, 'true');
select expect_text('4 M4''s booking pushes are skipped',
  t128c_push(t128c_bk(:M4, :K3)), 'booking_confirmed:skipped:booking_cancelled class_reminder:skipped:booking_cancelled');
select expect_text('4 and M5''s',
  t128c_push(t128c_bk(:M5, :K3)), 'booking_confirmed:skipped:booking_cancelled class_reminder:skipped:booking_cancelled');
select expect_num('4 the class_cancelled push still goes to both',
  (select count(*) from push_outbox where studio_id = :S and template_key = 'class_cancelled' and status = 'scheduled'), 2);

-- === 5. rebook_run ===========================================================
create temp table t128c_b6 as select t128c_bk(:M6, :K1) as id;
select expect_text('5 rebook K1 to K2', (rebook_run((select id from t128c_b6), :K2) ->> 'ok'), 'true');
select expect_text('5 the old reminder email is cancelled, its key retired',
  (select status::text || ' ' || (dedupe_key like 'class_reminder:' || (select id from t128c_b6) || ':moved:' || :K1 || ':%')::text
     from notifications where dedupe_key like 'class_reminder:' || (select id from t128c_b6) || ':moved:%'), 'cancelled true');
select expect_text('5 the old reminder push is skipped, booking_cancelled',
  (select status || ' ' || skip_reason from push_outbox
    where dedupe_key like 'class_reminder:' || (select id from t128c_b6) || ':push:moved:%'), 'skipped booking_cancelled');
select expect_true('5 a new reminder email for K2, two hours before',
  (select status::text = 'scheduled' and template_key = 'class_reminder'
          and scheduled_for = (select starts_at from class_occurrences where id = :K2) - interval '2 hours'
     from notifications where dedupe_key = 'class_reminder:' || (select id from t128c_b6)));
select expect_true('5 and its push at the same time',
  (select status = 'scheduled' and scheduled_for = (select starts_at from class_occurrences where id = :K2) - interval '2 hours'
     from push_outbox where dedupe_key = 'class_reminder:' || (select id from t128c_b6) || ':push'));
select expect_text('5 the confirmation push is untouched',
  (select status from push_outbox where dedupe_key = 'booking_confirmed:' || (select id from t128c_b6) || ':push'), 'scheduled');
select expect_text('5 rebook back to K1', (rebook_run((select id from t128c_b6), :K1) ->> 'ok'), 'true');
select expect_num('5 two retired reminders and one live one',
  (select count(*) from notifications where dedupe_key like 'class_reminder:' || (select id from t128c_b6) || '%'), 3);
select expect_true('5 the live one is for K1 again',
  (select status::text = 'scheduled' and scheduled_for = (select starts_at from class_occurrences where id = :K1) - interval '2 hours'
     from notifications where dedupe_key = 'class_reminder:' || (select id from t128c_b6)));
select t128c_as('128c0000-0000-0000-0000-0000000000e6', format('select to_jsonb(cancel_booking(%L::uuid))', (select id from t128c_b6)));
select expect_text('5 a cancel after the rebook clears the new reminder too',
  (select n.status::text || ' ' || p.status || ' ' || p.skip_reason
     from notifications n join push_outbox p on p.dedupe_key = n.dedupe_key || ':push'
    where n.dedupe_key = 'class_reminder:' || (select id from t128c_b6)), 'cancelled skipped booking_cancelled');
select expect_num('5 nothing for this booking is left to send',
  (select count(*) from push_outbox where dedupe_key like '%:' || (select id from t128c_b6) || ':%' and status = 'scheduled'), 0);

-- === 6. move_booking_here ====================================================
create temp table t128c_b7 as select t128c_bk(:M7, :T1) as id;
grant select on t128c_b7 to authenticated;
select expect_text('6 the owner moves M7 from T1 to T2 (same day)',
  t128c_as(:OWN, format('select move_booking_here(%L::uuid, %L::uuid) ->> ''ok''', (select id from t128c_b7), :T2))::text, 'true');
select expect_text('6 the confirmation push is untouched',
  (select status from push_outbox where dedupe_key = 'booking_confirmed:' || (select id from t128c_b7) || ':push'), 'scheduled');
select expect_true('6 a new reminder, email and push, for T2, two hours before',
  (select bool_and(scheduled_for = (select starts_at from class_occurrences where id = :T2) - interval '2 hours')
          and count(*) = 2
     from (select scheduled_for from notifications where dedupe_key = 'class_reminder:' || (select id from t128c_b7) and status = 'scheduled'
           union all
           select scheduled_for from push_outbox where dedupe_key = 'class_reminder:' || (select id from t128c_b7) || ':push' and status = 'scheduled') x));

-- === 7. Kept =================================================================
update bookings set status = 'attended' where id = t128c_bk(:M9, :K2);
update bookings set status = 'no_show'  where id = t128c_bk(:MA, :K2);
select expect_text('7 a live booking in the same class keeps its pushes',
  t128c_push(t128c_bk(:M8, :K1)), 'booking_confirmed:scheduled:- class_reminder:scheduled:-');
select expect_text('7 an attended booking keeps its pushes',
  t128c_push(t128c_bk(:M9, :K2)), 'booking_confirmed:scheduled:- class_reminder:scheduled:-');
select expect_text('7 a no-show keeps its pushes',
  t128c_push(t128c_bk(:MA, :K2)), 'booking_confirmed:scheduled:- class_reminder:scheduled:-');

-- === 8. Never sent ===========================================================
select expect_text('8 the owner connects push',
  t128c_as(:OWN, format('select to_jsonb(1) from (select set_push_dispatch_key(%L::uuid, %L)) x', :S, repeat('cd', 32)))::text, '1');
update push_outbox set scheduled_for = now() - interval '1 minute' where studio_id = :S;
select dispatch_push();
select expect_num('8 no skipped row is dispatched',
  (select count(*) from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.studio_id = :S and o.skip_reason = 'booking_cancelled'), 0);
select expect_num('8 and every one is still skipped, booking_cancelled',
  (select count(*) from push_outbox where studio_id = :S and status = 'skipped' and skip_reason = 'booking_cancelled'), 14);
select expect_true('8 the live rows were dispatched',
  (select count(*) > 0 from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.dedupe_key = 'class_reminder:' || t128c_bk(:M8, :K1) || ':push'));
select reconcile_push_sends();
select expect_num('8 the reconcile writes no delivery for a skipped row',
  (select count(*) from push_deliveries d join push_outbox o on o.id = d.outbox_id
    where o.studio_id = :S and o.status = 'skipped'), 0);

-- === 9. Security =============================================================
select expect_true('9 queue_booking_reminder_run is closed to anon and authenticated',
  not has_function_privilege('anon', 'queue_booking_reminder_run(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'queue_booking_reminder_run(uuid)', 'execute'));
select expect_num('9 anon is exactly sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't128c\_%' and p.proname <> 'call_jsonb'), 16);
