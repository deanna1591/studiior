-- creates: xendit_same_email_run(text,text), xendit_superseded_run(uuid), xendit_failed_notice_run(uuid,text), tg_xendit_purchase_supersedes(), xendit_reconcile_preview(timestamptz)
-- re-issues: queue_booking_reminder_run(uuid), xendit_fail_purchase_internal(uuid,text,text), xendit_reconcile_sweep(timestamptz)
--
-- Step 52, the P1 fixes from the Step 51 audit.
-- Decision 36 (b): a class reminder says "today" when the class is on the same
--   studio-local date as the send time, otherwise "tomorrow". Reform's
--   class_reminder text part gains {manage_link} after "Manage my booking".
-- Decision 118 (c): a purchase with no member never breaks the sweep.
--   - The purchase-failed email goes to the member, else to the buyer's email as
--     entered, else nothing is queued (queue_notification is never reached
--     without a recipient).
--   - It is held 2 hours. A successful purchase by the same buyer (same member,
--     or the same email ignoring case, Gmail dots, plus-tags and a one-letter
--     slip in the domain) of any plan within 24 hours after the failed attempt,
--     or of the same plan any time later, supersedes it: a held email is
--     cancelled (and its push skipped), and an attempt already superseded when it
--     fails sends nothing. Each writes an audit row "superseded by a later purchase".
--   - The reconcile sweep handles each row on its own: a row that still cannot
--     be handled is logged (xendit.reconcile_row_skipped) and skipped.
--   - xendit_reconcile_preview: read-only, service role only, what the sweep
--     would do now (for the hosted dry run).
-- Re-issues are the live definitions, byte-faithful except the marked lines.
-- No new client surface: anon stays sixteen.

-- -----------------------------------------------------------------------------
-- 1. Same buyer by email
-- -----------------------------------------------------------------------------
create or replace function xendit_same_email_run(p_a text, p_b text)
returns boolean
language plpgsql immutable set search_path = public as $$
declare
  a text := lower(btrim(coalesce(p_a, ''))); b text := lower(btrim(coalesce(p_b, '')));
  la text; lb text; da text; db text; i int := 1; j int := 1; edits int := 0;
begin
  if position('@' in a) = 0 or position('@' in b) = 0 then return false; end if;
  if normalize_email_key(a) = normalize_email_key(b) then return true; end if;
  la := split_part(split_part(a, '@', 1), '+', 1); da := split_part(a, '@', 2);
  lb := split_part(split_part(b, '@', 1), '+', 1); db := split_part(b, '@', 2);
  -- Gmail ignores dots; a misspelt gmail domain still means a Gmail address.
  if da like 'g%mail%' or db like 'g%mail%' then
    la := replace(la, '.', ''); lb := replace(lb, '.', '');
  end if;
  if la = '' or la <> lb or da = '' or db = '' then return false; end if;
  if da = db then return true; end if;
  -- the domains differ by one letter added, missing or changed
  if abs(length(da) - length(db)) > 1 then return false; end if;
  while i <= length(da) and j <= length(db) loop
    if substr(da, i, 1) <> substr(db, j, 1) then
      edits := edits + 1;
      if edits > 1 then return false; end if;
      if length(da) > length(db) then i := i + 1;
      elsif length(da) < length(db) then j := j + 1;
      else i := i + 1; j := j + 1; end if;
    else
      i := i + 1; j := j + 1;
    end if;
  end loop;
  edits := edits + (length(da) - i + 1) + (length(db) - j + 1);
  return edits <= 1;
end $$;

