-- re-issues: occurrence_paid_count_run(uuid), member_flex_states(uuid, timestamptz, timestamptz, uuid), set_occurrence_day_tier_run(uuid, text), tg_flex_reached_minimum(), snapshot_start_headcount(uuid), class_seats_used_run(uuid), evaluate_commitment(uuid), flex_pending(uuid), commitment_pending(uuid), schedule_range(uuid, date, date), sweep_flex_rescue(timestamptz), cancel_booking(uuid), offer_waitlist_seat(uuid), book_class(uuid, uuid, booking_source, text, payment_source, uuid), move_booking(uuid, uuid), book_first_free(uuid, uuid, text, text), reserve_free_first(uuid), xendit_begin_purchase(uuid, uuid, text), plan_buy_begin(uuid, uuid, text, text, text, text, boolean), plan_change_run(uuid, text, jsonb, text), studio_by_slug(text, boolean), push_templates()
-- creates: plan_sale_refusal_run(uuid), booking_is_join_run(uuid, uuid, payment_source, uuid), join_coach_teaches_run(uuid, uuid), occurrence_member_paid_run(uuid), release_join_bookings_run(uuid), tg_join_release()
--
-- Step 25. Decision 132 (a plan's sale window), Decision 133 (coaches join a
-- class, never lead it) and Decision 133 (a) (members cannot write booking rows
-- directly). Every re-issue is the live definition with one asserted edit.

-- =============================================================================
-- 1. Columns
-- =============================================================================
alter table membership_plans
  add column if not exists sale_starts_at timestamptz,
  add column if not exists sale_ends_at   timestamptz;
alter table membership_plans drop constraint if exists membership_plans_sale_window_check;
alter table membership_plans add constraint membership_plans_sale_window_check
  check (sale_starts_at is null or sale_ends_at is null or sale_ends_at > sale_starts_at);
comment on column membership_plans.sale_starts_at is
  'Decision 132: on sale from (null = no start). Outside the window members and guests cannot buy; staff can.';
comment on column membership_plans.sale_ends_at is
  'Decision 132: on sale until (null = no end). Memberships already bought are never affected.';

alter table bookings add column if not exists is_join boolean not null default false;
comment on column bookings.is_join is
  'Decision 133: a member''s own booking by an active coach (or on a staff-only free plan). Stamped at booking, never re-derived. Never counts toward a minimum, a confirm, the cut-off or pay.';

-- =============================================================================
-- 2. 133 (a): members cannot write booking rows directly. Every member write
--    goes through a SECURITY DEFINER function; reads are unchanged.
-- =============================================================================
drop policy if exists bookings_self_insert on bookings;
drop policy if exists bookings_self_update on bookings;

-- =============================================================================
-- 3. 132: plans_member_read is unchanged. The coach desk reads plans through
--    it and shows an off-sale plan with a "Not on sale" tag, so the window is
--    applied by every member and guest buy list in the app, and enforced by the
--    purchase functions below (plan_sale_refusal_run).
-- =============================================================================

-- =============================================================================
-- 4. New helpers
-- =============================================================================

