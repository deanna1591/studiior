-- =============================================================================
-- 442: Decision 106 (b). Classes members want more of, and Members to act on.
-- creates: class_extra_run(uuid,timestamptz), class_extras(uuid), group_email_check_run(uuid,uuid[]), retention_group_open(uuid,uuid[],text), retention_group_test(uuid,text,text,text), retention_group_send(uuid,uuid,text,uuid[],text,text,text,text,boolean,text)
-- =============================================================================
-- Nothing is re-issued. A class is still made by create_occurrence or a series,
-- and an email still goes out through queue_notification as a campaign.

-- The group a hand-picked email went to, for its name in Campaigns. Beside the
-- audience, not in it, so a duplicate of the email never claims the same people.
alter table campaigns add column picked_group text
  check (picked_group in ('often', 'unconverted', 'drifting', 'at_risk', 'expiring', 'lapsed'));

-- ---- A. Slots that keep running full, and one extra class for each ----------
create function class_extra_run(p_studio_id uuid, p_now timestamptz default now())
returns table (dow int, slot_time text, class_type_id uuid, class_name text, coach text, weeks_full int, weeks_counted int,
               waited int, last_full date, next_at timestamptz, suggestion jsonb)
language plpgsql stable security definer set search_path = public as $$
declare
  v_tz text; v_today date; v_wk date; v_launch date; v_until date; v_weeks date[];
  v_open time; v_close time; v_flex boolean;
  r record; c record; k record; v_day date; v_start timestamptz; v_end timestamptz;
  v_dows text[] := array['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
begin
  select s.timezone, st.open_time, st.close_time, coalesce(st.flex_enabled, false)
    into v_tz, v_open, v_close, v_flex
    from studios s left join studio_settings st on st.studio_id = s.id where s.id = p_studio_id;
  if v_tz is null then return; end if;
  v_flex := coalesce(v_flex, false);
  v_today := (p_now at time zone v_tz)::date;
  v_wk := date_trunc('week', v_today)::date;
  v_launch := date_trunc('week', studio_opened_on(p_studio_id))::date;
  v_until := (date_trunc('month', v_today) + interval '2 months')::date;

  -- The same 4 weeks as Decision 147: complete, after the launch week, without
  -- 25 December, 1 January or a full closed day.
  select array_agg(w.wk order by w.wk desc) into v_weeks
    from (select g.d::date as wk from generate_series(v_wk - 7 * 12, v_wk - 7, interval '7 days') g(d)
           where (v_launch is null or g.d::date > v_launch)
             and not exists (select 1 from generate_series(0, 6) i where to_char(g.d::date + i, 'MMDD') in ('1225', '0101'))
             and not exists (select 1 from studio_closures x where x.studio_id = p_studio_id and x.starts_at_time is null and x.ends_at_time is null
                              and x.starts_on < g.d::date + 7 and x.ends_on >= g.d::date)
           order by 1 desc limit 4) w;
  if v_weeks is null then return; end if;

  for r in
    with occ as (
      select o.id, o.class_type_id as type_id, o.instructor_id, o.capacity, o.starts_at, l.t::date as day,
             date_trunc('week', l.t)::date as wk, extract(isodow from l.t)::int as d, to_char(l.t, 'HH24:MI') as hm,
             (select count(*) from bookings b where b.occurrence_id = o.id and b.status in ('booked', 'attended', 'no_show')) as taken
        from class_occurrences o cross join lateral (select o.starts_at at time zone v_tz as t) l
       where o.studio_id = p_studio_id and o.status <> 'cancelled' and o.class_type_id is not null
         and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
         and o.creator_campaign_id is null and not coalesce(o.hidden_from_members, false)
         and o.starts_at >= ((v_weeks[array_length(v_weeks, 1)])::timestamp at time zone v_tz) and o.starts_at <= p_now
         and date_trunc('week', l.t)::date = any (v_weeks)
    ),
    slot as (
      select occ.d, occ.hm, occ.type_id,
             (count(distinct occ.wk) filter (where occ.capacity > 0 and occ.taken >= occ.capacity))::int as full_n,
             max(occ.day) filter (where occ.capacity > 0 and occ.taken >= occ.capacity) as full_on,
             (array_agg(occ.instructor_id order by occ.starts_at desc, occ.id))[1] as coach_id,
             (select count(distinct b.member_id)::int from bookings b
               where b.occurrence_id = any (array_agg(occ.id)) and (b.status = 'waitlisted' or b.waitlist_position is not null)) as wl
        from occ group by occ.d, occ.hm, occ.type_id
    )
    select s.*, ct.name as type_name, ct.duration_minutes as mins, ct.default_capacity as cap,
           split_part(i.display_name, ' ', 1) as coach_name, n.at
      from slot s join class_types ct on ct.id = s.type_id and ct.status = 'active'
      left join instructors i on i.id = s.coach_id
      -- On this month's timetable or the next one, and published.
      cross join lateral (
        select min(o.starts_at) as at from class_occurrences o
         where o.studio_id = p_studio_id and o.status = 'scheduled' and o.class_type_id = s.type_id
           and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
           and o.creator_campaign_id is null and not coalesce(o.hidden_from_members, false)
           and o.starts_at > p_now and o.starts_at < (v_until::timestamp at time zone v_tz)
           and extract(isodow from o.starts_at at time zone v_tz)::int = s.d
           and to_char(o.starts_at at time zone v_tz, 'HH24:MI') = s.hm
           and month_published(p_studio_id, o.starts_at)) n
     where s.full_n >= 2 and n.at is not null
     order by s.full_n desc, s.wl desc, s.d, s.hm, s.type_id
  loop
    dow := r.d; slot_time := r.hm; class_type_id := r.type_id; class_name := r.type_name; coach := r.coach_name;
    weeks_full := r.full_n; weeks_counted := array_length(v_weeks, 1); waited := r.wl; last_full := r.full_on; next_at := r.at;
    suggestion := null;

    -- The hour after, the hour before, the same hour on the nearest day, then
    -- two or three hours away on the same day. The first one that works.
    for c in
      select x.ord, x.d, (r.hm::time + make_interval(mins => x.shift))::time as t
        from (select 1 as ord, r.d as d, 60 as shift union all select 2, r.d, -60
              union all select 2 + g.n, (r.d - 1 + (array[1, 6, 2, 5, 3, 4])[g.n]) % 7 + 1, 0 from generate_series(1, 6) g(n)
              union all select 8 + g.n, r.d, (array[120, -120, 180, -180])[g.n] from generate_series(1, 4) g(n)) x
       where extract(epoch from r.hm::time) / 60 + x.shift between 0 and 1439
         -- Inside the hours the studio teaches on that weekday, and its opening hours.
         and (v_open is null or (r.hm::time + make_interval(mins => x.shift))::time >= v_open)
         and (v_close is null or (r.hm::time + make_interval(mins => x.shift))::time <= v_close)
         and exists (select 1 from class_occurrences o cross join lateral (select o.starts_at at time zone v_tz as t) l
                      where o.studio_id = p_studio_id and o.status = 'scheduled' and not coalesce(o.is_demo, false) and not coalesce(o.is_private, false)
                        and o.starts_at >= ((v_wk - 28)::timestamp at time zone v_tz) and o.starts_at < (v_until::timestamp at time zone v_tz)
                        and extract(isodow from l.t)::int = x.d
                     having min(l.t::time) <= (r.hm::time + make_interval(mins => x.shift))::time
                        and max(l.t::time) >= (r.hm::time + make_interval(mins => x.shift))::time)
       order by x.ord
    loop
      -- Its first day, two days ahead or more, that is published and open.
      select g.day::date into v_day
        from generate_series(v_today + 2, least(v_today + 29, v_until - 1), interval '1 day') g(day)
       where extract(isodow from g.day)::int = c.d
         and month_published(p_studio_id, (g.day::date + c.t) at time zone v_tz)
         and not exists (select 1 from studio_closures x where x.studio_id = p_studio_id and g.day::date between x.starts_on and x.ends_on
                          and (x.starts_at_time is null or x.starts_at_time < c.t + make_interval(mins => r.mins))
                          and (x.ends_at_time is null or x.ends_at_time > c.t))
       order by g.day limit 1;
      continue when v_day is null;
      v_start := (v_day + c.t) at time zone v_tz;
      v_end := v_start + make_interval(mins => r.mins);
      -- No class then, that week or in the three after, so it can repeat.
      continue when exists (
        select 1 from generate_series(0, 3) w(n)
          cross join lateral (select (v_day + 7 * w.n + c.t) at time zone v_tz as a) z
          join class_occurrences o on o.studio_id = p_studio_id and o.status <> 'cancelled'
           and o.starts_at < z.a + make_interval(mins => r.mins) and o.ends_at > z.a);

      select i.id, split_part(i.display_name, ' ', 1) as name, coalesce(i.core_classes_per_week, 1) as budget, h.held into k
        from instructors i
        cross join lateral (select demand_coach_core_count_run(i.id, date_trunc('week', v_day)::date) as held) h
       where i.studio_id = p_studio_id and i.status = 'active'
         and instructor_qualified(i.id, r.type_id) and instructor_valid_on(i.id, v_day)
         and instructor_available_at_run(i.id, v_start, v_end)
         -- Core only where flex is off, and then only inside the budget.
         and (v_flex or h.held < coalesce(i.core_classes_per_week, 1))
       order by coalesce(i.id = r.coach_id, false) desc,
                (select count(*) from class_occurrences w where w.instructor_id = i.id and w.status <> 'cancelled'
                   and date_trunc('week', w.starts_at at time zone v_tz)::date = date_trunc('week', v_day)::date), i.id
       limit 1;
      continue when k.id is null;

      suggestion := jsonb_build_object('date', v_day, 'dow', c.d, 'day_name', v_dows[c.d], 'time', to_char(c.t, 'HH24:MI'),
        'instructor_id', k.id, 'coach', k.name, 'minutes', r.mins, 'capacity', r.cap, 'tier', case when v_flex then 'flex' else 'core' end,
        'core_held', k.held, 'core_budget', k.budget,
        'week_classes', (select count(*) from class_occurrences w
                          where w.studio_id = p_studio_id and w.status = 'scheduled' and not coalesce(w.is_private, false)
                            and date_trunc('week', w.starts_at at time zone v_tz)::date = date_trunc('week', v_day)::date));
      exit;
    end loop;
    return next;
  end loop;
end $$;

create function class_extras(p_studio_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.weeks_full desc, x.waited desc, x.dow, x.slot_time, x.class_type_id) from class_extra_run(p_studio_id) x), '[]'::jsonb);
end $$;

