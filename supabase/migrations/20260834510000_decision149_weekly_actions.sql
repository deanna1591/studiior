-- creates: owner_round_run(numeric), owner_weeks_run(uuid,date,int,int), owner_buys_run(uuid,timestamptz), owner_people_run(uuid,timestamptz), owner_move_weeks_run(uuid,date,text,jsonb,jsonb,boolean), owner_metric_run(uuid,jsonb,date[],timestamptz), owner_gain_text(int,int,text), owner_words_run(text,jsonb), owner_choices_run(uuid,timestamptz), owner_may_offer_run(uuid,text,int,date), owner_action_add_run(owner_reviews,jsonb,text,text,jsonb,text,date,text,boolean), owner_fill_run(owner_reviews,int), owner_title_run(text,jsonb), owner_action_close_run(uuid,text,uuid,timestamptz), owner_actions_settle_run(uuid,timestamptz), owner_review_prompt(), owner_review_schema(), owner_review_input_run(owner_reviews), owner_review_send_run(uuid), owner_review_start_run(uuid,text,uuid,timestamptz), owner_review_apply_run(uuid,jsonb), owner_alike_run(text,text), owner_chart_facts_run(uuid,timestamptz), owner_notes_prompt(), owner_notes_send_run(uuid,timestamptz), owner_notes_apply_run(uuid,jsonb), owner_answer_run(text), owner_reviews_collect_run(), sweep_owner_reviews(timestamptz), owner_monday_block_run(uuid,date), owner_actions_list(uuid), owner_action_set(uuid,text,text), owner_review_refresh(uuid), owner_action_get(uuid), owner_action_drafted(uuid,jsonb,uuid), owner_chart_notes_list(uuid)
-- re-issues: ai_may_call_run(uuid,text), run_due_dashboard_narratives(), reconcile_dashboard_narratives(), sweep_daily_money_checks(), template_sample_context(uuid,text,text)
-- =============================================================================
-- Step 83, Decision 149: the weekly review, "This week's actions", predicted vs
-- actual, the notes under the charts and the Monday block.
-- The app works out every figure; the AI only chooses and words. The AI is sent
-- totals only. Nothing here sends a message, changes a class, a price or a rule.
-- No new schedule (the review rides on the quarter-hour sentences job, Mondays
-- from 5:00 studio time) and no new anon grant. The five re-issues are the newest
-- hosted definitions with only the Decision 149 lines changed.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables. Read and written only through the functions below: RLS on, no
-- policy, no grant to a client role.
-- -----------------------------------------------------------------------------
alter table campaigns add column drafted_by_ai boolean not null default false;

create table owner_reviews (
  id               uuid primary key default gen_random_uuid(),
  studio_id        uuid not null references studios (id) on delete cascade,
  week             date not null,
  source           text not null check (source in ('timed', 'asked')),
  asked_by         uuid references profiles (id) on delete set null,
  asked_on         date not null,
  status           text not null default 'pending' check (status in ('pending', 'ready', 'written')),
  attempts         int not null default 0,
  net_request_id   bigint,
  error            text,
  facts            jsonb not null default '{}',   -- totals only, no person
  summary          text,
  removed          jsonb not null default '[]',   -- what the number check took out
  notes_status     text not null default 'none' check (notes_status in ('none', 'pending', 'ready', 'failed')),
  notes_request_id bigint,
  created_at       timestamptz not null default now(),
  finished_at      timestamptz
);
create unique index owner_reviews_timed on owner_reviews (studio_id, week) where source = 'timed';
create unique index owner_reviews_asked on owner_reviews (studio_id, asked_on) where source = 'asked';
create index owner_reviews_pending on owner_reviews (created_at) where status = 'pending' or notes_status = 'pending';

create table owner_actions (
  id               uuid primary key default gen_random_uuid(),
  studio_id        uuid not null references studios (id) on delete cascade,
  review_id        uuid references owner_reviews (id) on delete set null,
  key              text not null,
  kind             text not null check (kind in ('timetable', 'conversion', 'retention', 'promo', 'pricing', 'coach')),
  title            text not null,
  why              text not null,
  steps            jsonb not null default '[]',
  effort           text not null check (effort in ('5m', '30m', 'build')),
  do_it            jsonb not null default '{}',
  words            text not null check (words in ('ai', 'written')),
  gain_low_cents   int, gain_high_cents int,
  confidence       text check (confidence in ('low', 'medium', 'high')),
  basis            text,
  needs_choice     boolean not null default false,
  metric           jsonb,
  week             date not null,
  due_on           date not null,
  status           text not null default 'open' check (status in ('open', 'done', 'skipped', 'expired')),
  done_how         text check (done_how in ('staff', 'auto')),
  closed_at        timestamptz,
  closed_by        uuid references profiles (id) on delete set null,
  skip_reason      text check (skip_reason in ('not_now', 'tried', 'not_us')),
  skip_until       date,
  skip_cleared_at  timestamptz,
  measure_before   jsonb,
  result           jsonb,
  measured_at      timestamptz,
  draft            jsonb,
  drafted_at       timestamptz,
  campaign_id      uuid references campaigns (id) on delete set null,
  created_at       timestamptz not null default now(),
  check ((gain_low_cents is null) = (gain_high_cents is null) and (gain_low_cents is null) = (confidence is null)),
  check (gain_low_cents is null or (gain_low_cents >= 0 and gain_high_cents >= gain_low_cents))
);
create unique index owner_actions_one_open on owner_actions (studio_id, key) where status = 'open';
create index owner_actions_studio on owner_actions (studio_id, status, created_at);

create table owner_chart_notes (
  studio_id  uuid not null references studios (id) on delete cascade,
  chart      text not null check (chart in ('money', 'funnel', 'members', 'plans', 'hours', 'slots', 'bookings', 'ran')),
  week       date not null,
  note       text not null,
  created_at timestamptz not null default now(),
  primary key (studio_id, chart)
);
alter table owner_reviews enable row level security;
alter table owner_actions enable row level security;
alter table owner_chart_notes enable row level security;
revoke all on owner_reviews, owner_actions, owner_chart_notes from public, anon, authenticated;
grant select, insert, update, delete on owner_reviews, owner_actions, owner_chart_notes to service_role;

-- The app server stops at 60 seconds, so 55 is the most one call may take.
alter table ai_features drop constraint ai_features_timeout_ms_check;
alter table ai_features add constraint ai_features_timeout_ms_check check (timeout_ms between 1000 and 55000);
update ai_features set label = 'Weekly review', effort = 'medium', max_tokens = 8000, timeout_ms = 55000 where feature = 'weekly_review';
insert into ai_features (feature, label, model, max_tokens, effort, timeout_ms) values
  ('chart_note',   'Notes under the charts', 'claude-haiku-5-5',  4000, 'medium', 50000),
  ('action_draft', 'Do it now drafts',       'claude-sonnet-5-5', 4000, 'low',    25000);

-- -----------------------------------------------------------------------------
-- 2. The numbers. All internal.
-- -----------------------------------------------------------------------------
create function owner_round_run(p_cents numeric) returns int language sql immutable as $$
  select (round(coalesce(p_cents, 0) / 5000) * 5000)::int
$$;

-- Whole weeks that may be used for a rate (points 3 and 17): not the launch
-- week, not a week holding 25 December or 1 January, not one with a closed day.
create function owner_weeks_run(p_studio_id uuid, p_from date, p_dir int, p_n int)
returns date[] language sql stable security definer set search_path to 'public'
as $$
  select array_agg(x.wk order by x.wk) from (
    select g.d::date as wk
      from generate_series(case when p_dir < 0 then p_from - 7 * 26 else p_from end,
                           case when p_dir < 0 then p_from - 7 else p_from + 7 * 26 end, interval '7 days') g(d)
     where g.d::date > coalesce(date_trunc('week', studio_opened_on(p_studio_id))::date, '-infinity'::date)
       and not exists (select 1 from generate_series(0, 6) i where to_char(g.d::date + i, 'MMDD') in ('1225', '0101'))
       and not exists (select 1 from studio_closures c
                        where c.studio_id = p_studio_id and c.starts_at_time is null and c.ends_at_time is null
                          and c.starts_on < g.d::date + 7 and c.ends_on >= g.d::date)
     order by case when p_dir < 0 then g.d end desc, g.d limit p_n) x
$$;

-- Purchases, sorted as the Retention charts sort them (Decision 148): a plan, a
-- pack or a class; never a reservation fee, a gift card or a shop order.
create function owner_buys_run(p_studio_id uuid, p_now timestamptz)
returns table (member_id uuid, day date, at timestamptz, cents int)
language sql stable security definer set search_path to 'public'
as $$
  select p.member_id, (coalesce(p.paid_at, p.created_at) at time zone st.timezone)::date, coalesce(p.paid_at, p.created_at), p.amount_cents
    from payments p join studios st on st.id = p.studio_id join members m on m.id = p.member_id
    left join memberships ms on ms.id = p.membership_id left join membership_plans pl on pl.id = ms.plan_id
    left join bookings b on b.id = p.booking_id
   where p.studio_id = p_studio_id and p.status in ('succeeded', 'partially_refunded') and coalesce(p.source, '') <> 'credit'
     and p.gift_card_id is null and p.product_order_id is null and p.amount_cents > 0
     and coalesce(p.paid_at, p.created_at) <= p_now and p.kind is distinct from 'reservation_fee'
     and (pl.id is not null or p.kind = 'private' or b.payment_source = 'drop_in')
     and not coalesce(m.is_demo, false) and not coalesce(m.is_test_account, false) and m.merged_into is null and m.deleted_at is null
   order by coalesce(p.paid_at, p.created_at), p.id
$$;

