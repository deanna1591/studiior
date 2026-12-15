-- creates: first_class_offer_send_at(timestamptz, text), first_class_offer_remind_at(timestamptz, text), first_class_offer_plan_ids_run(uuid), first_class_offer_line_run(uuid), first_class_offer_core_ok_run(uuid, uuid), first_class_offer_takes_over_run(uuid, uuid), first_class_offer_live_run(uuid, timestamptz), first_class_offer_sweep(uuid, timestamptz), first_class_offer_sweep_all(), tg_first_class_offer_used(), my_first_class_offer(uuid), member_first_class_offer(uuid), first_class_offer_settings(uuid), first_class_offer_settings_save(uuid, boolean, text, int, int, uuid[], int), first_class_offer_stats(uuid, date, date), campaign_situation_run(uuid, text, timestamptz), campaign_situation_counts(uuid)
-- re-issues: member_activity(uuid, date, date), template_sample_context(uuid, text, text), discount_code_check_run(uuid, text, uuid, boolean, uuid, text, int, timestamptz), discount_code_batches_list(uuid), notification_wanted(uuid, text), push_templates(), push_enqueue_run(uuid, uuid, text, uuid, uuid, jsonb, text, timestamptz), convert_keep_sweep(uuid, timestamptz), campaign_audience(uuid, jsonb)
-- =============================================================================
-- Decision 142: Come back offer after a first class.
--
-- THE OFFER IS A DISCOUNT CODE. One member-bound, single-use code per offer
-- (discount_codes.member_id, discount_codes.valid_until) in its own batch of
-- kind 'offer', so the Decision 120 plumbing does the rest: the code is held by
-- a pending checkout, redeemed by the payments trigger, returned on a full
-- refund while still valid, recorded on the payment (discount_code_use_id,
-- discount_cents) and counted on Sales. No stacking: discount_code_price_run
-- already charges the lower of the running promotion and the code.
--
-- The member never types it: the member checkout and the staff sale fetch the
-- live offer (my_first_class_offer / member_first_class_offer) and pass its code.
-- A member-bound code is refused for anybody else, so knowing the text is useless.
--
-- first_class_offer_sweep (every 15 minutes) sends the offer about 2 hours after
-- the member's first attended class ends (21:00 to 09:00 studio time waits for
-- 09:00), and the one reminder 12 hours before it ends (a reminder that falls
-- between 21:00 and 09:00 goes at 20:00 the evening before), only while unused.
-- The studio switch defaults OFF. Nothing is sent by this migration.
--
-- No anon change: every new function is service-only or for signed-in staff or
-- the member themselves. The anon surface stays exactly sixteen.
-- =============================================================================

-- ---- 1. Settings ----------------------------------------------------------------
alter table studio_settings add column if not exists first_class_offer_enabled boolean not null default false;
alter table studio_settings add column if not exists first_class_offer_kind text not null default 'percent';
alter table studio_settings add column if not exists first_class_offer_pct int not null default 15;
alter table studio_settings add column if not exists first_class_offer_amount_cents int;
alter table studio_settings add column if not exists first_class_offer_plan_ids uuid[];
alter table studio_settings add column if not exists first_class_offer_hours int not null default 72;
alter table studio_settings add constraint studio_settings_first_class_offer_kind_check
  check (first_class_offer_kind in ('percent', 'amount'));
alter table studio_settings add constraint studio_settings_first_class_offer_pct_check
  check (first_class_offer_pct between 1 and 90);
alter table studio_settings add constraint studio_settings_first_class_offer_amount_check
  check (first_class_offer_amount_cents is null or first_class_offer_amount_cents > 0);
alter table studio_settings add constraint studio_settings_first_class_offer_hours_check
  check (first_class_offer_hours between 1 and 720);
comment on column studio_settings.first_class_offer_plan_ids is
  'Decision 142: the plans the first class offer covers. NULL = the default rule: the intro (trial) plan, class packs and memberships; never a drop-in, private session or group package.';

-- ---- 2. Codes: an offer kind, a peso amount, a member and an hour ---------------
do $$
declare c text;
begin
  for c in select conname from pg_constraint
            where conrelid = 'discount_code_batches'::regclass and contype = 'c'
              and pg_get_constraintdef(oid) ilike '%kind%'
  loop
    execute format('alter table discount_code_batches drop constraint %I', c);
  end loop;
end $$;
alter table discount_code_batches add constraint discount_code_batches_kind_check
  check (kind in ('batch', 'shared', 'offer'));
alter table discount_code_batches add constraint discount_code_batches_shared_max_check
  check (kind <> 'shared' or max_uses is not null);
alter table discount_code_batches add column if not exists amount_off_cents int;
alter table discount_code_batches alter column pct drop not null;
alter table discount_code_batches add constraint discount_code_batches_pct_or_amount_check
  check ((pct is not null and amount_off_cents is null)
      or (kind = 'offer' and pct is null and amount_off_cents is not null and amount_off_cents > 0));

alter table discount_codes add column if not exists member_id uuid references members(id) on delete cascade;
alter table discount_codes add column if not exists valid_until timestamptz;
create index if not exists discount_codes_member on discount_codes (member_id) where member_id is not null;

-- ---- 3. The offers -------------------------------------------------------------
create table if not exists first_class_offers (
  id               uuid primary key default gen_random_uuid(),
  studio_id        uuid not null references studios(id) on delete cascade,
  member_id        uuid not null references members(id) on delete cascade,
  booking_id       uuid references bookings(id) on delete set null,
  occurrence_id    uuid references class_occurrences(id) on delete set null,
  batch_id         uuid not null references discount_code_batches(id) on delete cascade,
  code_id          uuid not null references discount_codes(id) on delete cascade,
  kind             text not null check (kind in ('percent', 'amount')),
  pct              int,
  amount_off_cents int,
  plan_ids         uuid[] not null default '{}',
  offer_line       text not null,
  notification_id  uuid references notifications(id) on delete set null,
  sent_at          timestamptz not null,
  expires_at       timestamptz not null,
  reminded_at      timestamptz,
  used_at          timestamptz,
  created_at       timestamptz not null default now(),
  unique (studio_id, member_id)          -- one per member ever
);
create index if not exists first_class_offers_open on first_class_offers (studio_id, expires_at)
  where used_at is null and reminded_at is null;
alter table first_class_offers enable row level security;
create policy first_class_offers_manager_read on first_class_offers for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
revoke all on first_class_offers from public, anon, authenticated;
grant select on first_class_offers to authenticated;
grant all on first_class_offers to service_role;

-- ---- 4. Times ------------------------------------------------------------------
-- About 2 hours after the class ends; 21:00 to 09:00 studio time waits for 09:00.
create or replace function first_class_offer_send_at(p_end timestamptz, p_tz text)
returns timestamptz language sql immutable set search_path = public as $$
  select case
    when ((p_end + interval '2 hours') at time zone p_tz)::time >= time '21:00'
      then (((p_end + interval '2 hours') at time zone p_tz)::date + 1 + time '09:00') at time zone p_tz
    when ((p_end + interval '2 hours') at time zone p_tz)::time < time '09:00'
      then (((p_end + interval '2 hours') at time zone p_tz)::date + time '09:00') at time zone p_tz
    else p_end + interval '2 hours' end
$$;

-- 12 hours before the end; 21:00 to 09:00 moves to 20:00 the evening before.
create or replace function first_class_offer_remind_at(p_expires timestamptz, p_tz text)
returns timestamptz language sql immutable set search_path = public as $$
  select case
    when ((p_expires - interval '12 hours') at time zone p_tz)::time >= time '21:00'
      then (((p_expires - interval '12 hours') at time zone p_tz)::date + time '20:00') at time zone p_tz
    when ((p_expires - interval '12 hours') at time zone p_tz)::time < time '09:00'
      then (((p_expires - interval '12 hours') at time zone p_tz)::date - 1 + time '20:00') at time zone p_tz
    else p_expires - interval '12 hours' end
$$;

-- ---- 5. Which plans -------------------------------------------------------------
-- The default rule (P2, Deanna 14 Dec 2026): the Intro Offer (trial), class packs
-- and memberships with a price; never a drop-in, a private session, a group
-- package, a staff-only or creator plan. An explicit list is filtered by the same
-- rule, so a plan that stops qualifying drops out by itself.
create or replace function first_class_offer_plan_ids_run(p_studio_id uuid)
returns uuid[] language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(mp.id order by mp.sort_order, mp.name), '{}'::uuid[])
    from membership_plans mp
    left join studio_settings st on st.studio_id = mp.studio_id
   where mp.studio_id = p_studio_id
     and mp.status = 'active' and not coalesce(mp.is_demo, false)
     and coalesce(mp.price_cents, 0) > 0
     and mp.type in ('trial', 'class_pack', 'recurring')
     and not coalesce(mp.private_pack, false) and mp.private_session_type_id is null
     and coalesce(mp.visibility, 'public') <> 'staff_only'
     and mp.restrictions ->> 'creator_campaign_id' is null
     and (st.first_class_offer_plan_ids is null or mp.id = any (st.first_class_offer_plan_ids))
$$;

