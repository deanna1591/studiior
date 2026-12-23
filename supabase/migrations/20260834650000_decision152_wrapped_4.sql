-- creates: wrapped_targets_run(uuid, uuid), wrapped_message_run(uuid, text), wrapped_queue_run(uuid, boolean), wrapped_extras_run(uuid, uuid, uuid), wrapped_admin(uuid), wrapped_set_status(uuid, text, boolean), wrapped_send_test(uuid), wrapped_save_settings(uuid, jsonb), wrapped_set_font(uuid, text, text, boolean), wrapped_set_coach_image(uuid, jsonb), wrapped_preview_extras(uuid, uuid), my_wrapped_extras(uuid)
-- =============================================================================
-- Decision 152, build 4 of 8: Wrapped, the settings, the email and the push.
--
-- Adds only. NO existing function is re-issued and no existing table is read
-- differently. Adds: three nullable columns on the season, two nullable columns
-- on a coach, two small tables (who was told, the studio's heading font), one
-- private storage bucket with its policies, two templates with Reform's own
-- wording, twelve functions. Nothing is added to anon (still exactly sixteen).
-- No job: the email goes through the existing queue (queue_notification) and
-- the push through the existing outbox (push_enqueue_run), both drained by the
-- jobs that already run. Nothing here publishes a season or sends anything: a
-- season is published only by an owner or manager calling wrapped_set_status.
-- =============================================================================

-- ---- 1. The season's own words, and when it was paused ----------------------------
-- All nullable. Every read is in coalesce: with no thank-you text the page
-- keeps the wording it has.
alter table wrapped_seasons
  add column thanks_body text check (thanks_body is null or char_length(thanks_body) <= 600),
  add column thanks_from text check (thanks_from is null or char_length(thanks_from) <= 80),
  add column paused_at timestamptz;

-- ---- 2. A coach's poster and its style ------------------------------------------------
-- Nullable. No poster means the large face card; no style means pink.
alter table instructors
  add column wrapped_poster_url text,
  add column wrapped_style text check (wrapped_style is null or wrapped_style in ('pink', 'silver'));

-- ---- 3. Who was told, once per person per season and channel ---------------------------
-- A row is written when a member's email or push is queued. Publish writes it
-- once; Resume never writes a new one, it only sends again a message that
-- Pause stopped before it left (state 'held').
create table wrapped_sends (
  id              uuid primary key default gen_random_uuid(),
  studio_id       uuid not null references studios (id) on delete cascade,
  season_id       uuid not null references wrapped_seasons (id) on delete cascade,
  member_id       uuid not null references members (id) on delete cascade,
  channel         text not null check (channel in ('email', 'push')),
  state           text not null default 'queued' check (state in ('queued', 'held', 'skipped')),
  attempt         int not null default 1,
  dedupe_key      text not null,
  notification_id uuid references notifications (id) on delete set null,
  queued_at       timestamptz not null default now(),
  unique (season_id, member_id, channel)
);
create index wrapped_sends_season on wrapped_sends (season_id, channel, state);
alter table wrapped_sends enable row level security;
create policy wrapped_sends_manager_read on wrapped_sends for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
revoke all on wrapped_sends from public, anon, authenticated;
grant select on wrapped_sends to authenticated;
grant all on wrapped_sends to service_role;

-- ---- 4. The studio's own heading font ------------------------------------------------
-- The files live in the private bucket below, never in the repo. The paths are
-- written only by wrapped_set_font, after the licence line is ticked.
create table wrapped_fonts (
  studio_id            uuid primary key references studios (id) on delete cascade,
  regular_path         text,
  italic_path          text,
  licence_confirmed_at timestamptz,
  licence_confirmed_by uuid,
  updated_at           timestamptz not null default now()
);
alter table wrapped_fonts enable row level security;
create policy wrapped_fonts_manager_read on wrapped_fonts for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
revoke all on wrapped_fonts from public, anon, authenticated;
grant select on wrapped_fonts to authenticated;
grant all on wrapped_fonts to service_role;

insert into storage.buckets (id, name, public, file_size_limit)
values ('studio-fonts', 'studio-fonts', false, 2097152)
on conflict (id) do nothing;

-- The first folder of a font's path is its studio. Owners and managers of that
-- studio add and remove; they and that studio's own signed-in members read (the
-- member's page asks for a short-lived link). Nobody else, and never anon.
create policy "studio fonts: owners and managers add" on storage.objects for insert to authenticated
  with check (bucket_id = 'studio-fonts'
              and lower(storage.extension(name)) in ('woff2', 'otf', 'ttf')
              and exists (select 1 from auth_manager_studios() s(s)
                           where (s.s)::text = (storage.foldername(name))[1]));
create policy "studio fonts: owners and managers remove" on storage.objects for delete to authenticated
  using (bucket_id = 'studio-fonts'
         and exists (select 1 from auth_manager_studios() s(s)
                      where (s.s)::text = (storage.foldername(name))[1]));
create policy "studio fonts: the studio's own people read" on storage.objects for select to authenticated
  using (bucket_id = 'studio-fonts'
         and (exists (select 1 from auth_manager_studios() s(s)
                       where (s.s)::text = (storage.foldername(name))[1])
              or exists (select 1 from members m
                          where (m.studio_id)::text = (storage.foldername(name))[1]
                            and m.user_id = auth.uid() and m.deleted_at is null)));

-- ---- 5. Who would be told ---------------------------------------------------------------
-- One row per eligible member (the build 1 rule: 1 or more checked-in classes,
-- never a staff login, never a test account). email_ok is marketing consent
-- (Decision 152 (10)); push_ok is the existing "Offers and news" switch and a
-- device with push on. A member marked "do not chase" gets neither.
create function wrapped_targets_run(p_studio_id uuid, p_season_id uuid)
returns table (member_id uuid, first_name text, classes int, email_ok boolean, push_ok boolean, marketing_token uuid)
language sql stable security definer set search_path = public as $$
  select r.member_id,
         coalesce(nullif(btrim(r.first_name), ''), 'there'),
         r.classes,
         coalesce(m.marketing_opt_in, false) and m.marketing_unsubscribed_at is null
           and not coalesce(m.do_not_chase, false)
           and nullif(btrim(coalesce(m.email::text, '')), '') is not null,
         m.user_id is not null
           and not coalesce(m.push_marketing_opt_out, false)
           and not coalesce(m.do_not_chase, false)
           and exists (select 1 from device_tokens t
                        where t.user_id = m.user_id and t.studio_id = p_studio_id and t.revoked_at is null),
         m.marketing_token
    from wrapped_member_rows_run(p_studio_id, p_season_id, now()) r
    join members m on m.id = r.member_id
   where m.deleted_at is null
   order by r.member_id;
$$;

-- ---- 6. A template's wording for this studio (the push reads its own) -----------------
create function wrapped_message_run(p_studio_id uuid, p_key text)
returns table (subject text, body text)
language sql stable security definer set search_path = public as $$
  select coalesce(o.subject, t.subject), coalesce(nullif(o.body_text, ''), o.body, t.text_body)
    from notification_templates t
    left join notification_templates_overrides o on o.studio_id = p_studio_id and o.key = t.key
   where t.key = p_key;
$$;

-- ---- 7. Queue the email and the push ----------------------------------------------------
-- p_resume false (Publish): everyone who has no row yet for that channel.
-- p_resume true (Resume): only a message Pause stopped before it left.
-- A person is never queued twice for a channel: the row in wrapped_sends is the
-- record, and the queue's own dedupe key is a second lock.
create function wrapped_queue_run(p_season_id uuid, p_resume boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare ws wrapped_seasons%rowtype; s studios%rowtype; r record; ch text; v_ok boolean;
        v_dedupe text; v_nid uuid; v_tok jsonb; v_title text; v_body text; k text;
        v_psub text; v_pbody text; v_push_on boolean; v_url text;
        n_email int := 0; n_push int := 0;
begin
  select * into ws from wrapped_seasons where id = p_season_id;
  if not found then return null; end if;
  select * into s from studios where id = ws.studio_id;
  select m.subject, m.body into v_psub, v_pbody from wrapped_message_run(ws.studio_id, 'wrapped_ready_push') m;
  v_push_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_ready_push'), true)
               and nullif(btrim(coalesce(v_psub, '')), '') is not null;
  v_url := member_portal_url(ws.studio_id, '/wrapped');

  for r in select t.* from wrapped_targets_run(ws.studio_id, ws.id) t loop
    foreach ch in array array['email', 'push'] loop
      v_ok := case ch when 'email' then r.email_ok else r.push_ok and v_push_on end;
      continue when not coalesce(v_ok, false);
      v_dedupe := null;
      if coalesce(p_resume, false) then
        update wrapped_sends x
           set state = 'queued', attempt = x.attempt + 1, queued_at = now(),
               dedupe_key = 'wrapped_ready:' || ws.id::text || ':' || r.member_id::text || ':' || ch || ':' || (x.attempt + 1)::text
         where x.season_id = ws.id and x.member_id = r.member_id and x.channel = ch and x.state = 'held'
        returning x.dedupe_key into v_dedupe;
      else
        insert into wrapped_sends (studio_id, season_id, member_id, channel, dedupe_key)
        values (ws.studio_id, ws.id, r.member_id, ch,
                'wrapped_ready:' || ws.id::text || ':' || r.member_id::text || ':' || ch || ':1')
        on conflict (season_id, member_id, channel) do nothing
        returning dedupe_key into v_dedupe;
      end if;
      continue when v_dedupe is null;

      v_tok := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'classes', r.classes::text, 'classes_word', case when r.classes = 1 then 'class' else 'classes' end);
      if ch = 'email' then
        v_nid := queue_notification(ws.studio_id, r.member_id, 'wrapped_ready',
                   v_tok || jsonb_build_object(
                     'wrapped_url', v_url,
                     'unsubscribe_url', member_portal_url(ws.studio_id, '/unsubscribe/' || r.marketing_token::text)),
                   v_dedupe, now());
        if v_nid is null then
          update wrapped_sends set state = 'skipped'
           where season_id = ws.id and member_id = r.member_id and channel = 'email';
        else
          update wrapped_sends set notification_id = v_nid
           where season_id = ws.id and member_id = r.member_id and channel = 'email';
          n_email := n_email + 1;
        end if;
      else
        v_title := v_psub; v_body := coalesce(v_pbody, '');
        for k in select jsonb_object_keys(v_tok) loop
          v_title := replace(v_title, '{' || k || '}', v_tok ->> k);
          v_body := replace(v_body, '{' || k || '}', v_tok ->> k);
        end loop;
        -- the existing template-less push: its own title, message and link,
        -- held to 8:00 when it is quiet hours in the studio
        perform push_enqueue_run(ws.studio_id, null, 'broadcast', r.member_id, null,
                  jsonb_build_object('title', btrim(v_title), 'body', btrim(v_body), 'url', v_url),
                  v_dedupe, push_quiet_shift(s.timezone, now()));
        n_push := n_push + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('emails', n_email, 'pushes', n_push);
end $$;

-- ---- 8. What the page needs beyond the figures -------------------------------------------
-- The season's thank-you words, the studio font's paths, each coach's poster and
-- style, and whether the member's paid plan renews by itself (the same plan the
-- build 1 calculation picks; "renews by itself" is the existing rule of
-- Decision 131, auto_renew_managed_run, and not blocked, or a card
-- subscription). Pure: it reads and returns.
create function wrapped_extras_run(p_studio_id uuid, p_season_id uuid, p_member_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'thanks_body', ws.thanks_body,
           'thanks_from', ws.thanks_from,
           'font', (select jsonb_build_object('regular', f.regular_path, 'italic', f.italic_path)
                      from wrapped_fonts f where f.studio_id = p_studio_id),
           'coaches', coalesce((
             select jsonb_object_agg(i.id::text, jsonb_build_object(
                      'poster', i.wrapped_poster_url,
                      'silver', coalesce(i.wrapped_style, 'pink') = 'silver'))
               from instructors i
              where i.studio_id = p_studio_id
                and (i.wrapped_poster_url is not null or i.wrapped_style is not null)), '{}'::jsonb),
           'plan_renews', coalesce((
             select (coalesce(auto_renew_managed_run(ms.id), false) and ms.renewal_blocked_at is null)
                    or (ms.stripe_subscription_id is not null and pl.type = 'recurring'
                        and ms.status in ('active', 'trialing'))
               from memberships ms
               join membership_plans pl on pl.id = ms.plan_id
              where ms.member_id = p_member_id
                and ms.status in ('active', 'trialing', 'frozen', 'past_due')
                and not coalesce(ms.complimentary, false)
                and coalesce(ms.price_cents, 0) > 0
                and (ms.expires_on is null or ms.expires_on >= (now() at time zone s.timezone)::date)
                and (ms.credits_remaining is null or ms.credits_remaining > 0)
              order by coalesce(ms.expires_on, ms.renews_on) desc nulls last, ms.id
              limit 1), false))
    from wrapped_seasons ws
    join studios s on s.id = ws.studio_id
   where ws.id = p_season_id and ws.studio_id = p_studio_id;
