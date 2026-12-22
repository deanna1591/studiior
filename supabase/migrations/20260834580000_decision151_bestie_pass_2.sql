-- =============================================================================
-- 446: Decision 151, build 2. Bestie Pass: the private student ID bucket, the
-- AI check, the staff list, "Student verified" and photo deletion.
-- creates: student_may_add_photo(text), student_verify_until_run(uuid, date), student_verified_run(uuid), student_tries_today_run(uuid), student_my_status(uuid), student_check_begin(uuid, text), student_check_finish(uuid, text, text, date, text, bigint, text), student_check_decide(uuid, boolean), student_checks_tidy(uuid), student_photos_cleared(uuid, text[]), student_checks_list(uuid), student_verified_members(uuid), student_checks_sweep(), tg_student_forget_deleted()
-- re-issues: ai_may_call_run(uuid, text)
-- =============================================================================
-- Nothing here is reachable by anon: anon still reaches exactly sixteen
-- functions. Every read of a Bestie setting is wrapped in coalesce. The one
-- re-issue is the newest definition with one line added ("Decision 151").
--
-- No photo is ever removed from storage by SQL (5 (f)). A file is deleted only
-- through a staff session and the Storage API, so its bytes go with its record.
-- The database only learns that it is gone (student_photos_cleared checks).

-- ---- 1. The private bucket ------------------------------------------------------
-- {studio_id}/{member_id}/{check_id}.jpg. 1 MB: the photo is shrunk on the phone
-- (5 (g)) and the server's request limit is 1 MB.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('student-ids', 'student-ids', false, 1048576, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- ---- 2. One row per try, and the three facts kept about a student ----------------
create table student_checks (
  id            uuid primary key default gen_random_uuid(),
  studio_id     uuid not null references studios(id) on delete cascade,
  member_id     uuid not null references members(id) on delete cascade,
  -- What the student typed, replaced by what the ID says on a pass.
  school        text,
  -- checking: begun, no answer yet. unsure: on the staff list. pass / fail: a
  -- result. expired: nobody decided in time, so the desk checks the ID.
  status        text not null default 'checking'
                check (status in ('checking', 'pass', 'unsure', 'fail', 'expired')),
  decided_via   text check (decided_via in ('ai', 'staff', 'sweep')),
  -- Why it went to staff: the AI was unsure, could not be reached, or the cap.
  staff_reason  text check (staff_reason in ('ai_unsure', 'ai_unavailable', 'ai_cap')),
  id_expires_on date,
  verified_until date,
  -- Set only while a photo sits in the bucket. Cleared when staff deleted it.
  photo_path    text,
  photo_at      timestamptz,
  decided_by    uuid,
  decided_at    timestamptz,
  created_at    timestamptz not null default now()
);
create index student_checks_member_idx on student_checks (member_id, created_at);
create index student_checks_studio_status_idx on student_checks (studio_id, status);
create unique index student_checks_photo_path_idx on student_checks (photo_path) where photo_path is not null;

create table member_students (
  member_id      uuid primary key references members(id) on delete cascade,
  studio_id      uuid not null references studios(id) on delete cascade,
  verified       boolean not null default false,
  school         text,
  verified_until date,
  updated_at     timestamptz not null default now()
);
create index member_students_studio_idx on member_students (studio_id);

alter table student_checks  enable row level security;
alter table member_students enable row level security;
revoke all on student_checks, member_students from public, anon, authenticated;
grant select on student_checks, member_students to authenticated;
grant all on student_checks, member_students to service_role;

-- Front desk and up read their studio's rows. Nobody writes from a client: every
-- write is a function below. A member reads their own state through
-- student_my_status, never the tables.
create policy student_checks_staff_read on student_checks for select to authenticated
  using (studio_id in (select auth_desk_studios()));
create policy member_students_staff_read on member_students for select to authenticated
  using (studio_id in (select auth_desk_studios()));

