-- creates: creator_owes_run(uuid, timestamptz), creator_last_reminded_run(uuid), creator_reminded_today_run(uuid, timestamptz), creator_reminder_state(uuid), creator_remind(uuid, uuid[]), creator_message_context_run(uuid, timestamptz), creator_message_audience_run(uuid, text, uuid[]), creator_message_audience(uuid, text, uuid[]), creator_message_context(uuid), creator_message_save(uuid, uuid, jsonb), creator_message_fill_run(text, jsonb, boolean), creator_message_send(uuid), creator_message_test(uuid), creator_message_history(uuid)
-- re-issues: sweep_creator_reminders(timestamptz), creator_request_fix(uuid, text, text), template_sample_context(uuid, text, text), push_templates(), unsubscribe_marketing(uuid)
--
-- 421, Decisions 134 (l) and 134 (m): staff can remind creators to submit, and
-- can email creators from the Creators page.
--
-- (l) creator_remind sends the existing reminder that fits what a creator owes
-- (fix, post or insights), one a day counting the automatic ones; the links
-- open the creator page at the form (/creator?open=...); the reminder wording
-- reads "was due" after the due day by token.
-- (m) creator_messages: a staff-written programme email to campaign applicants
-- only, with its own audience function, its own opt-out kept on the
-- application (the existing one-tap unsubscribe link), limits and history.
--
-- Re-issues are the live definitions (hosted drift in step on 14 Dec 2026,
-- after migration 420) with only the marked lines changed. No new cron job. No
-- new pre-login surface: anon stays exactly sixteen.

-- ---------------------------------------------------------------------------
-- Columns and tables
-- ---------------------------------------------------------------------------
alter table creator_applicants
  add column if not exists emails_off_at timestamptz,
  add column if not exists unsubscribe_token uuid not null default gen_random_uuid();
create unique index if not exists creator_applicants_unsubscribe_token_key
  on creator_applicants (unsubscribe_token);

create table creator_messages (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references studios(id) on delete cascade,
  campaign_id uuid not null references creator_campaigns(id) on delete cascade,
  status text not null default 'draft' check (status in ('draft', 'sent')),
  subject text not null default '',
  body text not null default '',
  body_html text,
  body_text text,
  audience text not null default 'not_booked'
    check (audience in ('not_booked', 'booked', 'owing', 'everyone', 'ticked')),
  applicant_ids uuid[] not null default '{}',
  push_line text,
  recipient_count integer not null default 0,
  skipped_count integer not null default 0,
  sent_at timestamptz,
  sent_by uuid,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index creator_messages_campaign_idx on creator_messages (campaign_id, status, sent_at desc);

create table creator_message_recipients (
  message_id uuid not null references creator_messages(id) on delete cascade,
  applicant_id uuid not null references creator_applicants(id) on delete cascade,
  studio_id uuid not null references studios(id) on delete cascade,
  notification_id uuid references notifications(id) on delete set null,
  skipped text,
  created_at timestamptz not null default now(),
  primary key (message_id, applicant_id)
);
create index creator_message_recipients_applicant_idx on creator_message_recipients (applicant_id, created_at desc);

alter table creator_messages enable row level security;
alter table creator_message_recipients enable row level security;
create policy creator_messages_manager_read on creator_messages
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
create policy creator_message_recipients_manager_read on creator_message_recipients
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
revoke all on creator_messages, creator_message_recipients from public, anon, authenticated;
grant select on creator_messages, creator_message_recipients to authenticated;
grant all on creator_messages, creator_message_recipients to service_role;

-- ---------------------------------------------------------------------------
-- What a creator owes: fix, post, insights or nothing
-- ---------------------------------------------------------------------------
create or replace function creator_owes_run(p_applicant_id uuid, p_now timestamptz default now())
returns text
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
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
                and d.updated_at <= d.fix_requested_at) then
    return 'fix';
  end if;
  return case when v_status in ('attended', 'post_due', 'overdue_post') then 'post'
              when v_status in ('posted', 'insights_due', 'overdue_insights') then 'insights' end;
end $fn$;

