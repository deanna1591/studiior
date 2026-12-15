-- Decision 147: a move only goes to an hour most of the coming weeks still use,
-- and the weekly summary has room to finish.
-- re-issues: class_plan_moves_run(uuid, date)
--
-- The range of hours was read from every coming week, so two December weeks that
-- still hold 9 PM and 10 PM classes let a move be suggested to 9 PM in January,
-- when the timetable ends at 8 PM. One rule changes; everything else is the
-- definition from 20260834460000.

CREATE OR REPLACE FUNCTION public.class_plan_moves_run(p_studio_id uuid, p_today date DEFAULT NULL::date)
 RETURNS TABLE(rank integer, kind text, move_key text, gain_cents integer, slot_a jsonb, slot_b jsonb, to_type uuid, pairs jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
            -- Only hours most of the coming weeks still use: a late hour left over
            -- from December is not one to move a class into.
            from (select min(y.hr) as lo, max(y.hr) as hi
                    from (select f.hr from f group by f.hr
                           having 2 * count(distinct f.wk) >= (select count(distinct f3.wk) from f f3)) y) x cross join lateral generate_series(x.lo, x.hi) g(hr)),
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
end $function$;

-- `create or replace` keeps the function closed; this proves it.
do $$ begin
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'class_plan_moves_run'
              and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))) then
    raise exception 'Decision 147: class_plan_moves_run is open to a client role';
  end if;
end $$;

-- The first weekly summary was cut off: the model thinks first, and its thinking
-- counts against the same allowance as the answer. It is a ceiling, not a target.
update dashboard_ai_config set value = '4000' where key = 'max_tokens' and value::int < 4000;
update dashboard_ai_config set value = '90000' where key = 'timeout_ms' and value::int < 90000;

-- This week's summary was refused for that and its written version holds the old
-- list, so it is written again.
delete from dashboard_narratives where kind = 'plan';
