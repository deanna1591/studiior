-- =============================================================================
-- 459: Decision 153. A challenge can give its reward by itself: a free class.
-- creates: challenge_reward_words_run(integer), challenge_reward_line_run(uuid), challenge_reward_plan_run(uuid), challenge_reward_state_run(uuid), tg_challenge_reward_lock(), challenge_reward_set(uuid, text, integer, date, date), challenge_reward_give_run(uuid, uuid, text, boolean), challenge_reward_sweep_run(), challenge_reward_give(uuid, uuid, text), challenge_reward_take_back(uuid, uuid, text), challenge_finishers(uuid)
-- re-issues: sweep_challenges(), queue_challenge_completed(uuid), challenge_overview(uuid), staff_challenges(uuid), member_challenges(uuid), member_challenge_detail(uuid)
-- =============================================================================
-- Nothing here is reachable by anon: anon still reaches exactly sixteen
-- functions. No function outside Challenges is touched. No new job: the giving
-- runs inside sweep_challenges, in studiior-every-30-min. Every read of a
-- reward column is wrapped in coalesce, so a challenge with nothing set is
-- text-only and behaves exactly as before. Each re-issue is the newest
-- definition with only the lines marked "Decision 153" changed.
--
-- The reward is HELD until its first day and then given by the sweep, because a
-- membership is usable the moment it exists and book_class has no "not before"
-- date. Giving it is the Decision 61 complimentary grant: activate_purchase
-- with no payment, marked complimentary, ending on the last day.

-- ---- 1. The reward on the challenge ---------------------------------------------
alter table challenges
  add column reward_kind      text not null default 'text',
  add column reward_classes   integer not null default 1,
  add column reward_first_day date,
  add column reward_last_day  date,
  add column reward_plan_id   uuid references membership_plans(id) on delete set null,
  add constraint challenges_reward_kind_check check (reward_kind in ('text', 'free_class')),
  add constraint challenges_reward_classes_check check (reward_classes between 1 and 10),
  add constraint challenges_reward_days_check check (
    reward_kind <> 'free_class'
    or (reward_first_day is not null and reward_last_day is not null
        and reward_last_day >= reward_first_day));

-- One row per participant, written in the same step as the membership. A second
-- run finds the row and does nothing.
create table challenge_rewards (
  id               uuid primary key default gen_random_uuid(),
  studio_id        uuid not null references studios(id) on delete cascade,
  challenge_id     uuid not null references challenges(id) on delete cascade,
  participant_id   uuid not null references challenge_participants(id) on delete cascade,
  member_id        uuid not null references members(id) on delete cascade,
  membership_id    uuid references memberships(id) on delete set null,
  status           text not null default 'given' check (status in ('given', 'taken_back')),
  given_at         timestamptz not null default now(),
  given_by         uuid references profiles(id) on delete set null,
  give_reason      text,
  taken_back_at    timestamptz,
  taken_back_by    uuid references profiles(id) on delete set null,
  take_back_reason text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint challenge_rewards_participant unique (participant_id)
);
create index challenge_rewards_challenge_idx on challenge_rewards (challenge_id, status);
create index challenge_rewards_member_idx on challenge_rewards (member_id);
create trigger challenge_rewards_updated before update on challenge_rewards
  for each row execute function set_updated_at();

alter table challenge_rewards enable row level security;
create policy challenge_rewards_manager_read on challenge_rewards for select
  using (coalesce(studio_id in (select auth_manager_studios()), false));
create policy challenge_rewards_member_read on challenge_rewards for select
  using (coalesce(member_id in (select auth_member_ids()), false));
revoke all on challenge_rewards from public, anon, authenticated;
grant select on challenge_rewards to authenticated;
grant all on challenge_rewards to service_role;

-- ---- 2. Small helpers ------------------------------------------------------------
create function challenge_reward_words_run(p_classes integer)
returns text language sql immutable set search_path to 'public' as $function$
  select case when coalesce(p_classes, 1) = 1 then '1 free class'
              else coalesce(p_classes, 1)::text || ' free classes' end;
$function$;

-- The sentence the completed email carries for a free-class reward. Null for a
-- text-only challenge, and once the last day has passed, so the caller keeps
-- the wording it always had.
create function challenge_reward_line_run(p_challenge_id uuid)
returns text language plpgsql stable security definer set search_path to 'public' as $function$
declare c challenges%rowtype; v_today date; v_n int; v_it text;
begin
  select * into c from challenges where id = p_challenge_id;
  if not found or coalesce(c.reward_kind, 'text') <> 'free_class'
     or c.reward_first_day is null or c.reward_last_day is null then
    return null;
  end if;
  v_today := studio_today(c.studio_id);
  if v_today > c.reward_last_day then
    return null;
  end if;
  v_n := coalesce(c.reward_classes, 1);
  v_it := case when v_n = 1 then 'it' else 'them' end;
  return 'Your reward is ' || challenge_reward_words_run(v_n) || '. '
      || case when v_n = 1 then 'It' else 'They' end || ' will be in your account '
      || case when v_today >= c.reward_first_day then 'within the hour'
              else 'on ' || to_char(c.reward_first_day, 'FMDay FMDD FMMonth') end
      || ', and you can use ' || v_it || ' until '
      || to_char(c.reward_last_day, 'FMDay FMDD FMMonth') || '.';
end $function$;

