-- creates: wrapped_plan_buyable_run(uuid), wrapped_eligible_run(uuid, uuid, uuid), wrapped_offer_merge_run(jsonb, jsonb), wrapped_selling_run(uuid, uuid, uuid, boolean), my_wrapped_home(uuid), my_wrapped_selling(uuid), my_wrapped_open(uuid), wrapped_preview_selling(uuid, uuid)
-- re-issues: first_class_offer_live_run(uuid, timestamptz), tg_first_class_offer_used()
-- =============================================================================
-- Decision 152, build 3 of 8: Wrapped, the selling slides and the offer.
--
-- Adds: six nullable settings on the season (the offer and the goal mapping),
-- one small table (wrapped_offers), eight functions. Re-issues exactly two
-- existing functions, byte-faithfully from migration 424 (their only earlier
-- definition), so a live Wrapped offer reaches the same checkout reader as the
-- first class offer of Decision 142 and is marked used the same way:
--   first_class_offer_live_run   the original statement is kept whole inside a
--                                CTE; with no live Wrapped offer it returns
--                                exactly what it returned before.
--   tg_first_class_offer_used    two added blocks; the first class lines are
--                                untouched.
-- Nothing is added to anon (still exactly sixteen). No job, no email, no push.
-- The offer is a member-bound code in an 'offer' batch, exactly the shape of
-- the first class offer, so discount_code_check_run, the price path, the hold,
-- the redemption and the refund all run unchanged.
-- =============================================================================

-- ---- 1. The season's selling settings --------------------------------------------
-- All nullable. Every read is in coalesce: no percent, no hours or no plan
-- means there is no offer; a goal with no plan shows the total and no button.
alter table wrapped_seasons
  add column offer_pct int check (offer_pct is null or (offer_pct between 1 and 100)),
  add column offer_hours int check (offer_hours is null or (offer_hours between 1 and 720)),
  add column offer_plan_ids uuid[],
  add column goal_plan_1 uuid references membership_plans (id) on delete set null,
  add column goal_plan_2 uuid references membership_plans (id) on delete set null,
  add column goal_plan_3 uuid references membership_plans (id) on delete set null;

-- ---- 2. One Wrapped offer per member per season -------------------------------------
-- Written once, on the member's first open of their published Wrapped. The
-- percent, the plans and the end are copied here so a later change to the
-- season's settings never moves an offer already started.
create table wrapped_offers (
  id          uuid primary key default gen_random_uuid(),
  studio_id   uuid not null references studios (id) on delete cascade,
  season_id   uuid not null references wrapped_seasons (id) on delete cascade,
  member_id   uuid not null references members (id) on delete cascade,
  batch_id    uuid not null references discount_code_batches (id) on delete cascade,
  code_id     uuid not null references discount_codes (id) on delete cascade,
  pct         int not null check (pct between 1 and 100),
  plan_ids    uuid[] not null default '{}'::uuid[],
  offer_line  text not null,
  opened_at   timestamptz not null,
  expires_at  timestamptz not null,
  used_at     timestamptz,
  created_at  timestamptz not null default now(),
  unique (season_id, member_id),
  check (expires_at > opened_at)
);
create index wrapped_offers_member on wrapped_offers (member_id, expires_at);
create index wrapped_offers_code on wrapped_offers (code_id);
alter table wrapped_offers enable row level security;
create policy wrapped_offers_manager_read on wrapped_offers for select to authenticated
  using (coalesce(is_manager_up(studio_id), false));
revoke all on wrapped_offers from public, anon, authenticated;
grant select on wrapped_offers to authenticated;
grant all on wrapped_offers to service_role;

-- ---- 3. A plan a member can buy right now -------------------------------------------
-- The rule plan_buy_begin applies before it takes a payment: active, public, a
-- kind sold online, inside its sale window, not sold out, not full.
create function wrapped_plan_buyable_run(p_plan_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select mp.status = 'active' and mp.visibility = 'public'
           and mp.type in ('class_pack', 'drop_in', 'trial', 'recurring', 'group')
           and plan_sale_refusal_run(mp.id) is null
           and not coalesce(plan_sold_out_run(mp.id), false)
           and not (mp.max_active_members is not null and coalesce(ss.seat_caps_enabled, false)
                    and plan_seats_taken(mp.id) >= mp.max_active_members)
      from membership_plans mp
      left join studio_settings ss on ss.studio_id = mp.studio_id
     where mp.id = p_plan_id), false);
