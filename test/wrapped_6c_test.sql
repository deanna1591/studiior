-- =============================================================================
-- Decision 152, build 6c: honest "bought a pack" for coaches, the offer and
-- goal fixes, and one banner sentence for members and coaches.
-- UUID space: f159.
--
-- Covers: each exclusion of "bought a pack" on its own (zero price,
-- complimentary, the trial plan, the studio's intro offer plan, a drop-in, a
-- single private session, a group package, bought before the first class,
-- bought after 30 days, a later coach); the other coach and member figures;
-- the offer sentence for packs, a renewing plan and both; a plan that cannot
-- be bought online is never named, in the ticket, the started offer, its code
-- or the plans-page card; no ticket, no offer line and no offer when nothing
-- can be bought; the goal carries a plan only when it can be bought; the
-- banner sentence is one sentence for members and coaches, takes its year from
-- the season, and is the push title; grants; anon stays SIXTEEN.
--
-- Made-up people only.
-- =============================================================================
\set A   '''f1590000-0000-0000-0000-000000000001'''
\set B   '''f1590000-0000-0000-0000-000000000002'''
\set SA  '''f1590000-0000-0000-0000-0000000005a1'''
\set SB  '''f1590000-0000-0000-0000-0000000005b1'''
\set UOWNER  '''f1590000-0000-0000-0000-0000000000a1'''
\set UC1     '''f1590000-0000-0000-0000-0000000000c1'''
\set UOWNERB '''f1590000-0000-0000-0000-0000000000b1'''
\set M1  '''f1590000-0000-0000-0000-00000000a001'''
\set OTH '''f1590000-0000-0000-0000-00000000b001'''
\set C1  '''f1590000-0000-0000-0000-0000000d00d1'''
\set C2  '''f1590000-0000-0000-0000-0000000d00d2'''
\set C3  '''f1590000-0000-0000-0000-0000000d00d3'''
\set TA  '''f1590000-0000-0000-0000-0000000000c1'''
\set TB  '''f1590000-0000-0000-0000-0000000000c2'''
\set P5     '''f1590000-0000-0000-0000-0000000000e1'''
\set P10    '''f1590000-0000-0000-0000-0000000000e2'''
\set PM     '''f1590000-0000-0000-0000-0000000000e3'''
\set PY     '''f1590000-0000-0000-0000-0000000000e4'''
\set PH     '''f1590000-0000-0000-0000-0000000000e5'''
\set PTRIAL '''f1590000-0000-0000-0000-0000000000e6'''
\set PINTRO '''f1590000-0000-0000-0000-0000000000e7'''
\set PDROP  '''f1590000-0000-0000-0000-0000000000e8'''
\set PPRIV  '''f1590000-0000-0000-0000-0000000000e9'''
\set PGROUP '''f1590000-0000-0000-0000-0000000000ea'''
\set PFREE  '''f1590000-0000-0000-0000-0000000000eb'''
\set PHB    '''f1590000-0000-0000-0000-0000000000ec'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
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
create or replace function t_k(p_s int, p_n int) returns uuid language sql as $$
  select ('f1590000-0000-0000-0000-0000000e' || p_s::text || lpad(p_n::text, 3, '0'))::uuid $$;
create or replace function t_cls(p_studio uuid, p_s int, p_n int, p_days_ago int, p_coach uuid, p_type uuid) returns uuid language plpgsql as $$
declare v_room uuid := ('f1590000-0000-0000-0000-0000000b' || p_s::text || lpad(p_n::text, 3, '0'))::uuid;
        v_start timestamptz := date_trunc('hour', now()) - make_interval(days => p_days_ago);
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  select v_room, p_studio, l.id, 'Room ' || p_n, 20 from locations l where l.studio_id = p_studio limit 1;
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  select t_k(p_s, p_n), p_studio, p_type, l.id, v_room, p_coach, 'Class',
         v_start, v_start + interval '50 minutes', 6, 0, 'scheduled', false
    from locations l where l.studio_id = p_studio limit 1;
  return t_k(p_s, p_n);
end $$;
create or replace function t_book(p_studio uuid, p_s int, p_n int, p_member uuid) returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values (p_studio, t_k(p_s, p_n), p_member, 'attended', now() - interval '90 days', false);
end $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values (:UOWNER), (:UC1), (:UOWNERB), (:M1), (:OTH);
insert into profiles (id, email)
select id, 'f159-' || right(id::text, 4) || '@example.com' from auth.users where id::text like 'f1590000%';
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:A,'Pack Studio','f159-a','Asia/Manila','PHP','PH','active'),
  (:B,'Plain Studio','f159-b','Asia/Manila','PHP','PH','active');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1590000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f159-owner@example.com','owner','active'),
  ('f1590000-0000-0000-0000-0000000aa0c1',:A,:UC1,'f159-c1@example.com','instructor','active'),
  ('f1590000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f159-ownerb@example.com','owner','active');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:C1,:A,'Quilla Made','f1590000-0000-0000-0000-0000000aa0c1'),
  (:C2,:A,'Bram Up',null),
  (:C3,:A,'Zeno Zero',null);
insert into locations (id, studio_id, name, is_primary) values
  ('f1590000-0000-0000-0000-00000000000c',:A,'Main',true), ('f1590000-0000-0000-0000-00000000000d',:B,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  (:TA,:A,'Zebraflow',50,6,7), (:TB,:B,'Zebraflow',50,6,7);

-- The plans. Only the first four can be bought online and are real packs or memberships.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days,
                              billing_interval, billing_interval_count, visibility, status, sort_order, private_pack) values
  (:P5,    :A,'5-Class Pack','class_pack',475000,'PHP',5,30,null,1,'public','active',1,false),
  (:P10,   :A,'10-Class Pack','class_pack',850000,'PHP',10,60,null,1,'public','active',2,false),
  (:PM,    :A,'8 Classes Monthly','recurring',600000,'PHP',null,null,'month',1,'public','active',3,false),
  (:PY,    :A,'Yearly Unlimited','recurring',9000000,'PHP',null,null,'year',1,'public','active',4,false),
  (:PH,    :A,'Hidden Pack','class_pack',700000,'PHP',8,60,null,1,'hidden','active',5,false),
  (:PTRIAL,:A,'Trial Three','trial',179900,'PHP',3,14,null,1,'public','active',6,false),
  (:PINTRO,:A,'Welcome Pack','class_pack',199900,'PHP',3,14,null,1,'public','active',7,false),
  (:PDROP, :A,'Single Drop-in','drop_in',105000,'PHP',1,1,null,1,'public','active',8,false),
  (:PPRIV, :A,'Single Private','class_pack',220000,'PHP',1,30,null,1,'public','active',9,false),
  (:PFREE, :A,'Gift Pack','class_pack',0,'PHP',5,30,null,1,'hidden','active',11,false),
  (:PHB,   :B,'Hidden Pack','class_pack',700000,'PHP',8,60,null,1,'hidden','active',1,false);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, visibility, status, sort_order, group_size) values
  (:PGROUP,:A,'Group of Six','group',600000,'PHP','public','active',10,6);
insert into studio_settings (studio_id, opened_on, require_waiver, intro_offer_plan_id) values
  (:A, null, false, :PINTRO), (:B, null, false, null);

insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on, offer_pct, offer_hours, offer_plan_ids,
                             goal_plan_1, goal_plan_2, goal_plan_3) values
  (:SA,:A,'Test Wrapped: Season One', current_date - 56, current_date - 1, 15, 72,
   array[:P5, :P10, :PM, :PH]::uuid[], :PH, :PM, null),
  (:SB,:B,'Year in Review', current_date - 56, current_date - 1, 20, 48, array[:PHB]::uuid[], null, null, null);

-- Classes: 1 is C2's (45 days ago), 2 is C1's (40 days ago), 3 is C1's (33), 4 is C3's (30).
select t_cls(:A, 1, 1, 45, :C2, :TA);
select t_cls(:A, 1, 2, 40, :C1, :TA);
select t_cls(:A, 1, 3, 33, :C1, :TA);
select t_cls(:A, 1, 4, 30, :C3, :TA);
select t_cls(:B, 2, 1, 30, null, :TB);

-- First-timers. Each took a first-ever class with C1 forty days ago, except F10 (C2 first) and Z1 (C3).
--  F1  a 5-class pack 5 days after                        COUNTS
--  F2  a pack at zero                                     no
--  F3  a complimentary pack                               no
--  F4  the trial plan                                     no
--  F5  the studio's intro offer plan (a class pack)       no
--  F6  a drop-in                                          no
--  F7  a single private session                           no
--  F8  a pack 2 days BEFORE the first class               no
--  F9  a pack 31 days after                               no
--  F10 first class with C2, later with C1, then a pack    COUNTS for C2, not for C1
--  F11 a monthly plan 3 days after                        COUNTS
--  F12 a group package                                    no
--  M1  Maxi, a login, no purchase                         opens her Wrapped later
--  Z1  first class with C3, no purchase                   the zero case
insert into members (id, studio_id, first_name, last_name, email, status, user_id, marketing_opt_in)
select ('f1590000-0000-0000-0000-00000000f' || lpad(n::text, 3, '0'))::uuid, :A, 'First' || n, 'Timer',
       'f159-f' || n || '@example.com', 'active', null, false
  from generate_series(1, 13) n;
insert into members (id, studio_id, first_name, last_name, email, status, user_id, marketing_opt_in) values
  (:M1,:A,'Maxi','One','f159-m1@example.com','active',:M1,true),
  (:OTH,:B,'Olli','Other','f159-oth@example.com','active',:OTH,true);
create or replace function t_f(n int) returns uuid language sql immutable as $$
  select ('f1590000-0000-0000-0000-00000000f' || lpad(n::text, 3, '0'))::uuid $$;
select t_book(:A, 1, 2, t_f(n)) from generate_series(1, 12) n where n <> 10;
select t_book(:A, 1, 1, t_f(10)); select t_book(:A, 1, 3, t_f(10));
select t_book(:A, 1, 4, t_f(13));
select t_book(:A, 1, 2, :M1); select t_book(:A, 1, 3, :M1);
select t_book(:B, 2, 1, :OTH);

create or replace function t_buy(p_member uuid, p_plan uuid, p_cents int, p_days_ago numeric, p_comp boolean default false)
returns void language sql as $$
  insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on,
                           credits_remaining, complimentary, created_at)
  select mp.studio_id, p_member, p_plan, 'active', p_cents, 'PHP', current_date - 30, current_date + 60,
         mp.credits, p_comp, now() - make_interval(secs => (p_days_ago * 86400)::double precision)
    from membership_plans mp where mp.id = p_plan $$;
select t_buy(t_f(1),  :P5,     475000, 35);
select t_buy(t_f(2),  :P5,          0, 35);
select t_buy(t_f(3),  :P5,     475000, 35, true);
select t_buy(t_f(4),  :PTRIAL, 179900, 35);
select t_buy(t_f(5),  :PINTRO, 199900, 35);
select t_buy(t_f(6),  :PDROP,  105000, 35);
select t_buy(t_f(7),  :PPRIV,  220000, 35);
select t_buy(t_f(8),  :P10,    850000, 42);
select t_buy(t_f(9),  :P10,    850000, 9);
select t_buy(t_f(10), :P10,    680000, 30);
select t_buy(t_f(11), :PM,     600000, 37);
select t_buy(t_f(12), :PGROUP, 600000, 35);
insert into device_tokens (user_id, studio_id, platform, token) values
  (:M1, :A, 'ios', 'f159-device-token-m1'), (:UC1, :A, 'ios', 'f159-device-token-c1');

create or replace function t_coach(p_coach uuid) returns jsonb language sql stable as $$
  select to_jsonb(r) from wrapped_seasons w, wrapped_coach_rows_run(w.studio_id, w.id, now()) r
   where w.studio_id = (select studio_id from instructors where id = p_coach) and r.instructor_id = p_coach $$;

-- =============================================================================
-- 1. "Bought a pack": every exclusion
-- =============================================================================
select expect_num('C1 welcomed twelve first-timers', (t_coach(:C1) ->> 'first_timers_welcomed')::int, 12);
select expect_num('C1: exactly two bought a pack (the pack 5 days after, the monthly plan 3 days after)',
  (t_coach(:C1) ->> 'first_timers_bought')::int, 2);
select expect_num('C2: the member whose first-ever class was C2''s counts for C2',
  (t_coach(:C2) ->> 'first_timers_bought')::int, 1);
select expect_num('C3: nobody bought, the count is 0', (t_coach(:C3) ->> 'first_timers_bought')::int, 0);
select expect_num('C3 still welcomed one first-timer', (t_coach(:C3) ->> 'first_timers_welcomed')::int, 1);

-- each exclusion on its own: make that one purchase a real one and the count rises by exactly one
create or replace function t_bought_if(p_sql text) returns int language plpgsql as $$
declare n int;
begin
  begin
    execute p_sql;
    n := (t_coach('f1590000-0000-0000-0000-0000000d00d1') ->> 'first_timers_bought')::int;
    raise exception 'undo' using errcode = 'P0001';
  exception when sqlstate 'P0001' then null;
  end;
  return n;
end $$;
select expect_num('a pack at zero does not count; paid above zero it would',
  t_bought_if(format('update memberships set price_cents = 475000 where member_id = %L', t_f(2))), 3);
select expect_num('a complimentary pack does not count; not complimentary it would',
  t_bought_if(format('update memberships set complimentary = false where member_id = %L', t_f(3))), 3);
select expect_num('the trial plan does not count; as a 5-class pack it would',
  t_bought_if(format('update memberships set plan_id = %L where member_id = %L', :P5, t_f(4))), 3);
select expect_num('the studio''s intro offer plan does not count, though it is a class pack; no longer the intro plan it would',
  t_bought_if(format('update studio_settings set intro_offer_plan_id = null where studio_id = %L', :A)), 3);
select expect_num('a drop-in does not count; as a pack it would',
  t_bought_if(format('update memberships set plan_id = %L where member_id = %L', :P5, t_f(6))), 3);
select expect_num('a single private session does not count; with five sessions it would',
  t_bought_if(format('update membership_plans set credits = 5 where id = %L', :PPRIV)), 3);
select expect_num('a pack bought before the first class does not count; bought after it would',
  t_bought_if(format('update memberships set created_at = now() - interval %L where member_id = %L', '39 days', t_f(8))), 3);
select expect_num('a pack bought 31 days after does not count; on day 29 it would',
  t_bought_if(format('update memberships set created_at = now() - interval %L where member_id = %L', '11 days', t_f(9))), 3);
select expect_num('a group package does not count; as a pack it would',
  t_bought_if(format('update memberships set plan_id = %L where member_id = %L', :P5, t_f(12))), 3);
select expect_num('a pack bought by a member whose first class was another coach''s never counts for the later coach',
  t_bought_if(format('update memberships set created_at = now() - interval %L where member_id = %L', '31 days', t_f(10))), 2);
select expect_num('nothing above was kept', (t_coach(:C1) ->> 'first_timers_bought')::int, 2);
select expect_true('bought on the very moment the first class starts does not count: it must be after',
  t_bought_if(format('update memberships ms set created_at = (select o.starts_at from class_occurrences o where o.id = %L) where ms.member_id = %L',
                     t_k(1, 2), t_f(1))) = 1);
select expect_true('a purchase after the as-of moment is not counted',
  (select r.first_timers_bought from wrapped_coach_rows_run(:A, :SA, now() - interval '36 days') r where r.instructor_id = :C1) = 1);

-- every other coach figure is as it was
select expect_text('C1: the other figures',
  concat_ws(' ', t_coach(:C1) ->> 'classes_taught', t_coach(:C1) ->> 'checkins_total', t_coach(:C1) ->> 'unique_members',
            t_coach(:C1) ->> 'minutes_taught', t_coach(:C1) ->> 'first_timers_returned', t_coach(:C1) ->> 'flames_lit'),
  '2 14 13 100 1 98');
select expect_text('C2: the other figures',
  concat_ws(' ', t_coach(:C2) ->> 'classes_taught', t_coach(:C2) ->> 'unique_members', t_coach(:C2) ->> 'first_timers_welcomed',
            t_coach(:C2) ->> 'first_timers_returned'), '1 1 1 1');
select expect_true('the member figures are not touched by a purchase rule: Maxi has 2 classes and 14 flames',
  (select r.classes = 2 and r.flames = 14 from wrapped_member_rows_run(:A, :SA, now()) r where r.member_id = :M1));

-- =============================================================================
-- 2. The offer sentence
-- =============================================================================
select expect_text('packs and a renewing plan together',
  wrapped_offer_phrase_run(:A, 15, array[:P5, :P10, :PM]::uuid[]),
  '15% off the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly');
select expect_text('one pack', wrapped_offer_phrase_run(:A, 15, array[:P5]::uuid[]), '15% off the 5-Class Pack');
select expect_text('two packs', wrapped_offer_phrase_run(:A, 15, array[:P10, :P5]::uuid[]), '15% off the 5-Class Pack and 10-Class Pack');
select expect_text('three packs', wrapped_offer_phrase_run(:A, 10, array[:P5, :P10, :PPRIV]::uuid[]),
  '10% off the 5-Class Pack, 10-Class Pack and Single Private');
select expect_text('a renewing plan alone is its first payment',
  wrapped_offer_phrase_run(:A, 15, array[:PM]::uuid[]), '15% off your first month of 8 Classes Monthly');
select expect_text('a yearly plan is its first year',
  wrapped_offer_phrase_run(:A, 15, array[:PM, :PY]::uuid[]),
  '15% off your first month of 8 Classes Monthly and your first year of Yearly Unlimited');
update membership_plans set billing_interval_count = 3 where id = :PY;
select expect_text('a period of more than one reads first payment',
  wrapped_offer_phrase_run(:A, 15, array[:PY]::uuid[]), '15% off your first payment of Yearly Unlimited');
update membership_plans set billing_interval_count = 1 where id = :PY;
select expect_text('a plan that cannot be bought online is never named',
  wrapped_offer_phrase_run(:A, 15, array[:P5, :P10, :PM, :PH]::uuid[]),
  '15% off the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly');
select expect_text('nothing to buy: no sentence', wrapped_offer_phrase_run(:A, 15, array[:PH]::uuid[]), '');
select expect_text('another studio''s plan is never named', wrapped_offer_phrase_run(:B, 15, array[:P5]::uuid[]), '');
select expect_text('with no percentage it is the part the ticket shows under its figure',
  wrapped_offer_phrase_run(:A, null, array[:P5, :PM]::uuid[]), 'the 5-Class Pack, and your first month of 8 Classes Monthly');
select expect_true('no em dash in any sentence', wrapped_offer_phrase_run(:A, 15, array[:P5, :P10, :PM, :PY]::uuid[]) !~ '—');
select expect_text('the plans the offer covers, in the studio''s order, without the hidden one',
  (select string_agg(o.name || ':' || o.renews::text, ', ' order by o.ord) from wrapped_offer_plans_run(:A, array[:PH, :PM, :P10, :P5]::uuid[]) o),
  '5-Class Pack:false, 10-Class Pack:false, 8 Classes Monthly:true');

-- =============================================================================
-- 3. The banner sentence
-- =============================================================================
select expect_text('the year is the season''s, the brand is the words before Wrapped',
  wrapped_title_run(:SA), 'Your ' || extract(year from current_date - 1)::int || ' Wrapped with Test is here 🎀');
select expect_text('a season name without the word takes the studio''s name',
  wrapped_title_run(:SB), 'Your ' || extract(year from current_date - 1)::int || ' Wrapped with Plain Studio is here 🎀');
update wrapped_seasons set name = 'RPC Wrapped: Season One', starts_on = date '2031-11-09', ends_on = date '2031-12-31' where id = :SB;
select expect_text('Reform''s own shape, and the year follows the season', wrapped_title_run(:SB), 'Your 2031 Wrapped with RPC is here 🎀');
update wrapped_seasons set name = 'Year in Review', starts_on = current_date - 56, ends_on = current_date - 1 where id = :SB;
select expect_true('no season, no sentence', wrapped_title_run('f1590000-0000-0000-0000-00000000dead') is null);

-- =============================================================================
-- 4. Draft: nothing for anyone
-- =============================================================================
select expect_text('draft: Home has nothing', t_as(:M1, format('select coalesce(my_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: the coach home has nothing',
  t_as(:UC1, format('select coalesce(my_coach_wrapped_home(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: opening starts nothing', t_as(:M1, format('select coalesce(my_wrapped_open(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');

-- =============================================================================
-- 5. Published: the ticket, the started offer, the plans-page card
-- =============================================================================
select expect_text('the owner publishes', t_as(:UOWNER, format('select (wrapped_set_status(%L, %L, false)) ->> %L', :SA, 'publish', 'status')), 'published');
select expect_text('the member banner sentence', t_as(:M1, format('select my_wrapped_home(%L) ->> %L', :A, 'title')), wrapped_title_run(:SA));
select expect_text('the member push title is the same sentence',
  (select o.payload ->> 'title' from push_outbox o where o.user_id = :M1 and o.payload ->> 'url' like '%/wrapped'), wrapped_title_run(:SA));
select expect_true('the push message keeps its wording',
  (select o.payload ->> 'body' = 'Maxi, you completed 2 classes this season. Open your Wrapped.'
     from push_outbox o where o.user_id = :M1 and o.payload ->> 'url' like '%/wrapped'));
select expect_true('the member email is not changed by the title',
  (select r.subject = 'Maxi, open your year-end Wrapped with Pack Studio' and r.html_body not like '%is here 🎀%'
     from notifications n, render_notification(n.id) r where n.member_id = :M1 and n.template_key = 'wrapped_ready'));

select set_config('t.sell', t_as(:M1, format('select my_wrapped_selling(%L)::text', :A)), false);
select expect_text('before opening, the ticket names what the offer covers',
  current_setting('t.sell')::jsonb -> 'offer' ->> 'covers',
  'the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly');
select expect_true('the hidden plan is not among the ticket''s plans',
  current_setting('t.sell')::jsonb -> 'offer' -> 'plans' = '["5-Class Pack", "10-Class Pack", "8 Classes Monthly"]'::jsonb
  and not (current_setting('t.sell')::jsonb -> 'offer' -> 'plan_ids') ? 'f1590000-0000-0000-0000-0000000000e5');
select expect_true('the goal mapped to a plan that cannot be bought carries no plan; the buyable one does',
  (current_setting('t.sell')::jsonb -> 'goal' -> 0 ->> 'plan_id') is null
  and (current_setting('t.sell')::jsonb -> 'goal' -> 1 ->> 'plan_id') = 'f1590000-0000-0000-0000-0000000000e3'
  and (current_setting('t.sell')::jsonb -> 'goal' -> 1 ->> 'plan_name') = '8 Classes Monthly');

select set_config('t.open', t_as(:M1, format('select my_wrapped_open(%L)::text', :A)), false);
select expect_true('opening starts the offer', (current_setting('t.open')::jsonb -> 'offer' ->> 'started')::boolean);
select expect_text('the started offer stores the sentence',
  (select w.offer_line from wrapped_offers w where w.member_id = :M1),
  '15% off the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly');
select expect_true('the started offer and its code cover only the plans on sale online',
  (select w.plan_ids = array[:P5, :P10, :PM]::uuid[] and b.plan_ids = array[:P5, :P10, :PM]::uuid[]
     from wrapped_offers w join discount_code_batches b on b.id = w.batch_id where w.member_id = :M1));
select expect_text('the plans-page card reads the same sentence from the unchanged offer reader',
  first_class_offer_live_run(:M1, now()) ->> 'offer_line',
  '15% off the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly');
select expect_text('and it is the Wrapped offer', first_class_offer_live_run(:M1, now()) ->> 'source', 'wrapped');
select expect_text('the ticket of a started offer says the same',
  current_setting('t.open')::jsonb -> 'offer' ->> 'covers',
  'the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly');
select expect_true('the list price of the plans is untouched',
  (select bool_and(mp.price_cents = v.c) from (values (:P5::uuid, 475000), (:P10, 850000), (:PM, 600000)) v(id, c)
     join membership_plans mp on mp.id = v.id));
select expect_true('the code takes 15 percent off the monthly plan once: the plan''s own price is what renews',
  (select b.pct = 15 and b.kind = 'offer' from discount_code_batches b join wrapped_offers w on w.batch_id = b.id where w.member_id = :M1)
  and (select mp.price_cents from membership_plans mp where mp.id = :PM) = 600000);
select expect_num('opening twice starts one offer',
  (select count(*) from wrapped_offers w where w.member_id = :M1
     and t_as(:M1, format('select my_wrapped_open(%L)::text', :A)) is not null), 1);

-- a plan taken off sale after the offer started is no longer named
update membership_plans set visibility = 'hidden' where id = :P10;
select expect_text('a plan taken off sale later drops out of the ticket',
  t_as(:M1, format('select my_wrapped_selling(%L) -> %L ->> %L', :A, 'offer', 'covers')),
  'the 5-Class Pack, and your first month of 8 Classes Monthly');
update membership_plans set visibility = 'hidden' where id in (:P5, :PM);
select expect_text('with nothing left to buy the started ticket is no longer live',
  t_as(:M1, format('select my_wrapped_selling(%L) -> %L ->> %L', :A, 'offer', 'live')), 'false');
select expect_text('and the email offer line is empty', wrapped_offer_line_run(:SA), '');
select expect_num('and nobody is promised a ticket', (select count(*) from wrapped_offer_members_run(:A, :SA)), 0);
update membership_plans set visibility = 'public' where id in (:P5, :P10, :PM);
select expect_true('back on sale, the offer line returns', wrapped_offer_line_run(:SA) like 'A Wrapped-only 15\% off is waiting inside.%');

-- =============================================================================
-- 6. Nothing can be bought: no ticket, no offer line, no offer started
-- =============================================================================
select expect_text('the other studio''s only ticked plan is hidden: no offer line', wrapped_offer_line_run(:SB), '');
select expect_text('the other owner publishes', t_as(:UOWNERB, format('select (wrapped_set_status(%L, %L, false)) ->> %L', :SB, 'publish', 'status')), 'published');
select expect_text('no ticket before opening',
  t_as(:OTH, format('select coalesce((my_wrapped_selling(%L) -> %L)::text, %L)', :B, 'offer', 'NONE')), 'null');
select expect_text('opening starts no offer',
  t_as(:OTH, format('select coalesce((my_wrapped_open(%L) -> %L)::text, %L)', :B, 'offer', 'NONE')), 'null');
select expect_num('no offer row, no code', (select count(*) from wrapped_offers w where w.studio_id = :B)
  + (select count(*) from discount_code_batches b where b.studio_id = :B), 0);
select expect_true('the queued email has no offer box',
  (select r.html_body not like '%data-gift="box"%' from notifications n, render_notification(n.id) r
    where n.member_id = :OTH and n.template_key like 'wrapped_ready%'));
select expect_text('this studio''s banner sentence takes the studio name',
  t_as(:OTH, format('select my_wrapped_home(%L) ->> %L', :B, 'title')),
  'Your ' || extract(year from current_date - 1)::int || ' Wrapped with Plain Studio is here 🎀');

-- =============================================================================
-- 7. The coach side says the same sentence
-- =============================================================================
select expect_text('the owner publishes to coaches',
  t_as(:UOWNER, format('select (wrapped_coach_set_status(%L, %L, false)) ->> %L', :SA, 'publish', 'coach_status')), 'published');
select expect_text('the coach banner sentence is the member sentence',
  t_as(:UC1, format('select my_coach_wrapped_home(%L) ->> %L', :A, 'title')), wrapped_title_run(:SA));
select expect_text('the coach push title is the same sentence',
  (select o.payload ->> 'title' from push_outbox o where o.user_id = :UC1 and o.payload ->> 'url' like '%/instructor/wrapped'),
  wrapped_title_run(:SA));
select expect_true('the coach push message keeps its wording',
  (select o.payload ->> 'body' = 'Quilla, you taught 2 classes this season. Open your Wrapped.'
     from push_outbox o where o.user_id = :UC1 and o.payload ->> 'url' like '%/instructor/wrapped'));
select expect_text('the notice in the coach''s list carries the sentence',
  (select n.payload ->> 'wrapped_title' from notifications n where n.user_id = :UC1 and n.template_key = 'wrapped_coach_ready'),
  wrapped_title_run(:SA));
select expect_true('the coach email subject is not changed',
  (select r.subject = 'Quilla, open your year-end Wrapped with Pack Studio'
     from notifications n, render_notification(n.id) r where n.user_id = :UC1 and n.template_key = 'wrapped_coach_ready'));
select expect_true('the coach card carries the honest count',
  t_as(:UC1, format('select my_coach_wrapped(%L) -> %L ->> %L', :A, 'figures', 'first_timers_bought')) = '2');
select expect_true('both push templates take the one sentence as their title and keep their message',
  (select count(*) = 2 from notification_templates where key in ('wrapped_ready_push', 'wrapped_coach_ready_push')
      and subject = '{wrapped_title}' and text_body like '%Open your Wrapped.'));

-- =============================================================================
-- 8. Grants and the anon surface
-- =============================================================================
select expect_true('the three new helpers are closed to every client role',
  not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('wrapped_offer_plans_run', 'wrapped_offer_phrase_run', 'wrapped_title_run')
      and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))));
select expect_text('a member cannot ask for the sentence directly',
  t_as(:M1, format('select wrapped_offer_phrase_run(%L, 15, array[%L]::uuid[])', :A, :P5)), 'ERR 42501');
select expect_text('nor for the coach figures', t_as(:M1, format('select count(*) from wrapped_coach_rows_run(%L, %L, now())', :A, :SA)), 'ERR 42501');
select expect_text('anon: no home', t_anon(format('select my_wrapped_home(%L)::text', :A)), 'ERR 42501');
select expect_text('anon: no open', t_anon(format('select my_wrapped_open(%L)::text', :A)), 'ERR 42501');
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('signed-in people still reach exactly twenty-four Wrapped functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')), 24);
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_6c_test: all checks passed'; end $$;
