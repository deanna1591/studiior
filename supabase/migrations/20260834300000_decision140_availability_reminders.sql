-- creates: queue_availability_reminder_run(uuid, uuid, date, date, timestamptz), availability_month_open_run(uuid, date), availability_reminder_board(uuid, date), send_availability_reminders(uuid, date), queue_availability_reminders_at(uuid, timestamptz)
-- re-issues: queue_availability_reminders(uuid), submit_availability(uuid, date, jsonb, boolean), push_templates(), template_sample_context(uuid, text, text)
--
-- Decision 140: reminding coaches to send their availability (Step 66).
--
-- Bases, each the newest definition:
--   queue_availability_reminders  20260832300000_availability_on_file
--   submit_availability           20260834290000_decision139b_coach_month_closed (Step 65)
--   push_templates                20260834150000_decision42c_class_type_change
--   template_sample_context       20260834170000_step53_audit_p2_bundle
--
-- This migration queues and sends nothing. The automatic job only acts on its
-- cadence days from 09:30 studio time (to send at 10:00); the manual button is
-- the studio's.

-- =============================================================================
-- 1. The one queueing step, shared by the automatic job and the manual button.
--    Internal: no client role may execute it.
-- =============================================================================
create or replace function queue_availability_reminder_run(
  p_studio_id uuid, p_instructor_id uuid, p_period date, p_today date,
  p_send_at timestamptz default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_due date; v_name text; v_studio_name text; v_url text; v_id uuid;
begin
  select s.name into v_studio_name from studios s where s.id = p_studio_id;
  select i.display_name into v_name from instructors i
   where i.id = p_instructor_id and i.studio_id = p_studio_id;
  if v_name is null then return null; end if;
  -- The due day for THIS month, from the one source (availability_cycle's rule).
  v_due := (date_trunc('month', p_period) - interval '1 month')::date
           + (coalesce((select availability_due_day from studio_settings
                         where studio_id = p_studio_id), 20) - 1);
  -- Part 10: the link carries the month.
  v_url := instructor_portal_url(p_studio_id, '/instructor/availability?p=' || p_period::text);
  v_id := queue_shift_notice(p_studio_id, instructor_user_id(p_instructor_id), 'availability_due',
    jsonb_build_object(
      'instructor_name', v_name,
      'first_name', split_part(btrim(v_name), ' ', 1),
      'studio_name', v_studio_name,
      'period', to_char(p_period, 'FMMonth YYYY'),
      'period_start', p_period::text,
      'month', to_char(p_period, 'FMMonth'),
      'due_on', to_char(v_due, 'FMDD FMMonth'),
      'due_date', to_char(v_due, 'FMDD FMMonth'),
      'due_wording', case when p_today = v_due then 'today' else 'on ' || to_char(v_due, 'FMDD FMMonth') end,
      'href', v_url,
      'availability_url', v_url,
      'url', v_url,
      'push_body', 'Please send your ' || to_char(p_period, 'FMMonth')
                   || ' availability by ' || to_char(v_due, 'FMDD FMMonth') || '.'),
    -- Part 7: per coach, per DAY, manual and automatic alike. One key for both
    -- paths, so a second reminder on the same day is never written.
    'avail_due:' || p_instructor_id || ':' || p_today);
  -- Part 7: the automatic reminder leaves at 10:00 studio time. The job hands
  -- the moment; the button hands none and its reminder leaves at once.
  if v_id is not null and p_send_at is not null then
    update notifications set scheduled_for = p_send_at where id = v_id;
    update push_outbox set scheduled_for = p_send_at where notification_id = v_id;
  end if;
  return v_id;
end $$;

-- =============================================================================
-- 2. Is the month open to the coach? Unpublished, or opened early with coaches
--    not yet told (Decision 139 (b) part 10). "Published" is an actual
--    schedule_publications row, as the reminder job has always read it.
-- =============================================================================
create or replace function availability_month_open_run(p_studio_id uuid, p_period date)
returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from schedule_publications sp
                      where sp.studio_id = p_studio_id and sp.month = p_period)
      or coalesce(month_coaches_pending(p_studio_id,
           (p_period + 15)::timestamp at time zone (select timezone from studios where id = p_studio_id)), false)
$$;

-- =============================================================================
-- 3. The staff reader: every active coach for the month, with the status the
--    page shows, the date of that status, when they were last reminded and
--    whether the button would reach them now. Owner or manager.
-- =============================================================================
create or replace function availability_reminder_board(
  p_studio_id uuid, p_period_start date default null
) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_tz text; v_today date; v_period date; v_due date; v_open boolean;
  v_on boolean; v_tpl boolean; v_coaches jsonb; v_n int;
begin
  if not coalesce(is_manager_up(p_studio_id), false) and not is_service_context() then
    raise exception 'only owners and managers see who has been reminded' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  if v_tz is null then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;
  v_today  := (now() at time zone v_tz)::date;
  v_period := coalesce(p_period_start, (date_trunc('month', v_today) + interval '1 month')::date);
  if v_period <> date_trunc('month', v_period)::date then
    raise exception 'a month starts on the 1st' using errcode = 'PT422';
  end if;
  v_due := (date_trunc('month', v_period) - interval '1 month')::date
           + (coalesce((select availability_due_day from studio_settings
                         where studio_id = p_studio_id), 20) - 1);
  v_open := coalesce(availability_month_open_run(p_studio_id, v_period), false)
            and v_period >= date_trunc('month', v_today)::date;
  v_on  := coalesce((select availability_reminders_enabled from studio_settings
                      where studio_id = p_studio_id), false);
  v_tpl := coalesce(studio_template_enabled(p_studio_id, 'availability_due'), true);

  select coalesce(jsonb_agg(jsonb_build_object(
           'instructor_id', c.id,
           'name', c.display_name,
           'has_login', c.uid is not null,
           'state', c.state,
           'state_at', c.state_at,
           'last_reminded_at', c.last_at,
           'will_receive', v_open and v_tpl and c.uid is not null
                           and c.state in ('none', 'draft', 'changes_requested')
                           and not c.today)
           order by c.display_name), '[]'::jsonb),
         count(*) filter (where v_open and v_tpl and c.uid is not null
                            and c.state in ('none', 'draft', 'changes_requested')
                            and not c.today)
    into v_coaches, v_n
    from (
      select i.id, i.display_name, instructor_user_id(i.id) as uid,
             -- Part 8: a covering weekly pattern is on file; a draft with no
             -- pattern is a draft; otherwise the submission's own status.
             case when cov.c = 'none' and s.status = 'draft' then 'draft' else cov.c end as state,
             case when cov.c = 'none' and s.status = 'draft' then s.updated_at
                  when cov.c = 'submitted' then s.submitted_at
                  when cov.c in ('approved', 'changes_requested') then coalesce(s.reviewed_at, s.updated_at)
             end as state_at,
             (select max(n.created_at) from notifications n
               where n.studio_id = p_studio_id and n.template_key = 'availability_due'
                 and n.user_id = instructor_user_id(i.id)
                 and (n.payload ->> 'period_start' = v_period::text
                      or n.payload ->> 'period' = to_char(v_period, 'FMMonth YYYY'))) as last_at,
             exists (select 1 from notifications n
                      where n.dedupe_key = 'avail_due:' || i.id || ':' || v_today) as today
        from instructors i
        cross join lateral (select instructor_month_covered(i.id, v_period) as c) cov
        left join availability_submissions s
               on s.instructor_id = i.id and s.period_start = v_period
       where i.studio_id = p_studio_id and i.status = 'active') c;

  return jsonb_build_object(
    'period_start', v_period,
    'month', to_char(v_period, 'FMMonth'),
    'due_on', v_due,
    'link', instructor_portal_url(p_studio_id, '/instructor/availability?p=' || v_period::text),
    'month_open', v_open,
    'template_on', v_tpl,
    -- Part 12: the page says reminders are running only while they are.
    'reminders_running', v_on and v_open and v_tpl and v_today <= v_due + 5,
    'will_receive', v_n,
    'coaches', v_coaches);
end $$;

-- =============================================================================
-- 4. The manual button. Owner or manager. One reminder to every active coach
--    who has not sent the month (none, draft or changes requested), never a
--    second one on the same day, and one audit row.
-- =============================================================================
create or replace function send_availability_reminders(
  p_studio_id uuid, p_period_start date default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_tz text; v_today date; v_period date; r record; n int := 0; v_ids uuid[] := '{}';
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'only owners and managers remind coaches' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  if v_tz is null then
    raise exception 'no such studio' using errcode = 'PT404';
  end if;
  v_today  := (now() at time zone v_tz)::date;
  v_period := coalesce(p_period_start, (date_trunc('month', v_today) + interval '1 month')::date);
  if v_period <> date_trunc('month', v_period)::date then
    raise exception 'a month starts on the 1st' using errcode = 'PT422';
  end if;
  if v_period < date_trunc('month', v_today)::date then
    raise exception 'that month has already been and gone' using errcode = 'PT422';
  end if;
  if not coalesce(availability_month_open_run(p_studio_id, v_period), false) then
    raise exception '%''s schedule is published, so its availability is closed.',
      to_char(v_period, 'FMMonth') using errcode = 'PT409';
  end if;
  if not coalesce(studio_template_enabled(p_studio_id, 'availability_due'), true) then
    raise exception 'The availability reminder email is switched off in Settings.'
      using errcode = 'PT409';
  end if;

  for r in
    select i.id
      from instructors i
      cross join lateral (select instructor_month_covered(i.id, v_period) as c) cov
     where i.studio_id = p_studio_id and i.status = 'active'
       and instructor_user_id(i.id) is not null
       -- 'none' covers no submission and a draft (a draft with no pattern);
       -- part 11 adds changes requested. A pattern, a sent or an approved
       -- month is on file and is not reminded (part 8).
       and cov.c in ('none', 'changes_requested')
     order by i.display_name
  loop
    if queue_availability_reminder_run(p_studio_id, r.id, v_period, v_today) is not null then
      n := n + 1; v_ids := v_ids || r.id;
    end if;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'availability.reminder_sent', 'studios', p_studio_id,
          jsonb_build_object('period', v_period, 'sent', n, 'instructor_ids', to_jsonb(v_ids)));

  return jsonb_build_object('sent', n, 'period_start', v_period,
                            'month', to_char(v_period, 'FMMonth'));
end $$;

-- =============================================================================
-- 5. The automatic job, with the part 7 cadence. The body is the 066/046 job
--    re-issued with a clock it is handed, so the cadence can be tested on any
--    day; queue_availability_reminders(uuid) keeps its name, signature and
--    grants and hands it now().
--
--    Cadence: 3 days before the due date, on the due date, then once a day for
--    up to 5 days after it, at 10:00 studio time. It runs for a month
--    that is unpublished, or opened early with coaches not yet told, and stops
--    when the coach sends, the month is published normally or coaches are told.
-- =============================================================================
create or replace function queue_availability_reminders_at(p_studio_id uuid, p_now timestamptz)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_tz text; v_today date; v_due date; v_period date;
  r record; n int := 0; v_ahead int; v_off int; v_send timestamptz;
begin
  select s.timezone into v_tz from studios s where s.id = p_studio_id;
  if v_tz is null then return 0; end if;
  v_today := (p_now at time zone v_tz)::date;

  -- Part 7: at 10:00 studio time. The sweep runs hourly at half past, so its
  -- 09:30 run queues the day's reminders to leave at 10:00; a later run (a
  -- coach added during the day, say) sends at once. Before 09:30 it does
  -- nothing, and after the first run the per-day key holds the rest.
  if (p_now at time zone v_tz)::time < time '09:30' then
    return 0;
  end if;
  v_send := greatest(p_now, (v_today + time '10:00') at time zone v_tz);

  -- The month being collected is next month. This month is looked at too, for
  -- the days after a due day that fall across the month end.
  for v_ahead in reverse 1..0 loop
    v_period := (date_trunc('month', v_today) + make_interval(months => v_ahead))::date;
    -- Due on the configured day of the month BEFORE the one being collected
    -- (availability_cycle's rule).
    v_due := (date_trunc('month', v_period) - interval '1 month')::date
             + (coalesce((select availability_due_day from studio_settings
                           where studio_id = p_studio_id), 20) - 1);
    v_off := v_today - v_due;
    -- 3 days before, the due day, and 5 days after. Nothing else.
    if not (v_off = -3 or v_off between 0 and 5) then
      continue;
    end if;

    -- Decision 46 amendment: a published month is never asked for. Decision
    -- 139 (b) part 10 and Decision 140 part 3: a month opened early whose
    -- coaches are not yet told is still open to the coach, so it IS asked for.
    if not coalesce(availability_month_open_run(p_studio_id, v_period), false) then
      continue;
    end if;

    for r in
      select i.id
        from instructors i
       where i.studio_id = p_studio_id and i.status = 'active'
         -- An instructor with no login has no address anywhere in the schema, so
         -- there is nobody to remind. They show on the staff list instead.
         and instructor_user_id(i.id) is not null
         -- Decision 46 amendment: skip a month already on file, a submitted or
         -- approved submission OR a covering standing pattern (part 8).
         -- instructor_month_covered is the one definition; 'none' means ask.
         -- Part 11: a coach asked for changes is reminded too.
         and instructor_month_covered(i.id, v_period) in ('none', 'changes_requested')
    loop
      if queue_availability_reminder_run(p_studio_id, r.id, v_period, v_today, v_send) is not null
      then n := n + 1; end if;
    end loop;
  end loop;
  return n;
end $$;

create or replace function queue_availability_reminders(p_studio_id uuid)
returns integer language plpgsql security definer set search_path = public as $$
begin
  return queue_availability_reminders_at(p_studio_id, now());
end $$;

-- =============================================================================
-- 6. submit_availability: the approved month is refused before the save.
-- =============================================================================
CREATE OR REPLACE FUNCTION public.submit_availability(p_instructor_id uuid, p_period_start date, p_days jsonb, p_submit boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_studio uuid;
  v_tz     text;
  v_today  date;
  v_end    date;
  v_status text;
  v_sub    availability_submissions%rowtype;
  v_is_mgr boolean;
  d jsonb; r jsonb; v_day int; n int := 0; v_date date;
begin
  select i.studio_id, s.timezone into v_studio, v_tz
    from instructors i join studios s on s.id = i.studio_id
   where i.id = p_instructor_id;
  if v_studio is null then
    raise exception 'no such instructor' using errcode = 'PT404';
  end if;

  v_is_mgr := coalesce(is_manager_up(v_studio), false);
  if not v_is_mgr and p_instructor_id is distinct from auth_instructor_id(v_studio) then
    raise exception 'only the studio or the instructor may submit their availability'
      using errcode = 'PT403';
  end if;

  if p_period_start <> date_trunc('month', p_period_start)::date then
    raise exception 'a submission covers a whole month, so it starts on the 1st'
      using errcode = 'PT422';
  end if;
  v_today := (now() at time zone v_tz)::date;
  if p_period_start < date_trunc('month', v_today)::date then
    raise exception 'that month has already been and gone' using errcode = 'PT422';
  end if;

  -- Decision 46: once this month's schedule is published the studio is
  -- scheduling around what was submitted, so the instructor cannot change it;
  -- staff still can (the manager path). Gated on publication_enabled because
  -- month_published() answers true for every month when publication is off.
  if not v_is_mgr and publication_enabled(v_studio)
     and month_published(v_studio, (p_period_start + 15)::timestamp at time zone v_tz)
     -- Decision 139 (b) part 10: for availability only, a month opened early
     -- whose coaches are not yet told is treated as not published. The lock is
     -- back from "Send this month's schedule to instructors".
     and not coalesce(month_coaches_pending(v_studio, (p_period_start + 15)::timestamp at time zone v_tz), false) then
    raise exception 'This month''s schedule is already published — ask the studio if something has changed.'
      using errcode = 'PT409';
  end if;

  -- Decision 140 part 5: an approved month is locked to the coach in the
  -- database, tested BEFORE the row is saved. (The older test after the upsert
  -- below reads the row it has just changed, so it never fires; it is kept
  -- as it was.) Managers are unchanged, and a reopened month is
  -- changes_requested, so the reopen action is unchanged too.
  if not v_is_mgr and exists (
       select 1 from availability_submissions s
        where s.instructor_id = p_instructor_id and s.period_start = p_period_start
          and s.status = 'approved') then
    raise exception 'Your % availability is approved. Ask the studio to reopen it if something has changed.',
      to_char(p_period_start, 'FMMonth') using errcode = 'PT409';
  end if;

  v_end := (p_period_start + interval '1 month' - interval '1 day')::date;

  v_status := case
    when v_is_mgr then 'approved'
    when p_submit then 'submitted'
    else 'draft' end;

  insert into availability_submissions
    (studio_id, instructor_id, period_start, status, submitted_at,
     reviewed_by, reviewed_at, created_by, note)
  values (v_studio, p_instructor_id, p_period_start, v_status,
          case when v_status in ('submitted','approved') then now() end,
          case when v_status = 'approved' then auth.uid() end,
          case when v_status = 'approved' then now() end,
          auth.uid(), null)
  on conflict (instructor_id, period_start) do update
    set status = excluded.status,
        submitted_at = excluded.submitted_at,
        reviewed_by = excluded.reviewed_by,
        reviewed_at = excluded.reviewed_at,
        note = null,
        updated_at = now()
  returning * into v_sub;

  if v_sub.id is null then
    raise exception 'that submission is not yours' using errcode = 'PT403';
  end if;
  if v_sub.status = 'approved' and not v_is_mgr then
    raise exception 'that month is already approved — ask the studio to reopen it'
      using errcode = 'PT409';
  end if;

  delete from instructor_availability where submission_id = v_sub.id;

  for d in select * from jsonb_array_elements(p_days) loop
    -- Decision 18(d): a specific date carries its own hours, or is marked off.
    if d ? 'date' then
      v_date := (d ->> 'date')::date;
      if v_date < p_period_start or v_date > v_end then
        raise exception 'a date must fall inside the month, got %', v_date using errcode = 'PT422';
      end if;
      if coalesce((d ->> 'unavailable')::boolean, false) then
        insert into instructor_availability
          (studio_id, instructor_id, exception_date, is_available, created_by,
           submission_id, approval_status)
        values (v_studio, p_instructor_id, v_date, false, auth.uid(), v_sub.id, v_sub.status);
        n := n + 1;
      else
        for r in select * from jsonb_array_elements(coalesce(d -> 'ranges', '[]'::jsonb)) loop
          if (r ->> 'to')::time <= (r ->> 'from')::time then
            raise exception 'a range must end after it starts (%, % to %)',
              v_date, r ->> 'from', r ->> 'to' using errcode = 'PT422';
          end if;
          insert into instructor_availability
            (studio_id, instructor_id, exception_date, starts_at_time, ends_at_time,
             is_available, created_by, submission_id, approval_status)
          values (v_studio, p_instructor_id, v_date, (r ->> 'from')::time, (r ->> 'to')::time,
                  true, auth.uid(), v_sub.id, v_sub.status);
          n := n + 1;
        end loop;
      end if;
      continue;
    end if;
    v_day := (d ->> 'day')::int;
    if v_day is null or v_day < 0 or v_day > 6 then
      raise exception 'day_of_week must be 0-6, got %', d ->> 'day' using errcode = 'PT422';
    end if;
    for r in select * from jsonb_array_elements(coalesce(d -> 'ranges', '[]'::jsonb)) loop
      if (r ->> 'to')::time <= (r ->> 'from')::time then
        raise exception 'a range must end after it starts (day %, % to %)',
          v_day, r ->> 'from', r ->> 'to' using errcode = 'PT422';
      end if;
      insert into instructor_availability
        (studio_id, instructor_id, day_of_week, starts_at_time, ends_at_time,
         effective_from, effective_to, is_available, created_by,
         submission_id, approval_status)
      values (v_studio, p_instructor_id, v_day,
              (r ->> 'from')::time, (r ->> 'to')::time,
              p_period_start, v_end, true, auth.uid(),
              v_sub.id, v_sub.status);
      n := n + 1;
    end loop;
  end loop;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (v_studio, auth.uid(), 'availability.submitted', 'instructors', p_instructor_id,
          jsonb_build_object('period', p_period_start, 'status', v_sub.status,
                             'ranges', n));

  -- Decision 43: only let the engine fill when the studio's switch is on.
  if v_sub.status = 'approved' and auto_assign_enabled(v_studio) then
    perform assign_instructors_run(v_studio);
  end if;

  return jsonb_build_object(
    'submission_id', v_sub.id, 'status', v_sub.status,
    'period_start', p_period_start, 'period_end', v_end,
    'ranges', n,
    'auto_approved', v_is_mgr);
end $function$;

-- =============================================================================
-- 7. The push list and the sample context.
-- =============================================================================
CREATE OR REPLACE FUNCTION public.push_templates()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select array[
    'booking_confirmed', 'flex_booking_pending',
    'flex_booking_confirmed', 'free_booking_confirmed',
    'class_cancelled', 'flex_booking_not_confirmed',
    'waitlist_offer', 'class_reminder',
    'credit_expiry', 'membership_expiring',
    'plan_purchased', 'product_order_paid',
    'message_to_studio', 'website_message_to_studio',
    'instructor_late_flex_on', 'instructor_late_flex_off',
    'instructor_late_flex_back_on', 'join_released',
    'auto_renew_reminder', 'auto_renew_failed', 'auto_renew_ended', 'auto_renew_invite',
    'creator_session_pending', 'creator_session_not_running',
    'creator_post_reminder', 'creator_insights_reminder', 'creator_post_received',
    'creator_insights_received', 'creator_fix_requested',
    'creator_winner', 'creator_not_selected', 'creator_prize_withdrawn',
    'creator_session_reminder', 'creator_session_confirmed',
    'class_type_changed',
    -- Decision 140 part 9: the availability reminder pushes too.
    'availability_due']
$function$;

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
  -- Decision 80 (g): the creator emails' sample values.
  cc creator_campaigns%rowtype; v_cthis date; v_cnext date; v_csel date; v_cday date;
  v_csess timestamptz; v_cline text; v_cnote text; v_creator jsonb;
  -- Decision 138 (j): the morning summary's sample schedule, HTML part.
  v_sample_html text;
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

  -- Decision 80 (g): every token the eleven creator emails use, from the
  -- studio's open campaign when there is one (worked out the way creator_invite
  -- and creator_confirm_winners do), plain placeholders otherwise. Merged FIRST,
  -- so a key the other templates already fill (month, time, book_url) keeps
  -- its existing value.
  select * into cc from creator_campaigns
   where studio_id = p_studio_id and status = 'open' order by created_at desc limit 1;
  v_cday  := studio_today(p_studio_id);
  v_cthis := date_trunc('month', v_cday::timestamp)::date;
  v_cnext := (v_cthis + interval '1 month')::date;
  v_csel  := v_cnext + (coalesce(cc.selection_day, 5) - 1);
  v_csess := ((v_cday + 3) + time '10:00') at time zone v_tz;
  v_cline := case when cc.id is not null then creator_not_selected_line_run(cc.id) end;
  v_cnote := E'Could you add the feed post link too? The Reel link is in already.\n\nThank you!';
  v_creator := jsonb_build_object(
    'campaign_name', coalesce(cc.name, 'Creator Collab'),
    'cap', coalesce(cc.monthly_cap, 24)::text,
    'winners', coalesce(cc.winners_per_round, 3)::text,
    -- Audit wording fixes, 7 Dec (2) and (4): the new creator tokens for a test send.
    'winners_words', creator_winners_words(cc.winners_per_round),
    'deliverables_words', creator_deliverables_words(cc.deliverables),
    'waiting_line', 'We''re waiting for a few more creators to join and will confirm by '
                    || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                    || '. If it does not fill in time, your free class stays yours and you can pick another session straight away.',
    'posting_days', coalesce(cc.posting_days, 7)::text,
    'prize_classes', coalesce(cc.prize_classes, 10)::text,
    'prize_validity_days', coalesce(cc.prize_validity_days, 30)::text,
    'rights', coalesce(nullif(cc.rights_text, ''),
      'Your posts carry Instagram''s paid partnership or collab label. ' || s.name
      || ' may reshare them with credit to you. Your insights are used only to score your entry and are never published.'),
    'invite_url', member_portal_url(p_studio_id, '/creator/sample'),
    -- Decision 134 (g): the new-person line (the sign-in paragraph) as the sample.
    'account_line', 'Open your creator page to choose your session. Tap "Send my sign-in link" and we will email you a link that signs you in, no password needed. You can set a password afterwards so you never need the link again.',
    'creator_url', member_portal_url(p_studio_id, '/creator'),
    'book_url', member_portal_url(p_studio_id, '/book'),
    'month', to_char(v_cthis, 'FMMonth'),
    'next_month', to_char(v_cnext, 'FMMonth'),
    'round_month', to_char(v_cthis, 'FMMonth'),
    'selection_date', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'selection_day', to_char(make_date(2000, 1, coalesce(cc.selection_day, 5)), 'FMDDth'),
    'next_selection', to_char(v_csel, 'FMDay FMDD FMMonth'),
    'date', to_char(v_csess at time zone v_tz, 'FMDay FMDD FMMonth'),
    'cutoff', fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
              || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth'),
    'due_when', 'on ' || to_char(v_cday + 2, 'FMDay FMDD FMMonth'),
    'insights_due', to_char(v_cday + 7, 'FMDay FMDD FMMonth'),
    'deliverables_line', creator_deliverables_line(coalesce(cc.deliverables, array['reel', 'feed_post'])),
    'step_name', 'post',
    'fix_note_text', v_cnote,
    'fix_note_html', message_paragraphs_html(v_cnote),
    'not_selected_line', case when v_cline is null then '' else v_cline || E'\n\n' end,
    'not_selected_html', case when v_cline is null then '' else '<p>' || v_cline || '</p>' end,
    -- Step 53 (134 (c) note): the Intro Offer line and button, from the plan.
    'intro_offer_line', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_line',
    'intro_offer_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_html',
    'intro_offer_button', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button',
    'intro_offer_button_html', creator_intro_offer_run(p_studio_id) ->> 'intro_offer_button_html',
    'valid_until', to_char(v_cday + coalesce(cc.prize_validity_days, 30), 'FMDay FMDD FMMonth'),
    'note_text', 'The Reels for your last two visits did not come in, so we have ended the prize early.',
    -- Decision 134 (j): the creator reminder and confirmation sample tokens.
    'when_word', 'tomorrow',
    'with_coach', coalesce(' with ' || (select nullif(split_part(btrim(i.display_name), ' ', 1), '')
                                          from instructors i where i.studio_id = p_studio_id and i.status = 'active'
                                         order by i.display_name limit 1), ''),
    -- Decision 136: the studio's own address, as the creator reminder prints it.
    'address_line', coalesce(' The studio is at ' || (select location_address_line(l.id) from locations l
                                                      where l.studio_id = p_studio_id and l.status = 'active'
                                                      order by l.is_primary desc, l.created_at limit 1) || '.', ''),
    'confirm_line', ' We''ll confirm by ' || fmt_clock(v_csess - interval '16 hours', v_tz, v_fmt) || ' on '
                    || to_char((v_csess - interval '16 hours') at time zone v_tz, 'FMDay FMDD FMMonth') || '.',
    'cancel_line', 'Cancel by ' || fmt_clock(v_csess - interval '12 hours', v_tz, v_fmt) || ' on '
                   || to_char((v_csess - interval '12 hours') at time zone v_tz, 'FMDay FMDD FMMonth')
                   || ' on your creator page if you cannot make it. After that, or if you do not come, '
                   || 'your free creator class is used and cannot be rebooked.');

  -- Decision 138 (j): the sample schedule's HTML part, built once.
  v_sample_html := '<p>' || fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked<br>'
                || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || '<br>'
                || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session</p>';

  return v_creator || jsonb_build_object(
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
    -- Decision 140 part 2: the reworded availability reminder's tokens.
    'due_date', to_char((now() + interval '3 days') at time zone v_tz, 'FMDD FMMonth'),
    'availability_url', instructor_portal_url(p_studio_id, '/instructor/availability'),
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
    'problem', 'it took 3.1 seconds to load', 'since', '9:30 AM')
  -- Decision 138 (j): the morning summary's sample, with a flex class still
  -- short of its minimum and a creator session.
  || jsonb_build_object(
    'n_classes', 3, 'n_booked', 7, 'day_counts', '3 classes, 7 booked',
    'schedule_text', fmt_clock(timestamptz '2026-12-07 08:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ana · 4/6 booked' || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 12:00+00', 'UTC', v_fmt) || ' Reformer Power · Ana · 1/6 booked · needs 1 more by '
                  || fmt_clock(timestamptz '2026-12-07 11:00+00', 'UTC', v_fmt) || E'\n'
                  || fmt_clock(timestamptz '2026-12-07 16:00+00', 'UTC', v_fmt) || ' Reformer Sculpt · Ben · 2/6 booked · creator session',
    'schedule_html', v_sample_html, 'schedule_table_html', v_sample_html,
    'attention_text', 'Mari Santos: has an active plan but is still marked lead',
    'attention_html', '<p>Mari Santos: has an active plan but is still marked lead</p>',
    'dashboard_url', coalesce(nullif(notification_setting('staff_app_origin'), ''), 'https://app.studiior.com') || '/')
  -- Decision 138 (l): two classes deciding tonight at 8:00 PM (or 20:00).
  || jsonb_build_object(
    'deciding_text', 'Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more' || E'\n'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || ' Reformer Flow · Ben · 0/6 booked · needs 2 more',
    'deciding_html', '<p>Deciding tonight at ' || fmt_clock(timestamptz '2026-12-07 20:00+00', 'UTC', v_fmt) || E'</p>\n<p>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 07:00+00', 'UTC', v_fmt) || ' Reformer Burn · Ana · 1/6 booked · needs 1 more<br>'
                  || 'Thu ' || fmt_clock(timestamptz '2026-12-07 09:00+00', 'UTC', v_fmt) || E' Reformer Flow · Ben · 0/6 booked · needs 2 more</p>\n');
end $function$;

-- =============================================================================
-- 8. The wording (parts 2 and 9). One template for manual and automatic.
--    Anchored: each update names the text it replaces and the migration stops
--    if the platform default is not the text it expects.
-- =============================================================================
do $$ declare n int; v_reform uuid; begin
  update notification_templates set
    subject   = '{first_name}, please send your {month} availability',
    text_body = E'Hi {first_name},\n\nPlease send your {month} availability by {due_date}. It takes about two minutes.\n\n[Send my availability]({availability_url}){button}\n\nThank you!\n\n{studio_name}',
    html_body = '<p>Hi {first_name},</p>
<p>Please send your {month} availability by {due_date}. It takes about two minutes.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{availability_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Send my availability</a></td></tr></table>
<p>Thank you!</p>
<p>{studio_name}</p>'
   where key = 'availability_due'
     and subject = 'Your {period} availability is due {due_wording}'
     and text_body = E'Hi {instructor_name},\n\n{studio_name} needs your availability for {period} by {due_on}.\n\nOpen your instructor app and fill in the month: {href}\n\nThank you,\n{studio_name}';
  get diagnostics n = row_count;
  if n <> 1 then
    raise exception 'availability_due platform default is not the expected text (% rows)', n;
  end if;

  -- The Reform override, by slug, anchored on its opening and its old button
  -- line. Absent on a database with no such studio (every local one).
  select id into v_reform from studios where slug = 'reformcollective';
  if v_reform is not null and exists (select 1 from notification_templates_overrides
                                       where studio_id = v_reform and key = 'availability_due') then
    update notification_templates_overrides set
      subject   = '{first_name}, please send your {month} availability',
      body      = E'Hi Coach {first_name},\n\nPlease send your {month} availability by {due_date}. It takes about two minutes.\n\n[Send my availability]({availability_url}){button}\n\nThank you!\n\nRPC Studio',
      body_text = E'Hi Coach {first_name},\n\nPlease send your {month} availability by {due_date}. It takes about two minutes.\n\nSend my availability: {availability_url}\n\nThank you!\n\nRPC Studio',
      body_html = '<p>Hi Coach {first_name},</p>
<p>Please send your {month} availability by {due_date}. It takes about two minutes.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{availability_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Send my availability</a></td></tr></table>
<p>Thank you!</p>
<p>RPC Studio</p>',
      updated_at = now()
     where studio_id = v_reform and key = 'availability_due'
       and body like 'Hi Coach {instructor_name},%[Fill in my availability]({href}){button}%';
    get diagnostics n = row_count;
    if n <> 1 then
      raise exception 'the Reform availability_due override is not the expected text (% rows)', n;
    end if;
  end if;
end $$;

-- =============================================================================
-- 9. The sweep's own schedule is unchanged (hourly at :30, the one minute with
--    room under the three-jobs-a-minute rule). Its 09:30 run queues the day's
--    reminders to send at 10:00 studio time.
-- =============================================================================

-- =============================================================================
-- 10. Grants, by name, and the checks.
-- =============================================================================
revoke execute on function queue_availability_reminder_run(uuid, uuid, date, date, timestamptz) from public, anon, authenticated;
revoke execute on function availability_month_open_run(uuid, date) from public, anon, authenticated;
revoke execute on function queue_availability_reminders_at(uuid, timestamptz) from public, anon, authenticated;
revoke execute on function queue_availability_reminders(uuid) from public, anon, authenticated;
revoke execute on function availability_reminder_board(uuid, date) from public, anon;
grant  execute on function availability_reminder_board(uuid, date) to authenticated, service_role;
revoke execute on function send_availability_reminders(uuid, date) from public, anon;
grant  execute on function send_availability_reminders(uuid, date) to authenticated, service_role;
revoke execute on function submit_availability(uuid, date, jsonb, boolean) from public, anon;
grant  execute on function submit_availability(uuid, date, jsonb, boolean) to authenticated, service_role;
revoke execute on function template_sample_context(uuid, text, text) from public, anon, authenticated;
grant  execute on function template_sample_context(uuid, text, text) to service_role;

do $$ declare n int; f text; begin
  -- Internal: no client role.
  foreach f in array array[
    'queue_availability_reminder_run(uuid,uuid,date,date,timestamptz)',
    'availability_month_open_run(uuid,date)',
    'queue_availability_reminders_at(uuid,timestamptz)',
    'queue_availability_reminders(uuid)',
    'template_sample_context(uuid,text,text)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then
      raise exception '% is reachable by a client role', f;
    end if;
  end loop;
  -- Staff: authenticated, never anon.
  foreach f in array array[
    'availability_reminder_board(uuid,date)',
    'send_availability_reminders(uuid,date)',
    'submit_availability(uuid,date,jsonb,boolean)'] loop
    if has_function_privilege('anon', f, 'execute') then
      raise exception '% is anon-callable', f;
    end if;
    if not has_function_privilege('authenticated', f, 'execute') then
      raise exception '% lost its authenticated grant', f;
    end if;
  end loop;
  if not ('availability_due' = any (push_templates())) then
    raise exception 'availability_due is not in the push list';
  end if;
  -- The anon surface stays exactly sixteen.
  select count(*) into n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;
end $$;
