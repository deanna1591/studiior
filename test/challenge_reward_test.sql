-- =============================================================================
-- Decision 153: a challenge can give its reward by itself, a free class.
-- UUID space: d153
-- =============================================================================
\set A   '''d1530000-0000-0000-0000-000000000001'''
\set B   '''d1530000-0000-0000-0000-000000000002'''
\set OWN '''d1530000-0000-0000-0000-0000000000a1'''
\set FD  '''d1530000-0000-0000-0000-0000000000f1'''
\set OWB '''d1530000-0000-0000-0000-0000000000b1'''
\set STR '''d1530000-0000-0000-0000-0000000000c9'''
\set M1  '''d1530000-0000-0000-0000-0000000dd001'''
\set M2  '''d1530000-0000-0000-0000-0000000dd002'''
\set M3  '''d1530000-0000-0000-0000-0000000dd003'''
\set M4  '''d1530000-0000-0000-0000-0000000dd004'''
\set M5  '''d1530000-0000-0000-0000-0000000dd005'''
\set M6  '''d1530000-0000-0000-0000-0000000dd006'''
\set C0  '''d1530000-0000-0000-0000-00000000c000'''
\set C1  '''d1530000-0000-0000-0000-00000000c001'''
\set C2  '''d1530000-0000-0000-0000-00000000c002'''
\set C3  '''d1530000-0000-0000-0000-00000000c003'''
\set C4  '''d1530000-0000-0000-0000-00000000c004'''

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want::text,'null'), coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$
begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if;
end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$
begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if;
end $$;
create or replace function expect_raises(label text, sql text, code text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'FAIL  %  expected %, nothing raised', label, code;
exception when others then
  if sqlstate = code then raise notice 'PASS  %  (got %)', label, code;
  elsif sqlerrm like 'FAIL  %' then raise;
  else raise exception 'FAIL  %  expected %, got % (%)', label, code, sqlstate, sqlerrm; end if;
end $$;
-- Run one statement as a signed-in user, then come back.
create or replace function as_user(p_user uuid, p_sql text)
returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claim.sub', '', true);
  return v;
exception when others then
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claim.sub', '', true);
  raise;
end $$;
create or replace function t_today() returns date language sql stable as
$$ select (now() at time zone 'Asia/Manila')::date $$;
create or replace function t_mail(p_member uuid, p_key text) returns bigint language sql stable as
$$ select count(*) from notifications where member_id = p_member and template_key = p_key $$;
create or replace function t_part(p_ch uuid, p_member uuid) returns uuid language sql stable as
$$ select id from challenge_participants where challenge_id = p_ch and member_id = p_member $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:OWN), (:FD), (:OWB), (:STR),
  ('d1530000-0000-0000-0000-0000000000e1'), ('d1530000-0000-0000-0000-0000000000e2'),
  ('d1530000-0000-0000-0000-0000000000e3'), ('d1530000-0000-0000-0000-0000000000e4'),
  ('d1530000-0000-0000-0000-0000000000e5'), ('d1530000-0000-0000-0000-0000000000e6');
insert into profiles (id, email) values
  (:OWN,'d153-owner@example.com'), (:FD,'d153-desk@example.com'),
  (:OWB,'d153-ownerb@example.com'), (:STR,'d153-stranger@example.com'),
  ('d1530000-0000-0000-0000-0000000000e1','d153-m1@example.com'),
  ('d1530000-0000-0000-0000-0000000000e2','d153-m2@example.com'),
  ('d1530000-0000-0000-0000-0000000000e3','d153-m3@example.com'),
  ('d1530000-0000-0000-0000-0000000000e4','d153-m4@example.com'),
  ('d1530000-0000-0000-0000-0000000000e5','d153-m5@example.com'),
  ('d1530000-0000-0000-0000-0000000000e6','d153-m6@example.com');
insert into studios (id, name, slug, timezone, currency, status) values
  (:A,'Reward A','d153-a','Asia/Manila','PHP','active'),
  (:B,'Reward B','d153-b','Asia/Manila','PHP','active');
insert into studio_settings (studio_id) values (:A), (:B);
insert into locations (id, studio_id, name, is_primary) values
  ('d1530000-0000-0000-0000-00000000000a', :A, 'Main', true),
  ('d1530000-0000-0000-0000-00000000000b', :B, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role) values
  ('d1530000-0000-0000-0000-00000000aa01', :A, :OWN, 'd153-owner@example.com', 'owner'),
  ('d1530000-0000-0000-0000-00000000aa02', :A, :FD,  'd153-desk@example.com',  'front_desk'),
  ('d1530000-0000-0000-0000-00000000bb01', :B, :OWB, 'd153-ownerb@example.com','owner');
