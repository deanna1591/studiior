-- =============================================================================
-- Step 57, Decision 114 (a): marketing consent is asked on every sign-up path.
-- UUID space 114a0000, checked free. Run after `supabase db reset` (run-suites
-- gives it its own database).
--   1. Self sign-up: box ticked, unticked, no answer, an answer from another studio
--   2. The finish screen: own row only, for owner, manager and front desk too
--   3. Rows made by somebody else (real calls for guest, friend and chat)
--   4. Linking an existing row, by email and by claim link, for every source
--   5. An unsubscribe or an earlier answer is never overridden
--   6. The Home question, the Account switch, the profile box, the unsubscribe link
--   7. Who is asked (member_bootstrap.ask_marketing)
--   8. The backfill: answered_at only
--   9. A merge keeps an answer   10. Campaigns leave out test accounts
--  11. Grants: the internals are closed; anon is sixteen
-- =============================================================================
\set ON_ERROR_STOP on

-- Decision 90 (b) (16) closed book_guest to members. This suite still proves what
-- the function does, so it opens the function to its own callers, here only.
grant execute on function book_guest(uuid, text, text, text) to authenticated;
set client_min_messages to notice;

create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_num(label text, actual bigint, want bigint)
returns void language sql as $$ select expect_text(label, actual::text, want::text) $$;
create or replace function expect_true(label text, actual boolean)
returns void language sql as $$ select expect_text(label, actual::text, 'true') $$;

-- Run one statement as a signed-in person; errors come back as {err}.
create or replace function t114_as(uid uuid, sql text) returns jsonb language plpgsql as $$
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
-- A confirmed login carrying a sign-up answer (or none).
create or replace function t114_user(p_email text, p_meta jsonb default '{}') returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  values (v, p_email, now(), jsonb_build_object('full_name', 'Test Person') || p_meta);
  return v;
end $$;
create or replace function t114_meta(p_on boolean, p_slug text default 'c114a-s') returns jsonb language sql as
$$ select jsonb_build_object('marketing_opt_in', p_on, 'marketing_studio', p_slug) $$;
create or replace function t114_claim(uid uuid, p_studio uuid default '114a0000-0000-0000-0000-000000000001') returns uuid language plpgsql as $$
declare r jsonb;
begin
  r := t114_as(uid, format('select to_jsonb(claim_member_by_email(%L))', p_studio));
  if r ? 'err' or r ->> 'failure_reason' is not null then raise exception 'BAD  claim: %', r; end if;
  return (r ->> 'member_id')::uuid;
end $$;
-- "opt_in/answered/unsubscribed", the whole consent state in one string.
create or replace function t114_state(m uuid) returns text language sql as $$
  select case when marketing_opt_in then 'on' else 'off' end
      || case when marketing_answered_at is null then ', not answered' else ', answered' end
      || case when marketing_unsubscribed_at is null then '' else ', unsubscribed' end
    from members where id = m $$;
create or replace function t114_audit(m uuid) returns text language sql as $$
  select string_agg((before ->> 'marketing_opt_in') || '>' || (after ->> 'marketing_opt_in') || ' ' || (after ->> 'source'), '; ' order by created_at, id)
    from audit_logs where entity_id = m and action = 'member.marketing_set' $$;
create or replace function t114_ask(uid uuid) returns text language sql as $$
  select t114_as(uid, 'select to_jsonb(b) from member_bootstrap(''c114a-s'') b limit 1') ->> 'ask_marketing' $$;

\set S '''114a0000-0000-0000-0000-000000000001'''
\set S2 '''114a0000-0000-0000-0000-000000000002'''
\set LOC '''114a0000-0000-0000-0000-00000000000a'''
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:S, 'Consent Studio', 'c114a-s', 'Asia/Manila', 'PHP', 'PH', 'active'),
  (:S2, 'Other Studio', 'c114a-t', 'Asia/Manila', 'PHP', 'PH', 'active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, guest_passes_enabled, messages_enabled, website_chat_enabled,
                             booking_window_days, booking_cutoff_minutes) values
  (:S, false, true, true, true, true, 60, 0), (:S2, false, true, false, false, false, 60, 0);
