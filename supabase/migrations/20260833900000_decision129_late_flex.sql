-- creates: late_flex_running_run(uuid), late_flex_anchor_run(uuid), late_flex_hold_anchor_run(uuid), late_flex_words(text[]), late_flex_book_by_run(uuid), late_flex_notice_run(uuid, boolean), late_flex_collapse_run(uuid), sweep_late_flex()
-- re-issues: occurrence_guarantee_run(uuid), flex_deadline_for_run(uuid), evaluate_commitment(uuid), sweep_commitments(), instructor_digest_block(uuid, uuid, date), member_chip(text, integer, integer, boolean, boolean, integer, text), occurrence_flex_state_run(uuid), public_schedule(text, integer), member_flex_states(uuid, timestamptz, timestamptz, uuid), free_first_eligible_classes_run(uuid, uuid, integer), free_first_class_list(uuid), set_occurrence_day_tier(uuid, text, boolean), push_templates(), tg_audit_guarantee_settings(), pay_statement(uuid, uuid)
-- =============================================================================
-- Decision 129 (Step 21): "Coach is in". A flex class straight after a running
-- class with the same coach is held open at its flex cut-off instead of being
-- cancelled, and stays bookable until a final cut-off (start minus
-- late_flex_cutoff_minutes, default 60, 0 = off). One paid booking confirms it;
-- none cancels it at the final cut-off; an empty held-open class whose anchor
-- is cancelled goes with it.
--
-- Every setting read is in coalesce. Re-issues are byte-faithful from the newest
-- definitions plus the marked Decision 129 edits; _run twins kept. Anon surface
-- unchanged: exactly sixteen.
-- =============================================================================

-- =============================================================================
-- 1. Columns
-- =============================================================================
alter table studio_settings
  add column if not exists late_flex_cutoff_minutes int not null default 60;
alter table studio_settings
  add constraint studio_settings_late_flex_cutoff_minutes_range
  check (late_flex_cutoff_minutes between 0 and 720);
comment on column studio_settings.late_flex_cutoff_minutes is
  'Decision 129: flex classes right after a running class by the same coach stay bookable until this many minutes before they start. 0 turns this off.';

alter table class_occurrences
  add column if not exists held_open_until timestamptz,
  add column if not exists held_open_anchor_id uuid references class_occurrences(id) on delete set null;
comment on column class_occurrences.held_open_until is
  'Decision 129: the final cut-off of a flex class held open because the class before it (same coach, within 15 minutes) is running. Null when not held open.';
comment on column class_occurrences.held_open_anchor_id is
  'Decision 129: the running class this one was held open behind.';
create index if not exists class_occurrences_held_open_idx
  on class_occurrences (held_open_until)
  where held_open_until is not null and status = 'scheduled' and committed_at is null;

-- The public timetable cache is busted when a class is held open or released.
drop trigger if exists class_occurrences_public_schedule_bust on class_occurrences;
CREATE TRIGGER class_occurrences_public_schedule_bust AFTER INSERT OR DELETE OR UPDATE OF status, starts_at, ends_at, instructor_id, room_id, capacity, hidden_from_members, guarantee_tier, flex, minimum_bookings, name, class_type_id, cancellation_cause, committed_at, flex_reached_minimum_at, held_open_until ON public.class_occurrences FOR EACH ROW EXECUTE FUNCTION tg_public_schedule_bust();

