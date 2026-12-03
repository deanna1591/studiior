-- creates: push_templates(), push_enqueue_run(uuid, uuid, text, uuid, uuid, jsonb, text, timestamptz), register_device_token(uuid, text, text, text), revoke_device_token(text), my_push_state(text), set_push_dispatch_key(uuid, text), push_dispatch_key(uuid), push_sign(text, bigint, text), push_status(uuid), push_test_send(uuid), dispatch_push(), reconcile_push_sends()
-- re-issues: queue_notification(uuid, uuid, text, jsonb, text, timestamptz), queue_shift_notice(uuid, uuid, text, jsonb, text), delete_member_run(uuid, boolean, uuid)
-- =============================================================================
-- Decision 128 (Step 20b): push notifications for the native app.
--
-- Push is a second delivery channel beside email for templates the queue
-- already sends. The outbox row is written inside queue_notification and
-- queue_shift_notice, right after the email row and only when it was written,
-- so every preference and studio switch that stops an email stops its push.
--
-- dispatch_push (cron, every minute) signs each batch with the studio's
-- dispatch key (HMAC-SHA256, key in Vault, set by the owner's Connect) and
-- posts it with pg_net to the Vercel route, which sends to APNs / FCM and
-- answers with one result per device. reconcile_push_sends writes the delivery
-- rows from that answer and revokes dead tokens. The route never writes to the
-- database. Anon surface unchanged: exactly sixteen.
-- =============================================================================

-- =============================================================================
-- 1. Tables
-- =============================================================================

-- One row per app install (token) that may receive pushes. Written only by
-- register_device_token / revoke_device_token; a signed-in user may read only
-- their own rows. A token is unique: signing in as somebody else on the same
-- phone moves it to them.
create table device_tokens (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users on delete cascade,
  studio_id     uuid not null references studios on delete cascade,
  platform      text not null check (platform in ('ios', 'android')),
  token         text not null unique check (length(token) between 8 and 4096),
  app_version   text check (app_version is null or length(app_version) <= 32),
  last_seen_at  timestamptz not null default now(),
  created_at    timestamptz not null default now(),
  revoked_at    timestamptz
);
create index device_tokens_live on device_tokens (user_id, studio_id) where revoked_at is null;
alter table device_tokens enable row level security;
create policy device_tokens_self_read on device_tokens
  for select using (user_id = auth.uid());
revoke all on device_tokens from public, anon, authenticated;
grant select on device_tokens to authenticated;
grant all on device_tokens to service_role;

-- One row per event per recipient user, written beside the email row by
-- queue_notification / queue_shift_notice (push_enqueue_run). No client access.
create table push_outbox (
  id              uuid primary key default gen_random_uuid(),
  studio_id       uuid not null references studios on delete cascade,
  user_id         uuid not null references auth.users on delete cascade,
  notification_id uuid references notifications on delete set null,
  template_key    text not null,
  payload         jsonb not null default '{}',
  dedupe_key      text not null unique,
  scheduled_for   timestamptz not null default now(),
  status          text not null default 'scheduled'
                  check (status in ('scheduled', 'done', 'skipped')),
  skip_reason     text,
  created_at      timestamptz not null default now(),
  done_at         timestamptz
);
create index push_outbox_due on push_outbox (scheduled_for) where status = 'scheduled';
alter table push_outbox enable row level security;
revoke all on push_outbox from public, anon, authenticated;
grant all on push_outbox to service_role;

-- One row per outbox row per device: one event reaches one device at most once.
create table push_deliveries (
  id              uuid primary key default gen_random_uuid(),
  studio_id       uuid not null references studios on delete cascade,
  outbox_id       uuid not null references push_outbox on delete cascade,
  device_token_id uuid not null references device_tokens on delete cascade,
  collapse_key    text not null,
  status          text not null check (status in ('sending', 'sent', 'failed', 'coalesced')),
  reason          text,
  net_request_id  bigint,
  created_at      timestamptz not null default now(),
  finished_at     timestamptz,
  unique (outbox_id, device_token_id)
);
create index push_deliveries_inflight on push_deliveries (net_request_id) where status = 'sending';
create index push_deliveries_recent on push_deliveries (device_token_id, collapse_key, created_at);
create index push_deliveries_studio on push_deliveries (studio_id, created_at desc);
alter table push_deliveries enable row level security;
revoke all on push_deliveries from public, anon, authenticated;
grant all on push_deliveries to service_role;

-- Where dispatch posts. A row, not a constant, so a test stack points it at a
-- dead local port and never reaches production.
insert into notification_config (key, value, note) values
  ('push_dispatch_url', 'https://app.studiior.com/api/push/dispatch',
   'Decision 128: the Vercel route that sends pushes. dispatch_push posts signed batches here.')
on conflict (key) do nothing;

-- =============================================================================
-- 2. Which templates push (Decision 128 part 1), and the enqueue twin
-- =============================================================================

create function push_templates()
returns text[] language sql immutable set search_path = public as $$
  select array[
    'booking_confirmed', 'flex_booking_pending',
    'flex_booking_confirmed', 'free_booking_confirmed',
    'class_cancelled', 'flex_booking_not_confirmed',
    'waitlist_offer', 'class_reminder',
    'credit_expiry', 'membership_expiring',
    'plan_purchased', 'product_order_paid',
    'message_to_studio', 'website_message_to_studio']
$$;

-- Called by queue_notification / queue_shift_notice right after the email row
-- was written (never when it was not). Writes the outbox row only for a push
-- template and only for a user who has a live device in this studio. Never
-- raises: a push problem must not stop the email or the booking behind it.
create function push_enqueue_run(
  p_studio_id uuid, p_notification_id uuid, p_template text,
  p_member_id uuid, p_user_id uuid, p_payload jsonb, p_dedupe text,
  p_scheduled_for timestamptz)
returns void
language plpgsql security definer set search_path = public as $$
declare v_user uuid;
begin
  if p_template is null or not (p_template = any (push_templates())) then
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
                           payload, dedupe_key, scheduled_for)
  values (p_studio_id, v_user, p_notification_id, p_template,
          jsonb_strip_nulls(jsonb_build_object(
            'manage_link',   p_payload ->> 'manage_link',
            'book_url',      p_payload ->> 'book_url',
            'reply_url',     p_payload ->> 'reply_url',
            'occurrence_id', p_payload ->> 'occurrence_id',
            'plan_name',     p_payload ->> 'plan_name')),
          coalesce(p_dedupe, 'push:' || coalesce(p_notification_id::text, gen_random_uuid()::text)) || ':push',
          coalesce(p_scheduled_for, now()))
  on conflict (dedupe_key) do nothing;
