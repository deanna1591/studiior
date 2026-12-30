-- =============================================================================
-- Decision 152, build 6b: the Wrapped emails become a gift to unwrap.
-- UUID space: f158.
--
-- Covers: the one revealed figure equals the Wrapped figure; the first-class
-- email goes to exactly 1 class and nobody else; a covered line is in the email
-- only when that Wrapped has it; no covered answer is anywhere in the HTML, the
-- plain text or the stored message; the banner and the button go to the same
-- place; the banner is the season's image or the plain one, and reads with
-- images off; the offer box only for members who will see the ticket; nobody
-- else's name or figure; publish, pause and resume still tell each person
-- once, members and coaches; the preview is exactly the queued email and
-- writes nothing; the test emails are samples and say so; every other template
-- keeps the ordinary frame; grants; anon stays SIXTEEN.
--
-- Made-up people only.
-- =============================================================================
\set A   '''f1580000-0000-0000-0000-000000000001'''
\set B   '''f1580000-0000-0000-0000-000000000002'''
\set LOC '''f1580000-0000-0000-0000-00000000000c'''
\set SA  '''f1580000-0000-0000-0000-0000000005a1'''
\set SB  '''f1580000-0000-0000-0000-0000000005b1'''
\set UOWNER  '''f1580000-0000-0000-0000-0000000000a1'''
\set UMGR    '''f1580000-0000-0000-0000-0000000000a2'''
\set UDESK   '''f1580000-0000-0000-0000-0000000000a3'''
\set UC1     '''f1580000-0000-0000-0000-0000000000c1'''
\set UC2     '''f1580000-0000-0000-0000-0000000000c2'''
\set UOWNERB '''f1580000-0000-0000-0000-0000000000b1'''
\set UNOBODY '''f1580000-0000-0000-0000-0000000000ff'''
\set M1  '''f1580000-0000-0000-0000-00000000a001'''
\set M2  '''f1580000-0000-0000-0000-00000000a002'''
\set M3  '''f1580000-0000-0000-0000-00000000a003'''
\set M4  '''f1580000-0000-0000-0000-00000000a004'''
\set M5  '''f1580000-0000-0000-0000-00000000a005'''
\set OTH '''f1580000-0000-0000-0000-00000000b001'''
\set C1  '''f1580000-0000-0000-0000-0000000d00d1'''
\set C2  '''f1580000-0000-0000-0000-0000000d00d2'''
\set C3  '''f1580000-0000-0000-0000-0000000d00d3'''
\set P10 '''f1580000-0000-0000-0000-0000000000e1'''

create or replace function expect_true(label text, actual boolean) returns void language plpgsql as $$
begin if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'WRONG  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual,'null');
  else raise exception 'WRONG  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_num(label text, actual bigint, want bigint) returns void language plpgsql as $$
begin if actual is not distinct from want then raise notice 'PASS  %  (%)', label, coalesce(actual::text,'null');
  else raise exception 'WRONG  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function t_as(p_user uuid, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  set local role authenticated;
  begin
    execute p_sql into r;
  exception when others then
    r := 'ERR ' || sqlstate;
  end;
  reset role;
  perform set_config('request.jwt.claim.sub', '', true);
  return r;
end $$;
create or replace function t_anon(p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  set local role anon;
  begin
    execute p_sql into r;
  exception when others then
    r := 'ERR ' || sqlstate;
  end;
  reset role;
  return r;
end $$;
create or replace function t_k(p_s int, p_n int) returns uuid language sql as $$
  select ('f1580000-0000-0000-0000-0000000e' || p_s::text || lpad(p_n::text, 3, '0'))::uuid $$;
create or replace function t_cls(p_studio uuid, p_s int, p_n int, p_days_ago int, p_coach uuid, p_type uuid) returns uuid language plpgsql as $$
declare v_room uuid := ('f1580000-0000-0000-0000-0000000b' || p_s::text || lpad(p_n::text, 3, '0'))::uuid;
        v_start timestamptz := date_trunc('hour', now()) - make_interval(days => p_days_ago);
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  select v_room, p_studio, l.id, 'Room ' || p_n, 20 from locations l where l.studio_id = p_studio limit 1;
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  select t_k(p_s, p_n), p_studio, p_type, l.id, v_room, p_coach, 'Class',
         v_start, v_start + interval '50 minutes', 6, 0, 'scheduled', false
    from locations l where l.studio_id = p_studio limit 1;
  return t_k(p_s, p_n);
end $$;
create or replace function t_book(p_studio uuid, p_s int, p_n int, p_member uuid) returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values (p_studio, t_k(p_s, p_n), p_member, 'attended', now() - interval '90 days', false);
end $$;
-- The queued Wrapped email of a member or of a coach login, rendered.
create or replace function t_note(p_who uuid) returns uuid language sql stable as $$
  select n.id from notifications n
   where n.template_key in ('wrapped_ready', 'wrapped_ready_first', 'wrapped_coach_ready')
     and (n.member_id = p_who or n.user_id = p_who) and n.status = 'scheduled'
   order by n.created_at desc, n.id limit 1 $$;
create or replace function t_key(p_who uuid) returns text language sql stable as $$
  select n.template_key from notifications n where n.id = t_note(p_who) $$;
create or replace function t_sub(p_who uuid) returns text language sql stable as $$
  select r.subject from render_notification(t_note(p_who)) r $$;
create or replace function t_txt(p_who uuid) returns text language sql stable as $$
  select r.text_body from render_notification(t_note(p_who)) r $$;
create or replace function t_html(p_who uuid) returns text language sql stable as $$
  select r.html_body from render_notification(t_note(p_who)) r $$;
create or replace function t_unfilled(p_who uuid) returns int language sql stable as $$
  select coalesce(array_length(r.stripped, 1), 0) from render_notification(t_note(p_who)) r $$;
create or replace function t_payload(p_who uuid) returns jsonb language sql stable as $$
  select n.payload from notifications n where n.id = t_note(p_who) $$;
create or replace function t_emails(p_who uuid) returns bigint language sql stable as $$
  select count(*) from notifications n
   where n.template_key in ('wrapped_ready', 'wrapped_ready_first', 'wrapped_coach_ready')
     and (n.member_id = p_who or n.user_id = p_who) $$;
-- every link in an email, in order
create or replace function t_links(p_html text) returns text[] language sql immutable as $$
  select coalesce(array_agg(m[1] order by ord), '{}') from regexp_matches(p_html, '<a href="([^"]+)"', 'g') with ordinality as x(m, ord) $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UMGR), (:UDESK), (:UC1), (:UC2), (:UOWNERB), (:UNOBODY), (:M1), (:M2), (:M3), (:M4), (:M5), (:OTH);
