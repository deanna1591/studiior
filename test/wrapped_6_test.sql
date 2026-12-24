-- =============================================================================
-- Decision 152, build 6: the coach version.
-- UUID space: f157.
--
-- Covers: a draft coach version shows nothing to a coach (card, extras, banner,
-- goal), whatever the member version's state is, and publishing to coaches
-- never shows anything to a member; an eligible coach sees only their own
-- figures and regulars; a coach with no class with a checked-in member, a
-- member, a coach of another studio, a stranger and anon get nothing; the
-- payload carries no pay figure and no ranking; the goal is saved, changed and
-- read back, one row per coach and season, and only by the coach; publish to
-- coaches tells each eligible coach once (email with a login, push with a
-- device), pause holds what has not left and hides the page, resume sends only
-- what was held, and a second pause and resume sends nothing more; publishing
-- early needs the owner and a second confirmation; the test email goes to the
-- sender only; the coach email wording; grants; anon stays SIXTEEN.
--
-- The season ended yesterday, so publishing it is the ordinary publish.
-- Made-up people only.
-- =============================================================================
\set A   '''f1570000-0000-0000-0000-000000000001'''
\set B   '''f1570000-0000-0000-0000-000000000002'''
\set LOC '''f1570000-0000-0000-0000-00000000000c'''
\set SA  '''f1570000-0000-0000-0000-0000000005a1'''
\set SB  '''f1570000-0000-0000-0000-0000000005b1'''
\set UOWNER  '''f1570000-0000-0000-0000-0000000000a1'''
\set UMGR    '''f1570000-0000-0000-0000-0000000000a2'''
\set UC1     '''f1570000-0000-0000-0000-0000000000c1'''
\set UC2     '''f1570000-0000-0000-0000-0000000000c2'''
\set UC3     '''f1570000-0000-0000-0000-0000000000c3'''
\set UOWNERB '''f1570000-0000-0000-0000-0000000000b1'''
\set UCB     '''f1570000-0000-0000-0000-0000000000b2'''
\set UNOBODY '''f1570000-0000-0000-0000-0000000000ff'''
\set M1  '''f1570000-0000-0000-0000-00000000a001'''
\set M2  '''f1570000-0000-0000-0000-00000000a002'''
\set M3  '''f1570000-0000-0000-0000-00000000a003'''
\set M4  '''f1570000-0000-0000-0000-00000000a004'''
\set C1  '''f1570000-0000-0000-0000-0000000d00d1'''
\set C2  '''f1570000-0000-0000-0000-0000000d00d2'''
\set C3  '''f1570000-0000-0000-0000-0000000d00d3'''
\set C4  '''f1570000-0000-0000-0000-0000000d00d4'''
\set CB  '''f1570000-0000-0000-0000-0000000d00db'''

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
  select ('f1570000-0000-0000-0000-0000000e' || p_s::text || lpad(p_n::text, 3, '0'))::uuid $$;
create or replace function t_cls(p_studio uuid, p_s int, p_n int, p_days_ago int, p_coach uuid) returns uuid language plpgsql as $$
declare v_room uuid := ('f1570000-0000-0000-0000-0000000b' || p_s::text || lpad(p_n::text, 3, '0'))::uuid;
        v_start timestamptz := date_trunc('hour', now()) - make_interval(days => p_days_ago);
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  select v_room, p_studio, l.id, 'Room ' || p_n, 20 from locations l where l.studio_id = p_studio limit 1;
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  select t_k(p_s, p_n), p_studio, ct.id, l.id, v_room, p_coach, 'Class',
         v_start, v_start + interval '50 minutes', 6, 0, 'scheduled', false
    from class_types ct, locations l where ct.studio_id = p_studio and l.studio_id = p_studio limit 1;
  return t_k(p_s, p_n);
end $$;
create or replace function t_book(p_studio uuid, p_s int, p_n int, p_member uuid) returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values (p_studio, t_k(p_s, p_n), p_member, 'attended', now() - interval '90 days', false);
end $$;
-- The coach emails queued for a login, and the coach pushes.
create or replace function t_emails(p_user uuid, p_status text default null) returns bigint language sql stable as $$
  select count(*) from notifications n
   where n.template_key = 'wrapped_coach_ready' and n.user_id = p_user
     and (p_status is null or n.status::text = p_status) $$;