-- One row a person, for counting only. Creators, staff, test and demo left out.
create function owner_people_run(p_studio_id uuid, p_now timestamptz)
returns table (member_id uuid, first_on date, last_on date, first_free boolean, first_buy_on date, first_buy_cents int, has_plan boolean, mailable boolean)
language sql stable security definer set search_path to 'public'
as $$
  with ppl as materialized (
    select m.id, m.marketing_opt_in and m.marketing_unsubscribed_at is null and m.archived_at is null
             and nullif(m.email, '') is not null as mailable
      from members m
     where m.studio_id = p_studio_id and not coalesce(m.is_demo, false) and not coalesce(m.is_test_account, false)
       and m.merged_into is null and m.deleted_at is null and m.created_at <= p_now and coalesce(m.source, '') <> 'creator_collab'
       and not exists (select 1 from memberships ms join membership_plans pl on pl.id = ms.plan_id
                        where ms.member_id = m.id and pl.restrictions ->> 'creator_campaign_id' is not null)
       and not exists (select 1 from studio_staff ss where ss.studio_id = p_studio_id
                        and (ss.user_id = m.user_id or lower(ss.email) = lower(m.email)))
  ),
  v as (
    select b.member_id, min((o.starts_at at time zone st.timezone)::date) as first_on, max((o.starts_at at time zone st.timezone)::date) as last_on,
           (array_agg(b.payment_source = 'comp' order by o.starts_at, o.id))[1] as first_free
      from bookings b join class_occurrences o on o.id = b.occurrence_id join studios st on st.id = b.studio_id
     where b.studio_id = p_studio_id and b.status = 'attended' and not coalesce(b.is_demo, false) and o.starts_at <= p_now
       and (o.starts_at at time zone st.timezone)::date >= coalesce(studio_opened_on(p_studio_id), '-infinity'::date)
     group by 1
  ),
  y as (select distinct on (b.member_id) b.member_id, b.day, b.cents from owner_buys_run(p_studio_id, p_now) b order by b.member_id, b.at, b.cents)
  select ppl.id, v.first_on, v.last_on, coalesce(v.first_free, false), y.day, y.cents,
         exists (select 1 from memberships ms join membership_plans pl on pl.id = ms.plan_id
                  where ms.member_id = ppl.id and ms.status in ('active', 'trialing', 'past_due', 'frozen') and pl.type <> 'drop_in'),
         coalesce(ppl.mailable, false)
    from ppl left join v on v.member_id = ppl.id left join y on y.member_id = ppl.id
    order by v.first_on, ppl.id
$$;

-- What a Decision 147 move would have been worth in each of the last 4 weeks,
-- replayed exactly as class_plan_moves_run replays it.
create function owner_move_weeks_run(p_studio_id uuid, p_today date, p_kind text, p_a jsonb, p_b jsonb, p_core boolean)
returns numeric[] language plpgsql stable security definer set search_path to 'public'
as $$
declare v_tz text; v_week date; v_hold numeric; v_min int; v_base numeric; v numeric[];
begin
  select s.timezone, date_trunc('week', coalesce(p_today, (now() at time zone s.timezone)::date))::date,
         coalesce(st.core_unmet_pay_cents, 0), coalesce(st.flex_min_bookings, 2) into v_tz, v_week, v_hold, v_min
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  select percentile_disc(0.5) within group (order by p.amount_cents) into v_base
    from instructor_pay_records p join class_occurrences o on o.id = p.occurrence_id
   where p.studio_id = p_studio_id and p.type = 'class' and not coalesce(p.is_demo, false)
     and not coalesce(o.is_private, false) and o.creator_campaign_id is null
     and coalesce((p.basis ->> 'holding_fee') = 'true', false) is false and not p.basis ? 'holding_flat_cents'
     and coalesce((p.basis ->> 'heads_paid')::int, 0) between 1 and 2 and p.amount_cents > 0
     and o.starts_at >= ((v_week - 56)::timestamp at time zone v_tz);
  with p as materialized (select * from class_plan_slots_run(p_studio_id, p_today)),
  seatv as (select coalesce(sum(income_cents)::numeric / nullif(sum(seats - free_seats), 0), 0) as c from p),
  wk as materialized (
    select p.dow, p.hr, p.type_key, (w.j ->> 'week')::date as week,
           case when p.hr < 12 then 'am' when p.hr < 17 then 'pm' else 'eve' end as part,
           case when (w.j ->> 'booked')::int = 0 then -v_hold
                when (w.j ->> 'booked')::int < v_min then (w.j ->> 'booked')::int * seatv.c - coalesce(v_base, 0)
                else (w.j ->> 'net')::numeric end as core,
           case when (w.j ->> 'booked')::int < v_min then 0 else (w.j ->> 'net')::numeric end as flex
      from p cross join seatv cross join lateral jsonb_array_elements(p.by_week) w(j)
  ),
  a as (select week, core, flex from wk where dow = (p_a ->> 'dow')::int and hr = (p_a ->> 'hr')::int and type_key = p_a ->> 'type_key'),
  b as (select week, avg(core) as core, avg(flex) as flex from wk
         where dow = (p_b ->> 'dow')::int
           and case p_kind when 'swap' then hr = (p_b ->> 'hr')::int and type_key = p_b ->> 'type_key'
                 else part = case when (p_b ->> 'hr')::int < 12 then 'am' when (p_b ->> 'hr')::int < 17 then 'pm' else 'eve' end
                      and (p_kind = 'move' or type_key = p_b ->> 'type_key') end
         group by 1)
  select array_agg(case when p_kind = 'swap' then (a.flex - a.core) + (coalesce(b.core, 0) - coalesce(b.flex, 0))
                        when p_core then coalesce(b.core, 0) - a.core else coalesce(b.flex, 0) - a.flex end order by a.week)
    into v from a left join b using (week);
  return v;
end $$;

-- What an action is meant to move, over given weeks, as an amount a month.
-- n is how many people or classes stand behind it (point 18).
create function owner_metric_run(p_studio_id uuid, p_metric jsonb, p_weeks date[], p_now timestamptz)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v_tz text; v_cents numeric; v_n int; v_kind text := p_metric ->> 'kind'; v_weeks int := coalesce(cardinality(p_weeks), 0);
begin
  if v_weeks = 0 or v_kind is null then return null; end if;
  select timezone into v_tz from studios where id = p_studio_id;
  if v_kind = 'slots' then
    select coalesce(sum(coalesce(i.income_cents, 0) - coalesce(y.cents, 0)), 0), count(*) into v_cents, v_n
      from class_occurrences o cross join lateral (select o.starts_at at time zone v_tz as t) l
      left join class_money_run(p_studio_id, (select min(w) from unnest(p_weeks) w)) i on i.occurrence_id = o.id
      left join lateral (select sum(p.amount_cents) as cents from instructor_pay_records p
                          where p.occurrence_id = o.id and p.type = 'class' and not coalesce(p.is_demo, false)) y on true
     where o.studio_id = p_studio_id and date_trunc('week', l.t)::date = any (p_weeks)
       and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false) and o.creator_campaign_id is null
       and exists (select 1 from (values (p_metric -> 'a'), (p_metric -> 'b')) s(v)
                    where (s.v ->> 'dow')::int = extract(isodow from l.t)::int and (s.v ->> 'hr')::int = extract(hour from l.t)::int);
  elsif v_kind = 'holding' then
    select -coalesce(sum(p.amount_cents), 0), count(*) into v_cents, v_n
      from instructor_pay_records p join class_occurrences o on o.id = p.occurrence_id
     where p.studio_id = p_studio_id and p.type = 'class' and not coalesce(p.is_demo, false)
       and ((p.basis ->> 'holding_fee') = 'true' or p.basis ? 'holding_flat_cents')
       and date_trunc('week', o.starts_at at time zone v_tz)::date = any (p_weeks);
  elsif v_kind = 'first_buys' then
    select coalesce(sum(x.first_buy_cents) filter (where date_trunc('week', x.first_buy_on)::date = any (p_weeks)), 0),
           count(*) filter (where date_trunc('week', x.first_on)::date = any (p_weeks)) into v_cents, v_n
      from owner_people_run(p_studio_id, p_now) x;
  elsif v_kind = 'return_buys' then
    -- Bought again after four weeks without a class or a purchase.
    with buys as (select * from owner_buys_run(p_studio_id, p_now)),
    r as (select b.member_id, b.cents from buys b join owner_people_run(p_studio_id, p_now) x using (member_id)
           where date_trunc('week', b.day)::date = any (p_weeks) and x.first_on < b.day - 28
             and not exists (select 1 from buys b2 where b2.member_id = b.member_id and b2.day between b.day - 28 and b.day - 1)
             and not exists (select 1 from bookings k join class_occurrences o on o.id = k.occurrence_id
                              where k.member_id = b.member_id and k.status = 'attended'
                                and (o.starts_at at time zone v_tz)::date between b.day - 28 and b.day - 1))
    select coalesce(sum(r.cents), 0),
           (select count(*) from owner_people_run(p_studio_id, p_now) x where x.first_on < (select min(w) from unnest(p_weeks) w) - 28) into v_cents, v_n from r;
  elsif v_kind = 'renew_buys' then
    select coalesce(sum(b.cents), 0) into v_cents from owner_buys_run(p_studio_id, p_now) b join owner_people_run(p_studio_id, p_now) x using (member_id)
     where date_trunc('week', b.day)::date = any (p_weeks) and b.day > x.first_buy_on;
    select count(distinct ms.member_id) into v_n from memberships ms join membership_plans pl on pl.id = ms.plan_id
     where ms.studio_id = p_studio_id and pl.type in ('recurring', 'class_pack', 'trial') and date_trunc('week', ms.expires_on)::date = any (p_weeks);
  elsif v_kind = 'all_buys' then
    select coalesce(sum(b.cents), 0), count(distinct b.member_id) into v_cents, v_n
      from owner_buys_run(p_studio_id, p_now) b where date_trunc('week', b.day)::date = any (p_weeks);
  else return null; end if;
  return jsonb_build_object('month_cents', round(v_cents * 52 / 12 / v_weeks)::bigint, 'n', v_n, 'weeks', v_weeks,
                            'from', (select min(w) from unnest(p_weeks) w), 'to', (select max(w) + 6 from unnest(p_weeks) w),
                            'enough', v_n >= case when v_kind in ('slots', 'holding') then 8 else 20 end);
end $$;

-- Words for one number, so a marker always reads the same.
create function owner_gain_text(p_low int, p_high int, p_cur text) returns text language sql stable as $$
  select case when p_high is null then null when p_low = p_high then 'about ' || fmt_money(p_high, p_cur) || ' a month'
              else fmt_money(p_low, p_cur) || ' to ' || fmt_money(p_high, p_cur) || ' a month' end
$$;

-- Puts the app's numbers into a text and takes out everything else that looks
-- like one. Markers are [name]. A sentence with an unknown marker or a typed
-- digit goes; `bad` says the number was not one the app worked out.
create function owner_words_run(p_text text, p_nums jsonb)
returns table (words text, bad boolean, removed text[]) language plpgsql immutable set search_path to 'public'
as $$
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
end $$;