$$;

-- ---- 4. The cheap eligibility check ---------------------------------------------------
-- One member, one season: 1 or more checked-in classes in the season, not a
-- staff login, not a test account. The same rule as wrapped_attended_run and
-- wrapped_member_rows_run (build 1), read for one member instead of the whole
-- studio, so Home never runs the whole-studio calculation.
create function wrapped_eligible_run(p_studio_id uuid, p_season_id uuid, p_member_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1
      from members m
      join studios s on s.id = m.studio_id
      join wrapped_seasons ws on ws.id = p_season_id and ws.studio_id = s.id
      left join studio_settings st on st.studio_id = s.id
     where m.id = p_member_id and m.studio_id = p_studio_id
       and not coalesce(m.is_test_account, false)
       and not exists (select 1 from studio_staff ss
                        where ss.studio_id = m.studio_id and ss.user_id = m.user_id and ss.status = 'active')
       and exists (
         select 1
           from bookings b
           join class_occurrences o on o.id = b.occurrence_id
          where b.member_id = m.id and b.studio_id = p_studio_id
            and b.status = 'attended'
            and o.starts_at <= now()
            and o.starts_at >= (ws.starts_on::timestamp at time zone s.timezone)
            and o.starts_at < ((ws.ends_on + 1)::timestamp at time zone s.timezone)
            and (st.opened_on is null or (o.starts_at at time zone s.timezone)::date >= st.opened_on)));
$$;

-- ---- 5. Two live offers at once: the better price per plan --------------------------
-- A member can hold a first class offer and a Wrapped offer in the same days.
-- The first class offer stays the headline with every one of its own fields;
-- plan_ids becomes every plan either covers, plan_codes names the code that
-- gives the lower price for each plan (the first class offer on a tie), and
-- the Wrapped offer rides along in "more". The price is the database's own
-- arithmetic (promo_sale_cents, and the peso floor of Decision 142).
create function wrapped_offer_merge_run(p_first jsonb, p_wrapped jsonb)
returns jsonb language sql stable security definer set search_path = public as $$
  with ids as (
    select distinct x::uuid as id
      from jsonb_array_elements_text(coalesce(p_first -> 'plan_ids', '[]'::jsonb)
                                     || coalesce(p_wrapped -> 'plan_ids', '[]'::jsonb)) x),
  priced as (
    select mp.id,
           case when coalesce(p_first -> 'plan_ids', '[]'::jsonb) ? mp.id::text then
             case when nullif(p_first ->> 'amount_off_cents', '') is not null
                  then greatest(mp.price_cents - (p_first ->> 'amount_off_cents')::int, least(mp.price_cents, 2000))
                  else promo_sale_cents(mp.price_cents, coalesce((p_first ->> 'pct')::int, 0)) end
           end as first_cents,
           case when coalesce(p_wrapped -> 'plan_ids', '[]'::jsonb) ? mp.id::text then
             promo_sale_cents(mp.price_cents, coalesce((p_wrapped ->> 'pct')::int, 0))
           end as wrapped_cents
      from ids join membership_plans mp on mp.id = ids.id)
  select p_first || jsonb_build_object(
           'plan_ids', coalesce((select jsonb_agg(id order by id) from priced), '[]'::jsonb),
           'plan_codes', coalesce((
             select jsonb_object_agg(id::text,
                      case when wrapped_cents is not null and (first_cents is null or wrapped_cents < first_cents)
                           then p_wrapped ->> 'code' else p_first ->> 'code' end)
               from priced), '{}'::jsonb),
           'more', jsonb_build_array(p_wrapped));
$$;

