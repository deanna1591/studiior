-- =============================================================================
-- Decision 140 — Reminding coaches to send their availability. UUID space 140a.
--
-- The automatic job's cadence (3 days before the due date, on it, then once a
-- day for 5 days after, at or after 10:00 studio time), one reminder per coach
-- per day across the job and the manual button, the months it runs for
-- (unpublished, or opened early with coaches not yet told), who is asked (no
-- submission, a draft, changes requested) and who is not (sent, approved, a
-- covering weekly pattern, no login), the manual button's permissions and audit
-- row, the staff reader, the approved month locked in the database, and the
-- wording as the platform default and in the Reform shape.
--
-- The job is handed a clock (queue_availability_reminders_at), so the cadence
-- is asserted on fixed offsets from the due day whatever day the suite runs.
-- The studio is in UTC with due day 20; the month being collected is next month.
-- =============================================================================
\set S   '''140a0000-0000-0000-0000-000000000001'''
\set S2  '''140a0000-0000-0000-0000-000000000002'''
\set OWN '''140a0000-0000-0000-0000-0000000000a1'''
\set FD  '''140a0000-0000-0000-0000-0000000000f1'''
\set STR '''140a0000-0000-0000-0000-0000000000e1'''
\set U1  '''140a0000-0000-0000-0000-0000000000c1'''
\set U2  '''140a0000-0000-0000-0000-0000000000c2'''
\set U3  '''140a0000-0000-0000-0000-0000000000c3'''
\set U4  '''140a0000-0000-0000-0000-0000000000c4'''
\set U5  '''140a0000-0000-0000-0000-0000000000c5'''
\set U6  '''140a0000-0000-0000-0000-0000000000c6'''
\set U8  '''140a0000-0000-0000-0000-0000000000c8'''
\set KNONE  '''140a0000-0000-0000-0000-00000000d001'''
\set KDRAFT '''140a0000-0000-0000-0000-00000000d002'''
\set KSENT  '''140a0000-0000-0000-0000-00000000d003'''
\set KAPPR  '''140a0000-0000-0000-0000-00000000d004'''
\set KCHG   '''140a0000-0000-0000-0000-00000000d005'''
\set KPAT   '''140a0000-0000-0000-0000-00000000d006'''
\set KNOLOG '''140a0000-0000-0000-0000-00000000d007'''
\set KEDGE  '''140a0000-0000-0000-0000-00000000d008'''
\set SUBAPPR '''140a0000-0000-0000-0000-0000000b0004'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want::text,'null'), coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_raises_saying(label text, code text, needle text, stmt text)
returns void language plpgsql as $$
begin begin execute stmt; raise exception 'WRONG  %  expected % but nothing raised', label, code;
  exception when others then
    if SQLSTATE = code and position(needle in SQLERRM) > 0 then raise notice 'PASS  %  (%)', label, code;
    else raise exception 'WRONG  %  expected % saying "%", got % (%)', label, code, needle, SQLSTATE, SQLERRM; end if; end; end $$;

-- The clock. c0 is this month, p the month being collected, due the 20th.
create temp table t140 as
select date_trunc('month', now() at time zone 'UTC')::date as c0,
       (date_trunc('month', now() at time zone 'UTC') + interval '1 month')::date as p,
       date_trunc('month', now() at time zone 'UTC')::date + 19 as due,
       (now() at time zone 'UTC')::date as today;
grant select on t140 to authenticated;
-- A moment on the day `off` days from the due day, at the given UTC time.
create or replace function clk(off int, t time) returns timestamptz language sql as $$
  select ((select due from t140) + off + t) at time zone 'UTC' $$;
create or replace function due_count(u uuid) returns bigint language sql as $$
  select count(*) from notifications where template_key = 'availability_due' and user_id = u $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values (:OWN), (:FD), (:STR), (:U1), (:U2), (:U3), (:U4), (:U5), (:U6), (:U8);
insert into profiles (id, email, full_name) values
  (:OWN,'140a-o@example.com','Olive Owner'), (:FD,'140a-fd@example.com','Fern Desk'),
  (:STR,'140a-x@example.com','Sam Stranger'),
  (:U1,'140a-c1@example.com','Kit None'), (:U2,'140a-c2@example.com','Dee Draft'),
  (:U3,'140a-c3@example.com','Sia Sent'), (:U4,'140a-c4@example.com','Ada Approved'),
  (:U5,'140a-c5@example.com','Cho Changes'), (:U6,'140a-c6@example.com','Pat Pattern'),
  (:U8,'140a-c8@example.com','Eve Edge');

insert into studios (id, name, slug, timezone, currency, status) values
  (:S,'Remind Co','140a-remind','UTC','CZK','active'),
  (:S2,'Edge Co','140a-edge','UTC','CZK','active');
insert into studio_settings (studio_id, availability_due_day, availability_reminders_enabled, publication_enabled) values
  (:S, 20, true, true), (:S2, 28, true, true);
insert into locations (studio_id, name, is_primary) values (:S,'Main',true), (:S2,'Main',true);

insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('140a0000-0000-0000-0000-000000aa00a1',:S,:OWN,'140a-o@example.com','owner','active'),
  ('140a0000-0000-0000-0000-000000aa00f1',:S,:FD,'140a-fd@example.com','front_desk','active'),
  ('140a0000-0000-0000-0000-000000aa00c1',:S,:U1,'140a-c1@example.com','instructor','active'),
  ('140a0000-0000-0000-0000-000000aa00c2',:S,:U2,'140a-c2@example.com','instructor','active'),
  ('140a0000-0000-0000-0000-000000aa00c3',:S,:U3,'140a-c3@example.com','instructor','active'),
  ('140a0000-0000-0000-0000-000000aa00c4',:S,:U4,'140a-c4@example.com','instructor','active'),
  ('140a0000-0000-0000-0000-000000aa00c5',:S,:U5,'140a-c5@example.com','instructor','active'),
  ('140a0000-0000-0000-0000-000000aa00c6',:S,:U6,'140a-c6@example.com','instructor','active'),
  ('140a0000-0000-0000-0000-000000aa00c8',:S2,:U8,'140a-c8@example.com','instructor','active');

insert into instructors (id, studio_id, display_name, staff_id) values
  (:KNONE, :S,'Kit None',     '140a0000-0000-0000-0000-000000aa00c1'),
  (:KDRAFT,:S,'Dee Draft',    '140a0000-0000-0000-0000-000000aa00c2'),
  (:KSENT, :S,'Sia Sent',     '140a0000-0000-0000-0000-000000aa00c3'),
  (:KAPPR, :S,'Ada Approved', '140a0000-0000-0000-0000-000000aa00c4'),
  (:KCHG,  :S,'Cho Changes',  '140a0000-0000-0000-0000-000000aa00c5'),
  (:KPAT,  :S,'Pat Pattern',  '140a0000-0000-0000-0000-000000aa00c6'),
  (:KNOLOG,:S,'Nel Nologin',  null),
  (:KEDGE, :S2,'Eve Edge',    '140a0000-0000-0000-0000-000000aa00c8');

insert into availability_submissions (id, studio_id, instructor_id, period_start, status, submitted_at, reviewed_at, note) values
  ('140a0000-0000-0000-0000-0000000b0002',:S,:KDRAFT,(select p from t140),'draft', null, null, null),
  ('140a0000-0000-0000-0000-0000000b0003',:S,:KSENT, (select p from t140),'submitted', now(), null, null),
  (:SUBAPPR,                              :S,:KAPPR, (select p from t140),'approved', now(), now(), null),
  ('140a0000-0000-0000-0000-0000000b0005',:S,:KCHG,  (select p from t140),'changes_requested', now(), now(), 'Add Tuesdays please.');
insert into instructor_availability (studio_id, instructor_id, day_of_week, starts_at_time, ends_at_time, effective_from, effective_to, approval_status, is_available, submission_id) values
  (:S,:KAPPR,1,'09:00','17:00',(select p from t140),(select p from t140) + 27,'approved',true,:SUBAPPR),
  -- The standing weekly pattern: no submission, no end date, so it reaches the month.
  (:S,:KPAT, 2,'09:00','17:00',null,null,'approved',true,null);

-- =============================================================================
-- (1) The cadence, with no publication row for the month.
-- =============================================================================
select expect_num('1 four days before the due date nothing goes', queue_availability_reminders_at(:S, clk(-4, '12:00'))::bigint, 0);
select expect_num('1 three days before, at 09:29, nothing is queued yet', queue_availability_reminders_at(:S, clk(-3, '09:29'))::bigint, 0);
select expect_num('1 three days before, the 09:30 run queues the three who have not sent', queue_availability_reminders_at(:S, clk(-3, '09:30'))::bigint, 3);
select expect_true('1 and they are set to leave at 10:00 studio time',
  (select bool_and(scheduled_for = clk(-3, '10:00')) from notifications where studio_id = :S and template_key = 'availability_due'));
select expect_num('1 later the same day nobody is reminded twice', queue_availability_reminders_at(:S, clk(-3, '16:30'))::bigint, 0);
select expect_num('1 two days before nothing goes', queue_availability_reminders_at(:S, clk(-2, '12:00'))::bigint, 0);
select expect_num('1 the day before nothing goes', queue_availability_reminders_at(:S, clk(-1, '12:00'))::bigint, 0);
select expect_num('1 on the due date they are reminded', queue_availability_reminders_at(:S, clk(0, '10:00'))::bigint, 3);
select expect_num('1 day 1 after', queue_availability_reminders_at(:S, clk(1, '10:30'))::bigint, 3);
select expect_true('1 a run after ten sends at once',
  (select bool_and(scheduled_for = clk(1, '10:30')) from notifications
    where studio_id = :S and template_key = 'availability_due' and dedupe_key like '%:' || ((select due from t140) + 1)::text));
select expect_num('1 day 2 after', queue_availability_reminders_at(:S, clk(2, '10:30'))::bigint, 3);
select expect_num('1 day 3 after', queue_availability_reminders_at(:S, clk(3, '10:30'))::bigint, 3);
select expect_num('1 day 4 after', queue_availability_reminders_at(:S, clk(4, '10:30'))::bigint, 3);
select expect_num('1 day 5 after is the last', queue_availability_reminders_at(:S, clk(5, '10:30'))::bigint, 3);
select expect_num('1 day 6 after nothing goes: the chase is capped', queue_availability_reminders_at(:S, clk(6, '12:00'))::bigint, 0);
select expect_num('1 and nothing a fortnight after', queue_availability_reminders_at(:S, clk(14, '12:00'))::bigint, 0);

select expect_num('1 seven reminders for the coach with nothing on file', due_count(:U1), 7);
select expect_num('1 seven for the coach with a draft', due_count(:U2), 7);
select expect_num('1 seven for the coach asked for changes', due_count(:U5), 7);
select expect_num('1 none for the coach who has sent', due_count(:U3), 0);
select expect_num('1 none for the approved coach', due_count(:U4), 0);
select expect_num('1 none for the coach on a weekly pattern', due_count(:U6), 0);
select expect_num('1 twenty-one in all, so the coach with no login got none',
  (select count(*) from notifications where studio_id = :S and template_key = 'availability_due'), 21);

select expect_text('1 the link carries the month',
  (select payload ->> 'href' from notifications where template_key = 'availability_due' and user_id = :U1 limit 1),
  'https://140a-remind.studiior.app/instructor/availability?p=' || (select p from t140)::text);
select expect_text('1 the push sentence names the month and the due date',
  (select payload ->> 'push_body' from notifications where template_key = 'availability_due' and user_id = :U1 limit 1),
  'Please send your ' || to_char((select p from t140), 'FMMonth') || ' availability by '
    || to_char((select due from t140), 'FMDD FMMonth') || '.');
select expect_true('1 the changes-requested reminder does not repeat the studio''s note',
  not exists (select 1 from notifications where template_key = 'availability_due' and user_id = :U5
               and payload::text like '%Add Tuesdays%'));

-- Due day 28: the days after it fall in the next month, when the month being
-- collected has moved on. The month that was due is still chased, to day 5.
select expect_num('1 edge: the due date itself', queue_availability_reminders_at(:S2,
  (((select c0 from t140) + 27 + time '10:00') at time zone 'UTC'))::bigint, 1);
select expect_num('1 edge: day 5 after the 28th, across the month end, is still reminded', queue_availability_reminders_at(:S2,
  (((select c0 from t140) + 27 + 5 + time '10:00') at time zone 'UTC'))::bigint, 1);
select expect_num('1 edge: day 6 is not', queue_availability_reminders_at(:S2,
  (((select c0 from t140) + 27 + 6 + time '10:00') at time zone 'UTC'))::bigint, 0);
select expect_text('1 edge: the reminder across the month end is for the month that was due',
  (select payload ->> 'period_start' from notifications where studio_id = :S2 and template_key = 'availability_due'
    order by created_at desc, id limit 1), (select p from t140)::text);

-- The unchanged entry point hands the job the real time and stays internal.
select expect_true('1 queue_availability_reminders(uuid) still answers a number',
  queue_availability_reminders(:S) >= 0);

-- =============================================================================
-- (2) Which months are asked for, and when the reminders stop.
-- =============================================================================
delete from notifications where template_key = 'availability_due';

insert into schedule_publications (studio_id, month, opened_early) values (:S, (select p from t140), false);
select expect_num('2 a normally published month is not reminded', queue_availability_reminders_at(:S, clk(0, '10:00'))::bigint, 0);

update schedule_publications set opened_early = true, coaches_told_at = null where studio_id = :S and month = (select p from t140);
select expect_num('2 a month opened early with coaches not told is reminded', queue_availability_reminders_at(:S, clk(0, '10:00'))::bigint, 3);

update schedule_publications set coaches_told_at = now() where studio_id = :S and month = (select p from t140);
select expect_num('2 once coaches are told the reminders stop', queue_availability_reminders_at(:S, clk(1, '10:00'))::bigint, 0);

delete from schedule_publications where studio_id = :S;
insert into availability_submissions (id, studio_id, instructor_id, period_start, status, submitted_at) values
  ('140a0000-0000-0000-0000-0000000b0001',:S,:KNONE,(select p from t140),'submitted', now());
select expect_num('2 a coach who has sent is no longer reminded', queue_availability_reminders_at(:S, clk(1, '10:00'))::bigint, 2);
select expect_num('2 that coach got nothing on that day',
  (select count(*) from notifications where user_id = :U1 and dedupe_key = 'avail_due:' || :KNONE || ':' || ((select due from t140) + 1)::text), 0);
delete from availability_submissions where id = '140a0000-0000-0000-0000-0000000b0001';

-- A coach's weekly pattern that stops before the month no longer covers it.
update instructor_availability set effective_to = (select p from t140) - 1 where instructor_id = :KPAT and submission_id is null;
select expect_num('2 a pattern that ends before the month is not on file', queue_availability_reminders_at(:S, clk(2, '10:00'))::bigint, 4);
update instructor_availability set effective_to = null where instructor_id = :KPAT and submission_id is null;

-- =============================================================================
-- (3) The manual button and the staff list.
-- =============================================================================
delete from notifications where template_key = 'availability_due';

set role authenticated; select set_config('request.jwt.claim.sub', :OWN, false);
create temp table b1 as select availability_reminder_board(:S) as b;
select expect_num('3 the list holds every active coach', (select jsonb_array_length(b -> 'coaches') from b1), 7);
select expect_num('3 the button would reach three', (select (b ->> 'will_receive')::bigint from b1), 3);
select expect_text('3 the list is for the month being collected', (select b ->> 'period_start' from b1), (select p from t140)::text);
select expect_text('3 the copy link carries the month', (select b ->> 'link' from b1),
  'https://140a-remind.studiior.app/instructor/availability?p=' || (select p from t140)::text);
select expect_text('3 statuses, by name',
  (select string_agg(c ->> 'state', ',' order by c ->> 'name') from b1, jsonb_array_elements(b -> 'coaches') c),
  -- Ada Approved, Cho Changes, Dee Draft, Kit None, Nel Nologin, Pat Pattern, Sia Sent
  'approved,changes_requested,draft,none,none,pattern,submitted');
select expect_text('3 who the button would reach',
  (select string_agg(c ->> 'name', ',' order by c ->> 'name') from b1, jsonb_array_elements(b -> 'coaches') c
    where (c ->> 'will_receive')::boolean), 'Cho Changes,Dee Draft,Kit None');
select expect_true('3 a status has its date, a coach with nothing has none',
  (select (c ->> 'state_at') is not null from b1, jsonb_array_elements(b -> 'coaches') c where c ->> 'name' = 'Sia Sent')
  and (select (c ->> 'state_at') is null from b1, jsonb_array_elements(b -> 'coaches') c where c ->> 'name' = 'Kit None'));
select expect_true('3 nobody has been reminded yet',
  (select bool_and((c ->> 'last_reminded_at') is null) from b1, jsonb_array_elements(b -> 'coaches') c));

select expect_num('3 the owner sends: three reminders', (send_availability_reminders(:S) ->> 'sent')::bigint, 3);
select expect_num('3 pressed again the same day: nobody is reminded twice', (send_availability_reminders(:S) ->> 'sent')::bigint, 0);
create temp table b2 as select availability_reminder_board(:S) as b;
select expect_num('3 the button now reaches nobody today', (select (b ->> 'will_receive')::bigint from b2), 0);
select expect_true('3 last reminded is filled for those three only',
  (select count(*) filter (where (c ->> 'last_reminded_at') is not null) = 3 from b2, jsonb_array_elements(b -> 'coaches') c));
select set_config('request.jwt.claim.sub', '', false); reset role;

select expect_true('3 a manual reminder leaves at once',
  (select bool_and(scheduled_for <= now()) from notifications where studio_id = :S and template_key = 'availability_due'));
select expect_num('3 three emails queued', (select count(*) from notifications where studio_id = :S and template_key = 'availability_due'), 3);
select expect_num('3 each press is audited',
  (select count(*) from audit_logs where studio_id = :S and action = 'availability.reminder_sent' and actor_user_id = :OWN), 2);
select expect_text('3 the audit row holds the count and the month',
  (select (after ->> 'sent') || ' ' || (after ->> 'period') || ' ' || jsonb_array_length(after -> 'instructor_ids')::text
     from audit_logs where studio_id = :S and action = 'availability.reminder_sent' order by created_at, id limit 1),
  '3 ' || (select p from t140)::text || ' 3');

-- One a day, manual and automatic together. The due day is set so that today
-- is a cadence day (the due day, or up to three days after it at month end).
update studio_settings set availability_due_day = least(28, extract(day from (select today from t140))::int) where studio_id = :S;
select expect_num('3 the automatic job on a day the button was pressed sends nothing more',
  queue_availability_reminders_at(:S, (((select today from t140) + time '12:00') at time zone 'UTC'))::bigint, 0);
delete from notifications where template_key = 'availability_due';
select expect_num('3 the automatic job first: three',
  queue_availability_reminders_at(:S, (((select today from t140) + time '12:00') at time zone 'UTC'))::bigint, 3);
set role authenticated; select set_config('request.jwt.claim.sub', :OWN, false);
select expect_num('3 then the button the same day: nobody', (send_availability_reminders(:S) ->> 'sent')::bigint, 0);
select set_config('request.jwt.claim.sub', '', false); reset role;
update studio_settings set availability_due_day = 20 where studio_id = :S;
delete from notifications where template_key = 'availability_due';

-- Who may press it. A caller the check has never seen is included.
set role authenticated;
select set_config('request.jwt.claim.sub', :FD, false);
select expect_raises_saying('3 front desk cannot send', 'PT403', 'only owners and managers', format('select send_availability_reminders(%L)', :S));
select expect_raises_saying('3 front desk cannot read the list', 'PT403', 'only owners and managers', format('select availability_reminder_board(%L)', :S));
select set_config('request.jwt.claim.sub', :U1, false);
select expect_raises_saying('3 a coach cannot send', 'PT403', 'only owners and managers', format('select send_availability_reminders(%L)', :S));
select expect_raises_saying('3 a coach cannot read the list', 'PT403', 'only owners and managers', format('select availability_reminder_board(%L)', :S));
select set_config('request.jwt.claim.sub', :STR, false);
select expect_raises_saying('3 somebody who is staff of no studio cannot send', 'PT403', 'only owners and managers', format('select send_availability_reminders(%L)', :S));
select expect_raises_saying('3 nor read the list', 'PT403', 'only owners and managers', format('select availability_reminder_board(%L)', :S));
select set_config('request.jwt.claim.sub', '', false); reset role;
select expect_num('3 the refused callers queued nothing', (select count(*) from notifications where template_key = 'availability_due'), 0);

-- The month has to be open to coaches, and the email switched on.
insert into schedule_publications (studio_id, month, opened_early) values (:S, (select p from t140), false);
set role authenticated; select set_config('request.jwt.claim.sub', :OWN, false);
select expect_raises_saying('3 a normally published month cannot be reminded', 'PT409', 'schedule is published', format('select send_availability_reminders(%L)', :S));
select expect_num('3 and the list says the button reaches nobody', (availability_reminder_board(:S) ->> 'will_receive')::bigint, 0);
select expect_true('3 and that reminders are not running', not (availability_reminder_board(:S) ->> 'reminders_running')::boolean);
select set_config('request.jwt.claim.sub', '', false); reset role;
update schedule_publications set opened_early = true where studio_id = :S and month = (select p from t140);
update studio_settings set disabled_templates = array['availability_due'] where studio_id = :S;
set role authenticated; select set_config('request.jwt.claim.sub', :OWN, false);
select expect_raises_saying('3 with the email switched off the button says so', 'PT409', 'switched off', format('select send_availability_reminders(%L)', :S));
select set_config('request.jwt.claim.sub', '', false); reset role;
select expect_num('3 with the email switched off the automatic job sends nothing either',
  queue_availability_reminders_at(:S, clk(0, '10:00'))::bigint, 0);
update studio_settings set disabled_templates = '{}' where studio_id = :S;
select expect_num('3 switched on again, it does',
  queue_availability_reminders_at(:S, clk(0, '10:00'))::bigint, 3);
delete from notifications where template_key = 'availability_due';
set role authenticated; select set_config('request.jwt.claim.sub', :OWN, false);
select expect_num('3 a month opened early with coaches not told can be reminded by the button', (send_availability_reminders(:S) ->> 'sent')::bigint, 3);
select expect_raises_saying('3 a month that has gone cannot be reminded', 'PT422', 'been and gone',
  format('select send_availability_reminders(%L, %L)', :S, ((select c0 from t140) - interval '1 month')::date));
select set_config('request.jwt.claim.sub', '', false); reset role;
delete from schedule_publications where studio_id = :S;

-- =============================================================================
-- (4) An approved month is locked in the database.
-- =============================================================================
set role authenticated; select set_config('request.jwt.claim.sub', :U4, false);
select expect_raises_saying('4 the coach cannot send a change to an approved month', 'PT409',
  'Your ' || to_char((select p from t140), 'FMMonth') || ' availability is approved. Ask the studio to reopen it if something has changed.',
  format('select submit_availability(%L, %L, %L::jsonb, true)', :KAPPR, (select p from t140), '[{"day":3,"ranges":[{"from":"08:00","to":"12:00"}]}]'));
select expect_raises_saying('4 nor save a draft over it', 'PT409', 'availability is approved',
  format('select submit_availability(%L, %L, %L::jsonb, false)', :KAPPR, (select p from t140), '[]'));
select set_config('request.jwt.claim.sub', '', false); reset role;
select expect_text('4 the month is still approved', (select status from availability_submissions where id = :SUBAPPR), 'approved');
select expect_num('4 and its hours are untouched',
  (select count(*) from instructor_availability where submission_id = :SUBAPPR and day_of_week = 1 and approval_status = 'approved'), 1);

set role authenticated; select set_config('request.jwt.claim.sub', :OWN, false);
select expect_text('4 a manager can still change it, and it stays approved',
  submit_availability(:KAPPR, (select p from t140), '[{"day":4,"ranges":[{"from":"08:00","to":"12:00"}]}]'::jsonb, true) ->> 'status', 'approved');
select expect_true('4 the studio reopens it', (request_availability_changes(:SUBAPPR, 'Reopened so you can make changes.') ->> 'ok')::boolean);
select set_config('request.jwt.claim.sub', :U4, false);
select expect_text('4 after the reopen the coach can send again',
  submit_availability(:KAPPR, (select p from t140), '[{"day":5,"ranges":[{"from":"08:00","to":"12:00"}]}]'::jsonb, true) ->> 'status', 'submitted');
select set_config('request.jwt.claim.sub', :U1, false);
select expect_text('4 a coach with nothing on file sends as before',
  submit_availability(:KNONE, (select p from t140), '[{"day":1,"ranges":[{"from":"08:00","to":"12:00"}]}]'::jsonb, false) ->> 'status', 'draft');
select set_config('request.jwt.claim.sub', '', false); reset role;

-- =============================================================================
-- (5) The wording: the platform default, then the Reform shape, and the push.
-- =============================================================================
delete from notifications where template_key = 'availability_due';
insert into device_tokens (user_id, studio_id, platform, token) values (:U1, :S, 'ios', '140a-device-token');
select expect_num('5 one reminder to render', queue_availability_reminders_at(:S, clk(0, '10:00'))::bigint - 2, 1);

create temp table r1 as
select r.* from notifications n, render_notification(n.id) r
 where n.template_key = 'availability_due' and n.user_id = :U1;
select expect_text('5 platform subject', (select subject from r1),
  'Kit, please send your ' || to_char((select p from t140), 'FMMonth') || ' availability');
select expect_true('5 platform body opens with the first name', (select text_body like 'Hi Kit,%' from r1));
select expect_true('5 platform body asks by the due date',
  (select position('Please send your ' || to_char((select p from t140), 'FMMonth') || ' availability by '
     || to_char((select due from t140), 'FMDD FMMonth') || '. It takes about two minutes.' in text_body) > 0 from r1));
select expect_true('5 platform text carries the link with the month',
  (select position('Send my availability: https://140a-remind.studiior.app/instructor/availability?p=' || (select p from t140)::text in text_body) > 0 from r1));
select expect_true('5 platform sign-off is the studio name',
  (select position(E'Thank you!\n\nRemind Co' in text_body) > 0 from r1));
select expect_true('5 the HTML has the button on the same link',
  (select position('href="https://140a-remind.studiior.app/instructor/availability?p=' || (select p from t140)::text || '"' in html_body) > 0
      and position('>Send my availability</a>' in html_body) > 0 from r1));
select expect_true('5 no token is left unfilled',
  (select subject !~ '\{[a-z_]+\}' and text_body !~ '\{[a-z_]+\}' and html_body !~ '\{(first_name|month|due_date|availability_url|studio_name|accent|accent_on|button)\}' from r1));

select expect_num('5 the coach with a device gets the push too',
  (select count(*) from push_outbox where studio_id = :S and user_id = :U1 and template_key = 'availability_due'), 1);
select expect_text('5 the push says the sentence',
  (select payload ->> 'push_body' from push_outbox where user_id = :U1 and template_key = 'availability_due'),
  'Please send your ' || to_char((select p from t140), 'FMMonth') || ' availability by '
    || to_char((select due from t140), 'FMDD FMMonth') || '.');
select expect_text('5 and opens the form on the month',
  (select payload ->> 'url' from push_outbox where user_id = :U1 and template_key = 'availability_due'),
  'https://140a-remind.studiior.app/instructor/availability?p=' || (select p from t140)::text);
select expect_true('5 the push leaves when the email does',
  (select p.scheduled_for = n.scheduled_for from push_outbox p join notifications n on n.id = p.notification_id
    where p.user_id = :U1 and p.template_key = 'availability_due'));
select expect_num('5 a coach with no device gets no push',
  (select count(*) from push_outbox where studio_id = :S and user_id = :U2 and template_key = 'availability_due'), 0);
select expect_true('5 availability_due is on the push list', 'availability_due' = any (push_templates()));

-- The Reform shape, as the migration writes it for that studio's override.
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html) values
  (:S, 'availability_due', '{first_name}, please send your {month} availability',
   E'Hi Coach {first_name},\n\nPlease send your {month} availability by {due_date}. It takes about two minutes.\n\n[Send my availability]({availability_url}){button}\n\nThank you!\n\nRPC Studio',
   E'Hi Coach {first_name},\n\nPlease send your {month} availability by {due_date}. It takes about two minutes.\n\nSend my availability: {availability_url}\n\nThank you!\n\nRPC Studio',
   '<p>Hi Coach {first_name},</p>
<p>Please send your {month} availability by {due_date}. It takes about two minutes.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{availability_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Send my availability</a></td></tr></table>
<p>Thank you!</p>
<p>RPC Studio</p>');
create temp table r2 as
select r.* from notifications n, render_notification(n.id) r
 where n.template_key = 'availability_due' and n.user_id = :U1;
select expect_text('5 Reform subject', (select subject from r2),
  'Kit, please send your ' || to_char((select p from t140), 'FMMonth') || ' availability');
select expect_true('5 Reform greeting', (select text_body like E'Hi Coach Kit,\n\nPlease send your %' from r2));
select expect_true('5 Reform sign-off, a blank line between the two lines',
  (select position(E'Thank you!\n\nRPC Studio' in text_body) > 0 from r2));
select expect_true('5 Reform text carries the link with the month',
  (select position('Send my availability: https://140a-remind.studiior.app/instructor/availability?p=' in text_body) > 0 from r2));
select expect_true('5 Reform HTML has the button and both sign-off lines',
  (select position('>Send my availability</a>' in html_body) > 0
      and position('<p>Thank you!</p>' in html_body) > 0 and position('<p>RPC Studio</p>' in html_body) > 0 from r2));
select expect_true('5 Reform wording has no em dash', (select position('—' in subject || text_body) = 0 from r2));

-- The sample the template editor previews with knows the new tokens.
select expect_true('5 the template sample knows the new tokens',
  template_sample_context(:S, 'x@example.com', 'Kit') ?& array['due_date', 'availability_url', 'month', 'first_name']);

-- =============================================================================
-- (6) Who may call what, and the anon surface.
-- =============================================================================
select expect_true('6 the internal functions are closed to client roles',
  not has_function_privilege('anon', 'queue_availability_reminders_at(uuid,timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'queue_availability_reminders_at(uuid,timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'queue_availability_reminders(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'queue_availability_reminder_run(uuid,uuid,date,date,timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'availability_month_open_run(uuid,date)', 'execute'));
select expect_true('6 the button and the list are for signed-in staff, never anon',
  has_function_privilege('authenticated', 'send_availability_reminders(uuid,date)', 'execute')
  and has_function_privilege('authenticated', 'availability_reminder_board(uuid,date)', 'execute')
  and not has_function_privilege('anon', 'send_availability_reminders(uuid,date)', 'execute')
  and not has_function_privilege('anon', 'availability_reminder_board(uuid,date)', 'execute')
  and not has_function_privilege('anon', 'submit_availability(uuid,date,jsonb,boolean)', 'execute'));
select expect_num('6 the anon surface is exactly sixteen',
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb', 'clk', 'due_count')), 16);
