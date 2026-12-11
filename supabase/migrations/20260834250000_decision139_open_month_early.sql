-- creates: class_open_without_coach(uuid, timestamp with time zone, integer), month_coaches_pending(uuid, timestamp with time zone), publish_month(uuid, date, boolean)
-- re-issues: occurrence_member_visible_run(uuid, uuid), book_class(uuid, uuid, booking_source, text, payment_source, uuid), book_first_free(uuid, uuid, text, text), reserve_free_first(uuid), book_guest(uuid, text, text, text), book_group(uuid, uuid, text[]), add_walk_in(uuid, text, text, text), member_class_sheet(uuid), member_next_class_day(uuid, date), public_schedule(text, integer), member_flex_states(uuid, timestamp with time zone, timestamp with time zone, uuid), book_window_occurrences(timestamp with time zone, timestamp with time zone), resend_month_roster(uuid, date), notify_open_shifts(), queue_instructor_assigned(uuid), queue_assignment_request(uuid), tg_record_class_pay(), tg_flex_reached_minimum(), tg_core_reached_minimum(), daily_money_check(uuid), owner_today_block_run(uuid, date, timestamp with time zone), owner_deciding_block_run(uuid, timestamp with time zone), rebook_run(uuid, uuid), run_cancelled_class_anyway(uuid), queue_class_moved(uuid, timestamp with time zone), month_publication_facts(uuid, date), member_book_list(uuid, uuid, timestamp with time zone, timestamp with time zone, timestamp with time zone, timestamp with time zone, date, date), free_first_eligible_classes_run(uuid, uuid, integer), schedule_post_data_run(uuid, date, date, boolean, uuid)
--
-- 413, Decision 139: open a month for booking before coaches are assigned.
--
-- A publication row gains opened_early and coaches_told_at. publish_month takes
-- the tick. While a month is opened early and the coaches are not yet told, a
-- class with no coach is visible and bookable on every path that applies the
-- hide-unstaffed rule (Decision 48); once the coaches are told, an unstaffed
-- class with nobody booked hides again and one with a booking stays visible.
-- One helper, class_open_without_coach, is added as an OR beside every existing
-- hide-unstaffed check and in the occ_member_read policy, so a month that was
-- not opened early (every month so far) reads exactly as before.
--
-- Coach emails (month roster, open shifts, "You're teaching", confirmation
-- requests) skip a month whose coaches are not yet told. The first
-- resend_month_roster of such a month stamps coaches_told_at.
--
-- A coach put on a class already decided with no coach gets the pay line then
-- (75 (l)), once. The reached-minimum marks are stamped without a coach. The
-- Morning summary says "no coach yet" and lists booked classes with no coach in
-- the next 3 days. booking_rebooked, class_restored and class_moved never
-- render a blank coach.
--
-- Every function below is the newest definition with only the marked lines
-- changed. publish_month gains a parameter, so it is dropped and recreated and
-- its grants re-applied exactly (authenticated, service_role).

alter table schedule_publications
  add column if not exists opened_early boolean not null default false,
  add column if not exists coaches_told_at timestamptz;

-- The month's coaches are not yet told: opened early, roster not yet sent.
create function month_coaches_pending(p_studio_id uuid, p_at timestamptz)
returns boolean language sql stable security definer set search_path to 'public' as $fn$
  select coalesce((
    select coalesce(sp.opened_early, false) and sp.coaches_told_at is null
      from studios s
      join schedule_publications sp
        on sp.studio_id = s.id
       and sp.month = date_trunc('month', p_at at time zone s.timezone)::date
     where s.id = p_studio_id), false)
$fn$;

-- A class with no coach is open to members: its month was opened early and
-- either the coaches are not yet told, or somebody is already booked in.
create function class_open_without_coach(p_studio_id uuid, p_starts_at timestamptz, p_booked_count integer)
returns boolean language sql stable security definer set search_path to 'public' as $fn$
  select coalesce((
    select coalesce(sp.opened_early, false)
           and (sp.coaches_told_at is null or coalesce(p_booked_count, 0) > 0)
      from studios s
      join schedule_publications sp
        on sp.studio_id = s.id
       and sp.month = date_trunc('month', p_starts_at at time zone s.timezone)::date
     where s.id = p_studio_id), false)
$fn$;

alter policy occ_member_read on class_occurrences using (
  (studio_id in (select auth_member_studios()))
  and status = 'scheduled'::occurrence_status
  and month_published(studio_id, starts_at)
  and (staffing = 'assigned'::staffing_state
       or not studio_hides_unstaffed(studio_id)
       or class_open_without_coach(studio_id, starts_at, booked_count))
  and not hidden_from_members);

-- ---------------------------------------------------------------------------
-- occurrence_member_visible_run
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.occurrence_member_visible_run(p_occurrence_id uuid, p_member_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select o.status = 'scheduled'
     and month_published(o.studio_id, o.starts_at)
     and (o.staffing = 'assigned'
          or not studio_hides_unstaffed(o.studio_id)
          or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)
          or (p_member_id is not null and exists (
                select 1 from bookings b
                 where b.occurrence_id = o.id and b.member_id = p_member_id
                   and b.status <> 'cancelled')))
    from class_occurrences o
   where o.id = p_occurrence_id;
$function$;

-- ---------------------------------------------------------------------------
-- book_class
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.book_class(p_occurrence_id uuid, p_member_id uuid, p_source booking_source, p_override_reason text DEFAULT NULL::text, p_payment_source payment_source DEFAULT NULL::payment_source, p_membership_id uuid DEFAULT NULL::uuid)
 RETURNS book_class_result
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_result       book_class_result;
  v_occ          class_occurrences%rowtype;
  v_member       members%rowtype;
  v_set          studio_settings%rowtype;
  v_tz           text;

  v_actor        uuid := auth.uid();
  v_caller_role  text;
  v_trusted      boolean;
  v_is_desk      boolean;
  v_is_self      boolean;
  v_override     boolean := false;
  v_bypassed     text[] := '{}';
  v_comp         boolean := false;
  -- 'booked' unless the member is paying for a drop-in themselves, in which
  -- case the seat is held as 'pending_payment' until Stripe says otherwise.
  v_status       booking_status := 'booked';

  v_window_days  int;
  v_max_per_day  int;
  v_day_count    int;
  v_future_count int;
  v_today        date;

  v_cand         record;
  v_covers       boolean;
  v_restricted   boolean := false;   -- a live plan was blocked purely on class type
  v_peak         jsonb;             -- Decision 24: the paying plan's peak allowance, or null
  v_susp         jsonb;             -- Decision 24: where this member stands on the ladder
  v_pay          payment_source;
  v_membership   uuid;
  v_consume      boolean := false;

  v_booking_id   uuid;
  v_ledger_id    uuid;
  v_balance      int;
  v_position     int;
  v_full         boolean;
  v_phys_full    boolean;   -- capacity reached by REAL seats
  v_held         int;       -- §4.2: seats a live waitlist offer is holding for someone else
  v_join         boolean := false;  -- Decision 133: a coach joins, never leads
  v_creator      uuid;              -- Decision 134: the campaign of a creator session
  v_camp         creator_campaigns%rowtype;
  v_round        date;
  v_round_cap    int;
  v_round_taken  int;
  v_cand_creator text;
