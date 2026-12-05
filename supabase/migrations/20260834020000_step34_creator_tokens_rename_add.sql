-- creates: creator_applicant_check_run(uuid, text, text), creator_applicant_add(uuid, jsonb)
-- re-issues: template_sample_context(uuid, text, text), creator_campaign_save(uuid, uuid, jsonb), creator_import(uuid, jsonb)
--
-- Step 34: Decision 80 (g), 134 (d), 134 (e). (134 (c)'s note is app only.)
--
--   * template_sample_context, re-issued from 20260833860000 (the live
--     definition, byte for byte) with a creator part: every token the eleven
--     creator emails use, from the studio's open campaign or placeholders,
--     merged first so existing keys keep their values.
--   * creator_campaign_save, re-issued from 20260834000000: a name change
--     writes creator.campaign_renamed with both plan names before and after.
--   * creator_applicants.source ('import' or 'manual').
--   * creator_applicant_check_run: the importer's lowercasing, handle pattern
--     and duplicate check, now shared. creator_import, re-issued from
--     20260833960000, calls it (behaviour unchanged).
--   * creator_applicant_add (manager-up): one creator by hand, refusals as
--     sentences, source manual, audited creator.applicant_added.

alter table creator_applicants add column source text not null default 'import';
alter table creator_applicants add constraint creator_applicants_source_check check (source in ('import', 'manual'));

-- ---------------------------------------------------------------- creator_applicant_check_run
create or replace function creator_applicant_check_run(p_campaign_id uuid, p_email text, p_handle text)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare v_email text; v_handle text; v_dup text;
begin
  v_email := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_handle := nullif(lower(btrim(coalesce(p_handle, ''))), '');
  if v_handle is not null and v_handle !~ '^@[a-z0-9._]{1,30}$' then v_handle := null; end if;
  if v_email is not null and exists (select 1 from creator_applicants a
                                      where a.campaign_id = p_campaign_id and lower(a.email) = v_email) then
    v_dup := 'email';
  elsif v_handle is not null and exists (select 1 from creator_applicants a
                                          where a.campaign_id = p_campaign_id and a.instagram_handle = v_handle) then
    v_dup := 'handle';
  end if;
  return jsonb_build_object('email', v_email, 'handle', v_handle, 'duplicate', v_dup);
end $$;

-- ---------------------------------------------------------------- creator_applicant_add
create or replace function creator_applicant_add(p_campaign_id uuid, p_fields jsonb)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  c creator_campaigns%rowtype; f jsonb := coalesce(p_fields, '{}'::jsonb); v_chk jsonb;
  v_name text; v_email text; v_handle text; v_member uuid; v_followers int; a creator_applicants%rowtype;
begin
  select * into c from creator_campaigns where id = p_campaign_id;
  if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(c.studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;

  v_name := left(btrim(coalesce(f ->> 'name', '')), 120);
  if v_name = '' then raise exception 'Add the creator''s name.' using errcode = 'PT400'; end if;
  v_chk := creator_applicant_check_run(c.id, f ->> 'email', f ->> 'instagram_handle');
  v_handle := v_chk ->> 'handle';
  v_email := v_chk ->> 'email';
  if v_handle is null then
    raise exception 'Enter an Instagram handle like @name.' using errcode = 'PT400';
  end if;
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Enter a valid email.' using errcode = 'PT400';
  end if;
  if nullif(btrim(coalesce(f ->> 'follower_count', '')), '') is not null then
    if btrim(f ->> 'follower_count') !~ '^[0-9]{1,9}$' then
      raise exception 'Followers must be a whole number.' using errcode = 'PT400';
    end if;
    v_followers := btrim(f ->> 'follower_count')::int;
  end if;
  if v_chk ->> 'duplicate' = 'email' then
    raise exception '% is already in this campaign.', v_email using errcode = 'PT409';
  elsif v_chk ->> 'duplicate' = 'handle' then
    raise exception '% is already in this campaign.', v_handle using errcode = 'PT409';
  end if;

  select m.id into v_member from members m
   where m.studio_id = c.studio_id and lower(m.email) = v_email and m.deleted_at is null
   limit 1;

  insert into creator_applicants (studio_id, campaign_id, member_id, name, email, instagram_handle,
                                  follower_count, sample_link, collab_style, notes, applied_at,
                                  needs_review, review_reason, source)
  values (c.studio_id, c.id, v_member, v_name, v_email, v_handle, v_followers,
          left(nullif(btrim(coalesce(f ->> 'sample_link', '')), ''), 500),
          left(nullif(btrim(coalesce(f ->> 'collab_style', '')), ''), 200),
          left(nullif(btrim(coalesce(f ->> 'notes', '')), ''), 4000),
          now(), false, null, 'manual')
  returning * into a;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(), 'creator.applicant_added', 'creator_applicants', a.id, to_jsonb(a));
  return jsonb_build_object('ok', true, 'id', a.id);
end $$;

-- ---------------------------------------------------------------- template_sample_context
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
    'valid_until', to_char(v_cday + coalesce(cc.prize_validity_days, 30), 'FMDay FMDD FMMonth'),
    'note_text', 'The Reels for your last two visits did not come in, so we have ended the prize early.');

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

-- ---------------------------------------------------------------- creator_campaign_save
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
      || ' may reshare them with credit to you. Your insights are used only to score your entry and are never published.';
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

-- ---------------------------------------------------------------- creator_import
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
                                    needs_review, review_reason)
    values (c.studio_id, c.id, v_member, left(btrim(coalesce(r ->> 'name', '')), 120), v_email, v_handle,
            left(nullif(btrim(coalesce(r ->> 'instagram_raw', '')), ''), 500),
            left(nullif(btrim(coalesce(r ->> 'sample_link', '')), ''), 500),
            left(nullif(btrim(coalesce(r ->> 'collab_style', '')), ''), 200),
            left(nullif(btrim(coalesce(r ->> 'notes', '')), ''), 4000),
            case when nullif(r ->> 'applied_at', '') is not null then (r ->> 'applied_at')::timestamptz end,
            v_review, case when v_review then v_reason end)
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


-- ---------------------------------------------------------------- grants and the anon surface
do $$
declare n int := 0; r record;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname in ('creator_applicant_check_run', 'creator_applicant_add') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    if r.proname = 'creator_applicant_add' then
      execute format('grant execute on function %s to authenticated, service_role', r.sig);
    else
      execute format('grant execute on function %s to service_role', r.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'expected 2 new creator functions, matched %', n; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('authenticated', 'creator_applicant_check_run(uuid, text, text)', 'execute')
     or has_function_privilege('anon', 'creator_applicant_add(uuid, jsonb)', 'execute')
     or not has_function_privilege('authenticated', 'creator_applicant_add(uuid, jsonb)', 'execute')
     or has_function_privilege('anon', 'template_sample_context(uuid, text, text)', 'execute')
     or has_function_privilege('anon', 'creator_campaign_save(uuid, uuid, jsonb)', 'execute')
     or has_function_privilege('anon', 'creator_import(uuid, jsonb)', 'execute') then
    raise exception 'Step 34 grants are not as intended';
  end if;
end $$;
