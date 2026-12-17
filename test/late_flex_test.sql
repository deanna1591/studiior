-- =============================================================================
-- Decision 129 (Step 21): "Coach is in". UUID space c1290000, checked free.
-- Run after `supabase db reset` (run-suites gives it its own database).
-- =============================================================================
--   1. At the flex cut-off a class is held open behind a core, an always-runs,
--      a confirmed flex and a held-open flex anchor; a class after a running
--      class with 1 paid under a minimum of 2 is confirmed then. Not after a
--      different coach, a gap over 15 minutes, before the running class, or
--      with the setting at 0.
--   2. Members: the minimum is 1, no "we'll confirm by", the chip reads
--      "Spots open · book by 10:00 AM" in member_chip and public_schedule, the
--      first paid booking confirms it and losing it holds it open again.
--   3. The digest lists held-open classes in one line.
--   4. At the final cut-off one booking confirms (heads at that cut-off, coach
--      told "is on", members not emailed again) and none cancels (coach told
--      "did not fill; you are done after"). A chain collapses together. A
--      follower with a booking runs whatever happens to its anchor. Each
--      notice is queued once.
--   5. 21 (h): switching to flex after a running class holds it open instead of
--      asking to cancel.
--   6. The setting is audited; nothing new is client-reachable; anon is sixteen.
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

-- --- Fixtures ----------------------------------------------------------------
-- Studio S (on, 60 minutes) and studio Z (setting 0). Classes are TOMORROW in
-- studio time; flex and core cut-offs are 48 hours before, so every one is past
-- its normal cut-off now and every final cut-off (start minus 60) is ahead.
insert into auth.users (id)
  select ('c1290000-0000-0000-0000-0000000000' || lpad(g::text, 2, '0'))::uuid from generate_series(1, 12) g;
insert into profiles (id, email, full_name)
  select ('c1290000-0000-0000-0000-0000000000' || lpad(g::text, 2, '0'))::uuid,
         'c129-u' || g || '@example.com', 'Coach' || g || ' Example'
    from generate_series(1, 12) g;

insert into studios (id, name, slug, timezone, currency, status) values
  ('c1290000-0000-0000-0000-000000000001','Late Studio','c129-s','Asia/Manila','PHP','active'),
  ('c1290000-0000-0000-0000-000000000002','Zero Studio','c129-z','Asia/Manila','PHP','active');
insert into studio_settings (studio_id, require_waiver, guarantees_enabled, flex_enabled, flex_min_bookings,
                             flex_deadline_mode, flex_deadline_hours, core_cutoff_hours, time_format, late_flex_cutoff_minutes) values
  ('c1290000-0000-0000-0000-000000000001', false, true, true, 2, 'hours_before', 48, 48, '12h', 60),
  ('c1290000-0000-0000-0000-000000000002', false, true, true, 2, 'hours_before', 48, 48, '12h', 0);
insert into locations (id, studio_id, name, is_primary) values
  ('c1290000-0000-0000-0000-0000000000a1','c1290000-0000-0000-0000-000000000001','Main', true),
  ('c1290000-0000-0000-0000-0000000000a2','c1290000-0000-0000-0000-000000000002','Main', true);
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('c1290000-0000-0000-0000-0000000000b1','c1290000-0000-0000-0000-000000000001','c1290000-0000-0000-0000-0000000000a1','Studio',6),
  ('c1290000-0000-0000-0000-0000000000b2','c1290000-0000-0000-0000-000000000002','c1290000-0000-0000-0000-0000000000a2','Studio',6);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c1290000-0000-0000-0000-0000000000c1','c1290000-0000-0000-0000-000000000001','Reformer',50,6),
  ('c1290000-0000-0000-0000-0000000000c2','c1290000-0000-0000-0000-000000000002','Reformer',50,6);

-- Staff: user 01 is S's owner; users 02..10 are S's coaches A..I; 11 is Z's coach; 12 Z's owner.
insert into studio_staff (id, studio_id, user_id, email, role, status)
  select ('c1290000-0000-0000-0000-00000000aa' || lpad(g::text, 2, '0'))::uuid,
         case when g in (11, 12) then 'c1290000-0000-0000-0000-000000000002'::uuid
              else 'c1290000-0000-0000-0000-000000000001'::uuid end,
         ('c1290000-0000-0000-0000-0000000000' || lpad(g::text, 2, '0'))::uuid,
         'c129-u' || g || '@example.com',
         (case when g in (1, 12) then 'owner' else 'instructor' end)::staff_role, 'active'
    from generate_series(1, 12) g;
