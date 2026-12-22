-- creates: tg_student_school_chosen(), student_schools(uuid), bestie_top_schools(uuid, date, date)
-- re-issues: student_check_finish(uuid, text, text, date, text, bigint, text), student_checks_list(uuid), tg_student_forget_deleted()
-- =============================================================================
-- Decision 151, build 5: the school list (8 (a) to 8 (f)).
--
-- One new setting, two new columns on a check, one small trigger, two new
-- functions. The three re-issues are student ID check functions only, each the
-- newest definition with the marked lines added ("Decision 151, 8"). Nothing is
-- added to anon (still exactly sixteen). bestie_sales_stats is not touched.
-- The Bestie Pass switch is not read or changed here: a studio that has it on
-- keeps it on. The new setting is read in coalesce, so a studio with no list
-- behaves exactly as before.
-- =============================================================================

-- ---- 1. The setting (8 (a)) ----------------------------------------------------------
-- One school per entry, in the order entered. Null and empty mean "no list".
alter table studio_settings add column bestie_schools text[]
  check (bestie_schools is null or cardinality(bestie_schools) <= 300);

-- ---- 2. What the student chose, and what the ID says (8 (c), 8 (e)) -------------------
-- school stays exactly as it was: what the student gave, replaced by what the
-- ID says on a pass. school_chosen keeps the student's own choice through that.
-- school_read is what the AI read, kept so staff can compare the two.
alter table student_checks add column school_chosen text, add column school_read text;

create function tg_student_school_chosen() returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.school_chosen is null then
    new.school_chosen := new.school;
  end if;
  return new;
end;
$$;

create trigger student_checks_school_chosen
  before insert on student_checks
  for each row execute function tg_student_school_chosen();

-- ---- 3. The list, for the Student ID step (8 (b)) --------------------------------------
-- A member or staff of that studio reads the list. Anyone else gets an empty
-- list, never an error, so the step falls back to the text box.
create function student_schools(p_studio_id uuid)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select case
    when exists (select 1 from members m
                  where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null)
      or coalesce(is_desk_up(p_studio_id), false)
    then coalesce((select to_jsonb(coalesce(ss.bestie_schools, array[]::text[]))
                     from studio_settings ss where ss.studio_id = p_studio_id), '[]'::jsonb)
    else '[]'::jsonb end;
$$;

-- ---- 4. Save the answer: also keep what the ID says (8 (e)) ----------------------------
CREATE OR REPLACE FUNCTION public.student_check_finish(p_id uuid, p_result text, p_school text, p_expires date, p_reason text, p_ts bigint, p_sig text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c         student_checks%rowtype;
  v_key     text;
  v_body    text;
  v_signed  boolean := false;
  v_result  text := p_result;
  v_reason  text := p_reason;
  v_school  text := nullif(btrim(left(coalesce(p_school, ''), 120)), '');
  v_until   date;
  v_path    text;
  v_has     boolean;
begin
  select * into c from student_checks where id = p_id for update;
  if c.id is null
     or not exists (select 1 from members m where m.id = c.member_id and m.user_id = auth.uid()) then
    raise exception 'that check is not yours' using errcode = 'PT403';
  end if;
  if c.status <> 'checking' then
    raise exception 'That check already has an answer.' using errcode = 'PT409';
  end if;

  v_key := push_dispatch_key(c.studio_id);
  v_body := p_id::text || '|' || coalesce(p_result, '') || '|' || coalesce(p_school, '') || '|'
            || coalesce(p_expires::text, '');
  if v_key is not null and p_sig is not null and p_ts is not null
     and abs(extract(epoch from now())::bigint - p_ts) <= 120 then
    v_signed := (push_sign(v_key, p_ts, v_body) = lower(p_sig));
  end if;
  -- 5 (h): anything other than a clean, signed pass or fail becomes unsure.
  if not coalesce(v_signed, false) or v_result is null or v_result not in ('pass', 'unsure', 'fail') then
    v_result := 'unsure';
    v_school := null;
    v_reason := case when coalesce(v_signed, false) then coalesce(v_reason, 'ai_unsure') else 'ai_unavailable' end;
  end if;
  -- An ID that has already expired is not a pass.
  if v_result = 'pass' and p_expires is not null and p_expires < studio_today(c.studio_id) then
    v_result := 'fail';
  end if;

  if v_result = 'pass' then
    v_until := student_verify_until_run(c.studio_id, p_expires);
    update student_checks
       set status = 'pass', decided_via = 'ai', decided_at = now(),
           school = coalesce(v_school, school), id_expires_on = p_expires, verified_until = v_until,
           school_read = v_school  -- Decision 151, 8 (e): what the ID says
     where id = c.id;
    insert into member_students as ms (member_id, studio_id, verified, school, verified_until)
    values (c.member_id, c.studio_id, true, coalesce(v_school, c.school), v_until)
    on conflict (member_id) do update
      set verified = true, school = excluded.school, verified_until = excluded.verified_until,
          studio_id = excluded.studio_id, updated_at = now();
    return jsonb_build_object('result', 'pass', 'verified_until', v_until);
  elsif v_result = 'fail' then
    update student_checks set status = 'fail', decided_via = 'ai', decided_at = now() where id = c.id;
    return jsonb_build_object('result', 'fail',
                              'tries_left', greatest(3 - student_tries_today_run(c.member_id), 0));
  end if;

  -- Unsure: a person looks, so there must be a photo to look at.
  v_path := c.studio_id::text || '/' || c.member_id::text || '/' || c.id::text || '.jpg';
  v_has := exists (select 1 from storage.objects o where o.bucket_id = 'student-ids' and o.name = v_path);
  if v_has then
    update student_checks
       set status = 'unsure', photo_path = v_path, photo_at = now(),
           school_read = v_school,  -- Decision 151, 8 (e): what the ID says
           staff_reason = case when v_reason in ('ai_unsure', 'ai_unavailable', 'ai_cap') then v_reason else 'ai_unsure' end
     where id = c.id;
    return jsonb_build_object('result', 'unsure');
  end if;
  update student_checks set status = 'expired', decided_via = 'sweep', decided_at = now() where id = c.id;
  return jsonb_build_object('result', 'desk');
end $function$;

-- ---- 5. The staff list: also return what the ID says (8 (e)) ---------------------------
CREATE OR REPLACE FUNCTION public.student_checks_list(p_studio_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'front desk, managers and owners only' using errcode = 'PT403';
  end if;
  return jsonb_build_object(
    'waiting', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id, 'member_id', c.member_id,
               'name', btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')),
               'school', c.school, 'reason', c.staff_reason,
               'school_read', c.school_read,  -- Decision 151, 8 (e)
               'photo_path', c.photo_path, 'uploaded_at', coalesce(c.photo_at, c.created_at))
             order by coalesce(c.photo_at, c.created_at), c.id)
        from student_checks c join members m on m.id = c.member_id
       where c.studio_id = p_studio_id and c.status = 'unsure'), '[]'::jsonb),
    'to_delete', (select count(*) from student_checks c
                   where c.studio_id = p_studio_id and c.photo_path is not null and c.status <> 'unsure'),
    'on', coalesce((select ss.bestie_enabled from studio_settings ss where ss.studio_id = p_studio_id), false));
