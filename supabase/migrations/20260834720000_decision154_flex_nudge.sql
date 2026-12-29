-- creates: flex_move_options_run(uuid, uuid, uuid, integer), flex_nudge_state_run(uuid), flex_nudge_block_run(uuid, jsonb), flex_nudge_sweep_run(timestamptz), flex_cancel_suggestions_run(uuid, uuid), flex_move_offer(uuid), flex_offer_opened(uuid, text), flex_move(uuid, uuid), roster_flex_marks(uuid), flex_moves_saved(uuid, date)
-- re-issues: sweep_flex_rescue(timestamptz), queue_occurrence_cancelled(uuid, cancellation_cause)
--
-- Decision 154. Flex rescue: one honest nudge and a move that makes a class run.
-- With studio_settings.flex_nudge_enabled on, each booking in a flex class that
-- is still short gets one email (and one push) the day before, offering up to
-- three classes that will run; the same offer sits on the booking in the app
-- until the class is decided. With the switch off nothing here does anything.
-- The move itself is the existing rebook_run, unchanged.

alter table studio_settings
  add column if not exists flex_nudge_enabled boolean,
  add column if not exists flex_nudge_hour integer;
alter table studio_settings drop constraint if exists studio_settings_flex_nudge_hour_chk;
alter table studio_settings add constraint studio_settings_flex_nudge_hour_chk
  check (flex_nudge_hour is null or flex_nudge_hour between 0 and 23);

create table if not exists flex_nudges (
  id uuid primary key default gen_random_uuid(),
  studio_id uuid not null references studios(id) on delete cascade,
  booking_id uuid not null unique references bookings(id) on delete cascade,
  member_id uuid not null references members(id) on delete cascade,
  occurrence_id uuid not null references class_occurrences(id) on delete cascade,
  n_more integer,
  option_count integer,
  sent_at timestamptz,
  opened_at timestamptz,
  opened_via text check (opened_via is null or opened_via in ('email', 'push', 'app')),
  moved_at timestamptz,
  moved_from_occurrence_id uuid references class_occurrences(id) on delete set null,
  moved_to_occurrence_id uuid references class_occurrences(id) on delete set null,
  moved_from_name text,
  created_at timestamptz not null default now()
);
create index if not exists flex_nudges_studio_created_idx on flex_nudges (studio_id, created_at);
create index if not exists flex_nudges_occurrence_idx on flex_nudges (occurrence_id);
create index if not exists flex_nudges_moved_to_idx on flex_nudges (moved_to_occurrence_id) where moved_to_occurrence_id is not null;

alter table flex_nudges enable row level security;
drop policy if exists flex_nudges_manager_read on flex_nudges;
create policy flex_nudges_manager_read on flex_nudges for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
drop policy if exists flex_nudges_self_read on flex_nudges;
create policy flex_nudges_self_read on flex_nudges for select to authenticated
  using (exists (select 1 from members m where m.id = flex_nudges.member_id and m.user_id = auth.uid()));
revoke all on flex_nudges from public, anon, authenticated;
grant select on flex_nudges to authenticated;
grant all on flex_nudges to service_role;

-- ---------------------------------------------------------------------------
-- The single source of what may be offered. Up to p_limit classes around the
-- member's class: the same studio-local day first, then the day before or
-- after, nearest in time first. Only a class that will run, or that this
-- member's seat makes run.
-- ---------------------------------------------------------------------------
create or replace function flex_move_options_run(
  p_member_id uuid, p_source_id uuid, p_booking_id uuid default null, p_limit integer default 3)
returns table (occurrence_id uuid, name text, starts_at timestamptz, day_label text,
               time_label text, coach_first text, spots_left integer, kind text, label text)
language plpgsql stable security definer set search_path = public
as $$
declare
  v_src class_occurrences%rowtype; s studios%rowtype; st studio_settings%rowtype;
  v_b bookings%rowtype; v_tz text; v_fmt text; v_d0 date;
  v_counts boolean := true; v_core_only boolean := false; v_ms uuid; v_src_peak boolean := false;
