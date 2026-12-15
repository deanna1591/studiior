-- Decisions 134 (n) as amended (any web link) and 134 (o) (staff can add a creator's deliverables).
-- creates: creator_staff_submit(uuid, jsonb), creator_staff_add_board(uuid)
-- re-issues: creator_link_clean(text), creator_submit_post(uuid, text, text, text), creator_submit_insights(uuid, text[], int, int, int, int, int), creator_progress_run(uuid, timestamptz), push_templates(), template_sample_context(uuid, text, text)

-- ---- 1. Who added it, when staff did ---------------------------------------------
-- added_at is the marker ("Added by the studio"); added_by may go null if that
-- person's login is ever deleted. The creator's own submission clears both.
alter table creator_deliverables add column if not exists added_by uuid references auth.users(id) on delete set null;
alter table creator_deliverables add column if not exists added_at timestamptz;

-- Staff put screenshots in the creator's folder, as they already read them there.
create policy creator_uploads_staff_write on storage.objects for insert to authenticated
  with check (bucket_id = 'creator-uploads'
              and coalesce(is_desk_up(((storage.foldername(name))[1])::uuid), false));

-- ---- 2. Re-issued from the hosted definitions, only the needed lines added ----------
CREATE OR REPLACE FUNCTION public.creator_link_clean(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  -- Decision 134 (n) as amended: the first web link in the text, else null.
  -- The same strings as lib/creator-link.mjs.
  with words as (
    select n, w, regexp_replace(w, '^[^A-Za-z0-9]+', '') as bare from regexp_split_to_table(
      btrim(replace(regexp_replace(coalesce(p_text, ''), '[\u200B-\u200F\u202A-\u202E\u2060\uFEFF]', '', 'g'), U&'\00A0', ' '),
            E' \t\n\r'), '\s+') with ordinality t(w, n)
  ), found as (
    select n, case when bare ~* '^([A-Za-z0-9-]+\.)+[A-Za-z]{2,}/' then bare
                   else substring(w from '(?i)https?://.*$') end as u
      from words
  ), links as (
    select n, regexp_replace(u, case when position('(' in u) > 0 then '[^A-Za-z0-9/_=&%#?+~*$@)-]+$'
                                     else '[^A-Za-z0-9/_=&%#?+~*$@-]+$' end, '') as u
      from found where u is not null
  )
  select u from links
   where u ~* '^([A-Za-z0-9-]+\.)+[A-Za-z]{2,}/'
      or u ~* '^https?://[^\s/?#@:<>"]+\.[^\s/?#@:<>"]+(:[0-9]+)?([/?#].*)?$'
   order by n limit 1;
$function$;

CREATE OR REPLACE FUNCTION public.creator_submit_post(p_applicant_id uuid, p_reel_url text DEFAULT NULL::text, p_post_url text DEFAULT NULL::text, p_story_path text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; s studios%rowtype; pr jsonb;
  v_list text[]; v_reel text; v_post text; d creator_deliverables%rowtype; v_first boolean;
  v_bytes int; v_story boolean; v_ins_due date; v_sel date;
  v_staff boolean; v_at timestamptz := now();  -- Decision 134 (o)
begin
  select * into a from creator_applicants where id = p_applicant_id;
  -- Decision 134 (o): creator_staff_submit has checked the staff member already.
  v_staff := coalesce(nullif(current_setting('studiior.creator_staff_add', true), '') = p_applicant_id::text, false)
             and coalesce(is_desk_up(a.studio_id), false);
  if not v_staff and not exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid()) then
    raise exception 'That is not your creator entry.' using errcode = 'PT403';
  end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  select * into s from studios where id = a.studio_id;
  pr := creator_progress_run(a.id, now());
  if pr ->> 'session_day' is null then
    raise exception 'Your post opens after your creator session.' using errcode = 'PT409', detail = 'creator_not_attended';
  end if;
  if coalesce((pr ->> 'locked')::boolean, false) then
    raise exception 'Submissions for % closed on %.',
      to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'), to_char((pr ->> 'selection_date')::date, 'FMDD FMMonth')
      using errcode = 'PT409', detail = 'creator_locked';
  end if;

  v_list := coalesce(c.deliverables, array['reel','feed_post']);
  v_reel := case when 'reel' = any(v_list) then nullif(btrim(coalesce(p_reel_url, '')), '') end;
  v_post := case when 'feed_post' = any(v_list) then nullif(btrim(coalesce(p_post_url, '')), '') end;
  if ('reel' = any(v_list) and v_reel is null) or ('feed_post' = any(v_list) and v_post is null) then
    raise exception 'Add every link before you submit.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if v_reel is not null and not creator_link_ok(v_reel) then
    raise exception 'Your Reel link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  if v_post is not null and not creator_link_ok(v_post) then
    raise exception 'Your feed post link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  v_reel := creator_link_clean(v_reel);
  v_post := creator_link_clean(v_post);
  if v_reel is not null and v_reel !~* '^https?://' then v_reel := 'https://' || v_reel; end if;
  if v_post is not null and v_post !~* '^https?://' then v_post := 'https://' || v_post; end if;

  select * into d from creator_deliverables where applicant_id = a.id and kind = 'post' for update;
  v_story := 'story' = any(v_list);
  if v_story and not v_staff and nullif(p_story_path, '') is null
     and not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story') then
    raise exception 'Add a screenshot of your story before you submit.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if v_story and nullif(p_story_path, '') is not null then
    v_bytes := creator_upload_check_run(a.id, p_story_path);
  end if;

  v_first := d.id is null or d.first_submitted_at is null;
  -- Staff give the day it was posted; lateness is judged on it.
  if v_staff then v_at := coalesce(nullif(current_setting('studiior.creator_staff_at', true), '')::timestamptz, now()); end if;
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url,
                                    first_submitted_at, updated_at, added_by, added_at)
  values (a.studio_id, a.campaign_id, a.id, 'post', v_reel, v_post, v_at, now(),
          case when v_staff then auth.uid() end, case when v_staff then now() end)
  on conflict (applicant_id, kind) do update
     set reel_url = excluded.reel_url, post_url = excluded.post_url,
         first_submitted_at = case when v_staff then excluded.first_submitted_at
                                   else coalesce(creator_deliverables.first_submitted_at, excluded.first_submitted_at) end,
         updated_at = now(), added_by = excluded.added_by, added_at = excluded.added_at
  returning * into d;

  if v_story and nullif(p_story_path, '') is not null
     and not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.storage_path = p_story_path) then
    delete from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story';
    insert into creator_uploads (studio_id, deliverable_id, kind, storage_path, bytes)
    values (a.studio_id, d.id, 'story', p_story_path, v_bytes);
  end if;
  if not v_story then
    delete from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story';
  end if;

  if v_first and not v_staff then
    v_ins_due := studio_today(a.studio_id) + coalesce(c.insights_days, 7);
    v_sel := (pr ->> 'selection_date')::date;
    perform queue_notification(a.studio_id, a.member_id, 'creator_post_received',
      jsonb_build_object(
        'insights_due', to_char(v_ins_due, 'FMDay FMDD FMMonth'),
        'selection_date', to_char(v_sel, 'FMDay FMDD FMMonth'),
        'round_month', to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'Thank you, we have your post. Your insights are due on '
                     || to_char(v_ins_due, 'FMDay FMDD FMMonth') || '.'),
      'creator_post_received:' || a.id);
  end if;
  return creator_progress_run(a.id, now());