begin
  -- ===========================================================================
  -- 0. Locate and authorise. Nothing is written before this passes.
  -- ===========================================================================

  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then
    return (null, null, null, null, 'not_found')::book_class_result;
  end if;

  -- Lockout (migration 044). The studio's own subscription to Studiior has
  -- lapsed past its grace period. Reads stay open everywhere so nothing looks
  -- lost; this is one of the four places where DOING something stops.
  if studio_is_locked(v_occ.studio_id) then
    raise exception 'this studio''s Studiior subscription is not active'
      using errcode = 'PT402',
            hint = 'Reactivate it from Billing. Nothing has been deleted.';
  end if;

  select * into v_member from members where id = p_member_id;
  if not found then
    return (null, null, null, null, 'member_not_found')::book_class_result;
  end if;
  if v_member.studio_id <> v_occ.studio_id then
    return (null, null, null, null, 'member_wrong_studio')::book_class_result;
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  -- --- Trust is a property of the ROLE, never of a missing auth.uid() -------
  --
  -- A null auth.uid() proves nothing: an `authenticated` caller whose JWT
  -- carries no `sub` claim has one too, and migration 002 handed that caller
  -- full booking rights over every member in the studio.
  --
  -- current_user is useless here — inside a security definer function it is
  -- always the function owner, not the caller. The caller's effective role is
  -- the `role` GUC, which is what PostgREST sets per request and what SET ROLE
  -- sets in a direct session; it is NOT changed by security definer entry.
  -- 'none' means no SET ROLE happened at all, i.e. a direct login session.
  --
  -- rolbypassrls is the honest test of "already privileged above RLS":
  -- service_role, postgres and supabase_admin have it, and gain nothing from
  -- this function that they could not do by writing the tables directly.
  -- authenticated, anon and authenticator do not have it.
  v_caller_role := coalesce(nullif(current_setting('role', true), 'none'),
                            session_user);
  v_trusted := exists (
    select 1 from pg_roles
     where rolname = v_caller_role
       and (rolsuper or rolbypassrls)
  );

  v_is_desk := coalesce(is_desk_up(v_occ.studio_id), false)
               or coalesce(current_setting('studiior.late_add', true) = '1', false);
  v_is_self := v_actor is not null
               and v_member.user_id is not null
               and v_member.user_id = v_actor;

  if not (v_trusted or v_is_desk or v_is_self) then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;
  -- A member may only book as themselves, and never on a staff source.
  if not (v_trusted or v_is_desk) and p_source <> 'member' then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;

  -- --- §2.4 comp -----------------------------------------------------------
  -- payment_source is otherwise resolved, never chosen (§2.2). 'comp' is the
  -- single exception the business rules allow, and it is staff-only.
  if p_payment_source is not null then
    if p_payment_source <> 'comp' then
      return (null, null, null, null, 'unsupported_payment_source')
             ::book_class_result;
    end if;
    if not (v_trusted or v_is_desk) then
      return (null, null, null, null, 'not_authorised')::book_class_result;
    end if;
    v_comp := true;
  end if;

  -- Business Rules §2.3: overrides are front desk and above only, and always
  -- carry a reason. Rules 1 (past/cancelled), 4 (waiver) and 6 (duplicate)
  -- stay unoverridable below.
  v_override := p_override_reason is not null
                and btrim(p_override_reason) <> ''
                and (v_trusted or v_is_desk);

  -- ===========================================================================
  -- 1. THE LOCK. Data Model §6 — before anything reads booked_count.
  -- ===========================================================================

  select * into v_occ
    from class_occurrences
   where id = p_occurrence_id
     for update;

  -- Then the member row, which serialises this member's own concurrent
  -- bookings so credits_remaining and credit_ledger.balance_after stay
  -- consistent. Lock order is always occurrence -> member; the nightly expiry
  -- job and the Stripe webhook handlers must take the member lock the same way.
  select * into v_member from members where id = p_member_id for update;

  v_today := (now() at time zone v_tz)::date;

  -- ===========================================================================
  -- 2. Eligibility gate — Business Rules §2.1, in order. First failure wins.
  -- ===========================================================================

  -- 2.1.1 Occurrence is scheduled, not cancelled, not in the past. Not overridable.
  if v_occ.status = 'cancelled' then
    return (null, null, null, null, 'class_cancelled')::book_class_result;
  end if;
  if v_occ.status = 'completed' then
    return (null, null, null, null, 'class_completed')::book_class_result;
  end if;
  -- Decision 100 amendment (b): a roster late add (the studiior.late_add
  -- flag, set by staff_book_member after it authorises desk-up or the
  -- class's own instructor) books into a class that has started, until it
  -- ends; after the end it is class_ended. A member (no flag) keeps the
  -- starts_at guard.
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then
      return (null, null, null, null, 'class_ended')::book_class_result;
    end if;
  elsif v_occ.starts_at <= now() then
    return (null, null, null, null, 'class_in_past')::book_class_result;
  end if;

  -- 2.1.1b Decision 25: the class is on a PUBLISHED month. Placed with the
  -- occurrence checks and BEFORE the booking window, deliberately: an
  -- unpublished class is invisible to members under occ_member_read, so a
  -- member can only reach here with an id they cannot see, and the refusal
  -- names the reason the class is invisible rather than a rule about how far
  -- ahead their plan lets them book. That keeps the two gates composed the
  -- same way on this side as on the screen: "not published" is about the
  -- class, "outside the window" is about the member, and outside_booking_window
  -- goes on meaning exactly what it has since migration 002 — a class on the
  -- timetable that this member may not book YET. month_published() is true for
  -- every studio with the switch off, so nothing changes for them.
  -- Overridable with a reason, like the window: the desk pencilling somebody
  -- into a draft is a deliberate act and is recorded as one.
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    if v_override then
      v_bypassed := v_bypassed || 'month_not_published'::text;
    else
      return (null, null, null, null, 'month_not_published')::book_class_result;
    end if;
  end if;

  -- 2.1.1c Decision 48: a studio may keep an unstaffed class off the member side
  -- until an instructor is on it. The staffing arm of occurrence_member_visible
  -- (the published/scheduled arms are the checks just above): with the switch on
  -- and the class not assigned, it is closed to NEW bookings. A member who
  -- ALREADY holds a non-cancelled booking is unaffected — they keep their seat
  -- and the class stays visible to them (occ_member_own_read). Hard refusal: a
  -- class nobody is teaching is not something even the desk books into.
  if studio_hides_unstaffed(v_occ.studio_id)
     and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count)
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'not_staffed_yet')::book_class_result;
  end if;

  -- 2.1.1c2 Decision 134: a CREATOR SESSION is hidden, and books only with its
  -- campaign's tryout credit, while the campaign is open, in a round that is
  -- open (this month or next, in studio time), and under the round's seat cap.
  -- The round row is locked so two creators on different sessions of the same
  -- month cannot both take the last seat. A member who already holds a live
  -- booking on it passes, as for any hidden class.
  v_creator := v_occ.creator_campaign_id;
  if v_creator is not null
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    select * into v_camp from creator_campaigns where id = v_creator;
    if coalesce(v_camp.status, 'closed') <> 'open' then
      return (null, null, null, null, 'creator_campaign_closed')::book_class_result;
    end if;
    if not exists (
      select 1 from memberships ms
       where ms.member_id = p_member_id and ms.plan_id = v_camp.tryout_plan_id
         and ms.status in ('active', 'trialing')
         and coalesce(ms.credits_remaining, 0) > 0
         and (ms.expires_on is null or ms.expires_on >= v_today)) then
      return (null, null, null, null, 'creator_only')::book_class_result;
    end if;
    v_round := date_trunc('month', v_occ.starts_at at time zone v_tz)::date;
    if v_round > (date_trunc('month', v_today::timestamp) + interval '1 month')::date then
      return (null, null, null, null, 'creator_month_not_open')::book_class_result;
    end if;
    insert into creator_rounds (campaign_id, studio_id, month)
    values (v_creator, v_occ.studio_id, v_round)
    on conflict (campaign_id, month) do nothing;
    select coalesce(r.cap, v_camp.monthly_cap, 24) into v_round_cap
      from creator_rounds r
     where r.campaign_id = v_creator and r.month = v_round
       for update;
    v_round_taken := creator_round_taken_run(v_creator, v_round);
    if v_round_taken >= coalesce(v_round_cap, 24) then
      return (null, null, null, null, 'creator_round_full')::book_class_result;
    end if;
  end if;

  -- 2.1.1d Decision 91: a class HIDDEN from members (set_occurrence_visibility) is
  -- closed to NEW bookings — including by link and from the desk — unless the
  -- member ALREADY holds a non-cancelled booking on it, so cancel-and-rebook and
  -- waitlist promotion still work for them. Mirrors not_staffed_yet above.
  if v_occ.hidden_from_members and v_creator is null
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'class_hidden')::book_class_result;
  end if;

  -- Plan-level overrides for rules 2 and 7 come from the member's highest
  -- priority usable plan (§2.1.2 "plan-level override wins over studio
  -- default"). Read before the gate; the paying source is resolved in §3.
  -- The WINDOW is resolved through member_booking_window_days() — the single
  -- definition of §2.1.2 the member app reads too, so the "Opens for booking"
  -- screen and this rule can never disagree (Decision 36). The daily cap keeps
  -- its own read of the SAME row (identical selection) so behaviour is unchanged.
  v_window_days := member_booking_window_days(p_member_id);
  select mp.max_bookings_per_day
    into v_max_per_day
    from memberships ms
    join membership_plans mp on mp.id = ms.plan_id
   where ms.member_id  = p_member_id
     and ms.studio_id  = v_occ.studio_id
     and ms.status in ('active','trialing')
     and (ms.expires_on is null or ms.expires_on >= v_today)
     and (mp.booking_window_days is not null or mp.max_bookings_per_day is not null)
   order by case mp.type when 'recurring' then 1 when 'trial' then 2 else 3 end,
            ms.expires_on asc nulls last
   limit 1;

  v_max_per_day := coalesce(v_max_per_day, v_set.max_bookings_per_day);

  -- 2.1.2 Booking window. Decision 134: a creator session's window is its round
  -- (this month and next), checked above, not the studio's day count.
  if v_creator is not null then
    null;
  elsif not v_override then
    if v_occ.starts_at > now() + make_interval(days => v_window_days) then
      return (null, null, null, null, 'outside_booking_window')::book_class_result;
    end if;
  elsif v_occ.starts_at > now() + make_interval(days => v_window_days) then
    v_bypassed := v_bypassed || 'booking_window'::text;
  end if;

  -- 2.1.3 Booking cutoff. Default 0 — booking allowed right up to start.
  -- Decision 100 (c): a staff add (studiior.staff_add, set by staff_book_member
  -- for a roster or profile booking before the class starts) is not bound by
  -- the booking cut-off either.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif not v_override then
    if v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
      return (null, null, null, null, 'past_booking_cutoff')::book_class_result;
    end if;
  elsif v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
    v_bypassed := v_bypassed || 'booking_cutoff'::text;
  end if;

  -- 2.1.3b Decision 30 belt: a self-serve LEAD owed a free first class must
  -- spend it on the free path (book_first_free), not a paid drop-in. Gated on
  -- status = 'lead' — Decision 15's self-signup with no plan; an active member
  -- (including one bringing a guest through book_guest, which books their own
  -- seat here) is never a lead and books normally. Fires only when they book
  -- themselves (not desk/override) and are still eligible, and before the waiver
  -- gate, so a fresh unsigned lead is routed to the free path (which gates the
  -- waiver at check-in) rather than told to sign. The switch off makes
  -- free_first_eligibility return ok=false, so nothing here fires.
  if v_is_self and not (v_is_desk or v_trusted or v_override)
     and v_member.status = 'lead'
     and v_creator is null   -- Decision 134: a creator lead books with the tryout
     and (free_first_eligibility(v_occ.studio_id, v_member.id) ->> 'ok')::boolean then
    return (null, null, null, null, 'use_free_first')::book_class_result;
  end if;

  -- 2.1.3c Decision 73: while this member's free first class is still
  -- PROVISIONAL (Decision 30 grouped — booked but awaiting its cutoff), they may
  -- not make any other app booking OR join a waitlist. A pending free class is
  -- undecided, and stacking bookings on top of it is what this prevents. Self
  -- only (a desk or service booking is never affected); never the free-first
  -- booking itself (that goes through book_first_free, not here); and a
  -- studio-offered waitlist PROMOTION is exempt (respond_to_offer sets
  -- studiior.waitlist_promoting). Tied to a host-null guest_passes row, so it is
  -- precisely a free-first seat and inert for every member not holding one.
  if v_is_self and not (v_is_desk or v_trusted)
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and exists (
       select 1 from bookings b
         join guest_passes gp on gp.guest_booking_id = b.id and gp.host_member_id is null
        where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
          and b.payment_source = 'comp' and b.provisional and b.status = 'booked')
  then
    return (null, null, null, null, 'free_first_pending')::book_class_result;
  end if;

  -- 2.1.4 Waiver. Not overridable. Decision 34: a signature is tied to a waiver
  -- version, and a NEW version marked requires_resign turns an older signature
  -- stale — a member who signed only an earlier required version is treated as
  -- unsigned. A studio with no version yet is unaffected (the current-version
  -- subquery finds nothing), so existing bare-timestamp signatures stand.
  if v_set.require_waiver then
    if v_member.waiver_signed_at is null then
      -- Part B: require_waiver is on but the studio has published NO version, so
      -- there is nothing to sign in the app. A distinct reason, so the member is
      -- pointed at the studio rather than told to "please sign" a screen with
      -- nothing on it. The desk paper path can still sign them.
      if not exists (select 1 from waiver_versions where studio_id = v_occ.studio_id) then
        return (null, null, null, null, 'waiver_unavailable')::book_class_result;
      end if;
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
    if exists (
      select 1 from waiver_versions wv
       where wv.studio_id = v_occ.studio_id
         and wv.requires_resign
         and wv.created_at = (select max(created_at) from waiver_versions
                               where studio_id = v_occ.studio_id)
         and not exists (select 1 from waiver_signatures ws
                          where ws.member_id = v_member.id and ws.version_id = wv.id))
    then
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
  end if;

  -- 2.1.5 Member status — Decision 15. A `lead` passes here, and is held to
  -- drop-in by the guard after §2.2 resolution below.
  if not book_class_status_ok(v_member.status) then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- 2.1.6 No existing live booking for this occurrence. Not overridable.
  -- Mirrors the bookings_one_live_per_member partial unique index.
  if exists (
    select 1 from bookings
     where occurrence_id = p_occurrence_id
       and member_id     = p_member_id
       and status in ('booked','waitlisted','attended','no_show','pending_payment')
  ) then
    -- 'pending_payment' is in this list, and deliberately NOT in the daily or
    -- forward limit counts below: a member may not start two checkouts for the
    -- same class, but three abandoned checkouts must not exhaust the limits on
    -- classes they never paid for.
    return (null, null, null, null, 'already_booked')::book_class_result;
  end if;

  -- 2.1.7 Daily limit, counted in studio-local days.
  if v_max_per_day is not null then
    select count(*) into v_day_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted','attended','no_show')
       and (o.starts_at at time zone v_tz)::date
         = (v_occ.starts_at at time zone v_tz)::date;

    if v_day_count >= v_max_per_day then
      if v_override then
        v_bypassed := v_bypassed || 'daily_limit'::text;
      else
        return (null, null, null, null, 'daily_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- 2.1.8 Forward limit on live future bookings.
  if v_set.max_future_bookings is not null then
    select count(*) into v_future_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted')
       and o.starts_at > now();

    if v_future_count >= v_set.max_future_bookings then
      if v_override then
        v_bypassed := v_bypassed || 'future_limit'::text;
      else
        return (null, null, null, null, 'future_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3. Payment source resolution — Business Rules §2.2, Decision 1.
  --    unlimited membership -> limited membership allowance -> pack credits
  --    soonest expiry first -> drop-in. The member never chooses.
  --    Consumed at booking time, not at attendance (§2.2, §6).
  -- ===========================================================================

  if v_comp then
    -- §2.4: nothing consumed, nothing charged. The booking is an ordinary
    -- 'booked' row, so check-in, challenges and milestones count it exactly
    -- like any other attendance. Rule 2.1.9 is vacuous — no membership is
    -- paying, so no membership's class-type restriction applies.
    v_pay     := 'comp';
    v_consume := false;
  else
    for v_cand in
      select ms.id,
             ms.credits_remaining,
             mp.restrictions,
             mp.id as plan_id,
             case
               -- credits_per_period null on a recurring plan == unlimited
               -- (Data Model §7).
               when mp.type = 'recurring'
                    and mp.credits_per_period is null
                    and ms.credits_remaining is null              then 1
               when mp.type = 'recurring'
                    and coalesce(ms.credits_remaining, 0) > 0     then 2
               when mp.type in ('class_pack','drop_in','trial')
                    and coalesce(ms.credits_remaining, 0) > 0     then 3
               else 99
             end as priority
        from memberships ms
        join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = p_member_id
         -- Decision 100: when staff pin a specific plan, consider only it.
         and (p_membership_id is null or ms.id = p_membership_id)
         and ms.studio_id = v_occ.studio_id
         -- Decision 116: a private pack is spent only at the private booking
         -- step, never on a group class (a holder of only a private pack books
         -- a group class as a drop-in, exactly as before).
         and not coalesce(mp.private_pack, false)
         -- §7.3 / Decision 4: past_due blocks NEW bookings only once the
         -- studio's grace period has run out.
         and (
               ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                -- Decision 131: after the third failed automatic charge, no grace.
                and ms.renewal_blocked_at is null
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_set.payment_grace_days))
         )
         -- §7.4: a frozen membership cannot book.
         and not (ms.freeze_start is not null and ms.freeze_end is not null
                  and v_today between ms.freeze_start and ms.freeze_end)
         -- §6: a credit cannot be spent past its expiry.
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority,
                ms.expires_on asc nulls last,   -- soonest expiry first
                ms.created_at asc
    loop
      exit when v_cand.priority = 99;

      -- Decision 134: a campaign's tryout plan covers only that campaign's
      -- creator sessions, and a creator session is covered by nothing else.
      -- Skipped silently (not a class-type restriction), so a creator who also
      -- holds the tryout books an ordinary class exactly as before.
      -- Decision 134 (c): a campaign's PRIZE plan is not a tryout: it books
      -- ordinary classes under the normal rules, and never a creator session.
      v_cand_creator := case when coalesce(v_cand.restrictions ->> 'prize', '') = 'true' then null
                             else coalesce(v_cand.restrictions ->> 'creator_campaign_id',
                                 (select c.id::text from creator_campaigns c
                                   where c.tryout_plan_id = v_cand.plan_id limit 1)) end;
      if (v_creator is not null or v_cand_creator is not null)
         and v_cand_creator is distinct from v_creator::text then
        continue;
      end if;

      -- §2.1.9 plan restrictions: an empty or absent class_type_ids covers
      -- everything.
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids',
                                    v_occ.class_type_id::text));

      if not v_covers then
        v_restricted := true;   -- remembered for the §2.1.9 failure below
        continue;
      end if;

      v_pay        := case when v_cand.priority in (1, 2)
                           then 'membership'::payment_source
                           else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2, 3);
      exit;
    end loop;

    if v_pay is null then
      -- Decision 134: a creator session never falls through to a drop-in.
      if v_creator is not null then
        return (null, null, null, null, 'creator_only')::book_class_result;
      end if;
      -- Decision 100: staff pinned a plan that did not resolve or does not cover
      -- this class. Refuse with plan_not_covering rather than falling to drop-in.
      if p_membership_id is not null then
        return (null, null, null, null, 'plan_not_covering')::book_class_result;
      end if;
      -- §2.1.9: the member holds a live plan and it does not cover this class
      -- type. That is a specific refusal, not a silent fall-through to drop-in.
      if v_restricted then
        if v_override then
          v_bypassed := v_bypassed || 'plan_restriction'::text;
        else
          return (null, null, null, null, 'class_type_not_in_plan')::book_class_result;
        end if;
      end if;
      -- §2.2 priority 4: nothing covers it, so the class is a drop-in. The
      -- charge itself is a payments row raised by the caller against the
      -- returned booking; no credit is consumed here.
      -- Decision 49: the plan they would book on is frozen. Rather than
      -- silently charge a drop-in, refuse with its own reason (the member app
      -- says "paused until {date}"). A usable non-frozen pack was already
      -- resolved above, so this only fires when a frozen membership is the
      -- only plan they have.
      if exists (
        select 1 from memberships ms2
         where ms2.member_id = p_member_id and ms2.studio_id = v_occ.studio_id
           and ms2.freeze_start is not null and ms2.freeze_end is not null
           and v_today between ms2.freeze_start and ms2.freeze_end
      ) then
        return (null, null, null, null, 'membership_frozen')::book_class_result;
      end if;
      v_pay := 'drop_in';

      -- Decision 73 (c): pay at the desk is EARNED. This booking resolved to an
      -- unpaid desk drop-in; refuse it (desk_pay_blocked) when the member has
      -- lost the privilege. 'earned' mode: once they have a no-show or late
      -- cancel on a desk booking (members.desk_pay_blocked_at set). 'first_visit
      -- _only' mode: once they have ever held a desk booking that was not
      -- cancelled in time. The app then shows "pay online to book". Self only; a
      -- desk/staff booking and a studio-offered waitlist promotion are never
      -- blocked, and the instructor desk RPCs do not reach book_class at all.
      if v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           (coalesce(v_set.desk_pay_mode, 'earned') = 'earned'
              and exists (select 1 from members dm
                           where dm.id = p_member_id and dm.desk_pay_blocked_at is not null))
           or
           (coalesce(v_set.desk_pay_mode, 'earned') = 'first_visit_only'
              and exists (select 1 from bookings db
                           where db.member_id = p_member_id and db.studio_id = v_occ.studio_id
                             and db.payment_source = 'drop_in' and db.status <> 'cancelled'))
         )
      then
        return (null, null, null, null, 'desk_pay_blocked')::book_class_result;
      end if;

      -- Decision 73: a studio may cap how many UNPAID app bookings a member
      -- holds (max_unpaid_bookings; null = no limit = today's behaviour). This
      -- booking has resolved to an unpaid drop-in; if the member already holds
      -- that many unpaid drop-ins, refuse with pay_first — the app then offers
      -- Pay now / Pay at the desk. Self only: a desk booking (money at the
      -- counter) and a studio-offered waitlist promotion are never capped. A
      -- booking counts while it is a live drop-in with no settling payment row;
      -- a desk or Pay-now payment clears it (73b flips payment_source off
      -- drop_in), so a paid booking no longer counts.
      if v_set.max_unpaid_bookings is not null
         and v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           select count(*) from bookings b
            where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
              and b.payment_source = 'drop_in'
              and b.status in ('booked', 'pending_payment')
              and not exists (select 1 from payments p
                               where p.booking_id = b.id
                                 and p.status in ('succeeded', 'partially_refunded'))
         ) >= v_set.max_unpaid_bookings
      then
        return (null, null, null, null, 'pay_first')::book_class_result;
      end if;
    end if;
  end if;

  -- The seat is held while the member pays for it.
  --
  -- Only when the MEMBER is booking their own drop-in and the studio has a
  -- connected Stripe account. A staff booking at the desk is money changing
  -- hands in the room, and a studio with no Stripe connected has no checkout to
  -- send anyone to — both of those still book outright, exactly as before, which
  -- is also why every existing fixture in the suite is unaffected.
  if v_pay = 'drop_in' and p_source = 'member'
     and (exists (
       select 1 from studios s
        where s.id = v_occ.studio_id and s.stripe_account_id is not null
     )
     -- Decision 88 (e): the online checkout seat is a payment hold, never a
     -- confirmed unpaid seat. checkout_hold_class sets this flag.
     or coalesce(current_setting('studiior.checkout_hold', true), '') = '1')
  then
    v_status := 'pending_payment';
  end if;

  -- Decision 103 (p): under 'staff_only' a member never leaves a seat confirmed
  -- and unpaid. Self only; staff, the desk, a studio-offered waitlist promotion
  -- and the online checkout hold (checkout_hold_class) are unchanged.
  if v_pay = 'drop_in' and v_status = 'booked'
     and v_is_self and not (v_is_desk or v_trusted)
     and coalesce(v_set.desk_pay_mode, 'earned') = 'staff_only'
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and current_setting('studiior.checkout_hold', true) is distinct from '1'
  then
    return (null, null, null, null, 'pay_online')::book_class_result;
  end if;

  -- Decision 15's second half, after §2.2 has resolved who pays. A lead has
  -- bought nothing, so it should always be drop-in by this point; if it is
  -- not, staff have attached a plan to somebody they never activated, and
  -- spending its credits is not what `lead` is meant to allow.
  -- Decision 134 (c): a creator (a lead) books ordinary classes with their prize.
  if v_member.status = 'lead' and v_pay <> 'drop_in' and v_creator is null
     and not exists (select 1 from memberships pms join membership_plans pmp on pmp.id = pms.plan_id
                      where pms.id = v_membership and coalesce(pmp.restrictions ->> 'prize', '') = 'true') then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- ===========================================================================
  -- 2.1.9 SUSPENSION — Decision 24.
  --
  -- In the §2.1 gate and not beside the peak rule, because it has nothing to do
  -- with which plan pays: a suspended member is suspended whatever they were
  -- going to book it with, including a drop-in they would have paid cash for.
  --
  -- IT RESTRICTS ADVANCE BOOKING ONLY. Same-day still works, on whatever seats
  -- are left — the penalty is losing the ability to hold a place ahead of
  -- everyone else, not being shut out of the studio. A suspension that stopped
  -- somebody walking in would cost the studio the sale as well as the member the
  -- class, and it would be a harsher thing than any studio described wanting.
  --
  -- The allowance still applies on top: a suspension does not hand out free peak
  -- slots, and a member with nothing left is refused by the rule below whether
  -- or not they are suspended.
  --
  -- Overridable, like the other capacity-shaped rules. A studio that wants to
  -- let somebody in anyway has heard the reason at the counter.
  -- ===========================================================================
  v_susp := member_suspension(p_member_id);
  if v_susp is not null and (v_susp ->> 'suspended')::boolean
     and (v_occ.starts_at at time zone v_tz)::date > v_today
  then
    if v_override then
      v_bypassed := v_bypassed || 'suspended'::text;
    else
      return (null, null, null, null, 'suspended')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 3b. THE PEAK ALLOWANCE — Decision 24.
  --
  -- AFTER §2.2, and that placement is the whole correctness argument: the plan
  -- that PAYS is the plan held to its allowance. Resolving it up in the §2.1
  -- gate would mean a second plan-priority query beside the one rules 2 and 7
  -- use, and the two would pick the same plan right up until they did not —
  -- a member holding both an unlimited plan and a pack would have the pack's
  -- booking measured against the unlimited plan's allowance.
  --
  -- Only a membership can consume one. A drop-in and a pack cannot carry an
  -- allowance at all (migration 104's CHECK), so `v_pay = 'membership'` is not
  -- an optimisation, it is the rule.
  --
  -- peak_allowance_state() answers null for a plan with no allowance AND for a
  -- studio with the switch off, so a studio that has never heard of this
  -- feature takes one null check and nothing else.
  --
  -- WAITLISTING NEEDS NO SPECIAL CASE. This refuses before §4, so a member with
  -- nothing left cannot join the queue for a peak class either — which is the
  -- honest answer, rather than letting them wait for an offer they could not
  -- accept. And nothing is CONSUMED here: the ledger row is written by the
  -- trigger when a seat actually becomes real, so a waitlisted row costs
  -- nothing and a promotion costs one. `respond_to_offer()` cancels the
  -- waitlist row and calls this function again, so a promotion is measured
  -- against the allowance as it stands at that moment, not at join time.
  -- ===========================================================================
  if v_pay = 'membership' and v_membership is not null
     and occurrence_is_peak(p_occurrence_id)
  then
    v_peak := peak_allowance_state(v_membership,
                                   (v_occ.starts_at at time zone v_tz)::date);
    if v_peak is not null and (v_peak ->> 'remaining')::int <= 0 then
      if v_override then
        v_bypassed := v_bypassed || 'peak_allowance'::text;
      else
        return (null, null, null, null, 'peak_allowance_exhausted')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3c. COACHES JOIN, NEVER LEAD — Decision 133.
  --
  -- A member's own booking by an active coach of this studio, or paid with a
  -- staff-only free plan (the Complimentary Team plan), is a join booking. It
  -- needs one paid non-join booking already in the class, never the coach's own
  -- class, and never the last seat while a paying member waits. Staff and the
  -- desk book as front_desk and are unchanged.
  -- ===========================================================================
  if p_source = 'member' then
    v_join := coalesce(booking_is_join_run(p_member_id, v_occ.studio_id, v_pay, v_membership), false);
  end if;
  if v_join then
    if coalesce(join_coach_teaches_run(p_member_id, p_occurrence_id), false) then
      return (null, null, null, null, 'coach_own_class')::book_class_result;
    end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return (null, null, null, null, 'coach_join_first')::book_class_result;
    end if;
    if exists (select 1 from bookings w
                where w.occurrence_id = p_occurrence_id and w.status = 'waitlisted'
                  and not coalesce(w.is_join, false)) then
      return (null, null, null, null, 'join_last_seat')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 4. Capacity — §2.1.10, §4.1, §5. booked_count was read under the lock.
  -- ===========================================================================

  -- §4.2: a pending waitlist offer HOLDS its seat — the offered member was
  -- formally offered it, and general booking must not take it from under them.
  -- Derived from live offers at gate time rather than cached: booked_count goes
  -- on counting real seats only, so the nightly reconcile stays a no-op, and the
  -- hold ends the instant the offer does (expired-but-unswept offers hold
  -- nothing — occurrence_seats_held gates on expires_at > now()). The offered
  -- member's own offer is excluded, or accepting through respond_to_offer would
  -- be refused for the very seat they were offered.
  v_held      := occurrence_seats_held(p_occurrence_id, p_member_id);
  v_phys_full := v_occ.booked_count >= v_occ.capacity;
  v_full      := (v_occ.booked_count + v_held) >= v_occ.capacity;

  if v_full and not v_override then
    if not v_set.waitlist_enabled then
      return (null, null, null, null, 'class_full')::book_class_result;
    end if;

    -- §4.4: no promotions inside waitlist_cutoff_minutes, so joining there is
    -- an offer that can never be made.
    if v_occ.starts_at < now() + make_interval(mins => v_set.waitlist_cutoff_minutes) then
      return (null, null, null, null, 'waitlist_closed')::book_class_result;
    end if;

    -- §4.1: strictly FIFO, no priority tiers in V1, and NO credit consumed on
    -- joining. The paying source is re-resolved when the offer is accepted
    -- (§4.2.4), so it is deliberately left null on the row — including for a
    -- comp, whose comp intent must be supplied again at promotion.
    select coalesce(max(waitlist_position), 0) + 1
      into v_position
      from bookings
     where occurrence_id = p_occurrence_id
       and status = 'waitlisted';

    insert into bookings (
      studio_id, occurrence_id, member_id, status, source,
      payment_source, membership_id, waitlist_position, is_join
    ) values (
      v_occ.studio_id, p_occurrence_id, p_member_id, 'waitlisted', p_source,
      null, null, v_position, v_join
    ) returning id into v_booking_id;

    update class_occurrences
       set waitlist_count = waitlist_count + 1
     where id = p_occurrence_id;

    return (v_booking_id, 'waitlisted'::booking_status, null, v_position, null)
           ::book_class_result;
  end if;

  if v_full then
    -- §2.3 / §5 / §14: a staff override reaches here. Two shapes, told apart for
    -- the audit: physically full is a walk-in booked OVER capacity; held-only is
    -- the desk deliberately taking a seat reserved for a waitlisted member (the
    -- offer stands and will fail on acceptance — a deliberate act, §14). The hold
    -- is never applied to an override, so front desk can always seat someone.
    if v_phys_full then
      v_bypassed := v_bypassed || 'capacity'::text;
    else
      v_bypassed := v_bypassed || 'held_seat'::text;
    end if;
  end if;

  -- ===========================================================================
  -- 5. Write. Booking, ledger and booked_count, one transaction.
  -- ===========================================================================

  insert into bookings (
    studio_id, occurrence_id, member_id, status, source,
    payment_source, membership_id, override_reason, overridden_rules, is_join
  ) values (
    v_occ.studio_id, p_occurrence_id, p_member_id, v_status, p_source,
    v_pay, case when v_pay in ('membership','class_pack') then v_membership end,
    -- §2.3: a reason that bypassed nothing was not an override, so it is not
    -- recorded as one.
    case when array_length(v_bypassed, 1) is not null then p_override_reason end,
    case when array_length(v_bypassed, 1) is not null then v_bypassed end,
    v_join
  ) returning id into v_booking_id;

  if v_consume then
    -- §6: the balance is derived from the ledger, never edited in place, and
    -- every row carries balance_after so any point in history is
    -- reconstructable without replaying. balance_after is the member's total
    -- credit balance across every source; the member row lock above makes the
    -- read-then-write safe.
    select coalesce(sum(delta), 0) into v_balance
      from credit_ledger
     where studio_id = v_occ.studio_id
       and member_id = p_member_id;

    insert into credit_ledger (
      studio_id, member_id, membership_id, delta, reason,
      booking_id, balance_after, expires_at, actor_user_id
    )
    select v_occ.studio_id, p_member_id, v_membership, -1, 'booking',
           v_booking_id, v_balance - 1,
           case when ms.expires_on is not null
                then (ms.expires_on + 1)::timestamp at time zone v_tz end,
           v_actor
      from memberships ms
     where ms.id = v_membership
    returning id into v_ledger_id;

    -- credits_remaining is a cache. Written in the same transaction as the
    -- ledger row, never independently of it.
    update memberships
       set credits_remaining = credits_remaining - 1
     where id = v_membership;

    update bookings set credit_entry_id = v_ledger_id where id = v_booking_id;
  end if;

  update class_occurrences
     set booked_count = booked_count + 1
   where id = p_occurrence_id;

  -- §2.3 / §13: every override that actually bypassed a rule is audited with
  -- actor and reason. The booking row carries the same reason (above) so it is
  -- visible without a join to audit_logs.
  if v_override and array_length(v_bypassed, 1) is not null then
    insert into audit_logs (
      studio_id, actor_user_id, action, entity_table, entity_id, after
    ) values (
      v_occ.studio_id, v_actor, 'booking.override', 'bookings', v_booking_id,
      jsonb_build_object(
        'reason',        p_override_reason,
        'rules_bypassed', to_jsonb(v_bypassed),
        'occurrence_id', p_occurrence_id,
        'member_id',     p_member_id,
        'over_capacity', v_occ.booked_count + 1 > v_occ.capacity
      )
    );
  end if;

  -- Decision 30 amendment: a seat that counts toward the headcount may have just
  -- completed a free class's confirm-at total, confirming its provisional free
  -- seats at once. A no-op when the class has none or is still short.
  if v_status in ('booked', 'pending_payment') then
    perform confirm_provisional_seats_run(p_occurrence_id);
  end if;

  -- The caller needs to know it is holding rather than booked, because that is
  -- what decides whether the member is sent to Checkout next.
  return (v_booking_id, v_status, v_pay, null, null)
         ::book_class_result;
end $function$;

-- ---------------------------------------------------------------------------
-- book_first_free
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.book_first_free(p_occurrence_id uuid, p_member_id uuid DEFAULT NULL::uuid, p_fee_choice text DEFAULT NULL::text, p_fee_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_join   boolean := false;  -- Decision 133
  v_occ    class_occurrences%rowtype;
  v_member members%rowtype;
  v_set    studio_settings%rowtype;
  v_ser    class_series%rowtype;
  v_cfg_tier guarantee_tier;
  v_tz     text;
  v_elig   jsonb;
  v_free   int;
  v_head   int;
  v_cut    timestamptz;
  v_prov   boolean;
  v_booking uuid;
  v_pass    uuid;
  v_fee_req boolean := false;
  v_covers  boolean := false;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  -- Decision 100: staff may book a member's free first class (desk-up). Self when
  -- p_member_id is null, which is how the member's own call resolves.
  if p_member_id is not null then
    if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
            or coalesce(current_setting('studiior.late_add', true) = '1', false)
            -- Decision 90 (a): book_friend books the friend's free first class.
            or coalesce(current_setting('studiior.friend_booking', true) = '1', false)) then
      return jsonb_build_object('ok', false, 'reason', 'not_authorised');
    end if;
    select * into v_member from members
     where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  else
    select * into v_member from members
     where studio_id = v_occ.studio_id and user_id = auth.uid();
  end if;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 100 amendment (b): a late add by the class's own instructor is not
  -- desk-up, so use the unguarded eligibility twin under the flag (the picker
  -- already offered free first after its own check).
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.friend_booking', true) = '1', false) then
    v_elig := free_first_eligibility_run(v_occ.studio_id, v_member.id, null);
  else
    v_elig := free_first_eligibility(v_occ.studio_id, v_member.id);
  end if;
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_ended'); end if;
  elsif v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published');
  end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet');
  end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden');
  end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window');
  end if;
  -- Decision 100 (c): a staff add is not bound by the booking cut-off.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    return jsonb_build_object('ok', false, 'reason', 'past_booking_cutoff');
  end if;

  -- Decision 30 amendment (b): a per-class override. 'closed' = never, whatever
  -- the rules say; 'open' skips core_only and the series switch below (seat cap
  -- and peak still apply).
  if v_occ.free_first_override = 'closed' then
    return jsonb_build_object('ok', false, 'reason', 'free_first_closed_here');
  end if;

  if not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'peak_not_allowed');
  end if;

  if v_occ.series_id is not null then
    select * into v_ser from class_series where id = v_occ.series_id;
  end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier,
                         case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier,
                         case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  if coalesce(v_set.free_first_core_only, false) and v_cfg_tier <> 'core'
     and v_occ.free_first_override is distinct from 'open'
     and coalesce(current_setting('studiior.free_on_flex', true), '') is distinct from '1' then
    return jsonb_build_object('ok', false, 'reason', 'flex_not_allowed');
  end if;
  if v_occ.series_id is not null
     and not coalesce(v_ser.free_first_allowed, true)
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'not_trial_class');
  end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked'
             and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp
                          where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full');
  end if;

  -- Decision 133: a coach's own free first class joins, never leads.
  if p_member_id is null and coalesce(booking_is_join_run(v_member.id, v_occ.studio_id, 'comp'::payment_source, null), false) then
    if coalesce(join_coach_teaches_run(v_member.id, p_occurrence_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'coach_own_class'); end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return jsonb_build_object('ok', false, 'reason', 'coach_join_first'); end if;
    v_join := true;
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  v_head := occurrence_seats_taken(p_occurrence_id) + 1;
  select cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id);
  v_prov := v_set.free_first_confirm_at is not null
            and v_cut is not null
            and v_head < v_set.free_first_confirm_at;

  -- Decision 103 (k): a studio call (p_member_id set) must choose due or waive
  -- while the studio's fee is above zero, the class is on or after the
  -- applies-from date and the member is not waived. A member's own call is
  -- unchanged (the app's reserve path takes the fee).
  if p_member_id is not null then
    -- A late add (Decision 100 b) asks whenever a fee is set, whatever the
    -- applies-from date, as it always has.
    v_fee_req := coalesce(v_set.free_first_reservation_fee_cents, 0) > 0
                 and v_member.reservation_fee_waived_at is null
                 and (coalesce(current_setting('studiior.late_add', true) = '1', false)
                      or (v_set.free_first_reservation_from is not null
                          and (v_occ.starts_at at time zone v_tz)::date >= v_set.free_first_reservation_from));
    -- Decision 103 (l): credit that covers the fee is used; no choice is asked.
    v_covers := v_fee_req and reservation_credit_available(v_occ.studio_id, v_member.id)
                              >= coalesce(v_set.free_first_reservation_fee_cents, 0);
    if v_fee_req and not v_covers and coalesce(p_fee_choice, '') not in ('due', 'waive', 'studio') then
      return jsonb_build_object('ok', false, 'reason', 'fee_choice_required');
    end if;
  end if;

  -- Mark this seat a free first class for the AFTER-INSERT notification trigger,
  -- which fires before the guest_passes row below is written.
  perform set_config('studiior.free_first', '1', true);

  insert into bookings (studio_id, occurrence_id, member_id, status, source,
                        payment_source, provisional, confirmed_at, is_join)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'booked', 'member', 'comp',
          v_prov, case when v_prov then null else now() end, v_join)
  returning id into v_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  -- The shared once-ever ledger row. Decision 78: a no-show member's rebook
  -- REUSES this row (upsert on the once-ever index) rather than inserting a
  -- second — the index and its hard guarantee are untouched; the member's comp
  -- no_show bookings are what count the attempts.
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                            occurrence_id, guest_booking_id, status, waiver_signed_at)
  values (v_occ.studio_id, null, v_member.id, lower(btrim(v_member.email)),
          p_occurrence_id, v_booking,
          case when v_member.waiver_signed_at is not null then 'confirmed' else 'invited' end,
          v_member.waiver_signed_at)
  on conflict (studio_id, normalize_email_key(guest_email)) do update
    set host_member_id   = excluded.host_member_id,
        guest_member_id  = excluded.guest_member_id,
        occurrence_id    = excluded.occurrence_id,
        guest_booking_id = excluded.guest_booking_id,
        status           = excluded.status,
        waiver_signed_at = excluded.waiver_signed_at
  returning id into v_pass;

  perform confirm_provisional_seats_run(p_occurrence_id);

  if v_fee_req then
    perform apply_free_fee_choice(v_booking, case when v_covers then 'credit' else p_fee_choice end, p_fee_note);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', v_booking,
    'guest_pass_id', v_pass, 'provisional', v_prov, 'credit_covered', v_covers);