-- "15% off the Intro Offer, class packs and memberships"
create or replace function first_class_offer_line_run(p_studio_id uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare st studio_settings%rowtype; v_ccy char(3); v_ids uuid[]; v_parts text[] := '{}'; v_off text; v_n int;
begin
  select * into st from studio_settings where studio_id = p_studio_id;
  select currency into v_ccy from studios where id = p_studio_id;
  v_ids := first_class_offer_plan_ids_run(p_studio_id);
  if coalesce(st.first_class_offer_kind, 'percent') = 'amount' and st.first_class_offer_amount_cents is not null then
    v_off := case when v_ccy = 'PHP' then '₱' else v_ccy || ' ' end
             || trim(to_char(st.first_class_offer_amount_cents / 100.0, 'FM999,999,990.##')) || ' off';
    v_off := regexp_replace(v_off, '\.(?= off)', '');
  else
    v_off := coalesce(st.first_class_offer_pct, 15) || '% off';
  end if;
  select coalesce(array_agg(x order by o), '{}') into v_parts from (
    select 'the ' || string_agg(mp.name, ' or the ' order by mp.name) as x, 1 as o
      from membership_plans mp where mp.id = any (v_ids) and mp.type = 'trial' having count(*) > 0
    union all
    select 'class packs', 2 from membership_plans mp where mp.id = any (v_ids) and mp.type = 'class_pack' having count(*) > 0
    union all
    select 'memberships', 3 from membership_plans mp where mp.id = any (v_ids) and mp.type = 'recurring' having count(*) > 0
  ) q;
  v_n := coalesce(array_length(v_parts, 1), 0);
  if v_n = 0 then return v_off; end if;
  if v_n = 1 then return v_off || ' ' || v_parts[1]; end if;
  return v_off || ' ' || array_to_string(v_parts[1:v_n - 1], ', ') || ' and ' || v_parts[v_n];
end $$;

-- ---- 6. Who --------------------------------------------------------------------
-- True when this booking is the member's first ever attended class and the member
-- may get the offer: the studio switch on, marketing consent, an email, no paid
-- pack or membership ever, never staff, a coach, a creator or a test account.
-- Does not look at whether an offer already exists (the sweep does).
create or replace function first_class_offer_core_ok_run(p_member_id uuid, p_booking_id uuid)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare m members%rowtype; b bookings%rowtype; o class_occurrences%rowtype;
begin
  select * into b from bookings where id = p_booking_id;
  if b.id is null or b.member_id is distinct from p_member_id then return false; end if;
  if not coalesce((select first_class_offer_enabled from studio_settings where studio_id = b.studio_id), false) then
    return false;
  end if;
  select * into m from members where id = p_member_id;
  if m.id is null or m.deleted_at is not null or m.archived_at is not null or m.merged_into is not null
     or coalesce(m.is_test_account, false) or coalesce(m.is_demo, false)
     or nullif(btrim(coalesce(m.email, '')), '') is null
     or not coalesce(m.marketing_opt_in, false) or m.marketing_unsubscribed_at is not null then
    return false;
  end if;
  if m.user_id is not null and exists (
       select 1 from studio_staff ss where ss.studio_id = m.studio_id and ss.user_id = m.user_id) then
    return false;
  end if;
  if coalesce(m.source, '') = 'creator_collab' or coalesce(member_is_creator_only(m.id), false)
     or exists (select 1 from creator_applicants ca where ca.member_id = m.id) then
    return false;
  end if;
  if exists (select 1 from memberships ms where ms.member_id = m.id
               and not coalesce(ms.complimentary, false) and coalesce(ms.price_cents, 0) > 0) then
    return false;
  end if;
  select * into o from class_occurrences where id = b.occurrence_id;
  if o.id is null or o.creator_campaign_id is not null then return false; end if;
  if not (b.status = 'attended' or exists (select 1 from check_ins ci where ci.booking_id = b.id)) then
    return false;
  end if;
  -- the first ever: no earlier attended class and no earlier check-in
  if exists (select 1 from bookings b2 join class_occurrences o2 on o2.id = b2.occurrence_id
              where b2.member_id = m.id and b2.id <> b.id and o2.starts_at < o.starts_at
                and (b2.status = 'attended' or exists (select 1 from check_ins c2 where c2.booking_id = b2.id)))
     or exists (select 1 from check_ins c3 where c3.member_id = m.id
                  and c3.booking_id is distinct from b.id and c3.checked_in_at < o.starts_at) then
    return false;
  end if;
  return true;
end $$;

-- convert_after_class steps aside for the same booking (P1).
create or replace function first_class_offer_takes_over_run(p_member_id uuid, p_booking_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(first_class_offer_core_ok_run(p_member_id, p_booking_id), false)
      or exists (select 1 from first_class_offers f where f.booking_id = p_booking_id)
$$;

-- The member's live, unused offer, as the checkout and the desk need it.
create or replace function first_class_offer_live_run(p_member_id uuid, p_at timestamptz default now())
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'offer_id', f.id, 'code', c.code, 'kind', f.kind, 'pct', f.pct,
           'amount_off_cents', f.amount_off_cents, 'plan_ids', to_jsonb(f.plan_ids),
           'offer_line', f.offer_line, 'expires_at', f.expires_at,
           'ends_label', to_char(f.expires_at at time zone s.timezone, 'FMDay FMDD Mon') || ' at '
                         || fmt_clock(f.expires_at, s.timezone, coalesce(st.time_format, '24h')))
    from first_class_offers f
    join discount_codes c on c.id = f.code_id
    join studios s on s.id = f.studio_id
    left join studio_settings st on st.studio_id = f.studio_id
   where f.member_id = p_member_id and f.used_at is null and f.expires_at > p_at
     and c.cancelled_at is null
     and not exists (select 1 from discount_code_uses u where u.code_id = c.id and u.status = 'redeemed')
$$;

-- ---- 7. The sweep ---------------------------------------------------------------
create or replace function first_class_offer_sweep(p_studio_id uuid, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $$
declare st studio_settings%rowtype; s studios%rowtype; v_fmt text; v_ids uuid[]; v_line text;
        r record; f record; v_payload jsonb; v_nid uuid; v_expires timestamptz; v_ends text;
        v_batch uuid; v_code_id uuid; v_code text; v_try int; v_offer uuid; v_sent int := 0; v_rem int := 0;
        v_unsub text;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  select * into st from studio_settings where studio_id = p_studio_id;
  if not found or not coalesce(st.first_class_offer_enabled, false) then
    return jsonb_build_object('sent', 0, 'reminded', 0);   -- off: nothing is written
  end if;
  select * into s from studios where id = p_studio_id;
  v_fmt := coalesce(st.time_format, '24h');
  v_ids := first_class_offer_plan_ids_run(p_studio_id);
  v_line := first_class_offer_line_run(p_studio_id);

  if coalesce(array_length(v_ids, 1), 0) > 0 then
    for r in
      select distinct on (b.member_id) b.id as booking_id, b.member_id, o.id as occ_id, o.ends_at,
             coalesce(nullif(o.name, ''), ct.name, 'your class') as class_name,
             coalesce(nullif(m.first_name, ''), 'there') as first_name, m.marketing_token
        from bookings b
        join class_occurrences o on o.id = b.occurrence_id
        left join class_types ct on ct.id = o.class_type_id
        join members m on m.id = b.member_id
       where b.studio_id = p_studio_id
         and (b.status = 'attended' or exists (select 1 from check_ins ci where ci.booking_id = b.id))
         and o.ends_at > p_now - interval '36 hours' and o.ends_at <= p_now - interval '2 hours'
         and not exists (select 1 from first_class_offers x where x.studio_id = p_studio_id and x.member_id = b.member_id)
       order by b.member_id, o.starts_at
    loop
      continue when p_now < first_class_offer_send_at(r.ends_at, s.timezone);
      continue when not coalesce(first_class_offer_core_ok_run(r.member_id, r.booking_id), false);
      v_expires := p_now + make_interval(hours => coalesce(st.first_class_offer_hours, 72));
      v_ends := to_char(v_expires at time zone s.timezone, 'FMDay FMDD Mon') || ' at '
                || fmt_clock(v_expires, s.timezone, v_fmt);
      v_unsub := member_portal_url(p_studio_id, '/unsubscribe/' || r.marketing_token::text);
      v_payload := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name, 'class_name', r.class_name,
        'offer_line', v_line, 'offer_ends', v_ends,
        'book_url', member_portal_url(p_studio_id, '/book'),
        'plans_url', member_portal_url(p_studio_id, '/account/plan'),
        'unsubscribe_url', v_unsub,
        'push_body', 'Thank you for your first class! ' || v_line || ' until ' || v_ends || '.');
      v_nid := queue_notification(p_studio_id, r.member_id, 'first_class_offer', v_payload,
                                  'first_class_offer:' || r.member_id::text, p_now);
      continue when v_nid is null;

      insert into discount_code_batches (studio_id, kind, name, pct, amount_off_cents, starts_on, ends_on,
                                         plan_ids, private_sessions, created_by)
      values (p_studio_id, 'offer', 'First class offer',
              case when coalesce(st.first_class_offer_kind, 'percent') = 'amount' then null
                   else coalesce(st.first_class_offer_pct, 15) end,
              case when coalesce(st.first_class_offer_kind, 'percent') = 'amount' then st.first_class_offer_amount_cents end,
              (p_now at time zone s.timezone)::date, (v_expires at time zone s.timezone)::date,
              v_ids, false, null)
      returning id into v_batch;
      v_try := 0; v_code_id := null;
      while v_code_id is null and v_try < 10 loop
        v_try := v_try + 1;
        v_code := 'FIRST-' || discount_code_random(4) || '-' || discount_code_random(4);
        begin
          insert into discount_codes (studio_id, batch_id, code, member_id, valid_until)
          values (p_studio_id, v_batch, v_code, r.member_id, v_expires)
          returning id into v_code_id;
        exception when unique_violation then null;
        end;
      end loop;
      insert into first_class_offers (studio_id, member_id, booking_id, occurrence_id, batch_id, code_id,
                                      kind, pct, amount_off_cents, plan_ids, offer_line, notification_id,
                                      sent_at, expires_at)
      select p_studio_id, r.member_id, r.booking_id, r.occ_id, v_batch, v_code_id,
             coalesce(st.first_class_offer_kind, 'percent'), b.pct, b.amount_off_cents, v_ids, v_line, v_nid,
             p_now, v_expires
        from discount_code_batches b where b.id = v_batch
      returning id into v_offer;
      -- the Journey line (member_activity reads it, staff only)
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
      values (p_studio_id, null, 'first_class_offer.sent', 'members', r.member_id,
              jsonb_build_object('offer_id', v_offer, 'detail', v_line || ' until ' || v_ends), p_now);
      v_sent := v_sent + 1;
    end loop;
  end if;

  -- The one reminder, only while unused and the member still qualifies.
  for f in
    select x.*, coalesce(nullif(m.first_name, ''), 'there') as first_name, m.marketing_token
      from first_class_offers x join members m on m.id = x.member_id
     where x.studio_id = p_studio_id and x.reminded_at is null and x.used_at is null
       and x.expires_at > p_now
       and p_now >= first_class_offer_remind_at(x.expires_at, s.timezone)
       and m.deleted_at is null and coalesce(m.marketing_opt_in, false) and m.marketing_unsubscribed_at is null
       and not exists (select 1 from discount_code_uses u where u.code_id = x.code_id and u.status = 'redeemed')
       and not exists (select 1 from memberships ms where ms.member_id = x.member_id
                         and not coalesce(ms.complimentary, false) and coalesce(ms.price_cents, 0) > 0)
  loop
    v_ends := to_char(f.expires_at at time zone s.timezone, 'FMDay FMDD Mon') || ' at '
              || fmt_clock(f.expires_at, s.timezone, v_fmt);
    v_payload := jsonb_build_object(
      'first_name', f.first_name, 'studio_name', s.name,
      'offer_line', f.offer_line, 'offer_ends', v_ends,
      'book_url', member_portal_url(p_studio_id, '/book'),
      'plans_url', member_portal_url(p_studio_id, '/account/plan'),
      'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/' || f.marketing_token::text),
      'push_body', 'Your first class offer ends ' || v_ends || ': ' || f.offer_line || '.');
    if queue_notification(p_studio_id, f.member_id, 'first_class_offer_reminder', v_payload,
                          'first_class_offer_reminder:' || f.id::text, p_now) is not null then
      v_rem := v_rem + 1;
    end if;
    update first_class_offers set reminded_at = p_now where id = f.id;
  end loop;

  return jsonb_build_object('sent', v_sent, 'reminded', v_rem);
end $$;

create or replace function first_class_offer_sweep_all()
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; v jsonb; v_sent int := 0; v_rem int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for r in select s.id from studios s join studio_settings st on st.studio_id = s.id
            where s.status = 'active' and coalesce(st.first_class_offer_enabled, false)
  loop
    begin
      v := first_class_offer_sweep(r.id, now());
      v_sent := v_sent + coalesce((v ->> 'sent')::int, 0);
      v_rem := v_rem + coalesce((v ->> 'reminded')::int, 0);
    exception when others then
      raise warning 'first_class_offer_sweep %: %', r.id, sqlerrm;
    end;
  end loop;
  return jsonb_build_object('sent', v_sent, 'reminded', v_rem);
end $$;

-- ---- 8. Used: stamp the offer and the Journey when its code is redeemed ----------
create or replace function tg_first_class_offer_used()
returns trigger language plpgsql security definer set search_path = public as $$
declare f first_class_offers%rowtype; v_plan text;
begin
  if new.status = 'redeemed' and old.status is distinct from 'redeemed' then
    select * into f from first_class_offers where code_id = new.code_id and used_at is null;
    if f.id is not null then
      update first_class_offers set used_at = coalesce(new.redeemed_at, now()) where id = f.id;
      select name into v_plan from membership_plans where id = new.plan_id;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
      values (f.studio_id, null, 'first_class_offer.used', 'members', f.member_id,
              jsonb_build_object('offer_id', f.id, 'detail', coalesce(v_plan, 'A plan') || ', ' || f.offer_line),
              coalesce(new.redeemed_at, now()));
    end if;
  elsif new.status = 'returned' and old.status is distinct from 'returned' then
    -- a full refund while the offer is still valid makes it usable again (P6)
    update first_class_offers set used_at = null where code_id = new.code_id and expires_at > now();
  end if;
  return new;
end $$;
drop trigger if exists discount_code_uses_first_class_offer on discount_code_uses;
create trigger discount_code_uses_first_class_offer after update of status on discount_code_uses
  for each row execute function tg_first_class_offer_used();

