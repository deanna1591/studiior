-- Decision 146: pay totals on each period, and the owner's pay overview.
-- creates: pay_line_facts_run(uuid, date), pay_period_totals(uuid), pay_overview_run(uuid, timestamptz), pay_overview(uuid)
--
-- Read only. Nothing here writes a line, a period or a status.

-- -----------------------------------------------------------------------------
-- 1. What each pay line is: one place for the buckets every figure below uses.
-- -----------------------------------------------------------------------------
create function pay_line_facts_run(p_studio_id uuid, p_from date default null)
returns table (line_id uuid, instructor_id uuid, period_id uuid, at timestamptz, month date,
               bucket text, is_class boolean, taught boolean, amount_cents bigint)
language sql stable security definer set search_path to 'public'
as $$
  select f.line_id, f.instructor_id, f.period_id, f.at, f.month, f.bucket, f.is_class,
         f.is_class and f.bucket in ('ran', 'private') and not f.cancelled, f.amount_cents
    from (
      select r.id as line_id, r.instructor_id, r.period_id,
             coalesce(o.starts_at, r.created_at) as at,
             date_trunc('month', coalesce(o.starts_at, r.created_at) at time zone s.timezone)::date as month,
             r.type = 'class' as is_class,
             coalesce(o.status = 'cancelled', false) as cancelled,
             case
               when r.type <> 'class' then 'other'
               when coalesce(o.is_private, false) or coalesce(r.basis ->> 'kind', '') in ('private', 'duo', 'trio') then 'private'
               -- A core class that did not run. The line keeps its tier; older lines without one are core.
               when o.status = 'cancelled' and r.basis ->> 'outcome' = 'not_running'
                    and coalesce(r.basis ->> 'tier', 'core') <> 'flex' then 'holding'
               when o.status = 'cancelled' then 'other'
               -- It ran with nobody in it.
               when coalesce((r.basis ->> 'holding_fee')::boolean, false) then 'holding'
               else 'ran' end as bucket,
             r.amount_cents::bigint as amount_cents
        from instructor_pay_records r
        join studios s on s.id = r.studio_id
        left join class_occurrences o on o.id = r.occurrence_id
       where r.studio_id = p_studio_id) f
   where p_from is null or f.month >= p_from
   order by f.at, f.line_id
$$;

-- -----------------------------------------------------------------------------
-- 2. One period: the total, the paid classes, the average, and each coach.
-- -----------------------------------------------------------------------------
create function pay_period_totals(p_period_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare pr pay_periods%rowtype; v jsonb;
begin
  select * into pr from pay_periods where id = p_period_id;
  if not found then raise exception 'no such period' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(pr.studio_id), false) then
    raise exception 'pay totals are for owners and managers' using errcode = 'PT403';
  end if;
  with f as materialized (
    select * from pay_line_facts_run(pr.studio_id) x where x.period_id = pr.id
  ), c as (
    select f.instructor_id,
           sum(f.amount_cents)::bigint as total,
           count(*) filter (where f.is_class and f.amount_cents > 0) as paid,
           coalesce(sum(f.amount_cents) filter (where f.is_class and f.amount_cents > 0), 0)::bigint as paid_cents,
           count(*) filter (where f.taught) as taught,
           count(*) filter (where f.bucket = 'holding' and f.amount_cents > 0) as holding
      from f group by f.instructor_id
  )
  select jsonb_build_object(
      'currency', (select currency from studios where id = pr.studio_id),
      'total_cents', coalesce(sum(c.total), 0)::bigint,
      'paid_classes', coalesce(sum(c.paid), 0)::int,
      'average_cents', round(sum(c.paid_cents) / nullif(sum(c.paid), 0))::bigint,
      'coaches', coalesce(jsonb_agg(jsonb_build_object(
          'instructor_id', c.instructor_id, 'total_cents', c.total, 'paid_classes', c.paid,
          'taught', c.taught, 'holding', c.holding,
          'average_cents', round(c.paid_cents::numeric / nullif(c.paid, 0))::bigint)
          order by c.instructor_id), '[]'::jsonb))
    into v from c;
  return v;
end $$;