-- =============================================================================
-- 2. The guarantee: a held-open class has a minimum of 1 and its final cut-off
-- =============================================================================
CREATE OR REPLACE FUNCTION public.occurrence_guarantee_run(p_occurrence_id uuid)
 RETURNS TABLE(tier guarantee_tier, minimum integer, cutoff_at timestamp with time zone, cutoff_shape text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; ser class_series%rowtype;
        s studio_settings%rowtype; v_tz text; v_tier guarantee_tier;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return; end if;
  select * into s from studio_settings where studio_id = o.studio_id;
  select timezone into v_tz from studios where id = o.studio_id;
  if o.series_id is not null then
    select * into ser from class_series where id = o.series_id;
  end if;

  -- The boolean is the COMPATIBILITY SURFACE and is read here, not ignored.
  -- Decision 21's writers, the existing screens and any hand-written row set
  -- `flex` and nothing else; a resolver that only looked at the new column
  -- would quietly demote every one of them to core — which is a class that
  -- cancels for want of one booking becoming a class somebody is paid a holding
  -- rate for. Occurrence column, occurrence boolean, series column, series
  -- boolean, then core.
  v_tier := coalesce(
    o.guarantee_tier,
    case when o.flex then 'flex'::guarantee_tier end,
    ser.guarantee_tier,
    case when ser.flex then 'flex'::guarantee_tier end,
    'core'::guarantee_tier);

  -- TWO SWITCHES, NOT ONE, and collapsing them breaks Decision 21.
  --
  -- flex_enabled has governed flex evaluation since Decision 21 and goes on
  -- doing exactly that. guarantees_enabled is Decision 22's own switch and
  -- governs CORE. A studio already running flex therefore keeps working
  -- untouched without opting into anything, and — the half that matters more —
  -- does not silently acquire core evaluation on every other class it runs.
  --
  -- A tier whose switch is off resolves to 'always': it runs, nothing evaluates
  -- it, nothing is owed for it not running. That is exactly what a studio that
  -- has never heard of this feature already experiences, and saying it once
  -- here rather than filtering in five callers is what makes "sees no change"
  -- true rather than merely intended.
  if v_tier = 'core' and not coalesce(s.guarantees_enabled, false) then
    return query select 'always'::guarantee_tier, 0, null::timestamptz, 'none'::text;
    return;
  elsif v_tier = 'flex' and not coalesce(s.flex_enabled, false) then
    return query select 'always'::guarantee_tier, 0, null::timestamptz, 'none'::text;
    return;
  end if;

  if v_tier = 'always' then
    -- ALWAYS STILL COMMITS, at the moment the class starts.
    --
    -- It has no minimum to reach, but it does need a terminal transition, because
    -- that is where pay is written and locked. Without one an 'always' class
    -- would be the only tier nobody is ever paid for. Nothing in this codebase
    -- moves a class to status 'completed' — only the demo generator and the seed
    -- ever write that value — so the class's own start time is the honest
    -- boundary, and the headcount at that moment is what it ran with.
    --
    -- The distinction from a demoted tier is the SHAPE: 'at_start' is a real
    -- always-tier class that will commit, 'none' is a studio with the switch off
    -- and nothing to evaluate at all.
    return query select v_tier, 0,
      case when coalesce(s.guarantees_enabled, false) or coalesce(s.flex_enabled, false)
           then o.starts_at end,
      case when coalesce(s.guarantees_enabled, false) or coalesce(s.flex_enabled, false)
           then 'at_start' else 'none' end::text;
  elsif v_tier = 'core' then
    return query select v_tier,
      coalesce(o.core_min_bookings, ser.core_min_bookings, s.core_min_bookings, 1),
      -- A ROLLING OFFSET from the class. Nothing to convert: an interval before
      -- an instant is the same instant in every timezone.
      o.starts_at - make_interval(hours => coalesce(ser.core_cutoff_hours, s.core_cutoff_hours, 12)),
      'hours_before'::text;
  else
    -- Decision 129: a class held open behind a running class (coach is in) has
    -- a minimum of 1 and its final cut-off. The 'late_flex' shape tells the
    -- minute sweep's decisions apart from the normal flex cut-off.
    if o.held_open_until is not null then
      return query select v_tier, 1, o.held_open_until, 'late_flex'::text;
      return;
    end if;
    return query select v_tier,
      coalesce(o.minimum_bookings, ser.minimum_bookings, s.flex_min_bookings, 1),
      case
        when s.flex_deadline_mode = 'hours_before'
          then o.starts_at - make_interval(hours => s.flex_deadline_hours)
        -- The night before at the studio's own clock time, computed by taking
        -- the class's LOCAL date, stepping back a day and pinning the time, then
        -- interpreting that back in the zone. Never by subtracting an interval,
        -- which drifts an hour across a clock change — 20:00 stays 20:00.
        else ((((o.starts_at at time zone v_tz)::date - 1) + s.flex_deadline_time)
              at time zone v_tz)
      end,
      coalesce(s.flex_deadline_mode, 'previous_day_at')::text;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.flex_deadline_for_run(p_occurrence_id uuid)
 RETURNS TABLE(deadline_at timestamp with time zone, mode text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; g record;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or not coalesce(o.flex, false)
     or o.committed_at is not null or o.status <> 'scheduled'
     -- Decision 129: a held-open class confirms on the first paid booking, so a
     -- member booking it is never told "we'll confirm by".
     or o.held_open_until is not null then
    return query select null::timestamptz, 'none'::text;
    return;
  end if;
  select * into g from occurrence_guarantee_run(p_occurrence_id);
  if g.tier <> 'flex' or g.cutoff_at is null then
    return query select null::timestamptz, 'none'::text;
    return;
  end if;
  return query select g.cutoff_at, g.cutoff_shape;
end $function$;

-- =============================================================================
-- 3. The new helpers (service-only)
-- =============================================================================

-- Running: scheduled and core, always-runs, a confirmed flex class, or a flex
-- class itself held open.
create or replace function late_flex_running_run(p_occurrence_id uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce((
    select o.status = 'scheduled'
           and (g.tier in ('core', 'always')
                or o.committed_at is not null
                or o.flex_reached_minimum_at is not null
                or o.held_open_until is not null)
      from class_occurrences o
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.id = p_occurrence_id), false);
$$;

-- The anchor: the latest scheduled class with the same instructor in the same
-- studio that ends at or before this class starts, no more than 15 minutes
-- before it (fixed, not the adjacency setting). Returned only when it is
-- running. After only: a class later in the day never anchors an earlier one.
create or replace function late_flex_anchor_run(p_occurrence_id uuid)
returns uuid
language plpgsql stable security definer set search_path = public
as $$
declare o class_occurrences%rowtype; v_anchor uuid;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or o.instructor_id is null then return null; end if;
  select a.id into v_anchor
    from class_occurrences a
   where a.studio_id = o.studio_id
     and a.instructor_id = o.instructor_id
     and a.id <> o.id
     and a.status = 'scheduled'
     and a.ends_at <= o.starts_at
     and a.ends_at >= o.starts_at - interval '15 minutes'
   order by a.ends_at desc, a.starts_at desc
   limit 1;
  if v_anchor is null or not coalesce(late_flex_running_run(v_anchor), false) then
    return null;
  end if;
  return v_anchor;
end $$;

-- The rule applies: the setting is on, the final cut-off is still ahead, and a
-- running anchor exists. Returns that anchor, else null.
create or replace function late_flex_hold_anchor_run(p_occurrence_id uuid)
returns uuid
language plpgsql stable security definer set search_path = public
as $$
declare o class_occurrences%rowtype; v_mins int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return null; end if;
  v_mins := coalesce((select late_flex_cutoff_minutes from studio_settings
                       where studio_id = o.studio_id), 60);
  if v_mins <= 0 or o.starts_at - make_interval(mins => v_mins) <= now() then
    return null;
  end if;
  return late_flex_anchor_run(p_occurrence_id);
end $$;

-- "a", "a and b", "a, b and c".
create or replace function late_flex_words(p_items text[])
returns text
language sql immutable set search_path = public
as $$
  select case coalesce(array_length(p_items, 1), 0)
           when 0 then ''
           when 1 then p_items[1]
           else array_to_string(p_items[1:array_length(p_items, 1) - 1], ', ')
                || ' and ' || p_items[array_length(p_items, 1)]
         end;
$$;

-- The member chip's "book by" time, in the studio's clock format. Null unless
-- the class is held open and not yet decided.
create or replace function late_flex_book_by_run(p_occurrence_id uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select case when o.held_open_until is not null and o.committed_at is null
                   and o.status = 'scheduled'
              then fmt_clock(o.held_open_until, s.timezone,
                             coalesce((select ss.time_format from studio_settings ss
                                        where ss.studio_id = o.studio_id), '24h'))
         end
    from class_occurrences o
    join studios s on s.id = o.studio_id
   where o.id = p_occurrence_id;
$$;

-- The coach's notice at a final cut-off: on ("11:00 AM is on, 2 pax") or off
-- ("11:00 AM did not fill; you are done after 10:50 AM."). Email plus its push
-- twin through queue_shift_notice; deduped per class, so queued once.
create or replace function late_flex_notice_run(p_occurrence_id uuid, p_on boolean)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare o class_occurrences%rowtype; s studios%rowtype; v_fmt text; v_user uuid;
        v_done timestamptz; v_name text; v_payload jsonb;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or o.instructor_id is null then return null; end if;
  v_user := instructor_user_id(o.instructor_id);
  if v_user is null then return null; end if;
  select * into s from studios where id = o.studio_id;
  v_fmt := coalesce((select time_format from studio_settings where studio_id = o.studio_id), '24h');
  v_name := coalesce((select display_name from instructors where id = o.instructor_id), 'there');
  v_payload := jsonb_build_object(
    'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
    'class_name', coalesce(o.name, (select name from class_types where id = o.class_type_id), 'a class'),
    'day', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
    'first_name', coalesce(nullif(split_part(v_name, ' ', 1), ''), 'there'),
    'instructor_name', v_name,
    'studio_name', s.name,
    'schedule_link', instructor_portal_url(o.studio_id, '/instructor/schedule'),
    'occurrence_id', p_occurrence_id);
  if coalesce(p_on, false) then
    return queue_shift_notice(o.studio_id, v_user, 'instructor_late_flex_on',
      v_payload || jsonb_build_object('heads', coalesce(o.booked_at_cutoff, 0)::text),
      'late_flex_on:' || p_occurrence_id);
  end if;
  -- The end of the coach's last running class before this one, that day.
  select max(a.ends_at) into v_done
    from class_occurrences a
   where a.studio_id = o.studio_id and a.instructor_id = o.instructor_id
     and a.id <> o.id and a.status = 'scheduled'
     and a.ends_at <= o.starts_at
     and (a.starts_at at time zone s.timezone)::date = (o.starts_at at time zone s.timezone)::date
     and coalesce(late_flex_running_run(a.id), false);
  return queue_shift_notice(o.studio_id, v_user, 'instructor_late_flex_off',
    v_payload || jsonb_build_object(
      'done_after', case when v_done is not null then fmt_clock(v_done, s.timezone, v_fmt) end,
      'done_line', case when v_done is not null
                        then '; you are done after ' || fmt_clock(v_done, s.timezone, v_fmt)
                        else '' end),
    'late_flex_off:' || p_occurrence_id);
end $$;

-- A chain collapses together: an EMPTY held-open class whose anchor is no
-- longer scheduled is cancelled now, as "minimum not met", ₱0. Start order, so
-- 11 going takes 12 with it in the same pass. A follower with a paid booking
-- runs whatever happens to its anchor and is decided at its own final cut-off.
create or replace function late_flex_collapse_run(p_studio_id uuid)
returns int
language plpgsql security definer set search_path = public
as $$
declare r record; n int := 0;
begin
  for r in
    select o.id, o.held_open_anchor_id
      from class_occurrences o
     where o.studio_id = p_studio_id
       and o.held_open_until is not null
       and o.status = 'scheduled'
       and o.committed_at is null
       and o.starts_at > now()
     order by o.starts_at
  loop
    if exists (select 1 from class_occurrences a
                where a.id = r.held_open_anchor_id and a.status = 'scheduled') then
      continue;
    end if;
    if coalesce(occurrence_paid_count_run(r.id), 0) > 0 then
      continue;
    end if;
    update class_occurrences
       set booked_at_cutoff = 0, flex_reached_minimum_at = null
     where id = r.id;
    perform cancel_occurrence(r.id, 'Did not reach its minimum by the cutoff', 'unmet_minimum');
    perform late_flex_notice_run(r.id, false);
    n := n + 1;
  end loop;
  return n;
end $$;

-- The minute step (studiior-notifications group): decide every held-open class
-- whose final cut-off has passed, in start order, then collapse any chain whose
-- anchor was cancelled some other way (by staff, a closure) since last minute.
create or replace function sweep_late_flex()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare r record; v jsonb; n_on int := 0; n_off int := 0; n_col int := 0;
begin
  if not is_service_context() then
    raise exception 'the late flex sweep is a background job' using errcode = 'PT403';
  end if;
  for r in
    select o.id
      from class_occurrences o
     where o.held_open_until is not null
       and o.held_open_until <= now()
       and o.status = 'scheduled'
       and o.committed_at is null
     order by o.starts_at
  loop
    v := evaluate_commitment(r.id);
    if v ->> 'decision' = 'committed' then n_on := n_on + 1;
    elsif v ->> 'decision' = 'not_running' then n_off := n_off + 1; end if;
  end loop;
  for r in
    select distinct o.studio_id
      from class_occurrences o
     where o.held_open_until is not null
       and o.status = 'scheduled'
       and o.committed_at is null
       and o.starts_at > now()
  loop
    n_col := n_col + late_flex_collapse_run(r.studio_id);
  end loop;
  return jsonb_build_object('on', n_on, 'off', n_off, 'collapsed', n_col);
end $$;

-- =============================================================================
-- 4. The decision: hold open, confirm on one, decide at the final cut-off
-- =============================================================================
CREATE OR REPLACE FUNCTION public.evaluate_commitment(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; g record; v_booked int; s studios%rowtype; r record; v_iu uuid;
        v_need int; v_anchor uuid;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) and not is_service_context() then
    raise exception 'only owners, managers and the sweep decide a class' using errcode = 'PT403';
  end if;

  if o.committed_at is not null then
    return jsonb_build_object('ok', true, 'already', 'committed',
                              'booked_at_cutoff', o.booked_at_cutoff);
  end if;
  if o.status <> 'scheduled' then
    return jsonb_build_object('ok', true, 'already', o.status::text,
                              'cause', o.cancellation_cause);
  end if;

  select * into g from occurrence_guarantee_run(p_occurrence_id);
  if g.cutoff_at is null then
    return jsonb_build_object('ok', true, 'skipped', 'guarantees are off for this class');
  end if;
  if now() < g.cutoff_at then
    return jsonb_build_object('ok', true, 'skipped', 'not due', 'due_at', g.cutoff_at);
  end if;

  -- Decision 30 amendment: we are AT the class's cutoff. A free seat that never
  -- reached its confirm-at total is released NOW, before the headcount is
  -- counted — the member keeps their free class and is told, and the class is
  -- evaluated on who actually remains (so a core 1-paid + 1-released-trial runs,
  -- and a flex min-2 with 1 paid + 1 released trial does not).
  perform release_provisional_seats_run(p_occurrence_id);

  select count(*)::int into v_booked from bookings
   where occurrence_id = p_occurrence_id
     and status in ('booked','attended','no_show','pending_payment')
     -- Decision 81b: an UNPAID drop-in (the pay_first predicate) holds its
     -- seat but is not counted here, so it never keeps a class alive and
     -- never adds to the pay headcount until it is paid.
     and not (coalesce(bookings.payment_source = 'drop_in', false)
              and not exists (select 1 from payments pmt
                               where pmt.booking_id = bookings.id
                                 and pmt.status in ('succeeded','partially_refunded')));

  -- Decision 129: coach is in. At the NORMAL flex cut-off, a class under its
  -- minimum straight after a running class (same coach, within 15 minutes) is
  -- confirmed on one or more paid bookings (as if its minimum were 1), or held
  -- open until its final cut-off when it has none. Only while the setting is on
  -- and the final cut-off is still ahead (late_flex_hold_anchor_run).
  v_need := g.minimum;
  if v_booked < g.minimum and g.tier = 'flex'
     and g.cutoff_shape is distinct from 'late_flex' then
    v_anchor := late_flex_hold_anchor_run(p_occurrence_id);
    if v_anchor is not null then
      if v_booked >= 1 then
        v_need := 1;
      else
        update class_occurrences
           set held_open_until = o.starts_at - make_interval(mins =>
                 coalesce((select late_flex_cutoff_minutes from studio_settings
                            where studio_id = o.studio_id), 60)),
               held_open_anchor_id = v_anchor,
               flex_reached_minimum_at = null,
               updated_at = now()
         where id = p_occurrence_id;
        return jsonb_build_object('ok', true, 'decision', 'held_open',
          'tier', g.tier, 'booked_at_cutoff', v_booked, 'minimum', g.minimum,
          'anchor', v_anchor,
          'held_open_until', (select held_open_until from class_occurrences where id = p_occurrence_id));
      end if;
    end if;
  end if;

  -- Decision 21 (f)(2): the live paid count decides, never a stale latch.
  if v_booked >= v_need then
    update class_occurrences
       set committed_at = now(), booked_at_cutoff = v_booked, updated_at = now()
     where id = p_occurrence_id;

    -- Decision 21 amendment: a member who booked a FLEX class was shown "waiting
    -- for confirmation" — tell them it is confirmed. Only flex; a core class was
    -- never pending to a member. Dedupe per member per occurrence.
    -- Decision 129: a held-open class's members were told "confirmed" when they
    -- booked, so nobody gets a second email at its final cut-off.
    if g.tier = 'flex' and g.cutoff_shape is distinct from 'late_flex' then
      select * into s from studios where id = o.studio_id;
      for r in select member_id from bookings
                where occurrence_id = p_occurrence_id
                  and status in ('booked','attended','no_show','pending_payment')
                  -- Decision 81b: do not tell an unpaid drop-in the flex class
                  -- is confirmed on the strength of their own unpaid seat.
                  and not (coalesce(bookings.payment_source = 'drop_in', false)
                           and not exists (select 1 from payments pmt
                                            where pmt.booking_id = bookings.id
                                              and pmt.status in ('succeeded','partially_refunded')))
      loop
        perform queue_notification(o.studio_id, r.member_id, 'flex_booking_confirmed',
          jsonb_build_object('class_name', o.name,
            'day',  to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'time', fmt_clock(o.starts_at, s.timezone,
                     coalesce((select time_format from studio_settings where studio_id = o.studio_id), '24h')),
            -- Decision 21 amendment (20 Oct 2026): plain words read {when} and
            -- {studio_name} — "See you {when} at {studio}".
            'when', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth') || ' at '
                    || fmt_clock(o.starts_at, s.timezone,
                         coalesce((select time_format from studio_settings where studio_id = o.studio_id), '24h')),
            'studio_name', s.name,
            'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
            'book_url', member_portal_url(o.studio_id, '/book'),
            'occurrence_id', p_occurrence_id),
          'flex_member_confirmed:' || p_occurrence_id || ':' || r.member_id);
      end loop;
    end if;

    -- Decision 129: the coach hears at the final cut-off that it is on.
    if g.cutoff_shape = 'late_flex' then
      perform late_flex_notice_run(p_occurrence_id, true);
    end if;

    return jsonb_build_object('ok', true, 'decision', 'committed',
      'tier', g.tier, 'booked_at_cutoff', v_booked, 'minimum', g.minimum,
      'latched', (v_booked < g.minimum));
  end if;

  update class_occurrences
     set booked_at_cutoff = v_booked, flex_reached_minimum_at = null, core_reached_minimum_at = null
   where id = p_occurrence_id;
  perform cancel_occurrence(p_occurrence_id,
            'Did not reach its minimum by the cutoff', 'unmet_minimum');

  -- Decision 129: at a final cut-off the coach hears it did not fill. And
  -- whichever cut-off this was, an empty class held open behind this one goes
  -- with it in the same pass.
  if g.cutoff_shape = 'late_flex' then
    perform late_flex_notice_run(p_occurrence_id, false);
  end if;
  perform late_flex_collapse_run(o.studio_id);

  -- Decision 101: the assigned instructor is told via the daily digest at the
  -- cut-off, not a per-class email. (A queue_shift_notice of
  -- instructor_class_cancelled stood here for the not-enough-bookings cause;
  -- removed — sweep_commitments' instructor_daily_digest covers it. The member
  -- flex_booking_not_confirmed, queued inside cancel_occurrence above, stays.)

  return jsonb_build_object('ok', true, 'decision', 'not_running',
    'tier', g.tier, 'booked_at_cutoff', v_booked, 'minimum', g.minimum);
end $function$;

CREATE OR REPLACE FUNCTION public.sweep_commitments()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  st record; r record; d record; v_job uuid; v_tz text;
  n_comm int := 0; n_not int := 0; n_studios int := 0; n_told int := 0; n_start int := 0;
  n_held int := 0;
  v_res jsonb; v_key text; v_block jsonb; v_payload jsonb;
  v_maxcut timestamptz; v_sched timestamptz;
begin
  if not is_service_context() then
    raise exception 'the commitment sweep is a background job' using errcode = 'PT403';
  end if;

  for st in
    select s.id, s.name, s.timezone
      from studios s
      join studio_settings cfg on cfg.studio_id = s.id
     where s.status = 'active'
       and (coalesce(cfg.guarantees_enabled, false) or coalesce(cfg.flex_enabled, false))
     order by s.id
  loop
    n_studios := n_studios + 1;
    v_tz := st.timezone;

    -- job_runs RECORDS the pass and counts attempts. It does not gate it: core's
    -- cutoff is a rolling offset, so there is a decision point at every hour of
    -- the day, and a once-a-day claim would answer only the first of them. The
    -- idempotency is each occurrence's own state.
    insert into job_runs (job_key, run_for, status)
    values ('commitments:' || st.id, (now() at time zone v_tz)::date, 'running')
    on conflict (job_key, run_for) do update
       set attempts = job_runs.attempts + 1, started_at = now(), status = 'running'
    returning id into v_job;

    -- What this pass decided, per instructor and per the class's STUDIO-LOCAL
    -- START DATE — so the digest is one email per instructor per day (Decision
    -- 101), not one per pass. occ_date is the day the digest is "for".
    create temporary table if not exists _decided (
      instructor_id uuid, user_id uuid, occ_id uuid, occ_date date, decision text
    ) on commit drop;
    delete from _decided;

    -- Decision 129: a held-open class's FINAL cut-off is the minute sweep's
    -- (sweep_late_flex), never this pass's, so the digest is not rebuilt then.
    for r in select * from commitment_pending(st.id)
              where past_due and cutoff_shape is distinct from 'late_flex' loop
      v_res := evaluate_commitment(r.occ_id);
      if v_res ? 'decision' then
        if v_res ->> 'decision' = 'committed' then n_comm := n_comm + 1;
        elsif v_res ->> 'decision' = 'held_open' then n_held := n_held + 1;
        else n_not := n_not + 1; end if;
        insert into _decided values (
          r.instructor_id, instructor_user_id(r.instructor_id), r.occ_id,
          (select (o.starts_at at time zone v_tz)::date
             from class_occurrences o where o.id = r.occ_id),
          v_res ->> 'decision');
      end if;
    end loop;

    -- Decision 101: ONE instructor_daily_digest per instructor with a login per
    -- class-start date that had a class decided this pass. The payload is rebuilt
    -- from the full picture for that (instructor, date) — committed classes and
    -- unmet-minimum cancellations — so later passes that decide another class on
    -- the same day refresh a still-pending digest rather than sending a second.
    -- DEDUPED ON (instructor, date). Scheduled for the LATEST cut-off among the
    -- instructor's classes that day, so it delivers once, complete, after the
    -- last class is decided (the evening-before shape lands in one pass; the
    -- rolling-core shape fills in across passes and delivers at the last cutoff).
    for d in
      select distinct instructor_id, user_id, occ_date
        from _decided _d
       where user_id is not null and occ_date is not null
    loop
      v_block := instructor_digest_block(st.id, d.instructor_id, d.occ_date);

      select max(g.cutoff_at) into v_maxcut
        from class_occurrences o
        cross join lateral occurrence_guarantee_run(o.id) g
       where o.studio_id = st.id and o.instructor_id = d.instructor_id
         and (o.starts_at at time zone v_tz)::date = d.occ_date
         and o.status in ('scheduled','cancelled')
         and g.cutoff_at is not null
         -- Decision 129: a final cut-off never delays the digest.
         and g.cutoff_shape is distinct from 'late_flex';
      v_sched := greatest(now(), coalesce(v_maxcut, now()));

      v_payload := v_block || jsonb_build_object(
        'instructor_name', coalesce((select display_name from instructors i where i.id = d.instructor_id), 'there'),
        'studio_name', st.name,
        -- The pay line already used today ("you're paid on who's checked in").
        'pay_line', 'You''re paid on who''s checked in.',
        'schedule_link', instructor_portal_url(st.id, '/instructor/schedule'));

      v_key := 'instructor_digest:' || d.instructor_id || ':' || d.occ_date;
      if studio_template_enabled(st.id, 'instructor_daily_digest') then
        insert into notifications (studio_id, recipient_type, user_id, template_key,
                                   channel, payload, dedupe_key, scheduled_for, status)
        values (st.id, 'staff', d.user_id, 'instructor_daily_digest', 'email',
                v_payload, v_key, v_sched, 'scheduled')
        on conflict (dedupe_key) do update
           set payload = excluded.payload, scheduled_for = excluded.scheduled_for
         where notifications.status = 'scheduled';
        n_told := n_told + 1;
      end if;
    end loop;

    -- DECISION 32: true up committed classes that have started. A late booker
    -- after the pay cutoff adds a body the commit snapshot never saw; the
    -- greater-of pays for them. Stamped once (booked_at_start null is the gate),
    -- so a re-run is a no-op. `always` classes match too and cost nothing — their
    -- cutoff count already IS the start count, so the delta is zero.
    for r in
      select o.id
        from class_occurrences o
       where o.studio_id = st.id
         and o.status = 'scheduled'
         and o.committed_at is not null
         and o.booked_at_start is null
         and o.starts_at <= now()
    loop
      perform snapshot_start_headcount(r.id);
      n_start := n_start + 1;
    end loop;

    update job_runs set status = 'done', finished_at = now(), error = null where id = v_job;
  end loop;

  return jsonb_build_object('studios', n_studios, 'committed', n_comm,
                            'not_running', n_not, 'held_open', n_held, 'instructors_told', n_told,
                            'start_snapshots', n_start);
end $function$;

CREATE OR REPLACE FUNCTION public.instructor_digest_block(p_studio_id uuid, p_instructor_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_fmt text;
  th text := 'style="text-align:left;font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:12px;font-weight:600;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4"';
  td text := 'style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4"';
  v_run_rows text; v_run_text text; v_can_rows text; v_can_text text;
  v_n_run int; v_n_can int; v_go_html text; v_go_text text; v_ca_html text; v_ca_text text;
  v_held_at text[]; v_held_by text[]; v_held_line text;
begin
  select timezone into v_tz from studios where id = p_studio_id;
  v_fmt := coalesce((select time_format from studio_settings where studio_id = p_studio_id), '24h');

  -- Going ahead: the instructor's committed, still-scheduled classes that day.
  select count(*),
         string_agg('<tr><td ' || td || '>' || fmt_clock(o.starts_at, v_tz, v_fmt)
                    || '</td><td ' || td || '>' || coalesce(o.name, ct.name, 'a class')
                    || '</td><td ' || td || '>' || coalesce(o.booked_at_cutoff, o.booked_count) || ' of ' || o.capacity
                    || '</td></tr>', '' order by o.starts_at),
         string_agg('  ' || fmt_clock(o.starts_at, v_tz, v_fmt) || '  '
                    || coalesce(o.name, ct.name, 'a class') || '  '
                    || coalesce(o.booked_at_cutoff, o.booked_count) || ' of ' || o.capacity, E'\n' order by o.starts_at)
    into v_n_run, v_run_rows, v_run_text
    from class_occurrences o
    left join class_types ct on ct.id = o.class_type_id
    -- Decision 21 amendment: an always-runs occurrence commits at START, so the
    -- morning before class its committed_at is still null. It is going ahead all
    -- the same; a core class is too. Treat effective tier core or always as
    -- Running, exactly as a committed class.
    cross join lateral occurrence_guarantee_run(o.id) g
   where o.studio_id = p_studio_id and o.instructor_id = p_instructor_id
     and (o.starts_at at time zone v_tz)::date = p_date
     and o.status = 'scheduled'
     and (o.committed_at is not null or g.tier in ('core', 'always'));

  -- Cancelled for want of bookings: unmet_minimum cancellations that day. The
  -- minimum comes from the occurrence's own guarantee.
  select count(*),
         string_agg('<tr><td ' || td || '>' || fmt_clock(o.starts_at, v_tz, v_fmt)
                    || '</td><td ' || td || '>' || coalesce(o.name, ct.name, 'a class')
                    || '</td><td ' || td || '>'
                    || case when o.cancellation_cause = 'replaced_by_private' then 'Replaced by a private session'
                            else o.booked_at_cutoff || ' of ' || coalesce(g.minimum, 0) || ' needed' end
                    || '</td></tr>', '' order by o.starts_at),
         string_agg('  ' || fmt_clock(o.starts_at, v_tz, v_fmt) || '  '
                    || coalesce(o.name, ct.name, 'a class') || '  '
                    || case when o.cancellation_cause = 'replaced_by_private' then 'Replaced by a private session'
                            else o.booked_at_cutoff || ' of ' || coalesce(g.minimum, 0) || ' needed' end, E'\n' order by o.starts_at)
    into v_n_can, v_can_rows, v_can_text
    from class_occurrences o
    left join class_types ct on ct.id = o.class_type_id
    cross join lateral occurrence_guarantee_run(o.id) g
   where o.studio_id = p_studio_id and o.instructor_id = p_instructor_id
     and (o.starts_at at time zone v_tz)::date = p_date
     and o.status = 'cancelled' and o.cancellation_cause in ('unmet_minimum', 'replaced_by_private');

  v_n_run := coalesce(v_n_run, 0); v_n_can := coalesce(v_n_can, 0);

  if v_n_run > 0 then
    v_go_html := '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse">'
      || '<tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Running</td></tr>'
      || '<tr><th ' || th || '>Time</th><th ' || th || '>Class</th><th ' || th || '>Booked</th></tr>'
      || v_run_rows || '</table>';
    v_go_text := 'Running' || E'\n' || v_run_text;
  else
    v_go_html := '<p style="margin:12px 0">Nothing running.</p>';
    v_go_text := 'Nothing running.';
  end if;

  -- Decision 129: held-open classes, after Running, in one line.
  select array_agg(fmt_clock(o.starts_at, v_tz, v_fmt) order by o.starts_at),
         array_agg(fmt_clock(o.held_open_until, v_tz, v_fmt) order by o.starts_at)
    into v_held_at, v_held_by
    from class_occurrences o
   where o.studio_id = p_studio_id and o.instructor_id = p_instructor_id
     and (o.starts_at at time zone v_tz)::date = p_date
     and o.status = 'scheduled'
     and o.committed_at is null
     and o.held_open_until is not null;
  if v_held_at is not null then
    v_held_line := late_flex_words(v_held_at)
      || case when array_length(v_held_at, 1) = 1 then ' stays' else ' stay' end
      || ' open for late bookings; you will know by ' || late_flex_words(v_held_by) || '.';
    v_go_html := v_go_html || '<p style="margin:0 0 12px 0">' || v_held_line || '</p>';
    v_go_text := v_go_text || E'\n' || v_held_line;
  end if;

  if v_n_can > 0 then
    v_ca_html := '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse">'
      || '<tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Cancelled, not enough bookings</td></tr>'
      || '<tr><th ' || th || '>Time</th><th ' || th || '>Class</th><th ' || th || '>Booked</th></tr>'
      || v_can_rows || '</table>';
    v_ca_text := 'Cancelled, not enough bookings' || E'\n' || v_can_text;
  else
    v_ca_html := '<p style="margin:12px 0">Nothing cancelled.</p>';
    v_ca_text := 'Nothing cancelled.';
  end if;

  return jsonb_build_object(
    'n_running', v_n_run, 'n_cancelled', v_n_can, 'held_open_line', v_held_line,
    'day', to_char(p_date, 'FMDay FMDD FMMonth'),
    'going_ahead', v_go_html, 'going_ahead_text', v_go_text,
    'cancelled', v_ca_html, 'cancelled_text', v_ca_text);
end $function$;

-- =============================================================================
-- 5. Members and the website: "Spots open · book by {time}"
-- =============================================================================
drop function if exists member_chip(text, integer, integer, boolean, boolean, integer);
CREATE OR REPLACE FUNCTION public.member_chip(p_tier text, p_paid integer, p_min integer, p_reached boolean, p_committed boolean, p_spots integer, p_book_by text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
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
      -- Decision 129: a held-open class says when booking closes.
      v_base := jsonb_build_object('label',
        case when nullif(p_book_by, '') is not null
             then 'Spots open · book by ' || p_book_by else 'Spots open' end, 'tone', 'open');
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
end $function$;

CREATE OR REPLACE FUNCTION public.occurrence_flex_state_run(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
           'flex', g.tier = 'flex',
           'paid_count', occurrence_paid_count_run(o.id),
           'min_bookings', g.minimum,
           'reached_minimum', o.flex_reached_minimum_at is not null,
           'committed', o.committed_at is not null,
           -- Decision 129: the final cut-off of a held-open class, formatted.
           'book_by', late_flex_book_by_run(o.id))
    from class_occurrences o
    cross join lateral occurrence_guarantee_run(o.id) g
   where o.id = p_occurrence_id;
$function$;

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
        case when (fs ->> 'flex')::boolean then fs ->> 'book_by' end                  as book_by,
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
          greatest(o.capacity - o.booked_count - occurrence_seats_held(o.id, null), 0),
          fs ->> 'book_by') as chip offset 0) chx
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

drop function if exists member_flex_states(uuid, timestamptz, timestamptz, uuid);
CREATE OR REPLACE FUNCTION public.member_flex_states(p_studio_id uuid, p_from timestamp with time zone, p_to timestamp with time zone, p_occurrence_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(occurrence_id uuid, paid_count integer, min_bookings integer, reached_minimum boolean, committed boolean, book_by text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; v_flex boolean; v_min int; v_hides boolean;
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
  return query
    select o.id,
           (select count(*)::int from bookings b
             where b.occurrence_id = o.id
               and b.status in ('booked','attended','no_show','pending_payment')
               and not (coalesce(b.payment_source = 'drop_in', false)
                        and not exists (select 1 from payments pmt
                                         where pmt.booking_id = b.id
                                           and pmt.status in ('succeeded','partially_refunded')))),
           -- Decision 129: a held-open class's minimum is 1.
           case when o.held_open_until is not null and o.committed_at is null then 1
                else coalesce(o.minimum_bookings, ser.minimum_bookings, v_min, 1) end,
           o.flex_reached_minimum_at is not null, o.committed_at is not null,
           late_flex_book_by_run(o.id)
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
       and month_published(o.studio_id, o.starts_at)
       and (o.staffing = 'assigned' or not v_hides
            or exists (select 1 from bookings bm
                        where bm.occurrence_id = o.id and bm.member_id = v_member
                          and bm.status <> 'cancelled'))
       and (p_occurrence_id is null or o.id = p_occurrence_id);
end $function$;

drop function if exists free_first_class_list(uuid);
drop function if exists free_first_eligible_classes_run(uuid, uuid, integer);
CREATE OR REPLACE FUNCTION public.free_first_eligible_classes_run(p_studio_id uuid, p_member_id uuid, p_min_headcount integer DEFAULT 0)
 RETURNS TABLE(occurrence_id uuid, name text, starts_at timestamp with time zone, duration_min integer, room_name text, instructor_first text, instructor_avatar text, headcount integer, capacity integer, free_bookable boolean, occ_flex boolean, occ_paid_count integer, occ_min integer, occ_reached_minimum boolean, occ_committed boolean, occ_book_by text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare st studio_settings%rowtype; v_elig jsonb;
begin
  select * into st from studio_settings where studio_id = p_studio_id;
  v_elig := free_first_eligibility(p_studio_id, p_member_id);
  if not coalesce((v_elig ->> 'ok')::boolean, false) then return; end if;

  return query
  select o.id, o.name, o.starts_at,
         coalesce(ct.duration_minutes, 0),
         (select r.name from rooms r where r.id = o.room_id),
         (select split_part(i.display_name, ' ', 1) from instructors i where i.id = o.instructor_id),
         (select i.avatar_url from instructors i where i.id = o.instructor_id),
         coalesce(o.booked_count, 0), o.capacity,
         ( o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id) >= 1
           and (st.free_first_seats_per_class is null
                or (select count(*) from bookings b
                     where b.occurrence_id = o.id and b.status = 'booked'
                       and b.payment_source = 'comp'
                       and exists (select 1 from guest_passes gp
                                    where gp.guest_booking_id = b.id and gp.host_member_id is null))
                    < st.free_first_seats_per_class) ),
         coalesce((fsx.fs ->> 'flex')::boolean, false),
         (fsx.fs ->> 'paid_count')::int, (fsx.fs ->> 'min_bookings')::int,
         (fsx.fs ->> 'reached_minimum')::boolean, (fsx.fs ->> 'committed')::boolean,
         fsx.fs ->> 'book_by'
    from class_occurrences o
    cross join lateral (select occurrence_flex_state_run(o.id) as fs) fsx
    left join class_series ser on ser.id = o.series_id
    left join class_types  ct  on ct.id  = o.class_type_id
   where o.studio_id = p_studio_id
     and o.status = 'scheduled' and not o.hidden_from_members
     and o.starts_at > now()
     and o.starts_at <= now() + make_interval(days => coalesce(st.booking_window_days, 30))
     and o.starts_at >= now() + make_interval(mins => coalesce(st.booking_cutoff_minutes, 0))
     and occurrence_member_visible_run(o.id, p_member_id)
     and o.free_first_override is distinct from 'closed'
     and (o.free_first_override = 'open' or (
            (not coalesce(st.free_first_core_only, false)
             or coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end,
                         ser.guarantee_tier, case when ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier) = 'core')
            and (o.series_id is null or coalesce(ser.free_first_allowed, true))
          ))
     and not (not coalesce(st.free_first_peak_allowed, true) and occurrence_is_peak(o.id))
     and coalesce(o.booked_count, 0) >= p_min_headcount
   order by coalesce(o.booked_count, 0) desc, o.starts_at;
end $function$;

CREATE OR REPLACE FUNCTION public.free_first_class_list(p_studio_id uuid)
 RETURNS TABLE(occurrence_id uuid, name text, starts_at timestamp with time zone, duration_min integer, room_name text, instructor_first text, instructor_avatar text, headcount integer, capacity integer, free_bookable boolean, occ_flex boolean, occ_paid_count integer, occ_min integer, occ_reached_minimum boolean, occ_committed boolean, occ_book_by text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid;
begin
  select id into v_member from members where user_id = auth.uid() and studio_id = p_studio_id;
  if v_member is null then
    raise exception 'not a member of that studio' using errcode = 'PT403';
  end if;
  return query select * from free_first_eligible_classes_run(p_studio_id, v_member, 0);
end $function$;

-- =============================================================================
-- 6. Staff: 21 (h) holds open instead of cancelling; settings audit; pay page
-- =============================================================================
CREATE OR REPLACE FUNCTION public.set_occurrence_day_tier(p_occurrence_id uuid, p_tier text, p_confirm_cancel boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; v jsonb; v_cut timestamptz; v_paid int; v_min int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  if p_tier is distinct from 'flex' then
    return set_occurrence_day_tier_run(p_occurrence_id, p_tier);
  end if;
  begin
    v := set_occurrence_day_tier_run(p_occurrence_id, p_tier);
    select g.cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id) g;
    select minimum_bookings into v_min from class_occurrences where id = p_occurrence_id;
    v_paid := coalesce(occurrence_paid_count_run(p_occurrence_id), 0);
    if v_cut is not null and now() >= v_cut and v_paid < coalesce(v_min, 0) then
      -- Decision 129: after a running class with the same coach the switch holds
      -- it open (or confirms it on its bookings) instead of cancelling, so the
      -- 21 (h) warning does not fire.
      if late_flex_hold_anchor_run(p_occurrence_id) is not null then
        delete from notifications
         where dedupe_key like 'day_flex:' || p_occurrence_id::text || ':%'
           and status = 'scheduled' and created_at = now();
        perform evaluate_commitment(p_occurrence_id);
        return v || jsonb_build_object('cancelled', false,
          'held_open', (select held_open_until is not null and committed_at is null
                          from class_occurrences where id = p_occurrence_id));
      end if;
      if not coalesce(p_confirm_cancel, false) then
        raise exception 'confirm_cancel' using errcode = 'PTW21';
      end if;
      -- Confirmed: the cut-off has passed, so the class is decided now. The
      -- booked members get the not-running email, not the flex-today one too.
      delete from notifications
       where dedupe_key like 'day_flex:' || p_occurrence_id::text || ':%'
         and status = 'scheduled' and created_at = now();
      perform evaluate_commitment(p_occurrence_id);
      v := v || jsonb_build_object('cancelled',
             (select status = 'cancelled' from class_occurrences where id = p_occurrence_id));
    end if;
  exception when sqlstate 'PTW21' then
    return jsonb_build_object('ok', false, 'reason', 'confirm_cancel',
                              'booked', v_paid, 'min', v_min, 'occurrence_id', p_occurrence_id);
  end;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.tg_audit_guarantee_settings()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_before jsonb; v_after jsonb;
  k text[] := array['guarantees_enabled','flex_enabled','core_min_bookings','core_cutoff_hours',
    'core_unmet_pay_pct','core_unmet_pay_cents','flex_min_bookings','flex_deadline_mode',
    'flex_deadline_time','flex_deadline_hours','flex_unmet_pay_cents','flex_standby_pay_cents',
    'flex_rescue_hours_before','adjacency_minutes','private_replace_core_hours',
    'late_flex_cutoff_minutes'];
  c text;
begin
  v_before := '{}'::jsonb; v_after := '{}'::jsonb;
  foreach c in array k loop
    if (to_jsonb(old) -> c) is distinct from (to_jsonb(new) -> c) then
      v_before := v_before || jsonb_build_object(c, to_jsonb(old) -> c);
      v_after  := v_after  || jsonb_build_object(c, to_jsonb(new) -> c);
    end if;
  end loop;
  if v_after <> '{}'::jsonb then
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (new.studio_id, auth.uid(), 'settings.guarantees_saved', 'studio_settings', new.studio_id,
            v_before, v_after);
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.pay_statement(p_instructor_id uuid, p_period_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  p pay_periods%rowtype; v_studio uuid; v_tz text; v_name text; v_cur char(3);
  v_lines jsonb; v_sub jsonb; v_total bigint; v_self boolean; v_conf bigint; v_held bigint;
  v_settle_dow int; v_settle_offset int; v_held_count int;
  v_paid_on date; v_method text; v_reference text; v_status text;
begin
  select * into p from pay_periods where id = p_period_id;
  if not found then raise exception 'no such period' using errcode = 'PT404'; end if;
  v_studio := p.studio_id;

  select exists (select 1 from instructors i join studio_staff ss on ss.id = i.staff_id
                  where i.id = p_instructor_id and ss.user_id = auth.uid())
    into v_self;
  if not coalesce(is_manager_up(v_studio), false) and not coalesce(v_self, false) then
    raise exception 'that is not your statement' using errcode = 'PT403';
  end if;

  select timezone, currency into v_tz, v_cur from studios where id = v_studio;
  select pay_settle_dow, pay_settle_offset_days into v_settle_dow, v_settle_offset
    from studio_settings where studio_id = v_studio;
  select display_name into v_name from instructors where id = p_instructor_id;

  -- Paid = a settlement row for this instructor and period (the money moved
  -- elsewhere and the studio recorded it). That is the third header state.
  select paid_on, method, reference into v_paid_on, v_method, v_reference
    from instructor_pay_settlements
   where period_id = p_period_id and instructor_id = p_instructor_id;
  v_status := case when v_paid_on is not null then 'paid' else p.status::text end;

  select jsonb_agg(l order by l ->> 'sort'), coalesce(sum(amt), 0)
    into v_lines, v_total
  from (
    select
      jsonb_build_object(
        'sort', coalesce(to_char(o.starts_at at time zone v_tz, 'YYYY-MM-DD HH24:MI'),
                         to_char(r.created_at at time zone v_tz, 'YYYY-MM-DD HH24:MI')),
        'type', r.type,
        -- Decision 75 (m): a class line opens its roster.
        'occurrence_id', case when r.type = 'class' then r.occurrence_id end,
        'date', coalesce(to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMon'),
                         to_char(r.created_at at time zone v_tz, 'FMDay FMDD FMMon')),
        'time', fmt_clock_s(o.starts_at, v_studio),
        'name', case r.type
                  when 'class' then o.name
                  when 'conversion' then 'Conversion — ' || coalesce(r.basis ->> 'member_name', 'a member')
                                          || ' (' || coalesce(r.basis ->> 'plan_name', 'a plan') || ')'
                  else coalesce(r.note, 'Adjustment') end,
        'status', case
                    when r.type <> 'class' then null
                    when o.status <> 'cancelled' then 'ran'
                    when o.cancellation_cause = 'unmet_minimum' then 'did not run'
                    else 'cancelled — ' || o.cancellation_cause::text end,
        -- Decision 75(i): booked at cutoff, and the checked-in count once the
        -- class has been finalised (null before — "awaiting attendance").
        'booked', case when r.type = 'class' then o.booked_at_cutoff end,
        'checked_in', case when r.type = 'class' then (r.basis ->> 'checked_in')::int end,
        'heads_paid', case when r.type = 'class' then coalesce((r.basis ->> 'heads_paid')::int, (r.basis ->> 'checked_in')::int) end,
        'finalised', case when r.type = 'class' then (r.basis ? 'finalised_at') else null end,
        'headcount', case when r.type = 'class' then o.booked_at_cutoff end,
        -- Decision 129: a held-open class's final cut-off (its pay cut-off, 75 (l)).
        'held_open_until', case when r.type = 'class' and o.held_open_until is not null
                                then fmt_clock_s(o.held_open_until, v_studio) end,
        -- DECISION 32 note, now a detail line: a late booker after the cutoff.
        'headcount_note', case
            when (r.basis ->> 'booked_at_start') is not null
             and (r.basis ->> 'booked_at_start')::int
                 > coalesce((r.basis ->> 'booked_at_cutoff')::int, 0)
            then coalesce(r.basis ->> 'booked_at_cutoff', '0') || ' at cutoff, '
                 || (r.basis ->> 'booked_at_start') || ' at start'
            when r.type = 'adjustment' and (r.basis ->> 'true_up_of') is not null
            then coalesce(r.basis ->> 'booked_at_cutoff', '0') || ' at cutoff, '
                 || coalesce(r.basis ->> 'booked_at_start', '0') || ' at start'
            else null end,
        -- A class or adjustment carried from a now-closed period (straggler /
        -- finalise true-up) is tagged "from the previous period".
        'from_previous_period', ((r.basis ->> 'original_period') is not null
                                 and (r.basis ->> 'original_period') <> p_period_id::text),
        -- A conversion bonus can land in a period after the class that earned
        -- it; show that first-class date so the line reads sensibly.
        'first_class_on', case when r.type = 'conversion' then r.basis ->> 'first_class_on' end,
        'capacity',  case when r.type = 'class' then o.capacity end,
        'amount_cents', r.amount_cents,
        'confirmed', r.confirmed_at is not null,
        'payable', r.type <> 'class' or r.confirmed_at is not null,
        'note', r.note,
        'basis', r.basis) as l,
      r.amount_cents as amt
      from instructor_pay_records r
      left join class_occurrences o on o.id = r.occurrence_id
     where r.instructor_id = p_instructor_id and r.period_id = p_period_id
  ) x;

  select coalesce(sum(amount_cents) filter (where type <> 'class' or confirmed_at is not null), 0),
         coalesce(sum(amount_cents) filter (where type = 'class' and confirmed_at is null), 0),
         count(*) filter (where type = 'class' and confirmed_at is null)
    into v_conf, v_held, v_held_count
    from instructor_pay_records where instructor_id = p_instructor_id and period_id = p_period_id;

  select jsonb_object_agg(t, s) into v_sub from (
    select type::text as t, sum(amount_cents) as s
      from instructor_pay_records
     where instructor_id = p_instructor_id and period_id = p_period_id
     group by type) y;

  return jsonb_build_object('ok', true,
    'instructor_id', p_instructor_id, 'instructor_name', v_name,
    'period_id', p.id, 'starts_on', p.starts_on, 'ends_on', p.ends_on,
    'status', v_status, 'currency', v_cur,
    'settle_on', pay_settle_on(p.ends_on, v_settle_dow, v_settle_offset),
    'paid_on', v_paid_on, 'paid_method', v_method, 'paid_reference', v_reference,
    'lines', coalesce(v_lines, '[]'::jsonb),
    'subtotals', coalesce(v_sub, '{}'::jsonb),
    'total_cents', v_total,
    'confirmed_cents', v_conf, 'held_cents', v_held, 'held_count', v_held_count);
end $function$;

CREATE OR REPLACE FUNCTION public.push_templates()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select array[
    'booking_confirmed', 'flex_booking_pending',
    'flex_booking_confirmed', 'free_booking_confirmed',
    'class_cancelled', 'flex_booking_not_confirmed',
    'waitlist_offer', 'class_reminder',
    'credit_expiry', 'membership_expiring',
    'plan_purchased', 'product_order_paid',
    'message_to_studio', 'website_message_to_studio',
    'instructor_late_flex_on', 'instructor_late_flex_off']
$function$;

-- =============================================================================
-- 7. The two coach notices
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('instructor_late_flex_on', '{time} is on, {heads} pax',
'Hi {first_name},

{class_name} at {time} on {day} stayed open for late bookings, and it is on with {heads} pax.

Open my schedule: {schedule_link}

Thank you!

{studio_name}',
'<p>Hi {first_name},</p><p>{class_name} at {time} on {day} stayed open for late bookings, and it is on with {heads} pax.</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>{studio_name}</p>',
'Decision 129. To the coach at a held-open class''s final cut-off when it runs. Email and push, once per class.'),
('instructor_late_flex_off', '{time} did not fill{done_line}.',
'Hi {first_name},

{class_name} at {time} on {day} did not fill, so it is not running{done_line}.

Open my schedule: {schedule_link}

Thank you!

{studio_name}',
'<p>Hi {first_name},</p><p>{class_name} at {time} on {day} did not fill, so it is not running{done_line}.</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>{studio_name}</p>',
'Decision 129. To the coach at a held-open class''s final cut-off when nobody booked. Email and push, once per class.')
on conflict (key) do nothing;

-- Reform's own words: "Hi Coach", signed "Thank you!" then "RPC Studio".
insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, 'instructor_late_flex_on', '{time} is on, {heads} pax',
'Hi Coach {first_name},

{class_name} at {time} on {day} stayed open for late bookings, and it is on with {heads} pax.

[Open my schedule]({schedule_link})

Thank you!

RPC Studio',
'<p>Hi Coach {first_name},</p><p>{class_name} at {time} on {day} stayed open for late bookings, and it is on with {heads} pax.</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>RPC Studio</p>',
'Hi Coach {first_name},

{class_name} at {time} on {day} stayed open for late bookings, and it is on with {heads} pax.

Open my schedule: {schedule_link}

Thank you!

RPC Studio'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, 'instructor_late_flex_off', '{time} did not fill{done_line}.',
'Hi Coach {first_name},

{class_name} at {time} on {day} did not fill, so it is not running{done_line}.

[Open my schedule]({schedule_link})

Thank you!

RPC Studio',
'<p>Hi Coach {first_name},</p><p>{class_name} at {time} on {day} did not fill, so it is not running{done_line}.</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>RPC Studio</p>',
'Hi Coach {first_name},

{class_name} at {time} on {day} did not fill, so it is not running{done_line}.

Open my schedule: {schedule_link}

Thank you!

RPC Studio'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- 8. The one-minute notifications cron gains the late flex step
-- =============================================================================
do $$
declare j record;
begin
  for j in select jobid from cron.job where jobname = 'studiior-notifications' loop
    perform cron.alter_job(j.jobid, command :=
      'select run_cron_group(array[''send_due_notifications'',''reconcile_notification_sends'',''sweep_inbound_replies'',''sweep_resend_webhooks'',''dispatch_push'',''reconcile_push_sends'',''sweep_late_flex''])');
  end loop;
end $$;

-- =============================================================================
-- 9. Grants: closed by default (by OID), then the client-callable few
-- =============================================================================
do $$
declare p record; n int := 0;
begin
  for p in
    select pr.oid::regprocedure as sig from pg_proc pr join pg_namespace ns on ns.oid = pr.pronamespace
     where ns.nspname = 'public'
       and pr.proname in ('late_flex_running_run','late_flex_anchor_run','late_flex_hold_anchor_run',
                          'late_flex_words','late_flex_book_by_run','late_flex_notice_run',
                          'late_flex_collapse_run','sweep_late_flex','member_chip',
                          'member_flex_states','free_first_eligible_classes_run','free_first_class_list')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', p.sig);
    execute format('grant execute on function %s to service_role', p.sig);
    n := n + 1;
  end loop;
  if n <> 12 then
    raise exception 'late flex grants matched % functions, expected 12', n;
  end if;
end $$;

grant execute on function member_flex_states(uuid, timestamptz, timestamptz, uuid) to authenticated;
grant execute on function free_first_class_list(uuid)                             to authenticated;

-- Anon surface unchanged: exactly sixteen. Nothing internal is client-reachable,
-- and the two member readers are authenticated-only again after their recreate.
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb');
  if n <> 16 then raise exception 'anon surface is %, expected exactly sixteen', n; end if;
  if exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
              where s.nspname = 'public'
                and p.proname in ('late_flex_running_run','late_flex_anchor_run','late_flex_hold_anchor_run',
                                  'late_flex_words','late_flex_book_by_run','late_flex_notice_run',
                                  'late_flex_collapse_run','sweep_late_flex','member_chip',
                                  'free_first_eligible_classes_run')
                and (has_function_privilege('anon', p.oid, 'execute')
                     or has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 'an internal late flex function is reachable by a client role';
  end if;
  if not has_function_privilege('authenticated', 'member_flex_states(uuid, timestamptz, timestamptz, uuid)', 'execute')
     or has_function_privilege('anon', 'member_flex_states(uuid, timestamptz, timestamptz, uuid)', 'execute')
     or not has_function_privilege('authenticated', 'free_first_class_list(uuid)', 'execute')
     or has_function_privilege('anon', 'free_first_class_list(uuid)', 'execute') then
    raise exception 'a member reader lost or gained a grant in its recreate';
  end if;
end $$;
