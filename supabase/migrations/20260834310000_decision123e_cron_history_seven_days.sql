-- creates: cron_slow_count_run(timestamp with time zone), prune_cron_history(integer, integer, integer)
-- re-issues: daily_money_check(uuid)
--
-- 419, Decision 123 (e): the cron run history keeps seven days, and a slow
-- database is reported.
--
-- cron.job_run_details held every run since 31 Aug 2026 (about 70% of the
-- database). It now keeps seven days: a daily job deletes older rows in
-- batches, and this migration does the one-time catch-up. The space is given
-- back by a maintenance command run by hand outside the migration.
--
-- The daily money check gains one line when cron runs failed with "job startup
-- timeout" more than 3 times in the last 24 hours. daily_money_check is
-- re-issued byte-faithfully from migration 413 (20260834250000) with item 22
-- added and nothing else changed.
--
-- No grant changes on daily_money_check (create or replace keeps its ACL). The
-- two new functions are internal: closed to public, anon and authenticated.

-- ---------------------------------------------------------------------------
-- cron_slow_count_run: cron runs that could not start since p_since
-- ---------------------------------------------------------------------------
create or replace function cron_slow_count_run(p_since timestamptz)
returns integer
language sql
stable security definer
set search_path to 'public'
as $fn$
  select count(*)::int
    from cron.job_run_details d
   where d.start_time >= coalesce(p_since, now() - interval '1 day')
     and d.status = 'failed'
     and coalesce(d.return_message, '') ilike '%job startup timeout%'
$fn$;

-- ---------------------------------------------------------------------------
-- prune_cron_history: delete run history older than p_keep_days, in batches
-- ---------------------------------------------------------------------------
create or replace function prune_cron_history(
  p_keep_days integer default 7, p_batch integer default 20000, p_max_batches integer default 10)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_keep int := greatest(coalesce(p_keep_days, 7), 7);
  v_batch int := least(greatest(coalesce(p_batch, 20000), 1), 100000);
  v_max int := least(greatest(coalesce(p_max_batches, 10), 1), 100);
  v_n int; v_total int := 0; i int := 0;
begin
  if not is_service_context() then
    raise exception 'the cron history prune runs as the backend' using errcode = 'PT403';
  end if;
  loop
    exit when i >= v_max;
    delete from cron.job_run_details d
     where d.runid in (select x.runid from cron.job_run_details x
                        where x.start_time < now() - make_interval(days => v_keep)
                        order by x.runid limit v_batch);
    get diagnostics v_n = row_count;
    v_total := v_total + v_n;
    i := i + 1;
    exit when v_n < v_batch;
  end loop;
  return v_total;
end $fn$;

