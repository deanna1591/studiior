-- =============================================================================
-- Decision 152, build 5: the two email lines.
-- UUID space: f156.
--
-- Covers: a member with exactly 1 class gets wrapped_ready_first, whose line
-- reads "You took your first class ..." in place of the "completed" sentence;
-- {offer_line} is filled only for a member who will see the offer ticket (1
-- class, no active paid plan, or a paid plan ending within 14 days of the
-- season end that does not renew by itself), with the season's own percent and
-- hours; it is empty for a member with a pack that runs on, for a plan that
-- renews by itself, once the member's offer has started and when the season
-- has no offer, and an empty line leaves no gap and no unfilled token; the
-- push is unchanged; Pause and Resume keep the template; the test email picks
-- the template by the sender's own count and shows the line; the two helpers
-- are closed; the two re-issued functions keep their grants; anon stays SIXTEEN.
--
-- The season ended yesterday, so publishing it is the ordinary publish.
-- =============================================================================
\set A   '''f1560000-0000-0000-0000-000000000001'''
\set B   '''f1560000-0000-0000-0000-000000000002'''
\set LOC '''f1560000-0000-0000-0000-00000000000c'''
\set SA  '''f1560000-0000-0000-0000-0000000005a1'''
\set SB  '''f1560000-0000-0000-0000-0000000005b1'''
\set M1  '''f1560000-0000-0000-0000-00000000a001'''
\set M2  '''f1560000-0000-0000-0000-00000000a002'''
\set M3  '''f1560000-0000-0000-0000-00000000a003'''
\set M4  '''f1560000-0000-0000-0000-00000000a004'''
\set M5  '''f1560000-0000-0000-0000-00000000a005'''
\set M6  '''f1560000-0000-0000-0000-00000000a006'''
\set M7  '''f1560000-0000-0000-0000-00000000a007'''
\set OTH '''f1560000-0000-0000-0000-00000000a00b'''
\set C1  '''f1560000-0000-0000-0000-0000000d00d1'''
\set UOWNER  '''f1560000-0000-0000-0000-0000000000a1'''
\set UOWNERB '''f1560000-0000-0000-0000-0000000000b1'''
\set P10   '''f1560000-0000-0000-0000-0000000cc010'''
\set PM    '''f1560000-0000-0000-0000-0000000cc008'''
\set PB    '''f1560000-0000-0000-0000-0000000cc0b0'''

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
create or replace function t_k(p_studio int, p_n int) returns uuid language sql as $$
  select ('f1560000-0000-0000-0000-0000000e' || p_studio::text || lpad(p_n::text, 3, '0'))::uuid $$;
create or replace function t_cls(p_studio uuid, p_s int, p_n int, p_days_ago int) returns uuid language plpgsql as $$
declare v_room uuid := ('f1560000-0000-0000-0000-0000000b' || p_s::text || lpad(p_n::text, 3, '0'))::uuid;
        v_start timestamptz := date_trunc('hour', now()) - make_interval(days => p_days_ago);
begin
  insert into rooms (id, studio_id, location_id, name, capacity)
  select v_room, p_studio, l.id, 'Room ' || p_n, 20 from locations l where l.studio_id = p_studio limit 1;
  insert into class_occurrences
    (id, studio_id, class_type_id, location_id, room_id, instructor_id, name, starts_at, ends_at,
     capacity, booked_count, status, hidden_from_members)
  select t_k(p_s, p_n), p_studio, ct.id, l.id, v_room, null, 'Class',
         v_start, v_start + interval '50 minutes', 6, 0, 'scheduled', false
    from class_types ct, locations l where ct.studio_id = p_studio and l.studio_id = p_studio limit 1;
  return t_k(p_s, p_n);
end $$;
create or replace function t_book(p_studio uuid, p_s int, p_n int, p_member uuid) returns void language plpgsql as $$
begin
  insert into bookings (studio_id, occurrence_id, member_id, status, booked_at, provisional)
  values (p_studio, t_k(p_s, p_n), p_member, 'attended', now() - interval '90 days', false);
