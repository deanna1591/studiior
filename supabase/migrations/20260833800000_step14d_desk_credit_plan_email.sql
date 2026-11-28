-- creates: plan_paid_line(integer, text, text, text, text, integer, integer, integer, text), queue_plan_purchased_run(uuid, boolean), credit_take_run(uuid, integer, uuid, text), credit_transfer(uuid, uuid, integer, text), credit_add(uuid, integer, text, text), credit_remove(uuid, integer, text), desk_member_credit(uuid, uuid)
-- re-issues: record_manual_payment_run(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text, integer), record_manual_payment(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text, integer), sell_plan_at_desk(uuid, uuid, uuid, text, text, boolean, text, integer), record_desk_dropin_paid(uuid, text, integer, text, integer), staff_book_member(uuid, uuid, jsonb, text), xendit_activate_success_internal(uuid, text, text), member_wallet(uuid), sales_totals(uuid, date, date, uuid), member_activity(uuid, date, date), template_sample_context(uuid, text)
--
-- Step 14d, Decision 121: staff use, move and add member credit, and every plan
-- purchase is confirmed by email.
--
-- 1. Credit on a desk sale. record_manual_payment_run gains p_credit_cents: the
--    credit comes off after the sale or code price, the rest is the payment, the
--    promotion is judged on amount plus credit, a full-credit sale is one
--    credit-sourced payment with no method (as 103 (f) online). The credit used
--    is stored on payments.credit_applied_cents and spent through the one consume
--    path. The wrapper, the instructor desk sale, the instructor and staff
--    drop-in paid all pass it through.
-- 2-4. credit_transfer / credit_add / credit_remove (manager-up). A move is
--    void and re-issue through the ledger, never a balance edit; a part of one
--    credit is split by voiding it and re-issuing the remainder.
-- 5. plan_purchased: one email per plan payment to a member with an account,
--    queued by record_manual_payment_run and by the online success path (not for
--    the guest /buy flows, gifts, group purchases or complimentary grants).
--
-- No new anon function; anon stays EXACTLY FIFTEEN.

alter table payments add column if not exists credit_applied_cents int not null default 0
  check (credit_applied_cents >= 0);

alter table member_credits add column if not exists transfer_id uuid;
alter table member_credits add column if not exists source_credit_id uuid references member_credits on delete set null;
alter table member_credits add column if not exists void_reason text;
alter table member_credits add column if not exists note text;
alter table member_credits add column if not exists created_by uuid;
create index if not exists member_credits_transfer_idx on member_credits (transfer_id) where transfer_id is not null;

-- Backfill: the online checkout already recorded the credit it used on the
-- purchase; carry it to the payment so receipts and Sales read one column.
update payments p set credit_applied_cents = xp.credit_applied_cents
  from xendit_purchases xp
 where xp.status = 'succeeded' and coalesce(xp.credit_applied_cents, 0) > 0
   and p.credit_applied_cents = 0 and p.member_id = xp.member_id
   and xp.xendit_payment_id is not null and p.reference = xp.xendit_payment_id;

-- ===========================================================================
-- The paid line: "Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)".
-- Mirrored by lib/paid-line.mjs paidLine (node-tested).
-- ===========================================================================
create or replace function plan_paid_line(p_amount int, p_currency text, p_method text, p_provider text,
  p_source text, p_credit int, p_discount int, p_list int, p_code text)
returns text language plpgsql stable set search_path = public as $$
declare v_money int; v_parts text[] := '{}'; v_how text; v_pct int;
begin
  v_money := case when coalesce(p_source, '') = 'credit' then 0 else coalesce(p_amount, 0) end;
  if coalesce(p_credit, 0) > 0 then
    v_parts := array_append(v_parts, fmt_money(p_credit, p_currency) || ' credit');
  end if;
  if coalesce(p_discount, 0) > 0 then
    if nullif(btrim(coalesce(p_code, '')), '') is not null then
      v_parts := array_append(v_parts, 'code ' || p_code || ' (' || fmt_money(p_discount, p_currency) || ' off)');
    elsif coalesce(p_list, 0) > 0 then
      v_pct := round(p_discount * 100.0 / p_list)::int;
      v_parts := array_append(v_parts, v_pct::text || '% off (' || fmt_money(p_discount, p_currency) || ')');
    else
      v_parts := array_append(v_parts, fmt_money(p_discount, p_currency) || ' off');
    end if;
  end if;
  v_how := case when p_provider = 'xendit' then 'online'
                when p_method = 'gcash' then 'by GCash'
                when p_method = 'cash' then 'in cash'
                when p_method = 'card_terminal' then 'by card'
                when p_method = 'bank_transfer' then 'by bank transfer'
                else null end;
  if v_money > 0 then
    return 'Paid ' || fmt_money(v_money, p_currency) || coalesce(' ' || v_how, '')
      || case when cardinality(v_parts) > 0 then ', with ' || array_to_string(v_parts, ' and ') else '' end;
  elsif coalesce(p_credit, 0) > 0 then
    return 'Paid with ' || array_to_string(v_parts, ' and ');
  elsif cardinality(v_parts) > 0 then
    return 'Free with ' || array_to_string(v_parts, ' and ');
  end if;
  return 'No charge';
end $$;
revoke execute on function plan_paid_line(integer, text, text, text, text, integer, integer, integer, text) from public, anon, authenticated;
grant  execute on function plan_paid_line(integer, text, text, text, text, integer, integer, integer, text) to service_role;

