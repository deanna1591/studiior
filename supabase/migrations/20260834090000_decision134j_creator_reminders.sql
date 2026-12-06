-- creates: creator_cancel_by_run(uuid), creator_cancel_line_run(uuid), creator_confirmed_payload_run(uuid), creator_reminder_payload_run(uuid)
-- re-issues: queue_booking_notifications(uuid), evaluate_commitment(uuid), deliver_notification(uuid), tg_cancel_booking_notifications(), push_templates(), creator_progress_run(uuid, timestamptz), creator_upsell_run(uuid), creator_home_run(uuid, uuid), template_sample_context(uuid, text, text)
-- =============================================================================
-- Decision 134 (j): creators are reminded, and a late cancel forfeits the free class.
--
--  1. creator_session_reminder (email and push), 24 hours before a creator
--     session, in the class reminder's slot (dedupe class_reminder:{booking}),
--     so a creator booking gets it instead of the generic class_reminder. It is
--     filled when it goes out (deliver_notification): "We'll confirm by" only
--     while the session is still undecided. Its push is skipped with the email
--     when the booking is cancelled.
--  2. {cancel_line} in creator_session_pending, and a new
--     creator_session_confirmed replacing flex_booking_confirmed (when the
--     session fills) and booking_confirmed (booking a confirmed session).
--  3. creator_progress_run reads late_cancelled apart from no_show (no_show
--     wins); creator_upsell_run shows the Intro Offer card after a late cancel
--     or a no-show too, and says whether the creator never came (missed);
--     creator_home_run gives the booking's cancel_by.
--  4. Templates: defaults, Reform's overrides in RPC voice, {cancel_line}
--     added to Reform's pending email in place (the studio's wording kept).
--  5. The generic reminders already scheduled for live creator bookings are
--     repointed to the creator reminder at 24 hours before (or kept at their
--     time when that has passed).
--  6. template_sample_context gains the new tokens, so "Send me a test" works
--     for the two new emails and the pending one.
-- Every re-issue is the newest live definition with only these edits.
-- =============================================================================

-- The last moment a booking can be cancelled with its credit back: the studio
-- cut-off, or a later free_cancel_until (the studio moved the class), exactly
-- as cancel_booking decides late.
create or replace function creator_cancel_by_run(p_booking_id uuid)
returns timestamptz language sql stable security definer set search_path = public as $$
  select greatest(o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)),
                  coalesce(b.free_cancel_until, '-infinity'::timestamptz))
    from bookings b
    join class_occurrences o on o.id = b.occurrence_id
    left join studio_settings st on st.studio_id = b.studio_id
   where b.id = p_booking_id;
$$;

