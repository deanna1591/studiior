-- creates: demand_slot_classes(uuid), demand_flex_class_run(uuid,int), demand_act(uuid,text,text,date,boolean,uuid[],boolean)
-- re-issues: demand_layer(uuid)
--
-- Decision 137 (b), Step 48: an action shows the classes it will change.
--  - demand_slot_classes (owners and managers): every future, scheduled,
--    undecided class of the slot's series (or the one-off) with date, coach,
--    bookings, tier, hidden, own slot or not, the 21 (h) flag; the series'
--    weekdays, whether it runs on one weekday, the date a series tick would
--    start from; and what each action has already been applied to this week.
--  - demand_act gains p_occurrence_ids and p_set_series (drop and recreate; the
--    grants are re-applied below). With ids: the 137 (a) repeat rule widened
--    (refused unless a ticked class is new), each ticked class checked
--    (this series, future, scheduled, undecided, not already at the target),
--    the coach budget week by week, the 21 (h) confirmation for late classes,
--    then per class (core: the tier; flex: demand_flex_class_run and the
--    booked-member notice; hide: set_occurrence_visibility). The series row
--    only when p_set_series on a one-weekday series, from the day after its
--    last class on the timetable. Without ids: the 137 (a) path, byte for byte.
--  - demand_layer (re-issued from 20260834130000): the done lines and outcomes
--    carry the count and first and last dates applied.
-- Hosted matched 20260834130000 for both functions (md5 of prosrc) when written.

-- -----------------------------------------------------------------------------
-- 1. The class list for the sheet
-- -----------------------------------------------------------------------------
create or replace function demand_slot_classes(p_occurrence_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o class_occurrences%rowtype; st studio_settings%rowtype; v_tz text; v_dow int; v_hr int; v_key text;
        v_name text; v_week date; v_days jsonb; v_one boolean; v_classes jsonb; v_applied jsonb; v_legacy jsonb;
        v_series_from date; v_series_tier text; v_flex_min int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers see demand' using errcode = 'PT403';
  end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  select timezone into v_tz from studios where id = o.studio_id;
  v_flex_min := coalesce(st.flex_min_bookings, 2);
  v_dow := extract(isodow from o.starts_at at time zone v_tz)::int;
  v_hr  := extract(hour from o.starts_at at time zone v_tz)::int;
  select coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))), coalesce(ct.name, o.name)
    into v_key, v_name from class_types ct right join (select 1) one on ct.id = o.class_type_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;

  -- The classes an action could change: this one-off, or every future,
  -- scheduled, undecided class of the series (creator sessions never).
  select coalesce(jsonb_agg(jsonb_build_object(
           'occurrence_id', w.id, 'starts_at', w.starts_at,
           'date', (w.starts_at at time zone v_tz)::date,
           'dow', extract(isodow from w.starts_at at time zone v_tz)::int,
           'hr', extract(hour from w.starts_at at time zone v_tz)::int,
           'own', extract(isodow from w.starts_at at time zone v_tz)::int = v_dow
                  and extract(hour from w.starts_at at time zone v_tz)::int = v_hr,
           'coach', i.display_name, 'instructor_id', w.instructor_id,
           'booked', w.booked_count, 'paid', coalesce(occurrence_paid_count_run(w.id), 0), 'capacity', w.capacity,
           'tier', g.tier::text, 'hidden', coalesce(w.hidden_from_members, false),
           -- 21 (h) for Switch to flex: past the flex cut-off and under the minimum
           'late_flex', g.tier <> 'flex'
                        and now() >= case when st.flex_deadline_mode = 'hours_before'
                                            then w.starts_at - make_interval(hours => coalesce(st.flex_deadline_hours, 0))
                                          else ((((w.starts_at at time zone v_tz)::date - 1) + coalesce(st.flex_deadline_time, '20:00'::time))
                                                at time zone v_tz) end
                        and coalesce(occurrence_paid_count_run(w.id), 0) < v_flex_min)
         order by w.starts_at), '[]')
    into v_classes
    from class_occurrences w
    left join instructors i on i.id = w.instructor_id
    cross join lateral occurrence_guarantee_run(w.id) g
   where w.studio_id = o.studio_id and w.status = 'scheduled' and w.starts_at > now()
     and w.committed_at is null and w.creator_campaign_id is null
     and (w.id = o.id or (o.series_id is not null and w.series_id = o.series_id));

  if o.series_id is not null then
    select coalesce(jsonb_agg(distinct extract(isodow from w.starts_at at time zone v_tz)::int), '[]')
      into v_days from class_occurrences w
     where w.series_id = o.series_id and w.status = 'scheduled' and w.starts_at > now();
    select not (coalesce(rrule_part(cs.rrule, 'BYDAY'), '') like '%,%'), coalesce(cs.guarantee_tier::text, case when cs.flex then 'flex' else 'core' end)
      into v_one, v_series_tier from class_series cs where cs.id = o.series_id;
    v_one := coalesce(v_one, false) and not exists (
      select 1 from class_occurrences w
       where w.series_id = o.series_id and w.status = 'scheduled' and w.starts_at > now()
         and (extract(isodow from w.starts_at at time zone v_tz)::int <> v_dow
              or extract(hour from w.starts_at at time zone v_tz)::int <> v_hr));
    select max((w.starts_at at time zone v_tz)::date) + 1 into v_series_from
      from class_occurrences w where w.series_id = o.series_id and w.status = 'scheduled';
    v_series_from := greatest(coalesce(v_series_from, (now() at time zone v_tz)::date), (now() at time zone v_tz)::date);
  end if;

  -- What each action has already been applied to this week (137 (a) and (b)).
  select coalesce(jsonb_object_agg(x.act, x.ids), '{}') into v_applied
    from (select a.after->>'action' as act, jsonb_agg(distinct c->>'id') as ids
            from audit_logs a, jsonb_array_elements(a.after->'classes') c
           where a.studio_id = o.studio_id and a.action = 'demand.action' and a.after->>'week' = v_week::text
             and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
             and a.after->'slot'->>'type_key' = v_key
           group by 1) x;
  select coalesce(jsonb_agg(distinct a.after->>'action'), '[]') into v_legacy
    from audit_logs a
   where a.studio_id = o.studio_id and a.action = 'demand.action' and a.after->>'week' = v_week::text
     and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
     and a.after->'slot'->>'type_key' = v_key and a.after->'classes' is null;

  return jsonb_build_object(
    'occurrence_id', o.id, 'timezone', v_tz, 'week', v_week, 'flex_min', v_flex_min,
    'slot', jsonb_build_object('dow', v_dow, 'hr', v_hr, 'type_key', v_key, 'type_name', v_name),
    'series_id', o.series_id, 'series_days', coalesce(v_days, '[]'), 'one_weekday', coalesce(v_one, false),
    'series_tier', v_series_tier, 'series_from', v_series_from,
    'classes', v_classes, 'applied', v_applied, 'done_whole_slot', v_legacy);