-- ===========================================================================
-- plan_purchased: one email per plan payment (dedupe on the payment).
-- ===========================================================================
create or replace function queue_plan_purchased_run(p_payment_id uuid, p_renewal boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare p payments%rowtype; ms memberships%rowtype; mp membership_plans%rowtype; m members%rowtype;
        v_tz text; v_cr text; v_valid text; v_start text; v_end text; v_ren text;
begin
  select * into p from payments where id = p_payment_id;
  if p.id is null or p.membership_id is null or p.member_id is null then return null; end if;
  select * into m from members where id = p.member_id;
  if m.user_id is null or m.deleted_at is not null then return null; end if;   -- an account only
  select * into ms from memberships where id = p.membership_id;
  if coalesce(ms.complimentary, false) then return null; end if;
  select * into mp from membership_plans where id = ms.plan_id;
  if mp.type = 'group' then return null; end if;
  select timezone into v_tz from studios where id = p.studio_id;

  v_cr := case
    when mp.type = 'recurring' and ms.credits_remaining is null then 'Unlimited classes'
    when mp.type = 'recurring' then ms.credits_remaining::text
         || case when ms.credits_remaining = 1 then ' class' else ' classes' end
         || ' a ' || coalesce(mp.billing_interval::text, 'month')
    else coalesce(ms.credits_remaining, mp.credits, 1)::text
         || case when coalesce(ms.credits_remaining, mp.credits, 1) = 1 then ' class' else ' classes' end
  end;
  v_start := to_char(ms.starts_on, 'FMDD Mon YYYY');
  v_end   := to_char(ms.expires_on, 'FMDD Mon YYYY');
  v_ren   := to_char(coalesce(ms.renews_on, (ms.current_period_end at time zone v_tz)::date), 'FMDD Mon YYYY');
  v_valid := case
    when mp.type = 'recurring' and v_ren is not null then 'Renews ' || v_ren
    when v_end is not null then 'Valid from ' || coalesce(v_start, 'today') || ' to ' || v_end
    else 'Valid from ' || coalesce(v_start, 'today') || ', no expiry' end;

  return queue_notification(p.studio_id, p.member_id, 'plan_purchased',
    jsonb_build_object(
      'first_name', coalesce(nullif(m.preferred_name, ''), m.first_name, 'there'),
      'plan_name', mp.name,
      'plan_status', case when p_renewal then 'renewed' else 'ready 🎀' end,
      'credits_line', v_cr, 'valid_line', v_valid,
      'starts_on', coalesce(v_start, ''), 'expires_on', coalesce(v_end, ''),
      'renews_on', case when mp.type = 'recurring' then coalesce(v_ren, '') else '' end,
      'paid_line', plan_paid_line(p.amount_cents, p.currency::text, p.method, p.provider::text, p.source,
                                  p.credit_applied_cents, p.discount_cents, p.list_price_cents, p.discount_code),
      'book_url', member_portal_url(p.studio_id, '/book'),
      'receipt_url', member_portal_url(p.studio_id, '/receipts/' || p.id::text || '.pdf'),
      'studio_name', (select name from studios where id = p.studio_id)),
    'plan_purchased:' || p.id::text);
end $$;
revoke execute on function queue_plan_purchased_run(uuid, boolean) from public, anon, authenticated;
grant  execute on function queue_plan_purchased_run(uuid, boolean) to service_role;

-- ===========================================================================
-- credit_take_run: take p_amount of a member's unused credit, oldest first, by
-- voiding each credit touched and re-issuing any remainder to the same member
-- (same reason, same payment link). Never a balance edit. Returns the pieces.
-- ===========================================================================
create or replace function credit_take_run(p_member_id uuid, p_amount int, p_transfer uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; v_left int := greatest(coalesce(p_amount, 0), 0); v_take int;
        v_pieces jsonb := '[]'::jsonb; v_rem uuid;
begin
  for r in
    select * from member_credits
     where member_id = p_member_id and voided_at is null and amount_cents > used_cents
     order by created_at, id
     for update
  loop
    exit when v_left <= 0;
    v_take := least(r.amount_cents - r.used_cents, v_left);
    update member_credits set voided_at = now(), void_reason = p_reason, transfer_id = p_transfer
     where id = r.id;
    v_rem := null;
    if (r.amount_cents - r.used_cents) - v_take > 0 then
      insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id,
                                  source_credit_id, transfer_id, note, created_by)
      values (r.studio_id, r.member_id, (r.amount_cents - r.used_cents) - v_take, r.currency, r.reason,
              r.payment_id, r.id, p_transfer, 'remainder after ' || p_reason, auth.uid())
      returning id into v_rem;
    end if;
    v_pieces := v_pieces || jsonb_build_object('credit_id', r.id, 'reason', r.reason, 'amount_cents', v_take,
                                               'currency', r.currency, 'remainder_id', v_rem);
    v_left := v_left - v_take;
  end loop;
  if v_left > 0 then
    raise exception 'not enough unused credit' using errcode = 'PT409';
  end if;
  return v_pieces;
end $$;
revoke execute on function credit_take_run(uuid, integer, uuid, text) from public, anon, authenticated;
grant  execute on function credit_take_run(uuid, integer, uuid, text) to service_role;

-- ===========================================================================
-- credit_transfer (manager-up): move unused credit to another member.
-- ===========================================================================
create or replace function credit_transfer(p_from uuid, p_to uuid, p_amount int, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare f members%rowtype; t members%rowtype; v_avail int; v_tid uuid := gen_random_uuid();
        v_pieces jsonb; pc jsonb; v_new uuid; v_new_ids uuid[] := '{}'; v_ccy text;
begin
  select * into f from members where id = p_from and deleted_at is null;
  select * into t from members where id = p_to and deleted_at is null;
  if f.id is null or t.id is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(f.studio_id), false) then
    raise exception 'only owners and managers move credit' using errcode = 'PT403';
  end if;
  if f.studio_id <> t.studio_id then
    raise exception 'Both members must be at the same studio.' using errcode = 'PT403';
  end if;
  if f.id = t.id then raise exception 'Choose a different member.' using errcode = 'PT400'; end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'A reason is needed.' using errcode = 'PT400';
  end if;
  if coalesce(p_amount, 0) <= 0 then raise exception 'An amount is needed.' using errcode = 'PT400'; end if;
  select currency into v_ccy from studios where id = f.studio_id;
  v_avail := reservation_credit_available(f.studio_id, f.id);
  if v_avail < p_amount then
    raise exception '% has only % credit.', f.first_name, fmt_money(v_avail, v_ccy) using errcode = 'PT409';
  end if;

  v_pieces := credit_take_run(f.id, p_amount, v_tid, 'transfer to ' || coalesce(t.first_name, 'another member'));
  for pc in select * from jsonb_array_elements(v_pieces) loop
    insert into member_credits (studio_id, member_id, amount_cents, currency, reason,
                                source_credit_id, transfer_id, note, created_by)
    values (t.studio_id, t.id, (pc->>'amount_cents')::int, pc->>'currency', pc->>'reason',
            (pc->>'credit_id')::uuid, v_tid, btrim(p_reason), auth.uid())
    returning id into v_new;
    v_new_ids := v_new_ids || v_new;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (f.studio_id, auth.uid(), 'member.credit_transferred_out', 'members', f.id,
          jsonb_build_object('amount_cents', p_amount, 'credits', v_pieces),
          jsonb_build_object('transfer_id', v_tid, 'amount_cents', p_amount, 'reason', btrim(p_reason),
                             'to_member_id', t.id, 'to_first', t.first_name, 'to_credit_ids', to_jsonb(v_new_ids))),
         (t.studio_id, auth.uid(), 'member.credit_transferred_in', 'members', t.id, null,
          jsonb_build_object('transfer_id', v_tid, 'amount_cents', p_amount, 'reason', btrim(p_reason),
                             'from_member_id', f.id, 'from_first', f.first_name, 'credit_ids', to_jsonb(v_new_ids),
                             'from_credit_ids', (select jsonb_agg(x->'credit_id') from jsonb_array_elements(v_pieces) x)));

  perform queue_notification(f.studio_id, f.id, 'credit_transferred_out',
    jsonb_build_object('first_name', coalesce(nullif(f.preferred_name, ''), f.first_name, 'there'),
      'amount', fmt_money(p_amount, v_ccy), 'name', coalesce(nullif(t.preferred_name, ''), t.first_name, 'a friend'),
      'balance', fmt_money(reservation_credit_available(f.studio_id, f.id), v_ccy),
      'studio_name', (select name from studios where id = f.studio_id)),
    'credit_transferred_out:' || v_tid::text);
  perform queue_notification(t.studio_id, t.id, 'credit_transferred_in',
    jsonb_build_object('first_name', coalesce(nullif(t.preferred_name, ''), t.first_name, 'there'),
      'amount', fmt_money(p_amount, v_ccy), 'name', coalesce(nullif(f.preferred_name, ''), f.first_name, 'A friend'),
      'balance', fmt_money(reservation_credit_available(t.studio_id, t.id), v_ccy),
      'book_url', member_portal_url(t.studio_id, '/book'),
      'studio_name', (select name from studios where id = t.studio_id)),
    'credit_transferred_in:' || v_tid::text);

  return jsonb_build_object('ok', true, 'transfer_id', v_tid, 'amount_cents', p_amount);
end $$;
revoke execute on function credit_transfer(uuid, uuid, integer, text) from public, anon;
grant  execute on function credit_transfer(uuid, uuid, integer, text) to authenticated, service_role;

-- ===========================================================================
-- credit_add (manager-up): studio credit, used like reservation credit.
-- ===========================================================================
create or replace function credit_add(p_member_id uuid, p_amount int, p_reason text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m members%rowtype; v_ccy text; v_id uuid; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  select * into m from members where id = p_member_id and deleted_at is null;
  if m.id is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(m.studio_id), false) then
    raise exception 'only owners and managers add credit' using errcode = 'PT403';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'A reason is needed.' using errcode = 'PT400';
  end if;
  if coalesce(p_amount, 0) <= 0 then raise exception 'An amount is needed.' using errcode = 'PT400'; end if;
  select currency into v_ccy from studios where id = m.studio_id;
  insert into member_credits (studio_id, member_id, amount_cents, currency, reason, note, created_by)
  values (m.studio_id, m.id, p_amount, v_ccy, 'studio_credit', btrim(p_reason), auth.uid())
  returning id into v_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (m.studio_id, auth.uid(), 'member.credit_added', 'members', m.id,
          jsonb_build_object('credit_id', v_id, 'amount_cents', p_amount, 'reason', btrim(p_reason), 'note', v_note));
  perform queue_notification(m.studio_id, m.id, 'credit_added',
    jsonb_build_object('first_name', coalesce(nullif(m.preferred_name, ''), m.first_name, 'there'),
      'amount', fmt_money(p_amount, v_ccy),
      'note_line', coalesce(v_note, ''),
      'note_html', case when v_note is null then '' else
        '<p>' || replace(replace(replace(v_note, '&', '&amp;'), '<', '&lt;'), '>', '&gt;') || '</p>' end,
      'balance', fmt_money(reservation_credit_available(m.studio_id, m.id), v_ccy),
      'book_url', member_portal_url(m.studio_id, '/book'),
      'studio_name', (select name from studios where id = m.studio_id)),
    'credit_added:' || v_id::text);
  return jsonb_build_object('ok', true, 'credit_id', v_id);
end $$;
revoke execute on function credit_add(uuid, integer, text, text) from public, anon;
grant  execute on function credit_add(uuid, integer, text, text) to authenticated, service_role;

-- ===========================================================================
-- credit_remove (manager-up): voids unused credit only, for mistakes. No email.
-- ===========================================================================
create or replace function credit_remove(p_member_id uuid, p_amount int, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m members%rowtype; v_ccy text; v_avail int; v_tid uuid := gen_random_uuid(); v_pieces jsonb;
begin
  select * into m from members where id = p_member_id and deleted_at is null;
  if m.id is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(m.studio_id), false) then
    raise exception 'only owners and managers remove credit' using errcode = 'PT403';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'A reason is needed.' using errcode = 'PT400';
  end if;
  if coalesce(p_amount, 0) <= 0 then raise exception 'An amount is needed.' using errcode = 'PT400'; end if;
  select currency into v_ccy from studios where id = m.studio_id;
  v_avail := reservation_credit_available(m.studio_id, m.id);
  if v_avail < p_amount then
    raise exception '% has only % unused credit.', m.first_name, fmt_money(v_avail, v_ccy) using errcode = 'PT409';
  end if;
  v_pieces := credit_take_run(m.id, p_amount, v_tid, 'removed: ' || btrim(p_reason));
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (m.studio_id, auth.uid(), 'member.credit_removed', 'members', m.id,
          jsonb_build_object('credits', v_pieces),
          jsonb_build_object('transfer_id', v_tid, 'amount_cents', p_amount, 'reason', btrim(p_reason)));
  return jsonb_build_object('ok', true, 'amount_cents', p_amount);
end $$;
revoke execute on function credit_remove(uuid, integer, text) from public, anon;
grant  execute on function credit_remove(uuid, integer, text) to authenticated, service_role;

-- ===========================================================================
-- desk_member_credit: a member's unused credit, for the instructor desk sale in
-- a class they teach today (instructor_scope), or desk-up. The member must hold
-- a seat in that class. Nothing else about the credit is returned.
-- ===========================================================================
create or replace function desk_member_credit(p_occurrence uuid, p_member uuid)
returns int language plpgsql stable security definer set search_path = public as $$
declare v_scope text; v_studio uuid;
begin
  v_scope := instructor_scope(p_occurrence);
  if v_scope is not null then raise exception '%', v_scope using errcode = 'PT403'; end if;
  select studio_id into v_studio from class_occurrences where id = p_occurrence;
  if not exists (select 1 from bookings where occurrence_id = p_occurrence and member_id = p_member
                  and status in ('booked','attended','pending_payment')) then
    return 0;
  end if;
  return reservation_credit_available(v_studio, p_member);
end $$;
revoke execute on function desk_member_credit(uuid, uuid) from public, anon;
grant  execute on function desk_member_credit(uuid, uuid) to authenticated, service_role;

-- ---- record_manual_payment_run: re-issued (20260833770000:108), + p_credit_cents ----
drop function if exists record_manual_payment_run(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text);
CREATE FUNCTION public.record_manual_payment_run(p_studio_id uuid, p_member_id uuid, p_kind text, p_amount_cents integer, p_method text, p_plan_id uuid DEFAULT NULL::uuid, p_booking_id uuid DEFAULT NULL::uuid, p_currency character DEFAULT NULL::bpchar, p_method_note text DEFAULT NULL::text, p_reference text DEFAULT NULL::text, p_paid_at timestamp with time zone DEFAULT now(), p_description text DEFAULT NULL::text, p_code text DEFAULT NULL::text, p_credit_cents integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_currency char(3);
  v_ms       uuid;
  v_payment  uuid;
  v_confirmed boolean := false;
  v_plan_name text;
  v_renewing uuid;
  v_renewal  jsonb;
  v_is_group boolean := false;
  v_group_purchase uuid;
  v_pr jsonb; v_list int; v_promo uuid; v_disc int;
  v_code jsonb; v_use uuid; v_amount int := p_amount_cents; v_email text;
  -- Decision 121: credit used on this sale, the price it came off, and whether
  -- credit covered all of it.
  v_credit int := coalesce(p_credit_cents, 0); v_price int; v_full boolean := false;
  v_used int; v_avail int;
begin
  if studio_is_locked(p_studio_id) then
    raise exception 'this studio''s Studiior subscription is not active'
      using errcode = 'PT402',
            hint = 'Reactivate it from Billing. Nothing has been deleted.';
  end if;

  if p_amount_cents is null or p_amount_cents < 0 then
    raise exception 'an amount is needed' using errcode = 'PT400';
  end if;
  if not exists (select 1 from members where id = p_member_id and studio_id = p_studio_id) then
    raise exception 'that member does not belong to this studio' using errcode = 'PT403';
  end if;

  select coalesce(p_currency, s.currency) into v_currency
    from studios s where s.id = p_studio_id;

  -- Decision 120: a code at the desk, checked before anything is written. A
  -- valid code sets the amount to the code price (or the sale price if lower).
  if nullif(btrim(coalesce(p_code, '')), '') is not null then
    if p_kind <> 'plan' or p_plan_id is null then
      raise exception 'That code doesn''t apply to this plan.' using errcode = 'PT460';
    end if;
    select email into v_email from members where id = p_member_id;
    v_code := discount_code_price_run(p_plan_id, p_code, p_member_id, v_email, now());
    if not coalesce((v_code ->> 'code_ok')::boolean, false) then
      raise exception '%', v_code ->> 'code_message' using errcode = 'PT460';
    end if;
    v_amount := (v_code ->> 'price_cents')::int;
  end if;

  -- Decision 121: credit comes off after the sale or code price. With a code the
  -- price is the code price and the rest is collected; otherwise the amount
  -- typed is what was collected and the price is that plus the credit.
  if v_credit < 0 then
    raise exception 'the credit cannot be negative' using errcode = 'PT400';
  end if;
  if v_code is not null then
    v_price := v_amount;
    v_amount := v_price - v_credit;
  else
    v_price := v_amount + v_credit;
  end if;
  if v_credit > 0 then
    if v_amount < 0 then
      raise exception 'The credit is more than the price.' using errcode = 'PT400';
    end if;
    v_avail := reservation_credit_available(p_studio_id, p_member_id);
    if v_avail < v_credit then
      raise exception 'They have only % credit.', fmt_money(v_avail, v_currency) using errcode = 'PT409';
    end if;
    v_full := v_amount = 0;
  end if;

  if p_kind = 'plan' then
    if p_plan_id is null then
      raise exception 'which plan?' using errcode = 'PT400';
    end if;
    select ms.id into v_renewing
      from memberships ms
      join membership_plans pl on pl.id = ms.plan_id
     where ms.studio_id = p_studio_id and ms.member_id = p_member_id
       and ms.plan_id = p_plan_id
       and pl.type = 'recurring'
       and ms.status in ('active', 'past_due')
     order by ms.current_period_end desc nulls last
     limit 1;

    if v_renewing is not null then
      v_ms := v_renewing;
      -- The UNGUARDED twin: record_manual_payment_run is also reached from the
      -- instructor desk (sell_plan_at_desk), where the caller is not desk/service
      -- and advance_membership_period's own guard would refuse. The desk/scope
      -- boundary is enforced by the caller (is_desk_up wrapper / instructor_scope).
      v_renewal := advance_membership_period_run(v_renewing);
    else
      -- Decision 24 (a): a new sale of a sold-out plan is refused.
      if plan_sold_out_run(p_plan_id) then
        raise exception 'This plan is sold out.' using errcode = 'PT410';
      end if;
      v_ms := activate_purchase(p_studio_id, p_member_id, p_plan_id,
                                v_price, v_currency);
    end if;
    select name, type = 'group' into v_plan_name, v_is_group
      from membership_plans where id = p_plan_id;
    if v_is_group then v_group_purchase := v_ms; v_ms := null; end if;

  elsif p_kind = 'dropin' then
    if p_booking_id is null then
      raise exception 'which booking?' using errcode = 'PT400';
    end if;
    v_confirmed := confirm_dropin_payment(p_studio_id, p_booking_id);
  end if;

  -- Decision 117: the promotion is recorded only when the amount IS the sale
  -- price; any other typed amount is a manual price, recorded as typed.
  if coalesce((v_code ->> 'code_applied')::boolean, false) then
    v_list := (v_code ->> 'list_cents')::int;
    v_disc := (v_code ->> 'discount_cents')::int;
    v_use := discount_code_hold_run(p_studio_id, (v_code ->> 'code_id')::uuid, (v_code ->> 'batch_id')::uuid,
               p_member_id, v_email, p_plan_id, null, v_list, v_disc);
    if v_ms is not null and v_renewing is null then
      update memberships ms set price_cents = v_list
        from membership_plans pl
       where ms.id = v_ms and pl.id = ms.plan_id and pl.type = 'recurring';
    end if;
  elsif p_kind = 'plan' and p_plan_id is not null then
    v_pr := plan_price_now_run(p_plan_id, now());
    if nullif(v_pr ->> 'promotion_id', '') is not null
       and v_price = (v_pr ->> 'price_cents')::int then
      v_promo := (v_pr ->> 'promotion_id')::uuid;
      v_list  := (v_pr ->> 'list_cents')::int;
      v_disc  := (v_pr ->> 'discount_cents')::int;
      -- Decision 117(a): a new recurring membership sold on sale keeps the
      -- list price as its rate (a renewal never changes the rate).
      if v_ms is not null and v_renewing is null then
        update memberships ms set price_cents = v_list
          from membership_plans pl
         where ms.id = v_ms and pl.id = ms.plan_id and pl.type = 'recurring';
      end if;
    end if;
  end if;

  insert into payments (
    studio_id, member_id, membership_id, group_purchase_id, booking_id, amount_cents, currency,
    status, provider, method, method_note, reference, description,
    paid_at, recorded_by, list_price_cents, promotion_id, discount_cents, discount_code_use_id,
    credit_applied_cents, source
  ) values (
    p_studio_id, p_member_id, v_ms, v_group_purchase, p_booking_id,
    case when v_full then v_credit else v_amount end, v_currency,
    'succeeded', 'manual', case when v_full then null else p_method end, p_method_note, p_reference,
    coalesce(p_description,
             case p_kind when 'plan' then v_plan_name
                         when 'dropin' then 'Drop-in class'
                         else 'Payment' end),
    coalesce(p_paid_at, now()), auth.uid(), v_list, v_promo, v_disc, v_use,
    v_credit, case when v_full then 'credit' end
  ) returning id into v_payment;

  -- Decision 121: the credit is spent through the one consume path.
  if v_credit > 0 then
    v_used := consume_reservation_credit(p_studio_id, p_member_id, v_credit);
    if v_used <> v_credit then
      raise exception 'their credit changed, try again' using errcode = 'PT409';
    end if;
  end if;

  -- Decision 121: one plan_purchased email for a plan sold to a member with an account.
  if p_kind = 'plan' and v_ms is not null then
    perform queue_plan_purchased_run(v_payment, v_renewing is not null);
  end if;

  return jsonb_build_object(
    'payment_id', v_payment,
    'membership_id', v_ms,
    'group_purchase_id', v_group_purchase,
    'booking_confirmed', v_confirmed,
    'renewed', v_renewal,
    'credit_cents', v_credit
  );
end $function$;

revoke execute on function record_manual_payment_run(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text, integer) from public, anon, authenticated;
grant  execute on function record_manual_payment_run(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text, integer) to service_role;

-- ---- record_manual_payment: re-issued (20260833730000:1006), + p_credit_cents ----
drop function if exists record_manual_payment(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text);
CREATE FUNCTION public.record_manual_payment(p_studio_id uuid, p_member_id uuid, p_kind text, p_amount_cents integer, p_method text, p_plan_id uuid DEFAULT NULL::uuid, p_booking_id uuid DEFAULT NULL::uuid, p_currency character DEFAULT NULL::bpchar, p_method_note text DEFAULT NULL::text, p_reference text DEFAULT NULL::text, p_paid_at timestamp with time zone DEFAULT now(), p_description text DEFAULT NULL::text, p_code text DEFAULT NULL::text, p_credit_cents integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not is_desk_up(p_studio_id) then
    raise exception 'only staff can record a payment' using errcode = 'PT403';
  end if;
  return record_manual_payment_run(p_studio_id, p_member_id, p_kind, p_amount_cents, p_method,
    p_plan_id, p_booking_id, p_currency, p_method_note, p_reference, p_paid_at, p_description, p_code, p_credit_cents);
end $function$;

revoke execute on function record_manual_payment(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text, integer) from public, anon;
grant  execute on function record_manual_payment(uuid, uuid, text, integer, text, uuid, uuid, bpchar, text, text, timestamptz, text, text, integer) to authenticated, service_role;

-- ---- sell_plan_at_desk: re-issued (20260833730000:1024), + p_credit_cents ----
drop function if exists sell_plan_at_desk(uuid, uuid, uuid, text, text, boolean, text);
CREATE FUNCTION public.sell_plan_at_desk(p_occurrence uuid, p_member uuid, p_plan uuid, p_method text, p_reference text, p_use_for_today boolean, p_code text DEFAULT NULL::text, p_credit_cents integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_scope text; v_occ class_occurrences%rowtype; mp membership_plans%rowtype;
        v_res jsonb; v_ms uuid; v_seat bookings%rowtype;
        v_price int; v_credit int := coalesce(p_credit_cents, 0);
begin
  v_scope := instructor_scope(p_occurrence);
  if v_scope is not null then return jsonb_build_object('ok', false, 'reason', v_scope); end if;
  select * into v_occ from class_occurrences where id = p_occurrence;

  if p_method not in ('gcash','cash','card_terminal') then
    return jsonb_build_object('ok', false, 'reason', 'unknown payment method');
  end if;
  if not exists (select 1 from bookings where occurrence_id = p_occurrence and member_id = p_member
                  and status in ('booked','attended','pending_payment')) then
    return jsonb_build_object('ok', false, 'reason', 'member already has a seat in this class' );
  end if;
  select * into mp from membership_plans
   where id = p_plan and studio_id = v_occ.studio_id and status = 'active' and visibility = 'public';
  if not found then return jsonb_build_object('ok', false, 'reason', 'plan not for sale here'); end if;

  -- Decision 121: credit comes off the sale price; the rest is collected.
  v_price := (plan_price_now_run(p_plan, now()) ->> 'price_cents')::int;
  if v_credit < 0 or (v_credit > v_price and nullif(btrim(coalesce(p_code, '')), '') is null) then
    return jsonb_build_object('ok', false, 'reason', 'The credit is more than the price.');
  end if;
  v_res := record_manual_payment_run(v_occ.studio_id, p_member, 'plan',
             v_price - v_credit, p_method,
             p_plan, null, null, null, nullif(btrim(coalesce(p_reference,'')), ''),
             now(), null, p_code, v_credit);
  v_ms := nullif(v_res ->> 'membership_id', '')::uuid;

  -- Use it for today: pay the member's unpaid drop-in in THIS class from the new
  -- plan (Decision 73b apply-on-activation), so its due becomes zero.
  if p_use_for_today and v_ms is not null then
    select * into v_seat from bookings
     where occurrence_id = p_occurrence and member_id = p_member and payment_source = 'drop_in'
       and status in ('booked','attended')
       and not exists (select 1 from payments p where p.booking_id = bookings.id and p.status in ('succeeded','partially_refunded'))
     limit 1;
    if found then perform apply_plan_to_unpaid(v_occ.studio_id, p_member, v_ms); end if;
  end if;

  return jsonb_build_object('ok', true, 'membership_id', v_ms, 'payment_id', v_res ->> 'payment_id',
    'renewed', v_res -> 'renewed', 'credit_cents', v_credit);
end $function$;

revoke execute on function sell_plan_at_desk(uuid, uuid, uuid, text, text, boolean, text, integer) from public, anon;
grant  execute on function sell_plan_at_desk(uuid, uuid, uuid, text, text, boolean, text, integer) to authenticated, service_role;

-- ---- record_desk_dropin_paid: re-issued (20260832970000:707), + p_credit_cents ----
drop function if exists record_desk_dropin_paid(uuid, text, integer, text);
CREATE FUNCTION public.record_desk_dropin_paid(p_booking uuid, p_method text, p_amount_cents integer, p_reference text, p_credit_cents integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_b bookings%rowtype; v_scope text; v_res jsonb;
begin
  select * into v_b from bookings where id = p_booking;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no such booking'); end if;
  v_scope := instructor_scope(v_b.occurrence_id);
  if v_scope is not null then return jsonb_build_object('ok', false, 'reason', v_scope); end if;

  if p_method not in ('gcash','cash','card_terminal') then
    return jsonb_build_object('ok', false, 'reason', 'unknown payment method');
  end if;
  if v_b.payment_source <> 'drop_in'
     or exists (select 1 from payments p where p.booking_id = v_b.id and p.status in ('succeeded','partially_refunded')) then
    return jsonb_build_object('ok', false, 'reason', 'payment already recorded');
  end if;

  v_res := record_manual_payment_run(v_b.studio_id, v_b.member_id, 'dropin', p_amount_cents, p_method,
             null, v_b.id, null, null, nullif(btrim(coalesce(p_reference,'')), ''),
             now(), null, null, p_credit_cents);
  return jsonb_build_object('ok', true, 'payment_id', v_res ->> 'payment_id');
end $function$;

revoke execute on function record_desk_dropin_paid(uuid, text, integer, text, integer) from public, anon;
grant  execute on function record_desk_dropin_paid(uuid, text, integer, text, integer) to authenticated, service_role;

-- ---- staff_book_member: re-issued (20260833760000:804), passes the drop-in credit ----
CREATE OR REPLACE FUNCTION public.staff_book_member(p_member_id uuid, p_occurrence_id uuid, p_source jsonb, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_occ    class_occurrences%rowtype;
  v_set    studio_settings%rowtype;
  v_member members%rowtype;
  v_mgr    boolean;
  v_kind   text;
  v_res    book_class_result;
  v_booking uuid;
  v_conv   jsonb;
  v_pay    jsonb;
  v_staff_first text;
  v_cap    int;
  v_unpaid int;
  v_label  text;
  v_late   boolean;
  v_method text;
  v_tz     text;
  v_fmt    text;
  v_fee    int;
  v_waive  boolean;
  v_deadline timestamptz;
  v_choice text;
  v_fnote  text;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  -- Decision 100 amendment (b): desk-up adds any member; the class's own
  -- instructor may add a member to THAT class only.
  if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
          or coalesce(is_this_instructor(v_occ.instructor_id), false)) then
    raise exception 'only the desk and up, or the class instructor, book for a member' using errcode = 'PT403';
  end if;
  select * into v_member from members where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  if not found then raise exception 'no such member' using errcode = 'PT404'; end if;
  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  v_mgr := coalesce(is_manager_up(v_occ.studio_id), false) or is_service_context();
  v_staff_first := coalesce(
    nullif(split_part((select full_name from profiles where id = auth.uid()), ' ', 1), ''),
    'the studio');
  v_kind := p_source ->> 'kind';
  v_label := p_source ->> 'kind';

  -- Decision 100 amendment (b): a late add books into a class that has
  -- started; after it ends the roster offers no add.
  select timezone into v_tz from studios where id = v_occ.studio_id;
  v_fmt  := v_set.time_format;
  v_late := now() >= v_occ.starts_at;
  if v_late and now() >= v_occ.ends_at then
    return jsonb_build_object('ok', false, 'reason', 'class_ended', 'member_first', v_member.first_name);
  end if;
  v_method := case when coalesce(is_this_instructor(v_occ.instructor_id), false)
                     and not coalesce(is_desk_up(v_occ.studio_id), false)
                   then 'instructor' else 'staff' end;
  if v_late then perform set_config('studiior.late_add', '1', true); end if;

  -- Decision 103 (k): the fee choice for a free first class, read from the
  -- sheet ('due' or 'waive', and a note). A late add keeps Decision 100 (b):
  -- staff default waive, the class's instructor is always due.
  v_choice := nullif(p_source ->> 'fee_choice', '');
  v_fnote  := nullif(btrim(coalesce(p_source ->> 'fee_note', '')), '');
  if v_late and v_choice is null then
    v_choice := case when coalesce((p_source ->> 'waive_fee')::boolean, true) then 'waive' else 'due' end;
  end if;
  if v_method = 'instructor' and v_choice is not null then v_choice := 'due'; end if;
  -- Refuse before any write (the override path books a drop-in first).
  if v_kind in ('free_first','free_first_override')
     and coalesce(v_set.free_first_reservation_fee_cents, 0) > 0
     and v_set.free_first_reservation_from is not null
     and (v_occ.starts_at at time zone v_tz)::date >= v_set.free_first_reservation_from
     and v_member.reservation_fee_waived_at is null
     and coalesce(v_choice, '') not in ('due', 'waive', 'studio') then
    return jsonb_build_object('ok', false, 'reason', 'fee_choice_required', 'member_first', v_member.first_name);
  end if;

  if v_kind in ('free_first_override','complimentary') and not v_mgr then
    raise exception 'only owners and managers do this' using errcode = 'PT403';
  end if;

  if v_kind = 'plan' then
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null,
                        (p_source ->> 'membership_id')::uuid);
    v_label := 'a plan';

  elsif v_kind = 'free_first' then
    -- Decision 30(e): a manager may allow this one free class on a flex class.
    if coalesce((p_source ->> 'allow_free_on_flex')::boolean, false) then
      if not v_mgr then
        raise exception 'only owners and managers do this' using errcode = 'PT403';
      end if;
      perform set_config('studiior.free_on_flex', '1', true);
    end if;
    v_conv := book_first_free(p_occurrence_id, p_member_id, v_choice, v_fnote);
    if not (v_conv ->> 'ok')::boolean then
      return jsonb_build_object('ok', false, 'reason', v_conv ->> 'reason', 'member_first', v_member.first_name);
    end if;
    v_booking := (v_conv ->> 'booking_id')::uuid;
    if coalesce((p_source ->> 'allow_free_on_flex')::boolean, false) then
      insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
      values (v_occ.studio_id, auth.uid(), 'booking.free_on_flex', 'bookings', v_booking,
              jsonb_build_object('occurrence_id', v_occ.id));
    end if;
    v_label := 'a free first class';

  elsif v_kind = 'free_first_override' then
    -- Book a drop-in, then convert it (overrides the eligibility refusal).
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null, null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    if v_res.payment_source is distinct from 'drop_in' then
      return jsonb_build_object('ok', false, 'reason', 'plan_not_covering', 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_conv := convert_booking_to_free_first(v_booking, v_choice, v_fnote);
    if not (v_conv ->> 'ok')::boolean then
      return jsonb_build_object('ok', false, 'reason', v_conv ->> 'reason', 'member_first', v_member.first_name);
    end if;
    v_label := 'a free first class (override)';

  elsif v_kind = 'drop_in_paid' then
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null, null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_pay := record_desk_dropin_paid(v_booking, coalesce(p_source ->> 'method','cash'),
               (p_source ->> 'amount_cents')::int, nullif(p_source ->> 'reference',''),
               nullif(p_source ->> 'credit_cents','')::int);
    if not coalesce((v_pay ->> 'ok')::boolean, true) then
      return jsonb_build_object('ok', false, 'reason', v_pay ->> 'reason', 'member_first', v_member.first_name);
    end if;
    v_label := 'a drop-in, paid at the studio';

  elsif v_kind = 'drop_in_later' then
    -- Enforce the unpaid cap here, because a desk booking bypasses book_class's.
    v_cap := v_set.max_unpaid_bookings;
    select count(*) into v_unpaid from bookings b
     where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
       and b.payment_source = 'drop_in' and b.status in ('booked','pending_payment')
       and not exists (select 1 from payments p where p.booking_id = b.id
                         and p.status in ('succeeded','partially_refunded'));
    if v_cap is not null and v_unpaid >= v_cap then
      return jsonb_build_object('ok', false, 'reason', 'pay_first', 'member_first', v_member.first_name);
    end if;
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk', null, null, null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_label := 'a drop-in, pay later';

  elsif v_kind = 'complimentary' then
    v_res := book_class(p_occurrence_id, p_member_id, 'front_desk',
                        coalesce(nullif(btrim(coalesce(p_note,'')), ''), 'staff_comp'), 'comp', null);
    if v_res.failure_reason is not null then
      return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
    end if;
    v_booking := v_res.booking_id;
    v_label := 'a complimentary seat';

  else
    raise exception 'unknown booking source' using errcode = 'PT400';
  end if;

  -- The plan / drop-in / comp paths return through v_res; carry its refusal.
  if v_kind in ('plan') and v_res.failure_reason is not null then
    return jsonb_build_object('ok', false, 'reason', v_res.failure_reason, 'member_first', v_member.first_name);
  end if;
  if v_kind = 'plan' then v_booking := v_res.booking_id; end if;

  -- Decision 100 amendment (b): a late add is marked attended at once. The
  -- reservation fee choice is applied inside book_first_free /
  -- convert_booking_to_free_first (Decision 103 (k)).
  if v_late and v_booking is not null then
    perform record_check_in(v_booking, v_method);
  end if;

  -- The attribution: one audit row (booking.late_add for a late add, else
  -- booking.booked_by_staff, read back by member_activity's Journey arm).
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (v_occ.studio_id, auth.uid(),
            case when v_late then 'booking.late_add' else 'booking.booked_by_staff' end,
            'members', p_member_id,
            jsonb_build_object('staff_first', v_staff_first, 'source', v_label,
                               'occurrence_id', p_occurrence_id, 'booking_id', v_booking,
                               'late', coalesce(v_late, false), 'method', v_method,
                               'note', nullif(btrim(coalesce(p_note,'')), '')));

  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'source', v_label,
                            'late', coalesce(v_late, false), 'member_first', v_member.first_name);
end $function$;


-- ---- xendit_activate_success_internal: re-issued (20260833730000:1071), credit on the payment + plan_purchased ----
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
      select m.id into v_guest from members m
        join auth.users u on u.id = m.user_id
       where m.studio_id = p.studio_id and m.deleted_at is null
         and u.email_confirmed_at is not null
         and lower(u.email) = lower(p.buyer_email)
       order by m.created_at limit 1;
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
        perform queue_notification(p.studio_id, null, 'plan_waiting_claim',
          plan_guest_email_payload(p.id), 'plan_waiting_claim:' || p.id::text);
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


-- ---- member_wallet: re-issued (20260833430000:788), + credit used per payment ----
CREATE OR REPLACE FUNCTION public.member_wallet(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_member   members%rowtype;
  v_dropin   int;
  v_ccy      text;
  v_payments jsonb;
  v_online   jsonb;
  v_desk     jsonb;
  v_credits  jsonb;
begin
  select * into v_member from members
   where user_id = auth.uid() and studio_id = p_studio_id and deleted_at is null;
  if not found then
    raise exception 'not a member of this studio' using errcode = 'PT403';
  end if;

  select currency into v_ccy from studios where id = p_studio_id;

  select price_cents into v_dropin
    from membership_plans
   where studio_id = p_studio_id and type = 'drop_in'
     and visibility = 'public' and status = 'active'
   order by price_cents asc
   limit 1;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id,
      'amount_cents', p.amount_cents,
      'currency', p.currency,
      'status', p.status::text,
      'refunded_cents', coalesce(p.refunded_cents, 0),
      'refunded_at', p.refunded_at,
      'provider', p.provider::text,
      'method', p.method,
      'card_brand', p.card_brand,
      'card_last4', p.card_last4,
      'invoice_no', p.invoice_no,
      'received_by', p.received_by,
      'kind', p.kind,
      'credit_applied_cents', coalesce(p.credit_applied_cents, 0),
      'source', p.source,
      'discount_cents', coalesce(p.discount_cents, 0),
      'at', coalesce(p.paid_at, p.created_at),
      'item', case when p.kind = 'reservation_fee' then 'Reservation fee'
                   else coalesce(mp.name, prod.name, coalesce(occ.name, ct.name), gpl.name,
                                 nullif(p.description, ''), 'Payment') end
    ) order by coalesce(p.paid_at, p.created_at) desc), '[]'::jsonb)
  into v_payments
    from payments p
    left join memberships ms       on ms.id   = p.membership_id
    left join membership_plans mp  on mp.id   = ms.plan_id
    left join product_orders po    on po.id   = p.product_order_id
    left join products prod        on prod.id = po.product_id
    left join bookings b           on b.id    = p.booking_id
    left join class_occurrences occ on occ.id = b.occurrence_id
    left join class_types ct       on ct.id   = occ.class_type_id
    left join group_purchases gp   on gp.id   = p.group_purchase_id
    left join membership_plans gpl on gpl.id  = gp.plan_id
   where p.member_id = v_member.id
     and (p.status = 'succeeded' or coalesce(p.refunded_cents, 0) > 0);

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', xp.id,
      'amount_cents', xp.amount_cents,
      'currency', xp.currency,
      'status', xp.status,
      'at', xp.created_at,
      'item', coalesce(mp.name, prod.name, 'Payment')
    ) order by xp.created_at desc), '[]'::jsonb)
  into v_online
    from xendit_purchases xp
    left join membership_plans mp on mp.id   = xp.plan_id
    left join product_orders po   on po.id   = xp.product_order_id
    left join products prod       on prod.id = po.product_id
   where xp.member_id = v_member.id
     and xp.status is distinct from 'succeeded'
     and xp.booking_id is null;

  select coalesce(jsonb_agg(jsonb_build_object(
      'booking_id', b.id,
      'occurrence_id', occ.id,
      'item', coalesce(occ.name, ct.name),
      'starts_at', occ.starts_at,
      'due_cents', v_dropin,
      'currency', v_ccy
    ) order by occ.starts_at asc), '[]'::jsonb)
  into v_desk
    from bookings b
    join class_occurrences occ on occ.id = b.occurrence_id
    left join class_types ct   on ct.id  = occ.class_type_id
   where b.member_id = v_member.id
     and b.payment_source = 'drop_in'
     and b.status in ('booked', 'pending_payment')
     and occ.starts_at > now()
     and not exists (
       select 1 from payments pay
        where pay.booking_id = b.id
          and pay.status in ('succeeded', 'partially_refunded'));

  -- Decision 103: unused reservation credits.
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', mc.id,
      'amount_cents', mc.amount_cents - mc.used_cents,
      'currency', mc.currency,
      'at', mc.created_at
    ) order by mc.created_at asc), '[]'::jsonb)
  into v_credits
    from member_credits mc
   where mc.member_id = v_member.id and mc.studio_id = p_studio_id
     and mc.voided_at is null and mc.amount_cents > mc.used_cents;

  return jsonb_build_object('payments', v_payments, 'online', v_online,
                            'desk', v_desk, 'credits', v_credits);
