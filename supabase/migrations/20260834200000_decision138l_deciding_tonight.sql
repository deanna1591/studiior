-- creates: owner_deciding_block_run(uuid,timestamptz), owner_today_block_run(uuid,date,timestamptz)
-- re-issues: sweep_daily_money_checks(), template_sample_context(uuid,text,text)
-- =============================================================================
-- Step 56, Decision 138 (l): the morning summary shows what is decided tonight.
--  (1) owner_deciding_block_run: today's remaining flex cut-offs, one line per
--      class still short of its minimum, headed "Deciding tonight at {time}"
--  (2) "Deciding today" with " · by {time}" per line when the cut-offs differ
--  (3) owner_today_block_run: a held-open class (Decision 129) before its final
--      cut-off reads " · spots open, book by {time}"
--  (4) the 138 (d) needs-more flag is unchanged
--  (5) {deciding_text}/{deciding_html} in the sweep's payload, the platform
--      default and template_sample_context; service role only; anon stays 16
-- owner_today_block_run gains p_now (default now()) so a send can be rendered
-- for a given moment: a signature change, so it is dropped and created, and
-- its grants are re-applied by OID below. Every other function is a
-- byte-faithful re-issue of its newest definition (migration 407) plus the
-- lines marked "Decision 138 (l)".
-- =============================================================================