end $function$;

-- ---------------------------------------------------------------------------
-- reserve_free_first
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reserve_free_first(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_join boolean := false;  -- Decision 133
  v_occ class_occurrences%rowtype; v_member members%rowtype; v_set studio_settings%rowtype;
  v_ser class_series%rowtype; v_cfg_tier guarantee_tier; v_elig jsonb; v_free int; v_booking uuid;
  v_credit int;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select * into v_member from members where studio_id = v_occ.studio_id and user_id = auth.uid();
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 103a: a waived member never needs the fee path; the app routes them
  -- to the ordinary free book, and this is the belt if reached directly.
  if v_member.reservation_fee_waived_at is not null then
    return jsonb_build_object('ok', false, 'reason', 'fee_waived');
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  if coalesce(v_set.free_first_reservation_fee_cents, 0) <= 0 then
    return jsonb_build_object('ok', false, 'reason', 'no_reservation_fee');
  end if;

  v_elig := free_first_eligibility(v_occ.studio_id, v_member.id);
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published'); end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet'); end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden'); end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window'); end if;
  if v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    return jsonb_build_object('ok', false, 'reason', 'past_booking_cutoff'); end if;
  if v_occ.free_first_override = 'closed' then
    return jsonb_build_object('ok', false, 'reason', 'free_first_closed_here'); end if;
  if not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'peak_not_allowed'); end if;

  if v_occ.series_id is not null then select * into v_ser from class_series where id = v_occ.series_id; end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier,
                         case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier,
                         case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  if coalesce(v_set.free_first_core_only, false) and v_cfg_tier <> 'core'
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'flex_not_allowed'); end if;
  if v_occ.series_id is not null and not coalesce(v_ser.free_first_allowed, true)
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'not_trial_class'); end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked'
             and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp
                          where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full'); end if;

  -- Decision 133: a coach's own free first class joins, never leads.
  if coalesce(booking_is_join_run(v_member.id, v_occ.studio_id, 'comp'::payment_source, null), false) then
    if coalesce(join_coach_teaches_run(v_member.id, p_occurrence_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'coach_own_class'); end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return jsonb_build_object('ok', false, 'reason', 'coach_join_first'); end if;
    v_join := true;
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id) - occurrence_seats_held(p_occurrence_id);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  -- Hold the seat: a comp booking in pending_payment, no guest_passes yet. The
  -- AFTER-INSERT notification trigger sends nothing (status <> 'booked'), and the
  -- existing sweep_unpaid_dropins (status='pending_payment' and hold_until is null)
  -- frees it if the member abandons Xendit.
  -- Decision 103(e): reservation credit of at least the fee covers it directly,
  -- with no Xendit page. Book the free class now and consume the credit; the audit
  -- row drives the "Credit used for a reservation" Journey line and the app's
  -- confirmation. This is how a kept credit (on-time cancel, lost seat, refund) is
  -- spent on the next free class.
  v_credit := reservation_credit_available(v_occ.studio_id, v_member.id);
  if v_credit >= v_set.free_first_reservation_fee_cents then
    insert into bookings (studio_id, occurrence_id, member_id, status, source,
                          payment_source, provisional, confirmed_at, booked_at,
                          reservation_credit_covered, is_join)
    values (v_occ.studio_id, p_occurrence_id, v_member.id, 'pending_payment', 'member', 'comp',
            false, null, now(), true, v_join)
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (v_occ.studio_id, auth.uid(), 'reservation.credit_used', 'bookings', v_booking,
            jsonb_build_object('fee_cents', v_set.free_first_reservation_fee_cents));
    perform consume_reservation_credit(v_occ.studio_id, v_member.id,
                                       v_set.free_first_reservation_fee_cents);
    perform book_first_free_run(v_booking);
    return jsonb_build_object('ok', true, 'booking_id', v_booking, 'credit_covered', true,
      'fee_cents', v_set.free_first_reservation_fee_cents);
  end if;

  insert into bookings (studio_id, occurrence_id, member_id, status, source,
                        payment_source, provisional, confirmed_at, booked_at, is_join)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'pending_payment', 'member', 'comp',
          false, null, now(), v_join)
  returning id into v_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  return jsonb_build_object('ok', true, 'booking_id', v_booking,
    'fee_cents', v_set.free_first_reservation_fee_cents);
end $function$;

-- ---------------------------------------------------------------------------
-- book_guest
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.book_guest(p_occurrence_id uuid, p_guest_email text, p_guest_first text, p_guest_last text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_occ    class_occurrences%rowtype;
  v_host   members%rowtype;
  v_studio studios%rowtype;
  v_actor  uuid := auth.uid();
  v_email  text := lower(btrim(p_guest_email));
  v_elig   jsonb;
  v_host_booking  uuid;
  v_guest         uuid;
  v_guest_booking uuid;
  v_need   int;
  v_free   int;
  v_res    book_class_result;
  v_token  text;
  v_pass   uuid;
  v_url    text;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  -- The host is the caller's own member row in this studio (member-driven, §26).
  select * into v_host from members
   where studio_id = v_occ.studio_id and user_id = v_actor;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 48: an unstaffed hidden class is closed to NEW bookings — a guest
  -- is one, so a member cannot bring a guest into a class nobody is teaching.
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet');
  end if;

  -- Eligibility (enabled, email, one-at-a-time, free-once). No writes yet.
  v_elig := guest_pass_eligibility(v_occ.studio_id, v_host.id, p_guest_email);
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;

  -- Decision 26(c): when the studio only lets paying members invite, a member
  -- with no usable plan is refused. The host is the caller's OWN member row
  -- (member-driven), so this never gates a staff-brought or walk-in guest.
  if coalesce((select guest_invites_members_only from studio_settings
                where studio_id = v_occ.studio_id), false)
     and not exists (
       select 1 from memberships ms
        where ms.member_id = v_host.id and ms.status in ('active', 'trialing')
          and (ms.credits_remaining is null or ms.credits_remaining > 0)) then
    return jsonb_build_object('ok', false, 'reason', 'invite_needs_plan');
  end if;

  -- Decision 98: one free class per person. A guest invite is name-only (no phone
  -- at invite). Refuse if the name matches an existing member who has had a free class.
  if normalise_name(coalesce(p_guest_first, '') || ' ' || coalesce(p_guest_last, '')) is not null
     and exists (
       select 1 from members m
        where m.studio_id = v_occ.studio_id and m.deleted_at is null
          and normalise_name(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, ''))
              = normalise_name(coalesce(p_guest_first, '') || ' ' || coalesce(p_guest_last, ''))
          and member_has_had_free(m.studio_id, m.id)) then
    return jsonb_build_object('ok', false, 'reason', 'duplicate');
  end if;

  -- Capacity, under the lock. A guest never takes a seat the host didn't also
  -- take: if the host is not already booked we need TWO seats, else one. Held
  -- waitlist seats (§4.2) are not available to a guest either.
  select id into v_host_booking from bookings
   where occurrence_id = p_occurrence_id and member_id = v_host.id
     and status in ('booked','attended','no_show','pending_payment');
  v_need := case when v_host_booking is null then 2 else 1 end;
  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < v_need then
    if v_free = 1 and v_need = 2 then
      return jsonb_build_object('ok', false, 'reason', 'only_one_seat');
    end if;
    return jsonb_build_object('ok', false, 'reason', 'class_full');
  end if;

  -- Book the host their own seat if they have none, through the ordinary gate
  -- (their payment, their peak allowance, their eligibility). Must be a real
  -- confirmed seat — a waitlisted or unpaid host is not "in".
  if v_host_booking is null then
    v_res := book_class(p_occurrence_id, v_host.id, 'member');
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', 'host_' || v_res.failure_reason);
    end if;
    if v_res.status <> 'booked' then
      return jsonb_build_object('ok', false, 'reason', 'host_not_booked');
    end if;
    v_host_booking := v_res.booking_id;
  end if;

  -- The guest is a real member, status 'lead' (Decision 15). Email pre-checked
  -- unique, so the insert is safe against members_email.
  insert into members (studio_id, first_name, last_name, email, status, source)
  values (v_occ.studio_id,
          coalesce(nullif(btrim(p_guest_first), ''), 'Guest'),
          coalesce(nullif(btrim(p_guest_last), ''), ''),
          btrim(p_guest_email), 'lead', 'guest_pass')
  returning id into v_guest;

  -- The free, separate seat: comp, no credit, no membership, no peak. Counts on
  -- the roster like any booking, so booked_count moves with it.
  insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source)
  values (v_occ.studio_id, p_occurrence_id, v_guest, 'booked', 'member', 'comp')
  returning id into v_guest_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                            occurrence_id, host_booking_id, guest_booking_id, status)
  values (v_occ.studio_id, v_host.id, v_guest, v_email, p_occurrence_id,
          v_host_booking, v_guest_booking, 'invited')
  returning id into v_pass;

  -- Mint the claim+waiver invite inline: create_member_invite/invite_member both
  -- guard is_desk_up, and the host is a member, so this replicates the minter
  -- here (this function is SECURITY DEFINER). Same hashed, single-use, 14-day token.
  select * into v_studio from studios where id = v_occ.studio_id;
  v_token := encode(gen_random_bytes(24), 'hex');
  insert into member_invites (studio_id, member_id, email, token_hash, expires_at, created_by)
  values (v_occ.studio_id, v_guest, btrim(p_guest_email),
          encode(digest(v_token, 'sha256'), 'hex'), now() + interval '14 days', v_actor);
  v_url := 'https://' || v_studio.slug || '.'
           || coalesce(notification_setting('member_app_domain'), 'studiior.app')
           || '/claim/' || v_token;
  perform queue_notification(v_occ.studio_id, v_guest, 'guest_invite',
    jsonb_build_object('claim_url', v_url, 'host_name', v_host.first_name,
                       'class_name', v_occ.name),
    'guest_invite:' || v_pass);

  -- Decision 30 amendment: the host (and guest) seats may complete a free class's
  -- confirm-at total. A no-op when the class has no provisional free seats.
  perform confirm_provisional_seats_run(p_occurrence_id);

  return jsonb_build_object('ok', true, 'guest_pass_id', v_pass,
    'guest_member_id', v_guest, 'guest_booking_id', v_guest_booking,
    'host_booking_id', v_host_booking, 'seats_taken', v_need);
end $function$;

-- ---------------------------------------------------------------------------
-- book_group
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.book_group(p_group_purchase_id uuid, p_occurrence_id uuid, p_emails text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  gp       group_purchases%rowtype;
  v_occ    class_occurrences%rowtype;
  v_studio studios%rowtype;
  v_host   members%rowtype;
  v_plan   membership_plans%rowtype;
  v_actor  uuid := auth.uid();
  v_is_staff boolean;
  v_free int; v_restrict jsonb;
  v_emails text[]; v_e text; v_norm text; v_seen text[] := '{}';
  v_mem members%rowtype; v_mid uuid; v_bk uuid;
  v_mids uuid[] := '{}'; v_new_flags boolean[] := '{}'; i int;
  v_token text; v_url text; v_names text[] := '{}';
begin
  select * into gp from group_purchases where id = p_group_purchase_id for update;
  if gp.id is null then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select * into v_host from members where id = gp.host_member_id;
  v_is_staff := coalesce(is_desk_up(gp.studio_id), false);
  if not (coalesce(v_host.user_id = v_actor, false) or v_is_staff) then
    return jsonb_build_object('ok', false, 'reason', 'not_authorised');
  end if;

  if gp.status <> 'unbooked' then
    return jsonb_build_object('ok', false, 'reason', 'already_' || gp.status);
  end if;
  if studio_today(gp.studio_id) > gp.expires_on then
    return jsonb_build_object('ok', false, 'reason', 'window_closed');
  end if;

  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if v_occ.id is null or v_occ.studio_id <> gp.studio_id then
    return jsonb_build_object('ok', false, 'reason', 'not_found');
  end if;
  if v_occ.status <> 'scheduled' or v_occ.starts_at <= now() then
    return jsonb_build_object('ok', false, 'reason', 'not_bookable');
  end if;
  if not month_published(gp.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published');
  end if;
  -- Decision 48: an unstaffed hidden class is closed to NEW bookings.
  if studio_hides_unstaffed(gp.studio_id) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet');
  end if;

  select * into v_plan from membership_plans where id = gp.plan_id;
  -- Optional class-type restriction — the exact book_class jsonb test (§2.1.9).
  v_restrict := v_plan.restrictions -> 'class_type_ids';
  if v_restrict is not null and jsonb_typeof(v_restrict) = 'array'
     and jsonb_array_length(v_restrict) > 0
     and not (v_occ.class_type_id is not null
              and jsonb_exists(v_restrict, v_occ.class_type_id::text)) then
    return jsonb_build_object('ok', false, 'reason', 'class_type_not_allowed');
  end if;

  -- Exactly group_size - 1 guest emails (the host is seat one).
  v_emails := coalesce(p_emails, '{}');
  if coalesce(array_length(v_emails, 1), 0) is distinct from (gp.group_size - 1) then
    return jsonb_build_object('ok', false, 'reason', 'wrong_email_count',
                              'expected', gp.group_size - 1);
  end if;

  -- Capacity for the WHOLE group, under the lock (held waitlist seats excluded).
  -- Checked once here; all inserts then run in this one transaction, so the
  -- group is all booked or (on any raise / short seats) none.
  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < gp.group_size then
    return jsonb_build_object('ok', false, 'reason', 'class_full',
                              'free', v_free, 'need', gp.group_size);
  end if;

  select * into v_studio from studios where id = gp.studio_id;

  -- PASS ONE — validate and resolve EVERY seat with NO writes, so any refusal
  -- (a plpgsql `return` does NOT roll back) leaves nothing behind. The host is
  -- seat one; refuse if they already hold a live seat on this class.
  if exists (select 1 from bookings where occurrence_id = p_occurrence_id
              and member_id = v_host.id
              and status in ('booked','waitlisted','attended','no_show','pending_payment')) then
    return jsonb_build_object('ok', false, 'reason', 'host_already_booked');
  end if;

  foreach v_e in array v_emails loop
    v_norm := lower(btrim(v_e));
    if v_norm = '' then return jsonb_build_object('ok', false, 'reason', 'blank_email'); end if;
    if v_norm = lower(btrim(coalesce(v_host.email, ''))) then
      return jsonb_build_object('ok', false, 'reason', 'email_is_host', 'email', v_e);
    end if;
    if v_norm = any (v_seen) then
      return jsonb_build_object('ok', false, 'reason', 'duplicate_email', 'email', v_e);
    end if;
    v_seen := v_seen || v_norm;

    select * into v_mem from members where studio_id = gp.studio_id and lower(email) = v_norm;
    if found then
      -- An existing member already booked on THIS class is refused, by name.
      if exists (select 1 from bookings where occurrence_id = p_occurrence_id
                  and member_id = v_mem.id
                  and status in ('booked','waitlisted','attended','no_show','pending_payment')) then
        return jsonb_build_object('ok', false, 'reason', 'already_booked', 'email', v_e);
      end if;
      v_mids := v_mids || v_mem.id; v_new_flags := v_new_flags || false;
      v_names := v_names || coalesce(nullif(v_mem.first_name, ''), btrim(v_e));
    else
      v_mids := v_mids || null::uuid; v_new_flags := v_new_flags || true;
      v_names := v_names || btrim(v_e);
    end if;
  end loop;

  -- PASS TWO — everything validated, now write (all in this one transaction).
  -- SEAT ONE: the host.
  insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source)
  values (gp.studio_id, p_occurrence_id, v_host.id, 'booked',
          (case when v_is_staff then 'front_desk' else 'member' end)::booking_source, 'group')
  returning id into v_bk;
  insert into group_bookings (studio_id, group_purchase_id, booking_id, member_id, is_host)
  values (gp.studio_id, gp.id, v_bk, v_host.id, true);

  for i in 1 .. coalesce(array_length(v_emails, 1), 0) loop
    v_e := v_emails[i];
    if v_new_flags[i] then
      -- A non-member becomes a lead. No guest_passes row — the group seat never
      -- touches the free-first once-ever key, so the guest keeps their free
      -- first class and guest pass.
      insert into members (studio_id, first_name, last_name, email, status, source)
      values (gp.studio_id, 'Guest', '—', btrim(v_e), 'lead', 'group')
      returning id into v_mid;
    else
      v_mid := v_mids[i];
    end if;

    insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source)
    values (gp.studio_id, p_occurrence_id, v_mid, 'booked',
            (case when v_is_staff then 'front_desk' else 'member' end)::booking_source, 'group')
    returning id into v_bk;
    insert into group_bookings (studio_id, group_purchase_id, booking_id, member_id, is_host)
    values (gp.studio_id, gp.id, v_bk, v_mid, false);

    -- The existing guest invite (claim + waiver) for a new lead.
    if v_new_flags[i] then
      v_token := encode(gen_random_bytes(24), 'hex');
      insert into member_invites (studio_id, member_id, email, token_hash, expires_at, created_by)
      values (gp.studio_id, v_mid, btrim(v_e),
              encode(digest(v_token, 'sha256'), 'hex'), now() + interval '14 days', v_actor);
      v_url := 'https://' || v_studio.slug || '.'
               || coalesce(notification_setting('member_app_domain'), 'studiior.app')
               || '/claim/' || v_token;
      perform queue_notification(gp.studio_id, v_mid, 'guest_invite',
        jsonb_build_object('claim_url', v_url, 'host_name', v_host.first_name,
                           'class_name', v_occ.name),
        'guest_invite:group:' || gp.id || ':' || v_mid);
    end if;
  end loop;

  update class_occurrences set booked_count = booked_count + gp.group_size
   where id = p_occurrence_id;
  update group_purchases set status = 'booked', occurrence_id = p_occurrence_id, booked_at = now()
   where id = gp.id;

  -- A group seat may complete a flex/free-first confirm total (Decision 30).
  perform confirm_provisional_seats_run(p_occurrence_id);

  return jsonb_build_object('ok', true, 'group_purchase_id', gp.id,
    'occurrence_id', p_occurrence_id, 'seats', gp.group_size, 'guests', to_jsonb(v_names));