begin
  select * into v_src from class_occurrences where id = p_source_id;
  if not found then return; end if;
  select * into s from studios where id = v_src.studio_id;
  select * into st from studio_settings where studio_id = v_src.studio_id;
  v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
  v_d0 := (v_src.starts_at at time zone v_tz)::date;

  if p_booking_id is not null then
    select * into v_b from bookings where id = p_booking_id;
    if not found or v_b.member_id is distinct from p_member_id then return; end if;
    v_ms := v_b.membership_id;
    -- The counting rule of the class decision (occurrence_paid_count_run): a
    -- coach's join seat and an unpaid drop-in do not count toward a minimum.
    v_counts := not coalesce(v_b.is_join, false)
      and not (coalesce(v_b.payment_source = 'drop_in', false)
               and not exists (select 1 from payments pmt where pmt.booking_id = v_b.id
                                and pmt.status in ('succeeded', 'partially_refunded')));
    if coalesce(v_b.payment_source = 'comp', false) and exists (
         select 1 from guest_passes gp where gp.guest_booking_id = v_b.id and gp.host_member_id is null) then
      v_core_only := coalesce(st.free_first_core_only, false);
    end if;
    v_src_peak := coalesce(occurrence_is_peak(p_source_id), false);
  end if;

  return query
  with cand as (
    select o.id,
           coalesce(nullif(o.name, ''), ct.name) as cname,
           o.starts_at as cstart,
           to_char(o.starts_at at time zone v_tz, 'FMDy FMDD FMMon') as dlabel,
           fmt_clock(o.starts_at, v_tz, v_fmt) as tlabel,
           split_part(coalesce(i.display_name, ''), ' ', 1) as coach,
           (o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id))::int as spots,
           g.tier as tier, g.minimum as minimum,
           (o.flex_reached_minimum_at is not null or o.committed_at is not null) as running,
           ((o.starts_at at time zone v_tz)::date = v_d0) as same_day
      from class_occurrences o
      join class_types ct on ct.id = o.class_type_id
      left join instructors i on i.id = o.instructor_id
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.studio_id = v_src.studio_id
       and o.id <> p_source_id
       and o.status = 'scheduled'
       and not coalesce(o.hidden_from_members, false)
       and not coalesce(o.is_private, false)
       and o.creator_campaign_id is null
       and occurrence_published(o.id)
       and (o.starts_at at time zone v_tz)::date between v_d0 - 1 and v_d0 + 1
       and o.starts_at > now() + make_interval(mins => coalesce(st.booking_cutoff_minutes, 0))
       and (o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id)) >= 1
       and not exists (
             select 1 from bookings mb where mb.occurrence_id = o.id and mb.member_id = p_member_id
                and mb.status in ('booked', 'attended', 'pending_payment', 'waitlisted'))
       -- the plan the booking was made with covers the class (the rebook rule)
       and (v_ms is null or exists (
             select 1 from memberships ms join membership_plans mp on mp.id = ms.plan_id
              where ms.id = v_ms
                and ( (mp.restrictions -> 'class_type_ids') is null
                   or jsonb_typeof(mp.restrictions -> 'class_type_ids') <> 'array'
                   or jsonb_array_length(mp.restrictions -> 'class_type_ids') = 0
                   or (o.class_type_id is not null
                       and jsonb_exists(mp.restrictions -> 'class_type_ids', o.class_type_id::text)) )))
       -- a peak class is not offered once the plan's peak allowance is used,
       -- unless the class being left is itself a peak class
       and (v_ms is null or v_src_peak or not coalesce(occurrence_is_peak(o.id), false)
            or coalesce((peak_allowance_state(v_ms, (o.starts_at at time zone v_tz)::date) ->> 'remaining')::int, 1) > 0)
  ),
  kinded as (
    select c.*,
           case when c.tier in ('core', 'always') then 'core'
                when c.tier = 'flex' and c.running then 'confirmed'
                when c.tier = 'flex' and not v_core_only and v_counts
                     and coalesce(c.minimum, 0) > 0
                     and (c.minimum - occurrence_paid_count_run(c.id)) = 1
                     and coalesce((select d.deadline_at from flex_deadline_for_run(c.id) d), c.cstart) > now()
                  then 'makes_it_run'
           end as k
      from cand c
  )
  select q.id, q.cname, q.cstart, q.dlabel, q.tlabel, q.coach, q.spots, q.k,
         case q.k when 'core' then 'Always runs' when 'confirmed' then 'Confirmed'
                  else 'Runs when you join' end
    from kinded q
   where q.k is not null and (not v_core_only or q.k = 'core')
   order by q.same_day desc, abs(extract(epoch from (q.cstart - v_src.starts_at))), q.cstart, q.id
   limit greatest(coalesce(p_limit, 3), 0);
end $$;

