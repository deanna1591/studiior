-- creates: wrapped_attended_run(uuid, timestamptz), wrapped_member_rows_run(uuid, uuid, timestamptz, timestamptz, uuid[]), wrapped_coach_rows_run(uuid, uuid, timestamptz, timestamptz), wrapped_live_season_run(uuid), wrapped_member_card_run(uuid, uuid, uuid, timestamptz), wrapped_coach_card_run(uuid, uuid, uuid, timestamptz), my_wrapped(uuid), my_coach_wrapped(uuid), wrapped_preview(uuid, text, uuid)
-- =============================================================================
-- Decision 152, build 1 of 8: Wrapped, the data and the readers.
--
-- Adds only. No existing function is re-issued and no existing table is read
-- differently: booking, check-in, pay, the existing streak numbers, offers and
-- Bestie Pass are not touched. One table (the season record), one nullable
-- column (the burn rate on a class type), nine functions. Nothing is added to
-- anon (still exactly sixteen). A season is a draft by default and the two
-- readers a member or a coach can call return nothing until one is published.
-- No job, no email, no push.
-- =============================================================================

-- ---- 1. The season record --------------------------------------------------------
-- One per studio per season. Draft by default: while it is a draft (or paused)
-- my_wrapped and my_coach_wrapped return null for everybody.
create table wrapped_seasons (
  id             uuid primary key default gen_random_uuid(),
  studio_id      uuid not null references studios (id) on delete cascade,
  name           text not null check (btrim(name) <> ''),
  starts_on      date not null,
  ends_on        date not null,
  status         text not null default 'draft' check (status in ('draft', 'published', 'paused')),
  shown_until    date,
  badge_plan_ids uuid[],
  published_at   timestamptz,
  published_by   uuid,
  created_by     uuid,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  check (ends_on >= starts_on),
  unique (studio_id, starts_on)
);
create index wrapped_seasons_studio_idx on wrapped_seasons (studio_id, ends_on);

alter table wrapped_seasons enable row level security;
revoke all on wrapped_seasons from public, anon, authenticated;
grant select on wrapped_seasons to authenticated;
grant all on wrapped_seasons to service_role;

-- Owners and managers read their own studio's seasons. Nobody writes from a
-- client: the settings build adds its own guarded functions.
create policy wrapped_seasons_manager_read on wrapped_seasons for select to authenticated
  using (studio_id in (select auth_manager_studios()));

-- ---- 2. The burn rate on a class type ---------------------------------------------
-- Nullable. A type with none counts as 0 flames (every read is in coalesce).
alter table class_types add column burn_rate smallint
  check (burn_rate is null or (burn_rate >= 0 and burn_rate <= 20));

-- ---- 3. Every checked-in class, test accounts out ---------------------------------
-- Decision 152 (2): a booking marked attended, whatever its provisional flag.
-- Never a no-show, a late cancel or a cancelled booking. From the studio's
-- opening date (when it has one) up to the cut-off. is_staff marks an active
-- staff login of the same studio: out of the member version, kept for coaches.
create function wrapped_attended_run(p_studio_id uuid, p_as_of timestamptz)
returns table (
  booking_id uuid, member_id uuid, booked_at timestamptz, occurrence_id uuid,
  starts_at timestamptz, local_start timestamp, minutes int, capacity int,
  instructor_id uuid, coach text, type_name text, burn int, is_staff boolean,
  first_name text, last_name text)
language sql stable security definer set search_path = public as $$
  select b.id, b.member_id, b.booked_at, o.id,
         o.starts_at, (o.starts_at at time zone s.timezone),
         (extract(epoch from (o.ends_at - o.starts_at)) / 60)::int, o.capacity,
         o.instructor_id, i.display_name, coalesce(ct.name, o.name), coalesce(ct.burn_rate, 0)::int,
         exists (select 1 from studio_staff ss
                  where ss.studio_id = m.studio_id and ss.user_id = m.user_id and ss.status = 'active'),
         btrim(coalesce(m.first_name, '')), btrim(coalesce(m.last_name, ''))
    from bookings b
    join studios s on s.id = b.studio_id
    join class_occurrences o on o.id = b.occurrence_id
    join members m on m.id = b.member_id
    left join studio_settings st on st.studio_id = s.id
    left join class_types ct on ct.id = o.class_type_id
    left join instructors i on i.id = o.instructor_id
   where b.studio_id = p_studio_id
     and b.status = 'attended'
     and not coalesce(m.is_test_account, false)
     and o.starts_at <= p_as_of
     and (st.opened_on is null or (o.starts_at at time zone s.timezone)::date >= st.opened_on)
   order by o.starts_at, b.booked_at, b.id;
