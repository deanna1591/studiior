-- creates: tg_rate_version_require_total(), studio_standard_rate(uuid), set_instructor_rate(uuid, date, int, int, int, int, int, int, int, text, text)
-- re-issues: inbound_reply_body(text)
--
-- Step 17b, 2 Dec 2026.
--
-- 125 (a): an email reply keeps only what the person wrote. The mail client's
-- attribution is cut even when it is wrapped across lines (Gmail breaks it
-- inside the angle brackets), and Outlook's header block is cut from its
-- separator. No backfill: the one stored email reply's thread was deleted on
-- 2 Dec and hosted holds no message with source email.
--
-- 75 (n): a rate card's full house is the TOTAL a full class pays. The app no
-- longer shows or sets the old bonus on top; set_instructor_rate takes the
-- total (the 6th argument, where the bonus used to be) and stores bonus 0; a
-- trigger refuses any new card whose total is still empty after the existing
-- carry-forward. Cards already on file are untouched. studio_standard_rate
-- gives the form its pre-fill.

-- =============================================================================
-- 125 (a): the quoted-text cut
-- =============================================================================
create or replace function inbound_reply_body(p_text text)
returns text language plpgsql immutable set search_path = public as $$
declare
  v_lines text[]; v_out text[] := '{}'; n int; i int; j int; l text; v_join text;
  v_cut boolean;
begin
  v_lines := string_to_array(replace(replace(coalesce(p_text, ''), E'\r\n', E'\n'), E'\r', E'\n'), E'\n');
  n := coalesce(array_length(v_lines, 1), 0);
  i := 1;
  while i <= n loop
    l := v_lines[i];
    v_cut := l ~ '^\s*>'
          or l ~* '^\s*-+\s*Original Message\s*-+'
          or l ~ '^\s*_{5,}\s*$'
          or l ~* '^\s*From:\s';
    -- An attribution, possibly wrapped across the next one or two lines:
    -- "On Tue, Dec 1, 2026 at 5:56 PM RPC Pilates Studio <" / "notifications@studiior.app> wrote:".
    if not v_cut and l ~* '^\s*On\s' then
      v_join := l;
      j := i;
      loop
        exit when v_join ~* 'wrote:\s*$';
        exit when j >= n or j >= i + 2;
        j := j + 1;
        v_join := v_join || ' ' || v_lines[j];
      end loop;
      v_cut := v_join ~* '^\s*On\s.+wrote:\s*$';
    end if;
    exit when v_cut;
    v_out := v_out || l;
    i := i + 1;
  end loop;
  return left(btrim(array_to_string(v_out, E'\n'), E' \n\t'), 2000);
end $$;
revoke execute on function inbound_reply_body(text) from public, anon;
grant  execute on function inbound_reply_body(text) to authenticated, service_role;

-- =============================================================================
-- 75 (n): a new card always carries its full-house total
-- =============================================================================
-- Fires after tg_rate_version_carry_total (triggers of one event run in name
-- order: carry < require), so an instructor's earlier total is carried first.
create or replace function tg_rate_version_require_total()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.full_house_total_cents is null then
    raise exception 'a rate card needs its full-house total (what a full class pays)'
      using errcode = 'PT422';
  end if;
  return new;
end $$;
revoke execute on function tg_rate_version_require_total() from public, anon, authenticated;
drop trigger if exists tg_rate_version_require_total on instructor_rate_versions;
create trigger tg_rate_version_require_total
  before insert on instructor_rate_versions
  for each row execute function tg_rate_version_require_total();

