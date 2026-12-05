-- creates: creator_round_of_run(uuid), creator_next_open_round_run(uuid, date), creator_prize_plan_run(uuid), creator_not_selected_line_run(uuid), creator_prize_run(uuid, timestamptz), tg_creator_visit_reel(), creator_score(uuid, date, integer, text), creator_leaderboard(uuid, date), creator_confirm_winners(uuid, date, uuid[]), creator_withdraw_prize(uuid, text), creator_submit_visit_reel(uuid, text)
-- re-issues: book_class(uuid, uuid, booking_source, text, payment_source, uuid), creator_campaign_save(uuid, uuid, jsonb), creator_set_decision(uuid[], text, date), creator_progress_run(uuid, timestamptz), creator_submit_post(uuid, text, text, text), creator_submit_insights(uuid, text[], integer, integer, integer, integer, integer), sweep_creator_reminders(timestamptz), push_templates(), creator_applicant_rows(uuid), creator_campaign_overview(uuid)
--
-- Step 32, Decision 134 (c): scoring, winners, the prize, the per-visit Reel,
-- and staying in the running.
--   * creator_scores (one 1 to 5 score and a private note per creator per
--     round, manager-up only) and creator_visit_reels (one Reel per attended
--     prize-plan visit, due posting_days later). creator_rounds.closed_at /
--     closed_by; the carry-over as a round override on the applicant;
--     creator_campaigns.prize_plan_id; the prize's withdrawal on the applicant.
--   * creator_score, creator_leaderboard, creator_confirm_winners and
--     creator_withdraw_prize (manager-up, each guards itself);
--     creator_submit_visit_reel (the creator's own, exists() guard).
--   * The prize plan, made at campaign save like the tryout (restrictions
--     creator_campaign_id + prize true) and for every campaign here; book_class
--     books ordinary classes with it and never a creator session.
--   * creator_set_decision refuses winner (only Confirm winners sets it).
--   * creator_progress_run: the round follows the carry-over, the five winner
--     statuses, the prize and the visits. The two submits name the round's
--     month. The reminder sweep gains the per-visit Reel.
--   * Three templates with Reform's overrides and push twins.
--     notification_wanted needs no change: creator_* already pass for
--     creator-only members.
--   * member_is_creator_only is unchanged: the prize plan carries
--     creator_campaign_id, so a winner stays out of member counts.
-- No new anon function. Every function re-issued below is byte-faithful to its
-- newest definition (pg_get_functiondef of the replayed schema) with asserted
-- edits only.

-- =============================================================================
-- 1. Tables and columns
-- =============================================================================
alter table creator_campaigns add column if not exists prize_plan_id uuid references membership_plans(id);
comment on column creator_campaigns.prize_plan_id is
  'Decision 134 (c): the hidden ₱0 prize plan (restrictions creator_campaign_id + prize true), made at campaign save like the tryout.';

alter table creator_rounds add column if not exists closed_at timestamptz;
alter table creator_rounds add column if not exists closed_by uuid;
comment on column creator_rounds.closed_at is
  'Decision 134 (c): set by creator_confirm_winners. A closed round is never reopened.';

alter table creator_applicants add column if not exists round_override date;
alter table creator_applicants add column if not exists round_override_from date;
alter table creator_applicants add column if not exists prize_membership_id uuid references memberships(id);
alter table creator_applicants add column if not exists prize_withdrawn_at timestamptz;
alter table creator_applicants add column if not exists prize_withdrawn_by uuid;
alter table creator_applicants add column if not exists prize_withdrawn_note text;
alter table creator_applicants drop constraint if exists creator_applicants_round_override_first;
alter table creator_applicants add constraint creator_applicants_round_override_first
  check (round_override is null or extract(day from round_override) = 1);
create index if not exists creator_applicants_prize_membership on creator_applicants (prize_membership_id)
  where prize_membership_id is not null;
comment on column creator_applicants.round_override is
  'Decision 134 (c): the round a creator was carried over into on Confirm winners (never stored as not_selected). Null = the month of their attended creator session.';

create table creator_scores (
  id           uuid primary key default gen_random_uuid(),
  studio_id    uuid not null references studios(id),
  campaign_id  uuid not null references creator_campaigns(id) on delete cascade,
  applicant_id uuid not null references creator_applicants(id) on delete cascade,
  round        date not null check (extract(day from round) = 1),
  score        int  not null check (score between 1 and 5),
  note         text check (note is null or char_length(note) <= 2000),
  scored_by    uuid,
  scored_at    timestamptz not null default now(),
  unique (applicant_id, round)
);
create index creator_scores_campaign on creator_scores (campaign_id, round);
comment on table creator_scores is
  'Decision 134 (c): one score from 1 to 5 and a private note per creator per round, by the owner or a manager. Never shown to creators.';

create table creator_visit_reels (
  id            uuid primary key default gen_random_uuid(),
  studio_id     uuid not null references studios(id),
  campaign_id   uuid not null references creator_campaigns(id) on delete cascade,
  applicant_id  uuid not null references creator_applicants(id) on delete cascade,
  membership_id uuid not null references memberships(id),
  booking_id    uuid not null unique references bookings(id) on delete cascade,
  class_day     date not null,
  class_name    text,
  due_on        date not null,
  reel_url      text,
  submitted_at  timestamptz,
  updated_at    timestamptz not null default now(),
  created_at    timestamptz not null default now()
);
create index creator_visit_reels_applicant on creator_visit_reels (applicant_id);
comment on table creator_visit_reels is
  'Decision 134 (c): one Reel per attended prize-plan visit, due posting_days after the class day (end of day, studio time).';

alter table creator_scores      enable row level security;
alter table creator_visit_reels enable row level security;
revoke all on creator_scores, creator_visit_reels from public, anon, authenticated;
grant select on creator_scores, creator_visit_reels to authenticated;
grant all on creator_scores, creator_visit_reels to service_role;
create policy creator_scores_manager_read on creator_scores for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
create policy creator_visit_reels_own_read on creator_visit_reels for select to authenticated
  using (creator_applicant_is_mine(applicant_id));
create policy creator_visit_reels_staff_read on creator_visit_reels for select to authenticated
  using (coalesce(is_desk_up(studio_id), false));

-- =============================================================================
-- 2. Internals
-- =============================================================================

-- The round a creator is in: a winner's round; else the carried-over round;
-- else the month of their attended creator session. An undecided creator is
-- never left in a closed round: it rolls forward to the next open one.
create or replace function creator_round_of_run(p_applicant_id uuid)
returns date language plpgsql stable security definer set search_path = public as $$
declare a creator_applicants%rowtype; v_att timestamptz; v_tz text; v_round date; v_guard int := 0;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then return null; end if;
  if a.decision = 'winner' then return a.decision_round; end if;
  if a.round_override is not null then
    v_round := a.round_override;
  else
    if a.member_id is null then return null; end if;
    select max(o.starts_at) into v_att
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
     where b.member_id = a.member_id and b.status = 'attended';
    if v_att is null then return null; end if;
    select timezone into v_tz from studios where id = a.studio_id;
    v_round := date_trunc('month', v_att at time zone v_tz)::date;
  end if;
  if a.decision is null then
    while v_guard < 120 and exists (select 1 from creator_rounds r
                                     where r.campaign_id = a.campaign_id and r.month = v_round
                                       and r.closed_at is not null) loop
      v_round := (v_round + interval '1 month')::date;
      v_guard := v_guard + 1;
    end loop;
  end if;
  return v_round;
end $$;

-- The first round after p_round that is not closed.
create or replace function creator_next_open_round_run(p_campaign_id uuid, p_round date)
returns date language plpgsql stable security definer set search_path = public as $$
declare v date := (date_trunc('month', p_round::timestamp) + interval '1 month')::date; n int := 0;
begin
  while n < 120 and exists (select 1 from creator_rounds r where r.campaign_id = p_campaign_id
                              and r.month = v and r.closed_at is not null) loop
    v := (v + interval '1 month')::date; n := n + 1;
  end loop;
  return v;
end $$;

-- The prize plan: made once per campaign, kept in step with prize_classes.
-- A change applies to later grants only (a granted prize keeps its credits).
create or replace function creator_prize_plan_run(p_campaign_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare c creator_campaigns%rowtype; v_plan uuid; v_cur char(3);
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then return null; end if;
  if c.prize_plan_id is null then
    select coalesce(currency, 'PHP') into v_cur from studios where id = c.studio_id;
    insert into membership_plans (studio_id, name, description, type, price_cents, currency, credits,
                                  validity_days, visibility, status, restrictions, counts_for_conversion)
    values (c.studio_id, left(c.name || ' prize', 120),
            'Decision 134 (c): the Creator Collab prize. Granted on Confirm winners; books ordinary classes, never a creator session.',
            'class_pack', 0, v_cur, coalesce(c.prize_classes, 10), null, 'hidden', 'active',
            jsonb_build_object('creator_campaign_id', c.id, 'prize', true), false)
    returning id into v_plan;
    update creator_campaigns set prize_plan_id = v_plan where id = c.id;
  else
    v_plan := c.prize_plan_id;
    update membership_plans
       set name = left(c.name || ' prize', 120), credits = coalesce(c.prize_classes, 10),
           restrictions = coalesce(restrictions, '{}'::jsonb) || jsonb_build_object('creator_campaign_id', c.id, 'prize', true),
           updated_at = now()
     where id = v_plan
       and (name is distinct from left(c.name || ' prize', 120) or credits is distinct from coalesce(c.prize_classes, 10)
            or coalesce(restrictions ->> 'prize', '') <> 'true');
  end if;
  return v_plan;
end $$;

-- The thank-you line from the campaign's not-selected promo code: the code and
-- what it gives. Null when there is none.
create or replace function creator_not_selected_line_run(p_campaign_id uuid)
returns text language sql stable security definer set search_path = public as $$
  select 'As a thank you, here''s a code for you: ' || pc.code || ', for '
         || case when pc.discount_type ilike 'percent%' then pc.discount_value || '% off'
                 else fmt_money(pc.discount_value, s.currency) || ' off' end || '.'
    from creator_campaigns c
    join promo_codes pc on pc.id = c.not_selected_promo_id and pc.studio_id = c.studio_id
    join studios s on s.id = c.studio_id
   where c.id = p_campaign_id;
$$;

-- A winner's prize and visits, and the winner status. Used up = 0 credits and
-- no class booked ahead, or ended or expired. prize_ended once used up and
-- every visit's Reel is in or past its due day, or once the prize is withdrawn.
create or replace function creator_prize_run(p_applicant_id uuid, p_now timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  a creator_applicants%rowtype; v_tz text; v_today date; ms memberships%rowtype;
  v_ahead boolean := false; v_used boolean := false;
  v_open int; v_over int; v_n int; v_visits jsonb; v_status text;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found or a.decision is distinct from 'winner' then return null; end if;
  select timezone into v_tz from studios where id = a.studio_id;
  v_today := (p_now at time zone v_tz)::date;
  if a.prize_membership_id is not null then
    select * into ms from memberships where id = a.prize_membership_id;
    select exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                    where b.membership_id = ms.id and b.status in ('booked', 'pending_payment', 'waitlisted')
                      and o.starts_at > p_now - interval '1 day') into v_ahead;
    v_used := ms.status in ('cancelled', 'expired')
              or (ms.expires_on is not null and ms.expires_on < v_today)
              or (coalesce(ms.credits_remaining, 0) <= 0 and not v_ahead);
  end if;
  select count(*) filter (where v.reel_url is null and v_today <= v.due_on),
         count(*) filter (where v.reel_url is null and v_today > v.due_on),
         count(*),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', v.id, 'booking_id', v.booking_id, 'class_day', v.class_day, 'class_name', v.class_name,
           'due_on', v.due_on, 'reel_url', v.reel_url, 'submitted_at', v.submitted_at,
           'state', case when v.reel_url is not null then 'in' when v_today > v.due_on then 'overdue' else 'due' end)
           order by v.class_day, v.created_at), '[]'::jsonb)
    into v_open, v_over, v_n, v_visits
    from creator_visit_reels v where v.applicant_id = a.id;
  v_status := case
    when a.prize_withdrawn_at is not null then 'prize_ended'
    when v_used and v_open = 0 then 'prize_ended'
    when v_over > 0 then 'winner_overdue'
    when v_open > 0 then 'winner_reel_due'
    when v_n > 0 then 'winner_reel_in'
    else 'winner' end;
  return jsonb_build_object(
    'status', v_status,
    'visits', v_visits,
    'prize', case when ms.id is null then null else jsonb_build_object(
      'membership_id', ms.id,
      'credits_left', greatest(coalesce(ms.credits_remaining, 0), 0),
      'valid_until', ms.expires_on,
      'used_up', v_used,
      'class_ahead', v_ahead,
      'withdrawn', a.prize_withdrawn_at is not null) end);
end $$;

-- One Reel row per attended prize-plan visit. Attendance undone takes back a
-- row with no link yet.
create or replace function tg_creator_visit_reel()
returns trigger language plpgsql security definer set search_path = public as $$
declare a creator_applicants%rowtype; c creator_campaigns%rowtype;
begin
  if new.membership_id is null then return new; end if;
  if new.status = 'attended' and (tg_op = 'INSERT' or old.status is distinct from 'attended') then
    select * into a from creator_applicants
     where prize_membership_id = new.membership_id and prize_withdrawn_at is null limit 1;
    if found then
      select * into c from creator_campaigns where id = a.campaign_id;
      insert into creator_visit_reels (studio_id, campaign_id, applicant_id, membership_id, booking_id,
                                       class_day, class_name, due_on)
      select a.studio_id, a.campaign_id, a.id, new.membership_id, new.id,
             (o.starts_at at time zone s.timezone)::date, coalesce(o.name, ct.name),
             (o.starts_at at time zone s.timezone)::date + coalesce(c.posting_days, 7)
        from class_occurrences o
        join studios s on s.id = o.studio_id
        left join class_types ct on ct.id = o.class_type_id
       where o.id = new.occurrence_id
      on conflict (booking_id) do nothing;
    end if;
  elsif tg_op = 'UPDATE' and old.status = 'attended' and new.status is distinct from 'attended' then
    delete from creator_visit_reels where booking_id = new.id and reel_url is null;
  end if;
  return new;