end $function$;

CREATE OR REPLACE FUNCTION public.creator_submit_insights(p_applicant_id uuid, p_paths text[], p_views integer DEFAULT NULL::integer, p_reach integer DEFAULT NULL::integer, p_likes integer DEFAULT NULL::integer, p_saves integer DEFAULT NULL::integer, p_shares integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; pr jsonb; d creator_deliverables%rowtype;
  v_paths text[]; v_path text; v_first boolean; v_bytes int; v_sel date;
  v_staff boolean;  -- Decision 134 (o)
begin
  select * into a from creator_applicants where id = p_applicant_id;
  -- Decision 134 (o): creator_staff_submit has checked the staff member already.
  v_staff := coalesce(nullif(current_setting('studiior.creator_staff_add', true), '') = p_applicant_id::text, false)
             and coalesce(is_desk_up(a.studio_id), false);
  if not v_staff and not exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid()) then
    raise exception 'That is not your creator entry.' using errcode = 'PT403';
  end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  pr := creator_progress_run(a.id, now());
  if pr ->> 'session_day' is null then
    raise exception 'Your insights open after your creator session.' using errcode = 'PT409', detail = 'creator_not_attended';
  end if;
  if coalesce((pr ->> 'locked')::boolean, false) then
    raise exception 'Submissions for % closed on %.',
      to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'), to_char((pr ->> 'selection_date')::date, 'FMDD FMMonth')
      using errcode = 'PT409', detail = 'creator_locked';
  end if;
  if pr -> 'post' ->> 'first_submitted_at' is null then
    raise exception 'Submit your post first, then your insights.' using errcode = 'PT409', detail = 'creator_post_first';
  end if;

  select array_agg(distinct x) into v_paths from unnest(coalesce(p_paths, array[]::text[])) x where nullif(x, '') is not null;
  if coalesce(cardinality(v_paths), 0) < 1 then
    raise exception 'Add at least one screenshot of your insights.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if cardinality(v_paths) > 4 then
    raise exception 'Up to 4 screenshots.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if coalesce(p_views, 0) < 0 or coalesce(p_reach, 0) < 0 or coalesce(p_likes, 0) < 0
     or coalesce(p_saves, 0) < 0 or coalesce(p_shares, 0) < 0 then
    raise exception 'Numbers are whole numbers, 0 or more.' using errcode = 'PT400', detail = 'creator_bad_number';
  end if;

  select * into d from creator_deliverables where applicant_id = a.id and kind = 'insights' for update;
  v_first := d.id is null or d.first_submitted_at is null;
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, views, reach, likes, saves, shares,
                                    first_submitted_at, updated_at, added_by, added_at)
  values (a.studio_id, a.campaign_id, a.id, 'insights', p_views, p_reach, p_likes, p_saves, p_shares, now(), now(),
          case when v_staff then auth.uid() end, case when v_staff then now() end)
  on conflict (applicant_id, kind) do update
     set views = excluded.views, reach = excluded.reach, likes = excluded.likes,
         saves = excluded.saves, shares = excluded.shares,
         first_submitted_at = coalesce(creator_deliverables.first_submitted_at, excluded.first_submitted_at),
         updated_at = now(), added_by = excluded.added_by, added_at = excluded.added_at
  returning * into d;

  delete from creator_uploads u where u.deliverable_id = d.id and not (u.storage_path = any(v_paths));
  foreach v_path in array v_paths loop
    if not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.storage_path = v_path) then
      v_bytes := creator_upload_check_run(a.id, v_path);
      insert into creator_uploads (studio_id, deliverable_id, kind, storage_path, bytes)
      values (a.studio_id, d.id, 'insight', v_path, v_bytes);
    end if;
  end loop;

  -- Added with the post in one go: creator_deliverable_added says it all.
  if v_first and not (v_staff and coalesce(current_setting('studiior.creator_staff_new_post', true), '') = '1') then
    v_sel := (pr ->> 'selection_date')::date;
    perform queue_notification(a.studio_id, a.member_id, 'creator_insights_received',
      jsonb_build_object(
        'selection_date', to_char(v_sel, 'FMDay FMDD FMMonth'),
        'round_month', to_char(coalesce((pr ->> 'round')::date, (pr ->> 'session_day')::date), 'FMMonth'),
        'creator_url', member_portal_url(a.studio_id, '/creator'),
        'push_body', 'Thank you, we have your insights. Winners are chosen on '
                     || to_char(v_sel, 'FMDay FMDD FMMonth') || '.'),
      'creator_insights_received:' || a.id);
  end if;
  return creator_progress_run(a.id, now());
