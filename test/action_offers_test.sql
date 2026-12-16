-- =============================================================================
-- Decision 149 (a): the offer a "Do it now" draft carries, and the image link
-- on a shared code. UUID space 1520. After `supabase db reset`. Sends nothing.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'FAIL  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'FAIL  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$ begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'FAIL  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;

create or replace function t52(k text, n int default 0) returns uuid language sql immutable as $$
  select ('15200000-0000-0000-' || lpad(to_hex(ascii(k)), 4, '0') || '-' || lpad(n::text, 12, '0'))::uuid $$;
create or replace function t52_d(n int default 0) returns date language sql stable as $$ select (now() at time zone 'Asia/Manila')::date + n $$;
create or replace function t52_as(who int, sql text) returns jsonb language plpgsql as $$
declare v jsonb; begin
  perform set_config('request.jwt.claims', json_build_object('sub', t52('u', who), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into v; exception when others then v := jsonb_build_object('err', sqlstate); end;
  reset role; perform set_config('request.jwt.claims', '', true);
  return v; end $$;
create or replace function t52_best(aud text default 'everyone') returns text language sql stable as $$
  select coalesce(o ->> 'code', o ->> 'kind') from owner_offer_run(t52('s', 1), aud) o $$;
-- A shared code covering the named plans.
create or replace function t52_code(n int, code text, pct int, plans int[], a int default -1, b int default 10, k text default 'shared', uses int default 5) returns void language plpgsql as $$ begin
  insert into discount_code_batches (id, studio_id, kind, name, pct, starts_on, ends_on, plan_ids, max_uses, private_sessions)
  values (t52('b', n), t52('s', 1), k, code, pct, t52_d(a), t52_d(b), array(select t52('p', x) from unnest(plans) x), case when k = 'shared' then uses end, false);
  insert into discount_codes (id, studio_id, batch_id, code) values (t52('c', n), t52('s', 1), t52('b', n), code);
end $$;

insert into auth.users (id) select t52('u', n) from generate_series(1, 6) n;
insert into profiles (id, email, full_name) select t52('u', n), 'u' || n || '@1520.example', 'Person ' || n from generate_series(1, 6) n;
insert into studios (id, name, slug, timezone, currency, country, status)
select t52('s', s), 'Offer Studio ' || s, '1520-offer-' || s, 'Asia/Manila', 'PHP', 'PH', 'active' from generate_series(1, 2) s;
insert into studio_settings (studio_id) select t52('s', s) from generate_series(1, 2) s;
insert into studio_staff (studio_id, user_id, email, role, status) values
  (t52('s', 1), t52('u', 1), 'u1@1520.example', 'owner', 'active'), (t52('s', 1), t52('u', 2), 'u2@1520.example', 'manager', 'active'),
  (t52('s', 1), t52('u', 3), 'u3@1520.example', 'front_desk', 'active'), (t52('s', 1), t52('u', 4), 'u4@1520.example', 'instructor', 'active'),
  (t52('s', 2), t52('u', 6), 'u6@1520.example', 'owner', 'active');
insert into private_session_types (id, studio_id, name, people, duration_min, price_cents, coach_pay_cents) values (t52('y'), t52('s', 1), 'Solo', 1, 50, 220000, 100000);
-- 1 pack, 2 monthly, 3 intro, 4 hidden monthly, 5 private pack, 6 creator plan.
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, billing_interval, status, visibility, private_pack, private_session_type_id, restrictions, sort_order)
values (t52('p', 1), t52('s', 1), 'Five Pack', 'class_pack', 475000, 'PHP', 5, 60, null, 'active', 'public', false, null, '{}', 1),
       (t52('p', 2), t52('s', 1), 'Monthly', 'recurring', 600000, 'PHP', null, null, 'month', 'active', 'public', false, null, '{}', 2),
       (t52('p', 3), t52('s', 1), 'Intro Offer', 'trial', 179900, 'PHP', 3, 30, null, 'active', 'public', false, null, '{}', 3),
       (t52('p', 4), t52('s', 1), 'Hidden Monthly', 'recurring', 900000, 'PHP', null, null, 'month', 'active', 'hidden', false, null, '{}', 4),
       (t52('p', 5), t52('s', 1), 'Private Five', 'class_pack', 900000, 'PHP', 5, 60, null, 'active', 'public', true, t52('y'), '{"class_type_ids": ["private-only"]}', 5),
       (t52('p', 6), t52('s', 1), 'Creator prize', 'class_pack', 100, 'PHP', 1, 60, null, 'active', 'public', false, null, jsonb_build_object('creator_campaign_id', t52('x')), 6);
insert into owner_actions (id, studio_id, key, kind, title, why, effort, do_it, words, week, due_on)
values (t52('a', 1), t52('s', 1), 'convert', 'conversion', 'Invite them back', 'They came', '30m', '{"kind":"email","audience":"free_only"}', 'written', t52_d(), t52_d(4)),
       (t52('a', 2), t52('s', 1), 'winback', 'retention', 'Ask them back', 'They left', '30m', '{"kind":"email","audience":"lapsed"}', 'written', t52_d(), t52_d(4));

\echo '== 1. which offers never go in'
select expect_text('nothing active, no offer', t52_best(), null);
select t52_code(1, 'OLD50', 50, '{1,2,3}', -20, -1);
select t52_code(2, 'SOON50', 50, '{1,2,3}', 1, 20);
select t52_code(3, 'UNIQ-1', 50, '{1,2,3}', -1, 10, 'batch');
select t52_code(4, 'MINE50', 50, '{1,2,3}', -1, 10, 'offer');
select t52_code(5, 'GONE50', 50, '{1,2,3}');
update discount_code_batches set cancelled_at = now() where id = t52('b', 5);
select t52_code(6, 'STOP50', 50, '{1,2,3}');
update discount_codes set cancelled_at = now() where id = t52('c', 6);
select t52_code(7, 'PRIV50', 50, '{4,5,6}');
select expect_text('ended, not started, single use, personal, cancelled and hidden-plan codes stay out', t52_best(), null);
select t52_code(8, 'FULL50', 50, '{1,2,3}', -1, 10, 'shared', 2);
insert into xendit_purchases (id, studio_id, plan_id, amount_cents, currency, status, created_at, buyer_email, buyer_name)
values (t52('x', 1), t52('s', 1), t52('p', 1), 1000, 'PHP', 'pending', now(), 'a@1520.example', 'A');
insert into discount_code_uses (id, studio_id, code_id, batch_id, status, purchase_id)
values (t52('w', 1), t52('s', 1), t52('c', 8), t52('b', 8), 'redeemed', null), (t52('w', 2), t52('s', 1), t52('c', 8), t52('b', 8), 'held', t52('x', 1));
select expect_text('a code with no uses left stays out', t52_best(), null);
update xendit_purchases set created_at = now() - interval '3 hours' where id = t52('x', 1);
select expect_text('an abandoned checkout gives its use back', t52_best(), 'FULL50');
update discount_code_batches set cancelled_at = now() where id = t52('b', 8);

\echo '== 2. the one that fits these readers best'
select t52_code(10, 'INTRO30', 30, '{3}', -1, 12);
select t52_code(11, 'BACK15', 15, '{1,2,3,4}', 0, 0);
select expect_text('percent times plans covered', t52_best('free_only'), 'BACK15');
select expect_text('valid through its last day', (owner_offer_run(t52('s', 1), 'free_only')) ->> 'ends_on', t52_d()::text);
update discount_code_batches set cancelled_at = now() where id = t52('b', 11);
select expect_text('a first-timer may have the intro code', t52_best('free_only'), 'INTRO30');
select expect_text('someone who had a plan may not', t52_best('lapsed'), null);
update discount_code_batches set cancelled_at = null, ends_on = t52_d(16) where id = t52('b', 11);
select expect_text('nor is it counted for them', t52_best('lapsed'), 'BACK15');
select expect_num('the plans on sale are listed', jsonb_array_length(owner_offer_run(t52('s', 1), 'free_only') -> 'plans'), 3);
select expect_num('with the ones it covers marked', (select count(*) from jsonb_array_elements(owner_offer_run(t52('s', 1), 'free_only') -> 'plans') p where (p ->> 'covered')::boolean), 3);
insert into plan_promotions (id, studio_id, name, pct, starts_on, ends_on, plan_ids) values (t52('q', 1), t52('s', 1), 'Sale', 40, t52_d(-2), t52_d(2), array[t52('p', 1), t52('p', 2)]);
select expect_text('a running promotion can win', t52_best('lapsed'), 'promotion');
select expect_text('with its last day', (owner_offer_run(t52('s', 1), 'lapsed')) ->> 'ends_on', t52_d(2)::text);
select expect_true('and no code', owner_offer_run(t52('s', 1), 'lapsed') -> 'code' = 'null'::jsonb);
update plan_promotions set ended_at = now() - interval '1 minute' where id = t52('q', 1);
select expect_text('a promotion ended early is out', t52_best('lapsed'), 'BACK15');
select expect_true('another studio''s offers never show', owner_offer_run(t52('s', 2), 'everyone') is null);

\echo '== 3. the image link'
select expect_text('the manager saves one', t52_as(2, format('select discount_code_image_set(%L, %L)', t52('b', 11), ' https://cdn.1520.example/a/ticket%20%281%29.png ')) ->> 'image_url', 'https://cdn.1520.example/a/ticket%20%281%29.png');
select expect_text('the draft is given it', (owner_offer_run(t52('s', 1), 'lapsed')) ->> 'image_url', 'https://cdn.1520.example/a/ticket%20%281%29.png');
select expect_num('only https, and only a link', (select count(*) from unnest(array['http://cdn.1520.example/a.png', 'javascript:alert(1)', 'data:image/png;base64,AA', 'https://localhost/a.png', 'https://a.example/x.png" onerror="x', 'https://a.example/a b.png', 'https://a.example/a)(b.png', 'cdn.1520.example/a.png']) u
  where t52_as(1, format('select discount_code_image_set(%L, %L)', t52('b', 11), u)) ->> 'ok' = 'false'), 8);
select expect_text('a refused link changes nothing', (select image_url from discount_code_batches where id = t52('b', 11)), 'https://cdn.1520.example/a/ticket%20%281%29.png');
select expect_text('a unique code batch has none', t52_as(1, format('select discount_code_image_set(%L, %L)', t52('b', 3), 'https://a.example/a.png')) ->> 'ok', 'false');
select expect_num('one audit row for the change', (select count(*) from audit_logs where studio_id = t52('s', 1) and action = 'discount_code.image_set'), 1);
select expect_text('cleared with an empty field', t52_as(1, format('select discount_code_image_set(%L, %L)', t52('b', 11), '')) ->> 'ok', 'true');
select expect_true('and gone', (select image_url is null from discount_code_batches where id = t52('b', 11)));

\echo '== 4. who may'
select expect_text('owner reads the offer', t52_as(1, format('select owner_action_offer(%L)', t52('a', 1))) ->> 'code', 'BACK15');
select expect_text('manager too, by the action''s audience', t52_as(2, format('select owner_action_offer(%L)', t52('a', 2))) ->> 'code', 'BACK15');
select expect_num('front desk, coach, a stranger and another owner get nothing', (select count(*) from unnest(array[3, 4, 5, 6]) w where coalesce(t52_as(w, format('select owner_action_offer(%L)', t52('a', 1))), 'null') = 'null'::jsonb), 4);
select expect_num('nor may they set an image', (select count(*) from unnest(array[3, 4, 5, 6]) w where t52_as(w, format('select discount_code_image_set(%L, %L)', t52('b', 11), 'https://a.example/a.png')) ->> 'err' = 'PT403'), 4);
select expect_text('the inner function is closed to everyone signed in', t52_as(1, format('select owner_offer_run(%L, %L)', t52('s', 1), 'lapsed')) ->> 'err', '42501');
select expect_num('nothing new for a visitor', (select count(*) from pg_proc where proname in ('owner_offer_run', 'owner_action_offer', 'discount_code_image_set') and has_function_privilege('anon', oid, 'execute')), 0);

\echo '== 5. a code at checkout is as it was, and nothing was sent'
select expect_text('same price with or without an image', (discount_code_check_run(t52('s', 1), 'BACK15', t52('p', 1), false, null, 'z@1520.example', 475000)) ->> 'price_cents', promo_sale_cents(475000, 15)::text);
select expect_num('reading an offer uses no code', (select count(*) from discount_code_uses where studio_id = t52('s', 1)), 2);
select expect_num('no message', (select count(*) from notifications where studio_id = t52('s', 1)), 0);
select expect_num('no campaign', (select count(*) from campaigns where studio_id = t52('s', 1)), 0);
do $$ begin
  insert into campaigns (studio_id, subject, body, draft_fallback) values (t52('s', 1), 'x', 'y', 'other');
  raise exception 'FAIL  an unknown reason was kept';
exception when check_violation then raise notice 'PASS  only a known reason is kept for the built-in text'; end $$;
\echo 'action_offers_test: done'
