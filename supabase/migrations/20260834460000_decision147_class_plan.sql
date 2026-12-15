-- Decision 147: profit-driven class planning.
-- creates: class_plan_slots_run(uuid, date), class_plan_moves_run(uuid, date), class_plan_label_run(int, int, text, text), class_plan_facts_run(uuid, date), class_plan(uuid), class_plan_apply(uuid, text, date), class_plan_counts_run(uuid, jsonb), narrative_answer_run(text, text)
-- re-issues: dashboard_facts(uuid, text, date, uuid), narrative_prompt(text), reconcile_dashboard_narratives(), run_due_dashboard_narratives()
--
-- A profit reader per slot, five count-neutral moves, the one-tap swap, and the
-- weekly summary. No pay rule, price, booking or class changes in this file; a
-- class changes only when an owner or manager taps.

-- -----------------------------------------------------------------------------
-- 1. What each slot earned and cost over the last 4 usable weeks.
-- -----------------------------------------------------------------------------
create function class_plan_slots_run(p_studio_id uuid, p_today date default null)
returns table (dow int, hr int, type_key text, class_type_id uuid, type_name text,
               n_weeks int, sched int, ran int, seats int, free_seats int, new_people int,
               income_cents int, pay_cents int, holding_cents int, empty_weeks int, booked int,
               costed int, by_week jsonb)
language sql stable security definer set search_path to 'public'
as $$
  with s as (
    select st.id, st.timezone as tz, (now() at time zone st.timezone)::date as today,
           date_trunc('week', coalesce(p_today, (now() at time zone st.timezone)::date))::date as wk,
           date_trunc('week', studio_opened_on(st.id))::date as launch
      from studios st where st.id = p_studio_id
  ),
  -- 147 points 4 and 6: the last 4 complete weeks, the launch week, the weeks
  -- holding 25 December or 1 January and any week with a full closed day left out.
  weeks as (
    select w.wk, row_number() over (order by w.wk desc) as rn
      from s cross join lateral generate_series(s.wk - 7 * 12, s.wk - 7, interval '7 days') g(d)
      cross join lateral (select g.d::date as wk) w
     where (s.launch is null or w.wk > s.launch)
       and not exists (select 1 from generate_series(0, 6) i
                        where to_char(w.wk + i, 'MMDD') in ('1225', '0101'))
       and not exists (select 1 from studio_closures c
                        where c.studio_id = s.id and c.starts_at_time is null and c.ends_at_time is null
                          and c.starts_on < w.wk + 7 and c.ends_on >= w.wk)
  ),
  w4 as (select wk from weeks where rn <= 4),
  occ as (
    select o.id, o.status, o.capacity, w4.wk,
           extract(isodow from l.t)::int as dow, extract(hour from l.t)::int as hr,
           coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))) as type_key,
           o.class_type_id, coalesce(ct.name, o.name) as type_name
      from class_occurrences o
      cross join s
      cross join lateral (select o.starts_at at time zone s.tz as t) l
      join w4 on w4.wk = date_trunc('week', l.t)::date
      left join class_types ct on ct.id = o.class_type_id
     where o.studio_id = p_studio_id
       and o.starts_at >= ((select min(wk) from w4)::timestamp at time zone s.tz)
       and o.starts_at <  (((select max(wk) from w4) + 7)::timestamp at time zone s.tz)
       and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
       and o.creator_campaign_id is null and not coalesce(o.hidden_from_members, false)
  ),
  dropin as (
    select min(p.price_cents) as cents from membership_plans p
     where p.studio_id = p_studio_id and p.type = 'drop_in' and p.status = 'active' and p.price_cents > 0
  ),
  -- What one seat on each plan is worth. Reservation credit counts here, in the
  -- plan it helped buy, and never again in the class that paid it.
  bk as (
    select b.* from bookings b join occ on occ.id = b.occurrence_id
     where occ.status <> 'cancelled' and b.status in ('attended', 'no_show', 'late_cancelled')
       and not coalesce(b.is_join, false) and not coalesce(b.is_demo, false)
  ),
  ms_value as (
    select ms.id,
           case when coalesce(ms.complimentary, false) then 0
                when coalesce(pl.credits, 0) > 0 then (ms.price_cents + coalesce(cr.cents, 0))::numeric / pl.credits
                when pl.type = 'recurring' and coalesce(pl.credits_per_period, 0) > 0
                  then ms.price_cents::numeric / pl.credits_per_period
                -- 147 point 1: 12 classes a month until a full month has ended,
                -- then the member's own count, never above the drop-in price.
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
  ),
  seat as (
    select bk.occurrence_id, count(*)::int as seats,
           (count(*) filter (where bk.payment_source = 'comp' or coalesce(ms.complimentary, false)))::int as free_seats,
           (count(*) filter (where bk.payment_source = 'comp' and bk.membership_id is null and bk.status = 'attended'))::int as new_people,
           sum(coalesce(v.cents, 0) + coalesce(dp.cents, 0)
               + case when bk.status in ('no_show', 'late_cancelled') then coalesce(rf.cents, 0) else 0 end) as income
      from bk
      left join memberships ms on ms.id = bk.membership_id
      left join ms_value v on v.id = bk.membership_id
      left join lateral (select sum(p.amount_cents - coalesce(p.refunded_cents, 0)) as cents from payments p
                          where p.booking_id = bk.id and p.status in ('succeeded', 'partially_refunded')
                            and coalesce(p.source, '') <> 'credit' and p.kind is distinct from 'reservation_fee'
                            and p.membership_id is null and p.product_order_id is null) dp on true
      left join lateral (select sum(p.amount_cents - coalesce(p.refunded_cents, 0)) as cents from payments p
                          where p.booking_id = bk.id and p.status in ('succeeded', 'partially_refunded')
                            and p.kind = 'reservation_fee') rf on true
     group by bk.occurrence_id
  ),
  pay as (
    select p.occurrence_id, sum(p.amount_cents)::int as cents,
           coalesce(sum(p.amount_cents) filter (where (p.basis ->> 'holding_fee') = 'true' or p.basis ? 'holding_flat_cents'), 0)::int as holding
      from instructor_pay_records p join occ on occ.id = p.occurrence_id
     where p.type = 'class' and not coalesce(p.is_demo, false) group by 1
  ),
  wkly as (
    select d.dow, d.hr, d.type_key, d.week, d.booked from demand_slot_weeks d
     where d.studio_id = p_studio_id and d.week in (select wk from w4)
  )
  , money as (
    select o.dow, o.hr, o.type_key, o.wk, count(*) filter (where o.status <> 'cancelled' or coalesce(pay.cents, 0) > 0) as costed,
           round(coalesce(sum(seat.income), 0))::int - coalesce(sum(pay.cents), 0)::int as net
      from occ o left join seat on seat.occurrence_id = o.id left join pay on pay.occurrence_id = o.id
     group by 1, 2, 3, 4
  ),
  byw as (
    select w.dow, w.hr, w.type_key,
           jsonb_agg(jsonb_build_object('week', w.week, 'booked', w.booked, 'net', coalesce(m.net, 0)) order by w.week) as j
      from wkly w left join money m on (m.dow, m.hr, m.type_key, m.wk) = (w.dow, w.hr, w.type_key, w.week)
     group by 1, 2, 3
  )
  select o.dow, o.hr, o.type_key, (array_agg(o.class_type_id))[1], max(o.type_name),
         coalesce(max(wa.n), 0)::int, count(*)::int, (count(*) filter (where o.status <> 'cancelled'))::int,
         coalesce(sum(seat.seats), 0)::int, coalesce(sum(seat.free_seats), 0)::int, coalesce(sum(seat.new_people), 0)::int,
         round(coalesce(sum(seat.income), 0))::int, coalesce(sum(pay.cents), 0)::int, coalesce(sum(pay.holding), 0)::int,
         coalesce(max(wa.empty), 0)::int, coalesce(max(wa.booked), 0)::int,
         (select coalesce(sum(m.costed), 0)::int from money m where (m.dow, m.hr, m.type_key) = (o.dow, o.hr, o.type_key)),
         coalesce((select byw.j from byw where (byw.dow, byw.hr, byw.type_key) = (o.dow, o.hr, o.type_key)), '[]'::jsonb)
    from occ o
    left join seat on seat.occurrence_id = o.id
    left join pay on pay.occurrence_id = o.id
    left join (select dow, hr, type_key, count(*) as n, count(*) filter (where booked = 0) as empty, sum(booked) as booked
                 from wkly group by 1, 2, 3) wa on (wa.dow, wa.hr, wa.type_key) = (o.dow, o.hr, o.type_key)
   group by o.dow, o.hr, o.type_key
$$;

-- -----------------------------------------------------------------------------
-- 2. The moves: same classes a week, same core classes a week. At most five.
-- -----------------------------------------------------------------------------
create function class_plan_moves_run(p_studio_id uuid, p_today date default null)
returns table (rank int, kind text, move_key text, gain_cents int, slot_a jsonb, slot_b jsonb, to_type uuid, pairs jsonb)
language plpgsql stable security definer set search_path to 'public'
as $$
#variable_conflict use_column
declare
  v_tz text; v_week date; v_hold numeric; v_base numeric; v_seat numeric; v_flexmin int; v_now timestamptz := now();
  r record; v_used text[] := '{}'; n int := 0;
