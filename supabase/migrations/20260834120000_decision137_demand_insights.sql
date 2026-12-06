-- =============================================================================
-- Decision 137, Phase B (Step 46): timetable demand insights.
--
-- creates: demand_rollup_run(uuid,date), demand_rollup_sweep_all(timestamptz), demand_coach_core_count_run(uuid,date), demand_signal_record(uuid,text,text), demand_layer(uuid), demand_act(uuid,text,text,date,boolean)
--
-- The ledger: a slot is weekday x local start hour x class type; one row per
-- slot-week in demand_slot_weeks; the four live rules land in
-- demand_recommendations; demand_runs records each weekly roll-up. The two new
-- signals (class-page opens, refused Book taps) go into demand_signals, an
-- add-only table holding plain ids: no foreign key to class_occurrences, which
-- would take a key-share lock that conflicts with book_class's row lock.
--
-- Nothing here touches book_class, member_class_sheet, member_book_list,
-- member_bootstrap, public_schedule, instructor_week or any coach function.
-- anon stays exactly sixteen.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables
-- -----------------------------------------------------------------------------
create table demand_signals (
  id             bigint generated always as identity primary key,
  studio_id      uuid not null,
  member_id      uuid not null,
  occurrence_id  uuid not null,
  kind           text not null check (kind in ('open', 'refused')),
  reason         text check (reason is null or char_length(reason) <= 60),
  created_at     timestamptz not null default now()
);
create index demand_signals_studio_created on demand_signals (studio_id, created_at);
create index demand_signals_member_recent on demand_signals (member_id, occurrence_id, created_at);
create index demand_signals_occurrence on demand_signals (occurrence_id);
comment on table demand_signals is
  'Decision 137: class-page opens and refused Book taps from the member app. Add-only, plain ids (no FK to class_occurrences, so a write never contends with book_class), written only through demand_signal_record, purged after 90 days.';

create table demand_slot_weeks (
  studio_id        uuid not null references studios(id) on delete cascade,
  week             date not null,
  dow              smallint not null,
  hr               smallint not null,
  type_key         text not null,
  type_name        text not null,
  tier             text not null,
  coaches          text[] not null default '{}',
  instructor_id    uuid,
  series_id        uuid,
  n_classes        integer not null,
  ran              integer not null,
  booked           integer not null,
  capacity         integer not null,
  booked_members   uuid[] not null default '{}',
  wanted_waitlist  uuid[] not null default '{}',
  wanted_checkout  uuid[] not null default '{}',
  wanted_open      uuid[] not null default '{}',
  wanted_refused   uuid[] not null default '{}',
  holding_cents    integer not null default 0,
  holding_empty    integer not null default 0,
  flex_lost_1      integer not null default 0,
  is_launch        boolean not null default false,
  computed_at      timestamptz not null default now(),
  primary key (studio_id, week, dow, hr, type_key)
);
comment on table demand_slot_weeks is
  'Decision 137: the demand ledger, one row per slot-week (weekday x local hour x class type). Written only by demand_rollup_run; read by owners and managers.';

create table demand_recommendations (
  studio_id           uuid not null references studios(id) on delete cascade,
  week                date not null,
  dow                 smallint not null,
  hr                  smallint not null,
  type_key            text not null,
  type_name           text not null,
  rule                text not null check (rule in ('make_core', 'promote', 'flex_it', 'consolidate')),
  evidence            jsonb not null,
  next_occurrence_id  uuid,
  next_starts_at      timestamptz,
  series_id           uuid,
  instructor_id       uuid,
  created_at          timestamptz not null default now(),
  primary key (studio_id, week, dow, hr, type_key)
);
comment on table demand_recommendations is
  'Decision 137: the live rule a slot meets this week (at most one: make_core, promote, flex_it, consolidate). Written only by demand_rollup_run.';

create table demand_runs (
  studio_id        uuid not null references studios(id) on delete cascade,
  week             date not null,
  ran_at           timestamptz not null default now(),
  ms               integer,
  slot_weeks       integer,
  recommendations  integer,
  primary key (studio_id, week)
);

