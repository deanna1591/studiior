-- creates: member_creator_shell_run(uuid), creator_upsell_run(uuid), creator_home_run(uuid, uuid), creator_home_preview(uuid), member_bootstrap(text)
-- re-issues: evaluate_commitment(uuid), creator_home(uuid)
-- =============================================================================
-- Migration 391, Step 35: Decision 134 (f), a creator-only account lives in a
-- creator shell.
--   - studio_settings.creator_upsell_plan_id (the Intro Offer card's plan,
--     read as coalesce(creator_upsell_plan_id, intro_offer_plan_id)).
--   - member_creator_shell_run: 'member' (any real plan, live or past),
--     'creator' (creator-only) or 'prize' (creator-only with a live prize plan).
--   - member_bootstrap (drop and recreate: two new columns at the end,
--     creator_shell and has_creator; the rest byte-faithful from the live
--     definition, migration 20260833580000).
--   - creator_upsell_run: the card's plan for a creator-only member who has
--     attended a creator session, or null.
--   - creator_home's body moves to creator_home_run(studio, member) with the
--     upsell added; creator_home keeps its signature, grant and own-member read.
--   - creator_home_preview(applicant): owner or manager, read only.
--   - evaluate_commitment re-issued byte-faithfully (newest: 20260833930000)
--     with one guard: Decision 129 never holds open or confirms a creator session.
-- anon stays exactly sixteen.
-- =============================================================================

alter table studio_settings add column if not exists creator_upsell_plan_id uuid
  references membership_plans(id) on delete set null;
comment on column studio_settings.creator_upsell_plan_id is
  'Decision 134 (f): the plan the creator page offers ("Loved your class?"). Null falls back to intro_offer_plan_id.';