create or replace function t_pushes(p_user uuid, p_status text default null) returns bigint language sql stable as $$
  select count(*) from push_outbox o
   where o.user_id = p_user and o.payload ->> 'url' like '%/instructor/wrapped'
     and (p_status is null or o.status::text = p_status) $$;
create or replace function t_txt(p_user uuid) returns text language sql stable as $$
  select r.subject || E'\n' || r.text_body from notifications n, render_notification(n.id) r
   where n.template_key = 'wrapped_coach_ready' and n.user_id = p_user and n.status = 'scheduled' $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UMGR), (:UC1), (:UC2), (:UC3), (:UOWNERB), (:UCB), (:UNOBODY), (:M1), (:M2), (:M3), (:M4);
insert into profiles (id, email)
select id, 'f157-' || right(id::text, 4) || '@example.com' from auth.users where id::text like 'f1570000%';
update profiles set full_name = 'Dee Owner' where id = :UOWNER;
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:A,'Coach Studio','f157-a','Asia/Manila','PHP','PH','active'),
  (:B,'Other Studio','f157-b','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, opened_on, require_waiver) values (:A, null, false), (:B, null, false);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1570000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f157-owner@example.com','owner','active'),
  ('f1570000-0000-0000-0000-0000000aa0a2',:A,:UMGR,'f157-mgr@example.com','manager','active'),
  ('f1570000-0000-0000-0000-0000000aa0c1',:A,:UC1,'f157-c1@example.com','instructor','active'),
  ('f1570000-0000-0000-0000-0000000aa0c2',:A,:UC2,'f157-c2@example.com','instructor','active'),
  ('f1570000-0000-0000-0000-0000000aa0c3',:A,:UC3,'f157-c3@example.com','instructor','active'),
  ('f1570000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f157-ownerb@example.com','owner','active'),
  ('f1570000-0000-0000-0000-0000000aa0b2',:B,:UCB,'f157-cb@example.com','instructor','active');
--  C1 Ana   three classes, a login and a device     email and push
--  C2 Ben   one class, a login, no device           email only
--  C3 Cy    one class that ran with nobody in it    not eligible: nothing
--  C4 Dot   one class, no login                     eligible, told nothing
--  CB       a coach of the other studio
insert into instructors (id, studio_id, display_name, staff_id) values
  (:C1,:A,'Ana Made','f1570000-0000-0000-0000-0000000aa0c1'),
  (:C2,:A,'Ben Up','f1570000-0000-0000-0000-0000000aa0c2'),
  (:C3,:A,'Cy Quiet','f1570000-0000-0000-0000-0000000aa0c3'),
  (:C4,:A,'Dot Nologin',null),
  (:CB,:B,'Bea Other','f1570000-0000-0000-0000-0000000aa0b2');
insert into members (id, studio_id, first_name, last_name, email, status, user_id) values
  (:M1,:A,'Maxi','One','f157-m1@example.com','active',:M1),
  (:M2,:A,'Solo','Two','f157-m2@example.com','active',:M2),
  (:M3,:A,'Pax','Three','f157-m3@example.com','active',:M3),
  (:M4,:A,'Rene','Four','f157-m4@example.com','active',:M4);
insert into locations (id, studio_id, name, is_primary) values
  (:LOC,:A,'Main',true), ('f1570000-0000-0000-0000-00000000000d',:B,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  ('f1570000-0000-0000-0000-0000000000c1',:A,'Flow',50,6,2),
  ('f1570000-0000-0000-0000-0000000000c2',:B,'Flow',50,6,2);
insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on) values
  (:SA,:A,'Test Wrapped: Season One', current_date - 56, current_date - 1),
  (:SB,:B,'Other Wrapped', current_date - 56, current_date - 1);
insert into device_tokens (user_id, studio_id, platform, token) values (:UC1, :A, 'ios', 'f157-device-token-c1');

select t_cls(:A, 1, 1, 40, :C1); select t_cls(:A, 1, 2, 30, :C1); select t_cls(:A, 1, 3, 20, :C1);
select t_cls(:A, 1, 4, 25, :C2);
select t_cls(:A, 1, 5, 22, :C3);   -- ran with nobody in it
select t_cls(:A, 1, 6, 18, :C4);
select t_cls(:B, 2, 1, 30, :CB);
select t_book(:A, 1, 1, :M1); select t_book(:A, 1, 2, :M1); select t_book(:A, 1, 3, :M1);
select t_book(:A, 1, 1, :M2);
select t_book(:A, 1, 4, :M3);
select t_book(:A, 1, 6, :M4);

