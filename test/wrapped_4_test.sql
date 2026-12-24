-- =============================================================================
-- Decision 152, build 4: the staff page, Publish, Pause and Resume, the email
-- and the push, the settings, the coach poster and the studio font.
-- UUID space: f155.
--
-- Covers: only owners and managers reach the page's read and every write; the
-- counts; publish refused before the season's end unless the owner confirms a
-- second time; on publish one email to each eligible member WITH marketing
-- consent and one push to each eligible member with push on, at the hour the
-- existing quiet-hours rule gives; nothing to a staff login, a test account, a
-- member with no class, no consent or the push switch off; pause hides the
-- banner and the page at once, keeps an offer already started and holds what
-- has not left; resume tells nobody twice; the test email goes only to its
-- sender; settings saved with an audit row; the poster, the style and the font
-- refused for other roles and other studios; a plan that renews by itself;
-- grants; anon stays SIXTEEN.
--
-- The season runs from 56 days ago to 2 days from now (so publishing it is
-- "early"); a second, finished season proves the ordinary publish.
-- =============================================================================
\set A   '''f1550000-0000-0000-0000-000000000001'''
\set B   '''f1550000-0000-0000-0000-000000000002'''
\set LOC '''f1550000-0000-0000-0000-00000000000c'''
\set SA  '''f1550000-0000-0000-0000-0000000005a1'''
\set SB  '''f1550000-0000-0000-0000-0000000005b1'''
\set M1  '''f1550000-0000-0000-0000-00000000a001'''
\set M2  '''f1550000-0000-0000-0000-00000000a002'''
\set M3  '''f1550000-0000-0000-0000-00000000a003'''
\set M4  '''f1550000-0000-0000-0000-00000000a004'''
\set M5  '''f1550000-0000-0000-0000-00000000a005'''
\set M6  '''f1550000-0000-0000-0000-00000000a006'''
\set M7  '''f1550000-0000-0000-0000-00000000a007'''
\set M8  '''f1550000-0000-0000-0000-00000000a008'''
\set M9  '''f1550000-0000-0000-0000-00000000a009'''
\set OTH '''f1550000-0000-0000-0000-00000000a00b'''
\set C1  '''f1550000-0000-0000-0000-0000000d00d1'''
\set UOWNER  '''f1550000-0000-0000-0000-0000000000a1'''
\set UC1     '''f1550000-0000-0000-0000-0000000000a2'''
\set UDESK   '''f1550000-0000-0000-0000-0000000000a3'''
\set UOWNERB '''f1550000-0000-0000-0000-0000000000b1'''
\set UNOBODY '''f1550000-0000-0000-0000-00000000a0ff'''
\set P5    '''f1550000-0000-0000-0000-0000000cc005'''
\set P10   '''f1550000-0000-0000-0000-0000000cc010'''
\set PM    '''f1550000-0000-0000-0000-0000000cc008'''
\set PU    '''f1550000-0000-0000-0000-0000000cc0ff'''
\set PEND  '''f1550000-0000-0000-0000-0000000cc0e0'''
\set PARCH '''f1550000-0000-0000-0000-0000000cc0a0'''
\set PI    '''f1550000-0000-0000-0000-0000000cc003'''
\set PB    '''f1550000-0000-0000-0000-0000000cc0b0'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
-- Act as a signed-in person: run one statement, give back its text result.
create or replace function t_as(p_user uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  set local role authenticated;
  begin
    execute p_sql into r;
  exception when others then
    r := 'ERR ' || sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  return r;
end $$;
create or replace function t_anon(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  set local role anon;
  begin
    execute p_sql into r;
  exception when others then
    r := 'ERR ' || sqlstate;
  end;
  reset role;
  return r;
end $$;
create or replace function t_k(p_n int) returns uuid language sql as $$
  select ('f1550000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid $$;
create or replace function t_cls(p_n int, p_days_ago int) returns uuid language plpgsql as $$
declare v_room uuid := ('f1550000-0000-0000-0000-0000000b' || lpad(p_n::text, 4, '0'))::uuid;
        v_start timestamptz := date_trunc('hour', now()) - make_interval(days => p_days_ago);
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, 'f1550000-0000-0000-0000-000000000001', 'f1550000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  values (t_k(p_n), 'f1550000-0000-0000-0000-000000000001', 'f1550000-0000-0000-0000-0000000000c1',
          'f1550000-0000-0000-0000-00000000000c', v_room, 'f1550000-0000-0000-0000-0000000d00d1', 'Class',
          v_start, v_start + interval '50 minutes', 6, 0, 'scheduled', false);
  return t_k(p_n);
end $$;
create or replace function t_book(p_n int, p_member uuid, p_status text default 'attended') returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values ('f1550000-0000-0000-0000-000000000001', t_k(p_n), p_member, p_status::booking_status,
          now() - interval '90 days', false);
end $$;
-- A code checked for a member and a plan: 'ok' or the refusal reason.
create or replace function t_check(p_code text, p_plan uuid, p_member uuid, p_at timestamptz default now())
returns text language sql as $$
  select coalesce(r ->> 'reason', 'ok') from (select discount_code_check_run('f1550000-0000-0000-0000-000000000001',
    p_code, p_plan, false, p_member, null, 100000, p_at) r) x $$;
create or replace function t_wcode(p_member uuid) returns text language sql stable as $$
  select c.code from wrapped_offers w join discount_codes c on c.id = w.code_id where w.member_id = p_member $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UC1), (:UDESK), (:UOWNERB), (:UNOBODY),
  (:M1), (:M2), (:M3), (:M4), (:M5), (:M6), (:M7), (:M8), (:M9), (:OTH);
insert into profiles (id, email)
select id, 'f155-' || right(id::text, 4) || '@example.com' from auth.users where id::text like 'f1550000%';
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:A,'Telling Studio','f155-a','Asia/Manila','PHP','PH','active'),
  (:B,'Other Studio','f155-b','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, opened_on, require_waiver) values
  (:A, current_date - 52, false), (:B, null, false);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1550000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f155-owner@example.com','owner','active'),
  ('f1550000-0000-0000-0000-0000000aa0a2',:A,:UC1,'f155-c1@example.com','instructor','active'),
  ('f1550000-0000-0000-0000-0000000aa0a3',:A,:UDESK,'f155-desk@example.com','front_desk','active'),
  ('f1550000-0000-0000-0000-0000000aa0a5',:A,:M5,'f155-m5@example.com','manager','active'),
  ('f1550000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f155-ownerb@example.com','owner','active');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:C1,:A,'Ana','f1550000-0000-0000-0000-0000000aa0a2');
-- Members use their user id as their member id.
--  M1 three classes, no plan          M2 one class (short)      M3 no class
--  M4 a test account                  M5 the manager            M6 two classes, a pack with credits
--  M7 two classes, a pack ending soon M8 one class before the studio opened
--  M9 a no-show only                  OTH a member of the other studio
insert into members (id, studio_id, first_name, last_name, email, status, user_id, is_test_account) values
  (:M1,:A,'Maxi','One','f155-m1@example.com','active',:M1,false),
  (:M2,:A,'Solo','Two','f155-m2@example.com','active',:M2,false),
  (:M3,:A,'Nina','Three','f155-m3@example.com','active',:M3,false),
  (:M4,:A,'Tess','Four','f155-m4@example.com','active',:M4,true),
  (:M5,:A,'Mara','Five','f155-m5@example.com','active',:M5,false),
  (:M6,:A,'Duo','Six','f155-m6@example.com','active',:M6,false),
  (:M7,:A,'Rene','Seven','f155-m7@example.com','active',:M7,false),
  (:M8,:A,'Early','Eight','f155-m8@example.com','active',:M8,false),
  (:M9,:A,'Noel','Nine','f155-m9@example.com','active',:M9,false),
  (:OTH,:B,'Olli','Other','f155-oth@example.com','active',:OTH,false);
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  ('f1550000-0000-0000-0000-0000000000c1',:A,'Flow',50,6,2);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, sort_order, sale_ends_at) values
  (:P5,:A,'5-Class Pack','class_pack',475000,'PHP',5,60,'public','active',1,null),
  (:P10,:A,'10-Class Pack','class_pack',850000,'PHP',10,90,'public','active',2,null),
  (:PEND,:A,'Ended Sale Pack','class_pack',400000,'PHP',5,60,'public','active',5, now() - interval '1 day'),
  (:PARCH,:A,'Old Pack','class_pack',300000,'PHP',5,60,'public','archived',0,null),
  (:PI,:A,'Intro Offer','trial',179900,'PHP',3,14,'public','active',6,null),
  (:PB,:B,'B Pack','class_pack',500000,'PHP',5,60,'public','active',1,null);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, billing_interval_count, visibility, status, sort_order) values
  (:PM,:A,'8 Classes Monthly','recurring',600000,'PHP','month',1,'public','active',3),
  (:PU,:A,'Unlimited Monthly','recurring',1050000,'PHP','month',1,'staff_only','active',4);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, credits_remaining) values
  (:A,:M6,:P10,'active',850000,'PHP',current_date - 20, current_date + 60, 7),
  (:A,:M7,:P5,'active',475000,'PHP',current_date - 50, current_date + 10, 2);
insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on, offer_pct, offer_hours, offer_plan_ids,
                             goal_plan_1, goal_plan_2, goal_plan_3) values
  (:SA,:A,'Test Wrapped: Season One', current_date - 56, current_date + 2, 15, 72, array[:P5,:P10]::uuid[], :P10, :PM, :PU),
  (:SB,:B,'Other Season', current_date - 56, current_date + 2, null, null, null, null, null, null);

select t_cls(0, 54);   -- in the season, before the studio opened
select t_cls(1, 40);
select t_cls(2, 33);
select t_cls(3, 20);
select t_cls(4, 10);
select t_book(1, :M1); select t_book(2, :M1); select t_book(3, :M1);
select t_book(4, :M2);
select t_book(4, :M4);
select t_book(2, :M5); select t_book(4, :M5);
select t_book(1, :M6); select t_book(3, :M6);
select t_book(2, :M7); select t_book(4, :M7);
select t_book(0, :M8);
select t_book(3, :M9, 'no_show');

-- --- Build 4 fixtures -------------------------------------------------------------
\set SOLD '''f1550000-0000-0000-0000-0000000005a2'''
-- A finished season in the same studio (nobody attended in it): the ordinary publish.
insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on) values
  (:SOLD, :A, 'Old Wrapped: Season Zero', current_date - 300, current_date - 200);
update profiles set full_name = 'Dee Owner' where id = :UOWNER;
update profiles set full_name = 'Mara Five' where id = :M5;
-- Eligible: M1 (3 classes), M2 (1), M6 (2), M7 (2).
--   M1 consent, a device               email and push
--   M2 consent, a device, push off     email only
--   M6 no consent, a device            push only
--   M7 consent then unsubscribed       neither (no device)
--   M5 the manager and M4 the test account have consent and a device: nothing
--   M3 has consent and a device but no class: nothing
update members set marketing_opt_in = true, marketing_unsubscribed_at = null where id in (:M1, :M2, :M3, :M4, :M5);
update members set marketing_opt_in = false where id = :M6;
update members set marketing_opt_in = true, marketing_unsubscribed_at = now() where id = :M7;
update members set push_marketing_opt_out = true where id = :M2;
insert into device_tokens (user_id, studio_id, platform, token) values
  (:M1, :A, 'ios', 'f155-device-token-m1'), (:M2, :A, 'ios', 'f155-device-token-m2'), (:M3, :A, 'ios', 'f155-device-token-m3'),
  (:M4, :A, 'ios', 'f155-device-token-m4'), (:M5, :A, 'ios', 'f155-device-token-m5'), (:M6, :A, 'ios', 'f155-device-token-m6');

create or replace function t_emails(p_member uuid) returns bigint language sql stable as $$
  select count(*) from notifications n where n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.member_id = p_member $$;
create or replace function t_pushes(p_user uuid) returns bigint language sql stable as $$
  select count(*) from push_outbox o where o.user_id = p_user and o.payload ->> 'url' like '%/wrapped' $$;

-- =============================================================================
-- 1. Only owners and managers reach the page and every write
-- =============================================================================
select expect_true('the owner reads the page',
  t_as(:UOWNER, format('select wrapped_admin(%L)::text', :SA)) like '{%');
select expect_true('the manager reads the page',
  t_as(:M5, format('select wrapped_admin(%L)::text', :SA)) like '{%');
select expect_text('front desk is refused', t_as(:UDESK, format('select wrapped_admin(%L)::text', :SA)), 'ERR PT403');
select expect_text('a coach is refused', t_as(:UC1, format('select wrapped_admin(%L)::text', :SA)), 'ERR PT403');
select expect_text('a member is refused', t_as(:M1, format('select wrapped_admin(%L)::text', :SA)), 'ERR PT403');
select expect_text('a stranger is refused', t_as(:UNOBODY, format('select wrapped_admin(%L)::text', :SA)), 'ERR PT403');
select expect_text('the owner of another studio is refused',
  t_as(:UOWNERB, format('select wrapped_admin(%L)::text', :SA)), 'ERR PT403');
select expect_text('an unknown season is refused the same way',
  t_as(:UOWNER, format('select wrapped_admin(%L)::text', 'f1550000-0000-0000-0000-00000000dead')), 'ERR PT403');
select expect_text('anon cannot call it', t_anon(format('select wrapped_admin(%L)::text', :SA)), 'ERR 42501');

select expect_text('front desk cannot publish',
  t_as(:UDESK, format('select wrapped_set_status(%L, %L, true)::text', :SA, 'publish')), 'ERR PT403');
select expect_text('another studio''s owner cannot publish',
  t_as(:UOWNERB, format('select wrapped_set_status(%L, %L, true)::text', :SA, 'publish')), 'ERR PT403');
select expect_text('a member cannot publish',
  t_as(:M1, format('select wrapped_set_status(%L, %L, true)::text', :SA, 'publish')), 'ERR PT403');
select expect_text('front desk cannot save a setting',
  t_as(:UDESK, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, '{"offer_pct": 50}')), 'ERR PT403');
select expect_text('another studio''s owner cannot save a setting',
  t_as(:UOWNERB, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, '{"offer_pct": 50}')), 'ERR PT403');
select expect_text('front desk cannot send a test',
  t_as(:UDESK, format('select wrapped_send_test(%L)::text', :SA)), 'ERR PT403');
select expect_text('another studio''s owner cannot send a test',
  t_as(:UOWNERB, format('select wrapped_send_test(%L)::text', :SA)), 'ERR PT403');
select expect_text('front desk cannot read the preview extras',
  t_as(:UDESK, format('select wrapped_preview_extras(%L, %L)::text', :SA, :M1)), 'ERR PT403');
select expect_text('anon cannot publish',
  t_anon(format('select wrapped_set_status(%L, %L, true)::text', :SA, 'publish')), 'ERR 42501');
select expect_text('the season is still a draft', (select status from wrapped_seasons where id = :SA), 'draft');
select expect_num('nothing was queued by any refusal', (select count(*) from wrapped_sends), 0);

-- =============================================================================
-- 2. The counts on the page
-- =============================================================================
select set_config('t.admin', t_as(:UOWNER, format('select wrapped_admin(%L)::text', :SA)), false);
select expect_num('eligible members', (current_setting('t.admin')::jsonb #>> '{counts,members}')::int, 4);
select expect_num('eligible coaches', (current_setting('t.admin')::jsonb #>> '{counts,coaches}')::int, 1);
select expect_num('members an email would go to', (current_setting('t.admin')::jsonb #>> '{counts,email}')::int, 2);
select expect_num('members a push would go to', (current_setting('t.admin')::jsonb #>> '{counts,push}')::int, 2);
select expect_text('the season has not ended', current_setting('t.admin')::jsonb ->> 'before_end', 'true');
select expect_text('the page knows the owner', current_setting('t.admin')::jsonb ->> 'is_owner', 'true');
select expect_text('the manager is not the owner',
  t_as(:M5, format('select wrapped_admin(%L) ->> %L', :SA, 'is_owner')), 'false');
select expect_text('the test email would go to the caller''s own staff address',
  current_setting('t.admin')::jsonb ->> 'test_email', 'f155-owner@example.com');
select expect_true('the plan list marks what a member can buy',
  (select bool_and((p ->> 'buyable')::boolean = (p ->> 'name' in ('5-Class Pack', '10-Class Pack', '8 Classes Monthly', 'Intro Offer')))
     from jsonb_array_elements(current_setting('t.admin')::jsonb -> 'plans') p));

-- =============================================================================
-- 3. Settings: saved, audited, refused when wrong
-- =============================================================================
select expect_text('the owner saves the thank-you text and the signed name',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb) ->> %L', :SA,
       '{"thanks_body": "Thank you for a lovely season.", "thanks_from": "Dee, Telling Studio"}', 'ok')), 'true');
select expect_text('the thank-you text is stored', (select thanks_body from wrapped_seasons where id = :SA), 'Thank you for a lovely season.');
select expect_text('the signed name is stored', (select thanks_from from wrapped_seasons where id = :SA), 'Dee, Telling Studio');
select expect_num('one audit row for the save',
  (select count(*) from audit_logs where action = 'wrapped_season.settings_saved' and entity_id = :SA), 1);
select expect_text('the audit row holds only what changed, before',
  (select before::text from audit_logs where action = 'wrapped_season.settings_saved' and entity_id = :SA),
  '{"thanks_body": null, "thanks_from": null}');
select expect_text('the audit row names who saved it',
  (select actor_user_id::text from audit_logs where action = 'wrapped_season.settings_saved' and entity_id = :SA),
  'f1550000-0000-0000-0000-0000000000a1');
select expect_text('saving the same again changes nothing',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb) ->> %L', :SA,
       '{"thanks_body": "Thank you for a lovely season."}', 'changed')), '[]');
select expect_num('and writes no second audit row',
  (select count(*) from audit_logs where action = 'wrapped_season.settings_saved' and entity_id = :SA), 1);
select expect_text('the manager saves the offer',
  t_as(:M5, format('select wrapped_save_settings(%L, %L::jsonb) ->> %L', :SA,
       format('{"offer_pct": 20, "offer_hours": 48, "offer_plan_ids": ["%s"]}', :P5), 'ok')), 'true');
select expect_num('the offer percent is stored', (select offer_pct from wrapped_seasons where id = :SA), 20);
select expect_num('the offer hours are stored', (select offer_hours from wrapped_seasons where id = :SA), 48);
select expect_text('the offer plans are stored', (select offer_plan_ids::text from wrapped_seasons where id = :SA), '{' || :P5 || '}');
select expect_text('the offer goes back to the fixture',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb) ->> %L', :SA,
       format('{"offer_pct": 15, "offer_hours": 72, "offer_plan_ids": ["%s", "%s"]}', :P5, :P10), 'ok')), 'true');
select expect_text('the badge plan and a goal plan are saved',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb) ->> %L', :SA,
       format('{"badge_plan_ids": ["%s"], "goal_plan_1": "%s"}', :PM, :P5), 'ok')), 'true');
select expect_text('the badge plan is stored', (select badge_plan_ids::text from wrapped_seasons where id = :SA), '{' || :PM || '}');
select expect_text('a goal plan a member cannot buy is refused (staff only)',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, format('{"goal_plan_1": "%s"}', :PU))), 'ERR PT422');
select expect_text('a goal plan whose sale has ended is refused',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, format('{"goal_plan_2": "%s"}', :PEND))), 'ERR PT422');
select expect_text('the goal plan already saved may stay, buyable or not',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb) ->> %L', :SA, format('{"goal_plan_3": "%s"}', :PU), 'ok')), 'true');
select expect_text('an archived plan cannot join the offer',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, format('{"offer_plan_ids": ["%s"]}', :PARCH))), 'ERR PT422');
select expect_text('another studio''s plan is refused',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, format('{"offer_plan_ids": ["%s"]}', :PB))), 'ERR PT422');
select expect_text('a percent of 0 is refused',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, '{"offer_pct": 0}')), 'ERR PT422');
select expect_text('a value that is not a number is refused',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, '{"offer_hours": "soon"}')), 'ERR PT422');
select expect_text('a column that is not a setting is refused',
  t_as(:UOWNER, format('select wrapped_save_settings(%L, %L::jsonb)::text', :SA, '{"status": "published"}')), 'ERR PT422');
select expect_text('no setting can publish the season', (select status from wrapped_seasons where id = :SA), 'draft');
select expect_text('the owner cannot write the season row directly',
  coalesce(t_as(:UOWNER, format('update wrapped_seasons set status = %L where id = %L returning status', 'published', :SA)), 'NOTHING'),
  'ERR 42501');

-- =============================================================================
-- 4. The test email: to the sender only
-- =============================================================================
select set_config('t.test1', t_as(:UOWNER, format('select wrapped_send_test(%L)::text', :SA)), false);
select expect_text('the owner''s test goes to the owner', current_setting('t.test1')::jsonb ->> 'to_email', 'f155-owner@example.com');
select expect_text('the owner has no class, so the figure is the sample and the answer says so',
  current_setting('t.test1')::jsonb ->> 'sample', 'true');
select set_config('t.test2', t_as(:M5, format('select wrapped_send_test(%L)::text', :SA)), false);
select expect_text('the manager''s test goes to the manager', current_setting('t.test2')::jsonb ->> 'to_email', 'f155-m5@example.com');
select expect_text('build 6b: the test always shows the sample figure', current_setting('t.test2')::jsonb ->> 'classes', '12');
select expect_text('and says it is a sample', current_setting('t.test2')::jsonb ->> 'sample', 'true');
select expect_num('two test emails are queued', (select count(*) from notifications where dedupe_key like 'wrapped_test:%'), 2);
select expect_num('neither is addressed to a member', (select count(*) from notifications where dedupe_key like 'wrapped_test:%' and member_id is not null), 0);
select expect_text('the test is the real email with the sender''s own name',
  (select r.subject from notifications n, render_notification(n.id) r
    where n.dedupe_key like 'wrapped_test:%' and n.payload ->> 'to_email' = 'f155-owner@example.com'),
  '[Sample] Dee, open your year-end Wrapped with Telling Studio');
select expect_text('and it is sent to the sender''s address',
  (select r.to_email from notifications n, render_notification(n.id) r
    where n.dedupe_key like 'wrapped_test:%' and n.payload ->> 'to_email' = 'f155-m5@example.com'),
  'f155-m5@example.com');
select expect_true('the email names the sample figure and has the button link',
  (select r.text_body like E'%\n12\nclasses this season%' and r.html_body like '%/wrapped%'
          and r.html_body like '%Open my year-end Wrapped%'
     from notifications n, render_notification(n.id) r
    where n.dedupe_key like 'wrapped_test:%' and n.payload ->> 'to_email' = 'f155-m5@example.com'));
select expect_true('no em dash in the email',
  (select position('—' in r.text_body || r.subject) = 0 from notifications n, render_notification(n.id) r
    where n.dedupe_key like 'wrapped_test:%' and n.payload ->> 'to_email' = 'f155-m5@example.com'));
select expect_num('a test records nobody as told', (select count(*) from wrapped_sends), 0);
select expect_num('a test sends no push', (select count(*) from push_outbox where payload ->> 'url' like '%/wrapped'), 0);
select expect_text('a test publishes nothing', (select status from wrapped_seasons where id = :SA), 'draft');

-- =============================================================================
-- 5. Draft: no member is shown or told anything
-- =============================================================================
select expect_text('draft: no extras for an eligible member',
  t_as(:M1, format('select coalesce(my_wrapped_extras(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: Home has nothing',
  t_as(:M1, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_num('draft: no member email exists', (select count(*) from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id is not null), 0);

-- =============================================================================
-- 6. Publish
-- =============================================================================
select expect_text('before the end, a manager cannot publish even with the second confirmation',
  t_as(:M5, format('select wrapped_set_status(%L, %L, true)::text', :SA, 'publish')), 'ERR PT422');
select expect_text('before the end, the owner is refused without the second confirmation',
  t_as(:UOWNER, format('select wrapped_set_status(%L, %L, false)::text', :SA, 'publish')), 'ERR PT422');
select expect_text('still a draft after both refusals', (select status from wrapped_seasons where id = :SA), 'draft');
select expect_num('and nobody was told', (select count(*) from wrapped_sends), 0);
select expect_text('a finished season: the manager publishes with one confirmation',
  t_as(:M5, format('select wrapped_set_status(%L, %L, false) ->> %L', :SOLD, 'publish', 'status')), 'published');
select expect_num('nobody attended that season, so nobody was told', (select count(*) from wrapped_sends), 0);
select expect_text('the finished season is paused again to leave one live season',
  t_as(:M5, format('select wrapped_set_status(%L, %L) ->> %L', :SOLD, 'pause', 'status')), 'paused');

select set_config('t.pub', t_as(:UOWNER, format('select wrapped_set_status(%L, %L, true)::text', :SA, 'publish')), false);
select expect_text('the owner publishes early with the second confirmation', current_setting('t.pub')::jsonb ->> 'status', 'published');
select expect_num('the answer counts the emails', (current_setting('t.pub')::jsonb ->> 'emails')::int, 2);
select expect_num('the answer counts the pushes', (current_setting('t.pub')::jsonb ->> 'pushes')::int, 2);
select expect_text('who published is stored', (select published_by::text from wrapped_seasons where id = :SA), 'f1550000-0000-0000-0000-0000000000a1');
select expect_num('M1 (consent): one email', t_emails(:M1), 1);
select expect_num('M2 (consent, short version): one email', t_emails(:M2), 1);
select expect_num('M6 (no consent): no email', t_emails(:M6), 0);
select expect_num('M7 (unsubscribed): no email', t_emails(:M7), 0);
select expect_num('M5 (a staff login with consent): no email', t_emails(:M5), 0);
select expect_num('M4 (a test account with consent): no email', t_emails(:M4), 0);
select expect_num('M3 (consent, no class): no email', t_emails(:M3), 0);
select expect_num('M8 (a class before opening): no email', t_emails(:M8), 0);
select expect_num('M9 (a no-show only): no email', t_emails(:M9), 0);
select expect_num('exactly two member emails in all',
  (select count(*) from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id is not null), 2);
select expect_text('M1''s email carries her real figure',
  (select payload ->> 'classes' || ' ' || (payload ->> 'classes_word') from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id = :M1), '3 classes');
select expect_text('M2''s email says 1 class',
  (select payload ->> 'classes' || ' ' || (payload ->> 'classes_word') from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id = :M2), '1 class');
select expect_text('the subject is shaped "{first_name}, ..."',
  (select r.subject from notifications n, render_notification(n.id) r where n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.member_id = :M1),
  'Maxi, open your year-end Wrapped with Telling Studio');
select expect_true('the email carries the member''s own unsubscribe link',
  (select n.payload ->> 'unsubscribe_url' like '%/unsubscribe/' || m.marketing_token::text
     from notifications n join members m on m.id = n.member_id where n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.member_id = :M1));
select expect_num('M1 (push on): one push', t_pushes(:M1), 1);
select expect_num('M6 (push on, no email consent): one push', t_pushes(:M6), 1);
select expect_num('M2 (the Offers and news switch off): no push', t_pushes(:M2), 0);
select expect_num('M7 (no device): no push', t_pushes(:M7), 0);
select expect_num('M5 (a staff login with a device): no push', t_pushes(:M5), 0);
select expect_num('M4 (a test account with a device): no push', t_pushes(:M4), 0);
select expect_num('M3 (a device, no class): no push', t_pushes(:M3), 0);
select expect_text('the push has its title from the template: the one banner sentence (build 6c)',
  (select payload ->> 'title' from push_outbox where user_id = :M1 and payload ->> 'url' like '%/wrapped'),
  'Your ' || extract(year from current_date + 2)::int || ' Wrapped with Test is here 🎀');
select expect_text('the push message names the real figure',
  (select payload ->> 'body' from push_outbox where user_id = :M1 and payload ->> 'url' like '%/wrapped'),
  'Maxi, you completed 3 classes this season. Open your Wrapped.');
select expect_true('the push leaves at the hour the existing quiet-hours rule gives',
  (select bool_and(o.scheduled_for = push_quiet_shift('Asia/Manila', o.created_at))
     from push_outbox o where o.payload ->> 'url' like '%/wrapped'));
select expect_text('quiet hours: 23:00 waits for 8:00 the next morning',
  to_char(push_quiet_shift('Asia/Manila', timestamptz '2027-01-01 23:00+08') at time zone 'Asia/Manila', 'YYYY-MM-DD HH24:MI'),
  '2027-01-02 08:00');
select expect_text('quiet hours: 10:00 goes at once',
  to_char(push_quiet_shift('Asia/Manila', timestamptz '2027-01-01 10:00+08') at time zone 'Asia/Manila', 'YYYY-MM-DD HH24:MI'),
  '2027-01-01 10:00');
select expect_num('four rows record who was told', (select count(*) from wrapped_sends where season_id = :SA), 4);
select expect_text('the publish is audited with its counts',
  (select (after ->> 'emails') || ',' || (after ->> 'pushes') || ',' || (after ->> 'early')
     from audit_logs where action = 'wrapped_season.published' and entity_id = :SA), '2,2,true');
select expect_text('publishing twice is refused',
  t_as(:UOWNER, format('select wrapped_set_status(%L, %L, true)::text', :SA, 'publish')), 'ERR PT409');
select expect_num('and tells nobody again', (select count(*) from wrapped_sends where season_id = :SA), 4);
select expect_true('published: Home has the banner answer for an eligible member',
  t_as(:M1, format('select my_wrapped_home(%L)::text', :A)) like '{%');
select expect_true('published: the member reads the extras',
  t_as(:M1, format('select my_wrapped_extras(%L)::text', :A)) like '{%');
select expect_text('the member''s page gets the saved thank-you text',
  t_as(:M1, format('select my_wrapped_extras(%L) ->> %L', :A, 'thanks_body')), 'Thank you for a lovely season.');
select expect_text('a member with no class reads no extras',
  t_as(:M3, format('select coalesce(my_wrapped_extras(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('the staff login reads no extras',
  t_as(:M5, format('select coalesce(my_wrapped_extras(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('a member of another studio reads no extras here',
  t_as(:OTH, format('select coalesce(my_wrapped_extras(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');

-- =============================================================================
-- 7. Pause: hidden at once, a started offer kept, what has not left is held
-- =============================================================================
select expect_true('M1 opens her Wrapped and her offer starts',
  t_as(:M1, format('select my_wrapped_open(%L)::text', :A)) like '{%');
select expect_num('one offer exists', (select count(*) from wrapped_offers where season_id = :SA), 1);
-- M1's email and push have already left; M2's email and M6's push are still waiting.
update notifications set status = 'sent', sent_at = now() where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id = :M1;
update push_outbox set status = 'done', done_at = now() where user_id = :M1 and payload ->> 'url' like '%/wrapped';
select expect_text('a manager cannot resume a season that is not paused',
  t_as(:M5, format('select wrapped_set_status(%L, %L)::text', :SA, 'resume')), 'ERR PT409');
select set_config('t.pause', t_as(:M5, format('select wrapped_set_status(%L, %L)::text', :SA, 'pause')), false);
select expect_text('the manager pauses', current_setting('t.pause')::jsonb ->> 'status', 'paused');
select expect_num('two waiting messages are held', (current_setting('t.pause')::jsonb ->> 'held')::int, 2);
select expect_text('paused: the banner answer is gone at once',
  t_as(:M1, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('paused: the card is gone', t_as(:M1, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('paused: the extras are gone',
  t_as(:M1, format('select coalesce(my_wrapped_extras(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('paused: opening starts nothing for someone new',
  t_as(:M6, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_num('paused: the offer already started is kept', (select count(*) from wrapped_offers where season_id = :SA and member_id = :M1), 1);
select expect_text('paused: that offer still reaches the checkout',
  first_class_offer_live_run(:M1) ->> 'source', 'wrapped');
select expect_text('M2''s waiting email is cancelled, not sent',
  (select status::text from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id = :M2), 'cancelled');
select expect_text('M6''s waiting push is stopped',
  (select status || ': ' || skip_reason from push_outbox where user_id = :M6 and payload ->> 'url' like '%/wrapped'), 'skipped: Wrapped paused');
select expect_text('M1''s email, already sent, is untouched',
  (select status::text from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id = :M1), 'sent');
select expect_text('pausing twice is refused', t_as(:M5, format('select wrapped_set_status(%L, %L)::text', :SA, 'pause')), 'ERR PT409');
select expect_text('an unknown action is refused', t_as(:M5, format('select wrapped_set_status(%L, %L)::text', :SA, 'delete')), 'ERR PT422');

-- =============================================================================
-- 8. Resume: nobody is told twice
-- =============================================================================
-- M6 gives consent while the season is paused: Resume must not email her.
update members set marketing_opt_in = true, marketing_unsubscribed_at = null where id = :M6;
select set_config('t.res', t_as(:M5, format('select wrapped_set_status(%L, %L)::text', :SA, 'resume')), false);
select expect_text('the manager resumes', current_setting('t.res')::jsonb ->> 'status', 'published');
select expect_num('one held email goes now', (current_setting('t.res')::jsonb ->> 'emails')::int, 1);
select expect_num('one held push goes now', (current_setting('t.res')::jsonb ->> 'pushes')::int, 1);
select expect_num('M1 still has exactly one email', t_emails(:M1), 1);
select expect_num('M1 still has exactly one push', t_pushes(:M1), 1);
select expect_num('M2 has one email that will send (and the cancelled one)',
  (select count(*) from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id = :M2 and status = 'scheduled'), 1);
select expect_num('M6 has one push that will send',
  (select count(*) from push_outbox where user_id = :M6 and payload ->> 'url' like '%/wrapped' and status = 'scheduled'), 1);
select expect_num('M6, who consented after the publish, gets no email on Resume', t_emails(:M6), 0);
select expect_num('still four rows of who was told', (select count(*) from wrapped_sends where season_id = :SA), 4);
select expect_num('none is held now', (select count(*) from wrapped_sends where season_id = :SA and state = 'held'), 0);
select expect_true('resumed: Home has the banner answer again',
  t_as(:M1, format('select my_wrapped_home(%L)::text', :A)) like '{%');
-- Everything has left. A second pause and resume sends nothing at all.
update notifications set status = 'sent', sent_at = now() where template_key in ('wrapped_ready', 'wrapped_ready_first') and status = 'scheduled' and member_id is not null;
update push_outbox set status = 'done', done_at = now() where payload ->> 'url' like '%/wrapped' and status = 'scheduled';
select set_config('t.n1', (select count(*)::text from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first')), false);
select set_config('t.p1', (select count(*)::text from push_outbox where payload ->> 'url' like '%/wrapped'), false);
select expect_num('a second pause holds nothing',
  (t_as(:UOWNER, format('select wrapped_set_status(%L, %L) ->> %L', :SA, 'pause', 'held')))::int, 0);
select expect_text('a second resume', t_as(:UOWNER, format('select wrapped_set_status(%L, %L) ->> %L', :SA, 'resume', 'status')), 'published');
select expect_text('sends no email', (select count(*)::text from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first')), current_setting('t.n1'));
select expect_text('and no push', (select count(*)::text from push_outbox where payload ->> 'url' like '%/wrapped'), current_setting('t.p1'));
select expect_num('three audit rows: published, paused twice, resumed twice',
  (select count(distinct action) from audit_logs where entity_id = :SA and action in
     ('wrapped_season.published', 'wrapped_season.paused', 'wrapped_season.resumed')), 3);

-- =============================================================================
-- 9. A plan that renews by itself (the build 3 fix)
-- =============================================================================
select expect_text('M7''s pack does not renew by itself',
  t_as(:UOWNER, format('select wrapped_preview_extras(%L, %L) ->> %L', :SA, :M7, 'plan_renews')), 'false');
-- A monthly plan with no saved payment method is renewed by hand.
update memberships set plan_id = :PM, credits_remaining = null, expires_on = null, renews_on = current_date + 10
 where member_id = :M7;
select expect_text('a monthly plan renewed by hand: false',
  t_as(:UOWNER, format('select wrapped_preview_extras(%L, %L) ->> %L', :SA, :M7, 'plan_renews')), 'false');
-- Auto-renew on for the studio and a saved method: the existing rule of Decision 131.
update studio_settings set auto_renew_enabled = true where studio_id = :A;
insert into member_payment_methods (studio_id, member_id, token_id, channel, brand, last4)
values (:A, :M7, 'f155-token', 'CARDS', 'Visa', '4242');
select expect_text('a monthly plan that renews by itself: true',
  t_as(:UOWNER, format('select wrapped_preview_extras(%L, %L) ->> %L', :SA, :M7, 'plan_renews')), 'true');
select expect_text('the member reads the same answer', t_as(:M7, format('select my_wrapped_extras(%L) ->> %L', :A, 'plan_renews')), 'true');
update memberships set renewal_blocked_at = now() where member_id = :M7;
select expect_text('a renewal that is blocked does not count',
  t_as(:UOWNER, format('select wrapped_preview_extras(%L, %L) ->> %L', :SA, :M7, 'plan_renews')), 'false');
select expect_text('a member with no plan: false',
  t_as(:UOWNER, format('select wrapped_preview_extras(%L, %L) ->> %L', :SA, :M1, 'plan_renews')), 'false');

-- =============================================================================
-- 10. The coach poster and style
-- =============================================================================
\set POSTER '''https://example.supabase.co/storage/v1/object/public/instructor-photos/f1550000-0000-0000-0000-000000000001/f1550000-0000-0000-0000-0000000d00d1/poster-1.jpg'''
select expect_text('the owner sets a poster and Silver',
  t_as(:UOWNER, format('select wrapped_set_coach_image(%L, %L::jsonb) ->> %L', :C1,
       jsonb_build_object('poster_url', :POSTER, 'style', 'silver')::text, 'ok')), 'true');
