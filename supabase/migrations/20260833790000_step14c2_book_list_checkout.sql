-- creates: member_coverage_window(uuid, timestamptz, timestamptz)
--
-- Step 14c2 — Decision 88 (f): Book from the class list goes to checkout.
--
-- The Book list needs, for every class it shows, the same "is this member
-- covered" answer the class page gets from member_covers_occurrence, plus
-- whether the member is already at max_unpaid_bookings (members cannot read
-- studio_settings). One call for the whole loaded window, in the Book page's
-- existing data wave, never one call per row.
--
-- Coverage is decided by calling member_covers_occurrence itself for each
-- class, so the list and the class page cannot disagree. The unpaid-cap test
-- is book_class's own pay_first predicate (a live drop_in, booked or
-- pending_payment, with no settling payment), read the same way.
--
-- Member-guarded (the caller's own member row at this studio, PT403 otherwise).
-- Authenticated and service only; anon stays EXACTLY FIFTEEN.

create or replace function member_coverage_window(
  p_studio_id uuid, p_from timestamptz, p_to timestamptz)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_member    uuid;
  v_cap       int;
  v_unpaid    int;
  v_uncovered uuid[] := '{}';
  r           record;
begin
  select id into v_member from members
   where user_id = auth.uid() and studio_id = p_studio_id and deleted_at is null;
  if v_member is null then
    raise exception 'not a member of that studio' using errcode = 'PT403';
  end if;

  -- Bounded: the Book page loads at most 120 days.
  if p_from is null or p_to is null or p_to <= p_from
     or p_to - p_from > interval '125 days' then
    raise exception 'bad range' using errcode = 'PT400';
  end if;

  for r in
    select o.id from class_occurrences o
     where o.studio_id = p_studio_id
       and o.status = 'scheduled'
       and not coalesce(o.hidden_from_members, false)
       and o.starts_at >= p_from and o.starts_at < p_to
  loop
    if not member_covers_occurrence(r.id) then
      v_uncovered := v_uncovered || r.id;
    end if;
  end loop;

  select max_unpaid_bookings into v_cap
    from studio_settings where studio_id = p_studio_id;

  if v_cap is not null then
    select count(*) into v_unpaid
      from bookings b
     where b.member_id = v_member and b.studio_id = p_studio_id
       and b.payment_source = 'drop_in'
       and b.status in ('booked', 'pending_payment')
       and not exists (select 1 from payments p
                        where p.booking_id = b.id
                          and p.status in ('succeeded', 'partially_refunded'));
  end if;

  return jsonb_build_object(
    'uncovered', to_jsonb(v_uncovered),
    'at_unpaid_cap', coalesce(v_cap is not null and v_unpaid >= v_cap, false));
end $$;

revoke execute on function member_coverage_window(uuid, timestamptz, timestamptz) from public, anon;
grant  execute on function member_coverage_window(uuid, timestamptz, timestamptz) to authenticated, service_role;

-- Anon stays EXACTLY FIFTEEN.
do $$
declare n int;
begin
  select count(*) into n
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public'
     and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb');
  if n <> 15 then
    raise exception 'anon surface is % functions, expected exactly 15', n;
  end if;
end $$;