-- 132: null while the plan is on sale, else the sentence a buyer is shown.
create or replace function plan_sale_refusal_run(p_plan_id uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select case
    when mp.sale_ends_at is not null and mp.sale_ends_at <= now() then 'This offer has ended.'
    when mp.sale_starts_at is not null and mp.sale_starts_at > now() then
      'This offer starts '
      || to_char(mp.sale_starts_at at time zone s.timezone, 'FMDD Mon')
      || case when extract(year from mp.sale_starts_at at time zone s.timezone)
                   <> extract(year from now() at time zone s.timezone)
              then to_char(mp.sale_starts_at at time zone s.timezone, ' YYYY') else '' end
      || ' at '
      || fmt_clock(mp.sale_starts_at, s.timezone,
                   coalesce((select ss.time_format from studio_settings ss
                              where ss.studio_id = mp.studio_id), '24h'))
      || '.'
  end
    from membership_plans mp
    join studios s on s.id = mp.studio_id
   where mp.id = p_plan_id;
$$;

-- 133: is this member's own booking a join booking? An active coach of this
-- studio, or paid with a staff-only free plan (the Complimentary Team plan).
create or replace function booking_is_join_run(p_member_id uuid, p_studio_id uuid,
                                               p_pay payment_source, p_membership_id uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce(exists (
           select 1 from members m
             join studio_staff ss on ss.user_id = m.user_id and ss.studio_id = p_studio_id
                                 and ss.status = 'active'
             join instructors i on i.staff_id = ss.id and i.status = 'active'
            where m.id = p_member_id and m.user_id is not null), false)
      or coalesce(p_pay in ('membership', 'class_pack') and exists (
           select 1 from memberships ms
             join membership_plans mp on mp.id = ms.plan_id
            where ms.id = p_membership_id
              and mp.visibility = 'staff_only' and mp.price_cents = 0), false);
$$;

-- 133: does this member's login teach this class?
create or replace function join_coach_teaches_run(p_member_id uuid, p_occurrence_id uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce(exists (
           select 1 from members m
             join studio_staff ss on ss.user_id = m.user_id
             join instructors i on i.staff_id = ss.id
             join class_occurrences o on o.instructor_id = i.id and o.studio_id = ss.studio_id
            where m.id = p_member_id and m.user_id is not null and o.id = p_occurrence_id), false);
$$;

-- 133: paid bookings by members who are not joining (booked or attended, not
-- an unpaid drop-in under 81 (b), not a checkout hold under 88 (e)).
create or replace function occurrence_member_paid_run(p_occurrence_id uuid)
returns int
language sql stable security definer set search_path = public
as $$
  select count(*)::int
    from bookings b
   where b.occurrence_id = p_occurrence_id
     and b.status in ('booked', 'attended')
     and not coalesce(b.is_join, false)
     and not (coalesce(b.payment_source = 'drop_in', false)
              and not exists (select 1 from payments pmt
                               where pmt.booking_id = b.id
                                 and pmt.status in ('succeeded','partially_refunded')));
$$;

-- 133: the last paying member has gone, so every join seat on a future class is
-- released with no penalty, through cancel_booking under its release flag, and
-- the person is told once.
create or replace function release_join_bookings_run(p_occurrence_id uuid)
returns int
language plpgsql security definer set search_path = public
as $$
declare o class_occurrences%rowtype; r record; v_n int := 0; v_tz text; v_class text;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or o.status <> 'scheduled' or o.starts_at <= now() then return 0; end if;
  if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) > 0 then return 0; end if;
  select timezone into v_tz from studios where id = o.studio_id;
  v_class := coalesce(nullif(o.name, ''), (select name from class_types where id = o.class_type_id), 'your class');
  for r in select b.id, b.member_id from bookings b
            where b.occurrence_id = p_occurrence_id and coalesce(b.is_join, false)
              and b.status in ('booked', 'pending_payment')
            order by b.booked_at
  loop
    -- On time whatever the clock says: the studio's rule released it, not them.
    update bookings set free_cancel_until = now() + interval '1 hour' where id = r.id;
    perform set_config('studiior.join_release', '1', true);
    perform cancel_booking(r.id);
    perform set_config('studiior.join_release', '', true);
    perform queue_notification(o.studio_id, r.member_id, 'join_released',
      jsonb_build_object('time', fmt_clock_s(o.starts_at, o.studio_id),
                         'class_name', v_class,
                         'day', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth'),
                         'book_url', member_portal_url(o.studio_id, '/book'),
                         'occurrence_id', p_occurrence_id),
      'join_released:' || r.id);
    insert into audit_logs (studio_id, action, entity_table, entity_id, after)
    values (o.studio_id, 'booking.join_released', 'bookings', r.id,
            jsonb_build_object('occurrence_id', p_occurrence_id, 'member_id', r.member_id));
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- 133: a paying member's booking left its class (cancelled, released, expired
-- or moved away). Join bookings themselves never trigger a release.
create or replace function tg_join_release()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if coalesce(old.is_join, false) then return null; end if;
  perform release_join_bookings_run(old.occurrence_id);
  return null;
end $$;

drop trigger if exists bookings_join_release on bookings;
create trigger bookings_join_release
  after update of status, occurrence_id on bookings
  for each row
  when ((old.status in ('booked', 'attended', 'pending_payment')
         and new.status not in ('booked', 'attended', 'pending_payment'))
        or old.occurrence_id is distinct from new.occurrence_id)
  execute function tg_join_release();

-- =============================================================================
-- 5. 133: the release email, signed as the team's emails are
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('join_released', 'Your spot in the {time} class was released',
'Hi {first_name},

The {time} class no longer has members booked, so your spot was released.

{class_name}, {day}. Nothing is owed for it.

Thank you!

{studio_name}',
'<p>Hi {first_name},</p><p>The {time} class no longer has members booked, so your spot was released.</p><p>{class_name}, {day}. Nothing is owed for it.</p><p>Thank you!</p><p>{studio_name}</p>',
'Decision 133. To a coach (or a Complimentary Team member) whose join booking is released because the last paying member left the class. Email and push, once per booking.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, 'join_released', 'Your spot in the {time} class was released',
'Hi {first_name},

The {time} class no longer has members booked, so your spot was released.

{class_name}, {day}. Nothing is owed for it.

Thank you!

RPC Studio',
'<p>Hi {first_name},</p><p>The {time} class no longer has members booked, so your spot was released.</p><p>{class_name}, {day}. Nothing is owed for it.</p><p>Thank you!</p><p>RPC Studio</p>',
'Hi {first_name},

The {time} class no longer has members booked, so your spot was released.

{class_name}, {day}. Nothing is owed for it.

Thank you!

RPC Studio'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- 6. Re-issues (live definitions, one asserted edit each)
-- =============================================================================

-- ---------------------------------------------------------------- occurrence_paid_count_run
CREATE OR REPLACE FUNCTION public.occurrence_paid_count_run(p_occurrence_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select count(*)::int
    from bookings b
   where b.occurrence_id = p_occurrence_id
     and b.status in ('booked','attended','no_show','pending_payment')
     -- Decision 133: a coach's join booking never counts.
     and not coalesce(b.is_join, false)
     and not (coalesce(b.payment_source = 'drop_in', false)
              and not exists (select 1 from payments pmt
                               where pmt.booking_id = b.id
                                 and pmt.status in ('succeeded','partially_refunded')));
$function$;

-- ---------------------------------------------------------------- member_flex_states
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
               -- Decision 133: a coach's join booking never counts.
               and not coalesce(b.is_join, false)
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

-- ---------------------------------------------------------------- set_occurrence_day_tier_run
CREATE OR REPLACE FUNCTION public.set_occurrence_day_tier_run(p_occurrence_id uuid, p_tier text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; st studio_settings%rowtype; s studios%rowtype;
        v_dir text; v_min int; v_cut timestamptz; v_tz text; v_fmt text; r record; v_restore boolean;
begin
  if p_tier not in ('core','flex') then
    raise exception 'tier must be core or flex' using errcode = 'PT422';
  end if;
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  if o.status <> 'scheduled' or o.committed_at is not null or now() >= o.starts_at then
    raise exception 'decided at the cut-off' using errcode = 'PT409';
  end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  select * into s  from studios where id = o.studio_id;
  v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');

  -- A flip back to the saved original direction restores the saved values.
  v_restore := o.day_tier_saved is not null and p_tier = (o.day_tier_saved ->> 'dir');
  if v_restore then
    update class_occurrences
       set flex = (o.day_tier_saved ->> 'flex')::boolean,
           minimum_bookings = nullif(o.day_tier_saved ->> 'minimum_bookings','')::int,
           guarantee_tier = nullif(o.day_tier_saved ->> 'guarantee_tier','')::guarantee_tier,
           day_tier_saved = null, updated_at = now()
     where id = p_occurrence_id;

    -- Decision 21 (e): switching to flex clears stale reached-minimum marks on an
    -- uncommitted class (the guard above refuses a committed one) and re-latches
    -- only if paid seats already meet the new minimum (paid = the 81b predicate).
    if p_tier = 'flex' then
      update class_occurrences
         set flex_reached_minimum_at = null, core_reached_minimum_at = null
       where id = p_occurrence_id;
      select minimum_bookings into v_min from class_occurrences where id = p_occurrence_id;
      if v_min is not null and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id
             and b.status in ('booked','attended','no_show','pending_payment')
             -- Decision 133: a coach's join booking never counts.
             and not coalesce(b.is_join, false)
             and not (coalesce(b.payment_source = 'drop_in', false)
                      and not exists (select 1 from payments pmt
                                       where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) >= v_min then
        update class_occurrences set flex_reached_minimum_at = now() where id = p_occurrence_id;
      end if;
    end if;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'occurrence.day_tier_restored', 'class_occurrences', p_occurrence_id,
            jsonb_build_object('to', p_tier));
    return jsonb_build_object('ok', true, 'occurrence_id', p_occurrence_id, 'tier', p_tier, 'restored', true);
  end if;

  -- Otherwise apply the override, saving the original once.
  select case when g.tier = 'flex' then 'flex' else 'core' end into v_dir
    from occurrence_guarantee_run(p_occurrence_id) g;
  if o.day_tier_saved is null then
    update class_occurrences
       set day_tier_saved = jsonb_build_object('dir', v_dir, 'flex', o.flex,
             'minimum_bookings', o.minimum_bookings, 'guarantee_tier', o.guarantee_tier)
     where id = p_occurrence_id;
  end if;

  if p_tier = 'flex' then
    v_min := coalesce(st.flex_min_bookings, 2);
    update class_occurrences
       set flex = true, minimum_bookings = v_min, guarantee_tier = null, updated_at = now()
     where id = p_occurrence_id;

    -- Decision 21 (e): switching to flex clears stale reached-minimum marks on an
    -- uncommitted class (the guard above refuses a committed one) and re-latches
    -- only if paid seats already meet the new minimum (paid = the 81b predicate).
    if p_tier = 'flex' then
      update class_occurrences
         set flex_reached_minimum_at = null, core_reached_minimum_at = null
       where id = p_occurrence_id;
      select minimum_bookings into v_min from class_occurrences where id = p_occurrence_id;
      if v_min is not null and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id
             and b.status in ('booked','attended','no_show','pending_payment')
             -- Decision 133: a coach's join booking never counts.
             and not coalesce(b.is_join, false)
             and not (coalesce(b.payment_source = 'drop_in', false)
                      and not exists (select 1 from payments pmt
                                       where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) >= v_min then
        update class_occurrences set flex_reached_minimum_at = now() where id = p_occurrence_id;
      end if;
    end if;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'occurrence.day_tier_flex', 'class_occurrences', p_occurrence_id,
            jsonb_build_object('minimum_bookings', v_min));
    -- Tell members already booked that it now runs only if it reaches the minimum.
    select cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id);
    for r in select b.member_id from bookings b
               where b.occurrence_id = p_occurrence_id and b.status in ('booked','pending_payment') loop
      perform queue_notification(o.studio_id, r.member_id, 'day_tier_flex',
        jsonb_build_object('class_name', coalesce(o.name, (select name from class_types where id = o.class_type_id)),
          'when', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth') || ' at ' || fmt_clock(o.starts_at, v_tz, v_fmt),
          'min', v_min::text,
          'cutoff', case when v_cut is not null then fmt_clock(v_cut, v_tz, v_fmt) || ' on ' || to_char(v_cut at time zone v_tz, 'FMDay FMDD FMMonth') else 'the cut-off' end,
          'manage_link', member_portal_url(o.studio_id, '/class/' || o.id),
          'book_url', member_portal_url(o.studio_id, '/book')),
        'day_flex:' || p_occurrence_id::text || ':' || r.member_id::text);
    end loop;
  else
    -- Core today on a flex class: runs regardless of bookings (the always path).
    update class_occurrences
       set guarantee_tier = 'always'::guarantee_tier, updated_at = now()
     where id = p_occurrence_id;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'occurrence.day_tier_core', 'class_occurrences', p_occurrence_id,
            jsonb_build_object('runs_regardless', true));
  end if;
  return jsonb_build_object('ok', true, 'occurrence_id', p_occurrence_id, 'tier', p_tier, 'restored', false);
end $function$;

-- ---------------------------------------------------------------- tg_flex_reached_minimum
CREATE OR REPLACE FUNCTION public.tg_flex_reached_minimum()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g record; v_paid int; v_live int;
begin
  -- Cheap exits first: only a flex, scheduled class with a coach.
  if not (coalesce(new.flex, false) or new.guarantee_tier is not distinct from 'flex')
     or new.status <> 'scheduled'
     or new.instructor_id is null then
    return new;
  end if;
  -- A committed class only matters when a seat went (Decision 21 (f)(3)).
  if new.committed_at is not null and new.booked_count >= old.booked_count then
    return new;
  end if;

  select * into g from occurrence_guarantee_run(new.id) g;
  -- Decision 81b: the latch (Decision 21) is set by PAID seats only, so an
  -- unpaid drop-in (the pay_first predicate) does not make a flex class go
  -- ahead or email the instructor. booked_count still counts the held seat
  -- for capacity; only this decision excludes it.
  select count(*)::int into v_paid from bookings
   where occurrence_id = new.id
     and status in ('booked','attended','no_show','pending_payment')
     -- Decision 133: a coach's join booking never counts.
     and not coalesce(bookings.is_join, false)
     and not (coalesce(bookings.payment_source = 'drop_in', false)
              and not exists (select 1 from payments pmt
                               where pmt.booking_id = bookings.id
                                 and pmt.status in ('succeeded','partially_refunded')));
  -- Only a class that BEHAVES as flex (studio switch on) has a minimum to
  -- reach; occurrence_guarantee demotes a flex class at a flex-off studio to
  -- 'always', which is correctly ignored here.
  if g.tier is distinct from 'flex' or g.minimum is null then
    return new;
  end if;

  if new.committed_at is not null then
    -- Decision 21 (f)(3): after the cut-off, a confirmed flex class that has
    -- lost every live booking (and has not started) is cancelled at once.
    if new.starts_at > now() then
      select count(*)::int into v_live from bookings
       where occurrence_id = new.id and status in ('booked','attended','pending_payment');
      if v_live = 0 then perform flex_emptied_run(new.id); end if;
    end if;
    return new;
  end if;

  if new.flex_reached_minimum_at is not null then
    -- Decision 21 (f)(1): before the cut-off the latch follows the live paid
    -- count; it clears the moment paid seats drop below the minimum.
    if v_paid < g.minimum and (g.cutoff_at is null or now() < g.cutoff_at) then
      update class_occurrences set flex_reached_minimum_at = null
       where id = new.id and flex_reached_minimum_at is not null;
    end if;
    return new;
  end if;

  if v_paid < g.minimum then
    return new;
  end if;

  -- The latch is stamped (the commit sweep and other code read it); Decision 101
  -- removes the per-class flex_going_ahead email — flex_going_ahead was the
  -- flex-tier twin of core_committed, and the instructor now learns a class is
  -- going ahead from sweep_commitments' instructor_daily_digest at the cut-off,
  -- not at the first booking that crosses the minimum.
  update class_occurrences set flex_reached_minimum_at = now()
   where id = new.id and flex_reached_minimum_at is null;

  return new;
end $function$;

-- ---------------------------------------------------------------- snapshot_start_headcount
CREATE OR REPLACE FUNCTION public.snapshot_start_headcount(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o class_occurrences%rowtype; v_start int; v_rec instructor_pay_records%rowtype;
  c jsonb; v_new int; v_delta int; p pay_periods%rowtype; v_id uuid;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not is_service_context() and not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'the start snapshot is a background job' using errcode = 'PT403';
  end if;

  -- Idempotent: stamped once.
  if o.booked_at_start is not null then
    return jsonb_build_object('ok', true, 'already', 'snapshotted',
                              'booked_at_start', o.booked_at_start);
  end if;
  if o.starts_at > now() then
    return jsonb_build_object('ok', true, 'skipped', 'not started');
  end if;
  -- Only a committed, still-scheduled class trues up on headcount. A not_running
  -- or otherwise cancelled class is paid by its cancellation rule, not a count.
  if o.committed_at is null or o.status <> 'scheduled' then
    return jsonb_build_object('ok', true, 'skipped', 'not a committed running class');
  end if;

  -- THE SAME statuses evaluate_commitment counts, written the same way, so the
  -- cutoff snapshot and the start snapshot can never disagree about a body.
  select count(*)::int into v_start from bookings
   where occurrence_id = p_occurrence_id
     and status in ('booked','attended','no_show','pending_payment')
     -- Decision 81b: an UNPAID drop-in (the pay_first predicate) holds its
     -- seat but is not counted here, so it never keeps a class alive and
     -- never adds to the pay headcount until it is paid.
     -- Decision 133: a coach's join booking never counts.
     and not coalesce(bookings.is_join, false)
     and not (coalesce(bookings.payment_source = 'drop_in', false)
              and not exists (select 1 from payments pmt
                               where pmt.booking_id = bookings.id
                                 and pmt.status in ('succeeded','partially_refunded')));

  update class_occurrences set booked_at_start = v_start, updated_at = now()
   where id = p_occurrence_id;

  -- Nothing to true up unless a class pay record was written at the cutoff
  -- (payroll off, or no rate on file, leaves none — and there is nothing owed).
  select * into v_rec from instructor_pay_records
   where occurrence_id = p_occurrence_id and type = 'class';
  if not found then
    return jsonb_build_object('ok', true, 'booked_at_start', v_start, 'record', 'none');
  end if;

  -- Recompute now that booked_at_start is stamped: greatest(cutoff, start).
  c := compute_class_pay_run(p_occurrence_id);
  if not (c ->> 'ok')::boolean then
    return jsonb_build_object('ok', true, 'booked_at_start', v_start, 'recompute', c);
  end if;
  v_new := (c ->> 'amount_cents')::int;
  v_delta := v_new - v_rec.amount_cents;

  select * into p from pay_periods where id = v_rec.period_id;

  -- greatest() can only raise, never lower; a late cancel picks the cutoff. When
  -- the count moved but the money did not (still below the per-head threshold),
  -- fold the start count into the basis so the statement can show it — but only
  -- while the period is open (a closed one is immutable and already paid).
  if v_delta <= 0 then
    if p.status = 'open' then
      update instructor_pay_records set basis = c -> 'basis' where id = v_rec.id;
    end if;
    return jsonb_build_object('ok', true, 'booked_at_start', v_start,
      'booked_at_cutoff', coalesce(o.booked_at_cutoff, 0), 'delta_cents', 0);
  end if;

  if p.status = 'open' then
    -- Same open period: raise the amount in place and record what it now rests on.
    update instructor_pay_records
       set amount_cents = v_new, basis = c -> 'basis'
     where id = v_rec.id;
    return jsonb_build_object('ok', true, 'booked_at_start', v_start,
      'trued_up', 'in_place', 'delta_cents', v_delta, 'amount_cents', v_new);
  end if;

  -- The period is CLOSED — already paid, and immutable at the trigger. Decision
  -- 22's correction mechanism: the difference is an adjustment in the next open
  -- period, naming the class and why. Idempotent — one true-up adjustment ever.
  if exists (select 1 from instructor_pay_records
              where type = 'adjustment' and basis ->> 'true_up_of' = p_occurrence_id::text) then
    return jsonb_build_object('ok', true, 'booked_at_start', v_start,
      'trued_up', 'already_adjusted');
  end if;
  p := next_open_pay_period(o.studio_id);
  insert into instructor_pay_records (
    studio_id, instructor_id, period_id, type, amount_cents, currency,
    rate_version_id, basis, note, created_by)
  values (o.studio_id, o.instructor_id, p.id, 'adjustment', v_delta, (c ->> 'currency'),
          (c ->> 'rate_version_id')::uuid,
          jsonb_build_object('true_up_of', p_occurrence_id, 'original_period', v_rec.period_id,
            'booked_at_cutoff', coalesce(o.booked_at_cutoff, 0), 'booked_at_start', v_start,
            'reason', 'late bookings after cutoff'),
          o.name || ': late bookings after cutoff', auth.uid())
  returning id into v_id;
  return jsonb_build_object('ok', true, 'booked_at_start', v_start,
    'trued_up', 'adjustment', 'adjustment_id', v_id, 'delta_cents', v_delta);
end $function$;

-- ---------------------------------------------------------------- class_seats_used_run
CREATE OR REPLACE FUNCTION public.class_seats_used_run(p_occurrence_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select count(distinct b.member_id)::int
    from bookings b
   where b.occurrence_id = p_occurrence_id
     -- Decision 133: a coach's join booking never counts, whatever its status.
     and not coalesce(b.is_join, false)
     and (b.status in ('attended', 'late_cancelled')
          or (b.status in ('booked','no_show')
              and not coalesce(b.provisional, false)
              -- Decision 81b: an unpaid drop-in that has not come in (booked or
              -- a no-show) never adds to pay until it is paid.
              and not (coalesce(b.payment_source = 'drop_in', false)
                       and not exists (select 1 from payments pmt
                                        where pmt.booking_id = b.id
                                          and pmt.status in ('succeeded','partially_refunded')))));
$function$;

-- ---------------------------------------------------------------- evaluate_commitment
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
     -- Decision 133: a coach's join booking never counts.
     and not coalesce(bookings.is_join, false)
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

-- ---------------------------------------------------------------- flex_pending
CREATE OR REPLACE FUNCTION public.flex_pending(p_studio_id uuid)
 RETURNS TABLE(occ_id uuid, occ_name text, starts_at timestamp with time zone, local_when text, booked integer, minimum integer, short_by integer, due_at timestamp with time zone, past_due boolean, reached_minimum boolean, paid_count integer, unpaid_count integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- DEPRECATED: commitment_pending() is the one to call. This exists only so
  -- the existing flex screen does not break in the same migration that changes
  -- what it is a view of.
  -- Decision 22(e): the latch and the paid / unpaid counts for the state chip.
  select cp.occ_id, cp.occ_name, cp.starts_at, cp.local_when, cp.booked, cp.minimum, cp.short_by,
         cp.due_at, cp.past_due,
         (o.flex_reached_minimum_at is not null or o.committed_at is not null),
         (select count(*)::int from bookings b where b.occurrence_id = cp.occ_id
             and b.status in ('booked','attended','no_show','pending_payment')
             -- Decision 133: a coach's join booking never counts.
             and not coalesce(b.is_join, false)
             and not (coalesce(b.payment_source = 'drop_in', false)
                      and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                                        and pmt.status in ('succeeded','partially_refunded')))),
         (select count(*)::int from bookings b where b.occurrence_id = cp.occ_id
             and b.status in ('booked','attended','no_show','pending_payment')
             and coalesce(b.payment_source = 'drop_in', false)
             and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                               and pmt.status in ('succeeded','partially_refunded')))
    from commitment_pending(p_studio_id) cp
    join class_occurrences o on o.id = cp.occ_id
   where cp.tier = 'flex';
$function$;

-- ---------------------------------------------------------------- commitment_pending
CREATE OR REPLACE FUNCTION public.commitment_pending(p_studio_id uuid)
 RETURNS TABLE(occ_id uuid, occ_name text, starts_at timestamp with time zone, local_when text, tier guarantee_tier, booked integer, minimum integer, short_by integer, due_at timestamp with time zone, cutoff_shape text, past_due boolean, instructor_id uuid, is_adjacent boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; s studio_settings%rowtype;
begin
  if not coalesce(is_manager_up(p_studio_id), false) and not is_service_context() then
    raise exception 'only owners and managers see this' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  if v_tz is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  select * into s from studio_settings where studio_id = p_studio_id;
  -- Either switch puts classes in scope; occurrence_guarantee_run() decides which
  -- tiers those are. Neither means nothing is ever pending, which is what
  -- "sees no change" means.
  if not coalesce(s.guarantees_enabled, false)
     and not coalesce(s.flex_enabled, false) then
    return;
  end if;

  return query
  select o.id, o.name, o.starts_at,
         to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMon, HH24:MI'),
         g.tier, b.n, g.minimum, greatest(0, g.minimum - b.n),
         g.cutoff_at, g.cutoff_shape, now() >= g.cutoff_at,
         o.instructor_id, occurrence_is_adjacent_run(o.id)
    from class_occurrences o
    cross join lateral occurrence_guarantee_run(o.id) g
    cross join lateral (
      select count(*)::int as n from bookings bk
       where bk.occurrence_id = o.id
         and bk.status in ('booked','attended','no_show','pending_payment')
         -- Decision 133: a coach's join booking never counts.
         and not coalesce(bk.is_join, false)
    ) b
   where o.studio_id = p_studio_id
     and o.status = 'scheduled'
     and o.committed_at is null
     -- Decision 21 (f)(4): an always-runs class's decision time IS its start, so
     -- it stays pending for a day after it starts (the sweep runs every 15
     -- minutes) and is committed then, which writes its pay line.
     and (o.starts_at > now() or (g.tier = 'always' and o.starts_at > now() - interval '1 day'))
     -- 'always' is included: it commits at its start time. Only a class with no
     -- cutoff at all — a studio with both switches off — is out of scope.
     and g.cutoff_at is not null
     -- Decision 25: a draft month is not decided. Nobody can book a class in
     -- it, so a flex class evaluated there would be cancelled for want of the
     -- bookings it was never allowed to take.
     and occurrence_published(o.id)
   order by o.starts_at;
end $function$;

-- ---------------------------------------------------------------- schedule_range
CREATE OR REPLACE FUNCTION public.schedule_range(p_studio_id uuid, p_from date, p_to date)
 RETURNS TABLE(occ_id uuid, occ_name text, starts_at timestamp with time zone, ends_at timestamp with time zone, local_date date, local_start text, local_end text, start_minutes integer, end_minutes integer, occ_instructor_id uuid, room_name text, occ_capacity integer, occ_booked integer, occ_waitlist integer, occ_staffing text, occ_status text, occ_flex boolean, occ_confirmed boolean, occ_tier text, occ_standalone boolean, occ_series_tier text, occ_minimum integer, occ_cancellation_cause text, occ_assignment_requested boolean, occ_assignment_confirmed boolean, occ_free_first jsonb, occ_hidden boolean, occ_is_private boolean, occ_reached_minimum boolean, occ_paid_count integer, occ_unpaid_count integer, has_growth_suggestion boolean, growth_suggestion jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_ff boolean; v_growth jsonb; v_today date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) and not is_service_context() then
    raise exception 'the timetable is the owner''s and managers'' to see'
      using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  if v_tz is null then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;
  if p_to < p_from then
    raise exception 'that range ends before it starts' using errcode = 'PT400';
  end if;
  if p_to - p_from > 62 then
    raise exception 'ask for at most 62 days at a time' using errcode = 'PT422';
  end if;

  -- Decision 30 amendment (b) follow-up: only compute the per-class free-first
  -- state when the studio uses the feature — otherwise it is null and the popup
  -- card and the "Trials" marker are hidden.
  select free_first_class_enabled into v_ff from studio_settings where studio_id = p_studio_id;

  -- Decision 106(a): the latest weekly growth review's live proposals, keyed on
  -- series plus weekday, minus the ones a manager dismissed.
  v_today := (now() at time zone v_tz)::date;
  select coalesce(jsonb_object_agg((s ->> 'series_id') || '|' || (s ->> 'dow'), s), '{}'::jsonb)
    into v_growth
    from (select action_payload from ai_insights
           where studio_id = p_studio_id and type = 'growth' and subject_id is null
           order by for_date desc, created_at desc limit 1) gi
    cross join lateral jsonb_array_elements(coalesce(gi.action_payload -> 'coaches', '[]'::jsonb)) c
    cross join lateral jsonb_array_elements(coalesce(c -> 'days', '[]'::jsonb)) d
    cross join lateral jsonb_array_elements(coalesce(d -> 'slots', '[]'::jsonb)) s
   where s ->> 'action' is not null and s ? 'dow'
     and not exists (select 1 from growth_dismissals gd
                      where gd.series_id = (s ->> 'series_id')::uuid
                        and gd.dow = (s ->> 'dow')::int and gd.expires_on > v_today);

  return query
  select o.id, o.name, o.starts_at, o.ends_at,
         (o.starts_at at time zone v_tz)::date,
         to_char(o.starts_at at time zone v_tz, 'HH24:MI'),
         to_char(o.ends_at   at time zone v_tz, 'HH24:MI'),
         (extract(hour from o.starts_at at time zone v_tz) * 60
          + extract(minute from o.starts_at at time zone v_tz))::int,
         (extract(hour from o.ends_at at time zone v_tz) * 60
          + extract(minute from o.ends_at at time zone v_tz))::int,
         o.instructor_id, r.name, o.capacity, o.booked_count, o.waitlist_count,
         o.staffing::text, o.status::text,
         o.flex, o.committed_at is not null,
         g.tier::text,
         (g.tier = 'flex' and not occurrence_is_adjacent_run(o.id)),
         coalesce(
           o.guarantee_tier,
           case when o.flex then 'flex'::guarantee_tier end,
           ser.guarantee_tier,
           case when ser.flex then 'flex'::guarantee_tier end,
           'core'::guarantee_tier)::text,
         g.minimum,
         o.cancellation_cause::text,
         o.assignment_requested_at is not null,
         o.assignment_confirmed_at is not null,
         case when coalesce(v_ff, false) then effective_free_first(o.id) else null end,
         o.hidden_from_members,
         coalesce(o.is_private, false),
         -- Decision 22(e): the running latch and the count it uses (paid seats;
         -- an unpaid drop-in does not count, Decision 81b), plus the unpaid seats.
         o.flex_reached_minimum_at is not null,
         pc.paid, pc.unpaid,
         gs.sug is not null,
         gs.sug
    from class_occurrences o
    cross join lateral (
      select count(*) filter (where not unpaid_dropin)::int as paid,
             count(*) filter (where unpaid_dropin)::int as unpaid
        from (select coalesce(b.payment_source = 'drop_in', false)
                     and not exists (select 1 from payments pmt
                                      where pmt.booking_id = b.id
                                        and pmt.status in ('succeeded','partially_refunded')) as unpaid_dropin
                from bookings b
               where b.occurrence_id = o.id
                 and b.status in ('booked','attended','no_show','pending_payment')
                 -- Decision 133: a coach's join booking never counts.
                 and not coalesce(b.is_join, false)) bb) pc
    cross join lateral occurrence_guarantee_run(o.id) g
    left join class_series ser on ser.id = o.series_id
    left join lateral (
      select case
               when o.series_id is null or o.status <> 'scheduled' or o.starts_at <= now() then null
               when sg is null then null
               -- Already the tier the review proposes: nothing to suggest.
               when coalesce(o.guarantee_tier, case when o.flex then 'flex'::guarantee_tier end,
                             ser.guarantee_tier, case when ser.flex then 'flex'::guarantee_tier end,
                             'core'::guarantee_tier)::text
                    = (sg ->> 'proposed_tier') then null
               else sg || jsonb_build_object('class_occurrence_id', o.id,
                      'budget', (select core_classes_per_week from instructors where id = o.instructor_id))
             end as sug
        from (select v_growth -> (o.series_id::text || '|'
                                  || extract(isodow from o.starts_at at time zone v_tz)::int::text) as sg) z
    ) gs on true
    left join rooms r on r.id = o.room_id
   where o.studio_id = p_studio_id
     and (o.status <> 'cancelled'
          or (not coalesce(o.is_private, false)
              and o.cancellation_cause in ('unmet_minimum','no_instructor','studio_fault','force_majeure','replaced_by_private')))
     and (o.starts_at at time zone v_tz)::date between p_from and p_to
   order by o.starts_at;
end $function$;

-- ---------------------------------------------------------------- sweep_flex_rescue
CREATE OR REPLACE FUNCTION public.sweep_flex_rescue(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r record; s studios%rowtype; st studio_settings%rowtype; v_tz text; v_fmt text;
  v_min int; v_booked int; v_n_more int; v_deadline timestamptz; v_send timestamptz;
  v_html text; v_txt text; v_day text; v_cutoff text; v_two int := 0; v_fin int := 0; v_key text;
  v_tpl2 text; v_tplf text;
begin
  for r in
    select b.id as booking_id, b.member_id, o.id as occ_id, o.studio_id, o.starts_at,
           coalesce(nullif(o.name, ''), ct.name) as class_name,
           coalesce(o.minimum_bookings, 0) as min_src,
           (b.payment_source = 'comp' and exists (
              select 1 from guest_passes gp
               where gp.guest_booking_id = b.id and gp.host_member_id is null)) as is_free_first
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join class_types ct on ct.id = o.class_type_id
     where b.status in ('booked','pending_payment')
       -- Decision 133: a coach's join booking is never asked to rescue a class.
       and not coalesce(b.is_join, false)
       and o.status = 'scheduled'
       and o.flex
       and o.flex_reached_minimum_at is null
       and o.committed_at is null
       and o.starts_at > p_now
       and o.starts_at < p_now + interval '9 days'
  loop
    select * into s from studios where id = r.studio_id;
    select * into st from studio_settings where studio_id = r.studio_id;
    v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
    v_min := greatest(coalesce(nullif(r.min_src, 0),
                               coalesce(st.flex_min_bookings, 1)), 1);
    -- Decision 133: "{n} more to go" counts paying members only.
    v_booked := occurrence_seats_taken(r.occ_id)
                - (select count(*)::int from bookings jb
                    where jb.occurrence_id = r.occ_id and coalesce(jb.is_join, false)
                      and jb.status in ('booked','pending_payment'));
    v_n_more := greatest(v_min - v_booked, 1);
    v_day := to_char(r.starts_at at time zone v_tz, 'FMDay FMDD FMMonth');
    -- Decision 95(a): a free first class gets the free twin, same keys/payload.
    v_tpl2 := case when r.is_free_first then 'free_rescue_2days' else 'flex_rescue_2days' end;
    v_tplf := case when r.is_free_first then 'free_rescue_final' else 'flex_rescue_final' end;

    if (p_now at time zone v_tz)::date = (r.starts_at at time zone v_tz)::date - 2 then
      v_send := quiet_hours_shift(
        ((r.starts_at at time zone v_tz)::date - 2 + time '10:00') at time zone v_tz, v_tz);
      v_key := 'flex_rescue_2days:' || r.booking_id::text;
      if not exists (select 1 from notifications where dedupe_key = v_key) then
        select html, txt into v_html, v_txt from flex_rescue_block(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, v_tpl2,
          jsonb_build_object('class_name', r.class_name, 'day', v_day, 'n_more', v_n_more,
            'class_list_core', v_html, 'class_list_core_text', v_txt,
            'studio_name', s.name, 'occurrence_id', r.occ_id),
          v_key, greatest(v_send, p_now));
        v_two := v_two + 1;
      end if;
    end if;

    select deadline_at into v_deadline from flex_deadline_for_run(r.occ_id);
    if v_deadline is not null
       and p_now >= v_deadline - make_interval(hours => coalesce(st.flex_rescue_hours_before, 3))
       and p_now < r.starts_at then
      v_cutoff := to_char(v_deadline at time zone v_tz, 'FMDy FMDD FMMon, ') || fmt_clock(v_deadline, v_tz, v_fmt);
      v_key := 'flex_rescue_final:' || r.booking_id::text;
      if not exists (select 1 from notifications where dedupe_key = v_key) then
        select html, txt into v_html, v_txt from flex_rescue_block(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, v_tplf,
          jsonb_build_object('class_name', r.class_name, 'day', v_day, 'n_more', v_n_more,
            'cutoff_time', v_cutoff, 'class_list_core', v_html, 'class_list_core_text', v_txt,
            'studio_name', s.name, 'occurrence_id', r.occ_id),
          v_key, p_now);
        v_fin := v_fin + 1;
      end if;
    end if;
  end loop;
  return jsonb_build_object('two_day', v_two, 'final', v_fin);
end $function$;

-- ---------------------------------------------------------------- cancel_booking
CREATE OR REPLACE FUNCTION public.cancel_booking(p_booking_id uuid)
 RETURNS cancel_result
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  b        bookings%rowtype;
  occ      class_occurrences%rowtype;
  st       studio_settings%rowtype;
  v_member members%rowtype;
  v_late   boolean;
  v_entry  credit_ledger%rowtype;
  v_bal    int;
  v_res    cancel_result;
  v_mins   int;
  v_window int;
  v_next   bookings%rowtype;
begin
  select * into b from bookings where id = p_booking_id;
  if not found then
    raise exception 'no such booking' using errcode = 'PT404';
  end if;

  select * into v_member from members where id = b.member_id for update;

  -- The member themselves, desk-up staff acting for them, or the backend.
  --
  -- The backend case is sweep_unpaid_dropins(), which runs from pg_cron with no
  -- JWT. It comes through here rather than cancelling rows itself so that a
  -- swept seat goes down exactly the same path as any other cancellation —
  -- booked_count decremented, and §4.2 offering the seat to the front of the
  -- waitlist. A freed seat nobody is offered is worse than a held one.
  --
  -- is_service_context() asks Postgres whether the effective role is one it
  -- marks superuser or bypassrls, so it is true for cron and can never be true
  -- for a signed-in member however they arrive (migration 024).
  if not (coalesce(v_member.user_id = auth.uid(), false)
          or is_desk_up(b.studio_id)
          or is_service_context()
          -- Decision 88 (e): a payment hold released with its checkout (the
          -- Xendit failure path runs from the anonymous webhook). The flag can
          -- only ever cancel a seat nobody has paid for.
          or (b.status = 'pending_payment'
              and coalesce(current_setting('studiior.hold_release', true), '') = '1')
          -- Decision 133: a coach's join seat, released when the last paying
          -- member leaves (release_join_bookings_run). The flag can only ever
          -- cancel a join booking.
          or (coalesce(b.is_join, false)
              and coalesce(current_setting('studiior.join_release', true), '') = '1')) then
    raise exception 'that is not your booking' using errcode = 'PT403';
  end if;

  if b.status not in ('booked', 'waitlisted', 'pending_payment') then
    raise exception 'this booking is already %', b.status using errcode = 'PT409';
  end if;

  select * into occ from class_occurrences where id = b.occurrence_id for update;
  select * into st  from studio_settings where studio_id = b.studio_id;

  -- Leaving a waitlist is free and unconditional — §4.1.
  if b.status = 'waitlisted' then
    update bookings set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid()
     where id = p_booking_id;
    update class_occurrences
       set waitlist_count = greatest(0, waitlist_count - 1)
     where id = occ.id;
    v_res := ('cancelled'::booking_status, false, null, false);
    return v_res;
  end if;

  -- A seat that was only ever held is never a LATE cancellation. Without this
  -- a member who opened Checkout inside the cancellation cutoff and closed the
  -- tab would have the sweep record a late_cancelled against them — a black
  -- mark, and on some studios a fee, for a class they never paid for.
  -- free_cancel_until overrides the cutoff. It is set when the studio moved
  -- the class significantly (migration 050) — the member agreed to a time and
  -- the studio changed it, so charging them for cancelling would be charging
  -- them for the studio's decision.
  v_late := b.status <> 'pending_payment'
            and now() > occ.starts_at - make_interval(mins => st.cancellation_cutoff_minutes)
            and not (b.free_cancel_until is not null and now() <= b.free_cancel_until);

  -- Cast explicitly: a CASE over two string literals is text, and assigning
  -- text to a booking_status column fails at runtime rather than at create
  -- time, so the function looked fine until something cancelled anything.
  update bookings
     set status = (case when v_late then 'late_cancelled' else 'cancelled' end)::booking_status,
         cancelled_at = now(), cancelled_by = auth.uid(),
         is_late_cancel = v_late
   where id = p_booking_id;

  update class_occurrences
     set booked_count = greatest(0, booked_count - 1)
   where id = occ.id;

  v_res.status := (case when v_late then 'late_cancelled' else 'cancelled' end)::booking_status;
  v_res.credit_returned := false;
  v_res.offer_made := false;

  -- Credit, if one was taken.
  if b.credit_entry_id is not null then
    select * into v_entry from credit_ledger where id = b.credit_entry_id;

    if v_late and coalesce(st.late_cancel_consumes_credit, true) then
      v_res.reason := 'Cancelled inside the notice period, so the class is used.';
    elsif v_entry.expires_at is not null and v_entry.expires_at < now() then
      -- §3.1: a credit cannot be resurrected past its expiry.
      v_res.reason := 'That class pack has expired, so the credit could not go back on.';
    else
      select coalesce(sum(delta), 0) into v_bal
        from credit_ledger
       where studio_id = b.studio_id and member_id = b.member_id;

      insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                 booking_id, balance_after, expires_at, actor_user_id)
      values (b.studio_id, b.member_id, v_entry.membership_id, 1, 'cancellation_refund',
              p_booking_id, v_bal + 1, v_entry.expires_at, auth.uid());

      if v_entry.membership_id is not null then
        update memberships set credits_remaining = coalesce(credits_remaining, 0) + 1
         where id = v_entry.membership_id;
      end if;
      v_res.credit_returned := true;
    end if;
  end if;

  -- §4.2: a freed seat offers itself to the front of the waitlist. §4.3 clamps
  -- the window, and refuses to make an offer nobody could realistically take.
  if coalesce(st.waitlist_enabled, true) then
    select * into v_next from bookings
     where occurrence_id = occ.id and status = 'waitlisted'
     -- Decision 133: a paying member waiting goes before a coach's join.
     order by coalesce(is_join, false), waitlist_position
     limit 1;

    if found then
      v_mins   := floor(extract(epoch from occ.starts_at - now()) / 60)::int;
      v_window := least(coalesce(st.waitlist_offer_window_minutes, 120),
                        v_mins - coalesce(st.waitlist_cutoff_minutes, 60));
      if v_window >= 15 then
        insert into waitlist_offers (studio_id, booking_id, occurrence_id, expires_at)
        values (occ.studio_id, v_next.id, occ.id,
                now() + make_interval(mins => v_window));
        v_res.offer_made := true;
      end if;
    end if;
  end if;

  return v_res;
end $function$;

-- ---------------------------------------------------------------- offer_waitlist_seat
CREATE OR REPLACE FUNCTION public.offer_waitlist_seat(p_occurrence_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare occ class_occurrences%rowtype; st studio_settings%rowtype; v_next bookings%rowtype;
  v_mins int; v_window int;
begin
  select * into occ from class_occurrences where id = p_occurrence_id for update;
  if not found or occ.status <> 'scheduled' then return false; end if;
  select * into st from studio_settings where studio_id = occ.studio_id;
  if not coalesce(st.waitlist_enabled, true) then return false; end if;

  -- One offer at a time: a pending offer already holds this occurrence's turn.
  if exists (select 1 from waitlist_offers
              where occurrence_id = occ.id and outcome is null) then
    return false;
  end if;
  -- Only when a seat is actually free.
  if occurrence_seats_taken(occ.id) >= occ.capacity then return false; end if;

  select * into v_next from bookings
   where occurrence_id = occ.id and status = 'waitlisted'
   -- Decision 133: a paying member waiting goes before a coach's join.
   order by coalesce(is_join, false), waitlist_position
   limit 1;
  if not found then return false; end if;

  -- §4.3: min(window, minutes_to_start − cutoff); under 15 no offer is made.
  v_mins   := floor(extract(epoch from occ.starts_at - now()) / 60)::int;
  v_window := least(coalesce(st.waitlist_offer_window_minutes, 120),
                    v_mins - coalesce(st.waitlist_cutoff_minutes, 60));
  if v_window < 15 then
    return false;   -- a ten-minute window at 6am is not a real opportunity
  end if;

  insert into waitlist_offers (studio_id, booking_id, occurrence_id, expires_at)
  values (occ.studio_id, v_next.id, occ.id, now() + make_interval(mins => v_window));
  return true;   -- the insert trigger sends the offer
end $function$;

-- ---------------------------------------------------------------- book_class
CREATE OR REPLACE FUNCTION public.book_class(p_occurrence_id uuid, p_member_id uuid, p_source booking_source, p_override_reason text DEFAULT NULL::text, p_payment_source payment_source DEFAULT NULL::payment_source, p_membership_id uuid DEFAULT NULL::uuid)
 RETURNS book_class_result
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_result       book_class_result;
  v_occ          class_occurrences%rowtype;
  v_member       members%rowtype;
  v_set          studio_settings%rowtype;
  v_tz           text;

  v_actor        uuid := auth.uid();
  v_caller_role  text;
  v_trusted      boolean;
  v_is_desk      boolean;
  v_is_self      boolean;
  v_override     boolean := false;
  v_bypassed     text[] := '{}';
  v_comp         boolean := false;
  -- 'booked' unless the member is paying for a drop-in themselves, in which
  -- case the seat is held as 'pending_payment' until Stripe says otherwise.
  v_status       booking_status := 'booked';

  v_window_days  int;
  v_max_per_day  int;
  v_day_count    int;
  v_future_count int;
  v_today        date;

  v_cand         record;
  v_covers       boolean;
  v_restricted   boolean := false;   -- a live plan was blocked purely on class type
  v_peak         jsonb;             -- Decision 24: the paying plan's peak allowance, or null
  v_susp         jsonb;             -- Decision 24: where this member stands on the ladder
  v_pay          payment_source;
  v_membership   uuid;
  v_consume      boolean := false;

  v_booking_id   uuid;
  v_ledger_id    uuid;
  v_balance      int;
  v_position     int;
  v_full         boolean;
  v_phys_full    boolean;   -- capacity reached by REAL seats
  v_held         int;       -- §4.2: seats a live waitlist offer is holding for someone else
  v_join         boolean := false;  -- Decision 133: a coach joins, never leads
begin
  -- ===========================================================================
  -- 0. Locate and authorise. Nothing is written before this passes.
  -- ===========================================================================

  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then
    return (null, null, null, null, 'not_found')::book_class_result;
  end if;

  -- Lockout (migration 044). The studio's own subscription to Studiior has
  -- lapsed past its grace period. Reads stay open everywhere so nothing looks
  -- lost; this is one of the four places where DOING something stops.
  if studio_is_locked(v_occ.studio_id) then
    raise exception 'this studio''s Studiior subscription is not active'
      using errcode = 'PT402',
            hint = 'Reactivate it from Billing. Nothing has been deleted.';
  end if;

  select * into v_member from members where id = p_member_id;
  if not found then
    return (null, null, null, null, 'member_not_found')::book_class_result;
  end if;
  if v_member.studio_id <> v_occ.studio_id then
    return (null, null, null, null, 'member_wrong_studio')::book_class_result;
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  -- --- Trust is a property of the ROLE, never of a missing auth.uid() -------
  --
  -- A null auth.uid() proves nothing: an `authenticated` caller whose JWT
  -- carries no `sub` claim has one too, and migration 002 handed that caller
  -- full booking rights over every member in the studio.
  --
  -- current_user is useless here — inside a security definer function it is
  -- always the function owner, not the caller. The caller's effective role is
  -- the `role` GUC, which is what PostgREST sets per request and what SET ROLE
  -- sets in a direct session; it is NOT changed by security definer entry.
  -- 'none' means no SET ROLE happened at all, i.e. a direct login session.
  --
  -- rolbypassrls is the honest test of "already privileged above RLS":
  -- service_role, postgres and supabase_admin have it, and gain nothing from
  -- this function that they could not do by writing the tables directly.
  -- authenticated, anon and authenticator do not have it.
  v_caller_role := coalesce(nullif(current_setting('role', true), 'none'),
                            session_user);
  v_trusted := exists (
    select 1 from pg_roles
     where rolname = v_caller_role
       and (rolsuper or rolbypassrls)
  );

  v_is_desk := coalesce(is_desk_up(v_occ.studio_id), false)
               or coalesce(current_setting('studiior.late_add', true) = '1', false);
  v_is_self := v_actor is not null
               and v_member.user_id is not null
               and v_member.user_id = v_actor;

  if not (v_trusted or v_is_desk or v_is_self) then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;
  -- A member may only book as themselves, and never on a staff source.
  if not (v_trusted or v_is_desk) and p_source <> 'member' then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;

  -- --- §2.4 comp -----------------------------------------------------------
  -- payment_source is otherwise resolved, never chosen (§2.2). 'comp' is the
  -- single exception the business rules allow, and it is staff-only.
  if p_payment_source is not null then
    if p_payment_source <> 'comp' then
      return (null, null, null, null, 'unsupported_payment_source')
             ::book_class_result;
    end if;
    if not (v_trusted or v_is_desk) then
      return (null, null, null, null, 'not_authorised')::book_class_result;
    end if;
    v_comp := true;
  end if;

  -- Business Rules §2.3: overrides are front desk and above only, and always
  -- carry a reason. Rules 1 (past/cancelled), 4 (waiver) and 6 (duplicate)
  -- stay unoverridable below.
  v_override := p_override_reason is not null
                and btrim(p_override_reason) <> ''
                and (v_trusted or v_is_desk);

  -- ===========================================================================
  -- 1. THE LOCK. Data Model §6 — before anything reads booked_count.
  -- ===========================================================================

  select * into v_occ
    from class_occurrences
   where id = p_occurrence_id
     for update;

  -- Then the member row, which serialises this member's own concurrent
  -- bookings so credits_remaining and credit_ledger.balance_after stay
  -- consistent. Lock order is always occurrence -> member; the nightly expiry
  -- job and the Stripe webhook handlers must take the member lock the same way.
  select * into v_member from members where id = p_member_id for update;

  v_today := (now() at time zone v_tz)::date;

  -- ===========================================================================
  -- 2. Eligibility gate — Business Rules §2.1, in order. First failure wins.
  -- ===========================================================================

  -- 2.1.1 Occurrence is scheduled, not cancelled, not in the past. Not overridable.
  if v_occ.status = 'cancelled' then
    return (null, null, null, null, 'class_cancelled')::book_class_result;
  end if;
  if v_occ.status = 'completed' then
    return (null, null, null, null, 'class_completed')::book_class_result;
  end if;
  -- Decision 100 amendment (b): a roster late add (the studiior.late_add
  -- flag, set by staff_book_member after it authorises desk-up or the
  -- class's own instructor) books into a class that has started, until it
  -- ends; after the end it is class_ended. A member (no flag) keeps the
  -- starts_at guard.
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then
      return (null, null, null, null, 'class_ended')::book_class_result;
    end if;
  elsif v_occ.starts_at <= now() then
    return (null, null, null, null, 'class_in_past')::book_class_result;
  end if;

  -- 2.1.1b Decision 25: the class is on a PUBLISHED month. Placed with the
  -- occurrence checks and BEFORE the booking window, deliberately: an
  -- unpublished class is invisible to members under occ_member_read, so a
  -- member can only reach here with an id they cannot see, and the refusal
  -- names the reason the class is invisible rather than a rule about how far
  -- ahead their plan lets them book. That keeps the two gates composed the
  -- same way on this side as on the screen: "not published" is about the
  -- class, "outside the window" is about the member, and outside_booking_window
  -- goes on meaning exactly what it has since migration 002 — a class on the
  -- timetable that this member may not book YET. month_published() is true for
  -- every studio with the switch off, so nothing changes for them.
  -- Overridable with a reason, like the window: the desk pencilling somebody
  -- into a draft is a deliberate act and is recorded as one.
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    if v_override then
      v_bypassed := v_bypassed || 'month_not_published'::text;
    else
      return (null, null, null, null, 'month_not_published')::book_class_result;
    end if;
  end if;

  -- 2.1.1c Decision 48: a studio may keep an unstaffed class off the member side
  -- until an instructor is on it. The staffing arm of occurrence_member_visible
  -- (the published/scheduled arms are the checks just above): with the switch on
  -- and the class not assigned, it is closed to NEW bookings. A member who
  -- ALREADY holds a non-cancelled booking is unaffected — they keep their seat
  -- and the class stays visible to them (occ_member_own_read). Hard refusal: a
  -- class nobody is teaching is not something even the desk books into.
  if studio_hides_unstaffed(v_occ.studio_id)
     and v_occ.staffing <> 'assigned'
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'not_staffed_yet')::book_class_result;
  end if;

  -- 2.1.1d Decision 91: a class HIDDEN from members (set_occurrence_visibility) is
  -- closed to NEW bookings — including by link and from the desk — unless the
  -- member ALREADY holds a non-cancelled booking on it, so cancel-and-rebook and
  -- waitlist promotion still work for them. Mirrors not_staffed_yet above.
  if v_occ.hidden_from_members
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'class_hidden')::book_class_result;
  end if;

  -- Plan-level overrides for rules 2 and 7 come from the member's highest
  -- priority usable plan (§2.1.2 "plan-level override wins over studio
  -- default"). Read before the gate; the paying source is resolved in §3.
  -- The WINDOW is resolved through member_booking_window_days() — the single
  -- definition of §2.1.2 the member app reads too, so the "Opens for booking"
  -- screen and this rule can never disagree (Decision 36). The daily cap keeps
  -- its own read of the SAME row (identical selection) so behaviour is unchanged.
  v_window_days := member_booking_window_days(p_member_id);
  select mp.max_bookings_per_day
    into v_max_per_day
    from memberships ms
    join membership_plans mp on mp.id = ms.plan_id
   where ms.member_id  = p_member_id
     and ms.studio_id  = v_occ.studio_id
     and ms.status in ('active','trialing')
     and (ms.expires_on is null or ms.expires_on >= v_today)
     and (mp.booking_window_days is not null or mp.max_bookings_per_day is not null)
   order by case mp.type when 'recurring' then 1 when 'trial' then 2 else 3 end,
            ms.expires_on asc nulls last
   limit 1;

  v_max_per_day := coalesce(v_max_per_day, v_set.max_bookings_per_day);

  -- 2.1.2 Booking window.
  if not v_override then
    if v_occ.starts_at > now() + make_interval(days => v_window_days) then
      return (null, null, null, null, 'outside_booking_window')::book_class_result;
    end if;
  elsif v_occ.starts_at > now() + make_interval(days => v_window_days) then
    v_bypassed := v_bypassed || 'booking_window'::text;
  end if;

  -- 2.1.3 Booking cutoff. Default 0 — booking allowed right up to start.
  -- Decision 100 (c): a staff add (studiior.staff_add, set by staff_book_member
  -- for a roster or profile booking before the class starts) is not bound by
  -- the booking cut-off either.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif not v_override then
    if v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
      return (null, null, null, null, 'past_booking_cutoff')::book_class_result;
    end if;
  elsif v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
    v_bypassed := v_bypassed || 'booking_cutoff'::text;
  end if;

  -- 2.1.3b Decision 30 belt: a self-serve LEAD owed a free first class must
  -- spend it on the free path (book_first_free), not a paid drop-in. Gated on
  -- status = 'lead' — Decision 15's self-signup with no plan; an active member
  -- (including one bringing a guest through book_guest, which books their own
  -- seat here) is never a lead and books normally. Fires only when they book
  -- themselves (not desk/override) and are still eligible, and before the waiver
  -- gate, so a fresh unsigned lead is routed to the free path (which gates the
  -- waiver at check-in) rather than told to sign. The switch off makes
  -- free_first_eligibility return ok=false, so nothing here fires.
  if v_is_self and not (v_is_desk or v_trusted or v_override)
     and v_member.status = 'lead'
     and (free_first_eligibility(v_occ.studio_id, v_member.id) ->> 'ok')::boolean then
    return (null, null, null, null, 'use_free_first')::book_class_result;
  end if;

  -- 2.1.3c Decision 73: while this member's free first class is still
  -- PROVISIONAL (Decision 30 grouped — booked but awaiting its cutoff), they may
  -- not make any other app booking OR join a waitlist. A pending free class is
  -- undecided, and stacking bookings on top of it is what this prevents. Self
  -- only (a desk or service booking is never affected); never the free-first
  -- booking itself (that goes through book_first_free, not here); and a
  -- studio-offered waitlist PROMOTION is exempt (respond_to_offer sets
  -- studiior.waitlist_promoting). Tied to a host-null guest_passes row, so it is
  -- precisely a free-first seat and inert for every member not holding one.
  if v_is_self and not (v_is_desk or v_trusted)
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and exists (
       select 1 from bookings b
         join guest_passes gp on gp.guest_booking_id = b.id and gp.host_member_id is null
        where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
          and b.payment_source = 'comp' and b.provisional and b.status = 'booked')
  then
    return (null, null, null, null, 'free_first_pending')::book_class_result;
  end if;

  -- 2.1.4 Waiver. Not overridable. Decision 34: a signature is tied to a waiver
  -- version, and a NEW version marked requires_resign turns an older signature
  -- stale — a member who signed only an earlier required version is treated as
  -- unsigned. A studio with no version yet is unaffected (the current-version
  -- subquery finds nothing), so existing bare-timestamp signatures stand.
  if v_set.require_waiver then
    if v_member.waiver_signed_at is null then
      -- Part B: require_waiver is on but the studio has published NO version, so
      -- there is nothing to sign in the app. A distinct reason, so the member is
      -- pointed at the studio rather than told to "please sign" a screen with
      -- nothing on it. The desk paper path can still sign them.
      if not exists (select 1 from waiver_versions where studio_id = v_occ.studio_id) then
        return (null, null, null, null, 'waiver_unavailable')::book_class_result;
      end if;
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
    if exists (
      select 1 from waiver_versions wv
       where wv.studio_id = v_occ.studio_id
         and wv.requires_resign
         and wv.created_at = (select max(created_at) from waiver_versions
                               where studio_id = v_occ.studio_id)
         and not exists (select 1 from waiver_signatures ws
                          where ws.member_id = v_member.id and ws.version_id = wv.id))
    then
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
  end if;

  -- 2.1.5 Member status — Decision 15. A `lead` passes here, and is held to
  -- drop-in by the guard after §2.2 resolution below.
  if not book_class_status_ok(v_member.status) then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- 2.1.6 No existing live booking for this occurrence. Not overridable.
  -- Mirrors the bookings_one_live_per_member partial unique index.
  if exists (
    select 1 from bookings
     where occurrence_id = p_occurrence_id
       and member_id     = p_member_id
       and status in ('booked','waitlisted','attended','no_show','pending_payment')
  ) then
    -- 'pending_payment' is in this list, and deliberately NOT in the daily or
    -- forward limit counts below: a member may not start two checkouts for the
    -- same class, but three abandoned checkouts must not exhaust the limits on
    -- classes they never paid for.
    return (null, null, null, null, 'already_booked')::book_class_result;
  end if;

  -- 2.1.7 Daily limit, counted in studio-local days.
  if v_max_per_day is not null then
    select count(*) into v_day_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted','attended','no_show')
       and (o.starts_at at time zone v_tz)::date
         = (v_occ.starts_at at time zone v_tz)::date;

    if v_day_count >= v_max_per_day then
      if v_override then
        v_bypassed := v_bypassed || 'daily_limit'::text;
      else
        return (null, null, null, null, 'daily_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- 2.1.8 Forward limit on live future bookings.
  if v_set.max_future_bookings is not null then
    select count(*) into v_future_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted')
       and o.starts_at > now();

    if v_future_count >= v_set.max_future_bookings then
      if v_override then
        v_bypassed := v_bypassed || 'future_limit'::text;
      else
        return (null, null, null, null, 'future_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3. Payment source resolution — Business Rules §2.2, Decision 1.
  --    unlimited membership -> limited membership allowance -> pack credits
  --    soonest expiry first -> drop-in. The member never chooses.
  --    Consumed at booking time, not at attendance (§2.2, §6).
  -- ===========================================================================

  if v_comp then
    -- §2.4: nothing consumed, nothing charged. The booking is an ordinary
    -- 'booked' row, so check-in, challenges and milestones count it exactly
    -- like any other attendance. Rule 2.1.9 is vacuous — no membership is
    -- paying, so no membership's class-type restriction applies.
    v_pay     := 'comp';
    v_consume := false;
  else
    for v_cand in
      select ms.id,
             ms.credits_remaining,
             mp.restrictions,
             case
               -- credits_per_period null on a recurring plan == unlimited
               -- (Data Model §7).
               when mp.type = 'recurring'
                    and mp.credits_per_period is null
                    and ms.credits_remaining is null              then 1
               when mp.type = 'recurring'
                    and coalesce(ms.credits_remaining, 0) > 0     then 2
               when mp.type in ('class_pack','drop_in','trial')
                    and coalesce(ms.credits_remaining, 0) > 0     then 3
               else 99
             end as priority
        from memberships ms
        join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = p_member_id
         -- Decision 100: when staff pin a specific plan, consider only it.
         and (p_membership_id is null or ms.id = p_membership_id)
         and ms.studio_id = v_occ.studio_id
         -- Decision 116: a private pack is spent only at the private booking
         -- step, never on a group class (a holder of only a private pack books
         -- a group class as a drop-in, exactly as before).
         and not coalesce(mp.private_pack, false)
         -- §7.3 / Decision 4: past_due blocks NEW bookings only once the
         -- studio's grace period has run out.
         and (
               ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_set.payment_grace_days))
         )
         -- §7.4: a frozen membership cannot book.
         and not (ms.freeze_start is not null and ms.freeze_end is not null
                  and v_today between ms.freeze_start and ms.freeze_end)
         -- §6: a credit cannot be spent past its expiry.
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority,
                ms.expires_on asc nulls last,   -- soonest expiry first
                ms.created_at asc
    loop
      exit when v_cand.priority = 99;

      -- §2.1.9 plan restrictions: an empty or absent class_type_ids covers
      -- everything.
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids',
                                    v_occ.class_type_id::text));

      if not v_covers then
        v_restricted := true;   -- remembered for the §2.1.9 failure below
        continue;
      end if;

      v_pay        := case when v_cand.priority in (1, 2)
                           then 'membership'::payment_source
                           else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2, 3);
      exit;
    end loop;

    if v_pay is null then
      -- Decision 100: staff pinned a plan that did not resolve or does not cover
      -- this class. Refuse with plan_not_covering rather than falling to drop-in.
      if p_membership_id is not null then
        return (null, null, null, null, 'plan_not_covering')::book_class_result;
      end if;
      -- §2.1.9: the member holds a live plan and it does not cover this class
      -- type. That is a specific refusal, not a silent fall-through to drop-in.
      if v_restricted then
        if v_override then
          v_bypassed := v_bypassed || 'plan_restriction'::text;
        else
          return (null, null, null, null, 'class_type_not_in_plan')::book_class_result;
        end if;
      end if;
      -- §2.2 priority 4: nothing covers it, so the class is a drop-in. The
      -- charge itself is a payments row raised by the caller against the
      -- returned booking; no credit is consumed here.
      -- Decision 49: the plan they would book on is frozen. Rather than
      -- silently charge a drop-in, refuse with its own reason (the member app
      -- says "paused until {date}"). A usable non-frozen pack was already
      -- resolved above, so this only fires when a frozen membership is the
      -- only plan they have.
      if exists (
        select 1 from memberships ms2
         where ms2.member_id = p_member_id and ms2.studio_id = v_occ.studio_id
           and ms2.freeze_start is not null and ms2.freeze_end is not null
           and v_today between ms2.freeze_start and ms2.freeze_end
      ) then
        return (null, null, null, null, 'membership_frozen')::book_class_result;
      end if;
      v_pay := 'drop_in';

      -- Decision 73 (c): pay at the desk is EARNED. This booking resolved to an
      -- unpaid desk drop-in; refuse it (desk_pay_blocked) when the member has
      -- lost the privilege. 'earned' mode: once they have a no-show or late
      -- cancel on a desk booking (members.desk_pay_blocked_at set). 'first_visit
      -- _only' mode: once they have ever held a desk booking that was not
      -- cancelled in time. The app then shows "pay online to book". Self only; a
      -- desk/staff booking and a studio-offered waitlist promotion are never
      -- blocked, and the instructor desk RPCs do not reach book_class at all.
      if v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           (coalesce(v_set.desk_pay_mode, 'earned') = 'earned'
              and exists (select 1 from members dm
                           where dm.id = p_member_id and dm.desk_pay_blocked_at is not null))
           or
           (coalesce(v_set.desk_pay_mode, 'earned') = 'first_visit_only'
              and exists (select 1 from bookings db
                           where db.member_id = p_member_id and db.studio_id = v_occ.studio_id
                             and db.payment_source = 'drop_in' and db.status <> 'cancelled'))
         )
      then
        return (null, null, null, null, 'desk_pay_blocked')::book_class_result;
      end if;

      -- Decision 73: a studio may cap how many UNPAID app bookings a member
      -- holds (max_unpaid_bookings; null = no limit = today's behaviour). This
      -- booking has resolved to an unpaid drop-in; if the member already holds
      -- that many unpaid drop-ins, refuse with pay_first — the app then offers
      -- Pay now / Pay at the desk. Self only: a desk booking (money at the
      -- counter) and a studio-offered waitlist promotion are never capped. A
      -- booking counts while it is a live drop-in with no settling payment row;
      -- a desk or Pay-now payment clears it (73b flips payment_source off
      -- drop_in), so a paid booking no longer counts.
      if v_set.max_unpaid_bookings is not null
         and v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           select count(*) from bookings b
            where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
              and b.payment_source = 'drop_in'
              and b.status in ('booked', 'pending_payment')
              and not exists (select 1 from payments p
                               where p.booking_id = b.id
                                 and p.status in ('succeeded', 'partially_refunded'))
         ) >= v_set.max_unpaid_bookings
      then
        return (null, null, null, null, 'pay_first')::book_class_result;
      end if;
    end if;
  end if;

  -- The seat is held while the member pays for it.
  --
  -- Only when the MEMBER is booking their own drop-in and the studio has a
  -- connected Stripe account. A staff booking at the desk is money changing
  -- hands in the room, and a studio with no Stripe connected has no checkout to
  -- send anyone to — both of those still book outright, exactly as before, which
  -- is also why every existing fixture in the suite is unaffected.
  if v_pay = 'drop_in' and p_source = 'member'
     and (exists (
       select 1 from studios s
        where s.id = v_occ.studio_id and s.stripe_account_id is not null
     )
     -- Decision 88 (e): the online checkout seat is a payment hold, never a
     -- confirmed unpaid seat. checkout_hold_class sets this flag.
     or coalesce(current_setting('studiior.checkout_hold', true), '') = '1')
  then
    v_status := 'pending_payment';
  end if;

  -- Decision 103 (p): under 'staff_only' a member never leaves a seat confirmed
  -- and unpaid. Self only; staff, the desk, a studio-offered waitlist promotion
  -- and the online checkout hold (checkout_hold_class) are unchanged.
  if v_pay = 'drop_in' and v_status = 'booked'
     and v_is_self and not (v_is_desk or v_trusted)
     and coalesce(v_set.desk_pay_mode, 'earned') = 'staff_only'
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and current_setting('studiior.checkout_hold', true) is distinct from '1'
  then
    return (null, null, null, null, 'pay_online')::book_class_result;
  end if;

  -- Decision 15's second half, after §2.2 has resolved who pays. A lead has
  -- bought nothing, so it should always be drop-in by this point; if it is
  -- not, staff have attached a plan to somebody they never activated, and
  -- spending its credits is not what `lead` is meant to allow.
  if v_member.status = 'lead' and v_pay <> 'drop_in' then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- ===========================================================================
  -- 2.1.9 SUSPENSION — Decision 24.
  --
  -- In the §2.1 gate and not beside the peak rule, because it has nothing to do
  -- with which plan pays: a suspended member is suspended whatever they were
  -- going to book it with, including a drop-in they would have paid cash for.
  --
  -- IT RESTRICTS ADVANCE BOOKING ONLY. Same-day still works, on whatever seats
  -- are left — the penalty is losing the ability to hold a place ahead of
  -- everyone else, not being shut out of the studio. A suspension that stopped
  -- somebody walking in would cost the studio the sale as well as the member the
  -- class, and it would be a harsher thing than any studio described wanting.
  --
  -- The allowance still applies on top: a suspension does not hand out free peak
  -- slots, and a member with nothing left is refused by the rule below whether
  -- or not they are suspended.
  --
  -- Overridable, like the other capacity-shaped rules. A studio that wants to
  -- let somebody in anyway has heard the reason at the counter.
  -- ===========================================================================
  v_susp := member_suspension(p_member_id);
  if v_susp is not null and (v_susp ->> 'suspended')::boolean
     and (v_occ.starts_at at time zone v_tz)::date > v_today
  then
    if v_override then
      v_bypassed := v_bypassed || 'suspended'::text;
    else
      return (null, null, null, null, 'suspended')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 3b. THE PEAK ALLOWANCE — Decision 24.
  --
  -- AFTER §2.2, and that placement is the whole correctness argument: the plan
  -- that PAYS is the plan held to its allowance. Resolving it up in the §2.1
  -- gate would mean a second plan-priority query beside the one rules 2 and 7
  -- use, and the two would pick the same plan right up until they did not —
  -- a member holding both an unlimited plan and a pack would have the pack's
  -- booking measured against the unlimited plan's allowance.
  --
  -- Only a membership can consume one. A drop-in and a pack cannot carry an
  -- allowance at all (migration 104's CHECK), so `v_pay = 'membership'` is not
  -- an optimisation, it is the rule.
  --
  -- peak_allowance_state() answers null for a plan with no allowance AND for a
  -- studio with the switch off, so a studio that has never heard of this
  -- feature takes one null check and nothing else.
  --
  -- WAITLISTING NEEDS NO SPECIAL CASE. This refuses before §4, so a member with
  -- nothing left cannot join the queue for a peak class either — which is the
  -- honest answer, rather than letting them wait for an offer they could not
  -- accept. And nothing is CONSUMED here: the ledger row is written by the
  -- trigger when a seat actually becomes real, so a waitlisted row costs
  -- nothing and a promotion costs one. `respond_to_offer()` cancels the
  -- waitlist row and calls this function again, so a promotion is measured
  -- against the allowance as it stands at that moment, not at join time.
  -- ===========================================================================
  if v_pay = 'membership' and v_membership is not null
     and occurrence_is_peak(p_occurrence_id)
  then
    v_peak := peak_allowance_state(v_membership,
                                   (v_occ.starts_at at time zone v_tz)::date);
    if v_peak is not null and (v_peak ->> 'remaining')::int <= 0 then
      if v_override then
        v_bypassed := v_bypassed || 'peak_allowance'::text;
      else
        return (null, null, null, null, 'peak_allowance_exhausted')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3c. COACHES JOIN, NEVER LEAD — Decision 133.
  --
  -- A member's own booking by an active coach of this studio, or paid with a
  -- staff-only free plan (the Complimentary Team plan), is a join booking. It
  -- needs one paid non-join booking already in the class, never the coach's own
  -- class, and never the last seat while a paying member waits. Staff and the
  -- desk book as front_desk and are unchanged.
  -- ===========================================================================
  if p_source = 'member' then
    v_join := coalesce(booking_is_join_run(p_member_id, v_occ.studio_id, v_pay, v_membership), false);
  end if;
  if v_join then
    if coalesce(join_coach_teaches_run(p_member_id, p_occurrence_id), false) then
      return (null, null, null, null, 'coach_own_class')::book_class_result;
    end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return (null, null, null, null, 'coach_join_first')::book_class_result;
    end if;
    if exists (select 1 from bookings w
                where w.occurrence_id = p_occurrence_id and w.status = 'waitlisted'
                  and not coalesce(w.is_join, false)) then
      return (null, null, null, null, 'join_last_seat')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 4. Capacity — §2.1.10, §4.1, §5. booked_count was read under the lock.
  -- ===========================================================================

  -- §4.2: a pending waitlist offer HOLDS its seat — the offered member was
  -- formally offered it, and general booking must not take it from under them.
  -- Derived from live offers at gate time rather than cached: booked_count goes
  -- on counting real seats only, so the nightly reconcile stays a no-op, and the
  -- hold ends the instant the offer does (expired-but-unswept offers hold
  -- nothing — occurrence_seats_held gates on expires_at > now()). The offered
  -- member's own offer is excluded, or accepting through respond_to_offer would
  -- be refused for the very seat they were offered.
  v_held      := occurrence_seats_held(p_occurrence_id, p_member_id);
  v_phys_full := v_occ.booked_count >= v_occ.capacity;
  v_full      := (v_occ.booked_count + v_held) >= v_occ.capacity;

  if v_full and not v_override then
    if not v_set.waitlist_enabled then
      return (null, null, null, null, 'class_full')::book_class_result;
    end if;

    -- §4.4: no promotions inside waitlist_cutoff_minutes, so joining there is
    -- an offer that can never be made.
    if v_occ.starts_at < now() + make_interval(mins => v_set.waitlist_cutoff_minutes) then
      return (null, null, null, null, 'waitlist_closed')::book_class_result;
    end if;

    -- §4.1: strictly FIFO, no priority tiers in V1, and NO credit consumed on
    -- joining. The paying source is re-resolved when the offer is accepted
    -- (§4.2.4), so it is deliberately left null on the row — including for a
    -- comp, whose comp intent must be supplied again at promotion.
    select coalesce(max(waitlist_position), 0) + 1
      into v_position
      from bookings
     where occurrence_id = p_occurrence_id
       and status = 'waitlisted';

    insert into bookings (
      studio_id, occurrence_id, member_id, status, source,
      payment_source, membership_id, waitlist_position, is_join
    ) values (
      v_occ.studio_id, p_occurrence_id, p_member_id, 'waitlisted', p_source,
      null, null, v_position, v_join
    ) returning id into v_booking_id;

    update class_occurrences
       set waitlist_count = waitlist_count + 1
     where id = p_occurrence_id;

    return (v_booking_id, 'waitlisted'::booking_status, null, v_position, null)
           ::book_class_result;
  end if;

  if v_full then
    -- §2.3 / §5 / §14: a staff override reaches here. Two shapes, told apart for
    -- the audit: physically full is a walk-in booked OVER capacity; held-only is
    -- the desk deliberately taking a seat reserved for a waitlisted member (the
    -- offer stands and will fail on acceptance — a deliberate act, §14). The hold
    -- is never applied to an override, so front desk can always seat someone.
    if v_phys_full then
      v_bypassed := v_bypassed || 'capacity'::text;
    else
      v_bypassed := v_bypassed || 'held_seat'::text;
    end if;
  end if;

  -- ===========================================================================
  -- 5. Write. Booking, ledger and booked_count, one transaction.
  -- ===========================================================================

  insert into bookings (
    studio_id, occurrence_id, member_id, status, source,
    payment_source, membership_id, override_reason, overridden_rules, is_join
  ) values (
    v_occ.studio_id, p_occurrence_id, p_member_id, v_status, p_source,
    v_pay, case when v_pay in ('membership','class_pack') then v_membership end,
    -- §2.3: a reason that bypassed nothing was not an override, so it is not
    -- recorded as one.
    case when array_length(v_bypassed, 1) is not null then p_override_reason end,
    case when array_length(v_bypassed, 1) is not null then v_bypassed end,
    v_join
  ) returning id into v_booking_id;

  if v_consume then
    -- §6: the balance is derived from the ledger, never edited in place, and
    -- every row carries balance_after so any point in history is
    -- reconstructable without replaying. balance_after is the member's total
    -- credit balance across every source; the member row lock above makes the
    -- read-then-write safe.
    select coalesce(sum(delta), 0) into v_balance
      from credit_ledger
     where studio_id = v_occ.studio_id
       and member_id = p_member_id;

    insert into credit_ledger (
      studio_id, member_id, membership_id, delta, reason,
      booking_id, balance_after, expires_at, actor_user_id
    )
    select v_occ.studio_id, p_member_id, v_membership, -1, 'booking',
           v_booking_id, v_balance - 1,
           case when ms.expires_on is not null
                then (ms.expires_on + 1)::timestamp at time zone v_tz end,
           v_actor
      from memberships ms
     where ms.id = v_membership
    returning id into v_ledger_id;

    -- credits_remaining is a cache. Written in the same transaction as the
    -- ledger row, never independently of it.
    update memberships
       set credits_remaining = credits_remaining - 1
     where id = v_membership;

    update bookings set credit_entry_id = v_ledger_id where id = v_booking_id;
  end if;

  update class_occurrences
     set booked_count = booked_count + 1
   where id = p_occurrence_id;

  -- §2.3 / §13: every override that actually bypassed a rule is audited with
  -- actor and reason. The booking row carries the same reason (above) so it is
  -- visible without a join to audit_logs.
  if v_override and array_length(v_bypassed, 1) is not null then
    insert into audit_logs (
      studio_id, actor_user_id, action, entity_table, entity_id, after
    ) values (
      v_occ.studio_id, v_actor, 'booking.override', 'bookings', v_booking_id,
      jsonb_build_object(
        'reason',        p_override_reason,
        'rules_bypassed', to_jsonb(v_bypassed),
        'occurrence_id', p_occurrence_id,
        'member_id',     p_member_id,
        'over_capacity', v_occ.booked_count + 1 > v_occ.capacity
      )
    );
  end if;

  -- Decision 30 amendment: a seat that counts toward the headcount may have just
  -- completed a free class's confirm-at total, confirming its provisional free
  -- seats at once. A no-op when the class has none or is still short.
  if v_status in ('booked', 'pending_payment') then
    perform confirm_provisional_seats_run(p_occurrence_id);
  end if;

  -- The caller needs to know it is holding rather than booked, because that is
  -- what decides whether the member is sent to Checkout next.
  return (v_booking_id, v_status, v_pay, null, null)
         ::book_class_result;
end $function$;

-- ---------------------------------------------------------------- move_booking
CREATE OR REPLACE FUNCTION public.move_booking(p_booking_id uuid, p_target_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_b bookings%rowtype; v_src class_occurrences%rowtype; v_tgt class_occurrences%rowtype; v_owns boolean;
begin
  select * into v_b from bookings where id = p_booking_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_booking'); end if;

  v_owns := exists (select 1 from members m where m.id = v_b.member_id and m.user_id = auth.uid());
  if not (coalesce(v_owns, false) or is_service_context()) then
    raise exception 'that is not your booking' using errcode = 'PT403';
  end if;
  if v_b.status not in ('booked','pending_payment') then
    return jsonb_build_object('ok', false, 'reason', 'booking_not_live'); end if;

  select * into v_src from class_occurrences where id = v_b.occurrence_id;
  -- the source must be a flex class that has NOT reached its minimum yet
  if not (coalesce(v_src.flex, false)
          and v_src.status = 'scheduled'
          and v_src.flex_reached_minimum_at is null
          and v_src.committed_at is null) then
    return jsonb_build_object('ok', false, 'reason', 'source_confirmed'); end if;

  select * into v_tgt from class_occurrences where id = p_target_occurrence_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_class'); end if;
  if coalesce(v_tgt.hidden_from_members, false) then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden'); end if;
  -- Decision 133: a coach's join booking moves only into a class a paying
  -- member has booked, and never into a class the coach teaches.
  if coalesce(v_b.is_join, false) then
    if coalesce(join_coach_teaches_run(v_b.member_id, p_target_occurrence_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'coach_own_class'); end if;
    if coalesce(occurrence_member_paid_run(p_target_occurrence_id), 0) < 1 then
      return jsonb_build_object('ok', false, 'reason', 'coach_join_first'); end if;
  end if;

  return rebook_run(p_booking_id, p_target_occurrence_id);
end $function$;

-- ---------------------------------------------------------------- book_first_free
CREATE OR REPLACE FUNCTION public.book_first_free(p_occurrence_id uuid, p_member_id uuid DEFAULT NULL::uuid, p_fee_choice text DEFAULT NULL::text, p_fee_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_join   boolean := false;  -- Decision 133
  v_occ    class_occurrences%rowtype;
  v_member members%rowtype;
  v_set    studio_settings%rowtype;
  v_ser    class_series%rowtype;
  v_cfg_tier guarantee_tier;
  v_tz     text;
  v_elig   jsonb;
  v_free   int;
  v_head   int;
  v_cut    timestamptz;
  v_prov   boolean;
  v_booking uuid;
  v_pass    uuid;
  v_fee_req boolean := false;
  v_covers  boolean := false;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  -- Decision 100: staff may book a member's free first class (desk-up). Self when
  -- p_member_id is null, which is how the member's own call resolves.
  if p_member_id is not null then
    if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
            or coalesce(current_setting('studiior.late_add', true) = '1', false)
            -- Decision 90 (a): book_friend books the friend's free first class.
            or coalesce(current_setting('studiior.friend_booking', true) = '1', false)) then
      return jsonb_build_object('ok', false, 'reason', 'not_authorised');
    end if;
    select * into v_member from members
     where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  else
    select * into v_member from members
     where studio_id = v_occ.studio_id and user_id = auth.uid();
  end if;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 100 amendment (b): a late add by the class's own instructor is not
  -- desk-up, so use the unguarded eligibility twin under the flag (the picker
  -- already offered free first after its own check).
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.friend_booking', true) = '1', false) then
    v_elig := free_first_eligibility_run(v_occ.studio_id, v_member.id, null);
  else
    v_elig := free_first_eligibility(v_occ.studio_id, v_member.id);
  end if;
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_ended'); end if;
  elsif v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published');
  end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned' then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet');
  end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden');
  end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window');
  end if;
  -- Decision 100 (c): a staff add is not bound by the booking cut-off.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    return jsonb_build_object('ok', false, 'reason', 'past_booking_cutoff');
  end if;

  -- Decision 30 amendment (b): a per-class override. 'closed' = never, whatever
  -- the rules say; 'open' skips core_only and the series switch below (seat cap
  -- and peak still apply).
  if v_occ.free_first_override = 'closed' then
    return jsonb_build_object('ok', false, 'reason', 'free_first_closed_here');
  end if;

  if not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'peak_not_allowed');
  end if;

  if v_occ.series_id is not null then
    select * into v_ser from class_series where id = v_occ.series_id;
  end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier,
                         case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier,
                         case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  if coalesce(v_set.free_first_core_only, false) and v_cfg_tier <> 'core'
     and v_occ.free_first_override is distinct from 'open'
     and coalesce(current_setting('studiior.free_on_flex', true), '') is distinct from '1' then
    return jsonb_build_object('ok', false, 'reason', 'flex_not_allowed');
  end if;
  if v_occ.series_id is not null
     and not coalesce(v_ser.free_first_allowed, true)
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'not_trial_class');
  end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked'
             and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp
                          where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full');
  end if;

  -- Decision 133: a coach's own free first class joins, never leads.
  if p_member_id is null and coalesce(booking_is_join_run(v_member.id, v_occ.studio_id, 'comp'::payment_source, null), false) then
    if coalesce(join_coach_teaches_run(v_member.id, p_occurrence_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'coach_own_class'); end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return jsonb_build_object('ok', false, 'reason', 'coach_join_first'); end if;
    v_join := true;
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  v_head := occurrence_seats_taken(p_occurrence_id) + 1;
  select cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id);
  v_prov := v_set.free_first_confirm_at is not null
            and v_cut is not null
            and v_head < v_set.free_first_confirm_at;

  -- Decision 103 (k): a studio call (p_member_id set) must choose due or waive
  -- while the studio's fee is above zero, the class is on or after the
  -- applies-from date and the member is not waived. A member's own call is
  -- unchanged (the app's reserve path takes the fee).
  if p_member_id is not null then
    -- A late add (Decision 100 b) asks whenever a fee is set, whatever the
    -- applies-from date, as it always has.
    v_fee_req := coalesce(v_set.free_first_reservation_fee_cents, 0) > 0
                 and v_member.reservation_fee_waived_at is null
                 and (coalesce(current_setting('studiior.late_add', true) = '1', false)
                      or (v_set.free_first_reservation_from is not null
                          and (v_occ.starts_at at time zone v_tz)::date >= v_set.free_first_reservation_from));
    -- Decision 103 (l): credit that covers the fee is used; no choice is asked.
    v_covers := v_fee_req and reservation_credit_available(v_occ.studio_id, v_member.id)
                              >= coalesce(v_set.free_first_reservation_fee_cents, 0);
    if v_fee_req and not v_covers and coalesce(p_fee_choice, '') not in ('due', 'waive', 'studio') then
      return jsonb_build_object('ok', false, 'reason', 'fee_choice_required');
    end if;
  end if;

  -- Mark this seat a free first class for the AFTER-INSERT notification trigger,
  -- which fires before the guest_passes row below is written.
  perform set_config('studiior.free_first', '1', true);

  insert into bookings (studio_id, occurrence_id, member_id, status, source,
                        payment_source, provisional, confirmed_at, is_join)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'booked', 'member', 'comp',
          v_prov, case when v_prov then null else now() end, v_join)
  returning id into v_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  -- The shared once-ever ledger row. Decision 78: a no-show member's rebook
  -- REUSES this row (upsert on the once-ever index) rather than inserting a
  -- second — the index and its hard guarantee are untouched; the member's comp
  -- no_show bookings are what count the attempts.
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                            occurrence_id, guest_booking_id, status, waiver_signed_at)
  values (v_occ.studio_id, null, v_member.id, lower(btrim(v_member.email)),
          p_occurrence_id, v_booking,
          case when v_member.waiver_signed_at is not null then 'confirmed' else 'invited' end,
          v_member.waiver_signed_at)
  on conflict (studio_id, normalize_email_key(guest_email)) do update
    set host_member_id   = excluded.host_member_id,
        guest_member_id  = excluded.guest_member_id,
        occurrence_id    = excluded.occurrence_id,
        guest_booking_id = excluded.guest_booking_id,
        status           = excluded.status,
        waiver_signed_at = excluded.waiver_signed_at
  returning id into v_pass;

  perform confirm_provisional_seats_run(p_occurrence_id);

  if v_fee_req then
    perform apply_free_fee_choice(v_booking, case when v_covers then 'credit' else p_fee_choice end, p_fee_note);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', v_booking,
    'guest_pass_id', v_pass, 'provisional', v_prov, 'credit_covered', v_covers);