-- ---- B. An email to the members ticked in a group ----------------------------
-- One row per member of this studio, with the reason when the email cannot go.
create function group_email_check_run(p_studio_id uuid, p_member_ids uuid[])
returns table (member_id uuid, name text, reason text)
language sql stable security definer set search_path = public as $$
  select m.id, coalesce(nullif(btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')), ''), m.email, 'Member'),
         case when m.deleted_at is not null or m.archived_at is not null then 'no longer a member here'
              when nullif(btrim(coalesce(m.email, '')), '') is null then 'no email address'
              when m.marketing_unsubscribed_at is not null then 'unsubscribed'
              when not coalesce(m.marketing_opt_in, false) then 'did not say yes to news'
              when coalesce(m.email_status, 'valid') <> 'valid' then 'their email bounces'
              when coalesce(m.is_test_account, false) then 'test account'
              when coalesce(member_is_creator_only(m.id), false) then 'creator only'
              when not coalesce(notification_wanted(m.id, 'campaign'), false) then 'news emails are off'
         end
    from members m
   where m.studio_id = p_studio_id and m.id = any (p_member_ids)
   order by 2, m.id
$$;

-- What the sheet opens with: who gets it, who does not, and the best offer.
create function retention_group_open(p_studio_id uuid, p_member_ids uuid[], p_audience text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'campaigns are for owners and managers' using errcode = 'PT403';
  end if;
  return jsonb_build_object(
    'offer', owner_offer_run(p_studio_id, p_audience),
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', x.member_id, 'name', x.name, 'reason', x.reason) order by x.name, x.member_id)
                          from group_email_check_run(p_studio_id, p_member_ids) x), '[]'::jsonb));
end $$;

-- The test goes to the person signed in, in the campaign frame. No campaign row.
create function retention_group_test(p_studio_id uuid, p_subject text, p_body_html text, p_body_text text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_email text; v_name text;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'campaigns are for owners and managers' using errcode = 'PT403';
  end if;
  if nullif(btrim(coalesce(p_subject, '')), '') is null or nullif(btrim(coalesce(p_body_html, '')), '') is null then
    raise exception 'An email needs a subject and a message.' using errcode = 'PT400';
  end if;
  select pr.email into v_email from studio_staff ss join profiles pr on pr.id = ss.user_id
   where ss.user_id = auth.uid() and ss.studio_id = p_studio_id and ss.status = 'active' limit 1;
  if nullif(v_email, '') is null then
    raise exception 'no staff email to send the test to' using errcode = 'PT404';
  end if;
  select name into v_name from studios where id = p_studio_id;
  insert into notifications (studio_id, recipient_type, member_id, template_key, channel, payload, dedupe_key, scheduled_for, status)
  values (p_studio_id, 'member', null, 'campaign', 'email',
     jsonb_build_object('to_email', v_email, 'subject', '[Test] ' || p_subject, 'body', p_body_text, 'body_html', p_body_html,
       'studio_name', v_name, 'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/preview')),
     'campaign_test:group:' || gen_random_uuid(), now(), 'scheduled');
  return jsonb_build_object('ok', true, 'sentence', 'Sent a test to ' || v_email || '.');
end $$;

-- "Approve and send". p_id is made when the sheet opens, so a second tap finds
-- the same email and sends nothing. Consent is read again here.
create function retention_group_send(p_id uuid, p_studio_id uuid, p_group text, p_member_ids uuid[], p_subject text, p_body text,
                                     p_body_html text, p_body_text text, p_ai boolean default false, p_fallback text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; v_nid uuid; v_cid uuid; v_n int := 0; v_name text; v_sit text; v_kind text;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'campaigns are for owners and managers' using errcode = 'PT403';
  end if;
  if nullif(btrim(coalesce(p_subject, '')), '') is null or nullif(btrim(coalesce(p_body, '')), '') is null or nullif(btrim(coalesce(p_body_html, '')), '') is null then
    raise exception 'An email needs a subject and a message.' using errcode = 'PT400';
  end if;
  if coalesce(p_group, '') not in ('often', 'unconverted', 'drifting', 'at_risk', 'expiring', 'lapsed') then
    raise exception 'no such group' using errcode = 'PT400';
  end if;
  if p_id is null then raise exception 'no such email' using errcode = 'PT400'; end if;
  select name into v_name from studios where id = p_studio_id;
  insert into campaigns (id, studio_id, created_by, subject, body, body_html, body_text, audience, picked_group, drafted_by_ai, draft_fallback, status, scheduled_for)
  values (p_id, p_studio_id, auth.uid(), p_subject, p_body, p_body_html, p_body_text, '{}', p_group, coalesce(p_ai, false), p_fallback, 'sending', now())
  on conflict (id) do nothing;
  if not found then raise exception 'This email has already been sent.' using errcode = 'PT409'; end if;

  -- Contacted, as the board's own email records it.
  v_sit := case when p_group = 'often' then 'other' else p_group end;
  v_kind := retention_task_kind(v_sit);
  for r in select x.member_id from group_email_check_run(p_studio_id, p_member_ids) x where x.reason is null order by x.member_id loop
    v_nid := queue_notification(p_studio_id, r.member_id, 'campaign',
      jsonb_build_object('subject', p_subject, 'body', p_body_text, 'body_html', p_body_html, 'studio_name', v_name,
        'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/' || (select marketing_token from members where id = r.member_id))),
      'campaign:' || p_id || ':' || r.member_id);
    continue when v_nid is null;
    insert into campaign_recipients (campaign_id, member_id, notification_id) values (p_id, r.member_id, v_nid);
    insert into member_contacts (studio_id, member_id, situation, method, subject, staff_id)
      values (p_studio_id, r.member_id, v_sit, 'email', p_subject, auth.uid()) returning id into v_cid;
    if v_kind is not null then
      update member_tasks set status = 'contacted', contacted_at = now(), contacted_by = auth.uid(), contact_id = v_cid
       where member_id = r.member_id and kind = v_kind and status = 'open';
    end if;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'Nobody ticked can be sent news.' using errcode = 'PT409'; end if;
  update campaigns set recipient_count = v_n where id = p_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'campaign.sent_to_picked', 'campaigns', p_id, jsonb_build_object('group', p_group, 'recipients', v_n));
  return jsonb_build_object('ok', true, 'count', v_n, 'sentence', 'Sending to ' || v_n || ' member' || case when v_n = 1 then '' else 's' end || '.');
