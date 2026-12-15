-- =============================================================================
-- Step 28: Decision 134 (a), creator sessions run like flex.
-- UUID space c134a000, checked free. Run after `supabase db reset`
-- (run-suites gives it its own database).
-- =============================================================================
--   1. Switching on makes a core, an always-runs and a flex class flex with the
--      campaign minimum and saves the original; switching back restores it.
--   2. The refusals: a studio without flex, a decided class, past the flex
--      cut-off; the day tier, always-runs and guaranteed switches on a creator
--      session; a minimum of 0.
--   3. The campaign minimum reaches undecided future sessions only; the
--      studio-wide "apply the minimum" skips creator sessions.
--   4. One creator booking is pending (the creator email and push, the page
--      reads Waiting for 1 more); a second confirms it. No rescue email for a
--      creator, while a member on a plain flex class still gets one.
--   5. At the flex cut-off: not met cancels, returns the free class and the
--      month's cap seat, queues the creator wording with its push and not the
--      flex one; the creator can book again. Met commits with the tryout
--      bookings as paid heads: 2 pax pays 900 on the term sheet ladder.
--   6. Decision 134 (f) replaces 134 (a)'s Decision 129 rule: an empty creator
--      session straight after a running class with the same coach is never
--      held open; it is cancelled at the flex cut-off as minimum not met.
--   7. Switching back from a creator session restores its tier and minimum;
--      anon is sixteen.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
-- Decision 134 (p): this suite covers the rounds with an insights step, whatever
-- today is. The links-only rounds are in test/creator_numbers_test.sql.
alter table creator_campaigns alter column links_only_from set default date '2099-01-01';

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'BAD  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if actual then raise notice 'PASS  %  (got true)', label;
  else raise exception 'BAD  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function t134a_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t134a_book(uid text, p_occ uuid) returns jsonb language sql as $$
  select t134a_as(uid, format('select to_jsonb(book_class(%L::uuid, (select id from members where user_id = %L::uuid and studio_id = %L::uuid), ''member''))',
                              p_occ, uid, 'c134a000-0000-0000-0000-000000000001'));
$$;
-- A plain member booking (comp, paid under 81b), moving booked_count as booking does.
create or replace function t134a_plain(p_occ uuid, p_member uuid) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
  values (v, (select studio_id from class_occurrences where id = p_occ), p_occ, p_member, 'booked', 'comp', now());
  update class_occurrences set booked_count = booked_count + 1 where id = p_occ;
  return v;
end $$;

\set S '''c134a000-0000-0000-0000-000000000001'''
\set N '''c134a000-0000-0000-0000-000000000002'''
\set OWN '''c134a000-0000-0000-0000-0000000000a1'''
\set U1 '''c134a000-0000-0000-0000-0000000000e1'''
\set U2 '''c134a000-0000-0000-0000-0000000000e2'''
\set U3 '''c134a000-0000-0000-0000-0000000000e3'''
\set U4 '''c134a000-0000-0000-0000-0000000000e4'''

insert into auth.users (id, email, email_confirmed_at) values
  ('c134a000-0000-0000-0000-0000000000a1', 'c134a-own@example.com', now()),
  ('c134a000-0000-0000-0000-0000000000e1', 'c134a-one@creator.example', now()),
  ('c134a000-0000-0000-0000-0000000000e2', 'c134a-two@creator.example', now()),
  ('c134a000-0000-0000-0000-0000000000e3', 'c134a-three@creator.example', now()),
  ('c134a000-0000-0000-0000-0000000000e4', 'c134a-four@creator.example', now());
insert into profiles (id, email) select id, email from auth.users where id::text like 'c134a000%';

-- S runs flex (cut-off 24 hours before, minimum 2) and core; N does not run flex.
insert into studios (id, name, slug, timezone, currency, status) values
  (:S, 'Flex Creator Studio', 'c134a-s', 'Asia/Manila', 'PHP', 'active'),
  (:N, 'No Flex Studio', 'c134a-n', 'Asia/Manila', 'PHP', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             flex_enabled, guarantees_enabled, flex_min_bookings, flex_deadline_mode,
                             flex_deadline_hours, core_cutoff_hours, late_flex_cutoff_minutes) values
  (:S, false, '12h', 30, 0, true, true, 2, 'hours_before', 24, 24, 60),
  (:N, false, '12h', 30, 0, false, false, 2, 'hours_before', 24, 24, 60);