-- =============================================================================
-- 1. A draft coach version shows nothing to a coach
-- =============================================================================
select expect_true('the season starts as a draft for coaches',
  (select coach_published_at is null and coach_paused_at is null from wrapped_seasons where id = :SA));
select expect_true('draft: the coach has no page', t_as(:UC1, format('select my_coach_wrapped(%L)', :A)) is null);
select expect_true('draft: nothing beside the figures', t_as(:UC1, format('select my_coach_wrapped_extras(%L)', :A)) is null);
select expect_true('draft: no banner', t_as(:UC1, format('select my_coach_wrapped_home(%L)', :A)) is null);
select expect_text('draft: no goal can be saved',
  t_as(:UC1, format('select wrapped_coach_set_goal(%L, %L, 10)', :A, 'classes')), 'ERR PT403');

-- the member version published does not open the coach version
update wrapped_seasons set status = 'published', published_at = now() where id = :SA;
select expect_true('members published, coaches draft: the coach still has no page',
  t_as(:UC1, format('select my_coach_wrapped(%L)', :A)) is null);
select expect_true('members published, coaches draft: still no banner',
  t_as(:UC1, format('select my_coach_wrapped_home(%L)', :A)) is null);
update wrapped_seasons set status = 'draft', published_at = null where id = :SA;

-- the owner still previews a draft
select expect_text('the owner previews a coach while it is a draft',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L) -> %L ->> %L', :SA, 'coach', :C1, 'figures', 'classes_taught')), '3');
select expect_text('and reads what the preview needs beside the figures',
  t_as(:UOWNER, format('select wrapped_coach_preview_extras(%L, %L) -> %L ->> %L', :SA, :C1, 'coach', 'first_name')), 'Ana');
select expect_text('a coach cannot use the staff preview',
  t_as(:UC1, format('select wrapped_coach_preview_extras(%L, %L)', :SA, :C1)), 'ERR PT403');
select expect_text('nor a member', t_as(:M1, format('select wrapped_coach_preview_extras(%L, %L)', :SA, :C1)), 'ERR PT403');
select expect_text('nor the owner of another studio',
  t_as(:UOWNERB, format('select wrapped_coach_preview_extras(%L, %L)', :SA, :C1)), 'ERR PT403');

-- =============================================================================
-- 2. Who would be told, and the Coaches block
-- =============================================================================
select expect_text('eligible: a coach with a class with a checked-in member (not the one whose class ran with nobody)',
  (select string_agg(t.coach, ',' order by t.coach) from wrapped_coach_targets_run(:A, :SA) t), 'Ana Made,Ben Up,Dot Nologin');
select expect_text('email needs a login, push needs a device',
  (select string_agg(t.first_name || ':' || t.email_ok::text || ':' || t.push_ok::text, ',' order by t.coach)
     from wrapped_coach_targets_run(:A, :SA) t), 'Ana:true:true,Ben:true:false,Dot:false:false');
select expect_text('the Coaches block: draft, three eligible coaches',
  t_as(:UOWNER, format('select (j ->> %L) || %L || jsonb_array_length(j -> %L) from (select wrapped_coach_admin(%L) j) x',
       'coach_status', ':', 'coaches', :SA)), 'draft:3');
select expect_text('a coach cannot open the Coaches block', t_as(:UC1, format('select wrapped_coach_admin(%L)', :SA)), 'ERR PT403');
select expect_text('nor a member', t_as(:M1, format('select wrapped_coach_admin(%L)', :SA)), 'ERR PT403');

-- =============================================================================
-- 3. The test email goes to the sender only
-- =============================================================================
select expect_text('the owner sends herself the coach email',
  t_as(:UOWNER, format('select wrapped_coach_send_test(%L) ->> %L', :SA, 'to_email')), 'f157-owner@example.com');
select expect_num('one test email, addressed by its own to_email',
  (select count(*) from notifications where template_key = 'wrapped_coach_ready'
      and payload ->> 'to_email' = 'f157-owner@example.com' and user_id is null), 1);
