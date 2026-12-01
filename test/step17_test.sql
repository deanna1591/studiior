-- =============================================================================
-- Step 17: Decision 125 (website chat widget lands in Messages) and Decision
-- 100 (c) (staff never hit the booking cut-off). UUID space 1250, checked free.
-- After `supabase db reset`. The alarm (123 (b)) is in schedule_never_fails_test.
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

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at) values
  ('12500000-0000-0000-0000-0000000000a1', 'own@1250.example', now()),   -- owner
  ('12500000-0000-0000-0000-0000000000a2', 'ivy@1250.example', now()),   -- member with a login
  ('12500000-0000-0000-0000-0000000000a3', 'fd@1250.example',  now());   -- front desk
insert into profiles (id, email, full_name) values
  ('12500000-0000-0000-0000-0000000000a1','own@1250.example','Olga Owner'),
  ('12500000-0000-0000-0000-0000000000a2','ivy@1250.example','Ivy Member'),
  ('12500000-0000-0000-0000-0000000000a3','fd@1250.example','Fred Desk');
insert into studios (id, name, slug, timezone, currency, country, status, contact_email) values
  ('12500000-0000-0000-0000-000000000001','Chat A','chat-a','Asia/Manila','PHP','PH','active','hello@chat-a.example'),
  ('12500000-0000-0000-0000-000000000002','Chat B','chat-b','Asia/Manila','PHP','PH','active',null);
insert into studio_settings (studio_id, messages_enabled, website_chat_enabled, require_waiver,
                             booking_cutoff_minutes, max_unpaid_bookings, checkin_window_enforced) values
  ('12500000-0000-0000-0000-000000000001', true, true, false, 120, 5, false),
  ('12500000-0000-0000-0000-000000000002', true, false, false, 0, 5, false);