insert into locations (id, studio_id, name, is_primary) values
  ('c134a000-0000-0000-0000-00000000000a', :S, 'Main', true),
  ('c134a000-0000-0000-0000-00000000000b', :N, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('c134a000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'c134a-own@example.com', 'owner', 'active'),
  ('c134a000-0000-0000-0000-0000000aa0a2', :N, :OWN, 'c134a-own@example.com', 'owner', 'active'),
  ('c134a000-0000-0000-0000-0000000aa0c1', :S, null, 'c134a-coach@example.com', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('c134a000-0000-0000-0000-0000000d0001', :S, 'c134a000-0000-0000-0000-0000000aa0c1', 'Kai Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('c134a000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6),
  ('c134a000-0000-0000-0000-00000000cc02', :N, 'Reformer', 50, 6);
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('c134a000-0000-0000-0000-00000000ae01', :S, 'Mo', 'Member', 'c134a-mo@example.com', 'active'),
  ('c134a000-0000-0000-0000-00000000ae02', :S, 'Lu', 'Member', 'c134a-lu@example.com', 'active');

-- The term sheet ladder for Kai: 1 to 2 pax 900, then 75 a head.
alter table instructor_rate_versions disable trigger tg_rate_version_require_total;
insert into instructor_rate_versions (studio_id, instructor_id, effective_from, currency, pay_tier,
    base_rate_cents, per_head_rate_cents, per_head_threshold, full_house_bonus_cents,
    private_rate_cents, duo_rate_cents, trio_rate_cents, created_by)
values (:S, 'c134a000-0000-0000-0000-0000000d0001', current_date - 60, 'PHP', 'senior',
        90000, 7500, 2, 0, 100000, 140000, 160000, :OWN);
alter table instructor_rate_versions enable trigger tg_rate_version_require_total;

-- Classes on day D (three days from today, studio time), Kai teaching, one an
-- hour apart so none overlaps. Tier columns as the timetable would set them.
create temp table t134a_d as
select ((now() at time zone 'Asia/Manila')::date + 3) as d;
create or replace function t134a_occ(p_id text, p_studio uuid, p_at timestamptz, p_tier text, p_min int)
returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name, flex, guarantee_tier, minimum_bookings)
  values (p_id::uuid, p_studio,
          case when p_studio = 'c134a000-0000-0000-0000-000000000001' then 'c134a000-0000-0000-0000-00000000000a'::uuid
               else 'c134a000-0000-0000-0000-00000000000b'::uuid end,
          case when p_studio = 'c134a000-0000-0000-0000-000000000001' then 'c134a000-0000-0000-0000-00000000cc01'::uuid
               else 'c134a000-0000-0000-0000-00000000cc02'::uuid end,
          case when p_studio = 'c134a000-0000-0000-0000-000000000001' then 'c134a000-0000-0000-0000-0000000d0001'::uuid end,
          p_at, p_at + interval '50 minutes', 6, 'scheduled', 'assigned', 'Reformer',
          p_tier = 'flex', p_tier::guarantee_tier, p_min);
  return p_id::uuid;
end $$;
create or replace function t134a_at(p_hhmm text) returns timestamptz language sql as $$
  select ((select d from t134a_d) + p_hhmm::time) at time zone 'Asia/Manila' $$;

\set X1 '''c134a000-0000-0000-0000-0000000c0001'''
\set X2 '''c134a000-0000-0000-0000-0000000c0002'''
\set X3 '''c134a000-0000-0000-0000-0000000c0003'''
\set F '''c134a000-0000-0000-0000-0000000c0004'''
\set SA '''c134a000-0000-0000-0000-0000000c0005'''
\set SB '''c134a000-0000-0000-0000-0000000c0006'''
\set SC '''c134a000-0000-0000-0000-0000000c0007'''
\set H0 '''c134a000-0000-0000-0000-0000000c0008'''
\set H1 '''c134a000-0000-0000-0000-0000000c0009'''
\set DEC '''c134a000-0000-0000-0000-0000000c000a'''
\set P1 '''c134a000-0000-0000-0000-0000000c000b'''
\set N1 '''c134a000-0000-0000-0000-0000000c000c'''

select t134a_occ('c134a000-0000-0000-0000-0000000c0001', :S, t134a_at('07:00'), 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c0002', :S, t134a_at('08:00'), 'always', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c0003', :S, t134a_at('09:00'), 'flex', 3);
select t134a_occ('c134a000-0000-0000-0000-0000000c0004', :S, t134a_at('10:00'), 'flex', 2);
select t134a_occ('c134a000-0000-0000-0000-0000000c0005', :S, t134a_at('12:00'), 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c0006', :S, t134a_at('14:00'), 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c0007', :S, t134a_at('15:00'), 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c0008', :S, t134a_at('16:00'), 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c0009', :S, t134a_at('17:00'), 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c000a', :S, t134a_at('19:00'), 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c000b', :S, now() + interval '2 hours', 'core', null);
select t134a_occ('c134a000-0000-0000-0000-0000000c000c', :N, t134a_at('10:00'), 'core', null);
update class_occurrences set committed_at = now() where id = :DEC;

-- The campaign (minimum 2 by default) and four invited creators, linked to their logins.
create temp table t134a_c as
select (t134a_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Collab"}')) ->> 'id')::uuid as id;
create temp table t134a_cn as
select (t134a_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :N, '{"name":"No flex collab"}')) ->> 'id')::uuid as id;
grant select on t134a_c, t134a_cn, t134a_d to authenticated;
insert into creator_applicants (studio_id, campaign_id, name, email, instagram_handle)
select :S, (select id from t134a_c), v.n, v.e, v.h
  from (values ('One Creator', 'c134a-one@creator.example', '@one'),
               ('Two Creator', 'c134a-two@creator.example', '@two'),
               ('Three Creator', 'c134a-three@creator.example', '@three'),
               ('Four Creator', 'c134a-four@creator.example', '@four')) v(n, e, h);
select expect_text('0 fixture: four creators invited',
  (select x ->> 'sent' from (select t134a_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     (select array_agg(id) from creator_applicants where campaign_id = (select id from t134a_c)))) x) y), '4');
