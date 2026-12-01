-- =============================================================================
-- Decision 124: members change, cancel or freeze a recurring membership.
-- UUID space: 1240
--
-- Cancel and undo; a switch takes effect only at the period end (no second
-- membership, no payment); the rescue shows once; +1 class lands on the next
-- period only after renewal; freeze limits (60 days, start within 14 days, once
-- per 6 months), the renewal date arithmetic, early unfreeze, bookings inside
-- the freeze cancelled with the credit back, the seat cap kept, the sold count
-- unchanged, the frozen row in the 122 breakdown; drop-ins, packs, intro offers,
-- private packs and complimentary never qualify; staff undo; a staff freeze now
-- ends by itself; no renewal reminder after a cancel.
-- =============================================================================
\set A     '''12400000-0000-0000-0000-000000000001'''
\set LIM   '''12400000-0000-0000-0000-000000000101'''
\set FOUND '''12400000-0000-0000-0000-000000000102'''
\set UNL   '''12400000-0000-0000-0000-000000000103'''
\set PACK  '''12400000-0000-0000-0000-000000000104'''
\set DROP  '''12400000-0000-0000-0000-000000000105'''
\set TRIAL '''12400000-0000-0000-0000-000000000106'''
\set PRIV  '''12400000-0000-0000-0000-000000000107'''
\set OCC1  '''12400000-0000-0000-0000-0000000c0001'''
\set OCC2  '''12400000-0000-0000-0000-0000000c0002'''
\set M1    '''12400000-0000-0000-0000-00000000a001'''
\set M2    '''12400000-0000-0000-0000-00000000a002'''
\set M3    '''12400000-0000-0000-0000-00000000a003'''
\set M4    '''12400000-0000-0000-0000-00000000a004'''
\set M5    '''12400000-0000-0000-0000-00000000a005'''
\set M6    '''12400000-0000-0000-0000-00000000a006'''
\set U1    '''12400000-0000-0000-0000-0000000000e1'''
\set U2    '''12400000-0000-0000-0000-0000000000e2'''
\set UO    '''12400000-0000-0000-0000-0000000000f1'''
\set UD    '''12400000-0000-0000-0000-0000000000f2'''

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want::text,'null'), coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_raises(label text, sql text, code text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL  %  expected %, nothing raised', label, code;
exception when others then
  if sqlstate = code then raise notice 'PASS  %  (got %)', label, code;
  else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if;
end $$;
-- Act as a login (member or staff) for one call.
create or replace function as_user(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, false);
  perform set_config('request.jwt.claim.sub', uid::text, false);
end $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values (:U1), (:U2), (:UO), (:UD);
insert into profiles (id, email) values
  (:U1,'1240-m1@example.com'), (:U2,'1240-m2@example.com'),
  (:UO,'1240-owner@example.com'), (:UD,'1240-desk@example.com');
insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Change A','change-a','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, seat_caps_enabled) values (:A, false, true);
insert into locations (id, studio_id, name, is_primary) values
  ('12400000-0000-0000-0000-00000000000a',:A,'Main',true);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('12400000-0000-0000-0000-0000000005f1',:A,:UO,'1240-owner@example.com','owner'),
  ('12400000-0000-0000-0000-0000000005f2',:A,:UD,'1240-desk@example.com','front_desk');

insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval,
                              credits_per_period, freeze_allowed, max_freeze_days, visibility, status,
                              max_active_members, max_sold) values
  (:LIM,  :A,'8 Classes Monthly','recurring',600000,'PHP','month',8,   true,60,'public','active',null,null),
  (:FOUND,:A,'Founding Unlimited','recurring',890000,'PHP','month',null,true,60,'public','active',20,20),
  (:UNL,  :A,'Unlimited Monthly','recurring',1050000,'PHP','month',null,false,null,'public','active',null,null);
