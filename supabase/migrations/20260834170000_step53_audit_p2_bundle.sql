-- creates: creator_intro_offer_run(uuid,uuid)
-- re-issues: render_email(uuid,text,text,text,text,text,jsonb,text,text), instructor_digest_block(uuid,uuid,date), creator_confirm_winners(uuid,date,uuid[]), template_sample_context(uuid,text,text), creator_import(uuid,jsonb), demand_layer(uuid), demand_act(uuid,text,text,date,boolean,uuid[],boolean)
--
-- Step 53, the P2 bundle from the Step 51 audit.
--  134 (c) note: creator_not_selected gets {intro_offer_line} and
--    {intro_offer_button}, built from coalesce(creator_upsell_plan_id,
--    intro_offer_plan_id) by creator_intro_offer_run and dropped when no plan is
--    set or it is not on sale. The platform default gains them; Reform's override
--    loses the typed sentence and the INTRO_BUY_LINK placeholder (anchored).
--  134 (e) note: creator_import stores follower_count.
--  137 (c): demand_layer's next class may be hidden (a visible one first);
--    demand_act gains 'unhide', per class, manager-up.
--  35 (e): app only (the coach roster); staff_mark_attended already allows it.
--  101 (b): the digest block adds {going_ahead_table} / {cancelled_table}, an
--    HTML table in the HTML part and one class per line in the text part.
--    render_email pairs {x_table} and {x_button} with {x_table_html} /
--    {x_button_html} the way it already pairs {x_line} with {x_html}. Pending
--    digests get the new keys; Reform's override moves to the table tokens with
--    a blank line in its sign-off (anchored).
-- Re-issues are byte-faithful from the live definitions (pg_get_functiondef),
-- changed only where marked "Step 53". No new anon surface: still sixteen.

-- 1. render_email: the _table / _button pairing (Step 53).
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

