-- =============================================================================
-- Decision 151, build 5: the school list. UUID space: f151.
--
-- Covers the list a member reads (order kept, empty by default, nobody outside
-- the studio); the student's own choice kept through a pass; what the ID says
-- kept on a pass and on an unsure answer and returned to the staff list; an
-- unsigned answer keeping nothing; a deleted account forgetting both; Top
-- schools (five at most, most students first, then by name, spelling merged,
-- the period, who may call it); the grants; anon stays SIXTEEN.
-- =============================================================================
\set A   '''f1510000-0000-0000-0000-000000000001'''
\set B   '''f1510000-0000-0000-0000-000000000002'''
\set CT  '''f1510000-0000-0000-0000-0000000000c1'''
\set LOC '''f1510000-0000-0000-0000-00000000000c'''
\set RM  '''f1510000-0000-0000-0000-000000000b01'''
\set H   '''f1510000-0000-0000-0000-00000000a001'''
\set B1  '''f1510000-0000-0000-0000-00000000a002'''
\set B2  '''f1510000-0000-0000-0000-00000000a003'''
\set B3  '''f1510000-0000-0000-0000-00000000a004'''
\set B4  '''f1510000-0000-0000-0000-00000000a005'''
\set B5  '''f1510000-0000-0000-0000-00000000a006'''
\set F1  '''f1510000-0000-0000-0000-00000000a007'''
\set N1  '''f1510000-0000-0000-0000-00000000a008'''
\set OTH '''f1510000-0000-0000-0000-00000000a009'''
\set W1  '''f1510000-0000-0000-0000-00000000a00a'''
\set G1  '''f1510000-0000-0000-0000-00000000a011'''
\set G2  '''f1510000-0000-0000-0000-00000000a012'''
\set G3  '''f1510000-0000-0000-0000-00000000a013'''
\set K1  '''f1510000-0000-0000-0000-00000000a014'''
\set K2  '''f1510000-0000-0000-0000-00000000a015'''
\set UOWNER  '''f1510000-0000-0000-0000-0000000000a1'''
\set UDESK   '''f1510000-0000-0000-0000-0000000000a2'''
\set UCOACH  '''f1510000-0000-0000-0000-0000000000a3'''
\set UNOBODY '''f1510000-0000-0000-0000-00000000a0ff'''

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
declare v uuid := ('f1510000-0000-0000-0000-0000000e' || lpad(p_n::text, 4, '0'))::uuid;
        v_room uuid := ('f1510000-0000-0000-0000-0000000d' || lpad(p_n::text, 4, '0'))::uuid;
begin
  -- Its own room, so the classes here never overlap in one room.
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, 'f1510000-0000-0000-0000-000000000001', 'f1510000-0000-0000-0000-00000000000c', 'Room ' || p_n, 20);
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, name, starts_at, ends_at, capacity, booked_count, status)
  values (v, 'f1510000-0000-0000-0000-000000000001', 'f1510000-0000-0000-0000-0000000000c1',
          'f1510000-0000-0000-0000-00000000000c', v_room, 'Reformer',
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
                           'f1510000-0000-0000-0000-000000000001', p_occ, p_size));
  if r like 'ERR%' then raise exception 'begin refused: %', r; end if;
  v_pid := r::uuid;
  if xendit_activate_success_internal(v_pid, 'py-f151-' || v_pid::text) <> 'activated' then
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
  (:UOWNER), (:UDESK), (:UCOACH), ('f1510000-0000-0000-0000-0000000000b1'),
  (:H), (:B1), (:B2), (:B3), (:B4), (:B5), (:F1), (:N1), (:OTH), (:UNOBODY), (:G1), (:G2), (:G3), (:K1), (:K2);
