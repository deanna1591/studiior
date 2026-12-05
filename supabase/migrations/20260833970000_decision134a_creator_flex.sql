-- re-issues: set_creator_session(uuid, uuid), creator_session_state(uuid), creator_campaign_validate_run(uuid, jsonb), creator_campaign_save(uuid, uuid, jsonb), creator_home(uuid), set_occurrence_day_tier_run(uuid, text), set_occurrence_always_runs(uuid, boolean), set_occurrence_guaranteed(uuid), set_series_flex(uuid, boolean, integer), set_series_guarantee(uuid, guarantee_tier, integer, integer, date), apply_flex_minimum_to_future(uuid, integer), run_cancelled_class_anyway(uuid), queue_booking_notifications(uuid), queue_occurrence_cancelled(uuid, cancellation_cause), sweep_flex_rescue(timestamptz), push_templates(), push_enqueue_run(uuid, uuid, text, uuid, uuid, jsonb, text, timestamptz)
--
-- Step 28, Decision 134 (a): creator sessions run like flex.
--   * creator_campaigns.creator_min_bookings ("Creator session minimum", default 2).
--   * class_occurrences.creator_tier_saved: the class's own flex, minimum_bookings
--     and guarantee_tier, saved when it becomes a creator session and restored
--     when it stops being one.
--   * set_creator_session makes the class flex with the campaign minimum (and
--     refuses a studio without flex, a decided class, a class past its flex
--     cut-off); switching back restores the saved three.
--   * Per-class tier edits refuse a creator session; series and studio-wide
--     tier and minimum edits skip creator sessions; run-anyway keeps one hidden.
--   * Creator wording: creator_session_pending and creator_session_not_running
--     replace the flex pending and not-confirmed emails on a creator session,
--     with push twins whose body is the sentence (payload push_body); the
--     rescue emails skip creator sessions.
--   * creator_home: "Waiting for {n} more" and confirmed on the creator's booking.
--   * Hosted: every existing creator session is stamped and set to its
--     campaign's minimum.
-- Every function below is re-issued byte-faithfully from its newest definition
-- (pg_get_functiondef of the replayed schema) with asserted edits only.

-- =============================================================================
-- 1. Columns
-- =============================================================================
alter table creator_campaigns add column if not exists creator_min_bookings int not null default 2;
alter table creator_campaigns drop constraint if exists creator_campaigns_creator_min_bookings_check;
alter table creator_campaigns add constraint creator_campaigns_creator_min_bookings_check
  check (creator_min_bookings between 1 and 1000);
comment on column creator_campaigns.creator_min_bookings is
  'Decision 134 (a): a creator session runs when this many creators have booked by the flex cut-off. Default 2.';

alter table class_occurrences add column if not exists creator_tier_saved jsonb;
comment on column class_occurrences.creator_tier_saved is
  'Decision 134 (a): the class''s own flex, minimum_bookings and guarantee_tier before it became a creator session; restored when it stops being one.';

-- =============================================================================
-- 2. set_creator_session: flex with the campaign minimum, and back
-- =============================================================================
CREATE OR REPLACE FUNCTION public.set_creator_session(p_occurrence_id uuid, p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; c creator_campaigns%rowtype;
        st studio_settings%rowtype; v_cut timestamptz; v_min int;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'No such class.' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'Only owners and managers make a class a creator session.' using errcode = 'PT403';
  end if;
  if p_campaign_id is not null then
    select * into c from creator_campaigns where id = p_campaign_id and studio_id = o.studio_id;
    if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
    if c.status = 'closed' then raise exception 'That campaign is closed.' using errcode = 'PT409'; end if;
    if coalesce(o.is_private, false) then
      raise exception 'A private session cannot be a creator session.' using errcode = 'PT409';
    end if;
    if o.status <> 'scheduled' or o.starts_at <= now() then
      raise exception 'Only a class still to come can be a creator session.' using errcode = 'PT409';
    end if;
    if o.creator_campaign_id is distinct from p_campaign_id
       and exists (select 1 from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled') then
      raise exception 'This class has bookings. A creator session must start empty.' using errcode = 'PT409';
    end if;
    -- Decision 134 (a): a creator session runs as a flex class.
    if o.creator_campaign_id is null then
      select * into st from studio_settings where studio_id = o.studio_id;
      if not coalesce(st.flex_enabled, false) then
        raise exception 'Creator sessions run as flex classes. Turn on Flex classes in Settings first.' using errcode = 'PT409';
      end if;
      if o.committed_at is not null then
        raise exception 'This class is already decided at its cut-off.' using errcode = 'PT409';
      end if;
    end if;
    update class_occurrences set creator_campaign_id = p_campaign_id, hidden_from_members = true, updated_at = now()
     where id = o.id;
    if o.creator_campaign_id is distinct from p_campaign_id then
      v_min := coalesce(c.creator_min_bookings, 2);
      update class_occurrences
         set creator_tier_saved = coalesce(creator_tier_saved,
               jsonb_build_object('flex', flex, 'minimum_bookings', minimum_bookings,
                                  'guarantee_tier', guarantee_tier)),
             flex = true, guarantee_tier = 'flex'::guarantee_tier, minimum_bookings = v_min,
             flex_reached_minimum_at = null, core_reached_minimum_at = null
       where id = o.id;
      -- Decision 21 (e): latch again only if paid seats already meet the minimum.
      if coalesce(occurrence_paid_count_run(o.id), 0) >= v_min then
        update class_occurrences set flex_reached_minimum_at = now() where id = o.id;
      end if;
      if o.creator_campaign_id is null then
        select g.cutoff_at into v_cut from occurrence_guarantee_run(o.id) g;
        if v_cut is not null and v_cut <= now() then
          raise exception 'Too late for this one: its flex cut-off has passed.' using errcode = 'PT409';
        end if;
      end if;
    end if;
  else
    if o.creator_campaign_id is null then
      return jsonb_build_object('ok', true, 'creator_campaign_id', null);
    end if;
    if exists (select 1 from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled') then
      raise exception 'Creators are booked on this class. It stays a creator session while they are.' using errcode = 'PT409';
    end if;
    update class_occurrences set creator_campaign_id = null,
           hidden_from_members = coalesce(is_private, false), updated_at = now()
     where id = o.id;
    -- Decision 134 (a): switching back restores the class's own tier and minimum.
    update class_occurrences
       set flex = coalesce((creator_tier_saved ->> 'flex')::boolean, flex),
           minimum_bookings = nullif(creator_tier_saved ->> 'minimum_bookings', '')::int,
           guarantee_tier = nullif(creator_tier_saved ->> 'guarantee_tier', '')::guarantee_tier,
           creator_tier_saved = null,
           flex_reached_minimum_at = case when committed_at is null then null else flex_reached_minimum_at end,
           core_reached_minimum_at = case when committed_at is null then null else core_reached_minimum_at end
     where id = o.id and creator_tier_saved is not null;
  end if;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'occurrence.creator_session', 'class_occurrences', o.id,
          jsonb_build_object('creator_campaign_id', o.creator_campaign_id),
          jsonb_build_object('creator_campaign_id', p_campaign_id));
  return jsonb_build_object('ok', true, 'creator_campaign_id', p_campaign_id);
end $function$;

CREATE OR REPLACE FUNCTION public.creator_session_state(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; v_camps jsonb; v_bookings int;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then return null; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then return null; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'status', c.status,
                                        'minimum', coalesce(c.creator_min_bookings, 2)) order by c.created_at), '[]'::jsonb)
    into v_camps from creator_campaigns c
   where c.studio_id = o.studio_id and (c.status <> 'closed' or c.id = o.creator_campaign_id);
  if jsonb_array_length(v_camps) = 0 then return null; end if;
  select count(*) into v_bookings from bookings b where b.occurrence_id = o.id and b.status <> 'cancelled';
  return jsonb_build_object('creator_campaign_id', o.creator_campaign_id, 'campaigns', v_camps,
                            'bookings', v_bookings, 'is_private', coalesce(o.is_private, false),
                            -- Decision 134 (a): the class's minimum and the studio's flex switch.
                            'minimum', o.minimum_bookings,
                            'flex_enabled', coalesce((select flex_enabled from studio_settings where studio_id = o.studio_id), false));
end $function$;