insert into instructors (id, studio_id, staff_id, display_name, status)
  select ('c1290000-0000-0000-0000-00000000ee' || lpad(g::text, 2, '0'))::uuid,
         case when g = 11 then 'c1290000-0000-0000-0000-000000000002'::uuid
              else 'c1290000-0000-0000-0000-000000000001'::uuid end,
         ('c1290000-0000-0000-0000-00000000aa' || lpad(g::text, 2, '0'))::uuid,
         'Coach' || g || ' Example', 'active'
    from generate_series(2, 11) g;

insert into members (id, studio_id, first_name, last_name, email, status)
  select ('c1290000-0000-0000-0000-0000000d00' || lpad(g::text, 2, '0'))::uuid,
         case when g = 13 then 'c1290000-0000-0000-0000-000000000002'::uuid
              else 'c1290000-0000-0000-0000-000000000001'::uuid end,
         'M' || g, 'Late', 'c129-m' || g || '@example.com', 'active'
    from generate_series(1, 13) g;

-- t_occ(n, coach, hh:mm, tier, min): one class tomorrow at that studio-local time.
create or replace function t129_occ(p_n int, p_coach int, p_at text, p_tier text, p_min int,
                                    p_studio int default 1)
returns uuid language plpgsql as $$
declare v uuid := ('c1290000-0000-0000-0000-0000000e00' || lpad(p_n::text, 2, '0'))::uuid;
        v_s uuid := ('c1290000-0000-0000-0000-00000000000' || p_studio)::uuid;
        v_at timestamptz := (((now() at time zone 'Asia/Manila')::date + 1) + p_at::time) at time zone 'Asia/Manila';
        v_room uuid := ('c1290000-0000-0000-0000-0000000f00' || lpad(p_n::text, 2, '0'))::uuid;
begin
  -- A room per class, so classes at the same hour never overlap in a room.
  insert into rooms (id, studio_id, location_id, name, capacity)
  values (v_room, v_s, ('c1290000-0000-0000-0000-0000000000a' || p_studio)::uuid, 'Room ' || p_n, 6);
  insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, booked_count,
                                 instructor_id, starts_at, ends_at, status, staffing, flex, guarantee_tier, minimum_bookings)
  values (v, v_s, ('c1290000-0000-0000-0000-0000000000a' || p_studio)::uuid,
          ('c1290000-0000-0000-0000-0000000000c' || p_studio)::uuid,
          v_room, 'Reformer', 6, 0,
          ('c1290000-0000-0000-0000-00000000ee' || lpad(p_coach::text, 2, '0'))::uuid,
          v_at, v_at + interval '50 min', 'scheduled', 'assigned',
          p_tier = 'flex', p_tier::guarantee_tier, case when p_tier = 'flex' then p_min end);
  return v;
end $$;

-- Book member m on class n (comp, so paid under 81b) and move booked_count, which
-- is what fires the reached-minimum latch.
create or replace function t129_book(p_n int, p_m int) returns uuid language plpgsql as $$
declare v_o uuid := ('c1290000-0000-0000-0000-0000000e00' || lpad(p_n::text, 2, '0'))::uuid; v_b uuid := gen_random_uuid();
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (v_b, (select studio_id from class_occurrences where id = v_o), v_o,
          ('c1290000-0000-0000-0000-0000000d00' || lpad(p_m::text, 2, '0'))::uuid, 'booked', 'comp', now());
  update class_occurrences set booked_count = booked_count + 1 where id = v_o;
  return v_b;
end $$;
create or replace function t129_unbook(p_b uuid) returns void language plpgsql as $$
begin
  update bookings set status = 'cancelled' where id = p_b;
  update class_occurrences set booked_count = booked_count - 1
   where id = (select occurrence_id from bookings where id = p_b);
end $$;
create or replace function t129(p_n int) returns uuid language sql as $$
  select ('c1290000-0000-0000-0000-0000000e00' || lpad(p_n::text, 2, '0'))::uuid $$;