exception when others then
  raise warning 'push_enqueue_run: % (template %)', sqlerrm, p_template;
end $$;

-- =============================================================================
-- 3. Device tokens: register and revoke (authenticated only)
-- =============================================================================

create function register_device_token(
  p_studio_id uuid, p_platform text, p_token text, p_app_version text)
returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'You are not signed in.' using errcode = 'PT401';
  end if;
  if p_platform is null or p_platform not in ('ios', 'android') then
    raise exception 'Unknown platform.' using errcode = 'PT400';
  end if;
  if p_token is null or length(p_token) not between 8 and 4096 then
    raise exception 'That is not a device token.' using errcode = 'PT400';
  end if;
  -- The caller must belong to this studio: a member row or a staff row.
  if not exists (select 1 from members m
                  where m.user_id = v_uid and m.studio_id = p_studio_id
                    and m.deleted_at is null)
     and not exists (select 1 from studio_staff ss
                      where ss.user_id = v_uid and ss.studio_id = p_studio_id
                        and ss.status = 'active') then
    raise exception 'You are not part of this studio.' using errcode = 'PT403';
  end if;

  insert into device_tokens (user_id, studio_id, platform, token, app_version, last_seen_at, revoked_at)
  values (v_uid, p_studio_id, p_platform, p_token, left(p_app_version, 32), now(), null)
  on conflict (token) do update
     set user_id = excluded.user_id, studio_id = excluded.studio_id,
         platform = excluded.platform, app_version = excluded.app_version,
         last_seen_at = now(), revoked_at = null;
end $$;

-- Revokes the caller's own token only. Somebody else's token is left alone and
-- the answer is 0, so the call cannot be used to find out whose a token is.
create function revoke_device_token(p_token text)
returns int
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); n int;
begin
  if v_uid is null then
    raise exception 'You are not signed in.' using errcode = 'PT401';
  end if;
  update device_tokens set revoked_at = now()
   where token = p_token and user_id = v_uid and revoked_at is null;
  get diagnostics n = row_count;
  return n;
