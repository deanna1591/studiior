-- =============================================================================
-- Decision 88 (f) — member_coverage_window. Migration 20260833790000.
-- =============================================================================
-- UUID space 88f0 (hex), checked free. Run after `supabase db reset`.
--
-- The Book list's one batched read: for every class in a window, is this member
-- covered (member_covers_occurrence per class), and are they at
-- max_unpaid_bookings. The list routes Book to /checkout when a member is not
-- covered and cannot pay at the desk.
--
-- RED proof: without migration 20260833790000 member_coverage_window does not
-- exist, so every win(...) call errors with 42883.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to warning;

create or replace function login(uid text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', uid, true); set local role authenticated; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual = want then raise notice 'PASS  %  (got %)', label, actual; else raise exception 'BAD  %  expected %, got %', label, want, actual; end if; end $$;
-- Runs member_covers_occurrence AS the given member session, capturing a refusal
-- as its SQLSTATE so a PT403 is asserted rather than aborting the suite.
create or replace function win(uid text, f timestamptz, t timestamptz) returns jsonb language plpgsql as $$
declare r jsonb; begin
  perform set_config('request.jwt.claim.sub', uid, true); set local role authenticated;
  begin r := member_coverage_window('88f00000-0000-0000-0000-0000000000a0', f, t); reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate); end;
end $$;
create or replace function cov(uid text, occ uuid) returns jsonb language plpgsql as $$
declare r boolean; begin
  perform set_config('request.jwt.claim.sub', uid, true); set local role authenticated;
  begin r := member_covers_occurrence(occ); reset role; return jsonb_build_object('v', r);
  exception when others then reset role; return jsonb_build_object('err', sqlstate); end;
end $$;

reset role;

-- ---- Studio, room, two class types ------------------------------------------
insert into studios (id, name, slug, timezone, currency, status) values
  ('88f00000-0000-0000-0000-0000000000a0','Book List SA','88f0-sa','UTC','PHP','active');
insert into studio_settings (studio_id, require_waiver) values
  ('88f00000-0000-0000-0000-0000000000a0', false);
insert into locations (id, studio_id, name) values
  ('88f00000-0000-0000-0000-00000000a0a0','88f00000-0000-0000-0000-0000000000a0','Main');
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('88f00000-0000-0000-0000-00000000aa01','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000a0a0','Studio',20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('88f00000-0000-0000-0000-00000000c0a1','88f00000-0000-0000-0000-0000000000a0','Reformer',50,20),
  ('88f00000-0000-0000-0000-00000000c0a2','88f00000-0000-0000-0000-0000000000a0','Mat',50,20);

-- The class under checkout — class type Reformer (c0a1).
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, starts_at, ends_at, capacity, status, staffing, name) values
  ('88f00000-0000-0000-0000-0000000000c1','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000a0a0','88f00000-0000-0000-0000-00000000c0a1','88f00000-0000-0000-0000-00000000aa01',null, now()+interval '3 day', now()+interval '3 day'+interval '50 min', 20,'scheduled','open','Reformer Flow'),
  ('88f00000-0000-0000-0000-0000000000c2','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000a0a0','88f00000-0000-0000-0000-00000000c0a2','88f00000-0000-0000-0000-00000000aa01',null, now()+interval '4 day', now()+interval '4 day'+interval '50 min', 20,'scheduled','open','Mat Basics'),
  ('88f00000-0000-0000-0000-0000000000c4','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000a0a0','88f00000-0000-0000-0000-00000000c0a1','88f00000-0000-0000-0000-00000000aa01',null, now()+interval '6 day', now()+interval '6 day'+interval '50 min', 20,'scheduled','open','Reformer Late');
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, instructor_id, starts_at, ends_at, capacity, status, staffing, name, hidden_from_members) values
  ('88f00000-0000-0000-0000-0000000000c3','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000a0a0','88f00000-0000-0000-0000-00000000c0a1','88f00000-0000-0000-0000-00000000aa01',null, now()+interval '5 day', now()+interval '5 day'+interval '50 min', 20,'scheduled','open','Hidden One', true);

-- ---- Plans: a pack, an unlimited recurring, and a pack restricted to Mat -----
insert into membership_plans (id, studio_id, name, type, visibility, status, price_cents, currency, credits, credits_per_period, validity_days, billing_interval, restrictions) values
  ('88f00000-0000-0000-0000-00000000f001','88f00000-0000-0000-0000-0000000000a0','5 Pack','class_pack','public','active',100000,'PHP',5,null,90,null,'{}'::jsonb),
  ('88f00000-0000-0000-0000-00000000f002','88f00000-0000-0000-0000-0000000000a0','Unlimited','recurring','public','active',300000,'PHP',null,null,null,'month','{}'::jsonb),
  ('88f00000-0000-0000-0000-00000000f003','88f00000-0000-0000-0000-0000000000a0','Mat Pack','class_pack','public','active',80000,'PHP',5,null,90,null,
    jsonb_build_object('class_type_ids', jsonb_build_array('88f00000-0000-0000-0000-00000000c0a2')));

