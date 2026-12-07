-- =============================================================================
-- Step 54 (migration 406): audit wording fixes, 7 Dec.
--   1  an empty optional line leaves no gap (Reform's not-selected email)
--   2  creator_session_pending: {waiting_line}, empty once the minimum is met
--   3  the creator cancel line is left out once its cut-off has passed
--   4  "1 winner", the deliverables from the campaign's list (the invitation)
--   5  creator_home: campaign_plan_ids, for Home's Classes left
--   9  one "active member" (members_list = the dashboard tile); Creator Collab
--  10  studio_reminder_hours, for the member's own studio only
--  11  the rescue emails' {time} and {cutoff_time}; the owner alarms; the two
--      coach subjects; xendit_purchase_failed's default; the website message
--  12  the demand beacon skips a deleted member row
-- Reform's fourteen overrides are loaded exactly as hosted held them before
-- Step 54 (a read-only pull) and rewritten by the same function the migration
-- runs. Items 6, 7, 8 and the rest of 10 are app only (node test).
-- UUID space 54a0, checked free. After `supabase db reset`.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create or replace function expect_num(label text, actual bigint, want bigint)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual::text,'null');
  else raise exception 'BAD  %  expected %, got %', label, want, coalesce(actual::text,'null'); end if; end $$;
create or replace function expect_text(label text, actual text, want text)
returns void language plpgsql as $$ begin
  if actual is not distinct from want then raise notice 'PASS  %  (got %)', label, coalesce(actual,'null');
  else raise exception 'BAD  %  expected %, got %', label, coalesce(want,'null'), coalesce(actual,'null'); end if; end $$;
create or replace function expect_true(label text, actual boolean)
returns void language plpgsql as $$ begin
  if coalesce(actual,false) then raise notice 'PASS  %', label;
  else raise exception 'BAD  %  expected true, got %', label, coalesce(actual::text,'null'); end if; end $$;