end $$;

-- What the app needs to decide whether to ask: the studio id and how many
-- bookings the signed-in person has ever made there.
create function my_push_state(p_slug text)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_studio uuid; v_bookings int;
begin
  if v_uid is null then
    raise exception 'You are not signed in.' using errcode = 'PT401';
  end if;
  select s.id into v_studio from studios s where s.slug = p_slug and s.status = 'active';
  if v_studio is null then
    raise exception 'No such studio.' using errcode = 'PT404';
  end if;
  select count(*) into v_bookings
    from bookings b join members m on m.id = b.member_id
   where m.user_id = v_uid and m.studio_id = v_studio
     and b.status in ('booked', 'attended', 'no_show', 'late_cancelled');
  return jsonb_build_object('studio_id', v_studio, 'bookings', v_bookings);
end $$;

-- =============================================================================
-- 4. The dispatch key, the panel and the test push (owner / manager)
-- =============================================================================

-- Stores the studio's dispatch key (derived in the Vercel runtime from
-- INTEGRATIONS_ENCRYPTION_KEY) in Vault. Owner only. Never returned anywhere.
create function set_push_dispatch_key(p_studio_id uuid, p_key_hex text)
returns void
language plpgsql security definer set search_path = public as $$
declare v_name text := 'push_dispatch:' || p_studio_id::text; v_id uuid;
begin
  if not coalesce(is_owner(p_studio_id), false) then
    raise exception 'Only the studio owner can connect push notifications.' using errcode = 'PT403';
  end if;
  if p_key_hex is null or p_key_hex !~ '^[0-9a-f]{64}$' then
    raise exception 'That is not a dispatch key.' using errcode = 'PT400';
  end if;
  select id into v_id from vault.secrets where name = v_name;
  if v_id is null then
    perform vault.create_secret(p_key_hex, v_name, 'Decision 128 push dispatch key');
  else
    perform vault.update_secret(v_id, p_key_hex, v_name, 'Decision 128 push dispatch key');
  end if;
end $$;

-- Internal: the key, for signing. No client role may call it.
create function push_dispatch_key(p_studio_id uuid)
returns text
language plpgsql stable security definer set search_path = public as $$
declare v text;
begin
  begin
    select decrypted_secret into v from vault.decrypted_secrets
     where name = 'push_dispatch:' || p_studio_id::text limit 1;
  exception when others then
    v := null;
  end;
  return nullif(v, '');
end $$;

-- Internal: HMAC-SHA256 of "<timestamp>.<body>" under the hex key, as hex.
-- The route computes the same over the raw request body.
create function push_sign(p_key_hex text, p_ts bigint, p_body text)
returns text
language sql immutable set search_path = public, extensions as $$
  select encode(hmac(convert_to(p_ts::text || '.' || p_body, 'UTF8'),
                     decode(p_key_hex, 'hex'), 'sha256'), 'hex')
$$;

create function push_status(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'Only owners and managers can see this.' using errcode = 'PT403';
  end if;
  return jsonb_build_object(
    'connected', push_dispatch_key(p_studio_id) is not null,
    'devices', (select count(*) from device_tokens t
                 where t.studio_id = p_studio_id and t.revoked_at is null),
    'deliveries', coalesce((
      select jsonb_agg(x order by x.at desc) from (
        select d.created_at as at, o.template_key as event, d.status, d.reason,
               t.platform,
               coalesce((select nullif(trim(m.first_name || ' ' || coalesce(m.last_name, '')), '')
                           from members m
                          where m.user_id = o.user_id and m.studio_id = p_studio_id
                            and m.deleted_at is null limit 1),
                        (select p.email from profiles p where p.id = o.user_id),
                        'Someone') as who
          from push_deliveries d
          join push_outbox o on o.id = d.outbox_id
          join device_tokens t on t.id = d.device_token_id
         where d.studio_id = p_studio_id
         order by d.created_at desc
         limit 50) x), '[]'::jsonb));
end $$;

-- The owner's own test: one push to every device the owner is signed in on.
create function push_test_send(p_studio_id uuid)
returns int
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); n int;
begin
  if not coalesce(is_owner(p_studio_id), false) then
    raise exception 'Only the studio owner can send a test push.' using errcode = 'PT403';
  end if;
  if push_dispatch_key(p_studio_id) is null then
    raise exception 'Connect push notifications first.' using errcode = 'PT409';
  end if;
  select count(*) into n from device_tokens t
   where t.user_id = v_uid and t.studio_id = p_studio_id and t.revoked_at is null;
  if n = 0 then
    raise exception 'No phone is signed in to the app with your login yet.' using errcode = 'PT409';
  end if;
  insert into push_outbox (studio_id, user_id, template_key, payload, dedupe_key, scheduled_for)
  values (p_studio_id, v_uid, 'push_test', '{}'::jsonb,
          'push_test:' || p_studio_id::text || ':' || gen_random_uuid()::text, now());
  return n;