insert into locations (id, studio_id, name, is_primary) values
  ('12500000-0000-0000-0000-00000000000a','12500000-0000-0000-0000-000000000001','Main',true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('12500000-0000-0000-0000-0000000000e1','12500000-0000-0000-0000-000000000001','12500000-0000-0000-0000-0000000000a1','own@1250.example','owner','active'),
  ('12500000-0000-0000-0000-0000000000e3','12500000-0000-0000-0000-000000000001','12500000-0000-0000-0000-0000000000a3','fd@1250.example','front_desk','active');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('12500000-0000-0000-0000-0000000000b1','12500000-0000-0000-0000-000000000001','12500000-0000-0000-0000-0000000000a2','Ivy','Member','ivy.member@gmail.com','active'),
  ('12500000-0000-0000-0000-0000000000b2','12500000-0000-0000-0000-000000000001',null,'Lou','Lead','lou@1250.example','lead');

-- =============================================================================
-- 1. A new email creates a lead and a thread with the website source and page.
-- =============================================================================
create temp table r (k text, v jsonb);
grant all on r to anon, authenticated;
set role anon;
insert into r select 'new', website_message_begin('chat-a', 'Nina', 'Nina.New@1250.example', '0917 123 4567',
  'Do you have beginner classes?', 'https://chat-a.example/schedule', null);
reset role;
select expect_true('1.1 a new email is ok', ((select v from r where k='new') ->> 'ok')::boolean);
select expect_text('1.2 no member data comes back: only ok and app_login',
  (select string_agg(k, ',' order by k) from jsonb_object_keys((select v from r where k='new')) k), 'app_login,ok');
select expect_text('1.3 a lead is created with source website_chat',
  (select status::text || '/' || source || '/' || first_name from members
    where studio_id = '12500000-0000-0000-0000-000000000001' and email = 'nina.new@1250.example'), 'lead/website_chat/Nina');
select expect_text('1.4 the message keeps its source, page, email and phone as given',
  (select t.source || ' ' || t.page_url || ' ' || t.given_email || ' ' || t.given_phone || ' ' || t.sender_kind
     from thread_messages t join message_threads th on th.id = t.thread_id
     join members m on m.id = th.member_id where m.email = 'nina.new@1250.example'),
  'website https://chat-a.example/schedule nina.new@1250.example 0917 123 4567 member');
select expect_num('1.5 the owner is told once (website_message_to_studio)',
  (select count(*) from notifications where studio_id = '12500000-0000-0000-0000-000000000001'
     and template_key = 'website_message_to_studio'), 1);
select expect_true('1.6 the owner email renders with nothing stripped and the right subject',
  (select o.subject = 'New website message from Nina' and coalesce(array_length(o.stripped, 1), 0) = 0
     from notifications n, render_notification(n.id) o
    where n.studio_id = '12500000-0000-0000-0000-000000000001' and n.template_key = 'website_message_to_studio'));

-- =============================================================================
-- 2. A known member's email (a Gmail dots variant) lands in their own thread.
-- =============================================================================
set role anon;
insert into r select 'known', website_message_begin('chat-a', 'Ivy', 'ivy.mem.ber+site@gmail.com', null,
  'Can I freeze my plan?', 'https://chat-a.example/', null);
reset role;
select expect_true('2.1 the member''s login is reported (for the second success line)',
  ((select v from r where k='known') ->> 'app_login')::boolean);
select expect_num('2.2 no second member is created for a known person',
  (select count(*) from members where studio_id = '12500000-0000-0000-0000-000000000001' and normalize_email_key(email) = normalize_email_key('ivymember@gmail.com')), 1);
select expect_num('2.3 it is in Ivy''s own thread',
  (select count(*) from thread_messages t join message_threads th on th.id = t.thread_id
    where th.member_id = '12500000-0000-0000-0000-0000000000b1' and t.source = 'website'), 1);

-- =============================================================================
-- 3. Refusals: each with its sentence, and nothing written by a refusal.
-- =============================================================================
set role anon;
insert into r select 'honeypot', website_message_begin('chat-a', 'Bot', 'bot@1250.example', null, 'hi', null, 'http://spam');
insert into r select 'noname', website_message_begin('chat-a', ' ', 'x@1250.example', null, 'hi', null, null);
insert into r select 'bademail', website_message_begin('chat-a', 'X', 'x@', null, 'hi', null, null);
insert into r select 'nomsg', website_message_begin('chat-a', 'X', 'x@1250.example', null, '  ', null, null);
insert into r select 'long', website_message_begin('chat-a', 'X', 'x@1250.example', null, repeat('a', 2001), null, null);
insert into r select 'badphone', website_message_begin('chat-a', 'X', 'x@1250.example', 'call me', 'hi', null, null);
insert into r select 'widgetoff', website_message_begin('chat-b', 'X', 'x@1250.example', null, 'hi', null, null);
insert into r select 'nostudio', website_message_begin('nope', 'X', 'x@1250.example', null, 'hi', null, null);
reset role;
select expect_text('3.1 honeypot', (select v ->> 'reason' from r where k='honeypot'), 'That didn''t send.');
select expect_num('3.1b a honeypot writes no member', (select count(*) from members where email = 'bot@1250.example'), 0);
select expect_text('3.2 no first name', (select v ->> 'reason' from r where k='noname'), 'Please add your first name.');
select expect_text('3.3 bad email', (select v ->> 'reason' from r where k='bademail'), 'Please check your email address.');
select expect_text('3.4 no message', (select v ->> 'reason' from r where k='nomsg'), 'Please write a message.');
select expect_text('3.5 over 2000', (select v ->> 'reason' from r where k='long'), 'Keep your message to 2000 characters or fewer.');
select expect_text('3.6 bad phone', (select v ->> 'reason' from r where k='badphone'), 'Please check your phone number.');
select expect_text('3.7 widget off', (select v ->> 'reason' from r where k='widgetoff'), 'Messages are off for this studio.');
select expect_text('3.8 unknown studio', (select v ->> 'reason' from r where k='nostudio'), 'This studio is not taking messages here.');
select expect_text('3.9 a refusal returns only ok and reason',
  (select string_agg(k, ',' order by k) from jsonb_object_keys((select v from r where k='noname')) k), 'ok,reason');
update studio_settings set messages_enabled = false where studio_id = '12500000-0000-0000-0000-000000000002';
update studio_settings set website_chat_enabled = true where studio_id = '12500000-0000-0000-0000-000000000002';
set role anon;
insert into r select 'msgoff', website_message_begin('chat-b', 'X', 'x@1250.example', null, 'hi', null, null);
reset role;
select expect_text('3.10 messages off', (select v ->> 'reason' from r where k='msgoff'), 'Messages are off for this studio.');
-- Rate limit: 3 an email in ten minutes, then the sentence.
set role anon;
select website_message_begin('chat-a', 'Rae', 'rae@1250.example', null, 'one', null, null);
select website_message_begin('chat-a', 'Rae', 'rae@1250.example', null, 'two', null, null);
select website_message_begin('chat-a', 'Rae', 'rae@1250.example', null, 'three', null, null);
insert into r select 'rate', website_message_begin('chat-a', 'Rae', 'rae@1250.example', null, 'four', null, null);
reset role;
select expect_text('3.11 over the rate limit', (select v ->> 'reason' from r where k='rate'),
  'Too many messages right now. Please try again in a few minutes.');
select expect_num('3.12 the fourth message was not stored',
  (select count(*) from thread_messages t join message_threads th on th.id = t.thread_id
     join members m on m.id = th.member_id where m.email = 'rae@1250.example'), 3);
-- Per IP hash: 5 from one address (different emails), then the sentence.
select set_config('request.headers', '{"x-forwarded-for":"203.0.113.9, 10.0.0.1"}', false);
set role anon;
select website_message_begin('chat-a', 'Ip', 'ip' || g || '@1250.example', null, 'hi', null, null) from generate_series(1, 5) g;
insert into r select 'iprate', website_message_begin('chat-a', 'Ip', 'ip6@1250.example', null, 'hi', null, null);
reset role;
select set_config('request.headers', '', false);
select expect_text('3.13 over the per-IP limit', (select v ->> 'reason' from r where k='iprate'),
  'Too many messages right now. Please try again in a few minutes.');
select expect_true('3.14 only the hash of the address is kept',
  (select bool_and(ip_hash ~ '^[0-9a-f]{64}$' and ip_hash <> '203.0.113.9') from website_chat_checks
    where ip_hash is not null));

-- =============================================================================
-- 4. Staff side: the website source on the list, the unread pill, the details.
-- =============================================================================
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"12500000-0000-0000-0000-0000000000a3","role":"authenticated"}', false);
select expect_num('4.1 the Website filter counts the website threads',
  (select count(*) from jsonb_array_elements(staff_message_threads('12500000-0000-0000-0000-000000000001')) x
    where x ->> 'latest_source' = 'website'),
  (select count(distinct th.id) from message_threads th where th.studio_id = '12500000-0000-0000-0000-000000000001'
     and th.last_message_at is not null));
