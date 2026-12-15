-- Decision 145 (a): a staff or coach record alone does not waive the free first
-- class reservation fee; only an active complimentary plan does.
-- re-issues: reservation_fee_exempt_run(uuid)

CREATE OR REPLACE FUNCTION public.reservation_fee_exempt_run(p_member_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from members m
      join studios s on s.id = m.studio_id
      join memberships ms on ms.member_id = m.id and ms.studio_id = m.studio_id
      join membership_plans mp on mp.id = ms.plan_id
     where m.id = p_member_id and coalesce(ms.complimentary, false)
       and ms.status in ('active', 'trialing')
       and (ms.expires_on is null or ms.expires_on >= (now() at time zone s.timezone)::date)
       and mp.restrictions ->> 'creator_campaign_id' is null
       and not exists (select 1 from creator_campaigns c where c.tryout_plan_id = mp.id));
$function$;

-- Grants, exactly as before: internal, service role only.
revoke execute on function reservation_fee_exempt_run(uuid) from public, anon, authenticated;
grant  execute on function reservation_fee_exempt_run(uuid) to service_role;

do $$
begin
  if has_function_privilege('anon', 'reservation_fee_exempt_run(uuid)', 'execute')
     or has_function_privilege('authenticated', 'reservation_fee_exempt_run(uuid)', 'execute') then
    raise exception 'Decision 145 (a): the function is open to a role it should not be';
  end if;
end $$;