-- -----------------------------------------------------------------------------
-- 3. What could be done this week. Every choice comes with its own written
-- words, so the list stands without the AI. nums holds every figure by marker.
-- -----------------------------------------------------------------------------
create function owner_choices_run(p_studio_id uuid, p_now timestamptz)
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
      'steps', jsonb_build_array(jsonb_build_object('page', 'retention', 'text', 'Open Retention and look at the members whose plan is ending.'),
                                 jsonb_build_object('page', 'retention', 'text', 'Open each one, read the message, and send it yourself.')),
      'effort', '30m', 'do_it', jsonb_build_object('kind', 'page', 'page', 'retention'), 'metric', jsonb_build_object('kind', 'renew_buys'))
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

-- A choice may be offered unless it is already open, was done and is still being
-- measured, or was skipped (point 8: 8 weeks, sooner only if the gain doubles
-- and is at least 500 higher; "does not suit us" until cleared).
create function owner_may_offer_run(p_studio_id uuid, p_key text, p_mid int, p_today date)
returns boolean language sql stable security definer set search_path to 'public'
as $$
  select not exists (
    select 1 from owner_actions a where a.studio_id = p_studio_id and a.key = p_key and (
      a.status = 'open'
      or (a.status = 'done' and (a.closed_at > now() - interval '35 days' or (a.measure_before is not null and a.result is null)))
      or (a.status = 'skipped' and a.skip_cleared_at is null and (
            a.skip_reason = 'not_us'
            or (a.skip_until > p_today and not (p_mid is not null and a.gain_high_cents is not null
                  and p_mid >= (a.gain_low_cents + a.gain_high_cents) and p_mid >= (a.gain_low_cents + a.gain_high_cents) / 2 + 50000))))))
$$;

create function owner_action_add_run(p_review owner_reviews, p_choice jsonb, p_title text, p_why text, p_steps jsonb, p_effort text, p_due date, p_words text, p_idea boolean)
returns uuid language plpgsql security definer set search_path to 'public'
as $$
declare v uuid; v_has boolean := not p_idea and p_choice ->> 'high' is not null;
begin
  insert into owner_actions (studio_id, review_id, key, kind, title, why, steps, effort, do_it, words, gain_low_cents, gain_high_cents,
                             confidence, basis, needs_choice, metric, week, due_on)
  values (p_review.studio_id, p_review.id, p_choice ->> 'key', p_choice ->> 'kind', left(p_title, 160), left(p_why, 900), p_steps, p_effort,
          coalesce(p_choice -> 'do_it', '{}'), p_words,
          case when v_has then (p_choice ->> 'low')::int end, case when v_has then (p_choice ->> 'high')::int end,
          case when v_has then p_choice ->> 'confidence' end,
          case when v_has then (p_choice ->> 'behind') || ' ' || (p_choice ->> 'unit') end,
          coalesce((p_choice ->> 'needs_choice')::boolean, false), p_choice -> 'metric', p_review.week, p_due)
  on conflict do nothing returning id into v;
  return v;
end $$;

-- Fills the empty places with written actions: numbered ones by the middle of
-- the range, then ideas; no more than 2 of a kind, 5 in all (points 6 and 9).
create function owner_fill_run(p_review owner_reviews, p_upto int)
returns int language plpgsql security definer set search_path to 'public'
as $$
declare e jsonb; v_open int; n int := 0; v_today date := (p_review.facts ->> 'today')::date; v_nums jsonb := p_review.facts -> 'nums'; t record; w record;
begin
  for e in
    select q.v from jsonb_array_elements(p_review.facts -> 'choices') with ordinality q(v, o)
     order by case when q.v ->> 'high' is null then 2 when coalesce((q.v ->> 'needs_choice')::boolean, false) then 1 else 0 end,
              (coalesce((q.v ->> 'low')::int, 0) + coalesce((q.v ->> 'high')::int, 0)) desc, q.o
  loop
    select count(*) into v_open from owner_actions where studio_id = p_review.studio_id and status = 'open';
    exit when v_open >= least(p_upto, 5);
    continue when (select count(*) from owner_actions where studio_id = p_review.studio_id and status = 'open' and kind = e ->> 'kind') >= 2;
    continue when not owner_may_offer_run(p_review.studio_id, e ->> 'key', ((e ->> 'low')::int + (e ->> 'high')::int) / 2, v_today);
    select * into t from owner_title_run(e ->> 'title', v_nums); select * into w from owner_title_run(e ->> 'why', v_nums);
    if owner_action_add_run(p_review, e, t.words, w.words, e -> 'steps', e ->> 'effort', v_today + case when e ->> 'effort' = '5m' then 4 else 6 end,
                            'written', false) is not null then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- The app's own sentences: markers filled, nothing taken out.
create function owner_title_run(p_text text, p_nums jsonb) returns table (words text) language plpgsql immutable as $$
declare k text; t text := p_text;
begin
  for k in select m[1] from regexp_matches(p_text, '\[([a-z0-9_]+)\]', 'g') m loop t := replace(t, '[' || k || ']', coalesce(p_nums ->> k, '')); end loop;
  return query select t;
end $$;

-- -----------------------------------------------------------------------------
-- 4. Closing, measuring, expiring.
-- -----------------------------------------------------------------------------
create function owner_action_close_run(p_id uuid, p_how text, p_by uuid, p_now timestamptz default now())
returns void language plpgsql security definer set search_path to 'public'
as $$
declare a owner_actions%rowtype; v_tz text; v_mon date;
begin
  select * into a from owner_actions where id = p_id and status = 'open' for update;
  if not found then return; end if;
  select timezone into v_tz from studios where id = a.studio_id;
  v_mon := date_trunc('week', (p_now at time zone v_tz)::date)::date;
  update owner_actions set status = 'done', done_how = p_how, closed_at = p_now, closed_by = p_by,
         measure_before = case when a.metric is null then null
                               else owner_metric_run(a.studio_id, a.metric, owner_weeks_run(a.studio_id, v_mon, -1, 4), p_now) end
   where id = p_id;
end $$;

create function owner_actions_settle_run(p_studio_id uuid, p_now timestamptz default now())
returns void language plpgsql security definer set search_path to 'public'
as $$
declare a owner_actions%rowtype; v_tz text; v_today date; v_by uuid; v_at timestamptz; v_weeks date[]; v_after jsonb; v_change bigint;
begin
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (p_now at time zone v_tz)::date;
  -- Point 19: a move, a sent email, a push and a created code mark themselves done.
  for a in select * from owner_actions where studio_id = p_studio_id and status = 'open' order by created_at, id loop
    v_at := null; v_by := null;
    if a.kind = 'timetable' and a.metric ->> 'kind' = 'slots' then
      select g.created_at, g.actor_user_id into v_at, v_by from audit_logs g
       where g.studio_id = p_studio_id and g.action = 'class_plan.applied' and g.created_at >= a.created_at
         and (g.after #>> '{a,dow}', g.after #>> '{a,hr}', g.after #>> '{a,type_key}', g.after #>> '{b,dow}', g.after #>> '{b,hr}', g.after #>> '{b,type_key}')
           = (a.metric #>> '{a,dow}', a.metric #>> '{a,hr}', a.metric #>> '{a,type_key}', a.metric #>> '{b,dow}', a.metric #>> '{b,hr}', a.metric #>> '{b,type_key}')
       order by g.created_at, g.id limit 1;
    elsif a.do_it ->> 'kind' = 'email' and a.campaign_id is not null then
      select coalesce(c.sent_at, c.updated_at), c.created_by into v_at, v_by from campaigns c where c.id = a.campaign_id and c.status in ('sending', 'sent');
    elsif a.do_it ->> 'kind' = 'push' and a.drafted_at is not null then
      select b.created_at, b.created_by into v_at, v_by from push_broadcasts b
       where b.studio_id = p_studio_id and b.created_at >= a.drafted_at and b.status <> 'cancelled' order by b.created_at, b.id limit 1;
    elsif a.do_it ->> 'kind' = 'code' and a.drafted_at is not null then
      select b.created_at, b.created_by into v_at, v_by from discount_code_batches b
       where b.studio_id = p_studio_id and b.created_at >= a.drafted_at and b.cancelled_at is null and b.created_by is not null order by b.created_at, b.id limit 1;
    end if;
    if v_at is not null then perform owner_action_close_run(a.id, 'auto', v_by, v_at);
    elsif a.week <= date_trunc('week', v_today)::date - 21 then   -- point 9
      update owner_actions set status = 'expired', closed_at = p_now where id = a.id;
    end if;
  end loop;
  -- Decision 149 (7): four usable weeks after the week it was done in.
  for a in select * from owner_actions where studio_id = p_studio_id and status = 'done' and measure_before is not null and result is null order by closed_at, id loop
    v_weeks := owner_weeks_run(p_studio_id, date_trunc('week', (a.closed_at at time zone v_tz)::date)::date + 7, 1, 4);
    continue when coalesce(cardinality(v_weeks), 0) < 4 or v_weeks[4] + 7 > v_today;
    v_after := owner_metric_run(p_studio_id, a.metric, v_weeks, p_now);
    v_change := (v_after ->> 'month_cents')::bigint - (a.measure_before ->> 'month_cents')::bigint;
    update owner_actions set measured_at = p_now, result = jsonb_build_object('before_cents', a.measure_before -> 'month_cents', 'after_cents', v_after -> 'month_cents',
             'change_cents', v_change, 'from', v_after ->> 'from', 'to', v_after ->> 'to', 'n', v_after -> 'n',
             'enough', (v_after ->> 'enough')::boolean and (a.measure_before ->> 'enough')::boolean)
     where id = a.id;
  end loop;
end $$;

-- -----------------------------------------------------------------------------
-- 5. The weekly review. Queued here, sent to the app server signed, read back by
-- the same two-minute job as the sentences.
-- -----------------------------------------------------------------------------
create function owner_review_prompt() returns text language sql immutable as $$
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

create function owner_review_schema() returns jsonb language sql immutable as $$
select '{"type":"object","additionalProperties":false,"required":["summary","actions"],"properties":{
 "summary":{"type":"string"},
 "actions":{"type":"array","items":{"type":"object","additionalProperties":false,
  "required":["ref","kind","title","why","steps","effort","due_in_days","do_it","audience"],"properties":{
   "ref":{"type":"string"},
   "kind":{"type":"string","enum":["timetable","conversion","retention","promo","pricing","coach"]},
   "title":{"type":"string"},"why":{"type":"string"},
   "steps":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["page","text"],"properties":{
     "page":{"type":"string","enum":["growth","retention","campaigns","push","codes","promotions","schedule","posts","plans","members"]},
     "text":{"type":"string"}}}},
   "effort":{"type":"string","enum":["5m","30m","build"]},
   "due_in_days":{"type":"integer","enum":[2,4,6,10,14]},
   "do_it":{"type":"string","enum":["email","push","code","post","page"]},
   "audience":{"type":"string","enum":["everyone","free_only","lapsed","never_booked","unfinished_checkout","expiring","expired"]}}}}}}'::jsonb
