-- creates: marketing_apply_signup_run(uuid,uuid,text), member_answer_marketing(uuid,boolean,text), member_ask_marketing_run(uuid), member_bootstrap(text)
-- re-issues: claim_member_by_email(uuid), claim_member_account(text,text,text), member_set_marketing(boolean), unsubscribe_marketing(uuid), campaign_audience_for(uuid,uuid,timestamptz), guard_member_self_update(), merge_members(uuid,uuid)
-- =============================================================================
-- Step 57, Decision 114 (a): marketing consent is asked on every sign-up path.
--  (1)(9) the box on the first sign-up screen travels in the login's metadata
--         (marketing_opt_in, with marketing_studio, the studio it was given at)
--         and is applied when a member row is created or linked, only where no
--         answer and no unsubscribe is on record
--  (2)    members.marketing_answered_at, set by every answer
--  (3)    member_bootstrap.ask_marketing and member_answer_marketing (own row)
--  (4)    no member is switched on here: the backfill writes answered_at only
--  (7)    the finish screen answers through member_answer_marketing, so a staff
--         login can change its own member row and no other
--  (8)    switched on by the 17 Nov backfill and off again now = answered
--  (10)   campaign_audience_for leaves out test accounts
-- member_bootstrap gains a column, so it is dropped and created and its grants
-- are re-applied by OID below. Every re-issue is its newest definition plus the
-- lines marked "Decision 114 (a)". No anon function is added: sixteen.
-- =============================================================================

alter table members add column if not exists marketing_answered_at timestamptz;
comment on column members.marketing_answered_at is
  'Decision 114 (a): when the member last answered the news and offers question (sign-up box, Account, the Home question, the unsubscribe link). Null = never answered.';

-- -----------------------------------------------------------------------------
-- The backfill: answered_at only, opt_in untouched. Demo rows are left alone
-- (an update would promote them, migration 073).
-- -----------------------------------------------------------------------------
do $$
declare v_before bigint; v_after bigint;
begin
  select count(*) into v_before from members where marketing_opt_in;

  update members m
     set marketing_answered_at = x.at
    from (
      select m2.id,
             case
               -- (2) an unsubscribe, or an audit of a choice
               when m2.marketing_unsubscribed_at is not null or c.at is not null
                 then greatest(m2.marketing_unsubscribed_at, c.at)
               -- (8) switched on by the backfill and off again now
               when b.at is not null and not m2.marketing_opt_in
                 then greatest(m2.updated_at, b.at)
             end as at
        from members m2
        left join lateral (select max(a.created_at) as at from audit_logs a
                            where a.entity_id = m2.id and a.action = 'member.marketing_unsubscribed') c on true
        left join lateral (select max(a.created_at) as at from audit_logs a
                            where a.entity_id = m2.id and a.action = 'member.marketing_backfilled') b on true
       where not coalesce(m2.is_demo, false)
    ) x
   where m.id = x.id and x.at is not null and m.marketing_answered_at is null;

  select count(*) into v_after from members where marketing_opt_in;
  if v_after is distinct from v_before then
    raise exception 'Decision 114 (a) (4): the backfill changed a consent (% before, % after)', v_before, v_after;
  end if;
end $$;

-- -----------------------------------------------------------------------------
-- (1)(9) Apply the answer given on the first sign-up screen. Internal. Nothing
-- happens without an answer, at a studio other than the one it was given at, or
-- over an unsubscribe or an earlier answer.
-- -----------------------------------------------------------------------------
create or replace function marketing_apply_signup_run(p_member_id uuid, p_user_id uuid, p_source text)
returns void language plpgsql security definer set search_path = public as $$
declare v_on boolean; m members%rowtype;
begin
  select * into m from members where id = p_member_id for update;
  if not found or m.marketing_answered_at is not null or m.marketing_unsubscribed_at is not null then
    return;
  end if;

  select case lower(u.raw_user_meta_data ->> 'marketing_opt_in') when 'true' then true when 'false' then false end
    into v_on
    from auth.users u join studios s on s.id = m.studio_id
   where u.id = p_user_id
     and u.raw_user_meta_data ->> 'marketing_studio' = s.slug;
  if v_on is null then return; end if;

  perform set_config('studiior.marketing_consent', '1', true);
  update members set marketing_opt_in = v_on, marketing_answered_at = now(), updated_at = now()
   where id = m.id;
  perform set_config('studiior.marketing_consent', '', true);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (m.studio_id, p_user_id, 'member.marketing_set', 'members', m.id,
          jsonb_build_object('marketing_opt_in', m.marketing_opt_in),
          jsonb_build_object('marketing_opt_in', v_on, 'source', p_source));