update members set user_id = u.id
  from auth.users u where lower(members.email) = lower(u.email) and members.studio_id = :S and u.id::text like 'c134a000-0000-0000-0000-0000000000e%';
insert into device_tokens (user_id, studio_id, platform, token) values
  (:U1, :S, 'ios', 'c134a-token-one'), (:U3, :S, 'ios', 'c134a-token-three');
delete from notifications where studio_id = :S;

-- =============================================================================
-- 1. Switching on and back
-- =============================================================================
select expect_true('1 a core, an always-runs and a flex class switch on',
  (select bool_and((t134a_as(:OWN, format('select set_creator_session(%L, %L)', o, (select id from t134a_c))) ->> 'ok')::boolean)
     from unnest(array[:X1, :X2, :X3]::uuid[]) o));
select expect_true('1 each is now flex with the campaign minimum of 2',
  (select bool_and(flex and guarantee_tier = 'flex' and minimum_bookings = 2 and hidden_from_members)
     from class_occurrences where id in (:X1, :X2, :X3)));
select expect_true('1 the effective tier is flex, decided 24 hours before',
  (select bool_and(g.tier = 'flex' and g.minimum = 2 and g.cutoff_at = o.starts_at - interval '24 hours')
     from class_occurrences o cross join lateral occurrence_guarantee_run(o.id) g where o.id in (:X1, :X2, :X3)));
select expect_text('1 the original is saved (the flex class with its minimum of 3)',
  (select creator_tier_saved::text from class_occurrences where id = :X3),
  '{"flex": true, "guarantee_tier": "flex", "minimum_bookings": 3}');
select expect_true('1 switching back succeeds for all three',
  (select bool_and((t134a_as(:OWN, format('select set_creator_session(%L, null)', o)) ->> 'ok')::boolean)
     from unnest(array[:X1, :X2, :X3]::uuid[]) o));
select expect_text('1 the core class is core again',
  (select concat_ws('/', flex, guarantee_tier, coalesce(minimum_bookings::text, '-'), coalesce(creator_tier_saved::text, '-'), hidden_from_members)
     from class_occurrences where id = :X1), 'f/core/-/-/f');
select expect_text('1 the always-runs class is always again',
  (select concat_ws('/', flex, guarantee_tier, coalesce(minimum_bookings::text, '-'), coalesce(creator_tier_saved::text, '-'))
     from class_occurrences where id = :X2), 'f/always/-/-');
select expect_text('1 the flex class is flex with its own minimum of 3 again',
  (select concat_ws('/', flex, guarantee_tier, minimum_bookings, coalesce(creator_tier_saved::text, '-'))
     from class_occurrences where id = :X3), 't/flex/3/-');