insert into rooms (id, studio_id, location_id, name, capacity) values
  ('d1530000-0000-0000-0000-0000000ee001', :A, 'd1530000-0000-0000-0000-00000000000a', 'R1', 20);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('d1530000-0000-0000-0000-0000000cc001', :A, 'Reformer', 50, 20);
insert into members (id, studio_id, user_id, first_name, last_name, email, joined_on, waiver_signed_at) values
  (:M1, :A, 'd1530000-0000-0000-0000-0000000000e1', 'Mia', 'One',   'd153-m1@example.com', current_date - 60, now()),
  (:M2, :A, 'd1530000-0000-0000-0000-0000000000e2', 'Noa', 'Two',   'd153-m2@example.com', current_date - 60, now()),
  (:M3, :A, 'd1530000-0000-0000-0000-0000000000e3', 'Ola', 'Three', 'd153-m3@example.com', current_date - 60, now()),
  (:M4, :A, 'd1530000-0000-0000-0000-0000000000e4', 'Pia', 'Four',  'd153-m4@example.com', current_date - 60, now()),
  (:M5, :A, 'd1530000-0000-0000-0000-0000000000e5', 'Rae', 'Five',  'd153-m5@example.com', current_date - 60, now()),
  (:M6, :A, 'd1530000-0000-0000-0000-0000000000e6', 'Sky', 'Six',   'd153-m6@example.com', current_date - 60, now());
-- M1 has push on. M2 has switched challenge emails off.
insert into device_tokens (user_id, studio_id, platform, token) values
  ('d1530000-0000-0000-0000-0000000000e1', :A, 'ios', 'd153-device-token');
insert into notification_preferences (studio_id, member_id, challenge_email) values (:A, :M2, false)
on conflict (member_id) do update set challenge_email = false;

-- C0 text only. C1 the free-class challenge. C2 for attendance undone.
-- C3 running text-only, switched on later. C4 its dates already passed.
insert into challenges (id, studio_id, title, audience, type, goal_value, class_type_ids,
                        starts_on, ends_on, join_deadline, status, reward_description) values
  (:C0, :A, 'Text only', 'member','class_count',1,'[]'::jsonb, t_today() - 14, t_today() + 30, t_today() + 5, 'active', 'A studio tote bag'),
  (:C1, :A, 'January Eight', 'member','class_count',1,'[]'::jsonb, t_today() - 14, t_today() + 30, t_today() + 5, 'active', null),
  (:C2, :A, 'Undone', 'member','class_count',1,'[]'::jsonb, t_today() - 14, t_today() + 30, t_today() + 5, 'active', null),
  (:C3, :A, 'Switched on', 'member','class_count',1,'[]'::jsonb, t_today() - 14, t_today() + 30, t_today() + 5, 'active', 'A surprise'),
  (:C4, :A, 'Too late', 'member','class_count',1,'[]'::jsonb, t_today() - 40, t_today() - 10, t_today() - 30, 'ended', null);

select set_config('t.rev0',    (dashboard_revenue(:A, current_date - 90, current_date + 1) ->> 'total_cents'), false);
select set_config('t.sold0',   (dashboard_revenue(:A, current_date - 90, current_date + 1) -> 'counts' ->> 'memberships_sold'), false);
select set_config('t.scount0', (sales_totals(:A, current_date - 90, current_date + 1) ->> 'count'), false);
select set_config('t.sgross0', (sales_totals(:A, current_date - 90, current_date + 1) ->> 'gross_cents'), false);
select set_config('t.pay0',    (select count(*)::text from payments where studio_id = :A), false);
select set_config('t.jobs0',   (select count(*)::text from cron.job), false);