end $function$;

-- ---------------------------------------------------------------------------
-- add_walk_in
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.add_walk_in(p_occurrence uuid, p_name text, p_email text, p_mobile text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_scope   text;
  v_occ     class_occurrences%rowtype;
  v_set     studio_settings%rowtype;
  v_ser     class_series%rowtype;
  v_s       studios%rowtype;
  v_tz      text;
  v_today   date;
  v_email   text;
  v_key     text;
  v_member  members%rowtype;
  v_new     boolean := false;
  v_first   text;
  v_last    text;
  v_token   text;
  v_claim   text;
  v_elig    jsonb;
  v_cfg_tier guarantee_tier;
  v_open    boolean;
  v_free    int;
  v_seat    text;
  v_booking uuid;
  v_due     int := null;
  -- plan pick (book_class §2.2)
  v_cand    record;
  v_covers  boolean;
  v_pay     payment_source;
  v_membership uuid;
  v_consume boolean := false;
  v_balance int;
  v_ledger  uuid;
  -- booked elsewhere / alternatives
  v_other   record;
  v_alts    jsonb;
  v_class_when text;
  v_ci      jsonb;
  v_checked boolean := false;
  v_ci_reason text := null;
begin
  v_scope := instructor_scope(p_occurrence);
  if v_scope is not null then
    return jsonb_build_object('ok', false, 'reason', v_scope);
  end if;

  select * into v_occ from class_occurrences where id = p_occurrence for update;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select * into v_s   from studios where id = v_occ.studio_id;
  v_tz := v_s.timezone;
  v_today := (now() at time zone v_tz)::date;

  if v_occ.status <> 'scheduled' then
    return jsonb_build_object('ok', false, 'reason', 'class is not open for booking');
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'reason', 'a valid email is needed');
  end if;
  if coalesce(btrim(p_name), '') = '' then
    return jsonb_build_object('ok', false, 'reason', 'a name is needed');
  end if;
  v_key := normalize_email_key(v_email);

  -- Match by normalized email in this studio, else create an unclaimed member.
  select * into v_member from members
   where studio_id = v_occ.studio_id and normalize_email_key(email) = v_key
   order by created_at limit 1;

  if not found then
    v_first := split_part(btrim(p_name), ' ', 1);
    v_last  := btrim(substr(btrim(p_name), length(v_first) + 1));
    insert into members (studio_id, first_name, last_name, email, phone, source, status)
    values (v_occ.studio_id, v_first, v_last, v_email, nullif(btrim(coalesce(p_mobile,'')), ''),
            'front_desk', 'active')
    returning * into v_member;
    v_new := true;

    -- Mint the invite token the way create_member_invite does, WITHOUT sending
    -- member_invite (walk_in_welcome carries the claim link instead). Inlined
    -- because create_member_invite guards is_desk_up and the caller is an
    -- instructor.
    v_token := encode(gen_random_bytes(24), 'hex');
    delete from member_invites where member_id = v_member.id and accepted_at is null;
    insert into member_invites (studio_id, member_id, email, token_hash, expires_at, created_by)
    values (v_occ.studio_id, v_member.id, v_email,
            encode(digest(v_token, 'sha256'), 'hex'), now() + make_interval(days => 14), auth.uid());
    v_claim := 'https://' || v_s.slug || '.'
               || coalesce(notification_setting('member_app_domain'), 'studiior.app')
               || '/claim/' || v_token;
  end if;

  -- Already in this class?
  if exists (select 1 from bookings
              where occurrence_id = p_occurrence and member_id = v_member.id
                and status in ('booked','attended','pending_payment','waitlisted')) then
    return jsonb_build_object('ok', false, 'reason', 'member already has a seat in this class');
  end if;

  -- A live booking for ANOTHER class today → offer Move here, do not book.
  select b.id as booking_id, o2.name as class_name, o2.starts_at
    into v_other
    from bookings b join class_occurrences o2 on o2.id = b.occurrence_id
   where b.member_id = v_member.id and b.studio_id = v_occ.studio_id
     and b.occurrence_id <> p_occurrence
     and b.status in ('booked','attended')
     and (o2.starts_at at time zone v_tz)::date = v_today
   order by o2.starts_at limit 1;
  if found then
    return jsonb_build_object('ok', false, 'reason', 'booked elsewhere today',
      'booking_id', v_other.booking_id, 'class_name', v_other.class_name,
      'when', fmt_clock(v_other.starts_at, v_tz, coalesce(v_set.time_format,'24h')),
      'member_id', v_member.id, 'new_member', v_new);
  end if;

  -- Capacity.
  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence) - occurrence_seats_held(p_occurrence);
  if v_free < 1 then
    select jsonb_agg(jsonb_build_object(
             'occurrence_id', x.id, 'name', x.name, 'start', x.starts_at,
             'seats_left', x.capacity - occurrence_seats_taken(x.id) - occurrence_seats_held(x.id))
             order by x.starts_at)
      into v_alts
      from (select o3.* from class_occurrences o3
             where o3.studio_id = v_occ.studio_id and o3.status = 'scheduled'
               and o3.id <> p_occurrence
               and o3.starts_at > now()
               and (o3.starts_at at time zone v_tz)::date between v_today and v_today + 1
               and month_published(o3.studio_id, o3.starts_at)
               and (not studio_hides_unstaffed(o3.studio_id) or o3.staffing = 'assigned'
                    or class_open_without_coach(o3.studio_id, o3.starts_at, o3.booked_count))
               and o3.capacity - occurrence_seats_taken(o3.id) - occurrence_seats_held(o3.id) > 0
             order by o3.starts_at limit 3) x;
    return jsonb_build_object('ok', false, 'reason', 'class is full',
      'alternatives', coalesce(v_alts, '[]'::jsonb), 'member_id', v_member.id, 'new_member', v_new);
  end if;

  -- ---- seat kind: free first class, else a covering plan, else drop-in -------
  if v_occ.series_id is not null then select * into v_ser from class_series where id = v_occ.series_id; end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier, case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier, case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  -- The class is open to first-timers iff book_first_free's gates pass.
  v_open := coalesce(v_set.free_first_class_enabled, false)
    and v_occ.free_first_override is distinct from 'closed'
    and (coalesce(v_occ.free_first_override = 'open', false)
         or ((not coalesce(v_set.free_first_core_only, false) or v_cfg_tier = 'core')
             and (v_occ.series_id is null or coalesce(v_ser.free_first_allowed, true))))
    and not (not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence))
    and not (v_set.free_first_seats_per_class is not null
             and (select count(*) from bookings b
                   where b.occurrence_id = p_occurrence and b.status = 'booked'
                     and b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp
                                  where gp.guest_booking_id = b.id and gp.host_member_id is null))
                 >= v_set.free_first_seats_per_class);

  v_elig := free_first_eligibility_run(v_occ.studio_id, v_member.id);

  if v_new then perform set_config('studiior.suppress_booking_email', '1', true); end if;

  if (v_elig ->> 'ok')::boolean and v_open then
    -- A comp free-first seat, written as book_first_free writes it. A walk-in is
    -- checked in at once, so the seat is CONFIRMED (non-provisional).
    v_seat := 'free_first';
    perform set_config('studiior.free_first', '1', true);
    insert into bookings (studio_id, occurrence_id, member_id, status, source,
                          payment_source, provisional, confirmed_at)
    values (v_occ.studio_id, p_occurrence, v_member.id, 'booked', 'front_desk', 'comp', false, now())
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence;
    insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                              occurrence_id, guest_booking_id, status, waiver_signed_at)
    values (v_occ.studio_id, null, v_member.id, lower(btrim(v_member.email)),
            p_occurrence, v_booking,
            case when v_member.waiver_signed_at is not null then 'confirmed' else 'invited' end,
            v_member.waiver_signed_at)
    on conflict (studio_id, normalize_email_key(guest_email)) do update
      set host_member_id   = excluded.host_member_id,
          guest_member_id  = excluded.guest_member_id,
          occurrence_id    = excluded.occurrence_id,
          guest_booking_id = excluded.guest_booking_id,
          status           = excluded.status,
          waiver_signed_at = excluded.waiver_signed_at;
    perform confirm_provisional_seats_run(p_occurrence);
  else
    -- A covering plan with credit (book_class §2.2 pick), else an unpaid drop-in.
    for v_cand in
      select ms.id, ms.credits_remaining, mp.restrictions,
             case when mp.type = 'recurring' and mp.credits_per_period is null and ms.credits_remaining is null then 1
                  when mp.type = 'recurring' and coalesce(ms.credits_remaining,0) > 0 then 2
                  when mp.type in ('class_pack','drop_in','trial') and coalesce(ms.credits_remaining,0) > 0 then 3
                  else 99 end as priority
        from memberships ms join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = v_member.id and ms.studio_id = v_occ.studio_id
         and (ms.status in ('active','trialing')
              or (ms.status = 'past_due'
                  -- Decision 131: after the third failed automatic charge, no grace.
                  and ms.renewal_blocked_at is null
                  and now() < coalesce(ms.current_period_end, now()) + make_interval(days => v_set.payment_grace_days)))
         and not (ms.freeze_start is not null and ms.freeze_end is not null and v_today between ms.freeze_start and ms.freeze_end)
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority, ms.expires_on asc nulls last, ms.created_at asc
    loop
      exit when v_cand.priority = 99;
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids', v_occ.class_type_id::text));
      if not v_covers then continue; end if;
      v_pay        := case when v_cand.priority in (1,2) then 'membership'::payment_source else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2,3);
      exit;
    end loop;

    if v_pay is null then
      v_pay := 'drop_in';
      v_seat := 'drop_in';
      select price_cents into v_due from membership_plans
       where studio_id = v_occ.studio_id and type = 'drop_in'
         and visibility = 'public' and status = 'active'
       order by price_cents asc limit 1;
    else
      v_seat := 'plan';
    end if;

    insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source, membership_id)
    values (v_occ.studio_id, p_occurrence, v_member.id, 'booked', 'front_desk', v_pay,
            case when v_pay in ('membership','class_pack') then v_membership end)
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence;

    if v_consume then
      select coalesce(sum(delta), 0) into v_balance from credit_ledger
       where studio_id = v_occ.studio_id and member_id = v_member.id;
      insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                 booking_id, balance_after, expires_at, actor_user_id)
      select v_occ.studio_id, v_member.id, v_membership, -1, 'booking', v_booking, v_balance - 1,
             case when ms.expires_on is not null then (ms.expires_on + 1)::timestamp at time zone v_tz end,
             auth.uid()
        from memberships ms where ms.id = v_membership
      returning id into v_ledger;
      update memberships set credits_remaining = credits_remaining - 1 where id = v_membership;
      update bookings set credit_entry_id = v_ledger where id = v_booking;
    end if;
  end if;

  -- Checked in at once (method 'instructor'). The §8 window + waiver triggers
  -- fire; if they refuse (window shut, waiver unsigned) the seat stands and the
  -- result says it was not checked in.
  begin
    v_ci := record_check_in(v_booking, 'instructor');
    v_checked := coalesce((v_ci ->> 'ok')::boolean, false);
    if not v_checked then v_ci_reason := v_ci ->> 'reason'; end if;
  exception when others then
    v_checked := false; v_ci_reason := 'check-in not available yet';
  end;

  -- Email. A new member → one combined walk_in_welcome (the booking email was
  -- suppressed above). An existing member → the normal booking email from the
  -- insert trigger; nothing extra here.
  if v_new then
    v_class_when := to_char(v_occ.starts_at at time zone v_tz, 'FMDay FMDD FMMonth, ')
                    || fmt_clock(v_occ.starts_at, v_tz, coalesce(v_set.time_format,'24h'));
    perform queue_notification(v_occ.studio_id, v_member.id, 'walk_in_welcome',
      jsonb_build_object('claim_url', v_claim, 'class_name', v_occ.name,
        'class_when', v_class_when,
        'due_line', case when v_seat = 'drop_in' and v_due is not null
                         then 'Pay ' || fmt_money(v_due, v_s.currency) || ' at the desk today.' else '' end),
      'walk_in_welcome:' || v_booking);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'member_id', v_member.id,
    'seat', v_seat, 'due_cents', v_due, 'new_member', v_new,
    'checked_in', v_checked, 'checkin_reason', v_ci_reason);
end $function$;

-- ---------------------------------------------------------------------------
-- member_class_sheet
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.member_class_sheet(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  o class_occurrences%rowtype;
  v_member members%rowtype;
  v_slug text;
  v_staff boolean;
  v_desk boolean;
  v_mstudio boolean;
  v_live boolean;
  v_visible boolean;
  v_boot jsonb;
  v_booking jsonb;
  v_n int;
  v_elig jsonb;
  v_group jsonb;
  v_guests int := 0;
begin
  if v_uid is null then return null; end if;
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return null; end if;

  select * into v_member from members
   where user_id = v_uid and studio_id = o.studio_id and deleted_at is null
   order by created_at limit 1;
  if not found then return null; end if;

  v_staff   := o.studio_id in (select auth_staff_studios());
  v_desk    := o.studio_id in (select auth_desk_studios());
  v_mstudio := o.studio_id in (select auth_member_studios());
  v_live    := o.studio_id in (select auth_member_live_studios());

  v_visible :=
       (v_mstudio and o.status = 'scheduled' and month_published(o.studio_id, o.starts_at)
          and (o.staffing = 'assigned' or not studio_hides_unstaffed(o.studio_id)
               or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))
          and not o.hidden_from_members)
    or exists (select 1 from bookings b where b.occurrence_id = o.id and b.member_id in (select auth_member_ids()))
    or exists (select 1 from check_ins c where c.occurrence_id = o.id and c.member_id in (select auth_member_ids()))
    or (v_staff and (v_desk or month_published(o.studio_id, o.starts_at)))
    or o.studio_id in (select auth_manager_studios());
  if not coalesce(v_visible, false) then return null; end if;

  select slug into v_slug from studios where id = o.studio_id;
  select to_jsonb(b) into v_boot from member_bootstrap(v_slug) b limit 1;

  -- The booking: maybeSingle semantics (two rows read as none).
  select count(*) into v_n from bookings
   where member_id = v_member.id and occurrence_id = o.id
     and status in ('booked', 'waitlisted', 'attended', 'no_show');
  if v_n = 1 then
    select jsonb_build_object('id', id, 'status', status, 'waitlist_position', waitlist_position,
             'provisional', provisional, 'payment_source', payment_source, 'credit_entry_id', credit_entry_id)
      into v_booking from bookings
     where member_id = v_member.id and occurrence_id = o.id
       and status in ('booked', 'waitlisted', 'attended', 'no_show');
  end if;

  if coalesce((v_boot->>'guest_passes_enabled')::boolean, false) then
    select count(*) into v_guests from guest_passes
     where host_member_id = v_member.id and status in ('invited', 'confirmed');
  end if;

  if coalesce((select free_first_class_enabled from studio_settings where studio_id = o.studio_id), false)
     and not exists (select 1 from bookings b where b.member_id = v_member.id and b.studio_id = o.studio_id
                       and b.status in ('booked', 'waitlisted', 'attended', 'no_show', 'pending_payment')) then
    v_elig := free_first_eligibility_run(o.studio_id, v_member.id, null);
  else
    v_elig := jsonb_build_object('ok', false, 'reason', 'skipped');
  end if;

  if exists (select 1 from group_bookings where member_id = v_member.id) then
    select jsonb_build_object('is_host', gb.is_host, 'group_purchases', jsonb_build_object(
             'id', gp.id, 'occurrence_id', gp.occurrence_id,
             'members', (select jsonb_build_object('first_name', hm.first_name) from members hm
                          where hm.id = gp.host_member_id
                            and (hm.user_id = v_uid or hm.studio_id in (select auth_staff_studios()))),
             'membership_plans', (select jsonb_build_object('name', mp.name) from membership_plans mp
                          where mp.id = gp.plan_id
                            and ((mp.studio_id in (select auth_member_studios()) and mp.visibility = 'public')
                              or exists (select 1 from memberships ms where ms.plan_id = mp.id
                                           and ms.member_id in (select auth_member_ids()))
                              or (mp.studio_id in (select auth_staff_studios())
                                  and auth_role_in(mp.studio_id) <> 'instructor')))))
      into v_group
      from group_bookings gb
      join group_purchases gp on gp.id = gb.group_purchase_id
     where gb.member_id = v_member.id and gp.occurrence_id = o.id
       and (gp.host_member_id in (select auth_member_ids()) or gp.studio_id in (select auth_desk_studios()))
     limit 1;
  end if;

  return jsonb_build_object(
    'occ', jsonb_build_object(
      'id', o.id, 'studio_id', o.studio_id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
      'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
      'status', o.status, 'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
      -- Decision 139 (3): no coach yet in a month opened early. Carries the studio's
      -- name, whose initials stand in for the coach photo; null otherwise.
      'coach_tba_name', case when o.instructor_id is null and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)
                             then (select s2.name from studios s2 where s2.id = o.studio_id) end,
      'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'is_private', o.is_private,
      'rooms', (select jsonb_build_object('name', r.name) from rooms r where r.id = o.room_id
                  and (v_staff or (v_mstudio and r.status <> 'archived'))),
      'instructors', (select jsonb_build_object('display_name', i.display_name, 'bio', i.bio,
                        'avatar_url', i.avatar_url, 'certifications', i.certifications)
                        from instructors i where i.id = o.instructor_id
                         and (v_staff or (v_mstudio and i.status <> 'archived'))),
      'class_series', (select jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex)
                         from class_series cs where cs.id = o.series_id and (v_staff or v_live)),
      'locations', (select jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
                      'self_checkin_requires_location', l.self_checkin_requires_location)
                      from locations l where l.id = o.location_id and (v_staff or v_mstudio))),
    'type', (select jsonb_build_object('name', ct.name, 'description', ct.description, 'image_url', ct.image_url,
                     'image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y)
               from class_types ct where ct.id = o.class_type_id
                and (v_staff or (v_mstudio and ct.status <> 'archived'))),
    'booking', v_booking,
    'active_guests', v_guests,
    -- Decision 90 (b): Bring a friend, one invite per active paid package.
    'friend_invite', friend_invite_card_run(v_member.id),
    'elig', v_elig,
    'free_count', (select count(*) from guest_passes
                    where guest_member_id = v_member.id and occurrence_id = o.id and host_member_id is null),
    'pend', (select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) from flex_deadline_for_run(o.id) d),
    'checkin', (select jsonb_build_object('checked_in_at', c.checked_in_at) from check_ins c
                 where c.member_id = v_member.id and c.occurrence_id = o.id
                 order by c.checked_in_at desc limit 1),
    'paid_count', (select count(*) from payments p join bookings b on b.id = p.booking_id
                    where p.member_id = v_member.id and b.occurrence_id = o.id
                      and p.status in ('succeeded', 'partially_refunded')),
    'group', v_group,
    'cover', member_covers_occurrence(o.id),
    'held_dup', (select case when count(*) = 1 then jsonb_build_object('hold_until', max(hold_until)) end
                   from bookings where member_id = v_member.id and occurrence_id = o.id
                    and status = 'pending_payment' and hold_reason = 'free_class_duplicate'),
    'pend_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                    from member_pending_bookings(o.studio_id) x where x.occurrence_id = o.id),
    'due_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                   from member_reservation_dues(o.studio_id) x where x.occurrence_id = o.id),
    'flex_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                    from member_flex_states(o.studio_id, '-infinity', 'infinity', o.id) x),
    'waiver', current_waiver(o.studio_id),
    'boot', v_boot,
    'member_id', v_member.id);