-- The reminders a creator has had: the automatic ones and the ones sent by hand.
create or replace function creator_last_reminded_run(p_applicant_id uuid)
returns timestamptz
language sql
stable security definer
set search_path to 'public'
as $fn$
  select max(coalesce(n.sent_at, n.scheduled_for))
    from creator_applicants a
    join notifications n on n.member_id = a.member_id and n.studio_id = a.studio_id
   where a.id = p_applicant_id and a.member_id is not null
     and n.status <> 'cancelled' and n.scheduled_for <= now()
     and (n.template_key in ('creator_post_reminder', 'creator_insights_reminder')
          or (n.template_key = 'creator_fix_requested' and coalesce((n.payload ->> 'manual')::boolean, false)))
$fn$;

create or replace function creator_reminded_today_run(p_applicant_id uuid, p_now timestamptz default now())
returns boolean
language sql
stable security definer
set search_path to 'public'
as $fn$
  select coalesce(exists (
    select 1
      from creator_applicants a
      join studios s on s.id = a.studio_id
      join notifications n on n.member_id = a.member_id and n.studio_id = a.studio_id
     where a.id = p_applicant_id and a.member_id is not null
       and n.status <> 'cancelled'
       and (n.scheduled_for at time zone s.timezone)::date = (p_now at time zone s.timezone)::date
       and (n.template_key in ('creator_post_reminder', 'creator_insights_reminder')
            or (n.template_key = 'creator_fix_requested' and coalesce((n.payload ->> 'manual')::boolean, false)))), false)
$fn$;