revoke all on function cron_slow_count_run(timestamptz) from public, anon, authenticated;
revoke all on function prune_cron_history(integer, integer, integer) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- daily_money_check (from migration 413, item 22 added)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.daily_money_check(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tz text; v_items jsonb := '[]'::jsonb; v_html text := ''; v_text text := '';
  r record; v_n int; v_line text;
begin
  if not is_service_context() then
    raise exception 'the daily check runs as the backend' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;

  for r in
    -- 1. reservation fee paid, no seat, no credit
    select mname(b.member_id) || ': paid a reservation fee for ' || cname(b.occurrence_id)
           || ' but has no seat and no credit' as line
      from payments p
      join bookings b on b.id = p.booking_id
     where p.studio_id = p_studio_id and p.kind = 'reservation_fee'
       and p.status in ('succeeded','partially_refunded')
       and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from member_credits mc
                        where mc.booking_id = b.id and mc.reason = 'reservation_credit' and mc.voided_at is null)
    union all
    -- 2. a hold older than its window
    select mname(b.member_id) || ': the hold on ' || cname(b.occurrence_id)
           || ' expired ' || ago(b.hold_until) || ' and is still open'
      from bookings b
     where b.studio_id = p_studio_id and b.hold_until is not null and b.hold_until < now()
       and b.status in ('booked','pending_payment')
    union all
    -- 3. a succeeded payment attached to nothing
    select mname(p.member_id) || ': a succeeded payment of ' || money_txt(p.amount_cents, p.currency)
           || ' is attached to nothing'
      from payments p
     where p.studio_id = p_studio_id and p.status = 'succeeded'
       and p.membership_id is null and p.booking_id is null
       and p.product_order_id is null and p.group_purchase_id is null
       -- Decision 108 (b): a member-less payment (a gift card) is attached to its card.
       and p.member_id is not null
    union all
    -- 4. a member with an active plan still marked lead
    select mname(m.id) || ': has an active plan but is still marked lead'
      from members m
     where m.studio_id = p_studio_id and m.status = 'lead' and m.deleted_at is null and not m.is_test_account
       and exists (select 1 from memberships ms where ms.member_id = m.id and ms.status = 'active')
    union all
    -- 5. a live booking in a cancelled or ended class
    select mname(b.member_id) || ': booked in ' || cname(b.occurrence_id)
           || case when o.status = 'cancelled' then ' which was cancelled' else ' which has already ended' end
      from bookings b join class_occurrences o on o.id = b.occurrence_id
     where b.studio_id = p_studio_id and b.status in ('booked','pending_payment')
       and (o.status = 'cancelled' or (o.status = 'scheduled' and o.ends_at < now()))
    union all
    -- 6. a member double-booked in one class
    select mname(x.member_id) || ': booked twice in ' || cname(x.occurrence_id)
      from (select member_id, occurrence_id from bookings
             where studio_id = p_studio_id and status in ('booked','attended','pending_payment')
             group by member_id, occurrence_id having count(*) > 1) x
    union all
    -- 7. a notification unsent for more than an hour
    select (select count(*) from notifications n
             where n.studio_id = p_studio_id and n.status = 'scheduled'
               and n.scheduled_for < now() - interval '1 hour')::text
           || ' emails have been waiting over an hour to send'
     where exists (select 1 from notifications n
                    where n.studio_id = p_studio_id and n.status = 'scheduled'
                      and n.scheduled_for < now() - interval '1 hour')
    union all
    -- 8. an attended booking with no signed waiver
    select mname(b.member_id) || ': attended ' || cname(b.occurrence_id) || ' without signing the waiver'
      from bookings b join members m on m.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'attended'
       and coalesce((select require_waiver from studio_settings where studio_id = p_studio_id), false)
       and exists (select 1 from waiver_versions wv where wv.studio_id = p_studio_id)
       and m.waiver_signed_at is null and not m.is_test_account
    union all
    -- 9. emails that failed in the last day, with the reason
    select count(*)::text || ' emails failed: ' || coalesce(nullif(btrim(fx.reason), ''), 'no reason given')
      from (select coalesce(split_part(error, ':', 1), 'unknown') as reason
              from notifications
             where studio_id = p_studio_id and status = 'failed'
               and coalesce(failed_at, created_at) > now() - interval '1 day') fx
     group by fx.reason
    union all
    -- 10. Decision 103(h): a credit-covered booking the owing shape would dun
    -- (the covered marker is missing). The belt against a covered booking being
    -- reported as due; member_reservation_dues excludes covered bookings.
    select mname(b.member_id) || ': covered booking ' || cname(b.occurrence_id)
           || ' is reported as owing the fee'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
     where b.studio_id = p_studio_id
       and not coalesce(b.reservation_credit_covered, false)
       and exists (select 1 from audit_logs a where a.action = 'reservation.credit_used'
                    and a.entity_table = 'bookings' and a.entity_id = b.id)
       and b.status = 'booked' and b.payment_source = 'comp'
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) > now()
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
    union all
    -- 11. Decision 108 (a): a flex class before its cut-off carrying a
    -- reached-minimum mark with fewer paid seats than its minimum.
    select cname(o.id) || ' is marked as reached its minimum with '
           || pc.paid || ' paid of ' || o.minimum_bookings
      from class_occurrences o
      cross join lateral (select count(*)::int as paid from bookings b
             where b.occurrence_id = o.id
               and b.status in ('booked','attended','no_show','pending_payment')
               and not (coalesce(b.payment_source = 'drop_in', false)
                        and not exists (select 1 from payments pmt where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) pc
     where o.studio_id = p_studio_id and o.status = 'scheduled'
       and coalesce(o.flex, false) and o.committed_at is null
       and (o.flex_reached_minimum_at is not null or o.core_reached_minimum_at is not null)
       and o.minimum_bookings is not null and pc.paid < o.minimum_bookings
       and now() < coalesce((select g.cutoff_at from occurrence_guarantee_run(o.id) g), o.starts_at)
    union all
    -- 12. Decision 108 (a) and (c): a pay line whose amount does not match its
    -- own recorded basis, read at the tier the class had when it was decided.
    -- Settled lines (corrected, voided, restored) are skipped.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency) || ' but its basis gives '
           || money_txt((rv ->> 'basis_expected')::int, ipr.currency)
      from instructor_pay_records ipr
      cross join lateral pay_line_review_run(ipr.id) rv
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'basis_expected') is not null
       and (rv ->> 'basis_expected')::int <> ipr.amount_cents
    union all
    -- 12b. Decision 108 (b) and (c): a pay line on a decided class whose amount
    -- differs from 75 (l). Settled lines are skipped, and a class whose tier
    -- changed since it was decided is left to item 12's basis check.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' is '
           || money_txt(ipr.amount_cents, ipr.currency)
           || case when x.expected = 0 and o.status = 'cancelled'
                   then ' but the class did not run and pays nothing'
                   else ' but the rules give ' || money_txt(x.expected, ipr.currency) end
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
      join class_occurrences o on o.id = ipr.occurrence_id
      cross join lateral pay_line_review_run(ipr.id) rv
      cross join lateral (select (compute_class_pay_run(o.id) ->> 'amount_cents')::int as expected) x
     where ipr.studio_id = p_studio_id and ipr.type = 'class'
       and (o.status = 'cancelled' or o.attendance_finalised_at is not null)
       and not (rv ->> 'settled')::boolean
       and (rv ->> 'decision_tier') is not distinct from (rv ->> 'today_tier')
       and x.expected is not null and x.expected <> ipr.amount_cents
    union all
    -- 13. Decision 103 (j): a free first class seat past its deadline that was
    -- kept because its due email was never sent.
    select mname(b.member_id) || ': ' || cname(b.occurrence_id)
           || ' was kept because the pay-to-keep email never reached them'
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join studio_settings st on st.studio_id = b.studio_id
      join members mb on mb.id = b.member_id
     where b.studio_id = p_studio_id and b.status = 'booked' and b.payment_source = 'comp'
       and o.starts_at > now() - interval '1 day'
       and not coalesce(b.reservation_credit_covered, false)
       and mb.reservation_fee_waived_at is null and not coalesce(b.reservation_fee_waived, false)
       and not mb.is_test_account
       and coalesce(st.free_first_reservation_fee_cents, 0) > 0
       and st.free_first_reservation_from is not null
       and o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)) <= now()
       and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.kind = 'reservation_fee' and p.status in ('succeeded','partially_refunded'))
       and exists (select 1 from notifications n
                    where n.dedupe_key = 'free_reservation_due:' || b.id
                       or n.dedupe_key like 'free_reservation_due:' || b.id || ':%')
       and not free_due_sent(b.id, o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)))
    union all
    -- 14. Decision 108 (b): a class that ran with no pay line.
    select coalesce(cname(o.id), 'A class') || ' ran with no pay line'
      from class_occurrences o
      join studio_settings st on st.studio_id = o.studio_id
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is not null
       and (coalesce(st.guarantees_enabled, false) or coalesce(st.flex_enabled, false))
       and o.ends_at < now() - interval '1 hour' and o.starts_at > now() - interval '14 days'
       and not exists (select 1 from instructor_pay_records ipr2 where ipr2.occurrence_id = o.id)
    union all
    -- 15. Decision 108 (b): an always-runs class past its start never committed.
    select coalesce(cname(o.id), 'An always-runs class') || ' started and was never committed'
      from class_occurrences o
      cross join lateral occurrence_guarantee_run(o.id) g
     where o.studio_id = p_studio_id and o.status = 'scheduled' and g.tier = 'always'
       and o.committed_at is null
       and o.starts_at < now() - interval '30 minutes' and o.starts_at > now() - interval '14 days'
    union all
    -- 16. Decision 108 (b): a pay line held for more than 3 days.
    select coalesce((select display_name from instructors where id = ipr.instructor_id), 'An instructor')
           || ': the pay line for ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' has been held for '
           || extract(day from now() - ipr.created_at)::int || ' days'
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
     where ipr.studio_id = p_studio_id and ipr.confirmed_at is null
       and ipr.created_at < now() - interval '3 days'
    union all
    -- 17. Decision 118: a plan bought without an account, not claimed in 30 days.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' bought, not yet claimed for 30 days'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'held'
       and xp.completed_at < now() - interval '30 days'
    union all
    -- 18. Decision 118: an intro offer refund at claim that did not go through.
    select coalesce(xp.buyer_name, xp.buyer_email, 'A buyer') || ': the refund for '
           || coalesce((select name from membership_plans where id = xp.plan_id), 'a plan')
           || ' did not go through. Refund it from Bought, not yet claimed'
      from xendit_purchases xp
     where xp.studio_id = p_studio_id and xp.guest_status = 'refund_pending'
       and xp.updated_at < now() - interval '1 hour'
    union all
    -- 19. Decision 108 (d): a flex class cancelled at the cut-off while it held
    -- first-timers whose fee was settled (103 (m)). Run it anyway brings it back.
    select 'Flex class cancelled at the cut-off with first-timers whose fee was settled: '
           || cname(o.id)
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'cancelled'
       and o.cancellation_cause = 'unmet_minimum'
       and o.cancelled_at > now() - interval '2 days'
       and exists (select 1 from bookings b
                    where b.occurrence_id = o.id and b.status = 'cancelled'
                      and b.payment_source = 'comp'
                      and b.release_reason in ('trial_not_confirmed','studio_released')
                      and (coalesce(b.reservation_credit_covered, false)
                              or coalesce(b.reservation_fee_waived, false)
                              or coalesce(b.reservation_pay_at_studio, false)
                              or exists (select 1 from members m2 where m2.id = b.member_id and m2.reservation_fee_waived_at is not null)
                              or exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee'
                                          and p2.status in ('succeeded','partially_refunded'))))
    union all
    -- 20. Decision 103 (n): the fee was to be paid at the studio and is not recorded.
    select 'Reservation fee to collect at the studio: ' || mname(b.member_id) || ', ' || cname(b.occurrence_id)
      from bookings b
     where b.studio_id = p_studio_id and coalesce(b.reservation_pay_at_studio, false)
       and b.status in ('attended','no_show')
       and not exists (select 1 from payments p where p.booking_id = b.id and p.kind = 'reservation_fee'
                        and p.status in ('succeeded','partially_refunded'))
    union all
    -- 21. Decision 139 (8): booked, no coach, in the next 3 days.
    select to_char(o.starts_at at time zone v_tz, 'FMDay') || ' ' || fmt_clock_s(o.starts_at, o.studio_id) || ' ' || o.name
           || ' has ' || o.booked_count || ' booked and no coach yet.'
      from class_occurrences o
     where o.studio_id = p_studio_id and o.status = 'scheduled' and o.instructor_id is null
       and coalesce(o.booked_count, 0) > 0
       and o.starts_at > now() and o.starts_at < now() + interval '3 days'
    union all
    -- 22. Decision 123 (e): the database was slow (cron runs that could not start).
    select 'The database was slow ' || c.n || ' times yesterday.'
      from (select coalesce(cron_slow_count_run(now() - interval '1 day'), 0) as n) c
     where c.n > 3
  loop
    -- Decision 108 (b): one null line must never wipe the list.
    v_line := coalesce(r.line, 'An item with a missing name');
    v_items := v_items || to_jsonb(v_line);
    v_html  := v_html  || '<li>' || replace(replace(v_line, '&', '&amp;'), '<', '&lt;') || '</li>';
    v_text  := v_text  || '- ' || v_line || E'\n';
  end loop;

  v_n := jsonb_array_length(v_items);
  return jsonb_build_object(
    'n', v_n,
    'all_clear', v_n = 0,
    'items', v_items,
    'items_html', case when v_n = 0 then '<p>All clear.</p>' else '<ul>' || v_html || '</ul>' end,
    'items_text', case when v_n = 0 then 'All clear.' else v_text end,
    'count_label', case when v_n = 0 then 'all clear'
                        else v_n::text || ' item' || case when v_n = 1 then '' else 's' end end);
