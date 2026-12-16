-- creates: ai_cost_micros_run(text,int,int), ai_month_run(uuid,timestamptz), ai_call_begin_run(uuid,text,int,timestamptz), ai_call_finish_run(uuid,boolean,int,int,text), ai_may_call_run(uuid,text), ai_call_begin(uuid,text,int), ai_call_finish(uuid,boolean,int,int,text), ai_usage(uuid), ai_cap_set(uuid,int), ai_post_run(uuid,uuid,text,jsonb), ai_usage_collect_run(), ai_check_run(uuid)
-- re-issues: queue_dashboard_narrative(uuid,text,uuid,date), reconcile_dashboard_narratives(), sweep_growth_insights(uuid,date), ai_draft_gate(uuid), daily_money_check(uuid)
-- =============================================================================
-- Step 82, Decision 150 parts 2 to 4: the AI usage log, the monthly cap, and the
-- AI key out of the database's reach.
--  (1) the timed AI calls go to the app server (/api/ai/run), signed with the
--      studio's Decision 128 key; the answer comes back the same shape and the
--      same reader takes it. anthropic_api_key() is dropped, so no function can
--      read the stored key. The stored copy itself stays until Deanna deletes it.
--  (2) ai_usage_log: one row a call, no prompt, reply or person
--  (3) ai_caps: 20 USD a month by default, changed by the owner only
--  (4) ai_usage for the Dashboard line
--  (5) ai_features and ai_models: the model and price of each feature
-- No new schedule, no new anon grant. The five re-issues are the newest hosted
-- definitions with only the lines marked Decision 150 changed.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- (5) One place for the model of each feature, and one for the prices.
-- Prices are USD per million tokens, which is also millionths of a dollar a token.
-- Closed to every client role: the app learns the model from ai_call_begin.
-- -----------------------------------------------------------------------------
create table ai_models (
  model       text primary key,
  input_usd   numeric not null check (input_usd >= 0),
  output_usd  numeric not null check (output_usd >= 0),
  priced_on   date not null default current_date
);
create table ai_features (
  feature     text primary key,
  label       text not null,
  model       text not null references ai_models (model),
  max_tokens  int  not null check (max_tokens between 1 and 32000),
  effort      text check (effort in ('low', 'medium', 'high')),
  timeout_ms  int  not null default 50000 check (timeout_ms between 1000 and 50000)
);
alter table ai_models enable row level security;
alter table ai_features enable row level security;
revoke all on ai_models, ai_features from public, anon, authenticated;
grant select, insert, update, delete on ai_models, ai_features to service_role;

insert into ai_models (model, input_usd, output_usd, priced_on) values
  ('claude-opus-5-5',   4.00, 20.00, '2026-12-16'),
  ('claude-sonnet-5-5', 2.00, 10.00, '2026-12-16'),
  ('claude-haiku-5-5',  0.10,  0.50, '2026-12-16');
insert into ai_features (feature, label, model, max_tokens, effort, timeout_ms) values
  ('daily_sentence',  'Dashboard sentences',        'claude-haiku-5-5',  4000, 'medium', 50000),
  ('weekly_summary',  'Weekly class summary',       'claude-opus-5-5',   4000, 'medium', 50000),
  ('retention_draft', 'Retention email drafts',     'claude-sonnet-5-5', 4000, 'low',    25000),
  ('brand_kit',       'Learn my style',             'claude-sonnet-5-5', 4000, null,     45000),
  ('post_edit',       'Schedule post edits',        'claude-sonnet-5-5', 4000, null,     45000),
  ('check',           'Connection check',           'claude-haiku-5-5',   300, 'low',    50000),
  ('weekly_review',   'Weekly review (build 3)',    'claude-opus-5-5',   8000, 'high',   50000),
  ('ask_studio',      'Ask your studio (build 4)',  'claude-opus-5-5',   8000, 'high',   50000);

