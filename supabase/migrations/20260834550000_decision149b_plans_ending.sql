-- =============================================================================
-- 443: Decision 149 (b). Plans ending soon, and the facts a draft may use.
-- creates: plans_ending(uuid), draft_facts(uuid)
-- re-issues: owner_choices_run(uuid,timestamptz), owner_review_prompt(), owner_review_schema(), owner_review_apply_run(uuid,jsonb), retention_group_send(uuid,uuid,text,uuid[],text,text,text,text,boolean,text)
-- =============================================================================
-- The action about plans ending opens its own list. The re-issued functions
-- learn that page, and the hand-picked email learns that group. Nothing else.

alter table campaigns drop constraint campaigns_picked_group_check;
alter table campaigns add constraint campaigns_picked_group_check
  check (picked_group in ('often', 'unconverted', 'drifting', 'at_risk', 'expiring', 'lapsed', 'ending'));

-- The people the action counts (owner_choices_run), one row a plan, earliest first.
create function plans_ending(p_studio_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_today date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'this list is for owners and managers' using errcode = 'PT403';
  end if;
  select (now() at time zone timezone)::date into v_today from studios where id = p_studio_id;
  return jsonb_build_object('today', v_today, 'rows', coalesce((
    select jsonb_agg(jsonb_build_object('id', ms.id, 'member_id', m.id, 'first_name', coalesce(nullif(btrim(m.first_name), ''), 'Member'),
             'plan', p.name, 'ends_on', ms.expires_on, 'left', case when p.type in ('class_pack', 'trial') then ms.credits_remaining end,
             'phone', nullif(btrim(m.phone), ''), 'email', nullif(btrim(m.email), ''),
             -- Nothing to ask of somebody who already has what comes next.
             'next', case when exists (
                              select 1 from memberships n join membership_plans np on np.id = n.plan_id
                               where n.member_id = ms.member_id and n.id <> ms.id and np.type <> 'drop_in'
                                 and n.status in ('active', 'trialing', 'past_due', 'frozen')
                                 and (n.expires_on is null or n.expires_on > ms.expires_on)) then 'has_next'
                          when coalesce(ms.auto_renew, false) then 'renews' end)
             order by ms.expires_on, coalesce(m.first_name, ''), ms.id)
      from memberships ms join membership_plans p on p.id = ms.plan_id
      join owner_people_run(p_studio_id, now()) q on q.member_id = ms.member_id
      join members m on m.id = ms.member_id
     where ms.studio_id = p_studio_id and p.type in ('recurring', 'class_pack', 'trial') and not coalesce(ms.complimentary, false)
       and ms.price_cents > 0 and ms.status not in ('cancelled') and ms.expires_on between v_today and v_today + 30), '[]'::jsonb));
end $$;

-- What a member draft may say to make people hurry, and only when it is true:
-- the places in a class, when every class ahead has the same, and next month,
-- when its timetable is published and members can already book into it.
create function draft_facts(p_studio_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_tz text; v_window int; v_today date; v_next date; v_seats int; v_reformer boolean; v_open boolean;
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'drafts are for the studio team' using errcode = 'PT403';
  end if;
  select s.timezone, st.booking_window_days into v_tz, v_window
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;
  v_next := (date_trunc('month', v_today) + interval '1 month')::date;
  select case when min(o.capacity) = max(o.capacity) then min(o.capacity) end, coalesce(bool_and(ct.name ilike '%reformer%'), false),
         coalesce(bool_or((o.starts_at at time zone v_tz)::date >= v_next and (o.starts_at at time zone v_tz)::date <= v_today + coalesce(v_window, 366)
                          and month_published(p_studio_id, o.starts_at)), false)
    into v_seats, v_reformer, v_open
    from class_occurrences o join class_types ct on ct.id = o.class_type_id
   where o.studio_id = p_studio_id and o.status = 'scheduled' and o.starts_at > now()
     and o.starts_at < ((v_next + interval '1 month') at time zone v_tz)
     and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false) and o.creator_campaign_id is null and not coalesce(o.hidden_from_members, false);
  return jsonb_build_object('places', case when v_seats > 1 then v_seats || case when v_reformer then ' reformers' else ' places' end end,
                            'month', case when v_open then btrim(to_char(v_next, 'Month')) end);
end $$;

create or replace function owner_choices_run(p_studio_id uuid, p_now timestamptz)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare
  v_tz text; v_cur text; v_fmt text; v_today date; v_monday date; v_weeks date[]; v_w numeric[]; m record; x record;
  v_n jsonb := '{}'; c jsonb := '[]'; i int := 0; v_low numeric; v_high numeric; v_avg numeric; v_hold int; v_core boolean;
  v_usual numeric; v_behind int; v_now int; v_buy numeric; v_people int; v_lap int; v_sent int; v_bought int; v_room numeric;
  v_ends int; v_ends_cents numeric; v_uses int; v_lo int; v_hi int; v_conf text; v_a text; v_b text; v_tot record;
begin
  select s.timezone, s.currency, coalesce(st.time_format, '24h'), coalesce(st.core_unmet_pay_cents, 0)
    into v_tz, v_cur, v_fmt, v_hold from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  v_today := (p_now at time zone v_tz)::date;
  v_monday := date_trunc('week', v_today)::date;
  v_weeks := coalesce(owner_weeks_run(p_studio_id, v_monday, -1, 4), '{}');

  select max(z.n_weeks) as weeks, sum(z.sched) as sched, sum(z.ran) as ran, sum(z.seats) as seats, sum(z.free_seats) as free,
         sum(z.income_cents) as income, sum(z.pay_cents) as pay, sum(z.holding_cents) as holding into v_tot
    from class_plan_slots_run(p_studio_id, v_today) z;
  -- Never above what the rooms can hold (point 3): the seats left empty, at the value of a paid seat.
  select sum(greatest(o.capacity - coalesce(o.booked_count, 0), 0)) * 52 / 12.0 / 4
           * nullif(v_tot.income::numeric / nullif(v_tot.seats - v_tot.free, 0), 0) into v_room
    from class_occurrences o where o.studio_id = p_studio_id and o.status <> 'cancelled' and not coalesce(o.is_private, false)
     and date_trunc('week', o.starts_at at time zone v_tz)::date = any (v_weeks);

  if coalesce(v_tot.weeks, 0) > 0 then
    v_n := v_n || jsonb_build_object(
      'income_4w', fmt_money(v_tot.income::int, v_cur), 'pay_4w', fmt_money(v_tot.pay::int, v_cur),
      'net_4w', fmt_money(abs(v_tot.income - v_tot.pay)::int, v_cur),
      'net_month', fmt_money(abs(round((v_tot.income - v_tot.pay) * 52 / 12.0 / v_tot.weeks))::int, v_cur),
      'ran_4w', v_tot.ran::text, 'seats_4w', v_tot.seats::text, 'paid_seats_4w', (v_tot.seats - v_tot.free)::text,
      'weeks_counted', v_tot.weeks::text);
  end if;

  -- Timetable: the Decision 147 moves. They keep the weekly class and core counts.
  for m in select * from class_plan_moves_run(p_studio_id, v_today) loop
    i := i + 1; exit when i > 4;
    select coalesce(bool_or(coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end, ser.guarantee_tier,
             case when ser.flex then 'flex'::guarantee_tier end, 'core'::guarantee_tier) <> 'flex'), false) into v_core
      from jsonb_array_elements(m.pairs) p join class_occurrences o on o.id = (p ->> 'a')::uuid left join class_series ser on ser.id = o.series_id;
    v_w := owner_move_weeks_run(p_studio_id, v_today, m.kind, m.slot_a, m.slot_b, v_core);
    select avg(w), min(w), max(w) into v_avg, v_low, v_high from unnest(v_w) w;
    if coalesce(v_avg, 0) > 0 then v_low := greatest(0, m.gain_cents * v_low / v_avg); v_high := greatest(m.gain_cents, m.gain_cents * v_high / v_avg);
    else v_low := 0; v_high := m.gain_cents; end if;
    v_lo := owner_round_run(v_low); v_hi := greatest(owner_round_run(v_high), v_lo, 5000);
    v_a := class_plan_label_run((m.slot_a ->> 'dow')::int, (m.slot_a ->> 'hr')::int, m.slot_a ->> 'type_name', v_fmt);
    v_b := case m.kind when 'move' then btrim(class_plan_label_run((m.slot_b ->> 'dow')::int, (m.slot_b ->> 'hr')::int, '', v_fmt))
             when 'type' then initcap(m.slot_b ->> 'type_name')
             else class_plan_label_run((m.slot_b ->> 'dow')::int, (m.slot_b ->> 'hr')::int, m.slot_b ->> 'type_name', v_fmt) end;
    v_n := v_n || jsonb_build_object('move' || i || '_class', v_a, 'move' || i || '_to', v_b,
             'move' || i || '_empty_weeks', m.slot_a ->> 'empty_weeks', 'move' || i || '_weeks', m.slot_a ->> 'n_weeks',
             'move' || i || '_gain', owner_gain_text(v_lo, v_hi, v_cur), 'holding_fee', fmt_money(v_hold, v_cur));
    c := c || jsonb_build_object('key', 'plan:' || m.move_key, 'kind', 'timetable', 'low', v_lo, 'high', v_hi,
      'behind', (m.slot_a ->> 'n_weeks')::int + coalesce((m.slot_b ->> 'window_ran')::int, 0), 'unit', 'classes', 'gain', 'move' || i || '_gain',
      'title', case m.kind when 'swap' then format('Make [move%s_class] flex, and [move%s_to] core', i, i)
                 when 'move' then format('Move [move%s_class] to [move%s_to]', i, i) else format('Change [move%s_class] to [move%s_to]', i, i) end,
      'why', format('[move%s_class] had nobody booked in [move%s_empty_weeks] of the last [move%s_weeks] weeks.', i, i, i)
             || case when v_core then ' A core class with nobody booked still costs the [holding_fee] holding fee.' else '' end
             || ' The number of classes and core classes a week stays the same.',
      'steps', jsonb_build_array(jsonb_build_object('page', 'growth', 'text', 'Open Retention and find "Moves worth making this week".'),
                                 jsonb_build_object('page', 'growth', 'text', 'Check the dates on this move, then confirm it.')),
      'effort', '5m', 'do_it', jsonb_build_object('kind', 'page', 'page', 'growth'),
      'metric', jsonb_build_object('kind', 'slots', 'a', m.slot_a - 'booked' - 'free_seats', 'b', m.slot_b - 'booked' - 'free_seats'));
  end loop;

  -- First-timers who have not bought.
  select count(*) filter (where p.first_on <= v_today - 14),
         count(*) filter (where p.first_on <= v_today - 14 and p.first_buy_on between p.first_on and p.first_on + 14)::numeric
           / nullif(count(*) filter (where p.first_on <= v_today - 14), 0),
         count(*) filter (where p.first_on > v_today - 14 and p.first_buy_on is null and not p.has_plan),
         avg(p.first_buy_cents) filter (where p.first_buy_on >= p.first_on), count(*) filter (where p.first_buy_on >= p.first_on)
    into v_behind, v_usual, v_now, v_buy, v_people
    from owner_people_run(p_studio_id, p_now) p where p.first_free;
  select min(r), max(r) into v_low, v_high from (
    select count(*) filter (where p.first_buy_on between p.first_on and p.first_on + 14)::numeric / count(*) as r
      from owner_people_run(p_studio_id, p_now) p
     where p.first_free and p.first_on <= v_today - 14
       and date_trunc('week', p.first_on)::date = any (coalesce(owner_weeks_run(p_studio_id, v_monday - 14, -1, 4), '{}'))
     group by date_trunc('week', p.first_on)) q;
  v_n := v_n || jsonb_build_object('new_free', v_now::text);
  if v_behind >= 20 then
    v_n := v_n || jsonb_build_object('first_people', v_behind::text, 'first_rate', round(v_usual * 100) || '%', 'first_best', round(coalesce(v_high, 0) * 100) || '%');
  end if;
  v_lo := owner_round_run(least(v_now * greatest(0, coalesce(v_low, 0) - v_usual) * v_buy, v_room));
  v_hi := owner_round_run(least(v_now * greatest(0, coalesce(v_high, 0) - v_usual) * v_buy, v_room));
  if v_behind >= 20 and v_hi >= 5000 then
    v_n := v_n || jsonb_build_object('first_gain', owner_gain_text(v_lo, v_hi, v_cur), 'first_buy', fmt_money(v_buy::int, v_cur));
  else v_lo := null; v_hi := null; end if;
  if v_now > 0 then
    c := c || (jsonb_build_object('key', 'convert', 'kind', 'conversion', 'low', v_lo, 'high', v_hi, 'behind', v_behind, 'unit', 'people',
      'title', 'Invite first-timers back to buy',
      'why', '[new_free] people came for a free class in the last two weeks and have not bought yet.'
             || case when v_behind >= 20 then ' Of [first_people] free first-timers so far, [first_rate] bought within two weeks, and [first_best] in the best recent week.' else '' end,
      'steps', jsonb_build_array(jsonb_build_object('page', 'campaigns', 'text', 'Open the draft in Campaigns and read it through.'),
                                 jsonb_build_object('page', 'campaigns', 'text', 'Check who it goes to, send yourself a test, then press Send now.')),
      'effort', '30m', 'do_it', jsonb_build_object('kind', 'email', 'audience', 'free_only'), 'metric', jsonb_build_object('kind', 'first_buys'))
      || case when v_hi is not null then jsonb_build_object('gain', 'first_gain') else '{}' end);
  end if;

  -- Lapsed people who may be emailed, at the rate the studio's own messages win back.
  select count(*) into v_lap from owner_people_run(p_studio_id, p_now) p where p.last_on <= v_today - 28 and not p.has_plan and p.mailable;
  with sent as (
    select cs.member_id, cs.created_at as at from campaign_sends cs where cs.studio_id = p_studio_id
    union all select r.member_id, c2.sent_at from campaign_recipients r join campaigns c2 on c2.id = r.campaign_id
     where c2.studio_id = p_studio_id and c2.sent_at is not null),
  lap as (
    select s.member_id, s.at, date_trunc('week', s.at at time zone v_tz)::date as wk,
           exists (select 1 from owner_buys_run(p_studio_id, p_now) b where b.member_id = s.member_id and b.at between s.at and s.at + interval '14 days') as bought
      from sent s join owner_people_run(p_studio_id, p_now) p using (member_id)
     where s.at <= p_now - interval '7 days' and p.first_on < (s.at at time zone v_tz)::date - 21
       and not exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                        where b.member_id = s.member_id and b.status = 'attended' and o.starts_at between s.at - interval '21 days' and s.at)),
  wks as (select wk, count(distinct member_id) filter (where bought)::numeric / count(distinct member_id) as r from lap
           group by wk order by wk desc limit 4)
  select (select count(distinct member_id) from lap), (select count(distinct member_id) from lap where bought),
         (select min(r) from wks), (select max(r) from wks) into v_sent, v_bought, v_low, v_high;
  select avg(b.cents) into v_buy from owner_buys_run(p_studio_id, p_now) b;
  v_n := v_n || jsonb_build_object('lapsed', v_lap::text);
  v_lo := owner_round_run(least(v_lap * coalesce(v_low, 0) * coalesce(v_buy, 0), v_room));
  v_hi := owner_round_run(least(v_lap * coalesce(v_high, 0) * coalesce(v_buy, 0), v_room));
  if v_sent >= 20 then v_n := v_n || jsonb_build_object('won_sent', v_sent::text, 'won_back', v_bought::text); end if;
  if v_sent >= 20 and v_hi >= 5000 then v_n := v_n || jsonb_build_object('won_gain', owner_gain_text(v_lo, v_hi, v_cur));
  else v_lo := null; v_hi := null; end if;
  if v_lap > 0 then
    c := c || (jsonb_build_object('key', 'winback', 'kind', 'retention', 'low', v_lo, 'high', v_hi, 'behind', v_sent, 'unit', 'people',
      'title', 'Write to people who stopped coming',
      'why', '[lapsed] people came before, have no plan, have not been for four weeks, and said yes to email.'
             || case when v_sent >= 20 then ' Of [won_sent] lapsed people written to so far, [won_back] bought again.' else ' Not enough of them have been written to yet to say what it would bring.' end,
      'steps', jsonb_build_array(jsonb_build_object('page', 'campaigns', 'text', 'Open the draft in Campaigns and read it through.'),
                                 jsonb_build_object('page', 'campaigns', 'text', 'Check who it goes to, send yourself a test, then press Send now.')),
      'effort', '30m', 'do_it', jsonb_build_object('kind', 'email', 'audience', 'lapsed'), 'metric', jsonb_build_object('kind', 'return_buys'))
      || case when v_hi is not null then jsonb_build_object('gain', 'won_gain') else '{}' end);
  end if;

  -- Plans about to end, at the studio's own renewal rate.
  with pl as (
    select ms.member_id, ms.expires_on, ms.price_cents from memberships ms join membership_plans p on p.id = ms.plan_id
      join owner_people_run(p_studio_id, p_now) q on q.member_id = ms.member_id
     where ms.studio_id = p_studio_id and p.type in ('recurring', 'class_pack', 'trial') and not coalesce(ms.complimentary, false)
       and ms.price_cents > 0 and ms.expires_on is not null and ms.status not in ('cancelled')),
  past as (
    select pl.*, exists (select 1 from owner_buys_run(p_studio_id, p_now) b where b.member_id = pl.member_id and b.day between pl.expires_on - 14 and pl.expires_on + 14) as kept
      from pl where pl.expires_on <= v_today - 14),
  wks as (select avg(kept::int) as r from past group by date_trunc('week', expires_on) order by date_trunc('week', expires_on) desc limit 4)
  select (select count(*) from past), (select count(*) from pl where expires_on between v_today and v_today + 30),
         (select sum(price_cents) from pl where expires_on between v_today and v_today + 30), (select min(r) from wks), (select max(r) from wks)
    into v_behind, v_ends, v_ends_cents, v_low, v_high;
  v_lo := owner_round_run(v_ends_cents * v_low); v_hi := owner_round_run(v_ends_cents * v_high);
  if v_behind < 20 or coalesce(v_hi, 0) < 5000 then v_lo := null; v_hi := null; end if;
  if v_ends > 0 then
    v_n := v_n || jsonb_build_object('plans_ending', v_ends::text)
               || case when v_hi is not null then jsonb_build_object('renew_gain', owner_gain_text(v_lo, v_hi, v_cur)) else '{}' end;
    c := c || (jsonb_build_object('key', 'renewal', 'kind', 'retention', 'low', v_lo, 'high', v_hi, 'behind', v_behind, 'unit', 'people',
      'title', 'Talk to members whose plan ends soon',
      'why', 'Plans ending in the next month: [plans_ending].' || case when v_hi is null then ' Too few plans have ended so far to say how many renew.' else '' end,
      'steps', jsonb_build_array(jsonb_build_object('page', 'ending', 'text', 'Open the list of members whose plan ends soon.'),
                                 jsonb_build_object('page', 'ending', 'text', 'Email the ones you tick, or copy a WhatsApp message for each.')),
      'effort', '30m', 'do_it', jsonb_build_object('kind', 'page', 'page', 'ending'), 'metric', jsonb_build_object('kind', 'renew_buys'))
      || case when v_hi is not null then jsonb_build_object('gain', 'renew_gain') else '{}' end);
  end if;

  -- A discount code, from what codes did before.
  select count(*), avg(u.list_cents - u.amount_off_cents), avg(u.amount_off_cents) into v_uses, v_buy, v_avg
    from discount_code_uses u where u.studio_id = p_studio_id and u.status = 'redeemed';
  with w as (
    select g.wk, (select count(*) from owner_buys_run(p_studio_id, p_now) b where date_trunc('week', b.day)::date = g.wk) as buys,
           (select count(*) from discount_code_uses u where u.studio_id = p_studio_id and u.status = 'redeemed'
             and date_trunc('week', coalesce(u.redeemed_at, u.created_at) at time zone v_tz)::date = g.wk) as uses
      from unnest(coalesce(owner_weeks_run(p_studio_id, v_monday, -1, 12), '{}')) g(wk)),
  base as (select avg(buys) as b from w where uses = 0),
  e as (select (w.buys - base.b) * v_buy - least(base.b, w.uses) * v_avg as g from w cross join base where w.uses > 0 order by w.wk desc limit 4)
  select min(g), max(g) into v_low, v_high from e;
  v_lo := owner_round_run(least(greatest(v_low, 0) * 52 / 12, v_room)); v_hi := owner_round_run(least(greatest(v_high, 0) * 52 / 12, v_room));
  if v_uses < 20 or coalesce(v_hi, 0) < 5000 then v_lo := null; v_hi := null;
  else v_n := v_n || jsonb_build_object('code_uses', v_uses::text, 'code_gain', owner_gain_text(v_lo, v_hi, v_cur)); end if;
  c := c || (jsonb_build_object('key', 'code', 'kind', 'promo', 'low', v_lo, 'high', v_hi, 'behind', v_uses, 'unit', 'people',
    'title', 'Try one discount code with an end date',
    'why', case when v_hi is null then 'Too few codes have been used so far to say what one would bring. A short test with an end date would show it.'
                else 'Codes have been used [code_uses] times, so the app can compare weeks with and without one.' end,
    'steps', jsonb_build_array(jsonb_build_object('page', 'codes', 'text', 'Open Discount codes. The form is filled in for you.'),
                               jsonb_build_object('page', 'codes', 'text', 'Change the percent, dates and plans if you like, then press Create code.')),
    'effort', '5m', 'do_it', jsonb_build_object('kind', 'code'), 'metric', jsonb_build_object('kind', 'all_buys'))
    || case when v_hi is not null then jsonb_build_object('gain', 'code_gain') else '{}' end);

  -- Holding fees on core classes nobody booked. Fewer of them means fewer core
  -- classes, which the owner fixed, so this one always says it is their choice.
  select sum(q.n)::int, min(q.c), max(q.c) into v_behind, v_low, v_high from (
    select g.wk, count(p.id) as n, coalesce(sum(p.amount_cents), 0) as c from unnest(v_weeks) g(wk)
      left join (instructor_pay_records p join class_occurrences o on o.id = p.occurrence_id)
        on p.studio_id = p_studio_id and p.type = 'class' and not coalesce(p.is_demo, false)
       and ((p.basis ->> 'holding_fee') = 'true' or p.basis ? 'holding_flat_cents')
       and date_trunc('week', o.starts_at at time zone v_tz)::date = g.wk group by 1) q;
  if coalesce(v_behind, 0) > 0 then
    v_lo := owner_round_run(v_low * 52 / 12); v_hi := owner_round_run(v_high * 52 / 12);
    v_n := v_n || jsonb_build_object('held_classes', v_behind::text, 'holding_fee', fmt_money(v_hold, v_cur), 'held_4w', fmt_money(coalesce(v_tot.holding, 0)::int, v_cur));
    if v_behind < 8 or v_hi < 5000 then v_lo := null; v_hi := null; else v_n := v_n || jsonb_build_object('held_gain', owner_gain_text(v_lo, v_hi, v_cur)); end if;
    c := c || (jsonb_build_object('key', 'coach:holding', 'kind', 'coach', 'low', v_lo, 'high', v_hi, 'behind', v_behind, 'unit', 'classes', 'needs_choice', true,
      'title', 'Look at the core classes nobody books',
      'why', 'In the last [weeks_counted] weeks, [held_classes] core classes had nobody booked and each paid the coach [holding_fee]. Saving that means fewer core classes a week, which you have fixed, so it is your choice.',
      'steps', jsonb_build_array(jsonb_build_object('page', 'growth', 'text', 'Open Retention, "Which classes earn", and see which core slots stay empty.'),
                                 jsonb_build_object('page', 'schedule', 'text', 'If you choose to, open one of them in Schedule and change it to flex.')),
      'effort', '30m', 'do_it', jsonb_build_object('kind', 'page', 'page', 'growth'), 'metric', jsonb_build_object('kind', 'holding'))
      || case when v_hi is not null then jsonb_build_object('gain', 'held_gain') else '{}' end);
  end if;

  -- Always ideas.
  c := c || jsonb_build_array(
    jsonb_build_object('key', 'post', 'kind', 'promo', 'unit', 'people', 'title', 'Show the quieter classes on Instagram',
      'why', 'Most classes have open spots, and a post costs nothing. The app cannot tell which bookings a post brings, so there is no figure.',
      'steps', jsonb_build_array(jsonb_build_object('page', 'posts', 'text', 'Open Schedule posts, choose the week, and download the picture.'),
                                 jsonb_build_object('page', 'posts', 'text', 'Copy the caption, check it, and post it from your phone.')),
      'effort', '5m', 'do_it', jsonb_build_object('kind', 'post'), 'metric', jsonb_build_object('kind', 'all_buys')),
    jsonb_build_object('key', 'push', 'kind', 'conversion', 'unit', 'people', 'title', 'Send one push about this week''s open spots',
      'why', 'People with the app see a push sooner than an email. Too few have been sent to say what one brings.',
      'steps', jsonb_build_array(jsonb_build_object('page', 'push', 'text', 'Open Push. The text is filled in for you.'),
                                 jsonb_build_object('page', 'push', 'text', 'Pick who gets it, check the phone picture, then press Send.')),
      'effort', '5m', 'do_it', jsonb_build_object('kind', 'push'), 'metric', jsonb_build_object('kind', 'all_buys')),
    jsonb_build_object('key', 'price', 'kind', 'pricing', 'unit', 'people', 'title', 'Check that every plan still makes sense beside the others',
      'why', 'No price has been changed and measured yet, so the app cannot say what a change would bring.',
      'steps', jsonb_build_array(jsonb_build_object('page', 'plans', 'text', 'Open Plans and compare what one class costs on each plan.'),
                                 jsonb_build_object('page', 'plans', 'text', 'Change nothing yet. Note the one plan you would change first.')),
      'effort', '30m', 'do_it', jsonb_build_object('kind', 'page', 'page', 'plans'), 'metric', jsonb_build_object('kind', 'all_buys')));

  -- Confidence is the app's (point 4).
  select coalesce(jsonb_agg(case when e.v ->> 'high' is null then (e.v - 'low' - 'high') else e.v || jsonb_build_object('confidence',
           case when (e.v ->> 'low')::int = 0 or (e.v ->> 'high')::int > 4 * (e.v ->> 'low')::int then 'low'
                when (e.v ->> 'behind')::int >= case when e.v ->> 'unit' = 'classes' then 20 else 50 end
                 and exists (select 1 from owner_actions a where a.studio_id = p_studio_id and a.kind = e.v ->> 'kind' and a.status = 'done'
                              and coalesce((a.result ->> 'enough')::boolean, false) and (a.result ->> 'change_cents')::bigint > 0) then 'high'
                else 'medium' end) end order by e.o), '[]') into c
    from jsonb_array_elements(c) with ordinality e(v, o);
  return jsonb_build_object('nums', v_n, 'choices', c, 'currency', v_cur, 'today', v_today, 'monday', v_monday, 'weeks', to_jsonb(v_weeks));
