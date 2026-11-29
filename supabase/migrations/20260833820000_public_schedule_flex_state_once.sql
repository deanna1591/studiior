-- re-issues: public_schedule(text, integer)
--
-- Fix forward for 20260833810000 (Step 14e). public_schedule read the lateral
-- `(select occurrence_flex_state_run(o.id) as fs)` nine times per class, and
-- Postgres inlined the subquery, so the function ran once per READ: 5,777 calls
-- for 630 classes on Reform, 3.3 s, past anon's 3 s statement_timeout, and the
-- Webflow embed read "Could not load the schedule". `offset 0` makes the lateral
-- an optimisation fence, so it runs once per class. Byte-faithful from
-- 20260833810000 otherwise. anon stays EXACTLY FIFTEEN.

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
      cross join lateral (select occurrence_flex_state_run(o.id) as fs offset 0) fsx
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

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
  if n <> 15 then raise exception 'anon surface is %, expected 15', n; end if;
end $$;