end $$;

-- -----------------------------------------------------------------------------
-- (3)(7) The member's own answer, on their own row at this studio and no other,
-- whatever staff role the login also holds. Returns whether it was recorded.
--   question  the Home sheet. Never over an unsubscribe.
--   finish    the finish screen's box. A no is always taken; a yes (the box is
--             ticked by default) never over an unsubscribe or an earlier answer,
--             except the one given on the first screen of this same sign-up.
--   profile   the box on Account, Your details: the same as the Emails switch.
-- -----------------------------------------------------------------------------
create or replace function member_answer_marketing(p_studio_id uuid, p_on boolean, p_source text default 'question')
returns boolean language plpgsql security definer set search_path = public as $$
declare m members%rowtype;
begin
  if auth.uid() is null then
    raise exception 'sign in first' using errcode = 'PT403';
  end if;
  if p_on is null or p_source is null or p_source not in ('question', 'finish', 'profile') then
    raise exception 'an answer is yes or no' using errcode = 'PT422';
  end if;
  select * into m from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null
   for update;
  if not found then
    raise exception 'no member account at this studio' using errcode = 'PT404';
  end if;

  if p_on and p_source in ('question', 'finish') and m.marketing_unsubscribed_at is not null then
    return false;
  end if;
  if p_on and p_source = 'finish' and m.marketing_answered_at is not null
     and not exists (select 1 from audit_logs a
                      where a.entity_id = m.id and a.action = 'member.marketing_set'
                        and a.created_at = m.marketing_answered_at
                        and a.after ->> 'source' in ('signup', 'signup_link')) then
    return false;
  end if;

  perform set_config('studiior.marketing_consent', '1', true);
  update members
     set marketing_opt_in = p_on,
         marketing_unsubscribed_at = case when p_on then null else marketing_unsubscribed_at end,
         marketing_answered_at = now(), updated_at = now()
   where id = m.id;
  perform set_config('studiior.marketing_consent', '', true);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (m.studio_id, auth.uid(), 'member.marketing_set', 'members', m.id,
          jsonb_build_object('marketing_opt_in', m.marketing_opt_in),
          jsonb_build_object('marketing_opt_in', p_on, 'source', p_source));
  return true;
end $$;

-- -----------------------------------------------------------------------------
-- (3)(8) Who is asked. Internal (member_bootstrap).
-- -----------------------------------------------------------------------------
create or replace function member_ask_marketing_run(p_member_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select case
      when m.marketing_answered_at is not null or m.marketing_unsubscribed_at is not null
        or coalesce(m.marketing_opt_in, false) or coalesce(m.is_test_account, false)
        or m.deleted_at is not null or m.user_id is null then false
      when exists (select 1 from instructors i join studio_staff ss on ss.id = i.staff_id
                    where ss.user_id = m.user_id and ss.status = 'active' and i.studio_id = m.studio_id) then false
      else not coalesce(member_is_creator_only(m.id), false)
    end
    from members m where m.id = p_member_id), false);
$$;

CREATE OR REPLACE FUNCTION public.claim_member_by_email(p_studio_id uuid)
 RETURNS member_claim
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  u_email     text;
  u_confirmed timestamptz;
  u_fullname  text;
  m           members%rowtype;
  s           studios%rowtype;
  v_new       uuid;
  v_fn        text;