$$;

-- What the AI is told: totals, choices, what was skipped and what worked. The
-- assertion at the end of owner_review_start_run keeps people out of it.
create function owner_review_input_run(p_review owner_reviews)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare f jsonb := p_review.facts; v_today date := (f ->> 'today')::date;
begin
  return jsonb_build_object(
    'markers', f -> 'nums',
    'result_of_the_last_weeks', case when (f ->> 'net_cents')::bigint < 0 then 'coach pay was more than class income, so a loss' else 'class income covered coach pay' end,
    'choices', coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('ref', e.v ->> 'key', 'kind', e.v ->> 'kind', 'title', e.v ->> 'title', 'why', e.v ->> 'why',
                  'gain_marker', case when e.v ? 'gain' then '[' || (e.v ->> 'gain') || ']' end, 'confidence', e.v ->> 'confidence',
                  'needs_choice', e.v -> 'needs_choice', 'do_it', e.v #>> '{do_it,kind}')) order by e.o)
                from jsonb_array_elements(f -> 'choices') with ordinality e(v, o)
               where owner_may_offer_run(p_review.studio_id, e.v ->> 'key', ((e.v ->> 'low')::int + (e.v ->> 'high')::int) / 2, v_today)
                  or exists (select 1 from owner_actions a where a.review_id = p_review.id and a.key = e.v ->> 'key' and a.status = 'open' and a.words = 'written')), '[]'),
    'open', coalesce((select jsonb_agg(a.title order by a.created_at, a.id) from owner_actions a
               where a.studio_id = p_review.studio_id and a.status = 'open' and a.review_id is distinct from p_review.id), '[]'),
    'skipped', coalesce((select jsonb_agg(jsonb_build_object('title', a.title, 'reason', coalesce(a.skip_reason, 'not_now')) order by a.closed_at, a.id) from owner_actions a
               where a.studio_id = p_review.studio_id and a.status = 'skipped' and a.skip_cleared_at is null
                 and (a.skip_until > v_today or a.skip_reason = 'not_us')), '[]'),
    'past', coalesce(f -> 'past', '[]'));
end $$;

create function owner_review_send_run(p_id uuid)
returns text language plpgsql security definer set search_path to 'public'
as $$
declare r owner_reviews%rowtype; v_in text; g jsonb; v_body jsonb;
begin
  select * into r from owner_reviews where id = p_id;
  if push_dispatch_key(r.studio_id) is null then
    update owner_reviews set status = 'written', error = 'not_connected', finished_at = now() where id = p_id; return 'not_connected';
  end if;
  v_in := jsonb_pretty(owner_review_input_run(r));
  g := ai_call_begin_run(r.studio_id, 'weekly_review', (length(owner_review_prompt()) + length(v_in) + length(owner_review_schema()::text)) / 2 + 500);
  if not (g ->> 'ok')::boolean then
    update owner_reviews set status = 'written', error = 'ai_cap', finished_at = now() where id = p_id; return 'ai_cap';
  end if;
  v_body := jsonb_build_object('model', g ->> 'model', 'max_tokens', (g ->> 'max_tokens')::int, 'system', owner_review_prompt(),
    -- A second try thinks less, so a slow first answer does not fail twice.
    'output_config', jsonb_build_object('effort', case when r.attempts = 0 then g ->> 'effort' else 'low' end,
                                        'format', jsonb_build_object('type', 'json_schema', 'schema', owner_review_schema())),
    'tools', jsonb_build_array(jsonb_build_object('name', 'studio_numbers',
       'description', 'The studio''s totals, worked out by the app: markers with their figures, the choices for this week, and what was done or skipped before.',
       'input_schema', '{"type":"object","properties":{},"additionalProperties":false}'::jsonb)),
    'tool_choice', jsonb_build_object('type', 'none'),
    'messages', jsonb_build_array(
       jsonb_build_object('role', 'user', 'content', 'Review the studio''s last weeks and write this week''s actions.'),
       jsonb_build_object('role', 'assistant', 'content', jsonb_build_array(jsonb_build_object('type', 'tool_use', 'id', 'toolu_studio_numbers', 'name', 'studio_numbers', 'input', '{}'::jsonb))),
       jsonb_build_object('role', 'user', 'content', jsonb_build_array(jsonb_build_object('type', 'tool_result', 'tool_use_id', 'toolu_studio_numbers', 'content', v_in)))));
  update owner_reviews set attempts = attempts + 1, net_request_id = ai_post_run(r.studio_id, (g ->> 'id')::uuid, 'review', v_body) where id = p_id;
  return 'sent';
end $$;

