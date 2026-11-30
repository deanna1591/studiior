-- creates: expire_membership_run(uuid, text, text), expire_lapsed_memberships_run(text, boolean), member_live_plans(uuid)
-- re-issues: sweep_membership_periods()
--
-- Decision 122 (Step 14g): members see every live plan, and intro offers expire.
--
-- 1. member_live_plans(member) is the one reader of a member's live plans, in
--    the order book_class uses them (unlimited recurring, limited recurring,
--    pack/intro/drop-in; soonest expiry first, no expiry last, then oldest),
--    with the first usable row marked used_first. The usable test mirrors
--    book_class's candidate filter exactly (status, past_due grace, freeze,
--    expiry, credits left, private packs excluded). book_class already orders
--    expires_on asc nulls last, then created_at asc, so it is NOT re-issued.
-- 2. expire_membership_run(membership, reason, note) is the one writer of an
--    expiry: a live membership becomes expired with a membership_events row,
--    unused credits are written off with an 'expiry' credit_ledger row
--    (Business Rules §6) and credits_remaining goes to 0, and an audit row is
--    written. It sends nothing. Service-only.
-- 3. expire_lapsed_memberships_run(note, include_stale) is the one selection of
--    what has lapsed (any live status, never a plan with no expiry date).
--    sweep_membership_periods is re-issued byte-faithfully from 20260833470000
--    with ONE block changed: its non-recurring expiry calls it.
-- 4. Backfill: every live membership already past its expiry is ended, and
--    every already-expired non-recurring membership still caching credits has
--    them written off. No email.

-- ---------------------------------------------------------------------------
create or replace function expire_membership_run(p_membership_id uuid, p_reason text, p_note text)
returns int
language plpgsql security definer set search_path = public as $$
declare
  v_ms   memberships%rowtype;
  v_type plan_type;
  v_from membership_status;
  v_cr   int;
  v_led  int;
  v_bal  int;
  v_off  int := 0;
begin
  select * into v_ms from memberships where id = p_membership_id for update;
  if not found then return 0; end if;
  select type into v_type from membership_plans where id = v_ms.plan_id;
  v_from := v_ms.status;

  -- Lock order matches book_class: the member row serialises the ledger.
  perform 1 from members where id = v_ms.member_id for update;

  if v_ms.status not in ('expired', 'cancelled') then
    update memberships
       set status = 'expired', cancelled_at = now(),
           cancellation_reason = coalesce(p_reason, 'validity period ended')
     where id = p_membership_id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, metadata)
    values (v_ms.studio_id, v_ms.id, 'membership_expired', v_from, 'expired',
            jsonb_strip_nulls(jsonb_build_object('reason', p_reason, 'note', p_note)));
  end if;

  -- Business Rules §6: unused credits on a finite plan are written off. Capped
  -- at what this membership's own ledger still holds, so the member's balance
  -- can never go negative. A recurring plan's allowance is never written off
  -- here (Decision 3 resets it at the period boundary).
  v_cr := coalesce(v_ms.credits_remaining, 0);
  if v_type <> 'recurring' and v_cr > 0 then
    select coalesce(sum(delta), 0) into v_led
      from credit_ledger where membership_id = v_ms.id;
    v_off := least(v_cr, greatest(v_led, 0));
    if v_off > 0 then
      select coalesce(sum(delta), 0) into v_bal
        from credit_ledger
       where studio_id = v_ms.studio_id and member_id = v_ms.member_id;
      insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                 booking_id, balance_after, expires_at, actor_user_id)
      values (v_ms.studio_id, v_ms.member_id, v_ms.id, -v_off, 'expiry',
              null, v_bal - v_off, null, null);
    end if;
    update memberships set credits_remaining = 0 where id = v_ms.id;
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (v_ms.studio_id, null, 'membership.expired', 'memberships', v_ms.id,
          jsonb_build_object('status', v_from, 'credits_remaining', v_ms.credits_remaining),
          jsonb_strip_nulls(jsonb_build_object('status', 'expired',
            'credits_remaining', case when v_type <> 'recurring' and v_cr > 0 then 0 else v_ms.credits_remaining end,
            'credits_written_off', v_off, 'reason', p_reason, 'note', p_note)));
  return v_off;
end $$;

revoke execute on function expire_membership_run(uuid, text, text) from public, anon, authenticated;
grant  execute on function expire_membership_run(uuid, text, text) to service_role;

