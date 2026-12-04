-- creates: creator_round_taken_run(uuid, date), creator_eligible_run(uuid), creator_campaign_validate_run(uuid, jsonb), creator_campaign_save(uuid, uuid, jsonb), creator_campaign_set_status(uuid, text), creator_round_set_cap(uuid, date, integer), creator_import(uuid, jsonb), creator_invite(uuid[], boolean), creator_set_decision(uuid[], text, date), creator_applicant_update(uuid, jsonb), creator_campaign_overview(uuid), creator_applicant_rows(uuid), set_creator_session(uuid, uuid), creator_session_state(uuid), creator_claim(text), creator_home(uuid), creator_set_followers(uuid, integer)
-- re-issues: book_class(uuid, uuid, booking_source, text, payment_source, uuid), set_occurrence_visibility(uuid, boolean)
-- =============================================================================
-- Decision 134, Build A (Step 27): Creator Collab.
--
-- A year-round creator programme in monthly rounds. Campaigns, rounds with a
-- per-month seat cap, applicants (imported from a CSV, linked to a member row by
-- email), creator sessions (a hidden class tagged to a campaign), a hidden ₱0
-- tryout plan per campaign granted on invite through grant_complimentary_
-- membership, a personal invite link, and the creator_invitation email.
--
-- No new anon function. The invite page signs in through Supabase's own email
-- sign-in; creator_claim and creator_home are authenticated and guarded by
-- auth.uid() with coalesce. The anon list stays sixteen.
--
-- book_class is re-issued byte-faithfully from the live definition with the
-- creator branch (asserted edits); set_occurrence_visibility gains one refusal.
-- =============================================================================

-- =============================================================================
-- 1. Tables
-- =============================================================================
create table if not exists creator_campaigns (
  id                    uuid primary key default gen_random_uuid(),
  studio_id             uuid not null references studios(id) on delete cascade,
  name                  text not null check (char_length(btrim(name)) between 1 and 80),
  status                text not null default 'open' check (status in ('open', 'paused', 'closed')),
  free_classes          int  not null default 1,
  monthly_cap           int  not null default 24,
  selection_day         int  not null default 5,
  posting_days          int  not null default 7,
  insights_days         int  not null default 7,
  winners_per_round     int  not null default 3,
  prize_classes         int  not null default 10,
  prize_validity_days   int  not null default 30,
  deliverables          text[] not null default array['reel', 'feed_post'],
  judge_user_ids        uuid[] not null default '{}',
  rubric                jsonb not null default '[{"key":"content_quality","label":"Content quality","weight":30},{"key":"shows_the_studio","label":"Shows the studio","weight":25},{"key":"fit_and_voice","label":"Fit and voice","weight":20},{"key":"engagement_rate","label":"Engagement rate","weight":15},{"key":"reliability","label":"Reliability","weight":10}]'::jsonb,
  rights_text           text,
  not_selected_promo_id uuid references promo_codes(id) on delete set null,
  tryout_plan_id        uuid references membership_plans(id),
  created_by            uuid,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);
create index if not exists creator_campaigns_studio on creator_campaigns (studio_id);
comment on table creator_campaigns is
  'Decision 134: a Creator Collab campaign. Settings are validated by creator_campaign_validate_run; every read coalesces to the default.';

create table if not exists creator_rounds (
  campaign_id uuid not null references creator_campaigns(id) on delete cascade,
  studio_id   uuid not null references studios(id) on delete cascade,
  month       date not null check (extract(day from month) = 1),
  cap         int check (cap is null or cap >= 1),
  primary key (campaign_id, month)
);
comment on table creator_rounds is
  'Decision 134: one row per campaign month, made on first need. cap null = the campaign''s monthly_cap. book_class locks the row so the cap holds across sessions.';

create table if not exists creator_applicants (
  id                   uuid primary key default gen_random_uuid(),
  studio_id            uuid not null references studios(id) on delete cascade,
  campaign_id          uuid not null references creator_campaigns(id) on delete cascade,
  member_id            uuid references members(id),
  name                 text not null default '',
  email                text,
  instagram_handle     text,
  instagram_raw        text,
  follower_count       int check (follower_count is null or follower_count >= 0),
  sample_link          text,
  collab_style         text,
  notes                text,
  applied_at           timestamptz,
  needs_review         boolean not null default false,
  review_reason        text,
  invited_at           timestamptz,
  invited_by           uuid,
  invite_count         int not null default 0,
  tryout_membership_id uuid references memberships(id),
  decision             text check (decision in ('winner', 'not_selected', 'withdrawn')),
  decision_round       date,
  decision_at          timestamptz,
  decision_by          uuid,
  eligibility_override boolean,
  eligibility_reason   text,
  created_at           timestamptz not null default now(),
  check (decision is distinct from 'winner' or decision_round is not null)
);
create index if not exists creator_applicants_campaign on creator_applicants (campaign_id);
create index if not exists creator_applicants_member on creator_applicants (member_id) where member_id is not null;
create unique index if not exists creator_applicants_email
  on creator_applicants (campaign_id, lower(email)) where email is not null and btrim(email) <> '';
create unique index if not exists creator_applicants_handle
  on creator_applicants (campaign_id, instagram_handle) where instagram_handle is not null;
comment on table creator_applicants is
  'Decision 134: an applicant. Only human decisions are stored (invited, winner with round, not_selected, withdrawn, the eligibility override). Booked, attended, no_show, submitted and scored are derived from bookings (and, from Builds B and C, deliverables and scores).';

