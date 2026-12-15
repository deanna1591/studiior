-- Decision 134 (p): Creator Collab public numbers and automatic ranking.
-- creates: creator_post_key(text), creator_points(bigint, bigint, bigint, bigint, bigint), creator_link_unreadable_run(uuid, text), creator_round_lock_run(uuid, date), creator_reel_score_run(uuid, timestamptz), creator_round_ranking_run(uuid, date, timestamptz), creator_suggest_open_run(uuid, date, timestamptz), creator_read_items_run(uuid, timestamptz), creator_read_due_run(uuid, timestamptz), creator_read_post_run(uuid, text), creator_read_finish_run(uuid), creator_read_begin_run(uuid, text, uuid, timestamptz), creator_read_apply_run(uuid, int, jsonb), sweep_creator_reads(timestamptz), creator_read_next_run(uuid, timestamptz), creator_read_alert_run(uuid, timestamptz), creator_read_now(uuid), creator_numbers_enter(uuid, jsonb), creator_confirm_winners(uuid, date, uuid[], text)
-- re-issues: creator_progress_run(uuid,timestamp with time zone), creator_owes_run(uuid,timestamp with time zone), creator_remind_payload_run(uuid,timestamp with time zone), sweep_creator_reminders(timestamp with time zone), member_creator_open_run(uuid), creator_submit_post(uuid,text,text,text), creator_submit_insights(uuid,text[],integer,integer,integer,integer,integer), creator_staff_submit(uuid,jsonb), creator_staff_add_board(uuid), creator_request_fix(uuid,text,text), creator_home_run(uuid,uuid), creator_campaign_save(uuid,uuid,jsonb), creator_applicant_rows(uuid), creator_campaign_overview(uuid), template_sample_context(uuid,text,text), push_templates(), creator_leaderboard(uuid,date), daily_money_check(uuid)
--
-- Migration 431, Step 77. Creators send links only from the January 2027 round.
-- Every 2 days the database asks the app (signed with the studio's dispatch key,
-- Decision 128) to read each submitted post's public numbers through Apify; the
-- token lives only in the app's environment. The round ranks itself by engagement
-- points. The re-issued functions are hosted's definitions with only the marked
-- lines changed. creator_confirm_winners gains an optional reason, so it is
-- dropped and created again with the same grant. Nothing here sends anything.

-- ---- 1. The round that is links only, and the readings --------------------------------
-- A round whose month is on or after this date has no insights step (134 (p) part 1).
alter table creator_campaigns add column if not exists links_only_from date not null default date '2027-01-01';

create table if not exists creator_read_runs (
  id           uuid primary key default gen_random_uuid(),
  studio_id    uuid not null references studios(id) on delete cascade,
  kind         text not null check (kind in ('scheduled', 'final', 'late', 'manual')),
  run_date     date not null,
  status       text not null default 'running' check (status in ('running', 'done', 'failed')),
  note         text,
  requested_by uuid references auth.users(id) on delete set null,
  started_at   timestamptz not null default now(),
  finished_at  timestamptz
);
create index if not exists creator_read_runs_studio on creator_read_runs (studio_id, run_date desc);
-- One read at a time for a studio, whatever starts it.
create unique index if not exists creator_read_runs_one_running on creator_read_runs (studio_id) where status = 'running';

-- One row per outside run: the main Instagram reader, its backup, and TikTok.
create table if not exists creator_read_jobs (
  id             uuid primary key default gen_random_uuid(),
  studio_id      uuid not null references studios(id) on delete cascade,
  run_id         uuid not null references creator_read_runs(id) on delete cascade,
  reader         text not null check (reader in ('instagram', 'instagram_backup', 'tiktok')),
  items          jsonb not null,
  state          text not null default 'starting' check (state in ('starting', 'running', 'done', 'failed')),
  outside_run_id text,
  net_request_id bigint,
  asked_at       timestamptz,
  note           text,
  created_at     timestamptz not null default now()
);
create index if not exists creator_read_jobs_run on creator_read_jobs (run_id);
create index if not exists creator_read_jobs_open on creator_read_jobs (state) where state in ('starting', 'running');

-- One row per post per read. A null number means not available, never 0.
create table if not exists creator_post_readings (
  id            uuid primary key default gen_random_uuid(),
  studio_id     uuid not null references studios(id) on delete cascade,
  campaign_id   uuid not null references creator_campaigns(id) on delete cascade,
  applicant_id  uuid not null references creator_applicants(id) on delete cascade,
  run_id        uuid references creator_read_runs(id) on delete set null,
  post_key      text not null,
  url           text not null,
  status        text not null check (status in ('ok', 'unreadable')),
  source        text not null check (source in ('reader', 'backup', 'studio')),
  reason        text,
  views         bigint check (views >= 0),
  likes         bigint check (likes >= 0),
  comments      bigint check (comments >= 0),
  shares        bigint check (shares >= 0),
  reposts       bigint check (reposts >= 0),
  parts         jsonb not null default '{}'::jsonb,
  posted_at     timestamptz,
  read_at       timestamptz not null default now(),
  entered_by    uuid references auth.users(id) on delete set null,
  superseded_at timestamptz,
  created_at    timestamptz not null default now(),
  unique (run_id, applicant_id, post_key)
);
create index if not exists creator_post_readings_post on creator_post_readings (applicant_id, post_key, read_at);

alter table creator_read_runs enable row level security;
alter table creator_read_jobs enable row level security;
alter table creator_post_readings enable row level security;
revoke all on creator_read_runs, creator_read_jobs, creator_post_readings from public, anon, authenticated;
grant select on creator_read_runs, creator_post_readings to authenticated;
grant all on creator_read_runs, creator_read_jobs, creator_post_readings to service_role;
create policy creator_read_runs_manager_read on creator_read_runs for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
create policy creator_post_readings_manager_read on creator_post_readings for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
-- creator_read_jobs: no client policy and no client grant, the backend only.

-- ---- 2. Which post a link is --------------------------------------------------------
create or replace function creator_post_key(p_url text)
returns text
language sql
immutable
set search_path to 'public'
as $fn$
  -- ig: and tt: name one post. igshare: and ttshort: are links that lead to one.
  -- Anything else (a profile, another site) is other: and is never read.
  select case
    when p_url is null or btrim(p_url) = '' then null
    when p_url ~* '^(https?://)?((www|m)\.)?instagram\.com/([A-Za-z0-9_.]+/)?(reel|reels|p|tv)/[A-Za-z0-9_-]+'
     and p_url !~* '^(https?://)?((www|m)\.)?instagram\.com/share/'
      then 'ig:' || substring(p_url from '(?i)instagram\.com/(?:[A-Za-z0-9_.]+/)?(?:reels|reel|p|tv)/([A-Za-z0-9_-]+)')
    when p_url ~* '^(https?://)?((www|m)\.)?instagram\.com/share/([a-z]+/)?[A-Za-z0-9_-]+'
      then 'igshare:' || regexp_replace(regexp_replace(p_url, '^.*instagram\.com/share/', '', 'i'), '[/?#]*([?#].*)?$', '')
    when p_url ~* '^(https?://)?((www|m)\.)?tiktok\.com/@[^/?#]+/(video|photo)/[0-9]+'
      then 'tt:' || substring(p_url from '/(?:video|photo)/([0-9]+)')
    when p_url ~* '^(https?://)?(vt|vm)\.tiktok\.com/[A-Za-z0-9]+'
      or p_url ~* '^(https?://)?(www\.)?tiktok\.com/t/[A-Za-z0-9]+'
      then 'ttshort:' || substring(p_url from '(?:tiktok\.com/t|tiktok\.com)/([A-Za-z0-9]+)')
    else 'other:' || lower(regexp_replace(regexp_replace(p_url, '^https?://', '', 'i'), '/*([?#].*)?$', ''))
  end;
$fn$;

-- ---- 3. The score -------------------------------------------------------------------
create or replace function creator_points(p_views bigint, p_likes bigint, p_comments bigint, p_shares bigint, p_reposts bigint)
returns numeric
language sql
immutable
set search_path to 'public'
as $fn$
  -- Likes + 2 x comments + 4 x shares + 4 x reposts + views / 100, to one decimal.
  -- Null when nothing is known; a number that is not available is left out, and
  -- whoever shows the points names it.
  select case when num_nonnulls(p_views, p_likes, p_comments, p_shares, p_reposts) = 0 then null
    else round(coalesce(p_likes, 0) + 2 * coalesce(p_comments, 0) + 4 * coalesce(p_shares, 0)
               + 4 * coalesce(p_reposts, 0) + coalesce(p_views, 0) / 100.0, 1) end;
$fn$;

create or replace function creator_link_unreadable_run(p_applicant_id uuid, p_key text)
returns boolean
language sql
stable security definer
set search_path to 'public'
as $fn$
  -- The last two reads of this link both came back with nothing.
  select coalesce(count(*) = 2 and bool_and(x.status = 'unreadable'), false)
    from (select r.status from creator_post_readings r
           where r.applicant_id = p_applicant_id and r.post_key = p_key and r.source <> 'studio'
           order by r.read_at desc, r.id desc limit 2) x;
$fn$;

create or replace function creator_round_lock_run(p_campaign_id uuid, p_round date)
returns date
language sql
stable security definer
set search_path to 'public'
as $fn$
  select (date_trunc('month', p_round::timestamp) + interval '1 month')::date + (coalesce(c.selection_day, 5) - 1)
    from creator_campaigns c where c.id = p_campaign_id;
$fn$;

create or replace function creator_reel_score_run(p_applicant_id uuid, p_now timestamptz default now())
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare
  a creator_applicants%rowtype; d creator_deliverables%rowtype; v_tz text; v_key text; v_round date;
  v_lock date; v_lock_at timestamptz; v_today date; v_posted timestamptz; v_known boolean;
  u creator_post_readings%rowtype; l creator_post_readings%rowtype; v_basis text;
  k text; v_val bigint; v_nums jsonb := '{}'::jsonb; v_filled text[] := '{}'; v_missing text[] := '{}';
  v_need text[]; v_fail record;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then return null; end if;
  select * into d from creator_deliverables where applicant_id = a.id and kind = 'post';
  v_key := creator_post_key(d.reel_url);
  if v_key is null then return null; end if;
  select timezone into v_tz from studios where id = a.studio_id;
  v_today := (p_now at time zone v_tz)::date;
  v_round := creator_round_of_run(a.id);
  v_lock := creator_round_lock_run(a.campaign_id, v_round);
  v_lock_at := case when v_lock is null then 'infinity'::timestamptz else v_lock::timestamp at time zone v_tz end;
  -- TikTok gives no reposts, so a TikTok Reel is whole without them.
  v_need := case when v_key like 'tt%' then array['views', 'likes', 'comments', 'shares']
                 else array['views', 'likes', 'comments', 'shares', 'reposts'] end;

  select r.posted_at into v_posted from creator_post_readings r
   where r.applicant_id = a.id and r.post_key = v_key and r.posted_at is not null and r.superseded_at is null
   order by r.read_at desc, r.id desc limit 1;
  v_known := v_posted is not null;
  v_posted := coalesce(v_posted, d.first_submitted_at);

  -- The latest good reading, for "the latest numbers".
  select * into l from creator_post_readings r
   where r.applicant_id = a.id and r.post_key = v_key and r.status = 'ok' and r.superseded_at is null
     and r.read_at <= p_now
   order by r.read_at desc, r.id desc limit 1;
  select r.read_at, r.reason into v_fail from creator_post_readings r
   where r.applicant_id = a.id and r.post_key = v_key and r.status = 'unreadable' and r.read_at <= p_now
   order by r.read_at desc, r.id desc limit 1;

  -- The first reading from day 7 on; one with every number goes before one with a gap.
  select * into u from creator_post_readings r
   where r.applicant_id = a.id and r.post_key = v_key and r.status = 'ok' and r.superseded_at is null
     and r.read_at <= p_now and r.read_at < v_lock_at
     and r.read_at >= v_posted + interval '7 days'
   order by (case when 'reposts' = any (v_need) then r.reposts is not null else true end
             and r.views is not null and r.likes is not null and r.comments is not null and r.shares is not null) desc,
            r.read_at, r.id limit 1;
  if u.id is not null then
    v_basis := 'day7';
  else
    -- None: the last reading before the lock, or typed after it.
    select * into u from creator_post_readings r
     where r.applicant_id = a.id and r.post_key = v_key and r.status = 'ok' and r.superseded_at is null
       and r.read_at <= p_now
     order by (r.read_at < v_lock_at) desc, r.read_at desc, r.id desc limit 1;
    v_basis := case when u.id is null then null
                    when v_today >= v_lock or (v_today = v_lock - 1 and (u.read_at at time zone v_tz)::date = v_today) then 'final'
                    else 'so_far' end;
  end if;

  if u.id is not null then
    foreach k in array array['views', 'likes', 'comments', 'shares', 'reposts'] loop
      v_val := (to_jsonb(u) ->> k)::bigint;
      if v_val is null and k = any (v_need) then
        -- The last earlier reading that has it, else a later one (typed in).
        select (to_jsonb(r) ->> k)::bigint into v_val from creator_post_readings r
         where r.applicant_id = a.id and r.post_key = v_key and r.status = 'ok' and r.superseded_at is null
           and r.read_at <= p_now and to_jsonb(r) ->> k is not null
         order by (r.read_at <= u.read_at) desc, abs(extract(epoch from r.read_at - u.read_at)), r.id limit 1;
        if v_val is null then v_missing := v_missing || k; else v_filled := v_filled || k; end if;
      end if;
      v_nums := v_nums || jsonb_build_object(k, v_val);
    end loop;
  end if;

  return jsonb_build_object(
    'post_key', v_key, 'posted_at', v_posted, 'posted_known', v_known,
    'day7_at', v_posted + interval '7 days',
    'points', creator_points((v_nums ->> 'views')::bigint, (v_nums ->> 'likes')::bigint, (v_nums ->> 'comments')::bigint,
                             (v_nums ->> 'shares')::bigint, (v_nums ->> 'reposts')::bigint),
    'basis', v_basis,
    'used', case when u.id is null then null else
      v_nums || jsonb_build_object('read_at', u.read_at, 'source', u.source, 'parts', u.parts) end,
    'filled', to_jsonb(v_filled), 'missing', to_jsonb(v_missing),
    'latest', case when l.id is null then null else jsonb_build_object(
      'views', l.views, 'likes', l.likes, 'comments', l.comments, 'shares', l.shares, 'reposts', l.reposts,
      'parts', l.parts, 'source', l.source, 'read_at', l.read_at) end,
    'last_failed_at', case when v_fail.read_at > coalesce(l.read_at, '-infinity'::timestamptz) then v_fail.read_at end,
    'cant_read', creator_link_unreadable_run(a.id, v_key),
    'post_cant_read', coalesce(creator_link_unreadable_run(a.id, creator_post_key(d.post_url)), false));