end $function$;

-- ---------------------------------------------------------------------------
-- member_next_class_day
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.member_next_class_day(p_studio_id uuid, p_from date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_from date; v_next date; v_n int;
begin
  if not exists (select 1 from members where studio_id = p_studio_id and user_id = auth.uid()) then
    raise exception 'not a member here' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_from := coalesce(p_from, (now() at time zone v_tz)::date);

  select min((o.starts_at at time zone v_tz)::date) into v_next
    from class_occurrences o
   where o.studio_id = p_studio_id and o.status = 'scheduled' and not o.hidden_from_members
     and (o.starts_at at time zone v_tz)::date > v_from
     and month_published(o.studio_id, o.starts_at)
     and (o.staffing = 'assigned' or not studio_hides_unstaffed(o.studio_id)
          or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count));
  if v_next is null then return null; end if;

  select count(*) into v_n from class_occurrences o
   where o.studio_id = p_studio_id and o.status = 'scheduled' and not o.hidden_from_members
     and (o.starts_at at time zone v_tz)::date = v_next
     and month_published(o.studio_id, o.starts_at)
     and (o.staffing = 'assigned' or not studio_hides_unstaffed(o.studio_id)
          or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count));

  return jsonb_build_object('date', v_next, 'count', v_n);
end $function$;

-- ---------------------------------------------------------------------------
-- public_schedule
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.public_schedule(p_slug text, p_days integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio   studios%rowtype;
  v_tz       text;
  v_window   int;
  v_days     int;
  v_from     timestamptz;
  v_to       timestamptz;
  v_cached   jsonb;
  v_payload  jsonb;
  v_classes  jsonb;
  v_state    text;
  v_next_pub timestamptz;
  v_next_any timestamptz;
  v_next_from text;
  v_limit    int := 40;   -- the fallback's "next N classes" cap (bounded for anon)
  v_name_mode text;
  v_fmt text;
  v_guar boolean;         -- 22c: does the studio run guarantees (drives the embed tint)
  v_gift boolean;
  v_priv boolean;         -- 116(c): the embed links to the private sessions page         -- 110(a): the embed links to the gift page when gift cards are on
begin
  select * into v_studio from studios where slug = lower(p_slug) and status = 'active';
  if not found then
    return jsonb_build_object('found', false);
  end if;
  v_tz := v_studio.timezone;

  select coalesce(booking_window_days, 30) into v_window
    from studio_settings where studio_id = v_studio.id;
  v_window := coalesce(v_window, 30);
  select coalesce(public_instructor_name, 'first') into v_name_mode
    from studio_settings where studio_id = v_studio.id;
  v_name_mode := coalesce(v_name_mode, 'first');
  select coalesce(time_format, '24h') into v_fmt
    from studio_settings where studio_id = v_studio.id;
  v_fmt := coalesce(v_fmt, '24h');
  select coalesce(guarantees_enabled, false) into v_guar
    from studio_settings where studio_id = v_studio.id;
  v_guar := coalesce(v_guar, false);
  select coalesce(gift_enabled, false) into v_gift
    from studio_settings where studio_id = v_studio.id;
  v_gift := coalesce(v_gift, false);
  select coalesce(private_sessions_enabled, false) into v_priv
    from studio_settings where studio_id = v_studio.id;
  v_priv := coalesce(v_priv, false);
  v_days := least(greatest(coalesce(p_days, v_window), 1), v_window);

  select payload into v_cached
    from public_schedule_cache
   where slug = v_studio.slug and days = v_days
     and computed_at > now() - interval '5 minutes';
  if v_cached is not null then
    return v_cached;
  end if;

  v_from := (date_trunc('day', now() at time zone v_tz)) at time zone v_tz;
  v_to   := (date_trunc('day', now() at time zone v_tz) + make_interval(days => v_days)) at time zone v_tz;

  if exists (
    select 1 from class_occurrences o
     where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
       and o.starts_at >= v_from and o.starts_at < v_to
       and month_published(v_studio.id, o.starts_at)
       and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id)
            or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))
  ) then
    v_state := 'in_window';
  else
    select min(o.starts_at) into v_next_pub
      from class_occurrences o
     where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
       and o.starts_at >= v_to
       and month_published(v_studio.id, o.starts_at)
       and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id)
            or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count));
    if v_next_pub is not null then
      v_state    := 'upcoming';
      v_next_from := to_char(v_next_pub at time zone v_tz, 'YYYY-MM-DD');
    else
      select min(o.starts_at) into v_next_any
        from class_occurrences o
       where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
         and o.starts_at >= v_from;
      if v_next_any is not null then
        v_state    := 'unpublished';
        v_next_from := to_char(v_next_any at time zone v_tz, 'YYYY-MM-DD');
      else
        v_state := 'empty';
      end if;
    end if;
  end if;

  if v_state in ('in_window', 'upcoming') then
    select coalesce(jsonb_agg(c order by c.starts_at), '[]'::jsonb) into v_classes
    from (
      select
        o.id,
        to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD')            as date,
        to_char(o.starts_at at time zone v_tz, 'HH24:MI')              as time,
        o.starts_at,
        ct.duration_minutes,
        ct.name                                                        as class_name,
        ct.description,
        ct.color,
        -- Decision 22(c): the effective tier, resolved the same way the member
        -- Book tab and occurrence_guarantee_run do (occurrence first, then the
        -- series, then core). The embed draws core and always with the tint and
        -- the "Always runs" chip; flex is plain.
        case when not v_guar then null
          else case
            when o.guarantee_tier is not null then o.guarantee_tier::text
            when o.flex then 'flex'
            when cs.guarantee_tier is not null then cs.guarantee_tier::text
            when cs.flex then 'flex'
            else 'core'
          end
        end                                                            as tier,
        case when o.instructor_id is null then null
             when v_name_mode = 'full' then i.display_name
             else split_part(i.display_name, ' ', 1) end              as instructor_first_name,
        i.avatar_url                                                   as instructor_avatar_url,
        -- Decision 139 (3): no coach yet, so the embed says "Coach to be announced".
        (o.instructor_id is null
         and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))  as coach_tba,
        r.name                                                         as room,
        o.capacity,
        greatest(o.capacity - o.booked_count, 0)                       as spaces_left,
        -- Decision 22(f): the flex state for the chip (null when not flex).
        case when (fs ->> 'flex')::boolean then (fs ->> 'paid_count')::int end       as paid_count,
        case when (fs ->> 'flex')::boolean then (fs ->> 'min_bookings')::int end     as min_bookings,
        case when (fs ->> 'flex')::boolean then (fs ->> 'reached_minimum')::boolean end as reached_minimum,
        case when (fs ->> 'flex')::boolean then (fs ->> 'committed')::boolean end    as committed,
        case when (fs ->> 'flex')::boolean then fs ->> 'book_by' end                  as book_by,
        coalesce((fs ->> 'flex')::boolean, false)                     as flex,
        (o.booked_count >= o.capacity)                                 as full,
        -- Decision 22 (h): the member chip, the same words and tone the app
        -- draws (lib/flex-state.mjs memberClassChip, mirrored by member_chip).
        chx.chip ->> 'label'                                           as chip,
        chx.chip ->> 'tone'                                            as chip_tone,
        'https://' || v_studio.slug || '.studiior.app/class/' || o.id  as book_url
      from class_occurrences o
      join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join instructors i on i.id = o.instructor_id
      left join rooms r on r.id = o.room_id
      cross join lateral (select occurrence_flex_state_run(o.id) as fs offset 0) fsx
      cross join lateral (select member_chip(
          case when (fs ->> 'flex')::boolean then 'flex'
               when not v_guar then null
               else case
                 when o.guarantee_tier is not null then o.guarantee_tier::text
                 when o.flex then 'flex'
                 when cs.guarantee_tier is not null then cs.guarantee_tier::text
                 when cs.flex then 'flex'
                 else 'core'
               end
          end,
          coalesce((fs ->> 'paid_count')::int, 0),
          coalesce((fs ->> 'min_bookings')::int, 0),
          coalesce((fs ->> 'reached_minimum')::boolean, false),
          coalesce((fs ->> 'committed')::boolean, false),
          greatest(o.capacity - o.booked_count - occurrence_seats_held(o.id, null), 0),
          fs ->> 'book_by') as chip offset 0) chx
      where o.studio_id = v_studio.id
        and o.status = 'scheduled' and not o.hidden_from_members
        and o.starts_at >= v_from
        and (v_state = 'upcoming' or o.starts_at < v_to)
        and month_published(v_studio.id, o.starts_at)
        and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id)
            or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))
      order by o.starts_at
      limit case when v_state = 'upcoming' then v_limit else null end
    ) c;
  else
    v_classes := '[]'::jsonb;
  end if;

  v_payload := jsonb_build_object(
    'found', true,
    'state', v_state,
    'next_from', v_next_from,
    'window_days', v_days,
    'generated_at', now(),
    'studio', jsonb_build_object(
      'name',               v_studio.name,
      'slug',               v_studio.slug,
      'timezone',           v_tz,
      'accent_color',       v_studio.accent_color,
      'theme_preset',       v_studio.theme_preset,
      'logo_url',           v_studio.logo_url,
      'app_origin',         'https://' || v_studio.slug || '.studiior.app',
      'time_format',        v_fmt,
      'guarantees_enabled', v_guar,
      'gift_enabled',       v_gift,
      'gift_url',           case when v_gift then 'https://' || v_studio.slug || '.studiior.app/gift' end,
      'private_enabled',    v_priv,
      'private_url',        case when v_priv then 'https://' || v_studio.slug || '.studiior.app/book/private' end
    ),
    'classes', v_classes
  );

  insert into public_schedule_cache (slug, days, payload, computed_at)
  values (v_studio.slug, v_days, v_payload, now())
  on conflict (slug, days) do update
    set payload = excluded.payload, computed_at = excluded.computed_at;

  return v_payload;
end $function$;