-- ---- 6. The checkout reader (re-issue, Decision 142) -------------------------------
-- The original statement is the CTE "fc", unchanged. "wo" is a live Wrapped
-- offer read the same way. With no live Wrapped offer the result is fc alone.
create or replace function first_class_offer_live_run(p_member_id uuid, p_at timestamptz default now())
returns jsonb language sql stable security definer set search_path = public as $$
  with fc (j) as (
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
  ), wo (j) as (
  select jsonb_build_object(
           'offer_id', w.id, 'code', c.code, 'kind', 'percent', 'pct', w.pct,
           'amount_off_cents', null, 'plan_ids', to_jsonb(w.plan_ids),
           'offer_line', w.offer_line, 'expires_at', w.expires_at,
           'ends_label', to_char(w.expires_at at time zone s.timezone, 'FMDay FMDD Mon') || ' at '
                         || fmt_clock(w.expires_at, s.timezone, coalesce(st.time_format, '24h')),
           'source', 'wrapped')
    from wrapped_offers w
    join discount_codes c on c.id = w.code_id
    join studios s on s.id = w.studio_id
    left join studio_settings st on st.studio_id = w.studio_id
   where w.member_id = p_member_id and w.used_at is null and w.expires_at > p_at
     and c.cancelled_at is null
     and not exists (select 1 from discount_code_uses u where u.code_id = c.id and u.status = 'redeemed')
   order by w.expires_at desc, w.id
   limit 1
  )
  select case when (select j from wo) is null then (select j from fc)
              when (select j from fc) is null then (select j from wo)
              else wrapped_offer_merge_run((select j from fc), (select j from wo)) end
$$;

-- ---- 7. Marked used on purchase, restored on refund (re-issue, Decision 142) ----------
create or replace function tg_first_class_offer_used()
returns trigger language plpgsql security definer set search_path = public as $$
declare f first_class_offers%rowtype; v_plan text; w wrapped_offers%rowtype;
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
    -- Decision 152 (8): the Wrapped offer, one use per member.
    select * into w from wrapped_offers where code_id = new.code_id and used_at is null;
    if w.id is not null then
      update wrapped_offers set used_at = coalesce(new.redeemed_at, now()) where id = w.id;
      select name into v_plan from membership_plans where id = new.plan_id;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
      values (w.studio_id, null, 'wrapped_offer.used', 'members', w.member_id,
              jsonb_build_object('offer_id', w.id, 'detail', coalesce(v_plan, 'A plan') || ', ' || w.offer_line),
              coalesce(new.redeemed_at, now()));
    end if;
  elsif new.status = 'returned' and old.status is distinct from 'returned' then
    -- a full refund while the offer is still valid makes it usable again (P6)
    update first_class_offers set used_at = null where code_id = new.code_id and expires_at > now();
    update wrapped_offers set used_at = null where code_id = new.code_id and expires_at > now();
  end if;
  return new;
end $$;

-- ---- 8. What the selling slides need ----------------------------------------------------
-- The goal mapping (a plan only when a member can buy it), the offer, and
-- whether the member's plan really includes bringing a friend. Pure: it reads
-- and returns. p_sample is the staff preview: the season's settings with a
-- sample countdown, never a member's own offer.
create function wrapped_selling_run(p_studio_id uuid, p_season_id uuid, p_member_id uuid, p_sample boolean)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare ws wrapped_seasons%rowtype; w wrapped_offers%rowtype;
        v_pct int; v_hours int; v_ids uuid[]; v_names text[]; v_set boolean;
        v_offer jsonb; v_goal jsonb; v_friend boolean; v_used boolean;