-- =============================================================================
-- 3. The campaign setting
-- =============================================================================
CREATE OR REPLACE FUNCTION public.creator_campaign_validate_run(p_studio_id uuid, p_fields jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  f jsonb := coalesce(p_fields, '{}'::jsonb);
  k text; n int; w int; total int := 0; r jsonb; u uuid;
begin
  if f ? 'name' and nullif(btrim(coalesce(f ->> 'name', '')), '') is null then
    raise exception 'Give the campaign a name.' using errcode = 'PT400';
  end if;
  if f ? 'status' and coalesce(f ->> 'status', '') not in ('open', 'paused', 'closed') then
    raise exception 'Status is open, paused or closed.' using errcode = 'PT400';
  end if;
  foreach k in array array['free_classes', 'monthly_cap', 'winners_per_round', 'prize_classes', 'prize_validity_days'] loop
    if f ? k then
      begin n := (f ->> k)::int; exception when others then n := null; end;
      if n is null or n < 1 or n > 1000 then
        raise exception '% must be a whole number of at least 1.', initcap(replace(k, '_', ' ')) using errcode = 'PT400';
      end if;
    end if;
  end loop;
  -- Decision 134 (a): the creator session minimum.
  if f ? 'creator_min_bookings' then
    begin n := (f ->> 'creator_min_bookings')::int; exception when others then n := null; end;
    if n is null or n < 1 or n > 1000 then
      raise exception 'Creator session minimum must be a whole number of at least 1.' using errcode = 'PT400';
    end if;
  end if;
  if f ? 'selection_day' then
    begin n := (f ->> 'selection_day')::int; exception when others then n := null; end;
    if n is null or n < 1 or n > 28 then
      raise exception 'Selection day is a day of the month from 1 to 28.' using errcode = 'PT400';
    end if;
  end if;
  foreach k in array array['posting_days', 'insights_days'] loop
    if f ? k then
      begin n := (f ->> k)::int; exception when others then n := null; end;
      if n is null or n < 1 or n > 60 then
        raise exception 'Deadlines are 1 to 60 days.' using errcode = 'PT400';
      end if;
    end if;
  end loop;
  if f ? 'deliverables' then
    if jsonb_typeof(f -> 'deliverables') <> 'array' or jsonb_array_length(f -> 'deliverables') = 0
       or exists (select 1 from jsonb_array_elements_text(f -> 'deliverables') d
                   where d not in ('reel', 'feed_post', 'story')) then
      raise exception 'Deliverables are one or more of reel, feed post and story.' using errcode = 'PT400';
    end if;
  end if;
  if f ? 'rubric' then
    if jsonb_typeof(f -> 'rubric') <> 'array' or jsonb_array_length(f -> 'rubric') = 0 then
      raise exception 'The rubric needs at least one line.' using errcode = 'PT400';
    end if;
    for r in select * from jsonb_array_elements(f -> 'rubric') loop
      begin w := (r ->> 'weight')::int; exception when others then w := null; end;
      if w is null or w < 1 or nullif(btrim(coalesce(r ->> 'label', '')), '') is null then
        raise exception 'Each rubric line needs a name and a whole-number weight.' using errcode = 'PT400';
      end if;
      total := total + w;
    end loop;
    if total <> 100 then
      raise exception 'Rubric weights must add up to 100 (they add up to %).', total using errcode = 'PT400';
    end if;
  end if;
  if f ? 'judge_user_ids' then
    if jsonb_typeof(f -> 'judge_user_ids') <> 'array' then
      raise exception 'Judges are a list of staff.' using errcode = 'PT400';
    end if;
    for u in select (x)::uuid from jsonb_array_elements_text(f -> 'judge_user_ids') x loop
      if not exists (select 1 from studio_staff ss where ss.studio_id = p_studio_id
                       and ss.user_id = u and ss.status = 'active') then
        raise exception 'Every judge must be active staff of this studio.' using errcode = 'PT400';
      end if;
    end loop;
  end if;
  if nullif(f ->> 'not_selected_promo_id', '') is not null then
    if not exists (select 1 from promo_codes pc where pc.id = (f ->> 'not_selected_promo_id')::uuid
                     and pc.studio_id = p_studio_id) then
      raise exception 'That promo code is not one of this studio''s.' using errcode = 'PT400';
    end if;
  end if;
  return f;
end $function$;

CREATE OR REPLACE FUNCTION public.creator_campaign_save(p_studio_id uuid, p_id uuid, p_fields jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  f jsonb; c creator_campaigns%rowtype; v_plan uuid; v_cur char(3);
  v_default_rights text;
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'Creator Collab is the owner''s or a manager''s to run.' using errcode = 'PT403';
  end if;
  f := creator_campaign_validate_run(p_studio_id, p_fields);

  if p_id is null then
    if nullif(btrim(coalesce(f ->> 'name', '')), '') is null then
      raise exception 'Give the campaign a name.' using errcode = 'PT400';
    end if;
    select coalesce(currency, 'PHP') into v_cur from studios where id = p_studio_id;
    v_default_rights := 'Your posts carry Instagram''s paid partnership or collab label. '
      || (select name from studios where id = p_studio_id)
      || ' may reshare them with credit to you. Your insights are used only to score your entry and are never published.';
    insert into creator_campaigns (studio_id, name, created_by, rights_text)
    values (p_studio_id, btrim(f ->> 'name'), auth.uid(), v_default_rights)
    returning * into c;
  else
    select * into c from creator_campaigns where id = p_id and studio_id = p_studio_id for update;
    if not found then raise exception 'No such campaign.' using errcode = 'PT404'; end if;
  end if;

  update creator_campaigns set
    name                = coalesce(nullif(btrim(f ->> 'name'), ''), name),
    free_classes        = coalesce((f ->> 'free_classes')::int, free_classes),
    monthly_cap         = coalesce((f ->> 'monthly_cap')::int, monthly_cap),
    creator_min_bookings = coalesce((f ->> 'creator_min_bookings')::int, creator_min_bookings),
    selection_day       = coalesce((f ->> 'selection_day')::int, selection_day),
    posting_days        = coalesce((f ->> 'posting_days')::int, posting_days),
    insights_days       = coalesce((f ->> 'insights_days')::int, insights_days),
    winners_per_round   = coalesce((f ->> 'winners_per_round')::int, winners_per_round),
    prize_classes       = coalesce((f ->> 'prize_classes')::int, prize_classes),
    prize_validity_days = coalesce((f ->> 'prize_validity_days')::int, prize_validity_days),
    deliverables        = case when f ? 'deliverables'
                               then array(select jsonb_array_elements_text(f -> 'deliverables')) else deliverables end,
    judge_user_ids      = case when f ? 'judge_user_ids'
                               then array(select (x)::uuid from jsonb_array_elements_text(f -> 'judge_user_ids') x)
                               else judge_user_ids end,
    rubric              = case when f ? 'rubric' then f -> 'rubric' else rubric end,
    rights_text         = case when f ? 'rights_text' then nullif(btrim(f ->> 'rights_text'), '') else rights_text end,
    not_selected_promo_id = case when f ? 'not_selected_promo_id'
                                 then nullif(f ->> 'not_selected_promo_id', '')::uuid else not_selected_promo_id end,
    updated_at          = now()
  where id = c.id
  returning * into c;

  -- Reform: the owner judges by default.
  if p_id is null and cardinality(c.judge_user_ids) = 0 then
    update creator_campaigns set judge_user_ids = array(
      select ss.user_id from studio_staff ss
       where ss.studio_id = p_studio_id and ss.role = 'owner' and ss.status = 'active' and ss.user_id is not null)
     where id = c.id returning * into c;
  end if;

  if c.tryout_plan_id is null then
    select coalesce(currency, 'PHP') into v_cur from studios where id = p_studio_id;
    insert into membership_plans (studio_id, name, description, type, price_cents, currency, credits,
                                  validity_days, visibility, status, restrictions, counts_for_conversion)
    values (p_studio_id, left(c.name || ' tryout', 120),
            'Decision 134: the Creator Collab free class. Granted on invite; books only this campaign''s creator sessions.',
            'class_pack', 0, v_cur, c.free_classes, null, 'hidden', 'active',
            jsonb_build_object('creator_campaign_id', c.id), false)
    returning id into v_plan;
    update creator_campaigns set tryout_plan_id = v_plan where id = c.id returning * into c;
  else
    update membership_plans
       set name = left(c.name || ' tryout', 120), credits = c.free_classes,
           restrictions = coalesce(restrictions, '{}'::jsonb) || jsonb_build_object('creator_campaign_id', c.id),
           updated_at = now()
     where id = c.tryout_plan_id;
  end if;

  -- Decision 134 (a): a new minimum reaches every creator session of this
  -- campaign that is scheduled, undecided and still to come, with the 21 (e)
  -- re-latch (clear, then latch only if paid seats already meet it).
  if f ? 'creator_min_bookings' then
    update class_occurrences o
       set minimum_bookings = c.creator_min_bookings,
           flex_reached_minimum_at = case
             when coalesce(occurrence_paid_count_run(o.id), 0) >= c.creator_min_bookings
               then coalesce(o.flex_reached_minimum_at, now()) end,
           updated_at = now()
     where o.creator_campaign_id = c.id and o.status = 'scheduled'
       and o.committed_at is null and o.starts_at > now()
       and o.minimum_bookings is distinct from c.creator_min_bookings;
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), case when p_id is null then 'creator.campaign_created' else 'creator.campaign_updated' end,
          'creator_campaigns', c.id, to_jsonb(c));
  return jsonb_build_object('ok', true, 'id', c.id);
end $function$;

