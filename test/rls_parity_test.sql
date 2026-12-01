-- Decision 126 item 5: row security as one lookup. THE HARD GATE.
--
-- Migration 20260833870000 rewrote 146 row-security rules on 97 tables so a
-- member's own-row check and the staff role checks are worked out once per
-- query instead of once per row. This suite proves each rule lets through
-- exactly the same rows as before:
--   1. seed rows in the tables whose rules ask "is this the caller's member",
--      across two studios and two members (on top of the Reform seed);
--   2. read every affected table as a member, a second member, a member of
--      another studio, an instructor, front desk, a manager, an owner and a
--      stranger (signed in, nothing anywhere), and fingerprint the rows;
--   3. run a set of writes as each persona (each rolled back) and record what
--      each one was allowed to do;
--   4. put the OLD rules back (generated from pg_policies before the
--      migration), repeat 2 and 3, and fail on any difference.
-- UUID space 126a.

-- ---------------------------------------------------------------- fixtures
insert into auth.users (id, email) values
  ('126a0000-0000-0000-0000-0000000000a1', 'stranger126@example.com'),
  ('126a0000-0000-0000-0000-0000000000a2', 'memberb126@example.com');
insert into profiles (id, email, full_name) values
  ('126a0000-0000-0000-0000-0000000000a1', 'stranger126@example.com', 'Stranger'),
  ('126a0000-0000-0000-0000-0000000000a2', 'memberb126@example.com', 'Bea Other')
  on conflict (id) do nothing;
insert into studios (id, name, slug, timezone, currency) values
  ('126a0000-0000-0000-0000-00000000b000', 'Parity B', 'parity-b-126', 'Europe/Prague', 'CZK');
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('126a0000-0000-0000-0000-00000000b101', '126a0000-0000-0000-0000-00000000b000',
   '126a0000-0000-0000-0000-0000000000a2', 'Bea', 'Other', 'memberb126@example.com', 'active');

do $$
declare
  sa uuid := '11111111-0000-0000-0000-000000000001';
  sb uuid := '126a0000-0000-0000-0000-00000000b000';
  ma uuid := '11111111-0000-0000-0000-000000000101';   -- Alena
  mo uuid := '11111111-0000-0000-0000-000000000109';   -- Ivana
  mb uuid := '126a0000-0000-0000-0000-00000000b101';
  bk_a uuid; bk_o uuid; occ_a uuid; occ_o uuid; ms_a uuid; ms_o uuid;
  plan uuid := '11111111-0000-0000-0000-000000000071';
  gp uuid := '126a0000-0000-0000-0000-0000000c0001';
  wv uuid := '126a0000-0000-0000-0000-0000000c0002';
  ann uuid := '126a0000-0000-0000-0000-0000000c0003';
  ach uuid := '126a0000-0000-0000-0000-0000000c0004';
  th_a uuid := '126a0000-0000-0000-0000-0000000c0005';
  th_o uuid := '126a0000-0000-0000-0000-0000000c0006';
  th_b uuid := '126a0000-0000-0000-0000-0000000c0007';
begin
  select id, occurrence_id into bk_a, occ_a from bookings where member_id = ma order by booked_at desc limit 1;
  select id, occurrence_id into bk_o, occ_o from bookings where member_id = mo order by booked_at desc limit 1;
  select id into ms_a from memberships where member_id = ma limit 1;
  select id into ms_o from memberships where member_id = mo limit 1;
  if bk_a is null or bk_o is null or ms_a is null or ms_o is null then
    raise exception 'parity fixtures: the seed changed (bookings/memberships missing)';
  end if;

  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, status) values
    (sa, ma, mo, 'ivana.sampleton@example.com', occ_a, 'invited'),
    (sa, null, ma, 'alena.fabricated@example.com', occ_o, 'confirmed');
  insert into group_purchases (id, studio_id, host_member_id, plan_id, group_size, expires_on, occurrence_id)
    values (gp, sa, ma, plan, 2, current_date + 30, occ_a);
  insert into group_bookings (studio_id, group_purchase_id, booking_id, member_id, is_host) values
    (sa, gp, bk_a, ma, true), (sa, gp, bk_o, mo, false);
  insert into waitlist_offers (studio_id, booking_id, occurrence_id, expires_at) values
    (sa, bk_a, occ_a, now() + interval '1 hour'), (sa, bk_o, occ_o, now() + interval '1 hour');
  insert into member_credits (studio_id, member_id, amount_cents, currency, reason) values
    (sa, ma, 1000, 'CZK', 'gift_card'), (sa, mo, 2000, 'CZK', 'gift_card'), (sb, mb, 3000, 'CZK', 'gift_card');
  insert into xendit_purchases (studio_id, member_id, amount_cents, currency, plan_id) values
    (sa, ma, 1000, 'CZK', plan), (sa, mo, 1000, 'CZK', plan);
  insert into member_payment_customers (studio_id, member_id, provider, customer_ref) values
    (sa, ma, 'xendit', 'cust_a'), (sa, mo, 'xendit', 'cust_o');
  insert into member_dismissals (member_id, key) values (ma, 'k_a'), (mo, 'k_o'), (mb, 'k_b');
  insert into message_threads (id, studio_id, member_id) values (th_a, sa, ma), (th_o, sa, mo), (th_b, sb, mb);
  insert into thread_messages (thread_id, studio_id, sender_kind, body) values
    (th_a, sa, 'member', 'hi a'), (th_o, sa, 'member', 'hi o'), (th_b, sb, 'member', 'hi b');
  insert into notification_preferences (member_id, studio_id) values (ma, sa), (mo, sa), (mb, sb)
    on conflict do nothing;
  insert into notifications (studio_id, member_id, recipient_type, template_key, channel, dedupe_key, scheduled_for) values
    (sa, ma, 'member', 'booking_confirmed', 'email', 'p126a', now()),
    (sa, mo, 'member', 'booking_confirmed', 'email', 'p126o', now()),
    (sb, mb, 'member', 'booking_confirmed', 'email', 'p126b', now());
  insert into member_documents (studio_id, member_id, filename, storage_path, kind) values
    (sa, ma, 'a.pdf', 'p/a.pdf', 'waiver'), (sa, mo, 'o.pdf', 'p/o.pdf', 'medical');
  insert into member_infractions (studio_id, member_id, booking_id, kind, occurred_at) values
    (sa, ma, bk_a, 'late_cancel', now()), (sa, mo, bk_o, 'no_show', now());
  insert into peak_allowance_ledger (studio_id, member_id, membership_id, booking_id, delta, reason, period_start, period_end) values
    (sa, ma, ms_a, bk_a, -1, 'booked', current_date, current_date + 6),
    (sa, mo, ms_o, bk_o, -1, 'booked', current_date, current_date + 6);
  insert into waiver_versions (id, studio_id, format, content_hash, body) values (wv, sa, 'text', 'h126', 'Waiver');
  insert into waiver_signatures (studio_id, member_id, version_id, content_hash, signed_name) values
    (sa, ma, wv, 'h126', 'Alena'), (sa, mo, wv, 'h126', 'Ivana');
  insert into achievement_definitions (id, studio_id, code, name, trigger_type) values (ach, sa, 'p126', 'Parity', 'visits');
  insert into member_achievements (studio_id, member_id, definition_id) values (sa, ma, ach), (sa, mo, ach);
  insert into push_subscriptions (studio_id, member_id, endpoint, p256dh, auth) values
    (sa, ma, 'e1', 'k', 'a'), (sa, mo, 'e2', 'k', 'a');
  insert into occurrence_events (studio_id, occurrence_id, kind) values (sa, occ_a, 'moved'), (sa, occ_o, 'moved');
  insert into announcements (id, studio_id, title, body, status) values (ann, sa, 'Hello', 'Body', 'published');
  insert into announcement_dismissals (announcement_id, member_id) values (ann, ma), (ann, mo);
  insert into member_goals (studio_id, member_id, title, target_type) values
    (sa, ma, 'Goal A', 'class_count'), (sa, mo, 'Goal O', 'class_count');
  insert into timeline_events (studio_id, member_id, type, occurred_at, title) values
    (sb, mb, 'note', now(), 'B event');
  insert into studio_closures (studio_id, starts_on, ends_on, reason) values (sa, current_date + 200, current_date + 201, 'Parity');
