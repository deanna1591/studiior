-- Decision 134 (n): creator links accept every real Instagram and TikTok link.
-- creates: creator_link_clean(text)
-- re-issues: creator_link_ok(text), creator_submit_post(uuid, text, text, text), creator_submit_visit_reel(uuid, text)

-- The one post link in what the creator pasted, trimmed of spaces and any text
-- around it; null when there is none, more than one, or it is not a single
-- Instagram or TikTok post. The patterns are those of lib/creator-link.mjs,
-- character for character (test/creator-link.test.mjs compares them).
CREATE OR REPLACE FUNCTION public.creator_link_clean(p_text text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  with words as (
    select w from regexp_split_to_table(
      btrim(replace(regexp_replace(coalesce(p_text, ''), '[\u200B-\u200F\u202A-\u202E\u2060\uFEFF]', '', 'g'), U&'\00A0', ' '),
            E' \t\n\r'), '\s+') as w
  ), cut as (
    select w ~* 'https?://' and w !~* '^[^/]*https?://' as two,
           case when w ~* 'https?://' then substring(w from '(?i)https?://.*$')
                else regexp_replace(w, '^[^A-Za-z0-9]+', '') end as u
      from words
  ), links as (
    select two, regexp_replace(u, '[^A-Za-z0-9/_=&%#?+~*$@-]+$', '') as u
      from cut where two or u ~* '^(https?://|[A-Za-z0-9.-]+\.[A-Za-z]{2,}/)'
  )
  select case when count(*) = 1 and not bool_or(two)
                   and not bool_or(u ~* '(https?://.*https?://|(instagram|tiktok)\.com/.*(instagram|tiktok)\.com/)')
                   and bool_and(u ~* ('^(https?://)?('
    || '((www|m)\.)?instagram\.com/([A-Za-z0-9_.]+/)?(reels?|p|tv)/[A-Za-z0-9_-]+'
    || '|((www|m)\.)?instagram\.com/share/[A-Za-z0-9_-]{6,}'
    || '|((www|m)\.)?tiktok\.com/@[A-Za-z0-9_.]+/(video|photo)/[0-9]+'
    || '|(vm|vt)\.tiktok\.com/[A-Za-z0-9]+'
    || '|((www|m)\.)?tiktok\.com/t/[A-Za-z0-9]+'
    || ')/?([?#].*)?$'))
              then min(u) end
    from links;
$function$;

CREATE OR REPLACE FUNCTION public.creator_link_ok(p_url text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  -- Decision 134 (n): the rule lives in creator_link_clean.
  select creator_link_clean(p_url) is not null;
$function$;

-- Only the link check lines differ from the previous definitions.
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
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not exists (select 1 from members m where m.id = a.member_id and m.user_id = auth.uid()) then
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
  if v_story and nullif(p_story_path, '') is null
     and not exists (select 1 from creator_uploads u where u.deliverable_id = d.id and u.kind = 'story') then
    raise exception 'Add a screenshot of your story before you submit.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if v_story and nullif(p_story_path, '') is not null then
    v_bytes := creator_upload_check_run(a.id, p_story_path);
  end if;

  v_first := d.id is null or d.first_submitted_at is null;
  insert into creator_deliverables (studio_id, campaign_id, applicant_id, kind, reel_url, post_url,
                                    first_submitted_at, updated_at)
  values (a.studio_id, a.campaign_id, a.id, 'post', v_reel, v_post, now(), now())
  on conflict (applicant_id, kind) do update
     set reel_url = excluded.reel_url, post_url = excluded.post_url,
         first_submitted_at = coalesce(creator_deliverables.first_submitted_at, excluded.first_submitted_at),
         updated_at = now()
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

  if v_first then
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

CREATE OR REPLACE FUNCTION public.creator_submit_visit_reel(p_visit_id uuid, p_reel_url text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v creator_visit_reels%rowtype; a creator_applicants%rowtype; v_url text;
begin
  select * into v from creator_visit_reels where id = p_visit_id;
  if not exists (select 1 from creator_applicants ap join members m on m.id = ap.member_id
                  where ap.id = v.applicant_id and m.user_id = auth.uid()) then
    raise exception 'That is not your creator entry.' using errcode = 'PT403';
  end if;
  select * into a from creator_applicants where id = v.applicant_id;
  if a.prize_withdrawn_at is not null then
    raise exception 'Your prize has ended.' using errcode = 'PT409', detail = 'creator_prize_ended';
  end if;
  v_url := nullif(btrim(coalesce(p_reel_url, '')), '');
  if v_url is null then
    raise exception 'Add your Reel link.' using errcode = 'PT400', detail = 'creator_incomplete';
  end if;
  if not creator_link_ok(v_url) then
    raise exception 'Your Reel link doesn''t look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  v_url := creator_link_clean(v_url);
  if v_url !~* '^https?://' then v_url := 'https://' || v_url; end if;
  update creator_visit_reels
     set reel_url = v_url, submitted_at = coalesce(submitted_at, now()), updated_at = now()
   where id = v.id;
  return creator_progress_run(a.id, now());
end $function$;

-- Internal helpers: the owner and the service role only, as creator_link_ok was.
revoke execute on function creator_link_clean(text) from public, anon, authenticated;
revoke execute on function creator_link_ok(text) from public, anon, authenticated;
grant execute on function creator_link_clean(text) to service_role;
grant execute on function creator_link_ok(text) to service_role;

do $$
begin
  if has_function_privilege('anon', 'creator_link_clean(text)', 'execute')
     or has_function_privilege('authenticated', 'creator_link_clean(text)', 'execute')
     or has_function_privilege('authenticated', 'creator_link_ok(text)', 'execute') then
    raise exception 'the creator link helpers must stay internal';
  end if;
  if has_function_privilege('anon', 'creator_submit_post(uuid, text, text, text)', 'execute')
     or not has_function_privilege('authenticated', 'creator_submit_post(uuid, text, text, text)', 'execute')
     or has_function_privilege('anon', 'creator_submit_visit_reel(uuid, text)', 'execute')
     or not has_function_privilege('authenticated', 'creator_submit_visit_reel(uuid, text)', 'execute') then
    raise exception 'the creator submit grants moved';
  end if;
end $$;