select expect_text('the member''s page gets the poster',
  t_as(:M1, format('select my_wrapped_extras(%L) #>> %L', :A, '{coaches,f1550000-0000-0000-0000-0000000d00d1,poster}')), :POSTER);
select expect_text('and the style', t_as(:M1, format('select my_wrapped_extras(%L) #>> %L', :A, '{coaches,f1550000-0000-0000-0000-0000000d00d1,silver}')), 'true');
select expect_num('the change is audited', (select count(*) from audit_logs where action = 'instructor.wrapped_image_set' and entity_id = :C1), 1);
select expect_text('the manager changes only the style',
  t_as(:M5, format('select wrapped_set_coach_image(%L, %L::jsonb) ->> %L', :C1, '{"style": "pink"}', 'ok')), 'true');
select expect_text('the poster stayed', (select wrapped_poster_url from instructors where id = :C1), :POSTER);
select expect_text('a file from another coach''s folder is refused',
  t_as(:UOWNER, format('select wrapped_set_coach_image(%L, %L::jsonb)::text', :C1,
       '{"poster_url": "https://example.supabase.co/storage/v1/object/public/instructor-photos/f1550000-0000-0000-0000-000000000002/x/p.jpg"}')), 'ERR PT422');
select expect_text('a style that is not Pink or Silver is refused',
  t_as(:UOWNER, format('select wrapped_set_coach_image(%L, %L::jsonb)::text', :C1, '{"style": "gold"}')), 'ERR PT422');
