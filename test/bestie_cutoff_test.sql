-- =============================================================================
-- Decision 151, build 3 — the cut-off, the settled price, the difference, the
-- desk and the host's cancel. UUID space: d151.
--
-- Covers every row of the plan's worked examples in exact pesos; the three
-- cut-off moments; one net figure; released seats and the waitlist; the pay
-- link amount fixed by the database; "Mark collected"; the ID at the door;
-- the host's cancel and the first class; a no-show; who may call what; the
-- job group; anon stays SIXTEEN.
-- =============================================================================
\set A   '''d1510000-0000-0000-0000-000000000001'''
\set B   '''d1510000-0000-0000-0000-000000000002'''
\set CT  '''d1510000-0000-0000-0000-0000000000c1'''
\set LOC '''d1510000-0000-0000-0000-00000000000c'''
\set RM  '''d1510000-0000-0000-0000-000000000b01'''
\set H   '''d1510000-0000-0000-0000-00000000a001'''
\set B1  '''d1510000-0000-0000-0000-00000000a002'''
\set B2  '''d1510000-0000-0000-0000-00000000a003'''
\set B3  '''d1510000-0000-0000-0000-00000000a004'''
\set B4  '''d1510000-0000-0000-0000-00000000a005'''
\set B5  '''d1510000-0000-0000-0000-00000000a006'''
\set F1  '''d1510000-0000-0000-0000-00000000a007'''
\set N1  '''d1510000-0000-0000-0000-00000000a008'''
\set OTH '''d1510000-0000-0000-0000-00000000a009'''
\set W1  '''d1510000-0000-0000-0000-00000000a00a'''
\set UOWNER  '''d1510000-0000-0000-0000-0000000000a1'''
\set UDESK   '''d1510000-0000-0000-0000-0000000000a2'''
\set UCOACH  '''d1510000-0000-0000-0000-0000000000a3'''
\set UNOBODY '''d1510000-0000-0000-0000-00000000a0ff'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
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
-- A class n hours from now, with room for p_cap.
create or replace function t_class(p_n int, p_hours numeric, p_cap int default 8) returns uuid language plpgsql as $$
declare v uuid := ('d1510000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid;
        v_room uuid := ('d1510000-0000-0000-0000-0000000d' || lpad(p_n::text, 4, '0'))::uuid;
begin
  -- Its own room, so the classes here never overlap in one room.
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, 'd1510000-0000-0000-0000-000000000001', 'd1510000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, name, starts_at, ends_at, capacity, booked_count, status)
  values (v, 'd1510000-0000-0000-0000-000000000001', 'd1510000-0000-0000-0000-0000000000c1',
          'd1510000-0000-0000-0000-00000000000c', v_room, 'Reformer',
          now() + make_interval(mins => (p_hours * 60)::int),
          now() + make_interval(mins => (p_hours * 60)::int + 50), p_cap, 0, 'scheduled');
  return v;
end $$;
-- A paid group: the host buys p_size, pays, and each of p_claim claims a seat.
-- p_paid_ago moves the payment back, which decides the cut-off.
create or replace function t_group(p_host uuid, p_occ uuid, p_size int, p_claim uuid[], p_paid_ago interval)
returns uuid language plpgsql as $$
declare v_pid uuid; v_gid uuid; v_tok text; c uuid; r text;
begin
  -- Build 6: credit on the account now pays first. These cases are about a group
  -- paid online, so the host's credit is set aside while the group is bought.
  update member_credits set voided_at = timestamptz '2000-01-01' where member_id = p_host and voided_at is null;
  r := t_as(p_host, format('select purchase_id::text from bestie_begin(%L, %L, %s)',
                           'd1510000-0000-0000-0000-000000000001', p_occ, p_size));
  if r like 'ERR%' then raise exception 'begin refused: %', r; end if;
  v_pid := r::uuid;
  if xendit_activate_success_internal(v_pid, 'py-d151-' || v_pid::text) <> 'activated' then
    raise exception 'payment did not activate';
  end if;
  update member_credits set voided_at = null where member_id = p_host and voided_at = timestamptz '2000-01-01';
  select bestie_group_id into v_gid from xendit_purchases where id = v_pid;
  select share_token into v_tok from bestie_groups where id = v_gid;
  foreach c in array p_claim loop
    r := t_as(c, format('select bestie_claim(%L)::text', v_tok));
    if (r::jsonb ->> 'ok') is distinct from 'true' then raise exception 'claim refused: %', r; end if;
  end loop;
  update bestie_groups set paid_at = now() - p_paid_ago where id = v_gid;
  return v_gid;
end $$;
-- The four figures of the worked examples, in pesos: paid / settled / credit / owed.
create or replace function t_row(p_gid uuid) returns text language sql as $$
  select (g.amount_cents / 100)::text || ' / ' || (coalesce(g.settled_cents, -100) / 100)::text || ' / '
         || (g.credited_cents / 100)::text || ' / ' || (g.owed_cents / 100)::text
    from bestie_groups g where g.id = p_gid;
$$;
create or replace function t_credit(p_member uuid) returns bigint language sql as $$
  select coalesce(sum(amount_cents), 0)::bigint from member_credits where member_id = p_member and voided_at is null;
$$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UDESK), (:UCOACH), ('d1510000-0000-0000-0000-0000000000b1'),
  (:H), (:B1), (:B2), (:B3), (:B4), (:B5), (:F1), (:N1), (:OTH), (:UNOBODY);
insert into profiles (id, email) values
  (:UOWNER,'d151-owner@example.com'), (:UDESK,'d151-desk@example.com'), (:UCOACH,'d151-coach@example.com'),
  ('d1510000-0000-0000-0000-0000000000b1','d151-ownerb@example.com'),
  (:H,'d151-h@example.com'), (:B1,'d151-b1@example.com'), (:B2,'d151-b2@example.com'),
  (:B3,'d151-b3@example.com'), (:B4,'d151-b4@example.com'), (:B5,'d151-b5@example.com'),
  (:F1,'d151-f1@example.com'), (:N1,'d151-n1@example.com'), (:OTH,'d151-oth@example.com'),
  (:UNOBODY,'d151-nobody@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Cutoff Studio','d151-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','d151-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_peak_allowed,
                             checkin_window_enforced, booking_window_days) values
  (:A, true, true, true, false, 60), (:B, true, false, true, false, 60);
insert into waiver_versions (studio_id, format, body, content_hash) values (:A, 'text', 'Waiver', 'd151hash');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('d1510000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'d151-owner@example.com','owner','active'),
  ('d1510000-0000-0000-0000-0000000aa0a2',:A,:UDESK,'d151-desk@example.com','front_desk','active'),
  ('d1510000-0000-0000-0000-0000000aa0a3',:A,:UCOACH,'d151-coach@example.com','instructor','active'),
  ('d1510000-0000-0000-0000-0000000aa0b1',:B,'d1510000-0000-0000-0000-0000000000b1','d151-ownerb@example.com','owner','active');
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  (:A,'xendit','v1.opaque-secret','v1.opaque-token',
   encode(extensions.digest('goodtoken','sha256'),'hex'), 'tok0', true, :UOWNER);
-- Members use their user id as their member id here, to keep the cases short.
insert into members (id, studio_id, first_name, last_name, email, status, user_id, waiver_signed_at) values
  (:H ,:A,'Hana','Host','d151-h@example.com','active',:H, now()),
  (:B1,:A,'Bea','Uno','d151-b1@example.com','active',:B1, now()),
  (:B2,:A,'Cora','Dos','d151-b2@example.com','active',:B2, now()),
  (:B3,:A,'Dani','Tres','d151-b3@example.com','active',:B3, now()),
  (:B4,:A,'Elle','Kuatro','d151-b4@example.com','active',:B4, now()),
  (:B5,:A,'Fia','Singko','d151-b5@example.com','active',:B5, now()),
  (:F1,:A,'Gia','First','d151-f1@example.com','active',:F1, now()),
  (:N1,:A,'Nia','Noshow','d151-n1@example.com','active',:N1, now()),
  (:W1,:A,'Wen','Waits','d151-w1@example.com','active', null, now()),
  (:OTH,:B,'Olli','Other','d151-oth@example.com','active',:OTH, now());
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values (:RM,:A,:LOC,'Studio A',20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT,:A,'Reformer',50,8);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status) values
  ('d1510000-0000-0000-0000-0000000000d1',:A,'Single Drop-in','drop_in',105000,'PHP',1,'public','active');
-- The studio's cut-off, as hours before the class, so the cases do not depend on
-- the hour this suite runs at. The evening-before rule has its own case below.
update studio_settings
   set bestie_enabled = true, bestie_price_pair_cents = 89000, bestie_price_group_cents = 45000,
       bestie_verify_until = date '2027-07-31',
       flex_deadline_mode = 'hours_before', flex_deadline_hours = 12
 where studio_id = :A;

-- =============================================================================
-- 1. The cut-off moment.
-- =============================================================================
select set_config('t.o_eve', t_class(1, 6)::text, false);
select set_config('t.g_eve', t_group(:H, current_setting('t.o_eve')::uuid, 2, array[:B1]::uuid[], interval '8 hours')::text, false);
select expect_text('the prices are fixed on the group when it is bought',
  (select pair_cents || '/' || group_cents || '/' || regular_cents from bestie_groups where id = current_setting('t.g_eve')::uuid),
  '89000/45000/105000');
update studio_settings set bestie_price_pair_cents = 99900, bestie_price_group_cents = 55500 where studio_id = :A;
select expect_text('a later change to the settings does not reprice it',
  (select pair_cents || '/' || group_cents from bestie_groups where id = current_setting('t.g_eve')::uuid), '89000/45000');
update studio_settings set bestie_price_pair_cents = 89000, bestie_price_group_cents = 45000 where studio_id = :A;

select expect_text('paid before the studio decides: the cut-off is that moment',
  (select kind from bestie_cutoff_run(current_setting('t.g_eve')::uuid)), 'evening');
select expect_true('which is 12 hours before this class',
  (select abs(extract(epoch from (c.cutoff_at - (o.starts_at - interval '12 hours')))) < 1
     from bestie_cutoff_run(current_setting('t.g_eve')::uuid) c, class_occurrences o
    where o.id = current_setting('t.o_eve')::uuid));
select expect_true('its reminder is 3 hours before the class',
  (select abs(extract(epoch from (c.reminder_at - (o.starts_at - interval '3 hours')))) < 1
     from bestie_cutoff_run(current_setting('t.g_eve')::uuid) c, class_occurrences o
    where o.id = current_setting('t.o_eve')::uuid));

-- The evening before, at the studio's own clock time: 20:00 the day before.
update studio_settings set flex_deadline_mode = 'previous_day_at', flex_deadline_time = '20:00' where studio_id = :A;
update class_occurrences set starts_at = timestamptz '2031-03-05 07:00:00+08', ends_at = timestamptz '2031-03-05 07:50:00+08'
 where id = current_setting('t.o_eve')::uuid;
select expect_text('the evening before is 20:00 the day before, studio time',
  (select to_char(cutoff_at at time zone 'Asia/Manila', 'YYYY-MM-DD HH24:MI') from bestie_cutoff_run(current_setting('t.g_eve')::uuid)),
  '2031-03-04 20:00');
update studio_settings set flex_deadline_mode = 'hours_before', flex_deadline_hours = 12, flex_deadline_time = '20:00' where studio_id = :A;
update class_occurrences set starts_at = now() + interval '6 hours', ends_at = now() + interval '6 hours 50 minutes'
 where id = current_setting('t.o_eve')::uuid;

-- =============================================================================
-- 2. The worked examples, in pesos: paid / settled / credit / owed.
-- =============================================================================
-- 2 paid, 2 verified.
select expect_text('before the cut-off nothing is settled', bestie_settle_run(current_setting('t.g_eve')::uuid), 'settled');
select expect_text('2 paid, 2 claimed', t_row(current_setting('t.g_eve')::uuid), '1780 / 1780 / 0 / 0');
select expect_text('settling a second time changes nothing', bestie_settle_run(current_setting('t.g_eve')::uuid), 'already_settled');
select expect_num('and no email goes out when nothing is owed or returned',
  (select count(*) from notifications where member_id = :H
     and template_key in ('bestie_pay_difference','bestie_credit_back')), 0);

-- 3 paid, 3 verified.
select set_config('t.o3', t_class(2, 6)::text, false);
select set_config('t.g3', t_group(:H, current_setting('t.o3')::uuid, 3, array[:B1,:B2]::uuid[], interval '8 hours')::text, false);
select bestie_settle_run(current_setting('t.g3')::uuid) as _;
select expect_text('3 paid, 3 claimed', t_row(current_setting('t.g3')::uuid), '1350 / 1350 / 0 / 0');

-- 3 paid, only 2 claim. One net figure: owes 430, no credit.
select set_config('t.o32', t_class(3, 6, 3)::text, false);
select set_config('t.g32', t_group(:H, current_setting('t.o32')::uuid, 3, array[:B1]::uuid[], interval '8 hours')::text, false);
insert into bookings (id, studio_id, occurrence_id, member_id, status, source, waitlist_position) values
  ('d1510000-0000-0000-0000-0000000b0001',:A,current_setting('t.o32')::uuid,:W1,'waitlisted','front_desk',1);
select expect_num('the unclaimed seat is held until the cut-off', bestie_seats_held_run(current_setting('t.o32')::uuid), 1);
select set_config('t.credit_before', t_credit(:H)::text, false);
select bestie_settle_run(current_setting('t.g32')::uuid) as _;
select expect_text('3 paid, only 2 claim', t_row(current_setting('t.g32')::uuid), '1350 / 1780 / 0 / 430');
select expect_num('no credit was written for it', t_credit(:H) - current_setting('t.credit_before')::bigint, 0);
select expect_num('the unclaimed seat went back to the class', bestie_seats_held_run(current_setting('t.o32')::uuid), 0);
select expect_num('one seat is recorded as released',
  (select released_seats from bestie_groups where id = current_setting('t.g32')::uuid), 1);
select expect_num('the waitlist was offered the released seat',
  (select count(*) from waitlist_offers where booking_id = 'd1510000-0000-0000-0000-0000000b0001'), 1);
select expect_num('both claimed seats are still booked',
  (select count(*) from bookings where occurrence_id = current_setting('t.o32')::uuid and status = 'booked' and payment_source = 'group'), 2);
select expect_num('the host gets one email with the amount',
  (select count(*) from notifications where member_id = :H and template_key = 'bestie_pay_difference'
     and payload ->> 'amount' = fmt_money(43000, 'PHP') and payload ->> 'settled' = fmt_money(178000, 'PHP')
     and payload ->> 'pay_url' like '%/bestie'), 1);

-- 3 paid, 3 claim, 2 verified and 1 unsure: provisional at the cut-off.
select set_config('t.o3u', t_class(4, 6)::text, false);
select set_config('t.g3u', t_group(:H, current_setting('t.o3u')::uuid, 3, array[:B1,:B2]::uuid[], interval '8 hours')::text, false);
insert into member_students (member_id, studio_id, verified, school, verified_until) values
  (:H,:A,true,'Ateneo',date '2027-07-31'), (:B1,:A,true,'Ateneo',date '2027-07-31');
select bestie_settle_run(current_setting('t.g3u')::uuid) as _;
select expect_text('an unsure ID counts provisionally at the cut-off', t_row(current_setting('t.g3u')::uuid), '1350 / 1350 / 0 / 0');
select set_config('t.bk_b2', (select b.id::text from bookings b where b.occurrence_id = current_setting('t.o3u')::uuid and b.member_id = :B2), false);
-- the desk approves the third
select expect_text('the desk taps ID checked',
  t_as(:UDESK, format('select bestie_door_check(%L, true)::text', current_setting('t.bk_b2')))::jsonb ->> 'approved', 'true');
select expect_text('then the desk approves the third', t_row(current_setting('t.g3u')::uuid), '1350 / 1350 / 0 / 0');
select expect_text('6 (j): the student is saved as verified until the studio date',
  (select verified::text || '/' || verified_until::text from member_students where member_id = :B2), 'true/2027-07-31');
select expect_true('and reads as verified, so is not asked again', student_verified_run(:B2));
-- or the desk rejects the third
select expect_text('the desk taps Not a student',
  t_as(:UDESK, format('select bestie_door_check(%L, false)::text', current_setting('t.bk_b2')))::jsonb ->> 'owed_cents', '148000');
select expect_text('or the desk rejects the third', t_row(current_setting('t.g3u')::uuid), '1350 / 2830 / 0 / 1480');
select expect_true('that student is no longer verified', not student_verified_run(:B2));
select expect_text('the rejected seat is still booked',
  (select status::text from bookings where id = current_setting('t.bk_b2')::uuid), 'booked');

-- 4 paid, 3 verified, 1 seat unclaimed: 450 back as credit.
select set_config('t.o4', t_class(5, 6)::text, false);
select set_config('t.g4', t_group(:H, current_setting('t.o4')::uuid, 4, array[:B1,:B3]::uuid[], interval '8 hours')::text, false);
select set_config('t.credit_before', t_credit(:H)::text, false);
select bestie_settle_run(current_setting('t.g4')::uuid) as _;
select expect_text('4 paid, 3 claimed, 1 unclaimed', t_row(current_setting('t.g4')::uuid), '1800 / 1350 / 450 / 0');
select expect_num('450 is on the host as studio credit', t_credit(:H) - current_setting('t.credit_before')::bigint, 45000);
select expect_num('the host gets one email about the credit',
  (select count(*) from notifications where member_id = :H and template_key = 'bestie_credit_back'
     and payload ->> 'amount' = fmt_money(45000, 'PHP')), 1);

-- 6 paid, 1 verified: only the host claimed. The pass does not apply.
select set_config('t.o6', t_class(6, 6)::text, false);
select set_config('t.g6', t_group(:H, current_setting('t.o6')::uuid, 6, array[]::uuid[], interval '8 hours')::text, false);
select set_config('t.credit_before', t_credit(:H)::text, false);
select bestie_settle_run(current_setting('t.g6')::uuid) as _;
select expect_text('6 paid, 1 claimed', t_row(current_setting('t.g6')::uuid), '2700 / 1050 / 1650 / 0');
select expect_num('1,650 is on the host as studio credit', t_credit(:H) - current_setting('t.credit_before')::bigint, 165000);
select expect_num('five seats went back to the class',
  (select released_seats from bestie_groups where id = current_setting('t.g6')::uuid), 5);

-- 3 paid on the morning of the class: settled 1 hour before.
select set_config('t.o_hr', t_class(7, 6)::text, false);
select set_config('t.g_hr', t_group(:H, current_setting('t.o_hr')::uuid, 3, array[:B1,:B3]::uuid[], interval '2 hours')::text, false);
select expect_text('paid after the studio decided: 1 hour before the class',
  (select kind from bestie_cutoff_run(current_setting('t.g_hr')::uuid)), 'hour');
select expect_text('not settled while more than an hour remains', bestie_settle_run(current_setting('t.g_hr')::uuid), 'not_yet');
update class_occurrences set starts_at = now() + interval '50 minutes', ends_at = now() + interval '100 minutes'
 where id = current_setting('t.o_hr')::uuid;
select expect_text('settled inside the last hour', bestie_settle_run(current_setting('t.g_hr')::uuid), 'settled');
select expect_text('3 paid on the morning, 3 claimed', t_row(current_setting('t.g_hr')::uuid), '1350 / 1350 / 0 / 0');
select expect_true('its reminder would be 30 minutes before the class',
  (select abs(extract(epoch from (g.reminder_at - (o.starts_at - interval '30 minutes')))) < 1
     from bestie_groups g join class_occurrences o on o.id = g.occurrence_id where g.id = current_setting('t.g_hr')::uuid));

-- Paid inside the last hour: settles when the class starts, no link (6 (d)).
select set_config('t.o_st', t_class(8, 0.5)::text, false);
select set_config('t.g_st', t_group(:H, current_setting('t.o_st')::uuid, 3, array[:B1]::uuid[], interval '1 minute')::text, false);
select expect_text('paid inside the last hour: the cut-off is the class start',
  (select kind from bestie_cutoff_run(current_setting('t.g_st')::uuid)), 'start');
select expect_text('not settled before the class starts', bestie_settle_run(current_setting('t.g_st')::uuid), 'not_yet');
update class_occurrences set starts_at = now() - interval '1 minute' where id = current_setting('t.o_st')::uuid;
select set_config('t.mail_before', (select count(*)::text from notifications where member_id = :H and template_key = 'bestie_pay_difference'), false);
select bestie_settle_run(current_setting('t.g_st')::uuid) as _;
select expect_text('it owes at the desk', t_row(current_setting('t.g_st')::uuid), '1350 / 1780 / 0 / 430');
select expect_num('and no pay link is emailed',
  (select count(*) from notifications where member_id = :H and template_key = 'bestie_pay_difference')
  - current_setting('t.mail_before')::bigint, 0);
select expect_true('and there is no reminder for it',
  (select reminder_at is null from bestie_groups where id = current_setting('t.g_st')::uuid));

-- =============================================================================
-- 3. Pay the difference: the link.
-- =============================================================================
select expect_text('another member cannot start the payment',
  t_as(:B1, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.g32'))), 'ERR PT403');
select expect_text('a caller the studio has never seen cannot either',
  t_as(:UNOBODY, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.g32'))), 'ERR PT403');
select expect_text('the front desk cannot start it for the host',
  t_as(:UDESK, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.g32'))), 'ERR PT403');
select expect_text('nothing to pay on a group that owes nothing',
  t_as(:H, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.g3'))), 'ERR PT409');
-- Build 6: credit on the account now pays first (its own suite covers that). This
-- section is the link paid online, so the host's credit is set aside for it.
update member_credits set voided_at = timestamptz '2000-01-01' where member_id = :H and voided_at is null;
select set_config('t.top', t_as(:H, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.g32'))), false);
select expect_num('the database fixes the amount at what is owed',
  (select amount_cents from xendit_purchases where id = current_setting('t.top')::uuid), 43000);
select expect_text('the money view shows the host the same',
  (select (x ->> 'owed_cents') || '/' || (x ->> 'can_pay') || '/' || (x ->> 'can_cancel') || '/' || (x ->> 'settled')
     from jsonb_array_elements(t_as(:H, format('select bestie_group_money(%L)::text', :A))::jsonb) x
    where x ->> 'id' = current_setting('t.g32')), '43000/true/false/true');
select expect_text('the payment lands', xendit_activate_success_internal(current_setting('t.top')::uuid, 'py-d151-top'), 'activated');
select expect_text('paid by link: nothing owed', t_row(current_setting('t.g32')::uuid), '1350 / 1780 / 0 / 0');
select expect_num('430 is recorded as paid on top',
  (select extra_paid_cents from bestie_groups where id = current_setting('t.g32')::uuid), 43000);
select expect_num('the payment is attached to the group',
  (select count(*) from payments where bestie_group_id = current_setting('t.g32')::uuid and status = 'succeeded'), 2);
select expect_num('nobody was booked a second time',
  (select count(*) from bookings where occurrence_id = current_setting('t.o32')::uuid and payment_source = 'group'), 2);
select expect_num('the host is thanked once',
  (select count(*) from notifications where member_id = :H and template_key = 'bestie_difference_paid'), 1);
select expect_text('the same payment told twice changes nothing',
  xendit_activate_success_internal(current_setting('t.top')::uuid, 'py-d151-top'), 'already_succeeded');
select expect_text('still nothing owed and nothing extra', t_row(current_setting('t.g32')::uuid), '1350 / 1780 / 0 / 0');
update member_credits set voided_at = null where member_id = :H and voided_at = timestamptz '2000-01-01';

-- The reminder: once, only while owed, only before the class.
update bestie_groups set reminder_at = now() - interval '1 minute' where id = current_setting('t.g3u')::uuid;
select expect_num('the sweep sends the one reminder', (bestie_settle_sweep() ->> 'reminded')::bigint, 1);
select expect_num('a second sweep does not send it again', (bestie_settle_sweep() ->> 'reminded')::bigint, 0);
select expect_num('the reminder carries the amount',
  (select count(*) from notifications where member_id = :H and template_key = 'bestie_pay_difference_reminder'
     and payload ->> 'amount' = fmt_money(148000, 'PHP')), 1);

-- =============================================================================
-- 4. The desk: Owes, and Mark collected.
-- =============================================================================
select expect_text('a coach cannot mark it collected',
  t_as(:UCOACH, format('select bestie_mark_collected(%L, ''cash'')::text', current_setting('t.g3u'))), 'ERR PT403');
select expect_text('the host cannot mark it collected',
  t_as(:H, format('select bestie_mark_collected(%L, ''cash'')::text', current_setting('t.g3u'))), 'ERR PT403');
select expect_text('another studio''s owner cannot',
  t_as('d1510000-0000-0000-0000-0000000000b1', format('select bestie_mark_collected(%L, ''cash'')::text', current_setting('t.g3u'))), 'ERR PT403');
select expect_text('a way of paying must be chosen',
  t_as(:UDESK, format('select bestie_mark_collected(%L, ''iou'')::text', current_setting('t.g3u'))), 'ERR PT409');
select expect_text('the front desk marks it collected',
  t_as(:UDESK, format('select bestie_mark_collected(%L, ''gcash'')::text', current_setting('t.g3u')))::jsonb ->> 'amount_cents', '148000');
select expect_text('collected at the desk: nothing owed', t_row(current_setting('t.g3u')::uuid), '1350 / 2830 / 0 / 0');
select expect_num('a desk payment is recorded against the group',
  (select count(*) from payments where bestie_group_id = current_setting('t.g3u')::uuid and provider = 'manual'
     and method = 'gcash' and amount_cents = 148000 and kind = 'bestie'
     and recorded_by = :UDESK), 1);
select expect_text('it cannot be collected twice',
  t_as(:UDESK, format('select bestie_mark_collected(%L, ''cash'')::text', current_setting('t.g3u'))), 'ERR PT409');
-- The desk changes its mind after collecting: the extra returns as credit, never money.
select set_config('t.credit_before', t_credit(:H)::text, false);
select t_as(:UDESK, format('select bestie_door_check(%L, true)::text', current_setting('t.bk_b2'))) as _;
select expect_text('approved after all: the extra is studio credit', t_row(current_setting('t.g3u')::uuid), '1350 / 1350 / 1480 / 0');
select expect_num('1,480 is on the host as studio credit', t_credit(:H) - current_setting('t.credit_before')::bigint, 148000);
select expect_num('no payment was refunded',
  (select coalesce(sum(refunded_cents), 0) from payments where bestie_group_id = current_setting('t.g3u')::uuid), 0);

-- The door check: who may, and what it is.
select expect_text('a coach cannot check an ID at the door',
  t_as(:UCOACH, format('select bestie_door_check(%L, true)::text', current_setting('t.bk_b2'))), 'ERR PT403');
select expect_text('a member cannot approve their own',
  t_as(:B2, format('select bestie_door_check(%L, true)::text', current_setting('t.bk_b2'))), 'ERR PT403');
select expect_text('a booking that is not a Bestie seat is refused',
  t_as(:UDESK, 'select bestie_door_check(''d1510000-0000-0000-0000-0000000b0001'', true)::text'), 'ERR PT404');

-- A door rejection that drops the group from 3 to 2 students.
select set_config('t.o_drop', t_class(9, 6)::text, false);
select set_config('t.g_drop', t_group(:H, current_setting('t.o_drop')::uuid, 4, array[:B1,:B3,:B4]::uuid[], interval '8 hours')::text, false);
select bestie_settle_run(current_setting('t.g_drop')::uuid) as _;
select expect_text('4 paid, 4 claimed', t_row(current_setting('t.g_drop')::uuid), '1800 / 1800 / 0 / 0');
select t_as(:UDESK, format('select bestie_door_check(%L, false)::text',
  (select b.id from bookings b where b.occurrence_id = current_setting('t.o_drop')::uuid and b.member_id = :B4))) as _;
select expect_text('one rejected of 4: three students at 450, one seat regular', t_row(current_setting('t.g_drop')::uuid), '1800 / 2400 / 0 / 600');
select t_as(:UDESK, format('select bestie_door_check(%L, false)::text',
  (select b.id from bookings b where b.occurrence_id = current_setting('t.o_drop')::uuid and b.member_id = :B3))) as _;
select expect_text('two rejected of 4: two students at 890, two seats regular', t_row(current_setting('t.g_drop')::uuid), '1800 / 3880 / 0 / 2080');
select expect_num('no seat was cancelled for money owed',
  (select count(*) from bookings where occurrence_id = current_setting('t.o_drop')::uuid and status = 'booked'), 4);
-- A door answer before the cut-off waits for it.
select set_config('t.o_pre', t_class(10, 30)::text, false);
select set_config('t.g_pre', t_group(:H, current_setting('t.o_pre')::uuid, 3, array[:B1,:B5]::uuid[], interval '1 minute')::text, false);
select t_as(:UDESK, format('select bestie_door_check(%L, false)::text',
  (select b.id from bookings b where b.occurrence_id = current_setting('t.o_pre')::uuid and b.member_id = :B5))) as _;
select expect_true('rejected before the cut-off: nothing is owed yet',
  (select settled_at is null and owed_cents = 0 from bestie_groups where id = current_setting('t.g_pre')::uuid));
update class_occurrences set starts_at = now() + interval '6 hours', ends_at = now() + interval '7 hours' where id = current_setting('t.o_pre')::uuid;
update bestie_groups set paid_at = now() - interval '8 hours' where id = current_setting('t.g_pre')::uuid;
select expect_num('the sweep settles it', (bestie_settle_sweep() ->> 'settled')::bigint, 1);
select expect_text('and the earlier rejection is in the price', t_row(current_setting('t.g_pre')::uuid), '1350 / 2830 / 0 / 1480');

-- =============================================================================
-- 5. The host's cancel (3 (o)), and the first class (6 (i)).
-- =============================================================================
select set_config('t.o_can', t_class(11, 40, 3)::text, false);
select set_config('t.g_can', t_group(:H, current_setting('t.o_can')::uuid, 3, array[:F1]::uuid[], interval '1 minute')::text, false);
select expect_true('a claimed Bestie seat counts as a first class while it stands', member_has_had_free(:A, :F1));
select expect_text('a bestie cannot cancel the group',
  t_as(:F1, format('select bestie_cancel_group(%L)::text', current_setting('t.g_can'))), 'ERR PT403');
select expect_text('nor can a caller the studio has never seen',
  t_as(:UNOBODY, format('select bestie_cancel_group(%L)::text', current_setting('t.g_can'))), 'ERR PT403');
select expect_text('the money view offers the cancel before the cut-off',
  (select x ->> 'can_cancel' from jsonb_array_elements(t_as(:H, format('select bestie_group_money(%L)::text', :A))::jsonb) x
    where x ->> 'id' = current_setting('t.g_can')), 'true');
select set_config('t.credit_before', t_credit(:H)::text, false);
select expect_text('the host cancels before the cut-off',
  t_as(:H, format('select bestie_cancel_group(%L)::text', current_setting('t.g_can')))::jsonb ->> 'credit_cents', '135000');
select expect_num('host cancels before the cut-off: 1,350 back as studio credit',
  t_credit(:H) - current_setting('t.credit_before')::bigint, 135000);
select expect_text('the group reads cancelled, with nothing owed',
  (select status || '/' || owed_cents || '/' || credited_cents from bestie_groups where id = current_setting('t.g_can')::uuid), 'cancelled/0/135000');
select expect_num('every seat is cancelled',
  (select count(*) from bookings where occurrence_id = current_setting('t.o_can')::uuid and status = 'cancelled'), 2);
select expect_num('the class has all its spaces back',
  (select capacity - booked_count - occurrence_seats_held(id) from class_occurrences where id = current_setting('t.o_can')::uuid), 3);
select expect_true('6 (i): the cancelled seat does not count as a first class', not member_has_had_free(:A, :F1));
select expect_text('so that bestie can still get a free first class',
  free_first_eligibility_run(:A, :F1) ->> 'ok', 'true');
select expect_num('the host is told once', (select count(*) from notifications where member_id = :H and template_key = 'bestie_group_cancelled'
  and payload ->> 'amount' = fmt_money(135000, 'PHP')), 1);
select expect_num('the bestie is told once', (select count(*) from notifications where member_id = :F1 and template_key = 'bestie_group_cancelled_bestie'), 1);
select expect_text('the share link is dead',
  (select share_token is null from bestie_groups where id = current_setting('t.g_can')::uuid)::text, 'true');
select expect_text('it cannot be cancelled twice',
  t_as(:H, format('select bestie_cancel_group(%L)::text', current_setting('t.g_can'))), 'ERR PT409');
-- After the cut-off: nothing.
select set_config('t.credit_before', t_credit(:H)::text, false);
select expect_text('host tries to cancel after the cut-off',
  t_as(:H, format('select bestie_cancel_group(%L)::text', current_setting('t.g3'))), 'ERR PT409');
select expect_text('the front desk cannot either, after the cut-off',
  t_as(:UDESK, format('select bestie_cancel_group(%L)::text', current_setting('t.g3'))), 'ERR PT409');
select expect_num('nothing is returned', t_credit(:H) - current_setting('t.credit_before')::bigint, 0);
select expect_text('and the group stands as settled', t_row(current_setting('t.g3')::uuid), '1350 / 1350 / 0 / 0');
select expect_text('the money view no longer offers the cancel',
  (select x ->> 'can_cancel' from jsonb_array_elements(t_as(:H, format('select bestie_group_money(%L)::text', :A))::jsonb) x
    where x ->> 'id' = current_setting('t.g3')), 'false');
-- A payment that lands on a cancelled group becomes studio credit, and books nobody.
insert into xendit_purchases (id, studio_id, member_id, amount_cents, currency, bestie_group_id)
values ('d1510000-0000-0000-0000-0000000f0001', :A, :H, 43000, 'PHP', current_setting('t.g_can')::uuid);
select set_config('t.credit_before', t_credit(:H)::text, false);
select xendit_activate_success_internal('d1510000-0000-0000-0000-0000000f0001', 'py-d151-late') as _;
select expect_num('a late payment on a cancelled group is studio credit', t_credit(:H) - current_setting('t.credit_before')::bigint, 43000);
select expect_num('and nobody is booked by it',
  (select count(*) from bookings where occurrence_id = current_setting('t.o_can')::uuid and status = 'booked'), 0);

-- =============================================================================
-- 6. A no-show after the price is settled (3 (h)).
-- =============================================================================
select set_config('t.o_ns', t_class(12, 6)::text, false);
select set_config('t.g_ns', t_group(:H, current_setting('t.o_ns')::uuid, 3, array[:B1,:N1]::uuid[], interval '8 hours')::text, false);
select bestie_settle_run(current_setting('t.g_ns')::uuid) as _;
select set_config('t.credit_before', t_credit(:H)::text, false);
update bookings set status = 'no_show' where occurrence_id = current_setting('t.o_ns')::uuid and member_id = :N1;
select bestie_settle_sweep() as _;
select expect_text('a no-show changes no price', t_row(current_setting('t.g_ns')::uuid), '1350 / 1350 / 0 / 0');
select expect_num('and returns nothing', t_credit(:H) - current_setting('t.credit_before')::bigint, 0);
select expect_true('the no-show still counts as a first class', member_has_had_free(:A, :N1));
select expect_text('so no free first class later', free_first_eligibility_run(:A, :N1) ->> 'ok', 'false');

-- =============================================================================
-- 7. Nothing else moved.
-- =============================================================================
select expect_true('the money check finds nothing attached to nothing',
  not (daily_money_check(:A)::text like '%bestie%'));
select expect_num('no payment in this suite was refunded as money',
  (select coalesce(sum(refunded_cents), 0) from payments where studio_id = :A), 0);
select expect_num('the 5-minute job runs the settle sweep, in the same job',
  (select count(*) from cron.job where jobname = 'studiior-every-5-min'
     and command = 'select run_cron_group(array[''sweep_waitlist'',''sweep_cover_escalations'',''bestie_settle_sweep''])'), 1);
select expect_num('no new job was added for it', (select count(*) from cron.job where command like '%bestie%'), 1);
select expect_text('a signed-in person cannot run the sweep', t_as(:H, 'select bestie_settle_sweep()::text'), 'ERR 42501');
select expect_text('nor settle a group directly',
  t_as(:H, format('select bestie_settle_run(%L)', current_setting('t.g_pre'))), 'ERR 42501');
select expect_text('nor read another studio''s money',
  t_as(:OTH, format('select bestie_group_money(%L)::text', :A)), 'ERR PT403');
select expect_num('six emails exist', (select count(*) from notification_templates where key in
  ('bestie_pay_difference','bestie_pay_difference_reminder','bestie_difference_paid','bestie_credit_back',
   'bestie_group_cancelled','bestie_group_cancelled_bestie')), 6);
select expect_num('none of them has an em dash',
  (select count(*) from notification_templates where key like 'bestie%' and (text_body like '%' || chr(8212) || '%' or subject like '%' || chr(8212) || '%')), 0);
select expect_num('signed-in people reach five new functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('bestie_group_money','bestie_topup_begin','bestie_cancel_group','bestie_mark_collected','bestie_door_check',
                       'bestie_cutoff_run','bestie_settle_amount_run','bestie_balance_run','bestie_settle_run',
                       'bestie_topup_paid_run','bestie_settle_sweep','bestie_activate_run','tg_bestie_group_prices')
     and has_function_privilege('authenticated', p.oid, 'execute')), 5);
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'bestie_cutoff_test: all checks passed'; end $$;