$$;

-- ---- 4. The member calculation ------------------------------------------------------
-- One row per eligible member (1 or more checked-in classes in the season, not a
-- test account, not a staff login), Decision 152 (3) and (4). Pure: it reads and
-- returns. p_upcoming_from is where the usual-spot search starts (now when
-- null); p_badge_plan_ids overrides the season's badge plans (the season's own
-- when null).
create function wrapped_member_rows_run(
  p_studio_id uuid, p_season_id uuid, p_as_of timestamptz,
  p_upcoming_from timestamptz default null, p_badge_plan_ids uuid[] default null)
returns table (
  member_id uuid, first_name text, last_name text, classes int, minutes int,
  first_class_date date, first_class_time text, first_class_type text, first_class_coach text,
  day_one_number int, favourite_type text, favourite_type_count int, flames int,
  coach_1 text, coach_1_id uuid, coach_1_classes int,
  coach_2 text, coach_2_id uuid, coach_2_classes int,
  coach_3 text, coach_3_id uuid, coach_3_classes int,
  most_active_weekday text, most_active_dow int, most_active_hour int,
  persona text, persona_band int, longest_weekly_streak int, streak_alive boolean,
  rank_in_studio int, eligible_members int, top_percent int, version text,
  founding_badge boolean, live_plan_name text, live_plan_ends date,
  paid_plan_name text, paid_plan_ends date, paid_plan_unlimited boolean, paid_plan_credits int,
  spot_occurrence_id uuid, spot_exact boolean, spot_date date, spot_time text,
  spot_type text, spot_coach text, spot_spaces_left int)