-- ---------------------------------------------------------------- member_creator_shell_run
CREATE OR REPLACE FUNCTION public.member_creator_shell_run(p_member_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Decision 134 (f): a real plan is any membership on a plan without
  -- creator_campaign_id (a purchase, Complimentary Team), live or past. Without
  -- one, a creator-only member with a live prize plan gets the prize shell.
  select case
    when not coalesce(member_is_creator_only(p_member_id), false) then 'member'
    when exists (
      select 1 from memberships ms
        join membership_plans mp on mp.id = ms.plan_id
        join members m on m.id = ms.member_id
       where ms.member_id = p_member_id
         and coalesce(mp.restrictions ->> 'prize', '') = 'true'
         and ms.status in ('active', 'trialing')
         and coalesce(ms.credits_remaining, 1) > 0
         and (ms.expires_on is null or ms.expires_on >= studio_today(m.studio_id))) then 'prize'
    else 'creator'
  end
$function$;

-- ---------------------------------------------------------------- creator_upsell_run
CREATE OR REPLACE FUNCTION public.creator_upsell_run(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m members%rowtype; ss studio_settings%rowtype; mp membership_plans%rowtype;
begin
  -- Decision 134 (f): "Loved your class?" Only for a creator-only account
  -- (creator or prize shell) that has attended a creator session; only for a
  -- plan on sale online that this creator would not be refused.
  select * into m from members where id = p_member_id and deleted_at is null;
  if not found then return null; end if;
  if member_creator_shell_run(m.id) = 'member' then return null; end if;
  if not exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                  where b.member_id = m.id and b.status = 'attended'
                    and o.creator_campaign_id is not null) then
    return null;
  end if;
  select * into ss from studio_settings where studio_id = m.studio_id;
  select * into mp from membership_plans
   where id = coalesce(ss.creator_upsell_plan_id, ss.intro_offer_plan_id) and studio_id = m.studio_id;
  if mp.id is null or mp.status <> 'active' or mp.visibility <> 'public'
     or mp.type not in ('class_pack', 'drop_in', 'trial', 'recurring', 'group') then
    return null;
  end if;
  -- The buy page takes payment online (Xendit), as plan_buy_begin requires.
  if not exists (select 1 from studio_payment_providers where studio_id = m.studio_id and provider = 'xendit') then
    return null;
  end if;
  if plan_sale_refusal_run(mp.id) is not null then return null; end if;
  if mp.max_active_members is not null and coalesce(ss.seat_caps_enabled, false)
     and plan_seats_taken(mp.id) >= mp.max_active_members then
    return null;
  end if;
  -- The trial-once rule (xendit_begin_purchase, plan_guest_intro_ok).
  if mp.type = 'trial' and exists (
       select 1 from memberships ms join membership_plans mp2 on mp2.id = ms.plan_id
        where ms.member_id = m.id and ms.studio_id = m.studio_id and mp2.type = 'trial') then
    return null;
  end if;
  return jsonb_build_object('plan_id', mp.id, 'name', mp.name,
                            'credits', mp.credits, 'validity_days', mp.validity_days);
end $function$;

-- ---------------------------------------------------------------- creator_home_run
CREATE OR REPLACE FUNCTION public.creator_home_run(p_studio_id uuid, p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m members%rowtype; v_tz text; v_tf text; v_today date; v_this date; v_next date;
  v_set studio_settings%rowtype; out jsonb; v_waiver boolean;
begin
  -- Decision 134 (f): the body of creator_home, for one member, so the staff
  -- preview reads exactly what the creator sees. Internal; callers guard.
  select * into m from members
   where studio_id = p_studio_id and id = p_member_id and deleted_at is null limit 1;
  if not found then return jsonb_build_object('campaigns', '[]'::jsonb); end if;
  select timezone into v_tz from studios where id = p_studio_id;
  select * into v_set from studio_settings where studio_id = p_studio_id;
  v_tf := coalesce(v_set.time_format, '12h');
  v_today := studio_today(p_studio_id);
  v_this := date_trunc('month', v_today::timestamp)::date;
  v_next := (v_this + interval '1 month')::date;
  v_waiver := coalesce(v_set.require_waiver, false) and m.waiver_signed_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'applicant_id', a.id,
    'campaign_id', c.id,
    'campaign_name', c.name,
    'status', c.status,
    'rights', c.rights_text,
    'follower_count', a.follower_count,
    'posting_days', coalesce(c.posting_days, 7),
    'insights_days', coalesce(c.insights_days, 7),
    'selection_day', coalesce(c.selection_day, 5),
    'deliverables', to_jsonb(c.deliverables),
    'credits_left', coalesce((select ms.credits_remaining from memberships ms
                               where ms.id = a.tryout_membership_id and ms.status in ('active', 'trialing')
                                 and (ms.expires_on is null or ms.expires_on >= v_today)), 0),
    'decision', a.decision,
    -- Decision 134 (b): status, due days, the lock and what is in.
    'progress', creator_progress_run(a.id, now()),
    'rounds', (select jsonb_agg(jsonb_build_object(
                  'month', rm.month,
                  'cap', coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = rm.month), c.monthly_cap, 24),
                  'taken', creator_round_taken_run(c.id, rm.month),
                  'opens_on', (rm.month - interval '1 month')::date) order by rm.month)
                 from (values (v_this), (v_next), ((v_next + interval '1 month')::date)) rm(month)),
    'sessions', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', o.id, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
                    'name', coalesce(o.name, ct.name),
                    'instructor', i.display_name,
                    'seats_left', greatest(o.capacity - o.booked_count, 0),
                    'month', date_trunc('month', o.starts_at at time zone v_tz)::date) order by o.starts_at), '[]'::jsonb)
                   from class_occurrences o
                   left join class_types ct on ct.id = o.class_type_id
                   left join instructors i on i.id = o.instructor_id
                  where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > now()
                    and date_trunc('month', o.starts_at at time zone v_tz)::date in (v_this, v_next)),
    'booking', (select jsonb_build_object('id', b.id, 'occurrence_id', o.id, 'status', b.status,
                                          'starts_at', o.starts_at, 'ends_at', o.ends_at,
                                          'name', coalesce(o.name, ct.name),
                                          -- Decision 134 (a): confirmed, or how many more it waits for
                                          -- (the minimum less the paid seats, the member chip's count).
                                          'confirmed', (o.status = 'scheduled' and (o.committed_at is not null
                                                        or o.flex_reached_minimum_at is not null)),
                                          'waiting_for', case
                                            when o.status = 'scheduled' and o.committed_at is null
                                             and o.flex_reached_minimum_at is null and o.held_open_until is null
                                             and coalesce(o.flex, false)
                                            then greatest(coalesce(o.minimum_bookings, 1)
                                                          - coalesce(occurrence_paid_count_run(o.id), 0), 0) end)
                  from bookings b
                  join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = c.id
                  left join class_types ct on ct.id = o.class_type_id
                 where b.member_id = m.id and b.status <> 'cancelled'
                 order by (b.status in ('booked', 'pending_payment', 'waitlisted')) desc, o.starts_at desc
                 limit 1)
  ) order by a.invited_at desc), '[]'::jsonb) into out
    from creator_applicants a
    join creator_campaigns c on c.id = a.campaign_id
   where a.member_id = m.id and a.invited_at is not null and c.status in ('open', 'paused')
     and coalesce(a.decision, '') <> 'withdrawn';

  return jsonb_build_object('campaigns', out, 'timezone', v_tz, 'time_format', v_tf,
                            'today', v_today, 'first_name', m.first_name,
                            'member_id', m.id, 'waiver_needed', v_waiver,
                            -- Decision 134 (f): the Intro Offer card, or null.
                            'upsell', creator_upsell_run(m.id));
