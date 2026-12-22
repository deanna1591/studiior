-- =============================================================================
-- Decision 151, build 4: the Sales card and the flyer tag. UUID space: e151.
--
-- Covers the card hidden until Bestie Pass is first turned on and kept after;
-- the page's "not on" answer when off, before the first day and after the last;
-- the flyer tag saved once per member; every card figure in exact pesos; the
-- 60 day return rule on both sides of day 60; the period; who may call what;
-- anon stays SIXTEEN.
-- =============================================================================
\set A   '''e1510000-0000-0000-0000-000000000001'''
\set B   '''e1510000-0000-0000-0000-000000000002'''
\set CT  '''e1510000-0000-0000-0000-0000000000c1'''
\set LOC '''e1510000-0000-0000-0000-00000000000c'''
\set RM  '''e1510000-0000-0000-0000-000000000b01'''
\set H   '''e1510000-0000-0000-0000-00000000a001'''
\set B1  '''e1510000-0000-0000-0000-00000000a002'''
\set B2  '''e1510000-0000-0000-0000-00000000a003'''
\set B3  '''e1510000-0000-0000-0000-00000000a004'''
\set B4  '''e1510000-0000-0000-0000-00000000a005'''
\set B5  '''e1510000-0000-0000-0000-00000000a006'''
\set F1  '''e1510000-0000-0000-0000-00000000a007'''
\set N1  '''e1510000-0000-0000-0000-00000000a008'''
\set OTH '''e1510000-0000-0000-0000-00000000a009'''
\set W1  '''e1510000-0000-0000-0000-00000000a00a'''
\set UOWNER  '''e1510000-0000-0000-0000-0000000000a1'''
\set UDESK   '''e1510000-0000-0000-0000-0000000000a2'''
\set UCOACH  '''e1510000-0000-0000-0000-0000000000a3'''
\set UNOBODY '''e1510000-0000-0000-0000-00000000a0ff'''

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
declare v uuid := ('e1510000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid;
        v_room uuid := ('e1510000-0000-0000-0000-0000000d' || lpad(p_n::text, 4, '0'))::uuid;
begin
  -- Its own room, so the classes here never overlap in one room.
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, 'e1510000-0000-0000-0000-000000000001', 'e1510000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, name, starts_at, ends_at, capacity, booked_count, status)
  values (v, 'e1510000-0000-0000-0000-000000000001', 'e1510000-0000-0000-0000-0000000000c1',
          'e1510000-0000-0000-0000-00000000000c', v_room, 'Reformer',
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
                           'e1510000-0000-0000-0000-000000000001', p_occ, p_size));
  if r like 'ERR%' then raise exception 'begin refused: %', r; end if;
  v_pid := r::uuid;
  if xendit_activate_success_internal(v_pid, 'py-e151-' || v_pid::text) <> 'activated' then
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

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UDESK), (:UCOACH), ('e1510000-0000-0000-0000-0000000000b1'),
  (:H), (:B1), (:B2), (:B3), (:B4), (:B5), (:F1), (:N1), (:OTH), (:UNOBODY);
insert into profiles (id, email) values
  (:UOWNER,'e151-owner@example.com'), (:UDESK,'e151-desk@example.com'), (:UCOACH,'e151-coach@example.com'),
  ('e1510000-0000-0000-0000-0000000000b1','e151-ownerb@example.com'),
  (:H,'e151-h@example.com'), (:B1,'e151-b1@example.com'), (:B2,'e151-b2@example.com'),
  (:B3,'e151-b3@example.com'), (:B4,'e151-b4@example.com'), (:B5,'e151-b5@example.com'),
  (:F1,'e151-f1@example.com'), (:N1,'e151-n1@example.com'), (:OTH,'e151-oth@example.com'),
  (:UNOBODY,'e151-nobody@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Sales Studio','e151-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','e151-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_peak_allowed,
                             checkin_window_enforced, booking_window_days) values
  (:A, true, true, true, false, 60), (:B, true, false, true, false, 60);
