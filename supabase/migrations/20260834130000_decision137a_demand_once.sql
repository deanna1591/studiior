-- creates: demand_weekday_tier_run(uuid,int,int,guarantee_tier,int,date)
-- re-issues: demand_layer(uuid), demand_act(uuid,text,text,date,boolean)
--
-- Decision 137 (a), Step 47: a demand action is done once a week.
--  1. A slot acted on this week leaves This week's actions; demand_layer returns
--     done_this_week (one per slot and action, the latest, with who).
--  2. demand_act refuses a repeat of the same action on the same slot in the
--     same week, "Already done." (PT409), before it changes anything or writes
--     an audit row. An advisory lock queues two presses at once.
--  3. Outcomes: one entry per week, slot and action, the latest. Repeat rows
--     already on hosted are hidden by this rule; nothing is deleted.
--  4. (app) the sheet's button turns into Done {date} at once.
--  5. A series-scope Make core or Switch to flex on a series that also runs at
--     another weekday or hour changes only this slot's classes
--     (demand_weekday_tier_run) and leaves the series row alone; a series with
--     one weekday still goes through set_series_guarantee as before.
-- Both re-issued functions are copied from migration 20260834120000 (hosted
-- matched it byte for byte, md5 of prosrc, before this was written) with only
-- the marked edits.

-- -----------------------------------------------------------------------------
-- 1. The weekday-only tier change (internal; demand_act is its only caller)
-- -----------------------------------------------------------------------------
create or replace function demand_weekday_tier_run(p_series_id uuid, p_dow int, p_hr int, p_tier guarantee_tier,
                                                   p_min int, p_from date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_tz text; n int; n_standalone int := 0; v_through date;
begin
  select s.timezone into v_tz from class_series cs join studios s on s.id = cs.studio_id where cs.id = p_series_id;
  if not found then raise exception 'no such series' using errcode = 'PT404'; end if;

  -- set_series_guarantee's own per-class update and its guards (scheduled, in
  -- the future, not committed, not a creator session, on or after the date),
  -- narrowed to one weekday and hour. The series row is not touched, so the
  -- series' other days keep their tier.
  update class_occurrences o
     set guarantee_tier = p_tier,
         flex           = (p_tier = 'flex'),
         minimum_bookings = case when p_tier = 'flex'
                                 then coalesce(p_min, o.minimum_bookings)
                                 else o.minimum_bookings end,
         core_min_bookings = case when p_tier = 'core'
                                  then coalesce(p_min, o.core_min_bookings)
                                  else o.core_min_bookings end,
         updated_at = now()
   where o.series_id = p_series_id
     and o.starts_at > now()
     and o.status = 'scheduled'
     and o.committed_at is null
     and o.creator_campaign_id is null
     and (o.starts_at at time zone coalesce(v_tz, 'UTC'))::date >= p_from
     and extract(isodow from o.starts_at at time zone coalesce(v_tz, 'UTC'))::int = p_dow
     and extract(hour from o.starts_at at time zone coalesce(v_tz, 'UTC'))::int = p_hr;
  get diagnostics n = row_count;

  select max((o.starts_at at time zone coalesce(v_tz, 'UTC'))::date) into v_through
    from class_occurrences o
   where o.series_id = p_series_id and o.status = 'scheduled' and o.starts_at > now()
     and extract(isodow from o.starts_at at time zone coalesce(v_tz, 'UTC'))::int = p_dow
     and extract(hour from o.starts_at at time zone coalesce(v_tz, 'UTC'))::int = p_hr;

  if p_tier = 'flex' then
    select count(*) into n_standalone
      from class_occurrences o
     where o.series_id = p_series_id and o.status = 'scheduled' and o.starts_at > now()
       and coalesce(o.flex, false)
       and extract(isodow from o.starts_at at time zone coalesce(v_tz, 'UTC'))::int = p_dow
       and extract(hour from o.starts_at at time zone coalesce(v_tz, 'UTC'))::int = p_hr
       and not occurrence_is_adjacent_run(o.id);
  end if;

  return jsonb_build_object('ok', true, 'tier', p_tier, 'occurrences_updated', n,
                            'standalone_count', n_standalone, 'applies_from', p_from, 'pinned', 0,
                            'weekday_only', true, 'dow', p_dow, 'hr', p_hr, 'through', v_through);