-- ---- 3. Bucket rules --------------------------------------------------------------
-- A member may add one file: the photo of a check they began themselves, still
-- unanswered, at exactly its own path. They cannot read, replace or delete it.
-- The rule is a function because a member cannot read student_checks, and a
-- policy's own query runs with the caller's rights. It answers yes or no about
-- the caller's own check and nothing else.
create function student_may_add_photo(p_name text)
returns boolean language sql stable security definer set search_path to 'public' as $$
  select coalesce(exists (
    select 1 from student_checks c
      join members m on m.id = c.member_id
     where m.user_id = auth.uid()
       and c.status = 'checking'
       and c.photo_path is null
       and p_name = c.studio_id::text || '/' || c.member_id::text || '/' || c.id::text || '.jpg'), false);
$$;

create policy "a student adds the photo of their own check"
  on storage.objects for insert to authenticated
  with check (bucket_id = 'student-ids' and student_may_add_photo(name));

-- Owner, manager and front desk of that studio view and delete. Nobody else.
create policy "front desk and up view student ID photos"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'student-ids'
    and exists (select 1 from auth_desk_studios() s where s::text = (storage.foldername(name))[1])
  );
create policy "front desk and up delete student ID photos"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'student-ids'
    and exists (select 1 from auth_desk_studios() s where s::text = (storage.foldername(name))[1])
  );

-- ---- 4. The AI feature, on the model the image features use ------------------------
insert into ai_features (feature, label, model, max_tokens, effort, timeout_ms)
select 'student_id', 'Student ID check', f.model, 300, null, 30000
  from ai_features f where f.feature = 'post_edit'
on conflict (feature) do nothing;