-- The hidden plan the reward is given on: a class pack, no price, never on
-- sale. Made on first need and kept in step with the challenge, the way
-- Creator Collab keeps its tryout plan (Decision 134).
create function challenge_reward_plan_run(p_challenge_id uuid)
returns uuid language plpgsql security definer set search_path to 'public' as $function$
declare c challenges%rowtype; v_plan uuid; v_cur text;
begin
  select * into c from challenges where id = p_challenge_id for update;
  if not found then return null; end if;
  v_plan := c.reward_plan_id;

  if coalesce(c.reward_kind, 'text') <> 'free_class' then
    if v_plan is not null then
      update membership_plans set status = 'archived', updated_at = now()
       where id = v_plan and status <> 'archived';
    end if;
    return v_plan;
  end if;

  if v_plan is null or not exists (select 1 from membership_plans where id = v_plan) then
    select coalesce(currency, 'PHP') into v_cur from studios where id = c.studio_id;
    insert into membership_plans (studio_id, name, description, type, price_cents, currency, credits,
                                  validity_days, visibility, status, counts_for_conversion)
    values (c.studio_id, left(c.title || ' reward', 120),
            'Decision 153: the automatic challenge reward. Given by the challenge to members who complete it. Never sold.',
            'class_pack', 0, v_cur, coalesce(c.reward_classes, 1), null, 'hidden', 'active', false)
    returning id into v_plan;
    update challenges set reward_plan_id = v_plan where id = c.id;
  else
    update membership_plans
       set name = left(c.title || ' reward', 120), credits = coalesce(c.reward_classes, 1),
           status = 'active', updated_at = now()
     where id = v_plan
       and (name is distinct from left(c.title || ' reward', 120)
            or credits is distinct from coalesce(c.reward_classes, 1)
            or status <> 'active');
  end if;
  return v_plan;
end $function$;

-- One word for where a participant's reward stands. Null when there is nothing
-- to say (a text-only challenge, or a member who has not completed it).
--   waiting     completed, held until the first day
--   given       on the account, classes left, not past its last day
--   used        every class of it is booked or taken
--   expired     the last day passed with a class left
--   taken_back  a manager took it back
--   not_given   completed, but the dates passed before it could be given
create function challenge_reward_state_run(p_participant_id uuid)
returns text language plpgsql stable security definer set search_path to 'public' as $function$
declare p challenge_participants%rowtype; c challenges%rowtype; r challenge_rewards%rowtype;
        ms memberships%rowtype; v_today date;
begin
  if p_participant_id is null then return null; end if;
  select * into p from challenge_participants where id = p_participant_id;
  if not found then return null; end if;
  select * into c from challenges where id = p.challenge_id;
  v_today := studio_today(c.studio_id);

  select * into r from challenge_rewards where participant_id = p_participant_id;
  if found then
    if r.status = 'taken_back' then return 'taken_back'; end if;
    select * into ms from memberships where id = r.membership_id;
    if not found then return 'given'; end if;
    if coalesce(ms.credits_remaining, 0) <= 0 then return 'used'; end if;
    if ms.status in ('expired', 'cancelled')
       or (ms.expires_on is not null and ms.expires_on < v_today) then
      return 'expired';
    end if;
    return 'given';
  end if;

  if coalesce(c.reward_kind, 'text') <> 'free_class' or p.completed_at is null then
    return null;
  end if;
  if c.reward_last_day is not null and v_today > c.reward_last_day then
    return 'not_given';
  end if;
  return 'waiting';
end $function$;

-- The reward cannot be changed once somebody has it. In a trigger, so a direct
-- write to the table meets the same rule as challenge_reward_set.
create function tg_challenge_reward_lock()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
begin
  if (new.reward_kind is distinct from old.reward_kind
      or new.reward_classes is distinct from old.reward_classes
      or new.reward_first_day is distinct from old.reward_first_day
      or new.reward_last_day is distinct from old.reward_last_day)
     and exists (select 1 from challenge_rewards where challenge_id = new.id) then
    raise exception 'A reward has already been given for this challenge, so the automatic reward can no longer be changed.'
      using errcode = 'PT409';
  end if;
  return new;
end $function$;
create trigger challenges_reward_lock before update on challenges
  for each row execute function tg_challenge_reward_lock();

