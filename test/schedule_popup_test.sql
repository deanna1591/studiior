-- =============================================================================
-- Decision 126 (c) (Step 64): the class popup's one read, schedule_class_popup,
-- and insight_thresholds. UUID space 126c. After `supabase db reset`.
--
--  One studio with an owner, a manager, a front desk, a coach with a login, a
--  member with a login and a stranger; a second studio's owner. Ten coaches,
--  each with a different kind of availability on file. For every class and
--  every staff caller the new read must give the same coach list as the three
--  old calls per coach (instructor_valid_on, instructor_qualified,
--  instructor_available_at) made the way the app made them, the same creator
--  card as creator_session_state, and the same class types as the old reads.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
\set S   '''126c0000-0000-0000-0000-0000000000a1'''
\set S2  '''126c0000-0000-0000-0000-0000000000a2'''
\set UO  '''126c0000-0000-0000-0000-00000000a0a1'''
\set UM  '''126c0000-0000-0000-0000-00000000a0a2'''
\set UD  '''126c0000-0000-0000-0000-00000000a0a3'''
\set UC  '''126c0000-0000-0000-0000-00000000a0a4'''
\set UME '''126c0000-0000-0000-0000-00000000a0a5'''
\set UX  '''126c0000-0000-0000-0000-00000000a0a6'''
\set UO2 '''126c0000-0000-0000-0000-00000000a0a7'''
\set T1  '''126c0000-0000-0000-0000-00000000cc01'''

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$ begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_refusal(label text, code text, sql text)
returns void language plpgsql as $$ begin
  begin execute sql; raise exception 'FAIL  %  expected %, no error', label, code;
  exception when others then
    if sqlstate = code then raise notice 'PASS  %  (%)', label, code;
    else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if; end; end $$;