create table if not exists creator_invite_tokens (
  token_sha256 text primary key,
  applicant_id uuid not null references creator_applicants(id) on delete cascade,
  studio_id    uuid not null references studios(id) on delete cascade,
  created_at   timestamptz not null default now()
);
comment on table creator_invite_tokens is
  'Decision 134: invite link tokens, hashed. A re-send adds a fresh token; earlier ones keep working while the campaign is open. Server only.';

alter table class_occurrences add column if not exists creator_campaign_id uuid references creator_campaigns(id);
alter table class_occurrences drop constraint if exists class_occurrences_creator_hidden;
alter table class_occurrences add constraint class_occurrences_creator_hidden
  check (creator_campaign_id is null or hidden_from_members);
create index if not exists class_occurrences_creator on class_occurrences (creator_campaign_id, starts_at)
  where creator_campaign_id is not null;
comment on column class_occurrences.creator_campaign_id is
  'Decision 134: a creator session of this campaign. Always hidden_from_members (constraint). Set only through set_creator_session.';

-- RLS and grants. Staff of the studio, manager-up, read the three main tables;
-- every write goes through the definer functions below. Tokens are server only.
alter table creator_campaigns     enable row level security;
alter table creator_rounds        enable row level security;
alter table creator_applicants    enable row level security;
alter table creator_invite_tokens enable row level security;
revoke all on creator_campaigns, creator_rounds, creator_applicants, creator_invite_tokens
  from public, anon, authenticated;
grant select on creator_campaigns, creator_rounds, creator_applicants to authenticated;
grant all on creator_campaigns, creator_rounds, creator_applicants, creator_invite_tokens to service_role;
drop policy if exists creator_campaigns_manager_read on creator_campaigns;
create policy creator_campaigns_manager_read on creator_campaigns for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
drop policy if exists creator_rounds_manager_read on creator_rounds;
create policy creator_rounds_manager_read on creator_rounds for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
drop policy if exists creator_applicants_manager_read on creator_applicants;
create policy creator_applicants_manager_read on creator_applicants for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));

-- =============================================================================
-- 2. Internals
-- =============================================================================

-- Seats taken in a round: live bookings on the campaign's creator sessions that
-- start in that month, in studio time. A late cancel releases its seat (Decision
-- 7); a waitlisted row holds none.
create or replace function creator_round_taken_run(p_campaign_id uuid, p_month date)
returns int language sql stable security definer set search_path = public as $$
  select count(*)::int
    from bookings b
    join class_occurrences o on o.id = b.occurrence_id
    join studios s on s.id = o.studio_id
   where o.creator_campaign_id = p_campaign_id
     and date_trunc('month', o.starts_at at time zone s.timezone)::date = p_month
     and b.status in ('booked', 'attended', 'no_show', 'pending_payment');
$$;