alter table demand_signals enable row level security;
alter table demand_slot_weeks enable row level security;
alter table demand_recommendations enable row level security;
alter table demand_runs enable row level security;
create policy demand_slot_weeks_manager_read on demand_slot_weeks
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
create policy demand_recommendations_manager_read on demand_recommendations
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
create policy demand_runs_manager_read on demand_runs
  for select to authenticated using (coalesce(is_manager_up(studio_id), false));
-- demand_signals: no policy and no client grant at all. Written by the
-- definer demand_signal_record, read by the definer roll-up.
revoke all on demand_signals, demand_slot_weeks, demand_recommendations, demand_runs
  from public, anon, authenticated;
grant select on demand_slot_weeks, demand_recommendations, demand_runs to authenticated;
grant all on demand_signals, demand_slot_weeks, demand_recommendations, demand_runs to service_role;

-- -----------------------------------------------------------------------------
-- 2. The coach's core classes in a week (core or always, scheduled), the same
--    count growth_apply uses for "Make core and raise budget".
-- -----------------------------------------------------------------------------
create or replace function demand_coach_core_count_run(p_instructor_id uuid, p_week date)
returns integer language sql stable security definer set search_path = public as $$
  select count(*)::int
    from class_occurrences w
    join studios s on s.id = w.studio_id
    cross join lateral occurrence_guarantee_run(w.id) g
   where w.instructor_id = p_instructor_id and w.status = 'scheduled'
     and not coalesce(w.is_private, false) and w.creator_campaign_id is null
     and g.tier in ('core', 'always')
     and (w.starts_at at time zone s.timezone)::date >= p_week
     and (w.starts_at at time zone s.timezone)::date <  p_week + 7
$$;

