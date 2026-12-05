-- creates: book_window_occurrences(timestamptz, timestamptz)
-- re-issues: member_book_list(uuid, uuid, timestamptz, timestamptz, timestamptz, timestamptz, date, date), member_flex_states(uuid, timestamptz, timestamptz, uuid)
--
-- Step 33, Decision 126 (b): Book opens from the phone, the server catches up.
-- The database half (the cached rows are app only):
--   * book_window_occurrences(from, to): the classes the caller may read in a
--     window, exactly the rows class_occurrences' four read rules
--     (occ_staff_read, occ_member_read, occ_member_own_read, occ_manager_write)
--     give them, worked out with month_published() once per studio and month
--     and studio_hides_unstaffed() once per studio, never once per row. It is
--     SECURITY DEFINER so the per-row rule checks do not run; every row it
--     returns is one the same caller already reads through row security, and a
--     caller with no session gets nothing (every auth_* set is empty).
--     test/schedule_perf_test.sql proves it equal to the row-security read for
--     a member, a member with bookings in unpublished, cancelled and hidden
--     classes, front desk, a manager, an owner, an instructor and a stranger.
--   * member_book_list (SECURITY INVOKER, unchanged otherwise): the classes are
--     read ONCE, through book_window_occurrences, for the window and the week
--     together; the list, the locations lookup and the week dots come from that
--     one read. The coach and class photo URLs move off every row into one
--     lookup, 'photos' {coaches: {instructor_id: avatar_url}, class_types:
--     {class_type_id: image_url}}; each row keeps instructors.display_name and
--     class_types.image_focus_x / image_focus_y. Every other key is unchanged.
--     The joins to instructors, class_types, class_series, rooms and locations
--     still run under the member's own row security, as before.
--   * member_flex_states: month_published() once per month of the window, the
--     paid count for every class in one grouped read, and the book-by time
--     (Decision 129) computed for all held-open classes in the same statement
--     with the studio's zone and clock format read once. Same signature, guard,
--     filters and output. late_flex_book_by_run is NOT re-issued: it stays the
--     one-class form for its one-class callers (occurrence_flex_state_run), and
--     the expression here is its expression.
--
-- Byte-faithful re-issues from the newest definitions:
--   member_book_list   20260833870000_step18_class_sheet_speed.sql
--   member_flex_states 20260833930000_decision132_133_sale_window_coach_join.sql
-- Grants: create or replace keeps both re-issued functions' grants; the new
-- function is closed and then granted to authenticated and service_role (the
-- invoker list calls it as the member). No new anon function: the anon surface
-- stays exactly sixteen (asserted below).

-- ---------------------------------------------------------------- book_window_occurrences
create or replace function public.book_window_occurrences(p_from timestamptz, p_to timestamptz)
returns setof class_occurrences
language sql stable security definer set search_path = public
as $$
  with staff as (select s from auth_staff_studios() s),
       desk  as (select s from auth_desk_studios() s),
       mgr   as (select s from auth_manager_studios() s),
       mem   as (select s from auth_member_studios() s),
       mids  as (select s from auth_member_ids() s),
       -- Every row any one of the four rules could pass: the caller's studios,
       -- or a class the caller's member rows booked or checked in to.
       cand as (
         select o.id, o.studio_id, o.starts_at,
                date_trunc('month', o.starts_at at time zone st.timezone) as m
           from class_occurrences o
           join studios st on st.id = o.studio_id
          where o.starts_at >= p_from and o.starts_at < p_to
            and (o.studio_id in (select s from staff)
                 or o.studio_id in (select s from mgr)
                 or o.studio_id in (select s from mem)
                 or exists (select 1 from bookings b
                             where b.occurrence_id = o.id and b.member_id in (select s from mids))
                 or exists (select 1 from check_ins c
                             where c.occurrence_id = o.id and c.member_id in (select s from mids)))),
       -- month_published() once per studio and month (it reads only the month).
       months as (
         select c.studio_id, c.m, month_published(c.studio_id, min(c.starts_at)) as pub
           from cand c group by c.studio_id, c.m),
       -- studio_hides_unstaffed() once per studio. A null (no settings row)
       -- excludes an unstaffed class, exactly as NOT null does in occ_member_read.
       hides as (
         select d.studio_id, coalesce(studio_hides_unstaffed(d.studio_id), true) as hides
           from (select distinct studio_id from cand) d)
  select o.*
    from cand c
    join class_occurrences o on o.id = c.id
    join months mo on mo.studio_id = c.studio_id and mo.m = c.m
    join hides h on h.studio_id = c.studio_id
   where (o.studio_id in (select s from staff)
          and (o.studio_id in (select s from desk) or mo.pub))
      or (o.studio_id in (select s from mem)
          and o.status = 'scheduled' and mo.pub
          and (o.staffing = 'assigned' or not h.hides)
          and not o.hidden_from_members)
      or exists (select 1 from bookings b
                  where b.occurrence_id = o.id and b.member_id in (select s from mids))
      or exists (select 1 from check_ins c2
                  where c2.occurrence_id = o.id and c2.member_id in (select s from mids))
      or o.studio_id in (select s from mgr);