insert into profiles (id, email) values
  (:UOWNER,'f151-owner@example.com'), (:UDESK,'f151-desk@example.com'), (:UCOACH,'f151-coach@example.com'),
  ('f1510000-0000-0000-0000-0000000000b1','f151-ownerb@example.com'),
  (:H,'f151-h@example.com'), (:B1,'f151-b1@example.com'), (:B2,'f151-b2@example.com'),
  (:B3,'f151-b3@example.com'), (:B4,'f151-b4@example.com'), (:B5,'f151-b5@example.com'),
  (:F1,'f151-f1@example.com'), (:N1,'f151-n1@example.com'), (:OTH,'f151-oth@example.com'),
  (:UNOBODY,'f151-nobody@example.com'),
  (:G1,'f151-g1@example.com'), (:G2,'f151-g2@example.com'), (:G3,'f151-g3@example.com'),
  (:K1,'f151-k1@example.com'), (:K2,'f151-k2@example.com');

insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Sales Studio','f151-a','Asia/Manila','PHP','active'),
  (:B,'Other Studio','f151-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, free_first_class_enabled, free_first_peak_allowed,
                             checkin_window_enforced, booking_window_days) values
  (:A, true, true, true, false, 60), (:B, true, false, true, false, 60);
insert into waiver_versions (studio_id, format, body, content_hash) values (:A, 'text', 'Waiver', 'f151hash');
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1510000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f151-owner@example.com','owner','active'),
  ('f1510000-0000-0000-0000-0000000aa0a2',:A,:UDESK,'f151-desk@example.com','front_desk','active'),
  ('f1510000-0000-0000-0000-0000000aa0a3',:A,:UCOACH,'f151-coach@example.com','instructor','active'),
  ('f1510000-0000-0000-0000-0000000aa0b1',:B,'f1510000-0000-0000-0000-0000000000b1','f151-ownerb@example.com','owner','active');
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256,
   key_last4, test_mode, connected_by) values
  (:A,'xendit','v1.opaque-secret','v1.opaque-token',
   encode(extensions.digest('goodtoken','sha256'),'hex'), 'tok0', true, :UOWNER);
-- Members use their user id as their member id here, to keep the cases short.
insert into members (id, studio_id, first_name, last_name, email, status, user_id, waiver_signed_at) values
  (:H ,:A,'Hana','Host','f151-h@example.com','active',:H, now()),
  (:B1,:A,'Bea','Uno','f151-b1@example.com','active',:B1, now()),
  (:B2,:A,'Cora','Dos','f151-b2@example.com','active',:B2, now()),
  (:B3,:A,'Dani','Tres','f151-b3@example.com','active',:B3, now()),
  (:B4,:A,'Elle','Kuatro','f151-b4@example.com','active',:B4, now()),
  (:B5,:A,'Fia','Singko','f151-b5@example.com','active',:B5, now()),
  (:F1,:A,'Gia','First','f151-f1@example.com','active',:F1, now()),
  (:N1,:A,'Nia','Noshow','f151-n1@example.com','active',:N1, now()),
  (:W1,:A,'Wen','Waits','f151-w1@example.com','active', null, now()),
  (:G1,:A,'Gab','Sais','f151-g1@example.com','active',:G1, now()),
  (:G2,:A,'Hil','Pito','f151-g2@example.com','active',:G2, now()),
  (:G3,:A,'Ines','Walo','f151-g3@example.com','active',:G3, now()),
  (:K1,:A,'Kai','Siyam','f151-k1@example.com','active',:K1, now()),
  (:K2,:A,'Lia','Sampu','f151-k2@example.com','active',:K2, now()),
  (:OTH,:B,'Olli','Other','f151-oth@example.com','active',:OTH, now());
insert into locations (id, studio_id, name, is_primary) values (:LOC,:A,'Main',true);
insert into rooms (id, studio_id, location_id, name, capacity) values (:RM,:A,:LOC,'Studio A',20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values (:CT,:A,'Reformer',50,8);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, visibility, status) values
  ('f1510000-0000-0000-0000-0000000000d1',:A,'Single Drop-in','drop_in',105000,'PHP',1,'public','active');

update studio_settings
   set bestie_price_pair_cents = 89000, bestie_price_group_cents = 45000,
       bestie_verify_until = date '2027-07-31',
       flex_deadline_mode = 'hours_before', flex_deadline_hours = 12
 where studio_id = :A;


