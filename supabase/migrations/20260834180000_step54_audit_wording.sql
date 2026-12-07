-- creates: creator_session_short_run(uuid), creator_winners_words(integer), creator_deliverables_words(text[]), studio_reminder_hours(uuid), step54_rewrite_overrides_run(uuid)
-- re-issues: render_email(uuid,text,text,text,text,text,jsonb,text,text), queue_booking_notifications(uuid), creator_cancel_line_run(uuid), deliver_notification(uuid), creator_invite(uuid[],boolean), template_sample_context(uuid,text,text), creator_home(uuid), members_list(uuid,text,text,text,integer), dashboard_activity(uuid,integer), rebuild_timeline_rows(uuid), member_activity(uuid,date,date), sweep_flex_rescue(timestamp with time zone), demand_signal_record(uuid,text,text)
-- =============================================================================
-- Step 54, "Audit wording fixes, 7 Dec" (docs/STUDIIOR_V1_DECISIONS.md).
--  1  render_email: an empty optional line leaves no gap (text and HTML)
--  2  creator_session_pending: {waiting_line}, empty once the minimum is met
--  3  the creator cancel line is left out once its cut-off has passed (send time)
--  4  creator_invitation: {winners_words}, {deliverables_words}
--  5  creator_home: campaign_plan_ids (Home's Classes left leaves them out)
--  9  members_list "active" = the 105 (a) can_book; "Creator Collab" in the feed
-- 10  studio_reminder_hours (the member's notification settings line)
-- 11  rescue emails carry {time} and {cutoff_time}; owner alarms "Hi {first_name}"
--     and "Studiior"; two coach subjects; xendit_purchase_failed default; the
--     website message quoted whole
-- 12  demand_signal_record skips a deleted member row
-- Items 6, 7, 8 and the rest of 10 are app only. Every function below is a
-- byte-faithful re-issue of its newest definition plus the marked lines.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- New helpers
-- -----------------------------------------------------------------------------
-- (2) Whether a creator session is still under its minimum, counted as
-- evaluate_commitment counts (booked, attended, no-show and pending seats, no
-- coach joins; a creator booking is never an unpaid drop-in). Unknown = short.
create or replace function creator_session_short_run(p_occurrence_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(
    (select count(*)::int from bookings b
      where b.occurrence_id = p_occurrence_id
        and b.status in ('booked','attended','no_show','pending_payment')
        and not coalesce(b.is_join, false))
    < (select g.minimum from occurrence_guarantee_run(p_occurrence_id) g),
    true);
$$;

-- (4) "1 winner", "3 winners".
create or replace function creator_winners_words(p_n integer)
returns text language sql immutable set search_path = public as $$
  select coalesce(p_n, 3)::text || case when coalesce(p_n, 3) = 1 then ' winner' else ' winners' end;
$$;

-- (4) "a Reel, a feed post and a story", from the campaign's list, in its order.
create or replace function creator_deliverables_words(p_list text[])
returns text language sql immutable set search_path = public as $$
  select case
    when n = 0 then 'a Reel and a feed post'
    when n = 1 then parts[1]
    else array_to_string(parts[1:n-1], ', ') || ' and ' || parts[n] end
  from (select array_agg(case d when 'reel' then 'a Reel'
                                when 'feed_post' then 'a feed post'
                                when 'story' then 'a story' else d end
                         order by o) as parts,
               count(*)::int as n
          from unnest(case when coalesce(cardinality(p_list), 0) = 0 then array['reel','feed_post'] else p_list end)
               with ordinality u(d, o)) x;
$$;

-- (10) The studio's class reminder lead time, for its own members and staff.
-- Anybody else gets null.
create or replace function studio_reminder_hours(p_studio_id uuid)
returns integer language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from members m
                  where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null)
      or exists (select 1 from studio_staff ss
                  where ss.studio_id = p_studio_id and ss.user_id = auth.uid() and ss.status = 'active')
    then coalesce((select st.reminder_hours_before from studio_settings st where st.studio_id = p_studio_id), 12)
  end;
$$;

-- (2), (4), (11) A studio's own email overrides, rewritten by anchored replace.
-- A key is rewritten only when every one of its anchors is found exactly once in
-- each part that is filled in (subject, body, body_text, body_html); otherwise
-- it is left as it is and reported. One audit row per key, before and after.
-- Internal: the migration calls it for Reform, the suite for its own studio.
create or replace function step54_rewrite_overrides_run(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o notification_templates_overrides%rowtype; r jsonb; k text; col text; v text; ok boolean;
  v_out jsonb := '{}'::jsonb; v_new notification_templates_overrides%rowtype;
  v_rules constant jsonb := jsonb_build_object(
    'creator_session_pending', jsonb_build_array(
      jsonb_build_array('body', E'We''re waiting for a few more creators to join and will confirm by {cutoff}. If it does not fill in time, your free class stays yours and you can pick another session straight away.', '{waiting_line}'),
      jsonb_build_array('body_text', E'We''re waiting for a few more creators to join and will confirm by {cutoff}. If it does not fill in time, your free class stays yours and you can pick another session straight away.', '{waiting_line}'),
      jsonb_build_array('body_html', '<p>We&#39;re waiting for a few more creators to join and will confirm by {cutoff}. If it does not fill in time, your free class stays yours and you can pick another session straight away.</p>', '<p>{waiting_line}</p>')),
    'creator_invitation', jsonb_build_array(
      jsonb_build_array('body', 'post a Reel and a feed post within {posting_days} days. We pick {winners} winners for', 'post {deliverables_words} within {posting_days} days. We pick {winners_words} for'),
      jsonb_build_array('body_text', 'post a Reel and a feed post within {posting_days} days. We pick {winners} winners for', 'post {deliverables_words} within {posting_days} days. We pick {winners_words} for'),
      jsonb_build_array('body_html', 'post a Reel and a feed post within {posting_days} days. We pick {winners} winners for', 'post {deliverables_words} within {posting_days} days. We pick {winners_words} for')),
    'public_schedule_alert', jsonb_build_array(
      jsonb_build_array('body', E'Hi,\n\n', E'Hi {first_name},\n\n'),
      jsonb_build_array('body', E'See you at the reformer!🎀\n\nRPC Studio', 'Studiior'),
      jsonb_build_array('body_text', E'Hi,\n\n', E'Hi {first_name},\n\n'),
      jsonb_build_array('body_text', E'See you at the reformer!🎀\n\nRPC Studio', 'Studiior'),
      jsonb_build_array('body_html', '<p>Hi,</p>', '<p>Hi {first_name},</p>'),
      jsonb_build_array('body_html', E'<p>See you at the reformer!🎀</p>\n<p>RPC Studio</p>', '<p>Studiior</p>')),
    'public_schedule_recovered', jsonb_build_array(
      jsonb_build_array('body', E'Hi,\n\n', E'Hi {first_name},\n\n'),
      jsonb_build_array('body', E'See you at the reformer!🎀\n\nRPC Studio', 'Studiior'),
      jsonb_build_array('body_text', E'Hi,\n\n', E'Hi {first_name},\n\n'),
      jsonb_build_array('body_text', E'See you at the reformer!🎀\n\nRPC Studio', 'Studiior'),
      jsonb_build_array('body_html', '<p>Hi,</p>', '<p>Hi {first_name},</p>'),
      jsonb_build_array('body_html', E'<p>See you at the reformer!🎀</p>\n<p>RPC Studio</p>', '<p>Studiior</p>')),
    'instructor_late_flex_off', jsonb_build_array(
      jsonb_build_array('subject', '{time} did not fill{done_line}.', '{class_name} at {time} on {day} did not fill{done_line}.')),
    'join_released', jsonb_build_array(
      jsonb_build_array('subject', 'Your spot in the {time} class was released', 'Your spot in {class_name} at {time} on {day} was released')));
begin
  for k in select jsonb_object_keys(v_rules) loop
    select * into o from notification_templates_overrides where studio_id = p_studio_id and key = k;
    if not found then v_out := v_out || jsonb_build_object(k, 'no override'); continue; end if;
    ok := true;
    for r in select * from jsonb_array_elements(v_rules -> k) loop
      col := r ->> 0;
      v := case col when 'subject' then o.subject when 'body' then o.body
                    when 'body_text' then o.body_text when 'body_html' then o.body_html end;
      if v is not null and (length(v) - length(replace(v, r ->> 1, ''))) / length(r ->> 1) <> 1 then
        ok := false;
      end if;
      if col in ('subject', 'body') and v is null then ok := false; end if;
    end loop;
    if not ok then v_out := v_out || jsonb_build_object(k, 'not as expected, nothing written'); continue; end if;
    v_new := o;
    for r in select * from jsonb_array_elements(v_rules -> k) loop
      col := r ->> 0;
      if col = 'subject' then v_new.subject := replace(v_new.subject, r ->> 1, r ->> 2);
      elsif col = 'body' then v_new.body := replace(v_new.body, r ->> 1, r ->> 2);
      elsif col = 'body_text' and v_new.body_text is not null then v_new.body_text := replace(v_new.body_text, r ->> 1, r ->> 2);
      elsif col = 'body_html' and v_new.body_html is not null then v_new.body_html := replace(v_new.body_html, r ->> 1, r ->> 2);
      end if;
    end loop;
    update notification_templates_overrides
       set subject = v_new.subject, body = v_new.body, body_text = v_new.body_text, body_html = v_new.body_html
     where studio_id = p_studio_id and key = k;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (p_studio_id, null, 'template.override_rewritten', 'notification_templates_overrides', null,
            jsonb_build_object('key', k, 'subject', o.subject, 'body', o.body, 'body_text', o.body_text, 'body_html', o.body_html),
            jsonb_build_object('key', k, 'step', 'Step 54, audit wording fixes', 'subject', v_new.subject, 'body', v_new.body,
                               'body_text', v_new.body_text, 'body_html', v_new.body_html));
    v_out := v_out || jsonb_build_object(k, 'rewritten');
  end loop;
  return v_out;
end $$;

-- -----------------------------------------------------------------------------
-- 1. render_email: an empty optional line leaves no gap (1); a quoted message is quoted whole (11)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.render_email(p_studio_id uuid, p_template_key text, p_recipient_type text, p_subject text, p_text text, p_html text, p_payload jsonb, p_first_name text DEFAULT NULL::text, p_recipient_role text DEFAULT NULL::text)
 RETURNS TABLE(subject text, text_body text, html_body text, stripped text[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  s studios%rowtype;
  v_is_staff boolean; v_sub text; v_txt text; v_html text; k text; rule text; v_on text;
  v_addr text; v_link text; v_contact text; v_contact_html text; v_ig text;
  v_always boolean; v_foot_txt text; v_foot_html text;
  v_logo text; v_fmt text; v_occ_id uuid; v_class_line text; v_class_when text;
  v_tok text; v_stripped text[] := '{}';
  v_rows jsonb; v_rt_html text; v_rt_txt text; v_msg text;
  v_offer uuid; v_pr jsonb; v_promo text;
  v_ov_body text; v_ov_text text; v_base text;
  v_loc uuid; v_dir text;
begin
  select * into s from studios where id = p_studio_id;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = p_studio_id;
  v_fmt := coalesce(v_fmt, '24h');
  v_is_staff := p_recipient_type = 'staff';
  v_sub := p_subject; v_txt := p_text; v_html := p_html;

  -- Decision 80 (f): the text part reads as prose. A studio override carries its
  -- saved plain-text rendering; any composer markup still in the text (cards,
  -- buttons, links) is rendered the same way, so ":::" never reaches a member.
  select o.body, o.body_text into v_ov_body, v_ov_text
    from notification_templates_overrides o
   where o.studio_id = p_studio_id and o.key = p_template_key;
  if v_ov_text is not null and p_text is not distinct from v_ov_body then
    v_txt := v_ov_text;
  elsif coalesce(v_txt, '') ~ '(^|\n):::|\{button\}|\]\((https?://|\{)|\*\*|!\[' then
    v_txt := email_markup_text(v_txt);
  end if;
  -- Decision 119(a): a sender may give the subject for this one email.
  if nullif(btrim(coalesce(p_payload ->> 'subject_override', '')), '') is not null then
    v_sub := p_payload ->> 'subject_override';
  end if;

  -- Decision 89 (b): a studio message keeps its paragraphs. {message_html} is
  -- rebuilt from the plain message (a blank line is a paragraph, a single break
  -- a <br>, Windows line endings normalised); {message} keeps its breaks.
  if p_payload ? 'message' then
    v_msg := regexp_replace(replace(replace(p_payload ->> 'message', E'\r\n', E'\n'), E'\r', E'\n'),
                            E'\n{3,}', E'\n\n', 'g');
    v_html := replace(v_html, '{message_html}', message_paragraphs_html(p_payload ->> 'message'));
    -- Audit wording fixes, 7 Dec (11): a quoted message is quoted line by line,
    -- so the owner sees the whole first message as one quote.
    v_txt  := replace(v_txt,  '> {message}', '> ' || replace(v_msg, E'\n', E'\n> '));
    v_txt  := replace(v_txt,  '{message}', v_msg);
  end if;

  -- Decision 80 note: {roster_table}, from the payload's rows or, for the month
  -- roster emails, from the instructor's published classes that month.
  if coalesce(v_html, '') like '%{roster_table}%' or coalesce(v_txt, '') like '%{roster_table}%' then
    if p_payload ? 'roster_rows' then
      v_rows := p_payload -> 'roster_rows';
    elsif p_payload ? 'instructor_id' and p_payload ? 'month_ym' then
      select coalesce(jsonb_agg(jsonb_build_object(
               'day', to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon'),
               'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
               'class', coalesce(o.name, ct.name, 'Class')) order by o.starts_at), '[]'::jsonb)
        into v_rows
        from class_occurrences o
        left join class_types ct on ct.id = o.class_type_id
       where o.studio_id = p_studio_id
         and o.instructor_id = (p_payload ->> 'instructor_id')::uuid
         and o.status = 'scheduled'
         and to_char(o.starts_at at time zone s.timezone, 'YYYY-MM') = p_payload ->> 'month_ym';
    end if;
    if v_rows is not null then
      select rt.html, rt.txt into v_rt_html, v_rt_txt from roster_table_render(v_rows) rt;
      v_html := replace(v_html, '{roster_table}', v_rt_html);
      v_txt  := replace(v_txt,  '{roster_table}', v_rt_txt);
      v_sub  := replace(v_sub,  '{roster_table}', '');
    end if;
  end if;

  -- Decision 117: the offer plan's price as of the send, and {promo_line}.
  -- A paragraph that is only {promo_line} is dropped when the line is empty.
  v_offer := nullif(p_payload ->> 'offer_plan_id', '')::uuid;
  if v_offer is not null then
    v_pr := plan_price_now_run(v_offer, now());
    if v_pr is not null then
      p_payload := p_payload || jsonb_build_object(
        'offer_price', fmt_money((v_pr ->> 'price_cents')::int, v_pr ->> 'currency'),
        'promo_line', case when nullif(v_pr ->> 'promotion_id', '') is not null
                           then (v_pr ->> 'promotion_name') || ': ' || (v_pr ->> 'pct') || '% off until '
                                || (v_pr ->> 'ends_label')
                           else '' end);
    end if;
  end if;
  v_promo := coalesce(p_payload ->> 'promo_line', '');
  if v_promo = '' then
    v_html := regexp_replace(coalesce(v_html, ''), '<p[^>]*>\s*\{promo_line\}\s*</p>\s*', '', 'g');
    v_txt  := regexp_replace(coalesce(v_txt, ''), E'\n\n[ \t]*\{promo_line\}[ \t]*(?=\n\n)', '', 'g');
    v_txt  := regexp_replace(v_txt, E'\n[ \t]*\{promo_line\}[ \t]*(?=\n|$)', '', 'g');
    v_txt  := regexp_replace(v_txt, E'^[ \t]*\{promo_line\}[ \t]*\n*', '');
  end if;

  -- Decision 80 (f): paired tokens. When the payload carries both {x_line} (or
  -- {x_text}) and {x_html}, the HTML part uses x_html and the text part uses the
  -- plain one, whichever the template names, so neither part loses a line.
  for k in select jsonb_object_keys(p_payload) loop
    if k ~ '_(line|text)$' then
      v_base := regexp_replace(k, '_(line|text)$', '');
      if p_payload ? (v_base || '_html') then
        v_html := replace(v_html, '{' || k || '}', '{' || v_base || '_html}');
        v_txt  := replace(v_txt,  '{' || v_base || '_html}', '{' || k || '}');
      end if;
    end if;
  end loop;
  -- Step 53 (101 (b), 134 (c) note): {x_table} and {x_button} carry their own
  -- HTML twin, {x_table_html} / {x_button_html}. The HTML part uses the twin and
  -- the text part the plain one, whichever the template names.
  for k in select jsonb_object_keys(p_payload) loop
    if k ~ '_(table|button)$' and p_payload ? (k || '_html') then
      v_html := replace(v_html, '{' || k || '}', '{' || k || '_html}');
      v_txt  := replace(v_txt,  '{' || k || '_html}', '{' || k || '}');
    end if;
  end loop;

  for k in select jsonb_object_keys(p_payload) loop
    v_sub  := replace(v_sub,  '{' || k || '}', coalesce(p_payload ->> k, ''));
    v_txt  := replace(v_txt,  '{' || k || '}', coalesce(p_payload ->> k, ''));
    v_html := replace(v_html, '{' || k || '}', coalesce(p_payload ->> k, ''));
  end loop;
  -- Decision 80 note: {flex_min} and {flex_cutoff} in every email.
  v_sub  := replace(replace(v_sub,  '{flex_min}', coalesce((select flex_min_bookings::text from studio_settings where studio_id = p_studio_id), '2')), '{flex_cutoff}', coalesce(flex_cutoff_words(p_studio_id), ''));
  v_txt  := replace(replace(v_txt,  '{flex_min}', coalesce((select flex_min_bookings::text from studio_settings where studio_id = p_studio_id), '2')), '{flex_cutoff}', coalesce(flex_cutoff_words(p_studio_id), ''));
  v_html := replace(replace(v_html, '{flex_min}', coalesce((select flex_min_bookings::text from studio_settings where studio_id = p_studio_id), '2')), '{flex_cutoff}', coalesce(flex_cutoff_words(p_studio_id), ''));
  for k in select unnest(array['first_name','studio_name']) loop
    v_sub  := replace(v_sub,  '{' || k || '}',
                      case k when 'first_name'
                             then coalesce(p_first_name, 'there')
                             else s.name end);
    v_txt  := replace(v_txt,  '{' || k || '}',
                      case k when 'first_name'
                             then coalesce(p_first_name, 'there')
                             else s.name end);
    v_html := replace(v_html, '{' || k || '}',
                      case k when 'first_name'
                             then coalesce(p_first_name, 'there')
                             else s.name end);
  end loop;

  -- Decision 80a fix: the class card's ONE detail line, built from the occurrence
  -- so every class email reads the same — Day · time · room · with {instructor},
  -- times via fmt_clock in the studio format, missing parts dropped cleanly.
  v_occ_id := nullif(p_payload ->> 'occurrence_id', '')::uuid;
  if v_occ_id is not null then
    select concat_ws(' · ',
             nullif(to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon'), ''),
             fmt_clock(o.starts_at, s.timezone, v_fmt),
             nullif(rm.name, ''),
             nullif('with ' || split_part(coalesce(i.display_name, ''), ' ', 1), 'with '))
      into v_class_line
      from class_occurrences o
      left join rooms rm on rm.id = o.room_id
      left join instructors i on i.id = o.instructor_id
     where o.id = v_occ_id;
  end if;
  v_sub  := replace(v_sub,  '{class_line}', coalesce(v_class_line, ''));
  v_txt  := replace(v_txt,  '{class_line}', coalesce(v_class_line, ''));
  v_html := replace(v_html, '{class_line}', coalesce(v_class_line, ''));

  -- Decision 101: {class_when} — the instructor-facing class line, "Class on Day
  -- at time" plus the room ONLY when the studio has more than one. Resolved from
  -- occurrence_id, so every instructor template that carries it reads the same,
  -- and the room rule lives in one place. Known-optional (strip-exempt below).
  if v_occ_id is not null then
    select coalesce(o.name, ct.name, 'your class') || ' on '
           || to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth')
           || ' at ' || fmt_clock(o.starts_at, s.timezone, v_fmt)
           || case when (select count(*) from rooms where studio_id = s.id and status = 'active') > 1
                     and nullif(rm.name, '') is not null then ' in ' || rm.name else '' end
      into v_class_when
      from class_occurrences o
      left join class_types ct on ct.id = o.class_type_id
      left join rooms rm on rm.id = o.room_id
     where o.id = v_occ_id;
  end if;
  v_sub  := replace(v_sub,  '{class_when}', coalesce(v_class_when, ''));
  v_txt  := replace(v_txt,  '{class_when}', coalesce(v_class_when, ''));
  v_html := replace(v_html, '{class_when}', coalesce(v_class_when, ''));

  -- Decision 101: {schedule_link} — the instructor's own schedule. Filled for a
  -- staff recipient when the payload did not already supply it (the digest and a
  -- test send supply their own). Known-optional (strip-exempt below).
  if v_is_staff then
    v_sub  := replace(v_sub,  '{schedule_link}', instructor_portal_url(s.id, '/instructor/schedule'));
    v_txt  := replace(v_txt,  '{schedule_link}', instructor_portal_url(s.id, '/instructor/schedule'));
    v_html := replace(v_html, '{schedule_link}', instructor_portal_url(s.id, '/instructor/schedule'));
  end if;

  -- Decision 136: {directions_link} ("Get directions") and {directions_url}, a
  -- Google Maps link from the class's location when the payload names a class,
  -- else the studio's primary location. With neither coordinates nor an address
  -- the link is empty and the paragraph, line or button carrying it is dropped.
  if (coalesce(v_sub, '') || coalesce(v_txt, '') || coalesce(v_html, '')) ~ '\{directions_(link|url)\}' then
    if v_occ_id is not null then
      select o.location_id into v_loc from class_occurrences o where o.id = v_occ_id;
    end if;
    if v_loc is null then
      select l.id into v_loc from locations l
       where l.studio_id = s.id and l.status = 'active'
       order by l.is_primary desc, l.created_at limit 1;
    end if;
    v_dir := case when v_loc is not null then location_directions_url(v_loc) end;
    if v_dir is null then
      v_html := regexp_replace(coalesce(v_html, ''),
                  '<table[^>]*>(?:(?!</table>).)*\{directions_url\}(?:(?!</table>).)*</table>\s*', '', 'g');
      v_html := regexp_replace(v_html, '<p[^>]*>[^<]*\{directions_(link|url)\}[^<]*</p>\s*', '', 'g');
      v_txt  := regexp_replace(coalesce(v_txt, ''), E'\n\n[^\n]*\\{directions_(link|url)\\}[^\n]*(?=\n\n)', '', 'g');
      v_txt  := regexp_replace(v_txt, E'\n[^\n]*\\{directions_(link|url)\\}[^\n]*(?=\n|$)', '', 'g');
      v_txt  := regexp_replace(v_txt, E'^[^\n]*\\{directions_(link|url)\\}[^\n]*\n*', '');
    else
      v_txt  := replace(replace(v_txt, '{directions_link}', 'Get directions: ' || v_dir), '{directions_url}', v_dir);
      v_html := replace(replace(v_html, '{directions_link}',
                  '<a href="' || replace(v_dir, '&', '&amp;') || '">Get directions</a>'),
                  '{directions_url}', replace(v_dir, '&', '&amp;'));
    end if;
    v_sub := replace(replace(v_sub, '{directions_link}', ''), '{directions_url}', '');
  end if;

  -- Accent (80a): a static template button carries {accent}/{accent_on}.
  rule := coalesce(s.accent_color, '#78716C');
  v_on := email_on_accent(rule);
  v_html := replace(replace(v_html, '{accent_on}', v_on), '{accent}', rule);
  v_txt  := replace(replace(v_txt,  '{accent_on}', v_on), '{accent}', rule);

  -- STRIP any residual {token}: a known-optional one silently, anything else to
  -- empty AND recorded in `stripped` (deliver_notification logs it). No token
  -- ever reaches a member.
  for v_tok in
    select distinct (regexp_matches(coalesce(v_sub,'') || E'\n' || coalesce(v_txt,'') || E'\n' || coalesce(v_html,''),
                                    '\{([a-z_][a-z0-9_]*)\}', 'g'))[1]
  loop
    if not (v_tok = any (array['where_line','free_first_line','free_first_html',
                               'next_three_line','next_three_html','system_text','system_html','class_line',
                               'class_when','schedule_link','replaces_line','replaces_html','roster_table',
                               'button','promo_line','directions_link','directions_url'])) then
      v_stripped := array_append(v_stripped, v_tok);
    end if;
    v_sub  := replace(v_sub,  '{' || v_tok || '}', '');
    v_txt  := replace(v_txt,  '{' || v_tok || '}', '');
    v_html := replace(v_html, '{' || v_tok || '}', '');
  end loop;

  -- Audit wording fixes, 7 Dec (1): an optional line that came out empty leaves
  -- no gap. In the text part a run of blank lines closes to one blank line and
  -- leading blank lines go; in the HTML part an empty paragraph is dropped.
  if v_txt is not null then
    v_txt := regexp_replace(v_txt, E'\n[ \t]*(\n[ \t]*){2,}', E'\n\n', 'g');
    v_txt := regexp_replace(v_txt, E'^([ \t]*\n)+', '');
  end if;
  if v_html is not null then
    v_html := regexp_replace(v_html, '<p[^>]*>\s*</p>\s*', '', 'g');
  end if;

  -- Decision 136: the footer address is street, landmark if any, city.
  select location_address_line(l.id)
    into v_addr
    from locations l
   where l.studio_id = s.id and l.status = 'active'
   order by l.is_primary desc, l.created_at limit 1;

  if v_is_staff then
    v_link := coalesce(nullif(notification_setting('staff_app_origin'), ''),
                       'https://app.studiior.com') || '/billing';
  else
  v_link := 'https://' || s.slug || '.'
            || coalesce(notification_setting('member_app_domain'), 'studiior.app') || '/settings';
  end if;

  v_ig := nullif(s.instagram_handle, '');
  v_contact := nullif(concat_ws(' · ', s.contact_email, s.contact_phone,
                 case when v_ig is not null then '@' || v_ig else null end), '');
  v_contact_html := nullif(concat_ws(' · ', s.contact_email, s.contact_phone,
                 case when v_ig is not null
                      then '<a href="https://instagram.com/' || v_ig || '" style="color:#78716C">@' || v_ig || '</a>'
                      else null end), '');

  v_always := p_template_key in ('class_cancelled', 'instructor_substituted',
                                 'guest_invite', 'guest_host_cancelled',
                                 'guest_waiver_reminder', 'guest_waiver_host_nudge',
                                 'member_invite', 'payment_failed', 'staff_message',
                                 'platform_billing_warning', 'class_moved',
                                 'shift_application_received', 'shift_approved',
                                 'shift_declined', 'shift_withdrawn');

  v_foot_txt := concat_ws(E'\n',
    v_contact, v_addr,
    case when v_is_staff then case when p_recipient_role = 'owner' then 'Your billing: ' || v_link end
         when p_template_key in ('member_invite', 'instructor_invite', 'guest_invite', 'guest_waiver_reminder')
         then 'You are getting this because ' || s.name || ' set up your account.'
         when v_always
         then 'We always send this one. It is about your booking or your membership. '
              || 'Choose which other emails you get: ' || v_link
         else 'Choose which emails you get: ' || v_link end);

  v_foot_html := concat_ws('<br>',
    v_contact_html, v_addr,
    case when v_is_staff then case when p_recipient_role = 'owner' then '<a href="' || v_link || '" style="color:#78716C">Your billing</a>' end
         when p_template_key in ('member_invite', 'instructor_invite', 'guest_invite', 'guest_waiver_reminder')
         then 'You are getting this because ' || s.name || ' set up your account.'
         when v_always
         then 'We always send this one. It is about your booking or your membership. '
              || '<a href="' || v_link || '" style="color:#78716C">Choose which other emails you get</a>'
         else '<a href="' || v_link || '" style="color:#78716C">Choose which emails you get</a>' end);

  v_logo := case when s.logo_url is not null
    then '<img src="' || s.logo_url || '" alt="' || replace(s.name, '"', '')
         || '" width="40" height="40" style="display:block;border:0;border-radius:6px" />'
    else '<div style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;'
         || 'font-weight:600;font-size:18px;color:#14170E">' || s.name || '</div>' end;

  -- The FLUID frame. The content table ("sd-card") is width 100% / max-width 600px
  -- so it reflows on a phone; the <style> media query shrinks the padding and body
  -- text under 480px and caps images; the MSO ghost table stays 600 for Outlook.
  return query select v_sub, v_txt || E'\n\n--\n' || v_foot_txt,
    '<style>'
      || '.sd-body img{max-width:100%;height:auto}'
      || '@media only screen and (max-width:480px){'
      || '.sd-card{width:100%!important;border-radius:0!important}'
      || '.sd-pad{padding-left:16px!important;padding-right:16px!important}'
      || '.sd-body{font-size:14px!important;line-height:22px!important}'
      || '}'
      || '</style>'
      || '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" '
      || 'style="background:#F5F5F4;margin:0;padding:0;width:100%"><tr>'
      || '<td align="center" style="padding:24px 12px">'
      || '<!--[if mso]><table role="presentation" width="600" cellspacing="0" cellpadding="0" border="0"><tr><td><![endif]-->'
      || '<table role="presentation" width="100%" class="sd-card" cellspacing="0" cellpadding="0" border="0" '
      || 'style="width:100%;max-width:600px;background:#FFFFFF;border-radius:12px">'
      || '<tr><td class="sd-pad" style="padding:28px 28px 0 28px">'
      || v_logo
      || '<div style="height:3px;width:44px;background:' || rule || ';margin:16px 0 4px"></div>'
      || '</td></tr>'
      || '<tr><td class="sd-pad sd-body" style="padding:12px 28px 8px 28px;font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;'
      || 'font-size:15px;line-height:22px;color:#14170E">'
      || v_html
      || '</td></tr>'
      || '<tr><td class="sd-pad" style="padding:16px 28px 28px 28px">'
      || '<div style="border-top:1px solid #E7E5E4;padding-top:14px;'
      || 'font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;'
      || 'font-size:13px;line-height:18px;color:#78716C">' || v_foot_html || '</div>'
      || '</td></tr></table>'
      || '<!--[if mso]></td></tr></table><![endif]-->'
      || '</td></tr></table>',
    v_stripped;
end $function$;

-- -----------------------------------------------------------------------------
-- 2. queue_booking_notifications: creator_session_pending's {waiting_line} (2)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.queue_booking_notifications(p_booking_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  b bookings%rowtype; o class_occurrences%rowtype; m members%rowtype;
  st studio_settings%rowtype; s studios%rowtype;
  v_when text; v_where text; n int := 0; v_remind timestamptz;
  v_manage text;
  v_is_free boolean; v_ff_txt text; v_ff_html text;
  v_deadline timestamptz;
  v_cutoff timestamptz;
  v_fmt text;
  v_cancel_deadline text;
  v_resv_fee int; v_resv_txt text; v_resv_html text;
begin
  select * into b from bookings where id = p_booking_id;
  if not found or b.status <> 'booked' then return 0; end if;

  if current_setting('studiior.suppress_booking_email', true) = '1' then return 0; end if;

  select * into o  from class_occurrences where id = b.occurrence_id;
  select * into m  from members            where id = b.member_id;
  select * into s  from studios            where id = b.studio_id;
  select * into st from studio_settings    where studio_id = b.studio_id;
  v_fmt := coalesce(st.time_format, '24h');

  v_when  := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth YYYY, ')
             || fmt_clock(o.starts_at, s.timezone, v_fmt);
  v_where := coalesce((select ', in ' || r.name from rooms r where r.id = o.room_id), '');
  v_manage := 'https://' || s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/class/' || o.id;

  v_is_free := current_setting('studiior.free_first', true) = '1'
    or (b.payment_source = 'comp'
        and exists (select 1 from guest_passes gp
                     where gp.guest_booking_id = b.id and gp.host_member_id is null));

  -- Decision 103: the reservation sentence, when this free booking paid a fee.
  select amount_cents into v_resv_fee from payments
   where booking_id = b.id and kind = 'reservation_fee'
     and status in ('succeeded', 'partially_refunded') limit 1;
  if v_resv_fee is not null then
    v_resv_txt  := E'\n\nYour ' || fmt_money(v_resv_fee, s.currency)
                   || ' reservation fee comes off your next purchase when you show up.';
    v_resv_html := '<p>Your ' || fmt_money(v_resv_fee, s.currency)
                   || ' reservation fee comes off your next purchase when you show up.</p>';
  else
    v_resv_txt := ''; v_resv_html := '';
  end if;

  v_ff_txt  := (case when v_is_free then E'\n\nThis one''s on us — your first class is free.' else '' end) || v_resv_txt;
  v_ff_html := (case when v_is_free then '<p>This one''s on us — your first class is free.</p>' else '' end) || v_resv_html;

  select deadline_at into v_deadline from flex_deadline_for_run(o.id);

  if b.payment_source = 'comp' and b.provisional then
    select cutoff_at into v_cutoff from occurrence_guarantee_run(o.id);
    if queue_notification(b.studio_id, b.member_id, 'free_booking_pending',
          jsonb_build_object('class_name', o.name, 'when', v_when,
            'cutoff_long', fmt_clock(v_cutoff, s.timezone, v_fmt) || ' on ' || to_char(v_cutoff at time zone s.timezone, 'FMDay FMDD FMMonth YYYY'),
            'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_is_free then
    v_cancel_deadline :=
      fmt_clock(o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)), s.timezone, v_fmt)
      || ' on ' || to_char(
        (o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)))
          at time zone s.timezone, 'FMDay FMDD FMMonth YYYY');
    if queue_notification(b.studio_id, b.member_id, 'free_booking_confirmed',
          jsonb_build_object('class_name', o.name,
            'day',  to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
            'cancel_deadline', v_cancel_deadline,
            'manage_link', v_manage,
            'book_url', member_portal_url(b.studio_id, '/book'),
            'reservation_line', v_resv_txt, 'reservation_html', v_resv_html,
            'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_deadline is not null and o.creator_campaign_id is not null then
    -- Decision 134 (a): a creator session booked under its minimum.
    if queue_notification(b.studio_id, b.member_id, 'creator_session_pending',
          jsonb_build_object('class_name', o.name,
            'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
            'date', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'cutoff', fmt_clock(v_deadline, s.timezone, v_fmt) || ' on '
                      || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'creator_url', member_portal_url(b.studio_id, '/creator'),
            -- Decision 134 (j): when they can still cancel, and what it costs after.
            'cancel_line', coalesce(creator_cancel_line_run(b.id), ''),
            -- Audit wording fixes, 7 Dec (2): the waiting sentence only while the
            -- session is still under its minimum (counted as the commitment sweep
            -- counts: booked, attended, no-show and pending seats, no coach joins).
            'waiting_line', case when creator_session_short_run(o.id)
                                 then 'We''re waiting for a few more creators to join and will confirm by '
                                      || fmt_clock(v_deadline, s.timezone, v_fmt) || ' on '
                                      || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth')
                                      || '. If it does not fill in time, your free class stays yours and you can pick another session straight away.'
                                 else '' end,
            'push_body', 'You''re booked for ' || fmt_clock(o.starts_at, s.timezone, v_fmt) || ' on '
                         || to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth') || '.'
                         || case when creator_session_short_run(o.id)
                                 then ' We''re waiting for a few more creators to join and will confirm by '
                                      || fmt_clock(v_deadline, s.timezone, v_fmt) || ' on '
                                      || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth') || '.'
                                 else '' end,
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif o.creator_campaign_id is not null then
    -- Decision 134 (j): a creator session that is already confirmed.
    if queue_notification(b.studio_id, b.member_id, 'creator_session_confirmed',
          creator_confirmed_payload_run(b.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_deadline is not null then
    if queue_notification(b.studio_id, b.member_id, 'flex_booking_pending',
          jsonb_build_object('class_name', o.name, 'when', v_when,
            'deadline_short', to_char(v_deadline at time zone s.timezone, 'FMDy ')
                              || fmt_clock(v_deadline, s.timezone, v_fmt),
            'deadline_long', fmt_clock(v_deadline, s.timezone, v_fmt) || ' on ' || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth YYYY'),
            'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  else
    if queue_notification(b.studio_id, b.member_id, 'booking_confirmed',
          jsonb_build_object('class_name', o.name, 'when', v_when, 'where_line', v_where,
                             'manage_link', v_manage,
                             'book_url', member_portal_url(b.studio_id, '/book'),
                             'free_first_line', v_ff_txt, 'free_first_html', v_ff_html,
                             'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  end if;

  -- Decision 128 (c): the reminder is queued by its own helper, so a rebook
  -- can queue it again for the new class.
  n := n + queue_booking_reminder_run(b.id);

  return n;
end $function$;

-- -----------------------------------------------------------------------------
-- 3. creator_cancel_line_run: left out once the cancel cut-off has passed (3)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.creator_cancel_line_run(p_booking_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_at timestamptz; v_tz text; v_fmt text;
begin
  select creator_cancel_by_run(b.id), s.timezone, coalesce(st.time_format, '24h')
    into v_at, v_tz, v_fmt
    from bookings b
    join studios s on s.id = b.studio_id
    left join studio_settings st on st.studio_id = b.studio_id
   where b.id = p_booking_id;
  if v_at is null then return null; end if;
  -- Audit wording fixes, 7 Dec (3): once the cut-off has passed there is
  -- nothing to cancel by, so the line is left out.
  if v_at <= now() then return null; end if;
  return 'Cancel by ' || fmt_clock(v_at, v_tz, v_fmt) || ' on '
         || to_char(v_at at time zone v_tz, 'FMDay FMDD FMMonth')
         || ' on your creator page if you cannot make it. After that, or if you do not come, '
         || 'your free creator class is used and cannot be rebooked.';
end $function$;

-- -----------------------------------------------------------------------------
-- 3. deliver_notification: the confirmed email's cancel line at send time (3)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.deliver_notification(p_notification_id uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; v_transport text; v_ics text; n notifications%rowtype; v_tok text;
begin
  select * into n from notifications where id = p_notification_id;

  -- Decision 134 (j): the creator reminder is filled when it goes out, so "We'll
  -- confirm by" appears only while the session is still undecided.
  if n.template_key = 'creator_session_reminder' and nullif(n.payload ->> 'booking_id', '') is not null then
    update notifications
       set payload = payload || coalesce(creator_reminder_payload_run((n.payload ->> 'booking_id')::uuid), '{}'::jsonb)
     where id = p_notification_id
    returning * into n;
  end if;

  -- Audit wording fixes, 7 Dec (3): the confirmed email reads its cancel line
  -- at send time, as the reminder above reads its whole payload.
  if n.template_key = 'creator_session_confirmed' and nullif(n.payload ->> 'booking_id', '') is not null then
    update notifications
       set payload = payload || jsonb_build_object('cancel_line',
                       coalesce(creator_cancel_line_run((n.payload ->> 'booking_id')::uuid), ''))
     where id = p_notification_id
    returning * into n;
  end if;

  if n.template_key = 'campaign' and n.member_id is not null
     and not notification_wanted(n.member_id, 'campaign') then
    update notifications set status = 'cancelled' where id = p_notification_id;
    return null;
  end if;

  select * into r from render_notification(p_notification_id);

  -- Decision 80a fix: a token that could not be filled never reaches a member
  -- (render_notification stripped it); record it so we see it.
  if r.stripped is not null and array_length(r.stripped, 1) > 0 then
    foreach v_tok in array r.stripped loop
      insert into notification_render_warnings (notification_id, studio_id, template_key, token)
      values (p_notification_id, n.studio_id, n.template_key, v_tok);
    end loop;
  end if;

  if nullif(r.to_email, '') is null then
    raise exception 'notification % has no recipient address', p_notification_id
      using errcode = 'PT422',
            hint = 'Queued with no member, no staff user and no payload to_email.';
  end if;

  v_ics := notification_ics(p_notification_id);

  v_transport := notification_setting('transport');
  if v_transport = 'resend' then
    -- Decision 125 (4): a reply address added to the studio's own (comma list).
    return send_via_resend(r.to_email, r.from_name,
                           nullif(concat_ws(', ', nullif(r.reply_to, ''),
                                            nullif(n.payload ->> 'reply_to_extra', '')), ''),
                           r.subject, r.text_body, r.html_body, v_ics,
                           notification_envelope_domain(n.template_key));
  end if;
  raise exception 'unknown transport %', v_transport using errcode = 'PT501';
end $function$;

-- -----------------------------------------------------------------------------
-- 4. creator_invite: winners_words and deliverables_words (4)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.creator_invite(p_applicant_ids uuid[], p_resend boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; v_studio uuid;
  v_member uuid; v_ms uuid; v_token text; v_link text; v_first text;
  sent int := 0; skipped jsonb := '[]'::jsonb; v_reason text;
  v_this date; v_next date; v_sel date; v_existing boolean; v_line text; v_studio_name text;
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
    -- Decision 134 (i): a review note is informational; it no longer refuses the invite.
    if v_reason is null and (a.email is null or a.email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then v_reason := 'no valid email'; end if;
    -- Decision 134 (g): coaches cannot be creators on their coach account.
    if v_reason is null and coalesce(creator_is_coach_email_run(a.studio_id, a.email), false) then
      v_reason := 'Coaches cannot join the creator programme on their coach account.';
    end if;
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

    -- Decision 134 (g): a member who already signs in is invited into that
    -- account (attached above): the email says so and links to sign in, then
    -- the creator page. Everyone else gets a personal link as before.
    v_existing := exists (select 1 from members m where m.id = v_member and m.user_id is not null);
    if v_existing then
      select name into v_studio_name from studios where id = a.studio_id;
      v_link := member_portal_url(a.studio_id, '/login?next=/creator');
      v_line := 'You already have an account with ' || coalesce(v_studio_name, 'us')
                || '. Open the app and tap Creator Collab, or sign in on the web.';
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (a.studio_id, auth.uid(), 'creator.attached_existing_account', 'creator_applicants', a.id,
              jsonb_build_object('member_id', v_member, 'resend', coalesce(p_resend, false)));
    else
      v_token := encode(gen_random_bytes(24), 'hex');
      insert into creator_invite_tokens (token_sha256, applicant_id, studio_id)
      values (encode(digest(v_token, 'sha256'), 'hex'), a.id, a.studio_id);
      v_link := member_portal_url(a.studio_id, '/creator/' || v_token);
      v_line := 'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed. You can set a password afterwards so you never need the link again.';
    end if;

    v_this := date_trunc('month', studio_today(a.studio_id)::timestamp)::date;
    v_next := (v_this + interval '1 month')::date;
    v_sel  := v_next + (coalesce(c.selection_day, 5) - 1);
    perform queue_notification(a.studio_id, v_member, 'creator_invitation',
      jsonb_build_object(
        'campaign_name', c.name,
        'invite_url', v_link,
        'account_line', v_line,
        'rights', coalesce(c.rights_text, ''),
        'cap', coalesce(c.monthly_cap, 24),
        'posting_days', coalesce(c.posting_days, 7),
        'winners', coalesce(c.winners_per_round, 3),
        -- Audit wording fixes, 7 Dec (4): the plural follows the count, and the
        -- deliverables come from the campaign's own list.
        'winners_words', creator_winners_words(c.winners_per_round),
        'deliverables_words', creator_deliverables_words(c.deliverables),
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
end $function$;

-- -----------------------------------------------------------------------------
-- 4. template_sample_context: the new tokens for a test send (2, 4)
-- -----------------------------------------------------------------------------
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
    'problem', 'it took 3.1 seconds to load', 'since', '9:30 AM');
end $function$;

-- -----------------------------------------------------------------------------
-- 5. creator_home: campaign_plan_ids (5)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.creator_home(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid;
begin
  if auth.uid() is null then return null; end if;
  select id into v_member from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null limit 1;
  if v_member is null then return jsonb_build_object('campaigns', '[]'::jsonb); end if;
  -- Decision 134 (f): the body lives in creator_home_run (shared with the staff preview).
  -- Audit wording fixes, 7 Dec (5): the campaign's own plans (the tryout and the
  -- prize), so the member's Home can leave them out of Classes left.
  return creator_home_run(p_studio_id, v_member)
         || jsonb_build_object('campaign_plan_ids',
              (select coalesce(jsonb_agg(distinct x), '[]'::jsonb)
                 from creator_campaigns c
                 cross join lateral unnest(array[c.tryout_plan_id, c.prize_plan_id]) x
                where c.studio_id = p_studio_id and x is not null));
end $function$;

-- -----------------------------------------------------------------------------
-- 9. members_list: active means can book now, as the dashboard counts it (9)
-- -----------------------------------------------------------------------------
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
  -- Decision 105 (a): every value a dashboard or banner link can pass.
  v_filter text := coalesce(p_filter, 'all');
  v_known boolean := coalesce(p_filter, 'all') in (
    'all','active','leads','unpaid','free_pending','attention','creators','deleted',
    'can_book','attended_30d','joined_month','payment_failed','payment','past_due','never_invited',
    'band:healthy','band:new','band:drifting','band:at_risk','band:insufficient_history');
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s members' using errcode = 'PT403';
  end if;
  select timezone, country into v_tz, v_country from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  with base as (
    select * from member_plan_overview(p_studio_id)
  ),
  -- Decision 105 (a): the same rows the dashboard counts read.
  lf as (
    select * from member_link_flags_run(p_studio_id)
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
      -- Audit wording fixes, 7 Dec (9): one definition of an active member, the
      -- 105 (a) can_book flag the dashboard tile counts.
      'active',        count(*) filter (where not creator_only
                                          and exists (select 1 from lf where lf.id = searched.id and lf.can_book)),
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
               when 'active'       then exists (select 1 from lf where lf.id = s.id and lf.can_book)
               when 'leads'        then status = 'lead'
               when 'unpaid'       then has_unpaid_booking
               when 'free_pending' then plan_state = 'free_only' and free_stage = 'booked'
               when 'attention'    then has_fee_due or has_duplicate or needs_waiver
               -- Decision 105 (a): the dashboard and banner links.
               when 'can_book'       then exists (select 1 from lf where lf.id = s.id and lf.can_book)
               when 'attended_30d'   then exists (select 1 from lf where lf.id = s.id and lf.attended_30d)
               when 'joined_month'   then exists (select 1 from lf where lf.id = s.id and lf.joined_month)
               when 'payment_failed' then exists (select 1 from lf where lf.id = s.id and lf.payment_failed)
               when 'payment'        then exists (select 1 from lf where lf.id = s.id and lf.payment_failed)
               when 'past_due'       then exists (select 1 from lf where lf.id = s.id and lf.past_due)
               when 'never_invited'  then exists (select 1 from lf where lf.id = s.id and lf.never_invited)
               else case when v_known and p_filter like 'band:%'
                         then exists (select 1 from lf where lf.id = s.id and lf.health_band = substr(p_filter, 6))
                         else true end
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
    'page_size', v_size,
    -- Decision 105 (a): an unknown value lists everyone, and says so.
    'filter', case when v_known then v_filter else 'all' end,
    'filter_known', v_known
  ) into v_result;

  return v_result;
end $function$;

-- -----------------------------------------------------------------------------
-- 9. dashboard_activity: Creator Collab, not creator_collab (9)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_activity(p_studio_id uuid, p_limit integer DEFAULT 12)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_rows jsonb; v_ever int;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'the activity feed is for owners and managers' using errcode = 'PT403';
  end if;

  select count(*) into v_ever from timeline_events where studio_id = p_studio_id;

  select coalesce(jsonb_agg(to_jsonb(x) order by x.occurred_at desc), '[]'::jsonb)
    into v_rows from (
    -- Audit wording fixes, 7 Dec (9): a readable source in the feed.
    select te.id, te.type, te.title, replace(te.description, 'creator_collab', 'Creator Collab') as description, te.occurred_at,
           te.member_id, m.first_name || ' ' || m.last_name as member_name,
           '/members/' || te.member_id as href,
           -- The AMOUNT and the STATUS, which migration 021 has always put in
           -- the metadata and this reader was throwing away.
           (te.metadata ->> 'amount_cents')::bigint as amount_cents,
           te.metadata ->> 'currency'  as currency,
           te.metadata ->> 'status'    as payment_status
      from timeline_events te join members m on m.id = te.member_id
     where te.studio_id = p_studio_id
     order by te.occurred_at desc
     limit greatest(1, least(p_limit, 50))) x;

  return jsonb_build_object(
    'state', case when v_ever = 0 then 'empty' else 'ok' end,
    'items', v_rows,
    'empty_hint', 'Attendance, payments, membership changes and messages, newest first. Fills in as soon as anybody visits or pays.');
end $function$;

-- -----------------------------------------------------------------------------
-- 9. rebuild_timeline_rows: Creator Collab (9)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rebuild_timeline_rows(p_member_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio uuid;
  n int;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if not found then
    raise exception 'no such member' using errcode = 'PT404';
  end if;

  delete from timeline_events where member_id = p_member_id;

  insert into timeline_events (studio_id, member_id, type, occurred_at, title, description, ref_table, ref_id)
  select v_studio, p_member_id, 'joined',
         (m.joined_on::timestamp at time zone s.timezone),
         'Joined the studio',
         case when m.source is null then null else 'Came via ' || replace(m.source, 'creator_collab', 'Creator Collab') end,
         'members', m.id
    from members m join studios s on s.id = m.studio_id
   where m.id = p_member_id;

  insert into timeline_events (studio_id, member_id, type, occurred_at, title, description, ref_table, ref_id)
  select v_studio, p_member_id, 'attended', ci.checked_in_at,
         coalesce(o.name, 'Visit'),
         case when o.id is null
              then 'Imported from your previous system — the class is not known'
              else null end,
         'check_ins', ci.id
    from check_ins ci
    left join class_occurrences o on o.id = ci.occurrence_id
   where ci.member_id = p_member_id;

  insert into timeline_events (studio_id, member_id, type, occurred_at, title, description, ref_table, ref_id)
  select v_studio, p_member_id, 'cancelled',
         coalesce(b.cancelled_at, b.booked_at),
         case when b.is_late_cancel then 'Cancelled late' else 'Cancelled' end,
         o.name,
         'bookings', b.id
    from bookings b
    left join class_occurrences o on o.id = b.occurrence_id
   where b.member_id = p_member_id
     and b.status in ('cancelled', 'late_cancelled');

  insert into timeline_events (studio_id, member_id, type, occurred_at, title, description, ref_table, ref_id, metadata)
  select v_studio, p_member_id, 'payment',
         coalesce(p.paid_at, p.created_at),
         case p.status
           when 'succeeded'          then 'Paid'
           when 'failed'             then 'Payment failed'
           when 'refunded'           then 'Refunded'
           when 'partially_refunded' then 'Partly refunded'
           else 'Payment pending'
         end,
         p.description,
         'payments', p.id,
         jsonb_build_object('amount_cents', p.amount_cents, 'currency', p.currency,
                            'status', p.status)
    from payments p
   where p.member_id = p_member_id;

  insert into timeline_events (studio_id, member_id, type, occurred_at, title, description, ref_table, ref_id)
  select v_studio, p_member_id, 'membership_changed',
         coalesce(ms.starts_on::timestamptz, ms.created_at),
         'Started on ' || pl.name,
         null,
         'memberships', ms.id
    from memberships ms join membership_plans pl on pl.id = ms.plan_id
   where ms.member_id = p_member_id;

  -- A draft is not an event. Only a message that has left the desk appears.
  insert into timeline_events (studio_id, member_id, type, occurred_at, title, description, actor_user_id, ref_table, ref_id, metadata)
  select v_studio, p_member_id, 'message_sent',
         coalesce(msg.sent_at, msg.updated_at),
         'Message sent',
         msg.subject,
         msg.created_by,
         'messages', msg.id,
         jsonb_build_object('status', msg.status, 'template_key', msg.template_key)
    from messages msg
   where msg.member_id = p_member_id
     and msg.status in ('queued', 'sent');

  -- Decision 78: a retention task marked contacted is logged, the same shape and
  -- fields as mark_task_contacted writes, so a rebuild reproduces it exactly.
  insert into timeline_events (studio_id, member_id, type, occurred_at, title, description, actor_user_id, ref_table, ref_id)
  select v_studio, p_member_id, 'contacted',
         mt.contacted_at, 'Contacted', mt.reason, mt.contacted_by,
         'member_tasks', mt.id
    from member_tasks mt
   where mt.member_id = p_member_id
     and mt.status = 'contacted' and mt.contacted_at is not null;

  select count(*) into n from timeline_events where member_id = p_member_id;
  return n;
end $function$;

-- -----------------------------------------------------------------------------
-- 9. member_activity: Creator Collab (9)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.member_activity(p_member_id uuid, p_from date, p_to date)
 RETURNS TABLE(at timestamp with time zone, kind text, title text, detail text, credit_delta integer, balance_after integer, amount_cents integer, currency text, occurrence_id uuid, booking_id uuid, membership_id uuid, plan_name text, due_cents integer, is_free_first boolean, occurrence_start timestamp with time zone, instructor_first text, credits_left_after integer, payment_method text, recorded_by_name text, plan_classes integer, plan_valid_to date, unused_credits integer, payment_source text, is_paid boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_studio uuid; v_is_staff boolean; v_owns boolean;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  v_owns := exists (select 1 from members m where m.id = p_member_id and m.user_id = auth.uid());
  v_is_staff := coalesce(is_desk_up(v_studio), false) or is_service_context();
  if not (v_owns or v_is_staff) then
    raise exception 'that is not your statement' using errcode = 'PT403';
  end if;

  return query
  with led as (
    select cl.id, cl.delta, cl.reason::text as reason, cl.booking_id, cl.membership_id,
           cl.created_at,
           (sum(cl.delta) over (order by cl.created_at, cl.id))::int as bal,
           (sum(cl.delta) over (partition by cl.membership_id order by cl.created_at, cl.id))::int as membership_bal
      from credit_ledger cl
     where cl.member_id = p_member_id
  ),
  -- A purchase payment claims the Nth 'purchase' ledger row of its membership;
  -- a refunded payment claims the Nth negative 'manual' row of its membership.
  -- Rank joins, so each ledger id is claimed at most once; a grant with no
  -- payment (e.g. a complimentary membership) stays unclaimed and surfaces as its
  -- own "Credits added" line.
  purch_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'purchase' and membership_id is not null),
  purch_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.paid_at, p.created_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and p.status in ('succeeded', 'partially_refunded')),
  pay_grant as (
    select pp.payment_id, pl.id as ledger_id
      from purch_pay pp join purch_led pl on pl.membership_id = pp.membership_id and pl.rn = pp.rn),
  forfeit_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'manual' and delta < 0 and membership_id is not null),
  refund_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.refunded_at, p.updated_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and (p.refunded_at is not null or p.status in ('refunded', 'partially_refunded'))),
  pay_forfeit as (
    select rp.payment_id, fl.id as ledger_id
      from refund_pay rp join forfeit_led fl on fl.membership_id = rp.membership_id and fl.rn = rp.rn),
  ev as (
    -- Decision 95: a flex-rescue email was sent (staff only).
    select coalesce(nt.sent_at, nt.scheduled_for, nt.created_at) as at,
           'rescue_email' as kind, 'Rescue email sent' as title,
           case when nt.template_key = 'flex_rescue_2days'
                then 'Flex class still needs numbers'
                else 'Last call to move the booking' end as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from notifications nt
     where nt.member_id = p_member_id and v_is_staff
       and nt.template_key in ('flex_rescue_2days','flex_rescue_final','free_rescue_2days','free_rescue_final')
    union all
    -- joined (staff only)
    select m.joined_on::timestamptz as at, 'joined' as kind, 'Joined the studio' as title,
           nullif('Came via ' || replace(coalesce(m.source, ''), 'creator_collab', 'Creator Collab'), 'Came via ') as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from members m where m.id = p_member_id and v_is_staff and m.joined_on is not null
    union all
    -- Decision 97: invited a guest (this member is the host). Derived from
    -- the invite snapshot, so it survives the guest's deletion or merge.
    select gp.invited_at as at, 'invited_guest' as kind,
           'Invited ' || coalesce(g.first_name, 'a guest') || ' to ' || coalesce(o.name, ct.name, 'a class') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
      join class_occurrences o on o.id = gp.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
      left join members g on g.id = gp.guest_member_id
     where gp.host_member_id = p_member_id and gp.invited_at is not null
    union all
    -- Decision 97: invited by a host (this member is the guest). The host
    -- name is the invite snapshot, surviving the host's deletion or merge.
    select gp.invited_at as at, 'invited_by' as kind,
           'Invited by ' || coalesce(gp.host_name_at_invite, 'a member') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
     where gp.guest_member_id = p_member_id and gp.host_member_id is not null and gp.invited_at is not null
    union all
    -- Decision 124: a member's own plan change (cancel, switch, freeze, undo,
    -- rescue). From membership_events, which carry the sentence as the title.
    select me.created_at as at, 'plan_change' as kind,
           coalesce(me.metadata->>'title', 'Plan changed') as title,
           nullif(me.metadata->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, me.membership_id
      from membership_events me
      join memberships msx on msx.id = me.membership_id
     where msx.member_id = p_member_id
       and me.type in ('plan_cancel_requested','plan_cancel_undone','plan_switch_requested',
                       'plan_switch_undone','plan_rescue_accepted','member_frozen',
                       'member_freeze_changed','member_unfrozen','member_freeze_called_off',
                       'plan_ended_as_asked')
    union all
    -- Decision 97 (a): a member merged into this account (staff only). Read from
    -- the member.merged audit row so a past merge shows and the removed email survives.
    select al.created_at as at, 'merged' as kind,
           'Merged ' || coalesce(al.before->>'removed_email', 'an account') || ' into this account' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'member.merged' and v_is_staff
       and (al.after->>'merged_into')::uuid = p_member_id
    union all
    -- Decision 100: a staff member booked a class for this member (staff only).
    -- Read from the booking.booked_by_staff audit row so the attribution survives.
    select al.created_at as at, 'booked_by_staff' as kind,
           'Booked by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(' with ' || (al.after->>'source'), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'booking.booked_by_staff' and v_is_staff
       and al.entity_id = p_member_id
    union all
    -- Decision 90 (a): a friend brought to a class, on the host and on the
    -- friend, from the friend.booked audit row so the names survive.
    select al.created_at as at, 'friend_brought' as kind,
           case when (al.after->>'host_member_id')::uuid = p_member_id
                then 'Brought ' || coalesce(al.after->>'friend_first', 'a friend') || ' to ' || coalesce(al.after->>'class_name', 'a class')
                else 'Invited by ' || coalesce(al.after->>'host_first', 'a member') || ' to ' || coalesce(al.after->>'class_name', 'a class') end as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'friend.booked'
       and ((al.after->>'host_member_id')::uuid = p_member_id
            or (al.after->>'friend_member_id')::uuid = p_member_id)
    union all
    -- Decision 90 (a) / 103 (n): the studio marked the reservation fee to be paid at the studio.
    select al.created_at as at, 'fee_pay_at_studio' as kind,
           'Pays the reservation fee at the studio' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
      join bookings bx on bx.id = al.entity_id
     where al.action = 'reservation.pay_at_studio' and al.entity_table = 'bookings'
       and bx.member_id = p_member_id
    union all
    -- Decision 92 (b): removed from a class by staff. From the audit row, so the
    -- class name and the staff first name survive.
    select al.created_at as at, 'removed_by_studio' as kind,
           'Removed from ' || coalesce(al.after->>'class_name', 'a class')
             || ' by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.removed_by_staff' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 121: studio credit added, sent, received or removed (from the audit).
    select al.created_at as at,
           case al.action when 'member.credit_added' then 'credit_added_studio'
                          when 'member.credit_transferred_out' then 'credit_sent'
                          when 'member.credit_transferred_in' then 'credit_received'
                          else 'credit_removed' end as kind,
           case al.action when 'member.credit_added' then 'Studio credit added'
                          when 'member.credit_transferred_out' then 'Credit sent to ' || coalesce(al.after->>'to_first', 'another member')
                          when 'member.credit_transferred_in' then 'Credit from ' || coalesce(al.after->>'from_first', 'another member')
                          else 'Credit removed' end as title,
           case when v_is_staff then coalesce(nullif(al.after->>'reason', ''), nullif(al.after->>'note', '')) end as detail,
           null::uuid, coalesce((al.after->>'amount_cents')::int, (al.before->>'amount_cents')::int),
           (select s.currency::text from studios s where s.id = v_studio),
           null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.entity_id = p_member_id
       and al.action in ('member.credit_added', 'member.credit_transferred_out',
                         'member.credit_transferred_in', 'member.credit_removed')
    union all
    -- Decision 36 (a): staff returned what a late cancel took (staff only). The
    -- credit itself rides the cancellation row, which claims its ledger entry.
    select al.created_at as at, 'credit_returned' as kind,
           'Credit returned by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(': ' || nullif(al.after->>'note', ''), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.credit_returned_by_studio' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 35 (b): marked a no-show from the roster (staff only).
    select al.created_at as at, 'marked_no_show' as kind,
           'Marked no-show by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           nullif(al.after->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.marked_no_show' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id

    union all
    -- booked / waitlisted / free first
    select b.booked_at,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'reservation_hold'
                when b.status = 'waitlisted' then 'waitlisted'
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'free_first'
                else 'booked' end,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'Payment pending for ' || coalesce(o.name, 'a class')
                when b.status = 'waitlisted' then 'Joined the waitlist for ' || coalesce(o.name, 'a class')
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'Booked a free first class — ' || coalesce(o.name, 'a class')
                when b.payment_source = 'group' then
                     (select case when gb.is_host
                                  then 'Group booking — ' || coalesce(o.name, 'a class') || ' · ' || mp.name
                                  else 'Booked by ' || hm.first_name || ' · ' || mp.name end
                        from group_bookings gb
                        join group_purchases gpu on gpu.id = gb.group_purchase_id
                        join membership_plans mp on mp.id = gpu.plan_id
                        join members hm on hm.id = gpu.host_member_id
                       where gb.booking_id = b.id)
                else 'Booked ' || coalesce(o.name, 'a class') end,
           case when b.payment_source = 'group' then
                  (select case when gb.is_host then (
                            select string_agg(coalesce(nullif(m2.first_name,''), m2.email), ', ')
                              from group_bookings gb2 join members m2 on m2.id = gb2.member_id
                             where gb2.group_purchase_id = gb.group_purchase_id and not gb2.is_host)
                          end
                     from group_bookings gb where gb.booking_id = b.id)
                when exists (select 1 from waitlist_offers wo where wo.booking_id = b.id and wo.outcome = 'accepted')
                then 'From the waitlist' end,
           b.credit_entry_id, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.status in ('booked','attended','no_show','cancelled','late_cancelled','waitlisted','pending_payment')
    union all
    -- cancelled (carries the cancellation_refund, or 0 "class used")
    select b.cancelled_at,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'hold_released_staff' else 'hold_released' end)
                when b.release_reason = 'studio_released' then 'studio_cancelled'
                when b.status = 'late_cancelled' or b.is_late_cancel then 'late_cancelled'
                else 'cancelled' end,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'Hold released by the studio' else 'Hold released, not paid' end)
                when b.release_reason = 'studio_released' then 'Studio cancelled ' || coalesce(o.name, 'a class')
                when b.status = 'late_cancelled' or b.is_late_cancel then 'Cancelled late — ' || coalesce(o.name, 'a class')
                else 'Cancelled ' || coalesce(o.name, 'a class') end,
           case when b.release_reason = 'studio_released' then 'Credit returned'
                when (b.status = 'late_cancelled' or b.is_late_cancel)
                     and not exists (select 1 from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund')
                then 'Class used' end,
           (select cl.id from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund' order by cl.created_at, cl.id limit 1),
           null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from audit_logs al
                        where al.action = 'booking.removed_by_staff' and al.entity_id = b.id)
    union all
    -- checked in / attended
    select ci.checked_in_at, 'attended',
           case when o.id is null then 'Attended a class (imported)' else 'Attended ' || o.name end,
           null, null::uuid, null, null, ci.occurrence_id, ci.booking_id, null
      from check_ins ci left join class_occurrences o on o.id = ci.occurrence_id
     where ci.member_id = p_member_id
    union all
    -- no-show
    select coalesce(b.no_show_at, o.ends_at, b.updated_at), 'no_show',
           'Did not attend ' || coalesce(o.name, 'a class'), null,
           null::uuid, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status = 'no_show'
    union all
    -- purchase / refund / failed payment (carries the matched grant/forfeit)
    select coalesce(p.paid_at, p.created_at),
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'refund'
                when p.status = 'failed' then 'payment_failed'
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'reservation_fee_kept'
                when p.kind = 'reservation_fee' then 'reservation_fee_paid'
                else 'purchase' end,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'Refund — ' || coalesce(p.description, 'a payment')
                when p.status = 'failed' then 'Payment failed — ' || coalesce(p.description, 'a payment')
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'Reservation fee kept'
                when p.kind = 'reservation_fee' then 'Reservation fee paid'
                else 'Bought ' || coalesce(p.description, 'a plan') end,
           null,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded')
                then (select ledger_id from pay_forfeit pf where pf.payment_id = p.id)
                when p.status = 'failed' then null
                else (select ledger_id from pay_grant pg where pg.payment_id = p.id) end,
           case when p.refunded_at is not null then coalesce(p.refunded_cents, p.amount_cents) else p.amount_cents end,
           p.currency, null::uuid, p.booking_id, p.membership_id
      from payments p where p.member_id = p_member_id
    union all
    -- rescheduled / instructor changed, for occurrences the member holds a live booking on
    select oe.at,
           case when oe.kind = 'moved' then 'rescheduled' else 'instructor_changed' end,
           case when oe.kind = 'moved' then 'Class rescheduled — ' || coalesce(o.name, 'a class')
                else 'Instructor changed — ' || coalesce(o.name, 'a class') end,
           null, null::uuid, null, null, oe.occurrence_id, null, null
      from occurrence_events oe left join class_occurrences o on o.id = oe.occurrence_id
     where oe.kind in ('moved','instructor_changed')
       and exists (select 1 from bookings b where b.occurrence_id = oe.occurrence_id
                    and b.member_id = p_member_id and b.status <> 'cancelled')
    union all
    -- message_sent (staff only)
    select coalesce(msg.sent_at, msg.updated_at), 'message_sent', 'Message sent', msg.subject,
           null::uuid, null, null, null, null, null
      from messages msg
     where msg.member_id = p_member_id and v_is_staff and msg.status in ('queued','sent')
    union all
    -- contacted (staff only) — a task contacted the old way (no member_contacts
    -- row). A task linked to a contact (contact_id set) shows via the arm below.
    select mt.contacted_at, 'contacted', 'Contacted', mt.reason,
           null::uuid, null, null, null, null, null
      from member_tasks mt
     where mt.member_id = p_member_id and v_is_staff
       and mt.status = 'contacted' and mt.contacted_at is not null
       and mt.contact_id is null
    union all
    -- Decision 79: retention outreach logged in member_contacts (staff only).
    select mc.contacted_at, 'contacted',
           case when mc.method = 'email' then 'Emailed'
                when mc.method = 'viber' then 'Contacted (Viber)'
                when mc.method = 'call'  then 'Called'
                else 'Contacted (in person)' end
             || coalesce(' by ' || nullif(pr.full_name, ''), ''),
           mc.subject,
           null::uuid, null, null, null, null, null
      from member_contacts mc
      left join profiles pr on pr.id = mc.staff_id
     where mc.member_id = p_member_id and v_is_staff
    union all
    -- Decision 83 (a): a plan that ended (expired, or ended by staff) — NOT
    -- a refund, which tells its own story. Claims the end-forfeit ledger row
    -- so it is not also a bare "Credit adjustment"; unused = classes forfeited.
    select coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz), 'plan_ended', 'Plan ended', null,
           (select cl.id from led cl
             where cl.membership_id = ms2.id and cl.reason = 'manual' and cl.delta < 0
               and cl.id not in (select ledger_id from pay_forfeit)
             order by cl.created_at desc, cl.id desc limit 1),
           null, null, null::uuid, null, ms2.id
      from memberships ms2
     where ms2.member_id = p_member_id
       and ms2.status in ('cancelled','expired')
       and coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz) is not null
       and not exists (select 1 from payments p where p.membership_id = ms2.id
                        and (p.refunded_at is not null or p.status in ('refunded','partially_refunded')))
    union all
    -- Decision 103(e): reservation credit granted (attended, on-time cancel, or a
    -- lost seat). From member_credits, which the Journey did not read before.
    select mc.created_at, 'reservation_credit_back', 'Fee credited back', null::text,
           null::uuid, mc.amount_cents, mc.currency::text, null::uuid, mc.booking_id, null::uuid
      from member_credits mc
     where mc.member_id = p_member_id and mc.voided_at is null
       and mc.reason in ('reservation_credit', 'reservation_lost_seat')
    union all
    -- Decision 103(e): a released hold re-booked after the payment, or a
    -- reservation covered by credit. From audit_logs (entity = the booking).
    select al.created_at,
           case when al.action = 'reservation.credit_used' then 'reservation_credit_used'
                else 'reservation_restored' end,
           case when al.action = 'reservation.credit_used' then 'Credit used for a reservation'
                else 'Seat restored after payment' end,
           null::text, null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.entity_table = 'bookings'
       and al.action in ('reservation.restored', 'reservation.repaired', 'reservation.credit_used')
       and exists (select 1 from bookings b where b.id = al.entity_id and b.member_id = p_member_id)
  ),
  claimed as (select distinct ledger_id from ev where ledger_id is not null),
  -- ledger rows no event claims: complimentary grants, manual adjustments,
  -- lockout, merch. Shown as their own credit lines.
  adj as (
    select l.created_at as at,
           case when l.reason = 'booking' then 'credit_used'
                when l.delta >= 0 then 'credits_added' else 'credit_adjustment' end as kind,
           case when l.reason = 'booking' then 'Class credit used'
                when l.reason = 'cancellation_refund' then 'Credit returned'
                when l.delta >= 0 then 'Credits added' else 'Credit adjustment' end as title,
           null::text as detail, l.id as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, l.booking_id, l.membership_id
      from led l where l.id not in (select ledger_id from claimed where ledger_id is not null)
  ),
  all_rows as (
    select * from ev
    union all
    select * from adj
  )
  select
    x.at, x.kind, x.title, x.detail,
    coalesce(l.delta, 0) as credit_delta,
    coalesce(l.bal,
             (select l2.bal from led l2 where l2.created_at <= x.at order by l2.created_at desc, l2.id desc limit 1),
             0) as balance_after,
    x.amount_cents, x.currency, x.occurrence_id, x.booking_id, x.membership_id,
    -- Decision 83. plan_name: the plan a booking drew from, a cancellation or a
    -- no-show consumed/returned to, or the ended plan. null on every other kind.
    case when x.kind in ('booked','cancelled','late_cancelled','studio_cancelled','no_show','plan_ended')
         then mp.name end as plan_name,
    -- due_cents: a LIVE unpaid drop-in booking only — the cheapest active public
    -- drop_in plan price, what Pay-now charges (bookings store no per-row price).
    case when x.kind = 'booked' and exists (
           select 1 from bookings b
            where b.id = x.booking_id and b.payment_source = 'drop_in' and b.status = 'booked'
              and not exists (select 1 from payments p
                               where p.booking_id = b.id and p.status in ('succeeded','partially_refunded')))
         then (select dp.price_cents from membership_plans dp
                where dp.studio_id = v_studio and dp.type = 'drop_in'
                  and dp.visibility = 'public' and dp.status = 'active'
                order by dp.price_cents asc, dp.sort_order asc, dp.id limit 1)
         end as due_cents,
    -- is_free_first: true on a free-first comp booking AND on its later cancel /
    -- no-show rows, so the helper can say "Free class used" / "Free class kept".
    (x.booking_id is not null and exists (
       select 1 from bookings b join guest_passes gp on gp.guest_booking_id = b.id
        where b.id = x.booking_id and b.payment_source = 'comp' and gp.host_member_id is null))
      as is_free_first,
    -- Decision 83 (a): the class instant + instructor, for the "{Day} {date},
    -- {time} with {instructor}" line (rowLine renders in the studio timezone).
    occ.starts_at as occurrence_start,
    nullif(split_part(coalesce(inst.display_name, ''), ' ', 1), '') as instructor_first,
    -- credits_left_after: the plan balance after this row. A no-show and a late
    -- cancel that used the credit carry no ledger of their own (the credit was
    -- spent at booking), so read that booking's consume row; a late cancel that
    -- refunded (consumes-off) has a refund ledger row, so coalesce keeps it. null
    -- = no plan credit touched (free first, unlimited, drop-in, money rows).
    case when x.kind in ('no_show','late_cancelled')
         then coalesce(l.membership_bal,
                       (select l2.membership_bal from led l2 join bookings b2 on b2.credit_entry_id = l2.id
                         where b2.id = x.booking_id))
         else l.membership_bal end as credits_left_after,
    -- payment_method / recorded_by_name: the money row's own payment (lateral,
    -- keyed on member + the arm's `at`). recorded_by is null for an online
    -- payment, so recorded_by_name is null unless it was taken at the desk.
    pm.method as payment_method,
    rec.full_name as recorded_by_name,
    case when x.kind = 'purchase' then coalesce(mp.credits, mp.credits_per_period) end as plan_classes,
    case when x.kind = 'purchase' then ms.expires_on end as plan_valid_to,
    case when x.kind = 'plan_ended' then abs(coalesce(l.delta, 0)) end as unused_credits,
    -- Decision 83 (a) follow-up: the booking's own payment_source (comp / drop_in /
    -- class_pack / membership / group), null for a non-booking row; and whether a
    -- booking row has a succeeded or partially_refunded payment, null otherwise.
    -- rowLine reads these to say "Complimentary" vs "Drop-in, paid" vs "due".
    (select b.payment_source::text from bookings b where b.id = x.booking_id) as payment_source,
    case when x.booking_id is not null
         then exists (select 1 from payments p
                       where p.booking_id = x.booking_id and p.status in ('succeeded','partially_refunded'))
         end as is_paid
  from all_rows x
  left join led l on l.id = x.ledger_id
  left join memberships ms on ms.id = x.membership_id
  left join membership_plans mp on mp.id = ms.plan_id
  left join class_occurrences occ on occ.id = x.occurrence_id
  left join instructors inst on inst.id = occ.instructor_id
  left join lateral (
    select p2.method, p2.recorded_by
      from payments p2
     where x.kind in ('purchase','refund','payment_failed')
       and p2.member_id = p_member_id
       and coalesce(p2.paid_at, p2.created_at) = x.at
     order by p2.id limit 1) pm on true
  left join profiles rec on rec.id = pm.recorded_by
  where x.at is not null and x.at::date between p_from and p_to
  order by x.at desc, x.kind;
end $function$;

-- -----------------------------------------------------------------------------
-- 11. sweep_flex_rescue: {time} and {cutoff_time} in both rescue emails (11)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sweep_flex_rescue(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r record; s studios%rowtype; st studio_settings%rowtype; v_tz text; v_fmt text;
  v_min int; v_booked int; v_n_more int; v_deadline timestamptz; v_send timestamptz;
  v_html text; v_txt text; v_day text; v_cutoff text; v_two int := 0; v_fin int := 0; v_key text;
  v_tpl2 text; v_tplf text; v_time text;
begin
  for r in
    select b.id as booking_id, b.member_id, o.id as occ_id, o.studio_id, o.starts_at,
           coalesce(nullif(o.name, ''), ct.name) as class_name,
           coalesce(o.minimum_bookings, 0) as min_src,
           (b.payment_source = 'comp' and exists (
              select 1 from guest_passes gp
               where gp.guest_booking_id = b.id and gp.host_member_id is null)) as is_free_first
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join class_types ct on ct.id = o.class_type_id
     where b.status in ('booked','pending_payment')
       -- Decision 133: a coach's join booking is never asked to rescue a class.
       and not coalesce(b.is_join, false)
       and o.status = 'scheduled'
       and o.flex
       -- Decision 134 (a): a creator cannot move to the Book list, so no rescue.
       and o.creator_campaign_id is null
       and o.flex_reached_minimum_at is null
       and o.committed_at is null
       and o.starts_at > p_now
       and o.starts_at < p_now + interval '9 days'
  loop
    select * into s from studios where id = r.studio_id;
    select * into st from studio_settings where studio_id = r.studio_id;
    v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
    v_min := greatest(coalesce(nullif(r.min_src, 0),
                               coalesce(st.flex_min_bookings, 1)), 1);
    -- Decision 133: "{n} more to go" counts paying members only.
    v_booked := occurrence_seats_taken(r.occ_id)
                - (select count(*)::int from bookings jb
                    where jb.occurrence_id = r.occ_id and coalesce(jb.is_join, false)
                      and jb.status in ('booked','pending_payment'));
    v_n_more := greatest(v_min - v_booked, 1);
    v_day := to_char(r.starts_at at time zone v_tz, 'FMDay FMDD FMMonth');
    -- Decision 95(a): a free first class gets the free twin, same keys/payload.
    v_tpl2 := case when r.is_free_first then 'free_rescue_2days' else 'flex_rescue_2days' end;
    v_tplf := case when r.is_free_first then 'free_rescue_final' else 'flex_rescue_final' end;
    -- Audit wording fixes, 7 Dec (11): both emails carry the class time and the
    -- cut-off, the tokens the templates name.
    v_time := fmt_clock(r.starts_at, v_tz, v_fmt);
    select deadline_at into v_deadline from flex_deadline_for_run(r.occ_id);
    v_cutoff := case when v_deadline is null then ''
                     else to_char(v_deadline at time zone v_tz, 'FMDy FMDD FMMon, ') || fmt_clock(v_deadline, v_tz, v_fmt) end;

    if (p_now at time zone v_tz)::date = (r.starts_at at time zone v_tz)::date - 2 then
      v_send := quiet_hours_shift(
        ((r.starts_at at time zone v_tz)::date - 2 + time '10:00') at time zone v_tz, v_tz);
      v_key := 'flex_rescue_2days:' || r.booking_id::text;
      if not exists (select 1 from notifications where dedupe_key = v_key) then
        select html, txt into v_html, v_txt from flex_rescue_block(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, v_tpl2,
          jsonb_build_object('class_name', r.class_name, 'day', v_day, 'n_more', v_n_more,
            'time', v_time, 'cutoff_time', v_cutoff,
            'class_list_core', v_html, 'class_list_core_text', v_txt,
            'studio_name', s.name, 'occurrence_id', r.occ_id),
          v_key, greatest(v_send, p_now));
        v_two := v_two + 1;
      end if;
    end if;

    select deadline_at into v_deadline from flex_deadline_for_run(r.occ_id);
    if v_deadline is not null
       and p_now >= v_deadline - make_interval(hours => coalesce(st.flex_rescue_hours_before, 3))
       and p_now < r.starts_at then
      v_cutoff := to_char(v_deadline at time zone v_tz, 'FMDy FMDD FMMon, ') || fmt_clock(v_deadline, v_tz, v_fmt);
      v_key := 'flex_rescue_final:' || r.booking_id::text;
      if not exists (select 1 from notifications where dedupe_key = v_key) then
        select html, txt into v_html, v_txt from flex_rescue_block(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, v_tplf,
          jsonb_build_object('class_name', r.class_name, 'day', v_day, 'n_more', v_n_more,
            'time', v_time, 'cutoff_time', v_cutoff, 'class_list_core', v_html, 'class_list_core_text', v_txt,
            'studio_name', s.name, 'occurrence_id', r.occ_id),
          v_key, p_now);
        v_fin := v_fin + 1;
      end if;
    end if;
  end loop;
  return jsonb_build_object('two_day', v_two, 'final', v_fin);
end $function$;

-- -----------------------------------------------------------------------------
-- 12. demand_signal_record: deleted_at is null (12)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.demand_signal_record(p_occurrence_id uuid, p_kind text, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; v_member uuid;
begin
  if p_kind is null or p_kind not in ('open', 'refused') then return false; end if;
  select o.studio_id into v_studio from class_occurrences o where o.id = p_occurrence_id;
  if v_studio is null then return false; end if;
  select m.id into v_member from members m
   where m.studio_id = v_studio and m.user_id = auth.uid()
     -- Audit wording fixes, 7 Dec (12): never a deleted member row.
     and m.deleted_at is null
   order by m.created_at limit 1;
  if v_member is null then return false; end if;
  if p_kind = 'open' and exists (
       select 1 from demand_signals s
        where s.member_id = v_member and s.occurrence_id = p_occurrence_id and s.kind = 'open'
          and s.created_at > now() - interval '30 minutes') then
    return false;
  end if;
  if (select count(*) from demand_signals s
       where s.member_id = v_member and s.created_at > now() - interval '1 hour') >= 120 then
    return false;
  end if;
  insert into demand_signals (studio_id, member_id, occurrence_id, kind, reason)
  values (v_studio, v_member, p_occurrence_id, p_kind,
          case when p_kind = 'refused' then left(nullif(btrim(p_reason), ''), 60) end);
  return true;
end $function$;

-- -----------------------------------------------------------------------------
-- The platform defaults, by anchored replace. Each anchor must be found exactly
-- once, or the migration stops.
-- -----------------------------------------------------------------------------
do $$
declare r record; v text; n int;
begin
  for r in select * from (values
    -- (2) creator_session_pending
    ('creator_session_pending', 'text_body',
     E'You''re booked for {time} on {date}. We''re waiting for a few more creators to join and will confirm by {cutoff}.',
     E'You''re booked for {time} on {date}.\n\n{waiting_line}'),
    ('creator_session_pending', 'html_body',
     E'<p>You''re booked for {time} on {date}. We''re waiting for a few more creators to join and will confirm by {cutoff}.</p>',
     E'<p>You''re booked for {time} on {date}.</p><p>{waiting_line}</p>'),
    -- (4) creator_invitation
    ('creator_invitation', 'text_body',
     'post a reel and a feed post within {posting_days} days. We pick {winners} winners for',
     'post {deliverables_words} within {posting_days} days. We pick {winners_words} for'),
    ('creator_invitation', 'html_body',
     'post a reel and a feed post within {posting_days} days. We pick {winners} winners for',
     'post {deliverables_words} within {posting_days} days. We pick {winners_words} for'),
    -- (11) the owner alarms: Hi {first_name}, signed Studiior
    ('public_schedule_alert', 'text_body', E'Hi,\n\n', E'Hi {first_name},\n\n'),
    ('public_schedule_alert', 'text_body', E'Settings, Studio.\n\n{studio_name}', E'Settings, Studio.\n\nStudiior'),
    ('public_schedule_alert', 'html_body', '<p>Hi,</p>', '<p>Hi {first_name},</p>'),
    ('public_schedule_alert', 'html_body', E'Settings, Studio.</p>\n<p>{studio_name}</p>', E'Settings, Studio.</p>\n<p>Studiior</p>'),
    ('public_schedule_recovered', 'text_body', E'Hi,\n\n', E'Hi {first_name},\n\n'),
    ('public_schedule_recovered', 'text_body', E'loading normally again.\n\n{studio_name}', E'loading normally again.\n\nStudiior'),
    ('public_schedule_recovered', 'html_body', '<p>Hi,</p>', '<p>Hi {first_name},</p>'),
    ('public_schedule_recovered', 'html_body', E'loading normally again.</p>\n<p>{studio_name}</p>', E'loading normally again.</p>\n<p>Studiior</p>'),
    -- (11) the two coach subjects
    ('instructor_late_flex_off', 'subject', '{time} did not fill{done_line}.', '{class_name} at {time} on {day} did not fill{done_line}.'),
    ('join_released', 'subject', 'Your spot in the {time} class was released', 'Your spot in {class_name} at {time} on {day} was released'),
    -- (11) xendit_purchase_failed: no em dash, the house sign-off
    ('xendit_purchase_failed', 'text_body', E'\n\n— {studio_name}', E'\n\nSee you soon!\n\n{studio_name}'),
    ('xendit_purchase_failed', 'html_body', '<p>— {studio_name}</p>', '<p>See you soon!</p><p>{studio_name}</p>')
  ) as x(key, col, old, new)
  loop
    execute format('select %I from notification_templates where key = %L', r.col, r.key) into v;
    n := case when v is null then 0 else (length(v) - length(replace(v, r.old, ''))) / length(r.old) end;
    if n <> 1 then
      raise exception 'Step 54: default % % anchor found % times: %', r.key, r.col, n, r.old;
    end if;
    execute format('update notification_templates set %I = replace(%I, %L, %L) where key = %L',
                   r.col, r.col, r.old, r.new, r.key);
  end loop;
end $$;

-- -----------------------------------------------------------------------------
-- Reform's overrides, through the same function the suite tests. A key whose
-- text is not as expected is left as it is and named in a notice.
-- -----------------------------------------------------------------------------
do $$
declare s record; v jsonb; k text;
begin
  for s in select id from studios where slug = 'reformcollective' loop
    v := step54_rewrite_overrides_run(s.id);
    for k in select jsonb_object_keys(v) loop
      raise notice 'Step 54: reformcollective % %', k, v ->> k;
    end loop;
  end loop;
end $$;

-- (11) Reform's xendit_purchase_failed in RPC voice, only if it has none.
insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, 'xendit_purchase_failed', 'Your payment didn''t go through',
  E'Hi {first_name},\n\nYour payment for {plan_name} didn''t go through, so nothing was charged and no plan was added.\n\nYou can try again from the app, or reply to this email and we''ll help.\n\nSee you at the reformer!🎀\n\nRPC Studio',
  E'<p>Hi {first_name},</p>\n<p>Your payment for {plan_name} didn''t go through, so nothing was charged and no plan was added.</p>\n<p>You can try again from the app, or reply to this email and we''ll help.</p>\n<p>See you at the reformer!🎀</p>\n<p>RPC Studio</p>'
  from studios s
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- -----------------------------------------------------------------------------
-- Grants, by OID. Internal helpers: service role only. studio_reminder_hours:
-- signed-in callers (it answers only for the caller's own studio), never anon.
-- -----------------------------------------------------------------------------
do $$
declare p record; n int := 0;
begin
  for p in select pr.oid from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace
            where ns.nspname = 'public'
              and pr.proname in ('creator_session_short_run', 'creator_winners_words', 'creator_deliverables_words',
                                 'studio_reminder_hours', 'step54_rewrite_overrides_run') loop
    execute format('revoke execute on function %s from public, anon, authenticated', p.oid::regprocedure);
    execute format('grant execute on function %s to service_role', p.oid::regprocedure);
    n := n + 1;
  end loop;
  if n <> 5 then raise exception 'Step 54: expected 5 new functions, revoked %', n; end if;
  for p in select pr.oid from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace
            where ns.nspname = 'public' and pr.proname = 'studio_reminder_hours' loop
    execute format('grant execute on function %s to authenticated', p.oid::regprocedure);
  end loop;
end $$;

-- Nothing new is reachable by anon, and only studio_reminder_hours by authenticated;
-- the anon surface stays EXACTLY SIXTEEN.
do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('creator_session_short_run', 'creator_winners_words', 'creator_deliverables_words',
                       'studio_reminder_hours', 'step54_rewrite_overrides_run')
     and (has_function_privilege('anon', p.oid, 'execute')
          or (p.proname <> 'studio_reminder_hours' and has_function_privilege('authenticated', p.oid, 'execute')));
  if v_bad is not null then raise exception 'Step 54: client-reachable: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('render_email', 'queue_booking_notifications', 'creator_cancel_line_run', 'deliver_notification',
                       'creator_invite', 'template_sample_context', 'creator_home', 'members_list', 'dashboard_activity',
                       'rebuild_timeline_rows', 'member_activity', 'sweep_flex_rescue', 'demand_signal_record')
     and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'Step 54: anon can call: %', v_bad; end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'Step 54: anon surface is %, expected 16', v_anon; end if;
end $$;
