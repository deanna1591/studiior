-- =============================================================================
-- 440: Decision 149, three fixes found by the first real weekly review.
-- re-issues: owner_words_run(text,jsonb), owner_chart_facts_run(uuid,timestamptz), owner_review_start_run(uuid,text,uuid,timestamptz)
-- =============================================================================
-- 1. The number check cut true sentences that only said "in the last two weeks"
--    or "for four weeks", the app's own words. Those spans no longer count.
-- 2. The note under the hour map looked one week too early and said 0 and 0.
-- 3. The review's totals use the money chart's coach pay, as the projection does.

CREATE OR REPLACE FUNCTION public.owner_words_run(p_text text, p_nums jsonb)
 RETURNS TABLE(words text, bad boolean, removed text[])
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
declare s text; bare text; k text; v_out text := ''; v_bad boolean := false; v_rm text[] := '{}'; v_drop boolean; v_vals text[];
        v_t text := regexp_replace(btrim(coalesce(p_text, '')), '\s*[—–]\s*', ', ', 'g');
begin
  v_t := regexp_replace(regexp_replace(v_t, '(\[[a-z0-9_]+\])\s*%', '\1', 'g'), '[₱$]\s*(\[[a-z0-9_]+\])', '\1', 'g');
  select array_agg(distinct n) into v_vals from jsonb_each_text(coalesce(p_nums, '{}')) e cross join lateral unnest(narrative_numbers(e.value)) n;
  for s in select x from regexp_split_to_table(v_t, '(?<=[.!?])\s+') x loop
    v_drop := false; bare := s;
    for k in select m[1] from regexp_matches(s, '\[([^\]]*)\]', 'g') m loop
      if p_nums ? k then s := replace(s, '[' || k || ']', p_nums ->> k); bare := replace(bare, '[' || k || ']', ' ');
      else v_drop := true; v_bad := true; end if;
    end loop;
    -- The app's own spans of time are no figure about the studio.
    bare := regexp_replace(bare, '\m(in the last|within|for) (two|four) weeks\M', '\1', 'gi');
    if bare ~ '[0-9]' then
      v_drop := true;
      v_bad := v_bad or narrative_offending_number(bare, coalesce(v_vals, '{}')) is not null;
    elsif bare ~* '[₱$%]|\m(percent|per cent|hundreds?|thousands?|millions?|dozens?|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)\M' then
      v_drop := true; v_bad := true;
    elsif bare ~* '\m(two|three|four|five|six|seven|eight|nine|ten)\M' then v_drop := true;
    end if;
    if v_drop then v_rm := v_rm || left(s, 300); else v_out := v_out || case when v_out = '' then '' else ' ' end || s; end if;
  end loop;
  return query select nullif(btrim(v_out), ''), v_bad, v_rm;
end $function$

;

