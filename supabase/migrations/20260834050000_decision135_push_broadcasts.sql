-- creates: push_quiet_shift(text, timestamptz), push_broadcast_link_run(uuid, text, text), push_broadcast_audience_label_run(uuid, jsonb), push_broadcast_audience_run(uuid, jsonb), push_broadcast_preview(uuid, jsonb, timestamptz), push_broadcast_send(uuid, text, text, text, text, jsonb, timestamptz), push_broadcast_cancel(uuid), push_broadcast_history(uuid), push_broadcast_fire_run(uuid), sweep_push_broadcasts(), push_broadcast_tap(uuid), member_set_push_offers(boolean)
-- re-issues: guard_member_self_update(), push_enqueue_run(uuid, uuid, text, uuid, uuid, jsonb, text, timestamptz)
-- =============================================================================
-- Migration 393, Step 37: Decision 135, studio push broadcasts.
--   - push_broadcasts (one row per broadcast, manager read) and
--     push_broadcast_recipients (one row per member: pending, queued or
--     skipped with the reason, and the tap). push_outbox gains broadcast_id.
--   - members.push_marketing_opt_out, the member's "Offers and news" switch,
--     written by member_set_push_offers (own rows, audit row) through the
--     narrow marketing branch of guard_member_self_update (re-issued
--     byte-faithfully from the live definition with that one column added).
--   - push_enqueue_run (re-issued byte-faithfully) accepts the template-less
--     kind 'broadcast' and carries its broadcast_id, title, body and url.
--   - The audience resolver reuses campaign_member_matches; every audience is
--     limited to push on, consent, Offers and news on, not do-not-chase, not a
--     test account, not creator-only, not deleted, not demo. A bounced address
--     matters only for a weekly-campaign audience.
--   - Quiet hours 21:00 to 08:00 studio time move a send to 08:00; at most 3
--     broadcasts a studio day; at most one broadcast per member in 24 hours,
--     measured when each goes out.
--   - sweep_push_broadcasts runs in the one-minute notifications job just
--     before dispatch_push.
--   - No anon change: exactly sixteen, asserted below.
-- =============================================================================

-- =============================================================================
-- 1. Storage
-- =============================================================================
alter table members add column if not exists push_marketing_opt_out boolean not null default false;
comment on column members.push_marketing_opt_out is
  'Decision 135: the member turned off "Offers and news" (studio push broadcasts). Booking pushes are unaffected.';

create table push_broadcasts (
  id               uuid primary key default gen_random_uuid(),
  studio_id        uuid not null references studios(id) on delete cascade,
  title            text not null,
  body             text not null,
  link_kind        text not null default 'home'
                   check (link_kind in ('home', 'book', 'plan', 'buy', 'shop', 'messages', 'custom')),
  link_url         text not null,
  link_plan_id     uuid references membership_plans(id) on delete set null,
  audience         jsonb not null,
  audience_label   text not null,
  send_at          timestamptz not null,
  quiet_shifted    boolean not null default false,
  status           text not null default 'scheduled' check (status in ('scheduled', 'sent', 'cancelled')),
  scheduled_count  integer not null default 0,
  sent_count       integer,
  skipped_count    integer,
  fired_at         timestamptz,
  cancelled_at     timestamptz,
  cancelled_by     uuid,
  created_by       uuid,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  -- The app counts what the member sees (graphemes: 50 and 150). The database
  -- holds a code-point backstop, since one emoji can be several code points.
  constraint push_broadcasts_title_len check (char_length(btrim(title)) between 1 and 200),
  constraint push_broadcasts_body_len  check (char_length(btrim(body))  between 1 and 600)
);
create index push_broadcasts_studio_send on push_broadcasts (studio_id, send_at desc);
create index push_broadcasts_due on push_broadcasts (send_at) where status = 'scheduled';

-- One row per member a broadcast was meant for: 'pending' while scheduled,
-- then 'queued' (an outbox row was written) or 'skipped' with the reason.
create table push_broadcast_recipients (
  broadcast_id  uuid not null references push_broadcasts(id) on delete cascade,
  studio_id     uuid not null references studios(id) on delete cascade,
  member_id     uuid not null references members(id) on delete cascade,
  user_id       uuid,
  outcome       text not null default 'pending' check (outcome in ('pending', 'queued', 'skipped')),
  skip_reason   text,
  tapped_at     timestamptz,
  created_at    timestamptz not null default now(),
  decided_at    timestamptz,
  primary key (broadcast_id, member_id)
);
create index push_broadcast_recipients_member on push_broadcast_recipients (member_id, decided_at)
  where outcome = 'queued';