end $fn$;

-- The ranking of one round: engagement points only, ties to the earlier post.
create or replace function creator_round_ranking_run(p_campaign_id uuid, p_round date, p_now timestamptz default now())
returns table (applicant_id uuid, place int, points numeric, posted_at timestamptz, score jsonb)
language sql
stable security definer
set search_path to 'public'
as $fn$
  with x as (
    select a.id, creator_reel_score_run(a.id, p_now) as s
      from creator_applicants a
      join creator_deliverables d on d.applicant_id = a.id and d.kind = 'post'
     where a.campaign_id = p_campaign_id and a.decision is null and a.member_id is not null
       and d.first_submitted_at is not null and nullif(btrim(coalesce(d.reel_url, '')), '') is not null
       and creator_round_of_run(a.id) = date_trunc('month', p_round::timestamp)::date
       and coalesce(creator_eligible_run(a.id), false)
       and exists (select 1 from bookings b
                     join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
                    where b.member_id = a.member_id and b.status = 'attended')
  )
  select x.id,
         case when (x.s ->> 'points') is null then null
              else (row_number() over (order by (x.s ->> 'points')::numeric desc nulls last,
                                                (x.s ->> 'posted_at')::timestamptz, x.id))::int end,
         (x.s ->> 'points')::numeric, (x.s ->> 'posted_at')::timestamptz, x.s
    from x
   order by 2 nulls last, 1;
$fn$;

-- True once the round's final read is in, or the round has locked.
create or replace function creator_suggest_open_run(p_campaign_id uuid, p_round date, p_now timestamptz default now())
returns boolean
language sql
stable security definer
set search_path to 'public'
as $fn$
  select coalesce((p_now at time zone s.timezone)::date >= creator_round_lock_run(c.id, p_round)
      or ((p_now at time zone s.timezone)::date = creator_round_lock_run(c.id, p_round) - 1
          and exists (select 1 from creator_read_runs r
                       where r.studio_id = c.studio_id and r.kind = 'final' and r.status = 'done'
                         and r.run_date = creator_round_lock_run(c.id, p_round) - 1)), false)
    from creator_campaigns c join studios s on s.id = c.studio_id where c.id = p_campaign_id;
$fn$;

-- ---- 4. Reading the posts -------------------------------------------------------------
-- Every submitted post in an open round: the Reel and the feed post, one row a post.
create or replace function creator_read_items_run(p_studio_id uuid, p_now timestamptz default now())
returns table (applicant_id uuid, campaign_id uuid, post_key text, url text, round date, lock_on date)
language sql
stable security definer
set search_path to 'public'
as $fn$
  select distinct on (x.applicant_id, x.post_key) x.applicant_id, x.campaign_id, x.post_key, x.url, x.round, x.lock_on
    from (
      select a.id as applicant_id, a.campaign_id, creator_post_key(v.u) as post_key, v.u as url, v.n,
             rd.r as round, creator_round_lock_run(a.campaign_id, rd.r) as lock_on, s.timezone
        from creator_applicants a
        join creator_campaigns c on c.id = a.campaign_id and c.status <> 'closed'
        join studios s on s.id = a.studio_id
        join creator_deliverables d on d.applicant_id = a.id and d.kind = 'post' and d.first_submitted_at is not null
        cross join lateral (values (1, d.reel_url), (2, d.post_url)) v(n, u)
        cross join lateral (select creator_round_of_run(a.id) as r) rd
       where a.studio_id = p_studio_id and a.decision is null and a.member_id is not null
         and nullif(btrim(coalesce(v.u, '')), '') is not null and rd.r is not null
    ) x
   where (p_now at time zone x.timezone)::date < x.lock_on
   order by x.applicant_id, x.post_key, x.n;
$fn$;

-- What today's scheduled read should be: 'final', 'scheduled', or null. Every 2
-- days from the last one, and always on the day before a round locks.
create or replace function creator_read_due_run(p_studio_id uuid, p_now timestamptz default now())
returns text
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare v_today date; v_last date;
begin
  select (p_now at time zone timezone)::date into v_today from studios where id = p_studio_id;
  if exists (select 1 from creator_read_items_run(p_studio_id, p_now) i where i.lock_on - 1 = v_today) then
    return 'final';
  end if;
  select max(r.run_date) into v_last from creator_read_runs r
   where r.studio_id = p_studio_id and r.kind in ('scheduled', 'final') and r.run_date < v_today;
  if (v_last is null or v_today - v_last >= 2) and exists (select 1 from creator_read_items_run(p_studio_id, p_now)) then
    return 'scheduled';
  end if;
  return null;
end $fn$;

create or replace function creator_read_post_run(p_job_id uuid, p_step text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare j creator_read_jobs%rowtype; v_key text; v_body jsonb; v_text text; v_ts bigint; v_req bigint; v_url text;
begin
  select * into j from creator_read_jobs where id = p_job_id for update;
  v_key := push_dispatch_key(j.studio_id);
  if v_key is null then
    update creator_read_jobs set state = 'failed', note = 'not connected', net_request_id = null where id = j.id;
    return;
  end if;
  v_url := coalesce(nullif(notification_setting('creator_read_url'), ''), 'https://app.studiior.com/api/creators/read');
  -- The same post sent by two creators is read once. The route holds the Apify
  -- token; nothing secret is in this body.
  v_body := jsonb_build_object(
    'studio_id', j.studio_id, 'purpose', 'creator_read', 'step', p_step, 'job_id', j.id,
    'reader', j.reader, 'outside_run_id', j.outside_run_id,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', q.k, 'url', q.u) order by q.k), '[]'::jsonb)
                from (select e ->> 'post_key' as k, min(e ->> 'url') as u
                        from jsonb_array_elements(j.items) e group by 1) q));
  v_text := v_body::text;
  v_ts := extract(epoch from now())::bigint;
  v_req := net.http_post(
    url := v_url, body := v_body,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-studiior-studio', j.studio_id::text,
      'x-studiior-timestamp', v_ts::text,
      'x-studiior-signature', push_sign(v_key, v_ts, v_text)),
    timeout_milliseconds := 25000);
  update creator_read_jobs set net_request_id = v_req, asked_at = now() where id = j.id;
end $fn$;

