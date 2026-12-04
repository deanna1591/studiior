-- creates: tg_membership_renewal_reset(), tg_auto_renew_enabled_stamp(), tg_xendit_account_changed(), auto_renew_managed_run(uuid), auto_renew_due_date_run(uuid), auto_renew_method_saved_run(uuid, text, text, text, text), xendit_note_token_run(uuid, jsonb), auto_renew_charge_run(uuid, text), auto_renew_failed_run(uuid, text), auto_renew_reconcile_run(), sweep_auto_renew(), my_auto_renew(uuid), set_auto_renew(uuid, boolean), payment_method_begin(uuid), payment_method_return_apply(uuid, text, text, text, text, text), xendit_purchase_set_save(uuid, boolean), payment_method_remove(uuid), auto_renew_retry(uuid), auto_renew_invite_close(uuid), staff_auto_renew(uuid), staff_auto_renew_retry(uuid), staff_auto_renew_off(uuid), staff_auto_renew_states(uuid), staff_auto_renew_summary(uuid), retention_payment_failed(uuid)
-- re-issues: add_walk_in(uuid, text, text, text), book_class(uuid, uuid, booking_source, text, payment_source, uuid), member_covers_occurrence(uuid), member_live_plans(uuid), staff_booking_options(uuid, uuid), sweep_membership_periods(), xendit_activate_success_internal(uuid, text, text), xendit_fail_purchase_internal(uuid, text, text), xendit_webhook(jsonb, text), sales_history(uuid, date, date, uuid, text), push_templates()
--
-- Step 24. Decision 131: recurring plans renew automatically from a saved card
-- or Maya account. Tokens live on Xendit and in a server-only table; the
-- database starts each charge by posting a batch signed with the studio's
-- Decision 128 dispatch key to /api/xendit/charge, and learns the outcome from
-- that answer and from the existing xendit_webhook. Every re-issue is the live
-- definition with one asserted edit.

-- =============================================================================
-- 1. Columns
-- =============================================================================
alter table studio_settings
  add column if not exists auto_renew_enabled boolean not null default false,
  add column if not exists auto_renew_enabled_at timestamptz;
comment on column studio_settings.auto_renew_enabled is
  'Decision 131: recurring plans renew automatically from a saved card or Maya. Off = Decision 66 (by hand).';
comment on column studio_settings.auto_renew_enabled_at is
  'Decision 131: when the switch was last turned on. Members on a recurring plan before this get the one invite.';

alter table memberships
  add column if not exists renewal_attempts   int not null default 0,
  add column if not exists renewal_failed_at  timestamptz,
  add column if not exists renewal_blocked_at timestamptz,
  add column if not exists last_charge_at     timestamptz,
  add column if not exists last_charge_ok     boolean,
  add column if not exists last_charge_note   text;
comment on column memberships.renewal_attempts is 'Decision 131: failed automatic charges for the current period (0 to 3).';
comment on column memberships.renewal_blocked_at is
  'Decision 131: set at the third failed charge. past_due with no grace; ends 30 days later if still unpaid.';

-- =============================================================================
-- 2. Tables
-- =============================================================================
create table if not exists member_payment_methods (
  id            uuid primary key default gen_random_uuid(),
  studio_id     uuid not null references studios(id) on delete cascade,
  member_id     uuid not null references members(id) on delete cascade,
  provider      text not null default 'xendit',
  token_id      text not null,
  channel       text,
  brand         text,
  last4         text,
  status        text not null default 'active' check (status in ('active', 'removed', 'unusable')),
  account_last4 text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  removed_at    timestamptz
);
create unique index if not exists member_payment_methods_one_active
  on member_payment_methods (studio_id, member_id) where status = 'active';
create index if not exists member_payment_methods_token on member_payment_methods (token_id);
alter table member_payment_methods enable row level security;
revoke all on member_payment_methods from public, anon, authenticated;
grant all on member_payment_methods to service_role;
comment on table member_payment_methods is
  'Decision 131: a member''s saved Xendit payment token. Server only: no client role reads or writes it. Members see brand and last four through my_auto_renew.';

create table if not exists auto_renew_invites (
  studio_id  uuid not null references studios(id) on delete cascade,
  member_id  uuid not null references members(id) on delete cascade,
  reason     text not null default 'invite' check (reason in ('invite', 'relink')),
  emailed_at timestamptz,
  closed_at  timestamptz,
  created_at timestamptz not null default now(),
  primary key (studio_id, member_id)
);
alter table auto_renew_invites enable row level security;
revoke all on auto_renew_invites from public, anon, authenticated;
grant all on auto_renew_invites to service_role;
comment on table auto_renew_invites is
  'Decision 131: the one "Switch on auto-renew" email and Home card per member. Server only.';

alter table xendit_purchases
  add column if not exists kind               text not null default 'checkout',
  add column if not exists save_method        boolean not null default false,
  add column if not exists auto_membership_id uuid references memberships(id) on delete set null,
  add column if not exists auto_period_end    timestamptz,
  add column if not exists attempt            int,
  add column if not exists payment_method_id  uuid references member_payment_methods(id) on delete set null,
  add column if not exists net_request_id     bigint,
  add column if not exists payment_request_id text;
alter table xendit_purchases drop constraint if exists xendit_purchases_kind_check;
alter table xendit_purchases add constraint xendit_purchases_kind_check
  check (kind in ('checkout', 'save', 'renewal'));
-- A save session buys nothing, so it has no target; everything else has one.
alter table xendit_purchases drop constraint if exists xendit_purchases_one_target;
alter table xendit_purchases add constraint xendit_purchases_one_target check (
  (case when plan_id is not null then 1 else 0 end
   + case when product_order_id is not null then 1 else 0 end
   + case when booking_id is not null then 1 else 0 end
   + case when gift_card_id is not null then 1 else 0 end
   + case when private_occurrence_id is not null then 1 else 0 end)
  = case when kind = 'save' then 0 else 1 end);
create index if not exists xendit_purchases_auto_ms
  on xendit_purchases (auto_membership_id, auto_period_end) where kind = 'renewal';

-- =============================================================================
-- 3. Triggers
-- =============================================================================

-- A new period, or a past_due membership paid, clears the failed-charge state.
create or replace function tg_membership_renewal_reset()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.current_period_end is distinct from old.current_period_end
     or (old.status = 'past_due' and new.status = 'active') then
    new.renewal_attempts := 0;
    new.renewal_failed_at := null;
    new.renewal_blocked_at := null;
  end if;
  return new;
end $$;
drop trigger if exists memberships_renewal_reset on memberships;
create trigger memberships_renewal_reset
  before update of current_period_end, status on memberships
  for each row execute function tg_membership_renewal_reset();

-- Turning the switch on stamps when, for the one invite to earlier members.
create or replace function tg_auto_renew_enabled_stamp()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if coalesce(new.auto_renew_enabled, false)
     and not coalesce(old.auto_renew_enabled, false) then
    new.auto_renew_enabled_at := now();
  end if;
  return new;
end $$;
drop trigger if exists studio_settings_auto_renew_stamp on studio_settings;
create trigger studio_settings_auto_renew_stamp
  before update of auto_renew_enabled on studio_settings
  for each row execute function tg_auto_renew_enabled_stamp();

-- Part 13: a different Xendit key (the account moved) makes every saved method
-- unusable. Auto-renew goes off until each member adds a method again; each is
-- asked once.
create or replace function tg_xendit_account_changed()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare r record;
begin
  if new.provider <> 'xendit' or old.key_last4 is not distinct from new.key_last4 then
    return null;
  end if;
  for r in
    update member_payment_methods
       set status = 'unusable', updated_at = now()
     where studio_id = new.studio_id and status = 'active'
    returning member_id
  loop
    update memberships set auto_renew = false, updated_at = now()
     where studio_id = new.studio_id and member_id = r.member_id and auto_renew;
    insert into auto_renew_invites (studio_id, member_id, reason)
    values (new.studio_id, r.member_id, 'relink')
    on conflict (studio_id, member_id)
      do update set reason = 'relink', emailed_at = null, closed_at = null;
  end loop;
  return null;
end $$;
drop trigger if exists studio_payment_providers_account_changed on studio_payment_providers;
create trigger studio_payment_providers_account_changed
  after update of key_last4 on studio_payment_providers
  for each row execute function tg_xendit_account_changed();

-- =============================================================================
-- 4. Internal helpers (service only)
-- =============================================================================

