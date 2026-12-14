-- creates: creator_remind_payload_run(uuid, timestamptz), creator_remind_preview(uuid, uuid[])
-- re-issues: creator_remind(uuid, uuid[]), creator_reminder_state(uuid)
--
-- 423, Decision 134 (l) part 13 (Step 69b): Remind opens a preview first.
-- creator_remind_payload_run is the reminder creator_remind built inline in
-- migration 421 (template, payload, due date), moved into one function so the
-- send and the preview share it. creator_remind_preview renders, for each
-- ticked creator, the exact email the send would queue, and says who is
-- skipped and why. Nothing here sends. creator_remind and
-- creator_reminder_state are re-issued from the live 421 definitions (hosted
-- drift in step on 14 Dec 2026) with only the marked lines changed. Limits,
-- eligibility, links and audit unchanged. No cron, no new client grant beyond
-- the preview (authenticated, manager-up inside); anon stays sixteen.

create or replace function creator_remind_payload_run(p_applicant_id uuid, p_now timestamptz default now())
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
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
      'deliverables_line', creator_deliverables_line(c.deliverables),
      'creator_url', member_portal_url(a.studio_id, '/creator?open=' || v_owes),
      'url', member_portal_url(a.studio_id, '/creator?open=' || v_owes),
      'manual', true,
      'push_body', case v_owes when 'post' then 'Your post ' else 'Your insights ' end || v_verb || v_when || '.'));
end $fn$;

-- The preview: one entry per ticked creator, in the send's order. Nothing is
-- queued; render_email is the renderer the sender uses.
create or replace function creator_remind_preview(p_campaign_id uuid, p_applicant_ids uuid[] default null)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $fn$
declare
  c creator_campaigns%rowtype; a creator_applicants%rowtype; m members%rowtype; pl jsonb;
  t notification_templates%rowtype; ov_sub text; ov_body text; ov_html text;
  v_sub text; v_txt text; v_html text; v_rows jsonb := '[]'::jsonb; v_skip text;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  for a in select * from creator_applicants
            where campaign_id = c.id and (p_applicant_ids is null or id = any(p_applicant_ids))
            order by created_at loop
    select * into m from members where id = a.member_id;
    pl := creator_remind_payload_run(a.id, now());
    v_sub := null; v_txt := null; v_html := null;
    v_skip := case
      when pl is null then 'nothing_owed'
      when coalesce(creator_reminded_today_run(a.id, now()), false) then 'already_today'
      when coalesce(not notification_wanted(a.member_id, pl ->> 'template_key'), false)
        or coalesce(not studio_template_enabled(c.studio_id, pl ->> 'template_key'), false) then 'switched_off'
    end;
    if pl is null and p_applicant_ids is null then continue; end if;
    if v_skip is null then
      select * into t from notification_templates where key = pl ->> 'template_key';
      select o.subject, o.body, o.body_html into ov_sub, ov_body, ov_html
        from notification_templates_overrides o where o.studio_id = c.studio_id and o.key = pl ->> 'template_key';
      select re.subject, re.text_body, re.html_body into v_sub, v_txt, v_html
        from render_email(c.studio_id, pl ->> 'template_key', 'member',
          coalesce(ov_sub, t.subject), coalesce(ov_body, t.text_body), coalesce(ov_html, t.html_body),
          pl -> 'payload', m.first_name) re;
    end if;
    v_rows := v_rows || jsonb_build_object(
      'id', a.id, 'first_name', coalesce(m.first_name, a.name), 'owes', pl ->> 'owes', 'label', pl ->> 'label',
      'due_date', pl ->> 'due_date', 'template_key', pl ->> 'template_key', 'skip', v_skip,
      'subject', v_sub, 'text', v_txt, 'html', v_html);
  end loop;
  return jsonb_build_object('rows', v_rows,
    'send', (select count(*) from jsonb_array_elements(v_rows) e where e ->> 'skip' is null),
    'already_today', (select count(*) from jsonb_array_elements(v_rows) e where e ->> 'skip' = 'already_today'));
end $fn$;

CREATE OR REPLACE FUNCTION public.creator_remind(p_campaign_id uuid, p_applicant_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c creator_campaigns%rowtype; a creator_applicants%rowtype; d creator_deliverables%rowtype;
  pr jsonb; pl jsonb; v_owes text; v_today date; v_due date; v_when text; v_day text; v_verb text; v_past boolean;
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
    -- Step 69b: the reminder and its values come from creator_remind_payload_run,
    -- the same builder the preview uses, so the preview is what is sent.
    pl := creator_remind_payload_run(a.id, now());
    v_nid := queue_notification(a.studio_id, a.member_id, pl ->> 'template_key', pl -> 'payload',
      'creator_manual_reminder:' || a.id || ':' || v_today);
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
end $function$;

CREATE OR REPLACE FUNCTION public.creator_reminder_state(p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c creator_campaigns%rowtype; v_rows jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', x.id, 'owes', x.owes, 'last_reminded_at', x.last_at, 'reminded_today', x.today,
           -- Step 69b: what the row says ("Post overdue") and the real due date.
           'label', x.pl ->> 'label', 'due_date', x.pl ->> 'due_date')), '[]'::jsonb)
    into v_rows
    from (select a.id, creator_owes_run(a.id, now()) owes, creator_last_reminded_run(a.id) last_at,
                 creator_reminded_today_run(a.id, now()) today,
                 case when creator_owes_run(a.id, now()) is not null then creator_remind_payload_run(a.id, now()) end pl
            from creator_applicants a
           where a.campaign_id = c.id and a.member_id is not null) x
   where x.owes is not null or x.last_at is not null;
  return jsonb_build_object(
    'rows', v_rows,
    'owing', (select count(*) from jsonb_array_elements(v_rows) e where e ->> 'owes' is not null),
    'already_today', (select count(*) from jsonb_array_elements(v_rows) e
                       where e ->> 'owes' is not null and (e ->> 'reminded_today')::boolean));
end $function$;

-- Grants: the builder closed; the preview for signed-in staff (manager-up inside).
revoke execute on function creator_remind_payload_run(uuid, timestamptz) from public, anon, authenticated;
grant execute on function creator_remind_payload_run(uuid, timestamptz) to service_role;
revoke execute on function creator_remind_preview(uuid, uuid[]) from public, anon, authenticated;
grant execute on function creator_remind_preview(uuid, uuid[]) to authenticated, service_role;

do $$
declare n int;
begin
  if has_function_privilege('anon', 'creator_remind_payload_run(uuid,timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'creator_remind_payload_run(uuid,timestamptz)', 'execute') then
    raise exception 'creator_remind_payload_run is reachable by a client role';
  end if;
  if has_function_privilege('anon', 'creator_remind_preview(uuid,uuid[])', 'execute') then
    raise exception 'creator_remind_preview is anon-callable';
  end if;
  if has_function_privilege('anon', 'creator_remind(uuid,uuid[])', 'execute')
     or not has_function_privilege('authenticated', 'creator_remind(uuid,uuid[])', 'execute')
     or has_function_privilege('anon', 'creator_reminder_state(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'creator_reminder_state(uuid)', 'execute') then
    raise exception 'a re-issued function changed its grants';
  end if;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
end $$;