end $$;

create or replace function owner_review_prompt() returns text language sql immutable as $$
select 'You advise the owner of a small boutique fitness studio. Choose the 3 to 5 things most worth doing this week to earn more, and write each one so the owner can do it without asking anybody.

You have already called studio_numbers. Its result is the only source of fact.

NUMBERS. Never write a number yourself, in digits or in words, and no currency or percent sign. Where a figure belongs, write its marker in square brackets exactly as listed, for example [lapsed]. The app puts the figure in. A sentence with a number you typed, or a marker that is not listed, is deleted. A marker already carries its unit and its words, so do not add "pesos", "%" or "a month" after it. Class names and times are markers too. The date and the peso gain are shown by the app beside each action, so do not repeat them.

CHOOSING. Pick from "choices" by its ref. Prefer the ones with a gain, and the ones that suit the results in "past". You may add at most two ideas of your own with ref "new", only if they are clearly different from every choice and from everything in "open" and "skipped". At most two actions of one kind. Do not propose fewer classes or fewer core classes a week, or any change to coach pay: the owner has fixed those. The one choice marked needs_choice touches that; only pick it if nothing else is as useful, and say plainly that it is the owner''s choice. Never invent an offer, a price, a partner or a fact. Say it when the studio has too little history to know.

WRITING. Plain, short, warm, direct English. No em dashes. No hype.
- title: what to do, starting with a verb, under 12 words, with no full stop.
- why: two or three short sentences on this studio''s own figures, using markers.
- steps: 2 to 4, each one action on one page, naming the page as the owner sees it. Use only these pages and what they can do:
  growth (Retention, "Which classes earn": see each slot, apply a timetable move with one tap and a confirm)
  retention (Retention: the list of members to contact, each with a message to read and send)
  ending (Plans ending soon: the members whose plan ends in the next 30 days, with an email to the ones ticked and a WhatsApp message to copy)
  campaigns (Campaigns: an email draft is opened for you, choose who it goes to, send a test, send or schedule)
  push (Push: the text is filled in for you, choose who gets it, see it on a phone, send or schedule)
  codes (Discount codes: the form is filled in for you, percent, dates, plans, then Create code)
  promotions (Promotions: a percent off chosen plans between two dates)
  schedule (Schedule: open a class to change its coach, time, tier or whether members see it)
  posts (Schedule posts: make a picture of the timetable, download it, copy the caption)
  plans (Plans: the prices and what each plan includes)
  members (Members: find people and open their page)