create function owner_review_start_run(p_studio_id uuid, p_source text, p_by uuid default null, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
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
  select coalesce(sum(z.income_cents), 0) as income, coalesce(sum(z.pay_cents), 0) as pay, coalesce(max(z.n_weeks), 0) as weeks into v_tot
    from class_plan_slots_run(p_studio_id, v_today) z;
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
end $$;

-- The AI's answer, checked line by line.
create function owner_review_apply_run(p_id uuid, p_answer jsonb)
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
      if st.words is not null and s ->> 'page' in ('growth', 'retention', 'campaigns', 'push', 'codes', 'promotions', 'schedule', 'posts', 'plans', 'members') then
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

-- Two titles that say the same thing: half of the longer words shared.
create function owner_alike_run(p_a text, p_b text) returns boolean language sql immutable as $$
  with a as (select distinct w from regexp_split_to_table(lower(p_a), '[^a-z]+') w where length(w) > 3),
       b as (select distinct w from regexp_split_to_table(lower(p_b), '[^a-z]+') w where length(w) > 3)
  select (select count(*) from a join b using (w)) * 2 >= greatest(least((select count(*) from a), (select count(*) from b)), 1)
$$;

-- -----------------------------------------------------------------------------
-- 6. The notes under the Decision 148 charts (Haiku). Finished weeks only.
-- -----------------------------------------------------------------------------
create function owner_chart_facts_run(p_studio_id uuid, p_now timestamptz)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v_tz text; v_cur text; v_at timestamptz; o jsonb; c jsonb; j jsonb := '{}'; w jsonb; q record; f jsonb; v_fmt text; b jsonb;
begin
  select s.timezone, s.currency, coalesce(st.time_format, '24h') into v_tz, v_cur, v_fmt
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  -- As it stood on Sunday night, so the note is true all week.
  v_at := (date_trunc('week', p_now at time zone v_tz) at time zone v_tz) - interval '1 second';
  o := owner_overview_run(p_studio_id, v_at, false); c := class_overview_run(p_studio_id, v_at, false);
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
end $$;

create function owner_notes_prompt() returns text language sql immutable as $$
select 'You write one short note under each chart for the owner of a small fitness studio. The result lists charts; each has markers with the figures of the last finished week, the week before, or the time so far.

For each chart write one or two short, plain sentences on what it shows and why it matters. Never write a number yourself, in digits or words, and no currency or percent sign: write the marker in square brackets, for example [money_income], and the app puts the figure in. Use only markers of that same chart. Compare only what the markers let you compare. Never guess a cause, never give advice, no em dashes, no hype.

What the charts are: money is class income against coach pay in the last week. funnel is people from sign-up to buying again over the last three months. members is active, new and lapsed people in the last week. plans is money received this month by plan. hours is how many weekday hours earn or lose. slots is the class slot that did best and worst over the last four weeks. bookings is bookings a week. ran is classes that ran a week.

Answer with the JSON only.'
$$;

create function owner_notes_send_run(p_id uuid, p_now timestamptz default now())
returns text language plpgsql security definer set search_path to 'public'
as $$
declare r owner_reviews%rowtype; f jsonb; g jsonb; v_schema jsonb;
begin
  select * into r from owner_reviews where id = p_id;
  if push_dispatch_key(r.studio_id) is null then return 'not_connected'; end if;
  f := owner_chart_facts_run(r.studio_id, p_now);
  if f = '{}'::jsonb then return 'nothing'; end if;
  v_schema := jsonb_build_object('type', 'object', 'additionalProperties', false, 'required', jsonb_build_array('notes'), 'properties', jsonb_build_object('notes',
    jsonb_build_object('type', 'array', 'items', jsonb_build_object('type', 'object', 'additionalProperties', false, 'required', jsonb_build_array('chart', 'text'),
      'properties', jsonb_build_object('chart', jsonb_build_object('type', 'string', 'enum', (select jsonb_agg(k order by k) from jsonb_object_keys(f) k)), 'text', jsonb_build_object('type', 'string'))))));
  g := ai_call_begin_run(r.studio_id, 'chart_note', (length(owner_notes_prompt()) + length(f::text) + length(v_schema::text)) / 2 + 300);
  if not (g ->> 'ok')::boolean then update owner_reviews set notes_status = 'failed' where id = p_id; return 'ai_cap'; end if;
  update owner_reviews set notes_status = 'pending', facts = facts || jsonb_build_object('charts', f),
    notes_request_id = ai_post_run(r.studio_id, (g ->> 'id')::uuid, 'review', jsonb_build_object('model', g ->> 'model', 'max_tokens', (g ->> 'max_tokens')::int,
      'system', owner_notes_prompt(), 'output_config', jsonb_build_object('effort', g ->> 'effort', 'format', jsonb_build_object('type', 'json_schema', 'schema', v_schema)),
      'messages', jsonb_build_array(jsonb_build_object('role', 'user', 'content', jsonb_pretty(f))))) where id = p_id;
  return 'sent';
end $$;

create function owner_notes_apply_run(p_id uuid, p_answer jsonb)
returns int language plpgsql security definer set search_path to 'public'
as $$
declare r owner_reviews%rowtype; e jsonb; w record; n int := 0;
begin
  select * into r from owner_reviews where id = p_id;
  delete from owner_chart_notes where studio_id = r.studio_id;
  for e in select q.v from jsonb_array_elements(p_answer -> 'notes') q(v) loop
    continue when not coalesce(r.facts -> 'charts' ? (e ->> 'chart'), false);
    select * into w from owner_words_run(e ->> 'text', r.facts -> 'charts' -> (e ->> 'chart'));
    continue when w.words is null or w.bad;   -- the sentence under the chart stands
    insert into owner_chart_notes (studio_id, chart, week, note) values (r.studio_id, e ->> 'chart', r.week, left(w.words, 500)) on conflict do nothing;
    n := n + 1;
  end loop;
  update owner_reviews set notes_status = 'ready' where id = p_id;
  return n;
end $$;

create function owner_answer_run(p_content text) returns jsonb language plpgsql immutable as $$
declare j jsonb := p_content::jsonb; t text;
begin
  if coalesce(j ->> 'stop_reason', '') in ('max_tokens', 'refusal') then raise exception '%', j ->> 'stop_reason'; end if;
  select c.v ->> 'text' into t from jsonb_array_elements(j -> 'content') with ordinality c(v, o)
   where c.v ->> 'type' = 'text' and c.v ->> 'text' ~ '\{' order by c.o limit 1;
  return substring(t from '\{.*\}')::jsonb;
end $$;

-- Reads answers back. A review that did not come is tried once more, then the
-- written list stands.
create function owner_reviews_collect_run()
returns int language plpgsql security definer set search_path to 'public', 'net'
as $$
declare r owner_reviews%rowtype; a record; v_err text; n int := 0;
begin
  for r in select * from owner_reviews where status = 'pending' or notes_status = 'pending' order by created_at, id loop
    if r.status = 'pending' then
      v_err := null;
      select h.status_code, h.content into a from net._http_response h where h.id = r.net_request_id;
      if found then
        if a.status_code between 200 and 299 then
          begin perform owner_review_apply_run(r.id, owner_answer_run(a.content)); exception when others then v_err := left(sqlerrm, 120); end;
        else v_err := coalesce('http_' || a.status_code, 'no_answer'); end if;
      elsif r.net_request_id is null or r.created_at < now() - interval '10 minutes' * greatest(r.attempts, 1) then v_err := 'no_answer'; end if;
      if v_err is not null then
        if r.attempts < 2 and r.net_request_id is not null then update owner_reviews set error = v_err where id = r.id; perform owner_review_send_run(r.id);
        else update owner_reviews set status = 'written', error = v_err, finished_at = now() where id = r.id; end if;
      end if;
      n := n + 1;
    end if;
    if r.notes_status = 'pending' then
      select h.status_code, h.content into a from net._http_response h where h.id = r.notes_request_id;
      if found then
        begin
          if a.status_code is null or a.status_code not between 200 and 299 then raise exception 'http'; end if;
          perform owner_notes_apply_run(r.id, owner_answer_run(a.content));
        exception when others then update owner_reviews set notes_status = 'failed' where id = r.id; end;
      elsif r.created_at < now() - interval '10 minutes' then update owner_reviews set notes_status = 'failed' where id = r.id; end if;
    end if;
  end loop;
  return n;
end $$;

-- Mondays from 5:00 studio time, before the 7:00 summary. Called by the
-- quarter-hour sentences job, so there is no new schedule.
create function sweep_owner_reviews(p_now timestamptz default now())
returns int language plpgsql security definer set search_path to 'public'
as $$
declare s record; n int := 0;
begin
  if not is_service_context() then raise exception 'the weekly review runs as the backend' using errcode = 'PT403'; end if;
  for s in
    select st.id, (p_now at time zone st.timezone)::date as d from studios st
     where st.status = 'active' and extract(isodow from p_now at time zone st.timezone) = 1 and extract(hour from p_now at time zone st.timezone) >= 5
       and studio_opened_on(st.id) < (p_now at time zone st.timezone)::date
       and not exists (select 1 from owner_reviews r where r.studio_id = st.id and r.source = 'timed' and r.week = (p_now at time zone st.timezone)::date)
     order by st.id
  loop
    begin perform owner_review_start_run(s.id, 'timed', null, p_now); n := n + 1;
    exception when others then raise warning 'weekly review for % failed: %', s.id, sqlerrm; end;
  end loop;
  return n;
end $$;

-- -----------------------------------------------------------------------------
-- 7. The Monday block of the Morning summary. Empty on other days.
-- -----------------------------------------------------------------------------
create function owner_monday_block_run(p_studio_id uuid, p_today date)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v_cur text; v_lines text[] := '{}'; v_res text[] := '{}'; a record; i int := 0; w jsonb; v_net bigint; v_tz text;
        esc text; t text; h text;
begin
  if extract(isodow from p_today) <> 1 then return jsonb_build_object('actions_text', '', 'actions_html', ''); end if;
  select currency, timezone into v_cur, v_tz from studios where id = p_studio_id;
  for a in select * from owner_actions where studio_id = p_studio_id and status = 'open'
            order by (gain_high_cents is null), (coalesce(gain_low_cents, 0) + coalesce(gain_high_cents, 0)) desc, due_on, created_at, id limit 3 loop
    i := i + 1;
    v_lines := v_lines || (i || '. ' || a.title || case when a.gain_high_cents is not null then ' (' || owner_gain_text(a.gain_low_cents, a.gain_high_cents, v_cur) || ', ' || a.confidence || ' confidence)' else ' (an idea)' end);
  end loop;
  select z.v into w from jsonb_array_elements(coalesce(owner_overview_run(p_studio_id, (p_today::timestamp at time zone v_tz) - interval '1 second', false) -> 'weeks', '[]')) z(v)
   where (z.v ->> 'week')::date = p_today - 7;
  if w is not null then
    v_net := (w ->> 'income_cents')::bigint - (w ->> 'pay_cents')::bigint;
    v_res := v_res || ('Classes brought in ' || fmt_money((w ->> 'income_cents')::int, v_cur) || ' and coaches cost ' || fmt_money((w ->> 'pay_cents')::int, v_cur)
      || ', a ' || case when v_net < 0 then 'loss' else 'profit' end || ' of ' || fmt_money(abs(v_net)::int, v_cur) || '. New people: ' || (w ->> 'new') || '.');
  end if;
  for a in select * from owner_actions where studio_id = p_studio_id and status = 'done' and measured_at >= ((p_today - 7)::timestamp at time zone v_tz) order by measured_at, id limit 3 loop
    v_res := v_res || (a.title || ': ' || case when not (a.result ->> 'enough')::boolean then 'too few to tell.'
      else 'changed by ' || case when (a.result ->> 'change_cents')::bigint < 0 then 'minus ' else '' end || fmt_money(abs((a.result ->> 'change_cents')::bigint)::int, v_cur) || ' a month'
           || coalesce(', against a predicted ' || owner_gain_text(a.gain_low_cents, a.gain_high_cents, v_cur), '') || '.' end);
  end loop;
  if cardinality(v_lines) = 0 and cardinality(v_res) = 0 then return jsonb_build_object('actions_text', '', 'actions_html', ''); end if;
  t := ''; h := '';
  if cardinality(v_lines) > 0 then
    t := E'This week''s actions\n' || array_to_string(v_lines, E'\n');
    h := '<p>This week''s actions</p>' || E'\n<p>' || replace(replace(replace(array_to_string(v_lines, E'\n'), '&', '&amp;'), '<', '&lt;'), E'\n', '<br>') || E'</p>\n';
  end if;
  if cardinality(v_res) > 0 then
    t := t || case when t = '' then '' else E'\n\n' end || E'Last week''s results\n' || array_to_string(v_res, E'\n');
    h := h || '<p>Last week''s results</p>' || E'\n<p>' || replace(replace(replace(array_to_string(v_res, E'\n'), '&', '&amp;'), '<', '&lt;'), E'\n', '<br>') || E'</p>\n';
  end if;
  return jsonb_build_object('actions_text', t, 'actions_html', h);
end $$;

-- -----------------------------------------------------------------------------
-- 8. What the screens call. Owners and managers only.
-- -----------------------------------------------------------------------------
create function owner_actions_list(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare r owner_reviews%rowtype; v_tz text; v_cur text; v_today date; v_weeks date[]; v_base bigint; v_low bigint; v_high bigint; o jsonb;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then raise exception 'the action list is for owners and managers' using errcode = 'PT403'; end if;
  select timezone, currency into v_tz, v_cur from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;
  perform owner_actions_settle_run(p_studio_id);
  select * into r from owner_reviews where studio_id = p_studio_id order by created_at desc, id limit 1;
  -- "Nothing changes" is the average of the last 4 full weeks (point 16).
  v_weeks := owner_weeks_run(p_studio_id, date_trunc('week', v_today)::date, -1, 4);
  o := owner_overview_run(p_studio_id, now(), false);
  select round(avg((z.v ->> 'income_cents')::bigint - (z.v ->> 'pay_cents')::bigint) * 52 / 12) into v_base
    from jsonb_array_elements(coalesce(o -> 'weeks', '[]')) z(v) where (z.v ->> 'week')::date = any (coalesce(v_weeks, '{}'));
  select coalesce(sum(gain_low_cents), 0), coalesce(sum(gain_high_cents), 0) into v_low, v_high
    from owner_actions where studio_id = p_studio_id and status = 'open' and gain_high_cents is not null and not needs_choice;
  return jsonb_build_object('currency', v_cur, 'today', v_today,
    'review', case when r.id is null then null else jsonb_build_object('status', r.status, 'at', r.created_at, 'week', r.week, 'summary', r.summary,
                'why_written', case when r.status = 'written' then r.error end) end,
    'can_refresh', r.status is distinct from 'pending' and not exists (select 1 from owner_reviews where studio_id = p_studio_id and source = 'asked' and asked_on = v_today),
    'actions', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'title', a.title, 'why', a.why, 'steps', a.steps, 'effort', a.effort,
                 'do_it', a.do_it, 'words', a.words, 'low_cents', a.gain_low_cents, 'high_cents', a.gain_high_cents, 'confidence', a.confidence, 'basis', a.basis,
                 'needs_choice', a.needs_choice, 'due_on', a.due_on, 'late', a.due_on < v_today, 'carried', a.week < date_trunc('week', v_today)::date, 'drafted', a.drafted_at is not null,
                 'campaign_id', a.campaign_id)
               order by (a.gain_high_cents is null), (coalesce(a.gain_low_cents, 0) + coalesce(a.gain_high_cents, 0)) desc, a.due_on, a.created_at, a.id)
             from owner_actions a where a.studio_id = p_studio_id and a.status = 'open'), '[]'),
    'projection', case when v_base is null then null else jsonb_build_object('base_cents', v_base, 'low_cents', v_low, 'high_cents', v_high,
                    'months', (select jsonb_agg(to_char(date_trunc('month', v_today) + make_interval(months => g), 'YYYY-MM-DD') order by g) from generate_series(1, 3) g)) end,
    'done', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'closed_on', (a.closed_at at time zone v_tz)::date, 'how', a.done_how,
                 'low_cents', a.gain_low_cents, 'high_cents', a.gain_high_cents, 'result', a.result,
                 'check_on', case when a.measure_before is not null and a.result is null
                   then (owner_weeks_run(p_studio_id, date_trunc('week', (a.closed_at at time zone v_tz)::date)::date + 7, 1, 4))[4] + 7 end) order by a.closed_at desc, a.id)
             from (select * from owner_actions where studio_id = p_studio_id and status = 'done' order by closed_at desc, id limit 10) a), '[]'),
    'never', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title) order by a.closed_at desc, a.id)
             from owner_actions a where a.studio_id = p_studio_id and a.status = 'skipped' and a.skip_reason = 'not_us' and a.skip_cleared_at is null), '[]'));
