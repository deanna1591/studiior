-- creates: website_message_refusal(text), website_message_begin(text, text, text, text, text, text, text), inbound_reply_body(text), sweep_inbound_replies(), public_schedule_checks_recent(uuid)
-- re-issues: public_schedule_alarm_record_run(uuid, boolean, integer, text, text, timestamptz), book_class(uuid, uuid, booking_source, text, payment_source, uuid), book_first_free(uuid, uuid, text, text), staff_book_member(uuid, uuid, jsonb, text), staff_message_threads(uuid), staff_message_thread(uuid), staff_send_message(uuid, text, text, text, integer, text), deliver_notification(uuid), send_via_resend(text, text, text, text, text, text, text, text), template_sample_context(uuid, text)
--
-- Step 17: Decisions 125, 123 (b) and 100 (c).
-- Every re-issue is the TRUE newest definition with only the edit its comment
-- names (create or replace keeps every ACL):
--   public_schedule_alarm_record_run 20260833840000  123 (b): record every check, alert at 3 in a row, recover only after an alert
--   book_class                     20260833780000  100 (c): studiior.staff_add skips the booking cut-off
--   book_first_free                20260833850000  100 (c): studiior.staff_add skips the booking cut-off
--   staff_book_member              20260833800000  100 (c): sets studiior.staff_add inside the cut-off, audits inside_cutoff
--   staff_message_threads          20260833110000  + latest_source (125)
--   staff_message_thread           20260833110000  + source, page_url, given_* per message (125)
--   staff_send_message             20260833110000  125 (4): website_message_reply by email when no login or from the website or email
--   deliver_notification           20260832890000  125 (4): payload reply_to_extra joins the studio's Reply-To
--   send_via_resend                20260832330000  125 (4): a comma Reply-To list goes as an array
--   template_sample_context        20260833810000  + website message and alarm sample tokens
-- The anon surface grows from EXACTLY FIFTEEN to EXACTLY SIXTEEN functions plus
-- resend_webhook_inbox: website_message_begin is the sixteenth.

-- =============================================================================
-- DECISION 125: website chat widget that lands in Messages
-- =============================================================================
alter table studio_settings
  add column if not exists website_chat_enabled boolean not null default false;

-- Where a member message came from, and what the website form gave.
alter table thread_messages
  add column if not exists source text not null default 'app',
  add column if not exists page_url text,
  add column if not exists given_name text,
  add column if not exists given_email text,
  add column if not exists given_phone text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'thread_messages_source_chk') then
    alter table thread_messages add constraint thread_messages_source_chk
      check (source in ('app', 'website', 'email'));
  end if;
end $$;

-- A per-thread token for the reply address (reply+{token}@{inbound domain}).
alter table message_threads add column if not exists reply_token text;
update message_threads set reply_token = encode(extensions.gen_random_bytes(12), 'hex')
 where reply_token is null;
alter table message_threads
  alter column reply_token set default encode(extensions.gen_random_bytes(12), 'hex'),
  alter column reply_token set not null;
create unique index if not exists message_threads_reply_token on message_threads (reply_token);

-- The rate-limit log for the widget: per IP hash and per email. Only the hash
-- of the address is kept, never the address. Closed to every client role.
create table if not exists website_chat_checks (
  id bigserial primary key,
  studio_id uuid not null references studios(id) on delete cascade,
  ip_hash text,
  email text,
  at timestamptz not null default now()
);
create index if not exists website_chat_checks_studio_at on website_chat_checks (studio_id, at desc);
alter table website_chat_checks enable row level security;
revoke all on website_chat_checks from public, anon, authenticated;
grant all on website_chat_checks to service_role;

-- Inbound replies stay off until the Resend inbound domain exists.
insert into notification_config (key, value, note)
values ('inbound_reply_domain', '', 'Decision 125 (4): the Resend inbound domain for reply+{token}@ addresses. Empty = off.')
on conflict (key) do nothing;

-- One sentence for each refusal the widget can show.
create or replace function website_message_refusal(p_reason text)
returns text language sql immutable set search_path = public as $$
  select case p_reason
    when 'off'        then 'Messages are off for this studio.'
    when 'no_studio'  then 'This studio is not taking messages here.'
    when 'honeypot'   then 'That didn''t send.'
    when 'rate'       then 'Too many messages right now. Please try again in a few minutes.'
    when 'no_name'    then 'Please add your first name.'
    when 'bad_email'  then 'Please check your email address.'
    when 'no_message' then 'Please write a message.'
    when 'too_long'   then 'Keep your message to 2000 characters or fewer.'
    when 'bad_phone'  then 'Please check your phone number.'
    else 'That didn''t send.' end
$$;
revoke execute on function website_message_refusal(text) from public, anon;
grant  execute on function website_message_refusal(text) to authenticated, service_role;

-- The sixteenth anon function. It never returns member data: ok and whether the
-- email matched a member with an app login, or a refusal sentence.
create or replace function website_message_begin(
  p_slug text, p_first_name text, p_email text, p_phone text,
  p_message text, p_page_url text, p_honeypot text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_studio studios%rowtype; v_set studio_settings%rowtype;
  v_first text := btrim(coalesce(p_first_name, ''));
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_phone text := nullif(btrim(coalesce(p_phone, '')), '');
  v_body  text := btrim(coalesce(p_message, ''));
  v_page  text := nullif(btrim(coalesce(p_page_url, '')), '');
  v_ip text; v_iph text; v_key text;
  v_member members%rowtype; v_n int; v_thread message_threads%rowtype;
  v_msg uuid; v_owner uuid; v_html text;
begin
  select * into v_studio from studios where slug = p_slug and status = 'active';
  if not found then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('no_studio'));
  end if;
  select * into v_set from studio_settings where studio_id = v_studio.id;
  if not (coalesce(v_set.messages_enabled, false) and coalesce(v_set.website_chat_enabled, false)) then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('off'));
  end if;
  -- A filled honeypot is a bot. Nothing is written.
  if nullif(btrim(coalesce(p_honeypot, '')), '') is not null then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('honeypot'));
  end if;
  if v_first = '' or char_length(v_first) > 80 then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('no_name'));
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(v_email) > 254 then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('bad_email'));
  end if;
  if v_body = '' then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('no_message'));
  end if;
  if char_length(v_body) > 2000 then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('too_long'));
  end if;
  if v_phone is not null and (char_length(v_phone) > 40 or v_phone !~ '^[0-9+() .-]+$') then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('bad_phone'));
  end if;
  if v_page is not null and (v_page !~* '^https?://' or char_length(v_page) > 500) then
    v_page := null;
  end if;

  -- Rate limit, the plan_buy_begin pattern: per IP hash and per email in ten
  -- minutes, and a studio-wide ceiling. The IP is the first x-forwarded-for
  -- address PostgREST passes; only its hash is kept.
  begin
    v_ip := btrim(split_part(coalesce(
      current_setting('request.headers', true)::json ->> 'x-forwarded-for',
      current_setting('request.headers', true)::json ->> 'cf-connecting-ip', ''), ',', 1));
  exception when others then v_ip := null; end;
  v_iph := case when nullif(v_ip, '') is not null then encode(digest(v_ip, 'sha256'), 'hex') end;
  v_key := normalize_email_key(v_email);
  if (select count(*) from website_chat_checks c where c.studio_id = v_studio.id
        and c.at > now() - interval '10 minutes') >= 60
     or (v_iph is not null and (select count(*) from website_chat_checks c where c.studio_id = v_studio.id
        and c.ip_hash = v_iph and c.at > now() - interval '10 minutes') >= 5)
     or (select count(*) from website_chat_checks c where c.studio_id = v_studio.id
        and c.email = v_key and c.at > now() - interval '10 minutes') >= 3 then
    return jsonb_build_object('ok', false, 'reason', website_message_refusal('rate'));
  end if;
  insert into website_chat_checks (studio_id, ip_hash, email) values (v_studio.id, v_iph, v_key);
  delete from website_chat_checks where at < now() - interval '1 day';

  -- Decision 118 matching: the exact address first, else exactly one
  -- normalised match (Gmail dots and plus tags). Otherwise a new lead.
  select * into v_member from members
   where studio_id = v_studio.id and deleted_at is null and lower(email) = v_email;
  if not found then
    select count(*) into v_n from members
     where studio_id = v_studio.id and deleted_at is null and normalize_email_key(email) = v_key;
    if v_n = 1 then
      select * into v_member from members
       where studio_id = v_studio.id and deleted_at is null and normalize_email_key(email) = v_key;
    else
      insert into members (studio_id, first_name, last_name, email, phone, status, source)
      values (v_studio.id, v_first, '', v_email,
              case when v_phone is not null then normalise_phone(v_phone, v_studio.country) end,
              'lead', 'website_chat')
      returning * into v_member;
    end if;
  end if;

  insert into message_threads (studio_id, member_id) values (v_studio.id, v_member.id)
  on conflict (studio_id, member_id) do nothing;
  select * into v_thread from message_threads where studio_id = v_studio.id and member_id = v_member.id;

  insert into thread_messages (thread_id, studio_id, sender_kind, sender_user_id, body,
                               source, page_url, given_name, given_email, given_phone)
  values (v_thread.id, v_studio.id, 'member', null, v_body,
          'website', v_page, v_first, v_email, v_phone)
  returning id into v_msg;
  update message_threads set last_message_at = now() where id = v_thread.id;

  -- The staff alert is email (Decision 125 (3)): the owner login, once per message.
  select ss.user_id into v_owner from studio_staff ss
   where ss.studio_id = v_studio.id and ss.role = 'owner' and ss.status = 'active'
     and ss.user_id is not null
   order by ss.created_at limit 1;
  if v_owner is not null then
    v_html := replace(replace(replace(v_body, '&', '&amp;'), '<', '&lt;'), '>', '&gt;');
    v_html := replace(v_html, E'\n', '<br>');
    perform queue_shift_notice(v_studio.id, v_owner, 'website_message_to_studio',
      jsonb_build_object(
        'first_name', v_first, 'email', v_email, 'phone', coalesce(v_phone, 'not given'),
        'page_url', coalesce(v_page, 'not given'),
        'message', v_body, 'message_html', v_html,
        'reply_url', coalesce(nullif(notification_setting('staff_app_origin'), ''),
                              'https://app.studiior.com') || '/messages/' || v_thread.id::text,
        'studio_name', v_studio.name),
      'web_msg_to_studio:' || v_msg::text);
  end if;

  return jsonb_build_object('ok', true, 'app_login', v_member.user_id is not null);
end $$;
revoke execute on function website_message_begin(text, text, text, text, text, text, text) from public;
grant  execute on function website_message_begin(text, text, text, text, text, text, text)
  to anon, authenticated, service_role;