-- ---------------------------------------------------------------------------
-- creator_reminder_state: who owes what, and when each was last reminded
-- ---------------------------------------------------------------------------
create or replace function creator_reminder_state(p_campaign_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare c creator_campaigns%rowtype; v_rows jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', x.id, 'owes', x.owes, 'last_reminded_at', x.last_at, 'reminded_today', x.today)), '[]'::jsonb)
    into v_rows
    from (select a.id, creator_owes_run(a.id, now()) owes, creator_last_reminded_run(a.id) last_at,
                 creator_reminded_today_run(a.id, now()) today
            from creator_applicants a
           where a.campaign_id = c.id and a.member_id is not null) x
   where x.owes is not null or x.last_at is not null;
  return jsonb_build_object(
    'rows', v_rows,
    'owing', (select count(*) from jsonb_array_elements(v_rows) e where e ->> 'owes' is not null),
    'already_today', (select count(*) from jsonb_array_elements(v_rows) e
                       where e ->> 'owes' is not null and (e ->> 'reminded_today')::boolean));
end $fn$;

-- ---------------------------------------------------------------------------
-- creator_remind: the reminder that fits what each creator owes, sent by hand
-- ---------------------------------------------------------------------------
create or replace function creator_remind(p_campaign_id uuid, p_applicant_ids uuid[] default null)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  c creator_campaigns%rowtype; a creator_applicants%rowtype; d creator_deliverables%rowtype;
  pr jsonb; v_owes text; v_today date; v_due date; v_when text; v_day text; v_verb text; v_past boolean;
  v_nid uuid; v_step text; v_tz text;
  v_sent int := 0; v_already int := 0; v_nothing int := 0; v_off int := 0; v_ids uuid[] := '{}';
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = c.studio_id;
  v_today := (now() at time zone v_tz)::date;

  for a in select * from creator_applicants
            where campaign_id = c.id and (p_applicant_ids is null or id = any(p_applicant_ids))
            order by created_at for update loop
    v_owes := creator_owes_run(a.id, now());
    if v_owes is null then v_nothing := v_nothing + 1; continue; end if;
    if coalesce(creator_reminded_today_run(a.id, now()), false) then v_already := v_already + 1; continue; end if;
    pr := creator_progress_run(a.id, now());
    v_nid := null;
    if v_owes = 'fix' then
      select * into d from creator_deliverables
       where applicant_id = a.id and fix_requested_at is not null and updated_at <= fix_requested_at
       order by (kind = 'post') desc limit 1;
      v_step := case d.kind when 'post' then 'post' else 'insights' end;
      v_nid := queue_notification(a.studio_id, a.member_id, 'creator_fix_requested',
        jsonb_build_object(
          'step_name', v_step,
          'fix_note_text', d.fix_note,
          'fix_note_html', message_paragraphs_html(d.fix_note),
          'selection_date', to_char((pr ->> 'selection_date')::date, 'FMDay FMDD FMMonth'),
          'creator_url', member_portal_url(a.studio_id, '/creator?open=fix'),
          'url', member_portal_url(a.studio_id, '/creator?open=fix'),
          'manual', true,
          'push_body', 'The studio asked for a small fix to your ' || v_step || '.'),
        'creator_manual_reminder:' || a.id || ':' || v_today);
    else
      v_due := (pr ->> (v_owes || '_due'))::date;
      v_day := to_char(v_due, 'FMDay FMDD FMMonth');
      v_past := v_due < v_today;
      v_when := case when v_due = v_today then 'today' else 'on ' || v_day end;
      v_verb := case when v_owes = 'post' then case when v_past then 'was due ' else 'is due ' end
                     else case when v_past then 'were due ' else 'are due ' end end;
      v_nid := queue_notification(a.studio_id, a.member_id, 'creator_' || v_owes || '_reminder',
        jsonb_build_object(
          'due_when', v_when,
          'due_date', v_day,
          'due_phrase', case when v_past then 'was due ' else 'is due ' end || v_when,
          'insights_due_phrase', case when v_past then 'were due ' else 'are due ' end || v_when,
          'deliverables_line', creator_deliverables_line(c.deliverables),
          'creator_url', member_portal_url(a.studio_id, '/creator?open=' || v_owes),
          'url', member_portal_url(a.studio_id, '/creator?open=' || v_owes),
          'manual', true,
          'push_body', case v_owes when 'post' then 'Your post ' else 'Your insights ' end || v_verb || v_when || '.'),
        'creator_manual_reminder:' || a.id || ':' || v_today);
    end if;
    if v_nid is null then v_off := v_off + 1; continue; end if;
    v_sent := v_sent + 1;
    v_ids := v_ids || a.id;
  end loop;

  if v_sent > 0 then
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (c.studio_id, auth.uid(), 'creator.reminder_sent', 'creator_campaigns', c.id,
            jsonb_build_object('applicants', to_jsonb(v_ids), 'sent', v_sent, 'already_today', v_already,
                               'all', p_applicant_ids is null));
  end if;
  return jsonb_build_object('ok', true, 'sent', v_sent, 'already_today', v_already,
                            'nothing_owed', v_nothing, 'switched_off', v_off);
end $fn$;

-- ---------------------------------------------------------------------------
-- The month a staff-written email talks about: the earliest month open for
-- booking that has creator seats left, with its sessions.
-- ---------------------------------------------------------------------------
create or replace function creator_message_context_run(p_campaign_id uuid, p_now timestamptz default now())
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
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
    for i in 0..1 loop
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
end $fn$;

-- ---------------------------------------------------------------------------
-- The audience of a staff-written email. Applicants of this campaign only.
-- ---------------------------------------------------------------------------
create or replace function creator_message_audience_run(p_campaign_id uuid, p_audience text, p_ids uuid[])
returns table (applicant_id uuid, member_id uuid, first_name text, has_login boolean,
               emails_off boolean, emailed_today boolean, free_used boolean, has_app boolean)
language sql
stable security definer
set search_path to 'public'
as $fn$
  with base as (
    select a.id, a.member_id, a.decision, a.emails_off_at, a.studio_id, m.first_name, m.user_id,
           coalesce((select ms.credits_remaining from memberships ms
                      where ms.id = a.tryout_membership_id and ms.status in ('active', 'trialing')
                        and (ms.expires_on is null or ms.expires_on >= studio_today(a.studio_id))), 0) as credits,
           exists (select 1 from bookings b
                     join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
                    where b.member_id = a.member_id and b.status in ('booked', 'pending_payment', 'waitlisted')
                      and o.starts_at > now()) as upcoming,
           (select s.timezone from studios s where s.id = a.studio_id) as tz
      from creator_applicants a
      join members m on m.id = a.member_id and m.deleted_at is null
     where a.campaign_id = p_campaign_id and a.invited_at is not null
       and nullif(btrim(coalesce(m.email, '')), '') is not null
  )
  select b.id, b.member_id, b.first_name, b.user_id is not null,
         b.emails_off_at is not null,
         exists (select 1 from creator_message_recipients r
                   join creator_messages cm on cm.id = r.message_id
                  where r.applicant_id = b.id and r.notification_id is not null and cm.status = 'sent'
                    and (cm.sent_at at time zone b.tz)::date = (now() at time zone b.tz)::date),
         (b.credits <= 0 and not b.upcoming),
         coalesce(b.user_id is not null and exists (select 1 from device_tokens t
                    where t.user_id = b.user_id and t.studio_id = b.studio_id and t.revoked_at is null), false)
    from base b
   where case coalesce(p_audience, '')
           when 'ticked' then b.id = any(coalesce(p_ids, '{}'::uuid[]))
           when 'everyone' then coalesce(b.decision, '') not in ('withdrawn', 'not_selected')
           when 'not_booked' then coalesce(b.decision, '') not in ('withdrawn', 'not_selected')
                                  and b.credits > 0 and not b.upcoming
           when 'booked' then coalesce(b.decision, '') not in ('withdrawn', 'not_selected') and b.upcoming
           when 'owing' then creator_owes_run(b.id, now()) is not null
           else false end
$fn$;

create or replace function creator_message_audience(p_campaign_id uuid, p_audience text, p_ids uuid[] default null)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare c creator_campaigns%rowtype; out jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select jsonb_build_object(
           'count', count(*) filter (where not x.emails_off and not x.emailed_today),
           'unsubscribed', count(*) filter (where x.emails_off),
           'emailed_today', count(*) filter (where x.emailed_today and not x.emails_off),
           'free_used', count(*) filter (where x.free_used and not x.emails_off and not x.emailed_today),
           'have_app', count(*) filter (where x.has_app and not x.emails_off and not x.emailed_today),
           'sample_first_name', (array_agg(x.first_name order by x.first_name)
                                   filter (where not x.emails_off and not x.emailed_today))[1])
    into out
    from creator_message_audience_run(c.id, p_audience, p_ids) x;
  return out;
end $fn$;

create or replace function creator_message_context(p_campaign_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare c creator_campaigns%rowtype; v_tz text;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = c.studio_id;
  return creator_message_context_run(c.id, now()) || jsonb_build_object(
    'creator_link', member_portal_url(c.studio_id, '/creator?open=sessions'),
    'post_link', member_portal_url(c.studio_id, '/creator?open=post'),
    'insights_link', member_portal_url(c.studio_id, '/creator?open=insights'),
    'fix_link', member_portal_url(c.studio_id, '/creator?open=fix'),
    'sends_today', (select count(*) from creator_messages cm
                     where cm.studio_id = c.studio_id and cm.status = 'sent'
                       and (cm.sent_at at time zone v_tz)::date = (now() at time zone v_tz)::date));
end $fn$;

-- ---------------------------------------------------------------------------
-- Drafts
-- ---------------------------------------------------------------------------
create or replace function creator_message_save(p_campaign_id uuid, p_id uuid, p_fields jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare c creator_campaigns%rowtype; v_id uuid; v_aud text; v_ids uuid[]; v_push text;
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
                                  audience, applicant_ids, push_line, created_by)
    values (c.studio_id, c.id, coalesce(p_fields ->> 'subject', ''), coalesce(p_fields ->> 'body', ''),
            nullif(p_fields ->> 'body_html', ''), nullif(p_fields ->> 'body_text', ''),
            v_aud, v_ids, v_push, auth.uid())
    returning id into v_id;
  else
    update creator_messages
       set subject = coalesce(p_fields ->> 'subject', ''), body = coalesce(p_fields ->> 'body', ''),
           body_html = nullif(p_fields ->> 'body_html', ''), body_text = nullif(p_fields ->> 'body_text', ''),
           audience = v_aud, applicant_ids = v_ids, push_line = v_push, updated_at = now()
     where id = p_id and campaign_id = c.id and status = 'draft'
    returning id into v_id;
    if v_id is null then raise exception 'That draft is no longer there.' using errcode = 'PT409'; end if;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $fn$;

-- One recipient's values put into a subject, a text body or an HTML body.
create or replace function creator_message_fill_run(p_src text, p_vals jsonb, p_html boolean)
returns text
language plpgsql
immutable
set search_path to 'public'
as $fn$
declare k text; v text; out text := coalesce(p_src, '');
begin
  for k in select jsonb_object_keys(p_vals) loop
    v := coalesce(p_vals ->> k, '');
    if p_html then
      v := replace(replace(replace(replace(v, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;');
    end if;
    out := replace(out, '{' || k || '}', v);
  end loop;
  return out;
end $fn$;

-- ---------------------------------------------------------------------------
-- creator_message_send: through the normal queue, with the limits
-- ---------------------------------------------------------------------------
create or replace function creator_message_send(p_message_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $fn$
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

  ctx := creator_message_context_run(c.id, now());
  if (m.subject || ' ' || m.body) ~ '\{(month|open_sessions|seats_left)\}' and ctx ->> 'month' is null then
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
         skipped_count = v_skipped, updated_at = now()
   where id = m.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (m.studio_id, auth.uid(), 'creator.message_sent', 'creator_messages', m.id,
          jsonb_build_object('campaign_id', c.id, 'audience', m.audience, 'subject', m.subject,
                             'sent', v_sent, 'skipped', v_skipped, 'unsubscribed', v_unsub,
                             'already_today', v_today, 'push', v_push));
  return jsonb_build_object('ok', true, 'sent', v_sent, 'skipped', v_skipped, 'unsubscribed', v_unsub,
                            'already_today', v_today, 'push', v_push);
end $fn$;

-- ---------------------------------------------------------------------------
-- creator_message_test: "Send me a test", to the staff member's own address
-- ---------------------------------------------------------------------------
create or replace function creator_message_test(p_message_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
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
  ctx := creator_message_context_run(c.id, now());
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
end $fn$;

-- ---------------------------------------------------------------------------
-- creator_message_history: drafts, and what went out (sent, delivered, skipped)
-- ---------------------------------------------------------------------------
create or replace function creator_message_history(p_campaign_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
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
                 'applicant_ids', to_jsonb(m.applicant_ids), 'push_line', m.push_line,
                 'updated_at', m.updated_at) order by m.updated_at desc), '[]'::jsonb)
                 from creator_messages m where m.campaign_id = c.id and m.status = 'draft'),
    'sent', (select coalesce(jsonb_agg(jsonb_build_object(
               'id', m.id, 'subject', m.subject, 'body', m.body, 'audience', m.audience,
               'push_line', m.push_line, 'sent_at', m.sent_at,
               'sent', m.recipient_count, 'skipped', m.skipped_count,
               'delivered', (select count(*) from creator_message_recipients r
                               join notifications n on n.id = r.notification_id
                              where r.message_id = m.id and n.delivered_at is not null),
               'failed', (select count(*) from creator_message_recipients r
                            join notifications n on n.id = r.notification_id
                           where r.message_id = m.id and (n.failed_at is not null or n.bounced_at is not null))
               ) order by m.sent_at desc), '[]'::jsonb)
               from creator_messages m where m.campaign_id = c.id and m.status = 'sent'));
end $fn$;

-- ---------------------------------------------------------------------------
-- Re-issued: the reminder sweep (links open at the form, due phrases, one a day)
-- ---------------------------------------------------------------------------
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
           'deliverables_line', creator_deliverables_line(r.deliverables),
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

-- Re-issued: the fix request's link opens at the form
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

-- Re-issued: the preview and test-send values gain the due phrases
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
      || ' may reshare them with credit to you. Your insights are used only to score your entry and are never published.'),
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

-- Re-issued: the push list gains the optional creator email push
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
    -- Decision 134 (m) part 17: the optional push of a staff-written creator email.
    'creator_message']
$function$;

-- Re-issued: the one-tap unsubscribe also answers a creator application's link
CREATE OR REPLACE FUNCTION public.unsubscribe_marketing(p_token uuid)
 RETURNS TABLE(studio_name text, already boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m members%rowtype; v_studio text; v_already boolean; ca creator_applicants%rowtype;
begin
  select * into m from members where marketing_token = p_token;
  if not found then
    -- Decision 134 (m) part 8: the same one-tap link for a creator application.
    -- The opt-out is kept on the application and never touches the member's
    -- marketing consent.
    select * into ca from creator_applicants where unsubscribe_token = p_token;
    if not found then
      raise exception 'This link isn''t valid.' using errcode = 'PT404';
    end if;
    v_already := ca.emails_off_at is not null;
    update creator_applicants set emails_off_at = coalesce(emails_off_at, now()) where id = ca.id;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (ca.studio_id, null, 'creator.emails_unsubscribed', 'creator_applicants', ca.id,
              jsonb_build_object('via', 'email_link'));
    select name into v_studio from studios where id = ca.studio_id;
    return query select v_studio, v_already;
    return;
  end if;
  v_already := m.marketing_unsubscribed_at is not null or m.marketing_opt_in = false;
  update members
     set marketing_opt_in = false,
         marketing_unsubscribed_at = coalesce(marketing_unsubscribed_at, now()),
         marketing_answered_at = now()  -- Decision 114 (a) (2)
   where id = m.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (m.studio_id, null, 'member.marketing_unsubscribed', 'members', m.id,
            jsonb_build_object('via', 'email_link'));
  select name into v_studio from studios where id = m.studio_id;
  return query select v_studio, v_already;
end $function$;

-- ---------------------------------------------------------------------------
-- Templates
-- ---------------------------------------------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_message', '{subject}',
'{body}

You are receiving this because you applied to {campaign_name} at {studio_name}.
Unsubscribe: {unsubscribe_url}',
'{body_html}<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px">You are receiving this because you applied to {campaign_name} at {studio_name}. <a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>',
'Decision 134 (m). A staff-written email to campaign applicants: the body plus the programme footer with the one-tap unsubscribe link.')
on conflict (key) do nothing;

-- Decision 134 (l) parts 4 and 8: "is due" becomes a token, and the link is the
-- button the creator needs. Default wording.
update notification_templates
   set subject = replace(subject, 'is due {due_when}', '{due_phrase}'),
       text_body = replace(replace(text_body, 'is due {due_when}', '{due_phrase}'),
                           'Your creator page: {creator_url}', 'Submit my post: {creator_url}'),
       html_body = replace(replace(html_body, 'is due {due_when}', '{due_phrase}'),
                           '>Your creator page</a>', '>Submit my post</a>')
 where key = 'creator_post_reminder';
update notification_templates
   set subject = replace(subject, 'are due {due_when}', '{insights_due_phrase}'),
       text_body = replace(replace(text_body, 'are due {due_when}', '{insights_due_phrase}'),
                           'Your creator page: {creator_url}', 'Submit my insights: {creator_url}'),
       html_body = replace(replace(html_body, 'are due {due_when}', '{insights_due_phrase}'),
                           '>Your creator page</a>', '>Submit my insights</a>')
 where key = 'creator_insights_reminder';
update notification_templates
   set text_body = replace(text_body, 'Your creator page: {creator_url}', 'Fix and resubmit: {creator_url}'),
       html_body = replace(html_body, '>Your creator page</a>', '>Fix and resubmit</a>')
 where key = 'creator_fix_requested';

-- The same two changes in every studio's own wording (Reform's), by text, so
-- nothing else in the voice moves.
update notification_templates_overrides
   set subject = replace(subject, 'is due {due_when}', '{due_phrase}'),
       body = replace(replace(body, 'is due {due_when}', '{due_phrase}'), 'Add my post', 'Submit my post'),
       body_text = replace(replace(body_text, 'is due {due_when}', '{due_phrase}'), 'Add my post', 'Submit my post'),
       body_html = replace(replace(body_html, 'is due {due_when}', '{due_phrase}'), 'Add my post', 'Submit my post')
 where key = 'creator_post_reminder';
update notification_templates_overrides
   set subject = replace(subject, 'are due {due_when}', '{insights_due_phrase}'),
       body = replace(replace(body, 'are due {due_when}', '{insights_due_phrase}'), 'Add my insights', 'Submit my insights'),
       body_text = replace(replace(body_text, 'are due {due_when}', '{insights_due_phrase}'), 'Add my insights', 'Submit my insights'),
       body_html = replace(replace(body_html, 'are due {due_when}', '{insights_due_phrase}'), 'Add my insights', 'Submit my insights')
 where key = 'creator_insights_reminder';
update notification_templates_overrides
   set body = replace(body, 'Update my {step_name}', 'Fix and resubmit'),
       body_text = replace(body_text, 'Update my {step_name}', 'Fix and resubmit'),
       body_html = replace(body_html, 'Update my {step_name}', 'Fix and resubmit')
 where key = 'creator_fix_requested';

-- A reminder already waiting in the queue was written before the new tokens.
update notifications
   set payload = payload || jsonb_build_object(
         'due_phrase', 'is due ' || coalesce(payload ->> 'due_when', 'soon'),
         'insights_due_phrase', 'are due ' || coalesce(payload ->> 'due_when', 'soon'))
 where template_key in ('creator_post_reminder', 'creator_insights_reminder')
   and status = 'scheduled' and not (payload ? 'due_phrase');

-- ---------------------------------------------------------------------------
-- Decision 134 (m) part 6 and 9: Reform's starting draft, editable. Saved from
-- the composer before it can be sent (the rendered body is written then).
-- ---------------------------------------------------------------------------
insert into creator_messages (studio_id, campaign_id, subject, body, audience)
select c.studio_id, c.id, '{first_name}, {month} creator sessions are open',
'Hi {first_name},

{month} is now open for Creator Collab sessions, and your free class is still waiting for you.

{open_sessions}

Spots are limited each month, so book yours while they are open.

[Book my session]({creator_link}){button}

See you at the reformer!🎀

RPC Studio', 'not_booked'
  from creator_campaigns c
  join studios s on s.id = c.studio_id
 where s.slug = 'reformcollective' and c.status = 'open'
   and not exists (select 1 from creator_messages m where m.campaign_id = c.id);

-- ---------------------------------------------------------------------------
-- Grants: internal functions closed; the staff functions for signed-in users
-- only (each checks owner or manager inside); nothing for anon.
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'creator_owes_run(uuid,timestamptz)', 'creator_last_reminded_run(uuid)',
    'creator_reminded_today_run(uuid,timestamptz)', 'creator_message_context_run(uuid,timestamptz)',
    'creator_message_audience_run(uuid,text,uuid[])', 'creator_message_fill_run(text,jsonb,boolean)'] loop
    execute format('revoke execute on function %s from public, anon, authenticated', f::regprocedure);
    execute format('grant execute on function %s to service_role', f::regprocedure);
  end loop;
  foreach f in array array[
    'creator_reminder_state(uuid)', 'creator_remind(uuid,uuid[])', 'creator_message_audience(uuid,text,uuid[])',
    'creator_message_context(uuid)', 'creator_message_save(uuid,uuid,jsonb)', 'creator_message_send(uuid)',
    'creator_message_test(uuid)', 'creator_message_history(uuid)'] loop
    execute format('revoke execute on function %s from public, anon', f::regprocedure);
    execute format('grant execute on function %s to authenticated, service_role', f::regprocedure);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Assertions
