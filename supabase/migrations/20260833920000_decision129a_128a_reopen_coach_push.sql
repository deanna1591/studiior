-- re-issues: my_push_state(text), push_templates()
-- creates: late_flex_back_on_run(uuid, uuid), reopen_for_walk_in(uuid, text, text, text)
-- =============================================================================
-- Step 23: Decision 128 (a) (coach push) and Decision 129 (a) (reopen for a
-- walk-in). Decision 127 (b) is app only.
-- =============================================================================

-- =============================================================================
-- 1. 129 (a): the reopening stamp
-- =============================================================================
alter table class_occurrences add column if not exists reopened_at timestamptz;
comment on column class_occurrences.reopened_at is
  'Decision 129 (a): when a class cancelled for not filling after being held open was reopened for a walk-in. Null otherwise.';

-- =============================================================================
-- 2. 128 (a): my_push_state also says whether the caller is a coach here
-- =============================================================================
-- What the app needs to decide whether to ask: the studio id and how many
-- bookings the signed-in person has ever made there.
-- Decision 128 (a): and whether they are an active coach of this studio, so the
-- coach side asks on its first visit instead of after a booking.
create or replace function my_push_state(p_slug text)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_studio uuid; v_bookings int; v_coach boolean;
begin
  if v_uid is null then
    raise exception 'You are not signed in.' using errcode = 'PT401';
  end if;
  select s.id into v_studio from studios s where s.slug = p_slug and s.status = 'active';
  if v_studio is null then
    raise exception 'No such studio.' using errcode = 'PT404';
  end if;
  select count(*) into v_bookings
    from bookings b join members m on m.id = b.member_id
   where m.user_id = v_uid and m.studio_id = v_studio
     and b.status in ('booked', 'attended', 'no_show', 'late_cancelled');
  v_coach := exists (select 1 from studio_staff ss join instructors i on i.staff_id = ss.id
                      where ss.user_id = v_uid and ss.studio_id = v_studio
                        and ss.status = 'active' and i.status = 'active');
  return jsonb_build_object('studio_id', v_studio, 'bookings', v_bookings, 'coach', v_coach);
end $$;

-- =============================================================================
-- 3. 129 (a): the "back on" notice joins the push list
-- =============================================================================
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
    'instructor_late_flex_back_on']
$function$;

insert into notification_templates (key, subject, text_body, html_body, note) values
('instructor_late_flex_back_on', '{time} is back on, {heads} pax',
'Hi {first_name},

{class_name} at {time} on {day} did not fill earlier, and it is back on with {heads} pax for a walk-in.

Open my schedule: {schedule_link}

Thank you!

{studio_name}',
'<p>Hi {first_name},</p><p>{class_name} at {time} on {day} did not fill earlier, and it is back on with {heads} pax for a walk-in.</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>{studio_name}</p>',
'Decision 129 (a). To the coach when a late class that did not fill is reopened for a walk-in. Email and push, once per reopening.')
on conflict (key) do nothing;

-- Reform's own words: "Hi Coach", signed "Thank you!" then "RPC Studio".
insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, 'instructor_late_flex_back_on', '{time} is back on, {heads} pax',
'Hi Coach {first_name},

{class_name} at {time} on {day} did not fill earlier, and it is back on with {heads} pax for a walk-in.

[Open my schedule]({schedule_link})

Thank you!

RPC Studio',
'<p>Hi Coach {first_name},</p><p>{class_name} at {time} on {day} did not fill earlier, and it is back on with {heads} pax for a walk-in.</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>RPC Studio</p>',
'Hi Coach {first_name},

{class_name} at {time} on {day} did not fill earlier, and it is back on with {heads} pax for a walk-in.

Open my schedule: {schedule_link}

Thank you!

