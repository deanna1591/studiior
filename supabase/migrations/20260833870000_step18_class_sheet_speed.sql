-- creates: auth_member_ids(), auth_member_live_studios(), auth_manager_studios(), auth_desk_studios(), member_class_sheet(uuid), member_book_list(uuid, uuid, timestamptz, timestamptz, timestamptz, timestamptz, date, date)
-- re-issues: member_flex_states(uuid, timestamptz, timestamptz, uuid)
--
-- Step 18, Decision 126: the member app opens a class instantly.
--
-- Item 5, row security costs one lookup, not one per row. Measured on hosted
-- (1 Dec): a member reading their own member row under row security took about
-- 50 ms, against 0.05 ms without it, because members_desk_write is FOR ALL (so
-- also a read rule) and ran is_desk_up() for every one of Reform's 291 members.
-- Every member-self rule (member_id in (select id from members where user_id =
-- auth.uid())) paid that, and every FOR ALL staff rule ran is_manager_up() or
-- is_desk_up() once per row of its table. The class list read took 414 ms for
-- 326 classes, almost all of it occ_member_own_read joining members per class.
--
-- The four helpers below are the auth_staff_studios() shape: SECURITY DEFINER,
-- set-returning, stable, worked out ONCE per query as a hashed subplan. Each
-- rewritten rule lets through exactly the same rows:
--   is_manager_up(studio_id)  = auth_role_in(studio_id) in (owner, manager)
--                             = studio_id in (select auth_manager_studios())
--     (studio_staff is unique on (studio_id, user_id), so a user has one role
--      per studio; a null studio_id is denied either way)
--   is_desk_up(studio_id)     = studio_id in (select auth_desk_studios())
--   member_id in (select members.id from members where user_id = auth.uid())
--     under members' own rules returns exactly the caller's own rows (members_
--     self is user_id = auth.uid()), so it equals auth_member_ids().
--   exists (select 1 from members m where m.id = X and m.user_id = auth.uid())
--                             = X in (select auth_member_ids())
--   class_series_member_read's members subquery (deleted_at is null)
--                             = studio_id in (select auth_member_live_studios())
-- The 146 rewritten rules were generated from pg_policies (local and hosted
-- carry the identical 222 rules, md5 908ae668…) and test/rls_parity_test.sql
-- compares, table by table, the rows a member, an instructor, front desk, a
-- manager and a stranger read under the old and new rules.

create or replace function public.auth_member_ids() returns setof uuid
language sql stable security definer set search_path = public as $$
  select id from members where user_id = auth.uid()
$$;
create or replace function public.auth_member_live_studios() returns setof uuid
language sql stable security definer set search_path = public as $$
  select studio_id from members where user_id = auth.uid() and deleted_at is null
$$;
create or replace function public.auth_manager_studios() returns setof uuid
language sql stable security definer set search_path = public as $$
  select studio_id from studio_staff
   where user_id = auth.uid() and status = 'active' and role in ('owner', 'manager')
$$;
create or replace function public.auth_desk_studios() returns setof uuid
language sql stable security definer set search_path = public as $$
  select studio_id from studio_staff
   where user_id = auth.uid() and status = 'active' and role in ('owner', 'manager', 'front_desk')
$$;
revoke execute on function public.auth_member_ids(), public.auth_member_live_studios(),
  public.auth_manager_studios(), public.auth_desk_studios() from public, anon;
grant execute on function public.auth_member_ids(), public.auth_member_live_studios(),
  public.auth_manager_studios(), public.auth_desk_studios() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- The rewritten rules (generated; see the header).
-- ---------------------------------------------------------------------------
drop policy "ach_def_manager" on public."achievement_definitions";
create policy "ach_def_manager" on public."achievement_definitions" as permissive for all to public
  using (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))))
  with check (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))));

drop policy "ai_draft_usage_read" on public."ai_draft_usage";
create policy "ai_draft_usage_read" on public."ai_draft_usage" as permissive for select to public
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "insights_manager" on public."ai_insights";
create policy "insights_manager" on public."ai_insights" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "dismissals_self" on public."announcement_dismissals";
create policy "dismissals_self" on public."announcement_dismissals" as permissive for all to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))
  with check ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "announcements_staff" on public."announcements";
create policy "announcements_staff" on public."announcements" as permissive for all to public
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false))
  with check (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "avail_sub_manager_all" on public."availability_submissions";
create policy "avail_sub_manager_all" on public."availability_submissions" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "bookings_desk_write" on public."bookings";
create policy "bookings_desk_write" on public."bookings" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "bookings_self_insert" on public."bookings";
create policy "bookings_self_insert" on public."bookings" as permissive for insert to public
  with check ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "bookings_self_read" on public."bookings";
create policy "bookings_self_read" on public."bookings" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "bookings_self_update" on public."bookings";
create policy "bookings_self_update" on public."bookings" as permissive for update to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))
  with check ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "campaign_audiences_manager" on public."campaign_audiences";
create policy "campaign_audiences_manager" on public."campaign_audiences" as permissive for all to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false))
  with check (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "campaign_sends_manager_read" on public."campaign_sends";
create policy "campaign_sends_manager_read" on public."campaign_sends" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "campaigns_manager" on public."campaigns";
create policy "campaigns_manager" on public."campaigns" as permissive for all to public
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false))
  with check (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "cp_manager_write" on public."challenge_participants";
create policy "cp_manager_write" on public."challenge_participants" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "cp_member_self" on public."challenge_participants";
create policy "cp_member_self" on public."challenge_participants" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "cpe_manager_write" on public."challenge_progress_events";
create policy "cpe_manager_write" on public."challenge_progress_events" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "cpe_self" on public."challenge_progress_events";
create policy "cpe_self" on public."challenge_progress_events" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "ch_templates_manager" on public."challenge_templates";
create policy "ch_templates_manager" on public."challenge_templates" as permissive for all to public
  using (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))))
  with check (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))));

