-- creates: member_is_creator_only(uuid), creator_applicant_is_mine(uuid), creator_deliverable_is_mine(uuid), creator_upload_path_is_mine(text), creator_link_ok(text), creator_deliverables_line(text[]), creator_progress_run(uuid, timestamptz), creator_status_run(uuid, timestamptz), creator_upload_check_run(uuid, text), creator_submit_post(uuid, text, text, text), creator_submit_insights(uuid, text[], integer, integer, integer, integer, integer), creator_request_fix(uuid, text, text), sweep_creator_reminders(timestamptz), tg_creator_joins_as_member()
-- re-issues: member_plan_overview(uuid), dashboard_kpis(uuid), dashboard_health(uuid), dashboard_tasks(uuid), dashboard_facts(uuid, text, date, uuid), member_health(uuid), refresh_studio_health(uuid), retention_board(uuid), retention_outcomes(uuid), campaign_audience(uuid, jsonb), campaign_audience_for(uuid, uuid, timestamptz), convert_keep_sweep(uuid, timestamptz), growth_insights(uuid, date), generate_morning_brief(uuid, date), queue_challenge_opening(uuid), members_list(uuid, text, text, text, integer), dashboard_free_first_kpi(uuid), dashboard_free_first_members(uuid), dashboard_guest_kpi(uuid), guest_pass_report(uuid), free_first_report(uuid), notification_wanted(uuid, text), push_templates(), guard_member_self_update(), creator_applicant_rows(uuid), creator_campaign_overview(uuid), creator_home(uuid)
--
-- Step 30, Decision 134 (b): creator deliverables, reminders, insights, and
-- creators are not members.
--   * creator_deliverables (one row per applicant and step, post or insights)
--     and creator_uploads (one row per screenshot), read by the creator and by
--     staff of the studio; written only through the functions below.
--   * The private creator-uploads bucket: {studio}/{campaign}/{applicant}/,
--     1 MB, jpeg/png/webp. The creator uploads browser to bucket (migration 329).
--   * creator_progress_run / creator_status_run: the derived status (fourteen
--     values), due days in studio time, the selection-day lock.
--   * creator_submit_post / creator_submit_insights (the creator's own),
--     creator_request_fix (desk-up, audited), sweep_creator_reminders (in the
--     every-minute studiior-notifications group). Three "is this mine"
--     helpers for the policies (authenticated: they answer only for the caller).
--   * Five templates with Reform's overrides and push twins.
--   * member_is_creator_only, member_plan_overview.creator_only, and every
--     reader in part 6 re-issued with creator-only members left out; the
--     tryout never counts as converted; notification_wanted refuses convert_*,
--     keep_*, challenge_opening and announcement_posted for them.
--   * tg_creator_joins_as_member: a creator's first non-tryout membership
--     makes joined_on today (they count as new from then); the member
--     self-update guard gains its narrow flag for that one column.
-- Every function re-issued below is byte-faithful to its newest definition
-- (pg_get_functiondef of the replayed schema) with asserted edits only.

-- =============================================================================
-- 1. Tables
-- =============================================================================
create table creator_deliverables (
  id                 uuid primary key default gen_random_uuid(),
  studio_id          uuid not null references studios(id),
  campaign_id        uuid not null references creator_campaigns(id),
  applicant_id       uuid not null references creator_applicants(id) on delete cascade,
  kind               text not null check (kind in ('post', 'insights')),
  reel_url           text,
  post_url           text,
  views              int check (views >= 0),
  reach              int check (reach >= 0),
  likes              int check (likes >= 0),
  saves              int check (saves >= 0),
  shares             int check (shares >= 0),
  first_submitted_at timestamptz,
  updated_at         timestamptz not null default now(),
  fix_note           text,
  fix_requested_at   timestamptz,
  fix_requested_by   uuid,
  created_at         timestamptz not null default now(),
  unique (applicant_id, kind)
);
create index creator_deliverables_campaign on creator_deliverables (campaign_id);
comment on table creator_deliverables is
  'Decision 134 (b): what a creator submitted after their session. kind post (the campaign deliverables) or insights. first_submitted_at is kept on every edit.';

create table creator_uploads (
  id             uuid primary key default gen_random_uuid(),
  studio_id      uuid not null references studios(id),
  deliverable_id uuid not null references creator_deliverables(id) on delete cascade,
  kind           text not null check (kind in ('story', 'insight')),
  storage_path   text not null unique,
  bytes          int not null check (bytes between 1 and 1048576),
  uploaded_at    timestamptz not null default now()
);
create index creator_uploads_deliverable on creator_uploads (deliverable_id);
comment on table creator_uploads is
  'Decision 134 (b): one screenshot (a story or an insights screenshot) in the private creator-uploads bucket.';

-- Ownership helpers for the policies below. A creator cannot read
-- creator_applicants (manager-up), so the policies ask a definer helper that
-- answers only "is this mine" for the caller.
create or replace function creator_applicant_is_mine(p_applicant_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from creator_applicants a join members m on m.id = a.member_id
                  where a.id = p_applicant_id and m.user_id = auth.uid());
$$;
create or replace function creator_deliverable_is_mine(p_deliverable_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from creator_deliverables d
                   join creator_applicants a on a.id = d.applicant_id
                   join members m on m.id = a.member_id
                  where d.id = p_deliverable_id and m.user_id = auth.uid());
$$;
create or replace function creator_upload_path_is_mine(p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from creator_applicants a join members m on m.id = a.member_id
                  where a.id::text = (storage.foldername(p_name))[3]
                    and a.campaign_id::text = (storage.foldername(p_name))[2]
                    and a.studio_id::text = (storage.foldername(p_name))[1]
                    and m.user_id = auth.uid());
$$;

alter table creator_deliverables enable row level security;
alter table creator_uploads      enable row level security;
revoke all on creator_deliverables, creator_uploads from public, anon, authenticated;
grant select on creator_deliverables, creator_uploads to authenticated;
grant all on creator_deliverables, creator_uploads to service_role;

create policy creator_deliverables_own_read on creator_deliverables for select to authenticated
  using (creator_applicant_is_mine(applicant_id));
create policy creator_deliverables_staff_read on creator_deliverables for select to authenticated
  using (coalesce(is_desk_up(studio_id), false));
create policy creator_uploads_own_read on creator_uploads for select to authenticated
  using (creator_deliverable_is_mine(deliverable_id));
create policy creator_uploads_staff_read on creator_uploads for select to authenticated
  using (coalesce(is_desk_up(studio_id), false));

-- =============================================================================
-- 2. Storage: a private bucket, 1 MB, photos. The creator inserts and reads
--    under {studio}/{campaign}/{applicant}/ for an applicant that is
--    theirs; staff of the studio read the studio prefix. No update, no delete.
-- =============================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('creator-uploads', 'creator-uploads', false, 1048576,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy creator_uploads_member_write on storage.objects for insert to authenticated
  with check (bucket_id = 'creator-uploads' and creator_upload_path_is_mine(name));
create policy creator_uploads_member_read on storage.objects for select to authenticated
  using (bucket_id = 'creator-uploads' and creator_upload_path_is_mine(name));
create policy creator_uploads_staff_read on storage.objects for select to authenticated
  using (bucket_id = 'creator-uploads'
    and coalesce(is_desk_up(((storage.foldername(name))[1])::uuid), false));

-- =============================================================================
-- 3. Creator-only (part 6)
-- =============================================================================
create or replace function member_is_creator_only(p_member_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  -- Decision 134 (b): every membership the member has ever had, live or past,
  -- is a campaign tryout, and there is at least one.
  select coalesce((
    select bool_and(mp.restrictions ->> 'creator_campaign_id' is not null)
      from memberships ms join membership_plans mp on mp.id = ms.plan_id
     where ms.member_id = p_member_id), false);
$$;

create or replace function tg_creator_joins_as_member()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- Decision 134 (b): the first membership on a plan that is not a tryout makes
  -- a creator-only member a member, and they count as new from that day.
  if coalesce((select mp.restrictions ->> 'creator_campaign_id' is null
                 from membership_plans mp where mp.id = new.plan_id), false)
     and exists (select 1 from memberships ms where ms.member_id = new.member_id and ms.id <> new.id)
     and not exists (select 1 from memberships ms join membership_plans mp on mp.id = ms.plan_id
                      where ms.member_id = new.member_id and ms.id <> new.id
                        and mp.restrictions ->> 'creator_campaign_id' is null) then
    perform set_config('studiior.creator_joined', '1', true);
    update members set joined_on = studio_today(new.studio_id), updated_at = now()
     where id = new.member_id and joined_on is distinct from studio_today(new.studio_id);
    perform set_config('studiior.creator_joined', '', true);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (new.studio_id, auth.uid(), 'member.creator_joined', 'members', new.member_id,
            jsonb_build_object('joined_on', studio_today(new.studio_id), 'membership_id', new.id,
                               'note', 'first membership that is not a creator tryout, Decision 134 (b)'));
  end if;
  return new;
end $$;

create trigger memberships_creator_joins after insert on memberships
  for each row execute function tg_creator_joins_as_member();

-- =============================================================================
-- 4. Status, links, submissions
-- =============================================================================
create or replace function creator_link_ok(p_url text)
returns boolean language sql immutable set search_path = public as $$
  -- Decision 134 (b): an instagram.com reel (/reel/, /reels/) or post (/p/) link.
  select coalesce(btrim(p_url) ~* '^(https?://)?(www\.)?instagram\.com/(reels?|p)/[A-Za-z0-9_-]+/?([?#].*)?$', false);
$$;

create or replace function creator_deliverables_line(p_list text[])
returns text language sql immutable set search_path = public as $$
  select case
    when n = 0 then 'your post'
    when n = 1 then parts[1]
    else array_to_string(parts[1:n-1], ', ') || ' and ' || parts[n] end
  from (select array_agg(case d when 'reel' then 'your Reel link'
                                when 'feed_post' then 'your feed post link'
                                when 'story' then 'a screenshot of your story' else d end
                         order by o) as parts,
               count(*)::int as n
          from unnest(coalesce(p_list, array['reel','feed_post'])) with ordinality u(d, o)) x;
$$;

create or replace function creator_progress_run(p_applicant_id uuid, p_now timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; v_tz text; v_today date;
  v_att timestamptz; v_session date; v_sel date; v_post_due date; v_ins_due date; v_post_day date;
  p creator_deliverables%rowtype; i creator_deliverables%rowtype; v_status text;
  v_live boolean; v_miss boolean; v_user uuid;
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
    v_sel      := (date_trunc('month', v_session::timestamp) + interval '1 month')::date
                  + (coalesce(c.selection_day, 5) - 1);
    v_post_due := v_session + coalesce(c.posting_days, 7);
    if p.first_submitted_at is not null then
      v_post_day := (p.first_submitted_at at time zone v_tz)::date;
      v_ins_due  := v_post_day + coalesce(c.insights_days, 7);
    end if;
  end if;

  v_status := case
    when a.decision = 'withdrawn' then 'withdrawn'
    when a.decision = 'not_selected' then 'not_selected'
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
end $$;

create or replace function creator_status_run(p_applicant_id uuid, p_now timestamptz default now())
returns text language sql stable security definer set search_path = public as $$
  select creator_progress_run(p_applicant_id, p_now) ->> 'status';
$$;

-- A screenshot path the creator uploaded: under their own prefix, in the
-- bucket, an image under 1 MB. Returns the object's size.
create or replace function creator_upload_check_run(p_applicant_id uuid, p_path text)
returns int language plpgsql stable security definer set search_path = public as $$
declare a creator_applicants%rowtype; v_bytes int;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found or p_path is null
     or left(p_path, length(a.studio_id::text || '/' || a.campaign_id::text || '/' || a.id::text || '/'))
        <> a.studio_id::text || '/' || a.campaign_id::text || '/' || a.id::text || '/' then
    raise exception 'That screenshot is not one of yours.' using errcode = 'PT400', detail = 'creator_bad_upload';
  end if;
  select coalesce((o.metadata ->> 'size')::int, 0) into v_bytes
    from storage.objects o where o.bucket_id = 'creator-uploads' and o.name = p_path;
  if not found then
    raise exception 'That screenshot did not finish uploading. Try it again.' using errcode = 'PT400', detail = 'creator_bad_upload';
  end if;
  if v_bytes < 1 or v_bytes > 1048576 then
    raise exception 'Screenshots must be under 1 MB.' using errcode = 'PT400', detail = 'creator_bad_upload';
  end if;
  return v_bytes;
end $$;

create or replace function creator_submit_post(p_applicant_id uuid, p_reel_url text default null,
                                               p_post_url text default null, p_story_path text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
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
      to_char((pr ->> 'session_day')::date, 'FMMonth'), to_char((pr ->> 'selection_date')::date, 'FMDD FMMonth')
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
        'round_month', to_char((pr ->> 'session_day')::date, 'FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'Thank you, we have your post. Your insights are due on '
                     || to_char(v_ins_due, 'FMDay FMDD FMMonth') || '.'),
      'creator_post_received:' || a.id);
  end if;
  return creator_progress_run(a.id, now());
end $$;

create or replace function creator_submit_insights(p_applicant_id uuid, p_paths text[],
    p_views int default null, p_reach int default null, p_likes int default null,
    p_saves int default null, p_shares int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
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
      to_char((pr ->> 'session_day')::date, 'FMMonth'), to_char((pr ->> 'selection_date')::date, 'FMDD FMMonth')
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
        'round_month', to_char((pr ->> 'session_day')::date, 'FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'Thank you, we have your insights. Winners are chosen on '
                     || to_char(v_sel, 'FMDay FMDD FMMonth') || '.'),
      'creator_insights_received:' || a.id);
  end if;
  return creator_progress_run(a.id, now());
end $$;

create or replace function creator_request_fix(p_applicant_id uuid, p_kind text, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a creator_applicants%rowtype; d creator_deliverables%rowtype; pr jsonb; v_note text; v_step text;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then raise exception 'No such creator.' using errcode = 'PT404'; end if;
  if not coalesce(is_desk_up(a.studio_id), false) then
    raise exception 'Asking for a fix is for staff of the studio.' using errcode = 'PT403';
  end if;
  if p_kind not in ('post', 'insights') then
    raise exception 'A fix is for the post or the insights.' using errcode = 'PT400';
  end if;
  v_note := nullif(btrim(coalesce(p_note, '')), '');
  if v_note is null then raise exception 'Say what needs fixing.' using errcode = 'PT400'; end if;
  if length(v_note) > 1000 then raise exception 'Keep the note under 1,000 characters.' using errcode = 'PT400'; end if;
  select * into d from creator_deliverables where applicant_id = a.id and kind = p_kind for update;
  if d.id is null or d.first_submitted_at is null then
    raise exception 'Nothing has been submitted for that yet.' using errcode = 'PT409';
  end if;
  update creator_deliverables
     set fix_note = v_note, fix_requested_at = now(), fix_requested_by = auth.uid()
   where id = d.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (a.studio_id, auth.uid(), 'creator.fix_requested', 'creator_deliverables', d.id,
          jsonb_build_object('fix_note', d.fix_note, 'fix_requested_at', d.fix_requested_at),
          jsonb_build_object('kind', p_kind, 'fix_note', v_note, 'applicant_id', a.id));
  pr := creator_progress_run(a.id, now());
  v_step := case p_kind when 'post' then 'post' else 'insights' end;
  if a.member_id is not null then
    perform queue_notification(a.studio_id, a.member_id, 'creator_fix_requested',
      jsonb_build_object(
        'step_name', v_step,
        'fix_note_text', v_note,
        'fix_note_html', message_paragraphs_html(v_note),
        'selection_date', to_char((pr ->> 'selection_date')::date, 'FMDay FMDD FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'The studio asked for a small fix to your ' || v_step || '.'),
      'creator_fix_requested:' || d.id || ':' || extract(epoch from now())::bigint);
  end if;
  return pr;
end $$;

-- Reminders: at 10:00 studio time (quiet hours shift it), two days before a
-- due day and on it, only while that step is not in and not locked. The
-- dedupe key (applicant, step, due day, which) makes each one go at most once.
create or replace function sweep_creator_reminders(p_now timestamptz default now())
returns int language plpgsql security definer set search_path = public as $$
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
  return n;
end $$;

do $$
declare j record;
begin
  for j in select jobid from cron.job where jobname = 'studiior-notifications' loop
    perform cron.alter_job(j.jobid, command :=
      'select run_cron_group(array[''send_due_notifications'',''reconcile_notification_sends'',''sweep_inbound_replies'',''sweep_resend_webhooks'',''dispatch_push'',''reconcile_push_sends'',''sweep_late_flex'',''sweep_creator_reminders''])');
  end loop;
end $$;

-- =============================================================================
-- 5. Readers re-issued (part 6) and the creator readers
-- =============================================================================
drop function member_plan_overview(uuid);
CREATE OR REPLACE FUNCTION public.member_plan_overview(p_studio_id uuid)
 RETURNS TABLE(id uuid, first_name text, last_name text, email text, status text, lifetime_visits integer, last_visit_at timestamp with time zone, health_band text, health_reason text, user_id uuid, membership_id uuid, current_plan_name text, plan_type text, membership_status text, expires_on date, credits_remaining integer, had_free_class boolean, has_ever_paid boolean, plan_state text, complimentary boolean, free_stage text, has_unpaid_booking boolean, joined_on date, desk_pay_blocked boolean, reservation_credit_cents integer, reservation_fee_waived boolean, creator_only boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_tz text; v_today date;
  v_cutover constant timestamptz := '2026-11-09 00:00:00+00';
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s members' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios s where s.id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  return query
  with mem as (
    select m.id, m.first_name, m.last_name, m.email, m.status::text as status,
           m.lifetime_visits, m.last_visit_at,
           m.health_band::text as health_band, m.health_reason, m.user_id,
           m.joined_on, m.desk_pay_blocked_at, m.reservation_fee_waived_at
      from members m
     where m.studio_id = p_studio_id and m.status <> 'archived'
       and m.deleted_at is null
  ),
  live as (
    select distinct on (ms.member_id)
           ms.member_id, ms.id as membership_id, ms.status as ms_status,
           ms.expires_on, ms.credits_remaining, mp.name as plan_name, mp.type as plan_type,
           ms.renews_on,
           ms.complimentary,
           (ms.status in ('active','trialing','past_due','frozen')
            and (mp.type = 'recurring'
                 or coalesce(ms.credits_remaining,0) > 0)
            and (ms.expires_on is null or ms.expires_on >= v_today)) as usable
      from memberships ms
      join membership_plans mp on mp.id = ms.plan_id
     where ms.studio_id = p_studio_id and ms.status <> 'cancelled'
     order by ms.member_id,
              (ms.status in ('active','trialing','past_due','frozen')) desc,
              ms.expires_on desc nulls first, ms.created_at desc
  ),
  paid as (
    select distinct member_id from payments
     where studio_id = p_studio_id and status in ('succeeded','partially_refunded')
  ),
  freebie as (
    select distinct guest_member_id as member_id from guest_passes
     where studio_id = p_studio_id
  ),
  comp as (
    select b.member_id,
           bool_or(b.status = 'attended') as any_attended,
           bool_or(b.status = 'booked')   as any_booked,
           bool_or(b.status = 'no_show')  as any_no_show,
           bool_or(b.status = 'late_cancelled'
                   and b.cancelled_at >= v_cutover) as any_late_cancel,
           max(o.starts_at) filter (where b.status = 'no_show') as last_no_show_at
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id
       and b.payment_source = 'comp'
       and b.status in ('booked','attended','no_show','late_cancelled')
     group by b.member_id
  ),
  unpaid as (
    select distinct b.member_id
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id
       and b.payment_source = 'drop_in'
       and b.status in ('booked','pending_payment')
       and o.starts_at > now()
       and not exists (select 1 from payments p
                        where p.booking_id = b.id
                          and p.status in ('succeeded','partially_refunded'))
  ),
  creator as (
    -- Decision 134 (b): every membership ever is a campaign tryout.
    select ms.member_id
      from memberships ms
      join membership_plans mp on mp.id = ms.plan_id
     where ms.studio_id = p_studio_id
     group by ms.member_id
    having bool_and(mp.restrictions ->> 'creator_campaign_id' is not null)
  ),
  rescred as (
    select member_id, sum(amount_cents - used_cents)::int as cents
      from member_credits
     where studio_id = p_studio_id and voided_at is null and amount_cents > used_cents
     group by member_id
  )
  select mem.id, mem.first_name, mem.last_name, mem.email, mem.status,
         mem.lifetime_visits, mem.last_visit_at, mem.health_band, mem.health_reason, mem.user_id,
         live.membership_id, live.plan_name, live.plan_type::text,
         live.ms_status::text, live.expires_on, live.credits_remaining,
         (freebie.member_id is not null) as had_free_class,
         (paid.member_id is not null) as has_ever_paid,
         case
           when coalesce(live.usable, false) then
             case when (case when live.plan_type = 'recurring' then coalesce(live.renews_on, live.expires_on)
                             else live.expires_on end) between v_today and v_today + 2
                  then 'expiring' else 'on_plan' end
           when paid.member_id is not null then 'expired'
           when freebie.member_id is not null then 'free_only'
           else 'none'
         end as plan_state,
         coalesce(live.complimentary, false) as complimentary,
         case
           when comp.any_attended then 'taken'
           when comp.any_booked   then 'booked'
           when comp.any_no_show
                and not exists (
                  select 1 from bookings b2
                  join class_occurrences o2 on o2.id = b2.occurrence_id
                  where b2.member_id = mem.id and b2.studio_id = p_studio_id
                    and b2.status not in ('cancelled','late_cancelled')
                    and o2.starts_at > comp.last_no_show_at
                ) then 'missed'
           when comp.any_late_cancel then 'late_cancel'
           else null
         end as free_stage,
         (unpaid.member_id is not null) as has_unpaid_booking,
         mem.joined_on,
         (mem.desk_pay_blocked_at is not null) as desk_pay_blocked,
         coalesce(rescred.cents, 0) as reservation_credit_cents,
         (mem.reservation_fee_waived_at is not null) as reservation_fee_waived,
         (creator.member_id is not null) as creator_only
    from mem
    left join live    on live.member_id = mem.id
    left join paid    on paid.member_id = mem.id
    left join freebie on freebie.member_id = mem.id
    left join comp    on comp.member_id = mem.id
    left join unpaid  on unpaid.member_id = mem.id
    left join rescred on rescred.member_id = mem.id
    left join creator on creator.member_id = mem.id;
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_kpis(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_currency char(3); v_today date; v_dayname text;
  v_t0 timestamptz; v_t1 timestamptz; v_p0 timestamptz; v_p1 timestamptz;
  v_cards jsonb := '[]'::jsonb;
  v_rev_today bigint; v_rev_prior bigint; v_rev_ever bigint;
  v_bk_today int; v_bk_prior int; v_bk_ever int;
  v_att_num int; v_att_den int; v_att_pnum int; v_att_pden int;
  v_active int; v_attended_30d int; v_joined_m int; v_members_ever int;
  v_at_risk int; v_banded int;
  v_occ_b bigint; v_occ_c bigint; v_occ_pb bigint; v_occ_pc bigint;
  v_months int; v_forecast bigint;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'the dashboard is for owners and managers'
      using errcode = 'PT403';
  end if;
  select s.timezone, s.currency into v_tz, v_currency
    from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;

  v_today := studio_today(p_studio_id);
  select day_start, day_end into v_t0, v_t1 from studio_day_bounds(p_studio_id, v_today);
  select day_start, day_end into v_p0, v_p1 from studio_day_bounds(p_studio_id, v_today - 7);
  v_dayname := 'last ' || trim(to_char(v_today, 'Day'));

  -- 1. Today's revenue -- unchanged figure (studio_revenue_between is the sum of
  -- every succeeded/partially-refunded payment in today's bounds), now opening
  -- the per-payment list whose total is that same number.
  v_rev_today := studio_revenue_between(p_studio_id, v_t0, v_t1);
  v_rev_prior := studio_revenue_between(p_studio_id, v_p0, v_p1);
  select coalesce(sum(p.amount_cents), 0)::bigint into v_rev_ever
    from payments p where p.studio_id = p_studio_id
     and p.status in ('succeeded', 'partially_refunded');

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'revenue_today', 'label', 'Today''s revenue',
    'state', case when v_rev_ever = 0 then 'empty' else 'ok' end,
    'kind', 'money', 'value', v_rev_today, 'currency', v_currency,
    'trend', dashboard_trend(v_rev_today, v_rev_prior, v_dayname),
    'href', '/dashboard/revenue/today',
    'empty_hint', 'Once you take your first payment this shows what came in today, against the same day last week.'));

  -- 2. Today's bookings -- SEATS IN TODAY'S CLASSES (Decision 86), not bookings
  -- made today. The same set the Today's classes list shows: a seat on a
  -- non-cancelled occurrence starting today, held or taken or already attended.
  select count(*) into v_bk_today
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and b.status in ('booked','attended','no_show','pending_payment')
     and o.starts_at >= v_t0 and o.starts_at < v_t1;
  select count(*) into v_bk_prior
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and b.status in ('booked','attended','no_show','pending_payment')
     and o.starts_at >= v_p0 and o.starts_at < v_p1;
  select count(*) into v_bk_ever from bookings b where b.studio_id = p_studio_id;

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'bookings_today', 'label', 'Today''s bookings',
    'state', case when v_bk_ever = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_bk_today,
    'trend', dashboard_trend(v_bk_today, v_bk_prior, v_dayname),
    'href', '/dashboard/classes',
    'empty_hint', 'Seats in today''s classes. Nobody has booked anything yet, so invite your members and this starts moving.'));

  -- 3. Attendance -- of the seats on classes that have ALREADY ENDED today, how
  -- many came. ends_at, not starts_at: a class in progress has nobody to mark
  -- a no-show yet.
  select count(*) filter (where b.status = 'attended'),
         count(*) filter (where b.status in ('attended','no_show','booked'))
    into v_att_num, v_att_den
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_t0 and o.starts_at < v_t1 and o.ends_at <= now();
  select count(*) filter (where b.status = 'attended'),
         count(*) filter (where b.status in ('attended','no_show','booked'))
    into v_att_pnum, v_att_pden
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_p0 and o.starts_at < v_p1;

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'attendance_today', 'label', 'Attendance',
    'sub', 'Turned up, of those booked in',
    'state', case when v_att_den = 0 then 'empty' else 'ok' end,
    'kind', 'percent',
    'value', case when v_att_den = 0 then null else round(100.0 * v_att_num / v_att_den) end,
    'trend', case when v_att_den = 0 or v_att_pden = 0 then null
                  else dashboard_trend(round(100.0 * v_att_num / v_att_den),
                                       round(100.0 * v_att_pnum / v_att_pden), v_dayname) end,
    'href', '/dashboard/classes?ended=1',
    'empty_hint', 'Once a class with people booked into it has ended today, this shows how many of them came.'));

  -- 4. Active members -- WHO CAN BOOK RIGHT NOW (a live plan or classes left),
  -- read from member_plan_overview so the card and the /members can-book filter
  -- cannot disagree. Second line: who came in the last 30 days. Both lines, and
  -- "joined this month", open their own filtered list.
  select
    count(*) filter (where plan_state in ('on_plan','expiring')),
    count(*) filter (where last_visit_at >= now() - interval '30 days'),
    count(*) filter (where joined_on >= date_trunc('month', v_today)::date),
    count(*)
  into v_active, v_attended_30d, v_joined_m, v_members_ever
  from member_plan_overview(p_studio_id) mpo
  -- Decision 97 (b): test accounts are not counted.
  where not exists (select 1 from members tm where tm.id = mpo.id and tm.is_test_account)
    -- Decision 134 (b): creator-only members are not members.
    and not coalesce(mpo.creator_only, false);

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'active_members', 'label', 'Active members',
    'sub', v_attended_30d || ' came in the last 30 days',
    'state', case when v_members_ever = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_active,
    'href', '/members?filter=can_book',
    'links', jsonb_build_array(
      jsonb_build_object('label', v_attended_30d || ' came in the last 30 days',
                         'href', '/members?filter=attended_30d'),
      jsonb_build_object('label', v_joined_m || ' joined this month',
                         'href', '/members?filter=joined_month')),
    'empty_hint', 'Nobody on the books yet. Import your members or add one at the desk, and this counts everyone who can book.'));

  -- 5. Members at risk -- opens the retention board at its at-risk section.
  select count(*) filter (where m.health_band = 'at_risk'),
         count(*) filter (where m.health_band is not null)
    into v_at_risk, v_banded
    from members m where m.studio_id = p_studio_id and m.status <> 'archived' and not m.is_test_account
      and not coalesce(member_is_creator_only(m.id), false);

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'members_at_risk', 'label', 'Members at risk',
    'sub', case when v_at_risk > 0 then 'Needs attention' else null end,
    'state', case when v_banded = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_at_risk,
    'tone', case when v_at_risk > 0 then 'amber' else 'normal' end,
    'href', '/retention#at_risk',
    'empty_hint', 'Health is worked out overnight from each member''s own attendance rhythm. Once there are a few visits between them, anyone slipping shows up here.'));

  -- 6. Average class occupancy -- seats filled over capacity across classes that
  -- RAN in the last 30 days; opens the per-class list, emptiest first.
  select coalesce(sum(o.booked_count),0)::bigint, coalesce(sum(o.capacity),0)::bigint
    into v_occ_b, v_occ_c
    from class_occurrences o
   where o.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_t0 - interval '30 days' and o.starts_at <= least(v_t1, now());
  select coalesce(sum(o.booked_count),0)::bigint, coalesce(sum(o.capacity),0)::bigint
    into v_occ_pb, v_occ_pc
    from class_occurrences o
   where o.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_t0 - interval '60 days' and o.starts_at < v_t0 - interval '30 days';

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'avg_occupancy', 'label', 'Average class occupancy',
    'sub', 'Last 30 days',
    'state', case when v_occ_c = 0 then 'empty' else 'ok' end,
    'kind', 'percent',
    'value', case when v_occ_c = 0 then null else round(100.0 * v_occ_b / v_occ_c) end,
    'trend', case when v_occ_c = 0 or v_occ_pc = 0 then null
                  else dashboard_trend(round(100.0 * v_occ_b / v_occ_c),
                                       round(100.0 * v_occ_pb / v_occ_pc),
                                       'the 30 days before') end,
    'href', '/dashboard/occupancy',
    'empty_hint', 'How full your classes run, averaged over a month. Fills in once classes with bookings have taken place.'));

  -- 7. This month, projected -- unchanged.
  select count(*) into v_months from (
    select 1 from payments p
     where p.studio_id = p_studio_id and p.status in ('succeeded','partially_refunded')
       and coalesce(p.paid_at, p.created_at)
           < (date_trunc('month', v_today)::date::timestamp at time zone v_tz)
     group by date_trunc('month', (coalesce(p.paid_at, p.created_at) at time zone v_tz))
  ) x;

  if v_months >= dashboard_forecast_min_months() then
    v_forecast := dashboard_forecast_cents(p_studio_id);
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'key', 'revenue_forecast', 'label', 'This month, projected',
      'sub', 'From ' || v_months || ' complete months and what is already agreed',
      'state', 'ok', 'kind', 'money', 'value', v_forecast, 'currency', v_currency,
      'href', '/dashboard/revenue', 'forecast', true));
  end if;

  return jsonb_build_object(
    'today', v_today, 'currency', v_currency, 'cards', v_cards,
    'forecast_months_needed', dashboard_forecast_min_months(),
    'forecast_months_have', v_months);
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_health(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_bands jsonb; v_total int; v_banded int; v_computed timestamptz;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'member health is for owners and managers' using errcode = 'PT403';
  end if;

  select count(*), count(*) filter (where health_band is not null), max(health_computed_at)
    into v_total, v_banded, v_computed
    from members where studio_id = p_studio_id and status <> 'archived'
     and not coalesce(is_test_account, false)  -- Decision 97 (c)
     and not coalesce(member_is_creator_only(id), false);  -- Decision 134 (b)

  select jsonb_agg(jsonb_build_object(
           'band', b.band, 'count', coalesce(c.n, 0),
           'href', '/members?band=' || b.band) order by b.ord)
    into v_bands
    from (values ('healthy',1),('new',2),('drifting',3),('at_risk',4),
                 ('insufficient_history',5)) b(band, ord)
    left join (
      select health_band, count(*)::int n from members
       where studio_id = p_studio_id and status <> 'archived' and health_band is not null
         and not coalesce(is_test_account, false)  -- Decision 97 (c)
         and not coalesce(member_is_creator_only(id), false)  -- Decision 134 (b)
       group by 1) c on c.health_band = b.band;

  return jsonb_build_object(
    'state', case when v_total = 0 then 'empty'
                  when v_banded = 0 then 'not_computed' else 'ok' end,
    'bands', v_bands, 'total', v_total, 'banded', v_banded,
    'not_computed', v_total - v_banded,
    'computed_at', v_computed,
    'empty_hint', 'Every member gets a band and a reason in plain words — who is settled, who is slipping, and why. Add or import members and it starts working overnight.',
    'not_computed_hint', 'Nobody has a band yet. Bands are worked out overnight from each member''s own attendance rhythm, so this fills in after the first pass.');
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_tasks(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_today date; v_now timestamptz; v_soon timestamptz;
  v_tasks jsonb := '[]'::jsonb;
  n int; v_unconf jsonb; v_cycle jsonb; r record; v_win int;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'the action centre is for owners and managers'
      using errcode = 'PT403';
  end if;
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;

  v_today := studio_today(p_studio_id);
  select day_start into v_now  from studio_day_bounds(p_studio_id, v_today);
  select day_start into v_soon from studio_day_bounds(p_studio_id, v_today + 7);

  -- 1. A class with people booked and nobody teaching it. Ranked first for
  --    migration 049's reason: a declined card can wait until Thursday, a
  --    7am class with eight people in it cannot.
  select count(*) into n from class_occurrences o
   where o.studio_id = p_studio_id and o.status = 'scheduled'
     and o.staffing = 'open' and o.booked_count > 0
     and o.starts_at >= now() and o.starts_at < v_soon;
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','unstaffed_booked','urgency','urgent','count',n,
      'title', n || case when n = 1 then ' class has people booked and nobody teaching it'
                         else ' classes have people booked and nobody teaching them' end,
      'detail','In the next seven days.',
      'href','/shifts','action','Find cover'));
  end if;

  -- 2. Cover requests nobody has answered. Decision 18: staff always approve,
  --    so an unanswered request is the studio's, not the instructor's.
  select count(*) into n from cover_requests c
   where c.studio_id = p_studio_id and c.status = 'pending';
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','cover_pending',
      'urgency', case when exists (select 1 from cover_requests c2
                                    where c2.studio_id = p_studio_id
                                      and c2.status = 'pending' and c2.escalated_at is not null)
                      then 'urgent' else 'soon' end,
      'count',n,
      'title', n || (case when n = 1 then ' instructor has' else ' instructors have' end)
               || ' asked for cover',
      'detail','Nobody has answered yet.',
      'href','/shifts/cover','action','Answer'));
  end if;

  -- 3. Instructors applying for open shifts. Decision 17 — the shift stays
  --    open until somebody approves, so an unanswered application is a class
  --    still unstaffed with a volunteer already waiting.
  select count(*) into n from shift_applications a
   where a.studio_id = p_studio_id and a.status = 'pending';
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','applications_pending','urgency','soon','count',n,
      'title', n || (case when n = 1 then ' instructor has' else ' instructors have' end)
               || ' applied for an open class',
      'detail','Approving one declines the rest for that class.',
      'href','/shifts','action','Review'));
  end if;

  -- 4. Availability months waiting to be approved. Until somebody does, the
  --    submitted pattern narrows nothing (migration 066).
  select count(*) into n from availability_submissions s
   where s.studio_id = p_studio_id and s.status = 'submitted';
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','availability_to_review','urgency','soon','count',n,
      'title', n || (case when n = 1 then ' availability month is' else ' availability months are' end)
               || ' waiting on you',
      'detail','A submitted month does nothing until it is approved.',
      'href','/availability','action','Review'));
  end if;

  -- 5. This week's unconfirmed classes, composed by unconfirmed_summary() so
  --    the escalation email, /availability and this line cannot phrase the
  --    same fact three slightly different ways.
  v_unconf := unconfirmed_summary(p_studio_id);
  if coalesce((v_unconf ->> 'classes')::int, 0) > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','week_unconfirmed','urgency','soon',
      'count',(v_unconf ->> 'classes')::int,
      'title', v_unconf ->> 'line',
      'detail','They have been asked. Nothing is released.',
      'href','/availability','action','See who'));
  end if;

  -- 6. Money that failed. Decision 4's grace period is running while this sits.
  select count(*) into n from payments p
   where p.studio_id = p_studio_id and p.status = 'failed'
     and p.created_at >= now() - interval '30 days';
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','payments_failed','urgency','urgent','count',n,
      'title', n || (case when n = 1 then ' payment has' else ' payments have' end) || ' failed',
      'detail','In the last thirty days. They cannot book while it stands.',
      'href','/members?filter=payment_failed','action','See who'));
  end if;

  -- 7. Members who have never been invited to the app. Migration 073 made
  --    this group knowable for the first time; before it, nobody could tell
  --    "not asked" from "asked and ignored".
  select count(*) into n from members m
   where m.studio_id = p_studio_id and m.status = 'active' and m.user_id is null
     and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
     and coalesce(m.email, '') <> ''
     and not exists (select 1 from member_invites i where i.member_id = m.id);
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','never_invited','urgency','whenever','count',n,
      'title', n || (case when n = 1 then ' member has' else ' members have' end)
               || ' never been invited to the app',
      'detail','They cannot book for themselves until they are.',
      'href','/members','action','Invite them'));
  end if;

  -- 8. Setup, while it is unfinished. It leaves this list the moment it is
  --    done — a permanent link to a one-time job is clutter every day after
  --    the first, which is why the rail already drops it.
  -- studio_setup_state() returns an OBJECT keyed by item, not an array under
  -- 'items'. Reading it the other way was a silent no-op — `-> 'items'` is
  -- null, jsonb_array_elements(null) yields no rows and raises nothing, so the
  -- setup task never appeared and nothing said why. Found by opening the
  -- screen as a studio whose setup was plainly unfinished.
  select count(*) into n
    from jsonb_each(studio_setup_state(p_studio_id)) as e(key, item)
   where (item ->> 'done')::boolean is not true
     and (item ->> 'optional')::boolean is not true
     and (item ->> 'dismissed')::boolean is not true;
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','setup_incomplete','urgency','whenever','count',n,
      'title', n || (case when n = 1 then ' setup step is' else ' setup steps are' end) || ' left',
      'detail','Members cannot book until the essentials are in.',
      'href','/setup','action','Finish setup'));
  end if;

  -- 9. Decision 25: a month that is not published and is about to start, or
  --    has started. Members cannot see or book it, and nothing in this app
  --    looks wrong. Absent entirely for a studio with the switch off. Within
  --    fourteen days — or the brief's own window, whichever is wider — it is
  --    worth a row; within the brief's window, or once started, it is urgent.
  if publication_enabled(p_studio_id) then
    v_win := greatest(14, insight_threshold(p_studio_id, 'month_unpublished_days')::int);
    for r in
      select m.month, m.n
        from (
          select date_trunc('month', o.starts_at at time zone v_tz)::date as month, count(*)::int as n
            from class_occurrences o
           where o.studio_id = p_studio_id and o.status = 'scheduled' and o.starts_at >= now()
           group by 1) m
       where m.month >= date_trunc('month', v_today)::date
         and m.month <= v_today + v_win
         and not exists (select 1 from schedule_publications sp
                          where sp.studio_id = p_studio_id and sp.month = m.month)
       order by m.month
    loop
      v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
        'key','month_unpublished',
        'urgency', case when r.month <= v_today + insight_threshold(p_studio_id, 'month_unpublished_days')::int
                        then 'urgent' else 'soon' end,
        'count', r.n,
        'title', to_char(r.month, 'FMMonth') ||
                 case when r.month <= v_today then ' has started and is not published'
                      else ' is not published' end,
        'detail', r.n || (case when r.n = 1 then ' class members' else ' classes members' end)
                  || ' cannot see or book.',
        'href','/publish?m=' || to_char(r.month, 'YYYY-MM'),'action','Publish it'));
    end loop;

    -- 10. Rosters sent and not confirmed, for a month within a fortnight (or
    --     the brief's window).
    v_win := greatest(14, insight_threshold(p_studio_id, 'roster_unconfirmed_days')::int);
    select count(*) into n
      from roster_confirmations rc
      join instructors i on i.id = rc.instructor_id and i.status = 'active'
     where rc.studio_id = p_studio_id
       and rc.notified_at is not null and rc.confirmed_at is null
       and rc.month > v_today and rc.month <= v_today + v_win;
    if n > 0 then
      v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
        'key','rosters_unconfirmed','urgency','soon','count',n,
        'title', n || (case when n = 1 then ' instructor has' else ' instructors have' end)
                 || ' not confirmed next month',
        'detail','They were sent their classes and have not said yes.',
        'href','/publish','action','See who'));
    end if;
  end if;

  -- Ranked at the end, not by the order they were gathered in. A failed
  -- payment is urgent and is collected sixth; a list whose order is an
  -- accident of how it was built is one an owner reads top to bottom and
  -- acts on in the wrong order.
  select coalesce(jsonb_agg(t order by
           case t ->> 'urgency' when 'urgent' then 0 when 'soon' then 1 else 2 end,
           (t ->> 'count')::int desc), '[]'::jsonb)
    into v_tasks from jsonb_array_elements(v_tasks) t;

  return jsonb_build_object(
    'state', case when jsonb_array_length(v_tasks) = 0 then 'clear' else 'ok' end,
    'tasks', v_tasks,
    'clear_hint', 'Nothing needs you. Cover requests, shift applications, availability to approve and failed payments all land here.',
    -- Named rather than half-built. A checkbox nothing else can see is the
    -- shape of bug this file exists to avoid.
    'not_built', 'Tasks you write yourself are not here — everything in this list is derived from something real, so it disappears when you deal with it.');
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_facts(p_studio_id uuid, p_kind text, p_for_date date DEFAULT NULL::date, p_subject_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_name text; v_currency char(3); v_tz text; v_day date;
  v_fig jsonb := '{}'::jsonb; v_allowed text[] := '{}'; v_fallback text;
  v_ctx jsonb := '{}'::jsonb;
  r jsonb; hm jsonb; k jsonb; ins jsonb;
  v_days int := 30;
  v_top jsonb; v_dow text[] := array['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];
  m record; v_draft jsonb; v_spend bigint; v_rank int; v_gap int;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'dashboard facts are for owners, managers and the backend'
      using errcode = 'PT403';
  end if;
  select s.name, s.currency, s.timezone into v_name, v_currency, v_tz
    from studios s where s.id = p_studio_id;
  if v_name is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_day := coalesce(p_for_date, studio_today(p_studio_id));

  if p_kind = 'revenue' then
    r := dashboard_revenue(p_studio_id, v_day - (v_days - 1), v_day);
    if (r ->> 'state') = 'empty' then
      return jsonb_build_object('skip', true,
        'reason', 'no payments have ever been recorded, so there is nothing to explain');
    end if;

    v_fig := jsonb_build_object(
      'total',       jsonb_build_object('what','money taken in the period',
                       'text', dashboard_money_text((r->>'total_cents')::bigint, v_currency),
                       'n', round((r->>'total_cents')::bigint / 100.0)),
      'prior',       jsonb_build_object('what','money taken in the period before',
                       'text', dashboard_money_text((r->'trend'->>'prior')::bigint, v_currency),
                       'n', round((r->'trend'->>'prior')::bigint / 100.0)),
      'change_pct',  jsonb_build_object('what','per cent change against that period',
                       'text', coalesce((r->'trend'->>'pct'), 'not comparable'),
                       'n', (r->'trend'->>'pct')::numeric),
      'direction',   jsonb_build_object('what','which way it moved',
                       'text', r->'trend'->>'direction'),
      'days',        jsonb_build_object('what','length of the period in days','text', v_days::text, 'n', v_days),
      'bookings',    jsonb_build_object('what','bookings made in the period',
                       'text', r->'counts'->>'bookings', 'n', (r->'counts'->>'bookings')::numeric),
      'memberships_sold', jsonb_build_object('what','memberships sold in the period',
                       'text', r->'counts'->>'memberships_sold', 'n', (r->'counts'->>'memberships_sold')::numeric),
      'by_source',   r -> 'by_source');

    -- Every token the answer may contain: the figures above, plus each
    -- source's own amount and share.
    select array_agg(distinct t) into v_allowed from (
      select round((r->>'total_cents')::bigint / 100.0)::text as t
      union all select round((r->'trend'->>'prior')::bigint / 100.0)::text
      union all select abs((r->'trend'->>'pct')::numeric)::text where (r->'trend'->>'pct') is not null
      union all select v_days::text
      union all select (r->'counts'->>'bookings')
      union all select (r->'counts'->>'memberships_sold')
      union all select round((s->>'cents')::bigint / 100.0)::text from jsonb_array_elements(r->'by_source') s
      union all select (s->>'pct') from jsonb_array_elements(r->'by_source') s
    ) x where t is not null;

    select s into v_top from jsonb_array_elements(r->'by_source') s limit 1;
    v_fallback := 'You took ' || dashboard_money_text((r->>'total_cents')::bigint, v_currency)
      || ' in the last ' || v_days || ' days'
      || case when (r->'trend'->>'pct') is null then '.'
              else ', ' || abs((r->'trend'->>'pct')::numeric) || '% '
                   || case when (r->'trend'->>'direction') = 'down' then 'less' else 'more' end
                   || ' than the ' || v_days || ' days before.' end
      || case when v_top is null then ''
              else ' ' || (v_top->>'label') || ' were ' || (v_top->>'pct') || '% of it.' end;
    v_ctx := jsonb_build_object('period_days', v_days, 'currency', v_currency);

  elsif p_kind = 'attendance' then
    hm := dashboard_heatmap(p_studio_id, 90);
    -- jsonb_typeof, not IS NULL. jsonb_build_object with a SQL NULL stores a
    -- JSON null, and `hm -> 'peak'` reads that back as the jsonb value 'null'
    -- — which is not SQL NULL, so `is null` is false and the guard never
    -- fires. Found by a studio with classes but too few in any one slot to
    -- call a pattern.
    if (hm ->> 'state') = 'empty'
       or hm -> 'peak' is null or jsonb_typeof(hm -> 'peak') = 'null' then
      return jsonb_build_object('skip', true,
        'reason', 'not enough classes have run to see a pattern');
    end if;
    v_fig := jsonb_build_object(
      'peak_day',   jsonb_build_object('what','busiest day','text', v_dow[(hm->'peak'->>'dow')::int + 1]),
      'peak_hour',  jsonb_build_object('what','busiest hour, 24-hour clock','text', lpad(hm->'peak'->>'hour', 2, '0') || ':00',
                                       'n', (hm->'peak'->>'hour')::numeric),
      'peak_pct',   jsonb_build_object('what','how full that slot runs','text', hm->'peak'->>'occupancy',
                                       'n', (hm->'peak'->>'occupancy')::numeric),
      'peak_classes', jsonb_build_object('what','classes counted in that slot','text', hm->'peak'->>'classes',
                                       'n', (hm->'peak'->>'classes')::numeric),
      'quiet_day',  jsonb_build_object('what','quietest day','text', v_dow[(hm->'quiet'->>'dow')::int + 1]),
      'quiet_hour', jsonb_build_object('what','quietest hour','text', lpad(hm->'quiet'->>'hour', 2, '0') || ':00',
                                       'n', (hm->'quiet'->>'hour')::numeric),
      'quiet_pct',  jsonb_build_object('what','how full that slot runs','text', hm->'quiet'->>'occupancy',
                                       'n', (hm->'quiet'->>'occupancy')::numeric),
      'window_days', jsonb_build_object('what','how far back this looks','text','90','n',90));

    v_allowed := array[
      (hm->'peak'->>'hour'), (hm->'peak'->>'occupancy'), (hm->'peak'->>'classes'),
      (hm->'quiet'->>'hour'), (hm->'quiet'->>'occupancy'), (hm->'quiet'->>'classes'), '90',
      lpad(hm->'peak'->>'hour', 2, '0') || '00', lpad(hm->'quiet'->>'hour', 2, '0') || '00'];

    v_fallback := v_dow[(hm->'peak'->>'dow')::int + 1] || ' at '
      || lpad(hm->'peak'->>'hour', 2, '0') || ':00 is your fullest slot, running '
      || (hm->'peak'->>'occupancy') || '% across ' || (hm->'peak'->>'classes')
      || ' classes. ' || v_dow[(hm->'quiet'->>'dow')::int + 1] || ' at '
      || lpad(hm->'quiet'->>'hour', 2, '0') || ':00 is the quietest, at '
      || (hm->'quiet'->>'occupancy') || '%.';
    v_ctx := jsonb_build_object('window_days', 90, 'timezone', v_tz);

  elsif p_kind = 'lead' then
    select jsonb_agg(jsonb_build_object(
             'id', i.id, 'type', i.type, 'severity', i.severity, 'title', i.title,
             'observation', i.observation, 'why_it_matters', i.why_it_matters,
             'impact', case when i.estimated_impact_cents is null then null
                            else dashboard_money_text(i.estimated_impact_cents, v_currency) end)
             order by case i.severity when 'urgent' then 0 when 'warning' then 1 else 2 end,
                      i.estimated_impact_cents desc nulls last)
      into ins
      from ai_insights i
     where i.studio_id = p_studio_id and i.for_date = v_day and i.status = 'new';

    if ins is null or jsonb_array_length(ins) = 0 then
      return jsonb_build_object('skip', true,
        -- SAYING NOTHING IS A FEATURE. A brief that manufactures five items
        -- every morning to look busy trains the owner to stop reading it.
        'reason', 'nothing needs the owner today, which is an honest answer and not a gap');
    end if;

    v_fig := jsonb_build_object('insights', ins,
      'count', jsonb_build_object('what','how many are open','text', jsonb_array_length(ins)::text,
                                  'n', jsonb_array_length(ins)));
    select array_agg(distinct t) into v_allowed from (
      select jsonb_array_length(ins)::text as t
      union all select regexp_replace(x, '[^0-9.]', '', 'g')
        from jsonb_array_elements(ins) i,
             lateral unnest(narrative_numbers((i->>'observation') || ' ' || (i->>'title')
                            || ' ' || coalesce(i->>'impact',''))) x
    ) y where t is not null and t <> '';

    v_fallback := (ins->0->>'title') || ' — ' || (ins->0->>'observation');
    v_ctx := jsonb_build_object('open_insights', jsonb_array_length(ins));

  elsif p_kind = 'draft' then
    -- The message a retention insight offers to send. The DETERMINISTIC draft
    -- from migration 022 is the fallback, so the compose screen always has
    -- something in the field; the model's job is to make it sound like a
    -- person wrote it, and to use the two facts that make it land — how long
    -- it has been, and what this member is worth.
    --
    -- "IT NAMES PEOPLE AND MONEY." "Maria hasn't been in for three weeks and
    -- she is your fourth-highest spender this year" lands; "retention risk
    -- detected" does not. Both of those numbers are computed here.
    select mm.id, mm.first_name, coalesce(mm.preferred_name, mm.first_name) as calls_them,
           mm.health_band, mm.health_reason
      into m from members mm
     where mm.id = p_subject_id and mm.studio_id = p_studio_id;
    if m.id is null then
      raise exception 'no such member here' using errcode = 'PT404';
    end if;

    v_draft := message_draft_for(p_subject_id);
    select coalesce(sum(p.amount_cents), 0)::bigint into v_spend
      from payments p where p.member_id = p_subject_id
       and p.status in ('succeeded','partially_refunded')
       and coalesce(p.paid_at, p.created_at) >= now() - interval '365 days';
    select count(*) + 1 into v_rank from (
      select mm.id, coalesce(sum(p.amount_cents), 0) tot
        from members mm left join payments p on p.member_id = mm.id
             and p.status in ('succeeded','partially_refunded')
             and coalesce(p.paid_at, p.created_at) >= now() - interval '365 days'
       where mm.studio_id = p_studio_id and mm.status <> 'archived'
         and not coalesce(member_is_creator_only(mm.id), false)  -- Decision 134 (b)
       group by mm.id) t where t.tot > v_spend;
    select (studio_today(p_studio_id) - max((ci.checked_in_at at time zone v_tz)::date))
      into v_gap from check_ins ci where ci.member_id = p_subject_id;

    v_fig := jsonb_build_object(
      'name',       jsonb_build_object('what','what to call them','text', m.calls_them),
      'band',       jsonb_build_object('what','their health band','text', m.health_band),
      'reason',     jsonb_build_object('what','why, in the words the studio already uses','text', m.health_reason),
      'days_since', jsonb_build_object('what','days since their last visit',
                      'text', coalesce(v_gap::text, 'never been in'), 'n', v_gap),
      'spend_year', jsonb_build_object('what','what they have spent in the last year',
                      'text', dashboard_money_text(v_spend, v_currency),
                      'n', round(v_spend / 100.0)),
      'spend_rank', jsonb_build_object('what','where that ranks them among members',
                      'text', v_rank::text, 'n', v_rank),
      'subject',    jsonb_build_object('what','the deterministic subject line','text', v_draft ->> 'subject'));

    select array_agg(distinct t) into v_allowed from (
      select coalesce(v_gap::text, '') as t
      union all select round(v_spend / 100.0)::text
      union all select v_rank::text
      union all select x from unnest(narrative_numbers(coalesce(m.health_reason,'') || ' '
                                     || coalesce(v_draft ->> 'body',''))) x
    ) y where t is not null and t <> '';

    v_fallback := v_draft ->> 'body';
    v_ctx := jsonb_build_object(
      'subject', v_draft ->> 'subject',
      'template_key', v_draft ->> 'template_key',
      'marketing_opt_in', v_draft -> 'marketing_opt_in',
      'never_sends_itself', 'This is a draft. It lands in an editable field and a person presses send.');
  elsif p_kind = 'growth' then
    -- Decision 106. The growth numbers were computed by growth_insights() and
    -- stored on the week's ai_insights row; this arm only reads them back, so
    -- the verifier runs against the same figures the card shows, and
    -- growth_insights stays service-only (no transitive guard to trip here).
    select ai.action_payload into r
      from ai_insights ai
     where ai.studio_id = p_studio_id and ai.type = 'growth'
       and ai.subject_id is null and ai.for_date = v_day;
    if r is null or (r -> 'summary') is null or jsonb_typeof(r -> 'summary') = 'null' then
      return jsonb_build_object('skip', true,
        'reason', 'no growth numbers have been produced for this week yet');
    end if;
    v_fig := coalesce(r -> 'summary' -> 'figures', '{}'::jsonb);
    select array_agg(x) into v_allowed
      from jsonb_array_elements_text(coalesce(r -> 'summary' -> 'allowed', '[]'::jsonb)) x;
    v_fallback := r -> 'summary' ->> 'text';
    v_ctx := jsonb_build_object('week', r ->> 'week');

  else
    raise exception 'unknown narrative kind %', p_kind using errcode = 'PT422';
  end if;

  return jsonb_build_object(
    'studio', v_name, 'currency', v_currency, 'date', v_day, 'kind', p_kind,
    'subject_id', p_subject_id,
    'figures', v_fig, 'allowed', to_jsonb(coalesce(v_allowed, '{}')),
    'fallback', v_fallback, 'context', v_ctx);
end $function$;

CREATE OR REPLACE FUNCTION public.member_health(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m            members%rowtype;
  tz           text;
  today        date;
  v_opened     date;
  v_window_start date;
  visits       int;
  last_visit   timestamptz;
  baseline     numeric;      -- median gap in days, the member's own rhythm
  gap_days     numeric;
  signals      jsonb := '[]'::jsonb;
  reason       text;
  band         text;
  severe       boolean := false;   -- signal 1 at >=3x, or signal 4
  -- signal 2
  bk_total     int;  bk_bad int;  bk_attended int;
  -- signal 4
  pd_when      date;
  pack_expired date;
  -- signal 5
  renews       date;  cur_use int;  prev_use int;
begin
  select * into m from members where id = p_member_id;
  if not found then return null; end if;
  -- Decision 134 (b): a creator-only member has no band (never new, drifting or at risk).
  if coalesce(member_is_creator_only(p_member_id), false) then
    return jsonb_build_object('band', null, 'reason', null, 'signals', '[]'::jsonb);
  end if;

  select timezone into tz from studios where id = m.studio_id;
  today := (now() at time zone tz)::date;

  -- Decision 14(c): the health window starts when the STUDIO opens (its first
  -- attended/checked-in class), not when the member joined. Before the studio
  -- opens, every member is insufficient_history — no class has run, so nobody
  -- can have stalled or drifted.
  v_opened := studio_opened_on(m.studio_id);
  if v_opened is null or v_opened > today then
    return jsonb_build_object('band', 'insufficient_history',
      'reason', 'The studio has not opened yet — no classes have run.',
      'signals', '[]'::jsonb);
  end if;
  v_window_start := greatest(m.joined_on, v_opened);

  select count(*), max(checked_in_at) into visits, last_visit
    from check_ins where member_id = p_member_id;

  -- --- The first fortnight (Decision 14 amendment) -------------------------
  -- Not a warning and not a verdict: the signals have not had time to mean
  -- anything. Returned before them, because "the signals do not apply yet" is
  -- the whole content of this band. Without it days 0-13 fell through to
  -- `healthy` — signal 3 starts at day 14 and insufficient_history needs 35 —
  -- and a member who has never been in was described as though nothing was
  -- wrong, which is the opposite of true for the most rescuable member a studio
  -- has.
  if today - v_window_start < 14 then
    return jsonb_build_object(
      'band', 'new',
      'reason', case when visits = 0
                     then format('Joined %s days ago, no visits yet.', today - m.joined_on)
                     else format('Joined %s days ago, %s visit%s.',
                                 today - m.joined_on, visits,
                                 case when visits = 1 then '' else 's' end) end,
      'signals', '[]'::jsonb);
  end if;

  -- --- Signal 1: rhythm deviation, against the member's own baseline -------
  -- Minimum 6 visits to establish a baseline; below that there is no rhythm to
  -- deviate from and this signal stays silent rather than guessing.
  if visits >= 6 then
    select percentile_cont(0.5) within group (order by gap) into baseline
      from (
        select extract(epoch from (checked_in_at
               - lag(checked_in_at) over (order by checked_in_at))) / 86400 as gap
          from check_ins where member_id = p_member_id
      ) g where gap is not null;

    gap_days := extract(epoch from (now() - last_visit)) / 86400;

    if baseline is not null and baseline > 0
       and gap_days > greatest(baseline * 2, 10) then
      signals := signals || '"rhythm_deviation"'::jsonb;
      severe  := severe or gap_days >= baseline * 3;
      reason  := format(
        'Was coming about every %s days, last visit %s days ago (%s).',
        round(baseline)::int, floor(gap_days)::int,
        to_char(last_visit at time zone tz, 'FMDD FMMonth'));
    end if;
  end if;

  -- --- Signal 2: booking-to-attendance drift ------------------------------
  -- Intent persists, follow-through is going. Earlier than absence.
  select count(*),
         count(*) filter (where status in ('late_cancelled','no_show')),
         count(*) filter (where status = 'attended')
    into bk_total, bk_bad, bk_attended
    from bookings
   where member_id = p_member_id
     and booked_at >= now() - interval '6 weeks'
     and status in ('attended','no_show','late_cancelled');

  if bk_total >= 4 and bk_bad::numeric / bk_total >= 0.40 then
    signals := signals || '"booking_drift"'::jsonb;
    if reason is null then
      reason := format(
        'Booked %s classes in the last six weeks and attended %s — %s late cancellation%s and %s no-show%s.',
        bk_total, bk_attended,
        (select count(*) from bookings where member_id = p_member_id
          and booked_at >= now() - interval '6 weeks' and status = 'late_cancelled'),
        case when (select count(*) from bookings where member_id = p_member_id
                    and booked_at >= now() - interval '6 weeks' and status = 'late_cancelled') = 1
             then '' else 's' end,
        (select count(*) from bookings where member_id = p_member_id
          and booked_at >= now() - interval '6 weeks' and status = 'no_show'),
        case when (select count(*) from bookings where member_id = p_member_id
                    and booked_at >= now() - interval '6 weeks' and status = 'no_show') = 1
             then '' else 's' end);
    end if;
  end if;

  -- --- Signal 3: the first thirty days -------------------------------------
  if today - v_window_start between 14 and 35 and visits < 3 then
    signals := signals || '"first_month_stalled"'::jsonb;
    if reason is null then
      reason := format('Joined %s days ago, %s visit%s since.',
                       today - m.joined_on, visits, case when visits = 1 then '' else 's' end);
    end if;
  end if;

  -- --- Signal 4: payment state ---------------------------------------------
  -- Factual rather than predictive, but a live reason they cannot book.
  -- Dated from the failed payment, not from current_period_end: the period end
  -- is in the future for a membership that has only just failed, and a reason
  -- reading "unpaid since 1 September" on 30 August is not a fact.
  select coalesce(
           (select p.created_at::date from payments p
             where p.member_id = p_member_id and p.membership_id = ms.id
               and p.status = 'failed'
             order by p.created_at desc limit 1),
           ms.current_period_start::date)
    into pd_when
    from memberships ms
   where ms.member_id = p_member_id and ms.status = 'past_due'
   order by ms.current_period_end desc nulls last limit 1;

  if pd_when is not null then
    signals := signals || '"payment_state"'::jsonb;
    severe  := true;
    if reason is null then
      reason := format('Membership payment failed on %s, %s days ago.',
                       to_char(pd_when, 'FMDD FMMonth'), today - pd_when);
    end if;
  else
    select ms.expires_on into pack_expired
      from memberships ms join membership_plans p on p.id = ms.plan_id
     where ms.member_id = p_member_id and p.type = 'class_pack'
       and ms.expires_on between today - 30 and today
     order by ms.expires_on desc limit 1;

    if pack_expired is not null
       and not exists (
         select 1 from memberships ms2
          where ms2.member_id = p_member_id
            and ms2.starts_on > pack_expired
       ) then
      signals := signals || '"payment_state"'::jsonb;
      severe  := true;
      if reason is null then
        reason := format('Class pack expired %s days ago and nothing has been bought since.',
                         today - pack_expired);
      end if;
    end if;
  end if;

  -- --- Signal 5: renewal approaching, usage falling ------------------------
  -- Either half alone is not a signal. Together they are the moment someone
  -- decides not to renew.
  select ms.renews_on into renews
    from memberships ms
   where ms.member_id = p_member_id and ms.status = 'active'
     and ms.renews_on between today and today + 21
   order by ms.renews_on limit 1;

  if renews is not null then
    select count(*) into cur_use from check_ins
     where member_id = p_member_id
       and (checked_in_at at time zone tz)::date >= date_trunc('month', today)::date;
    select count(*) into prev_use from check_ins
     where member_id = p_member_id
       and (checked_in_at at time zone tz)::date
           >= (date_trunc('month', today) - interval '1 month')::date
       and (checked_in_at at time zone tz)::date < date_trunc('month', today)::date;

    if prev_use > 0 and cur_use::numeric / prev_use < 0.60 then
      signals := signals || '"expiry_declining_use"'::jsonb;
      if reason is null then
        reason := format(
          'Renews in %s days; %s class%s this period against %s last.',
          renews - today, cur_use, case when cur_use = 1 then '' else 'es' end, prev_use);
      end if;
    end if;
  end if;

  -- --- Band ----------------------------------------------------------------
  if jsonb_array_length(signals) = 0 then
    -- Absence of evidence is not evidence of health. Checked after the signals
    -- rather than before: if something did fire we know a fact about this
    -- member, and a fact beats "we cannot tell".
    if visits < 6 and today - v_window_start > 35 then
      band := 'insufficient_history';
      reason := format('Only %s visit%s on record since joining %s days ago — not enough to read a pattern.',
                       visits, case when visits = 1 then '' else 's' end, today - m.joined_on);
    else
      band := 'healthy';
      reason := null;
    end if;
  elsif severe or jsonb_array_length(signals) >= 2 then
    band := 'at_risk';
  else
    band := 'drifting';
  end if;

  return jsonb_build_object('band', band, 'reason', reason, 'signals', signals);
end $function$;

CREATE OR REPLACE FUNCTION public.refresh_studio_health(p_studio_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := 0; r record;
begin
  if not is_manager_up(p_studio_id) and not is_platform_admin() and not is_service_context() then
    return 0;
  end if;
  for r in select id from members where studio_id = p_studio_id and status <> 'archived'
              and not coalesce(member_is_creator_only(id), false)  -- Decision 134 (b)
  loop
    perform refresh_member_health(r.id);
    n := n + 1;
  end loop;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.retention_board(p_studio_id uuid)
 RETURNS TABLE(section text, member_id uuid, member_name text, phone text, class_at timestamp with time zone, days_since integer, instructor_name text, offer_ends timestamp with time zone, window_active boolean, plan_name text, expires_on date, task_id uuid, task_status text, suggested_message text, reason text, contacted_at timestamp with time zone, last_contact_at timestamp with time zone, last_contact_method text, outcome text, outcome_days integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_today date;
begin
  if not (coalesce(is_manager_up(p_studio_id), false)
          or (coalesce(is_desk_up(p_studio_id), false)
              and coalesce((select retention_tasks_to from studio_settings
                             where studio_id = p_studio_id), 'owner_manager') = 'front_desk')
          or is_service_context()) then
    raise exception 'that is another studio''s retention board' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  return query
  -- Unconverted free classes (78a).
  with free_members as (
    select distinct on (b.member_id)
           b.member_id, b.occurrence_id, o.starts_at, o.instructor_id
      from bookings b join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id and b.payment_source = 'comp'
       and not exists (select 1 from guest_passes gp
                        where gp.guest_booking_id = b.id and gp.host_member_id is not null)
     order by b.member_id, b.booked_at
  ),
  board (section, member_id, member_name, phone, class_at, days_since,
         instructor_name, offer_ends, window_active, plan_name, expires_on,
         task_id, task_status, suggested_message, reason, contacted_at) as (
  select 'unconverted'::text, m.id,
         coalesce(nullif(m.first_name, ''), m.email), m.phone,
         fm.starts_at, greatest(0, (v_today - fm.starts_at::date))::int,
         split_part(coalesce(i.display_name, ''), ' ', 1),
         (intro_window(m.id) ->> 'ends_at')::timestamptz,
         coalesce((intro_window(m.id) ->> 'active')::boolean, false),
         null::text, null::date,
         t.id, t.status, t.suggested_message,
         null::text, t.contacted_at
    from free_members fm
    join members m on m.id = fm.member_id and m.deleted_at is null
    left join instructors i on i.id = fm.instructor_id
    left join lateral (
      select mt.id, mt.status, mt.suggested_message, mt.contacted_at
        from member_tasks mt
       where mt.member_id = m.id and mt.kind = 'unconverted_day7' and mt.status <> 'dismissed'
       order by mt.created_at desc limit 1) t on true
   where not exists (select 1 from memberships ms where ms.member_id = m.id)

  union all
  -- Drifting (health band) — read-only; shows the last soft email sent.
  select 'drifting'::text, m.id,
         coalesce(nullif(m.first_name, ''), m.email), m.phone,
         null::timestamptz, 0, mi.name, null::timestamptz, null::boolean,
         null::text, null::date,
         null::uuid, null::text, null::text,
         m.health_reason,
         (select max(nx.created_at) from notifications nx
           where nx.member_id = m.id and nx.template_key = 'keep_drifting')
    from members m
    left join lateral (
      select split_part(i.display_name, ' ', 1) as name
        from check_ins ci
        join class_occurrences o3 on o3.id = ci.occurrence_id
        join instructors i on i.id = o3.instructor_id
       where ci.member_id = m.id
       group by i.display_name order by count(*) desc, i.display_name limit 1) mi on true
   where m.studio_id = p_studio_id and m.deleted_at is null and m.health_band = 'drifting'

  union all
  -- At risk (health band) — carries the open at_risk task, if any.
  select 'at_risk'::text, m.id,
         coalesce(nullif(m.first_name, ''), m.email), m.phone,
         null::timestamptz, 0, mi.name, null::timestamptz, null::boolean,
         null::text, null::date,
         t.id, t.status, t.suggested_message,
         m.health_reason, t.contacted_at
    from members m
    left join lateral (
      select split_part(i.display_name, ' ', 1) as name
        from check_ins ci
        join class_occurrences o3 on o3.id = ci.occurrence_id
        join instructors i on i.id = o3.instructor_id
       where ci.member_id = m.id
       group by i.display_name order by count(*) desc, i.display_name limit 1) mi on true
    left join lateral (
      select mt.id, mt.status, mt.suggested_message, mt.contacted_at
        from member_tasks mt
       where mt.member_id = m.id and mt.kind = 'at_risk' and mt.status <> 'dismissed'
       order by mt.created_at desc limit 1) t on true
   where m.studio_id = p_studio_id and m.deleted_at is null and m.health_band = 'at_risk'

  union all
  -- Expiring this week.
  select 'expiring'::text, m.id, coalesce(nullif(m.first_name, ''), m.email), m.phone,
         null::timestamptz, 0, null::text, null::timestamptz, null::boolean,
         pl.name, mend.d, null::uuid, null::text, null::text, null::text, null::timestamptz
    from memberships ms
    join membership_plans pl on pl.id = ms.plan_id
    join members m on m.id = ms.member_id and m.deleted_at is null
    cross join lateral (select coalesce(ms.expires_on, (ms.current_period_end at time zone v_tz)::date) as d) mend
   where ms.studio_id = p_studio_id
     and ms.status in ('active', 'past_due')
     and not (coalesce(ms.auto_renew, false) or ms.stripe_subscription_id is not null)
     and mend.d between v_today and v_today + 7
     and not exists (select 1 from memberships ms2
                      where ms2.member_id = ms.member_id and ms2.id <> ms.id and ms2.status = 'active'
                        and coalesce(ms2.expires_on, (ms2.current_period_end at time zone v_tz)::date, 'infinity'::date) > mend.d)

  union all
  -- Lapsed this month.
  select 'lapsed'::text, m.id, coalesce(nullif(m.first_name, ''), m.email), m.phone,
         null::timestamptz, greatest(0, v_today - mend.d)::int, null::text, null::timestamptz, null::boolean,
         pl.name, mend.d, null::uuid, null::text, null::text, null::text, null::timestamptz
    from memberships ms
    join membership_plans pl on pl.id = ms.plan_id
    join members m on m.id = ms.member_id and m.deleted_at is null
    cross join lateral (select coalesce(ms.expires_on, (ms.current_period_end at time zone v_tz)::date) as d) mend
   where ms.studio_id = p_studio_id
     and mend.d between v_today - 30 and v_today - 1
     and not exists (select 1 from memberships ms2
                      where ms2.member_id = ms.member_id and ms2.status = 'active'
                        and coalesce(ms2.expires_on, 'infinity'::date) > v_today)
     and not exists (select 1 from memberships ms3
                      where ms3.member_id = ms.member_id
                        and coalesce(ms3.starts_on, '-infinity'::date) > mend.d)
  )
  select b.section, b.member_id, b.member_name, b.phone, b.class_at, b.days_since,
         b.instructor_name, b.offer_ends, b.window_active, b.plan_name, b.expires_on,
         b.task_id, b.task_status, b.suggested_message, b.reason, b.contacted_at,
         lc.contacted_at, lc.method, lc.outcome, lc.outcome_days
    from board b
    left join lateral (select mc.contacted_at, mc.method, mc.outcome, mc.outcome_days
                         from member_contacts mc
                        where mc.member_id = b.member_id
                        order by mc.contacted_at desc limit 1) lc on true
   -- A snoozed member (an open task due in the future) drops off until due.
   where not exists (select 1 from member_tasks mt
                      where mt.member_id = b.member_id and mt.status = 'open'
                        and mt.due_at is not null and mt.due_at > now())
     -- Decision 97 (c): test accounts are not on the board.
     and not exists (select 1 from members tm where tm.id = b.member_id
                      and coalesce(tm.is_test_account, false))
     -- Decision 134 (b): creator-only members are not on the board.
     and not coalesce(member_is_creator_only(b.member_id), false)
   order by b.section, b.days_since desc, b.member_name;
end $function$;

CREATE OR REPLACE FUNCTION public.retention_outcomes(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_month_start date; v_contacted int; v_back int;
begin
  if not (coalesce(is_manager_up(p_studio_id), false)
          or (coalesce(is_desk_up(p_studio_id), false)
              and coalesce((select retention_tasks_to from studio_settings
                             where studio_id = p_studio_id), 'owner_manager') = 'front_desk')
          or is_service_context()) then
    raise exception 'that is another studio''s retention outcomes' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_month_start := date_trunc('month', (now() at time zone v_tz))::date;
  select count(*)::int,
         count(*) filter (where outcome in ('booked','visited','bought','renewed'))::int
    into v_contacted, v_back
    from member_contacts
   where studio_id = p_studio_id
     and (contacted_at at time zone v_tz)::date >= v_month_start
     and not coalesce(member_is_creator_only(member_id), false);  -- Decision 134 (b)
  return jsonb_build_object('contacted', coalesce(v_contacted, 0),
                            'came_back', coalesce(v_back, 0));
end $function$;

CREATE OR REPLACE FUNCTION public.campaign_audience(p_studio_id uuid, p_filter jsonb)
 RETURNS TABLE(member_id uuid, first_name text, last_name text, email text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_plan   text := nullif(p_filter ->> 'plan_state', '');
  v_health text := nullif(p_filter ->> 'health', '');
  v_joined int  := nullif(p_filter ->> 'joined_days', '')::int;
  v_tz text; v_today date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'campaigns are for owners and managers' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  return query
  select o.id, o.first_name, o.last_name, o.email
    from member_plan_overview(p_studio_id) o
    join members m on m.id = o.id
   where m.marketing_opt_in = true
     and m.marketing_unsubscribed_at is null
     and m.archived_at is null
     and m.deleted_at is null
     and not m.is_test_account
     and not coalesce(o.creator_only, false)  -- Decision 134 (b)
     and nullif(m.email, '') is not null
     and (v_plan   is null or o.plan_state = v_plan)
     and (v_health is null or o.health_band = v_health)
     and (v_joined is null or m.joined_on >= v_today - v_joined);
end $function$;

CREATE OR REPLACE FUNCTION public.campaign_audience_for(p_studio_id uuid, p_member_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m members%rowtype; a campaign_audiences%rowtype;
begin
  select * into m from members where id = p_member_id and studio_id = p_studio_id and deleted_at is null;
  if not found then return null; end if;
  -- Always excluded: no marketing consent, do-not-chase, bounced, or any studio
  -- email in the last 3 days.
  if not (coalesce(m.marketing_opt_in, false) and m.marketing_unsubscribed_at is null) then return null; end if;
  if coalesce(m.do_not_chase, false) then return null; end if;
  -- Decision 134 (b): never a creator-only member.
  if coalesce(member_is_creator_only(m.id), false) then return null; end if;
  if exists (select 1 from notifications n where n.member_id = m.id and n.bounced_at is not null) then return null; end if;
  if exists (select 1 from notifications n where n.member_id = m.id
               and coalesce(n.sent_at, n.created_at) > p_now - interval '3 days') then return null; end if;

  for a in select * from campaign_audiences
             where studio_id = p_studio_id and status = 'active'
             order by priority asc, created_at asc loop
    if campaign_member_matches(a.conditions, p_member_id) then
      return a.id;
    end if;
  end loop;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.convert_keep_sweep(p_studio_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  st studio_settings%rowtype;
  s  studios%rowtype;
  v_offer membership_plans%rowtype;
  v_tz text; v_fmt text; v_now_date date;
  v_plans text; v_book text; v_buy text;
  v_offer_name text; v_offer_price text; v_offer_detail text;
  r record;
  v_iw jsonb; v_ends timestamptz; v_end_date date;
  v_attended boolean; v_noshow boolean; v_notpurch boolean;
  v_class_date date; v_when text; v_offer_ends text;
  v_payload jsonb; v_sched timestamptz;
  km record; v_newer boolean; v_has_active boolean; v_mend date; v_auto boolean;
  v_kbuy text; v_kpayload jsonb;
  v_atrisk_tpl text; v_unconv_tpl text;
  n int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;

  select * into st from studio_settings where studio_id = p_studio_id;
  if not found or not (coalesce(st.convert_sequence_enabled, false)
                       or coalesce(st.keep_sequence_enabled, false)
                       or coalesce(st.retention_tasks_enabled, false)) then
    return jsonb_build_object('queued', 0);
  end if;
  select * into s from studios where id = p_studio_id;
  v_tz  := s.timezone;
  v_fmt := coalesce(st.time_format, '24h');
  v_now_date := (p_now at time zone v_tz)::date;

  v_plans := member_portal_url(p_studio_id, '/account/plan');
  v_book  := member_portal_url(p_studio_id, '/book');
  if st.intro_offer_plan_id is not null then
    select * into v_offer from membership_plans where id = st.intro_offer_plan_id;
  end if;
  if v_offer.id is not null then
    v_buy        := member_portal_url(p_studio_id, '/buy/' || v_offer.id::text);
    v_offer_name := v_offer.name;
    v_offer_price  := fmt_money(v_offer.price_cents, v_offer.currency);
    v_offer_detail := plan_card_detail(v_offer.id);
  else
    v_buy        := v_plans;
    v_offer_name := 'a membership';
    v_offer_price := ''; v_offer_detail := '';
  end if;

  if coalesce(st.retention_tasks_enabled, false) or coalesce(st.keep_sequence_enabled, false) then
    insert into job_runs (job_key, run_for, status)
    values ('health_refresh:' || p_studio_id::text, v_now_date, 'done')
    on conflict (job_key, run_for) do nothing;
    if found then perform refresh_studio_health(p_studio_id); end if;
  end if;

  -- Decision 78 (d): the signed-up-but-never-booked nudge. A member who joined,
  -- has never held a booking, and is still free-first eligible gets one email at
  -- day 1 and again at day 7 if nothing is booked. It asks for a booking rather
  -- than following a class, so it runs BEFORE the opening skip below and sends
  -- even before the studio has opened, as long as there are published bookable
  -- classes to pick from. Capped per studio per night, oldest sign-ups first; the
  -- WHERE excludes anyone already sent this step, so the cap counts new emails and
  -- the newest never starve behind an already-emailed older cohort.
  if coalesce(st.convert_sequence_enabled, false)
     and exists (select 1 from class_occurrences o
                  where o.studio_id = p_studio_id and o.status = 'scheduled' and not o.hidden_from_members
                    and o.starts_at > p_now and month_published(p_studio_id, o.starts_at)) then
    v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
    for r in
      select m.id as member_id,
             coalesce(nullif(m.first_name, ''), 'there') as first_name,
             case when m.joined_on <= v_now_date - 7 then 7 else 1 end as step
        from members m
       where m.studio_id = p_studio_id
         and m.deleted_at is null
         and m.joined_on is not null
         and m.joined_on <= v_now_date - 1
         and not exists (select 1 from bookings b where b.member_id = m.id)
         and coalesce((free_first_eligibility_run(p_studio_id, m.id, null) ->> 'ok')::boolean, false)
         and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
         and not exists (select 1 from notifications nx
                          where nx.dedupe_key = 'convert_book_first:'
                            || (case when m.joined_on <= v_now_date - 7 then '7' else '1' end)
                            || ':' || m.id::text)
       order by m.joined_on asc, m.id
       limit greatest(coalesce(st.convert_book_first_daily_cap, 30), 0)
    loop
      v_payload := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name,
        'book_url', v_book, 'plans_url', v_plans);
      if queue_notification(p_studio_id, r.member_id, 'convert_book_first', v_payload,
            'convert_book_first:' || r.step::text || ':' || r.member_id::text, v_sched) is not null then n := n + 1; end if;
    end loop;
  end if;

  -- Decision 14(c): a studio that has not opened yet (no attended/checked-in
  -- class, or its first is still ahead) gets no convert/keep/retention action —
  -- nobody can have drifted before a class has run. The health refresh above
  -- still runs; member_health now returns insufficient_history for its members.
  if studio_opened_on(p_studio_id) is null
     or studio_opened_on(p_studio_id) > v_now_date then
    return jsonb_build_object('queued', n, 'skipped', 'not_opened');
  end if;

  select coalesce(ov.body, df.text_body) into v_unconv_tpl
    from notification_templates df
    left join notification_templates_overrides ov on ov.studio_id = p_studio_id and ov.key = 'task_unconverted_message'
   where df.key = 'task_unconverted_message';
  select coalesce(ov.body, df.text_body) into v_atrisk_tpl
    from notification_templates df
    left join notification_templates_overrides ov on ov.studio_id = p_studio_id and ov.key = 'task_at_risk_message'
   where df.key = 'task_at_risk_message';

  if coalesce(st.convert_sequence_enabled, false) then
  for r in
    select b.id as booking_id, b.member_id, b.status as bstatus,
           o.id as occ_id, o.starts_at, o.ends_at,
           coalesce(ct.name, 'your class') as class_name,
           split_part(coalesce(i.display_name, ''), ' ', 1) as instr_first,
           coalesce(nullif(m.first_name, ''), 'there') as first_name
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
      left join instructors i on i.id = o.instructor_id
      join members m on m.id = b.member_id
     where b.studio_id = p_studio_id
       and b.payment_source = 'comp'
       and m.deleted_at is null
       and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
       and not exists (select 1 from guest_passes gp
                        where gp.guest_booking_id = b.id and gp.host_member_id is not null)
  loop
    v_notpurch := not exists (select 1 from memberships ms where ms.member_id = r.member_id);
    v_attended := r.bstatus = 'attended'
                  or exists (select 1 from check_ins ci where ci.booking_id = r.booking_id);
    v_noshow   := r.bstatus = 'no_show';
    v_class_date := (r.starts_at at time zone v_tz)::date;
    v_iw   := intro_window(r.member_id, p_now);
    v_ends := nullif(v_iw ->> 'ends_at', '')::timestamptz;
    v_end_date := (v_ends at time zone v_tz)::date;
    v_when := to_char(r.starts_at at time zone v_tz, 'FMDay FMDD Mon') || ' at ' || fmt_clock(r.starts_at, v_tz, v_fmt);
    v_offer_ends := case when v_ends is not null then to_char(v_ends at time zone v_tz, 'FMDD Mon YYYY') else '' end;

    v_payload := jsonb_build_object(
      'first_name', r.first_name, 'studio_name', s.name,
      'class_name', r.class_name, 'when', v_when, 'occurrence_id', r.occ_id,
      'instructor_first_name', coalesce(nullif(r.instr_first, ''), 'your instructor'),
      'offer_plan_name', v_offer_name, 'offer_price', v_offer_price, 'offer_detail', v_offer_detail,
      'offer_ends', v_offer_ends, 'buy_url', v_buy,
      'plans_url', v_plans, 'book_url', v_book, 'offer_plan_id', v_offer.id);

    if r.bstatus = 'booked' and v_class_date = v_now_date + 1 then
      v_sched := quiet_hours_shift((v_now_date + time '18:00') at time zone v_tz, v_tz);
      if queue_notification(p_studio_id, r.member_id, 'convert_before_class', v_payload,
            'convert_before_class:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
    end if;

    if v_noshow and v_notpurch and v_now_date = v_class_date + 1 then
      v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
      if queue_notification(p_studio_id, r.member_id, 'convert_missed_you', v_payload,
            'convert_missed_you:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
    end if;

    if v_attended and v_notpurch then
      if p_now >= r.ends_at + interval '2 hours' and p_now < r.ends_at + interval '26 hours' then
        v_sched := quiet_hours_shift(r.ends_at + interval '2 hours', v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_after_class', v_payload,
              'convert_after_class:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
      end if;
      if v_now_date = v_class_date + 3 then
        v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_day3', v_payload,
              'convert_day3:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
      end if;
      if v_now_date = v_class_date + 7 then
        v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_day7', v_payload,
              'convert_day7:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
        insert into member_tasks (studio_id, member_id, kind, reason, suggested_message, assigned_role)
        values (p_studio_id, r.member_id, 'unconverted_day7',
                'Free class ' || (v_now_date - v_class_date) || ' days ago, not yet booked again',
                replace(replace(replace(v_unconv_tpl, '{first_name}', r.first_name), '{studio_name}', s.name), '{offer_plan_name}', v_offer_name),
                st.retention_tasks_to)
        on conflict (member_id, kind) where status = 'open' do nothing;
      end if;
      if v_offer.id is not null and v_ends is not null and v_now_date = v_end_date then
        v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_last_day', v_payload,
              'convert_last_day:' || r.booking_id::text || ':' || v_end_date::text, v_sched) is not null then n := n + 1; end if;
      end if;
    end if;
  end loop;
  end if;

  if coalesce(st.keep_sequence_enabled, false) then
    v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
    for km in
      select ms.id as mid, ms.member_id, ms.plan_id, ms.status, ms.starts_on,
             ms.expires_on, ms.current_period_end, ms.credits_remaining,
             ms.auto_renew, ms.stripe_subscription_id,
             pl.name as plan_name, pl.type as plan_type, pl.status as plan_status,
             coalesce(nullif(m.first_name, ''), 'there') as first_name
        from memberships ms
        join membership_plans pl on pl.id = ms.plan_id
        join members m on m.id = ms.member_id
       where ms.studio_id = p_studio_id and m.deleted_at is null
         and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
    loop
      v_mend := coalesce(km.expires_on, (km.current_period_end at time zone v_tz)::date);
      v_auto := coalesce(km.auto_renew, false) or km.stripe_subscription_id is not null;
      v_newer := exists (select 1 from memberships ms2
                          where ms2.member_id = km.member_id and ms2.id <> km.mid
                            and ms2.status = 'active'
                            and coalesce(ms2.starts_on, '-infinity'::date) >= coalesce(km.starts_on, '-infinity'::date));
      v_has_active := exists (select 1 from memberships ms2
                               where ms2.member_id = km.member_id and ms2.status = 'active'
                                 and coalesce(ms2.expires_on, 'infinity'::date) > v_now_date);
      v_kbuy := case when coalesce(km.plan_status, 'active') <> 'archived'
                     then member_portal_url(p_studio_id, '/buy/' || km.plan_id::text)
                     else v_plans end;
      v_kpayload := jsonb_build_object(
        'first_name', km.first_name, 'studio_name', s.name,
        'plan_name', km.plan_name,
        'expires_on', case when v_mend is not null then to_char(v_mend, 'FMDD Mon YYYY') else '' end,
        'credits_left', coalesce(km.credits_remaining, 0),
        'buy_url', v_kbuy, 'book_url', v_book, 'schedule_url', v_book);

      if km.plan_type = 'recurring' and not v_auto and km.status in ('active', 'past_due')
         and not v_newer and v_mend is not null then
        if v_now_date = v_mend - 7 and queue_notification(p_studio_id, km.member_id, 'keep_renew_7',
              v_kpayload, 'keep_renew_7:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend - 1 and queue_notification(p_studio_id, km.member_id, 'keep_renew_1',
              v_kpayload, 'keep_renew_1:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend and queue_notification(p_studio_id, km.member_id, 'keep_renew_0',
              v_kpayload, 'keep_renew_0:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend + 3 and not v_has_active
           and queue_notification(p_studio_id, km.member_id, 'keep_lapsed_3',
              v_kpayload, 'keep_lapsed_3:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
      end if;

      if km.credits_remaining > 0 and km.expires_on is not null
         and km.status = 'active' and not v_newer then
        if v_now_date = km.expires_on - 7 and queue_notification(p_studio_id, km.member_id, 'keep_credits_7',
              v_kpayload, 'keep_credits_7:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = km.expires_on - 2 and queue_notification(p_studio_id, km.member_id, 'keep_credits_2',
              v_kpayload, 'keep_credits_2:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
      end if;

      if v_mend is not null and not v_has_active
         and not exists (select 1 from memberships ms3
                          where ms3.member_id = km.member_id
                            and coalesce(ms3.starts_on, '-infinity'::date) > v_mend) then
        if v_now_date = v_mend + 30 and queue_notification(p_studio_id, km.member_id, 'keep_winback_30',
              v_kpayload, 'keep_winback_30:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend + 60 and queue_notification(p_studio_id, km.member_id, 'keep_winback_60',
              v_kpayload, 'keep_winback_60:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
      end if;
    end loop;
  end if;

  if coalesce(st.retention_tasks_enabled, false) then
    update member_tasks mt
       set status = 'dismissed', closed_at = now(), close_note = 'recovered'
     where mt.studio_id = p_studio_id and mt.status = 'open'
       and mt.kind in ('at_risk', 'drifting_fyi')
       and ( coalesce((select m.health_band from members m where m.id = mt.member_id), 'new') in ('healthy', 'new')
          or exists (select 1 from check_ins ci where ci.member_id = mt.member_id and ci.checked_in_at > mt.created_at) );

    for km in
      select m.id as member_id, m.health_band as hb, m.health_reason as hr,
             coalesce(nullif(m.first_name, ''), 'there') as first_name
        from members m
       where m.studio_id = p_studio_id and m.status <> 'archived'
         and m.health_band in ('at_risk', 'drifting')
         and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
    loop
      if km.hb = 'at_risk' then
        insert into member_tasks (studio_id, member_id, kind, reason, suggested_message, assigned_role)
        values (p_studio_id, km.member_id, 'at_risk', km.hr,
                replace(replace(v_atrisk_tpl, '{first_name}', km.first_name), '{studio_name}', s.name),
                st.retention_tasks_to)
        on conflict (member_id, kind) where status = 'open' do nothing;
      elsif km.hb = 'drifting' then
        if not exists (select 1 from notifications nx where nx.member_id = km.member_id
                        and nx.template_key = 'keep_drifting' and nx.created_at > p_now - interval '30 days') then
          v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
          if queue_notification(p_studio_id, km.member_id, 'keep_drifting',
                jsonb_build_object('first_name', km.first_name, 'studio_name', s.name, 'schedule_url', v_book, 'book_url', v_book),
                'keep_drifting:' || km.member_id::text || ':' || v_now_date::text, v_sched) is not null then n := n + 1; end if;
        end if;
        insert into member_tasks (studio_id, member_id, kind, reason, suggested_message, assigned_role)
        values (p_studio_id, km.member_id, 'drifting_fyi', km.hr, null, st.retention_tasks_to)
        on conflict (member_id, kind) where status = 'open' do nothing;
      end if;
    end loop;
  end if;

  return jsonb_build_object('queued', n);
end $function$;

CREATE OR REPLACE FUNCTION public.growth_insights(p_studio_id uuid, p_week date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_flexmin int;
  v_coaches jsonb; v_wanted jsonb; v_nudge jsonb;
  v_n_core int; v_n_flex int; v_n_make_core int; v_n_make_flex int;
  v_n_wanted int; v_n_collecting int; v_n_nudge int; v_n_coaches int;
  v_summary_text text; v_figures jsonb; v_allowed jsonb;
begin
  if not is_service_context() then
    raise exception 'growth insights are produced by the backend, not by a user'
      using errcode = 'PT403';
  end if;
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  select coalesce(flex_min_bookings, 2) into v_flexmin from studio_settings where studio_id = p_studio_id;
  v_flexmin := coalesce(v_flexmin, 2);

  -- One class-tracker-safe run per transaction (the temp table pattern: drop at
  -- the top rather than relying on ON COMMIT, so a second call in one txn works).
  if to_regclass('pg_temp._gi_slots') is not null then drop table _gi_slots; end if;

  create temp table _gi_slots on commit drop as
  with
  coming as (
    select distinct on (o.series_id)
           o.series_id, o.id as occ_id, o.instructor_id, o.capacity,
           extract(isodow from o.starts_at at time zone v_tz)::int as dow,
           to_char(o.starts_at at time zone v_tz, 'HH24:MI') as slot_time,
           coalesce(o.name, ct.name) as class_name,
           (case when g.tier in ('core','always') then 'core' else 'flex' end) as cur_tier,
           -- Decision 106(a): how many classes this series holds in the week, the
           -- unit the weekly core budget counts in.
           (select count(*)::int from class_occurrences w
             where w.series_id = o.series_id and w.status = 'scheduled'
               and (w.starts_at at time zone v_tz)::date >= p_week
               and (w.starts_at at time zone v_tz)::date <  p_week + 7) as occ_in_week
      from class_occurrences o
      left join class_types ct on ct.id = o.class_type_id
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.studio_id = p_studio_id and o.series_id is not null and o.instructor_id is not null
       and o.status = 'scheduled'
       and (o.starts_at at time zone v_tz)::date >= p_week
       and (o.starts_at at time zone v_tz)::date <  p_week + 7
     order by o.series_id, o.starts_at
  ),
  pastocc as (
    select x.*
      from (
        select o.series_id, o.id as occ_id, o.capacity,
               row_number() over (partition by o.series_id order by o.starts_at desc) as rn,
               (select count(*) from bookings b where b.occurrence_id = o.id and b.status in ('booked','attended','no_show')) as booked,
               (select count(*) from bookings b where b.occurrence_id = o.id and b.status = 'attended') as attended,
               (select count(*) from bookings b where b.occurrence_id = o.id and b.status = 'waitlisted') as waitlist,
               (select count(*) from bookings b where b.occurrence_id = o.id and b.status = 'no_show') as no_show,
               (select count(*) from bookings b where b.occurrence_id = o.id and b.status = 'late_cancelled') as late_cancel
          from class_occurrences o
         where o.studio_id = p_studio_id and o.series_id is not null
           and o.status <> 'cancelled'
           and o.starts_at < now() and o.starts_at >= now() - interval '56 days'
           and o.series_id in (select series_id from coming)
      ) x
     where x.rn <= 8
  ),
  occscore as (
    select series_id, rn, booked, capacity, attended, waitlist, no_show, late_cancel,
           ( 0.6  * least(booked::numeric / nullif(capacity,0), 1)
           + 0.25 * (case when booked > 0 then least(attended::numeric / booked, 1) else 0 end)
           + 0.15 * least(waitlist::numeric / greatest(capacity,1), 0.5)
           - 0.2  * ((no_show + late_cancel)::numeric / greatest(capacity,1)) ) as s,
           (case when rn <= 4 then 2 else 1 end) as wt,
           (booked >= v_flexmin) as met,
           (waitlist > 0 or booked >= capacity) as demand
      from pastocc
  ),
  slotagg as (
    select series_id,
           count(*)::int as n_weeks,
           (sum(wt * s) / nullif(sum(wt),0))::numeric as score,
           ((count(*) filter (where rn <= 4 and met) >= 3) and count(*) >= 4) as qualifies,
           bool_or(demand) as wanted,
           round(avg(booked))::int as avg_booked,
           max(capacity)::int as capacity,
           sum(booked)::int as sum_booked,
           sum(attended)::int as sum_attended,
           sum(waitlist)::int as sum_waitlist,
           sum(no_show)::int as sum_no_show,
           sum(late_cancel)::int as sum_late_cancel,
           -- The plain-language streaks behind the Schedule suggestion line.
           (coalesce(min(rn) filter (where not met), count(*) + 1) - 1)::int as met_streak,
           (coalesce(min(rn) filter (where booked > 0), count(*) + 1) - 1)::int as empty_streak,
           (count(*) filter (where rn <= 4 and met))::int as met4,
           (max(booked) filter (where rn = 1))::int as last_booked
      from occscore group by series_id
  ),
  joined as (
    select c.series_id, c.occ_id, c.instructor_id, c.dow, c.slot_time, c.class_name, c.cur_tier, c.occ_in_week,
           coalesce(a.met_streak, 0) as met_streak, coalesce(a.empty_streak, 0) as empty_streak,
           coalesce(a.met4, 0) as met4, coalesce(a.last_booked, 0) as last_booked,
           exists (select 1 from growth_dismissals gd
                    where gd.series_id = c.series_id and gd.dow = c.dow
                      and gd.expires_on > (now() at time zone v_tz)::date) as dismissed,
           coalesce(a.n_weeks, 0) as n_weeks, a.score,
           coalesce(a.qualifies, false) as qualifies,
           coalesce(a.wanted, false) as wanted,
           coalesce(a.avg_booked, 0) as avg_booked,
           coalesce(a.capacity, c.capacity) as capacity,
           coalesce(a.sum_booked, 0) as sum_booked,
           coalesce(a.sum_attended, 0) as sum_attended,
           coalesce(a.sum_waitlist, 0) as sum_waitlist,
           coalesce(a.sum_no_show, 0) as sum_no_show,
           coalesce(a.sum_late_cancel, 0) as sum_late_cancel,
           coalesce(i.core_classes_per_week, 1) as budget
      from coming c
      left join slotagg a on a.series_id = c.series_id
      join instructors i on i.id = c.instructor_id
  ),
  proposed as (
    -- Decision 106(a): the budget INFORMS, it does not block. Every qualifying
    -- slot is proposed core; a slot that would take the coach past their weekly
    -- budget is flagged over_budget with the count it would reach.
    select j.*,
           (case when j.n_weeks < 4 then null
                 when j.qualifies then 'core' else 'flex' end) as proposed_tier,
           sum(case when j.cur_tier = 'core' then j.occ_in_week else 0 end)
             over (partition by j.instructor_id) as core_now
      from joined j
  ),
  ranked as (
    select p.*,
           (p.proposed_tier = 'core' and p.cur_tier <> 'core' and not p.dismissed) as adds_core,
           p.core_now + sum(case when p.proposed_tier = 'core' and p.cur_tier <> 'core' and not p.dismissed
                                 then p.occ_in_week else 0 end)
             over (partition by p.instructor_id
                   order by p.score desc nulls last, p.dow, p.slot_time, p.series_id
                   rows between unbounded preceding and current row) as would_hold
      from proposed p
  )
  select r.series_id, r.occ_id, r.instructor_id, r.dow, r.slot_time, r.class_name, r.cur_tier,
         r.n_weeks, r.score, r.qualifies, r.wanted, r.avg_booked, r.capacity,
         r.sum_booked, r.sum_attended, r.sum_waitlist, r.sum_no_show, r.sum_late_cancel,
         r.budget, r.occ_in_week, r.core_now, r.met_streak, r.empty_streak, r.met4, r.last_booked,
         r.dismissed, r.proposed_tier,
         (case when r.adds_core then r.would_hold::int end) as would_hold,
         (r.adds_core and r.would_hold > r.budget) as over_budget,
         (case
            when r.proposed_tier = 'core' and r.cur_tier <> 'core' then
              case when r.met_streak >= 2
                   then 'Reached ' || least(r.last_booked, v_flexmin) || ' of ' || v_flexmin || ' '
                        || growth_number_word(r.met_streak) || ' weeks running. Make it core?'
                   else 'Reached the minimum in ' || growth_number_word(r.met4)
                        || ' of the last four weeks. Make it core?' end
            when r.proposed_tier = 'flex' and r.cur_tier = 'core' then
              case when r.empty_streak >= 2
                   then 'Empty ' || growth_number_word(r.empty_streak) || ' weeks running. Make it flex?'
                   else 'Reached the minimum in ' || growth_number_word(r.met4)
                        || ' of the last four weeks. Make it flex?' end
          end) as line
    from ranked r;

  -- coaches -> days -> slots
  select jsonb_agg(coach order by coach ->> 'name') into v_coaches
  from (
    select jsonb_build_object(
             'instructor_id', s.instructor_id,
             'name', split_part(i.display_name, ' ', 1),
             'budget', max(s.budget),
             'core_now', max(s.core_now),
             'raise_to', case when max(s.would_hold) filter (where s.over_budget) is not null
                              then least(max(s.would_hold) filter (where s.over_budget), 21) else null end,
             'days', (
               select jsonb_agg(day_obj order by (day_obj->>'dow')::int)
               from (
                 select jsonb_build_object(
                          'dow', d.dow,
                          'day_name', (array['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'])[d.dow],
                          'slots', jsonb_agg(
                            jsonb_build_object(
                              'series_id', d.series_id, 'occurrence_id', d.occ_id,
                              'class_name', d.class_name, 'time', d.slot_time,
                              'weeks', d.n_weeks,
                              'collecting', (d.n_weeks < 4),
                              'collecting_label', case when d.n_weeks < 4 then 'Collecting data, ' || d.n_weeks || ' of 4 weeks' else null end,
                              'score', round(coalesce(d.score, 0), 3),
                              'avg_booked', d.avg_booked, 'capacity', d.capacity,
                              'attended_rate', case when d.sum_booked > 0 then round(d.sum_attended::numeric / d.sum_booked, 2) else null end,
                              'waitlist', d.sum_waitlist, 'no_shows', d.sum_no_show, 'late_cancels', d.sum_late_cancel,
                              'qualifies', d.qualifies, 'wanted', d.wanted,
                              'current_tier', d.cur_tier, 'proposed_tier', d.proposed_tier,
                              'dow', d.dow, 'occ_in_week', d.occ_in_week,
                              'would_hold', d.would_hold, 'over_budget', coalesce(d.over_budget, false),
                              'dismissed', d.dismissed, 'line', d.line,
                              'action', case when d.proposed_tier is null then null
                                             when d.proposed_tier = d.cur_tier then null
                                             when d.dismissed then null
                                             else 'make_' || d.proposed_tier end
                            ) order by d.score desc nulls last, d.slot_time)
                        ) as day_obj
                 from _gi_slots d
                 where d.instructor_id = s.instructor_id
                 group by d.dow
               ) days
             )
           ) as coach
    from _gi_slots s
    join instructors i on i.id = s.instructor_id
    group by s.instructor_id, i.display_name
  ) coaches;

  -- Wanted slots: ran full or took a waitlist. "Add a class here".
  select jsonb_agg(w order by (w->>'day_name'), (w->>'time')) into v_wanted
  from (
    select distinct on (s.series_id)
           jsonb_build_object(
             'series_id', s.series_id, 'occurrence_id', s.occ_id,
             'class_name', s.class_name,
             'instructor_name', split_part(i.display_name, ' ', 1),
             'time', s.slot_time,
             'day_name', (array['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'])[s.dow],
             'reason', case when s.sum_waitlist > 0 then 'had a waitlist' else 'ran full' end
           ) as w
      from _gi_slots s join instructors i on i.id = s.instructor_id
     where s.wanted
     order by s.series_id
  ) wanted;

  -- Members to nudge: booked often (>= 4 attended) but not in the last 21 days.
  select jsonb_agg(n order by (n->>'last_visit') nulls first) into v_nudge
  from (
    select jsonb_build_object(
             'member_id', m.id,
             'name', btrim(m.first_name || ' ' || coalesce(m.last_name, '')),
             'phone', m.phone, 'email', m.email,
             'last_visit', (select max((ci.checked_in_at at time zone v_tz)::date)
                              from check_ins ci where ci.member_id = m.id)
           ) as n
      from members m
     where m.studio_id = p_studio_id and m.status = 'active' and m.deleted_at is null
       and not coalesce(m.is_test_account, false)  -- Decision 97 (c)
       and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
       and (select count(*) from bookings b where b.member_id = m.id and b.status = 'attended') >= 4
       and not exists (
         select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
          where b.member_id = m.id and o.starts_at >= now() - interval '21 days'
            and b.status in ('booked','attended'))
     limit 10
  ) nudge;

  v_coaches := coalesce(v_coaches, '[]'::jsonb);
  v_wanted  := coalesce(v_wanted, '[]'::jsonb);
  v_nudge   := coalesce(v_nudge, '[]'::jsonb);

  -- Deterministic summary numbers (the only figures the optional Claude summary
  -- may name, Decision 92).
  select count(*) filter (where proposed_tier = 'core'),
         count(*) filter (where proposed_tier = 'flex'),
         count(*) filter (where proposed_tier = 'core' and proposed_tier is distinct from cur_tier and not dismissed),
         count(*) filter (where proposed_tier = 'flex' and proposed_tier is distinct from cur_tier and not dismissed),
         count(*) filter (where wanted),
         count(*) filter (where n_weeks < 4),
         count(distinct instructor_id)
    into v_n_core, v_n_flex, v_n_make_core, v_n_make_flex, v_n_wanted, v_n_collecting, v_n_coaches
    from _gi_slots;
  v_n_nudge := jsonb_array_length(v_nudge);

  v_summary_text :=
    'This week ' || v_n_core || ' class slots earn core and ' || v_n_flex
    || ' stay flex across ' || v_n_coaches || ' instructors.'
    || case when v_n_make_core + v_n_make_flex > 0
            then ' ' || (v_n_make_core + v_n_make_flex) || ' are a change from today.' else '' end
    || case when v_n_wanted > 0 then ' ' || v_n_wanted || ' slots are in demand.' else '' end
    || case when v_n_collecting > 0 then ' ' || v_n_collecting || ' are still collecting data.' else '' end;

  v_figures := jsonb_build_object(
    'proposed_core', jsonb_build_object('what','class slots recommended for core this week','text', v_n_core::text, 'n', v_n_core),
    'proposed_flex', jsonb_build_object('what','class slots staying flex','text', v_n_flex::text, 'n', v_n_flex),
    'changes',       jsonb_build_object('what','slots that would change from today','text',(v_n_make_core+v_n_make_flex)::text,'n',v_n_make_core+v_n_make_flex),
    'wanted',        jsonb_build_object('what','slots members want more of','text', v_n_wanted::text, 'n', v_n_wanted),
    'collecting',    jsonb_build_object('what','slots still collecting data','text', v_n_collecting::text, 'n', v_n_collecting),
    'coaches',       jsonb_build_object('what','instructors looked at','text', v_n_coaches::text, 'n', v_n_coaches),
    'nudge',         jsonb_build_object('what','members to nudge','text', v_n_nudge::text, 'n', v_n_nudge));

  v_allowed := to_jsonb(array[v_n_core::text, v_n_flex::text, (v_n_make_core+v_n_make_flex)::text,
                              v_n_wanted::text, v_n_collecting::text, v_n_coaches::text, v_n_nudge::text]);

  return jsonb_build_object(
    'week', p_week, 'flex_min', v_flexmin,
    'coaches', v_coaches, 'wanted', v_wanted, 'nudge', v_nudge,
    'summary', jsonb_build_object('text', v_summary_text, 'figures', v_figures, 'allowed', v_allowed));
end $function$;

CREATE OR REPLACE FUNCTION public.generate_morning_brief(p_studio_id uuid, p_for_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz        text;
  v_cur       text;
  v_date      date;
  v_max       int;
  v_dedupe    int;
  n_kept      int;
  v_summary   text;
  v_ids       uuid[];
  v_brief_id  uuid;
begin
  if not is_manager_up(p_studio_id)
     and not is_platform_admin()
     and not is_service_context() then
    raise exception 'only owners, managers or the scheduler may generate a brief'
      using errcode = 'PT403';
  end if;

  select timezone, currency into v_tz, v_cur from studios where id = p_studio_id;
  if v_tz is null then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;

  v_date   := coalesce(p_for_date, (now() at time zone v_tz)::date);
  v_max    := insight_threshold(p_studio_id, 'max_insights')::int;
  v_dedupe := insight_threshold(p_studio_id, 'dedupe_days')::int;

  -- Dropped first, not merely created. `on commit drop` cleans up at COMMIT,
  -- and the scheduler loops over every due studio inside ONE transaction — so
  -- the second studio hit "relation _cand already exists" and failed, and with
  -- ten design partners nine briefs would fail every morning while the first
  -- one looked fine. Exactly the shape of the generate_demo_data() bug already
  -- in CLAUDE.md, which is why that note says "once per transaction".
  -- Checked rather than DROP IF EXISTS, which emits a NOTICE every time it
  -- finds nothing — ninety-six runs a day of "table _cand does not exist,
  -- skipping" in the cron log is how real messages get missed.
  if to_regclass('pg_temp._cand') is not null then
    drop table _cand;
  end if;
  create temp table _cand (
    type text, severity text, rank int,
    title text, observation text, why_it_matters text, recommended_action text,
    action_type text, action_payload jsonb,
    subject_type text, subject_id uuid,
    estimated_impact_cents int
  ) on commit drop;

  insert into _cand
  select 'retention_risk', 'warning', 2,
         m.first_name || ' ' || m.last_name || ' is drifting',
         m.health_reason,
         'They are still a member and have not decided to leave. The gap is the moment to say something.',
         'Send them a note — the draft is already written.',
         'message_member',
         jsonb_build_object('member_id', m.id,
                            'href', '/members/' || m.id || '/message'),
         'member', m.id,
         coalesce((select ms.price_cents from memberships ms
                    where ms.member_id = m.id
                      and ms.status not in ('cancelled','expired')
                    order by ms.starts_on desc limit 1), 0)
    from members m
   where m.studio_id = p_studio_id
     and m.status = 'active'
     and m.health_band in ('at_risk','drifting')
     and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
     and m.health_signals ->> 0 = 'rhythm_deviation';

  insert into _cand
  select 'payment_failed', 'urgent', 1,
         m.first_name || ' ' || m.last_name || ' cannot book',
         'Their membership is past due, so booking is closed to them until it is settled.',
         'This is money already earned and not collected, and they cannot use what they are paying for.',
         'Tell them the card failed and how to fix it.',
         'message_member',
         jsonb_build_object('member_id', m.id,
                            'href', '/members/' || m.id || '/message'),
         'member', m.id,
         ms.price_cents
    from memberships ms
    join members m on m.id = ms.member_id
   where ms.studio_id = p_studio_id
     and ms.status = 'past_due'
     and m.status = 'active';

  insert into _cand
  select 'new_member_stalled', 'warning', 3,
         m.first_name || ' ' || m.last_name || ' has not got going',
         format('Joined %s days ago, %s visit%s, and nothing booked.',
                v_date - m.joined_on, m.lifetime_visits,
                case when m.lifetime_visits = 1 then '' else 's' end),
         'The first month decides whether someone stays. This is the most rescuable member you have.',
         'Ask how they got on and help them pick a class.',
         'message_member',
         jsonb_build_object('member_id', m.id,
                            'href', '/members/' || m.id || '/message'),
         'member', m.id, 0
    from members m
   where m.studio_id = p_studio_id
     and m.status = 'active'
     and v_date - m.joined_on <= insight_threshold(p_studio_id,'stalled_max_days')::int
     and m.lifetime_visits < insight_threshold(p_studio_id,'stalled_max_visits')::int
     and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
     and not exists (
       select 1 from bookings b
         join class_occurrences o on o.id = b.occurrence_id
        where b.member_id = m.id
          and b.status in ('booked','waitlisted')
          and o.starts_at between now()
              and now() + make_interval(days => insight_threshold(p_studio_id,'stalled_no_booking_days')::int));

  insert into _cand
  select 'milestone_upcoming', 'info', 5,
         m.first_name || ' ' || m.last_name || ' is one visit from ' || t.target,
         format('%s visits so far. The next one makes %s.', m.lifetime_visits, t.target),
         'Noticing is free and it is the kind of thing people tell their friends about.',
         'Say something when they come in.',
         'celebrate',
         jsonb_build_object('member_id', m.id, 'milestone', t.target,
                            'href', '/members/' || m.id),
         'member', m.id, 0
    from members m
    cross join lateral unnest(milestone_visit_targets()) as t(target)
   where m.studio_id = p_studio_id
     and m.status = 'active'
     and t.target - m.lifetime_visits
         between 1 and insight_threshold(p_studio_id,'milestone_within_visits')::int;

  insert into _cand
  select 'milestone_upcoming', 'info', 5,
         m.first_name || ' ' || m.last_name || ' has an anniversary coming up',
         format('%s years with you on %s.',
                extract(year from age(v_date, m.joined_on))::int + 1,
                to_char(m.joined_on, 'FMDD Month')),
         'A year is worth marking, and nobody else is going to mention it.',
         'Say something when they come in.',
         'celebrate',
         jsonb_build_object('member_id', m.id, 'href', '/members/' || m.id),
         'member', m.id, 0
    from members m
   where m.studio_id = p_studio_id
     and m.status = 'active'
     and m.joined_on < v_date - interval '300 days'
     and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
     and ((to_char(m.joined_on, 'MM-DD')::text) in (
            select to_char(v_date + i, 'MM-DD')
              from generate_series(0, insight_threshold(p_studio_id,'milestone_days_ahead')::int) i));

  -- ---- unstaffed_class (Decision 17) ----------------------------------------
  -- §11 lists nine insight types and none of them covers a class with nobody
  -- teaching it. Ranked 1 and 'urgent', above a failed card: a declined card
  -- can be sorted out on Thursday; a 7am class tomorrow with people booked and
  -- no instructor cannot.
  insert into _cand
  select 'unstaffed_class', 'urgent', 1,
         o.name || ' on ' || to_char(o.starts_at at time zone v_tz, 'FMDay') ||
           ' has nobody teaching it',
         case when o.booked_count > 0
              then format('%s member%s booked, and the class is unstaffed.',
                          o.booked_count, case when o.booked_count = 1 then '' else 's' end)
              else 'Published with no instructor, and nobody has picked it up.' end,
         case when o.booked_count > 0
              then 'Members are expecting a class that currently has nobody to run it.'
              else 'It is on the timetable with nobody assigned.' end,
         case when exists (select 1 from shift_applications sa
                            where sa.occurrence_id = o.id and sa.status = 'pending')
              then 'Somebody has applied. Approve them.'
              else 'Assign someone, or leave it open for an instructor to take.' end,
         'open_shift',
         jsonb_build_object('occurrence_id', o.id, 'href', '/schedule?occurrence=' || o.id),
         'occurrence', o.id,
         0
    from class_occurrences o
   where o.studio_id = p_studio_id
     and o.status = 'scheduled'
     and o.staffing <> 'assigned'
     and o.starts_at > now()
     -- The studio's own staffing deadline, in hours, rather than a window of
     -- days invented here. Past it with nobody assigned is precisely the state
     -- the brief exists to surface: a class members can book that nobody has
     -- agreed to teach.
     and o.starts_at < now() + make_interval(hours => coalesce(
           (select st.unstaffed_deadline_hours from studio_settings st
             where st.studio_id = p_studio_id), 48));

  insert into _cand
  select 'class_underfilled', 'info', 4,
         o.name || ' on ' || to_char(o.starts_at at time zone v_tz, 'FMDay') ||
           ' is half empty',
         format('%s of %s booked, against a usual %s%% for this class.',
                o.booked_count, o.capacity, round(h.avg_fill * 100)),
         'A class that normally fills and suddenly does not is worth a look before it runs.',
         'Open the class and see who usually comes.',
         'open_class',
         jsonb_build_object('occurrence_id', o.id, 'href', '/roster/' || o.id),
         'occurrence', o.id,
         (o.capacity - o.booked_count) * coalesce(
           (select price_cents from membership_plans
             where studio_id = p_studio_id and type = 'drop_in' and status = 'active'
             order by price_cents limit 1), 0)
    from class_occurrences o
    join lateral (
      select avg(p.booked_count::numeric / nullif(p.capacity,0)) as avg_fill,
             count(*) as n
        from class_occurrences p
       where p.series_id is not distinct from o.series_id
         and p.studio_id = p_studio_id
         and p.starts_at < now()
         and p.status <> 'cancelled'
    ) h on true
   where o.studio_id = p_studio_id
     and o.status = 'scheduled'
     and o.starts_at between now()
         and now() + make_interval(days => insight_threshold(p_studio_id,'underfilled_window_days')::int)
     and o.capacity > 0
     and o.booked_count::numeric / o.capacity < insight_threshold(p_studio_id,'underfilled_pct')
     and h.n >= insight_threshold(p_studio_id,'underfilled_min_history')::int
     and h.avg_fill > insight_threshold(p_studio_id,'underfilled_series_pct');

  insert into _cand
  select 'class_overfilled', 'info', 4,
         nxt.name || ' has been full for ' ||
           insight_threshold(p_studio_id,'overfilled_weeks')::int || ' weeks',
         format('Averaging %s%% of capacity. People are being turned away.',
                round(w.min_fill * 100)),
         'A class this full is a second class waiting to be scheduled, or a bigger room.',
         'Open it and see the waitlist.',
         'open_class',
         jsonb_build_object('occurrence_id', nxt.id, 'series_id', w.series_id,
                            'href', '/roster/' || nxt.id),
         'occurrence', nxt.id, 0
    from (
      select p.series_id,
             min(wk.fill) as min_fill
        from class_occurrences p
        join lateral (
          select avg(q.booked_count::numeric / nullif(q.capacity,0)) as fill
            from class_occurrences q
           where q.series_id = p.series_id and q.studio_id = p_studio_id
             and q.starts_at >= now() - make_interval(weeks => 1)
             and q.starts_at < now()
        ) wk on true
       where p.studio_id = p_studio_id and p.series_id is not null
       group by p.series_id
    ) w
    join lateral (
      select o.id, o.name from class_occurrences o
       where o.series_id = w.series_id and o.starts_at > now()
         and o.status = 'scheduled'
       order by o.starts_at limit 1
    ) nxt on true
   where w.min_fill >= insight_threshold(p_studio_id,'overfilled_pct');

  if insight_threshold(p_studio_id, 'challenge_enabled') >= 1 then
    insert into _cand
    select 'challenge_opportunity', 'info', 6,
           'Enough members for a challenge',
           format('%s members are coming regularly and none of them is in a challenge.',
                  count(*)),
           'A challenge gives regulars a reason to come more often without discounting anything.',
           'Launch one.',
           'launch_challenge',
           jsonb_build_object('href', '/challenges/new'),
           'studio', p_studio_id, 0
      from members m
     where m.studio_id = p_studio_id and m.status = 'active'
       and m.health_band = 'healthy'
       and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
    having count(*) >= insight_threshold(p_studio_id,'challenge_min_members')::int;
  end if;

  -- ---- cover_unanswered (Decision 18) ---------------------------------------
  -- RANK 0, above unstaffed_class, which Decision 17 put above a declined card.
  -- An unanswered cover request inside the escalation window is the same
  -- emergency as a class with nobody teaching it, arriving earlier and still
  -- fixable — and it is only an emergency BECAUSE approval is required. Outside
  -- the window it is rank 1: still urgent, not yet the loudest thing.
  insert into _cand
  select 'cover_unanswered',
         'urgent',
         case when cr_urgent then 0 else 1 end,
         v_who || ' needs cover for ' || v_cls ||
           case when cr_urgent then ' in ' || v_left else '' end,
         case when v_booked > 0
              then format('Asked %s and nobody has answered. %s member%s booked.',
                          v_ago, v_booked,
                          case when v_booked = 1 then ' is' else 's are' end)
              else format('Asked %s and nobody has answered.', v_ago) end,
         case when cr_urgent
              then 'They are still on the class until somebody decides, and the class is about to run.'
              else 'They stay on the class until this is answered, so nothing is broken yet — but nothing is arranged either.' end,
         'Assign someone, or open it up for another instructor.',
         'cover_request',
         jsonb_build_object('request_id', cr_id, 'occurrence_id', cr_occ,
                            'href', '/shifts/cover?request=' || cr_id),
         'occurrence', cr_occ,
         0
    from (
      select cr.id as cr_id, cr.occurrence_id as cr_occ,
             i.display_name as v_who, o.name as v_cls, o.booked_count as v_booked,
             o.starts_at <= now() + make_interval(
               hours => coalesce(st.cover_escalation_hours, 4)) as cr_urgent,
             case when extract(epoch from o.starts_at - now()) < 3600
                  then round(extract(epoch from o.starts_at - now()) / 60) || ' minutes'
                  else round(extract(epoch from o.starts_at - now()) / 3600) || ' hours' end as v_left,
             case when now() - cr.requested_at < interval '1 hour'
                  then round(extract(epoch from now() - cr.requested_at) / 60) || ' minutes ago'
                  when now() - cr.requested_at < interval '48 hours'
                  then round(extract(epoch from now() - cr.requested_at) / 3600) || ' hours ago'
                  else round(extract(epoch from now() - cr.requested_at) / 86400) || ' days ago' end as v_ago
        from cover_requests cr
        join class_occurrences o on o.id = cr.occurrence_id
        join instructors i       on i.id = cr.instructor_id
        left join studio_settings st on st.studio_id = cr.studio_id
       where cr.studio_id = p_studio_id
         and cr.status = 'pending'
         and o.status = 'scheduled'
         and o.starts_at > now()
    ) c;

  -- ---- commitment_shortfall (Decision 18) -----------------------------------
  -- The entire reason instructor_commitments exists. A three-month agreement
  -- that quietly ran at six classes a week instead of nine is a conversation
  -- that has to happen in week three; found in month three it is a grievance.
  -- Consecutive weeks, not a total: one week under is a holiday and everybody
  -- at the studio already knows about it.
  insert into _cand
  select 'commitment_shortfall', 'warning', 3,
         v_name || ' is under what was agreed',
         format('%s week%s in a row below %s classes — %s.',
                v_weeks, case when v_weeks = 1 then '' else 's' end,
                v_min, v_detail),
         'They committed to a weekly minimum and the weeks are going by. This is a conversation, not a problem yet.',
         'Have a word before it becomes three months of it.',
         'open_instructor',
         jsonb_build_object('instructor_id', v_iid,
                            'href', '/instructors/' || v_iid),
         'instructor', v_iid,
         0
    from (
      select c.instructor_id as v_iid, i.display_name as v_name,
             c.min_per_week as v_min,
             (select count(*) from unnest(w.loads) l where l < c.min_per_week)::int as v_weeks,
             array_to_string(w.loads, ', ') as v_detail
        from instructor_commitments c
        join instructors i on i.id = c.instructor_id
        join lateral (
          -- The most recent N COMPLETE weeks, newest last.
          select array_agg(classes order by week_start) as loads
            from (select * from instructor_weekly_load(c.instructor_id,
                    insight_threshold(p_studio_id,'commitment_weeks')::int)
                   order by week_start desc
                   limit insight_threshold(p_studio_id,'commitment_weeks')::int) z
        ) w on true
       where c.studio_id = p_studio_id
         and c.status = 'active'
         and c.min_per_week > 0
         and c.starts_on <= v_date
         and (c.ends_on is null or c.ends_on >= v_date)
         -- Every one of the last N weeks under. `all` rather than a count, so a
         -- good week resets it — which is what "persistently" has to mean.
         and w.loads is not null
         and array_length(w.loads, 1) >= insight_threshold(p_studio_id,'commitment_weeks')::int
         and not exists (select 1 from unnest(w.loads) l where l >= c.min_per_week)
    ) s;

  -- ---- studio_closed_with_bookings (migration 074) --------------------------
  -- Closing the studio cancels what is already on the calendar, so a class
  -- inside a closure is one that arrived AFTER it: typed in by hand, or dragged
  -- there. Nobody meant that, and the members booked on it think they have a
  -- class. Ranked beside an unstaffed class because it is the same shape — a
  -- room of people expecting a session that is not going to happen.
  insert into _cand
  select 'studio_closed_with_bookings', 'warning', 1,
         'Classes on a day the studio is shut',
         -- The reason is free text a studio wrote, so it is QUOTED as its own
         -- clause rather than folded into a sentence: "closed for Closed for
         -- Christmas" is what folding it produced.
         format('%s on %s, and you are shut that day — "%s". %s still booked.',
                case when v_n = 1 then '1 class' else v_n || ' classes' end,
                to_char(v_when, 'FMDD FMMonth'), v_why,
                case when v_bk = 1 then '1 member is' else v_bk || ' members are' end),
         'They are expecting a class. The closure did not remove these because '
         'they were put on the calendar after it.',
         'Cancel them, or lift the closure for that day.',
         'open_schedule',
         jsonb_build_object('href', '/schedule?d=' || v_when || '&view=day',
                            'date', v_when),
         'studio', p_studio_id,
         0
    from (
      select (o.starts_at at time zone v_tz)::date as v_when,
             min(cl.reason) as v_why,
             count(*)::int as v_n,
             coalesce(sum((select count(*) from bookings b
                            where b.occurrence_id = o.id
                              and b.status in ('booked','waitlisted','pending_payment'))), 0)::int as v_bk
        from class_occurrences o
        join studio_closures cl
          on cl.studio_id = o.studio_id
         and (o.starts_at at time zone v_tz)::date between cl.starts_on and cl.ends_on
         and (cl.starts_at_time is null
              or ((o.starts_at at time zone v_tz)::time < cl.ends_at_time
                  and (o.ends_at at time zone v_tz)::time > cl.starts_at_time))
       where o.studio_id = p_studio_id
         and o.status = 'scheduled'
         and o.starts_at > now()
       group by 1
       having coalesce(sum((select count(*) from bookings b
                             where b.occurrence_id = o.id
                               and b.status in ('booked','waitlisted','pending_payment'))), 0) > 0
    ) z;


  -- ---- month_unpublished (Decision 25) --------------------------------------
  -- The loudest thing this brief can say. A studio that publishes its months
  -- and has not published the one about to start — or the one that HAS
  -- started — has a timetable members cannot see and cannot book, and nothing
  -- inside the staff app looks broken: the calendar is full and only the
  -- member app is empty. Ranked 0, above an unstaffed class, because it is
  -- every class at once. One candidate per studio, naming the earliest month
  -- in that state. Absent entirely for a studio with the switch off.
  insert into _cand
  select 'month_unpublished', 'urgent', 0,
         v_label || case when v_started then ' has started and is not published'
                         else ' starts in ' || v_days || case when v_days = 1 then ' day' else ' days' end
                              || ' and is not published' end,
         format('%s class%s on it that members cannot see or book.',
                v_n, case when v_n = 1 then ' is' else 'es are' end)
         || case when v_started then ' Nothing this month is bookable until it is published.' else '' end,
         'Members can only book as far as the published month. Until this one is out, the timetable looks empty to them.',
         'Publish it — with holes if you must; they become open shifts.',
         'open_publication',
         jsonb_build_object('href', '/publish?m=' || to_char(v_month, 'YYYY-MM'), 'month', v_month),
         'studio', p_studio_id,
         0
    from (
      select m.month as v_month, to_char(m.month, 'FMMonth') as v_label,
             m.month <= v_date as v_started,
             greatest(0, m.month - v_date) as v_days,
             m.n as v_n
        from (
          select date_trunc('month', o.starts_at at time zone v_tz)::date as month, count(*)::int as n
            from class_occurrences o
           where o.studio_id = p_studio_id and o.status = 'scheduled'
             and o.starts_at >= now()
           group by 1) m
       where publication_enabled(p_studio_id)
         and m.month >= date_trunc('month', v_date)::date
         and m.month <= v_date + insight_threshold(p_studio_id, 'month_unpublished_days')::int
         and not exists (select 1 from schedule_publications sp
                          where sp.studio_id = p_studio_id and sp.month = m.month)
       order by m.month
       limit 1
    ) z;

  -- ---- month_roster_unconfirmed (Decision 25) -------------------------------
  -- A published month starting within the window whose roster an instructor
  -- was SENT and has not confirmed. One per instructor, so the button opens
  -- the month with that person in the list. Somebody who could not be sent it
  -- (no login) is not chased here — the publish result already named them and
  -- a brief item asking somebody to confirm an email they never got would be
  -- the insight-without-a-button mistake.
  insert into _cand
  select 'month_roster_unconfirmed', 'warning', 2,
         i.display_name || ' has not confirmed ' || to_char(rc.month, 'FMMonth'),
         format('Sent their roster %s — %s class%s — and %s starts in %s day%s.',
                to_char(rc.notified_at at time zone v_tz, 'FMDD FMMonth'),
                rc.classes_at_notify, case when rc.classes_at_notify = 1 then '' else 'es' end,
                to_char(rc.month, 'FMMonth'),
                greatest(0, rc.month - v_date), case when greatest(0, rc.month - v_date) = 1 then '' else 's' end),
         'An unconfirmed month is a month you are assuming. The week-by-week check-in only starts once it does.',
         'Ask them, or confirm it for them if they have said yes some other way.',
         'open_publication',
         jsonb_build_object('href', '/publish?m=' || to_char(rc.month, 'YYYY-MM'),
                            'month', rc.month, 'instructor_id', rc.instructor_id),
         'instructor', rc.instructor_id,
         0
    from roster_confirmations rc
    join instructors i on i.id = rc.instructor_id
   where rc.studio_id = p_studio_id
     and rc.notified_at is not null
     and rc.confirmed_at is null
     and i.status = 'active'
     and rc.month > v_date
     and rc.month <= v_date + insight_threshold(p_studio_id, 'roster_unconfirmed_days')::int
     and exists (select 1 from schedule_publications sp
                  where sp.studio_id = p_studio_id and sp.month = rc.month);


  -- Decision 78: a single summary insight — how many free-class members have not
  -- converted. Only when the convert sequence is on (an off studio shows nothing
  -- here, the canary). Studio-wide, so no single member subject; the button opens
  -- the retention list. The count is retention_unconverted_count, read through
  -- retention_board, so the brief and the screen can never disagree.
  if coalesce((select convert_sequence_enabled from studio_settings where studio_id = p_studio_id), false) then
    insert into _cand
    select 'unconverted_free', 'warning', 3,
           c.n || ' free-class member' || case when c.n = 1 then '' else 's' end || ' not yet converted',
           'They took a free class and have not booked again.',
           'A first-timer who enjoyed it is the easiest member to win — while it is fresh.',
           'Open the retention list and reach out by hand.',
           'open_retention',
           jsonb_build_object('href', '/retention'),
           'studio', null::uuid,
           0
      from (select retention_unconverted_count(p_studio_id) as n) c
     where c.n > 0;
  end if;

  -- Decision 78c: an at-risk / drifting summary, when retention tasks are on.
  -- A studio-level line (no single member subject); the button opens the list.
  if coalesce((select retention_tasks_enabled from studio_settings where studio_id = p_studio_id), false) then
    insert into _cand
    select 'retention_health', 'warning', 2,
           rc.at_risk || ' member' || case when rc.at_risk = 1 then '' else 's' end
             || ' at risk, ' || rc.drifting || ' drifting',
           'Members whose rhythm has slipped — the band moved before they said anything.',
           'Catching them early is the cheapest member you keep.',
           'Open the retention list — at-risk tasks and drifting members are there.',
           'open_retention',
           jsonb_build_object('href', '/retention'),
           'studio', null::uuid,
           0
      from (select coalesce((retention_counts(p_studio_id) ->> 'at_risk')::int, 0) as at_risk,
                   coalesce((retention_counts(p_studio_id) ->> 'drifting')::int, 0) as drifting) rc
     where rc.at_risk + rc.drifting > 0;
  end if;

  delete from _cand c
   where exists (
     select 1 from ai_insights i
      where i.studio_id = p_studio_id
        and i.type = c.type
        and i.subject_id is not distinct from c.subject_id
        and i.status in ('actioned','dismissed')
        and coalesce(i.actioned_at, i.dismissed_at)
            > now() - make_interval(days => v_dedupe));

  delete from _cand a
   using _cand b
   where a.type = b.type
     and a.subject_id is not distinct from b.subject_id
     and a.ctid > b.ctid;

  delete from _cand a
   using _cand b
   where a.subject_id is not distinct from b.subject_id
     and a.subject_id is not null
     and (b.rank < a.rank or (b.rank = a.rank and b.ctid < a.ctid));

  insert into ai_insights
    (studio_id, type, severity, title, observation, why_it_matters,
     recommended_action, action_type, action_payload, subject_type, subject_id,
     estimated_impact_cents, for_date, status)
  select p_studio_id, c.type, c.severity, c.title, c.observation, c.why_it_matters,
         c.recommended_action, c.action_type, c.action_payload, c.subject_type,
         c.subject_id, nullif(c.estimated_impact_cents, 0), v_date, 'new'
    from (
      select * from _cand
       order by rank, estimated_impact_cents desc nulls last, subject_id
       limit v_max
    ) c
  on conflict (studio_id, type, subject_id, for_date) do update
     set title = excluded.title,
         observation = excluded.observation,
         action_payload = excluded.action_payload,
         estimated_impact_cents = excluded.estimated_impact_cents;

  select count(*), array_agg(id order by
           case severity when 'urgent' then 1 when 'warning' then 2 else 3 end,
           estimated_impact_cents desc nulls last)
    into n_kept, v_ids
    from ai_insights
   where studio_id = p_studio_id and for_date = v_date;

  v_summary := brief_summary(p_studio_id, v_date);

  insert into morning_briefs (studio_id, brief_date, summary, metrics, insight_ids)
  values (p_studio_id, v_date, v_summary,
          jsonb_build_object(
            'insight_count', n_kept,
            'candidates_considered', (select count(*) from _cand),
            'money_at_stake_cents', coalesce((
              select sum(estimated_impact_cents) from ai_insights
               where studio_id = p_studio_id and for_date = v_date), 0),
            'currency', v_cur),
          coalesce(v_ids, '{}'))
  on conflict (studio_id, brief_date) do update
     set summary = excluded.summary,
         metrics = excluded.metrics,
         insight_ids = excluded.insight_ids,
         generated_at = now()
  returning id into v_brief_id;

  return jsonb_build_object('brief_id', v_brief_id, 'for_date', v_date,
                            'insights', n_kept, 'summary', v_summary);
end $function$;

CREATE OR REPLACE FUNCTION public.queue_challenge_opening(p_challenge_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c challenges%rowtype; v_n int := 0; r record;
begin
  select * into c from challenges where id = p_challenge_id;
  if c.id is null or c.audience <> 'member' then return 0; end if;
  for r in select id as member_id from members where studio_id = c.studio_id
               and not coalesce(member_is_creator_only(id), false) loop  -- Decision 134 (b)
    v_n := v_n + case when queue_notification(c.studio_id, r.member_id, 'challenge_opening',
        jsonb_build_object(
          'challenge_title', c.title,
          'goal_line', challenge_goal_line(c.id),
          'reward_line', coalesce(nullif(c.reward_description, ''),
                                  'A healthier habit and something to aim for.'),
          'deadline_word', to_char(c.join_deadline, 'FMDay DD Mon')),
        'challenge_opening:' || p_challenge_id || ':' || r.member_id) is not null
      then 1 else 0 end;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION public.members_list(p_studio_id uuid, p_search text DEFAULT ''::text, p_filter text DEFAULT 'all'::text, p_sort text DEFAULT 'attention'::text, p_page integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_country text;
  v_today date;
  v_tz text;
  v_q text := btrim(coalesce(p_search, ''));
  v_digits text := regexp_replace(coalesce(p_search, ''), '\D', '', 'g');
  v_page int := greatest(coalesce(p_page, 1), 1);
  v_size int := 500;
  v_result jsonb;
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s members' using errcode = 'PT403';
  end if;
  select timezone, country into v_tz, v_country from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  with base as (
    select * from member_plan_overview(p_studio_id)
  ),
  ph as (
    select m.id, m.phone, m.email_status,
           normalise_name(coalesce(m.first_name,'') || ' ' || coalesce(m.last_name,'')) as nn,
           btrim(coalesce(m.last_name,'')) as ln,
           normalise_phone(m.phone, v_country) as np
      from members m
     where m.studio_id = p_studio_id and m.deleted_at is null
  ),
  dup_name as (
    select nn from ph where ln <> '' and nn is not null group by nn having count(*) > 1
  ),
  dup_phone as (
    select np from ph where np is not null group by np having count(*) > 1
  ),
  dup as (
    select p.id,
           (exists (select 1 from dup_name d where d.nn = p.nn and p.ln <> '')
            or exists (select 1 from dup_phone d where d.np = p.np)) as has_duplicate
      from ph p
  ),
  fee_due as (
    select distinct b.member_id
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
      join members mb on mb.id = b.member_id
     where b.studio_id = p_studio_id
       and b.status = 'booked' and b.payment_source = 'comp'
       and mb.reservation_fee_waived_at is null and not b.reservation_fee_waived
       and st.free_first_reservation_from is not null
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()
       and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
       and not exists (select 1 from payments p where p.booking_id = b.id and p.kind = 'reservation_fee'
                        and p.status in ('succeeded','partially_refunded'))
  ),
  needs_waiver as (
    select m.id
      from members m
     where m.studio_id = p_studio_id and m.deleted_at is null
       and coalesce((select require_waiver from studio_settings where studio_id = p_studio_id), false)
       and exists (select 1 from waiver_versions wv where wv.studio_id = p_studio_id)
       and (
         m.waiver_signed_at is null
         or exists (
           select 1 from waiver_versions wv
            where wv.studio_id = p_studio_id and wv.requires_resign
              and wv.created_at = (select max(created_at) from waiver_versions where studio_id = p_studio_id)
              and not exists (select 1 from waiver_signatures ws where ws.member_id = m.id and ws.version_id = wv.id))
       )
       and exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                    where b.member_id = m.id and b.status in ('booked','attended','pending_payment','waitlisted')
                      and o.starts_at > now())
  ),
  rows as (
    select base.id, base.first_name, base.last_name, base.email, ph.phone, ph.email_status,
           base.status, base.lifetime_visits, base.last_visit_at, base.user_id,
           base.health_band, base.health_reason,
           base.current_plan_name, base.plan_type, base.expires_on, base.credits_remaining,
           base.plan_state, base.complimentary, base.free_stage, base.has_unpaid_booking,
           base.joined_on, base.reservation_fee_waived,
           coalesce(dup.has_duplicate, false) as has_duplicate,
           (fee_due.member_id is not null) as has_fee_due,
           (needs_waiver.id is not null) as needs_waiver,
           false as deleted,
           coalesce(base.creator_only, false) as creator_only
      from base
      left join ph on ph.id = base.id
      left join dup on dup.id = base.id
      left join fee_due on fee_due.member_id = base.id
      left join needs_waiver on needs_waiver.id = base.id
  ),
  del as (
    select m.id, m.first_name, m.last_name, m.email, m.phone, m.email_status,
           'deleted'::text as status, 0 as lifetime_visits, null::timestamptz as last_visit_at,
           m.user_id, null::text as health_band, null::text as health_reason,
           null::text as current_plan_name, null::text as plan_type,
           null::date as expires_on, null::int as credits_remaining, 'none'::text as plan_state,
           false as complimentary, null::text as free_stage, false as has_unpaid_booking,
           m.joined_on, false as reservation_fee_waived, false as has_duplicate,
           false as has_fee_due, false as needs_waiver, true as deleted,
           false as creator_only,
           m.deleted_at, m.merged_into
      from members m
     where m.studio_id = p_studio_id and m.deleted_at is not null
  ),
  searched as (
    select r.* from rows r
     where v_q = ''
        or (coalesce(r.first_name,'') || ' ' || coalesce(r.last_name,'')) ilike '%' || v_q || '%'
        or coalesce(r.email,'') ilike '%' || v_q || '%'
        or (length(v_digits) >= 4 and regexp_replace(coalesce(r.phone,''), '\D', '', 'g') like '%' || v_digits || '%')
  ),
  searched_del as (
    select d.* from del d
     where v_q = ''
        or (coalesce(d.first_name,'') || ' ' || coalesce(d.last_name,'')) ilike '%' || v_q || '%'
        or coalesce(d.email,'') ilike '%' || v_q || '%'
        or (length(v_digits) >= 4 and regexp_replace(coalesce(d.phone,''), '\D', '', 'g') like '%' || v_digits || '%')
  ),
  counts as (
    select jsonb_build_object(
      -- Decision 134 (b): creator-only members are in no chip but their own.
      'all',           count(*) filter (where not creator_only),
      'active',        count(*) filter (where not creator_only and status = 'active'),
      'leads',         count(*) filter (where not creator_only and status = 'lead'),
      'unpaid',        count(*) filter (where not creator_only and has_unpaid_booking),
      'free_pending',  count(*) filter (where not creator_only and plan_state = 'free_only' and free_stage = 'booked'),
      'attention',     count(*) filter (where not creator_only and (has_fee_due or has_duplicate or needs_waiver)),
      'creators',      count(*) filter (where creator_only),
      'deleted',       (select count(*) from searched_del)
    ) as c from searched
  ),
  filtered as (
    select * from (
      select s.*, null::timestamptz as deleted_at, null::uuid as merged_into from searched s
       where case when p_filter = 'creators' then creator_only
                  else not creator_only and case p_filter
               when 'active'       then status = 'active'
               when 'leads'        then status = 'lead'
               when 'unpaid'       then has_unpaid_booking
               when 'free_pending' then plan_state = 'free_only' and free_stage = 'booked'
               when 'attention'    then has_fee_due or has_duplicate or needs_waiver
               else true
             end end
         and p_filter <> 'deleted'
      union all
      select sd.* from searched_del sd where p_filter = 'deleted'
    ) u
    order by
      case when p_sort = 'name' then lower(coalesce(u.first_name,'') || ' ' || coalesce(u.last_name,'')) end asc,
      case when p_sort = 'last_visit' then u.last_visit_at end desc nulls last,
      case when p_sort = 'joined' then u.joined_on end desc nulls last,
      case when p_sort not in ('name','last_visit','joined')
           then (case when (u.has_fee_due or u.has_duplicate or u.needs_waiver or u.has_unpaid_booking) then 0 else 1 end) end asc,
      u.last_visit_at desc nulls last,
      lower(coalesce(u.first_name,''))
  )
  select jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(row_to_json(f)) from (
        select * from filtered offset (v_page - 1) * v_size limit v_size
      ) f
    ), '[]'::jsonb),
    'counts', (select c from counts),
    'total', (select count(*) from filtered),
    'page', v_page,
    'page_size', v_size
  ) into v_result;

  return v_result;
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_free_first_kpi(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_total int; v_conv int;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'not authorised' using errcode = 'PT403';
  end if;
  if not coalesce((select free_first_class_enabled from studio_settings where studio_id = p_studio_id), false) then
    return null;
  end if;
  select count(*),
         count(*) filter (where exists (select 1 from memberships ms join membership_plans mpx on mpx.id = ms.plan_id where ms.member_id = gp.guest_member_id and mpx.restrictions ->> 'creator_campaign_id' is null))
    into v_total, v_conv
    from guest_passes gp where gp.studio_id = p_studio_id and gp.host_member_id is null;
  if coalesce(v_total, 0) = 0 then return null; end if;
  return jsonb_build_object(
    'key', 'free_first_conversion', 'label', 'First-timers converted',
    'state', case when v_conv = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_conv,
    'sub', 'of ' || v_total || ' free first ' || case when v_total = 1 then 'class' else 'classes' end,
    'href', '/dashboard/free-classes', 'empty_hint', 'None have bought a plan yet.');
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_guest_kpi(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_total int; v_conv int;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'not authorised' using errcode = 'PT403';
  end if;
  if not coalesce((select guest_passes_enabled from studio_settings where studio_id = p_studio_id), false) then
    return null;
  end if;
  select count(*),
         count(*) filter (where exists (select 1 from memberships ms join membership_plans mpx on mpx.id = ms.plan_id where ms.member_id = gp.guest_member_id and mpx.restrictions ->> 'creator_campaign_id' is null))
    into v_total, v_conv
    from guest_passes gp where gp.studio_id = p_studio_id and gp.host_member_id is not null;
  if coalesce(v_total, 0) = 0 then return null; end if;
  return jsonb_build_object(
    'key', 'guest_conversion', 'label', 'Guests converted',
    'state', case when v_conv = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_conv,
    'sub', 'of ' || v_total || ' guest' || case when v_total = 1 then '' else 's' end,
    'href', '/members', 'empty_hint', 'None have bought a plan yet.');
end $function$;

CREATE OR REPLACE FUNCTION public.guest_pass_report(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers read the guest report' using errcode = 'PT403';
  end if;
  return (
    select jsonb_build_object(
      'total',     count(*),
      'attended',  count(*) filter (where gp.status = 'attended'),
      'pending',   count(*) filter (where gp.status in ('invited','confirmed')),
      'converted', count(*) filter (where exists (
                     select 1 from memberships ms join membership_plans mpx on mpx.id = ms.plan_id where ms.member_id = gp.guest_member_id and mpx.restrictions ->> 'creator_campaign_id' is null)),
      'conversion_rate', case when count(*) filter (where gp.status = 'attended') = 0 then null
        else round(100.0 * count(*) filter (where gp.status = 'attended'
               and exists (select 1 from memberships ms join membership_plans mpx on mpx.id = ms.plan_id where ms.member_id = gp.guest_member_id and mpx.restrictions ->> 'creator_campaign_id' is null))
             / count(*) filter (where gp.status = 'attended')) end)
    from guest_passes gp
   where gp.studio_id = p_studio_id and gp.host_member_id is not null);
end $function$;

CREATE OR REPLACE FUNCTION public.free_first_report(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers read this report' using errcode = 'PT403';
  end if;
  return (
    select jsonb_build_object(
      'total',     count(*),
      'attended',  count(*) filter (where gp.status = 'attended'),
      'pending',   count(*) filter (where gp.status in ('invited','confirmed')),
      'converted', count(*) filter (where exists (
                     select 1 from memberships ms join membership_plans mpx on mpx.id = ms.plan_id where ms.member_id = gp.guest_member_id and mpx.restrictions ->> 'creator_campaign_id' is null)),
      'conversion_rate', case when count(*) filter (where gp.status = 'attended') = 0 then null
        else round(100.0 * count(*) filter (where gp.status = 'attended'
               and exists (select 1 from memberships ms join membership_plans mpx on mpx.id = ms.plan_id where ms.member_id = gp.guest_member_id and mpx.restrictions ->> 'creator_campaign_id' is null))
             / count(*) filter (where gp.status = 'attended')) end)
    from guest_passes gp
   where gp.studio_id = p_studio_id and gp.host_member_id is null);
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_free_first_members(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_members jsonb; v_brought int;
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s members' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios s where s.id = p_studio_id;

  select coalesce(jsonb_agg(row order by free_at desc), '[]'::jsonb)
    into v_members
  from (
    select gp.guest_member_id as member_id,
           coalesce(o.starts_at, gp.created_at) as free_at,
           jsonb_build_object(
             'member_id', gp.guest_member_id,
             'name', (m.first_name || ' ' || m.last_name),
             'free_class_date', (coalesce(o.starts_at, gp.created_at) at time zone v_tz)::date,
             'converted', conv.membership_id is not null,
             'plan_bought', conv.plan_name
           ) as row
      from guest_passes gp
      join members m on m.id = gp.guest_member_id
      left join bookings b on b.id = gp.guest_booking_id
      left join class_occurrences o on o.id = b.occurrence_id
      left join lateral (
        select ms.id as membership_id, mp.name as plan_name
          from memberships ms
          join membership_plans mp on mp.id = ms.plan_id
         where ms.member_id = gp.guest_member_id
           and mp.restrictions ->> 'creator_campaign_id' is null  -- Decision 134 (b)
         order by ms.created_at
         limit 1
      ) conv on true
     where gp.studio_id = p_studio_id and gp.host_member_id is null
  ) t;

  select count(*) into v_brought
    from guest_passes gp
   where gp.studio_id = p_studio_id and gp.host_member_id is not null;

  return jsonb_build_object('members', v_members, 'brought_by_member', coalesce(v_brought, 0));
end $function$;

CREATE OR REPLACE FUNCTION public.notification_wanted(p_member_id uuid, p_template text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p notification_preferences%rowtype; v_ok boolean;
begin
  -- Decision 97 (b): a test account gets no campaign, sequence or rescue email.
  -- Its own booking and purchase emails still send.
  if (p_template = 'campaign' or left(p_template, 9) = 'campaign_' or left(p_template, 8) = 'convert_'
      or left(p_template, 5) = 'keep_' or left(p_template, 10) = 'retention_' or p_template = 'retention'
      or left(p_template, 16) = 'checkout_rescue_')
     and coalesce((select is_test_account from members where id = p_member_id), false) then
    return false;
  end if;

  -- Decision 134 (b): a creator-only member is not a member: no convert, keep,
  -- challenge opening or announcement email. creator_* and their own booking
  -- emails still go.
  if (left(p_template, 8) = 'convert_' or left(p_template, 5) = 'keep_'
      or p_template in ('challenge_opening', 'announcement_posted'))
     and coalesce(member_is_creator_only(p_member_id), false) then
    return false;
  end if;

  if p_template = 'campaign'
     or p_template = any(array['convert_week_2','convert_week_3','convert_week_4','convert_week_5','convert_week_6','convert_monthly','campaign_try_format','campaign_free_waiting']) then
    select (marketing_opt_in and marketing_unsubscribed_at is null) into v_ok
      from members where id = p_member_id;
    return coalesce(v_ok, false);
  end if;

  if left(p_template, 8) = 'convert_' or left(p_template, 5) = 'keep_'
     or left(p_template, 10) = 'retention_' or p_template = 'retention' then
    select sequence_email into v_ok from notification_preferences where member_id = p_member_id;
    return coalesce(v_ok, true);
  end if;

  if p_template in ('class_cancelled', 'instructor_substituted',
                    'payment_failed', 'staff_message', 'class_moved',
                    'member_invite', 'guest_invite', 'guest_host_cancelled',
                    'guest_waiver_reminder', 'guest_waiver_host_nudge',
                    'flex_booking_confirmed', 'flex_booking_not_confirmed',
                    'free_booking_confirmed', 'free_booking_not_confirmed',
                    'membership_ended', 'membership_frozen', 'walk_in_welcome', 'day_tier_flex') then
    return true;
  end if;

  select * into p from notification_preferences where member_id = p_member_id;
  if not found then
    return true;
  end if;

  return case p_template
    when 'booking_confirmed' then p.booking_email
    when 'flex_booking_pending' then p.booking_email
    when 'free_booking_pending' then p.booking_email
    when 'class_reminder'    then p.reminder_email
    when 'waitlist_offer'    then p.waitlist_email
    when 'waitlist_missed'   then p.waitlist_email
    when 'credit_expiry'     then p.credit_expiry_email
    when 'milestone'         then p.milestone_email
    when 'challenge_started' then p.challenge_email
    when 'challenge_ending'  then p.challenge_email
    when 'challenge_completed' then p.challenge_email
    else true
  end;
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
    'creator_insights_received', 'creator_fix_requested']
$function$;

CREATE OR REPLACE FUNCTION public.guard_member_self_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  owned constant text[] := array[
    'preferred_name', 'phone', 'avatar_url', 'emergency_contact',
    'address', 'date_of_birth', 'marketing_opt_in', 'updated_at'
  ];
  waiver_cols constant text[] := array['waiver_signed_at', 'updated_at'];
  health_cols constant text[] := array['health_band', 'health_reason',
                                       'health_signals', 'health_computed_at', 'updated_at'];
  desk_pay_cols constant text[] := array['desk_pay_blocked_at', 'desk_pay_blocked_reason', 'updated_at'];
  -- Decision 134 (b): a creator's first real membership dates joined_on. NARROW.
  creator_join_cols constant text[] := array['joined_on', 'updated_at'];
  -- Decision 114: the member turns marketing back on under Account -> Emails.
  marketing_cols constant text[] := array['marketing_opt_in', 'marketing_unsubscribed_at', 'updated_at'];
  -- Decision 118: claiming a paid plan makes a lead active (Decision 15). NARROW.
  claim_cols constant text[] := array['status', 'updated_at'];
  -- Decision 69 / 97: the exact set the scrub (and a merge) sets. NARROW.
  delete_cols constant text[] := array[
    'first_name', 'last_name', 'email', 'phone', 'date_of_birth', 'avatar_url',
    'address', 'emergency_contact', 'preferred_name', 'source', 'status',
    'marketing_opt_in', 'marketing_unsubscribed_at',
    'health_band', 'health_reason', 'health_signals', 'health_computed_at',
    'deleted_at', 'merged_into', 'merged_at', 'user_id', 'updated_at'
  ];
begin
  if is_service_context() then
    return new;
  end if;
  if coalesce(current_setting('studiior.creator_joined', true), '') = '1' then
    if (to_jsonb(new) - creator_join_cols) <> (to_jsonb(old) - creator_join_cols) then
      raise exception 'a creator joining may set only joined_on'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.waiver_signing', true), '') = '1' then
    if (to_jsonb(new) - waiver_cols) <> (to_jsonb(old) - waiver_cols) then
      raise exception 'waiver signing may set only the signature timestamp'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.checkin_health', true), '') = '1' then
    if (to_jsonb(new) - health_cols) <> (to_jsonb(old) - health_cols) then
      raise exception 'the check-in health cascade may set only the health columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.account_deleting', true), '') = '1' then
    if (to_jsonb(new) - delete_cols) <> (to_jsonb(old) - delete_cols) then
      raise exception 'account deletion may set only the scrub columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.desk_pay_system', true), '') = '1' then
    if (to_jsonb(new) - desk_pay_cols) <> (to_jsonb(old) - desk_pay_cols) then
      raise exception 'the desk-pay block may set only the desk-pay columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.marketing_consent', true), '') = '1' then
    if (to_jsonb(new) - marketing_cols) <> (to_jsonb(old) - marketing_cols) then
      raise exception 'a marketing consent change may set only the marketing columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.plan_claim', true), '') = '1' then
    if (to_jsonb(new) - claim_cols) <> (to_jsonb(old) - claim_cols) then
      raise exception 'claiming a plan may set only the member status'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if is_desk_up(new.studio_id) then
    return new;
  end if;
  if old.user_id is null then
    return new;
  end if;
  if auth.uid() is null or old.user_id is distinct from auth.uid() then
    return new;
  end if;
  if (to_jsonb(new) - owned) <> (to_jsonb(old) - owned) then
    raise exception 'a member may change their own contact details, not their membership'
      using errcode = 'PT403',
            hint = 'Editable by the member: ' || array_to_string(owned, ', ')
                   || '. Everything else is the studio''s to set.';
  end if;
  return new;
end $function$;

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
           case when bk.starts_at is not null
                then date_trunc('month', bk.starts_at at time zone v_tz)::date end as round,
           (pr.p ->> 'post_due')::date as posting_due,
           (pr.p ->> 'insights_due')::date as insights_due,
           (pr.p ->> 'selection_date')::date as selection_date,
           coalesce((pr.p ->> 'locked')::boolean, false) as locked,
           jsonb_build_object('post', pr.p -> 'post', 'insights', pr.p -> 'insights') as deliverables,
           null::numeric as average_score,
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
      'scored', 0,
      'winners_this_round', (select count(*) from creator_applicants a
                               where a.campaign_id = c.id and a.decision = 'winner' and a.decision_round = v_this)),
    'applicants', rows);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_home(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    -- Decision 134 (b): status, due days, the lock and what is in.
    'progress', creator_progress_run(a.id, now()),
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
                                          'name', coalesce(o.name, ct.name),
                                          -- Decision 134 (a): confirmed, or how many more it waits for
                                          -- (the minimum less the paid seats, the member chip's count).
                                          'confirmed', (o.status = 'scheduled' and (o.committed_at is not null
                                                        or o.flex_reached_minimum_at is not null)),
                                          'waiting_for', case
                                            when o.status = 'scheduled' and o.committed_at is null
                                             and o.flex_reached_minimum_at is null and o.held_open_until is null
                                             and coalesce(o.flex, false)
                                            then greatest(coalesce(o.minimum_bookings, 1)
                                                          - coalesce(occurrence_paid_count_run(o.id), 0), 0) end)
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
end $function$;

-- =============================================================================
-- 6. The five creator emails (default wording, and Reform's sign-off)
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_post_reminder', 'Your creator post is due {due_when}',
'Hi {first_name},

A quick reminder that your creator post is due {due_when}. Post on Instagram, then add {deliverables_line} on your creator page.

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>A quick reminder that your creator post is due {due_when}. Post on Instagram, then add {deliverables_line} on your creator page.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (b). Two days before the post is due and on the day, while the post is not in.'),
('creator_insights_reminder', 'Your post insights are due {due_when}',
'Hi {first_name},

A quick reminder that your post insights are due {due_when}. Add a screenshot of your insights on your creator page, and the numbers if you have them.

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>A quick reminder that your post insights are due {due_when}. Add a screenshot of your insights on your creator page, and the numbers if you have them.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (b). Two days before the insights are due and on the day, while they are not in.'),
('creator_post_received', 'Thank you, we have your post',
'Hi {first_name},

Thank you for your post! We have everything we need for now.

Your insights are due on {insights_due}. Give the post a few days, then add a screenshot of its insights on your creator page.

Winners for {round_month} are chosen on {selection_date}.

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you for your post! We have everything we need for now.</p><p>Your insights are due on {insights_due}. Give the post a few days, then add a screenshot of its insights on your creator page.</p><p>Winners for {round_month} are chosen on {selection_date}.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (b). Once, when the creator first submits their post.'),
('creator_insights_received', 'Thank you, we have your insights',
'Hi {first_name},

Thank you for sending your insights. That is everything for {round_month}.

Winners are chosen on {selection_date}, and we will be in touch then.

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you for sending your insights. That is everything for {round_month}.</p><p>Winners are chosen on {selection_date}, and we will be in touch then.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (b). Once, when the creator first submits their insights.'),
('creator_fix_requested', 'A small fix for your {step_name}',
'Hi {first_name},

Could you take another look at your {step_name}? Here is the note from the studio:

{fix_note_text}

You can update it on your creator page before {selection_date}.

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Could you take another look at your {step_name}? Here is the note from the studio:</p>{fix_note_html}<p>You can update it on your creator page before {selection_date}.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (b). When staff press Needs a fix on a submitted post or insights; carries the note.')
on conflict (key) do nothing;

-- Reform's own sign-off (members sign off as RPC Studio).
insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, v.key, v.subject, v.body, v.html, v.body
  from studios s
 cross join (values
  ('creator_post_reminder', 'Your creator post is due {due_when}',
'Hi {first_name},

A quick reminder that your creator post is due {due_when}. Post on Instagram, then add {deliverables_line} on your creator page.

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>A quick reminder that your creator post is due {due_when}. Post on Instagram, then add {deliverables_line} on your creator page.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('creator_insights_reminder', 'Your post insights are due {due_when}',
'Hi {first_name},

A quick reminder that your post insights are due {due_when}. Add a screenshot of your insights on your creator page, and the numbers if you have them.

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>A quick reminder that your post insights are due {due_when}. Add a screenshot of your insights on your creator page, and the numbers if you have them.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('creator_post_received', 'Thank you, we have your post',
'Hi {first_name},

Thank you for your post! We have everything we need for now.

Your insights are due on {insights_due}. Give the post a few days, then add a screenshot of its insights on your creator page.

Winners for {round_month} are chosen on {selection_date}.

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Thank you for your post! We have everything we need for now.</p><p>Your insights are due on {insights_due}. Give the post a few days, then add a screenshot of its insights on your creator page.</p><p>Winners for {round_month} are chosen on {selection_date}.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('creator_insights_received', 'Thank you, we have your insights',
'Hi {first_name},

Thank you for sending your insights. That is everything for {round_month}.

Winners are chosen on {selection_date}, and we will be in touch then.

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Thank you for sending your insights. That is everything for {round_month}.</p><p>Winners are chosen on {selection_date}, and we will be in touch then.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('creator_fix_requested', 'A small fix for your {step_name}',
'Hi {first_name},

Could you take another look at your {step_name}? Here is the note from the studio:

{fix_note_text}

You can update it on your creator page before {selection_date}.

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Could you take another look at your {step_name}? Here is the note from the studio:</p>{fix_note_html}<p>You can update it on your creator page before {selection_date}.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>')
 ) as v(key, subject, body, html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- 7. Grants: closed by default (by OID). The creator's two submits and the
--    staff fix are authenticated (each guards itself); everything else new is
--    internal. The re-issued readers keep their grants (create or replace),
--    except member_plan_overview, dropped and recreated, re-granted here.
-- =============================================================================
do $$
declare r record; n int := 0; m int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('member_is_creator_only', 'creator_link_ok', 'creator_deliverables_line',
                                'creator_progress_run', 'creator_status_run', 'creator_upload_check_run',
                                'creator_submit_post', 'creator_submit_insights', 'creator_request_fix',
                                'sweep_creator_reminders', 'tg_creator_joins_as_member', 'member_plan_overview',
                                'creator_applicant_is_mine', 'creator_deliverable_is_mine', 'creator_upload_path_is_mine') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
    if r.proname in ('creator_submit_post', 'creator_submit_insights', 'creator_request_fix', 'member_plan_overview',
                     'creator_applicant_is_mine', 'creator_deliverable_is_mine', 'creator_upload_path_is_mine') then
      execute format('grant execute on function %s to authenticated', r.sig);
      m := m + 1;
    end if;
  end loop;
  if n <> 15 or m <> 7 then raise exception 'expected 15 functions (7 authenticated), matched % (%)', n, m; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('authenticated', 'member_is_creator_only(uuid)', 'execute')
     or has_function_privilege('authenticated', 'creator_progress_run(uuid, timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'creator_status_run(uuid, timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'sweep_creator_reminders(timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'creator_upload_check_run(uuid, text)', 'execute')
     or has_function_privilege('anon', 'creator_submit_post(uuid, text, text, text)', 'execute')
     or has_function_privilege('anon', 'creator_request_fix(uuid, text, text)', 'execute')
     or has_function_privilege('anon', 'member_plan_overview(uuid)', 'execute') then
    raise exception 'a Decision 134 (b) function is reachable by the wrong role';
  end if;
  if not has_function_privilege('authenticated', 'member_plan_overview(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'members_list(uuid, text, text, text, integer)', 'execute')
     or not has_function_privilege('authenticated', 'creator_home(uuid)', 'execute') then
    raise exception 'a reader lost its authenticated grant';
  end if;
  if has_table_privilege('anon', 'creator_deliverables', 'select')
     or has_table_privilege('authenticated', 'creator_deliverables', 'insert')
     or has_table_privilege('authenticated', 'creator_uploads', 'update') then
    raise exception 'a Decision 134 (b) table is client-writable';
  end if;
end $$;
