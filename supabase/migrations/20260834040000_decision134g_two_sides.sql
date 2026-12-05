-- creates: creator_is_coach_email_run(uuid, text), member_creator_open_run(uuid), member_bootstrap(text)
-- re-issues: member_has_had_free(uuid, uuid), free_first_eligibility_run(uuid, uuid, uuid), creator_applicant_add(uuid, jsonb), creator_invite(uuid[], boolean), template_sample_context(uuid, text, text)
-- =============================================================================
-- Migration 392, Step 36: Decision 134 (g), two sides, one account: Member and
-- Creator.
--   - creator_is_coach_email_run: the email belongs to an active coach here
--     (the staff row's email, or its login's email).
--   - member_creator_open_run: an open creator item (a session to book with a
--     round open, a booking ahead, the post or insights due, a winner's Reel
--     due). Read by member_bootstrap for the cold start.
--   - member_bootstrap (drop and recreate: creator_open at the end; the rest
--     byte-faithful from the live definition, migration 20260834030000).
--   - member_has_had_free: a creator session booked, attended or missed is the
--     person's free class (Decision 98 sees it through same_person_match).
--   - free_first_eligibility_run: a creator plan is not "has a membership" in
--     the guest-pass branch.
--   - creator_applicant_add (PT409) and creator_invite (skip) refuse a coach.
--   - creator_invite: a member who already signs in is invited into that
--     account: audit creator.attached_existing_account, {account_line} and a
--     /login?next=/creator link. Everyone else as before.
--   - creator_invitation: the default and Reform's override use {account_line};
--     template_sample_context gains account_line so "Send me a test" fills it.
-- Re-issued byte-faithfully from the live definitions (newest: 20260833960000
-- creator_invite, 20260834020000 creator_applicant_add, 20260833670000
-- member_has_had_free and free_first_eligibility_run, 20260834020000
-- template_sample_context), only the marked lines added.
-- anon stays exactly sixteen.
-- =============================================================================