-- ---------------------------------------------------------------------------
do $$
declare f text; n int;
begin
  foreach f in array array[
    'creator_owes_run(uuid,timestamptz)', 'creator_last_reminded_run(uuid)',
    'creator_reminded_today_run(uuid,timestamptz)', 'creator_message_context_run(uuid,timestamptz)',
    'creator_message_audience_run(uuid,text,uuid[])', 'creator_message_fill_run(text,jsonb,boolean)',
    'sweep_creator_reminders(timestamptz)', 'template_sample_context(uuid,text,text)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then
      raise exception '% is reachable by a client role', f;
    end if;
  end loop;
  foreach f in array array[
    'creator_reminder_state(uuid)', 'creator_remind(uuid,uuid[])', 'creator_message_audience(uuid,text,uuid[])',
    'creator_message_context(uuid)', 'creator_message_save(uuid,uuid,jsonb)', 'creator_message_send(uuid)',
    'creator_message_test(uuid)', 'creator_message_history(uuid)', 'creator_request_fix(uuid,text,text)'] loop
    if has_function_privilege('anon', f, 'execute') then raise exception '% is anon-callable', f; end if;
    if not has_function_privilege('authenticated', f, 'execute') then
      raise exception '% lost its authenticated grant', f;
    end if;
  end loop;
  if not has_function_privilege('anon', 'unsubscribe_marketing(uuid)', 'execute') then
    raise exception 'unsubscribe_marketing lost its anon grant';
  end if;
  if has_table_privilege('anon', 'creator_messages', 'select')
     or has_table_privilege('authenticated', 'creator_messages', 'insert')
     or has_table_privilege('authenticated', 'creator_message_recipients', 'insert') then
    raise exception 'creator_messages is open to a client role';
  end if;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
end $$;