select expect_text('front desk cannot set it', t_as(:UDESK, format('select wrapped_set_coach_image(%L, %L::jsonb)::text', :C1, '{"style": "silver"}')), 'ERR PT403');
select expect_text('the coach cannot set it', t_as(:UC1, format('select wrapped_set_coach_image(%L, %L::jsonb)::text', :C1, '{"style": "silver"}')), 'ERR PT403');
select expect_text('another studio''s owner cannot set it',
  t_as(:UOWNERB, format('select wrapped_set_coach_image(%L, %L::jsonb)::text', :C1, '{"style": "silver"}')), 'ERR PT403');
select expect_text('an unknown coach is refused the same way',
  t_as(:UOWNER, format('select wrapped_set_coach_image(%L, %L::jsonb)::text', 'f1550000-0000-0000-0000-00000000dead', '{"style": "silver"}')), 'ERR PT403');
select expect_text('the owner uploads a poster file for the coach',
  t_as(:UOWNER, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'instructor-photos',
       'f1550000-0000-0000-0000-000000000001/f1550000-0000-0000-0000-0000000d00d1/poster-1.jpg', 'ok')), 'ok');
select expect_text('front desk cannot upload one',
  t_as(:UDESK, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'instructor-photos',
       'f1550000-0000-0000-0000-000000000001/f1550000-0000-0000-0000-0000000d00d1/poster-2.jpg', 'ok')), 'ERR 42501');