insert into profiles (id, email)
select id, 'f158-' || right(id::text, 4) || '@example.com' from auth.users where id::text like 'f1580000%';
update profiles set full_name = 'Dee Owner' where id = :UOWNER;
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:A,'Gift Studio','f158-a','Asia/Manila','PHP','PH','active'),
  (:B,'Plain Studio','f158-b','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, opened_on, require_waiver) values (:A, null, false), (:B, null, false);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1580000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f158-owner@example.com','owner','active'),
  ('f1580000-0000-0000-0000-0000000aa0a2',:A,:UMGR,'f158-mgr@example.com','manager','active'),
  ('f1580000-0000-0000-0000-0000000aa0a3',:A,:UDESK,'f158-desk@example.com','front_desk','active'),
  ('f1580000-0000-0000-0000-0000000aa0c1',:A,:UC1,'f158-c1@example.com','instructor','active'),
  ('f1580000-0000-0000-0000-0000000aa0c2',:A,:UC2,'f158-c2@example.com','instructor','active'),
  ('f1580000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f158-ownerb@example.com','owner','active');
--  C1 Quilla   four classes with members, a login      the coach email, with regulars
--  C2 Bram     one class with one member, a login      the coach email, "1 class taught"
--  C3 Zeno     coach at the other studio, no login
insert into instructors (id, studio_id, display_name, staff_id) values
  (:C1,:A,'Quilla Made','f1580000-0000-0000-0000-0000000aa0c1'),
  (:C2,:A,'Bram Up','f1580000-0000-0000-0000-0000000aa0c2'),
  (:C3,:B,'Zeno Other',null);
-- Members use their user id as their member id. Made-up people only.
--  M1 Maxi    three classes, no plan              the email, four lines, WITH the offer box
--  M2 Solo    one class                            the first-class email, WITH the offer box
--  M3 Pax     two classes, a pack that runs on     the email, NO offer box
--  M4 Rene    two classes of a type with no burn,  the email with NO flames line and NO coach line
--             taught by nobody
--  M5 Noemail three classes, no marketing consent  no email at all
--  OTH Olli   one class at the studio with no      the first-class email, NO offer box, the plain banner
--             offer and no banner
insert into members (id, studio_id, first_name, last_name, email, status, user_id, marketing_opt_in) values
  (:M1,:A,'Maxi','One','f158-m1@example.com','active',:M1,true),
  (:M2,:A,'Solo','Two','f158-m2@example.com','active',:M2,true),
  (:M3,:A,'Pax','Three','f158-m3@example.com','active',:M3,true),
  (:M4,:A,'Rene','Four','f158-m4@example.com','active',:M4,true),
  (:M5,:A,'Noemail','Five','f158-m5@example.com','active',:M5,false),
  (:OTH,:B,'Olli','Other','f158-oth@example.com','active',:OTH,true);
insert into locations (id, studio_id, name, is_primary) values
  (:LOC,:A,'Main',true), ('f1580000-0000-0000-0000-00000000000d',:B,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  ('f1580000-0000-0000-0000-0000000000c1',:A,'Zebraflow',50,6,7),
  ('f1580000-0000-0000-0000-0000000000c3',:A,'Stillness',50,6,0),
  ('f1580000-0000-0000-0000-0000000000c2',:B,'Zebraflow',50,6,7);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, sort_order) values
  (:P10,:A,'10-Class Pack','class_pack',850000,'PHP',10,90,'public','active',1);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, credits_remaining) values
  (:A,:M3,:P10,'active',850000,'PHP',current_date - 20, current_date + 60, 7);
insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on, offer_pct, offer_hours, offer_plan_ids, email_banner_url) values
  (:SA,:A,'Test Wrapped: Season One', current_date - 56, current_date - 1, 15, 72, array[:P10]::uuid[],
   'https://f158-a.example.com/wrapped-email/member.jpg'),
  (:SB,:B,'Plain Wrapped', current_date - 56, current_date - 1, null, null, null, null);

select t_cls(:A, 1, 1, 40, :C1, 'f1580000-0000-0000-0000-0000000000c1');
select t_cls(:A, 1, 2, 33, :C1, 'f1580000-0000-0000-0000-0000000000c1');
select t_cls(:A, 1, 3, 26, :C1, 'f1580000-0000-0000-0000-0000000000c1');
select t_cls(:A, 1, 4, 19, :C1, 'f1580000-0000-0000-0000-0000000000c1');
select t_cls(:A, 1, 5, 12, :C2, 'f1580000-0000-0000-0000-0000000000c1');
select t_cls(:A, 1, 6, 30, null, 'f1580000-0000-0000-0000-0000000000c3');
select t_cls(:A, 1, 7, 23, null, 'f1580000-0000-0000-0000-0000000000c3');
select t_cls(:B, 2, 1, 30, :C3, 'f1580000-0000-0000-0000-0000000000c2');
select t_book(:A, 1, 1, :M1); select t_book(:A, 1, 2, :M1); select t_book(:A, 1, 3, :M1);
select t_book(:A, 1, 5, :M2);
select t_book(:A, 1, 1, :M3); select t_book(:A, 1, 4, :M3);
select t_book(:A, 1, 6, :M4); select t_book(:A, 1, 7, :M4);
select t_book(:A, 1, 2, :M5); select t_book(:A, 1, 3, :M5); select t_book(:A, 1, 4, :M5);
select t_book(:B, 2, 1, :OTH);
insert into device_tokens (user_id, studio_id, platform, token) values (:M1, :A, 'ios', 'f158-device-token-m1');

-- =============================================================================
-- 1. The helpers: the bar, the banner, and what render_email does with them
-- =============================================================================
select expect_num('one size letter draws one bar', (select count(*) from regexp_matches(wrapped_gift_bar_html('s'), '<span', 'g')), 1);
select expect_num('three letters draw three bars', (select count(*) from regexp_matches(wrapped_gift_bar_html('m m m'), '<span', 'g')), 3);
select expect_text('an unknown size draws nothing', wrapped_gift_bar_html('zz'), '');
select expect_true('a bar is solid pink where stripes are not drawn, and striped where they are',
  wrapped_gift_bar_html('s') like '%background-color:#F0127A;%'
  and wrapped_gift_bar_html('s') like '%background-image:repeating-linear-gradient(%');
select expect_true('a bar holds nothing but spaces',
  regexp_replace(regexp_replace(wrapped_gift_bar_html('x'), '<[^>]+>', '', 'g'), '&nbsp;', '', 'g') = '');

select expect_true('with an image the banner is one link around one image with the alt text',
  wrapped_gift_banner_html('https://x.example.com/b.jpg', 'https://x.example.com/wrapped', 'S', 'H', null)
    ~ '^<a href="https://x.example.com/wrapped"[^>]*><img src="https://x.example.com/b.jpg" width="600" alt="Tap to play your year-end Wrapped"[^>]*/></a>$');
select expect_true('the alt text is styled to read on the dark strip with images off',
  wrapped_gift_banner_html('https://x.example.com/b.jpg', 'https://x.example.com/wrapped', 'S', 'H', null)
    ~ '<img[^>]*style="[^"]*background:#4A1A2C;color:#FFFFFF;[^"]*font-size:22px');
