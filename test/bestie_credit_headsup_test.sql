-- =============================================================================
-- Decision 151, build 6 — the noon heads-up to the host, and studio credit at
-- Bestie Pass checkout and on "Pay the difference". UUID space: 6151.
--
-- Part A: the heads-up moment (the hour, the setting, late groups); sent once;
-- not sent when every seat is claimed, when cancelled or past the cut-off; each
-- outcome's words in exact pesos, and its figures against what the settle then
-- produces; the group's own share link; the page notice equal to the email.
-- Part B: full credit with no Xendit; part credit leaving at least 20; no
-- credit exactly as before; a payment that does not go through takes no
-- credit; the difference with full, part and no credit; credit returned for a
-- released seat used on the same group; cancel returns the full value; Sales
-- counts new money once; receipts. Both: grants, the job, anon stays SIXTEEN.
-- =============================================================================
\set A   '''61510000-0000-0000-0000-000000000001'''
\set B   '''61510000-0000-0000-0000-000000000002'''
\set CT  '''61510000-0000-0000-0000-0000000000c1'''
\set LOC '''61510000-0000-0000-0000-00000000000c'''
\set RM  '''61510000-0000-0000-0000-000000000b01'''
\set HA  '''61510000-0000-0000-0000-00000000a001'''
\set HB  '''61510000-0000-0000-0000-00000000a002'''
\set HC  '''61510000-0000-0000-0000-00000000a003'''
\set HD  '''61510000-0000-0000-0000-00000000a004'''
\set HE  '''61510000-0000-0000-0000-00000000a005'''
\set HF  '''61510000-0000-0000-0000-00000000a006'''
\set HG  '''61510000-0000-0000-0000-00000000a007'''
\set HX  '''61510000-0000-0000-0000-00000000a008'''
\set B1  '''61510000-0000-0000-0000-00000000a011'''
\set B2  '''61510000-0000-0000-0000-00000000a012'''
\set B3  '''61510000-0000-0000-0000-00000000a013'''
\set K1  '''61510000-0000-0000-0000-00000000a021'''
\set K2  '''61510000-0000-0000-0000-00000000a022'''
\set K3  '''61510000-0000-0000-0000-00000000a023'''
\set K4  '''61510000-0000-0000-0000-00000000a024'''
\set K5  '''61510000-0000-0000-0000-00000000a025'''
\set K6  '''61510000-0000-0000-0000-00000000a026'''
\set K7  '''61510000-0000-0000-0000-00000000a027'''
\set OTH '''61510000-0000-0000-0000-00000000a009'''
\set UOWNER  '''61510000-0000-0000-0000-0000000000a1'''
\set UDESK   '''61510000-0000-0000-0000-0000000000a2'''
\set UNOBODY '''61510000-0000-0000-0000-00000000a0ff'''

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
declare v uuid := ('61510000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid;
        v_room uuid := ('61510000-0000-0000-0000-0000000d' || lpad(p_n::text, 4, '0'))::uuid;
begin
  -- Its own room, so the classes here never overlap in one room.
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, '61510000-0000-0000-0000-000000000001', '61510000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, name, starts_at, ends_at, capacity, booked_count, status)
  values (v, '61510000-0000-0000-0000-000000000001', '61510000-0000-0000-0000-0000000000c1',
          '61510000-0000-0000-0000-00000000000c', v_room, 'Reformer',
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
  r := t_as(p_host, format('select purchase_id::text from bestie_begin(%L, %L, %s)',
                           '61510000-0000-0000-0000-000000000001', p_occ, p_size));
  if r like 'ERR%' then raise exception 'begin refused: %', r; end if;
  v_pid := r::uuid;
  if xendit_activate_success_internal(v_pid, 'py-6151-' || v_pid::text) <> 'activated' then
    raise exception 'payment did not activate';
  end if;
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


-- The answer of a begin, as json text: purchase, amount to pay and credit applied.
create or replace function t_begin(p_host uuid, p_occ uuid, p_size int) returns jsonb language plpgsql as $$
declare r text;
begin
  r := t_as(p_host, format('select row_to_json(x)::text from bestie_begin(%L, %L, %s) x',
                           '61510000-0000-0000-0000-000000000001', p_occ, p_size));
  if r like 'ERR%' then raise exception 'begin refused: %', r; end if;
  return r::jsonb;
end $$;
create or replace function t_topup(p_host uuid, p_gid uuid) returns jsonb language plpgsql as $$
declare r text;
begin
  r := t_as(p_host, format('select row_to_json(x)::text from bestie_topup_begin(%L) x', p_gid));
  if r like 'ERR%' then raise exception 'pay the difference refused: %', r; end if;
  return r::jsonb;
end $$;
create or replace function t_pay(p_pid uuid) returns text language sql as $$
  select xendit_activate_success_internal(p_pid, 'py-6151-' || p_pid::text);
$$;
-- Unused studio credit, in cents.
create or replace function t_avail(p_member uuid) returns bigint language sql as $$
  select coalesce(sum(amount_cents - used_cents), 0)::bigint from member_credits
   where member_id = p_member and voided_at is null;
$$;
create or replace function t_give(p_member uuid, p_cents int) returns void language sql as $$
  insert into member_credits (studio_id, member_id, amount_cents, currency, reason)
  values ('61510000-0000-0000-0000-000000000001', p_member, p_cents, 'PHP', 'studio_credit');
$$;
-- Settle one group now: its cut-off is moved behind us, then put back.
create or replace function t_settle(p_gid uuid) returns text language plpgsql as $$
declare r text;
begin
  update studio_settings set flex_deadline_hours = 30 where studio_id = '61510000-0000-0000-0000-000000000001';
  r := bestie_settle_run(p_gid);
  update studio_settings set flex_deadline_hours = 12 where studio_id = '61510000-0000-0000-0000-000000000001';
  return r;
end $$;
create or replace function t_mail(p_member uuid, p_key text) returns bigint language sql as $$
  select count(*) from notifications where member_id = p_member and template_key = p_key;
$$;
create or replace function t_at(p_gid uuid) returns text language sql as $$
  select coalesce(to_char(send_at at time zone 'Asia/Manila', 'MM-DD HH24:MI'), 'none') || ' / '
         || coalesce(to_char(notice_from at time zone 'Asia/Manila', 'MM-DD HH24:MI'), 'none') || ' / ' || late::text
    from bestie_headsup_at_run(p_gid);
$$;
create or replace function t_stat(p_key text) returns bigint language sql as $$
  select (t_as('61510000-0000-0000-0000-0000000000a1',
               'select bestie_sales_stats(''61510000-0000-0000-0000-000000000001'')::text')::jsonb ->> p_key)::bigint;
$$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UDESK), ('61510000-0000-0000-0000-0000000000b1'),
  (:HA), (:HB), (:HC), (:HD), (:HE), (:HF), (:HG), (:HX), (:B1), (:B2), (:B3),
  (:K1), (:K2), (:K3), (:K4), (:K5), (:K6), (:K7), (:OTH), (:UNOBODY);
insert into profiles (id, email)
select u.id, '6151-' || right(u.id::text, 4) || '@example.com' from auth.users u where u.id::text like '61510000-%';

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Heads Up Studio','6151-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','6151-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_peak_allowed,
                             checkin_window_enforced, booking_window_days) values
  (:A, true, true, true, false, 60), (:B, true, false, true, false, 60);
