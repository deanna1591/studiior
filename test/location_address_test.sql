-- =============================================================================
-- Step 44: Decision 136, a location has an address. UUID space 136a0000,
-- checked free. Run after `supabase db reset` (run-suites gives it its own
-- database).
-- =============================================================================
--   1. The address line: street, landmark, city; without a landmark; empty and
--      blank read null; line2, postal_code and country are not printed.
--   2. Its readers: the email footer, the creator reminder's sentence, the
--      sample context and the calendar invite location; nothing when empty.
--   3. The directions link: from latitude and longitude, from the address
--      alone, null with neither; encoded as the app encodes it.
--   4. The three base templates: "Get directions" with the link in text and
--      HTML when there is one; nothing at all (no label, no blank paragraph,
--      no stray token) when there is none. The class's own location is used.
--   5. A Reform-style override: the button form is dropped when the link is
--      empty and carries the link when set; {where_line} is still the room.
--   6. Security: the three helpers are closed to client roles; anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %', label;
  else raise exception 'BAD  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'BAD  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;

\set S '''136a0000-0000-0000-0000-000000000001'''
\set L '''136a0000-0000-0000-0000-00000000000a'''
\set L2 '''136a0000-0000-0000-0000-00000000000b'''
\set O '''136a0000-0000-0000-0000-0000000c0001'''
\set B '''136a0000-0000-0000-0000-0000000b0001'''

insert into auth.users (id, email, email_confirmed_at) values
  ('136a0000-0000-0000-0000-0000000000e1', 'c136a-e1@example.com', now());