drop policy "challenges_manager_write" on public."challenges";
create policy "challenges_manager_write" on public."challenges" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "checkins_self_read" on public."check_ins";
create policy "checkins_self_read" on public."check_ins" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "checkout_rescues_manager_read" on public."checkout_rescues";
create policy "checkout_rescues_manager_read" on public."checkout_rescues" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "occ_desk_update" on public."class_occurrences";
create policy "occ_desk_update" on public."class_occurrences" as permissive for update to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "occ_manager_write" on public."class_occurrences";
create policy "occ_manager_write" on public."class_occurrences" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "occ_member_own_read" on public."class_occurrences";
create policy "occ_member_own_read" on public."class_occurrences" as permissive for select to public
  using (((EXISTS ( SELECT 1 FROM bookings b WHERE ((b.occurrence_id = class_occurrences.id) AND (b.member_id IN ( SELECT auth_member_ids() AS auth_member_ids))))) OR (EXISTS ( SELECT 1 FROM check_ins c WHERE ((c.occurrence_id = class_occurrences.id) AND (c.member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))))));

drop policy "occ_staff_read" on public."class_occurrences";
create policy "occ_staff_read" on public."class_occurrences" as permissive for select to public
  using (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)) OR month_published(studio_id, starts_at))));

drop policy "class_series_member_read" on public."class_series";
create policy "class_series_member_read" on public."class_series" as permissive for select to "authenticated"
  using ((studio_id IN ( SELECT auth_member_live_studios() AS auth_member_live_studios)));

drop policy "series_manager_write" on public."class_series";
create policy "series_manager_write" on public."class_series" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "class_types_manager_write" on public."class_types";
create policy "class_types_manager_write" on public."class_types" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "cover_requests_manager_all" on public."cover_requests";
create policy "cover_requests_manager_all" on public."cover_requests" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "credit_manager_write" on public."credit_ledger";
create policy "credit_manager_write" on public."credit_ledger" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "credit_self" on public."credit_ledger";
create policy "credit_self" on public."credit_ledger" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "credit_staff_read" on public."credit_ledger";
create policy "credit_staff_read" on public."credit_ledger" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "dash_narratives_read" on public."dashboard_narratives";
create policy "dash_narratives_read" on public."dashboard_narratives" as permissive for select to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "discount_code_batches_read" on public."discount_code_batches";
create policy "discount_code_batches_read" on public."discount_code_batches" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "discount_code_uses_read" on public."discount_code_uses";
create policy "discount_code_uses_read" on public."discount_code_uses" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "discount_codes_read" on public."discount_codes";
create policy "discount_codes_read" on public."discount_codes" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "gift_tx_staff" on public."gift_card_transactions";
create policy "gift_tx_staff" on public."gift_card_transactions" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "gift_staff" on public."gift_cards";
create policy "gift_staff" on public."gift_cards" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "group_bookings_self" on public."group_bookings";
create policy "group_bookings_self" on public."group_bookings" as permissive for select to public
  using ((group_bookings.member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "group_bookings_staff" on public."group_bookings";
create policy "group_bookings_staff" on public."group_bookings" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "group_purchases_self" on public."group_purchases";
create policy "group_purchases_self" on public."group_purchases" as permissive for select to public
  using ((group_purchases.host_member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "group_purchases_staff" on public."group_purchases";
create policy "group_purchases_staff" on public."group_purchases" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "growth_dismissals_manager_read" on public."growth_dismissals";
create policy "growth_dismissals_manager_read" on public."growth_dismissals" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "guest_passes_read" on public."guest_passes";
create policy "guest_passes_read" on public."guest_passes" as permissive for select to public
  using ((COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false) OR ((guest_passes.host_member_id IN ( SELECT auth_member_ids() AS auth_member_ids)) OR (guest_passes.guest_member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))));

drop policy "imports_manager" on public."imports";
create policy "imports_manager" on public."imports" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "insight_config_manager_write" on public."insight_config";
create policy "insight_config_manager_write" on public."insight_config" as permissive for all to public
  using (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))))
  with check (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))));

drop policy "insight_config_read" on public."insight_config";
create policy "insight_config_read" on public."insight_config" as permissive for select to public
  using (((studio_id IS NULL) OR (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))));

drop policy "instructor_ach_manager" on public."instructor_achievements";
create policy "instructor_ach_manager" on public."instructor_achievements" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "availability_manager_all" on public."instructor_availability";
create policy "availability_manager_all" on public."instructor_availability" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "ict_manager_all" on public."instructor_class_types";
create policy "ict_manager_all" on public."instructor_class_types" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "commitments_manager_all" on public."instructor_commitments";
create policy "commitments_manager_all" on public."instructor_commitments" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "pay_manager_all" on public."instructor_pay_records";
create policy "pay_manager_all" on public."instructor_pay_records" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "pay_settlements_manager" on public."instructor_pay_settlements";
create policy "pay_settlements_manager" on public."instructor_pay_settlements" as permissive for select to public
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "rates_manager_all" on public."instructor_rate_versions";
create policy "rates_manager_all" on public."instructor_rate_versions" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "instructors_manager_write" on public."instructors";
create policy "instructors_manager_write" on public."instructors" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "locations_manager_write" on public."locations";
create policy "locations_manager_write" on public."locations" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "member_ach_manager" on public."member_achievements";
create policy "member_ach_manager" on public."member_achievements" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "member_ach_self" on public."member_achievements";
create policy "member_ach_self" on public."member_achievements" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "member_contacts_read" on public."member_contacts";
create policy "member_contacts_read" on public."member_contacts" as permissive for select to public
  using ((COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false) OR (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false) AND (COALESCE(( SELECT studio_settings.retention_tasks_to
   FROM studio_settings
  WHERE (studio_settings.studio_id = member_contacts.studio_id)), 'owner_manager'::text) = 'front_desk'::text))));

