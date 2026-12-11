-- creates: set_creator_session(uuid, uuid, boolean)
-- re-issues: flex_emptied_run(uuid), cancel_occurrences_for_period_run(uuid, text, cancellation_cause, text), tg_notify_committed_cancel()
--
-- 412, Decision 134 (k) and Decision 101 (c).
--
-- 134 (k): a creator session switched off is decided again. On 11 Dec 2026 a
-- creator session cancelled at its cut-off was restored (committed, pinned,
-- pay line written), its booking removed, then the creator session switched
-- off. The tier went back to flex; the committed mark, the reached-minimum mark
-- and the pay line stayed, and nothing looked at the class again.
-- set_creator_session's switch-off now decides it in the same transaction:
--   * flex once switched off, no live booking, flex cut-off passed: cancelled
--     through flex_emptied_run (minimum not met, marks cleared, pay 0, the
--     coach told as today), and only with p_confirm; without it the function
--     changes nothing and returns {ok:false, reason:'confirm_cancel'};
--   * the cut-off not passed: committed and reached-minimum marks cleared, the
--     held pay line removed, an ordinary undecided flex class;
--   * back on core or always, or with a live booking: state kept.
-- The new parameter changes the signature, so the old function is dropped and
-- the grants it held (authenticated, service_role) are re-applied by OID.
--
-- 101 (c): the two coach cancellation senders that left the time out put it in
-- {when} ("Friday 11 December 2026, 7:00 PM", the studio's clock setting), and
-- the "a member cancelled, but it still runs" coach notice writes its time
-- through fmt_clock. No template or override is edited. Bodies are otherwise
-- byte-faithful from the newest definitions; create or replace keeps each ACL.
--
-- Nothing is queued, sent, resent or backfilled by this migration.

drop function if exists public.set_creator_session(uuid, uuid);

CREATE OR REPLACE FUNCTION public.set_creator_session(p_occurrence_id uuid, p_campaign_id uuid, p_confirm boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; c creator_campaigns%rowtype;
        st studio_settings%rowtype; v_cut timestamptz; v_min int;
        o2 class_occurrences%rowtype; v_tier guarantee_tier; v_res jsonb; v_decided text;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'No such class.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'Only owners and managers make a class a creator session.' using errcode = 'PT403';
  end if;
  if p_campaign_id is not null then
    select * into c from creator_campaigns where id = p_campaign_id and studio_id = o.studio_id;
    if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
    if c.status = 'closed' then raise exception 'That campaign is closed.' using errcode = 'PT409'; end if;
    if coalesce(o.is_private, false) then
      raise exception 'A private session cannot be a creator session.' using errcode = 'PT409';
    end if;
    if o.status <> 'scheduled' or o.starts_at <= now() then
      raise exception 'Only a class still to come can be a creator session.' using errcode = 'PT409';
    end if;
    if o.creator_campaign_id is distinct from p_campaign_id
       and exists (select 1 from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled') then
      raise exception 'This class has bookings. A creator session must start empty.' using errcode = 'PT409';
    end if;
    -- Decision 134 (a): a creator session runs as a flex class.
    if o.creator_campaign_id is null then
      select * into st from studio_settings where studio_id = o.studio_id;
      if not coalesce(st.flex_enabled, false) then
        raise exception 'Creator sessions run as flex classes. Turn on Flex classes in Settings first.' using errcode = 'PT409';
      end if;
      if o.committed_at is not null then
        raise exception 'This class is already decided at its cut-off.' using errcode = 'PT409';
      end if;
    end if;
    update class_occurrences set creator_campaign_id = p_campaign_id, hidden_from_members = true, updated_at = now()
     where id = o.id;
    if o.creator_campaign_id is distinct from p_campaign_id then
      v_min := coalesce(c.creator_min_bookings, 2);
      update class_occurrences
         set creator_tier_saved = coalesce(creator_tier_saved,
               jsonb_build_object('flex', flex, 'minimum_bookings', minimum_bookings,
                                  'guarantee_tier', guarantee_tier)),
             flex = true, guarantee_tier = 'flex'::guarantee_tier, minimum_bookings = v_min,
             flex_reached_minimum_at = null, core_reached_minimum_at = null
       where id = o.id;
      -- Decision 21 (e): latch again only if paid seats already meet the minimum.
      if coalesce(occurrence_paid_count_run(o.id), 0) >= v_min then
        update class_occurrences set flex_reached_minimum_at = now() where id = o.id;
      end if;
      if o.creator_campaign_id is null then
        select g.cutoff_at into v_cut from occurrence_guarantee_run(o.id) g;
        if v_cut is not null and v_cut <= now() then
          raise exception 'Too late for this one: its flex cut-off has passed.' using errcode = 'PT409';
        end if;
      end if;
    end if;
  else
    if o.creator_campaign_id is null then
      return jsonb_build_object('ok', true, 'creator_campaign_id', null);
    end if;
    if exists (select 1 from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled') then
      raise exception 'Creators are booked on this class. It stays a creator session while they are.' using errcode = 'PT409';
    end if;
    begin
    update class_occurrences set creator_campaign_id = null,
           hidden_from_members = coalesce(is_private, false), updated_at = now()
     where id = o.id;
    -- Decision 134 (a): switching back restores the class's own tier and minimum.
    update class_occurrences
       set flex = coalesce((creator_tier_saved ->> 'flex')::boolean, flex),
           minimum_bookings = nullif(creator_tier_saved ->> 'minimum_bookings', '')::int,
           guarantee_tier = nullif(creator_tier_saved ->> 'guarantee_tier', '')::guarantee_tier,
           creator_tier_saved = null,
           flex_reached_minimum_at = case when committed_at is null then null else flex_reached_minimum_at end,
           core_reached_minimum_at = case when committed_at is null then null else core_reached_minimum_at end
     where id = o.id and creator_tier_saved is not null;

    -- Decision 134 (k): a creator session switched off is decided again. Only a
    -- committed class that is flex once switched off and has no live booking;
    -- a class back on core or always keeps its state, and so does one with a
    -- live booking.
    select * into o2 from class_occurrences where id = o.id;
    if o2.status = 'scheduled' and o2.committed_at is not null and o2.starts_at > now()
       and not exists (select 1 from bookings b where b.occurrence_id = o.id
                        and b.status in ('booked','attended','pending_payment')) then
      select g.tier, g.cutoff_at into v_tier, v_cut from occurrence_guarantee_run(o.id) g;
      if coalesce(v_tier = 'flex', false) then
        if v_cut is not null and v_cut <= now() then
          -- Past the flex cut-off: it is cancelled now, and never silently.
          if not coalesce(p_confirm, false) then
            raise exception 'confirm_cancel' using errcode = 'PTW34';
          end if;
          v_res := flex_emptied_run(o.id);
          if coalesce((v_res ->> 'cancelled')::boolean, false) then v_decided := 'cancelled'; end if;
        else
          -- Before the cut-off: an ordinary undecided flex class again. The held
          -- pay line the restore wrote goes with the committed mark.
          delete from instructor_pay_records ipr
           where ipr.occurrence_id = o.id and ipr.type = 'class'
             and exists (select 1 from pay_periods pp where pp.id = ipr.period_id and pp.status = 'open');
          update class_occurrences
             set committed_at = null, flex_reached_minimum_at = null, core_reached_minimum_at = null,
                 booked_at_cutoff = null, updated_at = now()
           where id = o.id;
          v_decided := 'undecided';
        end if;
      end if;
    end if;
    exception when sqlstate 'PTW34' then
      return jsonb_build_object('ok', false, 'reason', 'confirm_cancel', 'occurrence_id', o.id);
    end;
  end if;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'occurrence.creator_session', 'class_occurrences', o.id,
          jsonb_build_object('creator_campaign_id', o.creator_campaign_id),
          jsonb_build_object('creator_campaign_id', p_campaign_id)
            || case when v_decided is not null then jsonb_build_object('decided', v_decided) else '{}'::jsonb end);
  return jsonb_build_object('ok', true, 'creator_campaign_id', p_campaign_id)
         || case when v_decided is not null then jsonb_build_object('decided', v_decided) else '{}'::jsonb end;
end $function$;

CREATE OR REPLACE FUNCTION public.flex_emptied_run(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o class_occurrences%rowtype; v_tz text; v_fmt text; v_date date; v_rec instructor_pay_records%rowtype;
  c jsonb; v_iu uuid; v_n int := 0; v_told text := 'none';
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found or o.status <> 'scheduled' or o.committed_at is null or o.starts_at <= now() then
    return jsonb_build_object('ok', true, 'skipped', 'not a confirmed future class');
  end if;
  if exists (select 1 from bookings where occurrence_id = p_occurrence_id
               and status in ('booked','attended','pending_payment')) then
    return jsonb_build_object('ok', true, 'skipped', 'still has a live booking');
  end if;
  select timezone into v_tz from studios where id = o.studio_id;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = o.studio_id;
  v_date := (o.starts_at at time zone v_tz)::date;

  -- The class is off. The pay trigger stands aside (it would call the guarded
  -- record_class_pay in a member's own session); the pay line is set below.
  perform set_config('studiior.pay_resolve', '1', true);
  update class_occurrences
     set committed_at = null, flex_reached_minimum_at = null, core_reached_minimum_at = null,
         booked_at_cutoff = 0, status = 'cancelled', cancelled_at = now(),
         cancellation_reason = 'Every booking was cancelled after the cut-off',
         cancellation_cause = 'unmet_minimum', updated_at = now()
   where id = p_occurrence_id;
  perform set_config('studiior.pay_resolve', '', true);

  -- Anybody still waiting has nothing to wait for.
  perform set_config('studiior.releasing', '1', true);
  update bookings set status = 'cancelled', cancelled_at = now(), updated_at = now()
   where occurrence_id = p_occurrence_id and status = 'waitlisted';
  perform set_config('studiior.releasing', '', true);

  -- 75 (l): a flex class that confirmed and then lost every booking pays ₱0.
  select * into v_rec from instructor_pay_records
   where occurrence_id = p_occurrence_id and type = 'class';
  if found then
    c := compute_class_pay_run(p_occurrence_id);
    if (c ->> 'ok')::boolean and (c ->> 'amount_cents')::int <> v_rec.amount_cents then
      update instructor_pay_records
         set amount_cents = (c ->> 'amount_cents')::int,
             basis = (c -> 'basis') || jsonb_build_object('flex_emptied', true),
             confirmed_at = coalesce(confirmed_at, now()),
             confirm_method = coalesce(confirm_method, 'auto')
       where id = v_rec.id;
      insert into audit_logs (studio_id, action, entity_table, entity_id, before, after)
      values (o.studio_id, 'pay.line_corrected', 'instructor_pay_records', v_rec.id,
              jsonb_build_object('amount_cents', v_rec.amount_cents, 'occurrence_id', p_occurrence_id),
              jsonb_build_object('amount_cents', (c ->> 'amount_cents')::int, 'occurrence_id', p_occurrence_id,
                                 'note', 'Flex class lost every booking after the cut-off (Decision 21 (f)).'));
    end if;
  end if;

  -- The coach is told once: the day's pending digest is refreshed, else one notice.
  v_iu := instructor_user_id(o.instructor_id);
  if v_iu is not null then
    update notifications
       set payload = payload || instructor_digest_block(o.studio_id, o.instructor_id, v_date)
     where dedupe_key = 'instructor_digest:' || o.instructor_id || ':' || v_date
       and template_key = 'instructor_daily_digest' and status = 'scheduled';
    get diagnostics v_n = row_count;
    if v_n > 0 then
      v_told := 'digest';
    else
      perform queue_shift_notice(o.studio_id, v_iu, 'instructor_class_cancelled',
        jsonb_build_object('class_name', o.name,
          -- Decision 101 (c): the time with the date, in the studio's clock.
          'when', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY') || ', '
                  || fmt_clock(o.starts_at, v_tz, coalesce(v_fmt, '24h')),
          'reason', 'lost every booking after the cut-off',
          'occurrence_id', p_occurrence_id),
        'instructor_class_cancelled:' || p_occurrence_id);
      v_told := 'notice';
    end if;
  end if;

  insert into audit_logs (studio_id, action, entity_table, entity_id, after)
  values (o.studio_id, 'occurrence.flex_emptied', 'class_occurrences', p_occurrence_id,
          jsonb_build_object('cause', 'unmet_minimum', 'coach_told', v_told));
  return jsonb_build_object('ok', true, 'cancelled', true, 'coach_told', v_told);
end $function$;

CREATE OR REPLACE FUNCTION public.cancel_occurrences_for_period_run(p_occurrence_id uuid, p_scope text DEFAULT 'one'::text, p_cause cancellation_cause DEFAULT 'no_instructor'::cancellation_cause, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o class_occurrences%rowtype; v_tz text; v_series uuid;
  v_month_start date; v_from_date date; v_dow double precision; v_tod int;
  rec record; v_res jsonb; v_cancelled int := 0; v_skipped jsonb := '[]'::jsonb;
  v_members int := 0; v_when text; v_targets uuid[] := '{}'; tid uuid;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if p_scope not in ('one','month') then
    raise exception 'scope must be one or month' using errcode = 'PT422';
  end if;
  -- Staff may only choose these three. unmet_minimum is the flex sweep's own
  -- cause (Decision 21); closure is Decision 44's. Neither is reachable here.
  if p_cause not in ('no_instructor','studio_fault','force_majeure') then
    raise exception 'cause must be no_instructor, studio_fault or force_majeure'
      using errcode = 'PT422';
  end if;
  -- no_instructor is for the class nobody can teach. On a class that HAS one,
  -- the studio means something else (studio_fault / force_majeure).
  if p_cause = 'no_instructor' and o.instructor_id is not null then
    raise exception 'This class has an instructor — choose a different reason.'
      using errcode = 'PT422';
  end if;

  select timezone into v_tz from studios where id = o.studio_id;
  v_series      := o.series_id;
  v_from_date   := (o.starts_at at time zone v_tz)::date;
  v_month_start := date_trunc('month', o.starts_at at time zone v_tz)::date;
  v_dow         := extract(dow from o.starts_at at time zone v_tz);
  v_tod         := (extract(hour from o.starts_at at time zone v_tz) * 60
                    + extract(minute from o.starts_at at time zone v_tz))::int;

  -- Pass 1: resolve the target set (same series, same weekday, same time-of-day,
  -- same month, this one forward), applying the per-occurrence no_instructor skip.
  for rec in
    select t.id, t.starts_at, t.instructor_id
      from class_occurrences t
     where t.status = 'scheduled'
       and (
            (p_scope = 'one' and t.id = o.id)
         or (p_scope = 'month' and v_series is null and t.id = o.id)
         or (p_scope = 'month' and v_series is not null and t.series_id = v_series
              and (t.starts_at at time zone v_tz)::date >= v_from_date
              and date_trunc('month', t.starts_at at time zone v_tz)::date = v_month_start
              and extract(dow from t.starts_at at time zone v_tz) = v_dow
              and (extract(hour from t.starts_at at time zone v_tz) * 60
                   + extract(minute from t.starts_at at time zone v_tz))::int = v_tod)
       )
     order by t.starts_at
  loop
    v_when := to_char(rec.starts_at at time zone v_tz, 'FMDy FMDD FMMon HH24:MI');
    if p_cause = 'no_instructor' and rec.instructor_id is not null then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object(
        'occurrence_id', rec.id, 'when', v_when, 'reason', 'has an instructor'));
    else
      v_targets := v_targets || rec.id;
    end if;
  end loop;

  -- The members who will be told: distinct across the target set, counted
  -- before cancelling (cancel_booking changes their status).
  select count(distinct b.member_id) into v_members
    from bookings b
   where b.occurrence_id = any(v_targets)
     and b.status in ('booked','waitlisted','pending_payment');

  -- Pass 2: cancel each through the existing §3.2 path, one savepoint apiece so
  -- a single failure never aborts the batch. cancel_occurrence tells the booked
  -- members; the ASSIGNED instructor (Decision 47: "the instructor, if any, is
  -- told") is told here — queue_shift_notice returns null for a no-login
  -- instructor, so it never implies a message that was not sent.
  declare o2 class_occurrences%rowtype; v_iu uuid; v_fmt text;
  begin
    -- Decision 101 (c): the coach notice names the time in the studio's clock.
    select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = o.studio_id;
    foreach tid in array v_targets loop
      select * into o2 from class_occurrences where id = tid;
      v_when := to_char(o2.starts_at at time zone v_tz, 'FMDy FMDD FMMon HH24:MI');
      begin
        v_res := cancel_occurrence(tid, p_reason, p_cause);
        if coalesce((v_res ->> 'ok')::boolean, false)
           and not coalesce((v_res ->> 'already_cancelled')::boolean, false) then
          v_cancelled := v_cancelled + 1;
          if o2.instructor_id is not null then
            v_iu := instructor_user_id(o2.instructor_id);
            if v_iu is not null then
              perform queue_shift_notice(o2.studio_id, v_iu, 'instructor_class_cancelled',
                jsonb_build_object('class_name', o2.name,
                  'when', to_char(o2.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY') || ', '
                          || fmt_clock(o2.starts_at, v_tz, coalesce(v_fmt, '24h')),
                  'reason', 'cancelled by the studio',
                  'occurrence_id', tid),
                'instructor_class_cancelled:' || tid);
            end if;
          end if;
        else
          v_skipped := v_skipped || jsonb_build_array(jsonb_build_object(
            'occurrence_id', tid, 'when', v_when,
            'reason', coalesce(v_res ->> 'reason', 'already cancelled')));
        end if;
      exception when others then
        v_skipped := v_skipped || jsonb_build_array(jsonb_build_object(
          'occurrence_id', tid, 'when', v_when, 'reason', sqlerrm));
      end;
    end loop;
  end;

  -- One batch-level audit row (cancel_occurrence writes its own per occurrence).
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(), 'occurrences.cancelled_period', 'class_occurrences',
          p_occurrence_id, jsonb_build_object('scope', p_scope, 'cause', p_cause,
            'reason', p_reason, 'cancelled', v_cancelled,
            'members_affected', v_members, 'skipped', v_skipped));

  return jsonb_build_object('ok', true, 'cancelled', v_cancelled,
    'skipped', v_skipped, 'members_affected', v_members);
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

-- Grants. set_creator_session was dropped, so it is born with the default
-- grants: closed by OID, then exactly what it held (authenticated,
-- service_role). The three re-issues keep their ACLs (postgres and
-- service_role only); asserted here.
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = 'set_creator_session' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to authenticated, service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'Decision 134 (k): expected 1 set_creator_session, found %', n; end if;
  if has_function_privilege('anon', 'set_creator_session(uuid, uuid, boolean)', 'execute') then
    raise exception 'Decision 134 (k): set_creator_session is open to anon';
  end if;
  for r in select p.oid::regprocedure as sig, p.oid from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('flex_emptied_run', 'cancel_occurrences_for_period_run', 'tg_notify_committed_cancel') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    if has_function_privilege('anon', r.oid, 'execute') or has_function_privilege('authenticated', r.oid, 'execute') then
      raise exception 'Decision 101 (c): % is open to a client role', r.sig;
    end if;
  end loop;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'Decision 134 (k): anon surface is %, expected 16', n; end if;
end $$;