end $function$;

-- ---------------------------------------------------------------- creator_home (re-issued)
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
  return creator_home_run(p_studio_id, v_member);
end $function$;

-- ---------------------------------------------------------------- creator_home_preview
CREATE OR REPLACE FUNCTION public.creator_home_preview(p_applicant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a creator_applicants%rowtype; v jsonb;
begin
  -- Decision 134 (f): "Preview as creator". Owner or manager of the applicant's
  -- studio; reads exactly what the creator's page reads, writes nothing.
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then raise exception 'no such applicant' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(a.studio_id), false) then
    raise exception 'owners and managers only' using errcode = 'PT403';
  end if;
  if a.member_id is null then
    return jsonb_build_object('campaigns', '[]'::jsonb, 'no_account', true, 'applicant_name', a.name);
  end if;
  v := creator_home_run(a.studio_id, a.member_id);
  return v || jsonb_build_object('applicant_name', a.name,
                                 'shell', member_creator_shell_run(a.member_id));
end $function$;

-- ---------------------------------------------------------------- member_bootstrap (drop and recreate)
drop function if exists public.member_bootstrap(text);
CREATE OR REPLACE FUNCTION public.member_bootstrap(p_slug text)
 RETURNS TABLE(member_id uuid, studio_id uuid, first_name text, last_name text, preferred_name text, avatar_path text, status member_status, current_streak integer, lifetime_visits integer, studio_name text, studio_timezone text, logo_url text, theme_preset theme_preset, accent_color text, checkin_opens_minutes_before integer, checkin_closes_minutes_after integer, cancellation_cutoff_minutes integer, booking_cutoff_minutes integer, waitlist_enabled boolean, billing_status platform_status, billing_locked boolean, open_offers integer, guest_passes_enabled boolean, has_payment_provider boolean, booking_window_days integer, how_to_buy text, studio_contact_email text, xendit_enabled boolean, time_format text, trial_used boolean, messages_enabled boolean, has_unread_studio_message boolean, desk_pay_available boolean, payee_notice_name text, has_phone boolean, country text, free_first_reservation_fee_cents integer, currency text, fee_waived boolean, reservation_credit_cents integer, free_first_core_only boolean, guarantees_enabled boolean, can_invite_guest boolean, gift_credit_cents integer, private_sessions_enabled boolean, gift_enabled boolean, private_pack_credits integer, private_lead_time_hours integer, creator_shell text, has_creator boolean)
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
               and cc.status in ('open', 'paused') and coalesce(ca.decision, '') <> 'withdrawn')
  from members m
  join studios s on s.id = m.studio_id
  left join studio_settings st on st.studio_id = m.studio_id
  left join platform_subscriptions ps on ps.studio_id = m.studio_id
  where m.user_id = auth.uid()
    and s.slug = p_slug
  limit 1
$function$;