end $$;
-- The email queued for a member: its template, and its rendered parts.
create or replace function t_key(p_member uuid) returns text language sql stable as $$
  select string_agg(n.template_key, ',' order by n.created_at, n.id) from notifications n
   where n.member_id = p_member and n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.status = 'scheduled' $$;
create or replace function t_txt(p_member uuid) returns text language sql stable as $$
  select r.text_body from notifications n, render_notification(n.id) r
   where n.member_id = p_member and n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.status = 'scheduled' $$;
create or replace function t_html(p_member uuid) returns text language sql stable as $$
  select r.html_body from notifications n, render_notification(n.id) r
   where n.member_id = p_member and n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.status = 'scheduled' $$;
create or replace function t_unfilled(p_member uuid) returns int language sql stable as $$
  select coalesce(array_length(r.stripped, 1), 0) from notifications n, render_notification(n.id) r
   where n.member_id = p_member and n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.status = 'scheduled' $$;

-- --- Fixtures ----------------------------------------------------------------
insert into auth.users (id) values
  (:UOWNER), (:UOWNERB), (:M1), (:M2), (:M3), (:M4), (:M5), (:M6), (:M7), (:OTH);
insert into profiles (id, email)
select id, 'f156-' || right(id::text, 4) || '@example.com' from auth.users where id::text like 'f1560000%';
update profiles set full_name = 'Dee Owner' where id = :UOWNER;
update profiles set full_name = 'Mara Seven' where id = :M7;
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:A,'Lines Studio','f156-a','Asia/Manila','PHP','PH','active'),
  (:B,'Plain Studio','f156-b','Asia/Manila','PHP','PH','active');
insert into studio_settings (studio_id, opened_on, require_waiver) values (:A, null, false), (:B, null, false);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('f1560000-0000-0000-0000-0000000aa0a1',:A,:UOWNER,'f156-owner@example.com','owner','active'),
  ('f1560000-0000-0000-0000-0000000aa0a7',:A,:M7,'f156-m7@example.com','manager','active'),
  ('f1560000-0000-0000-0000-0000000aa0b1',:B,:UOWNERB,'f156-ownerb@example.com','owner','active');
-- Members use their user id as their member id. Made-up people only.
--  M1 three classes, no plan                     the email, WITH the offer line
--  M2 one class                                  the first-class email, WITH the line
--  M3 two classes, a pack that runs on           the email, no line
--  M4 two classes, a pack ending in 5 days       the email, WITH the line
--  M5 two classes, a card plan that renews       the email, no line
--  M6 one class, with a pack that runs on        the first-class email, WITH the line (1 class)
--  M7 the manager, one class of her own          no member email; her test is the first-class one
--  OTH two classes at the studio with no offer   the email, no line
insert into members (id, studio_id, first_name, last_name, email, status, user_id, marketing_opt_in) values
  (:M1,:A,'Maxi','One','f156-m1@example.com','active',:M1,true),
  (:M2,:A,'Solo','Two','f156-m2@example.com','active',:M2,true),
  (:M3,:A,'Pax','Three','f156-m3@example.com','active',:M3,true),
  (:M4,:A,'Rene','Four','f156-m4@example.com','active',:M4,true),
  (:M5,:A,'Cara','Five','f156-m5@example.com','active',:M5,true),
  (:M6,:A,'Uno','Six','f156-m6@example.com','active',:M6,true),
  (:M7,:A,'Mara','Seven','f156-m7@example.com','active',:M7,true),
  (:OTH,:B,'Olli','Other','f156-oth@example.com','active',:OTH,true);
insert into locations (id, studio_id, name, is_primary) values
  (:LOC,:A,'Main',true), ('f1560000-0000-0000-0000-00000000000d',:B,'Main',true);