-- ---- 9. Readers for the checkout, the desk, Settings and Sales -------------------
create or replace function my_first_class_offer(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_member uuid;
begin
  select id into v_member from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null;
  if v_member is null then return null; end if;
  return first_class_offer_live_run(v_member, now());
end $$;

create or replace function member_first_class_offer(p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  if not (coalesce(is_desk_up(v_studio), false) or auth_instructor_id(v_studio) is not null
          or is_service_context()) then
    raise exception 'only staff see a member''s offer' using errcode = 'PT403';
  end if;
  return first_class_offer_live_run(p_member_id, now());
end $$;

create or replace function first_class_offer_settings(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare st studio_settings%rowtype;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers see this setting' using errcode = 'PT403';
  end if;
  select * into st from studio_settings where studio_id = p_studio_id;
  return jsonb_build_object(
    'enabled', coalesce(st.first_class_offer_enabled, false),
    'kind', coalesce(st.first_class_offer_kind, 'percent'),
    'pct', coalesce(st.first_class_offer_pct, 15),
    'amount_cents', st.first_class_offer_amount_cents,
    'hours', coalesce(st.first_class_offer_hours, 72),
    'custom_plans', st.first_class_offer_plan_ids is not null,
    'chosen_plan_ids', to_jsonb(first_class_offer_plan_ids_run(p_studio_id)),
    'offer_line', first_class_offer_line_run(p_studio_id),
    'plans', coalesce((
      select jsonb_agg(jsonb_build_object('id', mp.id, 'name', mp.name, 'type', mp.type,
                                          'price_cents', mp.price_cents) order by mp.sort_order, mp.name)
        from membership_plans mp
       where mp.studio_id = p_studio_id and mp.status = 'active' and not coalesce(mp.is_demo, false)
         and coalesce(mp.price_cents, 0) > 0 and mp.type in ('trial', 'class_pack', 'recurring')
         and not coalesce(mp.private_pack, false) and mp.private_session_type_id is null
         and coalesce(mp.visibility, 'public') <> 'staff_only'
         and mp.restrictions ->> 'creator_campaign_id' is null), '[]'::jsonb));
end $$;

create or replace function first_class_offer_settings_save(
  p_studio_id uuid, p_enabled boolean, p_kind text, p_pct int, p_amount_cents int,
  p_plan_ids uuid[], p_hours int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_before jsonb; v_after jsonb;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers change this setting' using errcode = 'PT403';
  end if;
  if coalesce(p_kind, '') not in ('percent', 'amount') then
    return jsonb_build_object('ok', false, 'message', 'Choose a percent or a peso amount.');
  end if;
  if p_kind = 'percent' and (p_pct is null or p_pct < 1 or p_pct > 90) then
    return jsonb_build_object('ok', false, 'message', 'The percent off is a whole number from 1 to 90.');
  end if;
  if p_kind = 'amount' and (p_amount_cents is null or p_amount_cents < 100) then
    return jsonb_build_object('ok', false, 'message', 'Enter the amount off.');
  end if;
  if p_hours is null or p_hours < 1 or p_hours > 720 then
    return jsonb_build_object('ok', false, 'message', 'The offer lasts from 1 to 720 hours.');
  end if;
  if p_plan_ids is not null and exists (
       select 1 from unnest(p_plan_ids) x
        where not exists (select 1 from membership_plans mp where mp.id = x and mp.studio_id = p_studio_id
                            and mp.type in ('trial', 'class_pack', 'recurring')
                            and not coalesce(mp.private_pack, false) and mp.private_session_type_id is null)) then
    return jsonb_build_object('ok', false, 'message', 'The offer covers the intro plan, class packs and memberships only.');
  end if;
  if p_plan_ids is not null and coalesce(array_length(p_plan_ids, 1), 0) = 0 and coalesce(p_enabled, false) then
    return jsonb_build_object('ok', false, 'message', 'Choose at least one plan.');
  end if;
  select to_jsonb(x) into v_before from (
    select first_class_offer_enabled, first_class_offer_kind, first_class_offer_pct,
           first_class_offer_amount_cents, first_class_offer_plan_ids, first_class_offer_hours
      from studio_settings where studio_id = p_studio_id) x;
  update studio_settings
     set first_class_offer_enabled = coalesce(p_enabled, false),
         first_class_offer_kind = p_kind,
         first_class_offer_pct = case when p_kind = 'percent' then p_pct else first_class_offer_pct end,
         first_class_offer_amount_cents = case when p_kind = 'amount' then p_amount_cents else first_class_offer_amount_cents end,
         first_class_offer_plan_ids = p_plan_ids,
         first_class_offer_hours = p_hours
   where studio_id = p_studio_id;
  if not found then raise exception 'no settings for that studio' using errcode = 'PT404'; end if;
  select to_jsonb(x) into v_after from (
    select first_class_offer_enabled, first_class_offer_kind, first_class_offer_pct,
           first_class_offer_amount_cents, first_class_offer_plan_ids, first_class_offer_hours
      from studio_settings where studio_id = p_studio_id) x;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (p_studio_id, auth.uid(), 'first_class_offer.settings_saved', 'studio_settings', p_studio_id, v_before, v_after);
  return jsonb_build_object('ok', true, 'offer_line', first_class_offer_line_run(p_studio_id));
end $$;

create or replace function first_class_offer_stats(p_studio_id uuid, p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_tz text;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers see offer results' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  return (
    select jsonb_build_object(
      'sent', count(*),
      'reminded', count(*) filter (where f.reminded_at is not null),
      'used', count(*) filter (where f.used_at is not null),
      'live', count(*) filter (where f.used_at is null and f.expires_at > now()),
      'revenue_cents', coalesce((
        select sum(p.amount_cents - coalesce(p.refunded_cents, 0))
          from payments p join discount_code_uses u on u.id = p.discount_code_use_id
          join first_class_offers f2 on f2.code_id = u.code_id
         where f2.studio_id = p_studio_id and p.status in ('succeeded', 'partially_refunded')
           and (p_from is null or (f2.sent_at at time zone v_tz)::date >= p_from)
           and (p_to is null or (f2.sent_at at time zone v_tz)::date <= p_to)), 0),
      'discount_cents', coalesce((
        select sum(coalesce(p.discount_cents, 0))
          from payments p join discount_code_uses u on u.id = p.discount_code_use_id
          join first_class_offers f2 on f2.code_id = u.code_id
         where f2.studio_id = p_studio_id and p.status in ('succeeded', 'partially_refunded')
           and (p_from is null or (f2.sent_at at time zone v_tz)::date >= p_from)
           and (p_to is null or (f2.sent_at at time zone v_tz)::date <= p_to)), 0),
      'currency', (select currency from studios where id = p_studio_id))
      from first_class_offers f
     where f.studio_id = p_studio_id
       and (p_from is null or (f.sent_at at time zone v_tz)::date >= p_from)
       and (p_to is null or (f.sent_at at time zone v_tz)::date <= p_to));
end $$;

-- ---- 10. Campaign situations (part 7) -------------------------------------------
-- lapsed: attended before, nothing attended in 21 days, no upcoming booking.
-- never_booked: signed up and never held a booking.
-- unfinished_checkout: started a checkout in the last 30 days that did not
-- complete, and has completed no purchase since the first of them.
create or replace function campaign_situation_run(p_member_id uuid, p_situation text, p_at timestamptz default now())
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_first timestamptz;
begin
  if p_situation = 'lapsed' then
    return exists (select 1 from bookings b where b.member_id = p_member_id
                     and (b.status = 'attended' or exists (select 1 from check_ins ci where ci.booking_id = b.id)))
       and not exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                        where b.member_id = p_member_id and o.starts_at > p_at - interval '21 days'
                          and o.starts_at <= p_at
                          and (b.status = 'attended' or exists (select 1 from check_ins ci where ci.booking_id = b.id)))
       and not exists (select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
                        where b.member_id = p_member_id and o.starts_at > p_at
                          and b.status in ('booked', 'pending_payment'));
  elsif p_situation = 'never_booked' then
    return not exists (select 1 from bookings b where b.member_id = p_member_id);
  elsif p_situation = 'unfinished_checkout' then
    select min(x.created_at) into v_first from xendit_purchases x
     where x.member_id = p_member_id and x.kind = 'checkout' and x.status <> 'succeeded'
       and x.created_at > p_at - interval '30 days';
    if v_first is null then return false; end if;
    return not exists (select 1 from xendit_purchases x where x.member_id = p_member_id
                         and x.status = 'succeeded' and coalesce(x.completed_at, x.updated_at, x.created_at) > v_first)
       and not exists (select 1 from payments p where p.member_id = p_member_id
                         and p.status in ('succeeded', 'partially_refunded')
                         and coalesce(p.paid_at, p.created_at) > v_first);
  end if;
  return false;
end $$;

-- Counts for the composer's audience picker (consent yes, the composer's own exclusions).
create or replace function campaign_situation_counts(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'campaigns are for owners and managers' using errcode = 'PT403';
  end if;
  return jsonb_build_object(
    'lapsed', (select count(*) from campaign_audience(p_studio_id, '{"situation":"lapsed"}'::jsonb)),
    'never_booked', (select count(*) from campaign_audience(p_studio_id, '{"situation":"never_booked"}'::jsonb)),
    'unfinished_checkout', (select count(*) from campaign_audience(p_studio_id, '{"situation":"unfinished_checkout"}'::jsonb)));
end $$;

-- re-issued from 20260833740000_step13_private_types_templates_test_accounts_codes.sql
create or replace function discount_code_check_run(
  p_studio_id uuid, p_code text, p_plan_id uuid, p_private boolean,
  p_member_id uuid, p_email text, p_list_cents int, p_at timestamptz default now())
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_code text; v_email text; c discount_codes%rowtype; b discount_code_batches%rowtype;
        v_tz text; v_today date; v_used int; v_held int; v_price int; v_own boolean;
begin
  v_code := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  v_email := lower(nullif(btrim(coalesce(p_email, '')), ''));

  -- Decision 142: a member's own first class offer is applied without typing, so
  -- it is neither rate-limited nor logged as a guess.
  v_own := exists (select 1 from discount_codes oc
                    where oc.studio_id = p_studio_id and upper(oc.code) = v_code
                      and oc.member_id is not null and oc.member_id = p_member_id);

  -- Rate limits over ten minutes: per studio, per member, per email.
  if not v_own and ((select count(*) from discount_code_checks k
       where k.studio_id = p_studio_id and k.created_at > p_at - interval '10 minutes') >= 200
     or (p_member_id is not null and (select count(*) from discount_code_checks k
       where k.studio_id = p_studio_id and k.member_id = p_member_id
         and k.created_at > p_at - interval '10 minutes') >= 10)
     or (v_email is not null and (select count(*) from discount_code_checks k
       where k.studio_id = p_studio_id and k.buyer_email = v_email
         and k.created_at > p_at - interval '10 minutes') >= 10)) then
    return jsonb_build_object('ok', false, 'reason', 'rate_limited',
      'message', 'Too many tries. Try again in a few minutes.');
  end if;

  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (p_at at time zone v_tz)::date;
  select * into c from discount_codes where studio_id = p_studio_id and upper(code) = v_code;
  if c.id is not null then select * into b from discount_code_batches where id = c.batch_id; end if;

  if not v_own then
    insert into discount_code_checks (studio_id, member_id, buyer_email, ok)
    values (p_studio_id, p_member_id, v_email, c.id is not null);
  end if;

  if v_code = '' or c.id is null or c.cancelled_at is not null or b.cancelled_at is not null
     or v_today < b.starts_on then
    return jsonb_build_object('ok', false, 'reason', 'invalid', 'message', 'That code isn''t valid.');
  end if;
  -- Decision 142: a member-bound code works only for that member.
  if c.member_id is not null and not coalesce(c.member_id = p_member_id, false) then
    return jsonb_build_object('ok', false, 'reason', 'invalid', 'message', 'That code isn''t valid.');
  end if;
  if v_today > b.ends_on or (c.valid_until is not null and p_at > c.valid_until) then
    return jsonb_build_object('ok', false, 'reason', 'expired', 'message', 'That code has expired.');
  end if;
  -- Decision 120(b): p_plan_id may name a shop product; a product is matched
  -- against the batch's product list.
  if exists (select 1 from products pr where pr.id = p_plan_id and pr.studio_id = p_studio_id) then
    if not (p_plan_id = any (coalesce(b.product_ids, '{}'::uuid[]))) then
      return jsonb_build_object('ok', false, 'reason', 'not_this_plan',
        'message', 'That code doesn''t apply to this item.');
    end if;
  elsif (coalesce(p_private, false) and not b.private_sessions)
     or (not coalesce(p_private, false) and (p_plan_id is null or not (p_plan_id = any (b.plan_ids)))) then
    return jsonb_build_object('ok', false, 'reason', 'not_this_plan',
      'message', 'That code doesn''t apply to this plan.');
  end if;

  if b.kind = 'shared' and exists (
       select 1 from discount_code_uses u
        where u.batch_id = b.id and u.status = 'redeemed'
          and (coalesce(u.member_id = p_member_id, false) or coalesce(lower(u.buyer_email) = v_email, false))) then
    return jsonb_build_object('ok', false, 'reason', 'used_by_you', 'message', 'You''ve already used this code.');
  end if;

  select count(*) filter (where u.status = 'redeemed'),
         count(*) filter (where u.status = 'held' and exists (
           select 1 from xendit_purchases xp where xp.id = u.purchase_id
              and xp.status = 'pending' and xp.created_at > p_at - interval '2 hours'))
    into v_used, v_held
    from discount_code_uses u where u.code_id = c.id;

  if b.kind in ('batch', 'offer') then
    if v_used > 0 then
      return jsonb_build_object('ok', false, 'reason', 'used', 'message', 'That code has already been used.');
    end if;
    if v_held > 0 then
      return jsonb_build_object('ok', false, 'reason', 'in_use',
        'message', 'This code is being used in another checkout. Try again in 30 minutes.');
    end if;
  else
    if exists (select 1 from discount_code_uses u join xendit_purchases xp on xp.id = u.purchase_id
                where u.code_id = c.id and u.status = 'held' and xp.status = 'pending'
                  and xp.created_at > p_at - interval '2 hours'
                  and (coalesce(u.member_id = p_member_id, false) or coalesce(lower(u.buyer_email) = v_email, false))) then
      return jsonb_build_object('ok', false, 'reason', 'in_use',
        'message', 'This code is being used in another checkout. Try again in 30 minutes.');
    end if;
    if v_used + v_held >= b.max_uses then
      if v_used >= b.max_uses then
        return jsonb_build_object('ok', false, 'reason', 'used', 'message', 'That code has already been used.');
      end if;
      return jsonb_build_object('ok', false, 'reason', 'in_use',
        'message', 'This code is being used in another checkout. Try again in 30 minutes.');
    end if;
  end if;

  -- Decision 142: a peso amount off, never below the Xendit floor.
  v_price := case when b.amount_off_cents is not null
                  then greatest(p_list_cents - b.amount_off_cents, least(p_list_cents, 2000))
                  else promo_sale_cents(p_list_cents, b.pct) end;
  return jsonb_build_object('ok', true, 'code_id', c.id, 'batch_id', b.id, 'code', c.code,
    'pct', b.pct, 'list_cents', p_list_cents, 'price_cents', v_price,
    'amount_off_cents', p_list_cents - v_price);
end $$;
revoke execute on function discount_code_check_run(uuid, text, uuid, boolean, uuid, text, int, timestamptz) from public, anon, authenticated;
grant  execute on function discount_code_check_run(uuid, text, uuid, boolean, uuid, text, int, timestamptz) to service_role;

-- re-issued from 20260833730000_decision120_discount_codes.sql
create or replace function discount_code_batches_list(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_tz text; v_today date;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers see discount codes' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', b.id, 'kind', b.kind, 'name', b.name, 'pct', b.pct,
             'starts_on', b.starts_on, 'ends_on', b.ends_on, 'max_uses', b.max_uses,
             'private_sessions', b.private_sessions, 'cancelled', b.cancelled_at is not null,
             'expired', v_today > b.ends_on,
             'code', case when b.kind = 'shared' then (select c.code from discount_codes c where c.batch_id = b.id limit 1) end,
             'codes', (select count(*) from discount_codes c where c.batch_id = b.id),
             'used', (select count(*) from discount_code_uses u where u.batch_id = b.id and u.status = 'redeemed'),
             'plan_names', (select coalesce(jsonb_agg(mp.name order by mp.name), '[]'::jsonb)
                              from membership_plans mp where mp.id = any (b.plan_ids)))
           order by b.created_at desc)
      from discount_code_batches b where b.studio_id = p_studio_id and b.kind <> 'offer'), '[]'::jsonb);
