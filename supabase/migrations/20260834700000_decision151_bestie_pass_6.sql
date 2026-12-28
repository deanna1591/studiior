-- =============================================================================
-- 458: Decision 151, build 6. Bestie Pass: the noon heads-up to the host, and
-- studio credit at Bestie Pass checkout and on "Pay the difference".
-- creates: bestie_credit_split_run(integer, integer), bestie_paid_credit_words_run(integer, integer, text), bestie_credit_note_run(uuid), bestie_purchase_done_run(uuid), tg_bestie_purchase_done(), bestie_headsup_at_run(uuid), bestie_preview_run(uuid), bestie_headsup_lines_run(uuid), bestie_headsup_notice_run(uuid), bestie_headsup_send_run(uuid)
-- re-issues: bestie_begin(uuid, uuid, integer), bestie_topup_begin(uuid), bestie_activate_run(uuid, uuid), bestie_topup_paid_run(uuid, uuid), bestie_settle_run(uuid), bestie_settle_sweep(), bestie_group_money(uuid), bestie_offer(uuid), bestie_sales_stats(uuid, date, date)
-- =============================================================================
-- Nothing here is reachable by anon: anon still reaches exactly sixteen
-- functions. No function outside Bestie Pass is touched. No new job: the
-- heads-up joins bestie_settle_sweep inside studiior-every-5-min. Every read of
-- a setting is wrapped in coalesce. Each re-issue is the newest definition with
-- only the lines marked "Decision 151, build 6" changed.
--
-- Money. Credit follows plan checkout (Decision 103): worked out when the
-- checkout starts, taken once when the payment succeeds, by the one consume in
-- xendit_activate_success_internal. A failed or abandoned payment took nothing.
-- A payment through Xendit is a payment row for the new money only; a payment
-- wholly by credit is a row of source credit, which the revenue readers leave
-- out. Nothing is ever returned as money, only as studio credit.

-- ---- 1. Columns -----------------------------------------------------------------
-- The heads-up hour, studio time. Null reads as 12 (noon), through coalesce.
alter table studio_settings
  add column bestie_headsup_hour integer check (bestie_headsup_hour between 0 and 23);

alter table bestie_groups
  -- Studio credit spent on this group, at checkout and on the difference.
  add column credit_used_cents integer not null default 0 check (credit_used_cents >= 0),
  -- When the job looked at this group for its heads-up (once), and when it sent one.
  add column headsup_at        timestamptz,
  add column headsup_sent_at   timestamptz;

-- ---- 2. Studio credit: one rule for checkout and the difference ------------------
-- Decision 103: credit that covers the whole amount pays it all (103 (f)).
-- Otherwise credit is applied up to the amount less the processor minimum, so
-- at least 20.00 goes through Xendit.
create function bestie_credit_split_run(p_avail integer, p_amount integer)
returns table(applied integer, due integer)
language sql immutable set search_path to 'public' as $$
  select case when coalesce(p_amount, 0) <= 0 then 0
              when greatest(coalesce(p_avail, 0), 0) >= p_amount then p_amount
              else least(greatest(coalesce(p_avail, 0), 0), greatest(p_amount - 2000, 0)) end,
         case when coalesce(p_amount, 0) <= 0 then 0
              when greatest(coalesce(p_avail, 0), 0) >= p_amount then 0
              else p_amount - least(greatest(coalesce(p_avail, 0), 0), greatest(p_amount - 2000, 0)) end;
$$;

-- The sentence on the "paid" email when credit paid part or all of the group.
create function bestie_paid_credit_words_run(p_credit integer, p_amount integer, p_currency text)
returns text language sql stable set search_path to 'public' as $$
  select case
    when coalesce(p_credit, 0) <= 0 then ''
    when p_credit >= p_amount then 'This was paid in full with your studio credit.'
    else fmt_money(p_credit, p_currency) || ' of this came from your studio credit and '
         || fmt_money(p_amount - p_credit, p_currency) || ' was paid online.' end;
$$;

