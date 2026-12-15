-- =============================================================================
-- Decisions 144 and 145 (migration 20260834380000)
-- =============================================================================
-- UUID space d145. A complimentary member books with no reservation fee and
-- keeps their free class; a staff member or coach with no such plan (145 (a))
-- and a new member get the fee; an uncovered
-- class follows the normal rules; a creator tryout plan changes nothing; the
-- waiver flag is on until signed; anon stays sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %  (got true)', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;


create or replace function act_as(p text) returns void language sql as $$
  select set_config('request.jwt.claims',
    case when p is null then '' else json_build_object('sub', 'd1450000-0000-0000-0000-00000000' || lpad(p, 4, '0'), 'role', 'authenticated')::text end, false); $$;

insert into auth.users (id) values ('d1450000-0000-0000-0000-0000000000a1'), ('d1450000-0000-0000-0000-0000000000b1'), ('d1450000-0000-0000-0000-0000000000b2'), ('d1450000-0000-0000-0000-0000000000b3'), ('d1450000-0000-0000-0000-0000000000b4'), ('d1450000-0000-0000-0000-0000000000b5'), ('d1450000-0000-0000-0000-0000000000b6'), ('d1450000-0000-0000-0000-0000000000b7'), ('d1450000-0000-0000-0000-0000000000b8');
insert into profiles (id, email) select id, id::text || '@example.com' from auth.users where id::text like 'd1450000%';
insert into studios (id, name, slug, timezone, currency, status) values ('d1450000-0000-0000-0000-000000000001','Comp A','d145-s','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, free_first_class_enabled, require_waiver, cancellation_cutoff_minutes,
  free_first_reservation_fee_cents, free_first_reservation_from) values ('d1450000-0000-0000-0000-000000000001', true, false, 720, 50000, '2020-01-01');
insert into locations (id, studio_id, name, is_primary) values ('d1450000-0000-0000-0000-00000000000a','d1450000-0000-0000-0000-000000000001','Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values ('d1450000-0000-0000-0000-00000000000b','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-00000000000a','Room',6);
insert into studio_staff (studio_id, user_id, email, role, status) values
  ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000a1','d145-a1@example.com','owner','active'),
  ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b4','d145-b4@example.com','manager','active'),
  ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b7','d145-b7@example.com','manager','removed');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('d1450000-0000-0000-0000-0000000005b8','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b8','d145-b8@example.com','instructor','active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('d1450000-0000-0000-0000-0000000006b8','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000005b8','Coach Eight','active');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values

  ('d1450000-0000-0000-0000-000000000fb1','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b1','New','D145b1','d145-b1@example.com','lead'),
  ('d1450000-0000-0000-0000-000000000fb2','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b2','Comp','D145b2','d145-b2@example.com','active'),
  ('d1450000-0000-0000-0000-000000000fb3','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b3','Part','D145b3','d145-b3@example.com','active'),
  ('d1450000-0000-0000-0000-000000000fb4','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b4','Desk','D145b4','d145-b4@example.com','lead'),
  ('d1450000-0000-0000-0000-000000000fb5','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b5','Maker','D145b5','d145-b5@example.com','active'),
  ('d1450000-0000-0000-0000-000000000fb6','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b6','Other','D145b6','d145-b6@example.com','active'),
  ('d1450000-0000-0000-0000-000000000fb7','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b7','Gone','D145b7','d145-b7@example.com','lead'),
  ('d1450000-0000-0000-0000-000000000fb8','d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-0000000000b8','Coach','D145b8','d145-b8@example.com','lead');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('d1450000-0000-0000-0000-0000000000c1','d1450000-0000-0000-0000-000000000001','Sculpt',50,6), ('d1450000-0000-0000-0000-0000000000c2','d1450000-0000-0000-0000-000000000001','Burn',50,6);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status, restrictions, billing_interval) values
  ('d1450000-0000-0000-0000-0000000000d1','d1450000-0000-0000-0000-000000000001','Complimentary Team','recurring',0,'PHP',null,'staff_only','active','{}','month'),
  ('d1450000-0000-0000-0000-0000000000d2','d1450000-0000-0000-0000-000000000001','Sculpt only','recurring',0,'PHP',null,'hidden','active','{"class_type_ids":["d1450000-0000-0000-0000-0000000000c1"]}','month'),
  ('d1450000-0000-0000-0000-0000000000d3','d1450000-0000-0000-0000-000000000001','Tryout','class_pack',0,'PHP',1,'hidden','active','{"creator_campaign_id":"d1450000-0000-0000-0000-0000000000ee"}',null),
  ('d1450000-0000-0000-0000-0000000000d4','d1450000-0000-0000-0000-000000000001','Unlimited','recurring',900000,'PHP',null,'public','active','{}','month');
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, complimentary, credits_remaining) values
  ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-000000000fb2','d1450000-0000-0000-0000-0000000000d1','active',0,'PHP',current_date - 1,true,null),
  ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-000000000fb3','d1450000-0000-0000-0000-0000000000d2','active',0,'PHP',current_date - 1,true,null),
  ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-000000000fb5','d1450000-0000-0000-0000-0000000000d3','active',0,'PHP',current_date - 1,true,0),
  ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-000000000fb6','d1450000-0000-0000-0000-0000000000d4','active',900000,'PHP',current_date - 1,false,null);