end $$;
revoke execute on function discount_code_batches_list(uuid) from public, anon;
grant  execute on function discount_code_batches_list(uuid) to authenticated, service_role;

-- re-issued from 20260833980000_decision134b_creator_deliverables.sql
CREATE OR REPLACE FUNCTION public.notification_wanted(p_member_id uuid, p_template text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p notification_preferences%rowtype; v_ok boolean;
begin
  -- Decision 97 (b): a test account gets no campaign, sequence or rescue email.
  -- Its own booking and purchase emails still send.
  if (p_template = 'campaign' or left(p_template, 9) = 'campaign_' or left(p_template, 8) = 'convert_'
      or left(p_template, 5) = 'keep_' or left(p_template, 10) = 'retention_' or p_template = 'retention'
      or left(p_template, 16) = 'checkout_rescue_' or left(p_template, 17) = 'first_class_offer')
     and coalesce((select is_test_account from members where id = p_member_id), false) then
    return false;
  end if;

  -- Decision 134 (b): a creator-only member is not a member: no convert, keep,
  -- challenge opening or announcement email. creator_* and their own booking
  -- emails still go.
  if (left(p_template, 8) = 'convert_' or left(p_template, 5) = 'keep_'
      or p_template in ('challenge_opening', 'announcement_posted')
      or left(p_template, 17) = 'first_class_offer')
     and coalesce(member_is_creator_only(p_member_id), false) then
    return false;
  end if;

  if p_template = 'campaign'
     or p_template = any(array['convert_week_2','convert_week_3','convert_week_4','convert_week_5','convert_week_6','convert_monthly','campaign_try_format','campaign_free_waiting'])
     or left(p_template, 17) = 'first_class_offer' then
    select (marketing_opt_in and marketing_unsubscribed_at is null) into v_ok
      from members where id = p_member_id;
    return coalesce(v_ok, false);
  end if;

  if left(p_template, 8) = 'convert_' or left(p_template, 5) = 'keep_'
     or left(p_template, 10) = 'retention_' or p_template = 'retention' then
    select sequence_email into v_ok from notification_preferences where member_id = p_member_id;
    return coalesce(v_ok, true);
  end if;

  if p_template in ('class_cancelled', 'instructor_substituted',
                    'payment_failed', 'staff_message', 'class_moved',
                    'member_invite', 'guest_invite', 'guest_host_cancelled',
                    'guest_waiver_reminder', 'guest_waiver_host_nudge',
                    'flex_booking_confirmed', 'flex_booking_not_confirmed',
                    'free_booking_confirmed', 'free_booking_not_confirmed',
                    'membership_ended', 'membership_frozen', 'walk_in_welcome', 'day_tier_flex') then
    return true;
  end if;

  select * into p from notification_preferences where member_id = p_member_id;
  if not found then
    return true;
  end if;

  return case p_template
    when 'booking_confirmed' then p.booking_email
    when 'flex_booking_pending' then p.booking_email
    when 'free_booking_pending' then p.booking_email
    when 'class_reminder'    then p.reminder_email
    when 'waitlist_offer'    then p.waitlist_email
    when 'waitlist_missed'   then p.waitlist_email
    when 'credit_expiry'     then p.credit_expiry_email
    when 'milestone'         then p.milestone_email
    when 'challenge_started' then p.challenge_email
    when 'challenge_ending'  then p.challenge_email
    when 'challenge_completed' then p.challenge_email
    else true
  end;
end $function$;
-- re-issued from 20260834330000_decision134lm_creator_reminders_and_emails.sql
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
    'class_type_changed',
    -- Decision 140 part 9: the availability reminder pushes too.
    'availability_due',
    -- Decision 142: the first class offer and its reminder.
    'first_class_offer', 'first_class_offer_reminder',
    -- Decision 134 (m) part 17: the optional push of a staff-written creator email.
    'creator_message']
