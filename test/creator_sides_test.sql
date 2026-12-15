-- =============================================================================
-- Step 36: Decision 134 (g), two sides, one account: Member and Creator.
-- UUID space c134a000, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
--   1. Both invite variants: a new person (new row, personal link, the sign-in
--      paragraph) and an existing login (attached at invite, the audit row,
--      the existing-account line, the /login?next=/creator link); a member
--      with no login gets the new-person email. Rendered with no placeholder
--      left. Attach at /creator/{token} for a signed-in matching login.
--   2. The cold start's open creator item: a session to book, none when no
--      session is open or the round is full, a booking ahead, the post due,
--      the insights due, none once the insights are in, a winner's Reel due.
--   3. One free class per person: a creator session booked, attended or missed
--      uses it; cancelled, studio-cancelled and late-cancelled do not;
--      Decision 98's twin sees it; the tryout no longer blocks the guest-pass
--      branch; a member who had a free class still books the creator session.
--   4. Coaches are refused: creator_applicant_add (staff email, login email)
--      and creator_invite (skipped with the sentence); an owner is invitable.
--   5. The same booking on both sides: creator_home and the member's own
--      bookings read the same row.
--   6. Not creators: a member with a plan, a free-first member and a lead see
--      no creator side (has_creator, creator_open false; creator_home empty).
--   7. Grants: the internals are closed; anon is sixteen.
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
create or replace function t134g_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134g_boot(uid text) returns jsonb language sql as $$
  select t134g_as(uid, 'select to_jsonb(b) from member_bootstrap(''c134g-s'') b limit 1');
$$;
-- A booking written directly (moving booked_count as booking does).
create or replace function t134g_bk(p_occ uuid, p_member uuid, p_status text, p_source text default 'class_pack') returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (v, (select studio_id from class_occurrences where id = p_occ), p_occ, p_member, p_status::booking_status,
          p_source::payment_source, now());
  update class_occurrences set booked_count = booked_count + 1 where id = p_occ;
  return v;
end $$;