insert into waiver_versions (studio_id, format, body, content_hash) values (:A, 'text', 'Waiver', '6151hash');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('61510000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'6151-owner@example.com','owner','active'),
  ('61510000-0000-0000-0000-0000000aa0a2',:A,:UDESK,'6151-desk@example.com','front_desk','active'),
  ('61510000-0000-0000-0000-0000000aa0b1',:B,'61510000-0000-0000-0000-0000000000b1','6151-ownerb@example.com','owner','active');
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  (:A,'xendit','v1.opaque-secret','v1.opaque-token',
   encode(extensions.digest('goodtoken','sha256'),'hex'), 'tok0', true, :UOWNER);
insert into members (id, studio_id, first_name, last_name, email, status, user_id, waiver_signed_at)
select u.id, :A, 'Member', right(u.id::text, 4), '6151-' || right(u.id::text, 4) || '@example.com', 'active', u.id, now()
  from auth.users u where u.id::text like '61510000-0000-0000-0000-00000000a0%' and u.id not in (:OTH, :UNOBODY);
insert into members (id, studio_id, first_name, last_name, email, status, user_id, waiver_signed_at) values
  (:OTH,:B,'Olli','Other','6151-oth@example.com','active',:OTH, now());
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values (:RM,:A,:LOC,'Studio A',20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT,:A,'Reformer',50,8);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status) values
  ('61510000-0000-0000-0000-0000000000d1',:A,'Single Drop-in','drop_in',105000,'PHP',1,'public','active');
-- The cut-off is 12 hours before the class and the heads-up hour is the hour
-- it is now, so a class this time tomorrow has its moment just behind us and
-- its cut-off 12 hours ahead, whatever hour this suite runs at.
update studio_settings
   set bestie_enabled = true, bestie_price_pair_cents = 89000, bestie_price_group_cents = 45000,
       bestie_verify_until = date '2027-07-31',
       flex_deadline_mode = 'hours_before', flex_deadline_hours = 12,
       bestie_headsup_hour = extract(hour from (now() at time zone 'Asia/Manila'))::int
 where studio_id = :A;

select expect_true('the heads-up hour is empty for a studio that never set it',
  (select bestie_headsup_hour is null from studio_settings where studio_id = :B));

-- =============================================================================
-- A1. The moment, on fixed dates (the function reads no clock).
-- =============================================================================
select set_config('t.o_x', t_class(1, 24)::text, false);
select set_config('t.g_x', t_group(:HX, current_setting('t.o_x')::uuid, 3, array[]::uuid[], interval '3 days')::text, false);
update studio_settings set flex_deadline_mode = 'previous_day_at', flex_deadline_time = '20:00', bestie_headsup_hour = null where studio_id = :A;
update class_occurrences set starts_at = timestamptz '2031-03-10 18:00:00+08', ends_at = timestamptz '2031-03-10 18:50:00+08'
 where id = current_setting('t.o_x')::uuid;

update bestie_groups set paid_at = timestamptz '2031-03-01 10:00:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('with no hour set it is 12 noon the day before, studio time', t_at(current_setting('t.g_x')::uuid), '03-09 12:00 / 03-09 12:00 / false');
update studio_settings set bestie_headsup_hour = 9 where studio_id = :A;
select expect_text('the setting moves the hour', t_at(current_setting('t.g_x')::uuid), '03-09 09:00 / 03-09 09:00 / false');
update studio_settings set bestie_headsup_hour = 12 where studio_id = :A;

update bestie_groups set paid_at = timestamptz '2031-03-09 13:00:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('paid after noon: 2 hours before its own cut-off, and the notice shows from payment',
  t_at(current_setting('t.g_x')::uuid), '03-09 18:00 / 03-09 13:00 / true');
update bestie_groups set paid_at = timestamptz '2031-03-09 17:30:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('paid under 1 hour before that moment: no email, the notice only',
  t_at(current_setting('t.g_x')::uuid), 'none / 03-09 17:30 / true');
update bestie_groups set paid_at = timestamptz '2031-03-09 17:00:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('paid exactly 1 hour before that moment: the email goes',
  t_at(current_setting('t.g_x')::uuid), '03-09 18:00 / 03-09 17:00 / true');
update bestie_groups set paid_at = timestamptz '2031-03-09 21:00:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('paid after the evening cut-off: 2 hours before the 1 hour cut-off',
  t_at(current_setting('t.g_x')::uuid), '03-10 15:00 / 03-09 21:00 / true');
update class_occurrences set starts_at = timestamptz '2031-03-10 07:00:00+08', ends_at = timestamptz '2031-03-10 07:50:00+08'
 where id = current_setting('t.o_x')::uuid;
select expect_text('that moment in the night: no email',
  t_at(current_setting('t.g_x')::uuid), 'none / 03-09 21:00 / true');
update class_occurrences set starts_at = timestamptz '2031-03-10 10:00:00+08', ends_at = timestamptz '2031-03-10 10:50:00+08'
 where id = current_setting('t.o_x')::uuid;
select expect_text('7 AM is allowed', t_at(current_setting('t.g_x')::uuid), '03-10 07:00 / 03-09 21:00 / true');
update class_occurrences set starts_at = timestamptz '2031-03-11 00:00:00+08', ends_at = timestamptz '2031-03-11 00:50:00+08'
 where id = current_setting('t.o_x')::uuid;
update bestie_groups set paid_at = timestamptz '2031-03-10 20:30:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('paid after the evening cut-off for a midnight class: 9 PM is allowed, but this one was paid too late',
  t_at(current_setting('t.g_x')::uuid), 'none / 03-10 20:30 / true');