-- -----------------------------------------------------------------------------
-- 2. The later purchase that supersedes a failed plan attempt (or null)
-- -----------------------------------------------------------------------------
create or replace function xendit_superseded_run(p_purchase_id uuid)
returns uuid
language sql stable set search_path = public as $$
  select q.id
    from xendit_purchases p
    join xendit_purchases q
      on q.studio_id = p.studio_id and q.id <> p.id and q.status = 'succeeded'
     and q.plan_id is not null
     and coalesce(q.completed_at, q.updated_at) > p.created_at
     and (coalesce(q.completed_at, q.updated_at) <= p.created_at + interval '24 hours'
          or q.plan_id = p.plan_id)
   where p.id = p_purchase_id and p.plan_id is not null
     and (coalesce(p.member_id = q.member_id, false)
          or coalesce(p.member_id = q.claimed_member_id, false)
          or exists (
            select 1
              from unnest(array[p.buyer_email,
                                (select m.email from members m where m.id = p.member_id)]) pe(e),
                   unnest(array[q.buyer_email,
                                (select m.email from members m where m.id = q.member_id),
                                (select m.email from members m where m.id = q.claimed_member_id)]) qe(e)
             where xendit_same_email_run(pe.e, qe.e)))
   order by coalesce(q.completed_at, q.updated_at)
   limit 1
$$;

-- -----------------------------------------------------------------------------
-- 3. The purchase-failed email: a recipient or nothing, held 2 hours
-- -----------------------------------------------------------------------------
create or replace function xendit_failed_notice_run(p_purchase_id uuid, p_plan_name text)
returns uuid
language plpgsql security definer set search_path = public as $$
declare p xendit_purchases%rowtype; v_sup uuid; v_payload jsonb;
begin
  select * into p from xendit_purchases where id = p_purchase_id;
  if not found then return null; end if;

  v_sup := xendit_superseded_run(p.id);
  if v_sup is not null then
    insert into audit_logs (studio_id, action, entity_table, entity_id, after)
    values (p.studio_id, 'xendit.purchase_superseded', 'xendit_purchases', p.id,
            jsonb_build_object('note', 'superseded by a later purchase', 'superseded_by', v_sup,
                               'email', 'not sent'));
    return null;
  end if;

  v_payload := jsonb_build_object('plan_name', p_plan_name);
  if p.member_id is null then
    if nullif(btrim(coalesce(p.buyer_email, '')), '') is null then
      return null;   -- no member and no address: nothing is queued
    end if;
    v_payload := v_payload || jsonb_build_object('to_email', btrim(p.buyer_email));
  end if;

  return queue_notification(p.studio_id, p.member_id, 'xendit_purchase_failed', v_payload,
                            'xendit_failed:' || p.id::text, now() + interval '2 hours');
end $$;

-- -----------------------------------------------------------------------------
-- 4. A success cancels any held purchase-failed email it supersedes
-- -----------------------------------------------------------------------------
create or replace function tg_xendit_purchase_supersedes()
returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  if new.status <> 'succeeded' or new.plan_id is null then return null; end if;
  if tg_op = 'UPDATE' and old.status = 'succeeded' then return null; end if;
  for r in
    select n.id as nid, substr(n.dedupe_key, 15)::uuid as fid
      from notifications n
     where n.studio_id = new.studio_id and n.template_key = 'xendit_purchase_failed'
       and n.status = 'scheduled'
       and n.dedupe_key ~ '^xendit_failed:[0-9a-f-]{36}$'
  loop
    if xendit_superseded_run(r.fid) is not null then
      update notifications set status = 'cancelled'
       where id = r.nid and status = 'scheduled';
      update push_outbox set status = 'skipped', skip_reason = 'superseded by a later purchase', done_at = now()
       where notification_id = r.nid and status = 'scheduled';
      insert into audit_logs (studio_id, action, entity_table, entity_id, after)
      values (new.studio_id, 'xendit.purchase_superseded', 'xendit_purchases', r.fid,
              jsonb_build_object('note', 'superseded by a later purchase', 'superseded_by', new.id,
                                 'email', 'held email cancelled', 'notification_id', r.nid));
    end if;
  end loop;
  return null;
end $$;

drop trigger if exists xendit_purchase_supersedes on xendit_purchases;
create trigger xendit_purchase_supersedes
  after insert or update of status on xendit_purchases
  for each row execute function tg_xendit_purchase_supersedes();

-- -----------------------------------------------------------------------------
-- 5. What the sweep would do now (read-only, for the dry run)
-- -----------------------------------------------------------------------------
create or replace function xendit_reconcile_preview(p_now timestamptz default now())
returns table (purchase_id uuid, studio_id uuid, started_at timestamptz, plan_name text,
               has_member boolean, outcome text, recipient text, superseded_by uuid)