-- ---- 3. Setting it (manager-up) --------------------------------------------------
create function challenge_reward_set(p_challenge_id uuid, p_kind text, p_classes integer default 1,
                                     p_first_day date default null, p_last_day date default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare c challenges%rowtype; v_kind text; v_n int; v_today date; v_words text;
begin
  select * into c from challenges where id = p_challenge_id for update;
  if not found then raise exception 'no such challenge' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'setting a challenge reward is the owner''s or a manager''s to do' using errcode = 'PT403';
  end if;
  if c.audience <> 'member' or c.status = 'archived' then
    raise exception 'This challenge cannot carry an automatic reward.' using errcode = 'PT409';
  end if;
  v_kind := coalesce(nullif(btrim(coalesce(p_kind, '')), ''), 'text');
  if v_kind not in ('text', 'free_class') then
    raise exception 'The reward type is "Text only" or "Free class".' using errcode = 'PT400';
  end if;
  if exists (select 1 from challenge_rewards where challenge_id = c.id) then
    raise exception 'A reward has already been given for this challenge, so the automatic reward can no longer be changed.'
      using errcode = 'PT409';
  end if;

  if v_kind = 'text' then
    update challenges
       set reward_kind = 'text', reward_classes = 1, reward_first_day = null, reward_last_day = null,
           updated_at = now()
     where id = c.id;
    perform challenge_reward_plan_run(c.id);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (c.studio_id, auth.uid(), 'challenge.reward_set', 'challenges', c.id,
            jsonb_build_object('reward_kind', coalesce(c.reward_kind, 'text')),
            jsonb_build_object('reward_kind', 'text'));
    return jsonb_build_object('ok', true, 'message', 'Saved. The reward is text only.');
  end if;

  v_n := coalesce(p_classes, 1);
  if v_n < 1 or v_n > 10 then
    raise exception 'The reward can be 1 to 10 classes.' using errcode = 'PT400';
  end if;
  if p_first_day is null or p_last_day is null then
    raise exception 'Set the first and the last day the free class can be used.' using errcode = 'PT400';
  end if;
  if p_last_day < p_first_day then
    raise exception 'The last day has to be on or after the first day.' using errcode = 'PT400';
  end if;
  v_today := studio_today(c.studio_id);
  if p_last_day < v_today then
    raise exception 'The last day has already passed.' using errcode = 'PT400';
  end if;

  v_words := challenge_reward_words_run(v_n);
  update challenges
     set reward_kind = 'free_class', reward_classes = v_n,
         reward_first_day = p_first_day, reward_last_day = p_last_day,
         -- The reward text stays the studio's own. Only a blank one is filled,
         -- and one this function filled earlier is kept in step.
         reward_description = case
           when nullif(btrim(coalesce(reward_description, '')), '') is null
             or reward_description = challenge_reward_words_run(coalesce(c.reward_classes, 1))
           then v_words else reward_description end,
         updated_at = now()
   where id = c.id;
  perform challenge_reward_plan_run(c.id);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (c.studio_id, auth.uid(), 'challenge.reward_set', 'challenges', c.id,
          jsonb_build_object('reward_kind', coalesce(c.reward_kind, 'text'), 'reward_classes', c.reward_classes,
                             'reward_first_day', c.reward_first_day, 'reward_last_day', c.reward_last_day),
          jsonb_build_object('reward_kind', 'free_class', 'reward_classes', v_n,
                             'reward_first_day', p_first_day, 'reward_last_day', p_last_day));
  return jsonb_build_object('ok', true, 'message',
    'Saved. Members who complete this challenge get ' || v_words || ' on '
    || to_char(p_first_day, 'FMDay FMDD FMMonth YYYY') || ', to use until '
    || to_char(p_last_day, 'FMDay FMDD FMMonth YYYY') || '.');
end $function$;

-- ---- 4. Giving it ------------------------------------------------------------------
-- The one place a reward is given. Returns the membership, or null when there
-- is nothing to give (no automatic reward, already given, or past the last day).
-- p_manual is a manager giving it by hand: it may give again after a take back.
create function challenge_reward_give_run(p_participant_id uuid, p_actor uuid, p_reason text,
                                          p_manual boolean default false)
returns uuid language plpgsql security definer set search_path to 'public' as $function$
declare p challenge_participants%rowtype; c challenges%rowtype; r challenge_rewards%rowtype;
        v_tz text; v_today date; v_plan uuid; v_ms uuid; v_tok jsonb; v_first text;
        v_psub text; v_pbody text; k text; v_url text; v_dedupe text;
begin
  select * into p from challenge_participants where id = p_participant_id for update;
  if not found or p.member_id is null then return null; end if;
  select * into c from challenges where id = p.challenge_id;
  if coalesce(c.reward_kind, 'text') <> 'free_class' or c.reward_last_day is null then
    return null;
  end if;
  select * into r from challenge_rewards where participant_id = p_participant_id for update;
  if found and (r.status = 'given' or not coalesce(p_manual, false)) then
    return null;
  end if;
  select timezone into v_tz from studios where id = c.studio_id;
  v_today := studio_today(c.studio_id);
  if v_today > c.reward_last_day then return null; end if;

  v_plan := challenge_reward_plan_run(c.id);
  if v_plan is null then return null; end if;

  -- Decision 61's grant, by the same internal step: a membership and its
  -- credits with no payment row, then stamped complimentary with its end date.
  v_ms := activate_purchase(c.studio_id, p.member_id, v_plan, 0, null::char(3), null, null, false);
  update memberships
     set complimentary = true,
         complimentary_reason = left('Challenge reward: ' || c.title, 200),
         expires_on = c.reward_last_day
   where id = v_ms;
  insert into membership_events (studio_id, membership_id, type, to_status, actor_user_id, metadata)
  values (c.studio_id, v_ms, 'complimentary_granted', 'active', p_actor,
          jsonb_build_object('reason', 'Challenge reward: ' || c.title, 'ends_on', c.reward_last_day,
                             'challenge_id', c.id, 'by_hand', coalesce(p_manual, false)));

  insert into challenge_rewards (studio_id, challenge_id, participant_id, member_id, membership_id,
                                 status, given_at, given_by, give_reason)
  values (c.studio_id, c.id, p.id, p.member_id, v_ms, 'given', now(), p_actor,
          nullif(btrim(coalesce(p_reason, '')), ''))
  on conflict (participant_id) do update
     set membership_id = excluded.membership_id, status = 'given', given_at = now(),
         given_by = excluded.given_by, give_reason = excluded.give_reason,
         taken_back_at = null, taken_back_by = null, take_back_reason = null;

  -- Told once, by email and by push. Both wait for 8:00 am when it lands in the
  -- studio's quiet hours. The member's challenge email preference applies.
  v_dedupe := 'challenge_reward_given:' || p.id::text;
  v_url := member_portal_url(c.studio_id, '/book');
  v_tok := jsonb_build_object(
    'challenge_title', c.title,
    'reward_words', challenge_reward_words_run(coalesce(c.reward_classes, 1)),
    'last_day', to_char(c.reward_last_day, 'FMDay FMDD FMMonth'),
    'book_url', v_url);
  if coalesce((select np.challenge_email from notification_preferences np
                where np.member_id = p.member_id), true) then
    perform queue_notification(c.studio_id, p.member_id, 'challenge_reward_given', v_tok,
                               v_dedupe, quiet_hours_shift(now(), v_tz));
  end if;

  select coalesce(o.subject, t.subject), coalesce(nullif(o.body_text, ''), o.body, t.text_body)
    into v_psub, v_pbody
    from notification_templates t
    left join notification_templates_overrides o on o.studio_id = c.studio_id and o.key = t.key
   where t.key = 'challenge_reward_given_push';
  if coalesce(studio_template_enabled(c.studio_id, 'challenge_reward_given_push'), true)
     and nullif(btrim(coalesce(v_psub, '')), '') is not null then
    select coalesce(nullif(btrim(coalesce(m.preferred_name, '')), ''), m.first_name) into v_first
      from members m where m.id = p.member_id;
    v_tok := v_tok || jsonb_build_object('first_name', coalesce(v_first, ''),
               'studio_name', (select s.name from studios s where s.id = c.studio_id));
    v_pbody := coalesce(v_pbody, '');
    for k in select jsonb_object_keys(v_tok) loop
      v_psub := replace(v_psub, '{' || k || '}', v_tok ->> k);
      v_pbody := replace(v_pbody, '{' || k || '}', v_tok ->> k);
    end loop;
    -- The existing template-less push: its own title, message and link.
    perform push_enqueue_run(c.studio_id, null, 'broadcast', p.member_id, null,
              jsonb_build_object('title', btrim(v_psub), 'body', btrim(v_pbody), 'url', v_url),
              v_dedupe, push_quiet_shift(v_tz, now()));
  end if;

  return v_ms;
end $function$;

-- Called by sweep_challenges. From the first day to the last, every member who
-- has completed the challenge and has no reward row gets it. One member's
-- trouble never stops the rest, nor the sweep that called this.
create function challenge_reward_sweep_run()
returns integer language plpgsql security definer set search_path to 'public' as $function$
declare r record; v_n int := 0;
begin
  for r in
    select cp.id as pid
      from challenge_participants cp
      join challenges c on c.id = cp.challenge_id
      join studios s    on s.id = c.studio_id
      join members m    on m.id = cp.member_id
     where c.audience = 'member' and cp.audience = 'member'
       and c.status in ('active', 'ended')
       and coalesce(c.reward_kind, 'text') = 'free_class'
       and c.reward_first_day is not null and c.reward_last_day is not null
       and (now() at time zone s.timezone)::date between c.reward_first_day and c.reward_last_day
       and cp.completed_at is not null
       and m.deleted_at is null and m.merged_into is null
       and not exists (select 1 from challenge_rewards cr where cr.participant_id = cp.id)
     order by cp.completed_at, cp.id
  loop
    begin
      if challenge_reward_give_run(r.pid, null, null, false) is not null then
        v_n := v_n + 1;
      end if;
    exception when others then
      raise warning 'challenge_reward_sweep_run: participant % not given: %', r.pid, sqlerrm;
    end;
  end loop;
  return v_n;
end $function$;

-- ---- 5. By hand (manager-up), audited -------------------------------------------
create function challenge_reward_give(p_challenge_id uuid, p_member_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare c challenges%rowtype; p challenge_participants%rowtype; v_reason text; v_ms uuid; v_name text;
begin
  select * into c from challenges where id = p_challenge_id;
  if not found then raise exception 'no such challenge' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'giving a challenge reward is the owner''s or a manager''s to do' using errcode = 'PT403';
  end if;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null then
    raise exception 'A reason is needed.' using errcode = 'PT400';
  end if;
  if coalesce(c.reward_kind, 'text') <> 'free_class' then
    raise exception 'This challenge has no automatic reward to give.' using errcode = 'PT409';
  end if;
  select * into p from challenge_participants
   where challenge_id = c.id and member_id = p_member_id;
  if not found then
    raise exception 'They have not joined this challenge.' using errcode = 'PT404';
  end if;
  if studio_today(c.studio_id) > c.reward_last_day then
    raise exception 'The last day to use this reward has passed.' using errcode = 'PT409';
  end if;
  if exists (select 1 from challenge_rewards where participant_id = p.id and status = 'given') then
    raise exception 'They already have this reward.' using errcode = 'PT409';
  end if;

  v_ms := challenge_reward_give_run(p.id, auth.uid(), v_reason, true);
  if v_ms is null then
    raise exception 'The reward could not be given.' using errcode = 'PT409';
  end if;
  select first_name || ' ' || coalesce(last_name, '') into v_name from members where id = p_member_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(), 'challenge.reward_given', 'challenge_rewards',
          (select id from challenge_rewards where participant_id = p.id),
          jsonb_build_object('challenge_id', c.id, 'member_id', p_member_id, 'membership_id', v_ms,
                             'reason', v_reason, 'completed', p.completed_at is not null));
  return jsonb_build_object('ok', true, 'membership_id', v_ms, 'message',
    'Given to ' || btrim(v_name) || '. It can be used from today until '
    || to_char(c.reward_last_day, 'FMDD Mon YYYY') || '.');
end $function$;

create function challenge_reward_take_back(p_challenge_id uuid, p_member_id uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare c challenges%rowtype; r challenge_rewards%rowtype; ms memberships%rowtype;
        v_reason text; v_bal int; v_take int := 0; v_name text;
begin
  select * into c from challenges where id = p_challenge_id;
  if not found then raise exception 'no such challenge' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'taking back a challenge reward is the owner''s or a manager''s to do' using errcode = 'PT403';
  end if;
  v_reason := nullif(btrim(coalesce(p_reason, '')), '');
  if v_reason is null then
    raise exception 'A reason is needed.' using errcode = 'PT400';
  end if;
  select * into r from challenge_rewards
   where challenge_id = c.id and member_id = p_member_id for update;
  if not found or r.status <> 'given' then
    raise exception 'They do not have this reward.' using errcode = 'PT409';
  end if;
  if exists (select 1 from bookings b
              where b.membership_id = r.membership_id
                and b.status not in ('cancelled')) then
    raise exception 'A class has already been booked with this reward, so it cannot be taken back.'
      using errcode = 'PT409';
  end if;

  select * into ms from memberships where id = r.membership_id for update;
  if found and ms.status <> 'cancelled' then
    -- As end_membership does: the unused classes leave by a reversing ledger
    -- row, then the membership ends. No "membership ended" email is sent.
    if coalesce(ms.credits_remaining, 0) > 0 then
      select coalesce(sum(delta), 0) into v_bal
        from credit_ledger where studio_id = ms.studio_id and member_id = ms.member_id;
      v_take := least(ms.credits_remaining, greatest(v_bal, 0));
      if v_take > 0 then
        insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                   balance_after, actor_user_id)
        values (ms.studio_id, ms.member_id, ms.id, -v_take, 'manual', v_bal - v_take, auth.uid());
      end if;
      update memberships set credits_remaining = coalesce(credits_remaining, 0) - v_take
       where id = ms.id;
    end if;
    update memberships
       set status = 'cancelled', cancelled_at = now(),
           cancellation_reason = left('Challenge reward taken back: ' || v_reason, 300),
           updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status,
                                   actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'cancelled', ms.status, 'cancelled', auth.uid(),
            jsonb_build_object('reason', 'Challenge reward taken back: ' || v_reason,
                               'credits_forfeited', v_take, 'challenge_id', c.id));
  end if;

  update challenge_rewards
     set status = 'taken_back', taken_back_at = now(), taken_back_by = auth.uid(),
         take_back_reason = v_reason
   where id = r.id;
  select first_name || ' ' || coalesce(last_name, '') into v_name from members where id = p_member_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (c.studio_id, auth.uid(), 'challenge.reward_taken_back', 'challenge_rewards', r.id,
          jsonb_build_object('status', 'given', 'membership_id', r.membership_id),
          jsonb_build_object('status', 'taken_back', 'challenge_id', c.id, 'member_id', p_member_id,
                             'reason', v_reason));
  return jsonb_build_object('ok', true, 'message', 'Taken back from ' || btrim(v_name) || '.');