create or replace function t54_as(uid text, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t54_anon(sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
  begin execute sql into r; reset role; return r;
  exception when others then reset role; return jsonb_build_object('err', sqlstate, 'msg', sqlerrm); end;
end $$;
create or replace function t54_gaps(t text) returns int language sql immutable as $$
  select (length(t) - length(replace(t, E'\n\n\n', ''))) / 3 $$;

\set S '''54a00000-0000-0000-0000-0000000000a1'''
\set OWN '''54a00000-0000-0000-0000-00000000a0a1'''
\set U1 '''54a00000-0000-0000-0000-00000000a0e1'''
\set U2 '''54a00000-0000-0000-0000-00000000a0e2'''
\set MU '''54a00000-0000-0000-0000-00000000a0d1'''
\set BU '''54a00000-0000-0000-0000-00000000a0b1'''
\set XU '''54a00000-0000-0000-0000-00000000a0f9'''

-- --- fixture ----------------------------------------------------------------------
insert into auth.users (id, email, email_confirmed_at) values
  ('54a00000-0000-0000-0000-00000000a0a1', 'own@54a.example', now()),
  ('54a00000-0000-0000-0000-00000000a0e1', 'one@54a.example', now()),
  ('54a00000-0000-0000-0000-00000000a0e2', 'two@54a.example', now()),
  ('54a00000-0000-0000-0000-00000000a0d1', 'mem@54a.example', now()),
  ('54a00000-0000-0000-0000-00000000a0b1', 'beacon@54a.example', now()),
  ('54a00000-0000-0000-0000-00000000a0f9', 'nobody@54a.example', now());
insert into profiles (id, email, full_name) select id, email, 'Deanna Owner' from auth.users where id::text like '54a00000%';
-- Flex decided 16 hours before, a 12-hour cancellation cut-off, a 10-hour reminder, 12h clock.
insert into studios (id, name, slug, timezone, currency, country, status) values
  (:S, 'Words Studio', '54a-words', 'Asia/Manila', 'PHP', 'PH', 'active');
insert into studio_settings (studio_id, require_waiver, time_format, booking_window_days, booking_cutoff_minutes,
                             flex_enabled, guarantees_enabled, flex_min_bookings, flex_deadline_mode,
                             flex_deadline_hours, core_cutoff_hours, late_flex_cutoff_minutes,
                             cancellation_cutoff_minutes, late_cancel_consumes_credit, reminder_hours_before) values
  (:S, false, '12h', 30, 0, true, true, 2, 'hours_before', 16, 24, 60, 720, true, 10);
insert into studio_payment_providers
  (studio_id, provider, secret_key_ciphertext, callback_token_ciphertext, callback_token_sha256, key_last4, test_mode, connected_by)
values (:S, 'xendit', 'v1.opaque-secret', 'v1.opaque-token', encode(digest('54a-token','sha256'),'hex'), '1234', true, :OWN);
insert into locations (id, studio_id, name, is_primary) values ('54a00000-0000-0000-0000-00000000000a', :S, 'Main', true);
insert into studio_staff (id, studio_id, user_id, email, role, status) values
  ('54a00000-0000-0000-0000-0000000aa0a1', :S, :OWN, 'own@54a.example', 'owner', 'active'),
  ('54a00000-0000-0000-0000-0000000aa0c1', :S, null, 'coach@54a.example', 'instructor', 'active');
insert into instructors (id, studio_id, staff_id, display_name, status) values
  ('54a00000-0000-0000-0000-0000000d0001', :S, '54a00000-0000-0000-0000-0000000aa0c1', 'Kai Coach', 'active');
insert into class_types (id, studio_id, name, duration_minutes, default_capacity) values
  ('54a00000-0000-0000-0000-00000000cc01', :S, 'Reformer', 50, 6);
-- Two plain members: Ana is "active" with nothing to book with; Mo has a live pack.
insert into members (id, studio_id, user_id, first_name, last_name, email, status) values
  ('54a00000-0000-0000-0000-0000000000d1', :S, null, 'Ana', 'Lapsed', 'ana@54a.example', 'active'),
  ('54a00000-0000-0000-0000-0000000000d2', :S, :MU, 'Mo', 'Member', 'mem@54a.example', 'active');
insert into membership_plans (id, studio_id, name, type, price_cents, currency, credits, validity_days, visibility, status) values
  ('54a00000-0000-0000-0000-0000000f0002', :S, '5 Pack', 'class_pack', 400000, 'PHP', 5, 30, 'public', 'active');
insert into memberships (studio_id, member_id, plan_id, status, price_cents, currency, credits_remaining, starts_on, expires_on)
values (:S, '54a00000-0000-0000-0000-0000000000d2', '54a00000-0000-0000-0000-0000000f0002', 'active', 400000, 'PHP', 5,
        current_date - 1, current_date + 29);

-- Classes on day D (three days from today, studio time).
create temp table t54_d as select ((now() at time zone 'Asia/Manila')::date + 3) as d;
grant select on t54_d to authenticated;
create or replace function t54_occ(p_id text, p_at text, p_min int) returns uuid language plpgsql as $$
begin
  insert into class_occurrences (id, studio_id, location_id, class_type_id, instructor_id, starts_at, ends_at,
                                 capacity, status, staffing, name, flex, guarantee_tier, minimum_bookings)
  values (p_id::uuid, '54a00000-0000-0000-0000-0000000000a1', '54a00000-0000-0000-0000-00000000000a',
          '54a00000-0000-0000-0000-00000000cc01', '54a00000-0000-0000-0000-0000000d0001',
          ((select d from t54_d) + p_at::time) at time zone 'Asia/Manila',
          ((select d from t54_d) + p_at::time) at time zone 'Asia/Manila' + interval '50 minutes',
          6, 'scheduled', 'assigned', 'Reformer', true, 'flex', p_min);
  return p_id::uuid;
end $$;
\set A '''54a00000-0000-0000-0000-0000000c0001'''
\set F '''54a00000-0000-0000-0000-0000000c0002'''
select t54_occ('54a00000-0000-0000-0000-0000000c0001', '10:00', 2);   -- the creator session
select t54_occ('54a00000-0000-0000-0000-0000000c0002', '18:00', 2);   -- a plain flex class

-- Reform's overrides exactly as hosted held them before Step 54 (read-only pull, 7 Dec 2026)
insert into notification_templates_overrides (studio_id, key, subject, body, body_text, body_html) values
  ('54a00000-0000-0000-0000-0000000000a1', 'creator_invitation', $rpc${first_name}, you're invited to {campaign_name}$rpc$, $rpc$Hi {first_name},

Thank you for applying to Creator Collab! We would love to have you at the reformer for a free class, on us.

Here is how it works. Each month is its own round with {cap} creator seats, first come, first served. Next month's sessions open on the 1st of this month, so if {month} is full you can book {next_month} straight away.

After your class, post a Reel and a feed post within {posting_days} days. We pick {winners} winners for {month} on {selection_date}, and each wins {prize_classes} classes.

{account_line}

[Open my creator page]({invite_url}){button}

If the button does not open, copy this link into your browser:

{invite_url}

{rights}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Thank you for applying to Creator Collab! We would love to have you at the reformer for a free class, on us.

Here is how it works. Each month is its own round with {cap} creator seats, first come, first served. Next month's sessions open on the 1st of this month, so if {month} is full you can book {next_month} straight away.

After your class, post a Reel and a feed post within {posting_days} days. We pick {winners} winners for {month} on {selection_date}, and each wins {prize_classes} classes.

{account_line}

Open my creator page: {invite_url}

If the button does not open, copy this link into your browser:

{invite_url}

{rights}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Thank you for applying to Creator Collab! We would love to have you at the reformer for a free class, on us.</p>
<p>Here is how it works. Each month is its own round with {cap} creator seats, first come, first served. Next month&#39;s sessions open on the 1st of this month, so if {month} is full you can book {next_month} straight away.</p>
<p>After your class, post a Reel and a feed post within {posting_days} days. We pick {winners} winners for {month} on {selection_date}, and each wins {prize_classes} classes.</p>
<p>{account_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{invite_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my creator page</a></td></tr></table>
<p>If the button does not open, copy this link into your browser:</p>
<p>{invite_url}</p>
<p>{rights}</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'creator_not_selected', $rpc${first_name}, you're still in the running for {next_month}$rpc$, $rpc$Hi {first_name},

Thank you for being part of {round_month}. We loved having you at the reformer.

You weren't picked this round, but you're still in the running for {next_month}, and there is nothing to re-apply for. Your post and insights carry over on their own.

Winners are chosen on the {selection_day} of each month, and the next pick is on {next_selection}. If you would like to, you can add a fresh Reel or post on your creator page before then.

{intro_offer_line}{intro_offer_button}{not_selected_line}

[Open my creator page]({creator_url}){button}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Thank you for being part of {round_month}. We loved having you at the reformer.

You weren't picked this round, but you're still in the running for {next_month}, and there is nothing to re-apply for. Your post and insights carry over on their own.

Winners are chosen on the {selection_day} of each month, and the next pick is on {next_selection}. If you would like to, you can add a fresh Reel or post on your creator page before then.

{intro_offer_line}{intro_offer_button}{not_selected_line}

Open my creator page: {creator_url}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Thank you for being part of {round_month}. We loved having you at the reformer.</p>
<p>You weren&#39;t picked this round, but you&#39;re still in the running for {next_month}, and there is nothing to re-apply for. Your post and insights carry over on their own.</p>
<p>Winners are chosen on the {selection_day} of each month, and the next pick is on {next_selection}. If you would like to, you can add a fresh Reel or post on your creator page before then.</p>
{intro_offer_line}{intro_offer_button}<p>{not_selected_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{creator_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my creator page</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'creator_session_confirmed', $rpc${first_name}, your creator session on {date} is confirmed$rpc$, $rpc$Hi {first_name},

Good news, your creator session at {time} on {date}{with_coach} is going ahead.

{cancel_line}

[Open my creator page]({creator_url}){button}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Good news, your creator session at {time} on {date}{with_coach} is going ahead.

{cancel_line}

Open my creator page: {creator_url}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Good news, your creator session at {time} on {date}{with_coach} is going ahead.</p>
<p>{cancel_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{creator_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my creator page</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'creator_session_pending', $rpc${first_name}, your creator session on {date} is booked$rpc$, $rpc$Hi {first_name},

You're in! Your creator session is booked for {time} on {date}.

We're waiting for a few more creators to join and will confirm by {cutoff}. If it does not fill in time, your free class stays yours and you can pick another session straight away.

{cancel_line}

[Open my creator page]({creator_url}){button}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

You're in! Your creator session is booked for {time} on {date}.

We're waiting for a few more creators to join and will confirm by {cutoff}. If it does not fill in time, your free class stays yours and you can pick another session straight away.

{cancel_line}

Open my creator page: {creator_url}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>You&#39;re in! Your creator session is booked for {time} on {date}.</p>
<p>We&#39;re waiting for a few more creators to join and will confirm by {cutoff}. If it does not fill in time, your free class stays yours and you can pick another session straight away.</p>
<p>{cancel_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{creator_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my creator page</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'creator_session_reminder', $rpc${first_name}, your creator session is {when_word} at {time}$rpc$, $rpc$Hi {first_name},

Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}

[Get directions]({directions_url}){button}

Bring water and your grip socks, and come 10 minutes early to settle in.

{cancel_line}

[Open my creator page]({creator_url}){button}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}

{directions_link}

Bring water and your grip socks, and come 10 minutes early to settle in.

{cancel_line}

Open my creator page: {creator_url}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Your creator session is {when_word}, {date} at {time}{with_coach}.{confirm_line}{address_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{directions_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Get directions</a></td></tr></table>
<p>Bring water and your grip socks, and come 10 minutes early to settle in.</p>
<p>{cancel_line}</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="{creator_url}" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Open my creator page</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'flex_rescue_2days', $rpc${class_name} on {day} needs {n_more} more to run$rpc$, $rpc$Hi {first_name},

Your {class_name} on {day} at {time} is a flex class and still needs {n_more} more to run.

::: card
style: accent
detail: These classes are already going ahead. One tap and your spot moves with you.
:::

{class_list_core}

Or stay put. If it fills by {cutoff_time} you get a confirmation; if not, your credit or free class comes back on its own.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Your {class_name} on {day} at {time} is a flex class and still needs {n_more} more to run.

These classes are already going ahead. One tap and your spot moves with you.

{class_list_core}

Or stay put. If it fills by {cutoff_time} you get a confirmation; if not, your credit or free class comes back on its own.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Your {class_name} on {day} at {time} is a flex class and still needs {n_more} more to run.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td style="background:{accent};border-radius:8px;padding:16px"><div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:14px;line-height:20px;color:#FFFFFF;margin-top:4px">These classes are already going ahead. One tap and your spot moves with you.</div></td></tr></table>
<p>{class_list_core}</p>
<p>Or stay put. If it fills by {cutoff_time} you get a confirmation; if not, your credit or free class comes back on its own.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'flex_rescue_final', $rpc$Last call: move your {class_name} before {cutoff_time}$rpc$, $rpc$Hi {first_name},

Last call. Your {class_name} on {day} at {time} still needs {n_more} more and the cut-off is {cutoff_time}.

::: card
style: accent
detail: Pick one of these and you're in for sure. Your spot moves with you.
:::

{class_list_core}

Do nothing and the class won't run; your credit comes back at {cutoff_time}.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Last call. Your {class_name} on {day} at {time} still needs {n_more} more and the cut-off is {cutoff_time}.

Pick one of these and you're in for sure. Your spot moves with you.

{class_list_core}

Do nothing and the class won't run; your credit comes back at {cutoff_time}.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Last call. Your {class_name} on {day} at {time} still needs {n_more} more and the cut-off is {cutoff_time}.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td style="background:{accent};border-radius:8px;padding:16px"><div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:14px;line-height:20px;color:#FFFFFF;margin-top:4px">Pick one of these and you&#39;re in for sure. Your spot moves with you.</div></td></tr></table>
<p>{class_list_core}</p>
<p>Do nothing and the class won&#39;t run; your credit comes back at {cutoff_time}.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'free_rescue_2days', $rpc$Your free {class_name} on {day} needs {n_more} more to run$rpc$, $rpc$Hi {first_name},

Your free class, {class_name} on {day} at {time}, is a flex class and still needs {n_more} more to run.

::: card
style: accent
detail: Don't risk it. Move to a class that's already going ahead and your free class moves with you.
:::

{class_list_core}

Rather wait? If it doesn't run by {cutoff_time}, you keep your free class and can book another.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Your free class, {class_name} on {day} at {time}, is a flex class and still needs {n_more} more to run.

Don't risk it. Move to a class that's already going ahead and your free class moves with you.

{class_list_core}

Rather wait? If it doesn't run by {cutoff_time}, you keep your free class and can book another.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Your free class, {class_name} on {day} at {time}, is a flex class and still needs {n_more} more to run.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td style="background:{accent};border-radius:8px;padding:16px"><div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:14px;line-height:20px;color:#FFFFFF;margin-top:4px">Don&#39;t risk it. Move to a class that&#39;s already going ahead and your free class moves with you.</div></td></tr></table>
<p>{class_list_core}</p>
<p>Rather wait? If it doesn&#39;t run by {cutoff_time}, you keep your free class and can book another.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'free_rescue_final', $rpc$Last call: move your free class before {cutoff_time}$rpc$, $rpc$Hi {first_name},

Last call. Your free {class_name} on {day} at {time} still needs {n_more} more and the cut-off is {cutoff_time}.

::: card
style: accent
detail: Pick one of these and you're in for sure. Your free class moves with you.
:::

{class_list_core}

Do nothing and the class won't run. Your free class stays yours, so book another one.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Last call. Your free {class_name} on {day} at {time} still needs {n_more} more and the cut-off is {cutoff_time}.

Pick one of these and you're in for sure. Your free class moves with you.

{class_list_core}

Do nothing and the class won't run. Your free class stays yours, so book another one.

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Last call. Your free {class_name} on {day} at {time} still needs {n_more} more and the cut-off is {cutoff_time}.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td style="background:{accent};border-radius:8px;padding:16px"><div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:14px;line-height:20px;color:#FFFFFF;margin-top:4px">Pick one of these and you&#39;re in for sure. Your free class moves with you.</div></td></tr></table>
<p>{class_list_core}</p>
<p>Do nothing and the class won&#39;t run. Your free class stays yours, so book another one.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'instructor_late_flex_off', $rpc${time} did not fill{done_line}.$rpc$, $rpc$Hi Coach {first_name},

{class_name} at {time} on {day} did not fill, so it is not running{done_line}.

[Open my schedule]({schedule_link})

Thank you!

RPC Studio$rpc$, $rpc$Hi Coach {first_name},

{class_name} at {time} on {day} did not fill, so it is not running{done_line}.

Open my schedule: {schedule_link}

Thank you!

RPC Studio$rpc$, $rpc$<p>Hi Coach {first_name},</p><p>{class_name} at {time} on {day} did not fill, so it is not running{done_line}.</p><p><a href="{schedule_link}">Open my schedule</a></p><p>Thank you!</p><p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'join_released', $rpc$Your spot in the {time} class was released$rpc$, $rpc$Hi {first_name},

The {time} class no longer has members booked, so your spot was released.

{class_name}, {day}. Nothing is owed for it.

Thank you!

RPC Studio$rpc$, $rpc$Hi {first_name},

The {time} class no longer has members booked, so your spot was released.

{class_name}, {day}. Nothing is owed for it.

Thank you!

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p><p>The {time} class no longer has members booked, so your spot was released.</p><p>{class_name}, {day}. Nothing is owed for it.</p><p>Thank you!</p><p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'public_schedule_alert', $rpc$Your website schedule is down$rpc$, $rpc$Hi,

The class schedule on the RPC website has not loaded properly for the last three checks, about 45 minutes: {problem}. It started at {since}.

Visitors still see the last schedule their device loaded. We keep checking every 15 minutes and will email you once when it is back. Every check is listed in Settings, Studio.

See you at the reformer!🎀

RPC Studio$rpc$, null, $rpc$<p>Hi,</p>
<p>The class schedule on the RPC website has not loaded properly for the last three checks, about 45 minutes: {problem}. It started at {since}.</p>
<p>Visitors still see the last schedule their device loaded. We keep checking every 15 minutes and will email you once when it is back. Every check is listed in Settings, Studio.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'public_schedule_recovered', $rpc$Your website schedule is back$rpc$, $rpc$Hi,

Good news! The class schedule on the RPC website is loading normally again.

See you at the reformer!🎀

RPC Studio$rpc$, null, $rpc$<p>Hi,</p>
<p>Good news! The class schedule on the RPC website is loading normally again.</p>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$),
  ('54a00000-0000-0000-0000-0000000000a1', 'xendit_purchase_failed', $rpc$Your payment didn't go through$rpc$, $rpc$Hi {first_name},

Your payment for {plan_name} didn't go through, so nothing was charged and no plan was added.

Try again from the app, or reply and we'll help.

[Try again](https://reformcollective.studiior.app/account/plan){button}

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$Hi {first_name},

Your payment for {plan_name} didn't go through, so nothing was charged and no plan was added.

Try again from the app, or reply and we'll help.

Try again: https://reformcollective.studiior.app/account/plan

See you at the reformer!🎀

RPC Studio$rpc$, $rpc$<p>Hi {first_name},</p>
<p>Your payment for {plan_name} didn&#39;t go through, so nothing was charged and no plan was added.</p>
<p>Try again from the app, or reply and we&#39;ll help.</p>
<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0"><tr><td align="center" style="border-radius:6px;background:{accent}"><a href="https://reformcollective.studiior.app/account/plan" style="display:inline-block;padding:11px 24px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif;font-size:15px;font-weight:600;line-height:1;color:{accent_on};text-decoration:none;border-radius:6px">Try again</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>$rpc$);

-- =============================================================================
-- 0. Reform's overrides, rewritten by the migration's own function
-- =============================================================================
select expect_num('0a fourteen Reform overrides loaded as hosted held them',
  (select count(*) from notification_templates_overrides where studio_id = :S), 14);
create temp table t54_rw as select step54_rewrite_overrides_run(:S) j;
select expect_text('0b the six keys are rewritten',
  (select string_agg(k || '=' || (j ->> k), ', ' order by k) from t54_rw, jsonb_object_keys(j) k),
  'creator_invitation=rewritten, creator_session_pending=rewritten, instructor_late_flex_off=rewritten, '
  || 'join_released=rewritten, public_schedule_alert=rewritten, public_schedule_recovered=rewritten');
select expect_num('0c one audit row per key, before and after',
  (select count(*) from audit_logs where studio_id = :S and action = 'template.override_rewritten'
      and before ? 'body' and after ->> 'step' = 'Step 54, audit wording fixes'), 6);
select expect_text('0d a second run finds nothing to rewrite and writes nothing',
  (select string_agg(distinct x.v, ', ') from jsonb_each_text(step54_rewrite_overrides_run(:S)) x(k, v)),
  'not as expected, nothing written');
select expect_num('0e still six audit rows',
  (select count(*) from audit_logs where studio_id = :S and action = 'template.override_rewritten'), 6);
select expect_true('0f a studio with no overrides is told so',
  (select step54_rewrite_overrides_run('54a00000-0000-0000-0000-0000000000ff') ->> 'creator_invitation' = 'no override'));
select expect_true('0g client roles cannot call the rewrite',
  (select t54_as(:OWN, format('select step54_rewrite_overrides_run(%L)', :S)) ->> 'err' = '42501'));

-- =============================================================================
-- 1. An empty optional line leaves no gap (Reform's creator_not_selected)
-- =============================================================================
create or replace function t54_ns(p_line text) returns table(text_body text, html_body text, stripped text[]) language sql as $$
  select r.text_body, r.html_body, r.stripped
    from notification_templates_overrides o,
         render_email(o.studio_id, o.key, 'member', o.subject, o.body, o.body_html,
           jsonb_build_object('round_month', 'December', 'selection_day', '5th', 'creator_url', 'https://x.example/creator',
                              'next_month', 'January', 'next_selection', 'Tuesday 5 January',
                              'intro_offer_line', '', 'intro_offer_html', '', 'intro_offer_button', '', 'intro_offer_button_html', '',
                              'not_selected_line', p_line, 'not_selected_html', p_line), 'Nina') r
   where o.studio_id = '54a00000-0000-0000-0000-0000000000a1' and o.key = 'creator_not_selected' $$;
select expect_num('1a text: an empty line leaves no blank-line gap', (select t54_gaps(text_body) from t54_ns('')), 0);
select expect_true('1b HTML: no empty paragraph', (select html_body !~ '<p[^>]*>\s*</p>' from t54_ns('')));
select expect_true('1c text: the paragraphs either side are one blank line apart',
  (select text_body like E'%before then.\n\nOpen my creator page%' from t54_ns('')));
select expect_true('1d a filled line still has its own paragraph',
  (select text_body like E'%before then.\n\nSee you next round.\n\nOpen my creator page%'
          and html_body like '%>See you next round.</p>%' from t54_ns('See you next round.')));
select expect_true('1e nothing else is stripped', (select cardinality(stripped) = 0 from t54_ns('')));
select expect_true('1f a deliberate blank line in a message is kept as one blank line',
  (select r.text_body like E'%> Line one\n> \n> Line three%'
     from notification_templates t,
          render_email(:S, t.key, 'staff', t.subject, t.text_body, t.html_body,
                       jsonb_build_object('message', E'Line one\n\nLine three', 'email', 'a@b.c', 'phone', '', 'page_url', '/',
                                          'reply_url', 'https://x.example/r'), 'Ana') r
    where t.key = 'website_message_to_studio'));

-- =============================================================================
-- 4 (part). The campaign, its invitation: "1 winner", the deliverables from the list
-- =============================================================================
create temp table t54_c as
select (t54_as(:OWN, format('select creator_campaign_save(%L, null, %L)', :S, '{"name":"Collab"}')) ->> 'id')::uuid as id;
grant select on t54_c to authenticated;
update creator_campaigns set deliverables = array['reel','feed_post','story'], winners_per_round = 1
 where id = (select id from t54_c);
select expect_true('4a A becomes a creator session',
  (t54_as(:OWN, format('select set_creator_session(%L, %L)', :A, (select id from t54_c))) ->> 'ok')::boolean);
insert into creator_applicants (studio_id, campaign_id, name, email, instagram_handle)
select :S, (select id from t54_c), v.n, v.e, v.h
  from (values ('One Creator', 'one@54a.example', '@one54a'), ('Two Creator', 'two@54a.example', '@two54a')) v(n, e, h);
select expect_text('4b two creators invited',
  (select x ->> 'sent' from (select t54_as(:OWN, format('select creator_invite(%L::uuid[], false)',
     (select array_agg(id) from creator_applicants where campaign_id = (select id from t54_c)))) x) y), '2');
update members set user_id = u.id
  from auth.users u where lower(members.email) = lower(u.email) and members.studio_id = :S
   and u.id in (:U1, :U2);

select expect_num('4c creator_winners_words(1)', (select (creator_winners_words(1) = '1 winner')::int), 1);
select expect_text('4d creator_winners_words(3)', creator_winners_words(3), '3 winners');
select expect_text('4e creator_winners_words(null) follows the default of 3', creator_winners_words(null), '3 winners');
select expect_text('4f the deliverables, in the campaign''s order',
  creator_deliverables_words(array['reel','feed_post','story']), 'a Reel, a feed post and a story');
select expect_text('4g two deliverables', creator_deliverables_words(array['story','reel']), 'a story and a Reel');
select expect_text('4h one deliverable', creator_deliverables_words(array['feed_post']), 'a feed post');
select expect_text('4i none set: the default pair', creator_deliverables_words(null), 'a Reel and a feed post');
select expect_true('4j the invite payload carries both',
  (select payload ->> 'winners_words' = '1 winner' and payload ->> 'deliverables_words' = 'a Reel, a feed post and a story'
     from notifications where studio_id = :S and template_key = 'creator_invitation' limit 1));
create temp table t54_inv as
select r.* from notifications n, lateral render_notification(n.id) r
 where n.studio_id = :S and n.template_key = 'creator_invitation' limit 1;
select expect_true('4k Reform''s invitation, text: the list and "1 winner"',
  (select text_body like '%post a Reel, a feed post and a story within % days. We pick 1 winner for %' from t54_inv));
select expect_true('4l Reform''s invitation, HTML: the same', (select html_body like '%a story within % days. We pick 1 winner for %' from t54_inv));
select expect_true('4m Reform''s invitation: nothing stripped, no "winners" for one', (select cardinality(stripped) = 0
          and text_body not like '%1 winners%' from t54_inv));
select expect_true('4n the platform default reads the same',
  (select r.text_body like '%post a Reel, a feed post and a story within % days. We pick 1 winner for %' and cardinality(r.stripped) = 0
     from notifications n, notification_templates t,
          lateral render_email(n.studio_id, t.key, 'member', t.subject, t.text_body, t.html_body, n.payload, 'One') r
    where n.studio_id = :S and n.template_key = 'creator_invitation' and t.key = 'creator_invitation' limit 1));
select expect_true('4o a test send fills the new tokens (template_sample_context)',
  (select j ? 'winners_words' and j ? 'deliverables_words' and j ? 'waiting_line'
     from (select template_sample_context(:S, 'own@54a.example', 'Deanna') j) x));

-- =============================================================================
-- 2. creator_session_pending: {waiting_line} only while under the minimum
-- =============================================================================
delete from notifications where studio_id = :S and template_key <> 'creator_invitation';
select expect_true('2a the session starts short (0 of 2)', creator_session_short_run(:A));
select expect_text('2b creator one books A',
  t54_as(:U1, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))', :A,
    (select id from members where user_id = :U1 and studio_id = :S))) ->> 'status', 'booked');
select expect_true('2c still short at 1 of 2', creator_session_short_run(:A));
create temp table t54_pn as
select n.* from notifications n join members m on m.id = n.member_id
 where m.user_id = :U1 and n.template_key = 'creator_session_pending';
select expect_true('2d the pending payload carries the waiting sentence',
  (select payload ->> 'waiting_line' like 'We''re waiting for a few more creators to join and will confirm by %. If it does not fill in time, your free class stays yours and you can pick another session straight away.' from t54_pn));
create temp table t54_pr as select r.* from t54_pn n, lateral render_notification(n.id) r;
select expect_true('2e Reform''s pending email, text: the waiting paragraph, once',
  (select (length(text_body) - length(replace(text_body, 'We''re waiting', ''))) / length('We''re waiting') = 1
          and cardinality(stripped) = 0 from t54_pr));
select expect_true('2f Reform''s pending email, HTML: the same paragraph',
  (select html_body like '%<p>We''re waiting for a few more creators%' or html_body like '%<p>We&#39;re waiting for a few more creators%' from t54_pr));
select expect_text('2g creator two books A',
  t54_as(:U2, format('select to_jsonb(book_class(%L::uuid, %L::uuid, ''member''))', :A,
    (select id from members where user_id = :U2 and studio_id = :S))) ->> 'status', 'booked');
select expect_true('2h at 2 of 2 the session is no longer short', not creator_session_short_run(:A));
create temp table t54_pe as
select r.* from t54_pn n, notification_templates_overrides o,
       lateral render_email(n.studio_id, o.key, 'member', o.subject, o.body, o.body_html,
                            n.payload || jsonb_build_object('waiting_line', ''), 'One') r
 where o.studio_id = :S and o.key = 'creator_session_pending';
select expect_true('2i an empty waiting line: no sentence, no gap, no empty paragraph',
  (select text_body not like '%waiting%' and t54_gaps(text_body) = 0 and html_body !~ '<p[^>]*>\s*</p>' from t54_pe));
select expect_true('2j the platform default with an empty waiting line: no gap either',
  (select t54_gaps(r.text_body) = 0 and r.html_body !~ '<p[^>]*>\s*</p>' and r.text_body not like '%waiting%'
     from t54_pn n, notification_templates t,
          lateral render_email(n.studio_id, t.key, 'member', t.subject, t.text_body, t.html_body,
                               n.payload || jsonb_build_object('waiting_line', ''), 'One') r
    where t.key = 'creator_session_pending'));
select expect_true('2k the payload builds the line from the short check',
  (select prosrc like '%''waiting_line'', case when creator_session_short_run(o.id)%' from pg_proc where proname = 'queue_booking_notifications'));

-- =============================================================================
-- 3. The cancel line is left out once its cut-off has passed
-- =============================================================================
create temp table t54_b1 as
select b.id from bookings b join members m on m.id = b.member_id where m.user_id = :U1 and b.occurrence_id = :A;
select expect_true('3a before the cut-off: the cancel line',
  (select creator_cancel_line_run(id) like 'Cancel by %' from t54_b1));
update bookings set free_cancel_until = null where id = (select id from t54_b1);
update studio_settings set cancellation_cutoff_minutes = 60 * 24 * 10 where studio_id = :S;   -- cut-off 10 days before
select expect_true('3b after the cut-off: no line', (select creator_cancel_line_run(id) is null from t54_b1));
select expect_text('3c the confirmed payload''s cancel line is empty',
  (select creator_confirmed_payload_run(id) ->> 'cancel_line' from t54_b1), '');
select expect_true('3d deliver_notification refreshes the line at send time',
  (select prosrc like '%n.template_key = ''creator_session_confirmed''%creator_cancel_line_run((n.payload ->> ''booking_id'')::uuid)%'
     from pg_proc where proname = 'deliver_notification'));
update studio_settings set cancellation_cutoff_minutes = 720 where studio_id = :S;
select expect_true('3e cut-off back in the future: the line returns',
  (select creator_cancel_line_run(id) like 'Cancel by %' from t54_b1));

-- =============================================================================
-- 5. creator_home: the campaign's own plans
-- =============================================================================
select expect_true('5a creator_home names the campaign plans for the member''s Home',
  (select (t54_as(:U1, format('select creator_home(%L)', :S)) -> 'campaign_plan_ids')
          @> to_jsonb(array[c.tryout_plan_id]) from creator_campaigns c where c.id = (select id from t54_c)));
select expect_true('5b a plain member sees the same list (their own plans are not in it)',
  (select not ((t54_as(:MU, format('select creator_home(%L)', :S)) -> 'campaign_plan_ids') @> '["54a00000-0000-0000-0000-0000000f0002"]'::jsonb)));

-- =============================================================================
-- 9. One "active member"; Creator Collab in the feed
-- =============================================================================
create temp table t54_ml as select t54_as(:OWN, format('select members_list(%L)', :S)) j;
create temp table t54_kp as select t54_as(:OWN, format('select dashboard_kpis(%L)', :S)) j;
select expect_num('9a Members "Active": only who can book (Mo, not Ana, not the creators)',
  (select (j -> 'counts' ->> 'active')::int from t54_ml), 1);
select expect_num('9b the dashboard tile counts the same',
  (select (c ->> 'value')::int from t54_kp, jsonb_array_elements(j -> 'cards') c where c ->> 'key' = 'active_members'), 1);
select expect_true('9c the Active filter lists exactly Mo',
  (select x -> 'rows' -> 0 ->> 'first_name' = 'Mo' and jsonb_array_length(x -> 'rows') = 1
     from (select t54_as(:OWN, format('select members_list(%L, '''', ''active'')', :S)) x) y));
insert into timeline_events (studio_id, member_id, type, occurred_at, title, description)
values (:S, '54a00000-0000-0000-0000-0000000000d1', 'member_joined', now(), 'Joined', 'Came via creator_collab');
select expect_true('9d the activity feed reads "Came via Creator Collab"',
  (select exists (select 1 from jsonb_array_elements(t54_as(:OWN, format('select dashboard_activity(%L)', :S)) -> 'items') i
                   where i ->> 'description' = 'Came via Creator Collab')));
update members set source = 'creator_collab' where id = '54a00000-0000-0000-0000-0000000000d1';
select rebuild_timeline_rows('54a00000-0000-0000-0000-0000000000d1');
select expect_true('9e a rebuilt timeline writes the readable label',
  (select bool_and(description not like '%creator_collab%') and bool_or(description = 'Came via Creator Collab')
     from timeline_events where member_id = '54a00000-0000-0000-0000-0000000000d1' and description like 'Came via%'));

-- =============================================================================
-- 10. studio_reminder_hours
-- =============================================================================
select expect_text('10a a member reads the studio''s lead time',
  t54_as(:MU, format('select to_jsonb(studio_reminder_hours(%L))', :S)) #>> '{}', '10');
select expect_text('10b the owner too', t54_as(:OWN, format('select to_jsonb(studio_reminder_hours(%L))', :S)) #>> '{}', '10');
select expect_true('10c a stranger gets nothing',
  (t54_as(:XU, format('select to_jsonb(studio_reminder_hours(%L))', :S)) is null));
select expect_text('10d anon cannot call it', t54_anon(format('select to_jsonb(studio_reminder_hours(%L))', :S)) ->> 'err', '42501');

-- =============================================================================
-- 11. The rescue emails, the owner alarms, the coach subjects, xendit, the message
-- =============================================================================
insert into bookings (id, studio_id, occurrence_id, member_id, status, payment_source, booked_at)
values ('54a00000-0000-0000-0000-0000000b0f01', :S, :F, '54a00000-0000-0000-0000-0000000000d2', 'booked', 'drop_in', now());
create temp table t54_dl as select deadline_at from flex_deadline_for_run('54a00000-0000-0000-0000-0000000c0002');
select sweep_flex_rescue((((select d from t54_d) - 2) + time '09:00') at time zone 'Asia/Manila');
select sweep_flex_rescue((select deadline_at from t54_dl) - interval '1 hour');
create temp table t54_rs as
select n.template_key, n.payload, r.subject, r.text_body, r.html_body, r.stripped
  from notifications n, lateral render_notification(n.id) r
 where n.member_id = '54a00000-0000-0000-0000-0000000000d2' and n.template_key in ('flex_rescue_2days', 'flex_rescue_final');
select expect_num('11a both rescue emails queued', (select count(*) from t54_rs), 2);
select expect_true('11b both carry {time} and {cutoff_time}',
  (select bool_and(payload ->> 'time' = '6:00 PM' and payload ->> 'cutoff_time' like '%, 2:00 AM') from t54_rs));
select expect_true('11c Reform''s flex_rescue_final renders with nothing stripped',
  (select cardinality(stripped) = 0 and text_body like '%6:00 PM%' from t54_rs where template_key = 'flex_rescue_final'));
select expect_true('11d Reform''s free_rescue_final, same payload, nothing stripped',
  (select cardinality(r.stripped) = 0
     from t54_rs x, notification_templates_overrides o,
          lateral render_email(o.studio_id, o.key, 'member', o.subject, o.body, o.body_html, x.payload, 'Mo') r
    where x.template_key = 'flex_rescue_final' and o.studio_id = :S and o.key = 'free_rescue_final'));
select expect_true('11e the two-day email renders from the default with nothing stripped',
  (select cardinality(stripped) = 0 from t54_rs where template_key = 'flex_rescue_2days'));

create or replace function t54_alarm(p_key text, p_override boolean) returns table(text_body text, html_body text) language sql as $$
  select r.text_body, r.html_body from (
    select o.subject, o.body as t, o.body_html as h from notification_templates_overrides o
     where p_override and o.studio_id = '54a00000-0000-0000-0000-0000000000a1' and o.key = p_key
    union all
    select t.subject, t.text_body, t.html_body from notification_templates t where not p_override and t.key = p_key) x,
  lateral render_email('54a00000-0000-0000-0000-0000000000a1', p_key, 'staff', x.subject, x.t, x.h,
                       jsonb_build_object('studio_name', 'Words Studio', 'problem', 'HTTP 500', 'since', '9:00 AM'), 'Deanna') r $$;
select * from t54_alarm($$public_schedule_alert$$, true);
select expect_true('11f Reform''s schedule alarm: "Hi Deanna," and signed Studiior',
  (select text_body like E'Hi Deanna,\n\n%' and text_body ~ E'\n\nStudiior(\n|$)' and text_body not like '%RPC Studio%'
          and html_body like '%<p>Hi Deanna,</p>%' and html_body like '%<p>Studiior</p>%' and html_body not like '%RPC Studio%'
     from t54_alarm('public_schedule_alert', true)));
select expect_true('11g Reform''s recovered email: the same',
  (select text_body like E'Hi Deanna,\n\n%' and text_body ~ E'\n\nStudiior(\n|$)' and html_body like '%<p>Studiior</p>%'
     from t54_alarm('public_schedule_recovered', true)));
select expect_true('11h the platform defaults: the same',
  (select bool_and(text_body like E'Hi Deanna,\n\n%' and text_body ~ E'\n\nStudiior(\n|$)')
     from (select * from t54_alarm('public_schedule_alert', false) union all select * from t54_alarm('public_schedule_recovered', false)) x));

create or replace function t54_subj(p_key text) returns text language sql as $$
  select r.subject from notification_templates_overrides o,
    lateral render_email(o.studio_id, o.key, 'staff', o.subject, o.body, o.body_html,
      jsonb_build_object('class_name', 'Reformer', 'time', '6:00 PM', 'day', 'Saturday 12 December', 'done_line', ''), 'Kai') r
   where o.studio_id = '54a00000-0000-0000-0000-0000000000a1' and o.key = p_key $$;
select expect_text('11i Reform''s late-flex subject names the class and the day', t54_subj('instructor_late_flex_off'),
  'Reformer at 6:00 PM on Saturday 12 December did not fill.');
select expect_text('11j Reform''s released subject names the class and the day', t54_subj('join_released'),
  'Your spot in Reformer at 6:00 PM on Saturday 12 December was released');
select expect_true('11k the defaults carry the same subjects',
  (select bool_and(subject like '%{class_name} at {time} on {day}%') from notification_templates
    where key in ('instructor_late_flex_off', 'join_released')));
select expect_true('11l xendit_purchase_failed''s default: no em dash, the house sign-off',
  (select text_body not like '%—%' and html_body not like '%—%' and text_body like E'%\n\nSee you soon!\n\n{studio_name}'
     from notification_templates where key = 'xendit_purchase_failed'));
select expect_true('11m Reform keeps its own xendit_purchase_failed (the seed adds none over it)',
  (select body like '%Try again%' or body_html like '%Try again%' from notification_templates_overrides
    where studio_id = :S and key = 'xendit_purchase_failed'));
select expect_true('11n the website message is quoted whole, line by line',
  (select r.text_body like E'%> Hello, I would like to book.\n> Do you have Saturday classes?\n> Thanks, Ana%'
     from notification_templates t,
          render_email(:S, t.key, 'staff', t.subject, t.text_body, t.html_body,
                       jsonb_build_object('message', E'Hello, I would like to book.\nDo you have Saturday classes?\nThanks, Ana',
                                          'email', 'ana@54a.example', 'phone', '', 'page_url', '/', 'reply_url', 'https://x.example/r'), 'Ana') r
    where t.key = 'website_message_to_studio'));

-- =============================================================================
-- 12. The beacon never lands on a deleted member row
-- =============================================================================
insert into members (id, studio_id, user_id, first_name, last_name, email, status, created_at, deleted_at) values
  ('54a00000-0000-0000-0000-0000000000b1', :S, :BU, 'Bea', 'Old', 'old-beacon@54a.example', 'active', now() - interval '1 year', now() - interval '1 month'),
  ('54a00000-0000-0000-0000-0000000000b2', :S, :BU, 'Bea', 'Con', 'beacon@54a.example', 'active', now() - interval '1 day', null);
select expect_true('12a the beacon records', (t54_as(:BU, format('select to_jsonb(demand_signal_record(%L, ''open''))', :F)) = 'true'::jsonb));
select expect_text('12b on the live member row, not the older deleted one',
  (select member_id::text from demand_signals where occurrence_id = :F order by created_at desc limit 1),
  '54a00000-0000-0000-0000-0000000000b2');
update members set deleted_at = now() where id = '54a00000-0000-0000-0000-0000000000b2';
select expect_true('12c with every row deleted, nothing is recorded',
  (t54_as(:BU, format('select to_jsonb(demand_signal_record(%L, ''refused'', ''Too early''))', :F)) = 'false'::jsonb));

-- =============================================================================
-- 13. Surface
-- =============================================================================
select expect_true('13a the four internal helpers are closed to client roles',
  not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
               and p.proname in ('creator_session_short_run', 'creator_winners_words', 'creator_deliverables_words', 'step54_rewrite_overrides_run')
               and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))));
select expect_true('13b studio_reminder_hours: signed-in only',
  (select has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute')
     from pg_proc p where p.proname = 'studio_reminder_hours'));
select expect_num('13c anon can call exactly sixteen functions',
  (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not like 'expect\_%' and p.proname <> 'call_jsonb'
      and p.proname not like 't54\_%'), 16);