end $$;

-- =============================================================================
-- 5. Dispatch and reconcile (the one-minute notifications cron)
-- =============================================================================

create function dispatch_push()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  st record; o record; t record;
  v_key text; v_origin text; v_bundle text; v_url text; v_subject text;
  v_collapse text; v_delivery uuid; v_items jsonb; v_chunk jsonb;
  v_body jsonb; v_text text; v_ts bigint; v_req bigint; v_ids uuid[];
  n_sent int := 0; n_coalesced int := 0; n_skipped int := 0; i int;
begin
  if not is_service_context() then
    raise exception 'push dispatch runs as the backend, not as a user' using errcode = 'PT403';
  end if;
  v_url := coalesce(nullif(notification_setting('push_dispatch_url'), ''),
                    'https://app.studiior.com/api/push/dispatch');

  for st in
    select distinct ob.studio_id from push_outbox ob
     where ob.status = 'scheduled' and ob.scheduled_for <= now()
  loop
    v_key := push_dispatch_key(st.studio_id);
    if v_key is null then
      update push_outbox set status = 'skipped', skip_reason = 'not connected', done_at = now()
       where studio_id = st.studio_id and status = 'scheduled' and scheduled_for <= now();
      get diagnostics i = row_count;
      n_skipped := n_skipped + i;
      continue;
    end if;
    select s.ios_bundle_id into v_bundle from studios s where s.id = st.studio_id;
    v_origin := member_portal_url(st.studio_id, '');
    v_items := '[]'::jsonb;

    for o in
      select * from push_outbox ob
       where ob.studio_id = st.studio_id and ob.status = 'scheduled' and ob.scheduled_for <= now()
       order by ob.scheduled_for
       limit 500
       for update skip locked
    loop
      if o.template_key = 'push_test' then
        v_subject := 'Push notifications are working for '
                     || (select s.name from studios s where s.id = o.studio_id) || '.';
      elsif o.notification_id is not null then
        -- One row that will not render must not stop everyone else's pushes.
        begin
          select r.subject into v_subject from render_notification(o.notification_id) r;
        exception when others then
          v_subject := null;
          raise warning 'dispatch_push: could not render % (%)', o.notification_id, sqlerrm;
        end;
      else
        v_subject := null;
      end if;
      v_collapse := o.template_key || ':' || coalesce(o.payload ->> 'occurrence_id',
                      o.payload ->> 'manage_link', o.payload ->> 'plan_name', o.id::text);

      for t in
        select * from device_tokens dt
         where dt.user_id = o.user_id and dt.studio_id = o.studio_id and dt.revoked_at is null
      loop
        if exists (select 1 from push_deliveries d
                    where d.device_token_id = t.id and d.collapse_key = v_collapse
                      and d.status in ('sending', 'sent')
                      and d.created_at > now() - interval '60 seconds') then
          insert into push_deliveries (studio_id, outbox_id, device_token_id, collapse_key, status, reason, finished_at)
          values (o.studio_id, o.id, t.id, v_collapse, 'coalesced',
                  'the same push reached this device less than a minute ago', now())
          on conflict (outbox_id, device_token_id) do nothing;
          n_coalesced := n_coalesced + 1;
          continue;
        end if;
        insert into push_deliveries (studio_id, outbox_id, device_token_id, collapse_key, status)
        values (o.studio_id, o.id, t.id, v_collapse, 'sending')
        on conflict (outbox_id, device_token_id) do nothing
        returning id into v_delivery;
        if v_delivery is null then continue; end if;
        v_items := v_items || jsonb_build_array(jsonb_build_object(
          'id', v_delivery, 'platform', t.platform, 'token', t.token,
          'template', o.template_key, 'subject', v_subject,
          'links', o.payload, 'collapse', md5(v_collapse)));
        v_delivery := null;
      end loop;
      update push_outbox set status = 'done', done_at = now() where id = o.id;
    end loop;

    -- Post in batches of 100, each signed with this studio's key.
    i := 0;
    while i < jsonb_array_length(v_items) loop
      select coalesce(jsonb_agg(e), '[]'::jsonb) into v_chunk
        from (select e from jsonb_array_elements(v_items) with ordinality a(e, k)
               where k > i and k <= i + 100) z;
      v_body := jsonb_build_object('studio_id', st.studio_id, 'origin', v_origin,
                                   'bundle_id', v_bundle, 'items', v_chunk);
      v_text := v_body::text;
      v_ts := extract(epoch from now())::bigint;
      v_req := net.http_post(
        url := v_url,
        body := v_body,
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'x-studiior-studio', st.studio_id::text,
          'x-studiior-timestamp', v_ts::text,
          'x-studiior-signature', push_sign(v_key, v_ts, v_text)),
        timeout_milliseconds := 25000);
      select array_agg((e ->> 'id')::uuid) into v_ids from jsonb_array_elements(v_chunk) e;
      update push_deliveries set net_request_id = v_req where id = any (v_ids);
      n_sent := n_sent + jsonb_array_length(v_chunk);
      i := i + 100;
    end loop;
  end loop;

  return jsonb_build_object('posted', n_sent, 'coalesced', n_coalesced, 'skipped', n_skipped);