end $function$;

-- ---- 6. A deleted account: forget the two new columns too (8 (e)) ----------------------
CREATE OR REPLACE FUNCTION public.tg_student_forget_deleted()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.deleted_at is not null and old.deleted_at is null then
    delete from member_students where member_id = new.id;
    -- The row stays only so a photo still in the bucket is found and deleted.
    update student_checks
       set school = null,
           school_chosen = null, school_read = null,  -- Decision 151, 8 (e)
           status = case when status in ('checking', 'unsure') then 'expired' else status end,
           decided_via = case when status in ('checking', 'unsure') then 'sweep' else decided_via end
     where member_id = new.id;
  end if;
  return new;
end $function$;

-- ---- 7. Top schools, for the Sales card (8 (f)) ----------------------------------------
-- Owners and managers. The same groups and the same seated students as
-- bestie_sales_stats, for the same period. Up to 5, most students first, then
-- by name. Two spellings that differ only in capitals are one school, shown
-- in the spelling that sorts first. A student with no school is left out.
create function bestie_top_schools(p_studio_id uuid, p_from date default null, p_to date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare v_tz text; v_first timestamptz; v jsonb;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers see Bestie Pass results' using errcode = 'PT403';
  end if;
  select st.timezone into v_tz from studios st where st.id = p_studio_id;
  select ss.bestie_first_enabled_at into v_first from studio_settings ss where ss.studio_id = p_studio_id;
  if v_first is null then
    return '[]'::jsonb;
  end if;

  with g as (
    select bg.id
      from bestie_groups bg
     where bg.studio_id = p_studio_id
       and bg.status = 'paid'
       and bg.paid_at is not null
       and (p_from is null or (bg.paid_at at time zone v_tz)::date >= p_from)
       and (p_to   is null or (bg.paid_at at time zone v_tz)::date <= p_to)
  ),
  seated as (
    select distinct s.member_id
      from g join bestie_seats s on s.group_id = g.id
     where s.booking_id is not null and s.member_id is not null
  ),
  named as (
    select sd.member_id,
           nullif(btrim(coalesce(
             (select c.school_chosen from student_checks c
               where c.member_id = sd.member_id and c.studio_id = p_studio_id
                 and nullif(btrim(c.school_chosen), '') is not null
               order by c.created_at desc, c.id desc limit 1),
             (select ms.school from member_students ms where ms.member_id = sd.member_id),
             '')), '') as school
      from seated sd
  ),
  tally as (
    select lower(n.school) as k, min(n.school collate "C") as school, count(*) as students
      from named n where n.school is not null
     group by lower(n.school)
     order by count(*) desc, lower(n.school)
     limit 5
  )
  select coalesce(jsonb_agg(jsonb_build_object('school', t.school, 'students', t.students)
                            order by t.students desc, t.k), '[]'::jsonb)
    into v from tally t;
  return v;
end;
$$;

-- ---- 8. Grants, by OID, re-applied exactly. Nothing here is reachable by anon. ---------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('tg_student_school_chosen', 'student_schools', 'bestie_top_schools',
                                'student_check_finish', 'student_checks_list', 'tg_student_forget_deleted')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('student_schools', 'bestie_top_schools', 'student_check_finish', 'student_checks_list') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 6 then raise exception 'expected 6 functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and (p.proname like '%bestie%' or p.proname like '%student%')
              and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Bestie or student function is reachable by anon';
  end if;
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('tg_student_school_chosen', 'tg_student_forget_deleted')
              and has_function_privilege('authenticated', p.oid, 'execute')) then
    raise exception 'a trigger function is reachable by a client';
  end if;
  if exists (select 1 from studio_settings where coalesce(cardinality(bestie_schools), 0) > 0) then
    raise exception 'the school list must be empty for every studio after this migration';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