$$;

-- ---- 9. The staff page's one read -----------------------------------------------------------
create function wrapped_admin(p_season_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype; v_counts jsonb;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager opens Wrapped' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id;
  select * into s from studios where id = v_studio;

  select jsonb_build_object(
           'members', count(*), 'email', count(*) filter (where t.email_ok),
           'push', count(*) filter (where t.push_ok))
    into v_counts
    from wrapped_targets_run(v_studio, p_season_id) t;

  return jsonb_build_object(
    'season', jsonb_build_object(
      'id', ws.id, 'name', ws.name, 'starts_on', ws.starts_on, 'ends_on', ws.ends_on,
      'status', coalesce(ws.status, 'draft'), 'published_at', ws.published_at, 'paused_at', ws.paused_at,
      'thanks_body', ws.thanks_body, 'thanks_from', ws.thanks_from,
      'offer_pct', ws.offer_pct, 'offer_hours', ws.offer_hours,
      'offer_plan_ids', to_jsonb(coalesce(ws.offer_plan_ids, '{}'::uuid[])),
      'goal_plan_1', ws.goal_plan_1, 'goal_plan_2', ws.goal_plan_2, 'goal_plan_3', ws.goal_plan_3,
      'badge_plan_ids', to_jsonb(coalesce(ws.badge_plan_ids, '{}'::uuid[]))),
    'before_end', (now() at time zone s.timezone)::date <= ws.ends_on,
    'is_owner', coalesce(is_owner(v_studio), false),
    'counts', v_counts || jsonb_build_object(
      'coaches', (select count(*) from wrapped_coach_rows_run(v_studio, p_season_id, now())),
      'emailed', (select count(*) from wrapped_sends x where x.season_id = p_season_id and x.channel = 'email' and x.state = 'queued'),
      'pushed', (select count(*) from wrapped_sends x where x.season_id = p_season_id and x.channel = 'push' and x.state = 'queued'),
      'held', (select count(*) from wrapped_sends x where x.season_id = p_season_id and x.state = 'held'),
      'offers_started', (select count(*) from wrapped_offers x where x.season_id = p_season_id)),
    'plans', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', mp.id, 'name', mp.name, 'active', mp.status = 'active',
               'buyable', coalesce(wrapped_plan_buyable_run(mp.id), false))
             order by mp.sort_order, mp.name, mp.id)
        from membership_plans mp
       where mp.studio_id = v_studio
         and (mp.status = 'active'
              or mp.id = any (coalesce(ws.offer_plan_ids, '{}'::uuid[]) || coalesce(ws.badge_plan_ids, '{}'::uuid[])
                              || array[ws.goal_plan_1, ws.goal_plan_2, ws.goal_plan_3]))), '[]'::jsonb),
    'font', (select jsonb_build_object('regular', f.regular_path, 'italic', f.italic_path,
                                       'confirmed_at', f.licence_confirmed_at)
               from wrapped_fonts f where f.studio_id = v_studio),
    'instagram', nullif(btrim(coalesce(s.instagram_handle, '')), ''),
    'test_email', (select ss.email from studio_staff ss
                    where ss.studio_id = v_studio and ss.user_id = auth.uid() and ss.status = 'active'
                    order by ss.id limit 1));
