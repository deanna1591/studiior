-- creates: wrapped_offer_plans_run(uuid, uuid[]), wrapped_offer_phrase_run(uuid, integer, uuid[]), wrapped_title_run(uuid)
-- re-issues: wrapped_coach_rows_run(uuid, uuid, timestamp with time zone, timestamp with time zone), wrapped_selling_run(uuid, uuid, uuid, boolean), my_wrapped_open(uuid), wrapped_offer_line_run(uuid), my_wrapped_home(uuid), my_coach_wrapped_home(uuid), wrapped_queue_run(uuid, boolean), wrapped_coach_queue_run(uuid, boolean)
-- =============================================================================
-- Decision 152, build 6c: honest "bought a pack" for coaches, the offer and
-- goal fixes, and one banner sentence for members and coaches.
--
-- Nothing here publishes a season or sends anything. No function shared with
-- anything outside Wrapped is changed: the first class offer reader, the code
-- machinery, prices and renewals are untouched.
--
-- Eight Wrapped-only functions are re-issued, each word for word from its
-- newest definition (identical on hosted, checked by fingerprint before this
-- file was written) with only the lines marked "Build 6c":
--   wrapped_coach_rows_run   "bought" counts a real pack or membership bought
--                            after the first class and within 30 days of it
--   wrapped_selling_run      the offer names only plans on sale online, and
--                            carries the sentence that names them
--   my_wrapped_open          the started offer covers only those plans and
--                            stores that sentence
--   wrapped_offer_line_run   no offer line when no ticked plan can be bought
--   my_wrapped_home          carries the banner sentence
--   my_coach_wrapped_home    carries the banner sentence
--   wrapped_queue_run        the push title token
--   wrapped_coach_queue_run  the push title and notice token
-- =============================================================================

-- ---- 1. The ticked plans a member can buy online now ------------------------------------------
-- In the studio's own plan order. A renewing plan carries the words for its
-- first payment: a code never applies at renewal (Decision 131).
create or replace function wrapped_offer_plans_run(p_studio_id uuid, p_plan_ids uuid[])
returns table (id uuid, name text, renews boolean, period text, ord integer)
language sql stable security definer set search_path = public as $$
  select mp.id, mp.name, mp.type = 'recurring',
         case when mp.type <> 'recurring' then null
              when coalesce(mp.billing_interval_count, 1) = 1 and mp.billing_interval is not null
              then 'first ' || mp.billing_interval::text
              else 'first payment' end,
         (row_number() over (order by mp.sort_order, mp.id))::int
    from membership_plans mp
   where mp.studio_id = p_studio_id and mp.status = 'active'
     and mp.id = any (coalesce(p_plan_ids, '{}'::uuid[]))
     and coalesce(wrapped_plan_buyable_run(mp.id), false);
$$;

-- ---- 2. The sentence that names them -----------------------------------------------------------
-- "15% off the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly".
-- With no percentage it is the part after "off", as the ticket shows it under
-- its own large figure. Empty when no plan can be bought.
create or replace function wrapped_offer_phrase_run(p_studio_id uuid, p_pct integer, p_plan_ids uuid[])
returns text language sql stable security definer set search_path = public as $$
  with p as (select * from wrapped_offer_plans_run(p_studio_id, p_plan_ids)),
  packs as (select array_agg(p.name order by p.ord) as names from p where not p.renews),
  groups as (
    select g.period, min(g.ord) as first_ord, array_agg(g.name order by g.ord) as names
      from p g where g.renews group by g.period),
  said as (
    select (select case when coalesce(array_length(k.names, 1), 0) = 0 then null
                        when array_length(k.names, 1) = 1 then 'the ' || k.names[1]
                        else 'the ' || array_to_string(k.names[1:array_length(k.names, 1) - 1], ', ')
                             || ' and ' || k.names[array_length(k.names, 1)] end
              from packs k) as packs_part,
           (select string_agg('your ' || g.period || ' of '
                              || case when array_length(g.names, 1) = 1 then g.names[1]
                                      else array_to_string(g.names[1:array_length(g.names, 1) - 1], ', ')
                                           || ' and ' || g.names[array_length(g.names, 1)] end,
                              ' and ' order by g.first_ord)
              from groups g) as renew_part)
  select case when s.packs_part is null and s.renew_part is null then ''
              else case when p_pct is null then '' else p_pct::text || '% off ' end
                   || concat_ws(', and ', s.packs_part, s.renew_part) end
    from said s;