end $function$;

-- ---------------------------------------------------------------- reserve_free_first
CREATE OR REPLACE FUNCTION public.reserve_free_first(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_join boolean := false;  -- Decision 133
  v_occ class_occurrences%rowtype; v_member members%rowtype; v_set studio_settings%rowtype;
  v_ser class_series%rowtype; v_cfg_tier guarantee_tier; v_elig jsonb; v_free int; v_booking uuid;
  v_credit int;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  select * into v_member from members where studio_id = v_occ.studio_id and user_id = auth.uid();
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 103a: a waived member never needs the fee path; the app routes them
  -- to the ordinary free book, and this is the belt if reached directly.
  if v_member.reservation_fee_waived_at is not null then
    return jsonb_build_object('ok', false, 'reason', 'fee_waived');
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  if coalesce(v_set.free_first_reservation_fee_cents, 0) <= 0 then
    return jsonb_build_object('ok', false, 'reason', 'no_reservation_fee');
  end if;

  v_elig := free_first_eligibility(v_occ.studio_id, v_member.id);
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published'); end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned' then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet'); end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden'); end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window'); end if;
  if v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    return jsonb_build_object('ok', false, 'reason', 'past_booking_cutoff'); end if;
  if v_occ.free_first_override = 'closed' then
    return jsonb_build_object('ok', false, 'reason', 'free_first_closed_here'); end if;
  if not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'peak_not_allowed'); end if;

  if v_occ.series_id is not null then select * into v_ser from class_series where id = v_occ.series_id; end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier,
                         case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier,
                         case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  if coalesce(v_set.free_first_core_only, false) and v_cfg_tier <> 'core'
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'flex_not_allowed'); end if;
  if v_occ.series_id is not null and not coalesce(v_ser.free_first_allowed, true)
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'not_trial_class'); end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked'
             and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp
                          where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full'); end if;

  -- Decision 133: a coach's own free first class joins, never leads.
  if coalesce(booking_is_join_run(v_member.id, v_occ.studio_id, 'comp'::payment_source, null), false) then
    if coalesce(join_coach_teaches_run(v_member.id, p_occurrence_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'coach_own_class'); end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return jsonb_build_object('ok', false, 'reason', 'coach_join_first'); end if;
    v_join := true;
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id) - occurrence_seats_held(p_occurrence_id);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  -- Hold the seat: a comp booking in pending_payment, no guest_passes yet. The
  -- AFTER-INSERT notification trigger sends nothing (status <> 'booked'), and the
  -- existing sweep_unpaid_dropins (status='pending_payment' and hold_until is null)
  -- frees it if the member abandons Xendit.
  -- Decision 103(e): reservation credit of at least the fee covers it directly,
  -- with no Xendit page. Book the free class now and consume the credit; the audit
  -- row drives the "Credit used for a reservation" Journey line and the app's
  -- confirmation. This is how a kept credit (on-time cancel, lost seat, refund) is
  -- spent on the next free class.
  v_credit := reservation_credit_available(v_occ.studio_id, v_member.id);
  if v_credit >= v_set.free_first_reservation_fee_cents then
    insert into bookings (studio_id, occurrence_id, member_id, status, source,
                          payment_source, provisional, confirmed_at, booked_at,
                          reservation_credit_covered, is_join)
    values (v_occ.studio_id, p_occurrence_id, v_member.id, 'pending_payment', 'member', 'comp',
            false, null, now(), true, v_join)
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (v_occ.studio_id, auth.uid(), 'reservation.credit_used', 'bookings', v_booking,
            jsonb_build_object('fee_cents', v_set.free_first_reservation_fee_cents));
    perform consume_reservation_credit(v_occ.studio_id, v_member.id,
                                       v_set.free_first_reservation_fee_cents);
    perform book_first_free_run(v_booking);
    return jsonb_build_object('ok', true, 'booking_id', v_booking, 'credit_covered', true,
      'fee_cents', v_set.free_first_reservation_fee_cents);
  end if;

  insert into bookings (studio_id, occurrence_id, member_id, status, source,
                        payment_source, provisional, confirmed_at, booked_at, is_join)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'pending_payment', 'member', 'comp',
          false, null, now(), v_join)
  returning id into v_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  return jsonb_build_object('ok', true, 'booking_id', v_booking,
    'fee_cents', v_set.free_first_reservation_fee_cents);