update bestie_groups set paid_at = timestamptz '2031-03-10 20:00:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('and paid at 8 PM it goes at 9 PM',
  t_at(current_setting('t.g_x')::uuid), '03-10 21:00 / 03-10 20:00 / true');
update class_occurrences set starts_at = timestamptz '2031-03-10 18:00:00+08', ends_at = timestamptz '2031-03-10 18:50:00+08'
 where id = current_setting('t.o_x')::uuid;
update bestie_groups set paid_at = timestamptz '2031-03-10 17:30:00+08' where id = current_setting('t.g_x')::uuid;
select expect_text('paid inside the last hour: no email', t_at(current_setting('t.g_x')::uuid), 'none / 03-10 17:30 / true');

-- Back to the clock-free set-up, and this group out of the way.
update class_occurrences set starts_at = now() + interval '72 hours', ends_at = now() + interval '72 hours 50 minutes'
 where id = current_setting('t.o_x')::uuid;
update bestie_groups set paid_at = now() - interval '3 days' where id = current_setting('t.g_x')::uuid;
update studio_settings
   set flex_deadline_mode = 'hours_before', flex_deadline_hours = 12,
       bestie_headsup_hour = extract(hour from (now() at time zone 'Asia/Manila'))::int
 where studio_id = :A;

-- =============================================================================
-- A2. The outcomes, in words and exact pesos.
-- =============================================================================
-- S1: 3 paid, 2 claimed. The price drops below the 3 student price.
select set_config('t.o1', t_class(11, 24)::text, false);
select set_config('t.s1', t_group(:HA, current_setting('t.o1')::uuid, 3, array[:B1]::uuid[], interval '3 days')::text, false);
-- S2: 4 paid, 3 claimed. A seat is simply released.
select set_config('t.o2', t_class(12, 24)::text, false);
select set_config('t.s2', t_group(:HB, current_setting('t.o2')::uuid, 4, array[:B1,:B2]::uuid[], interval '3 days')::text, false);
-- S3: 3 paid, the host alone. The regular price.
select set_config('t.o3', t_class(13, 24)::text, false);
select set_config('t.s3', t_group(:HC, current_setting('t.o3')::uuid, 3, array[]::uuid[], interval '3 days')::text, false);
-- S4: 2 paid, the host alone.
select set_config('t.o4', t_class(14, 24)::text, false);
select set_config('t.s4', t_group(:HD, current_setting('t.o4')::uuid, 2, array[]::uuid[], interval '3 days')::text, false);
-- S5: 4 paid, 2 claimed.
select set_config('t.o5', t_class(15, 24)::text, false);
select set_config('t.s5', t_group(:HE, current_setting('t.o5')::uuid, 4, array[:B1]::uuid[], interval '3 days')::text, false);
-- Every seat claimed.
select set_config('t.o6', t_class(16, 24)::text, false);
select set_config('t.sall', t_group(:HF, current_setting('t.o6')::uuid, 2, array[:B1]::uuid[], interval '3 days')::text, false);
-- Cancelled by the host before the cut-off.
select set_config('t.o7', t_class(17, 24)::text, false);
select set_config('t.scan', t_group(:HG, current_setting('t.o7')::uuid, 3, array[]::uuid[], interval '3 days')::text, false);
select t_as(:HG, format('select bestie_cancel_group(%L)::text', current_setting('t.scan'))) as _;
-- The credit that came back is set aside, so this host's next groups are paid online.
update member_credits set voided_at = now() where member_id = :HG;
-- A class two days out: its moment is tomorrow.
select set_config('t.o8', t_class(18, 48)::text, false);
select set_config('t.sfar', t_group(:HG, current_setting('t.o8')::uuid, 3, array[]::uuid[], interval '3 days')::text, false);

select expect_text('S1 seats', bestie_headsup_lines_run(current_setting('t.s1')::uuid) ->> 'seats_line',
  '2 of your 3 seats are claimed and 1 is not. The unclaimed seat goes back to the class at the cut-off.');
select expect_text('S1 price', bestie_headsup_lines_run(current_setting('t.s1')::uuid) ->> 'price_line',
  'With 2 students in the group, the price becomes ₱890 each, in place of ₱450.');
select expect_text('S1 money', bestie_headsup_lines_run(current_setting('t.s1')::uuid) ->> 'money_line',
  'That comes to ₱1,780 in all. You have paid ₱1,350, and all of it counts. That leaves ₱430 to pay.');
select expect_text('S1 subject words', bestie_headsup_lines_run(current_setting('t.s1')::uuid) ->> 'open_seats', '1 seat is');
-- The same group with studio credit on the host's account.
select t_give(:HA, 20000);
select expect_text('S1 with 200 credit', bestie_headsup_lines_run(current_setting('t.s1')::uuid) ->> 'money_line',
  'That comes to ₱1,780 in all. You have paid ₱1,350, and all of it counts. That leaves ₱430 to pay. ₱200 of your studio credit is used first, which leaves ₱230 to pay.');
update member_credits set amount_cents = 42000 where member_id = :HA;
select expect_text('S1 with 420 credit: at least 20 is still paid online', bestie_headsup_lines_run(current_setting('t.s1')::uuid) ->> 'money_line',
  'That comes to ₱1,780 in all. You have paid ₱1,350, and all of it counts. That leaves ₱430 to pay. ₱410 of your studio credit is used first, which leaves ₱20 to pay.');
update member_credits set amount_cents = 50000 where member_id = :HA;
select expect_text('S1 with 500 credit: it covers the difference', bestie_headsup_lines_run(current_setting('t.s1')::uuid) ->> 'money_line',
  'That comes to ₱1,780 in all. You have paid ₱1,350, and all of it counts. That leaves ₱430 to pay. Your ₱500 studio credit covers it, so there is nothing more to pay once you confirm it on your Bestie page.');
update member_credits set voided_at = now() where member_id = :HA;

select expect_text('S2 seats', bestie_headsup_lines_run(current_setting('t.s2')::uuid) ->> 'seats_line',
  '3 of your 4 seats are claimed and 1 is not. The unclaimed seat goes back to the class at the cut-off.');
select expect_text('S2 price', bestie_headsup_lines_run(current_setting('t.s2')::uuid) ->> 'price_line',
  'The price stays ₱450 each for the 3 of you.');
select expect_text('S2 money', bestie_headsup_lines_run(current_setting('t.s2')::uuid) ->> 'money_line',
  'That comes to ₱1,350 in all. You have paid ₱1,800, and all of it counts. ₱450 comes back to your account as studio credit.');