language sql stable security definer set search_path = public as $$
  select x.id, x.studio_id, x.created_at,
         coalesce(mp.name, pr.name),
         x.member_id is not null,
         case
           when x.kind in ('save', 'renewal') then 'expire; no email (' || x.kind || ')'
           when x.booking_id is not null then 'expire; release the held seat; no email'
           when x.private_occurrence_id is not null then 'expire; release the private; no email'
           when x.gift_card_id is not null then 'expire; void the pending gift card; no email'
           when sup.id is not null then 'expire silently; superseded by a later purchase'
           when x.member_id is not null then 'expire; purchase-failed email to the member, held 2 hours'
           when nullif(btrim(coalesce(x.buyer_email, '')), '') is not null
             then 'expire; purchase-failed email to the buyer, held 2 hours'
           else 'expire; no email (no member and no address)'
         end,
         case
           when x.kind in ('save', 'renewal') or x.booking_id is not null
             or x.private_occurrence_id is not null or x.gift_card_id is not null
             or sup.id is not null then null
           when x.member_id is not null then (select m.email from members m where m.id = x.member_id)
           else nullif(btrim(coalesce(x.buyer_email, '')), '')
         end,
         sup.id
    from xendit_purchases x
    left join membership_plans mp on mp.id = x.plan_id
    left join product_orders po on po.id = x.product_order_id
    left join products pr on pr.id = po.product_id
    left join lateral (select xendit_superseded_run(x.id) as id) sup on true
   where x.status = 'pending' and x.created_at < p_now - interval '2 hours'
   order by x.created_at
$$;