\set S '''c134a000-0000-0000-0000-000000000001'''
\set OWN '''c134a000-0000-0000-0000-0000000000a1'''
\set COACH '''c134a000-0000-0000-0000-0000000000a4'''
\set U1 '''c134a000-0000-0000-0000-0000000000e1'''
\set U2 '''c134a000-0000-0000-0000-0000000000e2'''
\set U3 '''c134a000-0000-0000-0000-0000000000e3'''
\set UP '''c134a000-0000-0000-0000-0000000000f1'''
\set UF '''c134a000-0000-0000-0000-0000000000f2'''
\set UL '''c134a000-0000-0000-0000-0000000000f3'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134a000-0000-0000-0000-0000000000a1', 'c134g-own@example.com', now()),
  -- The coach signs in with an address other than the staff row's.
  ('c134a000-0000-0000-0000-0000000000a4', 'c134g-coach-login@example.com', now()),
  ('c134a000-0000-0000-0000-0000000000e1', 'c134g-existing@example.com', now()),
  ('c134a000-0000-0000-0000-0000000000e2', 'c134g-new@creator.example', now()),
  ('c134a000-0000-0000-0000-0000000000e3', 'c134g-nologin@example.com', now()),
  ('c134a000-0000-0000-0000-0000000000f1', 'c134g-plan@example.com', now()),
  ('c134a000-0000-0000-0000-0000000000f2', 'c134g-free@example.com', now()),
  ('c134a000-0000-0000-0000-0000000000f3', 'c134g-lead@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134a000%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Sides Studio', 'c134g-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             flex_enabled, flex_deadline_mode, flex_deadline_hours, free_first_class_enabled) values
  (:S, false, '12h', 60, 0, true, 'hours_before', 1, true);
insert into locations (id, studio_id, name, is_primary) values
  ('c134a000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134a000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134g-own@example.com', 'owner', 'active'),
  ('c134a000-0000-0000-0000-0000000aa0a4', :S, :COACH, 'c134g-coach@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c134a000-0000-0000-0000-0000000d0001', :S, 'c134a000-0000-0000-0000-0000000aa0a4', 'Kai Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134a000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('c134a000-0000-0000-0000-0000000f0002', :S, '10 Class Pack', 'class_pack', 500000, 'PHP', 10, 60, 'public', 'active');

-- The existing account (login, plan, came before the campaign); a member with
-- no login; a plain member with a plan; a free-first member; a lead with a login.
insert into members (id, studio_id, user_id, first_name, last_name, email, phone, status, source) values
  ('c134a000-0000-0000-0000-00000000ae01', :S, :U1, 'Ella', 'Existing', 'c134g-existing@example.com', null, 'active', 'walk_in'),
  ('c134a000-0000-0000-0000-00000000ae03', :S, null, 'Nora', 'Nologin', 'c134g-nologin@example.com', null, 'active', 'walk_in'),
  ('c134a000-0000-0000-0000-00000000ae11', :S, :UP, 'Pia', 'Plan', 'c134g-plan@example.com', null, 'active', 'walk_in'),
  ('c134a000-0000-0000-0000-00000000ae12', :S, :UF, 'Fe', 'Free', 'c134g-free@example.com', null, 'active', 'walk_in'),
  ('c134a000-0000-0000-0000-00000000ae13', :S, :UL, 'Lea', 'Lead', 'c134g-lead@example.com', null, 'lead', 'website');
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on) values
  (:S, 'c134a000-0000-0000-0000-00000000ae11', 'c134a000-0000-0000-0000-0000000f0002', 'active', 500000, 'PHP', current_date, 10, current_date + 60);

-- Classes: creator sessions this month and next (a week and five weeks out),
-- an ordinary class, and a past session.
create temp table t134g_d as select now() as t0;
create or replace function t134g_occ(p_id text, p_at timestamptz) returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name)
  values (p_id::uuid, 'c134a000-0000-0000-0000-000000000001', 'c134a000-0000-0000-0000-00000000000a',
          'c134a000-0000-0000-0000-00000000cc01', 'c134a000-0000-0000-0000-0000000d0001',
          p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned', 'Reformer');
  return p_id::uuid;
end $$;
\set C1 '''c134a000-0000-0000-0000-0000000c0001'''
\set C2 '''c134a000-0000-0000-0000-0000000c0002'''
\set ORD '''c134a000-0000-0000-0000-0000000c0003'''
\set PAST '''c134a000-0000-0000-0000-0000000c0004'''
\set CX '''c134a000-0000-0000-0000-0000000c0005'''
-- C1 is the 20th of next month (always next month, so always open and in a
-- round); C2 the 22nd. ORD tomorrow. PAST two days ago. CX a session the studio cancels.
select t134g_occ('c134a000-0000-0000-0000-0000000c0001',
  ((date_trunc('month', now() at time zone 'Asia/Manila') + interval '1 month 19 days')::date + time '10:00') at time zone 'Asia/Manila');
select t134g_occ('c134a000-0000-0000-0000-0000000c0002',
  ((date_trunc('month', now() at time zone 'Asia/Manila') + interval '1 month 21 days')::date + time '10:00') at time zone 'Asia/Manila');
select t134g_occ('c134a000-0000-0000-0000-0000000c0003', now() + interval '1 day');
select t134g_occ('c134a000-0000-0000-0000-0000000c0004', now() - interval '2 days');
select t134g_occ('c134a000-0000-0000-0000-0000000c0005',
  ((date_trunc('month', now() at time zone 'Asia/Manila') + interval '1 month 23 days')::date + time '10:00') at time zone 'Asia/Manila');

create temp table t134g_c as
select (t134g_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Glow Collab"}')) ->> 'id')::uuid as id;
grant select on t134g_c, t134g_d to authenticated;
select expect_true('0 fixture: C1, C2 and CX are creator sessions',
  (select bool_and(coalesce((t134g_as(:OWN, format('select set_creator_session(%L, %L)', o, (select id from t134g_c))) ->> 'ok')::boolean, false))
     from unnest(array[:C1, :C2, :CX]::uuid[]) o));
-- A past session cannot be set from the app; mark it as set_creator_session would.
update class_occurrences set creator_campaign_id = (select id from t134g_c), hidden_from_members = true where id = :PAST;
insert into creator_applicants (studio_id, campaign_id, name, email, instagram_handle)
select :S, (select id from t134g_c), v.n, v.e, v.h
  from (values ('Ella Existing', 'c134g-existing@example.com', '@ella'),
               ('Nina New', 'c134g-new@creator.example', '@nina'),
               ('Nora Nologin', 'c134g-nologin@example.com', '@nora')) v(n, e, h);
create or replace function t134g_app(p_email text) returns uuid language sql as $$
  select id from creator_applicants where lower(email) = lower(p_email) and studio_id = 'c134a000-0000-0000-0000-000000000001' limit 1 $$;
create or replace function t134g_mem(p_email text) returns uuid language sql as $$
  select member_id from creator_applicants where lower(email) = lower(p_email) and studio_id = 'c134a000-0000-0000-0000-000000000001' limit 1 $$;

-- =============================================================================
-- 1. Both invite variants
-- =============================================================================
select expect_text('1 three invited',
  t134g_as(:OWN, format('select creator_invite(%L::uuid[], false)',
    (select array_agg(id) from creator_applicants where campaign_id = (select id from t134g_c)))) ->> 'sent', '3');
select expect_true('1 existing login: attached to her own member row at invite, with the tryout',
  (select a.member_id = 'c134a000-0000-0000-0000-00000000ae01' and a.tryout_membership_id is not null
     from creator_applicants a where a.id = t134g_app('c134g-existing@example.com')));
select expect_num('1 existing login: one creator.attached_existing_account row for her',
  (select count(*) from audit_logs where action = 'creator.attached_existing_account'
     and entity_id = t134g_app('c134g-existing@example.com')), 1);
select expect_num('1 nobody else is marked attached',
  (select count(*) from audit_logs where action = 'creator.attached_existing_account' and studio_id = :S), 1);
select expect_true('1 existing login: the /login?next=/creator link and the existing-account line',
  (select payload ->> 'invite_url' = 'https://c134g-s.studiior.app/login?next=/creator'
          and payload ->> 'account_line' = 'You already have an account with Sides Studio. Open the app and tap Creator Collab, or sign in on the web.'
     from notifications where template_key = 'creator_invitation' and member_id = 'c134a000-0000-0000-0000-00000000ae01'));
select expect_num('1 existing login: no personal link minted',
  (select count(*) from creator_invite_tokens where applicant_id = t134g_app('c134g-existing@example.com')), 0);
select expect_true('1 new person: a new member row, a personal /creator/ link and the sign-in paragraph',
  (select m.source = 'creator_collab' and m.user_id is null
          and n.payload ->> 'invite_url' like 'https://c134g-s.studiior.app/creator/%'
          and n.payload ->> 'account_line' like 'Open your creator page to choose your session. Tap "Send my sign-in link"%'
     from notifications n join members m on m.id = n.member_id
    where n.template_key = 'creator_invitation' and m.id = t134g_mem('c134g-new@creator.example')));
select expect_true('1 a member with no login gets the new-person email',
  (select n.payload ->> 'invite_url' like '%/creator/%' and n.payload ->> 'account_line' like 'Open your creator page%'
     from notifications n where n.template_key = 'creator_invitation' and n.member_id = 'c134a000-0000-0000-0000-00000000ae03'));
select expect_true('1 both render with the line in place and no placeholder left',
  (select bool_and(r.text_body like '%' || (n.payload ->> 'account_line') || '%'
                   and r.html_body like '%' || replace(n.payload ->> 'account_line', '"', '&quot;') || '%' is not null
                   and r.text_body not like '%{account_line}%' and r.html_body not like '%{account_line}%'
                   and r.text_body like '%' || (n.payload ->> 'invite_url') || '%')
     from notifications n cross join lateral render_notification(n.id) r
    where n.template_key = 'creator_invitation' and n.studio_id = :S));
-- Decision 134 (h): the new-person line ends with the set-a-password sentence;
-- the existing-account line does not carry it; both renders and the "Send me a
-- test" sample carry it, the platform default and Reform's override alike.
select expect_true('134h the new-person line ends with the set-a-password sentence',
  (select n.payload ->> 'account_line' like '%no password needed. You can set a password afterwards so you never need the link again.'
     from notifications n where n.template_key = 'creator_invitation' and n.member_id = t134g_mem('c134g-new@creator.example')));
select expect_true('134h the existing-account line is unchanged',
  (select n.payload ->> 'account_line' not like '%set a password%'
     from notifications n where n.template_key = 'creator_invitation' and n.member_id = 'c134a000-0000-0000-0000-00000000ae01'));
select expect_true('134h the new-person render carries the sentence in text and html',
  (select bool_and(r.text_body like '%You can set a password afterwards so you never need the link again.%'
                   and r.html_body like '%You can set a password afterwards so you never need the link again.%')
     from notifications n cross join lateral render_notification(n.id) r
    where n.template_key = 'creator_invitation' and n.studio_id = :S and n.payload ->> 'invite_url' like '%/creator/%'));
select expect_true('134h the Send me a test sample carries the sentence',
  (select template_sample_context(:S, 'sample@example.com', 'Mari') ->> 'account_line'
          like '%You can set a password afterwards so you never need the link again.'));
create temp table t134g_rs as
select t134g_as(:OWN, format('select creator_invite(%L::uuid[], true)', array[t134g_app('c134g-existing@example.com')])) as r;
select expect_true('1 a re-send to the existing login stays the existing-account email, audited again',
  (select r ->> 'sent' = '1' from t134g_rs)
  and (select count(*) = 2 from audit_logs where action = 'creator.attached_existing_account'
         and entity_id = t134g_app('c134g-existing@example.com'))
  and (select count(*) = 2 and bool_and(payload ->> 'invite_url' like '%/login?next=/creator') from notifications
        where template_key = 'creator_invitation' and member_id = 'c134a000-0000-0000-0000-00000000ae01'));

-- Attach at /creator/{token}: the new person signs in with the invited address.
create temp table t134g_tok as
select substring(payload ->> 'invite_url' from '/creator/([0-9a-f]+)$') as tok
  from notifications where template_key = 'creator_invitation' and member_id = t134g_mem('c134g-new@creator.example');
grant select on t134g_tok to authenticated;
select expect_text('1 /creator/{token} signed in with the invited address: attached',
  t134g_as(:U2, format('select creator_claim(%L)', (select tok from t134g_tok))) ->> 'ok', 'true');
select expect_true('1 the login is bound to the creator''s member row',
  (select user_id = :U2 from members where id = t134g_mem('c134g-new@creator.example')));
select expect_text('1 the existing login''s bootstrap has the creator side',
  t134g_boot(:U1) ->> 'has_creator', 'true');

-- =============================================================================
-- 2. The open creator item (the cold start)
-- =============================================================================
select expect_text('2 invited, a session open in a round with room: open item',
  t134g_boot(:U2) ->> 'creator_open', 'true');
update class_occurrences set status = 'cancelled' where id in (:C1, :C2, :CX);
select expect_text('2 invited, no session to book: nothing open', t134g_boot(:U2) ->> 'creator_open', 'false');
update class_occurrences set status = 'scheduled' where id in (:C1, :C2, :CX);
-- The round full: cap 1, one seat taken by someone else.
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('c134a000-0000-0000-0000-00000000bf99', :S, 'Fill', 'Seat', 'c134g-fill@example.com', 'lead');
create temp table t134g_fill as select t134g_bk(:C2, 'c134a000-0000-0000-0000-00000000bf99', 'booked') as b;
insert into creator_rounds (studio_id, campaign_id, month, cap)
select :S, (select id from t134g_c), date_trunc('month', starts_at at time zone 'Asia/Manila')::date, 1
  from class_occurrences where id = :C1
on conflict (campaign_id, month) do update set cap = 1;
select expect_text('2 the round is full: nothing open', t134g_boot(:U2) ->> 'creator_open', 'false');
update bookings set status = 'cancelled', cancelled_at = now() where id = (select b from t134g_fill);
update class_occurrences set booked_count = booked_count - 1 where id = :C2;
update creator_rounds set cap = 24 where campaign_id = (select id from t134g_c);
update creator_campaigns set status = 'paused' where id = (select id from t134g_c);
select expect_text('2 the campaign paused: no session to book', t134g_boot(:U2) ->> 'creator_open', 'false');
update creator_campaigns set status = 'open' where id = (select id from t134g_c);
-- Booked ahead (through book_class, on the tryout).
select expect_true('2 Nina books C1 on her tryout',
  (select coalesce(r ->> 'err' is null and (r ->> 'booking_id') is not null, false)
     from (select t134g_as(:U2, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))', :C1, t134g_mem('c134g-new@creator.example'))) r) x));
select expect_text('2 a booking ahead: open item', t134g_boot(:U2) ->> 'creator_open', 'true');
update class_occurrences set status = 'cancelled' where id = :C2;
update bookings set status = 'cancelled', cancelled_at = now() where occurrence_id = :C1 and member_id = t134g_mem('c134g-new@creator.example');
-- Attended two days ago: the post is due.
select t134g_bk(:PAST, t134g_mem('c134g-new@creator.example'), 'attended');
select expect_text('2 attended, the post due: open item',
  (select (creator_progress_run(t134g_app('c134g-new@creator.example')) ->> 'status') || '/' || (t134g_boot(:U2) ->> 'creator_open')),
  'post_due/true');
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url, first_submitted_at)
values (:S, (select id from t134g_c), t134g_app('c134g-new@creator.example'), 'post', 'https://instagram.com/reel/x', 'https://instagram.com/p/x', now() - interval '1 day');
select expect_text('2 the post in, the insights due: open item',
  (select (creator_progress_run(t134g_app('c134g-new@creator.example')) ->> 'status') || '/' || (t134g_boot(:U2) ->> 'creator_open')),
  'insights_due/true');
insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, views, first_submitted_at)
values (:S, (select id from t134g_c), t134g_app('c134g-new@creator.example'), 'insights', 100, now());
select expect_text('2 the insights in: nothing open',
  (select (creator_progress_run(t134g_app('c134g-new@creator.example')) ->> 'status') || '/' || (t134g_boot(:U2) ->> 'creator_open')),
  'insights_in/false');
-- A winner with a visit whose Reel is due.
update creator_applicants set decision = 'winner', decision_at = now(), decision_by = :OWN,
       decision_round = date_trunc('month', now() at time zone 'Asia/Manila')::date
 where id = t134g_app('c134g-new@creator.example');
insert into creator_visit_reels (studio_id, campaign_id, applicant_id, membership_id, booking_id, class_day, class_name, due_on)
select :S, a.campaign_id, a.id, a.tryout_membership_id,
       (select id from bookings where occurrence_id = :PAST and member_id = a.member_id),
       current_date - 1, 'Reformer', current_date + 5
  from creator_applicants a where a.id = t134g_app('c134g-new@creator.example');
select expect_text('2 a winner with a Reel due: open item',
  (select (creator_progress_run(t134g_app('c134g-new@creator.example')) ->> 'status') || '/' || (t134g_boot(:U2) ->> 'creator_open')),
  'winner_reel_due/true');
update creator_visit_reels set reel_url = 'https://instagram.com/reel/y', submitted_at = now()
 where applicant_id = t134g_app('c134g-new@creator.example');
select expect_text('2 the Reel in: nothing open', t134g_boot(:U2) ->> 'creator_open', 'false');
update class_occurrences set status = 'scheduled' where id = :C2;

-- =============================================================================
-- 3. One free class per person
-- =============================================================================
-- Fresh creator members, one per case, each with one creator-session booking.
insert into members (id, studio_id, first_name, last_name, email, phone, status, source) values
  ('c134a000-0000-0000-0000-00000000bf01', :S, 'Bo', 'Booked', 'c134g-b1@example.com', null, 'lead', 'creator_collab'),
  ('c134a000-0000-0000-0000-00000000bf02', :S, 'At', 'Attended', 'c134g-b2@example.com', null, 'lead', 'creator_collab'),
  ('c134a000-0000-0000-0000-00000000bf03', :S, 'No', 'Show', 'c134g-b3@example.com', '+639170000301', 'lead', 'creator_collab'),
  ('c134a000-0000-0000-0000-00000000bf04', :S, 'Ca', 'Cancelled', 'c134g-b4@example.com', null, 'lead', 'creator_collab'),
  ('c134a000-0000-0000-0000-00000000bf05', :S, 'St', 'Studio', 'c134g-b5@example.com', null, 'lead', 'creator_collab'),
  ('c134a000-0000-0000-0000-00000000bf06', :S, 'La', 'Late', 'c134g-b6@example.com', null, 'lead', 'creator_collab'),
  -- The no-show's twin: another row, same phone (Decision 98).
  ('c134a000-0000-0000-0000-00000000bf07', :S, 'Twin', 'Row', 'c134g-b7@example.com', '+639170000301', 'lead', 'website');
select t134g_bk(:C2, 'c134a000-0000-0000-0000-00000000bf01', 'booked');
select t134g_bk(:PAST, 'c134a000-0000-0000-0000-00000000bf02', 'attended');
select t134g_bk(:PAST, 'c134a000-0000-0000-0000-00000000bf03', 'no_show');
select t134g_bk(:C2, 'c134a000-0000-0000-0000-00000000bf04', 'cancelled');
select t134g_bk(:CX, 'c134a000-0000-0000-0000-00000000bf05', 'booked');
update class_occurrences set status = 'cancelled' where id = :CX;
update bookings set status = 'cancelled', cancelled_at = now() where occurrence_id = :CX;
select t134g_bk(:PAST, 'c134a000-0000-0000-0000-00000000bf06', 'late_cancelled');
select expect_text('3 booked, attended, no-show use it; cancelled, studio-cancelled, late-cancelled do not',
  (select string_agg(member_has_had_free(:S, id)::text, ',' order by id) from members
    where id::text like 'c134a000-0000-0000-0000-00000000bf0_' and id <> 'c134a000-0000-0000-0000-00000000bf07'),
  'true,true,true,false,false,false');
select expect_text('3 Decision 98: the no-show''s twin is a duplicate',
  free_first_eligibility_run(:S, 'c134a000-0000-0000-0000-00000000bf07') ->> 'reason', 'duplicate');
select expect_text('3 the studio-cancelled creator: still eligible',
  free_first_eligibility_run(:S, 'c134a000-0000-0000-0000-00000000bf05') ->> 'ok', 'true');
select expect_text('3 the booked creator: not first (as before)',
  free_first_eligibility_run(:S, 'c134a000-0000-0000-0000-00000000bf01') ->> 'reason', 'not_first');
-- The guest-pass branch: Nora (invited, tryout, never booked) holds a host-null pass.
insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, status)
values (:S, null, 'c134a000-0000-0000-0000-00000000ae03', 'c134g-nologin@example.com', :ORD, 'invited');
select expect_true('3 Nora holds only the tryout', member_is_creator_only('c134a000-0000-0000-0000-00000000ae03'));
select expect_text('3 the tryout no longer counts as a membership in the guest-pass branch',
  free_first_eligibility_run(:S, 'c134a000-0000-0000-0000-00000000ae03') ->> 'ok', 'true');
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining, expires_on)
values (:S, 'c134a000-0000-0000-0000-00000000ae03', 'c134a000-0000-0000-0000-0000000f0002', 'active', 500000, 'PHP', current_date, 10, current_date + 60);
select expect_text('3 a real plan still does',
  free_first_eligibility_run(:S, 'c134a000-0000-0000-0000-00000000ae03') ->> 'reason', 'already_had_free');
-- Ella already had a free first class; she still books her creator session.
select t134g_bk(:PAST, 'c134a000-0000-0000-0000-00000000ae01', 'attended', 'comp');
select expect_true('3 Ella has had her free class', member_has_had_free(:S, 'c134a000-0000-0000-0000-00000000ae01'));
select expect_text('3 she still books the creator session on her tryout',
  (select coalesce(r ->> 'err', r ->> 'status' || '/' || (r ->> 'payment_source'))
     from (select t134g_as(:U1, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))',
     :C2, 'c134a000-0000-0000-0000-00000000ae01')) r) x),
  'booked/class_pack');

-- =============================================================================
-- 4. Coaches are refused
-- =============================================================================
select expect_text('4 add with the coach''s staff email: PT409 with the sentence',
  (select (r ->> 'err') || ' ' || (r ->> 'msg') from (select t134g_as(:OWN, format('select creator_applicant_add(%L, %L)',
     (select id from t134g_c), '{"name":"Kai Coach","email":"C134G-coach@example.com","instagram_handle":"@kai"}')) r) x),
  'PT409 Coaches cannot join the creator programme on their coach account.');
select expect_text('4 add with the coach''s login email: refused too',
  t134g_as(:OWN, format('select creator_applicant_add(%L, %L)',
     (select id from t134g_c), '{"name":"Kai Coach","email":"c134g-coach-login@example.com","instagram_handle":"@kai2"}')) ->> 'err',
  'PT409');
insert into creator_applicants (studio_id, campaign_id, name, email, instagram_handle)
values (:S, (select id from t134g_c), 'Kai Coach', 'c134g-coach@example.com', '@kaicoach'),
       (:S, (select id from t134g_c), 'Olive Owner', 'c134g-own@example.com', '@olive');
select expect_true('4 invite skips the coach with the sentence; the owner is invitable',
  (select (r ->> 'sent') = '1'
          and r -> 'skipped' -> 0 ->> 'reason' = 'Coaches cannot join the creator programme on their coach account.'
          and r -> 'skipped' -> 0 ->> 'name' = 'Kai Coach'
     from (select t134g_as(:OWN, format('select creator_invite(%L::uuid[], false)',
             array[t134g_app('c134g-coach@example.com'), t134g_app('c134g-own@example.com')])) r) x));
select expect_true('4 the coach was not invited and has no member row from it',
  (select invited_at is null and member_id is null from creator_applicants where id = t134g_app('c134g-coach@example.com')));
update studio_staff set removed_at = now() where id = 'c134a000-0000-0000-0000-0000000aa0a4';
select expect_true('4 a coach removed from the staff is no longer refused',
  not creator_is_coach_email_run(:S, 'c134g-coach@example.com'));
update studio_staff set removed_at = null where id = 'c134a000-0000-0000-0000-0000000aa0a4';

-- =============================================================================
-- 5. The same booking on both sides
-- =============================================================================
select expect_true('5 Ella''s creator session: on her creator page and in her own bookings',
  (select (h -> 'campaigns' -> 0 -> 'booking' ->> 'occurrence_id') = :C2::text
     from (select t134g_as(:U1, format('select creator_home(%L)', :S)) h) x)
  and (t134g_as(:U1, format('select to_jsonb(count(*)) from bookings where occurrence_id = %L and status = ''booked''', :C2)))::text = '1');