end $function$;

-- ---- 6. The finishers list, for the export (manager-up) ---------------------------
create function challenge_finishers(p_challenge_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare c challenges%rowtype; v_tz text;
begin
  select * into c from challenges where id = p_challenge_id;
  if not found then raise exception 'no such challenge' using errcode = 'PT404'; end if;
  if not (coalesce(is_manager_up(c.studio_id), false) or is_service_context()) then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = c.studio_id;
  return jsonb_build_object(
    'title', c.title,
    'reward_kind', coalesce(c.reward_kind, 'text'),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'member_id', p.member_id,
        'name', btrim(m.first_name || ' ' || coalesce(m.last_name, '')),
        'email', m.email,
        'completed_on', (p.completed_at at time zone v_tz)::date,
        'classes_counted', p.progress,
        'reward_status', challenge_reward_state_run(p.id),
        'given_on', (cr.given_at at time zone v_tz)::date,
        'used_on', (select max((o.starts_at at time zone v_tz)::date)
                      from bookings b join class_occurrences o on o.id = b.occurrence_id
                     where b.membership_id = cr.membership_id
                       and b.status in ('booked', 'attended', 'no_show', 'late_cancelled')))
        order by p.completed_at nulls last, p.id)
        from challenge_participants p
        join members m on m.id = p.member_id
        left join challenge_rewards cr on cr.participant_id = p.id
       where p.challenge_id = c.id
         and (p.completed_at is not null or cr.id is not null)), '[]'::jsonb));