insert into class_occurrences (id, studio_id, location_id, room_id, class_type_id, name, starts_at, ends_at, capacity, status)
select ('d1450000-0000-0000-0000-000000001' || lpad(g::text, 3, '0'))::uuid, 'd1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-00000000000a','d1450000-0000-0000-0000-00000000000b',
       case when g = 2 then 'd1450000-0000-0000-0000-0000000000c2' else 'd1450000-0000-0000-0000-0000000000c1' end::uuid, 'Class ' || g,
       now() + make_interval(days => 3 + g), now() + make_interval(days => 3 + g, mins => 50), 6, 'scheduled'
  from generate_series(1, 4) g;
-- A member already in class 1 and 3, so a team member may join (Decision 133).
select book_class('d1450000-0000-0000-0000-000000001001','d1450000-0000-0000-0000-000000000fb6','front_desk'), book_class('d1450000-0000-0000-0000-000000001003','d1450000-0000-0000-0000-000000000fb6','front_desk');

-- ---- the helpers -------------------------------------------------------------
select expect_text('who pays no reservation fee', (select string_agg(first_name, ',' order by first_name) from members
  where studio_id = 'd1450000-0000-0000-0000-000000000001' and reservation_fee_exempt_run(id)), 'Comp,Part');
select expect_true('team plan covers every class', comp_plan_covers_run('d1450000-0000-0000-0000-000000000fb2', null));
select expect_true('a class-type plan does not cover every class', not comp_plan_covers_run('d1450000-0000-0000-0000-000000000fb3', null));
select expect_true('it covers its own type', comp_plan_covers_run('d1450000-0000-0000-0000-000000000fb3', 'd1450000-0000-0000-0000-000000001001'));
select expect_true('and not another type', not comp_plan_covers_run('d1450000-0000-0000-0000-000000000fb3', 'd1450000-0000-0000-0000-000000001002'));
select expect_true('a paid plan is not a complimentary one', not comp_plan_covers_run('d1450000-0000-0000-0000-000000000fb6', 'd1450000-0000-0000-0000-000000001001'));

-- ---- a complimentary member ---------------------------------------------------
select act_as('b2'); set role authenticated;
select expect_text('comp: no free class offered', free_first_eligibility('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-000000000fb2') ->> 'reason', 'covered_by_plan');
select expect_true('comp: no fee asked', (select fee_waived from member_bootstrap('d145-s')));
select expect_num('comp: no free class list', (select count(*) from free_first_class_list('d1450000-0000-0000-0000-000000000001')), 0);
select expect_text('comp: the class page books on the plan',
  (select (x -> 'elig' ->> 'ok') || '/' || (x ->> 'cover') from member_class_sheet('d1450000-0000-0000-0000-000000001001') x), 'false/true');
