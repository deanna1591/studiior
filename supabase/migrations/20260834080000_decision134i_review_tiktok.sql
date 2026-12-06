-- re-issues: creator_invite(uuid[], boolean), creator_link_ok(text), creator_submit_post(uuid, text, text, text), creator_submit_visit_reel(uuid, text)
-- Decision 134 (i): a review note never blocks an invite, and TikTok counts.
--   * creator_invite: byte-faithful from 20260834060000 (migration 394) with the
--     one "needs review" refusal removed; every other refusal unchanged.
--   * creator_link_ok: byte-faithful from 20260833980000 with the rule widened to
--     a tiktok.com video link or share link.
--   * creator_submit_post (20260833980000) and creator_submit_visit_reel
--     (20260834000000): byte-faithful with the refusal sentence only.
-- create or replace keeps each function's ACL; the assert below checks it.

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
end $function$
;

CREATE OR REPLACE FUNCTION public.creator_link_ok(p_url text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  -- Decision 134 (b): an instagram.com reel (/reel/, /reels/) or post (/p/) link.
  -- Decision 134 (i): or a tiktok.com video link (tiktok.com/@user/video/{id},
  -- with or without www or m) or a share link (vt.tiktok.com/{code},
  -- tiktok.com/t/{code}). The same rule as lib/creator-status.mjs.
  select coalesce(btrim(p_url) ~* ('^(https?://)?('
    || '(www\.)?instagram\.com/(reels?|p)/[A-Za-z0-9_-]+'
    || '|((www|m)\.)?tiktok\.com/@[A-Za-z0-9_.]+/video/[0-9]+'
    || '|vt\.tiktok\.com/[A-Za-z0-9]+'
    || '|((www|m)\.)?tiktok\.com/t/[A-Za-z0-9]+'
    || ')/?([?#].*)?$'), false);
$function$
;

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
  if (v_reel is not null and not creator_link_ok(v_reel)) or (v_post is not null and not creator_link_ok(v_post)) then
    raise exception 'That doesn''t look like an Instagram or TikTok link.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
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
end $function$
;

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
    raise exception 'That doesn''t look like an Instagram or TikTok link.' using errcode = 'PT400', detail = 'creator_bad_link';
  end if;
  if v_url !~* '^https?://' then v_url := 'https://' || v_url; end if;
  update creator_visit_reels
     set reel_url = v_url, submitted_at = coalesce(submitted_at, now()), updated_at = now()
   where id = v.id;
  return creator_progress_run(a.id, now());
end $function$
;

-- Grants unchanged by create or replace; asserted, with the anon count.
do $$
declare n int;
begin
  if has_function_privilege('anon', 'creator_link_ok(text)'::regprocedure, 'execute')
     or has_function_privilege('authenticated', 'creator_link_ok(text)'::regprocedure, 'execute') then
    raise exception 'creator_link_ok must stay closed to client roles';
  end if;
  if has_function_privilege('anon', 'creator_invite(uuid[],boolean)'::regprocedure, 'execute')
     or has_function_privilege('anon', 'creator_submit_post(uuid,text,text,text)'::regprocedure, 'execute')
     or has_function_privilege('anon', 'creator_submit_visit_reel(uuid,text)'::regprocedure, 'execute') then
    raise exception 'a creator function became anon-callable';
  end if;
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected exactly sixteen', n; end if;
end $$;