language sql stable security definer set search_path = public as $$
  with cfg as (
    select s.id as studio_id, s.timezone as tz,
           (ws.starts_on::timestamp at time zone s.timezone) as s_from,
           ((ws.ends_on + 1)::timestamp at time zone s.timezone) as s_to,
           coalesce(st.week_starts_on, 1) as wso,
           coalesce(p_badge_plan_ids, ws.badge_plan_ids, '{}'::uuid[]) as badge,
           coalesce(p_upcoming_from, now()) as up_from,
           (p_as_of at time zone s.timezone)::date as as_of_day
      from studios s
      join wrapped_seasons ws on ws.studio_id = s.id and ws.id = p_season_id
      left join studio_settings st on st.studio_id = s.id
     where s.id = p_studio_id),
  allatt as (
    select x.* from cfg, wrapped_attended_run(cfg.studio_id, p_as_of) x where not x.is_staff),
  a as (
    select x.*,
           extract(hour from x.local_start)::int as hr,
           extract(isodow from x.local_start)::int as dow,
           (x.local_start::date - ((extract(dow from x.local_start)::int - cfg.wso + 7) % 7)) as wk,
           case when extract(hour from x.local_start) < 9 then 1
                when extract(hour from x.local_start) < 12 then 2
                when extract(hour from x.local_start) < 17 then 3 else 4 end as band
      from allatt x, cfg
     where x.starts_at >= cfg.s_from and x.starts_at < cfg.s_to),
  tot as (
    select a.member_id, count(*)::int as classes, sum(a.minutes)::int as minutes, sum(a.burn)::int as flames
      from a group by a.member_id),
  firstc as (
    select distinct on (a.member_id) a.member_id, a.local_start, a.type_name, a.coach, a.first_name, a.last_name
      from a order by a.member_id, a.starts_at, a.booked_at, a.booking_id),
  ever as (
    select distinct on (x.member_id) x.member_id, x.starts_at, x.booked_at, x.booking_id
      from allatt x order by x.member_id, x.starts_at, x.booked_at, x.booking_id),
  dayone as (
    select e.member_id, (row_number() over (order by e.starts_at, e.booked_at, e.booking_id))::int as n from ever e),
  fav as (
    select distinct on (g.member_id) g.member_id, g.type_name, g.n
      from (select a.member_id, a.type_name, count(*)::int as n, max(a.starts_at) as last
              from a group by a.member_id, a.type_name) g
     order by g.member_id, g.n desc, g.last desc, g.type_name),
  coaches as (
    select g.member_id, g.instructor_id, g.coach, g.n,
           row_number() over (partition by g.member_id order by g.n desc, g.last desc, g.coach, g.instructor_id) as rn
      from (select a.member_id, a.instructor_id, a.coach, count(*)::int as n, max(a.starts_at) as last
              from a where a.instructor_id is not null group by a.member_id, a.instructor_id, a.coach) g),
  wd as (
    select distinct on (g.member_id) g.member_id, g.dow
      from (select a.member_id, a.dow, count(*) as n, max(a.starts_at) as last from a group by a.member_id, a.dow) g
     order by g.member_id, g.n desc, g.last desc, g.dow),
  hrs as (
    select distinct on (g.member_id) g.member_id, g.hr
      from (select a.member_id, a.hr, count(*) as n, max(a.starts_at) as last from a group by a.member_id, a.hr) g
     order by g.member_id, g.n desc, g.last desc, g.hr),
  bnd as (
    select distinct on (g.member_id) g.member_id, g.band
      from (select a.member_id, a.band, count(*) as n, max(a.starts_at) as last from a group by a.member_id, a.band) g
     order by g.member_id, g.n desc, g.last desc, g.band),
  runs as (
    select z.member_id, z.grp, count(*)::int as len, max(z.wk) as last_wk
      from (select w.member_id, w.wk,
                   w.wk - ((row_number() over (partition by w.member_id order by w.wk)) * 7)::int as grp
              from (select distinct a.member_id, a.wk from a) w) z
     group by z.member_id, z.grp),
  streak as (
    select r.member_id, max(r.len)::int as longest,
           coalesce(bool_or(r.last_wk >= (cfg.as_of_day - ((extract(dow from cfg.as_of_day)::int - cfg.wso + 7) % 7)) - 7), false) as alive
      from runs r, cfg group by r.member_id),
  rk as (
    select t.member_id, (rank() over (order by t.classes desc))::int as r, (count(*) over ())::int as n from tot t),
  up as (
    select o.id, o.starts_at, (o.starts_at at time zone cfg.tz) as ls, o.capacity,
           coalesce(ct.name, o.name) as type_name, i.display_name as coach
      from cfg
      join class_occurrences o on o.studio_id = cfg.studio_id
      left join class_types ct on ct.id = o.class_type_id
      left join instructors i on i.id = o.instructor_id
     where o.status = 'scheduled'
       and not coalesce(o.hidden_from_members, false)
       and not coalesce(o.is_private, false)
       and o.creator_campaign_id is null
       and o.starts_at >= cfg.up_from
       and o.starts_at < cfg.up_from + interval '62 days'
       and month_published(cfg.studio_id, o.starts_at))
  select t.member_id, f.first_name, f.last_name, t.classes, t.minutes,
         f.local_start::date, to_char(f.local_start, 'HH24:MI'), f.type_name, f.coach,
         d.n, fav.type_name, fav.n, t.flames,
         c1.coach, c1.instructor_id, c1.n, c2.coach, c2.instructor_id, c2.n, c3.coach, c3.instructor_id, c3.n,
         (array['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'])[wd.dow], wd.dow, hrs.hr,
         (array['The Early Riser','The Morning Mover','The Midday Reset','The After-Work Stretcher'])[bnd.band], bnd.band,
         st.longest, st.alive,
         rk.r, rk.n, ceil(100.0 * rk.r / rk.n)::int,
         case when t.classes >= 2 then 'full' else 'short' end,
         exists (select 1 from memberships ms where ms.member_id = t.member_id and ms.plan_id = any (cfg.badge)),
         lp.name, lp.ends, pp.name, pp.ends, pp.unlimited, pp.credits,
         sp.id, sp.exact, sp.ls::date, to_char(sp.ls, 'HH24:MI'), sp.type_name, sp.coach,
         case when sp.id is null then null
              else greatest(sp.capacity - occurrence_seats_taken(sp.id) - occurrence_seats_held(sp.id), 0) end
    from tot t
    cross join cfg
    join firstc f on f.member_id = t.member_id
    join dayone d on d.member_id = t.member_id
    join fav on fav.member_id = t.member_id
    join wd on wd.member_id = t.member_id
    join hrs on hrs.member_id = t.member_id
    join bnd on bnd.member_id = t.member_id
    join streak st on st.member_id = t.member_id
    join rk on rk.member_id = t.member_id
    left join coaches c1 on c1.member_id = t.member_id and c1.rn = 1
    left join coaches c2 on c2.member_id = t.member_id and c2.rn = 2
    left join coaches c3 on c3.member_id = t.member_id and c3.rn = 3
    -- Any live plan (what the reviewed export listed), kept for the staff preview.
    left join lateral (
      select p.name, coalesce(ms.expires_on, ms.renews_on) as ends
        from memberships ms join membership_plans p on p.id = ms.plan_id
       where ms.member_id = t.member_id
         and ms.status in ('active', 'trialing', 'frozen', 'past_due')
         and (ms.expires_on is null or ms.expires_on >= cfg.as_of_day)
       order by coalesce(ms.complimentary, false), (coalesce(ms.credits_remaining, 1) > 0) desc,
                coalesce(ms.expires_on, ms.renews_on) desc nulls last, ms.id
       limit 1) lp on true
    -- An active PAID plan with credits left or unlimited (Decision 152 (4)).
    left join lateral (
      select p.name, coalesce(ms.expires_on, ms.renews_on) as ends,
             (ms.credits_remaining is null) as unlimited, ms.credits_remaining as credits
        from memberships ms join membership_plans p on p.id = ms.plan_id
       where ms.member_id = t.member_id
         and ms.status in ('active', 'trialing', 'frozen', 'past_due')
         and not coalesce(ms.complimentary, false)
         and coalesce(ms.price_cents, 0) > 0
         and (ms.expires_on is null or ms.expires_on >= cfg.as_of_day)
         and (ms.credits_remaining is null or ms.credits_remaining > 0)
       order by coalesce(ms.expires_on, ms.renews_on) desc nulls last, ms.id
       limit 1) pp on true
    -- The usual spot: the next class at their weekday and hour, else the nearest
    -- class on the next such weekday.
    left join lateral (
      select q.* from (
        (select u.id, u.ls, u.capacity, u.type_name, u.coach, true as exact, 1 as pref, u.starts_at,
                0::numeric as gap
           from up u
          where extract(isodow from u.ls)::int = wd.dow and extract(hour from u.ls)::int = hrs.hr
          order by u.starts_at, u.id limit 1)
        union all
        (select u.id, u.ls, u.capacity, u.type_name, u.coach, false, 2, u.starts_at,
                abs(extract(epoch from (u.ls::time - make_time(hrs.hr, 0, 0))))::numeric
           from up u
          where extract(isodow from u.ls)::int = wd.dow
          order by u.ls::date, abs(extract(epoch from (u.ls::time - make_time(hrs.hr, 0, 0)))), u.starts_at, u.id
          limit 1)) q
       order by q.pref, q.starts_at, q.id
       limit 1) sp on true
   order by t.classes desc, d.n, t.member_id;