select expect_text('comp: the reservation is refused', reserve_free_first('d1450000-0000-0000-0000-000000001001') ->> 'reason', 'fee_waived');
select expect_text('comp: the free path is refused', book_first_free('d1450000-0000-0000-0000-000000001001') ->> 'reason', 'covered_by_plan');
select expect_text('comp: books on the plan', (select payment_source::text || '/' || coalesce(failure_reason,'ok') from book_class('d1450000-0000-0000-0000-000000001001','d1450000-0000-0000-0000-000000000fb2','member')), 'membership/ok');
reset role; select act_as(null);
select expect_num('comp: one booking, on the plan', (select count(*) from bookings where member_id = 'd1450000-0000-0000-0000-000000000fb2' and payment_source = 'membership' and status = 'booked'), 1);
select expect_num('comp: free first class untouched', (select count(*) from guest_passes where guest_member_id = 'd1450000-0000-0000-0000-000000000fb2'), 0);

-- ---- a complimentary plan for one class type ---------------------------------
select act_as('b3'); set role authenticated;
select expect_text('part: covered class books on the plan', (select x -> 'elig' ->> 'reason' from member_class_sheet('d1450000-0000-0000-0000-000000001001') x), 'covered_by_plan');
select expect_text('part: uncovered class follows the normal rules', (select (x -> 'elig' ->> 'ok') || '/' || (x ->> 'cover') from member_class_sheet('d1450000-0000-0000-0000-000000001002') x), 'true/false');
select expect_text('part: only uncovered classes are free', (select string_agg(name, ',') from free_first_class_list('d1450000-0000-0000-0000-000000000001')), 'Class 2');
select expect_text('part: and still no reservation', reserve_free_first('d1450000-0000-0000-0000-000000001002') ->> 'reason', 'fee_waived');
select expect_text('part: the free class books with no fee', book_first_free('d1450000-0000-0000-0000-000000001002') ->> 'ok', 'true');
select expect_num('part: nothing due', (select count(*) from member_reservation_dues('d1450000-0000-0000-0000-000000000001')), 0);
reset role; select act_as(null);
select expect_text('part: the seat reads waived', (select free_seat_reservation_state_run(id) ->> 'state' from bookings where member_id = 'd1450000-0000-0000-0000-000000000fb3'), 'waived');

-- ---- 145 (a): a staff member or coach with no complimentary plan pays the fee -
select act_as('b4'); set role authenticated;
select expect_true('staff, no plan: the fee is asked', (select not fee_waived and free_first_reservation_fee_cents = 50000 from member_bootstrap('d145-s')));
select expect_text('staff, no plan: the reservation holds a seat at 500', (select (x ->> 'ok') || '/' || (x ->> 'fee_cents') from reserve_free_first('d1450000-0000-0000-0000-000000001003') x), 'true/50000');
select act_as('b8');
select expect_true('coach, no plan: the fee is asked', (select not fee_waived from member_bootstrap('d145-s')));
select expect_text('coach, no plan: an empty class is refused', reserve_free_first('d1450000-0000-0000-0000-000000001004') ->> 'reason', 'coach_join_first');
select expect_text('coach, no plan: the reservation holds a seat at 500', (select (x ->> 'ok') || '/' || (x ->> 'fee_cents') from reserve_free_first('d1450000-0000-0000-0000-000000001003') x), 'true/50000');
reset role; select act_as(null);
select expect_text('coach: the held seat is a join booking', (select status::text || '/' || is_join from bookings where member_id = 'd1450000-0000-0000-0000-000000000fb8'), 'pending_payment/true');
-- Given a complimentary plan, the same coach pays nothing and keeps her free class.
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, complimentary)
  values ('d1450000-0000-0000-0000-000000000001','d1450000-0000-0000-0000-000000000fb8','d1450000-0000-0000-0000-0000000000d1','active',0,'PHP',current_date - 1,true);
select act_as('b8'); set role authenticated;
select expect_true('coach given the team plan: no fee', (select fee_waived from member_bootstrap('d145-s')));
select expect_text('coach given the team plan: books on it', (select payment_source::text || '/' || coalesce(failure_reason,'ok') from book_class('d1450000-0000-0000-0000-000000001001','d1450000-0000-0000-0000-000000000fb8','member')), 'membership/ok');
reset role; select act_as(null);
select expect_num('coach given the team plan: free class kept', (select count(*) from guest_passes where guest_member_id = 'd1450000-0000-0000-0000-000000000fb8'), 0);

