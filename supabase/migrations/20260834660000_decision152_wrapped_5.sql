-- creates: wrapped_offer_line_run(uuid), wrapped_offer_members_run(uuid, uuid)
-- re-issues: wrapped_queue_run(uuid, boolean), wrapped_send_test(uuid)
-- =============================================================================
-- Decision 152, build 5 of 8: Wrapped, the email lines.
--
-- The share images are app code only. This migration carries the two email
-- points: a member with exactly 1 class gets the new template
-- wrapped_ready_first, and both emails carry {offer_line}, filled only for a
-- member who will see the offer ticket when they open their Wrapped.
--
-- Two functions from build 4 are re-issued (approved by Deanna, 23 Dec 2026):
-- wrapped_queue_run and wrapped_send_test, each word for word from migration
-- 453 plus the lines marked "Build 5". create or replace keeps their grants
-- (service_role only, and authenticated plus service_role); the block at the
-- end asserts it. Two closed helpers are added. No other function, no table,
-- no column, no job. Nothing is added to anon (still exactly sixteen).
-- Nothing here publishes a season or sends anything.
-- =============================================================================

-- ---- 1. The offer sentence for a season ---------------------------------------------
-- The season's own percent and hours. Empty when the season has no offer set
-- (the same three conditions my_wrapped_open starts an offer on).
create function wrapped_offer_line_run(p_season_id uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce((
    select 'A Wrapped-only ' || ws.offer_pct::text || '% off is waiting inside. It starts the moment you open it and lasts '
           || ws.offer_hours::text || case when ws.offer_hours = 1 then ' hour.' else ' hours.' end
      from wrapped_seasons ws
     where ws.id = p_season_id
       and coalesce(ws.offer_pct, 0) between 1 and 100
       and coalesce(ws.offer_hours, 0) >= 1
       and exists (select 1 from membership_plans mp
                    where mp.studio_id = ws.studio_id and mp.status = 'active'
                      and mp.id = any (coalesce(ws.offer_plan_ids, '{}'::uuid[])))), '');
$$;

-- ---- 2. Who will see the offer ticket when they open their Wrapped -------------------
-- The page's own rule (lib/wrapped-slides.mjs, wrappedEnding): exactly 1 class,
-- no active paid plan, or a paid plan ending within 14 days of the season end
-- that does not renew by itself. Only while the season has an offer set and
-- that member's offer has not started. Pure: it reads and returns.
create function wrapped_offer_members_run(p_studio_id uuid, p_season_id uuid)
returns table (member_id uuid)
language sql stable security definer set search_path = public as $$
  select r.member_id
    from wrapped_seasons ws
   cross join lateral wrapped_member_rows_run(p_studio_id, p_season_id, now()) r
   where ws.id = p_season_id and ws.studio_id = p_studio_id
     and coalesce(wrapped_offer_line_run(ws.id), '') <> ''
     and not exists (select 1 from wrapped_offers x where x.season_id = ws.id and x.member_id = r.member_id)
     and (coalesce(r.classes, 0) < 2
          or r.paid_plan_name is null
          or (r.paid_plan_ends is not null and r.paid_plan_ends <= ws.ends_on + 14
              and not coalesce((wrapped_extras_run(p_studio_id, p_season_id, r.member_id) ->> 'plan_renews')::boolean, false)))
   order by r.member_id;
$$;

-- ---- 3. Queue the email and the push (re-issued from migration 453) -------------------
create or replace function wrapped_queue_run(p_season_id uuid, p_resume boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare ws wrapped_seasons%rowtype; s studios%rowtype; r record; ch text; v_ok boolean;
        v_dedupe text; v_nid uuid; v_tok jsonb; v_title text; v_body text; k text;
        v_psub text; v_pbody text; v_push_on boolean; v_url text;
        n_email int := 0; n_push int := 0;
        v_offer_line text; v_offer_ids uuid[];
begin
  select * into ws from wrapped_seasons where id = p_season_id;
  if not found then return null; end if;
  select * into s from studios where id = ws.studio_id;
  select m.subject, m.body into v_psub, v_pbody from wrapped_message_run(ws.studio_id, 'wrapped_ready_push') m;
  v_push_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_ready_push'), true)
               and nullif(btrim(coalesce(v_psub, '')), '') is not null;
  v_url := member_portal_url(ws.studio_id, '/wrapped');
  -- Build 5: the offer sentence, and who will see the offer ticket on opening.
  v_offer_line := coalesce(wrapped_offer_line_run(ws.id), '');
  v_offer_ids := coalesce(array(select o.member_id from wrapped_offer_members_run(ws.studio_id, ws.id) o), '{}'::uuid[]);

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
        -- Build 5: exactly 1 class gets the first-class email; the offer line
        -- is empty for everyone who will not see the ticket.
        v_nid := queue_notification(ws.studio_id, r.member_id,
                   case when r.classes = 1 then 'wrapped_ready_first' else 'wrapped_ready' end,
                   v_tok || jsonb_build_object(
                     'wrapped_url', v_url,
                     'offer_line', case when r.member_id = any (v_offer_ids) then v_offer_line else '' end,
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

-- ---- 4. The test email (re-issued from migration 453) ----------------------------------
-- Build 5: the sender's own count picks the template, and the offer line is
-- shown whenever the season has an offer set, so its wording can be read.
create or replace function wrapped_send_test(p_season_id uuid)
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
  values (v_studio, 'member', null,
          case when v_classes = 1 then 'wrapped_ready_first' else 'wrapped_ready' end, 'email',
          jsonb_build_object(
            'to_email', v_email, 'first_name', coalesce(nullif(v_fname, ''), 'there'),
            'studio_name', s.name, 'season_name', ws.name,
            'classes', v_classes::text, 'classes_word', case when v_classes = 1 then 'class' else 'classes' end,
            'wrapped_url', member_portal_url(v_studio, '/wrapped'),
            'offer_line', coalesce(wrapped_offer_line_run(p_season_id), ''),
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
  return jsonb_build_object('ok', true, 'to_email', v_email, 'classes', v_classes, 'sample', v_sample,
                            'offer_line', coalesce(wrapped_offer_line_run(p_season_id), '') <> '');
end $$;

-- ---- 5. The first-class template, and {offer_line} in both ----------------------------
-- The offer line sits just above the button. With no offer it is empty and the
-- renderer closes the gap (an empty paragraph and a run of blank lines go).
insert into notification_templates (key, subject, text_body, html_body, note) values
('wrapped_ready_first', '{first_name}, your {season_name} is here',
'Hi {first_name},

Your {season_name} is ready. You took your first class this season.

We put your season together for you: your classes, your coaches and your Day One number.

{offer_line}

[Open my Wrapped]({wrapped_url}){button}

{studio_name}

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p><p>Your {season_name} is ready. You took your first class this season.</p><p>We put your season together for you: your classes, your coaches and your Day One number.</p><p>{offer_line}</p><p><a href="{wrapped_url}">Open my Wrapped</a></p><p>{studio_name}</p><p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>',
'Decision 152. Sent in place of wrapped_ready to a member with exactly 1 class in the season. Eligible members with marketing consent only.');

-- The shared wrapped_ready gains the offer paragraph. Only the build 4 wording
-- is touched: the where clause names its exact sentences.
update notification_templates
   set text_body = replace(text_body,
         E'your Day One number.\n\n[Open my Wrapped]',
         E'your Day One number.\n\n{offer_line}\n\n[Open my Wrapped]'),
       html_body = replace(html_body,
         'your Day One number.</p><p><a href="{wrapped_url}">',
         'your Day One number.</p><p>{offer_line}</p><p><a href="{wrapped_url}">')
 where key = 'wrapped_ready'
   and position('{offer_line}' in text_body) = 0
   and position(E'your Day One number.\n\n[Open my Wrapped]' in text_body) > 0
   and position('your Day One number.</p><p><a href="{wrapped_url}">' in html_body) > 0;

-- ---- 6. Reform's own wording ---------------------------------------------------------------
-- Its wrapped_ready keeps every word of build 4 and gains the offer paragraph
-- (only while it still holds the build 4 wording). Its wrapped_ready_first is
-- the same email with the first-class sentence.
update notification_templates_overrides o
   set body = replace(o.body,
         E'your Day One number.\n\n[Open my Wrapped]',
         E'your Day One number.\n\n{offer_line}\n\n[Open my Wrapped]'),
       body_text = replace(o.body_text,
         E'your Day One number.\n\nOpen my Wrapped:',
         E'your Day One number.\n\n{offer_line}\n\nOpen my Wrapped:'),
       body_html = replace(o.body_html,
         E'your Day One number.</p>\n<table',
         E'your Day One number.</p>\n<p>{offer_line}</p>\n<table')
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective' and o.key = 'wrapped_ready'
   and position('{offer_line}' in o.body) = 0
   and position(E'your Day One number.\n\n[Open my Wrapped]' in o.body) > 0
   and position(E'your Day One number.\n\nOpen my Wrapped:' in o.body_text) > 0
   and position(E'your Day One number.</p>\n<table' in o.body_html) > 0;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body_text, v.body_html
  from studios s
 cross join (values
  ('wrapped_ready_first', '{first_name}, your {season_name} is here!',
'Hi {first_name},

Your {season_name} is ready! You took your first class on the reformer this season.

We put your whole season together for you: your classes, your coaches and your Day One number.

{offer_line}

[Open my Wrapped]({wrapped_url}){button}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'Hi {first_name},

Your {season_name} is ready! You took your first class on the reformer this season.

We put your whole season together for you: your classes, your coaches and your Day One number.

{offer_line}

Open my Wrapped: {wrapped_url}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p>
<p>Your {season_name} is ready! You took your first class on the reformer this season.</p>
<p>We put your whole season together for you: your classes, your coaches and your Day One number.</p>
<p>{offer_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{wrapped_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my Wrapped</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>')
 ) as v (key, subject, body, body_text, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 7. Grants, by OID, and what must be true afterwards ------------------------------------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('wrapped_offer_line_run', 'wrapped_offer_members_run')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'expected 2 new functions, found %', n; end if;

  -- the two re-issued functions keep exactly the grants build 4 gave them
  if has_function_privilege('anon', 'wrapped_queue_run(uuid, boolean)', 'execute')
     or has_function_privilege('authenticated', 'wrapped_queue_run(uuid, boolean)', 'execute')
     or not has_function_privilege('service_role', 'wrapped_queue_run(uuid, boolean)', 'execute') then
    raise exception 'wrapped_queue_run must stay closed to client roles';
  end if;
  if has_function_privilege('anon', 'wrapped_send_test(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'wrapped_send_test(uuid)', 'execute') then
    raise exception 'wrapped_send_test must stay open to signed-in people only';
  end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 16 then raise exception 'signed-in people should reach exactly sixteen Wrapped functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;

  if (select count(*) from notification_templates
       where key in ('wrapped_ready', 'wrapped_ready_first')
         and position('{offer_line}' in text_body) > 0 and position('{offer_line}' in html_body) > 0) <> 2 then
    raise exception 'both Wrapped emails must carry {offer_line}';
  end if;
  -- where Reform exists, both of its emails carry the line in all three parts
  if exists (select 1 from studios where slug = 'reformcollective')
     and (select count(*) from notification_templates_overrides o join studios s on s.id = o.studio_id
           where s.slug = 'reformcollective' and o.key in ('wrapped_ready', 'wrapped_ready_first')
             and position('{offer_line}' in o.body) > 0 and position('{offer_line}' in o.body_text) > 0
             and position('{offer_line}' in o.body_html) > 0) <> 2 then
    raise exception 'Reform''s two Wrapped emails must carry {offer_line}';
  end if;
end $$;