select expect_text('another studio''s owner cannot upload one',
  t_as(:UOWNERB, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'instructor-photos',
       'f1550000-0000-0000-0000-000000000001/f1550000-0000-0000-0000-0000000d00d1/poster-3.jpg', 'ok')), 'ERR 42501');
select expect_text('a member cannot upload one',
  t_as(:M1, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'instructor-photos',
       'f1550000-0000-0000-0000-000000000001/f1550000-0000-0000-0000-0000000d00d1/poster-4.jpg', 'ok')), 'ERR 42501');

-- =============================================================================
-- 11. The studio heading font
-- =============================================================================
\set FREG '''f1550000-0000-0000-0000-000000000001/1-regular.woff2'''
\set FITA '''f1550000-0000-0000-0000-000000000001/1-italic.otf'''
select expect_true('the font bucket is private', (select not public from storage.buckets where id = 'studio-fonts'));
select expect_text('the owner uploads the regular file',
  t_as(:UOWNER, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts', :FREG, 'ok')), 'ok');
select expect_text('the manager uploads the italic file',
  t_as(:M5, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts', :FITA, 'ok')), 'ok');
select expect_text('a file that is not a font is refused',
  t_as(:UOWNER, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts',
       'f1550000-0000-0000-0000-000000000001/x.exe', 'ok')), 'ERR 42501');
select expect_text('front desk cannot upload a font',
  t_as(:UDESK, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts',
       'f1550000-0000-0000-0000-000000000001/2-regular.woff2', 'ok')), 'ERR 42501');
select expect_text('a coach cannot upload a font',
  t_as(:UC1, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts',
       'f1550000-0000-0000-0000-000000000001/3-regular.woff2', 'ok')), 'ERR 42501');
select expect_text('a member cannot upload a font',
  t_as(:M1, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts',
       'f1550000-0000-0000-0000-000000000001/4-regular.woff2', 'ok')), 'ERR 42501');