CREATE OR REPLACE FUNCTION public.owner_chart_facts_run(p_studio_id uuid, p_now timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_cur text; v_at timestamptz; o jsonb; c jsonb; j jsonb := '{}'; w jsonb; q record; f jsonb; v_fmt text; b jsonb;
begin
  select s.timezone, s.currency, coalesce(st.time_format, '24h') into v_tz, v_cur, v_fmt
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  -- As it stood on Sunday night, so the note is true all week.
  v_at := (date_trunc('week', p_now at time zone v_tz) at time zone v_tz) - interval '1 second';
  o := owner_overview_run(p_studio_id, v_at, false); c := class_overview_run(p_studio_id, p_now, false);  -- whole weeks only, the same ones the map on the screen uses
  if o ->> 'state' <> 'ok' then return '{}'; end if;
  select jsonb_agg(z.v order by z.v ->> 'week') into w from jsonb_array_elements(o -> 'weeks') z(v)
   where not (z.v ->> 'launch')::boolean and not (z.v ->> 'holiday')::boolean;
  if coalesce(jsonb_array_length(w), 0) >= 2 then
    select (w -> -1 ->> 'income_cents')::bigint as i, (w -> -1 ->> 'pay_cents')::bigint as p, (w -> -2 ->> 'income_cents')::bigint as i0, (w -> -2 ->> 'pay_cents')::bigint as p0 into q;
    j := j || jsonb_build_object('money', jsonb_build_object(
      'money_income', fmt_money(q.i::int, v_cur), 'money_pay', fmt_money(q.p::int, v_cur), 'money_result', (case when q.i >= q.p then 'a profit of ' else 'a loss of ' end) || fmt_money(abs(q.i - q.p)::int, v_cur),
      'money_week_before', (case when q.i0 >= q.p0 then 'a profit of ' else 'a loss of ' end) || fmt_money(abs(q.i0 - q.p0)::int, v_cur)));
    j := j || jsonb_build_object('members', jsonb_build_object(
      'members_active', w -> -1 ->> 'active', 'members_new', w -> -1 ->> 'new', 'members_lapsed', w -> -1 ->> 'lapsed',
      'members_active_before', w -> -2 ->> 'active', 'members_new_before', w -> -2 ->> 'new'));
  end if;
  f := o -> 'funnel';
  if (f ->> 'signed')::int >= 20 then
    j := j || jsonb_build_object('funnel', jsonb_build_object('funnel_signed', f ->> 'signed', 'funnel_booked', f ->> 'booked', 'funnel_came', f ->> 'came', 'funnel_bought', f ->> 'bought', 'funnel_again', f ->> 'again')
      || case when (f ->> 'came')::int >= 20 then jsonb_build_object('funnel_bought_rate', round(100.0 * (f ->> 'bought')::int / (f ->> 'came')::int) || '%') else '{}' end);
  end if;
  select z.v into b from jsonb_array_elements(o -> 'plans') z(v) where z.v ->> 'month' = o -> 'months' -> -1 ->> 'month' and z.v ->> 'key' <> 'reservation' order by (z.v ->> 'cents')::bigint desc, z.v ->> 'key' limit 1;
  if b is not null then
    j := j || jsonb_build_object('plans', jsonb_build_object('plans_month', to_char((b ->> 'month')::date, 'FMMonth'), 'plans_total', fmt_money((o -> 'months' -> -1 ->> 'total_cents')::int, v_cur),
      'plans_top', b ->> 'name', 'plans_top_money', fmt_money((b ->> 'cents')::int, v_cur), 'plans_top_count', b ->> 'n'));
  end if;
  if c ->> 'state' = 'ok' then
    if jsonb_array_length(coalesce(c -> 'best', '[]')) > 0 and jsonb_array_length(coalesce(c -> 'worst', '[]')) > 0 then
      j := j || jsonb_build_object('slots', jsonb_build_object(
        'slots_best', class_plan_label_run((c #>> '{best,0,dow}')::int, (c #>> '{best,0,hr}')::int, c #>> '{best,0,type_name}', v_fmt), 'slots_best_net', fmt_money(abs((c #>> '{best,0,net_cents}')::numeric)::int, v_cur) || case when (c #>> '{best,0,net_cents}')::numeric < 0 then ' lost' else ' made' end,
        'slots_worst', class_plan_label_run((c #>> '{worst,0,dow}')::int, (c #>> '{worst,0,hr}')::int, c #>> '{worst,0,type_name}', v_fmt), 'slots_worst_net', fmt_money(abs((c #>> '{worst,0,net_cents}')::numeric)::int, v_cur) || case when (c #>> '{worst,0,net_cents}')::numeric < 0 then ' lost' else ' made' end));
      j := j || jsonb_build_object('hours', (select jsonb_build_object('hours_earning', count(*) filter (where h.v ->> 'label' = 'earning')::text, 'hours_losing', count(*) filter (where h.v ->> 'label' = 'losing')::text, 'hours_total', count(*)::text)
        from jsonb_array_elements(c -> 'hours') h(v)));
    end if;
    select jsonb_agg(z.v order by z.v ->> 'week') into w from jsonb_array_elements(c -> 'weeks') z(v)
     where not (z.v ->> 'launch')::boolean and not (z.v ->> 'holiday')::boolean and (z.v ->> 'week')::date < (v_at at time zone v_tz)::date;
    if coalesce(jsonb_array_length(w), 0) >= 2 then
      j := j || jsonb_build_object('bookings', jsonb_build_object('bookings_last', w -> -1 ->> 'booked', 'bookings_before', w -> -2 ->> 'booked'),
                                   'ran', jsonb_build_object('ran_last', w -> -1 ->> 'ran', 'ran_planned', w -> -1 ->> 'sched', 'ran_cancelled', w -> -1 ->> 'cancelled', 'ran_before', w -> -2 ->> 'ran'));
    end if;
  end if;
  return j;
end $function$

;

CREATE OR REPLACE FUNCTION public.owner_review_start_run(p_studio_id uuid, p_source text, p_by uuid DEFAULT NULL::uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r owner_reviews%rowtype; v_c jsonb; v_today date; v_mon date; v_tz text; v_cur text; v_tot record; v_weeks date[]; e record;
begin
  perform pg_advisory_xact_lock(hashtextextended('owner_review:' || p_studio_id::text, 0));
  select timezone, currency into v_tz, v_cur from studios where id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_today := (p_now at time zone v_tz)::date; v_mon := date_trunc('week', v_today)::date;
  perform owner_actions_settle_run(p_studio_id, p_now);

  insert into owner_reviews (studio_id, week, source, asked_by, asked_on) values (p_studio_id, v_mon, p_source, p_by, v_today)
  on conflict do nothing returning * into r;
  if r.id is null then return jsonb_build_object('ok', false, 'reason', 'already_run'); end if;

  v_c := owner_choices_run(p_studio_id, p_now);
  -- The same four weeks and the same coach pay as the money chart and the
  -- projection beside the list: bonuses, creator and hidden classes included.
  v_weeks := coalesce(owner_weeks_run(p_studio_id, v_mon, -1, 4), '{}');
  select coalesce(sum((z.v ->> 'income_cents')::bigint), 0) as income, coalesce(sum((z.v ->> 'pay_cents')::bigint), 0) as pay, count(*)::int as weeks into v_tot
    from jsonb_array_elements(coalesce(owner_overview_run(p_studio_id, p_now, false) -> 'weeks', '[]')) z(v) where (z.v ->> 'week')::date = any (v_weeks);
  if v_tot.weeks > 0 then
    v_c := jsonb_set(v_c, '{nums}', (v_c -> 'nums') || jsonb_build_object(
      'income_4w', fmt_money(v_tot.income::int, v_cur), 'pay_4w', fmt_money(v_tot.pay::int, v_cur), 'net_4w', fmt_money(abs(v_tot.income - v_tot.pay)::int, v_cur),
      'net_month', fmt_money(abs(round((v_tot.income - v_tot.pay) * 52 / 12.0 / v_tot.weeks))::int, v_cur), 'weeks_counted', v_tot.weeks::text));
  end if;
  update owner_reviews set facts = v_c || jsonb_build_object('net_cents', v_tot.income - v_tot.pay, 'net_weeks', v_tot.weeks,
      'past', coalesce((select jsonb_agg(jsonb_build_object('title', a.title, 'kind', a.kind,
                 'predicted', coalesce(owner_gain_text(a.gain_low_cents, a.gain_high_cents, v_cur), 'no figure'),
                 'what_happened', case when a.result is null then 'still being measured'
                   when not (a.result ->> 'enough')::boolean then 'too few to tell'
                   when (a.result ->> 'change_cents')::bigint > 0 then 'went up by ' || fmt_money((a.result ->> 'change_cents')::int, v_cur) || ' a month'
                   else 'did not go up' end) order by a.closed_at desc, a.id)
               from (select * from owner_actions where studio_id = p_studio_id and status = 'done' order by closed_at desc, id limit 10) a), '[]'))
   where id = r.id returning * into r;

  -- Carried-over actions keep their words and take this week's figures. A
  -- timetable move that is no longer on offer leaves the list.
  for e in select a.id, a.kind, a.gain_high_cents, (select q.v from jsonb_array_elements(v_c -> 'choices') q(v) where q.v ->> 'key' = a.key) as v
             from owner_actions a where a.studio_id = p_studio_id and a.status = 'open' loop
    if e.v is null and e.kind = 'timetable' then update owner_actions set status = 'expired', closed_at = p_now where id = e.id;
    elsif e.v ->> 'high' is not null and e.gain_high_cents is not null then
      update owner_actions set gain_low_cents = (e.v ->> 'low')::int, gain_high_cents = (e.v ->> 'high')::int, confidence = e.v ->> 'confidence',
             basis = (e.v ->> 'behind') || ' ' || (e.v ->> 'unit') where id = e.id;
    end if;
  end loop;
  -- The list stands at once, in the app's own words; the AI improves it.
  perform owner_fill_run(r, 5);
  update owner_reviews set summary = (select class_plan_facts_run(p_studio_id, v_today) ->> 'text') where id = r.id;
  if not exists (select 1 from owner_actions where review_id = r.id and status = 'open') then
    update owner_reviews set status = 'written', error = 'list_full', finished_at = now() where id = r.id;
  else perform owner_review_send_run(r.id); end if;

  -- The notes under the charts, once a week.
  if not exists (select 1 from owner_chart_notes where studio_id = p_studio_id and week = v_mon) then
    begin perform owner_notes_send_run(r.id, p_now); exception when others then raise warning 'chart notes for % failed: %', p_studio_id, sqlerrm; end;
  end if;
  return (select jsonb_build_object('ok', true, 'id', o.id, 'status', o.status, 'error', o.error) from owner_reviews o where o.id = r.id);
end $function$

;

do $$ declare f text; begin
  foreach f in array array['owner_words_run(text,jsonb)', 'owner_chart_facts_run(uuid,timestamptz)', 'owner_review_start_run(uuid,text,uuid,timestamptz)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception '% is open to a client role', f; end if;
  end loop;
end $$;
