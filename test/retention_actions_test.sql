-- =============================================================================
-- Decision 106 (b): Classes members want more of, and the email to the members
-- ticked in a group. UUID space 1530. After `supabase db reset`. Sends nothing.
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


create or replace function t53(k text, n int default 0) returns uuid language sql immutable as $$
  select ('15300000-0000-0000-' || lpad(to_hex(ascii(k)), 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
create or replace function t53_as(who int, sql text) returns jsonb language plpgsql as $$
declare v jsonb; begin
  perform set_config('request.jwt.claims', json_build_object('sub', t53('u', who), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into v; exception when others then v := jsonb_build_object('err', sqlstate); end;
  reset role; perform set_config('request.jwt.claims', '', true);
  return v; end $$;
-- The clock: Wednesday 17 March 2038, 10:00 in Manila. The 4 weeks are those
-- from 15 and 22 February, 1 and 8 March.
create or replace function t53_n() returns bigint language sql stable as $$ select count(*) from class_extra_run(t53('s', 1), '2038-03-17 10:00+08') $$;
-- "2038-03-24 20:00 Kay" for the first row.
create or replace function t53_idea() returns text language sql stable as $$
  select (suggestion ->> 'date') || ' ' || (suggestion ->> 'time') || ' ' || (suggestion ->> 'coach')
    from class_extra_run(t53('s', 1), '2038-03-17 10:00+08') order by weeks_full desc, dow, slot_time limit 1 $$;
-- One class, with that many seats taken of 2 and that many waiting.
create or replace function t53_class(n int, at text, ty int, taken int default 0, waits int default 0, coach int default 1, st occurrence_status default 'scheduled') returns void language plpgsql as $$ begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, instructor_id, capacity, starts_at, ends_at, status)
  values (t53('o', n), t53('s', 1), t53('l'), t53('t', ty), t53('r'), 'Class', t53('i', coach), 2, (at || '+08')::timestamptz, (at || '+08')::timestamptz + interval '50 minutes', st);
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  select t53('s', 1), t53('o', n), t53('m', g), 'booked', 'drop_in', now() from generate_series(1, taken) g;
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at, waitlist_position)
  select t53('s', 1), t53('o', n), t53('m', 2 + g), 'waitlisted', 'drop_in', now(), g from generate_series(1, waits) g;
end $$;

insert into auth.users (id) select t53('u', n) from generate_series(1, 6) n;
insert into profiles (id, email, full_name) select t53('u', n), 'u' || n || '@1530.example', 'Person ' || n from generate_series(1, 6) n;
insert into studios (id, name, slug, timezone, currency, country, status)
select t53('s', s), 'Act Studio ' || s, '1530-act-' || s, 'Asia/Manila', 'PHP', 'PH', 'active' from generate_series(1, 2) s;
insert into studio_settings (studio_id, flex_enabled, guarantees_enabled, flex_min_bookings, opened_on) select t53('s', s), true, true, 2, '2038-02-01' from generate_series(1, 2) s;
insert into studio_staff (studio_id, user_id, email, role, status) values
  (t53('s', 1), t53('u', 1), 'u1@1530.example', 'owner', 'active'), (t53('s', 1), t53('u', 2), 'u2@1530.example', 'manager', 'active'),
  (t53('s', 1), t53('u', 3), 'u3@1530.example', 'front_desk', 'active'), (t53('s', 1), t53('u', 4), 'u4@1530.example', 'instructor', 'active'),
  (t53('s', 2), t53('u', 6), 'u6@1530.example', 'owner', 'active');
insert into locations (id, studio_id, name, is_primary) values (t53('l'), t53('s', 1), 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values (t53('r'), t53('s', 1), t53('l'), 'Room', 2);
insert into instructors (id, studio_id, display_name, status, core_classes_per_week) values
  (t53('i', 1), t53('s', 1), 'Kay One', 'active', 1), (t53('i', 2), t53('s', 1), 'Lou Two', 'active', 2), (t53('i', 3), t53('s', 1), 'Max Three', 'active', 2);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (t53('t', 1), t53('s', 1), 'FLOW', 50, 2), (t53('t', 2), t53('s', 1), 'BURN', 50, 2);
-- Max does not teach Flow.
insert into instructor_class_types (studio_id, instructor_id, class_type_id) values
  (t53('s', 1), t53('i', 1), t53('t', 1)), (t53('s', 1), t53('i', 2), t53('t', 1)), (t53('s', 1), t53('i', 3), t53('t', 2));
insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in)
select t53('m', n), t53('s', 1), 'Member', chr(64 + n), 'm' || n || '@1530.example', 'active', true from generate_series(1, 12) n;

\echo '== 1. a row only with evidence, and on the timetable'
select expect_num('no classes, no rows', t53_n(), 0);
select t53_class(1, '2038-02-17 19:00', 1, 2);
select t53_class(2, '2038-02-24 19:00', 1, 1);
select t53_class(3, '2038-03-10 19:00', 1, 1);
select t53_class(9, '2038-03-24 19:00', 1);
select expect_num('full in one week of four is not enough', t53_n(), 0);
select t53_class(4, '2038-03-03 19:00', 1, 2, 1);
select expect_num('full in two is', t53_n(), 1);
select expect_text('with its evidence', (select weeks_full || ' of ' || weeks_counted || ', ' || waited || ' waited, ' || last_full from class_extra_run(t53('s', 1), '2038-03-17 10:00+08')), '2 of 4, 1 waited, 2038-03-03');
update studio_settings set publication_enabled = true where studio_id = t53('s', 1);
select expect_num('not published yet, no row', t53_n(), 0);
insert into schedule_publications (studio_id, month, published_at) values (t53('s', 1), '2038-03-01', now());
select expect_num('published, so it shows', t53_n(), 1);
select expect_true('and it only suggests a published day', (select suggestion is null or (suggestion ->> 'date')::date < '2038-04-01' from class_extra_run(t53('s', 1), '2038-03-17 10:00+08')));
update studio_settings set publication_enabled = false where studio_id = t53('s', 1);
update class_occurrences set status = 'cancelled' where id = t53('o', 9);
select expect_num('not on the timetable any more, no row', t53_n(), 0);
update class_occurrences set status = 'scheduled', starts_at = '2038-05-05 19:00+08', ends_at = '2038-05-05 19:50+08' where id = t53('o', 9);
select expect_num('nor when it is only two months away', t53_n(), 0);
update class_occurrences set starts_at = '2038-03-24 19:00+08', ends_at = '2038-03-24 19:50+08' where id = t53('o', 9);
update studio_settings set opened_on = '2038-02-16' where studio_id = t53('s', 1);
select expect_num('a full launch week does not count', t53_n(), 0);
update studio_settings set opened_on = '2038-02-01' where studio_id = t53('s', 1);
insert into studio_closures (id, studio_id, starts_on, ends_on, reason) values (t53('c'), t53('s', 1), '2038-03-05', '2038-03-05', 'Holiday');
select expect_num('nor does a week with a closed day', t53_n(), 0);
delete from studio_closures where id = t53('c');
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, booked_at) select t53('s', 1), t53('o', 2), t53('m', 7), 'cancelled', 'drop_in', now();
select expect_num('a cancelled seat is not a taken seat', (select weeks_full from class_extra_run(t53('s', 1), '2038-03-17 10:00+08')), 2);

\echo '== 2. the class it suggests'
select expect_true('outside the hours the studio teaches, no idea', (select suggestion is null from class_extra_run(t53('s', 1), '2038-03-17 10:00+08')));
select t53_class(20, '2038-03-24 21:00', 2, 0, 0, 3);
select expect_text('the hour after, its own coach', t53_idea(), '2038-03-24 20:00 Kay');
select expect_text('flex, with the capacity', (select (suggestion ->> 'tier') || ' ' || (suggestion ->> 'capacity') from class_extra_run(t53('s', 1), '2038-03-17 10:00+08')), 'flex 2');
select expect_num('and how big that week is now', (select (suggestion ->> 'week_classes')::int from class_extra_run(t53('s', 1), '2038-03-17 10:00+08')), 2);
select expect_num('suggesting makes no class', (select count(*) from class_occurrences where studio_id = t53('s', 1)), 6);
select t53_class(21, '2038-03-24 17:00', 2, 0, 0, 3);
select t53_class(22, '2038-04-07 20:00', 2, 0, 0, 3);
select expect_text('taken in a later week, so the hour before', t53_idea(), '2038-03-24 18:00 Kay');
update class_occurrences set starts_at = '2038-03-24 18:10+08', ends_at = '2038-03-24 18:50+08' where id = t53('o', 21);
select t53_class(23, '2038-03-24 17:00', 2, 0, 0, 3);
select expect_true('any overlap is a class there already', t53_idea() is null);
select t53_class(24, '2038-03-25 18:00', 2, 0, 0, 3);
select t53_class(25, '2038-03-25 20:00', 2, 0, 0, 3);
select expect_text('both hours taken, so the same hour on the next day', t53_idea(), '2038-03-25 19:00 Kay');
insert into instructor_availability (studio_id, instructor_id, exception_date, is_available) values (t53('s', 1), t53('i', 1), '2038-03-25', false);
select expect_text('its coach is away, so one who teaches it and is free', t53_idea(), '2038-03-25 19:00 Lou');
delete from instructor_class_types where instructor_id = t53('i', 2);
select expect_true('nobody who teaches it is free, so no idea', t53_idea() is null);
select expect_num('but the evidence still shows', t53_n(), 1);
insert into instructor_class_types (studio_id, instructor_id, class_type_id) values (t53('s', 1), t53('i', 2), t53('t', 1));
delete from instructor_availability where instructor_id = t53('i', 1);
insert into studio_closures (id, studio_id, starts_on, ends_on, reason) values (t53('c'), t53('s', 1), '2038-03-25', '2038-03-25', 'Holiday');
select expect_true('never on a closed day', t53_idea() is distinct from '2038-03-25 19:00 Kay');
delete from studio_closures where id = t53('c');
update class_occurrences set guarantee_tier = 'core' where id = t53('o', 9);
update studio_settings set flex_enabled = false where studio_id = t53('s', 1);
select expect_text('with flex off it would be core, so a coach with room in the budget', t53_idea(), '2038-03-25 19:00 Lou');
update studio_settings set flex_enabled = true where studio_id = t53('s', 1);

\echo '== 3. nothing is added until it is approved, and who may'
select expect_num('owner and manager read it', (select count(*) from unnest(array[1, 2]) w where jsonb_typeof(t53_as(w, format('select class_extras(%L)', t53('s', 1)))) = 'array'), 2);
select expect_num('front desk, coach, stranger and another owner do not', (select count(*) from unnest(array[3, 4, 5, 6]) w where t53_as(w, format('select class_extras(%L)', t53('s', 1))) ->> 'err' = 'PT403'), 4);
select expect_num('still no new class', (select count(*) from class_occurrences where studio_id = t53('s', 1) and starts_at = '2038-03-25 19:00+08'), 0);
create or replace function t53_add(who int) returns jsonb language sql as $$
  select t53_as(who, format('select create_occurrence(%L, %L, %L, %L, %L, null, 2, %L, 2)', t53('s', 1), t53('t', 1), '2038-03-25 19:00+08', '2038-03-25 19:50+08', t53('i', 1), 'flex')) $$;
select expect_text('the front desk cannot approve it', t53_add(3) ->> 'err', 'PT403');
select expect_text('the owner can', t53_add(1) ->> 'ok', 'true');
select expect_text('as a flex class', (select guarantee_tier::text from class_occurrences where studio_id = t53('s', 1) and starts_at = '2038-03-25 19:00+08'), 'flex');
select expect_true('and that time is not suggested again', t53_idea() is distinct from '2038-03-25 19:00 Kay');
select expect_text('a second one there is refused', t53_add(1) ->> 'reason', 'room_busy');

\echo '== 4. who an email to a group reaches'
update members set marketing_opt_in = false where id = t53('m', 4);
update members set marketing_unsubscribed_at = now(), marketing_opt_in = false where id = t53('m', 5);
update members set email = '' where id = t53('m', 6);
update members set email_status = 'bounced' where id = t53('m', 7);
update members set is_test_account = true where id = t53('m', 8);
insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in) values (t53('m', 99), t53('s', 2), 'Else', 'Where', 'm99@1530.example', 'active', true);
create or replace function t53_ids() returns uuid[] language sql stable as $$ select array_agg(id order by id) from members where id in (select t53('m', n) from generate_series(1, 8) n) or id = t53('m', 99) $$;
create or replace function t53_why(n int) returns text language sql stable as $$ select coalesce(reason, 'gets it') from group_email_check_run(t53('s', 1), t53_ids()) where member_id = t53('m', n) $$;
select expect_text('said yes to news', t53_why(1), 'gets it');
select expect_text('never said yes', t53_why(4), 'did not say yes to news');
select expect_text('unsubscribed', t53_why(5), 'unsubscribed');
select expect_text('no address', t53_why(6), 'no email address');
select expect_text('bounces', t53_why(7), 'their email bounces');
select expect_text('a test account', t53_why(8), 'test account');
select expect_true('another studio''s member is not there at all', t53_why(99) is null);
select expect_num('opening lists all eight', (select jsonb_array_length(t53_as(2, format('select retention_group_open(%L, %L, %L)', t53('s', 1), t53_ids(), 'lapsed')) -> 'people')), 8);
select expect_num('only owners and managers open it', (select count(*) from unnest(array[3, 4, 5, 6]) w where t53_as(w, format('select retention_group_open(%L, %L, %L)', t53('s', 1), t53_ids(), 'lapsed')) ->> 'err' = 'PT403'), 4);
select expect_num('opening saves and sends nothing', (select count(*) from campaigns where studio_id = t53('s', 1)) + (select count(*) from notifications where studio_id = t53('s', 1) and template_key = 'campaign'), 0);