select expect_text('another studio''s owner cannot upload into this studio',
  t_as(:UOWNERB, format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts',
       'f1550000-0000-0000-0000-000000000001/5-regular.woff2', 'ok')), 'ERR 42501');
select expect_text('anon cannot upload a font',
  t_anon(format('insert into storage.objects (bucket_id, name) values (%L, %L) returning %L', 'studio-fonts',
       'f1550000-0000-0000-0000-000000000001/6-regular.woff2', 'ok')), 'ERR 42501');
select expect_text('the studio''s own member can read the files',
  t_as(:M1, format('select count(*)::text from storage.objects where bucket_id = %L', 'studio-fonts')), '2');
select expect_text('a member of another studio reads none',
  t_as(:OTH, format('select count(*)::text from storage.objects where bucket_id = %L', 'studio-fonts')), '0');
select expect_text('another studio''s owner reads none',
  t_as(:UOWNERB, format('select count(*)::text from storage.objects where bucket_id = %L', 'studio-fonts')), '0');
select expect_text('a stranger reads none',
  t_as(:UNOBODY, format('select count(*)::text from storage.objects where bucket_id = %L', 'studio-fonts')), '0');
select expect_true('another studio''s owner cannot remove them',
  coalesce(t_as(:UOWNERB, format('delete from storage.objects where bucket_id = %L and name = %L returning %L', 'studio-fonts', :FREG, 'gone')), 'NOTHING')
    in ('NOTHING', 'ERR 42501'));