end $function$;

-- ---------------------------------------------------------------- xendit_begin_purchase
CREATE OR REPLACE FUNCTION public.xendit_begin_purchase(p_studio_id uuid, p_plan_id uuid, p_code text DEFAULT NULL::text)
 RETURNS TABLE(purchase_id uuid, amount_cents integer, currency character, credit_applied_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid; mp membership_plans%rowtype; v_id uuid; v_renew uuid;
        v_avail int; v_applied int; v_due int;
        v_pr jsonb; v_price int; v_list int; v_promo uuid; v_disc int;
        v_email text; v_use uuid;
begin
  select id, email into v_member, v_email from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  if not exists (select 1 from studio_payment_providers where studio_id = p_studio_id and provider = 'xendit') then
    raise exception 'this studio is not set up to take online payments' using errcode = 'PT409';
  end if;

  select * into mp from membership_plans
   where id = p_plan_id and studio_id = p_studio_id and visibility = 'public' and status = 'active';
  if mp.id is null then
    raise exception 'that plan is not on sale' using errcode = 'PT404';
  end if;
  -- Decision 132: the plan's sale window, checked when the purchase begins
  -- (never again at payment, so a hold begun inside it completes).
  if plan_sale_refusal_run(mp.id) is not null then
    raise exception '%', plan_sale_refusal_run(mp.id) using errcode = 'PT461';
  end if;
  if mp.type not in ('class_pack', 'drop_in', 'trial', 'recurring', 'group') then
    raise exception 'that plan is not a one-time purchase' using errcode = 'PT422';
  end if;

  if p_plan_id = (select intro_offer_plan_id from studio_settings where studio_id = p_studio_id)
     and coalesce((select intro_offer_exclusive from studio_settings where studio_id = p_studio_id), false)
     and not coalesce((intro_window(v_member) ->> 'active')::boolean, false) then
    raise exception 'That plan is only available during your intro offer.' using errcode = 'PT409';
  end if;

  if mp.type = 'trial' and exists (
    select 1 from memberships ms
      join membership_plans mp2 on mp2.id = ms.plan_id
     where ms.member_id = v_member and ms.studio_id = p_studio_id and mp2.type = 'trial'
  ) then
    raise exception 'The intro offer is for first-timers and you have had yours. Choose a pack or membership instead.'
      using errcode = 'PT409';
  end if;

  if mp.type = 'recurring' then
    select ms.id into v_renew
      from memberships ms
     where ms.studio_id = p_studio_id and ms.member_id = v_member
       and ms.plan_id = p_plan_id and ms.status in ('active', 'past_due')
     order by ms.current_period_end desc nulls last
     limit 1;
  end if;

  if v_renew is null
     and mp.max_active_members is not null
     and coalesce((select ss.seat_caps_enabled from studio_settings ss
                    where ss.studio_id = p_studio_id), false)
     and plan_seats_taken(mp.id) >= mp.max_active_members
  then
    raise exception '% is full.', mp.name using errcode = 'PT409';
  end if;

  -- Decision 117: the price is fixed now, from the promotion in force.
  -- Decision 120: a code, when given, is checked here; the lower of the sale
  -- price and the code price wins, and only that one is recorded.
  if nullif(btrim(coalesce(p_code, '')), '') is not null then
    v_pr := discount_code_price_run(p_plan_id, p_code, v_member, v_email, now());
    if not coalesce((v_pr ->> 'code_ok')::boolean, false) then
      raise exception '%', v_pr ->> 'code_message' using errcode = 'PT460';
    end if;
  else
    v_pr := plan_price_now_run(p_plan_id, now());
  end if;
  v_price := (v_pr ->> 'price_cents')::int;
  v_promo := nullif(v_pr ->> 'promotion_id', '')::uuid;
  v_list  := case when v_promo is not null then (v_pr ->> 'list_cents')::int end;
  v_disc  := case when v_promo is not null then (v_pr ->> 'discount_cents')::int end;
  if coalesce((v_pr ->> 'code_applied')::boolean, false) then
    v_list := (v_pr ->> 'list_cents')::int;
    v_disc := (v_pr ->> 'discount_cents')::int;
    v_use := discount_code_hold_run(p_studio_id, (v_pr ->> 'code_id')::uuid, (v_pr ->> 'batch_id')::uuid,
               v_member, v_email, p_plan_id, null, v_list, v_disc);
  end if;

  v_avail := reservation_credit_available(p_studio_id, v_member);

  -- Decision 103(f): credit covers the whole total. No Xendit, no floor; complete
  -- now and return due 0 so the app lands straight on the success screen.
  if v_avail >= v_price then
    insert into xendit_purchases (studio_id, member_id, plan_id, amount_cents, currency,
                                  renews_membership_id, credit_applied_cents,
                                  list_price_cents, promotion_id, discount_cents, discount_code_use_id)
    values (p_studio_id, v_member, p_plan_id, v_price, mp.currency, v_renew, v_price,
            v_list, v_promo, v_disc, v_use)
    returning id into v_id;
    update discount_code_uses set purchase_id = v_id where id = v_use;
    perform xendit_activate_success_internal(v_id, null, 'credit');
    return query select v_id, 0, mp.currency, v_price;
    return;
  end if;

  -- Partial (or no) credit: cap so the online payment is >= the processor minimum.
  v_applied := least(greatest(v_avail, 0), greatest(v_price - 2000, 0));
  v_due := v_price - v_applied;

  insert into xendit_purchases (studio_id, member_id, plan_id, amount_cents, currency,
                                renews_membership_id, credit_applied_cents,
                                list_price_cents, promotion_id, discount_cents, discount_code_use_id)
  values (p_studio_id, v_member, p_plan_id, v_due, mp.currency, v_renew, v_applied,
          v_list, v_promo, v_disc, v_use)
  returning id into v_id;
  update discount_code_uses set purchase_id = v_id where id = v_use;

  return query select v_id, v_due, mp.currency, v_applied;
end $function$;

-- ---------------------------------------------------------------- plan_buy_begin
CREATE OR REPLACE FUNCTION public.plan_buy_begin(p_studio_id uuid, p_plan_id uuid, p_buyer_name text DEFAULT NULL::text, p_buyer_email text DEFAULT NULL::text, p_buyer_phone text DEFAULT NULL::text, p_code text DEFAULT NULL::text, p_preview boolean DEFAULT false)
 RETURNS TABLE(purchase_id uuid, amount_cents integer, currency character, secret_key_ciphertext text, test_mode boolean, apple_pay_verified boolean, plan_name text, list_cents integer, discount_cents integer, code_applied boolean, code text, code_message text, account_exists boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare mp membership_plans%rowtype; ss studio_settings%rowtype; v_country text;
        v_email text; v_name text; v_phone text; v_pr jsonb; v_price int; v_promo uuid;
        v_list int; v_disc int; v_id uuid; v_use uuid; v_has_code boolean; v_acct boolean;
begin
  if not exists (select 1 from studios where id = p_studio_id and status = 'active') then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;
  if not exists (select 1 from studio_payment_providers where studio_id = p_studio_id and provider = 'xendit') then
    raise exception 'this studio is not set up to take online payments' using errcode = 'PT409';
  end if;
  select * into mp from membership_plans where id = p_plan_id and studio_id = p_studio_id;
  if mp.id is null or mp.status <> 'active' or mp.visibility <> 'public'
     or mp.type not in ('class_pack', 'drop_in', 'trial', 'recurring', 'group') then
    raise exception 'that plan is not on sale' using errcode = 'PT404';
  end if;
  -- Decision 132: the plan's sale window, checked when the purchase begins
  -- (never again at payment, so a hold begun inside it completes).
  if plan_sale_refusal_run(mp.id) is not null then
    raise exception '%', plan_sale_refusal_run(mp.id) using errcode = 'PT461';
  end if;
  select * into ss from studio_settings where studio_id = p_studio_id;
  if mp.max_active_members is not null and coalesce(ss.seat_caps_enabled, false)
     and plan_seats_taken(mp.id) >= mp.max_active_members then
    raise exception '% is full.', mp.name using errcode = 'PT409';
  end if;

  v_name := nullif(btrim(coalesce(p_buyer_name, '')), '');
  v_email := lower(nullif(btrim(coalesce(p_buyer_email, '')), ''));
  v_has_code := nullif(btrim(coalesce(p_code, '')), '') is not null;

  if not coalesce(p_preview, false) then
    if v_name is null or length(v_name) > 120 then
      raise exception 'a name is needed' using errcode = 'PT422';
    end if;
    if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 254 then
      raise exception 'an email address is needed' using errcode = 'PT422';
    end if;
    select country into v_country from studios where id = p_studio_id;
    v_phone := normalise_phone(p_buyer_phone, v_country);
    if nullif(btrim(coalesce(v_phone, '')), '') is null
       or (v_country = 'PH' and v_phone !~ '^\+639[0-9]{9}$')
       or (coalesce(v_country,'') <> 'PH'
           and length(regexp_replace(coalesce(v_phone,''), '[^0-9]', '', 'g')) not between 7 and 15) then
      raise exception 'that does not look like a mobile number' using errcode = 'PT422';
    end if;

    if (select count(*) from xendit_purchases xp where xp.studio_id = p_studio_id
          and xp.buyer_email is not null and xp.created_at > now() - interval '1 minute') >= 10 then
      raise exception 'too many right now, try again in a minute' using errcode = 'PT429';
    end if;
    if (select count(*) from xendit_purchases xp where xp.studio_id = p_studio_id
          and lower(xp.buyer_email) = v_email and xp.created_at > now() - interval '1 minute') >= 3 then
      raise exception 'too many right now, try again in a minute' using errcode = 'PT429';
    end if;
  elsif v_email is not null and (v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 254) then
    v_email := null;
  end if;

  -- Decision 118 (b): on the preview, say whether this email already has an
  -- account here, so /buy can offer a log in. Rate limited (10 an email and 60 a
  -- studio in 10 minutes); over the limit it says nothing.
  if coalesce(p_preview, false) and v_email is not null then
    if (select count(*) from buy_account_checks c where c.studio_id = p_studio_id
          and c.at > now() - interval '10 minutes') < 60
       and (select count(*) from buy_account_checks c where c.studio_id = p_studio_id
          and c.email = v_email and c.at > now() - interval '10 minutes') < 10 then
      insert into buy_account_checks (studio_id, email) values (p_studio_id, v_email);
      v_acct := exists (select 1 from members m where m.studio_id = p_studio_id and m.deleted_at is null
                          and normalize_email_key(m.email) = normalize_email_key(v_email));
    end if;
  end if;

  -- Decision 117: the price is fixed now, from the promotion in force.
  -- Decision 120: with a code, the lower of the sale and the code price.
  if v_has_code then
    v_pr := discount_code_price_run(p_plan_id, p_code, null, v_email, now());
    if not coalesce((v_pr ->> 'code_ok')::boolean, false) then
      if coalesce(p_preview, false) then
        return query select null::uuid, (v_pr ->> 'price_cents')::int, mp.currency, null::text, null::boolean,
                            null::boolean, mp.name, (v_pr ->> 'list_cents')::int,
                            (v_pr ->> 'discount_cents')::int, false, null::text, v_pr ->> 'code_message', v_acct;
        return;
      end if;
      raise exception '%', v_pr ->> 'code_message' using errcode = 'PT460';
    end if;
  else
    v_pr := plan_price_now_run(p_plan_id, now());
  end if;
  v_price := (v_pr ->> 'price_cents')::int;
  v_promo := nullif(v_pr ->> 'promotion_id', '')::uuid;
  v_list  := case when v_promo is not null then (v_pr ->> 'list_cents')::int end;
  v_disc  := case when v_promo is not null then (v_pr ->> 'discount_cents')::int end;
  if coalesce((v_pr ->> 'code_applied')::boolean, false) then
    v_list := (v_pr ->> 'list_cents')::int;
    v_disc := (v_pr ->> 'discount_cents')::int;
  end if;

  if coalesce(p_preview, false) then
    return query select null::uuid, v_price, mp.currency, null::text, null::boolean, null::boolean, mp.name,
                        (v_pr ->> 'list_cents')::int, coalesce(v_disc, 0),
                        coalesce((v_pr ->> 'code_applied')::boolean, false), v_pr ->> 'code',
                        v_pr ->> 'code_message', v_acct;
    return;
  end if;

  if coalesce((v_pr ->> 'code_applied')::boolean, false) then
    v_use := discount_code_hold_run(p_studio_id, (v_pr ->> 'code_id')::uuid, (v_pr ->> 'batch_id')::uuid,
               null, v_email, p_plan_id, null, v_list, v_disc);
  end if;

  insert into xendit_purchases (studio_id, member_id, plan_id, amount_cents, currency,
                                list_price_cents, promotion_id, discount_cents,
                                buyer_email, buyer_name, buyer_phone, discount_code_use_id)
  values (p_studio_id, null, p_plan_id, v_price, mp.currency, v_list, v_promo, v_disc,
          v_email, v_name, v_phone, v_use)
  returning id into v_id;
  update discount_code_uses set purchase_id = v_id where id = v_use;

  -- Decision 120(a): a code that brings the price to 0 needs no checkout. The
  -- purchase completes through the full-credit path; a guest's plan is held for
  -- claim exactly as a paid one (Decision 118).
  if v_price = 0 then
    perform xendit_activate_success_internal(v_id, null, 'credit');
  end if;

  return query
    select v_id, v_price, mp.currency, spp.secret_key_ciphertext, spp.test_mode,
           coalesce(ss.gift_apple_pay_verified, false), mp.name,
           (v_pr ->> 'list_cents')::int, coalesce(v_disc, 0),
           coalesce((v_pr ->> 'code_applied')::boolean, false), v_pr ->> 'code', v_pr ->> 'code_message',
           null::boolean
      from studio_payment_providers spp
     where spp.studio_id = p_studio_id and spp.provider = 'xendit';
end $function$;

-- ---------------------------------------------------------------- plan_change_run
CREATE OR REPLACE FUNCTION public.plan_change_run(p_membership_id uuid, p_action text, p_args jsonb, p_actor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ms memberships%rowtype; pl membership_plans%rowtype; np membership_plans%rowtype;
  v_tz text; v_today date; v_end date; v_url text; v_args jsonb := coalesce(p_args, '{}'::jsonb);
  v_reason text; v_start date; v_ret date; v_len int; v_max int; v_old_ret date; v_delta int;
  v_old_renew date; v_n int := 0; v_prev date; v_long text;
  v_actor_name text := case when p_actor = 'staff' then 'the studio' else 'you' end;
begin
  select * into ms from memberships where id = p_membership_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_membership'); end if;
  select * into pl from membership_plans where id = ms.plan_id;
  select timezone into v_tz from studios where id = ms.studio_id;
  v_today := (now() at time zone v_tz)::date;
  v_end := coalesce(ms.renews_on, (ms.current_period_end at time zone v_tz)::date);
  v_url := member_portal_url(ms.studio_id, '/account/plan');
  v_reason := nullif(btrim(coalesce(v_args->>'reason', '')), '');
  v_long := 'FMDD FMMonth YYYY';

  if not plan_change_eligible(p_membership_id) then
    return jsonb_build_object('ok', false, 'reason', 'not_eligible');
  end if;

  if p_action = 'cancel' then
    if ms.cancel_at_period_end then return jsonb_build_object('ok', false, 'reason', 'already_cancelling'); end if;
    if v_end is null then return jsonb_build_object('ok', false, 'reason', 'no_period'); end if;
    update memberships
       set cancel_at_period_end = true, cancel_reason = v_reason, cancel_requested_at = now(),
           switch_to_plan_id = null, switch_requested_at = null, updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_cancel_requested', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Asked to stop ' || pl.name || ' on ' || to_char(v_end, v_long),
                               'reason', v_reason, 'ends_on', v_end, 'by', p_actor));
    perform queue_notification(ms.studio_id, ms.member_id, 'plan_cancel_confirmed',
      jsonb_build_object('plan_name', pl.name, 'end_date', to_char(v_end, v_long), 'plan_url', v_url),
      'plan_cancel_confirmed:' || ms.id::text || ':' || extract(epoch from now())::bigint);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.cancel_requested', 'memberships', ms.id,
            jsonb_build_object('cancel_at_period_end', false),
            jsonb_build_object('cancel_at_period_end', true, 'reason', v_reason, 'ends_on', v_end, 'by', p_actor));
    return jsonb_build_object('ok', true, 'ends_on', v_end);

  elsif p_action = 'undo_cancel' then
    if not ms.cancel_at_period_end then return jsonb_build_object('ok', false, 'reason', 'not_cancelling'); end if;
    update memberships set cancel_at_period_end = false, cancel_reason = null, cancel_requested_at = null,
           updated_at = now() where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_cancel_undone', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Kept ' || pl.name || case when p_actor = 'staff' then ', undone by the studio' else '' end, 'by', p_actor));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.cancel_undone', 'memberships', ms.id,
            jsonb_build_object('cancel_at_period_end', true, 'reason', ms.cancel_reason),
            jsonb_build_object('cancel_at_period_end', false, 'by', p_actor));
    return jsonb_build_object('ok', true);

  elsif p_action = 'switch' then
    select * into np from membership_plans where id = nullif(v_args->>'plan_id', '')::uuid;
    if not found or np.studio_id <> ms.studio_id or np.status <> 'active'
       or np.type not in ('recurring', 'class_pack') or coalesce(np.private_pack, false)
       or np.id = ms.plan_id or (p_actor = 'member' and np.visibility <> 'public')
       -- Decision 132: a member switches only to a plan on sale now.
       or (p_actor = 'member' and plan_sale_refusal_run(np.id) is not null) then
      return jsonb_build_object('ok', false, 'reason', 'plan_not_available');
    end if;
    if v_end is null then return jsonb_build_object('ok', false, 'reason', 'no_period'); end if;
    update memberships
       set switch_to_plan_id = np.id, switch_requested_at = now(),
           cancel_at_period_end = false, cancel_reason = v_reason, cancel_requested_at = null,
           updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_switch_requested', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Switching from ' || pl.name || ' to ' || np.name || ' on ' || to_char(v_end, v_long),
                               'reason', v_reason, 'plan_id', np.id, 'starts_on', v_end, 'by', p_actor));
    perform queue_notification(ms.studio_id, ms.member_id, 'plan_switch_confirmed',
      jsonb_build_object('plan_name', pl.name, 'new_plan_name', np.name,
                         'start_date', to_char(v_end, v_long), 'plan_url', v_url),
      'plan_switch_confirmed:' || ms.id::text || ':' || extract(epoch from now())::bigint);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.switch_requested', 'memberships', ms.id,
            jsonb_build_object('switch_to_plan_id', ms.switch_to_plan_id),
            jsonb_build_object('switch_to_plan_id', np.id, 'starts_on', v_end, 'reason', v_reason, 'by', p_actor));
    return jsonb_build_object('ok', true, 'starts_on', v_end, 'plan_name', np.name);

  elsif p_action = 'undo_switch' then
    if ms.switch_to_plan_id is null then return jsonb_build_object('ok', false, 'reason', 'not_switching'); end if;
    update memberships set switch_to_plan_id = null, switch_requested_at = null, cancel_reason = null,
           updated_at = now() where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_switch_undone', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Kept ' || pl.name || ', switch called off'
                               || case when p_actor = 'staff' then ' by the studio' else '' end, 'by', p_actor));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.switch_undone', 'memberships', ms.id,
            jsonb_build_object('switch_to_plan_id', ms.switch_to_plan_id),
            jsonb_build_object('switch_to_plan_id', null, 'by', p_actor));
    return jsonb_build_object('ok', true);

  elsif p_action = 'rescue_seen' then
    if ms.rescue_shown_at is not null then
      return jsonb_build_object('ok', true, 'show', false, 'offer', plan_rescue_kind(pl.id));
    end if;
    update memberships set rescue_shown_at = now() where id = ms.id;
    return jsonb_build_object('ok', true, 'show', plan_rescue_kind(pl.id) <> 'none',
                              'offer', plan_rescue_kind(pl.id));

  elsif p_action = 'rescue_free_class' then
    if plan_rescue_kind(pl.id) <> 'free_class' then
      return jsonb_build_object('ok', false, 'reason', 'no_free_class_offer');
    end if;
    if ms.rescue_free_class_pending then return jsonb_build_object('ok', false, 'reason', 'already_accepted'); end if;
    update memberships set rescue_free_class_pending = true, cancel_at_period_end = false,
           cancel_reason = null, cancel_requested_at = null, updated_at = now() where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'plan_rescue_accepted', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Kept ' || pl.name || ', a free class added to the next ' || coalesce(pl.billing_interval::text, 'period'),
                               'offer', 'free_class', 'reason', v_reason));
    perform queue_notification(ms.studio_id, ms.member_id, 'rescue_accepted',
      jsonb_build_object('plan_name', pl.name, 'period', coalesce(pl.billing_interval::text, 'period'),
                         'renews_on', to_char(v_end, v_long), 'plan_url', v_url),
      'rescue_accepted:' || ms.id::text);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.rescue_accepted', 'memberships', ms.id, null,
            jsonb_build_object('offer', 'free_class', 'reason', v_reason));
    return jsonb_build_object('ok', true);

  elsif p_action = 'freeze' then
    v_start := nullif(v_args->>'start', '')::date;
    v_ret := nullif(v_args->>'return', '')::date;
    v_max := coalesce(pl.max_freeze_days, 60);
    if not coalesce(pl.freeze_allowed, false) then return jsonb_build_object('ok', false, 'reason', 'freeze_not_allowed'); end if;
    if ms.status <> 'active' then return jsonb_build_object('ok', false, 'reason', 'not_active'); end if;
    if ms.cancel_at_period_end then return jsonb_build_object('ok', false, 'reason', 'cancelling'); end if;
    if ms.freeze_start is not null and ms.freeze_end is not null and ms.freeze_end >= v_today then
      return jsonb_build_object('ok', false, 'reason', 'already_frozen');
    end if;
    if v_start is null or v_start < v_today + 1 or v_start > v_today + 14 then
      return jsonb_build_object('ok', false, 'reason', 'start_window');
    end if;
    if v_ret is null or v_ret <= v_start then return jsonb_build_object('ok', false, 'reason', 'return_before_start'); end if;
    v_len := v_ret - v_start;
    if v_len > v_max then return jsonb_build_object('ok', false, 'reason', 'too_long', 'max_days', v_max); end if;
    if ms.member_freeze_last_start is not null and v_start < (ms.member_freeze_last_start + interval '6 months')::date then
      return jsonb_build_object('ok', false, 'reason', 'freeze_recent',
                                'next_on', (ms.member_freeze_last_start + interval '6 months')::date);
    end if;
    if v_end is null or v_start >= v_end then return jsonb_build_object('ok', false, 'reason', 'after_renewal'); end if;
    v_old_renew := v_end; v_prev := ms.member_freeze_last_start;
    update memberships
       set freeze_start = v_start, freeze_end = v_ret - 1, freeze_by_member = true,
           member_freeze_last_start = v_start, updated_at = now()
     where id = ms.id;
    perform plan_change_shift_period_run(ms.id, v_len);
    v_n := plan_change_cancel_bookings_run(ms.id, v_start, v_ret - 1);
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'member_frozen', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Froze ' || pl.name || ' from ' || to_char(v_start, v_long)
                                 || ' until ' || to_char(v_ret, v_long),
                               'start', v_start, 'return', v_ret, 'days', v_len,
                               'old_renews_on', v_old_renew, 'new_renews_on', v_old_renew + v_len,
                               'cancelled_bookings', v_n, 'prev_last_start', v_prev, 'by', p_actor));
    if coalesce((v_args->>'from_rescue')::boolean, false) then
      insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
      values (ms.studio_id, ms.id, 'plan_rescue_accepted', ms.status, ms.status, auth.uid(),
              jsonb_build_object('title', 'Froze instead of cancelling', 'offer', 'freeze', 'reason', v_reason));
    end if;
    perform queue_notification(ms.studio_id, ms.member_id, 'membership_frozen',
      jsonb_build_object('plan_name', pl.name, 'until', to_char(v_ret, v_long),
                         'start_date', to_char(v_start, v_long),
                         'renews_on', to_char(v_old_renew + v_len, v_long), 'plan_url', v_url),
      'membership_frozen:' || ms.id::text || ':' || v_ret::text);
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.member_frozen', 'memberships', ms.id,
            jsonb_build_object('renews_on', v_old_renew),
            jsonb_build_object('start', v_start, 'return', v_ret, 'renews_on', v_old_renew + v_len, 'by', p_actor));
    return jsonb_build_object('ok', true, 'start', v_start, 'return', v_ret,
                              'old_renews_on', v_old_renew, 'new_renews_on', v_old_renew + v_len,
                              'cancelled_bookings', v_n);

  elsif p_action = 'change_return' then
    if not ms.freeze_by_member or ms.freeze_end is null or ms.freeze_end < v_today then
      return jsonb_build_object('ok', false, 'reason', 'not_frozen');
    end if;
    v_ret := nullif(v_args->>'return', '')::date;
    v_old_ret := ms.freeze_end + 1;
    v_max := coalesce(pl.max_freeze_days, 60);
    if v_ret is null or v_ret <= greatest(ms.freeze_start, v_today) then
      return jsonb_build_object('ok', false, 'reason', 'return_before_start');
    end if;
    if v_ret - ms.freeze_start > v_max then return jsonb_build_object('ok', false, 'reason', 'too_long', 'max_days', v_max); end if;
    v_delta := v_ret - v_old_ret;
    update memberships set freeze_end = v_ret - 1, updated_at = now() where id = ms.id;
    perform plan_change_shift_period_run(ms.id, v_delta);
    if v_delta > 0 then v_n := plan_change_cancel_bookings_run(ms.id, v_old_ret, v_ret - 1); end if;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'member_freeze_changed', ms.status, ms.status, auth.uid(),
            jsonb_build_object('title', 'Changed the return date to ' || to_char(v_ret, v_long),
                               'old_return', v_old_ret, 'return', v_ret, 'by', p_actor));
    return jsonb_build_object('ok', true, 'return', v_ret, 'new_renews_on', v_end + v_delta, 'cancelled_bookings', v_n);

  elsif p_action = 'unfreeze' then
    if not ms.freeze_by_member or ms.freeze_end is null or ms.freeze_end < v_today then
      return jsonb_build_object('ok', false, 'reason', 'not_frozen');
    end if;
    v_old_ret := ms.freeze_end + 1;
    if v_today < ms.freeze_start then
      -- Called off before it started: the whole freeze comes back off the renewal.
      v_len := v_old_ret - ms.freeze_start;
      select (metadata->>'prev_last_start')::date into v_prev from membership_events
       where membership_id = ms.id and type = 'member_frozen' order by created_at desc limit 1;
      update memberships set freeze_start = null, freeze_end = null, freeze_by_member = false,
             member_freeze_last_start = v_prev, updated_at = now() where id = ms.id;
      perform plan_change_shift_period_run(ms.id, -v_len);
      insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
      values (ms.studio_id, ms.id, 'member_freeze_called_off', ms.status, ms.status, auth.uid(),
              jsonb_build_object('title', 'Called off the freeze' || case when p_actor = 'staff' then ', undone by the studio' else '' end, 'by', p_actor));
      return jsonb_build_object('ok', true, 'new_renews_on', v_end - v_len);
    end if;
    -- Back early: the renewal moves back by the days not used.
    v_delta := v_old_ret - v_today;
    update memberships
       set status = case when status = 'frozen' then 'active'::membership_status else status end,
           freeze_start = null, freeze_end = null, freeze_by_member = false,
           freeze_days_used = coalesce(freeze_days_used, 0) + (v_today - ms.freeze_start),
           updated_at = now()
     where id = ms.id;
    perform plan_change_shift_period_run(ms.id, -v_delta);
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, actor_user_id, metadata)
    values (ms.studio_id, ms.id, 'member_unfrozen', ms.status, 'active', auth.uid(),
            jsonb_build_object('title', 'Came back early from the freeze' || case when p_actor = 'staff' then ', by the studio' else '' end,
                               'frozen_days', v_today - ms.freeze_start, 'by', p_actor));
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (ms.studio_id, auth.uid(), 'membership.member_unfrozen', 'memberships', ms.id,
            jsonb_build_object('return', v_old_ret), jsonb_build_object('back_on', v_today, 'by', p_actor));
    return jsonb_build_object('ok', true, 'new_renews_on', v_end - v_delta);
  end if;

  return jsonb_build_object('ok', false, 'reason', 'unknown_action');
