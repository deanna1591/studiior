-- creates: member_chip(text, integer, integer, boolean, boolean, integer), tg_group_plan_purchased()
-- re-issues: public_schedule(text, integer), core_classes_for_rescue(uuid, uuid), queue_plan_purchased_run(uuid, boolean), template_sample_context(uuid, text, text)
--
-- Step 14e.
--
-- Decision 22 (h): the member class chips. member_chip is the SQL mirror of
-- lib/flex-state.mjs memberClassChip (one table, test/chip-states.json, tests
-- both): Always runs / Spots open / {n} more to go / ✓ Class confirmed, and
-- "{n} left" / "Last spot" in place of the tier chip on a running class with 1
-- or 2 places left. public_schedule carries chip + chip_tone per class (still
-- anon, the same one of the fifteen); its cache is cleared. The rescue list
-- (95 (b)) reads "1 more to go" / "2 more to go".
--
-- Decision 121 (a): a Barkada (group) purchase also sends plan_purchased to the
-- buyer, once per purchase, with {group_line}. Group payments are written in two
-- places (record_manual_payment_run at the desk, xendit_activate_success_internal
-- online), both with group_purchase_id set on the insert; one trigger on
-- payments catches both and calls the same queue_plan_purchased_run, rather than
-- re-issuing the two money functions again. A guest /buy purchase keeps its own
-- emails. {group_line} is empty for every other plan, so nothing is left over.
--
-- No new anon function; anon stays EXACTLY FIFTEEN.

-- ===========================================================================
-- member_chip: mirrors memberClassChip. tier is the effective tier ("core",
-- "always", "flex" or null); spots null means unknown.
-- ===========================================================================
create or replace function member_chip(p_tier text, p_paid int, p_min int,
  p_reached boolean, p_committed boolean, p_spots int)
returns jsonb language plpgsql immutable set search_path = public as $$
declare v_p int := greatest(coalesce(p_paid, 0), 0);
        v_m int := greatest(coalesce(p_min, 0), 0);
        v_base jsonb;
begin
  if p_tier in ('core', 'always') then
    v_base := jsonb_build_object('label', 'Always runs', 'tone', 'core');
  elsif p_tier = 'flex' then
    if coalesce(p_committed, false) or coalesce(p_reached, false) or v_p >= v_m then
      v_base := jsonb_build_object('label', '✓ Class confirmed', 'tone', 'confirmed');
    elsif v_p = 0 then
      v_base := jsonb_build_object('label', 'Spots open', 'tone', 'open');
    else
      v_base := jsonb_build_object('label', (v_m - v_p)::text || ' more to go', 'tone', 'togo');
    end if;
  end if;
  -- A running class (anything but a flex class short of its minimum) with 1 or
  -- 2 places left reads "{n} left" / "Last spot" instead of its tier chip.
  if coalesce(v_base ->> 'tone', '') not in ('open', 'togo')
     and p_spots is not null and p_spots between 1 and 2 then
    return jsonb_build_object('label', case when p_spots = 1 then 'Last spot' else p_spots::text || ' left' end,
                              'tone', 'scarce');
  end if;
  return v_base;
end $$;
revoke execute on function member_chip(text, integer, integer, boolean, boolean, integer) from public, anon, authenticated;
grant  execute on function member_chip(text, integer, integer, boolean, boolean, integer) to service_role;