end $$;

create function reconcile_push_sends()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  rq record; resp record; res jsonb; v_reason text; v_json jsonb;
  n_sent int := 0; n_failed int := 0; n_revoked int := 0;
begin
  if not is_service_context() then
    raise exception 'push reconcile runs as the backend, not as a user' using errcode = 'PT403';
  end if;

  for rq in
    select d.net_request_id, min(d.created_at) as first_at
      from push_deliveries d
     where d.status = 'sending' and d.net_request_id is not null
     group by d.net_request_id
  loop
    select * into resp from net._http_response where id = rq.net_request_id;
    if not found then
      if rq.first_at >= now() - interval '10 minutes' then continue; end if;
      update push_deliveries set status = 'failed', reason = 'no response', finished_at = now()
       where net_request_id = rq.net_request_id and status = 'sending';
      n_failed := n_failed + 1;
      continue;
    end if;

    v_json := null;
    begin
      v_json := resp.content::jsonb;
    exception when others then
      v_json := null;
    end;

    if resp.status_code between 200 and 299 then
      for res in
        select e from jsonb_array_elements(coalesce(v_json -> 'results', '[]'::jsonb)) e
      loop
        update push_deliveries
           set status = case when coalesce((res ->> 'ok')::boolean, false) then 'sent' else 'failed' end,
               reason = left(res ->> 'reason', 300), finished_at = now()
         where id = (res ->> 'id')::uuid and net_request_id = rq.net_request_id
           and status = 'sending';
        if coalesce((res ->> 'ok')::boolean, false) then
          n_sent := n_sent + 1;
        else
          n_failed := n_failed + 1;
        end if;
        if coalesce((res ->> 'dead')::boolean, false) then
          update device_tokens t set revoked_at = now()
            from push_deliveries d
           where d.id = (res ->> 'id')::uuid and t.id = d.device_token_id and t.revoked_at is null;
          n_revoked := n_revoked + 1;
        end if;
      end loop;
      update push_deliveries set status = 'failed', reason = 'no result from the route', finished_at = now()
       where net_request_id = rq.net_request_id and status = 'sending';
    else
      v_reason := coalesce(resp.error_msg,
                    'HTTP ' || coalesce(resp.status_code::text, '?') || ': '
                    || left(coalesce(resp.content, ''), 200));
      update push_deliveries set status = 'failed', reason = v_reason, finished_at = now()
       where net_request_id = rq.net_request_id and status = 'sending';
      n_failed := n_failed + 1;
    end if;
  end loop;

  return jsonb_build_object('sent', n_sent, 'failed', n_failed, 'revoked', n_revoked);
