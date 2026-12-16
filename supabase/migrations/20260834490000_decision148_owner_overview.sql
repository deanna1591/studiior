-- Decision 148: the owner overview charts.
-- creates: class_money_run(uuid, date), owner_overview_run(uuid, timestamptz, boolean), owner_overview(uuid, boolean), class_overview_run(uuid, timestamptz, boolean), class_overview(uuid, boolean)
--
-- Read only. Two pages, one read each. Nothing here writes an amount, a class,
-- a booking or a setting. Every day, week and month is the studio's own.

-- -----------------------------------------------------------------------------
-- 1. What the seats used in each class were worth. The Decision 147 values
--    (class_plan_slots_run), one row per class and for any period. The suite
--    holds the two to the same totals.
-- -----------------------------------------------------------------------------
create function class_money_run(p_studio_id uuid, p_from date)
returns table (occurrence_id uuid, starts_at timestamptz, day date, seats int, free_seats int, income_cents numeric)
language sql stable security definer set search_path to 'public'
as $$
  with s as (
    select st.id, st.timezone as tz, (now() at time zone st.timezone)::date as today
      from studios st where st.id = p_studio_id
  ),
  occ as (
    select o.id, o.starts_at, (o.starts_at at time zone s.tz)::date as day
      from class_occurrences o cross join s
     where o.studio_id = p_studio_id and o.status <> 'cancelled' and not coalesce(o.is_demo, false)
       and o.starts_at >= (p_from::timestamp at time zone s.tz)
  ),
  dropin as (
    select min(p.price_cents) as cents from membership_plans p
     where p.studio_id = p_studio_id and p.type = 'drop_in' and p.status = 'active' and p.price_cents > 0
  ),
  bk as (
    select b.* from bookings b join occ on occ.id = b.occurrence_id
     where b.status in ('attended', 'no_show', 'late_cancelled')
       and not coalesce(b.is_join, false) and not coalesce(b.is_demo, false)
  ),
  ms_value as (
    select ms.id,
           case when coalesce(ms.complimentary, false) then 0
                when coalesce(pl.credits, 0) > 0 then (ms.price_cents + coalesce(cr.cents, 0))::numeric / pl.credits
                when pl.type = 'recurring' and coalesce(pl.credits_per_period, 0) > 0
                  then ms.price_cents::numeric / pl.credits_per_period
                when pl.type = 'recurring'
                  then least(ms.price_cents::numeric
                         / (case when mm.months >= 1 then greatest(us.n::numeric / mm.months, 1) else 12 end
                            * greatest(per.months, 0.25)),
                         coalesce(d.cents, ms.price_cents)::numeric)
                else 0 end as cents
      from (select distinct membership_id from bk where membership_id is not null) x
      join memberships ms on ms.id = x.membership_id
      join membership_plans pl on pl.id = ms.plan_id
      cross join s left join dropin d on true
      left join lateral (select sum(p.credit_applied_cents) as cents from payments p
                          where p.membership_id = ms.id and p.status = 'succeeded') cr on true
      cross join lateral (select coalesce(pl.billing_interval_count, 1)
             * case pl.billing_interval::text when 'year' then 12 when 'week' then 12.0 / 52 else 1 end as months) per
      cross join lateral (select greatest(0, extract(year from age(s.today, ms.starts_on)) * 12
                                           + extract(month from age(s.today, ms.starts_on)))::int as months) mm
      left join lateral (select count(*) as n from bookings b2 join class_occurrences o2 on o2.id = b2.occurrence_id
                          where b2.membership_id = ms.id and b2.status in ('attended', 'no_show', 'late_cancelled')
                            and (o2.starts_at at time zone s.tz)::date < (ms.starts_on + make_interval(months => mm.months))::date) us on true
  )
  select occ.id, occ.starts_at, occ.day, count(*)::int,
         (count(*) filter (where bk.payment_source = 'comp' or coalesce(ms.complimentary, false)))::int,
         sum(coalesce(v.cents, 0) + coalesce(dp.cents, 0)
             + case when bk.status in ('no_show', 'late_cancelled') then coalesce(rf.cents, 0) else 0 end)
    from bk
    join occ on occ.id = bk.occurrence_id
    left join memberships ms on ms.id = bk.membership_id
    left join ms_value v on v.id = bk.membership_id
    left join lateral (select sum(p.amount_cents - coalesce(p.refunded_cents, 0)) as cents from payments p
                        where p.booking_id = bk.id and p.status in ('succeeded', 'partially_refunded')
                          and coalesce(p.source, '') <> 'credit' and p.kind is distinct from 'reservation_fee'
                          and p.membership_id is null and p.product_order_id is null) dp on true
    left join lateral (select sum(p.amount_cents - coalesce(p.refunded_cents, 0)) as cents from payments p
                        where p.booking_id = bk.id and p.status in ('succeeded', 'partially_refunded')
                          and p.kind = 'reservation_fee') rf on true
   group by occ.id, occ.starts_at, occ.day
   order by occ.starts_at, occ.id