select expect_true('with no image the banner is real text with a play symbol, linked',
  wrapped_gift_banner_html(null, 'https://x.example.com/wrapped', 'Season Name', 'Your year-end Wrapped is here', null)
    ~ '<a href="https://x.example.com/wrapped"[^>]*>.*Season Name.*Your year-end Wrapped is here.*&#9654;.*Tap to play.*</a>'
  and position('<img' in wrapped_gift_banner_html(null, 'https://x.example.com/wrapped', 'S', 'H', null)) = 0);
select expect_true('an image address that is not https is not used',
  position('<img' in wrapped_gift_banner_html('http://x.example.com/b.jpg', 'https://x.example.com/w', 'S', 'H', null)) = 0
  and position('<img' in wrapped_gift_banner_html('https://x.example.com/b.jpg" onerror="x', 'https://x.example.com/w', 'S', 'H', null)) = 0);
select expect_true('the banner text is escaped',
  position('<b>' in wrapped_gift_banner_html(null, 'https://x.example.com/w', '<b>S</b>', 'H', null)) = 0);
select expect_true('the season takes only an https banner',
  t_as(:UOWNER, 'select 1') = '1'
  and (select count(*) from pg_constraint where conname in ('wrapped_seasons_email_banner_check', 'wrapped_seasons_coach_email_banner_check')) = 2);
do $$ begin
  begin
    update wrapped_seasons set email_banner_url = 'http://plain.example.com/b.jpg' where id = 'f1580000-0000-0000-0000-0000000005b1';
    raise exception 'WRONG  a banner address that is not https was saved';
  exception when check_violation then raise notice 'PASS  a banner address that is not https is refused';
  end;
end $$;

-- a line whose bar is not named goes; a named one is drawn; the box needs offer
select expect_text('text: a covered line with no bar is removed, a named one reads ???',
  (select g.txt from wrapped_gift_apply_run('s', E'Hi\n\nLabel:\nA {bar_one} a\nB {bar_two} b\n\nBye',
     '', '{"bars": {"bar_one": "s"}}'::jsonb) g),
  E'Hi\n\nLabel:\nA ??? a\n\nBye');
select expect_text('text: one ??? per bar', (select g.txt from wrapped_gift_apply_run('s', 'R {bar_r}', '', '{"bars": {"bar_r": "m m m"}}'::jsonb) g), 'R ??? ??? ???');
select expect_text('html: the row without a bar is removed and no placeholder is left',
  (select g.html from wrapped_gift_apply_run('s', '',
     '<table><tr><td>L</td></tr><tr data-gift="line"><td>A {bar_one}</td></tr><tr data-gift="line"><td>B {bar_two}</td></tr></table>',
     '{"bars": {"bar_two": "s"}}'::jsonb) g),
  '<table><tr><td>L</td></tr><tr data-gift="line"><td>B ' || wrapped_gift_bar_html('s') || '</td></tr></table>');
select expect_text('a bar value that is not a size is treated as no bar',
  (select g.txt from wrapped_gift_apply_run('s', E'A {bar_one}\nB', '', '{"bars": {"bar_one": "Quilla"}}'::jsonb) g), E'\nB');
select expect_text('the offer box and its paragraph go without offer',
  (select g.html || '|' || g.txt from wrapped_gift_apply_run('s', E'A\n\nGet {offer_pct}% for {offer_hours}\n\nB',
     '<p>A</p><table data-gift="box" width="100%"><tr><td>Get {offer_pct}%</td></tr></table><p>B</p>', '{"offer": false}'::jsonb) g),
  E'<p>A</p><p>B</p>|A\n\nB');
select expect_true('and stay with offer',
  (select g.html like '%data-gift="box"%' and g.txt like '%Get {offer_pct}%' from wrapped_gift_apply_run('s', E'A\n\nGet {offer_pct}%',
     '<table data-gift="box"><tr><td>Get {offer_pct}%</td></tr></table>', '{"offer": true}'::jsonb) g));
select expect_text('the composer''s markers never reach the plain text',
  (select g.txt from wrapped_gift_apply_run('s', E'::: gift\nLabel\n3\n:::\n\n::: wrapped\nX\n:::', '', '{}'::jsonb) g),
  E'\nLabel\n3\n\n\n\nX\n');

-- =============================================================================
-- 2. Each member's gift data comes from the Wrapped figures
-- =============================================================================
create or replace function t_tok(p_member uuid) returns jsonb language sql stable as $$
  select e.tokens from wrapped_seasons w, wrapped_email_tokens_run(w.studio_id, w.id) e
   where e.member_id = p_member and w.studio_id = (select studio_id from members where id = p_member) $$;
create or replace function t_fig(p_member uuid) returns jsonb language sql stable as $$
  select wrapped_member_card_run(w.studio_id, w.id, p_member, now()) -> 'figures'
    from wrapped_seasons w where w.studio_id = (select studio_id from members where id = p_member) $$;
select expect_text('the lines named for every member are exactly the ones their Wrapped figures support',
  (select string_agg(right(m.id::text, 4) || ':' || coalesce((select string_agg(k, '+' order by k)
            from jsonb_object_keys(t_tok(m.id) -> 'wrapped_gift' -> 'bars') k), ''), ' ' order by m.id)
     from members m where m.id::text like 'f1580000%'),
  (select string_agg(right(m.id::text, 4) || ':' || concat_ws('+',
            case when nullif(f.fig ->> 'coach_1', '') is not null then 'bar_coach' end,
            case when (f.fig ->> 'day_one_number')::int > 0 then 'bar_dayone' end,
            case when (f.fig ->> 'flames')::int > 0 then 'bar_flames' end,
            case when (f.fig ->> 'classes')::int >= 2 and nullif(f.fig ->> 'persona', '') is not null then 'bar_persona' end),
          ' ' order by m.id)
     from members m cross join lateral (select t_fig(m.id) as fig) f where m.id::text like 'f1580000%'));
select expect_text('M1: all four', (select string_agg(k, ',' order by k) from jsonb_object_keys(t_tok(:M1) -> 'wrapped_gift' -> 'bars') k),
  'bar_coach,bar_dayone,bar_flames,bar_persona');
select expect_text('M2, one class: no persona line, because the short Wrapped has no persona slide',
  (select string_agg(k, ',' order by k) from jsonb_object_keys(t_tok(:M2) -> 'wrapped_gift' -> 'bars') k), 'bar_coach,bar_dayone,bar_flames');
select expect_text('M4, no burn and no coach: no flames line and no coach line',
  (select string_agg(k, ',' order by k) from jsonb_object_keys(t_tok(:M4) -> 'wrapped_gift' -> 'bars') k), 'bar_dayone,bar_persona');
select expect_text('the first-class date is the Wrapped''s own, worded like the slide',
  t_tok(:M2) ->> 'first_class_date', to_char((t_fig(:M2) ->> 'first_class_date')::date, 'FMDD Mon'));
