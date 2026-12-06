-- creates: queue_booking_reminder_run(uuid)
-- re-issues: queue_booking_notifications(uuid), tg_cancel_booking_notifications()
-- =============================================================================
-- Decision 128 (c): a cancelled booking's push is skipped, and a rebook moves
-- its reminder to the new class.
--
--  1. tg_cancel_booking_notifications: when a booking is cancelled or late
--     cancelled, by any path (member, late, staff removal, a cancelled class,
--     the sweeps), every unsent push keyed to it is skipped, reason
--     booking_cancelled. The class-is-off notices still go out.
--  2. The same trigger now also fires on a change of class (rebook_run,
--     move_booking_here): the old reminder, email and push, is cancelled, its
--     key retired, and queue_booking_reminder_run queues a new one for the new
--     class at the studio's reminder offset.
--  3. queue_booking_reminder_run is the reminder tail of
--     queue_booking_notifications moved out unchanged; queue_booking_notifications
--     calls it, so a new booking's reminder is exactly as before.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.queue_booking_reminder_run(p_booking_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Decision 128 (c): the class reminder (or a creator session's own reminder),
-- moved here unchanged from queue_booking_notifications so a rebook can queue
-- it for the new class. Ignores studiior.suppress_booking_email on purpose:
-- rebook sets it to hold back the booking confirmation, not the reminder.
declare
  b bookings%rowtype; o class_occurrences%rowtype;
  st studio_settings%rowtype; s studios%rowtype;
  v_where text; n int := 0; v_remind timestamptz;
  v_manage text;
  v_fmt text;