-- The sentence on the "pay the difference" email and its reminder, as the two
-- payload keys their templates read. Empty when the host has no credit.
create function bestie_credit_note_run(p_group_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; v_avail int; s record; w text := '';
begin
  select * into g from bestie_groups where id = p_group_id;
  if g.id is not null and g.owed_cents > 0 and g.host_member_id is not null then
    v_avail := greatest(coalesce(reservation_credit_available(g.studio_id, g.host_member_id), 0), 0);
    select * into s from bestie_credit_split_run(v_avail, g.owed_cents);
    if s.applied > 0 and s.due = 0 then
      w := 'You have ' || fmt_money(v_avail, g.currency) || ' studio credit, and it covers this. '
           || 'Open the link and confirm, and there is nothing more to pay.';
    elsif s.applied > 0 then
      w := 'You have ' || fmt_money(v_avail, g.currency) || ' studio credit. '
           || fmt_money(s.applied, g.currency) || ' of it is used first when you pay, which leaves '
           || fmt_money(s.due, g.currency) || '.';
    end if;
  end if;
  return jsonb_build_object(
    'credit_note_text', case when w = '' then '' else E'\n\n' || w end,
    'credit_note_html', case when w = '' then '' else '<p>' || w || '</p>' end);
end $$;

-- ---- 3. Each payment's credit, recorded exactly ----------------------------------
-- Runs once when a Bestie Pass purchase becomes paid, after the payment row and
-- the one consume of xendit_activate_success_internal. It knows the purchase, so
-- it knows the credit that purchase carried. With no credit it changes no money.
create function bestie_purchase_done_run(p_purchase_id uuid)
returns text language plpgsql security definer set search_path to 'public' as $$
declare x xendit_purchases%rowtype; g bestie_groups%rowtype; pay payments%rowtype;
        o class_occurrences%rowtype; v_c int; v_topup boolean; v_credit_paid boolean; v_amount text;
begin
  select * into x from xendit_purchases where id = p_purchase_id;
  if x.id is null or x.bestie_group_id is null then return 'not_bestie'; end if;
  select * into g from bestie_groups where id = x.bestie_group_id for update;
  if g.id is null then return 'unknown_group'; end if;
  -- This purchase's own payment row, written a moment ago in this transaction.
  select * into pay from payments p
   where p.bestie_group_id = g.id and p.kind = 'bestie' and p.status = 'succeeded'
     and p.recorded_by is null
     and p.amount_cents = x.amount_cents
     and p.reference is not distinct from x.xendit_payment_id
     and p.paid_at = now()
   order by p.created_at desc, p.id desc
   limit 1;
  if pay.id is null then return 'no_payment'; end if;

  v_c := greatest(coalesce(x.credit_applied_cents, 0), 0);
  v_credit_paid := coalesce(pay.source, '') = 'credit';
  -- The checkout's payment is the one the group holds. Any other, on a group
  -- already settled or cancelled, is the difference.
  v_topup := pay.id is distinct from g.payment_id
             and (g.settled_at is not null or g.status = 'cancelled');

  if v_c > 0 then
    update payments set credit_applied_cents = v_c where id = pay.id;
    if pay.id is not distinct from g.payment_id then
      update bestie_groups set credit_used_cents = credit_used_cents + v_c, updated_at = now()
       where id = g.id;
    elsif v_topup and g.status = 'cancelled' then
      -- The money part was returned by bestie_topup_paid_run. The credit part
      -- was consumed, so it returns too: nothing is lost and nothing is cash.
      if not v_credit_paid and g.host_member_id is not null then
        insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
        values (g.studio_id, g.host_member_id, v_c, g.currency, 'bestie_group_cancelled', pay.id);
      end if;
    elsif v_topup then
      -- A full-credit payment already counted its whole amount as paid.
      update bestie_groups
         set extra_paid_cents = extra_paid_cents + case when v_credit_paid then 0 else v_c end,
             credit_used_cents = credit_used_cents + v_c, updated_at = now()
       where id = g.id;
      if not v_credit_paid then
        perform bestie_balance_run(g.id, 'bestie_settled');
      end if;
    end if;
  end if;

  if v_topup and g.status <> 'cancelled' and g.host_member_id is not null then
    select * into o from class_occurrences where id = g.occurrence_id;
    v_amount := case
      when v_c > 0 and v_credit_paid then fmt_money(pay.amount_cents, g.currency) || ' from your studio credit'
      when v_c > 0 then fmt_money(pay.amount_cents + v_c, g.currency) || ' (' || fmt_money(v_c, g.currency)
                        || ' from your studio credit and ' || fmt_money(pay.amount_cents, g.currency)
                        || ' paid online)'
      else fmt_money(pay.amount_cents, g.currency) end;
    perform queue_notification(g.studio_id, g.host_member_id, 'bestie_difference_paid',
      jsonb_build_object(
        'class_name', coalesce(o.name, 'your class'),
        'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
        'amount', v_amount),
      'bestie_difference_paid:' || pay.id::text);
  end if;
  return case when v_topup then 'topup' else 'checkout' end;
end $$;

create function tg_bestie_purchase_done()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  perform bestie_purchase_done_run(new.id);
  return null;
end $$;
-- Bestie Pass purchases only: every other purchase never reaches the function.
create trigger xendit_purchases_bestie_done
  after update of status on xendit_purchases
  for each row
  when (new.bestie_group_id is not null and new.status = 'succeeded'
        and old.status is distinct from 'succeeded')
  execute function tg_bestie_purchase_done();

-- ---- 4. The heads-up: when, and what it says --------------------------------------
-- 9 (a), 9 (h). The moment is the heads-up hour, studio time, on the day before
-- the class. A late group (paid after that moment, or whose moment is not before
-- its cut-off) is told 2 hours before its own cut-off instead, when it was paid
-- at least 1 hour before then and that moment is between 7 AM and 9 PM studio
-- time. send_at is null when no email is due. notice_from is when the page
-- notice starts: the moment itself, or the payment for a late group.
create function bestie_headsup_at_run(p_group_id uuid)
returns table(send_at timestamptz, notice_from timestamptz, late boolean)
language plpgsql stable security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; o class_occurrences%rowtype; c record;
        v_tz text; v_hour int; v_noon timestamptz; v_paid timestamptz; v_at timestamptz; v_local time;
begin
  select * into g from bestie_groups where id = p_group_id;
  select * into o from class_occurrences where id = g.occurrence_id;
  if g.id is null or o.id is null then
    return query select null::timestamptz, null::timestamptz, null::boolean;
    return;
  end if;
  select * into c from bestie_cutoff_run(g.id);
  select st.timezone into v_tz from studios st where st.id = g.studio_id;
  select coalesce(ss.bestie_headsup_hour, 12) into v_hour
    from studio_settings ss where ss.studio_id = g.studio_id;
  v_hour := coalesce(v_hour, 12);
  v_noon := ((((o.starts_at at time zone v_tz)::date - 1) + make_time(v_hour, 0, 0)) at time zone v_tz);
  v_paid := coalesce(g.paid_at, g.created_at);
  if c.cutoff_at is null then
    return query select null::timestamptz, null::timestamptz, null::boolean;
  elsif v_paid <= v_noon and v_noon < c.cutoff_at then
    return query select v_noon, v_noon, false;
  elsif c.kind = 'start' then
    return query select null::timestamptz, v_paid, true;
  else
    v_at := c.cutoff_at - interval '2 hours';
    v_local := (v_at at time zone v_tz)::time;
    if v_paid <= v_at - interval '1 hour' and v_local >= time '07:00' and v_local <= time '21:00' then
      return query select v_at, v_paid, true;
    else
      return query select null::timestamptz, v_paid, true;
    end if;
  end if;
end $$;

-- 9 (b). What the cut-off will do as things stand now. The settled price comes
-- from bestie_settle_amount_run, the function the settle itself uses, and the
-- net figure is the sum bestie_balance_run does, so these are the settle's own
-- figures. An unclaimed seat costs nothing there, exactly as when it is released.
create function bestie_preview_run(p_group_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; c record; v_claimed int; v_rejected int; v_open int;
        v_students int; v_settled int; v_paid int; v_net int; v_avail int; s record; v_each int;
begin
  select * into g from bestie_groups where id = p_group_id;
  if g.id is null then return null; end if;
  select * into c from bestie_cutoff_run(g.id);
  select count(*)::int, (count(*) filter (where coalesce(bs.door_check, '') = 'rejected'))::int
    into v_claimed, v_rejected
    from bestie_seats bs join bookings b on b.id = bs.booking_id
   where bs.group_id = g.id and b.status in ('booked', 'attended', 'no_show');
  select count(*)::int into v_open from bestie_seats bs
   where bs.group_id = g.id and bs.booking_id is null;
  v_students := v_claimed - v_rejected;
  v_settled := coalesce(bestie_settle_amount_run(g.id), 0);
  v_paid := g.amount_cents + g.extra_paid_cents - g.credited_cents;
  v_net := v_paid - v_settled;
  v_avail := case when g.host_member_id is null then 0
                  else greatest(coalesce(reservation_credit_available(g.studio_id, g.host_member_id), 0), 0) end;
  select * into s from bestie_credit_split_run(v_avail, greatest(-v_net, 0));
  v_each := case when v_students >= 3 then g.group_cents
                 when v_students = 2 then g.pair_cents
                 when v_students = 1 then g.regular_cents end;
  return jsonb_build_object(
    'group_size', g.group_size, 'claimed', v_claimed, 'unclaimed', v_open,
    'students', v_students, 'rejected', v_rejected,
    'each_cents', v_each, 'was_each_cents', g.price_each_cents, 'regular_cents', g.regular_cents,
    'settled_cents', v_settled, 'paid_cents', v_paid,
    'credit_back_cents', greatest(v_net, 0), 'owed_cents', greatest(-v_net, 0),
    'credit_avail_cents', v_avail, 'credit_applied_cents', s.applied, 'due_cents', s.due,
    'cutoff_at', c.cutoff_at, 'cutoff_when', bestie_when_run(c.cutoff_at, g.studio_id),
    'currency', g.currency);
end $$;

-- 9 (c). The three lines, in words, from the figures above. The email and the
-- page notice both read this, so they always say the same thing.
create function bestie_headsup_lines_run(p_group_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare p jsonb; v_ccy text; v_claimed int; v_open int; v_students int; v_rejected int;
        v_seats text; v_price text := ''; v_money text;
begin
  p := bestie_preview_run(p_group_id);
  if p is null then return null; end if;
  v_ccy := p ->> 'currency';
  v_claimed := (p ->> 'claimed')::int; v_open := (p ->> 'unclaimed')::int;
  v_students := (p ->> 'students')::int; v_rejected := (p ->> 'rejected')::int;

  v_seats := v_claimed || ' of your ' || (p ->> 'group_size') || ' seats '
             || case when v_claimed = 1 then 'is' else 'are' end || ' claimed and '
             || v_open || ' ' || case when v_open = 1 then 'is' else 'are' end || ' not. '
             || case when v_open = 1 then 'The unclaimed seat goes back to the class at the cut-off.'
                     else 'The ' || v_open || ' unclaimed seats go back to the class at the cut-off.' end;

  if v_students >= 2 and (p ->> 'each_cents')::int = (p ->> 'was_each_cents')::int then
    v_price := 'The price stays ' || fmt_money((p ->> 'each_cents')::int, v_ccy) || ' each for the '
               || v_students || ' of you.';
  elsif v_students >= 2 then
    v_price := 'With ' || v_students || ' students in the group, the price becomes '
               || fmt_money((p ->> 'each_cents')::int, v_ccy) || ' each, in place of '
               || fmt_money((p ->> 'was_each_cents')::int, v_ccy) || '.';
  elsif v_students = 1 then
    v_price := 'With one student in the group, Bestie Pass does not apply, so that seat is the regular price, '
               || fmt_money((p ->> 'regular_cents')::int, v_ccy) || '.';
  end if;
  if v_students < 1 and v_rejected < 1 then
    v_price := 'No seat in the group is claimed, so nothing is charged for it.';
  end if;
  if v_rejected > 0 then
    v_price := btrim(v_price || ' ' || v_rejected || case when v_rejected = 1 then ' seat is' else ' seats are' end
               || ' the regular price, ' || fmt_money((p ->> 'regular_cents')::int, v_ccy)
               || ' each, because the student ID was not accepted at the front desk.');
  end if;

  v_money := 'That comes to ' || fmt_money((p ->> 'settled_cents')::int, v_ccy) || ' in all. You have paid '
             || fmt_money((p ->> 'paid_cents')::int, v_ccy) || ', and all of it counts. ';
  if (p ->> 'credit_back_cents')::int > 0 then
    v_money := v_money || fmt_money((p ->> 'credit_back_cents')::int, v_ccy)
               || ' comes back to your account as studio credit.';
  elsif (p ->> 'owed_cents')::int > 0 then
    v_money := v_money || 'That leaves ' || fmt_money((p ->> 'owed_cents')::int, v_ccy) || ' to pay.';
    if (p ->> 'credit_applied_cents')::int > 0 and (p ->> 'due_cents')::int = 0 then
      v_money := v_money || ' Your ' || fmt_money((p ->> 'credit_avail_cents')::int, v_ccy)
                 || ' studio credit covers it, so there is nothing more to pay once you confirm it on your Bestie page.';
    elsif (p ->> 'credit_applied_cents')::int > 0 then
      v_money := v_money || ' ' || fmt_money((p ->> 'credit_applied_cents')::int, v_ccy)
                 || ' of your studio credit is used first, which leaves '
                 || fmt_money((p ->> 'due_cents')::int, v_ccy) || ' to pay.';
    end if;
  else
    v_money := v_money || 'There is nothing more to pay and nothing comes back.';
  end if;

  return jsonb_build_object(
    'open_seats', case when v_open = 1 then '1 seat is' else v_open || ' seats are' end,
    'cutoff_when', p ->> 'cutoff_when',
    'seats_line', v_seats, 'price_line', v_price, 'money_line', v_money,
    'unclaimed', v_open);
end $$;

-- 9 (e). The page notice: from the heads-up moment (the payment for a late
-- group) until the cut-off, while a seat is unclaimed. Null otherwise.
create function bestie_headsup_notice_run(p_group_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; c record; h record; l jsonb;
begin
  select * into g from bestie_groups where id = p_group_id;
  if g.id is null or g.status <> 'paid' or g.settled_at is not null then return null; end if;
  select * into c from bestie_cutoff_run(g.id);
  select * into h from bestie_headsup_at_run(g.id);
  if c.cutoff_at is null or c.cutoff_at <= now()
     or h.notice_from is null or h.notice_from > now() then
    return null;
  end if;
  l := bestie_headsup_lines_run(g.id);
  if l is null or (l ->> 'unclaimed')::int < 1 then return null; end if;
  return jsonb_build_object(
    'cutoff_when', l ->> 'cutoff_when',
    'lines', jsonb_build_array(l ->> 'seats_line', l ->> 'price_line', l ->> 'money_line'));
end $$;

-- 9 (a), 9 (f). One look per group. Sends only while a seat is unclaimed and the
-- cut-off is still ahead. The look is stamped either way, so it is never repeated.
create function bestie_headsup_send_run(p_group_id uuid)
returns text language plpgsql security definer set search_path to 'public' as $$
declare g bestie_groups%rowtype; o class_occurrences%rowtype; c record; l jsonb; v_out text := 'skipped';
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null or g.headsup_at is not null then return 'done'; end if;
  if g.status <> 'paid' or g.settled_at is not null then return 'not_due'; end if;
  select * into o from class_occurrences where id = g.occurrence_id;
  select * into c from bestie_cutoff_run(g.id);
  l := bestie_headsup_lines_run(g.id);
  if g.host_member_id is not null and o.id is not null and o.status = 'scheduled'
     and c.cutoff_at is not null and c.cutoff_at > now()
     and l is not null and (l ->> 'unclaimed')::int >= 1 and g.share_token is not null then
    perform queue_notification(g.studio_id, g.host_member_id, 'bestie_headsup',
      jsonb_build_object(
        'class_name', coalesce(o.name, 'your class'),
        'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
        'cutoff_when', l ->> 'cutoff_when',
        'open_seats', l ->> 'open_seats',
        'seats_line', l ->> 'seats_line',
        'price_line', l ->> 'price_line',
        'money_line', l ->> 'money_line',
        'share_url', member_portal_url(g.studio_id, '/bestie/join/' || g.share_token),
        'bestie_url', member_portal_url(g.studio_id, '/bestie')),
      'bestie_headsup:' || g.id::text);
    v_out := 'sent';
  end if;
  update bestie_groups
     set headsup_at = now(),
         headsup_sent_at = case when v_out = 'sent' then now() else headsup_sent_at end,
         updated_at = now()
   where id = g.id;
  return v_out;
end $$;

-- ---- 5. Re-issued, newest definition, only the marked lines changed ---------------
-- The two begins return one more column, so they are dropped and made again.
-- Their grants are put back in section 7.
drop function bestie_begin(uuid, uuid, integer);
CREATE FUNCTION public.bestie_begin(p_studio_id uuid, p_occurrence_id uuid, p_size integer)
 RETURNS TABLE(purchase_id uuid, group_id uuid, amount_cents integer, currency character, credit_applied_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member members%rowtype; v_occ class_occurrences%rowtype;
        v_each int; v_amount int; v_ccy char(3); v_free int; v_gid uuid; v_pid uuid; i int;
        v_applied int := 0; v_due int;  -- Decision 151, build 6
begin
  select * into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member.id is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  if not bestie_on_run(p_studio_id) then
    raise exception 'Bestie Pass is not available right now.' using errcode = 'PT409';
  end if;
  if not exists (select 1 from studio_payment_providers
                  where studio_id = p_studio_id and provider = 'xendit') then
    raise exception 'This studio is not set up to take online payments.' using errcode = 'PT409';
  end if;
  if p_size is null or p_size < 2 or p_size > 6 then
    raise exception 'A Bestie group is 2 to 6 students.' using errcode = 'PT409';
  end if;
  -- 4 (e): the host takes seat one, so the host signs first.
  if not coalesce(member_waiver_current(v_member.id, p_studio_id), false) then
    raise exception 'Please sign the waiver first.' using errcode = 'PT409', detail = 'waiver';
  end if;

  -- One open checkout per host: an older one stops holding seats.
  update bestie_groups set status = 'abandoned', hold_until = null, updated_at = now()
   where host_member_id = v_member.id and status = 'pending';

  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if v_occ.id is null or v_occ.studio_id <> p_studio_id then
    raise exception 'We could not find that class.' using errcode = 'PT404';
  end if;
  if v_occ.status <> 'scheduled' or v_occ.starts_at <= now()
     or coalesce(v_occ.is_private, false) or coalesce(v_occ.hidden_from_members, false)
     or v_occ.creator_campaign_id is not null
     or not month_published(p_studio_id, v_occ.starts_at) then
    raise exception 'That class cannot be booked.' using errcode = 'PT409';
  end if;
  if coalesce(studio_hides_unstaffed(p_studio_id), false) and v_occ.staffing <> 'assigned'
     and not class_open_without_coach(v_occ.studio_id, v_occ.starts_at, v_occ.booked_count) then
    raise exception 'That class cannot be booked yet.' using errcode = 'PT409';
  end if;
  -- A free first class on this class is replaced by the Bestie seat (3 (i)).
  if exists (select 1 from bookings b
              where b.occurrence_id = p_occurrence_id and b.member_id = v_member.id
                and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                and b.payment_source is distinct from 'comp') then
    raise exception 'You are already booked on that class.' using errcode = 'PT409';
  end if;
  if exists (select 1 from bestie_groups g
              where g.occurrence_id = p_occurrence_id and g.host_member_id = v_member.id
                and g.status = 'paid') then
    raise exception 'You already have a Bestie group on that class.' using errcode = 'PT409';
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < p_size then
    raise exception 'That class has % spaces left, and your group needs %.', greatest(v_free, 0), p_size
      using errcode = 'PT409';
  end if;

  v_each   := bestie_price_each_run(p_studio_id, p_size);
  v_amount := v_each * p_size;
  select st.currency into v_ccy from studios st where st.id = p_studio_id;
  if coalesce(v_amount, 0) <= 0 then
    raise exception 'Bestie Pass has no price set.' using errcode = 'PT409';
  end if;

  insert into bestie_groups (studio_id, host_member_id, occurrence_id, group_size,
                             price_each_cents, amount_cents, currency, status, hold_until)
  values (p_studio_id, v_member.id, p_occurrence_id, p_size, v_each, v_amount, v_ccy,
          'pending', now() + interval '30 minutes')
  returning id into v_gid;
  for i in 1 .. p_size loop
    insert into bestie_seats (studio_id, group_id, seat_no, is_host)
    values (p_studio_id, v_gid, i, i = 1);
  end loop;

  -- Decision 151, build 6 (9 (j)): the host's studio credit, by the rule of plan
  -- checkout (Decision 103). All of it with no Xendit page (103 (f)), or up to
  -- the price less the processor minimum. With no credit this is as before.
  select s.applied, s.due into v_applied, v_due
    from bestie_credit_split_run(reservation_credit_available(p_studio_id, v_member.id), v_amount) s;

  insert into xendit_purchases (studio_id, member_id, amount_cents, currency, bestie_group_id,
                                credit_applied_cents)
  values (p_studio_id, v_member.id, case when v_due = 0 then v_amount else v_due end, v_ccy, v_gid,
          v_applied)
  returning id into v_pid;

  if v_due = 0 then
    perform xendit_activate_success_internal(v_pid, null, 'credit');
  end if;
  return query select v_pid, v_gid, v_due, v_ccy, v_applied;
end $function$;

drop function bestie_topup_begin(uuid);
CREATE FUNCTION public.bestie_topup_begin(p_group_id uuid)
 RETURNS TABLE(purchase_id uuid, amount_cents integer, currency character, credit_applied_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g bestie_groups%rowtype; v_pid uuid;
        v_applied int := 0; v_due int;  -- Decision 151, build 6
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null or not exists (
       select 1 from members m where m.id = g.host_member_id and m.user_id = auth.uid()) then
    raise exception 'that is not your group' using errcode = 'PT403';
  end if;
  if g.status <> 'paid' or g.settled_at is null or g.owed_cents <= 0 then
    raise exception 'Nothing is owed on that group.' using errcode = 'PT409';
  end if;
  if not exists (select 1 from studio_payment_providers
                  where studio_id = g.studio_id and provider = 'xendit') then
    raise exception 'This studio is not set up to take online payments.' using errcode = 'PT409';
  end if;
  -- Decision 151, build 6 (9 (k), amending 6 (h)): credit on the host's account
  -- is used first, by the rule of checkout. All of it with no Xendit page, or up
  -- to the amount owed less the processor minimum.
  select s.applied, s.due into v_applied, v_due
    from bestie_credit_split_run(reservation_credit_available(g.studio_id, g.host_member_id), g.owed_cents) s;
  insert into xendit_purchases (studio_id, member_id, amount_cents, currency, bestie_group_id,
                                credit_applied_cents)
  values (g.studio_id, g.host_member_id, case when v_due = 0 then g.owed_cents else v_due end,
          g.currency, g.id, v_applied)
  returning id into v_pid;
  if v_due = 0 then
    perform xendit_activate_success_internal(v_pid, null, 'credit');
  end if;
  return query select v_pid, v_due, g.currency, v_applied;
end $function$;

CREATE OR REPLACE FUNCTION public.bestie_activate_run(p_group_id uuid, p_payment_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare g bestie_groups%rowtype; v_occ class_occurrences%rowtype; v_host members%rowtype;
        v_own int; v_free int; v_bk uuid; v_rel jsonb; v_token text; v_freed int := 0;
        v_note text := '';  -- Decision 151, build 6
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null then return 'unknown_group'; end if;
  -- Decision 151, build 3: a payment on a group that is already settled is the
  -- difference (3 (e)); one on a group the host cancelled becomes studio credit.
  if g.status = 'cancelled' or (g.status = 'paid' and g.settled_at is not null) then
    return bestie_topup_paid_run(g.id, p_payment_id);
  end if;
  if g.status in ('paid', 'credited') then return 'already_' || g.status; end if;

  select * into v_occ from class_occurrences where id = g.occurrence_id for update;
  select * into v_host from members where id = g.host_member_id;

  -- This group's own live hold is already inside occurrence_seats_held.
  v_own := case when g.status = 'pending' and g.hold_until > now() then g.group_size else 0 end;
  v_free := coalesce(v_occ.capacity, 0) - occurrence_seats_taken(v_occ.id)
            - occurrence_seats_held(v_occ.id) + v_own;
  -- The host's own free first class on this class gives its seat back.
  if v_host.id is not null and exists (
       select 1 from bookings b
        where b.occurrence_id = v_occ.id and b.member_id = v_host.id
          and b.payment_source = 'comp' and b.status in ('booked', 'pending_payment')
          and exists (select 1 from guest_passes gp
                       where gp.guest_booking_id = b.id and gp.host_member_id is null)) then
    v_freed := 1;
  end if;

  if v_host.id is null or v_occ.id is null or v_occ.status <> 'scheduled'
     or v_occ.starts_at <= now() or v_free + v_freed < g.group_size
     or exists (select 1 from bookings b
                 where b.occurrence_id = v_occ.id and b.member_id = v_host.id
                   and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                   and b.payment_source is distinct from 'comp') then
    update bestie_groups
       set status = 'credited', hold_until = null, payment_id = p_payment_id,
           paid_at = now(), updated_at = now()
     where id = g.id;
    if v_host.id is not null then
      insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
      values (g.studio_id, v_host.id, g.amount_cents, g.currency, 'bestie_lost_seat', p_payment_id);
      perform queue_notification(g.studio_id, v_host.id, 'bestie_lost_seat',
        jsonb_build_object('amount', fmt_money(g.amount_cents, g.currency),
          'class_name', coalesce(v_occ.name, 'your class')),
        'bestie_lost_seat:' || g.id::text);
    end if;
    return 'credited';
  end if;

  v_token := encode(gen_random_bytes(18), 'hex');
  update bestie_groups
     set status = 'paid', hold_until = null, share_token = v_token,
         payment_id = p_payment_id, paid_at = now(), updated_at = now()
   where id = g.id;

  v_rel := bestie_release_free_first_run(g.studio_id, v_host.id);

  insert into bookings (studio_id, occurrence_id, member_id, status, source, payment_source)
  values (g.studio_id, v_occ.id, v_host.id, 'booked', 'member'::booking_source, 'group')
  returning id into v_bk;
  update bestie_seats
     set booking_id = v_bk, member_id = v_host.id, claimed_at = now()
   where group_id = g.id and seat_no = 1;
  update class_occurrences set booked_count = booked_count + 1 where id = v_occ.id;
  perform confirm_provisional_seats_run(v_occ.id);

  -- Decision 151, build 6 (9 (l)): one sentence when studio credit paid part or
  -- all of it. Empty with no credit, so the email reads exactly as before.
  v_note := bestie_paid_credit_words_run(
    (select x.credit_applied_cents from xendit_purchases x
      where x.bestie_group_id = g.id order by x.created_at, x.id limit 1),
    g.amount_cents, g.currency);

  perform queue_notification(g.studio_id, v_host.id, 'bestie_host_paid',
    jsonb_build_object(
      'class_name', v_occ.name,
      'bestie_when', bestie_when_run(v_occ.starts_at, g.studio_id),
      'group_size', g.group_size::text,
      'amount', fmt_money(g.amount_cents, g.currency),
      'price_each', fmt_money(g.price_each_cents, g.currency),
      'share_url', member_portal_url(g.studio_id, '/bestie/join/' || v_token),
      'free_note_text', case when bestie_free_note_run(v_rel, g.currency) = '' then ''
                             else E'\n\n' || bestie_free_note_run(v_rel, g.currency) end
                        || case when v_note = '' then '' else E'\n\n' || v_note end,
      'free_note_html', case when bestie_free_note_run(v_rel, g.currency) = '' then ''
                             else '<p>' || bestie_free_note_run(v_rel, g.currency) || '</p>' end
                        || case when v_note = '' then '' else '<p>' || v_note || '</p>' end),
    'bestie_host_paid:' || g.id::text);
  return 'paid';
end $function$;

CREATE OR REPLACE FUNCTION public.bestie_topup_paid_run(p_group_id uuid, p_payment_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g bestie_groups%rowtype; v_amt int; v_ccy char(3); o class_occurrences%rowtype;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  select amount_cents, currency into v_amt, v_ccy from payments where id = p_payment_id;
  if g.id is null or coalesce(v_amt, 0) <= 0 then return 'nothing'; end if;
  if g.status = 'cancelled' then
    if g.host_member_id is not null then
      insert into member_credits (studio_id, member_id, amount_cents, currency, reason, payment_id)
      values (g.studio_id, g.host_member_id, v_amt, g.currency, 'bestie_group_cancelled', p_payment_id);
    end if;
    return 'credited';
  end if;
  update bestie_groups set extra_paid_cents = extra_paid_cents + v_amt, updated_at = now()
   where id = g.id;
  perform bestie_balance_run(g.id, 'bestie_settled');
  -- Decision 151, build 6: the "difference paid" email is queued by
  -- bestie_purchase_done_run, once the credit used with this payment is known.
  -- Same key and, with no credit, the same words.
  return 'topup';
end $function$;

CREATE OR REPLACE FUNCTION public.bestie_settle_run(p_group_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g bestie_groups%rowtype; o class_occurrences%rowtype; c record;
        v_released int := 0; v_credit int; v_claimed int;
begin
  select * into g from bestie_groups where id = p_group_id for update;
  if g.id is null then return 'unknown_group'; end if;
  if g.status <> 'paid' then return 'not_paid'; end if;
  if g.settled_at is not null then return 'already_settled'; end if;
  select * into c from bestie_cutoff_run(g.id);
  if c.cutoff_at is null or c.cutoff_at > now() then return 'not_yet'; end if;
  select * into o from class_occurrences where id = g.occurrence_id for update;

  delete from bestie_seats where group_id = g.id and booking_id is null;
  get diagnostics v_released = row_count;

  update bestie_groups
     set settled_at = now(), settle_kind = c.kind, released_seats = v_released,
         reminder_at = c.reminder_at, updated_at = now()
   where id = g.id;
  v_credit := bestie_balance_run(g.id, 'bestie_settled');
  select * into g from bestie_groups where id = p_group_id;

  select count(*) into v_claimed
    from bestie_seats bs join bookings b on b.id = bs.booking_id
   where bs.group_id = g.id and b.status in ('booked', 'attended', 'no_show');

  if g.host_member_id is not null then
    if v_credit > 0 then
      perform queue_notification(g.studio_id, g.host_member_id, 'bestie_credit_back',
        jsonb_build_object(
          'class_name', coalesce(o.name, 'your class'),
          'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
          'students', v_claimed::text,
          'released', v_released::text,
          'settled', fmt_money(g.settled_cents, g.currency),
          'amount', fmt_money(v_credit, g.currency)),
        'bestie_credit_back:' || g.id::text);
    elsif g.owed_cents > 0 and c.kind <> 'start' then
      perform queue_notification(g.studio_id, g.host_member_id, 'bestie_pay_difference',
        jsonb_build_object(
          'class_name', coalesce(o.name, 'your class'),
          'bestie_when', bestie_when_run(o.starts_at, g.studio_id),
          'students', v_claimed::text,
          'settled', fmt_money(g.settled_cents, g.currency),
          'paid', fmt_money(g.amount_cents + g.extra_paid_cents - g.credited_cents, g.currency),
          'amount', fmt_money(g.owed_cents, g.currency),
          'pay_url', member_portal_url(g.studio_id, '/bestie'))
          -- Decision 151, build 6 (9 (l)): one sentence when the host has credit.
          || bestie_credit_note_run(g.id),
        'bestie_pay_difference:' || g.id::text);
    end if;
  end if;

  if v_released > 0 and o.id is not null and o.status = 'scheduled' and o.starts_at > now() then
    perform offer_waitlist_seat(o.id);
  end if;
  return 'settled';
end $function$;

CREATE OR REPLACE FUNCTION public.bestie_settle_sweep()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; v_settled int := 0; v_reminded int := 0; o class_occurrences%rowtype;
        v_heads int := 0;  -- Decision 151, build 6
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for r in
    select g.id from bestie_groups g
      join class_occurrences oc on oc.id = g.occurrence_id
     where g.status = 'paid' and g.settled_at is null
       and oc.starts_at > now() - interval '2 days'
       and (select c.cutoff_at from bestie_cutoff_run(g.id) c) <= now()
     order by oc.starts_at, g.id
  loop
    if bestie_settle_run(r.id) = 'settled' then v_settled := v_settled + 1; end if;
  end loop;

  for r in
    select g.* from bestie_groups g
      join class_occurrences oc on oc.id = g.occurrence_id
     where g.status = 'paid' and g.settled_at is not null and g.owed_cents > 0
       and g.reminder_at is not null and g.reminder_at <= now()
       and g.reminder_sent_at is null and oc.starts_at > now()
       and g.host_member_id is not null
     order by oc.starts_at, g.id
  loop
    select * into o from class_occurrences where id = r.occurrence_id;
    perform queue_notification(r.studio_id, r.host_member_id, 'bestie_pay_difference_reminder',
      jsonb_build_object(
        'class_name', coalesce(o.name, 'your class'),
        'bestie_when', bestie_when_run(o.starts_at, r.studio_id),
        'amount', fmt_money(r.owed_cents, r.currency),
        'pay_url', member_portal_url(r.studio_id, '/bestie'))
        -- Decision 151, build 6 (9 (l)): one sentence when the host has credit.
        || bestie_credit_note_run(r.id),
      'bestie_pay_difference_reminder:' || r.id::text);
    update bestie_groups set reminder_sent_at = now(), updated_at = now() where id = r.id;
    v_reminded := v_reminded + 1;
  end loop;

  -- Decision 151, build 6 (9 (a) to 9 (h)): the one heads-up. Each group is
  -- looked at once, at the first run at or after its moment, after the settling
  -- above, so a group already at its cut-off is never told.
  for r in
    select g.id from bestie_groups g
      join class_occurrences oc on oc.id = g.occurrence_id
     where g.status = 'paid' and g.settled_at is null and g.headsup_at is null
       and oc.starts_at > now()
       and (select h.send_at from bestie_headsup_at_run(g.id) h) <= now()
     order by oc.starts_at, g.id
  loop
    if bestie_headsup_send_run(r.id) = 'sent' then v_heads := v_heads + 1; end if;
  end loop;
  return jsonb_build_object('settled', v_settled, 'reminded', v_reminded, 'headsup', v_heads);
end $function$;

CREATE OR REPLACE FUNCTION public.bestie_group_money(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid;
begin
  select id into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', g.id,
             'cutoff_at', c.cutoff_at,
             'cutoff_when', bestie_when_run(c.cutoff_at, g.studio_id),
             'settled', g.settled_at is not null,
             'settled_cents', g.settled_cents,
             'paid_cents', g.amount_cents + g.extra_paid_cents - g.credited_cents,
             'owed_cents', g.owed_cents,
             'credited_cents', g.credited_cents,
             'released_seats', g.released_seats,
             'can_pay', g.settled_at is not null and g.owed_cents > 0
                        and exists (select 1 from studio_payment_providers pp
                                     where pp.studio_id = g.studio_id and pp.provider = 'xendit'),
             'can_cancel', g.settled_at is null and c.cutoff_at > now() and o.starts_at > now(),
             -- Decision 151, build 6: the credit that paying now would use (9 (k), 9 (l)),
             -- and the heads-up lines while they apply (9 (e)).
             'pay_credit_cents', (select s.applied from bestie_credit_split_run(
                                    reservation_credit_available(g.studio_id, g.host_member_id), g.owed_cents) s),
             'pay_due_cents', (select s.due from bestie_credit_split_run(
                                 reservation_credit_available(g.studio_id, g.host_member_id), g.owed_cents) s),
             'credit_used_cents', g.credit_used_cents,
             'headsup', bestie_headsup_notice_run(g.id),
             'currency', g.currency)
             order by o.starts_at, g.id), '[]'::jsonb)
      from bestie_groups g
      join class_occurrences o on o.id = g.occurrence_id
      cross join lateral bestie_cutoff_run(g.id) c
     where g.studio_id = p_studio_id and g.host_member_id = v_member
       and g.status = 'paid'
       and o.starts_at > now() - interval '1 day');
end $function$;

CREATE OR REPLACE FUNCTION public.bestie_offer(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member members%rowtype; v_set studio_settings%rowtype; v_ccy char(3); v_hide boolean;
begin
  select * into v_member from members where studio_id = p_studio_id and user_id = auth.uid();
  if v_member.id is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select * into v_set from studio_settings where studio_id = p_studio_id;
  select st.currency into v_ccy from studios st where st.id = p_studio_id;
  v_hide := coalesce(studio_hides_unstaffed(p_studio_id), false);

  if not bestie_on_run(p_studio_id) then
    return jsonb_build_object('on', false);
  end if;

  return jsonb_build_object(
    'on', true,
    'currency', v_ccy,
    'price_pair_cents', bestie_price_each_run(p_studio_id, 2),
    'price_group_cents', bestie_price_each_run(p_studio_id, 3),
    'regular_cents', bestie_regular_price_run(p_studio_id),
    -- Decision 151, build 6 (9 (l)): the host's studio credit, shown before paying.
    'credit_cents', greatest(coalesce(reservation_credit_available(p_studio_id, v_member.id), 0), 0),
    'ends_on', v_set.bestie_ends_on,
    'waiver_ok', coalesce(member_waiver_current(v_member.id, p_studio_id), false),
    'online', exists (select 1 from studio_payment_providers
                       where studio_id = p_studio_id and provider = 'xendit'),
    'classes', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', c.id, 'name', c.name, 'starts_at', c.starts_at,
               'instructor', c.instructor, 'free', c.free)
               order by c.starts_at, c.id), '[]'::jsonb)
        from (
          select o.id, o.name, o.starts_at,
                 split_part(coalesce(i.display_name, ''), ' ', 1) as instructor,
                 o.capacity - occurrence_seats_taken(o.id) - occurrence_seats_held(o.id) as free
            from class_occurrences o
            left join instructors i on i.id = o.instructor_id
           where o.studio_id = p_studio_id
             and o.status = 'scheduled'
             and o.starts_at > now()
             and o.starts_at < now() + interval '45 days'
             and not coalesce(o.is_private, false)
             and not coalesce(o.hidden_from_members, false)
             and o.creator_campaign_id is null
             and month_published(p_studio_id, o.starts_at)
             and (not v_hide or o.staffing = 'assigned'
                  or class_open_without_coach(o.studio_id, o.starts_at, o.booked_count))
             and not exists (select 1 from bookings b
                              where b.occurrence_id = o.id and b.member_id = v_member.id
                                and b.status in ('booked','waitlisted','attended','no_show','pending_payment')
                                and b.payment_source is distinct from 'comp')
        ) c
       where c.free >= 2));
end $function$;

CREATE OR REPLACE FUNCTION public.bestie_sales_stats(p_studio_id uuid, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tz text; v_ccy text; v_first timestamptz; v jsonb;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers see Bestie Pass results' using errcode = 'PT403';
  end if;
  select st.timezone, st.currency into v_tz, v_ccy from studios st where st.id = p_studio_id;
  select ss.bestie_first_enabled_at into v_first from studio_settings ss where ss.studio_id = p_studio_id;
  if v_first is null then
    return jsonb_build_object('shown', false);
  end if;

  with g as (
    select bg.*, o.starts_at as class_at
      from bestie_groups bg
      join class_occurrences o on o.id = bg.occurrence_id
     where bg.studio_id = p_studio_id
       and bg.status in ('paid', 'cancelled')
       and bg.paid_at is not null
       and (p_from is null or (bg.paid_at at time zone v_tz)::date >= p_from)
       and (p_to   is null or (bg.paid_at at time zone v_tz)::date <= p_to)
  ),
  seated as (
    -- Everyone seated, the host included (7 (a)).
    select distinct s.member_id, g.class_at
      from g join bestie_seats s on s.group_id = g.id
     where g.status = 'paid' and s.booking_id is not null and s.member_id is not null
  ),
  back as (
    -- 7 (b): any plan, or any booking that is not a Bestie seat and not a free
    -- class, within 60 days after the Bestie class starts.
    select distinct sd.member_id
      from seated sd
     where exists (select 1 from memberships ms
                    where ms.studio_id = p_studio_id and ms.member_id = sd.member_id
                      and ms.created_at > sd.class_at
                      and ms.created_at <= sd.class_at + interval '60 days')
        or exists (select 1 from bookings b
                    where b.studio_id = p_studio_id and b.member_id = sd.member_id
                      and b.booked_at > sd.class_at
                      and b.booked_at <= sd.class_at + interval '60 days'
                      and b.status in ('booked', 'attended', 'no_show', 'late_cancelled')
                      and b.payment_source is not null
                      and b.payment_source <> 'comp'
                      and not exists (select 1 from bestie_seats bs where bs.booking_id = b.id))
  )
  select jsonb_build_object(
    'shown', true,
    'currency', v_ccy,
    'groups', (select count(*) from g where g.status = 'paid'),
    'cancelled', (select count(*) from g where g.status = 'cancelled'),
    'students', (select count(*) from g join bestie_seats s on s.group_id = g.id
                  where g.status = 'paid' and s.booking_id is not null),
    -- Decision 151, build 6 (9 (p)): only new money is income. Credit used is its
    -- own line, and credit given back is first set against credit used on the
    -- same group. With no credit used this is the figure it was.
    'income_cents', coalesce((select sum(coalesce(g.amount_cents, 0) + coalesce(g.extra_paid_cents, 0)
                                         - coalesce(g.credit_used_cents, 0)
                                         - greatest(coalesce(g.credited_cents, 0)
                                                    - coalesce(g.credit_used_cents, 0), 0)) from g), 0),
    'credit_used_cents', coalesce((select sum(coalesce(g.credit_used_cents, 0)) from g), 0),
    'credit_cents', coalesce((select sum(coalesce(g.credited_cents, 0)) from g), 0),
    'owed_cents', coalesce((select sum(coalesce(g.owed_cents, 0)) from g where g.status = 'paid'), 0),
    'people', (select count(distinct member_id) from seated),
    'returned', (select count(*) from back),
    'flyer_groups', (select count(*) from g where g.status = 'paid' and g.source = 'flyer'),
    'flyer_signups', (select count(*) from bestie_sources bs
                       where bs.studio_id = p_studio_id and bs.tag = 'flyer' and bs.is_new
                         and (p_from is null or (bs.noted_at at time zone v_tz)::date >= p_from)
                         and (p_to   is null or (bs.noted_at at time zone v_tz)::date <= p_to))
  ) into v;
  return v;
end;
$function$;

-- ---- 6. Emails -------------------------------------------------------------------
-- The heads-up: the studio-neutral wording first, then Reform's own.
insert into notification_templates (key, subject, text_body, html_body, note) values
('bestie_headsup', '{first_name}, {open_seats} still open in your Bestie group',
'Hi {first_name},

Your Bestie Pass for {class_name} on {bestie_when} is settled on {cutoff_when}. Here is where your group stands right now, and what happens then if nothing changes.

{seats_line}

{price_line}

{money_line}

Your besties can still claim a seat until then, and each claim changes these figures. Here is your link to send them again:

{share_url}

Share my link again: {bestie_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p>
<p>Your Bestie Pass for {class_name} on {bestie_when} is settled on {cutoff_when}. Here is where your group stands right now, and what happens then if nothing changes.</p>
<p>{seats_line}</p>
<p>{price_line}</p>
<p>{money_line}</p>
<p>Your besties can still claim a seat until then, and each claim changes these figures. Here is your link to send them again:</p>
<p>{share_url}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{bestie_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Share my link again</a></td></tr></table>
<p>See you soon!</p>
<p>{studio_name}</p>',
'Decision 151, build 6. To the host once, at the heads-up hour the day before class, while a seat is unclaimed. States what the cut-off will do as things stand.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, 'bestie_headsup', '{first_name}, {open_seats} still open in your Bestie group',
'Hi {first_name},

Your Bestie Pass for {class_name} on {bestie_when} is settled on {cutoff_when}. Here is where your group stands right now, and what happens then if nothing changes.

{seats_line}

{price_line}

{money_line}

Your besties can still claim a seat until then, and each claim changes these figures. Here is your link to send them again:

{share_url}

[Share my link again]({bestie_url}){button}

See you at the reformer!🎀

RPC Studio',
'Hi {first_name},

Your Bestie Pass for {class_name} on {bestie_when} is settled on {cutoff_when}. Here is where your group stands right now, and what happens then if nothing changes.

{seats_line}

{price_line}

{money_line}

Your besties can still claim a seat until then, and each claim changes these figures. Here is your link to send them again:

{share_url}

Share my link again: {bestie_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Your Bestie Pass for {class_name} on {bestie_when} is settled on {cutoff_when}. Here is where your group stands right now, and what happens then if nothing changes.</p>
<p>{seats_line}</p>
<p>{price_line}</p>
<p>{money_line}</p>
<p>Your besties can still claim a seat until then, and each claim changes these figures. Here is your link to send them again:</p>
<p>{share_url}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{bestie_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Share my link again</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'
  from studios s
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- 9 (l): "pay the difference" and its reminder gain one sentence, shown only
-- when the host has credit. The place is right after the pay link. A studio's
-- own wording is changed only where that exact place is still there.
update notification_templates
   set text_body = replace(text_body, '{pay_url}', '{pay_url}{credit_note_text}'),
       html_body = replace(html_body, '<p>{pay_url}</p>', '<p>{pay_url}</p>{credit_note_html}')
 where key in ('bestie_pay_difference', 'bestie_pay_difference_reminder')
   and position('{credit_note_text}' in text_body) = 0
   and position('{pay_url}' in text_body) > 0
   and position('<p>{pay_url}</p>' in html_body) > 0;

update notification_templates_overrides
   set body      = replace(body, '{pay_url}', '{pay_url}{credit_note_text}'),
       body_text = replace(body_text, '{pay_url}', '{pay_url}{credit_note_text}'),
       body_html = replace(body_html, '<p>{pay_url}</p>', '<p>{pay_url}</p>{credit_note_html}')
 where key in ('bestie_pay_difference', 'bestie_pay_difference_reminder')
   and position('{credit_note_text}' in coalesce(body, '')) = 0
   and position('{pay_url}' in coalesce(body, '')) > 0
   and position('{pay_url}' in coalesce(body_text, '')) > 0
   and position('<p>{pay_url}</p>' in coalesce(body_html, '')) > 0;

do $$
begin
  if (select count(*) from notification_templates
       where key in ('bestie_pay_difference', 'bestie_pay_difference_reminder')
         and position('{pay_url}{credit_note_text}' in text_body) > 0
         and position('<p>{pay_url}</p>{credit_note_html}' in html_body) > 0) <> 2 then
    raise exception 'the two pay the difference templates did not take the credit sentence';
  end if;
end $$;

-- ---- 7. Grants, by OID. Nothing here is reachable by anon. -------------------------
do $$
declare f record; n int := 0; v_cmd text;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('bestie_credit_split_run', 'bestie_paid_credit_words_run', 'bestie_credit_note_run',
                                'bestie_purchase_done_run', 'tg_bestie_purchase_done', 'bestie_headsup_at_run',
                                'bestie_preview_run', 'bestie_headsup_lines_run', 'bestie_headsup_notice_run',
                                'bestie_headsup_send_run',
                                'bestie_begin', 'bestie_topup_begin', 'bestie_activate_run', 'bestie_topup_paid_run',
                                'bestie_settle_run', 'bestie_settle_sweep', 'bestie_group_money', 'bestie_offer',
                                'bestie_sales_stats')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    -- Exactly the five that signed-in people reached before this migration.
    if f.proname in ('bestie_begin', 'bestie_topup_begin', 'bestie_group_money', 'bestie_offer',
                     'bestie_sales_stats') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 19 then raise exception 'expected 19 functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and (p.proname like 'bestie%' or p.proname like 'tg_bestie%')
              and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Bestie function is reachable by anon';
  end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('bestie_credit_split_run', 'bestie_paid_credit_words_run', 'bestie_credit_note_run',
                                'bestie_purchase_done_run', 'tg_bestie_purchase_done', 'bestie_headsup_at_run',
                                'bestie_preview_run', 'bestie_headsup_lines_run', 'bestie_headsup_notice_run',
                                'bestie_headsup_send_run', 'bestie_activate_run', 'bestie_topup_paid_run',
                                'bestie_settle_run', 'bestie_settle_sweep')
              and has_function_privilege('authenticated', p.oid, 'execute')) then
    raise exception 'an internal Bestie function is reachable by signed-in people';
  end if;
  -- Signed-in people reach exactly the fourteen Bestie functions they did before.
  if (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
        and p.proname like 'bestie%' and has_function_privilege('authenticated', p.oid, 'execute')) <> 14 then
    raise exception 'signed-in people should reach exactly fourteen Bestie functions';
  end if;
  -- Anon: exactly sixteen functions, as before.
  if (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
        and has_function_privilege('anon', p.oid, 'execute')) <> 16 then
    raise exception 'anon must reach exactly sixteen functions';
  end if;
  -- No new job, and the 5-minute job is what it was.
  select command into v_cmd from cron.job where jobname = 'studiior-every-5-min';
  if v_cmd is distinct from
     'select run_cron_group(array[''sweep_waitlist'',''sweep_cover_escalations'',''bestie_settle_sweep''])' then
    raise exception 'the 5-minute job is not what this migration expects: %', v_cmd;
  end if;
end $$;