select expect_text('the offer flag is build 5''s own rule, member by member',
  (select string_agg(right(m.id::text, 1), ',' order by m.id) from members m
    where m.id::text like 'f1580000%' and (t_tok(m.id) -> 'wrapped_gift' ->> 'offer')::boolean),
  (select string_agg(right(o.member_id::text, 1), ',' order by o.member_id) from wrapped_offer_members_run(:A, :SA) o));
select expect_true('the offer figures are carried only for a member who will see the ticket',
  t_tok(:M1) ->> 'offer_pct' = '15' and t_tok(:M1) ->> 'offer_hours' = '72' and t_tok(:M1) ->> 'offer_hours_word' = 'hours'
  and not (t_tok(:M3) ? 'offer_pct') and not (t_tok(:OTH) ? 'offer_pct'));
select expect_true('the gift data holds no covered answer: no coach, persona, flames or Day One figure',
  not exists (select 1 from members m where m.id::text like 'f1580000%'
                and (t_tok(m.id)::text ~* 'quilla|bram|zeno|mover|zebraflow|stillness'
                     or t_tok(m.id) ?| array['flames', 'coach_1', 'persona', 'day_one_number', 'minutes'])));
select expect_num('a season asked for under the wrong studio gives nobody', (select count(*) from wrapped_email_tokens_run(:B, :SA)), 0);

-- coaches
create or replace function t_ctok(p_coach uuid) returns jsonb language sql stable as $$
  select e.tokens from wrapped_seasons w, wrapped_coach_email_tokens_run(w.studio_id, w.id) e
   where e.instructor_id = p_coach and w.studio_id = (select studio_id from instructors where id = p_coach) $$;
select expect_text('C1: members, signature, three regulars, persona',
  (t_ctok(:C1) -> 'wrapped_gift' -> 'bars')::text,
  '{"bar_members": "s", "bar_persona": "x", "bar_regulars": "m m m", "bar_signature": "l"}');
select expect_true('C2 has no regular, so no regulars line',
  not ((t_ctok(:C2) -> 'wrapped_gift' -> 'bars') ? 'bar_regulars')
  and (select nullif(btrim(coalesce(r.regular_1, '')), '') is null from wrapped_coach_rows_run(:A, :SA, now()) r where r.instructor_id = :C2));
select expect_num('one bar per regular the coach really has',
  (select count(*) from regexp_split_to_table(t_ctok(:C1) -> 'wrapped_gift' -> 'bars' ->> 'bar_regulars', ' ')),
  (select (nullif(btrim(coalesce(r.regular_1, '')), '') is not null)::int + (nullif(btrim(coalesce(r.regular_2, '')), '') is not null)::int
        + (nullif(btrim(coalesce(r.regular_3, '')), '') is not null)::int from wrapped_coach_rows_run(:A, :SA, now()) r where r.instructor_id = :C1));
select expect_true('the coach gift data holds no regular''s name, class type or persona',
  t_ctok(:C1)::text !~* 'maxi|pax|noemail|solo|zebraflow|mover');

-- =============================================================================
-- 3. Publish: who is sent which email, once
-- =============================================================================
select expect_text('the owner publishes the member version',
  t_as(:UOWNER, format('select (wrapped_set_status(%L, %L, false)) ->> %L', :SA, 'publish', 'status')), 'published');
select expect_text('M1 (3 classes): the full email', t_key(:M1), 'wrapped_ready');
select expect_text('M2 (exactly 1 class): the first-class email', t_key(:M2), 'wrapped_ready_first');
select expect_text('M3 (2 classes): the full email', t_key(:M3), 'wrapped_ready');
select expect_text('M4 (2 classes): the full email', t_key(:M4), 'wrapped_ready');
select expect_num('M5 has not agreed to marketing: no email', t_emails(:M5), 0);
select expect_num('nobody at the other studio is sent anything', t_emails(:OTH), 0);
select expect_num('the first-class email went to exactly the members with exactly 1 class',
  (select count(*) from notifications n join members m on m.id = n.member_id
    where n.template_key = 'wrapped_ready_first' and m.id::text like 'f1580000%'
      and (select (t_fig(m.id) ->> 'classes')::int) <> 1), 0);
select expect_num('and the full email to nobody with 1 class',
  (select count(*) from notifications n join members m on m.id = n.member_id
    where n.template_key = 'wrapped_ready' and m.id::text like 'f1580000%'
      and (select (t_fig(m.id) ->> 'classes')::int) < 2), 0);
select expect_num('one email each', (select count(*) from notifications n where n.template_key in ('wrapped_ready', 'wrapped_ready_first')
    and n.studio_id = :A), 4);
select expect_num('nothing is left unfilled in any of them',
  (select coalesce(sum(t_unfilled(m.id)), 0) from members m where m.id in (:M1, :M2, :M3, :M4)), 0);

-- ---- the revealed figure
select expect_text('M1: the stored figure is the Wrapped figure', t_payload(:M1) ->> 'classes', t_fig(:M1) ->> 'classes');
select expect_true('M1: the figure is the large one in the box, with its caption',
  t_html(:M1) ~ ('font-size:64px[^>]*>' || (t_fig(:M1) ->> 'classes') || '</div><div[^>]*>classes this season</div>'));
select expect_true('M2: the box shows the date of the first class',
  t_html(:M2) ~ ('font-size:64px[^>]*>' || to_char((t_fig(:M2) ->> 'first_class_date')::date, 'FMDD Mon') || '</div><div[^>]*>the day it all started</div>'));
select expect_true('the plain text carries the same figure and the link',
  t_txt(:M1) like E'%We''ll give you one for free\n3\nclasses this season%'
  and t_txt(:M1) like '%Open my year-end Wrapped 🎀: https://f158-a.studiior.app/wrapped%'
  and t_txt(:M2) like E'%We''ll give you one for free\n' || (t_tok(:M2) ->> 'first_class_date') || E'\nthe day it all started%');
select expect_text('the subject', t_sub(:M1), 'Maxi, open your year-end Wrapped with Gift Studio');
select expect_text('the first-class subject', t_sub(:M2), 'Solo, open your year-end Wrapped with Gift Studio');

-- ---- the covered lines
select expect_true('M1: all four lines, in order',
  t_txt(:M1) like E'%The rest is still wrapped:\n🔥 You burned ??? flames\n💗 Your #1 coach is ???\n✨ Your persona: The ???\n🎀 You are Day One #???\n%');
select expect_true('M2: three lines, worded for one class, with no persona line',
  t_txt(:M2) like E'%The rest is still wrapped:\n🔥 You burned ??? flames in one class\n💗 Your first coach was ???\n🎀 You are Day One #???\n%'
  and t_txt(:M2) not like '%persona%' and t_html(:M2) not like '%persona%');