update membership_plans set rescue_offer = 'freeze' where id = :FOUND;
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  (:PACK, :A,'10-Class Pack','class_pack',680000,'PHP',10,60,'public','active'),
  (:DROP, :A,'Drop-in','drop_in',105000,'PHP',1,30,'public','active'),
  (:TRIAL,:A,'Intro Offer','trial',179900,'PHP',3,14,'public','active');
insert into private_session_types (id, studio_id, name, people, price_cents, coach_pay_cents, duration_min)
values ('12400000-0000-0000-0000-0000000005e1',:A,'1:1',1,250000,100000,50);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days,
                              visibility, status, private_pack, private_session_type_id) values
  (:PRIV,:A,'1:1 Pack','class_pack',900000,'PHP',4,60,'public','active',true,'12400000-0000-0000-0000-0000000005e1');

insert into members (id, studio_id, first_name, last_name, email, status, user_id) values
  (:M1,:A,'Lim','One','1240-ms1@example.com','active',:U1),
  (:M2,:A,'Found','Two','1240-ms2@example.com','active',:U2),
  (:M3,:A,'Unl','Three','1240-ms3@example.com','active',null),
  (:M4,:A,'Pack','Four','1240-ms4@example.com','active',null),
  (:M5,:A,'Comp','Five','1240-ms5@example.com','active',null),
  (:M6,:A,'Staff','Freeze','1240-ms6@example.com','active',null);

insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('12400000-0000-0000-0000-0000000000c1',:A,'Reformer',50,6);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('12400000-0000-0000-0000-00000000b0a1',:A,'12400000-0000-0000-0000-00000000000a','Room 1',6),
  ('12400000-0000-0000-0000-00000000b0a2',:A,'12400000-0000-0000-0000-00000000000a','Room 2',6);

-- Plans held (activate_purchase writes the period).
select activate_purchase(:A, :M1, :LIM,   600000, 'PHP') as _;
select activate_purchase(:A, :M2, :FOUND, 890000, 'PHP') as _;
select activate_purchase(:A, :M3, :UNL,  1050000, 'PHP') as _;
select activate_purchase(:A, :M4, :PACK,  680000, 'PHP') as _;
select activate_purchase(:A, :M4, :DROP,  105000, 'PHP') as _;
select activate_purchase(:A, :M4, :TRIAL, 179900, 'PHP') as _;
select activate_purchase(:A, :M4, :PRIV,  900000, 'PHP') as _;
select activate_purchase(:A, :M5, :UNL,        0, 'PHP') as _;
update memberships set complimentary = true where member_id = :M5;
select activate_purchase(:A, :M6, :LIM,   600000, 'PHP') as _;

create temp table ms as
  select member_id, plan_id, id from memberships where studio_id = :A;
create or replace function msid(p_member uuid, p_plan uuid) returns uuid language sql as $$
  select id from memberships where member_id = p_member and plan_id = p_plan $$;

-- A class booked 8 days out (inside a freeze from day 5), on M2's founding plan.
insert into class_occurrences (id, studio_id, class_type_id, room_id, location_id, name, starts_at, ends_at, capacity, status)
values (:OCC1,:A,'12400000-0000-0000-0000-0000000000c1','12400000-0000-0000-0000-00000000b0a1','12400000-0000-0000-0000-00000000000a','Reformer Flow',
        (date_trunc('day', now() at time zone 'Asia/Manila') + interval '8 days 9 hours') at time zone 'Asia/Manila',
        (date_trunc('day', now() at time zone 'Asia/Manila') + interval '8 days 9 hours 50 minutes') at time zone 'Asia/Manila', 6, 'scheduled'),
       (:OCC2,:A,'12400000-0000-0000-0000-0000000000c1','12400000-0000-0000-0000-00000000b0a2','12400000-0000-0000-0000-00000000000a','Reformer Burn',
        (date_trunc('day', now() at time zone 'Asia/Manila') + interval '3 days 9 hours') at time zone 'Asia/Manila',
        (date_trunc('day', now() at time zone 'Asia/Manila') + interval '3 days 9 hours 50 minutes') at time zone 'Asia/Manila', 6, 'scheduled');