-- 2. instructor_digest_block: the table tokens (Step 53).
CREATE OR REPLACE FUNCTION public.instructor_digest_block(p_studio_id uuid, p_instructor_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_fmt text;
  th text := 'style="text-align:left;font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:12px;font-weight:600;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4"';
  td text := 'style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4"';
  v_run_rows text; v_run_text text; v_can_rows text; v_can_text text;
  v_n_run int; v_n_can int; v_go_html text; v_go_text text; v_ca_html text; v_ca_text text;
  v_held_at text[]; v_held_by text[]; v_held_line text;
begin
  select timezone into v_tz from studios where id = p_studio_id;
  v_fmt := coalesce((select time_format from studio_settings where studio_id = p_studio_id), '24h');

  -- Going ahead: the instructor's committed, still-scheduled classes that day.
  select count(*),
         string_agg('<tr><td ' || td || '>' || fmt_clock(o.starts_at, v_tz, v_fmt)
                    || '</td><td ' || td || '>' || coalesce(o.name, ct.name, 'a class')
                    || '</td><td ' || td || '>' || coalesce(o.booked_at_cutoff, o.booked_count) || ' of ' || o.capacity
                    || '</td></tr>', '' order by o.starts_at),
         string_agg('  ' || fmt_clock(o.starts_at, v_tz, v_fmt) || '  '
                    || coalesce(o.name, ct.name, 'a class') || '  '
                    || coalesce(o.booked_at_cutoff, o.booked_count) || ' of ' || o.capacity, E'\n' order by o.starts_at)
    into v_n_run, v_run_rows, v_run_text
    from class_occurrences o
    left join class_types ct on ct.id = o.class_type_id
    -- Decision 21 amendment: an always-runs occurrence commits at START, so the
    -- morning before class its committed_at is still null. It is going ahead all
    -- the same; a core class is too. Treat effective tier core or always as
    -- Running, exactly as a committed class.
    cross join lateral occurrence_guarantee_run(o.id) g
   where o.studio_id = p_studio_id and o.instructor_id = p_instructor_id
     and (o.starts_at at time zone v_tz)::date = p_date
     and o.status = 'scheduled'
     and (o.committed_at is not null or g.tier in ('core', 'always'));

  -- Cancelled for want of bookings: unmet_minimum cancellations that day. The
  -- minimum comes from the occurrence's own guarantee.
  select count(*),
         string_agg('<tr><td ' || td || '>' || fmt_clock(o.starts_at, v_tz, v_fmt)
                    || '</td><td ' || td || '>' || coalesce(o.name, ct.name, 'a class')
                    || '</td><td ' || td || '>'
                    || case when o.cancellation_cause = 'replaced_by_private' then 'Replaced by a private session'
                            else o.booked_at_cutoff || ' of ' || coalesce(g.minimum, 0) || ' needed' end
                    || '</td></tr>', '' order by o.starts_at),
         string_agg('  ' || fmt_clock(o.starts_at, v_tz, v_fmt) || '  '
                    || coalesce(o.name, ct.name, 'a class') || '  '
                    || case when o.cancellation_cause = 'replaced_by_private' then 'Replaced by a private session'
                            else o.booked_at_cutoff || ' of ' || coalesce(g.minimum, 0) || ' needed' end, E'\n' order by o.starts_at)
    into v_n_can, v_can_rows, v_can_text
    from class_occurrences o
    left join class_types ct on ct.id = o.class_type_id
    cross join lateral occurrence_guarantee_run(o.id) g
   where o.studio_id = p_studio_id and o.instructor_id = p_instructor_id
     and (o.starts_at at time zone v_tz)::date = p_date
     and o.status = 'cancelled' and o.cancellation_cause in ('unmet_minimum', 'replaced_by_private');

  v_n_run := coalesce(v_n_run, 0); v_n_can := coalesce(v_n_can, 0);

  if v_n_run > 0 then
    v_go_html := '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse">'
      || '<tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Running</td></tr>'
      || '<tr><th ' || th || '>Time</th><th ' || th || '>Class</th><th ' || th || '>Booked</th></tr>'
      || v_run_rows || '</table>';
    v_go_text := 'Running' || E'\n' || v_run_text;
  else
    v_go_html := '<p style="margin:12px 0">Nothing running.</p>';
    v_go_text := 'Nothing running.';
  end if;

  -- Decision 129: held-open classes, after Running, in one line.
  select array_agg(fmt_clock(o.starts_at, v_tz, v_fmt) order by o.starts_at),
         array_agg(fmt_clock(o.held_open_until, v_tz, v_fmt) order by o.starts_at)
    into v_held_at, v_held_by
    from class_occurrences o
   where o.studio_id = p_studio_id and o.instructor_id = p_instructor_id
     and (o.starts_at at time zone v_tz)::date = p_date
     and o.status = 'scheduled'
     and o.committed_at is null
     and o.held_open_until is not null;
  if v_held_at is not null then
    v_held_line := late_flex_words(v_held_at)
      || case when array_length(v_held_at, 1) = 1 then ' stays' else ' stay' end
      || ' open for late bookings; you will know by ' || late_flex_words(v_held_by) || '.';
    v_go_html := v_go_html || '<p style="margin:0 0 12px 0">' || v_held_line || '</p>';
    v_go_text := v_go_text || E'\n' || v_held_line;
  end if;

  if v_n_can > 0 then
    v_ca_html := '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse">'
      || '<tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Cancelled, not enough bookings</td></tr>'
      || '<tr><th ' || th || '>Time</th><th ' || th || '>Class</th><th ' || th || '>Booked</th></tr>'
      || v_can_rows || '</table>';
    v_ca_text := 'Cancelled, not enough bookings' || E'\n' || v_can_text;
  else
    v_ca_html := '<p style="margin:12px 0">Nothing cancelled.</p>';
    v_ca_text := 'Nothing cancelled.';
  end if;

  return jsonb_build_object(
    'n_running', v_n_run, 'n_cancelled', v_n_can, 'held_open_line', v_held_line,
    'day', to_char(p_date, 'FMDay FMDD FMMonth'),
    'going_ahead', v_go_html, 'going_ahead_text', v_go_text,
    'cancelled', v_ca_html, 'cancelled_text', v_ca_text,
    -- Step 53 (101 (b)): the table tokens. The HTML part gets the table, the
    -- text part one class per line (render_email pairs x_table with x_table_html).
    'going_ahead_table', v_go_text, 'going_ahead_table_html', v_go_html,
    'cancelled_table', v_ca_text, 'cancelled_table_html', v_ca_html);
end $function$;

-- 3. creator_intro_offer_run (new, internal): the not-selected email's Intro
-- Offer line and button. The plan and the on-sale rules are creator_upsell_run's
-- (134 (f) part 3): active, public, a buyable type, Xendit connected, inside its
-- sale window, not full; with a member, the trial-once rule too. Anything else,
-- or a plan without credits and validity to quote, gives four empty strings.
create or replace function creator_intro_offer_run(p_studio_id uuid, p_member_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare ss studio_settings%rowtype; mp membership_plans%rowtype; v_url text; v_name text; v_line text;
        v_empty jsonb := jsonb_build_object('intro_offer_line', '', 'intro_offer_html', '',
                                            'intro_offer_button', '', 'intro_offer_button_html', '');
begin
  select * into ss from studio_settings where studio_id = p_studio_id;
  select * into mp from membership_plans
   where id = coalesce(ss.creator_upsell_plan_id, ss.intro_offer_plan_id) and studio_id = p_studio_id;
  if mp.id is null or mp.status <> 'active' or mp.visibility <> 'public'
     or mp.type not in ('class_pack', 'drop_in', 'trial', 'recurring', 'group')
     or mp.credits is null or mp.validity_days is null then
    return v_empty;
  end if;
  if not exists (select 1 from studio_payment_providers where studio_id = p_studio_id and provider = 'xendit') then
    return v_empty;
  end if;
  if plan_sale_refusal_run(mp.id) is not null then return v_empty; end if;
  if mp.max_active_members is not null and coalesce(ss.seat_caps_enabled, false)
     and plan_seats_taken(mp.id) >= mp.max_active_members then
    return v_empty;
  end if;
  if p_member_id is not null and mp.type = 'trial' and exists (
       select 1 from memberships ms join membership_plans mp2 on mp2.id = ms.plan_id
        where ms.member_id = p_member_id and ms.studio_id = p_studio_id and mp2.type = 'trial') then
    return v_empty;
  end if;
  v_url  := member_portal_url(p_studio_id, '/buy/' || mp.id);
  v_line := 'Loved your class and want to keep going? Our ' || mp.name || ' gives you '
            || mp.credits || case when mp.credits = 1 then ' class' else ' classes' end
            || ' in ' || mp.validity_days || case when mp.validity_days = 1 then ' day.' else ' days.' end;
  v_name := replace(replace(replace(mp.name, '&', '&amp;'), '<', '&lt;'), '>', '&gt;');
  return jsonb_build_object(
    'intro_offer_line', v_line || E'\n\n',
    'intro_offer_html', '<p>' || replace(replace(replace(v_line, '&', '&amp;'), '<', '&lt;'), '>', '&gt;') || '</p>',
    'intro_offer_button', 'See the ' || mp.name || ': ' || v_url || E'\n\n',
    'intro_offer_button_html',
      '<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="'
      || v_url || '" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">See the '
      || v_name || '</a></td></tr></table>');
end $$;

-- 4. creator_confirm_winners: the Intro Offer tokens (Step 53).
CREATE OR REPLACE FUNCTION public.creator_confirm_winners(p_campaign_id uuid, p_round date, p_applicant_ids uuid[])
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
                                            and d.kind = 'insights' and d.first_submitted_at is not null) then
      raise exception '% has not sent their insights yet.', coalesce(nullif(a.name, ''), 'That creator') using errcode = 'PT409';
    end if;
  end loop;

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
  -- were eligible (insights in) hear about it (the Go amendment).
  v_next := creator_next_open_round_run(c.id, v_round);
  v_line := creator_not_selected_line_run(c.id);
  for a in select ap.* from creator_applicants ap
            where ap.campaign_id = c.id and ap.decision is null and not (ap.id = any(v_ids))
              and creator_round_of_run(ap.id) = v_round
            order by ap.id for update loop
    v_ins := coalesce(creator_eligible_run(a.id), false)
             and exists (select 1 from creator_deliverables d where d.applicant_id = a.id
                           and d.kind = 'insights' and d.first_submitted_at is not null);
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
                             'not_selected_emails', v_mailed, 'prize_ends_on', v_ends));
  return jsonb_build_object('ok', true, 'winners', cardinality(v_ids), 'moved', v_moved,
                            'emailed', v_mailed, 'next_round', v_next, 'prize_ends_on', v_ends);
end $function$;

-- 5. template_sample_context: the Intro Offer tokens (Step 53).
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

