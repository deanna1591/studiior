-- =============================================================================
-- Step 55 (migration 407), Decision 138: the owner morning summary.
--   1  owner_today_block_run: lines in start order, coach first name, n/cap
--   2  flags: needs {k} more by {cut-off} (k math), cut-off passed = no flag,
--      committed = no flag, creator session, private, always-runs no flag
--   3  cancelled classes are left out; no coach = no coach segment
--   4  the 12h and 24h clocks
--   5  subjects: singular, plural, no classes; the no-class text
--   6  the sweep: attention lines vs "Nothing needs your attention.",
--      first name, once per day, switch off = no send
--   7  From "Studiior" for the four owner keys (reply-to unchanged, bare),
--      the studio name for a member template
--   8  the default (plain, signed Studiior), the cron unchanged, the sample context,
--      grants and the anon surface
--   9  Decision 138 (l): deciding tonight (who qualifies, k, one heading or
--      "Deciding today" with a per-line cut-off, absent with no stray lines),
--      held open before and after its final cut-off, 12h and 24h
-- UUID space 55a0, checked free. After `supabase db reset`.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'BAD  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$ begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'BAD  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;

\set S '''55a00000-0000-0000-0000-0000000000a1'''
\set OWN '''55a00000-0000-0000-0000-00000000a0a1'''

-- --- fixture: studio one, Manila, 12h, flex and guarantees on ---------------------
insert into auth.users (id, email, email_confirmed_at) values
  ('55a00000-0000-0000-0000-00000000a0a1', 'own@55a.example', now()),
  ('55a00000-0000-0000-0000-00000000a0a2', 'own2@55a.example', now()),
  ('55a00000-0000-0000-0000-00000000a0a3', 'own3@55a.example', now()),
  ('55a00000-0000-0000-0000-00000000a0a4', 'own4@55a.example', now());
insert into profiles (id, email, full_name) select id, email, 'Deanna Owner' from auth.users where id::text like '55a00000%';
insert into studios (id, name, slug, timezone, currency, country, status, contact_email) values
  (:S, 'Summary Studio', '55a-summary', 'Asia/Manila', 'PHP', 'PH', 'active', 'hello@55a.example');
insert into studio_settings (studio_id, require_waiver, time_format, flex_enabled, guarantees_enabled,
                             flex_min_bookings, flex_deadline_mode, flex_deadline_hours, core_cutoff_hours) values
  (:S, false, '12h', true, true, 2, 'hours_before', 16, 24);