create or replace function creator_read_finish_run(p_run_id uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare v_want int; v_have int; v_note text;
begin
  if exists (select 1 from creator_read_jobs where run_id = p_run_id and state in ('starting', 'running')) then return; end if;
  select count(distinct (e ->> 'applicant_id', e ->> 'post_key')) into v_want
    from creator_read_jobs j cross join lateral jsonb_array_elements(j.items) e where j.run_id = p_run_id;
  select count(*) into v_have from creator_post_readings where run_id = p_run_id and source <> 'studio' and reason is distinct from 'not a post';
  select string_agg(distinct j.note, '; ') into v_note from creator_read_jobs j
   where j.run_id = p_run_id and j.state = 'failed' and j.note is not null;
  update creator_read_runs
     set status = case when v_have >= v_want then 'done' else 'failed' end,
         note = case when v_have >= v_want then null else coalesce(v_note, 'no answer') end,
         finished_at = now()
   where id = p_run_id and status = 'running';
end $fn$;

-- Starts one read. p_only: 'all', 'unread_today' (a second try) or 'never_read'
-- (a post sent after the final read). Null when there is nothing to read.
create or replace function creator_read_begin_run(p_studio_id uuid, p_kind text, p_by uuid default null,
                                                  p_now timestamptz default now(), p_only text default 'all')
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare v_items jsonb; v_run uuid; v_today date; v_tz text; v_job uuid; r record;
begin
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (p_now at time zone v_tz)::date;
  if exists (select 1 from creator_read_runs where studio_id = p_studio_id and status = 'running') then return null; end if;
  select jsonb_agg(jsonb_build_object('applicant_id', i.applicant_id, 'campaign_id', i.campaign_id,
                                      'post_key', i.post_key, 'url', i.url) order by i.applicant_id, i.post_key)
    into v_items from creator_read_items_run(p_studio_id, p_now) i
   where case p_only
     when 'never_read' then not exists (select 1 from creator_post_readings x
                                         where x.applicant_id = i.applicant_id and x.post_key = i.post_key and x.source <> 'studio')
     when 'unread_today' then not exists (select 1 from creator_post_readings x
                                           where x.applicant_id = i.applicant_id and x.post_key = i.post_key and x.source <> 'studio'
                                             and (x.read_at at time zone v_tz)::date = v_today)
     else true end;
  if v_items is null then return null; end if;

  insert into creator_read_runs (studio_id, kind, run_date, requested_by, started_at)
  values (p_studio_id, p_kind, v_today, p_by, now()) returning id into v_run;
  -- A link that is not to a post is never sent anywhere.
  insert into creator_post_readings (studio_id, campaign_id, applicant_id, run_id, post_key, url, status, source, reason, read_at)
  select p_studio_id, (e ->> 'campaign_id')::uuid, (e ->> 'applicant_id')::uuid, v_run, e ->> 'post_key', e ->> 'url',
         'unreadable', 'reader', 'not a post', now()
    from jsonb_array_elements(v_items) e where e ->> 'post_key' like 'other:%';
  for r in
    select g.reader, jsonb_agg(g.e order by g.e ->> 'applicant_id', g.e ->> 'post_key') as items
      from (select e, case when e ->> 'post_key' like 'ig%' then 'instagram' else 'tiktok' end as reader
              from jsonb_array_elements(v_items) e where e ->> 'post_key' not like 'other:%') g
     group by g.reader order by g.reader
  loop
    insert into creator_read_jobs (studio_id, run_id, reader, items) values (p_studio_id, v_run, r.reader, r.items)
    returning id into v_job;
    perform creator_read_post_run(v_job, 'start');
  end loop;
  perform creator_read_finish_run(v_run);
  return v_run;
end $fn$;

-- One answer from the route, for one job.
create or replace function creator_read_apply_run(p_job_id uuid, p_code int, p_content jsonb)
returns void
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  j creator_read_jobs%rowtype; e jsonb; res jsonb; v_state text; v_left jsonb := '[]'::jsonb; v_job uuid; v_n jsonb;
  v_old boolean;
begin
  select * into j from creator_read_jobs where id = p_job_id for update;
  if j.state not in ('starting', 'running') then return; end if;
  v_old := j.created_at < now() - interval '20 minutes';
  v_state := case when p_code between 200 and 299 then p_content ->> 'state' end;

  if v_state = 'running' and not v_old then
    update creator_read_jobs set state = 'running', net_request_id = null, asked_at = now(),
           outside_run_id = coalesce(p_content ->> 'outside_run_id', outside_run_id) where id = j.id;
    return;
  end if;
  -- A lost answer while the outside run is under way is asked for again.
  if v_state is null and j.state = 'running' and not v_old then
    update creator_read_jobs set net_request_id = null, asked_at = now() where id = j.id;
    return;
  end if;

  if v_state = 'done' then
    for e in select * from jsonb_array_elements(j.items) loop
      select r into res from jsonb_array_elements(case when jsonb_typeof(p_content -> 'results') = 'array'
                                                       then p_content -> 'results' else '[]'::jsonb end) r
       where r ->> 'id' = e ->> 'post_key' limit 1;
      if coalesce((res ->> 'ok')::boolean, false) then
        v_n := coalesce(res -> 'numbers', '{}'::jsonb);
        insert into creator_post_readings (studio_id, campaign_id, applicant_id, run_id, post_key, url, status, source,
                                           views, likes, comments, shares, reposts, parts, posted_at, read_at)
        values (j.studio_id, (e ->> 'campaign_id')::uuid, (e ->> 'applicant_id')::uuid, j.run_id, e ->> 'post_key', e ->> 'url',
                'ok', case when j.reader = 'instagram_backup' then 'backup' else 'reader' end,
                (v_n ->> 'views')::bigint, (v_n ->> 'likes')::bigint, (v_n ->> 'comments')::bigint,
                (v_n ->> 'shares')::bigint, (v_n ->> 'reposts')::bigint,
                coalesce(res -> 'parts', '{}'::jsonb), (res ->> 'posted_at')::timestamptz, now())
        on conflict (run_id, applicant_id, post_key) do nothing;
      else
        v_left := v_left || jsonb_build_array(e || jsonb_build_object('reason', left(coalesce(res ->> 'reason', 'no answer for this post'), 120)));
      end if;
    end loop;
    update creator_read_jobs set state = 'done', net_request_id = null where id = j.id;
  else
    v_left := j.items;
    update creator_read_jobs set state = 'failed', net_request_id = null,
           note = left(coalesce(p_content ->> 'error', case when v_old then 'it took too long'
                                                            when p_code is null then 'no answer'
                                                            else 'the reader answered ' || p_code end), 120)
     where id = j.id;
  end if;

  if jsonb_array_length(v_left) > 0 then
    if j.reader = 'instagram' then
      -- Decision 134 (p) part 3: failures go once to the official reader.
      insert into creator_read_jobs (studio_id, run_id, reader, items) values (j.studio_id, j.run_id, 'instagram_backup', v_left)
      returning id into v_job;
      perform creator_read_post_run(v_job, 'start');
    elsif v_state = 'done' or exists (select 1 from jsonb_array_elements(v_left) x where x ? 'reason') then
      -- The reader looked and found nothing: this post cannot be read.
      insert into creator_post_readings (studio_id, campaign_id, applicant_id, run_id, post_key, url, status, source, reason, read_at)
      select j.studio_id, (x ->> 'campaign_id')::uuid, (x ->> 'applicant_id')::uuid, j.run_id, x ->> 'post_key', x ->> 'url',
             'unreadable', case when j.reader = 'instagram_backup' then 'backup' else 'reader' end,
             coalesce(x ->> 'reason', 'no answer for this post'), now()
        from jsonb_array_elements(v_left) x where v_state = 'done' or x ? 'reason'
      on conflict (run_id, applicant_id, post_key) do nothing;
    end if;
  end if;
  perform creator_read_finish_run(j.run_id);
end $fn$;

-- Every 2 minutes, in the existing group: takes in answers, then starts what is due.
create or replace function sweep_creator_reads(p_now timestamptz default now())
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  j record; resp record; v_json jsonb; s record; v_hour int; v_today date; v_due text; v_run record; v_tries int;
  n_in int := 0; n_started int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for j in select * from creator_read_jobs where state in ('starting', 'running') order by created_at, id for update skip locked loop
    if j.net_request_id is not null then
      select * into resp from net._http_response where id = j.net_request_id;
      if found then
        v_json := null;
        begin v_json := resp.content::jsonb; exception when others then v_json := null; end;
        perform creator_read_apply_run(j.id, resp.status_code, v_json);
        n_in := n_in + 1;
      elsif j.asked_at < now() - interval '5 minutes' then
        perform creator_read_apply_run(j.id, null, null);
      end if;
    end if;
    -- Ask for the result of an outside run that has started.
    if exists (select 1 from creator_read_jobs x where x.id = j.id and x.state = 'running' and x.net_request_id is null) then
      perform creator_read_post_run(j.id, 'collect');
    end if;
  end loop;

  for s in
    select st.id, st.timezone from studios st
     where st.status = 'active' and exists (select 1 from creator_campaigns c where c.studio_id = st.id and c.status <> 'closed')
     order by st.id
  loop
    v_hour := extract(hour from p_now at time zone s.timezone);
    v_today := (p_now at time zone s.timezone)::date;
    continue when v_hour < 5;
    continue when exists (select 1 from creator_read_runs r where r.studio_id = s.id and r.status = 'running');
    v_due := creator_read_due_run(s.id, p_now);
    -- Early morning; until noon when the clock was missed, and all day for a final read.
    continue when v_due is null or (v_due = 'scheduled' and v_hour >= 12);
    select count(*) into v_tries from creator_read_runs r
     where r.studio_id = s.id and r.run_date = v_today and r.kind in ('scheduled', 'final');
    select r.* into v_run from creator_read_runs r
     where r.studio_id = s.id and r.run_date = v_today and r.kind in ('scheduled', 'final')
     order by r.started_at desc, r.id desc limit 1;
    if v_tries = 0 then
      if creator_read_begin_run(s.id, v_due, null, p_now, 'all') is not null then n_started := n_started + 1; end if;
    elsif v_run.status = 'failed' then
      if v_tries < 3 and v_run.started_at < now() - interval '30 minutes' then
        if creator_read_begin_run(s.id, v_due, null, p_now, 'unread_today') is not null then n_started := n_started + 1; end if;
      end if;
    elsif v_due = 'final' and not exists (select 1 from creator_read_runs r where r.studio_id = s.id and r.run_date = v_today
                                            and r.kind = 'late' and r.started_at > now() - interval '30 minutes') then
      if creator_read_begin_run(s.id, 'late', null, p_now, 'never_read') is not null then n_started := n_started + 1; end if;
    end if;
  end loop;
  return jsonb_build_object('answers', n_in, 'started', n_started);
end $fn$;

-- The next scheduled read, for the round page.
create or replace function creator_read_next_run(p_studio_id uuid, p_now timestamptz default now())
returns date
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare v_tz text; v_today date; v_hour int; v_last date; v_next date; v_final date; v_done boolean;
begin
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (p_now at time zone v_tz)::date;
  v_hour := extract(hour from p_now at time zone v_tz);
  v_done := exists (select 1 from creator_read_runs r where r.studio_id = p_studio_id and r.run_date = v_today
                      and r.kind in ('scheduled', 'final'));
  select max(r.run_date) into v_last from creator_read_runs r
   where r.studio_id = p_studio_id and r.kind in ('scheduled', 'final');
  v_next := greatest(coalesce(v_last + 2, v_today), v_today);
  if v_next = v_today and (v_hour >= 12 or v_done) then v_next := v_today + 1; end if;
  select min(i.lock_on - 1) into v_final from creator_read_items_run(p_studio_id, p_now) i
   where i.lock_on - 1 > v_today or (i.lock_on - 1 = v_today and not v_done);
  return least(v_next, coalesce(v_final, v_next));
end $fn$;

-- The Morning summary's line, or null.
create or replace function creator_read_alert_run(p_studio_id uuid, p_now timestamptz default now())
returns text
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare v_today date; r creator_read_runs%rowtype;
begin
  select (p_now at time zone timezone)::date into v_today from studios where id = p_studio_id;
  select * into r from creator_read_runs x
   where x.studio_id = p_studio_id and x.run_date = v_today and x.kind in ('scheduled', 'final', 'late')
   order by x.started_at desc, x.id desc limit 1;
  if r.id is not null then
    return case when r.status = 'failed' then
      'Creator Collab: this morning''s read of the post numbers did not work (' || coalesce(r.note, 'no answer')
      || '). Open the round page and press Read now.' end;
  end if;
  if creator_read_due_run(p_studio_id, p_now) is not null then
    return 'Creator Collab: this morning''s read of the post numbers was skipped. Open the round page and press Read now.';
  end if;
  return null;
end $fn$;

-- ---- 5. What staff can do -------------------------------------------------------------
create or replace function creator_read_now(p_campaign_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare c creator_campaigns%rowtype; v_run uuid; v_today date; r creator_read_runs%rowtype;
begin
  select * into c from creator_campaigns where id = p_campaign_id for update;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  v_today := studio_today(c.studio_id);
  if exists (select 1 from creator_read_runs x where x.studio_id = c.studio_id and x.status = 'running') then
    raise exception 'The numbers are being read right now. Give it a few minutes.' using errcode = 'PT409';
  end if;
  if exists (select 1 from creator_read_runs x where x.studio_id = c.studio_id and x.kind = 'manual' and x.run_date = v_today and x.status <> 'failed') then
    raise exception 'Read now works once a day, and it was used today.' using errcode = 'PT409';
  end if;
  v_run := creator_read_begin_run(c.studio_id, 'manual', auth.uid(), now(), 'all');
  if v_run is null then raise exception 'There is no post to read yet.' using errcode = 'PT409'; end if;
  select * into r from creator_read_runs where id = v_run;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(), 'creator.numbers_read_now', 'creator_read_runs', v_run,
          jsonb_build_object('campaign_id', c.id, 'status', r.status));
  return jsonb_build_object('ok', true, 'run_id', v_run, 'status', r.status, 'note', r.note);
end $fn$;

create or replace function creator_numbers_enter(p_applicant_id uuid, p_numbers jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare a creator_applicants%rowtype; d creator_deliverables%rowtype; v_round date; v_key text; k text; n jsonb := '{}'::jsonb;
        v bigint; v_any boolean := false; v_id uuid; v_old jsonb;
begin
  select * into a from creator_applicants where id = p_applicant_id for update;
  if not found then raise exception 'No such creator.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(a.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select * into d from creator_deliverables where applicant_id = a.id and kind = 'post';
  v_key := creator_post_key(d.reel_url);
  if v_key is null then raise exception 'Their Reel link is not in yet.' using errcode = 'PT409'; end if;
  v_round := creator_round_of_run(a.id);
  if a.decision is not null or v_round is null then
    raise exception 'Their round is closed.' using errcode = 'PT409';
  end if;
  foreach k in array array['views', 'likes', 'comments', 'shares', 'reposts'] loop
    if nullif(btrim(coalesce(p_numbers ->> k, '')), '') is null then v := null;
    elsif p_numbers ->> k ~ '^[0-9]{1,12}$' then v := (p_numbers ->> k)::bigint; v_any := true;
    else raise exception 'Numbers are whole numbers, 0 or more.' using errcode = 'PT400'; end if;
    n := n || jsonb_build_object(k, v);
  end loop;
  if not v_any then raise exception 'Type at least one number.' using errcode = 'PT400'; end if;
  -- Typing again replaces what was typed; the old row stays on record.
  select jsonb_build_object('views', r.views, 'likes', r.likes, 'comments', r.comments, 'shares', r.shares, 'reposts', r.reposts)
    into v_old from creator_post_readings r
   where r.applicant_id = a.id and r.post_key = v_key and r.source = 'studio' and r.superseded_at is null
   order by r.read_at desc, r.id desc limit 1;
  update creator_post_readings set superseded_at = now()
   where applicant_id = a.id and post_key = v_key and source = 'studio' and superseded_at is null;
  insert into creator_post_readings (studio_id, campaign_id, applicant_id, post_key, url, status, source,
                                     views, likes, comments, shares, reposts, read_at, entered_by)
  values (a.studio_id, a.campaign_id, a.id, v_key, d.reel_url, 'ok', 'studio',
          (n ->> 'views')::bigint, (n ->> 'likes')::bigint, (n ->> 'comments')::bigint,
          (n ->> 'shares')::bigint, (n ->> 'reposts')::bigint, now(), auth.uid())
  returning id into v_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (a.studio_id, auth.uid(), 'creator.numbers_entered', 'creator_post_readings', v_id, v_old,
          n || jsonb_build_object('applicant_id', a.id, 'round', v_round));
  return creator_reel_score_run(a.id, now());
end $fn$;

-- ---- 6. Re-issued from the hosted definitions, only the needed lines changed ----------
drop function creator_confirm_winners(uuid, date, uuid[]);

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
  v_live boolean; v_miss boolean; v_user uuid; v_noshow boolean;
  v_round date; v_win jsonb;
  v_links boolean := false;  -- Decision 134 (p): a links-only round has no insights step.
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
    v_links    := v_round >= coalesce(c.links_only_from, date '2027-01-01');
    v_post_due := v_session + coalesce(c.posting_days, 7);
    if p.first_submitted_at is not null then
      v_post_day := (p.first_submitted_at at time zone v_tz)::date;
      v_ins_due  := case when not v_links then v_post_day + coalesce(c.insights_days, 7) end;
    end if;
  end if;

  -- Decision 134 (c): a winner's status comes from the prize and its visits.
  if a.decision = 'winner' then v_win := creator_prize_run(a.id, p_now); end if;

  v_status := case
    when a.decision = 'withdrawn' then 'withdrawn'
    when a.decision = 'not_selected' then 'not_selected'
    when a.decision = 'winner' then coalesce(v_win ->> 'status', 'winner')
    when v_att is not null then case
      when v_links and p.first_submitted_at is not null then 'posted'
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
             bool_or(b.status in ('no_show', 'late_cancelled')),
             bool_or(b.status = 'no_show')
        into v_live, v_miss, v_noshow
        from bookings b
        join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
       where b.member_id = a.member_id;
      select user_id into v_user from members where id = a.member_id;
    end if;
    v_status := case
      when coalesce(v_live, false) then 'booked'
      -- Decision 134 (j): a no-show and a late cancel read apart; no-show wins.
      when coalesce(v_noshow, false) then 'no_show'
      when coalesce(v_miss, false) then 'late_cancelled'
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
    'insights_step', not case when v_att is not null then v_links
                              else date_trunc('month', v_today::timestamp)::date >= coalesce(c.links_only_from, date '2027-01-01') end,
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
        'added_by_studio', p.added_at is not null,  -- Decision 134 (o)
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = p.id)) end,
    'insights', case when i.id is null then null else
      jsonb_build_object('id', i.id, 'views', i.views, 'reach', i.reach, 'likes', i.likes,
        'saves', i.saves, 'shares', i.shares,
        'first_submitted_at', i.first_submitted_at, 'updated_at', i.updated_at,
        'fix_note', i.fix_note, 'fix_requested_at', i.fix_requested_at,
        'added_by_studio', i.added_at is not null,
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = i.id)) end);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_owes_run(p_applicant_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a creator_applicants%rowtype; pr jsonb; v_status text;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found or a.member_id is null then return null; end if;
  if coalesce(a.decision, '') in ('withdrawn', 'not_selected') then return null; end if;
  pr := creator_progress_run(a.id, p_now);
  v_status := pr ->> 'status';
  if v_status is null or v_status not in ('attended', 'post_due', 'overdue_post', 'posted',
                                           'insights_due', 'overdue_insights', 'insights_in') then
    return null;
  end if;
  if coalesce((pr ->> 'locked')::boolean, false) then return null; end if;
  -- Part 10: a fix asked for and not yet answered wins over the post.
  if exists (select 1 from creator_deliverables d
              where d.applicant_id = a.id and d.fix_requested_at is not null
                and d.updated_at <= d.fix_requested_at
                and (d.kind = 'post' or coalesce((pr ->> 'insights_step')::boolean, true))) then
    return 'fix';
  end if;
  return case when v_status in ('attended', 'post_due', 'overdue_post') then 'post'
              when v_status in ('posted', 'insights_due', 'overdue_insights')
                   and coalesce((pr ->> 'insights_step')::boolean, true) then 'insights' end;
end $function$;

CREATE OR REPLACE FUNCTION public.creator_remind_payload_run(p_applicant_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c creator_campaigns%rowtype; a creator_applicants%rowtype; d creator_deliverables%rowtype;
  pr jsonb; v_owes text; v_today date; v_due date; v_when text; v_day text; v_verb text; v_past boolean;
  v_step text; v_tz text;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then return null; end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  select timezone into v_tz from studios where id = c.studio_id;
  v_today := (p_now at time zone v_tz)::date;
  v_owes := creator_owes_run(a.id, p_now);
  if v_owes is null then return null; end if;
  pr := creator_progress_run(a.id, p_now);
  -- From creator_remind (migration 421), unchanged in what it builds.
  if v_owes = 'fix' then
    select * into d from creator_deliverables
     where applicant_id = a.id and fix_requested_at is not null and updated_at <= fix_requested_at
       and (kind = 'post' or coalesce((pr ->> 'insights_step')::boolean, true))
     order by (kind = 'post') desc limit 1;
    v_step := case d.kind when 'post' then 'post' else 'insights' end;
    return jsonb_build_object(
      'owes', 'fix', 'label', 'Fix requested', 'due_date', null, 'late', false,
      'template_key', 'creator_fix_requested',
      'payload', jsonb_build_object(
        'step_name', v_step,
        'fix_note_text', d.fix_note,
        'fix_note_html', message_paragraphs_html(d.fix_note),
        'selection_date', to_char((pr ->> 'selection_date')::date, 'FMDay FMDD FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator?open=fix'),
        'url', member_portal_url(a.studio_id, '/creator?open=fix'),
        'manual', true,
        'push_body', 'The studio asked for a small fix to your ' || v_step || '.'));
  end if;
  v_due := (pr ->> (v_owes || '_due'))::date;
  v_day := to_char(v_due, 'FMDay FMDD FMMonth');
  v_past := v_due < v_today;
  v_when := case when v_due = v_today then 'today' else 'on ' || v_day end;
  v_verb := case when v_owes = 'post' then case when v_past then 'was due ' else 'is due ' end
                 else case when v_past then 'were due ' else 'are due ' end end;
  return jsonb_build_object(
    'owes', v_owes,
    'label', case v_owes when 'post' then 'Post' else 'Insights' end || case when v_past then ' overdue' else ' due' end,
    'due_date', v_due, 'late', v_past,
    'template_key', 'creator_' || v_owes || '_reminder',
    'payload', jsonb_build_object(
      'due_when', v_when,
      'due_date', v_day,
      'due_phrase', case when v_past then 'was due ' else 'is due ' end || v_when,
      'insights_due_phrase', case when v_past then 'were due ' else 'are due ' end || v_when,
      'deliverables_line', creator_deliverables_line(case when coalesce((pr ->> 'insights_step')::boolean, true) then c.deliverables
                                                          else array_remove(coalesce(c.deliverables, array['reel', 'feed_post']), 'story') end),
      'creator_url', member_portal_url(a.studio_id, '/creator?open=' || v_owes),
      'url', member_portal_url(a.studio_id, '/creator?open=' || v_owes),
      'manual', true,
      'push_body', case v_owes when 'post' then 'Your post ' else 'Your insights ' end || v_verb || v_when || '.'));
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
                   when pr ->> 'status' in ('posted', 'insights_due')
                        and coalesce((pr ->> 'insights_step')::boolean, true) then 'insights' end;
    continue when v_kind is null;
    -- Decision 134 (l) part 3: one reminder a day, counting the ones sent by hand.
    continue when coalesce(creator_reminded_today_run(r.id, p_now), false);
    v_due := (pr ->> (v_kind || '_due'))::date;
    v_which := case when v_today = v_due - 2 then 'before' when v_today = v_due then 'due' end;
    continue when v_which is null;
    v_when := case v_which when 'due' then 'today' else 'on ' || to_char(v_due, 'FMDay FMDD FMMonth') end;
    if queue_notification(r.studio_id, r.member_id, 'creator_' || v_kind || '_reminder',
         jsonb_build_object(
           'due_when', v_when,
           -- Decision 134 (l) part 8: the templates read "is due" or "was due" by token.
           'due_phrase', 'is due ' || v_when,
           'insights_due_phrase', 'are due ' || v_when,
           'due_date', to_char(v_due, 'FMDay FMDD FMMonth'),
           'deliverables_line', creator_deliverables_line(case when coalesce((pr ->> 'insights_step')::boolean, true) then r.deliverables
                                                               else array_remove(coalesce(r.deliverables, array['reel', 'feed_post']), 'story') end),
           -- Decision 134 (l) part 6: the link opens at the form.
           'creator_url', member_portal_url(r.studio_id, '/creator?open=' || v_kind),
           'url', member_portal_url(r.studio_id, '/creator?open=' || v_kind),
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
           -- Decision 134 (l) part 8: the templates read "is due" or "was due" by token.
           'due_phrase', 'is due ' || v_when,
           'insights_due_phrase', 'are due ' || v_when,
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

CREATE OR REPLACE FUNCTION public.member_creator_open_run(p_member_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Decision 134 (g): something on the creator side waits for this person.
  -- Only for a creator side (has_creator: invited, campaign open or paused,
  -- not withdrawn). A session to book needs an open campaign and a future
  -- creator session this month or next whose round is not full.
  select coalesce(bool_or(
           x.st in ('booked', 'attended', 'post_due', 'overdue_post', 'insights_due',
                    'overdue_insights', 'winner_reel_due', 'winner_overdue')
           or (x.st = 'posted' and x.insights_step)  -- Decision 134 (p)
           or (x.st in ('invited', 'signed_in') and x.campaign_status = 'open' and exists (
                 select 1 from class_occurrences o
                   join studios s on s.id = o.studio_id
                  where o.creator_campaign_id = x.campaign_id and o.status = 'scheduled'
                    and o.starts_at > now() and o.booked_count < o.capacity
                    and date_trunc('month', o.starts_at at time zone s.timezone)::date
                        between date_trunc('month', studio_today(o.studio_id)::timestamp)::date
                            and (date_trunc('month', studio_today(o.studio_id)::timestamp) + interval '1 month')::date
                    and creator_round_taken_run(x.campaign_id, date_trunc('month', o.starts_at at time zone s.timezone)::date)
                        < coalesce((select r.cap from creator_rounds r
                                     where r.campaign_id = x.campaign_id
                                       and r.month = date_trunc('month', o.starts_at at time zone s.timezone)::date),
                                   x.monthly_cap, 24)))), false)
    from (select creator_progress_run(a.id, now()) ->> 'status' as st,
                 coalesce((creator_progress_run(a.id, now()) ->> 'insights_step')::boolean, true) as insights_step,
                 c.id as campaign_id, c.status as campaign_status, c.monthly_cap
            from creator_applicants a
            join creator_campaigns c on c.id = a.campaign_id
           where a.member_id = p_member_id and a.invited_at is not null
             and c.status in ('open', 'paused') and coalesce(a.decision, '') <> 'withdrawn') x;
$function$;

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
  v_staff boolean; v_at timestamptz := now();  -- Decision 134 (o)
begin
  select * into a from creator_applicants where id = p_applicant_id;
  -- Decision 134 (o): creator_staff_submit has checked the staff member already.
  v_staff := coalesce(nullif(current_setting('studiior.creator_staff_add', true), '') = p_applicant_id::text, false)
             and coalesce(is_desk_up(a.studio_id), false);
  if not v_staff and not exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid()) then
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
  if v_reel is not null and not creator_link_ok(v_reel) then
    raise exception 'Your Reel link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  if v_post is not null and not creator_link_ok(v_post) then
    raise exception 'Your feed post link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  v_reel := creator_link_clean(v_reel);
  v_post := creator_link_clean(v_post);
  if v_reel is not null and v_reel !~* '^https?://' then v_reel := 'https://' || v_reel; end if;
  if v_post is not null and v_post !~* '^https?://' then v_post := 'https://' || v_post; end if;

  select * into d from creator_deliverables where applicant_id = a.id and kind = 'post' for update;
  v_story := 'story' = any(v_list);
  -- Decision 134 (p): in a links-only round the story screenshot is optional.
  if v_story and not v_staff and coalesce((pr ->> 'insights_step')::boolean, true) and nullif(p_story_path, '') is null
     and not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story') then
    raise exception 'Add a screenshot of your story before you submit.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if v_story and nullif(p_story_path, '') is not null then
    v_bytes := creator_upload_check_run(a.id, p_story_path);
  end if;

  v_first := d.id is null or d.first_submitted_at is null;
  -- Staff give the day it was posted; lateness is judged on it.
  if v_staff then v_at := coalesce(nullif(current_setting('studiior.creator_staff_at', true), '')::timestamptz, now()); end if;
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url,
                                    first_submitted_at, updated_at, added_by, added_at)
  values (a.studio_id, a.campaign_id, a.id, 'post', v_reel, v_post, v_at, now(),
          case when v_staff then auth.uid() end, case when v_staff then now() end)
  on conflict (applicant_id, kind) do update
     set reel_url = excluded.reel_url, post_url = excluded.post_url,
         first_submitted_at = case when v_staff then excluded.first_submitted_at
                                   else coalesce(creator_deliverables.first_submitted_at, excluded.first_submitted_at) end,
         updated_at = now(), added_by = excluded.added_by, added_at = excluded.added_at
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

  if v_first and not v_staff and not coalesce((pr ->> 'insights_step')::boolean, true) then
    -- Decision 134 (p): nothing else to send; the numbers are read for them.
    perform queue_notification(a.studio_id, a.member_id, 'creator_post_in',
      jsonb_build_object(
        'selection_date', to_char((pr ->> 'selection_date')::date, 'FMDay FMDD FMMonth'),
        'round_month', to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'Thank you, we have your post. That is everything we need from you.'),
      'creator_post_in:' || a.id);
  elsif v_first and not v_staff then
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
  v_staff boolean;  -- Decision 134 (o)
begin
  select * into a from creator_applicants where id = p_applicant_id;
  -- Decision 134 (o): creator_staff_submit has checked the staff member already.
  v_staff := coalesce(nullif(current_setting('studiior.creator_staff_add', true), '') = p_applicant_id::text, false)
             and coalesce(is_desk_up(a.studio_id), false);
  if not v_staff and not exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid()) then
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
  if not coalesce((pr ->> 'insights_step')::boolean, true) then
    raise exception 'There are no insights to send for this round. We read your post''s public numbers for you.'
      using errcode = 'PT409', detail = 'creator_no_insights';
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
                                    first_submitted_at, updated_at, added_by, added_at)
  values (a.studio_id, a.campaign_id, a.id, 'insights', p_views, p_reach, p_likes, p_saves, p_shares, now(), now(),
          case when v_staff then auth.uid() end, case when v_staff then now() end)
  on conflict (applicant_id, kind) do update
     set views = excluded.views, reach = excluded.reach, likes = excluded.likes,
         saves = excluded.saves, shares = excluded.shares,
         first_submitted_at = coalesce(creator_deliverables.first_submitted_at, excluded.first_submitted_at),
         updated_at = now(), added_by = excluded.added_by, added_at = excluded.added_at
  returning * into d;

  delete from creator_uploads u where u.deliverable_id = d.id and not (u.storage_path = any(v_paths));
  foreach v_path in array v_paths loop
    if not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.storage_path = v_path) then
      v_bytes := creator_upload_check_run(a.id, v_path);
      insert into creator_uploads (studio_id, deliverable_id, kind, storage_path, bytes)
      values (a.studio_id, d.id, 'insight', v_path, v_bytes);
    end if;
  end loop;

  -- Added with the post in one go: creator_deliverable_added says it all.
  if v_first and not (v_staff and coalesce(current_setting('studiior.creator_staff_new_post', true), '') = '1') then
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