alter table push_outbox add column if not exists broadcast_id uuid references push_broadcasts(id) on delete set null;
create index if not exists push_outbox_broadcast on push_outbox (broadcast_id) where broadcast_id is not null;

alter table push_broadcasts enable row level security;
alter table push_broadcast_recipients enable row level security;
create policy push_broadcasts_manager_read on push_broadcasts
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
create policy push_broadcast_recipients_manager_read on push_broadcast_recipients
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
revoke all on push_broadcasts, push_broadcast_recipients from public, anon, authenticated;
grant select on push_broadcasts, push_broadcast_recipients to authenticated;
grant all on push_broadcasts, push_broadcast_recipients to service_role;

-- =============================================================================
-- 2. Re-issued: the member self-update guard (the push switch joins the narrow
--    marketing branch) and push_enqueue_run (the template-less 'broadcast').
-- =============================================================================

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
  -- Decision 135: the Offers and news push switch rides the same narrow branch.
  marketing_cols constant text[] := array['marketing_opt_in', 'marketing_unsubscribed_at',
                                          'push_marketing_opt_out', 'updated_at'];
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

CREATE OR REPLACE FUNCTION public.push_enqueue_run(p_studio_id uuid, p_notification_id uuid, p_template text, p_member_id uuid, p_user_id uuid, p_payload jsonb, p_dedupe text, p_scheduled_for timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_user uuid;
begin
  -- Decision 135: 'broadcast' is template-less (no email, no notification row).
  if p_template is null or not (p_template = any (push_templates()) or p_template = 'broadcast') then
    return;
  end if;
  v_user := p_user_id;
  if v_user is null and p_member_id is not null then
    select m.user_id into v_user from members m
     where m.id = p_member_id and m.deleted_at is null;
  end if;
  if v_user is null then
    return;
  end if;
  if not exists (select 1 from device_tokens t
                  where t.user_id = v_user and t.studio_id = p_studio_id
                    and t.revoked_at is null) then
    return;
  end if;
  insert into push_outbox (studio_id, user_id, notification_id, template_key,
                           payload, dedupe_key, scheduled_for, broadcast_id)
  values (p_studio_id, v_user, p_notification_id, p_template,
          jsonb_strip_nulls(jsonb_build_object(
            'manage_link',   p_payload ->> 'manage_link',
            'book_url',      p_payload ->> 'book_url',
            'reply_url',     p_payload ->> 'reply_url',
            'occurrence_id', p_payload ->> 'occurrence_id',
            'plan_name',     p_payload ->> 'plan_name',
            -- Decision 134 (a): a template may give its push its own sentence.
            'push_body',     p_payload ->> 'push_body',
            -- Decision 135: a broadcast carries its own title, message and link.
            'broadcast_id',  p_payload ->> 'broadcast_id',
            'title',         p_payload ->> 'title',
            'body',          p_payload ->> 'body',
            'url',           p_payload ->> 'url')),
          coalesce(p_dedupe, 'push:' || coalesce(p_notification_id::text, gen_random_uuid()::text)) || ':push',
          coalesce(p_scheduled_for, now()),
          case when p_template = 'broadcast' then (p_payload ->> 'broadcast_id')::uuid end)
  on conflict (dedupe_key) do nothing;
exception when others then
  raise warning 'push_enqueue_run: % (template %)', sqlerrm, p_template;
end $function$;

-- =============================================================================
-- 3. Quiet hours, the link, the audience
-- =============================================================================

-- 21:00 to 08:00 studio time moves to 08:00.
create or replace function push_quiet_shift(p_tz text, p_at timestamptz)
returns timestamptz
language plpgsql stable
set search_path = public
as $$
declare v_local timestamp; v_h int;
begin
  v_local := p_at at time zone coalesce(nullif(p_tz, ''), 'UTC');
  v_h := extract(hour from v_local)::int;
  if v_h >= 21 then
    return ((v_local::date + 1) + time '08:00') at time zone coalesce(nullif(p_tz, ''), 'UTC');
  elsif v_h < 8 then
    return (v_local::date + time '08:00') at time zone coalesce(nullif(p_tz, ''), 'UTC');
  end if;
  return p_at;
end $$;

-- The link a tap opens, always a page of this studio's member app.
create or replace function push_broadcast_link_run(p_studio_id uuid, p_kind text, p_value text)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare v_origin text; v_kind text := coalesce(nullif(p_kind, ''), 'home'); v_plan uuid; v_u text;
begin
  v_origin := member_portal_url(p_studio_id, '');
  if v_kind = 'home' then return jsonb_build_object('url', v_origin || '/');
  elsif v_kind = 'book' then return jsonb_build_object('url', v_origin || '/book');
  elsif v_kind = 'plan' then return jsonb_build_object('url', v_origin || '/account/plan');
  elsif v_kind = 'shop' then return jsonb_build_object('url', v_origin || '/shop');
  elsif v_kind = 'messages' then return jsonb_build_object('url', v_origin || '/messages');
  elsif v_kind = 'buy' then
    begin v_plan := p_value::uuid; exception when others then v_plan := null; end;
    if v_plan is null or not exists (
         select 1 from membership_plans mp
          where mp.id = v_plan and mp.studio_id = p_studio_id
            and mp.status = 'active' and mp.visibility = 'public') then
      raise exception 'Pick a plan that is on sale.' using errcode = 'PT400';
    end if;
    return jsonb_build_object('url', v_origin || '/buy/' || v_plan::text, 'plan_id', v_plan);
  elsif v_kind = 'custom' then
    v_u := btrim(coalesce(p_value, ''));
    -- https on exactly this studio's member host, nothing else.
    if v_u = v_origin or v_u like v_origin || '/%' or v_u like v_origin || '?%' or v_u like v_origin || '#%' then
      if v_u ~ '\s' then
        raise exception 'Links must open a page of your member app.' using errcode = 'PT400';
      end if;
      return jsonb_build_object('url', v_u);
    end if;
    raise exception 'Links must open a page of your member app.' using errcode = 'PT400';
  end if;
  raise exception 'Links must open a page of your member app.' using errcode = 'PT400';
end $$;

-- The audience's name, and a refusal for one that does not exist here.
create or replace function push_broadcast_audience_label_run(p_studio_id uuid, p_audience jsonb)
returns text
language plpgsql stable security definer
set search_path = public
as $$
declare v_kind text := coalesce(p_audience ->> 'kind', ''); v_name text; v_id uuid;
begin
  if v_kind = 'everyone' then return 'Everyone with push on';
  elsif v_kind = 'active' then return 'Active members';
  elsif v_kind = 'no_plan' then return 'Members with no plan';
  elsif v_kind = 'free_no_plan' then return 'Free class done, no plan';
  elsif v_kind = 'instructors' then return 'Instructors';
  elsif v_kind in ('campaign', 'plan') then
    begin v_id := (p_audience ->> 'id')::uuid; exception when others then v_id := null; end;
    if v_kind = 'campaign' then
      select a.name into v_name from campaign_audiences a where a.id = v_id and a.studio_id = p_studio_id;
      if v_name is not null then return v_name; end if;
    else
      select mp.name into v_name from membership_plans mp where mp.id = v_id and mp.studio_id = p_studio_id;
      if v_name is not null then return 'Holders of ' || v_name; end if;
    end if;
  end if;
  raise exception 'Pick who should receive it.' using errcode = 'PT400';
end $$;

-- Who a broadcast reaches right now. Every audience is limited to members
-- with push on here, marketing consent, Offers and news on, not do-not-chase,
-- not a test account, not creator-only, not deleted, not demo.
create or replace function push_broadcast_audience_run(p_studio_id uuid, p_audience jsonb)
returns table (member_id uuid, user_id uuid)
language plpgsql stable security definer
set search_path = public
as $$
declare v_kind text := coalesce(p_audience ->> 'kind', ''); v_id uuid; v_cond jsonb;
begin
  if v_kind in ('campaign', 'plan') then
    begin v_id := (p_audience ->> 'id')::uuid; exception when others then v_id := null; end;
  end if;
  if v_kind = 'campaign' then
    select a.conditions into v_cond from campaign_audiences a where a.id = v_id and a.studio_id = p_studio_id;
    if not found then return; end if;
  end if;
  return query
  select m.id, m.user_id
    from members m
   where m.studio_id = p_studio_id
     and m.deleted_at is null
     and not coalesce(m.is_demo, false)
     and m.user_id is not null
     and exists (select 1 from device_tokens t
                  where t.user_id = m.user_id and t.studio_id = p_studio_id and t.revoked_at is null)
     and coalesce(m.marketing_opt_in, false) and m.marketing_unsubscribed_at is null
     and not coalesce(m.push_marketing_opt_out, false)
     and not coalesce(m.do_not_chase, false)
     and not coalesce(m.is_test_account, false)
     and not coalesce(member_is_creator_only(m.id), false)
     and case v_kind
           when 'everyone' then true
           when 'active' then campaign_member_matches('{"has_plan": true}'::jsonb, m.id)
           when 'no_plan' then campaign_member_matches('{"has_plan": false}'::jsonb, m.id)
           when 'free_no_plan' then campaign_member_matches('{"free_done": true, "has_plan": false}'::jsonb, m.id)
           when 'campaign' then campaign_member_matches(v_cond, m.id)
                and not exists (select 1 from notifications n where n.member_id = m.id and n.bounced_at is not null)
           when 'plan' then exists (select 1 from memberships ms
                                     where ms.member_id = m.id and ms.plan_id = v_id
                                       and ms.status in ('active', 'trialing', 'past_due'))
           when 'instructors' then exists (select 1 from instructors i
                                             join studio_staff ss on ss.id = i.staff_id
                                            where i.studio_id = p_studio_id and ss.user_id = m.user_id
                                              and coalesce(i.status, 'active') = 'active'
                                              and ss.removed_at is null)
           else false
         end;
end $$;

-- =============================================================================
-- 4. The manager's calls: preview, send, cancel, history
-- =============================================================================

create or replace function push_broadcast_preview(p_studio_id uuid, p_audience jsonb, p_send_at timestamptz default null)
returns jsonb
language plpgsql stable security definer
set search_path = public
as $$
declare v_tz text; v_at timestamptz; v_n int; v_day int; v_label text;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only an owner or manager can send a push' using errcode = 'PT403';
  end if;
  v_label := push_broadcast_audience_label_run(p_studio_id, p_audience);
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  v_at := push_quiet_shift(v_tz, greatest(coalesce(p_send_at, now()), now()));
  select count(*)::int into v_n from push_broadcast_audience_run(p_studio_id, p_audience);
  select count(*)::int into v_day from push_broadcasts b
   where b.studio_id = p_studio_id and b.status <> 'cancelled'
     and (b.send_at at time zone coalesce(v_tz, 'UTC'))::date = (v_at at time zone coalesce(v_tz, 'UTC'))::date;
  return jsonb_build_object('count', v_n, 'label', v_label, 'send_at', v_at,
                            'origin', member_portal_url(p_studio_id, ''),
                            'quiet', v_at > greatest(coalesce(p_send_at, now()), now()) + interval '1 second',
                            'day_used', v_day, 'day_full', v_day >= 3);
end $$;

-- Writes the broadcast; a time in the past or now fires at once (after the
-- quiet-hours shift), a later time waits for the sweep.
create or replace function push_broadcast_send(p_studio_id uuid, p_title text, p_body text,
  p_link_kind text, p_link_value text, p_audience jsonb, p_send_at timestamptz default null)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare v_tz text; v_at timestamptz; v_req timestamptz; v_link jsonb; v_label text;
        v_day int; v_id uuid; v_n int; v_fired jsonb;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only an owner or manager can send a push' using errcode = 'PT403';
  end if;
  if char_length(btrim(coalesce(p_title, ''))) = 0 then
    raise exception 'Add a title.' using errcode = 'PT400';
  end if;
  if char_length(btrim(coalesce(p_body, ''))) = 0 then
    raise exception 'Add a message.' using errcode = 'PT400';
  end if;
  if char_length(btrim(p_title)) > 200 or char_length(btrim(p_body)) > 600 then
    raise exception 'That is too long for a push.' using errcode = 'PT400';
  end if;
  if p_send_at is not null and p_send_at < now() - interval '2 minutes' then
    raise exception 'Pick a time that has not passed.' using errcode = 'PT400';
  end if;
  v_link := push_broadcast_link_run(p_studio_id, p_link_kind, p_link_value);
  v_label := push_broadcast_audience_label_run(p_studio_id, p_audience);

  -- One at a time per studio, so the daily limit holds under two clicks.
  select s.timezone into v_tz from studios s where s.id = p_studio_id for update;
  v_req := greatest(coalesce(p_send_at, now()), now());
  v_at := push_quiet_shift(v_tz, v_req);
  select count(*)::int into v_day from push_broadcasts b
   where b.studio_id = p_studio_id and b.status <> 'cancelled'
     and (b.send_at at time zone coalesce(v_tz, 'UTC'))::date = (v_at at time zone coalesce(v_tz, 'UTC'))::date;
  if v_day >= 3 then
    raise exception 'You can send 3 pushes a day. Pick another day.' using errcode = 'PT409';
  end if;

  insert into push_broadcasts (studio_id, title, body, link_kind, link_url, link_plan_id,
                               audience, audience_label, send_at, quiet_shifted, created_by)
  values (p_studio_id, btrim(p_title), btrim(p_body), coalesce(nullif(p_link_kind, ''), 'home'),
          v_link ->> 'url', (v_link ->> 'plan_id')::uuid,
          p_audience, v_label, v_at, v_at > v_req + interval '1 second', auth.uid())
  returning id into v_id;

  insert into push_broadcast_recipients (broadcast_id, studio_id, member_id, user_id)
  select v_id, p_studio_id, a.member_id, a.user_id from push_broadcast_audience_run(p_studio_id, p_audience) a;
  get diagnostics v_n = row_count;
  update push_broadcasts set scheduled_count = v_n where id = v_id;

  if v_at <= now() then
    v_fired := push_broadcast_fire_run(v_id);
  else
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (p_studio_id, auth.uid(), 'push_broadcast.scheduled', 'push_broadcasts', v_id,
            jsonb_build_object('title', btrim(p_title), 'audience', v_label, 'count', v_n,
                               'send_at', v_at, 'quiet_shifted', v_at > v_req + interval '1 second'));
  end if;

  return jsonb_build_object('id', v_id, 'send_at', v_at, 'count', v_n,
                            'quiet', v_at > v_req + interval '1 second',
                            'status', case when v_fired is null then 'scheduled' else 'sent' end,
                            'sent', coalesce((v_fired ->> 'sent')::int, 0),
                            'skipped', coalesce((v_fired ->> 'skipped')::int, 0));
end $$;

create or replace function push_broadcast_cancel(p_broadcast_id uuid)
returns void
language plpgsql security definer
set search_path = public
as $$
declare b push_broadcasts%rowtype;
begin
  select * into b from push_broadcasts where id = p_broadcast_id for update;
  if not found or not coalesce(is_manager_up(b.studio_id), false) then
    raise exception 'only an owner or manager can cancel a push' using errcode = 'PT403';
  end if;
  if b.status = 'cancelled' then return; end if;
  if b.status <> 'scheduled' or b.send_at <= now() then
    raise exception 'This push has already gone.' using errcode = 'PT409';
  end if;
  update push_broadcasts set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid(),
         updated_at = now() where id = b.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (b.studio_id, auth.uid(), 'push_broadcast.cancelled', 'push_broadcasts', b.id,
          jsonb_build_object('title', b.title, 'audience', b.audience_label,
                             'count', b.scheduled_count, 'send_at', b.send_at));
end $$;

create or replace function push_broadcast_history(p_studio_id uuid)
returns table (id uuid, title text, body text, link_kind text, link_url text, link_plan_id uuid,
               audience jsonb, audience_label text, send_at timestamptz, quiet_shifted boolean,
               status text, scheduled_count integer, sent integer, delivered integer, failed integer,
               tapped integer, skipped integer, created_at timestamptz)
language plpgsql stable security definer
set search_path = public
as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only an owner or manager can see pushes' using errcode = 'PT403';
  end if;
  return query
  select b.id, b.title, b.body, b.link_kind, b.link_url, b.link_plan_id, b.audience, b.audience_label,
         b.send_at, b.quiet_shifted,
         case when b.status = 'sent' and (
                exists (select 1 from push_outbox o where o.broadcast_id = b.id and o.status = 'scheduled')
                or exists (select 1 from push_outbox o join push_deliveries d on d.outbox_id = o.id
                            where o.broadcast_id = b.id and d.status = 'sending'))
              then 'sending' else b.status end,
         b.scheduled_count,
         (select count(*)::int from push_broadcast_recipients r where r.broadcast_id = b.id and r.outcome = 'queued'),
         (select count(*)::int from push_outbox o join push_deliveries d on d.outbox_id = o.id
           where o.broadcast_id = b.id and d.status = 'sent'),
         (select count(*)::int from push_outbox o join push_deliveries d on d.outbox_id = o.id
           where o.broadcast_id = b.id and d.status = 'failed'),
         (select count(*)::int from push_broadcast_recipients r where r.broadcast_id = b.id and r.tapped_at is not null),
         (select count(*)::int from push_broadcast_recipients r where r.broadcast_id = b.id and r.outcome = 'skipped'),
         b.created_at
    from push_broadcasts b
   where b.studio_id = p_studio_id
   order by b.send_at desc, b.created_at desc
   limit 200;
end $$;

-- =============================================================================
-- 5. Going out: the fire, the sweep, the tap
-- =============================================================================

-- Re-resolves the audience at the moment it goes: a member who no longer
-- qualifies is skipped, one who qualifies now is added, and anyone a broadcast
-- already reached in the last 24 hours is skipped. Booking pushes never count.
create or replace function push_broadcast_fire_run(p_broadcast_id uuid)
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare b push_broadcasts%rowtype; r record; v_sent int := 0; v_skipped int := 0;
begin
  select * into b from push_broadcasts where id = p_broadcast_id and status = 'scheduled' for update skip locked;
  if not found then return null; end if;

  create temp table if not exists _pb_now (member_id uuid primary key, user_id uuid) on commit drop;
  delete from _pb_now;
  insert into _pb_now select a.member_id, a.user_id from push_broadcast_audience_run(b.studio_id, b.audience) a
  on conflict do nothing;

  update push_broadcast_recipients pr set outcome = 'skipped', skip_reason = 'no longer qualifies', decided_at = now()
   where pr.broadcast_id = b.id and pr.outcome = 'pending'
     and not exists (select 1 from _pb_now n where n.member_id = pr.member_id);
  insert into push_broadcast_recipients (broadcast_id, studio_id, member_id, user_id)
  select b.id, b.studio_id, n.member_id, n.user_id from _pb_now n
  on conflict (broadcast_id, member_id) do nothing;

  for r in select pr.member_id, coalesce(n.user_id, pr.user_id) as user_id
             from push_broadcast_recipients pr join _pb_now n on n.member_id = pr.member_id
            where pr.broadcast_id = b.id and pr.outcome = 'pending'
  loop
    if exists (select 1 from push_broadcast_recipients o
                where o.member_id = r.member_id and o.outcome = 'queued' and o.broadcast_id <> b.id
                  and o.decided_at > now() - interval '24 hours') then
      update push_broadcast_recipients set outcome = 'skipped', skip_reason = 'had a push in the last 24 hours',
             decided_at = now() where broadcast_id = b.id and member_id = r.member_id;
      continue;
    end if;
    update push_broadcast_recipients set outcome = 'queued', user_id = r.user_id, decided_at = now()
     where broadcast_id = b.id and member_id = r.member_id;
    perform push_enqueue_run(b.studio_id, null, 'broadcast', r.member_id, r.user_id,
      jsonb_build_object('broadcast_id', b.id, 'title', b.title, 'body', b.body, 'url', b.link_url),
      'broadcast:' || b.id::text || ':' || r.member_id::text, now());
  end loop;

  select count(*) filter (where outcome = 'queued')::int, count(*) filter (where outcome = 'skipped')::int
    into v_sent, v_skipped from push_broadcast_recipients where broadcast_id = b.id;
  update push_broadcasts set status = 'sent', fired_at = now(), sent_count = v_sent, skipped_count = v_skipped,
         updated_at = now() where id = b.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (b.studio_id, b.created_by, 'push_broadcast.sent', 'push_broadcasts', b.id,
          jsonb_build_object('title', b.title, 'audience', b.audience_label, 'count', v_sent,
                             'skipped', v_skipped, 'sent_at', now()));
  return jsonb_build_object('sent', v_sent, 'skipped', v_skipped);
end $$;

-- The one-minute notifications job runs this ahead of dispatch_push.
create or replace function sweep_push_broadcasts()
returns jsonb
language plpgsql security definer
set search_path = public
as $$
declare b record; n int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for b in select id from push_broadcasts where status = 'scheduled' and send_at <= now()
            order by send_at limit 50 loop
    begin
      if push_broadcast_fire_run(b.id) is not null then n := n + 1; end if;
    exception when others then
      raise warning 'sweep_push_broadcasts: % (%)', b.id, sqlerrm;
    end;
  end loop;
  return jsonb_build_object('fired', n);
end $$;

-- A tap that opened the app: recorded once, for the caller's own row only.
create or replace function push_broadcast_tap(p_broadcast_id uuid)
returns void
language plpgsql security definer
set search_path = public
as $$
begin
  if auth.uid() is null then return; end if;
  update push_broadcast_recipients pr set tapped_at = now()
   where pr.broadcast_id = p_broadcast_id and pr.outcome = 'queued' and pr.tapped_at is null
     and exists (select 1 from members m where m.id = pr.member_id and m.user_id = auth.uid());
end $$;

-- =============================================================================
-- 6. The member's "Offers and news" switch
-- =============================================================================
create or replace function member_set_push_offers(p_on boolean)
returns void
language plpgsql security definer
set search_path = public
as $$
declare r record;
begin
  if auth.uid() is null then
    raise exception 'sign in first' using errcode = 'PT403';
  end if;
  perform set_config('studiior.marketing_consent', '1', true);
  for r in update members set push_marketing_opt_out = not coalesce(p_on, false), updated_at = now()
            where user_id = auth.uid() and deleted_at is null
              and push_marketing_opt_out is distinct from (not coalesce(p_on, false))
           returning id, studio_id loop
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (r.studio_id, auth.uid(),
            case when coalesce(p_on, false) then 'member.push_offers_on' else 'member.push_offers_off' end,
            'members', r.id, jsonb_build_object('push_marketing_opt_out', not coalesce(p_on, false)));
  end loop;
  perform set_config('studiior.marketing_consent', '', true);
end $$;

-- =============================================================================
-- 7. The notifications job: the sweep runs just before dispatch_push
-- =============================================================================
do $$
declare j record;
begin
  for j in select jobid from cron.job where jobname = 'studiior-notifications' loop
    perform cron.alter_job(j.jobid, command :=
      'select run_cron_group(array[''send_due_notifications'',''reconcile_notification_sends'',''sweep_inbound_replies'',''sweep_resend_webhooks'',''sweep_push_broadcasts'',''dispatch_push'',''reconcile_push_sends'',''sweep_late_flex'',''sweep_creator_reminders''])');
  end loop;
end $$;

-- =============================================================================
-- 8. Grants, by OID, and the asserts
-- =============================================================================
do $$
declare r record; n int := 0; m int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('push_quiet_shift', 'push_broadcast_link_run', 'push_broadcast_audience_label_run',
                                'push_broadcast_audience_run', 'push_broadcast_preview', 'push_broadcast_send',
                                'push_broadcast_cancel', 'push_broadcast_history', 'push_broadcast_fire_run',
                                'sweep_push_broadcasts', 'push_broadcast_tap', 'member_set_push_offers',
                                'push_enqueue_run') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
    if r.proname in ('push_broadcast_preview', 'push_broadcast_send', 'push_broadcast_cancel',
                     'push_broadcast_history', 'push_broadcast_tap', 'member_set_push_offers') then
      execute format('grant execute on function %s to authenticated', r.sig);
      m := m + 1;
    end if;
  end loop;
  if n <> 13 then raise exception 'expected 13 functions to revoke, matched %', n; end if;
  if m <> 6 then raise exception 'expected 6 client grants, matched %', m; end if;
end $$;

do $$
declare v_anon int;
begin
  select count(*) into v_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected exactly sixteen', v_anon; end if;
  if has_function_privilege('authenticated', 'push_broadcast_fire_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'push_broadcast_audience_run(uuid,jsonb)', 'execute')
     or has_function_privilege('authenticated', 'sweep_push_broadcasts()', 'execute')
     or has_function_privilege('authenticated', 'push_enqueue_run(uuid,uuid,text,uuid,uuid,jsonb,text,timestamptz)', 'execute') then
    raise exception 'an internal function is callable by authenticated';
  end if;
end $$;
