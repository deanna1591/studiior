-- creates: wrapped_gift_bar_html(text), wrapped_gift_banner_html(text, text, text, text, text), wrapped_gift_apply_run(text, text, text, jsonb), wrapped_email_tokens_run(uuid, uuid), wrapped_coach_email_tokens_run(uuid, uuid), wrapped_email_sample_run(uuid, text), wrapped_email_template_sample_run(uuid, text), wrapped_email_preview(uuid, text, uuid)
-- re-issues: render_email(uuid, text, text, text, text, text, jsonb, text, text), wrapped_queue_run(uuid, boolean), wrapped_send_test(uuid), wrapped_coach_queue_run(uuid, boolean), wrapped_coach_send_test(uuid)
-- =============================================================================
-- Decision 152, build 6b: the Wrapped emails become a gift to unwrap.
--
-- The three Wrapped emails (members with 2 or more classes, members with
-- exactly 1, coaches) gain a banner, one figure given away, the rest shown as
-- covered lines, and one button. Who is sent an email, when and how often is
-- unchanged. Nothing here publishes a season or sends anything.
--
-- A season can carry a member banner and a coach banner (two new columns).
--
-- Five functions are re-issued, each word for word from its newest definition
-- (identical on hosted, checked by fingerprint before this file was written)
-- with only the lines marked "Build 6b":
--   render_email             additions only: a message that carries the new
--                            "wrapped_gift" data gets the banner in place of
--                            the logo strip, its covered lines and its bars.
--                            Every other message is rendered exactly as before.
--                            A Wrapped template drawn with no Wrapped data at
--                            all (the Templates page preview and its test) is
--                            given the sample data.
--   wrapped_queue_run        the queued email carries the gift data
--   wrapped_send_test        sample figures, said to be samples
--   wrapped_coach_queue_run  the queued email carries the gift data
--   wrapped_coach_send_test  sample figures, said to be samples
--
-- The covered answers are never in the email: a bar is a fixed-width strip.
-- =============================================================================

-- ---- 1. A season can carry two email banners ------------------------------------------------
alter table wrapped_seasons
  add column email_banner_url text
    constraint wrapped_seasons_email_banner_check
    check (email_banner_url is null or email_banner_url ~ '^https://[^[:space:]"''<>]+$'),
  add column coach_email_banner_url text
    constraint wrapped_seasons_coach_email_banner_check
    check (coach_email_banner_url is null or coach_email_banner_url ~ '^https://[^[:space:]"''<>]+$');

comment on column wrapped_seasons.email_banner_url is
  'Decision 152, build 6b. The banner image at the top of the member Wrapped email, https only. Null draws the plain banner.';
comment on column wrapped_seasons.coach_email_banner_url is
  'Decision 152, build 6b. The banner image at the top of the coach Wrapped email, https only. Null draws the plain banner.';

-- ---- 2. The bar: a fixed-width striped strip, solid pink where stripes are not drawn ---------
-- p_sizes is one or more of s, m, l, x separated by spaces: one bar each. The
-- width says nothing about the answer it covers.
create or replace function wrapped_gift_bar_html(p_sizes text)
returns text language sql immutable set search_path = public as $$
  select coalesce(string_agg(
           '<span style="display:inline-block;width:' || w.px::text || 'px;height:20px;line-height:20px;'
           || 'overflow:hidden;white-space:nowrap;vertical-align:middle;border-radius:6px;'
           || 'background-color:#F0127A;'
           || 'background-image:repeating-linear-gradient(115deg,#F0127A 0,#F0127A 7px,#FF8FCF 7px,#FF8FCF 14px);'
           || 'color:#F0127A;font-size:14px">' || repeat('&nbsp;', w.n) || '</span>',
           ' ' order by t.ord), '')
    from regexp_split_to_table(btrim(coalesce(p_sizes, '')), '\s+') with ordinality as t(sz, ord)
    join (values ('s', 36, 8), ('m', 52, 12), ('l', 96, 21), ('x', 104, 23)) as w(k, px, n) on w.k = t.sz;
$$;