-- =============================================================================
-- 1. Setting the reward: who may, and what is refused.
-- =============================================================================
select expect_text('a new challenge is text only', (select reward_kind from challenges where id = :C1), 'text');
select expect_raises('front desk cannot set it',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 1, %L, %L)$q$)', :FD, :C1, t_today() + 3, t_today() + 30), 'PT403');
select expect_raises('another studio''s owner cannot set it',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 1, %L, %L)$q$)', :OWB, :C1, t_today() + 3, t_today() + 30), 'PT403');
select expect_raises('a signed-in stranger cannot set it',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 1, %L, %L)$q$)', :STR, :C1, t_today() + 3, t_today() + 30), 'PT403');
select expect_raises('the dates are needed',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 1, null, null)$q$)', :OWN, :C1), 'PT400');
select expect_raises('the last day cannot be before the first',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 1, %L, %L)$q$)', :OWN, :C1, t_today() + 9, t_today() + 3), 'PT400');
select expect_raises('eleven classes is too many',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 11, %L, %L)$q$)', :OWN, :C1, t_today() + 3, t_today() + 30), 'PT400');
select expect_raises('a last day in the past is refused',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 1, %L, %L)$q$)', :OWN, :C4, t_today() - 9, t_today() - 3), 'PT400');

select as_user(:OWN, format('select challenge_reward_set(%L, ''free_class'', 1, %L, %L)', :C1, t_today() + 3, t_today() + 30));
select expect_text('the owner set a free class', (select reward_kind from challenges where id = :C1), 'free_class');
select expect_text('a blank reward text is filled', (select reward_description from challenges where id = :C1), '1 free class');
select expect_text('one hidden plan was made, no price',
  (select p.visibility || '/' || p.status || '/' || p.type || '/' || p.price_cents || '/' || p.credits || '/' || p.name
     from membership_plans p join challenges c on c.reward_plan_id = p.id where c.id = :C1),
  'hidden/active/class_pack/0/1/January Eight reward');
select expect_true('the plan is not counted for conversion',
  (select not p.counts_for_conversion from membership_plans p join challenges c on c.reward_plan_id = p.id where c.id = :C1));
select expect_num('setting it wrote an audit row',
  (select count(*) from audit_logs where action = 'challenge.reward_set' and entity_id = :C1 and actor_user_id = :OWN), 1);
select expect_num('a text-only challenge has no plan', (select count(*) from challenges where id = :C0 and reward_plan_id is not null), 0);

-- =============================================================================
-- 2. Held until the first day. Nothing is on the account before it.
-- =============================================================================
insert into challenge_participants (studio_id, challenge_id, audience, member_id, goal_value, progress, completed_at) values
  (:A, :C1, 'member', :M1, 1, 1, now() - interval '1 day'),
  (:A, :C1, 'member', :M2, 1, 1, now() - interval '20 hours'),
  (:A, :C1, 'member', :M5, 1, 0, null),
  (:A, :C0, 'member', :M1, 1, 1, now() - interval '1 day'),
  (:A, :C3, 'member', :M4, 1, 1, now() - interval '3 days'),
  (:A, :C4, 'member', :M6, 1, 1, now() - interval '12 days');

select expect_text('completed email line before the first day',
  challenge_reward_line_run(:C1),
  'Your reward is 1 free class. It will be in your account on ' || to_char(t_today() + 3, 'FMDay FMDD FMMonth')
  || ', and you can use it until ' || to_char(t_today() + 30, 'FMDay FMDD FMMonth') || '.');
select expect_true('a text-only challenge has no such line', challenge_reward_line_run(:C0) is null);
select queue_challenge_completed(t_part(:C1, :M1));
select queue_challenge_completed(t_part(:C0, :M1));
select expect_text('the completed email carries the free class line',
  (select payload ->> 'reward_line' from notifications where dedupe_key = 'challenge_completed:' || t_part(:C1, :M1)),
  challenge_reward_line_run(:C1));
select expect_text('a text-only completed email is as before',
  (select payload ->> 'reward_line' from notifications where dedupe_key = 'challenge_completed:' || t_part(:C0, :M1)),
  'A studio tote bag');

select expect_num('the sweep gives nothing before the first day', (sweep_challenges() ->> 'rewards')::bigint, 0);
select expect_num('no reward row yet', (select count(*) from challenge_rewards where challenge_id = :C1), 0);
select expect_num('nothing on the account yet', (select count(*) from memberships where member_id in (:M1, :M2)), 0);
select expect_text('the finisher is waiting', challenge_reward_state_run(t_part(:C1, :M1)), 'waiting');
select expect_true('a member who has not finished has no state', challenge_reward_state_run(t_part(:C1, :M5)) is null);
select expect_text('the member sees it as earned',
  as_user('d1530000-0000-0000-0000-0000000000e1', format('select member_challenge_detail(%L)', :C1)) -> 'reward' ->> 'state', 'waiting');