-- =============================================================================
-- 6. Not creators
-- =============================================================================
select t134g_bk(:PAST, 'c134a000-0000-0000-0000-00000000ae12', 'attended', 'comp');
select expect_text('6 a member with a plan, a free-first member, a lead: no creator side, nothing open',
  (select string_agg((t134g_boot(u) ->> 'has_creator') || '/' || (t134g_boot(u) ->> 'creator_open'), ',' order by n)
     from (values (1, :UP::text), (2, :UF::text), (3, :UL::text)) v(n, u)),
  'false/false,false/false,false/false');
select expect_text('6 their creator page reads no campaign',
  (select string_agg(jsonb_array_length(t134g_as(u, format('select creator_home(%L)', :S)) -> 'campaigns')::text, ',' order by n)
     from (values (1, :UP::text), (2, :UF::text), (3, :UL::text)) v(n, u)),
  '0,0,0');

-- =============================================================================
-- 7. Grants
-- =============================================================================
select expect_true('7 the internals are closed to client roles',
  not has_function_privilege('authenticated', 'creator_is_coach_email_run(uuid,text)', 'execute')
  and not has_function_privilege('authenticated', 'member_creator_open_run(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'member_has_had_free(uuid,uuid)', 'execute')
  and not has_function_privilege('anon', 'member_bootstrap(text)', 'execute')
  and not has_function_privilege('anon', 'creator_invite(uuid[],boolean)', 'execute')
  and has_function_privilege('authenticated', 'member_bootstrap(text)', 'execute'));
select expect_num('7 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134g\_%' and p.proname <> 'call_jsonb'), 16);

select 'creator_sides_test: ALL PASSED';