-- ---- Logins + profiles ------------------------------------------------------
insert into auth.users (id) values
  ('88f00000-0000-0000-0000-000000001001'),('88f00000-0000-0000-0000-000000001002'),
  ('88f00000-0000-0000-0000-000000001003'),('88f00000-0000-0000-0000-000000001004'),
  ('88f00000-0000-0000-0000-000000001005'),('88f00000-0000-0000-0000-000000001006'),
  ('88f00000-0000-0000-0000-000000009999');
insert into profiles (id, email, full_name) values
  ('88f00000-0000-0000-0000-000000001001','cov@a.co','Cov'),('88f00000-0000-0000-0000-000000001002','unl@a.co','Unl'),
  ('88f00000-0000-0000-0000-000000001003','unc@a.co','Unc'),('88f00000-0000-0000-0000-000000001004','exp@a.co','Exp'),
  ('88f00000-0000-0000-0000-000000001005','res@a.co','Res'),('88f00000-0000-0000-0000-000000001006','frz@a.co','Frz'),
  ('88f00000-0000-0000-0000-000000009999','stranger@a.co','Stranger');

-- ---- Members ----------------------------------------------------------------
insert into members (id, studio_id, user_id, first_name, last_name, email, status, joined_on) values
  ('88f00000-0000-0000-0000-00000000dd01','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-000000001001','Cov','Ered','cov@a.co','active', now()),
  ('88f00000-0000-0000-0000-00000000dd02','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-000000001002','Un','Limited','unl@a.co','active', now()),
  ('88f00000-0000-0000-0000-00000000dd03','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-000000001003','Un','Covered','unc@a.co','active', now()),
  ('88f00000-0000-0000-0000-00000000dd04','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-000000001004','Ex','Pired','exp@a.co','active', now()),
  ('88f00000-0000-0000-0000-00000000dd05','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-000000001005','Re','Stricted','res@a.co','active', now()),
  ('88f00000-0000-0000-0000-00000000dd06','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-000000001006','Fr','Ozen','frz@a.co','active', now());
-- Stranger: a login with NO member row at this studio.

-- ---- Memberships ------------------------------------------------------------
insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, credits_remaining) values
  -- pack with credits → covered
  ('88f00000-0000-0000-0000-00000000f101','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000dd01','88f00000-0000-0000-0000-00000000f001','active',100000,'PHP', now()::date, (now()+interval '60 day')::date, 5),
  -- unlimited recurring (credits_remaining null) → covered
  ('88f00000-0000-0000-0000-00000000f102','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000dd02','88f00000-0000-0000-0000-00000000f002','active',300000,'PHP', now()::date, null, null),
  -- expired pack (expires_on yesterday) → not covered
  ('88f00000-0000-0000-0000-00000000f104','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000dd04','88f00000-0000-0000-0000-00000000f001','active',100000,'PHP', (now()-interval '90 day')::date, (now()-interval '1 day')::date, 5),
  -- pack restricted to Mat, booking a Reformer class → not covered
  ('88f00000-0000-0000-0000-00000000f105','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000dd05','88f00000-0000-0000-0000-00000000f003','active',80000,'PHP', now()::date, (now()+interval '60 day')::date, 5);
-- frozen-now pack → not covered
insert into memberships (id, studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, credits_remaining, freeze_start, freeze_end) values
  ('88f00000-0000-0000-0000-00000000f106','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000dd06','88f00000-0000-0000-0000-00000000f001','frozen',100000,'PHP', now()::date, (now()+interval '60 day')::date, 5, (now()-interval '2 day')::date, (now()+interval '5 day')::date);

-- =============================================================================
-- Assertions
-- =============================================================================