end $$;

-- ---------------------------------------------------------------- the readers
create table _parity (phase text, tbl text, persona text, n int, h text, primary key (phase, tbl, persona));
create table _probe (phase text, persona text, probe text, outcome text, primary key (phase, persona, probe));

create or replace function _personas() returns table (persona text, uid uuid) language sql as $$
  values
    ('member',      '11111111-0000-0000-0003-000000000001'::uuid),
    ('member2',     '11111111-0000-0000-0003-000000000009'::uuid),
    ('member_b',    '126a0000-0000-0000-0000-0000000000a2'::uuid),
    ('instructor',  (select id from auth.users where email = 'instructor@example.com')),
    ('front_desk',  (select id from auth.users where email = 'frontdesk@example.com')),
    ('manager',     (select id from auth.users where email = 'manager@example.com')),
    ('owner',       (select id from auth.users where email = 'owner@example.com')),
    ('stranger',    '126a0000-0000-0000-0000-0000000000a1'::uuid)
$$;

create or replace function _snapshot(p_phase text) returns void language plpgsql as $$
declare
  t text; p record; v_n int; v_h text;
  tbls text[] := array[
    'achievement_definitions',
    'ai_draft_usage',
    'ai_insights',
    'announcement_dismissals',
    'announcements',
    'availability_submissions',
    'bookings',
    'campaign_audiences',
    'campaign_sends',
    'campaigns',
    'challenge_participants',
    'challenge_progress_events',
    'challenge_templates',
    'challenges',
    'check_ins',
    'checkout_rescues',
    'class_occurrences',
    'class_series',
    'class_types',
    'cover_requests',
    'credit_ledger',
    'dashboard_narratives',
    'discount_code_batches',
    'discount_code_uses',
    'discount_codes',
    'gift_card_transactions',
    'gift_cards',
    'group_bookings',
    'group_purchases',
    'growth_dismissals',
    'guest_passes',
    'imports',
    'insight_config',
    'instructor_achievements',
    'instructor_availability',
    'instructor_class_types',
    'instructor_commitments',
    'instructor_pay_records',
    'instructor_pay_settlements',
    'instructor_rate_versions',
    'instructors',
    'locations',
    'member_achievements',
    'member_contacts',
    'member_credits',
    'member_dismissals',
    'member_documents',
    'member_goals',
    'member_infractions',
    'member_invites',
    'member_notes',
    'member_payment_customers',
    'member_tag_assignments',
    'member_tags',
    'member_tasks',
    'members',
    'membership_events',
    'membership_plans',
    'memberships',
    'message_templates',
    'message_threads',
    'messages',
    'morning_briefs',
    'notification_preferences',
    'notification_render_warnings',
    'notification_templates_overrides',
    'notifications',
    'occurrence_events',
    'pay_periods',
    'payment_refunds',
    'payments',
    'peak_allowance_ledger',
    'peak_windows',
    'plan_promotions',
    'plan_templates',
    'platform_subscriptions',
    'private_session_types',
    'product_orders',
    'products',
    'promo_codes',
    'promo_redemptions',
    'public_schedule_health',
    'push_subscriptions',
    'refunds',
    'rooms',
    'roster_confirmations',
    'shift_applications',
    'stock_movements',
    'studio_brand_kits',
    'studio_closures',
    'studio_settings',
    'thread_messages',
    'timeline_events',
    'waitlist_offers',
    'waiver_signatures',
    'waiver_versions',
    'xendit_purchases'
  ];