select expect_true('M4: no flames line and no coach line',
  t_txt(:M4) like E'%The rest is still wrapped:\n✨ Your persona: The ???\n🎀 You are Day One #???\n%'
  and t_html(:M4) not like '%burned%' and t_html(:M4) not like '%coach%');
select expect_num('M1: four rows in the HTML', (select count(*) from regexp_matches(t_html(:M1), '<tr data-gift="line"', 'g')), 4);
select expect_num('M2: three rows', (select count(*) from regexp_matches(t_html(:M2), '<tr data-gift="line"', 'g')), 3);
select expect_num('M4: two rows', (select count(*) from regexp_matches(t_html(:M4), '<tr data-gift="line"', 'g')), 2);
select expect_num('every row holds a bar', (select count(*) from regexp_matches(t_html(:M1), '<tr data-gift="line"><td[^>]*>[^<]*<span style="display:inline-block', 'g')), 4);

-- ---- no covered answer anywhere
create or replace function t_all(p_who uuid) returns text language sql stable as $$
  select t_sub(p_who) || E'\n' || t_txt(p_who) || E'\n' || t_html(p_who) || E'\n' || t_payload(p_who)::text $$;
select expect_true('no coach name, persona, class type or other member in any member email, text, HTML or stored message',
  not exists (select 1 from members m where m.id in (:M1, :M2, :M3, :M4)
                and t_all(m.id) ~* ('quilla|bram|zeno|morning|mover|zebraflow|stillness|'
                    || (select string_agg(o.first_name, '|') from members o where o.id::text like 'f1580000%' and o.id <> m.id))));
select expect_true('no flames figure and no Day One number: the words are followed by a bar or ???, never a digit',
  not exists (select 1 from members m where m.id in (:M1, :M2, :M3, :M4)
                and (t_txt(m.id) ~ 'burned [0-9]|Day One #[0-9]' or t_html(m.id) ~ 'burned [0-9]|Day One #[0-9]')));
-- The stored message also holds the date of her first class, which is counted
-- back from today and reads "21 Nov" on 30 and 31 December. That date is a
-- revealed figure, not the flames, so it is left out of this search.
select expect_true('M1 burned 21 flames and that figure is nowhere in her email',
  (t_fig(:M1) ->> 'flames') = '21'
  and (t_sub(:M1) || E'\n' || t_txt(:M1) || E'\n' || t_html(:M1) || E'\n'
       || (t_payload(:M1) - 'first_class_date')::text) !~ '[^0-9]21[^0-9a-f-]');
select expect_true('the only digits in the visible words of M1''s email are her class count and the offer',
  regexp_replace(regexp_replace(regexp_replace(t_txt(:M1), 'https?://[^\s]+', '', 'g'), '15% off|72 hours|#1 coach', '', 'g'), '[^0-9]', '', 'g') = '3');

-- ---- the banner and the button
select expect_true('the banner is the season''s image, first thing in the card, in place of the logo strip',
  t_html(:M1) ~ 'border-radius:12px"><tr><td style="padding:0 0 10px 0"><a href="https://f158-a.studiior.app/wrapped"[^>]*><img src="https://f158-a.example.com/wrapped-email/member.jpg" width="600" alt="Tap to play your year-end Wrapped"'
  and position('margin:16px 0 4px' in t_html(:M1)) = 0);
select expect_true('the banner and the button go to the same place, and nothing else does',
  (t_links(t_html(:M1)))[1] = 'https://f158-a.studiior.app/wrapped'
  and (select count(*) from unnest(t_links(t_html(:M1))) u where u = 'https://f158-a.studiior.app/wrapped') = 2
  and t_html(:M1) ~ '<a href="https://f158-a.studiior.app/wrapped" style="[^"]*">Open my year-end Wrapped 🎀</a>');
select expect_text('the other links are the unsubscribe link and the email choices',
  array_to_string((t_links(t_html(:M1)))[3:4], ' '),
  (t_payload(:M1) ->> 'unsubscribe_url') || ' https://f158-a.studiior.app/settings');
select expect_true('the wrapped link is the stored one', t_payload(:M1) ->> 'wrapped_url' = 'https://f158-a.studiior.app/wrapped');

-- ---- the offer box
select expect_true('M1 will see the ticket: the dark box, just above the button',
  t_html(:M1) ~ '<table data-gift="box"[^>]*><tr><td[^>]*><strong>One more surprise: a Wrapped-only 15% off is waiting inside.</strong> It starts the moment you open it and lasts 72 hours.</td></tr></table>\s*<table role="presentation" align="center"'
  and t_txt(:M1) like '%One more surprise: a Wrapped-only 15\% off is waiting inside. It starts the moment you open it and lasts 72 hours.%');
select expect_true('M2 (1 class) will see it too', t_html(:M2) like '%data-gift="box"%One more surprise%');
select expect_true('M3 has a pack that runs on: no box, no offer words, no gap',
  t_html(:M3) not like '%data-gift="box"%' and t_html(:M3) not like '%surprise:%' and t_txt(:M3) not like '%One more surprise%'
  and t_html(:M3) not like '%off is waiting%' and t_txt(:M3) !~ E'\n\n\n');
select expect_text('the box is in exactly the emails of members who will see the ticket',
  (select string_agg(right(m.id::text, 1), ',' order by m.id) from members m
    where m.id in (:M1, :M2, :M3, :M4) and t_html(m.id) like '%data-gift="box"%'),
  (select string_agg(right(o.member_id::text, 1), ',' order by o.member_id) from wrapped_offer_members_run(:A, :SA) o
    where o.member_id in (:M1, :M2, :M3, :M4)));

-- ---- the frame and the voice
select expect_true('no em dash, no unfilled placeholder, no composer marker in any member email',
  not exists (select 1 from members m where m.id in (:M1, :M2, :M3, :M4)
                and (t_txt(m.id) ~ '—|\{|\}|:::' or t_html(m.id) ~ '—|\{[a-z_]+\}|:::' or t_sub(m.id) ~ '—|\{')));
select expect_true('the member email keeps its unsubscribe line',
  t_txt(:M1) like '%Unsubscribe: https://f158-a.studiior.app/unsubscribe/%' and t_html(:M1) like '%>Unsubscribe</a>%');
select expect_true('a blank line between paragraphs in the plain text',
  t_txt(:M1) like E'Hi Maxi,\n\nWe wrapped up your whole year at Gift Studio, and there are a few surprises inside.\n\nWe''ll give you one for free%');

-- =============================================================================
-- 4. Pause, resume and a second publish tell nobody twice
-- =============================================================================
select expect_num('M1 has one email and one push', t_emails(:M1) + (select count(*) from push_outbox o where o.user_id = :M1 and o.payload ->> 'url' like '%/wrapped'), 2);
select expect_text('pause', t_as(:UOWNER, format('select (wrapped_set_status(%L, %L, false)) ->> %L', :SA, 'pause', 'status')), 'paused');
select expect_text('resume', t_as(:UOWNER, format('select (wrapped_set_status(%L, %L, false)) ->> %L', :SA, 'resume', 'status')), 'published');
select expect_num('still one email each to go after pause and resume (the held ones were cancelled and queued again)',
  (select count(*) from notifications n where n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.studio_id = :A
      and n.status = 'scheduled'), 4);