select expect_true('a text-only challenge shows no reward block',
  (as_user('d1530000-0000-0000-0000-0000000000e1', format('select member_challenge_detail(%L)', :C0)) -> 'reward') = 'null'::jsonb);

-- =============================================================================
-- 3. The first day comes. Given once, complimentary, no payment.
-- =============================================================================
select as_user(:OWN, format('select challenge_reward_set(%L, ''free_class'', 1, %L, %L)', :C1, t_today(), t_today() + 30));
select expect_text('completed email line once the first day has come',
  challenge_reward_line_run(:C1),
  'Your reward is 1 free class. It will be in your account within the hour, and you can use it until '
  || to_char(t_today() + 30, 'FMDay FMDD FMMonth') || '.');

select expect_num('the sweep gives it to both finishers', (sweep_challenges() ->> 'rewards')::bigint, 2);
select expect_num('one reward row each', (select count(*) from challenge_rewards where challenge_id = :C1 and status = 'given'), 2);
select expect_num('a second sweep gives nothing more', (sweep_challenges() ->> 'rewards')::bigint, 0);
select expect_num('still one membership each', (select count(*) from memberships where member_id in (:M1, :M2)), 2);
select expect_text('the membership is complimentary, ends on the last day, one class',
  (select ms.status || '/' || ms.complimentary || '/' || ms.price_cents || '/' || ms.credits_remaining || '/' || (ms.expires_on = t_today() + 30)
          || '/' || ms.complimentary_reason
     from memberships ms where ms.member_id = :M1),
  'active/true/0/1/true/Challenge reward: January Eight');
select expect_num('a complimentary_granted event was written',
  (select count(*) from membership_events e join memberships ms on ms.id = e.membership_id
    where ms.member_id = :M1 and e.type = 'complimentary_granted'), 1);
select expect_num('no payment row was written', (select count(*) from payments where studio_id = :A), current_setting('t.pay0')::bigint);
select expect_text('the finisher now has it', challenge_reward_state_run(t_part(:C1, :M1)), 'given');
select expect_num('the unfinished member got nothing', (select count(*) from memberships where member_id = :M5), 0);
select expect_num('the text-only finisher got no reward row', (select count(*) from challenge_rewards where challenge_id = :C0), 0);
select expect_num('nothing for the challenge whose dates passed', (select count(*) from challenge_rewards where challenge_id = :C4), 0);

-- Told once, by email and by push, never inside quiet hours.
select expect_num('M1 got the reward email once', t_mail(:M1, 'challenge_reward_given'), 1);
select expect_num('M2 switched challenge emails off, so none', t_mail(:M2, 'challenge_reward_given'), 0);
select expect_text('the email carries the reward and the last day',
  (select (payload ->> 'reward_words') || '|' || (payload ->> 'last_day') || '|' || (payload ->> 'challenge_title')
     from notifications where member_id = :M1 and template_key = 'challenge_reward_given'),
  '1 free class|' || to_char(t_today() + 30, 'FMDay FMDD FMMonth') || '|January Eight');
select expect_true('the email waits for 8:00 am when it is quiet hours',
  (select scheduled_for = quiet_hours_shift(scheduled_for, 'Asia/Manila')
          and extract(hour from scheduled_for at time zone 'Asia/Manila') between 8 and 20
     from notifications where member_id = :M1 and template_key = 'challenge_reward_given'));
select expect_num('M1 has push on and got one push', (select count(*) from push_outbox
   where user_id = 'd1530000-0000-0000-0000-0000000000e1' and dedupe_key like 'challenge_reward_given:%'), 1);
select expect_text('the push says what and by when',
  (select (payload ->> 'title') || '|' || (payload ->> 'body') from push_outbox
    where user_id = 'd1530000-0000-0000-0000-0000000000e1' and dedupe_key like 'challenge_reward_given:%'),
  'Your free class is here|You finished January Eight. Use it by ' || to_char(t_today() + 30, 'FMDay FMDD FMMonth') || '.');
select expect_true('the push also keeps out of quiet hours',
  (select extract(hour from scheduled_for at time zone 'Asia/Manila') between 8 and 20 from push_outbox
    where user_id = 'd1530000-0000-0000-0000-0000000000e1' and dedupe_key like 'challenge_reward_given:%'));
