-- creates: wrapped_eligible_members(uuid)
-- =============================================================================
-- Decision 152, build 2 of 8: Wrapped, the member page and the staff preview.
--
-- Adds one function and nothing else. No existing function is re-issued, no
-- table, column, policy, trigger, job, template or setting is added or changed.
-- The new function is the picker list behind the staff preview page: an owner
-- or manager reads who is eligible in one of their own seasons, whatever the
-- season's status. Anyone else is refused the same way whether or not the
-- season exists. Nothing is added to anon (still exactly sixteen).
-- =============================================================================

-- ---- 1. The picker list ----------------------------------------------------------
-- One entry per eligible member (Decision 152 (3)): never a test account, never
-- a staff login. Most classes first, then the earlier Day One, then the id.
create function wrapped_eligible_members(p_season_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager previews Wrapped' using errcode = 'PT403';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'member_id', r.member_id, 'first_name', r.first_name, 'last_name', r.last_name,
             'classes', r.classes, 'version', r.version)
           order by r.classes desc, r.day_one_number, r.member_id)
      from wrapped_member_rows_run(v_studio, p_season_id, now()) r), '[]'::jsonb);
end $$;

-- ---- 2. Grants, by OID. Nothing here is reachable by anon. -------------------------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname = 'wrapped_eligible_members'
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to authenticated, service_role', f.sig);
    n := n + 1;
  end loop;
  if n <> 1 then raise exception 'expected 1 function, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 4 then raise exception 'signed-in people should reach exactly four Wrapped functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