select expect_text('S3 seats', bestie_headsup_lines_run(current_setting('t.s3')::uuid) ->> 'seats_line',
  '1 of your 3 seats is claimed and 2 are not. The 2 unclaimed seats go back to the class at the cut-off.');
select expect_text('S3 price', bestie_headsup_lines_run(current_setting('t.s3')::uuid) ->> 'price_line',
  'With one student in the group, Bestie Pass does not apply, so that seat is the regular price, ₱1,050.');
select expect_text('S3 money', bestie_headsup_lines_run(current_setting('t.s3')::uuid) ->> 'money_line',
  'That comes to ₱1,050 in all. You have paid ₱1,350, and all of it counts. ₱300 comes back to your account as studio credit.');
select expect_text('S3 subject words', bestie_headsup_lines_run(current_setting('t.s3')::uuid) ->> 'open_seats', '2 seats are');
select expect_text('S4 money', bestie_headsup_lines_run(current_setting('t.s4')::uuid) ->> 'money_line',
  'That comes to ₱1,050 in all. You have paid ₱1,780, and all of it counts. ₱730 comes back to your account as studio credit.');
select expect_text('S5 price', bestie_headsup_lines_run(current_setting('t.s5')::uuid) ->> 'price_line',
  'With 2 students in the group, the price becomes ₱890 each, in place of ₱450.');
select expect_text('S5 money', bestie_headsup_lines_run(current_setting('t.s5')::uuid) ->> 'money_line',
  'That comes to ₱1,780 in all. You have paid ₱1,800, and all of it counts. ₱20 comes back to your account as studio credit.');

-- =============================================================================
-- A3. The page notice is the email's own lines.
-- =============================================================================
create or replace function t_notice(p_host uuid, p_gid uuid) returns jsonb language sql as $$
  select (select e -> 'headsup' from jsonb_array_elements(
            t_as(p_host, 'select bestie_group_money(''61510000-0000-0000-0000-000000000001'')::text')::jsonb) e
           where e ->> 'id' = p_gid::text);
$$;
select expect_text('the notice carries the three lines',
  (t_notice(:HA, current_setting('t.s1')::uuid) -> 'lines')::text,
  (select jsonb_build_array(l ->> 'seats_line', l ->> 'price_line', l ->> 'money_line')::text
     from bestie_headsup_lines_run(current_setting('t.s1')::uuid) l));
select expect_true('no notice when every seat is claimed',
  jsonb_typeof(t_notice(:HF, current_setting('t.sall')::uuid)) = 'null');
select expect_true('no notice before the moment',
  jsonb_typeof(t_notice(:HG, current_setting('t.sfar')::uuid)) = 'null');

-- =============================================================================
-- A4. The job: once, and only when it should.
-- =============================================================================
select expect_num('the sweep sends five heads-ups', (bestie_settle_sweep() ->> 'headsup')::bigint, 5);
select expect_num('S1 host got one', t_mail(:HA, 'bestie_headsup'), 1);
select expect_num('S2 host got one', t_mail(:HB, 'bestie_headsup'), 1);
select expect_num('S3 host got one', t_mail(:HC, 'bestie_headsup'), 1);
select expect_num('S4 host got one', t_mail(:HD, 'bestie_headsup'), 1);
select expect_num('S5 host got one', t_mail(:HE, 'bestie_headsup'), 1);
select expect_num('every seat claimed: none', t_mail(:HF, 'bestie_headsup'), 0);
select expect_true('but that group was looked at, once',
  (select headsup_at is not null and headsup_sent_at is null from bestie_groups where id = current_setting('t.sall')::uuid));
select expect_num('cancelled, and not yet at its moment: none', t_mail(:HG, 'bestie_headsup'), 0);
select expect_true('the group not yet at its moment was not looked at',
  (select headsup_at is null from bestie_groups where id = current_setting('t.sfar')::uuid));
select expect_true('the cancelled group was not looked at',
  (select headsup_at is null from bestie_groups where id = current_setting('t.scan')::uuid));
select expect_text('the email carries the same lines as the notice',
  (select jsonb_build_array(n.payload ->> 'seats_line', n.payload ->> 'price_line', n.payload ->> 'money_line')::text
     from notifications n where n.member_id = :HA and n.template_key = 'bestie_headsup'),
  (t_notice(:HA, current_setting('t.s1')::uuid) -> 'lines')::text);
select expect_text('and the group''s own share link',
  (select n.payload ->> 'share_url' from notifications n where n.member_id = :HA and n.template_key = 'bestie_headsup'),
  (select member_portal_url(:A, '/bestie/join/' || share_token) from bestie_groups where id = current_setting('t.s1')::uuid));
select expect_true('each host gets their own group''s link',
  (select count(distinct n.payload ->> 'share_url') = 5 from notifications n where n.template_key = 'bestie_headsup'));
select expect_true('and the link to the Bestie page',
  (select n.payload ->> 'bestie_url' = member_portal_url(:A, '/bestie') from notifications n
    where n.member_id = :HA and n.template_key = 'bestie_headsup'));
select expect_text('the cut-off day and time are in it',
  (select n.payload ->> 'cutoff_when' from notifications n where n.member_id = :HA and n.template_key = 'bestie_headsup'),
  (select bestie_when_run(c.cutoff_at, :A) from bestie_cutoff_run(current_setting('t.s1')::uuid) c));
select expect_num('a second sweep sends none', (bestie_settle_sweep() ->> 'headsup')::bigint, 0);
select expect_num('still one for S1', t_mail(:HA, 'bestie_headsup'), 1);

-- A bestie claims after the email: the notice follows, the email is not repeated.
select t_as(:B2, format('select bestie_claim(%L)::text', (select share_token from bestie_groups where id = current_setting('t.s5')::uuid))) as _;
select expect_text('the notice updates as a bestie claims',
  t_notice(:HE, current_setting('t.s5')::uuid) -> 'lines' ->> 1, 'The price stays ₱450 each for the 3 of you.');
-- A seat frees up in the all-claimed group after its one look: still no email.
select expect_num('one look only', (bestie_settle_sweep() ->> 'headsup')::bigint, 0);
select expect_num('S5 still has one email', t_mail(:HE, 'bestie_headsup'), 1);

-- A group that first meets the job after its cut-off is settled, never told.
select set_config('t.o9', t_class(19, 24)::text, false);
select set_config('t.spast', t_group(:HG, current_setting('t.o9')::uuid, 3, array[]::uuid[], interval '3 days')::text, false);