drop policy "member_credits_self_read" on public."member_credits";
create policy "member_credits_self_read" on public."member_credits" as permissive for select to "authenticated"
  using ((member_credits.member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "member_credits_staff_read" on public."member_credits";
create policy "member_credits_staff_read" on public."member_credits" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false));

drop policy "member_dismissals_self" on public."member_dismissals";
create policy "member_dismissals_self" on public."member_dismissals" as permissive for all to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))
  with check ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "documents_desk_insert" on public."member_documents";
create policy "documents_desk_insert" on public."member_documents" as permissive for insert to public
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "documents_desk_update" on public."member_documents";
create policy "documents_desk_update" on public."member_documents" as permissive for update to public
  using (
CASE
    WHEN (kind = 'medical'::text) THEN (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))
    ELSE (studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios))
END)
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "documents_manager_delete" on public."member_documents";
create policy "documents_manager_delete" on public."member_documents" as permissive for delete to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "documents_self_read" on public."member_documents";
create policy "documents_self_read" on public."member_documents" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "documents_staff_read" on public."member_documents";
create policy "documents_staff_read" on public."member_documents" as permissive for select to public
  using (
CASE
    WHEN (kind = 'medical'::text) THEN (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))
    ELSE (studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios))
END);

drop policy "goals_manager_write" on public."member_goals";
create policy "goals_manager_write" on public."member_goals" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "goals_self" on public."member_goals";
create policy "goals_self" on public."member_goals" as permissive for all to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))
  with check ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "infractions_desk_read" on public."member_infractions";
create policy "infractions_desk_read" on public."member_infractions" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "infractions_self_read" on public."member_infractions";
create policy "infractions_self_read" on public."member_infractions" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "member_invites_desk" on public."member_invites";
create policy "member_invites_desk" on public."member_invites" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "notes_read" on public."member_notes";
create policy "notes_read" on public."member_notes" as permissive for select to public
  using (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)) OR (NOT managers_only))));

drop policy "notes_write" on public."member_notes";
create policy "notes_write" on public."member_notes" as permissive for all to public
  using (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)) OR (NOT managers_only))))
  with check (((studio_id IN ( SELECT auth_staff_studios() AS auth_staff_studios)) AND ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)) OR (NOT managers_only))));

drop policy "mpc_member_self" on public."member_payment_customers";
create policy "mpc_member_self" on public."member_payment_customers" as permissive for select to public
  using ((member_payment_customers.member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "mpc_staff_read" on public."member_payment_customers";
create policy "mpc_staff_read" on public."member_payment_customers" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "tag_assign_desk_write" on public."member_tag_assignments";
create policy "tag_assign_desk_write" on public."member_tag_assignments" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "tags_desk_write" on public."member_tags";
create policy "tags_desk_write" on public."member_tags" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "member_tasks_read" on public."member_tasks";
create policy "member_tasks_read" on public."member_tasks" as permissive for select to public
  using ((COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false) OR (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false) AND (COALESCE(( SELECT ss.retention_tasks_to
   FROM studio_settings ss
  WHERE (ss.studio_id = member_tasks.studio_id)), 'owner_manager'::text) = 'front_desk'::text))));

drop policy "members_desk_write" on public."members";
create policy "members_desk_write" on public."members" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "membership_events_read" on public."membership_events";
create policy "membership_events_read" on public."membership_events" as permissive for select to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "membership_events_write" on public."membership_events";
create policy "membership_events_write" on public."membership_events" as permissive for insert to public
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "plans_manager_write" on public."membership_plans";
create policy "plans_manager_write" on public."membership_plans" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "plans_member_own_membership" on public."membership_plans";
create policy "plans_member_own_membership" on public."membership_plans" as permissive for select to public
  using ((EXISTS ( SELECT 1
   FROM memberships ms
  WHERE ((ms.plan_id = membership_plans.id) AND (ms.member_id IN ( SELECT auth_member_ids() AS auth_member_ids))))));

drop policy "memberships_desk_insert" on public."memberships";
create policy "memberships_desk_insert" on public."memberships" as permissive for insert to public
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "memberships_manager_write" on public."memberships";
create policy "memberships_manager_write" on public."memberships" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "memberships_self" on public."memberships";
create policy "memberships_self" on public."memberships" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "memberships_staff_read" on public."memberships";
create policy "memberships_staff_read" on public."memberships" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "templates_manager_write" on public."message_templates";
create policy "templates_manager_write" on public."message_templates" as permissive for all to public
  using (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))))
  with check (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))));

drop policy "templates_read" on public."message_templates";
create policy "templates_read" on public."message_templates" as permissive for select to public
  using (((studio_id IS NULL) OR (studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios))));