begin
  if auth.uid() is null then
    return (null, null, null, null, 'not_signed_in')::member_claim;
  end if;

  select email, email_confirmed_at, coalesce(raw_user_meta_data ->> 'full_name', '')
    into u_email, u_confirmed, u_fullname
    from auth.users where id = auth.uid();
  if u_email is null then
    return (null, null, null, null, 'not_signed_in')::member_claim;
  end if;

  if u_confirmed is null then
    return (null, null, null, null, 'email_not_verified')::member_claim;
  end if;

  select * into s from studios where id = p_studio_id and status = 'active';
  if not found then
    return (null, null, null, null, 'no_such_studio')::member_claim;
  end if;

  insert into profiles (id, email, full_name)
  values (auth.uid(), u_email, u_fullname)
  on conflict (id) do nothing;

  select * into m from members
   where studio_id = p_studio_id and user_id = auth.uid();
  if found then
    return (auth.uid(), m.id, s.slug, u_email, null)::member_claim;
  end if;

  select * into m from members
   where studio_id = p_studio_id and lower(email) = lower(u_email);

  if found then
    if m.user_id is not null then
      return (null, null, null, null, 'already_claimed')::member_claim;
    end if;
    update members set user_id = auth.uid() where id = m.id;
    -- Decision 114 (a) (9): the sign-up answer, only where none was given before.
    perform marketing_apply_signup_run(m.id, auth.uid(), 'signup_link');
    return (auth.uid(), m.id, s.slug, u_email, null)::member_claim;
  end if;

  -- No match: a genuinely new person. Decision 102 — one name given is the
  -- first name and the last name is left empty, never copied.
  v_fn := btrim((select coalesce(full_name, '') from profiles where id = auth.uid()));
  insert into members (studio_id, user_id, first_name, last_name, email,
                       status, joined_on, source)
  values (p_studio_id, auth.uid(),
          coalesce(nullif(split_part(v_fn, ' ', 1), ''), 'New'),
          name_last_part(v_fn),
          u_email, 'lead', current_date, 'self_signup')
  returning id into v_new;
  -- Decision 114 (a) (1): the box on the first sign-up screen.
  perform marketing_apply_signup_run(v_new, auth.uid(), 'signup');

  return (auth.uid(), v_new, s.slug, u_email, null)::member_claim;
end $function$;

CREATE OR REPLACE FUNCTION public.claim_member_account(p_token text, p_password text, p_full_name text DEFAULT NULL::text)
 RETURNS member_claim
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  inv    member_invites%rowtype;
  m      members%rowtype;
  s      studios%rowtype;
  v_user uuid := gen_random_uuid();
begin
  select * into inv from member_invites
   where token_hash = encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if not found then
    return (null, null, null, null, 'invalid_token')::member_claim;
  end if;
  if inv.accepted_at is not null then
    return (null, null, null, null, 'token_used')::member_claim;
  end if;
  if inv.expires_at <= now() then
    return (null, null, null, null, 'token_expired')::member_claim;
  end if;
  if length(coalesce(p_password, '')) < 8 then
    return (null, null, null, null, 'password_too_short')::member_claim;
  end if;

  select * into m from members where id = inv.member_id;
  select * into s from studios  where id = inv.studio_id;

  if m.user_id is not null then
    return (null, null, null, null, 'already_claimed')::member_claim;
  end if;

  -- One email is one account, project-wide: auth.users carries a global unique
  -- index on it. If this person already has a login — because they are a
  -- member of another studio — the invite links the existing account to this
  -- member row rather than trying to mint a second one that Postgres would
  -- refuse anyway.
  select id into v_user from auth.users where lower(email) = lower(inv.email);

  if v_user is null then
    v_user := gen_random_uuid();
    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
      created_at, updated_at,
      confirmation_token, recovery_token, email_change, email_change_token_new,
      email_change_token_current, phone_change, phone_change_token,
      reauthentication_token
    ) values (
      v_user, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
      inv.email, crypt(p_password, gen_salt('bf')), now(),
      now(), now(), '', '', '', '', '', '', '', ''
    );
    insert into profiles (id, email, full_name)
    values (v_user, inv.email,
            coalesce(nullif(btrim(p_full_name), ''), m.first_name || ' ' || m.last_name));
  else
    insert into profiles (id, email, full_name)
    values (v_user, inv.email, m.first_name || ' ' || m.last_name)
    on conflict (id) do nothing;
  end if;

  update members set user_id = v_user where id = m.id;
  -- Decision 114 (a) (9): the sign-up answer, only where none was given before.
  perform marketing_apply_signup_run(m.id, v_user, 'claim');
  update member_invites set accepted_at = now(), accepted_by = v_user where id = inv.id;

  -- Decision 98 (a new hook): the claim re-checks for a duplicate free class
  -- (a twin may have taken theirs since this member booked).
  perform recheck_free_first_duplicate(inv.member_id);

  return (v_user, m.id, s.slug, inv.email, null)::member_claim;