-- =============================================================================
-- A5. The figures are the settle's own.
-- =============================================================================
create temp table t_prev as
select g.id, bestie_preview_run(g.id) as p from bestie_groups g
 where g.id in (current_setting('t.s1')::uuid, current_setting('t.s2')::uuid, current_setting('t.s3')::uuid,
                current_setting('t.s4')::uuid, current_setting('t.s5')::uuid, current_setting('t.spast')::uuid);
update studio_settings set flex_deadline_hours = 30 where studio_id = :A;
select expect_num('the sweep settles them and sends no heads-up past the cut-off',
  (bestie_settle_sweep() ->> 'headsup')::bigint, 0);
update studio_settings set flex_deadline_hours = 12 where studio_id = :A;
select expect_num('the six groups are settled',
  (select count(*) from bestie_groups g join t_prev t on t.id = g.id where g.settled_at is not null), 6);
select expect_num('each settled price is the one the heads-up gave',
  (select count(*) from bestie_groups g join t_prev t on t.id = g.id
    where g.settled_cents = (t.p ->> 'settled_cents')::int), 6);
select expect_num('each credit back is the one the heads-up gave',
  (select count(*) from bestie_groups g join t_prev t on t.id = g.id
    where g.credited_cents = (t.p ->> 'credit_back_cents')::int), 6);
select expect_num('each amount left to pay is the one the heads-up gave',
  (select count(*) from bestie_groups g join t_prev t on t.id = g.id
    where g.owed_cents = (t.p ->> 'owed_cents')::int), 6);
select expect_text('S1 in pesos', t_row(current_setting('t.s1')::uuid), '1350 / 1780 / 0 / 430');
select expect_text('S2 in pesos', t_row(current_setting('t.s2')::uuid), '1800 / 1350 / 450 / 0');
select expect_text('S3 in pesos', t_row(current_setting('t.s3')::uuid), '1350 / 1050 / 300 / 0');
select expect_text('S4 in pesos', t_row(current_setting('t.s4')::uuid), '1780 / 1050 / 730 / 0');
select expect_text('S5 in pesos, after the late claim', t_row(current_setting('t.s5')::uuid), '1800 / 1350 / 450 / 0');
select expect_num('the group past its cut-off was never told', t_mail(:HG, 'bestie_headsup'), 0);
select expect_true('no notice once settled', jsonb_typeof(t_notice(:HA, current_setting('t.s1')::uuid)) = 'null');
select expect_text('with no credit the pay the difference email has no credit sentence',
  (select n.payload ->> 'credit_note_text' from notifications n where n.member_id = :HA and n.template_key = 'bestie_pay_difference'), '');

-- =============================================================================
-- B1. Checkout with no credit is what it was.
-- =============================================================================
select set_config('t.c0', t_class(21, 24)::text, false);
select set_config('t.b0', t_begin(:K1, current_setting('t.c0')::uuid, 3)::text, false);
select expect_num('no credit: the full price goes to Xendit', (current_setting('t.b0')::jsonb ->> 'amount_cents')::bigint, 135000);
select expect_num('no credit applied', (current_setting('t.b0')::jsonb ->> 'credit_applied_cents')::bigint, 0);
select expect_text('the group waits for the payment',
  (select status from bestie_groups where id = (current_setting('t.b0')::jsonb ->> 'group_id')::uuid), 'pending');
select expect_text('the payment lands', t_pay((current_setting('t.b0')::jsonb ->> 'purchase_id')::uuid), 'activated');
select expect_text('the paid email has no credit sentence',
  (select n.payload ->> 'free_note_text' from notifications n where n.member_id = :K1 and n.template_key = 'bestie_host_paid'), '');
select expect_text('the payment row is as before',
  (select amount_cents || '/' || coalesce(credit_applied_cents, 0) || '/' || coalesce(source, '-') from payments
    where bestie_group_id = (current_setting('t.b0')::jsonb ->> 'group_id')::uuid), '135000/0/-');
select expect_num('no credit used on the group',
  (select credit_used_cents from bestie_groups where id = (current_setting('t.b0')::jsonb ->> 'group_id')::uuid), 0);

-- =============================================================================
-- B2. Credit covers the whole group: no Xendit, same seats, link and email.
-- =============================================================================
select t_give(:K2, 150000);
select set_config('t.c1', t_class(22, 24)::text, false);
select set_config('t.b1', t_begin(:K2, current_setting('t.c1')::uuid, 3)::text, false);
select expect_num('nothing goes to Xendit', (current_setting('t.b1')::jsonb ->> 'amount_cents')::bigint, 0);
select expect_num('the whole price is credit', (current_setting('t.b1')::jsonb ->> 'credit_applied_cents')::bigint, 135000);
select expect_text('the group is paid at once',
  (select status from bestie_groups where id = (current_setting('t.b1')::jsonb ->> 'group_id')::uuid), 'paid');
select expect_true('it has its share link',
  (select share_token is not null from bestie_groups where id = (current_setting('t.b1')::jsonb ->> 'group_id')::uuid));
select expect_num('the host is booked',
  (select count(*) from bookings where occurrence_id = current_setting('t.c1')::uuid and member_id = :K2 and status = 'booked'), 1);
select expect_num('two seats are held with no name',
  (select count(*) from bestie_seats where group_id = (current_setting('t.b1')::jsonb ->> 'group_id')::uuid and booking_id is null), 2);
select expect_num('the held seats lower the spaces left', bestie_seats_held_run(current_setting('t.c1')::uuid), 2);
select expect_num('the paid email goes', t_mail(:K2, 'bestie_host_paid'), 1);
select expect_text('and says how it was paid',
  (select n.payload ->> 'free_note_text' from notifications n where n.member_id = :K2 and n.template_key = 'bestie_host_paid'),
  E'\n\nThis was paid in full with your studio credit.');
select expect_text('the payment is a credit payment, not new money',
  (select amount_cents || '/' || credit_applied_cents || '/' || source || '/' || provider from payments
    where bestie_group_id = (current_setting('t.b1')::jsonb ->> 'group_id')::uuid), '135000/135000/credit/manual');
select expect_num('the credit was taken once', t_avail(:K2), 15000);
select expect_num('the group records the credit used',
  (select credit_used_cents from bestie_groups where id = (current_setting('t.b1')::jsonb ->> 'group_id')::uuid), 135000);
select expect_text('the purchase is complete',
  (select status from xendit_purchases where id = (current_setting('t.b1')::jsonb ->> 'purchase_id')::uuid), 'succeeded');
-- A bestie claims exactly as before.
select expect_text('a bestie claims a seat from the link',
  t_as(:B1, format('select bestie_claim(%L)::text',
    (select share_token from bestie_groups where id = (current_setting('t.b1')::jsonb ->> 'group_id')::uuid)))::jsonb ->> 'ok', 'true');