CREATE OR REPLACE FUNCTION public.creator_staff_submit(p_applicant_id uuid, p_fields jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; p creator_deliverables%rowtype; i creator_deliverables%rowtype;
  pr jsonb; v_tz text; v_today date; v_post jsonb; v_ins jsonb; v_on date; v_at timestamptz;
  v_new_post boolean := false; v_due date; v_line text; v_url text; v_owes boolean;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then raise exception 'No such creator.' using errcode = 'PT404'; end if;
  if not coalesce(is_desk_up(a.studio_id), false) then
    raise exception 'Adding a creator''s post is for the front desk, a manager or the owner.' using errcode = 'PT403';
  end if;
  if coalesce(a.decision, '') in ('withdrawn', 'not_selected') then
    raise exception 'They are no longer taking part.' using errcode = 'PT409';
  end if;
  v_post := case when jsonb_typeof(p_fields -> 'post') = 'object' then p_fields -> 'post' end;
  v_ins  := case when jsonb_typeof(p_fields -> 'insights') = 'object' then p_fields -> 'insights' end;
  if v_post is null and v_ins is null then
    raise exception 'Add the post or the insights.' using errcode = 'PT400';
  end if;
  pr := creator_progress_run(a.id, now());
  if pr ->> 'session_day' is null then
    raise exception 'They have not attended a creator session yet.' using errcode = 'PT409', detail = 'creator_not_attended';
  end if;
  select timezone into v_tz from studios where id = a.studio_id;
  v_today := studio_today(a.studio_id);
  select * into p from creator_deliverables where applicant_id = a.id and kind = 'post' for update;
  select * into i from creator_deliverables where applicant_id = a.id and kind = 'insights' for update;
  perform set_config('studiior.creator_staff_add', a.id::text, true);

  if v_post is not null then
    if p.first_submitted_at is not null and p.added_at is null then
      raise exception 'They sent this post themselves. Use Needs a fix to ask for a change.' using errcode = 'PT409';
    end if;
    if coalesce(v_post ->> 'posted_on', '') = '' then v_on := v_today;
    elsif v_post ->> 'posted_on' ~ '^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then v_on := (v_post ->> 'posted_on')::date;
    else raise exception 'Posted on is a date.' using errcode = 'PT400'; end if;
    if v_on > v_today then
      raise exception 'Posted on cannot be in the future.' using errcode = 'PT400';
    end if;
    if v_on < (pr ->> 'session_day')::date then
      raise exception 'Posted on cannot be before their session on %.', to_char((pr ->> 'session_day')::date, 'FMDD FMMonth')
        using errcode = 'PT400';
    end if;
    -- The day is what counts; noon of it, or this moment when it is today.
    v_at := case when p.first_submitted_at is not null and (p.first_submitted_at at time zone v_tz)::date = v_on then p.first_submitted_at
                 when v_on = v_today then now()
                 else (v_on + time '12:00') at time zone v_tz end;
    v_new_post := p.first_submitted_at is null;
    perform set_config('studiior.creator_staff_at', v_at::text, true);
    perform set_config('studiior.creator_staff_new_post', case when v_new_post then '1' else '' end, true);
    perform creator_submit_post(a.id, v_post ->> 'reel_url', v_post ->> 'post_url', nullif(v_post ->> 'story_path', ''));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    select a.studio_id, auth.uid(), 'creator.deliverable_recorded_by_staff', 'creator_deliverables', d.id,
           case when p.id is null then null else
             jsonb_build_object('reel_url', p.reel_url, 'post_url', p.post_url, 'first_submitted_at', p.first_submitted_at) end,
           jsonb_build_object('kind', 'post', 'applicant_id', a.id, 'reel_url', d.reel_url, 'post_url', d.post_url,
                              'posted_on', v_on, 'edit', not v_new_post)
      from creator_deliverables d where d.applicant_id = a.id and d.kind = 'post';
  end if;

  if v_ins is not null then
    if i.first_submitted_at is not null and i.added_at is null then
      raise exception 'They sent these insights themselves. Use Needs a fix to ask for a change.' using errcode = 'PT409';
    end if;
    perform creator_submit_insights(a.id,
      (select array_agg(x) from jsonb_array_elements_text(case when jsonb_typeof(v_ins -> 'paths') = 'array' then v_ins -> 'paths' else '[]'::jsonb end) x),
      (v_ins ->> 'views')::int, (v_ins ->> 'reach')::int, (v_ins ->> 'likes')::int, (v_ins ->> 'saves')::int, (v_ins ->> 'shares')::int);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    select a.studio_id, auth.uid(), 'creator.deliverable_recorded_by_staff', 'creator_deliverables', d.id,
           case when i.id is null then null else
             jsonb_build_object('views', i.views, 'reach', i.reach, 'likes', i.likes, 'saves', i.saves, 'shares', i.shares) end,
           jsonb_build_object('kind', 'insights', 'applicant_id', a.id, 'views', d.views, 'reach', d.reach,
                              'likes', d.likes, 'saves', d.saves, 'shares', d.shares, 'edit', i.first_submitted_at is not null)
      from creator_deliverables d where d.applicant_id = a.id and d.kind = 'insights';
  end if;

  pr := creator_progress_run(a.id, now());
  -- Told once, when the post goes in. Insights added on their own send the
  -- existing creator_insights_received, from creator_submit_insights.
  if v_new_post and a.member_id is not null then
    v_owes := pr -> 'insights' ->> 'first_submitted_at' is null and coalesce((pr ->> 'insights_step')::boolean, true);  -- Decision 134 (p)
    v_due := (pr ->> 'insights_due')::date;
    v_line := 'Your insights ' || case when v_due < v_today then 'were due on ' || to_char(v_due, 'FMDay FMDD FMMonth')
                                       when v_due = v_today then 'are due today'
                                       else 'are due on ' || to_char(v_due, 'FMDay FMDD FMMonth') end
              || '. Open your post, tap View insights, take a screenshot and add it on your creator page.';
    v_url := member_portal_url(a.studio_id, case when v_owes then '/creator?open=insights' else '/creator' end);
    perform queue_notification(a.studio_id, a.member_id, 'creator_deliverable_added',
      jsonb_build_object(
        'insights_text', case when v_owes then E'\n\n' || v_line || E'\n\nSubmit my insights: ' || v_url else '' end,
        'insights_html', case when v_owes then '<p>' || v_line || '</p>'
          || '<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="'
          || v_url || '" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Submit my insights</a></td></tr></table>' else '' end,
        'creator_url', v_url,
        'url', v_url,
        'push_body', 'We''ve added your post for you. Thank you!'
                     || case when v_owes then ' Your insights ' || case when v_due < v_today then 'were' else 'are' end || ' due '
                          || case when v_due = v_today then 'today' else 'on ' || to_char(v_due, 'FMDay FMDD FMMonth') end || '.' else '' end),
      'creator_deliverable_added:' || a.id);
  end if;

  perform set_config('studiior.creator_staff_add', '', true);
  perform set_config('studiior.creator_staff_at', '', true);
  perform set_config('studiior.creator_staff_new_post', '', true);
  return pr;
end $function$;

CREATE OR REPLACE FUNCTION public.creator_staff_add_board(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_rows jsonb;
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'Adding a creator''s post is for the front desk, a manager or the owner.' using errcode = 'PT403';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', x.id, 'campaign_id', x.campaign_id, 'campaign_name', x.campaign_name,
           'name', x.name, 'instagram_handle', x.instagram_handle,
           'status', x.p ->> 'status', 'round', x.p ->> 'round', 'session_day', x.p ->> 'session_day',
           'post_due', x.p ->> 'post_due', 'insights_due', x.p ->> 'insights_due', 'post_day', x.p ->> 'post_day',
           'selection_date', x.p ->> 'selection_date', 'deliverables', x.p -> 'deliverables',
           'insights_step', coalesce((x.p ->> 'insights_step')::boolean, true),  -- Decision 134 (p)
           'post', x.p -> 'post', 'insights', x.p -> 'insights')
           order by x.p ->> 'session_day', x.id), '[]'::jsonb)
    into v_rows
    from (select a.id, a.campaign_id, c.name as campaign_name, a.name, a.instagram_handle,
                 creator_progress_run(a.id, now()) as p
            from creator_applicants a
            join creator_campaigns c on c.id = a.campaign_id
           where a.studio_id = p_studio_id and a.decision is null and a.member_id is not null
             and exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                          where b.member_id = a.member_id and b.status = 'attended'
                            and o.creator_campaign_id = a.campaign_id)) x
   where not coalesce((x.p ->> 'locked')::boolean, false)
     and (x.p -> 'post' ->> 'first_submitted_at' is null
          or (x.p -> 'insights' ->> 'first_submitted_at' is null and coalesce((x.p ->> 'insights_step')::boolean, true))
          or coalesce((x.p -> 'post' ->> 'added_by_studio')::boolean, false)
          or coalesce((x.p -> 'insights' ->> 'added_by_studio')::boolean, false));
  return jsonb_build_object('today', studio_today(p_studio_id),
    'timezone', (select timezone from studios where id = p_studio_id), 'rows', v_rows);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_request_fix(p_applicant_id uuid, p_kind text, p_note text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if p_kind = 'insights' and not coalesce((creator_progress_run(a.id, now()) ->> 'insights_step')::boolean, true) then
    raise exception 'This round has no insights step.' using errcode = 'PT409';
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
        -- Decision 134 (l) part 6: the link opens at the form.
        'creator_url', member_portal_url(a.studio_id, '/creator?open=fix'),
        'url', member_portal_url(a.studio_id, '/creator?open=fix'),
        'push_body', 'The studio asked for a small fix to your ' || v_step || '.'),
      'creator_fix_requested:' || d.id || ':' || extract(epoch from now())::bigint);
  end if;
  return pr;
