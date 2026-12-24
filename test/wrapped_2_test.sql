-- =============================================================================
-- Decision 152, build 2: the member page and the staff preview. UUID space: f153.
--
-- Covers who can open a Wrapped (my_wrapped: only an eligible member, only while
-- the season is published; a draft or paused season shows nobody anything); the
-- staff preview while the season is a draft (wrapped_preview) and the new picker
-- list (wrapped_eligible_members): owners and managers of that studio only,
-- refused for front desk, a coach, a member, a signed-in stranger, another
-- studio's owner and an unknown season, all the same way; the full version (2 or
-- more classes) and the short version (exactly 1); the figures a slide is
-- skipped on (a streak under 2, fewer than 3 coaches); the grants; anon stays
-- SIXTEEN.
--
-- The season is in 2024 so every class is in the past whatever the clock says.
-- 4 Nov 2024 is a Monday. Times are studio time (Asia/Manila).
-- =============================================================================
\set A   '''f1530000-0000-0000-0000-000000000001'''
\set B   '''f1530000-0000-0000-0000-000000000002'''
\set LOC '''f1530000-0000-0000-0000-00000000000c'''
\set SA  '''f1530000-0000-0000-0000-0000000005a1'''
\set SB  '''f1530000-0000-0000-0000-0000000005b1'''
\set SNONE '''f1530000-0000-0000-0000-0000000005ff'''
\set M1  '''f1530000-0000-0000-0000-00000000a001'''
\set M2  '''f1530000-0000-0000-0000-00000000a002'''
\set M3  '''f1530000-0000-0000-0000-00000000a003'''
\set M4  '''f1530000-0000-0000-0000-00000000a004'''
\set M5  '''f1530000-0000-0000-0000-00000000a005'''
\set M6  '''f1530000-0000-0000-0000-00000000a006'''
\set OTH '''f1530000-0000-0000-0000-00000000a00b'''
\set C1  '''f1530000-0000-0000-0000-0000000d00d1'''
\set C2  '''f1530000-0000-0000-0000-0000000d00d2'''
\set UOWNER  '''f1530000-0000-0000-0000-0000000000a1'''
\set UC1     '''f1530000-0000-0000-0000-0000000000a2'''
\set UDESK   '''f1530000-0000-0000-0000-0000000000a3'''
\set UOWNERB '''f1530000-0000-0000-0000-0000000000b1'''
\set UNOBODY '''f1530000-0000-0000-0000-00000000a0ff'''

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
-- The same, with no session at all.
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
create or replace function t_cls(p_n int, p_local timestamp, p_type uuid, p_coach uuid)
returns uuid language plpgsql as $$
declare v uuid := ('f1530000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid;
        v_room uuid := ('f1530000-0000-0000-0000-0000000b' || lpad(p_n::text, 4, '0'))::uuid;
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, 'f1530000-0000-0000-0000-000000000001', 'f1530000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  values (v, 'f1530000-0000-0000-0000-000000000001', p_type, 'f1530000-0000-0000-0000-00000000000c', v_room,
          p_coach, 'Class', p_local at time zone 'Asia/Manila',
          (p_local + interval '50 minutes') at time zone 'Asia/Manila', 6, 0, 'scheduled', false);
  return v;
end $$;
create or replace function t_k(p_n int) returns uuid language sql as $$
  select ('f1530000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid $$;
create or replace function t_book(p_n int, p_member uuid, p_order int) returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values ('f1530000-0000-0000-0000-000000000001', t_k(p_n), p_member, 'attended'::booking_status,
          timestamptz '2024-09-01 00:00+08' + make_interval(mins => p_order), false);
end $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UC1), (:UDESK), (:UOWNERB), (:UNOBODY), (:M1), (:M2), (:M3), (:M4), (:M5), (:M6), (:OTH);
insert into profiles (id, email) values
  (:UOWNER,'f153-owner@example.com'), (:UC1,'f153-c1@example.com'), (:UDESK,'f153-desk@example.com'),
  (:UOWNERB,'f153-ownerb@example.com'), (:UNOBODY,'f153-nobody@example.com'),
  (:M1,'f153-m1@example.com'), (:M2,'f153-m2@example.com'), (:M3,'f153-m3@example.com'),
  (:M4,'f153-m4@example.com'), (:M5,'f153-m5@example.com'), (:M6,'f153-m6@example.com'),
  (:OTH,'f153-oth@example.com');
insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Wrapped Studio','f153-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','f153-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, opened_on) values (:A, date '2024-10-01'), (:B, null);
-- M5 is the manager: a staff login that also takes classes.
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1530000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f153-owner@example.com','owner','active'),
  ('f1530000-0000-0000-0000-0000000aa0a2',:A,:UC1,'f153-c1@example.com','instructor','active'),
  ('f1530000-0000-0000-0000-0000000aa0a3',:A,:UDESK,'f153-desk@example.com','front_desk','active'),
  ('f1530000-0000-0000-0000-0000000aa0a5',:A,:M5,'f153-m5@example.com','manager','active'),
  ('f1530000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f153-ownerb@example.com','owner','active');
insert into instructors (id, studio_id, display_name, staff_id) values
  (:C1,:A,'Ana','f1530000-0000-0000-0000-0000000aa0a2'),
  (:C2,:A,'Ben',null);
-- Members use their user id as their member id here, to keep the cases short.
-- M1 three classes (full), M2 one (short), M3 none, M4 a test account,
-- M5 the manager, M6 two classes.
insert into members (id, studio_id, first_name, last_name, email, status, user_id, is_test_account) values
  (:M1,:A,'Maxi','One','f153-m1@example.com','active',:M1,false),
  (:M2,:A,'Solo','Two','f153-m2@example.com','active',:M2,false),
  (:M3,:A,'Nina','Three','f153-m3@example.com','active',:M3,false),
  (:M4,:A,'Tess','Four','f153-m4@example.com','active',:M4,true),
  (:M5,:A,'Mara','Five','f153-m5@example.com','active',:M5,false),
  (:M6,:A,'Duo','Six','f153-m6@example.com','active',:M6,false),
  (:OTH,:B,'Olli','Other','f153-oth@example.com','active',:OTH,false);
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  ('f1530000-0000-0000-0000-0000000000c1',:A,'Flow',50,6,2),
  ('f1530000-0000-0000-0000-0000000000c2',:A,'Sculpt',50,6,3);
insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on) values
  (:SA,:A,'Test Wrapped: Season One', date '2024-11-04', date '2024-12-31'),
  (:SB,:B,'Other Season', date '2024-11-04', date '2024-12-31');

-- K1 and K2 in consecutive weeks, K3 two weeks after that (a gap), K4 the week after K3.
select t_cls(1, '2024-11-04 07:00', 'f1530000-0000-0000-0000-0000000000c1', :C1);
select t_cls(2, '2024-11-11 07:00', 'f1530000-0000-0000-0000-0000000000c1', :C1);
select t_cls(3, '2024-11-27 18:00', 'f1530000-0000-0000-0000-0000000000c2', :C2);
select t_cls(4, '2024-12-04 18:00', 'f1530000-0000-0000-0000-0000000000c2', :C2);
select t_book(1, :M1, 1);
select t_book(2, :M1, 2);
select t_book(3, :M1, 3);
select t_book(1, :M6, 4);   -- M6: K1 and K3, never two weeks in a row
select t_book(3, :M6, 5);
select t_book(4, :M2, 6);   -- M2: one class
select t_book(4, :M4, 7);   -- a test account
select t_book(2, :M5, 8);   -- the manager
select t_book(4, :M5, 9);