-- -----------------------------------------------------------------------------
-- 3. The overview: six months of pay, this month's projection, and the share of
--    class income.
-- -----------------------------------------------------------------------------
create function pay_overview_run(p_studio_id uuid, p_now timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare
  v_tz text; v_cur char(3); v_this date; v_from date; v_end timestamptz;
  v_months jsonb; v_rows jsonb; v_proj jsonb; v_share jsonb;
  -- What counts as class income, by the revenue reader's own names.
  v_income constant text[] := array['membership', 'pack', 'trial', 'drop_in', 'private', 'reservation'];
begin
  select timezone, currency into v_tz, v_cur from studios where id = p_studio_id;
  if not found then raise exception 'no such studio' using errcode = 'PT404'; end if;
  v_this := date_trunc('month', p_now at time zone v_tz)::date;
  v_from := (v_this - interval '5 months')::date;
  v_end  := ((v_this + interval '1 month')::date)::timestamp at time zone v_tz;

  with f as materialized (
    select * from pay_line_facts_run(p_studio_id, v_from) x where x.month <= v_this
  ), m as (
    select g::date as month from generate_series(v_from::timestamp, v_this::timestamp, interval '1 month') g
  ), t as (
    select m.month,
           coalesce(sum(f.amount_cents), 0)::bigint as total,
           count(*) filter (where f.is_class and f.amount_cents > 0) as paid,
           round(avg(f.amount_cents) filter (where f.is_class and f.amount_cents > 0))::bigint as average,
           coalesce(sum(f.amount_cents) filter (where f.bucket = 'ran'), 0)::bigint as ran,
           coalesce(sum(f.amount_cents) filter (where f.bucket = 'holding'), 0)::bigint as holding,
           coalesce(sum(f.amount_cents) filter (where f.bucket = 'private'), 0)::bigint as priv,
           coalesce(sum(f.amount_cents) filter (where f.bucket = 'other'), 0)::bigint as other
      from m left join f on f.month = m.month
     group by m.month
  ), c as (
    select f.month, f.instructor_id, i.display_name as name,
           sum(f.amount_cents)::bigint as total,
           count(*) filter (where f.is_class and f.amount_cents > 0) as paid,
           round(avg(f.amount_cents) filter (where f.is_class and f.amount_cents > 0))::bigint as average
      from f join instructors i on i.id = f.instructor_id
     group by f.month, f.instructor_id, i.display_name
    having sum(f.amount_cents) <> 0 or bool_or(f.amount_cents <> 0)
  )
  select (select jsonb_agg(jsonb_build_object('month', t.month, 'total_cents', t.total, 'paid_classes', t.paid,
                    'average_cents', t.average, 'ran_cents', t.ran, 'holding_cents', t.holding,
                    'private_cents', t.priv, 'other_cents', t.other) order by t.month) from t),
         (select coalesce(jsonb_agg(jsonb_build_object('month', c.month, 'instructor_id', c.instructor_id, 'name', c.name,
                    'total_cents', c.total, 'paid_classes', c.paid, 'average_cents', c.average)
                    order by c.month desc, c.total desc, c.instructor_id), '[]'::jsonb) from c)
    into v_months, v_rows;

  -- Classes still to come this month that have no pay line yet, each at what the
  -- pay rules give it now.
  with o as materialized (
    select x.instructor_id, case when x.instructor_id is not null then compute_class_pay_run(x.id) end as pay
      from class_occurrences x
     where x.studio_id = p_studio_id and x.status = 'scheduled'
       and x.ends_at > p_now
       and x.starts_at >= v_this::timestamp at time zone v_tz and x.starts_at < v_end
       and not exists (select 1 from instructor_pay_records r where r.occurrence_id = x.id and r.type = 'class')
  )
  select jsonb_build_object(
      'classes', count(*),
      'expected_paid', count(*) filter (where (o.pay ->> 'amount_cents')::int > 0),
      'no_coach', count(*) filter (where o.instructor_id is null),
      'no_rate', count(*) filter (where o.instructor_id is not null and not (o.pay ->> 'ok')::boolean),
      'remaining_cents', coalesce(sum((o.pay ->> 'amount_cents')::int), 0)::bigint)
    into v_proj from o;
  v_proj := v_proj || jsonb_build_object('projected_cents',
    (v_proj ->> 'remaining_cents')::bigint + (v_months -> -1 ->> 'total_cents')::bigint);

  -- Coach pay against the class income of the same month, from the revenue page's reader.
  select jsonb_agg(jsonb_build_object('month', y.month, 'pay_cents', y.pay, 'income_cents', y.income,
                     'pct', round(100.0 * y.pay / nullif(y.income, 0), 1), 'sources', y.sources) order by y.month desc)
    into v_share
    from (
      select q.month, (e ->> 'total_cents')::bigint as pay,
             (select coalesce(sum((b ->> 'cents')::bigint), 0)::bigint from jsonb_array_elements(q.rev -> 'by_source') b
               where b ->> 'source' = any (v_income)) as income,
             (select coalesce(jsonb_agg(jsonb_build_object('label', b ->> 'label', 'cents', (b ->> 'cents')::bigint)
                                order by (b ->> 'cents')::bigint desc, b ->> 'source'), '[]'::jsonb)
                from jsonb_array_elements(q.rev -> 'by_source') b where b ->> 'source' = any (v_income)) as sources
        from (select z.month, dashboard_revenue(p_studio_id, z.month, (z.month + interval '1 month - 1 day')::date) as rev
                from (values (v_this), ((v_this - interval '1 month')::date)) z(month)) q
        join lateral (select e from jsonb_array_elements(v_months) e where (e ->> 'month')::date = q.month) k on true) y;

  return jsonb_build_object('currency', v_cur, 'this_month', v_this, 'today', (p_now at time zone v_tz)::date,
    'months', v_months, 'rows', v_rows, 'projection', v_proj, 'share', v_share);
end $$;

create function pay_overview(p_studio_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
begin
  if not coalesce(is_manager_up(p_studio_id), false) then
    raise exception 'the pay overview is for owners and managers' using errcode = 'PT403';
  end if;
  return pay_overview_run(p_studio_id, now());
end $$;

-- -----------------------------------------------------------------------------
-- 4. Who may call what.
-- -----------------------------------------------------------------------------
do $grants$
declare f record; n int := 0; v_anon int;
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('pay_line_facts_run', 'pay_period_totals', 'pay_overview_run', 'pay_overview') loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    if f.proname in ('pay_period_totals', 'pay_overview') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 4 then raise exception 'Decision 146: expected 4 functions, found %', n; end if;
  if has_function_privilege('authenticated', 'pay_overview_run(uuid, timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'pay_line_facts_run(uuid, date)', 'execute') then
    raise exception 'Decision 146: an unguarded pay reader is open to signed-in users';
  end if;
  select count(*) into v_anon from pg_proc q
   where q.pronamespace = 'public'::regnamespace and has_function_privilege('anon', q.oid, 'execute');
  if v_anon <> 16 then raise exception 'Decision 146: the anon surface must stay sixteen, found %', v_anon; end if;
end $grants$;