select expect_num('M2 has no device, so no push', (select count(*) from push_outbox
   where user_id = 'd1530000-0000-0000-0000-0000000000e2'), 0);

-- =============================================================================
-- 4. Locked after the first reward.
-- =============================================================================
select expect_raises('the reward cannot be changed once given',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''free_class'', 2, %L, %L)$q$)', :OWN, :C1, t_today(), t_today() + 30), 'PT409');
select expect_raises('nor switched off',
  format('select as_user(%L, $q$select challenge_reward_set(%L, ''text'')$q$)', :OWN, :C1), 'PT409');
select expect_raises('nor by a direct write to the table',
  format('update challenges set reward_classes = 5 where id = %L', :C1), 'PT409');
select expect_true('the challenge page reads it as locked',
  (as_user(:OWN, format('select challenge_overview(%L)', :C1)) ->> 'reward_locked')::boolean);
update challenges set description = 'Still editable' where id = :C1;
select expect_text('other fields can still be edited', (select description from challenges where id = :C1), 'Still editable');

-- =============================================================================
-- 5. Using it: a group class books on it with no payment. Then it is used.
-- =============================================================================
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, starts_at, ends_at, status) values
  ('d1530000-0000-0000-0000-0000000a0001', :A, 'd1530000-0000-0000-0000-00000000000a', 'd1530000-0000-0000-0000-0000000cc001',
   'd1530000-0000-0000-0000-0000000ee001', 'Tomorrow', 20, now() + interval '1 day', now() + interval '1 day 50 minutes', 'scheduled'),
  ('d1530000-0000-0000-0000-0000000a0002', :A, 'd1530000-0000-0000-0000-00000000000a', 'd1530000-0000-0000-0000-0000000cc001',
   'd1530000-0000-0000-0000-0000000ee001', 'Day after', 20, now() + interval '2 days', now() + interval '2 days 50 minutes', 'scheduled');
select expect_text('the reward books a group class',
  (select coalesce(failure_reason, 'ok') from book_class('d1530000-0000-0000-0000-0000000a0001', :M1, 'front_desk')), 'ok');
select expect_true('the booking sits on the reward membership, no fee, not a join',
  (select b.membership_id = (select id from memberships where member_id = :M1)
          and coalesce(b.fee_charged_cents, 0) = 0 and not coalesce(b.is_join, false)
     from bookings b where b.occurrence_id = 'd1530000-0000-0000-0000-0000000a0001' and b.member_id = :M1));
select expect_num('still no payment row', (select count(*) from payments where studio_id = :A), current_setting('t.pay0')::bigint);
select expect_text('it now reads as used', challenge_reward_state_run(t_part(:C1, :M1)), 'used');
select expect_text('the member sees it as used',
  as_user('d1530000-0000-0000-0000-0000000000e1', format('select member_challenge_detail(%L)', :C1)) -> 'reward' ->> 'state', 'used');

-- Not bookable after the last day: M2's reward, with its last day behind it.
update memberships set expires_on = t_today() - 1 where member_id = :M2;
select expect_true('after the last day it does not book',
  (select coalesce(failure_reason, 'ok') <> 'ok' or payment_source is distinct from 'class_pack'
     from book_class('d1530000-0000-0000-0000-0000000a0002', :M2, 'front_desk')));
select expect_num('no booking was made on the lapsed reward',
  (select count(*) from bookings b where b.member_id = :M2 and b.membership_id = (select id from memberships where member_id = :M2)
      and b.status = 'booked'), 0);
select expect_text('it reads as expired', challenge_reward_state_run(t_part(:C1, :M2)), 'expired');
update memberships set expires_on = t_today() + 30 where member_id = :M2;

-- =============================================================================
-- 6. Attendance undone. Before it is given: nothing. After: it stays.
-- =============================================================================
select as_user(:OWN, format('select challenge_reward_set(%L, ''free_class'', 1, %L, %L)', :C2, t_today() + 2, t_today() + 30));
insert into class_occurrences (id, studio_id, location_id, class_type_id, room_id, name, capacity, starts_at, ends_at, status) values
  ('d1530000-0000-0000-0000-0000000a0003', :A, 'd1530000-0000-0000-0000-00000000000a', 'd1530000-0000-0000-0000-0000000cc001',
   'd1530000-0000-0000-0000-0000000ee001', 'Two days ago', 20, now() - interval '2 days', now() - interval '2 days' + interval '50 minutes', 'completed');
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at) values
  ('d1530000-0000-0000-0000-0000000b0003', :A, 'd1530000-0000-0000-0000-0000000a0003', :M3, 'booked', 'class_pack', now() - interval '3 days');