-- Decision 125 (4): an email reply comes back into its thread. The Resend
-- webhook route stores an email.received event in resend_webhook_inbox; this
-- sweep (in the every-minute notifications group, before the delivery sweep)
-- matches the reply+{token}@ address, else the In-Reply-To message id, keeps
-- it only when it comes from the member's own address, cuts the quoted
-- history, and stores it as a member message with source email.
create or replace function inbound_reply_body(p_text text)
returns text language plpgsql immutable set search_path = public as $$
declare v_lines text[]; v_out text[] := '{}'; l text;
begin
  v_lines := string_to_array(replace(coalesce(p_text, ''), E'\r\n', E'\n'), E'\n');
  foreach l in array v_lines loop
    exit when l ~ '^\s*>'
           or l ~* '^\s*On .+wrote:\s*$'
           or l ~* '^\s*-+\s*Original Message\s*-+'
           or l ~* '^\s*From:\s';
    v_out := v_out || l;
  end loop;
  return left(btrim(array_to_string(v_out, E'\n'), E' \n\t'), 2000);
end $$;
revoke execute on function inbound_reply_body(text) from public, anon;
grant  execute on function inbound_reply_body(text) to authenticated, service_role;

create or replace function sweep_inbound_replies()
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  r record; v_to text; v_token text; v_from text; v_thread message_threads%rowtype;
  v_member members%rowtype; v_body text; v_msg uuid; v_irt text; v_owner uuid; v_html text;
  n_in int := 0; n_drop int := 0;
begin
  if not is_service_context() then
    raise exception 'this is a scheduled job, not a user action' using errcode = 'PT403';
  end if;
  for r in select id, raw from resend_webhook_inbox where event_type = 'email.received' order by received_at loop
    v_thread := null; v_token := null;
    v_to := lower(coalesce(
      (select string_agg(x, ',') from jsonb_array_elements_text(
         case when jsonb_typeof(r.raw -> 'data' -> 'to') = 'array' then r.raw -> 'data' -> 'to'
              else jsonb_build_array(coalesce(r.raw -> 'data' ->> 'to', '')) end) x), ''));
    v_token := substring(v_to from 'reply\+([0-9a-f]{24})@');
    if v_token is not null then
      select * into v_thread from message_threads where reply_token = v_token;
    end if;
    if v_thread.id is null then
      v_irt := substring(coalesce(r.raw -> 'data' -> 'headers' ->> 'in-reply-to',
                                  r.raw -> 'data' ->> 'in_reply_to', '') from '<?([^@<>]+)');
      if nullif(v_irt, '') is not null then
        select t.* into v_thread from notifications n
          join message_threads t on t.id = (n.payload ->> 'thread_id')::uuid
         where n.provider_message_id = v_irt and n.template_key = 'website_message_reply' limit 1;
      end if;
    end if;
    v_from := lower(coalesce(substring(r.raw -> 'data' ->> 'from' from '<([^>]+)>'),
                             btrim(r.raw -> 'data' ->> 'from')));
    v_body := inbound_reply_body(r.raw -> 'data' ->> 'text');
    if v_thread.id is not null then
      select * into v_member from members where id = v_thread.member_id;
    end if;
    if v_thread.id is null or v_body = '' or v_from is null
       or normalize_email_key(v_from) is distinct from normalize_email_key(v_member.email) then
      n_drop := n_drop + 1;
      delete from resend_webhook_inbox where id = r.id;
      continue;
    end if;
    insert into thread_messages (thread_id, studio_id, sender_kind, sender_user_id, body, source, given_email)
    values (v_thread.id, v_thread.studio_id, 'member', null, v_body, 'email', v_from)
    returning id into v_msg;
    update message_threads set last_message_at = now() where id = v_thread.id;
    select ss.user_id into v_owner from studio_staff ss
     where ss.studio_id = v_thread.studio_id and ss.role = 'owner' and ss.status = 'active'
       and ss.user_id is not null order by ss.created_at limit 1;
    if v_owner is not null then
      v_html := replace(replace(replace(v_body, '&', '&amp;'), '<', '&lt;'), '>', '&gt;');
      v_html := replace(v_html, E'\n', '<br>');
      perform queue_shift_notice(v_thread.studio_id, v_owner, 'message_to_studio',
        jsonb_build_object(
          'member_name', coalesce(nullif(btrim(coalesce(v_member.first_name, '') || ' '
                                       || coalesce(v_member.last_name, '')), ''), v_from),
          'message', v_body, 'message_html', v_html,
          'reply_url', coalesce(nullif(notification_setting('staff_app_origin'), ''),
                                'https://app.studiior.com') || '/messages/' || v_thread.id::text,
          'studio_name', (select name from studios where id = v_thread.studio_id)),
        'msg_to_studio:' || v_msg::text);
    end if;
    delete from resend_webhook_inbox where id = r.id;
    n_in := n_in + 1;
  end loop;
  return jsonb_build_object('stored', n_in, 'dropped', n_drop);
end $$;
revoke execute on function sweep_inbound_replies() from public, anon, authenticated;
grant  execute on function sweep_inbound_replies() to service_role;

-- Run it every minute, before the delivery sweep that would otherwise keep the
-- row as unmatched (the existing group, so no new job start).
do $$
declare j record;
begin
  for j in select jobid from cron.job where jobname = 'studiior-notifications' loop
    perform cron.alter_job(j.jobid, command :=
      'select run_cron_group(array[''send_due_notifications'',''reconcile_notification_sends'',''sweep_inbound_replies'',''sweep_resend_webhooks''])');
  end loop;
end $$;

-- =============================================================================
-- DECISION 123 (b): the alarm emails only for a real outage
-- =============================================================================
create table if not exists public_schedule_checks (
  id bigserial primary key,
  studio_id uuid not null references studios(id) on delete cascade,
  at timestamptz not null,
  ok boolean not null,
  slow boolean not null default false,
  ms int,
  error text,
  mode text
);
create index if not exists public_schedule_checks_studio_at on public_schedule_checks (studio_id, at desc);
alter table public_schedule_checks enable row level security;
revoke all on public_schedule_checks from public, anon, authenticated;
grant all on public_schedule_checks to service_role;

alter table public_schedule_health
  add column if not exists bad_streak int not null default 0,
  add column if not exists alerted boolean not null default false;
-- An outage already alerted under the old rule keeps its one recovery email.
update public_schedule_health
   set alerted = (failing and last_alert_at is not null),
       bad_streak = case when failing then 1 else 0 end;

-- Re-issued from 20260833840000: every check is recorded for 7 days; an alert
-- goes once, at the third bad check in a row; a recovery only after an alert.
create or replace function public_schedule_alarm_record_run(
  p_studio_id uuid, p_ok boolean, p_ms int, p_error text, p_mode text, p_now timestamptz default now()
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  h public_schedule_health%rowtype;
  v_fail boolean := not coalesce(p_ok, false) or coalesce(p_ms, 0) > 2000;
  v_owner uuid; v_name text; v_sent text := null;
  v_problem text;
begin
  insert into public_schedule_health (studio_id) values (p_studio_id)
  on conflict (studio_id) do nothing;
  select * into h from public_schedule_health where studio_id = p_studio_id for update;

  select ss.user_id into v_owner from studio_staff ss
   where ss.studio_id = p_studio_id and ss.role = 'owner' and ss.status = 'active'
     and ss.user_id is not null
   order by ss.created_at limit 1;
  select name into v_name from studios where id = p_studio_id;
  v_problem := case when not coalesce(p_ok, false)
                    then coalesce(nullif(p_error, ''), 'it did not load')
                    else 'it took ' || round(coalesce(p_ms, 0) / 1000.0, 1) || ' seconds to load' end;

  -- 123 (b) (1): every check is kept for 7 days.
  insert into public_schedule_checks (studio_id, at, ok, slow, ms, error, mode)
  values (p_studio_id, p_now, not v_fail, coalesce(p_ok, false) and coalesce(p_ms, 0) > 2000, p_ms,
          case when v_fail then v_problem end, p_mode);
  delete from public_schedule_checks where studio_id = p_studio_id and at < p_now - interval '7 days';

  if v_fail then
    if not h.failing then
      h.failing := true; h.failing_since := p_now;
    end if;
    h.bad_streak := coalesce(h.bad_streak, 0) + 1;
    -- 123 (b) (2): three bad checks in a row, once per outage.
    if h.bad_streak >= 3 and not coalesce(h.alerted, false) then
      if v_owner is not null then
        perform queue_shift_notice(p_studio_id, v_owner, 'public_schedule_alert',
          jsonb_build_object('studio_name', v_name, 'problem', v_problem,
                             'since', fmt_clock_s(h.failing_since, p_studio_id)),
          'public_schedule_alert:' || p_studio_id::text || ':' || extract(epoch from p_now)::bigint);
      end if;
      h.alerted := true; h.last_alert_at := p_now; v_sent := 'alert';
    end if;
  else
    -- 123 (b) (3): a recovery only after an alert; a blip sends nothing.
    if coalesce(h.alerted, false) then
      if v_owner is not null then
        perform queue_shift_notice(p_studio_id, v_owner, 'public_schedule_recovered',
          jsonb_build_object('studio_name', v_name),
          'public_schedule_recovered:' || p_studio_id::text || ':' || extract(epoch from p_now)::bigint);
      end if;
      v_sent := 'recovered';
    end if;
    h.failing := false; h.failing_since := null; h.last_alert_at := null;
    h.bad_streak := 0; h.alerted := false;
  end if;

  update public_schedule_health
     set failing = h.failing, failing_since = h.failing_since, last_alert_at = h.last_alert_at,
         bad_streak = h.bad_streak, alerted = h.alerted,
         last_checked_at = p_now, last_ms = p_ms, last_error = case when v_fail then v_problem end,
         last_mode = p_mode
   where studio_id = p_studio_id;
  return jsonb_build_object('failing', h.failing, 'sent', v_sent, 'bad_streak', h.bad_streak);
end $$;

-- Settings → Studio: the last 7 days of checks, in the studio clock.
create or replace function public_schedule_checks_recent(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers read the schedule checks' using errcode = 'PT403';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'at', c.at,
             'when', to_char(c.at at time zone s.timezone, 'Dy DD Mon') || ', '
                     || fmt_clock(c.at, s.timezone, coalesce(st.time_format, '24h')),
             'result', case when c.ok then 'ok' when c.slow then 'slow' else 'failed' end,
             'ms', c.ms, 'error', c.error) order by c.at desc)
      from public_schedule_checks c
      join studios s on s.id = c.studio_id
      left join studio_settings st on st.studio_id = c.studio_id
     where c.studio_id = p_studio_id and c.at > now() - interval '7 days'), '[]'::jsonb);