-- The cancel line, one sentence for every creator email.
create or replace function creator_cancel_line_run(p_booking_id uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare v_at timestamptz; v_tz text; v_fmt text;
begin
  select creator_cancel_by_run(b.id), s.timezone, coalesce(st.time_format, '24h')
    into v_at, v_tz, v_fmt
    from bookings b
    join studios s on s.id = b.studio_id
    left join studio_settings st on st.studio_id = b.studio_id
   where b.id = p_booking_id;
  if v_at is null then return null; end if;
  return 'Cancel by ' || fmt_clock(v_at, v_tz, v_fmt) || ' on '
         || to_char(v_at at time zone v_tz, 'FMDay FMDD FMMonth')
         || ' on your creator page if you cannot make it. After that, or if you do not come, '
         || 'your free creator class is used and cannot be rebooked.';
end $$;

-- creator_session_confirmed: the session is going ahead.
create or replace function creator_confirmed_payload_run(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b bookings%rowtype; o class_occurrences%rowtype; v_tz text; v_fmt text;
        v_time text; v_date text; v_coach text;
begin
  select * into b from bookings where id = p_booking_id;
  if not found then return null; end if;
  select * into o from class_occurrences where id = b.occurrence_id;
  select s.timezone, coalesce(st.time_format, '24h') into v_tz, v_fmt
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = b.studio_id;
  v_time := fmt_clock(o.starts_at, v_tz, v_fmt);
  v_date := to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth');
  select nullif(split_part(btrim(coalesce(i.display_name, '')), ' ', 1), '') into v_coach
    from instructors i where i.id = o.instructor_id;
  return jsonb_build_object('class_name', o.name, 'time', v_time, 'date', v_date,
    'with_coach', coalesce(' with ' || v_coach, ''),
    'cancel_line', coalesce(creator_cancel_line_run(b.id), ''),
    'creator_url', member_portal_url(b.studio_id, '/creator'),
    'push_body', 'Your creator session at ' || v_time || ' on ' || v_date || ' is going ahead.',
    'booking_id', b.id, 'occurrence_id', o.id);
end $$;

-- creator_session_reminder, built when queued and again when it goes out.
create or replace function creator_reminder_payload_run(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare b bookings%rowtype; o class_occurrences%rowtype; v_tz text; v_fmt text;
        v_time text; v_date text; v_coach text; v_addr text; v_word text; v_deadline timestamptz;
        v_cb timestamptz;
begin
  select * into b from bookings where id = p_booking_id;
  if not found then return null; end if;
  select * into o from class_occurrences where id = b.occurrence_id;
  select s.timezone, coalesce(st.time_format, '24h') into v_tz, v_fmt
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = b.studio_id;
  v_time := fmt_clock(o.starts_at, v_tz, v_fmt);
  v_date := to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth');
  v_word := case when (o.starts_at at time zone v_tz)::date = studio_today(b.studio_id)
                 then 'today' else 'tomorrow' end;
  select nullif(split_part(btrim(coalesce(i.display_name, '')), ' ', 1), '') into v_coach
    from instructors i where i.id = o.instructor_id;
  -- locations.address is jsonb: assembled by key, as the email footer does.
  select nullif(concat_ws(', ',
           nullif(l.address ->> 'line1', ''),
           nullif(l.address ->> 'line2', ''),
           nullif(l.address ->> 'city', ''),
           nullif(l.address ->> 'postal_code', ''),
           nullif(l.address ->> 'country', '')), '')
    into v_addr
    from locations l where l.id = o.location_id;
  v_cb := creator_cancel_by_run(b.id);
  -- Undecided: still flex, not committed, its cut-off ahead, and not yet at its
  -- minimum (the creator page already reads that as confirmed).
  select f.deadline_at into v_deadline from flex_deadline_for_run(o.id) f;
  return jsonb_build_object('class_name', o.name, 'time', v_time, 'date', v_date,
    'when_word', v_word,
    'with_coach', coalesce(' with ' || v_coach, ''),
    'address_line', coalesce(' The studio is at ' || v_addr || '.', ''),
    'confirm_line', case when v_deadline is not null and v_deadline > now()
                          and o.flex_reached_minimum_at is null
                         then ' We''ll confirm by ' || fmt_clock(v_deadline, v_tz, v_fmt) || ' on '
                              || to_char(v_deadline at time zone v_tz, 'FMDay FMDD FMMonth') || '.'
                         else '' end,
    'cancel_line', coalesce(creator_cancel_line_run(b.id), ''),
    'creator_url', member_portal_url(b.studio_id, '/creator'),
    'push_body', 'Your creator session is ' || v_word || ' at ' || v_time || '.'
                 || coalesce(' Cancel by ' || fmt_clock(v_cb, v_tz, v_fmt) || ' on '
                             || to_char(v_cb at time zone v_tz, 'FMDay FMDD FMMonth')
                             || ' if you cannot make it.', ''),
    'booking_id', b.id, 'occurrence_id', o.id);
end $$;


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
  -- Decision 134 (f): never for a creator session, which always decides on the
  -- campaign minimum at the flex cut-off.
  if v_booked < g.minimum and g.tier = 'flex'
     and g.cutoff_shape is distinct from 'late_flex'
     and o.creator_campaign_id is null then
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
      for r in select id, member_id from bookings
                where occurrence_id = p_occurrence_id
                  and status in ('booked','attended','no_show','pending_payment')
                  -- Decision 81b: do not tell an unpaid drop-in the flex class
                  -- is confirmed on the strength of their own unpaid seat.
                  and not (coalesce(bookings.payment_source = 'drop_in', false)
                           and not exists (select 1 from payments pmt
                                            where pmt.booking_id = bookings.id
                                              and pmt.status in ('succeeded','partially_refunded')))
      loop
        -- Decision 134 (j): a creator hears it in the creator email, with the cancel line.
        if o.creator_campaign_id is not null then
          perform queue_notification(o.studio_id, r.member_id, 'creator_session_confirmed',
            creator_confirmed_payload_run(r.id),
            'flex_member_confirmed:' || p_occurrence_id || ':' || r.member_id);
          continue;
        end if;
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

CREATE OR REPLACE FUNCTION public.deliver_notification(p_notification_id uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; v_transport text; v_ics text; n notifications%rowtype; v_tok text;
begin
  select * into n from notifications where id = p_notification_id;

  -- Decision 134 (j): the creator reminder is filled when it goes out, so "We'll
  -- confirm by" appears only while the session is still undecided.
  if n.template_key = 'creator_session_reminder' and nullif(n.payload ->> 'booking_id', '') is not null then
    update notifications
       set payload = payload || coalesce(creator_reminder_payload_run((n.payload ->> 'booking_id')::uuid), '{}'::jsonb)
     where id = p_notification_id
    returning * into n;
  end if;

  if n.template_key = 'campaign' and n.member_id is not null
     and not notification_wanted(n.member_id, 'campaign') then
    update notifications set status = 'cancelled' where id = p_notification_id;
    return null;
  end if;

  select * into r from render_notification(p_notification_id);

  -- Decision 80a fix: a token that could not be filled never reaches a member
  -- (render_notification stripped it); record it so we see it.
  if r.stripped is not null and array_length(r.stripped, 1) > 0 then
    foreach v_tok in array r.stripped loop
      insert into notification_render_warnings (notification_id, studio_id, template_key, token)
      values (p_notification_id, n.studio_id, n.template_key, v_tok);
    end loop;
  end if;

  if nullif(r.to_email, '') is null then
    raise exception 'notification % has no recipient address', p_notification_id
      using errcode = 'PT422',
            hint = 'Queued with no member, no staff user and no payload to_email.';
  end if;

  v_ics := notification_ics(p_notification_id);

  v_transport := notification_setting('transport');
  if v_transport = 'resend' then
    -- Decision 125 (4): a reply address added to the studio's own (comma list).
    return send_via_resend(r.to_email, r.from_name,
                           nullif(concat_ws(', ', nullif(r.reply_to, ''),
                                            nullif(n.payload ->> 'reply_to_extra', '')), ''),
                           r.subject, r.text_body, r.html_body, v_ics,
                           notification_envelope_domain(n.template_key));
  end if;
  raise exception 'unknown transport %', v_transport using errcode = 'PT501';
end $function$;

CREATE OR REPLACE FUNCTION public.tg_cancel_booking_notifications()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.status in ('cancelled','late_cancelled')
     and old.status is distinct from new.status then
    update notifications
       set status = 'cancelled'
     where status = 'scheduled'
       and dedupe_key in ('booking_confirmed:' || new.id, 'class_reminder:' || new.id);
    -- Decision 134 (j): the creator reminder's push goes with its email.
    update push_outbox
       set status = 'skipped', skip_reason = 'booking cancelled', done_at = now()
     where status = 'scheduled'
       and dedupe_key = 'class_reminder:' || new.id || ':push'
       and template_key = 'creator_session_reminder';
  end if;
  return new;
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
    'instructor_late_flex_on', 'instructor_late_flex_off',
    'instructor_late_flex_back_on', 'join_released',
    'auto_renew_reminder', 'auto_renew_failed', 'auto_renew_ended', 'auto_renew_invite',
    'creator_session_pending', 'creator_session_not_running',
    'creator_post_reminder', 'creator_insights_reminder', 'creator_post_received',
    'creator_insights_received', 'creator_fix_requested',
    'creator_winner', 'creator_not_selected', 'creator_prize_withdrawn',
    'creator_session_reminder', 'creator_session_confirmed']
$function$;

CREATE OR REPLACE FUNCTION public.creator_progress_run(p_applicant_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a creator_applicants%rowtype; c creator_campaigns%rowtype; v_tz text; v_today date;
  v_att timestamptz; v_session date; v_sel date; v_post_due date; v_ins_due date; v_post_day date;
  p creator_deliverables%rowtype; i creator_deliverables%rowtype; v_status text;
  v_live boolean; v_miss boolean; v_user uuid; v_noshow boolean;
  v_round date; v_win jsonb;
begin
  select * into a from creator_applicants where id = p_applicant_id;
  if not found then return null; end if;
  select * into c from creator_campaigns where id = a.campaign_id;
  select timezone into v_tz from studios where id = a.studio_id;
  v_today := (p_now at time zone v_tz)::date;
  select * into p from creator_deliverables where applicant_id = a.id and kind = 'post';
  select * into i from creator_deliverables where applicant_id = a.id and kind = 'insights';

  if a.member_id is not null then
    select max(o.starts_at) into v_att
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
     where b.member_id = a.member_id and b.status = 'attended';
  end if;

  if v_att is not null then
    v_session  := (v_att at time zone v_tz)::date;
    -- The round is the session's month; it closes on selection_day of the next.
    -- Decision 134 (c): a carried-over creator's round (and a winner's) instead.
    v_round    := coalesce(creator_round_of_run(a.id), date_trunc('month', v_session::timestamp)::date);
    v_sel      := (v_round + interval '1 month')::date
                  + (coalesce(c.selection_day, 5) - 1);
    v_post_due := v_session + coalesce(c.posting_days, 7);
    if p.first_submitted_at is not null then
      v_post_day := (p.first_submitted_at at time zone v_tz)::date;
      v_ins_due  := v_post_day + coalesce(c.insights_days, 7);
    end if;
  end if;

  -- Decision 134 (c): a winner's status comes from the prize and its visits.
  if a.decision = 'winner' then v_win := creator_prize_run(a.id, p_now); end if;

  v_status := case
    when a.decision = 'withdrawn' then 'withdrawn'
    when a.decision = 'not_selected' then 'not_selected'
    when a.decision = 'winner' then coalesce(v_win ->> 'status', 'winner')
    when v_att is not null then case
      when i.first_submitted_at is not null then 'insights_in'
      when p.first_submitted_at is not null then case
        when v_today > v_ins_due then 'overdue_insights'
        when v_today = v_post_day then 'posted'
        else 'insights_due' end
      when v_today > v_post_due then 'overdue_post'
      when v_today > v_session then 'post_due'
      else 'attended' end
    end;

  if v_status is null then
    if a.member_id is not null then
      select bool_or(b.status in ('booked', 'pending_payment', 'waitlisted')),
             bool_or(b.status in ('no_show', 'late_cancelled')),
             bool_or(b.status = 'no_show')
        into v_live, v_miss, v_noshow
        from bookings b
        join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = a.campaign_id
       where b.member_id = a.member_id;
      select user_id into v_user from members where id = a.member_id;
    end if;
    v_status := case
      when coalesce(v_live, false) then 'booked'
      -- Decision 134 (j): a no-show and a late cancel read apart; no-show wins.
      when coalesce(v_noshow, false) then 'no_show'
      when coalesce(v_miss, false) then 'late_cancelled'
      when v_user is not null then 'signed_in'
      when a.invited_at is not null then 'invited'
      else 'imported' end;
  end if;

  return jsonb_build_object(
    'status', v_status,
    'today', v_today,
    'session_day', v_session,
    'post_due', v_post_due,
    'post_day', v_post_day,
    'insights_due', v_ins_due,
    'selection_date', v_sel,
    'locked', coalesce(v_sel is not null and v_today >= v_sel, false),
    -- Decision 134 (c): the round, where it was carried from, the prize and visits.
    'round', v_round,
    'carried_from', case when a.decision is null and a.round_override is not null
                          and a.round_override = v_round then a.round_override_from end,
    'prize', v_win -> 'prize',
    'visits', coalesce(v_win -> 'visits', '[]'::jsonb),
    'deliverables', to_jsonb(coalesce(c.deliverables, array['reel','feed_post'])),
    'post', case when p.id is null then null else
      jsonb_build_object('id', p.id, 'reel_url', p.reel_url, 'post_url', p.post_url,
        'first_submitted_at', p.first_submitted_at, 'updated_at', p.updated_at,
        'fix_note', p.fix_note, 'fix_requested_at', p.fix_requested_at,
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = p.id)) end,
    'insights', case when i.id is null then null else
      jsonb_build_object('id', i.id, 'views', i.views, 'reach', i.reach, 'likes', i.likes,
        'saves', i.saves, 'shares', i.shares,
        'first_submitted_at', i.first_submitted_at, 'updated_at', i.updated_at,
        'fix_note', i.fix_note, 'fix_requested_at', i.fix_requested_at,
        'uploads', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'kind', u.kind,
                       'path', u.storage_path, 'bytes', u.bytes) order by u.uploaded_at, u.id), '[]'::jsonb)
                      from creator_uploads u where u.deliverable_id = i.id)) end);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_upsell_run(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m members%rowtype; ss studio_settings%rowtype; mp membership_plans%rowtype;
begin
  -- Decision 134 (f): "Loved your class?" Only for a creator-only account
  -- (creator or prize shell) that has attended a creator session; only for a
  -- plan on sale online that this creator would not be refused.
  select * into m from members where id = p_member_id and deleted_at is null;
  if not found then return null; end if;
  if member_creator_shell_run(m.id) = 'member' then return null; end if;
  -- Decision 134 (j): also after a late cancel or a no-show on a creator session.
  if not exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                  where b.member_id = m.id and b.status in ('attended', 'late_cancelled', 'no_show')
                    and o.creator_campaign_id is not null) then
    return null;
  end if;
  select * into ss from studio_settings where studio_id = m.studio_id;
  select * into mp from membership_plans
   where id = coalesce(ss.creator_upsell_plan_id, ss.intro_offer_plan_id) and studio_id = m.studio_id;
  if mp.id is null or mp.status <> 'active' or mp.visibility <> 'public'
     or mp.type not in ('class_pack', 'drop_in', 'trial', 'recurring', 'group') then
    return null;
  end if;
  -- The buy page takes payment online (Xendit), as plan_buy_begin requires.
  if not exists (select 1 from studio_payment_providers where studio_id = m.studio_id and provider = 'xendit') then
    return null;
  end if;
  if plan_sale_refusal_run(mp.id) is not null then return null; end if;
  if mp.max_active_members is not null and coalesce(ss.seat_caps_enabled, false)
     and plan_seats_taken(mp.id) >= mp.max_active_members then
    return null;
  end if;
  -- The trial-once rule (xendit_begin_purchase, plan_guest_intro_ok).
  if mp.type = 'trial' and exists (
       select 1 from memberships ms join membership_plans mp2 on mp2.id = ms.plan_id
        where ms.member_id = m.id and ms.studio_id = m.studio_id and mp2.type = 'trial') then
    return null;
  end if;
  return jsonb_build_object('plan_id', mp.id, 'name', mp.name,
                            'credits', mp.credits, 'validity_days', mp.validity_days,
                            -- Decision 134 (j): never came, so no "Loved your class?".
                            'missed', not exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                                                   where b.member_id = m.id and b.status = 'attended'
                                                     and o.creator_campaign_id is not null));