select as_user('d1530000-0000-0000-0000-0000000000e3', format('select to_jsonb(join_challenge(%L))', :C2));
update bookings set status = 'attended' where id = 'd1530000-0000-0000-0000-0000000b0003';
select expect_true('M3 completed by attending', (select completed_at is not null from challenge_participants where id = t_part(:C2, :M3)));
select expect_text('and is waiting for the first day', challenge_reward_state_run(t_part(:C2, :M3)), 'waiting');
update bookings set status = 'no_show' where id = 'd1530000-0000-0000-0000-0000000b0003';
select expect_true('the attendance was undone, so M3 is no longer a finisher',
  (select completed_at is null from challenge_participants where id = t_part(:C2, :M3)));
select as_user(:OWN, format('select challenge_reward_set(%L, ''free_class'', 1, %L, %L)', :C2, t_today(), t_today() + 30));
select expect_num('the sweep gives M3 nothing', (sweep_challenges() ->> 'rewards')::bigint, 0);
select expect_num('M3 has no reward row', (select count(*) from challenge_rewards where challenge_id = :C2), 0);
select expect_num('and nothing on the account', (select count(*) from memberships where member_id = :M3), 0);
-- After it is given: M2's completion is taken away, the reward stays.
update challenge_participants set completed_at = null, progress = 0 where id = t_part(:C1, :M2);
select sweep_challenges();
select expect_text('a reward already given stays', (select status from challenge_rewards where participant_id = t_part(:C1, :M2)), 'given');
select expect_text('and its membership is still active', (select status::text from memberships where member_id = :M2), 'active');

-- =============================================================================
-- 7. Switched on for a challenge already running. Earlier finishers included.
-- =============================================================================
select expect_num('before: the text-only finisher has nothing', (select count(*) from memberships where member_id = :M4), 0);
select as_user(:OWN, format('select challenge_reward_set(%L, ''free_class'', 2, %L, %L)', :C3, t_today(), t_today() + 10));
select expect_text('the studio''s own reward text is kept', (select reward_description from challenges where id = :C3), 'A surprise');
select expect_num('the sweep gives it to the earlier finisher', (sweep_challenges() ->> 'rewards')::bigint, 1);
select expect_text('two classes, ending on the last day',
  (select credits_remaining || '/' || (expires_on = t_today() + 10) from memberships where member_id = :M4), '2/true');
select expect_num('the push and email went once for M4', t_mail(:M4, 'challenge_reward_given'), 1);

-- =============================================================================
-- 8. By hand: give and take back, manager only, audited.
-- =============================================================================
select expect_raises('front desk cannot give',
  format('select as_user(%L, $q$select challenge_reward_give(%L, %L, ''Kind'')$q$)', :FD, :C1, :M5), 'PT403');
select expect_raises('another studio''s owner cannot give',
  format('select as_user(%L, $q$select challenge_reward_give(%L, %L, ''Kind'')$q$)', :OWB, :C1, :M5), 'PT403');
select expect_raises('a stranger cannot give',
  format('select as_user(%L, $q$select challenge_reward_give(%L, %L, ''Kind'')$q$)', :STR, :C1, :M5), 'PT403');
select expect_raises('a reason is needed to give',
  format('select as_user(%L, $q$select challenge_reward_give(%L, %L, '' '')$q$)', :OWN, :C1, :M5), 'PT400');
select expect_raises('a member who did not join cannot be given it',
  format('select as_user(%L, $q$select challenge_reward_give(%L, %L, ''Kind'')$q$)', :OWN, :C1, :M6), 'PT404');
select expect_raises('a text-only challenge has nothing to give',
  format('select as_user(%L, $q$select challenge_reward_give(%L, %L, ''Kind'')$q$)', :OWN, :C0, :M1), 'PT409');
select expect_raises('a member who has it cannot be given it twice',
  format('select as_user(%L, $q$select challenge_reward_give(%L, %L, ''Kind'')$q$)', :OWN, :C1, :M1), 'PT409');

select as_user(:OWN, format('select challenge_reward_give(%L, %L, ''Injured in week three'')', :C1, :M5));
select expect_text('the owner gave it by hand, with the reason',
  (select status || '/' || give_reason || '/' || (given_by = :OWN) from challenge_rewards where participant_id = t_part(:C1, :M5)),
  'given/Injured in week three/true');