drop policy "message_threads_member_read" on public."message_threads";
create policy "message_threads_member_read" on public."message_threads" as permissive for select to "authenticated"
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "message_threads_staff_read" on public."message_threads";
create policy "message_threads_staff_read" on public."message_threads" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false));

drop policy "messages_desk_all" on public."messages";
create policy "messages_desk_all" on public."messages" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "briefs_manager" on public."morning_briefs";
create policy "briefs_manager" on public."morning_briefs" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "notif_prefs_self" on public."notification_preferences";
create policy "notif_prefs_self" on public."notification_preferences" as permissive for all to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))
  with check ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "notif_prefs_staff" on public."notification_preferences";
create policy "notif_prefs_staff" on public."notification_preferences" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "nrw_manager_read" on public."notification_render_warnings";
create policy "nrw_manager_read" on public."notification_render_warnings" as permissive for select to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "template_overrides_manager" on public."notification_templates_overrides";
create policy "template_overrides_manager" on public."notification_templates_overrides" as permissive for all to public
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false))
  with check (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "notifications_manager" on public."notifications";
create policy "notifications_manager" on public."notifications" as permissive for select to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "notifications_self" on public."notifications";
create policy "notifications_self" on public."notifications" as permissive for select to public
  using (((user_id = auth.uid()) OR (member_id IN ( SELECT auth_member_ids() AS auth_member_ids))));

drop policy "occurrence_events_member_read" on public."occurrence_events";
create policy "occurrence_events_member_read" on public."occurrence_events" as permissive for select to public
  using ((EXISTS ( SELECT 1 FROM bookings b WHERE ((b.occurrence_id = occurrence_events.occurrence_id) AND (b.member_id IN ( SELECT auth_member_ids() AS auth_member_ids))))));

drop policy "occurrence_events_staff_read" on public."occurrence_events";
create policy "occurrence_events_staff_read" on public."occurrence_events" as permissive for select to public
  using ((COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false) OR (EXISTS ( SELECT 1
   FROM (instructors i
     JOIN studio_staff ss ON ((ss.id = i.staff_id)))
  WHERE ((i.studio_id = occurrence_events.studio_id) AND (ss.user_id = auth.uid()))))));

drop policy "periods_manager_all" on public."pay_periods";
create policy "periods_manager_all" on public."pay_periods" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "payment_refunds_manager_read" on public."payment_refunds";
create policy "payment_refunds_manager_read" on public."payment_refunds" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "payments_desk_insert" on public."payments";
create policy "payments_desk_insert" on public."payments" as permissive for insert to public
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "payments_manager_read" on public."payments";
create policy "payments_manager_read" on public."payments" as permissive for select to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "payments_manager_write" on public."payments";
create policy "payments_manager_write" on public."payments" as permissive for update to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "payments_self" on public."payments";
create policy "payments_self" on public."payments" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "peak_ledger_self_read" on public."peak_allowance_ledger";
create policy "peak_ledger_self_read" on public."peak_allowance_ledger" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "peak_ledger_staff_read" on public."peak_allowance_ledger";
create policy "peak_ledger_staff_read" on public."peak_allowance_ledger" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "peak_windows_manager_write" on public."peak_windows";
create policy "peak_windows_manager_write" on public."peak_windows" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "plan_promotions_desk_read" on public."plan_promotions";
create policy "plan_promotions_desk_read" on public."plan_promotions" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false));

drop policy "plan_templates_manager_read" on public."plan_templates";
create policy "plan_templates_manager_read" on public."plan_templates" as permissive for select to public
  using (
CASE
    WHEN (studio_id IS NULL) THEN (EXISTS ( SELECT 1
       FROM studio_staff s
      WHERE ((s.user_id = auth.uid()) AND (s.status = 'active'::text) AND (s.role = ANY (ARRAY['owner'::staff_role, 'manager'::staff_role])))))
    ELSE (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))
END);

drop policy "plan_templates_manager_write" on public."plan_templates";
create policy "plan_templates_manager_write" on public."plan_templates" as permissive for all to public
  using (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))))
  with check (((studio_id IS NOT NULL) AND (studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios))));

drop policy "platform_subs_studio_read" on public."platform_subscriptions";
create policy "platform_subs_studio_read" on public."platform_subscriptions" as permissive for select to public
  using (((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)) OR is_platform_admin()));

drop policy "pst_manager_write" on public."private_session_types";
create policy "pst_manager_write" on public."private_session_types" as permissive for all to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false))
  with check (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "pst_staff_read" on public."private_session_types";
create policy "pst_staff_read" on public."private_session_types" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false));

drop policy "orders_desk_all" on public."product_orders";
create policy "orders_desk_all" on public."product_orders" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "products_desk_read" on public."products";
create policy "products_desk_read" on public."products" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "products_manager_delete" on public."products";
create policy "products_manager_delete" on public."products" as permissive for delete to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "products_manager_insert" on public."products";
create policy "products_manager_insert" on public."products" as permissive for insert to public
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "products_manager_update" on public."products";
create policy "products_manager_update" on public."products" as permissive for update to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "promo_desk_read" on public."promo_codes";
create policy "promo_desk_read" on public."promo_codes" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "promo_manager" on public."promo_codes";
create policy "promo_manager" on public."promo_codes" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "promo_red_staff" on public."promo_redemptions";
create policy "promo_red_staff" on public."promo_redemptions" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "public_schedule_health_manager_read" on public."public_schedule_health";
create policy "public_schedule_health_manager_read" on public."public_schedule_health" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)), false));