-- 6. creator_import: follower_count (Step 53).
CREATE OR REPLACE FUNCTION public.creator_import(p_campaign_id uuid, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c creator_campaigns%rowtype; r jsonb; v_email text; v_handle text; v_member uuid;
  v_review boolean; v_reason text; added int := 0; skipped int := 0; review int := 0;
  v_chk jsonb;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  if jsonb_typeof(coalesce(p_rows, 'null'::jsonb)) <> 'array' then
    raise exception 'Nothing to import.' using errcode = 'PT400';
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    raise exception 'That file has more than 5,000 rows.' using errcode = 'PT400';
  end if;

  for r in select * from jsonb_array_elements(p_rows) loop
    -- Decision 134 (e): the normalisation and the duplicate check live in one
    -- helper, shared with creator_applicant_add.
    v_chk := creator_applicant_check_run(c.id, r ->> 'email', r ->> 'instagram_handle');
    v_email := v_chk ->> 'email';
    v_handle := v_chk ->> 'handle';

    if v_chk ->> 'duplicate' is not null then
      skipped := skipped + 1;
      continue;
    end if;

    v_review := coalesce((r ->> 'needs_review')::boolean, false);
    v_reason := nullif(r ->> 'review_reason', '');
    if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      v_review := true; v_reason := coalesce(v_reason, 'Invalid email');
    end if;
    if v_handle is null then
      v_review := true; v_reason := coalesce(v_reason, 'Missing Instagram handle');
    end if;

    v_member := null;
    if v_email is not null and v_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
      select m.id into v_member from members m
       where m.studio_id = c.studio_id and lower(m.email) = v_email and m.deleted_at is null
       limit 1;
    end if;

    insert into creator_applicants (studio_id, campaign_id, member_id, name, email, instagram_handle,
                                    instagram_raw, sample_link, collab_style, notes, applied_at,
                                    needs_review, review_reason, follower_count)
    values (c.studio_id, c.id, v_member, left(btrim(coalesce(r ->> 'name', '')), 120), v_email, v_handle,
            left(nullif(btrim(coalesce(r ->> 'instagram_raw', '')), ''), 500),
            left(nullif(btrim(coalesce(r ->> 'sample_link', '')), ''), 500),
            left(nullif(btrim(coalesce(r ->> 'collab_style', '')), ''), 200),
            left(nullif(btrim(coalesce(r ->> 'notes', '')), ''), 4000),
            case when nullif(r ->> 'applied_at', '') is not null then (r ->> 'applied_at')::timestamptz end,
            v_review, case when v_review then v_reason end,
            -- Step 53 (134 (e) note): the follower count, when it is a whole number.
            case when regexp_replace(coalesce(r ->> 'follower_count', ''), '[,[:space:]]', '', 'g') ~ '^[0-9]{1,9}$'
                 then regexp_replace(r ->> 'follower_count', '[,[:space:]]', '', 'g')::int end)
    on conflict do nothing;
    if found then
      added := added + 1;
      if v_review then review := review + 1; end if;
    else
      skipped := skipped + 1;
    end if;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(), 'creator.import', 'creator_campaigns', c.id,
          jsonb_build_object('added', added, 'skipped', skipped, 'needs_review', review));
  return jsonb_build_object('ok', true, 'added', added, 'skipped', skipped, 'needs_review', review);
end $function$;