begin
  select s.timezone, date_trunc('week', coalesce(p_today, (now() at time zone s.timezone)::date))::date,
         coalesce(st.core_unmet_pay_cents, 0), coalesce(st.flex_min_bookings, 2)
    into v_tz, v_week, v_hold, v_flexmin
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  if v_tz is null then return; end if;

  -- What a class with one or two people costs, from the pay lines themselves.
  select percentile_disc(0.5) within group (order by p.amount_cents) into v_base
    from instructor_pay_records p join class_occurrences o on o.id = p.occurrence_id
   where p.studio_id = p_studio_id and p.type = 'class' and not coalesce(p.is_demo, false)
     and not coalesce(o.is_private, false) and o.creator_campaign_id is null
     and coalesce((p.basis ->> 'holding_fee') = 'true', false) is false and not p.basis ? 'holding_flat_cents'
     and coalesce((p.basis ->> 'heads_paid')::int, 0) between 1 and 2 and p.amount_cents > 0
     and o.starts_at >= ((v_week - 56)::timestamp at time zone v_tz);
  v_base := coalesce(v_base, 0);

  for r in
  with p as materialized (select * from class_plan_slots_run(p_studio_id, p_today)),
  seatv as (select coalesce(sum(income_cents)::numeric / nullif(sum(seats - free_seats), 0), 0) as c from p),
  -- Each slot-week replayed as core and as flex. Nobody: core pays the holding
  -- fee, flex nothing. One person: core runs, flex does not. Two or more: the
  -- class runs either way and made what it made.
  wk as materialized (
    select p.dow, p.hr, p.type_key,
           case when p.hr < 12 then 'am' when p.hr < 17 then 'pm' else 'eve' end as part,
           case when (w.j ->> 'booked')::int = 0 then -v_hold
                when (w.j ->> 'booked')::int < v_flexmin then (w.j ->> 'booked')::int * seatv.c - v_base
                else (w.j ->> 'net')::numeric end as as_core,
           case when (w.j ->> 'booked')::int < v_flexmin then 0 else (w.j ->> 'net')::numeric end as as_flex
      from p cross join seatv cross join lateral jsonb_array_elements(p.by_week) w(j)
  ),
  slot as materialized (
    select p.*, x.part, x.core_avg, x.flex_avg
      from p join (select dow, hr, type_key, max(part) as part, avg(as_core) as core_avg, avg(as_flex) as flex_avg
                     from wk group by 1, 2, 3) x using (dow, hr, type_key)
  ),
  win as (
    select s.dow, s.part, sum(s.ran)::int as ran, sum(s.seats)::int as seats from slot s group by 1, 2
  ),
  winv as (select dow, part, avg(as_core) as core_avg, avg(as_flex) as flex_avg from wk group by 1, 2),
  wint as (
    select k.dow, k.part, k.type_key, max(s.type_name) as type_name, max(s.class_type_id::text)::uuid as class_type_id,
           max(t.ran)::int as ran, max(t.seats)::int as seats, avg(k.as_core) as core_avg, avg(k.as_flex) as flex_avg
      from wk k join slot s using (dow, hr, type_key)
      join (select dow, part, type_key, sum(ran) as ran, sum(seats) as seats from slot group by 1, 2, 3) t
        on (t.dow, t.part, t.type_key) = (k.dow, k.part, k.type_key)
     group by 1, 2, 3
  ),
  fwd as materialized (
    select o.id, o.starts_at, o.ends_at, o.instructor_id, o.room_id, o.booked_count,
           coalesce(o.hidden_from_members, false) as hidden,
           date_trunc('week', l.t)::date as wk, extract(isodow from l.t)::int as dow, extract(hour from l.t)::int as hr,
           l.t::time as tod,
           coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))) as type_key,
           coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end, ser.guarantee_tier,
                    case when ser.flex then 'flex'::guarantee_tier end, 'core'::guarantee_tier) as tier,
           o.committed_at
      from class_occurrences o left join class_series ser on ser.id = o.series_id
      cross join lateral (select o.starts_at at time zone v_tz as t) l
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.creator_campaign_id is null
       and not coalesce(o.is_private, false) and not coalesce(o.is_demo, false)
       and o.starts_at > v_now
  ),
  -- The coming weeks a move may touch: from next Monday, never a decided class.
  f as materialized (
    select distinct on (wk, dow, hr, type_key) * from fwd
     where not hidden and committed_at is null and wk > v_week and starts_at > v_now + interval '48 hours'
     order by wk, dow, hr, type_key, starts_at, id
  ),
  cc as (select instructor_id, wk, count(*)::int as n from fwd where tier <> 'flex' and instructor_id is not null group by 1, 2),
  hz as (select max(wk) as last_wk from f),
  weak as materialized (
    select s.* from slot s where s.n_weeks >= 4 and s.booked < s.n_weeks
  ),
  budget as (select i.id, coalesce(i.core_classes_per_week, 1) as n from instructors i where i.studio_id = p_studio_id),
  fw as materialized (select f.*, (f.dow * 100 + f.hr) || ':' || f.type_key as k from f),
  duo as materialized (
    select (a.dow * 100 + a.hr) || ':' || a.type_key as ak, (b.dow * 100 + b.hr) || ':' || b.type_key as bk
      from weak a join slot b on (b.empty_weeks, -b.booked) < (a.empty_weeks, -a.booked)
      join win on (win.dow, win.part) = (b.dow, b.part) and win.ran >= 3
     where b.n_weeks >= 4
  ),
  -- Every week in which the weak slot is core and the other is flex, where the
  -- other slot's coach has room in their core budget.
  pr as materialized (
    select fa.dow, fa.hr, fa.type_key, fb.dow as b_dow, fb.hr as b_hr, fb.type_key as b_type_key,
           count(*) as n, min(fa.wk) as first_wk,
           jsonb_agg(jsonb_build_object('week', fa.wk, 'a', fa.id, 'b', fb.id,
                       'date', (least(fa.starts_at, fb.starts_at) at time zone v_tz)::date,
                       'a_coach', fa.instructor_id, 'b_coach', fb.instructor_id) order by fa.wk) as pairs
      from duo
      join fw fa on fa.k = duo.ak and fa.tier <> 'flex'
      join fw fb on fb.k = duo.bk and fb.wk = fa.wk and fb.tier = 'flex'
      left join cc on cc.instructor_id = fb.instructor_id and cc.wk = fb.wk
      left join budget bg on bg.id = fb.instructor_id
     where fb.instructor_id is null or fb.instructor_id is not distinct from fa.instructor_id
        or coalesce(cc.n, 0) + 1 <= coalesce(bg.n, 1)
     group by 1, 2, 3, 4, 5, 6
  ),
  swaps as (
    select 'swap'::text as kind, a.dow, a.hr, a.type_key, a.type_name, a.n_weeks, a.empty_weeks, a.booked, a.free_seats,
           b.dow as b_dow, b.hr as b_hr, b.type_key as b_type_key, b.type_name as b_type_name,
           b.empty_weeks as b_empty, b.booked as b_booked, b.free_seats as b_free, win.ran as b_ran, win.seats as b_seats,
           null::uuid as to_type,
           round(((a.flex_avg - a.core_avg) + (b.core_avg - b.flex_avg)) * 52 / 12
                 * pr.n / greatest((hz.last_wk - pr.first_wk) / 7 + 1, 1))::int as gain, pr.pairs
      -- left joins from the pairs, so the planner starts from the short list
      from pr left join weak a on (a.dow, a.hr, a.type_key) = (pr.dow, pr.hr, pr.type_key)
      left join slot b on (b.dow, b.hr, b.type_key) = (pr.b_dow, pr.b_hr, pr.b_type_key)
      left join win on (win.dow, win.part) = (b.dow, b.part)
      cross join hz
     where b.n_weeks >= 4 and win.ran >= 3 and pr.n >= 4
       and (b.empty_weeks, -b.booked) < (a.empty_weeks, -a.booked)
  ),
  -- A weak slot, with its tier in the coming weeks and only weeks from the first
  -- one with nobody booked (point 9): no member's class ever changes.
  wf as materialized (
    select a.dow, a.hr, a.type_key, f.wk, f.id, f.starts_at, f.ends_at, f.tod, f.instructor_id, f.room_id, f.tier
      from weak a join f on (f.dow, f.hr, f.type_key) = (a.dow, a.hr, a.type_key)
     where f.wk > coalesce((select max(f2.wk) from f f2 where (f2.dow, f2.hr, f2.type_key) = (a.dow, a.hr, a.type_key)
                              and f2.booked_count > 0), v_week)
  ),
  wt as materialized (select dow, hr, type_key, bool_or(tier <> 'flex') as core, count(*) as n, min(wk) as first_wk from wf group by 1, 2, 3),
  hrs as (select g.hr, case when g.hr < 12 then 'am' when g.hr < 17 then 'pm' else 'eve' end as part
            from (select min(hr) as lo, max(hr) as hi from f) x cross join lateral generate_series(x.lo, x.hi) g(hr)),
  cand as materialized (
    select a.dow, a.hr, a.type_key, w.dow as b_dow, h.hr as b_hr, w.ran, w.seats, wt.n, wt.first_wk,
           case when wt.core then v.core_avg - a.core_avg else v.flex_avg - a.flex_avg end as more
      from weak a join wt using (dow, hr, type_key)
      join win w on w.ran >= 3 and (w.dow, w.part) <> (a.dow, a.part)
      join winv v on (v.dow, v.part) = (w.dow, w.part)
      join hrs h on h.part = w.part
     where wt.n >= 4 and case when wt.core then v.core_avg else v.flex_avg end > 0
       and case when wt.core then v.core_avg > a.core_avg else v.flex_avg > a.flex_avg end
       -- nothing on the timetable at that hour in any coming week
       and not exists (select 1 from fwd z where z.dow = w.dow and z.hr = h.hr and z.wk > v_week)
  ),
  at_hour as materialized (
    select c.dow, c.hr, c.type_key, c.b_dow, c.b_hr, wf.wk, wf.id, wf.starts_at, wf.ends_at, wf.instructor_id, wf.room_id,
           ((wf.wk + c.b_dow - 1) + make_time(c.b_hr, extract(minute from wf.tod)::int, 0)) at time zone v_tz as at
      from cand c join wf using (dow, hr, type_key)
  ),
  busy as materialized (
    select z.id, z.starts_at, z.ends_at, z.room_id, z.instructor_id,
           date_trunc('week', z.starts_at at time zone v_tz)::date as wk
      from class_occurrences z
     where z.studio_id = p_studio_id and z.status <> 'cancelled' and z.starts_at > v_now
  ),
  clash as materialized (
    select distinct t.dow, t.hr, t.type_key, t.b_dow, t.b_hr
      from at_hour t join busy z on z.wk = t.wk and z.id <> t.id
       and z.starts_at < t.at + (t.ends_at - t.starts_at) and z.ends_at > t.at
       and (z.room_id is not distinct from t.room_id or z.instructor_id = t.instructor_id)
  ),
  spot as materialized (
    select t.dow, t.hr, t.type_key, t.b_dow, t.b_hr,
           bool_and(not occurrence_outside_hours(p_studio_id, t.at)
                    and not exists (select 1 from studio_closures cl where cl.studio_id = p_studio_id
                                     and (t.at at time zone v_tz)::date between cl.starts_on and cl.ends_on)
                    and (t.instructor_id is null
                         or instructor_available_at_run(t.instructor_id, t.at, t.at + (t.ends_at - t.starts_at)))) as ok,
           jsonb_agg(jsonb_build_object('week', t.wk, 'a', t.id, 'date', (t.starts_at at time zone v_tz)::date,
                       'to', t.at, 'a_coach', t.instructor_id) order by t.wk) as pairs
      from at_hour t
     where not exists (select 1 from clash c where (c.dow, c.hr, c.type_key, c.b_dow, c.b_hr) = (t.dow, t.hr, t.type_key, t.b_dow, t.b_hr))
     group by 1, 2, 3, 4, 5
  ),
  moves as (
    select 'move'::text, a.dow, a.hr, a.type_key, a.type_name, a.n_weeks, a.empty_weeks, a.booked, a.free_seats,
           c.b_dow, c.b_hr, a.type_key, a.type_name, null::int, null::int, null::int, c.ran, c.seats, null::uuid,
           round(0.5 * c.more * 52 / 12 * c.n / greatest((hz.last_wk - c.first_wk) / 7 + 1, 1))::int, sp.pairs
      from cand c join weak a using (dow, hr, type_key)
      join spot sp on (sp.dow, sp.hr, sp.type_key, sp.b_dow, sp.b_hr) = (c.dow, c.hr, c.type_key, c.b_dow, c.b_hr) and sp.ok
      cross join hz
  ),
  types as (
    select 'type'::text, a.dow, a.hr, a.type_key, a.type_name, a.n_weeks, a.empty_weeks, a.booked, a.free_seats,
           a.dow, a.hr, t.type_key, t.type_name, null::int, null::int, null::int, t.ran, t.seats, t.class_type_id,
           round(0.5 * (case when wt.core then t.core_avg - a.core_avg else t.flex_avg - a.flex_avg end) * 52 / 12
                 * wt.n / greatest((hz.last_wk - wt.first_wk) / 7 + 1, 1))::int,
           (select jsonb_agg(jsonb_build_object('week', wf.wk, 'a', wf.id, 'date', (wf.starts_at at time zone v_tz)::date,
                               'a_coach', wf.instructor_id) order by wf.wk)
              from wf where (wf.dow, wf.hr, wf.type_key) = (a.dow, a.hr, a.type_key))
      from weak a join wt using (dow, hr, type_key) cross join hz
      join wint t on (t.dow, t.part) = (a.dow, a.part) and t.type_key <> a.type_key and t.ran >= 3 and t.class_type_id is not null
      join class_types ct on ct.id = t.class_type_id and ct.status = 'active'
      left join class_types ca on ca.id = a.class_type_id
     where wt.n >= 4 and case when wt.core then t.core_avg else t.flex_avg end > 0
       and case when wt.core then t.core_avg > a.core_avg else t.flex_avg > a.flex_avg end
       and (ca.id is null or ca.session_kind is not distinct from ct.session_kind)
  )
  select * from (select * from swaps union all select * from moves union all select * from types) c
   where c.gain >= 10000                       -- under 100 a month is noise
   order by c.gain desc, c.kind, c.dow, c.hr, c.type_key, c.b_dow, c.b_hr, c.b_type_key
  loop
    continue when v_used && array[r.dow || ':' || r.hr || ':' || r.type_key, r.b_dow || ':' || r.b_hr || ':' || case when r.kind = 'move' then 'hour' else r.b_type_key end];
    v_used := v_used || array[r.dow || ':' || r.hr || ':' || r.type_key, r.b_dow || ':' || r.b_hr || ':' || case when r.kind = 'move' then 'hour' else r.b_type_key end];
    n := n + 1;
    rank := n; kind := r.kind; gain_cents := r.gain; to_type := r.to_type; pairs := r.pairs;
    move_key := md5(concat_ws('|', r.kind, r.dow, r.hr, r.type_key, r.b_dow, r.b_hr, r.b_type_key));
    slot_a := jsonb_build_object('dow', r.dow, 'hr', r.hr, 'type_key', r.type_key, 'type_name', r.type_name,
                'n_weeks', r.n_weeks, 'empty_weeks', r.empty_weeks, 'booked', r.booked, 'free_seats', r.free_seats);
    slot_b := jsonb_build_object('dow', r.b_dow, 'hr', r.b_hr, 'type_key', r.b_type_key, 'type_name', r.b_type_name,
                'empty_weeks', r.b_empty, 'booked', r.b_booked, 'free_seats', r.b_free, 'window_ran', r.b_ran, 'window_seats', r.b_seats);
    return next;
    exit when n >= 5;
  end loop;
