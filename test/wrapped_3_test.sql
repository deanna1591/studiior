-- =============================================================================
-- Decision 152, build 3: the selling slides and the Wrapped offer. UUID space: f154.
--
-- Covers: nothing on a draft season (no banner answer, no selling data, no
-- offer); the staff preview's sample (nothing written); the goal mapping hides
-- a plan a member cannot buy; the cheap Home check agrees with the build 1 rule
-- for every seed member; the offer starts once on the first open and never
-- restarts; the end returned is the stored end; it runs its full hours past
-- the season's end; it applies only to the chosen plans, only for its member;
-- the better price wins against a sale, a typed code and a first class offer;
-- marked used on purchase and restored on refund; a first class offer on its
-- own reads exactly as before; the figures each ending is chosen from; other
-- members, other studios and anon are refused; anon stays SIXTEEN.
--
-- The season runs from 56 days ago to 2 days from now, so plans and classes are
-- real against today's clock. Times are studio time (Asia/Manila).
-- =============================================================================
\set A   '''f1540000-0000-0000-0000-000000000001'''
\set B   '''f1540000-0000-0000-0000-000000000002'''
\set LOC '''f1540000-0000-0000-0000-00000000000c'''
\set SA  '''f1540000-0000-0000-0000-0000000005a1'''
\set SB  '''f1540000-0000-0000-0000-0000000005b1'''
\set M1  '''f1540000-0000-0000-0000-00000000a001'''
\set M2  '''f1540000-0000-0000-0000-00000000a002'''
\set M3  '''f1540000-0000-0000-0000-00000000a003'''
\set M4  '''f1540000-0000-0000-0000-00000000a004'''
\set M5  '''f1540000-0000-0000-0000-00000000a005'''
\set M6  '''f1540000-0000-0000-0000-00000000a006'''
\set M7  '''f1540000-0000-0000-0000-00000000a007'''
\set M8  '''f1540000-0000-0000-0000-00000000a008'''
\set M9  '''f1540000-0000-0000-0000-00000000a009'''
\set OTH '''f1540000-0000-0000-0000-00000000a00b'''
\set C1  '''f1540000-0000-0000-0000-0000000d00d1'''
\set UOWNER  '''f1540000-0000-0000-0000-0000000000a1'''
\set UC1     '''f1540000-0000-0000-0000-0000000000a2'''
\set UDESK   '''f1540000-0000-0000-0000-0000000000a3'''
\set UOWNERB '''f1540000-0000-0000-0000-0000000000b1'''
\set UNOBODY '''f1540000-0000-0000-0000-00000000a0ff'''
\set P5    '''f1540000-0000-0000-0000-0000000cc005'''
\set P10   '''f1540000-0000-0000-0000-0000000cc010'''
\set PM    '''f1540000-0000-0000-0000-0000000cc008'''
\set PU    '''f1540000-0000-0000-0000-0000000cc0ff'''
\set PEND  '''f1540000-0000-0000-0000-0000000cc0e0'''
\set PARCH '''f1540000-0000-0000-0000-0000000cc0a0'''
\set PI    '''f1540000-0000-0000-0000-0000000cc003'''
\set PB    '''f1540000-0000-0000-0000-0000000cc0b0'''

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
  select ('f1540000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid $$;
create or replace function t_cls(p_n int, p_days_ago int) returns uuid language plpgsql as $$
declare v_room uuid := ('f1540000-0000-0000-0000-0000000b' || lpad(p_n::text, 4, '0'))::uuid;
        v_start timestamptz := date_trunc('hour', now()) - make_interval(days => p_days_ago);
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, 'f1540000-0000-0000-0000-000000000001', 'f1540000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  values (t_k(p_n), 'f1540000-0000-0000-0000-000000000001', 'f1540000-0000-0000-0000-0000000000c1',
          'f1540000-0000-0000-0000-00000000000c', v_room, 'f1540000-0000-0000-0000-0000000d00d1', 'Class',
          v_start, v_start + interval '50 minutes', 6, 0, 'scheduled', false);
  return t_k(p_n);
end $$;
create or replace function t_book(p_n int, p_member uuid, p_status text default 'attended') returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values ('f1540000-0000-0000-0000-000000000001', t_k(p_n), p_member, p_status::booking_status,
          now() - interval '90 days', false);
end $$;
-- A code checked for a member and a plan: 'ok' or the refusal reason.
create or replace function t_check(p_code text, p_plan uuid, p_member uuid, p_at timestamptz default now())
returns text language sql as $$
  select coalesce(r ->> 'reason', 'ok') from (select discount_code_check_run('f1540000-0000-0000-0000-000000000001',
    p_code, p_plan, false, p_member, null, 100000, p_at) r) x $$;
create or replace function t_wcode(p_member uuid) returns text language sql stable as $$
  select c.code from wrapped_offers w join discount_codes c on c.id = w.code_id where w.member_id = p_member $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UC1), (:UDESK), (:UOWNERB), (:UNOBODY),
  (:M1), (:M2), (:M3), (:M4), (:M5), (:M6), (:M7), (:M8), (:M9), (:OTH);
