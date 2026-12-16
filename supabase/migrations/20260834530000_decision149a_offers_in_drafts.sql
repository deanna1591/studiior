-- =============================================================================
-- 441: Decision 149 (a). "Do it now" drafts use the studio's active offers.
-- creates: owner_offer_run(uuid,text,timestamptz), owner_action_offer(uuid), discount_code_image_set(uuid,text)
-- =============================================================================
-- Nothing is re-issued: how a code is checked, priced and counted at checkout is
-- untouched. Nothing here sends anything.

-- (3) A saved ticket image, https only. The app percent-encodes spaces and
--     brackets before saving, so the link always fits the email markup.
alter table discount_code_batches add column image_url text
  constraint discount_code_batches_image_https check (image_url ~ '^https://[^/[:space:]"''<>`\\()]+\.[^/[:space:]"''<>`\\()]+/[^[:space:]"''<>`\\()]+$' and length(image_url) <= 1000);

-- (1) Why a draft is the app's own text, so the screen can say so.
alter table campaigns add column draft_fallback text constraint campaigns_draft_fallback_check check (draft_fallback in ('ai_cap', 'ai_off', 'ai_rule'));

-- (2) The best offer for these readers, or null. Never a unique code or a
--     member's own offer: those cannot go to many people.
create function owner_offer_run(p_studio_id uuid, p_audience text, p_now timestamptz default now())
returns jsonb language sql stable security definer set search_path to 'public'
as $$
  with s as (select id, (p_now at time zone timezone)::date as today from studios where id = p_studio_id),
  -- What these readers can buy: on sale to everyone, for classes, and the trial
  -- only for people who have not had a plan.
  pl as (
    select p.id, p.name, p.type::text as type, p.sort_order
      from membership_plans p
     where p.studio_id = p_studio_id and p.status = 'active' and p.visibility = 'public' and p.price_cents > 0
       and not coalesce(p.private_pack, false) and p.restrictions ->> 'creator_campaign_id' is null
       and (p.type in ('class_pack', 'recurring', 'drop_in')
            or (p.type = 'trial' and coalesce(p_audience, 'everyone') not in ('lapsed', 'expired', 'expiring')))
  ),
  offers as (
    select b.id, 'code' as kind, c.code, b.pct, b.ends_on, b.image_url, b.plan_ids
      from discount_code_batches b join discount_codes c on c.batch_id = b.id cross join s
     where b.studio_id = p_studio_id and b.kind = 'shared' and b.pct is not null and c.member_id is null
       and b.cancelled_at is null and c.cancelled_at is null and s.today between b.starts_on and b.ends_on
       and (c.valid_until is null or c.valid_until > p_now)
       and (select count(*) from discount_code_uses u left join xendit_purchases xp on xp.id = u.purchase_id
             where u.batch_id = b.id and (u.status = 'redeemed'
                or (u.status = 'held' and xp.status = 'pending' and xp.created_at > p_now - interval '2 hours'))) < b.max_uses
    union all
    select pp.id, 'promotion', null, pp.pct, (bo.end_at at time zone st.timezone - interval '1 second')::date, null, pp.plan_ids
      from plan_promotions pp join studios st on st.id = pp.studio_id cross join lateral promotion_bounds(pp.id) bo
     where pp.studio_id = p_studio_id and pp.archived_at is null and p_now >= bo.start_at and p_now < bo.end_at
  ),
  fits as (
    select o.*, (select count(*) from pl where pl.id = any (o.plan_ids)) as n from offers o
  )
  select jsonb_build_object('id', f.id, 'kind', f.kind, 'code', f.code, 'pct', f.pct, 'ends_on', f.ends_on, 'image_url', f.image_url,
           'year', extract(year from (select today from s))::int,
           'plans', (select jsonb_agg(jsonb_build_object('name', pl.name, 'type', pl.type, 'covered', pl.id = any (f.plan_ids)) order by pl.sort_order, pl.name, pl.id) from pl))
    from fits f where f.n > 0
   order by f.pct * f.n desc, f.ends_on desc, f.id limit 1
$$;

create function owner_action_offer(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare a owner_actions%rowtype;
begin
  select * into a from owner_actions where id = p_id;
  if a.id is null or not coalesce(is_manager_up(a.studio_id), false) then return null; end if;
  return owner_offer_run(a.studio_id, a.do_it ->> 'audience');
end $$;

create function discount_code_image_set(p_batch_id uuid, p_url text)
returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare b discount_code_batches%rowtype; v_url text := nullif(btrim(coalesce(p_url, '')), '');
begin
  select * into b from discount_code_batches where id = p_batch_id for update;
  if b.id is null or not coalesce(is_manager_up(b.studio_id), false) then
    raise exception 'only owners and managers change discount codes' using errcode = 'PT403';
  end if;
  if b.kind <> 'shared' then return jsonb_build_object('ok', false, 'message', 'Only a shared code can have an image link.'); end if;
  begin
    update discount_code_batches set image_url = v_url where id = b.id;
  exception when check_violation then
    return jsonb_build_object('ok', false, 'message', 'An image link must start with https:// and lead to a picture.');
  end;
  if b.image_url is distinct from v_url then
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
    values (b.studio_id, auth.uid(), 'discount_code.image_set', 'discount_code_batches', b.id,
            jsonb_build_object('image_url', b.image_url), jsonb_build_object('image_url', v_url));
  end if;
  return jsonb_build_object('ok', true, 'image_url', v_url);
end $$;

do $$
declare f text;
begin
  foreach f in array array['owner_offer_run(uuid,text,timestamptz)', 'owner_action_offer(uuid)', 'discount_code_image_set(uuid,text)'] loop
    execute format('revoke execute on function %s from public, anon, authenticated', f::regprocedure);
    execute format('grant execute on function %s to service_role', f::regprocedure);
  end loop;
  grant execute on function owner_action_offer(uuid), discount_code_image_set(uuid, text) to authenticated;
  if has_function_privilege('authenticated', 'owner_offer_run(uuid,text,timestamptz)', 'execute')
     or has_function_privilege('anon', 'owner_action_offer(uuid)', 'execute')
     or has_function_privilege('anon', 'discount_code_image_set(uuid,text)', 'execute') then
    raise exception 'a 149 (a) function is open to the wrong role';
  end if;
  if (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
        and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')) <> 16 then
    raise exception 'the anon surface is not sixteen';
  end if;
end $$;
