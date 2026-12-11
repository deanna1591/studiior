-- Decision 126 item 2: member_class_sheet returns exactly what the class
-- sheet's old 15 reads (and current_waiver) returned, for seven kinds of member:
-- a booked member, an unbooked member with a plan, a free first class member, a
-- guest host, a member mid-checkout, a member owing a reservation fee and a
-- member blocked by the waiver. The old reads are re-run here as the member,
-- under their own row security, exactly as loadClassDetail made them; the two
-- answers are compared field by field. Then: a member only ever reads their own
-- sheet, a stranger reads nothing, and anon cannot call it.
-- UUID space 126b. Runs on the Reform seed.

create or replace function _expect(p_ok boolean, p_what text) returns void language plpgsql as $$
begin
  if not coalesce(p_ok, false) then raise exception 'FAIL %', p_what; end if;
  raise notice 'PASS %', p_what;
end $$;

-- The old loader's reads, as the member (security invoker, row security on).
create or replace function _old_sheet(p_occ uuid, p_member uuid, p_studio uuid) returns jsonb
language plpgsql security invoker as $$
declare b jsonb; n int;
begin
  select count(*) into n from bookings where member_id = p_member and occurrence_id = p_occ
     and status in ('booked', 'waitlisted', 'attended', 'no_show');
  if n = 1 then
    select jsonb_build_object('id', id, 'status', status, 'waitlist_position', waitlist_position,
             'provisional', provisional, 'payment_source', payment_source, 'credit_entry_id', credit_entry_id)
      into b from bookings where member_id = p_member and occurrence_id = p_occ
       and status in ('booked', 'waitlisted', 'attended', 'no_show');
  end if;
  return jsonb_build_object(
    'occ', (select jsonb_build_object(
        'id', o.id, 'studio_id', o.studio_id, 'name', o.name, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
        'capacity', o.capacity, 'booked_count', o.booked_count, 'waitlist_count', o.waitlist_count,
        'status', o.status, 'class_type_id', o.class_type_id, 'instructor_id', o.instructor_id,
        'guarantee_tier', o.guarantee_tier, 'flex', o.flex, 'is_private', o.is_private,
        'rooms', (select jsonb_build_object('name', r.name) from rooms r where r.id = o.room_id),
        'instructors', (select jsonb_build_object('display_name', i.display_name, 'bio', i.bio,
                          'avatar_url', i.avatar_url, 'certifications', i.certifications)
                          from instructors i where i.id = o.instructor_id),
        'class_series', (select jsonb_build_object('guarantee_tier', cs.guarantee_tier, 'flex', cs.flex)
                           from class_series cs where cs.id = o.series_id),
        'locations', (select jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude,
                        'self_checkin_requires_location', l.self_checkin_requires_location)
                        from locations l where l.id = o.location_id))
      from class_occurrences o where o.id = p_occ),
    'type', (select jsonb_build_object('name', ct.name, 'description', ct.description, 'image_url', ct.image_url,
                     'image_focus_x', ct.image_focus_x, 'image_focus_y', ct.image_focus_y)
               from class_types ct where ct.id = (select class_type_id from class_occurrences where id = p_occ)),
    'booking', b,
    'active_guests', (select count(*) from guest_passes where host_member_id = p_member and status in ('invited', 'confirmed')),
    'elig_ok', free_first_eligibility(p_studio, p_member)->'ok',
    'free_count', (select count(*) from guest_passes where guest_member_id = p_member and occurrence_id = p_occ and host_member_id is null),
    'pend', (select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) from flex_deadline_for(p_occ) d),
    'checkin', (select jsonb_build_object('checked_in_at', checked_in_at) from check_ins
                 where member_id = p_member and occurrence_id = p_occ order by checked_in_at desc limit 1),
    'paid_count', (select count(*) from payments p join bookings bk on bk.id = p.booking_id
                    where p.member_id = p_member and bk.occurrence_id = p_occ and p.status in ('succeeded', 'partially_refunded')),
    'cover', member_covers_occurrence(p_occ),
    'held_dup', (select case when count(*) = 1 then jsonb_build_object('hold_until', max(hold_until)) end from bookings
                  where member_id = p_member and occurrence_id = p_occ and status = 'pending_payment' and hold_reason = 'free_class_duplicate'),
    'pend_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from member_pending_bookings(p_studio) x where x.occurrence_id = p_occ),
    'due_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from member_reservation_dues(p_studio) x where x.occurrence_id = p_occ),
    'flex_rows', (select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) from member_flex_states(p_studio, '-infinity', 'infinity', p_occ) x),
    -- Decision 90 (b): the checkout's own read of the same card.
    'friend_invite', my_friend_invite(p_studio),
    'waiver', current_waiver(p_studio));