end $$;

-- -----------------------------------------------------------------------------
-- 2. One class to flex (internal; demand_act is its only caller)
-- -----------------------------------------------------------------------------
create or replace function demand_flex_class_run(p_occurrence_id uuid, p_min int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o class_occurrences%rowtype; st studio_settings%rowtype; v_tz text; v_fmt text; v_min int;
        v_cut timestamptz; r record; n int := 0;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  select timezone into v_tz from studios where id = o.studio_id;
  v_fmt := coalesce(st.time_format, '24h');
  v_min := coalesce(p_min, st.flex_min_bookings, 2);

  -- A tier, not a day override: the class is flex from now on, as the series
  -- path makes it (guarantee_tier flex, the studio's flex minimum).
  update class_occurrences
     set guarantee_tier = 'flex', flex = true, minimum_bookings = v_min, updated_at = now()
   where id = p_occurrence_id;

  -- Decision 21 (e), as set_occurrence_day_tier_run: clear stale reached-minimum
  -- marks and re-latch only if paid seats already meet the minimum.
  update class_occurrences set flex_reached_minimum_at = null, core_reached_minimum_at = null
   where id = p_occurrence_id;
  if (select count(*) from bookings b
       where b.occurrence_id = p_occurrence_id
         and b.status in ('booked','attended','no_show','pending_payment')
         and not coalesce(b.is_join, false)
         and not (coalesce(b.payment_source = 'drop_in', false)
                  and not exists (select 1 from payments pmt
                                   where pmt.booking_id = b.id
                                     and pmt.status in ('succeeded','partially_refunded')))) >= v_min then
    update class_occurrences set flex_reached_minimum_at = now() where id = p_occurrence_id;
  end if;

  -- 137 (b) 7: the members already booked get the day_tier_flex notice, the same
  -- payload and dedupe key as a single-class switch, so once per member per class.
  select cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id);
  for r in select b.member_id from bookings b
             where b.occurrence_id = p_occurrence_id and b.status in ('booked','pending_payment') loop
    perform queue_notification(o.studio_id, r.member_id, 'day_tier_flex',
      jsonb_build_object('class_name', coalesce(o.name, (select name from class_types where id = o.class_type_id)),
        'when', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth') || ' at ' || fmt_clock(o.starts_at, v_tz, v_fmt),
        'min', v_min::text,
        'cutoff', case when v_cut is not null then fmt_clock(v_cut, v_tz, v_fmt) || ' on ' || to_char(v_cut at time zone v_tz, 'FMDay FMDD FMMonth') else 'the cut-off' end,
        'manage_link', member_portal_url(o.studio_id, '/class/' || o.id),
        'book_url', member_portal_url(o.studio_id, '/book')),
      'day_flex:' || p_occurrence_id::text || ':' || r.member_id::text);
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'occurrence_id', p_occurrence_id, 'tier', 'flex', 'notified', n);
end $$;