begin
  select * into b from bookings where id = p_booking_id;
  if not found or b.status <> 'booked' then return 0; end if;

  select * into o  from class_occurrences where id = b.occurrence_id;
  select * into s  from studios            where id = b.studio_id;
  select * into st from studio_settings    where studio_id = b.studio_id;
  v_fmt := coalesce(st.time_format, '24h');

  v_where := coalesce((select ', in ' || r.name from rooms r where r.id = o.room_id), '');
  v_manage := 'https://' || s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/class/' || o.id;

  -- Decision 134 (j): a creator session has its own reminder, 24 hours before,
  -- in the same slot (dedupe key) as the class reminder, so it is one or the other.
  if o.creator_campaign_id is not null then
    v_remind := o.starts_at - interval '24 hours';
    if v_remind > now() then
      if queue_notification(b.studio_id, b.member_id, 'creator_session_reminder',
            creator_reminder_payload_run(b.id),
            'class_reminder:' || b.id, v_remind) is not null then n := n + 1; end if;
    end if;
    return n;
  end if;

  v_remind := o.starts_at - make_interval(hours => coalesce(st.reminder_hours_before, 12));
  if v_remind > now() then
    if queue_notification(b.studio_id, b.member_id, 'class_reminder',
          jsonb_build_object('class_name', o.name,
                             'when_short', 'tomorrow',
                             'when_time', fmt_clock(o.starts_at, s.timezone, v_fmt),
                             'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
                             'where_line', v_where),
          'class_reminder:' || b.id, v_remind) is not null then n := n + 1; end if;
  end if;

  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.queue_booking_notifications(p_booking_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  b bookings%rowtype; o class_occurrences%rowtype; m members%rowtype;
  st studio_settings%rowtype; s studios%rowtype;
  v_when text; v_where text; n int := 0; v_remind timestamptz;
  v_manage text;
  v_is_free boolean; v_ff_txt text; v_ff_html text;
  v_deadline timestamptz;
  v_cutoff timestamptz;
  v_fmt text;
  v_cancel_deadline text;
  v_resv_fee int; v_resv_txt text; v_resv_html text;
begin
  select * into b from bookings where id = p_booking_id;
  if not found or b.status <> 'booked' then return 0; end if;

  if current_setting('studiior.suppress_booking_email', true) = '1' then return 0; end if;

  select * into o  from class_occurrences where id = b.occurrence_id;
  select * into m  from members            where id = b.member_id;
  select * into s  from studios            where id = b.studio_id;
  select * into st from studio_settings    where studio_id = b.studio_id;
  v_fmt := coalesce(st.time_format, '24h');

  v_when  := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth YYYY, ')
             || fmt_clock(o.starts_at, s.timezone, v_fmt);
  v_where := coalesce((select ', in ' || r.name from rooms r where r.id = o.room_id), '');
  v_manage := 'https://' || s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/class/' || o.id;

  v_is_free := current_setting('studiior.free_first', true) = '1'
    or (b.payment_source = 'comp'
        and exists (select 1 from guest_passes gp
                     where gp.guest_booking_id = b.id and gp.host_member_id is null));

  -- Decision 103: the reservation sentence, when this free booking paid a fee.
  select amount_cents into v_resv_fee from payments
   where booking_id = b.id and kind = 'reservation_fee'
     and status in ('succeeded', 'partially_refunded') limit 1;
  if v_resv_fee is not null then
    v_resv_txt  := E'\n\nYour ' || fmt_money(v_resv_fee, s.currency)
                   || ' reservation fee comes off your next purchase when you show up.';
    v_resv_html := '<p>Your ' || fmt_money(v_resv_fee, s.currency)
                   || ' reservation fee comes off your next purchase when you show up.</p>';
  else
    v_resv_txt := ''; v_resv_html := '';
  end if;

  v_ff_txt  := (case when v_is_free then E'\n\nThis one''s on us — your first class is free.' else '' end) || v_resv_txt;
  v_ff_html := (case when v_is_free then '<p>This one''s on us — your first class is free.</p>' else '' end) || v_resv_html;

  select deadline_at into v_deadline from flex_deadline_for_run(o.id);

  if b.payment_source = 'comp' and b.provisional then
    select cutoff_at into v_cutoff from occurrence_guarantee_run(o.id);
    if queue_notification(b.studio_id, b.member_id, 'free_booking_pending',
          jsonb_build_object('class_name', o.name, 'when', v_when,
            'cutoff_long', fmt_clock(v_cutoff, s.timezone, v_fmt) || ' on ' || to_char(v_cutoff at time zone s.timezone, 'FMDay FMDD FMMonth YYYY'),
            'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_is_free then
    v_cancel_deadline :=
      fmt_clock(o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)), s.timezone, v_fmt)
      || ' on ' || to_char(
        (o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)))
          at time zone s.timezone, 'FMDay FMDD FMMonth YYYY');
    if queue_notification(b.studio_id, b.member_id, 'free_booking_confirmed',
          jsonb_build_object('class_name', o.name,
            'day',  to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
            'cancel_deadline', v_cancel_deadline,
            'manage_link', v_manage,
            'book_url', member_portal_url(b.studio_id, '/book'),
            'reservation_line', v_resv_txt, 'reservation_html', v_resv_html,
            'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_deadline is not null and o.creator_campaign_id is not null then
    -- Decision 134 (a): a creator session booked under its minimum.
    if queue_notification(b.studio_id, b.member_id, 'creator_session_pending',
          jsonb_build_object('class_name', o.name,
            'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
            'date', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'cutoff', fmt_clock(v_deadline, s.timezone, v_fmt) || ' on '
                      || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'creator_url', member_portal_url(b.studio_id, '/creator'),
            -- Decision 134 (j): when they can still cancel, and what it costs after.
            'cancel_line', coalesce(creator_cancel_line_run(b.id), ''),
            'push_body', 'You''re booked for ' || fmt_clock(o.starts_at, s.timezone, v_fmt) || ' on '
                         || to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth')
                         || '. We''re waiting for a few more creators to join and will confirm by '
                         || fmt_clock(v_deadline, s.timezone, v_fmt) || ' on '
                         || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth') || '.',
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif o.creator_campaign_id is not null then
    -- Decision 134 (j): a creator session that is already confirmed.
    if queue_notification(b.studio_id, b.member_id, 'creator_session_confirmed',
          creator_confirmed_payload_run(b.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_deadline is not null then
    if queue_notification(b.studio_id, b.member_id, 'flex_booking_pending',
          jsonb_build_object('class_name', o.name, 'when', v_when,
            'deadline_short', to_char(v_deadline at time zone s.timezone, 'FMDy ')
                              || fmt_clock(v_deadline, s.timezone, v_fmt),
            'deadline_long', fmt_clock(v_deadline, s.timezone, v_fmt) || ' on ' || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth YYYY'),
            'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  else
    if queue_notification(b.studio_id, b.member_id, 'booking_confirmed',
          jsonb_build_object('class_name', o.name, 'when', v_when, 'where_line', v_where,
                             'manage_link', v_manage,
                             'book_url', member_portal_url(b.studio_id, '/book'),
                             'free_first_line', v_ff_txt, 'free_first_html', v_ff_html,
                             'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  end if;

  -- Decision 128 (c): the reminder is queued by its own helper, so a rebook
  -- can queue it again for the new class.
  n := n + queue_booking_reminder_run(b.id);

  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.tg_cancel_booking_notifications()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_cancelled uuid[]; v_tag text;
begin
  if new.status in ('cancelled','late_cancelled')
     and old.status is distinct from new.status then
    with c as (
      update notifications
         set status = 'cancelled'
       where status = 'scheduled'
         and dedupe_key in ('booking_confirmed:' || new.id, 'class_reminder:' || new.id)
      returning id)
    select coalesce(array_agg(id), '{}') into v_cancelled from c;
    -- Decision 128 (c): every unsent push keyed to the booking goes with it
    -- (its key carries the booking id, or its email was just cancelled), except
    -- the notices that say the class is off.
    update push_outbox
       set status = 'skipped', skip_reason = 'booking_cancelled', done_at = now()
     where status = 'scheduled'
       and (split_part(dedupe_key, ':', 2) = new.id::text
            or notification_id = any (v_cancelled))
       and template_key not in ('class_cancelled', 'flex_booking_not_confirmed',
                                'creator_session_not_running', 'join_released');
  end if;

  -- Decision 128 (c): a rebook moves the booking to another class in place.
  -- The old class's reminder (email and push) is cancelled and its key retired,
  -- and a new reminder is queued for the new class at the studio's offset.
  if old.occurrence_id is distinct from new.occurrence_id then
    v_tag := ':moved:' || old.occurrence_id || ':' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
    update notifications
       set status = case when status = 'scheduled' then 'cancelled' else status end,
           dedupe_key = dedupe_key || v_tag
     where dedupe_key = 'class_reminder:' || new.id;
    update push_outbox
       set status      = case when status = 'scheduled' then 'skipped' else status end,
           skip_reason = case when status = 'scheduled' then 'booking_cancelled' else skip_reason end,
           done_at     = case when status = 'scheduled' then now() else done_at end,
           dedupe_key  = dedupe_key || v_tag
     where dedupe_key = 'class_reminder:' || new.id || ':push';
    if new.status = 'booked' and not coalesce(new.is_demo, false)
       and not exists (select 1 from members m where m.id = new.member_id and m.is_demo) then
      perform queue_booking_reminder_run(new.id);
    end if;
  end if;
  return new;
end $function$;

drop trigger if exists bookings_cancel_notifications on public.bookings;
create trigger bookings_cancel_notifications
  after update of status, occurrence_id on public.bookings
  for each row execute function tg_cancel_booking_notifications();

-- =============================================================================
-- Grants: the new helper is internal. Revoked by OID from every client role.
-- =============================================================================
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname = 'queue_booking_reminder_run' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'expected 1 new function, matched %', n; end if;
end $$;

do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('queue_booking_reminder_run', 'queue_booking_notifications',
                       'tg_cancel_booking_notifications')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