RPC Studio'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- 4. 129 (a): the coach's "back on" notice (internal)
-- =============================================================================
-- Heads are the people in the class now (live bookings, paid or not), which is
-- what the coach sees in the room. Pay counts at the start under its own rule.
create or replace function late_flex_back_on_run(p_occurrence_id uuid, p_reopen_key uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare o class_occurrences%rowtype; s studios%rowtype; v_fmt text; v_user uuid;
        v_name text; v_heads int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found or o.instructor_id is null then return null; end if;
  v_user := instructor_user_id(o.instructor_id);
  if v_user is null then return null; end if;
  select * into s from studios where id = o.studio_id;
  v_fmt := coalesce((select time_format from studio_settings where studio_id = o.studio_id), '24h');
  v_name := coalesce((select display_name from instructors where id = o.instructor_id), 'there');
  select count(*)::int into v_heads from bookings
   where occurrence_id = p_occurrence_id and status in ('booked', 'attended', 'pending_payment');
  return queue_shift_notice(o.studio_id, v_user, 'instructor_late_flex_back_on',
    jsonb_build_object(
      'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
      'class_name', coalesce(o.name, (select name from class_types where id = o.class_type_id), 'a class'),
      'day', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
      'first_name', coalesce(nullif(split_part(v_name, ' ', 1), ''), 'there'),
      'instructor_name', v_name,
      'studio_name', s.name,
      'schedule_link', instructor_portal_url(o.studio_id, '/instructor/schedule'),
      'occurrence_id', p_occurrence_id,
      'heads', v_heads::text),
    'late_flex_back_on:' || p_occurrence_id || ':' || p_reopen_key);
end $$;

-- =============================================================================
-- 5. 129 (a): reopen for a walk-in (the class's coach, or front desk and up)
-- =============================================================================
-- Only a class cancelled under Decision 129 (cause unmet_minimum after being
-- held open), from its cancellation until its start. In one transaction the
-- class is restored as scheduled and committed and the walk-in is added through
-- add_walk_in (plan credit, a comp first class, or an unpaid drop-in, exactly as
-- the desk does today). If the walk-in is refused, nothing is reopened. The
-- cut-off count is cleared so pay counts at the start (Decision 32). The chain
-- after it is not touched.
create or replace function reopen_for_walk_in(p_occurrence uuid, p_name text, p_email text, p_mobile text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare o class_occurrences%rowtype; v_scope text; v_walk jsonb; v_key uuid := gen_random_uuid();
begin
  if auth.uid() is null and not is_service_context() then
    raise exception 'You are not signed in.' using errcode = 'PT401';
  end if;
  select * into o from class_occurrences where id = p_occurrence for update;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'no such class');
  end if;
  -- The class's own coach (their class, today) or front desk and up.
  v_scope := instructor_scope(p_occurrence);
  if v_scope is not null then
    return jsonb_build_object('ok', false, 'reason', v_scope);
  end if;
  if not (o.status = 'cancelled' and o.cancellation_cause = 'unmet_minimum'
          and o.held_open_until is not null) then
    return jsonb_build_object('ok', false, 'reason', 'only a late class that did not fill can be reopened');
  end if;
  if o.starts_at <= now() then
    return jsonb_build_object('ok', false, 'reason', 'the class has started');
  end if;

  begin
    -- Committing fires the pay trigger, and record_class_pay writes only for a
    -- manager or the sweep. The coach or front desk reopening it is allowed by
    -- the checks above, so the one write goes through on the same txn-local flag
    -- Decision 116 uses (private_confirm_run), cleared straight after.
    perform set_config('studiior.private_pay', '1', true);
    update class_occurrences
       set status = 'scheduled', cancelled_at = null, cancellation_reason = null,
           cancellation_cause = null, booked_at_cutoff = null,
           committed_at = now(), reopened_at = now(), updated_at = now()
     where id = p_occurrence;
    perform set_config('studiior.private_pay', '', true);
    v_walk := add_walk_in(p_occurrence, p_name, p_email, p_mobile);
    if not coalesce((v_walk ->> 'ok')::boolean, false) then
      raise exception using errcode = 'PT409', message = coalesce(v_walk ->> 'reason', 'walk-in refused');
    end if;
  exception when sqlstate 'PT409' then
    return coalesce(v_walk, '{}'::jsonb) || jsonb_build_object('ok', false, 'reopened', false);
  end;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(), 'occurrence.reopened_walk_in', 'class_occurrences', p_occurrence,
          jsonb_build_object('booking_id', v_walk ->> 'booking_id',
                             'cancelled_at', o.cancelled_at,
                             'by', case when coalesce(is_desk_up(o.studio_id), false) then 'staff' else 'coach' end));
  perform late_flex_back_on_run(p_occurrence, v_key);

  return v_walk || jsonb_build_object('ok', true, 'reopened', true);
end $$;

-- =============================================================================
-- 6. Grants: closed by default (by OID), then the client-callable few
-- =============================================================================
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public' and p.proname in ('late_flex_back_on_run', 'reopen_for_walk_in') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    n := n + 1;
  end loop;
  if n <> 2 then raise exception 'expected to revoke 2 functions, matched %', n; end if;
end $$;
grant execute on function reopen_for_walk_in(uuid, text, text, text) to authenticated;
grant execute on function late_flex_back_on_run(uuid, uuid) to service_role;
grant execute on function reopen_for_walk_in(uuid, text, text, text) to service_role;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('authenticated', 'late_flex_back_on_run(uuid, uuid)', 'execute') then
    raise exception 'late_flex_back_on_run is client-reachable';
  end if;
  if not has_function_privilege('authenticated', 'my_push_state(text)', 'execute') then
    raise exception 'my_push_state lost its authenticated grant';
  end if;
end $$;