end $function$;

CREATE OR REPLACE FUNCTION public.creator_home_run(p_studio_id uuid, p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m members%rowtype; v_tz text; v_tf text; v_today date; v_this date; v_next date;
  v_set studio_settings%rowtype; out jsonb; v_waiver boolean;
begin
  -- Decision 134 (f): the body of creator_home, for one member, so the staff
  -- preview reads exactly what the creator sees. Internal; callers guard.
  select * into m from members
   where studio_id = p_studio_id and id = p_member_id and deleted_at is null limit 1;
  if not found then return jsonb_build_object('campaigns', '[]'::jsonb); end if;
  select timezone into v_tz from studios where id = p_studio_id;
  select * into v_set from studio_settings where studio_id = p_studio_id;
  v_tf := coalesce(v_set.time_format, '12h');
  v_today := studio_today(p_studio_id);
  v_this := date_trunc('month', v_today::timestamp)::date;
  v_next := (v_this + interval '1 month')::date;
  v_waiver := coalesce(v_set.require_waiver, false) and m.waiver_signed_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'applicant_id', a.id,
    'campaign_id', c.id,
    'campaign_name', c.name,
    'status', c.status,
    'rights', c.rights_text,
    'follower_count', a.follower_count,
    'posting_days', coalesce(c.posting_days, 7),
    'insights_days', coalesce(c.insights_days, 7),
    'selection_day', coalesce(c.selection_day, 5),
    'deliverables', to_jsonb(c.deliverables),
    'credits_left', coalesce((select ms.credits_remaining from memberships ms
                               where ms.id = a.tryout_membership_id and ms.status in ('active', 'trialing')
                                 and (ms.expires_on is null or ms.expires_on >= v_today)), 0),
    'decision', a.decision,
    -- Decision 134 (b): status, due days, the lock and what is in.
    'progress', creator_progress_run(a.id, now()),
    'rounds', (select jsonb_agg(jsonb_build_object(
                  'month', rm.month,
                  'cap', coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = rm.month), c.monthly_cap, 24),
                  'taken', creator_round_taken_run(c.id, rm.month),
                  'opens_on', (rm.month - interval '1 month')::date) order by rm.month)
                 from (values (v_this), (v_next), ((v_next + interval '1 month')::date)) rm(month)),
    'sessions', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', o.id, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
                    'name', coalesce(o.name, ct.name),
                    'instructor', i.display_name,
                    'seats_left', greatest(o.capacity - o.booked_count, 0),
                    'month', date_trunc('month', o.starts_at at time zone v_tz)::date) order by o.starts_at), '[]'::jsonb)
                   from class_occurrences o
                   left join class_types ct on ct.id = o.class_type_id
                   left join instructors i on i.id = o.instructor_id
                  where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > now()
                    and date_trunc('month', o.starts_at at time zone v_tz)::date in (v_this, v_next)),
    'booking', (select jsonb_build_object('id', b.id, 'occurrence_id', o.id, 'status', b.status,
                                          'starts_at', o.starts_at, 'ends_at', o.ends_at,
                                          'name', coalesce(o.name, ct.name),
                                          -- Decision 134 (j): the last moment to cancel and get the class back.
                                          'cancel_by', creator_cancel_by_run(b.id),
                                          -- Decision 134 (a): confirmed, or how many more it waits for
                                          -- (the minimum less the paid seats, the member chip's count).
                                          'confirmed', (o.status = 'scheduled' and (o.committed_at is not null
                                                        or o.flex_reached_minimum_at is not null)),
                                          'waiting_for', case
                                            when o.status = 'scheduled' and o.committed_at is null
                                             and o.flex_reached_minimum_at is null and o.held_open_until is null
                                             and coalesce(o.flex, false)
                                            then greatest(coalesce(o.minimum_bookings, 1)
                                                          - coalesce(occurrence_paid_count_run(o.id), 0), 0) end)
                  from bookings b
                  join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = c.id
                  left join class_types ct on ct.id = o.class_type_id
                 where b.member_id = m.id and b.status <> 'cancelled'
                 order by (b.status in ('booked', 'pending_payment', 'waitlisted')) desc, o.starts_at desc
                 limit 1)
  ) order by a.invited_at desc), '[]'::jsonb) into out
    from creator_applicants a
    join creator_campaigns c on c.id = a.campaign_id
   where a.member_id = m.id and a.invited_at is not null and c.status in ('open', 'paused')
     and coalesce(a.decision, '') <> 'withdrawn';

  return jsonb_build_object('campaigns', out, 'timezone', v_tz, 'time_format', v_tf,
                            'today', v_today, 'first_name', m.first_name,
                            'member_id', m.id, 'waiver_needed', v_waiver,
                            -- Decision 134 (f): the Intro Offer card, or null.
                            'upsell', creator_upsell_run(m.id));