-- Cancel returns the full value as credit.
select t_as(:K2, format('select bestie_cancel_group(%L)::text', current_setting('t.b1')::jsonb ->> 'group_id')) as _;
select expect_num('cancel returns the full value as studio credit', t_avail(:K2), 150000);
select expect_num('nothing was refunded as money',
  (select coalesce(sum(refunded_cents), 0) from payments where studio_id = :A), 0);

-- =============================================================================
-- B3. Part credit: the rest through Xendit, at least 20.
-- =============================================================================
select t_give(:K3, 50000);
select set_config('t.c2', t_class(23, 24)::text, false);
select set_config('t.b2', t_begin(:K3, current_setting('t.c2')::uuid, 3)::text, false);
select expect_num('500 credit on 1,350: 850 to pay', (current_setting('t.b2')::jsonb ->> 'amount_cents')::bigint, 85000);
select expect_num('500 applied', (current_setting('t.b2')::jsonb ->> 'credit_applied_cents')::bigint, 50000);
select expect_num('the checkout is for 850',
  (select amount_cents from xendit_purchases where id = (current_setting('t.b2')::jsonb ->> 'purchase_id')::uuid), 85000);
select expect_num('nothing is taken until the payment succeeds', t_avail(:K3), 50000);
-- It does not go through.
select xendit_fail_purchase_internal((current_setting('t.b2')::jsonb ->> 'purchase_id')::uuid, 'failed', 'declined') as _;
select expect_text('the hold is released',
  (select status from bestie_groups where id = (current_setting('t.b2')::jsonb ->> 'group_id')::uuid), 'failed');
select expect_num('and the credit is still there', t_avail(:K3), 50000);
-- Started again and left: the older checkout is abandoned, the credit untouched.
select set_config('t.b2b', t_begin(:K3, current_setting('t.c2')::uuid, 3)::text, false);
select set_config('t.b2c', t_begin(:K3, current_setting('t.c2')::uuid, 3)::text, false);
select expect_text('the older checkout is abandoned',
  (select status from bestie_groups where id = (current_setting('t.b2b')::jsonb ->> 'group_id')::uuid), 'abandoned');
select expect_num('an abandoned checkout took no credit', t_avail(:K3), 50000);
-- Paid.
select expect_text('the payment lands', t_pay((current_setting('t.b2c')::jsonb ->> 'purchase_id')::uuid), 'activated');
select expect_text('the payment row is the new money, with the credit beside it',
  (select amount_cents || '/' || credit_applied_cents || '/' || coalesce(source, '-') from payments
    where bestie_group_id = (current_setting('t.b2c')::jsonb ->> 'group_id')::uuid), '85000/50000/-');
select expect_num('the credit is used', t_avail(:K3), 0);
select expect_num('the group counts the whole price as paid',
  (select amount_cents from bestie_groups where id = (current_setting('t.b2c')::jsonb ->> 'group_id')::uuid), 135000);
select expect_num('and 500 of it as credit',
  (select credit_used_cents from bestie_groups where id = (current_setting('t.b2c')::jsonb ->> 'group_id')::uuid), 50000);
select expect_text('the paid email says so',
  (select n.payload ->> 'free_note_text' from notifications n where n.member_id = :K3 and n.template_key = 'bestie_host_paid'),
  E'\n\n₱500 of this came from your studio credit and ₱850 was paid online.');
select expect_text('the amount on the email is the whole group price, as before',
  (select n.payload ->> 'amount' from notifications n where n.member_id = :K3 and n.template_key = 'bestie_host_paid'), '₱1,350');
-- Cancel: the full value, whatever paid for it.
select t_as(:K3, format('select bestie_cancel_group(%L)::text', current_setting('t.b2c')::jsonb ->> 'group_id')) as _;
select expect_num('cancel returns 1,350 as credit, not 850', t_avail(:K3), 135000);

-- The floor: credit just short of the price still leaves 20 for Xendit.
select t_give(:K4, 134000);
select set_config('t.c3', t_class(24, 24)::text, false);
select set_config('t.b3', t_begin(:K4, current_setting('t.c3')::uuid, 3)::text, false);
select expect_num('1,340 credit on 1,350: 20 to pay', (current_setting('t.b3')::jsonb ->> 'amount_cents')::bigint, 2000);
select expect_num('1,330 applied', (current_setting('t.b3')::jsonb ->> 'credit_applied_cents')::bigint, 133000);
select expect_text('the split rule: all, part, floor, none',
  (select string_agg(applied || ':' || due, ' ' order by ord) from (values
     (1, 150000, 135000), (2, 135000, 135000), (3, 50000, 135000), (4, 134000, 135000),
     (5, 0, 135000), (6, 1000, 1500), (7, null, 135000), (8, 5000, 0)) v(ord, a, amt),
     lateral bestie_credit_split_run(v.a, v.amt)),
  '135000:0 135000:0 50000:85000 133000:2000 0:135000 0:1500 0:135000 0:0');

-- =============================================================================
-- B4. Pay the difference: none, part and all of it from credit.
-- =============================================================================
-- No credit: as before.
select set_config('t.d0c', t_class(31, 24)::text, false);
select set_config('t.d0', t_group(:K5, current_setting('t.d0c')::uuid, 3, array[:B1]::uuid[], interval '3 days')::text, false);
select expect_text('settled', t_settle(current_setting('t.d0')::uuid), 'settled');
select expect_text('430 is owed', t_row(current_setting('t.d0')::uuid), '1350 / 1780 / 0 / 430');
select set_config('t.t0', t_topup(:K5, current_setting('t.d0')::uuid)::text, false);
select expect_text('no credit: 430 to Xendit',
  (current_setting('t.t0')::jsonb ->> 'amount_cents') || '/' || (current_setting('t.t0')::jsonb ->> 'credit_applied_cents'), '43000/0');
select expect_text('paid', t_pay((current_setting('t.t0')::jsonb ->> 'purchase_id')::uuid), 'activated');
select expect_text('nothing is owed', t_row(current_setting('t.d0')::uuid), '1350 / 1780 / 0 / 0');
select expect_num('one thank you email', t_mail(:K5, 'bestie_difference_paid'), 1);
select expect_text('with the words it had before',
  (select n.payload ->> 'amount' from notifications n where n.member_id = :K5 and n.template_key = 'bestie_difference_paid'), '₱430');