insert into bookings (id, studio_id, member_id, occurrence_id, status, payment_source, membership_id)
values ('12400000-0000-0000-0000-0000000b0001',:A,:M2,:OCC1,'booked','membership', msid(:M2,:FOUND)),
       ('12400000-0000-0000-0000-0000000b0002',:A,:M2,:OCC2,'booked','membership', msid(:M2,:FOUND));
update class_occurrences set booked_count = 1 where id in (:OCC1, :OCC2);

-- =============================================================================
-- 1. Scope: only a paid recurring membership.
-- =============================================================================
select expect_true('drop-in, pack, intro and private pack are not eligible',
  not plan_change_eligible(msid(:M4,:DROP)) and not plan_change_eligible(msid(:M4,:PACK))
  and not plan_change_eligible(msid(:M4,:TRIAL)) and not plan_change_eligible(msid(:M4,:PRIV)));
select expect_true('a complimentary recurring membership is not eligible', not plan_change_eligible(msid(:M5,:UNL)));
select expect_true('a paid recurring membership is eligible', plan_change_eligible(msid(:M1,:LIM)));
select expect_text('the run refuses a pack as not_eligible',
  plan_change_run(msid(:M4,:PACK), 'cancel', '{}', 'member')->>'reason', 'not_eligible');
select expect_true('options for a pack-only member are not eligible',
  not (member_plan_change_options(:M4)->>'eligible')::boolean);
select expect_true('options for a complimentary member are not eligible',
  not (member_plan_change_options(:M5)->>'eligible')::boolean);

-- =============================================================================
-- 2. Guards: only the member, and staff undo is manager-up.
-- =============================================================================
set role authenticated;
select as_user(:U2);
select expect_raises('a member cannot change another member''s plan',
  format('select member_plan_change(%L, %L)', msid(:M1,:LIM), 'cancel'), 'PT403');
select as_user(:UD);
select expect_raises('front desk cannot undo a member''s plan change',
  format('select staff_plan_change(%L, %L)', msid(:M1,:LIM), 'undo_cancel'), 'PT403');
reset role;

-- =============================================================================
-- 3. Cancel, undo, and the end as asked.
-- =============================================================================
set role authenticated;
select as_user(:U1);
select expect_true('the member cancels', (member_plan_change(msid(:M1,:LIM), 'cancel', '{"reason":"Too pricey"}')->>'ok')::boolean);
select expect_text('a second cancel is already_cancelling',
  member_plan_change(msid(:M1,:LIM), 'cancel')->>'reason', 'already_cancelling');
reset role;
select expect_true('cancel_at_period_end is set, with the reason',
  (select cancel_at_period_end and cancel_reason = 'Too pricey' from memberships where id = msid(:M1,:LIM)));
select expect_num('one plan_cancel_confirmed queued',
  (select count(*) from notifications where member_id = :M1 and template_key = 'plan_cancel_confirmed'), 1);
select expect_num('one audit row', (select count(*) from audit_logs where entity_id = msid(:M1,:LIM) and action = 'membership.cancel_requested'), 1);
select expect_true('the Journey shows the cancel',
  exists (select 1 from member_activity(:M1, current_date - 60, current_date + 60) where kind = 'plan_change' and title like 'Asked to stop%' and detail = 'Too pricey'));
select expect_true('the plan stays active until the period end', (select status = 'active' from memberships where id = msid(:M1,:LIM)));
select expect_true('Cancelling and frozen lists it', exists (select 1 from staff_plan_changes(:A) where member_id = :M1 and kind = 'cancelling'));

-- No renewal reminder after a cancel.
update memberships set current_period_end = now() + interval '3 days', renews_on = studio_today(:A) + 3, auto_renew = false where id = msid(:M1,:LIM);
select sweep_membership_expiring() as _;
select expect_num('no membership_expiring for a cancelling plan',
  (select count(*) from notifications where member_id = :M1 and template_key = 'membership_expiring'), 0);