end $$;

create function class_plan_label_run(p_dow int, p_hr int, p_type text, p_format text)
returns text language sql immutable
as $$
  select (array['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'])[p_dow] || ' '
      || case when p_format = '24h' then lpad(p_hr::text, 2, '0') || ':00'
              else (case when p_hr % 12 = 0 then 12 else p_hr % 12 end)::text || case when p_hr < 12 then ' AM' else ' PM' end end
      || ' ' || initcap(p_type)
$$;

-- -----------------------------------------------------------------------------
-- 3. The same numbers in words, for the weekly summary and for its fallback.
-- -----------------------------------------------------------------------------
create function class_plan_facts_run(p_studio_id uuid, p_week date default null)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v_cur text; v_fmt text; t record; v_best jsonb; v_worst jsonb; v_moves jsonb; v_fig jsonb; v_text text;
begin
  select s.currency, coalesce(st.time_format, '24h') into v_cur, v_fmt
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  select count(*) as slots, max(x.n_weeks) as weeks, sum(x.sched) as sched, sum(x.ran) as ran, sum(x.seats) as seats,
         sum(x.free_seats) as free_seats, sum(x.income_cents) as income, sum(x.pay_cents) as pay, sum(x.holding_cents) as holding
    into t from class_plan_slots_run(p_studio_id, p_week) x;
  if coalesce(t.weeks, 0) < 4 or coalesce(t.ran, 0) = 0 then
    return jsonb_build_object('skip', true, 'reason', 'there are not four weeks of classes yet');
  end if;

  select jsonb_agg(jsonb_build_object('slot', class_plan_label_run(z.dow, z.hr, z.type_name, v_fmt),
                     'made', dashboard_money_text(z.net, v_cur), 'classes_that_ran', z.ran, 'seats', z.seats, 'free_seats', z.free_seats)
                   order by z.net desc, z.dow, z.hr, z.type_key)
    into v_best
    from (select x.*, x.income_cents - x.pay_cents as net from class_plan_slots_run(p_studio_id, p_week) x
           where x.income_cents > x.pay_cents order by net desc, x.dow, x.hr, x.type_key limit 3) z;
  select jsonb_agg(jsonb_build_object('slot', class_plan_label_run(z.dow, z.hr, z.type_name, v_fmt),
                     'lost', dashboard_money_text(-z.net, v_cur), 'classes_that_ran', z.ran, 'seats', z.seats, 'free_seats', z.free_seats,
                     'holding_fees', dashboard_money_text(z.holding_cents, v_cur))
                   order by z.net, z.dow, z.hr, z.type_key)
    into v_worst
    from (select x.*, x.income_cents - x.pay_cents as net from class_plan_slots_run(p_studio_id, p_week) x
           where x.income_cents < x.pay_cents order by net, x.dow, x.hr, x.type_key limit 3) z;
  select jsonb_agg(jsonb_build_object('what',
             case m.kind
               when 'swap' then 'Make ' || class_plan_label_run((m.slot_a ->> 'dow')::int, (m.slot_a ->> 'hr')::int, m.slot_a ->> 'type_name', v_fmt)
                 || ' flex and ' || class_plan_label_run((m.slot_b ->> 'dow')::int, (m.slot_b ->> 'hr')::int, m.slot_b ->> 'type_name', v_fmt) || ' core'
               when 'move' then 'Move ' || class_plan_label_run((m.slot_a ->> 'dow')::int, (m.slot_a ->> 'hr')::int, m.slot_a ->> 'type_name', v_fmt)
                 || ' to ' || btrim(class_plan_label_run((m.slot_b ->> 'dow')::int, (m.slot_b ->> 'hr')::int, '', v_fmt))
               else 'Change ' || class_plan_label_run((m.slot_a ->> 'dow')::int, (m.slot_a ->> 'hr')::int, m.slot_a ->> 'type_name', v_fmt)
                 || ' to ' || initcap(m.slot_b ->> 'type_name') end,
             'estimated_gain_a_month', dashboard_money_text(m.gain_cents, v_cur)) order by m.rank)
    into v_moves from class_plan_moves_run(p_studio_id, p_week) m where m.rank <= 3;

  v_fig := jsonb_build_object(
    'weeks_covered', t.weeks, 'classes_on_the_timetable', t.sched, 'classes_that_ran', t.ran,
    'seats_used', t.seats, 'free_or_complimentary_seats', t.free_seats,
    'income', dashboard_money_text(t.income, v_cur), 'coach_pay', dashboard_money_text(t.pay, v_cur),
    'holding_fees_in_coach_pay', dashboard_money_text(t.holding, v_cur),
    case when t.income >= t.pay then 'profit' else 'loss' end, dashboard_money_text(abs(t.income - t.pay), v_cur),
    'earned_most', coalesce(v_best, '[]'::jsonb), 'lost_most', coalesce(v_worst, '[]'::jsonb), 'moves', coalesce(v_moves, '[]'::jsonb));

  v_text := format('In the last %s weeks, classes brought in %s and coaches cost %s, a %s of %s.', t.weeks,
              dashboard_money_text(t.income, v_cur), dashboard_money_text(t.pay, v_cur),
              case when t.income >= t.pay then 'profit' else 'loss' end, dashboard_money_text(abs(t.income - t.pay), v_cur))
    || coalesce(format(' %s earned the most, %s.', v_best -> 0 ->> 'slot', v_best -> 0 ->> 'made'), '')
    || coalesce(format(' %s lost the most, %s', v_worst -> 0 ->> 'slot', v_worst -> 0 ->> 'lost')
                || case when (v_worst -> 0 ->> 'free_seats')::int > 0 then format(', with %s of its %s seats free.', v_worst -> 0 ->> 'free_seats', v_worst -> 0 ->> 'seats')
                        else '.' end, '')
    || case when v_moves is null then ' No change would clearly earn more this week.'
            else (select string_agg(format(' %s: estimated %s more a month.', e.v ->> 'what', e.v ->> 'estimated_gain_a_month'), '' order by e.o)
                    from jsonb_array_elements(v_moves) with ordinality e(v, o)) end;
  return jsonb_build_object('figures', v_fig, 'text', v_text);