-- Eligible: not withdrawn, not not_selected, never a winner, unless the
-- override says otherwise. A missed seat or an unpicked round changes nothing.
create or replace function creator_eligible_run(p_applicant_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(a.eligibility_override,
                  a.decision is null
                  and not exists (select 1 from creator_applicants w
                                   where w.decision = 'winner'
                                     and w.studio_id = a.studio_id
                                     and ((a.member_id is not null and w.member_id = a.member_id)
                                          or (a.instagram_handle is not null and w.instagram_handle = a.instagram_handle))))
    from creator_applicants a where a.id = p_applicant_id;
$$;

-- Validation of a campaign's settings. Raises PT400 with a sentence; returns
-- the cleaned values. Absent keys keep the campaign's value (or the default).
create or replace function creator_campaign_validate_run(p_studio_id uuid, p_fields jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  f jsonb := coalesce(p_fields, '{}'::jsonb);
  k text; n int; w int; total int := 0; r jsonb; u uuid;
begin
  if f ? 'name' and nullif(btrim(coalesce(f ->> 'name', '')), '') is null then
    raise exception 'Give the campaign a name.' using errcode = 'PT400';
  end if;
  if f ? 'status' and coalesce(f ->> 'status', '') not in ('open', 'paused', 'closed') then
    raise exception 'Status is open, paused or closed.' using errcode = 'PT400';
  end if;
  foreach k in array array['free_classes', 'monthly_cap', 'winners_per_round', 'prize_classes', 'prize_validity_days'] loop
    if f ? k then
      begin n := (f ->> k)::int; exception when others then n := null; end;
      if n is null or n < 1 or n > 1000 then
        raise exception '% must be a whole number of at least 1.', initcap(replace(k, '_', ' ')) using errcode = 'PT400';
      end if;
    end if;
  end loop;
  if f ? 'selection_day' then
    begin n := (f ->> 'selection_day')::int; exception when others then n := null; end;
    if n is null or n < 1 or n > 28 then
      raise exception 'Selection day is a day of the month from 1 to 28.' using errcode = 'PT400';
    end if;
  end if;
  foreach k in array array['posting_days', 'insights_days'] loop
    if f ? k then
      begin n := (f ->> k)::int; exception when others then n := null; end;
      if n is null or n < 1 or n > 60 then
        raise exception 'Deadlines are 1 to 60 days.' using errcode = 'PT400';
      end if;
    end if;
  end loop;
  if f ? 'deliverables' then
    if jsonb_typeof(f -> 'deliverables') <> 'array' or jsonb_array_length(f -> 'deliverables') = 0
       or exists (select 1 from jsonb_array_elements_text(f -> 'deliverables') d
                   where d not in ('reel', 'feed_post', 'story')) then
      raise exception 'Deliverables are one or more of reel, feed post and story.' using errcode = 'PT400';
    end if;
  end if;
  if f ? 'rubric' then
    if jsonb_typeof(f -> 'rubric') <> 'array' or jsonb_array_length(f -> 'rubric') = 0 then
      raise exception 'The rubric needs at least one line.' using errcode = 'PT400';
    end if;
    for r in select * from jsonb_array_elements(f -> 'rubric') loop
      begin w := (r ->> 'weight')::int; exception when others then w := null; end;
      if w is null or w < 1 or nullif(btrim(coalesce(r ->> 'label', '')), '') is null then
        raise exception 'Each rubric line needs a name and a whole-number weight.' using errcode = 'PT400';
      end if;
      total := total + w;
    end loop;
    if total <> 100 then
      raise exception 'Rubric weights must add up to 100 (they add up to %).', total using errcode = 'PT400';
    end if;
  end if;
  if f ? 'judge_user_ids' then
    if jsonb_typeof(f -> 'judge_user_ids') <> 'array' then
      raise exception 'Judges are a list of staff.' using errcode = 'PT400';
    end if;
    for u in select (x)::uuid from jsonb_array_elements_text(f -> 'judge_user_ids') x loop
      if not exists (select 1 from studio_staff ss where ss.studio_id = p_studio_id
                       and ss.user_id = u and ss.status = 'active') then
        raise exception 'Every judge must be active staff of this studio.' using errcode = 'PT400';
      end if;
    end loop;
  end if;
  if nullif(f ->> 'not_selected_promo_id', '') is not null then
    if not exists (select 1 from promo_codes pc where pc.id = (f ->> 'not_selected_promo_id')::uuid
                     and pc.studio_id = p_studio_id) then
      raise exception 'That promo code is not one of this studio''s.' using errcode = 'PT400';
    end if;
  end if;
  return f;
end $$;

-- =============================================================================
-- 3. Staff: campaigns and rounds (manager-up)
-- =============================================================================

-- Create (p_id null) or update a campaign. Creating one also creates its hidden
-- ₱0 tryout plan ("{name} tryout", staff only, the free-class count as credits,
-- no expiry, restricted to the campaign's creator sessions).
create or replace function creator_campaign_save(p_studio_id uuid, p_id uuid, p_fields jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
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

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), case when p_id is null then 'creator.campaign_created' else 'creator.campaign_updated' end,
          'creator_campaigns', c.id, to_jsonb(c));
  return jsonb_build_object('ok', true, 'id', c.id);
end $$;

-- open / paused / closed. Paused stops new invites and new bookings; closed also
-- ends the invite links and the unused tryout credits (expiring today).
create or replace function creator_campaign_set_status(p_campaign_id uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c creator_campaigns%rowtype; n int := 0;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if coalesce(p_status, '') not in ('open', 'paused', 'closed') then
    raise exception 'Status is open, paused or closed.' using errcode = 'PT400';
  end if;
  update creator_campaigns set status = p_status, updated_at = now() where id = c.id;
  if p_status = 'closed' then
    update memberships ms set expires_on = studio_today(c.studio_id)
     where ms.plan_id = c.tryout_plan_id and ms.status in ('active', 'trialing')
       and (ms.expires_on is null or ms.expires_on > studio_today(c.studio_id));
    get diagnostics n = row_count;
  end if;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (c.studio_id, auth.uid(), 'creator.campaign_status', 'creator_campaigns', c.id,
          jsonb_build_object('status', c.status), jsonb_build_object('status', p_status, 'tryouts_ended', n));
  return jsonb_build_object('ok', true, 'status', p_status, 'tryouts_ended', n);
end $$;

-- The cap for this month or next month (studio time). Never below the seats
-- already taken.
create or replace function creator_round_set_cap(p_campaign_id uuid, p_month date, p_cap int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c creator_campaigns%rowtype; v_month date; v_this date; v_taken int;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  v_month := date_trunc('month', p_month::timestamp)::date;
  v_this := date_trunc('month', studio_today(c.studio_id)::timestamp)::date;
  if v_month not in (v_this, (v_this + interval '1 month')::date) then
    raise exception 'Only this month''s and next month''s caps can be changed.' using errcode = 'PT400';
  end if;
  if p_cap is null or p_cap < 1 or p_cap > 1000 then
    raise exception 'The cap must be a whole number of at least 1.' using errcode = 'PT400';
  end if;
  v_taken := creator_round_taken_run(c.id, v_month);
  if p_cap < v_taken then
    raise exception 'That month already has % seats taken; the cap cannot go below that.', v_taken using errcode = 'PT409';
  end if;
  insert into creator_rounds (campaign_id, studio_id, month, cap) values (c.id, c.studio_id, v_month, p_cap)
  on conflict (campaign_id, month) do update set cap = excluded.cap;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(), 'creator.round_cap', 'creator_campaigns', c.id,
          jsonb_build_object('month', v_month, 'cap', p_cap));
  return jsonb_build_object('ok', true, 'month', v_month, 'cap', p_cap);
end $$;

-- =============================================================================
-- 4. Staff: applicants
-- =============================================================================

-- Import rows the app has already parsed and mapped (lib/creator-import.mjs).
-- Each row: name, email, instagram_handle, instagram_raw, sample_link,
-- collab_style, notes, applied_at, needs_review, review_reason. The database
-- re-checks the email and the handle so a row can never skip review. A row
-- matching an applicant already in the campaign by email or handle is skipped,
-- never overwritten, so re-importing the same or a longer export adds only the
-- new rows.
create or replace function creator_import(p_campaign_id uuid, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  c creator_campaigns%rowtype; r jsonb; v_email text; v_handle text; v_member uuid;
  v_review boolean; v_reason text; added int := 0; skipped int := 0; review int := 0;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if jsonb_typeof(coalesce(p_rows, 'null'::jsonb)) <> 'array' then
    raise exception 'Nothing to import.' using errcode = 'PT400';
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    raise exception 'That file has more than 5,000 rows.' using errcode = 'PT400';
  end if;

  for r in select * from jsonb_array_elements(p_rows) loop
    v_email := nullif(lower(btrim(coalesce(r ->> 'email', ''))), '');
    v_handle := nullif(lower(btrim(coalesce(r ->> 'instagram_handle', ''))), '');
    if v_handle is not null and v_handle !~ '^@[a-z0-9._]{1,30}$' then v_handle := null; end if;

    if exists (select 1 from creator_applicants a where a.campaign_id = c.id
                 and ((v_email is not null and lower(a.email) = v_email)
                      or (v_handle is not null and a.instagram_handle = v_handle))) then
      skipped := skipped + 1;
      continue;
    end if;

    v_review := coalesce((r ->> 'needs_review')::boolean, false);
    v_reason := nullif(r ->> 'review_reason', '');
    if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      v_review := true; v_reason := coalesce(v_reason, 'Invalid email');
    end if;
    if v_handle is null then
      v_review := true; v_reason := coalesce(v_reason, 'Missing Instagram handle');
    end if;

    v_member := null;
    if v_email is not null and v_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      select m.id into v_member from members m
       where m.studio_id = c.studio_id and lower(m.email) = v_email and m.deleted_at is null
       limit 1;
    end if;

    insert into creator_applicants (studio_id, campaign_id, member_id, name, email, instagram_handle,
                                    instagram_raw, sample_link, collab_style, notes, applied_at,
                                    needs_review, review_reason)
    values (c.studio_id, c.id, v_member, left(btrim(coalesce(r ->> 'name', '')), 120), v_email, v_handle,
            left(nullif(btrim(coalesce(r ->> 'instagram_raw', '')), ''), 500),
            left(nullif(btrim(coalesce(r ->> 'sample_link', '')), ''), 500),
            left(nullif(btrim(coalesce(r ->> 'collab_style', '')), ''), 200),
            left(nullif(btrim(coalesce(r ->> 'notes', '')), ''), 4000),
            case when nullif(r ->> 'applied_at', '') is not null then (r ->> 'applied_at')::timestamptz end,
            v_review, case when v_review then v_reason end)
    on conflict do nothing;
    if found then
      added := added + 1;
      if v_review then review := review + 1; end if;
    else
      skipped := skipped + 1;
    end if;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(), 'creator.import', 'creator_campaigns', c.id,
          jsonb_build_object('added', added, 'skipped', skipped, 'needs_review', review));
  return jsonb_build_object('ok', true, 'added', added, 'skipped', skipped, 'needs_review', review);
end $$;

-- Invite (or re-send to) applicants. An applicant is invited only while the
-- campaign is open, when eligible and not flagged for review, and with a valid
-- email. The first invite links or creates the member row (a lead, source
-- creator_collab, the Decision 125 pattern) and grants the tryout through
-- grant_complimentary_membership, once ever. Every invite (first or re-send)
-- adds a fresh link token and queues creator_invitation.
create or replace function creator_invite(p_applicant_ids uuid[], p_resend boolean default false)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; v_studio uuid;
  v_member uuid; v_ms uuid; v_token text; v_link text; v_first text;
  sent int := 0; skipped jsonb := '[]'::jsonb; v_reason text;
  v_this date; v_next date; v_sel date;
begin
  select studio_id into v_studio from creator_applicants where id = p_applicant_ids[1];
  if v_studio is null then raise exception 'No applicants chosen.' using errcode = 'PT400'; end if;
  if not coalesce(is_manager_up(v_studio), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;

  for a in select * from creator_applicants where id = any(p_applicant_ids) order by created_at for update loop
    v_reason := null;
    if a.studio_id <> v_studio then v_reason := 'another studio'; end if;
    select * into c from creator_campaigns where id = a.campaign_id;
    if v_reason is null and c.status <> 'open' then v_reason := 'campaign not open'; end if;
    if v_reason is null and a.needs_review then v_reason := 'needs review'; end if;
    if v_reason is null and (a.email is null or a.email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then v_reason := 'no valid email'; end if;
    if v_reason is null and not coalesce(creator_eligible_run(a.id), false) then v_reason := 'not eligible'; end if;
    if v_reason is null and coalesce(p_resend, false) and a.invited_at is null then v_reason := 'not invited yet'; end if;
    if v_reason is null and not coalesce(p_resend, false) and a.invited_at is not null then v_reason := 'already invited'; end if;
    if v_reason is not null then
      skipped := skipped || jsonb_build_object('id', a.id, 'name', a.name, 'reason', v_reason);
      continue;
    end if;

    -- The member row: the one already linked, one with this email, or a new lead.
    v_member := a.member_id;
    if v_member is null then
      select m.id into v_member from members m
       where m.studio_id = a.studio_id and lower(m.email) = lower(a.email) and m.deleted_at is null limit 1;
    end if;
    if v_member is null then
      v_first := coalesce(nullif(split_part(btrim(a.name), ' ', 1), ''), 'Creator');
      insert into members (studio_id, first_name, last_name, email, status, source)
      values (a.studio_id, v_first, coalesce(name_last_part(btrim(a.name)), ''), lower(a.email), 'lead', 'creator_collab')
      returning id into v_member;
    end if;

    -- The tryout, once ever.
    v_ms := a.tryout_membership_id;
    if v_ms is null then
      v_ms := (grant_complimentary_membership(v_member, c.tryout_plan_id, null, 'Creator Collab invite') ->> 'membership_id')::uuid;
    end if;

    update creator_applicants
       set member_id = v_member, tryout_membership_id = v_ms,
           invited_at = coalesce(invited_at, now()), invited_by = coalesce(invited_by, auth.uid()),
           invite_count = invite_count + 1
     where id = a.id;

    v_token := encode(gen_random_bytes(24), 'hex');
    insert into creator_invite_tokens (token_sha256, applicant_id, studio_id)
    values (encode(digest(v_token, 'sha256'), 'hex'), a.id, a.studio_id);
    v_link := member_portal_url(a.studio_id, '/creator/' || v_token);

    v_this := date_trunc('month', studio_today(a.studio_id)::timestamp)::date;
    v_next := (v_this + interval '1 month')::date;
    v_sel  := v_next + (coalesce(c.selection_day, 5) - 1);
    perform queue_notification(a.studio_id, v_member, 'creator_invitation',
      jsonb_build_object(
        'campaign_name', c.name,
        'invite_url', v_link,
        'rights', coalesce(c.rights_text, ''),
        'cap', coalesce(c.monthly_cap, 24),
        'posting_days', coalesce(c.posting_days, 7),
        'winners', coalesce(c.winners_per_round, 3),
        'prize_classes', coalesce(c.prize_classes, 10),
        'selection_day', coalesce(c.selection_day, 5),
        'month', trim(to_char(v_this, 'FMMonth')),
        'next_month', trim(to_char(v_next, 'FMMonth')),
        'selection_date', trim(to_char(v_sel, 'FMDD FMMonth'))),
      'creator_invitation:' || a.id::text || ':' || (a.invite_count + 1)::text);
    sent := sent + 1;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (v_studio, auth.uid(), case when coalesce(p_resend, false) then 'creator.invite_resent' else 'creator.invited' end,
          'creator_applicants', null,
          jsonb_build_object('applicants', to_jsonb(p_applicant_ids), 'sent', sent, 'skipped', skipped));
  return jsonb_build_object('ok', true, 'sent', sent, 'skipped', skipped);
end $$;

-- Human decisions. 'winner' needs its round; null clears. Marking not selected
-- or withdrawn ends an unused tryout credit (cancelled), so it cannot be booked.
create or replace function creator_set_decision(p_applicant_ids uuid[], p_decision text, p_round date default null)
returns jsonb language plpgsql security definer set search_path = public as $$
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
end $$;

-- Staff edits to one row: follower count, handle, email, name, the review flag
-- and the eligibility override (with its reason).
create or replace function creator_applicant_update(p_applicant_id uuid, p_fields jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a creator_applicants%rowtype; f jsonb := coalesce(p_fields, '{}'::jsonb); v_handle text; v_fc int;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then raise exception 'No such applicant.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(a.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if f ? 'instagram_handle' then
    v_handle := nullif(lower(btrim(f ->> 'instagram_handle')), '');
    if v_handle is not null and left(v_handle, 1) <> '@' then v_handle := '@' || v_handle; end if;
    if v_handle is not null and v_handle !~ '^@[a-z0-9._]{1,30}$' then
      raise exception 'That is not an Instagram handle.' using errcode = 'PT400';
    end if;
  end if;
  if f ? 'email' and nullif(btrim(f ->> 'email'), '') is not null
     and btrim(f ->> 'email') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'That email does not look right.' using errcode = 'PT400';
  end if;
  if f ? 'follower_count' and nullif(f ->> 'follower_count', '') is not null then
    begin v_fc := (f ->> 'follower_count')::int; exception when others then v_fc := -1; end;
    if v_fc < 0 then raise exception 'Followers is a whole number.' using errcode = 'PT400'; end if;
  end if;
  if f ? 'eligibility_override' and f -> 'eligibility_override' <> 'null'::jsonb
     and nullif(btrim(coalesce(f ->> 'eligibility_reason', '')), '') is null then
    raise exception 'Give a reason for the eligibility override.' using errcode = 'PT400';
  end if;
  update creator_applicants set
    name = case when f ? 'name' then left(btrim(coalesce(f ->> 'name', '')), 120) else name end,
    email = case when f ? 'email' then nullif(lower(btrim(f ->> 'email')), '') else email end,
    instagram_handle = case when f ? 'instagram_handle' then v_handle else instagram_handle end,
    follower_count = case when f ? 'follower_count' then nullif(f ->> 'follower_count', '')::int else follower_count end,
    needs_review = case when f ? 'needs_review' then coalesce((f ->> 'needs_review')::boolean, false) else needs_review end,
    review_reason = case when f ? 'needs_review' and not coalesce((f ->> 'needs_review')::boolean, false) then null
                         when f ? 'review_reason' then nullif(btrim(f ->> 'review_reason'), '') else review_reason end,
    eligibility_override = case when f ? 'eligibility_override'
                                then (case when f -> 'eligibility_override' = 'null'::jsonb then null
                                           else (f ->> 'eligibility_override')::boolean end)
                                else eligibility_override end,
    eligibility_reason = case when f ? 'eligibility_override'
                              then (case when f -> 'eligibility_override' = 'null'::jsonb then null
                                         else btrim(f ->> 'eligibility_reason') end)
                              else eligibility_reason end
  where id = a.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (a.studio_id, auth.uid(), 'creator.applicant_updated', 'creator_applicants', a.id, to_jsonb(a), f);
  return jsonb_build_object('ok', true);
end $$;

-- The applicant table with every derived column. Booking state comes from the
-- applicant's member's bookings on this campaign's creator sessions: the live
-- one if any, else the latest. Attendance is the roster check-in (attended).
create or replace function creator_applicant_rows(p_campaign_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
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
           case when bk.starts_at is not null
                then date_trunc('month', bk.starts_at at time zone v_tz)::date end as round,
           case when bk.status = 'attended'
                then ((bk.starts_at at time zone v_tz)::date + coalesce(c.posting_days, 7)) end as posting_due,
           null::jsonb as deliverables,
           null::numeric as average_score,
           case
             when a.decision = 'withdrawn' then 'withdrawn'
             when a.decision = 'not_selected' then 'not_selected'
             when a.decision = 'winner' then 'winner'
             when bk.status = 'attended' then 'attended'
             when bk.status = 'no_show' then 'no_show'
             when bk.status in ('booked', 'pending_payment') then 'booked'
             when bk.status = 'waitlisted' then 'waitlisted'
             when bk.status = 'late_cancelled' then 'late_cancelled'
             when a.invited_at is not null then 'invited'
             else 'applied'
           end as status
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
     where a.campaign_id = c.id
  ) x;
  return out;
end $$;

-- The campaign page header: the current round and the funnel.
create or replace function creator_campaign_overview(p_campaign_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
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
    'funnel', jsonb_build_object(
      'applied', jsonb_array_length(rows),
      'invited', (select count(*) from jsonb_array_elements(rows) r where r ->> 'invited_at' is not null),
      'booked_this_round', (select count(*) from jsonb_array_elements(rows) r
                              where (r ->> 'round')::date = v_this
                                and r ->> 'booking_status' in ('booked', 'pending_payment', 'attended', 'no_show')),
      'attended', (select count(*) from jsonb_array_elements(rows) r where r ->> 'booking_status' = 'attended'),
      'submitted', 0,
      'scored', 0,
      'winners_this_round', (select count(*) from creator_applicants a
                               where a.campaign_id = c.id and a.decision = 'winner' and a.decision_round = v_this)),
    'applicants', rows);
end $$;

-- =============================================================================
-- 5. Staff: the Creator session switch
-- =============================================================================
-- On: only on a class with no bookings (any status other than cancelled), not a
-- private, not cancelled, not started; the campaign must be this studio's and
-- not closed. Off: only while it has no creator bookings that are not
-- cancelled; the class goes back on the member side.
create or replace function set_creator_session(p_occurrence_id uuid, p_campaign_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o class_occurrences%rowtype; c creator_campaigns%rowtype;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'No such class.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'Only owners and managers make a class a creator session.' using errcode = 'PT403';
  end if;
  if p_campaign_id is not null then
    select * into c from creator_campaigns where id = p_campaign_id and studio_id = o.studio_id;
    if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
    if c.status = 'closed' then raise exception 'That campaign is closed.' using errcode = 'PT409'; end if;
    if coalesce(o.is_private, false) then
      raise exception 'A private session cannot be a creator session.' using errcode = 'PT409';
    end if;
    if o.status <> 'scheduled' or o.starts_at <= now() then
      raise exception 'Only a class still to come can be a creator session.' using errcode = 'PT409';
    end if;
    if o.creator_campaign_id is distinct from p_campaign_id
       and exists (select 1 from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled') then
      raise exception 'This class has bookings. A creator session must start empty.' using errcode = 'PT409';
    end if;
    update class_occurrences set creator_campaign_id = p_campaign_id, hidden_from_members = true, updated_at = now()
     where id = o.id;
  else
    if o.creator_campaign_id is null then
      return jsonb_build_object('ok', true, 'creator_campaign_id', null);
    end if;
    if exists (select 1 from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled') then
      raise exception 'Creators are booked on this class. It stays a creator session while they are.' using errcode = 'PT409';
    end if;
    update class_occurrences set creator_campaign_id = null,
           hidden_from_members = coalesce(is_private, false), updated_at = now()
     where id = o.id;
  end if;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'occurrence.creator_session', 'class_occurrences', o.id,
          jsonb_build_object('creator_campaign_id', o.creator_campaign_id),
          jsonb_build_object('creator_campaign_id', p_campaign_id));
  return jsonb_build_object('ok', true, 'creator_campaign_id', p_campaign_id);
end $$;

-- What the schedule popup needs: the class's campaign, the studio's campaigns
-- that are not closed, and whether it can be switched now. Null when the studio
-- has no campaign (the card then does not show).
create or replace function creator_session_state(p_occurrence_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare o class_occurrences%rowtype; v_camps jsonb; v_bookings int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return null; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then return null; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'status', c.status) order by c.created_at), '[]'::jsonb)
    into v_camps from creator_campaigns c
   where c.studio_id = o.studio_id and (c.status <> 'closed' or c.id = o.creator_campaign_id);
  if jsonb_array_length(v_camps) = 0 then return null; end if;
  select count(*) into v_bookings from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled';
  return jsonb_build_object('creator_campaign_id', o.creator_campaign_id, 'campaigns', v_camps,
                            'bookings', v_bookings, 'is_private', coalesce(o.is_private, false));
end $$;

-- =============================================================================
-- 6. The creator (authenticated, own rows only)
-- =============================================================================

-- Bind an invite link to the signed-in person. The token must be live (campaign
-- open or paused) and the applicant's email must be the signed-in email. The
-- auth callback has already linked the member row by email (claim_member_by_
-- email); if it has not, this links it, never over another login.
create or replace function creator_claim(p_token text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare a creator_applicants%rowtype; c creator_campaigns%rowtype; v_email text; m members%rowtype;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'reason', 'not_signed_in');
  end if;
  select a2.* into a from creator_invite_tokens t join creator_applicants a2 on a2.id = t.applicant_id
   where t.token_sha256 = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if not found then return jsonb_build_object('ok', false, 'reason', 'unknown'); end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  if c.status = 'closed' then return jsonb_build_object('ok', false, 'reason', 'closed'); end if;
  select lower(email) into v_email from auth.users where id = auth.uid();
  if not coalesce(lower(a.email) = v_email, false) then
    return jsonb_build_object('ok', false, 'reason', 'other_email');
  end if;
  select * into m from members where id = a.member_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'unknown'); end if;
  if m.user_id is null then
    update members set user_id = auth.uid() where id = m.id and user_id is null;
  elsif not coalesce(m.user_id = auth.uid(), false) then
    return jsonb_build_object('ok', false, 'reason', 'other_login');
  end if;
  return jsonb_build_object('ok', true, 'campaign_id', c.id);
end $$;

-- The /creator view for the signed-in member at this studio: every campaign
-- (open or paused) they were invited to, with this month's and next month's
-- sessions, seats left, their booking, credits left and the waiver.
create or replace function creator_home(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  m members%rowtype; v_tz text; v_tf text; v_today date; v_this date; v_next date;
  v_set studio_settings%rowtype; out jsonb; v_waiver boolean;
begin
  if auth.uid() is null then return null; end if;
  select * into m from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null limit 1;
  if not found then return jsonb_build_object('campaigns', '[]'::jsonb); end if;
  select timezone into v_tz from studios where id = p_studio_id;
  select * into v_set from studio_settings where studio_id = p_studio_id;
  v_tf := coalesce(v_set.time_format, '12h');
  v_today := studio_today(p_studio_id);
  v_this := date_trunc('month', v_today::timestamp)::date;
  v_next := (v_this + interval '1 month')::date;
  v_waiver := coalesce(v_set.require_waiver, false) and m.waiver_signed_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'applicant_id', a.id,
    'campaign_id', c.id,
    'campaign_name', c.name,
    'status', c.status,
    'rights', c.rights_text,
    'follower_count', a.follower_count,
    'posting_days', coalesce(c.posting_days, 7),
    'insights_days', coalesce(c.insights_days, 7),
    'selection_day', coalesce(c.selection_day, 5),
    'deliverables', to_jsonb(c.deliverables),
    'credits_left', coalesce((select ms.credits_remaining from memberships ms
                               where ms.id = a.tryout_membership_id and ms.status in ('active', 'trialing')
                                 and (ms.expires_on is null or ms.expires_on >= v_today)), 0),
    'decision', a.decision,
    'rounds', (select jsonb_agg(jsonb_build_object(
                  'month', rm.month,
                  'cap', coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = rm.month), c.monthly_cap, 24),
                  'taken', creator_round_taken_run(c.id, rm.month),
                  'opens_on', (rm.month - interval '1 month')::date) order by rm.month)
                 from (values (v_this), (v_next), ((v_next + interval '1 month')::date)) rm(month)),
    'sessions', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', o.id, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
                    'name', coalesce(o.name, ct.name),
                    'instructor', i.display_name,
                    'seats_left', greatest(o.capacity - o.booked_count, 0),
                    'month', date_trunc('month', o.starts_at at time zone v_tz)::date) order by o.starts_at), '[]'::jsonb)
                   from class_occurrences o
                   left join class_types ct on ct.id = o.class_type_id
                   left join instructors i on i.id = o.instructor_id
                  where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > now()
                    and date_trunc('month', o.starts_at at time zone v_tz)::date in (v_this, v_next)),
    'booking', (select jsonb_build_object('id', b.id, 'occurrence_id', o.id, 'status', b.status,
                                          'starts_at', o.starts_at, 'ends_at', o.ends_at,
                                          'name', coalesce(o.name, ct.name))
                  from bookings b
                  join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = c.id
                  left join class_types ct on ct.id = o.class_type_id
                 where b.member_id = m.id and b.status <> 'cancelled'
                 order by (b.status in ('booked', 'pending_payment', 'waitlisted')) desc, o.starts_at desc
                 limit 1)
  ) order by a.invited_at desc), '[]'::jsonb) into out
    from creator_applicants a
    join creator_campaigns c on c.id = a.campaign_id
   where a.member_id = m.id and a.invited_at is not null and c.status in ('open', 'paused')
     and coalesce(a.decision, '') <> 'withdrawn';

  return jsonb_build_object('campaigns', out, 'timezone', v_tz, 'time_format', v_tf,
                            'today', v_today, 'first_name', m.first_name,
                            'member_id', m.id, 'waiver_needed', v_waiver);