end $$;

-- =============================================================================
-- 6. Re-issued: the two queue choke points gain the push twin; the delete scrub
--    revokes the person's app installs in that studio. Byte-faithful from
--    20260833050000 (queue_*) and 20260833360000 (delete_member_run).
-- =============================================================================

create or replace function queue_notification(
  p_studio_id    uuid,
  p_member_id    uuid,
  p_template_key text,
  p_payload      jsonb,
  p_dedupe_key   text,
  p_scheduled_for timestamptz default now()
) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not notification_wanted(p_member_id, p_template_key)
     or not studio_template_enabled(p_studio_id, p_template_key) then
    return null;
  end if;

  if p_member_id is null and nullif(p_payload ->> 'to_email', '') is null then
    raise exception 'queue_notification: no recipient for % — no member and no payload to_email',
      p_template_key
      using errcode = 'PT422',
            hint = 'A member notification needs a member_id; a hand-addressed one '
                   '(an invite) must carry to_email in the payload.';
  end if;

  insert into notifications (studio_id, recipient_type, member_id, template_key,
                             channel, payload, dedupe_key, scheduled_for, status)
  values (p_studio_id, 'member', p_member_id, p_template_key,
          'email', coalesce(p_payload, '{}'::jsonb), p_dedupe_key,
          p_scheduled_for, 'scheduled')
  on conflict (dedupe_key) do nothing
  returning id into v_id;

  -- Decision 128: the push twin, only when the email row was written.
  if v_id is not null then
    perform push_enqueue_run(p_studio_id, v_id, p_template_key, p_member_id, null,
                             p_payload, p_dedupe_key, p_scheduled_for);
  end if;

  return v_id;
end $$;

create or replace function queue_shift_notice(
  p_studio_id uuid, p_user_id uuid, p_template text, p_payload jsonb, p_dedupe text
) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if p_user_id is null then
    -- An instructor with no login has no address. instructors carries no email
    -- of its own, and only a signed-in instructor can apply in the first place,
    -- so in practice this is the studio-side path with no owner set.
    return null;
  end if;
  if not studio_template_enabled(p_studio_id, p_template) then
    return null;
  end if;
  insert into notifications (studio_id, recipient_type, user_id, template_key,
                             channel, payload, dedupe_key, scheduled_for, status)
  values (p_studio_id, 'staff', p_user_id, p_template, 'email',
          p_payload, p_dedupe, now(), 'scheduled')
  on conflict (dedupe_key) do nothing
  returning id into v_id;
  -- Decision 128: the push twin, only when the email row was written.
  if v_id is not null then
    perform push_enqueue_run(p_studio_id, v_id, p_template, null, p_user_id,
                             p_payload, p_dedupe, now());
  end if;
  return v_id;
end $$;

create or replace function delete_member_run(
  p_member_id uuid, p_send_email boolean default true, p_merged_into uuid default null)