end $$;
revoke execute on function public_schedule_checks_recent(uuid) from public, anon;
grant  execute on function public_schedule_checks_recent(uuid) to authenticated, service_role;

-- ---- book_class
CREATE OR REPLACE FUNCTION public.book_class(p_occurrence_id uuid, p_member_id uuid, p_source booking_source, p_override_reason text DEFAULT NULL::text, p_payment_source payment_source DEFAULT NULL::payment_source, p_membership_id uuid DEFAULT NULL::uuid)
 RETURNS book_class_result
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_result       book_class_result;
  v_occ          class_occurrences%rowtype;
  v_member       members%rowtype;
  v_set          studio_settings%rowtype;
  v_tz           text;

  v_actor        uuid := auth.uid();
  v_caller_role  text;
  v_trusted      boolean;
  v_is_desk      boolean;
  v_is_self      boolean;
  v_override     boolean := false;
  v_bypassed     text[] := '{}';
  v_comp         boolean := false;
  -- 'booked' unless the member is paying for a drop-in themselves, in which
  -- case the seat is held as 'pending_payment' until Stripe says otherwise.
  v_status       booking_status := 'booked';

  v_window_days  int;
  v_max_per_day  int;
  v_day_count    int;
  v_future_count int;
  v_today        date;

  v_cand         record;
  v_covers       boolean;
  v_restricted   boolean := false;   -- a live plan was blocked purely on class type
  v_peak         jsonb;             -- Decision 24: the paying plan's peak allowance, or null
  v_susp         jsonb;             -- Decision 24: where this member stands on the ladder
  v_pay          payment_source;
  v_membership   uuid;
  v_consume      boolean := false;

  v_booking_id   uuid;
  v_ledger_id    uuid;
  v_balance      int;
  v_position     int;
  v_full         boolean;
  v_phys_full    boolean;   -- capacity reached by REAL seats
  v_held         int;       -- §4.2: seats a live waitlist offer is holding for someone else