select expect_num('giving wrote an audit row',
  (select count(*) from audit_logs where action = 'challenge.reward_given' and actor_user_id = :OWN
      and after ->> 'reason' = 'Injured in week three'), 1);
select expect_num('M5 has the class', (select credits_remaining from memberships where member_id = :M5 and status = 'active'), 1);

select expect_raises('front desk cannot take back',
  format('select as_user(%L, $q$select challenge_reward_take_back(%L, %L, ''Mistake'')$q$)', :FD, :C1, :M5), 'PT403');
select expect_raises('another studio''s owner cannot take back',
  format('select as_user(%L, $q$select challenge_reward_take_back(%L, %L, ''Mistake'')$q$)', :OWB, :C1, :M5), 'PT403');
select expect_raises('a reason is needed to take back',
  format('select as_user(%L, $q$select challenge_reward_take_back(%L, %L, null)$q$)', :OWN, :C1, :M5), 'PT400');
select expect_raises('take back is refused once a class is booked with it',
  format('select as_user(%L, $q$select challenge_reward_take_back(%L, %L, ''Mistake'')$q$)', :OWN, :C1, :M1), 'PT409');

select as_user(:OWN, format('select challenge_reward_take_back(%L, %L, ''Given to the wrong person'')', :C1, :M5));
select expect_text('taken back, with who and why',
  (select status || '/' || take_back_reason || '/' || (taken_back_by = :OWN) from challenge_rewards where participant_id = t_part(:C1, :M5)),
  'taken_back/Given to the wrong person/true');
select expect_text('its membership ended with no class left',
  (select status::text || '/' || credits_remaining from memberships where member_id = :M5), 'cancelled/0');
select expect_num('the class left through the ledger',
  (select coalesce(sum(delta), 0) from credit_ledger where member_id = :M5), 0);
select expect_num('taking back wrote an audit row',
  (select count(*) from audit_logs where action = 'challenge.reward_taken_back' and actor_user_id = :OWN), 1);
select expect_num('no "membership ended" email went', t_mail(:M5, 'membership_ended'), 0);
select expect_text('it reads as taken back', challenge_reward_state_run(t_part(:C1, :M5)), 'taken_back');
-- The sweep never gives a taken-back reward again, even once they finish.
update challenge_participants set completed_at = now(), progress = 1 where id = t_part(:C1, :M5);
select expect_num('the sweep does not give it again', (sweep_challenges() ->> 'rewards')::bigint, 0);
select expect_num('M5 still has no active reward', (select count(*) from memberships where member_id = :M5 and status = 'active'), 0);
select as_user(:OWN, format('select challenge_reward_give(%L, %L, ''Sorted out'')', :C1, :M5));
select expect_text('a manager can give it again by hand', challenge_reward_state_run(t_part(:C1, :M5)), 'given');
select expect_num('still one row for the participant', (select count(*) from challenge_rewards where participant_id = t_part(:C1, :M5)), 1);
select expect_num('and the reward email was not sent twice', t_mail(:M5, 'challenge_reward_given'), 1);

-- =============================================================================
-- 9. The staff page and the export.
-- =============================================================================
select expect_text('the page shows each finisher''s reward',
  (select string_agg(coalesce(p ->> 'reward_status', '-'), ',' order by p ->> 'name')
     from jsonb_array_elements(as_user(:OWN, format('select challenge_overview(%L)', :C1)) -> 'participants') p),
  'used,given,given');
select expect_text('the dates passed for the late challenge',
  (as_user(:OWN, format('select challenge_overview(%L)', :C4)) -> 'participants' -> 0 ->> 'reward_status'), null);
select as_user(:OWN, format('select challenge_reward_set(%L, ''free_class'', 1, %L, %L)', :C4, t_today() - 5, t_today()));
update challenges set reward_last_day = t_today() - 1, reward_first_day = t_today() - 5 where id = :C4;
select expect_text('a finisher whose dates passed reads as not given',
  (as_user(:OWN, format('select challenge_overview(%L)', :C4)) -> 'participants' -> 0 ->> 'reward_status'), 'not_given');
select expect_num('and the sweep gives nothing after the last day', (sweep_challenges() ->> 'rewards')::bigint, 0);