\echo '== 5. the test, then approve and send'
create or replace function t53_send(who int, n int, ids uuid[]) returns jsonb language sql as $$
  select t53_as(who, format('select retention_group_send(%L, %L, %L, %L, %L, %L, %L, %L, true, null)', t53('z', n), t53('s', 1), 'at_risk', ids, '{first_name}, hello', 'Hi', '<p>Hi</p>', 'Hi')) $$;
select expect_text('a test goes out', t53_as(2, format('select retention_group_test(%L, %L, %L, %L)', t53('s', 1), 'Hello', '<p>Hi</p>', 'Hi')) ->> 'ok', 'true');
select expect_text('to the person signed in only', (select string_agg(payload ->> 'to_email', ',') from notifications where studio_id = t53('s', 1) and template_key = 'campaign'), 'u2@1530.example');
select expect_num('and is no campaign', (select count(*) from campaigns where studio_id = t53('s', 1)), 0);
select expect_num('front desk, coach, stranger and another owner cannot test or send', (select count(*) from unnest(array[3, 4, 5, 6]) w
  where t53_as(w, format('select retention_group_test(%L, %L, %L, %L)', t53('s', 1), 'Hello', '<p>Hi</p>', 'Hi')) ->> 'err' = 'PT403' and t53_send(w, 1, t53_ids()) ->> 'err' = 'PT403'), 4);