-- The server's signature, made here with the same key the studio holds.
create or replace function t_sig(p_id uuid, p_result text, p_school text, p_expires date, p_ts bigint)
returns text language sql security definer as $$
  select push_sign(repeat('cd', 32), p_ts,
    p_id::text || '|' || coalesce(p_result,'') || '|' || coalesce(p_school,'') || '|' || coalesce(p_expires::text,''));
$$;
grant execute on function t_sig(uuid, text, text, date, bigint) to authenticated;
create or replace function t_now() returns bigint language sql as $$ select extract(epoch from now())::bigint $$;
grant execute on function t_now() to authenticated;
-- Begin a check as the member, with the school they chose. Gives back its id.
create or replace function t_begin(p_user uuid, p_school text) returns uuid language plpgsql as $$
declare r text;
begin
  r := t_as(p_user, format('select student_check_begin(%L, %L)::text', 'f1510000-0000-0000-0000-000000000001', p_school));
  if r like 'ERR%' then raise exception 'begin refused: %', r; end if;
  return (r::jsonb ->> 'id')::uuid;
end $$;
-- Save a signed answer as the member. p_school is what the ID says.
create or replace function t_finish(p_user uuid, p_id uuid, p_result text, p_school text) returns text language plpgsql as $$
begin
  return t_as(p_user, format(
    'select student_check_finish(%L, %L, %L, null, null, t_now(), t_sig(%L, %L, %L, null, t_now())) ->> ''result''',
    p_id, p_result, p_school, p_id, p_result, p_school));
end $$;
create or replace function t_col(p_id uuid, p_col text) returns text language plpgsql as $$
declare r text;
begin execute format('select %I::text from student_checks where id = %L', p_col, p_id) into r; return r; end $$;

select t_as(:UOWNER, format('select set_push_dispatch_key(%L, repeat(''cd'', 32))::text', :A));
select expect_true('the key reads back', push_dispatch_key(:A) = repeat('cd', 32));

-- =============================================================================
-- 1. The setting and who reads the list (8 (a), 8 (b)).
-- =============================================================================
select expect_true('the list is empty by default', (select bestie_schools is null from studio_settings where studio_id = :A));
select expect_text('no list: a member reads an empty list', t_as(:H, format('select student_schools(%L)::text', :A)), '[]');
select expect_text('a studio with no settings row reads an empty list, never an error',
  t_as(:H, format('select student_schools(%L)::text', 'f1510000-0000-0000-0000-0000000fffff')), '[]');

select expect_text('the owner saves the list through the settings row',
  t_as(:UOWNER, format('update studio_settings set bestie_schools = array[''UP Diliman'',''Ateneo de Manila University'',''De La Salle University''] where studio_id = %L returning ''saved''', :A)), 'saved');
select expect_true('the front desk cannot save it',
  t_as(:UDESK, format('update studio_settings set bestie_schools = array[''X School''] where studio_id = %L returning ''saved''', :A)) is distinct from 'saved');
select expect_true('a member cannot save it',
  t_as(:H, format('update studio_settings set bestie_schools = array[''X School''] where studio_id = %L returning ''saved''', :A)) is distinct from 'saved');
select expect_text('a member reads the list in the order entered',
  t_as(:H, format('select student_schools(%L)::text', :A)),
  '["UP Diliman", "Ateneo de Manila University", "De La Salle University"]');
select expect_text('the front desk reads it too',
  (t_as(:UDESK, format('select jsonb_array_length(student_schools(%L))::text', :A))), '3');
select expect_text('a signed-in stranger reads an empty list', t_as(:UNOBODY, format('select student_schools(%L)::text', :A)), '[]');
select expect_text('a member of another studio reads an empty list', t_as(:OTH, format('select student_schools(%L)::text', :A)), '[]');
select expect_text('another studio''s owner reads an empty list',
  t_as('f1510000-0000-0000-0000-0000000000b1', format('select student_schools(%L)::text', :A)), '[]');
select expect_text('the other studio has no list of its own',
  t_as(:OTH, format('select student_schools(%L)::text', :B)), '[]');