-- ---- public_schedule: re-issued (20260833680000:273), + chip / chip_tone ----
CREATE OR REPLACE FUNCTION public.public_schedule(p_slug text, p_days integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio   studios%rowtype;
  v_tz       text;
  v_window   int;
  v_days     int;
  v_from     timestamptz;
  v_to       timestamptz;
  v_cached   jsonb;
  v_payload  jsonb;
  v_classes  jsonb;
  v_state    text;
  v_next_pub timestamptz;
  v_next_any timestamptz;
  v_next_from text;
  v_limit    int := 40;   -- the fallback's "next N classes" cap (bounded for anon)
  v_name_mode text;
  v_fmt text;
  v_guar boolean;         -- 22c: does the studio run guarantees (drives the embed tint)
  v_gift boolean;
  v_priv boolean;         -- 116(c): the embed links to the private sessions page         -- 110(a): the embed links to the gift page when gift cards are on
begin
  select * into v_studio from studios where slug = lower(p_slug) and status = 'active';
  if not found then
    return jsonb_build_object('found', false);
  end if;
  v_tz := v_studio.timezone;

  select coalesce(booking_window_days, 30) into v_window
    from studio_settings where studio_id = v_studio.id;
  v_window := coalesce(v_window, 30);
  select coalesce(public_instructor_name, 'first') into v_name_mode
    from studio_settings where studio_id = v_studio.id;
  v_name_mode := coalesce(v_name_mode, 'first');
  select coalesce(time_format, '24h') into v_fmt
    from studio_settings where studio_id = v_studio.id;
  v_fmt := coalesce(v_fmt, '24h');
  select coalesce(guarantees_enabled, false) into v_guar
    from studio_settings where studio_id = v_studio.id;
  v_guar := coalesce(v_guar, false);
  select coalesce(gift_enabled, false) into v_gift
    from studio_settings where studio_id = v_studio.id;
  v_gift := coalesce(v_gift, false);
  select coalesce(private_sessions_enabled, false) into v_priv
    from studio_settings where studio_id = v_studio.id;
  v_priv := coalesce(v_priv, false);
  v_days := least(greatest(coalesce(p_days, v_window), 1), v_window);

  select payload into v_cached
    from public_schedule_cache
   where slug = v_studio.slug and days = v_days
     and computed_at > now() - interval '5 minutes';
  if v_cached is not null then
    return v_cached;
  end if;

  v_from := (date_trunc('day', now() at time zone v_tz)) at time zone v_tz;
  v_to   := (date_trunc('day', now() at time zone v_tz) + make_interval(days => v_days)) at time zone v_tz;

  if exists (
    select 1 from class_occurrences o
     where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
       and o.starts_at >= v_from and o.starts_at < v_to
       and month_published(v_studio.id, o.starts_at)
       and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id))
  ) then
    v_state := 'in_window';
  else
    select min(o.starts_at) into v_next_pub
      from class_occurrences o
     where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
       and o.starts_at >= v_to
       and month_published(v_studio.id, o.starts_at)
       and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id));
    if v_next_pub is not null then
      v_state    := 'upcoming';
      v_next_from := to_char(v_next_pub at time zone v_tz, 'YYYY-MM-DD');
    else
      select min(o.starts_at) into v_next_any
        from class_occurrences o
       where o.studio_id = v_studio.id and o.status = 'scheduled' and not o.hidden_from_members
         and o.starts_at >= v_from;
      if v_next_any is not null then
        v_state    := 'unpublished';
        v_next_from := to_char(v_next_any at time zone v_tz, 'YYYY-MM-DD');
      else
        v_state := 'empty';
      end if;
    end if;
  end if;

  if v_state in ('in_window', 'upcoming') then
    select coalesce(jsonb_agg(c order by c.starts_at), '[]'::jsonb) into v_classes
    from (
      select
        o.id,
        to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD')            as date,
        to_char(o.starts_at at time zone v_tz, 'HH24:MI')              as time,
        o.starts_at,
        ct.duration_minutes,
        ct.name                                                        as class_name,
        ct.description,
        ct.color,
        -- Decision 22(c): the effective tier, resolved the same way the member
        -- Book tab and occurrence_guarantee_run do (occurrence first, then the
        -- series, then core). The embed draws core and always with the tint and
        -- the "Always runs" chip; flex is plain.
        case when not v_guar then null
          else case
            when o.guarantee_tier is not null then o.guarantee_tier::text
            when o.flex then 'flex'
            when cs.guarantee_tier is not null then cs.guarantee_tier::text
            when cs.flex then 'flex'
            else 'core'
          end
        end                                                            as tier,
        case when o.instructor_id is null then null
             when v_name_mode = 'full' then i.display_name
             else split_part(i.display_name, ' ', 1) end              as instructor_first_name,
        i.avatar_url                                                   as instructor_avatar_url,
        r.name                                                         as room,
        o.capacity,
        greatest(o.capacity - o.booked_count, 0)                       as spaces_left,
        -- Decision 22(f): the flex state for the chip (null when not flex).
        case when (fs ->> 'flex')::boolean then (fs ->> 'paid_count')::int end       as paid_count,
        case when (fs ->> 'flex')::boolean then (fs ->> 'min_bookings')::int end     as min_bookings,
        case when (fs ->> 'flex')::boolean then (fs ->> 'reached_minimum')::boolean end as reached_minimum,
        case when (fs ->> 'flex')::boolean then (fs ->> 'committed')::boolean end    as committed,
        coalesce((fs ->> 'flex')::boolean, false)                     as flex,
        (o.booked_count >= o.capacity)                                 as full,
        -- Decision 22 (h): the member chip, the same words and tone the app
        -- draws (lib/flex-state.mjs memberClassChip, mirrored by member_chip).
        chx.chip ->> 'label'                                           as chip,
        chx.chip ->> 'tone'                                            as chip_tone,
        'https://' || v_studio.slug || '.studiior.app/class/' || o.id  as book_url
      from class_occurrences o
      join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join instructors i on i.id = o.instructor_id
      left join rooms r on r.id = o.room_id
      cross join lateral (select occurrence_flex_state_run(o.id) as fs) fsx
      cross join lateral (select member_chip(
          case when (fs ->> 'flex')::boolean then 'flex'
               when not v_guar then null
               else case
                 when o.guarantee_tier is not null then o.guarantee_tier::text
                 when o.flex then 'flex'
                 when cs.guarantee_tier is not null then cs.guarantee_tier::text
                 when cs.flex then 'flex'
                 else 'core'
               end
          end,
          coalesce((fs ->> 'paid_count')::int, 0),
          coalesce((fs ->> 'min_bookings')::int, 0),
          coalesce((fs ->> 'reached_minimum')::boolean, false),
          coalesce((fs ->> 'committed')::boolean, false),
          greatest(o.capacity - o.booked_count - occurrence_seats_held(o.id, null), 0)) as chip) chx
      where o.studio_id = v_studio.id
        and o.status = 'scheduled' and not o.hidden_from_members
        and o.starts_at >= v_from
        and (v_state = 'upcoming' or o.starts_at < v_to)
        and month_published(v_studio.id, o.starts_at)
        and (o.staffing = 'assigned' or not studio_hides_unstaffed(v_studio.id))
      order by o.starts_at
      limit case when v_state = 'upcoming' then v_limit else null end
    ) c;
  else
    v_classes := '[]'::jsonb;
  end if;

  v_payload := jsonb_build_object(
    'found', true,
    'state', v_state,
    'next_from', v_next_from,
    'window_days', v_days,
    'generated_at', now(),
    'studio', jsonb_build_object(
      'name',               v_studio.name,
      'slug',               v_studio.slug,
      'timezone',           v_tz,
      'accent_color',       v_studio.accent_color,
      'theme_preset',       v_studio.theme_preset,
      'logo_url',           v_studio.logo_url,
      'app_origin',         'https://' || v_studio.slug || '.studiior.app',
      'time_format',        v_fmt,
      'guarantees_enabled', v_guar,
      'gift_enabled',       v_gift,
      'gift_url',           case when v_gift then 'https://' || v_studio.slug || '.studiior.app/gift' end,
      'private_enabled',    v_priv,
      'private_url',        case when v_priv then 'https://' || v_studio.slug || '.studiior.app/book/private' end
    ),
    'classes', v_classes
  );

  insert into public_schedule_cache (slug, days, payload, computed_at)
  values (v_studio.slug, v_days, v_payload, now())
  on conflict (slug, days) do update
    set payload = excluded.payload, computed_at = excluded.computed_at;

  return v_payload;