select expect_true('the test reads as the coach email with sample figures',
  (select r.subject = '[Sample] Dee, open your year-end Wrapped with Coach Studio'
      and r.text_body like E'Sample email.%Hi Dee,%\n24\nclasses taught this season%'
      and coalesce(array_length(r.stripped, 1), 0) = 0
     from notifications n, render_notification(n.id) r
    where n.template_key = 'wrapped_coach_ready' and n.payload ->> 'to_email' = 'f157-owner@example.com'));
select expect_num('a test tells no coach', (select count(*) from wrapped_coach_sends), 0);
select expect_num('and sends no push', (select count(*) from push_outbox where payload ->> 'url' like '%/instructor/wrapped'), 0);
select expect_true('the season is still a draft for coaches after a test',
  (select coach_published_at is null from wrapped_seasons where id = :SA));
select expect_text('a coach cannot send the test', t_as(:UC1, format('select wrapped_coach_send_test(%L)', :SA)), 'ERR PT403');
delete from notifications where template_key = 'wrapped_coach_ready' and payload ->> 'to_email' = 'f157-owner@example.com';

-- =============================================================================
-- 4. Publishing to coaches
-- =============================================================================
select expect_text('a coach cannot publish', t_as(:UC1, format('select wrapped_coach_set_status(%L, %L)', :SA, 'publish')), 'ERR PT403');
select expect_text('nor a member', t_as(:M1, format('select wrapped_coach_set_status(%L, %L)', :SA, 'publish')), 'ERR PT403');
select expect_text('nor the owner of another studio',
  t_as(:UOWNERB, format('select wrapped_coach_set_status(%L, %L)', :SA, 'publish')), 'ERR PT403');
select expect_text('a draft cannot be paused', t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L)', :SA, 'pause')), 'ERR PT409');

-- before the season ends: the owner only, and only with the second confirmation
update wrapped_seasons set ends_on = current_date + 3 where id = :SA;
select expect_text('early: a manager is refused even with the confirmation',
  t_as(:UMGR, format('select wrapped_coach_set_status(%L, %L, true)', :SA, 'publish')), 'ERR PT422');
select expect_text('early: the owner is refused without the second confirmation',
  t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L)', :SA, 'publish')), 'ERR PT422');
select expect_num('a refused publish tells nobody', (select count(*) from wrapped_coach_sends), 0);
update wrapped_seasons set ends_on = current_date - 1 where id = :SA;

select expect_text('a manager publishes to coaches once the season has ended: two emails, one push',
  t_as(:UMGR, format('select (j ->> %L) || %L || (j ->> %L) || %L || (j ->> %L) from (select wrapped_coach_set_status(%L, %L) j) x',
       'coach_status', ':', 'emails', ':', 'pushes', :SA, 'publish')), 'published:2:1');
select expect_num('Ana: one email', t_emails(:UC1), 1);
select expect_num('Ana: one push', t_pushes(:UC1), 1);
select expect_num('Ben: one email', t_emails(:UC2), 1);
select expect_num('Ben: no push (no device)', t_pushes(:UC2), 0);
select expect_num('Cy, whose class ran with nobody in it: nothing', t_emails(:UC3) + t_pushes(:UC3), 0);
select expect_text('one row per coach and channel told',
  (select string_agg(right(instructor_id::text, 1) || ':' || channel || ':' || state, ',' order by instructor_id, channel)
     from wrapped_coach_sends), '1:email:queued,1:push:queued,2:email:queued');