-- -----------------------------------------------------------------------------
-- 3. The roll-up: the ledger for every week from launch week (or 26 weeks back)
--    to the current week, then the rule each slot meets this week.
-- -----------------------------------------------------------------------------
create or replace function demand_rollup_run(p_studio_id uuid, p_today date default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_tz text; v_today date; v_week date; v_launch date; v_from date;
        v_t0 timestamptz := clock_timestamp(); n_sw int; n_rec int; v_flexmin int;
begin
  if not (is_service_context() or coalesce(is_manager_up(p_studio_id), false)) then
    raise exception 'the demand roll-up runs as the backend' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_today  := coalesce(p_today, (now() at time zone v_tz)::date);
  v_week   := date_trunc('week', v_today)::date;
  v_launch := date_trunc('week', studio_opened_on(p_studio_id))::date;
  v_from   := greatest(coalesce(v_launch, v_week - 182), v_week - 182);
  select coalesce(flex_min_bookings, 2) into v_flexmin from studio_settings where studio_id = p_studio_id;

  delete from demand_slot_weeks where studio_id = p_studio_id;

  insert into demand_slot_weeks (studio_id, week, dow, hr, type_key, type_name, tier, coaches,
         instructor_id, series_id, n_classes, ran, booked, capacity, booked_members,
         wanted_waitlist, wanted_checkout, wanted_open, wanted_refused,
         holding_cents, holding_empty, flex_lost_1, is_launch)
  with occ as (
    select o.id, o.status, o.cancellation_cause, o.capacity, o.instructor_id, o.series_id, o.starts_at,
           date_trunc('week', o.starts_at at time zone v_tz)::date as week,
           extract(isodow from o.starts_at at time zone v_tz)::int as dow,
           extract(hour from o.starts_at at time zone v_tz)::int as hr,
           coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))) as type_key,
           coalesce(ct.name, o.name) as type_name,
           case when coalesce(o.flex, false) then 'flex'
                else coalesce(o.guarantee_tier::text, ser.guarantee_tier::text,
                              case when coalesce(ser.flex, false) then 'flex' end, 'core') end as tier,
           i.display_name as coach
      from class_occurrences o
      left join class_types ct on ct.id = o.class_type_id
      left join class_series ser on ser.id = o.series_id
      left join instructors i on i.id = o.instructor_id
     where o.studio_id = p_studio_id
       and not coalesce(o.is_demo, false)
       and not coalesce(o.is_private, false)
       and o.creator_campaign_id is null
       and not coalesce(o.hidden_from_members, false)
       and (o.status <> 'cancelled' or o.cancellation_cause = 'unmet_minimum')
       and o.starts_at >= (v_from::timestamp at time zone v_tz)
       and o.starts_at <  ((v_week + 7)::timestamp at time zone v_tz)
  ),
  bk as (
    -- Booked: any member hold the member did not cancel themselves. A cancel by
    -- staff counts; a cancel with nobody behind it counts only when the class
    -- itself was cancelled (a swept checkout hold on a running class does not).
    select b.occurrence_id, b.member_id,
           ( b.status in ('booked', 'attended', 'no_show', 'pending_payment')
             or ( b.status in ('cancelled', 'late_cancelled') and b.waitlist_position is null
                  and ( (b.cancelled_by is not null and b.cancelled_by is distinct from m.user_id)
                        or (b.cancelled_by is null and o.status = 'cancelled') ) ) ) as held,
           (b.status = 'waitlisted' or b.waitlist_position is not null) as wl
      from bookings b
      join occ o on o.id = b.occurrence_id
      join members m on m.id = b.member_id
     where not coalesce(b.is_demo, false)
  ),
  per_occ as (
    select o.*,
           (select count(distinct bk.member_id) from bk where bk.occurrence_id = o.id and bk.held)::int as booked,
           coalesce((select sum(p.amount_cents) from instructor_pay_records p
                      where p.occurrence_id = o.id and p.type = 'class' and not coalesce(p.is_demo, false)
                        and ((p.basis->>'holding_fee') = 'true' or p.basis ? 'holding_flat_cents')), 0)::int as holding,
           (select min(coalesce((p.basis->>'heads_paid')::int, 0)) from instructor_pay_records p
             where p.occurrence_id = o.id and p.type = 'class' and not coalesce(p.is_demo, false)
               and ((p.basis->>'holding_fee') = 'true' or p.basis ? 'holding_flat_cents')) as holding_heads
      from occ o
  ),
  mk as (
    select bk.occurrence_id, bk.member_id, 'booked'::text as k from bk where bk.held
    union
    select bk.occurrence_id, bk.member_id, 'waitlist' from bk where bk.wl
    union
    select coalesce(b1.occurrence_id, b2.occurrence_id), x.member_id, 'checkout'
      from xendit_purchases x
      left join bookings b1 on b1.id = x.booking_id
      left join bookings b2 on b2.id = x.hold_booking_id
     where x.studio_id = p_studio_id and x.kind = 'checkout'
       and x.status in ('failed', 'expired', 'pending') and x.member_id is not null
       and coalesce(b1.occurrence_id, b2.occurrence_id) in (select id from occ)
    union
    select s.occurrence_id, s.member_id, s.kind
      from demand_signals s
     where s.studio_id = p_studio_id and s.occurrence_id in (select id from occ)
  ),
  msw as (
    select o.week, o.dow, o.hr, o.type_key, mk.k, array_agg(distinct mk.member_id) as ms
      from mk join occ o on o.id = mk.occurrence_id
     group by 1, 2, 3, 4, 5
  ),
  sw as (
    select p.week, p.dow, p.hr, p.type_key,
           max(p.type_name) as type_name,
           (array_agg(p.tier order by (p.status <> 'cancelled') desc, p.booked desc, p.starts_at))[1] as tier,
           coalesce(array_agg(distinct p.coach) filter (where p.coach is not null), '{}') as coaches,
           (array_agg(p.instructor_id order by (p.status <> 'cancelled') desc, p.booked desc, p.starts_at))[1] as instructor_id,
           (array_agg(p.series_id order by (p.status <> 'cancelled') desc, p.booked desc, p.starts_at))[1] as series_id,
           count(*)::int as n_classes,
           (count(*) filter (where p.status <> 'cancelled' and p.starts_at < now()))::int as ran,
           sum(p.capacity)::int as capacity,
           sum(p.holding)::int as holding_cents,
           (count(*) filter (where p.holding > 0 and coalesce(p.holding_heads, p.booked) = 0 and p.booked = 0))::int as holding_empty,
           (count(*) filter (where p.tier = 'flex' and p.status = 'cancelled'
                              and p.cancellation_cause = 'unmet_minimum' and p.booked = 1))::int as flex_lost_1
      from per_occ p
     group by 1, 2, 3, 4
  )
  select p_studio_id, sw.week, sw.dow, sw.hr, sw.type_key, sw.type_name, sw.tier, sw.coaches,
         sw.instructor_id, sw.series_id, sw.n_classes, sw.ran,
         coalesce(cardinality(bm.ms), 0), sw.capacity, coalesce(bm.ms, '{}'),
         coalesce(array(select unnest(w1.ms) except select unnest(coalesce(bm.ms, '{}'::uuid[]))), '{}'),
         coalesce(array(select unnest(w2.ms) except select unnest(coalesce(bm.ms, '{}'::uuid[]))), '{}'),
         coalesce(array(select unnest(w3.ms) except select unnest(coalesce(bm.ms, '{}'::uuid[]))), '{}'),
         coalesce(array(select unnest(w4.ms) except select unnest(coalesce(bm.ms, '{}'::uuid[]))), '{}'),
         sw.holding_cents, sw.holding_empty, sw.flex_lost_1,
         (v_launch is not null and sw.week = v_launch)
    from sw
    left join msw bm on (bm.week, bm.dow, bm.hr, bm.type_key, bm.k) = (sw.week, sw.dow, sw.hr, sw.type_key, 'booked')
    left join msw w1 on (w1.week, w1.dow, w1.hr, w1.type_key, w1.k) = (sw.week, sw.dow, sw.hr, sw.type_key, 'waitlist')
    left join msw w2 on (w2.week, w2.dow, w2.hr, w2.type_key, w2.k) = (sw.week, sw.dow, sw.hr, sw.type_key, 'checkout')
    left join msw w3 on (w3.week, w3.dow, w3.hr, w3.type_key, w3.k) = (sw.week, sw.dow, sw.hr, sw.type_key, 'open')
    left join msw w4 on (w4.week, w4.dow, w4.hr, w4.type_key, w4.k) = (sw.week, sw.dow, sw.hr, sw.type_key, 'refused');
  get diagnostics n_sw = row_count;

  -- The rules, over each slot's last 4 complete weeks with data (launch week
  -- and the current week excluded), for a slot with a class still to come.
  delete from demand_recommendations where studio_id = p_studio_id and week = v_week;
  insert into demand_recommendations (studio_id, week, dow, hr, type_key, type_name, rule, evidence,
         next_occurrence_id, next_starts_at, series_id, instructor_id)
  with l4 as (
    select d.*, row_number() over (partition by d.dow, d.hr, d.type_key order by d.week desc) as rn
      from demand_slot_weeks d
     where d.studio_id = p_studio_id and d.week < v_week and not d.is_launch
  ),
  agg as (
    select l.dow, l.hr, l.type_key, max(l.type_name) as type_name,
           count(*)::int as n_weeks,
           (count(*) filter (where l.tier = 'flex' and l.booked >= 3))::int as flex3,
           (count(*) filter (where l.tier = 'core' and l.holding_empty > 0))::int as core_empty_paid,
           (count(*) filter (where l.booked = 0))::int as zero_weeks,
           sum(cardinality(l.wanted_waitlist))::int as waitlist_n,
           round(avg(l.booked), 1) as avg_booked,
           max(l.holding_cents)::int as holding_max,
           (select count(distinct x)::int from l4 l2,
                   unnest(l2.wanted_waitlist || l2.wanted_checkout || l2.wanted_open || l2.wanted_refused) x
             where l2.rn <= 4 and (l2.dow, l2.hr, l2.type_key) = (l.dow, l.hr, l.type_key)) as wanted_n,
           jsonb_build_object(
             'waitlist', (select count(distinct x)::int from l4 l2, unnest(l2.wanted_waitlist) x
                           where l2.rn <= 4 and (l2.dow, l2.hr, l2.type_key) = (l.dow, l.hr, l.type_key)),
             'checkout', (select count(distinct x)::int from l4 l2, unnest(l2.wanted_checkout) x
                           where l2.rn <= 4 and (l2.dow, l2.hr, l2.type_key) = (l.dow, l.hr, l.type_key)),
             'open',     (select count(distinct x)::int from l4 l2, unnest(l2.wanted_open) x
                           where l2.rn <= 4 and (l2.dow, l2.hr, l2.type_key) = (l.dow, l.hr, l.type_key)),
             'refused',  (select count(distinct x)::int from l4 l2, unnest(l2.wanted_refused) x
                           where l2.rn <= 4 and (l2.dow, l2.hr, l2.type_key) = (l.dow, l.hr, l.type_key))) as wanted_by
      from l4 l where l.rn <= 4
     group by l.dow, l.hr, l.type_key
  ),
  nxt as (
    select distinct on (x.dow, x.hr, x.type_key) x.*
      from (
        select o.id, o.starts_at, o.series_id, o.instructor_id, o.capacity, o.booked_count,
               extract(isodow from o.starts_at at time zone v_tz)::int as dow,
               extract(hour from o.starts_at at time zone v_tz)::int as hr,
               coalesce(o.class_type_id::text, 'name:' || lower(btrim(o.name))) as type_key
          from class_occurrences o
         where o.studio_id = p_studio_id and o.status = 'scheduled'
           and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
           and o.creator_campaign_id is null and not coalesce(o.hidden_from_members, false)
           and o.starts_at > greatest(now(), (v_week::timestamp at time zone v_tz))
           and o.starts_at < ((v_week + 21)::timestamp at time zone v_tz)
      ) x
     order by x.dow, x.hr, x.type_key, x.starts_at
  ),
  cand as (
    select a.*, n.id as next_id, n.starts_at as next_at, n.series_id, n.instructor_id,
           greatest(n.capacity - n.booked_count, 0) as free_seats,
           (select g.tier::text from occurrence_guarantee_run(n.id) g) as next_tier,
           (select jsonb_build_object('hr', b.hr, 'type_name', b.type_name, 'avg_booked', b.avg_booked)
              from agg b
             where b.dow = a.dow and b.hr in (a.hr - 1, a.hr + 1) and b.avg_booked >= 3
             order by b.avg_booked desc, b.hr limit 1) as merge_into
      from agg a join nxt n on (n.dow, n.hr, n.type_key) = (a.dow, a.hr, a.type_key)
  ),
  ruled as (
    select c.*,
           case when c.next_tier = 'flex' and c.flex3 >= 3 then 'make_core'
                when c.wanted_n >= 3 and c.free_seats >= 2 then 'promote'
                when c.next_tier = 'core' and c.core_empty_paid >= 2 then 'flex_it'
                when c.n_weeks >= 4 and c.zero_weeks = 4 and c.waitlist_n = 0 then 'consolidate'
           end as rule
      from cand c
  )
  select p_studio_id, v_week, r.dow, r.hr, r.type_key, r.type_name, r.rule,
         jsonb_build_object('n_weeks', r.n_weeks, 'flex3', r.flex3, 'core_empty_paid', r.core_empty_paid,
                            'zero_weeks', r.zero_weeks, 'waitlist', r.waitlist_n, 'wanted', r.wanted_n,
                            'wanted_by', r.wanted_by, 'avg_booked', r.avg_booked, 'free_seats', r.free_seats,
                            'next_tier', r.next_tier, 'holding_week_cents',
                            case when r.next_tier = 'core' then nullif(r.holding_max, 0) end,
                            'merge_into', r.merge_into, 'flex_min', v_flexmin),
         r.next_id, r.next_at, r.series_id, r.instructor_id
    from ruled r where r.rule is not null;
  get diagnostics n_rec = row_count;

  insert into demand_runs (studio_id, week, ran_at, ms, slot_weeks, recommendations)
  values (p_studio_id, v_week, now(), (extract(epoch from clock_timestamp() - v_t0) * 1000)::int, n_sw, n_rec)
  on conflict (studio_id, week) do update
     set ran_at = excluded.ran_at, ms = excluded.ms, slot_weeks = excluded.slot_weeks,
         recommendations = excluded.recommendations;

  return jsonb_build_object('ok', true, 'week', v_week, 'launch_week', v_launch,
                            'slot_weeks', n_sw, 'recommendations', n_rec);