select expect_num('both files are still there', (select count(*) from storage.objects where bucket_id = 'studio-fonts'), 2);

select expect_text('the font is refused without the licence tick',
  t_as(:UOWNER, format('select wrapped_set_font(%L, %L, %L, false)::text', :A, :FREG, :FITA)), 'ERR PT422');
select expect_num('nothing was stored', (select count(*) from wrapped_fonts), 0);
select expect_text('a path in another studio''s folder is refused',
  t_as(:UOWNER, format('select wrapped_set_font(%L, %L, null, true)::text', :A, 'f1550000-0000-0000-0000-000000000002/1-regular.woff2')), 'ERR PT422');
select expect_text('a file that is not a font is refused here too',
  t_as(:UOWNER, format('select wrapped_set_font(%L, %L, null, true)::text', :A, 'f1550000-0000-0000-0000-000000000001/x.exe')), 'ERR PT422');
select expect_text('front desk cannot set the font',
  t_as(:UDESK, format('select wrapped_set_font(%L, %L, %L, true)::text', :A, :FREG, :FITA)), 'ERR PT403');
select expect_text('another studio''s owner cannot set this studio''s font',
  t_as(:UOWNERB, format('select wrapped_set_font(%L, %L, %L, true)::text', :A, :FREG, :FITA)), 'ERR PT403');