select expect_true('anon cannot call it',
  not has_function_privilege('anon', 'student_schools(uuid)', 'execute'));

-- =============================================================================
-- 2. What is saved (8 (c), 8 (e)).
-- =============================================================================
update studio_settings set bestie_enabled = true where studio_id = :A;

-- A pass: school becomes what the ID says, as before. The choice is kept.
select set_config('t.c1', t_begin(:B2, 'UP Diliman')::text, false);
select expect_text('begin saves the school as before', t_col(current_setting('t.c1')::uuid, 'school'), 'UP Diliman');
select expect_text('and keeps the choice beside it', t_col(current_setting('t.c1')::uuid, 'school_chosen'), 'UP Diliman');
select expect_true('nothing is read from the ID yet', t_col(current_setting('t.c1')::uuid, 'school_read') is null);
select expect_text('a signed pass is a pass',
  t_finish(:B2, current_setting('t.c1')::uuid, 'pass', 'University of the Philippines Diliman'), 'pass');
select expect_text('a pass replaces the school with what the ID says, as before',
  t_col(current_setting('t.c1')::uuid, 'school'), 'University of the Philippines Diliman');
select expect_text('the choice is still there', t_col(current_setting('t.c1')::uuid, 'school_chosen'), 'UP Diliman');
select expect_text('what the ID says is kept', t_col(current_setting('t.c1')::uuid, 'school_read'), 'University of the Philippines Diliman');
select expect_text('the student record holds what the ID says, as before',
  (select school from member_students where member_id = :B2), 'University of the Philippines Diliman');

-- Unsure, signed, with a different school on the ID: the staff list shows both.
select set_config('t.c2', t_begin(:B4, 'De La Salle University')::text, false);
insert into storage.objects (bucket_id, name)
values ('student-ids', 'f1510000-0000-0000-0000-000000000001/' || :B4 || '/' || current_setting('t.c2') || '.jpg');
select expect_text('a signed unsure answer goes to the staff list',
  t_finish(:B4, current_setting('t.c2')::uuid, 'unsure', 'Far Eastern University'), 'unsure');
select expect_text('the chosen school is unchanged', t_col(current_setting('t.c2')::uuid, 'school'), 'De La Salle University');
select expect_text('what the ID says is kept beside it', t_col(current_setting('t.c2')::uuid, 'school_read'), 'Far Eastern University');
select expect_text('it is waiting for a person', t_col(current_setting('t.c2')::uuid, 'status'), 'unsure');
select expect_text('the staff list returns the chosen school',
  t_as(:UDESK, format('select student_checks_list(%L) -> ''waiting'' -> 0 ->> ''school''', :A)), 'De La Salle University');
select expect_text('and the school the AI read',
  t_as(:UDESK, format('select student_checks_list(%L) -> ''waiting'' -> 0 ->> ''school_read''', :A)), 'Far Eastern University');
select expect_text('a member cannot open the staff list', t_as(:H, format('select student_checks_list(%L)::text', :A)), 'ERR PT403');
select expect_text('a stranger cannot either', t_as(:UNOBODY, format('select student_checks_list(%L)::text', :A)), 'ERR PT403');

-- An answer with no good signature keeps nothing the caller sent.
select set_config('t.c3', t_begin(:B5, 'UST')::text, false);
insert into storage.objects (bucket_id, name)
values ('student-ids', 'f1510000-0000-0000-0000-000000000001/' || :B5 || '/' || current_setting('t.c3') || '.jpg');
select expect_text('an unsigned pass is not believed',
  t_as(:B5, format('select student_check_finish(%L, ''pass'', ''Made Up'', null, null, t_now(), repeat(''ab'', 32)) ->> ''result''', current_setting('t.c3'))), 'unsure');
select expect_true('and the school it claimed is not kept', t_col(current_setting('t.c3')::uuid, 'school_read') is null);
select expect_text('the choice is unchanged', t_col(current_setting('t.c3')::uuid, 'school'), 'UST');
select expect_true('the student has no record', not exists (select 1 from member_students where member_id = :B5));

