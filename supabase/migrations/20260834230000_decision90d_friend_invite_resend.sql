-- creates: resend_friend_invite(uuid)
--
-- 411, Decision 90 (d): staff can resend a brought friend's own invite.
--
-- A friend brought under Decision 90 is emailed friend_invite by book_friend.
-- Until now the only thing staff could send afterwards was member_invite, which
-- names neither the class nor the reservation fee. This is the resend, for the
-- friend's live seat, with the same fields book_friend sends, so a studio's own
-- wording for friend_invite renders unchanged. book_friend is NOT re-issued.
--
-- Signed-in staff only, front desk and up (the guard is in coalesce). Refusals
-- that staff can act on come back as {ok:false, reason, message}; a caller with
-- no right to ask gets PT403 and learns nothing.

create function resend_friend_invite(p_member_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_member members%rowtype;
  v_seat   bookings%rowtype;
  v_occ    class_occurrences%rowtype;
  v_studio studios%rowtype;
  v_set    studio_settings%rowtype;
  v_first  text;
  v_host_first text;
  v_fee    int;
  v_fee_due boolean;
  v_has_account boolean;
  v_reason text;
  v_token  text;
  v_exp    timestamptz;
  v_base   text;
  v_url    text;
  v_link   text;
  v_class  text;
  v_when   text;
begin
  select * into v_member from members where id = p_member_id;
  if not found or v_member.deleted_at is not null then
    raise exception 'no such member' using errcode = 'PT404';
  end if;
  if not coalesce(is_desk_up(v_member.studio_id), false) then
    raise exception 'only owners, managers and front desk may resend an invite'
      using errcode = 'PT403', hint = 'Permissions §5.';
  end if;
  v_first := coalesce(nullif(btrim(coalesce(v_member.first_name, '')), ''), 'This person');
  v_has_account := v_member.user_id is not null;

  -- One resend at a time per friend, so two presses cannot both pass the window.
  perform pg_advisory_xact_lock(hashtextextended('friend_invite_resend:' || p_member_id, 0));

  -- Decision 90 (d) (7): the friend's newest friend seat.
  select * into v_seat from bookings
   where member_id = p_member_id and brought_by_member_id is not null
   order by booked_at desc nulls last, created_at desc limit 1;

  if v_seat.id is null then
    v_reason := case when exists (select 1 from guest_passes gp
                                   where gp.guest_member_id = p_member_id and gp.host_member_id is not null)
                     then 'old_guest' else 'not_friend' end;
  else
    select * into v_occ from class_occurrences where id = v_seat.occurrence_id;
    v_fee_due := coalesce(free_seat_reservation_state_run(v_seat.id) ->> 'state', '') in ('due', 'not_asked');
    if nullif(btrim(coalesce(v_member.email, '')), '') is null then
      v_reason := 'no_email';
    elsif coalesce(v_seat.status::text, '') not in ('booked', 'pending_payment')
          or coalesce(v_occ.status::text, '') <> 'scheduled'
          or coalesce(v_occ.starts_at <= now(), true) then
      v_reason := 'no_live_seat';
    elsif v_has_account and not coalesce(v_fee_due, false) then
      v_reason := 'nothing_to_send';
    -- Decision 90 (d) (8): the limit reads the audit rows, no new table.
    elsif exists (select 1 from audit_logs a
                   where a.action = 'friend_invite.resent' and a.entity_id = p_member_id
                     and a.created_at > now() - interval '10 minutes') then
      v_reason := 'too_soon';
    end if;
  end if;

  if v_reason is not null then
    return jsonb_build_object('ok', false, 'reason', v_reason, 'message', case v_reason
      when 'old_guest'       then 'Use the guest invite for this person.'
      when 'not_friend'      then v_first || ' was not brought by a member as a friend.'
      when 'no_email'        then v_first || ' has no email address, so there is nowhere to send an invite.'
      when 'no_live_seat'    then v_first || ' has no upcoming class as a friend.'
      when 'nothing_to_send' then v_first || ' has set up their account and nothing is due.'
      else 'An invite was sent a few minutes ago. Try again shortly.' end);
  end if;

  select * into v_studio from studios where id = v_member.studio_id;
  select * into v_set from studio_settings where studio_id = v_member.studio_id;
  select first_name into v_host_first from members where id = v_seat.brought_by_member_id;
  v_fee   := coalesce(v_set.free_first_reservation_fee_cents, 0);
  v_class := coalesce(v_occ.name, (select name from class_types where id = v_occ.class_type_id), 'your class');
  v_when  := to_char(v_occ.starts_at at time zone v_studio.timezone, 'FMDay FMDD FMMonth YYYY') || ', '
             || fmt_clock_s(v_occ.starts_at, v_occ.studio_id);
  v_base  := 'https://' || v_studio.slug || '.'
             || coalesce(notification_setting('member_app_domain'), 'studiior.app');

  if v_has_account then
    -- Decision 90 (d) (6): an account already, the fee still due. Straight to
    -- the fee checkout for the class; no claim link is minted.
    v_link := 'checkout';
    v_url  := v_base || '/reserve/' || v_occ.id::text;
  else
    -- A fresh claim link, the outstanding one superseded, as resend_guest_invite
    -- does. It goes on to the fee checkout when a fee is due, as book_friend's does.
    v_link  := 'claim';
    v_token := encode(gen_random_bytes(24), 'hex');
    v_exp   := now() + interval '14 days';
    delete from member_invites where member_id = p_member_id and accepted_at is null;
    insert into member_invites (studio_id, member_id, email, token_hash, expires_at, created_by)
    values (v_member.studio_id, v_member.id, v_member.email,
            encode(digest(v_token, 'sha256'), 'hex'), v_exp, auth.uid());
    v_url := v_base || '/claim/' || v_token
             || case when v_fee_due then '?next=' || '/reserve/' || v_occ.id::text else '' end;
  end if;

  -- The same fields book_friend sends; a fresh dedupe key so a resend always goes.
  perform queue_notification(v_member.studio_id, v_member.id, 'friend_invite',
    jsonb_build_object('first_name', v_member.first_name,
                       'host_first_name', coalesce(v_host_first, 'a member'),
                       'class_name', v_class, 'when', v_when, 'claim_url', v_url,
                       'fee', case when v_fee_due then fmt_money(v_fee, v_studio.currency) else '' end,
                       'fee_line', case when v_fee_due
                         then 'Your class is free. A ' || fmt_money(v_fee, v_studio.currency)
                              || ' reservation fee holds your spot, and it comes back to you as studio credit when you come to class.'
                         else '' end,
                       'occurrence_id', v_occ.id),
    'friend_invite_resend:' || v_seat.id || ':' || gen_random_uuid());

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (v_member.studio_id, auth.uid(), 'friend_invite.resent', 'members', p_member_id,
          jsonb_build_object('friend_booking_id', v_seat.id, 'occurrence_id', v_occ.id,
                             'link', v_link, 'fee_due', coalesce(v_fee_due, false), 'expires_at', v_exp));

  return jsonb_build_object('ok', true, 'email', v_member.email, 'link', v_link,
                            'fee_due', coalesce(v_fee_due, false), 'expires_at', v_exp);
end $$;

-- Grants, by OID: closed, then open to signed-in staff only (the guard inside
-- decides which staff). Never anon.
do $$
declare r record; n int := 0;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = 'resend_friend_invite' loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to authenticated, service_role', r.sig);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'Decision 90 (d): expected 1 function to grant, found %', n; end if;
  if has_function_privilege('anon', 'resend_friend_invite(uuid)', 'execute') then
    raise exception 'Decision 90 (d): resend_friend_invite is open to anon';
  end if;
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'Decision 90 (d): anon surface is %, expected 16', n; end if;
end $$;