insert into profiles (id, email)
select id, 'f154-' || right(id::text, 4) || '@example.com' from auth.users where id::text like 'f1540000%';
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:A,'Selling Studio','f154-a','Asia/Manila','PHP','PH','active'),
  (:B,'Other Studio','f154-b','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, opened_on, require_waiver) values
  (:A, current_date - 52, false), (:B, null, false);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1540000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f154-owner@example.com','owner','active'),
  ('f1540000-0000-0000-0000-0000000aa0a2',:A,:UC1,'f154-c1@example.com','instructor','active'),
  ('f1540000-0000-0000-0000-0000000aa0a3',:A,:UDESK,'f154-desk@example.com','front_desk','active'),
  ('f1540000-0000-0000-0000-0000000aa0a5',:A,:M5,'f154-m5@example.com','manager','active'),
  ('f1540000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f154-ownerb@example.com','owner','active');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:C1,:A,'Ana','f1540000-0000-0000-0000-0000000aa0a2');
-- Members use their user id as their member id.
--  M1 three classes, no plan          M2 one class (short)      M3 no class
--  M4 a test account                  M5 the manager            M6 two classes, a pack with credits
--  M7 two classes, a pack ending soon M8 one class before the studio opened
--  M9 a no-show only                  OTH a member of the other studio
insert into members (id, studio_id, first_name, last_name, email, status, user_id, is_test_account) values
  (:M1,:A,'Maxi','One','f154-m1@example.com','active',:M1,false),
  (:M2,:A,'Solo','Two','f154-m2@example.com','active',:M2,false),
  (:M3,:A,'Nina','Three','f154-m3@example.com','active',:M3,false),
  (:M4,:A,'Tess','Four','f154-m4@example.com','active',:M4,true),
  (:M5,:A,'Mara','Five','f154-m5@example.com','active',:M5,false),
  (:M6,:A,'Duo','Six','f154-m6@example.com','active',:M6,false),
  (:M7,:A,'Rene','Seven','f154-m7@example.com','active',:M7,false),
  (:M8,:A,'Early','Eight','f154-m8@example.com','active',:M8,false),
  (:M9,:A,'Noel','Nine','f154-m9@example.com','active',:M9,false),
  (:OTH,:B,'Olli','Other','f154-oth@example.com','active',:OTH,false);
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  ('f1540000-0000-0000-0000-0000000000c1',:A,'Flow',50,6,2);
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