-- ---- 3. The banner: the season's image, or a plain one in the Wrapped colours ----------------
-- The whole banner is one link. With an image, its alt text is styled to read
-- on the dark strip when images are off. p_note is the "sample" strip above it.
create or replace function wrapped_gift_banner_html(p_image_url text, p_link text, p_eyebrow text, p_headline text, p_note text)
returns text language sql immutable set search_path = public as $$
  with x as (
    select replace(replace(replace(replace(coalesce(p_link, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;') as link,
           replace(replace(replace(replace(coalesce(p_eyebrow, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;') as eyebrow,
           replace(replace(replace(replace(coalesce(p_headline, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;') as headline,
           replace(replace(replace(replace(coalesce(p_note, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;') as note,
           case when coalesce(p_image_url, '') ~ '^https://[^[:space:]"''<>]+$' then replace(p_image_url, '&', '&amp;') end as img,
           case when nullif(btrim(coalesce(p_note, '')), '') is null then '12px 12px 0 0' else '0' end as radius
  )
  select case when x.note <> '' then
           '<div style="background:#FFF5F9;border-radius:12px 12px 0 0;padding:9px 12px;text-align:center;'
           || 'font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;letter-spacing:1px;color:#4A1A2C">'
           || x.note || '</div>' else '' end
      || case when x.img is not null then
           '<a href="' || x.link || '" target="_blank" style="display:block;text-decoration:none;background:#4A1A2C;color:#FFFFFF;border-radius:' || x.radius || '">'
           || '<img src="' || x.img || '" width="600" alt="Tap to play your year-end Wrapped" border="0" '
           || 'style="display:block;width:100%;max-width:600px;height:auto;border:0;outline:none;text-decoration:none;'
           || 'border-radius:' || x.radius || ';background:#4A1A2C;color:#FFFFFF;'
           || 'font-family:Georgia,''Times New Roman'',serif;font-style:italic;font-size:22px;line-height:44px;text-align:center" /></a>'
         else
           '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0"><tr>'
           || '<td align="center" bgcolor="#F0127A" style="background:#F0127A;border-radius:' || x.radius || ';padding:30px 20px 26px">'
           || '<a href="' || x.link || '" target="_blank" title="Tap to play your year-end Wrapped" style="display:block;text-decoration:none;color:#FFFFFF">'
           || case when x.eyebrow <> '' then
                '<span style="display:block;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;'
                || 'letter-spacing:3px;text-transform:uppercase;color:#FFFFFF">' || x.eyebrow || '</span>' else '' end
           || '<span style="display:block;margin:10px 0 16px;font-family:''Arial Black'',''Helvetica Neue'',Helvetica,Arial,sans-serif;'
           || 'font-size:34px;line-height:38px;font-weight:900;font-style:italic;letter-spacing:-1px;color:#FFFFFF">' || x.headline || '</span>'
           || '<span style="display:inline-block;width:56px;height:56px;line-height:56px;border-radius:30px;border:2px solid #4A1A2C;'
           || 'background:#FFFFFF;color:#F0127A;font-family:Arial,Helvetica,sans-serif;font-size:24px;text-align:center">&#9654;&#xFE0E;</span>'
           || '<span style="display:block;margin-top:10px;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;'
           || 'letter-spacing:3px;text-transform:uppercase;color:#FFFFFF">Tap to play</span>'
           || '</a></td></tr></table>'
         end
    from x;
$$;

-- ---- 4. What render_email does with the gift data --------------------------------------------
-- p_gift is the message's "wrapped_gift" object:
--   bars    {"bar_flames": "s", ...}  the covered lines this person's Wrapped has
--   offer   true when this person will see the offer ticket
--   note_text  a line put first in the plain-text part (the sample note)
-- A {bar_...} placeholder with no entry in bars takes its whole line with it, so
-- an email can never promise a slide that is not inside. The dark box is kept
-- only when offer is true.
create or replace function wrapped_gift_apply_run(p_subject text, p_text text, p_html text, p_gift jsonb)
returns table (subject text, txt text, html text)
language plpgsql stable security definer set search_path = public as $$
declare k text; v text;
        v_sub text := p_subject; v_txt text := coalesce(p_text, ''); v_html text := coalesce(p_html, '');
        v_bars jsonb := case when jsonb_typeof(p_gift -> 'bars') = 'object' then p_gift -> 'bars' else '{}'::jsonb end;
begin
  -- the composer's block markers never reach the plain-text part
  v_txt := regexp_replace(v_txt, E'(^|\n)[ \t]*:::[^\n]*(?=\n|$)', '\1', 'g');

  for k in
    select distinct m[1] from regexp_matches(coalesce(v_sub, '') || E'\n' || v_txt || E'\n' || v_html,
                                             '\{(bar_[a-z0-9_]+)\}', 'g') as m
  loop
    v := nullif(btrim(coalesce(v_bars ->> k, '')), '');
    if v is null or v !~ '^[smlx]( [smlx])*$' then
      -- this Wrapped does not have it: the row and the line go
      v_html := regexp_replace(v_html, '<tr data-gift="line"[^>]*>(?:(?!</tr>).)*\{' || k || '\}(?:(?!</tr>).)*</tr>', '', 'g');
      v_html := regexp_replace(v_html, '<p[^>]*>(?:(?!</p>).)*\{' || k || '\}(?:(?!</p>).)*</p>\s*', '', 'g');
      v_txt  := regexp_replace(v_txt, E'(^|\n)[^\n]*\\{' || k || E'\\}[^\n]*', '', 'g');
    else
      v_html := replace(v_html, '{' || k || '}', wrapped_gift_bar_html(v));
      v_txt  := replace(v_txt,  '{' || k || '}', regexp_replace(v, '[smlx]', '???', 'g'));
    end if;
    v_sub := replace(v_sub, '{' || k || '}', '');
  end loop;

  if not coalesce((p_gift ->> 'offer')::boolean, false) then
    v_html := regexp_replace(v_html, '<table data-gift="box"[^>]*>(?:(?!</table>).)*</table>\s*', '', 'g');
    v_html := regexp_replace(v_html, '<p[^>]*>(?:(?!</p>).)*\{offer_(pct|hours|hours_word)\}(?:(?!</p>).)*</p>\s*', '', 'g');
    v_txt := coalesce((
      select string_agg(t.para, E'\n\n' order by t.ord)
        from regexp_split_to_table(v_txt, E'\n[ \t]*\n') with ordinality as t(para, ord)
       where t.para !~ '\{offer_(pct|hours|hours_word)\}'), '');
  end if;

  if nullif(btrim(coalesce(p_gift ->> 'note_text', '')), '') is not null then
    v_txt := btrim(p_gift ->> 'note_text') || E'\n\n' || v_txt;
  end if;
  return query select v_sub, v_txt, v_html;
end $$;

-- ---- 5. One member's gift data, from the same figures as the Wrapped page --------------------
-- The one revealed figure is read from wrapped_member_rows_run, the calculation
-- behind the member's Wrapped. A covered line is named only when that Wrapped
-- has it: flames burned, a top coach, a persona slide (2 or more classes only,
-- the 1-class Wrapped has none) and a Day One number.
create or replace function wrapped_email_tokens_run(p_studio_id uuid, p_season_id uuid)
returns table (member_id uuid, tokens jsonb)
language sql stable security definer set search_path = public as $$
  select r.member_id,
         jsonb_build_object('first_class_date', coalesce(to_char(r.first_class_date, 'FMDD Mon'), ''))
         || case when o.member_id is not null
                 then jsonb_build_object('offer_pct', ws.offer_pct::text, 'offer_hours', ws.offer_hours::text,
                                         'offer_hours_word', case when ws.offer_hours = 1 then 'hour' else 'hours' end)
                 else '{}'::jsonb end
         || jsonb_build_object('wrapped_gift', jsonb_build_object(
              'offer', o.member_id is not null,
              'bars', jsonb_strip_nulls(jsonb_build_object(
                'bar_flames',  case when coalesce(r.flames, 0) > 0 then 's' end,
                'bar_coach',   case when nullif(btrim(coalesce(r.coach_1, '')), '') is not null then 'l' end,
                'bar_persona', case when coalesce(r.classes, 0) >= 2
                                     and nullif(btrim(coalesce(r.persona, '')), '') is not null then 'x' end,
                'bar_dayone',  case when coalesce(r.day_one_number, 0) > 0 then 's' end)),
              'banner_html', wrapped_gift_banner_html(ws.email_banner_url, member_portal_url(p_studio_id, '/wrapped'),
                                                      ws.name, 'Your year-end Wrapped is here', null)))
    from wrapped_seasons ws
   cross join lateral wrapped_member_rows_run(p_studio_id, p_season_id, now()) r
    left join lateral (select x.member_id from wrapped_offer_members_run(p_studio_id, p_season_id) x
                        where x.member_id = r.member_id) o on true
   where ws.id = p_season_id and ws.studio_id = p_studio_id
   order by r.member_id;
$$;

-- ---- 6. One coach's gift data, from the same figures as the coach Wrapped --------------------
create or replace function wrapped_coach_email_tokens_run(p_studio_id uuid, p_season_id uuid)
returns table (instructor_id uuid, tokens jsonb)
language sql stable security definer set search_path = public as $$
  select r.instructor_id,
         jsonb_build_object('wrapped_gift', jsonb_build_object(
           'offer', false,
           'bars', jsonb_strip_nulls(jsonb_build_object(
             'bar_members',   case when coalesce(r.unique_members, 0) >= 1 then 's' end,
             'bar_signature', case when nullif(btrim(coalesce(r.signature_type, '')), '') is not null then 'l' end,
             'bar_regulars',  nullif(concat_ws(' ',
                                case when nullif(btrim(coalesce(r.regular_1, '')), '') is not null then 'm' end,
                                case when nullif(btrim(coalesce(r.regular_2, '')), '') is not null then 'm' end,
                                case when nullif(btrim(coalesce(r.regular_3, '')), '') is not null then 'm' end), ''),
             'bar_persona',   case when nullif(btrim(coalesce(r.persona, '')), '') is not null then 'x' end)),
           'banner_html', wrapped_gift_banner_html(ws.coach_email_banner_url, member_portal_url(p_studio_id, '/instructor/wrapped'),
                                                   ws.name, 'Your year-end Wrapped is here', null)))
    from wrapped_seasons ws
   cross join lateral wrapped_coach_rows_run(p_studio_id, p_season_id, now()) r
   where ws.id = p_season_id and ws.studio_id = p_studio_id
   order by r.instructor_id;
$$;

-- ---- 7. Sample gift data for the two test emails ---------------------------------------------
create or replace function wrapped_email_sample_run(p_season_id uuid, p_kind text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('first_class_date', '4 Dec')
         || case when p_kind = 'member' and coalesce(wrapped_offer_line_run(ws.id), '') <> ''
                 then jsonb_build_object('offer_pct', ws.offer_pct::text, 'offer_hours', ws.offer_hours::text,
                                         'offer_hours_word', case when ws.offer_hours = 1 then 'hour' else 'hours' end)
                 else '{}'::jsonb end
         || jsonb_build_object('wrapped_gift', jsonb_build_object(
              'offer', p_kind = 'member' and coalesce(wrapped_offer_line_run(ws.id), '') <> '',
              'bars', case when p_kind = 'coach'
                           then jsonb_build_object('bar_members', 's', 'bar_signature', 'l', 'bar_regulars', 'm m m', 'bar_persona', 'x')
                           else jsonb_build_object('bar_flames', 's', 'bar_coach', 'l', 'bar_persona', 'x', 'bar_dayone', 's') end,
              'note_text', 'Sample email. The figure and the covered lines are examples, not anyone''s real Wrapped.',
              'banner_html', wrapped_gift_banner_html(
                 case when p_kind = 'coach' then ws.coach_email_banner_url else ws.email_banner_url end,
                 member_portal_url(ws.studio_id, case when p_kind = 'coach' then '/instructor/wrapped' else '/wrapped' end),
                 ws.name, 'Your year-end Wrapped is here',
                 'Sample email. The figure and the covered lines are examples.')))
    from wrapped_seasons ws
   where ws.id = p_season_id;
$$;

-- ---- 7b. Sample data for the Templates page ---------------------------------------------------
-- The Templates page previews and tests an email with the app's ordinary sample
-- data, which knows nothing of Wrapped. render_email asks here instead, so the
-- three Wrapped templates show there as the sample email, said to be a sample.
-- The newest season of the studio gives the banner and the offer; a studio with
-- no season gets the plain banner and no offer box.
create or replace function wrapped_email_template_sample_run(p_studio_id uuid, p_key text)
returns jsonb language sql stable security definer set search_path = public as $$
  select (jsonb_build_object(
           'classes', case when k.kind = 'coach' then '24' else '12' end,
           'classes_word', 'classes',
           'wrapped_url', member_portal_url(p_studio_id, case when k.kind = 'coach' then '/instructor/wrapped' else '/wrapped' end))
         || coalesce(
              (select wrapped_email_sample_run(ws.id, k.kind) from wrapped_seasons ws
                where ws.studio_id = p_studio_id order by ws.starts_on desc, ws.id desc limit 1),
              jsonb_build_object('first_class_date', '4 Dec', 'wrapped_gift', jsonb_build_object(
                'offer', false,
                'bars', case when k.kind = 'coach'
                             then jsonb_build_object('bar_members', 's', 'bar_signature', 'l', 'bar_regulars', 'm m m', 'bar_persona', 'x')
                             else jsonb_build_object('bar_flames', 's', 'bar_coach', 'l', 'bar_persona', 'x', 'bar_dayone', 's') end,
                'note_text', 'Sample email. The figure and the covered lines are examples, not anyone''s real Wrapped.',
                'banner_html', wrapped_gift_banner_html(null,
                   member_portal_url(p_studio_id, case when k.kind = 'coach' then '/instructor/wrapped' else '/wrapped' end),
                   'Wrapped', 'Your year-end Wrapped is here',
                   'Sample email. The figure and the covered lines are examples.')))))
         -- the 1-class email never has a persona line, so its sample has none either
         #- (case when p_key = 'wrapped_ready_first' then '{wrapped_gift,bars,bar_persona}' else '{wrapped_gift,bars,no_such_bar}' end)::text[]
    from (select case when p_key = 'wrapped_coach_ready' then 'coach' else 'member' end as kind) k;
$$;

-- ---- 8. Preview the email for one member or one coach, without sending -----------------------
-- Owners and managers. Returns exactly what that person would be sent: the same
-- template, the same data and the same renderer as the queue. Writes nothing.
create or replace function wrapped_email_preview(p_season_id uuid, p_kind text, p_subject_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_key text; v_payload jsonb; v_first text; v_rt text; v_role text; v_will boolean; v_name text;
        v_sub text; v_txt text; v_html text; r record; m record; c record;
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager previews the Wrapped email' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id;
  select * into s from studios where id = v_studio;

  if p_kind = 'member' then
    select t.*, e.tokens as gift_tokens into m
      from wrapped_targets_run(v_studio, p_season_id) t
      left join wrapped_email_tokens_run(v_studio, p_season_id) e on e.member_id = t.member_id
     where t.member_id = p_subject_id;
    if not found then
      raise exception 'this member has no Wrapped in this season' using errcode = 'PT404';
    end if;
    v_key := case when m.classes = 1 then 'wrapped_ready_first' else 'wrapped_ready' end;
    v_rt := 'member'; v_first := m.first_name; v_name := m.first_name;
    v_will := coalesce(m.email_ok, false) and coalesce(studio_template_enabled(v_studio, v_key), true);
    v_payload := jsonb_build_object(
        'first_name', m.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'classes', m.classes::text, 'classes_word', case when m.classes = 1 then 'class' else 'classes' end,
        'wrapped_url', member_portal_url(v_studio, '/wrapped'),
        'offer_line', case when coalesce((m.gift_tokens -> 'wrapped_gift' ->> 'offer')::boolean, false)
                           then coalesce(wrapped_offer_line_run(p_season_id), '') else '' end,
        'unsubscribe_url', member_portal_url(v_studio, '/unsubscribe/' || m.marketing_token::text))
      || coalesce(m.gift_tokens, '{}'::jsonb);
  elsif p_kind = 'coach' then
    select t.*, e.tokens as gift_tokens into c
      from wrapped_coach_targets_run(v_studio, p_season_id) t
      left join wrapped_coach_email_tokens_run(v_studio, p_season_id) e on e.instructor_id = t.instructor_id
     where t.instructor_id = p_subject_id;
    if not found then
      raise exception 'this coach has no Wrapped in this season' using errcode = 'PT404';
    end if;
    v_key := 'wrapped_coach_ready';
    v_rt := 'staff'; v_first := c.first_name; v_name := c.coach;
    v_will := coalesce(c.email_ok, false) and coalesce(studio_template_enabled(v_studio, v_key), true);
    select ss.role::text into v_role from studio_staff ss
     where ss.user_id = c.user_id and ss.studio_id = v_studio limit 1;
    v_payload := jsonb_build_object(
        'first_name', c.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'classes', c.classes::text, 'classes_word', case when c.classes = 1 then 'class' else 'classes' end,
        'members', c.members::text, 'members_word', case when c.members = 1 then 'member' else 'members' end,
        'wrapped_url', member_portal_url(v_studio, '/instructor/wrapped'))
      || coalesce(c.gift_tokens, '{}'::jsonb);
  else
    raise exception 'kind must be member or coach' using errcode = 'PT422';
  end if;

  select coalesce(o.subject, t.subject),
         case when o.key is not null then o.body else t.text_body end,
         case when o.key is not null then o.body_html else t.html_body end
    into v_sub, v_txt, v_html
    from notification_templates t
    left join notification_templates_overrides o on o.studio_id = v_studio and o.key = t.key
   where t.key = v_key;

  select * into r from render_email(v_studio, v_key, v_rt, v_sub, v_txt, v_html, v_payload, v_first, v_role);
  return jsonb_build_object(
    'kind', p_kind, 'template_key', v_key, 'name', v_name, 'will_send', v_will,
    'subject', r.subject, 'html', r.html_body, 'text', r.text_body,
    'offer_box', coalesce((v_payload -> 'wrapped_gift' ->> 'offer')::boolean, false),
    'lines', coalesce((select jsonb_agg(b.k order by b.k) from jsonb_object_keys(v_payload -> 'wrapped_gift' -> 'bars') as b(k)), '[]'::jsonb),
    'stripped', coalesce(to_jsonb(r.stripped), '[]'::jsonb));
end $$;

-- ---- 9. render_email, re-issued with additions only (marked Build 6b) ------------------------
CREATE OR REPLACE FUNCTION public.render_email(p_studio_id uuid, p_template_key text, p_recipient_type text, p_subject text, p_text text, p_html text, p_payload jsonb, p_first_name text DEFAULT NULL::text, p_recipient_role text DEFAULT NULL::text)
 RETURNS TABLE(subject text, text_body text, html_body text, stripped text[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  s studios%rowtype;
  v_is_staff boolean; v_sub text; v_txt text; v_html text; k text; rule text; v_on text;
  v_addr text; v_link text; v_contact text; v_contact_html text; v_ig text;
  v_always boolean; v_foot_txt text; v_foot_html text;
  v_logo text; v_fmt text; v_occ_id uuid; v_class_line text; v_class_when text;
  v_tok text; v_stripped text[] := '{}';
  v_rows jsonb; v_rt_html text; v_rt_txt text; v_msg text;
  v_offer uuid; v_pr jsonb; v_promo text;
  v_ov_body text; v_ov_text text; v_base text;
  v_loc uuid; v_dir text;
  v_gift jsonb;  -- Build 6b: the Wrapped gift data, when the message carries it
begin
  select * into s from studios where id = p_studio_id;
  select coalesce(time_format, '24h') into v_fmt from studio_settings where studio_id = p_studio_id;
  v_fmt := coalesce(v_fmt, '24h');
  v_is_staff := p_recipient_type = 'staff';
  v_sub := p_subject; v_txt := p_text; v_html := p_html;

  -- Build 6b (Decision 152): a Wrapped email drawn with no Wrapped data at all
  -- is the Templates page preview or its test, never a queued email (a queued
  -- one always carries its link). It is shown as the sample email.
  if p_template_key in ('wrapped_ready', 'wrapped_ready_first', 'wrapped_coach_ready')
     and jsonb_typeof(coalesce(p_payload, '{}'::jsonb) -> 'wrapped_gift') is distinct from 'object'
     and nullif(coalesce(p_payload, '{}'::jsonb) ->> 'wrapped_url', '') is null then
    p_payload := coalesce(wrapped_email_template_sample_run(p_studio_id, p_template_key), '{}'::jsonb)
                 || coalesce(p_payload, '{}'::jsonb);
  end if;

  -- Decision 80 (f): the text part reads as prose. A studio override carries its
  -- saved plain-text rendering; any composer markup still in the text (cards,
  -- buttons, links) is rendered the same way, so ":::" never reaches a member.
  select o.body, o.body_text into v_ov_body, v_ov_text
    from notification_templates_overrides o
   where o.studio_id = p_studio_id and o.key = p_template_key;
  if v_ov_text is not null and p_text is not distinct from v_ov_body then
    v_txt := v_ov_text;
  elsif coalesce(v_txt, '') ~ '(^|\n):::|\{button\}|\]\((https?://|\{)|\*\*|!\[' then
    v_txt := email_markup_text(v_txt);
  end if;
  -- Decision 119(a): a sender may give the subject for this one email.
  if nullif(btrim(coalesce(p_payload ->> 'subject_override', '')), '') is not null then
    v_sub := p_payload ->> 'subject_override';
  end if;

  -- Decision 89 (b): a studio message keeps its paragraphs. {message_html} is
  -- rebuilt from the plain message (a blank line is a paragraph, a single break
  -- a <br>, Windows line endings normalised); {message} keeps its breaks.
  if p_payload ? 'message' then
    v_msg := regexp_replace(replace(replace(p_payload ->> 'message', E'\r\n', E'\n'), E'\r', E'\n'),
                            E'\n{3,}', E'\n\n', 'g');
    v_html := replace(v_html, '{message_html}', message_paragraphs_html(p_payload ->> 'message'));
    -- Audit wording fixes, 7 Dec (11): a quoted message is quoted line by line,
    -- so the owner sees the whole first message as one quote.
    v_txt  := replace(v_txt,  '> {message}', '> ' || replace(v_msg, E'\n', E'\n> '));
    v_txt  := replace(v_txt,  '{message}', v_msg);
  end if;

  -- Decision 80 note: {roster_table}, from the payload's rows or, for the month
  -- roster emails, from the instructor's published classes that month.
  if coalesce(v_html, '') like '%{roster_table}%' or coalesce(v_txt, '') like '%{roster_table}%' then
    if p_payload ? 'roster_rows' then
      v_rows := p_payload -> 'roster_rows';
    elsif p_payload ? 'instructor_id' and p_payload ? 'month_ym' then
      select coalesce(jsonb_agg(jsonb_build_object(
               'day', to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon'),
               'time', fmt_clock(o.starts_at, s.timezone, v_fmt),
               'class', coalesce(o.name, ct.name, 'Class')) order by o.starts_at), '[]'::jsonb)
        into v_rows
        from class_occurrences o
        left join class_types ct on ct.id = o.class_type_id
       where o.studio_id = p_studio_id
         and o.instructor_id = (p_payload ->> 'instructor_id')::uuid
         and o.status = 'scheduled'
         and to_char(o.starts_at at time zone s.timezone, 'YYYY-MM') = p_payload ->> 'month_ym';
    end if;
    if v_rows is not null then
      select rt.html, rt.txt into v_rt_html, v_rt_txt from roster_table_render(v_rows) rt;
      v_html := replace(v_html, '{roster_table}', v_rt_html);
      v_txt  := replace(v_txt,  '{roster_table}', v_rt_txt);
      v_sub  := replace(v_sub,  '{roster_table}', '');
    end if;
  end if;

  -- Decision 117: the offer plan's price as of the send, and {promo_line}.
  -- A paragraph that is only {promo_line} is dropped when the line is empty.
  v_offer := nullif(p_payload ->> 'offer_plan_id', '')::uuid;
  if v_offer is not null then
    v_pr := plan_price_now_run(v_offer, now());
    if v_pr is not null then
      p_payload := p_payload || jsonb_build_object(
        'offer_price', fmt_money((v_pr ->> 'price_cents')::int, v_pr ->> 'currency'),
        'promo_line', case when nullif(v_pr ->> 'promotion_id', '') is not null
                           then (v_pr ->> 'promotion_name') || ': ' || (v_pr ->> 'pct') || '% off until '
                                || (v_pr ->> 'ends_label')
                           else '' end);
    end if;
  end if;
  v_promo := coalesce(p_payload ->> 'promo_line', '');
  if v_promo = '' then
    v_html := regexp_replace(coalesce(v_html, ''), '<p[^>]*>\s*\{promo_line\}\s*</p>\s*', '', 'g');
    v_txt  := regexp_replace(coalesce(v_txt, ''), E'\n\n[ \t]*\{promo_line\}[ \t]*(?=\n\n)', '', 'g');
    v_txt  := regexp_replace(v_txt, E'\n[ \t]*\{promo_line\}[ \t]*(?=\n|$)', '', 'g');
    v_txt  := regexp_replace(v_txt, E'^[ \t]*\{promo_line\}[ \t]*\n*', '');
  end if;

  -- Build 6b (Decision 152): a message that carries "wrapped_gift" gets its
  -- covered lines, bars and offer box here. No other message has the key, so
  -- every other email passes this block untouched.
  if jsonb_typeof(p_payload -> 'wrapped_gift') = 'object' then
    v_gift := p_payload -> 'wrapped_gift';
    select g.subject, g.txt, g.html into v_sub, v_txt, v_html
      from wrapped_gift_apply_run(v_sub, v_txt, v_html, v_gift) g;
    p_payload := p_payload - 'wrapped_gift';
  end if;

  -- Decision 80 (f): paired tokens. When the payload carries both {x_line} (or
  -- {x_text}) and {x_html}, the HTML part uses x_html and the text part uses the
  -- plain one, whichever the template names, so neither part loses a line.
  for k in select jsonb_object_keys(p_payload) loop
    if k ~ '_(line|text)$' then
      v_base := regexp_replace(k, '_(line|text)$', '');
      if p_payload ? (v_base || '_html') then
        v_html := replace(v_html, '{' || k || '}', '{' || v_base || '_html}');
        v_txt  := replace(v_txt,  '{' || v_base || '_html}', '{' || k || '}');
      end if;
    end if;
  end loop;
  -- Step 53 (101 (b), 134 (c) note): {x_table} and {x_button} carry their own
  -- HTML twin, {x_table_html} / {x_button_html}. The HTML part uses the twin and
  -- the text part the plain one, whichever the template names.
  for k in select jsonb_object_keys(p_payload) loop
    if k ~ '_(table|button)$' and p_payload ? (k || '_html') then
      v_html := replace(v_html, '{' || k || '}', '{' || k || '_html}');
      v_txt  := replace(v_txt,  '{' || k || '_html}', '{' || k || '}');
    end if;
  end loop;

  for k in select jsonb_object_keys(p_payload) loop
    v_sub  := replace(v_sub,  '{' || k || '}', coalesce(p_payload ->> k, ''));
    v_txt  := replace(v_txt,  '{' || k || '}', coalesce(p_payload ->> k, ''));
    v_html := replace(v_html, '{' || k || '}', coalesce(p_payload ->> k, ''));
  end loop;
  -- Decision 80 note: {flex_min} and {flex_cutoff} in every email.
  v_sub  := replace(replace(v_sub,  '{flex_min}', coalesce((select flex_min_bookings::text from studio_settings where studio_id = p_studio_id), '2')), '{flex_cutoff}', coalesce(flex_cutoff_words(p_studio_id), ''));
  v_txt  := replace(replace(v_txt,  '{flex_min}', coalesce((select flex_min_bookings::text from studio_settings where studio_id = p_studio_id), '2')), '{flex_cutoff}', coalesce(flex_cutoff_words(p_studio_id), ''));
  v_html := replace(replace(v_html, '{flex_min}', coalesce((select flex_min_bookings::text from studio_settings where studio_id = p_studio_id), '2')), '{flex_cutoff}', coalesce(flex_cutoff_words(p_studio_id), ''));
  for k in select unnest(array['first_name','studio_name']) loop
    v_sub  := replace(v_sub,  '{' || k || '}',
                      case k when 'first_name'
                             then coalesce(p_first_name, 'there')
                             else s.name end);
    v_txt  := replace(v_txt,  '{' || k || '}',
                      case k when 'first_name'
                             then coalesce(p_first_name, 'there')
                             else s.name end);
    v_html := replace(v_html, '{' || k || '}',
                      case k when 'first_name'
                             then coalesce(p_first_name, 'there')
                             else s.name end);
  end loop;

  -- Decision 80a fix: the class card's ONE detail line, built from the occurrence
  -- so every class email reads the same — Day · time · room · with {instructor},
  -- times via fmt_clock in the studio format, missing parts dropped cleanly.
  v_occ_id := nullif(p_payload ->> 'occurrence_id', '')::uuid;
  if v_occ_id is not null then
    select concat_ws(' · ',
             nullif(to_char(o.starts_at at time zone s.timezone, 'FMDy FMDD FMMon'), ''),
             fmt_clock(o.starts_at, s.timezone, v_fmt),
             nullif(rm.name, ''),
             nullif('with ' || split_part(coalesce(i.display_name, ''), ' ', 1), 'with '))
      into v_class_line
      from class_occurrences o
      left join rooms rm on rm.id = o.room_id
      left join instructors i on i.id = o.instructor_id
     where o.id = v_occ_id;
  end if;
  v_sub  := replace(v_sub,  '{class_line}', coalesce(v_class_line, ''));
  v_txt  := replace(v_txt,  '{class_line}', coalesce(v_class_line, ''));
  v_html := replace(v_html, '{class_line}', coalesce(v_class_line, ''));

  -- Decision 101: {class_when} — the instructor-facing class line, "Class on Day
  -- at time" plus the room ONLY when the studio has more than one. Resolved from
  -- occurrence_id, so every instructor template that carries it reads the same,
  -- and the room rule lives in one place. Known-optional (strip-exempt below).
  if v_occ_id is not null then
    select coalesce(o.name, ct.name, 'your class') || ' on '
           || to_char(o.starts_at at time zone s.timezone, 'FMDay FMDD FMMonth')
           || ' at ' || fmt_clock(o.starts_at, s.timezone, v_fmt)
           || case when (select count(*) from rooms where studio_id = s.id and status = 'active') > 1
                     and nullif(rm.name, '') is not null then ' in ' || rm.name else '' end
      into v_class_when
      from class_occurrences o
      left join class_types ct on ct.id = o.class_type_id
      left join rooms rm on rm.id = o.room_id
     where o.id = v_occ_id;
  end if;
  v_sub  := replace(v_sub,  '{class_when}', coalesce(v_class_when, ''));
  v_txt  := replace(v_txt,  '{class_when}', coalesce(v_class_when, ''));
  v_html := replace(v_html, '{class_when}', coalesce(v_class_when, ''));

  -- Decision 101: {schedule_link} — the instructor's own schedule. Filled for a
  -- staff recipient when the payload did not already supply it (the digest and a
  -- test send supply their own). Known-optional (strip-exempt below).
  if v_is_staff then
    v_sub  := replace(v_sub,  '{schedule_link}', instructor_portal_url(s.id, '/instructor/schedule'));
    v_txt  := replace(v_txt,  '{schedule_link}', instructor_portal_url(s.id, '/instructor/schedule'));
    v_html := replace(v_html, '{schedule_link}', instructor_portal_url(s.id, '/instructor/schedule'));
  end if;

  -- Decision 136: {directions_link} ("Get directions") and {directions_url}, a
  -- Google Maps link from the class's location when the payload names a class,
  -- else the studio's primary location. With neither coordinates nor an address
  -- the link is empty and the paragraph, line or button carrying it is dropped.
  if (coalesce(v_sub, '') || coalesce(v_txt, '') || coalesce(v_html, '')) ~ '\{directions_(link|url)\}' then
    if v_occ_id is not null then
      select o.location_id into v_loc from class_occurrences o where o.id = v_occ_id;
    end if;
    if v_loc is null then
      select l.id into v_loc from locations l
       where l.studio_id = s.id and l.status = 'active'
       order by l.is_primary desc, l.created_at limit 1;
    end if;
    v_dir := case when v_loc is not null then location_directions_url(v_loc) end;
    if v_dir is null then
      v_html := regexp_replace(coalesce(v_html, ''),
                  '<table[^>]*>(?:(?!</table>).)*\{directions_url\}(?:(?!</table>).)*</table>\s*', '', 'g');
      v_html := regexp_replace(v_html, '<p[^>]*>[^<]*\{directions_(link|url)\}[^<]*</p>\s*', '', 'g');
      v_txt  := regexp_replace(coalesce(v_txt, ''), E'\n\n[^\n]*\\{directions_(link|url)\\}[^\n]*(?=\n\n)', '', 'g');
      v_txt  := regexp_replace(v_txt, E'\n[^\n]*\\{directions_(link|url)\\}[^\n]*(?=\n|$)', '', 'g');
      v_txt  := regexp_replace(v_txt, E'^[^\n]*\\{directions_(link|url)\\}[^\n]*\n*', '');
    else
      v_txt  := replace(replace(v_txt, '{directions_link}', 'Get directions: ' || v_dir), '{directions_url}', v_dir);
      v_html := replace(replace(v_html, '{directions_link}',
                  '<a href="' || replace(v_dir, '&', '&amp;') || '">Get directions</a>'),
                  '{directions_url}', replace(v_dir, '&', '&amp;'));
    end if;
    v_sub := replace(replace(v_sub, '{directions_link}', ''), '{directions_url}', '');
  end if;

  -- Accent (80a): a static template button carries {accent}/{accent_on}.
  rule := coalesce(s.accent_color, '#78716C');
  v_on := email_on_accent(rule);
  v_html := replace(replace(v_html, '{accent_on}', v_on), '{accent}', rule);
  v_txt  := replace(replace(v_txt,  '{accent_on}', v_on), '{accent}', rule);

  -- STRIP any residual {token}: a known-optional one silently, anything else to
  -- empty AND recorded in `stripped` (deliver_notification logs it). No token
  -- ever reaches a member.
  for v_tok in
    select distinct (regexp_matches(coalesce(v_sub,'') || E'\n' || coalesce(v_txt,'') || E'\n' || coalesce(v_html,''),
                                    '\{([a-z_][a-z0-9_]*)\}', 'g'))[1]
  loop
    if not (v_tok = any (array['where_line','free_first_line','free_first_html',
                               'next_three_line','next_three_html','system_text','system_html','class_line',
                               'class_when','schedule_link','replaces_line','replaces_html','roster_table',
                               'button','promo_line','directions_link','directions_url'])) then
      v_stripped := array_append(v_stripped, v_tok);
    end if;
    v_sub  := replace(v_sub,  '{' || v_tok || '}', '');
    v_txt  := replace(v_txt,  '{' || v_tok || '}', '');
    v_html := replace(v_html, '{' || v_tok || '}', '');
  end loop;

  -- Audit wording fixes, 7 Dec (1): an optional line that came out empty leaves
  -- no gap. In the text part a run of blank lines closes to one blank line and
  -- leading blank lines go; in the HTML part an empty paragraph is dropped.
  if v_txt is not null then
    v_txt := regexp_replace(v_txt, E'\n[ \t]*(\n[ \t]*){2,}', E'\n\n', 'g');
    v_txt := regexp_replace(v_txt, E'^([ \t]*\n)+', '');
  end if;
  if v_html is not null then
    v_html := regexp_replace(v_html, '<p[^>]*>\s*</p>\s*', '', 'g');
  end if;

  -- Decision 136: the footer address is street, landmark if any, city.
  select location_address_line(l.id)
    into v_addr
    from locations l
   where l.studio_id = s.id and l.status = 'active'
   order by l.is_primary desc, l.created_at limit 1;

  if v_is_staff then
    v_link := coalesce(nullif(notification_setting('staff_app_origin'), ''),
                       'https://app.studiior.com') || '/billing';
  else
  v_link := 'https://' || s.slug || '.'
            || coalesce(notification_setting('member_app_domain'), 'studiior.app') || '/settings';
  end if;

  v_ig := nullif(s.instagram_handle, '');
  v_contact := nullif(concat_ws(' · ', s.contact_email, s.contact_phone,
                 case when v_ig is not null then '@' || v_ig else null end), '');
  v_contact_html := nullif(concat_ws(' · ', s.contact_email, s.contact_phone,
                 case when v_ig is not null
                      then '<a href="https://instagram.com/' || v_ig || '" style="color:#78716C">@' || v_ig || '</a>'
                      else null end), '');

  v_always := p_template_key in ('class_cancelled', 'instructor_substituted',
                                 'guest_invite', 'guest_host_cancelled',
                                 'guest_waiver_reminder', 'guest_waiver_host_nudge',
                                 'member_invite', 'payment_failed', 'staff_message',
                                 'platform_billing_warning', 'class_moved',
                                 'shift_application_received', 'shift_approved',
                                 'shift_declined', 'shift_withdrawn');

  v_foot_txt := concat_ws(E'\n',
    v_contact, v_addr,
    case when v_is_staff then case when p_recipient_role = 'owner' then 'Your billing: ' || v_link end
         when p_template_key in ('member_invite', 'instructor_invite', 'guest_invite', 'guest_waiver_reminder')
         then 'You are getting this because ' || s.name || ' set up your account.'
         when v_always
         then 'We always send this one. It is about your booking or your membership. '
              || 'Choose which other emails you get: ' || v_link
         else 'Choose which emails you get: ' || v_link end);

  v_foot_html := concat_ws('<br>',
    v_contact_html, v_addr,
    case when v_is_staff then case when p_recipient_role = 'owner' then '<a href="' || v_link || '" style="color:#78716C">Your billing</a>' end
         when p_template_key in ('member_invite', 'instructor_invite', 'guest_invite', 'guest_waiver_reminder')
         then 'You are getting this because ' || s.name || ' set up your account.'
         when v_always
         then 'We always send this one. It is about your booking or your membership. '
              || '<a href="' || v_link || '" style="color:#78716C">Choose which other emails you get</a>'
         else '<a href="' || v_link || '" style="color:#78716C">Choose which emails you get</a>' end);

  v_logo := case when s.logo_url is not null
    then '<img src="' || s.logo_url || '" alt="' || replace(s.name, '"', '')
         || '" width="40" height="40" style="display:block;border:0;border-radius:6px" />'
    else '<div style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;'
         || 'font-weight:600;font-size:18px;color:#14170E">' || s.name || '</div>' end;

  -- The FLUID frame. The content table ("sd-card") is width 100% / max-width 600px
  -- so it reflows on a phone; the <style> media query shrinks the padding and body
  -- text under 480px and caps images; the MSO ghost table stays 600 for Outlook.
  return query select v_sub, v_txt || E'\n\n--\n' || v_foot_txt,
    '<style>'
      || '.sd-body img{max-width:100%;height:auto}'
      || '@media only screen and (max-width:480px){'
      || '.sd-card{width:100%!important;border-radius:0!important}'
      || '.sd-pad{padding-left:16px!important;padding-right:16px!important}'
      || '.sd-body{font-size:14px!important;line-height:22px!important}'
      || '}'
      || '</style>'
      || '<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" '
      || 'style="background:#F5F5F4;margin:0;padding:0;width:100%"><tr>'
      || '<td align="center" style="padding:24px 12px">'
      || '<!--[if mso]><table role="presentation" width="600" cellspacing="0" cellpadding="0" border="0"><tr><td><![endif]-->'
      || '<table role="presentation" width="100%" class="sd-card" cellspacing="0" cellpadding="0" border="0" '
      || 'style="width:100%;max-width:600px;background:#FFFFFF;border-radius:12px">'
      -- Build 6b: the Wrapped banner takes the place of the logo strip, only
      -- for a message that carries one.
      || case when nullif(v_gift ->> 'banner_html', '') is not null
              then '<tr><td style="padding:0 0 10px 0">' || (v_gift ->> 'banner_html') || '</td></tr>'
              else ''
      || '<tr><td class="sd-pad" style="padding:28px 28px 0 28px">'
      || v_logo
      || '<div style="height:3px;width:44px;background:' || rule || ';margin:16px 0 4px"></div>'
      || '</td></tr>'
         end
      || '<tr><td class="sd-pad sd-body" style="padding:12px 28px 8px 28px;font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;'
      || 'font-size:15px;line-height:22px;color:#14170E">'
      || v_html
      || '</td></tr>'
      || '<tr><td class="sd-pad" style="padding:16px 28px 28px 28px">'
      || '<div style="border-top:1px solid #E7E5E4;padding-top:14px;'
      || 'font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;'
      || 'font-size:13px;line-height:18px;color:#78716C">' || v_foot_html || '</div>'
      || '</td></tr></table>'
      || '<!--[if mso]></td></tr></table><![endif]-->'
      || '</td></tr></table>',
    v_stripped;
end $function$;

-- ---- 10. wrapped_queue_run, re-issued: the queued email carries the gift data ----------------
CREATE OR REPLACE FUNCTION public.wrapped_queue_run(p_season_id uuid, p_resume boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ws wrapped_seasons%rowtype; s studios%rowtype; r record; ch text; v_ok boolean;
        v_dedupe text; v_nid uuid; v_tok jsonb; v_title text; v_body text; k text;
        v_psub text; v_pbody text; v_push_on boolean; v_url text;
        n_email int := 0; n_push int := 0;
        v_offer_line text; v_offer_ids uuid[];
begin
  select * into ws from wrapped_seasons where id = p_season_id;
  if not found then return null; end if;
  select * into s from studios where id = ws.studio_id;
  select m.subject, m.body into v_psub, v_pbody from wrapped_message_run(ws.studio_id, 'wrapped_ready_push') m;
  v_push_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_ready_push'), true)
               and nullif(btrim(coalesce(v_psub, '')), '') is not null;
  v_url := member_portal_url(ws.studio_id, '/wrapped');
  -- Build 5: the offer sentence, and who will see the offer ticket on opening.
  v_offer_line := coalesce(wrapped_offer_line_run(ws.id), '');
  v_offer_ids := coalesce(array(select o.member_id from wrapped_offer_members_run(ws.studio_id, ws.id) o), '{}'::uuid[]);

  for r in select t.*, e.tokens as gift_tokens  -- Build 6b: the gift data, fixed as the email is queued
             from wrapped_targets_run(ws.studio_id, ws.id) t
             left join wrapped_email_tokens_run(ws.studio_id, ws.id) e on e.member_id = t.member_id loop
    foreach ch in array array['email', 'push'] loop
      v_ok := case ch when 'email' then r.email_ok else r.push_ok and v_push_on end;
      continue when not coalesce(v_ok, false);
      v_dedupe := null;
      if coalesce(p_resume, false) then
        update wrapped_sends x
           set state = 'queued', attempt = x.attempt + 1, queued_at = now(),
               dedupe_key = 'wrapped_ready:' || ws.id::text || ':' || r.member_id::text || ':' || ch || ':' || (x.attempt + 1)::text
         where x.season_id = ws.id and x.member_id = r.member_id and x.channel = ch and x.state = 'held'
        returning x.dedupe_key into v_dedupe;
      else
        insert into wrapped_sends (studio_id, season_id, member_id, channel, dedupe_key)
        values (ws.studio_id, ws.id, r.member_id, ch,
                'wrapped_ready:' || ws.id::text || ':' || r.member_id::text || ':' || ch || ':1')
        on conflict (season_id, member_id, channel) do nothing
        returning dedupe_key into v_dedupe;
      end if;
      continue when v_dedupe is null;

      v_tok := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'classes', r.classes::text, 'classes_word', case when r.classes = 1 then 'class' else 'classes' end);
      if ch = 'email' then
        -- Build 5: exactly 1 class gets the first-class email; the offer line
        -- is empty for everyone who will not see the ticket.
        v_nid := queue_notification(ws.studio_id, r.member_id,
                   case when r.classes = 1 then 'wrapped_ready_first' else 'wrapped_ready' end,
                   v_tok || jsonb_build_object(
                     'wrapped_url', v_url,
                     'offer_line', case when r.member_id = any (v_offer_ids) then v_offer_line else '' end,
                     'unsubscribe_url', member_portal_url(ws.studio_id, '/unsubscribe/' || r.marketing_token::text))
                     || coalesce(r.gift_tokens, '{}'::jsonb),  -- Build 6b
                   v_dedupe, now());
        if v_nid is null then
          update wrapped_sends set state = 'skipped'
           where season_id = ws.id and member_id = r.member_id and channel = 'email';
        else
          update wrapped_sends set notification_id = v_nid
           where season_id = ws.id and member_id = r.member_id and channel = 'email';
          n_email := n_email + 1;
        end if;
      else
        v_title := v_psub; v_body := coalesce(v_pbody, '');
        for k in select jsonb_object_keys(v_tok) loop
          v_title := replace(v_title, '{' || k || '}', v_tok ->> k);
          v_body := replace(v_body, '{' || k || '}', v_tok ->> k);
        end loop;
        -- the existing template-less push: its own title, message and link,
        -- held to 8:00 when it is quiet hours in the studio
        perform push_enqueue_run(ws.studio_id, null, 'broadcast', r.member_id, null,
                  jsonb_build_object('title', btrim(v_title), 'body', btrim(v_body), 'url', v_url),
                  v_dedupe, push_quiet_shift(s.timezone, now()));
        n_push := n_push + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('emails', n_email, 'pushes', n_push);
end $function$;

-- ---- 11. wrapped_send_test, re-issued: sample figures, said to be samples -------------------
CREATE OR REPLACE FUNCTION public.wrapped_send_test(p_season_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_email text; v_fname text; v_classes int; v_sample boolean := false;
        v_notif uuid; v_stripped text[];
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager sends a test' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id;
  select * into s from studios where id = v_studio;
  select ss.email, split_part(coalesce(pr.full_name, ss.email), ' ', 1)
    into v_email, v_fname
    from studio_staff ss left join profiles pr on pr.id = ss.user_id
   where ss.studio_id = v_studio and ss.user_id = auth.uid() and ss.status = 'active'
   order by ss.id limit 1;
  if coalesce(v_email, '') = '' then
    raise exception 'no email on file for your account' using errcode = 'PT422';
  end if;

  select count(*)::int into v_classes
    from wrapped_attended_run(v_studio, now()) a
    join members m on m.id = a.member_id
   where m.user_id = auth.uid()
     and a.local_start::date between ws.starts_on and ws.ends_on;
  v_classes := 12; v_sample := true;  -- Build 6b: the test always shows sample figures

  insert into notifications (studio_id, recipient_type, member_id, template_key, channel,
                             payload, dedupe_key, scheduled_for, status)
  values (v_studio, 'member', null,
          case when v_classes = 1 then 'wrapped_ready_first' else 'wrapped_ready' end, 'email',
          jsonb_build_object(
            'to_email', v_email, 'first_name', coalesce(nullif(v_fname, ''), 'there'),
            'studio_name', s.name, 'season_name', ws.name,
            'classes', v_classes::text, 'classes_word', case when v_classes = 1 then 'class' else 'classes' end,
            'wrapped_url', member_portal_url(v_studio, '/wrapped'),
            'offer_line', coalesce(wrapped_offer_line_run(p_season_id), ''),
            'unsubscribe_url', member_portal_url(v_studio, '/unsubscribe/preview'))
            -- Build 6b: the gift data with sample figures, and a subject that says so
            || coalesce(wrapped_email_sample_run(p_season_id, 'member'), '{}'::jsonb)
            || jsonb_build_object('subject_override', '[Sample] ' || coalesce(
                 (select w.subject from wrapped_message_run(v_studio, 'wrapped_ready') w), '')),
          'wrapped_test:' || p_season_id::text || ':' || auth.uid()::text || ':'
            || (extract(epoch from clock_timestamp()) * 1000)::bigint,
          now(), 'scheduled')
  returning id into v_notif;

  select r.stripped into v_stripped from render_notification(v_notif) r;
  if v_stripped is not null and array_length(v_stripped, 1) > 0 then
    delete from notifications where id = v_notif;
    raise exception 'This test needs data we could not fill: %',
      array_to_string(v_stripped, ', ') using errcode = 'PT422';
  end if;
  return jsonb_build_object('ok', true, 'to_email', v_email, 'classes', v_classes, 'sample', v_sample,
                            'offer_line', coalesce(wrapped_offer_line_run(p_season_id), '') <> '');
end $function$;

-- ---- 12. wrapped_coach_queue_run, re-issued: the queued email carries the gift data ----------
CREATE OR REPLACE FUNCTION public.wrapped_coach_queue_run(p_season_id uuid, p_resume boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ws wrapped_seasons%rowtype; s studios%rowtype; r record; ch text; v_ok boolean;
        v_dedupe text; v_nid uuid; v_tok jsonb; v_title text; v_body text; k text;
        v_psub text; v_pbody text; v_push_on boolean; v_email_on boolean; v_url text;
        n_email int := 0; n_push int := 0;
begin
  select * into ws from wrapped_seasons where id = p_season_id;
  if not found then return null; end if;
  select * into s from studios where id = ws.studio_id;
  select m.subject, m.body into v_psub, v_pbody from wrapped_message_run(ws.studio_id, 'wrapped_coach_ready_push') m;
  v_push_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_coach_ready_push'), true)
               and nullif(btrim(coalesce(v_psub, '')), '') is not null;
  v_email_on := coalesce(studio_template_enabled(ws.studio_id, 'wrapped_coach_ready'), true);
  v_url := member_portal_url(ws.studio_id, '/instructor/wrapped');

  for r in select t.*, e.tokens as gift_tokens  -- Build 6b: the gift data, fixed as the email is queued
             from wrapped_coach_targets_run(ws.studio_id, ws.id) t
             left join wrapped_coach_email_tokens_run(ws.studio_id, ws.id) e on e.instructor_id = t.instructor_id loop
    foreach ch in array array['email', 'push'] loop
      v_ok := case ch when 'email' then r.email_ok and v_email_on else r.push_ok and v_push_on end;
      continue when not coalesce(v_ok, false);
      v_dedupe := null;
      if coalesce(p_resume, false) then
        update wrapped_coach_sends x
           set state = 'queued', attempt = x.attempt + 1, queued_at = now(),
               dedupe_key = 'wrapped_coach_ready:' || ws.id::text || ':' || r.instructor_id::text || ':' || ch || ':' || (x.attempt + 1)::text
         where x.season_id = ws.id and x.instructor_id = r.instructor_id and x.channel = ch and x.state = 'held'
        returning x.dedupe_key into v_dedupe;
      else
        insert into wrapped_coach_sends (studio_id, season_id, instructor_id, channel, dedupe_key)
        values (ws.studio_id, ws.id, r.instructor_id, ch,
                'wrapped_coach_ready:' || ws.id::text || ':' || r.instructor_id::text || ':' || ch || ':1')
        on conflict (season_id, instructor_id, channel) do nothing
        returning dedupe_key into v_dedupe;
      end if;
      continue when v_dedupe is null;

      v_tok := jsonb_build_object(
        'first_name', r.first_name, 'studio_name', s.name, 'season_name', ws.name,
        'classes', r.classes::text, 'classes_word', case when r.classes = 1 then 'class' else 'classes' end,
        'members', r.members::text, 'members_word', case when r.members = 1 then 'member' else 'members' end);
      if ch = 'email' then
        v_nid := null;
        insert into notifications (studio_id, recipient_type, user_id, template_key, channel,
                                   payload, dedupe_key, scheduled_for, status)
        values (ws.studio_id, 'staff', r.user_id, 'wrapped_coach_ready', 'email',
                v_tok || jsonb_build_object('wrapped_url', v_url)
                  || coalesce(r.gift_tokens, '{}'::jsonb),  -- Build 6b
                v_dedupe, now(), 'scheduled')
        on conflict (dedupe_key) do nothing
        returning id into v_nid;
        if v_nid is null then
          update wrapped_coach_sends set state = 'skipped'
           where season_id = ws.id and instructor_id = r.instructor_id and channel = 'email';
        else
          update wrapped_coach_sends set notification_id = v_nid
           where season_id = ws.id and instructor_id = r.instructor_id and channel = 'email';
          n_email := n_email + 1;
        end if;
      else
        v_title := v_psub; v_body := coalesce(v_pbody, '');
        for k in select jsonb_object_keys(v_tok) loop
          v_title := replace(v_title, '{' || k || '}', v_tok ->> k);
          v_body := replace(v_body, '{' || k || '}', v_tok ->> k);
        end loop;
        -- the template-less push: its own title, message and link, held to
        -- 8:00 when it is quiet hours in the studio
        perform push_enqueue_run(ws.studio_id, null, 'broadcast', null, r.user_id,
                  jsonb_build_object('title', btrim(v_title), 'body', btrim(v_body), 'url', v_url),
                  v_dedupe, push_quiet_shift(s.timezone, now()));
        n_push := n_push + 1;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('emails', n_email, 'pushes', n_push);
end $function$;

-- ---- 13. wrapped_coach_send_test, re-issued: sample figures, said to be samples -------------
CREATE OR REPLACE FUNCTION public.wrapped_coach_send_test(p_season_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_studio uuid; ws wrapped_seasons%rowtype; s studios%rowtype;
        v_email text; v_fname text; v_notif uuid; v_stripped text[];
begin
  select w.studio_id into v_studio from wrapped_seasons w where w.id = p_season_id;
  if v_studio is null or not coalesce(is_manager_up(v_studio), false) then
    raise exception 'only an owner or manager sends a test' using errcode = 'PT403';
  end if;
  select * into ws from wrapped_seasons where id = p_season_id;
  select * into s from studios where id = v_studio;
  select ss.email, split_part(coalesce(pr.full_name, ss.email), ' ', 1)
    into v_email, v_fname
    from studio_staff ss left join profiles pr on pr.id = ss.user_id
   where ss.studio_id = v_studio and ss.user_id = auth.uid() and ss.status = 'active'
   order by ss.id limit 1;
  if coalesce(v_email, '') = '' then
    raise exception 'no email on file for your account' using errcode = 'PT422';
  end if;

  insert into notifications (studio_id, recipient_type, member_id, template_key, channel,
                             payload, dedupe_key, scheduled_for, status)
  values (v_studio, 'member', null, 'wrapped_coach_ready', 'email',
          jsonb_build_object(
            'to_email', v_email, 'first_name', coalesce(nullif(v_fname, ''), 'there'),
            'studio_name', s.name, 'season_name', ws.name,
            'classes', '24', 'classes_word', 'classes',
            'members', '60', 'members_word', 'members',
            'wrapped_url', member_portal_url(v_studio, '/instructor/wrapped'))
            -- Build 6b: the gift data with sample figures, and a subject that says so
            || coalesce(wrapped_email_sample_run(p_season_id, 'coach'), '{}'::jsonb)
            || jsonb_build_object('subject_override', '[Sample] ' || coalesce(
                 (select w.subject from wrapped_message_run(v_studio, 'wrapped_coach_ready') w), '')),
          'wrapped_coach_test:' || p_season_id::text || ':' || auth.uid()::text || ':'
            || (extract(epoch from clock_timestamp()) * 1000)::bigint,
          now(), 'scheduled')
  returning id into v_notif;

  select r.stripped into v_stripped from render_notification(v_notif) r;
  if v_stripped is not null and array_length(v_stripped, 1) > 0 then
    delete from notifications where id = v_notif;
    raise exception 'This test needs data we could not fill: %',
      array_to_string(v_stripped, ', ') using errcode = 'PT422';
  end if;
  return jsonb_build_object('ok', true, 'to_email', v_email, 'classes', 24, 'sample', true);
end $function$;

-- ---- 14. The three emails, shared wording ---------------------------------------------------
-- Written by the composer (lib/email-body.mjs) from the text beside it, so the
-- stored HTML is what Templates would save.
update notification_templates
   set subject = '{first_name}, open your year-end Wrapped with {studio_name}',
       text_body = 'Hi {first_name},

We wrapped up your whole year at {studio_name}, and there are a few surprises inside.

::: gift
We''ll give you one for free
{classes}
classes this season
:::

::: wrapped
The rest is still wrapped:
🔥 You burned {bar_flames} flames
💗 Your #1 coach is {bar_coach}
✨ Your persona: The {bar_persona}
🎀 You are Day One #{bar_dayone}
:::

::: surprise
**One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.** It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.
:::

[Open my year-end Wrapped 🎀]({wrapped_url}){button}

{studio_name}

Unsubscribe: {unsubscribe_url}',
       html_body = '<p>Hi {first_name},</p>
<p>We wrapped up your whole year at {studio_name}, and there are a few surprises inside.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0"><tr><td align="center" bgcolor="#FFF5F9" style="background:#FFF5F9;border:2px solid #4A1A2C;border-radius:16px;padding:22px 16px 20px"><div style="font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:16px;letter-spacing:3px;text-transform:uppercase;color:#4A1A2C">We&#39;ll give you one for free</div><div style="font-family:''Arial Black'',''Helvetica Neue'',Helvetica,Arial,sans-serif;font-size:64px;line-height:70px;font-weight:900;font-style:italic;letter-spacing:-2px;color:#F0127A;margin:6px 0 4px">{classes}</div><div style="font-family:Georgia,''Times New Roman'',serif;font-size:20px;line-height:26px;font-style:italic;color:#4A1A2C">classes this season</div></td></tr></table>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 8px"><tr><td style="padding:0 0 4px;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;font-weight:700;letter-spacing:3px;text-transform:uppercase;color:#F0127A">The rest is still wrapped:</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🔥 You burned {bar_flames} flames</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💗 Your #1 coach is {bar_coach}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">✨ Your persona: The {bar_persona}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🎀 You are Day One #{bar_dayone}</td></tr></table>
<table data-gift="box" role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 6px"><tr><td bgcolor="#4A1A2C" style="background:#4A1A2C;border-radius:12px;padding:14px 16px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:22px;color:#FFFFFF"><strong>One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.</strong> It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.</td></tr></table>
<table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0" style="margin:22px auto 18px"><tr><td align="center" bgcolor="#F0127A" style="background:#F0127A;border:2px solid #4A1A2C;border-bottom:5px solid #4A1A2C;border-radius:999px"><a href="{wrapped_url}" style="display:inline-block;padding:14px 22px;font-family:''Courier New'',Courier,monospace;font-size:13px;font-weight:700;letter-spacing:1.5px;line-height:18px;text-transform:uppercase;color:#FFFFFF;text-decoration:none;border-radius:999px">Open my year-end Wrapped 🎀</a></td></tr></table>
<p>{studio_name}</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>'
 where key = 'wrapped_ready';

update notification_templates
   set subject = '{first_name}, open your year-end Wrapped with {studio_name}',
       text_body = 'Hi {first_name},

You took your first class with us this year, and we wrapped it up for you. There are a few surprises inside.

::: gift
We''ll give you one for free
{first_class_date}
the day it all started
:::

::: wrapped
The rest is still wrapped:
🔥 You burned {bar_flames} flames in one class
💗 Your first coach was {bar_coach}
✨ Your persona: The {bar_persona}
🎀 You are Day One #{bar_dayone}
:::

::: surprise
**One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.** It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.
:::

[Open my year-end Wrapped 🎀]({wrapped_url}){button}

{studio_name}

Unsubscribe: {unsubscribe_url}',
       html_body = '<p>Hi {first_name},</p>
<p>You took your first class with us this year, and we wrapped it up for you. There are a few surprises inside.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0"><tr><td align="center" bgcolor="#FFF5F9" style="background:#FFF5F9;border:2px solid #4A1A2C;border-radius:16px;padding:22px 16px 20px"><div style="font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:16px;letter-spacing:3px;text-transform:uppercase;color:#4A1A2C">We&#39;ll give you one for free</div><div style="font-family:''Arial Black'',''Helvetica Neue'',Helvetica,Arial,sans-serif;font-size:64px;line-height:70px;font-weight:900;font-style:italic;letter-spacing:-2px;color:#F0127A;margin:6px 0 4px">{first_class_date}</div><div style="font-family:Georgia,''Times New Roman'',serif;font-size:20px;line-height:26px;font-style:italic;color:#4A1A2C">the day it all started</div></td></tr></table>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 8px"><tr><td style="padding:0 0 4px;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;font-weight:700;letter-spacing:3px;text-transform:uppercase;color:#F0127A">The rest is still wrapped:</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🔥 You burned {bar_flames} flames in one class</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💗 Your first coach was {bar_coach}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">✨ Your persona: The {bar_persona}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🎀 You are Day One #{bar_dayone}</td></tr></table>
<table data-gift="box" role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 6px"><tr><td bgcolor="#4A1A2C" style="background:#4A1A2C;border-radius:12px;padding:14px 16px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:22px;color:#FFFFFF"><strong>One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.</strong> It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.</td></tr></table>
<table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0" style="margin:22px auto 18px"><tr><td align="center" bgcolor="#F0127A" style="background:#F0127A;border:2px solid #4A1A2C;border-bottom:5px solid #4A1A2C;border-radius:999px"><a href="{wrapped_url}" style="display:inline-block;padding:14px 22px;font-family:''Courier New'',Courier,monospace;font-size:13px;font-weight:700;letter-spacing:1.5px;line-height:18px;text-transform:uppercase;color:#FFFFFF;text-decoration:none;border-radius:999px">Open my year-end Wrapped 🎀</a></td></tr></table>
<p>{studio_name}</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>'
 where key = 'wrapped_ready_first';

update notification_templates
   set subject = '{first_name}, open your year-end Wrapped with {studio_name}',
       text_body = 'Hi {first_name},

We wrapped up your whole year of teaching at {studio_name}, and there are a few surprises inside.

::: gift
We''ll give you one for free
{classes}
{classes_word} taught this season
:::

::: wrapped
The rest is still wrapped:
💪🏻 You moved {bar_members} members
✨ Your signature class is {bar_signature}
💗 Your regulars: {bar_regulars}
🔥 Your coach persona: The {bar_persona}
:::

[Open my year-end Wrapped 🎀]({wrapped_url}){button}

Thank you!

{studio_name}',
       html_body = '<p>Hi {first_name},</p>
<p>We wrapped up your whole year of teaching at {studio_name}, and there are a few surprises inside.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0"><tr><td align="center" bgcolor="#FFF5F9" style="background:#FFF5F9;border:2px solid #4A1A2C;border-radius:16px;padding:22px 16px 20px"><div style="font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:16px;letter-spacing:3px;text-transform:uppercase;color:#4A1A2C">We&#39;ll give you one for free</div><div style="font-family:''Arial Black'',''Helvetica Neue'',Helvetica,Arial,sans-serif;font-size:64px;line-height:70px;font-weight:900;font-style:italic;letter-spacing:-2px;color:#F0127A;margin:6px 0 4px">{classes}</div><div style="font-family:Georgia,''Times New Roman'',serif;font-size:20px;line-height:26px;font-style:italic;color:#4A1A2C">{classes_word} taught this season</div></td></tr></table>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 8px"><tr><td style="padding:0 0 4px;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;font-weight:700;letter-spacing:3px;text-transform:uppercase;color:#F0127A">The rest is still wrapped:</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💪🏻 You moved {bar_members} members</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">✨ Your signature class is {bar_signature}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💗 Your regulars: {bar_regulars}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🔥 Your coach persona: The {bar_persona}</td></tr></table>
<table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0" style="margin:22px auto 18px"><tr><td align="center" bgcolor="#F0127A" style="background:#F0127A;border:2px solid #4A1A2C;border-bottom:5px solid #4A1A2C;border-radius:999px"><a href="{wrapped_url}" style="display:inline-block;padding:14px 22px;font-family:''Courier New'',Courier,monospace;font-size:13px;font-weight:700;letter-spacing:1.5px;line-height:18px;text-transform:uppercase;color:#FFFFFF;text-decoration:none;border-radius:999px">Open my year-end Wrapped 🎀</a></td></tr></table>
<p>Thank you!</p>
<p>{studio_name}</p>'
 where key = 'wrapped_coach_ready';

-- ---- 15. Reform's own wording, approved by Deanna on 23 Dec 2026 -----------------------------
-- Each replaces Reform's build 5 or 6 wording only while that wording is still
-- exactly as those builds left it (matched by fingerprint), so an edit made in
-- Templates since then is never overwritten.
update notification_templates_overrides o
   set subject = '{first_name}, open your year-end Wrapped with RPC 🎀',
       body = 'Hi {first_name},

We wrapped up your whole year on the reformer, and there are a few surprises inside.

::: gift
We''ll give you one for free
{classes}
classes on the reformer this season
:::

::: wrapped
The rest is still wrapped:
🔥 You burned {bar_flames} flames
💗 Your #1 coach is {bar_coach}
✨ Your RPC persona: The {bar_persona}
🎀 You are Day One #{bar_dayone}
:::

::: surprise
**One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.** It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.
:::

[Open my year-end Wrapped 🎀]({wrapped_url}){button}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
       body_text = 'Hi {first_name},

We wrapped up your whole year on the reformer, and there are a few surprises inside.

We''ll give you one for free
{classes}
classes on the reformer this season

The rest is still wrapped:
🔥 You burned {bar_flames} flames
💗 Your #1 coach is {bar_coach}
✨ Your RPC persona: The {bar_persona}
🎀 You are Day One #{bar_dayone}

One more surprise: a Wrapped-only {offer_pct}% off is waiting inside. It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.

Open my year-end Wrapped 🎀: {wrapped_url}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
       body_html = '<p>Hi {first_name},</p>
<p>We wrapped up your whole year on the reformer, and there are a few surprises inside.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0"><tr><td align="center" bgcolor="#FFF5F9" style="background:#FFF5F9;border:2px solid #4A1A2C;border-radius:16px;padding:22px 16px 20px"><div style="font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:16px;letter-spacing:3px;text-transform:uppercase;color:#4A1A2C">We&#39;ll give you one for free</div><div style="font-family:''Arial Black'',''Helvetica Neue'',Helvetica,Arial,sans-serif;font-size:64px;line-height:70px;font-weight:900;font-style:italic;letter-spacing:-2px;color:#F0127A;margin:6px 0 4px">{classes}</div><div style="font-family:Georgia,''Times New Roman'',serif;font-size:20px;line-height:26px;font-style:italic;color:#4A1A2C">classes on the reformer this season</div></td></tr></table>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 8px"><tr><td style="padding:0 0 4px;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;font-weight:700;letter-spacing:3px;text-transform:uppercase;color:#F0127A">The rest is still wrapped:</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🔥 You burned {bar_flames} flames</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💗 Your #1 coach is {bar_coach}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">✨ Your RPC persona: The {bar_persona}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🎀 You are Day One #{bar_dayone}</td></tr></table>
<table data-gift="box" role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 6px"><tr><td bgcolor="#4A1A2C" style="background:#4A1A2C;border-radius:12px;padding:14px 16px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:22px;color:#FFFFFF"><strong>One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.</strong> It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.</td></tr></table>
<table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0" style="margin:22px auto 18px"><tr><td align="center" bgcolor="#F0127A" style="background:#F0127A;border:2px solid #4A1A2C;border-bottom:5px solid #4A1A2C;border-radius:999px"><a href="{wrapped_url}" style="display:inline-block;padding:14px 22px;font-family:''Courier New'',Courier,monospace;font-size:13px;font-weight:700;letter-spacing:1.5px;line-height:18px;text-transform:uppercase;color:#FFFFFF;text-decoration:none;border-radius:999px">Open my year-end Wrapped 🎀</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>',
       updated_at = now()
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective' and o.key = 'wrapped_ready'
   and md5(o.subject || o.body || coalesce(o.body_text, '') || o.body_html) = 'b61149af26fd3862f176b0e5936d8bcb';

update notification_templates_overrides o
   set subject = '{first_name}, open your year-end Wrapped with RPC 🎀',
       body = 'Hi {first_name},

You took your first class on the reformer this year, and we wrapped it up for you. There are a few surprises inside.

::: gift
We''ll give you one for free
{first_class_date}
the day it all started
:::

::: wrapped
The rest is still wrapped:
🔥 You burned {bar_flames} flames in one class
💗 Your first coach was {bar_coach}
✨ Your RPC persona: The {bar_persona}
🎀 You are Day One #{bar_dayone}
:::

::: surprise
**One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.** It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.
:::

[Open my year-end Wrapped 🎀]({wrapped_url}){button}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
       body_text = 'Hi {first_name},

You took your first class on the reformer this year, and we wrapped it up for you. There are a few surprises inside.

We''ll give you one for free
{first_class_date}
the day it all started

The rest is still wrapped:
🔥 You burned {bar_flames} flames in one class
💗 Your first coach was {bar_coach}
✨ Your RPC persona: The {bar_persona}
🎀 You are Day One #{bar_dayone}

One more surprise: a Wrapped-only {offer_pct}% off is waiting inside. It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.

Open my year-end Wrapped 🎀: {wrapped_url}

See you at the reformer!🎀

RPC Studio

Unsubscribe: {unsubscribe_url}',
       body_html = '<p>Hi {first_name},</p>
<p>You took your first class on the reformer this year, and we wrapped it up for you. There are a few surprises inside.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0"><tr><td align="center" bgcolor="#FFF5F9" style="background:#FFF5F9;border:2px solid #4A1A2C;border-radius:16px;padding:22px 16px 20px"><div style="font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:16px;letter-spacing:3px;text-transform:uppercase;color:#4A1A2C">We&#39;ll give you one for free</div><div style="font-family:''Arial Black'',''Helvetica Neue'',Helvetica,Arial,sans-serif;font-size:64px;line-height:70px;font-weight:900;font-style:italic;letter-spacing:-2px;color:#F0127A;margin:6px 0 4px">{first_class_date}</div><div style="font-family:Georgia,''Times New Roman'',serif;font-size:20px;line-height:26px;font-style:italic;color:#4A1A2C">the day it all started</div></td></tr></table>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 8px"><tr><td style="padding:0 0 4px;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;font-weight:700;letter-spacing:3px;text-transform:uppercase;color:#F0127A">The rest is still wrapped:</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🔥 You burned {bar_flames} flames in one class</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💗 Your first coach was {bar_coach}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">✨ Your RPC persona: The {bar_persona}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🎀 You are Day One #{bar_dayone}</td></tr></table>
<table data-gift="box" role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 6px"><tr><td bgcolor="#4A1A2C" style="background:#4A1A2C;border-radius:12px;padding:14px 16px;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:22px;color:#FFFFFF"><strong>One more surprise: a Wrapped-only {offer_pct}% off is waiting inside.</strong> It starts the moment you open it and lasts {offer_hours} {offer_hours_word}.</td></tr></table>
<table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0" style="margin:22px auto 18px"><tr><td align="center" bgcolor="#F0127A" style="background:#F0127A;border:2px solid #4A1A2C;border-bottom:5px solid #4A1A2C;border-radius:999px"><a href="{wrapped_url}" style="display:inline-block;padding:14px 22px;font-family:''Courier New'',Courier,monospace;font-size:13px;font-weight:700;letter-spacing:1.5px;line-height:18px;text-transform:uppercase;color:#FFFFFF;text-decoration:none;border-radius:999px">Open my year-end Wrapped 🎀</a></td></tr></table>
<p>See you at the reformer!🎀</p>
<p>RPC Studio</p>
<p style="color:#78716C;font-size:13px;line-height:18px;margin-top:24px"><a href="{unsubscribe_url}" style="color:#57534E">Unsubscribe</a></p>',
       updated_at = now()
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective' and o.key = 'wrapped_ready_first'
   and md5(o.subject || o.body || coalesce(o.body_text, '') || o.body_html) = 'a2f6ffeaa05eb73c23d9daddeec79756';

update notification_templates_overrides o
   set subject = '{first_name}, open your year-end Wrapped with RPC 🎀',
       body = 'Hi Coach {first_name},

We wrapped up your whole year of teaching at RPC, and there are a few surprises inside.

::: gift
We''ll give you one for free
{classes}
{classes_word} taught this season
:::

::: wrapped
The rest is still wrapped:
💪🏻 You moved {bar_members} members on the reformer
✨ Your signature class is {bar_signature}
💗 Your regulars: {bar_regulars}
🔥 Your coach persona: The {bar_persona}
:::

[Open my year-end Wrapped 🎀]({wrapped_url}){button}

Thank you!

RPC Studio',
       body_text = 'Hi Coach {first_name},

We wrapped up your whole year of teaching at RPC, and there are a few surprises inside.

We''ll give you one for free
{classes}
{classes_word} taught this season

The rest is still wrapped:
💪🏻 You moved {bar_members} members on the reformer
✨ Your signature class is {bar_signature}
💗 Your regulars: {bar_regulars}
🔥 Your coach persona: The {bar_persona}

Open my year-end Wrapped 🎀: {wrapped_url}

Thank you!

RPC Studio',
       body_html = '<p>Hi Coach {first_name},</p>
<p>We wrapped up your whole year of teaching at RPC, and there are a few surprises inside.</p>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0"><tr><td align="center" bgcolor="#FFF5F9" style="background:#FFF5F9;border:2px solid #4A1A2C;border-radius:16px;padding:22px 16px 20px"><div style="font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:16px;letter-spacing:3px;text-transform:uppercase;color:#4A1A2C">We&#39;ll give you one for free</div><div style="font-family:''Arial Black'',''Helvetica Neue'',Helvetica,Arial,sans-serif;font-size:64px;line-height:70px;font-weight:900;font-style:italic;letter-spacing:-2px;color:#F0127A;margin:6px 0 4px">{classes}</div><div style="font-family:Georgia,''Times New Roman'',serif;font-size:20px;line-height:26px;font-style:italic;color:#4A1A2C">{classes_word} taught this season</div></td></tr></table>
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:18px 0 8px"><tr><td style="padding:0 0 4px;font-family:''Courier New'',Courier,monospace;font-size:12px;line-height:18px;font-weight:700;letter-spacing:3px;text-transform:uppercase;color:#F0127A">The rest is still wrapped:</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💪🏻 You moved {bar_members} members on the reformer</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">✨ Your signature class is {bar_signature}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">💗 Your regulars: {bar_regulars}</td></tr><tr data-gift="line"><td style="padding:12px 2px 12px 10px;border-bottom:1px dashed #F7B9D6;font-family:-apple-system,BlinkMacSystemFont,''Segoe UI'',Helvetica,Arial,sans-serif;font-size:15px;line-height:26px;color:#4A1A2C">🔥 Your coach persona: The {bar_persona}</td></tr></table>
<table role="presentation" align="center" cellspacing="0" cellpadding="0" border="0" style="margin:22px auto 18px"><tr><td align="center" bgcolor="#F0127A" style="background:#F0127A;border:2px solid #4A1A2C;border-bottom:5px solid #4A1A2C;border-radius:999px"><a href="{wrapped_url}" style="display:inline-block;padding:14px 22px;font-family:''Courier New'',Courier,monospace;font-size:13px;font-weight:700;letter-spacing:1.5px;line-height:18px;text-transform:uppercase;color:#FFFFFF;text-decoration:none;border-radius:999px">Open my year-end Wrapped 🎀</a></td></tr></table>
<p>Thank you!</p>
<p>RPC Studio</p>',
       updated_at = now()
  from studios s
 where s.id = o.studio_id and s.slug = 'reformcollective' and o.key = 'wrapped_coach_ready'
   and md5(o.subject || o.body || coalesce(o.body_text, '') || o.body_html) = '28b7e8ba17f79d6b480e2218bfd93040';

-- ---- 16. Reform's Season One banners ----------------------------------------------------------
-- The two approved banners are files in the member app (public/wrapped-email),
-- served from the member site. Only while the season has no banner of its own.
update wrapped_seasons w
   set email_banner_url = 'https://reformcollective.studiior.app/wrapped-email/season-one-member.jpg',
       coach_email_banner_url = 'https://reformcollective.studiior.app/wrapped-email/season-one-coach.jpg'
  from studios s
 where s.id = w.studio_id and s.slug = 'reformcollective' and w.starts_on = date '2026-11-09'
   and w.email_banner_url is null and w.coach_email_banner_url is null;

-- ---- 17. Grants, by OID, and what must be true afterwards -------------------------------------
do $$
declare f record; n int := 0;
        v_open text[] := array['wrapped_email_preview'];
        v_closed text[] := array['wrapped_gift_bar_html', 'wrapped_gift_banner_html', 'wrapped_gift_apply_run',
                                 'wrapped_email_tokens_run', 'wrapped_coach_email_tokens_run', 'wrapped_email_sample_run',
                                 'wrapped_email_template_sample_run'];
begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname = any (v_open || v_closed)
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    if f.proname = any (v_open) then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    n := n + 1;
  end loop;
  if n <> 8 then raise exception 'expected 8 new functions, found %', n; end if;

  -- the five re-issued functions keep exactly the grants they had
  for f in select p.oid, p.oid::regprocedure as sig, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('render_email', 'wrapped_queue_run', 'wrapped_coach_queue_run',
                                'wrapped_send_test', 'wrapped_coach_send_test')
  loop
    if has_function_privilege('anon', f.oid, 'execute')
       or not has_function_privilege('service_role', f.oid, 'execute')
       or has_function_privilege('authenticated', f.oid, 'execute')
          is distinct from (f.proname in ('wrapped_send_test', 'wrapped_coach_send_test')) then
      raise exception '% does not hold the grants it had', f.sig;
    end if;
  end loop;

  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname like '%wrapped%' and has_function_privilege('anon', p.oid, 'execute')) then
    raise exception 'a Wrapped function is reachable by anon';
  end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname like '%wrapped%' and has_function_privilege('authenticated', p.oid, 'execute');
  if n <> 24 then raise exception 'signed-in people should reach exactly twenty-four Wrapped functions, found %', n; end if;
  select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute');
  if n <> 16 then raise exception 'anon should reach exactly sixteen functions, found %', n; end if;

  if (select count(*) from notification_templates
       where key in ('wrapped_ready', 'wrapped_ready_first', 'wrapped_coach_ready')
         and position('::: gift' in text_body) > 0 and position('::: wrapped' in text_body) > 0
         and position('data-gift="line"' in html_body) > 0) <> 3 then
    raise exception 'the three Wrapped emails must carry the gift blocks';
  end if;
end $$;
