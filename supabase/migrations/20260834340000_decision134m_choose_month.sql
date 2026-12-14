-- creates: creator_message_month_run(uuid, date, timestamptz)
-- re-issues: creator_message_context_run(uuid, timestamptz), creator_message_context(uuid), creator_message_save(uuid, uuid, jsonb), creator_message_send(uuid), creator_message_test(uuid), creator_message_history(uuid)
--
-- 422, Decision 134 (m) part 10 amended (Step 69a): staff choose the month in
-- Email creators. The choice lists only months open for booking with creator
-- seats left (this month and next); the default is next month when it is open
-- with seats, otherwise this month. {month}, {open_sessions} and {seats_left}
-- follow the chosen month; the send re-checks it and records it.
--
-- Re-issues are the live definitions from migration 421 (hosted drift in step
-- on 14 Dec 2026) with only the marked lines changed. No new cron job, no new
-- client grant beyond what 421 gave; anon stays exactly sixteen.

alter table creator_messages add column if not exists month date;

-- One month's values, or month null when it is not open with creator seats left.
create or replace function creator_message_month_run(p_campaign_id uuid, p_month date, p_now timestamptz default now())
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare
  c creator_campaigns%rowtype; v_tz text; v_fmt text; v_this date; v_month date; v_left int; v_lines jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then return jsonb_build_object('campaign_name', null, 'month', null); end if;
  select timezone into v_tz from studios where id = c.studio_id;
  v_fmt := coalesce((select time_format from studio_settings where studio_id = c.studio_id), '12h');
  v_this := date_trunc('month', (p_now at time zone v_tz))::date;
  v_month := date_trunc('month', p_month)::date;
  if c.status = 'open' and v_month in (v_this, (v_this + interval '1 month')::date) then
    v_left := coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = v_month),
                       c.monthly_cap, 24) - coalesce(creator_round_taken_run(c.id, v_month), 0);
    select jsonb_agg(to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon') || ', '
                     || fmt_clock(o.starts_at, v_tz, v_fmt) order by o.starts_at)
      into v_lines
      from class_occurrences o
     where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > p_now
       and date_trunc('month', o.starts_at at time zone v_tz)::date = v_month
       and o.capacity - o.booked_count > 0;
    if v_left > 0 and v_lines is not null then
      return jsonb_build_object(
        'campaign_name', c.name,
        'month', trim(to_char(v_month, 'FMMonth')),
        'month_start', v_month,
        'seats_left', v_left,
        'sessions', v_lines,
        'open_sessions', (select string_agg(x, E'\n') from jsonb_array_elements_text(v_lines) x));
    end if;
  end if;
  return jsonb_build_object('campaign_name', c.name, 'month', null, 'month_start', null,
                            'seats_left', 0, 'sessions', '[]'::jsonb, 'open_sessions', '');
end $fn$;

CREATE OR REPLACE FUNCTION public.creator_message_context_run(p_campaign_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c creator_campaigns%rowtype; v_tz text; v_fmt text; v_this date; v_month date; v_left int;
  v_lines jsonb; i int;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then return jsonb_build_object('campaign_name', null, 'month', null); end if;
  select timezone into v_tz from studios where id = c.studio_id;
  v_fmt := coalesce((select time_format from studio_settings where studio_id = c.studio_id), '12h');
  v_this := date_trunc('month', (p_now at time zone v_tz))::date;
  if c.status = 'open' then
    -- Decision 134 (m) part 10, amended (Step 69a): the default is next month
    -- when it is open with creator seats left, otherwise this month.
    for i in reverse 1..0 loop
      v_month := (v_this + make_interval(months => i))::date;
      v_left := coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = v_month),
                         c.monthly_cap, 24) - coalesce(creator_round_taken_run(c.id, v_month), 0);
      select jsonb_agg(to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon') || ', '
                       || fmt_clock(o.starts_at, v_tz, v_fmt) order by o.starts_at)
        into v_lines
        from class_occurrences o
       where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > p_now
         and date_trunc('month', o.starts_at at time zone v_tz)::date = v_month
         and o.capacity - o.booked_count > 0;
      if v_left > 0 and v_lines is not null then
        return jsonb_build_object(
          'campaign_name', c.name,
          'month', trim(to_char(v_month, 'FMMonth')),
          'month_start', v_month,
          'seats_left', v_left,
          'sessions', v_lines,
          'open_sessions', (select string_agg(x, E'\n') from jsonb_array_elements_text(v_lines) x));
      end if;
    end loop;
  end if;
  return jsonb_build_object('campaign_name', c.name, 'month', null, 'month_start', null,
                            'seats_left', 0, 'sessions', '[]'::jsonb, 'open_sessions', '');