end $$;

-- -----------------------------------------------------------------------------
-- 2. demand_layer, re-issued
-- -----------------------------------------------------------------------------
create or replace function demand_layer(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_tz text; v_week date; v_last date; v_launch date; v_sig_from timestamptz;
        v_strip jsonb; v_slots jsonb; v_actions jsonb; v_outcomes jsonb; v_run demand_runs%rowtype;
        v_done jsonb; v_week_ts timestamptz;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers see demand' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;
  v_last := v_week - 7;
  v_week_ts := v_week::timestamp at time zone v_tz;
  if not exists (select 1 from demand_runs where studio_id = p_studio_id and week = v_week) then
    perform demand_rollup_run(p_studio_id, null);
  end if;
  select * into v_run from demand_runs where studio_id = p_studio_id and week = v_week;
  v_launch := date_trunc('week', studio_opened_on(p_studio_id))::date;
  select min(created_at) into v_sig_from from demand_signals where studio_id = p_studio_id;

  -- The strip: last complete week against the week before it.
  select jsonb_build_object(
    'week', v_last,
    'is_launch', bool_or(d.is_launch) filter (where d.week = v_last),
    'bookings', coalesce(sum(d.booked) filter (where d.week = v_last), 0),
    'bookings_prev', coalesce(sum(d.booked) filter (where d.week = v_last - 7), 0),
    'prev_is_launch', coalesce(bool_or(d.is_launch) filter (where d.week = v_last - 7), false),
    'has_prev', count(*) filter (where d.week = v_last - 7) > 0,
    'wanted', (select count(distinct x) from demand_slot_weeks d2,
                 unnest(d2.wanted_waitlist || d2.wanted_checkout) x
                where d2.studio_id = p_studio_id and d2.week = v_last),
    'wanted_signals', (select count(distinct x) from demand_slot_weeks d2,
                 unnest(d2.wanted_open || d2.wanted_refused) x
                where d2.studio_id = p_studio_id and d2.week = v_last),
    'flex_lost_1', coalesce(sum(d.flex_lost_1) filter (where d.week = v_last), 0),
    'holding_cents', coalesce(sum(d.holding_cents) filter (where d.week = v_last and d.holding_empty > 0), 0),
    'holding_classes', coalesce(sum(d.holding_empty) filter (where d.week = v_last), 0),
    'ran', coalesce(sum(d.ran) filter (where d.week = v_last), 0),
    'scheduled', coalesce(sum(d.n_classes) filter (where d.week = v_last), 0),
    'busiest', (select jsonb_build_object('dow', b.dow, 'hr', b.hr, 'booked', b.n)
                  from (select d3.dow, d3.hr, sum(d3.booked)::int as n from demand_slot_weeks d3
                         where d3.studio_id = p_studio_id and d3.week = v_last
                         group by d3.dow, d3.hr order by 3 desc, 1, 2 limit 1) b where b.n > 0))
    into v_strip
    from demand_slot_weeks d where d.studio_id = p_studio_id;

  -- Every slot with a week in its last four, or a class still to come.
  with l4 as (
    select d.*, row_number() over (partition by d.dow, d.hr, d.type_key order by d.week desc) as rn
      from demand_slot_weeks d
     where d.studio_id = p_studio_id and d.week < v_week and not d.is_launch
  ),
  keys as (
    select dow, hr, type_key, max(type_name) as type_name from demand_slot_weeks
     where studio_id = p_studio_id and week >= v_last - 21 group by 1, 2, 3
  ),
  nxt as (
    select distinct on (x.dow, x.hr, x.type_key) x.*
      from (
        select o.id, o.starts_at, o.series_id, o.instructor_id, o.capacity, o.booked_count,
               i.display_name as coach,
               extract(isodow from o.starts_at at time zone v_tz)::int as dow,
               extract(hour from o.starts_at at time zone v_tz)::int as hr,
               coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))) as type_key
          from class_occurrences o
          left join instructors i on i.id = o.instructor_id
         where o.studio_id = p_studio_id and o.status = 'scheduled'
           and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
           and o.creator_campaign_id is null and not coalesce(o.hidden_from_members, false)
           and o.starts_at > now() and o.starts_at < ((v_week + 21)::timestamp at time zone v_tz)
      ) x
     order by x.dow, x.hr, x.type_key, x.starts_at
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'dow', k.dow, 'hr', k.hr, 'type_key', k.type_key, 'type_name', k.type_name,
           'avg_booked', (select round(avg(l.booked), 1) from l4 l
                           where l.rn <= 4 and (l.dow, l.hr, l.type_key) = (k.dow, k.hr, k.type_key)),
           'weeks', coalesce((select jsonb_agg(jsonb_build_object(
                        'week', l.week, 'booked', l.booked, 'capacity', l.capacity, 'tier', l.tier,
                        'coaches', l.coaches, 'ran', l.ran, 'n_classes', l.n_classes,
                        'holding_cents', l.holding_cents, 'holding_empty', l.holding_empty,
                        'waitlist', cardinality(l.wanted_waitlist), 'checkout', cardinality(l.wanted_checkout),
                        'open', cardinality(l.wanted_open), 'refused', cardinality(l.wanted_refused))
                        order by l.week desc)
                       from l4 l where l.rn <= 4 and (l.dow, l.hr, l.type_key) = (k.dow, k.hr, k.type_key)), '[]'),
           'launch', (select jsonb_build_object('week', d.week, 'booked', d.booked, 'tier', d.tier, 'capacity', d.capacity)
                        from demand_slot_weeks d where d.studio_id = p_studio_id and d.is_launch
                         and (d.dow, d.hr, d.type_key) = (k.dow, k.hr, k.type_key)),
           'next', case when n.id is null then null else jsonb_build_object(
                     'occurrence_id', n.id, 'starts_at', n.starts_at, 'series_id', n.series_id,
                     'instructor_id', n.instructor_id, 'coach', n.coach, 'capacity', n.capacity,
                     'booked', n.booked_count,
                     -- 137 (a) part 5: the weekdays this series runs on, so the
                     -- sheet can say a series action changes only this one.
                     'series_days', case when n.series_id is null then null else
                        (select coalesce(jsonb_agg(distinct extract(isodow from w.starts_at at time zone v_tz)::int), '[]')
                           from class_occurrences w
                          where w.series_id = n.series_id and w.status = 'scheduled' and w.starts_at > now()) end,
                     'tier', (select g.tier::text from occurrence_guarantee_run(n.id) g),
                     'budget', case when n.instructor_id is null then null else jsonb_build_object(
                        'budget', (select coalesce(core_classes_per_week, 1) from instructors where id = n.instructor_id),
                        'used', demand_coach_core_count_run(n.instructor_id,
                                  date_trunc('week', n.starts_at at time zone v_tz)::date)) end) end,
           'rule', r.rule, 'evidence', r.evidence,
           'done', (select jsonb_build_object('action', a.after->>'action', 'at', a.created_at)
                      from audit_logs a
                     where a.studio_id = p_studio_id and a.action = 'demand.action'
                       and a.created_at >= (v_week::timestamp at time zone v_tz)
                       and (a.after->'slot'->>'dow')::int = k.dow and (a.after->'slot'->>'hr')::int = k.hr
                       and a.after->'slot'->>'type_key' = k.type_key
                     order by a.created_at desc limit 1),
           -- 137 (a): every action done on this slot this week, latest of each.
           'done_all', (select coalesce(jsonb_agg(jsonb_build_object('action', x.act, 'at', x.at) order by x.at), '[]')
                          from (select distinct on (a.after->>'action') a.after->>'action' as act, a.created_at as at
                                  from audit_logs a
                                 where a.studio_id = p_studio_id and a.action = 'demand.action'
                                   and a.created_at >= v_week_ts
                                   and (a.after->'slot'->>'dow')::int = k.dow and (a.after->'slot'->>'hr')::int = k.hr
                                   and a.after->'slot'->>'type_key' = k.type_key
                                 order by a.after->>'action', a.created_at desc) x)
         ) order by k.dow, k.hr, k.type_name), '[]')
    into v_slots
    from keys k
    left join nxt n on (n.dow, n.hr, n.type_key) = (k.dow, k.hr, k.type_key)
    left join demand_recommendations r
      on r.studio_id = p_studio_id and r.week = v_week and (r.dow, r.hr, r.type_key) = (k.dow, k.hr, k.type_key);

  select coalesce(jsonb_agg(jsonb_build_object('dow', r.dow, 'hr', r.hr, 'type_key', r.type_key,
           'type_name', r.type_name, 'rule', r.rule, 'evidence', r.evidence,
           'next_occurrence_id', r.next_occurrence_id, 'next_starts_at', r.next_starts_at)
         order by array_position(array['make_core', 'promote', 'flex_it', 'consolidate'], r.rule), r.dow, r.hr), '[]')
    into v_actions
    from demand_recommendations r where r.studio_id = p_studio_id and r.week = v_week
     -- 137 (a) part 1: a slot acted on this week leaves the list.
     and not exists (select 1 from audit_logs a
                      where a.studio_id = p_studio_id and a.action = 'demand.action'
                        and a.created_at >= v_week_ts
                        and (a.after->'slot'->>'dow')::int = r.dow and (a.after->'slot'->>'hr')::int = r.hr
                        and a.after->'slot'->>'type_key' = r.type_key);

  -- 137 (a) part 1: the actions done this week, one per slot and action (the
  -- latest), with who pressed it.
  select coalesce(jsonb_agg(jsonb_build_object(
           'action', x.after->>'action', 'rule', x.after->>'rule', 'slot', x.after->'slot', 'at', x.created_at,
           'who', coalesce(nullif(split_part(btrim(coalesce(p.full_name, '')), ' ', 1), ''), 'Staff'))
         order by x.created_at), '[]')
    into v_done
    from (select distinct on (a.after->'slot'->>'dow', a.after->'slot'->>'hr', a.after->'slot'->>'type_key', a.after->>'action') a.*
            from audit_logs a
           where a.studio_id = p_studio_id and a.action = 'demand.action' and a.created_at >= v_week_ts
           order by a.after->'slot'->>'dow', a.after->'slot'->>'hr', a.after->'slot'->>'type_key', a.after->>'action',
                    a.created_at desc) x
    left join profiles p on p.id = x.actor_user_id;

  -- Outcomes: every action, with bookings in the four weeks before its week
  -- against the four weeks after, once those four weeks have passed.
  -- 137 (a) part 3: one entry per week, slot and action, the latest; a repeat
  -- row is hidden here, never deleted.
  select coalesce(jsonb_agg(o.j order by o.at desc), '[]') into v_outcomes
    from (
      select a.created_at as at, jsonb_build_object(
               'at', a.created_at, 'action', a.after->>'action', 'rule', a.after->>'rule',
               'slot', a.after->'slot',
               'ready', date_trunc('week', (a.created_at at time zone v_tz)::date)::date + 35 <= v_week,
               'before', (select sum(d.booked) from demand_slot_weeks d
                           where d.studio_id = p_studio_id
                             and (d.dow, d.hr, d.type_key) = ((a.after->'slot'->>'dow')::int, (a.after->'slot'->>'hr')::int, a.after->'slot'->>'type_key')
                             and d.week >= date_trunc('week', (a.created_at at time zone v_tz)::date)::date - 28
                             and d.week <  date_trunc('week', (a.created_at at time zone v_tz)::date)::date),
               'after', (select sum(d.booked) from demand_slot_weeks d
                           where d.studio_id = p_studio_id
                             and (d.dow, d.hr, d.type_key) = ((a.after->'slot'->>'dow')::int, (a.after->'slot'->>'hr')::int, a.after->'slot'->>'type_key')
                             and d.week >  date_trunc('week', (a.created_at at time zone v_tz)::date)::date
                             and d.week <= date_trunc('week', (a.created_at at time zone v_tz)::date)::date + 28)) as j
        from (select distinct on (date_trunc('week', (a0.created_at at time zone v_tz)::date),
                                  a0.after->'slot'->>'dow', a0.after->'slot'->>'hr', a0.after->'slot'->>'type_key',
                                  a0.after->>'action') a0.*
                from audit_logs a0
               where a0.studio_id = p_studio_id and a0.action = 'demand.action'
               order by date_trunc('week', (a0.created_at at time zone v_tz)::date),
                        a0.after->'slot'->>'dow', a0.after->'slot'->>'hr', a0.after->'slot'->>'type_key',
                        a0.after->>'action', a0.created_at desc) a
       order by a.created_at desc limit 20
    ) o;

  return jsonb_build_object(
    'week', v_week, 'last_week', v_last, 'launch_week', v_launch, 'timezone', v_tz,
    'computed_at', v_run.ran_at, 'roll_up_ms', v_run.ms,
    'signals_from', v_sig_from,
    'signals_ready', v_sig_from is not null and v_sig_from <= now() - interval '28 days',
    'strip', v_strip, 'slots', v_slots, 'actions', v_actions, 'done_this_week', v_done, 'outcomes', v_outcomes);