-- =============================================================================
-- 2. The refusals
-- =============================================================================
select expect_text('2 a studio that does not run flex is refused',
  t134a_as(:OWN, format('select set_creator_session(%L, %L)', :N1, (select id from t134a_cn))) ->> 'msg',
  'Creator sessions run as flex classes. Turn on Flex classes in Settings first.');
select expect_text('2 a class already decided is refused',
  t134a_as(:OWN, format('select set_creator_session(%L, %L)', :DEC, (select id from t134a_c))) ->> 'msg',
  'This class is already decided at its cut-off.');
select expect_text('2 a class past its flex cut-off is refused',
  t134a_as(:OWN, format('select set_creator_session(%L, %L)', :P1, (select id from t134a_c))) ->> 'msg',
  'Too late for this one: its flex cut-off has passed.');
select expect_true('2 and nothing about it changed',
  (select creator_campaign_id is null and not hidden_from_members and guarantee_tier = 'core' and creator_tier_saved is null
     from class_occurrences where id = :P1));

select expect_true('2 SA, SB, SC, H1 become creator sessions',
  (select bool_and((t134a_as(:OWN, format('select set_creator_session(%L, %L)', o, (select id from t134a_c))) ->> 'ok')::boolean)
     from unnest(array[:SA, :SB, :SC, :H1]::uuid[]) o));
select expect_text('2 the day tier switch refuses a creator session',
  t134a_as(:OWN, format('select set_occurrence_day_tier(%L, ''core'', false)', :SA)) ->> 'msg',
  'A creator session is always flex. Switch off Creator session first.');
select expect_text('2 so does always-runs',
  t134a_as(:OWN, format('select set_occurrence_always_runs(%L, true)', :SA)) ->> 'msg',
  'A creator session is always flex. Switch off Creator session first.');
select expect_text('2 and the guaranteed switch',
  t134a_as(:OWN, format('select set_occurrence_guaranteed(%L)', :SA)) ->> 'msg',
  'A creator session is always flex. Switch off Creator session first.');
select expect_text('2 a minimum of 0 is refused with a sentence',
  t134a_as(:OWN, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t134a_c), '{"creator_min_bookings":0}')) ->> 'msg',
  'Creator session minimum must be a whole number of at least 1.');
select expect_text('2 the popup knows the minimum and that the studio runs flex',
  (select (j ->> 'minimum') || '/' || (j ->> 'flex_enabled') || '/' || (j -> 'campaigns' -> 0 ->> 'minimum')
     from (select t134a_as(:OWN, format('select creator_session_state(%L)', :SA)) j) x), '2/true/2');

-- =============================================================================
-- 3. The campaign minimum
-- =============================================================================
update class_occurrences set committed_at = now() where id = :SC;   -- SC is decided
select expect_true('3 the owner sets the creator session minimum to 3',
  (t134a_as(:OWN, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t134a_c), '{"creator_min_bookings":3}')) ->> 'ok')::boolean);
select expect_true('3 every undecided future session has 3',
  (select bool_and(minimum_bookings = 3) from class_occurrences where id in (:SA, :SB, :H1)));
select expect_num('3 the decided one keeps 2', (select minimum_bookings from class_occurrences where id = :SC), 2);
select expect_true('3 back to 2',
  (t134a_as(:OWN, format('select creator_campaign_save(%L, %L, %L)', :S, (select id from t134a_c), '{"creator_min_bookings":2}')) ->> 'ok')::boolean);
select expect_true('3 and the sessions follow',
  (select bool_and(minimum_bookings = 2) from class_occurrences where id in (:SA, :SB, :H1)));
update class_occurrences set committed_at = null where id = :SC;
select expect_true('3 applying a studio minimum of 4 to future classes',
  (t134a_as(:OWN, format('select apply_flex_minimum_to_future(%L, 4)', :S)) ->> 'ok')::boolean);
select expect_num('3 reaches a plain flex class', (select minimum_bookings from class_occurrences where id = :F), 4);
select expect_true('3 and skips every creator session',
  (select bool_and(minimum_bookings = 2) from class_occurrences where id in (:SA, :SB, :SC, :H1)));
update class_occurrences set minimum_bookings = 2 where id = :F;

-- =============================================================================
-- 4. Booking: pending, then confirmed
-- =============================================================================
select expect_text('4 creator one books SA', t134a_book(:U1, :SA) ->> 'status', 'booked');
select expect_text('4 paid by the tryout (a paid seat)',
  (select payment_source::text from bookings where occurrence_id = :SA and member_id = (select id from members where user_id = :U1)), 'class_pack');