insert into locations (id, studio_id, name, is_primary) values (:LOC, :S, 'Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values ('114a0000-0000-0000-0000-0000000000b1', :S, :LOC, 'Room 1', 10);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values ('114a0000-0000-0000-0000-0000000000c1', :S, 'Reformer', 50, 10);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('114a0000-0000-0000-0000-0000000000f1', :S, '10 Pack', 'class_pack', 900000, 'PHP', 10, 90, 'public', 'active');

-- Staff: an owner, a manager and a front desk login, and a coach.
insert into auth.users (id, email, email_confirmed_at) values
  ('114a0000-0000-0000-0000-0000000000a1', 'own@114a.example', now()),
  ('114a0000-0000-0000-0000-0000000000a2', 'mgr@114a.example', now()),
  ('114a0000-0000-0000-0000-0000000000a3', 'desk@114a.example', now()),
  ('114a0000-0000-0000-0000-0000000000a4', 'coach@114a.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like '114a0000%';
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('114a0000-0000-0000-0000-000000aaa0a1', :S, '114a0000-0000-0000-0000-0000000000a1', 'own@114a.example', 'owner', 'active'),
  ('114a0000-0000-0000-0000-000000aaa0a2', :S, '114a0000-0000-0000-0000-0000000000a2', 'mgr@114a.example', 'manager', 'active'),
  ('114a0000-0000-0000-0000-000000aaa0a3', :S, '114a0000-0000-0000-0000-0000000000a3', 'desk@114a.example', 'front_desk', 'active'),
  ('114a0000-0000-0000-0000-000000aaa0a4', :S, '114a0000-0000-0000-0000-0000000000a4', 'coach@114a.example', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('114a0000-0000-0000-0000-0000000000d1', :S, '114a0000-0000-0000-0000-000000aaa0a4', 'Kai Coach', 'active');
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, name, starts_at, ends_at, capacity, status, staffing) values
  ('114a0000-0000-0000-0000-00000000cc01', :S, :LOC, '114a0000-0000-0000-0000-0000000000c1', '114a0000-0000-0000-0000-0000000000b1',
   '114a0000-0000-0000-0000-0000000000d1', 'Reformer', date_trunc('hour', now()) + interval '3 days', date_trunc('hour', now()) + interval '3 days 50 minutes', 10, 'scheduled', 'assigned'),
  ('114a0000-0000-0000-0000-00000000cc02', :S, :LOC, '114a0000-0000-0000-0000-0000000000c1', '114a0000-0000-0000-0000-0000000000b1',
   '114a0000-0000-0000-0000-0000000000d1', 'Reformer', date_trunc('hour', now()) + interval '4 days', date_trunc('hour', now()) + interval '4 days 50 minutes', 10, 'scheduled', 'assigned');

\echo '--- 1. self sign-up (the confirmation link, and a /buy buyer: the same claim) ---'
do $$
declare u uuid; m uuid;
begin
  u := t114_user('tick@114a.example', t114_meta(true)); m := t114_claim(u);
  perform expect_text('1 box ticked', t114_state(m), 'on, answered');
  perform expect_text('1 ticked is audited', t114_audit(m), 'false>true signup');
  perform expect_text('1 ticked is not asked', t114_ask(u), 'false');
  perform t114_claim(u);
  perform expect_text('1 a second claim writes nothing more', t114_audit(m), 'false>true signup');

  u := t114_user('untick@114a.example', t114_meta(false)); m := t114_claim(u);
  perform expect_text('1 box unticked', t114_state(m), 'off, answered');
  perform expect_text('1 unticked is audited', t114_audit(m), 'false>false signup');
  perform expect_text('1 unticked is never asked', t114_ask(u), 'false');

  -- A login made before this build, or by a creator sign-in link: no answer.
  u := t114_user('none@114a.example'); m := t114_claim(u);
  perform expect_text('1 no answer carried', t114_state(m), 'off, not answered');
  perform expect_text('1 no answer, no audit', t114_audit(m), null);
  perform expect_text('1 no answer is asked', t114_ask(u), 'true');

  -- One login is one person across studios: a yes elsewhere is not a yes here.
  u := t114_user('elsewhere@114a.example', t114_meta(true, 'c114a-t')); m := t114_claim(u);
  perform expect_text('1 a yes given at another studio is not used', t114_state(m), 'off, not answered');
  m := t114_claim(u, '114a0000-0000-0000-0000-000000000002');
  perform expect_text('1 and is used at its own studio', t114_state(m), 'on, answered');

  u := t114_user('junk@114a.example', '{"marketing_opt_in":"maybe","marketing_studio":"c114a-s"}'); m := t114_claim(u);
  perform expect_text('1 an unreadable answer is no answer', t114_state(m), 'off, not answered');
end $$;

\echo '--- 2. the finish screen ---'
do $$
declare u uuid; m uuid; r jsonb; v_before text; v_after text; v_staff uuid;
  fin constant text := 'select to_jsonb(member_answer_marketing(''114a0000-0000-0000-0000-000000000001'', %L, ''finish''))';
begin
  u := t114_user('fin1@114a.example'); m := t114_claim(u);
  perform expect_text('2 finish, ticked', t114_as(u, format(fin, true))::text, 'true');
  perform expect_text('2 finish, ticked: state', t114_state(m), 'on, answered');
  u := t114_user('fin2@114a.example'); m := t114_claim(u); perform t114_as(u, format(fin, false));
  perform expect_text('2 finish, unticked', t114_state(m), 'off, answered');
  -- Unticked on the first screen, then ticked by hand on the finish screen.
  u := t114_user('fin3@114a.example', t114_meta(false)); m := t114_claim(u); perform t114_as(u, format(fin, true));
  perform expect_text('2 the finish box updates this sign-up''s own answer', t114_state(m), 'on, answered');
  -- Somebody who already said No thanks opens /signup again: the ticked default changes nothing.
  u := t114_user('fin4@114a.example'); m := t114_claim(u);
  perform t114_as(u, 'select to_jsonb(member_answer_marketing(''114a0000-0000-0000-0000-000000000001'', false, ''question''))');
  perform expect_text('2 finish yes after an earlier no is not recorded', t114_as(u, format(fin, true))::text, 'false');
  perform expect_text('2 the earlier no stands', t114_state(m), 'off, answered');

  -- (7) Owner, manager, front desk and coach: no member row, then their own row only.
  foreach v_staff in array array['114a0000-0000-0000-0000-0000000000a1', '114a0000-0000-0000-0000-0000000000a2',
                                 '114a0000-0000-0000-0000-0000000000a3', '114a0000-0000-0000-0000-0000000000a4']::uuid[] loop
    select string_agg(id || t114_state(id), ',' order by id) into v_before from members;
    r := t114_as(v_staff, format(fin, false));
    select string_agg(id || t114_state(id), ',' order by id) into v_after from members;
    perform expect_text('2 staff login with no member row is told so', r ->> 'err', 'PT404');
    perform expect_true('2 and no member changed', v_before = v_after);
    m := t114_claim(v_staff);
    select string_agg(id || t114_state(id), ',' order by id) into v_before from members where id <> m;
    perform t114_as(v_staff, format(fin, true));
    select string_agg(id || t114_state(id), ',' order by id) into v_after from members where id <> m;
    perform expect_text('2 staff login changes its own row', t114_state(m), 'on, answered');
    perform expect_true('2 and nobody else''s', v_before = v_after);
  end loop;
  perform expect_text('2 a signed-in stranger is told so',
    t114_as(t114_user('stranger@114a.example'), format(fin, true)) ->> 'err', 'PT404');
  perform expect_text('2 an empty answer is refused', t114_as(u, format(fin, null::text)) ->> 'err', 'PT422');
end $$;

\echo '--- 3. rows made by somebody else start unanswered ---'
do $$
declare h uuid; hm uuid; r jsonb; x record;
begin
  h := t114_user('host@114a.example'); hm := t114_claim(h);
  update members set phone = '+639170001140', status = 'active', waiver_signed_at = now() where id = hm;
  perform activate_purchase('114a0000-0000-0000-0000-000000000001', hm, '114a0000-0000-0000-0000-0000000000f1', 900000, 'PHP');
  r := t114_as(h, $q$select book_guest('114a0000-0000-0000-0000-00000000cc01','guest@114a.example','Gwen','Guest')::jsonb$q$);
  if not coalesce((r ->> 'ok')::boolean, false) then raise exception 'BAD  book_guest: %', r; end if;
  r := t114_as(h, $q$select book_friend('114a0000-0000-0000-0000-00000000cc02','Fia','Friend','friend@114a.example','09171140002')::jsonb$q$);
  if not coalesce((r ->> 'ok')::boolean, false) then raise exception 'BAD  book_friend: %', r; end if;
  perform website_message_begin('c114a-s', 'Cleo', 'chat@114a.example', null, 'Hello', 'https://example.com', null);
  for x in select id, source from members where email in ('guest@114a.example', 'friend@114a.example', 'chat@114a.example') loop
    perform expect_text('3 ' || x.source || ' row', t114_state(x.id), 'off, not answered');
  end loop;
  perform expect_num('3 guest, friend and chat rows exist',
    (select count(*) from members where email in ('guest@114a.example', 'friend@114a.example', 'chat@114a.example')), 3);
  -- Every other maker leaves consent to the column defaults (off, never answered).
  perform expect_text('3 no function that makes somebody else''s row writes consent',
    (select string_agg(proname, ',') from pg_proc where pronamespace = 'public'::regnamespace
       and proname in ('add_walk_in','book_friend','book_group','book_guest','creator_invite','import_commit','private_book_run','swap_group_guest','website_message_begin')
       and prosrc ~ 'marketing_(opt_in|answered_at)'), null);
end $$;

\echo '--- 4. linking a login to an existing row, for every source ---'
do $$
declare s text; u uuid; m uuid; tok text; r jsonb; v_on boolean;
begin
  foreach s in array array['guest_pass','friend_of_member','group','private_companion','front_desk','import','creator_collab','website_chat'] loop
    foreach v_on in array array[true, false] loop
      insert into members (studio_id, first_name, last_name, email, status, source)
      values ('114a0000-0000-0000-0000-000000000001', 'Row', 'Waiting', s || v_on || '@114a.example', 'lead', nullif(s, 'import')) returning id into m;
      u := t114_user(s || v_on || '@114a.example', t114_meta(v_on));
      perform expect_true('4 ' || s || ': the same row is linked', t114_claim(u) = m);
      perform expect_text('4 ' || s || ': the answer is applied', t114_state(m), case when v_on then 'on' else 'off' end || ', answered');
      perform expect_text('4 ' || s || ': audited', t114_audit(m), 'false>' || v_on || ' signup_link');
    end loop;
  end loop;

  -- The real guest, friend and chat rows of part 3.
  foreach s in array array['guest@114a.example', 'friend@114a.example', 'chat@114a.example'] loop
    m := t114_claim(t114_user(s, t114_meta(true)));
    perform expect_text('4 ' || s, t114_state(m), 'on, answered');
  end loop;

  -- The claim link, new login: no box on that screen, so Home asks.
  insert into members (studio_id, first_name, last_name, email, status, source)
  values ('114a0000-0000-0000-0000-000000000001', 'Claim', 'New', 'claimnew@114a.example', 'lead', 'guest_pass') returning id into m;
  insert into member_invites (studio_id, member_id, email, token_hash, expires_at)
  values ('114a0000-0000-0000-0000-000000000001', m, 'claimnew@114a.example', encode(extensions.digest('tok114a1','sha256'),'hex'), now() + interval '7 days');
  r := to_jsonb(claim_member_account('tok114a1', 'a-good-password', null));
  perform expect_text('4 claim link, new login', t114_state(m), 'off, not answered');
  perform expect_text('4 claim link, new login is asked', t114_ask((r ->> 'user_id')::uuid), 'true');
  -- The claim link, a login that already answered at this studio's sign-up.
  insert into members (studio_id, first_name, last_name, email, status, source)
  values ('114a0000-0000-0000-0000-000000000001', 'Claim', 'Old', 'claimold@114a.example', 'lead', 'guest_pass') returning id into m;
  perform t114_user('claimold@114a.example', t114_meta(true));
  insert into member_invites (studio_id, member_id, email, token_hash, expires_at)
  values ('114a0000-0000-0000-0000-000000000001', m, 'claimold@114a.example', encode(extensions.digest('tok114a2','sha256'),'hex'), now() + interval '7 days');
  perform claim_member_account('tok114a2', 'a-good-password', null);
  perform expect_text('4 claim link, the sign-up answer is applied', t114_state(m), 'on, answered');
  perform expect_text('4 claim link, audited', t114_audit(m), 'false>true claim');
end $$;

\echo '--- 5. an unsubscribe or an earlier answer is never overridden ---'
do $$
declare u uuid; m uuid; v_at timestamptz;
begin
  insert into members (studio_id, first_name, last_name, email, status, source, marketing_opt_in, marketing_unsubscribed_at)
  values ('114a0000-0000-0000-0000-000000000001', 'Un', 'Sub', 'unsub@114a.example', 'lead', 'guest_pass', false, now() - interval '9 days') returning id into m;
  u := t114_user('unsub@114a.example', t114_meta(true)); perform t114_claim(u);
  perform expect_text('5 unsubscribed, then signs up ticked', t114_state(m), 'off, not answered, unsubscribed');
  perform expect_text('5 no audit of a change', t114_audit(m), null);
  perform expect_text('5 unsubscribed is never asked', t114_ask(u), 'false');
  perform expect_text('5 a finish yes does not lift it',
    t114_as(u, 'select to_jsonb(member_answer_marketing(''114a0000-0000-0000-0000-000000000001'', true, ''finish''))')::text, 'false');
  perform expect_text('5 a question yes does not lift it',
    t114_as(u, 'select to_jsonb(member_answer_marketing(''114a0000-0000-0000-0000-000000000001'', true, ''question''))')::text, 'false');
  perform expect_text('5 still unsubscribed', t114_state(m), 'off, not answered, unsubscribed');

  v_at := now() - interval '5 days';
  insert into members (studio_id, first_name, last_name, email, status, source, marketing_opt_in, marketing_answered_at)
  values ('114a0000-0000-0000-0000-000000000001', 'Said', 'No', 'saidno@114a.example', 'lead', 'guest_pass', false, v_at) returning id into m;
  perform t114_claim(t114_user('saidno@114a.example', t114_meta(true)));
  perform expect_text('5 an earlier no stands', t114_state(m), 'off, answered');
  perform expect_true('5 and keeps its own time', (select marketing_answered_at = v_at from members where id = m));
end $$;

\echo '--- 6. every way to answer ---'
do $$
declare u uuid; m uuid; o uuid;
  q constant text := 'select to_jsonb(member_answer_marketing(''114a0000-0000-0000-0000-000000000001'', %L, %L))';
begin
  u := t114_user('yes@114a.example'); m := t114_claim(u);
  perform t114_as(u, format(q, true, 'question'));
  perform expect_text('6 Yes, please', t114_state(m), 'on, answered');
  perform expect_text('6 Yes, please is audited', t114_audit(m), 'false>true question');
  perform expect_text('6 and not asked again', t114_ask(u), 'false');

  u := t114_user('nothanks@114a.example'); m := t114_claim(u);
  perform expect_text('6 asked before', t114_ask(u), 'true');
  perform t114_as(u, format(q, false, 'question'));
  perform expect_text('6 No thanks', t114_state(m), 'off, answered');
  perform expect_text('6 No thanks never asks again', t114_ask(u), 'false');

  -- The Account switch.
  u := t114_user('switch@114a.example'); m := t114_claim(u);
  perform t114_as(u, 'select to_jsonb(member_set_marketing(true)::text)');
  perform expect_text('6 Account switch on', t114_state(m), 'on, answered');
  perform t114_as(u, 'select to_jsonb(member_set_marketing(false)::text)');
  perform expect_text('6 Account switch off', t114_state(m), 'off, answered');
  perform expect_num('6 both are audited', (select count(*) from audit_logs where entity_id = m and action = 'member.marketing_set' and after ->> 'source' = 'account'), 2);
  perform expect_text('6 switched off is not asked', t114_ask(u), 'false');

  -- The unsubscribe link, then back on under Account, and by the profile box.
  perform t114_as(u, 'select to_jsonb(member_set_marketing(true)::text)');
  update members set marketing_answered_at = null where id = m;
  perform unsubscribe_marketing((select marketing_token from members where id = m));
  perform expect_text('6 the unsubscribe link is an answer', t114_state(m), 'off, answered, unsubscribed');
  perform t114_as(u, format(q, true, 'profile'));
  perform expect_text('6 turned back on under Account', t114_state(m), 'on, answered');
  perform expect_text('6 an unknown source is refused', t114_as(u, format(q, true, 'other')) ->> 'err', 'PT422');

  -- A member cannot write the new column or another studio's row directly.
  perform expect_text('6 answered_at is not the member''s to write directly',
    t114_as(u, format('with x as (update members set marketing_answered_at = null where id = %L returning 1) select to_jsonb(count(*)) from x', m)) ->> 'err', 'PT403');
  o := t114_claim(u, '114a0000-0000-0000-0000-000000000002');
  perform t114_as(u, format(q, false, 'question'));
  perform expect_text('6 an answer here leaves the other studio alone', t114_state(o), 'off, not answered');
end $$;

\echo '--- 7. who is asked ---'
do $$
declare u uuid; m uuid; c uuid := '114a0000-0000-0000-0000-0000000000a4'; p uuid;
begin
  u := t114_user('who@114a.example'); m := t114_claim(u);
  perform expect_text('7 never answered, off: asked', t114_ask(u), 'true');
  update members set is_test_account = true where id = m;
  perform expect_text('7 a test account is not', t114_ask(u), 'false');
  update members set is_test_account = false, marketing_opt_in = true where id = m;
  perform expect_text('7 already on is not', t114_ask(u), 'false');
  update members set marketing_opt_in = false where id = m;
  perform expect_text('7 asked again once none applies', t114_ask(u), 'true');

  insert into membership_plans (studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, restrictions)
  values ('114a0000-0000-0000-0000-000000000001', 'Creator tryout', 'class_pack', 0, 'PHP', 1, 30, 'staff_only', 'active',
          jsonb_build_object('creator_campaign_id', gen_random_uuid())) returning id into p;
  insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining)
  values ('114a0000-0000-0000-0000-000000000001', m, p, 'active', 0, 'PHP', current_date, 1);
  perform expect_text('7 a creator-only account is not', t114_ask(u), 'false');
  insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, credits_remaining)
  values ('114a0000-0000-0000-0000-000000000001', m, '114a0000-0000-0000-0000-0000000000f1', 'active', 900000, 'PHP', current_date, 10);
  perform expect_text('7 a creator with a real plan is', t114_ask(u), 'true');

  update members set marketing_opt_in = false, marketing_answered_at = null where user_id = c;
  perform expect_text('7 a coach is not', t114_ask(c), 'false');
  update studio_staff set status = 'inactive' where user_id = c;
  perform expect_text('7 a former coach is', t114_ask(c), 'true');
  update studio_staff set status = 'active' where user_id = c;