end $function$;

CREATE OR REPLACE FUNCTION public.creator_home_run(p_studio_id uuid, p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m members%rowtype; v_tz text; v_tf text; v_today date; v_this date; v_next date;
  v_set studio_settings%rowtype; out jsonb; v_waiver boolean;
begin
  -- Decision 134 (f): the body of creator_home, for one member, so the staff
  -- preview reads exactly what the creator sees. Internal; callers guard.
  select * into m from members
   where studio_id = p_studio_id and id = p_member_id and deleted_at is null limit 1;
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
    'links_only_from', coalesce(c.links_only_from, date '2027-01-01'),  -- Decision 134 (p)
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
                    'month', date_trunc('month', o.starts_at at time zone v_tz)::date) order by o.starts_at, o.id), '[]'::jsonb)
                   from class_occurrences o
                   left join class_types ct on ct.id = o.class_type_id
                   left join instructors i on i.id = o.instructor_id
                  where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > now()
                    and date_trunc('month', o.starts_at at time zone v_tz)::date in (v_this, v_next)),
    'booking', (select jsonb_build_object('id', b.id, 'occurrence_id', o.id, 'status', b.status,
                                          'starts_at', o.starts_at, 'ends_at', o.ends_at,
                                          'name', coalesce(o.name, ct.name),
                                          -- Decision 134 (j): the last moment to cancel and get the class back.
                                          'cancel_by', creator_cancel_by_run(b.id),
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
                            'member_id', m.id, 'waiver_needed', v_waiver,
                            -- Decision 134 (f): the Intro Offer card, or null.
                            'upsell', creator_upsell_run(m.id));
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
  -- Decision 134 (d): the name and plan names before a save, for the rename audit.
  v_old_name text; v_old_tryout text; v_old_prize text;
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
      || ' may reshare them with credit to you. We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.';
    insert into creator_campaigns (studio_id, name, created_by, rights_text)
    values (p_studio_id, btrim(f ->> 'name'), auth.uid(), v_default_rights)
    returning * into c;
  else
    select * into c from creator_campaigns where id = p_id and studio_id = p_studio_id for update;
    if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
    v_old_name := c.name;
    select name into v_old_tryout from membership_plans where id = c.tryout_plan_id;
    select name into v_old_prize from membership_plans where id = c.prize_plan_id;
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
  -- Decision 134 (d): a name change gets its own audit row, with both plan names.
  if p_id is not null and v_old_name is distinct from c.name then
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (p_studio_id, auth.uid(), 'creator.campaign_renamed', 'creator_campaigns', c.id,
            jsonb_build_object('name', v_old_name, 'tryout_plan', v_old_tryout, 'prize_plan', v_old_prize),
            jsonb_build_object('name', c.name,
              'tryout_plan', (select name from membership_plans where id = c.tryout_plan_id),
              'prize_plan', (select name from membership_plans where id = c.prize_plan_id)));
  end if;
  return jsonb_build_object('ok', true, 'id', c.id);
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
           coalesce((pr.p ->> 'insights_step')::boolean, true) as insights_step,  -- Decision 134 (p)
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
         -- Decision 134 (p): the Reels in, which is what the round is ranked on.
         'reels_in', (select count(*) from jsonb_array_elements(rows) x
                       where (x ->> 'judged_round')::date = j.month and x ->> 'decision' is null
                         and nullif(x -> 'deliverables' -> 'post' ->> 'reel_url', '') is not null),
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

CREATE OR REPLACE FUNCTION public.template_sample_context(p_studio_id uuid, p_to_email text, p_first_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  s studios%rowtype; st studio_settings%rowtype; v_tz text; v_fmt text;
  v_plan membership_plans%rowtype; o record; v_when text; v_offer_ends text;
  v_n3 text; v_n3line text; v_n3html text; v_links text;
  v_clist text; v_roster text; v_roster_html text; v_li text;
  v_fee text;
  -- Decision 80 (g): the creator emails' sample values.
  cc creator_campaigns%rowtype; v_cthis date; v_cnext date; v_csel date; v_cday date;
  v_csess timestamptz; v_cline text; v_cnote text; v_creator jsonb;
  -- Decision 138 (j): the morning summary's sample schedule, HTML part.
  v_sample_html text;
begin
  select * into s from studios where id = p_studio_id;
  select * into st from studio_settings where studio_id = p_studio_id;
  v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
  v_fee := fmt_money(coalesce(nullif(st.free_first_reservation_fee_cents, 0), 15000), s.currency);

  select o2.id, coalesce(ct.name, o2.name, 'a class') as cname, o2.starts_at,
         rm.name as room, split_part(coalesce(i.display_name, ''), ' ', 1) as instr
    into o
    from class_occurrences o2
    left join class_types ct on ct.id = o2.class_type_id
    left join rooms rm on rm.id = o2.room_id
    left join instructors i on i.id = o2.instructor_id
   where o2.studio_id = p_studio_id and o2.status = 'scheduled' and o2.starts_at > now()
   order by o2.starts_at limit 1;

  if st.intro_offer_plan_id is not null then
    select * into v_plan from membership_plans where id = st.intro_offer_plan_id;
  end if;
  if v_plan.id is null then
    select * into v_plan from membership_plans
     where studio_id = p_studio_id and status = 'active' order by sort_order limit 1;
  end if;

  v_when := case when o.starts_at is not null
    then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') || ' at ' || fmt_clock(o.starts_at, v_tz, v_fmt)
    else '' end;
  v_offer_ends := to_char((now() + interval '14 days') at time zone v_tz, 'FMDD Mon YYYY');

  with s3(nm, ts) as (
    values
      ('Reformer Flow', ((((now() at time zone v_tz)::date + 1) + time '07:00') at time zone v_tz)),
      ('Barre',         ((((now() at time zone v_tz)::date + 2) + time '18:00') at time zone v_tz)),
      ('Mat Pilates',   ((((now() at time zone v_tz)::date + 3) + time '09:00') at time zone v_tz))
  )
  select
    string_agg(to_char(ts at time zone v_tz, 'FMDy ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm, '; ' order by ts),
    string_agg('<a href="' || member_portal_url(p_studio_id, '/book') || '">'
               || to_char(ts at time zone v_tz, 'FMDy ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm || '</a>', ', ' order by ts),
    string_agg(to_char(ts at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm, E'\n' order by ts),
    string_agg('<li>' || to_char(ts at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm || '</li>', '' order by ts)
    into v_n3, v_links, v_roster, v_li
    from s3;
  v_clist := v_roster;
  v_roster_html := '<ul style="margin:0;padding-left:20px">' || v_li || '</ul>';
  v_n3line := ' Here are the next ones with space: ' || v_n3 || '.';
  v_n3html := '<p>Here are the next ones with space: ' || v_links || '.</p>';

  -- Decision 80 (g): every token the eleven creator emails use, from the
  -- studio's open campaign when there is one (worked out the way creator_invite
  -- and creator_confirm_winners do), plain placeholders otherwise. Merged FIRST,
  -- so a key the other templates already fill (month, time, book_url) keeps
  -- its existing value.
  select * into cc from creator_campaigns
   where studio_id = p_studio_id and status = 'open' order by created_at desc limit 1;
  v_cday  := studio_today(p_studio_id);
  v_cthis := date_trunc('month', v_cday::timestamp)::date;
  v_cnext := (v_cthis + interval '1 month')::date;
  v_csel  := v_cnext + (coalesce(cc.selection_day, 5) - 1);
  v_csess := ((v_cday + 3) + time '10:00') at time zone v_tz;
  v_cline := case when cc.id is not null then creator_not_selected_line_run(cc.id) end;
  v_cnote := E'Could you add the feed post link too? The Reel link is in already.\n\nThank you!';
  v_creator := jsonb_build_object(
    'campaign_name', coalesce(cc.name, 'Creator Collab'),
    'cap', coalesce(cc.monthly_cap, 24)::text,
    'winners', coalesce(cc.winners_per_round, 3)::text,
    -- Audit wording fixes, 7 Dec (2) and (4): the new creator tokens for a test send.
    'winners_words', creator_winners_words(cc.winners_per_round),
    'deliverables_words', creator_deliverables_words(cc.deliverables),
    'waiting_line', 'We''re waiting for a few more creators to join and will confirm by '
                    || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                    || '. If it does not fill in time, your free class stays yours and you can pick another session straight away.',
    'posting_days', coalesce(cc.posting_days, 7)::text,
    'prize_classes', coalesce(cc.prize_classes, 10)::text,
    'prize_validity_days', coalesce(cc.prize_validity_days, 30)::text,
    'rights', coalesce(nullif(cc.rights_text, ''),
      'Your posts carry Instagram''s paid partnership or collab label. ' || s.name
      || ' may reshare them with credit to you. We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.'),
    'invite_url', member_portal_url(p_studio_id, '/creator/sample'),
    -- Decision 134 (g): the new-person line (the sign-in paragraph) as the sample.
    'account_line', 'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed. You can set a password afterwards so you never need the link again.',
    'creator_url', member_portal_url(p_studio_id, '/creator'),
    'book_url', member_portal_url(p_studio_id, '/book'),
    'month', to_char(v_cthis, 'FMMonth'),
    'next_month', to_char(v_cnext, 'FMMonth'),
    'round_month', to_char(v_cthis, 'FMMonth'),
    'selection_date', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'selection_day', to_char(make_date(2000, 1, coalesce(cc.selection_day, 5)), 'FMDDth'),
    'next_selection', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'date', to_char(v_csess at time zone v_tz, 'FMDay FMDD FMMonth'),
    'cutoff', fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
              || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth'),
    'due_when', 'on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    -- Decision 134 (l) part 8.
    'due_phrase', 'is due on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due_phrase', 'are due on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due', to_char(v_cday + 7, 'FMDay FMDD FMMonth'),
    'deliverables_line', creator_deliverables_line(coalesce(cc.deliverables, array['reel', 'feed_post'])),
    'step_name', 'post',
    -- Decision 134 (o).
    'insights_text', E'\n\nYour insights are due on ' || to_char(v_cday + 7, 'FMDay FMDD FMMonth') || E'. Open your post, tap View insights, take a screenshot and add it on your creator page.\n\nSubmit my insights: ' || member_portal_url(p_studio_id, '/creator?open=insights'),
    'insights_html', '<p>Your insights are due on ' || to_char(v_cday + 7, 'FMDay FMDD FMMonth') || '. Open your post, tap View insights, take a screenshot and add it on your creator page.</p><table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="' || member_portal_url(p_studio_id, '/creator?open=insights') || '" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Submit my insights</a></td></tr></table>',
    'fix_note_text', v_cnote,
    'fix_note_html', message_paragraphs_html(v_cnote),
    'not_selected_line', case when v_cline is null then '' else v_cline || E'\n\n' end,
    'not_selected_html', case when v_cline is null then '' else '<p>' || v_cline || '</p>' end,
    -- Step 53 (134 (c) note): the Intro Offer line and button, from the plan.
    'intro_offer_line', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_line',
    'intro_offer_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_html',
    'intro_offer_button', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button',
    'intro_offer_button_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button_html',
    'valid_until', to_char(v_cday + coalesce(cc.prize_validity_days, 30), 'FMDay FMDD FMMonth'),
    'note_text', 'The Reels for your last two visits did not come in, so we have ended the prize early.',
    -- Decision 134 (j): the creator reminder and confirmation sample tokens.
    'when_word', 'tomorrow',
    'with_coach', coalesce(' with ' || (select nullif(split_part(btrim(i.display_name), ' ', 1), '')
                                          from instructors i where i.studio_id = p_studio_id and i.status = 'active'
                                         order by i.display_name limit 1), ''),
    -- Decision 136: the studio's own address, as the creator reminder prints it.
    'address_line', coalesce(' The studio is at ' || (select location_address_line(l.id) from locations l
                                                      where l.studio_id = p_studio_id and l.status = 'active'
                                                      order by l.is_primary desc, l.created_at limit 1) || '.', ''),
    'confirm_line', ' We''ll confirm by ' || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth') || '.',
    'cancel_line', 'Cancel by ' || fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
                   || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                   || ' on your creator page if you cannot make it. After that, or if you do not come, '
                   || 'your free creator class is used and cannot be rebooked.');

  -- Decision 138 (j): the sample schedule's HTML part, built once.
  v_sample_html := '<p>' || fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked<br>'
                || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || '<br>'
                || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session</p>';

  return v_creator || jsonb_build_object(
    'to_email', p_to_email,
    'first_name', p_first_name,
    'studio_name', s.name,
    'class_name', coalesce(o.cname, 'a class'),
    'occurrence_id', o.id,
    'when', v_when,
    'where_line', case when nullif(o.room, '') is not null then ', in ' || o.room else '' end,
    'when_short', 'tomorrow',
    'when_time', case when o.starts_at is not null then fmt_clock(o.starts_at, v_tz, v_fmt) else '' end,
    'day', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth') else 'Monday 9 November' end,
    'time', case when o.starts_at is not null then fmt_clock(o.starts_at, v_tz, v_fmt) else '' end,
    'deadline_short', case when o.starts_at is not null then fmt_clock(o.starts_at - interval '12 hours', v_tz, v_fmt) || ' ' || to_char((o.starts_at - interval '12 hours') at time zone v_tz, 'FMDy') else 'the evening before' end,
    'cancel_deadline', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') else 'the day before' end,
    'manage_link', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'book_url', member_portal_url(p_studio_id, '/book'),
    'schedule_url', member_portal_url(p_studio_id, '/book'),
    'offer_plan_name', coalesce(v_plan.name, 'a membership'),
    'offer_detail', coalesce(plan_card_detail(v_plan.id), ''),
    'offer_price', case when v_plan.id is not null then fmt_money(v_plan.price_cents, v_plan.currency) else '' end,
    'offer_ends', v_offer_ends, 'offer_plan_id', v_plan.id,
    'offer_line', first_class_offer_line_run(p_studio_id),
    'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/preview'),
    'buy_url', case when v_plan.id is not null then member_portal_url(p_studio_id, '/buy/' || v_plan.id::text) else member_portal_url(p_studio_id, '/account/plan') end,
    'plan_name', coalesce(v_plan.name, 'your plan'),
    'credits', '3', 'credits_left', '3',
    'expires_on', v_offer_ends, 'ends_on', v_offer_ends,
    'renew_url', case when v_plan.id is not null then member_portal_url(p_studio_id, '/buy/' || v_plan.id::text) else member_portal_url(p_studio_id, '/account/plan') end,
    'last_class', coalesce(o.cname, 'your class'),
    'last_class_date', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDD Mon') else '' end,
    'instructor_first', coalesce(nullif(o.instr, ''), 'your instructor'),
    'instructor_first_name', coalesce(nullif(o.instr, ''), 'your instructor'),
    'days_since', '10',
    'product', 'Grip socks', 'quantity', '1')
  || jsonb_build_object(
    'instructor_name', p_first_name,
    'href', instructor_portal_url(p_studio_id, '/instructor/schedule'),
    'schedule_link', instructor_portal_url(p_studio_id, '/instructor/schedule'),
    'booked_line', '3 booked',
    'count', '3',
    'plural', 's',
    'month', to_char(now() at time zone v_tz, 'FMMonth'),
    'period', 'this period',
    'due_on', to_char((now() + interval '3 days') at time zone v_tz, 'FMDay FMDD Mon'),
    'due_wording', 'soon',
    -- Decision 140 part 2: the reworded availability reminder's tokens.
    'due_date', to_char((now() + interval '3 days') at time zone v_tz, 'FMDD FMMonth'),
    'availability_url', instructor_portal_url(p_studio_id, '/instructor/availability'),
    'hours', '12',
    'amount', fmt_money(90000, s.currency),
    'old_when', case when o.starts_at is not null
                     then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock(o.starts_at, v_tz, v_fmt)
                     else 'Monday 9 November, 07:00' end,
    'cancelled_count', '1',
    'booked', '4',
    'capacity', '8',
    'reason', 'cancelled by the studio',
    'claim_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')))
  || jsonb_build_object(
    'next_three', v_n3,
    'next_three_line', v_n3line,
    'next_three_html', v_n3html,
    'class_list', v_clist,
    'roster', v_roster,
    'roster_html', v_roster_html)
  || jsonb_build_object(
    'staff_first_name', p_first_name,
    'member_name', coalesce(nullif(p_first_name, ''), 'A member'),
    'message', 'Hi, could I move my Saturday class to Sunday?',
    'message_html', 'Hi, could I move my Saturday class to Sunday?',
    'messages_url', member_portal_url(p_studio_id, '/messages'),
    'reply_url', coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com') || '/messages')
  || jsonb_build_object(
    'old_class_name', coalesce(o.cname, 'a class'),
    'bookings_url', member_portal_url(p_studio_id, '/'))
  || jsonb_build_object(
    'class_name', coalesce(o.cname, 'a class'),
    'day', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth'),
    'n_more', 2,
    'cutoff_time', coalesce(v_when, 'the cut-off'),
    'class_list_core', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0"><tr><td style="border:1px solid #E7E5E4;border-radius:8px;padding:16px"><div style="font-size:16px;font-weight:600;color:#14170E">' || coalesce(o.cname, 'a class') || '</div><div style="font-size:14px;color:#57534E;margin-top:4px">' || coalesce(v_when, 'soon') || '</div><div style="font-size:13px;color:#78716C;margin-top:2px">3 in already · 4 spots left</div><table role="presentation" style="margin-top:12px"><tr><td style="border-radius:6px;background:{accent}"><a href="#" style="display:inline-block;padding:10px 20px;color:{accent_on};text-decoration:none;font-weight:600;border-radius:6px">Move me to this class</a></td></tr></table></td></tr></table>',
    'class_list_core_text', '- ' || coalesce(o.cname, 'a class') || ' · ' || coalesce(v_when, 'soon') || ' (3 in already, 4 spots left)')
  || jsonb_build_object(
    'n_running', 2, 'n_cancelled', 1,
    'pay_line', 'You''re paid on who''s checked in.',
    'going_ahead', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse"><tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Running</td></tr><tr><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Time</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Class</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Booked</th></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '07:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Reformer Flow</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">4 of 6</td></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '18:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Barre</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">5 of 8</td></tr></table>',
    'going_ahead_text', 'Running' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '07:00') at time zone v_tz, v_tz, v_fmt) || '  Reformer Flow  4 of 6' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '18:00') at time zone v_tz, v_tz, v_fmt) || '  Barre  5 of 8',
    'cancelled', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse"><tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Cancelled, not enough bookings</td></tr><tr><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Time</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Class</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Booked</th></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '09:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Mat Pilates</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">1 of 3 needed</td></tr></table>',
    'cancelled_text', 'Cancelled, not enough bookings' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '09:00') at time zone v_tz, v_tz, v_fmt) || '  Mat Pilates  1 of 3 needed')
  -- Decision 103: reservation tokens.
  || jsonb_build_object(
    'fee', v_fee,
    'from_date', to_char(now() at time zone v_tz, 'FMDD Mon'),
    'deadline', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') else 'the day before' end,
    'plans_url', member_portal_url(p_studio_id, '/account/plan'),
    'pay_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'cancel_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'reservation_line', '',
    'reservation_html', '')
  -- Decision 103a: closure sample tokens so the Templates preview fills them.
  || jsonb_build_object(
    'from', to_char(now() at time zone v_tz, 'FMDy FMDD FMMon'),
    'to', to_char((now() + interval '2 days') at time zone v_tz, 'FMDy FMDD FMMon'),
    'resume_date', to_char((now() + interval '7 days') at time zone v_tz, 'FMDay FMDD FMMonth YYYY'),
    'notice', 'We are closed for renovations.',
    'class_list_html', closure_card_html('Reformer Flow', v_clist),
    'schedule_url', instructor_portal_url(p_studio_id, '/instructor/schedule'))
  -- Housekeeping: refund + credited-back tokens so those previews render clean.
  || jsonb_build_object(
    'method', 'GCash', 'reference', 'rfd-sample-0001',
    'plan_link', member_portal_url(p_studio_id, '/account/plan'), 'button', '')
  -- Step 11: the roster table rows and a two-paragraph sample message.
  || jsonb_build_object(
    'roster_rows', jsonb_build_array(
      jsonb_build_object('day', 'Mon 7 Dec', 'time', fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt), 'class', 'Reformer Flow'),
      jsonb_build_object('day', 'Wed 9 Dec', 'time', fmt_clock(timestamptz '2026-12-09 18:00+00', 'UTC', v_fmt), 'class', 'Reformer Sculpt')),
    'message', E'Hi! Just a reminder about tomorrow.\n\nBring grip socks and water.\nSee you there!',
    'message_html', 'Hi! Just a reminder about tomorrow.<br><br>Bring grip socks and water.<br>See you there!')
  -- Decision 111 (b): what came back, for the class_cancelled preview.
  || jsonb_build_object('returned_line', 'Your class credit is back on your account.')
  -- Decision 121: plan confirmation and studio credit sample tokens.
  || jsonb_build_object(
    'plan_status', 'ready 🎀', 'credits_line', '10 classes',
    'valid_line', 'Valid from 28 Nov 2026 to 27 Jan 2027',
    'starts_on', '28 Nov 2026', 'expires_on', '27 Jan 2027', 'renews_on', '',
    'paid_line', 'Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)',
    'receipt_url', member_portal_url(p_studio_id, '/purchases?tab=payments'),
    'name', 'Mari', 'balance', '₱500',
    'note_line', 'A thank-you for your patience.',
    'note_html', '<p>A thank-you for your patience.</p>')
  -- Decision 121 (a): the Barkada line, empty for every other plan.
  || jsonb_build_object('group_line', '', 'group_html', '')
  -- Decision 125 and 123 (b): the website message and the alarm sample tokens.
  || jsonb_build_object(
    'email', 'mari@example.com', 'phone', '+63 917 123 4567',
    'page_url', 'https://www.example.com/schedule',
    'problem', 'it took 3.1 seconds to load', 'since', '9:30 AM')
  -- Decision 138 (j): the morning summary's sample, with a flex class still
  -- short of its minimum and a creator session.
  || jsonb_build_object(
    'n_classes', 3, 'n_booked', 7, 'day_counts', '3 classes, 7 booked',
    'schedule_text', fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked' || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                  || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session',
    'schedule_html', v_sample_html, 'schedule_table_html', v_sample_html,
    'attention_text', 'Mari Santos: has an active plan but is still marked lead',
    'attention_html', '<p>Mari Santos: has an active plan but is still marked lead</p>',
    'dashboard_url', coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com') || '/')
  -- Decision 138 (l): two classes deciding tonight at 8:00 PM (or 20:00).
  || jsonb_build_object(
    'deciding_text', 'Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more' || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ben · 0/6 booked · needs 2 more',
    'deciding_html', '<p>Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'</p>\n<p>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more<br>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || E' Reformer Flow · Ben · 0/6 booked · needs 2 more</p>\n');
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
    'creator_winner', 'creator_not_selected', 'creator_prize_withdrawn',
    'creator_session_reminder', 'creator_session_confirmed',
    'class_type_changed',
    -- Decision 140 part 9: the availability reminder pushes too.
    'availability_due',
    -- Decision 142: the first class offer and its reminder.
    'first_class_offer', 'first_class_offer_reminder',
    -- Decision 134 (m) part 17: the optional push of a staff-written creator email.
    'creator_message',
    -- Decision 134 (o): staff added a creator's post.
    'creator_deliverable_added',
    -- Decision 134 (p): a post in a links-only round.
    'creator_post_in']