-- -----------------------------------------------------------------------------
-- (2) One row a call. No prompt, no reply, no person. cost_micros is millionths
-- of a US dollar: the most the call could cost while it runs, the real cost after.
-- -----------------------------------------------------------------------------
create table ai_usage_log (
  id             uuid primary key default gen_random_uuid(),
  studio_id      uuid not null references studios (id) on delete cascade,
  feature        text not null references ai_features (feature),
  model          text not null,
  input_tokens   int,
  output_tokens  int,
  cost_micros    bigint not null default 0 check (cost_micros >= 0),
  status         text not null default 'started' check (status in ('started', 'ok', 'failed')),
  error          text check (length(error) <= 60),
  net_request_id bigint,
  created_at     timestamptz not null default now(),
  finished_at    timestamptz
);
create index ai_usage_log_studio_month on ai_usage_log (studio_id, created_at);
create index ai_usage_log_open on ai_usage_log (created_at) where status = 'started';
alter table ai_usage_log enable row level security;
revoke all on ai_usage_log from public, anon, authenticated;
grant select on ai_usage_log to authenticated;
grant select, insert, update, delete on ai_usage_log to service_role;
create policy ai_usage_log_manager_read on ai_usage_log
  for select to authenticated using (is_manager_up(studio_id));

-- (3) The cap. No row means the default, 20 USD. Written only by ai_cap_set.
create table ai_caps (
  studio_id  uuid primary key references studios (id) on delete cascade,
  cap_cents  int not null default 2000 check (cap_cents between 0 and 10000),
  capped_at  timestamptz,
  updated_at timestamptz not null default now()
);
alter table ai_caps enable row level security;
revoke all on ai_caps from public, anon, authenticated;
grant select on ai_caps to authenticated;
grant select, insert, update, delete on ai_caps to service_role;
create policy ai_caps_manager_read on ai_caps
  for select to authenticated using (is_manager_up(studio_id));

-- -----------------------------------------------------------------------------
-- The arithmetic. Rounded up, so the log never says less than the price list.
-- -----------------------------------------------------------------------------
create function ai_cost_micros_run(p_model text, p_input int, p_output int)
returns bigint language sql stable security definer set search_path = public as $$
  select coalesce((select ceil(greatest(coalesce(p_input, 0), 0) * m.input_usd
                             + greatest(coalesce(p_output, 0), 0) * m.output_usd)::bigint
                     from ai_models m where m.model = p_model), 0)
$$;

-- This month in the studio's own time zone.
create function ai_month_run(p_studio_id uuid, p_now timestamptz default now())
returns jsonb language sql stable security definer set search_path = public as $$
  with b as (
    select s.id, coalesce(s.timezone, 'UTC') as tz,
           date_trunc('month', p_now at time zone coalesce(s.timezone, 'UTC')) as m0
      from studios s where s.id = p_studio_id),
  r as (select b.*, b.m0 at time zone b.tz as lo, (b.m0 + interval '1 month') at time zone b.tz as hi from b),
  u as (select count(*) as calls, coalesce(sum(l.cost_micros), 0) as spent
          from r join ai_usage_log l on l.studio_id = r.id and l.created_at >= r.lo and l.created_at < r.hi)
  select jsonb_build_object(
    'cap_cents', coalesce(c.cap_cents, 2000),
    'spent_micros', u.spent, 'calls', u.calls,
    'month', to_char(r.m0, 'YYYY-MM-DD'),
    'resumes_on', to_char(r.m0 + interval '1 month', 'YYYY-MM-DD'),
    'paused', coalesce(c.cap_cents, 2000) = 0
              or u.spent >= coalesce(c.cap_cents, 2000)::bigint * 10000
              or coalesce(c.capped_at >= r.lo, false))
  from r cross join u left join ai_caps c on c.studio_id = r.id
$$;