select expect_true('4.2 the unread pill counts website messages',
  (select unread_messages >= 3 from staff_bootstrap() where studio_id = '12500000-0000-0000-0000-000000000001'));
select expect_text('4.3 the thread carries the website details',
  (select x ->> 'source' || ' ' || (x ->> 'page_url') || ' ' || (x ->> 'given_name')
     from message_threads th, jsonb_array_elements(staff_message_thread(th.id) -> 'messages') x
     join members m on true
    where m.email = 'nina.new@1250.example' and th.member_id = m.id limit 1),
  'website https://chat-a.example/schedule Nina');

-- =============================================================================
-- 5. Replies by email: a lead with no login, and a member whose message came
--    from the website, get website_message_reply; an app member gets the
--    ordinary notice.
-- =============================================================================
select staff_send_message((select th.id from message_threads th join members m on m.id = th.member_id
                            where m.email = 'nina.new@1250.example'), 'Yes, Reformer Beginners on Saturdays.');
select staff_send_message((select id from message_threads where member_id = '12500000-0000-0000-0000-0000000000b1'),
                          'Yes, from Account, Plan.');
reset role;
select set_config('request.jwt.claims', '', false);
select expect_num('5.1 the lead (no login) is emailed the reply',
  (select count(*) from notifications n join members m on m.id = n.member_id
    where m.email = 'nina.new@1250.example' and n.template_key = 'website_message_reply'), 1);
select expect_num('5.2 the member whose message came from the website is emailed too',
  (select count(*) from notifications where member_id = '12500000-0000-0000-0000-0000000000b1'
     and template_key = 'website_message_reply'), 1);