$$;

-- -----------------------------------------------------------------------------
-- 2. Retention, "Studio overview": the cards, the weeks, the funnel, the plans.
-- -----------------------------------------------------------------------------
create function owner_overview_run(p_studio_id uuid, p_now timestamptz, p_all boolean default false)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare
  v_tz text; v_cur text; v_today date; v_open date; v_wk date; v_first date; v_launch date;
  v_month date; v_prev date; v_prev_to date; v_money_from date; v jsonb;
begin
  select s.timezone, s.currency into v_tz, v_cur from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_today := (p_now at time zone v_tz)::date;
  v_open  := studio_opened_on(p_studio_id);
  v_wk    := date_trunc('week', v_today)::date;
  if v_open is null or v_open > v_today then
    return jsonb_build_object('state', 'empty', 'currency', v_cur, 'today', v_today, 'opened_on', v_open);
  end if;
  v_launch := date_trunc('week', v_open)::date;
  -- 148 points 2: from the launch week; later the last 26 weeks, or everything.
  v_first := case when coalesce(p_all, false) then v_launch else greatest(v_launch, v_wk - 25 * 7) end;
  -- Points 4 and 5: the same days of last month, and how many of them were open.
  v_month := date_trunc('month', v_today)::date;
  v_prev  := (v_month - interval '1 month')::date;
  v_prev_to := least(v_prev + (v_today - v_month), v_month - 1);
  v_money_from := least(v_first, v_prev);

  with
  -- People. Creators, staff, test, demo, merged and deleted records are left out.
  ppl as materialized (
    select m.id, (m.created_at at time zone v_tz)::date as joined
      from members m
     where m.studio_id = p_studio_id and not coalesce(m.is_demo, false) and not coalesce(m.is_test_account, false)
       and m.merged_into is null and m.deleted_at is null and m.created_at <= p_now
       and coalesce(m.source, '') <> 'creator_collab'
       and not exists (select 1 from memberships ms join membership_plans pl on pl.id = ms.plan_id
                        where ms.member_id = m.id and pl.restrictions ->> 'creator_campaign_id' is not null)
       and not exists (select 1 from studio_staff ss where ss.studio_id = p_studio_id
                        and (ss.user_id = m.user_id or lower(ss.email) = lower(m.email)))
  ),
  visits as materialized (
    select distinct b.member_id, (o.starts_at at time zone v_tz)::date as day
      from bookings b join class_occurrences o on o.id = b.occurrence_id join ppl on ppl.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'attended' and not coalesce(b.is_demo, false) and o.starts_at <= p_now
       and o.starts_at >= (v_open::timestamp at time zone v_tz)   -- before opening there were only tests
  ),
  booked as materialized (
    select distinct b.member_id from bookings b join ppl on ppl.id = b.member_id
     where b.studio_id = p_studio_id and b.status <> 'waitlisted' and not coalesce(b.is_demo, false) and b.booked_at <= p_now
  ),
  -- Money taken, sorted as the Pay and Revenue pages sort it.
  paid as materialized (
    select p.id, p.member_id, p.amount_cents, (coalesce(p.paid_at, p.created_at) at time zone v_tz)::date as day,
           case when p.kind = 'reservation_fee' and coalesce(p.method, '') <> 'reservation_credit' then 'reservation'
                when coalesce(o.is_private, false) or p.kind = 'private' or ct.session_kind in ('private', 'duo', 'trio') then 'private'
                when pl.type in ('recurring', 'class_pack', 'trial') then pl.id::text
                when b.payment_source = 'drop_in' or pl.type = 'drop_in' then 'drop_in' end as key,
           pl.name as plan_name, pl.type::text as plan_type
      from payments p
      left join memberships ms on ms.id = p.membership_id
      left join membership_plans pl on pl.id = ms.plan_id
      left join bookings b on b.id = p.booking_id
      left join class_occurrences o on o.id = b.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
     where p.studio_id = p_studio_id and p.status in ('succeeded', 'partially_refunded') and coalesce(p.source, '') <> 'credit'
       and p.gift_card_id is null and p.product_order_id is null and coalesce(p.paid_at, p.created_at) <= p_now
  ),
  -- A purchase: a plan, a pack or a class. Never a reservation fee or a gift card.
  buys as materialized (
    select paid.member_id, paid.day from paid join ppl on ppl.id = paid.member_id
     where paid.key is not null and paid.key <> 'reservation' and paid.amount_cents > 0
  ),
  f as materialized (
    select ppl.id, ppl.joined, v1.first_on, b1.first_buy, coalesce(b1.n, 0) as n_buys,
           exists (select 1 from booked where booked.member_id = ppl.id) as has_booked,
           -- Point 10: came again in weeks 5 to 8 after the first class.
           coalesce((select bool_or(v2.day between v1.first_on + 28 and v1.first_on + 55) from visits v2 where v2.member_id = ppl.id), false) as stayed
      from ppl
      left join (select member_id, min(day) as first_on from visits group by 1) v1 on v1.member_id = ppl.id
      left join (select member_id, min(day) as first_buy, count(*) as n from buys group by 1) b1 on b1.member_id = ppl.id
  ),
  -- Plans, with the last day each was live. Today also asks for the live status.
  plans as materialized (
    select ms.member_id, ms.starts_on, pl.type::text as type, coalesce(ms.complimentary, false) as comp,
           pl.restrictions ->> 'creator_campaign_id' is not null as creator,
           ms.status in ('active', 'trialing') as live,
           case when ms.status in ('active', 'trialing') then coalesce(ms.expires_on, 'infinity'::date)
                else least(ms.expires_on, (ms.cancelled_at at time zone v_tz)::date - 1, ms.freeze_start - 1,
                           case when ms.expires_on is null and ms.cancelled_at is null and ms.freeze_start is null
                                then (ms.updated_at at time zone v_tz)::date - 1 end) end as last_on
      from memberships ms join membership_plans pl on pl.id = ms.plan_id join members m on m.id = ms.member_id
     where ms.studio_id = p_studio_id and not coalesce(ms.is_demo, false) and not coalesce(m.is_test_account, false)
       and not coalesce(m.is_demo, false) and m.merged_into is null and m.deleted_at is null
  ),
  wk as materialized (
    select g.d::date as week, least(g.d::date + 6, v_today) as upto from generate_series(v_first, v_wk, interval '7 days') g(d)
  ),
  -- Every moment a card or a week is worked out at.
  ats as materialized (
    select upto as d from wk union select v_today union select v_prev_to
  ),
  paying as (
    select a.d, count(distinct p.member_id) as n,
           count(distinct p.member_id) filter (where p.type = 'trial' and not exists (
             select 1 from plans q where q.member_id = p.member_id and q.type not in ('trial', 'drop_in') and not q.comp and not q.creator
                and q.starts_on <= a.d and q.last_on >= a.d and (a.d < v_today or q.live))) as intro
      from ats a join plans p on p.starts_on <= a.d and p.last_on >= a.d and (a.d < v_today or p.live)
                              and p.type <> 'drop_in' and not p.comp and not p.creator
     group by 1
  ),
  rates as (
    select a.d,
           count(*) filter (where f.first_on <= a.d - 28) as paid_of,
           count(*) filter (where f.first_on <= a.d - 28 and f.first_buy <= f.first_on + 28) as paid_n,
           count(*) filter (where f.first_on <= a.d - 56) as stay_of,
           count(*) filter (where f.first_on <= a.d - 56 and f.stayed) as stay_n
      from ats a cross join f where f.first_on is not null group by 1
  ),
  came as (
    select a.d, v.member_id, max(v.day) as last_day from ats a join visits v on v.day <= a.d group by 1, 2
  ),
  about as (
    select c.d, count(*) filter (where c.last_day > c.d - 28) as active,
           count(*) filter (where c.last_day <= c.d - 28 and not exists (
             select 1 from plans p where p.member_id = c.member_id and p.starts_on <= c.d and p.last_on >= c.d
                and (c.d < v_today or p.live))) as lapsed
      from came c group by 1
  ),
  inc as materialized (select day, income_cents as c from class_money_run(p_studio_id, v_money_from) where starts_at <= p_now),
  pay as materialized (
    select (l.at at time zone v_tz)::date as day, l.amount_cents as c, l.at
      from pay_line_facts_run(p_studio_id, date_trunc('month', v_money_from)::date) l
  ),
  weeks as (
    select jsonb_agg(jsonb_build_object(
             'week', w.week, 'launch', w.week = v_launch, 'running', w.week = v_wk,
             'holiday', exists (select 1 from generate_series(0, 6) i where to_char(w.week + i, 'MMDD') in ('1225', '0101')),
             'income_cents', coalesce((select round(sum(c)) from inc where day between w.week and w.week + 6), 0)::bigint,
             'pay_cents', coalesce((select sum(c) from pay where day between w.week and w.week + 6 and at <= p_now), 0)::bigint,
             'received_cents', coalesce((select sum(amount_cents) from paid where key is not null and day between w.week and w.week + 6), 0)::bigint,
             'signups', (select count(*) from ppl where joined between w.week and w.week + 6),
             'new', (select count(*) from f where first_on between w.week and w.week + 6),
             'active', coalesce(ab.active, 0), 'lapsed', coalesce(ab.lapsed, 0),
             'paying', coalesce(pg.n, 0), 'paid_of', coalesce(r.paid_of, 0), 'paid_n', coalesce(r.paid_n, 0),
             'stay_of', coalesce(r.stay_of, 0), 'stay_n', coalesce(r.stay_n, 0)) order by w.week) as j
      from wk w left join about ab on ab.d = w.upto left join paying pg on pg.d = w.upto left join rates r on r.d = w.upto
  ),
  -- This month so far, and the same days of last month.
  span as (select * from (values ('now', v_month, v_today), ('before', v_prev, v_prev_to)) x(k, a, b)),
  cards as (
    select jsonb_object_agg(s.k, jsonb_build_object(
             'from', s.a, 'to', s.b,
             'open_days', greatest(0, s.b - greatest(s.a, v_open) + 1),
             'income_cents', coalesce((select round(sum(c)) from inc where day between s.a and s.b), 0)::bigint,
             'pay_cents', coalesce((select sum(c) from pay where day between s.a and s.b and at <= p_now), 0)::bigint,
             'received_cents', coalesce((select sum(amount_cents) from paid where key is not null and day between s.a and s.b), 0)::bigint,
             'signups', (select count(*) from ppl where joined between s.a and s.b),
             'paying', coalesce(pg.n, 0), 'intro', coalesce(pg.intro, 0),
             'paid_of', coalesce(r.paid_of, 0), 'paid_n', coalesce(r.paid_n, 0),
             'stay_of', coalesce(r.stay_of, 0), 'stay_n', coalesce(r.stay_n, 0))) as j
      from span s left join paying pg on pg.d = s.b left join rates r on r.d = s.b
  ),
  -- Point 8: people who signed up in the last 90 days, each step inside the one before.
  fun as (
    select jsonb_build_object('from', v_today - 89, 'signed', count(*),
             'booked', count(*) filter (where has_booked),
             'came', count(*) filter (where has_booked and first_on is not null),
             'bought', count(*) filter (where has_booked and first_on is not null and n_buys >= 1),
             'again', count(*) filter (where has_booked and first_on is not null and n_buys >= 2),
             'bought_not_came', count(*) filter (where first_on is null and n_buys >= 1)) as j
      from f where joined >= v_today - 89
  ),
  mon as (
    select g.m::date as month from generate_series(greatest(date_trunc('month', v_open)::date, (v_month - interval '5 months')::date), v_month, interval '1 month') g(m)
  ),
  plan_rows as (
    select date_trunc('month', paid.day)::date as month, paid.key,
           case paid.key when 'reservation' then 'Reservation fees' when 'private' then 'Private sessions' when 'drop_in' then 'Single classes'
                         else max(paid.plan_name) end as name,
           sum(paid.amount_cents)::bigint as cents, count(*) as n
      from paid where paid.key is not null and paid.day >= (select min(month) from mon) group by 1, 2
  )
  select jsonb_build_object('state', 'ok', 'currency', v_cur, 'today', v_today, 'opened_on', v_open,
           'stay_from', v_open + 56, 'more', v_first > v_launch, 'all', coalesce(p_all, false),
           'now', cards.j -> 'now', 'before', cards.j -> 'before', 'weeks', coalesce(weeks.j, '[]'::jsonb), 'funnel', fun.j,
           'months', (select jsonb_agg(jsonb_build_object('month', mon.month, 'total_cents',
                        coalesce((select sum(cents) from plan_rows r where r.month = mon.month), 0)) order by mon.month) from mon),
           'plans', coalesce((select jsonb_agg(jsonb_build_object('month', r.month, 'key', r.key, 'name', r.name, 'cents', r.cents, 'n', r.n)
                        order by r.month, r.cents desc, r.key) from plan_rows r), '[]'::jsonb))
    into v from cards, weeks, fun;
  return v;