-- Before a call: the most it could cost is set aside, under a lock, so two at
-- once cannot pass the cap. Refused means no call and no row.
create function ai_call_begin_run(p_studio_id uuid, p_feature text, p_input_tokens int, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = public as $$
declare f ai_features%rowtype; m jsonb; v_hold bigint; v_id uuid;
begin
  select * into f from ai_features where feature = p_feature;
  if not found then raise exception 'unknown AI feature' using errcode = 'PT400'; end if;
  perform pg_advisory_xact_lock(hashtextextended('ai_cap:' || p_studio_id::text, 0));
  m := ai_month_run(p_studio_id, p_now);
  if m is null then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_hold := ai_cost_micros_run(f.model, p_input_tokens, f.max_tokens);
  if (m ->> 'paused')::boolean
     or (m ->> 'spent_micros')::bigint + v_hold > (m ->> 'cap_cents')::bigint * 10000 then
    -- The first refusal of the month is remembered, for the note and the summary.
    if (m ->> 'cap_cents')::int > 0 then
      insert into ai_caps as c (studio_id, capped_at) values (p_studio_id, p_now)
      on conflict (studio_id) do update set capped_at = p_now
       where c.capped_at is null
          or date_trunc('month', c.capped_at at time zone coalesce((select timezone from studios where id = p_studio_id), 'UTC'))
             < (m ->> 'month')::timestamp;
    end if;
    return jsonb_build_object('ok', false, 'reason', 'ai_cap',
                              'cap_cents', (m ->> 'cap_cents')::int, 'resumes_on', m ->> 'resumes_on');
  end if;
  insert into ai_usage_log (studio_id, feature, model, cost_micros, created_at)
  values (p_studio_id, p_feature, f.model, v_hold, p_now) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'model', f.model, 'max_tokens', f.max_tokens,
                            'effort', f.effort, 'timeout_ms', f.timeout_ms);
end $$;

-- After a call. A call that was refused or failed before the model ran costs
-- nothing. One with no answer may have been charged, so it keeps the amount set aside.
create function ai_call_finish_run(p_id uuid, p_ok boolean, p_input int, p_output int, p_error text)
returns void language plpgsql security definer set search_path = public as $$
begin
  update ai_usage_log l
     set status = case when coalesce(p_ok, false) then 'ok' else 'failed' end,
         input_tokens = case when p_input is not null then greatest(p_input, 0) end,
         output_tokens = case when p_output is not null then greatest(p_output, 0) end,
         cost_micros = case
           when p_input is not null or p_output is not null then ai_cost_micros_run(l.model, p_input, p_output)
           when coalesce(p_ok, false) or coalesce(p_error, '') in ('timeout', 'no_answer') then l.cost_micros
           else 0 end,
         error = case when coalesce(p_ok, false) then null else left(coalesce(nullif(p_error, ''), 'failed'), 60) end,
         finished_at = now()
   where l.id = p_id and l.status = 'started';
end $$;

