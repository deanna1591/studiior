-- creates: member_link_flags_run(uuid), staff_banner_member_counts(uuid)
-- re-issues: dashboard_kpis(uuid), dashboard_health(uuid), dashboard_tasks(uuid), members_list(uuid, text, text, text, integer)
--
-- Step 31, Decision 105 (a): dashboard member links show the members they
-- counted.
--   * member_link_flags_run (internal): one row per member the dashboard counts
--     (no test accounts, no creator-only members, nobody archived or deleted),
--     with can_book, attended_30d, joined_month, payment_failed, past_due,
--     never_invited and the health band. The counts and members_list both read
--     it, so a link opens exactly the members it counted.
--   * dashboard_kpis (Active members and its two lines), dashboard_health (the
--     bands) and dashboard_tasks (failed payments, never invited, now counting
--     members and linking to filter=never_invited) re-issued byte-faithfully
--     from migration 386 with their counts read from it.
--   * members_list re-issued byte-faithfully from migration 386 with the filter
--     arms can_book, attended_30d, joined_month, payment_failed, payment (the
--     same), past_due, never_invited and band:{band}; it returns filter and
--     filter_known so the page can say when a value is unknown.
--   * staff_banner_member_counts (desk-up): the banner's failed payment and
--     past due lines, counted as members from the same rows.
-- No new anon surface: anon stays exactly sixteen.

-- ---------------------------------------------------------------------------
-- The shared rows. Internal: revoked from public, anon and authenticated below.
-- ---------------------------------------------------------------------------
create or replace function member_link_flags_run(p_studio_id uuid)
returns table (
  id uuid, can_book boolean, attended_30d boolean, joined_month boolean,
  payment_failed boolean, past_due boolean, never_invited boolean, health_band text
)
language sql stable security definer set search_path = public
as $$
  select mpo.id,
         coalesce(mpo.plan_state in ('on_plan','expiring'), false),
         coalesce(mpo.last_visit_at >= now() - interval '30 days', false),
         coalesce(mpo.joined_on >= date_trunc('month', studio_today(p_studio_id))::date, false),
         exists (select 1 from payments p
                  where p.studio_id = p_studio_id and p.member_id = mpo.id and p.status = 'failed'
                    and p.created_at >= now() - interval '30 days'),
         exists (select 1 from memberships ms
                  where ms.studio_id = p_studio_id and ms.member_id = mpo.id and ms.status = 'past_due'),
         coalesce(mpo.status = 'active', false) and mpo.user_id is null and coalesce(mpo.email, '') <> ''
           and not exists (select 1 from member_invites i where i.member_id = mpo.id),
         mpo.health_band
    from member_plan_overview(p_studio_id) mpo
    join members m on m.id = mpo.id
   -- Decision 97 (b): test accounts are not counted. Decision 134 (b): nor creator-only members.
   where not coalesce(m.is_test_account, false)
     and not coalesce(mpo.creator_only, false);
$$;