end $$;

-- -----------------------------------------------------------------------------
-- 4. The weekly driver (daily cron): each studio once per local week, and the
--    90-day purge of the signals.
-- -----------------------------------------------------------------------------
create or replace function demand_rollup_sweep_all(p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; v_week date; n_done int := 0; n_fail int := 0; n_purged int;
begin
  if not is_service_context() then
    raise exception 'the demand sweep runs as the backend, not as a user' using errcode = 'PT403';
  end if;
  delete from demand_signals where created_at < p_now - interval '90 days';
  get diagnostics n_purged = row_count;
  for r in select s.id as studio_id, s.timezone as tz from studios s where s.status = 'active' loop
    v_week := date_trunc('week', (p_now at time zone r.tz)::date)::date;
    continue when exists (select 1 from demand_runs d where d.studio_id = r.studio_id and d.week = v_week);
    begin
      perform demand_rollup_run(r.studio_id, (p_now at time zone r.tz)::date);
      n_done := n_done + 1;
    exception when others then
      n_fail := n_fail + 1;
    end;
  end loop;
  return jsonb_build_object('rolled_up', n_done, 'failed', n_fail, 'purged', n_purged);
end $$;

-- -----------------------------------------------------------------------------
-- 5. The signal writer. Runs as the signed-in member and writes only that
--    member's own row: the member is resolved from auth.uid() at the class's
--    own studio, so a caller with no member row there (or no session) writes
--    nothing and is told nothing. Opens are kept once per 30 minutes per
--    class; at most 120 signals an hour per member.
-- -----------------------------------------------------------------------------
create or replace function demand_signal_record(p_occurrence_id uuid, p_kind text, p_reason text default null)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_studio uuid; v_member uuid;
begin
  if p_kind is null or p_kind not in ('open', 'refused') then return false; end if;
  select o.studio_id into v_studio from class_occurrences o where o.id = p_occurrence_id;
  if v_studio is null then return false; end if;
  select m.id into v_member from members m
   where m.studio_id = v_studio and m.user_id = auth.uid()
   order by m.created_at limit 1;
  if v_member is null then return false; end if;
  if p_kind = 'open' and exists (
       select 1 from demand_signals s
        where s.member_id = v_member and s.occurrence_id = p_occurrence_id and s.kind = 'open'
          and s.created_at > now() - interval '30 minutes') then
    return false;
  end if;
  if (select count(*) from demand_signals s
       where s.member_id = v_member and s.created_at > now() - interval '1 hour') >= 120 then
    return false;
  end if;
  insert into demand_signals (studio_id, member_id, occurrence_id, kind, reason)
  values (v_studio, v_member, p_occurrence_id, p_kind,
          case when p_kind = 'refused' then left(nullif(btrim(p_reason), ''), 60) end);
  return true;
end $$;

-- -----------------------------------------------------------------------------
-- 6. The Demand layer read (owners and managers). Reads the summary tables;
--    if this week has not been rolled up yet, rolls it up first.
-- -----------------------------------------------------------------------------
create or replace function demand_layer(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_tz text; v_week date; v_last date; v_launch date; v_sig_from timestamptz;
        v_strip jsonb; v_slots jsonb; v_actions jsonb; v_outcomes jsonb; v_run demand_runs%rowtype;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers see demand' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_week := date_trunc('week', (now() at time zone v_tz)::date)::date;
  v_last := v_week - 7;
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
                     order by a.created_at desc limit 1)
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
    from demand_recommendations r where r.studio_id = p_studio_id and r.week = v_week;

  -- Outcomes: every action, with bookings in the four weeks before its week
  -- against the four weeks after, once those four weeks have passed.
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
        from audit_logs a
       where a.studio_id = p_studio_id and a.action = 'demand.action'
       order by a.created_at desc limit 20
    ) o;

  return jsonb_build_object(
    'week', v_week, 'last_week', v_last, 'launch_week', v_launch, 'timezone', v_tz,
    'computed_at', v_run.ran_at, 'roll_up_ms', v_run.ms,
    'signals_from', v_sig_from,
    'signals_ready', v_sig_from is not null and v_sig_from <= now() - interval '28 days',
    'strip', v_strip, 'slots', v_slots, 'actions', v_actions, 'outcomes', v_outcomes);