end $function$;

-- ---- 7. Re-issues, each the newest definition with the marked lines only ---------
CREATE OR REPLACE FUNCTION public.sweep_challenges()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_opened int := 0; v_ended int := 0; v_ending int := 0; r record;
        v_rewards int := 0;  -- Decision 153
begin
  if not is_service_context() then
    raise exception 'the challenge sweep is a background job' using errcode = 'PT403';
  end if;

  update challenges c set status = 'active', updated_at = now()
    from studios s
   where s.id = c.studio_id and c.audience = 'member' and c.status = 'scheduled'
     and c.starts_on <= (now() at time zone s.timezone)::date;
  get diagnostics v_opened = row_count;

  update challenges c set status = 'ended', updated_at = now()
    from studios s
   where s.id = c.studio_id and c.audience = 'member' and c.status = 'active'
     and c.ends_on < (now() at time zone s.timezone)::date;
  get diagnostics v_ended = row_count;

  for r in
    select cp.id as pid
      from challenge_participants cp
      join challenges c on c.id = cp.challenge_id
      join studios s   on s.id = c.studio_id
     where c.status = 'active' and cp.completed_at is null and cp.audience = 'member'
       and (c.ends_on - (now() at time zone s.timezone)::date) between 1 and 3
  loop
    v_ending := v_ending + queue_challenge_ending_soon(r.pid);
  end loop;

  -- Decision 153: from its first day, a free-class reward is given to every
  -- member who has completed the challenge and does not have it yet.
  v_rewards := challenge_reward_sweep_run();

  insert into job_runs (job_key, run_for, status, finished_at)
  values ('challenges', current_date, 'done', now())
  on conflict (job_key, run_for) do update
     set attempts = job_runs.attempts + 1, started_at = now(),
         status = 'done', finished_at = now();

  return jsonb_build_object('opened', v_opened, 'ended', v_ended, 'ending_soon', v_ending,
                            'rewards', v_rewards);  -- Decision 153