end $$;

create or replace function _as(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create or replace function _back() returns void language plpgsql as $$
begin perform set_config('role', 'postgres', true); end $$;

create table _fx (k text primary key, v uuid);

-- ---------------------------------------------------------------- fixtures
do $$
declare
  s uuid := '11111111-0000-0000-0000-000000000001';
  pack uuid;
  x uuid; y uuid;
  i int; uid uuid; mid uuid;
  names text[] := array['Booked','Planned','Freebie','Host','Checkout','Owing','Unsigned'];
begin
  -- The studio runs every feature the sheet reads.
  update studio_settings set free_first_class_enabled = true, guest_passes_enabled = true, require_waiver = true,
         free_first_reservation_fee_cents = 15000, free_first_reservation_from = current_date - 1,
         cancellation_cutoff_minutes = 60
   where studio_id = s;
  insert into waiver_versions (studio_id, format, content_hash, body) values (s, 'text', 'h126b', 'Waiver');
  select id into pack from membership_plans where studio_id = s and type = 'class_pack' limit 1;
  select id into x from class_occurrences where studio_id = s and status = 'scheduled' and not is_private
     and starts_at > now() + interval '1 day' order by starts_at limit 1;
  select id into y from class_occurrences where studio_id = s and status = 'scheduled' and not is_private
     and starts_at > now() + interval '1 day' and id <> x order by starts_at limit 1;
  insert into _fx values ('x', x), ('y', y), ('studio', s);
  for i in 1..7 loop
    uid := ('126b0000-0000-0000-0000-00000000000' || i)::uuid;
    mid := ('126b0000-0000-0000-0000-00000000010' || i)::uuid;
    insert into auth.users (id, email) values (uid, 'sheet' || i || '@example.com');
    insert into profiles (id, email, full_name) values (uid, 'sheet' || i || '@example.com', names[i]) on conflict (id) do nothing;
    insert into members (id, studio_id, user_id, first_name, last_name, email, status, phone)
    values (mid, s, uid, names[i], 'Parity' || i, 'sheet' || i || '@example.com',
            (case when i = 3 then 'lead' else 'active' end)::member_status, '+6391700000' || i);
    insert into _fx values ('u' || i, uid), ('m' || i, mid);
  end loop;
  -- Everyone but the waiver-blocked member has signed.
  update members set waiver_signed_at = now() where id in (select v from _fx where k in ('m1','m2','m3','m4','m5','m6'));
  insert into waiver_signatures (studio_id, member_id, version_id, content_hash, signed_name)
    select s, v, (select id from waiver_versions where content_hash = 'h126b'), 'h126b', 'x'
      from _fx where k in ('m1','m2','m3','m4','m5','m6');
  -- Plans for the booked, planned, host and owing members.
  insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, credits_remaining, starts_on, expires_on)
    select s, v, pack, 'active', 100000, 'CZK', 5, current_date, current_date + 60 from _fx where k in ('m1','m2','m4');
  -- 1: booked on X with a plan.
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source)
    values (s, x, (select v from _fx where k = 'm1'), 'booked', 'class_pack');
  -- 4: a guest host with a live invitation.
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, status)
    values (s, (select v from _fx where k = 'm4'), (select v from _fx where k = 'm2'), 'sheet2@example.com', y, 'invited');
  -- 5: mid-checkout on X (Decision 88 (e)).
  insert into bookings (studio_id, occurrence_id, member_id, status, payment_source, hold_reason, hold_until)
    values (s, x, (select v from _fx where k = 'm5'), 'pending_payment', 'drop_in', 'checkout', now() + interval '20 minutes');
  -- 6: a free first class booked on X that owes the reservation fee (Decision 103 (d)).
  insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source)
    values ('126b0000-0000-0000-0000-0000000b0006', s, x, (select v from _fx where k = 'm6'), 'booked', 'comp');
  insert into guest_passes (studio_id, host_member_id, guest_member_id, guest_email, occurrence_id, guest_booking_id, status)
    values (s, null, (select v from _fx where k = 'm6'), 'sheet6@example.com', x, '126b0000-0000-0000-0000-0000000b0006', 'confirmed');
end $$;

-- ---------------------------------------------------------------- parity
do $$
declare
  s uuid := (select v from _fx where k = 'studio');
  x uuid := (select v from _fx where k = 'x');
  y uuid := (select v from _fx where k = 'y');
  i int; uid uuid; mid uuid; newj jsonb; oldj jsonb; f text; occ uuid;
  labels text[] := array['a booked member','an unbooked member with a plan','a free first class member',
                         'a guest host','a member mid-checkout','a member owing the reservation fee',
                         'a member blocked by the waiver'];