drop policy "push_self" on public."push_subscriptions";
create policy "push_self" on public."push_subscriptions" as permissive for all to public
  using (((user_id = auth.uid()) OR (member_id IN ( SELECT auth_member_ids() AS auth_member_ids))))
  with check (((user_id = auth.uid()) OR (member_id IN ( SELECT auth_member_ids() AS auth_member_ids))));

drop policy "refunds_manager" on public."refunds";
create policy "refunds_manager" on public."refunds" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "rooms_manager_write" on public."rooms";
create policy "rooms_manager_write" on public."rooms" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "roster_conf_manager_read" on public."roster_confirmations";
create policy "roster_conf_manager_read" on public."roster_confirmations" as permissive for select to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "shift_apps_manager_write" on public."shift_applications";
create policy "shift_apps_manager_write" on public."shift_applications" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "movements_desk_read" on public."stock_movements";
create policy "movements_desk_read" on public."stock_movements" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "brand_kits_desk_read" on public."studio_brand_kits";
create policy "brand_kits_desk_read" on public."studio_brand_kits" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false));

drop policy "closures_manager_write" on public."studio_closures";
create policy "closures_manager_write" on public."studio_closures" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "settings_manager_write" on public."studio_settings";
create policy "settings_manager_write" on public."studio_settings" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "thread_messages_member_read" on public."thread_messages";
create policy "thread_messages_member_read" on public."thread_messages" as permissive for select to "authenticated"
  using ((thread_id IN ( SELECT t.id
   FROM message_threads t
  WHERE (t.member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))));

drop policy "thread_messages_staff_read" on public."thread_messages";
create policy "thread_messages_staff_read" on public."thread_messages" as permissive for select to "authenticated"
  using (COALESCE((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)), false));

drop policy "timeline_self" on public."timeline_events";
create policy "timeline_self" on public."timeline_events" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "waitlist_self" on public."waitlist_offers";
create policy "waitlist_self" on public."waitlist_offers" as permissive for select to public
  using ((booking_id IN ( SELECT b.id FROM bookings b WHERE (b.member_id IN ( SELECT auth_member_ids() AS auth_member_ids)))));

drop policy "waitlist_staff" on public."waitlist_offers";
create policy "waitlist_staff" on public."waitlist_offers" as permissive for all to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)))
  with check ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "waiver_sig_self_read" on public."waiver_signatures";
create policy "waiver_sig_self_read" on public."waiver_signatures" as permissive for select to public
  using ((member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "waiver_sig_staff_read" on public."waiver_signatures";
create policy "waiver_sig_staff_read" on public."waiver_signatures" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "waiver_versions_manager_write" on public."waiver_versions";
create policy "waiver_versions_manager_write" on public."waiver_versions" as permissive for all to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)))
  with check ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));

drop policy "waiver_versions_staff_read" on public."waiver_versions";
create policy "waiver_versions_staff_read" on public."waiver_versions" as permissive for select to public
  using ((studio_id IN ( SELECT auth_desk_studios() AS auth_desk_studios)));

drop policy "xpur_member_self" on public."xendit_purchases";
create policy "xpur_member_self" on public."xendit_purchases" as permissive for select to public
  using ((xendit_purchases.member_id IN ( SELECT auth_member_ids() AS auth_member_ids)));

drop policy "xpur_staff_read" on public."xendit_purchases";
create policy "xpur_staff_read" on public."xendit_purchases" as permissive for select to public
  using ((studio_id IN ( SELECT auth_manager_studios() AS auth_manager_studios)));