-- A refused ID keeps no school from the ID.
select set_config('t.c4', t_begin(:N1, 'Zeta College')::text, false);
select expect_true('a signed refusal is saved as refused',
  t_finish(:N1, current_setting('t.c4')::uuid, 'fail', null) is not distinct from 'fail');
select expect_true('and nothing is read into it', t_col(current_setting('t.c4')::uuid, 'school_read') is null);

-- Somebody else's check stays closed.
select expect_text('a member cannot answer another member''s check',
  t_as(:H, format('select student_check_finish(%L, ''pass'', ''X School'', null, null, t_now(), t_sig(%L, ''pass'', ''X School'', null, t_now()))::text',
                  current_setting('t.c4'), current_setting('t.c4'))), 'ERR PT403');

-- A deleted account keeps no school of any kind (8 (e)).
update members set deleted_at = now() where id = :B4;
select expect_true('a deleted account: the school is forgotten', t_col(current_setting('t.c2')::uuid, 'school') is null);
select expect_true('the choice is forgotten', t_col(current_setting('t.c2')::uuid, 'school_chosen') is null);
select expect_true('what the ID said is forgotten', t_col(current_setting('t.c2')::uuid, 'school_read') is null);
update members set deleted_at = null where id = :B4;

-- =============================================================================
-- 3. Top schools (8 (f)).
-- =============================================================================
select expect_text('before any group: an empty list for the owner',
  t_as(:UOWNER, format('select bestie_top_schools(%L)::text', :A)), '[]');

-- The rest of the choices. B2 chose UP Diliman above and passed; B5 chose UST.
select t_begin(:H,  'Ateneo de Manila University');
select t_begin(:B1, 'ateneo de manila university');
select t_begin(:B3, 'UP Diliman');
select t_begin(:B4, 'De La Salle University');
select t_begin(:G1, '  UP Diliman ');
select t_begin(:K1, 'FEU');
select t_begin(:K2, 'Zeta College');
-- G2 never uploaded; the desk checked the ID, so only the student record has a school.
insert into member_students (member_id, studio_id, verified, school, verified_until)
values (:G2, :A, true, 'Mapua', date '2027-07-31');
-- G3 has no school anywhere.

select set_config('t.o1', t_class(1, 96)::text, false);
select set_config('t.o2', t_class(2, 120)::text, false);
select set_config('t.o3', t_class(3, 144)::text, false);
select set_config('t.o4', t_class(4, 168)::text, false);
select set_config('t.g1', t_group(:H,  current_setting('t.o1')::uuid, 6, array[:B1,:B2,:B3,:B4,:B5]::uuid[], interval '0')::text, false);
select set_config('t.g2', t_group(:G1, current_setting('t.o2')::uuid, 3, array[:G2,:G3]::uuid[], interval '0')::text, false);
-- Paid 40 days ago: outside a one week period.
select set_config('t.g3', t_group(:K1, current_setting('t.o3')::uuid, 2, array[:K2]::uuid[], interval '40 days')::text, false);
-- A group with a seat nobody claimed: only the host is seated.
select set_config('t.g4', t_group(:N1, current_setting('t.o4')::uuid, 2, array[]::uuid[], interval '0')::text, false);

-- Seated: H, B1 (Ateneo, two spellings), B2, B3, G1 (UP Diliman), B4 (De La
-- Salle), B5 (UST), G2 (Mapua, from the record), G3 (none), K1 (FEU), K2 (Zeta),
-- N1 (Zeta). Seven schools; five are shown.
select expect_text('five at most, most students first, then by name',
  t_as(:UOWNER, format('select bestie_top_schools(%L)::text', :A)),
  '[{"school": "UP Diliman", "students": 3}, {"school": "Ateneo de Manila University", "students": 2}, {"school": "Zeta College", "students": 2}, {"school": "De La Salle University", "students": 1}, {"school": "FEU", "students": 1}]');
select expect_num('never more than five',
  (t_as(:UOWNER, format('select jsonb_array_length(bestie_top_schools(%L))::text', :A)))::bigint, 5);