-- ---------------------------------------------------------------------------
-- The banner's two member counts. Desk-up, like the Members page it links to.
-- ---------------------------------------------------------------------------
create or replace function staff_banner_member_counts(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s members' using errcode = 'PT403';
  end if;
  return (select jsonb_build_object(
            'payment_failed', count(*) filter (where f.payment_failed),
            'past_due',       count(*) filter (where f.past_due))
            from member_link_flags_run(p_studio_id) f);
end $$;

CREATE OR REPLACE FUNCTION public.dashboard_kpis(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_currency char(3); v_today date; v_dayname text;
  v_t0 timestamptz; v_t1 timestamptz; v_p0 timestamptz; v_p1 timestamptz;
  v_cards jsonb := '[]'::jsonb;
  v_rev_today bigint; v_rev_prior bigint; v_rev_ever bigint;
  v_bk_today int; v_bk_prior int; v_bk_ever int;
  v_att_num int; v_att_den int; v_att_pnum int; v_att_pden int;
  v_active int; v_attended_30d int; v_joined_m int; v_members_ever int;
  v_at_risk int; v_banded int;
  v_occ_b bigint; v_occ_c bigint; v_occ_pb bigint; v_occ_pc bigint;
  v_months int; v_forecast bigint;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'the dashboard is for owners and managers'
      using errcode = 'PT403';
  end if;
  select s.timezone, s.currency into v_tz, v_currency
    from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;

  v_today := studio_today(p_studio_id);
  select day_start, day_end into v_t0, v_t1 from studio_day_bounds(p_studio_id, v_today);
  select day_start, day_end into v_p0, v_p1 from studio_day_bounds(p_studio_id, v_today - 7);
  v_dayname := 'last ' || trim(to_char(v_today, 'Day'));

  -- 1. Today's revenue -- unchanged figure (studio_revenue_between is the sum of
  -- every succeeded/partially-refunded payment in today's bounds), now opening
  -- the per-payment list whose total is that same number.
  v_rev_today := studio_revenue_between(p_studio_id, v_t0, v_t1);
  v_rev_prior := studio_revenue_between(p_studio_id, v_p0, v_p1);
  select coalesce(sum(p.amount_cents), 0)::bigint into v_rev_ever
    from payments p where p.studio_id = p_studio_id
     and p.status in ('succeeded', 'partially_refunded');

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'revenue_today', 'label', 'Today''s revenue',
    'state', case when v_rev_ever = 0 then 'empty' else 'ok' end,
    'kind', 'money', 'value', v_rev_today, 'currency', v_currency,
    'trend', dashboard_trend(v_rev_today, v_rev_prior, v_dayname),
    'href', '/dashboard/revenue/today',
    'empty_hint', 'Once you take your first payment this shows what came in today, against the same day last week.'));

  -- 2. Today's bookings -- SEATS IN TODAY'S CLASSES (Decision 86), not bookings
  -- made today. The same set the Today's classes list shows: a seat on a
  -- non-cancelled occurrence starting today, held or taken or already attended.
  select count(*) into v_bk_today
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and b.status in ('booked','attended','no_show','pending_payment')
     and o.starts_at >= v_t0 and o.starts_at < v_t1;
  select count(*) into v_bk_prior
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and b.status in ('booked','attended','no_show','pending_payment')
     and o.starts_at >= v_p0 and o.starts_at < v_p1;
  select count(*) into v_bk_ever from bookings b where b.studio_id = p_studio_id;

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'bookings_today', 'label', 'Today''s bookings',
    'state', case when v_bk_ever = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_bk_today,
    'trend', dashboard_trend(v_bk_today, v_bk_prior, v_dayname),
    'href', '/dashboard/classes',
    'empty_hint', 'Seats in today''s classes. Nobody has booked anything yet, so invite your members and this starts moving.'));

  -- 3. Attendance -- of the seats on classes that have ALREADY ENDED today, how
  -- many came. ends_at, not starts_at: a class in progress has nobody to mark
  -- a no-show yet.
  select count(*) filter (where b.status = 'attended'),
         count(*) filter (where b.status in ('attended','no_show','booked'))
    into v_att_num, v_att_den
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_t0 and o.starts_at < v_t1 and o.ends_at <= now();
  select count(*) filter (where b.status = 'attended'),
         count(*) filter (where b.status in ('attended','no_show','booked'))
    into v_att_pnum, v_att_pden
    from bookings b join class_occurrences o on o.id = b.occurrence_id
   where b.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_p0 and o.starts_at < v_p1;

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'attendance_today', 'label', 'Attendance',
    'sub', 'Turned up, of those booked in',
    'state', case when v_att_den = 0 then 'empty' else 'ok' end,
    'kind', 'percent',
    'value', case when v_att_den = 0 then null else round(100.0 * v_att_num / v_att_den) end,
    'trend', case when v_att_den = 0 or v_att_pden = 0 then null
                  else dashboard_trend(round(100.0 * v_att_num / v_att_den),
                                       round(100.0 * v_att_pnum / v_att_pden), v_dayname) end,
    'href', '/dashboard/classes?ended=1',
    'empty_hint', 'Once a class with people booked into it has ended today, this shows how many of them came.'));

  -- 4. Active members -- WHO CAN BOOK RIGHT NOW (a live plan or classes left).
  -- Decision 105 (a): the card and its two lines count member_link_flags_run,
  -- the same rows members_list filters on, so each link opens exactly the
  -- members it counted. Test accounts (97 (b)) and creator-only members
  -- (134 (b)) are left out there.
  select
    count(*) filter (where f.can_book),
    count(*) filter (where f.attended_30d),
    count(*) filter (where f.joined_month),
    count(*)
  into v_active, v_attended_30d, v_joined_m, v_members_ever
  from member_link_flags_run(p_studio_id) f;

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'active_members', 'label', 'Active members',
    'sub', v_attended_30d || ' came in the last 30 days',
    'state', case when v_members_ever = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_active,
    'href', '/members?filter=can_book',
    'links', jsonb_build_array(
      jsonb_build_object('label', v_attended_30d || ' came in the last 30 days',
                         'href', '/members?filter=attended_30d'),
      jsonb_build_object('label', v_joined_m || ' joined this month',
                         'href', '/members?filter=joined_month')),
    'empty_hint', 'Nobody on the books yet. Import your members or add one at the desk, and this counts everyone who can book.'));

  -- 5. Members at risk -- opens the retention board at its at-risk section.
  select count(*) filter (where m.health_band = 'at_risk'),
         count(*) filter (where m.health_band is not null)
    into v_at_risk, v_banded
    from members m where m.studio_id = p_studio_id and m.status <> 'archived' and not m.is_test_account
      and not coalesce(member_is_creator_only(m.id), false);

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'members_at_risk', 'label', 'Members at risk',
    'sub', case when v_at_risk > 0 then 'Needs attention' else null end,
    'state', case when v_banded = 0 then 'empty' else 'ok' end,
    'kind', 'count', 'value', v_at_risk,
    'tone', case when v_at_risk > 0 then 'amber' else 'normal' end,
    'href', '/retention#at_risk',
    'empty_hint', 'Health is worked out overnight from each member''s own attendance rhythm. Once there are a few visits between them, anyone slipping shows up here.'));

  -- 6. Average class occupancy -- seats filled over capacity across classes that
  -- RAN in the last 30 days; opens the per-class list, emptiest first.
  select coalesce(sum(o.booked_count),0)::bigint, coalesce(sum(o.capacity),0)::bigint
    into v_occ_b, v_occ_c
    from class_occurrences o
   where o.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_t0 - interval '30 days' and o.starts_at <= least(v_t1, now());
  select coalesce(sum(o.booked_count),0)::bigint, coalesce(sum(o.capacity),0)::bigint
    into v_occ_pb, v_occ_pc
    from class_occurrences o
   where o.studio_id = p_studio_id and o.status <> 'cancelled'
     and o.starts_at >= v_t0 - interval '60 days' and o.starts_at < v_t0 - interval '30 days';

  v_cards := v_cards || jsonb_build_array(jsonb_build_object(
    'key', 'avg_occupancy', 'label', 'Average class occupancy',
    'sub', 'Last 30 days',
    'state', case when v_occ_c = 0 then 'empty' else 'ok' end,
    'kind', 'percent',
    'value', case when v_occ_c = 0 then null else round(100.0 * v_occ_b / v_occ_c) end,
    'trend', case when v_occ_c = 0 or v_occ_pc = 0 then null
                  else dashboard_trend(round(100.0 * v_occ_b / v_occ_c),
                                       round(100.0 * v_occ_pb / v_occ_pc),
                                       'the 30 days before') end,
    'href', '/dashboard/occupancy',
    'empty_hint', 'How full your classes run, averaged over a month. Fills in once classes with bookings have taken place.'));

  -- 7. This month, projected -- unchanged.
  select count(*) into v_months from (
    select 1 from payments p
     where p.studio_id = p_studio_id and p.status in ('succeeded','partially_refunded')
       and coalesce(p.paid_at, p.created_at)
           < (date_trunc('month', v_today)::date::timestamp at time zone v_tz)
     group by date_trunc('month', (coalesce(p.paid_at, p.created_at) at time zone v_tz))
  ) x;

  if v_months >= dashboard_forecast_min_months() then
    v_forecast := dashboard_forecast_cents(p_studio_id);
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'key', 'revenue_forecast', 'label', 'This month, projected',
      'sub', 'From ' || v_months || ' complete months and what is already agreed',
      'state', 'ok', 'kind', 'money', 'value', v_forecast, 'currency', v_currency,
      'href', '/dashboard/revenue', 'forecast', true));
  end if;

  return jsonb_build_object(
    'today', v_today, 'currency', v_currency, 'cards', v_cards,
    'forecast_months_needed', dashboard_forecast_min_months(),
    'forecast_months_have', v_months);
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_health(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_bands jsonb; v_total int; v_banded int; v_computed timestamptz;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'member health is for owners and managers' using errcode = 'PT403';
  end if;

  -- Decision 105 (a): counted over member_link_flags_run, the rows the
  -- /members?band= filter lists (no test accounts, no creator-only members,
  -- nobody archived or deleted).
  select count(*), count(*) filter (where f.health_band is not null), max(m.health_computed_at)
    into v_total, v_banded, v_computed
    from member_link_flags_run(p_studio_id) f join members m on m.id = f.id;

  select jsonb_agg(jsonb_build_object(
           'band', b.band, 'count', coalesce(c.n, 0),
           'href', '/members?band=' || b.band) order by b.ord)
    into v_bands
    from (values ('healthy',1),('new',2),('drifting',3),('at_risk',4),
                 ('insufficient_history',5)) b(band, ord)
    left join (
      select f.health_band, count(*)::int n from member_link_flags_run(p_studio_id) f
       where f.health_band is not null
       group by 1) c on c.health_band = b.band;

  return jsonb_build_object(
    'state', case when v_total = 0 then 'empty'
                  when v_banded = 0 then 'not_computed' else 'ok' end,
    'bands', v_bands, 'total', v_total, 'banded', v_banded,
    'not_computed', v_total - v_banded,
    'computed_at', v_computed,
    'empty_hint', 'Every member gets a band and a reason in plain words — who is settled, who is slipping, and why. Add or import members and it starts working overnight.',
    'not_computed_hint', 'Nobody has a band yet. Bands are worked out overnight from each member''s own attendance rhythm, so this fills in after the first pass.');
end $function$;

CREATE OR REPLACE FUNCTION public.dashboard_tasks(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_today date; v_now timestamptz; v_soon timestamptz;
  v_tasks jsonb := '[]'::jsonb;
  n int; v_unconf jsonb; v_cycle jsonb; r record; v_win int;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'the action centre is for owners and managers'
      using errcode = 'PT403';
  end if;
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;

  v_today := studio_today(p_studio_id);
  select day_start into v_now  from studio_day_bounds(p_studio_id, v_today);
  select day_start into v_soon from studio_day_bounds(p_studio_id, v_today + 7);

  -- 1. A class with people booked and nobody teaching it. Ranked first for
  --    migration 049's reason: a declined card can wait until Thursday, a
  --    7am class with eight people in it cannot.
  select count(*) into n from class_occurrences o
   where o.studio_id = p_studio_id and o.status = 'scheduled'
     and o.staffing = 'open' and o.booked_count > 0
     and o.starts_at >= now() and o.starts_at < v_soon;
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','unstaffed_booked','urgency','urgent','count',n,
      'title', n || case when n = 1 then ' class has people booked and nobody teaching it'
                         else ' classes have people booked and nobody teaching them' end,
      'detail','In the next seven days.',
      'href','/shifts','action','Find cover'));
  end if;

  -- 2. Cover requests nobody has answered. Decision 18: staff always approve,
  --    so an unanswered request is the studio's, not the instructor's.
  select count(*) into n from cover_requests c
   where c.studio_id = p_studio_id and c.status = 'pending';
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','cover_pending',
      'urgency', case when exists (select 1 from cover_requests c2
                                    where c2.studio_id = p_studio_id
                                      and c2.status = 'pending' and c2.escalated_at is not null)
                      then 'urgent' else 'soon' end,
      'count',n,
      'title', n || (case when n = 1 then ' instructor has' else ' instructors have' end)
               || ' asked for cover',
      'detail','Nobody has answered yet.',
      'href','/shifts/cover','action','Answer'));
  end if;

  -- 3. Instructors applying for open shifts. Decision 17 — the shift stays
  --    open until somebody approves, so an unanswered application is a class
  --    still unstaffed with a volunteer already waiting.
  select count(*) into n from shift_applications a
   where a.studio_id = p_studio_id and a.status = 'pending';
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','applications_pending','urgency','soon','count',n,
      'title', n || (case when n = 1 then ' instructor has' else ' instructors have' end)
               || ' applied for an open class',
      'detail','Approving one declines the rest for that class.',
      'href','/shifts','action','Review'));
  end if;

  -- 4. Availability months waiting to be approved. Until somebody does, the
  --    submitted pattern narrows nothing (migration 066).
  select count(*) into n from availability_submissions s
   where s.studio_id = p_studio_id and s.status = 'submitted';
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','availability_to_review','urgency','soon','count',n,
      'title', n || (case when n = 1 then ' availability month is' else ' availability months are' end)
               || ' waiting on you',
      'detail','A submitted month does nothing until it is approved.',
      'href','/availability','action','Review'));
  end if;

  -- 5. This week's unconfirmed classes, composed by unconfirmed_summary() so
  --    the escalation email, /availability and this line cannot phrase the
  --    same fact three slightly different ways.
  v_unconf := unconfirmed_summary(p_studio_id);
  if coalesce((v_unconf ->> 'classes')::int, 0) > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','week_unconfirmed','urgency','soon',
      'count',(v_unconf ->> 'classes')::int,
      'title', v_unconf ->> 'line',
      'detail','They have been asked. Nothing is released.',
      'href','/availability','action','See who'));
  end if;

  -- 6. Money that failed. Decision 4's grace period is running while this sits.
  --    Decision 105 (a): members with a failed payment, the rows
  --    /members?filter=payment_failed lists.
  select count(*) into n from member_link_flags_run(p_studio_id) f where f.payment_failed;
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','payments_failed','urgency','urgent','count',n,
      'title', n || (case when n = 1 then ' member has' else ' members have' end) || ' a failed payment',
      'detail','In the last thirty days. They cannot book while it stands.',
      'href','/members?filter=payment_failed','action','See who'));
  end if;

  -- 7. Members who have never been invited to the app. Migration 073 made
  --    this group knowable for the first time; before it, nobody could tell
  --    "not asked" from "asked and ignored".
  --    Decision 105 (a): the rows /members?filter=never_invited lists.
  select count(*) into n from member_link_flags_run(p_studio_id) f where f.never_invited;
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','never_invited','urgency','whenever','count',n,
      'title', n || (case when n = 1 then ' member has' else ' members have' end)
               || ' never been invited to the app',
      'detail','They cannot book for themselves until they are.',
      'href','/members?filter=never_invited','action','Invite them'));
  end if;

  -- 8. Setup, while it is unfinished. It leaves this list the moment it is
  --    done — a permanent link to a one-time job is clutter every day after
  --    the first, which is why the rail already drops it.
  -- studio_setup_state() returns an OBJECT keyed by item, not an array under
  -- 'items'. Reading it the other way was a silent no-op — `-> 'items'` is
  -- null, jsonb_array_elements(null) yields no rows and raises nothing, so the
  -- setup task never appeared and nothing said why. Found by opening the
  -- screen as a studio whose setup was plainly unfinished.
  select count(*) into n
    from jsonb_each(studio_setup_state(p_studio_id)) as e(key, item)
   where (item ->> 'done')::boolean is not true
     and (item ->> 'optional')::boolean is not true
     and (item ->> 'dismissed')::boolean is not true;
  if n > 0 then
    v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
      'key','setup_incomplete','urgency','whenever','count',n,
      'title', n || (case when n = 1 then ' setup step is' else ' setup steps are' end) || ' left',
      'detail','Members cannot book until the essentials are in.',
      'href','/setup','action','Finish setup'));
  end if;

  -- 9. Decision 25: a month that is not published and is about to start, or
  --    has started. Members cannot see or book it, and nothing in this app
  --    looks wrong. Absent entirely for a studio with the switch off. Within
  --    fourteen days — or the brief's own window, whichever is wider — it is
  --    worth a row; within the brief's window, or once started, it is urgent.
  if publication_enabled(p_studio_id) then
    v_win := greatest(14, insight_threshold(p_studio_id, 'month_unpublished_days')::int);
    for r in
      select m.month, m.n
        from (
          select date_trunc('month', o.starts_at at time zone v_tz)::date as month, count(*)::int as n
            from class_occurrences o
           where o.studio_id = p_studio_id and o.status = 'scheduled' and o.starts_at >= now()
           group by 1) m
       where m.month >= date_trunc('month', v_today)::date
         and m.month <= v_today + v_win
         and not exists (select 1 from schedule_publications sp
                          where sp.studio_id = p_studio_id and sp.month = m.month)
       order by m.month
    loop
      v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
        'key','month_unpublished',
        'urgency', case when r.month <= v_today + insight_threshold(p_studio_id, 'month_unpublished_days')::int
                        then 'urgent' else 'soon' end,
        'count', r.n,
        'title', to_char(r.month, 'FMMonth') ||
                 case when r.month <= v_today then ' has started and is not published'
                      else ' is not published' end,
        'detail', r.n || (case when r.n = 1 then ' class members' else ' classes members' end)
                  || ' cannot see or book.',
        'href','/publish?m=' || to_char(r.month, 'YYYY-MM'),'action','Publish it'));
    end loop;

    -- 10. Rosters sent and not confirmed, for a month within a fortnight (or
    --     the brief's window).
    v_win := greatest(14, insight_threshold(p_studio_id, 'roster_unconfirmed_days')::int);
    select count(*) into n
      from roster_confirmations rc
      join instructors i on i.id = rc.instructor_id and i.status = 'active'
     where rc.studio_id = p_studio_id
       and rc.notified_at is not null and rc.confirmed_at is null
       and rc.month > v_today and rc.month <= v_today + v_win;
    if n > 0 then
      v_tasks := v_tasks || jsonb_build_array(jsonb_build_object(
        'key','rosters_unconfirmed','urgency','soon','count',n,
        'title', n || (case when n = 1 then ' instructor has' else ' instructors have' end)
                 || ' not confirmed next month',
        'detail','They were sent their classes and have not said yes.',
        'href','/publish','action','See who'));
    end if;
  end if;

  -- Ranked at the end, not by the order they were gathered in. A failed
  -- payment is urgent and is collected sixth; a list whose order is an
  -- accident of how it was built is one an owner reads top to bottom and
  -- acts on in the wrong order.
  select coalesce(jsonb_agg(t order by
           case t ->> 'urgency' when 'urgent' then 0 when 'soon' then 1 else 2 end,
           (t ->> 'count')::int desc), '[]'::jsonb)
    into v_tasks from jsonb_array_elements(v_tasks) t;

  return jsonb_build_object(
    'state', case when jsonb_array_length(v_tasks) = 0 then 'clear' else 'ok' end,
    'tasks', v_tasks,
    'clear_hint', 'Nothing needs you. Cover requests, shift applications, availability to approve and failed payments all land here.',
    -- Named rather than half-built. A checkbox nothing else can see is the
    -- shape of bug this file exists to avoid.
    'not_built', 'Tasks you write yourself are not here — everything in this list is derived from something real, so it disappears when you deal with it.');
end $function$;

CREATE OR REPLACE FUNCTION public.members_list(p_studio_id uuid, p_search text DEFAULT ''::text, p_filter text DEFAULT 'all'::text, p_sort text DEFAULT 'attention'::text, p_page integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_country text;
  v_today date;
  v_tz text;
  v_q text := btrim(coalesce(p_search, ''));
  v_digits text := regexp_replace(coalesce(p_search, ''), '\D', '', 'g');
  v_page int := greatest(coalesce(p_page, 1), 1);
  v_size int := 500;
  v_result jsonb;
  -- Decision 105 (a): every value a dashboard or banner link can pass.
  v_filter text := coalesce(p_filter, 'all');
  v_known boolean := coalesce(p_filter, 'all') in (
    'all','active','leads','unpaid','free_pending','attention','creators','deleted',
    'can_book','attended_30d','joined_month','payment_failed','payment','past_due','never_invited',
    'band:healthy','band:new','band:drifting','band:at_risk','band:insufficient_history');
begin
  if not (is_desk_up(p_studio_id) or is_service_context()) then
    raise exception 'that is another studio''s members' using errcode = 'PT403';
  end if;
  select timezone, country into v_tz, v_country from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  with base as (
    select * from member_plan_overview(p_studio_id)
  ),
  -- Decision 105 (a): the same rows the dashboard counts read.
  lf as (
    select * from member_link_flags_run(p_studio_id)
  ),
  ph as (
    select m.id, m.phone, m.email_status,
           normalise_name(coalesce(m.first_name,'') || ' ' || coalesce(m.last_name,'')) as nn,
           btrim(coalesce(m.last_name,'')) as ln,
           normalise_phone(m.phone, v_country) as np
      from members m
     where m.studio_id = p_studio_id and m.deleted_at is null
  ),
  dup_name as (
    select nn from ph where ln <> '' and nn is not null group by nn having count(*) > 1
  ),
  dup_phone as (
    select np from ph where np is not null group by np having count(*) > 1
  ),
  dup as (
    select p.id,
           (exists (select 1 from dup_name d where d.nn = p.nn and p.ln <> '')
            or exists (select 1 from dup_phone d where d.np = p.np)) as has_duplicate
      from ph p
  ),
  fee_due as (
    select distinct b.member_id
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
      join members mb on mb.id = b.member_id
     where b.studio_id = p_studio_id
       and b.status = 'booked' and b.payment_source = 'comp'
       and mb.reservation_fee_waived_at is null and not b.reservation_fee_waived
       and st.free_first_reservation_from is not null
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()
       and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
       and not exists (select 1 from payments p where p.booking_id = b.id and p.kind = 'reservation_fee'
                        and p.status in ('succeeded','partially_refunded'))
  ),
  needs_waiver as (
    select m.id
      from members m
     where m.studio_id = p_studio_id and m.deleted_at is null
       and coalesce((select require_waiver from studio_settings where studio_id = p_studio_id), false)
       and exists (select 1 from waiver_versions wv where wv.studio_id = p_studio_id)
       and (
         m.waiver_signed_at is null
         or exists (
           select 1 from waiver_versions wv
            where wv.studio_id = p_studio_id and wv.requires_resign
              and wv.created_at = (select max(created_at) from waiver_versions where studio_id = p_studio_id)
              and not exists (select 1 from waiver_signatures ws where ws.member_id = m.id and ws.version_id = wv.id))
       )
       and exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                    where b.member_id = m.id and b.status in ('booked','attended','pending_payment','waitlisted')
                      and o.starts_at > now())
  ),
  rows as (
    select base.id, base.first_name, base.last_name, base.email, ph.phone, ph.email_status,
           base.status, base.lifetime_visits, base.last_visit_at, base.user_id,
           base.health_band, base.health_reason,
           base.current_plan_name, base.plan_type, base.expires_on, base.credits_remaining,
           base.plan_state, base.complimentary, base.free_stage, base.has_unpaid_booking,
           base.joined_on, base.reservation_fee_waived,
           coalesce(dup.has_duplicate, false) as has_duplicate,
           (fee_due.member_id is not null) as has_fee_due,
           (needs_waiver.id is not null) as needs_waiver,
           false as deleted,
           coalesce(base.creator_only, false) as creator_only
      from base
      left join ph on ph.id = base.id
      left join dup on dup.id = base.id
      left join fee_due on fee_due.member_id = base.id
      left join needs_waiver on needs_waiver.id = base.id
  ),
  del as (
    select m.id, m.first_name, m.last_name, m.email, m.phone, m.email_status,
           'deleted'::text as status, 0 as lifetime_visits, null::timestamptz as last_visit_at,
           m.user_id, null::text as health_band, null::text as health_reason,
           null::text as current_plan_name, null::text as plan_type,
           null::date as expires_on, null::int as credits_remaining, 'none'::text as plan_state,
           false as complimentary, null::text as free_stage, false as has_unpaid_booking,
           m.joined_on, false as reservation_fee_waived, false as has_duplicate,
           false as has_fee_due, false as needs_waiver, true as deleted,
           false as creator_only,
           m.deleted_at, m.merged_into
      from members m
     where m.studio_id = p_studio_id and m.deleted_at is not null
  ),
  searched as (
    select r.* from rows r
     where v_q = ''
        or (coalesce(r.first_name,'') || ' ' || coalesce(r.last_name,'')) ilike '%' || v_q || '%'
        or coalesce(r.email,'') ilike '%' || v_q || '%'
        or (length(v_digits) >= 4 and regexp_replace(coalesce(r.phone,''), '\D', '', 'g') like '%' || v_digits || '%')
  ),
  searched_del as (
    select d.* from del d
     where v_q = ''
        or (coalesce(d.first_name,'') || ' ' || coalesce(d.last_name,'')) ilike '%' || v_q || '%'
        or coalesce(d.email,'') ilike '%' || v_q || '%'
        or (length(v_digits) >= 4 and regexp_replace(coalesce(d.phone,''), '\D', '', 'g') like '%' || v_digits || '%')
  ),
  counts as (
    select jsonb_build_object(
      -- Decision 134 (b): creator-only members are in no chip but their own.
      'all',           count(*) filter (where not creator_only),
      'active',        count(*) filter (where not creator_only and status = 'active'),
      'leads',         count(*) filter (where not creator_only and status = 'lead'),
      'unpaid',        count(*) filter (where not creator_only and has_unpaid_booking),
      'free_pending',  count(*) filter (where not creator_only and plan_state = 'free_only' and free_stage = 'booked'),
      'attention',     count(*) filter (where not creator_only and (has_fee_due or has_duplicate or needs_waiver)),
      'creators',      count(*) filter (where creator_only),
      'deleted',       (select count(*) from searched_del)
    ) as c from searched
  ),
  filtered as (
    select * from (
      select s.*, null::timestamptz as deleted_at, null::uuid as merged_into from searched s
       where case when p_filter = 'creators' then creator_only
                  else not creator_only and case p_filter
               when 'active'       then status = 'active'
               when 'leads'        then status = 'lead'
               when 'unpaid'       then has_unpaid_booking
               when 'free_pending' then plan_state = 'free_only' and free_stage = 'booked'
               when 'attention'    then has_fee_due or has_duplicate or needs_waiver
               -- Decision 105 (a): the dashboard and banner links.
               when 'can_book'       then exists (select 1 from lf where lf.id = s.id and lf.can_book)
               when 'attended_30d'   then exists (select 1 from lf where lf.id = s.id and lf.attended_30d)
               when 'joined_month'   then exists (select 1 from lf where lf.id = s.id and lf.joined_month)
               when 'payment_failed' then exists (select 1 from lf where lf.id = s.id and lf.payment_failed)
               when 'payment'        then exists (select 1 from lf where lf.id = s.id and lf.payment_failed)
               when 'past_due'       then exists (select 1 from lf where lf.id = s.id and lf.past_due)
               when 'never_invited'  then exists (select 1 from lf where lf.id = s.id and lf.never_invited)
               else case when v_known and p_filter like 'band:%'
                         then exists (select 1 from lf where lf.id = s.id and lf.health_band = substr(p_filter, 6))
                         else true end
             end end
         and p_filter <> 'deleted'
      union all
      select sd.* from searched_del sd where p_filter = 'deleted'
    ) u
    order by
      case when p_sort = 'name' then lower(coalesce(u.first_name,'') || ' ' || coalesce(u.last_name,'')) end asc,
      case when p_sort = 'last_visit' then u.last_visit_at end desc nulls last,
      case when p_sort = 'joined' then u.joined_on end desc nulls last,
      case when p_sort not in ('name','last_visit','joined')
           then (case when (u.has_fee_due or u.has_duplicate or u.needs_waiver or u.has_unpaid_booking) then 0 else 1 end) end asc,
      u.last_visit_at desc nulls last,
      lower(coalesce(u.first_name,''))
  )
  select jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(row_to_json(f)) from (
        select * from filtered offset (v_page - 1) * v_size limit v_size
      ) f
    ), '[]'::jsonb),
    'counts', (select c from counts),
    'total', (select count(*) from filtered),
    'page', v_page,
    'page_size', v_size,
    -- Decision 105 (a): an unknown value lists everyone, and says so.
    'filter', case when v_known then v_filter else 'all' end,
    'filter_known', v_known
  ) into v_result;

  return v_result;
end $function$;

-- ---------------------------------------------------------------------------
-- Grants, by OID. The re-issues keep their ACLs (create or replace).
-- ---------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname in ('member_link_flags_run', 'staff_banner_member_counts') loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
    if r.proname = 'staff_banner_member_counts' then
      execute format('grant execute on function %s to authenticated', r.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'expected 2 functions, matched %', n; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('authenticated', 'member_link_flags_run(uuid)', 'execute')
     or has_function_privilege('anon', 'staff_banner_member_counts(uuid)', 'execute') then
    raise exception 'a Decision 105 (a) function is reachable by the wrong role';
  end if;
  if not has_function_privilege('authenticated', 'staff_banner_member_counts(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'members_list(uuid, text, text, text, integer)', 'execute')
     or not has_function_privilege('authenticated', 'dashboard_kpis(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'dashboard_tasks(uuid)', 'execute')
     or not has_function_privilege('authenticated', 'dashboard_health(uuid)', 'execute') then
    raise exception 'a reader lost its authenticated grant';
  end if;
end $$;