-- 7. demand_layer: hidden classes reach the sheet (Step 53).
CREATE OR REPLACE FUNCTION public.demand_layer(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_week date; v_last date; v_launch date; v_sig_from timestamptz;
        v_strip jsonb; v_slots jsonb; v_actions jsonb; v_outcomes jsonb; v_run demand_runs%rowtype;
        v_done jsonb; v_week_ts timestamptz;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers see demand' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;
  v_last := v_week - 7;
  v_week_ts := v_week::timestamp at time zone v_tz;
  if not exists (select 1 from demand_runs where studio_id = p_studio_id and week = v_week) then
    perform demand_rollup_run(p_studio_id, null);
  end if;
  select * into v_run from demand_runs where studio_id = p_studio_id and week = v_week;
  v_launch := date_trunc('week', studio_opened_on(p_studio_id))::date;
  select min(created_at) into v_sig_from from demand_signals where studio_id = p_studio_id;

  -- The strip: last complete week against the week before it.
  select jsonb_build_object(
    'week', v_last,
    'is_launch', bool_or(d.is_launch) filter (where d.week = v_last),
    'bookings', coalesce(sum(d.booked) filter (where d.week = v_last), 0),
    'bookings_prev', coalesce(sum(d.booked) filter (where d.week = v_last - 7), 0),
    'prev_is_launch', coalesce(bool_or(d.is_launch) filter (where d.week = v_last - 7), false),
    'has_prev', count(*) filter (where d.week = v_last - 7) > 0,
    'wanted', (select count(distinct x) from demand_slot_weeks d2,
                 unnest(d2.wanted_waitlist || d2.wanted_checkout) x
                where d2.studio_id = p_studio_id and d2.week = v_last),
    'wanted_signals', (select count(distinct x) from demand_slot_weeks d2,
                 unnest(d2.wanted_open || d2.wanted_refused) x
                where d2.studio_id = p_studio_id and d2.week = v_last),
    'flex_lost_1', coalesce(sum(d.flex_lost_1) filter (where d.week = v_last), 0),
    'holding_cents', coalesce(sum(d.holding_cents) filter (where d.week = v_last and d.holding_empty > 0), 0),
    'holding_classes', coalesce(sum(d.holding_empty) filter (where d.week = v_last), 0),
    'ran', coalesce(sum(d.ran) filter (where d.week = v_last), 0),
    'scheduled', coalesce(sum(d.n_classes) filter (where d.week = v_last), 0),
    'busiest', (select jsonb_build_object('dow', b.dow, 'hr', b.hr, 'booked', b.n)
                  from (select d3.dow, d3.hr, sum(d3.booked)::int as n from demand_slot_weeks d3
                         where d3.studio_id = p_studio_id and d3.week = v_last
                         group by d3.dow, d3.hr order by 3 desc, 1, 2 limit 1) b where b.n > 0))
    into v_strip
    from demand_slot_weeks d where d.studio_id = p_studio_id;

  -- Every slot with a week in its last four, or a class still to come.
  with l4 as (
    select d.*, row_number() over (partition by d.dow, d.hr, d.type_key order by d.week desc) as rn
      from demand_slot_weeks d
     where d.studio_id = p_studio_id and d.week < v_week and not d.is_launch
  ),
  keys as (
    select dow, hr, type_key, max(type_name) as type_name from demand_slot_weeks
     where studio_id = p_studio_id and week >= v_last - 21 group by 1, 2, 3
  ),
  nxt as (
    select distinct on (x.dow, x.hr, x.type_key) x.*
      from (
        select o.id, o.starts_at, o.series_id, o.instructor_id, o.capacity, o.booked_count,
               coalesce(o.hidden_from_members, false) as hidden,
               i.display_name as coach,
               extract(isodow from o.starts_at at time zone v_tz)::int as dow,
               extract(hour from o.starts_at at time zone v_tz)::int as hr,
               coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))) as type_key
          from class_occurrences o
          left join instructors i on i.id = o.instructor_id
         where o.studio_id = p_studio_id and o.status = 'scheduled'
           and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
           and o.creator_campaign_id is null
           and o.starts_at > now() and o.starts_at < ((v_week + 21)::timestamp at time zone v_tz)
      ) x
     -- Step 53 (137 (c)): a hidden class counts too, a visible one first, so a
     -- slot hidden for the next three weeks still has its sheet.
     order by x.dow, x.hr, x.type_key, x.hidden, x.starts_at
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'dow', k.dow, 'hr', k.hr, 'type_key', k.type_key, 'type_name', k.type_name,
           'avg_booked', (select round(avg(l.booked), 1) from l4 l
                           where l.rn <= 4 and (l.dow, l.hr, l.type_key) = (k.dow, k.hr, k.type_key)),
           'weeks', coalesce((select jsonb_agg(jsonb_build_object(
                        'week', l.week, 'booked', l.booked, 'capacity', l.capacity, 'tier', l.tier,
                        'coaches', l.coaches, 'ran', l.ran, 'n_classes', l.n_classes,
                        'holding_cents', l.holding_cents, 'holding_empty', l.holding_empty,
                        'waitlist', cardinality(l.wanted_waitlist), 'checkout', cardinality(l.wanted_checkout),
                        'open', cardinality(l.wanted_open), 'refused', cardinality(l.wanted_refused))
                        order by l.week desc)
                       from l4 l where l.rn <= 4 and (l.dow, l.hr, l.type_key) = (k.dow, k.hr, k.type_key)), '[]'),
           'launch', (select jsonb_build_object('week', d.week, 'booked', d.booked, 'tier', d.tier, 'capacity', d.capacity)
                        from demand_slot_weeks d where d.studio_id = p_studio_id and d.is_launch
                         and (d.dow, d.hr, d.type_key) = (k.dow, k.hr, k.type_key)),
           'next', case when n.id is null then null else jsonb_build_object(
                     'occurrence_id', n.id, 'starts_at', n.starts_at, 'series_id', n.series_id,
                     'instructor_id', n.instructor_id, 'coach', n.coach, 'capacity', n.capacity,
                     'booked', n.booked_count,
                     -- Step 53 (137 (c)): hidden, and until when (the slot's last hidden class).
                     'hidden', n.hidden,
                     'hidden_until', case when n.hidden then
                        (select max(w.starts_at) from class_occurrences w
                          where w.studio_id = p_studio_id and w.status = 'scheduled' and w.starts_at > now()
                            and coalesce(w.hidden_from_members, false) and w.creator_campaign_id is null
                            and not coalesce(w.is_private, false)
                            and extract(isodow from w.starts_at at time zone v_tz)::int = k.dow
                            and extract(hour from w.starts_at at time zone v_tz)::int = k.hr
                            and coalesce(w.class_type_id::text, 'name:' || lower(btrim(w.name))) = k.type_key) end,
                     -- 137 (a) part 5: the weekdays this series runs on, so the
                     -- sheet can say a series action changes only this one.
                     'series_days', case when n.series_id is null then null else
                        (select coalesce(jsonb_agg(distinct extract(isodow from w.starts_at at time zone v_tz)::int), '[]')
                           from class_occurrences w
                          where w.series_id = n.series_id and w.status = 'scheduled' and w.starts_at > now()) end,
                     'tier', (select g.tier::text from occurrence_guarantee_run(n.id) g),
                     'budget', case when n.instructor_id is null then null else jsonb_build_object(
                        'budget', (select coalesce(core_classes_per_week, 1) from instructors where id = n.instructor_id),
                        'used', demand_coach_core_count_run(n.instructor_id,
                                  date_trunc('week', n.starts_at at time zone v_tz)::date)) end) end,
           'rule', r.rule, 'evidence', r.evidence,
           'done', (select jsonb_build_object('action', a.after->>'action', 'at', a.created_at)
                      from audit_logs a
                     where a.studio_id = p_studio_id and a.action = 'demand.action'
                       and a.created_at >= (v_week::timestamp at time zone v_tz)
                       and (a.after->'slot'->>'dow')::int = k.dow and (a.after->'slot'->>'hr')::int = k.hr
                       and a.after->'slot'->>'type_key' = k.type_key
                     order by a.created_at desc limit 1),
           -- 137 (a): every action done on this slot this week, latest of each.
           'done_all', (select coalesce(jsonb_agg(jsonb_build_object('action', x.act, 'at', x.at) order by x.at), '[]')
                          from (select distinct on (a.after->>'action') a.after->>'action' as act, a.created_at as at
                                  from audit_logs a
                                 where a.studio_id = p_studio_id and a.action = 'demand.action'
                                   and a.created_at >= v_week_ts
                                   and (a.after->'slot'->>'dow')::int = k.dow and (a.after->'slot'->>'hr')::int = k.hr
                                   and a.after->'slot'->>'type_key' = k.type_key
                                 order by a.after->>'action', a.created_at desc) x)
         ) order by k.dow, k.hr, k.type_name), '[]')
    into v_slots
    from keys k
    left join nxt n on (n.dow, n.hr, n.type_key) = (k.dow, k.hr, k.type_key)
    left join demand_recommendations r
      on r.studio_id = p_studio_id and r.week = v_week and (r.dow, r.hr, r.type_key) = (k.dow, k.hr, k.type_key);

  select coalesce(jsonb_agg(jsonb_build_object('dow', r.dow, 'hr', r.hr, 'type_key', r.type_key,
           'type_name', r.type_name, 'rule', r.rule, 'evidence', r.evidence,
           'next_occurrence_id', r.next_occurrence_id, 'next_starts_at', r.next_starts_at)
         order by array_position(array['make_core', 'promote', 'flex_it', 'consolidate'], r.rule), r.dow, r.hr), '[]')
    into v_actions
    from demand_recommendations r where r.studio_id = p_studio_id and r.week = v_week
     -- 137 (a) part 1: a slot acted on this week leaves the list.
     and not exists (select 1 from audit_logs a
                      where a.studio_id = p_studio_id and a.action = 'demand.action'
                        and a.created_at >= v_week_ts
                        and (a.after->'slot'->>'dow')::int = r.dow and (a.after->'slot'->>'hr')::int = r.hr
                        and a.after->'slot'->>'type_key' = r.type_key);

  -- 137 (a) part 1: the actions done this week, one per slot and action (the
  -- latest), with who pressed it.
  select coalesce(jsonb_agg(jsonb_build_object(
           'action', x.after->>'action', 'rule', x.after->>'rule', 'slot', x.after->'slot', 'at', x.created_at,
           'who', coalesce(nullif(split_part(btrim(coalesce(p.full_name, '')), ' ', 1), ''), 'Staff'))
           -- 137 (b) 9: the classes applied this week for this slot and action
           || coalesce((select jsonb_build_object('count', count(distinct c->>'id'),
                                         'first', min((c->>'date')::date), 'last', max((c->>'date')::date))
                 from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                where a2.studio_id = p_studio_id and a2.action = 'demand.action' and a2.created_at >= v_week_ts
                  and a2.after->'slot' = x.after->'slot' and a2.after->>'action' = x.after->>'action'
               having count(*) > 0), '{}'::jsonb)
         order by x.created_at), '[]')
    into v_done
    from (select distinct on (a.after->'slot'->>'dow', a.after->'slot'->>'hr', a.after->'slot'->>'type_key', a.after->>'action') a.*
            from audit_logs a
           where a.studio_id = p_studio_id and a.action = 'demand.action' and a.created_at >= v_week_ts
           order by a.after->'slot'->>'dow', a.after->'slot'->>'hr', a.after->'slot'->>'type_key', a.after->>'action',
                    a.created_at desc) x
    left join profiles p on p.id = x.actor_user_id;

  -- Outcomes: every action, with bookings in the four weeks before its week
  -- against the four weeks after, once those four weeks have passed.
  -- 137 (a) part 3: one entry per week, slot and action, the latest; a repeat
  -- row is hidden here, never deleted.
  select coalesce(jsonb_agg(o.j order by o.at desc), '[]') into v_outcomes
    from (
      select a.created_at as at, jsonb_build_object(
               'at', a.created_at, 'action', a.after->>'action', 'rule', a.after->>'rule',
               'slot', a.after->'slot',
               -- 137 (b) 9: the classes applied in that week for this slot and action
               'count', (select nullif(count(distinct c->>'id'), 0) from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                          where a2.studio_id = p_studio_id and a2.action = 'demand.action'
                            and date_trunc('week', (a2.created_at at time zone v_tz)::date) = date_trunc('week', (a.created_at at time zone v_tz)::date)
                            and a2.after->'slot' = a.after->'slot' and a2.after->>'action' = a.after->>'action'),
               'first', (select min((c->>'date')::date) from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                          where a2.studio_id = p_studio_id and a2.action = 'demand.action'
                            and date_trunc('week', (a2.created_at at time zone v_tz)::date) = date_trunc('week', (a.created_at at time zone v_tz)::date)
                            and a2.after->'slot' = a.after->'slot' and a2.after->>'action' = a.after->>'action'),
               'last', (select max((c->>'date')::date) from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                          where a2.studio_id = p_studio_id and a2.action = 'demand.action'
                            and date_trunc('week', (a2.created_at at time zone v_tz)::date) = date_trunc('week', (a.created_at at time zone v_tz)::date)
                            and a2.after->'slot' = a.after->'slot' and a2.after->>'action' = a.after->>'action'),
               'ready', date_trunc('week', (a.created_at at time zone v_tz)::date)::date + 35 <= v_week,
               'before', (select sum(d.booked) from demand_slot_weeks d
                           where d.studio_id = p_studio_id
                             and (d.dow, d.hr, d.type_key) = ((a.after->'slot'->>'dow')::int, (a.after->'slot'->>'hr')::int, a.after->'slot'->>'type_key')
                             and d.week >= date_trunc('week', (a.created_at at time zone v_tz)::date)::date - 28
                             and d.week <  date_trunc('week', (a.created_at at time zone v_tz)::date)::date),
               'after', (select sum(d.booked) from demand_slot_weeks d
                           where d.studio_id = p_studio_id
                             and (d.dow, d.hr, d.type_key) = ((a.after->'slot'->>'dow')::int, (a.after->'slot'->>'hr')::int, a.after->'slot'->>'type_key')
                             and d.week >  date_trunc('week', (a.created_at at time zone v_tz)::date)::date
                             and d.week <= date_trunc('week', (a.created_at at time zone v_tz)::date)::date + 28)) as j
        from (select distinct on (date_trunc('week', (a0.created_at at time zone v_tz)::date),
                                  a0.after->'slot'->>'dow', a0.after->'slot'->>'hr', a0.after->'slot'->>'type_key',
                                  a0.after->>'action') a0.*
                from audit_logs a0
               where a0.studio_id = p_studio_id and a0.action = 'demand.action'
               order by date_trunc('week', (a0.created_at at time zone v_tz)::date),
                        a0.after->'slot'->>'dow', a0.after->'slot'->>'hr', a0.after->'slot'->>'type_key',
                        a0.after->>'action', a0.created_at desc) a
       order by a.created_at desc limit 20
    ) o;

  return jsonb_build_object(
    'week', v_week, 'last_week', v_last, 'launch_week', v_launch, 'timezone', v_tz,
    'computed_at', v_run.ran_at, 'roll_up_ms', v_run.ms,
    'signals_from', v_sig_from,
    'signals_ready', v_sig_from is not null and v_sig_from <= now() - interval '28 days',
    'strip', v_strip, 'slots', v_slots, 'actions', v_actions, 'done_this_week', v_done, 'outcomes', v_outcomes);