create or replace function t129_local(p_ts timestamptz) returns text language sql as $$
  select fmt_clock(p_ts, 'Asia/Manila', '12h') $$;

-- Coach A (02): the worked example. 10 AM core with 3 booked, 11 AM and 12 PM flex empty.
select t129_occ(1, 2, '10:00', 'core', null);
select t129_occ(2, 2, '11:00', 'flex', 2);
select t129_occ(3, 2, '12:00', 'flex', 2);
select t129_book(1, 1); select t129_book(1, 2); select t129_book(1, 3);
-- Coach B (03): always-runs 2 PM, then flex 3 PM and 4 PM empty.
select t129_occ(4, 3, '14:00', 'always', null);
select t129_occ(5, 3, '15:00', 'flex', 2);
select t129_occ(6, 3, '16:00', 'flex', 2);
-- Coach C (04): flex 4 PM confirmed with 2, then flex 5 PM empty.
select t129_occ(7, 4, '16:00', 'flex', 2);
select t129_occ(8, 4, '17:00', 'flex', 2);
select t129_book(7, 4); select t129_book(7, 5);
-- Coach D (05): core 7 AM, then flex 8 AM with ONE paid under a minimum of 2.
select t129_occ(9, 5, '07:00', 'core', null);
select t129_occ(10, 5, '08:00', 'flex', 2);
select t129_book(10, 6);
-- Not held: a different coach (E 06 core 7 AM, F 07 flex 8 AM), a 20-minute
-- gap (G 08 core 7 AM, flex 8:10 AM), before the running class (H 09 flex
-- 7 AM, core 8 AM), and studio Z at 0 (coach 11 core 10 AM, flex 11 AM).
select t129_occ(11, 6, '07:00', 'core', null);
select t129_occ(12, 7, '08:00', 'flex', 2);
select t129_occ(13, 8, '07:00', 'core', null);
select t129_occ(14, 8, '08:10', 'flex', 2);
select t129_occ(15, 9, '07:00', 'flex', 2);
select t129_occ(16, 9, '08:00', 'core', null);
select t129_occ(17, 11, '10:00', 'core', null, 2);
select t129_occ(18, 11, '11:00', 'flex', 2, 2);
-- Core anchors need their one booking, or the sweep cancels them first.
select t129_book(9, 11); select t129_book(11, 11); select t129_book(13, 11);
select t129_book(16, 11); select t129_book(17, 13);

delete from notifications where studio_id in ('c1290000-0000-0000-0000-000000000001','c1290000-0000-0000-0000-000000000002');
delete from public_schedule_cache where true;

-- =============================================================================
-- 1. The flex cut-off
-- =============================================================================
select expect_num('1 the sweep holds five classes open',
  (select (sweep_commitments() ->> 'held_open')::int), 5);

select expect_text('1 11 AM held open behind the 10 AM core, till 10:00 AM',
  (select t129_local(held_open_until) || ' / ' || (held_open_anchor_id = t129(1))::text
     from class_occurrences where id = t129(2)), '10:00 AM / true');
select expect_text('1 12 PM held open behind the held-open 11 AM, till 11:00 AM',
  (select t129_local(held_open_until) || ' / ' || (held_open_anchor_id = t129(2))::text
     from class_occurrences where id = t129(3)), '11:00 AM / true');
select expect_true('1 3 PM held open behind an always-runs class',
  (select held_open_anchor_id = t129(4) and status = 'scheduled' from class_occurrences where id = t129(5)));
select expect_true('1 4 PM held open behind the held-open 3 PM',
  (select held_open_anchor_id = t129(5) from class_occurrences where id = t129(6)));
select expect_true('1 5 PM held open behind a confirmed flex class',
  (select held_open_anchor_id = t129(7) from class_occurrences where id = t129(8)));
select expect_text('1 one paid under a minimum of 2 after a running class is confirmed now, 1 head',
  (select (committed_at is not null)::text || ' / ' || booked_at_cutoff || ' / ' || (held_open_until is null)::text
     from class_occurrences where id = t129(10)), 'true / 1 / true');
select expect_num('1 and its member gets the ordinary confirmed email',
  (select count(*) from notifications where template_key = 'flex_booking_confirmed'
      and dedupe_key = 'flex_member_confirmed:' || t129(10) || ':c1290000-0000-0000-0000-0000000d0006'), 1);