insert into locations (id, studio_id, name, is_primary) values ('55a00000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('55a00000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'own@55a.example', 'owner', 'active'),
  ('55a00000-0000-0000-0000-0000000aa0c1', :S, null, 'kai@55a.example', 'instructor', 'active'),
  ('55a00000-0000-0000-0000-0000000aa0c2', :S, null, 'migs@55a.example', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('55a00000-0000-0000-0000-0000000d0001', :S, '55a00000-0000-0000-0000-0000000aa0c1', 'Kai Coach', 'active'),
  ('55a00000-0000-0000-0000-0000000d0002', :S, '55a00000-0000-0000-0000-0000000aa0c2', 'Migs Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, session_kind) values
  ('55a00000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6, 'group'),
  ('55a00000-0000-0000-0000-00000000cc02', :S, 'Private Reformer', 50, 1, 'private');
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('55a00000-0000-0000-0000-0000000000d1', :S, 'Ana', 'Member', 'ana@55a.example', 'active');
insert into creator_campaigns (id, studio_id, name, status)
values ('55a00000-0000-0000-0000-00000000ca01', :S, 'Summary Collab', 'open');

-- Day D is two days ahead (studio time), so every cut-off below is still ahead.
create temp table t55_d as select ((now() at time zone 'Asia/Manila')::date + 2) as d;
create or replace function t55_occ(p_id text, p_day date, p_at text, p_name text, p_type text, p_coach text,
                                   p_tier text, p_min int, p_booked int, p_cap int)
returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name, flex, guarantee_tier, minimum_bookings)
  values (p_id::uuid, '55a00000-0000-0000-0000-0000000000a1', '55a00000-0000-0000-0000-00000000000a',
          p_type::uuid, p_coach::uuid,
          (p_day + p_at::time) at time zone 'Asia/Manila',
          (p_day + p_at::time) at time zone 'Asia/Manila' + interval '50 minutes',
          p_cap, 'scheduled', (case when p_coach is null then 'open' else 'assigned' end)::staffing_state, p_name,
          p_tier = 'flex', p_tier::guarantee_tier, nullif(p_min, 0));
  update class_occurrences set booked_count = p_booked where id = p_id::uuid;
  return p_id::uuid;
end $$;

\set T1 '''55a00000-0000-0000-0000-00000000cc01'''
\set T2 '''55a00000-0000-0000-0000-00000000cc02'''
\set KAI '''55a00000-0000-0000-0000-0000000d0001'''
\set MIGS '''55a00000-0000-0000-0000-0000000d0002'''
-- Inserted out of order on purpose: the block lists by start time.
select t55_occ('55a00000-0000-0000-0000-0000000c0006', (select d from t55_d), '18:00', 'Evening Flow', :T1, :KAI,  'always', 0, 2, 6);
select t55_occ('55a00000-0000-0000-0000-0000000c0001', (select d from t55_d), '08:00', 'Morning Flow', :T1, :KAI,  'always', 0, 4, 6);
select t55_occ('55a00000-0000-0000-0000-0000000c0002', (select d from t55_d), '10:00', 'Flex Power',   :T1, :MIGS, 'flex',   3, 1, 6);
select t55_occ('55a00000-0000-0000-0000-0000000c0003', (select d from t55_d), '12:00', 'Flex Locked',  :T1, :KAI,  'flex',   2, 0, 6);
select t55_occ('55a00000-0000-0000-0000-0000000c0004', (select d from t55_d), '14:00', 'Creator Hour', :T1, :MIGS, 'flex',   2, 0, 6);
select t55_occ('55a00000-0000-0000-0000-0000000c0005', (select d from t55_d), '16:00', 'Private Hour', :T2, :KAI,  'always', 0, 1, 1);
select t55_occ('55a00000-0000-0000-0000-0000000c0007', (select d from t55_d), '19:30', 'No Coach Yet', :T1, null,  'always', 0, 0, 6);
select t55_occ('55a00000-0000-0000-0000-0000000c0008', (select d from t55_d), '20:00', 'Gone Class',   :T1, :KAI,  'always', 0, 3, 6);
-- One paid seat on Flex Power: minimum 3, paid 1, so k = 2.
insert into bookings (studio_id, occurrence_id, member_id, status)
values (:S, '55a00000-0000-0000-0000-0000000c0002', '55a00000-0000-0000-0000-0000000000d1', 'booked');
update class_occurrences set booked_count = 1 where id = '55a00000-0000-0000-0000-0000000c0002';
update class_occurrences set committed_at = now() where id = '55a00000-0000-0000-0000-0000000c0003';
update class_occurrences set creator_campaign_id = '55a00000-0000-0000-0000-00000000ca01', hidden_from_members = true
 where id = '55a00000-0000-0000-0000-0000000c0004';
update class_occurrences set status = 'cancelled' where id = '55a00000-0000-0000-0000-0000000c0008';

-- =============================================================================
-- 1-4. The block on day D
-- =============================================================================
create temp table t55_b as select owner_today_block_run(:S, (select d from t55_d)) b;
create temp table t55_l as
  select i, l from t55_b, unnest(string_to_array(b->>'schedule_text', E'\n')) with ordinality u(l, i);

select expect_num('1a seven classes listed, the cancelled one left out', (select (b->>'n_classes')::int from t55_b), 7);
select expect_num('1b n_booked sums the visible classes (4+1+0+0+1+2+0)', (select (b->>'n_booked')::int from t55_b), 8);
select expect_text('1c day_counts, plural', (select b->>'day_counts' from t55_b), '7 classes, 8 booked');
select expect_text('1d first line: 12h time, name, coach first name, n/cap, always tier has no flag',
  (select l from t55_l where i = 1), '8:00 AM Morning Flow · Kai · 4/6 booked');
select expect_text('2a needs k more: minimum 3, one paid, k = 2, by the cut-off 16h before',
  (select l from t55_l where i = 2),
  '10:00 AM Flex Power · Migs · 1/6 booked · needs 2 more by '
    || fmt_clock((((select d from t55_d) + time '10:00') at time zone 'Asia/Manila') - interval '16 hours', 'Asia/Manila', '12h'));
select expect_true('2g the cut-off clock is 6:00 PM the day before', (select l like '% by 6:00 PM' from t55_l where i = 2));
select expect_text('2b committed flex class carries no flag', (select l from t55_l where i = 3), '12:00 PM Flex Locked · Kai · 0/6 booked');
select expect_text('2c creator session flag (wins over the needs line)', (select l from t55_l where i = 4),
  '2:00 PM Creator Hour · Migs · 0/6 booked · creator session');
select expect_text('2d private flag', (select l from t55_l where i = 5), '4:00 PM Private Hour · Kai · 1/1 booked · private');
select expect_text('2e always-runs carries no flag', (select l from t55_l where i = 6), '6:00 PM Evening Flow · Kai · 2/6 booked');
-- Decision 139 (8): a class with no coach says so in the coach position.
select expect_text('3a no coach: no coach yet in the coach position', (select l from t55_l where i = 7), '7:30 PM No Coach Yet · no coach yet · 0/6 booked');
select expect_num('3b the cancelled class is nowhere in the text',
  (select count(*) from t55_l where l like '%Gone Class%'), 0);
select expect_true('1e html: one paragraph, lines joined by <br>, the middle dot kept',
  (select b->>'schedule_html' like '<p>8:00 AM Morning Flow · Kai · 4/6 booked<br>10:00 AM Flex Power%</p>' from t55_b));

-- The cut-off has passed: a flex class two hours from now, decided 16h before.
create temp table t55_late as select (now() + interval '2 hours') at time zone 'Asia/Manila' as local_at;
select t55_occ('55a00000-0000-0000-0000-0000000c0009', (select local_at::date from t55_late),
               to_char((select local_at from t55_late), 'HH24:MI'), 'Late Flex', :T1, :KAI, 'flex', 3, 0, 6);
select expect_true('2f cut-off passed: below the minimum but no needs line',
  (select position('Late Flex · Kai · 0/6 booked' in b->>'schedule_text') > 0
      and position('needs' in b->>'schedule_text') = 0
     from (select owner_today_block_run(:S, (select local_at::date from t55_late)) b) x));

-- 24h clock
update studio_settings set time_format = '24h' where studio_id = :S;
select expect_text('4a 24h clock', (select split_part(owner_today_block_run(:S, (select d from t55_d))->>'schedule_text', E'\n', 1)),
  '08:00 Morning Flow · Kai · 4/6 booked');
select expect_true('4b 24h clock on the cut-off too',
  (select split_part(owner_today_block_run(:S, (select d from t55_d))->>'schedule_text', E'\n', 2) like '% · needs 2 more by 18:00'));
update studio_settings set time_format = '12h' where studio_id = :S;

-- =============================================================================
-- 5. Subjects: singular, plural, no classes, rendered through render_notification
-- =============================================================================
select t55_occ('55a00000-0000-0000-0000-0000000c000a', (select d + 1 from t55_d), '09:00', 'Only One', :T1, :KAI, 'always', 0, 1, 6);
create or replace function t55_render(p_key text, p_payload jsonb, p_dedupe text)
returns table(to_email text, from_name text, reply_to text, subject text, text_body text, html_body text, stripped text[])
language plpgsql as $$
declare v_id uuid;
begin
  insert into notifications (studio_id, recipient_type, user_id, template_key, channel, payload, dedupe_key, scheduled_for)
  values ('55a00000-0000-0000-0000-0000000000a1', 'staff', '55a00000-0000-0000-0000-00000000a0a1', p_key, 'email',
          p_payload, p_dedupe, now())
  returning id into v_id;
  return query select * from render_notification(v_id);
end $$;
create or replace function t55_payload(p_day date) returns jsonb language sql as $$
  select b || jsonb_build_object('first_name', 'Deanna', 'schedule_table_html', b->>'schedule_html',
                                 'attention_text', 'Nothing needs your attention.',
                                 'attention_html', '<p>Nothing needs your attention.</p>',
                                 'dashboard_url', 'https://app.studiior.com/', 'count_label', 'all clear',
                                 'items_text', 'All clear.', 'items_html', '<p>All clear.</p>',
                                 'deciding_text', '', 'deciding_html', '', 'actions_text', '', 'actions_html', '')
    from (select owner_today_block_run('55a00000-0000-0000-0000-0000000000a1', p_day) b) x $$;

select expect_text('5a plural subject', (select subject from t55_render('owner_daily_check', t55_payload((select d from t55_d)), '55a-sub-many')),
  'Today at Summary Studio: 7 classes, 8 booked');
select expect_text('5b singular subject', (select subject from t55_render('owner_daily_check', t55_payload((select d + 1 from t55_d)), '55a-sub-one')),
  'Today at Summary Studio: 1 class, 1 booked');
create temp table t55_none as select * from t55_render('owner_daily_check', t55_payload((select d + 5 from t55_d)), '55a-sub-none');
select expect_text('5c no-class subject', (select subject from t55_none), 'Today at Summary Studio: no classes');
select expect_text('5d no-class text body, up to the existing staff footer',
  (select split_part(text_body, E'\n\n--\n', 1) from t55_none),
  E'Good morning, Deanna,\n\nHere is today at Summary Studio.\n\nToday''s schedule\nThere are no classes on the schedule today.\n\nNeeds your attention\nNothing needs your attention.\n\nOpen your dashboard: https://app.studiior.com/\n\nStudiior');
select expect_num('5e nothing stripped', (select coalesce(array_length(stripped, 1), 0) from t55_none), 0);
select expect_true('5f html carries the schedule, the button and the sign-off',
  (select html_body like '%There are no classes on the schedule today.%' and html_body like '%Open your dashboard</a>%'
      and html_body like '%<p>Studiior</p>%' from t55_none));

-- =============================================================================
-- 6. The sweep
-- =============================================================================
-- A zone where it is now between 08:00 and 20:00, so the sweep is past 07:00 and
-- today's 22:00 class is still ahead.
create temp table t55_tz as
  select name from pg_timezone_names
   where name ~ '^Etc/GMT[+-]?[0-9]*$' and extract(hour from now() at time zone name) between 8 and 20
   order by name limit 1;
do $$ begin
  insert into studios (id, name, slug, timezone, currency, country, status, contact_email) values
    ('55a00000-0000-0000-0000-0000000000a2', 'Busy Studio',  '55a-busy',  (select name from t55_tz), 'PHP', 'PH', 'active', 'busy@55a.example'),
    ('55a00000-0000-0000-0000-0000000000a3', 'Quiet Studio', '55a-quiet', (select name from t55_tz), 'PHP', 'PH', 'active', 'quiet@55a.example'),
    ('55a00000-0000-0000-0000-0000000000a4', 'Off Studio',   '55a-off',   (select name from t55_tz), 'PHP', 'PH', 'active', 'off@55a.example');
end $$;
-- daily_check_enabled is not null in the schema; Busy keeps the column default (on).
insert into studio_settings (studio_id, require_waiver, time_format) values
  ('55a00000-0000-0000-0000-0000000000a2', false, '24h');
insert into studio_settings (studio_id, require_waiver, time_format, daily_check_enabled) values
  ('55a00000-0000-0000-0000-0000000000a3', false, '24h', true),
  ('55a00000-0000-0000-0000-0000000000a4', false, '24h', false);
insert into locations (id, studio_id, name, is_primary) values
  ('55a00000-0000-0000-0000-00000000020a', '55a00000-0000-0000-0000-0000000000a2', 'Main', true);
insert into studio_staff (studio_id, user_id, email, role, status) values
  ('55a00000-0000-0000-0000-0000000000a2', '55a00000-0000-0000-0000-00000000a0a2', 'own2@55a.example', 'owner', 'active'),
  ('55a00000-0000-0000-0000-0000000000a3', '55a00000-0000-0000-0000-00000000a0a3', 'own3@55a.example', 'owner', 'active'),
  ('55a00000-0000-0000-0000-0000000000a4', '55a00000-0000-0000-0000-00000000a0a4', 'own4@55a.example', 'owner', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('55a00000-0000-0000-0000-0000000002c1', '55a00000-0000-0000-0000-0000000000a2', 'Barre', 50, 8);
insert into class_occurrences (studio_id, location_id, class_type_id, starts_at, ends_at, capacity, status, staffing, name)
select '55a00000-0000-0000-0000-0000000000a2', '55a00000-0000-0000-0000-00000000020a', '55a00000-0000-0000-0000-0000000002c1',
       ((now() at time zone t.name)::date + time '22:00') at time zone t.name,
       ((now() at time zone t.name)::date + time '22:50') at time zone t.name, 8, 'scheduled', 'open', 'Night Barre'
  from t55_tz t;
-- Busy Studio has one thing that needs attention: a member with an active plan still marked lead.
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('55a00000-0000-0000-0000-0000000002d1', '55a00000-0000-0000-0000-0000000000a2', 'Lia', 'Lead', 'lia@55a.example', 'lead');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('55a00000-0000-0000-0000-0000000f0002', '55a00000-0000-0000-0000-0000000000a2', '5 Pack', 'class_pack', 400000, 'PHP', 5, 30, 'public', 'active');
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, credits_remaining, starts_on, expires_on)
values ('55a00000-0000-0000-0000-0000000000a2', '55a00000-0000-0000-0000-0000000002d1', '55a00000-0000-0000-0000-0000000f0002',
        'active', 400000, 'PHP', 5, current_date - 1, current_date + 29);
update members set status = 'lead' where id = '55a00000-0000-0000-0000-0000000002d1';

select sweep_daily_money_checks();
select sweep_daily_money_checks();

create temp table t55_n as
  select n.studio_id, n.id, n.payload from notifications n
   where n.template_key = 'owner_daily_check' and n.studio_id::text like '55a00000-0000-0000-0000-0000000000a%'
     and n.dedupe_key like 'owner_daily_check:%';
select expect_num('6a Busy Studio (switch at its default, on): one email after two sweeps',
  (select count(*) from t55_n where studio_id = '55a00000-0000-0000-0000-0000000000a2'), 1);
select expect_num('6b Quiet Studio: one email after two sweeps',
  (select count(*) from t55_n where studio_id = '55a00000-0000-0000-0000-0000000000a3'), 1);
select expect_num('6c Off Studio (switch off): no email',
  (select count(*) from t55_n where studio_id = '55a00000-0000-0000-0000-0000000000a4'), 0);

create temp table t55_busy as
  select r.* from t55_n, render_notification(t55_n.id) r where t55_n.studio_id = '55a00000-0000-0000-0000-0000000000a2';
create temp table t55_quiet as
  select r.* from t55_n, render_notification(t55_n.id) r where t55_n.studio_id = '55a00000-0000-0000-0000-0000000000a3';
select expect_text('6d Busy subject', (select subject from t55_busy), 'Today at Busy Studio: 1 class, 0 booked');
select expect_true('6e greets the owner by first name', (select text_body like E'Good morning, Deanna,\n\n%' from t55_busy));
select expect_true('6f today''s line, 24h', (select position(E'Today''s schedule\n22:00 Night Barre · no coach yet · 0/8 booked\n' in text_body) > 0 from t55_busy));
select expect_true('6g the attention line is listed',
  (select position(E'Needs your attention\n' in text_body) > 0
      and position('has an active plan but is still marked lead' in text_body) > 0
      and position('Nothing needs your attention.' in text_body) = 0 from t55_busy));
select expect_true('6h attention html is escaped paragraph text',
  (select html_body like '%has an active plan but is still marked lead%' and html_body not like '%<ul>%' from t55_busy));
select expect_text('6i Quiet subject: no classes', (select subject from t55_quiet), 'Today at Quiet Studio: no classes');
select expect_true('6j Quiet: "Nothing needs your attention."',
  (select position(E'Needs your attention\nNothing needs your attention.\n' in text_body) > 0 from t55_quiet));
select expect_true('6k Quiet: the no-class line',
  (select position(E'Today''s schedule\nThere are no classes on the schedule today.\n' in text_body) > 0 from t55_quiet));
select expect_num('6l nothing stripped in either', (select count(*) from (select stripped from t55_busy union all select stripped from t55_quiet) x
   where coalesce(array_length(stripped, 1), 0) > 0), 0);
select expect_true('6m the old payload keys are kept',
  (select payload ? 'count_label' and payload ? 'items_text' and payload ? 'items_html' and payload ? 'dashboard_url'
     from t55_n where studio_id = '55a00000-0000-0000-0000-0000000000a2'));
select expect_true('6n the new tokens are in the payload',
  (select payload ?& array['first_name','n_classes','n_booked','day_counts','schedule_text','schedule_html',
                           'schedule_table_html','attention_text','attention_html']
     from t55_n where studio_id = '55a00000-0000-0000-0000-0000000000a2'));

-- =============================================================================
-- 7. Sender
-- =============================================================================
select expect_text('7a owner_daily_check from Studiior', (select from_name from t55_busy), 'Studiior');
select expect_text('7b owner_daily_check reply-to unchanged, the bare address', (select reply_to from t55_busy), 'busy@55a.example');
select expect_true('7b2 owner key reply-to byte-identical to the pre-build form (studios.contact_email)',
  (select convert_to(b.reply_to, 'UTF8') = convert_to(st.contact_email, 'UTF8')
     from t55_busy b, studios st where st.id = '55a00000-0000-0000-0000-0000000000a2'));
select expect_text('7c public_schedule_alert from Studiior',
  (select from_name from t55_render('public_schedule_alert', '{}'::jsonb, '55a-from-1')), 'Studiior');
select expect_text('7d public_schedule_recovered from Studiior',
  (select from_name from t55_render('public_schedule_recovered', '{}'::jsonb, '55a-from-2')), 'Studiior');
select expect_text('7e platform_billing_warning from Studiior',
  (select from_name from t55_render('platform_billing_warning', '{}'::jsonb, '55a-from-3')), 'Studiior');
select expect_text('7f alarm reply-to unchanged, the bare address',
  (select reply_to from t55_render('public_schedule_alert', '{}'::jsonb, '55a-from-4')), 'hello@55a.example');
insert into notifications (id, studio_id, recipient_type, member_id, template_key, channel, payload, dedupe_key, scheduled_for)
values ('55a00000-0000-0000-0000-0000000e0001', :S, 'member', '55a00000-0000-0000-0000-0000000000d1', 'booking_confirmed',
        'email', '{}'::jsonb, '55a-from-member', now());
create temp table t55_member as select * from render_notification('55a00000-0000-0000-0000-0000000e0001');
select expect_text('7g a member template keeps the studio name', (select from_name from t55_member), 'Summary Studio');
select expect_text('7h a member template keeps the plain reply-to', (select reply_to from t55_member), 'hello@55a.example');
select expect_true('7h2 member template reply-to byte-identical to the pre-build form (studios.contact_email)',
  (select convert_to(m.reply_to, 'UTF8') = convert_to(st.contact_email, 'UTF8')
     from t55_member m, studios st where st.id = '55a00000-0000-0000-0000-0000000000a1'));

-- =============================================================================
-- 8. Default, cron, sample context, grants
-- =============================================================================
select expect_true('8a the default has no bold, no card, no em dash',
  (select position('**' in subject || text_body || html_body) = 0 and position(':::' in text_body || html_body) = 0
      and position('—' in subject || text_body || html_body) = 0
     from notification_templates where key = 'owner_daily_check'));
select expect_true('8b the default is signed Studiior',
  (select text_body like E'%\n\nStudiior' and html_body like '%<p>Studiior</p>' from notification_templates where key = 'owner_daily_check'));
select expect_true('8c the default carries the dashboard button',
  (select text_body like '%[Open your dashboard]({dashboard_url}){button}%' from notification_templates where key = 'owner_daily_check'));
select expect_text('8d the cron stays at minutes 6, 21, 36, 51 (the Step 16 spread)',
  (select schedule from cron.job where jobname = 'studiior-daily-money-check'), '6,21,36,51 * * * *');
create temp table t55_sample as
  select re.* from notification_templates t,
       render_email(:S, t.key, 'staff', t.subject, t.text_body, t.html_body,
                    template_sample_context(:S, 'own@55a.example', 'Deanna'), 'Deanna', 'owner') re
   where t.key = 'owner_daily_check';
select expect_num('8e the sample context fills every token', (select coalesce(array_length(stripped, 1), 0) from t55_sample), 0);
select expect_true('8f the sample shows a needs line and a creator line',
  (select position(' · needs 1 more by ' in text_body) > 0 and position(' · creator session' in text_body) > 0 from t55_sample));
select expect_text('8g the sample subject', (select subject from t55_sample), 'Today at Summary Studio: 3 classes, 7 booked');
select expect_true('8h owner_today_block_run is closed to anon and authenticated',
  (select not has_function_privilege('anon', 'owner_today_block_run(uuid,date,timestamptz)'::regprocedure, 'execute')
      and not has_function_privilege('authenticated', 'owner_today_block_run(uuid,date,timestamptz)'::regprocedure, 'execute')));
select expect_true('8i the service role may run it',
  has_function_privilege('service_role', 'owner_today_block_run(uuid,date,timestamptz)'::regprocedure, 'execute'));
select expect_num('8j the anon surface is exactly sixteen',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't55\_%' and p.proname not like 't56\_%' and p.proname <> 'call_jsonb'), 16);

-- =============================================================================
-- 9. Decision 138 (l): deciding tonight, held open
-- =============================================================================
-- Studio five decides flex the night before at 20:00, like Reform. Day X is
-- three days ahead; the send is X 07:06. Tomorrow's (X+1) classes are decided
-- tonight.
insert into studios (id, name, slug, timezone, currency, country, status, contact_email) values
  ('55a00000-0000-0000-0000-0000000000a5', 'Tonight Studio', '55a-tonight', 'Asia/Manila', 'PHP', 'PH', 'active', 'tonight@55a.example');
insert into studio_settings (studio_id, require_waiver, time_format, flex_enabled, guarantees_enabled,
                             flex_min_bookings, flex_deadline_mode, flex_deadline_time, flex_deadline_hours) values
  ('55a00000-0000-0000-0000-0000000000a5', false, '12h', true, true, 2, 'previous_day_at', '20:00', 16);
insert into locations (id, studio_id, name, is_primary) values
  ('55a00000-0000-0000-0000-00000000050a', '55a00000-0000-0000-0000-0000000000a5', 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('55a00000-0000-0000-0000-0000000550c1', '55a00000-0000-0000-0000-0000000000a5', null, 'joy@55a.example', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('55a00000-0000-0000-0000-0000000d0005', '55a00000-0000-0000-0000-0000000000a5', '55a00000-0000-0000-0000-0000000550c1', 'Joy Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('55a00000-0000-0000-0000-0000000005c1', '55a00000-0000-0000-0000-0000000000a5', 'Reformer', 50, 6);
insert into members (id, studio_id, first_name, last_name, email, status) values
  ('55a00000-0000-0000-0000-0000000005d1', '55a00000-0000-0000-0000-0000000000a5', 'Bea', 'Member', 'bea@55a.example', 'active');
insert into creator_campaigns (id, studio_id, name, status)
values ('55a00000-0000-0000-0000-00000000ca05', '55a00000-0000-0000-0000-0000000000a5', 'Tonight Collab', 'open');

create temp table t56_x as select ((now() at time zone 'Asia/Manila')::date + 3) as x;
create or replace function t56_at(p_day date, p_at text) returns timestamptz language sql as $$
  select (p_day + p_at::time) at time zone 'Asia/Manila' $$;
create or replace function t56_occ(p_id text, p_day date, p_at text, p_name text, p_tier text, p_min int, p_booked int)
returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name, flex, guarantee_tier, minimum_bookings)
  values (p_id::uuid, '55a00000-0000-0000-0000-0000000000a5', '55a00000-0000-0000-0000-00000000050a',
          '55a00000-0000-0000-0000-0000000005c1', '55a00000-0000-0000-0000-0000000d0005',
          t56_at(p_day, p_at), t56_at(p_day, p_at) + interval '50 minutes',
          6, 'scheduled', 'assigned', p_name, p_tier = 'flex', p_tier::guarantee_tier, nullif(p_min, 0));
  update class_occurrences set booked_count = p_booked where id = p_id::uuid;
  return p_id::uuid;
end $$;
create or replace function t56_book(p_occ text) returns void language sql as $$
  insert into bookings (studio_id, occurrence_id, member_id, status)
  values ('55a00000-0000-0000-0000-0000000000a5', p_occ::uuid, '55a00000-0000-0000-0000-0000000005d1', 'booked') $$;

-- Tomorrow (X+1): two qualify, six do not.
select t56_occ('55a00000-0000-0000-0000-0000000e5001', (select x + 1 from t56_x), '09:00', 'Burn Early',   'flex',   4, 0);
select t56_occ('55a00000-0000-0000-0000-0000000e5002', (select x + 1 from t56_x), '10:00', 'Flow Short',   'flex',   3, 1);
select t56_occ('55a00000-0000-0000-0000-0000000e5003', (select x + 1 from t56_x), '11:00', 'Was Committed','flex',   2, 0);
select t56_occ('55a00000-0000-0000-0000-0000000e5004', (select x + 1 from t56_x), '12:00', 'Was Cancelled','flex',   2, 0);
select t56_occ('55a00000-0000-0000-0000-0000000e5005', (select x + 1 from t56_x), '13:00', 'Was Hidden',   'flex',   2, 0);
select t56_occ('55a00000-0000-0000-0000-0000000e5006', (select x + 1 from t56_x), '14:00', 'Creator Run',  'flex',   2, 0);
select t56_occ('55a00000-0000-0000-0000-0000000e5007', (select x + 1 from t56_x), '15:00', 'Met Minimum',  'flex',   1, 1);
select t56_occ('55a00000-0000-0000-0000-0000000e5008', (select x + 1 from t56_x), '16:00', 'Always Runs',  'always', 0, 0);
-- The day after (X+2): its cut-off is tomorrow night, after the end of today.
select t56_occ('55a00000-0000-0000-0000-0000000e5009', (select x + 2 from t56_x), '09:00', 'Next Night',   'flex',   2, 0);
-- Today (X) 22:00: its cut-off was last night, already passed.
select t56_occ('55a00000-0000-0000-0000-0000000e500a', (select x from t56_x),     '22:00', 'Late Tonight', 'flex',   2, 0);
-- Today (X) 18:00: held open behind a running class until 17:00 (Decision 129).
select t56_occ('55a00000-0000-0000-0000-0000000e500b', (select x from t56_x),     '18:00', 'Held Open',    'flex',   2, 0);
select t56_book('55a00000-0000-0000-0000-0000000e5002');
select t56_book('55a00000-0000-0000-0000-0000000e5007');
update class_occurrences set booked_count = 1 where id in ('55a00000-0000-0000-0000-0000000e5002', '55a00000-0000-0000-0000-0000000e5007');
update class_occurrences set committed_at = now() where id = '55a00000-0000-0000-0000-0000000e5003';
update class_occurrences set status = 'cancelled' where id = '55a00000-0000-0000-0000-0000000e5004';
update class_occurrences set hidden_from_members = true where id = '55a00000-0000-0000-0000-0000000e5005';
update class_occurrences set creator_campaign_id = '55a00000-0000-0000-0000-00000000ca05', hidden_from_members = true
 where id = '55a00000-0000-0000-0000-0000000e5006';
update class_occurrences set held_open_until = t56_at((select x from t56_x), '17:00')
 where id = '55a00000-0000-0000-0000-0000000e500b';

create temp table t56_dec as
  select owner_deciding_block_run('55a00000-0000-0000-0000-0000000000a5', t56_at((select x from t56_x), '07:06')) d;
create temp table t56_dl as
  select i, l from t56_dec, unnest(string_to_array(d->>'deciding_text', E'\n')) with ordinality u(l, i);
create temp table t56_wd as select to_char((select x + 1 from t56_x), 'FMDy') wd;

select expect_text('9a one cut-off time: the heading', (select l from t56_dl where i = 1), 'Deciding tonight at 8:00 PM');
select expect_num('9b two classes qualify (heading plus two lines)', (select count(*) from t56_dl), 3);
select expect_text('9c weekday, time, coach, n/cap, k = 4 - 0', (select l from t56_dl where i = 2),
  (select wd from t56_wd) || ' 9:00 AM Burn Early · Joy · 0/6 booked · needs 4 more');
select expect_text('9d k = 3 - 1 paid, start order', (select l from t56_dl where i = 3),
  (select wd from t56_wd) || ' 10:00 AM Flow Short · Joy · 1/6 booked · needs 2 more');
select expect_num('9e left out: committed, cancelled, hidden, creator, met minimum, always, cut-off after today, cut-off passed, held open',
  (select count(*) from t56_dl where l ~ '(Was Committed|Was Cancelled|Was Hidden|Creator Run|Met Minimum|Always Runs|Next Night|Late Tonight|Held Open)'), 0);
select expect_text('9f html: heading paragraph, lines joined by <br>',
  (select d->>'deciding_html' from t56_dec),
  '<p>Deciding tonight at 8:00 PM</p>' || E'\n' || '<p>' || (select wd from t56_wd) || ' 9:00 AM Burn Early · Joy · 0/6 booked · needs 4 more<br>'
  || (select wd from t56_wd) || ' 10:00 AM Flow Short · Joy · 1/6 booked · needs 2 more</p>' || E'\n');
select expect_text('9g after the cut-off: no section (text)',
  (select owner_deciding_block_run('55a00000-0000-0000-0000-0000000000a5', t56_at((select x from t56_x), '20:01'))->>'deciding_text'), '');
select expect_text('9h after the cut-off: no section (html)',
  (select owner_deciding_block_run('55a00000-0000-0000-0000-0000000000a5', t56_at((select x from t56_x), '20:01'))->>'deciding_html'), '');

-- Different cut-off times: 16 hours before, so 17:00 and 18:00 today.
update studio_settings set flex_deadline_mode = 'hours_before' where studio_id = '55a00000-0000-0000-0000-0000000000a5';
create temp table t56_dl2 as
  select i, l from (select owner_deciding_block_run('55a00000-0000-0000-0000-0000000000a5', t56_at((select x from t56_x), '07:06')) d) z,
       unnest(string_to_array(d->>'deciding_text', E'\n')) with ordinality u(l, i);
select expect_text('9i different cut-offs: "Deciding today"', (select l from t56_dl2 where i = 1), 'Deciding today');
select expect_text('9j each line ends with its own cut-off', (select l from t56_dl2 where i = 2),
  (select wd from t56_wd) || ' 9:00 AM Burn Early · Joy · 0/6 booked · needs 4 more · by 5:00 PM');
select expect_text('9k second line, its cut-off', (select l from t56_dl2 where i = 3),
  (select wd from t56_wd) || ' 10:00 AM Flow Short · Joy · 1/6 booked · needs 2 more · by 6:00 PM');
update studio_settings set flex_deadline_mode = 'previous_day_at' where studio_id = '55a00000-0000-0000-0000-0000000000a5';

-- 24h clock
update studio_settings set time_format = '24h' where studio_id = '55a00000-0000-0000-0000-0000000000a5';
select expect_text('9l 24h: heading and line',
  (select d->>'deciding_text' from (select owner_deciding_block_run('55a00000-0000-0000-0000-0000000000a5', t56_at((select x from t56_x), '07:06')) d) z),
  'Deciding tonight at 20:00' || E'\n' || (select wd from t56_wd) || ' 09:00 Burn Early · Joy · 0/6 booked · needs 4 more'
  || E'\n' || (select wd from t56_wd) || ' 10:00 Flow Short · Joy · 1/6 booked · needs 2 more');
select expect_true('9m 24h: held open, book by 17:00',
  (select owner_today_block_run('55a00000-0000-0000-0000-0000000000a5', (select x from t56_x), t56_at((select x from t56_x), '07:06'))->>'schedule_text'
     like '%18:00 Held Open · Joy · 0/6 booked · spots open, book by 17:00%'));
update studio_settings set time_format = '12h' where studio_id = '55a00000-0000-0000-0000-0000000000a5';

-- Held open on today's lines
create temp table t56_today as
  select owner_today_block_run('55a00000-0000-0000-0000-0000000000a5', (select x from t56_x), t56_at((select x from t56_x), '07:06')) b;
select expect_true('9n held open before its final cut-off: spots open, book by 5:00 PM',
  (select position(E'6:00 PM Held Open · Joy · 0/6 booked · spots open, book by 5:00 PM' in b->>'schedule_text') > 0 from t56_today));
select expect_true('9o the 138 (d) flag is not shown for a passed night-before cut-off',
  (select position('10:00 PM Late Tonight · Joy · 0/6 booked' || E'\n' in (b->>'schedule_text') || E'\n') > 0
      and position('Late Tonight · Joy · 0/6 booked ·' in b->>'schedule_text') = 0 from t56_today));
select expect_true('9p held open past its final cut-off shows as normal',
  (select position(E'6:00 PM Held Open · Joy · 0/6 booked\n' in (b->>'schedule_text') || E'\n') > 0
     from (select owner_today_block_run('55a00000-0000-0000-0000-0000000000a5', (select x from t56_x), t56_at((select x from t56_x), '17:30')) b) z));
select expect_true('9q owner_today_block_run with no p_now is the same as now()',
  (select owner_today_block_run(:S, (select d from t55_d)) = owner_today_block_run(:S, (select d from t55_d), now())));

-- Rendered: the section present, and absent with no stray blank lines.
create or replace function t56_render(p_now_at text, p_dedupe text)
returns table(subject text, text_body text, html_body text, stripped text[]) language plpgsql as $$
declare v_id uuid; v_b jsonb; v_d jsonb;
begin
  v_b := owner_today_block_run('55a00000-0000-0000-0000-0000000000a5', (select x from t56_x), t56_at((select x from t56_x), p_now_at));
  v_d := owner_deciding_block_run('55a00000-0000-0000-0000-0000000000a5', t56_at((select x from t56_x), p_now_at));
  insert into notifications (studio_id, recipient_type, user_id, template_key, channel, payload, dedupe_key, scheduled_for)
  values ('55a00000-0000-0000-0000-0000000000a5', 'staff', '55a00000-0000-0000-0000-00000000a0a1', 'owner_daily_check', 'email',
          v_b || v_d || jsonb_build_object('first_name', 'Deanna', 'schedule_table_html', v_b->>'schedule_html',
                 'attention_text', 'Nothing needs your attention.', 'attention_html', '<p>Nothing needs your attention.</p>',
                 'dashboard_url', 'https://app.studiior.com/', 'actions_text', '', 'actions_html', ''), p_dedupe, now())
  returning id into v_id;
  return query select r.subject, r.text_body, r.html_body, r.stripped from render_notification(v_id) r;
end $$;
create temp table t56_on as select * from t56_render('07:06', '55a-dec-on');
create temp table t56_off as select * from t56_render('20:30', '55a-dec-off');
select expect_true('9r text: the section sits between the schedule and the attention part',
  (select text_body like E'%booked\n\nDeciding tonight at 8:00 PM\n% · needs 2 more\n\nNeeds your attention\n%' from t56_on));
select expect_true('9s html: the section sits before the attention heading',
  (select html_body like '%<p>Deciding tonight at 8:00 PM</p>%needs 2 more</p>%<p>Needs your attention</p>%' from t56_on));
select expect_true('9t absent: the schedule runs straight into the attention part (text)',
  (select text_body like E'%booked\n\nNeeds your attention\n%' and position('Deciding' in text_body) = 0
      and position(E'\n\n\n' in text_body) = 0 from t56_off));
select expect_true('9u absent: no stray blank line or empty paragraph (html)',
  (select html_body like E'%</p>\n<p>Needs your attention</p>%' and position('Deciding' in html_body) = 0
      and html_body !~ '<p[^>]*>\s*</p>' from t56_off));
select expect_num('9v nothing stripped either way',
  (select count(*) from (select stripped from t56_on union all select stripped from t56_off) z where coalesce(array_length(stripped, 1), 0) > 0), 0);
select expect_true('9w the sweep payload carries the deciding tokens',
  (select payload ? 'deciding_text' and payload ? 'deciding_html' from t55_n where studio_id = '55a00000-0000-0000-0000-0000000000a2'));
select expect_true('9x the sample context has two deciding lines under the heading',
  (select position(E'Deciding tonight at ' in text_body) > 0 and position(' Reformer Burn · Ana · 1/6 booked · needs 1 more' in text_body) > 0
      and position(' Reformer Flow · Ben · 0/6 booked · needs 2 more' in text_body) > 0 from t55_sample));
select expect_true('9y owner_deciding_block_run is closed to anon and authenticated, open to the service role',
  (select not has_function_privilege('anon', 'owner_deciding_block_run(uuid,timestamptz)'::regprocedure, 'execute')
      and not has_function_privilege('authenticated', 'owner_deciding_block_run(uuid,timestamptz)'::regprocedure, 'execute')
      and has_function_privilege('service_role', 'owner_deciding_block_run(uuid,timestamptz)'::regprocedure, 'execute')));
select expect_true('9z the default carries one deciding paragraph',
  (select text_body like E'%{schedule_text}\n\n{deciding_text}\n\n{actions_text}\n\nNeeds your attention%'
      and html_body like E'%{schedule_html}\n{deciding_html}{actions_html}<p>Needs your attention</p>%' from notification_templates where key = 'owner_daily_check'));

select 'morning_summary_test: all passed' as result;