insert into profiles (id, email) select id, email from auth.users where id::text like '136a0000%';
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Address Studio', 'c136a-s', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format) values (:S, false, '12h');
insert into locations (id, studio_id, name, is_primary) values
  (:L, :S, 'Main', true),
  (:L2, :S, 'Annex', false);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('136a0000-0000-0000-0000-0000000000d1', :S, :L, 'Studio A', 8);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('136a0000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 8);
insert into class_occurrences (id, studio_id, location_id, room_id, class_type_id, starts_at, ends_at, capacity, status, name)
values (:O, :S, :L, '136a0000-0000-0000-0000-0000000000d1', '136a0000-0000-0000-0000-00000000cc01',
        now() + interval '2 days', now() + interval '2 days 50 minutes', 8, 'scheduled', 'Reformer');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('136a0000-0000-0000-0000-00000000ae01', :S, '136a0000-0000-0000-0000-0000000000e1', 'Ana', 'Member',
   'c136a-e1@example.com', 'active');
insert into bookings (id, studio_id, occurrence_id, member_id) values
  (:B, :S, :O, '136a0000-0000-0000-0000-00000000ae01');

-- Render a base template for the studio, with the class in the payload.
create or replace function t136_render(p_key text, part text) returns text language plpgsql as $$
declare t notification_templates%rowtype; r record;
begin
  select * into t from notification_templates where key = p_key;
  select * into r from render_email('136a0000-0000-0000-0000-000000000001', p_key, 'member', t.subject,
      t.text_body, t.html_body,
      jsonb_build_object('occurrence_id', '136a0000-0000-0000-0000-0000000c0001', 'class_name', 'Reformer',
                         'when', 'Monday 7 December at 9:00 AM', 'when_short', 'tomorrow', 'when_time', '9:00 AM',
                         'where_line', ', in Studio A', 'free_first_line', '', 'manage_link', 'https://x.test/m',
                         'when_word', 'tomorrow', 'date', 'Monday 7 December', 'time', '9:00 AM',
                         'with_coach', '', 'confirm_line', '', 'address_line', '', 'cancel_line', 'Cancel by then.',
                         'creator_url', 'https://x.test/c'),
      'Ana');
  return case part when 'text' then r.text_body when 'html' then r.html_body
                   else coalesce(array_to_string(r.stripped, ','), '') end;
end $$;

-- ---------------------------------------------------------------- 1. the line
select expect_text('1 empty address reads null', location_address_line(:L), null);
update locations set address = '{"line1":"  ","landmark":"","city":" "}' where id = :L;
select expect_text('1 blank fields read null', location_address_line(:L), null);
update locations set address = '{"line1":"12 Acacia St","landmark":"2nd floor, beside the pharmacy","city":"Las Piñas","line2":"Unit 4","postal_code":"1740","country":"PH"}' where id = :L;
select expect_text('1 street, landmark, city (line2, postal_code, country not printed)',
  location_address_line(:L), '12 Acacia St, 2nd floor, beside the pharmacy, Las Piñas');
update locations set address = address - 'landmark' where id = :L;
select expect_text('1 without a landmark', location_address_line(:L), '12 Acacia St, Las Piñas');
update locations set address = address || '{"landmark":"2nd floor, beside the pharmacy"}' where id = :L;

-- ---------------------------------------------------------------- 2. readers
select expect_true('2 the footer prints the address',
  t136_render('class_reminder', 'text') like E'%\n--\n%12 Acacia St, 2nd floor, beside the pharmacy, Las Piñas%');
select expect_text('2 the creator reminder sentence',
  creator_reminder_payload_run(:B) ->> 'address_line',
  ' The studio is at 12 Acacia St, 2nd floor, beside the pharmacy, Las Piñas.');
select expect_text('2 the sample context sentence',
  template_sample_context(:S, 'c136a-e1@example.com', 'Ana') ->> 'address_line',
  ' The studio is at 12 Acacia St, 2nd floor, beside the pharmacy, Las Piñas.');
select expect_text('2 the calendar invite location', ics_studio_location(:S),
  '12 Acacia St, 2nd floor, beside the pharmacy, Las Piñas');

-- ---------------------------------------------------------------- 3. the link
select expect_text('3 from the address alone (no coordinates)', location_directions_url(:L),
  'https://www.google.com/maps/search/?api=1&query=12%20Acacia%20St%2C%202nd%20floor%2C%20beside%20the%20pharmacy%2C%20Las%20Pi%C3%B1as');
update locations set latitude = 14.4405176879716, longitude = 120.999832973604 where id = :L;
select expect_text('3 coordinates win over the address', location_directions_url(:L),
  'https://www.google.com/maps/search/?api=1&query=14.4405176879716%2C120.999832973604');
update locations set address = null where id = :L;
select expect_text('3 coordinates with no address', location_directions_url(:L),
  'https://www.google.com/maps/search/?api=1&query=14.4405176879716%2C120.999832973604');
update locations set latitude = null, longitude = null where id = :L;
select expect_text('3 neither: null', location_directions_url(:L), null);
-- Latitude without longitude cannot exist: locations_latlng_together refuses it.

-- ---------------------------------------------------------------- 4. templates
-- A. Neither coordinates nor an address: nothing at all.
select expect_true('4A ' || k || ' text has no Get directions, no stray token, no empty paragraph',
         t136_render(k, 'text') not like '%Get directions%' and t136_render(k, 'text') not like '%{directions%'
         and t136_render(k, 'text') not like E'%\n\n\n%')
  from unnest(array['booking_confirmed', 'class_reminder', 'creator_session_reminder']) k;
select expect_true('4A ' || k || ' html has no Get directions and no stray token',
         t136_render(k, 'html') not like '%Get directions%' and t136_render(k, 'html') not like '%directions_%'
         and t136_render(k, 'html') not like '%<p></p>%')
  from unnest(array['booking_confirmed', 'class_reminder', 'creator_session_reminder']) k;
select expect_text('4A ' || k || ' strips nothing unknown', t136_render(k, 'stripped'), '')
  from unnest(array['booking_confirmed', 'class_reminder', 'creator_session_reminder']) k;
select expect_true('4A booking_confirmed keeps its Manage button',
  t136_render('booking_confirmed', 'html') like '%>Manage this booking</a></td></tr></table>%');

-- B. Coordinates on the class's location.
update locations set latitude = 14.5, longitude = 121 where id = :L;
select expect_true('4B ' || k || ' text: Get directions with the link',
         t136_render(k, 'text') like '%Get directions: https://www.google.com/maps/search/?api=1&query=14.5%2C121%')
  from unnest(array['booking_confirmed', 'class_reminder', 'creator_session_reminder']) k;
select expect_true('4B ' || k || ' html: the link, & escaped',
         t136_render(k, 'html') like '%href="https://www.google.com/maps/search/?api=1&amp;query=14.5%2C121"%Get directions</a>%')
  from unnest(array['booking_confirmed', 'class_reminder', 'creator_session_reminder']) k;
select expect_true('4B booking_confirmed html: a Get directions button',
  t136_render('booking_confirmed', 'html') like '%>Get directions</a></td></tr></table>%');
select expect_true('4B class_reminder html: a plain link paragraph',
  t136_render('class_reminder', 'html') like '%<p><a href="https://www.google.com/maps/search/?api=1&amp;query=14.5%2C121">Get directions</a></p>%');
select expect_true('4B class_reminder text: {where_line} is still the room',
  t136_render('class_reminder', 'text') like '%at 9:00 AM, in Studio A.%');
select expect_text('4B ' || k || ' strips nothing unknown', t136_render(k, 'stripped'), '')
  from unnest(array['booking_confirmed', 'class_reminder', 'creator_session_reminder']) k;

-- C. The class's own location: the class moves to the Annex, which has only an address.
update locations set address = '{"line1":"7 Mango Ave","city":"Taguig"}' where id = :L2;
update class_occurrences set location_id = :L2 where id = :O;
select expect_true('4C the link follows the class to its location (the address there)',
  t136_render('class_reminder', 'text') like '%Get directions: https://www.google.com/maps/search/?api=1&query=7%20Mango%20Ave%2C%20Taguig%');
update class_occurrences set location_id = :L where id = :O;

-- ---------------------------------------------------------------- 5. override forms
-- Reform's overrides carry a button table (body_html), a {directions_link}
-- line (body_text) and the composer marker (body). render_email is given each.
create or replace function t136_raw(p_text text, p_html text, part text) returns text language plpgsql as $$
declare r record;
begin
  select * into r from render_email('136a0000-0000-0000-0000-000000000001', 'class_reminder', 'member', 'S',
      p_text, p_html,
      jsonb_build_object('occurrence_id', '136a0000-0000-0000-0000-0000000c0001', 'when_short', 'tomorrow',
                         'where_line', ', in Studio A'), 'Ana');
  return case part when 'text' then split_part(r.text_body, E'\n\n--\n', 1) else r.html_body end;
end $$;
\set BTN '''<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{directions_url}" style="display:inline-block;padding:11px 24px">Get directions</a></td></tr></table>'''
\set TXT 'E''Hi {first_name},\n\nSee you {when_short}{where_line}.\n\n{directions_link}\n\nBye'''
\set MARK 'E''Hi {first_name},\n\nSee you {when_short}{where_line}.\n\n[Get directions]({directions_url}){button}\n\nBye'''

update locations set latitude = null, longitude = null where id = :L;   -- L has no address either
select expect_text('5 empty: the {directions_link} line is dropped',
  t136_raw(:TXT, '<p>x</p>', 'text'), E'Hi Ana,\n\nSee you tomorrow, in Studio A.\n\nBye');
select expect_text('5 empty: the composer button marker line is dropped',
  t136_raw(:MARK, '<p>x</p>', 'text'), E'Hi Ana,\n\nSee you tomorrow, in Studio A.\n\nBye');
select expect_true('5 empty: the button table is dropped, the rest kept',
  t136_raw('x', '<p>Hi</p>' || E'\n' || :BTN || E'\n<p>Bye</p>', 'html') ~ '<p>Hi</p>\s*<p>Bye</p>'
  and t136_raw('x', '<p>Hi</p>' || E'\n' || :BTN || E'\n<p>Bye</p>', 'html') not like '%Get directions%');

update locations set latitude = 14.5, longitude = 121 where id = :L;
select expect_text('5 set: the {directions_link} line',
  t136_raw(:TXT, '<p>x</p>', 'text'),
  E'Hi Ana,\n\nSee you tomorrow, in Studio A.\n\nGet directions: https://www.google.com/maps/search/?api=1&query=14.5%2C121\n\nBye');
select expect_true('5 set: the composer button marker becomes the link line',
  t136_raw(:MARK, '<p>x</p>', 'text') like '%Get directions: https://www.google.com/maps/search/?api=1&query=14.5%2C121%');
select expect_true('5 set: the button carries the link, & escaped',
  t136_raw('x', '<p>Hi</p>' || E'\n' || :BTN || E'\n<p>Bye</p>', 'html')
    like '%<a href="https://www.google.com/maps/search/?api=1&amp;query=14.5%2C121" style="display:inline-block%>Get directions</a>%');

-- ---------------------------------------------------------------- 6. security
select expect_true('6 ' || f || ' is closed to anon and authenticated',
         not has_function_privilege('anon', f, 'execute') and not has_function_privilege('authenticated', f, 'execute'))
  from unnest(array['url_component_encode(text)', 'location_address_line(uuid)', 'location_directions_url(uuid)',
                    'render_email(uuid,text,text,text,text,text,jsonb,text,text)']) f;
select expect_num('6 anon is exactly sixteen',
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't136\_%' and p.proname <> 'call_jsonb'), 16);