-- ---------------------------------------------------------------------------
-- Everything the email, the push, the app and the move need to know about one
-- booking, in one place.
-- ---------------------------------------------------------------------------
create or replace function flex_nudge_state_run(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare
  v_b bookings%rowtype; o class_occurrences%rowtype; s studios%rowtype; st studio_settings%rowtype;
  g record; v_tz text; v_fmt text; v_deadline timestamptz; v_moment timestamptz;
  v_paid int; v_min int; v_n int; v_free boolean; v_opts jsonb; v_friend jsonb;
  v_on boolean; v_live boolean; v_name text;
begin
  select * into v_b from bookings where id = p_booking_id;
  if not found then return jsonb_build_object('eligible', false, 'reason', 'no_such_booking'); end if;
  select * into o from class_occurrences where id = v_b.occurrence_id;
  select * into s from studios where id = o.studio_id;
  select * into st from studio_settings where studio_id = o.studio_id;
  v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
  v_on := coalesce(st.flex_nudge_enabled, false);
  v_name := coalesce(nullif(o.name, ''), (select ct.name from class_types ct where ct.id = o.class_type_id), 'your class');
  v_moment := (((o.starts_at at time zone v_tz)::date - 1)
               + make_time(least(greatest(coalesce(st.flex_nudge_hour, 12), 0), 23), 0, 0)) at time zone v_tz;

  select * into g from occurrence_guarantee_run(o.id);
  select d.deadline_at into v_deadline from flex_deadline_for_run(o.id) d;
  v_min := greatest(coalesce(g.minimum, 0), 0);
  v_paid := occurrence_paid_count_run(o.id);
  v_n := greatest(v_min - v_paid, 0);

  v_live := v_on
    and v_b.status = 'booked'
    and not coalesce(v_b.is_join, false)
    and not exists (select 1 from bestie_seats bs where bs.booking_id = v_b.id)
    and coalesce(o.flex, false) and o.status = 'scheduled'
    and o.creator_campaign_id is null and not coalesce(o.is_private, false)
    and o.flex_reached_minimum_at is null and o.committed_at is null
    and v_n >= 1
    and v_deadline is not null and v_deadline > now()
    and o.starts_at > now();

  if not coalesce(v_live, false) then
    return jsonb_build_object('eligible', false, 'enabled', v_on, 'studio_id', o.studio_id,
      'member_id', v_b.member_id, 'occurrence_id', o.id, 'class_name', v_name);
  end if;

  v_free := coalesce(v_b.payment_source = 'comp', false) and exists (
    select 1 from guest_passes gp where gp.guest_booking_id = v_b.id and gp.host_member_id is null);

  select coalesce(jsonb_agg(jsonb_build_object(
           'occurrence_id', x.occurrence_id, 'name', x.name, 'starts_at', x.starts_at,
           'day_label', x.day_label, 'time_label', x.time_label, 'coach_first', x.coach_first,
           'spots_left', x.spots_left, 'kind', x.kind, 'label', x.label)
           order by x.ord), '[]'::jsonb)
    into v_opts
    from (select f.*, row_number() over () as ord
            from flex_move_options_run(v_b.member_id, o.id, v_b.id, 3) f) x;

  v_friend := friend_invite_card_run(v_b.member_id);

  return jsonb_build_object(
    'eligible', true, 'enabled', true,
    'studio_id', o.studio_id, 'member_id', v_b.member_id, 'booking_id', v_b.id, 'occurrence_id', o.id,
    'class_name', v_name,
    'day', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth'),
    'time', fmt_clock(o.starts_at, v_tz, v_fmt),
    'n_more', v_n, 'minimum', v_min,
    'decision_at', v_deadline,
    'decision_time', to_char(v_deadline at time zone v_tz, 'FMDay') || ' at ' || fmt_clock(v_deadline, v_tz, v_fmt),
    'nudge_at', v_moment,
    'after_hour', now() >= v_moment,
    'booked_after_hour', coalesce(v_b.booked_at, v_b.created_at) > v_moment,
    'seat_words', case when v_free then 'free class' else 'credit' end,
    'options', v_opts,
    'friend_available', coalesce(v_friend ->> 'enabled', 'false') = 'true'
                        and coalesce(v_friend ->> 'state', '') = 'available',
    'friend_url', member_portal_url(o.studio_id, '/class/' || o.id::text),
    'share_url', member_portal_url(o.studio_id, '/class/' || o.id::text),
    'timezone', v_tz);
end $$;

-- ---------------------------------------------------------------------------
-- The block of the email: the cards with "Move me", or the honest line and one
-- real way to help when nothing can be offered. p_from marks where the link
-- was opened from (email or push), nothing personal.
-- ---------------------------------------------------------------------------
create or replace function flex_nudge_block_run(p_booking_id uuid, p_state jsonb)
returns table (html text, txt text) language plpgsql stable security definer set search_path = public
as $$
declare
  v_studio uuid := (p_state ->> 'studio_id')::uuid; r jsonb; v_move text; v_detail text;
  v_h text := ''; v_t text := ''; v_n int := 0; v_font text :=
    'font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;';
  v_link text; v_word text;
begin
  for r in select * from jsonb_array_elements(coalesce(p_state -> 'options', '[]'::jsonb)) loop
    v_n := v_n + 1;
    v_move := member_portal_url(v_studio, '/move?booking=' || p_booking_id::text
              || '&target=' || (r ->> 'occurrence_id') || '&from=email');
    v_detail := concat_ws(' · ', r ->> 'day_label', r ->> 'time_label',
                          nullif('with ' || coalesce(r ->> 'coach_first', ''), 'with '));
    v_h := v_h
      || '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0">'
      || '<tr><td style="border:1px solid #E7E5E4;border-radius:8px;padding:16px">'
      || '<div style="' || v_font || 'font-size:12px;font-weight:600;line-height:16px;color:#57534E;margin-bottom:4px">' || (r ->> 'label') || '</div>'
      || '<div style="' || v_font || 'font-size:16px;font-weight:600;color:#14170E">' || (r ->> 'name') || '</div>'
      || '<div style="' || v_font || 'font-size:14px;line-height:20px;color:#57534E;margin-top:4px">' || v_detail || '</div>'
      || '<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin-top:12px"><tr><td style="border-radius:6px;background:{accent}">'
      || '<a href="' || v_move || '" style="display:inline-block;padding:10px 20px;' || v_font || 'font-size:14px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Move me</a>'
      || '</td></tr></table>'
      || '</td></tr></table>';
    v_t := v_t || '- ' || (r ->> 'label') || ': ' || (r ->> 'name') || ' · ' || v_detail
               || E'\n  Move me: ' || v_move || E'\n';
  end loop;

  if v_n > 0 then
    html := '<p>If you would rather be sure of a class, you can move to '
            || case when v_n = 1 then 'this one' else 'one of these' end
            || '. Your ' || (p_state ->> 'seat_words') || ' moves with you and there is nothing to pay.</p>' || v_h;
    txt := 'If you would rather be sure of a class, you can move to '
            || case when v_n = 1 then 'this one' else 'one of these' end
            || '. Your ' || (p_state ->> 'seat_words') || ' moves with you and there is nothing to pay.'
            || E'\n\n' || rtrim(v_t, E'\n');
  else
    if coalesce((p_state ->> 'friend_available')::boolean, false) then
      v_link := p_state ->> 'friend_url'; v_word := 'Bring a friend';
    else
      v_link := p_state ->> 'share_url'; v_word := 'Share this class';
    end if;
    html := '<p>There is no other class we can move you to around that time. If it does not reach '
            || (p_state ->> 'minimum') || ', we will cancel it on ' || (p_state ->> 'decision_time')
            || ' and your ' || (p_state ->> 'seat_words') || ' comes back to you.</p>'
            || '<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}">'
            || '<a href="' || v_link || '" style="display:inline-block;padding:11px 24px;' || v_font || 'font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">' || v_word || '</a>'
            || '</td></tr></table>';
    txt := 'There is no other class we can move you to around that time. If it does not reach '
            || (p_state ->> 'minimum') || ', we will cancel it on ' || (p_state ->> 'decision_time')
            || ' and your ' || (p_state ->> 'seat_words') || ' comes back to you.'
            || E'\n\n' || v_word || ': ' || v_link;
  end if;
  return next;
end $$;

-- ---------------------------------------------------------------------------
-- The nudge pass. Rides sweep_flex_rescue (job studiior-flex-rescue, hourly).
-- ---------------------------------------------------------------------------
create or replace function flex_nudge_sweep_run(p_now timestamptz default now())
returns integer language plpgsql security definer set search_path = public
as $$
declare
  r record; v jsonb; v_html text; v_txt text; v_send timestamptz; v_n int := 0;
  v_tok jsonb; v_psub text; v_pbody text; v_first text; k text; v_key text; v_count int;
begin
  for r in
    select b.id as booking_id, b.member_id, o.id as occ_id, o.studio_id, s.timezone as tz
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studios s on s.id = o.studio_id
      join studio_settings st on st.studio_id = o.studio_id
     where coalesce(st.flex_nudge_enabled, false)
       and b.status = 'booked'
       and not coalesce(b.is_join, false)
       and o.status = 'scheduled' and o.flex
       and o.creator_campaign_id is null
       and o.flex_reached_minimum_at is null and o.committed_at is null
       and o.starts_at > p_now
       and (p_now at time zone s.timezone)::date = (o.starts_at at time zone s.timezone)::date - 1
       and extract(hour from (p_now at time zone s.timezone))::int
             >= least(greatest(coalesce(st.flex_nudge_hour, 12), 0), 23)
       and not exists (select 1 from flex_nudges fn where fn.booking_id = b.id and fn.sent_at is not null)
     order by o.starts_at, b.id
  loop
    begin
      v := flex_nudge_state_run(r.booking_id);
      if not coalesce((v ->> 'eligible')::boolean, false) then continue; end if;
      -- A booking made after the hour gets no email; it has the offer in the app.
      if coalesce((v ->> 'booked_after_hour')::boolean, false) then continue; end if;
      v_send := quiet_hours_shift(p_now, r.tz);
      if v_send >= (v ->> 'decision_at')::timestamptz then continue; end if;

      v_count := jsonb_array_length(coalesce(v -> 'options', '[]'::jsonb));
      insert into flex_nudges (studio_id, booking_id, member_id, occurrence_id, n_more, option_count, sent_at)
      values (r.studio_id, r.booking_id, r.member_id, r.occ_id, (v ->> 'n_more')::int, v_count, p_now)
      on conflict (booking_id) do update
         set sent_at = excluded.sent_at, n_more = excluded.n_more, option_count = excluded.option_count
       where flex_nudges.sent_at is null;

      select b.html, b.txt into v_html, v_txt from flex_nudge_block_run(r.booking_id, v) b;
      v_key := 'flex_nudge:' || r.booking_id::text;
      v_tok := jsonb_build_object(
        'class_name', v ->> 'class_name', 'day', v ->> 'day', 'time', v ->> 'time',
        'n_more', (v ->> 'n_more')::int, 'minimum', (v ->> 'minimum')::int,
        'decision_time', v ->> 'decision_time', 'seat_words', v ->> 'seat_words',
        'offer_block', v_html, 'offer_block_text', v_txt,
        'studio_name', (select s.name from studios s where s.id = r.studio_id),
        'occurrence_id', r.occ_id);

      if coalesce((select np.booking_email from notification_preferences np
                    where np.member_id = r.member_id), true) then
        perform queue_notification(r.studio_id, r.member_id, 'flex_nudge', v_tok, v_key, v_send);
      end if;

      select coalesce(ov.subject, t.subject), coalesce(nullif(ov.body_text, ''), ov.body, t.text_body)
        into v_psub, v_pbody
        from notification_templates t
        left join notification_templates_overrides ov on ov.studio_id = r.studio_id and ov.key = t.key
       where t.key = case when v_count > 0 then 'flex_nudge_push' else 'flex_nudge_push_none' end;
      if coalesce(studio_template_enabled(r.studio_id, 'flex_nudge_push'), true)
         and coalesce((select np.booking_push from notification_preferences np
                        where np.member_id = r.member_id), true)
         and nullif(btrim(coalesce(v_psub, '')), '') is not null then
        select coalesce(nullif(btrim(coalesce(m.preferred_name, '')), ''), m.first_name) into v_first
          from members m where m.id = r.member_id;
        v_tok := (v_tok - 'offer_block' - 'offer_block_text')
                 || jsonb_build_object('first_name', coalesce(v_first, ''));
        v_pbody := coalesce(v_pbody, '');
        for k in select jsonb_object_keys(v_tok) loop
          v_psub := replace(v_psub, '{' || k || '}', coalesce(v_tok ->> k, ''));
          v_pbody := replace(v_pbody, '{' || k || '}', coalesce(v_tok ->> k, ''));
        end loop;
        perform push_enqueue_run(r.studio_id, null, 'broadcast', r.member_id, null,
                  jsonb_build_object('title', btrim(v_psub), 'body', btrim(v_pbody),
                    'url', member_portal_url(r.studio_id, '/class/' || r.occ_id::text || '?from=push')),
                  v_key, push_quiet_shift(r.tz, p_now));
      end if;
      v_n := v_n + 1;
    exception when others then
      -- one booking's trouble never stops the pass
      raise warning 'flex_nudge_sweep_run: booking % skipped: %', r.booking_id, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- When the studio does cancel the class: up to three classes that will run,
-- in the shape queue_occurrence_cancelled already puts in the email.
-- ---------------------------------------------------------------------------
create or replace function flex_cancel_suggestions_run(p_member_id uuid, p_occurrence_id uuid)
returns table (txt text, html text) language sql stable security definer set search_path = public
as $$
  select string_agg(x.line, '; ' order by x.ord),
         string_agg('<a href="' || member_portal_url(x.studio_id, '/class/' || x.occurrence_id::text) || '">'
                    || x.line || '</a>', ', ' order by x.ord)
    from (select f.occurrence_id, o.studio_id, row_number() over () as ord,
                 f.day_label || ' ' || f.time_label || ' ' || f.name || ' (' || lower(f.label) || ')' as line
            from flex_move_options_run(p_member_id, p_occurrence_id, null, 3) f
            join class_occurrences o on o.id = f.occurrence_id) x
$$;

-- ---------------------------------------------------------------------------
-- The member's view of the offer on one booking (Home and the class page).
-- ---------------------------------------------------------------------------
create or replace function flex_move_offer(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare v_b bookings%rowtype; o class_occurrences%rowtype; v jsonb; v_opts jsonb; s studios%rowtype;
        st studio_settings%rowtype;
begin
  select * into v_b from bookings where id = p_booking_id;
  if not found then return jsonb_build_object('show', false); end if;
  if not (is_service_context()
          or coalesce(is_desk_up(v_b.studio_id), false)
          or exists (select 1 from members m where m.id = v_b.member_id and m.user_id = auth.uid())) then
    raise exception 'that is not your booking' using errcode = 'PT403';
  end if;

  select * into o from class_occurrences where id = v_b.occurrence_id;
  select * into st from studio_settings where studio_id = o.studio_id;

  -- The class was cancelled under its minimum: the same kind of suggestions,
  -- each a link to book, until the class would have started.
  if v_b.status = 'cancelled' and o.status = 'cancelled'
     and coalesce(o.cancellation_cause::text, '') = 'unmet_minimum'
     and coalesce(st.flex_nudge_enabled, false) and o.starts_at > now() then
    select coalesce(jsonb_agg(jsonb_build_object(
             'occurrence_id', x.occurrence_id, 'name', x.name, 'starts_at', x.starts_at,
             'day_label', x.day_label, 'time_label', x.time_label, 'coach_first', x.coach_first,
             'spots_left', x.spots_left, 'kind', x.kind, 'label', x.label) order by x.ord), '[]'::jsonb)
      into v_opts
      from (select f.*, row_number() over () as ord
              from flex_move_options_run(v_b.member_id, o.id, null, 3) f) x;
    return jsonb_build_object('show', true, 'cancelled', true, 'booking_id', v_b.id,
      'class_name', coalesce(nullif(o.name, ''), (select ct.name from class_types ct where ct.id = o.class_type_id)),
      'options', v_opts);
  end if;

  v := flex_nudge_state_run(p_booking_id);
  if not coalesce((v ->> 'eligible')::boolean, false)
     or not coalesce((v ->> 'after_hour')::boolean, false) then
    return jsonb_build_object('show', false);
  end if;
  return (v - 'studio_id' - 'member_id' - 'nudge_at' - 'booked_after_hour' - 'timezone' - 'enabled' - 'eligible')
         || jsonb_build_object('show', true, 'cancelled', false);
end $$;

-- ---------------------------------------------------------------------------
-- The funnel: the member opened the offer. The first open is kept.
-- ---------------------------------------------------------------------------
create or replace function flex_offer_opened(p_booking_id uuid, p_source text default 'app')
returns boolean language plpgsql security definer set search_path = public
as $$
declare v_b bookings%rowtype; v jsonb; v_src text;
begin
  select * into v_b from bookings where id = p_booking_id;
  if not found then return false; end if;
  if not exists (select 1 from members m where m.id = v_b.member_id and m.user_id = auth.uid()) then
    raise exception 'that is not your booking' using errcode = 'PT403';
  end if;
  v_src := case when p_source in ('email', 'push', 'app') then p_source else 'app' end;
  v := flex_nudge_state_run(p_booking_id);
  if not coalesce((v ->> 'eligible')::boolean, false)
     or not coalesce((v ->> 'after_hour')::boolean, false) then
    return false;
  end if;
  insert into flex_nudges (studio_id, booking_id, member_id, occurrence_id, n_more, option_count, opened_at, opened_via)
  values (v_b.studio_id, v_b.id, v_b.member_id, v_b.occurrence_id, (v ->> 'n_more')::int,
          jsonb_array_length(coalesce(v -> 'options', '[]'::jsonb)), now(), v_src)
  on conflict (booking_id) do update
     set opened_at = coalesce(flex_nudges.opened_at, excluded.opened_at),
         opened_via = coalesce(flex_nudges.opened_via, excluded.opened_via);
  return true;
end $$;

-- ---------------------------------------------------------------------------
-- The move. Only into a class that is in this member's current offer; the
-- move itself is the existing shared step, rebook_run, unchanged.
-- ---------------------------------------------------------------------------
create or replace function flex_move(p_booking_id uuid, p_target_occurrence_id uuid)
returns jsonb language plpgsql security definer set search_path = public
as $$
declare v_b bookings%rowtype; v jsonb; v_res jsonb; v_in boolean; v_reason text; v_spots int;
begin
  select * into v_b from bookings where id = p_booking_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_booking'); end if;
  if not (is_service_context()
          or exists (select 1 from members m where m.id = v_b.member_id and m.user_id = auth.uid())) then
    raise exception 'that is not your booking' using errcode = 'PT403';
  end if;
  if v_b.status <> 'booked' then
    return jsonb_build_object('ok', false, 'reason', 'booking_not_live'); end if;
  if v_b.occurrence_id = p_target_occurrence_id then
    return jsonb_build_object('ok', false, 'reason', 'already_in_class'); end if;

  -- Lock the target first, as rebook_run does, so two members after the last
  -- spot are decided one at a time.
  perform 1 from class_occurrences where id = p_target_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_such_class'); end if;

  v := flex_nudge_state_run(p_booking_id);
  if not coalesce((v ->> 'eligible')::boolean, false) then
    return jsonb_build_object('ok', false, 'reason', 'source_confirmed', 'options', '[]'::jsonb); end if;
  if not coalesce((v ->> 'after_hour')::boolean, false) then
    return jsonb_build_object('ok', false, 'reason', 'not_offered', 'options', '[]'::jsonb); end if;

  v_in := exists (select 1 from jsonb_array_elements(coalesce(v -> 'options', '[]'::jsonb)) e
                   where (e ->> 'occurrence_id')::uuid = p_target_occurrence_id);
  if not v_in then
    select (o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id))::int into v_spots
      from class_occurrences o where o.id = p_target_occurrence_id and o.studio_id = v_b.studio_id;
    v_reason := case when v_spots is not null and v_spots < 1 then 'class_full' else 'not_offered' end;
    return jsonb_build_object('ok', false, 'reason', v_reason, 'options', v -> 'options');
  end if;

  v_res := rebook_run(p_booking_id, p_target_occurrence_id);
  if not coalesce((v_res ->> 'ok')::boolean, false) then
    return v_res || jsonb_build_object('options', v -> 'options');
  end if;

  insert into flex_nudges (studio_id, booking_id, member_id, occurrence_id, n_more, option_count,
                           opened_at, opened_via, moved_at, moved_from_occurrence_id,
                           moved_to_occurrence_id, moved_from_name)
  values (v_b.studio_id, v_b.id, v_b.member_id, v_b.occurrence_id, (v ->> 'n_more')::int,
          jsonb_array_length(coalesce(v -> 'options', '[]'::jsonb)),
          now(), 'app', now(), v_b.occurrence_id, p_target_occurrence_id,
          (v ->> 'class_name') || ', ' || (v ->> 'day') || ' ' || (v ->> 'time'))
  on conflict (booking_id) do update
     set moved_at = excluded.moved_at,
         moved_from_occurrence_id = excluded.moved_from_occurrence_id,
         moved_to_occurrence_id = excluded.moved_to_occurrence_id,
         moved_from_name = excluded.moved_from_name,
         opened_at = coalesce(flex_nudges.opened_at, excluded.opened_at),
         opened_via = coalesce(flex_nudges.opened_via, excluded.opened_via);
  return v_res;
end $$;

-- ---------------------------------------------------------------------------
-- Staff: the marks on a roster, and the month's funnel. Counts only.
-- ---------------------------------------------------------------------------
create or replace function roster_flex_marks(p_occurrence_id uuid)
returns table (booking_id uuid, nudged boolean, moved_from text)
language plpgsql stable security definer set search_path = public
as $$
declare o class_occurrences%rowtype;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return; end if;
  if not (is_service_context()
          or coalesce(is_desk_up(o.studio_id), false)
          or exists (select 1 from instructors i join studio_staff ss on ss.id = i.staff_id
                      where i.id = o.instructor_id and ss.user_id = auth.uid())) then
    raise exception 'not allowed' using errcode = 'PT403';
  end if;
  return query
    select fn.booking_id,
           (fn.sent_at is not null and fn.occurrence_id = p_occurrence_id and fn.moved_at is null),
           case when fn.moved_to_occurrence_id = p_occurrence_id then fn.moved_from_name end
      from flex_nudges fn
      join bookings b on b.id = fn.booking_id
     where b.occurrence_id = p_occurrence_id
       and (fn.sent_at is not null or fn.moved_to_occurrence_id = p_occurrence_id)
     order by fn.created_at, fn.id;
end $$;

create or replace function flex_moves_saved(p_studio_id uuid, p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare v_tz text; v_from date; v_res jsonb;
begin
  if not (is_service_context() or coalesce(is_manager_up(p_studio_id), false)) then
    raise exception 'not allowed' using errcode = 'PT403';
  end if;
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  v_from := date_trunc('month', coalesce(p_month, (now() at time zone v_tz)::date))::date;
  select jsonb_build_object(
           'enabled', coalesce((select st.flex_nudge_enabled from studio_settings st where st.studio_id = p_studio_id), false),
           'month', v_from,
           'sent', count(*) filter (where fn.sent_at is not null),
           'opened', count(*) filter (where fn.opened_at is not null or fn.moved_at is not null),
           'moved', count(*) filter (where fn.moved_at is not null),
           'saved', count(*) filter (where fn.moved_at is not null and exists (
                      select 1 from bookings b where b.id = fn.booking_id and b.status in ('booked', 'attended'))))
    into v_res
    from flex_nudges fn
   where fn.studio_id = p_studio_id
     and (fn.created_at at time zone v_tz)::date >= v_from
     and (fn.created_at at time zone v_tz)::date < (v_from + interval '1 month')::date;
  return v_res;
end $$;


-- ---------------------------------------------------------------------------
-- Re-issues, byte for byte from the newest definitions apart from the lines
-- Decision 154 names.
-- ---------------------------------------------------------------------------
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
  v_tpl2 text; v_tplf text; v_time text; v_nudged int := 0;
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
       -- Decision 134 (a): a creator cannot move to the Book list, so no rescue.
       and o.creator_campaign_id is null
       and o.flex_reached_minimum_at is null
       and o.committed_at is null
       and o.starts_at > p_now
       and o.starts_at < p_now + interval '9 days'
  loop
    select * into s from studios where id = r.studio_id;
    select * into st from studio_settings where studio_id = r.studio_id;
    -- Decision 154 (11): with the nudge on, the one nudge replaces these emails.
    if coalesce(st.flex_nudge_enabled, false) then continue; end if;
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
    -- Audit wording fixes, 7 Dec (11): both emails carry the class time and the
    -- cut-off, the tokens the templates name.
    v_time := fmt_clock(r.starts_at, v_tz, v_fmt);
    select deadline_at into v_deadline from flex_deadline_for_run(r.occ_id);
    v_cutoff := case when v_deadline is null then ''
                     else to_char(v_deadline at time zone v_tz, 'FMDy FMDD FMMon, ') || fmt_clock(v_deadline, v_tz, v_fmt) end;

    if (p_now at time zone v_tz)::date = (r.starts_at at time zone v_tz)::date - 2 then
      v_send := quiet_hours_shift(
        ((r.starts_at at time zone v_tz)::date - 2 + time '10:00') at time zone v_tz, v_tz);
      v_key := 'flex_rescue_2days:' || r.booking_id::text;
      if not exists (select 1 from notifications where dedupe_key = v_key) then
        select html, txt into v_html, v_txt from flex_rescue_block(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, v_tpl2,
          jsonb_build_object('class_name', r.class_name, 'day', v_day, 'n_more', v_n_more,
            'time', v_time, 'cutoff_time', v_cutoff,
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
            'time', v_time, 'cutoff_time', v_cutoff, 'class_list_core', v_html, 'class_list_core_text', v_txt,
            'studio_name', s.name, 'occurrence_id', r.occ_id),
          v_key, p_now);
        v_fin := v_fin + 1;
      end if;
    end if;
  end loop;
  -- Decision 154 (1): the nudge pass rides this job.
  v_nudged := flex_nudge_sweep_run(p_now);
  return jsonb_build_object('two_day', v_two, 'final', v_fin, 'nudged', v_nudged);
end $function$;

CREATE OR REPLACE FUNCTION public.queue_occurrence_cancelled(p_occurrence_id uuid, p_cause cancellation_cause DEFAULT NULL::cancellation_cause)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; s studios%rowtype; r record; n int := 0;
        v_when text; v_when_short text; v_base text; v_fmt text;
        v_list_txt text; v_list_html text; v_line_txt text; v_line_html text;
        v_notice boolean := coalesce(current_setting('studiior.closure_notice', true), '') = '1';
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  select * into s from studios where id = o.studio_id;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = o.studio_id;
  v_fmt := coalesce(v_fmt, '24h');
  v_when := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth YYYY');
  v_when_short := to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon ')
                 || fmt_clock(o.starts_at, s.timezone, v_fmt);
  v_base := 'https://' || s.slug || '.'
            || coalesce(notification_setting('member_app_domain'), 'studiior.app') || '/class/';

  -- Decision 77: under the closure-notice flag, the member gets ONE
  -- studio_closure_notice instead of a per-class class_cancelled — skip these.
  if not v_notice then
  for r in select b.member_id,
                  -- Decision 111 (b): say what came back.
                  case when b.credit_entry_id is not null then 'Your class credit is back on your account.'
                       when b.payment_source = 'comp' and exists (
                              select 1 from guest_passes gp where gp.guest_booking_id = b.id
                                 and gp.host_member_id is null) then 'Your free first class is still yours.'
                       when b.payment_source = 'membership' then 'Nothing has been used from your membership.'
                       when b.payment_source = 'drop_in' and not exists (
                              select 1 from payments p where p.booking_id = b.id
                                 and p.status in ('succeeded','partially_refunded')) then 'Nothing was charged.'
                       when b.payment_source = 'drop_in' then 'The studio will be in touch about your payment.'
                       else 'Nothing has been used.' end as returned_line
             from bookings b
            where b.occurrence_id = p_occurrence_id
              and b.status in ('booked','waitlisted')
  loop
    if p_cause = 'unmet_minimum' and o.creator_campaign_id is not null then
      -- Decision 134 (a): a creator session that did not reach its minimum.
      if queue_notification(o.studio_id, r.member_id, 'creator_session_not_running',
            jsonb_build_object('class_name', o.name,
              'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
              'date', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
              'creator_url', member_portal_url(o.studio_id, '/creator'),
              'push_body', 'Not enough creators joined ' || fmt_clock(o.starts_at, s.timezone, v_fmt) || ' on '
                           || to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth')
                           || ', so it will not run this time. Your free class is still yours, so pick another session.',
              'occurrence_id', p_occurrence_id),
            'class_cancelled:' || p_occurrence_id || ':' || r.member_id) is not null
      then n := n + 1; end if;
    elsif p_cause = 'unmet_minimum' then
      -- Up to three upcoming, scheduled, published classes with a free space.
      select string_agg(x.line, '; ' order by x.starts_at),
             string_agg('<a href="' || v_base || x.id || '">' || x.line || '</a>', ', ' order by x.starts_at)
        into v_list_txt, v_list_html
        from (
          select o2.id, o2.starts_at,
                 to_char(o2.starts_at at time zone s.timezone, 'FMDay ') || fmt_clock(o2.starts_at, s.timezone, v_fmt) || ' ' || o2.name as line
            from class_occurrences o2
           where o2.studio_id = o.studio_id
             and o2.status = 'scheduled' and not o2.hidden_from_members
             and o2.starts_at > now()
             and o2.id <> p_occurrence_id
             and coalesce(o2.booked_count, 0) < o2.capacity
             and occurrence_published(o2.id)
           order by o2.starts_at
           limit 3) x;
      -- Decision 154 (8): with the nudge on, the three are classes that will run.
      if coalesce((select fs.flex_nudge_enabled from studio_settings fs where fs.studio_id = o.studio_id), false) then
        select fc.txt, fc.html into v_list_txt, v_list_html
          from flex_cancel_suggestions_run(r.member_id, p_occurrence_id) fc;
      end if;
      v_line_txt  := case when v_list_txt  is null then '' else ' Here are the next ones with space: ' || v_list_txt || '.' end;
      v_line_html := case when v_list_html is null then '' else '<p>Here are the next ones with space: ' || v_list_html || '.</p>' end;

      if queue_notification(o.studio_id, r.member_id, 'flex_booking_not_confirmed',
            jsonb_build_object('class_name', o.name, 'when', v_when, 'day_short', v_when_short,
              'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
              -- Decision 21 amendment (20 Oct 2026): the plain subject reads {day}.
              'day', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
              'next_three_line', v_line_txt, 'next_three_html', v_line_html,
              'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
              'book_url', member_portal_url(o.studio_id, '/book'),
              'occurrence_id', p_occurrence_id),
            'class_cancelled:' || p_occurrence_id || ':' || r.member_id) is not null
      then n := n + 1; end if;
    else
      if queue_notification(o.studio_id, r.member_id, 'class_cancelled',
            jsonb_build_object('class_name', o.name, 'when', v_when,
                               'returned_line', r.returned_line,
                               'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
                               'book_url', member_portal_url(o.studio_id, '/book'),
                               'occurrence_id', p_occurrence_id),
            'class_cancelled:' || p_occurrence_id || ':' || r.member_id) is not null
      then n := n + 1; end if;
    end if;
  end loop;
  end if;

  update notifications set status = 'cancelled'
   where status = 'scheduled'
     and dedupe_key like 'class_reminder:%'
     and payload ->> 'class_name' = o.name
     and member_id in (select member_id from bookings where occurrence_id = p_occurrence_id);

  return n;
end $function$;

-- ---------------------------------------------------------------------------
-- Templates: the nudge email and its two pushes, with Reform's versions.
-- ---------------------------------------------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('flex_nudge', '{first_name}, your {class_name} on {day} needs {n_more} more',
'Hi {first_name},

Your {class_name} on {day} at {time} needs {n_more} more to run. We will decide on {decision_time}.

{offer_block_text}

See you in class,
{studio_name}',
'<p>Hi {first_name},</p>
<p>Your <strong>{class_name}</strong> on {day} at {time} needs <strong>{n_more}</strong> more to run. We will decide on {decision_time}.</p>
{offer_block}
<p>See you in class,<br>{studio_name}</p>',
'Decision 154. Once per booking, the day before a flex class that is still short, at the studio''s nudge hour. Offers up to three classes that will run, or says plainly that there are none.')
on conflict (key) do nothing;

insert into notification_templates (key, subject, text_body, html_body, note) values
('flex_nudge_push', '{class_name} needs {n_more} more',
'We decide on {decision_time}. You can move to a class that will run.',
'We decide on {decision_time}. You can move to a class that will run.',
'Decision 154. The push sent with the nudge when there is a class to move to. The subject is the push title, the body is the push message.'),
('flex_nudge_push_none', '{class_name} needs {n_more} more',
'We decide on {decision_time}. Share it with a friend to help it run.',
'We decide on {decision_time}. Share it with a friend to help it run.',
'Decision 154. The push sent with the nudge when there is no class to move to. The subject is the push title, the body is the push message.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, 'flex_nudge', '{first_name}, your {class_name} on {day} needs {n_more} more',
'Hi {first_name},

Your {class_name} on {day} at {time} needs {n_more} more to run. We will decide on {decision_time}.

{offer_block}

See you at the reformer!🎀

RPC Studio',
'Hi {first_name},

Your {class_name} on {day} at {time} needs {n_more} more to run. We will decide on {decision_time}.

{offer_block_text}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Your <strong>{class_name}</strong> on {day} at {time} needs <strong>{n_more}</strong> more to run. We will decide on {decision_time}.</p>
{offer_block}
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---------------------------------------------------------------------------
-- Grants, by OID. The two re-issues keep their grants (create or replace).
-- ---------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in
    select p.oid, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and p.proname in ('flex_move_options_run', 'flex_nudge_state_run', 'flex_nudge_block_run',
                         'flex_nudge_sweep_run', 'flex_cancel_suggestions_run', 'flex_move_offer',
                         'flex_offer_opened', 'flex_move', 'roster_flex_marks', 'flex_moves_saved')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.oid::regprocedure);
    execute format('grant execute on function %s to service_role', r.oid::regprocedure);
    if r.proname in ('flex_move_offer', 'flex_offer_opened', 'flex_move', 'roster_flex_marks', 'flex_moves_saved') then
      execute format('grant execute on function %s to authenticated', r.oid::regprocedure);
    end if;
    n := n + 1;
  end loop;
  if n <> 10 then
    raise exception 'Decision 154: expected 10 functions to set grants on, matched %', n;
  end if;
  if exists (
    select 1 from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and (p.proname like 'flex_nudge%' or p.proname like 'flex_move%'
            or p.proname in ('flex_offer_opened', 'flex_cancel_suggestions_run', 'roster_flex_marks'))
       and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'Decision 154: a flex rescue function is open to anon';
  end if;
  if exists (
    select 1 from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and p.proname in ('flex_move_options_run', 'flex_nudge_state_run', 'flex_nudge_block_run',
                         'flex_nudge_sweep_run', 'flex_cancel_suggestions_run')
       and has_function_privilege('authenticated', p.oid, 'execute')) then
    raise exception 'Decision 154: an internal flex rescue function is open to signed-in users';
  end if;
  if (select count(*) from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
       where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')) <> 16 then
    raise exception 'Decision 154: anon must reach exactly sixteen functions';
  end if;
  if has_table_privilege('anon', 'flex_nudges', 'select')
     or has_table_privilege('authenticated', 'flex_nudges', 'insert')
     or has_table_privilege('authenticated', 'flex_nudges', 'update')
     or has_table_privilege('authenticated', 'flex_nudges', 'delete') then
    raise exception 'Decision 154: flex_nudges is open further than a signed-in read';
  end if;
  if (select count(*) from notification_templates
       where key in ('flex_nudge', 'flex_nudge_push', 'flex_nudge_push_none')) <> 3 then
    raise exception 'Decision 154: the nudge templates are missing';
  end if;
end $$;