-- ---------------------------------------------------------------- evaluate_commitment (re-issued)
CREATE OR REPLACE FUNCTION public.evaluate_commitment(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; g record; v_booked int; s studios%rowtype; r record; v_iu uuid;
        v_need int; v_anchor uuid;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) and not is_service_context() then
    raise exception 'only owners, managers and the sweep decide a class' using errcode = 'PT403';
  end if;

  if o.committed_at is not null then
    return jsonb_build_object('ok', true, 'already', 'committed',
                              'booked_at_cutoff', o.booked_at_cutoff);
  end if;
  if o.status <> 'scheduled' then
    return jsonb_build_object('ok', true, 'already', o.status::text,
                              'cause', o.cancellation_cause);
  end if;

  select * into g from occurrence_guarantee_run(p_occurrence_id);
  if g.cutoff_at is null then
    return jsonb_build_object('ok', true, 'skipped', 'guarantees are off for this class');
  end if;
  if now() < g.cutoff_at then
    return jsonb_build_object('ok', true, 'skipped', 'not due', 'due_at', g.cutoff_at);
  end if;

  -- Decision 30 amendment: we are AT the class's cutoff. A free seat that never
  -- reached its confirm-at total is released NOW, before the headcount is
  -- counted — the member keeps their free class and is told, and the class is
  -- evaluated on who actually remains (so a core 1-paid + 1-released-trial runs,
  -- and a flex min-2 with 1 paid + 1 released trial does not).
  perform release_provisional_seats_run(p_occurrence_id);

  select count(*)::int into v_booked from bookings
   where occurrence_id = p_occurrence_id
     and status in ('booked','attended','no_show','pending_payment')
     -- Decision 81b: an UNPAID drop-in (the pay_first predicate) holds its
     -- seat but is not counted here, so it never keeps a class alive and
     -- never adds to the pay headcount until it is paid.
     -- Decision 133: a coach's join booking never counts.
     and not coalesce(bookings.is_join, false)
     and not (coalesce(bookings.payment_source = 'drop_in', false)
              and not exists (select 1 from payments pmt
                               where pmt.booking_id = bookings.id
                                 and pmt.status in ('succeeded','partially_refunded')));

  -- Decision 129: coach is in. At the NORMAL flex cut-off, a class under its
  -- minimum straight after a running class (same coach, within 15 minutes) is
  -- confirmed on one or more paid bookings (as if its minimum were 1), or held
  -- open until its final cut-off when it has none. Only while the setting is on
  -- and the final cut-off is still ahead (late_flex_hold_anchor_run).
  v_need := g.minimum;
  -- Decision 134 (f): never for a creator session, which always decides on the
  -- campaign minimum at the flex cut-off.
  if v_booked < g.minimum and g.tier = 'flex'
     and g.cutoff_shape is distinct from 'late_flex'
     and o.creator_campaign_id is null then
    v_anchor := late_flex_hold_anchor_run(p_occurrence_id);
    if v_anchor is not null then
      if v_booked >= 1 then
        v_need := 1;
      else
        update class_occurrences
           set held_open_until = o.starts_at - make_interval(mins =>
                 coalesce((select late_flex_cutoff_minutes from studio_settings
                            where studio_id = o.studio_id), 60)),
               held_open_anchor_id = v_anchor,
               flex_reached_minimum_at = null,
               updated_at = now()
         where id = p_occurrence_id;
        return jsonb_build_object('ok', true, 'decision', 'held_open',
          'tier', g.tier, 'booked_at_cutoff', v_booked, 'minimum', g.minimum,
          'anchor', v_anchor,
          'held_open_until', (select held_open_until from class_occurrences where id = p_occurrence_id));
      end if;
    end if;
  end if;

  -- Decision 21 (f)(2): the live paid count decides, never a stale latch.
  if v_booked >= v_need then
    update class_occurrences
       set committed_at = now(), booked_at_cutoff = v_booked, updated_at = now()
     where id = p_occurrence_id;

    -- Decision 21 amendment: a member who booked a FLEX class was shown "waiting
    -- for confirmation" — tell them it is confirmed. Only flex; a core class was
    -- never pending to a member. Dedupe per member per occurrence.
    -- Decision 129: a held-open class's members were told "confirmed" when they
    -- booked, so nobody gets a second email at its final cut-off.
    if g.tier = 'flex' and g.cutoff_shape is distinct from 'late_flex' then
      select * into s from studios where id = o.studio_id;
      for r in select member_id from bookings
                where occurrence_id = p_occurrence_id
                  and status in ('booked','attended','no_show','pending_payment')
                  -- Decision 81b: do not tell an unpaid drop-in the flex class
                  -- is confirmed on the strength of their own unpaid seat.
                  and not (coalesce(bookings.payment_source = 'drop_in', false)
                           and not exists (select 1 from payments pmt
                                            where pmt.booking_id = bookings.id
                                              and pmt.status in ('succeeded','partially_refunded')))
      loop
        perform queue_notification(o.studio_id, r.member_id, 'flex_booking_confirmed',
          jsonb_build_object('class_name', o.name,
            'day',  to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'time', fmt_clock(o.starts_at, s.timezone,
                     coalesce((select time_format from studio_settings where studio_id = o.studio_id), '24h')),
            -- Decision 21 amendment (20 Oct 2026): plain words read {when} and
            -- {studio_name} — "See you {when} at {studio}".
            'when', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth') || ' at '
                    || fmt_clock(o.starts_at, s.timezone,
                         coalesce((select time_format from studio_settings where studio_id = o.studio_id), '24h')),
            'studio_name', s.name,
            'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
            'book_url', member_portal_url(o.studio_id, '/book'),
            'occurrence_id', p_occurrence_id),
          'flex_member_confirmed:' || p_occurrence_id || ':' || r.member_id);
      end loop;
    end if;

    -- Decision 129: the coach hears at the final cut-off that it is on.
    if g.cutoff_shape = 'late_flex' then
      perform late_flex_notice_run(p_occurrence_id, true);
    end if;

    return jsonb_build_object('ok', true, 'decision', 'committed',
      'tier', g.tier, 'booked_at_cutoff', v_booked, 'minimum', g.minimum,
      'latched', (v_booked < g.minimum));
  end if;

  update class_occurrences
     set booked_at_cutoff = v_booked, flex_reached_minimum_at = null, core_reached_minimum_at = null
   where id = p_occurrence_id;
  perform cancel_occurrence(p_occurrence_id,
            'Did not reach its minimum by the cutoff', 'unmet_minimum');

  -- Decision 129: at a final cut-off the coach hears it did not fill. And
  -- whichever cut-off this was, an empty class held open behind this one goes
  -- with it in the same pass.
  if g.cutoff_shape = 'late_flex' then
    perform late_flex_notice_run(p_occurrence_id, false);
  end if;
  perform late_flex_collapse_run(o.studio_id);

  -- Decision 101: the assigned instructor is told via the daily digest at the
  -- cut-off, not a per-class email. (A queue_shift_notice of
  -- instructor_class_cancelled stood here for the not-enough-bookings cause;
  -- removed — sweep_commitments' instructor_daily_digest covers it. The member
  -- flex_booking_not_confirmed, queued inside cancel_occurrence above, stays.)

  return jsonb_build_object('ok', true, 'decision', 'not_running',
    'tier', g.tier, 'booked_at_cutoff', v_booked, 'minimum', g.minimum);
