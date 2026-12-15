-- Decision 143 (a): a class before 8:00 AM in Manila belongs to its Manila day,
-- not the UTC day before. The cover requests page sends that day to
-- instructor_valid_on, and the Sales page shows it. UUID space 143a.
\set ON_ERROR_STOP on
set client_min_messages to notice;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, actual;
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;

\set S '''143a0000-0000-0000-0000-000000000001'''
\set OCC '''143a0000-0000-0000-0000-000000000701'''
\set FROM_DAY '''143a0000-0000-0000-0000-0000000001a1'''
\set TO_EVE '''143a0000-0000-0000-0000-0000000001a2'''
\set ASKS '''143a0000-0000-0000-0000-0000000001a3'''

insert into auth.users (id, email) values ('143a0000-0000-0000-0000-0000000000a1','t143a-o@example.com');
insert into profiles (id, email) values ('143a0000-0000-0000-0000-0000000000a1','t143a-o@example.com') on conflict do nothing;
insert into studios (id, name, slug, timezone, currency, status) values (:S,'Days','days143a','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, time_format) values (:S,'12h') on conflict (studio_id) do update set time_format='12h';
insert into studio_staff (studio_id, user_id, email, role, status) values (:S,'143a0000-0000-0000-0000-0000000000a1','t143a-o@example.com','owner','active');
insert into locations (id, studio_id, name, is_primary) values ('143a0000-0000-0000-0000-0000000000d1',:S,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values ('143a0000-0000-0000-0000-0000000000c1',:S,'Reformer',50,10);
insert into instructors (id, studio_id, display_name) values (:FROM_DAY,:S,'From the day'),(:TO_EVE,:S,'To the day before'),(:ASKS,:S,'Asks');

-- A 7:00 AM class five days from now, in Manila. In UTC it is 11:00 PM the day before.
select ((now() at time zone 'Asia/Manila')::date + 5) as dd, ((now() at time zone 'Asia/Manila')::date + 4) as eve \gset
insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, staffing, name, capacity, booked_count, starts_at, ends_at, status)
  values (:OCC,:S,'143a0000-0000-0000-0000-0000000000d1','143a0000-0000-0000-0000-0000000000c1',:ASKS,'assigned','Reformer',10,0,
          (:'dd'::date + time '07:00') at time zone 'Asia/Manila', (:'dd'::date + time '07:50') at time zone 'Asia/Manila','scheduled');
insert into cover_requests (studio_id, occurrence_id, instructor_id, status, reason) values (:S,:OCC,:ASKS,'pending','away');
insert into instructor_availability (instructor_id, studio_id, day_of_week, starts_at_time, ends_at_time, approval_status, effective_from, effective_to)
  select :FROM_DAY::uuid, :S::uuid, d, '06:00'::time, '22:00'::time, 'approved', :'dd'::date, null::date from generate_series(0,6) d
  union all select :TO_EVE::uuid, :S::uuid, d, '06:00'::time, '22:00'::time, 'approved', null::date, :'eve'::date from generate_series(0,6) d;

select expect_text('the 7 AM class is on its Manila day', (select (o.starts_at at time zone s.timezone)::date::text from class_occurrences o join studios s on s.id = o.studio_id where o.id = :OCC), :'dd');
select expect_text('its UTC day is the day before, which is why UTC is wrong here', (select (o.starts_at at time zone 'UTC')::date::text from class_occurrences o where o.id = :OCC), :'eve');

create or replace function t143a_valid(p_instructor uuid, p_zone text) returns text language sql as $$
  select instructor_valid_on(p_instructor, (o.starts_at at time zone p_zone)::date)::text
    from cover_requests c join class_occurrences o on o.id = c.occurrence_id
   where c.occurrence_id = '143a0000-0000-0000-0000-000000000701' $$;
select expect_text('cover for a 7 AM class: a coach whose dates start that day is valid', t143a_valid(:FROM_DAY,'Asia/Manila'), 'true');
select expect_text('cover for a 7 AM class: a coach whose dates ended the day before is not', t143a_valid(:TO_EVE,'Asia/Manila'), 'false');
select expect_text('on the UTC day both answers were the wrong way round (first coach)', t143a_valid(:FROM_DAY,'UTC'), 'false');
select expect_text('on the UTC day both answers were the wrong way round (second coach)', t143a_valid(:TO_EVE,'UTC'), 'true');

-- A group sale booked into that class.
insert into members (id, studio_id, first_name, last_name, email, status) values ('143a0000-0000-0000-0000-0000000000b1',:S,'Gia','G','t143a-g@example.com','active');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, group_size, visibility, status)
  values ('143a0000-0000-0000-0000-0000000000b2',:S,'Barkada','group',100000,'PHP',4,'public','active');
insert into group_purchases (studio_id, host_member_id, plan_id, group_size, status, occurrence_id, expires_on, booked_at)
  values (:S,'143a0000-0000-0000-0000-0000000000b1','143a0000-0000-0000-0000-0000000000b2',4,'booked',:OCC,:'dd'::date + 30, now());
select expect_text('group sale: the class date is the Manila day',
  (select (o.starts_at at time zone s.timezone)::date::text from group_purchases g join class_occurrences o on o.id = g.occurrence_id join studios s on s.id = g.studio_id where g.studio_id = :S), :'dd');