select expect_text('1 a different coach: cancelled as today',
  (select status || ' ' || cancellation_cause from class_occurrences where id = t129(12)), 'cancelled unmet_minimum');
select expect_text('1 a gap of 20 minutes: cancelled as today',
  (select status || ' ' || cancellation_cause from class_occurrences where id = t129(14)), 'cancelled unmet_minimum');
select expect_text('1 before the running class (after only): cancelled as today',
  (select status || ' ' || cancellation_cause from class_occurrences where id = t129(15)), 'cancelled unmet_minimum');
select expect_text('1 the setting at 0 turns the rule off',
  (select status || ' ' || cancellation_cause from class_occurrences where id = t129(18)), 'cancelled unmet_minimum');
select expect_num('1 a held-open class has no booked_at_cutoff yet',
  (select count(*) from class_occurrences where id in (t129(2), t129(3)) and booked_at_cutoff is not null), 0);
select expect_num('1 a second sweep changes nothing',
  (select (r ->> 'held_open')::int + (r ->> 'not_running')::int + (r ->> 'committed')::int from (select sweep_commitments() r) x), 0);

-- =============================================================================
-- 2. Members
-- =============================================================================
select expect_text('2 the guarantee: minimum 1, the final cut-off, shape late_flex',
  (select g.minimum || ' ' || t129_local(g.cutoff_at) || ' ' || g.cutoff_shape from occurrence_guarantee_run(t129(2)) g),
  '1 10:00 AM late_flex');
select expect_text('2 no "we''ll confirm by" for a held-open class',
  (select mode from flex_deadline_for_run(t129(2))), 'none');
select expect_text('2 member_chip reads Spots open · book by 10:00 AM',
  (select member_chip('flex', 0, 1, false, false, 6, '10:00 AM') ->> 'label'), 'Spots open · book by 10:00 AM');
select expect_text('2 the flex state carries book_by',
  (select occurrence_flex_state_run(t129(3)) ->> 'book_by'), '11:00 AM');
select expect_text('2 public_schedule shows 11 AM as open with its book-by time',
  (select (c ->> 'chip') || ' | ' || (c ->> 'chip_tone')
     from jsonb_array_elements(public_schedule('c129-s') -> 'classes') c where c ->> 'id' = t129(2)::text),
  'Spots open · book by 10:00 AM | open');
select expect_text('2 public_schedule: 12 PM book by 11:00 AM',
  (select c ->> 'chip' from jsonb_array_elements(public_schedule('c129-s') -> 'classes') c where c ->> 'id' = t129(3)::text),
  'Spots open · book by 11:00 AM');

-- The first paid booking confirms it at once; losing it holds it open again.
select t129_book(2, 7) as b_first \gset
select expect_true('2 the first paid booking confirms it at once (latch)',
  (select flex_reached_minimum_at is not null from class_occurrences where id = t129(2)));
delete from public_schedule_cache where true;  -- read-through cache; the dirty sweep rebuilds it within 10 s
select expect_text('2 the chip pops to ✓ Class confirmed',
  (select c ->> 'chip' from jsonb_array_elements(public_schedule('c129-s') -> 'classes') c where c ->> 'id' = t129(2)::text),
  '✓ Class confirmed');
select t129_unbook(:'b_first');
select expect_true('2 every paid booking cancelled: held open again (21 (f) (1))',
  (select flex_reached_minimum_at is null and held_open_until is not null and status = 'scheduled'
     from class_occurrences where id = t129(2)));

-- =============================================================================
-- 3. The digest
-- =============================================================================
select expect_text('3 the digest line for coach A',
  (select payload ->> 'held_open_line' from notifications
    where template_key = 'instructor_daily_digest'
      and user_id = 'c1290000-0000-0000-0000-000000000002'),
  '11:00 AM and 12:00 PM stay open for late bookings; you will know by 10:00 AM and 11:00 AM.');
select expect_true('3 and it is in the Running block, after the table',
  (select position('stay open for late bookings' in payload ->> 'going_ahead')
          > position('Running' in payload ->> 'going_ahead')
     from notifications where template_key = 'instructor_daily_digest'
      and user_id = 'c1290000-0000-0000-0000-000000000002'));
select expect_true('3 the digest is not held back to a final cut-off',
  (select scheduled_for <= now() from notifications where template_key = 'instructor_daily_digest'
      and user_id = 'c1290000-0000-0000-0000-000000000002'));