select expect_num('4 one paid seat counts', occurrence_paid_count_run(:SA), 1);
select expect_true('4 the creator waiting email is queued, not the flex one',
  exists (select 1 from notifications n join members m on m.id = n.member_id
           where m.user_id = :U1 and n.template_key = 'creator_session_pending')
  and not exists (select 1 from notifications n join members m on m.id = n.member_id
           where m.user_id = :U1 and n.template_key in ('flex_booking_pending', 'booking_confirmed')));
select expect_text('4 its words: time, date and the cut-off in studio time',
  (select n.payload ->> 'time' || ' | ' || (n.payload ->> 'date') || ' | ' || (n.payload ->> 'cutoff')
     from notifications n join members m on m.id = n.member_id
    where m.user_id = :U1 and n.template_key = 'creator_session_pending'),
  '12:00 PM | ' || to_char((select d from t134a_d), 'FMDay FMDD FMMonth') || ' | 12:00 PM on '
    || to_char((select d from t134a_d) - 1, 'FMDay FMDD FMMonth'));
select expect_text('4 the rendered email says it in her words',
  (select split_part(r.text_body, E'\n\n', 2) || ' | ' || split_part(r.text_body, E'\n\n', 3)
     from notifications n join members m on m.id = n.member_id,
          lateral render_notification(n.id) r
    where m.user_id = :U1 and n.template_key = 'creator_session_pending'),
  -- Step 54 (2): the waiting sentence is its own paragraph, while the session is short.
  'You''re booked for 12:00 PM on ' || to_char((select d from t134a_d), 'FMDay FMDD FMMonth')
    || '. | We''re waiting for a few more creators to join and will confirm by 12:00 PM on '
    || to_char((select d from t134a_d) - 1, 'FMDay FMDD FMMonth')
    || '. If it does not fill in time, your free class stays yours and you can pick another session straight away.');
select expect_true('4 its push twin carries the sentence',
  (select o.payload ->> 'push_body' like 'You''re booked for 12:00 PM on %. We''re waiting for a few more creators to join and will confirm by %.'
     from push_outbox o where o.user_id = :U1 and o.template_key = 'creator_session_pending'));
select expect_text('4 the creator page reads waiting for 1 more',
  (select (j -> 'campaigns' -> 0 -> 'booking' ->> 'waiting_for') || '/' || (j -> 'campaigns' -> 0 -> 'booking' ->> 'confirmed')
     from (select t134a_as(:U1, format('select creator_home(%L)', :S)) j) x), '1/false');

-- No rescue email for a creator; a member on a plain flex class still gets one.
select t134a_plain(:F, 'c134a000-0000-0000-0000-00000000ae01');
select sweep_flex_rescue((select starts_at from class_occurrences where id = :F) - interval '25 hours');
select expect_true('4 the rescue sweep wrote to the plain flex member',
  exists (select 1 from notifications where member_id = 'c134a000-0000-0000-0000-00000000ae01' and template_key like 'flex_rescue%'));
select expect_num('4 and to no creator',
  (select count(*) from notifications n join members m on m.id = n.member_id
    where m.user_id::text like 'c134a000-0000-0000-0000-0000000000e%' and n.template_key like '%rescue%'), 0);

select expect_text('4 creator two books SA', t134a_book(:U2, :SA) ->> 'status', 'booked');
select expect_true('4 two creators reach the minimum: SA is confirmed',
  (select flex_reached_minimum_at is not null from class_occurrences where id = :SA));
select expect_text('4 the creator page reads confirmed',
  (select coalesce(j -> 'campaigns' -> 0 -> 'booking' ->> 'waiting_for', '-') || '/' || (j -> 'campaigns' -> 0 -> 'booking' ->> 'confirmed')
     from (select t134a_as(:U1, format('select creator_home(%L)', :S)) j) x), '-/true');

-- =============================================================================
-- 5. The flex cut-off
-- =============================================================================
select expect_text('5 creator three books SB alone', t134a_book(:U3, :SB) ->> 'status', 'booked');
create temp table t134a_seat as
select creator_round_taken_run((select id from t134a_c),
         date_trunc('month', (select starts_at from class_occurrences where id = :SB) at time zone 'Asia/Manila')::date) as taken;