select expect_text('paying again changes nothing', t_pay((current_setting('t.t0')::jsonb ->> 'purchase_id')::uuid), 'already_succeeded');
select expect_num('still one email', t_mail(:K5, 'bestie_difference_paid'), 1);

-- Part credit.
select set_config('t.d1c', t_class(32, 24)::text, false);
select set_config('t.d1', t_group(:K6, current_setting('t.d1c')::uuid, 3, array[:B1]::uuid[], interval '3 days')::text, false);
select t_give(:K6, 20000);
select expect_text('settled', t_settle(current_setting('t.d1')::uuid), 'settled');
select expect_text('the pay the difference email says what the credit does',
  (select n.payload ->> 'credit_note_text' from notifications n where n.member_id = :K6 and n.template_key = 'bestie_pay_difference'),
  E'\n\nYou have ₱200 studio credit. ₱200 of it is used first when you pay, which leaves ₱230.');
select expect_text('the page shows the credit and what is left before paying',
  (select (e ->> 'owed_cents') || '/' || (e ->> 'pay_credit_cents') || '/' || (e ->> 'pay_due_cents')
     from jsonb_array_elements(t_as(:K6, format('select bestie_group_money(%L)::text', :A))::jsonb) e
    where e ->> 'id' = current_setting('t.d1')), '43000/20000/23000');
select set_config('t.t1', t_topup(:K6, current_setting('t.d1')::uuid)::text, false);
select expect_text('200 credit on 430: 230 to Xendit',
  (current_setting('t.t1')::jsonb ->> 'amount_cents') || '/' || (current_setting('t.t1')::jsonb ->> 'credit_applied_cents'), '23000/20000');
select expect_num('the desk still sees the full amount until the credit is really used',
  (select owed_cents from bestie_groups where id = current_setting('t.d1')::uuid), 43000);
select expect_num('and the credit is still there', t_avail(:K6), 20000);
select expect_text('paid', t_pay((current_setting('t.t1')::jsonb ->> 'purchase_id')::uuid), 'activated');
select expect_text('nothing is owed', t_row(current_setting('t.d1')::uuid), '1350 / 1780 / 0 / 0');
select expect_num('the credit is used', t_avail(:K6), 0);
select expect_text('the group counts 430 more as paid, 200 of it credit',
  (select extra_paid_cents || '/' || credit_used_cents from bestie_groups where id = current_setting('t.d1')::uuid), '43000/20000');
select expect_text('the payment row is the 230 of new money, with the credit beside it',
  (select amount_cents || '/' || credit_applied_cents || '/' || coalesce(source, '-') from payments
    where bestie_group_id = current_setting('t.d1')::uuid and id <> (select payment_id from bestie_groups where id = current_setting('t.d1')::uuid)),
  '23000/20000/-');
select expect_text('the thank you email says how it was paid',
  (select n.payload ->> 'amount' from notifications n where n.member_id = :K6 and n.template_key = 'bestie_difference_paid'),
  '₱430 (₱200 from your studio credit and ₱230 paid online)');

-- All of it from credit: no Xendit.
select set_config('t.d2c', t_class(33, 24)::text, false);
select set_config('t.d2', t_group(:K7, current_setting('t.d2c')::uuid, 3, array[:B1]::uuid[], interval '3 days')::text, false);
select t_give(:K7, 50000);
select expect_text('settled', t_settle(current_setting('t.d2')::uuid), 'settled');
select expect_text('the email says the credit covers it',
  (select n.payload ->> 'credit_note_text' from notifications n where n.member_id = :K7 and n.template_key = 'bestie_pay_difference'),
  E'\n\nYou have ₱500 studio credit, and it covers this. Open the link and confirm, and there is nothing more to pay.');
select expect_num('still owed until the host confirms',
  (select owed_cents from bestie_groups where id = current_setting('t.d2')::uuid), 43000);
select set_config('t.t2', t_topup(:K7, current_setting('t.d2')::uuid)::text, false);
select expect_text('nothing to Xendit',
  (current_setting('t.t2')::jsonb ->> 'amount_cents') || '/' || (current_setting('t.t2')::jsonb ->> 'credit_applied_cents'), '0/43000');
select expect_text('it is settled at once', t_row(current_setting('t.d2')::uuid), '1350 / 1780 / 0 / 0');
select expect_num('70 credit is left', t_avail(:K7), 7000);
select expect_text('a credit payment, not new money',
  (select amount_cents || '/' || credit_applied_cents || '/' || source from payments
    where bestie_group_id = current_setting('t.d2')::uuid and id <> (select payment_id from bestie_groups where id = current_setting('t.d2')::uuid)),
  '43000/43000/credit');
select expect_text('the group counts it once',
  (select extra_paid_cents || '/' || credit_used_cents from bestie_groups where id = current_setting('t.d2')::uuid), '43000/43000');
select expect_text('the thank you email says it came from credit',
  (select n.payload ->> 'amount' from notifications n where n.member_id = :K7 and n.template_key = 'bestie_difference_paid'),
  '₱430 from your studio credit');