-- Staff undo (manager), then the member cancels again.
set role authenticated;
select as_user(:UO);
select expect_true('the owner undoes the cancel', (staff_plan_change(msid(:M1,:LIM), 'undo_cancel')->>'ok')::boolean);
reset role;
select expect_true('undo clears the flag', (select not cancel_at_period_end from memberships where id = msid(:M1,:LIM)));
select sweep_membership_expiring() as _;
select expect_num('after the undo the reminder is sent again',
  (select count(*) from notifications where member_id = :M1 and template_key = 'membership_expiring'), 1);

select plan_change_run(msid(:M1,:LIM), 'cancel', '{}', 'member') as _;
-- The period ends.
update memberships set current_period_end = now() - interval '1 minute', renews_on = studio_today(:A) where id = msid(:M1,:LIM);
select sweep_membership_periods() as _;
select expect_text('at the period end it is cancelled, not past due',
  (select status::text from memberships where id = msid(:M1,:LIM)), 'cancelled');
select expect_true('the Journey shows it ended as asked',
  exists (select 1 from member_activity(:M1, current_date - 60, current_date + 60) where kind = 'plan_change' and title like '%ended, as asked'));

-- =============================================================================
-- 4. Switch: only at the period end, no second membership, no payment.
-- =============================================================================
select expect_true('M6 switches to the pack',
  (plan_change_run(msid(:M6,:LIM), 'switch', jsonb_build_object('plan_id', :PACK), 'member')->>'ok')::boolean);
select expect_num('no new membership at the switch', (select count(*) from memberships where member_id = :M6), 1);
select expect_num('no payment at the switch', (select count(*) from payments where member_id = :M6), 0);
select expect_num('one plan_switch_confirmed', (select count(*) from notifications where member_id = :M6 and template_key = 'plan_switch_confirmed'), 1);
select expect_text('a switch to a private pack is refused',
  plan_change_run(msid(:M6,:LIM), 'switch', jsonb_build_object('plan_id', :PRIV), 'member')->>'reason', 'plan_not_available');
select expect_true('still active before the end', (select status = 'active' from memberships where id = msid(:M6,:LIM)));
update memberships set current_period_end = now() - interval '1 minute', renews_on = studio_today(:A) where id = msid(:M6,:LIM);
select sweep_membership_periods() as _;
select expect_text('the old plan ends at the period end', (select status::text from memberships where id = msid(:M6,:LIM)), 'cancelled');
select expect_text('My plan offers the new plan to buy',
  member_plan_change_options(:M6)->'ended_switch'->>'plan_name', '10-Class Pack');

-- =============================================================================
-- 5. Rescue: shown once; the offer by plan.
-- =============================================================================
select expect_true('the rescue shows the first time', (plan_change_run(msid(:M2,:FOUND), 'rescue_seen', '{}', 'member')->>'show')::boolean);
select expect_true('and never again', not (plan_change_run(msid(:M2,:FOUND), 'rescue_seen', '{}', 'member')->>'show')::boolean);
select expect_text('Founding offers a freeze', plan_rescue_kind(:FOUND), 'freeze');
select expect_text('an unlimited plan with no freeze offers nothing', plan_rescue_kind(:UNL), 'none');
select expect_text('a limited plan offers a free class', plan_rescue_kind(:LIM), 'free_class');
select expect_num('the founding sold cap is in the options', (member_plan_change_options(:M2)->>'sold_cap')::int, 20);

-- +1 class lands only after renewal (a fresh limited membership for M1).
select activate_purchase(:A, :M1, :LIM, 600000, 'PHP') as _;
create temp table m1b as select id from memberships where member_id = :M1 and status = 'active';
select expect_true('the member takes the free class',
  (plan_change_run((select id from m1b), 'rescue_free_class', '{}', 'member')->>'ok')::boolean);