end $function$;

-- ---------------------------------------------------------------------------
-- The daily job: 19:50 UTC (3:50 AM Manila). Two other jobs start in that
-- minute, so the Step 16 rule of at most three starts per minute holds.
-- ---------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from cron.job where jobname = 'studiior-prune-cron-history') then
    perform cron.unschedule('studiior-prune-cron-history');
  end if;
  perform cron.schedule('studiior-prune-cron-history', '50 19 * * *', 'select prune_cron_history()');
end $$;

-- ---------------------------------------------------------------------------
-- One-time catch-up: everything older than seven days, 50,000 rows at a time.
-- ---------------------------------------------------------------------------
do $$
declare v_n int; v_total int := 0;
begin
  loop
    delete from cron.job_run_details d
     where d.runid in (select x.runid from cron.job_run_details x
                        where x.start_time < now() - interval '7 days'
                        order by x.runid limit 50000);
    get diagnostics v_n = row_count;
    v_total := v_total + v_n;
    exit when v_n < 50000;
  end loop;
  raise notice 'cron history catch-up removed % rows', v_total;
end $$;

-- ---------------------------------------------------------------------------
-- Assertions
-- ---------------------------------------------------------------------------
do $$
declare f text; n int;
begin
  foreach f in array array[
    'cron_slow_count_run(timestamptz)',
    'prune_cron_history(integer,integer,integer)',
    'daily_money_check(uuid)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then
      raise exception '% is reachable by a client role', f;
    end if;
  end loop;
  if not exists (select 1 from cron.job where jobname = 'studiior-prune-cron-history' and schedule = '50 19 * * *') then
    raise exception 'the prune job is not scheduled';
  end if;
  if exists (select 1 from cron.job_run_details where start_time < now() - interval '7 days') then
    raise exception 'run history older than seven days remains';
  end if;
  -- The anon surface stays exactly sixteen.
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
end $$;