-- ---------------------------------------------------------------------------
-- Item 2: member_class_sheet(occurrence). Everything the class sheet reads, in
-- one call, for the signed-in member only.
--
-- It returns the same rows the 15 reads of loadClassDetail plus current_waiver
-- returned under the member's row security, in the same shapes, so the app's
-- one finish() step turns either into the sheet. It is SECURITY DEFINER, so it
-- re-states each read's row security explicitly:
--   * the class: occ_member_read, occ_member_own_read and occ_staff_read;
--   * an embedded room, coach or class type: hidden from a member when archived
--     (the *_member_read rules), shown to staff;
--   * the series tier: the member's live studios (class_series_member_read);
--   * the group panel: group_purchases_self shows a purchase only to its host
--     (and staff), and its plan only when the member can read the plan;
--   * everything else is the member's own rows.
-- A class the member cannot see returns null, the same answer as "no such
-- class", as the loader did. Branches that cannot apply are skipped:
--   * free first class eligibility only when it could be true: the studio has
--     it on and the member holds no booking or attendance there (any such row
--     makes free_first_eligibility_run answer not ok);
--   * the group read only when the member has a group seat;
--   * the guest count only when guests are on.
-- It calls the same functions the reads called (the _run twin where one
-- exists), so the sheet and book_class cannot disagree.
-- ---------------------------------------------------------------------------
create or replace function public.member_class_sheet(p_occurrence_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  o class_occurrences%rowtype;
  v_member members%rowtype;
  v_slug text;
  v_staff boolean;
  v_desk boolean;
  v_mstudio boolean;
  v_live boolean;
  v_visible boolean;
  v_boot jsonb;
  v_booking jsonb;
  v_n int;
  v_elig jsonb;
  v_group jsonb;
  v_guests int := 0;
begin
  if v_uid is null then return null; end if;
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return null; end if;

  select * into v_member from members
   where user_id = v_uid and studio_id = o.studio_id and deleted_at is null
   order by created_at limit 1;
  if not found then return null; end if;

  v_staff   := o.studio_id in (select auth_staff_studios());
  v_desk    := o.studio_id in (select auth_desk_studios());
  v_mstudio := o.studio_id in (select auth_member_studios());
  v_live    := o.studio_id in (select auth_member_live_studios());

  v_visible :=
       (v_mstudio and o.status = 'scheduled' and month_published(o.studio_id, o.starts_at)
          and (o.staffing = 'assigned' or not studio_hides_unstaffed(o.studio_id))
          and not o.hidden_from_members)
    or exists (select 1 from bookings b where b.occurrence_id = o.id and b.member_id in (select auth_member_ids()))
    or exists (select 1 from check_ins c where c.occurrence_id = o.id and c.member_id in (select auth_member_ids()))
    or (v_staff and (v_desk or month_published(o.studio_id, o.starts_at)))
    or o.studio_id in (select auth_manager_studios());
  if not coalesce(v_visible, false) then return null; end if;

  select slug into v_slug from studios where id = o.studio_id;
  select to_jsonb(b) into v_boot from member_bootstrap(v_slug) b limit 1;

  -- The booking: maybeSingle semantics (two rows read as none).
  select count(*) into v_n from bookings
   where member_id = v_member.id and occurrence_id = o.id
     and status in ('booked', 'waitlisted', 'attended', 'no_show');
  if v_n = 1 then
    select jsonb_build_object('id', id, 'status', status, 'waitlist_position', waitlist_position,
             'provisional', provisional, 'payment_source', payment_source, 'credit_entry_id', credit_entry_id)
      into v_booking from bookings
     where member_id = v_member.id and occurrence_id = o.id
       and status in ('booked', 'waitlisted', 'attended', 'no_show');
  end if;

  if coalesce((v_boot->>'guest_passes_enabled')::boolean, false) then
    select count(*) into v_guests from guest_passes
     where host_member_id = v_member.id and status in ('invited', 'confirmed');
  end if;

  if coalesce((select free_first_class_enabled from studio_settings where studio_id = o.studio_id), false)
     and not exists (select 1 from bookings b where b.member_id = v_member.id and b.studio_id = o.studio_id
                       and b.status in ('booked', 'waitlisted', 'attended', 'no_show', 'pending_payment')) then
    v_elig := free_first_eligibility_run(o.studio_id, v_member.id, null);
  else
    v_elig := jsonb_build_object('ok', false, 'reason', 'skipped');
  end if;

  if exists (select 1 from group_bookings where member_id = v_member.id) then
    select jsonb_build_object('is_host', gb.is_host, 'group_purchases', jsonb_build_object(
             'id', gp.id, 'occurrence_id', gp.occurrence_id,
             'members', (select jsonb_build_object('first_name', hm.first_name) from members hm
                          where hm.id = gp.host_member_id
                            and (hm.user_id = v_uid or hm.studio_id in (select auth_staff_studios()))),
             'membership_plans', (select jsonb_build_object('name', mp.name) from membership_plans mp
                          where mp.id = gp.plan_id
                            and ((mp.studio_id in (select auth_member_studios()) and mp.visibility = 'public')
                              or exists (select 1 from memberships ms where ms.plan_id = mp.id
                                           and ms.member_id in (select auth_member_ids()))
                              or (mp.studio_id in (select auth_staff_studios())
                                  and auth_role_in(mp.studio_id) <> 'instructor')))))
      into v_group
      from group_bookings gb
      join group_purchases gp on gp.id = gb.group_purchase_id
     where gb.member_id = v_member.id and gp.occurrence_id = o.id
       and (gp.host_member_id in (select auth_member_ids()) or gp.studio_id in (select auth_desk_studios()))
     limit 1;
  end if;

  return jsonb_build_object(
    'occ', jsonb_build_object(
      'id', o.id, 'studio_id', o.studio_id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
      'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
      'status', o.status, 'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
      'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'is_private', o.is_private,
      'rooms', (select jsonb_build_object('name', r.name) from rooms r where r.id = o.room_id
                  and (v_staff or (v_mstudio and r.status <> 'archived'))),
      'instructors', (select jsonb_build_object('display_name', i.display_name, 'bio', i.bio,
                        'avatar_url', i.avatar_url, 'certifications', i.certifications)
                        from instructors i where i.id = o.instructor_id
                         and (v_staff or (v_mstudio and i.status <> 'archived'))),
      'class_series', (select jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex)
                         from class_series cs where cs.id = o.series_id and (v_staff or v_live)),
      'locations', (select jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
                      'self_checkin_requires_location', l.self_checkin_requires_location)
                      from locations l where l.id = o.location_id and (v_staff or v_mstudio))),
    'type', (select jsonb_build_object('name', ct.name, 'description', ct.description, 'image_url', ct.image_url,
                     'image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y)
               from class_types ct where ct.id = o.class_type_id
                and (v_staff or (v_mstudio and ct.status <> 'archived'))),
    'booking', v_booking,
    'active_guests', v_guests,
    'elig', v_elig,
    'free_count', (select count(*) from guest_passes
                    where guest_member_id = v_member.id and occurrence_id = o.id and host_member_id is null),
    'pend', (select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) from flex_deadline_for_run(o.id) d),
    'checkin', (select jsonb_build_object('checked_in_at', c.checked_in_at) from check_ins c
                 where c.member_id = v_member.id and c.occurrence_id = o.id
                 order by c.checked_in_at desc limit 1),
    'paid_count', (select count(*) from payments p join bookings b on b.id = p.booking_id
                    where p.member_id = v_member.id and b.occurrence_id = o.id
                      and p.status in ('succeeded', 'partially_refunded')),
    'group', v_group,
    'cover', member_covers_occurrence(o.id),
    'held_dup', (select case when count(*) = 1 then jsonb_build_object('hold_until', max(hold_until)) end
                   from bookings where member_id = v_member.id and occurrence_id = o.id
                    and status = 'pending_payment' and hold_reason = 'free_class_duplicate'),
    'pend_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                    from member_pending_bookings(o.studio_id) x where x.occurrence_id = o.id),
    'due_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                   from member_reservation_dues(o.studio_id) x where x.occurrence_id = o.id),
    'flex_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
                    from member_flex_states(o.studio_id, '-infinity', 'infinity', o.id) x),
    'waiver', current_waiver(o.studio_id),
    'boot', v_boot,
    'member_id', v_member.id);