begin
  -- ===========================================================================
  -- 0. Locate and authorise. Nothing is written before this passes.
  -- ===========================================================================

  select * into v_occ from class_occurrences where id = p_occurrence_id;
  if not found then
    return (null, null, null, null, 'not_found')::book_class_result;
  end if;

  -- Lockout (migration 044). The studio's own subscription to Studiior has
  -- lapsed past its grace period. Reads stay open everywhere so nothing looks
  -- lost; this is one of the four places where DOING something stops.
  if studio_is_locked(v_occ.studio_id) then
    raise exception 'this studio''s Studiior subscription is not active'
      using errcode = 'PT402',
            hint = 'Reactivate it from Billing. Nothing has been deleted.';
  end if;

  select * into v_member from members where id = p_member_id;
  if not found then
    return (null, null, null, null, 'member_not_found')::book_class_result;
  end if;
  if v_member.studio_id <> v_occ.studio_id then
    return (null, null, null, null, 'member_wrong_studio')::book_class_result;
  end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  -- --- Trust is a property of the ROLE, never of a missing auth.uid() -------
  --
  -- A null auth.uid() proves nothing: an `authenticated` caller whose JWT
  -- carries no `sub` claim has one too, and migration 002 handed that caller
  -- full booking rights over every member in the studio.
  --
  -- current_user is useless here — inside a security definer function it is
  -- always the function owner, not the caller. The caller's effective role is
  -- the `role` GUC, which is what PostgREST sets per request and what SET ROLE
  -- sets in a direct session; it is NOT changed by security definer entry.
  -- 'none' means no SET ROLE happened at all, i.e. a direct login session.
  --
  -- rolbypassrls is the honest test of "already privileged above RLS":
  -- service_role, postgres and supabase_admin have it, and gain nothing from
  -- this function that they could not do by writing the tables directly.
  -- authenticated, anon and authenticator do not have it.
  v_caller_role := coalesce(nullif(current_setting('role', true), 'none'),
                            session_user);
  v_trusted := exists (
    select 1 from pg_roles
     where rolname = v_caller_role
       and (rolsuper or rolbypassrls)
  );

  v_is_desk := coalesce(is_desk_up(v_occ.studio_id), false)
               or coalesce(current_setting('studiior.late_add', true) = '1', false);
  v_is_self := v_actor is not null
               and v_member.user_id is not null
               and v_member.user_id = v_actor;

  if not (v_trusted or v_is_desk or v_is_self) then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;
  -- A member may only book as themselves, and never on a staff source.
  if not (v_trusted or v_is_desk) and p_source <> 'member' then
    return (null, null, null, null, 'not_authorised')::book_class_result;
  end if;

  -- --- §2.4 comp -----------------------------------------------------------
  -- payment_source is otherwise resolved, never chosen (§2.2). 'comp' is the
  -- single exception the business rules allow, and it is staff-only.
  if p_payment_source is not null then
    if p_payment_source <> 'comp' then
      return (null, null, null, null, 'unsupported_payment_source')
             ::book_class_result;
    end if;
    if not (v_trusted or v_is_desk) then
      return (null, null, null, null, 'not_authorised')::book_class_result;
    end if;
    v_comp := true;
  end if;

  -- Business Rules §2.3: overrides are front desk and above only, and always
  -- carry a reason. Rules 1 (past/cancelled), 4 (waiver) and 6 (duplicate)
  -- stay unoverridable below.
  v_override := p_override_reason is not null
                and btrim(p_override_reason) <> ''
                and (v_trusted or v_is_desk);

  -- ===========================================================================
  -- 1. THE LOCK. Data Model §6 — before anything reads booked_count.
  -- ===========================================================================

  select * into v_occ
    from class_occurrences
   where id = p_occurrence_id
     for update;

  -- Then the member row, which serialises this member's own concurrent
  -- bookings so credits_remaining and credit_ledger.balance_after stay
  -- consistent. Lock order is always occurrence -> member; the nightly expiry
  -- job and the Stripe webhook handlers must take the member lock the same way.
  select * into v_member from members where id = p_member_id for update;

  v_today := (now() at time zone v_tz)::date;

  -- ===========================================================================
  -- 2. Eligibility gate — Business Rules §2.1, in order. First failure wins.
  -- ===========================================================================

  -- 2.1.1 Occurrence is scheduled, not cancelled, not in the past. Not overridable.
  if v_occ.status = 'cancelled' then
    return (null, null, null, null, 'class_cancelled')::book_class_result;
  end if;
  if v_occ.status = 'completed' then
    return (null, null, null, null, 'class_completed')::book_class_result;
  end if;
  -- Decision 100 amendment (b): a roster late add (the studiior.late_add
  -- flag, set by staff_book_member after it authorises desk-up or the
  -- class's own instructor) books into a class that has started, until it
  -- ends; after the end it is class_ended. A member (no flag) keeps the
  -- starts_at guard.
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then
      return (null, null, null, null, 'class_ended')::book_class_result;
    end if;
  elsif v_occ.starts_at <= now() then
    return (null, null, null, null, 'class_in_past')::book_class_result;
  end if;

  -- 2.1.1b Decision 25: the class is on a PUBLISHED month. Placed with the
  -- occurrence checks and BEFORE the booking window, deliberately: an
  -- unpublished class is invisible to members under occ_member_read, so a
  -- member can only reach here with an id they cannot see, and the refusal
  -- names the reason the class is invisible rather than a rule about how far
  -- ahead their plan lets them book. That keeps the two gates composed the
  -- same way on this side as on the screen: "not published" is about the
  -- class, "outside the window" is about the member, and outside_booking_window
  -- goes on meaning exactly what it has since migration 002 — a class on the
  -- timetable that this member may not book YET. month_published() is true for
  -- every studio with the switch off, so nothing changes for them.
  -- Overridable with a reason, like the window: the desk pencilling somebody
  -- into a draft is a deliberate act and is recorded as one.
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    if v_override then
      v_bypassed := v_bypassed || 'month_not_published'::text;
    else
      return (null, null, null, null, 'month_not_published')::book_class_result;
    end if;
  end if;

  -- 2.1.1c Decision 48: a studio may keep an unstaffed class off the member side
  -- until an instructor is on it. The staffing arm of occurrence_member_visible
  -- (the published/scheduled arms are the checks just above): with the switch on
  -- and the class not assigned, it is closed to NEW bookings. A member who
  -- ALREADY holds a non-cancelled booking is unaffected — they keep their seat
  -- and the class stays visible to them (occ_member_own_read). Hard refusal: a
  -- class nobody is teaching is not something even the desk books into.
  if studio_hides_unstaffed(v_occ.studio_id)
     and v_occ.staffing <> 'assigned'
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'not_staffed_yet')::book_class_result;
  end if;

  -- 2.1.1d Decision 91: a class HIDDEN from members (set_occurrence_visibility) is
  -- closed to NEW bookings — including by link and from the desk — unless the
  -- member ALREADY holds a non-cancelled booking on it, so cancel-and-rebook and
  -- waitlist promotion still work for them. Mirrors not_staffed_yet above.
  if v_occ.hidden_from_members
     and not exists (select 1 from bookings b
                      where b.occurrence_id = p_occurrence_id and b.member_id = p_member_id
                        and b.status <> 'cancelled') then
    return (null, null, null, null, 'class_hidden')::book_class_result;
  end if;

  -- Plan-level overrides for rules 2 and 7 come from the member's highest
  -- priority usable plan (§2.1.2 "plan-level override wins over studio
  -- default"). Read before the gate; the paying source is resolved in §3.
  -- The WINDOW is resolved through member_booking_window_days() — the single
  -- definition of §2.1.2 the member app reads too, so the "Opens for booking"
  -- screen and this rule can never disagree (Decision 36). The daily cap keeps
  -- its own read of the SAME row (identical selection) so behaviour is unchanged.
  v_window_days := member_booking_window_days(p_member_id);
  select mp.max_bookings_per_day
    into v_max_per_day
    from memberships ms
    join membership_plans mp on mp.id = ms.plan_id
   where ms.member_id  = p_member_id
     and ms.studio_id  = v_occ.studio_id
     and ms.status in ('active','trialing')
     and (ms.expires_on is null or ms.expires_on >= v_today)
     and (mp.booking_window_days is not null or mp.max_bookings_per_day is not null)
   order by case mp.type when 'recurring' then 1 when 'trial' then 2 else 3 end,
            ms.expires_on asc nulls last
   limit 1;

  v_max_per_day := coalesce(v_max_per_day, v_set.max_bookings_per_day);

  -- 2.1.2 Booking window.
  if not v_override then
    if v_occ.starts_at > now() + make_interval(days => v_window_days) then
      return (null, null, null, null, 'outside_booking_window')::book_class_result;
    end if;
  elsif v_occ.starts_at > now() + make_interval(days => v_window_days) then
    v_bypassed := v_bypassed || 'booking_window'::text;
  end if;

  -- 2.1.3 Booking cutoff. Default 0 — booking allowed right up to start.
  -- Decision 100 (c): a staff add (studiior.staff_add, set by staff_book_member
  -- for a roster or profile booking before the class starts) is not bound by
  -- the booking cut-off either.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif not v_override then
    if v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
      return (null, null, null, null, 'past_booking_cutoff')::book_class_result;
    end if;
  elsif v_occ.starts_at < now() + make_interval(mins => v_set.booking_cutoff_minutes) then
    v_bypassed := v_bypassed || 'booking_cutoff'::text;
  end if;

  -- 2.1.3b Decision 30 belt: a self-serve LEAD owed a free first class must
  -- spend it on the free path (book_first_free), not a paid drop-in. Gated on
  -- status = 'lead' — Decision 15's self-signup with no plan; an active member
  -- (including one bringing a guest through book_guest, which books their own
  -- seat here) is never a lead and books normally. Fires only when they book
  -- themselves (not desk/override) and are still eligible, and before the waiver
  -- gate, so a fresh unsigned lead is routed to the free path (which gates the
  -- waiver at check-in) rather than told to sign. The switch off makes
  -- free_first_eligibility return ok=false, so nothing here fires.
  if v_is_self and not (v_is_desk or v_trusted or v_override)
     and v_member.status = 'lead'
     and (free_first_eligibility(v_occ.studio_id, v_member.id) ->> 'ok')::boolean then
    return (null, null, null, null, 'use_free_first')::book_class_result;
  end if;

  -- 2.1.3c Decision 73: while this member's free first class is still
  -- PROVISIONAL (Decision 30 grouped — booked but awaiting its cutoff), they may
  -- not make any other app booking OR join a waitlist. A pending free class is
  -- undecided, and stacking bookings on top of it is what this prevents. Self
  -- only (a desk or service booking is never affected); never the free-first
  -- booking itself (that goes through book_first_free, not here); and a
  -- studio-offered waitlist PROMOTION is exempt (respond_to_offer sets
  -- studiior.waitlist_promoting). Tied to a host-null guest_passes row, so it is
  -- precisely a free-first seat and inert for every member not holding one.
  if v_is_self and not (v_is_desk or v_trusted)
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and exists (
       select 1 from bookings b
         join guest_passes gp on gp.guest_booking_id = b.id and gp.host_member_id is null
        where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
          and b.payment_source = 'comp' and b.provisional and b.status = 'booked')
  then
    return (null, null, null, null, 'free_first_pending')::book_class_result;
  end if;

  -- 2.1.4 Waiver. Not overridable. Decision 34: a signature is tied to a waiver
  -- version, and a NEW version marked requires_resign turns an older signature
  -- stale — a member who signed only an earlier required version is treated as
  -- unsigned. A studio with no version yet is unaffected (the current-version
  -- subquery finds nothing), so existing bare-timestamp signatures stand.
  if v_set.require_waiver then
    if v_member.waiver_signed_at is null then
      -- Part B: require_waiver is on but the studio has published NO version, so
      -- there is nothing to sign in the app. A distinct reason, so the member is
      -- pointed at the studio rather than told to "please sign" a screen with
      -- nothing on it. The desk paper path can still sign them.
      if not exists (select 1 from waiver_versions where studio_id = v_occ.studio_id) then
        return (null, null, null, null, 'waiver_unavailable')::book_class_result;
      end if;
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
    if exists (
      select 1 from waiver_versions wv
       where wv.studio_id = v_occ.studio_id
         and wv.requires_resign
         and wv.created_at = (select max(created_at) from waiver_versions
                               where studio_id = v_occ.studio_id)
         and not exists (select 1 from waiver_signatures ws
                          where ws.member_id = v_member.id and ws.version_id = wv.id))
    then
      return (null, null, null, null, 'waiver_not_signed')::book_class_result;
    end if;
  end if;

  -- 2.1.5 Member status — Decision 15. A `lead` passes here, and is held to
  -- drop-in by the guard after §2.2 resolution below.
  if not book_class_status_ok(v_member.status) then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- 2.1.6 No existing live booking for this occurrence. Not overridable.
  -- Mirrors the bookings_one_live_per_member partial unique index.
  if exists (
    select 1 from bookings
     where occurrence_id = p_occurrence_id
       and member_id     = p_member_id
       and status in ('booked','waitlisted','attended','no_show','pending_payment')
  ) then
    -- 'pending_payment' is in this list, and deliberately NOT in the daily or
    -- forward limit counts below: a member may not start two checkouts for the
    -- same class, but three abandoned checkouts must not exhaust the limits on
    -- classes they never paid for.
    return (null, null, null, null, 'already_booked')::book_class_result;
  end if;

  -- 2.1.7 Daily limit, counted in studio-local days.
  if v_max_per_day is not null then
    select count(*) into v_day_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted','attended','no_show')
       and (o.starts_at at time zone v_tz)::date
         = (v_occ.starts_at at time zone v_tz)::date;

    if v_day_count >= v_max_per_day then
      if v_override then
        v_bypassed := v_bypassed || 'daily_limit'::text;
      else
        return (null, null, null, null, 'daily_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- 2.1.8 Forward limit on live future bookings.
  if v_set.max_future_bookings is not null then
    select count(*) into v_future_count
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = p_member_id
       and b.studio_id = v_occ.studio_id
       and b.status in ('booked','waitlisted')
       and o.starts_at > now();

    if v_future_count >= v_set.max_future_bookings then
      if v_override then
        v_bypassed := v_bypassed || 'future_limit'::text;
      else
        return (null, null, null, null, 'future_limit_reached')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 3. Payment source resolution — Business Rules §2.2, Decision 1.
  --    unlimited membership -> limited membership allowance -> pack credits
  --    soonest expiry first -> drop-in. The member never chooses.
  --    Consumed at booking time, not at attendance (§2.2, §6).
  -- ===========================================================================

  if v_comp then
    -- §2.4: nothing consumed, nothing charged. The booking is an ordinary
    -- 'booked' row, so check-in, challenges and milestones count it exactly
    -- like any other attendance. Rule 2.1.9 is vacuous — no membership is
    -- paying, so no membership's class-type restriction applies.
    v_pay     := 'comp';
    v_consume := false;
  else
    for v_cand in
      select ms.id,
             ms.credits_remaining,
             mp.restrictions,
             case
               -- credits_per_period null on a recurring plan == unlimited
               -- (Data Model §7).
               when mp.type = 'recurring'
                    and mp.credits_per_period is null
                    and ms.credits_remaining is null              then 1
               when mp.type = 'recurring'
                    and coalesce(ms.credits_remaining, 0) > 0     then 2
               when mp.type in ('class_pack','drop_in','trial')
                    and coalesce(ms.credits_remaining, 0) > 0     then 3
               else 99
             end as priority
        from memberships ms
        join membership_plans mp on mp.id = ms.plan_id
       where ms.member_id = p_member_id
         -- Decision 100: when staff pin a specific plan, consider only it.
         and (p_membership_id is null or ms.id = p_membership_id)
         and ms.studio_id = v_occ.studio_id
         -- Decision 116: a private pack is spent only at the private booking
         -- step, never on a group class (a holder of only a private pack books
         -- a group class as a drop-in, exactly as before).
         and not coalesce(mp.private_pack, false)
         -- §7.3 / Decision 4: past_due blocks NEW bookings only once the
         -- studio's grace period has run out.
         and (
               ms.status in ('active','trialing')
            or (ms.status = 'past_due'
                and now() < coalesce(ms.current_period_end, now())
                            + make_interval(days => v_set.payment_grace_days))
         )
         -- §7.4: a frozen membership cannot book.
         and not (ms.freeze_start is not null and ms.freeze_end is not null
                  and v_today between ms.freeze_start and ms.freeze_end)
         -- §6: a credit cannot be spent past its expiry.
         and (ms.expires_on is null or ms.expires_on >= v_today)
       order by priority,
                ms.expires_on asc nulls last,   -- soonest expiry first
                ms.created_at asc
    loop
      exit when v_cand.priority = 99;

      -- §2.1.9 plan restrictions: an empty or absent class_type_ids covers
      -- everything.
      v_covers := (v_cand.restrictions -> 'class_type_ids') is null
               or jsonb_typeof(v_cand.restrictions -> 'class_type_ids') <> 'array'
               or jsonb_array_length(v_cand.restrictions -> 'class_type_ids') = 0
               or (v_occ.class_type_id is not null
                   and jsonb_exists(v_cand.restrictions -> 'class_type_ids',
                                    v_occ.class_type_id::text));

      if not v_covers then
        v_restricted := true;   -- remembered for the §2.1.9 failure below
        continue;
      end if;

      v_pay        := case when v_cand.priority in (1, 2)
                           then 'membership'::payment_source
                           else 'class_pack'::payment_source end;
      v_membership := v_cand.id;
      v_consume    := v_cand.priority in (2, 3);
      exit;
    end loop;

    if v_pay is null then
      -- Decision 100: staff pinned a plan that did not resolve or does not cover
      -- this class. Refuse with plan_not_covering rather than falling to drop-in.
      if p_membership_id is not null then
        return (null, null, null, null, 'plan_not_covering')::book_class_result;
      end if;
      -- §2.1.9: the member holds a live plan and it does not cover this class
      -- type. That is a specific refusal, not a silent fall-through to drop-in.
      if v_restricted then
        if v_override then
          v_bypassed := v_bypassed || 'plan_restriction'::text;
        else
          return (null, null, null, null, 'class_type_not_in_plan')::book_class_result;
        end if;
      end if;
      -- §2.2 priority 4: nothing covers it, so the class is a drop-in. The
      -- charge itself is a payments row raised by the caller against the
      -- returned booking; no credit is consumed here.
      -- Decision 49: the plan they would book on is frozen. Rather than
      -- silently charge a drop-in, refuse with its own reason (the member app
      -- says "paused until {date}"). A usable non-frozen pack was already
      -- resolved above, so this only fires when a frozen membership is the
      -- only plan they have.
      if exists (
        select 1 from memberships ms2
         where ms2.member_id = p_member_id and ms2.studio_id = v_occ.studio_id
           and ms2.freeze_start is not null and ms2.freeze_end is not null
           and v_today between ms2.freeze_start and ms2.freeze_end
      ) then
        return (null, null, null, null, 'membership_frozen')::book_class_result;
      end if;
      v_pay := 'drop_in';

      -- Decision 73 (c): pay at the desk is EARNED. This booking resolved to an
      -- unpaid desk drop-in; refuse it (desk_pay_blocked) when the member has
      -- lost the privilege. 'earned' mode: once they have a no-show or late
      -- cancel on a desk booking (members.desk_pay_blocked_at set). 'first_visit
      -- _only' mode: once they have ever held a desk booking that was not
      -- cancelled in time. The app then shows "pay online to book". Self only; a
      -- desk/staff booking and a studio-offered waitlist promotion are never
      -- blocked, and the instructor desk RPCs do not reach book_class at all.
      if v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           (coalesce(v_set.desk_pay_mode, 'earned') = 'earned'
              and exists (select 1 from members dm
                           where dm.id = p_member_id and dm.desk_pay_blocked_at is not null))
           or
           (coalesce(v_set.desk_pay_mode, 'earned') = 'first_visit_only'
              and exists (select 1 from bookings db
                           where db.member_id = p_member_id and db.studio_id = v_occ.studio_id
                             and db.payment_source = 'drop_in' and db.status <> 'cancelled'))
         )
      then
        return (null, null, null, null, 'desk_pay_blocked')::book_class_result;
      end if;

      -- Decision 73: a studio may cap how many UNPAID app bookings a member
      -- holds (max_unpaid_bookings; null = no limit = today's behaviour). This
      -- booking has resolved to an unpaid drop-in; if the member already holds
      -- that many unpaid drop-ins, refuse with pay_first — the app then offers
      -- Pay now / Pay at the desk. Self only: a desk booking (money at the
      -- counter) and a studio-offered waitlist promotion are never capped. A
      -- booking counts while it is a live drop-in with no settling payment row;
      -- a desk or Pay-now payment clears it (73b flips payment_source off
      -- drop_in), so a paid booking no longer counts.
      if v_set.max_unpaid_bookings is not null
         and v_is_self and not (v_is_desk or v_trusted)
         and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
         and (
           select count(*) from bookings b
            where b.member_id = p_member_id and b.studio_id = v_occ.studio_id
              and b.payment_source = 'drop_in'
              and b.status in ('booked', 'pending_payment')
              and not exists (select 1 from payments p
                               where p.booking_id = b.id
                                 and p.status in ('succeeded', 'partially_refunded'))
         ) >= v_set.max_unpaid_bookings
      then
        return (null, null, null, null, 'pay_first')::book_class_result;
      end if;
    end if;
  end if;

  -- The seat is held while the member pays for it.
  --
  -- Only when the MEMBER is booking their own drop-in and the studio has a
  -- connected Stripe account. A staff booking at the desk is money changing
  -- hands in the room, and a studio with no Stripe connected has no checkout to
  -- send anyone to — both of those still book outright, exactly as before, which
  -- is also why every existing fixture in the suite is unaffected.
  if v_pay = 'drop_in' and p_source = 'member'
     and (exists (
       select 1 from studios s
        where s.id = v_occ.studio_id and s.stripe_account_id is not null
     )
     -- Decision 88 (e): the online checkout seat is a payment hold, never a
     -- confirmed unpaid seat. checkout_hold_class sets this flag.
     or coalesce(current_setting('studiior.checkout_hold', true), '') = '1')
  then
    v_status := 'pending_payment';
  end if;

  -- Decision 103 (p): under 'staff_only' a member never leaves a seat confirmed
  -- and unpaid. Self only; staff, the desk, a studio-offered waitlist promotion
  -- and the online checkout hold (checkout_hold_class) are unchanged.
  if v_pay = 'drop_in' and v_status = 'booked'
     and v_is_self and not (v_is_desk or v_trusted)
     and coalesce(v_set.desk_pay_mode, 'earned') = 'staff_only'
     and current_setting('studiior.waitlist_promoting', true) is distinct from '1'
     and current_setting('studiior.checkout_hold', true) is distinct from '1'
  then
    return (null, null, null, null, 'pay_online')::book_class_result;
  end if;

  -- Decision 15's second half, after §2.2 has resolved who pays. A lead has
  -- bought nothing, so it should always be drop-in by this point; if it is
  -- not, staff have attached a plan to somebody they never activated, and
  -- spending its credits is not what `lead` is meant to allow.
  if v_member.status = 'lead' and v_pay <> 'drop_in' then
    return (null, null, null, null, 'member_not_active')::book_class_result;
  end if;

  -- ===========================================================================
  -- 2.1.9 SUSPENSION — Decision 24.
  --
  -- In the §2.1 gate and not beside the peak rule, because it has nothing to do
  -- with which plan pays: a suspended member is suspended whatever they were
  -- going to book it with, including a drop-in they would have paid cash for.
  --
  -- IT RESTRICTS ADVANCE BOOKING ONLY. Same-day still works, on whatever seats
  -- are left — the penalty is losing the ability to hold a place ahead of
  -- everyone else, not being shut out of the studio. A suspension that stopped
  -- somebody walking in would cost the studio the sale as well as the member the
  -- class, and it would be a harsher thing than any studio described wanting.
  --
  -- The allowance still applies on top: a suspension does not hand out free peak
  -- slots, and a member with nothing left is refused by the rule below whether
  -- or not they are suspended.
  --
  -- Overridable, like the other capacity-shaped rules. A studio that wants to
  -- let somebody in anyway has heard the reason at the counter.
  -- ===========================================================================
  v_susp := member_suspension(p_member_id);
  if v_susp is not null and (v_susp ->> 'suspended')::boolean
     and (v_occ.starts_at at time zone v_tz)::date > v_today
  then
    if v_override then
      v_bypassed := v_bypassed || 'suspended'::text;
    else
      return (null, null, null, null, 'suspended')::book_class_result;
    end if;
  end if;

  -- ===========================================================================
  -- 3b. THE PEAK ALLOWANCE — Decision 24.
  --
  -- AFTER §2.2, and that placement is the whole correctness argument: the plan
  -- that PAYS is the plan held to its allowance. Resolving it up in the §2.1
  -- gate would mean a second plan-priority query beside the one rules 2 and 7
  -- use, and the two would pick the same plan right up until they did not —
  -- a member holding both an unlimited plan and a pack would have the pack's
  -- booking measured against the unlimited plan's allowance.
  --
  -- Only a membership can consume one. A drop-in and a pack cannot carry an
  -- allowance at all (migration 104's CHECK), so `v_pay = 'membership'` is not
  -- an optimisation, it is the rule.
  --
  -- peak_allowance_state() answers null for a plan with no allowance AND for a
  -- studio with the switch off, so a studio that has never heard of this
  -- feature takes one null check and nothing else.
  --
  -- WAITLISTING NEEDS NO SPECIAL CASE. This refuses before §4, so a member with
  -- nothing left cannot join the queue for a peak class either — which is the
  -- honest answer, rather than letting them wait for an offer they could not
  -- accept. And nothing is CONSUMED here: the ledger row is written by the
  -- trigger when a seat actually becomes real, so a waitlisted row costs
  -- nothing and a promotion costs one. `respond_to_offer()` cancels the
  -- waitlist row and calls this function again, so a promotion is measured
  -- against the allowance as it stands at that moment, not at join time.
  -- ===========================================================================
  if v_pay = 'membership' and v_membership is not null
     and occurrence_is_peak(p_occurrence_id)
  then
    v_peak := peak_allowance_state(v_membership,
                                   (v_occ.starts_at at time zone v_tz)::date);
    if v_peak is not null and (v_peak ->> 'remaining')::int <= 0 then
      if v_override then
        v_bypassed := v_bypassed || 'peak_allowance'::text;
      else
        return (null, null, null, null, 'peak_allowance_exhausted')::book_class_result;
      end if;
    end if;
  end if;

  -- ===========================================================================
  -- 4. Capacity — §2.1.10, §4.1, §5. booked_count was read under the lock.
  -- ===========================================================================

  -- §4.2: a pending waitlist offer HOLDS its seat — the offered member was
  -- formally offered it, and general booking must not take it from under them.
  -- Derived from live offers at gate time rather than cached: booked_count goes
  -- on counting real seats only, so the nightly reconcile stays a no-op, and the
  -- hold ends the instant the offer does (expired-but-unswept offers hold
  -- nothing — occurrence_seats_held gates on expires_at > now()). The offered
  -- member's own offer is excluded, or accepting through respond_to_offer would
  -- be refused for the very seat they were offered.
  v_held      := occurrence_seats_held(p_occurrence_id, p_member_id);
  v_phys_full := v_occ.booked_count >= v_occ.capacity;
  v_full      := (v_occ.booked_count + v_held) >= v_occ.capacity;

  if v_full and not v_override then
    if not v_set.waitlist_enabled then
      return (null, null, null, null, 'class_full')::book_class_result;
    end if;

    -- §4.4: no promotions inside waitlist_cutoff_minutes, so joining there is
    -- an offer that can never be made.
    if v_occ.starts_at < now() + make_interval(mins => v_set.waitlist_cutoff_minutes) then
      return (null, null, null, null, 'waitlist_closed')::book_class_result;
    end if;

    -- §4.1: strictly FIFO, no priority tiers in V1, and NO credit consumed on
    -- joining. The paying source is re-resolved when the offer is accepted
    -- (§4.2.4), so it is deliberately left null on the row — including for a
    -- comp, whose comp intent must be supplied again at promotion.
    select coalesce(max(waitlist_position), 0) + 1
      into v_position
      from bookings
     where occurrence_id = p_occurrence_id
       and status = 'waitlisted';

    insert into bookings (
      studio_id, occurrence_id, member_id, status, source,
      payment_source, membership_id, waitlist_position
    ) values (
      v_occ.studio_id, p_occurrence_id, p_member_id, 'waitlisted', p_source,
      null, null, v_position
    ) returning id into v_booking_id;

    update class_occurrences
       set waitlist_count = waitlist_count + 1
     where id = p_occurrence_id;

    return (v_booking_id, 'waitlisted'::booking_status, null, v_position, null)
           ::book_class_result;
  end if;

  if v_full then
    -- §2.3 / §5 / §14: a staff override reaches here. Two shapes, told apart for
    -- the audit: physically full is a walk-in booked OVER capacity; held-only is
    -- the desk deliberately taking a seat reserved for a waitlisted member (the
    -- offer stands and will fail on acceptance — a deliberate act, §14). The hold
    -- is never applied to an override, so front desk can always seat someone.
    if v_phys_full then
      v_bypassed := v_bypassed || 'capacity'::text;
    else
      v_bypassed := v_bypassed || 'held_seat'::text;
    end if;
  end if;

  -- ===========================================================================
  -- 5. Write. Booking, ledger and booked_count, one transaction.
  -- ===========================================================================

  insert into bookings (
    studio_id, occurrence_id, member_id, status, source,
    payment_source, membership_id, override_reason, overridden_rules
  ) values (
    v_occ.studio_id, p_occurrence_id, p_member_id, v_status, p_source,
    v_pay, case when v_pay in ('membership','class_pack') then v_membership end,
    -- §2.3: a reason that bypassed nothing was not an override, so it is not
    -- recorded as one.
    case when array_length(v_bypassed, 1) is not null then p_override_reason end,
    case when array_length(v_bypassed, 1) is not null then v_bypassed end
  ) returning id into v_booking_id;

  if v_consume then
    -- §6: the balance is derived from the ledger, never edited in place, and
    -- every row carries balance_after so any point in history is
    -- reconstructable without replaying. balance_after is the member's total
    -- credit balance across every source; the member row lock above makes the
    -- read-then-write safe.
    select coalesce(sum(delta), 0) into v_balance
      from credit_ledger
     where studio_id = v_occ.studio_id
       and member_id = p_member_id;

    insert into credit_ledger (
      studio_id, member_id, membership_id, delta, reason,
      booking_id, balance_after, expires_at, actor_user_id
    )
    select v_occ.studio_id, p_member_id, v_membership, -1, 'booking',
           v_booking_id, v_balance - 1,
           case when ms.expires_on is not null
                then (ms.expires_on + 1)::timestamp at time zone v_tz end,
           v_actor
      from memberships ms
     where ms.id = v_membership
    returning id into v_ledger_id;

    -- credits_remaining is a cache. Written in the same transaction as the
    -- ledger row, never independently of it.
    update memberships
       set credits_remaining = credits_remaining - 1
     where id = v_membership;

    update bookings set credit_entry_id = v_ledger_id where id = v_booking_id;
  end if;

  update class_occurrences
     set booked_count = booked_count + 1
   where id = p_occurrence_id;

  -- §2.3 / §13: every override that actually bypassed a rule is audited with
  -- actor and reason. The booking row carries the same reason (above) so it is
  -- visible without a join to audit_logs.
  if v_override and array_length(v_bypassed, 1) is not null then
    insert into audit_logs (
      studio_id, actor_user_id, action, entity_table, entity_id, after
    ) values (
      v_occ.studio_id, v_actor, 'booking.override', 'bookings', v_booking_id,
      jsonb_build_object(
        'reason',        p_override_reason,
        'rules_bypassed', to_jsonb(v_bypassed),
        'occurrence_id', p_occurrence_id,
        'member_id',     p_member_id,
        'over_capacity', v_occ.booked_count + 1 > v_occ.capacity
      )
    );
  end if;

  -- Decision 30 amendment: a seat that counts toward the headcount may have just
  -- completed a free class's confirm-at total, confirming its provisional free
  -- seats at once. A no-op when the class has none or is still short.
  if v_status in ('booked', 'pending_payment') then
    perform confirm_provisional_seats_run(p_occurrence_id);
  end if;

  -- The caller needs to know it is holding rather than booked, because that is
  -- what decides whether the member is sent to Checkout next.
  return (v_booking_id, v_status, v_pay, null, null)
         ::book_class_result;
end $function$;

-- ---- book_first_free
CREATE OR REPLACE FUNCTION public.book_first_free(p_occurrence_id uuid, p_member_id uuid DEFAULT NULL::uuid, p_fee_choice text DEFAULT NULL::text, p_fee_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_occ    class_occurrences%rowtype;
  v_member members%rowtype;
  v_set    studio_settings%rowtype;
  v_ser    class_series%rowtype;
  v_cfg_tier guarantee_tier;
  v_tz     text;
  v_elig   jsonb;
  v_free   int;
  v_head   int;
  v_cut    timestamptz;
  v_prov   boolean;
  v_booking uuid;
  v_pass    uuid;
  v_fee_req boolean := false;
  v_covers  boolean := false;
begin
  select * into v_occ from class_occurrences where id = p_occurrence_id for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;

  -- Decision 100: staff may book a member's free first class (desk-up). Self when
  -- p_member_id is null, which is how the member's own call resolves.
  if p_member_id is not null then
    if not (coalesce(is_desk_up(v_occ.studio_id), false) or is_service_context()
            or coalesce(current_setting('studiior.late_add', true) = '1', false)
            -- Decision 90 (a): book_friend books the friend's free first class.
            or coalesce(current_setting('studiior.friend_booking', true) = '1', false)) then
      return jsonb_build_object('ok', false, 'reason', 'not_authorised');
    end if;
    select * into v_member from members
     where id = p_member_id and studio_id = v_occ.studio_id and deleted_at is null;
  else
    select * into v_member from members
     where studio_id = v_occ.studio_id and user_id = auth.uid();
  end if;
  if not found then return jsonb_build_object('ok', false, 'reason', 'not_authorised'); end if;

  -- Decision 100 amendment (b): a late add by the class's own instructor is not
  -- desk-up, so use the unguarded eligibility twin under the flag (the picker
  -- already offered free first after its own check).
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.friend_booking', true) = '1', false) then
    v_elig := free_first_eligibility_run(v_occ.studio_id, v_member.id, null);
  else
    v_elig := free_first_eligibility(v_occ.studio_id, v_member.id);
  end if;
  if not (v_elig ->> 'ok')::boolean then return v_elig; end if;

  select * into v_set from studio_settings where studio_id = v_occ.studio_id;
  select timezone into v_tz from studios where id = v_occ.studio_id;

  if v_occ.status <> 'scheduled' then return jsonb_build_object('ok', false, 'reason', 'class_not_bookable'); end if;
  if current_setting('studiior.late_add', true) = '1' then
    if v_occ.ends_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_ended'); end if;
  elsif v_occ.starts_at <= now() then return jsonb_build_object('ok', false, 'reason', 'class_in_past'); end if;
  if not month_published(v_occ.studio_id, v_occ.starts_at) then
    return jsonb_build_object('ok', false, 'reason', 'month_not_published');
  end if;
  if studio_hides_unstaffed(v_occ.studio_id) and v_occ.staffing <> 'assigned' then
    return jsonb_build_object('ok', false, 'reason', 'not_staffed_yet');
  end if;
  if v_occ.hidden_from_members then
    return jsonb_build_object('ok', false, 'reason', 'class_hidden');
  end if;
  if v_occ.starts_at > now() + make_interval(days => coalesce(v_set.booking_window_days, 30)) then
    return jsonb_build_object('ok', false, 'reason', 'outside_booking_window');
  end if;
  -- Decision 100 (c): a staff add is not bound by the booking cut-off.
  if current_setting('studiior.late_add', true) = '1'
     or coalesce(current_setting('studiior.staff_add', true) = '1', false) then
    null;  -- a late add is inside the cutoff by definition; the flag bypasses it
  elsif v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0)) then
    return jsonb_build_object('ok', false, 'reason', 'past_booking_cutoff');
  end if;

  -- Decision 30 amendment (b): a per-class override. 'closed' = never, whatever
  -- the rules say; 'open' skips core_only and the series switch below (seat cap
  -- and peak still apply).
  if v_occ.free_first_override = 'closed' then
    return jsonb_build_object('ok', false, 'reason', 'free_first_closed_here');
  end if;

  if not coalesce(v_set.free_first_peak_allowed, true) and occurrence_is_peak(p_occurrence_id) then
    return jsonb_build_object('ok', false, 'reason', 'peak_not_allowed');
  end if;

  if v_occ.series_id is not null then
    select * into v_ser from class_series where id = v_occ.series_id;
  end if;
  v_cfg_tier := coalesce(v_occ.guarantee_tier,
                         case when v_occ.flex then 'flex'::guarantee_tier end,
                         v_ser.guarantee_tier,
                         case when v_ser.flex then 'flex'::guarantee_tier end,
                         'core'::guarantee_tier);
  if coalesce(v_set.free_first_core_only, false) and v_cfg_tier <> 'core'
     and v_occ.free_first_override is distinct from 'open'
     and coalesce(current_setting('studiior.free_on_flex', true), '') is distinct from '1' then
    return jsonb_build_object('ok', false, 'reason', 'flex_not_allowed');
  end if;
  if v_occ.series_id is not null
     and not coalesce(v_ser.free_first_allowed, true)
     and v_occ.free_first_override is distinct from 'open' then
    return jsonb_build_object('ok', false, 'reason', 'not_trial_class');
  end if;
  if v_set.free_first_seats_per_class is not null
     and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id and b.status = 'booked'
             and b.payment_source = 'comp'
             and exists (select 1 from guest_passes gp
                          where gp.guest_booking_id = b.id and gp.host_member_id is null))
         >= v_set.free_first_seats_per_class then
    return jsonb_build_object('ok', false, 'reason', 'free_seats_full');
  end if;

  v_free := v_occ.capacity - occurrence_seats_taken(p_occurrence_id)
                           - occurrence_seats_held(p_occurrence_id);
  if v_free < 1 then return jsonb_build_object('ok', false, 'reason', 'class_full'); end if;

  v_head := occurrence_seats_taken(p_occurrence_id) + 1;
  select cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id);
  v_prov := v_set.free_first_confirm_at is not null
            and v_cut is not null
            and v_head < v_set.free_first_confirm_at;

  -- Decision 103 (k): a studio call (p_member_id set) must choose due or waive
  -- while the studio's fee is above zero, the class is on or after the
  -- applies-from date and the member is not waived. A member's own call is
  -- unchanged (the app's reserve path takes the fee).
  if p_member_id is not null then
    -- A late add (Decision 100 b) asks whenever a fee is set, whatever the
    -- applies-from date, as it always has.
    v_fee_req := coalesce(v_set.free_first_reservation_fee_cents, 0) > 0
                 and v_member.reservation_fee_waived_at is null
                 and (coalesce(current_setting('studiior.late_add', true) = '1', false)
                      or (v_set.free_first_reservation_from is not null
                          and (v_occ.starts_at at time zone v_tz)::date >= v_set.free_first_reservation_from));
    -- Decision 103 (l): credit that covers the fee is used; no choice is asked.
    v_covers := v_fee_req and reservation_credit_available(v_occ.studio_id, v_member.id)
                              >= coalesce(v_set.free_first_reservation_fee_cents, 0);
    if v_fee_req and not v_covers and coalesce(p_fee_choice, '') not in ('due', 'waive', 'studio') then
      return jsonb_build_object('ok', false, 'reason', 'fee_choice_required');
    end if;
  end if;

  -- Mark this seat a free first class for the AFTER-INSERT notification trigger,
  -- which fires before the guest_passes row below is written.
  perform set_config('studiior.free_first', '1', true);

  insert into bookings (studio_id, occurrence_id, member_id, status, source,
                        payment_source, provisional, confirmed_at)
  values (v_occ.studio_id, p_occurrence_id, v_member.id, 'booked', 'member', 'comp',
          v_prov, case when v_prov then null else now() end)
  returning id into v_booking;
  update class_occurrences set booked_count = booked_count + 1 where id = p_occurrence_id;

  -- The shared once-ever ledger row. Decision 78: a no-show member's rebook
  -- REUSES this row (upsert on the once-ever index) rather than inserting a
  -- second — the index and its hard guarantee are untouched; the member's comp
  -- no_show bookings are what count the attempts.
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                            occurrence_id, guest_booking_id, status, waiver_signed_at)
  values (v_occ.studio_id, null, v_member.id, lower(btrim(v_member.email)),
          p_occurrence_id, v_booking,
          case when v_member.waiver_signed_at is not null then 'confirmed' else 'invited' end,
          v_member.waiver_signed_at)
  on conflict (studio_id, normalize_email_key(guest_email)) do update
    set host_member_id   = excluded.host_member_id,
        guest_member_id  = excluded.guest_member_id,
        occurrence_id    = excluded.occurrence_id,
        guest_booking_id = excluded.guest_booking_id,
        status           = excluded.status,
        waiver_signed_at = excluded.waiver_signed_at
  returning id into v_pass;

  perform confirm_provisional_seats_run(p_occurrence_id);

  if v_fee_req then
    perform apply_free_fee_choice(v_booking, case when v_covers then 'credit' else p_fee_choice end, p_fee_note);
  end if;

  return jsonb_build_object('ok', true, 'booking_id', v_booking,
    'guest_pass_id', v_pass, 'provisional', v_prov, 'credit_covered', v_covers);