end $function$;

-- 8. demand_act: Unhide (Step 53).
CREATE OR REPLACE FUNCTION public.demand_act(p_occurrence_id uuid, p_action text, p_scope text DEFAULT 'series'::text, p_applies_from date DEFAULT NULL::date, p_confirm_cancel boolean DEFAULT false, p_occurrence_ids uuid[] DEFAULT NULL::uuid[], p_set_series boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; v_tz text; v_dow int; v_hr int; v_key text; v_name text;
        v_week date; v_local date; v_from date; v_rec demand_recommendations%rowtype; v_evidence jsonb;
        v_res jsonb; v_budget int; v_used int; v_tier text; v_coach text; v_flexmin int; r record; n int := 0;
        v_multi boolean := false;
        v_applied uuid[]; v_new uuid[]; v_late jsonb; v_classes jsonb; v_bad text; v_flex_min int;
        v_series_from date; v_series_res jsonb;
begin
  if p_action is null or p_action not in ('make_core', 'switch_flex', 'hide', 'unhide', 'push') then
    raise exception 'unknown action' using errcode = 'PT422';
  end if;
  -- Step 53 (137 (c)): Unhide is per class only, from the sheet's ticked list.
  if p_action = 'unhide' and p_occurrence_ids is null then
    raise exception 'Tick at least one class.' using errcode = 'PT422';
  end if;
  if p_scope is null or p_scope not in ('series', 'class') then
    raise exception 'scope must be series or class' using errcode = 'PT422';
  end if;
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = o.studio_id;
  v_local := (o.starts_at at time zone v_tz)::date;
  v_dow   := extract(isodow from o.starts_at at time zone v_tz)::int;
  v_hr    := extract(hour from o.starts_at at time zone v_tz)::int;
  select coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))), coalesce(ct.name, o.name)
    into v_key, v_name from class_types ct right join (select 1) one on ct.id = o.class_type_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;
  select * into v_rec from demand_recommendations
   where studio_id = o.studio_id and week = v_week and dow = v_dow and hr = v_hr and type_key = v_key;
  v_evidence := case when v_rec.rule is null then null else v_rec.evidence end;

  -- 137 (a) part 2: one press per slot, action and week. The lock makes two
  -- presses at once queue, so the second one sees the first one's row.
  perform pg_advisory_xact_lock(hashtext('demand_act:' || o.studio_id::text || ':' || v_dow || ':' || v_hr || ':'
                                         || v_key || ':' || p_action || ':' || v_week::text));

  -- 137 (a) part 5: a series that also runs at another weekday or hour is
  -- changed only at this slot's weekday and hour; the series row is left alone.
  if o.series_id is not null then
    select coalesce(rrule_part(cs.rrule, 'BYDAY'), '') like '%,%' into v_multi from class_series cs where cs.id = o.series_id;
    v_multi := coalesce(v_multi, false) or exists (
      select 1 from class_occurrences w
       where w.series_id = o.series_id and w.status = 'scheduled' and w.starts_at > now()
         and (extract(isodow from w.starts_at at time zone v_tz)::int <> v_dow
              or extract(hour from w.starts_at at time zone v_tz)::int <> v_hr));
  end if;

  -- ===========================================================================
  -- 137 (b): the ticked classes, one by one. Never the series row, unless the
  -- one-weekday tick asks for it. The call without p_occurrence_ids below is
  -- the 137 (a) path, unchanged.
  -- ===========================================================================
  if p_occurrence_ids is not null and p_action in ('make_core', 'switch_flex', 'hide', 'unhide') then
    if coalesce(array_length(p_occurrence_ids, 1), 0) = 0 then
      raise exception 'Tick at least one class.' using errcode = 'PT422';
    end if;
    -- A slot acted on this week the 137 (a) way (no class list) is done.
    if exists (select 1 from audit_logs a
                where a.studio_id = o.studio_id and a.action = 'demand.action'
                  and a.after->>'action' = p_action and a.after->>'week' = v_week::text
                  and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
                  and a.after->'slot'->>'type_key' = v_key and a.after->'classes' is null) then
      raise exception 'Already done.' using errcode = 'PT409';
    end if;
    -- Repeat rule: refused unless the tick set holds a class this action has
    -- not been applied to this week; then only those change.
    select coalesce(array_agg(distinct (c->>'id')::uuid), '{}') into v_applied
      from audit_logs a, jsonb_array_elements(a.after->'classes') c
     where a.studio_id = o.studio_id and a.action = 'demand.action'
       and a.after->>'action' = p_action and a.after->>'week' = v_week::text
       and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
       and a.after->'slot'->>'type_key' = v_key;
    select coalesce(array_agg(distinct x), '{}') into v_new
      from unnest(p_occurrence_ids) x where x is not null and not (x = any(v_applied));
    if coalesce(array_length(v_new, 1), 0) = 0 then
      raise exception 'Already done.' using errcode = 'PT409';
    end if;

    -- Every ticked class is a future, scheduled, undecided class of this slot's
    -- series (or this one-off), not a creator session.
    if exists (select 1 from unnest(v_new) x
                where not exists (select 1 from class_occurrences w
                                   where w.id = x and w.studio_id = o.studio_id
                                     and w.status = 'scheduled' and w.starts_at > now()
                                     and w.committed_at is null and w.creator_campaign_id is null
                                     and (w.id = o.id or (o.series_id is not null and w.series_id = o.series_id)))) then
      raise exception 'A ticked class can no longer be changed. Reopen the sheet.' using errcode = 'PT422';
    end if;

    -- Already there: greyed in the sheet, refused here.
    select string_agg(to_char(w.starts_at at time zone v_tz, 'Dy FMDD Mon'), ', ' order by w.starts_at) into v_bad
      from class_occurrences w cross join lateral occurrence_guarantee_run(w.id) g
     where w.id = any(v_new)
       and case p_action when 'make_core' then g.tier in ('core', 'always')
                         when 'switch_flex' then g.tier = 'flex'
                         when 'unhide' then not coalesce(w.hidden_from_members, false)
                         else coalesce(w.hidden_from_members, false) end;
    if v_bad is not null then
      raise exception '% is already %.', v_bad,
        case p_action when 'make_core' then 'core' when 'switch_flex' then 'flex' when 'unhide' then 'visible' else 'hidden' end
        using errcode = 'PT409';
    end if;

    if p_set_series and (p_action in ('hide', 'unhide') or o.series_id is null or v_multi) then
      raise exception 'Only a one-weekday series can be set from here. Change it in Series.' using errcode = 'PT422';
    end if;

    if p_action = 'make_core' then
      -- 137 (b) 8: the budget, week by week; the whole press refused on the first week over.
      select format('%s would hold %s core classes in the week of %s, budget %s. Raise the budget on their profile first.',
                    coalesce(i.display_name, 'This coach'), x.used + x.adding, to_char(x.wk, 'FMDD Mon'),
                    coalesce(i.core_classes_per_week, 1))
        into v_bad
        from (select w.instructor_id, date_trunc('week', (w.starts_at at time zone v_tz)::date)::date as wk,
                     count(*)::int as adding
                from class_occurrences w where w.id = any(v_new) and w.instructor_id is not null
               group by 1, 2) y
        cross join lateral (select y.wk, y.adding, demand_coach_core_count_run(y.instructor_id, y.wk) as used) x
        join instructors i on i.id = y.instructor_id
       where x.used + x.adding > coalesce(i.core_classes_per_week, 1)
       order by x.wk limit 1;
      if v_bad is not null then raise exception '%', v_bad using errcode = 'PT409'; end if;

      update class_occurrences w
         set guarantee_tier = 'core', flex = false, updated_at = now()
       where w.id = any(v_new);
    elsif p_action = 'switch_flex' then
      select coalesce(flex_min_bookings, 2) into v_flex_min from studio_settings where studio_id = o.studio_id;
      v_flex_min := coalesce(v_flex_min, 2);
      -- 137 (b) 3: the 21 (h) classes, past their flex cut-off and under the minimum.
      select jsonb_agg(jsonb_build_object('occurrence_id', w.id, 'starts_at', w.starts_at,
                         'booked', coalesce(occurrence_paid_count_run(w.id), 0), 'min', v_flex_min) order by w.starts_at)
        into v_late
        from class_occurrences w
        join studio_settings s on s.studio_id = w.studio_id
       where w.id = any(v_new)
         and now() >= case when s.flex_deadline_mode = 'hours_before'
                             then w.starts_at - make_interval(hours => coalesce(s.flex_deadline_hours, 0))
                           else ((((w.starts_at at time zone v_tz)::date - 1) + coalesce(s.flex_deadline_time, '20:00'::time))
                                 at time zone v_tz) end
         and coalesce(occurrence_paid_count_run(w.id), 0) < v_flex_min;
      if v_late is not null and not coalesce(p_confirm_cancel, false) then
        return jsonb_build_object('ok', false, 'reason', 'confirm_cancel', 'classes', v_late,
                                  'booked', (v_late->0->>'booked')::int, 'min', v_flex_min,
                                  'occurrence_id', v_late->0->>'occurrence_id');
      end if;
      for r in select w.id from class_occurrences w where w.id = any(v_new) order by w.starts_at loop
        if v_late is not null and exists (select 1 from jsonb_array_elements(v_late) l
                                           where (l->>'occurrence_id')::uuid = r.id) then
          perform set_occurrence_day_tier(r.id, 'flex', true);   -- the 21 (h) path, confirmed
        else
          perform demand_flex_class_run(r.id, v_flex_min);
        end if;
      end loop;
    else
      for r in select w.id from class_occurrences w where w.id = any(v_new) order by w.starts_at loop
        -- Step 53 (137 (c)): Unhide puts the class back for members.
        perform set_occurrence_visibility(r.id, p_action = 'unhide');
      end loop;
    end if;

    -- 137 (b) 6: the one-weekday tick. set_series_guarantee from the day after
    -- the series' last class on the timetable, so it pins every class already
    -- there as the ticks left it and only classes added later follow.
    if p_set_series then
      select max((w.starts_at at time zone v_tz)::date) + 1 into v_series_from
        from class_occurrences w where w.series_id = o.series_id and w.status = 'scheduled';
      v_series_from := greatest(coalesce(v_series_from, (now() at time zone v_tz)::date), (now() at time zone v_tz)::date);
      if p_action = 'make_core' then
        v_series_res := set_series_guarantee(o.series_id, 'core'::guarantee_tier, null, null, v_series_from);
      else
        v_series_res := set_series_guarantee(o.series_id, 'flex'::guarantee_tier, v_flex_min, null, v_series_from);
      end if;
    end if;

    select jsonb_agg(jsonb_build_object('id', w.id, 'date', (w.starts_at at time zone v_tz)::date) order by w.starts_at)
      into v_classes from class_occurrences w where w.id = any(v_new);
    v_res := jsonb_build_object('ok', true, 'count', jsonb_array_length(v_classes), 'classes', v_classes,
                                'set_series', coalesce(p_set_series, false), 'series_from', v_series_from,
                                'series', v_series_res);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'demand.action', 'class_occurrences', o.id,
            jsonb_build_object('action', p_action, 'scope', 'classes',
                               'rule', v_rec.rule, 'week', v_week,
                               'slot', jsonb_build_object('dow', v_dow, 'hr', v_hr, 'type_key', v_key, 'type_name', v_name),
                               'evidence', v_evidence, 'classes', v_classes,
                               'count', jsonb_array_length(v_classes),
                               'set_series', coalesce(p_set_series, false), 'series_from', v_series_from,
                               'result', v_res));
    return jsonb_build_object('ok', true, 'action', p_action, 'result', v_res);
  end if;

  if exists (select 1 from audit_logs a
              where a.studio_id = o.studio_id and a.action = 'demand.action'
                and a.after->>'action' = p_action and a.after->>'week' = v_week::text
                and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
                and a.after->'slot'->>'type_key' = v_key) then
    raise exception 'Already done.' using errcode = 'PT409';
  end if;

  if p_scope = 'series' and o.series_id is null and p_action in ('make_core', 'switch_flex') then
    raise exception 'this class is a one-off, so there is no series to change' using errcode = 'PT409';
  end if;
  v_from := greatest(coalesce(p_applies_from, v_local), (now() at time zone v_tz)::date);

  if p_action = 'make_core' then
    if o.instructor_id is not null then
      select coalesce(core_classes_per_week, 1), display_name into v_budget, v_coach
        from instructors where id = o.instructor_id;
      select g.tier::text into v_tier from occurrence_guarantee_run(o.id) g;
      v_used := demand_coach_core_count_run(o.instructor_id,
                  date_trunc('week', case when p_scope = 'series' then v_from else v_local end)::date);
      if v_used + (case when v_tier in ('core', 'always') then 0 else 1 end) > v_budget then
        raise exception '% already holds % core % that week, budget %. Raise the budget on their profile first.',
          coalesce(v_coach, 'This coach'), v_used, case when v_used = 1 then 'class' else 'classes' end, v_budget
          using errcode = 'PT409';
      end if;
    end if;
    if p_scope = 'series' and v_multi then
      v_res := demand_weekday_tier_run(o.series_id, v_dow, v_hr, 'core'::guarantee_tier, null, v_from);
    elsif p_scope = 'series' then
      v_res := set_series_guarantee(o.series_id, 'core'::guarantee_tier, null, null, v_from);
    else
      v_res := set_occurrence_day_tier(o.id, 'core', false);
    end if;
  elsif p_action = 'switch_flex' then
    if p_scope = 'series' then
      select coalesce(flex_min_bookings, 2) into v_flexmin from studio_settings where studio_id = o.studio_id;
      if v_multi then
        v_res := demand_weekday_tier_run(o.series_id, v_dow, v_hr, 'flex'::guarantee_tier, coalesce(v_flexmin, 2), v_from);
      else
        v_res := set_series_guarantee(o.series_id, 'flex'::guarantee_tier, coalesce(v_flexmin, 2), null, v_from);
      end if;
    else
      v_res := set_occurrence_day_tier(o.id, 'flex', coalesce(p_confirm_cancel, false));
      if coalesce(v_res->>'ok', 'true') = 'false' then
        return v_res;   -- the 21 (h) confirmation, unchanged; nothing logged yet
      end if;
    end if;
  elsif p_action = 'hide' then
    if p_scope = 'series' and o.series_id is not null then
      for r in select w.id from class_occurrences w
                where w.series_id = o.series_id and w.status = 'scheduled'
                  and w.starts_at >= o.starts_at
                  and not coalesce(w.hidden_from_members, false)
                  and extract(isodow from w.starts_at at time zone v_tz)::int = v_dow
                  and extract(hour from w.starts_at at time zone v_tz)::int = v_hr loop
        perform set_occurrence_visibility(r.id, false);
        n := n + 1;
      end loop;
      v_res := jsonb_build_object('ok', true, 'hidden', n);
    else
      v_res := set_occurrence_visibility(o.id, false);
    end if;
  else
    -- Send a push: nothing changes here. The composer opens prefilled and sends
    -- only when the owner presses Send.
    v_res := jsonb_build_object('ok', true, 'prefill', jsonb_build_object(
               'occurrence_id', o.id, 'class_name', v_name, 'starts_at', o.starts_at,
               'free_seats', greatest(o.capacity - o.booked_count, 0)));
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(), 'demand.action', 'class_occurrences', o.id,
          jsonb_build_object('action', p_action, 'scope', p_scope,
                             'applies_from', case when p_action in ('make_core', 'switch_flex') and p_scope = 'series' then v_from end,
                             'rule', v_rec.rule, 'week', v_week,
                             'slot', jsonb_build_object('dow', v_dow, 'hr', v_hr, 'type_key', v_key, 'type_name', v_name),
                             'evidence', v_evidence, 'result', v_res));
  return jsonb_build_object('ok', true, 'action', p_action, 'result', v_res);