select expect_text('nothing more can be paid',
  t_as(:K7, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.d2'))), 'ERR PT409');

-- Credit returned for a released seat, used on the same group's difference.
select set_config('t.d3c', t_class(34, 24)::text, false);
select set_config('t.d3', t_group(:HD, current_setting('t.d3c')::uuid, 4, array[:B1,:B2]::uuid[], interval '3 days')::text, false);
select set_config('t.hd_before', t_avail(:HD)::text, false);
select expect_text('settled', t_settle(current_setting('t.d3')::uuid), 'settled');
select expect_text('4 paid, 3 claimed: 450 back', t_row(current_setting('t.d3')::uuid), '1800 / 1350 / 450 / 0');
select expect_num('450 more credit on the account', t_avail(:HD) - current_setting('t.hd_before')::bigint, 45000);
-- Leave the host with exactly that 450.
update member_credits set voided_at = now() where member_id = :HD and reason <> 'bestie_settled';
update member_credits set voided_at = now() where member_id = :HD and reason = 'bestie_settled'
   and payment_id is distinct from (select payment_id from bestie_groups where id = current_setting('t.d3')::uuid);
select expect_num('the host holds exactly the 450', t_avail(:HD), 45000);
select t_as(:UDESK, format('select bestie_door_check(%L, false)::text',
  (select b.id from bookings b where b.occurrence_id = current_setting('t.d3c')::uuid and b.member_id = :B2))) as _;
select expect_text('an ID is not accepted at the desk: 1,480 is owed', t_row(current_setting('t.d3')::uuid), '1800 / 2830 / 450 / 1480');
select set_config('t.t3', t_topup(:HD, current_setting('t.d3')::uuid)::text, false);
select expect_text('the returned 450 is used first: 1,030 to Xendit',
  (current_setting('t.t3')::jsonb ->> 'amount_cents') || '/' || (current_setting('t.t3')::jsonb ->> 'credit_applied_cents'), '103000/45000');
select expect_text('paid', t_pay((current_setting('t.t3')::jsonb ->> 'purchase_id')::uuid), 'activated');
select expect_text('nothing is owed', t_row(current_setting('t.d3')::uuid), '1800 / 2830 / 450 / 0');
select expect_num('and the credit is used', t_avail(:HD), 0);

-- =============================================================================
-- B5. Sales counts new money once. The money check stays quiet.
-- =============================================================================
select expect_num('income on the card is the new money, less credit given back beyond credit used',
  t_stat('income_cents'),
  (select sum(g.amount_cents + g.extra_paid_cents - g.credit_used_cents
              - greatest(g.credited_cents - g.credit_used_cents, 0))
     from bestie_groups g where g.studio_id = :A and g.status in ('paid', 'cancelled') and g.paid_at is not null));
select expect_num('credit used is its own figure', t_stat('credit_used_cents'),
  (select sum(credit_used_cents) from bestie_groups where studio_id = :A and status in ('paid', 'cancelled')));
select expect_num('which is the credit on the payment rows',
  t_stat('credit_used_cents'), (select sum(credit_applied_cents) from payments where studio_id = :A and kind = 'bestie'));
select expect_num('new money on the groups is the payment rows that are not credit',
  (select sum(g.amount_cents + g.extra_paid_cents - g.credit_used_cents) from bestie_groups g
    where g.studio_id = :A and g.status in ('paid', 'cancelled') and g.paid_at is not null),
  (select sum(amount_cents) from payments where studio_id = :A and kind = 'bestie' and coalesce(source, '') <> 'credit'));
-- One group at a time: paid wholly with credit, then cancelled, adds nothing to income.
select set_config('t.inc', t_stat('income_cents')::text, false);
select set_config('t.used', t_stat('credit_used_cents')::text, false);
select set_config('t.c9', t_class(41, 24)::text, false);
select set_config('t.b9', t_begin(:K2, current_setting('t.c9')::uuid, 3)::text, false);
select expect_num('a group paid with credit adds no income', t_stat('income_cents') - current_setting('t.inc')::bigint, 0);
select expect_num('and 1,350 to credit used', t_stat('credit_used_cents') - current_setting('t.used')::bigint, 135000);
select t_as(:K2, format('select bestie_cancel_group(%L)::text', current_setting('t.b9')::jsonb ->> 'group_id')) as _;
select expect_num('cancelled, it is still no income, never a minus', t_stat('income_cents') - current_setting('t.inc')::bigint, 0);
select expect_true('the money check finds nothing attached to nothing',
  not (daily_money_check(:A)::text like '%bestie%') and not (daily_money_check(:A)::text like '%attached to nothing%'));
select expect_num('no payment in this suite was refunded as money',
  (select coalesce(sum(refunded_cents), 0) from payments where studio_id = :A), 0);

-- =============================================================================
-- Both: who may call what, the job, the emails, anon.
-- =============================================================================
select expect_text('only the host starts a payment for the difference',
  t_as(:B1, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.d0'))), 'ERR PT403');
select expect_text('a stranger cannot',
  t_as(:UNOBODY, format('select purchase_id::text from bestie_topup_begin(%L)', current_setting('t.d0'))), 'ERR PT403');
select expect_text('another studio''s member cannot begin here',
  t_as(:OTH, format('select purchase_id::text from bestie_begin(%L, %L, 3)', :A, current_setting('t.c0'))), 'ERR PT403');
select expect_text('a signed-in person cannot run the heads-up',
  t_as(:HA, format('select bestie_headsup_send_run(%L)', current_setting('t.s1'))), 'ERR 42501');
select expect_text('nor read the preview of a group',
  t_as(:B1, format('select bestie_preview_run(%L)::text', current_setting('t.s1'))), 'ERR 42501');
select expect_text('nor mark a purchase as done',
  t_as(:HA, format('select bestie_purchase_done_run(%L)', current_setting('t.b0')::jsonb ->> 'purchase_id')), 'ERR 42501');
select expect_num('signed-in people reach none of the new functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('bestie_credit_split_run','bestie_paid_credit_words_run','bestie_credit_note_run',
                       'bestie_purchase_done_run','tg_bestie_purchase_done','bestie_headsup_at_run','bestie_preview_run',
                       'bestie_headsup_lines_run','bestie_headsup_notice_run','bestie_headsup_send_run')
     and has_function_privilege('authenticated', p.oid, 'execute')), 0);
select expect_num('signed-in people still reach fourteen Bestie functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like 'bestie%' and has_function_privilege('authenticated', p.oid, 'execute')), 14);
select expect_num('the 5-minute job is the same job with the same command',
  (select count(*) from cron.job where jobname = 'studiior-every-5-min'
     and command = 'select run_cron_group(array[''sweep_waitlist'',''sweep_cover_escalations'',''bestie_settle_sweep''])'), 1);
select expect_num('no new job was added', (select count(*) from cron.job where command like '%bestie%'), 1);
select expect_num('the heads-up email exists', (select count(*) from notification_templates where key = 'bestie_headsup'), 1);
select expect_true('its subject starts with the first name',
  (select subject like '{first_name}, %' from notification_templates where key = 'bestie_headsup'));
select expect_num('no Bestie email has an em dash',
  (select count(*) from notification_templates where key like 'bestie%'
     and (text_body like '%' || chr(8212) || '%' or subject like '%' || chr(8212) || '%' or html_body like '%' || chr(8212) || '%')), 0);
select expect_num('the two pay the difference emails carry the credit sentence place, once',
  (select count(*) from notification_templates where key in ('bestie_pay_difference','bestie_pay_difference_reminder')
     and (length(text_body) - length(replace(text_body, '{credit_note_text}', ''))) = length('{credit_note_text}')
     and (length(html_body) - length(replace(html_body, '{credit_note_html}', ''))) = length('{credit_note_html}')), 2);
select expect_num('the purchase trigger is for Bestie Pass purchases only',
  (select count(*) from pg_trigger where tgrelid = 'xendit_purchases'::regclass and tgname = 'xendit_purchases_bestie_done'
     and pg_get_triggerdef(oid) like '%bestie_group_id IS NOT NULL%'), 1);
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'bestie_credit_headsup_test: all checks passed'; end $$;