end $function$;

CREATE OR REPLACE FUNCTION public.creator_progress_run(p_applicant_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; v_tz text; v_today date;
  v_att timestamptz; v_session date; v_sel date; v_post_due date; v_ins_due date; v_post_day date;
  p creator_deliverables%rowtype; i creator_deliverables%rowtype; v_status text;
  v_live boolean; v_miss boolean; v_user uuid; v_noshow boolean;
  v_round date; v_win jsonb;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then return null; end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  select timezone into v_tz from studios where id = a.studio_id;
  v_today := (p_now at time zone v_tz)::date;
  select * into p from creator_deliverables where applicant_id = a.id and kind = 'post';
  select * into i from creator_deliverables where applicant_id = a.id and kind = 'insights';

  if a.member_id is not null then
    select max(o.starts_at) into v_att
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
     where b.member_id = a.member_id and b.status = 'attended';
  end if;

  if v_att is not null then
    v_session  := (v_att at time zone v_tz)::date;
    -- The round is the session's month; it closes on selection_day of the next.
    -- Decision 134 (c): a carried-over creator's round (and a winner's) instead.
    v_round    := coalesce(creator_round_of_run(a.id), date_trunc('month', v_session::timestamp)::date);
    v_sel      := (v_round + interval '1 month')::date
                  + (coalesce(c.selection_day, 5) - 1);
    v_post_due := v_session + coalesce(c.posting_days, 7);
    if p.first_submitted_at is not null then
      v_post_day := (p.first_submitted_at at time zone v_tz)::date;
      v_ins_due  := v_post_day + coalesce(c.insights_days, 7);
    end if;
  end if;

  -- Decision 134 (c): a winner's status comes from the prize and its visits.
  if a.decision = 'winner' then v_win := creator_prize_run(a.id, p_now); end if;

  v_status := case
    when a.decision = 'withdrawn' then 'withdrawn'
    when a.decision = 'not_selected' then 'not_selected'
    when a.decision = 'winner' then coalesce(v_win ->> 'status', 'winner')
    when v_att is not null then case
      when i.first_submitted_at is not null then 'insights_in'
      when p.first_submitted_at is not null then case
        when v_today > v_ins_due then 'overdue_insights'
        when v_today = v_post_day then 'posted'
        else 'insights_due' end
      when v_today > v_post_due then 'overdue_post'
      when v_today > v_session then 'post_due'
      else 'attended' end
    end;

  if v_status is null then
    if a.member_id is not null then
      select bool_or(b.status in ('booked', 'pending_payment', 'waitlisted')),
             bool_or(b.status in ('no_show', 'late_cancelled')),
             bool_or(b.status = 'no_show')
        into v_live, v_miss, v_noshow
        from bookings b
        join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
       where b.member_id = a.member_id;
      select user_id into v_user from members where id = a.member_id;
    end if;
    v_status := case
      when coalesce(v_live, false) then 'booked'
      -- Decision 134 (j): a no-show and a late cancel read apart; no-show wins.
      when coalesce(v_noshow, false) then 'no_show'
      when coalesce(v_miss, false) then 'late_cancelled'
      when v_user is not null then 'signed_in'
      when a.invited_at is not null then 'invited'
      else 'imported' end;
  end if;

  return jsonb_build_object(
    'status', v_status,
    'today', v_today,
    'session_day', v_session,
    'post_due', v_post_due,
    'post_day', v_post_day,
    'insights_due', v_ins_due,
    'selection_date', v_sel,
    'locked', coalesce(v_sel is not null and v_today >= v_sel, false),
    -- Decision 134 (c): the round, where it was carried from, the prize and visits.
    'round', v_round,
    'carried_from', case when a.decision is null and a.round_override is not null
                          and a.round_override = v_round then a.round_override_from end,
    'prize', v_win -> 'prize',
    'visits', coalesce(v_win -> 'visits', '[]'::jsonb),
    'deliverables', to_jsonb(coalesce(c.deliverables, array['reel','feed_post'])),
    'post', case when p.id is null then null else
      jsonb_build_object('id', p.id, 'reel_url', p.reel_url, 'post_url', p.post_url,
        'first_submitted_at', p.first_submitted_at, 'updated_at', p.updated_at,
        'fix_note', p.fix_note, 'fix_requested_at', p.fix_requested_at,
        'added_by_studio', p.added_at is not null,  -- Decision 134 (o)
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = p.id)) end,
    'insights', case when i.id is null then null else
      jsonb_build_object('id', i.id, 'views', i.views, 'reach', i.reach, 'likes', i.likes,
        'saves', i.saves, 'shares', i.shares,
        'first_submitted_at', i.first_submitted_at, 'updated_at', i.updated_at,
        'fix_note', i.fix_note, 'fix_requested_at', i.fix_requested_at,
        'added_by_studio', i.added_at is not null,
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = i.id)) end);
end $function$;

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
    -- Decision 142: the first class offer and its reminder.
    'first_class_offer', 'first_class_offer_reminder',
    -- Decision 134 (m) part 17: the optional push of a staff-written creator email.
    'creator_message',
    -- Decision 134 (o): staff added a creator's post.
    'creator_deliverable_added']