end $$;

-- -----------------------------------------------------------------------------
-- 4. What the Growth page reads. Owner and manager only.
-- -----------------------------------------------------------------------------
create function class_plan(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare v_tz text; v_cur text; v_week date; v_slots jsonb; v_moves jsonb; v_tot jsonb; v_done jsonb; v_next jsonb; v_hold int; v_from date; v_to date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'the class plan is for owners and managers' using errcode = 'PT403';
  end if;
  select s.timezone, s.currency, coalesce(st.core_unmet_pay_cents, 0) into v_tz, v_cur, v_hold
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;
  if not exists (select 1 from demand_runs where studio_id = p_studio_id and week = v_week) then
    perform demand_rollup_run(p_studio_id, null);
  end if;

  with x as materialized (
    select s.*, s.income_cents - s.pay_cents as net,
           round((s.income_cents - s.pay_cents)::numeric / nullif(s.costed, 0))::int as per_class
      from class_plan_slots_run(p_studio_id) s)
  select jsonb_agg(jsonb_build_object('dow', x.dow, 'hr', x.hr, 'type_key', x.type_key, 'type_name', x.type_name,
             'n_weeks', x.n_weeks, 'sched', x.sched, 'ran', x.ran, 'seats', x.seats, 'free_seats', x.free_seats,
             'new_people', x.new_people, 'income_cents', x.income_cents, 'pay_cents', x.pay_cents, 'holding_cents', x.holding_cents,
             'costed', x.costed, 'per_class_cents', x.per_class,
             'per_month_cents', round(x.net * 52 / 12.0 / greatest(x.n_weeks, 1))::int,
             'label', case when x.costed = 0 then 'idle' when x.n_weeks < 4 then 'early'
                           when x.per_class > 10000 then 'earning' when x.per_class < -10000 then 'losing' else 'even' end)
           order by x.net desc, x.dow, x.hr, x.type_key),
         jsonb_build_object('weeks', coalesce(max(x.n_weeks), 0), 'slots', count(*), 'sched', coalesce(sum(x.sched), 0),
             'ran', coalesce(sum(x.ran), 0), 'seats', coalesce(sum(x.seats), 0), 'free_seats', coalesce(sum(x.free_seats), 0),
             'new_people', coalesce(sum(x.new_people), 0), 'income_cents', coalesce(sum(x.income_cents), 0),
             'pay_cents', coalesce(sum(x.pay_cents), 0), 'holding_cents', coalesce(sum(x.holding_cents), 0)),
         (select min((w ->> 'week')::date) from x x2, jsonb_array_elements(x2.by_week) w),
         (select max((w ->> 'week')::date) + 6 from x x3, jsonb_array_elements(x3.by_week) w)
    into v_slots, v_tot, v_from, v_to
    from x;

  select jsonb_agg(jsonb_build_object('rank', m.rank, 'kind', m.kind, 'key', m.move_key, 'gain_cents', m.gain_cents,
             'a', m.slot_a, 'b', m.slot_b, 'first', m.pairs -> 0 ->> 'date', 'last', m.pairs -> -1 ->> 'date',
             'count', jsonb_array_length(m.pairs),
             'dates', (select jsonb_agg(distinct p ->> 'date' order by p ->> 'date') from jsonb_array_elements(m.pairs) p)) order by m.rank)
    into v_moves from class_plan_moves_run(p_studio_id) m;

  -- The size of the coming weeks, which no move changes.
  select jsonb_agg(jsonb_build_object('week', z.wk, 'classes', z.n, 'core', z.core) order by z.wk) into v_next
    from (select date_trunc('week', o.starts_at at time zone v_tz)::date as wk, count(*) as n,
                 count(*) filter (where coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end, ser.guarantee_tier,
                                    case when ser.flex then 'flex'::guarantee_tier end, 'core'::guarantee_tier) <> 'flex') as core
            from class_occurrences o left join class_series ser on ser.id = o.series_id
           where o.studio_id = p_studio_id and o.status = 'scheduled' and o.creator_campaign_id is null
             and not coalesce(o.is_private, false) and not coalesce(o.hidden_from_members, false) and not coalesce(o.is_demo, false)
             and o.starts_at >= ((v_week + 7)::timestamp at time zone v_tz) and o.starts_at < ((v_week + 63)::timestamp at time zone v_tz)
           group by 1) z;

  select coalesce(jsonb_agg(jsonb_build_object('at', a.created_at, 'kind', a.after ->> 'kind', 'a', a.after -> 'a', 'b', a.after -> 'b',
             'count', (a.after ->> 'count')::int, 'first', a.after ->> 'first', 'last', a.after ->> 'last',
             'who', coalesce(nullif(split_part(btrim(coalesce(p.full_name, '')), ' ', 1), ''), 'Staff')) order by a.created_at desc, a.id), '[]'::jsonb)
    into v_done
    from (select * from audit_logs where studio_id = p_studio_id and action = 'class_plan.applied'
           order by created_at desc, id limit 10) a left join profiles p on p.id = a.actor_user_id;

  return jsonb_build_object('currency', v_cur, 'week', v_week, 'from', v_from, 'to', v_to, 'holding_fee_cents', v_hold,
    'totals', v_tot, 'slots', coalesce(v_slots, '[]'::jsonb), 'moves', coalesce(v_moves, '[]'::jsonb),
    'coming', coalesce(v_next, '[]'::jsonb), 'done', v_done);
end $$;