end $function$;

revoke execute on function public_schedule(text, integer) from public;
grant  execute on function public_schedule(text, integer) to anon, authenticated, service_role;
delete from public_schedule_cache;

-- ---- core_classes_for_rescue: re-issued (20260833740000:2160), 22 (h) labels ----
create or replace function core_classes_for_rescue(p_occurrence_id uuid, p_booking_id uuid default null)
returns table(occurrence_id uuid, name text, starts_at timestamptz, day_label text,
              time_label text, coach_first text, n_booked int, spots_left int,
              label text, kind text)
language plpgsql stable security definer set search_path = public as $function$
declare v_src class_occurrences%rowtype; s studios%rowtype; v_fmt text;
        v_member uuid; v_core_only boolean := false; v_free boolean := false;
begin
  select * into v_src from class_occurrences where id = p_occurrence_id;
  if not found then return; end if;
  select * into s from studios where id = v_src.studio_id;
  v_fmt := coalesce((select time_format from studio_settings where studio_id = v_src.studio_id), '24h');

  -- The booking says whose list this is; only its member, the desk or the
  -- service may pass it (it leaves out the classes that member holds).
  if p_booking_id is not null and not is_service_context()
     and not coalesce(is_desk_up(v_src.studio_id), false)
     and not exists (select 1 from bookings bk join members m on m.id = bk.member_id
                      where bk.id = p_booking_id and m.user_id = auth.uid()) then
    raise exception 'that is not your booking' using errcode = 'PT403';
  end if;

  if p_booking_id is not null then
    select b.member_id,
           (b.payment_source = 'comp' and exists (select 1 from guest_passes gp
              where gp.guest_booking_id = b.id and gp.host_member_id is null))
      into v_member, v_free
      from bookings b where b.id = p_booking_id;
    v_free := coalesce(v_free, false);
    if v_free then
      v_core_only := coalesce((select free_first_core_only from studio_settings
                                where studio_id = v_src.studio_id), false);
    end if;
  end if;

  return query
  with cand as (
    select o.id,
           coalesce(nullif(o.name, ''), ct.name) as name,
           o.starts_at,
           to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon') as day_label,
           fmt_clock(o.starts_at, s.timezone, v_fmt) as time_label,
           split_part(coalesce(i.display_name, ''), ' ', 1) as coach_first,
           o.booked_count as n_booked,
           (o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id)) as spots_left,
           coalesce(o.guarantee_tier,
                    case when o.flex then 'flex'::guarantee_tier end,
                    cs.guarantee_tier,
                    case when cs.flex then 'flex'::guarantee_tier end,
                    'core') as cfg_tier,
           g.tier as eff_tier, g.minimum,
           o.flex_reached_minimum_at is not null or o.committed_at is not null as running
      from class_occurrences o
      join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join instructors i on i.id = o.instructor_id
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.studio_id = v_src.studio_id
       and o.id <> p_occurrence_id
       and o.status = 'scheduled'
       and not o.hidden_from_members
       and not coalesce(o.is_private, false)
       and occurrence_published(o.id)
       and o.starts_at > now()
       and o.starts_at >= v_src.starts_at
       and o.starts_at < v_src.starts_at + interval '7 days'
       and (o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id)) >= 1
       and (v_member is null or not exists (
             select 1 from bookings mb where mb.occurrence_id = o.id and mb.member_id = v_member
                and mb.status in ('booked','attended','pending_payment','waitlisted')))
  ),
  short as (
    select c.*, (c.minimum - occurrence_paid_count_run(c.id)) as need
      from cand c
     where not v_core_only
       and c.eff_tier = 'flex' and not c.running and coalesce(c.minimum, 0) > 0
  ),
  one_short as (
    select s1.*, row_number() over (order by s1.starts_at) as rn
      from short s1 where s1.need = 1
  ),
  two_short as (
    select s2.*, row_number() over (order by s2.starts_at) as rn
      from short s2 where s2.need = 2
  ),
  n1 as (select count(*)::int as n from one_short),
  core as (
    select c.*, row_number() over (order by (c.n_booked > 0) desc, c.starts_at) as rn
      from cand c where c.cfg_tier = 'core'
  ),
  picked as (
    select o1.id, o1.name, o1.starts_at, o1.day_label, o1.time_label, o1.coach_first,
           o1.n_booked, o1.spots_left, '1 more to go'::text as label, 'flex'::text as kind,
           1 as grp, o1.rn
      from one_short o1
    union all
    select t2.id, t2.name, t2.starts_at, t2.day_label, t2.time_label, t2.coach_first,
           t2.n_booked, t2.spots_left, '2 more to go', 'flex', 2, t2.rn
      from two_short t2, n1
     where n1.n + t2.rn <= 4 and n1.n < 4
    union all
    select k.id, k.name, k.starts_at, k.day_label, k.time_label, k.coach_first,
           k.n_booked, k.spots_left, 'Always runs', 'core', 3, k.rn
      from core k
  )
  select p.id, p.name, p.starts_at, p.day_label, p.time_label, p.coach_first,
         p.n_booked, p.spots_left, p.label, p.kind
    from picked p
   order by p.grp, p.rn
   limit 8;