end $function$;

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
  -- Decision 80 (g): the creator emails' sample values.
  cc creator_campaigns%rowtype; v_cthis date; v_cnext date; v_csel date; v_cday date;
  v_csess timestamptz; v_cline text; v_cnote text; v_creator jsonb;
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

  -- Decision 80 (g): every token the eleven creator emails use, from the
  -- studio's open campaign when there is one (worked out the way creator_invite
  -- and creator_confirm_winners do), plain placeholders otherwise. Merged FIRST,
  -- so a key the other templates already fill (month, time, book_url) keeps
  -- its existing value.
  select * into cc from creator_campaigns
   where studio_id = p_studio_id and status = 'open' order by created_at desc limit 1;
  v_cday  := studio_today(p_studio_id);
  v_cthis := date_trunc('month', v_cday::timestamp)::date;
  v_cnext := (v_cthis + interval '1 month')::date;
  v_csel  := v_cnext + (coalesce(cc.selection_day, 5) - 1);
  v_csess := ((v_cday + 3) + time '10:00') at time zone v_tz;
  v_cline := case when cc.id is not null then creator_not_selected_line_run(cc.id) end;
  v_cnote := E'Could you add the feed post link too? The Reel link is in already.\n\nThank you!';
  v_creator := jsonb_build_object(
    'campaign_name', coalesce(cc.name, 'Creator Collab'),
    'cap', coalesce(cc.monthly_cap, 24)::text,
    'winners', coalesce(cc.winners_per_round, 3)::text,
    'posting_days', coalesce(cc.posting_days, 7)::text,
    'prize_classes', coalesce(cc.prize_classes, 10)::text,
    'prize_validity_days', coalesce(cc.prize_validity_days, 30)::text,
    'rights', coalesce(nullif(cc.rights_text, ''),
      'Your posts carry Instagram''s paid partnership or collab label. ' || s.name
      || ' may reshare them with credit to you. Your insights are used only to score your entry and are never published.'),
    'invite_url', member_portal_url(p_studio_id, '/creator/sample'),
    -- Decision 134 (g): the new-person line (the sign-in paragraph) as the sample.
    'account_line', 'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed. You can set a password afterwards so you never need the link again.',
    'creator_url', member_portal_url(p_studio_id, '/creator'),
    'book_url', member_portal_url(p_studio_id, '/book'),
    'month', to_char(v_cthis, 'FMMonth'),
    'next_month', to_char(v_cnext, 'FMMonth'),
    'round_month', to_char(v_cthis, 'FMMonth'),
    'selection_date', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'selection_day', to_char(make_date(2000, 1, coalesce(cc.selection_day, 5)), 'FMDDth'),
    'next_selection', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'date', to_char(v_csess at time zone v_tz, 'FMDay FMDD FMMonth'),
    'cutoff', fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
              || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth'),
    'due_when', 'on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due', to_char(v_cday + 7, 'FMDay FMDD FMMonth'),
    'deliverables_line', creator_deliverables_line(coalesce(cc.deliverables, array['reel', 'feed_post'])),
    'step_name', 'post',
    'fix_note_text', v_cnote,
    'fix_note_html', message_paragraphs_html(v_cnote),
    'not_selected_line', case when v_cline is null then '' else v_cline || E'\n\n' end,
    'not_selected_html', case when v_cline is null then '' else '<p>' || v_cline || '</p>' end,
    'valid_until', to_char(v_cday + coalesce(cc.prize_validity_days, 30), 'FMDay FMDD FMMonth'),
    'note_text', 'The Reels for your last two visits did not come in, so we have ended the prize early.',
    -- Decision 134 (j): the creator reminder and confirmation sample tokens.
    'when_word', 'tomorrow',
    'with_coach', coalesce(' with ' || (select nullif(split_part(btrim(i.display_name), ' ', 1), '')
                                          from instructors i where i.studio_id = p_studio_id and i.status = 'active'
                                         order by i.display_name limit 1), ''),
    'address_line', '',
    'confirm_line', ' We''ll confirm by ' || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth') || '.',
    'cancel_line', 'Cancel by ' || fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
                   || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                   || ' on your creator page if you cannot make it. After that, or if you do not come, '
                   || 'your free creator class is used and cannot be rebooked.');

  return v_creator || jsonb_build_object(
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
  || jsonb_build_object('group_line', '', 'group_html', '')
  -- Decision 125 and 123 (b): the website message and the alarm sample tokens.
  || jsonb_build_object(
    'email', 'mari@example.com', 'phone', '+63 917 123 4567',
    'page_url', 'https://www.example.com/schedule',
    'problem', 'it took 3.1 seconds to load', 'since', '9:30 AM');
end $function$;


-- =============================================================================
-- Templates: the two new creator emails (default wording)
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_session_reminder', 'Your creator session is {when_word} at {time}',
'Hi {first_name},

Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}