-- H0: a core class right before H1 with a member booked, so it runs.
select t134a_plain(:H0, 'c134a000-0000-0000-0000-00000000ae02');
delete from notifications where studio_id = :S;
delete from push_outbox where studio_id = :S;
-- Time passes: every class's flex and core cut-off is now behind us.
update studio_settings set flex_deadline_hours = 168, core_cutoff_hours = 168 where studio_id = :S;
select sweep_commitments();

select expect_text('5 SB did not reach 2: cancelled as minimum not met',
  (select status::text || '/' || cancellation_cause::text from class_occurrences where id = :SB), 'cancelled/unmet_minimum');
select expect_text('5 creator three''s booking is cancelled',
  (select status::text from bookings where occurrence_id = :SB and member_id = (select id from members where user_id = :U3)), 'cancelled');
select expect_num('5 her free class is back',
  (select ms.credits_remaining from creator_applicants a join memberships ms on ms.id = a.tryout_membership_id
    where a.member_id = (select id from members where user_id = :U3)), 1);
select expect_num('5 and her seat in the month''s cap',
  creator_round_taken_run((select id from t134a_c),
    date_trunc('month', (select starts_at from class_occurrences where id = :SB) at time zone 'Asia/Manila')::date),
  (select taken from t134a_seat) - 1);
select expect_true('5 the creator not-running email is queued, not the flex one',
  exists (select 1 from notifications n join members m on m.id = n.member_id
           where m.user_id = :U3 and n.template_key = 'creator_session_not_running')
  and not exists (select 1 from notifications n join members m on m.id = n.member_id
           where m.user_id = :U3 and n.template_key in ('flex_booking_not_confirmed', 'class_cancelled')));
select expect_text('5 the rendered email says it in her words',
  (select split_part(r.text_body, E'\n\n', 2) from notifications n join members m on m.id = n.member_id,
          lateral render_notification(n.id) r
    where m.user_id = :U3 and n.template_key = 'creator_session_not_running'),
  'Not enough creators joined 2:00 PM on ' || to_char((select d from t134a_d), 'FMDay FMDD FMMonth')
    || ', so it will not run this time. Your free class is still yours, so pick another session.');
select expect_true('5 with the creator page link',
  (select n.payload ->> 'creator_url' like '%/creator' from notifications n join members m on m.id = n.member_id
    where m.user_id = :U3 and n.template_key = 'creator_session_not_running'));
select expect_true('5 and its push twin carries the sentence',
  (select o.payload ->> 'push_body' like 'Not enough creators joined 2:00 PM on %, so it will not run this time. Your free class is still yours, so pick another session.'
     from push_outbox o where o.user_id = :U3 and o.template_key = 'creator_session_not_running'));

select expect_text('5 SA met its minimum: committed with 2 at the cut-off',
  (select (committed_at is not null)::text || '/' || booked_at_cutoff from class_occurrences where id = :SA), 'true/2');
select expect_num('5 the tryout bookings are the pay heads',
  (select (compute_class_pay_run(:SA, null) -> 'basis' ->> 'booked_paid')::bigint), 2);
select expect_num('5 2 pax pays 900 on the term sheet ladder',
  (select (compute_class_pay_run(:SA, null) ->> 'amount_cents')::bigint), 90000);
select expect_text('5 she books another session straight away', t134a_book(:U3, :SA) ->> 'status', 'booked');

-- =============================================================================
-- 6. Decision 134 (f): never held open under Decision 129
-- =============================================================================
select expect_true('6 H0 (core, one booked) runs',
  (select committed_at is not null and status = 'scheduled' from class_occurrences where id = :H0));
select expect_text('6 H1, the empty creator session right after it, is not held open: cancelled as minimum not met',
  (select status::text || '/' || cancellation_cause::text || '/' || coalesce(held_open_until::text, 'never held')
     from class_occurrences where id = :H1), 'cancelled/unmet_minimum/never held');

-- =============================================================================
-- 7. Switching back, and grants
-- =============================================================================
select expect_true('7 SC (no bookings) switches back',
  (t134a_as(:OWN, format('select set_creator_session(%L, null)', :SC)) ->> 'ok')::boolean);
select expect_text('7 its core tier is restored',
  (select concat_ws('/', flex, guarantee_tier, coalesce(minimum_bookings::text, '-'), coalesce(creator_tier_saved::text, '-'))
     from class_occurrences where id = :SC), 'f/core/-/-');
select expect_num('7 anon is sixteen',
  (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
    where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't134a\_%' and p.proname <> 'call_jsonb'), 16);