-- -----------------------------------------------------------------------------
-- 5. One tap. The move is worked out again here; a stale one changes nothing.
-- -----------------------------------------------------------------------------
create function class_plan_apply(p_studio_id uuid, p_key text, p_from date default null)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare m record; e jsonb; v_pairs jsonb; v_tz text; v_fmt text; v_min int; v_from date; v_n int; v_res jsonb;
        v_before jsonb; v_after jsonb; o class_occurrences%rowtype; v_sa class_series%rowtype; v_sb class_series%rowtype;
        v_series_from date; v_series boolean := false; c record; v_name text; v_first date; v_last date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'Owners and managers only.' using errcode = 'PT403';
  end if;
  perform pg_advisory_xact_lock(hashtext('class_plan:' || p_studio_id::text));
  select s.timezone, coalesce(st.time_format, '24h'), coalesce(st.flex_min_bookings, 2) into v_tz, v_fmt, v_min
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  select * into m from class_plan_moves_run(p_studio_id) x where x.move_key = p_key;
  if not found then
    raise exception 'This suggestion has changed. Refresh the page.' using errcode = 'PT409';
  end if;
  v_from := coalesce(p_from, (m.pairs -> 0 ->> 'date')::date);
  -- Whole weeks only, so both halves of a swap land in the same week.
  select jsonb_agg(p.v order by p.v ->> 'week') into v_pairs from jsonb_array_elements(m.pairs) p(v)
   where (p.v ->> 'date')::date >= v_from;
  v_n := coalesce(jsonb_array_length(v_pairs), 0);
  if v_n = 0 then raise exception 'There are no classes to change after that date.' using errcode = 'PT422'; end if;
  perform 1 from class_occurrences w
    where w.id in (select (p ->> 'a')::uuid from jsonb_array_elements(v_pairs) p
                   union select (p ->> 'b')::uuid from jsonb_array_elements(v_pairs) p where p ? 'b')
    order by w.id for update;

  v_before := class_plan_counts_run(p_studio_id, v_pairs);
  if m.kind = 'swap' then
    for e in select * from jsonb_array_elements(v_pairs) loop
      perform demand_flex_class_run((e ->> 'a')::uuid, v_min);
      update class_occurrences w set guarantee_tier = 'core', flex = false, updated_at = now() where w.id = (e ->> 'b')::uuid;
    end loop;
    -- Classes added later follow, only when each side is a one-weekday series
    -- of the matching tier; otherwise neither follows, so the counts still hold.
    select cs.* into v_sa from class_series cs join class_occurrences w on w.series_id = cs.id where w.id = (v_pairs -> -1 ->> 'a')::uuid;
    select cs.* into v_sb from class_series cs join class_occurrences w on w.series_id = cs.id where w.id = (v_pairs -> -1 ->> 'b')::uuid;
    if v_sa.id is not null and v_sb.id is not null and v_sa.id <> v_sb.id
       and coalesce(v_sa.guarantee_tier, case when v_sa.flex then 'flex'::guarantee_tier end, 'core'::guarantee_tier) <> 'flex'
       and coalesce(v_sb.guarantee_tier, case when v_sb.flex then 'flex'::guarantee_tier end, 'core'::guarantee_tier) = 'flex'
       and (select count(distinct extract(isodow from w.starts_at at time zone v_tz)) from class_occurrences w
             where w.series_id = v_sa.id and w.status = 'scheduled' and w.starts_at > now()) = 1
       and (select count(distinct extract(isodow from w.starts_at at time zone v_tz)) from class_occurrences w
             where w.series_id = v_sb.id and w.status = 'scheduled' and w.starts_at > now()) = 1 then
      select max((w.starts_at at time zone v_tz)::date) + 1 into v_series_from
        from class_occurrences w where w.series_id in (v_sa.id, v_sb.id) and w.status = 'scheduled';
      perform set_series_guarantee(v_sa.id, 'flex'::guarantee_tier, v_min, null, v_series_from);
      perform set_series_guarantee(v_sb.id, 'core'::guarantee_tier, null, null, v_series_from);
      v_series := true;
    end if;
    -- The coaches whose own class changed, once each per side.
    for c in
      select z.coach, z.side, min(z.d) as first, instructor_user_id(z.coach) as user_id, i.display_name
        from (select (p ->> 'a_coach')::uuid as coach, 'a' as side, (p ->> 'date')::date as d from jsonb_array_elements(v_pairs) p
              union all select (p ->> 'b_coach')::uuid, 'b', (p ->> 'date')::date from jsonb_array_elements(v_pairs) p) z
        join instructors i on i.id = z.coach
       group by z.coach, z.side, i.display_name order by z.side, z.coach
    loop
      select w.* into o from jsonb_array_elements(v_pairs) p join class_occurrences w on w.id = (p ->> c.side)::uuid
       where w.instructor_id = c.coach order by w.starts_at, w.id limit 1;
      -- As queue_instructor_assigned: not while the month is a draft or its coaches are not yet told.
      continue when not coalesce(occurrence_published(o.id), false) or coalesce(month_coaches_pending(p_studio_id, o.starts_at), false);
      v_name := coalesce(o.name, (select ct.name from class_types ct where ct.id = o.class_type_id), 'Your class');
      perform queue_shift_notice(p_studio_id, c.user_id, 'instructor_class_tier',
        jsonb_build_object('first_name', coalesce(nullif(split_part(c.display_name, ' ', 1), ''), 'there'),
          'occurrence_id', o.id,
          'class_name', v_name, 'slot', to_char(o.starts_at at time zone v_tz, 'FMDay') || ' ' || fmt_clock(o.starts_at, v_tz, v_fmt),
          'from_date', to_char(c.first, 'FMDD FMMonth'), 'tier', case when c.side = 'a' then 'flex' else 'core' end,
          'change_line', case when c.side = 'a'
             then 'It runs when at least ' || v_min || ' people have booked by the cut-off.'
             else 'It runs from one booking, and you are still paid the holding fee if nobody books.' end,
          'studio_name', (select s.name from studios s where s.id = p_studio_id),
          'schedule_link', instructor_portal_url(p_studio_id, '/instructor/schedule')),
        'class_tier:' || p_key || ':' || c.side || ':' || c.coach::text || ':' || (v_pairs -> 0 ->> c.side));
    end loop;
  elsif m.kind = 'move' then
    for e in select * from jsonb_array_elements(v_pairs) loop
      select * into o from class_occurrences w where w.id = (e ->> 'a')::uuid;
      v_res := move_occurrence(o.id, (e ->> 'to')::timestamptz, (e ->> 'to')::timestamptz + (o.ends_at - o.starts_at));
      if not coalesce((v_res ->> 'ok')::boolean, false) then
        raise exception 'The class on % can no longer move. Nothing was changed.', to_char(o.starts_at at time zone v_tz, 'FMDD FMMonth') using errcode = 'PT409';
      end if;
    end loop;
  else
    for e in select * from jsonb_array_elements(v_pairs) loop
      v_res := change_occurrence_type((e ->> 'a')::uuid, m.to_type, false);
      if not coalesce((v_res ->> 'ok')::boolean, false) then
        raise exception 'Somebody has booked the class on %. Nothing was changed.', e ->> 'date' using errcode = 'PT409';
      end if;
    end loop;
  end if;

  -- The promise of part 2, checked in the same transaction.
  v_after := class_plan_counts_run(p_studio_id, v_pairs);
  if v_after is distinct from v_before then
    raise exception 'That would change the number of classes in a week. Nothing was changed.' using errcode = 'PT409';
  end if;

  v_first := (v_pairs -> 0 ->> 'date')::date; v_last := (v_pairs -> -1 ->> 'date')::date;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'class_plan.applied', 'class_occurrences', (v_pairs -> 0 ->> 'a')::uuid,
          jsonb_build_object('kind', m.kind, 'a', m.slot_a, 'b', m.slot_b, 'gain_cents', m.gain_cents, 'count', v_n,
                             'first', v_first, 'last', v_last, 'series_follows', v_series, 'weeks', v_after, 'classes', v_pairs));
  return jsonb_build_object('ok', true, 'kind', m.kind, 'count', v_n, 'first', v_first, 'last', v_last, 'series_follows', v_series);
end $$;

-- Classes and core classes in each week a change touches.
create function class_plan_counts_run(p_studio_id uuid, p_pairs jsonb)
returns jsonb language sql stable security definer set search_path to 'public'
as $$
  select jsonb_agg(jsonb_build_object('week', z.wk, 'classes', z.n, 'core', z.core) order by z.wk)
    from (select date_trunc('week', o.starts_at at time zone s.timezone)::date as wk, count(*) as n,
                 count(*) filter (where coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end, ser.guarantee_tier,
                                    case when ser.flex then 'flex'::guarantee_tier end, 'core'::guarantee_tier) <> 'flex') as core
            from class_occurrences o join studios s on s.id = o.studio_id
            left join class_series ser on ser.id = o.series_id
           where o.studio_id = p_studio_id and o.status = 'scheduled' and not coalesce(o.is_private, false)
             and date_trunc('week', o.starts_at at time zone s.timezone)::date
                 in (select (p ->> 'week')::date from jsonb_array_elements(p_pairs) p)
           group by 1) z
$$;