{cancel_line}

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}</p><p>{cancel_line}</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (j). 24 hours before a creator session, instead of the class reminder; the cancel line, and "We''ll confirm by" while the session is undecided.'),
('creator_session_confirmed', 'Your creator session on {date} is confirmed',
'Hi {first_name},

Good news, your creator session at {time} on {date}{with_coach} is going ahead.

{cancel_line}

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Good news, your creator session at {time} on {date}{with_coach} is going ahead.</p><p>{cancel_line}</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (j). When a creator session fills, or a creator books one already confirmed; carries the cancel line.')
on conflict (key) do nothing;

-- The default pending email gains the cancel line (Decision 134 (j)).
update notification_templates
   set text_body = replace(text_body, E'\n\nYour creator page: {creator_url}', E'\n\n{cancel_line}\n\nYour creator page: {creator_url}'),
       html_body = replace(html_body, '<p>Your creator page:', '<p>{cancel_line}</p><p>Your creator page:')
 where key = 'creator_session_pending' and text_body not like '%{cancel_line}%';
update notification_templates
   set html_body = replace(html_body, '<p><a href="{creator_url}">', '<p>{cancel_line}</p><p><a href="{creator_url}">')
 where key = 'creator_session_pending' and html_body not like '%{cancel_line}%';

-- Reform's two new emails in RPC voice (the composer's markup, its plain text, its HTML).
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body_text, v.body_html
  from studios s
 cross join (values
  ('creator_session_reminder', '{first_name}, your creator session is {when_word} at {time}',
'Hi {first_name},

Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}

Bring water and your grip socks, and come 10 minutes early to settle in.

{cancel_line}

[Open my creator page]({creator_url}){button}

See you at the reformer!🎀

RPC Studio',
'Hi {first_name},

Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}