- effort: 5m, 30m, or build when the app cannot do it today.
- due_in_days: when it should be done.
- do_it: what the button prepares. email, push, code and post are drafted for the owner to check. page opens the page of the first step.
- audience: who the email is for; everyone when it is not an email.
- summary: two or three sentences on how the last weeks went and what matters most now, using markers.

Nothing you write is sent to a member. Answer with the JSON only.'
$$;

create or replace function owner_review_schema() returns jsonb language sql immutable as $$
select '{"type":"object","additionalProperties":false,"required":["summary","actions"],"properties":{
 "summary":{"type":"string"},
 "actions":{"type":"array","items":{"type":"object","additionalProperties":false,
  "required":["ref","kind","title","why","steps","effort","due_in_days","do_it","audience"],"properties":{
   "ref":{"type":"string"},
   "kind":{"type":"string","enum":["timetable","conversion","retention","promo","pricing","coach"]},
   "title":{"type":"string"},"why":{"type":"string"},
   "steps":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["page","text"],"properties":{
     "page":{"type":"string","enum":["growth","retention","ending","campaigns","push","codes","promotions","schedule","posts","plans","members"]},
     "text":{"type":"string"}}}},
   "effort":{"type":"string","enum":["5m","30m","build"]},
   "due_in_days":{"type":"integer","enum":[2,4,6,10,14]},
   "do_it":{"type":"string","enum":["email","push","code","post","page"]},
   "audience":{"type":"string","enum":["everyone","free_only","lapsed","never_booked","unfinished_checkout","expiring","expired"]}}}}}}'::jsonb