-- ---------------------------------------------------------------------------
-- The one selection of what has lapsed: a non-recurring membership in any live
-- status (trialing, active, past_due, frozen once its freeze has ended) whose
-- expiry date has passed. A plan with no expiry date is never selected. The
-- nightly sweep calls it; the Decision 122 backfill calls it once with
-- p_include_stale, which also writes off credits still cached on a finite plan
-- that some earlier path marked expired without writing them off.
create or replace function expire_lapsed_memberships_run(p_note text, p_include_stale boolean)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; n_end int := 0; n_off int := 0;
begin
  for r in
    select ms.id
      from memberships ms
      join membership_plans pl on pl.id = ms.plan_id
     where pl.type <> 'recurring'
       and ms.status in ('trialing', 'active', 'past_due', 'frozen')
       and ms.expires_on is not null
       and ms.expires_on < studio_today(ms.studio_id)
       and not membership_frozen_now(ms.id)
  loop
    perform expire_membership_run(r.id, 'validity period ended', p_note);
    n_end := n_end + 1;
  end loop;

  if coalesce(p_include_stale, false) then
    for r in
      select ms.id
        from memberships ms
        join membership_plans pl on pl.id = ms.plan_id
       where pl.type <> 'recurring'
         and ms.status = 'expired'
         and coalesce(ms.credits_remaining, 0) > 0
    loop
      perform expire_membership_run(r.id, 'validity period ended',
                                    coalesce(p_note, '') || ' (stale credits written off)');
      n_off := n_off + 1;
    end loop;
  end if;

  return jsonb_build_object('ended', n_end, 'written_off', n_off);
end $$;

revoke execute on function expire_lapsed_memberships_run(text, boolean) from public, anon, authenticated;
grant  execute on function expire_lapsed_memberships_run(text, boolean) to service_role;

-- ---------------------------------------------------------------------------
create or replace function member_live_plans(p_member_id uuid)
returns table (
  membership_id uuid, plan_id uuid, plan_name text, plan_type plan_type,
  status membership_status, credits_remaining int, unlimited boolean,
  expires_on date, renews_on date, frozen boolean, freeze_end date,
  usable boolean, used_first boolean, "position" int,
  complimentary boolean, auto_renew boolean, price_cents int, currency text,
  billing_interval text, created_at timestamptz
)
language plpgsql stable security definer set search_path = public as $$
declare
  v_m     members%rowtype;
  v_tz    text;
  v_today date;
  v_grace int;
begin
  select * into v_m from members where id = p_member_id;
  if not found then
    raise exception 'no such member' using errcode = 'PT404';
  end if;
  if not (coalesce(v_m.user_id = auth.uid(), false)
          or coalesce(is_desk_up(v_m.studio_id), false)
          or is_service_context()) then
    raise exception 'that is somebody else''s record' using errcode = 'PT403';
  end if;

  select s.timezone into v_tz from studios s where s.id = v_m.studio_id;
  v_today := (now() at time zone coalesce(v_tz, 'UTC'))::date;
  select coalesce(st.payment_grace_days, 7) into v_grace
    from studio_settings st where st.studio_id = v_m.studio_id;
  v_grace := coalesce(v_grace, 7);

  return query
  with base as (
    select ms.id, ms.plan_id, mp.name::text as pname, mp.type as ptype, ms.status,
           ms.credits_remaining as cr, ms.expires_on as exp,
           coalesce(ms.renews_on, (ms.current_period_end at time zone coalesce(v_tz, 'UTC'))::date) as ren,
           (ms.status = 'frozen'
            or (ms.freeze_start is not null and ms.freeze_end is not null
                and v_today between ms.freeze_start and ms.freeze_end)) as frz,
           ms.freeze_end as fend,
           (mp.type = 'recurring' and mp.credits_per_period is null
            and ms.credits_remaining is null) as unl,
           -- book_class §2.2's priority CASE, verbatim in meaning.
           case
             when mp.type = 'recurring' and mp.credits_per_period is null
                  and ms.credits_remaining is null                      then 1
             when mp.type = 'recurring'
                  and coalesce(ms.credits_remaining, 0) > 0             then 2
             when mp.type in ('class_pack','drop_in','trial')
                  and coalesce(ms.credits_remaining, 0) > 0             then 3
             else 99
           end as prio,
           case mp.type when 'recurring' then 1 else 3 end as type_rank,
           (ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_grace))) as status_ok,
           coalesce(ms.complimentary, false) as comp, ms.auto_renew, ms.price_cents,
           ms.currency::text as cur, mp.billing_interval::text as bint, ms.created_at as cat
      from memberships ms
      join membership_plans mp on mp.id = ms.plan_id
     where ms.member_id = p_member_id
       and ms.studio_id = v_m.studio_id
       and ms.status not in ('cancelled', 'expired')
       -- Decision 116: a private pack is spent only at the private booking
       -- step; it is not a group-class plan and is shown elsewhere.
       and not coalesce(mp.private_pack, false)
  ),
  scored as (
    select b.*,
           (not b.frz and b.status_ok and b.prio < 99
            and (b.exp is null or b.exp >= v_today)) as use_ok
      from base b
  ),
  ordered as (
    select s.*,
           row_number() over (
             order by s.frz,                                   -- frozen last
                      case when s.use_ok then 0 else 1 end,    -- usable first
                      case when s.use_ok then s.prio else s.type_rank end,
                      s.exp asc nulls last,                    -- no expiry last
                      s.cat asc                                -- then oldest
           )::int as pos
      from scored s
  )
  select o.id, o.plan_id, o.pname, o.ptype, o.status, o.cr, o.unl, o.exp, o.ren,
         o.frz, o.fend, o.use_ok,
         (o.use_ok and o.pos = (select min(o2.pos) from ordered o2 where o2.use_ok)),
         o.pos, o.comp, o.auto_renew, o.price_cents, o.cur, o.bint, o.cat
    from ordered o
   order by o.pos;