end $$;

create trigger bookings_creator_visit_reel after insert or update of status on bookings
  for each row execute function tg_creator_visit_reel();

-- =============================================================================
-- 3. Staff: score, leaderboard, confirm winners, withdraw a prize
-- =============================================================================
create or replace function creator_score(p_applicant_id uuid, p_round date, p_score int, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a creator_applicants%rowtype; v_round date; v_note text; s creator_scores%rowtype;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then raise exception 'No such creator.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(a.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if p_round is null then raise exception 'Which round?' using errcode = 'PT400'; end if;
  v_round := date_trunc('month', p_round::timestamp)::date;
  if exists (select 1 from creator_rounds r where r.campaign_id = a.campaign_id and r.month = v_round
               and r.closed_at is not null) then
    raise exception 'The % round is closed.', to_char(v_round, 'FMMonth') using errcode = 'PT409';
  end if;
  if a.decision is not null or creator_round_of_run(a.id) is distinct from v_round then
    raise exception '% is not in the % round.', coalesce(nullif(a.name, ''), 'That creator'), to_char(v_round, 'FMMonth')
      using errcode = 'PT409';
  end if;
  if p_score is null or p_score < 1 or p_score > 5 then
    raise exception 'A score is a whole number from 1 to 5.' using errcode = 'PT400';
  end if;
  v_note := nullif(btrim(coalesce(p_note, '')), '');
  if length(v_note) > 2000 then raise exception 'Keep the note under 2,000 characters.' using errcode = 'PT400'; end if;
  insert into creator_scores (studio_id, campaign_id, applicant_id, round, score, note, scored_by, scored_at)
  values (a.studio_id, a.campaign_id, a.id, v_round, p_score, v_note, auth.uid(), now())
  on conflict (applicant_id, round) do update
     set score = excluded.score, note = excluded.note, scored_by = excluded.scored_by, scored_at = now()
  returning * into s;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (a.studio_id, auth.uid(), 'creator.scored', 'creator_scores', s.id,
          jsonb_build_object('applicant_id', a.id, 'round', v_round, 'score', p_score, 'has_note', v_note is not null));
  return jsonb_build_object('ok', true, 'score', s.score, 'note', s.note, 'scored_at', s.scored_at);
end $$;

create or replace function creator_leaderboard(p_campaign_id uuid, p_round date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare c creator_campaigns%rowtype; v_round date; v_tz text; v_today date; v_sel date; v_next date;
        rr creator_rounds%rowtype; v_rows jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if p_round is null then raise exception 'Which round?' using errcode = 'PT400'; end if;
  v_round := date_trunc('month', p_round::timestamp)::date;
  select timezone into v_tz from studios where id = c.studio_id;
  v_today := studio_today(c.studio_id);
  v_sel := (v_round + interval '1 month')::date + (coalesce(c.selection_day, 5) - 1);
  select * into rr from creator_rounds where campaign_id = c.id and month = v_round;
  v_next := creator_next_open_round_run(c.id, v_round);

  -- Lists: winner, eligible (insights in and eligible), not_eligible (everyone
  -- else in the round), moved_on (carried out of this round since). Eligible
  -- sort: not scored yet first, then score, reach, views, the earliest post.
  select coalesce(jsonb_agg(to_jsonb(x) - 'sort_list' order by x.sort_list,
           (x.score is null) desc, x.score desc nulls last, x.reach desc nulls last, x.views desc nulls last,
           x.first_submitted_at asc nulls last, lower(x.name)), '[]'::jsonb)
    into v_rows
    from (
      select a.id, a.name, a.email, a.instagram_handle, a.follower_count, a.member_id,
             l.list, case l.list when 'winner' then 0 when 'eligible' then 1 when 'not_eligible' then 2 else 3 end as sort_list,
             pr.p ->> 'status' as status,
             case when l.list = 'not_eligible' and not coalesce(creator_eligible_run(a.id), false)
                  then case when a.eligibility_override = false then 'Marked not eligible' else 'A past winner' end end as ineligible_reason,
             s.score, s.note, s.scored_at,
             ins.views, ins.reach, ins.likes, ins.saves, ins.shares,
             po.reel_url, po.post_url, po.first_submitted_at, ins.first_submitted_at as insights_at,
             a.round_override, a.round_override_from,
             a.prize_withdrawn_at, a.prize_withdrawn_note,
             pr.p -> 'prize' as prize, coalesce(pr.p -> 'visits', '[]'::jsonb) as visits
        from creator_applicants a
        cross join lateral (select creator_round_of_run(a.id) as r) rd
        left join creator_deliverables po on po.applicant_id = a.id and po.kind = 'post'
        left join creator_deliverables ins on ins.applicant_id = a.id and ins.kind = 'insights'
        cross join lateral (select case
            when a.decision = 'winner' then 'winner'
            when a.decision is null and rd.r = v_round then
              case when coalesce(creator_eligible_run(a.id), false) and ins.first_submitted_at is not null
                   then 'eligible' else 'not_eligible' end
            else 'moved_on' end as list) l
        left join creator_scores s on s.applicant_id = a.id and s.round = v_round
        cross join lateral (select creator_progress_run(a.id, now()) as p) pr
       where a.campaign_id = c.id
         and ((a.decision is null and rd.r = v_round)
              or (a.decision = 'winner' and a.decision_round = v_round)
              or (a.round_override_from = v_round and rd.r is distinct from v_round))
    ) x;

  return jsonb_build_object(
    'campaign', jsonb_build_object(
      'id', c.id, 'name', c.name,
      'winners_per_round', coalesce(c.winners_per_round, 3),
      'prize_classes', coalesce(c.prize_classes, 10),
      'prize_validity_days', coalesce(c.prize_validity_days, 30),
      'posting_days', coalesce(c.posting_days, 7),
      'selection_day', coalesce(c.selection_day, 5),
      'rubric', case when jsonb_typeof(c.rubric) = 'array' then
        (select coalesce(jsonb_agg(r ->> 'label' order by o), '[]'::jsonb)
           from jsonb_array_elements(c.rubric) with ordinality t(r, o)
          where coalesce(btrim(r ->> 'label'), '') <> '') else '[]'::jsonb end,
      'not_selected_line', creator_not_selected_line_run(c.id)),
    'timezone', v_tz,
    'today', v_today,
    'round', jsonb_build_object(
      'month', v_round, 'selection_date', v_sel, 'next_round', v_next,
      'closed_at', rr.closed_at,
      'can_confirm', rr.closed_at is null and v_today >= v_sel),
    'rows', v_rows);
end $$;

create or replace function creator_confirm_winners(p_campaign_id uuid, p_round date, p_applicant_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  c creator_campaigns%rowtype; rr creator_rounds%rowtype; a creator_applicants%rowtype;
  v_round date; v_today date; v_sel date; v_next date; v_ends date; v_plan uuid; v_ms uuid;
  v_ids uuid[]; v_id uuid; v_line text; v_won jsonb := '[]'::jsonb; v_moved int := 0; v_mailed int := 0;
  v_ins boolean;
begin
  select * into c from creator_campaigns where id = p_campaign_id for update;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if p_round is null then raise exception 'Which round?' using errcode = 'PT400'; end if;
  v_round := date_trunc('month', p_round::timestamp)::date;
  v_today := studio_today(c.studio_id);
  v_sel := (v_round + interval '1 month')::date + (coalesce(c.selection_day, 5) - 1);
  if v_today < v_sel then
    raise exception 'Winners for % can be chosen from %.', to_char(v_round, 'FMMonth'), to_char(v_sel, 'FMDD FMMonth')
      using errcode = 'PT409';
  end if;
  insert into creator_rounds (campaign_id, studio_id, month) values (c.id, c.studio_id, v_round)
  on conflict (campaign_id, month) do nothing;
  select * into rr from creator_rounds where campaign_id = c.id and month = v_round for update;
  if rr.closed_at is not null then
    raise exception 'The % round is closed.', to_char(v_round, 'FMMonth') using errcode = 'PT409';
  end if;

  select coalesce(array_agg(distinct x), array[]::uuid[]) into v_ids
    from unnest(coalesce(p_applicant_ids, array[]::uuid[])) x where x is not null;
  if cardinality(v_ids) > coalesce(c.winners_per_round, 3) then
    raise exception 'Up to % winners a round.', coalesce(c.winners_per_round, 3) using errcode = 'PT400';
  end if;
  foreach v_id in array v_ids loop
    select * into a from creator_applicants where id = v_id and campaign_id = c.id for update;
    if not found then raise exception 'That creator is not in this campaign.' using errcode = 'PT400'; end if;
    if a.decision is not null or creator_round_of_run(a.id) is distinct from v_round then
      raise exception '% is not in the % round.', coalesce(nullif(a.name, ''), 'That creator'), to_char(v_round, 'FMMonth')
        using errcode = 'PT409';
    end if;
    if not coalesce(creator_eligible_run(a.id), false) then
      raise exception '% is not eligible.', coalesce(nullif(a.name, ''), 'That creator') using errcode = 'PT409';
    end if;
    if a.member_id is null or not exists (select 1 from creator_deliverables d where d.applicant_id = a.id
                                            and d.kind = 'insights' and d.first_submitted_at is not null) then
      raise exception '% has not sent their insights yet.', coalesce(nullif(a.name, ''), 'That creator') using errcode = 'PT409';
    end if;
  end loop;

  -- Winners: the decision and the prize, from today.
  v_plan := creator_prize_plan_run(c.id);
  select * into c from creator_campaigns where id = c.id;
  v_ends := v_today + coalesce(c.prize_validity_days, 30);
  foreach v_id in array v_ids loop
    select * into a from creator_applicants where id = v_id;
    v_ms := (grant_complimentary_membership(a.member_id, v_plan, v_ends,
               'Creator Collab prize, ' || to_char(v_round, 'FMMonth YYYY')) ->> 'membership_id')::uuid;
    update creator_applicants
       set decision = 'winner', decision_round = v_round, decision_at = now(), decision_by = auth.uid(),
           prize_membership_id = v_ms
     where id = a.id;
    perform queue_notification(a.studio_id, a.member_id, 'creator_winner',
      jsonb_build_object(
        'round_month', to_char(v_round, 'FMMonth'),
        'prize_classes', coalesce(c.prize_classes, 10)::text,
        'prize_validity_days', coalesce(c.prize_validity_days, 30)::text,
        'valid_until', to_char(v_ends, 'FMDay FMDD FMMonth'),
        'posting_days', coalesce(c.posting_days, 7)::text,
        'book_url', member_portal_url(a.studio_id, '/book'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'You''re one of our ' || to_char(v_round, 'FMMonth') || ' creators! Your prize is ready to book.'),
      'creator_winner:' || a.id);
    v_won := v_won || jsonb_build_array(jsonb_build_object('applicant_id', a.id, 'membership_id', v_ms));
  end loop;

  -- Everyone else in the round moves to the next open round. Only those who
  -- were eligible (insights in) hear about it (the Go amendment).
  v_next := creator_next_open_round_run(c.id, v_round);
  v_line := creator_not_selected_line_run(c.id);
  for a in select ap.* from creator_applicants ap
            where ap.campaign_id = c.id and ap.decision is null and not (ap.id = any(v_ids))
              and creator_round_of_run(ap.id) = v_round
            order by ap.id for update loop
    v_ins := coalesce(creator_eligible_run(a.id), false)
             and exists (select 1 from creator_deliverables d where d.applicant_id = a.id
                           and d.kind = 'insights' and d.first_submitted_at is not null);
    update creator_applicants set round_override = v_next, round_override_from = v_round where id = a.id;
    v_moved := v_moved + 1;
    if v_ins and a.member_id is not null then
      if queue_notification(a.studio_id, a.member_id, 'creator_not_selected',
           jsonb_build_object(
             'round_month', to_char(v_round, 'FMMonth'),
             'next_month', to_char(v_next, 'FMMonth'),
             'selection_day', to_char(make_date(2000, 1, coalesce(c.selection_day, 5)), 'FMDDth'),
             'next_selection', to_char((v_next + interval '1 month')::date + (coalesce(c.selection_day, 5) - 1), 'FMDay FMDD FMMonth'),
             'creator_url', member_portal_url(a.studio_id, '/creator'),
             'not_selected_line', case when v_line is null then '' else v_line || E'\n\n' end,
             'not_selected_html', case when v_line is null then '' else '<p>' || v_line || '</p>' end,
             'push_body', 'Thank you for ' || to_char(v_round, 'FMMonth') || '. You''re still in the running for '
                          || to_char(v_next, 'FMMonth') || '.'),
           'creator_not_selected:' || a.id || ':' || v_round) is not null then
        v_mailed := v_mailed + 1;
      end if;
    end if;
  end loop;

  update creator_rounds set closed_at = now(), closed_by = auth.uid()
   where campaign_id = c.id and month = v_round;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(), 'creator.winners_confirmed', 'creator_campaigns', c.id,
          jsonb_build_object('round', v_round, 'winners', v_won, 'moved_to', v_next, 'moved', v_moved,
                             'not_selected_emails', v_mailed, 'prize_ends_on', v_ends));
  return jsonb_build_object('ok', true, 'winners', cardinality(v_ids), 'moved', v_moved,
                            'emailed', v_mailed, 'next_round', v_next, 'prize_ends_on', v_ends);
end $$;

create or replace function creator_withdraw_prize(p_applicant_id uuid, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a creator_applicants%rowtype; ms memberships%rowtype; v_note text; v_bal int; v_take int := 0;
begin
  select * into a from creator_applicants where id = p_applicant_id for update;
  if not found then raise exception 'No such creator.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(a.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if a.decision is distinct from 'winner' or a.prize_membership_id is null then
    raise exception 'There is no prize to withdraw.' using errcode = 'PT409';
  end if;
  if a.prize_withdrawn_at is not null then
    raise exception 'That prize was already withdrawn.' using errcode = 'PT409';
  end if;
  v_note := nullif(btrim(coalesce(p_note, '')), '');
  if v_note is null then raise exception 'Add a note for the creator.' using errcode = 'PT400'; end if;
  if length(v_note) > 1000 then raise exception 'Keep the note under 1,000 characters.' using errcode = 'PT400'; end if;

  -- End the prize membership: unused credits reversed through the ledger,
  -- classes already booked stay booked (as end_membership), no membership_ended
  -- email (the creator gets creator_prize_withdrawn instead).
  select * into ms from memberships where id = a.prize_membership_id for update;
  if ms.status <> 'cancelled' then
    if coalesce(ms.credits_remaining, 0) > 0 then
      select coalesce(sum(delta), 0) into v_bal
        from credit_ledger where studio_id = ms.studio_id and member_id = ms.member_id;
      v_take := least(ms.credits_remaining, greatest(v_bal, 0));
      if v_take > 0 then
        insert into credit_ledger (studio_id, member_id, membership_id, delta, reason, balance_after, actor_user_id)
        values (ms.studio_id, ms.member_id, ms.id, -v_take, 'manual', v_bal - v_take, auth.uid());
      end if;
      update memberships set credits_remaining = coalesce(credits_remaining, 0) - v_take where id = ms.id;
    end if;
    update memberships
       set status = 'cancelled', cancelled_at = now(), cancellation_reason = 'creator prize withdrawn', updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'cancelled', ms.status, 'cancelled', auth.uid(),
            jsonb_build_object('reason', 'creator prize withdrawn', 'credits_forfeited', v_take));
  end if;

  update creator_applicants
     set prize_withdrawn_at = now(), prize_withdrawn_by = auth.uid(), prize_withdrawn_note = v_note
   where id = a.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (a.studio_id, auth.uid(), 'creator.prize_withdrawn', 'creator_applicants', a.id,
          jsonb_build_object('membership_status', ms.status, 'credits_remaining', ms.credits_remaining),
          jsonb_build_object('note', v_note, 'membership_id', ms.id, 'credits_forfeited', v_take,
                             'round', a.decision_round));
  if a.member_id is not null then
    perform queue_notification(a.studio_id, a.member_id, 'creator_prize_withdrawn',
      jsonb_build_object(
        'round_month', to_char(a.decision_round, 'FMMonth'),
        'note_text', v_note,
        'note_html', message_paragraphs_html(v_note),
        'push_body', 'A note from the studio about your ' || to_char(a.decision_round, 'FMMonth') || ' creator prize.'),
      'creator_prize_withdrawn:' || a.id);
  end if;
  return jsonb_build_object('ok', true, 'credits_forfeited', v_take);
end $$;

-- =============================================================================
-- 4. The creator: a visit's Reel link
-- =============================================================================
create or replace function creator_submit_visit_reel(p_visit_id uuid, p_reel_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v creator_visit_reels%rowtype; a creator_applicants%rowtype; v_url text;
begin
  select * into v from creator_visit_reels where id = p_visit_id;
  if not exists (select 1 from creator_applicants ap join members m on m.id = ap.member_id
                  where ap.id = v.applicant_id and m.user_id = auth.uid()) then
    raise exception 'That is not your creator entry.' using errcode = 'PT403';
  end if;
  select * into a from creator_applicants where id = v.applicant_id;
  if a.prize_withdrawn_at is not null then
    raise exception 'Your prize has ended.' using errcode = 'PT409', detail = 'creator_prize_ended';
  end if;
  v_url := nullif(btrim(coalesce(p_reel_url, '')), '');
  if v_url is null then
    raise exception 'Add your Reel link.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if not creator_link_ok(v_url) then
    raise exception 'That doesn''t look like an Instagram link.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  if v_url !~* '^https?://' then v_url := 'https://' || v_url; end if;
  update creator_visit_reels
     set reel_url = v_url, submitted_at = coalesce(submitted_at, now()), updated_at = now()
   where id = v.id;
  return creator_progress_run(a.id, now());
end $$;

-- =============================================================================
-- 5. Re-issued (byte-faithful, asserted edits)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.book_class(p_occurrence_id uuid, p_member_id uuid, p_source booking_source, p_override_reason text DEFAULT NULL::text, p_payment_source payment_source DEFAULT NULL::payment_source, p_membership_id uuid DEFAULT NULL::uuid)
 RETURNS book_class_result
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_result       book_class_result;
  v_occ          class_occurrences%rowtype;
  v_member       members%rowtype;
  v_set          studio_settings%rowtype;
  v_tz           text;

  v_actor        uuid := auth.uid();
  v_caller_role  text;
  v_trusted      boolean;
  v_is_desk      boolean;
  v_is_self      boolean;
  v_override     boolean := false;
  v_bypassed     text[] := '{}';
  v_comp         boolean := false;
  -- 'booked' unless the member is paying for a drop-in themselves, in which
  -- case the seat is held as 'pending_payment' until Stripe says otherwise.
  v_status       booking_status := 'booked';

  v_window_days  int;
  v_max_per_day  int;
  v_day_count    int;
  v_future_count int;
  v_today        date;

  v_cand         record;
  v_covers       boolean;
  v_restricted   boolean := false;   -- a live plan was blocked purely on class type
  v_peak         jsonb;             -- Decision 24: the paying plan's peak allowance, or null
  v_susp         jsonb;             -- Decision 24: where this member stands on the ladder
  v_pay          payment_source;
  v_membership   uuid;
  v_consume      boolean := false;

  v_booking_id   uuid;
  v_ledger_id    uuid;
  v_balance      int;
  v_position     int;
  v_full         boolean;
  v_phys_full    boolean;   -- capacity reached by REAL seats
  v_held         int;       -- §4.2: seats a live waitlist offer is holding for someone else
  v_join         boolean := false;  -- Decision 133: a coach joins, never leads
  v_creator      uuid;              -- Decision 134: the campaign of a creator session
  v_camp         creator_campaigns%rowtype;
  v_round        date;
  v_round_cap    int;
  v_round_taken  int;
  v_cand_creator text;
begin
  -- ===========================================================================
  -- 0. Locate and authorise. Nothing is written before this passes.
  -- ===========================================================================

  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then
    return (null, null, null, null, 'not_found')::book_class_result;
  end if;

  -- Lockout (migration 044). The studio's own subscription to Studiior has
  -- lapsed past its grace period. Reads stay open everywhere so nothing looks
  -- lost; this is one of the four places where DOING something stops.
  if studio_is_locked(v_occ.studio_id) then
    raise exception 'this studio''s Studiior subscription is not active'
      using errcode = 'PT402',
            hint = 'Reactivate it from Billing. Nothing has been deleted.';
  end if;

  select * into v_member from members where id = p_member_id;
  if not found then
    return (null, null, null, null, 'member_not_found')::book_class_result;
  end if;
  if v_member.studio_id <> v_occ.studio_id then
    return (null, null, null, null, 'member_wrong_studio')::book_class_result;
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  -- --- Trust is a property of the ROLE, never of a missing auth.uid() -------
  --
  -- A null auth.uid() proves nothing: an `authenticated` caller whose JWT
  -- carries no `sub` claim has one too, and migration 002 handed that caller
  -- full booking rights over every member in the studio.
  --
  -- current_user is useless here — inside a security definer function it is
  -- always the function owner, not the caller. The caller's effective role is
  -- the `role` GUC, which is what PostgREST sets per request and what SET ROLE
  -- sets in a direct session; it is NOT changed by security definer entry.
  -- 'none' means no SET ROLE happened at all, i.e. a direct login session.
  --
  -- rolbypassrls is the honest test of "already privileged above RLS":
  -- service_role, postgres and supabase_admin have it, and gain nothing from
  -- this function that they could not do by writing the tables directly.
  -- authenticated, anon and authenticator do not have it.
  v_caller_role := coalesce(nullif(current_setting('role', true), 'none'),
                            session_user);
  v_trusted := exists (
    select 1 from pg_roles
     where rolname = v_caller_role
       and (rolsuper or rolbypassrls)
  );

  v_is_desk := coalesce(is_desk_up(v_occ.studio_id), false)
               or coalesce(current_setting('studiior.late_add', true) = '1', false);
  v_is_self := v_actor is not null
               and v_member.user_id is not null
               and v_member.user_id = v_actor;

  if not (v_trusted or v_is_desk or v_is_self) then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;
  -- A member may only book as themselves, and never on a staff source.
  if not (v_trusted or v_is_desk) and p_source <> 'member' then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;

  -- --- §2.4 comp -----------------------------------------------------------
  -- payment_source is otherwise resolved, never chosen (§2.2). 'comp' is the
  -- single exception the business rules allow, and it is staff-only.
  if p_payment_source is not null then
    if p_payment_source <> 'comp' then
      return (null, null, null, null, 'unsupported_payment_source')
             ::book_class_result;
    end if;
    if not (v_trusted or v_is_desk) then
      return (null, null, null, null, 'not_authorised')::book_class_result;
    end if;
    v_comp := true;
  end if;

  -- Business Rules §2.3: overrides are front desk and above only, and always
  -- carry a reason. Rules 1 (past/cancelled), 4 (waiver) and 6 (duplicate)
  -- stay unoverridable below.
  v_override := p_override_reason is not null
                and btrim(p_override_reason) <> ''
                and (v_trusted or v_is_desk);

  -- ===========================================================================
  -- 1. THE LOCK. Data Model §6 — before anything reads booked_count.
  -- ===========================================================================

  select * into v_occ
    from class_occurrences
   where id = p_occurrence_id
     for update;

  -- Then the member row, which serialises this member's own concurrent
  -- bookings so credits_remaining and credit_ledger.balance_after stay
  -- consistent. Lock order is always occurrence -> member; the nightly expiry
  -- job and the Stripe webhook handlers must take the member lock the same way.
  select * into v_member from members where id = p_member_id for update;

  v_today := (now() at time zone v_tz)::date;

  -- ===========================================================================
  -- 2. Eligibility gate — Business Rules §2.1, in order. First failure wins.
  -- ===========================================================================

  -- 2.1.1 Occurrence is scheduled, not cancelled, not in the past. Not overridable.
  if v_occ.status = 'cancelled' then
    return (null, null, null, null, 'class_cancelled')::book_class_result;
  end if;
  if v_occ.status = 'completed' then
    return (null, null, null, null, 'class_completed')::book_class_result;
  end if;
  -- Decision 100 amendment (b): a roster late add (the studiior.late_add
  -- flag, set by staff_book_member after it authorises desk-up or the
  -- class's own instructor) books into a class that has started, until it
  -- ends; after the end it is class_ended. A member (no flag) keeps the
  -- starts_at guard.
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then
      return (null, null, null, null, 'class_ended')::book_class_result;
    end if;
  elsif v_occ.starts_at <= now() then
    return (null, null, null, null, 'class_in_past')::book_class_result;
  end if;

  -- 2.1.1b Decision 25: the class is on a PUBLISHED month. Placed with the
  -- occurrence checks and BEFORE the booking window, deliberately: an
  -- unpublished class is invisible to members under occ_member_read, so a
  -- member can only reach here with an id they cannot see, and the refusal
  -- names the reason the class is invisible rather than a rule about how far
  -- ahead their plan lets them book. That keeps the two gates composed the
  -- same way on this side as on the screen: "not published" is about the
  -- class, "outside the window" is about the member, and outside_booking_window
  -- goes on meaning exactly what it has since migration 002 — a class on the
  -- timetable that this member may not book YET. month_published() is true for
  -- every studio with the switch off, so nothing changes for them.
  -- Overridable with a reason, like the window: the desk pencilling somebody
  -- into a draft is a deliberate act and is recorded as one.
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    if v_override then
      v_bypassed := v_bypassed || 'month_not_published'::text;
    else
      return (null, null, null, null, 'month_not_published')::book_class_result;
    end if;
  end if;

  -- 2.1.1c Decision 48: a studio may keep an unstaffed class off the member side
  -- until an instructor is on it. The staffing arm of occurrence_member_visible
  -- (the published/scheduled arms are the checks just above): with the switch on
  -- and the class not assigned, it is closed to NEW bookings. A member who
  -- ALREADY holds a non-cancelled booking is unaffected — they keep their seat
  -- and the class stays visible to them (occ_member_own_read). Hard refusal: a
  -- class nobody is teaching is not something even the desk books into.
  if studio_hides_unstaffed(v_occ.studio_id)
     and v_occ.staffing <> 'assigned'
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'not_staffed_yet')::book_class_result;
  end if;

  -- 2.1.1c2 Decision 134: a CREATOR SESSION is hidden, and books only with its
  -- campaign's tryout credit, while the campaign is open, in a round that is
  -- open (this month or next, in studio time), and under the round's seat cap.
  -- The round row is locked so two creators on different sessions of the same
  -- month cannot both take the last seat. A member who already holds a live
  -- booking on it passes, as for any hidden class.
  v_creator := v_occ.creator_campaign_id;
  if v_creator is not null
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    select * into v_camp from creator_campaigns where id = v_creator;
    if coalesce(v_camp.status, 'closed') <> 'open' then
      return (null, null, null, null, 'creator_campaign_closed')::book_class_result;
    end if;
    if not exists (
      select 1 from memberships ms
       where ms.member_id = p_member_id and ms.plan_id = v_camp.tryout_plan_id
         and ms.status in ('active', 'trialing')
         and coalesce(ms.credits_remaining, 0) > 0
         and (ms.expires_on is null or ms.expires_on >= v_today)) then
      return (null, null, null, null, 'creator_only')::book_class_result;
    end if;
    v_round := date_trunc('month', v_occ.starts_at at time zone v_tz)::date;
    if v_round > (date_trunc('month', v_today::timestamp) + interval '1 month')::date then
      return (null, null, null, null, 'creator_month_not_open')::book_class_result;
    end if;
    insert into creator_rounds (campaign_id, studio_id, month)
    values (v_creator, v_occ.studio_id, v_round)
    on conflict (campaign_id, month) do nothing;
    select coalesce(r.cap, v_camp.monthly_cap, 24) into v_round_cap
      from creator_rounds r
     where r.campaign_id = v_creator and r.month = v_round
       for update;
    v_round_taken := creator_round_taken_run(v_creator, v_round);
    if v_round_taken >= coalesce(v_round_cap, 24) then
      return (null, null, null, null, 'creator_round_full')::book_class_result;
    end if;
  end if;

  -- 2.1.1d Decision 91: a class HIDDEN from members (set_occurrence_visibility) is
  -- closed to NEW bookings — including by link and from the desk — unless the
  -- member ALREADY holds a non-cancelled booking on it, so cancel-and-rebook and
  -- waitlist promotion still work for them. Mirrors not_staffed_yet above.
  if v_occ.hidden_from_members and v_creator is null
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'class_hidden')::book_class_result;
  end if;

  -- Plan-level overrides for rules 2 and 7 come from the member's highest
  -- priority usable plan (§2.1.2 "plan-level override wins over studio
  -- default"). Read before the gate; the paying source is resolved in §3.
  -- The WINDOW is resolved through member_booking_window_days() — the single
  -- definition of §2.1.2 the member app reads too, so the "Opens for booking"
  -- screen and this rule can never disagree (Decision 36). The daily cap keeps
  -- its own read of the SAME row (identical selection) so behaviour is unchanged.
  v_window_days := member_booking_window_days(p_member_id);
  select mp.max_bookings_per_day
    into v_max_per_day
    from memberships ms
    join membership_plans mp on mp.id = ms.plan_id
   where ms.member_id  = p_member_id
     and ms.studio_id  = v_occ.studio_id
     and ms.status in ('active','trialing')
     and (ms.expires_on is null or ms.expires_on >= v_today)
     and (mp.booking_window_days is not null or mp.max_bookings_per_day is not null)
   order by case mp.type when 'recurring' then 1 when 'trial' then 2 else 3 end,
            ms.expires_on asc nulls last
   limit 1;

  v_max_per_day := coalesce(v_max_per_day, v_set.max_bookings_per_day);

  -- 2.1.2 Booking window. Decision 134: a creator session's window is its round
  -- (this month and next), checked above, not the studio's day count.
  if v_creator is not null then
    null;
  elsif not v_override then
    if v_occ.starts_at > now() + make_interval(days => v_window_days) then
      return (null, null, null, null, 'outside_booking_window')::book_class_result;
    end if;
  elsif v_occ.starts_at > now() + make_interval(days => v_window_days) then
    v_bypassed := v_bypassed || 'booking_window'::text;
  end if;

  -- 2.1.3 Booking cutoff. Default 0 — booking allowed right up to start.
  -- Decision 100 (c): a staff add (studiior.staff_add, set by staff_book_member
  -- for a roster or profile booking before the class starts) is not bound by
  -- the booking cut-off either.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif not v_override then
    if v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
      return (null, null, null, null, 'past_booking_cutoff')::book_class_result;
    end if;
  elsif v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
    v_bypassed := v_bypassed || 'booking_cutoff'::text;
  end if;

  -- 2.1.3b Decision 30 belt: a self-serve LEAD owed a free first class must
  -- spend it on the free path (book_first_free), not a paid drop-in. Gated on
  -- status = 'lead' — Decision 15's self-signup with no plan; an active member
  -- (including one bringing a guest through book_guest, which books their own
  -- seat here) is never a lead and books normally. Fires only when they book
  -- themselves (not desk/override) and are still eligible, and before the waiver
  -- gate, so a fresh unsigned lead is routed to the free path (which gates the
  -- waiver at check-in) rather than told to sign. The switch off makes
  -- free_first_eligibility return ok=false, so nothing here fires.
  if v_is_self and not (v_is_desk or v_trusted or v_override)
     and v_member.status = 'lead'
     and v_creator is null   -- Decision 134: a creator lead books with the tryout
     and (free_first_eligibility(v_occ.studio_id, v_member.id) ->> 'ok')::boolean then
    return (null, null, null, null, 'use_free_first')::book_class_result;
  end if;

  -- 2.1.3c Decision 73: while this member's free first class is still
  -- PROVISIONAL (Decision 30 grouped — booked but awaiting its cutoff), they may
  -- not make any other app booking OR join a waitlist. A pending free class is
  -- undecided, and stacking bookings on top of it is what this prevents. Self
  -- only (a desk or service booking is never affected); never the free-first
  -- booking itself (that goes through book_first_free, not here); and a
  -- studio-offered waitlist PROMOTION is exempt (respond_to_offer sets
  -- studiior.waitlist_promoting). Tied to a host-null guest_passes row, so it is
  -- precisely a free-first seat and inert for every member not holding one.
  if v_is_self and not (v_is_desk or v_trusted)
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and exists (
       select 1 from bookings b
         join guest_passes gp on gp.guest_booking_id = b.id and gp.host_member_id is null
        where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
          and b.payment_source = 'comp' and b.provisional and b.status = 'booked')
  then
    return (null, null, null, null, 'free_first_pending')::book_class_result;
  end if;

  -- 2.1.4 Waiver. Not overridable. Decision 34: a signature is tied to a waiver
  -- version, and a NEW version marked requires_resign turns an older signature
  -- stale — a member who signed only an earlier required version is treated as
  -- unsigned. A studio with no version yet is unaffected (the current-version
  -- subquery finds nothing), so existing bare-timestamp signatures stand.
  if v_set.require_waiver then
    if v_member.waiver_signed_at is null then
      -- Part B: require_waiver is on but the studio has published NO version, so
      -- there is nothing to sign in the app. A distinct reason, so the member is
      -- pointed at the studio rather than told to "please sign" a screen with
      -- nothing on it. The desk paper path can still sign them.
      if not exists (select 1 from waiver_versions where studio_id = v_occ.studio_id) then
        return (null, null, null, null, 'waiver_unavailable')::book_class_result;
      end if;
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
    if exists (
      select 1 from waiver_versions wv
       where wv.studio_id = v_occ.studio_id
         and wv.requires_resign
         and wv.created_at = (select max(created_at) from waiver_versions
                               where studio_id = v_occ.studio_id)
         and not exists (select 1 from waiver_signatures ws
                          where ws.member_id = v_member.id and ws.version_id = wv.id))
    then
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
  end if;

  -- 2.1.5 Member status — Decision 15. A `lead` passes here, and is held to
  -- drop-in by the guard after §2.2 resolution below.
  if not book_class_status_ok(v_member.status) then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- 2.1.6 No existing live booking for this occurrence. Not overridable.
  -- Mirrors the bookings_one_live_per_member partial unique index.
  if exists (
    select 1 from bookings
     where occurrence_id = p_occurrence_id
       and member_id     = p_member_id
       and status in ('booked','waitlisted','attended','no_show','pending_payment')
  ) then
    -- 'pending_payment' is in this list, and deliberately NOT in the daily or
    -- forward limit counts below: a member may not start two checkouts for the
    -- same class, but three abandoned checkouts must not exhaust the limits on
    -- classes they never paid for.
    return (null, null, null, null, 'already_booked')::book_class_result;
  end if;

  -- 2.1.7 Daily limit, counted in studio-local days.
  if v_max_per_day is not null then
    select count(*) into v_day_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted','attended','no_show')
       and (o.starts_at at time zone v_tz)::date
         = (v_occ.starts_at at time zone v_tz)::date;

    if v_day_count >= v_max_per_day then
      if v_override then
        v_bypassed := v_bypassed || 'daily_limit'::text;
      else
        return (null, null, null, null, 'daily_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- 2.1.8 Forward limit on live future bookings.
  if v_set.max_future_bookings is not null then
    select count(*) into v_future_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted')
       and o.starts_at > now();

    if v_future_count >= v_set.max_future_bookings then
      if v_override then
        v_bypassed := v_bypassed || 'future_limit'::text;
      else
        return (null, null, null, null, 'future_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3. Payment source resolution — Business Rules §2.2, Decision 1.
  --    unlimited membership -> limited membership allowance -> pack credits
  --    soonest expiry first -> drop-in. The member never chooses.
  --    Consumed at booking time, not at attendance (§2.2, §6).
  -- ===========================================================================

  if v_comp then
    -- §2.4: nothing consumed, nothing charged. The booking is an ordinary
    -- 'booked' row, so check-in, challenges and milestones count it exactly
    -- like any other attendance. Rule 2.1.9 is vacuous — no membership is
    -- paying, so no membership's class-type restriction applies.
    v_pay     := 'comp';
    v_consume := false;
  else
    for v_cand in
      select ms.id,
             ms.credits_remaining,
             mp.restrictions,
             mp.id as plan_id,
             case
               -- credits_per_period null on a recurring plan == unlimited
               -- (Data Model §7).
               when mp.type = 'recurring'
                    and mp.credits_per_period is null
                    and ms.credits_remaining is null              then 1
               when mp.type = 'recurring'
                    and coalesce(ms.credits_remaining, 0) > 0     then 2
               when mp.type in ('class_pack','drop_in','trial')
                    and coalesce(ms.credits_remaining, 0) > 0     then 3
               else 99
             end as priority
        from memberships ms
        join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = p_member_id
         -- Decision 100: when staff pin a specific plan, consider only it.
         and (p_membership_id is null or ms.id = p_membership_id)
         and ms.studio_id = v_occ.studio_id
         -- Decision 116: a private pack is spent only at the private booking
         -- step, never on a group class (a holder of only a private pack books
         -- a group class as a drop-in, exactly as before).
         and not coalesce(mp.private_pack, false)
         -- §7.3 / Decision 4: past_due blocks NEW bookings only once the
         -- studio's grace period has run out.
         and (
               ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                -- Decision 131: after the third failed automatic charge, no grace.
                and ms.renewal_blocked_at is null
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_set.payment_grace_days))
         )
         -- §7.4: a frozen membership cannot book.
         and not (ms.freeze_start is not null and ms.freeze_end is not null
                  and v_today between ms.freeze_start and ms.freeze_end)
         -- §6: a credit cannot be spent past its expiry.
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority,
                ms.expires_on asc nulls last,   -- soonest expiry first
                ms.created_at asc
    loop
      exit when v_cand.priority = 99;

      -- Decision 134: a campaign's tryout plan covers only that campaign's
      -- creator sessions, and a creator session is covered by nothing else.
      -- Skipped silently (not a class-type restriction), so a creator who also
      -- holds the tryout books an ordinary class exactly as before.
      -- Decision 134 (c): a campaign's PRIZE plan is not a tryout: it books
      -- ordinary classes under the normal rules, and never a creator session.
      v_cand_creator := case when coalesce(v_cand.restrictions ->> 'prize', '') = 'true' then null
                             else coalesce(v_cand.restrictions ->> 'creator_campaign_id',
                                 (select c.id::text from creator_campaigns c
                                   where c.tryout_plan_id = v_cand.plan_id limit 1)) end;
      if (v_creator is not null or v_cand_creator is not null)
         and v_cand_creator is distinct from v_creator::text then
        continue;
      end if;

      -- §2.1.9 plan restrictions: an empty or absent class_type_ids covers
      -- everything.
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids',
                                    v_occ.class_type_id::text));

      if not v_covers then
        v_restricted := true;   -- remembered for the §2.1.9 failure below
        continue;
      end if;

      v_pay        := case when v_cand.priority in (1, 2)
                           then 'membership'::payment_source
                           else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2, 3);
      exit;
    end loop;

    if v_pay is null then
      -- Decision 134: a creator session never falls through to a drop-in.
      if v_creator is not null then
        return (null, null, null, null, 'creator_only')::book_class_result;
      end if;
      -- Decision 100: staff pinned a plan that did not resolve or does not cover
      -- this class. Refuse with plan_not_covering rather than falling to drop-in.
      if p_membership_id is not null then
        return (null, null, null, null, 'plan_not_covering')::book_class_result;
      end if;
      -- §2.1.9: the member holds a live plan and it does not cover this class
      -- type. That is a specific refusal, not a silent fall-through to drop-in.
      if v_restricted then
        if v_override then
          v_bypassed := v_bypassed || 'plan_restriction'::text;
        else
          return (null, null, null, null, 'class_type_not_in_plan')::book_class_result;
        end if;
      end if;
      -- §2.2 priority 4: nothing covers it, so the class is a drop-in. The
      -- charge itself is a payments row raised by the caller against the
      -- returned booking; no credit is consumed here.
      -- Decision 49: the plan they would book on is frozen. Rather than
      -- silently charge a drop-in, refuse with its own reason (the member app
      -- says "paused until {date}"). A usable non-frozen pack was already
      -- resolved above, so this only fires when a frozen membership is the
      -- only plan they have.
      if exists (
        select 1 from memberships ms2
         where ms2.member_id = p_member_id and ms2.studio_id = v_occ.studio_id
           and ms2.freeze_start is not null and ms2.freeze_end is not null
           and v_today between ms2.freeze_start and ms2.freeze_end
      ) then
        return (null, null, null, null, 'membership_frozen')::book_class_result;
      end if;
      v_pay := 'drop_in';

      -- Decision 73 (c): pay at the desk is EARNED. This booking resolved to an
      -- unpaid desk drop-in; refuse it (desk_pay_blocked) when the member has
      -- lost the privilege. 'earned' mode: once they have a no-show or late
      -- cancel on a desk booking (members.desk_pay_blocked_at set). 'first_visit
      -- _only' mode: once they have ever held a desk booking that was not
      -- cancelled in time. The app then shows "pay online to book". Self only; a
      -- desk/staff booking and a studio-offered waitlist promotion are never
      -- blocked, and the instructor desk RPCs do not reach book_class at all.
      if v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           (coalesce(v_set.desk_pay_mode, 'earned') = 'earned'
              and exists (select 1 from members dm
                           where dm.id = p_member_id and dm.desk_pay_blocked_at is not null))
           or
           (coalesce(v_set.desk_pay_mode, 'earned') = 'first_visit_only'
              and exists (select 1 from bookings db
                           where db.member_id = p_member_id and db.studio_id = v_occ.studio_id
                             and db.payment_source = 'drop_in' and db.status <> 'cancelled'))
         )
      then
        return (null, null, null, null, 'desk_pay_blocked')::book_class_result;
      end if;

      -- Decision 73: a studio may cap how many UNPAID app bookings a member
      -- holds (max_unpaid_bookings; null = no limit = today's behaviour). This
      -- booking has resolved to an unpaid drop-in; if the member already holds
      -- that many unpaid drop-ins, refuse with pay_first — the app then offers
      -- Pay now / Pay at the desk. Self only: a desk booking (money at the
      -- counter) and a studio-offered waitlist promotion are never capped. A
      -- booking counts while it is a live drop-in with no settling payment row;
      -- a desk or Pay-now payment clears it (73b flips payment_source off
      -- drop_in), so a paid booking no longer counts.
      if v_set.max_unpaid_bookings is not null
         and v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           select count(*) from bookings b
            where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
              and b.payment_source = 'drop_in'
              and b.status in ('booked', 'pending_payment')
              and not exists (select 1 from payments p
                               where p.booking_id = b.id
                                 and p.status in ('succeeded', 'partially_refunded'))
         ) >= v_set.max_unpaid_bookings
      then
        return (null, null, null, null, 'pay_first')::book_class_result;
      end if;
    end if;
  end if;

  -- The seat is held while the member pays for it.
  --
  -- Only when the MEMBER is booking their own drop-in and the studio has a
  -- connected Stripe account. A staff booking at the desk is money changing
  -- hands in the room, and a studio with no Stripe connected has no checkout to
  -- send anyone to — both of those still book outright, exactly as before, which
  -- is also why every existing fixture in the suite is unaffected.
  if v_pay = 'drop_in' and p_source = 'member'
     and (exists (
       select 1 from studios s
        where s.id = v_occ.studio_id and s.stripe_account_id is not null
     )
     -- Decision 88 (e): the online checkout seat is a payment hold, never a
     -- confirmed unpaid seat. checkout_hold_class sets this flag.
     or coalesce(current_setting('studiior.checkout_hold', true), '') = '1')
  then
    v_status := 'pending_payment';
  end if;

  -- Decision 103 (p): under 'staff_only' a member never leaves a seat confirmed
  -- and unpaid. Self only; staff, the desk, a studio-offered waitlist promotion
  -- and the online checkout hold (checkout_hold_class) are unchanged.
  if v_pay = 'drop_in' and v_status = 'booked'
     and v_is_self and not (v_is_desk or v_trusted)
     and coalesce(v_set.desk_pay_mode, 'earned') = 'staff_only'
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and current_setting('studiior.checkout_hold', true) is distinct from '1'
  then
    return (null, null, null, null, 'pay_online')::book_class_result;
  end if;

  -- Decision 15's second half, after §2.2 has resolved who pays. A lead has
  -- bought nothing, so it should always be drop-in by this point; if it is
  -- not, staff have attached a plan to somebody they never activated, and
  -- spending its credits is not what `lead` is meant to allow.
  -- Decision 134 (c): a creator (a lead) books ordinary classes with their prize.
  if v_member.status = 'lead' and v_pay <> 'drop_in' and v_creator is null
     and not exists (select 1 from memberships pms join membership_plans pmp on pmp.id = pms.plan_id
                      where pms.id = v_membership and coalesce(pmp.restrictions ->> 'prize', '') = 'true') then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- ===========================================================================
  -- 2.1.9 SUSPENSION — Decision 24.
  --
  -- In the §2.1 gate and not beside the peak rule, because it has nothing to do
  -- with which plan pays: a suspended member is suspended whatever they were
  -- going to book it with, including a drop-in they would have paid cash for.
  --
  -- IT RESTRICTS ADVANCE BOOKING ONLY. Same-day still works, on whatever seats
  -- are left — the penalty is losing the ability to hold a place ahead of
  -- everyone else, not being shut out of the studio. A suspension that stopped
  -- somebody walking in would cost the studio the sale as well as the member the
  -- class, and it would be a harsher thing than any studio described wanting.
  --
  -- The allowance still applies on top: a suspension does not hand out free peak
  -- slots, and a member with nothing left is refused by the rule below whether
  -- or not they are suspended.
  --
  -- Overridable, like the other capacity-shaped rules. A studio that wants to
  -- let somebody in anyway has heard the reason at the counter.
  -- ===========================================================================
  v_susp := member_suspension(p_member_id);
  if v_susp is not null and (v_susp ->> 'suspended')::boolean
     and (v_occ.starts_at at time zone v_tz)::date > v_today
  then
    if v_override then
      v_bypassed := v_bypassed || 'suspended'::text;
    else
      return (null, null, null, null, 'suspended')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 3b. THE PEAK ALLOWANCE — Decision 24.
  --
  -- AFTER §2.2, and that placement is the whole correctness argument: the plan
  -- that PAYS is the plan held to its allowance. Resolving it up in the §2.1
  -- gate would mean a second plan-priority query beside the one rules 2 and 7
  -- use, and the two would pick the same plan right up until they did not —
  -- a member holding both an unlimited plan and a pack would have the pack's
  -- booking measured against the unlimited plan's allowance.
  --
  -- Only a membership can consume one. A drop-in and a pack cannot carry an
  -- allowance at all (migration 104's CHECK), so `v_pay = 'membership'` is not
  -- an optimisation, it is the rule.
  --
  -- peak_allowance_state() answers null for a plan with no allowance AND for a
  -- studio with the switch off, so a studio that has never heard of this
  -- feature takes one null check and nothing else.
  --
  -- WAITLISTING NEEDS NO SPECIAL CASE. This refuses before §4, so a member with
  -- nothing left cannot join the queue for a peak class either — which is the
  -- honest answer, rather than letting them wait for an offer they could not
  -- accept. And nothing is CONSUMED here: the ledger row is written by the
  -- trigger when a seat actually becomes real, so a waitlisted row costs
  -- nothing and a promotion costs one. `respond_to_offer()` cancels the
  -- waitlist row and calls this function again, so a promotion is measured
  -- against the allowance as it stands at that moment, not at join time.
  -- ===========================================================================
  if v_pay = 'membership' and v_membership is not null
     and occurrence_is_peak(p_occurrence_id)
  then
    v_peak := peak_allowance_state(v_membership,
                                   (v_occ.starts_at at time zone v_tz)::date);
    if v_peak is not null and (v_peak ->> 'remaining')::int <= 0 then
      if v_override then
        v_bypassed := v_bypassed || 'peak_allowance'::text;
      else
        return (null, null, null, null, 'peak_allowance_exhausted')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3c. COACHES JOIN, NEVER LEAD — Decision 133.
  --
  -- A member's own booking by an active coach of this studio, or paid with a
  -- staff-only free plan (the Complimentary Team plan), is a join booking. It
  -- needs one paid non-join booking already in the class, never the coach's own
  -- class, and never the last seat while a paying member waits. Staff and the
  -- desk book as front_desk and are unchanged.
  -- ===========================================================================
  if p_source = 'member' then
    v_join := coalesce(booking_is_join_run(p_member_id, v_occ.studio_id, v_pay, v_membership), false);
  end if;
  if v_join then
    if coalesce(join_coach_teaches_run(p_member_id, p_occurrence_id), false) then
      return (null, null, null, null, 'coach_own_class')::book_class_result;
    end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return (null, null, null, null, 'coach_join_first')::book_class_result;
    end if;
    if exists (select 1 from bookings w
                where w.occurrence_id = p_occurrence_id and w.status = 'waitlisted'
                  and not coalesce(w.is_join, false)) then
      return (null, null, null, null, 'join_last_seat')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 4. Capacity — §2.1.10, §4.1, §5. booked_count was read under the lock.
  -- ===========================================================================

  -- §4.2: a pending waitlist offer HOLDS its seat — the offered member was
  -- formally offered it, and general booking must not take it from under them.
  -- Derived from live offers at gate time rather than cached: booked_count goes
  -- on counting real seats only, so the nightly reconcile stays a no-op, and the
  -- hold ends the instant the offer does (expired-but-unswept offers hold
  -- nothing — occurrence_seats_held gates on expires_at > now()). The offered
  -- member's own offer is excluded, or accepting through respond_to_offer would
  -- be refused for the very seat they were offered.
  v_held      := occurrence_seats_held(p_occurrence_id, p_member_id);
  v_phys_full := v_occ.booked_count >= v_occ.capacity;
  v_full      := (v_occ.booked_count + v_held) >= v_occ.capacity;

  if v_full and not v_override then
    if not v_set.waitlist_enabled then
      return (null, null, null, null, 'class_full')::book_class_result;
    end if;

    -- §4.4: no promotions inside waitlist_cutoff_minutes, so joining there is
    -- an offer that can never be made.
    if v_occ.starts_at < now() + make_interval(mins => v_set.waitlist_cutoff_minutes) then
      return (null, null, null, null, 'waitlist_closed')::book_class_result;
    end if;

    -- §4.1: strictly FIFO, no priority tiers in V1, and NO credit consumed on
    -- joining. The paying source is re-resolved when the offer is accepted
    -- (§4.2.4), so it is deliberately left null on the row — including for a
    -- comp, whose comp intent must be supplied again at promotion.
    select coalesce(max(waitlist_position), 0) + 1
      into v_position
      from bookings
     where occurrence_id = p_occurrence_id
       and status = 'waitlisted';

    insert into bookings (
      studio_id, occurrence_id, member_id, status, source,
      payment_source, membership_id, waitlist_position, is_join
    ) values (
      v_occ.studio_id, p_occurrence_id, p_member_id, 'waitlisted', p_source,
      null, null, v_position, v_join
    ) returning id into v_booking_id;

    update class_occurrences
       set waitlist_count = waitlist_count + 1
     where id = p_occurrence_id;

    return (v_booking_id, 'waitlisted'::booking_status, null, v_position, null)
           ::book_class_result;
  end if;

  if v_full then
    -- §2.3 / §5 / §14: a staff override reaches here. Two shapes, told apart for
    -- the audit: physically full is a walk-in booked OVER capacity; held-only is
    -- the desk deliberately taking a seat reserved for a waitlisted member (the
    -- offer stands and will fail on acceptance — a deliberate act, §14). The hold
    -- is never applied to an override, so front desk can always seat someone.
    if v_phys_full then
      v_bypassed := v_bypassed || 'capacity'::text;
    else
      v_bypassed := v_bypassed || 'held_seat'::text;
    end if;
  end if;

  -- ===========================================================================
  -- 5. Write. Booking, ledger and booked_count, one transaction.
  -- ===========================================================================

  insert into bookings (
    studio_id, occurrence_id, member_id, status, source,
    payment_source, membership_id, override_reason, overridden_rules, is_join
  ) values (
    v_occ.studio_id, p_occurrence_id, p_member_id, v_status, p_source,
    v_pay, case when v_pay in ('membership','class_pack') then v_membership end,
    -- §2.3: a reason that bypassed nothing was not an override, so it is not
    -- recorded as one.
    case when array_length(v_bypassed, 1) is not null then p_override_reason end,
    case when array_length(v_bypassed, 1) is not null then v_bypassed end,
    v_join
  ) returning id into v_booking_id;

  if v_consume then
    -- §6: the balance is derived from the ledger, never edited in place, and
    -- every row carries balance_after so any point in history is
    -- reconstructable without replaying. balance_after is the member's total
    -- credit balance across every source; the member row lock above makes the
    -- read-then-write safe.
    select coalesce(sum(delta), 0) into v_balance
      from credit_ledger
     where studio_id = v_occ.studio_id
       and member_id = p_member_id;

    insert into credit_ledger (
      studio_id, member_id, membership_id, delta, reason,
      booking_id, balance_after, expires_at, actor_user_id
    )
    select v_occ.studio_id, p_member_id, v_membership, -1, 'booking',
           v_booking_id, v_balance - 1,
           case when ms.expires_on is not null
                then (ms.expires_on + 1)::timestamp at time zone v_tz end,
           v_actor
      from memberships ms
     where ms.id = v_membership
    returning id into v_ledger_id;

    -- credits_remaining is a cache. Written in the same transaction as the
    -- ledger row, never independently of it.
    update memberships
       set credits_remaining = credits_remaining - 1
     where id = v_membership;

    update bookings set credit_entry_id = v_ledger_id where id = v_booking_id;
  end if;

  update class_occurrences
     set booked_count = booked_count + 1
   where id = p_occurrence_id;

  -- §2.3 / §13: every override that actually bypassed a rule is audited with
  -- actor and reason. The booking row carries the same reason (above) so it is
  -- visible without a join to audit_logs.
  if v_override and array_length(v_bypassed, 1) is not null then
    insert into audit_logs (
      studio_id, actor_user_id, action, entity_table, entity_id, after
    ) values (
      v_occ.studio_id, v_actor, 'booking.override', 'bookings', v_booking_id,
      jsonb_build_object(
        'reason',        p_override_reason,
        'rules_bypassed', to_jsonb(v_bypassed),
        'occurrence_id', p_occurrence_id,
        'member_id',     p_member_id,
        'over_capacity', v_occ.booked_count + 1 > v_occ.capacity
      )
    );
  end if;

  -- Decision 30 amendment: a seat that counts toward the headcount may have just
  -- completed a free class's confirm-at total, confirming its provisional free
  -- seats at once. A no-op when the class has none or is still short.
  if v_status in ('booked', 'pending_payment') then
    perform confirm_provisional_seats_run(p_occurrence_id);
  end if;

  -- The caller needs to know it is holding rather than booked, because that is
  -- what decides whether the member is sent to Checkout next.
  return (v_booking_id, v_status, v_pay, null, null)
         ::book_class_result;
end $function$;

CREATE OR REPLACE FUNCTION public.creator_campaign_save(p_studio_id uuid, p_id uuid, p_fields jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  f jsonb; c creator_campaigns%rowtype; v_plan uuid; v_cur char(3);
  v_default_rights text;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  f := creator_campaign_validate_run(p_studio_id, p_fields);

  if p_id is null then
    if nullif(btrim(coalesce(f ->> 'name', '')), '') is null then
      raise exception 'Give the campaign a name.' using errcode = 'PT400';
    end if;
    select coalesce(currency, 'PHP') into v_cur from studios where id = p_studio_id;
    v_default_rights := 'Your posts carry Instagram''s paid partnership or collab label. '
      || (select name from studios where id = p_studio_id)
      || ' may reshare them with credit to you. Your insights are used only to score your entry and are never published.';
    insert into creator_campaigns (studio_id, name, created_by, rights_text)
    values (p_studio_id, btrim(f ->> 'name'), auth.uid(), v_default_rights)
    returning * into c;
  else
    select * into c from creator_campaigns where id = p_id and studio_id = p_studio_id for update;
    if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  end if;

  update creator_campaigns set
    name                = coalesce(nullif(btrim(f ->> 'name'), ''), name),
    free_classes        = coalesce((f ->> 'free_classes')::int, free_classes),
    monthly_cap         = coalesce((f ->> 'monthly_cap')::int, monthly_cap),
    creator_min_bookings = coalesce((f ->> 'creator_min_bookings')::int, creator_min_bookings),
    selection_day       = coalesce((f ->> 'selection_day')::int, selection_day),
    posting_days        = coalesce((f ->> 'posting_days')::int, posting_days),
    insights_days       = coalesce((f ->> 'insights_days')::int, insights_days),
    winners_per_round   = coalesce((f ->> 'winners_per_round')::int, winners_per_round),
    prize_classes       = coalesce((f ->> 'prize_classes')::int, prize_classes),
    prize_validity_days = coalesce((f ->> 'prize_validity_days')::int, prize_validity_days),
    deliverables        = case when f ? 'deliverables'
                               then array(select jsonb_array_elements_text(f -> 'deliverables')) else deliverables end,
    judge_user_ids      = case when f ? 'judge_user_ids'
                               then array(select (x)::uuid from jsonb_array_elements_text(f -> 'judge_user_ids') x)
                               else judge_user_ids end,
    rubric              = case when f ? 'rubric' then f -> 'rubric' else rubric end,
    rights_text         = case when f ? 'rights_text' then nullif(btrim(f ->> 'rights_text'), '') else rights_text end,
    not_selected_promo_id = case when f ? 'not_selected_promo_id'
                                 then nullif(f ->> 'not_selected_promo_id', '')::uuid else not_selected_promo_id end,
    updated_at          = now()
  where id = c.id
  returning * into c;

  -- Reform: the owner judges by default.
  if p_id is null and cardinality(c.judge_user_ids) = 0 then
    update creator_campaigns set judge_user_ids = array(
      select ss.user_id from studio_staff ss
       where ss.studio_id = p_studio_id and ss.role = 'owner' and ss.status = 'active' and ss.user_id is not null)
     where id = c.id returning * into c;
  end if;

  if c.tryout_plan_id is null then
    select coalesce(currency, 'PHP') into v_cur from studios where id = p_studio_id;
    insert into membership_plans (studio_id, name, description, type, price_cents, currency, credits,
                                  validity_days, visibility, status, restrictions, counts_for_conversion)
    values (p_studio_id, left(c.name || ' tryout', 120),
            'Decision 134: the Creator Collab free class. Granted on invite; books only this campaign''s creator sessions.',
            'class_pack', 0, v_cur, c.free_classes, null, 'hidden', 'active',
            jsonb_build_object('creator_campaign_id', c.id), false)
    returning id into v_plan;
    update creator_campaigns set tryout_plan_id = v_plan where id = c.id returning * into c;
  else
    update membership_plans
       set name = left(c.name || ' tryout', 120), credits = c.free_classes,
           restrictions = coalesce(restrictions, '{}'::jsonb) || jsonb_build_object('creator_campaign_id', c.id),
           updated_at = now()
     where id = c.tryout_plan_id;
  end if;

  -- Decision 134 (c): the prize plan, made and kept in step like the tryout.
  perform creator_prize_plan_run(c.id);

  -- Decision 134 (a): a new minimum reaches every creator session of this
  -- campaign that is scheduled, undecided and still to come, with the 21 (e)
  -- re-latch (clear, then latch only if paid seats already meet it).
  if f ? 'creator_min_bookings' then
    update class_occurrences o
       set minimum_bookings = c.creator_min_bookings,
           flex_reached_minimum_at = case
             when coalesce(occurrence_paid_count_run(o.id), 0) >= c.creator_min_bookings
               then coalesce(o.flex_reached_minimum_at, now()) end,
           updated_at = now()
     where o.creator_campaign_id = c.id and o.status = 'scheduled'
       and o.committed_at is null and o.starts_at > now()
       and o.minimum_bookings is distinct from c.creator_min_bookings;
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), case when p_id is null then 'creator.campaign_created' else 'creator.campaign_updated' end,
          'creator_campaigns', c.id, to_jsonb(c));
  return jsonb_build_object('ok', true, 'id', c.id);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_set_decision(p_applicant_ids uuid[], p_decision text, p_round date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; n int;
begin
  select studio_id into v_studio from creator_applicants where id = p_applicant_ids[1];
  if v_studio is null then raise exception 'No applicants chosen.' using errcode = 'PT400'; end if;
  if not coalesce(is_manager_up(v_studio), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if p_decision is not null and p_decision not in ('winner', 'not_selected', 'withdrawn') then
    raise exception 'Unknown decision.' using errcode = 'PT400';
  end if;
  -- Decision 134 (c): a winner is chosen only with Confirm winners (which grants
  -- the prize), and a winner's decision stays (Withdraw prize ends a prize).
  if p_decision = 'winner' then
    raise exception 'Winners are chosen with Confirm winners on the round page.' using errcode = 'PT409';
  end if;
  if exists (select 1 from creator_applicants w where w.id = any(p_applicant_ids)
               and w.studio_id = v_studio and w.decision = 'winner') then
    raise exception 'A winner''s decision stays. To end a prize, use Withdraw prize.' using errcode = 'PT409';
  end if;
  if p_decision = 'winner' and p_round is null then
    raise exception 'A winner needs the round they won.' using errcode = 'PT400';
  end if;
  update creator_applicants
     set decision = p_decision,
         decision_round = case when p_decision = 'winner' then date_trunc('month', p_round::timestamp)::date end,
         decision_at = case when p_decision is null then null else now() end,
         decision_by = case when p_decision is null then null else auth.uid() end
   where id = any(p_applicant_ids) and studio_id = v_studio;
  get diagnostics n = row_count;
  if p_decision in ('not_selected', 'withdrawn') then
    update memberships ms set status = 'cancelled'
      from creator_applicants a
     where a.id = any(p_applicant_ids) and a.studio_id = v_studio
       and ms.id = a.tryout_membership_id and ms.status in ('active', 'trialing')
       and coalesce(ms.credits_remaining, 0) > 0
       and not exists (select 1 from bookings b where b.membership_id = ms.id
                         and b.status in ('booked', 'pending_payment', 'waitlisted'));
  end if;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (v_studio, auth.uid(), 'creator.decision', 'creator_applicants', null,
          jsonb_build_object('applicants', to_jsonb(p_applicant_ids), 'decision', p_decision, 'round', p_round));
  return jsonb_build_object('ok', true, 'updated', n);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_progress_run(p_applicant_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; v_tz text; v_today date;
  v_att timestamptz; v_session date; v_sel date; v_post_due date; v_ins_due date; v_post_day date;
  p creator_deliverables%rowtype; i creator_deliverables%rowtype; v_status text;
  v_live boolean; v_miss boolean; v_user uuid;
  v_round date; v_win jsonb;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then return null; end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  select timezone into v_tz from studios where id = a.studio_id;
  v_today := (p_now at time zone v_tz)::date;
  select * into p from creator_deliverables where applicant_id = a.id and kind = 'post';
  select * into i from creator_deliverables where applicant_id = a.id and kind = 'insights';

  if a.member_id is not null then
    select max(o.starts_at) into v_att
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
     where b.member_id = a.member_id and b.status = 'attended';
  end if;

  if v_att is not null then
    v_session  := (v_att at time zone v_tz)::date;
    -- The round is the session's month; it closes on selection_day of the next.
    -- Decision 134 (c): a carried-over creator's round (and a winner's) instead.
    v_round    := coalesce(creator_round_of_run(a.id), date_trunc('month', v_session::timestamp)::date);
    v_sel      := (v_round + interval '1 month')::date
                  + (coalesce(c.selection_day, 5) - 1);
    v_post_due := v_session + coalesce(c.posting_days, 7);
    if p.first_submitted_at is not null then
      v_post_day := (p.first_submitted_at at time zone v_tz)::date;
      v_ins_due  := v_post_day + coalesce(c.insights_days, 7);
    end if;
  end if;

  -- Decision 134 (c): a winner's status comes from the prize and its visits.
  if a.decision = 'winner' then v_win := creator_prize_run(a.id, p_now); end if;

  v_status := case
    when a.decision = 'withdrawn' then 'withdrawn'
    when a.decision = 'not_selected' then 'not_selected'
    when a.decision = 'winner' then coalesce(v_win ->> 'status', 'winner')
    when v_att is not null then case
      when i.first_submitted_at is not null then 'insights_in'
      when p.first_submitted_at is not null then case
        when v_today > v_ins_due then 'overdue_insights'
        when v_today = v_post_day then 'posted'
        else 'insights_due' end
      when v_today > v_post_due then 'overdue_post'
      when v_today > v_session then 'post_due'
      else 'attended' end
    end;

  if v_status is null then
    if a.member_id is not null then
      select bool_or(b.status in ('booked', 'pending_payment', 'waitlisted')),
             bool_or(b.status in ('no_show', 'late_cancelled'))
        into v_live, v_miss
        from bookings b
        join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
       where b.member_id = a.member_id;
      select user_id into v_user from members where id = a.member_id;
    end if;
    v_status := case
      when coalesce(v_live, false) then 'booked'
      when coalesce(v_miss, false) then 'no_show'
      when v_user is not null then 'signed_in'
      when a.invited_at is not null then 'invited'
      else 'imported' end;
  end if;

  return jsonb_build_object(
    'status', v_status,
    'today', v_today,
    'session_day', v_session,
    'post_due', v_post_due,
    'post_day', v_post_day,
    'insights_due', v_ins_due,
    'selection_date', v_sel,
    'locked', coalesce(v_sel is not null and v_today >= v_sel, false),
    -- Decision 134 (c): the round, where it was carried from, the prize and visits.
    'round', v_round,
    'carried_from', case when a.decision is null and a.round_override is not null
                          and a.round_override = v_round then a.round_override_from end,
    'prize', v_win -> 'prize',
    'visits', coalesce(v_win -> 'visits', '[]'::jsonb),
    'deliverables', to_jsonb(coalesce(c.deliverables, array['reel','feed_post'])),
    'post', case when p.id is null then null else
      jsonb_build_object('id', p.id, 'reel_url', p.reel_url, 'post_url', p.post_url,
        'first_submitted_at', p.first_submitted_at, 'updated_at', p.updated_at,
        'fix_note', p.fix_note, 'fix_requested_at', p.fix_requested_at,
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = p.id)) end,
    'insights', case when i.id is null then null else
      jsonb_build_object('id', i.id, 'views', i.views, 'reach', i.reach, 'likes', i.likes,
        'saves', i.saves, 'shares', i.shares,
        'first_submitted_at', i.first_submitted_at, 'updated_at', i.updated_at,
        'fix_note', i.fix_note, 'fix_requested_at', i.fix_requested_at,
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = i.id)) end);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_submit_post(p_applicant_id uuid, p_reel_url text DEFAULT NULL::text, p_post_url text DEFAULT NULL::text, p_story_path text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; s studios%rowtype; pr jsonb;
  v_list text[]; v_reel text; v_post text; d creator_deliverables%rowtype; v_first boolean;
  v_bytes int; v_story boolean; v_ins_due date; v_sel date;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid()) then
    raise exception 'That is not your creator entry.' using errcode = 'PT403';
  end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  select * into s from studios where id = a.studio_id;
  pr := creator_progress_run(a.id, now());
  if pr ->> 'session_day' is null then
    raise exception 'Your post opens after your creator session.' using errcode = 'PT409', detail = 'creator_not_attended';
  end if;
  if coalesce((pr ->> 'locked')::boolean, false) then
    raise exception 'Submissions for % closed on %.',
      to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'), to_char((pr ->> 'selection_date')::date, 'FMDD FMMonth')
      using errcode = 'PT409', detail = 'creator_locked';
  end if;

  v_list := coalesce(c.deliverables, array['reel','feed_post']);
  v_reel := case when 'reel' = any(v_list) then nullif(btrim(coalesce(p_reel_url, '')), '') end;
  v_post := case when 'feed_post' = any(v_list) then nullif(btrim(coalesce(p_post_url, '')), '') end;
  if ('reel' = any(v_list) and v_reel is null) or ('feed_post' = any(v_list) and v_post is null) then
    raise exception 'Add every link before you submit.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if (v_reel is not null and not creator_link_ok(v_reel)) or (v_post is not null and not creator_link_ok(v_post)) then
    raise exception 'That doesn''t look like an Instagram link.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  if v_reel is not null and v_reel !~* '^https?://' then v_reel := 'https://' || v_reel; end if;
  if v_post is not null and v_post !~* '^https?://' then v_post := 'https://' || v_post; end if;

  select * into d from creator_deliverables where applicant_id = a.id and kind = 'post' for update;
  v_story := 'story' = any(v_list);
  if v_story and nullif(p_story_path, '') is null
     and not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story') then
    raise exception 'Add a screenshot of your story before you submit.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if v_story and nullif(p_story_path, '') is not null then
    v_bytes := creator_upload_check_run(a.id, p_story_path);
  end if;

  v_first := d.id is null or d.first_submitted_at is null;
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url,
                                    first_submitted_at, updated_at)
  values (a.studio_id, a.campaign_id, a.id, 'post', v_reel, v_post, now(), now())
  on conflict (applicant_id, kind) do update
     set reel_url = excluded.reel_url, post_url = excluded.post_url,
         first_submitted_at = coalesce(creator_deliverables.first_submitted_at, excluded.first_submitted_at),
         updated_at = now()
  returning * into d;

  if v_story and nullif(p_story_path, '') is not null
     and not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.storage_path = p_story_path) then
    delete from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story';
    insert into creator_uploads (studio_id, deliverable_id, kind, storage_path, bytes)
    values (a.studio_id, d.id, 'story', p_story_path, v_bytes);
  end if;
  if not v_story then
    delete from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story';
  end if;

  if v_first then
    v_ins_due := studio_today(a.studio_id) + coalesce(c.insights_days, 7);
    v_sel := (pr ->> 'selection_date')::date;
    perform queue_notification(a.studio_id, a.member_id, 'creator_post_received',
      jsonb_build_object(
        'insights_due', to_char(v_ins_due, 'FMDay FMDD FMMonth'),
        'selection_date', to_char(v_sel, 'FMDay FMDD FMMonth'),
        'round_month', to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'Thank you, we have your post. Your insights are due on '
                     || to_char(v_ins_due, 'FMDay FMDD FMMonth') || '.'),
      'creator_post_received:' || a.id);
  end if;
  return creator_progress_run(a.id, now());