-- ---- 5. Who may start the AI call ---------------------------------------------------
-- Decision 151, 3 (m): a member may start only their own check. The one added
-- line lets a member reach 'student_id' while they hold a check begun in the
-- last ten minutes, and never more calls than the studio has checks today, so
-- the three tries a day bound what one person can spend of the cap.
CREATE OR REPLACE FUNCTION public.ai_may_call_run(p_studio_id uuid, p_feature text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(case p_feature
    when 'brand_kit'       then is_manager_up(p_studio_id)
    when 'action_draft'    then is_manager_up(p_studio_id)  -- Decision 149 (3)
    when 'post_edit'       then is_desk_up(p_studio_id)
    when 'retention_draft' then retention_can_act(p_studio_id)
    -- Decision 151, 3 (m): a member, for their own check only.
    when 'student_id'      then exists (
           select 1 from student_checks c join members m on m.id = c.member_id
            where c.studio_id = p_studio_id and m.user_id = auth.uid()
              and c.status = 'checking' and c.created_at > now() - interval '10 minutes')
       and (select count(*) from ai_usage_log l
             where l.studio_id = p_studio_id and l.feature = 'student_id'
               and l.created_at > now() - interval '1 day')
           <= (select count(*) from student_checks c
                where c.studio_id = p_studio_id and c.created_at > now() - interval '1 day')
    else false end, false)
$function$;

-- ---- 6. Helpers --------------------------------------------------------------------
-- 3 (l): the studio date, or the ID's own expiry when that is earlier.
create function student_verify_until_run(p_studio_id uuid, p_id_expires date)
returns date language sql stable security definer set search_path to 'public' as $$
  select least(
    coalesce((select ss.bestie_verify_until from studio_settings ss where ss.studio_id = p_studio_id),
             date '2027-07-31'),
    coalesce(p_id_expires, date '9999-12-31'));
$$;

create function student_verified_run(p_member_id uuid)
returns boolean language sql stable security definer set search_path to 'public' as $$
  select coalesce((
    select coalesce(ms.verified, false) and ms.verified_until is not null
           and ms.verified_until >= studio_today(ms.studio_id)
      from member_students ms where ms.member_id = p_member_id), false);
$$;

-- Tries begun on the studio's own day.
create function student_tries_today_run(p_member_id uuid)
returns integer language sql stable security definer set search_path to 'public' as $$
  select count(*)::int
    from student_checks c
    join studios s on s.id = c.studio_id
   where c.member_id = p_member_id
     and (c.created_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date;
$$;

-- ---- 7. The member's own state ---------------------------------------------------
create function student_my_status(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare
  v_member   uuid;
  v_on       boolean;
  v_verified boolean;
  v_waiting  boolean;
  v_tries    int;
  v_rejected boolean;
  v_last     text;
  ms         member_students%rowtype;
begin
  select m.id into v_member from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null
   order by m.created_at, m.id limit 1;
  if v_member is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  select coalesce(ss.bestie_enabled, false) into v_on from studio_settings ss where ss.studio_id = p_studio_id;
  v_on := coalesce(v_on, false);
  v_verified := student_verified_run(v_member);
  select * into ms from member_students where member_id = v_member;
  v_waiting := exists (select 1 from student_checks c where c.member_id = v_member and c.status = 'unsure');
  v_tries := student_tries_today_run(v_member);
  -- 5 (c): rejected by staff today, so the next upload is tomorrow.
  v_rejected := exists (
    select 1 from student_checks c join studios s on s.id = c.studio_id
     where c.member_id = v_member and c.status = 'fail' and c.decided_via = 'staff'
       and (c.decided_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date);
  select c.status into v_last from student_checks c
   where c.member_id = v_member and c.status <> 'checking'
   order by c.created_at desc, c.id desc limit 1;
  return jsonb_build_object(
    'on', v_on,
    'verified', v_verified,
    'verified_until', case when v_verified then ms.verified_until end,
    'school', case when v_verified then ms.school end,
    'waiting', v_waiting,
    'tries_left', greatest(3 - v_tries, 0),
    'rejected_today', v_rejected,
    'last', v_last,
    -- 1 (e): they can book right away after uploading. True once any photo has
    -- been answered since the last verification ran out.
    'uploaded', exists (
       select 1 from student_checks c
        where c.member_id = v_member and c.status <> 'checking'
          and c.created_at::date > coalesce(ms.verified_until, date '1900-01-01')),
    'can_upload', v_on and not v_verified and not v_waiting and not v_rejected and v_tries < 3);
end $$;

-- ---- 8. Begin a check ----------------------------------------------------------------
-- The member's own session. Counts one of the three tries. Returns where the
-- photo would go if staff must see it, and the account name the AI compares.
create function student_check_begin(p_studio_id uuid, p_school text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  m        members%rowtype;
  v_school text := nullif(btrim(coalesce(p_school, '')), '');
  v_id     uuid;
begin
  select * into m from members mm
   where mm.studio_id = p_studio_id and mm.user_id = auth.uid() and mm.deleted_at is null
   order by mm.created_at, mm.id limit 1;
  if m.id is null then
    raise exception 'you are not a member of that studio' using errcode = 'PT403';
  end if;
  if not coalesce((select ss.bestie_enabled from studio_settings ss where ss.studio_id = p_studio_id), false) then
    raise exception 'Student ID checks are not open right now.' using errcode = 'PT409';
  end if;
  if v_school is null or length(v_school) < 2 or length(v_school) > 120 then
    raise exception 'Please enter your school.' using errcode = 'PT409';
  end if;
  -- One member at a time, so two taps cannot both pass the three-a-day count.
  perform pg_advisory_xact_lock(hashtextextended('student_check:' || m.id::text, 0));
  if student_verified_run(m.id) then
    raise exception 'You are already verified as a student.' using errcode = 'PT409';
  end if;
  if exists (select 1 from student_checks c where c.member_id = m.id and c.status = 'unsure') then
    raise exception 'Our team is already looking at your ID.' using errcode = 'PT409';
  end if;
  if exists (
    select 1 from student_checks c join studios s on s.id = c.studio_id
     where c.member_id = m.id and c.status = 'fail' and c.decided_via = 'staff'
       and (c.decided_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date) then
    raise exception 'Please try again tomorrow, or bring your student ID to class.' using errcode = 'PT409';
  end if;
  if student_tries_today_run(m.id) >= 3 then
    raise exception 'Please bring your student ID to class and we will check it at the desk.'
      using errcode = 'PT409', detail = 'tries';
  end if;
  insert into student_checks (studio_id, member_id, school)
  values (p_studio_id, m.id, v_school) returning id into v_id;
  return jsonb_build_object(
    'id', v_id,
    'path', p_studio_id::text || '/' || m.id::text || '/' || v_id::text || '.jpg',
    'name', btrim(coalesce(m.first_name, '') || ' ' || coalesce(m.last_name, '')),
    'tries_left', greatest(3 - student_tries_today_run(m.id), 0));
end $$;

-- ---- 9. Save the answer ----------------------------------------------------------
-- Called by the server with the member's own session, so the answer is signed
-- with the studio's dispatch key (Decision 128), which only the server and the
-- database can make. A pass or a fail without a good signature is not believed:
-- it becomes "unsure" and goes to the staff list. So a member calling this
-- themselves can at most ask a person to look at their own photo.
create function student_check_finish(
  p_id uuid, p_result text, p_school text, p_expires date, p_reason text, p_ts bigint, p_sig text)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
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
           school = coalesce(v_school, school), id_expires_on = p_expires, verified_until = v_until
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
           staff_reason = case when v_reason in ('ai_unsure', 'ai_unavailable', 'ai_cap') then v_reason else 'ai_unsure' end
     where id = c.id;
    return jsonb_build_object('result', 'unsure');
  end if;
  update student_checks set status = 'expired', decided_via = 'sweep', decided_at = now() where id = c.id;
  return jsonb_build_object('result', 'desk');
end $$;

-- ---- 10. Staff: approve or reject, one tap ---------------------------------------
create function student_check_decide(p_id uuid, p_approve boolean)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  c       student_checks%rowtype;
  v_until date;
begin
  select * into c from student_checks where id = p_id for update;
  if c.id is null then
    raise exception 'no such check' using errcode = 'PT404';
  end if;
  if not coalesce(is_desk_up(c.studio_id), false) then
    raise exception 'front desk, managers and owners only' using errcode = 'PT403';
  end if;
  if c.status <> 'unsure' then
    raise exception 'That ID has already been decided.' using errcode = 'PT409';
  end if;

  if coalesce(p_approve, false) then
    v_until := student_verify_until_run(c.studio_id, null);
    update student_checks
       set status = 'pass', decided_via = 'staff', decided_by = auth.uid(), decided_at = now(),
           verified_until = v_until
     where id = c.id;
    insert into member_students as ms (member_id, studio_id, verified, school, verified_until)
    values (c.member_id, c.studio_id, true, c.school, v_until)
    on conflict (member_id) do update
      set verified = true, school = excluded.school, verified_until = excluded.verified_until,
          studio_id = excluded.studio_id, updated_at = now();
    perform queue_notification(c.studio_id, c.member_id, 'student_id_approved',
      jsonb_build_object('verified_until', to_char(v_until, 'FMDD FMMonth YYYY')),
      'student_id_approved:' || c.id::text);
  else
    update student_checks
       set status = 'fail', decided_via = 'staff', decided_by = auth.uid(), decided_at = now()
     where id = c.id;
    perform queue_notification(c.studio_id, c.member_id, 'student_id_rejected', '{}'::jsonb,
      'student_id_rejected:' || c.id::text);
  end if;

  insert into audit_logs (studio_id, actor_user_id, action, entity_table, entity_id, after)
  values (c.studio_id, auth.uid(),
          case when coalesce(p_approve, false) then 'student_id.approved' else 'student_id.rejected' end,
          'student_checks', c.id, jsonb_build_object('member_id', c.member_id));
  -- The photo is deleted by the caller's own session, then confirmed gone.
  return jsonb_build_object('ok', true, 'approved', coalesce(p_approve, false), 'photo_path', c.photo_path);
end $$;

-- ---- 11. Staff: what must be deleted now -------------------------------------------
-- Run whenever staff open the list. Anything unsure for 7 days stops waiting
-- (the desk checks that ID), and every photo that no longer has a reason to
-- exist is returned so the caller's session deletes it from storage.
create function student_checks_tidy(p_studio_id uuid)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'front desk, managers and owners only' using errcode = 'PT403';
  end if;
  update student_checks
     set status = 'expired', decided_via = 'sweep', decided_at = now()
   where studio_id = p_studio_id and status = 'unsure'
     and coalesce(photo_at, created_at) < now() - interval '7 days';
  return coalesce((
    select jsonb_agg(c.photo_path order by c.created_at, c.id)
      from student_checks c
     where c.studio_id = p_studio_id and c.photo_path is not null and c.status <> 'unsure'), '[]'::jsonb);
end $$;

-- The caller says which photos it deleted. Only one that is really gone from
-- storage is forgotten, so a path is never lost while its bytes remain.
create function student_photos_cleared(p_studio_id uuid, p_paths text[])
returns integer language plpgsql security definer set search_path to 'public' as $$
declare n int;
begin
  if not coalesce(is_desk_up(p_studio_id), false) then
    raise exception 'front desk, managers and owners only' using errcode = 'PT403';
  end if;
  update student_checks c
     set photo_path = null, photo_at = null
   where c.studio_id = p_studio_id
     and c.photo_path = any (coalesce(p_paths, array[]::text[]))
     and c.status <> 'unsure'
     and not exists (select 1 from storage.objects o
                      where o.bucket_id = 'student-ids' and o.name = c.photo_path);
  get diagnostics n = row_count;
  return n;
end $$;

-- The list: IDs waiting for a person, oldest first, and how many photos are
-- still waiting to be deleted.
create function student_checks_list(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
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
               'photo_path', c.photo_path, 'uploaded_at', coalesce(c.photo_at, c.created_at))
             order by coalesce(c.photo_at, c.created_at), c.id)
        from student_checks c join members m on m.id = c.member_id
       where c.studio_id = p_studio_id and c.status = 'unsure'), '[]'::jsonb),
    'to_delete', (select count(*) from student_checks c
                   where c.studio_id = p_studio_id and c.photo_path is not null and c.status <> 'unsure'),
    'on', coalesce((select ss.bestie_enabled from studio_settings ss where ss.studio_id = p_studio_id), false));
end $$;

-- For the class list: which of this class's members are verified students. A
-- coach reads none, the same as the Bestie badge itself.
create function student_verified_members(p_occurrence_id uuid)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select coalesce((
    select jsonb_agg(distinct b.member_id)
      from bookings b
      join class_occurrences o on o.id = b.occurrence_id
     where b.occurrence_id = p_occurrence_id
       and coalesce(is_desk_up(o.studio_id), false)
       and student_verified_run(b.member_id)), '[]'::jsonb);
$$;

-- ---- 12. The nightly sweep (3 (n), 5 (f)) --------------------------------------------
-- It marks, and deletes nothing: a check unsure for 7 days, or begun and never
-- answered for a day, becomes "expired", so the class list reads "Check ID at
-- desk". The photo itself goes when staff next open the list.
create function student_checks_sweep()
returns integer language plpgsql security definer set search_path to 'public' as $$
declare n int; n2 int;
begin
  if not is_service_context() then
    raise exception 'service only' using errcode = 'PT403';
  end if;
  update student_checks
     set status = 'expired', decided_via = 'sweep', decided_at = now()
   where status = 'unsure' and coalesce(photo_at, created_at) < now() - interval '7 days';
  get diagnostics n = row_count;
  update student_checks
     set status = 'expired', decided_via = 'sweep', decided_at = now()
   where status = 'checking' and created_at < now() - interval '1 day';
  get diagnostics n2 = row_count;
  return n + n2;
end $$;

-- ---- 13. A deleted account keeps no student facts --------------------------------------
create function tg_student_forget_deleted()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if new.deleted_at is not null and old.deleted_at is null then
    delete from member_students where member_id = new.id;
    -- The row stays only so a photo still in the bucket is found and deleted.
    update student_checks
       set school = null,
           status = case when status in ('checking', 'unsure') then 'expired' else status end,
           decided_via = case when status in ('checking', 'unsure') then 'sweep' else decided_via end
     where member_id = new.id;
  end if;
  return new;
end $$;
create trigger members_student_forget_deleted
  after update of deleted_at on members
  for each row execute function tg_student_forget_deleted();

-- ---- 14. Emails: only after a person decides ---------------------------------------
insert into notification_templates (key, subject, text_body, html_body, note) values
('student_id_approved', 'You''re verified as a student, {first_name}',
'Hi {first_name},

Good news. We have checked your student ID and you are verified as a student until {verified_until}. You will not be asked again until then.

Your ID photo has been deleted.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Good news. We have checked your student ID and you are verified as a student until {verified_until}. You will not be asked again until then.</p><p>Your ID photo has been deleted.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 2. To a student when staff approve their ID from the staff list.'),
('student_id_rejected', 'Please bring your student ID to class, {first_name}',
'Hi {first_name},

Thank you for sending your student ID. We could not confirm it from the photo, so please bring the ID itself to class and we will check it at the front desk. Your seat is not affected.

Your ID photo has been deleted. You are welcome to upload a new one tomorrow.

See you soon!

{studio_name}',
'<p>Hi {first_name},</p><p>Thank you for sending your student ID. We could not confirm it from the photo, so please bring the ID itself to class and we will check it at the front desk. Your seat is not affected.</p><p>Your ID photo has been deleted. You are welcome to upload a new one tomorrow.</p><p>See you soon!</p><p>{studio_name}</p>',
'Decision 151, build 2. To a student when staff reject their ID from the staff list.')
on conflict (key) do nothing;

insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html)
select s.id, v.key, v.subject, v.body, v.body, v.body_html
  from studios s
 cross join (values
  ('student_id_approved', 'You''re verified as a student, {first_name}!',
'Hi {first_name},

Good news! We have checked your student ID and you are verified as a student until {verified_until}. You will not be asked again until then.

Your ID photo has been deleted.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Good news! We have checked your student ID and you are verified as a student until {verified_until}. You will not be asked again until then.</p>
<p>Your ID photo has been deleted.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>'),
  ('student_id_rejected', 'Please bring your student ID to class, {first_name}',
'Hi {first_name},

Thank you for sending your student ID! We could not confirm it from the photo, so please bring the ID itself to class and we will check it at the front desk. Your seat is not affected.

Your ID photo has been deleted. You are welcome to upload a new one tomorrow.

See you at the reformer!🎀

RPC Studio',
'<p>Hi {first_name},</p>
<p>Thank you for sending your student ID! We could not confirm it from the photo, so please bring the ID itself to class and we will check it at the front desk. Your seat is not affected.</p>
<p>Your ID photo has been deleted. You are welcome to upload a new one tomorrow.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>')
 ) v(key, subject, body, body_html)
 where s.slug = 'reformcollective'
on conflict (studio_id, key) do nothing;

-- ---- 15. The nightly job: 20:42 UTC (04:42 in Manila), a minute with only two other starts ----
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('studiior-student-checks', '42 20 * * *', 'select student_checks_sweep()');
  end if;
end $$;

-- ---- 16. Grants, by OID. Nothing here is reachable by anon. --------------------------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('student_verify_until_run', 'student_verified_run', 'student_tries_today_run',
                                'student_checks_sweep', 'tg_student_forget_deleted',
                                'student_my_status', 'student_check_begin', 'student_check_finish',
                                'student_check_decide', 'student_checks_tidy', 'student_photos_cleared',
                                'student_checks_list', 'student_verified_members', 'student_may_add_photo')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('student_my_status', 'student_check_begin', 'student_check_finish',
                     'student_check_decide', 'student_checks_tidy', 'student_photos_cleared',
                     'student_checks_list', 'student_verified_members', 'student_may_add_photo') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 14 then raise exception 'expected 14 student functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and (p.proname like 'student%' or p.proname = 'ai_may_call_run')
              and (has_function_privilege('anon', p.oid, 'execute')
                   or (p.proname = 'ai_may_call_run' and has_function_privilege('authenticated', p.oid, 'execute')))) then
    raise exception 'a student function is reachable by anon, or ai_may_call_run by a client';
  end if;
  if exists (select 1 from studio_settings where coalesce(bestie_enabled, false)) then
    raise exception 'Bestie Pass must be off for every studio after this migration';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