select expect_text('with the tick, the owner sets it',
  t_as(:UOWNER, format('select wrapped_set_font(%L, %L, %L, true) ->> %L', :A, :FREG, :FITA, 'ok')), 'true');
select expect_text('who confirmed the licence is stored',
  (select licence_confirmed_by::text from wrapped_fonts where studio_id = :A), 'f1550000-0000-0000-0000-0000000000a1');
select expect_num('the font change is audited', (select count(*) from audit_logs where action = 'wrapped_font.saved' and studio_id = :A), 1);
select expect_text('the member''s page gets the regular path',
  t_as(:M1, format('select my_wrapped_extras(%L) #>> %L', :A, '{font,regular}')), :FREG);
select expect_text('and the italic path', t_as(:M1, format('select my_wrapped_extras(%L) #>> %L', :A, '{font,italic}')), :FITA);
select expect_text('removing the font needs no tick and returns the old paths',
  t_as(:M5, format('select wrapped_set_font(%L, null, null, false) ->> %L', :A, 'old_regular')), :FREG);
select expect_text('with none, the page gets no font and keeps its own',
  coalesce(t_as(:M1, format('select my_wrapped_extras(%L) #>> %L', :A, '{font,regular}')), 'NONE'), 'NONE');
select expect_text('a member cannot write the font row',
  t_as(:M1, format('insert into wrapped_fonts (studio_id, regular_path) values (%L, %L) returning %L', :B, 'x', 'ok')), 'ERR 42501');