select expect_num('and never two to go for one member',
  (select count(*) from (select 1 from notifications n where n.template_key in ('wrapped_ready', 'wrapped_ready_first')
      and n.studio_id = :A and n.status = 'scheduled' group by n.member_id having count(*) > 1) d), 0);
select expect_num('one send row per member and channel',
  (select count(*) from (select 1 from wrapped_sends x where x.season_id = :SA group by x.member_id, x.channel having count(*) > 1) d), 0);
select expect_true('a resumed email still carries the gift data and the same figure',
  t_payload(:M1) -> 'wrapped_gift' ->> 'offer' = 'true' and t_payload(:M1) ->> 'classes' = '3'
  and t_html(:M1) like '%data-gift="line"%');
select expect_true('queueing again sends nothing more', (select (wrapped_queue_run(:SA, false) ->> 'emails')::int) = 0);

-- =============================================================================
-- 5. The other studio: no banner image, no offer
-- =============================================================================
select expect_text('the other owner publishes',
  t_as(:UOWNERB, format('select (wrapped_set_status(%L, %L, false)) ->> %L', :SB, 'publish', 'status')), 'published');
select expect_text('Olli has exactly 1 class: the first-class email', t_key(:OTH), 'wrapped_ready_first');
select expect_true('no image: the plain banner, the season name and headline as real text, a play symbol, linked to the Wrapped',
  t_html(:OTH) not like '%<img%'
  and t_html(:OTH) ~ '<td style="padding:0 0 10px 0"><table[^>]*><tr><td align="center" bgcolor="#F0127A"[^>]*><a href="https://f158-b.studiior.app/wrapped"[^>]*title="Tap to play your year-end Wrapped"'
  and t_html(:OTH) like '%>Plain Wrapped</span>%' and t_html(:OTH) like '%>Your year-end Wrapped is here</span>%'
  and t_html(:OTH) like '%&#9654;%');
select expect_true('the plain banner and the button go to the same place',
  (select count(*) from unnest(t_links(t_html(:OTH))) u where u = 'https://f158-b.studiior.app/wrapped') = 2);
select expect_true('no offer at this studio: no box', t_html(:OTH) not like '%data-gift="box"%' and t_txt(:OTH) not like '%One more surprise%');
select expect_true('nothing of studio A is in it', t_all(:OTH) !~* 'gift studio|maxi|solo|pax|rene|quilla|bram|f158-a');

-- =============================================================================
-- 6. The coach email
-- =============================================================================
select expect_text('the owner publishes to coaches',
  t_as(:UOWNER, format('select (wrapped_coach_set_status(%L, %L, false)) ->> %L', :SA, 'publish', 'coach_status')), 'published');
select expect_num('C1 one email', t_emails(:UC1), 1);
select expect_num('C2 one email', t_emails(:UC2), 1);
select expect_text('the coach subject', t_sub(:UC1), 'Quilla, open your year-end Wrapped with Gift Studio');
select expect_text('the stored figure is the coach Wrapped figure', t_payload(:UC1) ->> 'classes',
  (wrapped_coach_card_run(:A, :SA, :C1, now()) -> 'figures' ->> 'classes_taught'));
select expect_true('C1: 4 classes taught, large, with its caption',
  t_html(:UC1) ~ 'font-size:64px[^>]*>4</div><div[^>]*>classes taught this season</div>');
select expect_true('C2: one class is worded in the singular',
  t_html(:UC2) ~ 'font-size:64px[^>]*>1</div><div[^>]*>class taught this season</div>'
  and t_txt(:UC2) like E'%We''ll give you one for free\n1\nclass taught this season%');
select expect_true('C1: the four coach lines, with three bars for three regulars',
  t_txt(:UC1) like E'%The rest is still wrapped:\n💪🏻 You moved ??? members\n✨ Your signature class is ???\n💗 Your regulars: ??? ??? ???\n🔥 Your coach persona: The ???\n%'
  and (select count(*) from regexp_matches(t_html(:UC1), 'repeating-linear-gradient', 'g')) = 6);
select expect_true('C2 has no regular: no regulars line at all',
  t_txt(:UC2) not like '%regulars%' and t_html(:UC2) not like '%regulars%'
  and (select count(*) from regexp_matches(t_html(:UC2), '<tr data-gift="line"', 'g')) = 3);
select expect_true('no regular''s name, no class type, no persona, no member count in the coach email or its stored message',
  t_all(:UC1) !~* 'maxi|pax|noemail|solo|rene|zebraflow|stillness|mover|bram'
  and t_txt(:UC1) !~ 'moved [0-9]' and not (t_payload(:UC1) ?| array['regular_1', 'signature_type', 'persona']));
select expect_true('the coach has no banner image here: the plain banner, linked to the coach Wrapped, as the button is',
  t_html(:UC1) not like '%<img%'
  and (select count(*) from unnest(t_links(t_html(:UC1))) u where u = 'https://f158-a.studiior.app/instructor/wrapped') = 2);
update wrapped_seasons set coach_email_banner_url = 'https://f158-a.example.com/wrapped-email/coach.jpg' where id = :SA;
select expect_true('a queued email keeps the banner it was queued with', t_html(:UC1) not like '%<img%');
select expect_true('the coach sign-off, with a blank line between its two lines, and no offer or unsubscribe',
  t_txt(:UC1) like E'%\n\nThank you!\n\nGift Studio\n%' and t_txt(:UC1) not like '%One more surprise%' and t_txt(:UC1) not like '%Unsubscribe%'
  and t_txt(:UC1) !~ '—|\{|:::' and t_html(:UC1) !~ '—|\{[a-z_]+\}');
select expect_text('pause coaches', t_as(:UOWNER, format('select (wrapped_coach_set_status(%L, %L, false)) ->> %L', :SA, 'pause', 'coach_status')), 'paused');
select expect_text('resume coaches', t_as(:UOWNER, format('select (wrapped_coach_set_status(%L, %L, false)) ->> %L', :SA, 'resume', 'coach_status')), 'published');
select expect_num('still one email to go per coach',
  (select count(*) from notifications n where n.template_key = 'wrapped_coach_ready' and n.studio_id = :A and n.status = 'scheduled'), 2);
select expect_true('an email held and queued again is built afresh, with the banner the season has now',
  t_html(:UC1) like '%<img src="https://f158-a.example.com/wrapped-email/coach.jpg" width="600" alt="Tap to play your year-end Wrapped"%'
  and (select count(*) from unnest(t_links(t_html(:UC1))) u where u = 'https://f158-a.studiior.app/instructor/wrapped') = 2);