-- -----------------------------------------------------------------------------
-- 6. Re-issues
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.queue_booking_reminder_run(p_booking_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Decision 128 (c): the class reminder (or a creator session's own reminder),
-- moved here unchanged from queue_booking_notifications so a rebook can queue
-- it for the new class. Ignores studiior.suppress_booking_email on purpose:
-- rebook sets it to hold back the booking confirmation, not the reminder.
declare
  b bookings%rowtype; o class_occurrences%rowtype;
  st studio_settings%rowtype; s studios%rowtype;
  v_where text; n int := 0; v_remind timestamptz;
  v_manage text;
  v_fmt text;
begin
  select * into b from bookings where id = p_booking_id;
  if not found or b.status <> 'booked' then return 0; end if;

  select * into o  from class_occurrences where id = b.occurrence_id;
  select * into s  from studios            where id = b.studio_id;
  select * into st from studio_settings    where studio_id = b.studio_id;
  v_fmt := coalesce(st.time_format, '24h');

  v_where := coalesce((select ', in ' || r.name from rooms r where r.id = o.room_id), '');
  v_manage := 'https://' || s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/class/' || o.id;

  -- Decision 134 (j): a creator session has its own reminder, 24 hours before,
  -- in the same slot (dedupe key) as the class reminder, so it is one or the other.
  if o.creator_campaign_id is not null then
    v_remind := o.starts_at - interval '24 hours';
    if v_remind > now() then
      if queue_notification(b.studio_id, b.member_id, 'creator_session_reminder',
            creator_reminder_payload_run(b.id),
            'class_reminder:' || b.id, v_remind) is not null then n := n + 1; end if;
    end if;
    return n;
  end if;

  v_remind := o.starts_at - make_interval(hours => coalesce(st.reminder_hours_before, 12));
  if v_remind > now() then
    if queue_notification(b.studio_id, b.member_id, 'class_reminder',
          jsonb_build_object('class_name', o.name,
                             -- Decision 36 (b): today when the class is on the send's studio date.
                             'when_short', case when (v_remind at time zone s.timezone)::date
                                                     = (o.starts_at at time zone s.timezone)::date
                                                then 'today' else 'tomorrow' end,
                             'when_time', fmt_clock(o.starts_at, s.timezone, v_fmt),
                             'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
                             'where_line', v_where),
          'class_reminder:' || b.id, v_remind) is not null then n := n + 1; end if;
  end if;

  return n;
end $function$;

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
    -- Decision 118 (c): a recipient or nothing, held 2 hours.
    perform xendit_failed_notice_run(p_purchase_id, (select name from products where id = o.product_id));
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
    -- Decision 118 (c): a recipient or nothing, held 2 hours, never when superseded.
    perform xendit_failed_notice_run(p_purchase_id, (select name from membership_plans where id = p.plan_id));
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.xendit_reconcile_sweep(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; v_expired int := 0; v_skipped int := 0;
begin
  if not is_service_context() then
    raise exception 'the xendit reconcile sweep is a background job' using errcode = 'PT403';
  end if;

  for r in
    select id, studio_id from xendit_purchases
     where status = 'pending' and created_at < p_now - interval '2 hours'
  loop
    -- Decision 118 (c): one row at a time; a row that still cannot be handled is
    -- logged and skipped, and never rolls back the others.
    begin
      perform xendit_fail_purchase_internal(r.id, 'expired', 'reconcile_timeout');
      v_expired := v_expired + 1;
    exception when others then
      v_skipped := v_skipped + 1;
      insert into audit_logs (studio_id, action, entity_table, entity_id, after)
      values (r.studio_id, 'xendit.reconcile_row_skipped', 'xendit_purchases', r.id,
              jsonb_build_object('error', sqlerrm, 'sqlstate', sqlstate, 'at', p_now));
    end;
  end loop;

  insert into audit_logs (studio_id, action, entity_table, entity_id, after)
  select s.id, 'xendit.reconcile_swept', 'xendit_purchases', null,
         jsonb_build_object('expired', v_expired, 'skipped', v_skipped, 'at', p_now)
    from studios s
   where exists (select 1 from studio_payment_providers spp
                  where spp.studio_id = s.id and spp.provider = 'xendit')
   limit 1;

  return jsonb_build_object('expired', v_expired, 'skipped', v_skipped);
end $function$;

-- -----------------------------------------------------------------------------
-- 7. Reform's class_reminder text part gains the manage link (36 (b) 3).
--    Only when the sentence is exactly as Reform has it and has no link yet.
-- -----------------------------------------------------------------------------
update notification_templates_overrides o
   set body_text = replace(o.body_text,
         'Can''t make it? Manage my booking so your spot goes to someone else.',
         'Can''t make it? Manage my booking at {manage_link} so your spot goes to someone else.'),
       updated_at = now()
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective' and o.key = 'class_reminder'
   and o.body_text like '%Can''t make it? Manage my booking so your spot goes to someone else.%'
   and o.body_text not like '%{manage_link}%';

-- -----------------------------------------------------------------------------
-- 8. Grants, by OID: the new functions are internal (the preview: service role)
-- -----------------------------------------------------------------------------
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('xendit_same_email_run', 'xendit_superseded_run', 'xendit_failed_notice_run',
                                'tg_xendit_purchase_supersedes', 'xendit_reconcile_preview') loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    if r.proname = 'xendit_reconcile_preview' then
      execute format('grant execute on function %s to service_role', r.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 5 then raise exception 'expected 5 functions, matched %', n; end if;
end $$;

-- -----------------------------------------------------------------------------
-- 9. Asserts
-- -----------------------------------------------------------------------------
do $$
declare v_anon int; v_bad text;
begin
  select string_agg(p.proname, ', ') into v_bad from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('xendit_same_email_run', 'xendit_superseded_run', 'xendit_failed_notice_run',
                       'tg_xendit_purchase_supersedes', 'xendit_reconcile_preview',
                       'queue_booking_reminder_run', 'xendit_fail_purchase_internal', 'xendit_reconcile_sweep')
     and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'));
  if v_bad is not null then raise exception 'reachable by a client role: %', v_bad; end if;
  if not xendit_same_email_run('docarmieartillaga@gmail.con', 'DocArmieArtillaga@gmail.com') then
    raise exception 'the domain slip is not matched';
  end if;
  if xendit_same_email_run('ana@gmail.com', 'ann@gmail.com') then
    raise exception 'different people matched';
  end if;
  select count(*) into v_anon from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if v_anon <> 16 then raise exception 'anon surface is %, expected 16', v_anon; end if;
end $$;