insert into member_tasks (studio_id, member_id, kind, status, suggested_message) values (t53('s', 1), t53('m', 1), 'at_risk', 'open', 'Say hello');
select expect_text('nobody who can have it, nothing sent', t53_send(1, 9, array[t53('m', 4), t53('m', 5)]) ->> 'err', 'PT409');
select expect_num('and nothing left behind', (select count(*) from campaigns where studio_id = t53('s', 1)), 0);
select expect_text('approved', t53_send(1, 1, t53_ids()) ->> 'count', '3');
select expect_num('three emails queued, to the ones who said yes', (select count(*) from notifications where studio_id = t53('s', 1) and template_key = 'campaign' and member_id in (t53('m', 1), t53('m', 2), t53('m', 3)) and payload ->> 'unsubscribe_url' like '%/unsubscribe/%'), 3);
select expect_num('and to nobody else', (select count(*) from notifications where studio_id = t53('s', 1) and template_key = 'campaign' and member_id is not null), 3);
select expect_text('listed as a one-off email, by its group', (select status || ' ' || picked_group || ' ' || recipient_count || ' ' || audience::text from campaigns where id = t53('z', 1)), 'sending at_risk 3 {}');
select expect_num('with its recipients', (select count(*) from campaign_recipients where campaign_id = t53('z', 1)), 3);
select expect_num('each marked as contacted', (select count(*) from member_contacts where studio_id = t53('s', 1) and situation = 'at_risk' and method = 'email'), 3);
select expect_text('and the open task too', (select status from member_tasks where member_id = t53('m', 1) and kind = 'at_risk'), 'contacted');
select expect_text('a second tap sends nothing', t53_send(1, 1, t53_ids()) ->> 'err', 'PT409');
select expect_num('still three', (select count(*) from notifications where studio_id = t53('s', 1) and template_key = 'campaign' and member_id is not null), 3);
select expect_num('one audit row', (select count(*) from audit_logs where studio_id = t53('s', 1) and action = 'campaign.sent_to_picked'), 1);
select expect_text('an unknown group is refused', t53_as(1, format('select retention_group_send(%L, %L, %L, %L, %L, %L, %L, %L)', t53('z', 3), t53('s', 1), 'all', t53_ids(), 'a', 'b', 'c', 'd')) ->> 'err', 'PT400');

\echo '== 6. the surface'
select expect_num('nothing new for a visitor', (select count(*) from pg_proc where proname in ('class_extra_run', 'class_extras', 'group_email_check_run', 'retention_group_open', 'retention_group_test', 'retention_group_send') and has_function_privilege('anon', oid, 'execute')), 0);
select expect_num('the inner two are closed to everyone signed in', (select count(*) from pg_proc where proname in ('class_extra_run', 'group_email_check_run') and has_function_privilege('authenticated', oid, 'execute')), 0);
\echo 'retention_actions_test: done'