-- =============================================================================
-- 4. The creator page: waiting and confirmed
-- =============================================================================
CREATE OR REPLACE FUNCTION public.creator_home(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m members%rowtype; v_tz text; v_tf text; v_today date; v_this date; v_next date;
  v_set studio_settings%rowtype; out jsonb; v_waiver boolean;
begin
  if auth.uid() is null then return null; end if;
  select * into m from members
   where studio_id = p_studio_id and user_id = auth.uid() and deleted_at is null limit 1;
  if not found then return jsonb_build_object('campaigns', '[]'::jsonb); end if;
  select timezone into v_tz from studios where id = p_studio_id;
  select * into v_set from studio_settings where studio_id = p_studio_id;
  v_tf := coalesce(v_set.time_format, '12h');
  v_today := studio_today(p_studio_id);
  v_this := date_trunc('month', v_today::timestamp)::date;
  v_next := (v_this + interval '1 month')::date;
  v_waiver := coalesce(v_set.require_waiver, false) and m.waiver_signed_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'applicant_id', a.id,
    'campaign_id', c.id,
    'campaign_name', c.name,
    'status', c.status,
    'rights', c.rights_text,
    'follower_count', a.follower_count,
    'posting_days', coalesce(c.posting_days, 7),
    'insights_days', coalesce(c.insights_days, 7),
    'selection_day', coalesce(c.selection_day, 5),
    'deliverables', to_jsonb(c.deliverables),
    'credits_left', coalesce((select ms.credits_remaining from memberships ms
                               where ms.id = a.tryout_membership_id and ms.status in ('active', 'trialing')
                                 and (ms.expires_on is null or ms.expires_on >= v_today)), 0),
    'decision', a.decision,
    'rounds', (select jsonb_agg(jsonb_build_object(
                  'month', rm.month,
                  'cap', coalesce((select r.cap from creator_rounds r where r.campaign_id = c.id and r.month = rm.month), c.monthly_cap, 24),
                  'taken', creator_round_taken_run(c.id, rm.month),
                  'opens_on', (rm.month - interval '1 month')::date) order by rm.month)
                 from (values (v_this), (v_next), ((v_next + interval '1 month')::date)) rm(month)),
    'sessions', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', o.id, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
                    'name', coalesce(o.name, ct.name),
                    'instructor', i.display_name,
                    'seats_left', greatest(o.capacity - o.booked_count, 0),
                    'month', date_trunc('month', o.starts_at at time zone v_tz)::date) order by o.starts_at), '[]'::jsonb)
                   from class_occurrences o
                   left join class_types ct on ct.id = o.class_type_id
                   left join instructors i on i.id = o.instructor_id
                  where o.creator_campaign_id = c.id and o.status = 'scheduled' and o.starts_at > now()
                    and date_trunc('month', o.starts_at at time zone v_tz)::date in (v_this, v_next)),
    'booking', (select jsonb_build_object('id', b.id, 'occurrence_id', o.id, 'status', b.status,
                                          'starts_at', o.starts_at, 'ends_at', o.ends_at,
                                          'name', coalesce(o.name, ct.name),
                                          -- Decision 134 (a): confirmed, or how many more it waits for
                                          -- (the minimum less the paid seats, the member chip's count).
                                          'confirmed', (o.status = 'scheduled' and (o.committed_at is not null
                                                        or o.flex_reached_minimum_at is not null)),
                                          'waiting_for', case
                                            when o.status = 'scheduled' and o.committed_at is null
                                             and o.flex_reached_minimum_at is null and o.held_open_until is null
                                             and coalesce(o.flex, false)
                                            then greatest(coalesce(o.minimum_bookings, 1)
                                                          - coalesce(occurrence_paid_count_run(o.id), 0), 0) end)
                  from bookings b
                  join class_occurrences o on o.id = b.occurrence_id and o.creator_campaign_id = c.id
                  left join class_types ct on ct.id = o.class_type_id
                 where b.member_id = m.id and b.status <> 'cancelled'
                 order by (b.status in ('booked', 'pending_payment', 'waitlisted')) desc, o.starts_at desc
                 limit 1)
  ) order by a.invited_at desc), '[]'::jsonb) into out
    from creator_applicants a
    join creator_campaigns c on c.id = a.campaign_id
   where a.member_id = m.id and a.invited_at is not null and c.status in ('open', 'paused')
     and coalesce(a.decision, '') <> 'withdrawn';

  return jsonb_build_object('campaigns', out, 'timezone', v_tz, 'time_format', v_tf,
                            'today', v_today, 'first_name', m.first_name,
                            'member_id', m.id, 'waiver_needed', v_waiver);
end $function$;

-- =============================================================================
-- 5. A creator session is always flex: per-class tier edits refuse it,
--    series and studio-wide edits skip it, run-anyway keeps it hidden
-- =============================================================================
CREATE OR REPLACE FUNCTION public.set_occurrence_day_tier_run(p_occurrence_id uuid, p_tier text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; st studio_settings%rowtype; s studios%rowtype;
        v_dir text; v_min int; v_cut timestamptz; v_tz text; v_fmt text; r record; v_restore boolean;
begin
  if p_tier not in ('core','flex') then
    raise exception 'tier must be core or flex' using errcode = 'PT422';
  end if;
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  if o.status <> 'scheduled' or o.committed_at is not null or now() >= o.starts_at then
    raise exception 'decided at the cut-off' using errcode = 'PT409';
  end if;
  -- Decision 134 (a)
  if o.creator_campaign_id is not null then
    raise exception 'A creator session is always flex. Switch off Creator session first.' using errcode = 'PT409';
  end if;
  select * into st from studio_settings where studio_id = o.studio_id;
  select * into s  from studios where id = o.studio_id;
  v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');

  -- A flip back to the saved original direction restores the saved values.
  v_restore := o.day_tier_saved is not null and p_tier = (o.day_tier_saved ->> 'dir');
  if v_restore then
    update class_occurrences
       set flex = (o.day_tier_saved ->> 'flex')::boolean,
           minimum_bookings = nullif(o.day_tier_saved ->> 'minimum_bookings','')::int,
           guarantee_tier = nullif(o.day_tier_saved ->> 'guarantee_tier','')::guarantee_tier,
           day_tier_saved = null, updated_at = now()
     where id = p_occurrence_id;

    -- Decision 21 (e): switching to flex clears stale reached-minimum marks on an
    -- uncommitted class (the guard above refuses a committed one) and re-latches
    -- only if paid seats already meet the new minimum (paid = the 81b predicate).
    if p_tier = 'flex' then
      update class_occurrences
         set flex_reached_minimum_at = null, core_reached_minimum_at = null
       where id = p_occurrence_id;
      select minimum_bookings into v_min from class_occurrences where id = p_occurrence_id;
      if v_min is not null and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id
             and b.status in ('booked','attended','no_show','pending_payment')
             -- Decision 133: a coach's join booking never counts.
             and not coalesce(b.is_join, false)
             and not (coalesce(b.payment_source = 'drop_in', false)
                      and not exists (select 1 from payments pmt
                                       where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) >= v_min then
        update class_occurrences set flex_reached_minimum_at = now() where id = p_occurrence_id;
      end if;
    end if;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'occurrence.day_tier_restored', 'class_occurrences', p_occurrence_id,
            jsonb_build_object('to', p_tier));
    return jsonb_build_object('ok', true, 'occurrence_id', p_occurrence_id, 'tier', p_tier, 'restored', true);
  end if;

  -- Otherwise apply the override, saving the original once.
  select case when g.tier = 'flex' then 'flex' else 'core' end into v_dir
    from occurrence_guarantee_run(p_occurrence_id) g;
  if o.day_tier_saved is null then
    update class_occurrences
       set day_tier_saved = jsonb_build_object('dir', v_dir, 'flex', o.flex,
             'minimum_bookings', o.minimum_bookings, 'guarantee_tier', o.guarantee_tier)
     where id = p_occurrence_id;
  end if;

  if p_tier = 'flex' then
    v_min := coalesce(st.flex_min_bookings, 2);
    update class_occurrences
       set flex = true, minimum_bookings = v_min, guarantee_tier = null, updated_at = now()
     where id = p_occurrence_id;

    -- Decision 21 (e): switching to flex clears stale reached-minimum marks on an
    -- uncommitted class (the guard above refuses a committed one) and re-latches
    -- only if paid seats already meet the new minimum (paid = the 81b predicate).
    if p_tier = 'flex' then
      update class_occurrences
         set flex_reached_minimum_at = null, core_reached_minimum_at = null
       where id = p_occurrence_id;
      select minimum_bookings into v_min from class_occurrences where id = p_occurrence_id;
      if v_min is not null and (select count(*) from bookings b
           where b.occurrence_id = p_occurrence_id
             and b.status in ('booked','attended','no_show','pending_payment')
             -- Decision 133: a coach's join booking never counts.
             and not coalesce(b.is_join, false)
             and not (coalesce(b.payment_source = 'drop_in', false)
                      and not exists (select 1 from payments pmt
                                       where pmt.booking_id = b.id
                                         and pmt.status in ('succeeded','partially_refunded')))) >= v_min then
        update class_occurrences set flex_reached_minimum_at = now() where id = p_occurrence_id;
      end if;
    end if;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'occurrence.day_tier_flex', 'class_occurrences', p_occurrence_id,
            jsonb_build_object('minimum_bookings', v_min));
    -- Tell members already booked that it now runs only if it reaches the minimum.
    select cutoff_at into v_cut from occurrence_guarantee_run(p_occurrence_id);
    for r in select b.member_id from bookings b
               where b.occurrence_id = p_occurrence_id and b.status in ('booked','pending_payment') loop
      perform queue_notification(o.studio_id, r.member_id, 'day_tier_flex',
        jsonb_build_object('class_name', coalesce(o.name, (select name from class_types where id = o.class_type_id)),
          'when', to_char(o.starts_at at time zone v_tz, 'FMDay FMDD FMMonth') || ' at ' || fmt_clock(o.starts_at, v_tz, v_fmt),
          'min', v_min::text,
          'cutoff', case when v_cut is not null then fmt_clock(v_cut, v_tz, v_fmt) || ' on ' || to_char(v_cut at time zone v_tz, 'FMDay FMDD FMMonth') else 'the cut-off' end,
          'manage_link', member_portal_url(o.studio_id, '/class/' || o.id),
          'book_url', member_portal_url(o.studio_id, '/book')),
        'day_flex:' || p_occurrence_id::text || ':' || r.member_id::text);
    end loop;
  else
    -- Core today on a flex class: runs regardless of bookings (the always path).
    update class_occurrences
       set guarantee_tier = 'always'::guarantee_tier, updated_at = now()
     where id = p_occurrence_id;
    insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
    values (o.studio_id, auth.uid(), 'occurrence.day_tier_core', 'class_occurrences', p_occurrence_id,
            jsonb_build_object('runs_regardless', true));
  end if;
  return jsonb_build_object('ok', true, 'occurrence_id', p_occurrence_id, 'tier', p_tier, 'restored', false);