end $$;
revoke execute on function public.member_class_sheet(uuid) from public, anon;
grant execute on function public.member_class_sheet(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Item 4b: member_flex_states as one set-based query. The 12b body called
-- occurrence_guarantee_run, occurrence_paid_count_run and
-- occurrence_member_visible_run once per class, about 290 ms on hosted for the
-- Book list's 326 classes and two thirds of member_book_list locally. Same
-- signature, guard, filters and output; the three per-class functions are
-- written out once over the classes in range, with the studio settings read
-- once, so the chips are identical (test/schedule_perf_test.sql asserts the
-- batched states match occurrence_flex_state_run for every class in range).
--   tier: occurrence column, occurrence boolean, series column, series
--         boolean, then core; flex only counts while flex_enabled is on.
--   minimum: occurrence, series, studio flex_min_bookings, then 1.
--   paid seats: booked, attended, no-show or pending payment, minus an unpaid
--         drop-in (Decision 81b), the occurrence_paid_count_run predicate.
--   visible: occurrence_member_visible_run (published month; assigned, or the
--         studio shows unstaffed classes, or the member holds a live booking).
-- ---------------------------------------------------------------------------
create or replace function member_flex_states(p_studio_id uuid, p_from timestamptz, p_to timestamptz,
                                              p_occurrence_id uuid default null)
returns table(occurrence_id uuid, paid_count int, min_bookings int,
              reached_minimum boolean, committed boolean)
language plpgsql stable security definer set search_path = public as $$
declare v_member uuid; v_flex boolean; v_min int; v_hides boolean;
begin
  select id into v_member from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null;
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select coalesce(s.flex_enabled, false), s.flex_min_bookings into v_flex, v_min
    from studio_settings s where s.studio_id = p_studio_id;
  if not coalesce(v_flex, false) then return; end if;
  v_hides := coalesce(studio_hides_unstaffed(p_studio_id), false);
  return query
    select o.id,
           (select count(*)::int from bookings b
             where b.occurrence_id = o.id
               and b.status in ('booked','attended','no_show','pending_payment')
               and not (coalesce(b.payment_source = 'drop_in', false)
                        and not exists (select 1 from payments pmt
                                         where pmt.booking_id = b.id
                                           and pmt.status in ('succeeded','partially_refunded')))),
           coalesce(o.minimum_bookings, ser.minimum_bookings, v_min, 1),
           o.flex_reached_minimum_at is not null, o.committed_at is not null
      from class_occurrences o
      left join class_series ser on ser.id = o.series_id
     where o.studio_id = p_studio_id
       and o.starts_at >= p_from and o.starts_at < p_to
       and o.status = 'scheduled'
       and not o.hidden_from_members
       and not coalesce(o.is_private, false)
       and coalesce(o.guarantee_tier,
                    case when o.flex then 'flex'::guarantee_tier end,
                    ser.guarantee_tier,
                    case when ser.flex then 'flex'::guarantee_tier end,
                    'core'::guarantee_tier) = 'flex'
       and month_published(o.studio_id, o.starts_at)
       and (o.staffing = 'assigned' or not v_hides
            or exists (select 1 from bookings bm
                        where bm.occurrence_id = o.id and bm.member_id = v_member
                          and bm.status <> 'cancelled'))
       and (p_occurrence_id is null or o.id = p_occurrence_id);
end $$;
revoke execute on function member_flex_states(uuid, timestamptz, timestamptz, uuid) from public, anon;
grant  execute on function member_flex_states(uuid, timestamptz, timestamptz, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Item 4: member_book_list. The Book list's 17 reads in one call. It is
-- SECURITY INVOKER on purpose: every read runs under the member's own row
-- security, exactly as the 17 separate reads did, and every function it calls
-- keeps its own guard. One read failing reads as null, as one failed read did
-- in the old Promise.all. last_action is the newest change to the member's
-- own bookings, payments, plans and checkouts: the client sheet cache keys on
-- it (item 3), so any booking, cancel, hold or purchase drops the cache.
-- ---------------------------------------------------------------------------
create or replace function public.member_book_list(
  p_studio_id uuid, p_member_id uuid, p_from timestamptz, p_to timestamptz,
  p_week_from timestamptz, p_week_to timestamptz, p_week_start date, p_week_end date)
returns jsonb
language plpgsql stable security invoker set search_path = public as $$
declare
  r jsonb := '{}'::jsonb;
  v jsonb;
begin
  begin
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', o.id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
             'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
             'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
             'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'location_id', l.id,
             'instructors', case when i.id is null then null else jsonb_build_object('display_name', i.display_name, 'avatar_url', i.avatar_url) end,
             'class_types', case when ct.id is null then null else jsonb_build_object('image_url', ct.image_url, 'image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y) end,
             'class_series', case when cs.id is null then null else jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex) end,
             'rooms', case when rm.id is null then null else jsonb_build_object('name', rm.name) end)
             order by o.starts_at), '[]'::jsonb)
      into v
      from class_occurrences o
      left join instructors i on i.id = o.instructor_id
      left join class_types ct on ct.id = o.class_type_id
      left join class_series cs on cs.id = o.series_id
      left join rooms rm on rm.id = o.room_id
      left join locations l on l.id = o.location_id
     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to;
    r := r || jsonb_build_object('occurrences', v);
  exception when others then r := r || jsonb_build_object('occurrences', null); end;

  -- Each location once, not once per class.
  begin
    select coalesce(jsonb_object_agg(l.id, jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
             'self_checkin_requires_location', l.self_checkin_requires_location)), '{}'::jsonb)
      into v from locations l
     where l.id in (select o.location_id from class_occurrences o
                     where o.status = 'scheduled' and o.starts_at >= p_from and o.starts_at < p_to);
    r := r || jsonb_build_object('locations', v);
  exception when others then r := r || jsonb_build_object('locations', '{}'::jsonb); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'starts_at', starts_at)), '[]'::jsonb) into v
      from class_occurrences where starts_at >= p_week_from and starts_at < p_week_to;
    r := r || jsonb_build_object('week', v);
  exception when others then r := r || jsonb_build_object('week', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]'::jsonb) into v
      from class_types where status = 'active';
    r := r || jsonb_build_object('types', v);
  exception when others then r := r || jsonb_build_object('types', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'display_name', display_name) order by display_name), '[]'::jsonb) into v
      from instructors where status = 'active';
    r := r || jsonb_build_object('instructors', v);
  exception when others then r := r || jsonb_build_object('instructors', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'status', status, 'occurrence_id', occurrence_id,
             'waitlist_position', waitlist_position)), '[]'::jsonb) into v
      from bookings where member_id = p_member_id and status in ('booked', 'waitlisted', 'attended');
    r := r || jsonb_build_object('mine', v);
  exception when others then r := r || jsonb_build_object('mine', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('starts_on', starts_on, 'ends_on', ends_on,
             'starts_at_time', starts_at_time, 'ends_at_time', ends_at_time, 'reason', reason)), '[]'::jsonb) into v
      from studio_closures where starts_on <= p_week_end and ends_on >= p_week_start;
    r := r || jsonb_build_object('closures', v);
  exception when others then r := r || jsonb_build_object('closures', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_peak_slots(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('peak', v);
  exception when others then r := r || jsonb_build_object('peak', null); end;

  begin r := r || jsonb_build_object('horizon', timetable_horizon(p_studio_id));
  exception when others then r := r || jsonb_build_object('horizon', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from occurrence_holds(p_studio_id, p_from, p_to) x;
    r := r || jsonb_build_object('holds', v);
  exception when others then r := r || jsonb_build_object('holds', null); end;

  begin r := r || jsonb_build_object('free_elig', free_first_eligibility(p_studio_id, p_member_id));
  exception when others then r := r || jsonb_build_object('free_elig', null); end;

  begin r := r || jsonb_build_object('announcements', member_announcements(p_studio_id));
  exception when others then r := r || jsonb_build_object('announcements', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from free_first_class_list(p_studio_id) x;
    r := r || jsonb_build_object('free_list', v);
  exception when others then r := r || jsonb_build_object('free_list', null); end;

  begin
    select coalesce(jsonb_agg(jsonb_build_object('occurrence_id', occurrence_id)), '[]'::jsonb) into v
      from check_ins where member_id = p_member_id and checked_in_at >= p_from and checked_in_at < p_to;
    r := r || jsonb_build_object('checkins', v);
  exception when others then r := r || jsonb_build_object('checkins', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_pending_bookings(p_studio_id) x;
    r := r || jsonb_build_object('pending', v);
  exception when others then r := r || jsonb_build_object('pending', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_reservation_dues(p_studio_id) x;
    r := r || jsonb_build_object('dues', v);
  exception when others then r := r || jsonb_build_object('dues', null); end;

  begin
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v from member_flex_states(p_studio_id, p_from, p_to, null) x;
    r := r || jsonb_build_object('flex', v);
  exception when others then r := r || jsonb_build_object('flex', null); end;

  begin r := r || jsonb_build_object('coverage', member_coverage_window(p_studio_id, p_from, p_to));
  exception when others then r := r || jsonb_build_object('coverage', null); end;

  select to_jsonb(greatest(
           (select max(updated_at) from bookings where member_id = p_member_id),
           (select max(updated_at) from payments where member_id = p_member_id),
           (select max(updated_at) from memberships where member_id = p_member_id),
           (select max(updated_at) from xendit_purchases where member_id = p_member_id)))
    into v;
  r := r || jsonb_build_object('last_action', v);
  return r;
end $$;
revoke execute on function public.member_book_list(uuid, uuid, timestamptz, timestamptz, timestamptz, timestamptz, date, date) from public, anon;
grant execute on function public.member_book_list(uuid, uuid, timestamptz, timestamptz, timestamptz, timestamptz, date, date) to authenticated, service_role;

-- The anon surface is unchanged: exactly sixteen.
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon surface is %, expected exactly 16', n; end if;
end $$;