-- ---- everyone else ------------------------------------------------------------
select act_as('b1'); set role authenticated;
select expect_true('new: the fee is asked', (select not fee_waived and free_first_reservation_fee_cents = 50000 from member_bootstrap('d145-s')));
select expect_text('new: the reservation holds a seat at 500', (select (x ->> 'ok') || '/' || (x ->> 'fee_cents') from reserve_free_first('d1450000-0000-0000-0000-000000001004') x), 'true/50000');
select act_as('b5');
select expect_true('creator tryout: the fee is asked as before', (select not fee_waived from member_bootstrap('d145-s')));
select act_as('b7');
select expect_true('removed staff: the fee is asked', (select not fee_waived from member_bootstrap('d145-s')));
reset role; select act_as(null);
do $$ declare n int; begin
  select count(*) into n from xendit_purchases where studio_id = 'd1450000-0000-0000-0000-000000000001';
  perform expect_num('no payment was started for anyone here', n, 0);
end $$;

-- ---- staff booking for them ---------------------------------------------------
select act_as('a1'); set role authenticated;
select expect_text('desk: the plan is offered, not a free class', (select string_agg(x ->> 'kind', ',') from jsonb_array_elements(staff_booking_options('d1450000-0000-0000-0000-000000000fb2','d1450000-0000-0000-0000-000000001003') -> 'options') x where x ->> 'kind' in ('plan','free_first')), 'plan');
select expect_text('desk: no fee for a complimentary member', reservation_fee_terms('d1450000-0000-0000-0000-000000001003','d1450000-0000-0000-0000-000000000fb2') ->> 'required', 'false');
select expect_text('desk: the fee stands for a new member', reservation_fee_terms('d1450000-0000-0000-0000-000000001003','d1450000-0000-0000-0000-000000000fb1') ->> 'required', 'true');
reset role; select act_as(null);

-- ---- Decision 144: the waiver flag -------------------------------------------
create or replace function flag(p text) returns boolean language plpgsql as $$
declare v boolean; begin perform act_as(p); select waiver_needed into v from member_bootstrap('d145-s'); perform act_as(null); return v; end $$;
select expect_true('no waiver required: no banner', not flag('b1'));
update studio_settings set require_waiver = true where studio_id = 'd1450000-0000-0000-0000-000000000001';
select expect_true('required but not published: no banner', not flag('b1'));
insert into waiver_versions (id, studio_id, format, body, content_hash, requires_resign, created_by)
  values ('d1450000-0000-0000-0000-0000000000fa','d1450000-0000-0000-0000-000000000001','text','The waiver','h1',true,'d1450000-0000-0000-0000-0000000000a1');
select expect_true('published: a new member sees it', flag('b1'));
select expect_true('a complimentary member sees it', flag('b2'));
select expect_true('a paying member sees it', flag('b6'));
select act_as('b1');
select sign_waiver_document('d1450000-0000-0000-0000-000000000fb1','d1450000-0000-0000-0000-0000000000fa','h1','p/w.pdf','w.pdf',10,'p/s.png',null,null) is not null as signed;
select act_as(null);
select expect_true('signed: gone', not flag('b1'));
select expect_true('and the door agrees', member_waiver_current('d1450000-0000-0000-0000-000000000fb1','d1450000-0000-0000-0000-000000000001'));

select expect_num('anon surface is sixteen', (select count(distinct p.oid) from pg_proc p where p.pronamespace = 'public'::regnamespace
  and has_function_privilege('anon', p.oid, 'execute') and p.proname in ('studio_by_slug','studio_invite_preview','accept_studio_invite','member_invite_preview','claim_member_account','instructor_invite_preview','claim_instructor_account','stripe_webhook','stripe_platform_webhook','public_schedule','calendar_feed','xendit_webhook','unsubscribe_marketing','gift_card_begin','plan_buy_begin','website_message_begin')), 16);
select expect_true('the new helpers are closed to members', not has_function_privilege('authenticated','reservation_fee_exempt_run(uuid)','execute')
  and not has_function_privilege('authenticated','comp_plan_covers_run(uuid,uuid)','execute'));
\echo ALL DECISION 144 AND 145 TESTS PASSED