-- For every member and every visible class, the window agrees with
-- member_covers_occurrence (uncovered <=> not covered).
do $$
declare u text; o uuid; w jsonb; c jsonb; inunc boolean; n int := 0;
begin
  foreach u in array array['88f00000-0000-0000-0000-000000001001','88f00000-0000-0000-0000-000000001002',
                           '88f00000-0000-0000-0000-000000001003','88f00000-0000-0000-0000-000000001004',
                           '88f00000-0000-0000-0000-000000001005','88f00000-0000-0000-0000-000000001006'] loop
    w := win(u, now(), now()+interval '30 day');
    foreach o in array array['88f00000-0000-0000-0000-0000000000c1'::uuid,'88f00000-0000-0000-0000-0000000000c2'::uuid,
                             '88f00000-0000-0000-0000-0000000000c4'::uuid] loop
      c := cov(u, o);
      inunc := (w->'uncovered') ? o::text;
      if inunc = ((c->>'v')::boolean) then
        raise exception 'BAD  window disagrees with member_covers_occurrence for % on %', u, o;
      end if;
      n := n + 1;
    end loop;
  end loop;
  raise notice 'PASS  window matches member_covers_occurrence in all % cases', n;
end $$;

select expect_text('pack member: Reformer class covered',
  ((win('88f00000-0000-0000-0000-000000001001', now(), now()+interval '30 day')->'uncovered') ? '88f00000-0000-0000-0000-0000000000c1')::text, 'false');
select expect_text('no-plan member: Reformer class uncovered',
  ((win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '30 day')->'uncovered') ? '88f00000-0000-0000-0000-0000000000c1')::text, 'true');
select expect_text('Mat-only pack: Reformer class uncovered',
  ((win('88f00000-0000-0000-0000-000000001005', now(), now()+interval '30 day')->'uncovered') ? '88f00000-0000-0000-0000-0000000000c1')::text, 'true');
select expect_text('Mat-only pack: Mat class covered',
  ((win('88f00000-0000-0000-0000-000000001005', now(), now()+interval '30 day')->'uncovered') ? '88f00000-0000-0000-0000-0000000000c2')::text, 'false');
select expect_text('expired pack: uncovered',
  ((win('88f00000-0000-0000-0000-000000001004', now(), now()+interval '30 day')->'uncovered') ? '88f00000-0000-0000-0000-0000000000c1')::text, 'true');
select expect_text('a hidden class is never returned',
  ((win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '30 day')->'uncovered') ? '88f00000-0000-0000-0000-0000000000c3')::text, 'false');
select expect_text('a class outside the window is not returned',
  ((win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '5 day')->'uncovered') ? '88f00000-0000-0000-0000-0000000000c4')::text, 'false');

-- ---- The unpaid cap ---------------------------------------------------------
select expect_text('no cap set: not at the unpaid cap',
  win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '30 day')->>'at_unpaid_cap', 'false');
update studio_settings set max_unpaid_bookings = 1 where studio_id = '88f00000-0000-0000-0000-0000000000a0';
select expect_text('cap 1, no unpaid bookings: not at the cap',
  win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '30 day')->>'at_unpaid_cap', 'false');
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, source)
values ('88f00000-0000-0000-0000-00000000b001','88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-0000000000c4',
        '88f00000-0000-0000-0000-00000000dd03','booked','drop_in','member');
select expect_text('cap 1, one unpaid drop-in: at the cap',
  win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '30 day')->>'at_unpaid_cap', 'true');
select expect_text('another member is not at the cap',
  win('88f00000-0000-0000-0000-000000001001', now(), now()+interval '30 day')->>'at_unpaid_cap', 'false');
insert into payments (studio_id, member_id, booking_id, amount_cents, currency, status, provider, method, paid_at)
values ('88f00000-0000-0000-0000-0000000000a0','88f00000-0000-0000-0000-00000000dd03','88f00000-0000-0000-0000-00000000b001',
        50000,'PHP','succeeded','manual','cash', now());
select expect_text('cap 1, the drop-in paid: no longer at the cap',
  win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '30 day')->>'at_unpaid_cap', 'false');

-- ---- Guards -----------------------------------------------------------------
select expect_text('a stranger (no member at this studio) is refused PT403',
  win('88f00000-0000-0000-0000-000000009999', now(), now()+interval '30 day')->>'err', 'PT403');
select expect_text('a range over 125 days is refused PT400',
  win('88f00000-0000-0000-0000-000000001003', now(), now()+interval '200 day')->>'err', 'PT400');
select expect_text('anon cannot execute member_coverage_window',
  has_function_privilege('anon','member_coverage_window(uuid,timestamptz,timestamptz)','execute')::text, 'false');

-- Anon surface EXACTLY SIXTEEN (the suite helpers excluded by name).
select expect_num('anon surface is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace
     where ns.nspname='public' and has_function_privilege('anon', p.oid, 'execute')
       and p.proname not in ('login','expect_text','expect_num','cov','win')), 16);

drop function login(text); drop function expect_text(text,text,text);
drop function expect_num(text,bigint,bigint); drop function cov(text,uuid);
drop function win(text,timestamptz,timestamptz);

select 'book_list_coverage_test OK' as result;