-- -----------------------------------------------------------------------------
-- 6. The AI reader. The answer is the first text part, not the first part: the
-- model may reason first. An answer cut off at the limit is refused. Plain
-- sentences with no JSON round them are still an answer when they carry a
-- figure, except where an id is needed. The number check that follows is unchanged.
-- -----------------------------------------------------------------------------
create function narrative_answer_run(p_content text, p_kind text)
returns jsonb language plpgsql immutable
as $$
declare j jsonb := p_content::jsonb; v_txt text;
begin
  if j ->> 'stop_reason' = 'max_tokens' then raise exception 'the answer was cut off'; end if;
  select c.v ->> 'text' into v_txt
    from jsonb_array_elements(j -> 'content') with ordinality c(v, o)
   where coalesce(c.v ->> 'type', 'text') = 'text' and c.v ->> 'text' is not null
   order by c.o limit 1;
  -- A fenced block is still a valid answer wearing markdown.
  v_txt := btrim(regexp_replace(coalesce(v_txt, ''), '^\s*```[a-z]*\s*|\s*```\s*$', '', 'g'));
  if v_txt = '' then raise exception 'no answer'; end if;
  if v_txt ~ '\{\s*"text"' then return substring(v_txt from '\{.*\}')::jsonb; end if;
  if p_kind = 'lead' or v_txt !~ '[0-9]' then raise exception 'not the JSON that was asked for'; end if;
  return jsonb_build_object('text', v_txt);
end $$;

alter table dashboard_narratives drop constraint dashboard_narratives_kind_check;
alter table dashboard_narratives add constraint dashboard_narratives_kind_check
  check (kind = any (array['revenue', 'lead', 'attendance', 'draft', 'plan']));
-- 400 was spent on reasoning before the answer began.
update dashboard_ai_config set value = '1500' where key = 'max_tokens' and value::int < 1500;