end $function$;

-- -----------------------------------------------------------------------------
-- 9. Templates (anchored). A field is rewritten only when every anchor is found
--    exactly once; otherwise nothing is written and a notice says so.
-- -----------------------------------------------------------------------------
do $$
declare t record; v_txt text; v_html text;
  a_txt  constant text := E'with nothing to re-apply for.\n\n';
  a_html constant text := 'with nothing to re-apply for.</p>';
begin
  -- 134 (c) note: the platform default gains the two tokens after its
  -- "still in the running" paragraph.
  select * into t from notification_templates where key = 'creator_not_selected';
  if not found then
    raise notice 'Step 53: no creator_not_selected default, nothing written';
  elsif t.text_body like '%{intro_offer_line}%' then
    raise notice 'Step 53: creator_not_selected default already has the tokens';
  elsif (length(t.text_body) - length(replace(t.text_body, a_txt, ''))) / length(a_txt) = 1
    and (length(t.html_body) - length(replace(t.html_body, a_html, ''))) / length(a_html) = 1 then
    update notification_templates
       set text_body = replace(text_body, a_txt, a_txt || '{intro_offer_line}{intro_offer_button}'),
           html_body = replace(html_body, a_html, a_html || '{intro_offer_line}{intro_offer_button}')
     where key = 'creator_not_selected';
  else
    raise notice 'Step 53: creator_not_selected default text not as expected, nothing written';
  end if;