$function$;

CREATE OR REPLACE FUNCTION public.creator_leaderboard(p_campaign_id uuid, p_round date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c creator_campaigns%rowtype; v_round date; v_tz text; v_today date; v_sel date; v_next date;
        rr creator_rounds%rowtype; v_rows jsonb;
        v_open boolean; v_run creator_read_runs%rowtype; v_manual boolean;  -- Decision 134 (p)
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
  v_open := creator_suggest_open_run(c.id, v_round, now());
  select * into v_run from creator_read_runs r where r.studio_id = c.studio_id order by r.started_at desc, r.id desc limit 1;
  v_manual := exists (select 1 from creator_read_runs r where r.studio_id = c.studio_id and r.kind = 'manual' and r.run_date = v_today and r.status <> 'failed');

  -- Lists: winner, eligible (a Reel link in and eligible), not_eligible (everyone
  -- else in the round), moved_on (carried out of this round since). Decision
  -- 134 (p): eligible creators by rank, engagement points only.
  select coalesce(jsonb_agg(to_jsonb(x) - 'sort_list' order by x.sort_list,
           x.place asc nulls last, lower(x.name), x.id), '[]'::jsonb)
    into v_rows
    from (
      select a.id, a.name, a.email, a.instagram_handle, a.follower_count, a.member_id,
             l.list, case l.list when 'winner' then 0 when 'eligible' then 1 when 'not_eligible' then 2 else 3 end as sort_list,
             pr.p ->> 'status' as status,
             case when l.list = 'not_eligible' and not coalesce(creator_eligible_run(a.id), false)
                  then case when a.eligibility_override = false then 'Marked not eligible' else 'A past winner' end
                  when l.list = 'not_eligible' and po.first_submitted_at is not null then 'No Reel link' end as ineligible_reason,
             -- Decision 134 (p): the rank and the numbers behind it.
             rk.place, coalesce(rk.points, (sc.s ->> 'points')::numeric) as points, sc.s as reel,
             coalesce(l.list = 'eligible' and v_open and rr.closed_at is null
                      and rk.place <= coalesce(c.winners_per_round, 3), false) as suggested,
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
              case when coalesce(creator_eligible_run(a.id), false) and po.first_submitted_at is not null
                        and nullif(btrim(coalesce(po.reel_url, '')), '') is not null
                   then 'eligible' else 'not_eligible' end
            else 'moved_on' end as list) l
        left join creator_round_ranking_run(c.id, v_round, now()) rk on rk.applicant_id = a.id
        cross join lateral (select coalesce(rk.score, creator_reel_score_run(a.id, now())) as s) sc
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
      'can_confirm', rr.closed_at is null and v_today >= v_sel,
      -- Decision 134 (p): the reads, and when a winner is suggested.
      'final_read_on', v_sel - 1,
      'suggest_open', v_open,
      'insights_step', v_round < coalesce(c.links_only_from, date '2027-01-01'),
      'next_read_on', case when rr.closed_at is null and v_today < v_sel then creator_read_next_run(c.studio_id, now()) end,
      'reading_now', coalesce(v_run.status = 'running', false),
      'can_read_now', rr.closed_at is null and v_today < v_sel and not v_manual and coalesce(v_run.status, '') <> 'running',
      'read_now_used', v_manual,
      'last_read', case when v_run.id is null then null else jsonb_build_object(
        'kind', v_run.kind, 'status', v_run.status, 'note', v_run.note,
        'at', coalesce(v_run.finished_at, v_run.started_at)) end),
    'rows', v_rows);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_confirm_winners(p_campaign_id uuid, p_round date, p_applicant_ids uuid[], p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c creator_campaigns%rowtype; rr creator_rounds%rowtype; a creator_applicants%rowtype;
  v_round date; v_today date; v_sel date; v_next date; v_ends date; v_plan uuid; v_ms uuid;
  v_ids uuid[]; v_id uuid; v_line text; v_won jsonb := '[]'::jsonb; v_moved int := 0; v_mailed int := 0;
  v_ins boolean;
  -- Decision 134 (p): the suggested winners, the ranking kept in the audit, the reason.
  v_suggested uuid[]; v_ranking jsonb; v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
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
                                            and d.kind = 'post' and d.first_submitted_at is not null
                                            and nullif(btrim(coalesce(d.reel_url, '')), '') is not null) then
      raise exception '% has not sent their Reel link yet.', coalesce(nullif(a.name, ''), 'That creator') using errcode = 'PT409';
    end if;
  end loop;

  -- Decision 134 (p) part 6: the suggestion is confirmed as it is; anything else
  -- needs a short reason, which goes on record with the ranking.
  select coalesce(array_agg(r.applicant_id order by r.place) filter (where r.place <= coalesce(c.winners_per_round, 3)), array[]::uuid[]),
         coalesce(jsonb_agg(jsonb_build_object('applicant_id', r.applicant_id, 'rank', r.place, 'points', r.points,
                                               'reading', r.score ->> 'basis') order by r.place nulls last, r.applicant_id), '[]'::jsonb)
    into v_suggested, v_ranking
    from creator_round_ranking_run(c.id, v_round, now()) r;
  if not (v_ids @> v_suggested and v_suggested @> v_ids) then
    if v_reason is null then
      raise exception 'Say in a few words why you are not choosing the suggested winner.' using errcode = 'PT400', detail = 'creator_reason_needed';
    end if;
    if length(v_reason) > 300 then raise exception 'Keep the reason under 300 characters.' using errcode = 'PT400'; end if;
  else
    v_reason := null;
  end if;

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
  -- were eligible (134 (p): a Reel link in) hear about it (the Go amendment).
  v_next := creator_next_open_round_run(c.id, v_round);
  v_line := creator_not_selected_line_run(c.id);
  for a in select ap.* from creator_applicants ap
            where ap.campaign_id = c.id and ap.decision is null and not (ap.id = any(v_ids))
              and creator_round_of_run(ap.id) = v_round
            order by ap.id for update loop
    v_ins := coalesce(creator_eligible_run(a.id), false)
             and exists (select 1 from creator_deliverables d where d.applicant_id = a.id
                           and d.kind = 'post' and d.first_submitted_at is not null
                           and nullif(btrim(coalesce(d.reel_url, '')), '') is not null);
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
                          || to_char(v_next, 'FMMonth') || '.')
             -- Step 53 (134 (c) note): the Intro Offer line and button.
             || creator_intro_offer_run(a.studio_id, a.member_id),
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
                             'not_selected_emails', v_mailed, 'prize_ends_on', v_ends,
                             'suggested', to_jsonb(v_suggested), 'reason', v_reason, 'ranking', v_ranking));
  return jsonb_build_object('ok', true, 'winners', cardinality(v_ids), 'moved', v_moved,
                            'emailed', v_mailed, 'next_round', v_next, 'prize_ends_on', v_ends);