end $$;

-- ---- 10. Publish, Pause, Resume ---------------------------------------------------------
-- publish  draft only. Before the season's last day has passed it is refused
--          unless the owner sends the second confirmation. It queues one email
--          to every eligible member with marketing consent and one push to
--          every eligible member with push on, once per person per season.
-- pause    published only. The banner, the card and the page go at once (the
--          readers answer only for a published season). An offer already
--          started keeps running. A message still waiting to leave is held.
-- resume   paused only. Nobody is told a second time: only a message Pause
--          held, which never left, goes now.
create function wrapped_set_status(p_season_id uuid, p_action text, p_confirm_early boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_sent jsonb := '{}'::jsonb; v_held int := 0; v_early boolean; n int;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager changes Wrapped' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id for update;
  select * into s from studios where id = v_studio;

  if p_action = 'publish' then
    if coalesce(ws.status, 'draft') <> 'draft' then
      raise exception 'This season is already published.' using errcode = 'PT409';
    end if;
    v_early := (now() at time zone s.timezone)::date <= ws.ends_on;
    if v_early and not (coalesce(p_confirm_early, false) and coalesce(is_owner(v_studio), false)) then
      raise exception 'The season has not ended yet. Only the owner can publish it early, after confirming a second time.'
        using errcode = 'PT422';
    end if;
    update wrapped_seasons
       set status = 'published', published_at = now(), published_by = auth.uid(), paused_at = null, updated_at = now()
     where id = p_season_id;
    v_sent := wrapped_queue_run(p_season_id, false);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (v_studio, auth.uid(), 'wrapped_season.published', 'wrapped_seasons', p_season_id,
            jsonb_build_object('status', 'draft'),
            jsonb_build_object('status', 'published', 'early', v_early) || v_sent);

  elsif p_action = 'pause' then
    if coalesce(ws.status, 'draft') <> 'published' then
      raise exception 'Only a published season can be paused.' using errcode = 'PT409';
    end if;
    update wrapped_seasons set status = 'paused', paused_at = now(), updated_at = now() where id = p_season_id;
    -- a push or an email still waiting to leave is held, not sent to a page that is hidden
    update push_outbox o
       set status = 'skipped', skip_reason = 'Wrapped paused', done_at = now()
      from wrapped_sends x
     where x.season_id = p_season_id and x.channel = 'push' and x.state = 'queued'
       and o.dedupe_key = x.dedupe_key || ':push' and o.status = 'scheduled';
    update wrapped_sends x set state = 'held'
     where x.season_id = p_season_id and x.channel = 'push' and x.state = 'queued'
       and exists (select 1 from push_outbox o
                    where o.dedupe_key = x.dedupe_key || ':push' and o.status = 'skipped'
                      and o.skip_reason = 'Wrapped paused');
    get diagnostics v_held = row_count;
    update notifications nt
       set status = 'cancelled'
      from wrapped_sends x
     where x.season_id = p_season_id and x.channel = 'email' and x.state = 'queued'
       and nt.id = x.notification_id and nt.status = 'scheduled';
    update wrapped_sends x set state = 'held'
     where x.season_id = p_season_id and x.channel = 'email' and x.state = 'queued'
       and exists (select 1 from notifications nt where nt.id = x.notification_id and nt.status = 'cancelled');
    get diagnostics n = row_count;
    v_held := v_held + n;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (v_studio, auth.uid(), 'wrapped_season.paused', 'wrapped_seasons', p_season_id,
            jsonb_build_object('status', 'published'), jsonb_build_object('status', 'paused', 'held', v_held));

  elsif p_action = 'resume' then
    if coalesce(ws.status, 'draft') <> 'paused' then
      raise exception 'Only a paused season can be resumed.' using errcode = 'PT409';
    end if;
    update wrapped_seasons set status = 'published', paused_at = null, updated_at = now() where id = p_season_id;
    v_sent := wrapped_queue_run(p_season_id, true);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (v_studio, auth.uid(), 'wrapped_season.resumed', 'wrapped_seasons', p_season_id,
            jsonb_build_object('status', 'paused'), jsonb_build_object('status', 'published') || v_sent);
  else
    raise exception 'unknown action' using errcode = 'PT422';
  end if;

  return jsonb_build_object('status', (select status from wrapped_seasons where id = p_season_id),
                            'held', v_held) || v_sent;
end $$;

-- ---- 11. Send me a test email -------------------------------------------------------------
-- To the signed-in owner or manager only, at their own staff email, with their
-- own first name. The figure is their own checked-in classes in the season;
-- with none, a sample of 12 and the answer says so. No member is written to.
create function wrapped_send_test(p_season_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_email text; v_fname text; v_classes int; v_sample boolean := false;
        v_notif uuid; v_stripped text[];
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager sends a test' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id;
  select * into s from studios where id = v_studio;
  select ss.email, split_part(coalesce(pr.full_name, ss.email), ' ', 1)
    into v_email, v_fname
    from studio_staff ss left join profiles pr on pr.id = ss.user_id
   where ss.studio_id = v_studio and ss.user_id = auth.uid() and ss.status = 'active'
   order by ss.id limit 1;
  if coalesce(v_email, '') = '' then
    raise exception 'no email on file for your account' using errcode = 'PT422';
  end if;

  select count(*)::int into v_classes
    from wrapped_attended_run(v_studio, now()) a
    join members m on m.id = a.member_id
   where m.user_id = auth.uid()
     and a.local_start::date between ws.starts_on and ws.ends_on;
  if coalesce(v_classes, 0) < 1 then v_classes := 12; v_sample := true; end if;

  insert into notifications (studio_id, recipient_type, member_id, template_key, channel,
                             payload, dedupe_key, scheduled_for, status)
  values (v_studio, 'member', null, 'wrapped_ready', 'email',
          jsonb_build_object(
            'to_email', v_email, 'first_name', coalesce(nullif(v_fname, ''), 'there'),
            'studio_name', s.name, 'season_name', ws.name,
            'classes', v_classes::text, 'classes_word', case when v_classes = 1 then 'class' else 'classes' end,
            'wrapped_url', member_portal_url(v_studio, '/wrapped'),
            'unsubscribe_url', member_portal_url(v_studio, '/unsubscribe/preview')),
          'wrapped_test:' || p_season_id::text || ':' || auth.uid()::text || ':'
            || (extract(epoch from clock_timestamp()) * 1000)::bigint,
          now(), 'scheduled')
  returning id into v_notif;

  select r.stripped into v_stripped from render_notification(v_notif) r;
  if v_stripped is not null and array_length(v_stripped, 1) > 0 then
    delete from notifications where id = v_notif;
    raise exception 'This test needs data we could not fill: %',
      array_to_string(v_stripped, ', ') using errcode = 'PT422';
  end if;
  return jsonb_build_object('ok', true, 'to_email', v_email, 'classes', v_classes, 'sample', v_sample);
end $$;

-- ---- 12. Save the season's settings, with an audit row -------------------------------------
-- Only the keys sent are changed. A goal plan must be one a member can buy
-- today (or the one already saved); an offer plan must be active; every plan
-- must belong to this studio.
create function wrapped_save_settings(p_season_id uuid, p_fields jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype;
        v_keys text[] := array['thanks_body', 'thanks_from', 'offer_pct', 'offer_hours', 'offer_plan_ids',
                               'goal_plan_1', 'goal_plan_2', 'goal_plan_3', 'badge_plan_ids'];
        v_thanks text; v_from text; v_pct int; v_hours int; v_offer uuid[]; v_badge uuid[];
        g1 uuid; g2 uuid; g3 uuid; v_before jsonb; v_after jsonb; v_b jsonb; v_a jsonb; v_bad uuid;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager changes Wrapped' using errcode = 'PT403';
  end if;
  if p_fields is null or jsonb_typeof(p_fields) <> 'object'
     or exists (select 1 from jsonb_object_keys(p_fields) k where k <> all (v_keys)) then
    raise exception 'That is not a Wrapped setting.' using errcode = 'PT422';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id for update;

  v_thanks := ws.thanks_body; v_from := ws.thanks_from; v_pct := ws.offer_pct; v_hours := ws.offer_hours;
  v_offer := ws.offer_plan_ids; v_badge := ws.badge_plan_ids;
  g1 := ws.goal_plan_1; g2 := ws.goal_plan_2; g3 := ws.goal_plan_3;

  begin
    if p_fields ? 'thanks_body' then v_thanks := nullif(btrim(p_fields ->> 'thanks_body'), ''); end if;
    if p_fields ? 'thanks_from' then v_from := nullif(btrim(p_fields ->> 'thanks_from'), ''); end if;
    if p_fields ? 'offer_pct' then v_pct := nullif(p_fields ->> 'offer_pct', '')::int; end if;
    if p_fields ? 'offer_hours' then v_hours := nullif(p_fields ->> 'offer_hours', '')::int; end if;
    if p_fields ? 'offer_plan_ids' then
      select array_agg(distinct x::uuid) into v_offer
        from jsonb_array_elements_text(coalesce(nullif(p_fields -> 'offer_plan_ids', 'null'::jsonb), '[]'::jsonb)) x;
    end if;
    if p_fields ? 'badge_plan_ids' then
      select array_agg(distinct x::uuid) into v_badge
        from jsonb_array_elements_text(coalesce(nullif(p_fields -> 'badge_plan_ids', 'null'::jsonb), '[]'::jsonb)) x;
    end if;
    if p_fields ? 'goal_plan_1' then g1 := nullif(p_fields ->> 'goal_plan_1', '')::uuid; end if;
    if p_fields ? 'goal_plan_2' then g2 := nullif(p_fields ->> 'goal_plan_2', '')::uuid; end if;
    if p_fields ? 'goal_plan_3' then g3 := nullif(p_fields ->> 'goal_plan_3', '')::uuid; end if;
  exception when invalid_text_representation or numeric_value_out_of_range or invalid_parameter_value then
    raise exception 'One of the values is not valid.' using errcode = 'PT422';
  end;

  if v_thanks is not null and char_length(v_thanks) > 600 then
    raise exception 'The thank-you text can be up to 600 characters.' using errcode = 'PT422';
  end if;
  if v_from is not null and char_length(v_from) > 80 then
    raise exception 'The signed name can be up to 80 characters.' using errcode = 'PT422';
  end if;
  if v_pct is not null and v_pct not between 1 and 100 then
    raise exception 'The offer is a percent from 1 to 100.' using errcode = 'PT422';
  end if;
  if v_hours is not null and v_hours not between 1 and 720 then
    raise exception 'The offer lasts from 1 to 720 hours.' using errcode = 'PT422';
  end if;

  select x into v_bad
    from unnest(coalesce(v_offer, '{}'::uuid[]) || coalesce(v_badge, '{}'::uuid[]) || array[g1, g2, g3]) x
   where x is not null
     and not exists (select 1 from membership_plans mp where mp.id = x and mp.studio_id = v_studio)
   limit 1;
  if v_bad is not null then
    raise exception 'That plan is not one of this studio''s plans.' using errcode = 'PT422';
  end if;
  if exists (select 1 from unnest(coalesce(v_offer, '{}'::uuid[])) x
              where x <> all (coalesce(ws.offer_plan_ids, '{}'::uuid[]))
                and not exists (select 1 from membership_plans mp where mp.id = x and mp.status = 'active')) then
    raise exception 'An offer plan has to be an active plan.' using errcode = 'PT422';
  end if;
  if (g1 is not null and g1 is distinct from ws.goal_plan_1 and not coalesce(wrapped_plan_buyable_run(g1), false))
     or (g2 is not null and g2 is distinct from ws.goal_plan_2 and not coalesce(wrapped_plan_buyable_run(g2), false))
     or (g3 is not null and g3 is distinct from ws.goal_plan_3 and not coalesce(wrapped_plan_buyable_run(g3), false)) then
    raise exception 'A goal plan has to be one a member can buy today.' using errcode = 'PT422';
  end if;

  v_before := jsonb_build_object(
    'thanks_body', ws.thanks_body, 'thanks_from', ws.thanks_from, 'offer_pct', ws.offer_pct,
    'offer_hours', ws.offer_hours, 'offer_plan_ids', to_jsonb(coalesce(ws.offer_plan_ids, '{}'::uuid[])),
    'goal_plan_1', ws.goal_plan_1, 'goal_plan_2', ws.goal_plan_2, 'goal_plan_3', ws.goal_plan_3,
    'badge_plan_ids', to_jsonb(coalesce(ws.badge_plan_ids, '{}'::uuid[])));
  v_after := jsonb_build_object(
    'thanks_body', v_thanks, 'thanks_from', v_from, 'offer_pct', v_pct,
    'offer_hours', v_hours, 'offer_plan_ids', to_jsonb(coalesce(v_offer, '{}'::uuid[])),
    'goal_plan_1', g1, 'goal_plan_2', g2, 'goal_plan_3', g3,
    'badge_plan_ids', to_jsonb(coalesce(v_badge, '{}'::uuid[])));
  select jsonb_object_agg(k, v_before -> k), jsonb_object_agg(k, v_after -> k)
    into v_b, v_a
    from unnest(v_keys) k
   where (v_before -> k) is distinct from (v_after -> k);
  if v_a is null then
    return jsonb_build_object('ok', true, 'changed', '[]'::jsonb);
  end if;

  update wrapped_seasons
     set thanks_body = v_thanks, thanks_from = v_from, offer_pct = v_pct, offer_hours = v_hours,
         offer_plan_ids = v_offer, goal_plan_1 = g1, goal_plan_2 = g2, goal_plan_3 = g3,
         badge_plan_ids = v_badge, updated_at = now()
   where id = p_season_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (v_studio, auth.uid(), 'wrapped_season.settings_saved', 'wrapped_seasons', p_season_id, v_b, v_a);
  return jsonb_build_object('ok', true, 'changed', (select jsonb_agg(k order by k) from jsonb_object_keys(v_a) k));
end $$;

-- ---- 13. The studio's heading font ------------------------------------------------------------
-- The files are uploaded to the private bucket first; this records their paths.
-- A path must sit in this studio's own folder. Setting a font needs the licence
-- line ticked. Both paths null removes the font. Returns the paths it replaced
-- so the caller can remove those files.
create function wrapped_set_font(p_studio_id uuid, p_regular_path text, p_italic_path text, p_confirmed boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare f wrapped_fonts%rowtype; v_re text;
begin
  if p_studio_id is null or not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only an owner or manager changes the Wrapped font' using errcode = 'PT403';
  end if;
  v_re := '^' || p_studio_id::text || '/[A-Za-z0-9._-]+\.(woff2|otf|ttf)$';
  if (p_regular_path is not null and p_regular_path !~ v_re)
     or (p_italic_path is not null and p_italic_path !~ v_re) then
    raise exception 'A font is a woff2, otf or ttf file in your own studio''s folder.' using errcode = 'PT422';
  end if;
  if (p_regular_path is not null or p_italic_path is not null) and not coalesce(p_confirmed, false) then
    raise exception 'Tick "I confirm our licence covers use in this app" first.' using errcode = 'PT422';
  end if;
  select * into f from wrapped_fonts where studio_id = p_studio_id for update;
  insert into wrapped_fonts (studio_id, regular_path, italic_path, licence_confirmed_at, licence_confirmed_by, updated_at)
  values (p_studio_id, p_regular_path, p_italic_path,
          case when p_regular_path is not null or p_italic_path is not null then now() end,
          case when p_regular_path is not null or p_italic_path is not null then auth.uid() end, now())
  on conflict (studio_id) do update
     set regular_path = excluded.regular_path, italic_path = excluded.italic_path,
         licence_confirmed_at = excluded.licence_confirmed_at,
         licence_confirmed_by = excluded.licence_confirmed_by, updated_at = now();
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (p_studio_id, auth.uid(), 'wrapped_font.saved', 'studios', p_studio_id,
          jsonb_build_object('regular', f.regular_path, 'italic', f.italic_path),
          jsonb_build_object('regular', p_regular_path, 'italic', p_italic_path,
                             'licence_confirmed', coalesce(p_confirmed, false)));
  return jsonb_build_object('ok', true, 'old_regular', f.regular_path, 'old_italic', f.italic_path);
end $$;

-- ---- 14. A coach's poster and style -------------------------------------------------------------
-- Keys: poster_url (null removes it; otherwise a file in this coach's own folder
-- of the instructor photos) and style ('pink' or 'silver'). Only the keys sent.
create function wrapped_set_coach_image(p_instructor_id uuid, p_fields jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare i instructors%rowtype; v_url text; v_style text;
begin
  select * into i from instructors where id = p_instructor_id;
  if i.id is null or not coalesce(is_manager_up(i.studio_id), false) then
    raise exception 'only an owner or manager sets a coach''s Wrapped image' using errcode = 'PT403';
  end if;
  if p_fields is null or jsonb_typeof(p_fields) <> 'object'
     or exists (select 1 from jsonb_object_keys(p_fields) k where k not in ('poster_url', 'style')) then
    raise exception 'That is not a Wrapped image setting.' using errcode = 'PT422';
  end if;
  v_url := i.wrapped_poster_url; v_style := i.wrapped_style;
  if p_fields ? 'poster_url' then
    v_url := nullif(btrim(p_fields ->> 'poster_url'), '');
    if v_url is not null and position('/instructor-photos/' || i.studio_id::text || '/' || i.id::text || '/' in v_url) = 0 then
      raise exception 'A poster is a file uploaded for this coach.' using errcode = 'PT422';
    end if;
  end if;
  if p_fields ? 'style' then
    v_style := nullif(btrim(p_fields ->> 'style'), '');
    if v_style is not null and v_style not in ('pink', 'silver') then
      raise exception 'The style is Pink or Silver.' using errcode = 'PT422';
    end if;
  end if;
  update instructors set wrapped_poster_url = v_url, wrapped_style = v_style where id = p_instructor_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (i.studio_id, auth.uid(), 'instructor.wrapped_image_set', 'instructors', p_instructor_id,
          jsonb_build_object('poster_url', i.wrapped_poster_url, 'style', i.wrapped_style),
          jsonb_build_object('poster_url', v_url, 'style', v_style));
  return jsonb_build_object('ok', true, 'old_poster_url', i.wrapped_poster_url);
end $$;

-- ---- 15. The extras, for the preview and for the member ----------------------------------------
create function wrapped_preview_extras(p_season_id uuid, p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager previews Wrapped' using errcode = 'PT403';
  end if;
  if not exists (select 1 from members m where m.id = p_member_id and m.studio_id = v_studio) then
    return null;
  end if;
  return wrapped_extras_run(v_studio, p_season_id, p_member_id);
end $$;

create function my_wrapped_extras(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_member uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  select m.id into v_member
    from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null
   order by m.created_at, m.id
   limit 1;
  if v_member is null then return null; end if;
  v_season := wrapped_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  if not coalesce(wrapped_eligible_run(p_studio_id, v_season, v_member), false) then return null; end if;
  return wrapped_extras_run(p_studio_id, v_season, v_member);
end $$;

-- ---- 16. The two templates ------------------------------------------------------------------------
-- wrapped_ready is the email. wrapped_ready_push is the push that goes with it:
-- its subject is the push's title and its body the push's message.
insert into notification_templates (key, subject, text_body, html_body, note) values
('wrapped_ready', '{first_name}, your {season_name} is here',
'Hi {first_name},

Your {season_name} is ready. You completed {classes} {classes_word} this season.

We put your season together for you: your classes, your coaches and your Day One number.

[Open my Wrapped]({wrapped_url}){button}

{studio_name}

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p><p>Your {season_name} is ready. You completed {classes} {classes_word} this season.</p><p>We put your season together for you: your classes, your coaches and your Day One number.</p><p><a href="{wrapped_url}">Open my Wrapped</a></p><p>{studio_name}</p><p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>',
'Decision 152. Once per member per season, when the studio publishes Wrapped. Eligible members with marketing consent only.'),
('wrapped_ready_push', 'Your {season_name} is here',
'{first_name}, you completed {classes} {classes_word} this season. Open your Wrapped.',
'<p>{first_name}, you completed {classes} {classes_word} this season. Open your Wrapped.</p>',
'Decision 152. The push sent with the Wrapped email. The subject is the push title, the body is the push message.');

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body_text, v.body_html
  from studios s
 cross join (values
  ('wrapped_ready', '{first_name}, your {season_name} is here!',
'Hi {first_name},

Your {season_name} is ready! You completed {classes} {classes_word} on the reformer this season, and every one of them counted.

We put your whole season together for you: your classes, your coaches and your Day One number.

[Open my Wrapped]({wrapped_url}){button}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'Hi {first_name},

Your {season_name} is ready! You completed {classes} {classes_word} on the reformer this season, and every one of them counted.

We put your whole season together for you: your classes, your coaches and your Day One number.

Open my Wrapped: {wrapped_url}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p>
<p>Your {season_name} is ready! You completed {classes} {classes_word} on the reformer this season, and every one of them counted.</p>
<p>We put your whole season together for you: your classes, your coaches and your Day One number.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{wrapped_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my Wrapped</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>'),
  ('wrapped_ready_push', 'Your {season_name} is here!🎀',
'{first_name}, you completed {classes} {classes_word} on the reformer this season. Tap to open your Wrapped.',
'{first_name}, you completed {classes} {classes_word} on the reformer this season. Tap to open your Wrapped.',
'<p>{first_name}, you completed {classes} {classes_word} on the reformer this season. Tap to open your Wrapped.</p>')
 ) as v (key, subject, body, body_text, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 17. Grants, by OID. Nothing here is reachable by anon. ---------------------------------------
do $$
declare f record; n int := 0;
        v_open text[] := array['wrapped_admin', 'wrapped_set_status', 'wrapped_send_test', 'wrapped_save_settings',
                               'wrapped_set_font', 'wrapped_set_coach_image', 'wrapped_preview_extras',
                               'my_wrapped_extras'];
        v_closed text[] := array['wrapped_targets_run', 'wrapped_message_run', 'wrapped_queue_run', 'wrapped_extras_run'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = any (v_open || v_closed)
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    if f.proname = any (v_open) then
      execute format('grant execute on function %s to authenticated, service_role', f.sig);
    else
      execute format('grant execute on function %s to service_role', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 12 then raise exception 'expected 12 functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 16 then raise exception 'signed-in people should reach exactly sixteen Wrapped functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
  if (select count(*) from notification_templates where key in ('wrapped_ready', 'wrapped_ready_push')) <> 2 then
    raise exception 'the two Wrapped templates are missing';
  end if;
end $$;