end $$;

revoke all on function class_extra_run(uuid, timestamptz), class_extras(uuid), group_email_check_run(uuid, uuid[]), retention_group_open(uuid, uuid[], text),
  retention_group_test(uuid, text, text, text), retention_group_send(uuid, uuid, text, uuid[], text, text, text, text, boolean, text) from public, anon, authenticated;
grant execute on function class_extra_run(uuid, timestamptz), group_email_check_run(uuid, uuid[]) to service_role;
grant execute on function class_extras(uuid), retention_group_open(uuid, uuid[], text), retention_group_test(uuid, text, text, text),
  retention_group_send(uuid, uuid, text, uuid[], text, text, text, text, boolean, text) to authenticated, service_role;

do $$ begin
  if exists (select 1 from pg_proc where proname in ('class_extra_run', 'class_extras', 'group_email_check_run', 'retention_group_open', 'retention_group_test', 'retention_group_send')
              and has_function_privilege('anon', oid, 'execute')) then raise exception 'a 106 (b) function is open to anon'; end if;
  if has_function_privilege('authenticated', 'class_extra_run(uuid,timestamptz)', 'execute') or has_function_privilege('authenticated', 'group_email_check_run(uuid,uuid[])', 'execute') then
    raise exception 'an inner 106 (b) function is open to signed-in users'; end if;
end $$;