-- Who may start each kind of call from a screen. The timed ones are nobody's.
create function ai_may_call_run(p_studio_id uuid, p_feature text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(case p_feature
    when 'brand_kit'       then is_manager_up(p_studio_id)
    when 'post_edit'       then is_desk_up(p_studio_id)
    when 'retention_draft' then retention_can_act(p_studio_id)
    else false end, false)
$$;

create function ai_call_begin(p_studio_id uuid, p_feature text, p_input_tokens int)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not ai_may_call_run(p_studio_id, p_feature) then
    raise exception 'that is not yours to start' using errcode = 'PT403';
  end if;
  return ai_call_begin_run(p_studio_id, p_feature, least(greatest(coalesce(p_input_tokens, 0), 0), 1000000));
end $$;

create function ai_call_finish(p_id uuid, p_ok boolean, p_input int, p_output int, p_error text)
returns void language plpgsql security definer set search_path = public as $$
declare l ai_usage_log%rowtype;
begin
  select * into l from ai_usage_log where id = p_id;
  if not found or l.net_request_id is not null or not ai_may_call_run(l.studio_id, l.feature) then
    raise exception 'that is not your call' using errcode = 'PT403';
  end if;
  -- least() skips a null, so an unknown count is kept unknown by hand.
  perform ai_call_finish_run(p_id, p_ok,
    case when p_input is not null then least(p_input, 10000000) end,
    case when p_output is not null then least(p_output, 10000000) end, p_error);
end $$;

-- (4) The line on the Dashboard.
create function ai_usage(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'AI usage is for owners and managers' using errcode = 'PT403';
  end if;
  return ai_month_run(p_studio_id) || jsonb_build_object('can_change', coalesce(is_owner(p_studio_id), false));
end $$;

-- (3) The owner alone changes the cap. 0 turns AI off. A new cap lifts the pause.
create function ai_cap_set(p_studio_id uuid, p_cap_cents int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_old int;
begin
  if not coalesce(is_owner(p_studio_id), false) then
    raise exception 'Only the studio owner can change the AI cap.' using errcode = 'PT403';
  end if;
  if p_cap_cents is null or p_cap_cents not between 0 and 10000 then
    raise exception 'The cap must be between $0 and $100.' using errcode = 'PT400';
  end if;
  v_old := coalesce((select cap_cents from ai_caps where studio_id = p_studio_id), 2000);
  insert into ai_caps (studio_id, cap_cents) values (p_studio_id, p_cap_cents)
  on conflict (studio_id) do update set cap_cents = excluded.cap_cents, capped_at = null, updated_at = now();
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (p_studio_id, auth.uid(), 'ai_cap.changed', 'ai_caps', p_studio_id,
          jsonb_build_object('cap_cents', v_old), jsonb_build_object('cap_cents', p_cap_cents));
  return ai_usage(p_studio_id);
end $$;

-- -----------------------------------------------------------------------------
-- (1) The database asks the app server, signed with the studio's Decision 128
-- key. It holds no AI key and never calls the AI. Null when not connected.
-- -----------------------------------------------------------------------------
create function ai_post_run(p_studio_id uuid, p_log_id uuid, p_purpose text, p_request jsonb)
returns bigint language plpgsql security definer set search_path = public, net as $$
declare v_key text := push_dispatch_key(p_studio_id); v_body jsonb; v_ts bigint; v_req bigint;
begin
  if v_key is null then return null; end if;
  v_body := jsonb_build_object('studio_id', p_studio_id, 'purpose', p_purpose, 'items', '[]'::jsonb,
                               'timeout_ms', (select f.timeout_ms from ai_usage_log l join ai_features f on f.feature = l.feature
                                               where l.id = p_log_id),
                               'request', p_request);
  v_ts := extract(epoch from now())::bigint;
  v_req := net.http_post(
    url := coalesce(nullif(notification_setting('ai_run_url'), ''), 'https://app.studiior.com/api/ai/run'),
    body := v_body,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-studiior-studio', p_studio_id::text,
      'x-studiior-timestamp', v_ts::text,
      'x-studiior-signature', push_sign(v_key, v_ts, v_body::text)),
    timeout_milliseconds := 58000);
  update ai_usage_log set net_request_id = v_req where id = p_log_id;
  return v_req;
end $$;

-- Closes the timed calls: tokens and cost from the answer, or why there is none.
create function ai_usage_collect_run()
returns int language plpgsql security definer set search_path = public, net as $$
declare l record; j jsonb; n int := 0;
begin
  for l in
    select g.id, g.created_at, r.id as rid, r.status_code, r.content
      from ai_usage_log g left join net._http_response r on r.id = g.net_request_id
     where g.status = 'started' and (r.id is not null or g.created_at < now() - interval '15 minutes')
     order by g.created_at, g.id
  loop
    if l.rid is null or l.status_code is null then
      perform ai_call_finish_run(l.id, false, null, null, 'no_answer');
    else
      begin j := l.content::jsonb; exception when others then j := '{}'::jsonb; end;
      if l.status_code between 200 and 299 then
        perform ai_call_finish_run(l.id, true,
          coalesce((j #>> '{usage,input_tokens}')::int, 0) + coalesce((j #>> '{usage,cache_read_input_tokens}')::int, 0)
            + coalesce((j #>> '{usage,cache_creation_input_tokens}')::int, 0),
          (j #>> '{usage,output_tokens}')::int, null);
      else
        perform ai_call_finish_run(l.id, false, null, null, coalesce(j ->> 'error', 'http_' || l.status_code));
      end if;
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;

-- One small call, to prove the path and to list the models the key may use.
create function ai_check_run(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g jsonb; v_req bigint;
begin
  if not is_service_context() then
    raise exception 'the AI check runs as the backend' using errcode = 'PT403';
  end if;
  if push_dispatch_key(p_studio_id) is null then return jsonb_build_object('ok', false, 'reason', 'not_connected'); end if;
  g := ai_call_begin_run(p_studio_id, 'check', 100);
  if not (g ->> 'ok')::boolean then return g; end if;
  v_req := ai_post_run(p_studio_id, (g ->> 'id')::uuid, 'check', jsonb_build_object(
    'model', g ->> 'model', 'max_tokens', (g ->> 'max_tokens')::int,
    'output_config', jsonb_build_object('effort', g ->> 'effort'),
    'messages', jsonb_build_array(jsonb_build_object('role', 'user', 'content', 'Reply with the single word: ready'))));
  return jsonb_build_object('ok', true, 'id', g ->> 'id', 'request', v_req);
end $$;

-- ---- Re-issues ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.queue_dashboard_narrative(p_studio_id uuid, p_kind text, p_subject_id uuid DEFAULT NULL::uuid, p_for_date date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'net'
AS $function$
declare
  v_day date; v_facts jsonb; v_id uuid; v_key text; v_req bigint;
  v_model text; v_body jsonb;
  -- Decision 150: the model and the cap come from one place.
  v_feature text := case when p_kind = 'plan' then 'weekly_summary' else 'daily_sentence' end; v_gate jsonb;
begin
  if not is_service_context() then
    raise exception 'narratives are generated by the backend, not by a user'
      using errcode = 'PT403';
  end if;
  v_day := coalesce(p_for_date, studio_today(p_studio_id));
  v_facts := dashboard_facts(p_studio_id, p_kind, v_day, p_subject_id);

  -- Nothing to say is a valid answer and is recorded as one. A brief that
  -- manufactures an item every morning to look busy trains the owner to
  -- ignore it.
  if coalesce((v_facts ->> 'skip')::boolean, false) then
    insert into dashboard_narratives
      (studio_id, for_date, kind, subject_id, status, fallback, facts)
    values (p_studio_id, v_day, p_kind, p_subject_id, 'skipped',
            v_facts ->> 'reason', v_facts)
    on conflict (studio_id, for_date, kind,
                 coalesce(subject_id, '00000000-0000-0000-0000-000000000000'::uuid))
    do update set status = 'skipped', fallback = excluded.fallback, facts = excluded.facts
    returning id into v_id;
    return v_id;
  end if;

  insert into dashboard_narratives
    (studio_id, for_date, kind, subject_id, status, fallback, facts,
     model, prompt_version)
  values (p_studio_id, v_day, p_kind, p_subject_id, 'pending',
          v_facts ->> 'fallback', v_facts,
          (select f.model from ai_features f where f.feature = v_feature), dashboard_ai_setting('prompt_version'))
  on conflict (studio_id, for_date, kind,
               coalesce(subject_id, '00000000-0000-0000-0000-000000000000'::uuid))
  do update set status = 'pending', fallback = excluded.fallback,
                facts = excluded.facts, model = excluded.model,
                prompt_version = excluded.prompt_version,
                body = null, error = null, net_request_id = null,
                queued_at = now(), completed_at = null
  returning id into v_id;

  if dashboard_ai_setting('enabled') <> '1' then
    update dashboard_narratives set status = 'failed', completed_at = now(),
           error = 'The AI layer is switched off. The written figures stand.'
     where id = v_id;
    return v_id;
  end if;

  v_key := push_dispatch_key(p_studio_id);
  if v_key is null then
    -- An ordinary state, not an error: a fresh local stack has no key. The
    -- row keeps its fallback and the dashboard is complete without it.
    update dashboard_narratives set status = 'failed', completed_at = now(),
           error = 'This studio is not connected to the app server. The written figures stand.'
     where id = v_id;
    return v_id;
  end if;

  -- Decision 150 (3): set the most it could cost aside, or keep the written figures.
  v_gate := ai_call_begin_run(p_studio_id, v_feature,
              length(narrative_prompt(p_kind)) / 2 + length(jsonb_pretty(v_facts - 'fallback')) / 2 + 200);
  if not (v_gate ->> 'ok')::boolean then
    update dashboard_narratives set status = 'failed', completed_at = now(),
           error = 'The monthly AI cap is reached. The written figures stand.'
     where id = v_id;
    return v_id;
  end if;

  v_model := v_gate ->> 'model';
  v_body := jsonb_build_object(
    'model', v_model,
    'max_tokens', (v_gate ->> 'max_tokens')::int,
    'output_config', jsonb_build_object('effort', v_gate ->> 'effort'),
    'system', narrative_prompt(p_kind),
    'messages', jsonb_build_array(jsonb_build_object(
      'role', 'user',
      'content', jsonb_pretty(v_facts - 'fallback'))));

  -- Decision 150 (1): the app server makes the call, with its own key.
  v_req := ai_post_run(p_studio_id, (v_gate ->> 'id')::uuid, 'narrative', v_body);

  -- request_body is kept so a wrong sentence can be traced to what was sent.
  -- There is no key here to keep.
  update dashboard_narratives
     set net_request_id = v_req, request_body = v_body where id = v_id;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.reconcile_dashboard_narratives()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'net'
AS $function$
declare
  r record; resp record; v_txt text; v_json jsonb; v_lead uuid;
  v_allowed text[]; v_bad text;
  n_ready int := 0; n_rejected int := 0; n_failed int := 0; n_waiting int := 0;
begin
  if not is_service_context() then
    raise exception 'narratives are reconciled by the backend, not by a user'
      using errcode = 'PT403';
  end if;

  -- Decision 150 (2): the cost of every timed call, whatever its answer is worth.
  perform ai_usage_collect_run();

  for r in select * from dashboard_narratives
            where status = 'pending' and net_request_id is not null
  loop
    select * into resp from net._http_response where id = r.net_request_id;
    if not found then
      if r.queued_at < now() - interval '10 minutes' then
        update dashboard_narratives
           set status = 'failed', completed_at = now(),
               error = 'No answer within ten minutes. The written figures stand.'
         where id = r.id;
        n_failed := n_failed + 1;
      else
        n_waiting := n_waiting + 1;
      end if;
      continue;
    end if;

    if resp.status_code is null or resp.status_code not between 200 and 299 then
      update dashboard_narratives
         set status = 'failed', completed_at = now(),
             response_body = case when resp.content is null then null
                                  else jsonb_build_object('raw', left(resp.content, 2000)) end,
             error = coalesce(resp.error_msg, 'HTTP ' || coalesce(resp.status_code::text, '?'))
       where id = r.id;
      n_failed := n_failed + 1;
      continue;
    end if;

    begin
      -- Decision 147 (c): the answer is the first TEXT part, wherever it sits.
      v_json := narrative_answer_run(resp.content, r.kind);
    exception when others then
      update dashboard_narratives
         set status = 'failed', completed_at = now(),
             response_body = jsonb_build_object('raw', left(coalesce(resp.content,''), 2000)),
             error = 'The answer was not the JSON that was asked for.'
       where id = r.id;
      n_failed := n_failed + 1;
      continue;
    end;

    select array_agg(value #>> '{}') into v_allowed
      from jsonb_array_elements(r.facts -> 'allowed');
    v_bad := narrative_offending_number(v_json ->> 'text', coalesce(v_allowed, '{}'));

    -- A number nothing computed. Refused outright — the deterministic
    -- sentence is already correct and on the screen, and a caveat under a
    -- wrong figure is not a fix.
    if v_bad is not null then
      update dashboard_narratives
         set status = 'rejected', completed_at = now(),
             response_body = v_json,
             error = 'Refused: the sentence contained ' || v_bad
                     || ', which is not one of the figures it was given.'
       where id = r.id;
      n_rejected := n_rejected + 1;
      continue;
    end if;

    -- For the lead, the chosen insight must be one that was offered. The
    -- model may reorder the set; it may not add to it.
    v_lead := null;
    if r.kind = 'lead' then
      begin
        v_lead := (v_json ->> 'lead_id')::uuid;
      exception when others then v_lead := null; end;
      if v_lead is null or not exists (
           select 1 from jsonb_array_elements(r.facts -> 'figures' -> 'insights') i
            where (i ->> 'id')::uuid = v_lead) then
        update dashboard_narratives
           set status = 'rejected', completed_at = now(), response_body = v_json,
               error = 'Refused: it led on something that was not in the list.'
         where id = r.id;
        n_rejected := n_rejected + 1;
        continue;
      end if;
    end if;

    if coalesce(trim(v_json ->> 'text'), '') = '' then
      update dashboard_narratives
         set status = 'failed', completed_at = now(), response_body = v_json,
             error = 'Empty answer.'
       where id = r.id;
      n_failed := n_failed + 1;
      continue;
    end if;

    update dashboard_narratives
       set status = 'ready', completed_at = now(), body = trim(v_json ->> 'text'),
           lead_insight_id = v_lead, response_body = v_json, error = null
     where id = r.id;
    n_ready := n_ready + 1;
  end loop;

  return jsonb_build_object('ready', n_ready, 'rejected', n_rejected,
                            'failed', n_failed, 'waiting', n_waiting);
end $function$;

CREATE OR REPLACE FUNCTION public.sweep_growth_insights(p_studio_id uuid, p_week date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'net'
AS $function$
declare v_gi jsonb; v_ai boolean; v_key boolean; v_queued boolean := false;
begin
  if not is_service_context() then
    raise exception 'growth insights run as the backend, not as a user' using errcode = 'PT403';
  end if;
  v_gi := growth_insights(p_studio_id, p_week);

  -- One row per studio per week. The unique index treats a NULL subject as
  -- distinct, so ON CONFLICT would not catch it; delete then insert makes a
  -- re-run idempotent.
  delete from ai_insights
   where studio_id = p_studio_id and type = 'growth' and subject_id is null and for_date = p_week;
  insert into ai_insights
    (studio_id, type, severity, title, observation, why_it_matters, recommended_action,
     action_type, action_payload, subject_type, subject_id, for_date, status)
  values (p_studio_id, 'growth', 'info',
          'Classes to grow this week',
          coalesce(v_gi -> 'summary' ->> 'text', 'No growth numbers this week.'),
          'Core classes run regardless of bookings and pay the instructor; flex classes run only if they fill. Keeping the balance right is what grows the studio.',
          'Review this week''s proposals.',
          'growth', v_gi, 'studio', null, p_week, 'new');

  -- The optional one-paragraph summary: only when this studio's AI drafts are on
  -- AND the studio is connected to the app server. Either absent, the numbers stand without it.
  select coalesce(ai_drafts_enabled, false) into v_ai from studio_settings where studio_id = p_studio_id;
  v_key := push_dispatch_key(p_studio_id) is not null;
  if coalesce(v_ai, false) and v_key then
    begin
      perform queue_dashboard_narrative(p_studio_id, 'growth', null, p_week);
      v_queued := true;
    exception when others then
      -- A narrative failure never breaks the week's numbers.
      v_queued := false;
    end;
  end if;

  return jsonb_build_object('ok', true, 'week', p_week, 'summary_queued', v_queued);
end $function$;

CREATE OR REPLACE FUNCTION public.ai_draft_gate(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_enabled boolean; v_voice text; v_model text; v_cap int; v_used int;
begin
  if not retention_can_act(p_studio_id) then
    raise exception 'that is not your studio' using errcode = 'PT403';
  end if;
  select ai_drafts_enabled, studio_voice into v_enabled, v_voice
    from studio_settings where studio_id = p_studio_id;
  v_model := (select f.model from ai_features f where f.feature = 'retention_draft');
  v_cap   := coalesce(nullif(notification_setting('ai_drafts_monthly_cap'), '')::int, 200);
  v_used  := ai_draft_count(p_studio_id);
  return jsonb_build_object('enabled', coalesce(v_enabled, false), 'voice', v_voice,
                            'model', v_model, 'cap', v_cap, 'used', v_used);
end $function$;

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
    -- 16. Decision 141 (6): a class that ran with nobody checked in.
    select 'Check this class: ' || coalesce(cname(ipr.occurrence_id), 'a class') || ' with '
           || coalesce((select display_name from instructors where id = ipr.instructor_id), 'a coach')
           || ' had nobody checked in. Settle it on the Pay page'
      from instructor_pay_records ipr
      join pay_periods pp on pp.id = ipr.period_id and pp.status = 'open'
     where ipr.studio_id = p_studio_id and ipr.type = 'class' and ipr.confirmed_at is null
       and pay_line_state_run(ipr.id) = 'check'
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
    union all
    -- 23. Decision 134 (p) part 9: a creator read that did not work or did not run.
    select z.x from (select creator_read_alert_run(p_studio_id, now()) as x) z where z.x is not null
    union all
    -- 24. Decision 150 (3): the AI cap was reached since yesterday's 7:00. Said once.
    select 'AI reached its $' || to_char(c.cap_cents / 100.0, 'FM990.00') || ' for the month, so the app shows its own wording. You can change the cap in Settings, Communications.'
      from ai_caps c join studios st on st.id = c.studio_id
     where c.studio_id = p_studio_id and c.cap_cents > 0
       and c.capped_at <= (studio_today(p_studio_id) + time '07:00') at time zone st.timezone
       and c.capped_at >  (studio_today(p_studio_id) - 1 + time '07:00') at time zone st.timezone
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

-- -----------------------------------------------------------------------------
-- Nothing in the database can read the AI key or call the AI any more.
-- -----------------------------------------------------------------------------
drop function anthropic_api_key();
delete from dashboard_ai_config where key in ('model', 'max_tokens', 'timeout_ms', 'api_url', 'api_version');

do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('ai_cost_micros_run', 'ai_month_run', 'ai_call_begin_run', 'ai_call_finish_run', 'ai_may_call_run',
                                'ai_call_begin', 'ai_call_finish', 'ai_usage', 'ai_cap_set', 'ai_post_run', 'ai_usage_collect_run', 'ai_check_run')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('ai_call_begin', 'ai_call_finish', 'ai_usage', 'ai_cap_set') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 12 then raise exception 'expected 12 functions, found %', n; end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and (p.prosrc ilike '%anthropic%' or p.prosrc ilike '%x-api-key%')) then
    raise exception 'a database function still mentions the AI provider or its key';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