$$;

-- ---- 5. The coach calculation --------------------------------------------------------
-- One row per coach who taught 1 or more classes with a checked-in member in the
-- season, Decision 152 (5) and (6). The coach on the class is the coach who
-- taught it. Never pay, never a ranking, never a cancelled or empty class. A
-- staff member's check-in still counts as a spot filled; a test account's never.
create function wrapped_coach_rows_run(
  p_studio_id uuid, p_season_id uuid, p_as_of timestamptz, p_upcoming_from timestamptz default null)
returns table (
  instructor_id uuid, coach text, classes_taught int, checkins_total int, unique_members int, minutes_taught int,
  first_class_date date, first_class_time text, first_class_type text,
  signature_type text, signature_type_count int, flames_lit int,
  busiest_weekday text, busiest_dow int, busiest_hour int, persona text, persona_band int,
  biggest_class_date date, biggest_class_time text, biggest_class_type text,
  biggest_class_size int, biggest_class_capacity int, full_houses int,
  regular_1 text, regular_1_classes int, regular_2 text, regular_2_classes int, regular_3 text, regular_3_classes int,
  first_timers_welcomed int, first_timers_returned int, first_timers_bought int,
  covers_taken int, longest_weekly_streak int,
  next_occurrence_id uuid, next_class_date date, next_class_time text, next_class_type text, next_class_booked int)