end $$;

-- The creator enters or confirms their follower count. Own applicant only.
create or replace function creator_set_followers(p_applicant_id uuid, p_count int)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if p_count is null or p_count < 0 or p_count > 1000000000 then
    raise exception 'Followers is a whole number.' using errcode = 'PT400';
  end if;
  update creator_applicants a set follower_count = p_count
   where a.id = p_applicant_id
     and exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid());
  if not found then raise exception 'Not your entry.' using errcode = 'PT403'; end if;
  return jsonb_build_object('ok', true, 'follower_count', p_count);
end $$;

-- =============================================================================
-- 7. Re-issues (live definitions, asserted edits)
-- =============================================================================
-- re-issue: book_class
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
      v_cand_creator := coalesce(v_cand.restrictions ->> 'creator_campaign_id',
                                 (select c.id::text from creator_campaigns c
                                   where c.tryout_plan_id = v_cand.plan_id limit 1));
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
  if v_member.status = 'lead' and v_pay <> 'drop_in' and v_creator is null then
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

-- re-issue: set_occurrence_visibility
CREATE OR REPLACE FUNCTION public.set_occurrence_visibility(p_occurrence_id uuid, p_visible boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_class'); end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers hide a class from members' using errcode = 'PT403';
  end if;
  -- Decision 116: a private is hidden by definition and can never be unhidden.
  if coalesce(o.is_private, false) and coalesce(p_visible, true) then
    raise exception 'a private session stays hidden from other members' using errcode = 'PT409';
  end if;
  -- Decision 134: a creator session stays hidden; switch it back first.
  if o.creator_campaign_id is not null and coalesce(p_visible, true) then
    raise exception 'a creator session stays hidden from members; switch off Creator session first'
      using errcode = 'PT409';
  end if;
  update class_occurrences set hidden_from_members = not coalesce(p_visible, true), updated_at = now()
   where id = p_occurrence_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(), 'occurrence.visibility_set', 'class_occurrences', p_occurrence_id,
          jsonb_build_object('hidden_from_members', not coalesce(p_visible, true)));
  return jsonb_build_object('ok', true, 'hidden_from_members', not coalesce(p_visible, true));