$function$;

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
    -- Decision 134 (o).
    'insights_text', E'\n\nYour insights are due on ' || to_char(v_cday + 7, 'FMDay FMDD FMMonth') || E'. Open your post, tap View insights, take a screenshot and add it on your creator page.\n\nSubmit my insights: ' || member_portal_url(p_studio_id, '/creator?open=insights'),
    'insights_html', '<p>Your insights are due on ' || to_char(v_cday + 7, 'FMDay FMDD FMMonth') || '. Open your post, tap View insights, take a screenshot and add it on your creator page.</p><table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="' || member_portal_url(p_studio_id, '/creator?open=insights') || '" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Submit my insights</a></td></tr></table>',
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
    'offer_line', first_class_offer_line_run(p_studio_id),
    'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/preview'),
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


-- ---- 3. Staff add a creator's deliverables -----------------------------------------
-- p_fields: { post: { reel_url, post_url, story_path, posted_on },
--             insights: { paths: [], views, reach, likes, saves, shares } }, either or both.
-- The saving is creator_submit_post / creator_submit_insights themselves, told by
-- transaction-local flags that staff of this studio are doing it for this creator.
create or replace function creator_staff_submit(p_applicant_id uuid, p_fields jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  a creator_applicants%rowtype; p creator_deliverables%rowtype; i creator_deliverables%rowtype;
  pr jsonb; v_tz text; v_today date; v_post jsonb; v_ins jsonb; v_on date; v_at timestamptz;
  v_new_post boolean := false; v_due date; v_line text; v_url text; v_owes boolean;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then raise exception 'No such creator.' using errcode = 'PT404'; end if;
  if not coalesce(is_desk_up(a.studio_id), false) then
    raise exception 'Adding a creator''s post is for the front desk, a manager or the owner.' using errcode = 'PT403';
  end if;
  if coalesce(a.decision, '') in ('withdrawn', 'not_selected') then
    raise exception 'They are no longer taking part.' using errcode = 'PT409';
  end if;
  v_post := case when jsonb_typeof(p_fields -> 'post') = 'object' then p_fields -> 'post' end;
  v_ins  := case when jsonb_typeof(p_fields -> 'insights') = 'object' then p_fields -> 'insights' end;
  if v_post is null and v_ins is null then
    raise exception 'Add the post or the insights.' using errcode = 'PT400';
  end if;
  pr := creator_progress_run(a.id, now());
  if pr ->> 'session_day' is null then
    raise exception 'They have not attended a creator session yet.' using errcode = 'PT409', detail = 'creator_not_attended';
  end if;
  select timezone into v_tz from studios where id = a.studio_id;
  v_today := studio_today(a.studio_id);
  select * into p from creator_deliverables where applicant_id = a.id and kind = 'post' for update;
  select * into i from creator_deliverables where applicant_id = a.id and kind = 'insights' for update;
  perform set_config('studiior.creator_staff_add', a.id::text, true);

  if v_post is not null then
    if p.first_submitted_at is not null and p.added_at is null then
      raise exception 'They sent this post themselves. Use Needs a fix to ask for a change.' using errcode = 'PT409';
    end if;
    if coalesce(v_post ->> 'posted_on', '') = '' then v_on := v_today;
    elsif v_post ->> 'posted_on' ~ '^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$' then v_on := (v_post ->> 'posted_on')::date;
    else raise exception 'Posted on is a date.' using errcode = 'PT400'; end if;
    if v_on > v_today then
      raise exception 'Posted on cannot be in the future.' using errcode = 'PT400';
    end if;
    if v_on < (pr ->> 'session_day')::date then
      raise exception 'Posted on cannot be before their session on %.', to_char((pr ->> 'session_day')::date, 'FMDD FMMonth')
        using errcode = 'PT400';
    end if;
    -- The day is what counts; noon of it, or this moment when it is today.
    v_at := case when p.first_submitted_at is not null and (p.first_submitted_at at time zone v_tz)::date = v_on then p.first_submitted_at
                 when v_on = v_today then now()
                 else (v_on + time '12:00') at time zone v_tz end;
    v_new_post := p.first_submitted_at is null;
    perform set_config('studiior.creator_staff_at', v_at::text, true);
    perform set_config('studiior.creator_staff_new_post', case when v_new_post then '1' else '' end, true);
    perform creator_submit_post(a.id, v_post ->> 'reel_url', v_post ->> 'post_url', nullif(v_post ->> 'story_path', ''));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    select a.studio_id, auth.uid(), 'creator.deliverable_recorded_by_staff', 'creator_deliverables', d.id,
           case when p.id is null then null else
             jsonb_build_object('reel_url', p.reel_url, 'post_url', p.post_url, 'first_submitted_at', p.first_submitted_at) end,
           jsonb_build_object('kind', 'post', 'applicant_id', a.id, 'reel_url', d.reel_url, 'post_url', d.post_url,
                              'posted_on', v_on, 'edit', not v_new_post)
      from creator_deliverables d where d.applicant_id = a.id and d.kind = 'post';
  end if;

  if v_ins is not null then
    if i.first_submitted_at is not null and i.added_at is null then
      raise exception 'They sent these insights themselves. Use Needs a fix to ask for a change.' using errcode = 'PT409';
    end if;
    perform creator_submit_insights(a.id,
      (select array_agg(x) from jsonb_array_elements_text(case when jsonb_typeof(v_ins -> 'paths') = 'array' then v_ins -> 'paths' else '[]'::jsonb end) x),
      (v_ins ->> 'views')::int, (v_ins ->> 'reach')::int, (v_ins ->> 'likes')::int, (v_ins ->> 'saves')::int, (v_ins ->> 'shares')::int);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    select a.studio_id, auth.uid(), 'creator.deliverable_recorded_by_staff', 'creator_deliverables', d.id,
           case when i.id is null then null else
             jsonb_build_object('views', i.views, 'reach', i.reach, 'likes', i.likes, 'saves', i.saves, 'shares', i.shares) end,
           jsonb_build_object('kind', 'insights', 'applicant_id', a.id, 'views', d.views, 'reach', d.reach,
                              'likes', d.likes, 'saves', d.saves, 'shares', d.shares, 'edit', i.first_submitted_at is not null)
      from creator_deliverables d where d.applicant_id = a.id and d.kind = 'insights';
  end if;

  pr := creator_progress_run(a.id, now());
  -- Told once, when the post goes in. Insights added on their own send the
  -- existing creator_insights_received, from creator_submit_insights.
  if v_new_post and a.member_id is not null then
    v_owes := pr -> 'insights' ->> 'first_submitted_at' is null;
    v_due := (pr ->> 'insights_due')::date;
    v_line := 'Your insights ' || case when v_due < v_today then 'were due on ' || to_char(v_due, 'FMDay FMDD FMMonth')
                                       when v_due = v_today then 'are due today'
                                       else 'are due on ' || to_char(v_due, 'FMDay FMDD FMMonth') end
              || '. Open your post, tap View insights, take a screenshot and add it on your creator page.';
    v_url := member_portal_url(a.studio_id, case when v_owes then '/creator?open=insights' else '/creator' end);
    perform queue_notification(a.studio_id, a.member_id, 'creator_deliverable_added',
      jsonb_build_object(
        'insights_text', case when v_owes then E'\n\n' || v_line || E'\n\nSubmit my insights: ' || v_url else '' end,
        'insights_html', case when v_owes then '<p>' || v_line || '</p>'
          || '<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="'
          || v_url || '" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Submit my insights</a></td></tr></table>' else '' end,
        'creator_url', v_url,
        'url', v_url,
        'push_body', 'We''ve added your post for you. Thank you!'
                     || case when v_owes then ' Your insights ' || case when v_due < v_today then 'were' else 'are' end || ' due '
                          || case when v_due = v_today then 'today' else 'on ' || to_char(v_due, 'FMDay FMDD FMMonth') end || '.' else '' end),
      'creator_deliverable_added:' || a.id);
  end if;

  perform set_config('studiior.creator_staff_add', '', true);
  perform set_config('studiior.creator_staff_at', '', true);
  perform set_config('studiior.creator_staff_new_post', '', true);
  return pr;
end $function$;

-- ---- 4. The creators staff can add for ---------------------------------------------
-- Owner, manager and front desk. Only who attended, is still in the running, is not
-- locked, and owes a post or insights or has something staff added. No email, no
-- score, no note: the front desk reads this and nothing else of Creator Collab.
create or replace function creator_staff_add_board(p_studio_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare v_rows jsonb;
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'Adding a creator''s post is for the front desk, a manager or the owner.' using errcode = 'PT403';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', x.id, 'campaign_id', x.campaign_id, 'campaign_name', x.campaign_name,
           'name', x.name, 'instagram_handle', x.instagram_handle,
           'status', x.p ->> 'status', 'round', x.p ->> 'round', 'session_day', x.p ->> 'session_day',
           'post_due', x.p ->> 'post_due', 'insights_due', x.p ->> 'insights_due', 'post_day', x.p ->> 'post_day',
           'selection_date', x.p ->> 'selection_date', 'deliverables', x.p -> 'deliverables',
           'post', x.p -> 'post', 'insights', x.p -> 'insights')
           order by x.p ->> 'session_day', x.id), '[]'::jsonb)
    into v_rows
    from (select a.id, a.campaign_id, c.name as campaign_name, a.name, a.instagram_handle,
                 creator_progress_run(a.id, now()) as p
            from creator_applicants a
            join creator_campaigns c on c.id = a.campaign_id
           where a.studio_id = p_studio_id and a.decision is null and a.member_id is not null
             and exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                          where b.member_id = a.member_id and b.status = 'attended'
                            and o.creator_campaign_id = a.campaign_id)) x
   where not coalesce((x.p ->> 'locked')::boolean, false)
     and (x.p -> 'post' ->> 'first_submitted_at' is null
          or x.p -> 'insights' ->> 'first_submitted_at' is null
          or coalesce((x.p -> 'post' ->> 'added_by_studio')::boolean, false)
          or coalesce((x.p -> 'insights' ->> 'added_by_studio')::boolean, false));
  return jsonb_build_object('today', studio_today(p_studio_id),
    'timezone', (select timezone from studios where id = p_studio_id), 'rows', v_rows);