language sql stable security definer set search_path = public as $$
  with cfg as (
    select s.id as studio_id, s.timezone as tz,
           (ws.starts_on::timestamp at time zone s.timezone) as s_from,
           ((ws.ends_on + 1)::timestamp at time zone s.timezone) as s_to,
           coalesce(st.week_starts_on, 1) as wso,
           coalesce(p_upcoming_from, now()) as up_from
      from studios s
      join wrapped_seasons ws on ws.studio_id = s.id and ws.id = p_season_id
      left join studio_settings st on st.studio_id = s.id
     where s.id = p_studio_id),
  allatt as (
    select x.* from cfg, wrapped_attended_run(cfg.studio_id, p_as_of) x where x.instructor_id is not null),
  a as (
    select x.* from allatt x, cfg where x.starts_at >= cfg.s_from and x.starts_at < cfg.s_to),
  cls as (
    select a.occurrence_id, a.instructor_id, a.starts_at, a.local_start, a.type_name, a.minutes, a.capacity,
           count(*)::int as size, sum(a.burn)::int as flames,
           extract(hour from a.local_start)::int as hr,
           extract(isodow from a.local_start)::int as dow,
           (a.local_start::date - ((extract(dow from a.local_start)::int - cfg.wso + 7) % 7)) as wk,
           case when extract(hour from a.local_start) < 9 then 1
                when extract(hour from a.local_start) < 12 then 2
                when extract(hour from a.local_start) < 17 then 3 else 4 end as band,
           exists (select 1 from cover_requests cr
                    where cr.occurrence_id = a.occurrence_id and cr.status = 'approved'
                      and cr.instructor_id <> a.instructor_id) as is_cover
      from a, cfg
     group by a.occurrence_id, a.instructor_id, a.starts_at, a.local_start, a.type_name, a.minutes, a.capacity, cfg.wso),
  tot as (
    select c.instructor_id, count(*)::int as classes, sum(c.size)::int as checkins, sum(c.minutes)::int as minutes,
           sum(c.flames)::int as flames, (count(*) filter (where c.size >= c.capacity))::int as full_houses,
           (count(*) filter (where c.is_cover))::int as covers
      from cls c group by c.instructor_id),
  uniq as (select a.instructor_id, count(distinct a.member_id)::int as n from a group by a.instructor_id),
  firstc as (
    select distinct on (c.instructor_id) c.instructor_id, c.local_start, c.type_name
      from cls c order by c.instructor_id, c.starts_at, c.occurrence_id),
  sig as (
    select distinct on (g.instructor_id) g.instructor_id, g.type_name, g.n
      from (select c.instructor_id, c.type_name, count(*)::int as n, max(c.starts_at) as last
              from cls c group by c.instructor_id, c.type_name) g
     order by g.instructor_id, g.n desc, g.last desc, g.type_name),
  wd as (
    select distinct on (g.instructor_id) g.instructor_id, g.dow
      from (select c.instructor_id, c.dow, count(*) as n, max(c.starts_at) as last from cls c group by c.instructor_id, c.dow) g
     order by g.instructor_id, g.n desc, g.last desc, g.dow),
  hrs as (
    select distinct on (g.instructor_id) g.instructor_id, g.hr
      from (select c.instructor_id, c.hr, count(*) as n, max(c.starts_at) as last from cls c group by c.instructor_id, c.hr) g
     order by g.instructor_id, g.n desc, g.last desc, g.hr),
  bnd as (
    select distinct on (g.instructor_id) g.instructor_id, g.band
      from (select c.instructor_id, c.band, count(*) as n, max(c.starts_at) as last from cls c group by c.instructor_id, c.band) g
     order by g.instructor_id, g.n desc, g.last desc, g.band),
  big as (
    select distinct on (c.instructor_id) c.instructor_id, c.local_start, c.type_name, c.size, c.capacity
      from cls c order by c.instructor_id, c.size desc, c.starts_at desc, c.occurrence_id),
  reg as (
    select g.instructor_id, g.first_name, g.last_name, g.n,
           row_number() over (partition by g.instructor_id order by g.n desc, g.last desc, g.first_name, g.member_id) as rn
      from (select a.instructor_id, a.member_id, a.first_name, a.last_name, count(*)::int as n, max(a.starts_at) as last
              from a group by a.instructor_id, a.member_id, a.first_name, a.last_name
            having count(*) >= 2) g),
  regn as (
    -- First name only, plus a last initial when two of the three shown share it.
    select r.instructor_id, r.rn, r.n,
           r.first_name || case when r.last_name <> '' and exists (
                                       select 1 from reg o
                                        where o.instructor_id = r.instructor_id and o.rn <= 3 and o.rn <> r.rn
                                          and lower(o.first_name) = lower(r.first_name))
                                then ' ' || upper(left(r.last_name, 1)) || '.' else '' end as shown
      from reg r where r.rn <= 3),
  mfirst as (
    select distinct on (x.member_id) x.member_id, x.instructor_id, x.starts_at
      from allatt x order by x.member_id, x.starts_at, x.booked_at, x.booking_id),
  ft as (
    select f.instructor_id, count(*)::int as welcomed,
           (count(*) filter (where exists (
              select 1 from allatt x where x.member_id = f.member_id and x.starts_at > f.starts_at)))::int as returned,
           (count(*) filter (where exists (
              select 1 from memberships ms
               where ms.member_id = f.member_id
                 and not coalesce(ms.complimentary, false)
                 and coalesce(ms.price_cents, 0) > 0
                 and ms.created_at <= f.starts_at + interval '30 days'
                 and ms.created_at <= p_as_of)))::int as bought
      from mfirst f, cfg
     where f.starts_at >= cfg.s_from and f.starts_at < cfg.s_to
     group by f.instructor_id),
  runs as (
    select z.instructor_id, z.grp, count(*)::int as len
      from (select w.instructor_id, w.wk,
                   w.wk - ((row_number() over (partition by w.instructor_id order by w.wk)) * 7)::int as grp
              from (select distinct c.instructor_id, c.wk from cls c) w) z
     group by z.instructor_id, z.grp),
  streak as (select r.instructor_id, max(r.len)::int as longest from runs r group by r.instructor_id)
  select t.instructor_id, i.display_name, t.classes, t.checkins, u.n, t.minutes,
         f.local_start::date, to_char(f.local_start, 'HH24:MI'), f.type_name,
         sig.type_name, sig.n, t.flames,
         (array['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'])[wd.dow], wd.dow, hrs.hr,
         (array['The Early Riser','The Morning Mover','The Midday Reset','The After-Work Stretcher'])[bnd.band], bnd.band,
         big.local_start::date, to_char(big.local_start, 'HH24:MI'), big.type_name, big.size, big.capacity, t.full_houses,
         r1.shown, r1.n, r2.shown, r2.n, r3.shown, r3.n,
         coalesce(ft.welcomed, 0), coalesce(ft.returned, 0), coalesce(ft.bought, 0),
         t.covers, st.longest,
         nx.id, nx.ls::date, to_char(nx.ls, 'HH24:MI'), nx.type_name,
         case when nx.id is null then null else occurrence_seats_taken(nx.id) end
    from tot t
    cross join cfg
    join instructors i on i.id = t.instructor_id
    join uniq u on u.instructor_id = t.instructor_id
    join firstc f on f.instructor_id = t.instructor_id
    join sig on sig.instructor_id = t.instructor_id
    join wd on wd.instructor_id = t.instructor_id
    join hrs on hrs.instructor_id = t.instructor_id
    join bnd on bnd.instructor_id = t.instructor_id
    join big on big.instructor_id = t.instructor_id
    join streak st on st.instructor_id = t.instructor_id
    left join regn r1 on r1.instructor_id = t.instructor_id and r1.rn = 1
    left join regn r2 on r2.instructor_id = t.instructor_id and r2.rn = 2
    left join regn r3 on r3.instructor_id = t.instructor_id and r3.rn = 3
    left join ft on ft.instructor_id = t.instructor_id
    left join lateral (
      select o.id, (o.starts_at at time zone cfg.tz) as ls, coalesce(ct.name, o.name) as type_name
        from class_occurrences o left join class_types ct on ct.id = o.class_type_id
       where o.studio_id = cfg.studio_id and o.instructor_id = t.instructor_id
         and o.status = 'scheduled' and o.starts_at >= cfg.up_from
       order by o.starts_at, o.id
       limit 1) nx on true
   order by i.display_name, t.instructor_id;