-- =============================================================================
-- 1. The season is a DRAFT: no member sees anything
-- =============================================================================
select expect_text('the season is a draft', (select status from wrapped_seasons where id = :SA), 'draft');
select expect_text('draft: an eligible member (3 classes) reads nothing',
  t_as(:M1, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: a one-class member reads nothing',
  t_as(:M2, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: the owner has no member card either',
  t_as(:UOWNER, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('draft: nobody signed in reads nothing',
  t_anon(format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'ERR 42501');

-- =============================================================================
-- 2. The staff preview works while the season is a draft
-- =============================================================================
select expect_text('draft: the owner previews a member, full version',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L) ->> %L', :SA, 'member', :M1, 'version')), 'full');
select expect_text('draft: the manager previews a member, short version',
  t_as(:M5, format('select wrapped_preview(%L, %L, %L) ->> %L', :SA, 'member', :M2, 'version')), 'short');
select expect_text('the preview says the season is still a draft',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L) #>> %L', :SA, 'member', :M1, '{season,status}')), 'draft');
select expect_text('the preview carries the season name',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L) #>> %L', :SA, 'member', :M1, '{season,name}')), 'Test Wrapped: Season One');
select expect_text('a member with no class has no card to preview',
  t_as(:UOWNER, format('select coalesce(wrapped_preview(%L, %L, %L)::text, %L)', :SA, 'member', :M3, 'NOTHING')), 'NOTHING');
select expect_text('a test account has no card to preview',
  t_as(:UOWNER, format('select coalesce(wrapped_preview(%L, %L, %L)::text, %L)', :SA, 'member', :M4, 'NOTHING')), 'NOTHING');
select expect_text('a staff login has no card to preview',
  t_as(:UOWNER, format('select coalesce(wrapped_preview(%L, %L, %L)::text, %L)', :SA, 'member', :M5, 'NOTHING')), 'NOTHING');
select expect_text('preview refused: front desk',
  t_as(:UDESK, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('preview refused: a coach',
  t_as(:UC1, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('preview refused: the member themself',
  t_as(:M1, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('preview refused: a signed-in stranger',
  t_as(:UNOBODY, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('preview refused: another studio''s owner',
  t_as(:UOWNERB, format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR PT403');
select expect_text('the owner cannot preview through another studio''s season',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L)::text', :SB, 'member', :M1)), 'ERR PT403');
select expect_text('another studio''s owner cannot reach this studio''s member through their own season',
  t_as(:UOWNERB, format('select coalesce(wrapped_preview(%L, %L, %L)::text, %L)', :SB, 'member', :M1, 'NOTHING')), 'NOTHING');
select expect_text('preview refused: nobody signed in',
  t_anon(format('select wrapped_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR 42501');

-- =============================================================================
-- 3. The picker list (wrapped_eligible_members)
-- =============================================================================
select expect_text('the owner reads the list: eligible members only, most classes first',
  t_as(:UOWNER, format('select (select string_agg(e ->> %L, %L order by o) from jsonb_array_elements(wrapped_eligible_members(%L)) with ordinality x(e, o))',
    'first_name', ',', :SA)), 'Maxi,Duo,Solo');
select expect_text('the manager reads the same list',
  t_as(:M5, format('select jsonb_array_length(wrapped_eligible_members(%L))::text', :SA)), '3');
select expect_text('each entry carries the class count',
  t_as(:UOWNER, format('select (select string_agg(e ->> %L, %L order by o) from jsonb_array_elements(wrapped_eligible_members(%L)) with ordinality x(e, o))',
    'classes', ',', :SA)), '3,2,1');
select expect_text('and the version',
  t_as(:UOWNER, format('select (select string_agg(e ->> %L, %L order by o) from jsonb_array_elements(wrapped_eligible_members(%L)) with ordinality x(e, o))',
    'version', ',', :SA)), 'full,full,short');
select expect_text('and the member id the preview takes',
  t_as(:UOWNER, format('select wrapped_eligible_members(%L) #>> %L', :SA, '{0,member_id}')), :M1);
select expect_text('an entry holds five fields and no more',
  t_as(:UOWNER, format('select (select string_agg(k, %L order by k) from jsonb_object_keys(wrapped_eligible_members(%L) -> 0) k)', ',', :SA)),
  'classes,first_name,last_name,member_id,version');
select expect_true('no test account, no staff login and nobody without a class is listed',
  (select t_as(:UOWNER, format('select wrapped_eligible_members(%L)::text', :SA)))
     !~ '(Tess|Mara|Nina)');
select expect_text('a season with no eligible member reads as an empty list',
  t_as(:UOWNERB, format('select wrapped_eligible_members(%L)::text', :SB)), '[]');
select expect_text('list refused: front desk',
  t_as(:UDESK, format('select wrapped_eligible_members(%L)::text', :SA)), 'ERR PT403');
select expect_text('list refused: a coach',
  t_as(:UC1, format('select wrapped_eligible_members(%L)::text', :SA)), 'ERR PT403');
select expect_text('list refused: an eligible member',
  t_as(:M1, format('select wrapped_eligible_members(%L)::text', :SA)), 'ERR PT403');
select expect_text('list refused: a signed-in stranger',
  t_as(:UNOBODY, format('select wrapped_eligible_members(%L)::text', :SA)), 'ERR PT403');
select expect_text('list refused: another studio''s owner',
  t_as(:UOWNERB, format('select wrapped_eligible_members(%L)::text', :SA)), 'ERR PT403');
select expect_text('list refused the same way for a season that does not exist',
  t_as(:UOWNER, format('select wrapped_eligible_members(%L)::text', :SNONE)), 'ERR PT403');
select expect_text('list refused: no season given',
  t_as(:UOWNER, 'select wrapped_eligible_members(null)::text'), 'ERR PT403');
select expect_text('list refused: nobody signed in',
  t_anon(format('select wrapped_eligible_members(%L)::text', :SA)), 'ERR 42501');
select expect_true('the list only reads: it is marked stable',
  (select p.provolatile = 's' from pg_proc p where p.proname = 'wrapped_eligible_members'));
select expect_text('reading the list and the preview changed nothing: the season is still a draft',
  (select status from wrapped_seasons where id = :SA), 'draft');

-- =============================================================================
-- 4. Published: who can open their Wrapped, full and short
-- =============================================================================
update wrapped_seasons set status = 'published', shown_until = date '2099-12-31', published_at = now() where id = :SA;
select expect_text('published: 3 classes opens the full version',
  t_as(:M1, format('select my_wrapped(%L) ->> %L', :A, 'version')), 'full');
select expect_text('published: 2 classes opens the full version',
  t_as(:M6, format('select my_wrapped(%L) ->> %L', :A, 'version')), 'full');
select expect_text('published: exactly 1 class opens the short version',
  t_as(:M2, format('select my_wrapped(%L) ->> %L', :A, 'version')), 'short');
select expect_text('the card is the member''s own',
  t_as(:M1, format('select my_wrapped(%L) #>> %L', :A, '{figures,first_name}')), 'Maxi');
select expect_text('published: a member with no class still has nothing',
  t_as(:M3, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('published: a test account has nothing',
  t_as(:M4, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('published: a staff login has nothing',
  t_as(:M5, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('published: a signed-in stranger has nothing',
  t_as(:UNOBODY, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('published: a member of another studio has nothing here',
  t_as(:OTH, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('published here is still a draft there',
  t_as(:OTH, format('select coalesce(my_wrapped(%L)::text, %L)', :B, 'NOTHING')), 'NOTHING');
select expect_text('the member''s card and the owner''s preview of it are the same figures',
  t_as(:M1, format('select md5((my_wrapped(%L) -> %L)::text)', :A, 'figures')),
  t_as(:UOWNER, format('select md5((wrapped_preview(%L, %L, %L) -> %L)::text)', :SA, 'member', :M1, 'figures')));

-- The figures a slide is skipped on.
select expect_text('a streak of 2 weeks or more draws the streak slide (M1: two weeks in a row)',
  t_as(:M1, format('select my_wrapped(%L) #>> %L', :A, '{figures,longest_weekly_streak}')), '2');
select expect_text('a streak under 2 does not (M6: never two weeks in a row)',
  t_as(:M6, format('select my_wrapped(%L) #>> %L', :A, '{figures,longest_weekly_streak}')), '1');
select expect_text('the one-class member has a streak of 1',
  t_as(:M2, format('select my_wrapped(%L) #>> %L', :A, '{figures,longest_weekly_streak}')), '1');
select expect_text('fewer than 3 coaches: the first two are there (M1)',
  t_as(:M1, format('select concat_ws(%L, my_wrapped(%L) #>> %L, my_wrapped(%L) #>> %L)', ',', :A, '{figures,coach_1}', :A, '{figures,coach_2}')), 'Ana,Ben');
select expect_text('and the third is empty, so the podium draws two',
  t_as(:M1, format('select coalesce(my_wrapped(%L) #>> %L, %L)', :A, '{figures,coach_3}', 'NONE')), 'NONE');
select expect_text('the top coach carries the id its photo is read by',
  t_as(:M1, format('select my_wrapped(%L) #>> %L', :A, '{figures,coach_1_id}')), :C1);
select expect_text('one class, one coach (M2)',
  t_as(:M2, format('select concat_ws(%L, my_wrapped(%L) #>> %L, coalesce(my_wrapped(%L) #>> %L, %L))', ',', :A, '{figures,coach_1}', :A, '{figures,coach_2}', 'NONE')), 'Ben,NONE');
select expect_text('the class length comes from the class (50 minutes)',
  t_as(:M2, format('select my_wrapped(%L) #>> %L', :A, '{figures,minutes}')), '50');
select expect_text('Top X% is not sent for one class',
  t_as(:M2, format('select coalesce(my_wrapped(%L) #>> %L, %L)', :A, '{figures,top_percent}', 'NONE')), 'NONE');

-- What the page reads beside the card: the studio's class types and coaches.
select expect_text('a member reads their studio''s burn rates',
  t_as(:M1, format('select string_agg(name || %L || burn_rate, %L order by name) from class_types where studio_id = %L', ' ', ',', :A)), 'Flow 2,Sculpt 3');
select expect_text('a member of another studio reads none of them',
  t_as(:OTH, format('select count(*)::text from class_types where studio_id = %L', :A)), '0');

-- Paused: gone again for members, still there for the preview.
update wrapped_seasons set status = 'paused' where id = :SA;
select expect_text('paused: the member reads nothing again',
  t_as(:M1, format('select coalesce(my_wrapped(%L)::text, %L)', :A, 'NOTHING')), 'NOTHING');
select expect_text('paused: the owner still previews',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L) ->> %L', :SA, 'member', :M1, 'version')), 'full');
select expect_text('paused: the list is still there for the owner',
  t_as(:UOWNER, format('select jsonb_array_length(wrapped_eligible_members(%L))::text', :SA)), '3');

-- =============================================================================
-- 5. Grants and the anon surface
-- =============================================================================
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_text('signed-in people reach exactly these twenty-four (four more since build 3, eight more since build 4, seven more since build 6, one more in build 6b)',
  (select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')),
  'my_coach_wrapped,my_coach_wrapped_extras,my_coach_wrapped_home,my_wrapped,my_wrapped_extras,my_wrapped_home,my_wrapped_open,my_wrapped_selling,wrapped_admin,wrapped_coach_admin,wrapped_coach_preview_extras,wrapped_coach_send_test,wrapped_coach_set_goal,wrapped_coach_set_status,wrapped_eligible_members,wrapped_email_preview,wrapped_preview,wrapped_preview_extras,wrapped_preview_selling,wrapped_save_settings,wrapped_send_test,wrapped_set_coach_image,wrapped_set_font,wrapped_set_status');
select expect_true('the calculations stay closed to every client role',
  not exists (select 1 from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like 'wrapped\_%\_run' and (has_function_privilege('authenticated', p.oid, 'execute')
                                              or has_function_privilege('anon', p.oid, 'execute'))));
select expect_text('a member cannot call the calculation behind the list',
  t_as(:M1, format('select count(*)::text from wrapped_member_rows_run(%L, %L, now())', :A, :SA)), 'ERR 42501');
select expect_true('anon cannot read or write seasons',
  not has_table_privilege('anon', 'wrapped_seasons', 'select')
  and not has_table_privilege('anon', 'wrapped_seasons', 'insert'));
select expect_text('still nobody writes a season from the app',
  t_as(:UOWNER, format('update wrapped_seasons set status = %L where id = %L returning status', 'published', :SA)), 'ERR 42501');
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_2_test: all checks passed'; end $$;