end $function$;

CREATE OR REPLACE FUNCTION public.creator_submit_insights(p_applicant_id uuid, p_paths text[], p_views integer DEFAULT NULL::integer, p_reach integer DEFAULT NULL::integer, p_likes integer DEFAULT NULL::integer, p_saves integer DEFAULT NULL::integer, p_shares integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; pr jsonb; d creator_deliverables%rowtype;
  v_paths text[]; v_path text; v_first boolean; v_bytes int; v_sel date;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid()) then
    raise exception 'That is not your creator entry.' using errcode = 'PT403';
  end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  pr := creator_progress_run(a.id, now());
  if pr ->> 'session_day' is null then
    raise exception 'Your insights open after your creator session.' using errcode = 'PT409', detail = 'creator_not_attended';
  end if;
  if coalesce((pr ->> 'locked')::boolean, false) then
    raise exception 'Submissions for % closed on %.',
      to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'), to_char((pr ->> 'selection_date')::date, 'FMDD FMMonth')
      using errcode = 'PT409', detail = 'creator_locked';
  end if;
  if pr -> 'post' ->> 'first_submitted_at' is null then
    raise exception 'Submit your post first, then your insights.' using errcode = 'PT409', detail = 'creator_post_first';
  end if;

  select array_agg(distinct x) into v_paths from unnest(coalesce(p_paths, array[]::text[])) x where nullif(x, '') is not null;
  if coalesce(cardinality(v_paths), 0) < 1 then
    raise exception 'Add at least one screenshot of your insights.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if cardinality(v_paths) > 4 then
    raise exception 'Up to 4 screenshots.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if coalesce(p_views, 0) < 0 or coalesce(p_reach, 0) < 0 or coalesce(p_likes, 0) < 0
     or coalesce(p_saves, 0) < 0 or coalesce(p_shares, 0) < 0 then
    raise exception 'Numbers are whole numbers, 0 or more.' using errcode = 'PT400', detail = 'creator_bad_number';
  end if;

  select * into d from creator_deliverables where applicant_id = a.id and kind = 'insights' for update;
  v_first := d.id is null or d.first_submitted_at is null;
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, views, reach, likes, saves, shares,
                                    first_submitted_at, updated_at)
  values (a.studio_id, a.campaign_id, a.id, 'insights', p_views, p_reach, p_likes, p_saves, p_shares, now(), now())
  on conflict (applicant_id, kind) do update
     set views = excluded.views, reach = excluded.reach, likes = excluded.likes,
         saves = excluded.saves, shares = excluded.shares,
         first_submitted_at = coalesce(creator_deliverables.first_submitted_at, excluded.first_submitted_at),
         updated_at = now()
  returning * into d;

  delete from creator_uploads u where u.deliverable_id = d.id and not (u.storage_path = any(v_paths));
  foreach v_path in array v_paths loop
    if not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.storage_path = v_path) then
      v_bytes := creator_upload_check_run(a.id, v_path);
      insert into creator_uploads (studio_id, deliverable_id, kind, storage_path, bytes)
      values (a.studio_id, d.id, 'insight', v_path, v_bytes);
    end if;
  end loop;

  if v_first then
    v_sel := (pr ->> 'selection_date')::date;
    perform queue_notification(a.studio_id, a.member_id, 'creator_insights_received',
      jsonb_build_object(
        'selection_date', to_char(v_sel, 'FMDay FMDD FMMonth'),
        'round_month', to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'Thank you, we have your insights. Winners are chosen on '
                     || to_char(v_sel, 'FMDay FMDD FMMonth') || '.'),
      'creator_insights_received:' || a.id);
  end if;
  return creator_progress_run(a.id, now());