insert into waiver_versions (studio_id, format, body, content_hash) values (:A, 'text', 'Waiver', 'e151hash');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('e1510000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'e151-owner@example.com','owner','active'),
  ('e1510000-0000-0000-0000-0000000aa0a2',:A,:UDESK,'e151-desk@example.com','front_desk','active'),
  ('e1510000-0000-0000-0000-0000000aa0a3',:A,:UCOACH,'e151-coach@example.com','instructor','active'),
  ('e1510000-0000-0000-0000-0000000aa0b1',:B,'e1510000-0000-0000-0000-0000000000b1','e151-ownerb@example.com','owner','active');
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  (:A,'xendit','v1.opaque-secret','v1.opaque-token',
   encode(extensions.digest('goodtoken','sha256'),'hex'), 'tok0', true, :UOWNER);
-- Members use their user id as their member id here, to keep the cases short.
insert into members (id, studio_id, first_name, last_name, email, status, user_id, waiver_signed_at) values
  (:H ,:A,'Hana','Host','e151-h@example.com','active',:H, now()),
  (:B1,:A,'Bea','Uno','e151-b1@example.com','active',:B1, now()),
  (:B2,:A,'Cora','Dos','e151-b2@example.com','active',:B2, now()),
  (:B3,:A,'Dani','Tres','e151-b3@example.com','active',:B3, now()),
  (:B4,:A,'Elle','Kuatro','e151-b4@example.com','active',:B4, now()),
  (:B5,:A,'Fia','Singko','e151-b5@example.com','active',:B5, now()),
  (:F1,:A,'Gia','First','e151-f1@example.com','active',:F1, now()),
  (:N1,:A,'Nia','Noshow','e151-n1@example.com','active',:N1, now()),
  (:W1,:A,'Wen','Waits','e151-w1@example.com','active', null, now()),
  (:OTH,:B,'Olli','Other','e151-oth@example.com','active',:OTH, now());
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values (:RM,:A,:LOC,'Studio A',20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT,:A,'Reformer',50,8);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status) values
  ('e1510000-0000-0000-0000-0000000000d1',:A,'Single Drop-in','drop_in',105000,'PHP',1,'public','active');

update studio_settings
   set bestie_price_pair_cents = 89000, bestie_price_group_cents = 45000,
       bestie_verify_until = date '2027-07-31',
       flex_deadline_mode = 'hours_before', flex_deadline_hours = 12
 where studio_id = :A;

-- =============================================================================
-- 1. Never turned on: no card, and the page says "not on".
-- =============================================================================
select expect_text('never turned on: the card is not shown',
  t_as(:UOWNER, format('select bestie_sales_stats(%L)::text', :A)), '{"shown": false}');
select expect_text('off: a signed-in member is told it is not on, with no error',
  t_as(:H, format('select bestie_offer(%L)::text', :A)), '{"on": false}');

update studio_settings set bestie_enabled = true, bestie_starts_on = studio_today(:A) + 1 where studio_id = :A;
select expect_text('before its first day: not on',
  t_as(:H, format('select bestie_offer(%L)::text', :A)), '{"on": false}');
update studio_settings set bestie_starts_on = null, bestie_ends_on = studio_today(:A) - 1 where studio_id = :A;
select expect_text('after its last day: not on',
  t_as(:H, format('select bestie_offer(%L)::text', :A)), '{"on": false}');
update studio_settings set bestie_ends_on = null where studio_id = :A;
select expect_text('inside its dates: on',
  (t_as(:H, format('select bestie_offer(%L)::text', :A))::jsonb ->> 'on'), 'true');

select set_config('t.first', (select bestie_first_enabled_at::text from studio_settings where studio_id = :A), false);
select expect_true('turning it on stamps the first time', current_setting('t.first') <> '');
update studio_settings set bestie_enabled = false where studio_id = :A;
select expect_text('turned off again: the card stays',
  (t_as(:UOWNER, format('select bestie_sales_stats(%L)::text', :A))::jsonb ->> 'shown'), 'true');
update studio_settings set bestie_enabled = true where studio_id = :A;
select expect_text('turning it on a second time keeps the first stamp',
  (select bestie_first_enabled_at::text from studio_settings where studio_id = :A), current_setting('t.first'));
select expect_true('the other studio has no stamp',
  (select bestie_first_enabled_at is null from studio_settings where studio_id = :B));

-- =============================================================================
-- 2. The flyer tag.
-- =============================================================================
update members set created_at = now() - interval '3 days' where id = :B5;
select expect_text('a member notes the flyer', t_as(:H, format('select bestie_note_source(%L, ''flyer'')::text', :A)), 'true');
select expect_text('a second scan is fine', t_as(:H, format('select bestie_note_source(%L, ''flyer'')::text', :A)), 'true');
select expect_num('and is saved once', (select count(*) from bestie_sources where member_id = :H), 1);
select expect_true('an account made today counts as a flyer sign-up',
  (select is_new from bestie_sources where member_id = :H));
select expect_text('any other word is not saved', t_as(:B1, format('select bestie_note_source(%L, ''insta'')::text', :A)), 'false');
select expect_text('a stranger to the studio saves nothing', t_as(:UNOBODY, format('select bestie_note_source(%L, ''flyer'')::text', :A)), 'false');
select expect_text('a member of another studio saves nothing here', t_as(:OTH, format('select bestie_note_source(%L, ''flyer'')::text', :A)), 'false');
select expect_num('so only one row exists', (select count(*) from bestie_sources), 1);
select expect_text('a member cannot read the tags', t_as(:H, 'select count(*)::text from bestie_sources'), '0');
select expect_text('or write one directly',
  t_as(:B1, format('insert into bestie_sources (studio_id, member_id, tag) values (%L, %L, ''flyer'') returning tag', :A, :B1)), 'ERR 42501');