-- -----------------------------------------------------------------------------
-- 3. demand_act, with the ticked classes. A new signature: the old one goes.
-- -----------------------------------------------------------------------------
drop function if exists demand_act(uuid, text, text, date, boolean);

create or replace function demand_act(p_occurrence_id uuid, p_action text, p_scope text default 'series',
                                      p_applies_from date default null, p_confirm_cancel boolean default false,
                                      p_occurrence_ids uuid[] default null, p_set_series boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o class_occurrences%rowtype; v_tz text; v_dow int; v_hr int; v_key text; v_name text;
        v_week date; v_local date; v_from date; v_rec demand_recommendations%rowtype; v_evidence jsonb;
        v_res jsonb; v_budget int; v_used int; v_tier text; v_coach text; v_flexmin int; r record; n int := 0;
        v_multi boolean := false;
        v_applied uuid[]; v_new uuid[]; v_late jsonb; v_classes jsonb; v_bad text; v_flex_min int;
        v_series_from date; v_series_res jsonb;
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

  -- ===========================================================================
  -- 137 (b): the ticked classes, one by one. Never the series row, unless the
  -- one-weekday tick asks for it. The call without p_occurrence_ids below is
  -- the 137 (a) path, unchanged.
  -- ===========================================================================
  if p_occurrence_ids is not null and p_action in ('make_core', 'switch_flex', 'hide') then
    if coalesce(array_length(p_occurrence_ids, 1), 0) = 0 then
      raise exception 'Tick at least one class.' using errcode = 'PT422';
    end if;
    -- A slot acted on this week the 137 (a) way (no class list) is done.
    if exists (select 1 from audit_logs a
                where a.studio_id = o.studio_id and a.action = 'demand.action'
                  and a.after->>'action' = p_action and a.after->>'week' = v_week::text
                  and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
                  and a.after->'slot'->>'type_key' = v_key and a.after->'classes' is null) then
      raise exception 'Already done.' using errcode = 'PT409';
    end if;
    -- Repeat rule: refused unless the tick set holds a class this action has
    -- not been applied to this week; then only those change.
    select coalesce(array_agg(distinct (c->>'id')::uuid), '{}') into v_applied
      from audit_logs a, jsonb_array_elements(a.after->'classes') c
     where a.studio_id = o.studio_id and a.action = 'demand.action'
       and a.after->>'action' = p_action and a.after->>'week' = v_week::text
       and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
       and a.after->'slot'->>'type_key' = v_key;
    select coalesce(array_agg(distinct x), '{}') into v_new
      from unnest(p_occurrence_ids) x where x is not null and not (x = any(v_applied));
    if coalesce(array_length(v_new, 1), 0) = 0 then
      raise exception 'Already done.' using errcode = 'PT409';
    end if;

    -- Every ticked class is a future, scheduled, undecided class of this slot's
    -- series (or this one-off), not a creator session.
    if exists (select 1 from unnest(v_new) x
                where not exists (select 1 from class_occurrences w
                                   where w.id = x and w.studio_id = o.studio_id
                                     and w.status = 'scheduled' and w.starts_at > now()
                                     and w.committed_at is null and w.creator_campaign_id is null
                                     and (w.id = o.id or (o.series_id is not null and w.series_id = o.series_id)))) then
      raise exception 'A ticked class can no longer be changed. Reopen the sheet.' using errcode = 'PT422';
    end if;

    -- Already there: greyed in the sheet, refused here.
    select string_agg(to_char(w.starts_at at time zone v_tz, 'Dy FMDD Mon'), ', ' order by w.starts_at) into v_bad
      from class_occurrences w cross join lateral occurrence_guarantee_run(w.id) g
     where w.id = any(v_new)
       and case p_action when 'make_core' then g.tier in ('core', 'always')
                         when 'switch_flex' then g.tier = 'flex'
                         else coalesce(w.hidden_from_members, false) end;
    if v_bad is not null then
      raise exception '% is already %.', v_bad,
        case p_action when 'make_core' then 'core' when 'switch_flex' then 'flex' else 'hidden' end
        using errcode = 'PT409';
    end if;

    if p_set_series and (p_action = 'hide' or o.series_id is null or v_multi) then
      raise exception 'Only a one-weekday series can be set from here. Change it in Series.' using errcode = 'PT422';
    end if;

    if p_action = 'make_core' then
      -- 137 (b) 8: the budget, week by week; the whole press refused on the first week over.
      select format('%s would hold %s core classes in the week of %s, budget %s. Raise the budget on their profile first.',
                    coalesce(i.display_name, 'This coach'), x.used + x.adding, to_char(x.wk, 'FMDD Mon'),
                    coalesce(i.core_classes_per_week, 1))
        into v_bad
        from (select w.instructor_id, date_trunc('week', (w.starts_at at time zone v_tz)::date)::date as wk,
                     count(*)::int as adding
                from class_occurrences w where w.id = any(v_new) and w.instructor_id is not null
               group by 1, 2) y
        cross join lateral (select y.wk, y.adding, demand_coach_core_count_run(y.instructor_id, y.wk) as used) x
        join instructors i on i.id = y.instructor_id
       where x.used + x.adding > coalesce(i.core_classes_per_week, 1)
       order by x.wk limit 1;
      if v_bad is not null then raise exception '%', v_bad using errcode = 'PT409'; end if;

      update class_occurrences w
         set guarantee_tier = 'core', flex = false, updated_at = now()
       where w.id = any(v_new);
    elsif p_action = 'switch_flex' then
      select coalesce(flex_min_bookings, 2) into v_flex_min from studio_settings where studio_id = o.studio_id;
      v_flex_min := coalesce(v_flex_min, 2);
      -- 137 (b) 3: the 21 (h) classes, past their flex cut-off and under the minimum.
      select jsonb_agg(jsonb_build_object('occurrence_id', w.id, 'starts_at', w.starts_at,
                         'booked', coalesce(occurrence_paid_count_run(w.id), 0), 'min', v_flex_min) order by w.starts_at)
        into v_late
        from class_occurrences w
        join studio_settings s on s.studio_id = w.studio_id
       where w.id = any(v_new)
         and now() >= case when s.flex_deadline_mode = 'hours_before'
                             then w.starts_at - make_interval(hours => coalesce(s.flex_deadline_hours, 0))
                           else ((((w.starts_at at time zone v_tz)::date - 1) + coalesce(s.flex_deadline_time, '20:00'::time))
                                 at time zone v_tz) end
         and coalesce(occurrence_paid_count_run(w.id), 0) < v_flex_min;
      if v_late is not null and not coalesce(p_confirm_cancel, false) then
        return jsonb_build_object('ok', false, 'reason', 'confirm_cancel', 'classes', v_late,
                                  'booked', (v_late->0->>'booked')::int, 'min', v_flex_min,
                                  'occurrence_id', v_late->0->>'occurrence_id');
      end if;
      for r in select w.id from class_occurrences w where w.id = any(v_new) order by w.starts_at loop
        if v_late is not null and exists (select 1 from jsonb_array_elements(v_late) l
                                           where (l->>'occurrence_id')::uuid = r.id) then
          perform set_occurrence_day_tier(r.id, 'flex', true);   -- the 21 (h) path, confirmed
        else
          perform demand_flex_class_run(r.id, v_flex_min);
        end if;
      end loop;
    else
      for r in select w.id from class_occurrences w where w.id = any(v_new) order by w.starts_at loop
        perform set_occurrence_visibility(r.id, false);
      end loop;
    end if;

    -- 137 (b) 6: the one-weekday tick. set_series_guarantee from the day after
    -- the series' last class on the timetable, so it pins every class already
    -- there as the ticks left it and only classes added later follow.
    if p_set_series then
      select max((w.starts_at at time zone v_tz)::date) + 1 into v_series_from
        from class_occurrences w where w.series_id = o.series_id and w.status = 'scheduled';
      v_series_from := greatest(coalesce(v_series_from, (now() at time zone v_tz)::date), (now() at time zone v_tz)::date);
      if p_action = 'make_core' then
        v_series_res := set_series_guarantee(o.series_id, 'core'::guarantee_tier, null, null, v_series_from);
      else
        v_series_res := set_series_guarantee(o.series_id, 'flex'::guarantee_tier, v_flex_min, null, v_series_from);
      end if;
    end if;

    select jsonb_agg(jsonb_build_object('id', w.id, 'date', (w.starts_at at time zone v_tz)::date) order by w.starts_at)
      into v_classes from class_occurrences w where w.id = any(v_new);
    v_res := jsonb_build_object('ok', true, 'count', jsonb_array_length(v_classes), 'classes', v_classes,
                                'set_series', coalesce(p_set_series, false), 'series_from', v_series_from,
                                'series', v_series_res);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'demand.action', 'class_occurrences', o.id,
            jsonb_build_object('action', p_action, 'scope', 'classes',
                               'rule', v_rec.rule, 'week', v_week,
                               'slot', jsonb_build_object('dow', v_dow, 'hr', v_hr, 'type_key', v_key, 'type_name', v_name),
                               'evidence', v_evidence, 'classes', v_classes,
                               'count', jsonb_array_length(v_classes),
                               'set_series', coalesce(p_set_series, false), 'series_from', v_series_from,
                               'result', v_res));
    return jsonb_build_object('ok', true, 'action', p_action, 'result', v_res);
  end if;

  if exists (select 1 from audit_logs a
              where a.studio_id = o.studio_id and a.action = 'demand.action'
                and a.after->>'action' = p_action and a.after->>'week' = v_week::text
                and (a.after->'slot'->>'dow')::int = v_dow and (a.after->'slot'->>'hr')::int = v_hr
                and a.after->'slot'->>'type_key' = v_key) then
    raise exception 'Already done.' using errcode = 'PT409';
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
-- 4. demand_layer, re-issued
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
           -- 137 (b) 9: the classes applied this week for this slot and action
           || coalesce((select jsonb_build_object('count', count(distinct c->>'id'),
                                         'first', min((c->>'date')::date), 'last', max((c->>'date')::date))
                 from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                where a2.studio_id = p_studio_id and a2.action = 'demand.action' and a2.created_at >= v_week_ts
                  and a2.after->'slot' = x.after->'slot' and a2.after->>'action' = x.after->>'action'
               having count(*) > 0), '{}'::jsonb)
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
               -- 137 (b) 9: the classes applied in that week for this slot and action
               'count', (select nullif(count(distinct c->>'id'), 0) from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                          where a2.studio_id = p_studio_id and a2.action = 'demand.action'
                            and date_trunc('week', (a2.created_at at time zone v_tz)::date) = date_trunc('week', (a.created_at at time zone v_tz)::date)
                            and a2.after->'slot' = a.after->'slot' and a2.after->>'action' = a.after->>'action'),
               'first', (select min((c->>'date')::date) from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                          where a2.studio_id = p_studio_id and a2.action = 'demand.action'
                            and date_trunc('week', (a2.created_at at time zone v_tz)::date) = date_trunc('week', (a.created_at at time zone v_tz)::date)
                            and a2.after->'slot' = a.after->'slot' and a2.after->>'action' = a.after->>'action'),
               'last', (select max((c->>'date')::date) from audit_logs a2, jsonb_array_elements(a2.after->'classes') c
                          where a2.studio_id = p_studio_id and a2.action = 'demand.action'
                            and date_trunc('week', (a2.created_at at time zone v_tz)::date) = date_trunc('week', (a.created_at at time zone v_tz)::date)
                            and a2.after->'slot' = a.after->'slot' and a2.after->>'action' = a.after->>'action'),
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
-- 5. Grants, by OID. The drop and create re-opened demand_act to the hosted
--    default; this closes it again and gives it back to authenticated.
-- -----------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('demand_slot_classes', 'demand_flex_class_run', 'demand_act') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    if r.proname in ('demand_slot_classes', 'demand_act') then
      execute format('grant execute on function %s to authenticated', r.sig);   -- manager-up inside
    end if;
    n := n + 1;
  end loop;
  if n <> 3 then raise exception 'expected 3 functions, matched %', n; end if;
end $$;

-- -----------------------------------------------------------------------------
-- 6. Asserts
-- -----------------------------------------------------------------------------
do $$
declare v_anon int; v_bad text;
begin
  if (select count(*) from pg_proc where proname = 'demand_act' and pronamespace = 'public'::regnamespace) <> 1 then
    raise exception 'demand_act has more than one signature';
  end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('demand_flex_class_run', 'demand_weekday_tier_run', 'demand_rollup_run',
                       'demand_rollup_sweep_all', 'demand_coach_core_count_run')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('demand_slot_classes', 'demand_act', 'demand_layer')
     and (has_function_privilege('anon', p.oid, 'execute') or not has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'grant wrong on: %', v_bad; end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