$$;

-- ---- 6. The season a person may see right now ---------------------------------------
-- Published only, and only until it stops being shown (the day a month after it
-- ends, unless the season names another day). A draft or paused season: null.
create function wrapped_live_season_run(p_studio_id uuid)
returns uuid
language sql stable security definer set search_path = public as $$
  select w.id
    from wrapped_seasons w
    join studios s on s.id = w.studio_id
   where w.studio_id = p_studio_id
     and coalesce(w.status, 'draft') = 'published'
     and (now() at time zone s.timezone)::date
           <= coalesce(w.shown_until, (w.ends_on + interval '1 month')::date)
   order by w.ends_on desc, w.id
   limit 1;
$$;

-- ---- 7. One person's card -------------------------------------------------------------
-- Their own figures and one anonymous total. "Top X%" is kept only for 2 or more
-- classes and when X is 50 or less (Decision 152 (3)). The rank itself and the
-- export-only plan line never leave the database.
create function wrapped_member_card_run(p_studio_id uuid, p_season_id uuid, p_member_id uuid, p_as_of timestamptz)
returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'kind', 'member',
           'season', jsonb_build_object('id', w.id, 'name', w.name, 'starts_on', w.starts_on,
                                        'ends_on', w.ends_on, 'status', coalesce(w.status, 'draft')),
           'version', r.version,
           'figures', (to_jsonb(r) - 'rank_in_studio' - 'eligible_members' - 'live_plan_name' - 'live_plan_ends'
                                   - 'version' - 'top_percent')
                      || jsonb_build_object('top_percent',
                           case when r.classes >= 2 and r.top_percent <= 50 then r.top_percent end),
           'totals', jsonb_build_object('eligible_members', r.eligible_members))
    from wrapped_seasons w,
         wrapped_member_rows_run(p_studio_id, p_season_id, p_as_of) r
   where w.id = p_season_id and w.studio_id = p_studio_id and r.member_id = p_member_id;