insert into class_types (id, studio_id, name, duration_minutes, default_capacity, burn_rate) values
  ('f1560000-0000-0000-0000-0000000000c1',:A,'Flow',50,6,2),
  ('f1560000-0000-0000-0000-0000000000c2',:B,'Flow',50,6,2);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status, sort_order) values
  (:P10,:A,'10-Class Pack','class_pack',850000,'PHP',10,90,'public','active',1),
  (:PB,:B,'B Pack','class_pack',500000,'PHP',5,60,'public','active',1);
insert into membership_plans (id, studio_id, name, type, price_cents, currency, billing_interval, billing_interval_count, visibility, status, sort_order) values
  (:PM,:A,'8 Classes Monthly','recurring',600000,'PHP','month',1,'public','active',2);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, credits_remaining) values
  (:A,:M3,:P10,'active',850000,'PHP',current_date - 20, current_date + 60, 7),
  (:A,:M4,:P10,'active',850000,'PHP',current_date - 80, current_date + 5, 2),
  (:A,:M6,:P10,'active',850000,'PHP',current_date - 10, current_date + 70, 9);
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, starts_on, expires_on, renews_on, stripe_subscription_id) values
  (:A,:M5,:PM,'active',600000,'PHP',current_date - 25, current_date + 5, current_date + 5, 'sub_f156_made_up');
insert into wrapped_seasons (id, studio_id, name, starts_on, ends_on, offer_pct, offer_hours, offer_plan_ids) values
  (:SA,:A,'Test Wrapped: Season One', current_date - 56, current_date - 1, 15, 72, array[:P10]::uuid[]),
  (:SB,:B,'Plain Wrapped', current_date - 56, current_date - 1, null, null, null);

select t_cls(:A, 1, 1, 40); select t_cls(:A, 1, 2, 30); select t_cls(:A, 1, 3, 20);
select t_cls(:B, 2, 1, 40); select t_cls(:B, 2, 2, 30);
select t_book(:A, 1, 1, :M1); select t_book(:A, 1, 2, :M1); select t_book(:A, 1, 3, :M1);
select t_book(:A, 1, 2, :M2);
select t_book(:A, 1, 1, :M3); select t_book(:A, 1, 2, :M3);
select t_book(:A, 1, 1, :M4); select t_book(:A, 1, 3, :M4);
select t_book(:A, 1, 2, :M5); select t_book(:A, 1, 3, :M5);
select t_book(:A, 1, 3, :M6);
select t_book(:A, 1, 1, :M7);
select t_book(:B, 2, 1, :OTH); select t_book(:B, 2, 2, :OTH);

-- =============================================================================
-- 1. The offer sentence and who will see the ticket
-- =============================================================================
select expect_text('the sentence carries the season''s own percent and hours', wrapped_offer_line_run(:SA),
  'A Wrapped-only 15% off is waiting inside. It starts the moment you open it and lasts 72 hours.');
select expect_text('a season with no offer has no sentence', wrapped_offer_line_run(:SB), '');
select expect_text('an unknown season has no sentence', wrapped_offer_line_run('f1560000-0000-0000-0000-00000000dead'), '');
select expect_text('exactly the members who will see the ticket: M1 (no plan), M2 and M6 (1 class), M4 (pack ending)',
  (select string_agg(right(member_id::text, 1), ',' order by member_id) from wrapped_offer_members_run(:A, :SA)), '1,2,4,6');
select expect_num('nobody at a studio whose season has no offer', (select count(*) from wrapped_offer_members_run(:B, :SB)), 0);
select expect_num('a season asked for under the wrong studio gives nobody', (select count(*) from wrapped_offer_members_run(:B, :SA)), 0);

-- one hour reads "1 hour"
update wrapped_seasons set offer_hours = 1 where id = :SA;
select expect_true('one hour is worded as 1 hour', wrapped_offer_line_run(:SA) like '%and lasts 1 hour.');
update wrapped_seasons set offer_hours = 72 where id = :SA;
-- an offer whose only plan is archived is no offer
update membership_plans set status = 'archived' where id = :P10;
select expect_text('no active offer plan: no sentence', wrapped_offer_line_run(:SA), '');
select expect_num('and nobody is promised one', (select count(*) from wrapped_offer_members_run(:A, :SA)), 0);
update membership_plans set status = 'active' where id = :P10;