select expect_true('queueing coaches again sends nothing more', (select (wrapped_coach_queue_run(:SA, false) ->> 'emails')::int) = 0);

-- =============================================================================
-- 7. Preview the email: exactly the queued email, written nowhere
-- =============================================================================
create or replace function t_prev(p_user uuid, p_season uuid, p_kind text, p_id uuid) returns jsonb language plpgsql as $$
declare r text;
begin
  r := t_as(p_user, format('select wrapped_email_preview(%L, %L, %L)::text', p_season, p_kind, p_id));
  return case when r like 'ERR %' then jsonb_build_object('err', r) else r::jsonb end;
end $$;
select expect_true('the member preview is the queued email: subject, HTML and text',
  (select p ->> 'subject' = t_sub(:M1) and p ->> 'html' = t_html(:M1) and p ->> 'text' = t_txt(:M1)
     from (select t_prev(:UOWNER, :SA, 'member', :M1) as p) x));
select expect_true('the first-class preview is the queued first-class email',
  (select p ->> 'template_key' = 'wrapped_ready_first' and p ->> 'html' = t_html(:M2) and p ->> 'text' = t_txt(:M2)
     from (select t_prev(:UMGR, :SA, 'member', :M2) as p) x));
select expect_true('the coach preview is the queued coach email',
  (select p ->> 'subject' = t_sub(:UC1) and p ->> 'html' = t_html(:UC1) and p ->> 'text' = t_txt(:UC1)
     from (select t_prev(:UOWNER, :SA, 'coach', :C1) as p) x));
select expect_true('the preview says who would not be emailed, and still shows the email',
  (select p ->> 'will_send' = 'false' and p ->> 'template_key' = 'wrapped_ready' and p ->> 'html' like '%data-gift="line"%'
     from (select t_prev(:UOWNER, :SA, 'member', :M5) as p) x));
select expect_true('it says whether the offer box is there, and which lines',
  (select p ->> 'offer_box' = 'true' and p -> 'lines' = '["bar_coach", "bar_dayone", "bar_flames", "bar_persona"]'::jsonb
     from (select t_prev(:UOWNER, :SA, 'member', :M1) as p) x)
  and (select p ->> 'offer_box' = 'false' from (select t_prev(:UOWNER, :SA, 'member', :M3) as p) x));
select expect_text('front desk cannot preview', t_prev(:UDESK, :SA, 'member', :M1) ->> 'err', 'ERR PT403');
select expect_text('a coach cannot preview', t_prev(:UC1, :SA, 'coach', :C1) ->> 'err', 'ERR PT403');
select expect_text('a member cannot preview her own', t_prev(:M1, :SA, 'member', :M1) ->> 'err', 'ERR PT403');
select expect_text('another studio''s owner cannot preview', t_prev(:UOWNERB, :SA, 'member', :M1) ->> 'err', 'ERR PT403');
select expect_text('a stranger cannot preview', t_prev(:UNOBODY, :SA, 'member', :M1) ->> 'err', 'ERR PT403');
select expect_text('anon cannot preview', t_anon(format('select wrapped_email_preview(%L, %L, %L)::text', :SA, 'member', :M1)), 'ERR 42501');
select expect_text('a member of another studio is not found in this season', t_prev(:UOWNER, :SA, 'member', :OTH) ->> 'err', 'ERR PT404');
select expect_text('an unknown kind is refused', t_prev(:UOWNER, :SA, 'pet', :M1) ->> 'err', 'ERR PT422');
select expect_text('an unknown season is refused', t_prev(:UOWNER, 'f1580000-0000-0000-0000-00000000dead', 'member', :M1) ->> 'err', 'ERR PT403');
select expect_true('a preview is read-only by declaration', (select provolatile = 's' from pg_proc where proname = 'wrapped_email_preview'));
select expect_num('previews queued nothing',
  (select count(*) from notifications n where n.template_key like 'wrapped%' and n.studio_id = :A and n.status = 'scheduled'), 6);

-- =============================================================================
-- 8. The two test emails are samples and say so
-- =============================================================================
select expect_text('the manager sends herself the member test',
  t_as(:UMGR, format('select (wrapped_send_test(%L)) ->> %L', :SA, 'sample')), 'true');
create or replace function t_test(p_prefix text) returns uuid language sql stable as $$
  select n.id from notifications n where n.dedupe_key like p_prefix || '%' order by n.created_at desc, n.id limit 1 $$;
select expect_true('it goes to the sender only', (select n.payload ->> 'to_email' = 'f158-mgr@example.com' and n.member_id is null
   from notifications n where n.id = t_test('wrapped_test:')));
select expect_true('the subject says it is a sample',
  (select r.subject like '[Sample] %open your year-end Wrapped with Gift Studio' from render_notification(t_test('wrapped_test:')) r));
select expect_true('the email says the figures are samples, above the banner and first in the plain text',
  (select r.html_body ~ 'padding:0 0 10px 0"><div[^>]*>Sample email. The figure and the covered lines are examples.</div><a href='
      and r.text_body like 'Sample email. The figure and the covered lines are examples, not anyone''s real Wrapped.%'
      and r.html_body ~ 'font-size:64px[^>]*>12</div>' and coalesce(array_length(r.stripped, 1), 0) = 0
      and (select count(*) from regexp_matches(r.html_body, '<tr data-gift="line"', 'g')) = 4
      and r.html_body like '%data-gift="box"%'
     from render_notification(t_test('wrapped_test:')) r));
select expect_text('the owner sends herself the coach test',
  t_as(:UOWNER, format('select (wrapped_coach_send_test(%L)) ->> %L', :SA, 'sample')), 'true');
select expect_true('the coach test is a sample, says so, and shows the coach layout',
  (select r.subject like '[Sample] %' and r.html_body like '%Sample email. The figure and the covered lines are examples.%'
      and r.html_body ~ 'font-size:64px[^>]*>24</div><div[^>]*>classes taught this season</div>'
      and (select count(*) from regexp_matches(r.html_body, 'repeating-linear-gradient', 'g')) = 6
      and r.html_body not like '%data-gift="box"%' and coalesce(array_length(r.stripped, 1), 0) = 0
     from render_notification(t_test('wrapped_coach_test:')) r));
select expect_text('front desk cannot send a test', t_as(:UDESK, format('select wrapped_send_test(%L)::text', :SA)), 'ERR PT403');
select expect_true('no member and no coach was sent a test',
  not exists (select 1 from notifications n where n.dedupe_key like 'wrapped%test:%' and (n.member_id is not null or n.user_id is not null)));