end $function$;

CREATE OR REPLACE FUNCTION public.creator_message_context(p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c creator_campaigns%rowtype; v_tz text; v_this date;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = c.studio_id;
  v_this := date_trunc('month', (now() at time zone v_tz))::date;
  return creator_message_context_run(c.id, now()) || jsonb_build_object(
    'creator_link', member_portal_url(c.studio_id, '/creator?open=sessions'),
    'post_link', member_portal_url(c.studio_id, '/creator?open=post'),
    'insights_link', member_portal_url(c.studio_id, '/creator?open=insights'),
    'fix_link', member_portal_url(c.studio_id, '/creator?open=fix'),
    -- Step 69a: the Month choice, only months open with creator seats left.
    'months', (select coalesce(jsonb_agg(x.j order by x.i), '[]'::jsonb)
                 from (select i, creator_message_month_run(c.id, (v_this + make_interval(months => i))::date, now()) j
                         from generate_series(0, 1) i) x
                where x.j ->> 'month' is not null),
    'sends_today', (select count(*) from creator_messages cm
                     where cm.studio_id = c.studio_id and cm.status = 'sent'
                       and (cm.sent_at at time zone v_tz)::date = (now() at time zone v_tz)::date));
end $function$;

CREATE OR REPLACE FUNCTION public.creator_message_save(p_campaign_id uuid, p_id uuid, p_fields jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c creator_campaigns%rowtype; v_id uuid; v_aud text; v_ids uuid[]; v_push text; v_month date;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  v_aud := coalesce(nullif(p_fields ->> 'audience', ''), 'not_booked');
  if v_aud not in ('not_booked', 'booked', 'owing', 'everyone', 'ticked') then
    raise exception 'Choose who this goes to.' using errcode = 'PT400';
  end if;
  select coalesce(array_agg(x::uuid), '{}') into v_ids
    from jsonb_array_elements_text(coalesce(p_fields -> 'applicant_ids', '[]'::jsonb)) x;
  -- Only this campaign's applicants can ever be kept on a message.
  select coalesce(array_agg(a.id), '{}') into v_ids
    from creator_applicants a where a.campaign_id = c.id and a.id = any(v_ids);
  v_push := nullif(btrim(coalesce(p_fields ->> 'push_line', '')), '');
  -- Step 69a: the chosen month, kept as the first of the month (null = the default).
  v_month := date_trunc('month', nullif(p_fields ->> 'month', '')::date)::date;
  if length(coalesce(p_fields ->> 'subject', '')) > 200 then
    raise exception 'Keep the subject under 200 characters.' using errcode = 'PT400';
  end if;
  if length(coalesce(p_fields ->> 'body', '')) > 10000 then
    raise exception 'Keep the message under 10,000 characters.' using errcode = 'PT400';
  end if;
  if v_push is not null and length(v_push) > 140 then
    raise exception 'Keep the push line under 140 characters.' using errcode = 'PT400';
  end if;
  if p_id is null then
    insert into creator_messages (studio_id, campaign_id, subject, body, body_html, body_text,
                                  audience, applicant_ids, push_line, month, created_by)
    values (c.studio_id, c.id, coalesce(p_fields ->> 'subject', ''), coalesce(p_fields ->> 'body', ''),
            nullif(p_fields ->> 'body_html', ''), nullif(p_fields ->> 'body_text', ''),
            v_aud, v_ids, v_push, v_month, auth.uid())
    returning id into v_id;
  else
    update creator_messages
       set subject = coalesce(p_fields ->> 'subject', ''), body = coalesce(p_fields ->> 'body', ''),
           body_html = nullif(p_fields ->> 'body_html', ''), body_text = nullif(p_fields ->> 'body_text', ''),
           audience = v_aud, applicant_ids = v_ids, push_line = v_push, month = v_month, updated_at = now()
     where id = p_id and campaign_id = c.id and status = 'draft'
    returning id into v_id;
    if v_id is null then raise exception 'That draft is no longer there.' using errcode = 'PT409'; end if;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_message_send(p_message_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  m creator_messages%rowtype; c creator_campaigns%rowtype; s studios%rowtype; ctx jsonb; r record;
  a creator_applicants%rowtype; v_today_sends int; v_vals jsonb; v_link text; v_token text; v_nid uuid;
  v_sent int := 0; v_skipped int := 0; v_unsub int := 0; v_today int := 0; v_push int := 0; v_reason text;
begin
  select * into m from creator_messages where id = p_message_id for update;
  if not found then raise exception 'That draft is no longer there.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(m.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if m.status <> 'draft' then raise exception 'This message has already been sent.' using errcode = 'PT409'; end if;
  if nullif(btrim(m.subject), '') is null or nullif(btrim(m.body), '') is null then
    raise exception 'A message needs a subject and a body.' using errcode = 'PT400';
  end if;
  if nullif(m.body_html, '') is null or nullif(m.body_text, '') is null then
    raise exception 'Save the draft first.' using errcode = 'PT400';
  end if;
  select * into c from creator_campaigns where id = m.campaign_id;
  select * into s from studios where id = m.studio_id;
  if c.status = 'closed' then raise exception 'This campaign is closed.' using errcode = 'PT409'; end if;
  if not coalesce(studio_template_enabled(m.studio_id, 'creator_message'), true) then
    raise exception 'Creator emails are switched off on the Templates page.' using errcode = 'PT409';
  end if;

  select count(*) into v_today_sends from creator_messages cm
   where cm.studio_id = m.studio_id and cm.status = 'sent'
     and (cm.sent_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date;
  if v_today_sends >= 3 then
    raise exception 'Three creator emails have gone out today. The next one can go tomorrow.' using errcode = 'PT409';
  end if;

  -- Step 69a: the chosen month (or the default), checked again at send time.
  ctx := case when m.month is null then creator_message_context_run(c.id, now())
              else creator_message_month_run(c.id, m.month, now()) end;
  if ctx ->> 'month' is null then
    if m.month is not null and (creator_message_context_run(c.id, now()) ->> 'month') is not null then
      raise exception 'There are no creator seats left for %. Choose another month.',
        trim(to_char(m.month, 'FMMonth')) using errcode = 'PT409';
    end if;
    raise exception 'No creator sessions are open for booking.' using errcode = 'PT409';
  end if;
  if m.body_html like '%{open_sessions}%' or m.body_text like '%{open_sessions}%' then
    raise exception 'Save the draft first.' using errcode = 'PT400';
  end if;

  for r in select * from creator_message_audience_run(c.id, m.audience, m.applicant_ids) order by first_name loop
    v_reason := case when r.emails_off then 'unsubscribed' when r.emailed_today then 'already_today' end;
    if v_reason is null and not coalesce(notification_wanted(r.member_id, 'creator_message'), true) then
      v_reason := 'switched_off';
    end if;
    if v_reason is not null then
      insert into creator_message_recipients (message_id, applicant_id, studio_id, skipped)
      values (m.id, r.applicant_id, m.studio_id, v_reason) on conflict do nothing;
      v_skipped := v_skipped + 1;
      if v_reason = 'unsubscribed' then v_unsub := v_unsub + 1; end if;
      if v_reason = 'already_today' then v_today := v_today + 1; end if;
      continue;
    end if;
    select * into a from creator_applicants where id = r.applicant_id;
    -- Part 12: a creator who has never signed in goes through the invitation's
    -- own sign-in step (a personal link), then lands on the session list.
    if r.has_login then
      v_link := member_portal_url(m.studio_id, '/creator?open=sessions');
    else
      v_token := encode(gen_random_bytes(24), 'hex');
      insert into creator_invite_tokens (token_sha256, applicant_id, studio_id)
      values (encode(digest(v_token, 'sha256'), 'hex'), a.id, a.studio_id);
      v_link := member_portal_url(m.studio_id, '/creator/' || v_token || '?open=sessions');
    end if;
    v_vals := jsonb_build_object(
      'first_name', coalesce(nullif(btrim(r.first_name), ''), 'there'),
      'campaign_name', c.name,
      'month', coalesce(ctx ->> 'month', ''),
      'seats_left', coalesce(ctx ->> 'seats_left', ''),
      'creator_link', v_link,
      'post_link', member_portal_url(m.studio_id, '/creator?open=post'),
      'insights_link', member_portal_url(m.studio_id, '/creator?open=insights'),
      'fix_link', member_portal_url(m.studio_id, '/creator?open=fix'));
    insert into notifications (studio_id, recipient_type, member_id, template_key, channel, payload,
                               dedupe_key, scheduled_for, status)
    values (m.studio_id, 'member', r.member_id, 'creator_message', 'email',
            jsonb_build_object(
              'subject', creator_message_fill_run(m.subject, v_vals, false),
              'body', creator_message_fill_run(m.body_text, v_vals, false),
              'body_html', creator_message_fill_run(m.body_html, v_vals, true),
              'campaign_name', c.name,
              'studio_name', s.name,
              'message_id', m.id,
              'url', v_link,
              'push_body', m.push_line,
              'unsubscribe_url', member_portal_url(m.studio_id, '/unsubscribe/' || a.unsubscribe_token)),
            'creator_message:' || m.id || ':' || a.id, now(), 'scheduled')
    on conflict (dedupe_key) do nothing
    returning id into v_nid;
    if v_nid is null then continue; end if;
    insert into creator_message_recipients (message_id, applicant_id, studio_id, notification_id)
    values (m.id, a.id, m.studio_id, v_nid) on conflict do nothing;
    v_sent := v_sent + 1;
    -- Part 17: the optional push, only where a device exists.
    if m.push_line is not null and r.has_app then
      perform push_enqueue_run(m.studio_id, v_nid, 'creator_message', r.member_id, null,
                               jsonb_build_object('push_body', m.push_line, 'url',
                                 member_portal_url(m.studio_id, '/creator?open=sessions')),
                               'creator_message:' || m.id || ':' || a.id, now());
      v_push := v_push + 1;
    end if;
  end loop;

  if v_sent = 0 then
    raise exception 'Nobody in this group can be emailed right now.' using errcode = 'PT409';
  end if;
  update creator_messages
     set status = 'sent', sent_at = now(), sent_by = auth.uid(), recipient_count = v_sent,
         month = (ctx ->> 'month_start')::date,
         skipped_count = v_skipped, updated_at = now()
   where id = m.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (m.studio_id, auth.uid(), 'creator.message_sent', 'creator_messages', m.id,
          jsonb_build_object('campaign_id', c.id, 'audience', m.audience, 'subject', m.subject,
                             'sent', v_sent, 'skipped', v_skipped, 'unsubscribed', v_unsub,
                             'already_today', v_today, 'push', v_push, 'month', ctx ->> 'month_start'));
  return jsonb_build_object('ok', true, 'sent', v_sent, 'skipped', v_skipped, 'unsubscribed', v_unsub,
                            'already_today', v_today, 'push', v_push);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_message_test(p_message_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m creator_messages%rowtype; c creator_campaigns%rowtype; s studios%rowtype; ctx jsonb;
        v_email text; v_vals jsonb; v_first text;
begin
  select * into m from creator_messages where id = p_message_id;
  if not found then raise exception 'That draft is no longer there.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(m.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if nullif(m.body_html, '') is null or nullif(m.body_text, '') is null then
    raise exception 'Save the draft first.' using errcode = 'PT400';
  end if;
  select * into c from creator_campaigns where id = m.campaign_id;
  select * into s from studios where id = m.studio_id;
  select pr.email into v_email
    from studio_staff ss join profiles pr on pr.id = ss.user_id
   where ss.user_id = auth.uid() and ss.studio_id = m.studio_id limit 1;
  if nullif(v_email, '') is null then
    raise exception 'There is no staff email to send the test to.' using errcode = 'PT404';
  end if;
  -- Step 69a: the chosen month (or the default).
  ctx := case when m.month is null then creator_message_context_run(c.id, now())
              else creator_message_month_run(c.id, m.month, now()) end;
  select x.first_name into v_first
    from creator_message_audience_run(c.id, m.audience, m.applicant_ids) x
   where not x.emails_off order by x.first_name limit 1;
  v_vals := jsonb_build_object(
    'first_name', coalesce(nullif(btrim(v_first), ''), 'there'),
    'campaign_name', c.name,
    'month', coalesce(ctx ->> 'month', ''),
    'seats_left', coalesce(ctx ->> 'seats_left', ''),
    'creator_link', member_portal_url(m.studio_id, '/creator?open=sessions'),
    'post_link', member_portal_url(m.studio_id, '/creator?open=post'),
    'insights_link', member_portal_url(m.studio_id, '/creator?open=insights'),
    'fix_link', member_portal_url(m.studio_id, '/creator?open=fix'));
  insert into notifications (studio_id, recipient_type, member_id, template_key, channel, payload,
                             dedupe_key, scheduled_for, status)
  values (m.studio_id, 'member', null, 'creator_message', 'email',
          jsonb_build_object(
            'to_email', v_email,
            'subject', '[Test] ' || creator_message_fill_run(m.subject, v_vals, false),
            'body', creator_message_fill_run(m.body_text, v_vals, false),
            'body_html', creator_message_fill_run(m.body_html, v_vals, true),
            'campaign_name', c.name,
            'studio_name', s.name,
            'unsubscribe_url', member_portal_url(m.studio_id, '/unsubscribe/preview')),
          'creator_message_test:' || m.id || ':' || gen_random_uuid(), now(), 'scheduled');
  return jsonb_build_object('ok', true, 'sentence', 'Sent a test to ' || v_email || '.');
end $function$;

CREATE OR REPLACE FUNCTION public.creator_message_history(p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c creator_campaigns%rowtype;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  return jsonb_build_object(
    'drafts', (select coalesce(jsonb_agg(jsonb_build_object(
                 'id', m.id, 'subject', m.subject, 'body', m.body, 'audience', m.audience,
                 'applicant_ids', to_jsonb(m.applicant_ids), 'push_line', m.push_line, 'month', m.month,
                 'updated_at', m.updated_at) order by m.updated_at desc), '[]'::jsonb)
                 from creator_messages m where m.campaign_id = c.id and m.status = 'draft'),
    'sent', (select coalesce(jsonb_agg(jsonb_build_object(
               'id', m.id, 'subject', m.subject, 'body', m.body, 'audience', m.audience,
               'push_line', m.push_line, 'month', m.month, 'sent_at', m.sent_at,
               'sent', m.recipient_count, 'skipped', m.skipped_count,
               'delivered', (select count(*) from creator_message_recipients r
                               join notifications n on n.id = r.notification_id
                              where r.message_id = m.id and n.delivered_at is not null),
               'failed', (select count(*) from creator_message_recipients r
                            join notifications n on n.id = r.notification_id
                           where r.message_id = m.id and (n.failed_at is not null or n.bounced_at is not null))
               ) order by m.sent_at desc), '[]'::jsonb)
               from creator_messages m where m.campaign_id = c.id and m.status = 'sent'));
end $function$;

-- ---------------------------------------------------------------------------
-- Grants: the new internal function closed; the re-issued ones keep theirs.
-- ---------------------------------------------------------------------------
revoke execute on function creator_message_month_run(uuid, date, timestamptz) from public, anon, authenticated;
grant execute on function creator_message_month_run(uuid, date, timestamptz) to service_role;

do $$
declare f text; n int;
begin
  foreach f in array array['creator_message_month_run(uuid,date,timestamptz)', 'creator_message_context_run(uuid,timestamptz)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then
      raise exception '% is reachable by a client role', f;
    end if;
  end loop;
  foreach f in array array['creator_message_context(uuid)', 'creator_message_save(uuid,uuid,jsonb)', 'creator_message_send(uuid)',
                           'creator_message_test(uuid)', 'creator_message_history(uuid)'] loop
    if has_function_privilege('anon', f, 'execute') then raise exception '% is anon-callable', f; end if;
    if not has_function_privilege('authenticated', f, 'execute') then raise exception '% lost its authenticated grant', f; end if;
  end loop;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
end $$;
