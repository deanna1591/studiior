-- creates: change_occurrence_type(uuid,uuid,boolean)
-- re-issues: push_templates()
--
-- Decision 42 (c), Step 50: change class type for this class only.
--  - change_occurrence_type (owners and managers, from the staff class popup):
--    a scheduled class that has not started takes another of the studio's
--    active class types of the same session kind. The class's class_type_id and
--    its own name change, and it is marked is_exception so a later series edit
--    leaves it alone. Series, coach, time, room, capacity, tier, minimum and
--    bookings are untouched. The public timetable, embed and member app follow
--    through the existing public_schedule dirty mark (it fires on class_type_id
--    and name, Decision 123 (a)); no manual cache clear.
--  - With live bookings and no confirmation it changes nothing and returns
--    needs_confirm with the count and the names of booked members whose plan
--    would not cover the new type (the booking's own plan restricts class types
--    and the new type is not in the list). Bookings are kept either way.
--  - Each booked member gets class_type_changed (email and push), once per
--    member per change. One audit row occurrence.type_changed.
--  - push_templates() re-issued byte-faithfully from 20260834090000 with
--    class_type_changed added at the end.
--  - The template: a platform default and Reform's override in RPC voice.
-- No new anon surface: still sixteen.

-- -----------------------------------------------------------------------------
-- 1. The template
-- -----------------------------------------------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('class_type_changed', 'Your {time} class on {date} is now {class_name}',
'Hi {first_name},

A quick update: your {time} class on {date} is now {class_name}. Same time, and your spot is still yours.

[Manage my booking]({manage_link}){button}

{studio_name}',
'<p>Hi {first_name},</p><p>A quick update: your {time} class on {date} is now {class_name}. Same time, and your spot is still yours.</p><p><a href="{manage_link}">Manage my booking</a></p><p>{studio_name}</p>',
'Decision 42 (c). When the studio changes the class type of one class a member is booked into.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body_text, v.body_html
  from studios s
 cross join (values
  ('class_type_changed', '{first_name}, your {time} class on {date} is now {class_name}',
'Hi {first_name},

A quick update: your {time} class on {date} is now {class_name}. Same time, and your spot is still yours.

[Open my booking]({manage_link}){button}

See you at the reformer!🎀

RPC Studio',
'Hi {first_name},

A quick update: your {time} class on {date} is now {class_name}. Same time, and your spot is still yours.

Open my booking: {manage_link}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>A quick update: your {time} class on {date} is now {class_name}. Same time, and your spot is still yours.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{manage_link}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my booking</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
 ) v(key, subject, body, body_text, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- -----------------------------------------------------------------------------
-- 2. push_templates: byte-faithful from 20260834090000, class_type_changed added.
-- -----------------------------------------------------------------------------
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
    'creator_session_reminder', 'creator_session_confirmed',
    'class_type_changed']
$function$;

-- -----------------------------------------------------------------------------
-- 3. change_occurrence_type
-- -----------------------------------------------------------------------------
create or replace function change_occurrence_type(
  p_occurrence_id uuid, p_class_type_id uuid, p_confirmed boolean default false)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  o class_occurrences%rowtype; ct class_types%rowtype; v_old_type text; v_old_kind text;
  v_tz text; v_fmt text; v_date text; v_time text;
  v_booked int; v_uncovered jsonb; v_notified int := 0; r record;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then
    raise exception 'no such class' using errcode = 'PT404';
  end if;
  -- Decision 42 (c) 1: owners and managers only (is_manager_up never returns null).
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'Only an owner or manager can change a class type.' using errcode = 'PT403';
  end if;
  select * into ct from class_types
   where id = p_class_type_id and studio_id = o.studio_id and status = 'active';
  if not found then
    raise exception 'no such class type' using errcode = 'PT404';
  end if;
  if o.status <> 'scheduled' then
    raise exception 'Only a scheduled class can change its type.' using errcode = 'PT409';
  end if;
  if o.starts_at <= now() then
    raise exception 'This class has started, so its type can no longer change.' using errcode = 'PT409';
  end if;
  select name, session_kind::text into v_old_type, v_old_kind from class_types where id = o.class_type_id;
  -- Build note: the same session kind only, because coach pay follows it.
  if v_old_kind is not null and ct.session_kind::text is distinct from v_old_kind then
    raise exception 'Choose a class type of the same kind (a group class stays a group class).' using errcode = 'PT409';
  end if;
  -- 42 (c) 2: choosing the current type does nothing.
  if o.class_type_id = ct.id then
    return jsonb_build_object('ok', true, 'changed', false, 'occurrence_id', o.id);
  end if;

  select count(*) into v_booked from bookings b
   where b.occurrence_id = o.id and b.status in ('booked', 'pending_payment');
  -- 42 (c) 3: booked members whose plan would not cover the new type, by name.
  select coalesce(jsonb_agg(x.nm order by x.nm), '[]'::jsonb) into v_uncovered from (
    select distinct btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')) as nm
      from bookings b
      join members m on m.id = b.member_id
      join memberships ms on ms.id = b.membership_id
      join membership_plans mp on mp.id = ms.plan_id
     where b.occurrence_id = o.id and b.status in ('booked', 'pending_payment')
       and jsonb_typeof(mp.restrictions -> 'class_type_ids') = 'array'
       and jsonb_array_length(mp.restrictions -> 'class_type_ids') > 0
       and not jsonb_exists(mp.restrictions -> 'class_type_ids', ct.id::text)) x;

  if v_booked > 0 and not coalesce(p_confirmed, false) then
    return jsonb_build_object('ok', false, 'needs_confirm', true, 'occurrence_id', o.id,
      'booked', v_booked, 'uncovered', v_uncovered, 'class_name', ct.name);
  end if;

  -- 42 (c) 4: the type and the class's own name; is_exception so series edits
  -- leave it alone. The public_schedule dirty mark fires on these columns.
  update class_occurrences
     set class_type_id = ct.id, name = ct.name, is_exception = true, updated_at = now()
   where id = o.id;

  -- 42 (c) 5: each booked member, once per member per change.
  select s.timezone, coalesce(st.time_format, '24h') into v_tz, v_fmt
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = o.studio_id;
  v_date := to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth');
  v_time := fmt_clock(o.starts_at, v_tz, v_fmt);
  for r in select distinct b.member_id from bookings b
            where b.occurrence_id = o.id and b.status in ('booked', 'pending_payment') loop
    if queue_notification(o.studio_id, r.member_id, 'class_type_changed',
         jsonb_build_object('class_name', ct.name, 'old_class_name', coalesce(v_old_type, o.name),
           'date', v_date, 'time', v_time, 'occurrence_id', o.id,
           'manage_link', member_portal_url(o.studio_id, '/class/' || o.id),
           'push_body', 'Your ' || v_time || ' class on ' || v_date || ' is now ' || ct.name || '.'),
         'type_changed:' || o.id::text || ':' || r.member_id::text || ':' || ct.id::text || ':'
           || to_char(now(), 'YYYYMMDDHH24MISSUS')) is not null then
      v_notified := v_notified + 1;
    end if;
  end loop;

  -- 42 (c) 6: the audit row.
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'occurrence.type_changed', 'class_occurrences', o.id,
          jsonb_build_object('class_type_id', o.class_type_id, 'class_type', v_old_type, 'name', o.name),
          jsonb_build_object('class_type_id', ct.id, 'class_type', ct.name, 'name', ct.name,
                             'bookings', v_booked, 'notified', v_notified, 'uncovered', v_uncovered));

  return jsonb_build_object('ok', true, 'changed', true, 'occurrence_id', o.id, 'class_name', ct.name,
                            'booked', v_booked, 'notified', v_notified, 'uncovered', v_uncovered);
end $$;

-- -----------------------------------------------------------------------------
-- 4. Grants, by OID (the hosted default grants anon and authenticated)
-- -----------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = 'change_occurrence_type' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to authenticated, service_role', r.sig);  -- manager-up inside
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'expected 1 function, matched %', n; end if;
end $$;

-- -----------------------------------------------------------------------------
-- 5. Asserts
-- -----------------------------------------------------------------------------
do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = 'push_templates'
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = 'change_occurrence_type'
     and (has_function_privilege('anon', p.oid, 'execute') or not has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'grant wrong on: %', v_bad; end if;
  if not ('class_type_changed' = any(push_templates())) then
    raise exception 'class_type_changed is not a push template';
  end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