$$;

-- ---- 3. The one banner sentence ----------------------------------------------------------------
-- "Your 2026 Wrapped with RPC is here 🎀". The year is the year the season
-- ends. The brand is the words before "Wrapped" in the season's name, or the
-- studio's name when there are none (the rule lib/wrapped-slides.mjs uses).
create or replace function wrapped_title_run(p_season_id uuid)
returns text language sql stable security definer set search_path = public as $$
  select 'Your ' || extract(year from ws.ends_on)::int::text || ' Wrapped with '
         || coalesce(nullif(btrim((regexp_match(btrim(ws.name), '^(.*?)\s*\mwrapped\M', 'i'))[1]), ''), s.name)
         || ' is here 🎀'
    from wrapped_seasons ws
    join studios s on s.id = ws.studio_id
   where ws.id = p_season_id;
$$;

-- ---- 4. Eight Wrapped-only functions, re-issued word for word with only the lines marked "Build 6c" ----

CREATE OR REPLACE FUNCTION public.wrapped_coach_rows_run(p_studio_id uuid, p_season_id uuid, p_as_of timestamp with time zone, p_upcoming_from timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(instructor_id uuid, coach text, classes_taught integer, checkins_total integer, unique_members integer, minutes_taught integer, first_class_date date, first_class_time text, first_class_type text, signature_type text, signature_type_count integer, flames_lit integer, busiest_weekday text, busiest_dow integer, busiest_hour integer, persona text, persona_band integer, biggest_class_date date, biggest_class_time text, biggest_class_type text, biggest_class_size integer, biggest_class_capacity integer, full_houses integer, regular_1 text, regular_1_classes integer, regular_2 text, regular_2_classes integer, regular_3 text, regular_3_classes integer, first_timers_welcomed integer, first_timers_returned integer, first_timers_bought integer, covers_taken integer, longest_weekly_streak integer, next_occurrence_id uuid, next_class_date date, next_class_time text, next_class_type text, next_class_booked integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
           -- Build 6c: "bought a pack" is a real pack or membership (not the
           -- intro offer, not a single class), paid above zero, bought after
           -- the start of the first-ever class and within 30 days of it.
           (count(*) filter (where exists (
              select 1 from memberships ms
                join membership_plans mp on mp.id = ms.plan_id
               where ms.member_id = f.member_id
                 and not coalesce(ms.complimentary, false)
                 and coalesce(ms.price_cents, 0) > 0
                 and mp.type in ('class_pack', 'recurring')
                 and coalesce(mp.credits, 0) <> 1
                 and mp.id is distinct from (select st.intro_offer_plan_id from studio_settings st
                                              where st.studio_id = p_studio_id)
                 and ms.created_at > f.starts_at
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
$function$;

CREATE OR REPLACE FUNCTION public.wrapped_selling_run(p_studio_id uuid, p_season_id uuid, p_member_id uuid, p_sample boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ws wrapped_seasons%rowtype; w wrapped_offers%rowtype;
        v_pct int; v_hours int; v_ids uuid[]; v_names text[]; v_set boolean;
        v_offer jsonb; v_goal jsonb; v_friend boolean; v_used boolean;
begin
  select * into ws from wrapped_seasons where id = p_season_id and studio_id = p_studio_id;
  if not found then return null; end if;

  v_pct := coalesce(ws.offer_pct, 0);
  v_hours := coalesce(ws.offer_hours, 0);
  -- Build 6c: only plans a member can buy online now
  select coalesce(array_agg(op.id order by op.ord), '{}'::uuid[]),
         coalesce(array_agg(op.name order by op.ord), '{}'::text[])
    into v_ids, v_names
    from wrapped_offer_plans_run(p_studio_id, ws.offer_plan_ids) op;
  v_set := v_pct between 1 and 100 and v_hours >= 1 and coalesce(array_length(v_ids, 1), 0) >= 1;

  if coalesce(p_sample, false) then
    if v_set then
      v_offer := jsonb_build_object('pct', v_pct, 'plans', to_jsonb(v_names), 'plan_ids', to_jsonb(v_ids),
                                    'covers', wrapped_offer_phrase_run(p_studio_id, null, v_ids),  -- Build 6c
                                    'hours', v_hours, 'sample', true, 'started', false, 'live', true);
    end if;
  else
    select * into w from wrapped_offers where season_id = p_season_id and member_id = p_member_id;
    if found then
      v_used := w.used_at is not null
                or exists (select 1 from discount_code_uses u where u.code_id = w.code_id and u.status = 'redeemed');
      v_offer := jsonb_build_object(
        'pct', w.pct,
        -- Build 6c: of the plans the offer started with, those still on sale online
        'plans', coalesce((select to_jsonb(array_agg(op.name order by op.ord))
                             from wrapped_offer_plans_run(p_studio_id, w.plan_ids) op), '[]'::jsonb),
        'plan_ids', to_jsonb(w.plan_ids),
        'covers', wrapped_offer_phrase_run(p_studio_id, null, w.plan_ids),
        'started', true, 'expires_at', w.expires_at, 'used', v_used,
        'live', not v_used and w.expires_at > now()
                and exists (select 1 from wrapped_offer_plans_run(p_studio_id, w.plan_ids))
                and not exists (select 1 from discount_codes c where c.id = w.code_id and c.cancelled_at is not null));
    elsif v_set then
      v_offer := jsonb_build_object('pct', v_pct, 'plans', to_jsonb(v_names), 'plan_ids', to_jsonb(v_ids),
                                    'covers', wrapped_offer_phrase_run(p_studio_id, null, v_ids),  -- Build 6c
                                    'hours', v_hours, 'started', false, 'live', true);
    end if;
  end if;

  select jsonb_agg(jsonb_build_object(
           'per_week', g.n, 'total', g.n * 52,
           'plan_id', case when mp.id is not null then mp.id end,
           'plan_name', case when mp.id is not null then mp.name end) order by g.n)
    into v_goal
    from (values (1, ws.goal_plan_1), (2, ws.goal_plan_2), (3, ws.goal_plan_3)) g (n, plan_id)
    left join membership_plans mp
           on mp.id = g.plan_id and mp.studio_id = p_studio_id
          and coalesce(wrapped_plan_buyable_run(mp.id), false);

  select coalesce((c ->> 'enabled')::boolean, false) and coalesce(c ->> 'state', '') = 'available'
    into v_friend
    from (select friend_invite_card_run(p_member_id) as c) q;

  return jsonb_build_object('goal', v_goal, 'offer', v_offer, 'friend', coalesce(v_friend, false), 'now', now());
end $function$;

CREATE OR REPLACE FUNCTION public.my_wrapped_open(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; v_season uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_pct int; v_hours int; v_ids uuid[]; v_names text[]; v_line text;
        v_now timestamptz := now(); v_expires timestamptz;
        v_batch uuid; v_code_id uuid; v_code text; v_try int := 0; v_offer uuid; v_n int;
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
  if not coalesce(wrapped_eligible_run(p_studio_id, v_season, v_member), false) then return null; end if;

  -- one opener at a time for this member, so two tabs cannot start two offers
  perform 1 from members m where m.id = v_member for update;
  if not exists (select 1 from wrapped_offers x where x.season_id = v_season and x.member_id = v_member) then
    select * into ws from wrapped_seasons where id = v_season;
    select * into s from studios where id = p_studio_id;
    v_pct := coalesce(ws.offer_pct, 0);
    v_hours := coalesce(ws.offer_hours, 0);
    -- Build 6c: the offer and its code cover only plans a member can buy online now
    select coalesce(array_agg(op.id order by op.ord), '{}'::uuid[]),
           coalesce(array_agg(op.name order by op.ord), '{}'::text[])
      into v_ids, v_names
      from wrapped_offer_plans_run(p_studio_id, ws.offer_plan_ids) op;
    v_n := coalesce(array_length(v_ids, 1), 0);
    if v_pct between 1 and 100 and v_hours >= 1 and v_n >= 1 then
      v_expires := v_now + make_interval(hours => v_hours);
      -- Build 6c: a renewing plan is named as its first payment
      v_line := wrapped_offer_phrase_run(p_studio_id, v_pct, v_ids);
      insert into discount_code_batches (studio_id, kind, name, pct, amount_off_cents, starts_on, ends_on,
                                         plan_ids, private_sessions, created_by)
      values (p_studio_id, 'offer', 'Wrapped offer', v_pct, null,
              (v_now at time zone s.timezone)::date, (v_expires at time zone s.timezone)::date,
              v_ids, false, null)
      returning id into v_batch;
      while v_code_id is null and v_try < 10 loop
        v_try := v_try + 1;
        v_code := 'WRAP-' || discount_code_random(4) || '-' || discount_code_random(4);
        begin
          insert into discount_codes (studio_id, batch_id, code, member_id, valid_until)
          values (p_studio_id, v_batch, v_code, v_member, v_expires)
          returning id into v_code_id;
        exception when unique_violation then null;
        end;
      end loop;
      if v_code_id is null then
        raise exception 'could not start the offer, try again' using errcode = 'PT409';
      end if;
      insert into wrapped_offers (studio_id, season_id, member_id, batch_id, code_id, pct, plan_ids,
                                  offer_line, opened_at, expires_at)
      values (p_studio_id, v_season, v_member, v_batch, v_code_id, v_pct, v_ids, v_line, v_now, v_expires)
      returning id into v_offer;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
      values (p_studio_id, auth.uid(), 'wrapped_offer.started', 'members', v_member,
              jsonb_build_object('offer_id', v_offer, 'season_id', v_season, 'detail', v_line,
                                 'expires_at', v_expires), v_now);
    end if;
  end if;
  return wrapped_selling_run(p_studio_id, v_season, v_member, false);
end $function$;

CREATE OR REPLACE FUNCTION public.wrapped_offer_line_run(p_season_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((
    select 'A Wrapped-only ' || ws.offer_pct::text || '% off is waiting inside. It starts the moment you open it and lasts '
           || ws.offer_hours::text || case when ws.offer_hours = 1 then ' hour.' else ' hours.' end
      from wrapped_seasons ws
     where ws.id = p_season_id
       and coalesce(ws.offer_pct, 0) between 1 and 100
       and coalesce(ws.offer_hours, 0) >= 1
       -- Build 6c: at least one ticked plan can be bought online now
       and exists (select 1 from wrapped_offer_plans_run(ws.studio_id, ws.offer_plan_ids))), '');
$function$;

CREATE OR REPLACE FUNCTION public.my_wrapped_home(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if not coalesce(wrapped_eligible_run(p_studio_id, v_season, v_member), false) then return null; end if;
  return (select jsonb_build_object('kind', 'member',
            'title', wrapped_title_run(w.id),  -- Build 6c: the one banner sentence
            'season', jsonb_build_object('id', w.id, 'name', w.name, 'starts_on', w.starts_on,
                                         'ends_on', w.ends_on, 'status', coalesce(w.status, 'draft')))
            from wrapped_seasons w where w.id = v_season);
end $function$;

CREATE OR REPLACE FUNCTION public.my_coach_wrapped_home(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_instructor uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  v_instructor := auth_instructor_id(p_studio_id);
  if v_instructor is null then return null; end if;
  v_season := wrapped_coach_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  if not exists (select 1 from wrapped_coach_rows_run(p_studio_id, v_season, now()) r
                  where r.instructor_id = v_instructor) then
    return null;
  end if;
  return (select jsonb_build_object('kind', 'coach',
            'title', wrapped_title_run(w.id),  -- Build 6c: the one banner sentence
            'season', jsonb_build_object('id', w.id, 'name', w.name, 'starts_on', w.starts_on, 'ends_on', w.ends_on))
            from wrapped_seasons w where w.id = v_season);
end $function$;

CREATE OR REPLACE FUNCTION public.wrapped_queue_run(p_season_id uuid, p_resume boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ws wrapped_seasons%rowtype; s studios%rowtype; r record; ch text; v_ok boolean;
        v_dedupe text; v_nid uuid; v_tok jsonb; v_title text; v_body text; k text;
        v_psub text; v_pbody text; v_push_on boolean; v_url text;
        n_email int := 0; n_push int := 0;
        v_offer_line text; v_offer_ids uuid[];
begin
  select * into ws from wrapped_seasons where id = p_season_id;
  if not found then return null; end if;
  select * into s from studios where id = ws.studio_id;
  select m.subject, m.body into v_psub, v_pbody from wrapped_message_run(ws.studio_id, 'wrapped_ready_push') m;
  v_push_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_ready_push'), true)
               and nullif(btrim(coalesce(v_psub, '')), '') is not null;
  v_url := member_portal_url(ws.studio_id, '/wrapped');
  -- Build 5: the offer sentence, and who will see the offer ticket on opening.
  v_offer_line := coalesce(wrapped_offer_line_run(ws.id), '');
  v_offer_ids := coalesce(array(select o.member_id from wrapped_offer_members_run(ws.studio_id, ws.id) o), '{}'::uuid[]);

  for r in select t.*, e.tokens as gift_tokens  -- Build 6b: the gift data, fixed as the email is queued
             from wrapped_targets_run(ws.studio_id, ws.id) t
             left join wrapped_email_tokens_run(ws.studio_id, ws.id) e on e.member_id = t.member_id loop
    foreach ch in array array['email', 'push'] loop
      v_ok := case ch when 'email' then r.email_ok else r.push_ok and v_push_on end;
      continue when not coalesce(v_ok, false);
      v_dedupe := null;
      if coalesce(p_resume, false) then
        update wrapped_sends x
           set state = 'queued', attempt = x.attempt + 1, queued_at = now(),
               dedupe_key = 'wrapped_ready:' || ws.id::text || ':' || r.member_id::text || ':' || ch || ':' || (x.attempt + 1)::text
         where x.season_id = ws.id and x.member_id = r.member_id and x.channel = ch and x.state = 'held'
        returning x.dedupe_key into v_dedupe;
      else
        insert into wrapped_sends (studio_id, season_id, member_id, channel, dedupe_key)
        values (ws.studio_id, ws.id, r.member_id, ch,
                'wrapped_ready:' || ws.id::text || ':' || r.member_id::text || ':' || ch || ':1')
        on conflict (season_id, member_id, channel) do nothing
        returning dedupe_key into v_dedupe;
      end if;
      continue when v_dedupe is null;

      v_tok := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'wrapped_title', wrapped_title_run(ws.id),  -- Build 6c: the push title
        'classes', r.classes::text, 'classes_word', case when r.classes = 1 then 'class' else 'classes' end);
      if ch = 'email' then
        -- Build 5: exactly 1 class gets the first-class email; the offer line
        -- is empty for everyone who will not see the ticket.
        v_nid := queue_notification(ws.studio_id, r.member_id,
                   case when r.classes = 1 then 'wrapped_ready_first' else 'wrapped_ready' end,
                   v_tok || jsonb_build_object(
                     'wrapped_url', v_url,
                     'offer_line', case when r.member_id = any (v_offer_ids) then v_offer_line else '' end,
                     'unsubscribe_url', member_portal_url(ws.studio_id, '/unsubscribe/' || r.marketing_token::text))
                     || coalesce(r.gift_tokens, '{}'::jsonb),  -- Build 6b
                   v_dedupe, now());
        if v_nid is null then
          update wrapped_sends set state = 'skipped'
           where season_id = ws.id and member_id = r.member_id and channel = 'email';
        else
          update wrapped_sends set notification_id = v_nid
           where season_id = ws.id and member_id = r.member_id and channel = 'email';
          n_email := n_email + 1;
        end if;
      else
        v_title := v_psub; v_body := coalesce(v_pbody, '');
        for k in select jsonb_object_keys(v_tok) loop
          v_title := replace(v_title, '{' || k || '}', v_tok ->> k);
          v_body := replace(v_body, '{' || k || '}', v_tok ->> k);
        end loop;
        -- the existing template-less push: its own title, message and link,
        -- held to 8:00 when it is quiet hours in the studio
        perform push_enqueue_run(ws.studio_id, null, 'broadcast', r.member_id, null,
                  jsonb_build_object('title', btrim(v_title), 'body', btrim(v_body), 'url', v_url),
                  v_dedupe, push_quiet_shift(s.timezone, now()));
        n_push := n_push + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('emails', n_email, 'pushes', n_push);
end $function$;

CREATE OR REPLACE FUNCTION public.wrapped_coach_queue_run(p_season_id uuid, p_resume boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ws wrapped_seasons%rowtype; s studios%rowtype; r record; ch text; v_ok boolean;
        v_dedupe text; v_nid uuid; v_tok jsonb; v_title text; v_body text; k text;
        v_psub text; v_pbody text; v_push_on boolean; v_email_on boolean; v_url text;
        n_email int := 0; n_push int := 0;
begin
  select * into ws from wrapped_seasons where id = p_season_id;
  if not found then return null; end if;
  select * into s from studios where id = ws.studio_id;
  select m.subject, m.body into v_psub, v_pbody from wrapped_message_run(ws.studio_id, 'wrapped_coach_ready_push') m;
  v_push_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_coach_ready_push'), true)
               and nullif(btrim(coalesce(v_psub, '')), '') is not null;
  v_email_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_coach_ready'), true);
  v_url := member_portal_url(ws.studio_id, '/instructor/wrapped');

  for r in select t.*, e.tokens as gift_tokens  -- Build 6b: the gift data, fixed as the email is queued
             from wrapped_coach_targets_run(ws.studio_id, ws.id) t
             left join wrapped_coach_email_tokens_run(ws.studio_id, ws.id) e on e.instructor_id = t.instructor_id loop
    foreach ch in array array['email', 'push'] loop
      v_ok := case ch when 'email' then r.email_ok and v_email_on else r.push_ok and v_push_on end;
      continue when not coalesce(v_ok, false);
      v_dedupe := null;
      if coalesce(p_resume, false) then
        update wrapped_coach_sends x
           set state = 'queued', attempt = x.attempt + 1, queued_at = now(),
               dedupe_key = 'wrapped_coach_ready:' || ws.id::text || ':' || r.instructor_id::text || ':' || ch || ':' || (x.attempt + 1)::text
         where x.season_id = ws.id and x.instructor_id = r.instructor_id and x.channel = ch and x.state = 'held'
        returning x.dedupe_key into v_dedupe;
      else
        insert into wrapped_coach_sends (studio_id, season_id, instructor_id, channel, dedupe_key)
        values (ws.studio_id, ws.id, r.instructor_id, ch,
                'wrapped_coach_ready:' || ws.id::text || ':' || r.instructor_id::text || ':' || ch || ':1')
        on conflict (season_id, instructor_id, channel) do nothing
        returning dedupe_key into v_dedupe;
      end if;
      continue when v_dedupe is null;

      v_tok := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'wrapped_title', wrapped_title_run(ws.id),  -- Build 6c: the push title and the notice
        'classes', r.classes::text, 'classes_word', case when r.classes = 1 then 'class' else 'classes' end,
        'members', r.members::text, 'members_word', case when r.members = 1 then 'member' else 'members' end);
      if ch = 'email' then
        v_nid := null;
        insert into notifications (studio_id, recipient_type, user_id, template_key, channel,
                                   payload, dedupe_key, scheduled_for, status)
        values (ws.studio_id, 'staff', r.user_id, 'wrapped_coach_ready', 'email',
                v_tok || jsonb_build_object('wrapped_url', v_url)
                  || coalesce(r.gift_tokens, '{}'::jsonb),  -- Build 6b
                v_dedupe, now(), 'scheduled')
        on conflict (dedupe_key) do nothing
        returning id into v_nid;
        if v_nid is null then
          update wrapped_coach_sends set state = 'skipped'
           where season_id = ws.id and instructor_id = r.instructor_id and channel = 'email';
        else
          update wrapped_coach_sends set notification_id = v_nid
           where season_id = ws.id and instructor_id = r.instructor_id and channel = 'email';
          n_email := n_email + 1;
        end if;
      else
        v_title := v_psub; v_body := coalesce(v_pbody, '');
        for k in select jsonb_object_keys(v_tok) loop
          v_title := replace(v_title, '{' || k || '}', v_tok ->> k);
          v_body := replace(v_body, '{' || k || '}', v_tok ->> k);
        end loop;
        -- the template-less push: its own title, message and link, held to
        -- 8:00 when it is quiet hours in the studio
        perform push_enqueue_run(ws.studio_id, null, 'broadcast', null, r.user_id,
                  jsonb_build_object('title', btrim(v_title), 'body', btrim(v_body), 'url', v_url),
                  v_dedupe, push_quiet_shift(s.timezone, now()));
        n_push := n_push + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('emails', n_email, 'pushes', n_push);
end $function$;

-- ---- 5. The two push titles take the one sentence ----------------------------------------------
-- The push messages keep their wording.
update notification_templates
   set subject = '{wrapped_title}'
 where key in ('wrapped_ready_push', 'wrapped_coach_ready_push');

-- Reform's own push titles, only while they are still exactly as builds 4 and 6 left them.
update notification_templates_overrides o
   set subject = '{wrapped_title}', updated_at = now()
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective'
   and ((o.key = 'wrapped_ready_push' and o.subject = 'Your {season_name} is here!🎀')
     or (o.key = 'wrapped_coach_ready_push' and o.subject = 'Your RPC Wrapped: Coach Edition is here!🎀'));

-- ---- 6. Grants, by OID, and what must be true afterwards ---------------------------------------
do $$
declare f record; n int := 0;
        v_closed text[] := array['wrapped_offer_plans_run', 'wrapped_offer_phrase_run', 'wrapped_title_run'];
        v_signed text[] := array['my_wrapped_open', 'my_wrapped_home', 'my_coach_wrapped_home'];
        v_service text[] := array['wrapped_coach_rows_run', 'wrapped_selling_run', 'wrapped_offer_line_run',
                                  'wrapped_queue_run', 'wrapped_coach_queue_run'];
begin
  for f in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = any (v_closed)
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    n := n + 1;
  end loop;
  if n <> 3 then raise exception 'expected 3 new functions, found %', n; end if;

  -- the eight re-issued functions keep exactly the grants they had
  n := 0;
  for f in select p.oid, p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = any (v_signed || v_service)
  loop
    if has_function_privilege('anon', f.oid, 'execute')
       or not has_function_privilege('service_role', f.oid, 'execute')
       or has_function_privilege('authenticated', f.oid, 'execute') is distinct from (f.proname = any (v_signed)) then
      raise exception '% does not hold the grants it had', f.sig;
    end if;
    n := n + 1;
  end loop;
  if n <> 8 then raise exception 'expected 8 re-issued functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 24 then raise exception 'signed-in people should reach exactly twenty-four Wrapped functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