select expect_num('nothing added before renewal', (select credits_remaining from memberships where id = (select id from m1b)), 8);
select expect_num('one rescue_accepted', (select count(*) from notifications where member_id = :M1 and template_key = 'rescue_accepted'), 1);
select advance_membership_period_run((select id from m1b)) as _;
select expect_num('after renewal: 8 + 1 classes', (select credits_remaining from memberships where id = (select id from m1b)), 9);
select expect_true('the pending flag is cleared', (select not rescue_free_class_pending from memberships where id = (select id from m1b)));
select advance_membership_period_run((select id from m1b)) as _;
select expect_num('the next renewal is back to 8', (select credits_remaining from memberships where id = (select id from m1b)), 8);

-- =============================================================================
-- 6. Freeze limits and arithmetic.
-- =============================================================================
create temp table f0 as
  select id, renews_on, current_period_end, studio_today(:A) as today from memberships where id = msid(:M2,:FOUND);
select expect_text('a start today is refused', plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', (select today from f0), 'return', (select today from f0) + 10), 'member')->>'reason', 'start_window');
select expect_text('a start 15 days out is refused', plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', (select today from f0) + 15, 'return', (select today from f0) + 20), 'member')->>'reason', 'start_window');
select expect_text('61 days is too long', plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', (select today from f0) + 1, 'return', (select today from f0) + 62), 'member')->>'reason', 'too_long');
select expect_text('a return on the start day is refused', plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', (select today from f0) + 2, 'return', (select today from f0) + 2), 'member')->>'reason', 'return_before_start');
select expect_text('a plan that cannot freeze is refused', plan_change_run(msid(:M3,:UNL), 'freeze',
  jsonb_build_object('start', (select today from f0) + 1, 'return', (select today from f0) + 5), 'member')->>'reason', 'freeze_not_allowed');

create temp table seats0 as select plan_seats_taken(:FOUND) as seats, plan_sold_count_run(:FOUND) as sold;
-- Freeze from day 5 to day 25 (20 days), from the rescue.
select expect_true('the freeze is set', (plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', (select today from f0) + 5, 'return', (select today from f0) + 25, 'from_rescue', true), 'member')->>'ok')::boolean);
select expect_true('renews_on moves by the freeze length',
  (select ms.renews_on = f.renews_on + 20 from memberships ms, f0 f where ms.id = f.id));
select expect_true('the period end moves with it, the same local hour',
  (select (ms.current_period_end at time zone 'Asia/Manila') = (f.current_period_end at time zone 'Asia/Manila') + interval '20 days'
     from memberships ms, f0 f where ms.id = f.id));
select expect_text('the class inside the freeze is cancelled', (select status::text from bookings where id = '12400000-0000-0000-0000-0000000b0001'), 'cancelled');
select expect_true('cancelled on time, not late',
  (select not coalesce(is_late_cancel, false) from bookings where id = '12400000-0000-0000-0000-0000000b0001'));
select expect_text('the class before the freeze stays booked', (select status::text from bookings where id = '12400000-0000-0000-0000-0000000b0002'), 'booked');
select expect_true('the seat cap still counts the place', (select plan_seats_taken(:FOUND) = seats from seats0));
select expect_true('the sold count is unchanged', (select plan_sold_count_run(:FOUND) = sold from seats0));
select expect_num('membership_frozen sent once', (select count(*) from notifications where member_id = :M2 and template_key = 'membership_frozen'), 1);
select expect_true('the rescue acceptance is on the Journey',
  exists (select 1 from member_activity(:M2, current_date - 60, current_date + 60) where kind = 'plan_change' and title = 'Froze instead of cancelling'));
select expect_text('a second freeze while one is set is refused', plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', (select today from f0) + 1, 'return', (select today from f0) + 3), 'member')->>'reason', 'already_frozen');

-- Change the return date: +5 days moves the renewal +5 more.
select expect_true('the return date changes', (plan_change_run(msid(:M2,:FOUND), 'change_return',
  jsonb_build_object('return', (select today from f0) + 30), 'member')->>'ok')::boolean);
select expect_true('renews_on now moved by 25',
  (select ms.renews_on = f.renews_on + 25 from memberships ms, f0 f where ms.id = f.id));

-- Call it off before it starts: everything comes back, and freezing is allowed again.
select expect_true('the scheduled freeze is called off', (plan_change_run(msid(:M2,:FOUND), 'unfreeze', '{}', 'member')->>'ok')::boolean);
select expect_true('renews_on is back where it was',
  (select ms.renews_on = f.renews_on and ms.freeze_start is null from memberships ms, f0 f where ms.id = f.id));

-- Freeze again, start it (as if the start date came), then come back early.
select plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', (select today from f0) + 1, 'return', (select today from f0) + 21), 'member') as _;
update memberships set freeze_start = studio_today(:A) - 5, member_freeze_last_start = studio_today(:A) - 5
 where id = msid(:M2,:FOUND);
-- (the period moved +20 at the freeze; the simulated start does not move it)
select sweep_membership_periods() as _;
select expect_text('the sweep starts the freeze', (select status::text from memberships where id = msid(:M2,:FOUND)), 'frozen');
select expect_true('the 122 breakdown shows it frozen',
  (select frozen from member_live_plans(:M2) where membership_id = msid(:M2,:FOUND)));
select expect_true('options say it is running', (member_plan_change_options(:M2)->'freeze'->>'running')::boolean);
select expect_true('back early', (plan_change_run(msid(:M2,:FOUND), 'unfreeze', '{}', 'member')->>'ok')::boolean);
-- return was today+21, back today: 21 unused days come off the +20 shift, so -1.
select expect_true('the renewal moves by the days actually frozen',
  (select ms.renews_on = f.renews_on + 20 - 21 from memberships ms, f0 f where ms.id = f.id));
select expect_true('active again, 5 frozen days recorded',
  (select status = 'active' and freeze_days_used = 5 from memberships where id = msid(:M2,:FOUND)));
select expect_text('a new freeze inside 6 months is refused', plan_change_run(msid(:M2,:FOUND), 'freeze',
  jsonb_build_object('start', studio_today(:A) + 1, 'return', studio_today(:A) + 5), 'member')->>'reason', 'freeze_recent');

-- =============================================================================
-- 7. A staff freeze ends by itself on its date.
-- =============================================================================
-- M6's limited plan was cancelled by its switch above; use a fresh one.
select activate_purchase(:A, :M6, :LIM, 600000, 'PHP') as _;
create temp table m6b as select id from memberships where member_id = :M6 and status = 'active' order by created_at desc limit 1;
update memberships set status = 'frozen', freeze_start = studio_today(:A) - 10, freeze_end = studio_today(:A) - 1,
       freeze_by_member = false where id = (select id from m6b);
select sweep_membership_periods() as _;
select expect_text('a staff freeze past its end is active again', (select status::text from memberships where id = (select id from m6b)), 'active');
select expect_true('and its freeze dates are cleared', (select freeze_start is null from memberships where id = (select id from m6b)));

-- Every email that queued renders with nothing left over.
do $$
declare r record; o record;
begin
  for r in select id, template_key from notifications
            where studio_id = '12400000-0000-0000-0000-000000000001'
              and template_key in ('plan_cancel_confirmed','plan_switch_confirmed','membership_frozen','rescue_accepted')
  loop
    select * into o from render_notification(r.id);
    if position('{' in coalesce(o.text_body,'')) > 0 or position('{' in coalesce(o.subject,'')) > 0 then
      raise exception 'FAIL  % left a token: %', r.template_key, o.text_body;
    end if;
    if position(chr(8212) in coalesce(o.text_body,'') || coalesce(o.subject,'')) > 0 then
      raise exception 'FAIL  % has an em dash', r.template_key;
    end if;
  end loop;
  raise notice 'PASS  every plan-change email renders, no token left, no em dash';
end $$;

-- The anon surface is untouched.
select expect_num('anon surface is exactly sixteen',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not in ('as_user','msid')), 16);

select 'plan_change_test: ALL PASSED' as result;
