-- creates: tg_bestie_first_on(), tg_bestie_group_source(), bestie_note_source(uuid, text), bestie_sales_stats(uuid, date, date)
-- =============================================================================
-- Decision 151, build 4 of 4: the Sales card and the tagged flyer link.
--
-- No existing function is re-issued. Two new columns, two small triggers, one
-- table, two functions. Nothing is added to anon (still exactly sixteen) and
-- studio_by_slug is not touched. Bestie Pass stays off for every studio.
-- =============================================================================

-- ---- 1. "Turned on at least once" (7 (e)) -------------------------------------------
-- Stamped the first time the switch goes on, never cleared. Not a setting a
-- studio edits: the Sales card reads it to decide whether to show.
alter table studio_settings add column bestie_first_enabled_at timestamptz;

create function tg_bestie_first_on() returns trigger
language plpgsql
set search_path = public
as $$
begin
  if coalesce(new.bestie_enabled, false) and new.bestie_first_enabled_at is null then
    new.bestie_first_enabled_at := now();
  end if;
  return new;
end;
$$;

create trigger studio_settings_bestie_first_on
  before insert or update on studio_settings
  for each row execute function tg_bestie_first_on();

-- ---- 2. Who arrived from the flyer (7 (c), 7 (f)) -----------------------------------
-- One row per member, written once after they are signed in. is_new is true
-- when the account was created no more than 24 hours before the tag was saved.
create table bestie_sources (
  studio_id  uuid not null references studios(id) on delete cascade,
  member_id  uuid not null references members(id) on delete cascade,
  tag        text not null check (tag in ('flyer')),
  is_new     boolean not null default false,
  noted_at   timestamptz not null default now(),
  primary key (studio_id, member_id)
);
create index bestie_sources_noted_idx on bestie_sources (studio_id, noted_at);

alter table bestie_sources enable row level security;
revoke all on bestie_sources from public, anon, authenticated;
grant select on bestie_sources to authenticated;
grant all on bestie_sources to service_role;
-- Staff read. No client writes: the one write is bestie_note_source below.
create policy bestie_sources_staff_read on bestie_sources for select to authenticated
  using (studio_id in (select auth_desk_studios()));

-- A group started by someone who arrived from the flyer carries the tag.
alter table bestie_groups add column source text check (source is null or source in ('flyer'));

create function tg_bestie_group_source() returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.source is null then
    select s.tag into new.source
      from bestie_sources s
     where s.studio_id = new.studio_id and s.member_id = new.host_member_id;
  end if;
  return new;
end;
$$;

create trigger bestie_groups_source
  before insert on bestie_groups
  for each row execute function tg_bestie_group_source();

-- The signed-in member notes their own tag. Once per member; a second call
-- changes nothing. Only the word "flyer" is accepted. It writes whether or not
-- Bestie Pass is on, so a scan on a quiet day is still counted.
create function bestie_note_source(p_studio_id uuid, p_tag text) returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare v_member members%rowtype;
begin
  if p_tag is distinct from 'flyer' then return false; end if;
  select m.* into v_member from members m
   where m.studio_id = p_studio_id and m.user_id = auth.uid() and m.deleted_at is null;
  if v_member.id is null then return false; end if;
  insert into bestie_sources (studio_id, member_id, tag, is_new)
  values (p_studio_id, v_member.id, 'flyer',
          coalesce(v_member.created_at > now() - interval '24 hours', false))
  on conflict (studio_id, member_id) do nothing;
  return true;
end;
$$;