end $$;

create function owner_action_set(p_id uuid, p_to text, p_reason text default null)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare a owner_actions%rowtype; v_today date;
begin
  select * into a from owner_actions where id = p_id;
  if a.id is null or not coalesce(is_manager_up(a.studio_id), false) then raise exception 'That action is not here any more.' using errcode = 'PT404'; end if;
  if p_to not in ('done', 'skip', 'clear') or (p_reason is not null and p_reason not in ('not_now', 'tried', 'not_us')) then
    raise exception 'unknown choice' using errcode = 'PT400'; end if;
  v_today := studio_today(a.studio_id);
  if p_to = 'clear' then
    update owner_actions set skip_cleared_at = now() where id = p_id and status = 'skipped' and skip_cleared_at is null;
  elsif a.status <> 'open' then raise exception 'That action has already been closed. Refresh the page.' using errcode = 'PT409';
  elsif p_to = 'done' then perform owner_action_close_run(p_id, 'staff', auth.uid());
  else
    update owner_actions set status = 'skipped', skip_reason = p_reason, skip_until = v_today + 56, closed_at = now(), closed_by = auth.uid() where id = p_id and status = 'open';
  end if;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (a.studio_id, auth.uid(), 'owner_action.' || p_to, 'owner_actions', p_id, jsonb_build_object('status', a.status),
          jsonb_build_object('title', a.title, 'reason', p_reason));
  return jsonb_build_object('ok', true);
end $$;