end $function$;

-- ---------------------------------------------------------------- studio_by_slug
CREATE OR REPLACE FUNCTION public.studio_by_slug(p_slug text, p_with_plans boolean DEFAULT false)
 RETURNS TABLE(id uuid, name text, slug text, timezone text, currency text, logo_url text, theme_preset theme_preset, accent_color text, login_image_url text, login_image_focus_x smallint, login_image_focus_y smallint, free_first_class_enabled boolean, login_tagline text, install_welcome text, time_format text, android_package text, android_sha256_fingerprints text, ios_team_id text, ios_bundle_id text, gift_enabled boolean, gift_presets integer[], gift_min_cents integer, gift_card_image_url text, buy jsonb, app_store_url text, google_play_url text, app_banner_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select s.id, s.name, s.slug, s.timezone, s.currency,
         s.logo_url, s.theme_preset, s.accent_color, s.login_image_url,
         s.login_image_focus_x, s.login_image_focus_y,
         coalesce(ss.free_first_class_enabled, false),
         s.login_tagline, s.install_welcome,
         coalesce(ss.time_format, '24h'),
         s.android_package, s.android_sha256_fingerprints, s.ios_team_id, s.ios_bundle_id,
         coalesce(ss.gift_enabled, false),
         coalesce(ss.gift_presets, array[100000, 250000, 500000]),
         coalesce(ss.gift_min_cents, 50000),
         ss.gift_card_image_path,
         -- Decision 118: the plans anybody may buy, with today's price
         -- (plan_price_now_run, so a running promotion shows). Only when asked.
         case when p_with_plans then jsonb_build_object(
           -- Decision 119: the studio contact for a guest's "Message the studio".
           'contact_email', s.contact_email,
           'online', exists (select 1 from studio_payment_providers spp
                              where spp.studio_id = s.id and spp.provider = 'xendit'),
           'plans', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', mp.id, 'name', mp.name, 'description', mp.description, 'type', mp.type,
                      'credits', mp.credits, 'validity_days', mp.validity_days,
                      'credits_per_period', mp.credits_per_period, 'billing_interval', mp.billing_interval,
                      'featured', mp.featured, 'badge', mp.badge, 'group_size', mp.group_size,
                      'private_pack', coalesce(mp.private_pack, false),
                      'full', coalesce(ss.seat_caps_enabled, false) and mp.max_active_members is not null
                              and plan_seats_taken(mp.id) >= mp.max_active_members,
                      'sold_out', plan_sold_out_run(mp.id),
                      'price', plan_price_now_run(mp.id, now()),
                      -- Decision 132: null while on sale, else the sentence; /buy
                      -- lists only plans with none, /buy/{plan} shows it.
                      'sale_line', plan_sale_refusal_run(mp.id))
                    order by mp.featured desc, mp.sort_order, mp.name)
               from membership_plans mp
              where mp.studio_id = s.id and mp.status = 'active' and mp.visibility = 'public'
                and mp.type in ('class_pack', 'drop_in', 'trial', 'recurring', 'group')), '[]'::jsonb))
         end,
         -- Decision 130: the store links and the banner's short name (public: store pages).
         s.app_store_url, s.google_play_url, s.app_banner_name
    from studios s
    left join studio_settings ss on ss.studio_id = s.id
   where s.slug = p_slug and s.status = 'active'
$function$;

-- ---------------------------------------------------------------- push_templates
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
    'instructor_late_flex_on', 'instructor_late_flex_off',
    'instructor_late_flex_back_on', 'join_released']
$function$;

-- =============================================================================
-- 7. Grants: the six new functions are closed (by OID), service only
-- =============================================================================
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('plan_sale_refusal_run', 'booking_is_join_run', 'join_coach_teaches_run',
                                'occurrence_member_paid_run', 'release_join_bookings_run', 'tg_join_release') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 6 then raise exception 'expected to close 6 functions, matched %', n; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if not has_function_privilege('anon', 'studio_by_slug(text, boolean)', 'execute') then
    raise exception 'studio_by_slug lost its anon grant';
  end if;
  if has_function_privilege('authenticated', 'release_join_bookings_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'plan_sale_refusal_run(uuid)', 'execute') then
    raise exception 'a Step 25 helper is client-reachable';
  end if;
  if exists (select 1 from pg_policies where tablename = 'bookings'
              and policyname in ('bookings_self_insert', 'bookings_self_update')) then
    raise exception 'a member booking write policy is still there';
  end if;
end $$;