end $function$;

CREATE OR REPLACE FUNCTION public.member_set_marketing(p_on boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_was jsonb;
begin
  if auth.uid() is null then
    raise exception 'sign in first' using errcode = 'PT403';
  end if;
  -- Decision 114 (a): what each row said before, for the audit.
  select coalesce(jsonb_object_agg(id, marketing_opt_in), '{}'::jsonb) into v_was
    from members where user_id = auth.uid();
  perform set_config('studiior.marketing_consent', '1', true);
  if coalesce(p_on, false) then
    update members
       set marketing_opt_in = true, marketing_unsubscribed_at = null,
           marketing_answered_at = now(), updated_at = now()
     where user_id = auth.uid();
  else
    update members set marketing_opt_in = false, marketing_answered_at = now(), updated_at = now() where user_id = auth.uid();
  end if;
  perform set_config('studiior.marketing_consent', '', true);
  -- Decision 114 (a): the answer is on the record, with where it was given.
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  select studio_id, auth.uid(), 'member.marketing_set', 'members', id,
         jsonb_build_object('marketing_opt_in', v_was -> id::text),
         jsonb_build_object('marketing_opt_in', marketing_opt_in, 'source', 'account')
    from members where user_id = auth.uid();
end $function$;

CREATE OR REPLACE FUNCTION public.unsubscribe_marketing(p_token uuid)
 RETURNS TABLE(studio_name text, already boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m members%rowtype; v_studio text; v_already boolean;
begin
  select * into m from members where marketing_token = p_token;
  if not found then
    raise exception 'This link isn''t valid.' using errcode = 'PT404';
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

CREATE OR REPLACE FUNCTION public.campaign_audience_for(p_studio_id uuid, p_member_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m members%rowtype; a campaign_audiences%rowtype;
begin
  select * into m from members where id = p_member_id and studio_id = p_studio_id and deleted_at is null;
  if not found then return null; end if;
  -- Always excluded: no marketing consent, do-not-chase, bounced, or any studio
  -- email in the last 3 days.
  if not (coalesce(m.marketing_opt_in, false) and m.marketing_unsubscribed_at is null) then return null; end if;
  if coalesce(m.do_not_chase, false) then return null; end if;
  -- Decision 114 (a) (10): never a test account, so the count matches who is emailed.
  if coalesce(m.is_test_account, false) then return null; end if;
  -- Decision 134 (b): never a creator-only member.
  if coalesce(member_is_creator_only(m.id), false) then return null; end if;
  if exists (select 1 from notifications n where n.member_id = m.id and n.bounced_at is not null) then return null; end if;
  if exists (select 1 from notifications n where n.member_id = m.id
               and coalesce(n.sent_at, n.created_at) > p_now - interval '3 days') then return null; end if;

  for a in select * from campaign_audiences
             where studio_id = p_studio_id and status = 'active'
             order by priority asc, created_at asc loop
    if campaign_member_matches(a.conditions, p_member_id) then
      return a.id;
    end if;
  end loop;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.guard_member_self_update()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  owned constant text[] := array[
    'preferred_name', 'phone', 'avatar_url', 'emergency_contact',
    'address', 'date_of_birth', 'marketing_opt_in', 'updated_at'
  ];
  waiver_cols constant text[] := array['waiver_signed_at', 'updated_at'];
  health_cols constant text[] := array['health_band', 'health_reason',
                                       'health_signals', 'health_computed_at', 'updated_at'];
  desk_pay_cols constant text[] := array['desk_pay_blocked_at', 'desk_pay_blocked_reason', 'updated_at'];
  -- Decision 134 (b): a creator's first real membership dates joined_on. NARROW.
  creator_join_cols constant text[] := array['joined_on', 'updated_at'];
  -- Decision 114: the member turns marketing back on under Account -> Emails.
  -- Decision 135: the Offers and news push switch rides the same narrow branch.
  marketing_cols constant text[] := array['marketing_opt_in', 'marketing_unsubscribed_at',
                                          'push_marketing_opt_out',
                                          'marketing_answered_at',  -- Decision 114 (a)
                                          'updated_at'];
  -- Decision 118: claiming a paid plan makes a lead active (Decision 15). NARROW.
  claim_cols constant text[] := array['status', 'updated_at'];
  -- Decision 69 / 97: the exact set the scrub (and a merge) sets. NARROW.
  delete_cols constant text[] := array[
    'first_name', 'last_name', 'email', 'phone', 'date_of_birth', 'avatar_url',
    'address', 'emergency_contact', 'preferred_name', 'source', 'status',
    'marketing_opt_in', 'marketing_unsubscribed_at',
    'health_band', 'health_reason', 'health_signals', 'health_computed_at',
    'deleted_at', 'merged_into', 'merged_at', 'user_id', 'updated_at'
  ];
begin
  if is_service_context() then
    return new;
  end if;
  if coalesce(current_setting('studiior.creator_joined', true), '') = '1' then
    if (to_jsonb(new) - creator_join_cols) <> (to_jsonb(old) - creator_join_cols) then
      raise exception 'a creator joining may set only joined_on'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.waiver_signing', true), '') = '1' then
    if (to_jsonb(new) - waiver_cols) <> (to_jsonb(old) - waiver_cols) then
      raise exception 'waiver signing may set only the signature timestamp'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.checkin_health', true), '') = '1' then
    if (to_jsonb(new) - health_cols) <> (to_jsonb(old) - health_cols) then
      raise exception 'the check-in health cascade may set only the health columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.account_deleting', true), '') = '1' then
    if (to_jsonb(new) - delete_cols) <> (to_jsonb(old) - delete_cols) then
      raise exception 'account deletion may set only the scrub columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.desk_pay_system', true), '') = '1' then
    if (to_jsonb(new) - desk_pay_cols) <> (to_jsonb(old) - desk_pay_cols) then
      raise exception 'the desk-pay block may set only the desk-pay columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.marketing_consent', true), '') = '1' then
    if (to_jsonb(new) - marketing_cols) <> (to_jsonb(old) - marketing_cols) then
      raise exception 'a marketing consent change may set only the marketing columns'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if coalesce(current_setting('studiior.plan_claim', true), '') = '1' then
    if (to_jsonb(new) - claim_cols) <> (to_jsonb(old) - claim_cols) then
      raise exception 'claiming a plan may set only the member status'
        using errcode = 'PT403';
    end if;
    return new;
  end if;
  if is_desk_up(new.studio_id) then
    return new;
  end if;
  if old.user_id is null then
    return new;
  end if;
  if auth.uid() is null or old.user_id is distinct from auth.uid() then
    return new;
  end if;
  if (to_jsonb(new) - owned) <> (to_jsonb(old) - owned) then
    raise exception 'a member may change their own contact details, not their membership'
      using errcode = 'PT403',
            hint = 'Editable by the member: ' || array_to_string(owned, ', ')
                   || '. Everything else is the studio''s to set.';
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.merge_members(p_keep uuid, p_remove uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  k members%rowtype; r members%rowtype; v_studio uuid;
  rec record; v_keep_thread uuid; v_remove_thread uuid;
  v_tbl text;
  v_moved jsonb;
  plain_tables constant text[] := array[
    'ai_draft_usage','bookings','check_ins','credit_ledger','group_bookings',
    'member_contacts','member_documents','member_goals','member_infractions',
    'member_notes','memberships','messages','notifications','payments',
    'peak_allowance_ledger','product_orders','promo_redemptions','timeline_events',
    'waiver_signatures','xendit_purchases'];
begin
  select * into k from members where id = p_keep for update;
  select * into r from members where id = p_remove for update;
  if k.id is null or r.id is null then
    raise exception 'no such member' using errcode = 'PT404';
  end if;
  v_studio := k.studio_id;
  if not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only owners and managers merge members' using errcode = 'PT403';
  end if;
  if p_keep = p_remove then
    raise exception 'A member cannot be merged into itself.' using errcode = 'PT409';
  end if;
  if k.studio_id <> r.studio_id then
    raise exception 'Members from different studios cannot be merged.' using errcode = 'PT409';
  end if;
  if k.deleted_at is not null or r.deleted_at is not null then
    raise exception 'A deleted member cannot be merged.' using errcode = 'PT409';
  end if;
  if member_is_staff_login(p_keep) or member_is_staff_login(p_remove) then
    raise exception 'A member with a staff or instructor login cannot be merged.' using errcode = 'PT409';
  end if;

  -- Count what moves (before the move), for the audit row.
  v_moved := jsonb_build_object(
    'bookings',  (select count(*) from bookings where member_id = p_remove),
    'payments',  (select count(*) from payments where member_id = p_remove),
    'credits',   (select count(*) from credit_ledger where member_id = p_remove),
    'check_ins', (select count(*) from check_ins where member_id = p_remove));

  -- 1. Booking collisions: the same occurrence booked live by both keeps the
  --    earlier booking and removes the later. A future class cancels through the
  --    normal path with no penalty; a past class drops the later duplicate row.
  for rec in
    select rb.id as remove_bk, kb.id as keep_bk, rb.booked_at as r_at, kb.booked_at as k_at,
           o.starts_at
      from bookings rb
      join bookings kb on kb.occurrence_id = rb.occurrence_id and kb.member_id = p_keep
      join class_occurrences o on o.id = rb.occurrence_id
     where rb.member_id = p_remove
       and rb.status in ('booked','waitlisted','attended','no_show','pending_payment')
       and kb.status in ('booked','waitlisted','attended','no_show','pending_payment')
  loop
    if rec.starts_at > now() then
      if rec.r_at <= rec.k_at then
        update bookings set free_cancel_until = now() + interval '1 hour' where id = rec.keep_bk;
        perform cancel_booking(rec.keep_bk);
      else
        update bookings set free_cancel_until = now() + interval '1 hour' where id = rec.remove_bk;
        perform cancel_booking(rec.remove_bk);
      end if;
    else
      -- Past collision: keep the earlier, delete the later duplicate.
      if rec.r_at <= rec.k_at then delete from bookings where id = rec.keep_bk;
      else delete from bookings where id = rec.remove_bk; end if;
    end if;
  end loop;

  -- 2. Message threads fold into the kept member's thread.
  select id into v_keep_thread   from message_threads where studio_id = v_studio and member_id = p_keep;
  select id into v_remove_thread from message_threads where studio_id = v_studio and member_id = p_remove;
  if v_remove_thread is not null then
    if v_keep_thread is not null then
      update thread_messages set thread_id = v_keep_thread where thread_id = v_remove_thread;
      delete from message_threads where id = v_remove_thread;
    else
      update message_threads set member_id = p_keep where id = v_remove_thread;
    end if;
  end if;

  -- 3. One-row-per-(member, x) tables: drop the removed member's colliding rows,
  --    keeping the kept member's, then move the rest.
  delete from notification_preferences rr where rr.member_id = p_remove
    and exists (select 1 from notification_preferences kk where kk.member_id = p_keep);
  update notification_preferences set member_id = p_keep where member_id = p_remove;

  delete from member_payment_customers rr where rr.member_id = p_remove
    and exists (select 1 from member_payment_customers kk where kk.member_id = p_keep and kk.provider = rr.provider);
  update member_payment_customers set member_id = p_keep where member_id = p_remove;

  delete from member_tasks rr where rr.member_id = p_remove and rr.status = 'open'
    and exists (select 1 from member_tasks kk where kk.member_id = p_keep and kk.status = 'open' and kk.kind = rr.kind);
  update member_tasks set member_id = p_keep where member_id = p_remove;

  delete from member_invites rr where rr.member_id = p_remove and rr.accepted_at is null
    and exists (select 1 from member_invites kk where kk.member_id = p_keep and kk.accepted_at is null);
  update member_invites set member_id = p_keep where member_id = p_remove;

  delete from challenge_participants rr where rr.member_id = p_remove
    and exists (select 1 from challenge_participants kk where kk.member_id = p_keep and kk.challenge_id = rr.challenge_id);
  update challenge_participants set member_id = p_keep where member_id = p_remove;

  delete from challenge_progress_events rr where rr.member_id = p_remove
    and exists (select 1 from challenge_progress_events kk where kk.member_id = p_keep
                 and kk.challenge_id = rr.challenge_id and kk.booking_id is not distinct from rr.booking_id);
  update challenge_progress_events set member_id = p_keep where member_id = p_remove;

  delete from member_achievements rr where rr.member_id = p_remove
    and exists (select 1 from member_achievements kk where kk.member_id = p_keep and kk.definition_id = rr.definition_id);
  update member_achievements set member_id = p_keep where member_id = p_remove;

  delete from announcement_dismissals rr where rr.member_id = p_remove
    and exists (select 1 from announcement_dismissals kk where kk.member_id = p_keep and kk.announcement_id = rr.announcement_id);
  update announcement_dismissals set member_id = p_keep where member_id = p_remove;

  delete from member_dismissals rr where rr.member_id = p_remove
    and exists (select 1 from member_dismissals kk where kk.member_id = p_keep and kk.key = rr.key);
  update member_dismissals set member_id = p_keep where member_id = p_remove;

  delete from campaign_recipients rr where rr.member_id = p_remove
    and exists (select 1 from campaign_recipients kk where kk.member_id = p_keep and kk.campaign_id = rr.campaign_id);
  update campaign_recipients set member_id = p_keep where member_id = p_remove;

  delete from member_tag_assignments rr where rr.member_id = p_remove
    and exists (select 1 from member_tag_assignments kk where kk.member_id = p_keep and kk.tag_id = rr.tag_id);
  update member_tag_assignments set member_id = p_keep where member_id = p_remove;

  -- guest_passes: the host side can collide on the one-live-per-host index.
  delete from guest_passes rr where rr.host_member_id = p_remove and rr.status in ('invited','confirmed')
    and exists (select 1 from guest_passes kk where kk.host_member_id = p_keep and kk.status in ('invited','confirmed'));
  update guest_passes set host_member_id = p_keep where host_member_id = p_remove;
  update guest_passes set guest_member_id = p_keep where guest_member_id = p_remove;

  -- 4. Plain re-points (member_id, no member-level unique).
  foreach v_tbl in array plain_tables loop
    execute format('update %I set member_id = $1 where member_id = $2', v_tbl) using p_keep, p_remove;
  end loop;
  -- Differently-named columns.
  update gift_cards      set purchaser_member_id = p_keep where purchaser_member_id = p_remove;
  update group_purchases set host_member_id      = p_keep where host_member_id = p_remove;

  -- 5. Semantic folds on the kept member: earliest waiver, marketing on if either.
  update members set
    waiver_signed_at = least(k.waiver_signed_at, r.waiver_signed_at),
    marketing_opt_in = (k.marketing_opt_in or r.marketing_opt_in),
    -- Decision 114 (a): an answer given on either row is never asked for again.
    marketing_answered_at = greatest(k.marketing_answered_at, r.marketing_answered_at)
  where id = p_keep;

  -- 6. Scrub the removed member, no email, merged_into the kept one.
  perform delete_member_run(p_remove, false, p_keep);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (v_studio, auth.uid(), 'member.merged', 'members', p_remove,
            jsonb_build_object('removed', p_remove, 'removed_email', r.email,
                               'removed_first', r.first_name, 'removed_last', r.last_name,
                               'moved', v_moved),
            jsonb_build_object('merged_into', p_keep, 'kept_email', k.email));

  return jsonb_build_object('ok', true, 'kept', p_keep, 'removed', p_remove, 'moved', v_moved);
end $function$;

drop function if exists member_bootstrap(text);
CREATE OR REPLACE FUNCTION public.member_bootstrap(p_slug text)
 RETURNS TABLE(member_id uuid, studio_id uuid, first_name text, last_name text, preferred_name text, avatar_path text, status member_status, current_streak integer, lifetime_visits integer, studio_name text, studio_timezone text, logo_url text, theme_preset theme_preset, accent_color text, checkin_opens_minutes_before integer, checkin_closes_minutes_after integer, cancellation_cutoff_minutes integer, booking_cutoff_minutes integer, waitlist_enabled boolean, billing_status platform_status, billing_locked boolean, open_offers integer, guest_passes_enabled boolean, has_payment_provider boolean, booking_window_days integer, how_to_buy text, studio_contact_email text, xendit_enabled boolean, time_format text, trial_used boolean, messages_enabled boolean, has_unread_studio_message boolean, desk_pay_available boolean, payee_notice_name text, has_phone boolean, country text, free_first_reservation_fee_cents integer, currency text, fee_waived boolean, reservation_credit_cents integer, free_first_core_only boolean, guarantees_enabled boolean, can_invite_guest boolean, gift_credit_cents integer, private_sessions_enabled boolean, gift_enabled boolean, private_pack_credits integer, private_lead_time_hours integer, creator_shell text, has_creator boolean, creator_open boolean, ask_marketing boolean)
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
    coalesce(member_creator_open_run(m.id), false),
    -- Decision 114 (a) (3): Home asks the one news and offers question.
    coalesce(member_ask_marketing_run(m.id), false)
  from members m
  join studios s on s.id = m.studio_id
  left join studio_settings st on st.studio_id = m.studio_id
  left join platform_subscriptions ps on ps.studio_id = m.studio_id
  where m.user_id = auth.uid()
    and s.slug = p_slug
  limit 1
$function$;

-- -----------------------------------------------------------------------------
-- Grants, by OID. Hosted births every new function open to anon and
-- authenticated; say who may execute, then prove it.
-- -----------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('marketing_apply_signup_run', 'member_ask_marketing_run',
                                'member_answer_marketing', 'member_bootstrap') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    if r.proname in ('member_answer_marketing', 'member_bootstrap') then
      execute format('grant execute on function %s to authenticated', r.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 4 then raise exception 'Decision 114 (a): expected 4 functions to grant, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('marketing_apply_signup_run', 'member_ask_marketing_run')
              and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')))
     or exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('member_answer_marketing', 'member_bootstrap')
              and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'Decision 114 (a): a new function is open to a client role';
  end if;
end $$;

-- The re-issued functions keep their grants; the anon surface stays EXACTLY SIXTEEN.
do $$
declare v_anon int;
begin
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'Decision 114 (a): anon surface is %, expected 16', v_anon; end if;
end $$;