returns void
language plpgsql security definer set search_path = public as $$
declare m members%rowtype; b record; v_studio studios%rowtype;
begin
  select * into m from members where id = p_member_id;
  if not found then
    raise exception 'no such member' using errcode = 'PT404';
  end if;
  if m.deleted_at is not null then
    return;  -- already scrubbed; idempotent
  end if;

  -- 1. Cancel every FUTURE non-terminal booking through the member path, no
  --    penalty (free_cancel_until first). On a merge these have already moved to
  --    the kept member, so there is nothing of this member's left to cancel.
  for b in
    select bk.id from bookings bk
    join class_occurrences o on o.id = bk.occurrence_id
   where bk.member_id = m.id
     and bk.status in ('booked','waitlisted','pending_payment')
     and o.starts_at > now()
  loop
    update bookings set free_cancel_until = now() + interval '1 hour' where id = b.id;
    perform cancel_booking(b.id);
  end loop;

  -- 2. End every live membership; forfeit credits.
  with ended as (
    update memberships
       set status = 'cancelled', cancelled_at = now(), credits_remaining = 0
     where member_id = m.id
       and status in ('trialing','active','past_due','frozen')
    returning id, studio_id
  )
  insert into membership_events (studio_id, membership_id, type, to_status, actor_user_id)
    select studio_id, id, 'account_deleted', 'cancelled'::membership_status, auth.uid() from ended;

  -- 3. The confirmation email, to the PRE-SCRUB address. Not on a merge.
  if p_send_email then
    select * into v_studio from studios where id = m.studio_id;
    perform queue_notification(
      m.studio_id, m.id, 'account_deleted',
      jsonb_build_object('to_email', m.email, 'studio_name', v_studio.name),
      'account_deleted:' || m.id, now());
  end if;

  -- 4. Push / device / personal tokens.
  delete from push_subscriptions where member_id = m.id;
  delete from calendar_tokens      where member_id = m.id;
  -- Decision 128: this studio's app installs stop receiving pushes for them.
  update device_tokens set revoked_at = now()
   where user_id = m.user_id and studio_id = m.studio_id and revoked_at is null;

  -- 5. Scrub. Column-narrowed under the account_deleting flag.
  perform set_config('studiior.account_deleting', '1', true);
  update members set
    first_name = 'Deleted',
    last_name = 'member',
    email = 'deleted+' || m.id || '@deleted.invalid',
    phone = null, date_of_birth = null, avatar_url = null, address = null,
    emergency_contact = null, preferred_name = null, source = null,
    status = 'inactive',
    marketing_opt_in = false, marketing_unsubscribed_at = now(),
    health_band = null, health_reason = null,
    health_signals = '[]'::jsonb, health_computed_at = null,
    merged_into = p_merged_into,
    merged_at = case when p_merged_into is not null then now() else null end,
    deleted_at = now()
  where id = m.id;
  -- Leave the flag set (txn-local): step 6 deletes the auth login, which cascades
  -- members.user_id -> null, an update that fires the guard and is covered by the
  -- account_deleting allowlist. No members update after this needs it off.

  -- 6. Remove the auth login only when this was the last non-deleted member row
  --    for that user_id. The cascade nulls members.user_id.
  if m.user_id is not null
     and not exists (select 1 from members o
                      where o.user_id = m.user_id and o.deleted_at is null and o.id <> m.id) then
    delete from auth.users where id = m.user_id;
  end if;
end $$;

-- =============================================================================
-- 7. The one-minute notifications cron gains dispatch and reconcile
-- =============================================================================
do $$
declare j record;
begin
  for j in select jobid from cron.job where jobname = 'studiior-notifications' loop
    perform cron.alter_job(j.jobid, command :=
      'select run_cron_group(array[''send_due_notifications'',''reconcile_notification_sends'',''sweep_inbound_replies'',''sweep_resend_webhooks'',''dispatch_push'',''reconcile_push_sends''])');
  end loop;
end $$;

-- =============================================================================
-- 8. Grants: closed by default (by OID), then the client-callable few
-- =============================================================================
do $$
declare p record; n int := 0;
begin
  for p in
    select pr.oid::regprocedure as sig from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace
     where ns.nspname = 'public'
       and pr.proname in ('push_templates','push_enqueue_run','register_device_token',
                          'revoke_device_token','my_push_state','set_push_dispatch_key',
                          'push_dispatch_key','push_sign','push_status','push_test_send',
                          'dispatch_push','reconcile_push_sends','queue_notification',
                          'queue_shift_notice','delete_member_run')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', p.sig);
    execute format('grant execute on function %s to service_role', p.sig);
    n := n + 1;
  end loop;
  if n <> 15 then
    raise exception 'push grants matched % functions, expected 15', n;
  end if;
end $$;

grant execute on function register_device_token(uuid, text, text, text) to authenticated;
grant execute on function revoke_device_token(text)                     to authenticated;
grant execute on function my_push_state(text)                           to authenticated;
grant execute on function set_push_dispatch_key(uuid, text)             to authenticated;
grant execute on function push_status(uuid)                             to authenticated;
grant execute on function push_test_send(uuid)                          to authenticated;

-- Anon surface unchanged: exactly sixteen. And nothing new is anon-callable.
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb');
  if n <> 16 then raise exception 'anon surface is %, expected exactly sixteen', n; end if;
  if exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
              where s.nspname = 'public' and p.proname in ('dispatch_push','reconcile_push_sends',
                    'push_dispatch_key','push_sign','push_enqueue_run')
                and (has_function_privilege('anon', p.oid, 'execute')
                     or has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 'an internal push function is reachable by a client role';
  end if;
end $$;