end $function$;

-- ---- staff_book_member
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
  v_inside boolean;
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
  -- Decision 100 (c): staff never hit the booking cut-off. Before the class
  -- starts, inside booking_cutoff_minutes, the add goes through (the flag is
  -- read by book_class and book_first_free rule 2.1.3 only).
  v_inside := not v_late
              and v_occ.starts_at < now() + make_interval(mins => coalesce(v_set.booking_cutoff_minutes, 0));
  if v_inside then perform set_config('studiior.staff_add', '1', true); end if;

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
                               'inside_cutoff', coalesce(v_inside, false),
                               'note', nullif(btrim(coalesce(p_note,'')), '')));

  perform set_config('studiior.staff_add', '', true);
  return jsonb_build_object('ok', true, 'booking_id', v_booking, 'source', v_label,
                            'late', coalesce(v_late, false), 'member_first', v_member.first_name);
end $function$;

-- ---- staff_message_threads
create or replace function staff_message_threads(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_rows jsonb;
begin
  if not (coalesce(is_desk_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only studio staff can read messages' using errcode = 'PT403';
  end if;
  select coalesce(jsonb_agg(x order by x.last_message_at desc), '[]'::jsonb) into v_rows from (
    select t.id as thread_id, t.member_id,
      coalesce(nullif(btrim(m.preferred_name), ''),
               nullif(btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')), ''),
               m.email) as member_name,
      m.avatar_url as photo_path,
      t.last_message_at,
      (select msg.body from thread_messages msg where msg.thread_id = t.id
        order by msg.created_at desc limit 1) as latest,
      exists (select 1 from thread_messages msg
               where msg.thread_id = t.id and msg.sender_kind = 'member'
                 and msg.created_at > coalesce(t.last_staff_read_at, 'epoch'::timestamptz)) as unread,
      -- Decision 125: where the latest member message came from (app, website,
      -- email); "From website" when it is the website.
      (select msg.source from thread_messages msg where msg.thread_id = t.id and msg.sender_kind = 'member'
        order by msg.created_at desc limit 1) as latest_source
    from message_threads t
    join members m on m.id = t.member_id
    where t.studio_id = p_studio_id and t.last_message_at is not null
  ) x;
  return v_rows;
end $$;

-- ---- staff_message_thread
create or replace function staff_message_thread(p_thread_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_thread message_threads%rowtype; v_member members%rowtype;
  v_msgs jsonb; v_plan text; v_unpaid boolean; v_next jsonb;
begin
  select * into v_thread from message_threads where id = p_thread_id;
  if not found then raise exception 'no such thread' using errcode = 'PT404'; end if;
  if not (coalesce(is_desk_up(v_thread.studio_id), false) or is_service_context()) then
    raise exception 'only studio staff can read messages' using errcode = 'PT403';
  end if;
  select * into v_member from members where id = v_thread.member_id;

  select coalesce(jsonb_agg(x order by x.created_at), '[]'::jsonb) into v_msgs from (
    select msg.id, msg.sender_kind, msg.body, msg.created_at,
           -- Decision 125: the website and email details, shown above the first one.
           msg.source, msg.page_url, msg.given_name, msg.given_email, msg.given_phone,
           msg.attachment_path, msg.attachment_name, msg.attachment_bytes, msg.attachment_mime,
           case when msg.sender_kind = 'member'
                then coalesce(nullif(btrim(v_member.preferred_name), ''), v_member.first_name, 'Member')
                else coalesce(split_part(pr.full_name, ' ', 1), 'Studio') end as sender_name
      from thread_messages msg
      left join profiles pr on pr.id = msg.sender_user_id
     where msg.thread_id = p_thread_id
  ) x;

  select mp.name into v_plan
    from memberships ms join membership_plans mp on mp.id = ms.plan_id
   where ms.member_id = v_member.id and ms.status not in ('cancelled', 'expired')
   order by ms.starts_on desc limit 1;

  v_unpaid := exists (
    select 1 from bookings b join class_occurrences o on o.id = b.occurrence_id
     where b.member_id = v_member.id and b.payment_source = 'drop_in'
       and b.status in ('booked', 'pending_payment') and o.starts_at > now()
       and not exists (select 1 from payments p where p.booking_id = b.id
                        and p.status in ('succeeded', 'partially_refunded')));

  select jsonb_build_object('class_name', coalesce(o.name, ct.name), 'starts_at', o.starts_at)
    into v_next
    from bookings b join class_occurrences o on o.id = b.occurrence_id
    left join class_types ct on ct.id = o.class_type_id
   where b.member_id = v_member.id and b.status in ('booked', 'attended')
     and o.starts_at > now() and o.status = 'scheduled'
   order by o.starts_at limit 1;

  return jsonb_build_object(
    'ok', true, 'thread_id', p_thread_id, 'member_id', v_member.id,
    'member_name', coalesce(
      nullif(btrim(v_member.preferred_name), ''),
      nullif(btrim(coalesce(v_member.first_name, '') || ' ' || coalesce(v_member.last_name, '')), ''),
      v_member.email),
    'plan_name', v_plan, 'has_unpaid_booking', v_unpaid, 'next_booking', v_next,
    'messages', v_msgs);
end $$;

-- ---- staff_send_message
create or replace function staff_send_message(
  p_thread_id uuid, p_body text,
  p_attachment_path text default null, p_attachment_name text default null,
  p_attachment_bytes integer default null, p_attachment_mime text default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_thread message_threads%rowtype; v_member members%rowtype; v_studio studios%rowtype;
  v_msg uuid; v_fname text; v_html text;
  v_by_email boolean; v_dom text;
begin
  select * into v_thread from message_threads where id = p_thread_id;
  if not found then raise exception 'no such thread' using errcode = 'PT404'; end if;
  if not (coalesce(is_desk_up(v_thread.studio_id), false) or is_service_context()) then
    raise exception 'only studio staff can reply' using errcode = 'PT403';
  end if;
  if not coalesce((select messages_enabled from studio_settings where studio_id = v_thread.studio_id), false) then
    return jsonb_build_object('ok', false, 'reason', 'Messages are off for this studio');
  end if;

  if coalesce(btrim(p_body), '') = '' then
    return jsonb_build_object('ok', false, 'reason', 'Write a message before sending.');
  end if;
  if char_length(p_body) > 2000 then
    return jsonb_build_object('ok', false, 'reason', 'Keep your message to 2000 characters or fewer.');
  end if;
  if p_attachment_path is not null then
    if coalesce(p_attachment_bytes, 0) > 1048576 then
      return jsonb_build_object('ok', false, 'reason', 'That file is over 1 MB. Try a smaller photo or PDF.');
    end if;
    if coalesce(p_attachment_mime, '') not in ('image/jpeg','image/png','image/webp','application/pdf') then
      return jsonb_build_object('ok', false, 'reason', 'Photos and PDFs only.');
    end if;
  end if;

  insert into thread_messages (thread_id, studio_id, sender_kind, sender_user_id, body,
                        attachment_path, attachment_name, attachment_bytes, attachment_mime)
  values (p_thread_id, v_thread.studio_id, 'staff', auth.uid(), p_body,
          p_attachment_path, p_attachment_name,
          case when p_attachment_path is null then null else p_attachment_bytes end,
          case when p_attachment_path is null then null else p_attachment_mime end)
  returning id into v_msg;

  update message_threads set last_message_at = now(), last_staff_read_at = now()
   where id = p_thread_id;

  select * into v_member from members where id = v_thread.member_id;
  select * into v_studio from studios where id = v_thread.studio_id;
  select split_part(coalesce(pr.full_name, ss.email), ' ', 1) into v_fname
    from studio_staff ss left join profiles pr on pr.id = ss.user_id
   where ss.studio_id = v_thread.studio_id and ss.user_id = auth.uid() and ss.status = 'active'
   limit 1;
  v_html := replace(replace(replace(p_body, '&', '&amp;'), '<', '&lt;'), '>', '&gt;');
  v_html := replace(v_html, E'\n', '<br>');

  -- Decision 125 (4): a person with no app login, or whose latest message came
  -- from the website or by email, gets the reply in full by email
  -- (website_message_reply) instead of the "Open message" notice. Reply-To is
  -- the studio's contact_email plus, once inbound mail is set up
  -- (notification_config inbound_reply_domain), the thread's reply address.
  v_by_email := v_member.user_id is null
    or coalesce((select msg.source from thread_messages msg
                  where msg.thread_id = p_thread_id and msg.sender_kind = 'member'
                  order by msg.created_at desc limit 1), 'app') in ('website', 'email');
  if v_by_email then
    v_dom := nullif(btrim(coalesce(notification_setting('inbound_reply_domain'), '')), '');
    perform queue_notification(
      v_thread.studio_id, v_member.id, 'website_message_reply',
      jsonb_build_object(
        'staff_first_name', coalesce(nullif(v_fname, ''), 'The studio'),
        'message', p_body,
        'message_html', v_html,
        'studio_name', v_studio.name,
        'thread_id', p_thread_id,
        'reply_to_extra', case when v_dom is not null
                               then 'reply+' || v_thread.reply_token || '@' || v_dom end),
      'web_reply:' || v_msg::text);
    return jsonb_build_object('ok', true, 'message_id', v_msg, 'thread_id', p_thread_id, 'emailed', true);
  end if;

  perform queue_notification(
    v_thread.studio_id, v_member.id, 'message_to_member',
    jsonb_build_object(
      'staff_first_name', coalesce(nullif(v_fname, ''), 'The studio'),
      'message', p_body,
      'message_html', v_html,
      'messages_url', member_portal_url(v_thread.studio_id, '/messages'),
      'studio_name', v_studio.name),
    'msg_to_member:' || v_msg::text);

  return jsonb_build_object('ok', true, 'message_id', v_msg, 'thread_id', p_thread_id);
end $$;

-- ---- deliver_notification
create or replace function deliver_notification(p_notification_id uuid) returns bigint
language plpgsql security definer set search_path = public as $$
declare r record; v_transport text; v_ics text; n notifications%rowtype; v_tok text;
begin
  select * into n from notifications where id = p_notification_id;

  if n.template_key = 'campaign' and n.member_id is not null
     and not notification_wanted(n.member_id, 'campaign') then
    update notifications set status = 'cancelled' where id = p_notification_id;
    return null;
  end if;

  select * into r from render_notification(p_notification_id);

  -- Decision 80a fix: a token that could not be filled never reaches a member
  -- (render_notification stripped it); record it so we see it.
  if r.stripped is not null and array_length(r.stripped, 1) > 0 then
    foreach v_tok in array r.stripped loop
      insert into notification_render_warnings (notification_id, studio_id, template_key, token)
      values (p_notification_id, n.studio_id, n.template_key, v_tok);
    end loop;
  end if;

  if nullif(r.to_email, '') is null then
    raise exception 'notification % has no recipient address', p_notification_id
      using errcode = 'PT422',
            hint = 'Queued with no member, no staff user and no payload to_email.';
  end if;

  v_ics := notification_ics(p_notification_id);

  v_transport := notification_setting('transport');
  if v_transport = 'resend' then
    -- Decision 125 (4): a reply address added to the studio's own (comma list).
    return send_via_resend(r.to_email, r.from_name,
                           nullif(concat_ws(', ', nullif(r.reply_to, ''),
                                            nullif(n.payload ->> 'reply_to_extra', '')), ''),
                           r.subject, r.text_body, r.html_body, v_ics,
                           notification_envelope_domain(n.template_key));
  end if;
  raise exception 'unknown transport %', v_transport using errcode = 'PT501';
end $$;

-- ---- send_via_resend
create or replace function send_via_resend(
  p_to text, p_from_name text, p_reply_to text,
  p_subject text, p_text text, p_html text,
  p_ics text default null, p_from_domain text default null
) returns bigint
language plpgsql security definer set search_path = public as $$
declare v_key text; v_from text; v_body jsonb; v_method text; v_reply text;
begin
  v_key := notification_api_key();
  if v_key is null then
    raise exception 'RESEND_API_KEY is not configured'
      using errcode = 'PT503',
            hint = 'Set it in Vault as RESEND_API_KEY, or as app.resend_api_key '
                   'on the database. It is deliberately not in the repo.';
  end if;

  -- Campaign mail may ride its own verified domain; everything else, and a null
  -- domain, uses the transactional from_domain exactly as before.
  v_from := replace(p_from_name, '"', '') || ' <notifications@'
            || coalesce(nullif(p_from_domain, ''), notification_setting('from_domain')) || '>';

  v_body := jsonb_build_object('from', v_from, 'to', jsonb_build_array(p_to),
                               'subject', p_subject, 'text', p_text, 'html', p_html);
  -- Decision 65: replies go to the studio, named. Null/empty address → no header.
  -- Decision 125 (4): a comma list (the studio plus a thread reply address)
  -- goes as an array, each named the same way; one address is unchanged.
  if position(',' in coalesce(p_reply_to, '')) > 0 then
    v_body := v_body || jsonb_build_object('reply_to',
      (select jsonb_agg(resend_reply_to(p_from_name, btrim(a)))
         from unnest(string_to_array(p_reply_to, ',')) a where btrim(a) <> ''));
  else
    v_reply := resend_reply_to(p_from_name, p_reply_to);
    if v_reply is not null then
      v_body := v_body || jsonb_build_object('reply_to', v_reply);
    end if;
  end if;

  if nullif(p_ics, '') is not null then
    v_method := coalesce(substring(p_ics from 'METHOD:([A-Z]+)'), 'PUBLISH');
    v_body := v_body || jsonb_build_object('attachments', jsonb_build_array(
      jsonb_build_object(
        'filename', 'studiior.ics',
        'content', translate(encode(convert_to(p_ics, 'UTF8'), 'base64'), E'\n', ''),
        'content_type', 'text/calendar; charset=utf-8; method=' || v_method)));
  end if;

  return net.http_post(
    url := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || v_key,
                                  'Content-Type', 'application/json'),
    body := v_body,
    timeout_milliseconds := 8000);
end $$;

-- ---- template_sample_context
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
    'note_html', '<p>A thank-you for your patience.</p>')
  -- Decision 121 (a): the Barkada line, empty for every other plan.
  || jsonb_build_object('group_line', '', 'group_html', '')
  -- Decision 125 and 123 (b): the website message and the alarm sample tokens.
  || jsonb_build_object(
    'email', 'mari@example.com', 'phone', '+63 917 123 4567',
    'page_url', 'https://www.example.com/schedule',
    'problem', 'it took 3.1 seconds to load', 'since', '9:30 AM');
end $function$;

-- =============================================================================
-- Emails: the reply by email, the studio alert, the alarm in the new rule
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('website_message_reply', 'Re: your message to {studio_name}',
 E'Hi {first_name},\n\n{staff_first_name} from {studio_name} replied to your message:\n\n{message}\n\nJust reply to this email to answer.\n\n{studio_name}',
 '<p>Hi {first_name},</p>
<p>{staff_first_name} from {studio_name} replied to your message:</p>
<blockquote style="margin:0;padding:10px 14px;border-left:3px solid {accent};background:#F5F5F4;border-radius:6px;color:#44403C">{message_html}</blockquote>
<p>Just reply to this email to answer.</p>
<p>{studio_name}</p>', 'Decision 125 (4)'),
('website_message_to_studio', 'New website message from {first_name}',
 E'{first_name} sent a message from your website:\n\n> {message}\n\nEmail: {email}\nPhone: {phone}\nPage: {page_url}\n\nReply: {reply_url}',
 '<p><strong>{first_name}</strong> sent a message from your website:</p>
<blockquote style="margin:0;padding:10px 14px;border-left:3px solid {accent};background:#F5F5F4;border-radius:6px;color:#44403C">{message_html}</blockquote>
<p>Email: {email}<br>Phone: {phone}<br>Page: {page_url}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{reply_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Reply</a></td></tr></table>', 'Decision 125 (3)')
on conflict (key) do nothing;

-- 123 (b): the platform defaults say what the alert now means.
update notification_templates
   set subject = 'Your website schedule is down',
       text_body = E'Hi,\n\nThe class schedule on {studio_name}''s website has not loaded properly for the last three checks, about 45 minutes: {problem}. It started at {since}.\n\nVisitors still see the last schedule their device loaded. We keep checking every 15 minutes and will email you once when it is back. Every check is listed in Settings, Studio.\n\n{studio_name}',
       html_body = '<p>Hi,</p>
<p>The class schedule on {studio_name}''s website has not loaded properly for the last three checks, about 45 minutes: {problem}. It started at {since}.</p>
<p>Visitors still see the last schedule their device loaded. We keep checking every 15 minutes and will email you once when it is back. Every check is listed in Settings, Studio.</p>
<p>{studio_name}</p>',
       note = 'Decision 123 (b)'
 where key = 'public_schedule_alert';
update notification_templates
   set subject = 'Your website schedule is back',
       text_body = E'Hi,\n\nThe class schedule on {studio_name}''s website is loading normally again.\n\n{studio_name}',
       html_body = '<p>Hi,</p>
<p>The class schedule on {studio_name}''s website is loading normally again.</p>
<p>{studio_name}</p>',
       note = 'Decision 123 (b)'
 where key = 'public_schedule_recovered';

insert into notification_templates_overrides (studio_id, key, subject, body, body_html)
select s.id, v.key, v.subject, v.body, v.body_html
  from studios s,
  (values
   ('website_message_reply', 'Re: your message to RPC',
    E'Hi {first_name},\n\n{staff_first_name} from RPC replied to your message:\n\n{message}\n\nJust reply to this email if you have any more questions.\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi {first_name},</p>
<p>{staff_first_name} from RPC replied to your message:</p>
<blockquote style="margin:0;padding:10px 14px;border-left:3px solid {accent};background:#F5F5F4;border-radius:6px;color:#44403C">{message_html}</blockquote>
<p>Just reply to this email if you have any more questions.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('public_schedule_alert', 'Your website schedule is down',
    E'Hi,\n\nThe class schedule on the RPC website has not loaded properly for the last three checks, about 45 minutes: {problem}. It started at {since}.\n\nVisitors still see the last schedule their device loaded. We keep checking every 15 minutes and will email you once when it is back. Every check is listed in Settings, Studio.\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi,</p>
<p>The class schedule on the RPC website has not loaded properly for the last three checks, about 45 minutes: {problem}. It started at {since}.</p>
<p>Visitors still see the last schedule their device loaded. We keep checking every 15 minutes and will email you once when it is back. Every check is listed in Settings, Studio.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
   ('public_schedule_recovered', 'Your website schedule is back',
    E'Hi,\n\nGood news! The class schedule on the RPC website is loading normally again.\n\nSee you at the reformer!🎀\n\nRPC Studio',
    '<p>Hi,</p>
<p>Good news! The class schedule on the RPC website is loading normally again.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
  ) as v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- Decision 113 (a) style: the anon surface is EXACTLY SIXTEEN functions plus the
-- resend_webhook_inbox table; the sixteenth is website_message_begin.
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
  if not has_function_privilege('anon', 'website_message_begin(text,text,text,text,text,text,text)', 'execute') then
    raise exception 'website_message_begin is not anon';
  end if;
end $$;