-- =============================================================================
-- 1. The season is a DRAFT: no banner answer, no selling data, no offer
-- =============================================================================
select expect_text('the season is a draft', (select status from wrapped_seasons where id = :SA), 'draft');
select expect_text('draft: Home has nothing for an eligible member',
  t_as(:M1, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: no selling data for an eligible member',
  t_as(:M1, format('select coalesce(my_wrapped_selling(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: opening starts nothing',
  t_as(:M1, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_num('draft: no offer exists', (select count(*) from wrapped_offers), 0);
select expect_num('draft: no code batch exists', (select count(*) from discount_code_batches where studio_id = :A), 0);

-- =============================================================================
-- 2. The staff preview: a sample, and nothing is written
-- =============================================================================
select expect_text('preview: the offer is a sample',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{offer,sample}')), 'true');
select expect_text('preview: 15 percent',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{offer,pct}')), '15');
select expect_text('preview: 72 hours',
  t_as(:M5, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{offer,hours}')), '72');
select expect_text('preview: the chosen plans by name, in plan order',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{offer,plans}')),
  '["5-Class Pack", "10-Class Pack"]');
select expect_text('preview: the sample has no stored end',
  t_as(:UOWNER, format('select coalesce(wrapped_preview_selling(%L, %L) #>> %L, %L)', :SA, :M1, '{offer,expires_at}', 'NONE')), 'NONE');
select expect_num('preview: no offer was created', (select count(*) from wrapped_offers), 0);
select expect_num('preview: no code batch was created', (select count(*) from discount_code_batches where studio_id = :A), 0);
select expect_num('preview: no code was created', (select count(*) from discount_codes where studio_id = :A), 0);
select expect_text('preview refused: front desk',
  t_as(:UDESK, format('select wrapped_preview_selling(%L, %L)::text', :SA, :M1)), 'ERR PT403');
select expect_text('preview refused: a coach',
  t_as(:UC1, format('select wrapped_preview_selling(%L, %L)::text', :SA, :M1)), 'ERR PT403');
select expect_text('preview refused: the member themself',
  t_as(:M1, format('select wrapped_preview_selling(%L, %L)::text', :SA, :M1)), 'ERR PT403');
select expect_text('preview refused: a signed-in stranger',
  t_as(:UNOBODY, format('select wrapped_preview_selling(%L, %L)::text', :SA, :M1)), 'ERR PT403');
select expect_text('preview refused: the owner of another studio',
  t_as(:UOWNERB, format('select wrapped_preview_selling(%L, %L)::text', :SA, :M1)), 'ERR PT403');
select expect_text('preview: the owner cannot reach a member of another studio',
  t_as(:UOWNER, format('select coalesce(wrapped_preview_selling(%L, %L)::text, %L)', :SA, :OTH, 'NOTHING')), 'NOTHING');
select expect_text('preview refused: nobody signed in',
  t_anon(format('select wrapped_preview_selling(%L, %L)::text', :SA, :M1)), 'ERR 42501');

-- =============================================================================
-- 3. The goal mapping: the yearly total, and only a plan a member can buy
-- =============================================================================
select expect_text('goal 1 a week: 52 classes',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{goal,0,total}')), '52');
select expect_text('goal 2 a week: 104 classes',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{goal,1,total}')), '104');
select expect_text('goal 3 a week: 156 classes',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{goal,2,total}')), '156');
select expect_text('goal 1: a buyable pack is offered',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{goal,0,plan_name}')), '10-Class Pack');
select expect_text('goal 2: a buyable membership is offered',
  t_as(:UOWNER, format('select wrapped_preview_selling(%L, %L) #>> %L', :SA, :M1, '{goal,1,plan_name}')), '8 Classes Monthly');
select expect_text('goal 3: a plan not sold to members is not offered, the total stays',
  t_as(:UOWNER, format('select coalesce(wrapped_preview_selling(%L, %L) #>> %L, %L)', :SA, :M1, '{goal,2,plan_id}', 'NO PLAN')), 'NO PLAN');
update wrapped_seasons set goal_plan_1 = :PEND, goal_plan_2 = :PARCH, goal_plan_3 = :PB where id = :SA;
select expect_text('a plan whose sale has ended is not offered',
  t_as(:UOWNER, format('select coalesce(wrapped_preview_selling(%L, %L) #>> %L, %L)', :SA, :M1, '{goal,0,plan_id}', 'NO PLAN')), 'NO PLAN');
select expect_text('an archived plan is not offered',
  t_as(:UOWNER, format('select coalesce(wrapped_preview_selling(%L, %L) #>> %L, %L)', :SA, :M1, '{goal,1,plan_id}', 'NO PLAN')), 'NO PLAN');
select expect_text('a plan of another studio is not offered',
  t_as(:UOWNER, format('select coalesce(wrapped_preview_selling(%L, %L) #>> %L, %L)', :SA, :M1, '{goal,2,plan_id}', 'NO PLAN')), 'NO PLAN');
update wrapped_seasons set goal_plan_1 = null, goal_plan_2 = null, goal_plan_3 = null where id = :SA;
select expect_text('no mapping at all: still three totals',
  t_as(:UOWNER, format('select jsonb_array_length(wrapped_preview_selling(%L, %L) -> %L)::text', :SA, :M1, 'goal')), '3');
select expect_text('no mapping at all: no plan',
  t_as(:UOWNER, format('select coalesce(wrapped_preview_selling(%L, %L) #>> %L, %L)', :SA, :M1, '{goal,1,plan_id}', 'NO PLAN')), 'NO PLAN');
update wrapped_seasons set goal_plan_1 = :P10, goal_plan_2 = :PM, goal_plan_3 = :PU where id = :SA;
select expect_true('buyable: an active public pack', wrapped_plan_buyable_run(:P5));
select expect_true('not buyable: an unknown plan', not wrapped_plan_buyable_run('f1540000-0000-0000-0000-0000000cdead'));

-- =============================================================================
-- 4. Published. The cheap Home check agrees with the build 1 rule for everyone
-- =============================================================================
update wrapped_seasons set status = 'published', shown_until = date '2099-12-31', published_at = now() where id = :SA;
select expect_num('four members are eligible by the full calculation',
  (select count(*) from wrapped_member_rows_run(:A, :SA, now())), 4);
select expect_num('the cheap check and the full rule disagree for no member of the studio',
  (select count(*) from members m
    where m.studio_id = :A
      and wrapped_eligible_run(:A, :SA, m.id)
          is distinct from exists (select 1 from wrapped_member_rows_run(:A, :SA, now()) r where r.member_id = m.id)), 0);
select expect_num('the cheap check says yes for exactly those four',
  (select count(*) from members m where m.studio_id = :A and wrapped_eligible_run(:A, :SA, m.id)), 4);
select expect_true('cheap check: a member of another studio is not eligible here', not wrapped_eligible_run(:A, :SA, :OTH));
select expect_true('cheap check: this studio''s member is not eligible through another studio''s season', not wrapped_eligible_run(:A, :SB, :M1));
do $$
declare r record; v_home text; v_full text; n int := 0;
begin
  for r in select m.id, m.first_name from members m where m.studio_id = 'f1540000-0000-0000-0000-000000000001' order by m.id loop
    v_home := t_as(r.id, format('select (my_wrapped_home(%L) is not null)::text', 'f1540000-0000-0000-0000-000000000001'));
    v_full := t_as(r.id, format('select (my_wrapped(%L) is not null)::text', 'f1540000-0000-0000-0000-000000000001'));
    if v_home is distinct from v_full then
      raise exception 'WRONG  Home and the Wrapped page disagree for %: % against %', r.first_name, v_home, v_full;
    end if;
    n := n + 1;
  end loop;
  raise notice 'PASS  Home and the Wrapped page agree for all % seed members', n;
end $$;
select expect_text('Home: an eligible member gets the season name',
  t_as(:M1, format('select my_wrapped_home(%L) #>> %L', :A, '{season,name}')), 'Test Wrapped: Season One');
select expect_text('Home: nothing for a member with no class',
  t_as(:M3, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('Home: nothing for a test account',
  t_as(:M4, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('Home: nothing for a staff login',
  t_as(:M5, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('Home: nothing for a class before the studio opened',
  t_as(:M8, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('Home: nothing for a no-show',
  t_as(:M9, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('Home: nothing for a member of another studio',
  t_as(:OTH, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('Home: nothing for a signed-in stranger',
  t_as(:UNOBODY, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('Home refused: nobody signed in',
  t_anon(format('select my_wrapped_home(%L)::text', :A)), 'ERR 42501');

-- =============================================================================
-- 5. The first open starts the offer, once
-- =============================================================================
select expect_text('reading the selling data starts nothing',
  t_as(:M1, format('select my_wrapped_selling(%L) #>> %L', :A, '{offer,started}')), 'false');
select expect_num('still no offer after a read', (select count(*) from wrapped_offers), 0);
select expect_text('the first open starts the offer',
  t_as(:M1, format('select my_wrapped_open(%L) #>> %L', :A, '{offer,started}')), 'true');
select expect_num('one offer exists', (select count(*) from wrapped_offers where member_id = :M1), 1);
select expect_text('it runs for exactly 72 hours from the open',
  (select (extract(epoch from (expires_at - opened_at)) / 3600)::int::text from wrapped_offers where member_id = :M1), '72');
select expect_text('it carries 15 percent', (select pct::text from wrapped_offers where member_id = :M1), '15');
select expect_true('it covers the two chosen plans only',
  (select plan_ids = array[:P5,:P10]::uuid[] from wrapped_offers where member_id = :M1));
select expect_text('its line names the plans',
  (select offer_line from wrapped_offers where member_id = :M1), '15% off the 5-Class Pack and the 10-Class Pack');
select expect_true('the end returned is the stored end',
  (select (t_as(:M1, format('select my_wrapped_open(%L) #>> %L', :A, '{offer,expires_at}')))::timestamptz = expires_at
     from wrapped_offers where member_id = :M1));
select expect_true('the read returns the same stored end',
  (select (t_as(:M1, format('select my_wrapped_selling(%L) #>> %L', :A, '{offer,expires_at}')))::timestamptz = expires_at
     from wrapped_offers where member_id = :M1));
select expect_true('the server clock comes back with it, for the countdown',
  (t_as(:M1, format('select my_wrapped_selling(%L) ->> %L', :A, 'now')))::timestamptz <= now());
select expect_true('it runs its full hours past the end of the season',
  (select w.expires_at >= ((s.ends_on + 1)::timestamp at time zone 'Asia/Manila')
     from wrapped_offers w join wrapped_seasons s on s.id = w.season_id where w.member_id = :M1));
select expect_num('a second and third open: still one offer', (select count(*) from wrapped_offers where member_id = :M1), 1);
select expect_num('one offer batch', (select count(*) from discount_code_batches where studio_id = :A and kind = 'offer'), 1);
select expect_num('one code, bound to the member',
  (select count(*) from discount_codes where studio_id = :A and member_id = :M1), 1);
select expect_true('the code ends when the offer ends',
  (select c.valid_until = w.expires_at from wrapped_offers w join discount_codes c on c.id = w.code_id where w.member_id = :M1));
select expect_num('one line in the audit log for the start',
  (select count(*) from audit_logs where action = 'wrapped_offer.started' and entity_id = :M1), 1);
select set_config('t.exp', (select expires_at::text from wrapped_offers where member_id = :M1), false);
-- the settings change afterwards: the offer already started does not move
update wrapped_seasons set offer_pct = 30, offer_hours = 1, offer_plan_ids = array[:PM]::uuid[] where id = :SA;
select expect_text('after a settings change the open returns the same end',
  (t_as(:M1, format('select my_wrapped_open(%L) #>> %L', :A, '{offer,expires_at}')))::timestamptz::text,
  current_setting('t.exp')::timestamptz::text);
select expect_text('and the same percent',
  t_as(:M1, format('select my_wrapped_open(%L) #>> %L', :A, '{offer,pct}')), '15');
select expect_num('and still one offer', (select count(*) from wrapped_offers where member_id = :M1), 1);
update wrapped_seasons set offer_pct = 15, offer_hours = 72, offer_plan_ids = array[:P5,:P10]::uuid[] where id = :SA;
-- who never gets one
select expect_text('no offer for a member with no class',
  t_as(:M3, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('no offer for a test account',
  t_as(:M4, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('no offer for a staff login',
  t_as(:M5, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('no offer for a member of another studio',
  t_as(:OTH, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('no offer for a signed-in stranger',
  t_as(:UNOBODY, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('open refused: nobody signed in',
  t_anon(format('select my_wrapped_open(%L)::text', :A)), 'ERR 42501');
select expect_num('only the one offer exists', (select count(*) from wrapped_offers), 1);
-- a season with no offer set: the open works and writes nothing
update wrapped_seasons set status = 'published', shown_until = date '2099-12-31', published_at = now() where id = :SB;
insert into locations (id, studio_id, name, is_primary) values ('f1540000-0000-0000-0000-0000000000bc',:B,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('f1540000-0000-0000-0000-0000000b00b1',:B,'f1540000-0000-0000-0000-0000000000bc','Room',6);
insert into class_occurrences (id, studio_id, location_id, room_id, name, starts_at, ends_at, capacity, booked_count, status) values
  ('f1540000-0000-0000-0000-0000000e00b1',:B,'f1540000-0000-0000-0000-0000000000bc','f1540000-0000-0000-0000-0000000b00b1','Class',
   now() - interval '9 days', now() - interval '9 days' + interval '50 minutes', 6, 0, 'scheduled');
insert into bookings (studio_id, occurrence_id, member_id, status) values
  (:B,'f1540000-0000-0000-0000-0000000e00b1',:OTH,'attended');
select expect_text('a season with no offer set: the open returns no offer',
  t_as(:OTH, format('select coalesce(my_wrapped_open(%L) ->> %L, %L)', :B, 'offer', 'NO OFFER')), 'NO OFFER');
select expect_num('and writes none', (select count(*) from wrapped_offers where studio_id = :B), 0);

-- =============================================================================
-- 6. At checkout: the same reader as the first class offer, only the chosen plans
-- =============================================================================
select set_config('t.code', t_wcode(:M1), false);
select expect_true('the code is a Wrapped code', current_setting('t.code') like 'WRAP-%');
select expect_text('the checkout reader returns the Wrapped offer', first_class_offer_live_run(:M1) ->> 'source', 'wrapped');
select expect_text('the member reads their own offer at checkout',
  t_as(:M1, format('select my_first_class_offer(%L) ->> %L', :A, 'code')), current_setting('t.code'));
select expect_text('front desk sees it when taking a payment',
  t_as(:UDESK, format('select member_first_class_offer(%L) ->> %L', :M1, 'code')), current_setting('t.code'));
select expect_text('the line staff and the member read',
  first_class_offer_live_run(:M1) ->> 'offer_line', '15% off the 5-Class Pack and the 10-Class Pack');
select expect_text('another member cannot read it',
  t_as(:M2, format('select member_first_class_offer(%L)::text', :M1)), 'ERR PT403');
select expect_text('the owner of another studio cannot read it',
  t_as(:UOWNERB, format('select member_first_class_offer(%L)::text', :M1)), 'ERR PT403');
select expect_text('a member with no offer reads none',
  t_as(:M2, format('select coalesce(my_first_class_offer(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('the 5-Class Pack is covered', t_check(current_setting('t.code'), :P5, :M1), 'ok');
select expect_text('the 10-Class Pack is covered', t_check(current_setting('t.code'), :P10, :M1), 'ok');
select expect_text('a membership is not covered', t_check(current_setting('t.code'), :PM, :M1), 'not_this_plan');
select expect_text('the Intro Offer is not covered', t_check(current_setting('t.code'), :PI, :M1), 'not_this_plan');
select expect_text('another member cannot use the code', t_check(current_setting('t.code'), :P5, :M2), 'invalid');
select expect_text('the 5-Class Pack at 15% off is 4,038 (whole pesos)',
  discount_code_price_run(:P5, current_setting('t.code'), :M1, null) ->> 'price_cents', '403800');
select expect_text('the 10-Class Pack at 15% off is 7,225',
  discount_code_price_run(:P10, current_setting('t.code'), :M1, null) ->> 'price_cents', '722500');
select expect_text('an hour before the end it still works',
  t_check(current_setting('t.code'), :P5, :M1, current_setting('t.exp')::timestamptz - interval '1 hour'), 'ok');
select expect_text('a minute after the end it has expired',
  t_check(current_setting('t.code'), :P5, :M1, current_setting('t.exp')::timestamptz + interval '1 minute'), 'expired');
select expect_text('a minute after the end the reader returns nothing',
  coalesce(first_class_offer_live_run(:M1, current_setting('t.exp')::timestamptz + interval '1 minute')::text, 'NOTHING'), 'NOTHING');
select expect_num('the member''s own checks are not logged as guesses',
  (select count(*) from discount_code_checks where member_id = :M1), 0);
select expect_num('the offer batch is not listed with the staff code batches',
  (select jsonb_array_length(discount_code_batches_list(:A))), 0);

-- =============================================================================
-- 7. The better price wins: against a typed code, and against a sale
-- =============================================================================
insert into discount_code_batches (id, studio_id, kind, name, pct, starts_on, ends_on, plan_ids, max_uses) values
  ('f1540000-0000-0000-0000-0000000ba010',:A,'shared','Ten',10, current_date - 1, current_date + 30, array[:P5]::uuid[], 100),
  ('f1540000-0000-0000-0000-0000000ba025',:A,'shared','Big',25, current_date - 1, current_date + 30, array[:P5]::uuid[], 100);
insert into discount_codes (studio_id, batch_id, code) values
  (:A,'f1540000-0000-0000-0000-0000000ba010','TEN154'), (:A,'f1540000-0000-0000-0000-0000000ba025','BIG154');
select expect_true('against a 10% code the offer is the lower price',
  (discount_code_price_run(:P5, current_setting('t.code'), :M1, null) ->> 'price_cents')::int
    < (discount_code_price_run(:P5, 'TEN154', :M1, null) ->> 'price_cents')::int);
select expect_true('against a 25% code the code is the lower price',
  (discount_code_price_run(:P5, 'BIG154', :M1, null) ->> 'price_cents')::int
    < (discount_code_price_run(:P5, current_setting('t.code'), :M1, null) ->> 'price_cents')::int);
insert into plan_promotions (studio_id, name, pct, starts_on, ends_on, plan_ids) values
  (:A,'Big Sale',25, current_date - 1, current_date + 5, array[:P10]::uuid[]),
  (:A,'Small Sale',10, current_date - 1, current_date + 5, array[:P5]::uuid[]);
select expect_text('a 25% sale beats the 15% offer, the sale price applies',
  discount_code_price_run(:P10, current_setting('t.code'), :M1, null) ->> 'code_applied', 'false');
select expect_text('and the price is the sale price',
  discount_code_price_run(:P10, current_setting('t.code'), :M1, null) ->> 'price_cents', '637500');
select expect_text('the 15% offer beats a 10% sale',
  discount_code_price_run(:P5, current_setting('t.code'), :M1, null) ->> 'price_cents', '403800');
update plan_promotions set ended_at = now() where studio_id = :A;

-- =============================================================================
-- 8. With a first class offer live as well: the better price per plan
-- =============================================================================
-- M9 holds a first class offer and no Wrapped offer: the reader is as it was.
insert into discount_code_batches (id, studio_id, kind, name, pct, starts_on, ends_on, plan_ids) values
  ('f1540000-0000-0000-0000-0000000bf009',:A,'offer','First class offer',10, current_date, current_date + 3, array[:PI,:P10,:PM]::uuid[]),
  ('f1540000-0000-0000-0000-0000000bf001',:A,'offer','First class offer',10, current_date, current_date + 3, array[:PI,:P10,:PM]::uuid[]);
insert into discount_codes (id, studio_id, batch_id, code, member_id, valid_until) values
  ('f1540000-0000-0000-0000-0000000cf009',:A,'f1540000-0000-0000-0000-0000000bf009','FIRST-M9M9-M9M9',:M9, now() + interval '72 hours'),
  ('f1540000-0000-0000-0000-0000000cf001',:A,'f1540000-0000-0000-0000-0000000bf001','FIRST-M1M1-M1M1',:M1, now() + interval '72 hours');
insert into first_class_offers (studio_id, member_id, batch_id, code_id, kind, pct, plan_ids, offer_line, sent_at, expires_at) values
  (:A,:M9,'f1540000-0000-0000-0000-0000000bf009','f1540000-0000-0000-0000-0000000cf009','percent',10,
   array[:PI,:P10,:PM]::uuid[],'10% off class packs and memberships', now(), now() + interval '72 hours');
select expect_text('a first class offer alone: its own code',
  first_class_offer_live_run(:M9) ->> 'code', 'FIRST-M9M9-M9M9');
select expect_text('a first class offer alone: exactly the nine fields it always had',
  (select string_agg(k, ',' order by k) from jsonb_object_keys(first_class_offer_live_run(:M9)) k),
  'amount_off_cents,code,ends_label,expires_at,kind,offer_id,offer_line,pct,plan_ids');
-- M1 now holds both.
insert into first_class_offers (studio_id, member_id, batch_id, code_id, kind, pct, plan_ids, offer_line, sent_at, expires_at) values
  (:A,:M1,'f1540000-0000-0000-0000-0000000bf001','f1540000-0000-0000-0000-0000000cf001','percent',10,
   array[:PI,:P10,:PM]::uuid[],'10% off class packs and memberships', now(), now() + interval '72 hours');
select expect_text('both live: the first class offer stays the headline',
  first_class_offer_live_run(:M1) ->> 'code', 'FIRST-M1M1-M1M1');
select expect_text('both live: the Wrapped offer rides along',
  first_class_offer_live_run(:M1) #>> '{more,0,source}', 'wrapped');
select expect_num('both live: every plan either covers is listed',
  jsonb_array_length(first_class_offer_live_run(:M1) -> 'plan_ids'), 4);
select expect_text('5-Class Pack (Wrapped only): the Wrapped code',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc005', current_setting('t.code'));
select expect_text('10-Class Pack (15% against 10%): the Wrapped code wins',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc010', current_setting('t.code'));
select expect_text('8 Classes Monthly (first class only): the first class code',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc008', 'FIRST-M1M1-M1M1');
select expect_text('Intro Offer (first class only): the first class code',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc003', 'FIRST-M1M1-M1M1');
update first_class_offers set pct = 25 where member_id = :M1;
select expect_text('10-Class Pack (15% against 25%): the first class code wins',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc010', 'FIRST-M1M1-M1M1');
update first_class_offers set pct = 15 where member_id = :M1;
select expect_text('10-Class Pack (15% against 15%): a tie stays with the first class code',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc010', 'FIRST-M1M1-M1M1');
update first_class_offers set kind = 'amount', pct = null, amount_off_cents = 200000 where member_id = :M1;
select expect_text('10-Class Pack (2,000 pesos off against 15%): the peso offer wins',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc010', 'FIRST-M1M1-M1M1');
update first_class_offers set amount_off_cents = 50000 where member_id = :M1;
select expect_text('10-Class Pack (500 pesos off against 15%): the Wrapped code wins',
  first_class_offer_live_run(:M1) -> 'plan_codes' ->> 'f1540000-0000-0000-0000-0000000cc010', current_setting('t.code'));
update first_class_offers set kind = 'percent', pct = 10, amount_off_cents = null where member_id = :M1;

-- =============================================================================
-- 9. Marked used on purchase, restored on refund, one use
-- =============================================================================
insert into discount_code_uses (id, studio_id, code_id, batch_id, member_id, plan_id, status, list_cents, amount_off_cents)
select 'f1540000-0000-0000-0000-0000000d0001', w.studio_id, w.code_id, w.batch_id, w.member_id, :P5, 'held', 475000, 71250
  from wrapped_offers w where w.member_id = :M1;
select expect_true('a held checkout does not mark it used', (select used_at is null from wrapped_offers where member_id = :M1));
select expect_text('a hold with no pending purchase behind it does not block the member',
  t_check(current_setting('t.code'), :P5, :M1), 'ok');
update discount_code_uses set status = 'redeemed', redeemed_at = now() where id = 'f1540000-0000-0000-0000-0000000d0001';
select expect_true('a paid purchase marks the offer used', (select used_at is not null from wrapped_offers where member_id = :M1));
select expect_num('one audit line says it was used',
  (select count(*) from audit_logs where action = 'wrapped_offer.used' and entity_id = :M1), 1);
select expect_text('the audit line names the plan and the offer',
  (select after ->> 'detail' from audit_logs where action = 'wrapped_offer.used' and entity_id = :M1),
  '5-Class Pack, 15% off the 5-Class Pack and the 10-Class Pack');
select expect_true('the first class offer of the same member is not touched',
  (select used_at is null from first_class_offers where member_id = :M1));
select expect_num('no first class audit line was written',
  (select count(*) from audit_logs where action = 'first_class_offer.used' and entity_id = :M1), 0);
select expect_text('one use: the code is refused a second time', t_check(current_setting('t.code'), :P10, :M1), 'used');
select expect_text('used: the reader is back to the first class offer alone',
  (select string_agg(k, ',' order by k) from jsonb_object_keys(first_class_offer_live_run(:M1)) k),
  'amount_off_cents,code,ends_label,expires_at,kind,offer_id,offer_line,pct,plan_ids');
select expect_text('used: the slide data says so',
  t_as(:M1, format('select my_wrapped_selling(%L) #>> %L', :A, '{offer,used}')), 'true');
select expect_text('used: the offer is no longer live',
  t_as(:M1, format('select my_wrapped_selling(%L) #>> %L', :A, '{offer,live}')), 'false');
select expect_text('used: opening again starts no second offer',
  t_as(:M1, format('select my_wrapped_open(%L) #>> %L', :A, '{offer,used}')), 'true');
select expect_num('still exactly one offer for the member', (select count(*) from wrapped_offers where member_id = :M1), 1);
-- a full refund inside the hours: usable again
update discount_code_uses set status = 'returned', returned_at = now() where id = 'f1540000-0000-0000-0000-0000000d0001';
select expect_true('a refund inside the hours restores it', (select used_at is null from wrapped_offers where member_id = :M1));
select expect_text('restored: the code works again', t_check(current_setting('t.code'), :P10, :M1), 'ok');
select expect_text('restored: the slide data says live',
  t_as(:M1, format('select my_wrapped_selling(%L) #>> %L', :A, '{offer,live}')), 'true');
select expect_true('restored: the end has not moved',
  (select expires_at = current_setting('t.exp')::timestamptz from wrapped_offers where member_id = :M1));
-- used again, then refunded after the hours: it stays used
insert into discount_code_uses (id, studio_id, code_id, batch_id, member_id, plan_id, status, list_cents, amount_off_cents)
select 'f1540000-0000-0000-0000-0000000d0002', w.studio_id, w.code_id, w.batch_id, w.member_id, :P10, 'held', 850000, 127500
  from wrapped_offers w where w.member_id = :M1;
update discount_code_uses set status = 'redeemed', redeemed_at = now() where id = 'f1540000-0000-0000-0000-0000000d0002';
update wrapped_offers set opened_at = now() - interval '80 hours', expires_at = now() - interval '8 hours' where member_id = :M1;
update discount_code_uses set status = 'returned', returned_at = now() where id = 'f1540000-0000-0000-0000-0000000d0002';
select expect_true('a refund after the hours does not restore it', (select used_at is not null from wrapped_offers where member_id = :M1));
-- the first class offer still marks used the way it always did
insert into discount_code_uses (id, studio_id, code_id, batch_id, member_id, plan_id, status, list_cents, amount_off_cents) values
  ('f1540000-0000-0000-0000-0000000d0009',:A,'f1540000-0000-0000-0000-0000000cf009','f1540000-0000-0000-0000-0000000bf009',:M9,:PM,'held',600000,60000);
update discount_code_uses set status = 'redeemed', redeemed_at = now() where id = 'f1540000-0000-0000-0000-0000000d0009';
select expect_true('a first class offer is still marked used on purchase', (select used_at is not null from first_class_offers where member_id = :M9));
select expect_num('with its own audit line', (select count(*) from audit_logs where action = 'first_class_offer.used' and entity_id = :M9), 1);
update discount_code_uses set status = 'returned', returned_at = now() where id = 'f1540000-0000-0000-0000-0000000d0009';
select expect_true('and still restored on refund', (select used_at is null from first_class_offers where member_id = :M9));

-- =============================================================================
-- 10. What each ending is chosen from
-- =============================================================================
select expect_text('comeback: exactly 1 class is the short version',
  t_as(:M2, format('select my_wrapped(%L) ->> %L', :A, 'version')), 'short');
select expect_text('comeback: the offer starts on the short version too',
  t_as(:M2, format('select my_wrapped_open(%L) #>> %L', :A, '{offer,live}')), 'true');
select expect_text('no paid plan: the card has no plan',
  t_as(:M1, format('select coalesce(my_wrapped(%L) #>> %L, %L)', :A, '{figures,paid_plan_name}', 'NO PLAN')), 'NO PLAN');
select expect_text('a paid plan with credits: the card names it',
  t_as(:M6, format('select my_wrapped(%L) #>> %L', :A, '{figures,paid_plan_name}')), '10-Class Pack');
select expect_text('a paid plan with credits: it ends well after the season',
  t_as(:M6, format('select my_wrapped(%L) #>> %L', :A, '{figures,paid_plan_ends}')), (current_date + 60)::text);
select expect_text('a plan ending soon: the card gives the day it ends',
  t_as(:M7, format('select my_wrapped(%L) #>> %L', :A, '{figures,paid_plan_ends}')), (current_date + 10)::text);
select expect_text('the card gives the season end the 14 days are counted from',
  t_as(:M7, format('select my_wrapped(%L) #>> %L', :A, '{season,ends_on}')), (current_date + 2)::text);
-- bring a friend: only when the studio runs it and the plan really has one
select expect_text('bring a friend is off while the studio does not run it',
  t_as(:M6, format('select my_wrapped_selling(%L) ->> %L', :A, 'friend')), 'false');
update studio_settings set guest_passes_enabled = true, free_first_class_enabled = true where studio_id = :A;
select expect_text('bring a friend: a paid pack includes one',
  t_as(:M6, format('select my_wrapped_selling(%L) ->> %L', :A, 'friend')),
  (friend_invite_card_run(:M6) ->> 'state' = 'available')::text);
select expect_text('bring a friend: the fixture pack really has one',
  friend_invite_card_run(:M6) ->> 'state', 'available');
select expect_text('bring a friend: never for a member with no plan',
  t_as(:M1, format('select my_wrapped_selling(%L) ->> %L', :A, 'friend')), 'false');

-- =============================================================================
-- 11. Paused: nothing new starts, an offer already started is still honoured
-- =============================================================================
update wrapped_seasons set status = 'paused' where id = :SA;
select expect_text('paused: Home has nothing',
  t_as(:M6, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('paused: opening starts nothing',
  t_as(:M6, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_num('paused: no offer for that member', (select count(*) from wrapped_offers where member_id = :M6), 0);
select expect_text('paused: an offer already started still applies at checkout',
  first_class_offer_live_run(:M2) ->> 'source', 'wrapped');
update wrapped_seasons set status = 'published' where id = :SA;

-- =============================================================================
-- 12. Grants and the anon surface
-- =============================================================================
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('signed-in people reach exactly twenty-four Wrapped functions (eight more since build 4, one more in build 6b)',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')), 24);
select expect_true('no internal Wrapped function is reachable by a client role',
  not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like 'wrapped\_%\_run' and (has_function_privilege('authenticated', p.oid, 'execute')
                                              or has_function_privilege('anon', p.oid, 'execute'))));
select expect_true('the two re-issued offer functions are reachable by no client role',
  not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('first_class_offer_live_run', 'tg_first_class_offer_used')
      and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))));
select expect_text('a member cannot call the internal selling reader',
  t_as(:M1, format('select wrapped_selling_run(%L, %L, %L, false)::text', :A, :SA, :M2)), 'ERR 42501');
select expect_text('a member cannot call the checkout reader for someone else',
  t_as(:M1, format('select first_class_offer_live_run(%L)::text', :M2)), 'ERR 42501');
select expect_text('a member reads no offer rows, their own included',
  t_as(:M1, 'select count(*)::text from wrapped_offers'), '0');
select expect_text('the owner reads the studio''s offer rows',
  t_as(:UOWNER, 'select count(*)::text from wrapped_offers'), '2');
select expect_text('the owner of another studio reads none of them',
  t_as(:UOWNERB, 'select count(*)::text from wrapped_offers'), '0');
select expect_text('a member cannot write an offer row',
  t_as(:M3, format('insert into wrapped_offers (studio_id, season_id, member_id, batch_id, code_id, pct, offer_line, opened_at, expires_at)
                    select studio_id, season_id, %L, batch_id, code_id, 99, %L, now(), now() + interval %L from wrapped_offers limit 1 returning id::text',
                   :M3, 'x', '1 hour')), 'ERR 42501');
select expect_true('anon cannot read or write offer rows',
  not has_table_privilege('anon', 'wrapped_offers', 'select') and not has_table_privilege('anon', 'wrapped_offers', 'insert'));
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_3_test: all checks passed'; end $$;
