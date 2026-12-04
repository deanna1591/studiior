-- re-issues: studio_by_slug(text, boolean)
-- =============================================================================
-- Decision 130 (Step 22): "The app is here". Three optional store fields on
-- studios (Settings, Store apps): the App Store link, the Google Play link and
-- the short name the Home banner uses. studio_by_slug carries them (dropped and
-- recreated for the new columns; anon kept, the count stays sixteen). Reform's
-- App Store link and banner name are set here by slug, with one audit row.
-- =============================================================================

alter table studios
  add column if not exists app_store_url text,
  add column if not exists google_play_url text,
  add column if not exists app_banner_name text;
alter table studios
  add constraint studios_app_store_url_host
    check (app_store_url is null or app_store_url ~ '^https://apps\.apple\.com/'),
  add constraint studios_google_play_url_host
    check (google_play_url is null or google_play_url ~ '^https://play\.google\.com/'),
  add constraint studios_app_banner_name_len
    check (app_banner_name is null or char_length(btrim(app_banner_name)) between 1 and 30);
comment on column studios.app_store_url is 'Decision 130: the studio''s App Store listing. Null hides the App Store banner.';
comment on column studios.google_play_url is 'Decision 130: the studio''s Google Play listing. Null hides the Google Play banner.';
comment on column studios.app_banner_name is 'Decision 130: the short name in "The {name} app is here!". Null uses studios.name.';

drop function if exists studio_by_slug(text, boolean);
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
                      'price', plan_price_now_run(mp.id, now()))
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

revoke execute on function studio_by_slug(text, boolean) from public;
grant  execute on function studio_by_slug(text, boolean) to anon, authenticated, service_role;

-- Reform: the App Store link and "RPC" on the banner. Google Play stays empty
-- until the listing is approved. No-op where the slug does not exist.
with r as (
  update studios s
     set app_store_url = 'https://apps.apple.com/us/app/rpc-pilates-studio/id6819538216',
         app_banner_name = 'RPC'
   where s.slug = 'reformcollective'
  returning s.id
)
insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
select r.id, null, 'studio.store_links_set', 'studios', r.id,
       jsonb_build_object('app_store_url', 'https://apps.apple.com/us/app/rpc-pilates-studio/id6819538216',
                          'app_banner_name', 'RPC', 'by', 'migration, Decision 130 (Deanna, 3 Dec 2026)')
  from r;

-- Anon surface unchanged: exactly sixteen, and studio_by_slug is in it.
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb');
  if n <> 16 then raise exception 'anon surface is %, expected exactly sixteen', n; end if;
  if not has_function_privilege('anon', 'studio_by_slug(text, boolean)', 'execute') then
    raise exception 'studio_by_slug lost its anon grant';
  end if;
end $$;