end $$;

-- -----------------------------------------------------------------------------
-- 7. One tap (owners and managers). Calls the existing function, then writes
--    the evidence to an audit row in the same transaction. Nothing applies on
--    its own. Make core is refused when the coach would pass their weekly core
--    budget (Decision 137: budgets are hard limits on this surface).
-- -----------------------------------------------------------------------------
create or replace function demand_act(p_occurrence_id uuid, p_action text, p_scope text default 'series',
                                      p_applies_from date default null, p_confirm_cancel boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare o class_occurrences%rowtype; v_tz text; v_dow int; v_hr int; v_key text; v_name text;
        v_week date; v_local date; v_from date; v_rec demand_recommendations%rowtype; v_evidence jsonb;
        v_res jsonb; v_budget int; v_used int; v_tier text; v_coach text; v_flexmin int; r record; n int := 0;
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
    if p_scope = 'series' then
      v_res := set_series_guarantee(o.series_id, 'core'::guarantee_tier, null, null, v_from);
    else
      v_res := set_occurrence_day_tier(o.id, 'core', false);
    end if;
  elsif p_action = 'switch_flex' then
    if p_scope = 'series' then
      select coalesce(flex_min_bookings, 2) into v_flexmin from studio_settings where studio_id = o.studio_id;
      v_res := set_series_guarantee(o.series_id, 'flex'::guarantee_tier, coalesce(v_flexmin, 2), null, v_from);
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
-- 8. Grants, by OID
-- -----------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('demand_rollup_run', 'demand_rollup_sweep_all', 'demand_coach_core_count_run',
                                'demand_signal_record', 'demand_layer', 'demand_act') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    -- Guarded inside (the member's own row; manager-up), so the client role may hold them.
    if r.proname in ('demand_signal_record', 'demand_layer', 'demand_act') then
      execute format('grant execute on function %s to authenticated', r.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 6 then raise exception 'expected 6 new functions, matched %', n; end if;
end $$;

-- -----------------------------------------------------------------------------
-- 9. The daily driver (16:42 UTC; every minute of the hour already has three
--    starts in some hour, step16's limit). The sweep rolls each studio up once
--    per local week, so a daily run lands within a day of each week's start.
-- -----------------------------------------------------------------------------
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('studiior-demand-weekly');
  end if;
exception when others then null;
end $$;
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('studiior-demand-weekly', '42 16 * * *', $c$select demand_rollup_sweep_all()$c$);
  end if;
end $$;

-- -----------------------------------------------------------------------------
-- 10. First roll-up for every active studio (service context at apply).
-- -----------------------------------------------------------------------------
do $$ begin perform demand_rollup_sweep_all(); end $$;

-- -----------------------------------------------------------------------------
-- 11. Asserts
-- -----------------------------------------------------------------------------
do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('demand_rollup_run', 'demand_rollup_sweep_all', 'demand_coach_core_count_run')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('demand_signal_record', 'demand_layer', 'demand_act')
     and has_function_privilege('anon', p.oid, 'execute');
  if v_bad is not null then raise exception 'reachable by anon: %', v_bad; end if;
  if has_table_privilege('authenticated', 'demand_signals', 'insert')
     or has_table_privilege('authenticated', 'demand_signals', 'select')
     or has_table_privilege('anon', 'demand_signals', 'select') then
    raise exception 'demand_signals has a client grant';
  end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