end $function$;

CREATE OR REPLACE FUNCTION public.set_occurrence_always_runs(p_occurrence_id uuid, p_on boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then
    raise exception 'no such class' using errcode = 'PT404';
  end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  if o.status <> 'scheduled' or o.committed_at is not null or now() >= o.starts_at then
    raise exception 'decided at the cut-off' using errcode = 'PT409';
  end if;
  -- Decision 134 (a)
  if o.creator_campaign_id is not null then
    raise exception 'A creator session is always flex. Switch off Creator session first.' using errcode = 'PT409';
  end if;
  update class_occurrences
     set guarantee_tier = case when p_on then 'always'::guarantee_tier else null end,
         updated_at = now()
   where id = p_occurrence_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(),
          case when p_on then 'occurrence.always_runs_set' else 'occurrence.always_runs_cleared' end,
          'class_occurrences', p_occurrence_id,
          jsonb_build_object('was_tier', o.guarantee_tier, 'on', p_on));
  return jsonb_build_object('ok', true, 'occurrence_id', p_occurrence_id, 'always_runs', p_on);
end $function$;

CREATE OR REPLACE FUNCTION public.set_occurrence_guaranteed(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype;
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  if not found then
    raise exception 'no such class' using errcode = 'PT404';
  end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  -- Decision 134 (a)
  if o.creator_campaign_id is not null then
    raise exception 'A creator session is always flex. Switch off Creator session first.' using errcode = 'PT409';
  end if;
  update class_occurrences
     set flex = false, minimum_bookings = null, updated_at = now()
   where id = p_occurrence_id;
  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (o.studio_id, auth.uid(), 'occurrence.guaranteed', 'class_occurrences',
          p_occurrence_id, jsonb_build_object('was_flex', o.flex));
  return jsonb_build_object('ok', true, 'occurrence_id', p_occurrence_id);
end $function$;

CREATE OR REPLACE FUNCTION public.set_series_flex(p_series_id uuid, p_flex boolean, p_minimum_bookings integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ser class_series%rowtype; v_min int; n int; n_standalone int := 0;
begin
  select * into ser from class_series where id = p_series_id;
  if not found then
    raise exception 'no such series' using errcode = 'PT404';
  end if;
  if not coalesce(is_manager_up(ser.studio_id), false) then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  if p_flex and coalesce(p_minimum_bookings, 0) < 1 then
    raise exception 'a flex class needs a minimum of at least one booking'
      using errcode = 'PT422';
  end if;
  v_min := case when p_flex then p_minimum_bookings else null end;

  update class_series set flex = p_flex, minimum_bookings = v_min, updated_at = now()
   where id = p_series_id;

  with touched as (
    update class_occurrences
       set flex = p_flex, minimum_bookings = v_min, updated_at = now()
     where series_id = p_series_id
       and status = 'scheduled'
       and starts_at > now()
       and committed_at is null
       and creator_campaign_id is null   -- Decision 134 (a): a creator session stays flex
    returning 1)
  select count(*) into n from touched;

  -- STANDALONE = a flex slot with no other class of the same instructor beside
  -- it on the day: the one that costs a trip for a class that may not run, and
  -- so a standby-fee obligation under the instructor agreement. Surfaced so the
  -- editor can warn rather than create it silently. Adjacency is dynamic (a
  -- later move can change it), so this is a WARNING count, never a refusal.
  if p_flex then
    select count(*) into n_standalone
      from class_occurrences o
     where o.series_id = p_series_id
       and o.status = 'scheduled'
       and o.starts_at > now()
       and coalesce(o.flex, false)
       and not occurrence_is_adjacent_run(o.id);
  end if;

  return jsonb_build_object('ok', true, 'flex', p_flex,
                            'minimum_bookings', v_min, 'occurrences_updated', n,
                            'standalone_count', n_standalone);
end $function$;

CREATE OR REPLACE FUNCTION public.set_series_guarantee(p_series_id uuid, p_tier guarantee_tier, p_min_bookings integer DEFAULT NULL::integer, p_core_cutoff_hours integer DEFAULT NULL::integer, p_applies_from date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ser class_series%rowtype; n int; n_standalone int := 0;
  v_tz text; v_today date; v_from date; n_pinned int := 0;
begin
  select * into ser from class_series where id = p_series_id;
  if not found then raise exception 'no such series' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(ser.studio_id), false) then
    raise exception 'only owners and managers set a guarantee' using errcode = 'PT403';
  end if;
  if p_min_bookings is not null and p_min_bookings < 0 then
    raise exception 'a minimum cannot be negative' using errcode = 'PT422';
  end if;

  -- Decision 21 (d): a tier change applies from a date (default the studio's
  -- today). Classes before that date keep the tier they have NOW, pinned on the
  -- class (with the minimums they read today), so the series change below
  -- cannot reach them. Committed classes are never touched.
  select timezone into v_tz from studios where id = ser.studio_id;
  v_today := (now() at time zone coalesce(v_tz, 'UTC'))::date;
  v_from  := coalesce(p_applies_from, v_today);

  update class_occurrences o
     set guarantee_tier = coalesce(
           o.guarantee_tier,
           case when o.flex then 'flex'::guarantee_tier end,
           ser.guarantee_tier,
           case when ser.flex then 'flex'::guarantee_tier end,
           'core'::guarantee_tier),
         flex = (coalesce(
           o.guarantee_tier,
           case when o.flex then 'flex'::guarantee_tier end,
           ser.guarantee_tier,
           case when ser.flex then 'flex'::guarantee_tier end,
           'core'::guarantee_tier) = 'flex'),
         minimum_bookings  = coalesce(o.minimum_bookings, ser.minimum_bookings),
         core_min_bookings = coalesce(o.core_min_bookings, ser.core_min_bookings),
         updated_at = now()
   where o.series_id = p_series_id
     and o.starts_at > now()
     and o.status = 'scheduled'
     and o.committed_at is null
     and o.creator_campaign_id is null   -- Decision 134 (a)
     and (o.starts_at at time zone coalesce(v_tz, 'UTC'))::date < v_from;
  get diagnostics n_pinned = row_count;

  update class_series
     set guarantee_tier   = p_tier,
         tier_from        = case when v_from > v_today then v_from else null end,
         flex             = (p_tier = 'flex'),
         minimum_bookings = case when p_tier = 'flex'
                                 then coalesce(p_min_bookings, minimum_bookings)
                                 else minimum_bookings end,
         core_min_bookings = case when p_tier = 'core'
                                  then coalesce(p_min_bookings, core_min_bookings)
                                  else core_min_bookings end,
         core_cutoff_hours = coalesce(p_core_cutoff_hours, core_cutoff_hours),
         updated_at = now()
   where id = p_series_id;

  update class_occurrences o
     set guarantee_tier = p_tier,
         flex           = (p_tier = 'flex'),
         minimum_bookings = case when p_tier = 'flex'
                                 then coalesce(p_min_bookings, o.minimum_bookings)
                                 else o.minimum_bookings end,
         core_min_bookings = case when p_tier = 'core'
                                  then coalesce(p_min_bookings, o.core_min_bookings)
                                  else o.core_min_bookings end,
         updated_at = now()
   where o.series_id = p_series_id
     and o.starts_at > now()
     and o.status = 'scheduled'
     and o.committed_at is null
     and o.creator_campaign_id is null   -- Decision 134 (a)
     and (o.starts_at at time zone coalesce(v_tz, 'UTC'))::date >= v_from;
  get diagnostics n = row_count;

  -- A standalone flex slot (nothing of the instructor's beside it) is a
  -- standby-fee obligation. Reported so the editor warns rather than creating
  -- one silently; a warning, never a refusal (adjacency is dynamic).
  if p_tier = 'flex' then
    select count(*) into n_standalone
      from class_occurrences o
     where o.series_id = p_series_id
       and o.status = 'scheduled'
       and o.starts_at > now()
       and coalesce(o.flex, false)
       and not occurrence_is_adjacent_run(o.id);
  end if;

  return jsonb_build_object('ok', true, 'tier', p_tier, 'occurrences_updated', n,
                            'standalone_count', n_standalone,
                            'applies_from', v_from, 'pinned', n_pinned);
end $function$;

CREATE OR REPLACE FUNCTION public.apply_flex_minimum_to_future(p_studio_id uuid, p_min integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n_series int; n_classes int; n_committed int; n_cut int;
begin
  if not coalesce(is_manager_up(p_studio_id), false) and not is_service_context() then
    raise exception 'only owners and managers change the timetable' using errcode = 'PT403';
  end if;
  if p_min is null or p_min < 1 then
    raise exception 'a flex minimum is at least 1' using errcode = 'PT422';
  end if;

  update class_series set minimum_bookings = p_min, updated_at = now()
   where studio_id = p_studio_id and status = 'active'
     and (coalesce(flex, false) or guarantee_tier = 'flex')
     and minimum_bookings is distinct from p_min;
  get diagnostics n_series = row_count;

  -- one filtered pass: future flex classes not committed and not past the cut-off
  update class_occurrences o set minimum_bookings = p_min, updated_at = now()
    from (select o2.id from class_occurrences o2
            cross join lateral occurrence_guarantee_run(o2.id) g
           where o2.studio_id = p_studio_id and o2.status = 'scheduled'
             and not coalesce(o2.is_private, false)
             and o2.creator_campaign_id is null   -- Decision 134 (a): the campaign sets its minimum
             and o2.starts_at > now() and o2.committed_at is null
             and g.tier = 'flex' and (g.cutoff_at is null or g.cutoff_at > now())
             and g.minimum is distinct from p_min) t
   where o.id = t.id;
  get diagnostics n_classes = row_count;

  select count(*) filter (where o.committed_at is not null)::int,
         count(*) filter (where o.committed_at is null and g.cutoff_at is not null and g.cutoff_at <= now())::int
    into n_committed, n_cut
    from class_occurrences o cross join lateral occurrence_guarantee_run(o.id) g
   where o.studio_id = p_studio_id and o.status = 'scheduled'
     and not coalesce(o.is_private, false) and o.starts_at > now() and g.tier = 'flex';

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (p_studio_id, auth.uid(), 'flex.minimum_applied', 'studios', p_studio_id,
          jsonb_build_object('minimum', p_min, 'series_updated', n_series,
                             'classes_updated', n_classes,
                             'left_committed', coalesce(n_committed, 0),
                             'left_past_cutoff', coalesce(n_cut, 0)));
  return jsonb_build_object('ok', true, 'series_updated', n_series, 'classes_updated', n_classes,
                            'left_committed', coalesce(n_committed, 0), 'left_past_cutoff', coalesce(n_cut, 0));
end $function$;

CREATE OR REPLACE FUNCTION public.run_cancelled_class_anyway(p_occurrence_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; s studios%rowtype; st studio_settings%rowtype;
        r record; v_entry credit_ledger%rowtype; v_bal int; v_new uuid; v_fmt text;
        v_restored uuid[] := '{}'; v_booked int := 0; v_spent text[] := '{}';
        v_names text[] := '{}'; v_when text; v_coach text; v_iu uuid; v_digest uuid;
        v_free boolean; v_now timestamptz := now(); v_date date;
begin
  select * into o from class_occurrences where id = p_occurrence_id for update;
  if not found then raise exception 'no such class' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(o.studio_id), false) then
    raise exception 'only owners and managers run a cancelled class' using errcode = 'PT403';
  end if;
  if o.status <> 'cancelled' then
    return jsonb_build_object('ok', false, 'reason', 'not_cancelled');
  end if;
  if o.cancellation_cause is distinct from 'unmet_minimum' then
    return jsonb_build_object('ok', false, 'reason', 'not_offered');
  end if;
  if o.starts_at <= now() then
    return jsonb_build_object('ok', false, 'reason', 'started');
  end if;
  select * into s from studios where id = o.studio_id;
  select * into st from studio_settings where studio_id = o.studio_id;
  v_fmt := coalesce(st.time_format, '24h');
  v_date := (o.starts_at at time zone s.timezone)::date;

  begin
    perform set_config('studiior.suppress_booking_email', '1', true);

    -- The not-running pay line goes; the commit below writes the real one (75 (l)).
    delete from instructor_pay_records ipr
     where ipr.occurrence_id = p_occurrence_id and ipr.type = 'class'
       and exists (select 1 from pay_periods pp where pp.id = ipr.period_id and pp.status = 'open');

    for r in select * from run_anyway_targets_run(p_occurrence_id) order by booked_at loop
      v_free := r.payment_source = 'comp' and (
           r.release_reason = 'trial_not_confirmed'
        or coalesce(r.reservation_credit_covered, false) or coalesce(r.reservation_fee_waived, false)
        or coalesce(r.reservation_pay_at_studio, false)
        or exists (select 1 from payments p where p.booking_id = r.id and p.kind = 'reservation_fee')
        or exists (select 1 from notifications n where n.dedupe_key = 'booking_confirmed:' || r.id
                    and n.template_key like 'free_booking%'));

      update bookings
         set status = (case when r.waitlist_position is not null then 'waitlisted' else 'booked' end)::booking_status,
             provisional = false, confirmed_at = coalesce(confirmed_at, v_now),
             cancelled_at = null, cancelled_by = null, release_reason = null,
             is_late_cancel = false, free_cancel_until = null, updated_at = v_now
       where id = r.id;

      -- The plan credit the cancellation returned is spent again.
      select * into v_entry from credit_ledger
       where booking_id = r.id and reason = 'cancellation_refund'
         and created_at >= o.cancelled_at - interval '10 minutes'
       order by created_at desc limit 1;
      if found then
        select coalesce(sum(delta), 0) into v_bal from credit_ledger
         where studio_id = r.studio_id and member_id = r.member_id;
        insert into credit_ledger (studio_id, member_id, membership_id, delta, reason,
                                   booking_id, balance_after, expires_at, actor_user_id)
        values (r.studio_id, r.member_id, v_entry.membership_id, -1, 'booking',
                r.id, v_bal - 1, v_entry.expires_at, auth.uid())
        returning id into v_new;
        update bookings set credit_entry_id = v_new where id = r.id;
        if v_entry.membership_id is not null then
          update memberships set credits_remaining = credits_remaining - 1
           where id = v_entry.membership_id and credits_remaining is not null;
        end if;
      end if;

      -- The peak slot the release gave back is spent again.
      delete from peak_allowance_ledger where booking_id = r.id and reason = 'studio_released';

      -- The free first class comes back with the seat.
      if v_free then
        insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email,
                                  occurrence_id, guest_booking_id, status, waiver_signed_at)
        select o.studio_id, null, m.id, lower(btrim(m.email)), o.id, r.id,
               case when m.waiver_signed_at is not null then 'confirmed' else 'invited' end,
               m.waiver_signed_at
          from members m where m.id = r.member_id
        on conflict do nothing;
      end if;

      -- The reservation credit the cancellation returned: the fee or the cover
      -- holds the seat again. An unused credit goes; a spent one is reported.
      delete from member_credits
       where booking_id = r.id and reason = 'reservation_credit' and voided_at is null and used_cents = 0;
      if exists (select 1 from member_credits where booking_id = r.id and reason = 'reservation_credit'
                  and voided_at is null and used_cents > 0) then
        v_spent := v_spent || mname(r.member_id);
      end if;

      v_restored := v_restored || r.id;
      if r.waitlist_position is null then
        v_booked := v_booked + 1;
        v_names := v_names || mname(r.member_id);
      end if;
    end loop;

    update class_occurrences
       set status = 'scheduled', cancellation_cause = null, cancellation_reason = null,
           cancelled_at = null,
           -- Decision 134 (a): a creator session stays hidden (its check requires it).
           hidden_from_members = (creator_campaign_id is not null), guarantee_tier = 'always',
           booked_count = occurrence_seats_taken(p_occurrence_id),
           waitlist_count = (select count(*) from bookings where occurrence_id = p_occurrence_id and status = 'waitlisted'),
           booked_at_cutoff = v_booked,
           flex_reached_minimum_at = coalesce(flex_reached_minimum_at, v_now),
           committed_at = v_now, updated_at = v_now
     where id = p_occurrence_id;
  exception when exclusion_violation then
    return jsonb_build_object('ok', false, 'reason', 'slot_taken');
  end;

  -- Nothing else this transaction queued goes out (booking alerts, receipts).
  delete from notifications where created_at = v_now and status = 'scheduled'
     and template_key not in ('class_restored', 'class_restored_coach');

  v_when := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth') || ' at '
            || fmt_clock(o.starts_at, s.timezone, v_fmt);
  v_coach := coalesce(split_part((select display_name from instructors where id = o.instructor_id), ' ', 1), 'your coach');

  for r in select b.id, b.member_id from bookings b
            where b.id = any(v_restored) and b.status = 'booked' loop
    perform queue_notification(o.studio_id, r.member_id, 'class_restored',
      jsonb_build_object('class_name', o.name, 'when', v_when, 'instructor_first_name', v_coach,
        'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
        'occurrence_id', p_occurrence_id),
      'class_restored:' || r.id || ':' || extract(epoch from v_now)::bigint);
  end loop;

  v_iu := instructor_user_id(o.instructor_id);
  if v_iu is not null then
    perform queue_shift_notice(o.studio_id, v_iu, 'class_restored_coach',
      jsonb_build_object('class_name', o.name, 'when', v_when, 'coach_first', v_coach,
        'n_booked', v_booked,
        'names', coalesce(array_to_string(v_names, ', '), ''),
        'occurrence_id', p_occurrence_id),
      'class_restored_coach:' || p_occurrence_id || ':' || extract(epoch from v_now)::bigint);
    -- The coach's still-unsent digest for that day is rebuilt from the true picture.
    select id into v_digest from notifications
     where dedupe_key = 'instructor_digest:' || o.instructor_id || ':' || v_date and status = 'scheduled';
    if v_digest is not null then
      update notifications set payload = payload || instructor_digest_block(o.studio_id, o.instructor_id, v_date)
       where id = v_digest;
    end if;
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
  values (o.studio_id, auth.uid(), 'occurrence.restored', 'class_occurrences', p_occurrence_id,
          jsonb_build_object('status', 'cancelled', 'cause', 'unmet_minimum'),
          jsonb_build_object('status', 'scheduled', 'guarantee_tier', 'always', 'restored', cardinality(v_restored),
                             'booked', v_booked, 'credit_spent', to_jsonb(v_spent)));

  return jsonb_build_object('ok', true, 'restored', cardinality(v_restored), 'booked', v_booked,
                            'names', to_jsonb(v_names), 'credit_spent', to_jsonb(v_spent));
end $function$;

-- =============================================================================
-- 6. Creator wording on the flex emails, push twins, no rescue emails
-- =============================================================================
CREATE OR REPLACE FUNCTION public.queue_booking_notifications(p_booking_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  b bookings%rowtype; o class_occurrences%rowtype; m members%rowtype;
  st studio_settings%rowtype; s studios%rowtype;
  v_when text; v_where text; n int := 0; v_remind timestamptz;
  v_manage text;
  v_is_free boolean; v_ff_txt text; v_ff_html text;
  v_deadline timestamptz;
  v_cutoff timestamptz;
  v_fmt text;
  v_cancel_deadline text;
  v_resv_fee int; v_resv_txt text; v_resv_html text;
begin
  select * into b from bookings where id = p_booking_id;
  if not found or b.status <> 'booked' then return 0; end if;

  if current_setting('studiior.suppress_booking_email', true) = '1' then return 0; end if;

  select * into o  from class_occurrences where id = b.occurrence_id;
  select * into m  from members            where id = b.member_id;
  select * into s  from studios            where id = b.studio_id;
  select * into st from studio_settings    where studio_id = b.studio_id;
  v_fmt := coalesce(st.time_format, '24h');

  v_when  := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth YYYY, ')
             || fmt_clock(o.starts_at, s.timezone, v_fmt);
  v_where := coalesce((select ', in ' || r.name from rooms r where r.id = o.room_id), '');
  v_manage := 'https://' || s.slug || '.'
              || coalesce(notification_setting('member_app_domain'), 'studiior.app')
              || '/class/' || o.id;

  v_is_free := current_setting('studiior.free_first', true) = '1'
    or (b.payment_source = 'comp'
        and exists (select 1 from guest_passes gp
                     where gp.guest_booking_id = b.id and gp.host_member_id is null));

  -- Decision 103: the reservation sentence, when this free booking paid a fee.
  select amount_cents into v_resv_fee from payments
   where booking_id = b.id and kind = 'reservation_fee'
     and status in ('succeeded', 'partially_refunded') limit 1;
  if v_resv_fee is not null then
    v_resv_txt  := E'\n\nYour ' || fmt_money(v_resv_fee, s.currency)
                   || ' reservation fee comes off your next purchase when you show up.';
    v_resv_html := '<p>Your ' || fmt_money(v_resv_fee, s.currency)
                   || ' reservation fee comes off your next purchase when you show up.</p>';
  else
    v_resv_txt := ''; v_resv_html := '';
  end if;

  v_ff_txt  := (case when v_is_free then E'\n\nThis one''s on us — your first class is free.' else '' end) || v_resv_txt;
  v_ff_html := (case when v_is_free then '<p>This one''s on us — your first class is free.</p>' else '' end) || v_resv_html;

  select deadline_at into v_deadline from flex_deadline_for_run(o.id);

  if b.payment_source = 'comp' and b.provisional then
    select cutoff_at into v_cutoff from occurrence_guarantee_run(o.id);
    if queue_notification(b.studio_id, b.member_id, 'free_booking_pending',
          jsonb_build_object('class_name', o.name, 'when', v_when,
            'cutoff_long', fmt_clock(v_cutoff, s.timezone, v_fmt) || ' on ' || to_char(v_cutoff at time zone s.timezone, 'FMDay FMDD FMMonth YYYY'),
            'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_is_free then
    v_cancel_deadline :=
      fmt_clock(o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)), s.timezone, v_fmt)
      || ' on ' || to_char(
        (o.starts_at - make_interval(mins => coalesce(st.cancellation_cutoff_minutes, 0)))
          at time zone s.timezone, 'FMDay FMDD FMMonth YYYY');
    if queue_notification(b.studio_id, b.member_id, 'free_booking_confirmed',
          jsonb_build_object('class_name', o.name,
            'day',  to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
            'cancel_deadline', v_cancel_deadline,
            'manage_link', v_manage,
            'book_url', member_portal_url(b.studio_id, '/book'),
            'reservation_line', v_resv_txt, 'reservation_html', v_resv_html,
            'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_deadline is not null and o.creator_campaign_id is not null then
    -- Decision 134 (a): a creator session booked under its minimum.
    if queue_notification(b.studio_id, b.member_id, 'creator_session_pending',
          jsonb_build_object('class_name', o.name,
            'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
            'date', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'cutoff', fmt_clock(v_deadline, s.timezone, v_fmt) || ' on '
                      || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth'),
            'creator_url', member_portal_url(b.studio_id, '/creator'),
            'push_body', 'You''re booked for ' || fmt_clock(o.starts_at, s.timezone, v_fmt) || ' on '
                         || to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth')
                         || '. We''re waiting for a few more creators to join and will confirm by '
                         || fmt_clock(v_deadline, s.timezone, v_fmt) || ' on '
                         || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth') || '.',
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  elsif v_deadline is not null then
    if queue_notification(b.studio_id, b.member_id, 'flex_booking_pending',
          jsonb_build_object('class_name', o.name, 'when', v_when,
            'deadline_short', to_char(v_deadline at time zone s.timezone, 'FMDy ')
                              || fmt_clock(v_deadline, s.timezone, v_fmt),
            'deadline_long', fmt_clock(v_deadline, s.timezone, v_fmt) || ' on ' || to_char(v_deadline at time zone s.timezone, 'FMDay FMDD FMMonth YYYY'),
            'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
            'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  else
    if queue_notification(b.studio_id, b.member_id, 'booking_confirmed',
          jsonb_build_object('class_name', o.name, 'when', v_when, 'where_line', v_where,
                             'manage_link', v_manage,
                             'book_url', member_portal_url(b.studio_id, '/book'),
                             'free_first_line', v_ff_txt, 'free_first_html', v_ff_html,
                             'booking_id', b.id, 'occurrence_id', o.id),
          'booking_confirmed:' || b.id) is not null then n := n + 1; end if;
  end if;

  v_remind := o.starts_at - make_interval(hours => coalesce(st.reminder_hours_before, 12));
  if v_remind > now() then
    if queue_notification(b.studio_id, b.member_id, 'class_reminder',
          jsonb_build_object('class_name', o.name,
                             'when_short', 'tomorrow',
                             'when_time', fmt_clock(o.starts_at, s.timezone, v_fmt),
                             'manage_link', v_manage, 'book_url', member_portal_url(b.studio_id, '/book'),
                             'where_line', v_where),
          'class_reminder:' || b.id, v_remind) is not null then n := n + 1; end if;
  end if;

  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.queue_occurrence_cancelled(p_occurrence_id uuid, p_cause cancellation_cause DEFAULT NULL::cancellation_cause)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare o class_occurrences%rowtype; s studios%rowtype; r record; n int := 0;
        v_when text; v_when_short text; v_base text; v_fmt text;
        v_list_txt text; v_list_html text; v_line_txt text; v_line_html text;
        v_notice boolean := coalesce(current_setting('studiior.closure_notice', true), '') = '1';
begin
  select * into o from class_occurrences where id = p_occurrence_id;
  select * into s from studios where id = o.studio_id;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = o.studio_id;
  v_fmt := coalesce(v_fmt, '24h');
  v_when := to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth YYYY');
  v_when_short := to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon ')
                 || fmt_clock(o.starts_at, s.timezone, v_fmt);
  v_base := 'https://' || s.slug || '.'
            || coalesce(notification_setting('member_app_domain'), 'studiior.app') || '/class/';

  -- Decision 77: under the closure-notice flag, the member gets ONE
  -- studio_closure_notice instead of a per-class class_cancelled — skip these.
  if not v_notice then
  for r in select b.member_id,
                  -- Decision 111 (b): say what came back.
                  case when b.credit_entry_id is not null then 'Your class credit is back on your account.'
                       when b.payment_source = 'comp' and exists (
                              select 1 from guest_passes gp where gp.guest_booking_id = b.id
                                 and gp.host_member_id is null) then 'Your free first class is still yours.'
                       when b.payment_source = 'membership' then 'Nothing has been used from your membership.'
                       when b.payment_source = 'drop_in' and not exists (
                              select 1 from payments p where p.booking_id = b.id
                                 and p.status in ('succeeded','partially_refunded')) then 'Nothing was charged.'
                       when b.payment_source = 'drop_in' then 'The studio will be in touch about your payment.'
                       else 'Nothing has been used.' end as returned_line
             from bookings b
            where b.occurrence_id = p_occurrence_id
              and b.status in ('booked','waitlisted')
  loop
    if p_cause = 'unmet_minimum' and o.creator_campaign_id is not null then
      -- Decision 134 (a): a creator session that did not reach its minimum.
      if queue_notification(o.studio_id, r.member_id, 'creator_session_not_running',
            jsonb_build_object('class_name', o.name,
              'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
              'date', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
              'creator_url', member_portal_url(o.studio_id, '/creator'),
              'push_body', 'Not enough creators joined ' || fmt_clock(o.starts_at, s.timezone, v_fmt) || ' on '
                           || to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth')
                           || ', so it will not run this time. Your free class is still yours, so pick another session.',
              'occurrence_id', p_occurrence_id),
            'class_cancelled:' || p_occurrence_id || ':' || r.member_id) is not null
      then n := n + 1; end if;
    elsif p_cause = 'unmet_minimum' then
      -- Up to three upcoming, scheduled, published classes with a free space.
      select string_agg(x.line, '; ' order by x.starts_at),
             string_agg('<a href="' || v_base || x.id || '">' || x.line || '</a>', ', ' order by x.starts_at)
        into v_list_txt, v_list_html
        from (
          select o2.id, o2.starts_at,
                 to_char(o2.starts_at at time zone s.timezone, 'FMDay ') || fmt_clock(o2.starts_at, s.timezone, v_fmt) || ' ' || o2.name as line
            from class_occurrences o2
           where o2.studio_id = o.studio_id
             and o2.status = 'scheduled' and not o2.hidden_from_members
             and o2.starts_at > now()
             and o2.id <> p_occurrence_id
             and coalesce(o2.booked_count, 0) < o2.capacity
             and occurrence_published(o2.id)
           order by o2.starts_at
           limit 3) x;
      v_line_txt  := case when v_list_txt  is null then '' else ' Here are the next ones with space: ' || v_list_txt || '.' end;
      v_line_html := case when v_list_html is null then '' else '<p>Here are the next ones with space: ' || v_list_html || '.</p>' end;

      if queue_notification(o.studio_id, r.member_id, 'flex_booking_not_confirmed',
            jsonb_build_object('class_name', o.name, 'when', v_when, 'day_short', v_when_short,
              'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
              -- Decision 21 amendment (20 Oct 2026): the plain subject reads {day}.
              'day', to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth'),
              'next_three_line', v_line_txt, 'next_three_html', v_line_html,
              'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
              'book_url', member_portal_url(o.studio_id, '/book'),
              'occurrence_id', p_occurrence_id),
            'class_cancelled:' || p_occurrence_id || ':' || r.member_id) is not null
      then n := n + 1; end if;
    else
      if queue_notification(o.studio_id, r.member_id, 'class_cancelled',
            jsonb_build_object('class_name', o.name, 'when', v_when,
                               'returned_line', r.returned_line,
                               'manage_link', member_portal_url(o.studio_id, '/class/' || p_occurrence_id),
                               'book_url', member_portal_url(o.studio_id, '/book'),
                               'occurrence_id', p_occurrence_id),
            'class_cancelled:' || p_occurrence_id || ':' || r.member_id) is not null
      then n := n + 1; end if;
    end if;
  end loop;
  end if;

  update notifications set status = 'cancelled'
   where status = 'scheduled'
     and dedupe_key like 'class_reminder:%'
     and payload ->> 'class_name' = o.name
     and member_id in (select member_id from bookings where occurrence_id = p_occurrence_id);

  return n;
end $function$;

CREATE OR REPLACE FUNCTION public.sweep_flex_rescue(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r record; s studios%rowtype; st studio_settings%rowtype; v_tz text; v_fmt text;
  v_min int; v_booked int; v_n_more int; v_deadline timestamptz; v_send timestamptz;
  v_html text; v_txt text; v_day text; v_cutoff text; v_two int := 0; v_fin int := 0; v_key text;
  v_tpl2 text; v_tplf text;
begin
  for r in
    select b.id as booking_id, b.member_id, o.id as occ_id, o.studio_id, o.starts_at,
           coalesce(nullif(o.name, ''), ct.name) as class_name,
           coalesce(o.minimum_bookings, 0) as min_src,
           (b.payment_source = 'comp' and exists (
              select 1 from guest_passes gp
               where gp.guest_booking_id = b.id and gp.host_member_id is null)) as is_free_first
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
      join class_types ct on ct.id = o.class_type_id
     where b.status in ('booked','pending_payment')
       -- Decision 133: a coach's join booking is never asked to rescue a class.
       and not coalesce(b.is_join, false)
       and o.status = 'scheduled'
       and o.flex
       -- Decision 134 (a): a creator cannot move to the Book list, so no rescue.
       and o.creator_campaign_id is null
       and o.flex_reached_minimum_at is null
       and o.committed_at is null
       and o.starts_at > p_now
       and o.starts_at < p_now + interval '9 days'
  loop
    select * into s from studios where id = r.studio_id;
    select * into st from studio_settings where studio_id = r.studio_id;
    v_tz := s.timezone; v_fmt := coalesce(st.time_format, '24h');
    v_min := greatest(coalesce(nullif(r.min_src, 0),
                               coalesce(st.flex_min_bookings, 1)), 1);
    -- Decision 133: "{n} more to go" counts paying members only.
    v_booked := occurrence_seats_taken(r.occ_id)
                - (select count(*)::int from bookings jb
                    where jb.occurrence_id = r.occ_id and coalesce(jb.is_join, false)
                      and jb.status in ('booked','pending_payment'));
    v_n_more := greatest(v_min - v_booked, 1);
    v_day := to_char(r.starts_at at time zone v_tz, 'FMDay FMDD FMMonth');
    -- Decision 95(a): a free first class gets the free twin, same keys/payload.
    v_tpl2 := case when r.is_free_first then 'free_rescue_2days' else 'flex_rescue_2days' end;
    v_tplf := case when r.is_free_first then 'free_rescue_final' else 'flex_rescue_final' end;

    if (p_now at time zone v_tz)::date = (r.starts_at at time zone v_tz)::date - 2 then
      v_send := quiet_hours_shift(
        ((r.starts_at at time zone v_tz)::date - 2 + time '10:00') at time zone v_tz, v_tz);
      v_key := 'flex_rescue_2days:' || r.booking_id::text;
      if not exists (select 1 from notifications where dedupe_key = v_key) then
        select html, txt into v_html, v_txt from flex_rescue_block(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, v_tpl2,
          jsonb_build_object('class_name', r.class_name, 'day', v_day, 'n_more', v_n_more,
            'class_list_core', v_html, 'class_list_core_text', v_txt,
            'studio_name', s.name, 'occurrence_id', r.occ_id),
          v_key, greatest(v_send, p_now));
        v_two := v_two + 1;
      end if;
    end if;

    select deadline_at into v_deadline from flex_deadline_for_run(r.occ_id);
    if v_deadline is not null
       and p_now >= v_deadline - make_interval(hours => coalesce(st.flex_rescue_hours_before, 3))
       and p_now < r.starts_at then
      v_cutoff := to_char(v_deadline at time zone v_tz, 'FMDy FMDD FMMon, ') || fmt_clock(v_deadline, v_tz, v_fmt);
      v_key := 'flex_rescue_final:' || r.booking_id::text;
      if not exists (select 1 from notifications where dedupe_key = v_key) then
        select html, txt into v_html, v_txt from flex_rescue_block(r.booking_id);
        perform queue_notification(r.studio_id, r.member_id, v_tplf,
          jsonb_build_object('class_name', r.class_name, 'day', v_day, 'n_more', v_n_more,
            'cutoff_time', v_cutoff, 'class_list_core', v_html, 'class_list_core_text', v_txt,
            'studio_name', s.name, 'occurrence_id', r.occ_id),
          v_key, p_now);
        v_fin := v_fin + 1;
      end if;
    end if;
  end loop;
  return jsonb_build_object('two_day', v_two, 'final', v_fin);
end $function$;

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
    'creator_session_pending', 'creator_session_not_running']
$function$;

CREATE OR REPLACE FUNCTION public.push_enqueue_run(p_studio_id uuid, p_notification_id uuid, p_template text, p_member_id uuid, p_user_id uuid, p_payload jsonb, p_dedupe text, p_scheduled_for timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_user uuid;
begin
  if p_template is null or not (p_template = any (push_templates())) then
    return;
  end if;
  v_user := p_user_id;
  if v_user is null and p_member_id is not null then
    select m.user_id into v_user from members m
     where m.id = p_member_id and m.deleted_at is null;
  end if;
  if v_user is null then
    return;
  end if;
  if not exists (select 1 from device_tokens t
                  where t.user_id = v_user and t.studio_id = p_studio_id
                    and t.revoked_at is null) then
    return;
  end if;
  insert into push_outbox (studio_id, user_id, notification_id, template_key,
                           payload, dedupe_key, scheduled_for)
  values (p_studio_id, v_user, p_notification_id, p_template,
          jsonb_strip_nulls(jsonb_build_object(
            'manage_link',   p_payload ->> 'manage_link',
            'book_url',      p_payload ->> 'book_url',
            'reply_url',     p_payload ->> 'reply_url',
            'occurrence_id', p_payload ->> 'occurrence_id',
            'plan_name',     p_payload ->> 'plan_name',
            -- Decision 134 (a): a template may give its push its own sentence.
            'push_body',     p_payload ->> 'push_body')),
          coalesce(p_dedupe, 'push:' || coalesce(p_notification_id::text, gen_random_uuid()::text)) || ':push',
          coalesce(p_scheduled_for, now()))
  on conflict (dedupe_key) do nothing;
exception when others then
  raise warning 'push_enqueue_run: % (template %)', sqlerrm, p_template;
end $function$;

-- =============================================================================
-- 7. The two creator emails (default wording, and Reform's sign-off)
-- =============================================================================
insert into notification_templates (key, subject, text_body, html_body, note) values
('creator_session_pending', 'You''re booked for {time} on {date}',
'Hi {first_name},

You''re booked for {time} on {date}. We''re waiting for a few more creators to join and will confirm by {cutoff}.

Your creator page: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>You''re booked for {time} on {date}. We''re waiting for a few more creators to join and will confirm by {cutoff}.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (a). Sent instead of flex_booking_pending when a creator books a creator session under its minimum.'),
('creator_session_not_running', '{time} on {date} isn''t running',
'Hi {first_name},

Not enough creators joined {time} on {date}, so it will not run this time. Your free class is still yours, so pick another session.

Pick another session: {creator_url}

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Not enough creators joined {time} on {date}, so it will not run this time. Your free class is still yours, so pick another session.</p><p><a href="{creator_url}">Pick another session</a></p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 134 (a). Sent instead of flex_booking_not_confirmed when a creator session does not reach its minimum at the flex cut-off.')
on conflict (key) do nothing;

-- Reform's own sign-off (members sign off as RPC Studio).
insert into notification_templates_overrides (studio_id, key, subject, body, body_html, body_text)
select s.id, v.key, v.subject, v.body, v.html, v.body
  from studios s
 cross join (values
  ('creator_session_pending', 'You''re booked for {time} on {date}',
'Hi {first_name},

You''re booked for {time} on {date}. We''re waiting for a few more creators to join and will confirm by {cutoff}.

Your creator page: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>You''re booked for {time} on {date}. We''re waiting for a few more creators to join and will confirm by {cutoff}.</p><p><a href="{creator_url}">Your creator page</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>'),
  ('creator_session_not_running', '{time} on {date} isn''t running',
'Hi {first_name},

Not enough creators joined {time} on {date}, so it will not run this time. Your free class is still yours, so pick another session.

Pick another session: {creator_url}

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p><p>Not enough creators joined {time} on {date}, so it will not run this time. Your free class is still yours, so pick another session.</p><p><a href="{creator_url}">Pick another session</a></p><p>See you at the reformer!🎀</p><p>RPC Studio</p>')
 ) as v(key, subject, body, html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- =============================================================================
-- 8. Existing creator sessions (hosted): stamp the original tier, and make the
--    ones still to be decided flex with their campaign's minimum. One audit
--    row per class changed.
-- =============================================================================
update class_occurrences o
   set creator_tier_saved = jsonb_build_object('flex', o.flex, 'minimum_bookings', o.minimum_bookings,
                                               'guarantee_tier', o.guarantee_tier)
 where o.creator_campaign_id is not null and o.creator_tier_saved is null;

with changed as (
  update class_occurrences o
     set flex = true, guarantee_tier = 'flex'::guarantee_tier,
         minimum_bookings = coalesce(c.creator_min_bookings, 2),
         flex_reached_minimum_at = case
           when coalesce(occurrence_paid_count_run(o.id), 0) >= coalesce(c.creator_min_bookings, 2)
             then coalesce(o.flex_reached_minimum_at, now()) end,
         updated_at = now()
    from creator_campaigns c
   where c.id = o.creator_campaign_id
     and o.status = 'scheduled' and o.committed_at is null and o.starts_at > now()
  returning o.id, o.studio_id, o.creator_tier_saved, o.minimum_bookings)
insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, before, after)
select studio_id, null, 'occurrence.creator_session_flex', 'class_occurrences', id,
       creator_tier_saved,
       jsonb_build_object('flex', true, 'guarantee_tier', 'flex', 'minimum_bookings', minimum_bookings,
                          'by', 'migration 20260833970000, Decision 134 (a)')
  from changed;

-- =============================================================================
-- 9. Assertions: grants unchanged by the re-issues, no anon surface added,
--    every creator session still to come is flex
-- =============================================================================
do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb';
  if n <> 16 then raise exception 'anon surface is %, expected 16', n; end if;

  -- Internals stay closed to every client role.
  if has_function_privilege('authenticated', 'creator_campaign_validate_run(uuid, jsonb)', 'execute')
     or has_function_privilege('authenticated', 'set_occurrence_day_tier_run(uuid, text)', 'execute')
     or has_function_privilege('authenticated', 'queue_booking_notifications(uuid)', 'execute')
     or has_function_privilege('authenticated', 'queue_occurrence_cancelled(uuid, cancellation_cause)', 'execute')
     or has_function_privilege('authenticated', 'sweep_flex_rescue(timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'push_templates()', 'execute')
     or has_function_privilege('authenticated', 'push_enqueue_run(uuid, uuid, text, uuid, uuid, jsonb, text, timestamptz)', 'execute') then
    raise exception 'a Decision 134 (a) internal is reachable by a client role';
  end if;
  -- The staff and creator entry points keep their authenticated grant (each guards itself).
  if not (has_function_privilege('authenticated', 'set_creator_session(uuid, uuid)', 'execute')
      and has_function_privilege('authenticated', 'creator_session_state(uuid)', 'execute')
      and has_function_privilege('authenticated', 'creator_campaign_save(uuid, uuid, jsonb)', 'execute')
      and has_function_privilege('authenticated', 'creator_home(uuid)', 'execute')
      and has_function_privilege('authenticated', 'set_occurrence_always_runs(uuid, boolean)', 'execute')
      and has_function_privilege('authenticated', 'set_series_flex(uuid, boolean, integer)', 'execute')
      and has_function_privilege('authenticated', 'apply_flex_minimum_to_future(uuid, integer)', 'execute')
      and has_function_privilege('authenticated', 'run_cancelled_class_anyway(uuid)', 'execute')) then
    raise exception 'a Decision 134 (a) entry point lost its authenticated grant';
  end if;

  if exists (select 1 from class_occurrences o join creator_campaigns c on c.id = o.creator_campaign_id
              where o.status = 'scheduled' and o.committed_at is null and o.starts_at > now()
                and (not coalesce(o.flex, false) or o.guarantee_tier is distinct from 'flex'
                     or o.minimum_bookings is distinct from c.creator_min_bookings
                     or o.creator_tier_saved is null)) then
    raise exception 'a creator session still to come is not flex with its campaign minimum';
  end if;
  if not ('creator_session_pending' = any (push_templates()) and 'creator_session_not_running' = any (push_templates())) then
    raise exception 'the creator push templates are missing';
  end if;
end $$;