-- ---------------------------------------------------------------- creator_is_coach_email_run
CREATE OR REPLACE FUNCTION public.creator_is_coach_email_run(p_studio_id uuid, p_email text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Decision 134 (g): an active coach of this studio, matched on the staff
  -- row's email or the email of its login.
  select exists (
    select 1 from instructors i
      join studio_staff ss on ss.id = i.staff_id
      left join auth.users u on u.id = ss.user_id
     where i.studio_id = p_studio_id
       and coalesce(i.status, 'active') = 'active'
       and ss.removed_at is null
       and nullif(btrim(coalesce(p_email, '')), '') is not null
       and (lower(ss.email) = lower(btrim(p_email))
            or coalesce(lower(u.email) = lower(btrim(p_email)), false)));
$function$;

-- ---------------------------------------------------------------- member_creator_open_run
CREATE OR REPLACE FUNCTION public.member_creator_open_run(p_member_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Decision 134 (g): something on the creator side waits for this person.
  -- Only for a creator side (has_creator: invited, campaign open or paused,
  -- not withdrawn). A session to book needs an open campaign and a future
  -- creator session this month or next whose round is not full.
  select coalesce(bool_or(
           x.st in ('booked', 'attended', 'post_due', 'overdue_post', 'posted', 'insights_due',
                    'overdue_insights', 'winner_reel_due', 'winner_overdue')
           or (x.st in ('invited', 'signed_in') and x.campaign_status = 'open' and exists (
                 select 1 from class_occurrences o
                   join studios s on s.id = o.studio_id
                  where o.creator_campaign_id = x.campaign_id and o.status = 'scheduled'
                    and o.starts_at > now() and o.booked_count < o.capacity
                    and date_trunc('month', o.starts_at at time zone s.timezone)::date
                        between date_trunc('month', studio_today(o.studio_id)::timestamp)::date
                            and (date_trunc('month', studio_today(o.studio_id)::timestamp) + interval '1 month')::date
                    and creator_round_taken_run(x.campaign_id, date_trunc('month', o.starts_at at time zone s.timezone)::date)
                        < coalesce((select r.cap from creator_rounds r
                                     where r.campaign_id = x.campaign_id
                                       and r.month = date_trunc('month', o.starts_at at time zone s.timezone)::date),
                                   x.monthly_cap, 24)))), false)
    from (select creator_progress_run(a.id, now()) ->> 'status' as st,
                 c.id as campaign_id, c.status as campaign_status, c.monthly_cap
            from creator_applicants a
            join creator_campaigns c on c.id = a.campaign_id
           where a.member_id = p_member_id and a.invited_at is not null
             and c.status in ('open', 'paused') and coalesce(a.decision, '') <> 'withdrawn') x;
$function$;

-- ---------------------------------------------------------------- member_bootstrap (drop and recreate)
drop function if exists public.member_bootstrap(text);
CREATE OR REPLACE FUNCTION public.member_bootstrap(p_slug text)
 RETURNS TABLE(member_id uuid, studio_id uuid, first_name text, last_name text, preferred_name text, avatar_path text, status member_status, current_streak integer, lifetime_visits integer, studio_name text, studio_timezone text, logo_url text, theme_preset theme_preset, accent_color text, checkin_opens_minutes_before integer, checkin_closes_minutes_after integer, cancellation_cutoff_minutes integer, booking_cutoff_minutes integer, waitlist_enabled boolean, billing_status platform_status, billing_locked boolean, open_offers integer, guest_passes_enabled boolean, has_payment_provider boolean, booking_window_days integer, how_to_buy text, studio_contact_email text, xendit_enabled boolean, time_format text, trial_used boolean, messages_enabled boolean, has_unread_studio_message boolean, desk_pay_available boolean, payee_notice_name text, has_phone boolean, country text, free_first_reservation_fee_cents integer, currency text, fee_waived boolean, reservation_credit_cents integer, free_first_core_only boolean, guarantees_enabled boolean, can_invite_guest boolean, gift_credit_cents integer, private_sessions_enabled boolean, gift_enabled boolean, private_pack_credits integer, private_lead_time_hours integer, creator_shell text, has_creator boolean, creator_open boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select
    m.id, m.studio_id, m.first_name, m.last_name, m.preferred_name, m.avatar_url,
    m.status, coalesce(m.current_streak, 0), coalesce(m.lifetime_visits, 0),
    s.name, s.timezone, s.logo_url, s.theme_preset, s.accent_color,
    coalesce(st.checkin_opens_minutes_before, 60),
    coalesce(st.checkin_closes_minutes_after, 30),
    coalesce(st.cancellation_cutoff_minutes, 720),
    coalesce(st.booking_cutoff_minutes, 0),
    coalesce(st.waitlist_enabled, true),
    ps.status,
    coalesce(ps.status = 'locked', false),
    (select count(*)::int from waitlist_offers wo
       join bookings b on b.id = wo.booking_id
      where b.member_id = m.id
        and wo.responded_at is null
        and wo.expires_at > now()),
    coalesce(st.guest_passes_enabled, false),
    (s.stripe_account_id is not null),
    member_booking_window_days(m.id),
    st.how_to_buy,
    s.contact_email,
    exists (select 1 from studio_payment_providers spp
             where spp.studio_id = m.studio_id and spp.provider = 'xendit'),
    coalesce(st.time_format, '24h'),
    exists (select 1 from memberships ms
              join membership_plans mp on mp.id = ms.plan_id
             where ms.member_id = m.id and mp.type = 'trial'),
    coalesce(st.messages_enabled, false),
    coalesce(st.messages_enabled, false) and exists (
      select 1 from message_threads mt
        join thread_messages msg on msg.thread_id = mt.id
       where mt.member_id = m.id and msg.sender_kind = 'staff'
         and msg.created_at > coalesce(mt.last_member_read_at, 'epoch'::timestamptz)),
    not (
      coalesce(st.desk_pay_mode, 'earned') = 'staff_only'
      or (coalesce(st.desk_pay_mode, 'earned') = 'earned' and m.desk_pay_blocked_at is not null)
      or (coalesce(st.desk_pay_mode, 'earned') = 'first_visit_only'
          and exists (select 1 from bookings bdp
                       where bdp.member_id = m.id and bdp.studio_id = m.studio_id
                         and bdp.payment_source = 'drop_in' and bdp.status <> 'cancelled'))
    ),
    st.payee_notice_name,
    (nullif(btrim(coalesce(m.phone, '')), '') is not null),
    s.country,
    coalesce(st.free_first_reservation_fee_cents, 0),
    s.currency,
    (m.reservation_fee_waived_at is not null),
    coalesce((select sum(mc.amount_cents - mc.used_cents)::int from member_credits mc
               where mc.studio_id = m.studio_id and mc.member_id = m.id and mc.voided_at is null), 0),
    coalesce(st.free_first_core_only, false),
    -- Decision 22 amendment: the member Book and class readers tint a core
    -- class only when the studio runs guarantees.
    coalesce(st.guarantees_enabled, false),
    -- Decision 26(c): the member may invite a guest when the studio does not
    -- gate invites, or when they hold a usable plan.
    ((not coalesce(st.guest_invites_members_only, false))
      or exists (select 1 from memberships ms2
                  where ms2.member_id = m.id and ms2.status in ('active', 'trialing')
                    and (ms2.credits_remaining is null or ms2.credits_remaining > 0))),
    -- Decision 110(a): the Account Credits card names gift credit apart from the
    -- reservation and refund credit (reservation_credit_cents stays the TOTAL the
    -- checkout applies).
    coalesce((select sum(mc.amount_cents - mc.used_cents)::int from member_credits mc
               where mc.studio_id = m.studio_id and mc.member_id = m.id and mc.voided_at is null
                 and mc.reason = 'gift_credit'), 0),
    -- Decision 116: the Book tab offers Private sessions when the studio does.
    coalesce(st.private_sessions_enabled, false)
      and exists (select 1 from private_session_types pst where pst.studio_id = m.studio_id and pst.active),
    coalesce(st.gift_enabled, false),
    coalesce((select sum(ms3.credits_remaining)::int from memberships ms3
               join membership_plans mp3 on mp3.id = ms3.plan_id
              where ms3.member_id = m.id and mp3.private_pack
                and ms3.status in ('active', 'trialing') and coalesce(ms3.credits_remaining, 0) > 0
                and (ms3.expires_on is null or ms3.expires_on >= (now() at time zone s.timezone)::date)), 0),
    coalesce(st.private_lead_time_hours, 24),
    -- Decision 134 (f): which shell the member app draws (member, creator or
    -- prize), and whether a member-shell account also has a Creator Collab page.
    member_creator_shell_run(m.id),
    exists (select 1 from creator_applicants ca
              join creator_campaigns cc on cc.id = ca.campaign_id
             where ca.member_id = m.id and ca.invited_at is not null
               and cc.status in ('open', 'paused') and coalesce(ca.decision, '') <> 'withdrawn'),
    -- Decision 134 (g): an open creator item, so a cold start opens the creator side.
    coalesce(member_creator_open_run(m.id), false)
  from members m
  join studios s on s.id = m.studio_id
  left join studio_settings st on st.studio_id = m.studio_id
  left join platform_subscriptions ps on ps.studio_id = m.studio_id
  where m.user_id = auth.uid()
    and s.slug = p_slug
  limit 1
$function$;

CREATE OR REPLACE FUNCTION public.member_has_had_free(p_studio_id uuid, p_member_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- "Had a free class" is a comp seat the member actually holds or used: a free
  -- first class is a comp booking (book_first_free writes both the comp booking
  -- AND the host-null pass), so the comp booking in a used state IS the test. A
  -- TIMELY-cancelled comp ('cancelled') is not counted — the gate restores it —
  -- so a lingering host-null pass must NOT be read as "had free" on its own.
  -- Decision 36 (a): a late-cancelled comp seat the studio returned is not counted.
  select exists (
    select 1 from bookings b
     where b.member_id = p_member_id and b.studio_id = p_studio_id
       and b.payment_source = 'comp'
       and b.status in ('booked','attended','no_show','late_cancelled')
       and not (b.status = 'late_cancelled'
                and exists (select 1 from credit_ledger cl where cl.booking_id = b.id
                             and cl.reason = 'cancellation_refund')))
  -- Decision 134 (g): a creator session booked, attended or missed is the
  -- person's free class. Cancelled, or a session that did not run, is not.
  or exists (
    select 1 from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.studio_id = p_studio_id
       and o.creator_campaign_id is not null
       and b.status in ('booked','attended','no_show'));
$function$;

CREATE OR REPLACE FUNCTION public.free_first_eligibility_run(p_studio_id uuid, p_member_id uuid, p_exclude_booking uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_member members%rowtype;
  v_has_hostnull  boolean;
  v_noshow        int;
  v_late_cancel   int;
  v_comp_attended int;
  v_comp_live     int;
  v_other_qual    int;
  v_has_membership boolean;
  -- Decision 30(d, continued): a studio-independent cut-over. Late cancels on or
  -- after this use the free class; earlier ones are not reassessed.
  v_cutover constant timestamptz := '2026-11-09 00:00:00+00';
begin
  select * into v_member from members where id = p_member_id;
  if not found or v_member.studio_id <> p_studio_id then
    raise exception 'no such member here' using errcode = 'PT404';
  end if;

  if not coalesce((select free_first_class_enabled from studio_settings
                    where studio_id = p_studio_id), false) then
    return jsonb_build_object('ok', false, 'reason', 'not_enabled');
  end if;

  if exists (select 1 from members
              where studio_id = p_studio_id and id <> p_member_id
                and normalize_email_key(email) = normalize_email_key(v_member.email)) then
    return jsonb_build_object('ok', false, 'reason', 'already_member');
  end if;

  -- Decision 98: one free class per person. If a same-person twin (normalised
  -- name OR phone) of this member has already had a free class, this one is a
  -- duplicate. 'Make this their free class' overrides it (convert_booking_to_free_first).
  if exists (select 1 from same_person_match(p_studio_id, p_member_id) sp
              where member_has_had_free(p_studio_id, sp)) then
    return jsonb_build_object('ok', false, 'reason', 'duplicate');
  end if;

  if exists (select 1 from guest_passes
              where studio_id = p_studio_id and host_member_id is not null
                and normalize_email_key(guest_email) = normalize_email_key(v_member.email)) then
    return jsonb_build_object('ok', false, 'reason', 'already_had_free');
  end if;

  v_has_hostnull := exists (select 1 from guest_passes
              where studio_id = p_studio_id and host_member_id is null
                and normalize_email_key(guest_email) = normalize_email_key(v_member.email));

  if v_has_hostnull then
    select
      count(*) filter (where b.payment_source = 'comp' and b.status = 'no_show'),
      count(*) filter (where b.payment_source = 'comp' and b.status = 'late_cancelled'
                         and b.cancelled_at >= v_cutover
                         -- Decision 36 (a): staff returned it.
                         and not exists (select 1 from credit_ledger cl where cl.booking_id = b.id
                                          and cl.reason = 'cancellation_refund')),
      count(*) filter (where b.payment_source = 'comp' and b.status = 'attended'),
      count(*) filter (where b.payment_source = 'comp' and b.status in ('booked','waitlisted','pending_payment')),
      count(*) filter (where b.payment_source <> 'comp' and b.status in ('booked','waitlisted','attended','no_show','pending_payment'))
      into v_noshow, v_late_cancel, v_comp_attended, v_comp_live, v_other_qual
      from bookings b
     where b.member_id = p_member_id and b.studio_id = p_studio_id
       and (p_exclude_booking is null or b.id <> p_exclude_booking);
    -- Decision 134 (g): a creator plan (the tryout, a prize) is not a membership here.
    v_has_membership := exists (select 1 from memberships ms
                                  join membership_plans mp on mp.id = ms.plan_id
                                 where ms.member_id = p_member_id
                                   and mp.restrictions ->> 'creator_campaign_id' is null);

    if v_comp_attended > 0 or v_has_membership or v_comp_live > 0 or v_other_qual > 0 then
      return jsonb_build_object('ok', false, 'reason', 'already_had_free');
    elsif v_noshow >= 1 then
      -- Decision 30 (d): one no-show uses the free class.
      return jsonb_build_object('ok', false, 'reason', 'missed');
    elsif v_late_cancel >= 1 then
      -- Decision 30 (d, continued): a late cancel on/after the cut-over uses it.
      return jsonb_build_object('ok', false, 'reason', 'late_cancel');
    else
      return jsonb_build_object('ok', true);
    end if;
  end if;

  if exists (select 1 from bookings
              where member_id = p_member_id and studio_id = p_studio_id
                and status in ('booked','waitlisted','attended','no_show','pending_payment')
                and (p_exclude_booking is null or id <> p_exclude_booking)) then
    return jsonb_build_object('ok', false, 'reason', 'not_first');
  end if;

  return jsonb_build_object('ok', true);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_applicant_add(p_campaign_id uuid, p_fields jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  -- Decision 134 (g): coaches cannot be creators on their coach account.
  if coalesce(creator_is_coach_email_run(c.studio_id, v_email), false) then
    raise exception 'Coaches cannot join the creator programme on their coach account.' using errcode = 'PT409';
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
end $function$;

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
    if v_reason is null and a.needs_review then v_reason := 'needs review'; end if;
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
      v_line := 'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.';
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
end $function$;

-- ---------------------------------------------------------------- template_sample_context (re-issued)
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
    'account_line', 'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.',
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

-- ---------------------------------------------------------------- creator_invitation template
-- Decision 134 (g): the sign-in paragraph becomes {account_line}, which
-- creator_invite fills for a new person (the sign-in link paragraph, as before)
-- or for an existing account (sign in, then Creator Collab).
update notification_templates
   set text_body = replace(text_body,
         'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.',
         '{account_line}'),
       html_body = replace(html_body,
         '<p>Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.</p>',
         '<p>{account_line}</p>'),
       note = 'Decision 134, 134 (g). Sent when staff invite an applicant to Creator Collab, and again on re-send. {account_line} is the sign-in paragraph for a new person, or the existing-account line.'
 where key = 'creator_invitation';

-- Reform's own wording stays as it is; only the sign-in paragraph changes.
update notification_templates_overrides o
   set body = replace(o.body,
         'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.',
         '{account_line}'),
       body_text = replace(o.body_text,
         'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.',
         '{account_line}'),
       body_html = replace(replace(o.body_html,
         '<p>Open your creator page to choose your session. Tap &quot;Send my sign-in link&quot; and we will email you a link that signs you in, no password needed.</p>',
         '<p>{account_line}</p>'),
         '<p>Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed.</p>',
         '<p>{account_line}</p>'),
       updated_at = now()
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective' and o.key = 'creator_invitation';

-- ---------------------------------------------------------------- grants
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as f from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('creator_is_coach_email_run', 'member_creator_open_run', 'member_bootstrap',
                                'member_has_had_free', 'free_first_eligibility_run',
                                'creator_applicant_add', 'creator_invite', 'template_sample_context') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.f);
    execute format('grant execute on function %s to service_role', r.f);
    n := n + 1;
  end loop;
  if n <> 8 then raise exception 'expected 8 functions to revoke, matched %', n; end if;
end $$;
grant execute on function member_bootstrap(text) to authenticated;
grant execute on function creator_applicant_add(uuid, jsonb) to authenticated;
grant execute on function creator_invite(uuid[], boolean) to authenticated;

-- ---------------------------------------------------------------- asserts
do $$
declare v_anon int;
begin
  select count(*) into v_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected exactly sixteen', v_anon; end if;
  if has_function_privilege('authenticated', 'creator_is_coach_email_run(uuid,text)', 'execute')
     or has_function_privilege('authenticated', 'member_creator_open_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'member_has_had_free(uuid,uuid)', 'execute')
     or has_function_privilege('authenticated', 'free_first_eligibility_run(uuid,uuid,uuid)', 'execute') then
    raise exception 'an internal function is callable by authenticated';
  end if;
  if not has_function_privilege('authenticated', 'member_bootstrap(text)', 'execute')
     or not has_function_privilege('authenticated', 'creator_applicant_add(uuid,jsonb)', 'execute')
     or not has_function_privilege('authenticated', 'creator_invite(uuid[],boolean)', 'execute') then
    raise exception 'a client function lost its grant';
  end if;
  if exists (select 1 from notification_templates where key = 'creator_invitation'
              and (text_body not like '%{account_line}%' or html_body not like '%{account_line}%')) then
    raise exception 'creator_invitation default lacks {account_line}';
  end if;
  if exists (select 1 from notification_templates_overrides o join studios s on s.id = o.studio_id
              where s.slug = 'reformcollective' and o.key = 'creator_invitation'
                and (coalesce(o.body, '') not like '%{account_line}%'
                     or coalesce(o.body_html, '{account_line}') not like '%{account_line}%'
                     or coalesce(o.body_text, '{account_line}') not like '%{account_line}%')) then
    raise exception 'Reform creator_invitation override lacks {account_line}';
  end if;
end $$;