end $$;

\echo '--- 8. the backfill (the migration''s own statement, kept identical by test/marketing-consent.test.mjs) ---'
insert into members (id, studio_id, first_name, last_name, email, status, marketing_opt_in, marketing_unsubscribed_at, is_demo) values
  ('114a0000-0000-0000-0000-0000000b0001', :S, 'Off', 'Again', 'bf1@114a.example', 'lead', false, null, false),
  ('114a0000-0000-0000-0000-0000000b0002', :S, 'Still', 'On', 'bf2@114a.example', 'lead', true, null, false),
  ('114a0000-0000-0000-0000-0000000b0003', :S, 'Never', 'Asked', 'bf3@114a.example', 'lead', false, null, false),
  ('114a0000-0000-0000-0000-0000000b0004', :S, 'Un', 'Subbed', 'bf4@114a.example', 'lead', false, '2026-11-30 10:00+08', false),
  ('114a0000-0000-0000-0000-0000000b0005', :S, 'Link', 'Audit', 'bf5@114a.example', 'lead', false, null, false),
  ('114a0000-0000-0000-0000-0000000b0006', :S, 'Demo', 'Row', 'bf6@114a.example', 'lead', false, '2026-11-30 10:00+08', true);
insert into audit_logs (studio_id, action, entity_table, entity_id, created_at) values
  (:S, 'member.marketing_backfilled', 'members', '114a0000-0000-0000-0000-0000000b0001', '2026-11-17 07:26+08'),
  (:S, 'member.marketing_backfilled', 'members', '114a0000-0000-0000-0000-0000000b0002', '2026-11-17 07:26+08'),
  (:S, 'member.marketing_unsubscribed', 'members', '114a0000-0000-0000-0000-0000000b0005', '2026-12-01 09:00+08');