end $function$;

CREATE OR REPLACE FUNCTION public.daily_money_check(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_items jsonb := '[]'::jsonb; v_html text := ''; v_text text := '';
  r record; v_n int; v_line text;
begin
  if not is_service_context() then
    raise exception 'the daily check runs as the backend' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;

  for r in
    -- 1. reservation fee paid, no seat, no credit
    select mname(b.member_id) || ': paid a reservation fee for ' || cname(b.occurrence_id)
           || ' but has no seat and no credit' as line
      from payments p
      join bookings b on b.id = p.booking_id
     where p.studio_id = p_studio_id and p.kind = 'reservation_fee'
       and p.status in ('succeeded','partially_refunded')
       and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from member_credits mc
                        where mc.booking_id = b.id and mc.reason = 'reservation_credit' and mc.voided_at is null)
    union all
    -- 2. a hold older than its window
    select mname(b.member_id) || ': the hold on ' || cname(b.occurrence_id)
           || ' expired ' || ago(b.hold_until) || ' and is still open'
      from bookings b
     where b.studio_id = p_studio_id and b.hold_until is not null and b.hold_until < now()
       and b.status in ('booked','pending_payment')
    union all
    -- 3. a succeeded payment attached to nothing
    select mname(p.member_id) || ': a succeeded payment of ' || money_txt(p.amount_cents, p.currency)
           || ' is attached to nothing'
      from payments p
     where p.studio_id = p_studio_id and p.status = 'succeeded'
       and p.membership_id is null and p.booking_id is null
       and p.product_order_id is null and p.group_purchase_id is null
       -- Decision 108 (b): a member-less payment (a gift card) is attached to its card.
       and p.member_id is not null
    union all
    -- 4. a member with an active plan still marked lead
    select mname(m.id) || ': has an active plan but is still marked lead'
      from members m
     where m.studio_id = p_studio_id and m.status = 'lead' and m.deleted_at is null and not m.is_test_account
       and exists (select 1 from memberships ms where ms.member_id = m.id and ms.status = 'active')
    union all
    -- 5. a live booking in a cancelled or ended class
    select mname(b.member_id) || ': booked in ' || cname(b.occurrence_id)
           || case when o.status = 'cancelled' then ' which was cancelled' else ' which has already ended' end
      from bookings b join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id and b.status in ('booked','pending_payment')
       and (o.status = 'cancelled' or (o.status = 'scheduled' and o.ends_at < now()))
    union all
    -- 6. a member double-booked in one class
    select mname(x.member_id) || ': booked twice in ' || cname(x.occurrence_id)
      from (select member_id, occurrence_id from bookings
             where studio_id = p_studio_id and status in ('booked','attended','pending_payment')
             group by member_id, occurrence_id having count(*) > 1) x
    union all
    -- 7. a notification unsent for more than an hour
    select (select count(*) from notifications n
             where n.studio_id = p_studio_id and n.status = 'scheduled'
               and n.scheduled_for < now() - interval '1 hour')::text
           || ' emails have been waiting over an hour to send'
     where exists (select 1 from notifications n
                    where n.studio_id = p_studio_id and n.status = 'scheduled'
                      and n.scheduled_for < now() - interval '1 hour')
    union all
    -- 8. an attended booking with no signed waiver
    select mname(b.member_id) || ': attended ' || cname(b.occurrence_id) || ' without signing the waiver'
      from bookings b join members m on m.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'attended'
       and coalesce((select require_waiver from studio_settings where studio_id = p_studio_id), false)
       and exists (select 1 from waiver_versions wv where wv.studio_id = p_studio_id)
       and m.waiver_signed_at is null and not m.is_test_account
    union all
    -- 9. emails that failed in the last day, with the reason
    select count(*)::text || ' emails failed: ' || coalesce(nullif(btrim(fx.reason), ''), 'no reason given')
      from (select coalesce(split_part(error, ':', 1), 'unknown') as reason
              from notifications
             where studio_id = p_studio_id and status = 'failed'
               and coalesce(failed_at, created_at) > now() - interval '1 day') fx
     group by fx.reason
    union all
    -- 10. Decision 103(h): a credit-covered booking the owing shape would dun
    -- (the covered marker is missing). The belt against a covered booking being
    -- reported as due; member_reservation_dues excludes covered bookings.
    select mname(b.member_id) || ': covered booking ' || cname(b.occurrence_id)
           || ' is reported as owing the fee'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
     where b.studio_id = p_studio_id
       and not coalesce(b.reservation_credit_covered, false)
       and exists (select 1 from audit_logs a where a.action = 'reservation.credit_used'
                    and a.entity_table = 'bookings' and a.entity_id = b.id)
       and b.status = 'booked' and b.payment_source = 'comp'
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
    union all
    -- 11. Decision 108 (a): a flex class before its cut-off carrying a
    -- reached-minimum mark with fewer paid seats than its minimum.
    select cname(o.id) || ' is marked as reached its minimum with '
           || pc.paid || ' paid of ' || o.minimum_bookings
      from class_occurrences o
      cross join lateral (select count(*)::int as paid from bookings b
             where b.occurrence_id = o.id
               and b.status in ('booked','attended','no_show','pending_payment')
               and not (coalesce(b.payment_source = 'drop_in', false)
                        and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) pc
     where o.studio_id = p_studio_id and o.status = 'scheduled'
       and coalesce(o.flex, false) and o.committed_at is null
       and (o.flex_reached_minimum_at is not null or o.core_reached_minimum_at is not null)
       and o.minimum_bookings is not null and pc.paid < o.minimum_bookings
       and now() < coalesce((select g.cutoff_at from occurrence_guarantee_run(o.id) g), o.starts_at)
    union all
    -- 12. Decision 108 (a) and (c): a pay line whose amount does not match its
    -- own recorded basis, read at the tier the class had when it was decided.
    -- Settled lines (corrected, voided, restored) are skipped.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency) || ' but its basis gives '
           || money_txt((rv ->> 'basis_expected')::int, ipr.currency)
      from instructor_pay_records ipr
      cross join lateral pay_line_review_run(ipr.id) rv
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'basis_expected') is not null
       and (rv ->> 'basis_expected')::int <> ipr.amount_cents
    union all
    -- 12b. Decision 108 (b) and (c): a pay line on a decided class whose amount
    -- differs from 75 (l). Settled lines are skipped, and a class whose tier
    -- changed since it was decided is left to item 12's basis check.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency)
           || case when x.expected = 0 and o.status = 'cancelled'
                   then ' but the class did not run and pays nothing'
                   else ' but the rules give ' || money_txt(x.expected, ipr.currency) end
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
      join class_occurrences o on o.id = ipr.occurrence_id
      cross join lateral pay_line_review_run(ipr.id) rv
      cross join lateral (select (compute_class_pay_run(o.id) ->> 'amount_cents')::int as expected) x
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and (o.status = 'cancelled' or o.attendance_finalised_at is not null)
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'decision_tier') is not distinct from (rv ->> 'today_tier')
       and x.expected is not null and x.expected <> ipr.amount_cents
    union all
    -- 13. Decision 103 (j): a free first class seat past its deadline that was
    -- kept because its due email was never sent.
    select mname(b.member_id) || ': ' || cname(b.occurrence_id)
           || ' was kept because the pay-to-keep email never reached them'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
      join members mb on mb.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'booked' and b.payment_source = 'comp'
       and o.starts_at > now() - interval '1 day'
       and not coalesce(b.reservation_credit_covered, false)
       and mb.reservation_fee_waived_at is null and not coalesce(b.reservation_fee_waived, false)
       and not mb.is_test_account
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) <= now()
       and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
       and exists (select 1 from notifications n
                    where n.dedupe_key = 'free_reservation_due:' || b.id
                       or n.dedupe_key like 'free_reservation_due:' || b.id || ':%')
       and not free_due_sent(b.id, o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)))
    union all
    -- 14. Decision 108 (b): a class that ran with no pay line.
    select coalesce(cname(o.id), 'A class') || ' ran with no pay line'
      from class_occurrences o
      join studio_settings st on st.studio_id = o.studio_id
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is not null
       and (coalesce(st.guarantees_enabled, false) or coalesce(st.flex_enabled, false))
       and o.ends_at < now() - interval '1 hour' and o.starts_at > now() - interval '14 days'
       and not exists (select 1 from instructor_pay_records ipr2 where ipr2.occurrence_id = o.id)
    union all
    -- 15. Decision 108 (b): an always-runs class past its start never committed.
    select coalesce(cname(o.id), 'An always-runs class') || ' started and was never committed'
      from class_occurrences o
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.studio_id = p_studio_id and o.status = 'scheduled' and g.tier = 'always'
       and o.committed_at is null
       and o.starts_at < now() - interval '30 minutes' and o.starts_at > now() - interval '14 days'
    union all
    -- 16. Decision 141 (6): a class that ran with nobody checked in.
    select 'Check this class: ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' with '
           || coalesce((select display_name from instructors where id = ipr.instructor_id), 'a coach')
           || ' had nobody checked in. Settle it on the Pay page'
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
     where ipr.studio_id = p_studio_id and ipr.type = 'class' and ipr.confirmed_at is null
       and pay_line_state_run(ipr.id) = 'check'
    union all
    -- 17. Decision 118: a plan bought without an account, not claimed in 30 days.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' bought, not yet claimed for 30 days'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'held'
       and xp.completed_at < now() - interval '30 days'
    union all
    -- 18. Decision 118: an intro offer refund at claim that did not go through.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': the refund for '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' did not go through. Refund it from Bought, not yet claimed'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'refund_pending'
       and xp.updated_at < now() - interval '1 hour'
    union all
    -- 19. Decision 108 (d): a flex class cancelled at the cut-off while it held
    -- first-timers whose fee was settled (103 (m)). Run it anyway brings it back.
    select 'Flex class cancelled at the cut-off with first-timers whose fee was settled: '
           || cname(o.id)
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'cancelled'
       and o.cancellation_cause = 'unmet_minimum'
       and o.cancelled_at > now() - interval '2 days'
       and exists (select 1 from bookings b
                    where b.occurrence_id = o.id and b.status = 'cancelled'
                      and b.payment_source = 'comp'
                      and b.release_reason in ('trial_not_confirmed','studio_released')
                      and (coalesce(b.reservation_credit_covered, false)
                              or coalesce(b.reservation_fee_waived, false)
                              or coalesce(b.reservation_pay_at_studio, false)
                              or exists (select 1 from members m2 where m2.id = b.member_id and m2.reservation_fee_waived_at is not null)
                              or exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee'
                                          and p2.status in ('succeeded','partially_refunded'))))
    union all
    -- 20. Decision 103 (n): the fee was to be paid at the studio and is not recorded.
    select 'Reservation fee to collect at the studio: ' || mname(b.member_id) || ', ' || cname(b.occurrence_id)
      from bookings b
     where b.studio_id = p_studio_id and coalesce(b.reservation_pay_at_studio, false)
       and b.status in ('attended','no_show')
       and not exists (select 1 from payments p where p.booking_id = b.id and p.kind = 'reservation_fee'
                        and p.status in ('succeeded','partially_refunded'))
    union all
    -- 21. Decision 139 (8): booked, no coach, in the next 3 days.
    select to_char(o.starts_at at time zone v_tz, 'FMDay') || ' ' || fmt_clock_s(o.starts_at, o.studio_id) || ' ' || o.name
           || ' has ' || o.booked_count || ' booked and no coach yet.'
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is null
       and coalesce(o.booked_count, 0) > 0
       and o.starts_at > now() and o.starts_at < now() + interval '3 days'
    union all
    -- 22. Decision 123 (e): the database was slow (cron runs that could not start).
    select 'The database was slow ' || c.n || ' times yesterday.'
      from (select coalesce(cron_slow_count_run(now() - interval '1 day'), 0) as n) c
     where c.n > 3
    union all
    -- 23. Decision 134 (p) part 9: a creator read that did not work or did not run.
    select z.x from (select creator_read_alert_run(p_studio_id, now()) as x) z where z.x is not null
  loop
    -- Decision 108 (b): one null line must never wipe the list.
    v_line := coalesce(r.line, 'An item with a missing name');
    v_items := v_items || to_jsonb(v_line);
    v_html  := v_html  || '<li>' || replace(replace(v_line, '&', '&amp;'), '<', '&lt;') || '</li>';
    v_text  := v_text  || '- ' || v_line || E'\n';
  end loop;

  v_n := jsonb_array_length(v_items);
  return jsonb_build_object(
    'n', v_n,
    'all_clear', v_n = 0,
    'items', v_items,
    'items_html', case when v_n = 0 then '<p>All clear.</p>' else '<ul>' || v_html || '</ul>' end,
    'items_text', case when v_n = 0 then 'All clear.' else v_text end,
    'count_label', case when v_n = 0 then 'all clear'
                        else v_n::text || ' item' || case when v_n = 1 then '' else 's' end end);