begin
  for i in 1..7 loop
    uid := (select v from _fx where k = 'u' || i);
    mid := (select v from _fx where k = 'm' || i);
    foreach occ in array array[x, y] loop
      perform _as(uid);
      newj := member_class_sheet(occ);
      oldj := _old_sheet(occ, mid, s);
      perform _back();
      perform _expect(newj->'group' = 'null'::jsonb or newj->'group' is null, labels[i] || ': no group panel here');
      -- Decision 139: the sheet's own new field, null on a class with a coach or
      -- in a month not opened early (test/open_early_test.sql proves the rest).
      perform _expect((newj->'occ'->'coach_tba_name') = 'null'::jsonb, labels[i] || ': no coach-to-be-announced flag here');
      newj := jsonb_set(newj, '{occ}', (newj->'occ') - 'coach_tba_name');
      newj := (newj - 'boot' - 'member_id' - 'group' - 'elig') || jsonb_build_object('elig_ok', newj->'elig'->'ok');
      for f in select jsonb_object_keys(oldj) loop
        if (newj->f) is distinct from (oldj->f) then
          raise exception 'FAIL % on %: % differs. new % old %', labels[i], occ, f, newj->f, oldj->f;
        end if;
      end loop;
      perform _expect((select count(*) from jsonb_object_keys(newj)) = (select count(*) from jsonb_object_keys(oldj)),
        labels[i] || ' (' || case when occ = x then 'class X' else 'class Y' end || '): member_class_sheet = the old 15 reads, every field');
    end loop;
  end loop;
end $$;

-- Each case really is the case it is named for.
do $$
declare x uuid := (select v from _fx where k = 'x'); j jsonb;
begin
  perform _as((select v from _fx where k = 'u1')); j := member_class_sheet(x); perform _back();
  perform _expect(j->'booking'->>'status' = 'booked' and (j->>'cover')::boolean, 'booked member: the booking and coverage come back');
  perform _as((select v from _fx where k = 'u2')); j := member_class_sheet(x); perform _back();
  perform _expect(j->'booking' = 'null'::jsonb and (j->>'cover')::boolean, 'planned member: no booking, covered');
  perform _as((select v from _fx where k = 'u3')); j := member_class_sheet(x); perform _back();
  perform _expect((j->'elig'->>'ok')::boolean, 'free first class member: eligible');
  perform _as((select v from _fx where k = 'u4')); j := member_class_sheet(x); perform _back();
  perform _expect((j->>'active_guests')::int = 1, 'guest host: the live invitation counts');
  perform _as((select v from _fx where k = 'u5')); j := member_class_sheet(x); perform _back();
  perform _expect(j->'pend_rows'->0->>'status' = 'checkout_hold', 'mid-checkout member: the checkout hold comes back');
  perform _as((select v from _fx where k = 'u6')); j := member_class_sheet(x); perform _back();
  perform _expect((j->'due_rows'->0->>'fee_cents')::int = 15000 and (j->>'free_count')::int = 1, 'owing member: the fee due and the free seat come back');
  perform _as((select v from _fx where k = 'u7')); j := member_class_sheet(x); perform _back();
  perform _expect((j->'waiver'->>'require_waiver')::boolean and not coalesce((j->'waiver'->>'signed')::boolean, false), 'waiver-blocked member: unsigned');
end $$;

-- A member only ever reads their own sheet; a stranger reads nothing; anon cannot call it.
do $$
declare x uuid := (select v from _fx where k = 'x'); j jsonb; st text;
begin
  perform _as((select v from _fx where k = 'u2')); j := member_class_sheet(x); perform _back();
  perform _expect(j->>'member_id' = (select v from _fx where k = 'm2')::text and j->'booking' = 'null'::jsonb,
    'member 2 reads their own sheet for class X, never member 1''s booking on it');
  insert into auth.users (id, email) values ('126b0000-0000-0000-0000-0000000000ff', 'nobody126b@example.com');
  perform _as('126b0000-0000-0000-0000-0000000000ff'); j := member_class_sheet(x); perform _back();
  perform _expect(j is null, 'a signed-in stranger reads nothing');
  begin
    perform set_config('role', 'anon', true);
    perform member_class_sheet(x);
    perform _back();
    raise exception 'FAIL anon could call member_class_sheet';
  exception when insufficient_privilege then
    perform _back();
    perform _expect(true, 'anon cannot call member_class_sheet (42501)');
  end;
end $$;