create temp table t114_before as select id, marketing_opt_in, updated_at from members;
-- backfill:start
  update members m
     set marketing_answered_at = x.at
    from (
      select m2.id,
             case
               -- (2) an unsubscribe, or an audit of a choice
               when m2.marketing_unsubscribed_at is not null or c.at is not null
                 then greatest(m2.marketing_unsubscribed_at, c.at)
               -- (8) switched on by the backfill and off again now
               when b.at is not null and not m2.marketing_opt_in
                 then greatest(m2.updated_at, b.at)
             end as at
        from members m2
        left join lateral (select max(a.created_at) as at from audit_logs a
                            where a.entity_id = m2.id and a.action = 'member.marketing_unsubscribed') c on true
        left join lateral (select max(a.created_at) as at from audit_logs a
                            where a.entity_id = m2.id and a.action = 'member.marketing_backfilled') b on true
       where not coalesce(m2.is_demo, false)
    ) x
   where m.id = x.id and x.at is not null and m.marketing_answered_at is null;
-- backfill:end
select expect_text('8 switched on by the backfill, off again: answered', t114_state('114a0000-0000-0000-0000-0000000b0001'), 'off, answered');
select expect_true('8 at the last known time', (select m.marketing_answered_at = b.updated_at from members m join t114_before b using (id) where id = '114a0000-0000-0000-0000-0000000b0001'));
select expect_text('8 switched on by the backfill, still on: that is no choice', t114_state('114a0000-0000-0000-0000-0000000b0002'), 'on, not answered');
select expect_text('8 never asked: left null', t114_state('114a0000-0000-0000-0000-0000000b0003'), 'off, not answered');
select expect_true('8 unsubscribed: answered then', (select marketing_answered_at = marketing_unsubscribed_at from members where id = '114a0000-0000-0000-0000-0000000b0004'));
select expect_true('8 an audit of a choice: answered then', (select marketing_answered_at = '2026-12-01 09:00+08' from members where id = '114a0000-0000-0000-0000-0000000b0005'));
select expect_true('8 a demo row is left alone', (select is_demo and marketing_answered_at is null from members where id = '114a0000-0000-0000-0000-0000000b0006'));
select expect_num('8 no consent changed', (select count(*) from members m join t114_before b using (id) where m.marketing_opt_in is distinct from b.marketing_opt_in), 0);