create function owner_review_refresh(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then raise exception 'the weekly review is for owners and managers' using errcode = 'PT403'; end if;
  if exists (select 1 from owner_reviews where studio_id = p_studio_id and status = 'pending') then return jsonb_build_object('ok', false, 'reason', 'running'); end if;
  return owner_review_start_run(p_studio_id, 'asked', auth.uid());
end $$;

-- One action, for the page its button opens.
create function owner_action_get(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare a owner_actions%rowtype;
begin
  select * into a from owner_actions where id = p_id;
  if a.id is null or not coalesce(is_manager_up(a.studio_id), false) then return null; end if;
  return jsonb_build_object('id', a.id, 'studio_id', a.studio_id, 'status', a.status, 'kind', a.kind, 'title', a.title, 'why', a.why, 'do_it', a.do_it, 'draft', a.draft, 'campaign_id', a.campaign_id);
end $$;

create function owner_action_drafted(p_id uuid, p_draft jsonb, p_campaign_id uuid default null)
returns void language plpgsql security definer set search_path to 'public'
as $$
declare a owner_actions%rowtype;
begin
  select * into a from owner_actions where id = p_id;
  if a.id is null or not coalesce(is_manager_up(a.studio_id), false) then raise exception 'That action is not here any more.' using errcode = 'PT404'; end if;
  if p_campaign_id is not null and not exists (select 1 from campaigns where id = p_campaign_id and studio_id = a.studio_id) then
    raise exception 'That draft belongs to another studio.' using errcode = 'PT403'; end if;
  if length(p_draft::text) > 8000 then raise exception 'too long' using errcode = 'PT400'; end if;
  update owner_actions set draft = p_draft, drafted_at = coalesce(drafted_at, now()), campaign_id = coalesce(p_campaign_id, campaign_id) where id = p_id and status = 'open';
end $$;

create function owner_chart_notes_list(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then raise exception 'the charts are for owners and managers' using errcode = 'PT403'; end if;
  return coalesce((select jsonb_object_agg(n.chart, n.note) from owner_chart_notes n
                    where n.studio_id = p_studio_id and n.week = date_trunc('week', studio_today(p_studio_id))::date), '{}');
end $$;

-- -----------------------------------------------------------------------------
-- 9. Re-issued.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ai_may_call_run(p_studio_id uuid, p_feature text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(case p_feature
    when 'brand_kit'       then is_manager_up(p_studio_id)
    when 'action_draft'    then is_manager_up(p_studio_id)  -- Decision 149 (3)
    when 'post_edit'       then is_desk_up(p_studio_id)
    when 'retention_draft' then retention_can_act(p_studio_id)
    else false end, false)
$function$
;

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

  -- Decision 149 (point 20): the weekly review replaces the Decision 147 summary.
  -- Mondays from 5:00 studio time.
  begin
    n_queued := n_queued + sweep_owner_reviews();
  exception when others then
    raise warning 'weekly reviews failed: %', sqlerrm;
  end;

  return jsonb_build_object('studios', n_studios, 'queued', n_queued);
end $function$
;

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

  -- Decision 150 (2): the cost of every timed call, whatever its answer is worth.
  perform ai_usage_collect_run();
  -- Decision 149 (1): the weekly review and the chart notes come back the same way.
  begin
    perform owner_reviews_collect_run();
  exception when others then
    raise warning 'weekly review answers failed: %', sqlerrm;
  end;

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
end $function$
;

CREATE OR REPLACE FUNCTION public.sweep_daily_money_checks()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; v_owner uuid; v_chk jsonb; v_sent int := 0; v_today date; v_origin text;
  -- Decision 138: today's classes and the attention lines for the morning summary.
  v_day jsonb; v_first text; v_att_txt text; v_att_html text;
  -- Decision 138 (l): what is decided later today.
  v_dec jsonb;
  -- Decision 149 (5): this week's actions, Mondays only.
  v_act jsonb;
begin
  if not is_service_context() then
    raise exception 'the daily check sweep runs as the backend' using errcode = 'PT403';
  end if;
  v_origin := coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com');

  for s in
    select st.id, st.timezone from studios st
     join studio_settings ss on ss.studio_id = st.id
    where st.status = 'active' and coalesce(ss.daily_check_enabled, true)
      and (now() at time zone st.timezone)::time >= time '07:00'
  loop
    v_today := (now() at time zone s.timezone)::date;
    select ss.user_id into v_owner from studio_staff ss
     where ss.studio_id = s.id and ss.role = 'owner' and ss.status = 'active'
     order by ss.created_at limit 1;
    if v_owner is null then continue; end if;

    v_chk := daily_money_check(s.id);
    -- Decision 138 (b) to (f): the day's schedule, the owner's first name, and
    -- only the check items that found something (the existing item lines).
    v_day := owner_today_block_run(s.id, v_today);
    v_dec := owner_deciding_block_run(s.id, now());
    begin
      v_act := owner_monday_block_run(s.id, v_today);
    exception when others then
      raise warning 'actions block for % failed: %', s.id, sqlerrm; v_act := null;
    end;
    select coalesce(nullif(split_part(btrim(coalesce(pr.full_name, '')), ' ', 1), ''), 'there') into v_first
      from profiles pr where pr.id = v_owner;
    if coalesce((v_chk ->> 'n')::int, 0) = 0 then
      v_att_txt := 'Nothing needs your attention.';
      v_att_html := '<p>Nothing needs your attention.</p>';
    else
      select string_agg(x, E'\n' order by i),
             '<p>' || string_agg(replace(replace(replace(x, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '<br>' order by i) || '</p>'
        into v_att_txt, v_att_html
        from jsonb_array_elements_text(v_chk -> 'items') with ordinality a(x, i);
    end if;
    if queue_shift_notice(s.id, v_owner, 'owner_daily_check',
         jsonb_build_object(
           'count_label', v_chk->>'count_label',
           'items_html',  v_chk->>'items_html',
           'items_text',  v_chk->>'items_text',
           'dashboard_url', v_origin || '/')
         -- Decision 138: the morning summary's tokens.
         || jsonb_build_object(
           'first_name', coalesce(v_first, 'there'),
           'n_classes', coalesce((v_day ->> 'n_classes')::int, 0),
           'n_booked', coalesce((v_day ->> 'n_booked')::int, 0),
           'day_counts', coalesce(v_day ->> 'day_counts', 'no classes'),
           'schedule_text', coalesce(v_day ->> 'schedule_text', 'There are no classes on the schedule today.'),
           'schedule_html', coalesce(v_day ->> 'schedule_html', '<p>There are no classes on the schedule today.</p>'),
           'schedule_table_html', coalesce(v_day ->> 'schedule_html', '<p>There are no classes on the schedule today.</p>'),
           'attention_text', v_att_txt,
           'attention_html', v_att_html)
         -- Decision 138 (l): the deciding section, empty when there is none.
         || jsonb_build_object(
           'deciding_text', coalesce(v_dec ->> 'deciding_text', ''),
           'deciding_html', coalesce(v_dec ->> 'deciding_html', ''))
         -- Decision 149 (5): empty on every day but Monday.
         || jsonb_build_object(
           'actions_text', coalesce(v_act ->> 'actions_text', ''),
           'actions_html', coalesce(v_act ->> 'actions_html', '')),
         'owner_daily_check:' || s.id || ':' || to_char(v_today, 'YYYYMMDD')) is not null then
      v_sent := v_sent + 1;
    end if;
  end loop;
  return jsonb_build_object('emailed', v_sent);
end $function$
;

CREATE OR REPLACE FUNCTION public.template_sample_context(p_studio_id uuid, p_to_email text, p_first_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  s studios%rowtype; st studio_settings%rowtype; v_tz text; v_fmt text;
  v_plan membership_plans%rowtype; o record; v_when text; v_offer_ends text;
  v_n3 text; v_n3line text; v_n3html text; v_links text;
  v_clist text; v_roster text; v_roster_html text; v_li text;
  v_fee text;
  -- Decision 80 (g): the creator emails' sample values.
  cc creator_campaigns%rowtype; v_cthis date; v_cnext date; v_csel date; v_cday date;
  v_csess timestamptz; v_cline text; v_cnote text; v_creator jsonb;
  -- Decision 138 (j): the morning summary's sample schedule, HTML part.
  v_sample_html text;
begin
  select * into s from studios where id = p_studio_id;
  select * into st from studio_settings where studio_id = p_studio_id;
  v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
  v_fee := fmt_money(coalesce(nullif(st.free_first_reservation_fee_cents, 0), 15000), s.currency);

  select o2.id, coalesce(ct.name, o2.name, 'a class') as cname, o2.starts_at,
         rm.name as room, split_part(coalesce(i.display_name, ''), ' ', 1) as instr
    into o
    from class_occurrences o2
    left join class_types ct on ct.id = o2.class_type_id
    left join rooms rm on rm.id = o2.room_id
    left join instructors i on i.id = o2.instructor_id
   where o2.studio_id = p_studio_id and o2.status = 'scheduled' and o2.starts_at > now()
   order by o2.starts_at limit 1;

  if st.intro_offer_plan_id is not null then
    select * into v_plan from membership_plans where id = st.intro_offer_plan_id;
  end if;
  if v_plan.id is null then
    select * into v_plan from membership_plans
     where studio_id = p_studio_id and status = 'active' order by sort_order limit 1;
  end if;

  v_when := case when o.starts_at is not null
    then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') || ' at ' || fmt_clock(o.starts_at, v_tz, v_fmt)
    else '' end;
  v_offer_ends := to_char((now() + interval '14 days') at time zone v_tz, 'FMDD Mon YYYY');

  with s3(nm, ts) as (
    values
      ('Reformer Flow', ((((now() at time zone v_tz)::date + 1) + time '07:00') at time zone v_tz)),
      ('Barre',         ((((now() at time zone v_tz)::date + 2) + time '18:00') at time zone v_tz)),
      ('Mat Pilates',   ((((now() at time zone v_tz)::date + 3) + time '09:00') at time zone v_tz))
  )
  select
    string_agg(to_char(ts at time zone v_tz, 'FMDy ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm, '; ' order by ts),
    string_agg('<a href="' || member_portal_url(p_studio_id, '/book') || '">'
               || to_char(ts at time zone v_tz, 'FMDy ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm || '</a>', ', ' order by ts),
    string_agg(to_char(ts at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm, E'\n' order by ts),
    string_agg('<li>' || to_char(ts at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm || '</li>', '' order by ts)
    into v_n3, v_links, v_roster, v_li
    from s3;
  v_clist := v_roster;
  v_roster_html := '<ul style="margin:0;padding-left:20px">' || v_li || '</ul>';
  v_n3line := ' Here are the next ones with space: ' || v_n3 || '.';
  v_n3html := '<p>Here are the next ones with space: ' || v_links || '.</p>';

  -- Decision 80 (g): every token the eleven creator emails use, from the
  -- studio's open campaign when there is one (worked out the way creator_invite
  -- and creator_confirm_winners do), plain placeholders otherwise. Merged FIRST,
  -- so a key the other templates already fill (month, time, book_url) keeps
  -- its existing value.
  select * into cc from creator_campaigns
   where studio_id = p_studio_id and status = 'open' order by created_at desc limit 1;
  v_cday  := studio_today(p_studio_id);
  v_cthis := date_trunc('month', v_cday::timestamp)::date;
  v_cnext := (v_cthis + interval '1 month')::date;
  v_csel  := v_cnext + (coalesce(cc.selection_day, 5) - 1);
  v_csess := ((v_cday + 3) + time '10:00') at time zone v_tz;
  v_cline := case when cc.id is not null then creator_not_selected_line_run(cc.id) end;
  v_cnote := E'Could you add the feed post link too? The Reel link is in already.\n\nThank you!';
  v_creator := jsonb_build_object(
    'campaign_name', coalesce(cc.name, 'Creator Collab'),
    'cap', coalesce(cc.monthly_cap, 24)::text,
    'winners', coalesce(cc.winners_per_round, 3)::text,
    -- Audit wording fixes, 7 Dec (2) and (4): the new creator tokens for a test send.
    'winners_words', creator_winners_words(cc.winners_per_round),
    'deliverables_words', creator_deliverables_words(cc.deliverables),
    'waiting_line', 'We''re waiting for a few more creators to join and will confirm by '
                    || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                    || '. If it does not fill in time, your free class stays yours and you can pick another session straight away.',
    'posting_days', coalesce(cc.posting_days, 7)::text,
    'prize_classes', coalesce(cc.prize_classes, 10)::text,
    'prize_validity_days', coalesce(cc.prize_validity_days, 30)::text,
    'rights', coalesce(nullif(cc.rights_text, ''),
      'Your posts carry Instagram''s paid partnership or collab label. ' || s.name
      || ' may reshare them with credit to you. We read your post''s public numbers (views, likes, comments, shares and reposts) and rank the round automatically by them.'),
    'invite_url', member_portal_url(p_studio_id, '/creator/sample'),
    -- Decision 134 (g): the new-person line (the sign-in paragraph) as the sample.
    'account_line', 'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed. You can set a password afterwards so you never need the link again.',
    'creator_url', member_portal_url(p_studio_id, '/creator'),
    'book_url', member_portal_url(p_studio_id, '/book'),
    'month', to_char(v_cthis, 'FMMonth'),
    'next_month', to_char(v_cnext, 'FMMonth'),
    'round_month', to_char(v_cthis, 'FMMonth'),
    'selection_date', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'selection_day', to_char(make_date(2000, 1, coalesce(cc.selection_day, 5)), 'FMDDth'),
    'next_selection', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'date', to_char(v_csess at time zone v_tz, 'FMDay FMDD FMMonth'),
    'cutoff', fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
              || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth'),
    'due_when', 'on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    -- Decision 134 (l) part 8.
    'due_phrase', 'is due on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due_phrase', 'are due on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due', to_char(v_cday + 7, 'FMDay FMDD FMMonth'),
    'deliverables_line', creator_deliverables_line(coalesce(cc.deliverables, array['reel', 'feed_post'])),
    'step_name', 'post',
    -- Decision 134 (o).
    'insights_text', '',  -- Decision 134 (p) amended: nothing asks for insights
    'insights_html', '',  -- Decision 134 (p) amended: nothing asks for insights
    'fix_note_text', v_cnote,
    'fix_note_html', message_paragraphs_html(v_cnote),
    'not_selected_line', case when v_cline is null then '' else v_cline || E'\n\n' end,
    'not_selected_html', case when v_cline is null then '' else '<p>' || v_cline || '</p>' end,
    -- Step 53 (134 (c) note): the Intro Offer line and button, from the plan.
    'intro_offer_line', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_line',
    'intro_offer_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_html',
    'intro_offer_button', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button',
    'intro_offer_button_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button_html',
    'valid_until', to_char(v_cday + coalesce(cc.prize_validity_days, 30), 'FMDay FMDD FMMonth'),
    'note_text', 'The Reels for your last two visits did not come in, so we have ended the prize early.',
    -- Decision 134 (j): the creator reminder and confirmation sample tokens.
    'when_word', 'tomorrow',
    'with_coach', coalesce(' with ' || (select nullif(split_part(btrim(i.display_name), ' ', 1), '')
                                          from instructors i where i.studio_id = p_studio_id and i.status = 'active'
                                         order by i.display_name limit 1), ''),
    -- Decision 136: the studio's own address, as the creator reminder prints it.
    'address_line', coalesce(' The studio is at ' || (select location_address_line(l.id) from locations l
                                                      where l.studio_id = p_studio_id and l.status = 'active'
                                                      order by l.is_primary desc, l.created_at limit 1) || '.', ''),
    'confirm_line', ' We''ll confirm by ' || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth') || '.',
    'cancel_line', 'Cancel by ' || fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
                   || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                   || ' on your creator page if you cannot make it. After that, or if you do not come, '
                   || 'your free creator class is used and cannot be rebooked.');

  -- Decision 138 (j): the sample schedule's HTML part, built once.
  v_sample_html := '<p>' || fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked<br>'
                || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || '<br>'
                || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session</p>';

  return v_creator || jsonb_build_object(
    'to_email', p_to_email,
    'first_name', p_first_name,
    'studio_name', s.name,
    'class_name', coalesce(o.cname, 'a class'),
    'occurrence_id', o.id,
    'when', v_when,
    'where_line', case when nullif(o.room, '') is not null then ', in ' || o.room else '' end,
    'when_short', 'tomorrow',
    'when_time', case when o.starts_at is not null then fmt_clock(o.starts_at, v_tz, v_fmt) else '' end,
    'day', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth') else 'Monday 9 November' end,
    'time', case when o.starts_at is not null then fmt_clock(o.starts_at, v_tz, v_fmt) else '' end,
    'deadline_short', case when o.starts_at is not null then fmt_clock(o.starts_at - interval '12 hours', v_tz, v_fmt) || ' ' || to_char((o.starts_at - interval '12 hours') at time zone v_tz, 'FMDy') else 'the evening before' end,
    'cancel_deadline', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') else 'the day before' end,
    'manage_link', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'book_url', member_portal_url(p_studio_id, '/book'),
    'schedule_url', member_portal_url(p_studio_id, '/book'),
    'offer_plan_name', coalesce(v_plan.name, 'a membership'),
    'offer_detail', coalesce(plan_card_detail(v_plan.id), ''),
    'offer_price', case when v_plan.id is not null then fmt_money(v_plan.price_cents, v_plan.currency) else '' end,
    'offer_ends', v_offer_ends, 'offer_plan_id', v_plan.id,
    'offer_line', first_class_offer_line_run(p_studio_id),
    'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/preview'),
    'buy_url', case when v_plan.id is not null then member_portal_url(p_studio_id, '/buy/' || v_plan.id::text) else member_portal_url(p_studio_id, '/account/plan') end,
    'plan_name', coalesce(v_plan.name, 'your plan'),
    'credits', '3', 'credits_left', '3',
    'expires_on', v_offer_ends, 'ends_on', v_offer_ends,
    'renew_url', case when v_plan.id is not null then member_portal_url(p_studio_id, '/buy/' || v_plan.id::text) else member_portal_url(p_studio_id, '/account/plan') end,
    'last_class', coalesce(o.cname, 'your class'),
    'last_class_date', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDD Mon') else '' end,
    'instructor_first', coalesce(nullif(o.instr, ''), 'your instructor'),
    'instructor_first_name', coalesce(nullif(o.instr, ''), 'your instructor'),
    'days_since', '10',
    'product', 'Grip socks', 'quantity', '1')
  || jsonb_build_object(
    'instructor_name', p_first_name,
    'href', instructor_portal_url(p_studio_id, '/instructor/schedule'),
    'schedule_link', instructor_portal_url(p_studio_id, '/instructor/schedule'),
    'booked_line', '3 booked',
    'count', '3',
    'plural', 's',
    'month', to_char(now() at time zone v_tz, 'FMMonth'),
    'period', 'this period',
    'due_on', to_char((now() + interval '3 days') at time zone v_tz, 'FMDay FMDD Mon'),
    'due_wording', 'soon',
    -- Decision 140 part 2: the reworded availability reminder's tokens.
    'due_date', to_char((now() + interval '3 days') at time zone v_tz, 'FMDD FMMonth'),
    'availability_url', instructor_portal_url(p_studio_id, '/instructor/availability'),
    'hours', '12',
    'amount', fmt_money(90000, s.currency),
    'old_when', case when o.starts_at is not null
                     then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock(o.starts_at, v_tz, v_fmt)
                     else 'Monday 9 November, 07:00' end,
    'cancelled_count', '1',
    'booked', '4',
    'capacity', '8',
    'reason', 'cancelled by the studio',
    'claim_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')))
  || jsonb_build_object(
    'next_three', v_n3,
    'next_three_line', v_n3line,
    'next_three_html', v_n3html,
    'class_list', v_clist,
    'roster', v_roster,
    'roster_html', v_roster_html)
  || jsonb_build_object(
    'staff_first_name', p_first_name,
    'member_name', coalesce(nullif(p_first_name, ''), 'A member'),
    'message', 'Hi, could I move my Saturday class to Sunday?',
    'message_html', 'Hi, could I move my Saturday class to Sunday?',
    'messages_url', member_portal_url(p_studio_id, '/messages'),
    'reply_url', coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com') || '/messages')
  || jsonb_build_object(
    'old_class_name', coalesce(o.cname, 'a class'),
    'bookings_url', member_portal_url(p_studio_id, '/'))
  || jsonb_build_object(
    'class_name', coalesce(o.cname, 'a class'),
    'day', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth'),
    'n_more', 2,
    'cutoff_time', coalesce(v_when, 'the cut-off'),
    'class_list_core', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0"><tr><td style="border:1px solid #E7E5E4;border-radius:8px;padding:16px"><div style="font-size:16px;font-weight:600;color:#14170E">' || coalesce(o.cname, 'a class') || '</div><div style="font-size:14px;color:#57534E;margin-top:4px">' || coalesce(v_when, 'soon') || '</div><div style="font-size:13px;color:#78716C;margin-top:2px">3 in already · 4 spots left</div><table role="presentation" style="margin-top:12px"><tr><td style="border-radius:6px;background:{accent}"><a href="#" style="display:inline-block;padding:10px 20px;color:{accent_on};text-decoration:none;font-weight:600;border-radius:6px">Move me to this class</a></td></tr></table></td></tr></table>',
    'class_list_core_text', '- ' || coalesce(o.cname, 'a class') || ' · ' || coalesce(v_when, 'soon') || ' (3 in already, 4 spots left)')
  || jsonb_build_object(
    'n_running', 2, 'n_cancelled', 1,
    'pay_line', 'You''re paid on who''s checked in.',
    'going_ahead', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse"><tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Running</td></tr><tr><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Time</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Class</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Booked</th></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '07:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Reformer Flow</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">4 of 6</td></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '18:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Barre</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">5 of 8</td></tr></table>',
    'going_ahead_text', 'Running' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '07:00') at time zone v_tz, v_tz, v_fmt) || '  Reformer Flow  4 of 6' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '18:00') at time zone v_tz, v_tz, v_fmt) || '  Barre  5 of 8',
    'cancelled', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse"><tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Cancelled, not enough bookings</td></tr><tr><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Time</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Class</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Booked</th></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '09:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Mat Pilates</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">1 of 3 needed</td></tr></table>',
    'cancelled_text', 'Cancelled, not enough bookings' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '09:00') at time zone v_tz, v_tz, v_fmt) || '  Mat Pilates  1 of 3 needed')
  -- Decision 103: reservation tokens.
  || jsonb_build_object(
    'fee', v_fee,
    'from_date', to_char(now() at time zone v_tz, 'FMDD Mon'),
    'deadline', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') else 'the day before' end,
    'plans_url', member_portal_url(p_studio_id, '/account/plan'),
    'pay_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'cancel_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'reservation_line', '',
    'reservation_html', '')
  -- Decision 103a: closure sample tokens so the Templates preview fills them.
  || jsonb_build_object(
    'from', to_char(now() at time zone v_tz, 'FMDy FMDD FMMon'),
    'to', to_char((now() + interval '2 days') at time zone v_tz, 'FMDy FMDD FMMon'),
    'resume_date', to_char((now() + interval '7 days') at time zone v_tz, 'FMDay FMDD FMMonth YYYY'),
    'notice', 'We are closed for renovations.',
    'class_list_html', closure_card_html('Reformer Flow', v_clist),
    'schedule_url', instructor_portal_url(p_studio_id, '/instructor/schedule'))
  -- Housekeeping: refund + credited-back tokens so those previews render clean.
  || jsonb_build_object(
    'method', 'GCash', 'reference', 'rfd-sample-0001',
    'plan_link', member_portal_url(p_studio_id, '/account/plan'), 'button', '')
  -- Step 11: the roster table rows and a two-paragraph sample message.
  || jsonb_build_object(
    'roster_rows', jsonb_build_array(
      jsonb_build_object('day', 'Mon 7 Dec', 'time', fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt), 'class', 'Reformer Flow'),
      jsonb_build_object('day', 'Wed 9 Dec', 'time', fmt_clock(timestamptz '2026-12-09 18:00+00', 'UTC', v_fmt), 'class', 'Reformer Sculpt')),
    'message', E'Hi! Just a reminder about tomorrow.\n\nBring grip socks and water.\nSee you there!',
    'message_html', 'Hi! Just a reminder about tomorrow.<br><br>Bring grip socks and water.<br>See you there!')
  -- Decision 111 (b): what came back, for the class_cancelled preview.
  || jsonb_build_object('returned_line', 'Your class credit is back on your account.')
  -- Decision 121: plan confirmation and studio credit sample tokens.
  || jsonb_build_object(
    'plan_status', 'ready 🎀', 'credits_line', '10 classes',
    'valid_line', 'Valid from 28 Nov 2026 to 27 Jan 2027',
    'starts_on', '28 Nov 2026', 'expires_on', '27 Jan 2027', 'renews_on', '',
    'paid_line', 'Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)',
    'receipt_url', member_portal_url(p_studio_id, '/purchases?tab=payments'),
    'name', 'Mari', 'balance', '₱500',
    'note_line', 'A thank-you for your patience.',
    'note_html', '<p>A thank-you for your patience.</p>')
  -- Decision 121 (a): the Barkada line, empty for every other plan.
  || jsonb_build_object('group_line', '', 'group_html', '')
  -- Decision 125 and 123 (b): the website message and the alarm sample tokens.
  || jsonb_build_object(
    'email', 'mari@example.com', 'phone', '+63 917 123 4567',
    'page_url', 'https://www.example.com/schedule',
    'problem', 'it took 3.1 seconds to load', 'since', '9:30 AM')
  -- Decision 138 (j): the morning summary's sample, with a flex class still
  -- short of its minimum and a creator session.
  || jsonb_build_object(
    'n_classes', 3, 'n_booked', 7, 'day_counts', '3 classes, 7 booked',
    'schedule_text', fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked' || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                  || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session',
    'schedule_html', v_sample_html, 'schedule_table_html', v_sample_html,
    'attention_text', 'Mari Santos: has an active plan but is still marked lead',
    'attention_html', '<p>Mari Santos: has an active plan but is still marked lead</p>',
    'dashboard_url', coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com') || '/')
  -- Decision 138 (l): two classes deciding tonight at 8:00 PM (or 20:00).
  || jsonb_build_object(
    'deciding_text', 'Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more' || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ben · 0/6 booked · needs 2 more',
    'deciding_html', '<p>Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'</p>\n<p>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more<br>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || E' Reformer Flow · Ben · 0/6 booked · needs 2 more</p>\n')
  -- Decision 149 (5): the Monday block.
  || jsonb_build_object(
    'actions_text', E'This week''s actions\n1. Invite first-timers back to buy (₱500 to ₱1,800 a month, medium confidence)\n2. Show the quieter classes on Instagram (an idea)',
    'actions_html', E'<p>This week''s actions</p>\n<p>1. Invite first-timers back to buy (₱500 to ₱1,800 a month, medium confidence)<br>2. Show the quieter classes on Instagram (an idea)</p>\n');
end $function$
;

update notification_templates
   set text_body = replace(text_body, E'{deciding_text}\n\nNeeds your attention', E'{deciding_text}\n\n{actions_text}\n\nNeeds your attention'),
       html_body = replace(html_body, '{deciding_html}<p>Needs your attention</p>', '{deciding_html}{actions_html}<p>Needs your attention</p>')
 where key = 'owner_daily_check';

do $$
declare f record; n int := 0;
begin
  if not exists (select 1 from notification_templates where key = 'owner_daily_check' and text_body like '%{actions_text}%' and html_body like '%{actions_html}%') then
    raise exception 'the morning summary did not take the actions block';
  end if;
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('owner_round_run', 'owner_weeks_run', 'owner_buys_run', 'owner_people_run', 'owner_move_weeks_run',
                'owner_metric_run', 'owner_gain_text', 'owner_words_run', 'owner_choices_run', 'owner_may_offer_run',
                'owner_action_add_run', 'owner_fill_run', 'owner_title_run', 'owner_action_close_run', 'owner_actions_settle_run',
                'owner_review_prompt', 'owner_review_schema', 'owner_review_input_run', 'owner_review_send_run', 'owner_review_start_run',
                'owner_review_apply_run', 'owner_alike_run', 'owner_chart_facts_run', 'owner_notes_prompt', 'owner_notes_send_run',
                'owner_notes_apply_run', 'owner_answer_run', 'owner_reviews_collect_run', 'sweep_owner_reviews', 'owner_monday_block_run',
                'owner_actions_list', 'owner_action_set', 'owner_review_refresh', 'owner_action_get', 'owner_action_drafted',
                'owner_chart_notes_list')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('owner_actions_list', 'owner_action_set', 'owner_review_refresh', 'owner_action_get', 'owner_action_drafted', 'owner_chart_notes_list') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 36 then raise exception 'expected 36 functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