-- =============================================================================
-- 12. Burn rate on the class type (the form writes the column)
-- =============================================================================
select expect_text('the owner sets a burn rate',
  t_as(:UOWNER, format('update class_types set burn_rate = 4 where id = %L returning burn_rate::text', 'f1550000-0000-0000-0000-0000000000c1')), '4');
select expect_text('a burn rate above 20 is refused',
  t_as(:UOWNER, format('update class_types set burn_rate = 21 where id = %L returning burn_rate::text', 'f1550000-0000-0000-0000-0000000000c1')), 'ERR 23514');
select expect_text('a member cannot change it',
  coalesce(t_as(:M1, format('update class_types set burn_rate = 1 where id = %L returning burn_rate::text', 'f1550000-0000-0000-0000-0000000000c1')), 'NOTHING'), 'NOTHING');

-- =============================================================================
-- 13. Grants and the anon surface
-- =============================================================================
select expect_num('both templates exist', (select count(*) from notification_templates where key in ('wrapped_ready', 'wrapped_ready_push')), 2);
select expect_true('the email template has the button pattern and an unsubscribe line',
  (select text_body like '%[Open my year-end Wrapped 🎀]({wrapped_url}){button}%' and text_body like '%{unsubscribe_url}%'
          and subject like '{first_name}, %' from notification_templates where key = 'wrapped_ready'));
select expect_text('a member cannot call the queue',
  t_as(:M1, format('select wrapped_queue_run(%L, false)::text', :SA)), 'ERR 42501');
select expect_text('the owner cannot call the queue directly either',
  t_as(:UOWNER, format('select wrapped_queue_run(%L, false)::text', :SA)), 'ERR 42501');
select expect_text('a member cannot list who would be told',
  t_as(:M1, format('select count(*)::text from wrapped_targets_run(%L, %L)', :A, :SA)), 'ERR 42501');
select expect_text('a member reads no row of who was told', t_as(:M1, 'select count(*)::text from wrapped_sends'), '0');
select expect_text('the owner reads the studio''s rows', t_as(:UOWNER, 'select count(*)::text from wrapped_sends'), '4');
select expect_text('another studio''s owner reads none', t_as(:UOWNERB, 'select count(*)::text from wrapped_sends'), '0');
select expect_text('nobody writes that table from the app',
  t_as(:UOWNER, format('delete from wrapped_sends where season_id = %L returning %L', :SA, 'gone')), 'ERR 42501');
select expect_true('anon has no access to the two new tables',
  not has_table_privilege('anon', 'wrapped_sends', 'select') and not has_table_privilege('anon', 'wrapped_fonts', 'select'));
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('signed-in people reach exactly twenty-four Wrapped functions (seven more since build 6, one more in build 6b)',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')), 24);
select expect_true('no internal Wrapped function is reachable by a client role',
  not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like 'wrapped\_%\_run' and (has_function_privilege('authenticated', p.oid, 'execute')
                                              or has_function_privilege('anon', p.oid, 'execute'))));
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_4_test: all checks passed'; end $$;