begin
  select * into ws from wrapped_seasons where id = p_season_id and studio_id = p_studio_id;
  if not found then return null; end if;

  v_pct := coalesce(ws.offer_pct, 0);
  v_hours := coalesce(ws.offer_hours, 0);
  select coalesce(array_agg(mp.id order by mp.sort_order, mp.id), '{}'::uuid[]),
         coalesce(array_agg(mp.name order by mp.sort_order, mp.id), '{}'::text[])
    into v_ids, v_names
    from membership_plans mp
   where mp.studio_id = p_studio_id and mp.status = 'active'
     and mp.id = any (coalesce(ws.offer_plan_ids, '{}'::uuid[]));
  v_set := v_pct between 1 and 100 and v_hours >= 1 and coalesce(array_length(v_ids, 1), 0) >= 1;

  if coalesce(p_sample, false) then
    if v_set then
      v_offer := jsonb_build_object('pct', v_pct, 'plans', to_jsonb(v_names), 'plan_ids', to_jsonb(v_ids),
                                    'hours', v_hours, 'sample', true, 'started', false, 'live', true);
    end if;
  else
    select * into w from wrapped_offers where season_id = p_season_id and member_id = p_member_id;
    if found then
      v_used := w.used_at is not null
                or exists (select 1 from discount_code_uses u where u.code_id = w.code_id and u.status = 'redeemed');
      v_offer := jsonb_build_object(
        'pct', w.pct,
        'plans', coalesce((select to_jsonb(array_agg(mp.name order by mp.sort_order, mp.id))
                             from membership_plans mp where mp.id = any (w.plan_ids)), '[]'::jsonb),
        'plan_ids', to_jsonb(w.plan_ids),
        'started', true, 'expires_at', w.expires_at, 'used', v_used,
        'live', not v_used and w.expires_at > now()
                and not exists (select 1 from discount_codes c where c.id = w.code_id and c.cancelled_at is not null));
    elsif v_set then
      v_offer := jsonb_build_object('pct', v_pct, 'plans', to_jsonb(v_names), 'plan_ids', to_jsonb(v_ids),
                                    'hours', v_hours, 'started', false, 'live', true);
    end if;
  end if;

  select jsonb_agg(jsonb_build_object(
           'per_week', g.n, 'total', g.n * 52,
           'plan_id', case when mp.id is not null then mp.id end,
           'plan_name', case when mp.id is not null then mp.name end) order by g.n)
    into v_goal
    from (values (1, ws.goal_plan_1), (2, ws.goal_plan_2), (3, ws.goal_plan_3)) g (n, plan_id)
    left join membership_plans mp
           on mp.id = g.plan_id and mp.studio_id = p_studio_id
          and coalesce(wrapped_plan_buyable_run(mp.id), false);

  select coalesce((c ->> 'enabled')::boolean, false) and coalesce(c ->> 'state', '') = 'available'
    into v_friend
    from (select friend_invite_card_run(p_member_id) as c) q;

  return jsonb_build_object('goal', v_goal, 'offer', v_offer, 'friend', coalesce(v_friend, false), 'now', now());
end $$;