$function$;
-- re-issued from 20260834050000_decision135_push_broadcasts.sql
CREATE OR REPLACE FUNCTION public.push_enqueue_run(p_studio_id uuid, p_notification_id uuid, p_template text, p_member_id uuid, p_user_id uuid, p_payload jsonb, p_dedupe text, p_scheduled_for timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_user uuid;
begin
  -- Decision 135: 'broadcast' is template-less (no email, no notification row).
  if p_template is null or not (p_template = any (push_templates()) or p_template = 'broadcast') then
    return;
  end if;
  -- Decision 142: an offer push respects the member's "Offers and news" switch.
  if p_template in ('first_class_offer', 'first_class_offer_reminder') and exists (
       select 1 from members m where m.id = p_member_id and coalesce(m.push_marketing_opt_out, false)) then
    return;
  end if;
  v_user := p_user_id;
  if v_user is null and p_member_id is not null then
    select m.user_id into v_user from members m
     where m.id = p_member_id and m.deleted_at is null;
  end if;
  if v_user is null then
    return;
  end if;
  if not exists (select 1 from device_tokens t
                  where t.user_id = v_user and t.studio_id = p_studio_id
                    and t.revoked_at is null) then
    return;
  end if;
  insert into push_outbox (studio_id, user_id, notification_id, template_key,
                           payload, dedupe_key, scheduled_for, broadcast_id)
  values (p_studio_id, v_user, p_notification_id, p_template,
          jsonb_strip_nulls(jsonb_build_object(
            'manage_link',   p_payload ->> 'manage_link',
            'book_url',      p_payload ->> 'book_url',
            'reply_url',     p_payload ->> 'reply_url',
            'occurrence_id', p_payload ->> 'occurrence_id',
            'plan_name',     p_payload ->> 'plan_name',
            -- Decision 134 (a): a template may give its push its own sentence.
            'push_body',     p_payload ->> 'push_body',
            -- Decision 135: a broadcast carries its own title, message and link.
            'broadcast_id',  p_payload ->> 'broadcast_id',
            'title',         p_payload ->> 'title',
            'body',          p_payload ->> 'body',
            'url',           p_payload ->> 'url')),
          coalesce(p_dedupe, 'push:' || coalesce(p_notification_id::text, gen_random_uuid()::text)) || ':push',
          coalesce(p_scheduled_for, now()),
          case when p_template = 'broadcast' then (p_payload ->> 'broadcast_id')::uuid end)
  on conflict (dedupe_key) do nothing;
exception when others then
  raise warning 'push_enqueue_run: % (template %)', sqlerrm, p_template;
end $function$;
-- re-issued from 20260834180000_step54_audit_wording.sql
CREATE OR REPLACE FUNCTION public.member_activity(p_member_id uuid, p_from date, p_to date)
 RETURNS TABLE(at timestamp with time zone, kind text, title text, detail text, credit_delta integer, balance_after integer, amount_cents integer, currency text, occurrence_id uuid, booking_id uuid, membership_id uuid, plan_name text, due_cents integer, is_free_first boolean, occurrence_start timestamp with time zone, instructor_first text, credits_left_after integer, payment_method text, recorded_by_name text, plan_classes integer, plan_valid_to date, unused_credits integer, payment_source text, is_paid boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_studio uuid; v_is_staff boolean; v_owns boolean;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  v_owns := exists (select 1 from members m where m.id = p_member_id and m.user_id = auth.uid());
  v_is_staff := coalesce(is_desk_up(v_studio), false) or is_service_context();
  if not (v_owns or v_is_staff) then
    raise exception 'that is not your statement' using errcode = 'PT403';
  end if;

  return query
  with led as (
    select cl.id, cl.delta, cl.reason::text as reason, cl.booking_id, cl.membership_id,
           cl.created_at,
           (sum(cl.delta) over (order by cl.created_at, cl.id))::int as bal,
           (sum(cl.delta) over (partition by cl.membership_id order by cl.created_at, cl.id))::int as membership_bal
      from credit_ledger cl
     where cl.member_id = p_member_id
  ),
  -- A purchase payment claims the Nth 'purchase' ledger row of its membership;
  -- a refunded payment claims the Nth negative 'manual' row of its membership.
  -- Rank joins, so each ledger id is claimed at most once; a grant with no
  -- payment (e.g. a complimentary membership) stays unclaimed and surfaces as its
  -- own "Credits added" line.
  purch_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'purchase' and membership_id is not null),
  purch_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.paid_at, p.created_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and p.status in ('succeeded', 'partially_refunded')),
  pay_grant as (
    select pp.payment_id, pl.id as ledger_id
      from purch_pay pp join purch_led pl on pl.membership_id = pp.membership_id and pl.rn = pp.rn),
  forfeit_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'manual' and delta < 0 and membership_id is not null),
  refund_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.refunded_at, p.updated_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and (p.refunded_at is not null or p.status in ('refunded', 'partially_refunded'))),
  pay_forfeit as (
    select rp.payment_id, fl.id as ledger_id
      from refund_pay rp join forfeit_led fl on fl.membership_id = rp.membership_id and fl.rn = rp.rn),
  ev as (
    -- Decision 95: a flex-rescue email was sent (staff only).
    select coalesce(nt.sent_at, nt.scheduled_for, nt.created_at) as at,
           'rescue_email' as kind, 'Rescue email sent' as title,
           case when nt.template_key = 'flex_rescue_2days'
                then 'Flex class still needs numbers'
                else 'Last call to move the booking' end as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from notifications nt
     where nt.member_id = p_member_id and v_is_staff
       and nt.template_key in ('flex_rescue_2days','flex_rescue_final','free_rescue_2days','free_rescue_final')
    union all
    -- joined (staff only)
    select m.joined_on::timestamptz as at, 'joined' as kind, 'Joined the studio' as title,
           nullif('Came via ' || replace(coalesce(m.source, ''), 'creator_collab', 'Creator Collab'), 'Came via ') as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from members m where m.id = p_member_id and v_is_staff and m.joined_on is not null
    union all
    -- Decision 97: invited a guest (this member is the host). Derived from
    -- the invite snapshot, so it survives the guest's deletion or merge.
    select gp.invited_at as at, 'invited_guest' as kind,
           'Invited ' || coalesce(g.first_name, 'a guest') || ' to ' || coalesce(o.name, ct.name, 'a class') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
      join class_occurrences o on o.id = gp.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
      left join members g on g.id = gp.guest_member_id
     where gp.host_member_id = p_member_id and gp.invited_at is not null
    union all
    -- Decision 97: invited by a host (this member is the guest). The host
    -- name is the invite snapshot, surviving the host's deletion or merge.
    select gp.invited_at as at, 'invited_by' as kind,
           'Invited by ' || coalesce(gp.host_name_at_invite, 'a member') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
     where gp.guest_member_id = p_member_id and gp.host_member_id is not null and gp.invited_at is not null
    union all
    -- Decision 124: a member's own plan change (cancel, switch, freeze, undo,
    -- rescue). From membership_events, which carry the sentence as the title.
    select me.created_at as at, 'plan_change' as kind,
           coalesce(me.metadata->>'title', 'Plan changed') as title,
           nullif(me.metadata->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, me.membership_id
      from membership_events me
      join memberships msx on msx.id = me.membership_id
     where msx.member_id = p_member_id
       and me.type in ('plan_cancel_requested','plan_cancel_undone','plan_switch_requested',
                       'plan_switch_undone','plan_rescue_accepted','member_frozen',
                       'member_freeze_changed','member_unfrozen','member_freeze_called_off',
                       'plan_ended_as_asked')
    union all
    -- Decision 97 (a): a member merged into this account (staff only). Read from
    -- the member.merged audit row so a past merge shows and the removed email survives.
    select al.created_at as at, 'merged' as kind,
           'Merged ' || coalesce(al.before->>'removed_email', 'an account') || ' into this account' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'member.merged' and v_is_staff
       and (al.after->>'merged_into')::uuid = p_member_id
    union all
    -- Decision 142: the first class offer, sent and used (staff only).
    select al.created_at as at,
           case when al.action = 'first_class_offer.sent' then 'offer_sent' else 'offer_used' end as kind,
           case when al.action = 'first_class_offer.sent' then 'First class offer sent' else 'First class offer used' end as title,
           al.after->>'detail' as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action in ('first_class_offer.sent', 'first_class_offer.used') and v_is_staff
       and al.entity_id = p_member_id
    union all
    -- Decision 100: a staff member booked a class for this member (staff only).
    -- Read from the booking.booked_by_staff audit row so the attribution survives.
    select al.created_at as at, 'booked_by_staff' as kind,
           'Booked by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(' with ' || (al.after->>'source'), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'booking.booked_by_staff' and v_is_staff
       and al.entity_id = p_member_id
    union all
    -- Decision 90 (a): a friend brought to a class, on the host and on the
    -- friend, from the friend.booked audit row so the names survive.
    select al.created_at as at, 'friend_brought' as kind,
           case when (al.after->>'host_member_id')::uuid = p_member_id
                then 'Brought ' || coalesce(al.after->>'friend_first', 'a friend') || ' to ' || coalesce(al.after->>'class_name', 'a class')
                else 'Invited by ' || coalesce(al.after->>'host_first', 'a member') || ' to ' || coalesce(al.after->>'class_name', 'a class') end as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'friend.booked'
       and ((al.after->>'host_member_id')::uuid = p_member_id
            or (al.after->>'friend_member_id')::uuid = p_member_id)
    union all
    -- Decision 90 (a) / 103 (n): the studio marked the reservation fee to be paid at the studio.
    select al.created_at as at, 'fee_pay_at_studio' as kind,
           'Pays the reservation fee at the studio' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
      join bookings bx on bx.id = al.entity_id
     where al.action = 'reservation.pay_at_studio' and al.entity_table = 'bookings'
       and bx.member_id = p_member_id
    union all
    -- Decision 92 (b): removed from a class by staff. From the audit row, so the
    -- class name and the staff first name survive.
    select al.created_at as at, 'removed_by_studio' as kind,
           'Removed from ' || coalesce(al.after->>'class_name', 'a class')
             || ' by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.removed_by_staff' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 121: studio credit added, sent, received or removed (from the audit).
    select al.created_at as at,
           case al.action when 'member.credit_added' then 'credit_added_studio'
                          when 'member.credit_transferred_out' then 'credit_sent'
                          when 'member.credit_transferred_in' then 'credit_received'
                          else 'credit_removed' end as kind,
           case al.action when 'member.credit_added' then 'Studio credit added'
                          when 'member.credit_transferred_out' then 'Credit sent to ' || coalesce(al.after->>'to_first', 'another member')
                          when 'member.credit_transferred_in' then 'Credit from ' || coalesce(al.after->>'from_first', 'another member')
                          else 'Credit removed' end as title,
           case when v_is_staff then coalesce(nullif(al.after->>'reason', ''), nullif(al.after->>'note', '')) end as detail,
           null::uuid, coalesce((al.after->>'amount_cents')::int, (al.before->>'amount_cents')::int),
           (select s.currency::text from studios s where s.id = v_studio),
           null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.entity_id = p_member_id
       and al.action in ('member.credit_added', 'member.credit_transferred_out',
                         'member.credit_transferred_in', 'member.credit_removed')
    union all
    -- Decision 36 (a): staff returned what a late cancel took (staff only). The
    -- credit itself rides the cancellation row, which claims its ledger entry.
    select al.created_at as at, 'credit_returned' as kind,
           'Credit returned by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(': ' || nullif(al.after->>'note', ''), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.credit_returned_by_studio' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 35 (b): marked a no-show from the roster (staff only).
    select al.created_at as at, 'marked_no_show' as kind,
           'Marked no-show by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           nullif(al.after->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.marked_no_show' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id

    union all
    -- booked / waitlisted / free first
    select b.booked_at,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'reservation_hold'
                when b.status = 'waitlisted' then 'waitlisted'
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'free_first'
                else 'booked' end,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'Payment pending for ' || coalesce(o.name, 'a class')
                when b.status = 'waitlisted' then 'Joined the waitlist for ' || coalesce(o.name, 'a class')
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'Booked a free first class — ' || coalesce(o.name, 'a class')
                when b.payment_source = 'group' then
                     (select case when gb.is_host
                                  then 'Group booking — ' || coalesce(o.name, 'a class') || ' · ' || mp.name
                                  else 'Booked by ' || hm.first_name || ' · ' || mp.name end
                        from group_bookings gb
                        join group_purchases gpu on gpu.id = gb.group_purchase_id
                        join membership_plans mp on mp.id = gpu.plan_id
                        join members hm on hm.id = gpu.host_member_id
                       where gb.booking_id = b.id)
                else 'Booked ' || coalesce(o.name, 'a class') end,
           case when b.payment_source = 'group' then
                  (select case when gb.is_host then (
                            select string_agg(coalesce(nullif(m2.first_name,''), m2.email), ', ')
                              from group_bookings gb2 join members m2 on m2.id = gb2.member_id
                             where gb2.group_purchase_id = gb.group_purchase_id and not gb2.is_host)
                          end
                     from group_bookings gb where gb.booking_id = b.id)
                when exists (select 1 from waitlist_offers wo where wo.booking_id = b.id and wo.outcome = 'accepted')
                then 'From the waitlist' end,
           b.credit_entry_id, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.status in ('booked','attended','no_show','cancelled','late_cancelled','waitlisted','pending_payment')
    union all
    -- cancelled (carries the cancellation_refund, or 0 "class used")
    select b.cancelled_at,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'hold_released_staff' else 'hold_released' end)
                when b.release_reason = 'studio_released' then 'studio_cancelled'
                when b.status = 'late_cancelled' or b.is_late_cancel then 'late_cancelled'
                else 'cancelled' end,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'Hold released by the studio' else 'Hold released, not paid' end)
                when b.release_reason = 'studio_released' then 'Studio cancelled ' || coalesce(o.name, 'a class')
                when b.status = 'late_cancelled' or b.is_late_cancel then 'Cancelled late — ' || coalesce(o.name, 'a class')
                else 'Cancelled ' || coalesce(o.name, 'a class') end,
           case when b.release_reason = 'studio_released' then 'Credit returned'
                when (b.status = 'late_cancelled' or b.is_late_cancel)
                     and not exists (select 1 from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund')
                then 'Class used' end,
           (select cl.id from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund' order by cl.created_at, cl.id limit 1),
           null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from audit_logs al
                        where al.action = 'booking.removed_by_staff' and al.entity_id = b.id)
    union all
    -- checked in / attended
    select ci.checked_in_at, 'attended',
           case when o.id is null then 'Attended a class (imported)' else 'Attended ' || o.name end,
           null, null::uuid, null, null, ci.occurrence_id, ci.booking_id, null
      from check_ins ci left join class_occurrences o on o.id = ci.occurrence_id
     where ci.member_id = p_member_id
    union all
    -- no-show
    select coalesce(b.no_show_at, o.ends_at, b.updated_at), 'no_show',
           'Did not attend ' || coalesce(o.name, 'a class'), null,
           null::uuid, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status = 'no_show'
    union all
    -- purchase / refund / failed payment (carries the matched grant/forfeit)
    select coalesce(p.paid_at, p.created_at),
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'refund'
                when p.status = 'failed' then 'payment_failed'
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'reservation_fee_kept'
                when p.kind = 'reservation_fee' then 'reservation_fee_paid'
                else 'purchase' end,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'Refund — ' || coalesce(p.description, 'a payment')
                when p.status = 'failed' then 'Payment failed — ' || coalesce(p.description, 'a payment')
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'Reservation fee kept'
                when p.kind = 'reservation_fee' then 'Reservation fee paid'
                else 'Bought ' || coalesce(p.description, 'a plan') end,
           null,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded')
                then (select ledger_id from pay_forfeit pf where pf.payment_id = p.id)
                when p.status = 'failed' then null
                else (select ledger_id from pay_grant pg where pg.payment_id = p.id) end,
           case when p.refunded_at is not null then coalesce(p.refunded_cents, p.amount_cents) else p.amount_cents end,
           p.currency, null::uuid, p.booking_id, p.membership_id
      from payments p where p.member_id = p_member_id
    union all
    -- rescheduled / instructor changed, for occurrences the member holds a live booking on
    select oe.at,
           case when oe.kind = 'moved' then 'rescheduled' else 'instructor_changed' end,
           case when oe.kind = 'moved' then 'Class rescheduled — ' || coalesce(o.name, 'a class')
                else 'Instructor changed — ' || coalesce(o.name, 'a class') end,
           null, null::uuid, null, null, oe.occurrence_id, null, null
      from occurrence_events oe left join class_occurrences o on o.id = oe.occurrence_id
     where oe.kind in ('moved','instructor_changed')
       and exists (select 1 from bookings b where b.occurrence_id = oe.occurrence_id
                    and b.member_id = p_member_id and b.status <> 'cancelled')
    union all
    -- message_sent (staff only)
    select coalesce(msg.sent_at, msg.updated_at), 'message_sent', 'Message sent', msg.subject,
           null::uuid, null, null, null, null, null
      from messages msg
     where msg.member_id = p_member_id and v_is_staff and msg.status in ('queued','sent')
    union all
    -- contacted (staff only) — a task contacted the old way (no member_contacts
    -- row). A task linked to a contact (contact_id set) shows via the arm below.
    select mt.contacted_at, 'contacted', 'Contacted', mt.reason,
           null::uuid, null, null, null, null, null
      from member_tasks mt
     where mt.member_id = p_member_id and v_is_staff
       and mt.status = 'contacted' and mt.contacted_at is not null
       and mt.contact_id is null
    union all
    -- Decision 79: retention outreach logged in member_contacts (staff only).
    select mc.contacted_at, 'contacted',
           case when mc.method = 'email' then 'Emailed'
                when mc.method = 'viber' then 'Contacted (Viber)'
                when mc.method = 'call'  then 'Called'
                else 'Contacted (in person)' end
             || coalesce(' by ' || nullif(pr.full_name, ''), ''),
           mc.subject,
           null::uuid, null, null, null, null, null
      from member_contacts mc
      left join profiles pr on pr.id = mc.staff_id
     where mc.member_id = p_member_id and v_is_staff
    union all
    -- Decision 83 (a): a plan that ended (expired, or ended by staff) — NOT
    -- a refund, which tells its own story. Claims the end-forfeit ledger row
    -- so it is not also a bare "Credit adjustment"; unused = classes forfeited.
    select coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz), 'plan_ended', 'Plan ended', null,
           (select cl.id from led cl
             where cl.membership_id = ms2.id and cl.reason = 'manual' and cl.delta < 0
               and cl.id not in (select ledger_id from pay_forfeit)
             order by cl.created_at desc, cl.id desc limit 1),
           null, null, null::uuid, null, ms2.id
      from memberships ms2
     where ms2.member_id = p_member_id
       and ms2.status in ('cancelled','expired')
       and coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz) is not null
       and not exists (select 1 from payments p where p.membership_id = ms2.id
                        and (p.refunded_at is not null or p.status in ('refunded','partially_refunded')))
    union all
    -- Decision 103(e): reservation credit granted (attended, on-time cancel, or a
    -- lost seat). From member_credits, which the Journey did not read before.
    select mc.created_at, 'reservation_credit_back', 'Fee credited back', null::text,
           null::uuid, mc.amount_cents, mc.currency::text, null::uuid, mc.booking_id, null::uuid
      from member_credits mc
     where mc.member_id = p_member_id and mc.voided_at is null
       and mc.reason in ('reservation_credit', 'reservation_lost_seat')
    union all
    -- Decision 103(e): a released hold re-booked after the payment, or a
    -- reservation covered by credit. From audit_logs (entity = the booking).
    select al.created_at,
           case when al.action = 'reservation.credit_used' then 'reservation_credit_used'
                else 'reservation_restored' end,
           case when al.action = 'reservation.credit_used' then 'Credit used for a reservation'
                else 'Seat restored after payment' end,
           null::text, null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.entity_table = 'bookings'
       and al.action in ('reservation.restored', 'reservation.repaired', 'reservation.credit_used')
       and exists (select 1 from bookings b where b.id = al.entity_id and b.member_id = p_member_id)
  ),
  claimed as (select distinct ledger_id from ev where ledger_id is not null),
  -- ledger rows no event claims: complimentary grants, manual adjustments,
  -- lockout, merch. Shown as their own credit lines.
  adj as (
    select l.created_at as at,
           case when l.reason = 'booking' then 'credit_used'
                when l.delta >= 0 then 'credits_added' else 'credit_adjustment' end as kind,
           case when l.reason = 'booking' then 'Class credit used'
                when l.reason = 'cancellation_refund' then 'Credit returned'
                when l.delta >= 0 then 'Credits added' else 'Credit adjustment' end as title,
           null::text as detail, l.id as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, l.booking_id, l.membership_id
      from led l where l.id not in (select ledger_id from claimed where ledger_id is not null)
  ),
  all_rows as (
    select * from ev
    union all
    select * from adj
  )
  select
    x.at, x.kind, x.title, x.detail,
    coalesce(l.delta, 0) as credit_delta,
    coalesce(l.bal,
             (select l2.bal from led l2 where l2.created_at <= x.at order by l2.created_at desc, l2.id desc limit 1),
             0) as balance_after,
    x.amount_cents, x.currency, x.occurrence_id, x.booking_id, x.membership_id,
    -- Decision 83. plan_name: the plan a booking drew from, a cancellation or a
    -- no-show consumed/returned to, or the ended plan. null on every other kind.
    case when x.kind in ('booked','cancelled','late_cancelled','studio_cancelled','no_show','plan_ended')
         then mp.name end as plan_name,
    -- due_cents: a LIVE unpaid drop-in booking only — the cheapest active public
    -- drop_in plan price, what Pay-now charges (bookings store no per-row price).
    case when x.kind = 'booked' and exists (
           select 1 from bookings b
            where b.id = x.booking_id and b.payment_source = 'drop_in' and b.status = 'booked'
              and not exists (select 1 from payments p
                               where p.booking_id = b.id and p.status in ('succeeded','partially_refunded')))
         then (select dp.price_cents from membership_plans dp
                where dp.studio_id = v_studio and dp.type = 'drop_in'
                  and dp.visibility = 'public' and dp.status = 'active'
                order by dp.price_cents asc, dp.sort_order asc, dp.id limit 1)
         end as due_cents,
    -- is_free_first: true on a free-first comp booking AND on its later cancel /
    -- no-show rows, so the helper can say "Free class used" / "Free class kept".
    (x.booking_id is not null and exists (
       select 1 from bookings b join guest_passes gp on gp.guest_booking_id = b.id
        where b.id = x.booking_id and b.payment_source = 'comp' and gp.host_member_id is null))
      as is_free_first,
    -- Decision 83 (a): the class instant + instructor, for the "{Day} {date},
    -- {time} with {instructor}" line (rowLine renders in the studio timezone).
    occ.starts_at as occurrence_start,
    nullif(split_part(coalesce(inst.display_name, ''), ' ', 1), '') as instructor_first,
    -- credits_left_after: the plan balance after this row. A no-show and a late
    -- cancel that used the credit carry no ledger of their own (the credit was
    -- spent at booking), so read that booking's consume row; a late cancel that
    -- refunded (consumes-off) has a refund ledger row, so coalesce keeps it. null
    -- = no plan credit touched (free first, unlimited, drop-in, money rows).
    case when x.kind in ('no_show','late_cancelled')
         then coalesce(l.membership_bal,
                       (select l2.membership_bal from led l2 join bookings b2 on b2.credit_entry_id = l2.id
                         where b2.id = x.booking_id))
         else l.membership_bal end as credits_left_after,
    -- payment_method / recorded_by_name: the money row's own payment (lateral,
    -- keyed on member + the arm's `at`). recorded_by is null for an online
    -- payment, so recorded_by_name is null unless it was taken at the desk.
    pm.method as payment_method,
    rec.full_name as recorded_by_name,
    case when x.kind = 'purchase' then coalesce(mp.credits, mp.credits_per_period) end as plan_classes,
    case when x.kind = 'purchase' then ms.expires_on end as plan_valid_to,
    case when x.kind = 'plan_ended' then abs(coalesce(l.delta, 0)) end as unused_credits,
    -- Decision 83 (a) follow-up: the booking's own payment_source (comp / drop_in /
    -- class_pack / membership / group), null for a non-booking row; and whether a
    -- booking row has a succeeded or partially_refunded payment, null otherwise.
    -- rowLine reads these to say "Complimentary" vs "Drop-in, paid" vs "due".
    (select b.payment_source::text from bookings b where b.id = x.booking_id) as payment_source,
    case when x.booking_id is not null
         then exists (select 1 from payments p
                       where p.booking_id = x.booking_id and p.status in ('succeeded','partially_refunded'))
         end as is_paid
  from all_rows x
  left join led l on l.id = x.ledger_id
  left join memberships ms on ms.id = x.membership_id
  left join membership_plans mp on mp.id = ms.plan_id
  left join class_occurrences occ on occ.id = x.occurrence_id
  left join instructors inst on inst.id = occ.instructor_id
  left join lateral (
    select p2.method, p2.recorded_by
      from payments p2
     where x.kind in ('purchase','refund','payment_failed')
       and p2.member_id = p_member_id
       and coalesce(p2.paid_at, p2.created_at) = x.at
     order by p2.id limit 1) pm on true
  left join profiles rec on rec.id = pm.recorded_by
  where x.at is not null and x.at::date between p_from and p_to
  order by x.at desc, x.kind;