-- ---------------------------------------------------------------------------
-- member_flex_states
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.member_flex_states(p_studio_id uuid, p_from timestamp with time zone, p_to timestamp with time zone, p_occurrence_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(occurrence_id uuid, paid_count integer, min_bookings integer, reached_minimum boolean, committed boolean, book_by text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; v_flex boolean; v_min int; v_hides boolean; v_tz text; v_fmt text;
begin
  select id into v_member from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null;
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select coalesce(s.flex_enabled, false), s.flex_min_bookings into v_flex, v_min
    from studio_settings s where s.studio_id = p_studio_id;
  if not coalesce(v_flex, false) then return; end if;
  v_hides := coalesce(studio_hides_unstaffed(p_studio_id), false);
  -- Decision 126 (b): the studio's zone and clock format, read once.
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  v_fmt := coalesce((select ss.time_format from studio_settings ss
                      where ss.studio_id = p_studio_id), '24h');
  return query
    with cand as (
      select o.id, o.held_open_until, o.committed_at, o.minimum_bookings,
             ser.minimum_bookings as ser_min, o.flex_reached_minimum_at,
             o.starts_at, date_trunc('month', o.starts_at at time zone v_tz) as m
        from class_occurrences o
        left join class_series ser on ser.id = o.series_id
       where o.studio_id = p_studio_id
         and o.starts_at >= p_from and o.starts_at < p_to
         and o.status = 'scheduled'
         and not o.hidden_from_members
         and not coalesce(o.is_private, false)
         and coalesce(o.guarantee_tier,
                      case when o.flex then 'flex'::guarantee_tier end,
                      ser.guarantee_tier,
                      case when ser.flex then 'flex'::guarantee_tier end,
                      'core'::guarantee_tier) = 'flex'
         and (o.staffing = 'assigned' or not v_hides
              or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)
              or exists (select 1 from bookings bm
                          where bm.occurrence_id = o.id and bm.member_id = v_member
                            and bm.status <> 'cancelled'))
         and (p_occurrence_id is null or o.id = p_occurrence_id)),
    pm as (
      -- Decision 126 (b): month_published() once per month that has a class
      -- in range (the months come from the classes, so an open-ended window,
      -- the class sheet's -infinity to infinity, stays one month).
      select c.m, month_published(p_studio_id, min(c.starts_at)) as pub
        from cand c group by c.m),
    sel as (
      select c.* from cand c join pm on pm.m = c.m and pm.pub),
    paid as (
      -- Decision 126 (b): every class's paid count in one grouped read.
      select b.occurrence_id as occ, count(*)::int as n
        from bookings b
        join sel on sel.id = b.occurrence_id
       where b.status in ('booked','attended','no_show','pending_payment')
         -- Decision 133: a coach's join booking never counts.
         and not coalesce(b.is_join, false)
         and not (coalesce(b.payment_source = 'drop_in', false)
                  and not exists (select 1 from payments pmt
                                   where pmt.booking_id = b.id
                                     and pmt.status in ('succeeded','partially_refunded')))
       group by b.occurrence_id)
    select sel.id,
           coalesce(paid.n, 0),
           -- Decision 129: a held-open class's minimum is 1.
           case when sel.held_open_until is not null and sel.committed_at is null then 1
                else coalesce(sel.minimum_bookings, sel.ser_min, v_min, 1) end,
           sel.flex_reached_minimum_at is not null, sel.committed_at is not null,
           -- Decision 129's book-by time (late_flex_book_by_run's expression),
           -- for every held-open class in this one statement.
           case when sel.held_open_until is not null and sel.committed_at is null
                then fmt_clock(sel.held_open_until, v_tz, v_fmt) end
      from sel
      left join paid on paid.occ = sel.id;
end $function$;

-- ---------------------------------------------------------------------------
-- book_window_occurrences
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.book_window_occurrences(p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS SETOF class_occurrences
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with staff as (select s from auth_staff_studios() s),
       desk  as (select s from auth_desk_studios() s),
       mgr   as (select s from auth_manager_studios() s),
       mem   as (select s from auth_member_studios() s),
       mids  as (select s from auth_member_ids() s),
       -- Every row any one of the four rules could pass: the caller's studios,
       -- or a class the caller's member rows booked or checked in to.
       cand as (
         select o.id, o.studio_id, o.starts_at,
                date_trunc('month', o.starts_at at time zone st.timezone) as m
           from class_occurrences o
           join studios st on st.id = o.studio_id
          where o.starts_at >= p_from and o.starts_at < p_to
            and (o.studio_id in (select s from staff)
                 or o.studio_id in (select s from mgr)
                 or o.studio_id in (select s from mem)
                 or exists (select 1 from bookings b
                             where b.occurrence_id = o.id and b.member_id in (select s from mids))
                 or exists (select 1 from check_ins c
                             where c.occurrence_id = o.id and c.member_id in (select s from mids)))),
       -- month_published() once per studio and month (it reads only the month).
       months as (
         select c.studio_id, c.m, month_published(c.studio_id, min(c.starts_at)) as pub
           from cand c group by c.studio_id, c.m),
       -- studio_hides_unstaffed() once per studio. A null (no settings row)
       -- excludes an unstaffed class, exactly as NOT null does in occ_member_read.
       hides as (
         select d.studio_id, coalesce(studio_hides_unstaffed(d.studio_id), true) as hides
           from (select distinct studio_id from cand) d)
  select o.*
    from cand c
    join class_occurrences o on o.id = c.id
    join months mo on mo.studio_id = c.studio_id and mo.m = c.m
    join hides h on h.studio_id = c.studio_id
   where (o.studio_id in (select s from staff)
          and (o.studio_id in (select s from desk) or mo.pub))
      or (o.studio_id in (select s from mem)
          and o.status = 'scheduled' and mo.pub
          and (o.staffing = 'assigned' or not h.hides
               or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))
          and not o.hidden_from_members)
      or exists (select 1 from bookings b
                  where b.occurrence_id = o.id and b.member_id in (select s from mids))
      or exists (select 1 from check_ins c2
                  where c2.occurrence_id = o.id and c2.member_id in (select s from mids))
      or o.studio_id in (select s from mgr);
$function$;

-- ---------------------------------------------------------------------------
-- publish_month
-- ---------------------------------------------------------------------------
drop function public.publish_month(uuid, date);

CREATE FUNCTION public.publish_month(p_studio_id uuid, p_month date, p_open_early boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_facts jsonb; v_month date; v_tz text; v_name text; v_slug text;
  v_from timestamptz; v_to timestamptz;
  r record; v_user uuid; v_conf boolean; v_hours int; v_template text;
  n_notified int := 0; v_unreachable jsonb := '[]'::jsonb;
  v_early boolean := coalesce(p_open_early, false);
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers publish the timetable' using errcode = 'PT403';
  end if;
  if not publication_enabled(p_studio_id) then
    raise exception 'publication is not turned on for this studio'
      using errcode = 'PT409',
            hint = 'Turn it on under Settings first. Until then every month is already live.';
  end if;

  v_facts := month_publication_facts(p_studio_id, p_month);
  v_month := (v_facts ->> 'month')::date;

  if (v_facts ->> 'is_past')::boolean then
    raise exception '% has already ended and is on the record whatever anybody presses',
      v_facts ->> 'label' using errcode = 'PT409';
  end if;

  if (v_facts ->> 'published')::boolean then
    return v_facts || jsonb_build_object('ok', true, 'already_published', true,
                                         'notified', 0, 'unreachable', '[]'::jsonb);
  end if;

  select s.timezone, s.name, s.slug into v_tz, v_name, v_slug from studios s where s.id = p_studio_id;
  v_from := (v_month::timestamp) at time zone v_tz;
  v_to   := ((v_month + interval '1 month')::timestamp) at time zone v_tz;

  -- Decision 59: the version, and the cover-rule number.
  select coalesce(assignment_confirmations, false), coalesce(cover_escalation_hours, 4)
    into v_conf, v_hours from studio_settings where studio_id = p_studio_id;
  v_template := case when v_conf then 'month_roster' else 'month_roster_plain' end;

  -- Decision 139 (1): opened early, the coaches are told later.
  insert into schedule_publications (studio_id, month, published_by, classes, open_shifts, opened_early, coaches_told_at)
  values (p_studio_id, v_month, auth.uid(),
          (v_facts ->> 'classes')::int, (v_facts ->> 'open_shifts')::int, v_early, null);

  -- One roster per instructor with at least one class, their own classes only.
  -- Decision 139 (4): no roster while the coaches are not yet told.
  for r in select * from month_roster_lines(p_studio_id, v_month) where not v_early
  loop
    v_user := instructor_user_id(r.instructor_id);

    insert into roster_confirmations (studio_id, instructor_id, month, classes_at_notify, notified_at)
    values (p_studio_id, r.instructor_id, v_month, r.n, case when v_user is null then null else now() end)
    on conflict (studio_id, instructor_id, month) do update
       set classes_at_notify = excluded.classes_at_notify,
           notified_at = coalesce(roster_confirmations.notified_at, excluded.notified_at);

    if v_user is null then
      v_unreachable := v_unreachable || jsonb_build_object('instructor_id', r.instructor_id, 'name', r.display_name, 'classes', r.n);
      continue;
    end if;

    if queue_shift_notice(p_studio_id, v_user, v_template,
         jsonb_build_object(
           'instructor_name', r.display_name,
           'studio_name', v_name,
           'month', v_facts ->> 'label',
           'count', r.n,
           'plural', case when r.n = 1 then '' else 'es' end,
           'roster', r.lines,
           'roster_html', r.lines_html,
           'hours', v_hours,
           'instructor_id', r.instructor_id,
           'month_ym', to_char(v_month, 'YYYY-MM'),
           'href', 'https://' || v_slug || '.'
                   || coalesce(notification_setting('member_app_domain'), 'studiior.app')
                   || '/instructor/month?m=' || to_char(v_month, 'YYYY-MM')),
         -- One roster per month at publish, ever. A class added later is told
         -- about on its own; a deliberate re-send uses resend_month_roster.
         'month_roster:' || r.instructor_id || ':' || v_month) is not null
    then
      n_notified := n_notified + 1;
    end if;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'month.published', 'studios', p_studio_id,
          jsonb_build_object('month', v_month,
                             'classes', (v_facts ->> 'classes')::int,
                             'open_shifts', (v_facts ->> 'open_shifts')::int,
                             'notified', n_notified,
                             'unreachable', v_unreachable,
                             'opened_early', v_early));

  return month_publication_facts(p_studio_id, v_month)
         || jsonb_build_object('ok', true, 'already_published', false,
                               'notified', n_notified, 'unreachable', v_unreachable);
end $function$;

-- ---------------------------------------------------------------------------
-- resend_month_roster
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.resend_month_roster(p_studio_id uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_month date; v_tz text; v_name text; v_slug text; v_conf boolean; v_hours int;
  v_template text; r record; v_user uuid; n_sent int := 0;
  v_no_login jsonb := '[]'::jsonb; v_epoch text; v_first boolean := false;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers send the schedule' using errcode = 'PT403';
  end if;
  select s.timezone, s.name, s.slug into v_tz, v_name, v_slug from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_month := date_trunc('month', p_month)::date;
  if not month_published(p_studio_id, (v_month::timestamp) at time zone v_tz) then
    raise exception 'that month is not published yet' using errcode = 'PT409';
  end if;

  select coalesce(assignment_confirmations, false), coalesce(cover_escalation_hours, 4)
    into v_conf, v_hours from studio_settings where studio_id = p_studio_id;
  v_template := case when v_conf then 'month_roster' else 'month_roster_plain' end;
  -- Per-send key at microsecond precision, so the same month can go out again
  -- (the publish-time send stays keyed once-per-month) and two presses never
  -- collide on the dedupe key.
  v_epoch := to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
  -- Decision 139 (5): the first send of a month opened early is the telling.
  v_first := coalesce(month_coaches_pending(p_studio_id, (v_month::timestamp) at time zone v_tz), false);

  for r in select * from month_roster_lines(p_studio_id, v_month)
  loop
    v_user := instructor_user_id(r.instructor_id);
    if v_first then
      insert into roster_confirmations (studio_id, instructor_id, month, classes_at_notify, notified_at)
      values (p_studio_id, r.instructor_id, v_month, r.n, case when v_user is null then null else now() end)
      on conflict (studio_id, instructor_id, month) do update
         set classes_at_notify = excluded.classes_at_notify,
             notified_at = coalesce(roster_confirmations.notified_at, excluded.notified_at);
    end if;
    if v_user is null then
      v_no_login := v_no_login || jsonb_build_object('instructor_id', r.instructor_id, 'name', r.display_name);
      continue;
    end if;
    if queue_shift_notice(p_studio_id, v_user, v_template,
         jsonb_build_object(
           'instructor_name', r.display_name,
           'studio_name', v_name,
           'month', to_char(v_month, 'FMMonth YYYY'),
           'count', r.n,
           'plural', case when r.n = 1 then '' else 'es' end,
           'roster', r.lines,
           'roster_html', r.lines_html,
           'hours', v_hours,
           'instructor_id', r.instructor_id,
           'month_ym', to_char(v_month, 'YYYY-MM'),
           'href', 'https://' || v_slug || '.'
                   || coalesce(notification_setting('member_app_domain'), 'studiior.app')
                   || '/instructor/month?m=' || to_char(v_month, 'YYYY-MM')),
         'month_roster_resend:' || r.instructor_id || ':' || v_month || ':' || v_epoch) is not null
    then n_sent := n_sent + 1; end if;
  end loop;

  if v_first then
    update schedule_publications set coaches_told_at = now()
     where studio_id = p_studio_id and month = v_month
       and coalesce(opened_early, false) and coaches_told_at is null;
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'month.roster_resent', 'studios', p_studio_id,
          jsonb_build_object('month', v_month, 'sent', n_sent, 'no_login', v_no_login, 'coaches_told', v_first));

  return jsonb_build_object('ok', true, 'sent', n_sent, 'no_login', v_no_login, 'coaches_told', v_first);
end $function$;

-- ---------------------------------------------------------------------------
-- notify_open_shifts
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_open_shifts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  st record; d record; v_tz text;
  n_studios int := 0; n_told int := 0; n_shifts int := 0;
  v_uncontactable jsonb := '[]'::jsonb;
begin
  if not is_service_context() then
    raise exception 'the open-shift alert is a background job' using errcode = 'PT403';
  end if;

  for st in
    select s.id, s.name, s.timezone from studios s where s.status = 'active' order by s.id
  loop
    v_tz := st.timezone;
    create temporary table if not exists _os (occ_id uuid, occ_name text, class_type_id uuid,
                                              starts_at timestamptz, ends_at timestamptz, local_when text, booked int)
      on commit drop;
    delete from _os;
    insert into _os
    select o.id, o.name, o.class_type_id, o.starts_at, o.ends_at,
           to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock_s(o.starts_at, st.id), o.booked_count
      from class_occurrences o
     where o.studio_id = st.id
       and o.status = 'scheduled'
       and o.staffing = 'open'
       and o.starts_at > now()
       and o.shift_opened_at is not null
       and o.shift_alert_sent_at is null
       and month_published(o.studio_id, o.starts_at)   -- 149: never email a draft month
       and not coalesce(month_coaches_pending(o.studio_id, o.starts_at), false);   -- 139 (4)

    if not exists (select 1 from _os) then continue; end if;
    n_shifts := n_shifts + (select count(*) from _os);

    for d in
      select i.id as instructor_id, i.display_name,
             instructor_user_id(i.id) as user_id,
             string_agg(
               case when av.ok
                 then '  ' || _os.local_when || ' — ' || _os.occ_name
                      || case when _os.booked > 0 then ' (' || _os.booked || ' booked)' else '' end
                 else '  ' || _os.local_when || ' — ' || _os.occ_name
                      || ' — outside the hours you gave us'
               end,
               E'\n' order by av.ok desc, _os.starts_at) as lines,
             count(*) as n,
             md5(string_agg(_os.occ_id::text, ',' order by _os.occ_id)) as fingerprint
        from instructors i
        join _os on instructor_qualified(i.id, _os.class_type_id)
        cross join lateral (
          select instructor_valid_on(i.id, (_os.starts_at at time zone v_tz)::date)
                 and instructor_available_at(i.id, _os.starts_at, _os.ends_at) as ok
        ) av
       where i.studio_id = st.id and i.status = 'active'
       group by i.id, i.display_name
    loop
      if d.user_id is null then
        v_uncontactable := v_uncontactable || jsonb_build_object(
          'studio_id', st.id, 'name', d.display_name);
        continue;
      end if;
      if queue_shift_notice(st.id, d.user_id, 'open_shifts_available',
           jsonb_build_object('instructor_name', d.display_name, 'studio_name', st.name,
             'count', d.n, 'plural', case when d.n = 1 then '' else 'es' end, 'lines', d.lines,
             'href', coalesce(nullif(notification_setting('member_app_origin'), ''),
                              'https://' || (select slug from studios where id = st.id) || '.studiior.app')
                     || '/instructor/shifts'),
           'open_shifts:' || d.instructor_id || ':' || d.fingerprint) is not null
      then
        n_told := n_told + 1;
      end if;
    end loop;
    update class_occurrences set shift_alert_sent_at = now()
     where studio_id = st.id and staffing = 'open' and shift_alert_sent_at is null
       and starts_at > now() and month_published(studio_id, starts_at)
       and not coalesce(month_coaches_pending(studio_id, starts_at), false);
    n_studios := n_studios + 1;
  end loop;

  return jsonb_build_object('studios', n_studios, 'shifts', n_shifts,
                            'told', n_told, 'uncontactable', v_uncontactable);
end $function$;

-- ---------------------------------------------------------------------------
-- queue_instructor_assigned
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.queue_instructor_assigned(p_occurrence_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; s studios%rowtype; v_user uuid; v_room text;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or o.instructor_id is null then return null; end if;
  if not occurrence_published(o.id) then return null; end if;
  -- Decision 139 (4): no per-class email while the month's coaches are not yet told.
  if coalesce(month_coaches_pending(o.studio_id, o.starts_at), false) then return null; end if;
  select * into s from studios where id = o.studio_id;
  v_user := instructor_user_id(o.instructor_id);
  if v_user is null then return null; end if;
  select name into v_room from rooms where id = o.room_id;

  return queue_shift_notice(
    o.studio_id, v_user, 'instructor_assigned',
    jsonb_build_object(
      'class_name', o.name,
      'when', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock_s(o.starts_at, o.studio_id),
      'where_line', case when v_room is null then '' else ' in ' || v_room end,
      'booked_line', case when o.booked_count > 0
        then format('%s member%s booked in so far.', o.booked_count,
                    case when o.booked_count = 1 then ' is' else 's are' end)
        else 'Nobody has booked yet.' end,
      'occurrence_id', o.id),
    'instructor_assigned:' || o.id || ':' || o.instructor_id || ':' || extract(epoch from o.starts_at)::bigint);
end $function$;

-- ---------------------------------------------------------------------------
-- queue_assignment_request
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.queue_assignment_request(p_occurrence_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o class_occurrences%rowtype; s studios%rowtype; st studio_settings%rowtype;
  v_user uuid; v_day date; v_dedupe text; v_sched timestamptz;
  v_body text; v_link text; v_fname text; v_n int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or o.instructor_id is null then return; end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  if not coalesce(st.assignment_confirmations, false) then return; end if;
  if not month_published(o.studio_id, o.starts_at) then return; end if;
  -- Decision 139 (4): no per-class email while the month's coaches are not yet told.
  if coalesce(month_coaches_pending(o.studio_id, o.starts_at), false) then return; end if;
  v_user := instructor_user_id(o.instructor_id);
  if v_user is null then return; end if;
  select * into s from studios where id = o.studio_id;

  v_day    := (now() at time zone s.timezone)::date;
  v_dedupe := 'assignment_confirm:' || o.instructor_id || ':' || v_day;
  v_sched  := (date_trunc('day', (now() at time zone s.timezone)) + interval '1 day') at time zone s.timezone;
  v_fname  := split_part(coalesce((select display_name from instructors where id = o.instructor_id), ''), ' ', 1);
  v_link   := 'https://' || s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/instructor/schedule';

  select string_agg(line, E'\n' order by first_at), sum(cnt)::int
    into v_body, v_n
    from (
      select
        'Every ' || to_char(min(o2.starts_at at time zone s.timezone), 'FMDy') || ' '
          || fmt_clock_s(min(o2.starts_at), o.studio_id) || ' ' || o2.name
          || ' — ' || count(*) || ' ' || case when count(*) = 1 then 'class' else 'classes' end
          || ', ' || to_char(min(o2.starts_at at time zone s.timezone), 'FMDD FMMon')
          || ' to ' || to_char(max(o2.starts_at at time zone s.timezone), 'FMDD FMMon') as line,
        count(*) as cnt, min(o2.starts_at) as first_at
        from class_occurrences o2
       where o2.instructor_id = o.instructor_id and o2.status = 'scheduled'
         and o2.starts_at > now()
         and o2.assignment_requested_at is not null and o2.assignment_confirmed_at is null
         and month_published(o2.studio_id, o2.starts_at)
         and not coalesce(month_coaches_pending(o2.studio_id, o2.starts_at), false)
       group by coalesce(o2.series_id::text, o2.id::text), o2.name,
                extract(dow from o2.starts_at at time zone s.timezone),
                fmt_clock_s(o2.starts_at, o.studio_id)
    ) q;
  if coalesce(v_n, 0) = 0 then
    delete from notifications where dedupe_key = v_dedupe and status = 'scheduled';
    return;
  end if;

  insert into notifications (studio_id, recipient_type, user_id, template_key, channel,
                             payload, dedupe_key, scheduled_for, status)
  values (o.studio_id, 'staff', v_user, 'assignment_confirmation_request', 'email',
          jsonb_build_object('first_name', v_fname, 'class_list', v_body, 'count', v_n,
                             'schedule_link', v_link, 'studio_name', s.name),
          v_dedupe, v_sched, 'scheduled')
  on conflict (dedupe_key) do update
    set payload = excluded.payload
    where notifications.status = 'scheduled';
end $function$;

-- ---------------------------------------------------------------------------
-- tg_record_class_pay
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tg_record_class_pay()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_uses boolean; v_flag text;
begin
  if coalesce(current_setting('studiior.pay_resolve', true), '') = '1' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.committed_at is not null then
      perform record_class_pay(new.id);
    elsif new.status = 'cancelled' then
      select coalesce(guarantees_enabled, false) or coalesce(flex_enabled, false)
        into v_uses from studio_settings where studio_id = new.studio_id;
      if coalesce(v_uses, false) then perform record_class_pay(new.id); end if;
    end if;
  elsif new.committed_at is not null and old.committed_at is null then
    perform record_class_pay(new.id);
  elsif new.instructor_id is not null and old.instructor_id is null
        and new.committed_at is not null and new.status = 'scheduled'
        and not exists (select 1 from instructor_pay_records r
                         where r.occurrence_id = new.id and r.type = 'class') then
    -- Decision 139 (6): a coach put on a class already decided with no coach.
    -- The pay line is written now by the cut-off rules (75 (l)), from the heads
    -- recorded at the decision. record_class_pay answers already_recorded for a
    -- second call, so there is never a second line. Whoever assigns (a manager,
    -- the desk, a coach taking an open class) is not the one being authorised:
    -- the flag lets this one internal write through and is put back at once.
    v_flag := coalesce(current_setting('studiior.private_pay', true), '');
    perform set_config('studiior.private_pay', '1', true);
    perform record_class_pay(new.id);
    perform set_config('studiior.private_pay', v_flag, true);
  elsif new.status = 'cancelled' and old.status is distinct from new.status then
    select coalesce(guarantees_enabled, false) or coalesce(flex_enabled, false)
      into v_uses from studio_settings where studio_id = new.studio_id;
    if coalesce(v_uses, false) then perform record_class_pay(new.id); end if;
  end if;
  return new;
end $function$;

-- ---------------------------------------------------------------------------
-- tg_flex_reached_minimum
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tg_flex_reached_minimum()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g record; v_paid int; v_live int;
begin
  -- Cheap exits first: only a flex, scheduled class. Decision 139 (7): the mark
  -- is stamped whether or not a coach is assigned.
  if not (coalesce(new.flex, false) or new.guarantee_tier is not distinct from 'flex')
     or new.status <> 'scheduled' then
    return new;
  end if;
  -- A committed class only matters when a seat went (Decision 21 (f)(3)).
  if new.committed_at is not null and new.booked_count >= old.booked_count then
    return new;
  end if;

  select * into g from occurrence_guarantee_run(new.id) g;
  -- Decision 81b: the latch (Decision 21) is set by PAID seats only, so an
  -- unpaid drop-in (the pay_first predicate) does not make a flex class go
  -- ahead or email the instructor. booked_count still counts the held seat
  -- for capacity; only this decision excludes it.
  select count(*)::int into v_paid from bookings
   where occurrence_id = new.id
     and status in ('booked','attended','no_show','pending_payment')
     -- Decision 133: a coach's join booking never counts.
     and not coalesce(bookings.is_join, false)
     and not (coalesce(bookings.payment_source = 'drop_in', false)
              and not exists (select 1 from payments pmt
                               where pmt.booking_id = bookings.id
                                 and pmt.status in ('succeeded','partially_refunded')));
  -- Only a class that BEHAVES as flex (studio switch on) has a minimum to
  -- reach; occurrence_guarantee demotes a flex class at a flex-off studio to
  -- 'always', which is correctly ignored here.
  if g.tier is distinct from 'flex' or g.minimum is null then
    return new;
  end if;

  if new.committed_at is not null then
    -- Decision 21 (f)(3): after the cut-off, a confirmed flex class that has
    -- lost every live booking (and has not started) is cancelled at once.
    -- Decision 139 (7): with no coach this stays as it was (nothing is cancelled here).
    if new.starts_at > now() and new.instructor_id is not null then
      select count(*)::int into v_live from bookings
       where occurrence_id = new.id and status in ('booked','attended','pending_payment');
      if v_live = 0 then perform flex_emptied_run(new.id); end if;
    end if;
    return new;
  end if;

  if new.flex_reached_minimum_at is not null then
    -- Decision 21 (f)(1): before the cut-off the latch follows the live paid
    -- count; it clears the moment paid seats drop below the minimum.
    if v_paid < g.minimum and (g.cutoff_at is null or now() < g.cutoff_at) then
      update class_occurrences set flex_reached_minimum_at = null
       where id = new.id and flex_reached_minimum_at is not null;
    end if;
    return new;
  end if;

  if v_paid < g.minimum then
    return new;
  end if;

  -- The latch is stamped (the commit sweep and other code read it); Decision 101
  -- removes the per-class flex_going_ahead email — flex_going_ahead was the
  -- flex-tier twin of core_committed, and the instructor now learns a class is
  -- going ahead from sweep_commitments' instructor_daily_digest at the cut-off,
  -- not at the first booking that crosses the minimum.
  update class_occurrences set flex_reached_minimum_at = now()
   where id = new.id and flex_reached_minimum_at is null;

  return new;
end $function$;

-- ---------------------------------------------------------------------------
-- tg_core_reached_minimum
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.tg_core_reached_minimum()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g record;
begin
  -- Cheap exits: only a scheduled, uncommitted, not-yet-latched class with an
  -- instructor to tell is a candidate. (No flex check: a class is core or flex,
  -- and the tier gate below decides.)
  if new.status <> 'scheduled'
     or new.committed_at is not null
     or new.core_reached_minimum_at is not null then
    return new;
  end if;

  select * into g from occurrence_guarantee_run(new.id) g;
  -- Only a class that BEHAVES as core (guarantees switch on) has a minimum to
  -- reach; occurrence_guarantee demotes a core class at a guarantees-off studio
  -- to 'always', correctly ignored here.
  if g.tier is distinct from 'core' or g.minimum is null or new.booked_count < g.minimum then
    return new;
  end if;

  -- The latch is stamped (other code reads core_reached_minimum_at); Decision 101
  -- removes the per-class core_committed email to the instructor — they learn a
  -- class is going ahead from sweep_commitments' instructor_daily_digest at the
  -- cut-off, not at the first booking.
  update class_occurrences set core_reached_minimum_at = now()
   where id = new.id and core_reached_minimum_at is null;

  return new;
end $function$;

-- ---------------------------------------------------------------------------
-- daily_money_check
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.daily_money_check(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_items jsonb := '[]'::jsonb; v_html text := ''; v_text text := '';
  r record; v_n int; v_line text;
begin
  if not is_service_context() then
    raise exception 'the daily check runs as the backend' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;

  for r in
    -- 1. reservation fee paid, no seat, no credit
    select mname(b.member_id) || ': paid a reservation fee for ' || cname(b.occurrence_id)
           || ' but has no seat and no credit' as line
      from payments p
      join bookings b on b.id = p.booking_id
     where p.studio_id = p_studio_id and p.kind = 'reservation_fee'
       and p.status in ('succeeded','partially_refunded')
       and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from member_credits mc
                        where mc.booking_id = b.id and mc.reason = 'reservation_credit' and mc.voided_at is null)
    union all
    -- 2. a hold older than its window
    select mname(b.member_id) || ': the hold on ' || cname(b.occurrence_id)
           || ' expired ' || ago(b.hold_until) || ' and is still open'
      from bookings b
     where b.studio_id = p_studio_id and b.hold_until is not null and b.hold_until < now()
       and b.status in ('booked','pending_payment')
    union all
    -- 3. a succeeded payment attached to nothing
    select mname(p.member_id) || ': a succeeded payment of ' || money_txt(p.amount_cents, p.currency)
           || ' is attached to nothing'
      from payments p
     where p.studio_id = p_studio_id and p.status = 'succeeded'
       and p.membership_id is null and p.booking_id is null
       and p.product_order_id is null and p.group_purchase_id is null
       -- Decision 108 (b): a member-less payment (a gift card) is attached to its card.
       and p.member_id is not null
    union all
    -- 4. a member with an active plan still marked lead
    select mname(m.id) || ': has an active plan but is still marked lead'
      from members m
     where m.studio_id = p_studio_id and m.status = 'lead' and m.deleted_at is null and not m.is_test_account
       and exists (select 1 from memberships ms where ms.member_id = m.id and ms.status = 'active')
    union all
    -- 5. a live booking in a cancelled or ended class
    select mname(b.member_id) || ': booked in ' || cname(b.occurrence_id)
           || case when o.status = 'cancelled' then ' which was cancelled' else ' which has already ended' end
      from bookings b join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id and b.status in ('booked','pending_payment')
       and (o.status = 'cancelled' or (o.status = 'scheduled' and o.ends_at < now()))
    union all
    -- 6. a member double-booked in one class
    select mname(x.member_id) || ': booked twice in ' || cname(x.occurrence_id)
      from (select member_id, occurrence_id from bookings
             where studio_id = p_studio_id and status in ('booked','attended','pending_payment')
             group by member_id, occurrence_id having count(*) > 1) x
    union all
    -- 7. a notification unsent for more than an hour
    select (select count(*) from notifications n
             where n.studio_id = p_studio_id and n.status = 'scheduled'
               and n.scheduled_for < now() - interval '1 hour')::text
           || ' emails have been waiting over an hour to send'
     where exists (select 1 from notifications n
                    where n.studio_id = p_studio_id and n.status = 'scheduled'
                      and n.scheduled_for < now() - interval '1 hour')
    union all
    -- 8. an attended booking with no signed waiver
    select mname(b.member_id) || ': attended ' || cname(b.occurrence_id) || ' without signing the waiver'
      from bookings b join members m on m.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'attended'
       and coalesce((select require_waiver from studio_settings where studio_id = p_studio_id), false)
       and exists (select 1 from waiver_versions wv where wv.studio_id = p_studio_id)
       and m.waiver_signed_at is null and not m.is_test_account
    union all
    -- 9. emails that failed in the last day, with the reason
    select count(*)::text || ' emails failed: ' || coalesce(nullif(btrim(fx.reason), ''), 'no reason given')
      from (select coalesce(split_part(error, ':', 1), 'unknown') as reason
              from notifications
             where studio_id = p_studio_id and status = 'failed'
               and coalesce(failed_at, created_at) > now() - interval '1 day') fx
     group by fx.reason
    union all
    -- 10. Decision 103(h): a credit-covered booking the owing shape would dun
    -- (the covered marker is missing). The belt against a covered booking being
    -- reported as due; member_reservation_dues excludes covered bookings.
    select mname(b.member_id) || ': covered booking ' || cname(b.occurrence_id)
           || ' is reported as owing the fee'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
     where b.studio_id = p_studio_id
       and not coalesce(b.reservation_credit_covered, false)
       and exists (select 1 from audit_logs a where a.action = 'reservation.credit_used'
                    and a.entity_table = 'bookings' and a.entity_id = b.id)
       and b.status = 'booked' and b.payment_source = 'comp'
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
    union all
    -- 11. Decision 108 (a): a flex class before its cut-off carrying a
    -- reached-minimum mark with fewer paid seats than its minimum.
    select cname(o.id) || ' is marked as reached its minimum with '
           || pc.paid || ' paid of ' || o.minimum_bookings
      from class_occurrences o
      cross join lateral (select count(*)::int as paid from bookings b
             where b.occurrence_id = o.id
               and b.status in ('booked','attended','no_show','pending_payment')
               and not (coalesce(b.payment_source = 'drop_in', false)
                        and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) pc
     where o.studio_id = p_studio_id and o.status = 'scheduled'
       and coalesce(o.flex, false) and o.committed_at is null
       and (o.flex_reached_minimum_at is not null or o.core_reached_minimum_at is not null)
       and o.minimum_bookings is not null and pc.paid < o.minimum_bookings
       and now() < coalesce((select g.cutoff_at from occurrence_guarantee_run(o.id) g), o.starts_at)
    union all
    -- 12. Decision 108 (a) and (c): a pay line whose amount does not match its
    -- own recorded basis, read at the tier the class had when it was decided.
    -- Settled lines (corrected, voided, restored) are skipped.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency) || ' but its basis gives '
           || money_txt((rv ->> 'basis_expected')::int, ipr.currency)
      from instructor_pay_records ipr
      cross join lateral pay_line_review_run(ipr.id) rv
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'basis_expected') is not null
       and (rv ->> 'basis_expected')::int <> ipr.amount_cents
    union all
    -- 12b. Decision 108 (b) and (c): a pay line on a decided class whose amount
    -- differs from 75 (l). Settled lines are skipped, and a class whose tier
    -- changed since it was decided is left to item 12's basis check.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency)
           || case when x.expected = 0 and o.status = 'cancelled'
                   then ' but the class did not run and pays nothing'
                   else ' but the rules give ' || money_txt(x.expected, ipr.currency) end
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
      join class_occurrences o on o.id = ipr.occurrence_id
      cross join lateral pay_line_review_run(ipr.id) rv
      cross join lateral (select (compute_class_pay_run(o.id) ->> 'amount_cents')::int as expected) x
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and (o.status = 'cancelled' or o.attendance_finalised_at is not null)
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'decision_tier') is not distinct from (rv ->> 'today_tier')
       and x.expected is not null and x.expected <> ipr.amount_cents
    union all
    -- 13. Decision 103 (j): a free first class seat past its deadline that was
    -- kept because its due email was never sent.
    select mname(b.member_id) || ': ' || cname(b.occurrence_id)
           || ' was kept because the pay-to-keep email never reached them'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
      join members mb on mb.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'booked' and b.payment_source = 'comp'
       and o.starts_at > now() - interval '1 day'
       and not coalesce(b.reservation_credit_covered, false)
       and mb.reservation_fee_waived_at is null and not coalesce(b.reservation_fee_waived, false)
       and not mb.is_test_account
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) <= now()
       and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
       and exists (select 1 from notifications n
                    where n.dedupe_key = 'free_reservation_due:' || b.id
                       or n.dedupe_key like 'free_reservation_due:' || b.id || ':%')
       and not free_due_sent(b.id, o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)))
    union all
    -- 14. Decision 108 (b): a class that ran with no pay line.
    select coalesce(cname(o.id), 'A class') || ' ran with no pay line'
      from class_occurrences o
      join studio_settings st on st.studio_id = o.studio_id
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is not null
       and (coalesce(st.guarantees_enabled, false) or coalesce(st.flex_enabled, false))
       and o.ends_at < now() - interval '1 hour' and o.starts_at > now() - interval '14 days'
       and not exists (select 1 from instructor_pay_records ipr2 where ipr2.occurrence_id = o.id)
    union all
    -- 15. Decision 108 (b): an always-runs class past its start never committed.
    select coalesce(cname(o.id), 'An always-runs class') || ' started and was never committed'
      from class_occurrences o
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.studio_id = p_studio_id and o.status = 'scheduled' and g.tier = 'always'
       and o.committed_at is null
       and o.starts_at < now() - interval '30 minutes' and o.starts_at > now() - interval '14 days'
    union all
    -- 16. Decision 108 (b): a pay line held for more than 3 days.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' has been held for '
           || extract(day from now() - ipr.created_at)::int || ' days'
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
     where ipr.studio_id = p_studio_id and ipr.confirmed_at is null
       and ipr.created_at < now() - interval '3 days'
    union all
    -- 17. Decision 118: a plan bought without an account, not claimed in 30 days.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' bought, not yet claimed for 30 days'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'held'
       and xp.completed_at < now() - interval '30 days'
    union all
    -- 18. Decision 118: an intro offer refund at claim that did not go through.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': the refund for '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' did not go through. Refund it from Bought, not yet claimed'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'refund_pending'
       and xp.updated_at < now() - interval '1 hour'
    union all
    -- 19. Decision 108 (d): a flex class cancelled at the cut-off while it held
    -- first-timers whose fee was settled (103 (m)). Run it anyway brings it back.
    select 'Flex class cancelled at the cut-off with first-timers whose fee was settled: '
           || cname(o.id)
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'cancelled'
       and o.cancellation_cause = 'unmet_minimum'
       and o.cancelled_at > now() - interval '2 days'
       and exists (select 1 from bookings b
                    where b.occurrence_id = o.id and b.status = 'cancelled'
                      and b.payment_source = 'comp'
                      and b.release_reason in ('trial_not_confirmed','studio_released')
                      and (coalesce(b.reservation_credit_covered, false)
                              or coalesce(b.reservation_fee_waived, false)
                              or coalesce(b.reservation_pay_at_studio, false)
                              or exists (select 1 from members m2 where m2.id = b.member_id and m2.reservation_fee_waived_at is not null)
                              or exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee'
                                          and p2.status in ('succeeded','partially_refunded'))))
    union all
    -- 20. Decision 103 (n): the fee was to be paid at the studio and is not recorded.
    select 'Reservation fee to collect at the studio: ' || mname(b.member_id) || ', ' || cname(b.occurrence_id)
      from bookings b
     where b.studio_id = p_studio_id and coalesce(b.reservation_pay_at_studio, false)
       and b.status in ('attended','no_show')
       and not exists (select 1 from payments p where p.booking_id = b.id and p.kind = 'reservation_fee'
                        and p.status in ('succeeded','partially_refunded'))
    union all
    -- 21. Decision 139 (8): booked, no coach, in the next 3 days.
    select to_char(o.starts_at at time zone v_tz, 'FMDay') || ' ' || fmt_clock_s(o.starts_at, o.studio_id) || ' ' || o.name
           || ' has ' || o.booked_count || ' booked and no coach yet.'
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is null
       and coalesce(o.booked_count, 0) > 0
       and o.starts_at > now() and o.starts_at < now() + interval '3 days'
  loop
    -- Decision 108 (b): one null line must never wipe the list.
    v_line := coalesce(r.line, 'An item with a missing name');
    v_items := v_items || to_jsonb(v_line);
    v_html  := v_html  || '<li>' || replace(replace(v_line, '&', '&amp;'), '<', '&lt;') || '</li>';
    v_text  := v_text  || '- ' || v_line || E'\n';
  end loop;

  v_n := jsonb_array_length(v_items);
  return jsonb_build_object(
    'n', v_n,
    'all_clear', v_n = 0,
    'items', v_items,
    'items_html', case when v_n = 0 then '<p>All clear.</p>' else '<ul>' || v_html || '</ul>' end,
    'items_text', case when v_n = 0 then 'All clear.' else v_text end,
    'count_label', case when v_n = 0 then 'all clear'
                        else v_n::text || ' item' || case when v_n = 1 then '' else 's' end end);