-- ---- 9. Home: is there a Wrapped for me? (cheap) ------------------------------------
-- The same answer my_wrapped gives about "is there one", without the figures.
create function my_wrapped_home(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_member uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  select m.id into v_member
    from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null
   order by m.created_at, m.id
   limit 1;
  if v_member is null then return null; end if;
  v_season := wrapped_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  if not coalesce(wrapped_eligible_run(p_studio_id, v_season, v_member), false) then return null; end if;
  return (select jsonb_build_object('kind', 'member',
            'season', jsonb_build_object('id', w.id, 'name', w.name, 'starts_on', w.starts_on,
                                         'ends_on', w.ends_on, 'status', coalesce(w.status, 'draft')))
            from wrapped_seasons w where w.id = v_season);
end $$;

-- ---- 10. The member's own selling data (a read) ----------------------------------------
create function my_wrapped_selling(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_member uuid; v_season uuid;
begin
  if auth.uid() is null then return null; end if;
  select m.id into v_member
    from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null
   order by m.created_at, m.id
   limit 1;
  if v_member is null then return null; end if;
  v_season := wrapped_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  if not coalesce(wrapped_eligible_run(p_studio_id, v_season, v_member), false) then return null; end if;
  return wrapped_selling_run(p_studio_id, v_season, v_member, false);
end $$;

-- ---- 11. The first open: the offer starts here, once -----------------------------------
-- Only a real, eligible member on a published season. The first call writes the
-- offer (a member-bound code in an 'offer' batch, valid for the season's hours
-- from this moment, whatever the season's end); every later call changes
-- nothing and returns the same end. With no offer set on the season nothing is
-- written.
create function my_wrapped_open(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_member uuid; v_season uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_pct int; v_hours int; v_ids uuid[]; v_names text[]; v_line text;
        v_now timestamptz := now(); v_expires timestamptz;
        v_batch uuid; v_code_id uuid; v_code text; v_try int := 0; v_offer uuid; v_n int;
begin
  if auth.uid() is null then return null; end if;
  select m.id into v_member
    from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null
   order by m.created_at, m.id
   limit 1;
  if v_member is null then return null; end if;
  v_season := wrapped_live_season_run(p_studio_id);
  if v_season is null then return null; end if;
  if not coalesce(wrapped_eligible_run(p_studio_id, v_season, v_member), false) then return null; end if;

  -- one opener at a time for this member, so two tabs cannot start two offers
  perform 1 from members m where m.id = v_member for update;
  if not exists (select 1 from wrapped_offers x where x.season_id = v_season and x.member_id = v_member) then
    select * into ws from wrapped_seasons where id = v_season;
    select * into s from studios where id = p_studio_id;
    v_pct := coalesce(ws.offer_pct, 0);
    v_hours := coalesce(ws.offer_hours, 0);
    select coalesce(array_agg(mp.id order by mp.sort_order, mp.id), '{}'::uuid[]),
           coalesce(array_agg(mp.name order by mp.sort_order, mp.id), '{}'::text[])
      into v_ids, v_names
      from membership_plans mp
     where mp.studio_id = p_studio_id and mp.status = 'active'
       and mp.id = any (coalesce(ws.offer_plan_ids, '{}'::uuid[]));
    v_n := coalesce(array_length(v_ids, 1), 0);
    if v_pct between 1 and 100 and v_hours >= 1 and v_n >= 1 then
      v_expires := v_now + make_interval(hours => v_hours);
      v_line := v_pct || '% off the '
                || case when v_n = 1 then v_names[1]
                        else array_to_string(v_names[1:v_n - 1], ', the ') || ' and the ' || v_names[v_n] end;
      insert into discount_code_batches (studio_id, kind, name, pct, amount_off_cents, starts_on, ends_on,
                                         plan_ids, private_sessions, created_by)
      values (p_studio_id, 'offer', 'Wrapped offer', v_pct, null,
              (v_now at time zone s.timezone)::date, (v_expires at time zone s.timezone)::date,
              v_ids, false, null)
      returning id into v_batch;
      while v_code_id is null and v_try < 10 loop
        v_try := v_try + 1;
        v_code := 'WRAP-' || discount_code_random(4) || '-' || discount_code_random(4);
        begin
          insert into discount_codes (studio_id, batch_id, code, member_id, valid_until)
          values (p_studio_id, v_batch, v_code, v_member, v_expires)
          returning id into v_code_id;
        exception when unique_violation then null;
        end;
      end loop;
      if v_code_id is null then
        raise exception 'could not start the offer, try again' using errcode = 'PT409';
      end if;
      insert into wrapped_offers (studio_id, season_id, member_id, batch_id, code_id, pct, plan_ids,
                                  offer_line, opened_at, expires_at)
      values (p_studio_id, v_season, v_member, v_batch, v_code_id, v_pct, v_ids, v_line, v_now, v_expires)
      returning id into v_offer;
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after, created_at)
      values (p_studio_id, auth.uid(), 'wrapped_offer.started', 'members', v_member,
              jsonb_build_object('offer_id', v_offer, 'season_id', v_season, 'detail', v_line,
                                 'expires_at', v_expires), v_now);
    end if;
  end if;
  return wrapped_selling_run(p_studio_id, v_season, v_member, false);
end $$;

-- ---- 12. The staff preview's selling data: a sample, nothing written -----------------
create function wrapped_preview_selling(p_season_id uuid, p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager previews Wrapped' using errcode = 'PT403';
  end if;
  if not exists (select 1 from members m where m.id = p_member_id and m.studio_id = v_studio) then
    return null;
  end if;
  return wrapped_selling_run(v_studio, p_season_id, p_member_id, true);
end $$;

-- ---- 13. Grants, by OID. Nothing here is reachable by anon. -----------------------------
do $$
declare f record; n int := 0; v_open text[] := array['my_wrapped_home', 'my_wrapped_selling',
                                                     'my_wrapped_open', 'wrapped_preview_selling'];
        v_closed text[] := array['wrapped_plan_buyable_run', 'wrapped_eligible_run',
                                 'wrapped_offer_merge_run', 'wrapped_selling_run'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = any (v_open || v_closed)
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    if f.proname = any (v_open) then
      execute format('grant execute on function %s to authenticated, service_role', f.sig);
    else
      execute format('grant execute on function %s to service_role', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 8 then raise exception 'expected 8 functions, found %', n; end if;

  -- the two re-issued functions keep what they had: no client role
  for f in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('first_class_offer_live_run', 'tg_first_class_offer_used')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
  end loop;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('first_class_offer_live_run', 'tg_first_class_offer_used')
              and (has_function_privilege('anon', p.oid, 'execute')
                   or has_function_privilege('authenticated', p.oid, 'execute'))) then
    raise exception 'a re-issued offer function is reachable by a client role';
  end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 8 then raise exception 'signed-in people should reach exactly eight Wrapped functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