end $function$;

-- =============================================================================
-- 8. The creator_invitation email
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_invitation', '{first_name}, you''re invited to {campaign_name}',
'Hi {first_name},

Thank you for applying to {campaign_name}! We would love to have you in for a free class.

Here is how it works. Each month is its own round with {cap} creator seats, first come, first served. Next month''s sessions open on the 1st of this month, so if {month} is full you can book {next_month} straight away.

After your class, post a reel and a feed post within {posting_days} days. We pick {winners} winners for {month} on {selection_date}, and each wins {prize_classes} classes.

Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.

{invite_url}

{rights}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you for applying to {campaign_name}! We would love to have you in for a free class.</p><p>Here is how it works. Each month is its own round with {cap} creator seats, first come, first served. Next month''s sessions open on the 1st of this month, so if {month} is full you can book {next_month} straight away.</p><p>After your class, post a reel and a feed post within {posting_days} days. We pick {winners} winners for {month} on {selection_date}, and each wins {prize_classes} classes.</p><p>Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.</p><p><a href="{invite_url}">Open my creator page</a></p><p>{rights}</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134. Sent when staff invite an applicant to Creator Collab, and again on re-send.')
on conflict (key) do nothing;

-- Reform's own sign-off (members sign off as RPC Studio).
insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, v.key, v.subject, v.body, v.html, v.body
  from studios s
 cross join (values
  ('creator_invitation', '{first_name}, you''re invited to {campaign_name}',
'Hi {first_name},

Thank you for applying to {campaign_name}! We would love to have you at the reformer for a free class.

Here is how it works. Each month is its own round with {cap} creator seats, first come, first served. Next month''s sessions open on the 1st of this month, so if {month} is full you can book {next_month} straight away.

After your class, post a reel and a feed post within {posting_days} days. We pick {winners} winners for {month} on {selection_date}, and each wins {prize_classes} classes.

Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.

{invite_url}

{rights}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Thank you for applying to {campaign_name}! We would love to have you at the reformer for a free class.</p><p>Here is how it works. Each month is its own round with {cap} creator seats, first come, first served. Next month''s sessions open on the 1st of this month, so if {month} is full you can book {next_month} straight away.</p><p>After your class, post a reel and a feed post within {posting_days} days. We pick {winners} winners for {month} on {selection_date}, and each wins {prize_classes} classes.</p><p>Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.</p><p><a href="{invite_url}">Open my creator page</a></p><p>{rights}</p><p>See you at the reformer!🎀</p><p>RPC Studio</p>')
 ) as v(key, subject, body, html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- 9. Grants: internals closed by OID; staff and creator functions
--    authenticated (each guards itself); no anon surface
-- =============================================================================
do $$
declare r record; n int := 0; m int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('creator_round_taken_run', 'creator_eligible_run', 'creator_campaign_validate_run',
                                'creator_campaign_save', 'creator_campaign_set_status', 'creator_round_set_cap',
                                'creator_import', 'creator_invite', 'creator_set_decision', 'creator_applicant_update',
                                'creator_campaign_overview', 'creator_applicant_rows', 'set_creator_session',
                                'creator_session_state', 'creator_claim', 'creator_home', 'creator_set_followers') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
    if r.proname not in ('creator_round_taken_run', 'creator_eligible_run', 'creator_campaign_validate_run') then
      execute format('grant execute on function %s to authenticated', r.sig);
      m := m + 1;
    end if;
  end loop;
  if n <> 17 or m <> 14 then raise exception 'expected 17 functions (14 authenticated), matched % (%)', n, m; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('authenticated', 'creator_round_taken_run(uuid, date)', 'execute')
     or has_function_privilege('authenticated', 'creator_eligible_run(uuid)', 'execute')
     or has_function_privilege('anon', 'creator_home(uuid)', 'execute')
     or has_function_privilege('anon', 'creator_claim(text)', 'execute') then
    raise exception 'a Decision 134 function is reachable by the wrong role';
  end if;
  if has_table_privilege('authenticated', 'creator_invite_tokens', 'select')
     or has_table_privilege('anon', 'creator_applicants', 'select') then
    raise exception 'a Decision 134 table is client-readable';
  end if;
  if not has_function_privilege('authenticated', 'book_class(uuid, uuid, booking_source, text, payment_source, uuid)', 'execute') then
    raise exception 'book_class lost its authenticated grant';
  end if;
end $$;