end $function$;

CREATE OR REPLACE FUNCTION public.queue_challenge_completed(p_participant_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p challenge_participants%rowtype; c challenges%rowtype;
begin
  select * into p from challenge_participants where id = p_participant_id;
  select * into c from challenges where id = p.challenge_id;
  if p.member_id is null then return 0; end if;
  return case when queue_notification(p.studio_id, p.member_id, 'challenge_completed',
      jsonb_build_object(
        'challenge_title', c.title,
        -- Decision 153: a free-class reward says what it is and when it lands.
        'reward_line', coalesce(challenge_reward_line_run(c.id),
                                nullif(c.reward_description, ''),
                                'The studio will be in touch about your reward.')),
      'challenge_completed:' || p_participant_id) is not null then 1 else 0 end;
end $function$;

CREATE OR REPLACE FUNCTION public.challenge_overview(p_challenge_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c challenges%rowtype;
begin
  select * into c from challenges where id = p_challenge_id;
  if c.id is null then raise exception 'no such challenge' using errcode = 'PT404'; end if;
  if not (coalesce(is_manager_up(c.studio_id), false) or is_service_context()) then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  return jsonb_build_object(
    'id', c.id, 'title', c.title, 'description', c.description, 'type', c.type,
    'goal_value', c.goal_value, 'status', c.status, 'starts_on', c.starts_on,
    'ends_on', c.ends_on, 'join_deadline', c.join_deadline,
    'leaderboard_enabled', c.leaderboard_enabled, 'reward_description', c.reward_description,
    'cover_image_url', c.cover_image_url,
    'cover_focus_x', c.cover_image_focus_x, 'cover_focus_y', c.cover_image_focus_y,
    'class_type_ids', c.class_type_ids,
    -- Decision 153: the automatic reward, and whether it can still be changed.
    'reward_kind', coalesce(c.reward_kind, 'text'),
    'reward_classes', coalesce(c.reward_classes, 1),
    'reward_first_day', c.reward_first_day, 'reward_last_day', c.reward_last_day,
    'reward_locked', exists (select 1 from challenge_rewards cr where cr.challenge_id = c.id),
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
        'member_id', p.member_id,
        'name', m.first_name || ' ' || left(coalesce(m.last_name, ''), 1),
        'progress', p.progress, 'goal', p.goal_value,
        'completed_at', p.completed_at, 'rank', p.rank, 'joined_at', p.joined_at,
        -- Decision 153
        'reward_status', challenge_reward_state_run(p.id),
        'reward_given_at', (select cr.given_at from challenge_rewards cr where cr.participant_id = p.id))
        order by p.rank nulls last, p.joined_at)
        from challenge_participants p
        join members m on m.id = p.member_id
       where p.challenge_id = c.id), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION public.staff_challenges(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'not yours to read' using errcode = 'PT403';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', c.id, 'title', c.title, 'type', c.type, 'goal_value', c.goal_value,
      'status', c.status, 'starts_on', c.starts_on, 'ends_on', c.ends_on,
      'join_deadline', c.join_deadline, 'leaderboard_enabled', c.leaderboard_enabled,
      'class_type_ids', c.class_type_ids, 'reward_description', c.reward_description,
      -- Decision 153
      'reward_kind', coalesce(c.reward_kind, 'text'),
      'rewards_given', (select count(*) from challenge_rewards cr
                         where cr.challenge_id = c.id and cr.status = 'given'),
      'joined_count', (select count(*) from challenge_participants p where p.challenge_id = c.id),
      'completed_count', (select count(*) from challenge_participants p
                           where p.challenge_id = c.id and p.completed_at is not null))
      order by c.created_at desc)
      from challenges c
     where c.studio_id = p_studio_id and c.audience = 'member'), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.member_challenges(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; v_tz text; v_today date;
begin
  select id into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member is null and not is_service_context() then
    raise exception 'no membership at this studio' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', c.id, 'title', c.title, 'type', c.type, 'goal_value', c.goal_value,
      'status', c.status, 'starts_on', c.starts_on, 'ends_on', c.ends_on,
      'join_deadline', c.join_deadline, 'reward_description', c.reward_description,
      'cover_image_url', c.cover_image_url,
      'cover_focus_x', c.cover_image_focus_x, 'cover_focus_y', c.cover_image_focus_y,
      -- Decision 153: the reward and where it stands for this member.
      'reward', case when coalesce(c.reward_kind, 'text') = 'free_class' then jsonb_build_object(
        'kind', 'free_class', 'classes', coalesce(c.reward_classes, 1),
        'first_day', c.reward_first_day, 'last_day', c.reward_last_day,
        'state', challenge_reward_state_run(p.id)) end,
      'joined', p.id is not null,
      'progress', coalesce(p.progress, 0),
      'completed', p.completed_at is not null,
      'can_join', p.id is null and c.status in ('scheduled','active') and v_today <= c.join_deadline)
      order by (p.id is not null) desc, c.starts_on)
      from challenges c
      left join challenge_participants p
        on p.challenge_id = c.id and p.member_id = v_member
     where c.studio_id = p_studio_id and c.audience = 'member'
       and c.status in ('scheduled','active','ended')), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.member_challenge_detail(p_challenge_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c challenges%rowtype; v_member uuid; p challenge_participants%rowtype; v_today date;
begin
  select * into c from challenges where id = p_challenge_id;
  if c.id is null or c.audience <> 'member'
     or c.status not in ('scheduled','active','ended') then
    raise exception 'no such challenge' using errcode = 'PT404';
  end if;
  select id into v_member from members where studio_id = c.studio_id and user_id = auth.uid();
  if v_member is null and not is_service_context() then
    raise exception 'no membership at this studio' using errcode = 'PT403';
  end if;
  select * into p from challenge_participants
   where challenge_id = c.id and member_id = v_member;
  v_today := studio_today(c.studio_id);

  return jsonb_build_object(
    'id', c.id, 'title', c.title, 'description', c.description, 'type', c.type,
    'goal_value', c.goal_value, 'status', c.status, 'starts_on', c.starts_on,
    'ends_on', c.ends_on, 'join_deadline', c.join_deadline,
    'reward_description', c.reward_description, 'leaderboard_enabled', c.leaderboard_enabled,
    'cover_image_url', c.cover_image_url,
    'cover_focus_x', c.cover_image_focus_x, 'cover_focus_y', c.cover_image_focus_y,
    -- Decision 153: the reward and where it stands for this member.
    'reward', case when coalesce(c.reward_kind, 'text') = 'free_class' then jsonb_build_object(
      'kind', 'free_class', 'classes', coalesce(c.reward_classes, 1),
      'first_day', c.reward_first_day, 'last_day', c.reward_last_day,
      'state', challenge_reward_state_run(p.id)) end,
    'joined', p.id is not null,
    'progress', coalesce(p.progress, 0),
    'completed_at', p.completed_at,
    'can_join', p.id is null and c.status in ('scheduled','active') and v_today <= c.join_deadline,
    -- The trail: what counted, with the instructor, and what did NOT count and
    -- why. A member who cancelled late on a challenge class will look for it
    -- here, and finding it — marked, with the reason — is the difference
    -- between trusting the number and arguing with it.
    'history', coalesce((
      select jsonb_agg(jsonb_build_object(
        'occurred_at', at, 'class_name', class_name, 'instructor', instructor,
        'counted', counted, 'reason', reason) order by at desc)
      from (
        select o.starts_at as at, o.name as class_name, i.display_name as instructor,
               true as counted, null::text as reason
          from challenge_progress_events e
          join class_occurrences o on o.id = e.occurrence_id
          left join instructors i on i.id = o.instructor_id
         where e.challenge_id = c.id and e.member_id = v_member
        union all
        select o.starts_at, o.name, i.display_name, false,
               case b.status when 'late_cancelled' then 'You cancelled late'
                             else 'You didn''t show' end
          from bookings b
          join class_occurrences o on o.id = b.occurrence_id
          left join instructors i on i.id = o.instructor_id
         where b.member_id = v_member
           and b.status in ('late_cancelled', 'no_show')
           and challenge_qualifies(c.id, o.id)
      ) trail), '[]'::jsonb),
    'leaderboard', case when c.leaderboard_enabled then coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', m.first_name || ' ' || left(coalesce(m.last_name, ''), 1),
        'progress', lp.progress, 'rank', lp.rank,
        'is_me', lp.member_id = v_member)
        order by lp.rank nulls last, lp.joined_at)
        from challenge_participants lp
        join members m on m.id = lp.member_id
       where lp.challenge_id = c.id), '[]'::jsonb)
      else null end);