select expect_true('5.3 the reply email: subject, the reply in full, Reply-To the studio contact email',
  (select o.subject = 'Re: your message to Chat A' and o.text_body like '%Yes, Reformer Beginners on Saturdays.%'
          and o.reply_to = 'hello@chat-a.example' and coalesce(array_length(o.stripped, 1), 0) = 0
     from notifications n join members m on m.id = n.member_id, render_notification(n.id) o
    where m.email = 'nina.new@1250.example' and n.template_key = 'website_message_reply'));
select expect_true('5.4 inbound off: no reply address added',
  (select payload ->> 'reply_to_extra' is null from notifications n join members m on m.id = n.member_id
    where m.email = 'nina.new@1250.example' and n.template_key = 'website_message_reply'));
-- The member with a login also sees it in the app.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"12500000-0000-0000-0000-0000000000a2","role":"authenticated"}', false);
select expect_true('5.5 the member with a login sees the reply in the app',
  exists (select 1 from jsonb_array_elements(member_messages('12500000-0000-0000-0000-000000000001') -> 'messages') x
           where x ->> 'body' = 'Yes, from Account, Plan.' and x ->> 'sender_kind' = 'staff'));
-- Ivy now writes from the app; the next reply is the ordinary notice.
select member_send_message('12500000-0000-0000-0000-000000000001', 'Thanks!');
select set_config('request.jwt.claims', '{"sub":"12500000-0000-0000-0000-0000000000a3","role":"authenticated"}', false);
select staff_send_message((select id from message_threads where member_id = '12500000-0000-0000-0000-0000000000b1'), 'You are welcome.');
reset role;
select set_config('request.jwt.claims', '', false);
select expect_num('5.6 an app message gets the ordinary in-app notice',
  (select count(*) from notifications where member_id = '12500000-0000-0000-0000-0000000000b1'
     and template_key = 'message_to_member'), 1);
-- With the inbound domain set, the reply carries the thread's reply address,
-- and delivery sends the studio's address and that one as a Reply-To list.
update notification_config set value = 'reply.example.test' where key = 'inbound_reply_domain';
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"12500000-0000-0000-0000-0000000000a3","role":"authenticated"}', false);
select staff_send_message((select th.id from message_threads th join members m on m.id = th.member_id
                            where m.email = 'nina.new@1250.example'), 'Book here when you like.');
reset role;
select set_config('request.jwt.claims', '', false);
select expect_true('5.7 inbound on: the reply address is reply+{token}@ the inbound domain',
  (select n.payload ->> 'reply_to_extra' = 'reply+' || th.reply_token || '@reply.example.test'
     from notifications n join members m on m.id = n.member_id
     join message_threads th on th.member_id = m.id
    where m.email = 'nina.new@1250.example' and n.template_key = 'website_message_reply'
      and n.payload ->> 'message' = 'Book here when you like.'));
select expect_text('5.8 each address in the Reply-To list is named the same way',
  (select string_agg(resend_reply_to('Chat A', btrim(a)), ' | ')
     from unnest(string_to_array('hello@chat-a.example, reply+abc@reply.example.test', ',')) a),
  'Chat A <hello@chat-a.example> | Chat A <reply+abc@reply.example.test>');

-- =============================================================================
-- 6. An email reply comes back into the thread (and only from the person).
-- =============================================================================
insert into resend_webhook_inbox (event_type, provider_message_id, email, raw)
select 'email.received', 'in-1', 'Nina <nina.new@1250.example>',
       jsonb_build_object('type', 'email.received', 'data', jsonb_build_object(
         'from', 'Nina <nina.new@1250.example>',
         'to', jsonb_build_array('reply+' || th.reply_token || '@reply.example.test'),
         'text', E'Great, see you Saturday!\n\nOn Mon, 1 Dec 2026, Chat A wrote:\n> Book here when you like.'))
  from message_threads th join members m on m.id = th.member_id where m.email = 'nina.new@1250.example';
insert into resend_webhook_inbox (event_type, provider_message_id, email, raw)
select 'email.received', 'in-2', 'mallory@1250.example',
       jsonb_build_object('type', 'email.received', 'data', jsonb_build_object(
         'from', 'mallory@1250.example',
         'to', jsonb_build_array('reply+' || th.reply_token || '@reply.example.test'),
         'text', 'Not from the member.'))
  from message_threads th join members m on m.id = th.member_id where m.email = 'nina.new@1250.example';