-- =============================================================================
-- 9. Every other email keeps the ordinary frame
-- =============================================================================
select expect_num('with no gift data, every template in the app is drawn in the ordinary frame: the logo strip, no banner, no gift markup',
  (select count(*) from notification_templates t
     cross join lateral render_email(:A, t.key, 'member', t.subject, t.text_body, t.html_body,
                                     template_sample_context(:A, 'f158-preview@example.com', 'Sam'), 'Sam', null) r
    where t.key not in ('wrapped_ready', 'wrapped_ready_first', 'wrapped_coach_ready')
      and (position('margin:16px 0 4px"></div></td></tr>' in r.html_body) = 0
           or r.html_body like '%data-gift%' or r.html_body like '%padding:0 0 10px 0%'
           or r.html_body like '%repeating-linear-gradient%')), 0);
select expect_true('an ordinary email given an empty or wrong-shaped gift value is drawn exactly as without it',
  (select a.html_body = b.html_body and a.text_body = b.text_body and a.subject = b.subject and a.html_body = c.html_body
     from render_email(:A, 'booking_confirmed', 'member', 'S {first_name}', 'Hi {first_name}', '<p>Hi {first_name}</p>', '{}'::jsonb, 'Sam', null) a,
          render_email(:A, 'booking_confirmed', 'member', 'S {first_name}', 'Hi {first_name}', '<p>Hi {first_name}</p>', '{"wrapped_gift": "x"}'::jsonb - 'wrapped_gift', 'Sam', null) b,
          render_email(:A, 'booking_confirmed', 'member', 'S {first_name}', 'Hi {first_name}', '<p>Hi {first_name}</p>', '{"wrapped_gift": null}'::jsonb, 'Sam', null) c));
select expect_num('more than two hundred other templates were checked',
  (select (count(*) > 200)::int from notification_templates), 1);
select expect_true('the three Wrapped emails are stored as the composer writes them',
  (select count(*) = 3 from notification_templates where key in ('wrapped_ready', 'wrapped_ready_first', 'wrapped_coach_ready')
      and text_body like '%::: gift%' and text_body like '%::: wrapped%' and html_body like '%data-gift="line"%'
      and subject = '{first_name}, open your year-end Wrapped with {studio_name}'));
-- the Templates page draws a Wrapped template with the app's ordinary sample data
select expect_true('on the Templates page a Wrapped email is drawn as the sample: banner, figure, bars, offer box, and it says so',
  (select r.html_body like '%Sample email. The figure and the covered lines are examples.%'
      and r.html_body ~ 'font-size:64px[^>]*>12</div>'
      and (select count(*) from regexp_matches(r.html_body, '<tr data-gift="line"', 'g')) = 4
      and r.html_body like '%data-gift="box"%15\% off%72 hours%'
      and r.html_body like '%<img src="https://f158-a.example.com/wrapped-email/member.jpg"%'
      and r.html_body !~ '\{[a-z_]+\}' and r.text_body like '%??? flames%'
      and not (r.stripped && array['classes', 'wrapped_url', 'bar_flames', 'offer_pct'])
     from notification_templates t
     cross join lateral render_email(:A, t.key, 'member', t.subject, t.text_body, t.html_body,
                                     template_sample_context(:A, 'f158-preview@example.com', 'Sam'), 'Sam', null) r
    where t.key = 'wrapped_ready'));
select expect_true('the coach template too, and at a studio with no offer the box is left out',
  (select r.html_body ~ 'font-size:64px[^>]*>24</div><div[^>]*>classes taught this season</div>'
      and (select count(*) from regexp_matches(r.html_body, 'repeating-linear-gradient', 'g')) = 6
     from notification_templates t
     cross join lateral render_email(:A, t.key, 'instructor', t.subject, t.text_body, t.html_body,
                                     template_sample_context(:A, 'f158-preview@example.com', 'Sam'), 'Sam', null) r
    where t.key = 'wrapped_coach_ready')
  and (select r.html_body not like '%data-gift="box"%' and r.html_body like '%Sample email.%' and r.html_body ~ '4 Dec</div>'
      and r.html_body not like '%persona%' and (select count(*) from regexp_matches(r.html_body, '<tr data-gift="line"', 'g')) = 3
     from notification_templates t
     cross join lateral render_email(:B, t.key, 'member', t.subject, t.text_body, t.html_body,
                                     template_sample_context(:B, 'f158-preview@example.com', 'Sam'), 'Sam', null) r
    where t.key = 'wrapped_ready_first'));
select expect_true('a message that carries its own Wrapped link is never given sample data',
  (select r.html_body not like '%Sample email%' and r.html_body not like '%font-size:64px;%>12<%'
     from notification_templates t
     cross join lateral render_email(:A, t.key, 'member', t.subject, t.text_body, t.html_body,
                                     '{"wrapped_url": "https://f158-a.studiior.app/wrapped", "classes": "5"}'::jsonb, 'Sam', null) r
    where t.key = 'wrapped_ready'));
select expect_true('and no queued Wrapped email says it is a sample',
  not exists (select 1 from notifications n, render_notification(n.id) r
               where n.template_key in ('wrapped_ready', 'wrapped_ready_first', 'wrapped_coach_ready')
                 and (n.member_id is not null or n.user_id is not null) and n.status = 'scheduled'
                 and (r.html_body like '%Sample email%' or r.text_body like '%Sample email%' or r.subject like '%Sample%')));
select expect_true('the two pushes are untouched',
  (select count(*) = 2 from notification_templates where key in ('wrapped_ready_push', 'wrapped_coach_ready_push')
      and text_body not like '%:::%' and subject not like '%year-end%'));

-- =============================================================================
-- 10. Grants, and the anon surface
-- =============================================================================
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_text('signed-in people reach exactly these twenty-four (one more in build 6b)',
  (select string_agg(p.proname, ',' order by p.proname) from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')),
  'my_coach_wrapped,my_coach_wrapped_extras,my_coach_wrapped_home,my_wrapped,my_wrapped_extras,my_wrapped_home,my_wrapped_open,my_wrapped_selling,wrapped_admin,wrapped_coach_admin,wrapped_coach_preview_extras,wrapped_coach_send_test,wrapped_coach_set_goal,wrapped_coach_set_status,wrapped_eligible_members,wrapped_email_preview,wrapped_preview,wrapped_preview_extras,wrapped_preview_selling,wrapped_save_settings,wrapped_send_test,wrapped_set_coach_image,wrapped_set_font,wrapped_set_status');
select expect_true('the seven helpers, the two queues and render_email are closed to every client role',
  not exists (select 1 from pg_proc p where p.pronamespace='public'::regnamespace
      and p.proname in ('wrapped_gift_bar_html', 'wrapped_gift_banner_html', 'wrapped_gift_apply_run', 'wrapped_email_tokens_run',
                        'wrapped_coach_email_tokens_run', 'wrapped_email_sample_run', 'wrapped_email_template_sample_run', 'wrapped_queue_run',
                        'wrapped_coach_queue_run', 'render_email')
      and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))));
select expect_text('a signed-in person cannot read another member''s gift data',
  t_as(:M1, format('select count(*) from wrapped_email_tokens_run(%L, %L)', :A, :SA)), 'ERR 42501');
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace='public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_6b_test: all checks passed'; end $$;