$$;

create or replace function owner_review_apply_run(p_id uuid, p_answer jsonb)
returns int language plpgsql security definer set search_path to 'public'
as $$
declare r owner_reviews%rowtype; e jsonb; c jsonb; v_nums jsonb; t record; w record; s jsonb; st record; v_steps jsonb; v_bad boolean; v_key text; n int := 0;
        v_rm jsonb := '[]'; v_today date; v_do jsonb; v_new int := 0; v_used text[] := '{}'; v_sum record;
begin
  select * into r from owner_reviews where id = p_id for update;
  if jsonb_typeof(p_answer -> 'actions') is distinct from 'array' or jsonb_array_length(p_answer -> 'actions') = 0 then raise exception 'no actions'; end if;
  v_nums := r.facts -> 'nums'; v_today := (r.facts ->> 'today')::date;
  -- The written stand-ins of this review make room, unless somebody has started on one.
  delete from owner_actions where review_id = p_id and status = 'open' and words = 'written' and drafted_at is null;
  for e in select q.v from jsonb_array_elements(p_answer -> 'actions') with ordinality q(v, o) order by q.o loop
    exit when (select count(*) from owner_actions where studio_id = r.studio_id and status = 'open') >= 5;
    select q.v into c from jsonb_array_elements(r.facts -> 'choices') q(v) where q.v ->> 'key' = e ->> 'ref';
    select * into t from owner_words_run(e ->> 'title', v_nums);
    select * into w from owner_words_run(e ->> 'why', v_nums);
    v_bad := t.bad or w.bad; v_rm := v_rm || to_jsonb(t.removed || w.removed);
    if c is null then
      -- An idea of its own: at most two, and not one already seen in other words.
      continue when e ->> 'ref' is distinct from 'new' or v_new >= 2 or t.words is null or w.words is null;
      v_key := 'new:' || md5(lower(t.words));
      continue when exists (
        select 1 from owner_actions a where a.studio_id = r.studio_id
           and (a.status = 'open' or (a.status = 'done' and a.closed_at > now() - interval '35 days')
                or (a.status = 'skipped' and a.skip_cleared_at is null and (a.skip_until > v_today or a.skip_reason = 'not_us')))
           and (a.key = v_key or owner_alike_run(a.title, t.words)));
      v_new := v_new + 1;
      c := jsonb_build_object('key', v_key, 'kind', e ->> 'kind', 'metric', jsonb_build_object('kind', case e ->> 'kind' when 'conversion' then 'first_buys' else 'all_buys' end));
      v_bad := true;
    else
      continue when c ->> 'key' = any (v_used);
      continue when not owner_may_offer_run(r.studio_id, c ->> 'key', ((c ->> 'low')::int + (c ->> 'high')::int) / 2, v_today);
    end if;
    continue when (select count(*) from owner_actions where studio_id = r.studio_id and status = 'open' and kind = c ->> 'kind') >= 2;
    v_steps := '[]';
    for s in select q.v from jsonb_array_elements(e -> 'steps') with ordinality q(v, o) order by q.o limit 5 loop
      select * into st from owner_words_run(s ->> 'text', v_nums);
      v_rm := v_rm || to_jsonb(st.removed);
      if st.words is not null and s ->> 'page' in ('growth', 'retention', 'ending', 'campaigns', 'push', 'codes', 'promotions', 'schedule', 'posts', 'plans', 'members') then
        v_steps := v_steps || jsonb_build_object('page', s ->> 'page', 'text', left(st.words, 300)); end if;
    end loop;
    if jsonb_array_length(v_steps) = 0 then v_steps := coalesce(c -> 'steps', '[]'); end if;
    continue when jsonb_array_length(v_steps) = 0;
    -- A choice keeps the button the app gave it; a new idea gets the one asked for.
    v_do := coalesce(c -> 'do_it', case when e ->> 'do_it' = 'email' then jsonb_build_object('kind', 'email', 'audience', e ->> 'audience')
                                        when e ->> 'do_it' in ('push', 'code', 'post') then jsonb_build_object('kind', e ->> 'do_it')
                                        else jsonb_build_object('kind', 'page', 'page', v_steps #>> '{0,page}') end);
    if owner_action_add_run(r, c || jsonb_build_object('do_it', v_do),
         rtrim(coalesce(t.words, (select x.words from owner_title_run(c ->> 'title', v_nums) x)), '.'),
         coalesce(w.words, (select x.words from owner_title_run(c ->> 'why', v_nums) x)), v_steps,
         case when e ->> 'effort' in ('5m', '30m', 'build') then e ->> 'effort' else coalesce(c ->> 'effort', '30m') end,
         v_today + least(greatest(coalesce((e ->> 'due_in_days')::int, 6), 1), 14), 'ai', v_bad) is not null then
      n := n + 1; v_used := v_used || (c ->> 'key');
    end if;
  end loop;
  perform owner_fill_run(r, 3);   -- never fewer than three while the app has something to say
  select * into v_sum from owner_words_run(p_answer ->> 'summary', v_nums);
  update owner_reviews set status = case when n > 0 then 'ready' else 'written' end, finished_at = now(), error = case when n > 0 then null else 'nothing_usable' end,
         summary = coalesce(v_sum.words, summary), removed = v_rm || to_jsonb(v_sum.removed) where id = p_id;
  return n;
end $$;

create or replace function retention_group_send(p_id uuid, p_studio_id uuid, p_group text, p_member_ids uuid[], p_subject text, p_body text,
                                     p_body_html text, p_body_text text, p_ai boolean default false, p_fallback text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; v_nid uuid; v_cid uuid; v_n int := 0; v_name text; v_sit text; v_kind text;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'campaigns are for owners and managers' using errcode = 'PT403';
  end if;
  if nullif(btrim(coalesce(p_subject, '')), '') is null or nullif(btrim(coalesce(p_body, '')), '') is null or nullif(btrim(coalesce(p_body_html, '')), '') is null then
    raise exception 'An email needs a subject and a message.' using errcode = 'PT400';
  end if;
  if coalesce(p_group, '') not in ('often', 'unconverted', 'drifting', 'at_risk', 'expiring', 'lapsed', 'ending') then
    raise exception 'no such group' using errcode = 'PT400';
  end if;
  if p_id is null then raise exception 'no such email' using errcode = 'PT400'; end if;
  select name into v_name from studios where id = p_studio_id;
  insert into campaigns (id, studio_id, created_by, subject, body, body_html, body_text, audience, picked_group, drafted_by_ai, draft_fallback, status, scheduled_for)
  values (p_id, p_studio_id, auth.uid(), p_subject, p_body, p_body_html, p_body_text, '{}', p_group, coalesce(p_ai, false), p_fallback, 'sending', now())
  on conflict (id) do nothing;
  if not found then raise exception 'This email has already been sent.' using errcode = 'PT409'; end if;

  -- Contacted, as the board's own email records it.
  v_sit := case p_group when 'often' then 'other' when 'ending' then 'expiring' else p_group end;
  v_kind := retention_task_kind(v_sit);
  for r in select x.member_id from group_email_check_run(p_studio_id, p_member_ids) x where x.reason is null order by x.member_id loop
    v_nid := queue_notification(p_studio_id, r.member_id, 'campaign',
      jsonb_build_object('subject', p_subject, 'body', p_body_text, 'body_html', p_body_html, 'studio_name', v_name,
        'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/' || (select marketing_token from members where id = r.member_id))),
      'campaign:' || p_id || ':' || r.member_id);
    continue when v_nid is null;
    insert into campaign_recipients (campaign_id, member_id, notification_id) values (p_id, r.member_id, v_nid);
    insert into member_contacts (studio_id, member_id, situation, method, subject, staff_id)
      values (p_studio_id, r.member_id, v_sit, 'email', p_subject, auth.uid()) returning id into v_cid;
    if v_kind is not null then
      update member_tasks set status = 'contacted', contacted_at = now(), contacted_by = auth.uid(), contact_id = v_cid
       where member_id = r.member_id and kind = v_kind and status = 'open';
    end if;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Nobody ticked can be sent news.' using errcode = 'PT409'; end if;
  update campaigns set recipient_count = v_n where id = p_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'campaign.sent_to_picked', 'campaigns', p_id, jsonb_build_object('group', p_group, 'recipients', v_n));
  return jsonb_build_object('ok', true, 'count', v_n, 'sentence', 'Sending to ' || v_n || ' member' || case when v_n = 1 then '' else 's' end || '.');
end $$;

-- The open action gets its list too, so this week's button works at once.
update owner_actions set do_it = jsonb_build_object('kind', 'page', 'page', 'ending'),
       steps = (select jsonb_agg(case when s.v ->> 'page' = 'retention' then jsonb_set(s.v, '{page}', '"ending"') else s.v end order by s.o)
                  from jsonb_array_elements(steps) with ordinality s(v, o))
 where key = 'renewal' and status = 'open' and jsonb_array_length(steps) > 0;

revoke all on function plans_ending(uuid), draft_facts(uuid) from public, anon, authenticated;
grant execute on function plans_ending(uuid), draft_facts(uuid) to authenticated, service_role;

do $$ begin
  if exists (select 1 from pg_proc where proname in ('plans_ending', 'draft_facts', 'owner_choices_run', 'owner_review_prompt', 'owner_review_schema', 'owner_review_apply_run', 'retention_group_send')
              and has_function_privilege('anon', oid, 'execute')) then raise exception 'a 149 (b) function is open to anon'; end if;
  if exists (select 1 from pg_proc where proname in ('owner_choices_run', 'owner_review_apply_run') and has_function_privilege('authenticated', oid, 'execute')) then
    raise exception 'an inner 149 (b) function is open to signed-in users'; end if;
end $$;