-- =============================================================================
-- 2. Draft: nothing has been queued
-- =============================================================================
select expect_num('draft: no Wrapped email exists',
  (select count(*) from notifications where template_key like 'wrapped_ready%'), 0);

-- =============================================================================
-- 3. Publish: the template and the line for each member
-- =============================================================================
select expect_true('the owner publishes the finished season',
  t_as(:UOWNER, format('select wrapped_set_status(%L, %L)::text', :SA, 'publish')) like '{%');
select expect_true('the other studio''s owner publishes theirs',
  t_as(:UOWNERB, format('select wrapped_set_status(%L, %L)::text', :SB, 'publish')) like '{%');

select expect_text('M1 (3 classes): the usual email', t_key(:M1), 'wrapped_ready');
select expect_text('M2 (1 class): the first-class email', t_key(:M2), 'wrapped_ready_first');
select expect_text('M6 (1 class): the first-class email', t_key(:M6), 'wrapped_ready_first');
select expect_text('M3 (2 classes): the usual email', t_key(:M3), 'wrapped_ready');
select expect_text('M7 (a staff login): no member email', coalesce(t_key(:M7), 'NONE'), 'NONE');
select expect_num('one email each: six at this studio and one at the other',
  (select count(*) from notifications where template_key in ('wrapped_ready', 'wrapped_ready_first') and member_id is not null), 7);

-- the 1-class wording
select expect_true('M2 reads "You took your first class"',
  t_txt(:M2) like '%You took your first class with us this year, and we wrapped it up for you.%');
select expect_true('M2 is not told she "completed 1 class"', t_txt(:M2) not like '%You completed%');
select expect_true('M2''s HTML part says the same',
  t_html(:M2) like '%You took your first class with us this year%' and t_html(:M2) not like '%You completed%');
select expect_true('M1 keeps the usual sentence with her real figure',
  t_txt(:M1) like E'%\n3\nclasses this season%' and t_txt(:M1) not like '%first class with us%');

-- the offer line, for an offer member
select expect_true('M1 (no plan): the offer line, as its own paragraph above the button',
  t_txt(:M1) like E'%\n\nOne more surprise: a Wrapped-only 15\\% off is waiting inside. It starts the moment you open it and lasts 72 hours.\n\nOpen my year-end Wrapped%');
select expect_true('M1''s HTML part carries it as the dark box',
  t_html(:M1) like '%<strong>One more surprise: a Wrapped-only 15\% off is waiting inside.</strong> It starts the moment you open it and lasts 72 hours.%');
select expect_true('M2 (1 class): the offer line', t_txt(:M2) like '%a Wrapped-only 15\% off is waiting inside.%lasts 72 hours.%');
select expect_true('M6 (1 class, even with a pack): the offer line', t_txt(:M6) like '%a Wrapped-only 15\% off is waiting inside.%');
select expect_true('M4 (a pack ending within 14 days): the offer line', t_txt(:M4) like '%a Wrapped-only 15\% off is waiting inside.%');

-- and for everyone else it is empty, with no gap
select expect_true('M3 (a pack that runs on): no offer line', t_txt(:M3) not like '%Wrapped-only%' and t_html(:M3) not like '%Wrapped-only%');
select expect_true('M5 (a plan that renews by itself): no offer line', t_txt(:M5) not like '%Wrapped-only%');
select expect_true('OTH (the season has no offer): no offer line', t_txt(:OTH) not like '%Wrapped-only%');
select expect_true('M3: the blank line is closed, one blank line between paragraphs',
  t_txt(:M3) like E'%You are Day One #???\n\nOpen my year-end Wrapped%' and t_txt(:M3) not like E'%\n\n\n%');