-- =============================================================================
-- 4. The final cut-off (time moved by setting held_open_until into the past)
-- =============================================================================
select t129_book(2, 8); select t129_book(2, 9);
delete from notifications where template_key = 'flex_booking_confirmed';
update class_occurrences set held_open_until = now() - interval '1 minute' where id = t129(2);
select expect_num('4 the minute sweep decides one class on',
  (select (sweep_late_flex() ->> 'on')::int), 1);
select expect_text('4 11 AM committed with 2 heads at its final cut-off',
  (select (committed_at is not null)::text || ' / ' || booked_at_cutoff from class_occurrences where id = t129(2)),
  'true / 2');
select expect_num('4 its members get no second email',
  (select count(*) from notifications where template_key = 'flex_booking_confirmed'), 0);
select expect_text('4 the coach is told: 11:00 AM is on, 2 pax',
  (select subject from render_notification((select id from notifications
      where template_key = 'instructor_late_flex_on' and dedupe_key = 'late_flex_on:' || t129(2)))),
  '11:00 AM is on, 2 pax');
select expect_true('4 and the email signs off Thank you!',
  (select position('Thank you!' in text_body) > 0 from render_notification((select id from notifications
      where template_key = 'instructor_late_flex_on' and dedupe_key = 'late_flex_on:' || t129(2)))));
select expect_text('4 12 PM is still held open (its anchor runs)',
  (select status || ' ' || (held_open_until is not null)::text from class_occurrences where id = t129(3)), 'scheduled true');
select sweep_late_flex();
select expect_num('4 the on notice is queued once',
  (select count(*) from notifications where template_key = 'instructor_late_flex_on'), 1);

