-- re-issues: queue_instructor_booking_alert(uuid, integer, integer), tg_notify_committed_cancel()
--
-- Migration 414. Decision 139 (a): coach booking alerts wait until coaches are told.
-- For a month opened early with coaches not yet told (month_coaches_pending),
-- the per-booking / per-cancellation notices to the class's coach are not
-- queued: instructor_booking_alert and booking_cancelled_committed. Nothing is
-- sent retroactively. Reminders and the daily digest are untouched.
-- Both functions are re-issued byte-faithfully from the newest definitions with
-- one added guard each. create or replace keeps each ACL; asserted below.

CREATE OR REPLACE FUNCTION public.queue_instructor_booking_alert(p_occurrence_id uuid, p_gained integer, p_lost integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o class_occurrences%rowtype; s studios%rowtype; st studio_settings%rowtype;
  v_user uuid; v_bucket bigint; v_dedupe text; v_sched timestamptz;
  v_head int; v_spaces int; v_when text; v_roster text; v_sl text;
  v_nb int; v_nc int; v_change text;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or o.instructor_id is null then return; end if;      -- unassigned => nothing
  select * into st from studio_settings where studio_id = o.studio_id;
  if not coalesce(st.instructor_booking_alerts, false) then return; end if;   -- switch off
  if not month_published(o.studio_id, o.starts_at) then return; end if;       -- Decision 25
  -- Decision 139 (a): a month opened early, coaches not yet told => no alert.
  if coalesce(month_coaches_pending(o.studio_id, o.starts_at), false) then return; end if;
  v_user := instructor_user_id(o.instructor_id);
  if v_user is null then return; end if;                            -- no login, nowhere to send

  select * into s from studios where id = o.studio_id;
  v_bucket := floor(extract(epoch from now()) / 900)::bigint;       -- 15-minute window
  v_dedupe := 'instr_booking_alert:' || o.id || ':' || v_bucket;
  v_sched  := to_timestamp((v_bucket + 1) * 900);                   -- send at window end
  v_head   := occurrence_seats_taken(o.id);                         -- current, includes this change
  v_spaces := greatest(coalesce(o.capacity, 0) - v_head, 0);
  v_when   := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth, ') || fmt_clock_s(o.starts_at, o.studio_id);
  v_roster := 'https://' || s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/instructor/roster/' || o.id;
  v_sl := case when v_spaces > 0
               then ', ' || v_spaces || ' space' || case when v_spaces = 1 then '' else 's' end || ' left'
               else ' (full)' end;

  -- Accumulate over the window: the prior deltas in the pending notice (0 if none).
  select coalesce((payload ->> 'n_booked')::int, 0), coalesce((payload ->> 'n_cancelled')::int, 0)
    into v_nb, v_nc
    from notifications where dedupe_key = v_dedupe and status = 'scheduled';
  v_nb := coalesce(v_nb, 0) + coalesce(p_gained, 0);
  v_nc := coalesce(v_nc, 0) + coalesce(p_lost, 0);
  v_change := change_line_text(v_nb, v_nc);

  insert into notifications (studio_id, recipient_type, user_id, template_key, channel,
                             payload, dedupe_key, scheduled_for, status)
  values (o.studio_id, 'staff', v_user, 'instructor_booking_alert', 'email',
          jsonb_build_object('class_name', o.name, 'when', v_when, 'headcount', v_head,
                             'spaces_line', v_sl, 'change_line', v_change, 'roster_link', v_roster,
                             'occurrence_id', o.id, 'n_booked', v_nb, 'n_cancelled', v_nc),
          v_dedupe, v_sched, 'scheduled')
  on conflict (dedupe_key) do update
    set payload = excluded.payload
    where notifications.status = 'scheduled';
end $function$;

CREATE OR REPLACE FUNCTION public.tg_notify_committed_cancel()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; s studios%rowtype; v_user uuid; v_name text;
  v_pay jsonb; v_amount text;
begin
  -- A confirmed member seat cancelling (booked -> cancelled/late). Not the
  -- studio-release path (that cancels the whole class — a different message),
  -- caught both by the releasing flag and by the occurrence no longer being
  -- scheduled below.
  if not (old.status = 'booked' and new.status in ('cancelled','late_cancelled')) then
    return new;
  end if;
  if coalesce(current_setting('studiior.releasing', true), '') = '1' then
    return new;
  end if;

  select * into o from class_occurrences where id = new.occurrence_id;
  -- Only a COMMITTED, still-scheduled class. committed_at is terminal and means
  -- pay is already fixed from the cutoff snapshot, so "unchanged" is true.
  if o.committed_at is null or o.status <> 'scheduled' or o.instructor_id is null then
    return new;
  end if;

  -- Decision 139 (a): a month opened early, coaches not yet told => no notice.
  if coalesce(month_coaches_pending(o.studio_id, o.starts_at), false) then return new; end if;

  v_user := instructor_user_id(o.instructor_id);
  if v_user is null then return new; end if;

  v_pay := compute_class_pay_run(o.id);
  if not coalesce((v_pay ->> 'ok')::boolean, false) then return new; end if;

  select * into s from studios where id = o.studio_id;
  select display_name into v_name from instructors where id = o.instructor_id;
  v_amount := dashboard_money_text((v_pay ->> 'amount_cents')::bigint, v_pay ->> 'currency');

  perform queue_shift_notice(o.studio_id, v_user, 'booking_cancelled_committed',
    jsonb_build_object(
      'instructor_name', coalesce(v_name, 'there'),
      'studio_name', s.name,
      'class_name', o.name,
      -- Decision 101 (c): the studio's clock setting, not fixed 24 hour.
      'when', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMon') || ', '
              || fmt_clock(o.starts_at, s.timezone,
                   coalesce((select time_format from studio_settings where studio_id = o.studio_id), '24h')),
      'amount', v_amount,
      'cancelled_count', (select count(*) from bookings bb
                           where bb.occurrence_id = o.id
                             and bb.status in ('cancelled','late_cancelled')
                             and (bb.cancelled_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date),
      'booked', o.booked_count,
      'capacity', o.capacity),
    'booking_cancelled_committed:' || new.id);
  return new;
end $function$;

do $$
declare r record; n int := 0; v_anon int;
begin
  for r in select p.oid from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('queue_instructor_booking_alert', 'tg_notify_committed_cancel') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.oid::regprocedure);
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'decision 139 (a): expected 2 functions, matched %', n; end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
               and p.proname in ('queue_instructor_booking_alert', 'tg_notify_committed_cancel')
               and (has_function_privilege('anon', p.oid, 'execute')
                 or has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 'decision 139 (a): a re-issued function is reachable by a client role';
  end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