select expect_true('M3: no empty paragraph in the HTML part', t_html(:M3) !~ '<p[^>]*>\s*</p>');
select expect_num('M3: no token was left unfilled', t_unfilled(:M3), 0);
select expect_num('M1: no token was left unfilled', t_unfilled(:M1), 0);
select expect_num('M2: no token was left unfilled', t_unfilled(:M2), 0);
select expect_true('no raw token reaches any member',
  not exists (select 1 from notifications n, render_notification(n.id) r
               where n.template_key in ('wrapped_ready', 'wrapped_ready_first') and n.member_id is not null
                 and (r.text_body ~ '\{[a-z_]+\}' or r.html_body ~ '\{[a-z_]+\}' or r.subject ~ '\{[a-z_]+\}')));
select expect_true('the stored payload holds the line only for the four',
  (select string_agg(right(member_id::text, 1), ',' order by member_id) from notifications
    where template_key in ('wrapped_ready', 'wrapped_ready_first') and coalesce(payload ->> 'offer_line', '') <> '') = '1,2,4,6');
select expect_true('the push carries no offer line and no raw token',
  not exists (select 1 from push_outbox o where o.payload ->> 'url' like '%/wrapped'
               and (o.payload ->> 'body' like '%Wrapped-only%' or o.payload::text ~ '\{[a-z_]+\}')));

-- =============================================================================
-- 4. Once a member's offer has started she is no longer promised one
-- =============================================================================
select expect_true('M2 opens her Wrapped and her offer starts',
  t_as(:M2, format('select (my_wrapped_open(%L) -> %L ->> %L)', :A, 'offer', 'started')) = 'true');
select expect_text('M2 is no longer among those the line is for',
  (select string_agg(right(member_id::text, 1), ',' order by member_id) from wrapped_offer_members_run(:A, :SA)), '1,4,6');

-- =============================================================================
-- 5. Pause and Resume keep the template; nobody is told twice
-- =============================================================================
update notifications set status = 'sent', sent_at = now() where member_id = :M1 and template_key = 'wrapped_ready';
select expect_true('pause', t_as(:UOWNER, format('select wrapped_set_status(%L, %L)::text', :SA, 'pause')) like '{%');
select expect_text('M6''s unsent first-class email is held', coalesce(t_key(:M6), 'NONE'), 'NONE');
select expect_true('resume', t_as(:UOWNER, format('select wrapped_set_status(%L, %L)::text', :SA, 'resume')) like '{%');
select expect_text('M6''s held email goes again as the first-class email, once', t_key(:M6), 'wrapped_ready_first');
select expect_true('and still carries her offer line', t_txt(:M6) like '%a Wrapped-only 15\% off is waiting inside.%');
select expect_true('M2''s held email goes again WITHOUT the line: her offer has already started',
  t_key(:M2) = 'wrapped_ready_first' and t_txt(:M2) not like '%Wrapped-only%');
select expect_num('M1, already told, is not told again',
  (select count(*) from notifications where member_id = :M1 and template_key like 'wrapped_ready%'), 1);

-- =============================================================================
-- 6. The test email
-- =============================================================================
select set_config('t.test1', t_as(:UOWNER, format('select wrapped_send_test(%L)::text', :SA)), false);
select expect_true('the owner (no class of her own): a sample of 12, and the answer says the offer line is shown',
  (current_setting('t.test1')::jsonb ->> 'sample')::boolean and (current_setting('t.test1')::jsonb ->> 'offer_line')::boolean);
select expect_true('her test is the usual email, with the offer line',
  exists (select 1 from notifications n, render_notification(n.id) r
           where n.dedupe_key like 'wrapped_test:%' and n.payload ->> 'to_email' = 'f156-owner@example.com'
             and n.template_key = 'wrapped_ready' and r.text_body like E'%\n12\nclasses this season%'
             and r.text_body like '%a Wrapped-only 15\% off is waiting inside.%'));