end $function$;

-- ---------------------------------------------------------------------------
-- owner_today_block_run
-- ---------------------------------------------------------------------------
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
              || coalesce(' · ' || v_coach, case when o.instructor_id is null then ' · no coach yet' else '' end)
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

-- ---------------------------------------------------------------------------
-- owner_deciding_block_run
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.owner_deciding_block_run(p_studio uuid, p_now timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    select o.id, o.starts_at, o.name, o.capacity, o.booked_count, o.instructor_id,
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
               || ' ' || r.name || coalesce(' · ' || v_coach, case when r.instructor_id is null then ' · no coach yet' else '' end)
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
end $function$;

-- ---------------------------------------------------------------------------
-- rebook_run
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rebook_run(p_booking uuid, p_target uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_b bookings%rowtype; v_src class_occurrences%rowtype; v_tgt class_occurrences%rowtype;
  v_studio studios%rowtype; v_st studio_settings%rowtype; v_mem members%rowtype;
  v_tz text; v_fmt text; v_free int; v_covered boolean;
  v_when text; v_old_when text; v_instr text; v_src_name text; v_tgt_name text; v_manage text;
begin
  select * into v_tgt from class_occurrences where id = p_target for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_class'); end if;

  select * into v_b from bookings where id = p_booking;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_booking'); end if;
  if v_b.status not in ('booked','attended','pending_payment') then
    return jsonb_build_object('ok', false, 'reason', 'booking_not_live'); end if;
  if v_b.studio_id <> v_tgt.studio_id then
    return jsonb_build_object('ok', false, 'reason', 'different_studio'); end if;
  if v_b.occurrence_id = p_target then
    return jsonb_build_object('ok', false, 'reason', 'already_in_class'); end if;

  select * into v_src    from class_occurrences where id = v_b.occurrence_id;
  select * into v_studio from studios where id = v_tgt.studio_id;
  select * into v_st     from studio_settings where studio_id = v_tgt.studio_id;
  v_tz := v_studio.timezone; v_fmt := coalesce(v_st.time_format, '24h');

  if v_tgt.status <> 'scheduled' then
    return jsonb_build_object('ok', false, 'reason', 'class_not_scheduled'); end if;
  if v_tgt.starts_at <= now() then
    return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;

  if exists (select 1 from bookings where occurrence_id = p_target and member_id = v_b.member_id
              and status in ('booked','attended','pending_payment','waitlisted')) then
    return jsonb_build_object('ok', false, 'reason', 'already_in_class'); end if;

  v_free := v_tgt.capacity - occurrence_seats_taken(p_target) - occurrence_seats_held(p_target);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  if v_b.membership_id is not null then
    select exists (
      select 1 from memberships ms join membership_plans mp on mp.id = ms.plan_id
       where ms.id = v_b.membership_id
         and ( (mp.restrictions -> 'class_type_ids') is null
            or jsonb_typeof(mp.restrictions -> 'class_type_ids') <> 'array'
            or jsonb_array_length(mp.restrictions -> 'class_type_ids') = 0
            or (v_tgt.class_type_id is not null
                and jsonb_exists(mp.restrictions -> 'class_type_ids', v_tgt.class_type_id::text)) )
    ) into v_covered;
    if not coalesce(v_covered, false) then
      return jsonb_build_object('ok', false, 'reason', 'plan_not_covering'); end if;
  end if;

  -- MOVE IN PLACE. status unchanged, so no booking trigger fires.
  perform set_config('studiior.suppress_booking_email', '1', true);
  update bookings set occurrence_id = p_target, updated_at = now() where id = p_booking;
  update guest_passes set occurrence_id = p_target where guest_booking_id = p_booking;
  update class_occurrences set booked_count = greatest(booked_count - 1, 0) where id = v_src.id;
  update class_occurrences set booked_count = booked_count + 1 where id = p_target;
  perform set_config('studiior.suppress_booking_email', '0', true);

  perform confirm_provisional_seats_run(p_target);
  perform offer_waitlist_seat(v_src.id);

  select * into v_mem from members where id = v_b.member_id;
  v_src_name := coalesce(v_src.name, (select name from class_types where id = v_src.class_type_id), 'a class');
  v_tgt_name := coalesce(v_tgt.name, (select name from class_types where id = v_tgt.class_type_id), 'a class');
  v_when     := to_char(v_tgt.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock(v_tgt.starts_at, v_tz, v_fmt);
  v_old_when := to_char(v_src.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock(v_src.starts_at, v_tz, v_fmt);
  -- Decision 139 (3): never a blank coach.
  v_instr    := coalesce(nullif(split_part((select display_name from instructors where id = v_tgt.instructor_id), ' ', 1), ''), 'Coach to be announced');
  v_manage   := member_portal_url(v_tgt.studio_id, '/class/' || p_target::text);

  perform queue_notification(v_tgt.studio_id, v_b.member_id, 'booking_rebooked',
    jsonb_build_object(
      'first_name', coalesce(nullif(v_mem.preferred_name, ''), v_mem.first_name),
      'class_name', v_tgt_name, 'when', v_when, 'instructor_first_name', v_instr,
      'old_class_name', v_src_name, 'old_when', v_old_when,
      'manage_link', v_manage, 'bookings_url', member_portal_url(v_tgt.studio_id, '/'),
      'studio_name', v_studio.name, 'occurrence_id', p_target),
    'booking_rebooked:' || p_booking::text || ':' || p_target::text);

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (v_tgt.studio_id, auth.uid(), 'booking.rebooked', 'bookings', p_booking,
          jsonb_build_object('from_occurrence', v_src.id, 'from_class', v_src_name, 'from_when', v_old_when),
          jsonb_build_object('to_occurrence', p_target, 'to_class', v_tgt_name, 'to_when', v_when, 'member_id', v_b.member_id));

  return jsonb_build_object('ok', true, 'booking_id', p_booking, 'member_id', v_b.member_id,
    'class_name', v_tgt_name, 'when', v_when, 'day',
    to_char(v_tgt.starts_at at time zone v_tz, 'FMDay FMDD FMMonth'),
    'time', fmt_clock(v_tgt.starts_at, v_tz, v_fmt));
end $function$;

-- ---------------------------------------------------------------------------
-- run_cancelled_class_anyway
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.run_cancelled_class_anyway(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; s studios%rowtype; st studio_settings%rowtype;
        r record; v_entry credit_ledger%rowtype; v_bal int; v_new uuid; v_fmt text;
        v_restored uuid[] := '{}'; v_booked int := 0; v_spent text[] := '{}';
        v_names text[] := '{}'; v_when text; v_coach text; v_iu uuid; v_digest uuid;
        v_free boolean; v_now timestamptz := now(); v_date date;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers run a cancelled class' using errcode = 'PT403';
  end if;
  if o.status <> 'cancelled' then
    return jsonb_build_object('ok', false, 'reason', 'not_cancelled');
  end if;
  if o.cancellation_cause is distinct from 'unmet_minimum' then
    return jsonb_build_object('ok', false, 'reason', 'not_offered');
  end if;
  if o.starts_at <= now() then
    return jsonb_build_object('ok', false, 'reason', 'started');
  end if;
  select * into s from studios where id = o.studio_id;
  select * into st from studio_settings where studio_id = o.studio_id;
  v_fmt := coalesce(st.time_format, '24h');
  v_date := (o.starts_at at time zone s.timezone)::date;

  begin
    perform set_config('studiior.suppress_booking_email', '1', true);

    -- The not-running pay line goes; the commit below writes the real one (75 (l)).
    delete from instructor_pay_records ipr
     where ipr.occurrence_id = p_occurrence_id and ipr.type = 'class'
       and exists (select 1 from pay_periods pp where pp.id = ipr.period_id and pp.status = 'open');

    for r in select * from run_anyway_targets_run(p_occurrence_id) order by booked_at loop
      v_free := r.payment_source = 'comp' and (
           r.release_reason = 'trial_not_confirmed'
        or coalesce(r.reservation_credit_covered, false) or coalesce(r.reservation_fee_waived, false)
        or coalesce(r.reservation_pay_at_studio, false)
        or exists (select 1 from payments p where p.booking_id = r.id and p.kind = 'reservation_fee')
        or exists (select 1 from notifications n where n.dedupe_key = 'booking_confirmed:' || r.id
                    and n.template_key like 'free_booking%'));

      update bookings
         set status = (case when r.waitlist_position is not null then 'waitlisted' else 'booked' end)::booking_status,
             provisional = false, confirmed_at = coalesce(confirmed_at, v_now),
             cancelled_at = null, cancelled_by = null, release_reason = null,
             is_late_cancel = false, free_cancel_until = null, updated_at = v_now
       where id = r.id;

      -- The plan credit the cancellation returned is spent again.
      select * into v_entry from credit_ledger
       where booking_id = r.id and reason = 'cancellation_refund'
         and created_at >= o.cancelled_at - interval '10 minutes'
       order by created_at desc limit 1;
      if found then
        select coalesce(sum(delta), 0) into v_bal from credit_ledger
         where studio_id = r.studio_id and member_id = r.member_id;
        insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                   booking_id, balance_after, expires_at, actor_user_id)
        values (r.studio_id, r.member_id, v_entry.membership_id, -1, 'booking',
                r.id, v_bal - 1, v_entry.expires_at, auth.uid())
        returning id into v_new;
        update bookings set credit_entry_id = v_new where id = r.id;
        if v_entry.membership_id is not null then
          update memberships set credits_remaining = credits_remaining - 1
           where id = v_entry.membership_id and credits_remaining is not null;
        end if;
      end if;

      -- The peak slot the release gave back is spent again.
      delete from peak_allowance_ledger where booking_id = r.id and reason = 'studio_released';

      -- The free first class comes back with the seat.
      if v_free then
        insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                                  occurrence_id, guest_booking_id, status, waiver_signed_at)
        select o.studio_id, null, m.id, lower(btrim(m.email)), o.id, r.id,
               case when m.waiver_signed_at is not null then 'confirmed' else 'invited' end,
               m.waiver_signed_at
          from members m where m.id = r.member_id
        on conflict do nothing;
      end if;

      -- The reservation credit the cancellation returned: the fee or the cover
      -- holds the seat again. An unused credit goes; a spent one is reported.
      delete from member_credits
       where booking_id = r.id and reason = 'reservation_credit' and voided_at is null and used_cents = 0;
      if exists (select 1 from member_credits where booking_id = r.id and reason = 'reservation_credit'
                  and voided_at is null and used_cents > 0) then
        v_spent := v_spent || mname(r.member_id);
      end if;

      v_restored := v_restored || r.id;
      if r.waitlist_position is null then
        v_booked := v_booked + 1;
        v_names := v_names || mname(r.member_id);
      end if;
    end loop;

    update class_occurrences
       set status = 'scheduled', cancellation_cause = null, cancellation_reason = null,
           cancelled_at = null,
           -- Decision 134 (a): a creator session stays hidden (its check requires it).
           hidden_from_members = (creator_campaign_id is not null), guarantee_tier = 'always',
           booked_count = occurrence_seats_taken(p_occurrence_id),
           waitlist_count = (select count(*) from bookings where occurrence_id = p_occurrence_id and status = 'waitlisted'),
           booked_at_cutoff = v_booked,
           flex_reached_minimum_at = coalesce(flex_reached_minimum_at, v_now),
           committed_at = v_now, updated_at = v_now
     where id = p_occurrence_id;
  exception when exclusion_violation then
    return jsonb_build_object('ok', false, 'reason', 'slot_taken');
  end;

  -- Nothing else this transaction queued goes out (booking alerts, receipts).
  delete from notifications where created_at = v_now and status = 'scheduled'
     and template_key not in ('class_restored', 'class_restored_coach');

  v_when := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth') || ' at '
            || fmt_clock(o.starts_at, s.timezone, v_fmt);
  -- Decision 139 (3): the template says "with Coach {instructor_first_name}", so a
  -- class with no coach reads "with Coach to be announced".
  v_coach := coalesce(nullif(split_part((select display_name from instructors where id = o.instructor_id), ' ', 1), ''), 'to be announced');

  for r in select b.id, b.member_id from bookings b
            where b.id = any(v_restored) and b.status = 'booked' loop
    perform queue_notification(o.studio_id, r.member_id, 'class_restored',
      jsonb_build_object('class_name', o.name, 'when', v_when, 'instructor_first_name', v_coach,
        'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
        'occurrence_id', p_occurrence_id),
      'class_restored:' || r.id || ':' || extract(epoch from v_now)::bigint);
  end loop;

  v_iu := instructor_user_id(o.instructor_id);
  if v_iu is not null then
    perform queue_shift_notice(o.studio_id, v_iu, 'class_restored_coach',
      jsonb_build_object('class_name', o.name, 'when', v_when, 'coach_first', v_coach,
        'n_booked', v_booked,
        'names', coalesce(array_to_string(v_names, ', '), ''),
        'occurrence_id', p_occurrence_id),
      'class_restored_coach:' || p_occurrence_id || ':' || extract(epoch from v_now)::bigint);
    -- The coach's still-unsent digest for that day is rebuilt from the true picture.
    select id into v_digest from notifications
     where dedupe_key = 'instructor_digest:' || o.instructor_id || ':' || v_date and status = 'scheduled';
    if v_digest is not null then
      update notifications set payload = payload || instructor_digest_block(o.studio_id, o.instructor_id, v_date)
       where id = v_digest;
    end if;
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'occurrence.restored', 'class_occurrences', p_occurrence_id,
          jsonb_build_object('status', 'cancelled', 'cause', 'unmet_minimum'),
          jsonb_build_object('status', 'scheduled', 'guarantee_tier', 'always', 'restored', cardinality(v_restored),
                             'booked', v_booked, 'credit_spent', to_jsonb(v_spent)));

  return jsonb_build_object('ok', true, 'restored', cardinality(v_restored), 'booked', v_booked,
                            'names', to_jsonb(v_names), 'credit_spent', to_jsonb(v_spent));
end $function$;

-- ---------------------------------------------------------------------------
-- queue_class_moved
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.queue_class_moved(p_occurrence_id uuid, p_old_starts_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  occ class_occurrences%rowtype; r record; v_tz text;
  v_when text; v_old text; v_where text; n int := 0;
begin
  select * into occ from class_occurrences where id = p_occurrence_id;
  select s.timezone into v_tz from studios s where s.id = occ.studio_id;

  v_when  := to_char(occ.starts_at   at time zone v_tz, 'FMDay FMDD FMMonth YYYY, HH24:MI');
  v_old   := to_char(p_old_starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, HH24:MI');
  v_where := coalesce((select ', in ' || rm.name from rooms rm where rm.id = occ.room_id), '');

  for r in
    select b.member_id from bookings b
     where b.occurrence_id = occ.id and b.status = 'booked'
  loop
    if queue_notification(occ.studio_id, r.member_id, 'class_moved',
         jsonb_build_object('class_name', occ.name, 'when', v_when,
                            'old_when', v_old, 'where_line', v_where,
                            -- Decision 139 (3): a studio template may name the coach; never blank.
                            'instructor_first_name', coalesce(nullif(split_part((select display_name from instructors where id = occ.instructor_id), ' ', 1), ''), 'Coach to be announced'),
                            'manage_link', member_portal_url(occ.studio_id, '/class/' || occ.id),
                            'book_url', member_portal_url(occ.studio_id, '/book'),
                            'occurrence_id', occ.id),
         'class_moved:' || occ.id || ':' || r.member_id || ':'
           || to_char(occ.starts_at, 'YYYYMMDDHH24MI')) is not null then
      n := n + 1;
    end if;
  end loop;
  return n;
end $function$;

-- ---------------------------------------------------------------------------
-- month_publication_facts
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.month_publication_facts(p_studio_id uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_month date; v_from timestamptz; v_to timestamptz;
  v_pub schedule_publications%rowtype;
  v_classes int; v_open int; v_booked int; v_instructors jsonb;
  v_bk_members int; v_bk_classes int;
begin
  select timezone into v_tz from studios where id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;

  v_month := date_trunc('month', p_month)::date;
  v_from := (v_month::timestamp) at time zone v_tz;
  v_to   := ((v_month + interval '1 month')::timestamp) at time zone v_tz;

  select * into v_pub from schedule_publications
   where studio_id = p_studio_id and month = v_month;

  select count(*)::int,
         count(*) filter (where staffing = 'open')::int
    into v_classes, v_open
    from class_occurrences o
   where o.studio_id = p_studio_id and o.status = 'scheduled'
     and o.starts_at >= v_from and o.starts_at < v_to;

  select count(*)::int into v_booked
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where o.studio_id = p_studio_id and o.status = 'scheduled'
     and o.starts_at >= v_from and o.starts_at < v_to
     and b.status in ('booked','waitlisted','pending_payment');

  -- N members / M classes for the owner acknowledgement, the clear guard's own
  -- set (b.status <> 'cancelled').
  select count(distinct b.member_id)::int, count(distinct b.occurrence_id)::int
    into v_bk_members, v_bk_classes
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where o.studio_id = p_studio_id and o.status = 'scheduled'
     and o.starts_at >= v_from and o.starts_at < v_to
     and b.status <> 'cancelled';

  select coalesce(jsonb_agg(x order by x ->> 'name'), '[]'::jsonb) into v_instructors
    from (
      select jsonb_build_object(
               'instructor_id', i.id,
               'name', i.display_name,
               'classes', count(*),
               'reachable', instructor_user_id(i.id) is not null,
               'notified_at', rc.notified_at,
               'confirmed_at', rc.confirmed_at,
               'cover_pending', count(*) filter (where exists (
                   select 1 from cover_requests c
                    where c.occurrence_id = o.id and c.status = 'pending'))) as x
        from class_occurrences o
        join instructors i on i.id = o.instructor_id
        left join roster_confirmations rc
          on rc.studio_id = p_studio_id and rc.instructor_id = i.id and rc.month = v_month
       where o.studio_id = p_studio_id and o.status = 'scheduled'
         and o.starts_at >= v_from and o.starts_at < v_to
       group by i.id, i.display_name, rc.notified_at, rc.confirmed_at) z;

  return jsonb_build_object(
    'month', v_month,
    'label', to_char(v_month, 'FMMonth YYYY'),
    'enabled', publication_enabled(p_studio_id),
    'is_current', v_month = date_trunc('month', now() at time zone v_tz)::date,
    'is_past',    v_month < date_trunc('month', now() at time zone v_tz)::date,
    'published',  v_pub.id is not null,
    'published_at', v_pub.published_at,
    'published_by', v_pub.published_by,
    'auto', coalesce(v_pub.auto, false),
    -- Decision 139: opened for booking before the coaches are told.
    'opened_early', coalesce(v_pub.opened_early, false),
    'coaches_told_at', v_pub.coaches_told_at,
    'coaches_pending', coalesce(v_pub.opened_early, false) and v_pub.coaches_told_at is null,
    'classes', v_classes,
    'open_shifts', v_open,
    'bookings', v_booked,
    'booking_members', v_bk_members,
    'booking_classes', v_bk_classes,
    'instructors', v_instructors);
end $function$;

-- ---------------------------------------------------------------------------
-- member_book_list
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.member_book_list(p_studio_id uuid, p_member_id uuid, p_from timestamp with time zone, p_to timestamp with time zone, p_week_from timestamp with time zone, p_week_to timestamp with time zone, p_week_start date, p_week_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare
  r jsonb := '{}'::jsonb;
  v jsonb;
  v_occ class_occurrences[];
begin
  -- Decision 126 (b): ONE read of the classes, for the window and the week.
  begin
    select coalesce(array_agg(x), '{}') into v_occ
      from book_window_occurrences(least(p_from, p_week_from), greatest(p_to, p_week_to)) x;
  exception when others then v_occ := null; end;

  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', o.id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
             'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
             'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
             'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'location_id', l.id,
             'instructors', case when i.id is null then null else jsonb_build_object('display_name', i.display_name) end,
             -- Decision 139 (3): no coach yet in a month opened early.
             'coach_tba', (o.instructor_id is null and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)),
             'class_types', case when ct.id is null then null else jsonb_build_object('image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y) end,
             'class_series', case when cs.id is null then null else jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex) end,
             'rooms', case when rm.id is null then null else jsonb_build_object('name', rm.name) end)
             order by o.starts_at), '[]'::jsonb),
           jsonb_build_object(
             'coaches', coalesce(jsonb_object_agg(i.id, i.avatar_url) filter (where i.id is not null and i.avatar_url is not null), '{}'::jsonb),
             'class_types', coalesce(jsonb_object_agg(ct.id, ct.image_url) filter (where ct.id is not null and ct.image_url is not null), '{}'::jsonb))
      into v, r
      from unnest(v_occ) o
      left join instructors i on i.id = o.instructor_id
      left join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join rooms rm on rm.id = o.room_id
      left join locations l on l.id = o.location_id
     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to;
    r := jsonb_build_object('occurrences', v, 'photos', r);
  exception when others then r := jsonb_build_object('occurrences', null, 'photos', '{}'::jsonb); end;

  -- Each location once, not once per class.
  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_object_agg(l.id, jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
             'self_checkin_requires_location', l.self_checkin_requires_location)), '{}'::jsonb)
      into v from locations l
     where l.id in (select o.location_id from unnest(v_occ) o
                     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to);
    r := r || jsonb_build_object('locations', v);
  exception when others then r := r || jsonb_build_object('locations', '{}'::jsonb); end;

  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'starts_at', o.starts_at)), '[]'::jsonb) into v
      from unnest(v_occ) o where o.starts_at >= p_week_from and o.starts_at < p_week_to;
    r := r || jsonb_build_object('week', v);
  exception when others then r := r || jsonb_build_object('week', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]'::jsonb) into v
      from class_types where status = 'active';
    r := r || jsonb_build_object('types', v);
  exception when others then r := r || jsonb_build_object('types', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'display_name', display_name) order by display_name), '[]'::jsonb) into v
      from instructors where status = 'active';
    r := r || jsonb_build_object('instructors', v);
  exception when others then r := r || jsonb_build_object('instructors', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'status', status, 'occurrence_id', occurrence_id,
             'waitlist_position', waitlist_position)), '[]'::jsonb) into v
      from bookings where member_id = p_member_id and status in ('booked', 'waitlisted', 'attended');
    r := r || jsonb_build_object('mine', v);
  exception when others then r := r || jsonb_build_object('mine', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('starts_on', starts_on, 'ends_on', ends_on,
             'starts_at_time', starts_at_time, 'ends_at_time', ends_at_time, 'reason', reason)), '[]'::jsonb) into v
      from studio_closures where starts_on <= p_week_end and ends_on >= p_week_start;
    r := r || jsonb_build_object('closures', v);
  exception when others then r := r || jsonb_build_object('closures', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_peak_slots(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('peak', v);
  exception when others then r := r || jsonb_build_object('peak', null); end;

  begin r := r || jsonb_build_object('horizon', timetable_horizon(p_studio_id));
  exception when others then r := r || jsonb_build_object('horizon', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from occurrence_holds(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('holds', v);
  exception when others then r := r || jsonb_build_object('holds', null); end;

  begin r := r || jsonb_build_object('free_elig', free_first_eligibility(p_studio_id, p_member_id));
  exception when others then r := r || jsonb_build_object('free_elig', null); end;

  begin r := r || jsonb_build_object('announcements', member_announcements(p_studio_id));
  exception when others then r := r || jsonb_build_object('announcements', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from free_first_class_list(p_studio_id) x;
    r := r || jsonb_build_object('free_list', v);
  exception when others then r := r || jsonb_build_object('free_list', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('occurrence_id', occurrence_id)), '[]'::jsonb) into v
      from check_ins where member_id = p_member_id and checked_in_at >= p_from and checked_in_at < p_to;
    r := r || jsonb_build_object('checkins', v);
  exception when others then r := r || jsonb_build_object('checkins', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_pending_bookings(p_studio_id) x;
    r := r || jsonb_build_object('pending', v);
  exception when others then r := r || jsonb_build_object('pending', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_reservation_dues(p_studio_id) x;
    r := r || jsonb_build_object('dues', v);
  exception when others then r := r || jsonb_build_object('dues', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_flex_states(p_studio_id, p_from, p_to, null) x;
    r := r || jsonb_build_object('flex', v);
  exception when others then r := r || jsonb_build_object('flex', null); end;

  begin r := r || jsonb_build_object('coverage', member_coverage_window(p_studio_id, p_from, p_to));
  exception when others then r := r || jsonb_build_object('coverage', null); end;

  select to_jsonb(greatest(
           (select max(updated_at) from bookings where member_id = p_member_id),
           (select max(updated_at) from payments where member_id = p_member_id),
           (select max(updated_at) from memberships where member_id = p_member_id),
           (select max(updated_at) from xendit_purchases where member_id = p_member_id)))
    into v;
  r := r || jsonb_build_object('last_action', v);
  return r;
end $function$;

-- ---------------------------------------------------------------------------
-- free_first_eligible_classes_run
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.free_first_eligible_classes_run(p_studio_id uuid, p_member_id uuid, p_min_headcount integer DEFAULT 0)
 RETURNS TABLE(occurrence_id uuid, name text, starts_at timestamp with time zone, duration_min integer, room_name text, instructor_first text, instructor_avatar text, headcount integer, capacity integer, free_bookable boolean, occ_flex boolean, occ_paid_count integer, occ_min integer, occ_reached_minimum boolean, occ_committed boolean, occ_book_by text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare st studio_settings%rowtype; v_elig jsonb;
begin
  select * into st from studio_settings where studio_id = p_studio_id;
  v_elig := free_first_eligibility(p_studio_id, p_member_id);
  if not coalesce((v_elig ->> 'ok')::boolean, false) then return; end if;

  return query
  select o.id, o.name, o.starts_at,
         coalesce(ct.duration_minutes, 0),
         (select r.name from rooms r where r.id = o.room_id),
         -- Decision 139 (3): no coach yet in a month opened early.
         coalesce((select split_part(i.display_name, ' ', 1) from instructors i where i.id = o.instructor_id),
                  case when o.instructor_id is null and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)
                       then 'Coach to be announced' end),
         (select i.avatar_url from instructors i where i.id = o.instructor_id),
         coalesce(o.booked_count, 0), o.capacity,
         ( o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id) >= 1
           and (st.free_first_seats_per_class is null
                or (select count(*) from bookings b
                     where b.occurrence_id = o.id and b.status = 'booked'
                       and b.payment_source = 'comp'
                       and exists (select 1 from guest_passes gp
                                    where gp.guest_booking_id = b.id and gp.host_member_id is null))
                    < st.free_first_seats_per_class) ),
         coalesce((fsx.fs ->> 'flex')::boolean, false),
         (fsx.fs ->> 'paid_count')::int, (fsx.fs ->> 'min_bookings')::int,
         (fsx.fs ->> 'reached_minimum')::boolean, (fsx.fs ->> 'committed')::boolean,
         fsx.fs ->> 'book_by'
    from class_occurrences o
    cross join lateral (select occurrence_flex_state_run(o.id) as fs) fsx
    left join class_series ser on ser.id = o.series_id
    left join class_types  ct  on ct.id  = o.class_type_id
   where o.studio_id = p_studio_id
     and o.status = 'scheduled' and not o.hidden_from_members
     and o.starts_at > now()
     and o.starts_at <= now() + make_interval(days => coalesce(st.booking_window_days, 30))
     and o.starts_at >= now() + make_interval(mins => coalesce(st.booking_cutoff_minutes, 0))
     and occurrence_member_visible_run(o.id, p_member_id)
     and o.free_first_override is distinct from 'closed'
     and (o.free_first_override = 'open' or (
            (not coalesce(st.free_first_core_only, false)
             or coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end,
                         ser.guarantee_tier, case when ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier) = 'core')
            and (o.series_id is null or coalesce(ser.free_first_allowed, true))
          ))
     and not (not coalesce(st.free_first_peak_allowed, true) and occurrence_is_peak(o.id))
     and coalesce(o.booked_count, 0) >= p_min_headcount
   order by coalesce(o.booked_count, 0) desc, o.starts_at;
end $function$;

-- ---------------------------------------------------------------------------
-- schedule_post_data_run
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.schedule_post_data_run(p_studio_id uuid, p_from date, p_to date, p_core_only boolean DEFAULT false, p_instructor_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_name text; v_logo text;
  v_fmt text; v_footer text; v_hash text; v_flexmin int;
  v_days jsonb;
  v_coach_first text; v_coach_photo text;
begin
  select timezone, name, logo_url into v_tz, v_name, v_logo
    from studios where id = p_studio_id;
  if v_tz is null then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;
  if p_to < p_from then
    raise exception 'that range ends before it starts' using errcode = 'PT400';
  end if;
  if p_to - p_from > 62 then
    raise exception 'ask for at most 62 days at a time' using errcode = 'PT422';
  end if;

  -- The coach, when one is chosen. Cross-studio is refused — a studio may only
  -- post its own instructors.
  if p_instructor_id is not null then
    select nullif(split_part(coalesce(display_name, ''), ' ', 1), ''), avatar_url
      into v_coach_first, v_coach_photo
      from instructors where id = p_instructor_id and studio_id = p_studio_id;
    if not found then
      raise exception 'that instructor is not in this studio' using errcode = 'PT403';
    end if;
  end if;

  select coalesce(time_format, '24h'),
         coalesce(post_footer_line, 'Book on the app'),
         post_hashtags,
         coalesce(flex_min_bookings, 1)
    into v_fmt, v_footer, v_hash, v_flexmin
    from studio_settings where studio_id = p_studio_id;
  v_fmt    := coalesce(v_fmt, '24h');
  v_footer := coalesce(v_footer, 'Book on the app');
  v_flexmin := coalesce(v_flexmin, 1);

  with occ as (
    select o.id, o.starts_at, o.ends_at,
           (o.starts_at at time zone v_tz)::date as d,
           coalesce(nullif(o.name, ''), ct.name, 'Class') as cname,
           -- Decision 139 (3): no coach yet in a month opened early.
           coalesce(nullif(split_part(coalesce(i.display_name, ''), ' ', 1), ''),
                    case when o.instructor_id is null and class_open_without_coach(o.studio_id, o.starts_at, o.booked_count)
                         then 'Coach to be announced' end) as coach,
           coalesce(
             o.guarantee_tier,
             case when o.flex then 'flex'::guarantee_tier end,
             ser.guarantee_tier,
             case when ser.flex then 'flex'::guarantee_tier end,
             'core'::guarantee_tier)::text as tier,
           greatest(coalesce(o.capacity, 0) - occurrence_seats_taken(o.id), 0) as spots_left,
           -- Decision 22(f): how many more a flex class needs (null when it is
           -- not flex or is already running).
           (select case when (fs ->> 'flex')::boolean
                         and not (fs ->> 'reached_minimum')::boolean
                         and not (fs ->> 'committed')::boolean
                         and (fs ->> 'min_bookings')::int > (fs ->> 'paid_count')::int
                        then (fs ->> 'min_bookings')::int - (fs ->> 'paid_count')::int end
              from (select occurrence_flex_state_run(o.id) as fs) z) as needs
      from class_occurrences o
      left join class_series ser on ser.id = o.series_id
      left join class_types  ct  on ct.id  = o.class_type_id
      left join instructors  i   on i.id   = o.instructor_id
     where o.studio_id = p_studio_id
       and o.status = 'scheduled'
       and not o.hidden_from_members
       and (p_instructor_id is null or o.instructor_id = p_instructor_id)
       and (o.starts_at at time zone v_tz)::date between p_from and p_to
  ),
  filtered as (
    select * from occ where (not p_core_only) or tier = 'core'
  ),
  byday as (
    select d,
           count(*)::int as n,
           jsonb_agg(
             jsonb_build_object(
               'time',       fmt_clock(starts_at, v_tz, v_fmt),
               'end',        fmt_clock(ends_at, v_tz, v_fmt),
               'name',       cname,
               'coach',      coach,
               'tier',       tier,
               'spots_left', spots_left,
               'needs',      needs
             ) order by starts_at, cname
           ) as classes
      from filtered
     group by d
  )
  select coalesce(jsonb_agg(
           jsonb_build_object(
             'date',    to_char(d, 'YYYY-MM-DD'),
             'label',   to_char(d, 'FMDay FMDD Mon'),
             'count',   n,
             'classes', classes
           ) order by d), '[]'::jsonb)
    into v_days
    from byday;

  return jsonb_build_object(
    'studio_name', v_name,
    'logo_url',    v_logo,
    'time_zone',   v_tz,
    'time_format', v_fmt,
    'footer_line', v_footer,
    'hashtags',    v_hash,
    'flex_min',    v_flexmin,
    'coach_id',    p_instructor_id,
    'coach_first', v_coach_first,
    'coach_photo', v_coach_photo,
    'days',        v_days
  );
end $function$;

-- Grants. The two helpers and publish_month are new objects, born with the
-- default grants: closed by OID, then opened to exactly who needs them.
-- class_open_without_coach is read inside the occ_member_read policy, so
-- authenticated holds it (as it holds month_published). Every re-issue keeps
-- its ACL; asserted unchanged against a snapshot is not possible here, so the
-- client-role reach of each is asserted to be what it was.
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('class_open_without_coach', 'month_coaches_pending', 'publish_month') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    if r.proname = 'month_coaches_pending' then
      execute format('grant execute on function %s to service_role', r.sig);
    else
      execute format('grant execute on function %s to authenticated, service_role', r.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 3 then raise exception 'Decision 139: expected 3 new functions, found %', n; end if;

  -- Closed to client roles before and after: the internal senders, triggers and blocks.
  for r in select p.oid::regprocedure as sig, p.oid from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('notify_open_shifts', 'queue_instructor_assigned', 'queue_assignment_request',
                                'tg_record_class_pay', 'tg_flex_reached_minimum', 'tg_core_reached_minimum',
                                'daily_money_check', 'owner_today_block_run', 'owner_deciding_block_run',
                                'rebook_run', 'queue_class_moved',
                                'month_publication_facts', 'book_guest', 'month_coaches_pending',
                                'free_first_eligible_classes_run', 'schedule_post_data_run') loop
    if has_function_privilege('anon', r.oid, 'execute') or has_function_privilege('authenticated', r.oid, 'execute') then
      raise exception 'Decision 139: % is open to a client role', r.sig;
    end if;
  end loop;
  -- Nothing re-issued here is open to anon except public_schedule.
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('occurrence_member_visible_run', 'book_class', 'book_first_free', 'reserve_free_first', 'book_guest', 'book_group', 'add_walk_in', 'member_class_sheet', 'member_next_class_day', 'public_schedule', 'member_flex_states', 'book_window_occurrences', 'resend_month_roster', 'notify_open_shifts', 'queue_instructor_assigned', 'queue_assignment_request', 'tg_record_class_pay', 'tg_flex_reached_minimum', 'tg_core_reached_minimum', 'daily_money_check', 'owner_today_block_run', 'owner_deciding_block_run', 'rebook_run', 'run_cancelled_class_anyway', 'queue_class_moved', 'month_publication_facts', 'member_book_list', 'free_first_eligible_classes_run', 'schedule_post_data_run', 'publish_month', 'class_open_without_coach')
              and has_function_privilege('anon', p.oid, 'execute') loop
    if r.proname <> 'public_schedule' then
      raise exception 'Decision 139: % is open to anon', r.sig;
    end if;
  end loop;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'Decision 139: anon surface is %, expected 16', n; end if;
end $$;