grant execute on function expect_refusal(text, text, text) to authenticated, anon;

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id) values (:UO), (:UM), (:UD), (:UC), (:UME), (:UX), (:UO2);
insert into profiles (id, email, full_name) values
  (:UO,'own@126c.example','Olive Owner'), (:UM,'mgr@126c.example','Max Manager'),
  (:UD,'fd@126c.example','Fran Desk'), (:UC,'coach@126c.example','Cora Coach'),
  (:UME,'mem@126c.example','Mia Member'), (:UX,'x@126c.example','Xan Stranger'),
  (:UO2,'own2@126c.example','Otto Other');
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:S,'Popup Studio','126c-popup','Asia/Manila','PHP','PH','active'),
  (:S2,'Other Studio','126c-other','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, flex_enabled, guarantees_enabled, assign_requires_availability)
values (:S, true, true, false), (:S2, true, true, false);
insert into locations (id, studio_id, name, is_primary) values
  ('126c0000-0000-0000-0000-00000000a0cc',:S,'Main',true),
  ('126c0000-0000-0000-0000-00000000a0cd',:S2,'Main',true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('126c0000-0000-0000-0000-00000000aa01',:S,:UO,'own@126c.example','owner','active'),
  ('126c0000-0000-0000-0000-00000000aa02',:S,:UM,'mgr@126c.example','manager','active'),
  ('126c0000-0000-0000-0000-00000000aa03',:S,:UD,'fd@126c.example','front_desk','active'),
  ('126c0000-0000-0000-0000-00000000aa04',:S,:UC,'coach@126c.example','instructor','active'),
  ('126c0000-0000-0000-0000-00000000aa07',:S2,:UO2,'own2@126c.example','owner','active');
insert into members (id, studio_id, first_name, last_name, email, status, user_id) values
  ('126c0000-0000-0000-0000-0000000000d1',:S,'Mia','Member','mem@126c.example','active',:UME);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, status, session_kind) values
  (:T1,:S,'Flow',50,8,'active','group'),
  ('126c0000-0000-0000-0000-00000000cc02',:S,'Burn',50,8,'active','group'),
  ('126c0000-0000-0000-0000-00000000cc03',:S,'Private 1:1',50,1,'active','private'),
  ('126c0000-0000-0000-0000-00000000cc04',:S,'Archived Type',50,8,'archived','group'),
  ('126c0000-0000-0000-0000-00000000cc05',:S2,'Elsewhere',50,8,'active','group');

-- Ten coaches (c01 has the login). c10 is not active; c11 is the other studio's.
insert into instructors (id, studio_id, staff_id, display_name, status)
select ('126c0000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, :S,
       case when i = 1 then '126c0000-0000-0000-0000-00000000aa04'::uuid end,
       (array['Cora Nothing','Wes Weekly','Aft Afternoon','Exp Expired','Off Dated','Morn Dated',
              'Sub Month','Sub Dayoff','Pen Pending','Ina Inactive'])[i],
       case when i = 10 then 'archived' else 'active' end
  from generate_series(1, 10) i;
insert into instructors (id, studio_id, display_name, status)
values ('126c0000-0000-0000-0000-000000000111', :S2, 'Elsa Elsewhere', 'active');
insert into instructor_class_types (studio_id, instructor_id, class_type_id)
select :S, ('126c0000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid, :T1 from unnest(array[1,2,5,7,10]) i;

-- The classes. A: three days out at 09:00; B: the same day at 14:00; C: in the
-- month after A's; D: cancelled; E: a class with a coach and a pending application.
select (studio_today(:S) + 3) as day_a,
       (date_trunc('month', studio_today(:S) + 3) + interval '1 month 14 days')::date as day_c
\gset
insert into class_occurrences (id, studio_id, class_type_id, location_id, instructor_id, name, starts_at, ends_at, capacity, status, flex) values
  ('126c0000-0000-0000-0000-00000000b00a',:S,:T1,'126c0000-0000-0000-0000-00000000a0cc',null,'Flow A',
   (:'day_a'::date + time '09:00') at time zone 'Asia/Manila', (:'day_a'::date + time '09:50') at time zone 'Asia/Manila', 8,'scheduled',true),
  ('126c0000-0000-0000-0000-00000000b00b',:S,:T1,'126c0000-0000-0000-0000-00000000a0cc',null,'Flow B',
   (:'day_a'::date + time '14:00') at time zone 'Asia/Manila', (:'day_a'::date + time '14:50') at time zone 'Asia/Manila', 8,'scheduled',true),
  ('126c0000-0000-0000-0000-00000000b00c',:S,'126c0000-0000-0000-0000-00000000cc02','126c0000-0000-0000-0000-00000000a0cc',null,'Burn C',
   (:'day_c'::date + time '09:00') at time zone 'Asia/Manila', (:'day_c'::date + time '09:50') at time zone 'Asia/Manila', 8,'scheduled',false),
  ('126c0000-0000-0000-0000-00000000b00d',:S,:T1,'126c0000-0000-0000-0000-00000000a0cc',null,'Flow D',
   (:'day_a'::date + time '18:00') at time zone 'Asia/Manila', (:'day_a'::date + time '18:50') at time zone 'Asia/Manila', 8,'cancelled',true),
  ('126c0000-0000-0000-0000-00000000b00e',:S,:T1,'126c0000-0000-0000-0000-00000000a0cc','126c0000-0000-0000-0000-000000000102','Flow E',
   (:'day_a'::date + time '07:00') at time zone 'Asia/Manila', (:'day_a'::date + time '07:50') at time zone 'Asia/Manila', 8,'scheduled',true),
  ('126c0000-0000-0000-0000-00000000b00f',:S2,'126c0000-0000-0000-0000-00000000cc05','126c0000-0000-0000-0000-00000000a0cd',null,'Elsewhere F',
   (:'day_a'::date + time '09:00') at time zone 'Asia/Manila', (:'day_a'::date + time '09:50') at time zone 'Asia/Manila', 8,'scheduled',false);

-- Availability on file, one shape per coach.
-- c02: a standing weekly pattern covering the day, every weekday.
insert into instructor_availability (studio_id, instructor_id, day_of_week, starts_at_time, ends_at_time, is_available, approval_status)
select :S, '126c0000-0000-0000-0000-000000000102', d, '06:00', '22:00', true, 'approved' from generate_series(0, 6) d;
-- c03: afternoons only.
insert into instructor_availability (studio_id, instructor_id, day_of_week, starts_at_time, ends_at_time, is_available, approval_status)
select :S, '126c0000-0000-0000-0000-000000000103', d, '13:00', '17:00', true, 'approved' from generate_series(0, 6) d;
-- c04: a pattern that ended last month (not working that week at all).
insert into instructor_availability (studio_id, instructor_id, day_of_week, starts_at_time, ends_at_time, is_available, approval_status, effective_to)
select :S, '126c0000-0000-0000-0000-000000000104', d, '06:00', '22:00', true, 'approved', studio_today(:S) - 20 from generate_series(0, 6) d;
-- c05: a standalone day off on A's date.
insert into instructor_availability (studio_id, instructor_id, exception_date, is_available, approval_status)
values (:S, '126c0000-0000-0000-0000-000000000105', :'day_a', false, 'approved');
-- c06: a standalone dated row, mornings only, on A's date.
insert into instructor_availability (studio_id, instructor_id, exception_date, starts_at_time, ends_at_time, is_available, approval_status)
values (:S, '126c0000-0000-0000-0000-000000000106', :'day_a', '08:00', '12:00', true, 'approved');
-- c07: an approved month (A's month) with weekday rows, mornings.
insert into availability_submissions (id, studio_id, instructor_id, period_start, status) values
  ('126c0000-0000-0000-0000-0000000005b7', :S, '126c0000-0000-0000-0000-000000000107', date_trunc('month', :'day_a'::date)::date, 'approved'),
  ('126c0000-0000-0000-0000-0000000005b8', :S, '126c0000-0000-0000-0000-000000000108', date_trunc('month', :'day_a'::date)::date, 'approved'),
  ('126c0000-0000-0000-0000-0000000005b9', :S, '126c0000-0000-0000-0000-000000000109', date_trunc('month', :'day_a'::date)::date, 'submitted');
insert into instructor_availability (studio_id, instructor_id, submission_id, day_of_week, starts_at_time, ends_at_time, is_available, approval_status)
select :S, '126c0000-0000-0000-0000-000000000107', '126c0000-0000-0000-0000-0000000005b7', d, '06:00', '12:00', true, 'approved' from generate_series(0, 6) d;
-- c08: an approved month with weekday rows AND a date row saying no on A's date; a standing pattern that would say yes.
insert into instructor_availability (studio_id, instructor_id, submission_id, day_of_week, starts_at_time, ends_at_time, is_available, approval_status)
select :S, '126c0000-0000-0000-0000-000000000108', '126c0000-0000-0000-0000-0000000005b8', d, '06:00', '22:00', true, 'approved' from generate_series(0, 6) d;
insert into instructor_availability (studio_id, instructor_id, submission_id, exception_date, is_available, approval_status)
values (:S, '126c0000-0000-0000-0000-000000000108', '126c0000-0000-0000-0000-0000000005b8', :'day_a', false, 'approved');
insert into instructor_availability (studio_id, instructor_id, day_of_week, starts_at_time, ends_at_time, is_available, approval_status)
select :S, '126c0000-0000-0000-0000-000000000108', d, '06:00', '22:00', true, 'approved' from generate_series(0, 6) d;
-- c09: a month sent in but not approved (its rows do not count yet).
insert into instructor_availability (studio_id, instructor_id, submission_id, day_of_week, starts_at_time, ends_at_time, is_available, approval_status)
select :S, '126c0000-0000-0000-0000-000000000109', '126c0000-0000-0000-0000-0000000005b9', d, '13:00', '17:00', true, 'submitted' from generate_series(0, 6) d;

-- A pending application on E, a live booking on B, and a creator campaign.
insert into shift_applications (studio_id, occurrence_id, instructor_id, status)
values (:S, '126c0000-0000-0000-0000-00000000b00e', '126c0000-0000-0000-0000-000000000101', 'pending');
insert into bookings (studio_id, occurrence_id, member_id, status, payment_source)
values (:S, '126c0000-0000-0000-0000-00000000b00b', '126c0000-0000-0000-0000-0000000000d1', 'booked', 'comp');
insert into creator_campaigns (id, studio_id, name, status) values
  ('126c0000-0000-0000-0000-0000000000e1', :S, 'Creator Collab', 'open');

-- --- the old reads, made the way the app made them ------------------------------
-- (lib/assign.ts: valid !== false, qualified === true, free !== false; a refused
-- call came back with no data, which reads as valid and free.)
create or replace function old_popup(p_occ uuid) returns jsonb language plpgsql as $$
declare o record; r record; v_valid boolean; v_qual boolean; v_free boolean; out jsonb := '[]'::jsonb;
        v_kind text; v_types jsonb; v_name text; v_pending int; v_req boolean;
begin
  select id, studio_id, class_type_id, starts_at, ends_at, status, instructor_id, staffing, booked_count, capacity, waitlist_count
    into o from class_occurrences where id = p_occ;
  if o.id is null then return null; end if;
  if o.status = 'scheduled' then
    for r in select i.id, i.display_name from instructors i where i.status = 'active' order by i.display_name, i.id loop
      begin v_valid := instructor_valid_on(r.id, (o.starts_at at time zone 'Asia/Manila')::date);
      exception when others then v_valid := null; end;
      begin v_qual := case when o.class_type_id is null then false else instructor_qualified(r.id, o.class_type_id) end;
      exception when others then v_qual := null; end;
      begin v_free := instructor_available_at(r.id, o.starts_at, o.ends_at);
      exception when others then v_free := null; end;
      if v_valid is distinct from false then
        out := out || jsonb_build_object('id', r.id, 'display_name', r.display_name,
                                         'qualified', v_qual is true, 'free', v_free is distinct from false);
      end if;
    end loop;
  end if;
  select ct.session_kind::text into v_kind from class_types ct where ct.id = o.class_type_id;
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name) order by t.name), '[]'::jsonb) into v_types
    from class_types t where t.studio_id = o.studio_id and t.status = 'active' and (v_kind is null or t.session_kind::text = v_kind);
  select display_name into v_name from instructors where id = o.instructor_id;
  select count(*) into v_pending from shift_applications where occurrence_id = o.id and status = 'pending';
  select coalesce(assign_requires_availability, false) into v_req from studio_settings where studio_id = o.studio_id;
  return jsonb_build_object(
    'status', o.status,
    'current', jsonb_build_object('instructor_id', o.instructor_id, 'instructor_name', v_name, 'staffing', o.staffing,
                                  'booked_count', o.booked_count, 'capacity', o.capacity, 'waitlist_count', o.waitlist_count),
    'pending_applications', v_pending, 'requires_availability', coalesce(v_req, false),
    'candidates', out, 'creator', creator_session_state(o.id),
    'class_type', jsonb_build_object('current_id', o.class_type_id, 'options', v_types));
end $$;
grant execute on function old_popup(uuid) to authenticated;

create table popup_out (who text, occ text, new jsonb, old jsonb);
grant all on popup_out to authenticated;
create or replace function popup_collect(p_who text, p_user uuid) returns void language plpgsql as $$
declare c text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  foreach c in array array['a','b','c','d','e'] loop
    insert into popup_out values (p_who, c,
      schedule_class_popup(('126c0000-0000-0000-0000-00000000b00' || c)::uuid),
      old_popup(('126c0000-0000-0000-0000-00000000b00' || c)::uuid));
  end loop;
end $$;
grant execute on function popup_collect(text, uuid) to authenticated;

-- --- 1. the same answer as the three old reads, for each staff caller -----------
begin;
set local role authenticated;
select popup_collect('owner', :UO);
select popup_collect('manager', :UM);
select popup_collect('front desk', :UD);
commit;
select expect_num('1a fifteen popups read (three callers, five classes)', (select count(*) from popup_out), 15);
select expect_true('1b the whole popup equals the old reads for owner, manager and front desk, class by class',
  not exists (select 1 from popup_out where new is distinct from old));
select expect_true('1c the coach list equals the old per-coach calls, coach by coach',
  not exists (select 1 from popup_out where new -> 'candidates' is distinct from old -> 'candidates'));

-- What the fixture is meant to show, as the owner, on class A (09:00).
create temp view a_owner as
  select c ->> 'display_name' as name, (c ->> 'qualified')::boolean as qualified, (c ->> 'free')::boolean as free
    from popup_out p, jsonb_array_elements(p.new -> 'candidates') c where p.who = 'owner' and p.occ = 'a';
select expect_num('2a eight coaches are offered (the expired pattern and the inactive coach are not)', (select count(*) from a_owner), 8);
select expect_true('2b a coach whose pattern ended is not offered', not exists (select 1 from a_owner where name = 'Exp Expired'));
select expect_true('2c nothing on file is free', (select free from a_owner where name = 'Cora Nothing'));
select expect_true('2d a weekly pattern covering the class is free', (select free from a_owner where name = 'Wes Weekly'));
select expect_true('2e afternoons only is not free at 09:00', (select not free from a_owner where name = 'Aft Afternoon'));
select expect_true('2f a dated day off is not free', (select not free from a_owner where name = 'Off Dated'));
select expect_true('2g a dated morning is free at 09:00', (select free from a_owner where name = 'Morn Dated'));
select expect_true('2h an approved month covering the class is free', (select free from a_owner where name = 'Sub Month'));
select expect_true('2i a date row inside the approved month wins over its weekday rows and the standing pattern',
  (select not free from a_owner where name = 'Sub Dayoff'));
select expect_true('2j a month not yet approved does not count: nothing approved on file is free',
  (select free from a_owner where name = 'Pen Pending'));
select expect_true('2k qualified follows the class type', (select qualified from a_owner where name = 'Wes Weekly')
  and (select not qualified from a_owner where name = 'Aft Afternoon'));
select expect_true('2l at 14:00 the afternoon coach is free and the dated morning is not',
  (select (c ->> 'free')::boolean from popup_out p, jsonb_array_elements(p.new -> 'candidates') c
    where p.who = 'owner' and p.occ = 'b' and c ->> 'display_name' = 'Aft Afternoon')
  and (select not (c ->> 'free')::boolean from popup_out p, jsonb_array_elements(p.new -> 'candidates') c
        where p.who = 'owner' and p.occ = 'b' and c ->> 'display_name' = 'Morn Dated'));
select expect_true('2m a cancelled class has no coach list', (select jsonb_array_length(new -> 'candidates') = 0 from popup_out where who = 'owner' and occ = 'd'));
select expect_true('2n front desk is shown every coach as free, as before (the guarded check refused them)',
  (select bool_and((c ->> 'free')::boolean) from popup_out p, jsonb_array_elements(p.new -> 'candidates') c where p.who = 'front desk'));
select expect_true('2o no coach of another studio is listed',
  not exists (select 1 from popup_out p, jsonb_array_elements(p.new -> 'candidates') c where c ->> 'display_name' = 'Elsa Elsewhere'));

-- The rest of the popup.
select expect_true('3a the creator card is there for the owner and the manager',
  (select bool_and(new -> 'creator' -> 'campaigns' -> 0 ->> 'name' = 'Creator Collab') from popup_out where who in ('owner','manager')));
select expect_true('3b front desk gets no creator card', (select bool_and(new -> 'creator' = 'null'::jsonb) from popup_out where who = 'front desk'));
select expect_num('3c the creator card counts the live booking on B',
  (select (new -> 'creator' ->> 'bookings')::bigint from popup_out where who = 'owner' and occ = 'b'), 1);
select expect_true('3d class types: the same session kind only, active only, this studio only, by name',
  (select new -> 'class_type' -> 'options' = jsonb_build_array(
            jsonb_build_object('id', '126c0000-0000-0000-0000-00000000cc02', 'name', 'Burn'),
            jsonb_build_object('id', :T1, 'name', 'Flow'))
     and new -> 'class_type' ->> 'current_id' = :T1 from popup_out where who = 'manager' and occ = 'a'));
select expect_true('3e the current coach and the pending application are read with it',
  (select new -> 'current' ->> 'instructor_name' = 'Wes Weekly' and new -> 'current' ->> 'staffing' = 'assigned'
          and (new ->> 'pending_applications')::int = 1 from popup_out where who = 'owner' and occ = 'e'));

-- Decision 46's switch: nothing on file is no longer free; still the same as the old calls.
update studio_settings set assign_requires_availability = true where studio_id = :S;
truncate popup_out;
begin;
set local role authenticated;
select popup_collect('owner', :UO);
select popup_collect('front desk', :UD);
commit;
select expect_true('4a with "no availability means not available" on, the popup still equals the old reads',
  not exists (select 1 from popup_out where new is distinct from old));
select expect_true('4b and nothing on file is not free for the owner',
  (select not (c ->> 'free')::boolean from popup_out p, jsonb_array_elements(p.new -> 'candidates') c
    where p.who = 'owner' and p.occ = 'a' and c ->> 'display_name' = 'Cora Nothing')
  and (select (new ->> 'requires_availability')::boolean from popup_out where who = 'owner' and occ = 'a'));

-- --- 5. who is refused --------------------------------------------------------------
begin;
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', :UC, 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', :UC, true);
select expect_refusal('5a a coach is refused', 'PT403', $q$select schedule_class_popup('126c0000-0000-0000-0000-00000000b00a')$q$);
select set_config('request.jwt.claims', json_build_object('sub', :UME, 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', :UME, true);
select expect_refusal('5b a member is refused', 'PT403', $q$select schedule_class_popup('126c0000-0000-0000-0000-00000000b00a')$q$);
select set_config('request.jwt.claims', json_build_object('sub', :UX, 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', :UX, true);
select expect_refusal('5c a signed-in user with no staff row anywhere is refused', 'PT403', $q$select schedule_class_popup('126c0000-0000-0000-0000-00000000b00a')$q$);
select set_config('request.jwt.claims', json_build_object('sub', :UO2, 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', :UO2, true);
select expect_refusal('5d the owner of another studio is refused', 'PT403', $q$select schedule_class_popup('126c0000-0000-0000-0000-00000000b00a')$q$);
select expect_true('5e and reads their own studio''s class', schedule_class_popup('126c0000-0000-0000-0000-00000000b00f') ->> 'status' = 'scheduled');
select set_config('request.jwt.claims', json_build_object('sub', :UO, 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', :UO, true);
select expect_refusal('5f a class that does not exist is the same refusal, even for the owner', 'PT403', $q$select schedule_class_popup('126c0000-0000-0000-0000-0000000fffff')$q$);
commit;
begin;
set local role anon;
select expect_refusal('5g anon cannot call the popup read', '42501', $q$select schedule_class_popup('126c0000-0000-0000-0000-00000000b00a')$q$);
select expect_refusal('5h anon cannot call insight_thresholds', '42501', $q$select insight_thresholds('126c0000-0000-0000-0000-0000000000a1', array['underfilled_pct'])$q$);
commit;

-- --- 6. insight_thresholds ------------------------------------------------------------
insert into insight_config (studio_id, key, value) values (:S, 'underfilled_pct', 0.25);
begin;
set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', :UO, 'role', 'authenticated')::text, true);
select set_config('request.jwt.claim.sub', :UO, true);
select expect_true('6a one call returns the same three values as three calls',
  (select j = jsonb_build_object(
      'underfilled_pct', insight_threshold(:S, 'underfilled_pct'),
      'underfilled_window_days', insight_threshold(:S, 'underfilled_window_days'),
      'overfilled_pct', insight_threshold(:S, 'overfilled_pct'))
     from (select insight_thresholds(:S, array['underfilled_pct','underfilled_window_days','overfilled_pct']) j) x));
select expect_true('6b the studio''s own value wins', (insight_thresholds(:S, array['underfilled_pct']) ->> 'underfilled_pct')::numeric = 0.25);
select expect_true('6c no keys is an empty object', insight_thresholds(:S, null) = '{}'::jsonb);
commit;

-- --- 7. reads only, and the anon surface --------------------------------------------
select expect_true('7a both functions are marked stable (they write nothing)',
  (select bool_and(provolatile = 's') from pg_proc where proname in ('schedule_class_popup','insight_thresholds')));
select expect_num('7b the anon surface is exactly sixteen (this suite''s helpers excluded)',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not in ('old_popup', 'popup_collect'))::bigint, 16);

select 'schedule_popup_test: ALL PASSED' as result;