-- Coach B: nobody books 3 PM; at its final cut-off it goes and 4 PM goes with it.
update class_occurrences set held_open_until = now() - interval '1 minute' where id = t129(5);
-- (4 PM goes inside 3 PM's own decision, the same pass, so it is not in 'collapsed'.)
select expect_text('4 the minute sweep decides one class off',
  (select r ->> 'off' from (select sweep_late_flex() r) x), '1');
select expect_text('4 3 PM cancelled as minimum not met, 0 heads',
  (select status || ' ' || cancellation_cause || ' ' || booked_at_cutoff from class_occurrences where id = t129(5)),
  'cancelled unmet_minimum 0');
select expect_text('4 4 PM collapsed with it, 0 heads',
  (select status || ' ' || cancellation_cause || ' ' || booked_at_cutoff from class_occurrences where id = t129(6)),
  'cancelled unmet_minimum 0');
select expect_text('4 the coach is told: 3:00 PM did not fill; you are done after 2:50 PM.',
  (select subject from render_notification((select id from notifications
      where dedupe_key = 'late_flex_off:' || t129(5)))),
  (select coalesce(o.name, ct.name) || ' at 3:00 PM on ' || to_char(o.starts_at at time zone 'Asia/Manila', 'FMDay FMDD FMMonth') from class_occurrences o join class_types ct on ct.id = o.class_type_id where o.id = t129(5)) || ' did not fill; you are done after 2:50 PM.');
select expect_text('4 and for the collapsed one: 4:00 PM did not fill; you are done after 2:50 PM.',
  (select subject from render_notification((select id from notifications
      where dedupe_key = 'late_flex_off:' || t129(6)))),
  (select coalesce(o.name, ct.name) || ' at 4:00 PM on ' || to_char(o.starts_at at time zone 'Asia/Manila', 'FMDay FMDD FMMonth') from class_occurrences o join class_types ct on ct.id = o.class_type_id where o.id = t129(6)) || ' did not fill; you are done after 2:50 PM.');
select expect_num('4 the off notice renders with nothing stripped',
  (select array_length(stripped, 1) from render_notification((select id from notifications
      where dedupe_key = 'late_flex_off:' || t129(5)))), null);
select sweep_late_flex();
select expect_num('4 each off notice is queued once',
  (select count(*) from notifications where template_key = 'instructor_late_flex_off'), 2);
select expect_num('4 each notice has its push twin template listed',
  (select count(*) from unnest(push_templates()) t where t in ('instructor_late_flex_on','instructor_late_flex_off')), 2);

-- Coach C: a follower with a booking runs whatever happens to its anchor; once
-- empty, it goes within a minute of its anchor going.
select t129_book(8, 10) as b_c \gset
select cancel_occurrence(t129(7), 'Studio closed', 'studio_fault');
select sweep_late_flex();
select expect_text('4 5 PM with a booking stays after its anchor is cancelled',
  (select status::text from class_occurrences where id = t129(8)), 'scheduled');
select t129_unbook(:'b_c');
select sweep_late_flex();
select expect_text('4 emptied, its anchor gone: collapsed within the minute',
  (select status || ' ' || cancellation_cause from class_occurrences where id = t129(8)), 'cancelled unmet_minimum');
select expect_text('4 with no running class before it, the notice says only that it did not fill',
  (select subject from render_notification((select id from notifications
      where dedupe_key = 'late_flex_off:' || t129(8)))),
  (select coalesce(o.name, ct.name) || ' at 5:00 PM on ' || to_char(o.starts_at at time zone 'Asia/Manila', 'FMDay FMDD FMMonth') from class_occurrences o join class_types ct on ct.id = o.class_type_id where o.id = t129(8)) || ' did not fill.');

-- =============================================================================
-- 5. 21 (h): switching to flex after the cut-off, behind a running class
-- =============================================================================
-- Coach I (10), made after the sweep so the cores are still undecided: core
-- 6 PM with a booking, core 7 PM switched to flex, a lone core 9 PM switched too.
select t129_occ(19, 10, '18:00', 'core', null);
select t129_occ(20, 10, '19:00', 'core', null);
select t129_occ(21, 10, '21:00', 'core', null);
select t129_book(19, 12);
create or replace function t129_as(uid text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', uid, true); end $$;
begin;
select t129_as('c1290000-0000-0000-0000-000000000001');
set local role authenticated;
select set_occurrence_day_tier(t129(20), 'flex') as r_held \gset
select set_occurrence_day_tier(t129(21), 'flex') as r_lone \gset
reset role;
commit;
select expect_true('5 behind a running class the switch holds it open, no warning',
  (:'r_held'::jsonb ->> 'reason') is null and (:'r_held'::jsonb ->> 'held_open')::boolean);
select expect_text('5 and it is held till 6:00 PM',
  (select t129_local(held_open_until) from class_occurrences where id = t129(20)), '6:00 PM');
select expect_text('5 a lone class still asks to confirm the cancel (21 (h) as today)',
  :'r_lone'::jsonb ->> 'reason', 'confirm_cancel');

-- =============================================================================
-- 6. Settings, grants, anon
-- =============================================================================
update studio_settings set late_flex_cutoff_minutes = 90 where studio_id = 'c1290000-0000-0000-0000-000000000001';
select expect_num('6 the setting is audited with the guarantee settings',
  (select count(*) from audit_logs where action = 'settings.guarantees_saved'
      and entity_id = 'c1290000-0000-0000-0000-000000000001' and after ? 'late_flex_cutoff_minutes'), 1);
select expect_num('6 the setting refuses a value outside 0 to 720',
  (select count(*) from pg_constraint where conname = 'studio_settings_late_flex_cutoff_minutes_range'), 1);
select expect_num('6 nothing new is client-reachable',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('late_flex_running_run','late_flex_anchor_run','late_flex_hold_anchor_run',
                        'late_flex_words','late_flex_book_by_run','late_flex_notice_run',
                        'late_flex_collapse_run','sweep_late_flex','member_chip')
      and (has_function_privilege('anon', p.oid, 'execute')
           or has_function_privilege('authenticated', p.oid, 'execute'))), 0);
select expect_true('6 the member readers stay authenticated-only',
  has_function_privilege('authenticated', 'member_flex_states(uuid, timestamptz, timestamptz, uuid)', 'execute')
  and not has_function_privilege('anon', 'member_flex_states(uuid, timestamptz, timestamptz, uuid)', 'execute')
  and has_function_privilege('authenticated', 'free_first_class_list(uuid)', 'execute'));
select expect_true('6 the minute group runs the late flex step',
  (select command like '%sweep_late_flex%' from cron.job where jobname = 'studiior-notifications'));
select expect_num('6 anon surface is exactly sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't129%'
      and p.proname not in ('call_jsonb')), 16);