end $function$;

CREATE OR REPLACE FUNCTION public.sweep_creator_reminders(p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; pr jsonb; v_today date; v_at timestamptz; v_kind text; v_due date; v_which text;
        v_when text; n int := 0;
begin
  if not is_service_context() then
    raise exception 'the creator reminder sweep is a background job' using errcode = 'PT403';
  end if;
  for r in
    select a.id, a.studio_id, a.member_id, s.timezone, c.deliverables
      from creator_applicants a
      join creator_campaigns c on c.id = a.campaign_id
      join studios s on s.id = a.studio_id
     where c.status <> 'closed' and a.member_id is not null
       and coalesce(a.decision, '') not in ('withdrawn', 'not_selected')
       and exists (select 1 from bookings b
                     join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
                    where b.member_id = a.member_id and b.status = 'attended')
  loop
    v_today := (p_now at time zone r.timezone)::date;
    v_at := quiet_hours_shift((v_today + time '10:00') at time zone r.timezone, r.timezone);
    continue when p_now < v_at;
    pr := creator_progress_run(r.id, p_now);
    continue when coalesce((pr ->> 'locked')::boolean, false);
    v_kind := case when pr ->> 'status' in ('attended', 'post_due') then 'post'
                   when pr ->> 'status' in ('posted', 'insights_due') then 'insights' end;
    continue when v_kind is null;
    v_due := (pr ->> (v_kind || '_due'))::date;
    v_which := case when v_today = v_due - 2 then 'before' when v_today = v_due then 'due' end;
    continue when v_which is null;
    v_when := case v_which when 'due' then 'today' else 'on ' || to_char(v_due, 'FMDay FMDD FMMonth') end;
    if queue_notification(r.studio_id, r.member_id, 'creator_' || v_kind || '_reminder',
         jsonb_build_object(
           'due_when', v_when,
           'due_date', to_char(v_due, 'FMDay FMDD FMMonth'),
           'deliverables_line', creator_deliverables_line(r.deliverables),
           'creator_url', member_portal_url(r.studio_id, '/creator'),
           'push_body', case v_kind when 'post' then 'Your post is due ' else 'Your insights are due ' end
                        || v_when || '.'),
         'creator_' || v_kind || '_reminder:' || r.id || ':' || v_due || ':' || v_which, v_at) is not null then
      n := n + 1;
    end if;
  end loop;

  -- Decision 134 (c): a winner's per-visit Reel. The creator_post_reminder
  -- wording with the visit as the line, two days before its due day and on
  -- it, while the link is not in. Nothing once the prize is withdrawn.
  for r in
    select v.id, v.studio_id, a.member_id, s.timezone, v.due_on, v.class_day, v.class_name
      from creator_visit_reels v
      join creator_applicants a on a.id = v.applicant_id
      join studios s on s.id = v.studio_id
     where v.reel_url is null and a.prize_withdrawn_at is null and a.member_id is not null
       and v.due_on between (p_now at time zone s.timezone)::date and (p_now at time zone s.timezone)::date + 2
  loop
    v_today := (p_now at time zone r.timezone)::date;
    v_at := quiet_hours_shift((v_today + time '10:00') at time zone r.timezone, r.timezone);
    continue when p_now < v_at;
    v_which := case when v_today = r.due_on - 2 then 'before' when v_today = r.due_on then 'due' end;
    continue when v_which is null;
    v_when := case v_which when 'due' then 'today' else 'on ' || to_char(r.due_on, 'FMDay FMDD FMMonth') end;
    if queue_notification(r.studio_id, r.member_id, 'creator_post_reminder',
         jsonb_build_object(
           'due_when', v_when,
           'due_date', to_char(r.due_on, 'FMDay FMDD FMMonth'),
           'deliverables_line', 'your Reel link for your ' || coalesce(r.class_name, 'class') || ' class on '
                                || to_char(r.class_day, 'FMDay FMDD FMMonth'),
           'visit_id', r.id,
           'creator_url', member_portal_url(r.studio_id, '/creator'),
           'push_body', 'Your Reel for ' || coalesce(r.class_name, 'your class') || ' on '
                        || to_char(r.class_day, 'FMDay FMDD FMMonth') || ' is due ' || v_when || '.'),
         'creator_visit_reel_reminder:' || r.id || ':' || v_which, v_at) is not null then
      n := n + 1;
    end if;
  end loop;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.push_templates()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select array[
    'booking_confirmed', 'flex_booking_pending',
    'flex_booking_confirmed', 'free_booking_confirmed',
    'class_cancelled', 'flex_booking_not_confirmed',
    'waitlist_offer', 'class_reminder',
    'credit_expiry', 'membership_expiring',
    'plan_purchased', 'product_order_paid',
    'message_to_studio', 'website_message_to_studio',
    'instructor_late_flex_on', 'instructor_late_flex_off',
    'instructor_late_flex_back_on', 'join_released',
    'auto_renew_reminder', 'auto_renew_failed', 'auto_renew_ended', 'auto_renew_invite',
    'creator_session_pending', 'creator_session_not_running',
    'creator_post_reminder', 'creator_insights_reminder', 'creator_post_received',
    'creator_insights_received', 'creator_fix_requested',
    'creator_winner', 'creator_not_selected', 'creator_prize_withdrawn']
$function$;

CREATE OR REPLACE FUNCTION public.creator_applicant_rows(p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c creator_campaigns%rowtype; v_tz text; out jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = c.studio_id;

  select coalesce(jsonb_agg(row_to_json(x)::jsonb order by x.applied_at desc nulls last, x.name), '[]'::jsonb) into out
  from (
    select a.id, a.name, a.email, a.instagram_handle, a.instagram_raw, a.follower_count, a.sample_link,
           a.collab_style, a.notes, a.applied_at, a.needs_review, a.review_reason, a.invited_at,
           a.invite_count, a.decision, a.decision_round, a.eligibility_override, a.eligibility_reason,
           a.member_id, coalesce(creator_eligible_run(a.id), false) as eligible,
           bk.id as booking_id, bk.status as booking_status, bk.starts_at as session_starts_at,
           bk.class_name as session_name,
           -- Decision 134 (c): the creator's round (carried over or the session's month).
           coalesce((pr.p ->> 'round')::date,
             case when bk.starts_at is not null
                  then date_trunc('month', bk.starts_at at time zone v_tz)::date end) as round,
           (pr.p ->> 'round')::date as judged_round,
           a.round_override, a.round_override_from, a.prize_withdrawn_at, a.prize_withdrawn_note,
           pr.p -> 'prize' as prize, coalesce(pr.p -> 'visits', '[]'::jsonb) as visits,
           (pr.p ->> 'post_due')::date as posting_due,
           (pr.p ->> 'insights_due')::date as insights_due,
           (pr.p ->> 'selection_date')::date as selection_date,
           coalesce((pr.p ->> 'locked')::boolean, false) as locked,
           jsonb_build_object('post', pr.p -> 'post', 'insights', pr.p -> 'insights') as deliverables,
           (select s.score::numeric from creator_scores s
             where s.applicant_id = a.id and s.round = (pr.p ->> 'round')::date) as average_score,
           -- Decision 134 (b): the derived status, one of fourteen.
           pr.p ->> 'status' as status
      from creator_applicants a
      left join lateral (
        select b.id, b.status, o.starts_at, coalesce(o.name, ct.name) as class_name
          from bookings b
          join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
          left join class_types ct on ct.id = o.class_type_id
         where a.member_id is not null and b.member_id = a.member_id and b.status <> 'cancelled'
         order by (b.status in ('booked', 'pending_payment', 'attended', 'no_show')) desc, o.starts_at desc
         limit 1
      ) bk on true
      cross join lateral (select creator_progress_run(a.id, now()) as p) pr
     where a.campaign_id = c.id
  ) x;
  return out;
end $function$;

CREATE OR REPLACE FUNCTION public.creator_campaign_overview(p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c creator_campaigns%rowtype; v_tz text; v_this date; v_next date; rows jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = c.studio_id;
  v_this := date_trunc('month', studio_today(c.studio_id)::timestamp)::date;
  v_next := (v_this + interval '1 month')::date;
  rows := creator_applicant_rows(c.id);
  return jsonb_build_object(
    'campaign', to_jsonb(c),
    'timezone', v_tz,
    'today', studio_today(c.studio_id),
    'round', jsonb_build_object(
      'month', v_this,
      'cap', coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = v_this), c.monthly_cap, 24),
      'taken', creator_round_taken_run(c.id, v_this),
      'selection_date', v_next + (coalesce(c.selection_day, 5) - 1)),
    'next_round', jsonb_build_object(
      'month', v_next,
      'cap', coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = v_next), c.monthly_cap, 24),
      'taken', creator_round_taken_run(c.id, v_next),
      'selection_date', (v_next + interval '1 month')::date + (coalesce(c.selection_day, 5) - 1)),
    -- Decision 134 (c): every round with creators in it, and last month's, newest
    -- first, each with its own page.
    'judging', (select coalesce(jsonb_agg(jsonb_build_object(
         'month', j.month,
         'selection_date', (j.month + interval '1 month')::date + (coalesce(c.selection_day, 5) - 1),
         'closed_at', (select r.closed_at from creator_rounds r where r.campaign_id = c.id and r.month = j.month),
         'in_round', (select count(*) from jsonb_array_elements(rows) x
                       where (x ->> 'judged_round')::date = j.month and x ->> 'decision' is null),
         'insights_in', (select count(*) from jsonb_array_elements(rows) x
                          where (x ->> 'judged_round')::date = j.month and x ->> 'decision' is null
                            and x -> 'deliverables' -> 'insights' ->> 'first_submitted_at' is not null),
         'winners', (select count(*) from creator_applicants w
                       where w.campaign_id = c.id and w.decision = 'winner' and w.decision_round = j.month))
         order by j.month desc), '[]'::jsonb)
       from (select distinct (x ->> 'judged_round')::date as month from jsonb_array_elements(rows) x
              where x ->> 'judged_round' is not null
             union
             select (v_this - interval '1 month')::date) j),
    'funnel', jsonb_build_object(
      'applied', jsonb_array_length(rows),
      'invited', (select count(*) from jsonb_array_elements(rows) r where r ->> 'invited_at' is not null),
      'booked_this_round', (select count(*) from jsonb_array_elements(rows) r
                              where (r ->> 'round')::date = v_this
                                and r ->> 'booking_status' in ('booked', 'pending_payment', 'attended', 'no_show')),
      'attended', (select count(*) from jsonb_array_elements(rows) r where r ->> 'booking_status' = 'attended'),
      'submitted', (select count(*) from jsonb_array_elements(rows) r
                      where r -> 'deliverables' -> 'post' ->> 'first_submitted_at' is not null),
      'insights_in', (select count(*) from jsonb_array_elements(rows) r
                        where r -> 'deliverables' -> 'insights' ->> 'first_submitted_at' is not null),
      -- Decision 134 (b): the funnel counts every status.
      'by_status', (select coalesce(jsonb_object_agg(st, n), '{}'::jsonb)
                      from (select r ->> 'status' as st, count(*) as n
                              from jsonb_array_elements(rows) r group by 1) t),
      'scored', (select count(*) from jsonb_array_elements(rows) r where r ->> 'average_score' is not null),
      'winners_this_round', (select count(*) from creator_applicants a
                               where a.campaign_id = c.id and a.decision = 'winner' and a.decision_round = v_this)),
    'applicants', rows);