CREATE OR REPLACE FUNCTION public.dashboard_facts(p_studio_id uuid, p_kind text, p_for_date date DEFAULT NULL::date, p_subject_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_name text; v_currency char(3); v_tz text; v_day date;
  v_fig jsonb := '{}'::jsonb; v_allowed text[] := '{}'; v_fallback text;
  v_ctx jsonb := '{}'::jsonb;
  r jsonb; hm jsonb; k jsonb; ins jsonb;
  v_days int := 30;
  v_top jsonb; v_dow text[] := array['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];
  m record; v_draft jsonb; v_spend bigint; v_rank int; v_gap int;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'dashboard facts are for owners, managers and the backend'
      using errcode = 'PT403';
  end if;
  select s.name, s.currency, s.timezone into v_name, v_currency, v_tz
    from studios s where s.id = p_studio_id;
  if v_name is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_day := coalesce(p_for_date, studio_today(p_studio_id));

  if p_kind = 'revenue' then
    r := dashboard_revenue(p_studio_id, v_day - (v_days - 1), v_day);
    if (r ->> 'state') = 'empty' then
      return jsonb_build_object('skip', true,
        'reason', 'no payments have ever been recorded, so there is nothing to explain');
    end if;

    v_fig := jsonb_build_object(
      'total',       jsonb_build_object('what','money taken in the period',
                       'text', dashboard_money_text((r->>'total_cents')::bigint, v_currency),
                       'n', round((r->>'total_cents')::bigint / 100.0)),
      'prior',       jsonb_build_object('what','money taken in the period before',
                       'text', dashboard_money_text((r->'trend'->>'prior')::bigint, v_currency),
                       'n', round((r->'trend'->>'prior')::bigint / 100.0)),
      'change_pct',  jsonb_build_object('what','per cent change against that period',
                       'text', coalesce((r->'trend'->>'pct'), 'not comparable'),
                       'n', (r->'trend'->>'pct')::numeric),
      'direction',   jsonb_build_object('what','which way it moved',
                       'text', r->'trend'->>'direction'),
      'days',        jsonb_build_object('what','length of the period in days','text', v_days::text, 'n', v_days),
      'bookings',    jsonb_build_object('what','bookings made in the period',
                       'text', r->'counts'->>'bookings', 'n', (r->'counts'->>'bookings')::numeric),
      'memberships_sold', jsonb_build_object('what','memberships sold in the period',
                       'text', r->'counts'->>'memberships_sold', 'n', (r->'counts'->>'memberships_sold')::numeric),
      'by_source',   r -> 'by_source');

    -- Every token the answer may contain: the figures above, plus each
    -- source's own amount and share.
    select array_agg(distinct t) into v_allowed from (
      select round((r->>'total_cents')::bigint / 100.0)::text as t
      union all select round((r->'trend'->>'prior')::bigint / 100.0)::text
      union all select abs((r->'trend'->>'pct')::numeric)::text where (r->'trend'->>'pct') is not null
      union all select v_days::text
      union all select (r->'counts'->>'bookings')
      union all select (r->'counts'->>'memberships_sold')
      union all select round((s->>'cents')::bigint / 100.0)::text from jsonb_array_elements(r->'by_source') s
      union all select (s->>'pct') from jsonb_array_elements(r->'by_source') s
    ) x where t is not null;

    select s into v_top from jsonb_array_elements(r->'by_source') s limit 1;
    v_fallback := 'You took ' || dashboard_money_text((r->>'total_cents')::bigint, v_currency)
      || ' in the last ' || v_days || ' days'
      || case when (r->'trend'->>'pct') is null then '.'
              else ', ' || abs((r->'trend'->>'pct')::numeric) || '% '
                   || case when (r->'trend'->>'direction') = 'down' then 'less' else 'more' end
                   || ' than the ' || v_days || ' days before.' end
      || case when v_top is null then ''
              else ' ' || (v_top->>'label') || ' were ' || (v_top->>'pct') || '% of it.' end;
    v_ctx := jsonb_build_object('period_days', v_days, 'currency', v_currency);

  elsif p_kind = 'attendance' then
    hm := dashboard_heatmap(p_studio_id, 90);
    -- jsonb_typeof, not IS NULL. jsonb_build_object with a SQL NULL stores a
    -- JSON null, and `hm -> 'peak'` reads that back as the jsonb value 'null'
    -- — which is not SQL NULL, so `is null` is false and the guard never
    -- fires. Found by a studio with classes but too few in any one slot to
    -- call a pattern.
    if (hm ->> 'state') = 'empty'
       or hm -> 'peak' is null or jsonb_typeof(hm -> 'peak') = 'null' then
      return jsonb_build_object('skip', true,
        'reason', 'not enough classes have run to see a pattern');
    end if;
    v_fig := jsonb_build_object(
      'peak_day',   jsonb_build_object('what','busiest day','text', v_dow[(hm->'peak'->>'dow')::int + 1]),
      'peak_hour',  jsonb_build_object('what','busiest hour, 24-hour clock','text', lpad(hm->'peak'->>'hour', 2, '0') || ':00',
                                       'n', (hm->'peak'->>'hour')::numeric),
      'peak_pct',   jsonb_build_object('what','how full that slot runs','text', hm->'peak'->>'occupancy',
                                       'n', (hm->'peak'->>'occupancy')::numeric),
      'peak_classes', jsonb_build_object('what','classes counted in that slot','text', hm->'peak'->>'classes',
                                       'n', (hm->'peak'->>'classes')::numeric),
      'quiet_day',  jsonb_build_object('what','quietest day','text', v_dow[(hm->'quiet'->>'dow')::int + 1]),
      'quiet_hour', jsonb_build_object('what','quietest hour','text', lpad(hm->'quiet'->>'hour', 2, '0') || ':00',
                                       'n', (hm->'quiet'->>'hour')::numeric),
      'quiet_pct',  jsonb_build_object('what','how full that slot runs','text', hm->'quiet'->>'occupancy',
                                       'n', (hm->'quiet'->>'occupancy')::numeric),
      'window_days', jsonb_build_object('what','how far back this looks','text','90','n',90));

    v_allowed := array[
      (hm->'peak'->>'hour'), (hm->'peak'->>'occupancy'), (hm->'peak'->>'classes'),
      (hm->'quiet'->>'hour'), (hm->'quiet'->>'occupancy'), (hm->'quiet'->>'classes'), '90',
      lpad(hm->'peak'->>'hour', 2, '0') || '00', lpad(hm->'quiet'->>'hour', 2, '0') || '00'];

    v_fallback := v_dow[(hm->'peak'->>'dow')::int + 1] || ' at '
      || lpad(hm->'peak'->>'hour', 2, '0') || ':00 is your fullest slot, running '
      || (hm->'peak'->>'occupancy') || '% across ' || (hm->'peak'->>'classes')
      || ' classes. ' || v_dow[(hm->'quiet'->>'dow')::int + 1] || ' at '
      || lpad(hm->'quiet'->>'hour', 2, '0') || ':00 is the quietest, at '
      || (hm->'quiet'->>'occupancy') || '%.';
    v_ctx := jsonb_build_object('window_days', 90, 'timezone', v_tz);

  elsif p_kind = 'lead' then
    select jsonb_agg(jsonb_build_object(
             'id', i.id, 'type', i.type, 'severity', i.severity, 'title', i.title,
             'observation', i.observation, 'why_it_matters', i.why_it_matters,
             'impact', case when i.estimated_impact_cents is null then null
                            else dashboard_money_text(i.estimated_impact_cents, v_currency) end)
             order by case i.severity when 'urgent' then 0 when 'warning' then 1 else 2 end,
                      i.estimated_impact_cents desc nulls last)
      into ins
      from ai_insights i
     where i.studio_id = p_studio_id and i.for_date = v_day and i.status = 'new';

    if ins is null or jsonb_array_length(ins) = 0 then
      return jsonb_build_object('skip', true,
        -- SAYING NOTHING IS A FEATURE. A brief that manufactures five items
        -- every morning to look busy trains the owner to stop reading it.
        'reason', 'nothing needs the owner today, which is an honest answer and not a gap');
    end if;

    v_fig := jsonb_build_object('insights', ins,
      'count', jsonb_build_object('what','how many are open','text', jsonb_array_length(ins)::text,
                                  'n', jsonb_array_length(ins)));
    select array_agg(distinct t) into v_allowed from (
      select jsonb_array_length(ins)::text as t
      union all select regexp_replace(x, '[^0-9.]', '', 'g')
        from jsonb_array_elements(ins) i,
             lateral unnest(narrative_numbers((i->>'observation') || ' ' || (i->>'title')
                            || ' ' || coalesce(i->>'impact',''))) x
    ) y where t is not null and t <> '';

    v_fallback := (ins->0->>'title') || ' — ' || (ins->0->>'observation');
    v_ctx := jsonb_build_object('open_insights', jsonb_array_length(ins));

  elsif p_kind = 'draft' then
    -- The message a retention insight offers to send. The DETERMINISTIC draft
    -- from migration 022 is the fallback, so the compose screen always has
    -- something in the field; the model's job is to make it sound like a
    -- person wrote it, and to use the two facts that make it land — how long
    -- it has been, and what this member is worth.
    --
    -- "IT NAMES PEOPLE AND MONEY." "Maria hasn't been in for three weeks and
    -- she is your fourth-highest spender this year" lands; "retention risk
    -- detected" does not. Both of those numbers are computed here.
    select mm.id, mm.first_name, coalesce(mm.preferred_name, mm.first_name) as calls_them,
           mm.health_band, mm.health_reason
      into m from members mm
     where mm.id = p_subject_id and mm.studio_id = p_studio_id;
    if m.id is null then
      raise exception 'no such member here' using errcode = 'PT404';
    end if;

    v_draft := message_draft_for(p_subject_id);
    select coalesce(sum(p.amount_cents), 0)::bigint into v_spend
      from payments p where p.member_id = p_subject_id
       and p.status in ('succeeded','partially_refunded')
       and coalesce(p.paid_at, p.created_at) >= now() - interval '365 days';
    select count(*) + 1 into v_rank from (
      select mm.id, coalesce(sum(p.amount_cents), 0) tot
        from members mm left join payments p on p.member_id = mm.id
             and p.status in ('succeeded','partially_refunded')
             and coalesce(p.paid_at, p.created_at) >= now() - interval '365 days'
       where mm.studio_id = p_studio_id and mm.status <> 'archived'
         and not coalesce(member_is_creator_only(mm.id), false)  -- Decision 134 (b)
       group by mm.id) t where t.tot > v_spend;
    select (studio_today(p_studio_id) - max((ci.checked_in_at at time zone v_tz)::date))
      into v_gap from check_ins ci where ci.member_id = p_subject_id;

    v_fig := jsonb_build_object(
      'name',       jsonb_build_object('what','what to call them','text', m.calls_them),
      'band',       jsonb_build_object('what','their health band','text', m.health_band),
      'reason',     jsonb_build_object('what','why, in the words the studio already uses','text', m.health_reason),
      'days_since', jsonb_build_object('what','days since their last visit',
                      'text', coalesce(v_gap::text, 'never been in'), 'n', v_gap),
      'spend_year', jsonb_build_object('what','what they have spent in the last year',
                      'text', dashboard_money_text(v_spend, v_currency),
                      'n', round(v_spend / 100.0)),
      'spend_rank', jsonb_build_object('what','where that ranks them among members',
                      'text', v_rank::text, 'n', v_rank),
      'subject',    jsonb_build_object('what','the deterministic subject line','text', v_draft ->> 'subject'));

    select array_agg(distinct t) into v_allowed from (
      select coalesce(v_gap::text, '') as t
      union all select round(v_spend / 100.0)::text
      union all select v_rank::text
      union all select x from unnest(narrative_numbers(coalesce(m.health_reason,'') || ' '
                                     || coalesce(v_draft ->> 'body',''))) x
    ) y where t is not null and t <> '';

    v_fallback := v_draft ->> 'body';
    v_ctx := jsonb_build_object(
      'subject', v_draft ->> 'subject',
      'template_key', v_draft ->> 'template_key',
      'marketing_opt_in', v_draft -> 'marketing_opt_in',
      'never_sends_itself', 'This is a draft. It lands in an editable field and a person presses send.');
  elsif p_kind = 'growth' then
    -- Decision 106. The growth numbers were computed by growth_insights() and
    -- stored on the week's ai_insights row; this arm only reads them back, so
    -- the verifier runs against the same figures the card shows, and
    -- growth_insights stays service-only (no transitive guard to trip here).
    select ai.action_payload into r
      from ai_insights ai
     where ai.studio_id = p_studio_id and ai.type = 'growth'
       and ai.subject_id is null and ai.for_date = v_day;
    if r is null or (r -> 'summary') is null or jsonb_typeof(r -> 'summary') = 'null' then
      return jsonb_build_object('skip', true,
        'reason', 'no growth numbers have been produced for this week yet');
    end if;
    v_fig := coalesce(r -> 'summary' -> 'figures', '{}'::jsonb);
    select array_agg(x) into v_allowed
      from jsonb_array_elements_text(coalesce(r -> 'summary' -> 'allowed', '[]'::jsonb)) x;
    v_fallback := r -> 'summary' ->> 'text';
    v_ctx := jsonb_build_object('week', r ->> 'week');

  elsif p_kind = 'plan' then
    -- Decision 147: the week's class plan. p_for_date is the week's Monday.
    r := class_plan_facts_run(p_studio_id, v_day);
    if coalesce((r ->> 'skip')::boolean, false) then return r; end if;
    v_fig := r -> 'figures';
    v_allowed := narrative_numbers(v_fig::text);
    v_fallback := r ->> 'text';
    v_ctx := jsonb_build_object('week', v_day);

  else
    raise exception 'unknown narrative kind %', p_kind using errcode = 'PT422';
  end if;

  return jsonb_build_object(
    'studio', v_name, 'currency', v_currency, 'date', v_day, 'kind', p_kind,
    'subject_id', p_subject_id,
    'figures', v_fig, 'allowed', to_jsonb(coalesce(v_allowed, '{}')),
    'fallback', v_fallback, 'context', v_ctx);
end $function$;

CREATE OR REPLACE FUNCTION public.narrative_prompt(p_kind text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case p_kind
  when 'draft' then
    'You are drafting a short message from a boutique fitness studio to one of '
    || 'its members, for a member of staff to read, edit and send. You are not '
    || 'sending it.' || E'\n\n'
    || 'You are given figures that have ALREADY BEEN COMPUTED. You must not '
    || 'compute, estimate, round or infer any number. Every numeral you write '
    || 'must appear in the "allowed" array exactly as it is given there. If a '
    || 'figure you want is not in that array, write the message without it.'
    || E'\n\n'
    || 'Warm, brief, and like one person writing to another. Use the name given. '
    || 'Do not mention health bands, scores, risk, systems or data. Do not '
    || 'guilt them about not coming. No emoji, no markdown, no subject line.'
    || E'\n\n' || 'Reply with JSON only: {"text": "the message body"}'
  when 'plan' then
    'You write a short weekly summary of class profit for the owner of a '
    || 'boutique fitness studio. It is read on a phone.' || E'\n\n'
    || 'You are given figures that have ALREADY BEEN COMPUTED. You must not '
    || 'compute, estimate, round or infer any number. Every numeral you write '
    || 'must appear in the figures exactly as it is given there. If a figure '
    || 'you want is not there, write the sentence without it. Do not add up, '
    || 'compare or convert anything.' || E'\n\n'
    || 'Write four to six short sentences: what works, what does not, and then '
    || 'the moves in the "moves" list, at most three, in the order given. Only '
    || 'ever name a move that is in that list; if the list is empty, say that no '
    || 'change would clearly earn more this week. Say "estimated" for a gain. '
    || 'Where a class lost money because its seats were free first classes, say '
    || 'so, since those bring new people.' || E'\n\n'
    || 'Plain sentences. No greeting, no heading, no bullet points, no markdown, '
    || 'no emoji, no dashes as punctuation.' || E'\n\n'
    || 'Reply with JSON only: {"text": "..."}'
  when 'lead' then
    'You are choosing which one thing a studio owner should look at first this '
    || 'morning, from a list that has already been produced for them.' || E'\n\n'
    || 'You are given figures that have ALREADY BEEN COMPUTED. You must not '
    || 'compute, estimate, round or infer any number. Every numeral you write '
    || 'must appear in the "allowed" array exactly as it is given there.'
    || E'\n\n'
    || 'Choose exactly one of the insights by its id. You may only choose from '
    || 'the list; you may not add, merge or invent one. Write one or two '
    || 'sentences saying what it is and why it is the one that matters today. '
    || 'Name people and amounts where the figures give them. Do not tell the '
    || 'owner what to do — the screen carries the button.' || E'\n\n'
    || 'Plain sentences. No greeting, no heading, no bullet points, no markdown, '
    || 'no emoji.' || E'\n\n'
    || 'Reply with JSON only: {"text": "...", "lead_id": "<one id from the list>"}'
  else
    'You write two or three sentences for the dashboard of a boutique fitness '
    || 'studio, for the owner to read in the morning.' || E'\n\n'
    || 'You are given figures that have ALREADY BEEN COMPUTED. You must not '
    || 'compute, estimate, round or infer any number. Every numeral you write '
    || 'must appear in the "allowed" array exactly as it is given there. If a '
    || 'figure you want is not in that array, write the sentence without it. Do '
    || 'not add up, compare or convert anything.' || E'\n\n'
    || 'Say what moved and what carried it. Plain sentences, as one person to '
    || 'another. No greeting, no heading, no bullet points, no markdown, no '
    || 'emoji, no exclamation marks. Do not tell the owner what to do — the '
    || 'screen carries the buttons.' || E'\n\n'
    || 'Reply with JSON only: {"text": "..."}'
  end
$function$;

CREATE OR REPLACE FUNCTION public.reconcile_dashboard_narratives()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'net'
AS $function$
declare
  r record; resp record; v_txt text; v_json jsonb; v_lead uuid;
  v_allowed text[]; v_bad text;
  n_ready int := 0; n_rejected int := 0; n_failed int := 0; n_waiting int := 0;
begin
  if not is_service_context() then
    raise exception 'narratives are reconciled by the backend, not by a user'
      using errcode = 'PT403';
  end if;

  for r in select * from dashboard_narratives
            where status = 'pending' and net_request_id is not null
  loop
    select * into resp from net._http_response where id = r.net_request_id;
    if not found then
      if r.queued_at < now() - interval '10 minutes' then
        update dashboard_narratives
           set status = 'failed', completed_at = now(),
               error = 'No answer within ten minutes. The written figures stand.'
         where id = r.id;
        n_failed := n_failed + 1;
      else
        n_waiting := n_waiting + 1;
      end if;
      continue;
    end if;

    if resp.status_code is null or resp.status_code not between 200 and 299 then
      update dashboard_narratives
         set status = 'failed', completed_at = now(),
             response_body = case when resp.content is null then null
                                  else jsonb_build_object('raw', left(resp.content, 2000)) end,
             error = coalesce(resp.error_msg, 'HTTP ' || coalesce(resp.status_code::text, '?'))
       where id = r.id;
      n_failed := n_failed + 1;
      continue;
    end if;

    begin
      -- Decision 147 (c): the answer is the first TEXT part, wherever it sits.
      v_json := narrative_answer_run(resp.content, r.kind);
    exception when others then
      update dashboard_narratives
         set status = 'failed', completed_at = now(),
             response_body = jsonb_build_object('raw', left(coalesce(resp.content,''), 2000)),
             error = 'The answer was not the JSON that was asked for.'
       where id = r.id;
      n_failed := n_failed + 1;
      continue;
    end;

    select array_agg(value #>> '{}') into v_allowed
      from jsonb_array_elements(r.facts -> 'allowed');
    v_bad := narrative_offending_number(v_json ->> 'text', coalesce(v_allowed, '{}'));

    -- A number nothing computed. Refused outright — the deterministic
    -- sentence is already correct and on the screen, and a caveat under a
    -- wrong figure is not a fix.
    if v_bad is not null then
      update dashboard_narratives
         set status = 'rejected', completed_at = now(),
             response_body = v_json,
             error = 'Refused: the sentence contained ' || v_bad
                     || ', which is not one of the figures it was given.'
       where id = r.id;
      n_rejected := n_rejected + 1;
      continue;
    end if;

    -- For the lead, the chosen insight must be one that was offered. The
    -- model may reorder the set; it may not add to it.
    v_lead := null;
    if r.kind = 'lead' then
      begin
        v_lead := (v_json ->> 'lead_id')::uuid;
      exception when others then v_lead := null; end;
      if v_lead is null or not exists (
           select 1 from jsonb_array_elements(r.facts -> 'figures' -> 'insights') i
            where (i ->> 'id')::uuid = v_lead) then
        update dashboard_narratives
           set status = 'rejected', completed_at = now(), response_body = v_json,
               error = 'Refused: it led on something that was not in the list.'
         where id = r.id;
        n_rejected := n_rejected + 1;
        continue;
      end if;
    end if;

    if coalesce(trim(v_json ->> 'text'), '') = '' then
      update dashboard_narratives
         set status = 'failed', completed_at = now(), response_body = v_json,
             error = 'Empty answer.'
       where id = r.id;
      n_failed := n_failed + 1;
      continue;
    end if;

    update dashboard_narratives
       set status = 'ready', completed_at = now(), body = trim(v_json ->> 'text'),
           lead_insight_id = v_lead, response_body = v_json, error = null
     where id = r.id;
    n_ready := n_ready + 1;
  end loop;

  return jsonb_build_object('ready', n_ready, 'rejected', n_rejected,
                            'failed', n_failed, 'waiting', n_waiting);
end $function$;

CREATE OR REPLACE FUNCTION public.run_due_dashboard_narratives()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  s record; m record; n_studios int := 0; n_queued int := 0; v_drafts int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;

  for s in
    select b.studio_id, b.brief_date
      from morning_briefs b
     where b.brief_date = studio_today(b.studio_id)
       and not exists (select 1 from dashboard_narratives d
                        where d.studio_id = b.studio_id and d.for_date = b.brief_date
                          and d.kind <> 'plan')
  loop
    n_studios := n_studios + 1;
    perform queue_dashboard_narrative(s.studio_id, 'revenue',    null, s.brief_date);
    perform queue_dashboard_narrative(s.studio_id, 'attendance', null, s.brief_date);
    perform queue_dashboard_narrative(s.studio_id, 'lead',       null, s.brief_date);
    n_queued := n_queued + 3;

    -- A draft per member the brief is already offering to message. Capped,
    -- and only where there is a button that would use it: a draft nobody can
    -- reach is a call to an API for nothing.
    v_drafts := 0;
    for m in
      select distinct i.subject_id
        from ai_insights i
       where i.studio_id = s.studio_id and i.for_date = s.brief_date
         and i.status = 'new' and i.subject_type = 'member'
         and i.subject_id is not null
         and i.action_type in ('message_member','message')
       limit 5
    loop
      perform queue_dashboard_narrative(s.studio_id, 'draft', m.subject_id, s.brief_date);
      n_queued := n_queued + 1; v_drafts := v_drafts + 1;
    end loop;
  end loop;

  -- Decision 147: one class-plan summary a week, once the week's numbers are in.
  -- A failed one is tried again the next day.
  for s in
    select d.studio_id, d.week
      from demand_runs d
      join studios st on st.id = d.studio_id and st.status = 'active'
     where d.week = date_trunc('week', studio_today(d.studio_id))::date
       and not exists (select 1 from dashboard_narratives n
                        where n.studio_id = d.studio_id and n.for_date = d.week and n.kind = 'plan'
                          and (n.status <> 'failed' or n.queued_at > now() - interval '20 hours'))
  loop
    begin
      perform queue_dashboard_narrative(s.studio_id, 'plan', null, s.week);
      n_queued := n_queued + 1;
    exception when others then
      raise warning 'class plan summary for % failed: %', s.studio_id, sqlerrm;
    end;
  end loop;

  return jsonb_build_object('studios', n_studios, 'queued', n_queued);
end $function$;

-- -----------------------------------------------------------------------------
-- 7. The coach's note when a tap changes their class to flex or core.
-- -----------------------------------------------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('instructor_class_tier', '{class_name} on {slot} is {tier} from {from_date}',
'Hi {first_name},

{class_name} on {slot} is {tier} from {from_date}. {change_line}

Open my schedule: {schedule_link}

Thank you!

{studio_name}',
'<p>Hi {first_name},</p><p>{class_name} on {slot} is {tier} from {from_date}. {change_line}</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>{studio_name}</p>',
'Decision 147. To the coach when a class-plan swap changes their class to flex or core. Email, once per swap.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, 'instructor_class_tier', '{class_name} on {slot} is {tier} from {from_date}',
'Hi Coach {first_name},

{class_name} on {slot} is {tier} from {from_date}. {change_line}

[Open my schedule]({schedule_link})

Thank you!

RPC Studio',
'<p>Hi Coach {first_name},</p><p>{class_name} on {slot} is {tier} from {from_date}. {change_line}</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>RPC Studio</p>',
'Hi Coach {first_name},

{class_name} on {slot} is {tier} from {from_date}. {change_line}

Open my schedule: {schedule_link}

Thank you!

RPC Studio'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- -----------------------------------------------------------------------------
-- 8. Who may call what.
-- -----------------------------------------------------------------------------
do $grants$
declare f record; n int := 0; v_anon int;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('class_plan_slots_run', 'class_plan_moves_run', 'class_plan_label_run', 'class_plan_facts_run',
                                'class_plan_counts_run', 'class_plan', 'class_plan_apply', 'narrative_answer_run') loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    if f.proname in ('class_plan', 'class_plan_apply') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 8 then raise exception 'Decision 147: expected 8 functions, found %', n; end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('class_plan_slots_run', 'class_plan_moves_run', 'class_plan_facts_run', 'class_plan_counts_run',
                                'queue_dashboard_narrative', 'reconcile_dashboard_narratives', 'run_due_dashboard_narratives', 'narrative_answer_run')
              and has_function_privilege('authenticated', p.oid, 'execute')) then
    raise exception 'Decision 147: an internal function is open to signed-in users';
  end if;
  select count(*) into v_anon from pg_proc q
   where q.pronamespace = 'public'::regnamespace and has_function_privilege('anon', q.oid, 'execute');
  if v_anon <> 16 then raise exception 'Decision 147: the anon surface must stay sixteen, found %', v_anon; end if;
end $grants$;