-- Is this membership renewed automatically right now?
create or replace function auto_renew_managed_run(p_membership_id uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce((
    select ms.auto_renew
           and pl.type = 'recurring'
           and not coalesce(ms.complimentary, false)
           and ms.stripe_subscription_id is null
           and coalesce(ss.auto_renew_enabled, false)
           and exists (select 1 from member_payment_methods pm
                        where pm.studio_id = ms.studio_id and pm.member_id = ms.member_id
                          and pm.status = 'active')
      from memberships ms
      join membership_plans pl on pl.id = ms.plan_id
      left join studio_settings ss on ss.studio_id = ms.studio_id
     where ms.id = p_membership_id), false);
$$;

-- The renewal day (day 0), in studio time.
create or replace function auto_renew_due_date_run(p_membership_id uuid)
returns date
language sql stable security definer set search_path = public
as $$
  select coalesce(ms.renews_on, (ms.current_period_end at time zone s.timezone)::date)
    from memberships ms join studios s on s.id = ms.studio_id
   where ms.id = p_membership_id;
$$;

-- A method was saved (webhook or the member's return): store it, retire any
-- other, turn auto-renew on for the member's live recurring plans, close the
-- invite. Returns the token it replaced, if any, so the caller can cancel it.
create or replace function auto_renew_method_saved_run(p_purchase_id uuid, p_token_id text,
                                                       p_channel text, p_brand text, p_last4 text)
returns text
language plpgsql security definer set search_path = public
as $$
declare p xendit_purchases%rowtype; v_old text; v_acct text;
begin
  select * into p from xendit_purchases where id = p_purchase_id;
  if p.id is null or p.member_id is null or nullif(btrim(coalesce(p_token_id, '')), '') is null then
    return null;
  end if;
  if not (p.kind = 'save' or coalesce(p.save_method, false)) then return null; end if;

  if exists (select 1 from member_payment_methods
              where studio_id = p.studio_id and member_id = p.member_id
                and token_id = p_token_id and status = 'active') then
    update member_payment_methods
       set channel = coalesce(nullif(p_channel, ''), channel),
           brand = coalesce(nullif(p_brand, ''), brand),
           last4 = coalesce(nullif(right(p_last4, 4), ''), last4),
           updated_at = now()
     where studio_id = p.studio_id and member_id = p.member_id and token_id = p_token_id and status = 'active';
    return null;
  end if;

  select token_id into v_old from member_payment_methods
   where studio_id = p.studio_id and member_id = p.member_id and status = 'active';
  update member_payment_methods set status = 'removed', removed_at = now(), updated_at = now()
   where studio_id = p.studio_id and member_id = p.member_id and status = 'active';
  select key_last4 into v_acct from studio_payment_providers
   where studio_id = p.studio_id and provider = 'xendit';
  insert into member_payment_methods (studio_id, member_id, token_id, channel, brand, last4, account_last4)
  values (p.studio_id, p.member_id, p_token_id, nullif(p_channel, ''), nullif(p_brand, ''),
          nullif(right(coalesce(p_last4, ''), 4), ''), v_acct);

  update memberships ms set auto_renew = true, updated_at = now()
    from membership_plans pl
   where pl.id = ms.plan_id and pl.type = 'recurring'
     and ms.studio_id = p.studio_id and ms.member_id = p.member_id
     and ms.status in ('active', 'past_due', 'frozen', 'trialing')
     and not coalesce(ms.complimentary, false)
     and not coalesce(ms.cancel_at_period_end, false)
     and ms.stripe_subscription_id is null;
  update auto_renew_invites set closed_at = coalesce(closed_at, now())
   where studio_id = p.studio_id and member_id = p.member_id;
  insert into audit_logs (studio_id, action, entity_table, entity_id, after)
  values (p.studio_id, 'payment_method.saved', 'members', p.member_id,
          jsonb_build_object('channel', nullif(p_channel, ''), 'brand', nullif(p_brand, ''),
                             'last4', nullif(right(coalesce(p_last4, ''), 4), ''), 'purchase_id', p.id));
  return v_old;
end $$;

-- The webhook's note: a completed session that saved a method carries its token.
create or replace function xendit_note_token_run(p_purchase_id uuid, p_data jsonb)
returns void
language plpgsql security definer set search_path = public
as $$
declare v_token text; v_masked text;
begin
  v_token := coalesce(p_data ->> 'payment_token_id', p_data ->> 'latest_payment_token_id');
  if nullif(v_token, '') is null then return; end if;
  v_masked := coalesce(p_data #>> '{channel_properties,card_details,masked_card_number}',
                       p_data #>> '{card_details,masked_card_number}',
                       p_data #>> '{payment_method,card,card_information,masked_card_number}');
  perform auto_renew_method_saved_run(
    p_purchase_id, v_token,
    coalesce(p_data ->> 'channel_code', p_data #>> '{payment_method,channel_code}'),
    coalesce(p_data #>> '{channel_properties,card_details,network}', p_data #>> '{card_details,network}'),
    nullif(regexp_replace(coalesce(v_masked, ''), '\D', '', 'g'), ''));
end $$;

-- Start one automatic charge for a membership, now. Used by the sweep, the
-- member's Retry and staff Retry now. Never two pending at once.
create or replace function auto_renew_charge_run(p_membership_id uuid, p_reason text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare ms memberships%rowtype; pm member_payment_methods%rowtype; v_target uuid; v_price jsonb;
        v_prov studio_payment_providers%rowtype; v_key text; v_id uuid; v_attempt int;
        v_body jsonb; v_text text; v_ts bigint; v_req bigint; v_url text; v_name text;
begin
  select * into ms from memberships where id = p_membership_id for update;
  if ms.id is null then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  if not auto_renew_managed_run(ms.id) then
    return jsonb_build_object('ok', false, 'reason', 'not_on');
  end if;
  if coalesce(ms.cancel_at_period_end, false) then
    return jsonb_build_object('ok', false, 'reason', 'cancelling');
  end if;
  if ms.status = 'frozen' or membership_frozen_now(ms.id) then
    return jsonb_build_object('ok', false, 'reason', 'frozen');
  end if;
  -- A switch may already have ended the old plan at its period end (124).
  if not (ms.status in ('active', 'past_due')
          or (ms.status = 'cancelled' and ms.switch_to_plan_id is not null)) then
    return jsonb_build_object('ok', false, 'reason', 'not_live');
  end if;
  if exists (select 1 from xendit_purchases x
              where x.auto_membership_id = ms.id and x.kind = 'renewal' and x.status = 'pending') then
    return jsonb_build_object('ok', false, 'reason', 'pending');
  end if;
  if exists (select 1 from xendit_purchases x
              where x.auto_membership_id = ms.id and x.kind = 'renewal' and x.status = 'succeeded'
                and x.auto_period_end is not distinct from ms.current_period_end) then
    return jsonb_build_object('ok', false, 'reason', 'done');
  end if;

  select * into pm from member_payment_methods
   where studio_id = ms.studio_id and member_id = ms.member_id and status = 'active';
  select * into v_prov from studio_payment_providers where studio_id = ms.studio_id and provider = 'xendit';
  v_key := push_dispatch_key(ms.studio_id);
  if v_prov.studio_id is null or v_key is null then
    update memberships set last_charge_note = 'Online payments are not connected', updated_at = now()
     where id = ms.id;
    return jsonb_build_object('ok', false, 'reason', 'not_connected');
  end if;

  v_target := coalesce(ms.switch_to_plan_id, ms.plan_id);
  v_price := plan_price_now_run(v_target, now());
  select name into v_name from membership_plans where id = v_target;
  select count(*) + 1 into v_attempt from xendit_purchases x
   where x.auto_membership_id = ms.id and x.kind = 'renewal' and x.status = 'failed'
     and x.auto_period_end is not distinct from ms.current_period_end;

  insert into xendit_purchases (studio_id, member_id, plan_id, amount_cents, currency, status, kind,
                                renews_membership_id, auto_membership_id, auto_period_end, attempt,
                                payment_method_id, list_price_cents, promotion_id, discount_cents)
  values (ms.studio_id, ms.member_id, v_target, (v_price ->> 'price_cents')::int,
          coalesce(v_price ->> 'currency', ms.currency::text), 'pending', 'renewal',
          case when ms.switch_to_plan_id is null then ms.id end, ms.id, ms.current_period_end, v_attempt,
          pm.id, (v_price ->> 'list_cents')::int, nullif(v_price ->> 'promotion_id', '')::uuid,
          nullif(v_price ->> 'discount_cents', '')::int)
  returning id into v_id;

  v_url := coalesce(nullif(notification_setting('auto_renew_charge_url'), ''),
                    'https://app.studiior.com/api/xendit/charge');
  v_body := jsonb_build_object(
    'studio_id', ms.studio_id, 'purpose', 'charge',
    'ciphertext', v_prov.secret_key_ciphertext,
    'items', jsonb_build_array(jsonb_build_object(
      'id', v_id, 'token_id', pm.token_id, 'channel', pm.channel,
      'amount_cents', (v_price ->> 'price_cents')::int,
      'currency', coalesce(v_price ->> 'currency', ms.currency::text),
      'description', coalesce(v_name, 'Membership') || ' renewal')));
  v_text := v_body::text;
  v_ts := extract(epoch from now())::bigint;
  v_req := net.http_post(
    url := v_url, body := v_body,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-studiior-studio', ms.studio_id::text,
      'x-studiior-timestamp', v_ts::text,
      'x-studiior-signature', push_sign(v_key, v_ts, v_text)),
    timeout_milliseconds := 25000);
  update xendit_purchases set net_request_id = v_req where id = v_id;
  insert into audit_logs (studio_id, action, entity_table, entity_id, after)
  values (ms.studio_id, 'membership.auto_charge_started', 'memberships', ms.id,
          jsonb_build_object('purchase_id', v_id, 'attempt', v_attempt, 'reason', p_reason,
                             'amount_cents', (v_price ->> 'price_cents')::int));
  return jsonb_build_object('ok', true, 'purchase_id', v_id, 'attempt', v_attempt);
end $$;

-- A charge failed: count it, tell the member, block booking at the third.
create or replace function auto_renew_failed_run(p_purchase_id uuid, p_reason text)
returns void
language plpgsql security definer set search_path = public
as $$
declare p xendit_purchases%rowtype; ms memberships%rowtype; v_n int; v_due date; v_next date;
        v_plan text; v_method text; v_tz text;
begin
  select * into p from xendit_purchases where id = p_purchase_id;
  select * into ms from memberships where id = p.auto_membership_id for update;
  if ms.id is null then return; end if;
  select count(*) into v_n from xendit_purchases x
   where x.auto_membership_id = ms.id and x.kind = 'renewal' and x.status = 'failed'
     and x.auto_period_end is not distinct from p.auto_period_end;
  v_due := auto_renew_due_date_run(ms.id);
  v_next := case v_n when 1 then v_due + 2 when 2 then v_due + 5 end;
  select name into v_plan from membership_plans where id = p.plan_id;
  select case when pm.channel = 'PAYMAYA' then 'Maya account' else 'card' end into v_method
    from member_payment_methods pm where pm.id = p.payment_method_id;
  select timezone into v_tz from studios where id = ms.studio_id;

  update memberships
     set renewal_attempts = v_n,
         renewal_failed_at = coalesce(renewal_failed_at, now()),
         last_charge_at = now(), last_charge_ok = false,
         last_charge_note = left(coalesce(nullif(p_reason, ''), 'declined'), 120),
         updated_at = now()
   where id = ms.id;

  perform queue_notification(ms.studio_id, ms.member_id, 'auto_renew_failed',
    jsonb_build_object('plan_name', coalesce(v_plan, 'plan'),
                       'method', coalesce(v_method, 'card'),
                       'amount', fmt_money(p.amount_cents, p.currency::text),
                       'next_try', case when v_next is null then ''
                                        else to_char(v_next, 'FMDD Mon') end,
                       'method_url', member_portal_url(ms.studio_id, '/account/profile#payment-method'),
                       'pay_url', member_portal_url(ms.studio_id, '/account/plan')),
    'auto_renew_failed:' || p.id::text);

  if v_n >= 3 and ms.status = 'active' then
    update memberships set status = 'past_due', renewal_blocked_at = now(), updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, metadata)
    values (ms.studio_id, ms.id, 'renewal_failed', 'active', 'past_due',
            jsonb_build_object('title', 'Automatic renewal failed three times', 'reason', p_reason));
  end if;
end $$;

-- Read the charge route's answers (pg_net) and settle what they decided.
create or replace function auto_renew_reconcile_run()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare x record; resp record; v_json jsonb; res jsonb; n_ok int := 0; n_bad int := 0; n_wait int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for x in
    select * from xendit_purchases
     where kind = 'renewal' and status = 'pending' and net_request_id is not null
     order by created_at
     for update skip locked
  loop
    select * into resp from net._http_response where id = x.net_request_id;
    if not found then
      if x.created_at < now() - interval '24 hours' then
        perform xendit_fail_purchase_internal(x.id, 'failed', 'no answer from the payment route');
        n_bad := n_bad + 1;
      else
        n_wait := n_wait + 1;
      end if;
      continue;
    end if;
    v_json := null;
    begin v_json := resp.content::jsonb; exception when others then v_json := null; end;
    if resp.status_code not between 200 and 299 then
      update xendit_purchases set net_request_id = null, updated_at = now() where id = x.id;
      perform xendit_fail_purchase_internal(x.id, 'failed', 'payment route ' || coalesce(resp.status_code::text, 'error'));
      n_bad := n_bad + 1;
      continue;
    end if;
    select e into res from jsonb_array_elements(coalesce(v_json -> 'results', '[]'::jsonb)) e
     where e ->> 'id' = x.id::text limit 1;
    update xendit_purchases
       set net_request_id = null,
           payment_request_id = coalesce(res ->> 'payment_request_id', payment_request_id),
           updated_at = now()
     where id = x.id;
    if upper(coalesce(res ->> 'status', '')) in ('SUCCEEDED', 'CAPTURED') then
      perform xendit_activate_success_internal(x.id, coalesce(res ->> 'payment_id', res ->> 'payment_request_id'));
      n_ok := n_ok + 1;
    elsif upper(coalesce(res ->> 'status', '')) in ('FAILED', 'CANCELED', 'CANCELLED', 'EXPIRED')
          or not coalesce((res ->> 'ok')::boolean, false) then
      perform xendit_fail_purchase_internal(x.id, 'failed', coalesce(res ->> 'failure_code', res ->> 'error', 'declined'));
      n_bad := n_bad + 1;
    else
      -- ACCEPTING_PAYMENTS / REQUIRES_ACTION / AUTHORIZED: the webhook settles it.
      n_wait := n_wait + 1;
    end if;
  end loop;
  return jsonb_build_object('succeeded', n_ok, 'failed', n_bad, 'waiting', n_wait);
end $$;

-- The hourly sweep, in each studio's time.
create or replace function sweep_auto_renew()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare r record; n_inv int := 0; n_rem int := 0; n_chg int := 0; n_end int := 0; v_res jsonb;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;

  -- 1. Part 10: one invite to members already on a recurring plan, and the
  --    re-link ask after the account moved (part 13).
  for r in
    select distinct ms.studio_id, ms.member_id
      from memberships ms
      join membership_plans pl on pl.id = ms.plan_id
      join members m on m.id = ms.member_id
      join studio_settings ss on ss.studio_id = ms.studio_id
     where coalesce(ss.auto_renew_enabled, false)
       -- Invites wait until one method has been saved at the studio: proof the
       -- Xendit account tokenises before members are asked to.
       and exists (select 1 from member_payment_methods x where x.studio_id = ms.studio_id)
       and pl.type = 'recurring' and not coalesce(ms.complimentary, false)
       and ms.stripe_subscription_id is null
       and ms.status in ('active', 'past_due', 'frozen', 'trialing')
       and not coalesce(ms.cancel_at_period_end, false)
       and m.user_id is not null and m.deleted_at is null
       and not coalesce(m.is_test_account, false)
       and not exists (select 1 from member_payment_methods pm
                        where pm.studio_id = ms.studio_id and pm.member_id = ms.member_id and pm.status = 'active')
       and (
         (ms.created_at < coalesce(ss.auto_renew_enabled_at, now())
          and not exists (select 1 from auto_renew_invites i
                           where i.studio_id = ms.studio_id and i.member_id = ms.member_id))
         or exists (select 1 from auto_renew_invites i
                     where i.studio_id = ms.studio_id and i.member_id = ms.member_id
                       and i.reason = 'relink' and i.emailed_at is null)
       )
  loop
    insert into auto_renew_invites (studio_id, member_id, reason, emailed_at)
    values (r.studio_id, r.member_id, 'invite', now())
    on conflict (studio_id, member_id) do update set emailed_at = now();
    perform queue_notification(r.studio_id, r.member_id, 'auto_renew_invite',
      jsonb_build_object('profile_url', member_portal_url(r.studio_id, '/account/profile#payment-method')),
      'auto_renew_invite:' || r.member_id::text || ':' || to_char(now(), 'YYYYMMDD'));
    n_inv := n_inv + 1;
  end loop;

  -- 2. Part 7: "Renews {date} for {amount}", three days before.
  for r in
    select ms.id, ms.studio_id, ms.member_id, auto_renew_due_date_run(ms.id) as due,
           coalesce(ms.switch_to_plan_id, ms.plan_id) as target
      from memberships ms
     where ms.auto_renew and ms.status in ('active', 'past_due')
       and not coalesce(ms.cancel_at_period_end, false)
       and not membership_frozen_now(ms.id)
       and auto_renew_managed_run(ms.id)
       and auto_renew_due_date_run(ms.id) - 3 = studio_today(ms.studio_id)
  loop
    v_res := plan_price_now_run(r.target, now());
    perform queue_notification(r.studio_id, r.member_id, 'auto_renew_reminder',
      jsonb_build_object('plan_name', (select name from membership_plans where id = r.target),
                         'date', to_char(r.due, 'FMDD Mon'),
                         'amount', fmt_money((v_res ->> 'price_cents')::int, v_res ->> 'currency'),
                         'plan_url', member_portal_url(r.studio_id, '/account/plan')),
      'auto_renew_reminder:' || r.id::text || ':' || r.due::text);
    n_rem := n_rem + 1;
  end loop;

  -- 3. Part 6 and 8: charge on day 0, retry on day 2 and day 5, from 9:00
  --    studio time, at most once a studio day per membership.
  for r in
    select ms.id
      from memberships ms
      join studios s on s.id = ms.studio_id
     where ms.auto_renew
       and (ms.status = 'active' or (ms.status = 'cancelled' and ms.switch_to_plan_id is not null
                                     and ms.cancelled_at > now() - interval '7 days'))
       and ms.renewal_attempts < 3
       and not coalesce(ms.cancel_at_period_end, false)
       and extract(hour from now() at time zone s.timezone) >= 9
       and studio_today(ms.studio_id) >= auto_renew_due_date_run(ms.id)
            + case ms.renewal_attempts when 0 then 0 when 1 then 2 else 5 end
       and (ms.last_charge_at is null
            or (ms.last_charge_at at time zone s.timezone)::date < studio_today(ms.studio_id))
       and auto_renew_managed_run(ms.id)
  loop
    v_res := auto_renew_charge_run(r.id, 'sweep');
    if coalesce((v_res ->> 'ok')::boolean, false) then n_chg := n_chg + 1; end if;
  end loop;

  -- 4. Deanna's change at the Go: unpaid 30 days after the third failure, it ends.
  for r in
    select ms.id, ms.studio_id, ms.member_id, pl.name as plan_name
      from memberships ms join membership_plans pl on pl.id = ms.plan_id
     where ms.status = 'past_due' and ms.renewal_blocked_at is not null
       and ms.renewal_blocked_at <= now() - interval '30 days'
  loop
    perform expire_membership_run(r.id, 'auto-renew unpaid for 30 days', null);
    perform queue_notification(r.studio_id, r.member_id, 'auto_renew_ended',
      jsonb_build_object('plan_name', r.plan_name,
                         'plans_url', member_portal_url(r.studio_id, '/account/plan')),
      'auto_renew_ended:' || r.id::text);
    n_end := n_end + 1;
  end loop;

  v_res := auto_renew_reconcile_run();
  return jsonb_build_object('invited', n_inv, 'reminded', n_rem, 'charged', n_chg, 'ended', n_end,
                            'reconciled', v_res);
end $$;

-- =============================================================================
-- 5. Member functions (authenticated, guarded to the member's own rows)
-- =============================================================================

create or replace function my_auto_renew(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare v_member uuid; pm member_payment_methods%rowtype; v_on boolean;
begin
  select m.id into v_member from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null limit 1;
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select coalesce(ss.auto_renew_enabled, false) into v_on from studio_settings ss where ss.studio_id = p_studio_id;
  select * into pm from member_payment_methods
   where studio_id = p_studio_id and member_id = v_member and status = 'active';
  return jsonb_build_object(
    'enabled', coalesce(v_on, false),
    -- The checkout box shows once one method has been saved at the studio:
    -- proof the Xendit account tokenises (a yes or no, nobody's details).
    'checkout_save', coalesce(v_on, false) and exists (
                       select 1 from member_payment_methods x where x.studio_id = p_studio_id),
    'method', case when pm.id is null then null else jsonb_build_object(
                'channel', pm.channel, 'brand', pm.brand, 'last4', pm.last4) end,
    'relink', exists (select 1 from member_payment_methods u
                       where u.studio_id = p_studio_id and u.member_id = v_member and u.status = 'unusable')
              and pm.id is null,
    'invite_open', coalesce(v_on, false) and pm.id is null and exists (
                     select 1 from auto_renew_invites i
                      where i.studio_id = p_studio_id and i.member_id = v_member and i.closed_at is null),
    'memberships', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', ms.id, 'plan_name', pl.name, 'auto_renew', ms.auto_renew,
               'renews_on', auto_renew_due_date_run(ms.id),
               'amount_cents', (plan_price_now_run(coalesce(ms.switch_to_plan_id, ms.plan_id), now()) ->> 'price_cents')::int,
               'currency', ms.currency,
               'status', ms.status, 'cancelling', coalesce(ms.cancel_at_period_end, false),
               'failing', ms.renewal_attempts > 0, 'blocked', ms.renewal_blocked_at is not null,
               'next_try', case when ms.renewal_attempts between 1 and 2
                                then auto_renew_due_date_run(ms.id) + case ms.renewal_attempts when 1 then 2 else 5 end end,
               'pending', exists (select 1 from xendit_purchases x where x.auto_membership_id = ms.id
                                     and x.kind = 'renewal' and x.status = 'pending'))
             order by ms.created_at)
        from memberships ms join membership_plans pl on pl.id = ms.plan_id
       where ms.studio_id = p_studio_id and ms.member_id = v_member
         and pl.type = 'recurring' and not coalesce(ms.complimentary, false)
         and ms.stripe_subscription_id is null
         and ms.status in ('active', 'past_due', 'frozen', 'trialing')), '[]'::jsonb));
end $$;

create or replace function set_auto_renew(p_membership_id uuid, p_on boolean)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare ms memberships%rowtype;
begin
  select * into ms from memberships where id = p_membership_id;
  if ms.id is null or not exists (select 1 from members m where m.id = ms.member_id and m.user_id = auth.uid()) then
    raise exception 'that is not your plan' using errcode = 'PT403';
  end if;
  if coalesce(p_on, false) then
    if not coalesce((select ss.auto_renew_enabled from studio_settings ss where ss.studio_id = ms.studio_id), false) then
      return jsonb_build_object('ok', false, 'reason', 'not_enabled');
    end if;
    if not exists (select 1 from member_payment_methods pm where pm.studio_id = ms.studio_id
                     and pm.member_id = ms.member_id and pm.status = 'active') then
      return jsonb_build_object('ok', false, 'reason', 'no_method');
    end if;
    if not exists (select 1 from membership_plans pl where pl.id = ms.plan_id and pl.type = 'recurring')
       or coalesce(ms.complimentary, false) then
      return jsonb_build_object('ok', false, 'reason', 'not_recurring');
    end if;
  end if;
  update memberships set auto_renew = coalesce(p_on, false), updated_at = now() where id = ms.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (ms.studio_id, auth.uid(), 'membership.auto_renew_set', 'memberships', ms.id,
          jsonb_build_object('on', coalesce(p_on, false), 'by', 'member'));
  return jsonb_build_object('ok', true);
end $$;

-- Profile: start a save-only Xendit session (nothing is charged).
create or replace function payment_method_begin(p_studio_id uuid)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare v_member uuid; v_id uuid; v_cur text;
begin
  select m.id into v_member from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null limit 1;
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  if not coalesce((select ss.auto_renew_enabled from studio_settings ss where ss.studio_id = p_studio_id), false) then
    raise exception 'Saving a payment method is not on at this studio.' using errcode = 'PT409';
  end if;
  if not exists (select 1 from studio_payment_providers where studio_id = p_studio_id and provider = 'xendit') then
    raise exception 'this studio is not set up to take online payments' using errcode = 'PT409';
  end if;
  select currency into v_cur from studios where id = p_studio_id;
  insert into xendit_purchases (studio_id, member_id, amount_cents, currency, status, kind)
  values (p_studio_id, v_member, 0, coalesce(v_cur, 'PHP'), 'pending', 'save')
  returning id into v_id;
  return v_id;
end $$;

-- The member's return from a save (or a checkout that saved): the server action
-- read the session and the token from Xendit with the studio key.
create or replace function payment_method_return_apply(p_purchase_id uuid, p_session_status text,
                                                       p_token_id text, p_channel text, p_brand text, p_last4 text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare p xendit_purchases%rowtype; v_old text;
begin
  select * into p from xendit_purchases where id = p_purchase_id;
  if p.id is null or not exists (select 1 from members m where m.id = p.member_id and m.user_id = auth.uid()) then
    raise exception 'that is not your payment' using errcode = 'PT403';
  end if;
  if not (p.kind = 'save' or coalesce(p.save_method, false)) then
    return jsonb_build_object('ok', false, 'reason', 'not_a_save');
  end if;
  if upper(coalesce(p_session_status, '')) <> 'COMPLETED' then
    if p.kind = 'save' and p.status = 'pending'
       and upper(coalesce(p_session_status, '')) in ('EXPIRED', 'CANCELED', 'CANCELLED', 'FAILED') then
      update xendit_purchases set status = 'cancelled', completed_at = now(), updated_at = now()
       where id = p.id and status = 'pending';
    end if;
    return jsonb_build_object('ok', false, 'reason', 'not_completed');
  end if;
  v_old := auto_renew_method_saved_run(p.id, p_token_id, p_channel, p_brand, p_last4);
  if p.kind = 'save' and p.status = 'pending' then
    update xendit_purchases set status = 'succeeded', completed_at = now(), updated_at = now()
     where id = p.id and status = 'pending';
  end if;
  return jsonb_build_object('ok', true, 'replaced_token_id', v_old);
end $$;

-- Checkout: the member kept "Save this method and renew automatically" ticked.
create or replace function xendit_purchase_set_save(p_purchase_id uuid, p_on boolean)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare p xendit_purchases%rowtype;
begin
  select * into p from xendit_purchases where id = p_purchase_id;
  if p.id is null or not exists (select 1 from members m where m.id = p.member_id and m.user_id = auth.uid()) then
    raise exception 'that is not your payment' using errcode = 'PT403';
  end if;
  if p.status <> 'pending' or p.kind <> 'checkout' then
    return jsonb_build_object('ok', false, 'reason', 'not_pending');
  end if;
  if coalesce(p_on, false) and not (
       coalesce((select ss.auto_renew_enabled from studio_settings ss where ss.studio_id = p.studio_id), false)
       and exists (select 1 from membership_plans pl where pl.id = p.plan_id and pl.type = 'recurring')) then
    return jsonb_build_object('ok', false, 'reason', 'not_recurring');
  end if;
  update xendit_purchases set save_method = coalesce(p_on, false), updated_at = now() where id = p.id;
  return jsonb_build_object('ok', true);
end $$;

-- Profile: remove the saved method. Auto-renew goes off. Returns the token so
-- the server action can cancel it on Xendit.
create or replace function payment_method_remove(p_studio_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare v_member uuid; pm member_payment_methods%rowtype;
begin
  select m.id into v_member from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null limit 1;
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select * into pm from member_payment_methods
   where studio_id = p_studio_id and member_id = v_member and status = 'active';
  if pm.id is null then return jsonb_build_object('ok', true, 'token_id', null); end if;
  update member_payment_methods set status = 'removed', removed_at = now(), updated_at = now() where id = pm.id;
  update memberships set auto_renew = false, updated_at = now()
   where studio_id = p_studio_id and member_id = v_member and auto_renew;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'payment_method.removed', 'members', v_member,
          jsonb_build_object('brand', pm.brand, 'last4', pm.last4));
  return jsonb_build_object('ok', true, 'token_id', pm.token_id);
end $$;

-- "Retry": the member updated their method (or wants to try again now).
create or replace function auto_renew_retry(p_membership_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare ms memberships%rowtype;
begin
  select * into ms from memberships where id = p_membership_id;
  if ms.id is null or not exists (select 1 from members m where m.id = ms.member_id and m.user_id = auth.uid()) then
    raise exception 'that is not your plan' using errcode = 'PT403';
  end if;
  if coalesce(ms.renewal_attempts, 0) = 0 and ms.status <> 'past_due' then
    return jsonb_build_object('ok', false, 'reason', 'nothing_due');
  end if;
  return auto_renew_charge_run(ms.id, 'member_retry');
end $$;

create or replace function auto_renew_invite_close(p_studio_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  update auto_renew_invites i set closed_at = coalesce(i.closed_at, now())
   where i.studio_id = p_studio_id
     and exists (select 1 from members m where m.id = i.member_id and m.user_id = auth.uid());
end $$;

-- =============================================================================
-- 6. Staff functions
-- =============================================================================

create or replace function staff_auto_renew(p_member_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare v_studio uuid; pm member_payment_methods%rowtype;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null or not coalesce(is_desk_up(v_studio), false) then
    raise exception 'Only staff of this studio can see this.' using errcode = 'PT403';
  end if;
  select * into pm from member_payment_methods
   where studio_id = v_studio and member_id = p_member_id and status = 'active';
  return jsonb_build_object(
    'enabled', coalesce((select ss.auto_renew_enabled from studio_settings ss where ss.studio_id = v_studio), false),
    'method', case when pm.id is null then null else jsonb_build_object(
                'channel', pm.channel, 'brand', pm.brand, 'last4', pm.last4) end,
    'memberships', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', ms.id, 'plan_name', pl.name, 'auto_renew', ms.auto_renew,
               'next_charge_on', auto_renew_due_date_run(ms.id)
                                 + case ms.renewal_attempts when 0 then 0 when 1 then 2 when 2 then 5 else null end,
               'amount_cents', (plan_price_now_run(coalesce(ms.switch_to_plan_id, ms.plan_id), now()) ->> 'price_cents')::int,
               'currency', ms.currency, 'status', ms.status,
               'attempts', ms.renewal_attempts, 'blocked', ms.renewal_blocked_at is not null,
               'last_charge_at', ms.last_charge_at, 'last_charge_ok', ms.last_charge_ok,
               'last_charge_note', ms.last_charge_note,
               'last_amount_cents', (select x.amount_cents from xendit_purchases x
                                      where x.auto_membership_id = ms.id and x.kind = 'renewal'
                                      order by x.created_at desc limit 1),
               'pending', exists (select 1 from xendit_purchases x where x.auto_membership_id = ms.id
                                     and x.kind = 'renewal' and x.status = 'pending'))
             order by ms.created_at)
        from memberships ms join membership_plans pl on pl.id = ms.plan_id
       where ms.member_id = p_member_id and pl.type = 'recurring'
         and not coalesce(ms.complimentary, false)
         and ms.status in ('active', 'past_due', 'frozen', 'trialing')), '[]'::jsonb));
end $$;

create or replace function staff_auto_renew_retry(p_membership_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare ms memberships%rowtype; v jsonb;
begin
  select * into ms from memberships where id = p_membership_id;
  if ms.id is null or not coalesce(is_desk_up(ms.studio_id), false) then
    raise exception 'Only staff of this studio can do this.' using errcode = 'PT403';
  end if;
  v := auto_renew_charge_run(ms.id, 'staff_retry');
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (ms.studio_id, auth.uid(), 'membership.auto_charge_retry', 'memberships', ms.id, v);
  return v;
end $$;

create or replace function staff_auto_renew_off(p_membership_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare ms memberships%rowtype;
begin
  select * into ms from memberships where id = p_membership_id;
  if ms.id is null or not coalesce(is_desk_up(ms.studio_id), false) then
    raise exception 'Only staff of this studio can do this.' using errcode = 'PT403';
  end if;
  update memberships set auto_renew = false, updated_at = now() where id = ms.id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (ms.studio_id, auth.uid(), 'membership.auto_renew_set', 'memberships', ms.id,
          jsonb_build_object('on', false, 'by', 'staff'));
  return jsonb_build_object('ok', true);
end $$;

-- Members list filter: on, off (a recurring plan without it) or failing.
create or replace function staff_auto_renew_states(p_studio_id uuid)
returns table (member_id uuid, state text)
language plpgsql stable security definer set search_path = public
as $$
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'Only staff of this studio can see this.' using errcode = 'PT403';
  end if;
  return query
  select ms.member_id,
         case when bool_or(ms.renewal_attempts > 0 or ms.renewal_blocked_at is not null) then 'failing'
              when bool_or(ms.auto_renew and auto_renew_managed_run(ms.id)) then 'on'
              else 'off' end
    from memberships ms join membership_plans pl on pl.id = ms.plan_id
   where ms.studio_id = p_studio_id and pl.type = 'recurring'
     and not coalesce(ms.complimentary, false)
     and ms.status in ('active', 'past_due', 'frozen', 'trialing')
   group by ms.member_id;
end $$;

-- Settings: how many methods are saved, on auto-renew and failing (counts only).
create or replace function staff_auto_renew_summary(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'Only owners and managers can see this.' using errcode = 'PT403';
  end if;
  return jsonb_build_object(
    'saved', (select count(*) from member_payment_methods where studio_id = p_studio_id and status = 'active'),
    'on', (select count(*) from memberships ms where ms.studio_id = p_studio_id and ms.auto_renew
             and ms.status in ('active', 'past_due', 'frozen', 'trialing') and auto_renew_managed_run(ms.id)),
    'failing', (select count(*) from memberships ms where ms.studio_id = p_studio_id
                  and ms.status in ('active', 'past_due')
                  and (ms.renewal_attempts > 0 or ms.renewal_blocked_at is not null)));
end $$;

-- Retention: "Payment failed".
create or replace function retention_payment_failed(p_studio_id uuid)
returns table (member_id uuid, member_name text, plan_name text, attempts int, blocked boolean,
               reason text, next_try date, failed_at timestamptz)
language plpgsql stable security definer set search_path = public
as $$
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'Only staff of this studio can see this.' using errcode = 'PT403';
  end if;
  return query
  select m.id, nullif(btrim(m.first_name || ' ' || coalesce(m.last_name, '')), ''), pl.name,
         ms.renewal_attempts, ms.renewal_blocked_at is not null, ms.last_charge_note,
         case when ms.renewal_attempts between 1 and 2
              then auto_renew_due_date_run(ms.id) + case ms.renewal_attempts when 1 then 2 else 5 end end,
         ms.renewal_failed_at
    from memberships ms
    join membership_plans pl on pl.id = ms.plan_id
    join members m on m.id = ms.member_id
   where ms.studio_id = p_studio_id
     and (ms.renewal_attempts > 0 or ms.renewal_blocked_at is not null)
     and ms.status in ('active', 'past_due')
   order by ms.renewal_failed_at;
end $$;

-- =============================================================================
-- 7. Emails and push
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('auto_renew_reminder', 'Your {plan_name} renews {date}',
'Hi {first_name},

Renews {date} for {amount}.

Your {plan_name} renews automatically from your saved payment method. Nothing to do. If you want to change or stop it, you can do that from your plan.

{plan_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Renews {date} for {amount}.</p><p>Your {plan_name} renews automatically from your saved payment method. Nothing to do. If you want to change or stop it, you can do that from your plan.</p><p><a href="{plan_url}">My plan</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 131. Three days before an automatic renewal.'),
('auto_renew_failed', 'We couldn''t renew your {plan_name}',
'Hi {first_name},

We could not charge your {method} for {plan_name}. Update your payment method or pay now and your classes carry on.

Update payment method: {method_url}

Pay now: {pay_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>We could not charge your {method} for {plan_name}. Update your payment method or pay now and your classes carry on.</p><p><a href="{method_url}">Update payment method</a></p><p><a href="{pay_url}">Pay now</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 131. Each failed automatic charge (day 0, 2 and 5).'),
('auto_renew_ended', 'Your {plan_name} has ended',
'Hi {first_name},

Your {plan_name} has ended because the renewal was not paid. Nothing more will be charged, and any classes you already booked still stand.

Whenever you are ready to come back, you can pick a plan here:

{plans_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Your {plan_name} has ended because the renewal was not paid. Nothing more will be charged, and any classes you already booked still stand.</p><p>Whenever you are ready to come back, you can pick a plan here:</p><p><a href="{plans_url}">Plans</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 131. 30 days after the third failed charge, unpaid.'),
('auto_renew_invite', 'Switch on auto-renew so you never miss a class',
'Hi {first_name},

Switch on auto-renew so you never miss a class.

Save a card or your Maya account once and your plan renews by itself at the end of each period. We remind you three days before, and you can turn it off any time.

{profile_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Switch on auto-renew so you never miss a class.</p><p>Save a card or your Maya account once and your plan renews by itself at the end of each period. We remind you three days before, and you can turn it off any time.</p><p><a href="{profile_url}">Add a payment method</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 131. Once, to members already on a recurring plan (and after the Xendit account moves).')
on conflict (key) do nothing;

-- =============================================================================
-- 8. Re-issues (live definitions, asserted edits)
-- =============================================================================
-- re-issue: add_walk_in
CREATE OR REPLACE FUNCTION public.add_walk_in(p_occurrence uuid, p_name text, p_email text, p_mobile text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_scope   text;
  v_occ     class_occurrences%rowtype;
  v_set     studio_settings%rowtype;
  v_ser     class_series%rowtype;
  v_s       studios%rowtype;
  v_tz      text;
  v_today   date;
  v_email   text;
  v_key     text;
  v_member  members%rowtype;
  v_new     boolean := false;
  v_first   text;
  v_last    text;
  v_token   text;
  v_claim   text;
  v_elig    jsonb;
  v_cfg_tier guarantee_tier;
  v_open    boolean;
  v_free    int;
  v_seat    text;
  v_booking uuid;
  v_due     int := null;
  -- plan pick (book_class §2.2)
  v_cand    record;
  v_covers  boolean;
  v_pay     payment_source;
  v_membership uuid;
  v_consume boolean := false;
  v_balance int;
  v_ledger  uuid;
  -- booked elsewhere / alternatives
  v_other   record;
  v_alts    jsonb;
  v_class_when text;
  v_ci      jsonb;
  v_checked boolean := false;
  v_ci_reason text := null;
begin
  v_scope := instructor_scope(p_occurrence);
  if v_scope is not null then
    return jsonb_build_object('ok', false, 'reason', v_scope);
  end if;

  select * into v_occ from class_occurrences where id = p_occurrence for update;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select * into v_s   from studios where id = v_occ.studio_id;
  v_tz := v_s.timezone;
  v_today := (now() at time zone v_tz)::date;

  if v_occ.status <> 'scheduled' then
    return jsonb_build_object('ok', false, 'reason', 'class is not open for booking');
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'reason', 'a valid email is needed');
  end if;
  if coalesce(btrim(p_name), '') = '' then
    return jsonb_build_object('ok', false, 'reason', 'a name is needed');
  end if;
  v_key := normalize_email_key(v_email);

  -- Match by normalized email in this studio, else create an unclaimed member.
  select * into v_member from members
   where studio_id = v_occ.studio_id and normalize_email_key(email) = v_key
   order by created_at limit 1;

  if not found then
    v_first := split_part(btrim(p_name), ' ', 1);
    v_last  := btrim(substr(btrim(p_name), length(v_first) + 1));
    insert into members (studio_id, first_name, last_name, email, phone, source, status)
    values (v_occ.studio_id, v_first, v_last, v_email, nullif(btrim(coalesce(p_mobile,'')), ''),
            'front_desk', 'active')
    returning * into v_member;
    v_new := true;

    -- Mint the invite token the way create_member_invite does, WITHOUT sending
    -- member_invite (walk_in_welcome carries the claim link instead). Inlined
    -- because create_member_invite guards is_desk_up and the caller is an
    -- instructor.
    v_token := encode(gen_random_bytes(24), 'hex');
    delete from member_invites where member_id = v_member.id and accepted_at is null;
    insert into member_invites (studio_id, member_id, email, token_hash, expires_at, created_by)
    values (v_occ.studio_id, v_member.id, v_email,
            encode(digest(v_token, 'sha256'), 'hex'), now() + make_interval(days => 14), auth.uid());
    v_claim := 'https://' || v_s.slug || '.'
               || coalesce(notification_setting('member_app_domain'), 'studiior.app')
               || '/claim/' || v_token;
  end if;

  -- Already in this class?
  if exists (select 1 from bookings
              where occurrence_id = p_occurrence and member_id = v_member.id
                and status in ('booked','attended','pending_payment','waitlisted')) then
    return jsonb_build_object('ok', false, 'reason', 'member already has a seat in this class');
  end if;

  -- A live booking for ANOTHER class today → offer Move here, do not book.
  select b.id as booking_id, o2.name as class_name, o2.starts_at
    into v_other
    from bookings b join class_occurrences o2 on o2.id = b.occurrence_id
   where b.member_id = v_member.id and b.studio_id = v_occ.studio_id
     and b.occurrence_id <> p_occurrence
     and b.status in ('booked','attended')
     and (o2.starts_at at time zone v_tz)::date = v_today
   order by o2.starts_at limit 1;
  if found then
    return jsonb_build_object('ok', false, 'reason', 'booked elsewhere today',
      'booking_id', v_other.booking_id, 'class_name', v_other.class_name,
      'when', fmt_clock(v_other.starts_at, v_tz, coalesce(v_set.time_format,'24h')),
      'member_id', v_member.id, 'new_member', v_new);
  end if;

  -- Capacity.
  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence) - occurrence_seats_held(p_occurrence);
  if v_free < 1 then
    select jsonb_agg(jsonb_build_object(
             'occurrence_id', x.id, 'name', x.name, 'start', x.starts_at,
             'seats_left', x.capacity - occurrence_seats_taken(x.id) - occurrence_seats_held(x.id))
             order by x.starts_at)
      into v_alts
      from (select o3.* from class_occurrences o3
             where o3.studio_id = v_occ.studio_id and o3.status = 'scheduled'
               and o3.id <> p_occurrence
               and o3.starts_at > now()
               and (o3.starts_at at time zone v_tz)::date between v_today and v_today + 1
               and month_published(o3.studio_id, o3.starts_at)
               and (not studio_hides_unstaffed(o3.studio_id) or o3.staffing = 'assigned')
               and o3.capacity - occurrence_seats_taken(o3.id) - occurrence_seats_held(o3.id) > 0
             order by o3.starts_at limit 3) x;
    return jsonb_build_object('ok', false, 'reason', 'class is full',
      'alternatives', coalesce(v_alts, '[]'::jsonb), 'member_id', v_member.id, 'new_member', v_new);
  end if;

  -- ---- seat kind: free first class, else a covering plan, else drop-in -------
  if v_occ.series_id is not null then select * into v_ser from class_series where id = v_occ.series_id; end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier, case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier, case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  -- The class is open to first-timers iff book_first_free's gates pass.
  v_open := coalesce(v_set.free_first_class_enabled, false)
    and v_occ.free_first_override is distinct from 'closed'
    and (coalesce(v_occ.free_first_override = 'open', false)
         or ((not coalesce(v_set.free_first_core_only, false) or v_cfg_tier = 'core')
             and (v_occ.series_id is null or coalesce(v_ser.free_first_allowed, true))))
    and not (not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence))
    and not (v_set.free_first_seats_per_class is not null
             and (select count(*) from bookings b
                   where b.occurrence_id = p_occurrence and b.status = 'booked'
                     and b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp
                                  where gp.guest_booking_id = b.id and gp.host_member_id is null))
                 >= v_set.free_first_seats_per_class);

  v_elig := free_first_eligibility_run(v_occ.studio_id, v_member.id);

  if v_new then perform set_config('studiior.suppress_booking_email', '1', true); end if;

  if (v_elig ->> 'ok')::boolean and v_open then
    -- A comp free-first seat, written as book_first_free writes it. A walk-in is
    -- checked in at once, so the seat is CONFIRMED (non-provisional).
    v_seat := 'free_first';
    perform set_config('studiior.free_first', '1', true);
    insert into bookings (studio_id, occurrence_id, member_id, status, source,
                          payment_source, provisional, confirmed_at)
    values (v_occ.studio_id, p_occurrence, v_member.id, 'booked', 'front_desk', 'comp', false, now())
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence;
    insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                              occurrence_id, guest_booking_id, status, waiver_signed_at)
    values (v_occ.studio_id, null, v_member.id, lower(btrim(v_member.email)),
            p_occurrence, v_booking,
            case when v_member.waiver_signed_at is not null then 'confirmed' else 'invited' end,
            v_member.waiver_signed_at)
    on conflict (studio_id, normalize_email_key(guest_email)) do update
      set host_member_id   = excluded.host_member_id,
          guest_member_id  = excluded.guest_member_id,
          occurrence_id    = excluded.occurrence_id,
          guest_booking_id = excluded.guest_booking_id,
          status           = excluded.status,
          waiver_signed_at = excluded.waiver_signed_at;
    perform confirm_provisional_seats_run(p_occurrence);
  else
    -- A covering plan with credit (book_class §2.2 pick), else an unpaid drop-in.
    for v_cand in
      select ms.id, ms.credits_remaining, mp.restrictions,
             case when mp.type = 'recurring' and mp.credits_per_period is null and ms.credits_remaining is null then 1
                  when mp.type = 'recurring' and coalesce(ms.credits_remaining,0) > 0 then 2
                  when mp.type in ('class_pack','drop_in','trial') and coalesce(ms.credits_remaining,0) > 0 then 3
                  else 99 end as priority
        from memberships ms join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = v_member.id and ms.studio_id = v_occ.studio_id
         and (ms.status in ('active','trialing')
              or (ms.status = 'past_due'
                  -- Decision 131: after the third failed automatic charge, no grace.
                  and ms.renewal_blocked_at is null
                  and now() < coalesce(ms.current_period_end, now()) + make_interval(days => v_set.payment_grace_days)))
         and not (ms.freeze_start is not null and ms.freeze_end is not null and v_today between ms.freeze_start and ms.freeze_end)
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority, ms.expires_on asc nulls last, ms.created_at asc
    loop
      exit when v_cand.priority = 99;
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids', v_occ.class_type_id::text));
      if not v_covers then continue; end if;
      v_pay        := case when v_cand.priority in (1,2) then 'membership'::payment_source else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2,3);
      exit;
    end loop;

    if v_pay is null then
      v_pay := 'drop_in';
      v_seat := 'drop_in';
      select price_cents into v_due from membership_plans
       where studio_id = v_occ.studio_id and type = 'drop_in'
         and visibility = 'public' and status = 'active'
       order by price_cents asc limit 1;
    else
      v_seat := 'plan';
    end if;

    insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source, membership_id)
    values (v_occ.studio_id, p_occurrence, v_member.id, 'booked', 'front_desk', v_pay,
            case when v_pay in ('membership','class_pack') then v_membership end)
    returning id into v_booking;
    update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence;

    if v_consume then
      select coalesce(sum(delta), 0) into v_balance from credit_ledger
       where studio_id = v_occ.studio_id and member_id = v_member.id;
      insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                 booking_id, balance_after, expires_at, actor_user_id)
      select v_occ.studio_id, v_member.id, v_membership, -1, 'booking', v_booking, v_balance - 1,
             case when ms.expires_on is not null then (ms.expires_on + 1)::timestamp at time zone v_tz end,
             auth.uid()
        from memberships ms where ms.id = v_membership
      returning id into v_ledger;
      update memberships set credits_remaining = credits_remaining - 1 where id = v_membership;
      update bookings set credit_entry_id = v_ledger where id = v_booking;
    end if;
  end if;

  -- Checked in at once (method 'instructor'). The §8 window + waiver triggers
  -- fire; if they refuse (window shut, waiver unsigned) the seat stands and the
  -- result says it was not checked in.
  begin
    v_ci := record_check_in(v_booking, 'instructor');
    v_checked := coalesce((v_ci ->> 'ok')::boolean, false);
    if not v_checked then v_ci_reason := v_ci ->> 'reason'; end if;
  exception when others then
    v_checked := false; v_ci_reason := 'check-in not available yet';
  end;

  -- Email. A new member → one combined walk_in_welcome (the booking email was
  -- suppressed above). An existing member → the normal booking email from the
  -- insert trigger; nothing extra here.
  if v_new then
    v_class_when := to_char(v_occ.starts_at at time zone v_tz, 'FMDay FMDD FMMonth, ')
                    || fmt_clock(v_occ.starts_at, v_tz, coalesce(v_set.time_format,'24h'));
    perform queue_notification(v_occ.studio_id, v_member.id, 'walk_in_welcome',
      jsonb_build_object('claim_url', v_claim, 'class_name', v_occ.name,
        'class_when', v_class_when,
        'due_line', case when v_seat = 'drop_in' and v_due is not null
                         then 'Pay ' || fmt_money(v_due, v_s.currency) || ' at the desk today.' else '' end),
      'walk_in_welcome:' || v_booking);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'member_id', v_member.id,
    'seat', v_seat, 'due_cents', v_due, 'new_member', v_new,
    'checked_in', v_checked, 'checkin_reason', v_ci_reason);
end $function$;

-- re-issue: book_class
CREATE OR REPLACE FUNCTION public.book_class(p_occurrence_id uuid, p_member_id uuid, p_source booking_source, p_override_reason text DEFAULT NULL::text, p_payment_source payment_source DEFAULT NULL::payment_source, p_membership_id uuid DEFAULT NULL::uuid)
 RETURNS book_class_result
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_result       book_class_result;
  v_occ          class_occurrences%rowtype;
  v_member       members%rowtype;
  v_set          studio_settings%rowtype;
  v_tz           text;

  v_actor        uuid := auth.uid();
  v_caller_role  text;
  v_trusted      boolean;
  v_is_desk      boolean;
  v_is_self      boolean;
  v_override     boolean := false;
  v_bypassed     text[] := '{}';
  v_comp         boolean := false;
  -- 'booked' unless the member is paying for a drop-in themselves, in which
  -- case the seat is held as 'pending_payment' until Stripe says otherwise.
  v_status       booking_status := 'booked';

  v_window_days  int;
  v_max_per_day  int;
  v_day_count    int;
  v_future_count int;
  v_today        date;

  v_cand         record;
  v_covers       boolean;
  v_restricted   boolean := false;   -- a live plan was blocked purely on class type
  v_peak         jsonb;             -- Decision 24: the paying plan's peak allowance, or null
  v_susp         jsonb;             -- Decision 24: where this member stands on the ladder
  v_pay          payment_source;
  v_membership   uuid;
  v_consume      boolean := false;

  v_booking_id   uuid;
  v_ledger_id    uuid;
  v_balance      int;
  v_position     int;
  v_full         boolean;
  v_phys_full    boolean;   -- capacity reached by REAL seats
  v_held         int;       -- §4.2: seats a live waitlist offer is holding for someone else
  v_join         boolean := false;  -- Decision 133: a coach joins, never leads
begin
  -- ===========================================================================
  -- 0. Locate and authorise. Nothing is written before this passes.
  -- ===========================================================================

  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then
    return (null, null, null, null, 'not_found')::book_class_result;
  end if;

  -- Lockout (migration 044). The studio's own subscription to Studiior has
  -- lapsed past its grace period. Reads stay open everywhere so nothing looks
  -- lost; this is one of the four places where DOING something stops.
  if studio_is_locked(v_occ.studio_id) then
    raise exception 'this studio''s Studiior subscription is not active'
      using errcode = 'PT402',
            hint = 'Reactivate it from Billing. Nothing has been deleted.';
  end if;

  select * into v_member from members where id = p_member_id;
  if not found then
    return (null, null, null, null, 'member_not_found')::book_class_result;
  end if;
  if v_member.studio_id <> v_occ.studio_id then
    return (null, null, null, null, 'member_wrong_studio')::book_class_result;
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  -- --- Trust is a property of the ROLE, never of a missing auth.uid() -------
  --
  -- A null auth.uid() proves nothing: an `authenticated` caller whose JWT
  -- carries no `sub` claim has one too, and migration 002 handed that caller
  -- full booking rights over every member in the studio.
  --
  -- current_user is useless here — inside a security definer function it is
  -- always the function owner, not the caller. The caller's effective role is
  -- the `role` GUC, which is what PostgREST sets per request and what SET ROLE
  -- sets in a direct session; it is NOT changed by security definer entry.
  -- 'none' means no SET ROLE happened at all, i.e. a direct login session.
  --
  -- rolbypassrls is the honest test of "already privileged above RLS":
  -- service_role, postgres and supabase_admin have it, and gain nothing from
  -- this function that they could not do by writing the tables directly.
  -- authenticated, anon and authenticator do not have it.
  v_caller_role := coalesce(nullif(current_setting('role', true), 'none'),
                            session_user);
  v_trusted := exists (
    select 1 from pg_roles
     where rolname = v_caller_role
       and (rolsuper or rolbypassrls)
  );

  v_is_desk := coalesce(is_desk_up(v_occ.studio_id), false)
               or coalesce(current_setting('studiior.late_add', true) = '1', false);
  v_is_self := v_actor is not null
               and v_member.user_id is not null
               and v_member.user_id = v_actor;

  if not (v_trusted or v_is_desk or v_is_self) then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;
  -- A member may only book as themselves, and never on a staff source.
  if not (v_trusted or v_is_desk) and p_source <> 'member' then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;

  -- --- §2.4 comp -----------------------------------------------------------
  -- payment_source is otherwise resolved, never chosen (§2.2). 'comp' is the
  -- single exception the business rules allow, and it is staff-only.
  if p_payment_source is not null then
    if p_payment_source <> 'comp' then
      return (null, null, null, null, 'unsupported_payment_source')
             ::book_class_result;
    end if;
    if not (v_trusted or v_is_desk) then
      return (null, null, null, null, 'not_authorised')::book_class_result;
    end if;
    v_comp := true;
  end if;

  -- Business Rules §2.3: overrides are front desk and above only, and always
  -- carry a reason. Rules 1 (past/cancelled), 4 (waiver) and 6 (duplicate)
  -- stay unoverridable below.
  v_override := p_override_reason is not null
                and btrim(p_override_reason) <> ''
                and (v_trusted or v_is_desk);

  -- ===========================================================================
  -- 1. THE LOCK. Data Model §6 — before anything reads booked_count.
  -- ===========================================================================

  select * into v_occ
    from class_occurrences
   where id = p_occurrence_id
     for update;

  -- Then the member row, which serialises this member's own concurrent
  -- bookings so credits_remaining and credit_ledger.balance_after stay
  -- consistent. Lock order is always occurrence -> member; the nightly expiry
  -- job and the Stripe webhook handlers must take the member lock the same way.
  select * into v_member from members where id = p_member_id for update;

  v_today := (now() at time zone v_tz)::date;

  -- ===========================================================================
  -- 2. Eligibility gate — Business Rules §2.1, in order. First failure wins.
  -- ===========================================================================

  -- 2.1.1 Occurrence is scheduled, not cancelled, not in the past. Not overridable.
  if v_occ.status = 'cancelled' then
    return (null, null, null, null, 'class_cancelled')::book_class_result;
  end if;
  if v_occ.status = 'completed' then
    return (null, null, null, null, 'class_completed')::book_class_result;
  end if;
  -- Decision 100 amendment (b): a roster late add (the studiior.late_add
  -- flag, set by staff_book_member after it authorises desk-up or the
  -- class's own instructor) books into a class that has started, until it
  -- ends; after the end it is class_ended. A member (no flag) keeps the
  -- starts_at guard.
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then
      return (null, null, null, null, 'class_ended')::book_class_result;
    end if;
  elsif v_occ.starts_at <= now() then
    return (null, null, null, null, 'class_in_past')::book_class_result;
  end if;

  -- 2.1.1b Decision 25: the class is on a PUBLISHED month. Placed with the
  -- occurrence checks and BEFORE the booking window, deliberately: an
  -- unpublished class is invisible to members under occ_member_read, so a
  -- member can only reach here with an id they cannot see, and the refusal
  -- names the reason the class is invisible rather than a rule about how far
  -- ahead their plan lets them book. That keeps the two gates composed the
  -- same way on this side as on the screen: "not published" is about the
  -- class, "outside the window" is about the member, and outside_booking_window
  -- goes on meaning exactly what it has since migration 002 — a class on the
  -- timetable that this member may not book YET. month_published() is true for
  -- every studio with the switch off, so nothing changes for them.
  -- Overridable with a reason, like the window: the desk pencilling somebody
  -- into a draft is a deliberate act and is recorded as one.
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    if v_override then
      v_bypassed := v_bypassed || 'month_not_published'::text;
    else
      return (null, null, null, null, 'month_not_published')::book_class_result;
    end if;
  end if;

  -- 2.1.1c Decision 48: a studio may keep an unstaffed class off the member side
  -- until an instructor is on it. The staffing arm of occurrence_member_visible
  -- (the published/scheduled arms are the checks just above): with the switch on
  -- and the class not assigned, it is closed to NEW bookings. A member who
  -- ALREADY holds a non-cancelled booking is unaffected — they keep their seat
  -- and the class stays visible to them (occ_member_own_read). Hard refusal: a
  -- class nobody is teaching is not something even the desk books into.
  if studio_hides_unstaffed(v_occ.studio_id)
     and v_occ.staffing <> 'assigned'
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'not_staffed_yet')::book_class_result;
  end if;

  -- 2.1.1d Decision 91: a class HIDDEN from members (set_occurrence_visibility) is
  -- closed to NEW bookings — including by link and from the desk — unless the
  -- member ALREADY holds a non-cancelled booking on it, so cancel-and-rebook and
  -- waitlist promotion still work for them. Mirrors not_staffed_yet above.
  if v_occ.hidden_from_members
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'class_hidden')::book_class_result;
  end if;

  -- Plan-level overrides for rules 2 and 7 come from the member's highest
  -- priority usable plan (§2.1.2 "plan-level override wins over studio
  -- default"). Read before the gate; the paying source is resolved in §3.
  -- The WINDOW is resolved through member_booking_window_days() — the single
  -- definition of §2.1.2 the member app reads too, so the "Opens for booking"
  -- screen and this rule can never disagree (Decision 36). The daily cap keeps
  -- its own read of the SAME row (identical selection) so behaviour is unchanged.
  v_window_days := member_booking_window_days(p_member_id);
  select mp.max_bookings_per_day
    into v_max_per_day
    from memberships ms
    join membership_plans mp on mp.id = ms.plan_id
   where ms.member_id  = p_member_id
     and ms.studio_id  = v_occ.studio_id
     and ms.status in ('active','trialing')
     and (ms.expires_on is null or ms.expires_on >= v_today)
     and (mp.booking_window_days is not null or mp.max_bookings_per_day is not null)
   order by case mp.type when 'recurring' then 1 when 'trial' then 2 else 3 end,
            ms.expires_on asc nulls last
   limit 1;

  v_max_per_day := coalesce(v_max_per_day, v_set.max_bookings_per_day);

  -- 2.1.2 Booking window.
  if not v_override then
    if v_occ.starts_at > now() + make_interval(days => v_window_days) then
      return (null, null, null, null, 'outside_booking_window')::book_class_result;
    end if;
  elsif v_occ.starts_at > now() + make_interval(days => v_window_days) then
    v_bypassed := v_bypassed || 'booking_window'::text;
  end if;

  -- 2.1.3 Booking cutoff. Default 0 — booking allowed right up to start.
  -- Decision 100 (c): a staff add (studiior.staff_add, set by staff_book_member
  -- for a roster or profile booking before the class starts) is not bound by
  -- the booking cut-off either.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif not v_override then
    if v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
      return (null, null, null, null, 'past_booking_cutoff')::book_class_result;
    end if;
  elsif v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
    v_bypassed := v_bypassed || 'booking_cutoff'::text;
  end if;

  -- 2.1.3b Decision 30 belt: a self-serve LEAD owed a free first class must
  -- spend it on the free path (book_first_free), not a paid drop-in. Gated on
  -- status = 'lead' — Decision 15's self-signup with no plan; an active member
  -- (including one bringing a guest through book_guest, which books their own
  -- seat here) is never a lead and books normally. Fires only when they book
  -- themselves (not desk/override) and are still eligible, and before the waiver
  -- gate, so a fresh unsigned lead is routed to the free path (which gates the
  -- waiver at check-in) rather than told to sign. The switch off makes
  -- free_first_eligibility return ok=false, so nothing here fires.
  if v_is_self and not (v_is_desk or v_trusted or v_override)
     and v_member.status = 'lead'
     and (free_first_eligibility(v_occ.studio_id, v_member.id) ->> 'ok')::boolean then
    return (null, null, null, null, 'use_free_first')::book_class_result;
  end if;

  -- 2.1.3c Decision 73: while this member's free first class is still
  -- PROVISIONAL (Decision 30 grouped — booked but awaiting its cutoff), they may
  -- not make any other app booking OR join a waitlist. A pending free class is
  -- undecided, and stacking bookings on top of it is what this prevents. Self
  -- only (a desk or service booking is never affected); never the free-first
  -- booking itself (that goes through book_first_free, not here); and a
  -- studio-offered waitlist PROMOTION is exempt (respond_to_offer sets
  -- studiior.waitlist_promoting). Tied to a host-null guest_passes row, so it is
  -- precisely a free-first seat and inert for every member not holding one.
  if v_is_self and not (v_is_desk or v_trusted)
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and exists (
       select 1 from bookings b
         join guest_passes gp on gp.guest_booking_id = b.id and gp.host_member_id is null
        where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
          and b.payment_source = 'comp' and b.provisional and b.status = 'booked')
  then
    return (null, null, null, null, 'free_first_pending')::book_class_result;
  end if;

  -- 2.1.4 Waiver. Not overridable. Decision 34: a signature is tied to a waiver
  -- version, and a NEW version marked requires_resign turns an older signature
  -- stale — a member who signed only an earlier required version is treated as
  -- unsigned. A studio with no version yet is unaffected (the current-version
  -- subquery finds nothing), so existing bare-timestamp signatures stand.
  if v_set.require_waiver then
    if v_member.waiver_signed_at is null then
      -- Part B: require_waiver is on but the studio has published NO version, so
      -- there is nothing to sign in the app. A distinct reason, so the member is
      -- pointed at the studio rather than told to "please sign" a screen with
      -- nothing on it. The desk paper path can still sign them.
      if not exists (select 1 from waiver_versions where studio_id = v_occ.studio_id) then
        return (null, null, null, null, 'waiver_unavailable')::book_class_result;
      end if;
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
    if exists (
      select 1 from waiver_versions wv
       where wv.studio_id = v_occ.studio_id
         and wv.requires_resign
         and wv.created_at = (select max(created_at) from waiver_versions
                               where studio_id = v_occ.studio_id)
         and not exists (select 1 from waiver_signatures ws
                          where ws.member_id = v_member.id and ws.version_id = wv.id))
    then
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
  end if;

  -- 2.1.5 Member status — Decision 15. A `lead` passes here, and is held to
  -- drop-in by the guard after §2.2 resolution below.
  if not book_class_status_ok(v_member.status) then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- 2.1.6 No existing live booking for this occurrence. Not overridable.
  -- Mirrors the bookings_one_live_per_member partial unique index.
  if exists (
    select 1 from bookings
     where occurrence_id = p_occurrence_id
       and member_id     = p_member_id
       and status in ('booked','waitlisted','attended','no_show','pending_payment')
  ) then
    -- 'pending_payment' is in this list, and deliberately NOT in the daily or
    -- forward limit counts below: a member may not start two checkouts for the
    -- same class, but three abandoned checkouts must not exhaust the limits on
    -- classes they never paid for.
    return (null, null, null, null, 'already_booked')::book_class_result;
  end if;

  -- 2.1.7 Daily limit, counted in studio-local days.
  if v_max_per_day is not null then
    select count(*) into v_day_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted','attended','no_show')
       and (o.starts_at at time zone v_tz)::date
         = (v_occ.starts_at at time zone v_tz)::date;

    if v_day_count >= v_max_per_day then
      if v_override then
        v_bypassed := v_bypassed || 'daily_limit'::text;
      else
        return (null, null, null, null, 'daily_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- 2.1.8 Forward limit on live future bookings.
  if v_set.max_future_bookings is not null then
    select count(*) into v_future_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted')
       and o.starts_at > now();

    if v_future_count >= v_set.max_future_bookings then
      if v_override then
        v_bypassed := v_bypassed || 'future_limit'::text;
      else
        return (null, null, null, null, 'future_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3. Payment source resolution — Business Rules §2.2, Decision 1.
  --    unlimited membership -> limited membership allowance -> pack credits
  --    soonest expiry first -> drop-in. The member never chooses.
  --    Consumed at booking time, not at attendance (§2.2, §6).
  -- ===========================================================================

  if v_comp then
    -- §2.4: nothing consumed, nothing charged. The booking is an ordinary
    -- 'booked' row, so check-in, challenges and milestones count it exactly
    -- like any other attendance. Rule 2.1.9 is vacuous — no membership is
    -- paying, so no membership's class-type restriction applies.
    v_pay     := 'comp';
    v_consume := false;
  else
    for v_cand in
      select ms.id,
             ms.credits_remaining,
             mp.restrictions,
             case
               -- credits_per_period null on a recurring plan == unlimited
               -- (Data Model §7).
               when mp.type = 'recurring'
                    and mp.credits_per_period is null
                    and ms.credits_remaining is null              then 1
               when mp.type = 'recurring'
                    and coalesce(ms.credits_remaining, 0) > 0     then 2
               when mp.type in ('class_pack','drop_in','trial')
                    and coalesce(ms.credits_remaining, 0) > 0     then 3
               else 99
             end as priority
        from memberships ms
        join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = p_member_id
         -- Decision 100: when staff pin a specific plan, consider only it.
         and (p_membership_id is null or ms.id = p_membership_id)
         and ms.studio_id = v_occ.studio_id
         -- Decision 116: a private pack is spent only at the private booking
         -- step, never on a group class (a holder of only a private pack books
         -- a group class as a drop-in, exactly as before).
         and not coalesce(mp.private_pack, false)
         -- §7.3 / Decision 4: past_due blocks NEW bookings only once the
         -- studio's grace period has run out.
         and (
               ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                -- Decision 131: after the third failed automatic charge, no grace.
                and ms.renewal_blocked_at is null
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_set.payment_grace_days))
         )
         -- §7.4: a frozen membership cannot book.
         and not (ms.freeze_start is not null and ms.freeze_end is not null
                  and v_today between ms.freeze_start and ms.freeze_end)
         -- §6: a credit cannot be spent past its expiry.
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority,
                ms.expires_on asc nulls last,   -- soonest expiry first
                ms.created_at asc
    loop
      exit when v_cand.priority = 99;

      -- §2.1.9 plan restrictions: an empty or absent class_type_ids covers
      -- everything.
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids',
                                    v_occ.class_type_id::text));

      if not v_covers then
        v_restricted := true;   -- remembered for the §2.1.9 failure below
        continue;
      end if;

      v_pay        := case when v_cand.priority in (1, 2)
                           then 'membership'::payment_source
                           else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2, 3);
      exit;
    end loop;

    if v_pay is null then
      -- Decision 100: staff pinned a plan that did not resolve or does not cover
      -- this class. Refuse with plan_not_covering rather than falling to drop-in.
      if p_membership_id is not null then
        return (null, null, null, null, 'plan_not_covering')::book_class_result;
      end if;
      -- §2.1.9: the member holds a live plan and it does not cover this class
      -- type. That is a specific refusal, not a silent fall-through to drop-in.
      if v_restricted then
        if v_override then
          v_bypassed := v_bypassed || 'plan_restriction'::text;
        else
          return (null, null, null, null, 'class_type_not_in_plan')::book_class_result;
        end if;
      end if;
      -- §2.2 priority 4: nothing covers it, so the class is a drop-in. The
      -- charge itself is a payments row raised by the caller against the
      -- returned booking; no credit is consumed here.
      -- Decision 49: the plan they would book on is frozen. Rather than
      -- silently charge a drop-in, refuse with its own reason (the member app
      -- says "paused until {date}"). A usable non-frozen pack was already
      -- resolved above, so this only fires when a frozen membership is the
      -- only plan they have.
      if exists (
        select 1 from memberships ms2
         where ms2.member_id = p_member_id and ms2.studio_id = v_occ.studio_id
           and ms2.freeze_start is not null and ms2.freeze_end is not null
           and v_today between ms2.freeze_start and ms2.freeze_end
      ) then
        return (null, null, null, null, 'membership_frozen')::book_class_result;
      end if;
      v_pay := 'drop_in';

      -- Decision 73 (c): pay at the desk is EARNED. This booking resolved to an
      -- unpaid desk drop-in; refuse it (desk_pay_blocked) when the member has
      -- lost the privilege. 'earned' mode: once they have a no-show or late
      -- cancel on a desk booking (members.desk_pay_blocked_at set). 'first_visit
      -- _only' mode: once they have ever held a desk booking that was not
      -- cancelled in time. The app then shows "pay online to book". Self only; a
      -- desk/staff booking and a studio-offered waitlist promotion are never
      -- blocked, and the instructor desk RPCs do not reach book_class at all.
      if v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           (coalesce(v_set.desk_pay_mode, 'earned') = 'earned'
              and exists (select 1 from members dm
                           where dm.id = p_member_id and dm.desk_pay_blocked_at is not null))
           or
           (coalesce(v_set.desk_pay_mode, 'earned') = 'first_visit_only'
              and exists (select 1 from bookings db
                           where db.member_id = p_member_id and db.studio_id = v_occ.studio_id
                             and db.payment_source = 'drop_in' and db.status <> 'cancelled'))
         )
      then
        return (null, null, null, null, 'desk_pay_blocked')::book_class_result;
      end if;

      -- Decision 73: a studio may cap how many UNPAID app bookings a member
      -- holds (max_unpaid_bookings; null = no limit = today's behaviour). This
      -- booking has resolved to an unpaid drop-in; if the member already holds
      -- that many unpaid drop-ins, refuse with pay_first — the app then offers
      -- Pay now / Pay at the desk. Self only: a desk booking (money at the
      -- counter) and a studio-offered waitlist promotion are never capped. A
      -- booking counts while it is a live drop-in with no settling payment row;
      -- a desk or Pay-now payment clears it (73b flips payment_source off
      -- drop_in), so a paid booking no longer counts.
      if v_set.max_unpaid_bookings is not null
         and v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           select count(*) from bookings b
            where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
              and b.payment_source = 'drop_in'
              and b.status in ('booked', 'pending_payment')
              and not exists (select 1 from payments p
                               where p.booking_id = b.id
                                 and p.status in ('succeeded', 'partially_refunded'))
         ) >= v_set.max_unpaid_bookings
      then
        return (null, null, null, null, 'pay_first')::book_class_result;
      end if;
    end if;
  end if;

  -- The seat is held while the member pays for it.
  --
  -- Only when the MEMBER is booking their own drop-in and the studio has a
  -- connected Stripe account. A staff booking at the desk is money changing
  -- hands in the room, and a studio with no Stripe connected has no checkout to
  -- send anyone to — both of those still book outright, exactly as before, which
  -- is also why every existing fixture in the suite is unaffected.
  if v_pay = 'drop_in' and p_source = 'member'
     and (exists (
       select 1 from studios s
        where s.id = v_occ.studio_id and s.stripe_account_id is not null
     )
     -- Decision 88 (e): the online checkout seat is a payment hold, never a
     -- confirmed unpaid seat. checkout_hold_class sets this flag.
     or coalesce(current_setting('studiior.checkout_hold', true), '') = '1')
  then
    v_status := 'pending_payment';
  end if;

  -- Decision 103 (p): under 'staff_only' a member never leaves a seat confirmed
  -- and unpaid. Self only; staff, the desk, a studio-offered waitlist promotion
  -- and the online checkout hold (checkout_hold_class) are unchanged.
  if v_pay = 'drop_in' and v_status = 'booked'
     and v_is_self and not (v_is_desk or v_trusted)
     and coalesce(v_set.desk_pay_mode, 'earned') = 'staff_only'
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and current_setting('studiior.checkout_hold', true) is distinct from '1'
  then
    return (null, null, null, null, 'pay_online')::book_class_result;
  end if;

  -- Decision 15's second half, after §2.2 has resolved who pays. A lead has
  -- bought nothing, so it should always be drop-in by this point; if it is
  -- not, staff have attached a plan to somebody they never activated, and
  -- spending its credits is not what `lead` is meant to allow.
  if v_member.status = 'lead' and v_pay <> 'drop_in' then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- ===========================================================================
  -- 2.1.9 SUSPENSION — Decision 24.
  --
  -- In the §2.1 gate and not beside the peak rule, because it has nothing to do
  -- with which plan pays: a suspended member is suspended whatever they were
  -- going to book it with, including a drop-in they would have paid cash for.
  --
  -- IT RESTRICTS ADVANCE BOOKING ONLY. Same-day still works, on whatever seats
  -- are left — the penalty is losing the ability to hold a place ahead of
  -- everyone else, not being shut out of the studio. A suspension that stopped
  -- somebody walking in would cost the studio the sale as well as the member the
  -- class, and it would be a harsher thing than any studio described wanting.
  --
  -- The allowance still applies on top: a suspension does not hand out free peak
  -- slots, and a member with nothing left is refused by the rule below whether
  -- or not they are suspended.
  --
  -- Overridable, like the other capacity-shaped rules. A studio that wants to
  -- let somebody in anyway has heard the reason at the counter.
  -- ===========================================================================
  v_susp := member_suspension(p_member_id);
  if v_susp is not null and (v_susp ->> 'suspended')::boolean
     and (v_occ.starts_at at time zone v_tz)::date > v_today
  then
    if v_override then
      v_bypassed := v_bypassed || 'suspended'::text;
    else
      return (null, null, null, null, 'suspended')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 3b. THE PEAK ALLOWANCE — Decision 24.
  --
  -- AFTER §2.2, and that placement is the whole correctness argument: the plan
  -- that PAYS is the plan held to its allowance. Resolving it up in the §2.1
  -- gate would mean a second plan-priority query beside the one rules 2 and 7
  -- use, and the two would pick the same plan right up until they did not —
  -- a member holding both an unlimited plan and a pack would have the pack's
  -- booking measured against the unlimited plan's allowance.
  --
  -- Only a membership can consume one. A drop-in and a pack cannot carry an
  -- allowance at all (migration 104's CHECK), so `v_pay = 'membership'` is not
  -- an optimisation, it is the rule.
  --
  -- peak_allowance_state() answers null for a plan with no allowance AND for a
  -- studio with the switch off, so a studio that has never heard of this
  -- feature takes one null check and nothing else.
  --
  -- WAITLISTING NEEDS NO SPECIAL CASE. This refuses before §4, so a member with
  -- nothing left cannot join the queue for a peak class either — which is the
  -- honest answer, rather than letting them wait for an offer they could not
  -- accept. And nothing is CONSUMED here: the ledger row is written by the
  -- trigger when a seat actually becomes real, so a waitlisted row costs
  -- nothing and a promotion costs one. `respond_to_offer()` cancels the
  -- waitlist row and calls this function again, so a promotion is measured
  -- against the allowance as it stands at that moment, not at join time.
  -- ===========================================================================
  if v_pay = 'membership' and v_membership is not null
     and occurrence_is_peak(p_occurrence_id)
  then
    v_peak := peak_allowance_state(v_membership,
                                   (v_occ.starts_at at time zone v_tz)::date);
    if v_peak is not null and (v_peak ->> 'remaining')::int <= 0 then
      if v_override then
        v_bypassed := v_bypassed || 'peak_allowance'::text;
      else
        return (null, null, null, null, 'peak_allowance_exhausted')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3c. COACHES JOIN, NEVER LEAD — Decision 133.
  --
  -- A member's own booking by an active coach of this studio, or paid with a
  -- staff-only free plan (the Complimentary Team plan), is a join booking. It
  -- needs one paid non-join booking already in the class, never the coach's own
  -- class, and never the last seat while a paying member waits. Staff and the
  -- desk book as front_desk and are unchanged.
  -- ===========================================================================
  if p_source = 'member' then
    v_join := coalesce(booking_is_join_run(p_member_id, v_occ.studio_id, v_pay, v_membership), false);
  end if;
  if v_join then
    if coalesce(join_coach_teaches_run(p_member_id, p_occurrence_id), false) then
      return (null, null, null, null, 'coach_own_class')::book_class_result;
    end if;
    if coalesce(occurrence_member_paid_run(p_occurrence_id), 0) < 1 then
      return (null, null, null, null, 'coach_join_first')::book_class_result;
    end if;
    if exists (select 1 from bookings w
                where w.occurrence_id = p_occurrence_id and w.status = 'waitlisted'
                  and not coalesce(w.is_join, false)) then
      return (null, null, null, null, 'join_last_seat')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 4. Capacity — §2.1.10, §4.1, §5. booked_count was read under the lock.
  -- ===========================================================================

  -- §4.2: a pending waitlist offer HOLDS its seat — the offered member was
  -- formally offered it, and general booking must not take it from under them.
  -- Derived from live offers at gate time rather than cached: booked_count goes
  -- on counting real seats only, so the nightly reconcile stays a no-op, and the
  -- hold ends the instant the offer does (expired-but-unswept offers hold
  -- nothing — occurrence_seats_held gates on expires_at > now()). The offered
  -- member's own offer is excluded, or accepting through respond_to_offer would
  -- be refused for the very seat they were offered.
  v_held      := occurrence_seats_held(p_occurrence_id, p_member_id);
  v_phys_full := v_occ.booked_count >= v_occ.capacity;
  v_full      := (v_occ.booked_count + v_held) >= v_occ.capacity;

  if v_full and not v_override then
    if not v_set.waitlist_enabled then
      return (null, null, null, null, 'class_full')::book_class_result;
    end if;

    -- §4.4: no promotions inside waitlist_cutoff_minutes, so joining there is
    -- an offer that can never be made.
    if v_occ.starts_at < now() + make_interval(mins => v_set.waitlist_cutoff_minutes) then
      return (null, null, null, null, 'waitlist_closed')::book_class_result;
    end if;

    -- §4.1: strictly FIFO, no priority tiers in V1, and NO credit consumed on
    -- joining. The paying source is re-resolved when the offer is accepted
    -- (§4.2.4), so it is deliberately left null on the row — including for a
    -- comp, whose comp intent must be supplied again at promotion.
    select coalesce(max(waitlist_position), 0) + 1
      into v_position
      from bookings
     where occurrence_id = p_occurrence_id
       and status = 'waitlisted';

    insert into bookings (
      studio_id, occurrence_id, member_id, status, source,
      payment_source, membership_id, waitlist_position, is_join
    ) values (
      v_occ.studio_id, p_occurrence_id, p_member_id, 'waitlisted', p_source,
      null, null, v_position, v_join
    ) returning id into v_booking_id;

    update class_occurrences
       set waitlist_count = waitlist_count + 1
     where id = p_occurrence_id;

    return (v_booking_id, 'waitlisted'::booking_status, null, v_position, null)
           ::book_class_result;
  end if;

  if v_full then
    -- §2.3 / §5 / §14: a staff override reaches here. Two shapes, told apart for
    -- the audit: physically full is a walk-in booked OVER capacity; held-only is
    -- the desk deliberately taking a seat reserved for a waitlisted member (the
    -- offer stands and will fail on acceptance — a deliberate act, §14). The hold
    -- is never applied to an override, so front desk can always seat someone.
    if v_phys_full then
      v_bypassed := v_bypassed || 'capacity'::text;
    else
      v_bypassed := v_bypassed || 'held_seat'::text;
    end if;
  end if;

  -- ===========================================================================
  -- 5. Write. Booking, ledger and booked_count, one transaction.
  -- ===========================================================================

  insert into bookings (
    studio_id, occurrence_id, member_id, status, source,
    payment_source, membership_id, override_reason, overridden_rules, is_join
  ) values (
    v_occ.studio_id, p_occurrence_id, p_member_id, v_status, p_source,
    v_pay, case when v_pay in ('membership','class_pack') then v_membership end,
    -- §2.3: a reason that bypassed nothing was not an override, so it is not
    -- recorded as one.
    case when array_length(v_bypassed, 1) is not null then p_override_reason end,
    case when array_length(v_bypassed, 1) is not null then v_bypassed end,
    v_join
  ) returning id into v_booking_id;

  if v_consume then
    -- §6: the balance is derived from the ledger, never edited in place, and
    -- every row carries balance_after so any point in history is
    -- reconstructable without replaying. balance_after is the member's total
    -- credit balance across every source; the member row lock above makes the
    -- read-then-write safe.
    select coalesce(sum(delta), 0) into v_balance
      from credit_ledger
     where studio_id = v_occ.studio_id
       and member_id = p_member_id;

    insert into credit_ledger (
      studio_id, member_id, membership_id, delta, reason,
      booking_id, balance_after, expires_at, actor_user_id
    )
    select v_occ.studio_id, p_member_id, v_membership, -1, 'booking',
           v_booking_id, v_balance - 1,
           case when ms.expires_on is not null
                then (ms.expires_on + 1)::timestamp at time zone v_tz end,
           v_actor
      from memberships ms
     where ms.id = v_membership
    returning id into v_ledger_id;

    -- credits_remaining is a cache. Written in the same transaction as the
    -- ledger row, never independently of it.
    update memberships
       set credits_remaining = credits_remaining - 1
     where id = v_membership;

    update bookings set credit_entry_id = v_ledger_id where id = v_booking_id;
  end if;

  update class_occurrences
     set booked_count = booked_count + 1
   where id = p_occurrence_id;

  -- §2.3 / §13: every override that actually bypassed a rule is audited with
  -- actor and reason. The booking row carries the same reason (above) so it is
  -- visible without a join to audit_logs.
  if v_override and array_length(v_bypassed, 1) is not null then
    insert into audit_logs (
      studio_id, actor_user_id, action, entity_table, entity_id, after
    ) values (
      v_occ.studio_id, v_actor, 'booking.override', 'bookings', v_booking_id,
      jsonb_build_object(
        'reason',        p_override_reason,
        'rules_bypassed', to_jsonb(v_bypassed),
        'occurrence_id', p_occurrence_id,
        'member_id',     p_member_id,
        'over_capacity', v_occ.booked_count + 1 > v_occ.capacity
      )
    );
  end if;

  -- Decision 30 amendment: a seat that counts toward the headcount may have just
  -- completed a free class's confirm-at total, confirming its provisional free
  -- seats at once. A no-op when the class has none or is still short.
  if v_status in ('booked', 'pending_payment') then
    perform confirm_provisional_seats_run(p_occurrence_id);
  end if;

  -- The caller needs to know it is holding rather than booked, because that is
  -- what decides whether the member is sent to Checkout next.
  return (v_booking_id, v_status, v_pay, null, null)
         ::book_class_result;
end $function$;

-- re-issue: member_covers_occurrence
CREATE OR REPLACE FUNCTION public.member_covers_occurrence(p_occurrence_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio    uuid;
  v_class_type uuid;
  v_starts    timestamptz;
  v_tz        text;
  v_member    uuid;
  v_today     date;
  v_grace     int;
begin
  select o.studio_id, o.class_type_id, o.starts_at, s.timezone,
         coalesce(st.payment_grace_days, 0)
    into v_studio, v_class_type, v_starts, v_tz, v_grace
    from class_occurrences o
    join studios s on s.id = o.studio_id
    left join studio_settings st on st.studio_id = o.studio_id
   where o.id = p_occurrence_id;
  if v_studio is null then
    raise exception 'no such class' using errcode = 'PT404';
  end if;
  v_today := (v_starts at time zone v_tz)::date;

  -- The caller's own member row at this studio. A stranger / non-member reads
  -- false (never another member's coverage); staff and service may ask too.
  select id into v_member from members
   where user_id = auth.uid() and studio_id = v_studio;
  if v_member is null then
    if is_manager_up(v_studio) or is_service_context() then
      return false;  -- no member in context, nothing to cover
    end if;
    raise exception 'not a member of that studio' using errcode = 'PT403';
  end if;

  return exists (
    select 1
      from memberships ms
      join membership_plans mp on mp.id = ms.plan_id
     where ms.member_id = v_member
       and ms.studio_id = v_studio
       -- §7.3 / Decision 4: past_due still covers inside the grace window.
       and (
             ms.status in ('active', 'trialing')
          or (ms.status = 'past_due'
              -- Decision 131: after the third failed automatic charge, no grace.
              and ms.renewal_blocked_at is null
              and now() < coalesce(ms.current_period_end, now())
                          + make_interval(days => v_grace))
       )
       -- §7.4: a frozen membership cannot book.
       and not (ms.freeze_start is not null and ms.freeze_end is not null
                and v_today between ms.freeze_start and ms.freeze_end)
       -- §6: a credit cannot be spent past its expiry.
       and (ms.expires_on is null or ms.expires_on >= v_today)
       -- priority 1–3: unlimited recurring, or any plan with credits left.
       and (
             (mp.type = 'recurring' and mp.credits_per_period is null and ms.credits_remaining is null)
          or (mp.type = 'recurring' and coalesce(ms.credits_remaining, 0) > 0)
          or (mp.type in ('class_pack', 'drop_in', 'trial') and coalesce(ms.credits_remaining, 0) > 0)
       )
       -- §2.1.9: an empty/absent class_type_ids covers everything.
       and (
             (mp.restrictions -> 'class_type_ids') is null
          or jsonb_typeof(mp.restrictions -> 'class_type_ids') <> 'array'
          or jsonb_array_length(mp.restrictions -> 'class_type_ids') = 0
          or (v_class_type is not null
              and jsonb_exists(mp.restrictions -> 'class_type_ids', v_class_type::text))
       )
  );
end $function$;

-- re-issue: member_live_plans
CREATE OR REPLACE FUNCTION public.member_live_plans(p_member_id uuid)
 RETURNS TABLE(membership_id uuid, plan_id uuid, plan_name text, plan_type plan_type, status membership_status, credits_remaining integer, unlimited boolean, expires_on date, renews_on date, frozen boolean, freeze_end date, usable boolean, used_first boolean, "position" integer, complimentary boolean, auto_renew boolean, price_cents integer, currency text, billing_interval text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
                -- Decision 131: after the third failed automatic charge, no grace.
                and ms.renewal_blocked_at is null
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
end $function$;

-- re-issue: staff_booking_options
CREATE OR REPLACE FUNCTION public.staff_booking_options(p_member_id uuid, p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_occ    class_occurrences%rowtype;
  v_set    studio_settings%rowtype;
  v_member members%rowtype;
  v_tz     text;
  v_today  date;
  v_mgr    boolean;
  v_opts   jsonb := '[]'::jsonb;
  v_preselect int := 0;
  v_idx    int := 0;
  v_first_plan int := null;
  v_cand   record;
  v_covers boolean;
  v_label  text;
  v_total  int;
  v_dropin int;
  v_unpaid int;
  v_cap    int;
  v_blocked boolean;
  v_elig   jsonb;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  -- Decision 100 amendment (b): desk-up, or the class's own instructor.
  if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
          or coalesce(is_this_instructor(v_occ.instructor_id), false)) then
    raise exception 'only the desk and up, or the class instructor, book for a member' using errcode = 'PT403';
  end if;
  select * into v_member from members where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  if not found then raise exception 'no such member' using errcode = 'PT404'; end if;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;
  v_today := (now() at time zone v_tz)::date;
  v_mgr := coalesce(is_manager_up(v_occ.studio_id), false) or is_service_context();

  -- Covering plans and passes, in book_class's own priority order.
  for v_cand in
    select ms.id, ms.credits_remaining, ms.expires_on, mp.name, mp.restrictions,
           mp.type, mp.credits, mp.credits_per_period,
           case
             when mp.type = 'recurring' and mp.credits_per_period is null
                  and ms.credits_remaining is null then 1
             when mp.type = 'recurring' and coalesce(ms.credits_remaining,0) > 0 then 2
             when mp.type in ('class_pack','drop_in','trial') and coalesce(ms.credits_remaining,0) > 0 then 3
             else 99 end as priority
      from memberships ms join membership_plans mp on mp.id = ms.plan_id
     where ms.member_id = p_member_id and ms.studio_id = v_occ.studio_id
       and (ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                -- Decision 131: after the third failed automatic charge, no grace.
                and ms.renewal_blocked_at is null
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_set.payment_grace_days)))
       and not (ms.freeze_start is not null and ms.freeze_end is not null
                and v_today between ms.freeze_start and ms.freeze_end)
       and (ms.expires_on is null or ms.expires_on >= v_today)
     order by priority, ms.expires_on asc nulls last, ms.created_at asc
  loop
    continue when v_cand.priority = 99;
    v_covers := (v_cand.restrictions -> 'class_type_ids') is null
             or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
             or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
             or (v_occ.class_type_id is not null
                 and jsonb_exists(v_cand.restrictions -> 'class_type_ids', v_occ.class_type_id::text));
    continue when not v_covers;
    if v_cand.priority = 1 then
      v_label := v_cand.name;
    else
      v_total := coalesce(v_cand.credits, v_cand.credits_per_period);
      v_label := v_cand.name || ', ' || coalesce(v_cand.credits_remaining,0)::text
                 || coalesce(' of ' || v_total::text, '') || ' credits'
                 || coalesce(', valid to ' || to_char(v_cand.expires_on, 'FMDD FMMon'), '');
    end if;
    v_opts := v_opts || jsonb_build_object('kind','plan','membership_id',v_cand.id,'label',v_label);
    if v_first_plan is null then v_first_plan := v_idx; end if;
    v_idx := v_idx + 1;
  end loop;

  -- Free first class, or the manager-up override when not eligible.
  -- the unguarded twin: this definer is desk-up itself (checked above).
  v_elig := free_first_eligibility_run(v_occ.studio_id, p_member_id);
  if (v_elig ->> 'ok')::boolean then
    v_opts := v_opts || jsonb_build_object('kind','free_first','label','Free first class');
    v_idx := v_idx + 1;
  elsif v_mgr then
    v_opts := v_opts || jsonb_build_object('kind','free_first_override','label','Free first class (override)');
    v_idx := v_idx + 1;
  end if;

  -- Drop-in, paid at the studio. The price is the cheapest active public drop-in plan.
  select min(price_cents) into v_dropin from membership_plans
   where studio_id = v_occ.studio_id and type = 'drop_in'
     and status = 'active' and visibility = 'public';
  v_opts := v_opts || jsonb_build_object('kind','drop_in_paid',
             'label','Drop-in, paid at the studio','price_cents',v_dropin);
  v_idx := v_idx + 1;

  -- Drop-in, pay later — only when the unpaid cap allows and desk pay is not blocked.
  v_cap := v_set.max_unpaid_bookings;
  v_blocked := exists (select 1 from members dm where dm.id = p_member_id and dm.desk_pay_blocked_at is not null)
               and coalesce(v_set.desk_pay_mode,'earned') = 'earned';
  select count(*) into v_unpaid from bookings b
   where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
     and b.payment_source = 'drop_in' and b.status in ('booked','pending_payment')
     and not exists (select 1 from payments p where p.booking_id = b.id
                       and p.status in ('succeeded','partially_refunded'));
  if not v_blocked and (v_cap is null or v_unpaid < v_cap) then
    v_opts := v_opts || jsonb_build_object('kind','drop_in_later','label','Drop-in, pay later');
    v_idx := v_idx + 1;
  end if;

  -- Complimentary — manager-up.
  if v_mgr then
    v_opts := v_opts || jsonb_build_object('kind','complimentary','label','Complimentary');
    v_idx := v_idx + 1;
  end if;

  v_preselect := coalesce(v_first_plan, 0);

  return jsonb_build_object(
    'member_first', v_member.first_name,
    'class_name', coalesce((select name from class_types where id = v_occ.class_type_id), v_occ.name, 'a class'),
    'starts_at', v_occ.starts_at,
    'ends_at', v_occ.ends_at,
    'late_add', now() >= v_occ.starts_at,
    'ended', now() >= v_occ.ends_at,
    'method', case when coalesce(is_this_instructor(v_occ.instructor_id), false)
                     and not coalesce(is_desk_up(v_occ.studio_id), false)
                   then 'instructor' else 'staff' end,
    'reservation_fee_cents', coalesce(v_set.free_first_reservation_fee_cents, 0),
    'member_fee_waived', v_member.reservation_fee_waived_at is not null,
    'options', v_opts,
    'preselect', v_preselect);
end $function$;

-- re-issue: sweep_membership_periods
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

  -- Decision 124: member plan changes first (freezes start and end, a cancel or
  -- switch ends at its period end), so a plan that stops is never marked past due.
  perform plan_change_sweep_run();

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
       -- Decision 131: an auto-renewed plan is charged on day 0, 2 and 5 and
       -- only goes past_due at the third failure (sweep_auto_renew).
       and not auto_renew_managed_run(ms.id)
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

-- re-issue: xendit_activate_success_internal
CREATE OR REPLACE FUNCTION public.xendit_activate_success_internal(p_purchase_id uuid, p_payment_id text, p_source text DEFAULT 'xendit'::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p xendit_purchases%rowtype; v_ms uuid; v_prior text;
        v_group uuid; v_is_group boolean;
        o product_orders%rowtype; prod products%rowtype;
        v_b bookings%rowtype; v_occ class_occurrences%rowtype; v_free int; v_pay_id uuid;
        gc gift_cards%rowtype; v_code text; v_prov payment_provider; v_src text; v_ref text; v_send timestamptz;
        v_held boolean := false; v_guest uuid; v_attached boolean := false; v_act jsonb;
begin
  select * into p from xendit_purchases where id = p_purchase_id for update;
  if p.id is null then return 'unknown_purchase'; end if;
  if p.status = 'succeeded' then return 'already_succeeded'; end if;
  v_prior := p.status;

  -- Decision 131: a save-only session buys nothing. Its token was noted
  -- (xendit_note_token_run) before this call.
  if p.kind = 'save' then
    update xendit_purchases
       set status = 'succeeded', xendit_payment_id = nullif(p_payment_id, ''),
           completed_at = now(), failure_reason = null, updated_at = now()
     where id = p_purchase_id;
    return 'saved';
  end if;

  -- A full-credit (Decision 103(f)) completion: the payment row is source credit,
  -- provider manual, no processor reference.
  v_prov := case when p_source = 'credit' then 'manual'::payment_provider else 'xendit'::payment_provider end;
  v_src  := nullif(p_source, 'xendit');
  v_ref  := case when p_source = 'credit' then null else nullif(p_payment_id, '') end;

  if p.booking_id is not null then
    insert into payments (studio_id, member_id, booking_id, kind, amount_cents, currency,
                          status, provider, source, reference, description, paid_at)
    values (p.studio_id, p.member_id, p.booking_id, 'reservation_fee', p.amount_cents, p.currency,
            'succeeded', v_prov, v_src, v_ref, 'Reservation fee', now())
    returning id into v_pay_id;
    select * into v_b from bookings where id = p.booking_id;
    if v_b.status in ('booked', 'pending_payment') then
      perform book_first_free_run(p.booking_id);
    else
      select * into v_occ from class_occurrences where id = v_b.occurrence_id;
      v_free := coalesce(v_occ.capacity, 0) - occurrence_seats_taken(v_occ.id)
                - occurrence_seats_held(v_occ.id);
      if v_occ.id is not null and v_occ.status = 'scheduled'
         and v_occ.starts_at > now() and v_free >= 1 then
        perform restore_reservation_booking(p.booking_id);
      else
        insert into member_credits (studio_id, member_id, amount_cents, currency, reason,
                                    payment_id, booking_id)
        values (p.studio_id, p.member_id, p.amount_cents, p.currency, 'reservation_lost_seat',
                v_pay_id, p.booking_id);
        perform queue_notification(p.studio_id, p.member_id, 'free_reservation_lost_seat',
          jsonb_build_object('fee', fmt_money(p.amount_cents, p.currency),
            'class_name', coalesce(v_occ.name, 'a class'),
            'plans_url', member_portal_url(p.studio_id, '/account/plan')),
          'free_reservation_lost_seat:' || p.booking_id::text);
      end if;
    end if;

  elsif p.gift_card_id is not null then
    -- Decision 110: issue the gift card. Mint the code, record the sale (a real
    -- payment, so it counts in revenue once; linked by gift_card_id). Email the
    -- buyer at once; schedule the recipient for the delivery date (now when none).
    select * into gc from gift_cards where id = p.gift_card_id for update;
    v_code := gift_code(p.studio_id);
    -- Decision 110(a): the composited card image (amount + code over the studio's
    -- card) is served by the member host's next/og route; its path is stored on
    -- the card at issue and carried on gift_card_sent.
    update gift_cards set status = 'active', code = v_code, issued_at = now(),
           card_image_path = '/giftcard/' || gc.id::text || '/' || v_code || '/' || gc.amount_cents::text
     where id = gc.id and status in ('pending', 'active');

    insert into payments (studio_id, member_id, gift_card_id, kind, amount_cents, currency,
                          status, provider, source, reference, description, paid_at)
    values (p.studio_id, p.member_id, gc.id, 'gift_card', p.amount_cents, p.currency,
            'succeeded', v_prov, v_src, v_ref, 'Gift card', now());

    perform queue_notification(p.studio_id, gc.buyer_member_id, 'gift_card_receipt',
      jsonb_build_object('to_email', gc.buyer_email, 'buyer_name', coalesce(gc.buyer_name, 'there'),
        'recipient_name', coalesce(gc.recipient_name, 'your friend'),
        'code', v_code, 'amount', fmt_money(p.amount_cents, p.currency),
        'studio_name', (select name from studios where id = p.studio_id)),
      'gift_card_receipt:' || gc.id::text);

    v_send := case
      when gc.delivery_date is null then now()
      else greatest(now(),
        ((gc.delivery_date::text || ' 08:00')::timestamp
          at time zone (select timezone from studios where id = p.studio_id))) end;
    perform queue_notification(p.studio_id, gc.redeemed_by_member_id, 'gift_card_sent',
      jsonb_build_object('to_email', gc.recipient_email,
        'recipient_name', coalesce(gc.recipient_name, 'there'),
        'buyer_name', coalesce(gc.buyer_name, 'A friend'),
        'code', v_code, 'amount', fmt_money(p.amount_cents, p.currency),
        'message', coalesce(gc.message, ''),
        'message_html', case when coalesce(btrim(gc.message), '') = '' then ''
          else '<p style="font-style:italic;color:#57534e">&ldquo;' || replace(replace(replace(gc.message, '&', '&amp;'), '<', '&lt;'), '>', '&gt;') || '&rdquo;</p>' end,
        'card_image_url', member_portal_url(p.studio_id,
          '/giftcard/' || gc.id::text || '/' || v_code || '/' || gc.amount_cents::text),
        'redeem_url', member_portal_url(p.studio_id, '/account/redeem'),
        'studio_name', (select name from studios where id = p.studio_id)),
      'gift_card_sent:' || gc.id::text, v_send);

  elsif p.private_occurrence_id is not null then
    -- Decision 116: a full-paid private. Record the 'private' payment against the
    -- booker's seat (so Sales buckets it by the occurrence), then confirm the
    -- session at once (commit, flip seats, tell everyone, write the flat pay line).
    insert into payments (studio_id, member_id, booking_id, kind, amount_cents, currency,
                          status, provider, source, reference, description, paid_at,
                          list_price_cents, discount_cents, discount_code_use_id, credit_applied_cents)
    select p.studio_id, p.member_id, (select b.id from bookings b
             where b.occurrence_id = p.private_occurrence_id and b.payment_source = 'private'
             order by b.created_at limit 1),
           'private', p.amount_cents, p.currency, 'succeeded', v_prov, v_src, v_ref,
           'Private session', now(), p.list_price_cents, p.discount_cents, p.discount_code_use_id,
           p.credit_applied_cents
    returning id into v_pay_id;
    select * into v_occ from class_occurrences where id = p.private_occurrence_id;
    if v_occ.status = 'scheduled' and v_occ.starts_at > now() then
      perform private_confirm_run(p.private_occurrence_id);
    else
      -- a late success on a private already released (expired session): the
      -- money is never lost, it lands as account credit (the 103(e) rule).
      insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
      values (p.studio_id, p.member_id, p.amount_cents, p.currency, 'private_refund', v_pay_id);
    end if;

  elsif p.product_order_id is not null then
    select * into o from product_orders where id = p.product_order_id for update;
    select * into prod from products where id = o.product_id for update;

    update product_orders set status = 'paid' where id = o.id and status in ('reserved', 'pending');

    if prod.track_stock then
      update products set stock = stock + o.quantity where id = prod.id;
      insert into stock_movements (studio_id, product_id, delta, reason, order_id)
      values (p.studio_id, prod.id, o.quantity, 'release', o.id);
      update products set stock = stock - o.quantity where id = prod.id;
      insert into stock_movements (studio_id, product_id, delta, reason, order_id)
      values (p.studio_id, prod.id, -o.quantity, 'sale', o.id);
    end if;

    insert into payments (studio_id, member_id, product_order_id, amount_cents, currency,
                          status, provider, source, reference, description, paid_at, credit_applied_cents)
    values (p.studio_id, p.member_id, o.id, p.amount_cents, p.currency, 'succeeded', v_prov,
            v_src, v_ref, prod.name || ' ×' || o.quantity, now(), p.credit_applied_cents);

    perform queue_notification(
      p.studio_id, p.member_id, 'product_order_paid',
      jsonb_build_object('product', prod.name, 'quantity', o.quantity),
      'product_order_paid:' || o.id::text);

  else
    -- Decision 118: a plan bought by somebody without an account. An existing
    -- account with that email (a login, in this studio) gets the plan at once,
    -- unless it is an intro offer, whose eligibility is decided at claim, signed
    -- in. Everyone else's plan is held under the email until they claim it.
    if p.member_id is null and p.buyer_email is not null then
      -- The login's own email must match and be verified (claim requires a
      -- verified email; an unverified sign-up never receives a paid plan).
      -- Decision 118 (b): the buyer's normalised email (Gmail dots and plus-tags
      -- removed) must match exactly ONE verified login at this studio.
      select case when count(*) = 1 then min(m.id::text)::uuid end into v_guest
        from members m
        join auth.users u on u.id = m.user_id
       where m.studio_id = p.studio_id and m.deleted_at is null
         and u.email_confirmed_at is not null
         and normalize_email_key(u.email) = normalize_email_key(p.buyer_email);
      if v_guest is not null and not plan_is_intro_offer(p.plan_id) then
        p.member_id := v_guest;
        update xendit_purchases
           set member_id = v_guest, guest_status = 'claimed', claimed_at = now(), claimed_member_id = v_guest
         where id = p.id;
        -- The buyer's phone fills an empty phone, which runs the free-first
        -- same-person check (members_phone_recheck), as at claim.
        update members set phone = p.buyer_phone
         where id = v_guest and nullif(btrim(coalesce(phone, '')), '') is null;
        v_attached := true;
      else
        insert into payments (studio_id, member_id, amount_cents, currency,
                              status, provider, source, reference, description, paid_at,
                              list_price_cents, promotion_id, discount_cents, discount_code_use_id,
                              credit_applied_cents)
        select p.studio_id, null, p.amount_cents, p.currency, 'succeeded', v_prov,
               v_src, v_ref, mp.name, now(), p.list_price_cents, p.promotion_id, p.discount_cents, p.discount_code_use_id,
               p.credit_applied_cents
          from membership_plans mp where mp.id = p.plan_id
        returning id into v_pay_id;
        update xendit_purchases set guest_status = 'held', guest_payment_id = v_pay_id where id = p.id;
        if v_guest is not null then
          -- Decision 118 (b): an intro offer bought by a verified member is decided
          -- now, through the claim (Decisions 62 and 78). Eligible: attached, one
          -- plan_in_account. Not eligible: refund_pending, the 118 refund path.
          perform claim_guest_purchase_run(p.id, v_guest);
          if exists (select 1 from xendit_purchases where id = p.id and guest_status = 'claimed') then
            perform queue_notification(p.studio_id, v_guest, 'plan_in_account',
              plan_guest_email_payload(p.id), 'plan_in_account:' || p.id::text);
          end if;
        else
          perform queue_notification(p.studio_id, null, 'plan_waiting_claim',
            plan_guest_email_payload(p.id), 'plan_waiting_claim:' || p.id::text);
        end if;
        v_held := true;
      end if;
    end if;

    if not v_held then
      v_act := plan_purchase_activate_run(p.id, p.member_id);
      v_group := nullif(v_act ->> 'group_purchase_id', '')::uuid;
      v_ms := nullif(v_act ->> 'membership_id', '')::uuid;
      if v_group is not null then
        insert into payments (studio_id, member_id, group_purchase_id, amount_cents, currency,
                              status, provider, source, reference, description, paid_at,
                              list_price_cents, promotion_id, discount_cents, discount_code_use_id,
                              credit_applied_cents)
        select p.studio_id, p.member_id, v_group, p.amount_cents, p.currency, 'succeeded', v_prov,
               v_src, v_ref, mp.name, now(), p.list_price_cents, p.promotion_id, p.discount_cents, p.discount_code_use_id,
               p.credit_applied_cents
          from membership_plans mp where mp.id = p.plan_id;
      else
        insert into payments (studio_id, member_id, membership_id, amount_cents, currency,
                              status, provider, source, reference, description, paid_at,
                              list_price_cents, promotion_id, discount_cents, discount_code_use_id,
                              credit_applied_cents)
        select p.studio_id, p.member_id, v_ms, p.amount_cents, p.currency, 'succeeded', v_prov,
               v_src, v_ref, mp.name, now(), p.list_price_cents, p.promotion_id, p.discount_cents, p.discount_code_use_id,
               p.credit_applied_cents
          from membership_plans mp where mp.id = p.plan_id
        returning id into v_pay_id;
        -- Decision 121: one plan_purchased email for a member's own checkout
        -- (online, renewal, 100% code, full credit). The guest /buy flows keep
        -- their own emails (118), so an attached guest purchase sends none.
        if not v_attached and v_ms is not null then
          perform queue_plan_purchased_run(v_pay_id,
            p.renews_membership_id is not null and v_ms = p.renews_membership_id);
        end if;
        -- Decision 131: an automatic renewal, or a checkout that saved its
        -- method, renews automatically from here on.
        if v_ms is not null and (p.kind = 'renewal' or coalesce(p.save_method, false)) then
          update memberships
             set auto_renew = auto_renew or exists (
                   select 1 from member_payment_methods pm
                    where pm.studio_id = p.studio_id and pm.member_id = p.member_id
                      and pm.status = 'active'),
                 last_charge_at = case when p.kind = 'renewal' then now() else last_charge_at end,
                 last_charge_ok = case when p.kind = 'renewal' then true else last_charge_ok end,
                 last_charge_note = case when p.kind = 'renewal' then null else last_charge_note end,
                 updated_at = now()
           where id = v_ms;
          if p.kind = 'renewal' then
            update payments set source = 'auto_renew' where id = v_pay_id;
          end if;
        end if;
      end if;
      if v_attached then
        perform queue_notification(p.studio_id, p.member_id, 'plan_in_account',
          plan_guest_email_payload(p.id), 'plan_in_account:' || p.id::text);
      end if;
    end if;
  end if;

  -- ONE consume: a plan/product (and reservation, when not via reserve_free_first)
  -- purchase consumes any reservation/gift credit applied at begin. A gift sale
  -- never carries credit_applied, so this is a no-op there.
  if p.credit_applied_cents > 0 then
    perform consume_reservation_credit(p.studio_id, p.member_id, p.credit_applied_cents);
  end if;

  if v_prior = 'expired' then
    insert into audit_logs (studio_id, action, entity_table, entity_id, after)
    values (p.studio_id, 'xendit.expiry_overridden', 'xendit_purchases', p.id,
            jsonb_build_object('prior_status', v_prior,
                               'payment_id', nullif(p_payment_id, ''),
                               'note', 'paid after local expiry'));
  end if;

  update xendit_purchases
     set status = 'succeeded', xendit_payment_id = nullif(p_payment_id, ''),
         completed_at = now(), failure_reason = null, updated_at = now()
   where id = p_purchase_id;

  return case when v_prior = 'expired' then 'activated_after_expiry' else 'activated' end;
end $function$;

-- re-issue: xendit_fail_purchase_internal
CREATE OR REPLACE FUNCTION public.xendit_fail_purchase_internal(p_purchase_id uuid, p_status text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p xendit_purchases%rowtype; o product_orders%rowtype; prod products%rowtype; n int;
begin
  select * into p from xendit_purchases where id = p_purchase_id for update;
  if p.id is null or p.status in ('succeeded') then return; end if;

  update xendit_purchases
     set status = p_status, failure_reason = p_reason, completed_at = now(), updated_at = now()
   where id = p_purchase_id and status = 'pending';

  -- Decision 131: a save-only session buys nothing; nobody is emailed.
  if p.kind = 'save' then
    return;
  end if;
  -- Decision 131: a failed automatic charge is counted and told once, by
  -- auto_renew_failed_run (never the checkout's xendit_purchase_failed).
  if p.kind = 'renewal' then
    if p.status = 'pending' then
      perform auto_renew_failed_run(p.id, p_reason);
    end if;
    return;
  end if;

  if p.booking_id is not null then
    -- Decision 103(e): release the held seat at once rather than waiting for the
    -- sweep. No email (the class page tells the member "Your spot wasn't held.").
    if exists (select 1 from bookings b where b.id = p.booking_id and b.status = 'pending_payment') then
      perform set_config('studiior.hold_release', '1', true);
      perform cancel_booking(p.booking_id);
      perform set_config('studiior.hold_release', '', true);
    end if;
    return;
  elsif p.private_occurrence_id is not null then
    -- Decision 116: an unpaid private is released (room and coach freed). No email.
    perform private_release_run(p.private_occurrence_id);
    return;
  elsif p.gift_card_id is not null then
    -- Decision 110: the gift was never issued (payment failed). Void the pending
    -- card so a later card is minted fresh; nobody is emailed.
    update gift_cards set status = 'void', voided_at = now(), void_reason = coalesce(p_reason, 'payment failed')
     where id = p.gift_card_id and status = 'pending';
    return;
  elsif p.product_order_id is not null then
    select * into o from product_orders where id = p.product_order_id for update;
    update product_orders set status = 'cancelled'
     where id = p.product_order_id and status in ('reserved', 'pending');
    get diagnostics n = row_count;
    if n = 1 then
      select * into prod from products where id = o.product_id for update;
      if prod.track_stock then
        update products set stock = stock + o.quantity where id = prod.id;
        insert into stock_movements (studio_id, product_id, delta, reason, order_id)
        values (p.studio_id, prod.id, o.quantity, 'release', o.id);
      end if;
    end if;
    perform queue_notification(
      p.studio_id, p.member_id, 'xendit_purchase_failed',
      jsonb_build_object('plan_name', (select name from products where id = o.product_id)),
      'xendit_failed:' || p_purchase_id::text);
  else
    -- Decision 88 (e): the checkout's held seat goes with its checkout, unless
    -- a newer checkout for the same seat is still open.
    if p.hold_booking_id is not null
       and exists (select 1 from bookings b where b.id = p.hold_booking_id
                     and b.status = 'pending_payment' and b.hold_reason = 'checkout')
       and not exists (select 1 from xendit_purchases x2
                        where x2.hold_booking_id = p.hold_booking_id
                          and x2.id <> p.id and x2.status = 'pending') then
      perform set_config('studiior.hold_release', '1', true);
      perform cancel_booking(p.hold_booking_id);
      perform set_config('studiior.hold_release', '', true);
    end if;
    perform queue_notification(
      p.studio_id, p.member_id, 'xendit_purchase_failed',
      jsonb_build_object('plan_name', (select name from membership_plans where id = p.plan_id)),
      'xendit_failed:' || p_purchase_id::text);
  end if;
end $function$;

-- re-issue: xendit_webhook
CREATE OR REPLACE FUNCTION public.xendit_webhook(p_event jsonb, p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  d jsonb := p_event -> 'data';
  v_event text := p_event ->> 'event';
  v_status text := upper(coalesce(d ->> 'status', ''));
  v_payment_id text := coalesce(nullif(d ->> 'payment_id', ''), nullif(d ->> 'id', ''));
  v_amount numeric := coalesce(
    nullif(d ->> 'amount', ''),
    nullif(d ->> 'request_amount', ''),
    nullif(d -> 'captures' -> 0 ->> 'capture_amount', '')
  )::numeric;
  v_currency text := upper(nullif(d ->> 'currency', ''));
  v_studio uuid;
  v_event_id text; n int; v_success boolean; v_failure boolean;
  v_pid uuid; p xendit_purchases%rowtype; v_prior text;
begin
  -- Token first: a bad token stores NOTHING (PT401).
  if p_token is null then
    raise exception 'bad Xendit callback token' using errcode = 'PT401';
  end if;
  select studio_id into v_studio from studio_payment_providers
   where provider = 'xendit'
     and callback_token_sha256 = encode(digest(p_token, 'sha256'), 'hex')
   limit 1;
  if v_studio is null then
    raise exception 'bad Xendit callback token' using errcode = 'PT401';
  end if;

  v_event_id := coalesce(nullif(v_event, ''), 'event') || ':'
             || coalesce(nullif(v_payment_id, ''), nullif(d ->> 'payment_session_id', ''),
                         nullif(p_event ->> 'id', ''), encode(digest(p_event::text, 'sha256'), 'hex'));

  -- STORE FIRST — the row exists (outer txn) before any processing, so a raise
  -- below cannot erase it. A retry of a FAILED row is reprocessed, not a dup.
  insert into xendit_events (studio_id, event_id, event_type, payload)
  values (v_studio, v_event_id, v_event, p_event)
  on conflict (event_id) do nothing;
  get diagnostics n = row_count;
  if n = 0 then
    select result into v_prior from xendit_events where event_id = v_event_id;
    if v_prior is distinct from 'failed' then
      return jsonb_build_object('result', 'duplicate');
    end if;
    -- a previously-failed row: fall through and reprocess it.
  end if;

  -- Decision 111: a refund event settles a pending payment_refunds row. It links
  -- by data.refund_id (our stored xendit_refund_id), not to an xendit_purchase.
  if v_event in ('refund.succeeded', 'refund.failed') then
    begin
      perform settle_payment_refund(
        coalesce(nullif(d ->> 'refund_id', ''), nullif(d ->> 'reference_id', '')),
        case when v_event = 'refund.succeeded' then 'SUCCEEDED' else 'FAILED' end,
        d ->> 'failure_code');
      update xendit_events set result = 'processed', error = null, processed_at = now() where event_id = v_event_id;
      return jsonb_build_object('result', 'processed', 'outcome', 'refund');
    exception when others then
      update xendit_events set result = 'failed', error = left(coalesce(SQLERRM, ''), 300), processed_at = now()
       where event_id = v_event_id;
      return jsonb_build_object('result', 'failed', 'error_code', SQLSTATE);
    end;
  end if;

  -- PROCESS in a subtransaction. A raise rolls back ONLY the processing (any
  -- partial activation and the purchase_id stamp); the handler then records the
  -- failure on the stored row and returns without re-raising.
  begin
    v_pid := xendit_resolve_purchase(d);
    if v_pid is null then
      update xendit_events set result = 'ignored', error = 'bad_reference', processed_at = now() where event_id = v_event_id;
      return jsonb_build_object('result', 'ignored', 'reason', 'bad_reference');
    end if;
    select * into p from xendit_purchases where id = v_pid;
    if p.studio_id <> v_studio then
      update xendit_events set result = 'ignored', error = 'cross_tenant', processed_at = now() where event_id = v_event_id;
      return jsonb_build_object('result', 'ignored', 'reason', 'cross_tenant');
    end if;
    update xendit_events set purchase_id = p.id where event_id = v_event_id;

    v_success := v_status in ('SUCCEEDED', 'COMPLETED') or v_event in ('payment.succeeded', 'payment.capture');
    v_failure := v_event = 'payment.failure' or v_status in ('FAILED', 'FAILURE', 'VOIDED', 'EXPIRED', 'CANCELED', 'CANCELLED');

    if v_success then
      if v_amount is not null and round(v_amount * 100) <> p.amount_cents then
        update xendit_events set result = 'refused', error = 'amount_mismatch', processed_at = now() where event_id = v_event_id;
        return jsonb_build_object('result', 'refused', 'reason', 'amount_mismatch');
      end if;
      if v_currency is not null and v_currency <> upper(p.currency) then
        update xendit_events set result = 'refused', error = 'currency_mismatch', processed_at = now() where event_id = v_event_id;
        return jsonb_build_object('result', 'refused', 'reason', 'currency_mismatch');
      end if;
      -- Decision 131: a session that saved a method carries its token.
      perform xendit_note_token_run(p.id, d);
      perform xendit_activate_success_internal(p.id, v_payment_id);
      update xendit_events set result = 'processed', error = null, processed_at = now() where event_id = v_event_id;
      return jsonb_build_object('result', 'processed', 'outcome', 'succeeded');

    elsif v_failure then
      perform xendit_fail_purchase_internal(p.id, 'failed', coalesce(d ->> 'failure_code', v_event));
      update xendit_events set result = 'processed', error = null, processed_at = now() where event_id = v_event_id;
      return jsonb_build_object('result', 'processed', 'outcome', 'failed');
    end if;

    update xendit_events set result = 'ignored', error = 'non_terminal', processed_at = now() where event_id = v_event_id;
    return jsonb_build_object('result', 'ignored', 'reason', 'non_terminal');

  exception when others then
    -- The row was inserted in the OUTER txn, so it survives this rollback; record
    -- WHY it failed and return (never re-raise). The route turns this into a 500
    -- so Xendit retries, and the retry reprocesses the stored 'failed' row.
    update xendit_events set result = 'failed', error = left(coalesce(SQLERRM, ''), 300), processed_at = now()
     where event_id = v_event_id;
    return jsonb_build_object('result', 'failed', 'error_code', SQLSTATE);
  end;
end $function$;

-- re-issue: sales_history
CREATE OR REPLACE FUNCTION public.sales_history(p_studio_id uuid, p_from date, p_to date, p_plan_id uuid DEFAULT NULL::uuid, p_status text DEFAULT NULL::text)
 RETURNS TABLE(membership_id uuid, member_id uuid, member_name text, plan_id uuid, plan_name text, plan_type text, amount_cents integer, currency character, payment_source text, bought_on timestamp with time zone, starts_on date, expires_on date, sale_status text, is_renewal boolean, discount_cents integer, discount_pct integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_tz text; v_today date; v_f0 timestamptz; v_t1 timestamptz;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'sales are for owners and managers' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios s where s.id = p_studio_id;
  v_today := (now() at time zone v_tz)::date;
  select day_start into v_f0 from studio_day_bounds(p_studio_id, p_from);
  select day_start into v_t1 from studio_day_bounds(p_studio_id, p_to + 1);

  return query
  with pay as (
    select distinct on (p.membership_id)
           p.membership_id, p.amount_cents, p.currency, p.provider, p.method, p.status as pstatus,
           p.discount_cents, p.promotion_id, p.source as psource,
           coalesce(p.paid_at, p.created_at) as paid_ts
      from payments p
     where p.studio_id = p_studio_id and p.membership_id is not null
     order by p.membership_id, coalesce(p.paid_at, p.created_at) desc
  )
  select ms.id, ms.member_id,
         (m.first_name || ' ' || m.last_name) as member_name,
         ms.plan_id, mp.name, mp.type::text,
         coalesce(pay.amount_cents, ms.price_cents) as amount_cents,
         ms.currency,
         coalesce(
           -- Decision 131: a charge from a saved method.
           case when pay.psource = 'auto_renew' then 'Auto-renew (Xendit)'
                when pay.provider = 'stripe' then 'Card (Stripe)'
                when pay.provider = 'xendit' then 'Card (Xendit)'
                when pay.method = 'gcash' then 'GCash'
                when pay.method = 'bank_transfer' then 'Bank transfer'
                when pay.method = 'card_terminal' then 'Card (terminal)'
                when pay.method = 'cash' then 'Cash'
                when pay.method = 'other' then 'Other'
                when pay.membership_id is not null then 'Recorded'
           end, 'Unpaid') as payment_source,
         coalesce(pay.paid_ts, ms.created_at) as bought_on,
         ms.starts_on, ms.expires_on,
         (case
            when pay.pstatus = 'refunded' then 'refunded'
            when ms.status = 'frozen' then 'frozen'
            when pay.membership_id is null or pay.pstatus = 'pending' then 'unpaid'
            when ms.status in ('cancelled', 'expired') then 'expired'
            when (case when mp.type = 'recurring' then coalesce(ms.renews_on, ms.expires_on) else ms.expires_on end)
                 between v_today and v_today + 2 then 'expiring'
            else 'active'
          end) as sale_status,
         (select count(*) from payments p2
           where p2.membership_id = ms.id
             and p2.status in ('succeeded', 'partially_refunded')) > 1 as is_renewal,
         pay.discount_cents,
         (select pp.pct from plan_promotions pp where pp.id = pay.promotion_id) as discount_pct
    from memberships ms
    join members m on m.id = ms.member_id
    join membership_plans mp on mp.id = ms.plan_id
    left join pay on pay.membership_id = ms.id
   where ms.studio_id = p_studio_id
     and not coalesce(ms.complimentary, false)
     and coalesce(pay.paid_ts, ms.created_at) >= v_f0
     and coalesce(pay.paid_ts, ms.created_at) <  v_t1
     and (p_plan_id is null or ms.plan_id = p_plan_id)
     and (p_status  is null or p_status = (case
            when pay.pstatus = 'refunded' then 'refunded'
            when ms.status = 'frozen' then 'frozen'
            when pay.membership_id is null or pay.pstatus = 'pending' then 'unpaid'
            when ms.status in ('cancelled', 'expired') then 'expired'
            when (case when mp.type = 'recurring' then coalesce(ms.renews_on, ms.expires_on) else ms.expires_on end)
                 between v_today and v_today + 2 then 'expiring'
            else 'active' end))

  union all

  select null::uuid, p.member_id,
         coalesce(m.first_name || ' ' || m.last_name, 'Walk-in') as member_name,
         null::uuid, (pr.name || ' ×' || po.quantity) as plan_name, 'merch' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               when p.method = 'gcash' then 'GCash'
               when p.method = 'bank_transfer' then 'Bank transfer'
               when p.method = 'card_terminal' then 'Card (terminal)'
               when p.method = 'cash' then 'Cash'
               when p.method = 'other' then 'Other'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    join product_orders po on po.id = p.product_order_id
    join products pr on pr.id = po.product_id
    left join members m on m.id = p.member_id
   where p.studio_id = p_studio_id and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  select null::uuid, p.member_id,
         coalesce(m.first_name || ' ' || m.last_name, 'Walk-in') as member_name,
         null::uuid, ('Reservation · ' || coalesce(o.name, 'a class')) as plan_name,
         'reservation_fee' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               when p.method = 'gcash' then 'GCash'
               when p.method = 'card_terminal' then 'Card (terminal)'
               when p.method = 'cash' then 'Cash'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    left join bookings b on b.id = p.booking_id
    left join class_occurrences o on o.id = b.occurrence_id
    left join members m on m.id = p.member_id
   where p.studio_id = p_studio_id and p.kind = 'reservation_fee'
     and coalesce(p.method, '') <> 'reservation_credit'
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  -- Decision 110: a gift card SALE (real cash; counted once, here). plan_type
  -- 'gift'; no membership, never a renewal. The redemption is NOT a sale.
  select null::uuid, p.member_id,
         coalesce(gc.buyer_name, 'Gift purchase') as member_name,
         null::uuid, ('Gift card · ' || coalesce(gc.recipient_name, gc.recipient_email, 'a friend')) as plan_name,
         'gift' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    join gift_cards gc on gc.id = p.gift_card_id
   where p.studio_id = p_studio_id and p.gift_card_id is not null
     and coalesce(p.source, '') <> 'credit'
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  -- Decision 116: a private session sale (the booker's 'private' payment, cash
  -- or card; a source-credit rebook is not a sale). plan_type 'private'.
  select null::uuid, p.member_id,
         coalesce(m.first_name || ' ' || m.last_name, 'Walk-in') as member_name,
         null::uuid, ('Private · ' || coalesce(pst.name, 'session')) as plan_name,
         'private' as plan_type,
         p.amount_cents, p.currency,
         (case when p.provider = 'xendit' then 'Card (Xendit)'
               when p.provider = 'stripe' then 'Card (Stripe)'
               when p.method = 'gcash' then 'GCash'
               when p.method = 'bank_transfer' then 'Bank transfer'
               when p.method = 'card_terminal' then 'Card (terminal)'
               when p.method = 'cash' then 'Cash'
               when p.method = 'other' then 'Other'
               else 'Recorded' end) as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         (o.starts_at at time zone v_tz)::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'active' end) as sale_status,
         false as is_renewal, null::int, null::int
    from payments p
    join bookings b on b.id = p.booking_id
    join class_occurrences o on o.id = b.occurrence_id
    left join private_session_types pst on pst.id = o.private_type_id
    left join members m on m.id = p.member_id
   where p.studio_id = p_studio_id and p.kind = 'private'
     and coalesce(p.source, '') <> 'credit'
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and p_plan_id is null
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'active' end))

  union all

  -- Decision 118: a plan bought without an account and not yet claimed. Shown
  -- the day it was paid, marked waiting for account; once claimed the payment
  -- carries the membership and the first arm shows it instead.
  select null::uuid, null::uuid,
         coalesce(xp.buyer_name, xp.buyer_email) as member_name,
         mp.id, mp.name, mp.type::text,
         p.amount_cents, p.currency,
         'Card (Xendit)'::text as payment_source,
         coalesce(p.paid_at, p.created_at) as bought_on,
         null::date, null::date,
         (case when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
               then 'refunded' else 'waiting_account' end) as sale_status,
         false as is_renewal, p.discount_cents,
         (select pp.pct from plan_promotions pp where pp.id = p.promotion_id) as discount_pct
    from xendit_purchases xp
    join payments p on p.id = xp.guest_payment_id
    join membership_plans mp on mp.id = xp.plan_id
   where xp.studio_id = p_studio_id and xp.claimed_at is null
     and p.membership_id is null and p.group_purchase_id is null
     and p.status in ('succeeded','partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and (p_plan_id is null or mp.id = p_plan_id)
     and (p_status is null or p_status = (case
            when p.status in ('refunded','partially_refunded') or coalesce(p.refunded_cents,0) > 0
            then 'refunded' else 'waiting_account' end))

  order by bought_on desc;
end $function$;

-- re-issue: push_templates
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
    'auto_renew_reminder', 'auto_renew_failed', 'auto_renew_ended', 'auto_renew_invite']
$function$;

-- =============================================================================
-- 9. Reform's own wording (members sign off as RPC Studio)
-- =============================================================================
insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, v.key, v.subject, v.body, v.html, v.body
  from studios s
 cross join (values
  ('auto_renew_reminder', 'Your {plan_name} renews {date}',
'Hi {first_name},

Renews {date} for {amount}.

Your {plan_name} renews automatically from your saved payment method, so there is nothing to do. If you want to change or stop it, you can do that from your plan.

{plan_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Renews {date} for {amount}.</p><p>Your {plan_name} renews automatically from your saved payment method, so there is nothing to do. If you want to change or stop it, you can do that from your plan.</p><p><a href="{plan_url}">My plan</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('auto_renew_failed', 'We couldn''t renew your {plan_name}',
'Hi {first_name},

We could not charge your {method} for {plan_name}. Update your payment method or pay now and your classes carry on.

Update payment method: {method_url}

Pay now: {pay_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>We could not charge your {method} for {plan_name}. Update your payment method or pay now and your classes carry on.</p><p><a href="{method_url}">Update payment method</a></p><p><a href="{pay_url}">Pay now</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('auto_renew_ended', 'Your {plan_name} has ended',
'Hi {first_name},

Your {plan_name} has ended because the renewal was not paid. Nothing more will be charged, and any classes you already booked still stand.

Whenever you are ready to come back, you can pick a plan here:

{plans_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Your {plan_name} has ended because the renewal was not paid. Nothing more will be charged, and any classes you already booked still stand.</p><p>Whenever you are ready to come back, you can pick a plan here:</p><p><a href="{plans_url}">Plans</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('auto_renew_invite', 'Switch on auto-renew so you never miss a class',
'Hi {first_name},

Switch on auto-renew so you never miss a class.

Save a card or your Maya account once and your plan renews by itself at the end of each period. We remind you three days before, and you can turn it off any time.

{profile_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Switch on auto-renew so you never miss a class.</p><p>Save a card or your Maya account once and your plan renews by itself at the end of each period. We remind you three days before, and you can turn it off any time.</p><p><a href="{profile_url}">Add a payment method</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>')
 ) as v(key, subject, body, html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- Where a charge is posted. A row, not a constant, so a test stack points it
-- at a dead local port and never reaches production.
insert into notification_config (key, value, note) values
  ('auto_renew_charge_url', 'https://app.studiior.com/api/xendit/charge',
   'Decision 131: the Vercel route that charges a saved method. auto_renew_charge_run posts signed batches here.')
on conflict (key) do nothing;

-- Decision 131 part 2: on for Reform, with an audit row. Members are invited
-- only after the first method is saved there (sweep_auto_renew step 1).
do $$
declare v_studio uuid; n int;
begin
  select id into v_studio from studios where slug = 'reformcollective';
  if v_studio is not null then
    update studio_settings set auto_renew_enabled = true
     where studio_id = v_studio and not coalesce(auto_renew_enabled, false);
    get diagnostics n = row_count;
    if n = 1 then
      insert into audit_logs (studio_id, action, entity_table, entity_id, after)
      values (v_studio, 'settings.auto_renew_enabled', 'studio_settings', v_studio,
              jsonb_build_object('auto_renew_enabled', true, 'by', 'migration 20260833940000 (Decision 131)'));
    end if;
  end if;
end $$;

-- =============================================================================
-- 10. Cron: the hourly sweep (:46, the one minute with room under step16's three-starts limit), and the reconcile in the two-minute group
-- =============================================================================
do $$
declare j record;
begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'studiior-auto-renew';
  perform cron.schedule('studiior-auto-renew', '46 * * * *', 'select run_cron_group(array[''sweep_auto_renew''])');
  for j in select jobid from cron.job where jobname = 'studiior-every-2-min' loop
    perform cron.alter_job(j.jobid, command :=
      'select run_cron_group(array[''sweep_unpaid_dropins'',''reconcile_dashboard_narratives'',''auto_renew_reconcile_run''])');
  end loop;
end $$;

-- =============================================================================
-- 11. Grants: internal functions closed by OID; member and staff functions
--     authenticated (each guards itself); no anon surface
-- =============================================================================
do $$
declare r record; n int := 0; m int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
            where ns.nspname = 'public'
              and p.proname in ('tg_membership_renewal_reset', 'tg_auto_renew_enabled_stamp', 'tg_xendit_account_changed',
                                'auto_renew_managed_run', 'auto_renew_due_date_run', 'auto_renew_method_saved_run',
                                'xendit_note_token_run', 'auto_renew_charge_run', 'auto_renew_failed_run',
                                'auto_renew_reconcile_run', 'sweep_auto_renew',
                                'my_auto_renew', 'set_auto_renew', 'payment_method_begin', 'payment_method_return_apply',
                                'xendit_purchase_set_save', 'payment_method_remove', 'auto_renew_retry',
                                'auto_renew_invite_close', 'staff_auto_renew', 'staff_auto_renew_retry',
                                'staff_auto_renew_off', 'staff_auto_renew_states', 'retention_payment_failed',
                                'staff_auto_renew_summary') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
    n := n + 1;
    if r.proname in ('my_auto_renew', 'set_auto_renew', 'payment_method_begin', 'payment_method_return_apply',
                     'xendit_purchase_set_save', 'payment_method_remove', 'auto_renew_retry',
                     'auto_renew_invite_close', 'staff_auto_renew', 'staff_auto_renew_retry',
                     'staff_auto_renew_off', 'staff_auto_renew_states', 'retention_payment_failed',
                     'staff_auto_renew_summary') then
      execute format('grant execute on function %s to authenticated', r.sig);
      m := m + 1;
    end if;
  end loop;
  if n <> 25 or m <> 14 then raise exception 'expected 25 functions (14 authenticated), matched % (%)', n, m; end if;
end $$;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if has_function_privilege('authenticated', 'auto_renew_charge_run(uuid, text)', 'execute')
     or has_function_privilege('authenticated', 'auto_renew_method_saved_run(uuid, text, text, text, text)', 'execute')
     or has_function_privilege('authenticated', 'sweep_auto_renew()', 'execute') then
    raise exception 'a Decision 131 internal function is client-reachable';
  end if;
  if has_table_privilege('authenticated', 'member_payment_methods', 'select')
     or has_table_privilege('anon', 'member_payment_methods', 'select') then
    raise exception 'member_payment_methods is client-readable';
  end if;
end $$;