end $$;

do $$
declare o record; n_body int; n_txt int; n_html int;
  a1 constant text := E'Loved your class and want to keep going? Our Intro Offer gives you 3 classes in 14 days, made for exactly this moment.\n\n[See the Intro Offer](INTRO_BUY_LINK){button}\n\n';
  a1h constant text := E'<p>Loved your class and want to keep going? Our Intro Offer gives you 3 classes in 14 days, made for exactly this moment.</p>\n<p>[See the Intro Offer](INTRO_BUY_LINK){button}</p>\n';
  r1 constant text := '{intro_offer_line}{intro_offer_button}';
  -- 101 (b): the digest.
  d1 constant text := E'{going_ahead_text}\n\n{cancelled_text}';
  d1r constant text := E'{going_ahead_table}\n\n{cancelled_table}';
  d2 constant text := E'Thank you!\nRPC Studio';
  d2r constant text := E'Thank you!\n\nRPC Studio';
  d1h constant text := E'<p>{going_ahead_text}</p>\n<p>{cancelled_text}</p>';
  d1hr constant text := E'{going_ahead_table}\n{cancelled_table}';
  d2h constant text := '<p>Thank you!<br>RPC Studio</p>';
  d2hr constant text := E'<p>Thank you!</p>\n<p>RPC Studio</p>';