drop function if exists owner_today_block_run(uuid, date);
-- -----------------------------------------------------------------------------
-- (3) Today's classes for the owner, one plain line each, in start order, as of
-- p_now (the sweep passes nothing, so now()).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.owner_today_block_run(p_studio uuid, p_date date, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_fmt text; v_lines text[] := '{}'; v_n int := 0; v_booked int := 0;
  c jsonb; o class_occurrences%rowtype; g record; v_kind text; v_paid int;
  v_line text; v_flag text; v_coach text; v_txt text; v_html text;
begin
  select s.timezone, coalesce(st.time_format, '24h') into v_tz, v_fmt
    from studios s left join studio_settings st on st.studio_id = s.id
   where s.id = p_studio;
  if v_tz is null then return null; end if;

  for c in select x from jsonb_array_elements(dashboard_today_classes(p_studio, p_date)) x loop
    select * into o from class_occurrences where id = (c ->> 'occurrence_id')::uuid;
    select * into g from occurrence_guarantee_run(o.id);
    select ct.session_kind::text into v_kind from class_types ct where ct.id = o.class_type_id;
    v_paid := coalesce(occurrence_paid_count_run(o.id), 0);
    v_flag := '';
    if o.creator_campaign_id is not null then
      v_flag := ' · creator session';
    elsif coalesce(v_kind, 'group') <> 'group' then
      v_flag := ' · private';
    -- Decision 138 (l) (3): held open behind a running class, final cut-off ahead.
    elsif o.held_open_until is not null and o.committed_at is null
          and p_now < o.held_open_until and late_flex_book_by_run(o.id) is not null then
      v_flag := ' · spots open, book by ' || late_flex_book_by_run(o.id);
    elsif g.tier = 'flex' and o.committed_at is null
          and g.cutoff_at is not null and p_now < g.cutoff_at
          and coalesce(g.minimum, 0) > v_paid then
      v_flag := ' · needs ' || (g.minimum - v_paid) || ' more by ' || fmt_clock(g.cutoff_at, v_tz, v_fmt);
    end if;
    v_coach := nullif(btrim(coalesce(c ->> 'instructor', '')), '');
    v_line := fmt_clock((c ->> 'starts_at')::timestamptz, v_tz, v_fmt) || ' ' || (c ->> 'name')
              || coalesce(' · ' || v_coach, '')
              || ' · ' || coalesce((c ->> 'booked')::int, 0) || '/' || coalesce((c ->> 'capacity')::int, 0) || ' booked'
              || v_flag;
    v_lines := v_lines || v_line;
    v_n := v_n + 1;
    v_booked := v_booked + coalesce((c ->> 'booked')::int, 0);
  end loop;

  if v_n = 0 then
    v_txt := 'There are no classes on the schedule today.';
    v_html := '<p>There are no classes on the schedule today.</p>';
  else
    v_txt := array_to_string(v_lines, E'\n');
    v_html := '<p>' || array_to_string(
                (select array_agg(replace(replace(replace(l, '&', '&amp;'), '<', '&lt;'), '>', '&gt;') order by i)
                   from unnest(v_lines) with ordinality u(l, i)), '<br>') || '</p>';
  end if;

  return jsonb_build_object(
    'n_classes', v_n,
    'n_booked', v_booked,
    'schedule_text', v_txt,
    'schedule_html', v_html,
    'day_counts', case when v_n = 0 then 'no classes'
                       else v_n || case when v_n = 1 then ' class, ' else ' classes, ' end || v_booked || ' booked' end);
end $function$;


-- -----------------------------------------------------------------------------
-- (1), (2) The classes decided later today: a flex cut-off after p_now and
-- before the end of the studio's day, not cancelled, not committed, not
-- hidden, not a creator session, not held open (those are on today's lines,
-- (3)), with paid seats below the minimum. Empty strings when there are none.
-- -----------------------------------------------------------------------------
create or replace function owner_deciding_block_run(p_studio uuid, p_now timestamptz)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_tz text; v_fmt text; v_hours int; v_eod timestamptz;
  r record; g record; v_paid int; v_coach text;
  v_lines text[] := '{}'; v_cuts timestamptz[] := '{}'; v_head text; v_txt text; v_html text; k int;
begin
  select s.timezone, coalesce(st.time_format, '24h'), coalesce(st.flex_deadline_hours, 0)
    into v_tz, v_fmt, v_hours
    from studios s left join studio_settings st on st.studio_id = s.id
   where s.id = p_studio;
  if v_tz is null or p_now is null then
    return jsonb_build_object('deciding_text', '', 'deciding_html', '');
  end if;
  v_eod := (((p_now at time zone v_tz)::date + 1)::timestamp at time zone v_tz);

  -- A flex cut-off is the night before or a number of hours before, so any class
  -- decided today starts before the end of today plus that lead and a day.
  for r in
    select o.id, o.starts_at, o.name, o.capacity, o.booked_count,
           split_part(coalesce(i.display_name, ''), ' ', 1) as coach
      from class_occurrences o
      left join instructors i on i.id = o.instructor_id
     where o.studio_id = p_studio
       and o.status = 'scheduled'
       and o.committed_at is null
       and not coalesce(o.hidden_from_members, false)
       and o.creator_campaign_id is null
       and o.held_open_until is null
       and o.starts_at > p_now
       and o.starts_at < v_eod + make_interval(hours => greatest(v_hours, 0)) + interval '2 days'
     order by o.starts_at, o.id
  loop
    select * into g from occurrence_guarantee_run(r.id);
    continue when g.tier is distinct from 'flex' or g.cutoff_at is null
               or g.cutoff_at <= p_now or g.cutoff_at >= v_eod;
    v_paid := coalesce(occurrence_paid_count_run(r.id), 0);
    continue when coalesce(g.minimum, 0) <= v_paid;
    v_coach := nullif(btrim(r.coach), '');
    v_lines := v_lines || (to_char(r.starts_at at time zone v_tz, 'FMDy') || ' ' || fmt_clock(r.starts_at, v_tz, v_fmt)
               || ' ' || r.name || coalesce(' · ' || v_coach, '')
               || ' · ' || coalesce(r.booked_count, 0) || '/' || coalesce(r.capacity, 0) || ' booked'
               || ' · needs ' || (g.minimum - v_paid) || ' more');
    v_cuts := v_cuts || g.cutoff_at;
  end loop;

  if coalesce(array_length(v_lines, 1), 0) = 0 then
    return jsonb_build_object('deciding_text', '', 'deciding_html', '');
  end if;

  if (select count(distinct fmt_clock(c, v_tz, v_fmt)) from unnest(v_cuts) c) = 1 then
    v_head := 'Deciding tonight at ' || fmt_clock(v_cuts[1], v_tz, v_fmt);
  else
    v_head := 'Deciding today';
    for k in 1 .. array_length(v_lines, 1) loop
      v_lines[k] := v_lines[k] || ' · by ' || fmt_clock(v_cuts[k], v_tz, v_fmt);
    end loop;
  end if;

  v_txt := v_head || E'\n' || array_to_string(v_lines, E'\n');
  v_html := '<p>' || v_head || E'</p>\n<p>' || array_to_string(
              (select array_agg(replace(replace(replace(l, '&', '&amp;'), '<', '&lt;'), '>', '&gt;') order by n)
                 from unnest(v_lines) with ordinality u(l, n)), '<br>') || E'</p>\n';
  return jsonb_build_object('deciding_text', v_txt, 'deciding_html', v_html);
end $$;

-- -----------------------------------------------------------------------------
-- (5) The sweep carries the deciding section.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sweep_daily_money_checks()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; v_owner uuid; v_chk jsonb; v_sent int := 0; v_today date; v_origin text;
  -- Decision 138: today's classes and the attention lines for the morning summary.
  v_day jsonb; v_first text; v_att_txt text; v_att_html text;
  -- Decision 138 (l): what is decided later today.
  v_dec jsonb;
begin
  if not is_service_context() then
    raise exception 'the daily check sweep runs as the backend' using errcode = 'PT403';
  end if;
  v_origin := coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com');

  for s in
    select st.id, st.timezone from studios st
     join studio_settings ss on ss.studio_id = st.id
    where st.status = 'active' and coalesce(ss.daily_check_enabled, true)
      and (now() at time zone st.timezone)::time >= time '07:00'
  loop
    v_today := (now() at time zone s.timezone)::date;
    select ss.user_id into v_owner from studio_staff ss
     where ss.studio_id = s.id and ss.role = 'owner' and ss.status = 'active'
     order by ss.created_at limit 1;
    if v_owner is null then continue; end if;

    v_chk := daily_money_check(s.id);
    -- Decision 138 (b) to (f): the day's schedule, the owner's first name, and
    -- only the check items that found something (the existing item lines).
    v_day := owner_today_block_run(s.id, v_today);
    v_dec := owner_deciding_block_run(s.id, now());
    select coalesce(nullif(split_part(btrim(coalesce(pr.full_name, '')), ' ', 1), ''), 'there') into v_first
      from profiles pr where pr.id = v_owner;
    if coalesce((v_chk ->> 'n')::int, 0) = 0 then
      v_att_txt := 'Nothing needs your attention.';
      v_att_html := '<p>Nothing needs your attention.</p>';
    else
      select string_agg(x, E'\n' order by i),
             '<p>' || string_agg(replace(replace(replace(x, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '<br>' order by i) || '</p>'
        into v_att_txt, v_att_html
        from jsonb_array_elements_text(v_chk -> 'items') with ordinality a(x, i);
    end if;
    if queue_shift_notice(s.id, v_owner, 'owner_daily_check',
         jsonb_build_object(
           'count_label', v_chk->>'count_label',
           'items_html',  v_chk->>'items_html',
           'items_text',  v_chk->>'items_text',
           'dashboard_url', v_origin || '/')
         -- Decision 138: the morning summary's tokens.
         || jsonb_build_object(
           'first_name', coalesce(v_first, 'there'),
           'n_classes', coalesce((v_day ->> 'n_classes')::int, 0),
           'n_booked', coalesce((v_day ->> 'n_booked')::int, 0),
           'day_counts', coalesce(v_day ->> 'day_counts', 'no classes'),
           'schedule_text', coalesce(v_day ->> 'schedule_text', 'There are no classes on the schedule today.'),
           'schedule_html', coalesce(v_day ->> 'schedule_html', '<p>There are no classes on the schedule today.</p>'),
           'schedule_table_html', coalesce(v_day ->> 'schedule_html', '<p>There are no classes on the schedule today.</p>'),
           'attention_text', v_att_txt,
           'attention_html', v_att_html)
         -- Decision 138 (l): the deciding section, empty when there is none.
         || jsonb_build_object(
           'deciding_text', coalesce(v_dec ->> 'deciding_text', ''),
           'deciding_html', coalesce(v_dec ->> 'deciding_html', '')),
         'owner_daily_check:' || s.id || ':' || to_char(v_today, 'YYYYMMDD')) is not null then
      v_sent := v_sent + 1;
    end if;
  end loop;
  return jsonb_build_object('emailed', v_sent);
end $function$;

-- -----------------------------------------------------------------------------
-- (5) The test-send sample.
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

-- -----------------------------------------------------------------------------
-- (5) The platform default gains the deciding paragraph. Studio overrides are
-- not touched. An empty section collapses (the Step 54 renderer).
-- -----------------------------------------------------------------------------
update notification_templates
   set text_body = replace(text_body, E'{schedule_text}\n\nNeeds your attention',
                                      E'{schedule_text}\n\n{deciding_text}\n\nNeeds your attention'),
       html_body = replace(html_body, E'{schedule_html}\n<p>Needs your attention</p>',
                                      E'{schedule_html}\n{deciding_html}<p>Needs your attention</p>')
 where key = 'owner_daily_check'
   and position('{deciding_text}' in text_body) = 0;
do $$
begin
  if (select count(*) from notification_templates where key = 'owner_daily_check'
         and position(E'{schedule_text}\n\n{deciding_text}\n\nNeeds your attention' in text_body) > 0
         and position(E'{schedule_html}\n{deciding_html}<p>Needs your attention</p>' in html_body) > 0) <> 1 then
    raise exception 'Decision 138 (l): the owner_daily_check default did not take the deciding paragraph';
  end if;
end $$;

-- -----------------------------------------------------------------------------
-- Grants, by OID. Both block functions: service role only (the drop and create
-- of owner_today_block_run re-opened its hosted default grants).
-- -----------------------------------------------------------------------------
do $$
declare p record; n int := 0;
begin
  for p in select pr.oid from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace
            where ns.nspname = 'public' and pr.proname in ('owner_today_block_run', 'owner_deciding_block_run') loop
    execute format('revoke execute on function %s from public, anon, authenticated', p.oid::regprocedure);
    execute format('grant execute on function %s to service_role', p.oid::regprocedure);
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'Decision 138 (l): expected 2 block functions, revoked %', n; end if;
end $$;

-- Nothing here is client-reachable; the anon surface stays EXACTLY SIXTEEN.
do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('owner_today_block_run', 'owner_deciding_block_run')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'Decision 138 (l): client-reachable: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('sweep_daily_money_checks', 'template_sample_context')
     and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'Decision 138 (l): anon can call: %', v_bad; end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'Decision 138 (l): anon surface is %, expected 16', v_anon; end if;
end $$;