select expect_text('6.1 the sweep stores one and drops one', sweep_inbound_replies()::text, '{"stored": 1, "dropped": 1}');
select expect_text('6.2 stored as a member message with source email, the quoted history cut',
  (select t.sender_kind || '/' || t.source || '/' || t.body from thread_messages t
     join message_threads th on th.id = t.thread_id join members m on m.id = th.member_id
    where m.email = 'nina.new@1250.example' and t.source = 'email'),
  'member/email/Great, see you Saturday!');
select expect_num('6.3 the inbox is emptied of both', (select count(*) from resend_webhook_inbox where event_type = 'email.received'), 0);
update notification_config set value = '' where key = 'inbound_reply_domain';

-- =============================================================================
-- 7. Decision 100 (c): staff never hit the booking cut-off; members do.
-- =============================================================================
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('12500000-0000-0000-0000-0000000000c1','12500000-0000-0000-0000-000000000001','Reformer',50,6);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('12500000-0000-0000-0000-00000000b0a1','12500000-0000-0000-0000-000000000001','12500000-0000-0000-0000-00000000000a','Room 1',6);
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, name, starts_at, ends_at, capacity, status)
values ('12500000-0000-0000-0000-0000000c0001','12500000-0000-0000-0000-000000000001','12500000-0000-0000-0000-0000000000c1',
        '12500000-0000-0000-0000-00000000b0a1','12500000-0000-0000-0000-00000000000a','Reformer Flow',
        now() + interval '60 minutes', now() + interval '110 minutes', 6, 'scheduled');
-- The member's own booking inside the 120-minute cut-off still refuses.
set role authenticated;
select set_config('request.jwt.claims', '{"sub":"12500000-0000-0000-0000-0000000000a2","role":"authenticated"}', false);
select expect_text('7.1 a member inside the cut-off is refused',
  (select failure_reason from book_class('12500000-0000-0000-0000-0000000c0001',
     '12500000-0000-0000-0000-0000000000b1', 'member')), 'past_booking_cutoff');
-- The front desk adds Lou inside the cut-off (the Armie case): it books.
select set_config('request.jwt.claims', '{"sub":"12500000-0000-0000-0000-0000000000a3","role":"authenticated"}', false);
insert into r select 'sb', staff_book_member('12500000-0000-0000-0000-0000000000b2',
  '12500000-0000-0000-0000-0000000c0001', '{"kind":"drop_in_later"}'::jsonb);
reset role;
select set_config('request.jwt.claims', '', false);
select expect_true('7.2 the roster add inside the cut-off succeeds', ((select v from r where k='sb') ->> 'ok')::boolean);
select expect_num('7.3 Lou holds the seat',
  (select count(*) from bookings where occurrence_id = '12500000-0000-0000-0000-0000000c0001'
     and member_id = '12500000-0000-0000-0000-0000000000b2' and status = 'booked'), 1);
select expect_true('7.4 the normal audit row, marked inside the cut-off',
  (select (after ->> 'inside_cutoff')::boolean from audit_logs
    where action = 'booking.booked_by_staff' and entity_id = '12500000-0000-0000-0000-0000000000b2'
    order by created_at desc limit 1));
select expect_true('7.5 the staff flag does not outlive the add',
  coalesce(current_setting('studiior.staff_add', true), '') = '');

-- =============================================================================
-- 8. The anon surface is EXACTLY SIXTEEN, naming website_message_begin.
-- =============================================================================
select expect_num('8.1 anon surface is exactly sixteen (suite helpers excluded)',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%'), 16);
select expect_true('8.2 website_message_begin is anon',
  has_function_privilege('anon', 'website_message_begin(text,text,text,text,text,text,text)', 'execute'));
select expect_true('8.3 the sweep, the rate log and the checks reader are not anon',
  not has_function_privilege('anon', 'sweep_inbound_replies()', 'execute')
  and not has_function_privilege('anon', 'public_schedule_checks_recent(uuid)', 'execute')
  and not has_table_privilege('anon', 'website_chat_checks', 'select'));

select 'step17_test: ALL PASSED' as result;