begin
  -- 134 (c) note: Reform's creator_not_selected.
  for o in select x.* from notification_templates_overrides x join studios s on s.id = x.studio_id
            where s.slug = 'reformcollective' and x.key = 'creator_not_selected' loop
    n_body := (length(o.body) - length(replace(o.body, a1, ''))) / length(a1);
    n_txt  := (length(o.body_text) - length(replace(o.body_text, a1, ''))) / length(a1);
    n_html := (length(o.body_html) - length(replace(o.body_html, a1h, ''))) / length(a1h);
    if n_body = 1 and n_txt = 1 and n_html = 1 then
      update notification_templates_overrides
         set body = replace(body, a1, r1), body_text = replace(body_text, a1, r1), body_html = replace(body_html, a1h, r1)
       where studio_id = o.studio_id and key = o.key;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
      values (o.studio_id, null, 'template.override_rewritten', 'notification_templates_overrides', null,
              jsonb_build_object('key', o.key, 'body', o.body, 'body_text', o.body_text, 'body_html', o.body_html),
              (select jsonb_build_object('key', x.key, 'step', 'Step 53, 134 (c) note', 'body', x.body,
                                         'body_text', x.body_text, 'body_html', x.body_html)
                 from notification_templates_overrides x where x.studio_id = o.studio_id and x.key = o.key));
    else
      raise notice 'Step 53: Reform creator_not_selected not as expected (body %, text %, html %), nothing written', n_body, n_txt, n_html;
    end if;
  end loop;

  -- 101 (b): Reform's instructor_daily_digest.
  for o in select x.* from notification_templates_overrides x join studios s on s.id = x.studio_id
            where s.slug = 'reformcollective' and x.key = 'instructor_daily_digest' loop
    if (length(o.body) - length(replace(o.body, d1, ''))) / length(d1) = 1
       and (length(o.body) - length(replace(o.body, d2, ''))) / length(d2) = 1
       and (length(o.body_text) - length(replace(o.body_text, d1, ''))) / length(d1) = 1
       and (length(o.body_text) - length(replace(o.body_text, d2, ''))) / length(d2) = 1
       and (length(o.body_html) - length(replace(o.body_html, d1h, ''))) / length(d1h) = 1
       and (length(o.body_html) - length(replace(o.body_html, d2h, ''))) / length(d2h) = 1 then
      update notification_templates_overrides
         set body = replace(replace(body, d1, d1r), d2, d2r),
             body_text = replace(replace(body_text, d1, d1r), d2, d2r),
             body_html = replace(replace(body_html, d1h, d1hr), d2h, d2hr)
       where studio_id = o.studio_id and key = o.key;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
      values (o.studio_id, null, 'template.override_rewritten', 'notification_templates_overrides', null,
              jsonb_build_object('key', o.key, 'body', o.body, 'body_text', o.body_text, 'body_html', o.body_html),
              (select jsonb_build_object('key', x.key, 'step', 'Step 53, 101 (b)', 'body', x.body,
                                         'body_text', x.body_text, 'body_html', x.body_html)
                 from notification_templates_overrides x where x.studio_id = o.studio_id and x.key = o.key));
    else
      raise notice 'Step 53: Reform instructor_daily_digest not as expected, nothing written';
    end if;
  end loop;
end $$;

-- -----------------------------------------------------------------------------
-- 10. Digests still waiting to send gain the table keys from what they hold, so
--     the rewritten override never meets a payload without them.
-- -----------------------------------------------------------------------------
update notifications
   set payload = payload || jsonb_build_object(
         'going_ahead_table', payload ->> 'going_ahead_text', 'going_ahead_table_html', payload ->> 'going_ahead',
         'cancelled_table', payload ->> 'cancelled_text', 'cancelled_table_html', payload ->> 'cancelled')
 where template_key = 'instructor_daily_digest' and status = 'scheduled'
   and payload ? 'going_ahead_text' and payload ? 'going_ahead' and payload ? 'cancelled_text' and payload ? 'cancelled'
   and not (payload ? 'going_ahead_table');

-- -----------------------------------------------------------------------------
-- 11. Grants, by OID. creator_intro_offer_run is internal: no client role.
--     The re-issues are create or replace, so they keep their grants.
-- -----------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = 'creator_intro_offer_run' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'expected 1 function, matched %', n; end if;
end $$;

-- -----------------------------------------------------------------------------
-- 12. Asserts
-- -----------------------------------------------------------------------------
do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = 'creator_intro_offer_run'
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('render_email', 'instructor_digest_block', 'creator_confirm_winners', 'template_sample_context',
                       'creator_import', 'demand_layer', 'demand_act')
     and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'anon can call: %', v_bad; end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
