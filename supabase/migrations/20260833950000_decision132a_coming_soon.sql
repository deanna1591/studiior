-- creates: (none)
-- re-issues: studio_by_slug(text, boolean), auto_renew_failed_run(uuid, text), sweep_auto_renew()
--
-- Step 26, Decision 132 (a) and the Decision 131 placement note (4 Dec 2026).
--   * studio_by_slug: each plan in the buy list also carries sale_starts_at,
--     sale_ends_at and start_price (plan_price_now_run at the sale start, while
--     the start is ahead), for the /buy Coming soon card, its timer and the
--     /buy/{plan}/reminder.ics route. Same signature, create or replace, so
--     its grants (anon, authenticated, service_role) are kept.
--   * auto_renew_failed_run and sweep_auto_renew: the Update payment method and
--     invite links point to How you pay (/account/pay#payment-method), where the
--     Payment method section now lives.
-- Each re-issued byte-faithfully from pg_get_functiondef of the newest
-- definition (migrations 381 and 382), with only those lines changed.
-- No new function and no new anon surface.

CREATE OR REPLACE FUNCTION public.studio_by_slug(p_slug text, p_with_plans boolean DEFAULT false)
 RETURNS TABLE(id uuid, name text, slug text, timezone text, currency text, logo_url text, theme_preset theme_preset, accent_color text, login_image_url text, login_image_focus_x smallint, login_image_focus_y smallint, free_first_class_enabled boolean, login_tagline text, install_welcome text, time_format text, android_package text, android_sha256_fingerprints text, ios_team_id text, ios_bundle_id text, gift_enabled boolean, gift_presets integer[], gift_min_cents integer, gift_card_image_url text, buy jsonb, app_store_url text, google_play_url text, app_banner_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select s.id, s.name, s.slug, s.timezone, s.currency,
         s.logo_url, s.theme_preset, s.accent_color, s.login_image_url,
         s.login_image_focus_x, s.login_image_focus_y,
         coalesce(ss.free_first_class_enabled, false),
         s.login_tagline, s.install_welcome,
         coalesce(ss.time_format, '24h'),
         s.android_package, s.android_sha256_fingerprints, s.ios_team_id, s.ios_bundle_id,
         coalesce(ss.gift_enabled, false),
         coalesce(ss.gift_presets, array[100000, 250000, 500000]),
         coalesce(ss.gift_min_cents, 50000),
         ss.gift_card_image_path,
         -- Decision 118: the plans anybody may buy, with today's price
         -- (plan_price_now_run, so a running promotion shows). Only when asked.
         case when p_with_plans then jsonb_build_object(
           -- Decision 119: the studio contact for a guest's "Message the studio".
           'contact_email', s.contact_email,
           'online', exists (select 1 from studio_payment_providers spp
                              where spp.studio_id = s.id and spp.provider = 'xendit'),
           'plans', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', mp.id, 'name', mp.name, 'description', mp.description, 'type', mp.type,
                      'credits', mp.credits, 'validity_days', mp.validity_days,
                      'credits_per_period', mp.credits_per_period, 'billing_interval', mp.billing_interval,
                      'featured', mp.featured, 'badge', mp.badge, 'group_size', mp.group_size,
                      'private_pack', coalesce(mp.private_pack, false),
                      'full', coalesce(ss.seat_caps_enabled, false) and mp.max_active_members is not null
                              and plan_seats_taken(mp.id) >= mp.max_active_members,
                      'sold_out', plan_sold_out_run(mp.id),
                      'price', plan_price_now_run(mp.id, now()),
                      -- Decision 132: null while on sale, else the sentence; /buy
                      -- lists only plans with none, /buy/{plan} shows it.
                      'sale_line', plan_sale_refusal_run(mp.id),
                      -- Decision 132 (a): the window itself, for the Coming soon card,
                      -- its timer and the .ics; and the price the plan will have
                      -- at its start, only while that start is ahead.
                      'sale_starts_at', mp.sale_starts_at, 'sale_ends_at', mp.sale_ends_at,
                      'start_price', case when mp.sale_starts_at > now()
                                          then plan_price_now_run(mp.id, mp.sale_starts_at) end)
                    order by mp.featured desc, mp.sort_order, mp.name)
               from membership_plans mp
              where mp.studio_id = s.id and mp.status = 'active' and mp.visibility = 'public'
                and mp.type in ('class_pack', 'drop_in', 'trial', 'recurring', 'group')), '[]'::jsonb))
         end,
         -- Decision 130: the store links and the banner's short name (public: store pages).
         s.app_store_url, s.google_play_url, s.app_banner_name
    from studios s
    left join studio_settings ss on ss.studio_id = s.id
   where s.slug = p_slug and s.status = 'active'
$function$;

CREATE OR REPLACE FUNCTION public.auto_renew_failed_run(p_purchase_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
                       'method_url', member_portal_url(ms.studio_id, '/account/pay#payment-method'),
                       'pay_url', member_portal_url(ms.studio_id, '/account/plan')),
    'auto_renew_failed:' || p.id::text);

  if v_n >= 3 and ms.status = 'active' then
    update memberships set status = 'past_due', renewal_blocked_at = now(), updated_at = now()
     where id = ms.id;
    insert into membership_events (studio_id, membership_id, type, from_status, to_status, metadata)
    values (ms.studio_id, ms.id, 'renewal_failed', 'active', 'past_due',
            jsonb_build_object('title', 'Automatic renewal failed three times', 'reason', p_reason));
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.sweep_auto_renew()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
      jsonb_build_object('profile_url', member_portal_url(r.studio_id, '/account/pay#payment-method')),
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
end $function$;


do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if not has_function_privilege('anon', 'studio_by_slug(text, boolean)', 'execute') then
    raise exception 'studio_by_slug lost its anon grant';
  end if;
  if has_function_privilege('authenticated', 'auto_renew_failed_run(uuid, text)', 'execute')
     or has_function_privilege('authenticated', 'sweep_auto_renew()', 'execute') then
    raise exception 'a Decision 131 internal function is client-reachable';
  end if;
end $$;