end $function$;

-- =============================================================================
-- 6. The three emails (default wording, and Reform's)
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_winner', 'You''re one of {round_month}''s creators!',
'Hi {first_name},

Congratulations! You''re one of our {round_month} creators, and we loved what you made.

Your prize is {prize_classes} classes, valid for {prize_validity_days} days, until {valid_until}. Book any class on the schedule, the same way members do.

One thing we ask: after each class you take with your prize, post one Reel within {posting_days} days and add its link on your creator page. Each visit shows its own due date there.

Book a class: {book_url}

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Congratulations! You''re one of our {round_month} creators, and we loved what you made.</p><p>Your prize is {prize_classes} classes, valid for {prize_validity_days} days, until {valid_until}. Book any class on the schedule, the same way members do.</p><p>One thing we ask: after each class you take with your prize, post one Reel within {posting_days} days and add its link on your creator page. Each visit shows its own due date there.</p><p><a href="{book_url}">Book a class</a></p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (c). To each winner on Confirm winners: the prize, how to book, one Reel per visit.'),
('creator_not_selected', 'Thank you for {round_month}, you''re still in the running',
'Hi {first_name},

Thank you for being part of {round_month}. You weren''t picked this round, but you''re still in the running for {next_month}, with nothing to re-apply for.

Winners are chosen on the {selection_day} of each month, and the next pick is on {next_selection}. Before then you can add a fresh Reel or post on your creator page.

{not_selected_line}Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you for being part of {round_month}. You weren''t picked this round, but you''re still in the running for {next_month}, with nothing to re-apply for.</p><p>Winners are chosen on the {selection_day} of each month, and the next pick is on {next_selection}. Before then you can add a fresh Reel or post on your creator page.</p>{not_selected_html}<p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (c). On Confirm winners, to creators who were eligible (insights in) and not picked; they carry over to the next round.'),
('creator_prize_withdrawn', 'About your {round_month} creator prize',
'Hi {first_name},

We''re writing about your {round_month} creator prize. We''ve had to end it, and here is the note from the studio:

{note_text}

Any class you have already booked stays booked. If you have a question, just reply to this email.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>We''re writing about your {round_month} creator prize. We''ve had to end it, and here is the note from the studio:</p>{note_html}<p>Any class you have already booked stays booked. If you have a question, just reply to this email.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (c). When a manager withdraws a prize; carries the note.')
on conflict (key) do nothing;

-- Reform's own wording and sign-off (members sign off as RPC Studio).
insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, v.key, v.subject, v.body, v.html, v.body
  from studios s
 cross join (values
  ('creator_winner', 'You''re one of {round_month}''s RPC creators!',
'Hi {first_name},

Congratulations! You''re one of our {round_month} creators, and we loved what you made.

Your prize is {prize_classes} classes, valid for {prize_validity_days} days, until {valid_until}. Book any class on the schedule, the same way members do.

One thing we ask: after each class you take with your prize, post one Reel within {posting_days} days and add its link on your creator page. Each visit shows its own due date there.

Book a class: {book_url}

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Congratulations! You''re one of our {round_month} creators, and we loved what you made.</p><p>Your prize is {prize_classes} classes, valid for {prize_validity_days} days, until {valid_until}. Book any class on the schedule, the same way members do.</p><p>One thing we ask: after each class you take with your prize, post one Reel within {posting_days} days and add its link on your creator page. Each visit shows its own due date there.</p><p><a href="{book_url}">Book a class</a></p><p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('creator_not_selected', 'Thank you for {round_month}, you''re still in the running',
'Hi {first_name},

Thank you for being part of {round_month}. You weren''t picked this round, but you''re still in the running for {next_month}, with nothing to re-apply for.

Winners are chosen on the {selection_day} of each month, and the next pick is on {next_selection}. Before then you can add a fresh Reel or post on your creator page.

{not_selected_line}Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Thank you for being part of {round_month}. You weren''t picked this round, but you''re still in the running for {next_month}, with nothing to re-apply for.</p><p>Winners are chosen on the {selection_day} of each month, and the next pick is on {next_selection}. Before then you can add a fresh Reel or post on your creator page.</p>{not_selected_html}<p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('creator_prize_withdrawn', 'About your {round_month} creator prize',
'Hi {first_name},

We''re writing about your {round_month} creator prize. We''ve had to end it, and here is the note from the studio:

{note_text}

Any class you have already booked stays booked. If you have a question, just reply to this email.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>We''re writing about your {round_month} creator prize. We''ve had to end it, and here is the note from the studio:</p>{note_html}<p>Any class you have already booked stays booked. If you have a question, just reply to this email.</p><p>See you at the reformer!🎀</p><p>RPC Studio</p>')
 ) as v(key, subject, body, html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- 7. Every campaign gets its prize plan now (one audit row each)
-- =============================================================================
do $$
declare r record; v uuid;
begin
  for r in select id, studio_id from creator_campaigns where prize_plan_id is null loop
    v := creator_prize_plan_run(r.id);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (r.studio_id, null, 'creator.prize_plan_created', 'membership_plans', v,
            jsonb_build_object('campaign_id', r.id, 'by', 'migration 20260834000000, Decision 134 (c)'));
  end loop;
end $$;

-- =============================================================================
-- 8. Grants: closed by default (by OID). The four staff functions and the
--    creator's Reel submit are authenticated (each guards itself); the rest is
--    internal. The re-issues are create or replace and keep their grants.
-- =============================================================================
do $$
declare r record; n int := 0; m int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('creator_round_of_run', 'creator_next_open_round_run', 'creator_prize_plan_run',
                                'creator_not_selected_line_run', 'creator_prize_run', 'tg_creator_visit_reel',
                                'creator_score', 'creator_leaderboard', 'creator_confirm_winners',
                                'creator_withdraw_prize', 'creator_submit_visit_reel') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
    if r.proname in ('creator_score', 'creator_leaderboard', 'creator_confirm_winners',
                     'creator_withdraw_prize', 'creator_submit_visit_reel') then
      execute format('grant execute on function %s to authenticated', r.sig);
      m := m + 1;
    end if;
  end loop;
  if n <> 11 or m <> 5 then raise exception 'expected 11 functions (5 authenticated), matched % (%)', n, m; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('authenticated', 'creator_round_of_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'creator_prize_plan_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'creator_prize_run(uuid, timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'creator_not_selected_line_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'creator_next_open_round_run(uuid, date)', 'execute')
     or has_function_privilege('anon', 'creator_confirm_winners(uuid, date, uuid[])', 'execute')
     or has_function_privilege('anon', 'creator_submit_visit_reel(uuid, text)', 'execute') then
    raise exception 'a Decision 134 (c) function is reachable by the wrong role';
  end if;
  if not (has_function_privilege('authenticated', 'creator_set_decision(uuid[], text, date)', 'execute')
      and has_function_privilege('authenticated', 'creator_campaign_save(uuid, uuid, jsonb)', 'execute')
      and has_function_privilege('authenticated', 'creator_submit_post(uuid, text, text, text)', 'execute')
      and has_function_privilege('authenticated', 'creator_campaign_overview(uuid)', 'execute')) then
    raise exception 'a re-issued entry point lost its authenticated grant';
  end if;
  if has_function_privilege('authenticated', 'creator_progress_run(uuid, timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'sweep_creator_reminders(timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'push_templates()', 'execute') then
    raise exception 'a re-issued internal is reachable by a client role';
  end if;
  if has_table_privilege('anon', 'creator_scores', 'select')
     or has_table_privilege('authenticated', 'creator_scores', 'insert')
     or has_table_privilege('authenticated', 'creator_visit_reels', 'update') then
    raise exception 'a Decision 134 (c) table is client-writable';
  end if;
  if exists (select 1 from creator_campaigns where prize_plan_id is null) then
    raise exception 'a campaign has no prize plan';
  end if;
  if not ('creator_winner' = any (push_templates()) and 'creator_not_selected' = any (push_templates())
          and 'creator_prize_withdrawn' = any (push_templates())) then
    raise exception 'the Decision 134 (c) push templates are missing';
  end if;
end $$;