-- The 6th argument was the bonus; it is now the total. The bonus is stored 0.
drop function if exists set_instructor_rate(uuid, date, int, int, int, int, int, int, int, text, text);
create function set_instructor_rate(
  p_instructor_id uuid, p_effective_from date,
  p_base_rate_cents int default 0, p_per_head_rate_cents int default 0,
  p_per_head_threshold int default 0, p_full_house_total_cents int default null,
  p_private_rate_cents int default null, p_duo_rate_cents int default null,
  p_trio_rate_cents int default null, p_pay_tier text default null,
  p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare v_studio uuid; v_cur char(3); v_id uuid;
begin
  select studio_id into v_studio from instructors where id = p_instructor_id;
  if v_studio is null then raise exception 'no such instructor' using errcode = 'PT404'; end if;
  if not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only owners and managers set a rate' using errcode = 'PT403';
  end if;
  if p_full_house_total_cents is null or p_full_house_total_cents < 0 then
    raise exception 'give the full-house total (what a full class pays)' using errcode = 'PT422';
  end if;
  select currency into v_cur from studios where id = v_studio;

  insert into instructor_rate_versions (
    studio_id, instructor_id, effective_from, currency, pay_tier,
    base_rate_cents, per_head_rate_cents, per_head_threshold,
    full_house_bonus_cents, full_house_total_cents,
    private_rate_cents, duo_rate_cents, trio_rate_cents,
    note, created_by)
  values (v_studio, p_instructor_id, p_effective_from, v_cur, p_pay_tier,
          p_base_rate_cents, p_per_head_rate_cents, p_per_head_threshold,
          0, p_full_house_total_cents,
          p_private_rate_cents, p_duo_rate_cents, p_trio_rate_cents,
          p_note, auth.uid())
  returning id into v_id;

  return jsonb_build_object('ok', true, 'rate_version_id', v_id,
                            'effective_from', p_effective_from);
exception when unique_violation then
  raise exception 'this instructor already has a rate starting on %', p_effective_from
    using errcode = 'PT409',
          hint = 'A version is history. Choose a later effective date.';
end $$;
revoke execute on function set_instructor_rate(uuid, date, int, int, int, int, int, int, int, text, text)
  from public, anon, authenticated;
grant execute on function set_instructor_rate(uuid, date, int, int, int, int, int, int, int, text, text)
  to authenticated, service_role;

-- The studio's standard card: the numbers most active instructors' current
-- cards carry (ties to the newest). The "Set a new rate" form pre-fills it.
create or replace function studio_standard_rate(p_studio_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb; v_tz text;
begin
  if not (coalesce(is_manager_up(p_studio_id), false) or is_service_context()) then
    raise exception 'only owners and managers read rate cards' using errcode = 'PT403';
  end if;
  select timezone into v_tz from studios where id = p_studio_id;
  with cur as (
    select distinct on (rv.instructor_id) rv.*
      from instructor_rate_versions rv
      join instructors i on i.id = rv.instructor_id
     where rv.studio_id = p_studio_id and i.status = 'active'
       and rv.effective_from <= (now() at time zone coalesce(v_tz, 'UTC'))::date
       and rv.full_house_total_cents is not null
     order by rv.instructor_id, rv.effective_from desc, rv.created_at desc)
  select jsonb_build_object(
           'base_rate_cents', base_rate_cents, 'per_head_rate_cents', per_head_rate_cents,
           'per_head_threshold', per_head_threshold, 'full_house_total_cents', full_house_total_cents,
           'private_rate_cents', private_rate_cents, 'duo_rate_cents', duo_rate_cents,
           'trio_rate_cents', trio_rate_cents, 'instructors', count(*))
    into v
    from cur
   group by base_rate_cents, per_head_rate_cents, per_head_threshold, full_house_total_cents,
            private_rate_cents, duo_rate_cents, trio_rate_cents
   order by count(*) desc, max(created_at) desc
   limit 1;
  return v;
end $$;
revoke execute on function studio_standard_rate(uuid) from public, anon;
grant execute on function studio_standard_rate(uuid) to authenticated, service_role;

do $$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
     and p.proname not like 'expect\_%' and p.proname not in ('call_jsonb');
  if n <> 16 then raise exception 'anon surface is %, expected exactly sixteen', n; end if;
end $$;