select expect_text('a student who passed is counted under the school they chose',
  t_as(:UOWNER, format('select bestie_top_schools(%L) -> 0 ->> ''students''', :A)), '3');

-- The period: the group paid 40 days ago drops out, so FEU and one Zeta go.
select expect_text('this week only',
  t_as(:UOWNER, format('select bestie_top_schools(%L, %L, %L)::text', :A, studio_today(:A) - 7, studio_today(:A))),
  '[{"school": "UP Diliman", "students": 3}, {"school": "Ateneo de Manila University", "students": 2}, {"school": "De La Salle University", "students": 1}, {"school": "Mapua", "students": 1}, {"school": "UST", "students": 1}]');
select expect_text('a period with no groups is an empty list',
  t_as(:UOWNER, format('select bestie_top_schools(%L, %L, %L)::text', :A, studio_today(:A) - 400, studio_today(:A) - 300)), '[]');

-- A cancelled group is not counted.
update bestie_groups set status = 'cancelled' where id = current_setting('t.g2')::uuid;
select expect_text('a cancelled group is left out',
  t_as(:UOWNER, format('select bestie_top_schools(%L, %L, %L)::text', :A, studio_today(:A) - 7, studio_today(:A))),
  '[{"school": "Ateneo de Manila University", "students": 2}, {"school": "UP Diliman", "students": 2}, {"school": "De La Salle University", "students": 1}, {"school": "UST", "students": 1}, {"school": "Zeta College", "students": 1}]');
update bestie_groups set status = 'paid' where id = current_setting('t.g2')::uuid;

-- The card's own figures are the same function as before, and agree on who is seated.
select expect_text('the Sales card still counts everyone seated',
  t_as(:UOWNER, format('select bestie_sales_stats(%L) ->> ''people''', :A)), '12');

-- Who may call it.
select expect_text('the front desk does not see Top schools', t_as(:UDESK, format('select bestie_top_schools(%L)::text', :A)), 'ERR PT403');
select expect_text('a coach does not', t_as(:UCOACH, format('select bestie_top_schools(%L)::text', :A)), 'ERR PT403');
select expect_text('a member does not', t_as(:H, format('select bestie_top_schools(%L)::text', :A)), 'ERR PT403');
select expect_text('a stranger does not', t_as(:UNOBODY, format('select bestie_top_schools(%L)::text', :A)), 'ERR PT403');
select expect_text('another studio''s owner does not',
  t_as('f1510000-0000-0000-0000-0000000000b1', format('select bestie_top_schools(%L)::text', :A)), 'ERR PT403');
select expect_text('and reads an empty list for a studio that never turned Bestie Pass on',
  t_as('f1510000-0000-0000-0000-0000000000b1', format('select bestie_top_schools(%L)::text', :B)), '[]');

-- =============================================================================
-- 4. Grants and the anon surface.
-- =============================================================================
select expect_true('signed-in people still reach the two re-issued functions',
  has_function_privilege('authenticated', 'student_check_finish(uuid,text,text,date,text,bigint,text)', 'execute')
  and has_function_privilege('authenticated', 'student_checks_list(uuid)', 'execute'));
select expect_true('no client reaches the two trigger functions',
  not has_function_privilege('authenticated', 'tg_student_forget_deleted()', 'execute')
  and not has_function_privilege('authenticated', 'tg_student_school_chosen()', 'execute')
  and not has_function_privilege('anon', 'tg_student_school_chosen()', 'execute'));
select expect_num('anon reaches no Bestie or student function',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and (p.proname like '%bestie%' or p.proname like '%student%') and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('signed-in people reach exactly fourteen Bestie functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%bestie%' and has_function_privilege('authenticated', p.oid, 'execute')), 14);
select expect_num('and exactly ten student functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like 'student%' and has_function_privilege('authenticated', p.oid, 'execute')), 10);
select expect_true('signed-in people cannot write a check directly',
  not has_table_privilege('authenticated', 'student_checks', 'insert')
  and not has_table_privilege('authenticated', 'student_checks', 'update'));
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'bestie_schools_test: all checks passed'; end $$;