end $function$;

-- ---- 5. The email ------------------------------------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_deliverable_added', '{first_name}, we''ve added your post for you',
'Hi {first_name},

Thank you for sharing your post with us! We have added it to your creator page for you, so there is nothing else you need to do for it.{insights_text}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you for sharing your post with us! We have added it to your creator page for you, so there is nothing else you need to do for it.</p>{insights_html}<p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (o). Once, when staff add a creator''s post for them.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body, v.body_html
  from studios s
 cross join (values
  ('creator_deliverable_added', '{first_name}, we''ve added your post for you',
'Hi {first_name},

Thank you so much for your post! We''ve added it to your creator page for you, so there''s nothing else you need to do for it.{insights_text}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Thank you so much for your post! We''ve added it to your creator page for you, so there''s nothing else you need to do for it.</p>
{insights_html}
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
 ) v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 6. Grants, by OID --------------------------------------------------------------
do $$
declare f record; n int := 0; v_anon int;
begin
  for f in select oid::regprocedure as sig, proname from pg_proc
            where pronamespace = 'public'::regnamespace
              and proname in ('creator_staff_submit', 'creator_staff_add_board', 'creator_submit_post', 'creator_submit_insights',
                              'creator_progress_run', 'creator_link_clean', 'push_templates', 'template_sample_context')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('creator_staff_submit', 'creator_staff_add_board', 'creator_submit_post', 'creator_submit_insights') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 8 then raise exception 'Decision 134 (o) grants: expected 8 functions, matched %', n; end if;
  select count(*) into v_anon from pg_proc q
   where q.pronamespace = 'public'::regnamespace and has_function_privilege('anon', q.oid, 'execute');
  if v_anon <> 16 then raise exception 'Decision 134 (o): the anon surface must stay sixteen, found %', v_anon; end if;
  if not ('creator_deliverable_added' = any (push_templates())) then raise exception 'Decision 134 (o): not a push template'; end if;
end $$;