end $$;

create function owner_overview(p_studio_id uuid, p_all boolean default false)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'the studio overview is for owners and managers' using errcode = 'PT403';
  end if;
  return owner_overview_run(p_studio_id, now(), p_all);
end $$;

-- -----------------------------------------------------------------------------
-- 3. Demand, "Class overview": the heat map, the slots, the weeks.
-- -----------------------------------------------------------------------------
create function class_overview_run(p_studio_id uuid, p_now timestamptz, p_all boolean default false)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v_tz text; v_cur text; v_today date; v_open date; v_wk date; v_launch date; v_first date; v jsonb;
begin
  select s.timezone, s.currency into v_tz, v_cur from studios s where s.id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_today := (p_now at time zone v_tz)::date;
  v_open  := studio_opened_on(p_studio_id);
  if v_open is null or v_open > v_today then
    return jsonb_build_object('state', 'empty', 'currency', v_cur, 'today', v_today, 'opened_on', v_open);
  end if;
  v_wk := date_trunc('week', v_today)::date;
  v_launch := date_trunc('week', v_open)::date;
  v_first := case when coalesce(p_all, false) then v_launch else greatest(v_launch, v_wk - 25 * 7) end;

  with slots as materialized (select * from class_plan_slots_run(p_studio_id, v_today)),
  used as (select distinct (w ->> 'week')::date as week from slots, jsonb_array_elements(slots.by_week) w),
  places as (
    select d.dow, d.hr, count(distinct d.week) as n_weeks, sum(d.capacity)::int as capacity, sum(d.booked)::int as booked
      from demand_slot_weeks d where d.studio_id = p_studio_id and d.week in (select week from used) group by 1, 2
  ),
  -- Point 14: an hour holding two class types takes the result of both together.
  hrs as (
    select s.dow, s.hr, sum(s.sched)::int as sched, sum(s.ran)::int as ran, sum(s.seats)::int as seats, sum(s.free_seats)::int as free_seats,
           sum(s.costed)::int as costed, sum(s.income_cents)::int as income, sum(s.pay_cents)::int as pay,
           jsonb_agg(s.type_name order by s.type_name, s.type_key) as types
      from slots s group by 1, 2
  ),
  -- The same classes the Demand view counts: no privates, creator or hidden
  -- classes, and a cancelled class only when nobody filled it.
  occ as materialized (
    select o.id, o.status, o.starts_at, date_trunc('week', o.starts_at at time zone v_tz)::date as week,
           date_trunc('hour', o.starts_at at time zone v_tz) as hour,
           coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))) as type_key
      from class_occurrences o
     where o.studio_id = p_studio_id and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
       and o.creator_campaign_id is null and not coalesce(o.hidden_from_members, false)
       and (o.status <> 'cancelled' or o.cancellation_cause = 'unmet_minimum')
       and o.starts_at >= (v_first::timestamp at time zone v_tz) and o.starts_at < ((v_wk + 7)::timestamp at time zone v_tz)
  ),
  held as (
    -- One person in one class is one booking, however often it was moved.
    select occ.week, count(distinct (occ.hour, occ.type_key, b.member_id)) as n
      from bookings b join occ on occ.id = b.occurrence_id join members m on m.id = b.member_id
     where not coalesce(b.is_demo, false)
       and (b.status in ('booked', 'attended', 'no_show', 'pending_payment')
            or (b.status in ('cancelled', 'late_cancelled') and b.waitlist_position is null
                and ((b.cancelled_by is not null and b.cancelled_by is distinct from m.user_id)
                     or (b.cancelled_by is null and occ.status = 'cancelled'))))
     group by 1
  ),
  cnt as (
    select occ.week, count(*) as sched, count(*) filter (where status <> 'cancelled' and starts_at < p_now) as ran,
           count(*) filter (where status = 'cancelled') as cancelled,
           count(*) filter (where status <> 'cancelled' and starts_at >= p_now) as coming
      from occ group by 1
  ),
  ranked as (
    select s.*, s.income_cents - s.pay_cents as net,
           row_number() over (order by s.income_cents - s.pay_cents desc, s.dow, s.hr, s.type_key) as up,
           row_number() over (order by s.income_cents - s.pay_cents, s.dow, s.hr, s.type_key) as down
      from slots s where s.costed > 0
  )
  select jsonb_build_object('state', 'ok', 'currency', v_cur, 'today', v_today, 'opened_on', v_open,
    'more', v_first > v_launch, 'all', coalesce(p_all, false),
    'from', (select min(week) from used), 'to', (select max(week) + 6 from used), 'n_weeks', (select count(*) from used),
    'hours', coalesce((select jsonb_agg(jsonb_build_object('dow', h.dow, 'hr', h.hr, 'types', h.types, 'sched', h.sched, 'ran', h.ran,
               'seats', h.seats, 'free_seats', h.free_seats, 'costed', h.costed, 'income_cents', h.income, 'pay_cents', h.pay,
               'booked', coalesce(p.booked, 0), 'capacity', coalesce(p.capacity, 0), 'n_weeks', coalesce(p.n_weeks, 0),
               'label', case when h.costed = 0 then 'idle' when coalesce(p.n_weeks, 0) < 4 then 'early'
                             when round((h.income - h.pay)::numeric / h.costed) > 10000 then 'earning'
                             when round((h.income - h.pay)::numeric / h.costed) < -10000 then 'losing' else 'even' end)
               order by h.hr, h.dow) from hrs h left join places p on (p.dow, p.hr) = (h.dow, h.hr)), '[]'::jsonb),
    'best', coalesce((select jsonb_agg(jsonb_build_object('dow', dow, 'hr', hr, 'type_name', type_name, 'net_cents', net, 'income_cents', income_cents,
               'pay_cents', pay_cents, 'ran', ran, 'sched', sched, 'seats', seats, 'free_seats', free_seats) order by up) from ranked where up <= 5 and net > 0), '[]'::jsonb),
    'worst', coalesce((select jsonb_agg(jsonb_build_object('dow', dow, 'hr', hr, 'type_name', type_name, 'net_cents', net, 'income_cents', income_cents,
               'pay_cents', pay_cents, 'ran', ran, 'sched', sched, 'seats', seats, 'free_seats', free_seats) order by down) from ranked where down <= 5 and net < 0), '[]'::jsonb),
    'weeks', (select jsonb_agg(jsonb_build_object('week', g.d::date, 'launch', g.d::date = v_launch, 'running', g.d::date = v_wk,
               'holiday', exists (select 1 from generate_series(0, 6) i where to_char(g.d::date + i, 'MMDD') in ('1225', '0101')),
               'sched', coalesce(c.sched, 0), 'ran', coalesce(c.ran, 0), 'cancelled', coalesce(c.cancelled, 0), 'coming', coalesce(c.coming, 0),
               'booked', coalesce(hd.n, 0)) order by g.d)
               from generate_series(v_first, v_wk, interval '7 days') g(d)
               left join cnt c on c.week = g.d::date left join held hd on hd.week = g.d::date))
    into v;
  return v;
end $$;

create function class_overview(p_studio_id uuid, p_all boolean default false)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare v_week date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'the class overview is for owners and managers' using errcode = 'PT403';
  end if;
  -- As class_plan does: the weekly roll-up is made on the first look of a week.
  select date_trunc('week', (now() at time zone s.timezone)::date)::date into v_week from studios s where s.id = p_studio_id;
  if not exists (select 1 from demand_runs where studio_id = p_studio_id and week = v_week) then
    perform demand_rollup_run(p_studio_id, null);
  end if;
  return class_overview_run(p_studio_id, now(), p_all);
end $$;

do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname in ('class_money_run', 'owner_overview_run', 'owner_overview', 'class_overview_run', 'class_overview') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.f);
    if r.proname in ('owner_overview', 'class_overview') then execute format('grant execute on function %s to authenticated', r.f); end if;
    n := n + 1;
  end loop;
  if n <> 5 then raise exception 'Decision 148: expected 5 functions, found %', n; end if;
  select count(*) into n from pg_proc q
   where q.pronamespace = 'public'::regnamespace and has_function_privilege('anon', q.oid, 'execute');
  if n <> 16 then raise exception 'Decision 148: the anon surface must stay sixteen, found %', n; end if;
end $$;