select expect_text('front desk reads them', t_as(:UDESK, 'select count(*)::text from bestie_sources'), '1');

-- =============================================================================
-- 3. Four groups, then the card.
-- =============================================================================
-- G1: Hana (from the flyer) pays for 3, all 3 claim.                1350 / 1350 / 0 / 0
select set_config('t.o1', t_class(1, 6)::text, false);
select set_config('t.g1', t_group(:H, current_setting('t.o1')::uuid, 3, array[:B1, :B2]::uuid[], interval '20 hours')::text, false);
-- G2: Dani pays for 3, only Elle claims.                            1350 / 1780 / 0 / 430
select set_config('t.o2', t_class(2, 6)::text, false);
select set_config('t.g2', t_group(:B3, current_setting('t.o2')::uuid, 3, array[:B4]::uuid[], interval '20 hours')::text, false);
-- G3: Fia pays for 2, nobody claims.                                1780 / 1050 / 730 / 0
select set_config('t.o3', t_class(3, 6)::text, false);
select set_config('t.g3', t_group(:B5, current_setting('t.o3')::uuid, 2, array[]::uuid[], interval '20 hours')::text, false);
-- G4: Nia pays for 2 on a far class and cancels before the cut-off. 1780 back as credit
select set_config('t.o4', t_class(4, 72)::text, false);
select set_config('t.g4', t_group(:N1, current_setting('t.o4')::uuid, 2, array[]::uuid[], interval '1 hour')::text, false);

select expect_text('G1 settles', bestie_settle_run(current_setting('t.g1')::uuid), 'settled');
select expect_text('G2 settles', bestie_settle_run(current_setting('t.g2')::uuid), 'settled');
select expect_text('G3 settles', bestie_settle_run(current_setting('t.g3')::uuid), 'settled');
select expect_text('G1 in pesos', t_row(current_setting('t.g1')::uuid), '1350 / 1350 / 0 / 0');
select expect_text('G2 in pesos', t_row(current_setting('t.g2')::uuid), '1350 / 1780 / 0 / 430');
select expect_text('G3 in pesos', t_row(current_setting('t.g3')::uuid), '1780 / 1050 / 730 / 0');
select expect_true('Nia cancels her group',
  t_as(:N1, format('select bestie_cancel_group(%L)::text', current_setting('t.g4'))) not like 'ERR%');
-- Fia scans the flyer only after buying: her group is not a flyer group, and
-- her account is 3 days old, so she is not a flyer sign-up.
select expect_text('Fia notes the flyer later', t_as(:B5, format('select bestie_note_source(%L, ''flyer'')::text', :A)), 'true');

select expect_text('the group of a flyer host carries the tag', (select source from bestie_groups where id = current_setting('t.g1')::uuid), 'flyer');
select expect_true('the others do not', (select bool_and(source is null) from bestie_groups where id <> current_setting('t.g1')::uuid));

create or replace function t_card(p_key text, p_from date default null, p_to date default null) returns bigint language sql as $$
  select (t_as('e1510000-0000-0000-0000-0000000000a1',
               format('select bestie_sales_stats(%L, %L, %L)::text', 'e1510000-0000-0000-0000-000000000001', p_from, p_to))::jsonb ->> p_key)::bigint;
$$;
select expect_num('groups sold', t_card('groups'), 3);
select expect_num('cancelled groups, counted apart', t_card('cancelled'), 1);
select expect_num('students seated: 3 + 2 + 1', t_card('students'), 6);
select expect_num('income in pesos: 1350 + 1350 + 1050 + 0', t_card('income_cents') / 100, 3750);
select expect_num('credit given back: 730 + 1780', t_card('credit_cents') / 100, 2510);
select expect_num('owed and not yet collected', t_card('owed_cents') / 100, 430);
select expect_num('groups from the flyer', t_card('flyer_groups'), 1);
select expect_num('sign-ups from the flyer', t_card('flyer_signups'), 1);
select expect_num('nobody has come back yet', t_card('returned'), 0);
select expect_num('out of six people', t_card('people'), 6);

select expect_true('the desk collects the difference',
  t_as(:UDESK, format('select bestie_mark_collected(%L, ''cash'')::text', current_setting('t.g2'))) not like 'ERR%');
select expect_num('nothing is owed now', t_card('owed_cents'), 0);
select expect_num('and the income includes it', t_card('income_cents') / 100, 4180);