end $$;

revoke execute on function member_live_plans(uuid) from public, anon, authenticated;
grant  execute on function member_live_plans(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sweep_membership_periods()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n_due int := 0; n_rolled int := 0; n_ended int := 0; n_expired int := 0; r record;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;

  with lapsed as (
    update memberships ms
       set status = 'past_due'
      from membership_plans pl
     where pl.id = ms.plan_id and pl.type = 'recurring'
       and ms.status = 'active'
       and ms.stripe_subscription_id is null
       and ms.current_period_end is not null
       and ms.current_period_end <= now()
       -- §7.4: a frozen membership is not overdue, it is paused. Its period
       -- end is meaningless while the freeze runs.
       and not membership_frozen_now(ms.id)
       -- Decision 61: a complimentary membership is never "due" — handled below.
       and not coalesce(ms.complimentary, false)
    returning ms.id, ms.studio_id, ms.status)
  insert into membership_events (studio_id, membership_id, type, from_status, to_status)
  select l.studio_id, l.id, 'period_lapsed', 'active', 'past_due' from lapsed l;
  get diagnostics n_due = row_count;

  -- Decision 61: a complimentary recurring membership whose period has ended
  -- either ENDS (its granted end date, expires_on, has passed) or ROLLS to the
  -- next period with no payment due. Never past_due.
  for r in
    select ms.id, ms.studio_id,
           (ms.expires_on is not null
            and ms.expires_on < studio_today(ms.studio_id)) as past_end
      from memberships ms
      join membership_plans pl on pl.id = ms.plan_id
     where pl.type = 'recurring'
       and ms.status = 'active'
       and coalesce(ms.complimentary, false)
       and ms.current_period_end is not null
       and ms.current_period_end <= now()
       and not membership_frozen_now(ms.id)
  loop
    if r.past_end then
      update memberships set status = 'expired', cancelled_at = now(),
             cancellation_reason = 'complimentary period ended'
       where id = r.id;
      insert into membership_events (studio_id, membership_id, type, from_status, to_status)
      values (r.studio_id, r.id, 'complimentary_ended', 'active', 'expired');
      n_ended := n_ended + 1;
    else
      perform advance_membership_period(r.id);
      n_rolled := n_rolled + 1;
    end if;
  end loop;

  -- Audit (Decision 23 follow-up): a NON-recurring membership (pack, intro,
  -- drop-in, trial) whose validity date has passed is expired. Nothing did this
  -- before, so an expired pack sat 'active' forever and still read as "on a plan".
  -- Recurring memberships are handled above.
  -- Decision 122: ANY live status (trialing, active, past_due, frozen once the
  -- freeze has ended), not only active, so an intro offer (created trialing)
  -- ends too. A plan with no expiry date is never ended. Unused credits are
  -- written off with an 'expiry' ledger row (Business Rules §6) by the one
  -- writer, expire_membership_run, through the one selection,
  -- expire_lapsed_memberships_run.
  n_expired := coalesce((expire_lapsed_memberships_run(null, false) ->> 'ended')::int, 0);

  return jsonb_build_object('marked_past_due', n_due,
                            'complimentary_rolled', n_rolled,
                            'complimentary_ended', n_ended,
                            'non_recurring_expired', n_expired);
end $function$;

revoke execute on function sweep_membership_periods() from public, anon, authenticated;
grant  execute on function sweep_membership_periods() to service_role;



-- ---------------------------------------------------------------------------
-- Backfill (Decision 122): end every live membership already past its expiry,
-- and write off credits still cached on an already-expired finite plan. No
-- email is sent by either.
do $$
declare v jsonb;
begin
  v := expire_lapsed_memberships_run('Decision 122 backfill', true);
  raise notice 'Decision 122 backfill: % memberships ended, % expired plans had credits written off',
    v->>'ended', v->>'written_off';
end $$;

-- --- Anon stays EXACTLY FIFTEEN ---------------------------------------------
do $$ declare n int; begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
  if n <> 15 then raise exception 'anon surface is % (want 15)', n; end if;
end $$;