$$;

-- ---------------------------------------------------------------- member_book_list
-- Item 4: member_book_list. The Book list's 17 reads in one call. It is
-- SECURITY INVOKER on purpose: every read runs under the member's own row
-- security, exactly as the 17 separate reads did, and every function it calls
-- keeps its own guard. One read failing reads as null, as one failed read did
-- in the old Promise.all. last_action is the newest change to the member's
-- own bookings, payments, plans and checkouts: the client sheet cache keys on
-- it (item 3), so any booking, cancel, hold or purchase drops the cache.
-- Decision 126 (b): the classes are read once (book_window_occurrences) for the
-- list, the locations and the week dots, and the photo URLs come in one lookup.
create or replace function public.member_book_list(
  p_studio_id uuid, p_member_id uuid, p_from timestamptz, p_to timestamptz,
  p_week_from timestamptz, p_week_to timestamptz, p_week_start date, p_week_end date)
returns jsonb
language plpgsql stable security invoker set search_path = public as $$
declare
  r jsonb := '{}'::jsonb;
  v jsonb;
  v_occ class_occurrences[];
begin
  -- Decision 126 (b): ONE read of the classes, for the window and the week.
  begin
    select coalesce(array_agg(x), '{}') into v_occ
      from book_window_occurrences(least(p_from, p_week_from), greatest(p_to, p_week_to)) x;
  exception when others then v_occ := null; end;

  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', o.id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
             'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
             'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
             'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'location_id', l.id,
             'instructors', case when i.id is null then null else jsonb_build_object('display_name', i.display_name) end,
             'class_types', case when ct.id is null then null else jsonb_build_object('image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y) end,
             'class_series', case when cs.id is null then null else jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex) end,
             'rooms', case when rm.id is null then null else jsonb_build_object('name', rm.name) end)
             order by o.starts_at), '[]'::jsonb),
           jsonb_build_object(
             'coaches', coalesce(jsonb_object_agg(i.id, i.avatar_url) filter (where i.id is not null and i.avatar_url is not null), '{}'::jsonb),
             'class_types', coalesce(jsonb_object_agg(ct.id, ct.image_url) filter (where ct.id is not null and ct.image_url is not null), '{}'::jsonb))
      into v, r
      from unnest(v_occ) o
      left join instructors i on i.id = o.instructor_id
      left join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join rooms rm on rm.id = o.room_id
      left join locations l on l.id = o.location_id
     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to;
    r := jsonb_build_object('occurrences', v, 'photos', r);
  exception when others then r := jsonb_build_object('occurrences', null, 'photos', '{}'::jsonb); end;

  -- Each location once, not once per class.
  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_object_agg(l.id, jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
             'self_checkin_requires_location', l.self_checkin_requires_location)), '{}'::jsonb)
      into v from locations l
     where l.id in (select o.location_id from unnest(v_occ) o
                     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to);
    r := r || jsonb_build_object('locations', v);
  exception when others then r := r || jsonb_build_object('locations', '{}'::jsonb); end;

  begin
    if v_occ is null then raise exception 'the class read failed'; end if;
    select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'starts_at', o.starts_at)), '[]'::jsonb) into v
      from unnest(v_occ) o where o.starts_at >= p_week_from and o.starts_at < p_week_to;
    r := r || jsonb_build_object('week', v);
  exception when others then r := r || jsonb_build_object('week', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]'::jsonb) into v
      from class_types where status = 'active';
    r := r || jsonb_build_object('types', v);
  exception when others then r := r || jsonb_build_object('types', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'display_name', display_name) order by display_name), '[]'::jsonb) into v
      from instructors where status = 'active';
    r := r || jsonb_build_object('instructors', v);
  exception when others then r := r || jsonb_build_object('instructors', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'status', status, 'occurrence_id', occurrence_id,
             'waitlist_position', waitlist_position)), '[]'::jsonb) into v
      from bookings where member_id = p_member_id and status in ('booked', 'waitlisted', 'attended');
    r := r || jsonb_build_object('mine', v);
  exception when others then r := r || jsonb_build_object('mine', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('starts_on', starts_on, 'ends_on', ends_on,
             'starts_at_time', starts_at_time, 'ends_at_time', ends_at_time, 'reason', reason)), '[]'::jsonb) into v
      from studio_closures where starts_on <= p_week_end and ends_on >= p_week_start;
    r := r || jsonb_build_object('closures', v);
  exception when others then r := r || jsonb_build_object('closures', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_peak_slots(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('peak', v);
  exception when others then r := r || jsonb_build_object('peak', null); end;

  begin r := r || jsonb_build_object('horizon', timetable_horizon(p_studio_id));
  exception when others then r := r || jsonb_build_object('horizon', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from occurrence_holds(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('holds', v);
  exception when others then r := r || jsonb_build_object('holds', null); end;

  begin r := r || jsonb_build_object('free_elig', free_first_eligibility(p_studio_id, p_member_id));
  exception when others then r := r || jsonb_build_object('free_elig', null); end;

  begin r := r || jsonb_build_object('announcements', member_announcements(p_studio_id));
  exception when others then r := r || jsonb_build_object('announcements', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from free_first_class_list(p_studio_id) x;
    r := r || jsonb_build_object('free_list', v);
  exception when others then r := r || jsonb_build_object('free_list', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('occurrence_id', occurrence_id)), '[]'::jsonb) into v
      from check_ins where member_id = p_member_id and checked_in_at >= p_from and checked_in_at < p_to;
    r := r || jsonb_build_object('checkins', v);
  exception when others then r := r || jsonb_build_object('checkins', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_pending_bookings(p_studio_id) x;
    r := r || jsonb_build_object('pending', v);
  exception when others then r := r || jsonb_build_object('pending', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_reservation_dues(p_studio_id) x;
    r := r || jsonb_build_object('dues', v);
  exception when others then r := r || jsonb_build_object('dues', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_flex_states(p_studio_id, p_from, p_to, null) x;
    r := r || jsonb_build_object('flex', v);
  exception when others then r := r || jsonb_build_object('flex', null); end;

  begin r := r || jsonb_build_object('coverage', member_coverage_window(p_studio_id, p_from, p_to));
  exception when others then r := r || jsonb_build_object('coverage', null); end;

  select to_jsonb(greatest(
           (select max(updated_at) from bookings where member_id = p_member_id),
           (select max(updated_at) from payments where member_id = p_member_id),
           (select max(updated_at) from memberships where member_id = p_member_id),
           (select max(updated_at) from xendit_purchases where member_id = p_member_id)))
    into v;
  r := r || jsonb_build_object('last_action', v);
  return r;
end $$;

-- ---------------------------------------------------------------- member_flex_states
CREATE OR REPLACE FUNCTION public.member_flex_states(p_studio_id uuid, p_from timestamp with time zone, p_to timestamp with time zone, p_occurrence_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(occurrence_id uuid, paid_count integer, min_bookings integer, reached_minimum boolean, committed boolean, book_by text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; v_flex boolean; v_min int; v_hides boolean; v_tz text; v_fmt text;
begin
  select id into v_member from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null;
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select coalesce(s.flex_enabled, false), s.flex_min_bookings into v_flex, v_min
    from studio_settings s where s.studio_id = p_studio_id;
  if not coalesce(v_flex, false) then return; end if;
  v_hides := coalesce(studio_hides_unstaffed(p_studio_id), false);
  -- Decision 126 (b): the studio's zone and clock format, read once.
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  v_fmt := coalesce((select ss.time_format from studio_settings ss
                      where ss.studio_id = p_studio_id), '24h');
  return query
    with cand as (
      select o.id, o.held_open_until, o.committed_at, o.minimum_bookings,
             ser.minimum_bookings as ser_min, o.flex_reached_minimum_at,
             o.starts_at, date_trunc('month', o.starts_at at time zone v_tz) as m
        from class_occurrences o
        left join class_series ser on ser.id = o.series_id
       where o.studio_id = p_studio_id
         and o.starts_at >= p_from and o.starts_at < p_to
         and o.status = 'scheduled'
         and not o.hidden_from_members
         and not coalesce(o.is_private, false)
         and coalesce(o.guarantee_tier,
                      case when o.flex then 'flex'::guarantee_tier end,
                      ser.guarantee_tier,
                      case when ser.flex then 'flex'::guarantee_tier end,
                      'core'::guarantee_tier) = 'flex'
         and (o.staffing = 'assigned' or not v_hides
              or exists (select 1 from bookings bm
                          where bm.occurrence_id = o.id and bm.member_id = v_member
                            and bm.status <> 'cancelled'))
         and (p_occurrence_id is null or o.id = p_occurrence_id)),
    pm as (
      -- Decision 126 (b): month_published() once per month that has a class
      -- in range (the months come from the classes, so an open-ended window,
      -- the class sheet's -infinity to infinity, stays one month).
      select c.m, month_published(p_studio_id, min(c.starts_at)) as pub
        from cand c group by c.m),
    sel as (
      select c.* from cand c join pm on pm.m = c.m and pm.pub),
    paid as (
      -- Decision 126 (b): every class's paid count in one grouped read.
      select b.occurrence_id as occ, count(*)::int as n
        from bookings b
        join sel on sel.id = b.occurrence_id
       where b.status in ('booked','attended','no_show','pending_payment')
         -- Decision 133: a coach's join booking never counts.
         and not coalesce(b.is_join, false)
         and not (coalesce(b.payment_source = 'drop_in', false)
                  and not exists (select 1 from payments pmt
                                   where pmt.booking_id = b.id
                                     and pmt.status in ('succeeded','partially_refunded')))
       group by b.occurrence_id)
    select sel.id,
           coalesce(paid.n, 0),
           -- Decision 129: a held-open class's minimum is 1.
           case when sel.held_open_until is not null and sel.committed_at is null then 1
                else coalesce(sel.minimum_bookings, sel.ser_min, v_min, 1) end,
           sel.flex_reached_minimum_at is not null, sel.committed_at is not null,
           -- Decision 129's book-by time (late_flex_book_by_run's expression),
           -- for every held-open class in this one statement.
           case when sel.held_open_until is not null and sel.committed_at is null
                then fmt_clock(sel.held_open_until, v_tz, v_fmt) end
      from sel
      left join paid on paid.occ = sel.id;
end $function$;

-- ---------------------------------------------------------------- grants and the anon surface
do $$
declare n int := 0; r record;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname = 'book_window_occurrences' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to authenticated, service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'expected 1 book_window_occurrences, matched %', n; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('anon', 'book_window_occurrences(timestamptz, timestamptz)', 'execute')
     or has_function_privilege('anon', 'member_book_list(uuid, uuid, timestamptz, timestamptz, timestamptz, timestamptz, date, date)', 'execute')
     or has_function_privilege('anon', 'member_flex_states(uuid, timestamptz, timestamptz, uuid)', 'execute') then
    raise exception 'a Book list function is anon-callable';
  end if;
  if not has_function_privilege('authenticated', 'book_window_occurrences(timestamptz, timestamptz)', 'execute')
     or not has_function_privilege('authenticated', 'member_book_list(uuid, uuid, timestamptz, timestamptz, timestamptz, timestamptz, date, date)', 'execute')
     or not has_function_privilege('authenticated', 'member_flex_states(uuid, timestamptz, timestamptz, uuid)', 'execute') then
    raise exception 'a Book list function lost its authenticated grant';
  end if;
end $$;