select expect_num('the export lists every finisher and every reward',
  jsonb_array_length(as_user(:OWN, format('select challenge_finishers(%L)', :C1)) -> 'rows'), 3);
select expect_text('an export row: name, email, classes, status, used on',
  (select (r ->> 'name') || '|' || (r ->> 'email') || '|' || (r ->> 'classes_counted') || '|' || (r ->> 'reward_status')
          || '|' || ((r ->> 'given_on') = t_today()::text) || '|' || ((r ->> 'used_on') is not null)
     from jsonb_array_elements(as_user(:OWN, format('select challenge_finishers(%L)', :C1)) -> 'rows') r
    where r ->> 'member_id' = :M1::text),
  'Mia One|d153-m1@example.com|1|used|true|true');
select expect_raises('front desk cannot export',
  format('select as_user(%L, $q$select challenge_finishers(%L)$q$)', :FD, :C1), 'PT403');
select expect_raises('another studio''s owner cannot export',
  format('select as_user(%L, $q$select challenge_finishers(%L)$q$)', :OWB, :C1), 'PT403');
select expect_num('the staff list counts rewards given',
  (select (c ->> 'rewards_given')::bigint from jsonb_array_elements(as_user(:OWN, format('select staff_challenges(%L)', :A))) c
    where c ->> 'id' = :C1::text), 3);

-- =============================================================================
-- 10. Security, jobs and money.
-- =============================================================================
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect%' and p.proname not in ('as_user', 't_today', 't_mail', 't_part')), 16);
select expect_num('no challenge function is open to anon',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and (p.proname like 'challenge%' or p.proname like '%challenge%')
      and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('the internal steps are closed to signed-in users',
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('challenge_reward_give_run', 'challenge_reward_sweep_run', 'challenge_reward_plan_run',
                        'challenge_reward_state_run', 'challenge_reward_line_run', 'sweep_challenges')
      and has_function_privilege('authenticated', p.oid, 'execute')), 0);
select expect_true('anon cannot read the rewards table', not has_table_privilege('anon', 'challenge_rewards', 'select'));
select expect_true('a signed-in user cannot write the rewards table',
  not has_table_privilege('authenticated', 'challenge_rewards', 'insert')
  and not has_table_privilege('authenticated', 'challenge_rewards', 'update')
  and not has_table_privilege('authenticated', 'challenge_rewards', 'delete'));
select expect_num('a member reads only their own reward row',
  (as_user('d1530000-0000-0000-0000-0000000000e1', 'select to_jsonb(count(*)) from challenge_rewards') #>> '{}')::bigint, 1);
select expect_num('a stranger reads none',
  (as_user(:STR, 'select to_jsonb(count(*)) from challenge_rewards') #>> '{}')::bigint, 0);
select expect_num('another studio''s owner reads none',
  (as_user(:OWB, 'select to_jsonb(count(*)) from challenge_rewards') #>> '{}')::bigint, 0);

select expect_num('no job was added', (select count(*) from cron.job), current_setting('t.jobs0')::bigint);
select expect_num('no job names the reward', (select count(*) from cron.job where command ilike '%challenge_reward%'), 0);

select expect_text('dashboard revenue is unchanged by the rewards',
  (dashboard_revenue(:A, current_date - 90, current_date + 1) ->> 'total_cents'), current_setting('t.rev0'));
select expect_text('memberships sold is unchanged',
  (dashboard_revenue(:A, current_date - 90, current_date + 1) -> 'counts' ->> 'memberships_sold'), current_setting('t.sold0'));
select expect_text('the sales count is unchanged',
  (sales_totals(:A, current_date - 90, current_date + 1) ->> 'count'), current_setting('t.scount0'));
select expect_text('the sales total is unchanged',
  (sales_totals(:A, current_date - 90, current_date + 1) ->> 'gross_cents'), current_setting('t.sgross0'));
select expect_num('no payment row at any point', (select count(*) from payments where studio_id = :A), current_setting('t.pay0')::bigint);

select expect_num('both reward templates exist',
  (select count(*) from notification_templates where key in ('challenge_reward_given', 'challenge_reward_given_push')), 2);
select expect_true('the reward email has no long dash and a blank line between paragraphs',
  (select position(chr(8212) in subject || text_body) = 0 and position(E'\n\n' in text_body) > 0
     from notification_templates where key = 'challenge_reward_given'));

\echo challenge_reward_test: all checks passed
