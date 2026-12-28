-- =============================================================================
-- Decisions 134 (l) and 134 (m) — Staff can remind creators to submit, and can
-- email creators from the Creators page. UUID space c134d.
--
--   1. Who owes what: fix, post, insights or nothing.
--   2. Remind and Remind all: the reminder that fits, "is due" and "was due",
--      the link that opens at the form, one a day counting the automatic one,
--      permissions, the audit row.
--   3. The opt-out: the one-tap link kept on the application, the member's
--      marketing consent untouched, reminders still reach an opted-out creator.
--   4. Every audience, withdrawn and not-selected left out unless ticked, a
--      member who never applied never reachable.
--   5. The open month, and the refusal when there is none.
--   6. Drafts, the test send, the send, the link for a creator who never signed
--      in, the optional push, the limits (one a day per creator, three a day
--      per studio), the history, the audit row.
--   7. RLS, grants, templates; anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
-- Decision 134 (p): this suite covers the rounds with an insights step, whatever
-- today is. The links-only rounds are in test/creator_numbers_test.sql.
alter table creator_campaigns alter column links_only_from set default date '2099-01-01';

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label; else raise exception 'WRONG  %  expected true', label; end if; end $$;
create or replace function t134d_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134d_anon(sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
-- A studio-local day offset and clock time, as timestamptz.
create or replace function t134d_at(p_days int, p_time time) returns timestamptz language sql as $$
  select (((now() at time zone 'Asia/Manila')::date + p_days) + p_time) at time zone 'Asia/Manila' $$;
create or replace function t134d_mem(p_app uuid) returns uuid language sql as $$
  select member_id from creator_applicants where id = p_app $$;
revoke all on function t134d_as(text, text), t134d_anon(text), t134d_at(int, time), t134d_mem(uuid) from public, anon, authenticated;

\set S '''c134d000-0000-0000-0000-000000000001'''
\set S2 '''c134d000-0000-0000-0000-000000000002'''
\set OWN '''c134d000-0000-0000-0000-0000000000a1'''
\set DESK '''c134d000-0000-0000-0000-0000000000a2'''
\set OUT '''c134d000-0000-0000-0000-0000000000a3'''
\set OWN2 '''c134d000-0000-0000-0000-0000000000a4'''
\set R '''c134d000-0000-0000-0000-00000000ae01'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134d000-0000-0000-0000-0000000000a1', 'c134d-own@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000a2', 'c134d-desk@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000a3', 'c134d-out@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000a4', 'c134d-own2@example.com', now()),
  ('c134d000-0000-0000-0000-0000000000e2', 'c134d-a2@creator.example', now()),
  ('c134d000-0000-0000-0000-0000000000e3', 'c134d-a3@creator.example', now()),
  ('c134d000-0000-0000-0000-0000000000e4', 'c134d-a4@creator.example', now()),
  ('c134d000-0000-0000-0000-0000000000e5', 'c134d-a5@creator.example', now()),
  ('c134d000-0000-0000-0000-0000000000e6', 'c134d-a6@creator.example', now()),
  ('c134d000-0000-0000-0000-0000000000e7', 'c134d-a7@creator.example', now()),
  ('c134d000-0000-0000-0000-0000000000e8', 'c134d-a8@creator.example', now()),
  ('c134d000-0000-0000-0000-0000000000e9', 'c134d-a9@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134d000%';
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Creator Outreach Studio', 'c134d-s', 'Asia/Manila', 'PHP', 'active'),
  (:S2, 'Another Studio', 'c134d-t', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes) values
  (:S, false, '12h', 60, 0), (:S2, false, '12h', 60, 0);
insert into locations (id, studio_id, name, is_primary) values ('c134d000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134d000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134d-own@example.com', 'owner', 'active'),
  ('c134d000-0000-0000-0000-0000000aa0a2', :S, :DESK, 'c134d-desk@example.com', 'front_desk', 'active'),
  ('c134d000-0000-0000-0000-0000000aa0a4', :S2, :OWN2, 'c134d-own2@example.com', 'owner', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134d000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
-- R: a member who never applied. She said yes to news and has her own unsubscribe link.
insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in) values
  (:R, :S, 'Rae', 'Regular', 'c134d-rae@example.com', 'active', true);

create temp table t134d_c as
select (t134d_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S,
          '{"name":"Collab","deliverables":["reel"],"posting_days":7,"insights_days":7,"selection_day":5}')) ->> 'id')::uuid as id;
grant select on t134d_c to authenticated;
-- Due the next day, and a selection day no session three days back can reach.
update creator_campaigns set posting_days = 1, insights_days = 1, selection_day = 28 where id = (select id from t134d_c);

insert into creator_applicants (id, studio_id, campaign_id, name, email, instagram_handle)
select ('c134d000-0000-0000-0000-0000000f00' || lpad(n::text, 2, '0'))::uuid, :S, (select id from t134d_c),
       'A' || n || ' Creator', 'c134d-a' || n || '@creator.example', '@a' || n
  from generate_series(1, 12) n;
\set A1 '''c134d000-0000-0000-0000-0000000f0001'''
\set A2 '''c134d000-0000-0000-0000-0000000f0002'''
\set A3 '''c134d000-0000-0000-0000-0000000f0003'''
\set A4 '''c134d000-0000-0000-0000-0000000f0004'''
\set A5 '''c134d000-0000-0000-0000-0000000f0005'''
\set A6 '''c134d000-0000-0000-0000-0000000f0006'''
\set A7 '''c134d000-0000-0000-0000-0000000f0007'''
\set A8 '''c134d000-0000-0000-0000-0000000f0008'''
\set A9 '''c134d000-0000-0000-0000-0000000f0009'''
\set A10 '''c134d000-0000-0000-0000-0000000f0010'''
\set A11 '''c134d000-0000-0000-0000-0000000f0011'''
\set A12 '''c134d000-0000-0000-0000-0000000f0012'''
select expect_text('0 fixture: eleven creators invited (the twelfth stays imported)',
  (select x ->> 'sent' from (select t134d_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     array[:A1, :A2, :A3, :A4, :A5, :A6, :A7, :A8, :A9, :A10, :A11]::uuid[])) x) y), '11');
-- A2 to A9 have signed in; A1 never has.
update members m set user_id = u.id
  from auth.users u where lower(m.email) = lower(u.email) and m.studio_id = :S and u.email like 'c134d-a%';
update members set first_name = 'Ann<b>' where id = t134d_mem(:A1);
update members set marketing_opt_in = true where id = t134d_mem(:A2);

create or replace function t134d_session(p_id text, p_at timestamptz) returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, starts_at, ends_at,
                                 capacity, status, staffing, name, creator_campaign_id, hidden_from_members)
  values (p_id::uuid, 'c134d000-0000-0000-0000-000000000001', 'c134d000-0000-0000-0000-00000000000a',
          'c134d000-0000-0000-0000-00000000cc01', p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned',
          'Creator session', (select id from t134d_c), true);
  return p_id::uuid;
end $$;
create or replace function t134d_book(p_id text, p_occ text, p_app uuid, p_status text) returns uuid language plpgsql as $$
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (p_id::uuid, 'c134d000-0000-0000-0000-000000000001', p_occ::uuid, t134d_mem(p_app), p_status::booking_status, 'comp', now());
  update memberships set credits_remaining = case when p_status = 'cancelled' then 1 else 0 end
   where id = (select tryout_membership_id from creator_applicants where id = p_app);
  return p_id::uuid;
end $$;
revoke all on function t134d_session(text, timestamptz), t134d_book(text, text, uuid, text) from public, anon, authenticated;

-- Two sessions next week with seats (the open month), and three that ran.
select t134d_session('c134d000-0000-0000-0000-0000000c0001', t134d_at(5, '10:00'));
select t134d_session('c134d000-0000-0000-0000-0000000c0002', t134d_at(5, '12:00'));
select t134d_session('c134d000-0000-0000-0000-0000000c0003', t134d_at(-3, '10:00'));
select t134d_session('c134d000-0000-0000-0000-0000000c0004', t134d_at(-1, '10:00'));
select t134d_book('c134d000-0000-0000-0000-0000000b0003', 'c134d000-0000-0000-0000-0000000c0001', :A3, 'booked');
select t134d_book('c134d000-0000-0000-0000-0000000b0004', 'c134d000-0000-0000-0000-0000000c0001', :A4, 'cancelled');
select t134d_book('c134d000-0000-0000-0000-0000000b0005', 'c134d000-0000-0000-0000-0000000c0003', :A5, 'attended');
select t134d_book('c134d000-0000-0000-0000-0000000b0006', 'c134d000-0000-0000-0000-0000000c0004', :A6, 'attended');
select t134d_book('c134d000-0000-0000-0000-0000000b0007', 'c134d000-0000-0000-0000-0000000c0003', :A7, 'attended');
select t134d_book('c134d000-0000-0000-0000-0000000b0008', 'c134d000-0000-0000-0000-0000000c0003', :A8, 'attended');
select t134d_book('c134d000-0000-0000-0000-0000000b0009', 'c134d000-0000-0000-0000-0000000c0003', :A9, 'no_show');
-- A7 posted two days ago (insights were due yesterday). A8 posted yesterday and is asked for a fix.
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, first_submitted_at, updated_at)
values (:S, (select id from t134d_c), :A7, 'post', 'https://www.instagram.com/reel/AAA/', t134d_at(-2, '15:00'), t134d_at(-2, '15:00')),
       (:S, (select id from t134d_c), :A8, 'post', 'https://www.instagram.com/reel/BBB/', t134d_at(-1, '15:00'), t134d_at(-1, '15:00'));
select expect_true('0 fixture: a fix is asked of A8',
  t134d_as(:OWN, format('select creator_request_fix(%L, ''post'', ''Please tag the studio'')', :A8)) ->> 'err' is null);
update creator_applicants set decision = 'withdrawn' where id = :A10;
update creator_applicants set decision = 'not_selected' where id = :A11;
insert into device_tokens (user_id, studio_id, platform, token)
values ('c134d000-0000-0000-0000-0000000000e4', :S, 'ios', 'c134d-token-a4');
delete from notifications where studio_id = :S;

-- =============================================================================
-- 1. Who owes what
-- =============================================================================
select expect_text('1 A5 attended three days ago and owes the post', creator_owes_run(:A5), 'post');
select expect_text('1 A6 attended yesterday and owes the post', creator_owes_run(:A6), 'post');
select expect_text('1 A7 posted and owes insights', creator_owes_run(:A7), 'insights');
select expect_text('1 A8 has a fix asked for, which wins', creator_owes_run(:A8), 'fix');
select expect_true('1 nobody else owes anything (invited, signed in, booked, no-show, withdrawn, not selected, imported)',
  (select bool_and(creator_owes_run(a.id) is null) from creator_applicants a
    where a.id in (:A1, :A2, :A3, :A4, :A9, :A10, :A11, :A12)));
select expect_num('1 the page counts four owing',
  (t134d_as(:OWN, format('select creator_reminder_state(%L)', (select id from t134d_c))) ->> 'owing')::bigint, 4);

-- =============================================================================
-- 3 (first half). The opt-out, before anything is sent
-- =============================================================================
select expect_text('3 an unknown unsubscribe link is refused',
  t134d_anon('select to_jsonb(x) from unsubscribe_marketing(gen_random_uuid()) x') ->> 'err', 'PT404');
select expect_text('3 a creator unsubscribes with the one-tap link and sees only the studio name',
  t134d_anon(format('select to_jsonb(x) from unsubscribe_marketing(%L) x',
    (select unsubscribe_token from creator_applicants where id = :A2))) ->> 'studio_name', 'Creator Outreach Studio');
select expect_text('3 a second tap says already',
  t134d_anon(format('select to_jsonb(x) from unsubscribe_marketing(%L) x',
    (select unsubscribe_token from creator_applicants where id = :A2))) ->> 'already', 'true');
select expect_true('3 the opt-out is on the application',
  (select emails_off_at is not null from creator_applicants where id = :A2));
select expect_true('3 the member''s marketing consent is untouched',
  (select marketing_opt_in and marketing_unsubscribed_at is null from members where id = t134d_mem(:A2)));
select t134d_anon(format('select to_jsonb(x) from unsubscribe_marketing(%L) x',
  (select unsubscribe_token from creator_applicants where id = :A6)));
select expect_text('3 a member''s own link still turns marketing off',
  t134d_anon(format('select to_jsonb(x) from unsubscribe_marketing(%L) x',
    (select marketing_token from members where id = :R))) ->> 'studio_name', 'Creator Outreach Studio');
select expect_true('3 and only her marketing consent changed',
  (select not marketing_opt_in from members where id = :R)
  and (select count(*) = 2 from creator_applicants where studio_id = :S and emails_off_at is not null));

-- =============================================================================
-- 2. Remind and Remind all
-- =============================================================================
select expect_text('2 the front desk cannot remind',
  t134d_as(:DESK, format('select creator_remind(%L, null)', (select id from t134d_c))) ->> 'err', 'PT403');
select expect_text('2 a stranger cannot remind',
  t134d_as(:OUT, format('select creator_remind(%L, null)', (select id from t134d_c))) ->> 'err', 'PT403');
select expect_text('2 another studio''s owner cannot remind',
  t134d_as(:OWN2, format('select creator_remind(%L, null)', (select id from t134d_c))) ->> 'err', 'PT403');
select expect_text('2 a creator cannot remind',
  t134d_as('c134d000-0000-0000-0000-0000000000e5', format('select creator_remind(%L, null)', (select id from t134d_c))) ->> 'err', 'PT403');
select expect_num('2 nothing was queued by the refused calls',
  (select count(*) from notifications where studio_id = :S), 0);

-- 2b. Step 69b: the preview, before anything is sent
create or replace function t134d_prev(p_uid text, p_ids uuid[]) returns jsonb language sql as $$
  select t134d_as(p_uid, format('select creator_remind_preview(%L, %L::uuid[])', (select id from t134d_c), p_ids)) $$;
revoke all on function t134d_prev(text, uuid[]) from public, anon, authenticated;
select expect_text('2b the front desk cannot preview', t134d_prev(:DESK, null) ->> 'err', 'PT403');
select expect_text('2b a stranger cannot preview', t134d_prev(:OUT, null) ->> 'err', 'PT403');
select expect_text('2b another studio''s owner cannot preview', t134d_prev(:OWN2, null) ->> 'err', 'PT403');
select expect_text('2b a creator cannot preview',
  t134d_prev('c134d000-0000-0000-0000-0000000000e5', null) ->> 'err', 'PT403');
select expect_text('2b preview of A5: one to send, the post reminder, Post overdue',
  (select concat_ws(',', p ->> 'send', e ->> 'template_key', e ->> 'label', e ->> 'skip' is null)
     from (select t134d_prev(:OWN, array[:A5]::uuid[]) p) x, jsonb_array_elements(p -> 'rows') e), '1,creator_post_reminder,Post overdue,t');
select expect_true('2b it shows the real due date, the subject, the body and the button',
  (select e ->> 'subject' ilike '%your creator post was due on %'
      and e ->> 'text' like '%was due on ' || to_char((e ->> 'due_date')::date, 'FMDay FMDD FMMonth') || '%'
      and e ->> 'html' like '%Submit my post%' and e ->> 'html' like '%/creator?open=post%'
     from jsonb_array_elements(t134d_prev(:OWN, array[:A5]::uuid[]) -> 'rows') e));
select expect_true('2b a ticked creator who owes nothing is listed as skipped, nothing owed',
  (select e ->> 'skip' = 'nothing_owed' and e ->> 'subject' is null
     from jsonb_array_elements(t134d_prev(:OWN, array[:A1]::uuid[]) -> 'rows') e));
select expect_true('2b with nobody ticked the preview lists only those who owe',
  (select bool_and(e ->> 'owes' is not null) and count(*) = 4
     from jsonb_array_elements(t134d_prev(:OWN, null) -> 'rows') e));
select expect_num('2b the preview queued nothing', (select count(*) from notifications where studio_id = :S), 0);
create temp table t134d_pv as
select e ->> 'subject' subject, e ->> 'text' body from jsonb_array_elements(t134d_prev(:OWN, array[:A5]::uuid[]) -> 'rows') e;
grant select on t134d_pv to authenticated;

select expect_text('2 Remind on A5 sends one',
  t134d_as(:OWN, format('select creator_remind(%L, array[%L]::uuid[])', (select id from t134d_c), :A5)) ->> 'sent', '1');
select expect_true('2b what was sent is what the preview showed (subject and body)',
  (select n.payload ->> 'subject' is not distinct from (select subject from t134d_pv)
          or exists (select 1 from render_notification(n.id) r where r.subject = (select subject from t134d_pv)
                       and r.text_body = (select body from t134d_pv))
     from notifications n where n.member_id = t134d_mem(:A5) and n.template_key = 'creator_post_reminder'));
select expect_true('2b after the send the preview lists A5 as already reminded today',
  (select e ->> 'skip' = 'already_today' from jsonb_array_elements(t134d_prev(:OWN, array[:A5]::uuid[]) -> 'rows') e));
select expect_text('2b and the row reads Post overdue with its due date',
  (select concat_ws(',', e ->> 'label', e ->> 'due_date' is not null)
     from jsonb_array_elements(t134d_as(:OWN, format('select creator_reminder_state(%L)', (select id from t134d_c))) -> 'rows') e
    where (e ->> 'id')::uuid = :A5), 'Post overdue,t');
select expect_true('2 it is the post reminder, reading "was due on"',
  (select payload ->> 'due_phrase' like 'was due on %' from notifications
    where member_id = t134d_mem(:A5) and template_key = 'creator_post_reminder'));
select expect_true('2 its link and its push open the post form',
  (select payload ->> 'creator_url' like '%/creator?open=post' and payload ->> 'url' = payload ->> 'creator_url'
          and payload ->> 'push_body' like 'Your post was due on %'
     from notifications where member_id = t134d_mem(:A5) and template_key = 'creator_post_reminder'));
select expect_text('2 a second Remind the same day sends nothing',
  (select (x ->> 'sent') || ',' || (x ->> 'already_today') from
     (select t134d_as(:OWN, format('select creator_remind(%L, array[%L]::uuid[])', (select id from t134d_c), :A5)) x) y), '0,1');
select expect_text('2 Remind on a creator who owes nothing sends nothing',
  (select (x ->> 'sent') || ',' || (x ->> 'nothing_owed') from
     (select t134d_as(:OWN, format('select creator_remind(%L, array[%L, %L]::uuid[])', (select id from t134d_c), :A2, :A10)) x) y), '0,2');
select expect_text('2 Remind all sends to the other three and says one was already reminded',
  (select (x ->> 'sent') || ',' || (x ->> 'already_today') from
     (select t134d_as(:OWN, format('select creator_remind(%L, null)', (select id from t134d_c))) x) y), '3,1');
select expect_text('2 due today reads "is due today"',
  (select payload ->> 'due_phrase' from notifications
    where member_id = t134d_mem(:A6) and template_key = 'creator_post_reminder'), 'is due today');
select expect_true('2 an opted-out creator still gets the reminder (A6)',
  (select count(*) = 1 from notifications where member_id = t134d_mem(:A6) and template_key = 'creator_post_reminder'));
select expect_true('2 insights past their day read "were due on", and open the insights form',
  (select payload ->> 'insights_due_phrase' like 'were due on %' and payload ->> 'creator_url' like '%/creator?open=insights'
     from notifications where member_id = t134d_mem(:A7) and template_key = 'creator_insights_reminder'));
select expect_true('2 the fix reminder carries the note and opens the fix',
  (select payload ->> 'fix_note_text' = 'Please tag the studio' and payload ->> 'creator_url' like '%/creator?open=fix'
     from notifications where member_id = t134d_mem(:A8) and template_key = 'creator_fix_requested'
      and coalesce((payload ->> 'manual')::boolean, false)));
select expect_num('2 A8 got the fix reminder and no post or insights reminder',
  (select count(*) from notifications where member_id = t134d_mem(:A8)
    and template_key in ('creator_post_reminder', 'creator_insights_reminder')), 0);
select expect_num('2 two audit rows, one per press that sent something',
  (select count(*) from audit_logs where studio_id = :S and action = 'creator.reminder_sent'), 2);
select expect_true('2 the row shows when each was last reminded, and that it was today',
  (select bool_and((e ->> 'last_reminded_at') is not null and (e ->> 'reminded_today')::boolean)
     from jsonb_array_elements(t134d_as(:OWN, format('select creator_reminder_state(%L)', (select id from t134d_c))) -> 'rows') e
    where e ->> 'owes' is not null));
-- The automatic reminder counts as the day's one, and a hand reminder stops it.
select sweep_creator_reminders(t134d_at(0, '23:00'));
select expect_num('2 the automatic sweep adds nothing for a creator reminded by hand today',
  (select count(*) from notifications where member_id = t134d_mem(:A6) and template_key = 'creator_post_reminder'), 1);
delete from notifications where member_id = t134d_mem(:A6);
select sweep_creator_reminders(t134d_at(0, '23:00'));
select expect_true('2 left alone, the sweep sends the due-day reminder with the new link and phrase',
  (select count(*) = 1 and bool_and(payload ->> 'creator_url' like '%/creator?open=post' and payload ->> 'due_phrase' = 'is due today'
                                    and not (payload ? 'manual'))
     from notifications where member_id = t134d_mem(:A6) and template_key = 'creator_post_reminder'));
select expect_text('2 and then a hand reminder the same day is refused as already reminded',
  t134d_as(:OWN, format('select creator_remind(%L, array[%L]::uuid[])', (select id from t134d_c), :A6)) ->> 'already_today', '1');

-- =============================================================================
-- 4. Audiences
-- =============================================================================
create or replace function t134d_aud(p_aud text, p_ids uuid[] default null) returns jsonb language sql as $$
  select t134d_as('c134d000-0000-0000-0000-0000000000a1',
    format('select creator_message_audience(%L, %L, %L::uuid[])', (select id from t134d_c), p_aud, coalesce(p_ids, '{}'::uuid[]))) $$;
revoke all on function t134d_aud(text, uuid[]) from public, anon, authenticated;
select expect_text('4 Haven''t booked yet: never signed in, signed in, and booked then cancelled; one unsubscribed',
  (select (x ->> 'count') || ',' || (x ->> 'unsubscribed') from t134d_aud('not_booked') x), '2,1');
select expect_true('4 it is A1, A2 and A4 exactly',
  (select array_agg(applicant_id order by applicant_id) = array[:A1, :A2, :A4]::uuid[]
     from creator_message_audience_run((select id from t134d_c), 'not_booked', null)));
select expect_true('4 booked and not yet attended is A3',
  (select array_agg(applicant_id) = array[:A3]::uuid[]
     from creator_message_audience_run((select id from t134d_c), 'booked', null)));
select expect_text('4 attended and owing: four, one unsubscribed',
  (select (x ->> 'count') || ',' || (x ->> 'unsubscribed') from t134d_aud('owing') x), '3,1');
select expect_text('4 everyone: nine in the campaign, two unsubscribed, four of the rest with the free class used',
  (select (x ->> 'count') || ',' || (x ->> 'unsubscribed') || ',' || (x ->> 'free_used') from t134d_aud('everyone') x), '7,2,4');
select expect_true('4 everyone leaves out withdrawn, not selected and never invited',
  (select count(*) = 0 from creator_message_audience_run((select id from t134d_c), 'everyone', null)
    where applicant_id in (:A10, :A11, :A12)));
select expect_text('4 ticked by hand reaches a withdrawn and a not-selected creator, never one not invited',
  t134d_aud('ticked', array[:A10, :A11, :A12]::uuid[]) ->> 'count', '2');
select expect_text('4 an id that is not an applicant here reaches nobody',
  t134d_aud('ticked', array[:R, gen_random_uuid()]::uuid[]) ->> 'count', '0');
select expect_num('4 a member who never applied is in no audience',
  (select count(*) from unnest(array['not_booked', 'booked', 'owing', 'everyone', 'ticked']) k,
     lateral creator_message_audience_run((select id from t134d_c), k, array[:R, :A1, :A10]::uuid[]) x
    where x.member_id = :R), 0);
select expect_text('4 one creator has the app',
  t134d_aud('everyone') ->> 'have_app', '1');
select expect_text('4 an unknown audience reaches nobody', t134d_aud('members') ->> 'count', '0');
select expect_true('4 the audience is refused to the desk, a stranger, another owner and a creator',
  (select bool_and(t134d_as(u, format('select creator_message_audience(%L, ''everyone'', null)', (select id from t134d_c))) ->> 'err' = 'PT403')
     from unnest(array[:DESK, :OUT, :OWN2, 'c134d000-0000-0000-0000-0000000000e5']) u));

-- =============================================================================
-- 5. The open month
-- =============================================================================
create temp table t134d_ctx as
select t134d_as(:OWN, format('select creator_message_context(%L)', (select id from t134d_c))) as j;
select expect_text('5 the month is the month of next week''s sessions',
  (select j ->> 'month' from t134d_ctx), trim(to_char((now() at time zone 'Asia/Manila')::date + 5, 'FMMonth')));
select expect_num('5 two sessions with seats are listed', (select jsonb_array_length(j -> 'sessions') from t134d_ctx), 2);
select expect_true('5 a session line reads day, date and time',
  (select j -> 'sessions' ->> 0 = to_char((now() at time zone 'Asia/Manila')::date + 5, 'FMDy FMDD FMMon') || ', 10:00 AM' from t134d_ctx));
select expect_num('5 seats left is the month''s cap less the seats taken',
  (select (j ->> 'seats_left')::bigint from t134d_ctx),
  24 - creator_round_taken_run((select id from t134d_c), date_trunc('month', ((now() at time zone 'Asia/Manila')::date + 5)::timestamp)::date));
select expect_true('5 the links open the session list and the forms',
  (select j ->> 'creator_link' like '%/creator?open=sessions' and j ->> 'post_link' like '%/creator?open=post' from t134d_ctx));

-- =============================================================================
-- 6. Drafts, the test, the send, the limits, the history
-- =============================================================================
create or replace function t134d_save(p_aud text, p_ids uuid[], p_push text, p_rendered boolean) returns uuid language sql as $$
  select (t134d_as('c134d000-0000-0000-0000-0000000000a1', format('select creator_message_save(%L, null, %L)',
    (select id from t134d_c), jsonb_build_object(
      'subject', '{first_name}, {month} creator sessions are open',
      'body', E'Hi {first_name},\n\n{month} is open.\n\n{open_sessions}\n\n[Book my session]({creator_link}){button}',
      'body_html', case when p_rendered then '<p>Hi {first_name},</p><p>{month} is open, {seats_left} seats.</p><p>Sat 3 Jan, 10:00 AM</p><p><a href="{creator_link}">Book my session</a></p>' end,
      'body_text', case when p_rendered then E'Hi {first_name},\n\n{month} is open, {seats_left} seats.\n\nSat 3 Jan, 10:00 AM\n\nBook my session: {creator_link}' end,
      'audience', p_aud, 'applicant_ids', to_jsonb(coalesce(p_ids, '{}'::uuid[])), 'push_line', p_push))) ->> 'id')::uuid $$;
create or replace function t134d_send(p_id uuid) returns jsonb language sql as $$
  select t134d_as('c134d000-0000-0000-0000-0000000000a1', format('select creator_message_send(%L)', p_id)) $$;
revoke all on function t134d_save(text, uuid[], text, boolean), t134d_send(uuid) from public, anon, authenticated;

select expect_true('6 the desk, a stranger, another owner and a creator cannot save a draft',
  (select bool_and(t134d_as(u, format('select creator_message_save(%L, null, ''{"subject":"x","body":"y"}'')', (select id from t134d_c))) ->> 'err' = 'PT403')
     from unnest(array[:DESK, :OUT, :OWN2, 'c134d000-0000-0000-0000-0000000000e5']) u));
create temp table t134d_m as
select t134d_save('not_booked', null, 'January sessions are open', true) as m1, t134d_save('everyone', null, null, true) as m2,
       t134d_save('ticked', array['c134d000-0000-0000-0000-0000000f0010']::uuid[], null, true) as m3,
       t134d_save('ticked', array['c134d000-0000-0000-0000-0000000f0011']::uuid[], null, true) as m4,
       t134d_save('not_booked', null, null, false) as raw;
grant select on t134d_m to authenticated;
select expect_true('6 five drafts saved', (select m1 is not null and m2 is not null and m3 is not null and m4 is not null and raw is not null from t134d_m));
select expect_text('6 a draft that was never rendered cannot go', t134d_send((select raw from t134d_m)) ->> 'msg', 'Save the draft first.');
select expect_true('6 the desk, a stranger, another owner and a creator cannot send or test',
  (select bool_and(t134d_as(u, format('select creator_message_send(%L)', (select m1 from t134d_m))) ->> 'err' = 'PT403'
                   and t134d_as(u, format('select creator_message_test(%L)', (select m1 from t134d_m))) ->> 'err' = 'PT403')
     from unnest(array[:DESK, :OUT, :OWN2, 'c134d000-0000-0000-0000-0000000000e5']) u));
delete from notifications where studio_id = :S;

select expect_text('6 Send me a test goes to the owner''s own address',
  t134d_as(:OWN, format('select creator_message_test(%L)', (select m1 from t134d_m))) ->> 'sentence', 'Sent a test to c134d-own@example.com.');
select expect_true('6 the test is marked, filled, and counts as nothing',
  (select count(*) = 1 and bool_and(payload ->> 'subject' like '[Test] %' and payload ->> 'subject' not like '%{%'
                                    and payload ->> 'to_email' = 'c134d-own@example.com' and member_id is null)
     from notifications where studio_id = :S and template_key = 'creator_message')
  and (select status = 'draft' from creator_messages where id = (select m1 from t134d_m))
  and (select count(*) = 0 from creator_message_recipients where studio_id = :S));
delete from notifications where studio_id = :S;

-- No month open: the send is refused, and nothing is marked sent.
update class_occurrences set status = 'cancelled' where creator_campaign_id = (select id from t134d_c) and starts_at > now();
select expect_text('6 with no session open, a message that names the month is refused',
  t134d_send((select m1 from t134d_m)) ->> 'msg', 'No creator sessions are open for booking.');
select expect_true('6 and the page is told there is no month',
  (t134d_as(:OWN, format('select creator_message_context(%L)', (select id from t134d_c))) ->> 'month') is null);
update class_occurrences set status = 'scheduled' where creator_campaign_id = (select id from t134d_c) and starts_at > now();

select expect_text('6 the send goes to two and skips the unsubscribed one',
  (select (x ->> 'sent') || ',' || (x ->> 'skipped') || ',' || (x ->> 'unsubscribed') || ',' || (x ->> 'push')
     from t134d_send((select m1 from t134d_m)) x), '2,1,1,1');
select expect_num('6 two emails are in the normal queue, none to the unsubscribed creator',
  (select count(*) from notifications where studio_id = :S and template_key = 'creator_message' and status = 'scheduled'
    and member_id in (t134d_mem(:A1), t134d_mem(:A4))), 2);
select expect_true('6 every token is filled for each creator',
  (select bool_and(payload ->> 'subject' not like '%{%' and payload ->> 'body' not like '%{%' and payload ->> 'body_html' not like '%{%')
     from notifications where studio_id = :S and template_key = 'creator_message'));
select expect_true('6 a name is escaped in the HTML and plain in the text',
  (select payload ->> 'body_html' like '%Hi Ann&lt;b&gt;,%' and payload ->> 'body' like 'Hi Ann<b>,%'
     from notifications where member_id = t134d_mem(:A1) and template_key = 'creator_message'));
select expect_true('6 a creator who never signed in gets a personal link that lands on the session list',
  (select payload ->> 'body' ~ '/creator/[0-9a-f]{48}\?open=sessions'
     from notifications where member_id = t134d_mem(:A1) and template_key = 'creator_message')
  and (select count(*) = 2 from creator_invite_tokens where applicant_id = :A1));
select expect_true('6 a creator with a login gets the creator page at the session list, and no new token',
  (select payload ->> 'body' like '%/creator?open=sessions%' and payload ->> 'body' !~ '/creator/[0-9a-f]{48}'
     from notifications where member_id = t134d_mem(:A4) and template_key = 'creator_message')
  and (select count(*) = 1 from creator_invite_tokens where applicant_id = :A4));
select expect_true('6 the unsubscribe link is the application''s own',
  (select payload ->> 'unsubscribe_url' like '%/unsubscribe/' || (select unsubscribe_token::text from creator_applicants where id = :A1)
     from notifications where member_id = t134d_mem(:A1) and template_key = 'creator_message'));
select expect_true('6 the push goes only to the creator with the app, with the short line',
  (select count(*) = 1 and bool_and(payload ->> 'push_body' = 'January sessions are open')
     from push_outbox where studio_id = :S and template_key = 'creator_message'));
select expect_text('6 the message is marked sent with its counts',
  (select status || ',' || recipient_count || ',' || skipped_count from creator_messages where id = (select m1 from t134d_m)), 'sent,2,1');
select expect_text('6 it cannot be sent twice', t134d_send((select m1 from t134d_m)) ->> 'err', 'PT409');
select expect_num('6 the send is audited', (select count(*) from audit_logs where studio_id = :S and action = 'creator.message_sent'), 1);

select expect_text('6 one staff-written email a day per creator: the next send skips the two already emailed',
  (select (x ->> 'sent') || ',' || (x ->> 'skipped') || ',' || (x ->> 'already_today') || ',' || (x ->> 'unsubscribed')
     from t134d_send((select m2 from t134d_m)) x), '5,4,2,2');
select expect_text('6 a reminder earlier today did not block the email (A5 was reminded and is emailed)',
  (select count(*)::text from creator_message_recipients where message_id = (select m2 from t134d_m)
    and applicant_id = :A5 and notification_id is not null), '1');
select expect_text('6 a withdrawn creator ticked by hand is reached',
  t134d_send((select m3 from t134d_m)) ->> 'sent', '1');
select expect_text('6 the fourth send of the day is refused',
  t134d_send((select m4 from t134d_m)) ->> 'msg', 'Three creator emails have gone out today. The next one can go tomorrow.');
select expect_num('6 nothing went to the not-selected creator', (select count(*) from notifications where member_id = t134d_mem(:A11)), 0);
select expect_num('6 nothing ever went to the member who never applied',
  (select count(*) from notifications where member_id = :R), 0);

update notifications set delivered_at = now() where member_id = t134d_mem(:A1) and template_key = 'creator_message';
create temp table t134d_h as
select t134d_as(:OWN, format('select creator_message_history(%L)', (select id from t134d_c))) as j;
select expect_num('6 the history lists three sent emails', (select jsonb_array_length(j -> 'sent') from t134d_h), 3);
select expect_num('6 and the two drafts left', (select jsonb_array_length(j -> 'drafts') from t134d_h), 2);
select expect_true('6 with sent, delivered and skipped for the first',
  (select (e ->> 'sent')::int = 2 and (e ->> 'delivered')::int = 1 and (e ->> 'skipped')::int = 1
     from t134d_h, jsonb_array_elements(j -> 'sent') e where e ->> 'id' = (select m1::text from t134d_m)));
select expect_text('6 the history is refused to the desk',
  t134d_as(:DESK, format('select creator_message_history(%L)', (select id from t134d_c))) ->> 'err', 'PT403');

-- =============================================================================
-- 6a. Step 69a: staff choose the month
-- =============================================================================
-- Fixtures: this month and next month each get a session with seats, an hour
-- clear of the others; the round caps decide which months have creator seats.
select t134d_session('c134d000-0000-0000-0000-0000000c0011',
  ((date_trunc('month', now() at time zone 'Asia/Manila') + interval '1 month' + interval '9 days 9 hours') at time zone 'Asia/Manila'));
select t134d_session('c134d000-0000-0000-0000-0000000c0012',
  greatest(now() + interval '2 hours',
    ((date_trunc('month', now() at time zone 'Asia/Manila') + interval '1 month' - interval '3 hours') at time zone 'Asia/Manila')));
create temp table t134d_mo as
select date_trunc('month', now() at time zone 'Asia/Manila')::date as this_m,
       (date_trunc('month', now() at time zone 'Asia/Manila') + interval '1 month')::date as next_m;
grant select on t134d_mo to authenticated;
create or replace function t134d_months() returns jsonb language sql as $$
  select t134d_as('c134d000-0000-0000-0000-0000000000a1', format('select creator_message_context(%L)', (select id from t134d_c))) $$;
revoke all on function t134d_months() from public, anon, authenticated;

select expect_true('6a both months are offered while both have seats',
  (select array_agg(e ->> 'month_start' order by e ->> 'month_start') = array[this_m::text, next_m::text]
     from t134d_mo, jsonb_array_elements(t134d_months() -> 'months') e group by this_m, next_m));
select expect_text('6a the default is next month when it is open with seats',
  t134d_months() ->> 'month_start', (select next_m::text from t134d_mo));
-- One creator booked next month, and its cap set to what is taken: it is full.
select t134d_book('c134d000-0000-0000-0000-0000000b0011', 'c134d000-0000-0000-0000-0000000c0011', :A1, 'booked');
insert into creator_rounds (campaign_id, studio_id, month, cap)
select (select id from t134d_c), :S, next_m, creator_round_taken_run((select id from t134d_c), next_m) from t134d_mo;
-- In the last days of a month the session five days out, booked above, is in
-- next month too, so the count is one or two. The cap is set to it either way.
select expect_true('6a fixture: next month has a creator seat taken',
  (select creator_round_taken_run((select id from t134d_c), next_m) >= 1 from t134d_mo));
select expect_text('6a with next month full the default falls back to this month',
  t134d_months() ->> 'month_start', (select this_m::text from t134d_mo));
select expect_true('6a and next month is no longer offered',
  (select count(*) = 1 and bool_and(e ->> 'month_start' = (select this_m::text from t134d_mo))
     from jsonb_array_elements(t134d_months() -> 'months') e));
update creator_rounds set cap = 24 where campaign_id = (select id from t134d_c);

-- The chosen month drives the tokens; the send re-checks it.
create or replace function t134d_save_m(p_month date, p_ids uuid[]) returns uuid language sql as $$
  select (t134d_as('c134d000-0000-0000-0000-0000000000a1', format('select creator_message_save(%L, null, %L)',
    (select id from t134d_c), jsonb_build_object(
      'subject', '{first_name}, {month} creator sessions are open',
      'body', E'{month}: {seats_left} seats.\n\n{open_sessions}',
      'body_html', '<p>{month}: {seats_left} seats.</p>', 'body_text', E'{month}: {seats_left} seats.',
      'audience', 'ticked', 'applicant_ids', to_jsonb(p_ids), 'month', p_month))) ->> 'id')::uuid $$;
revoke all on function t134d_save_m(date, uuid[]) from public, anon, authenticated;
delete from creator_messages where studio_id = :S and status = 'sent';
create temp table t134d_m2 as
select t134d_save_m((select this_m from t134d_mo), array['c134d000-0000-0000-0000-0000000f0003']::uuid[]) as this_draft,
       t134d_save_m((select next_m from t134d_mo), array['c134d000-0000-0000-0000-0000000f0005']::uuid[]) as next_draft;
grant select on t134d_m2 to authenticated;
select expect_text('6a the draft keeps its month',
  (select month::text from creator_messages where id = (select this_draft from t134d_m2)), (select this_m::text from t134d_mo));
select expect_true('6a the history lists the draft with its month (Use again restores it)',
  (select bool_or(e ->> 'month' = (select this_m::text from t134d_mo))
     from jsonb_array_elements(t134d_as(:OWN, format('select creator_message_history(%L)', (select id from t134d_c))) -> 'drafts') e));
delete from notifications where member_id = t134d_mem(:A3) and template_key = 'creator_message';
select t134d_as(:OWN, format('select creator_message_test(%L)', (select this_draft from t134d_m2)));
select expect_text('6a the test uses the chosen month',
  case when (select payload ->> 'subject' from notifications n
    where n.studio_id = 'c134d000-0000-0000-0000-000000000001' and n.template_key = 'creator_message' and n.member_id is null
    order by n.created_at desc limit 1) like '[Test] %, ' || (select trim(to_char(this_m, 'FMMonth')) from t134d_mo) || ' creator sessions are open'
  then 'ok' end, 'ok');
select expect_text('6a the send fills {month} and {seats_left} from the chosen month',
  (select t134d_send((select this_draft from t134d_m2)) ->> 'sent'), '1');
select expect_text('6a this month, with its own seats left',
  (select payload ->> 'body' from notifications where member_id = t134d_mem(:A3) and template_key = 'creator_message'),
  (select trim(to_char(this_m, 'FMMonth')) || ': ' ||
          (24 - creator_round_taken_run((select id from t134d_c), this_m)) || ' seats.' from t134d_mo));
select expect_text('6a the sent message records its month',
  (select month::text from creator_messages where id = (select this_draft from t134d_m2)), (select this_m::text from t134d_mo));
insert into creator_rounds (campaign_id, studio_id, month, cap)
select (select id from t134d_c), :S, next_m, creator_round_taken_run((select id from t134d_c), next_m) from t134d_mo
on conflict (campaign_id, month) do update set cap = excluded.cap;
select expect_text('6a a chosen month that filled before the send is refused, with the month named',
  t134d_send((select next_draft from t134d_m2)) ->> 'msg',
  (select 'There are no creator seats left for ' || trim(to_char(next_m, 'FMMonth')) || '. Choose another month.' from t134d_mo));
select expect_text('6a and it stays a draft', (select status from creator_messages where id = (select next_draft from t134d_m2)), 'draft');
update class_occurrences set status = 'cancelled' where creator_campaign_id = (select id from t134d_c) and starts_at > now();
select expect_text('6a with no month open at all the send says so',
  t134d_send((select next_draft from t134d_m2)) ->> 'msg', 'No creator sessions are open for booking.');
select expect_num('6a and the page offers no month', (select jsonb_array_length(t134d_months() -> 'months')), 0);
select expect_true('6a the month function is closed to clients',
  not has_function_privilege('authenticated', 'creator_message_month_run(uuid, date, timestamptz)', 'execute')
  and not has_function_privilege('anon', 'creator_message_month_run(uuid, date, timestamptz)', 'execute'));

-- =============================================================================
-- 7. RLS, grants, templates
-- =============================================================================
select expect_text('7 the owner reads the studio''s messages (two drafts from part 6, two from 6a)',
  t134d_as(:OWN, 'select to_jsonb(count(*)) from creator_messages') #>> '{}', '4');
select expect_true('7 the desk, a stranger, another owner and a creator read none, nor any recipient',
  (select bool_and(t134d_as(u, 'select to_jsonb((select count(*) from creator_messages) + (select count(*) from creator_message_recipients))') #>> '{}' = '0')
     from unnest(array[:DESK, :OUT, :OWN2, 'c134d000-0000-0000-0000-0000000000e5']) u));
select expect_text('7 nobody writes the table directly',
  t134d_as(:OWN, format('insert into creator_messages (studio_id, campaign_id) values (%L, %L) returning to_jsonb(id)', :S, (select id from t134d_c))) ->> 'err', '42501');
select expect_true('7 the internal functions are closed to clients',
  not has_function_privilege('authenticated', 'creator_owes_run(uuid, timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'creator_message_audience_run(uuid, text, uuid[])', 'execute')
  and not has_function_privilege('authenticated', 'creator_message_context_run(uuid, timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'creator_message_fill_run(text, jsonb, boolean)', 'execute')
  and not has_function_privilege('authenticated', 'creator_reminded_today_run(uuid, timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'creator_last_reminded_run(uuid)', 'execute'));
select expect_true('7 the staff functions are for signed-in users only, never anon',
  (select bool_and(has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'))
     from unnest(array['creator_remind(uuid, uuid[])', 'creator_remind_preview(uuid, uuid[])', 'creator_reminder_state(uuid)', 'creator_message_audience(uuid, text, uuid[])',
       'creator_message_context(uuid)', 'creator_message_save(uuid, uuid, jsonb)', 'creator_message_send(uuid)',
       'creator_message_test(uuid)', 'creator_message_history(uuid)']) f));
select expect_true('7 the reminder templates read the due phrase by token and carry the new link words',
  (select text_body like '%your creator post {due_phrase}.%' and text_body like '%Submit my post: {creator_url}%'
          and subject = 'Your creator post {due_phrase}' from notification_templates where key = 'creator_post_reminder')
  and (select text_body like '%{insights_due_phrase}%' and html_body like '%>Submit my insights</a>%'
         from notification_templates where key = 'creator_insights_reminder')
  and (select text_body like '%Fix and resubmit: {creator_url}%' from notification_templates where key = 'creator_fix_requested'));
select expect_true('7 the preview values carry both phrases',
  (select x ? 'due_phrase' and x ? 'insights_due_phrase' from template_sample_context(:S, 'p@example.com', 'Pat') x));
select expect_true('7 the creator email frame exists, with the programme footer and a push twin',
  (select text_body like '%because you applied to {campaign_name}%' and html_body like '%{unsubscribe_url}%'
     from notification_templates where key = 'creator_message')
  and push_templates() @> array['creator_message']);
select expect_num('7 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134d\_%' and p.proname <> 'call_jsonb'), 16);