-- =============================================================================
-- 4. How many return (3 (p), 7 (a), 7 (b)).
-- =============================================================================
-- Bea buys a plan 10 days after her Bestie class.
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, created_at)
values (:A, :B1, 'e1510000-0000-0000-0000-0000000000d1', 'active', 105000, 'PHP', current_date,
        (select starts_at from class_occurrences where id = current_setting('t.o1')::uuid) + interval '10 days');
select expect_num('a plan within 60 days counts', t_card('returned'), 1);
-- Elle books a paid class on day 59.
select set_config('t.o5', t_class(5, 200)::text, false);
insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source, booked_at)
values (:A, current_setting('t.o5')::uuid, :B4, 'booked', 'member'::booking_source, 'drop_in',
        (select starts_at from class_occurrences where id = current_setting('t.o2')::uuid) + interval '59 days');
select expect_num('a paid class on day 59 counts', t_card('returned'), 2);
-- Hana, the host, books a paid class on day 61: too late.
insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source, booked_at)
values (:A, current_setting('t.o5')::uuid, :H, 'booked', 'member'::booking_source, 'drop_in',
        (select starts_at from class_occurrences where id = current_setting('t.o1')::uuid) + interval '61 days');
select expect_num('day 61 does not', t_card('returned'), 2);
-- Cora takes a free class: not a return.
insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source, booked_at)
values (:A, current_setting('t.o5')::uuid, :B2, 'booked', 'member'::booking_source, 'comp',
        (select starts_at from class_occurrences where id = current_setting('t.o1')::uuid) + interval '5 days');
select expect_num('a free class does not', t_card('returned'), 2);
-- Dani bought a plan before the Bestie class: not a return.
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, created_at)
values (:A, :B3, 'e1510000-0000-0000-0000-0000000000d1', 'active', 105000, 'PHP', current_date, now() - interval '1 day');
select expect_num('a plan bought before the class does not', t_card('returned'), 2);
-- The host counts as a bestie: Fia, a host, buys a plan on day 30.
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, created_at)
values (:A, :B5, 'e1510000-0000-0000-0000-0000000000d1', 'active', 105000, 'PHP', current_date,
        (select starts_at from class_occurrences where id = current_setting('t.o3')::uuid) + interval '30 days');
select expect_num('a host who comes back counts', t_card('returned'), 3);
-- Nia cancelled her group, so she was never seated and is not counted.
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, created_at)
values (:A, :N1, 'e1510000-0000-0000-0000-0000000000d1', 'active', 105000, 'PHP', current_date,
        (select starts_at from class_occurrences where id = current_setting('t.o4')::uuid) + interval '2 days');
select expect_num('someone whose group was cancelled is not counted', t_card('returned'), 3);
select expect_num('still six people', t_card('people'), 6);

-- =============================================================================
-- 5. The period.
-- =============================================================================
select expect_num('a period that starts tomorrow has no groups', t_card('groups', studio_today(:A) + 1, studio_today(:A) + 30), 0);
select expect_num('and no flyer sign-ups', t_card('flyer_signups', studio_today(:A) + 1, studio_today(:A) + 30), 0);
select expect_num('a period that covers the last two days has all three', t_card('groups', studio_today(:A) - 2, studio_today(:A)), 3);

-- =============================================================================
-- 6. Who may call what.
-- =============================================================================
select expect_text('front desk does not see the card', t_as(:UDESK, format('select bestie_sales_stats(%L)::text', :A)), 'ERR PT403');
select expect_text('a coach does not', t_as(:UCOACH, format('select bestie_sales_stats(%L)::text', :A)), 'ERR PT403');
select expect_text('a member does not', t_as(:H, format('select bestie_sales_stats(%L)::text', :A)), 'ERR PT403');
select expect_text('a stranger does not', t_as(:UNOBODY, format('select bestie_sales_stats(%L)::text', :A)), 'ERR PT403');
select expect_text('another studio''s owner does not',
  t_as('e1510000-0000-0000-0000-0000000000b1', format('select bestie_sales_stats(%L)::text', :A)), 'ERR PT403');
select expect_text('and sees nothing for a studio that never turned it on',
  t_as('e1510000-0000-0000-0000-0000000000b1', format('select bestie_sales_stats(%L)::text', :B)), '{"shown": false}');

select expect_num('anon reaches no Bestie function',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%bestie%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('signed-in people reach exactly fourteen Bestie functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%bestie%' and has_function_privilege('authenticated', p.oid, 'execute')), 14);
select expect_true('anon cannot read the flyer tags', not has_table_privilege('anon', 'bestie_sources', 'select'));
select expect_true('signed-in people cannot write them',
  not has_table_privilege('authenticated', 'bestie_sources', 'insert')
  and not has_table_privilege('authenticated', 'bestie_sources', 'update')
  and not has_table_privilege('authenticated', 'bestie_sources', 'delete'));
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'bestie_sales_test: all checks passed'; end $$;