-- ---- 3. The Sales card (3 (n), 3 (p), 7 (a) to 7 (e)) -------------------------------
-- Owners and managers. Groups are counted in the period by the studio day they
-- were paid. Income is what was paid at checkout plus differences paid, less
-- the studio credit given back.
create function bestie_sales_stats(p_studio_id uuid, p_from date default null, p_to date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare v_tz text; v_ccy text; v_first timestamptz; v jsonb;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers see Bestie Pass results' using errcode = 'PT403';
  end if;
  select st.timezone, st.currency into v_tz, v_ccy from studios st where st.id = p_studio_id;
  select ss.bestie_first_enabled_at into v_first from studio_settings ss where ss.studio_id = p_studio_id;
  if v_first is null then
    return jsonb_build_object('shown', false);
  end if;

  with g as (
    select bg.*, o.starts_at as class_at
      from bestie_groups bg
      join class_occurrences o on o.id = bg.occurrence_id
     where bg.studio_id = p_studio_id
       and bg.status in ('paid', 'cancelled')
       and bg.paid_at is not null
       and (p_from is null or (bg.paid_at at time zone v_tz)::date >= p_from)
       and (p_to   is null or (bg.paid_at at time zone v_tz)::date <= p_to)
  ),
  seated as (
    -- Everyone seated, the host included (7 (a)).
    select distinct s.member_id, g.class_at
      from g join bestie_seats s on s.group_id = g.id
     where g.status = 'paid' and s.booking_id is not null and s.member_id is not null
  ),
  back as (
    -- 7 (b): any plan, or any booking that is not a Bestie seat and not a free
    -- class, within 60 days after the Bestie class starts.
    select distinct sd.member_id
      from seated sd
     where exists (select 1 from memberships ms
                    where ms.studio_id = p_studio_id and ms.member_id = sd.member_id
                      and ms.created_at > sd.class_at
                      and ms.created_at <= sd.class_at + interval '60 days')
        or exists (select 1 from bookings b
                    where b.studio_id = p_studio_id and b.member_id = sd.member_id
                      and b.booked_at > sd.class_at
                      and b.booked_at <= sd.class_at + interval '60 days'
                      and b.status in ('booked', 'attended', 'no_show', 'late_cancelled')
                      and b.payment_source is not null
                      and b.payment_source <> 'comp'
                      and not exists (select 1 from bestie_seats bs where bs.booking_id = b.id))
  )
  select jsonb_build_object(
    'shown', true,
    'currency', v_ccy,
    'groups', (select count(*) from g where g.status = 'paid'),
    'cancelled', (select count(*) from g where g.status = 'cancelled'),
    'students', (select count(*) from g join bestie_seats s on s.group_id = g.id
                  where g.status = 'paid' and s.booking_id is not null),
    'income_cents', coalesce((select sum(coalesce(g.amount_cents, 0) + coalesce(g.extra_paid_cents, 0)
                                         - coalesce(g.credited_cents, 0)) from g), 0),
    'credit_cents', coalesce((select sum(coalesce(g.credited_cents, 0)) from g), 0),
    'owed_cents', coalesce((select sum(coalesce(g.owed_cents, 0)) from g where g.status = 'paid'), 0),
    'people', (select count(distinct member_id) from seated),
    'returned', (select count(*) from back),
    'flyer_groups', (select count(*) from g where g.status = 'paid' and g.source = 'flyer'),
    'flyer_signups', (select count(*) from bestie_sources bs
                       where bs.studio_id = p_studio_id and bs.tag = 'flyer' and bs.is_new
                         and (p_from is null or (bs.noted_at at time zone v_tz)::date >= p_from)
                         and (p_to   is null or (bs.noted_at at time zone v_tz)::date <= p_to))
  ) into v;
  return v;
end;
$$;

-- ---- 4. Grants, by OID. Nothing here is reachable by anon. --------------------------
do $$
declare f record; n int := 0;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('tg_bestie_first_on', 'tg_bestie_group_source',
                                'bestie_note_source', 'bestie_sales_stats')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname in ('bestie_note_source', 'bestie_sales_stats') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 4 then raise exception 'expected 4 functions, found %', n; end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%bestie%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Bestie function is reachable by anon';
  end if;
  if has_table_privilege('anon', 'bestie_sources', 'select') then
    raise exception 'anon can read bestie_sources';
  end if;
  if exists (select 1 from studio_settings where coalesce(bestie_enabled, false)) then
    raise exception 'Bestie Pass must be off for every studio after this migration';
  end if;
  if exists (select 1 from studio_settings where bestie_first_enabled_at is not null) then
    raise exception 'no studio has turned Bestie Pass on yet, so no stamp is expected';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;
end $$;