Bring water and your grip socks, and come 10 minutes early to settle in.

{cancel_line}

Open my creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}</p>
<p>Bring water and your grip socks, and come 10 minutes early to settle in.</p>
<p>{cancel_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{creator_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my creator page</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('creator_session_confirmed', '{first_name}, your creator session on {date} is confirmed',
'Hi {first_name},

Good news, your creator session at {time} on {date}{with_coach} is going ahead.

{cancel_line}

[Open my creator page]({creator_url}){button}

See you at the reformer!🎀

RPC Studio',
'Hi {first_name},

Good news, your creator session at {time} on {date}{with_coach} is going ahead.

{cancel_line}

Open my creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Good news, your creator session at {time} on {date}{with_coach} is going ahead.</p>
<p>{cancel_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{creator_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my creator page</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
 ) v(key, subject, body, body_text, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- Reform's pending email keeps the studio's own words; the cancel line goes in
-- after its "straight away." paragraph, in all three parts.
update notification_templates_overrides o
   set body      = replace(o.body, 'pick another session straight away.', E'pick another session straight away.\n\n{cancel_line}'),
       body_text = replace(o.body_text, 'pick another session straight away.', E'pick another session straight away.\n\n{cancel_line}'),
       body_html = replace(o.body_html, 'pick another session straight away.</p>', E'pick another session straight away.</p>\n<p>{cancel_line}</p>'),
       updated_at = now()
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective' and o.key = 'creator_session_pending'
   and coalesce(o.body, '') not like '%{cancel_line}%';

-- =============================================================================
-- The generic reminders already scheduled for live creator bookings become
-- the creator reminder, 24 hours before (kept at their time when that passed).
-- =============================================================================
update notifications n
   set template_key  = 'creator_session_reminder',
       payload       = coalesce(creator_reminder_payload_run(b.id), n.payload),
       scheduled_for = case when o.starts_at - interval '24 hours' > now()
                            then o.starts_at - interval '24 hours' else n.scheduled_for end
  from bookings b
  join class_occurrences o on o.id = b.occurrence_id
 where n.dedupe_key = 'class_reminder:' || b.id
   and n.template_key = 'class_reminder' and n.status = 'scheduled'
   and b.status in ('booked', 'pending_payment')
   and o.creator_campaign_id is not null;
update push_outbox p
   set template_key  = 'creator_session_reminder',
       payload       = p.payload || jsonb_build_object('push_body', creator_reminder_payload_run(b.id) ->> 'push_body'),
       scheduled_for = case when o.starts_at - interval '24 hours' > now()
                            then o.starts_at - interval '24 hours' else p.scheduled_for end
  from bookings b
  join class_occurrences o on o.id = b.occurrence_id
 where p.dedupe_key = 'class_reminder:' || b.id || ':push'
   and p.template_key = 'class_reminder' and p.status = 'scheduled'
   and b.status in ('booked', 'pending_payment')
   and o.creator_campaign_id is not null;

-- =============================================================================
-- Grants: the four new functions are internal. Revoked by OID from every client role.
-- =============================================================================
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('creator_cancel_by_run', 'creator_cancel_line_run',
                                'creator_confirmed_payload_run', 'creator_reminder_payload_run') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 4 then raise exception 'expected 4 new functions, matched %', n; end if;
end $$;

do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('creator_cancel_by_run', 'creator_cancel_line_run', 'creator_confirmed_payload_run',
                       'creator_reminder_payload_run', 'creator_progress_run', 'creator_upsell_run',
                       'creator_home_run', 'queue_booking_notifications', 'deliver_notification', 'push_templates',
                       'template_sample_context')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