end $function$;

-- ---- 8. Emails ---------------------------------------------------------------------
-- "Your reward is in your account": the studio-neutral wording, then Reform's.
insert into notification_templates (key, subject, text_body, html_body, note) values
('challenge_reward_given', '{first_name}, your free class is here',
'Hi {first_name},

You finished {challenge_title}, and your reward is now in your account: {reward_words}.

You can book with it from today, and it is good until {last_day}. Pick any class on the schedule to use it.

Book my class: {book_url}

{studio_name}',
'<p>Hi {first_name},</p>
<p>You finished <strong>{challenge_title}</strong>, and your reward is now in your account: {reward_words}.</p>
<p>You can book with it from today, and it is good until {last_day}. Pick any class on the schedule to use it.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book my class</a></td></tr></table>
<p>{studio_name}</p>',
'Decision 153. Once, when a challenge''s free-class reward lands on the member''s account. Held to 8:00 am when it lands overnight.')
on conflict (key) do nothing;

insert into notification_templates (key, subject, text_body, html_body, note) values
('challenge_reward_given_push', 'Your free class is here',
'You finished {challenge_title}. Use it by {last_day}.',
'You finished {challenge_title}. Use it by {last_day}.',
'Decision 153. The push sent with the reward email. The subject is the push title, the body is the push message.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, 'challenge_reward_given', '{first_name}, your free class is here',
'Hi {first_name},

You finished {challenge_title}, and your reward is now in your account: {reward_words}.

You can book with it from today, and it is good until {last_day}. Pick any class on the schedule to use it.

[Book my class]({book_url}){button}

See you at the reformer!🎀

RPC Studio',
'Hi {first_name},

You finished {challenge_title}, and your reward is now in your account: {reward_words}.

You can book with it from today, and it is good until {last_day}. Pick any class on the schedule to use it.

Book my class: {book_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>You finished <strong>{challenge_title}</strong>, and your reward is now in your account: {reward_words}.</p>
<p>You can book with it from today, and it is good until {last_day}. Pick any class on the schedule to use it.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book my class</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- Reform's own "completed" email. Only where Reform has not written one.
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, 'challenge_completed', '{first_name}, you finished {challenge_title}',
'Hi {first_name},

You did it! You finished {challenge_title}, and we are so proud of you.

{reward_line}

See you at the reformer!🎀

RPC Studio',
'Hi {first_name},

You did it! You finished {challenge_title}, and we are so proud of you.

{reward_line}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>You did it! You finished <strong>{challenge_title}</strong>, and we are so proud of you.</p>
<p>{reward_line}</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 9. Who may call what ------------------------------------------------------------
-- By OID, never by a typed signature. Everything new is closed to public, anon
-- and authenticated first; then the four staff calls are opened to signed-in
-- users (each is manager-up inside). The six re-issues get their grants
-- re-applied exactly as they stood.
do $$
declare r record; n int := 0;
begin
  for r in
    select p.oid, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and p.proname in ('challenge_reward_words_run', 'challenge_reward_line_run', 'challenge_reward_plan_run',
                         'challenge_reward_state_run', 'tg_challenge_reward_lock', 'challenge_reward_set',
                         'challenge_reward_give_run', 'challenge_reward_sweep_run', 'challenge_reward_give',
                         'challenge_reward_take_back', 'challenge_finishers',
                         'sweep_challenges', 'queue_challenge_completed', 'challenge_overview',
                         'staff_challenges', 'member_challenges', 'member_challenge_detail')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.oid::regprocedure);
    execute format('grant execute on function %s to service_role', r.oid::regprocedure);
    if r.proname in ('challenge_reward_set', 'challenge_reward_give', 'challenge_reward_take_back',
                     'challenge_finishers', 'challenge_overview', 'staff_challenges',
                     'member_challenges', 'member_challenge_detail') then
      execute format('grant execute on function %s to authenticated', r.oid::regprocedure);
    end if;
    n := n + 1;
  end loop;
  if n <> 17 then
    raise exception 'Decision 153: expected 17 functions to set grants on, matched %', n;
  end if;

  -- Nothing here is open to anon, and nothing internal is open to a signed-in user.
  if exists (
    select 1 from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and (p.proname like 'challenge_reward%' or p.proname in ('challenge_finishers', 'tg_challenge_reward_lock',
            'sweep_challenges', 'queue_challenge_completed', 'challenge_overview', 'staff_challenges',
            'member_challenges', 'member_challenge_detail'))
       and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'Decision 153: a challenge function is open to anon';
  end if;
  if exists (
    select 1 from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and p.proname in ('challenge_reward_words_run', 'challenge_reward_line_run', 'challenge_reward_plan_run',
                         'challenge_reward_state_run', 'tg_challenge_reward_lock', 'challenge_reward_give_run',
                         'challenge_reward_sweep_run', 'sweep_challenges', 'queue_challenge_completed')
       and has_function_privilege('authenticated', p.oid, 'execute')) then
    raise exception 'Decision 153: an internal challenge function is open to signed-in users';
  end if;
  if (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
       where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')) <> 16 then
    raise exception 'Decision 153: anon must reach exactly sixteen functions';
  end if;
  if has_table_privilege('anon', 'challenge_rewards', 'select')
     or has_table_privilege('authenticated', 'challenge_rewards', 'insert')
     or has_table_privilege('authenticated', 'challenge_rewards', 'update')
     or has_table_privilege('authenticated', 'challenge_rewards', 'delete') then
    raise exception 'Decision 153: challenge_rewards is open further than a signed-in read';
  end if;
  if (select count(*) from notification_templates
       where key in ('challenge_reward_given', 'challenge_reward_given_push')) <> 2 then
    raise exception 'Decision 153: the reward templates are missing';
  end if;
end $$;