begin
  for p in select * from _personas() loop
    foreach t in array tbls loop
      perform set_config('request.jwt.claims', json_build_object('sub', p.uid, 'role', 'authenticated')::text, true);
      perform set_config('role', 'authenticated', true);
      execute format('select count(*)::int, coalesce(md5(string_agg(md5(x::text), '','' order by md5(x::text))), '''') from public.%I x', t)
        into v_n, v_h;
      perform set_config('role', 'postgres', true);
      insert into _parity values (p_phase, t, p.persona, v_n, v_h);
    end loop;
  end loop;
end $$;

-- Writes: each one runs and is rolled back; only whether it was allowed and
-- how many rows it touched is recorded.
create or replace function _probes(p_phase text) returns void language plpgsql as $$
declare
  p record; pr record; v_out text; v_rows int;
begin
  for p in select * from _personas() loop
    for pr in select * from (values
      ('booking_self_insert', $q$insert into bookings (studio_id, occurrence_id, member_id, status, payment_source)
          select studio_id, id, '11111111-0000-0000-0000-000000000101', 'waitlisted', 'drop_in' from class_occurrences
           where studio_id = '11111111-0000-0000-0000-000000000001' and status = 'scheduled' and starts_at > now()
             and id not in (select occurrence_id from bookings where member_id = '11111111-0000-0000-0000-000000000101')
           order by starts_at limit 1$q$),
      ('booking_update_own', $q$update bookings set updated_at = now() where member_id = '11111111-0000-0000-0000-000000000101'$q$),
      ('booking_update_other', $q$update bookings set updated_at = now() where member_id = '11111111-0000-0000-0000-000000000109'$q$),
      ('member_update_other', $q$update members set phone = '+420111' where id = '11111111-0000-0000-0000-000000000109'$q$),
      ('member_update_b', $q$update members set phone = '+420222' where id = '126a0000-0000-0000-0000-00000000b101'$q$),
      ('class_type_insert', $q$insert into class_types (studio_id, name) values ('11111111-0000-0000-0000-000000000001', 'Parity type')$q$),
      ('class_type_update', $q$update class_types set description = description where studio_id = '11111111-0000-0000-0000-000000000001'$q$),
      ('occurrence_update', $q$update class_occurrences set capacity = capacity where studio_id = '11111111-0000-0000-0000-000000000001'$q$),
      ('settings_update', $q$update studio_settings set updated_at = now() where studio_id = '11111111-0000-0000-0000-000000000001'$q$),
      ('dismissal_insert_self', $q$insert into member_dismissals (member_id, key) values ('11111111-0000-0000-0000-000000000101', 'probe')$q$),
      ('dismissal_insert_other', $q$insert into member_dismissals (member_id, key) values ('11111111-0000-0000-0000-000000000109', 'probe')$q$),
      ('prefs_update_other', $q$update notification_preferences set booking_email = booking_email where member_id = '11111111-0000-0000-0000-000000000109'$q$),
      ('goal_delete_own', $q$delete from member_goals where member_id = '11111111-0000-0000-0000-000000000101'$q$),
      ('goal_delete_other', $q$delete from member_goals where member_id = '11111111-0000-0000-0000-000000000109'$q$),
      ('payment_update', $q$update payments set updated_at = now() where studio_id = '11111111-0000-0000-0000-000000000001'$q$),
      ('membership_update', $q$update memberships set updated_at = now() where studio_id = '11111111-0000-0000-0000-000000000001'$q$),
      ('plan_insert', $q$insert into membership_plans (studio_id, name, type, price_cents, currency) values ('11111111-0000-0000-0000-000000000001', 'Parity plan', 'drop_in', 100, 'CZK')$q$),
      ('waitlist_offer_update', $q$update waitlist_offers set expires_at = expires_at where studio_id = '11111111-0000-0000-0000-000000000001'$q$)
    ) as v(name, sql) loop
      begin
        perform set_config('request.jwt.claims', json_build_object('sub', p.uid, 'role', 'authenticated')::text, true);
        perform set_config('role', 'authenticated', true);
        execute pr.sql;
        get diagnostics v_rows = row_count;
        v_out := 'ok:' || v_rows;
        raise exception 'rollback' using errcode = 'PX126';
      exception
        when sqlstate 'PX126' then null;
        when others then v_out := 'refused:' || sqlstate;
      end;
      perform set_config('role', 'postgres', true);
      insert into _probe values (p_phase, p.persona, pr.name, v_out);
    end loop;
  end loop;
end $$;

-- ---------------------------------------------------------------- new rules
select _snapshot('new');
select _probes('new');

-- ---------------------------------------------------------------- old rules
drop policy "ach_def_manager" on public."achievement_definitions";
create policy "ach_def_manager" on public."achievement_definitions" as permissive for all to public
  using (((studio_id IS NOT NULL) AND is_manager_up(studio_id)))
  with check (((studio_id IS NOT NULL) AND is_manager_up(studio_id)));
drop policy "ai_draft_usage_read" on public."ai_draft_usage";
create policy "ai_draft_usage_read" on public."ai_draft_usage" as permissive for select to public
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "insights_manager" on public."ai_insights";
create policy "insights_manager" on public."ai_insights" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "dismissals_self" on public."announcement_dismissals";
create policy "dismissals_self" on public."announcement_dismissals" as permissive for all to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))))
  with check ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "announcements_staff" on public."announcements";
create policy "announcements_staff" on public."announcements" as permissive for all to public
  using (COALESCE(is_manager_up(studio_id), false))
  with check (COALESCE(is_manager_up(studio_id), false));
drop policy "avail_sub_manager_all" on public."availability_submissions";
create policy "avail_sub_manager_all" on public."availability_submissions" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "bookings_desk_write" on public."bookings";
create policy "bookings_desk_write" on public."bookings" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "bookings_self_insert" on public."bookings";
create policy "bookings_self_insert" on public."bookings" as permissive for insert to public
  with check ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "bookings_self_read" on public."bookings";
create policy "bookings_self_read" on public."bookings" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "bookings_self_update" on public."bookings";
create policy "bookings_self_update" on public."bookings" as permissive for update to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))))
  with check ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "campaign_audiences_manager" on public."campaign_audiences";
create policy "campaign_audiences_manager" on public."campaign_audiences" as permissive for all to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false))
  with check (COALESCE(is_manager_up(studio_id), false));
drop policy "campaign_sends_manager_read" on public."campaign_sends";
create policy "campaign_sends_manager_read" on public."campaign_sends" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "campaigns_manager" on public."campaigns";
create policy "campaigns_manager" on public."campaigns" as permissive for all to public
  using (COALESCE(is_manager_up(studio_id), false))
  with check (COALESCE(is_manager_up(studio_id), false));
drop policy "cp_manager_write" on public."challenge_participants";
create policy "cp_manager_write" on public."challenge_participants" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "cp_member_self" on public."challenge_participants";
create policy "cp_member_self" on public."challenge_participants" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "cpe_manager_write" on public."challenge_progress_events";
create policy "cpe_manager_write" on public."challenge_progress_events" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "cpe_self" on public."challenge_progress_events";
create policy "cpe_self" on public."challenge_progress_events" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "ch_templates_manager" on public."challenge_templates";
create policy "ch_templates_manager" on public."challenge_templates" as permissive for all to public
  using (((studio_id IS NOT NULL) AND is_manager_up(studio_id)))
  with check (((studio_id IS NOT NULL) AND is_manager_up(studio_id)));
drop policy "challenges_manager_write" on public."challenges";
create policy "challenges_manager_write" on public."challenges" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "checkins_self_read" on public."check_ins";
create policy "checkins_self_read" on public."check_ins" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "checkout_rescues_manager_read" on public."checkout_rescues";
create policy "checkout_rescues_manager_read" on public."checkout_rescues" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "occ_desk_update" on public."class_occurrences";
create policy "occ_desk_update" on public."class_occurrences" as permissive for update to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "occ_manager_write" on public."class_occurrences";
create policy "occ_manager_write" on public."class_occurrences" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "occ_member_own_read" on public."class_occurrences";
create policy "occ_member_own_read" on public."class_occurrences" as permissive for select to public
  using (((EXISTS ( SELECT 1
   FROM (bookings b
     JOIN members m ON ((m.id = b.member_id)))
  WHERE ((b.occurrence_id = class_occurrences.id) AND (m.user_id = auth.uid())))) OR (EXISTS ( SELECT 1
   FROM (check_ins c
     JOIN members m ON ((m.id = c.member_id)))
  WHERE ((c.occurrence_id = class_occurrences.id) AND (m.user_id = auth.uid()))))));
drop policy "occ_staff_read" on public."class_occurrences";
create policy "occ_staff_read" on public."class_occurrences" as permissive for select to public
  using (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND (is_desk_up(studio_id) OR month_published(studio_id, starts_at))));
drop policy "class_series_member_read" on public."class_series";
create policy "class_series_member_read" on public."class_series" as permissive for select to "authenticated"
  using ((studio_id IN ( SELECT m.studio_id
   FROM members m
  WHERE ((m.user_id = auth.uid()) AND (m.deleted_at IS NULL)))));
drop policy "series_manager_write" on public."class_series";
create policy "series_manager_write" on public."class_series" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "class_types_manager_write" on public."class_types";
create policy "class_types_manager_write" on public."class_types" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "cover_requests_manager_all" on public."cover_requests";
create policy "cover_requests_manager_all" on public."cover_requests" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "credit_manager_write" on public."credit_ledger";
create policy "credit_manager_write" on public."credit_ledger" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "credit_self" on public."credit_ledger";
create policy "credit_self" on public."credit_ledger" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "credit_staff_read" on public."credit_ledger";
create policy "credit_staff_read" on public."credit_ledger" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "dash_narratives_read" on public."dashboard_narratives";
create policy "dash_narratives_read" on public."dashboard_narratives" as permissive for select to public
  using (is_manager_up(studio_id));
drop policy "discount_code_batches_read" on public."discount_code_batches";
create policy "discount_code_batches_read" on public."discount_code_batches" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "discount_code_uses_read" on public."discount_code_uses";
create policy "discount_code_uses_read" on public."discount_code_uses" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "discount_codes_read" on public."discount_codes";
create policy "discount_codes_read" on public."discount_codes" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "gift_tx_staff" on public."gift_card_transactions";
create policy "gift_tx_staff" on public."gift_card_transactions" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "gift_staff" on public."gift_cards";
create policy "gift_staff" on public."gift_cards" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "group_bookings_self" on public."group_bookings";
create policy "group_bookings_self" on public."group_bookings" as permissive for select to public
  using ((EXISTS ( SELECT 1
   FROM members m
  WHERE ((m.id = group_bookings.member_id) AND (m.user_id = auth.uid())))));
drop policy "group_bookings_staff" on public."group_bookings";
create policy "group_bookings_staff" on public."group_bookings" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "group_purchases_self" on public."group_purchases";
create policy "group_purchases_self" on public."group_purchases" as permissive for select to public
  using ((EXISTS ( SELECT 1
   FROM members m
  WHERE ((m.id = group_purchases.host_member_id) AND (m.user_id = auth.uid())))));
drop policy "group_purchases_staff" on public."group_purchases";
create policy "group_purchases_staff" on public."group_purchases" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "growth_dismissals_manager_read" on public."growth_dismissals";
create policy "growth_dismissals_manager_read" on public."growth_dismissals" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "guest_passes_read" on public."guest_passes";
create policy "guest_passes_read" on public."guest_passes" as permissive for select to public
  using ((COALESCE(is_desk_up(studio_id), false) OR (EXISTS ( SELECT 1
   FROM members m
  WHERE ((m.user_id = auth.uid()) AND (m.id = ANY (ARRAY[guest_passes.host_member_id, guest_passes.guest_member_id])))))));
drop policy "imports_manager" on public."imports";
create policy "imports_manager" on public."imports" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "insight_config_manager_write" on public."insight_config";
create policy "insight_config_manager_write" on public."insight_config" as permissive for all to public
  using (((studio_id IS NOT NULL) AND is_manager_up(studio_id)))
  with check (((studio_id IS NOT NULL) AND is_manager_up(studio_id)));
drop policy "insight_config_read" on public."insight_config";
create policy "insight_config_read" on public."insight_config" as permissive for select to public
  using (((studio_id IS NULL) OR is_manager_up(studio_id)));
drop policy "instructor_ach_manager" on public."instructor_achievements";
create policy "instructor_ach_manager" on public."instructor_achievements" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "availability_manager_all" on public."instructor_availability";
create policy "availability_manager_all" on public."instructor_availability" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "ict_manager_all" on public."instructor_class_types";
create policy "ict_manager_all" on public."instructor_class_types" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "commitments_manager_all" on public."instructor_commitments";
create policy "commitments_manager_all" on public."instructor_commitments" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "pay_manager_all" on public."instructor_pay_records";
create policy "pay_manager_all" on public."instructor_pay_records" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "pay_settlements_manager" on public."instructor_pay_settlements";
create policy "pay_settlements_manager" on public."instructor_pay_settlements" as permissive for select to public
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "rates_manager_all" on public."instructor_rate_versions";
create policy "rates_manager_all" on public."instructor_rate_versions" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "instructors_manager_write" on public."instructors";
create policy "instructors_manager_write" on public."instructors" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "locations_manager_write" on public."locations";
create policy "locations_manager_write" on public."locations" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "member_ach_manager" on public."member_achievements";
create policy "member_ach_manager" on public."member_achievements" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "member_ach_self" on public."member_achievements";
create policy "member_ach_self" on public."member_achievements" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "member_contacts_read" on public."member_contacts";
create policy "member_contacts_read" on public."member_contacts" as permissive for select to public
  using ((COALESCE(is_manager_up(studio_id), false) OR (COALESCE(is_desk_up(studio_id), false) AND (COALESCE(( SELECT studio_settings.retention_tasks_to
   FROM studio_settings
  WHERE (studio_settings.studio_id = member_contacts.studio_id)), 'owner_manager'::text) = 'front_desk'::text))));
drop policy "member_credits_self_read" on public."member_credits";
create policy "member_credits_self_read" on public."member_credits" as permissive for select to "authenticated"
  using ((EXISTS ( SELECT 1
   FROM members m
  WHERE ((m.id = member_credits.member_id) AND (m.user_id = auth.uid())))));
drop policy "member_credits_staff_read" on public."member_credits";
create policy "member_credits_staff_read" on public."member_credits" as permissive for select to "authenticated"
  using (COALESCE(is_desk_up(studio_id), false));
drop policy "member_dismissals_self" on public."member_dismissals";
create policy "member_dismissals_self" on public."member_dismissals" as permissive for all to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))))
  with check ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "documents_desk_insert" on public."member_documents";
create policy "documents_desk_insert" on public."member_documents" as permissive for insert to public
  with check (is_desk_up(studio_id));
drop policy "documents_desk_update" on public."member_documents";
create policy "documents_desk_update" on public."member_documents" as permissive for update to public
  using (
CASE
    WHEN (kind = 'medical'::text) THEN is_manager_up(studio_id)
    ELSE is_desk_up(studio_id)
END)
  with check (is_desk_up(studio_id));
drop policy "documents_manager_delete" on public."member_documents";
create policy "documents_manager_delete" on public."member_documents" as permissive for delete to public
  using (is_manager_up(studio_id));
drop policy "documents_self_read" on public."member_documents";
create policy "documents_self_read" on public."member_documents" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "documents_staff_read" on public."member_documents";
create policy "documents_staff_read" on public."member_documents" as permissive for select to public
  using (
CASE
    WHEN (kind = 'medical'::text) THEN is_manager_up(studio_id)
    ELSE is_desk_up(studio_id)
END);
drop policy "goals_manager_write" on public."member_goals";
create policy "goals_manager_write" on public."member_goals" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "goals_self" on public."member_goals";
create policy "goals_self" on public."member_goals" as permissive for all to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))))
  with check ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "infractions_desk_read" on public."member_infractions";
create policy "infractions_desk_read" on public."member_infractions" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "infractions_self_read" on public."member_infractions";
create policy "infractions_self_read" on public."member_infractions" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "member_invites_desk" on public."member_invites";
create policy "member_invites_desk" on public."member_invites" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "notes_read" on public."member_notes";
create policy "notes_read" on public."member_notes" as permissive for select to public
  using (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND (is_manager_up(studio_id) OR (NOT managers_only))));
drop policy "notes_write" on public."member_notes";
create policy "notes_write" on public."member_notes" as permissive for all to public
  using (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND (is_manager_up(studio_id) OR (NOT managers_only))))
  with check (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND (is_manager_up(studio_id) OR (NOT managers_only))));
drop policy "mpc_member_self" on public."member_payment_customers";
create policy "mpc_member_self" on public."member_payment_customers" as permissive for select to public
  using ((EXISTS ( SELECT 1
   FROM members m
  WHERE ((m.id = member_payment_customers.member_id) AND (m.user_id = auth.uid())))));
drop policy "mpc_staff_read" on public."member_payment_customers";
create policy "mpc_staff_read" on public."member_payment_customers" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "tag_assign_desk_write" on public."member_tag_assignments";
create policy "tag_assign_desk_write" on public."member_tag_assignments" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "tags_desk_write" on public."member_tags";
create policy "tags_desk_write" on public."member_tags" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "member_tasks_read" on public."member_tasks";
create policy "member_tasks_read" on public."member_tasks" as permissive for select to public
  using ((COALESCE(is_manager_up(studio_id), false) OR (COALESCE(is_desk_up(studio_id), false) AND (COALESCE(( SELECT ss.retention_tasks_to
   FROM studio_settings ss
  WHERE (ss.studio_id = member_tasks.studio_id)), 'owner_manager'::text) = 'front_desk'::text))));
drop policy "members_desk_write" on public."members";
create policy "members_desk_write" on public."members" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "membership_events_read" on public."membership_events";
create policy "membership_events_read" on public."membership_events" as permissive for select to public
  using (is_manager_up(studio_id));
drop policy "membership_events_write" on public."membership_events";
create policy "membership_events_write" on public."membership_events" as permissive for insert to public
  with check (is_desk_up(studio_id));
drop policy "plans_manager_write" on public."membership_plans";
create policy "plans_manager_write" on public."membership_plans" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "plans_member_own_membership" on public."membership_plans";
create policy "plans_member_own_membership" on public."membership_plans" as permissive for select to public
  using ((EXISTS ( SELECT 1
   FROM memberships ms
  WHERE ((ms.plan_id = membership_plans.id) AND (EXISTS ( SELECT 1
           FROM members m
          WHERE ((m.id = ms.member_id) AND (m.user_id = auth.uid()))))))));
drop policy "memberships_desk_insert" on public."memberships";
create policy "memberships_desk_insert" on public."memberships" as permissive for insert to public
  with check (is_desk_up(studio_id));
drop policy "memberships_manager_write" on public."memberships";
create policy "memberships_manager_write" on public."memberships" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "memberships_self" on public."memberships";
create policy "memberships_self" on public."memberships" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "memberships_staff_read" on public."memberships";
create policy "memberships_staff_read" on public."memberships" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "templates_manager_write" on public."message_templates";
create policy "templates_manager_write" on public."message_templates" as permissive for all to public
  using (((studio_id IS NOT NULL) AND is_manager_up(studio_id)))
  with check (((studio_id IS NOT NULL) AND is_manager_up(studio_id)));
drop policy "templates_read" on public."message_templates";
create policy "templates_read" on public."message_templates" as permissive for select to public
  using (((studio_id IS NULL) OR is_desk_up(studio_id)));
drop policy "message_threads_member_read" on public."message_threads";
create policy "message_threads_member_read" on public."message_threads" as permissive for select to "authenticated"
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "message_threads_staff_read" on public."message_threads";
create policy "message_threads_staff_read" on public."message_threads" as permissive for select to "authenticated"
  using (COALESCE(is_desk_up(studio_id), false));
drop policy "messages_desk_all" on public."messages";
create policy "messages_desk_all" on public."messages" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "briefs_manager" on public."morning_briefs";
create policy "briefs_manager" on public."morning_briefs" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "notif_prefs_self" on public."notification_preferences";
create policy "notif_prefs_self" on public."notification_preferences" as permissive for all to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))))
  with check ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "notif_prefs_staff" on public."notification_preferences";
create policy "notif_prefs_staff" on public."notification_preferences" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "nrw_manager_read" on public."notification_render_warnings";
create policy "nrw_manager_read" on public."notification_render_warnings" as permissive for select to public
  using (is_manager_up(studio_id));
drop policy "template_overrides_manager" on public."notification_templates_overrides";
create policy "template_overrides_manager" on public."notification_templates_overrides" as permissive for all to public
  using (COALESCE(is_manager_up(studio_id), false))
  with check (COALESCE(is_manager_up(studio_id), false));
drop policy "notifications_manager" on public."notifications";
create policy "notifications_manager" on public."notifications" as permissive for select to public
  using (is_manager_up(studio_id));
drop policy "notifications_self" on public."notifications";
create policy "notifications_self" on public."notifications" as permissive for select to public
  using (((user_id = auth.uid()) OR (member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid())))));
drop policy "occurrence_events_member_read" on public."occurrence_events";
create policy "occurrence_events_member_read" on public."occurrence_events" as permissive for select to public
  using ((EXISTS ( SELECT 1
   FROM (bookings b
     JOIN members m ON ((m.id = b.member_id)))
  WHERE ((b.occurrence_id = occurrence_events.occurrence_id) AND (m.user_id = auth.uid())))));
drop policy "occurrence_events_staff_read" on public."occurrence_events";
create policy "occurrence_events_staff_read" on public."occurrence_events" as permissive for select to public
  using ((COALESCE(is_desk_up(studio_id), false) OR (EXISTS ( SELECT 1
   FROM (instructors i
     JOIN studio_staff ss ON ((ss.id = i.staff_id)))
  WHERE ((i.studio_id = occurrence_events.studio_id) AND (ss.user_id = auth.uid()))))));
drop policy "periods_manager_all" on public."pay_periods";
create policy "periods_manager_all" on public."pay_periods" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "payment_refunds_manager_read" on public."payment_refunds";
create policy "payment_refunds_manager_read" on public."payment_refunds" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "payments_desk_insert" on public."payments";
create policy "payments_desk_insert" on public."payments" as permissive for insert to public
  with check (is_desk_up(studio_id));
drop policy "payments_manager_read" on public."payments";
create policy "payments_manager_read" on public."payments" as permissive for select to public
  using (is_manager_up(studio_id));
drop policy "payments_manager_write" on public."payments";
create policy "payments_manager_write" on public."payments" as permissive for update to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "payments_self" on public."payments";
create policy "payments_self" on public."payments" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "peak_ledger_self_read" on public."peak_allowance_ledger";
create policy "peak_ledger_self_read" on public."peak_allowance_ledger" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "peak_ledger_staff_read" on public."peak_allowance_ledger";
create policy "peak_ledger_staff_read" on public."peak_allowance_ledger" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "peak_windows_manager_write" on public."peak_windows";
create policy "peak_windows_manager_write" on public."peak_windows" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "plan_promotions_desk_read" on public."plan_promotions";
create policy "plan_promotions_desk_read" on public."plan_promotions" as permissive for select to "authenticated"
  using (COALESCE(is_desk_up(studio_id), false));
drop policy "plan_templates_manager_read" on public."plan_templates";
create policy "plan_templates_manager_read" on public."plan_templates" as permissive for select to public
  using (
CASE
    WHEN (studio_id IS NULL) THEN (EXISTS ( SELECT 1
       FROM studio_staff s
      WHERE ((s.user_id = auth.uid()) AND (s.status = 'active'::text) AND (s.role = ANY (ARRAY['owner'::staff_role, 'manager'::staff_role])))))
    ELSE is_manager_up(studio_id)
END);
drop policy "plan_templates_manager_write" on public."plan_templates";
create policy "plan_templates_manager_write" on public."plan_templates" as permissive for all to public
  using (((studio_id IS NOT NULL) AND is_manager_up(studio_id)))
  with check (((studio_id IS NOT NULL) AND is_manager_up(studio_id)));
drop policy "platform_subs_studio_read" on public."platform_subscriptions";
create policy "platform_subs_studio_read" on public."platform_subscriptions" as permissive for select to public
  using ((is_manager_up(studio_id) OR is_platform_admin()));
drop policy "pst_manager_write" on public."private_session_types";
create policy "pst_manager_write" on public."private_session_types" as permissive for all to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false))
  with check (COALESCE(is_manager_up(studio_id), false));
drop policy "pst_staff_read" on public."private_session_types";
create policy "pst_staff_read" on public."private_session_types" as permissive for select to "authenticated"
  using (COALESCE(is_desk_up(studio_id), false));
drop policy "orders_desk_all" on public."product_orders";
create policy "orders_desk_all" on public."product_orders" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "products_desk_read" on public."products";
create policy "products_desk_read" on public."products" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "products_manager_delete" on public."products";
create policy "products_manager_delete" on public."products" as permissive for delete to public
  using (is_manager_up(studio_id));
drop policy "products_manager_insert" on public."products";
create policy "products_manager_insert" on public."products" as permissive for insert to public
  with check (is_manager_up(studio_id));
drop policy "products_manager_update" on public."products";
create policy "products_manager_update" on public."products" as permissive for update to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "promo_desk_read" on public."promo_codes";
create policy "promo_desk_read" on public."promo_codes" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "promo_manager" on public."promo_codes";
create policy "promo_manager" on public."promo_codes" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "promo_red_staff" on public."promo_redemptions";
create policy "promo_red_staff" on public."promo_redemptions" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "public_schedule_health_manager_read" on public."public_schedule_health";
create policy "public_schedule_health_manager_read" on public."public_schedule_health" as permissive for select to "authenticated"
  using (COALESCE(is_manager_up(studio_id), false));
drop policy "push_self" on public."push_subscriptions";
create policy "push_self" on public."push_subscriptions" as permissive for all to public
  using (((user_id = auth.uid()) OR (member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid())))))
  with check (((user_id = auth.uid()) OR (member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid())))));
drop policy "refunds_manager" on public."refunds";
create policy "refunds_manager" on public."refunds" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "rooms_manager_write" on public."rooms";
create policy "rooms_manager_write" on public."rooms" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "roster_conf_manager_read" on public."roster_confirmations";
create policy "roster_conf_manager_read" on public."roster_confirmations" as permissive for select to public
  using (is_manager_up(studio_id));
drop policy "shift_apps_manager_write" on public."shift_applications";
create policy "shift_apps_manager_write" on public."shift_applications" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "movements_desk_read" on public."stock_movements";
create policy "movements_desk_read" on public."stock_movements" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "brand_kits_desk_read" on public."studio_brand_kits";
create policy "brand_kits_desk_read" on public."studio_brand_kits" as permissive for select to "authenticated"
  using (COALESCE(is_desk_up(studio_id), false));
drop policy "closures_manager_write" on public."studio_closures";
create policy "closures_manager_write" on public."studio_closures" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "settings_manager_write" on public."studio_settings";
create policy "settings_manager_write" on public."studio_settings" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "thread_messages_member_read" on public."thread_messages";
create policy "thread_messages_member_read" on public."thread_messages" as permissive for select to "authenticated"
  using ((thread_id IN ( SELECT t.id
   FROM message_threads t
  WHERE (t.member_id IN ( SELECT members.id
           FROM members
          WHERE (members.user_id = auth.uid()))))));
drop policy "thread_messages_staff_read" on public."thread_messages";
create policy "thread_messages_staff_read" on public."thread_messages" as permissive for select to "authenticated"
  using (COALESCE(is_desk_up(studio_id), false));
drop policy "timeline_self" on public."timeline_events";
create policy "timeline_self" on public."timeline_events" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "waitlist_self" on public."waitlist_offers";
create policy "waitlist_self" on public."waitlist_offers" as permissive for select to public
  using ((booking_id IN ( SELECT b.id
   FROM (bookings b
     JOIN members m ON ((m.id = b.member_id)))
  WHERE (m.user_id = auth.uid()))));
drop policy "waitlist_staff" on public."waitlist_offers";
create policy "waitlist_staff" on public."waitlist_offers" as permissive for all to public
  using (is_desk_up(studio_id))
  with check (is_desk_up(studio_id));
drop policy "waiver_sig_self_read" on public."waiver_signatures";
create policy "waiver_sig_self_read" on public."waiver_signatures" as permissive for select to public
  using ((member_id IN ( SELECT members.id
   FROM members
  WHERE (members.user_id = auth.uid()))));
drop policy "waiver_sig_staff_read" on public."waiver_signatures";
create policy "waiver_sig_staff_read" on public."waiver_signatures" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "waiver_versions_manager_write" on public."waiver_versions";
create policy "waiver_versions_manager_write" on public."waiver_versions" as permissive for all to public
  using (is_manager_up(studio_id))
  with check (is_manager_up(studio_id));
drop policy "waiver_versions_staff_read" on public."waiver_versions";
create policy "waiver_versions_staff_read" on public."waiver_versions" as permissive for select to public
  using (is_desk_up(studio_id));
drop policy "xpur_member_self" on public."xendit_purchases";
create policy "xpur_member_self" on public."xendit_purchases" as permissive for select to public
  using ((EXISTS ( SELECT 1
   FROM members m
  WHERE ((m.id = xendit_purchases.member_id) AND (m.user_id = auth.uid())))));
drop policy "xpur_staff_read" on public."xendit_purchases";
create policy "xpur_staff_read" on public."xendit_purchases" as permissive for select to public
  using (is_manager_up(studio_id));

select _snapshot('old');
select _probes('old');

-- ---------------------------------------------------------------- compare
do $$
declare r record; n_diff int := 0; n_rows int; n_pairs int; n_nonempty int; n_probe int;
begin
  for r in select a.tbl, a.persona, a.n as new_n, b.n as old_n
             from _parity a join _parity b on b.tbl = a.tbl and b.persona = a.persona and b.phase = 'old'
            where a.phase = 'new' and a.h is distinct from b.h loop
    n_diff := n_diff + 1;
    raise warning 'PARITY DIFF %: % reads % rows under the new rules, % under the old', r.tbl, r.persona, r.new_n, r.old_n;
  end loop;
  for r in select a.persona, a.probe, a.outcome as new_o, b.outcome as old_o
             from _probe a join _probe b on b.persona = a.persona and b.probe = a.probe and b.phase = 'old'
            where a.phase = 'new' and a.outcome is distinct from b.outcome loop
    n_diff := n_diff + 1;
    raise warning 'PROBE DIFF %/%: new %, old %', r.persona, r.probe, r.new_o, r.old_o;
  end loop;
  select count(*), coalesce(sum(n), 0), count(*) filter (where n > 0) into n_pairs, n_rows, n_nonempty
    from _parity where phase = 'new';
  select count(*) into n_probe from _probe where phase = 'new';
  if n_diff > 0 then
    raise exception 'RLS parity FAILED: % differences', n_diff;
  end if;
  if n_nonempty < 200 then
    raise exception 'RLS parity proved too little: only % table/persona pairs had rows', n_nonempty;
  end if;
  raise notice 'PASS RLS parity: 97 tables x 8 personas = % reads, identical (% rows read, % non-empty pairs); % writes, identical outcomes',
    n_pairs, n_rows, n_nonempty, n_probe;
end $$;

-- The probes asserted something real: the member could write their own rows
-- and not another's; front desk could update a member, an instructor could not; only a manager could
-- change a class type or a payment.
do $$
begin
  if (select outcome from _probe where phase = 'new' and persona = 'member' and probe = 'dismissal_insert_self') <> 'ok:1'
     or (select outcome from _probe where phase = 'new' and persona = 'member' and probe = 'dismissal_insert_other') not like 'refused:%'
     or (select outcome from _probe where phase = 'new' and persona = 'front_desk' and probe = 'member_update_other') <> 'ok:1'
     or (select outcome from _probe where phase = 'new' and persona = 'instructor' and probe = 'member_update_other') <> 'ok:0'
     or (select outcome from _probe where phase = 'new' and persona = 'manager' and probe = 'member_update_b') <> 'ok:0'
     or (select outcome from _probe where phase = 'new' and persona = 'front_desk' and probe = 'class_type_update') <> 'ok:0'
     or (select outcome from _probe where phase = 'new' and persona = 'manager' and probe = 'class_type_update') = 'ok:0'
     or (select outcome from _probe where phase = 'new' and persona = 'manager' and probe = 'payment_update') = 'ok:0'
     or (select outcome from _probe where phase = 'new' and persona = 'front_desk' and probe = 'payment_update') <> 'ok:0'
     or (select outcome from _probe where phase = 'new' and persona = 'stranger' and probe = 'goal_delete_own') <> 'ok:0' then
    raise exception 'RLS parity probes did not exercise the rules as expected: %',
      (select string_agg(persona || '/' || probe || '=' || outcome, ', ') from _probe where phase = 'new');
  end if;
  raise notice 'PASS the write probes exercise both allowed and refused writes';
end $$;