end $function$;

revoke execute on function core_classes_for_rescue(uuid, uuid) from public, anon;
grant  execute on function core_classes_for_rescue(uuid, uuid) to authenticated, service_role;

-- ---- queue_plan_purchased_run: re-issued (20260833800000:86), + the Barkada arm ----
create or replace function queue_plan_purchased_run(p_payment_id uuid, p_renewal boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare p payments%rowtype; ms memberships%rowtype; mp membership_plans%rowtype; m members%rowtype;
        v_tz text; v_cr text; v_valid text; v_start text; v_end text; v_ren text;
        gp group_purchases%rowtype; v_group_line text; v_group_html text; v_url text;
begin
  select * into p from payments where id = p_payment_id;
  if p.id is null or p.member_id is null then return null; end if;
  if p.membership_id is null and p.group_purchase_id is null then return null; end if;
  select * into m from members where id = p.member_id;
  if m.user_id is null or m.deleted_at is not null then return null; end if;   -- an account only
  select timezone into v_tz from studios where id = p.studio_id;

  -- Decision 121 (a): a Barkada purchase. No membership; the group purchase
  -- says how many people it covers and until when it can be booked.
  if p.group_purchase_id is not null then
    select * into gp from group_purchases where id = p.group_purchase_id;
    if gp.id is null then return null; end if;
    select * into mp from membership_plans where id = gp.plan_id;
    v_url := member_portal_url(p.studio_id, '/group/' || gp.id::text);
    v_group_line := 'Your Barkada covers ' || gp.group_size || ' people: you and '
      || (gp.group_size - 1) || case when gp.group_size - 1 = 1 then ' friend' else ' friends' end
      || '. To add them, open your group page, pick a class, and enter their email addresses: '
      || v_url || '. Each friend gets an invite to finish their booking.';
    v_group_html := '<p>Your Barkada covers ' || gp.group_size || ' people: you and '
      || (gp.group_size - 1) || case when gp.group_size - 1 = 1 then ' friend' else ' friends' end
      || '. To add them, open <a href="' || v_url || '">your group page</a>, pick a class, and enter their email addresses. Each friend gets an invite to finish their booking.</p>';
    return queue_notification(p.studio_id, p.member_id, 'plan_purchased',
      jsonb_build_object(
        'first_name', coalesce(nullif(m.preferred_name, ''), m.first_name, 'there'),
        'plan_name', mp.name,
        'plan_status', 'ready 🎀',
        'credits_line', 'One class together for ' || gp.group_size || ' people',
        'valid_line', 'Book it by ' || to_char(gp.expires_on, 'FMDD Mon YYYY'),
        'starts_on', '', 'expires_on', to_char(gp.expires_on, 'FMDD Mon YYYY'), 'renews_on', '',
        'paid_line', plan_paid_line(p.amount_cents, p.currency::text, p.method, p.provider::text, p.source,
                                    p.credit_applied_cents, p.discount_cents, p.list_price_cents, p.discount_code),
        'group_line', E'\n\n' || v_group_line,
        'group_html', v_group_html,
        'group_url', v_url,
        'book_url', v_url,
        'receipt_url', member_portal_url(p.studio_id, '/receipts/' || p.id::text || '.pdf'),
        'studio_name', (select name from studios where id = p.studio_id)),
      'plan_purchased:' || p.id::text);
  end if;

  select * into ms from memberships where id = p.membership_id;
  if coalesce(ms.complimentary, false) then return null; end if;
  select * into mp from membership_plans where id = ms.plan_id;
  if mp.type = 'group' then return null; end if;

  v_cr := case
    when mp.type = 'recurring' and ms.credits_remaining is null then 'Unlimited classes'
    when mp.type = 'recurring' then ms.credits_remaining::text
         || case when ms.credits_remaining = 1 then ' class' else ' classes' end
         || ' a ' || coalesce(mp.billing_interval::text, 'month')
    else coalesce(ms.credits_remaining, mp.credits, 1)::text
         || case when coalesce(ms.credits_remaining, mp.credits, 1) = 1 then ' class' else ' classes' end
  end;
  v_start := to_char(ms.starts_on, 'FMDD Mon YYYY');
  v_end   := to_char(ms.expires_on, 'FMDD Mon YYYY');
  v_ren   := to_char(coalesce(ms.renews_on, (ms.current_period_end at time zone v_tz)::date), 'FMDD Mon YYYY');
  v_valid := case
    when mp.type = 'recurring' and v_ren is not null then 'Renews ' || v_ren
    when v_end is not null then 'Valid from ' || coalesce(v_start, 'today') || ' to ' || v_end
    else 'Valid from ' || coalesce(v_start, 'today') || ', no expiry' end;

  return queue_notification(p.studio_id, p.member_id, 'plan_purchased',
    jsonb_build_object(
      'first_name', coalesce(nullif(m.preferred_name, ''), m.first_name, 'there'),
      'plan_name', mp.name,
      'plan_status', case when p_renewal then 'renewed' else 'ready 🎀' end,
      'credits_line', v_cr, 'valid_line', v_valid,
      'starts_on', coalesce(v_start, ''), 'expires_on', coalesce(v_end, ''),
      'renews_on', case when mp.type = 'recurring' then coalesce(v_ren, '') else '' end,
      'paid_line', plan_paid_line(p.amount_cents, p.currency::text, p.method, p.provider::text, p.source,
                                  p.credit_applied_cents, p.discount_cents, p.list_price_cents, p.discount_code),
      'group_line', '', 'group_html', '',
      'book_url', member_portal_url(p.studio_id, '/book'),
      'receipt_url', member_portal_url(p.studio_id, '/receipts/' || p.id::text || '.pdf'),
      'studio_name', (select name from studios where id = p.studio_id)),
    'plan_purchased:' || p.id::text);
end $$;
revoke execute on function queue_plan_purchased_run(uuid, boolean) from public, anon, authenticated;
grant  execute on function queue_plan_purchased_run(uuid, boolean) to service_role;

-- ===========================================================================
-- tg_group_plan_purchased: a succeeded Barkada payment sends plan_purchased
-- once (dedupe on the payment). A guest /buy purchase keeps its own emails.
-- ===========================================================================
create or replace function tg_group_plan_purchased()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.group_purchase_id is null or new.member_id is null or new.status <> 'succeeded' then
    return null;
  end if;
  if tg_op = 'UPDATE' and old.status = 'succeeded' then return null; end if;
  if new.reference is not null and exists (
       select 1 from xendit_purchases xp
        where xp.xendit_payment_id = new.reference and xp.buyer_email is not null) then
    return null;
  end if;
  perform queue_plan_purchased_run(new.id, false);
  return null;
end $$;
revoke execute on function tg_group_plan_purchased() from public, anon, authenticated;
drop trigger if exists payments_group_plan_purchased on payments;
create trigger payments_group_plan_purchased
  after insert or update of status on payments
  for each row when (new.group_purchase_id is not null)
  execute function tg_group_plan_purchased();

-- ---- template_sample_context: re-issued (20260833800000:1799), + group_line ----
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

  return jsonb_build_object(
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
  || jsonb_build_object('group_line', '', 'group_html', '');
end $function$;


-- ---- plan_purchased: + {group_line} in the platform default and Reform override ----
update notification_templates
   set text_body = replace(text_body, E'{paid_line}.\n\nBook a class', E'{paid_line}.{group_line}\n\nBook a class'),
       html_body = replace(html_body, '<p>{paid_line}.</p>', '<p>{paid_line}.</p>{group_line}')
 where key = 'plan_purchased' and text_body not like '%{group_line}%';
update notification_templates_overrides
   set body = replace(body, E'{paid_line}.\n\n[Book a class]', E'{paid_line}.{group_line}\n\n[Book a class]'),
       body_html = replace(body_html, '<p>{paid_line}.</p>', '<p>{paid_line}.</p>{group_line}')
 where key = 'plan_purchased' and body not like '%{group_line}%'
   and studio_id in (select id from studios where slug = 'reformcollective');
do $$
begin
  if exists (select 1 from notification_templates where key = 'plan_purchased'
              and (text_body not like '%{group_line}%' or html_body not like '%{group_line}%')) then
    raise exception 'plan_purchased default did not take {group_line}';
  end if;
  if exists (select 1 from notification_templates_overrides o join studios s on s.id = o.studio_id
              where o.key = 'plan_purchased' and s.slug = 'reformcollective'
                and (o.body not like '%{group_line}%' or o.body_html not like '%{group_line}%')) then
    raise exception 'plan_purchased Reform override did not take {group_line}';
  end if;
end $$;

-- Anon stays EXACTLY FIFTEEN.
do $$
declare n int;
begin
  select count(*) into n
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public'
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb');
  if n <> 15 then
    raise exception 'anon surface is % functions, expected exactly 15', n;
  end if;
end $$;