end $function$;
-- re-issued from 20260834330000_decision134lm_creator_reminders_and_emails.sql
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
  -- Decision 138 (j): the morning summary's sample schedule, HTML part.
  v_sample_html text;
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
    -- Audit wording fixes, 7 Dec (2) and (4): the new creator tokens for a test send.
    'winners_words', creator_winners_words(cc.winners_per_round),
    'deliverables_words', creator_deliverables_words(cc.deliverables),
    'waiting_line', 'We''re waiting for a few more creators to join and will confirm by '
                    || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                    || '. If it does not fill in time, your free class stays yours and you can pick another session straight away.',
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
    -- Decision 134 (l) part 8.
    'due_phrase', 'is due on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due_phrase', 'are due on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due', to_char(v_cday + 7, 'FMDay FMDD FMMonth'),
    'deliverables_line', creator_deliverables_line(coalesce(cc.deliverables, array['reel', 'feed_post'])),
    'step_name', 'post',
    'fix_note_text', v_cnote,
    'fix_note_html', message_paragraphs_html(v_cnote),
    'not_selected_line', case when v_cline is null then '' else v_cline || E'\n\n' end,
    'not_selected_html', case when v_cline is null then '' else '<p>' || v_cline || '</p>' end,
    -- Step 53 (134 (c) note): the Intro Offer line and button, from the plan.
    'intro_offer_line', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_line',
    'intro_offer_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_html',
    'intro_offer_button', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button',
    'intro_offer_button_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button_html',
    'valid_until', to_char(v_cday + coalesce(cc.prize_validity_days, 30), 'FMDay FMDD FMMonth'),
    'note_text', 'The Reels for your last two visits did not come in, so we have ended the prize early.',
    -- Decision 134 (j): the creator reminder and confirmation sample tokens.
    'when_word', 'tomorrow',
    'with_coach', coalesce(' with ' || (select nullif(split_part(btrim(i.display_name), ' ', 1), '')
                                          from instructors i where i.studio_id = p_studio_id and i.status = 'active'
                                         order by i.display_name limit 1), ''),
    -- Decision 136: the studio's own address, as the creator reminder prints it.
    'address_line', coalesce(' The studio is at ' || (select location_address_line(l.id) from locations l
                                                      where l.studio_id = p_studio_id and l.status = 'active'
                                                      order by l.is_primary desc, l.created_at limit 1) || '.', ''),
    'confirm_line', ' We''ll confirm by ' || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth') || '.',
    'cancel_line', 'Cancel by ' || fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
                   || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                   || ' on your creator page if you cannot make it. After that, or if you do not come, '
                   || 'your free creator class is used and cannot be rebooked.');

  -- Decision 138 (j): the sample schedule's HTML part, built once.
  v_sample_html := '<p>' || fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked<br>'
                || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || '<br>'
                || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session</p>';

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
    'offer_line', first_class_offer_line_run(p_studio_id),
    'unsubscribe_url', member_portal_url(p_studio_id, '/unsubscribe/preview'),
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
    -- Decision 140 part 2: the reworded availability reminder's tokens.
    'due_date', to_char((now() + interval '3 days') at time zone v_tz, 'FMDD FMMonth'),
    'availability_url', instructor_portal_url(p_studio_id, '/instructor/availability'),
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
    'problem', 'it took 3.1 seconds to load', 'since', '9:30 AM')
  -- Decision 138 (j): the morning summary's sample, with a flex class still
  -- short of its minimum and a creator session.
  || jsonb_build_object(
    'n_classes', 3, 'n_booked', 7, 'day_counts', '3 classes, 7 booked',
    'schedule_text', fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked' || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                  || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session',
    'schedule_html', v_sample_html, 'schedule_table_html', v_sample_html,
    'attention_text', 'Mari Santos: has an active plan but is still marked lead',
    'attention_html', '<p>Mari Santos: has an active plan but is still marked lead</p>',
    'dashboard_url', coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com') || '/')
  -- Decision 138 (l): two classes deciding tonight at 8:00 PM (or 20:00).
  || jsonb_build_object(
    'deciding_text', 'Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more' || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ben · 0/6 booked · needs 2 more',
    'deciding_html', '<p>Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'</p>\n<p>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more<br>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || E' Reformer Flow · Ben · 0/6 booked · needs 2 more</p>\n');
end $function$;
-- re-issued from 20260833980000_decision134b_creator_deliverables.sql
CREATE OR REPLACE FUNCTION public.convert_keep_sweep(p_studio_id uuid, p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  st studio_settings%rowtype;
  s  studios%rowtype;
  v_offer membership_plans%rowtype;
  v_tz text; v_fmt text; v_now_date date;
  v_plans text; v_book text; v_buy text;
  v_offer_name text; v_offer_price text; v_offer_detail text;
  r record;
  v_iw jsonb; v_ends timestamptz; v_end_date date;
  v_attended boolean; v_noshow boolean; v_notpurch boolean;
  v_class_date date; v_when text; v_offer_ends text;
  v_payload jsonb; v_sched timestamptz;
  km record; v_newer boolean; v_has_active boolean; v_mend date; v_auto boolean;
  v_kbuy text; v_kpayload jsonb;
  v_atrisk_tpl text; v_unconv_tpl text;
  n int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;

  select * into st from studio_settings where studio_id = p_studio_id;
  if not found or not (coalesce(st.convert_sequence_enabled, false)
                       or coalesce(st.keep_sequence_enabled, false)
                       or coalesce(st.retention_tasks_enabled, false)) then
    return jsonb_build_object('queued', 0);
  end if;
  select * into s from studios where id = p_studio_id;
  v_tz  := s.timezone;
  v_fmt := coalesce(st.time_format, '24h');
  v_now_date := (p_now at time zone v_tz)::date;

  v_plans := member_portal_url(p_studio_id, '/account/plan');
  v_book  := member_portal_url(p_studio_id, '/book');
  if st.intro_offer_plan_id is not null then
    select * into v_offer from membership_plans where id = st.intro_offer_plan_id;
  end if;
  if v_offer.id is not null then
    v_buy        := member_portal_url(p_studio_id, '/buy/' || v_offer.id::text);
    v_offer_name := v_offer.name;
    v_offer_price  := fmt_money(v_offer.price_cents, v_offer.currency);
    v_offer_detail := plan_card_detail(v_offer.id);
  else
    v_buy        := v_plans;
    v_offer_name := 'a membership';
    v_offer_price := ''; v_offer_detail := '';
  end if;

  if coalesce(st.retention_tasks_enabled, false) or coalesce(st.keep_sequence_enabled, false) then
    insert into job_runs (job_key, run_for, status)
    values ('health_refresh:' || p_studio_id::text, v_now_date, 'done')
    on conflict (job_key, run_for) do nothing;
    if found then perform refresh_studio_health(p_studio_id); end if;
  end if;

  -- Decision 78 (d): the signed-up-but-never-booked nudge. A member who joined,
  -- has never held a booking, and is still free-first eligible gets one email at
  -- day 1 and again at day 7 if nothing is booked. It asks for a booking rather
  -- than following a class, so it runs BEFORE the opening skip below and sends
  -- even before the studio has opened, as long as there are published bookable
  -- classes to pick from. Capped per studio per night, oldest sign-ups first; the
  -- WHERE excludes anyone already sent this step, so the cap counts new emails and
  -- the newest never starve behind an already-emailed older cohort.
  if coalesce(st.convert_sequence_enabled, false)
     and exists (select 1 from class_occurrences o
                  where o.studio_id = p_studio_id and o.status = 'scheduled' and not o.hidden_from_members
                    and o.starts_at > p_now and month_published(p_studio_id, o.starts_at)) then
    v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
    for r in
      select m.id as member_id,
             coalesce(nullif(m.first_name, ''), 'there') as first_name,
             case when m.joined_on <= v_now_date - 7 then 7 else 1 end as step
        from members m
       where m.studio_id = p_studio_id
         and m.deleted_at is null
         and m.joined_on is not null
         and m.joined_on <= v_now_date - 1
         and not exists (select 1 from bookings b where b.member_id = m.id)
         and coalesce((free_first_eligibility_run(p_studio_id, m.id, null) ->> 'ok')::boolean, false)
         and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
         and not exists (select 1 from notifications nx
                          where nx.dedupe_key = 'convert_book_first:'
                            || (case when m.joined_on <= v_now_date - 7 then '7' else '1' end)
                            || ':' || m.id::text)
       order by m.joined_on asc, m.id
       limit greatest(coalesce(st.convert_book_first_daily_cap, 30), 0)
    loop
      v_payload := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name,
        'book_url', v_book, 'plans_url', v_plans);
      if queue_notification(p_studio_id, r.member_id, 'convert_book_first', v_payload,
            'convert_book_first:' || r.step::text || ':' || r.member_id::text, v_sched) is not null then n := n + 1; end if;
    end loop;
  end if;

  -- Decision 14(c): a studio that has not opened yet (no attended/checked-in
  -- class, or its first is still ahead) gets no convert/keep/retention action —
  -- nobody can have drifted before a class has run. The health refresh above
  -- still runs; member_health now returns insufficient_history for its members.
  if studio_opened_on(p_studio_id) is null
     or studio_opened_on(p_studio_id) > v_now_date then
    return jsonb_build_object('queued', n, 'skipped', 'not_opened');
  end if;

  select coalesce(ov.body, df.text_body) into v_unconv_tpl
    from notification_templates df
    left join notification_templates_overrides ov on ov.studio_id = p_studio_id and ov.key = 'task_unconverted_message'
   where df.key = 'task_unconverted_message';
  select coalesce(ov.body, df.text_body) into v_atrisk_tpl
    from notification_templates df
    left join notification_templates_overrides ov on ov.studio_id = p_studio_id and ov.key = 'task_at_risk_message'
   where df.key = 'task_at_risk_message';

  if coalesce(st.convert_sequence_enabled, false) then
  for r in
    select b.id as booking_id, b.member_id, b.status as bstatus,
           o.id as occ_id, o.starts_at, o.ends_at,
           coalesce(ct.name, 'your class') as class_name,
           split_part(coalesce(i.display_name, ''), ' ', 1) as instr_first,
           coalesce(nullif(m.first_name, ''), 'there') as first_name
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
      left join instructors i on i.id = o.instructor_id
      join members m on m.id = b.member_id
     where b.studio_id = p_studio_id
       and b.payment_source = 'comp'
       and m.deleted_at is null
       and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
       and not exists (select 1 from guest_passes gp
                        where gp.guest_booking_id = b.id and gp.host_member_id is not null)
  loop
    v_notpurch := not exists (select 1 from memberships ms where ms.member_id = r.member_id);
    v_attended := r.bstatus = 'attended'
                  or exists (select 1 from check_ins ci where ci.booking_id = r.booking_id);
    v_noshow   := r.bstatus = 'no_show';
    v_class_date := (r.starts_at at time zone v_tz)::date;
    v_iw   := intro_window(r.member_id, p_now);
    v_ends := nullif(v_iw ->> 'ends_at', '')::timestamptz;
    v_end_date := (v_ends at time zone v_tz)::date;
    v_when := to_char(r.starts_at at time zone v_tz, 'FMDay FMDD Mon') || ' at ' || fmt_clock(r.starts_at, v_tz, v_fmt);
    v_offer_ends := case when v_ends is not null then to_char(v_ends at time zone v_tz, 'FMDD Mon YYYY') else '' end;

    v_payload := jsonb_build_object(
      'first_name', r.first_name, 'studio_name', s.name,
      'class_name', r.class_name, 'when', v_when, 'occurrence_id', r.occ_id,
      'instructor_first_name', coalesce(nullif(r.instr_first, ''), 'your instructor'),
      'offer_plan_name', v_offer_name, 'offer_price', v_offer_price, 'offer_detail', v_offer_detail,
      'offer_ends', v_offer_ends, 'buy_url', v_buy,
      'plans_url', v_plans, 'book_url', v_book, 'offer_plan_id', v_offer.id);

    if r.bstatus = 'booked' and v_class_date = v_now_date + 1 then
      v_sched := quiet_hours_shift((v_now_date + time '18:00') at time zone v_tz, v_tz);
      if queue_notification(p_studio_id, r.member_id, 'convert_before_class', v_payload,
            'convert_before_class:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
    end if;

    if v_noshow and v_notpurch and v_now_date = v_class_date + 1 then
      v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
      if queue_notification(p_studio_id, r.member_id, 'convert_missed_you', v_payload,
            'convert_missed_you:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
    end if;

    if v_attended and v_notpurch then
      -- Decision 142: a member who gets the first class offer does not also get this.
      if p_now >= r.ends_at + interval '2 hours' and p_now < r.ends_at + interval '26 hours'
         and not coalesce(first_class_offer_takes_over_run(r.member_id, r.booking_id), false) then
        v_sched := quiet_hours_shift(r.ends_at + interval '2 hours', v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_after_class', v_payload,
              'convert_after_class:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
      end if;
      if v_now_date = v_class_date + 3 then
        v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_day3', v_payload,
              'convert_day3:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
      end if;
      if v_now_date = v_class_date + 7 then
        v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_day7', v_payload,
              'convert_day7:' || r.booking_id::text, v_sched) is not null then n := n + 1; end if;
        insert into member_tasks (studio_id, member_id, kind, reason, suggested_message, assigned_role)
        values (p_studio_id, r.member_id, 'unconverted_day7',
                'Free class ' || (v_now_date - v_class_date) || ' days ago, not yet booked again',
                replace(replace(replace(v_unconv_tpl, '{first_name}', r.first_name), '{studio_name}', s.name), '{offer_plan_name}', v_offer_name),
                st.retention_tasks_to)
        on conflict (member_id, kind) where status = 'open' do nothing;
      end if;
      if v_offer.id is not null and v_ends is not null and v_now_date = v_end_date then
        v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
        if queue_notification(p_studio_id, r.member_id, 'convert_last_day', v_payload,
              'convert_last_day:' || r.booking_id::text || ':' || v_end_date::text, v_sched) is not null then n := n + 1; end if;
      end if;
    end if;
  end loop;
  end if;

  if coalesce(st.keep_sequence_enabled, false) then
    v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
    for km in
      select ms.id as mid, ms.member_id, ms.plan_id, ms.status, ms.starts_on,
             ms.expires_on, ms.current_period_end, ms.credits_remaining,
             ms.auto_renew, ms.stripe_subscription_id,
             pl.name as plan_name, pl.type as plan_type, pl.status as plan_status,
             coalesce(nullif(m.first_name, ''), 'there') as first_name
        from memberships ms
        join membership_plans pl on pl.id = ms.plan_id
        join members m on m.id = ms.member_id
       where ms.studio_id = p_studio_id and m.deleted_at is null
         and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
    loop
      v_mend := coalesce(km.expires_on, (km.current_period_end at time zone v_tz)::date);
      v_auto := coalesce(km.auto_renew, false) or km.stripe_subscription_id is not null;
      v_newer := exists (select 1 from memberships ms2
                          where ms2.member_id = km.member_id and ms2.id <> km.mid
                            and ms2.status = 'active'
                            and coalesce(ms2.starts_on, '-infinity'::date) >= coalesce(km.starts_on, '-infinity'::date));
      v_has_active := exists (select 1 from memberships ms2
                               where ms2.member_id = km.member_id and ms2.status = 'active'
                                 and coalesce(ms2.expires_on, 'infinity'::date) > v_now_date);
      v_kbuy := case when coalesce(km.plan_status, 'active') <> 'archived'
                     then member_portal_url(p_studio_id, '/buy/' || km.plan_id::text)
                     else v_plans end;
      v_kpayload := jsonb_build_object(
        'first_name', km.first_name, 'studio_name', s.name,
        'plan_name', km.plan_name,
        'expires_on', case when v_mend is not null then to_char(v_mend, 'FMDD Mon YYYY') else '' end,
        'credits_left', coalesce(km.credits_remaining, 0),
        'buy_url', v_kbuy, 'book_url', v_book, 'schedule_url', v_book);

      if km.plan_type = 'recurring' and not v_auto and km.status in ('active', 'past_due')
         and not v_newer and v_mend is not null then
        if v_now_date = v_mend - 7 and queue_notification(p_studio_id, km.member_id, 'keep_renew_7',
              v_kpayload, 'keep_renew_7:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend - 1 and queue_notification(p_studio_id, km.member_id, 'keep_renew_1',
              v_kpayload, 'keep_renew_1:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend and queue_notification(p_studio_id, km.member_id, 'keep_renew_0',
              v_kpayload, 'keep_renew_0:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend + 3 and not v_has_active
           and queue_notification(p_studio_id, km.member_id, 'keep_lapsed_3',
              v_kpayload, 'keep_lapsed_3:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
      end if;

      if km.credits_remaining > 0 and km.expires_on is not null
         and km.status = 'active' and not v_newer then
        if v_now_date = km.expires_on - 7 and queue_notification(p_studio_id, km.member_id, 'keep_credits_7',
              v_kpayload, 'keep_credits_7:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = km.expires_on - 2 and queue_notification(p_studio_id, km.member_id, 'keep_credits_2',
              v_kpayload, 'keep_credits_2:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
      end if;

      if v_mend is not null and not v_has_active
         and not exists (select 1 from memberships ms3
                          where ms3.member_id = km.member_id
                            and coalesce(ms3.starts_on, '-infinity'::date) > v_mend) then
        if v_now_date = v_mend + 30 and queue_notification(p_studio_id, km.member_id, 'keep_winback_30',
              v_kpayload, 'keep_winback_30:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
        if v_now_date = v_mend + 60 and queue_notification(p_studio_id, km.member_id, 'keep_winback_60',
              v_kpayload, 'keep_winback_60:' || km.mid::text, v_sched) is not null then n := n + 1; end if;
      end if;
    end loop;
  end if;

  if coalesce(st.retention_tasks_enabled, false) then
    update member_tasks mt
       set status = 'dismissed', closed_at = now(), close_note = 'recovered'
     where mt.studio_id = p_studio_id and mt.status = 'open'
       and mt.kind in ('at_risk', 'drifting_fyi')
       and ( coalesce((select m.health_band from members m where m.id = mt.member_id), 'new') in ('healthy', 'new')
          or exists (select 1 from check_ins ci where ci.member_id = mt.member_id and ci.checked_in_at > mt.created_at) );

    for km in
      select m.id as member_id, m.health_band as hb, m.health_reason as hr,
             coalesce(nullif(m.first_name, ''), 'there') as first_name
        from members m
       where m.studio_id = p_studio_id and m.status <> 'archived'
         and m.health_band in ('at_risk', 'drifting')
         and not coalesce(member_is_creator_only(m.id), false)  -- Decision 134 (b)
    loop
      if km.hb = 'at_risk' then
        insert into member_tasks (studio_id, member_id, kind, reason, suggested_message, assigned_role)
        values (p_studio_id, km.member_id, 'at_risk', km.hr,
                replace(replace(v_atrisk_tpl, '{first_name}', km.first_name), '{studio_name}', s.name),
                st.retention_tasks_to)
        on conflict (member_id, kind) where status = 'open' do nothing;
      elsif km.hb = 'drifting' then
        if not exists (select 1 from notifications nx where nx.member_id = km.member_id
                        and nx.template_key = 'keep_drifting' and nx.created_at > p_now - interval '30 days') then
          v_sched := quiet_hours_shift((v_now_date + time '10:00') at time zone v_tz, v_tz);
          if queue_notification(p_studio_id, km.member_id, 'keep_drifting',
                jsonb_build_object('first_name', km.first_name, 'studio_name', s.name, 'schedule_url', v_book, 'book_url', v_book),
                'keep_drifting:' || km.member_id::text || ':' || v_now_date::text, v_sched) is not null then n := n + 1; end if;
        end if;
        insert into member_tasks (studio_id, member_id, kind, reason, suggested_message, assigned_role)
        values (p_studio_id, km.member_id, 'drifting_fyi', km.hr, null, st.retention_tasks_to)
        on conflict (member_id, kind) where status = 'open' do nothing;
      end if;
    end loop;
  end if;

  return jsonb_build_object('queued', n);
end $function$;
-- re-issued from 20260833980000_decision134b_creator_deliverables.sql
CREATE OR REPLACE FUNCTION public.campaign_audience(p_studio_id uuid, p_filter jsonb)
 RETURNS TABLE(member_id uuid, first_name text, last_name text, email text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_plan   text := nullif(p_filter ->> 'plan_state', '');
  v_health text := nullif(p_filter ->> 'health', '');
  v_joined int  := nullif(p_filter ->> 'joined_days', '')::int;
  v_sit    text := nullif(p_filter ->> 'situation', '');  -- Decision 142 part 7
  v_tz text; v_today date;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'campaigns are for owners and managers' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;

  return query
  select o.id, o.first_name, o.last_name, o.email
    from member_plan_overview(p_studio_id) o
    join members m on m.id = o.id
   where m.marketing_opt_in = true
     and m.marketing_unsubscribed_at is null
     and m.archived_at is null
     and m.deleted_at is null
     and not m.is_test_account
     and not coalesce(o.creator_only, false)  -- Decision 134 (b)
     and nullif(m.email, '') is not null
     and (v_plan   is null or o.plan_state = v_plan)
     and (v_health is null or o.health_band = v_health)
     and (v_joined is null or m.joined_on >= v_today - v_joined)
     and (v_sit is null or campaign_situation_run(m.id, v_sit, now()));
end $function$;
revoke execute on function campaign_audience(uuid, jsonb) from public, anon;
grant  execute on function campaign_audience(uuid, jsonb) to authenticated, service_role;

-- ---- 11. The two emails ----------------------------------------------------------
-- Prices are never typed: {offer_line} is built from the studio's setting and plans.
insert into notification_templates (key, subject, text_body, html_body, note) values
('first_class_offer', '{first_name}, a thank you for your first class',
'Hi {first_name},

Thank you for coming to {class_name}! To say thank you, here is {offer_line}, until {offer_ends}.

It is already applied when you choose a plan in the app. Nothing to type.

[See the plans]({plans_url}){button}

{studio_name}

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p><p>Thank you for coming to {class_name}! To say thank you, here is {offer_line}, until {offer_ends}.</p><p>It is already applied when you choose a plan in the app. Nothing to type.</p><p><a href="{plans_url}">See the plans</a></p><p>{studio_name}</p><p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>',
'Decision 142. About 2 hours after a member''s first class, when the studio has the first class offer on. Marketing consent only.'),
('first_class_offer_reminder', '{first_name}, your first class offer ends {offer_ends}',
'Hi {first_name},

A little reminder: {offer_line} ends {offer_ends}.

It is already applied when you choose a plan in the app.

[See the plans]({plans_url}){button}

{studio_name}

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p><p>A little reminder: {offer_line} ends {offer_ends}.</p><p>It is already applied when you choose a plan in the app.</p><p><a href="{plans_url}">See the plans</a></p><p>{studio_name}</p><p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>',
'Decision 142. Once, 12 hours before the first class offer ends, only if it is unused.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body_text, v.body_html
  from studios s
 cross join (values
  ('first_class_offer', '{first_name}, thank you for your first class!',
'Hi {first_name},

Thank you for joining us for {class_name}! We loved having you on the reformer.

To say thank you, here is {offer_line}, until {offer_ends}.

It is already applied when you choose a plan in the app, so there is nothing to type.

[See the plans]({plans_url}){button}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'Hi {first_name},

Thank you for joining us for {class_name}! We loved having you on the reformer.

To say thank you, here is {offer_line}, until {offer_ends}.

It is already applied when you choose a plan in the app, so there is nothing to type.

See the plans: {plans_url}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p>
<p>Thank you for joining us for {class_name}! We loved having you on the reformer.</p>
<p>To say thank you, here is {offer_line}, until {offer_ends}.</p>
<p>It is already applied when you choose a plan in the app, so there is nothing to type.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plans_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">See the plans</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>'),
  ('first_class_offer_reminder', '{first_name}, your thank you offer ends {offer_ends}',
'Hi {first_name},

Just a little reminder: {offer_line} ends {offer_ends}.

It is already applied when you choose a plan in the app.

[See the plans]({plans_url}){button}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'Hi {first_name},

Just a little reminder: {offer_line} ends {offer_ends}.

It is already applied when you choose a plan in the app.

See the plans: {plans_url}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
'<p>Hi {first_name},</p>
<p>Just a little reminder: {offer_line} ends {offer_ends}.</p>
<p>It is already applied when you choose a plan in the app.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{plans_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">See the plans</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>')
 ) v(key, subject, body, body_text, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 12. The sweep rides the existing 15-minute group (no new start minute) -----
-- studiior-reminders (14,29,44,59) gains first_class_offer_sweep_all, so the
-- three-starts-per-minute rule (Decision 123 (a)) is untouched.
do $$
declare j bigint;
begin
  select jobid into j from cron.job where jobname = 'studiior-reminders';
  if j is null then raise exception 'studiior-reminders cron job not found'; end if;
  perform cron.alter_job(j, command := 'select run_cron_group(array[''sweep_instructor_class_reminders'',''sweep_peak_cutoff_reminders'',''first_class_offer_sweep_all''])');
end $$;

-- ---- 13. Grants, by OID ---------------------------------------------------------
do $$
declare p record; n int := 0;
begin
  for p in select oid::regprocedure as sig, proname from pg_proc
            where pronamespace = 'public'::regnamespace
              and proname in ('first_class_offer_send_at','first_class_offer_remind_at','first_class_offer_plan_ids_run',
                              'first_class_offer_line_run','first_class_offer_core_ok_run','first_class_offer_takes_over_run',
                              'first_class_offer_live_run','first_class_offer_sweep','first_class_offer_sweep_all',
                              'tg_first_class_offer_used','campaign_situation_run',
                              'my_first_class_offer','member_first_class_offer','first_class_offer_settings',
                              'first_class_offer_settings_save','first_class_offer_stats','campaign_situation_counts')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', p.sig);
    execute format('grant execute on function %s to service_role', p.sig);
    if p.proname in ('my_first_class_offer','member_first_class_offer','first_class_offer_settings',
                     'first_class_offer_settings_save','first_class_offer_stats','campaign_situation_counts') then
      execute format('grant execute on function %s to authenticated', p.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 17 then raise exception 'Decision 142 grants: expected 17 functions, matched %', n; end if;
end $$;

-- ---- 14. Assertions --------------------------------------------------------------
do $$
declare v_anon int; v_open int;
begin
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if v_anon <> 16 then raise exception 'Decision 142: the anon surface must stay sixteen, found %', v_anon; end if;
  select count(*) into v_open from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and proname in ('first_class_offer_core_ok_run','first_class_offer_sweep','first_class_offer_sweep_all',
                     'first_class_offer_live_run','campaign_situation_run','discount_code_check_run')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_open <> 0 then raise exception 'Decision 142: % internal functions are open to clients', v_open; end if;
  if not ('first_class_offer' = any (push_templates()) and 'first_class_offer_reminder' = any (push_templates())) then
    raise exception 'Decision 142: the offer templates are not push templates';
  end if;
  if (select count(*) from notification_templates where key in ('first_class_offer','first_class_offer_reminder')) <> 2 then
    raise exception 'Decision 142: the platform templates are missing';
  end if;
end $$;