end $function$;

-- ---- 7. The creator terms gain the sentence (part 8) ----------------------------------
update creator_campaigns
   set rights_text = btrim(coalesce(rights_text, '') || ' We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.'),
       updated_at = now()
 where coalesce(rights_text, '') not like '%rank the round automatically by them.%';

-- ---- 8. "We have your post" for a links-only round ------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_post_in', 'Thank you, we have your post',
'Hi {first_name},

Thank you for your post! That is everything we need from you.

There is nothing else to send. We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.

Winners for {round_month} are chosen on {selection_date}.

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you for your post! That is everything we need from you.</p><p>There is nothing else to send. We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.</p><p>Winners for {round_month} are chosen on {selection_date}.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (p). Once, when a creator first submits their post in a links-only round.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body, v.body_html
  from studios s
 cross join (values
  ('creator_post_in', 'Thank you, we have your post',
'Hi {first_name},

Thank you for your post! We have it, and we loved seeing you at the reformer.

That is everything we need from you. We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.

Winners for {round_month} are chosen on {selection_date}.

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Thank you for your post! We have it, and we loved seeing you at the reformer.</p>
<p>That is everything we need from you. We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.</p>
<p>Winners for {round_month} are chosen on {selection_date}.</p>
<p><a href="{creator_url}">Open my creator page</a></p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
 ) v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 9. The clock: the existing every-2-minutes group, so no new start --------------------
do $$ begin
  perform cron.schedule('studiior-every-2-min', '1-59/2 * * * *',
    'select run_cron_group(array[''sweep_unpaid_dropins'',''reconcile_dashboard_narratives'',''auto_renew_reconcile_run'',''sweep_creator_reads''])');
end $$;

-- ---- 10. Grants, by OID ------------------------------------------------------------------
do $$
declare f record; n int := 0; v_anon int;
begin
  for f in select oid::regprocedure as sig, proname from pg_proc
            where pronamespace = 'public'::regnamespace
              and proname in ('creator_post_key', 'creator_points', 'creator_link_unreadable_run', 'creator_round_lock_run',
                              'creator_reel_score_run', 'creator_round_ranking_run', 'creator_suggest_open_run',
                              'creator_read_items_run', 'creator_read_due_run', 'creator_read_post_run', 'creator_read_finish_run',
                              'creator_read_begin_run', 'creator_read_apply_run', 'sweep_creator_reads', 'creator_read_next_run',
                              'creator_read_alert_run', 'creator_read_now', 'creator_numbers_enter', 'creator_confirm_winners')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('creator_read_now', 'creator_numbers_enter', 'creator_confirm_winners') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 19 then raise exception 'Decision 134 (p) grants: expected 19 functions, matched %', n; end if;
  select count(*) into v_anon from pg_proc q
   where q.pronamespace = 'public'::regnamespace and has_function_privilege('anon', q.oid, 'execute');
  if v_anon <> 16 then raise exception 'Decision 134 (p): the anon surface must stay sixteen, found %', v_anon; end if;
  if not ('creator_post_in' = any (push_templates())) then raise exception 'Decision 134 (p): not a push template'; end if;
end $$;