end $$;

-- -----------------------------------------------------------------------------
-- 3. demand_act, re-issued
-- -----------------------------------------------------------------------------
create or replace function demand_act(p_occurrence_id uuid, p_action text, p_scope text default 'series',
                                      p_applies_from date default null, p_confirm_cancel boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o class_occurrences%rowtype; v_tz text; v_dow int; v_hr int; v_key text; v_name text;
        v_week date; v_local date; v_from date; v_rec demand_recommendations%rowtype; v_evidence jsonb;
        v_res jsonb; v_budget int; v_used int; v_tier text; v_coach text; v_flexmin int; r record; n int := 0;
        v_multi boolean := false;
begin
  if p_action is null or p_action not in ('make_core', 'switch_flex', 'hide', 'push') then
    raise exception 'unknown action' using errcode = 'PT422';
  end if;
  if p_scope is null or p_scope not in ('series', 'class') then
    raise exception 'scope must be series or class' using errcode = 'PT422';
  end if;
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = o.studio_id;
  v_local := (o.starts_at at time zone v_tz)::date;
  v_dow   := extract(isodow from o.starts_at at time zone v_tz)::int;
  v_hr    := extract(hour from o.starts_at at time zone v_tz)::int;
  select coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))), coalesce(ct.name, o.name)
    into v_key, v_name from class_types ct right join (select 1) one on ct.id = o.class_type_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;
  select * into v_rec from demand_recommendations
   where studio_id = o.studio_id and week = v_week and dow = v_dow and hr = v_hr and type_key = v_key;
  v_evidence := case when v_rec.rule is null then null else v_rec.evidence end;

  -- 137 (a) part 2: one press per slot, action and week. The lock makes two
  -- presses at once queue, so the second one sees the first one's row.
  perform pg_advisory_xact_lock(hashtext('demand_act:' || o.studio_id::text || ':' || v_dow || ':' || v_hr || ':'
                                         || v_key || ':' || p_action || ':' || v_week::text));
  if exists (select 1 from audit_logs a
              where a.studio_id = o.studio_id and a.action = 'demand.action'
                and a.after->>'action' = p_action and a.after->>'week' = v_week::text
                and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
                and a.after->'slot'->>'type_key' = v_key) then
    raise exception 'Already done.' using errcode = 'PT409';
  end if;

  -- 137 (a) part 5: a series that also runs at another weekday or hour is
  -- changed only at this slot's weekday and hour; the series row is left alone.
  if o.series_id is not null then
    select coalesce(rrule_part(cs.rrule, 'BYDAY'), '') like '%,%' into v_multi from class_series cs where cs.id = o.series_id;
    v_multi := coalesce(v_multi, false) or exists (
      select 1 from class_occurrences w
       where w.series_id = o.series_id and w.status = 'scheduled' and w.starts_at > now()
         and (extract(isodow from w.starts_at at time zone v_tz)::int <> v_dow
              or extract(hour from w.starts_at at time zone v_tz)::int <> v_hr));
  end if;
  if p_scope = 'series' and o.series_id is null and p_action in ('make_core', 'switch_flex') then
    raise exception 'this class is a one-off, so there is no series to change' using errcode = 'PT409';
  end if;
  v_from := greatest(coalesce(p_applies_from, v_local), (now() at time zone v_tz)::date);

  if p_action = 'make_core' then
    if o.instructor_id is not null then
      select coalesce(core_classes_per_week, 1), display_name into v_budget, v_coach
        from instructors where id = o.instructor_id;
      select g.tier::text into v_tier from occurrence_guarantee_run(o.id) g;
      v_used := demand_coach_core_count_run(o.instructor_id,
                  date_trunc('week', case when p_scope = 'series' then v_from else v_local end)::date);
      if v_used + (case when v_tier in ('core', 'always') then 0 else 1 end) > v_budget then
        raise exception '% already holds % core % that week, budget %. Raise the budget on their profile first.',
          coalesce(v_coach, 'This coach'), v_used, case when v_used = 1 then 'class' else 'classes' end, v_budget
          using errcode = 'PT409';
      end if;
    end if;
    if p_scope = 'series' and v_multi then
      v_res := demand_weekday_tier_run(o.series_id, v_dow, v_hr, 'core'::guarantee_tier, null, v_from);
    elsif p_scope = 'series' then
      v_res := set_series_guarantee(o.series_id, 'core'::guarantee_tier, null, null, v_from);
    else
      v_res := set_occurrence_day_tier(o.id, 'core', false);
    end if;
  elsif p_action = 'switch_flex' then
    if p_scope = 'series' then
      select coalesce(flex_min_bookings, 2) into v_flexmin from studio_settings where studio_id = o.studio_id;
      if v_multi then
        v_res := demand_weekday_tier_run(o.series_id, v_dow, v_hr, 'flex'::guarantee_tier, coalesce(v_flexmin, 2), v_from);
      else
        v_res := set_series_guarantee(o.series_id, 'flex'::guarantee_tier, coalesce(v_flexmin, 2), null, v_from);
      end if;
    else
      v_res := set_occurrence_day_tier(o.id, 'flex', coalesce(p_confirm_cancel, false));
      if coalesce(v_res->>'ok', 'true') = 'false' then
        return v_res;   -- the 21 (h) confirmation, unchanged; nothing logged yet
      end if;
    end if;
  elsif p_action = 'hide' then
    if p_scope = 'series' and o.series_id is not null then
      for r in select w.id from class_occurrences w
                where w.series_id = o.series_id and w.status = 'scheduled'
                  and w.starts_at >= o.starts_at
                  and not coalesce(w.hidden_from_members, false)
                  and extract(isodow from w.starts_at at time zone v_tz)::int = v_dow
                  and extract(hour from w.starts_at at time zone v_tz)::int = v_hr loop
        perform set_occurrence_visibility(r.id, false);
        n := n + 1;
      end loop;
      v_res := jsonb_build_object('ok', true, 'hidden', n);
    else
      v_res := set_occurrence_visibility(o.id, false);
    end if;
  else
    -- Send a push: nothing changes here. The composer opens prefilled and sends
    -- only when the owner presses Send.
    v_res := jsonb_build_object('ok', true, 'prefill', jsonb_build_object(
               'occurrence_id', o.id, 'class_name', v_name, 'starts_at', o.starts_at,
               'free_seats', greatest(o.capacity - o.booked_count, 0)));
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(), 'demand.action', 'class_occurrences', o.id,
          jsonb_build_object('action', p_action, 'scope', p_scope,
                             'applies_from', case when p_action in ('make_core', 'switch_flex') and p_scope = 'series' then v_from end,
                             'rule', v_rec.rule, 'week', v_week,
                             'slot', jsonb_build_object('dow', v_dow, 'hr', v_hr, 'type_key', v_key, 'type_name', v_name),
                             'evidence', v_evidence, 'result', v_res));
  return jsonb_build_object('ok', true, 'action', p_action, 'result', v_res);
end $$;

-- -----------------------------------------------------------------------------
-- 4. Grants, by OID. create or replace keeps the two re-issued ACLs; the new
--    helper is closed to every client role.
-- -----------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = 'demand_weekday_tier_run' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'expected 1 new function, matched %', n; end if;
end $$;

-- -----------------------------------------------------------------------------
-- 5. Asserts
-- -----------------------------------------------------------------------------
do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('demand_weekday_tier_run', 'demand_rollup_run', 'demand_rollup_sweep_all', 'demand_coach_core_count_run')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('demand_layer', 'demand_act')
     and (has_function_privilege('anon', p.oid, 'execute') or not has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'grant changed on: %', v_bad; end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