end $function$;


-- ---- sales_totals: re-issued (20260833730000:1642), + credit_used ----
CREATE OR REPLACE FUNCTION public.sales_totals(p_studio_id uuid, p_from date, p_to date, p_plan_id uuid DEFAULT NULL::uuid, p_status text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_currency char(3); v_count int; v_gross bigint; v_refunded bigint; v_studio_total bigint;
  v_f0 timestamptz; v_t1 timestamptz; v_resv_count int; v_resv_total bigint;
  v_ref_count int; v_ref_total bigint;
  v_gift_count int; v_gift_total bigint; v_redeem_count int; v_redeem_total bigint;
  v_priv_count int; v_priv_total bigint; v_priv_coach bigint;
  v_disc_count int; v_disc_total bigint;
  v_code_count int; v_code_total bigint;
  v_credit_count int; v_credit_total bigint;
begin
  if not (is_manager_up(p_studio_id) or is_service_context()) then
    raise exception 'sales are for owners and managers' using errcode = 'PT403';
  end if;
  select currency into v_currency from studios s where s.id = p_studio_id;
  select day_start into v_f0 from studio_day_bounds(p_studio_id, p_from);
  select day_start into v_t1 from studio_day_bounds(p_studio_id, p_to + 1);

  select count(*) into v_count
    from sales_history(p_studio_id, p_from, p_to, p_plan_id, p_status);

  select coalesce(sum(p.amount_cents), 0)::bigint,
         coalesce(sum(p.refunded_cents), 0)::bigint
    into v_gross, v_refunded
    from payments p
    left join memberships ms on ms.id = p.membership_id
   where p.studio_id = p_studio_id
     and p.status in ('succeeded', 'partially_refunded')
     and (p.membership_id is not null or p.product_order_id is not null)
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and (p_plan_id is null or ms.plan_id = p_plan_id);

  v_studio_total := studio_revenue_between(p_studio_id, v_f0, v_t1);

  select count(*), coalesce(sum(p.amount_cents - coalesce(p.refunded_cents, 0)), 0)::bigint
    into v_resv_count, v_resv_total
    from payments p
   where p.studio_id = p_studio_id and p.kind = 'reservation_fee'
     and coalesce(p.method, '') <> 'reservation_credit'
     and p.status in ('succeeded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1;

  select count(*), coalesce(sum(pr.amount_cents), 0)::bigint
    into v_ref_count, v_ref_total
    from payment_refunds pr
   where pr.studio_id = p_studio_id and pr.status = 'succeeded'
     and coalesce(pr.settled_at, pr.created_at) >= v_f0
     and coalesce(pr.settled_at, pr.created_at) <  v_t1;

  -- Decision 110: gift cards sold (cash received), and gift credit redeemed
  -- (source credit, excluded from revenue — shown so the two can be reconciled).
  select count(*), coalesce(sum(p.amount_cents - coalesce(p.refunded_cents, 0)), 0)::bigint
    into v_gift_count, v_gift_total
    from payments p
   where p.studio_id = p_studio_id and p.gift_card_id is not null
     and coalesce(p.source, '') <> 'credit'
     and p.status in ('succeeded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1;

  select count(*), coalesce(sum(p.amount_cents), 0)::bigint
    into v_redeem_count, v_redeem_total
    from payments p
   where p.studio_id = p_studio_id and coalesce(p.source, '') = 'credit'
     and p.status in ('succeeded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1;

  -- Decision 116: private sessions sold in the period (cash/card, not a credit
  -- rebook), the coach pay read from each session's pay record, and the VAT
  -- split (12 percent inclusive, the Decision 88c invoice arithmetic).
  select count(*), coalesce(sum(p.amount_cents - coalesce(p.refunded_cents, 0)), 0)::bigint,
         coalesce(sum(coalesce((select ipr.amount_cents from instructor_pay_records ipr
                                 where ipr.occurrence_id = b.occurrence_id and ipr.type = 'class'
                                 limit 1), 0)), 0)::bigint
    into v_priv_count, v_priv_total, v_priv_coach
    from payments p
    join bookings b on b.id = p.booking_id
   where p.studio_id = p_studio_id and p.kind = 'private'
     and coalesce(p.source, '') <> 'credit'
     and p.status in ('succeeded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1;

  -- Decision 117: discounts given on sales in the period.
  select count(*), coalesce(sum(p.discount_cents), 0)::bigint
    into v_disc_count, v_disc_total
    from payments p
    left join memberships ms on ms.id = p.membership_id
   where p.studio_id = p_studio_id and p.promotion_id is not null
     and p.status in ('succeeded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and (p_plan_id is null or ms.plan_id = p_plan_id);

  -- Decision 120: discount codes used on sales in the period.
  select count(*), coalesce(sum(p.discount_cents), 0)::bigint
    into v_code_count, v_code_total
    from payments p
    left join memberships ms on ms.id = p.membership_id
   where p.studio_id = p_studio_id and p.discount_code_use_id is not null
     and p.status in ('succeeded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and (p_plan_id is null or ms.plan_id = p_plan_id);

  -- Decision 121: member credit used on sales in the period.
  select count(*), coalesce(sum(p.credit_applied_cents), 0)::bigint
    into v_credit_count, v_credit_total
    from payments p
    left join memberships ms on ms.id = p.membership_id
   where p.studio_id = p_studio_id and coalesce(p.credit_applied_cents, 0) > 0
     and p.status in ('succeeded', 'partially_refunded')
     and coalesce(p.paid_at, p.created_at) >= v_f0
     and coalesce(p.paid_at, p.created_at) <  v_t1
     and (p_plan_id is null or ms.plan_id = p_plan_id);

  return jsonb_build_object(
    'credit_used', jsonb_build_object('count', v_credit_count, 'total_cents', v_credit_total),
    'codes', jsonb_build_object('count', v_code_count, 'total_cents', v_code_total),
    'discounts', jsonb_build_object('count', v_disc_count, 'total_cents', v_disc_total),
    'private', jsonb_build_object('count', v_priv_count, 'total_cents', v_priv_total,
      'after_vat_cents', round(v_priv_total / 1.12)::bigint,
      'vat_cents', v_priv_total - round(v_priv_total / 1.12)::bigint,
      'coach_pay_cents', v_priv_coach,
      'studio_keeps_cents', v_priv_total - v_priv_coach),
    'refunds', jsonb_build_object('count', v_ref_count, 'total_cents', v_ref_total),
    'reservation_fees', jsonb_build_object('count', v_resv_count, 'total_cents', v_resv_total),
    'gift_sold', jsonb_build_object('count', v_gift_count, 'total_cents', v_gift_total),
    'gift_redeemed', jsonb_build_object('count', v_redeem_count, 'total_cents', v_redeem_total),
    'count', v_count,
    'gross_cents', v_gross,
    'refunded_cents', v_refunded,
    'net_cents', v_gross - v_refunded,
    'studio_total_cents', v_studio_total,
    'currency', v_currency);
end $function$;


-- ---- member_activity: re-issued (20260833690000:939), + the credit arm ----
CREATE OR REPLACE FUNCTION public.member_activity(p_member_id uuid, p_from date, p_to date)
 RETURNS TABLE(at timestamp with time zone, kind text, title text, detail text, credit_delta integer, balance_after integer, amount_cents integer, currency text, occurrence_id uuid, booking_id uuid, membership_id uuid, plan_name text, due_cents integer, is_free_first boolean, occurrence_start timestamp with time zone, instructor_first text, credits_left_after integer, payment_method text, recorded_by_name text, plan_classes integer, plan_valid_to date, unused_credits integer, payment_source text, is_paid boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_studio uuid; v_is_staff boolean; v_owns boolean;
begin
  select studio_id into v_studio from members where id = p_member_id;
  if v_studio is null then raise exception 'no such member' using errcode = 'PT404'; end if;
  v_owns := exists (select 1 from members m where m.id = p_member_id and m.user_id = auth.uid());
  v_is_staff := coalesce(is_desk_up(v_studio), false) or is_service_context();
  if not (v_owns or v_is_staff) then
    raise exception 'that is not your statement' using errcode = 'PT403';
  end if;

  return query
  with led as (
    select cl.id, cl.delta, cl.reason::text as reason, cl.booking_id, cl.membership_id,
           cl.created_at,
           (sum(cl.delta) over (order by cl.created_at, cl.id))::int as bal,
           (sum(cl.delta) over (partition by cl.membership_id order by cl.created_at, cl.id))::int as membership_bal
      from credit_ledger cl
     where cl.member_id = p_member_id
  ),
  -- A purchase payment claims the Nth 'purchase' ledger row of its membership;
  -- a refunded payment claims the Nth negative 'manual' row of its membership.
  -- Rank joins, so each ledger id is claimed at most once; a grant with no
  -- payment (e.g. a complimentary membership) stays unclaimed and surfaces as its
  -- own "Credits added" line.
  purch_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'purchase' and membership_id is not null),
  purch_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.paid_at, p.created_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and p.status in ('succeeded', 'partially_refunded')),
  pay_grant as (
    select pp.payment_id, pl.id as ledger_id
      from purch_pay pp join purch_led pl on pl.membership_id = pp.membership_id and pl.rn = pp.rn),
  forfeit_led as (
    select id, membership_id, row_number() over (partition by membership_id order by created_at, id) rn
      from led where reason = 'manual' and delta < 0 and membership_id is not null),
  refund_pay as (
    select p.id as payment_id, p.membership_id,
           row_number() over (partition by p.membership_id order by coalesce(p.refunded_at, p.updated_at), p.id) rn
      from payments p
     where p.member_id = p_member_id and p.membership_id is not null
       and (p.refunded_at is not null or p.status in ('refunded', 'partially_refunded'))),
  pay_forfeit as (
    select rp.payment_id, fl.id as ledger_id
      from refund_pay rp join forfeit_led fl on fl.membership_id = rp.membership_id and fl.rn = rp.rn),
  ev as (
    -- Decision 95: a flex-rescue email was sent (staff only).
    select coalesce(nt.sent_at, nt.scheduled_for, nt.created_at) as at,
           'rescue_email' as kind, 'Rescue email sent' as title,
           case when nt.template_key = 'flex_rescue_2days'
                then 'Flex class still needs numbers'
                else 'Last call to move the booking' end as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from notifications nt
     where nt.member_id = p_member_id and v_is_staff
       and nt.template_key in ('flex_rescue_2days','flex_rescue_final','free_rescue_2days','free_rescue_final')
    union all
    -- joined (staff only)
    select m.joined_on::timestamptz as at, 'joined' as kind, 'Joined the studio' as title,
           nullif('Came via ' || coalesce(m.source, ''), 'Came via ') as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from members m where m.id = p_member_id and v_is_staff and m.joined_on is not null
    union all
    -- Decision 97: invited a guest (this member is the host). Derived from
    -- the invite snapshot, so it survives the guest's deletion or merge.
    select gp.invited_at as at, 'invited_guest' as kind,
           'Invited ' || coalesce(g.first_name, 'a guest') || ' to ' || coalesce(o.name, ct.name, 'a class') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
      join class_occurrences o on o.id = gp.occurrence_id
      left join class_types ct on ct.id = o.class_type_id
      left join members g on g.id = gp.guest_member_id
     where gp.host_member_id = p_member_id and gp.invited_at is not null
    union all
    -- Decision 97: invited by a host (this member is the guest). The host
    -- name is the invite snapshot, surviving the host's deletion or merge.
    select gp.invited_at as at, 'invited_by' as kind,
           'Invited by ' || coalesce(gp.host_name_at_invite, 'a member') as title,
           null::text as detail,
           null::uuid as ledger_id, null::int as amount_cents, null::text as currency,
           gp.occurrence_id as occurrence_id, null::uuid as booking_id, null::uuid as membership_id
      from guest_passes gp
     where gp.guest_member_id = p_member_id and gp.host_member_id is not null and gp.invited_at is not null
    union all
    -- Decision 97 (a): a member merged into this account (staff only). Read from
    -- the member.merged audit row so a past merge shows and the removed email survives.
    select al.created_at as at, 'merged' as kind,
           'Merged ' || coalesce(al.before->>'removed_email', 'an account') || ' into this account' as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'member.merged' and v_is_staff
       and (al.after->>'merged_into')::uuid = p_member_id
    union all
    -- Decision 100: a staff member booked a class for this member (staff only).
    -- Read from the booking.booked_by_staff audit row so the attribution survives.
    select al.created_at as at, 'booked_by_staff' as kind,
           'Booked by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(' with ' || (al.after->>'source'), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.action = 'booking.booked_by_staff' and v_is_staff
       and al.entity_id = p_member_id
    union all
    -- Decision 92 (b): removed from a class by staff. From the audit row, so the
    -- class name and the staff first name survive.
    select al.created_at as at, 'removed_by_studio' as kind,
           'Removed from ' || coalesce(al.after->>'class_name', 'a class')
             || ' by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.removed_by_staff' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 121: studio credit added, sent, received or removed (from the audit).
    select al.created_at as at,
           case al.action when 'member.credit_added' then 'credit_added_studio'
                          when 'member.credit_transferred_out' then 'credit_sent'
                          when 'member.credit_transferred_in' then 'credit_received'
                          else 'credit_removed' end as kind,
           case al.action when 'member.credit_added' then 'Studio credit added'
                          when 'member.credit_transferred_out' then 'Credit sent to ' || coalesce(al.after->>'to_first', 'another member')
                          when 'member.credit_transferred_in' then 'Credit from ' || coalesce(al.after->>'from_first', 'another member')
                          else 'Credit removed' end as title,
           case when v_is_staff then coalesce(nullif(al.after->>'reason', ''), nullif(al.after->>'note', '')) end as detail,
           null::uuid, coalesce((al.after->>'amount_cents')::int, (al.before->>'amount_cents')::int),
           (select s.currency::text from studios s where s.id = v_studio),
           null::uuid, null::uuid, null::uuid
      from audit_logs al
     where al.entity_id = p_member_id
       and al.action in ('member.credit_added', 'member.credit_transferred_out',
                         'member.credit_transferred_in', 'member.credit_removed')
    union all
    -- Decision 36 (a): staff returned what a late cancel took (staff only). The
    -- credit itself rides the cancellation row, which claims its ledger entry.
    select al.created_at as at, 'credit_returned' as kind,
           'Credit returned by ' || coalesce(al.after->>'staff_first', 'the studio')
             || coalesce(': ' || nullif(al.after->>'note', ''), '') as title,
           null::text as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.credit_returned_by_studio' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id
    union all
    -- Decision 35 (b): marked a no-show from the roster (staff only).
    select al.created_at as at, 'marked_no_show' as kind,
           'Marked no-show by ' || coalesce(al.after->>'staff_first', 'the studio') as title,
           nullif(al.after->>'reason', '') as detail,
           null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.action = 'booking.marked_no_show' and v_is_staff
       and (al.before->>'member_id')::uuid = p_member_id

    union all
    -- booked / waitlisted / free first
    select b.booked_at,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'reservation_hold'
                when b.status = 'waitlisted' then 'waitlisted'
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'free_first'
                else 'booked' end,
           case when b.status = 'pending_payment' and b.payment_source = 'comp' then 'Payment pending for ' || coalesce(o.name, 'a class')
                when b.status = 'waitlisted' then 'Joined the waitlist for ' || coalesce(o.name, 'a class')
                when b.payment_source = 'comp'
                     and exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     then 'Booked a free first class — ' || coalesce(o.name, 'a class')
                when b.payment_source = 'group' then
                     (select case when gb.is_host
                                  then 'Group booking — ' || coalesce(o.name, 'a class') || ' · ' || mp.name
                                  else 'Booked by ' || hm.first_name || ' · ' || mp.name end
                        from group_bookings gb
                        join group_purchases gpu on gpu.id = gb.group_purchase_id
                        join membership_plans mp on mp.id = gpu.plan_id
                        join members hm on hm.id = gpu.host_member_id
                       where gb.booking_id = b.id)
                else 'Booked ' || coalesce(o.name, 'a class') end,
           case when b.payment_source = 'group' then
                  (select case when gb.is_host then (
                            select string_agg(coalesce(nullif(m2.first_name,''), m2.email), ', ')
                              from group_bookings gb2 join members m2 on m2.id = gb2.member_id
                             where gb2.group_purchase_id = gb.group_purchase_id and not gb2.is_host)
                          end
                     from group_bookings gb where gb.booking_id = b.id)
                when exists (select 1 from waitlist_offers wo where wo.booking_id = b.id and wo.outcome = 'accepted')
                then 'From the waitlist' end,
           b.credit_entry_id, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.status in ('booked','attended','no_show','cancelled','late_cancelled','waitlisted','pending_payment')
    union all
    -- cancelled (carries the cancellation_refund, or 0 "class used")
    select b.cancelled_at,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'hold_released_staff' else 'hold_released' end)
                when b.release_reason = 'studio_released' then 'studio_cancelled'
                when b.status = 'late_cancelled' or b.is_late_cancel then 'late_cancelled'
                else 'cancelled' end,
           case when b.payment_source = 'comp'
                     and not exists (select 1 from guest_passes gp where gp.guest_booking_id = b.id and gp.host_member_id is null)
                     and not exists (select 1 from payments p2 where p2.booking_id = b.id and p2.kind = 'reservation_fee' and p2.status in ('succeeded','partially_refunded'))
                     then (case when exists (select 1 from audit_logs al where al.action = 'reservation.hold_released_by_staff' and al.entity_id = b.id) then 'Hold released by the studio' else 'Hold released, not paid' end)
                when b.release_reason = 'studio_released' then 'Studio cancelled ' || coalesce(o.name, 'a class')
                when b.status = 'late_cancelled' or b.is_late_cancel then 'Cancelled late — ' || coalesce(o.name, 'a class')
                else 'Cancelled ' || coalesce(o.name, 'a class') end,
           case when b.release_reason = 'studio_released' then 'Credit returned'
                when (b.status = 'late_cancelled' or b.is_late_cancel)
                     and not exists (select 1 from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund')
                then 'Class used' end,
           (select cl.id from led cl where cl.booking_id = b.id and cl.reason = 'cancellation_refund' order by cl.created_at, cl.id limit 1),
           null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status in ('cancelled','late_cancelled')
       and not exists (select 1 from audit_logs al
                        where al.action = 'booking.removed_by_staff' and al.entity_id = b.id)
    union all
    -- checked in / attended
    select ci.checked_in_at, 'attended',
           case when o.id is null then 'Attended a class (imported)' else 'Attended ' || o.name end,
           null, null::uuid, null, null, ci.occurrence_id, ci.booking_id, null
      from check_ins ci left join class_occurrences o on o.id = ci.occurrence_id
     where ci.member_id = p_member_id
    union all
    -- no-show
    select coalesce(b.no_show_at, o.ends_at, b.updated_at), 'no_show',
           'Did not attend ' || coalesce(o.name, 'a class'), null,
           null::uuid, null, null, b.occurrence_id, b.id, b.membership_id
      from bookings b left join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id and b.status = 'no_show'
    union all
    -- purchase / refund / failed payment (carries the matched grant/forfeit)
    select coalesce(p.paid_at, p.created_at),
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'refund'
                when p.status = 'failed' then 'payment_failed'
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'reservation_fee_kept'
                when p.kind = 'reservation_fee' then 'reservation_fee_paid'
                else 'purchase' end,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded') then 'Refund — ' || coalesce(p.description, 'a payment')
                when p.status = 'failed' then 'Payment failed — ' || coalesce(p.description, 'a payment')
                when p.kind = 'reservation_fee'
                     and exists (select 1 from bookings b2 where b2.id = p.booking_id and b2.status in ('no_show','late_cancelled'))
                     and not exists (select 1 from member_credits mc2 where mc2.booking_id = p.booking_id and mc2.reason = 'reservation_credit' and mc2.voided_at is null)
                     then 'Reservation fee kept'
                when p.kind = 'reservation_fee' then 'Reservation fee paid'
                else 'Bought ' || coalesce(p.description, 'a plan') end,
           null,
           case when p.refunded_at is not null or p.status in ('refunded','partially_refunded')
                then (select ledger_id from pay_forfeit pf where pf.payment_id = p.id)
                when p.status = 'failed' then null
                else (select ledger_id from pay_grant pg where pg.payment_id = p.id) end,
           case when p.refunded_at is not null then coalesce(p.refunded_cents, p.amount_cents) else p.amount_cents end,
           p.currency, null::uuid, p.booking_id, p.membership_id
      from payments p where p.member_id = p_member_id
    union all
    -- rescheduled / instructor changed, for occurrences the member holds a live booking on
    select oe.at,
           case when oe.kind = 'moved' then 'rescheduled' else 'instructor_changed' end,
           case when oe.kind = 'moved' then 'Class rescheduled — ' || coalesce(o.name, 'a class')
                else 'Instructor changed — ' || coalesce(o.name, 'a class') end,
           null, null::uuid, null, null, oe.occurrence_id, null, null
      from occurrence_events oe left join class_occurrences o on o.id = oe.occurrence_id
     where oe.kind in ('moved','instructor_changed')
       and exists (select 1 from bookings b where b.occurrence_id = oe.occurrence_id
                    and b.member_id = p_member_id and b.status <> 'cancelled')
    union all
    -- message_sent (staff only)
    select coalesce(msg.sent_at, msg.updated_at), 'message_sent', 'Message sent', msg.subject,
           null::uuid, null, null, null, null, null
      from messages msg
     where msg.member_id = p_member_id and v_is_staff and msg.status in ('queued','sent')
    union all
    -- contacted (staff only) — a task contacted the old way (no member_contacts
    -- row). A task linked to a contact (contact_id set) shows via the arm below.
    select mt.contacted_at, 'contacted', 'Contacted', mt.reason,
           null::uuid, null, null, null, null, null
      from member_tasks mt
     where mt.member_id = p_member_id and v_is_staff
       and mt.status = 'contacted' and mt.contacted_at is not null
       and mt.contact_id is null
    union all
    -- Decision 79: retention outreach logged in member_contacts (staff only).
    select mc.contacted_at, 'contacted',
           case when mc.method = 'email' then 'Emailed'
                when mc.method = 'viber' then 'Contacted (Viber)'
                when mc.method = 'call'  then 'Called'
                else 'Contacted (in person)' end
             || coalesce(' by ' || nullif(pr.full_name, ''), ''),
           mc.subject,
           null::uuid, null, null, null, null, null
      from member_contacts mc
      left join profiles pr on pr.id = mc.staff_id
     where mc.member_id = p_member_id and v_is_staff
    union all
    -- Decision 83 (a): a plan that ended (expired, or ended by staff) — NOT
    -- a refund, which tells its own story. Claims the end-forfeit ledger row
    -- so it is not also a bare "Credit adjustment"; unused = classes forfeited.
    select coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz), 'plan_ended', 'Plan ended', null,
           (select cl.id from led cl
             where cl.membership_id = ms2.id and cl.reason = 'manual' and cl.delta < 0
               and cl.id not in (select ledger_id from pay_forfeit)
             order by cl.created_at desc, cl.id desc limit 1),
           null, null, null::uuid, null, ms2.id
      from memberships ms2
     where ms2.member_id = p_member_id
       and ms2.status in ('cancelled','expired')
       and coalesce(ms2.cancelled_at, (ms2.expires_on)::timestamptz) is not null
       and not exists (select 1 from payments p where p.membership_id = ms2.id
                        and (p.refunded_at is not null or p.status in ('refunded','partially_refunded')))
    union all
    -- Decision 103(e): reservation credit granted (attended, on-time cancel, or a
    -- lost seat). From member_credits, which the Journey did not read before.
    select mc.created_at, 'reservation_credit_back', 'Fee credited back', null::text,
           null::uuid, mc.amount_cents, mc.currency::text, null::uuid, mc.booking_id, null::uuid
      from member_credits mc
     where mc.member_id = p_member_id and mc.voided_at is null
       and mc.reason in ('reservation_credit', 'reservation_lost_seat')
    union all
    -- Decision 103(e): a released hold re-booked after the payment, or a
    -- reservation covered by credit. From audit_logs (entity = the booking).
    select al.created_at,
           case when al.action = 'reservation.credit_used' then 'reservation_credit_used'
                else 'reservation_restored' end,
           case when al.action = 'reservation.credit_used' then 'Credit used for a reservation'
                else 'Seat restored after payment' end,
           null::text, null::uuid, null::int, null::text, null::uuid, al.entity_id, null::uuid
      from audit_logs al
     where al.entity_table = 'bookings'
       and al.action in ('reservation.restored', 'reservation.repaired', 'reservation.credit_used')
       and exists (select 1 from bookings b where b.id = al.entity_id and b.member_id = p_member_id)
  ),
  claimed as (select distinct ledger_id from ev where ledger_id is not null),
  -- ledger rows no event claims: complimentary grants, manual adjustments,
  -- lockout, merch. Shown as their own credit lines.
  adj as (
    select l.created_at as at,
           case when l.reason = 'booking' then 'credit_used'
                when l.delta >= 0 then 'credits_added' else 'credit_adjustment' end as kind,
           case when l.reason = 'booking' then 'Class credit used'
                when l.reason = 'cancellation_refund' then 'Credit returned'
                when l.delta >= 0 then 'Credits added' else 'Credit adjustment' end as title,
           null::text as detail, l.id as ledger_id, null::int as amount_cents, null::text as currency,
           null::uuid as occurrence_id, l.booking_id, l.membership_id
      from led l where l.id not in (select ledger_id from claimed where ledger_id is not null)
  ),
  all_rows as (
    select * from ev
    union all
    select * from adj
  )
  select
    x.at, x.kind, x.title, x.detail,
    coalesce(l.delta, 0) as credit_delta,
    coalesce(l.bal,
             (select l2.bal from led l2 where l2.created_at <= x.at order by l2.created_at desc, l2.id desc limit 1),
             0) as balance_after,
    x.amount_cents, x.currency, x.occurrence_id, x.booking_id, x.membership_id,
    -- Decision 83. plan_name: the plan a booking drew from, a cancellation or a
    -- no-show consumed/returned to, or the ended plan. null on every other kind.
    case when x.kind in ('booked','cancelled','late_cancelled','studio_cancelled','no_show','plan_ended')
         then mp.name end as plan_name,
    -- due_cents: a LIVE unpaid drop-in booking only — the cheapest active public
    -- drop_in plan price, what Pay-now charges (bookings store no per-row price).
    case when x.kind = 'booked' and exists (
           select 1 from bookings b
            where b.id = x.booking_id and b.payment_source = 'drop_in' and b.status = 'booked'
              and not exists (select 1 from payments p
                               where p.booking_id = b.id and p.status in ('succeeded','partially_refunded')))
         then (select dp.price_cents from membership_plans dp
                where dp.studio_id = v_studio and dp.type = 'drop_in'
                  and dp.visibility = 'public' and dp.status = 'active'
                order by dp.price_cents asc, dp.sort_order asc, dp.id limit 1)
         end as due_cents,
    -- is_free_first: true on a free-first comp booking AND on its later cancel /
    -- no-show rows, so the helper can say "Free class used" / "Free class kept".
    (x.booking_id is not null and exists (
       select 1 from bookings b join guest_passes gp on gp.guest_booking_id = b.id
        where b.id = x.booking_id and b.payment_source = 'comp' and gp.host_member_id is null))
      as is_free_first,
    -- Decision 83 (a): the class instant + instructor, for the "{Day} {date},
    -- {time} with {instructor}" line (rowLine renders in the studio timezone).
    occ.starts_at as occurrence_start,
    nullif(split_part(coalesce(inst.display_name, ''), ' ', 1), '') as instructor_first,
    -- credits_left_after: the plan balance after this row. A no-show and a late
    -- cancel that used the credit carry no ledger of their own (the credit was
    -- spent at booking), so read that booking's consume row; a late cancel that
    -- refunded (consumes-off) has a refund ledger row, so coalesce keeps it. null
    -- = no plan credit touched (free first, unlimited, drop-in, money rows).
    case when x.kind in ('no_show','late_cancelled')
         then coalesce(l.membership_bal,
                       (select l2.membership_bal from led l2 join bookings b2 on b2.credit_entry_id = l2.id
                         where b2.id = x.booking_id))
         else l.membership_bal end as credits_left_after,
    -- payment_method / recorded_by_name: the money row's own payment (lateral,
    -- keyed on member + the arm's `at`). recorded_by is null for an online
    -- payment, so recorded_by_name is null unless it was taken at the desk.
    pm.method as payment_method,
    rec.full_name as recorded_by_name,
    case when x.kind = 'purchase' then coalesce(mp.credits, mp.credits_per_period) end as plan_classes,
    case when x.kind = 'purchase' then ms.expires_on end as plan_valid_to,
    case when x.kind = 'plan_ended' then abs(coalesce(l.delta, 0)) end as unused_credits,
    -- Decision 83 (a) follow-up: the booking's own payment_source (comp / drop_in /
    -- class_pack / membership / group), null for a non-booking row; and whether a
    -- booking row has a succeeded or partially_refunded payment, null otherwise.
    -- rowLine reads these to say "Complimentary" vs "Drop-in, paid" vs "due".
    (select b.payment_source::text from bookings b where b.id = x.booking_id) as payment_source,
    case when x.booking_id is not null
         then exists (select 1 from payments p
                       where p.booking_id = x.booking_id and p.status in ('succeeded','partially_refunded'))
         end as is_paid
  from all_rows x
  left join led l on l.id = x.ledger_id
  left join memberships ms on ms.id = x.membership_id
  left join membership_plans mp on mp.id = ms.plan_id
  left join class_occurrences occ on occ.id = x.occurrence_id
  left join instructors inst on inst.id = occ.instructor_id
  left join lateral (
    select p2.method, p2.recorded_by
      from payments p2
     where x.kind in ('purchase','refund','payment_failed')
       and p2.member_id = p_member_id
       and coalesce(p2.paid_at, p2.created_at) = x.at
     order by p2.id limit 1) pm on true
  left join profiles rec on rec.id = pm.recorded_by
  where x.at is not null and x.at::date between p_from and p_to
  order by x.at desc, x.kind;
end $function$;


-- ---- template_sample_context: re-issued (20260833770000:1647), + Decision 121 tokens ----
CREATE OR REPLACE FUNCTION public.template_sample_context(p_studio_id uuid, p_to_email text, p_first_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  s studios%rowtype; st studio_settings%rowtype; v_tz text; v_fmt text;
  v_plan membership_plans%rowtype; o record; v_when text; v_offer_ends text;
  v_n3 text; v_n3line text; v_n3html text; v_links text;
  v_clist text; v_roster text; v_roster_html text; v_li text;
  v_fee text;
begin
  select * into s from studios where id = p_studio_id;
  select * into st from studio_settings where studio_id = p_studio_id;
  v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
  v_fee := fmt_money(coalesce(nullif(st.free_first_reservation_fee_cents, 0), 15000), s.currency);

  select o2.id, coalesce(ct.name, o2.name, 'a class') as cname, o2.starts_at,
         rm.name as room, split_part(coalesce(i.display_name, ''), ' ', 1) as instr
    into o
    from class_occurrences o2
    left join class_types ct on ct.id = o2.class_type_id
    left join rooms rm on rm.id = o2.room_id
    left join instructors i on i.id = o2.instructor_id
   where o2.studio_id = p_studio_id and o2.status = 'scheduled' and o2.starts_at > now()
   order by o2.starts_at limit 1;

  if st.intro_offer_plan_id is not null then
    select * into v_plan from membership_plans where id = st.intro_offer_plan_id;
  end if;
  if v_plan.id is null then
    select * into v_plan from membership_plans
     where studio_id = p_studio_id and status = 'active' order by sort_order limit 1;
  end if;

  v_when := case when o.starts_at is not null
    then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') || ' at ' || fmt_clock(o.starts_at, v_tz, v_fmt)
    else '' end;
  v_offer_ends := to_char((now() + interval '14 days') at time zone v_tz, 'FMDD Mon YYYY');

  with s3(nm, ts) as (
    values
      ('Reformer Flow', ((((now() at time zone v_tz)::date + 1) + time '07:00') at time zone v_tz)),
      ('Barre',         ((((now() at time zone v_tz)::date + 2) + time '18:00') at time zone v_tz)),
      ('Mat Pilates',   ((((now() at time zone v_tz)::date + 3) + time '09:00') at time zone v_tz))
  )
  select
    string_agg(to_char(ts at time zone v_tz, 'FMDy ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm, '; ' order by ts),
    string_agg('<a href="' || member_portal_url(p_studio_id, '/book') || '">'
               || to_char(ts at time zone v_tz, 'FMDy ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm || '</a>', ', ' order by ts),
    string_agg(to_char(ts at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm, E'\n' order by ts),
    string_agg('<li>' || to_char(ts at time zone v_tz, 'FMDay FMDD FMMon, ') || fmt_clock(ts, v_tz, v_fmt) || ' ' || nm || '</li>', '' order by ts)
    into v_n3, v_links, v_roster, v_li
    from s3;
  v_clist := v_roster;
  v_roster_html := '<ul style="margin:0;padding-left:20px">' || v_li || '</ul>';
  v_n3line := ' Here are the next ones with space: ' || v_n3 || '.';
  v_n3html := '<p>Here are the next ones with space: ' || v_links || '.</p>';

  return jsonb_build_object(
    'to_email', p_to_email,
    'first_name', p_first_name,
    'studio_name', s.name,
    'class_name', coalesce(o.cname, 'a class'),
    'occurrence_id', o.id,
    'when', v_when,
    'where_line', case when nullif(o.room, '') is not null then ', in ' || o.room else '' end,
    'when_short', 'tomorrow',
    'when_time', case when o.starts_at is not null then fmt_clock(o.starts_at, v_tz, v_fmt) else '' end,
    'day', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth') else 'Monday 9 November' end,
    'time', case when o.starts_at is not null then fmt_clock(o.starts_at, v_tz, v_fmt) else '' end,
    'deadline_short', case when o.starts_at is not null then fmt_clock(o.starts_at - interval '12 hours', v_tz, v_fmt) || ' ' || to_char((o.starts_at - interval '12 hours') at time zone v_tz, 'FMDy') else 'the evening before' end,
    'cancel_deadline', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') else 'the day before' end,
    'manage_link', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'book_url', member_portal_url(p_studio_id, '/book'),
    'schedule_url', member_portal_url(p_studio_id, '/book'),
    'offer_plan_name', coalesce(v_plan.name, 'a membership'),
    'offer_detail', coalesce(plan_card_detail(v_plan.id), ''),
    'offer_price', case when v_plan.id is not null then fmt_money(v_plan.price_cents, v_plan.currency) else '' end,
    'offer_ends', v_offer_ends, 'offer_plan_id', v_plan.id,
    'buy_url', case when v_plan.id is not null then member_portal_url(p_studio_id, '/buy/' || v_plan.id::text) else member_portal_url(p_studio_id, '/account/plan') end,
    'plan_name', coalesce(v_plan.name, 'your plan'),
    'credits', '3', 'credits_left', '3',
    'expires_on', v_offer_ends, 'ends_on', v_offer_ends,
    'renew_url', case when v_plan.id is not null then member_portal_url(p_studio_id, '/buy/' || v_plan.id::text) else member_portal_url(p_studio_id, '/account/plan') end,
    'last_class', coalesce(o.cname, 'your class'),
    'last_class_date', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDD Mon') else '' end,
    'instructor_first', coalesce(nullif(o.instr, ''), 'your instructor'),
    'instructor_first_name', coalesce(nullif(o.instr, ''), 'your instructor'),
    'days_since', '10',
    'product', 'Grip socks', 'quantity', '1')
  || jsonb_build_object(
    'instructor_name', p_first_name,
    'href', instructor_portal_url(p_studio_id, '/instructor/schedule'),
    'schedule_link', instructor_portal_url(p_studio_id, '/instructor/schedule'),
    'booked_line', '3 booked',
    'count', '3',
    'plural', 's',
    'month', to_char(now() at time zone v_tz, 'FMMonth'),
    'period', 'this period',
    'due_on', to_char((now() + interval '3 days') at time zone v_tz, 'FMDay FMDD Mon'),
    'due_wording', 'soon',
    'hours', '12',
    'amount', fmt_money(90000, s.currency),
    'old_when', case when o.starts_at is not null
                     then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth YYYY, ') || fmt_clock(o.starts_at, v_tz, v_fmt)
                     else 'Monday 9 November, 07:00' end,
    'cancelled_count', '1',
    'booked', '4',
    'capacity', '8',
    'reason', 'cancelled by the studio',
    'claim_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')))
  || jsonb_build_object(
    'next_three', v_n3,
    'next_three_line', v_n3line,
    'next_three_html', v_n3html,
    'class_list', v_clist,
    'roster', v_roster,
    'roster_html', v_roster_html)
  || jsonb_build_object(
    'staff_first_name', p_first_name,
    'member_name', coalesce(nullif(p_first_name, ''), 'A member'),
    'message', 'Hi, could I move my Saturday class to Sunday?',
    'message_html', 'Hi, could I move my Saturday class to Sunday?',
    'messages_url', member_portal_url(p_studio_id, '/messages'),
    'reply_url', coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com') || '/messages')
  || jsonb_build_object(
    'old_class_name', coalesce(o.cname, 'a class'),
    'bookings_url', member_portal_url(p_studio_id, '/'))
  || jsonb_build_object(
    'class_name', coalesce(o.cname, 'a class'),
    'day', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth'),
    'n_more', 2,
    'cutoff_time', coalesce(v_when, 'the cut-off'),
    'class_list_core', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0"><tr><td style="border:1px solid #E7E5E4;border-radius:8px;padding:16px"><div style="font-size:16px;font-weight:600;color:#14170E">' || coalesce(o.cname, 'a class') || '</div><div style="font-size:14px;color:#57534E;margin-top:4px">' || coalesce(v_when, 'soon') || '</div><div style="font-size:13px;color:#78716C;margin-top:2px">3 in already · 4 spots left</div><table role="presentation" style="margin-top:12px"><tr><td style="border-radius:6px;background:{accent}"><a href="#" style="display:inline-block;padding:10px 20px;color:{accent_on};text-decoration:none;font-weight:600;border-radius:6px">Move me to this class</a></td></tr></table></td></tr></table>',
    'class_list_core_text', '- ' || coalesce(o.cname, 'a class') || ' · ' || coalesce(v_when, 'soon') || ' (3 in already, 4 spots left)')
  || jsonb_build_object(
    'n_running', 2, 'n_cancelled', 1,
    'pay_line', 'You''re paid on who''s checked in.',
    'going_ahead', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse"><tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Running</td></tr><tr><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Time</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Class</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Booked</th></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '07:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Reformer Flow</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">4 of 6</td></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '18:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Barre</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">5 of 8</td></tr></table>',
    'going_ahead_text', 'Running' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '07:00') at time zone v_tz, v_tz, v_fmt) || '  Reformer Flow  4 of 6' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '18:00') at time zone v_tz, v_tz, v_fmt) || '  Barre  5 of 8',
    'cancelled', '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:12px 0;border-collapse:collapse"><tr><td colspan="3" style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;color:#14170E;padding:0 0 6px 0">Cancelled, not enough bookings</td></tr><tr><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Time</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Class</th><th style="text-align:left;font-size:12px;color:#78716C;padding:4px 10px 4px 0;border-bottom:1px solid #E7E5E4">Booked</th></tr><tr><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">' || fmt_clock(((now() at time zone v_tz)::date + time '09:00') at time zone v_tz, v_tz, v_fmt) || '</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">Mat Pilates</td><td style="font-size:14px;color:#14170E;padding:6px 10px 6px 0;border-bottom:1px solid #F5F5F4">1 of 3 needed</td></tr></table>',
    'cancelled_text', 'Cancelled, not enough bookings' || E'\n  ' || fmt_clock(((now() at time zone v_tz)::date + time '09:00') at time zone v_tz, v_tz, v_fmt) || '  Mat Pilates  1 of 3 needed')
  -- Decision 103: reservation tokens.
  || jsonb_build_object(
    'fee', v_fee,
    'from_date', to_char(now() at time zone v_tz, 'FMDD Mon'),
    'deadline', case when o.starts_at is not null then to_char(o.starts_at at time zone v_tz, 'FMDay FMDD Mon') else 'the day before' end,
    'plans_url', member_portal_url(p_studio_id, '/account/plan'),
    'pay_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'cancel_url', member_portal_url(p_studio_id, '/class/' || coalesce(o.id::text, '')),
    'reservation_line', '',
    'reservation_html', '')
  -- Decision 103a: closure sample tokens so the Templates preview fills them.
  || jsonb_build_object(
    'from', to_char(now() at time zone v_tz, 'FMDy FMDD FMMon'),
    'to', to_char((now() + interval '2 days') at time zone v_tz, 'FMDy FMDD FMMon'),
    'resume_date', to_char((now() + interval '7 days') at time zone v_tz, 'FMDay FMDD FMMonth YYYY'),
    'notice', 'We are closed for renovations.',
    'class_list_html', closure_card_html('Reformer Flow', v_clist),
    'schedule_url', instructor_portal_url(p_studio_id, '/instructor/schedule'))
  -- Housekeeping: refund + credited-back tokens so those previews render clean.
  || jsonb_build_object(
    'method', 'GCash', 'reference', 'rfd-sample-0001',
    'plan_link', member_portal_url(p_studio_id, '/account/plan'), 'button', '')
  -- Step 11: the roster table rows and a two-paragraph sample message.
  || jsonb_build_object(
    'roster_rows', jsonb_build_array(
      jsonb_build_object('day', 'Mon 7 Dec', 'time', fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt), 'class', 'Reformer Flow'),
      jsonb_build_object('day', 'Wed 9 Dec', 'time', fmt_clock(timestamptz '2026-12-09 18:00+00', 'UTC', v_fmt), 'class', 'Reformer Sculpt')),
    'message', E'Hi! Just a reminder about tomorrow.\n\nBring grip socks and water.\nSee you there!',
    'message_html', 'Hi! Just a reminder about tomorrow.<br><br>Bring grip socks and water.<br>See you there!')
  -- Decision 111 (b): what came back, for the class_cancelled preview.
  || jsonb_build_object('returned_line', 'Your class credit is back on your account.')
  -- Decision 121: plan confirmation and studio credit sample tokens.
  || jsonb_build_object(
    'plan_status', 'ready 🎀', 'credits_line', '10 classes',
    'valid_line', 'Valid from 28 Nov 2026 to 27 Jan 2027',
    'starts_on', '28 Nov 2026', 'expires_on', '27 Jan 2027', 'renews_on', '',
    'paid_line', 'Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)',
    'receipt_url', member_portal_url(p_studio_id, '/purchases?tab=payments'),
    'name', 'Mari', 'balance', '₱500',
    'note_line', 'A thank-you for your patience.',
    'note_html', '<p>A thank-you for your patience.</p>');
end $function$;

-- ---- The four emails: platform defaults + Reform overrides (RPC voice) ----
insert into notification_templates (key, subject, text_body, html_body, note) values
('plan_purchased', 'Your {plan_name} is {plan_status}', E'Hi {first_name},\n\nThank you for buying {plan_name} at {studio_name}. It is in your account now.\n\n{credits_line}. {valid_line}.\n\n{paid_line}.\n\nBook a class: {book_url}\n\nYour receipt: {receipt_url}\n\n{studio_name}', '<p>Hi {first_name},</p>
<p>Thank you for buying {plan_name} at {studio_name}. It is in your account now.</p>
<p>{credits_line}. {valid_line}.</p>
<p>{paid_line}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>Your receipt: {receipt_url}</p>
<p>{studio_name}</p>', 'Decision 121'),
('credit_transferred_out', 'Your {amount} credit has been sent to {name}', E'Hi {first_name},\n\nYour {amount} studio credit at {studio_name} has been sent to {name}, as you asked.\n\nYour credit left: {balance}.\n\n{studio_name}', '<p>Hi {first_name},</p>
<p>Your {amount} studio credit at {studio_name} has been sent to {name}, as you asked.</p>
<p>Your credit left: {balance}.</p>
<p>{studio_name}</p>', 'Decision 121'),
('credit_transferred_in', '{name} sent you {amount} studio credit', E'Hi {first_name},\n\n{name} sent you {amount} studio credit at {studio_name}. It comes off your next class pack, membership or merchandise.\n\nYour credit: {balance}.\n\nBook a class: {book_url}\n\n{studio_name}', '<p>Hi {first_name},</p>
<p>{name} sent you {amount} studio credit at {studio_name}. It comes off your next class pack, membership or merchandise.</p>
<p>Your credit: {balance}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 121'),
('credit_added', '{amount} studio credit has been added to your account', E'Hi {first_name},\n\n{amount} studio credit has been added to your account at {studio_name}. It comes off your next class pack, membership or merchandise.\n\n{note_line}\n\nYour credit: {balance}.\n\nBook a class: {book_url}\n\n{studio_name}', '<p>Hi {first_name},</p>
<p>{amount} studio credit has been added to your account at {studio_name}. It comes off your next class pack, membership or merchandise.</p>
{note_html}
<p>Your credit: {balance}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>{studio_name}</p>', 'Decision 121')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, 'plan_purchased', 'Your {plan_name} is {plan_status}',
 E'Hi {first_name},\n\nThank you so much! Your {plan_name} is in your account and ready to use.\n\n{credits_line}. {valid_line}.\n\n{paid_line}.\n\n[Book a class]({book_url}){button}\n\nYour receipt is here: {receipt_url}\n\nSee you at the reformer!🎀\n\nRPC Studio',
 '<p>Hi {first_name},</p>
<p>Thank you so much! Your {plan_name} is in your account and ready to use.</p>
<p>{credits_line}. {valid_line}.</p>
<p>{paid_line}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>Your receipt is here: {receipt_url}</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, 'credit_transferred_out', 'Your {amount} credit has been sent to {name}',
 E'Hi {first_name},\n\nYour {amount} studio credit has been sent to {name}, just as you asked.\n\nYou have {balance} credit left with us.\n\nSee you at the reformer!🎀\n\nRPC Studio',
 '<p>Hi {first_name},</p>
<p>Your {amount} studio credit has been sent to {name}, just as you asked.</p>
<p>You have {balance} credit left with us.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, 'credit_transferred_in', '{name} sent you {amount} studio credit',
 E'Hi {first_name},\n\nLovely news! {name} sent you {amount} studio credit. It comes off your next class pack, membership or merchandise, all by itself.\n\nYour credit with us is now {balance}.\n\n[Book a class]({book_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
 '<p>Hi {first_name},</p>
<p>Lovely news! {name} sent you {amount} studio credit. It comes off your next class pack, membership or merchandise, all by itself.</p>
<p>Your credit with us is now {balance}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, 'credit_added', '{amount} studio credit has been added to your account',
 E'Hi {first_name},\n\nWe have added {amount} studio credit to your account. It comes off your next class pack, membership or merchandise, all by itself.\n\n{note_line}\n\nYour credit with us is now {balance}.\n\n[Book a class]({book_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio',
 '<p>Hi {first_name},</p>
<p>We have added {amount} studio credit to your account. It comes off your next class pack, membership or merchandise, all by itself.</p>
{note_html}
<p>Your credit with us is now {balance}.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{book_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Book a class</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- Anon stays EXACTLY FIFTEEN.
do $$
declare n int;
begin
  select count(*) into n
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public'
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb');
  if n <> 15 then
    raise exception 'anon surface is % functions, expected exactly 15', n;
  end if;
end $$;