select expect_num('no member was told anything',
  (select count(*) from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first')), 0);
select expect_num('no member send row was written', (select count(*) from wrapped_sends), 0);
select expect_text('the member version is still a draft', (select status from wrapped_seasons where id = :SA), 'draft');
select expect_true('publishing to coaches shows a member nothing',
  t_as(:M1, format('select my_wrapped(%L)', :A)) is null and t_as(:M1, format('select my_wrapped_home(%L)', :A)) is null);
select expect_text('publishing twice is refused', t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L)', :SA, 'publish')), 'ERR PT409');
select expect_num('and tells nobody again', (select count(*) from wrapped_coach_sends), 3);
select expect_true('the publish is on the audit log',
  exists (select 1 from audit_logs where studio_id = :A and action = 'wrapped_season.coach_published' and entity_id = :SA));

-- the email
select expect_true('the coach email: subject shaped "{first_name}, ..."', t_txt(:UC1) like 'Ana, open your year-end Wrapped with Coach Studio%');
select expect_true('greeting, the figures, the link and the sign-off',
  t_txt(:UC1) like E'%Hi Ana,\n\nWe wrapped up your whole year of teaching at Coach Studio, and there are a few surprises inside.\n\nWe''ll give you one for free\n3\nclasses taught this season\n\n%'
  and t_txt(:UC1) like '%/instructor/wrapped%'
  and t_txt(:UC1) like E'%Thank you!\n\nCoach Studio%');
select expect_true('one class is worded in the singular',
  t_txt(:UC2) like E'%\n1\nclass taught this season%');
select expect_true('no em dash, no pay word, no unfilled token',
  t_txt(:UC1) !~ '—' and t_txt(:UC1) !~* 'pay|earn|₱' and t_txt(:UC1) !~ '\{[a-z_]+\}');
select expect_text('the push: its own title and link',
  (select (payload ->> 'title') || ' | ' || (payload ->> 'body') from push_outbox where user_id = :UC1 and payload ->> 'url' like '%/instructor/wrapped'),
  'Your ' || extract(year from current_date - 1)::int || ' Wrapped with Test is here 🎀 | Ana, you taught 3 classes this season. Open your Wrapped.');

-- =============================================================================
-- 5. The coach sees only their own figures and regulars
-- =============================================================================
select set_config('t.c1', t_as(:UC1, format('select my_coach_wrapped(%L)', :A)), false);
select set_config('t.c2', t_as(:UC2, format('select my_coach_wrapped(%L)', :A)), false);
select expect_text('Ana sees her own card', current_setting('t.c1')::jsonb -> 'figures' ->> 'coach', 'Ana Made');
select expect_text('her three classes', current_setting('t.c1')::jsonb -> 'figures' ->> 'classes_taught', '3');
select expect_text('and her own regular, by first name', current_setting('t.c1')::jsonb -> 'figures' ->> 'regular_1', 'Maxi');
select expect_text('Ben sees his own card', current_setting('t.c2')::jsonb -> 'figures' ->> 'coach', 'Ben Up');
select expect_text('his one class', current_setting('t.c2')::jsonb -> 'figures' ->> 'classes_taught', '1');
select expect_true('Ben''s page names nobody from Ana''s classes and not Ana',
  current_setting('t.c2') !~ 'Maxi|Solo|Ana');
select expect_true('Ana''s page names nobody from Ben''s class and not Ben', current_setting('t.c1') !~ 'Pax|Ben');
select expect_true('no pay figure and no ranking in what a coach receives',
  current_setting('t.c1') !~* 'pay|earn|cents|amount|holding|rank|salary'
  and t_as(:UC1, format('select my_coach_wrapped_extras(%L)', :A)) !~* 'pay|earn|cents|amount|holding|rank|salary');
select expect_true('no cancelled or empty class count either',
  current_setting('t.c1') !~* 'cancel|empty');
select expect_text('the banner shows for an eligible coach',
  t_as(:UC1, format('select my_coach_wrapped_home(%L) ->> %L', :A, 'kind')), 'coach');
select expect_text('what the page needs beside the figures is her own',
  t_as(:UC1, format('select my_coach_wrapped_extras(%L) -> %L ->> %L', :A, 'coach', 'name')), 'Ana Made');
select expect_true('the next class only counts when it is her own class',
  t_as(:UC1, format('select my_coach_wrapped_extras(%L, %L) ->> %L', :A, t_k(1, 4), 'next_capacity')) is null
  and t_as(:UC1, format('select my_coach_wrapped_extras(%L, %L) ->> %L', :A, t_k(1, 1), 'next_capacity')) = '6');

-- everybody else
select expect_true('the coach whose class ran with nobody in it: no page, no banner',
  t_as(:UC3, format('select my_coach_wrapped(%L)', :A)) is null
  and t_as(:UC3, format('select my_coach_wrapped_home(%L)', :A)) is null);
select expect_true('a member: no coach page, no coach banner, nothing beside',
  t_as(:M1, format('select my_coach_wrapped(%L)', :A)) is null
  and t_as(:M1, format('select my_coach_wrapped_home(%L)', :A)) is null
  and t_as(:M1, format('select my_coach_wrapped_extras(%L)', :A)) is null);
select expect_true('a coach of another studio gets nothing here',
  t_as(:UCB, format('select my_coach_wrapped(%L)', :A)) is null
  and t_as(:UCB, format('select my_coach_wrapped_home(%L)', :A)) is null
  and t_as(:UCB, format('select my_coach_wrapped_extras(%L)', :A)) is null);
select expect_true('and nothing at their own studio, which has not published to coaches',
  t_as(:UCB, format('select my_coach_wrapped(%L)', :B)) is null);
select expect_true('a stranger gets nothing',
  t_as(:UNOBODY, format('select my_coach_wrapped(%L)', :A)) is null
  and t_as(:UNOBODY, format('select my_coach_wrapped_home(%L)', :A)) is null);
select expect_true('the owner is not a coach: no coach page of her own',
  t_as(:UOWNER, format('select my_coach_wrapped(%L)', :A)) is null);
select expect_text('anon cannot call the coach page', t_anon(format('select my_coach_wrapped(%L)', :A)), 'ERR 42501');
select expect_text('anon: nothing beside', t_anon(format('select my_coach_wrapped_extras(%L)', :A)), 'ERR 42501');
select expect_text('anon: no banner', t_anon(format('select my_coach_wrapped_home(%L)', :A)), 'ERR 42501');
select expect_text('anon: no goal', t_anon(format('select wrapped_coach_set_goal(%L, %L, 10)', :A, 'classes')), 'ERR 42501');
select expect_text('anon: no publish', t_anon(format('select wrapped_coach_set_status(%L, %L)', :SA, 'publish')), 'ERR 42501');
select expect_text('anon: no Coaches block', t_anon(format('select wrapped_coach_admin(%L)', :SA)), 'ERR 42501');
select expect_text('anon: no test email', t_anon(format('select wrapped_coach_send_test(%L)', :SA)), 'ERR 42501');
select expect_text('anon: no staff preview', t_anon(format('select wrapped_coach_preview_extras(%L, %L)', :SA, :C1)), 'ERR 42501');

-- =============================================================================
-- 6. The goal
-- =============================================================================
select expect_text('Ana saves a goal',
  t_as(:UC1, format('select wrapped_coach_set_goal(%L, %L, 160)', :A, 'classes')), '{"kind": "classes", "target": 160}');
select expect_text('and reads it back',
  t_as(:UC1, format('select my_coach_wrapped_extras(%L) ->> %L', :A, 'goal')), '{"kind": "classes", "target": 160}');
select expect_text('saving again changes it',
  t_as(:UC1, format('select wrapped_coach_set_goal(%L, %L, 12)', :A, 'full_houses')), '{"kind": "full_houses", "target": 12}');
select expect_text('and the new one reads back',
  t_as(:UC1, format('select my_coach_wrapped_extras(%L) ->> %L', :A, 'goal')), '{"kind": "full_houses", "target": 12}');
select expect_num('one row per coach and season', (select count(*) from wrapped_coach_goals where instructor_id = :C1), 1);
select expect_true('Ben has no goal yet and does not see Ana''s',
  t_as(:UC2, format('select my_coach_wrapped_extras(%L) ->> %L', :A, 'goal')) is null);
select expect_text('an unknown kind is refused',
  t_as(:UC1, format('select wrapped_coach_set_goal(%L, %L, 10)', :A, 'most_pay')), 'ERR PT422');
select expect_text('a target of 0 is refused',
  t_as(:UC1, format('select wrapped_coach_set_goal(%L, %L, 0)', :A, 'classes')), 'ERR PT422');
select expect_text('a target past 9999 is refused',
  t_as(:UC1, format('select wrapped_coach_set_goal(%L, %L, 10000)', :A, 'classes')), 'ERR PT422');
select expect_text('a member cannot save a coach goal',
  t_as(:M1, format('select wrapped_coach_set_goal(%L, %L, 10)', :A, 'classes')), 'ERR PT403');
select expect_text('nor the coach whose class ran with nobody in it',
  t_as(:UC3, format('select wrapped_coach_set_goal(%L, %L, 10)', :A, 'classes')), 'ERR PT403');
select expect_text('nor a coach of another studio',
  t_as(:UCB, format('select wrapped_coach_set_goal(%L, %L, 10)', :A, 'classes')), 'ERR PT403');
select expect_text('the goals table takes no direct write',
  t_as(:UC1, format('insert into wrapped_coach_goals (studio_id, season_id, instructor_id, kind, target) values (%L, %L, %L, %L, 5) returning kind',
       :A, :SA, :C2, 'classes')), 'ERR 42501');
select expect_text('a coach reads no row of it directly', t_as(:UC2, 'select count(*) from wrapped_coach_goals'), '0');
select expect_text('a manager reads the studio''s goals', t_as(:UMGR, 'select count(*) from wrapped_coach_goals'), '1');
select expect_text('the owner of another studio reads none', t_as(:UOWNERB, 'select count(*) from wrapped_coach_goals'), '0');
select expect_text('the Coaches block counts the goal',
  t_as(:UOWNER, format('select wrapped_coach_admin(%L) -> %L ->> %L', :SA, 'counts', 'goals')), '1');

-- =============================================================================
-- 7. Pause and resume
-- =============================================================================
-- Ben's email has already left; Ana's email and push are still waiting.
update notifications set status = 'sent' where template_key = 'wrapped_coach_ready' and user_id = :UC2;
select expect_text('a coach cannot pause', t_as(:UC1, format('select wrapped_coach_set_status(%L, %L)', :SA, 'pause')), 'ERR PT403');
select expect_text('a manager pauses: the two that had not left are held',
  t_as(:UMGR, format('select (j ->> %L) || %L || (j ->> %L) from (select wrapped_coach_set_status(%L, %L) j) x',
       'coach_status', ':', 'held', :SA, 'pause')), 'paused:2');
select expect_true('paused: no page, no banner, nothing beside',
  t_as(:UC1, format('select my_coach_wrapped(%L)', :A)) is null
  and t_as(:UC1, format('select my_coach_wrapped_home(%L)', :A)) is null
  and t_as(:UC1, format('select my_coach_wrapped_extras(%L)', :A)) is null);
select expect_text('paused: no goal can be saved',
  t_as(:UC1, format('select wrapped_coach_set_goal(%L, %L, 10)', :A, 'classes')), 'ERR PT403');
select expect_num('Ana''s waiting email is cancelled', t_emails(:UC1, 'cancelled'), 1);
select expect_text('Ana''s waiting push is skipped',
  (select status || ': ' || skip_reason from push_outbox where user_id = :UC1 and payload ->> 'url' like '%/instructor/wrapped'),
  'skipped: Wrapped paused');
select expect_num('Ben''s sent email is left alone', t_emails(:UC2, 'sent'), 1);
select expect_text('held and queued, by coach and channel',
  (select string_agg(right(instructor_id::text, 1) || ':' || channel || ':' || state, ',' order by instructor_id, channel)
     from wrapped_coach_sends), '1:email:held,1:push:held,2:email:queued');
select expect_text('pausing twice is refused', t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L)', :SA, 'pause')), 'ERR PT409');
select expect_text('the owner still previews while paused',
  t_as(:UOWNER, format('select wrapped_preview(%L, %L, %L) -> %L ->> %L', :SA, 'coach', :C1, 'figures', 'classes_taught')), '3');

select expect_text('resume sends only what was held: one email, one push',
  t_as(:UMGR, format('select (j ->> %L) || %L || (j ->> %L) || %L || (j ->> %L) from (select wrapped_coach_set_status(%L, %L) j) x',
       'coach_status', ':', 'emails', ':', 'pushes', :SA, 'resume')), 'published:1:1');
select expect_num('Ana has one email waiting again', t_emails(:UC1, 'scheduled'), 1);
select expect_num('and one push waiting again', t_pushes(:UC1, 'scheduled'), 1);
select expect_num('Ben was not emailed a second time', t_emails(:UC2), 1);
select expect_true('the page is back, with the goal that was saved',
  t_as(:UC1, format('select my_coach_wrapped(%L) -> %L ->> %L', :A, 'figures', 'classes_taught')) = '3'
  and t_as(:UC1, format('select my_coach_wrapped_extras(%L) -> %L ->> %L', :A, 'goal', 'target')) = '12');
select expect_text('resuming twice is refused', t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L)', :SA, 'resume')), 'ERR PT409');

-- everything has left: a second pause and resume sends nothing more
update notifications set status = 'sent' where template_key = 'wrapped_coach_ready' and status = 'scheduled';
update push_outbox set status = 'done', done_at = now() where payload ->> 'url' like '%/instructor/wrapped' and status = 'scheduled';
select set_config('t.n', (select count(*)::text from notifications where template_key = 'wrapped_coach_ready'), false);
select set_config('t.p', (select count(*)::text from push_outbox where payload ->> 'url' like '%/instructor/wrapped'), false);
select expect_text('pause again: nothing left to hold',
  t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L) ->> %L', :SA, 'pause', 'held')), '0');
select expect_text('resume again: nothing sent',
  t_as(:UOWNER, format('select (j ->> %L) || %L || (j ->> %L) from (select wrapped_coach_set_status(%L, %L) j) x',
       'emails', ':', 'pushes', :SA, 'resume')), '0:0');
select expect_text('no new email', (select count(*)::text from notifications where template_key = 'wrapped_coach_ready'), current_setting('t.n'));
select expect_text('no new push', (select count(*)::text from push_outbox where payload ->> 'url' like '%/instructor/wrapped'), current_setting('t.p'));
select expect_num('each coach was told once per channel: one sent email for Ana', t_emails(:UC1, 'sent'), 1);
select expect_num('and one for Ben', t_emails(:UC2, 'sent'), 1);

-- a coach who becomes eligible later is not told by a pause and resume
select t_book(:A, 1, 5, :M2);
select expect_text('Cy now has a class with a checked-in member and sees the page',
  t_as(:UC3, format('select my_coach_wrapped(%L) -> %L ->> %L', :A, 'figures', 'classes_taught')), '1');
select t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L)', :SA, 'pause'));
select t_as(:UOWNER, format('select wrapped_coach_set_status(%L, %L)', :SA, 'resume'));
select expect_num('but no email goes out after the one publish', t_emails(:UC3), 0);

-- the member version stayed untouched throughout
select expect_text('the member version is still a draft at the end', (select status from wrapped_seasons where id = :SA), 'draft');
select expect_num('and no member was ever told',
  (select count(*) from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first')), 0);
select expect_true('the other studio was never touched',
  (select coach_published_at is null from wrapped_seasons where id = :SB)
  and not exists (select 1 from wrapped_coach_sends where studio_id = :B));

select expect_true('both coach templates exist for every studio to edit',
  (select count(*) from notification_templates where key in ('wrapped_coach_ready', 'wrapped_coach_ready_push')) = 2);

-- =============================================================================
-- 8. Grants and the anon surface
-- =============================================================================
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_text('signed-in people reach exactly these twenty-four (seven more in build 6, one more in build 6b)',
  (select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')),
  'my_coach_wrapped,my_coach_wrapped_extras,my_coach_wrapped_home,my_wrapped,my_wrapped_extras,my_wrapped_home,my_wrapped_open,my_wrapped_selling,wrapped_admin,wrapped_coach_admin,wrapped_coach_preview_extras,wrapped_coach_send_test,wrapped_coach_set_goal,wrapped_coach_set_status,wrapped_eligible_members,wrapped_email_preview,wrapped_preview,wrapped_preview_extras,wrapped_preview_selling,wrapped_save_settings,wrapped_send_test,wrapped_set_coach_image,wrapped_set_font,wrapped_set_status');
select expect_true('the four helpers are closed to every client role',
  not exists (select 1 from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname in ('wrapped_coach_live_season_run', 'wrapped_coach_extras_run', 'wrapped_coach_targets_run',
                        'wrapped_coach_queue_run', 'wrapped_coach_card_run', 'wrapped_coach_rows_run')
      and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))));
select expect_true('the two coach tables take no client write',
  not has_table_privilege('authenticated', 'wrapped_coach_goals', 'insert, update, delete')
  and not has_table_privilege('authenticated', 'wrapped_coach_sends', 'insert, update, delete')
  and not has_table_privilege('anon', 'wrapped_coach_goals', 'select, insert, update, delete')
  and not has_table_privilege('anon', 'wrapped_coach_sends', 'select, insert, update, delete'));
select expect_text('a coach reads no send row', t_as(:UC1, 'select count(*) from wrapped_coach_sends'), '0');
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_6_test: all checks passed'; end $$;