select set_config('t.test2', t_as(:M7, format('select wrapped_send_test(%L)::text', :SA)), false);
select expect_true('build 6b: a manager with 1 class of her own still gets the sample of 12, the usual email',
  (current_setting('t.test2')::jsonb ->> 'classes') = '12'
  and exists (select 1 from notifications n, render_notification(n.id) r
               where n.dedupe_key like 'wrapped_test:%' and n.payload ->> 'to_email' = 'f156-m7@example.com'
                 and n.template_key = 'wrapped_ready' and r.text_body like E'%\n12\nclasses this season%'));
select set_config('t.test3', t_as(:UOWNERB, format('select wrapped_send_test(%L)::text', :SB)), false);
select expect_true('a season with no offer: the test shows no line and says so',
  not (current_setting('t.test3')::jsonb ->> 'offer_line')::boolean
  and exists (select 1 from notifications n, render_notification(n.id) r
               where n.dedupe_key like 'wrapped_test:%' and n.payload ->> 'to_email' = 'f156-ownerb@example.com'
                 and r.text_body not like '%Wrapped-only%' and r.text_body not like E'%\n\n\n%'
                 and coalesce(array_length(r.stripped, 1), 0) = 0));
select expect_text('a member cannot send a test', t_as(:M1, format('select wrapped_send_test(%L)::text', :SA)), 'ERR PT403');
select expect_text('another studio''s owner cannot send this season''s test',
  t_as(:UOWNERB, format('select wrapped_send_test(%L)::text', :SA)), 'ERR PT403');

-- =============================================================================
-- 7. The templates, the grants, the surface
-- =============================================================================
select expect_num('build 6b: both emails carry the offer box in both parts',
  (select count(*) from notification_templates where key in ('wrapped_ready', 'wrapped_ready_first')
      and position('::: surprise' in text_body) > 0 and position('{offer_pct}' in text_body) > 0
      and position('data-gift="box"' in html_body) > 0 and position('{offer_pct}' in html_body) > 0), 2);
select expect_true('the first-class email shows the first date and the usual one the class count',
  (select text_body not like '%You completed%' and text_body like '%You took your first class with us this year%'
          and text_body like '%{first_class_date}%'
     from notification_templates where key = 'wrapped_ready_first')
  and (select text_body like E'%\n{classes}\nclasses this season%' from notification_templates where key = 'wrapped_ready'));
select expect_true('no em dash in either email',
  not exists (select 1 from notification_templates where key in ('wrapped_ready', 'wrapped_ready_first')
               and (text_body like '%—%' or html_body like '%—%' or subject like '%—%')));
select expect_text('a member cannot ask who is promised an offer',
  t_as(:M1, format('select count(*)::text from wrapped_offer_members_run(%L, %L)', :A, :SA)), 'ERR 42501');
select expect_text('the owner cannot call it directly either',
  t_as(:UOWNER, format('select count(*)::text from wrapped_offer_members_run(%L, %L)', :A, :SA)), 'ERR 42501');
select expect_text('a member cannot read the sentence helper',
  t_as(:M1, format('select wrapped_offer_line_run(%L)', :SA)), 'ERR 42501');
select expect_text('the queue stays closed to a signed-in person',
  t_as(:UOWNER, format('select wrapped_queue_run(%L, false)::text', :SA)), 'ERR 42501');
select expect_true('the queue and the two helpers are for the service role only',
  not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('wrapped_queue_run', 'wrapped_offer_line_run', 'wrapped_offer_members_run')
      and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))));
select expect_true('the test email stays open to signed-in people and closed to anon',
  has_function_privilege('authenticated', 'wrapped_send_test(uuid)', 'execute')
  and not has_function_privilege('anon', 'wrapped_send_test(uuid)', 'execute'));
select expect_num('anon reaches no Wrapped function',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')), 0);
select expect_num('signed-in people still reach exactly twenty-four Wrapped functions (seven more since build 6, one more in build 6b)',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute')), 24);
select expect_num('anon reaches exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname not like 't\_%'), 16);

do $$ begin raise notice 'wrapped_5_test: all checks passed'; end $$;