end $function$;

-- ---------------------------------------------------------------- grants
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as f from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('member_creator_shell_run', 'creator_upsell_run', 'creator_home_run',
                                'creator_home_preview', 'member_bootstrap', 'creator_home', 'evaluate_commitment') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.f);
    execute format('grant execute on function %s to service_role', r.f);
    n := n + 1;
  end loop;
  if n <> 7 then raise exception 'expected 7 functions to revoke, matched %', n; end if;
end $$;
grant execute on function member_bootstrap(text) to authenticated;
grant execute on function creator_home(uuid) to authenticated;
grant execute on function creator_home_preview(uuid) to authenticated;
grant execute on function evaluate_commitment(uuid) to authenticated;

-- ---------------------------------------------------------------- asserts
do $$
declare v_anon int;
begin
  select count(*) into v_anon from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected exactly sixteen', v_anon; end if;
  if has_function_privilege('authenticated', 'member_creator_shell_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'creator_upsell_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'creator_home_run(uuid,uuid)', 'execute') then
    raise exception 'an internal creator shell function is callable by authenticated';
  end if;
  if not has_function_privilege('authenticated', 'member_bootstrap(text)', 'execute')
     or not has_function_privilege('authenticated', 'creator_home(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'creator_home_preview(uuid)', 'execute') then
    raise exception 'a client reader lost its grant';
  end if;
end $$;