$$;

create function wrapped_coach_card_run(p_studio_id uuid, p_season_id uuid, p_instructor_id uuid, p_as_of timestamptz)
returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'kind', 'coach',
           'season', jsonb_build_object('id', w.id, 'name', w.name, 'starts_on', w.starts_on,
                                        'ends_on', w.ends_on, 'status', coalesce(w.status, 'draft')),
           'figures', to_jsonb(r))
    from wrapped_seasons w,
         wrapped_coach_rows_run(p_studio_id, p_season_id, p_as_of) r
   where w.id = p_season_id and w.studio_id = p_studio_id and r.instructor_id = p_instructor_id;
$$;

-- ---- 8. The three readers --------------------------------------------------------------
-- my_wrapped: the signed-in member's own card, or null. Null when no season is
-- published, when they are not eligible, when they are a staff login or a test
-- account (neither has a row), and for anyone who is not a member here.
create function my_wrapped(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_member uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  select m.id into v_member
    from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null
   order by m.created_at, m.id
   limit 1;
  if v_member is null then return null; end if;
  v_season := wrapped_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  return wrapped_member_card_run(p_studio_id, v_season, v_member, now());
end $$;

-- my_coach_wrapped: the signed-in coach's own card, or null.
create function my_coach_wrapped(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_instructor uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  v_instructor := auth_instructor_id(p_studio_id);
  if v_instructor is null then return null; end if;
  v_season := wrapped_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  return wrapped_coach_card_run(p_studio_id, v_season, v_instructor, now());
end $$;

-- wrapped_preview: an owner or manager reads one member's or one coach's card for
-- one of their own seasons, whatever its status. Anyone else is refused the same
-- way whether or not the season exists.
create function wrapped_preview(p_season_id uuid, p_kind text, p_subject_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager previews Wrapped' using errcode = 'PT403';
  end if;
  if p_kind = 'member' then
    return wrapped_member_card_run(v_studio, p_season_id, p_subject_id, now());
  elsif p_kind = 'coach' then
    return wrapped_coach_card_run(v_studio, p_season_id, p_subject_id, now());
  end if;
  raise exception 'preview a member or a coach' using errcode = 'PT400';
end $$;

-- ---- 9. Grants, by OID. Nothing here is reachable by anon. -----------------------------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('wrapped_attended_run', 'wrapped_member_rows_run', 'wrapped_coach_rows_run',
                                'wrapped_live_season_run', 'wrapped_member_card_run', 'wrapped_coach_card_run',
                                'my_wrapped', 'my_coach_wrapped', 'wrapped_preview')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('my_wrapped', 'my_coach_wrapped', 'wrapped_preview') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 9 then raise exception 'expected 9 functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 3 then raise exception 'signed-in people should reach exactly three Wrapped functions, found %', n; end if;
  if has_table_privilege('anon', 'wrapped_seasons', 'select') then
    raise exception 'anon can read wrapped_seasons';
  end if;
  if exists (select 1 from wrapped_seasons) then
    raise exception 'no season exists yet';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