\echo '--- 9. a merge keeps an answer ---'
insert into members (id, studio_id, first_name, last_name, email, status, marketing_answered_at) values
  ('114a0000-0000-0000-0000-0000000e0001', :S, 'Mer', 'Ge', 'keep@114a.example', 'active', null),
  ('114a0000-0000-0000-0000-0000000e0002', :S, 'Mer', 'Ge', 'gone@114a.example', 'active', now() - interval '2 days');
do $$
declare r jsonb;
begin
  r := t114_as('114a0000-0000-0000-0000-0000000000a1', $q$select to_jsonb(merge_members('114a0000-0000-0000-0000-0000000e0001','114a0000-0000-0000-0000-0000000e0002'))$q$);
  if r ? 'err' then raise exception 'BAD  merge: %', r; end if;
  perform expect_text('9 the kept member is not asked again', t114_state('114a0000-0000-0000-0000-0000000e0001'), 'off, answered');
end $$;

\echo '--- 10. campaigns leave out test accounts ---'
do $$
declare a uuid; m uuid;
begin
  insert into campaign_audiences (studio_id, name, conditions, template_keys, send_dow, priority, status)
  values ('114a0000-0000-0000-0000-000000000001', 'Leads', '{"status":"lead"}', array['convert_week_2'], 0, 1, 'active') returning id into a;
  insert into members (studio_id, first_name, last_name, email, status, marketing_opt_in)
  values ('114a0000-0000-0000-0000-000000000001', 'Cam', 'Paign', 'cam@114a.example', 'lead', true) returning id into m;
  perform expect_true('10 an opted-in lead matches', campaign_audience_for('114a0000-0000-0000-0000-000000000001', m) = a);
  update members set is_test_account = true where id = m;
  perform expect_true('10 the same lead as a test account does not', campaign_audience_for('114a0000-0000-0000-0000-000000000001', m) is null);
  perform expect_text('10 and no campaign or convert email is wanted for it',
    concat_ws(',', notification_wanted(m, 'campaign'), notification_wanted(m, 'convert_week_2'), notification_wanted(m, 'keep_drifting')), 'f,f,f');
end $$;

\echo '--- 11. grants ---'
select expect_num('11 the internals are closed to clients', (select count(*) from pg_proc p where pronamespace = 'public'::regnamespace
  and proname in ('marketing_apply_signup_run', 'member_ask_marketing_run')
  and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))), 0);
select expect_num('11 the answer and the bootstrap are for signed-in members', (select count(*) from pg_proc p where pronamespace = 'public'::regnamespace
  and proname in ('member_answer_marketing', 'member_bootstrap')
  and has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute')), 2);
select expect_num('11 the anon surface is exactly sixteen', (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
  and has_function_privilege('anon', p.oid, 'execute') and p.proname not like 'expect\_%' and p.proname not like 't114\_%'), 16);
\echo '--- consent_114a_test complete ---'
