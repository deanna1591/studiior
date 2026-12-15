-- =============================================================================
-- Step 74: Decision 134 (n), creator links accept every real Instagram and
-- TikTok link. The link list below is the one list: test/creator-link.test.mjs
-- reads it from this file and runs it through lib/creator-link.mjs, so the form
-- and the database answer alike. Needs no fixtures.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;

create temp table t134n (pasted text, want text);
-- LINKS START (pasted, what is kept; null is refused)
insert into t134n values
  ('https://www.instagram.com/reel/Abc_1-2/', 'https://www.instagram.com/reel/Abc_1-2/'),
  ('https://instagram.com/reels/XYZ', 'https://instagram.com/reels/XYZ'),
  ('http://www.instagram.com/p/DEF/?img_index=1', 'http://www.instagram.com/p/DEF/?img_index=1'),
  ('instagram.com/reel/Abc_1-2/?igsh=MWxyZ2Q3eA==', 'instagram.com/reel/Abc_1-2/?igsh=MWxyZ2Q3eA=='),
  ('https://www.instagram.com/tv/CAbc123/', 'https://www.instagram.com/tv/CAbc123/'),
  ('https://m.instagram.com/reel/DSabc/', 'https://m.instagram.com/reel/DSabc/'),
  ('m.instagram.com/p/DSabc/?utm_source=ig_web_copy_link', 'm.instagram.com/p/DSabc/?utm_source=ig_web_copy_link'),
  ('https://www.instagram.com/some.one_1/reel/DSabc123/', 'https://www.instagram.com/some.one_1/reel/DSabc123/'),
  ('https://www.instagram.com/some.one/p/DSabc123/?img_index=2', 'https://www.instagram.com/some.one/p/DSabc123/?img_index=2'),
  ('instagram.com/some.one/reels/DSabc123', 'instagram.com/some.one/reels/DSabc123'),
  ('https://www.instagram.com/share/reel/BAP9x2kQmZ', 'https://www.instagram.com/share/reel/BAP9x2kQmZ'),
  ('https://www.instagram.com/share/p/BAP9x2kQmZ/', 'https://www.instagram.com/share/p/BAP9x2kQmZ/'),
  ('https://www.instagram.com/share/BAP9x2kQmZ', 'https://www.instagram.com/share/BAP9x2kQmZ'),
  ('https://www.instagram.com/share/reel/_aB-9x/?igsh=abc', 'https://www.instagram.com/share/reel/_aB-9x/?igsh=abc'),
  ('https://www.instagram.com/reel/DSabc/?utm_source=ig_web_button_share_sheet&igsh=MzRlODBiNWFlZA==', 'https://www.instagram.com/reel/DSabc/?utm_source=ig_web_button_share_sheet&igsh=MzRlODBiNWFlZA=='),
  ('HTTPS://WWW.INSTAGRAM.COM/reel/DSabc/', 'HTTPS://WWW.INSTAGRAM.COM/reel/DSabc/'),
  ('https://www.tiktok.com/@kai.x_chan/video/7412345678901234567?lang=en', 'https://www.tiktok.com/@kai.x_chan/video/7412345678901234567?lang=en'),
  ('tiktok.com/@one/video/1', 'tiktok.com/@one/video/1'),
  ('m.tiktok.com/@one/video/2/', 'm.tiktok.com/@one/video/2/'),
  ('https://www.tiktok.com/@one/photo/7412345678901234567', 'https://www.tiktok.com/@one/photo/7412345678901234567'),
  ('https://vm.tiktok.com/ZMabc12/', 'https://vm.tiktok.com/ZMabc12/'),
  ('https://vt.tiktok.com/ZSp78UXcC/', 'https://vt.tiktok.com/ZSp78UXcC/'),
  ('vt.tiktok.com/ZSp7DvefL', 'vt.tiktok.com/ZSp7DvefL'),
  ('https://www.tiktok.com/t/ZT8abc/', 'https://www.tiktok.com/t/ZT8abc/'),
  ('  https://www.instagram.com/reel/a  ', 'https://www.instagram.com/reel/a'),
  ('Here is my Reel: https://www.instagram.com/reel/DSabc/?igsh=x1== thank you!', 'https://www.instagram.com/reel/DSabc/?igsh=x1=='),
  ('Link:https://www.instagram.com/p/DSabc/.', 'https://www.instagram.com/p/DSabc/'),
  ('(instagram.com/reel/DSabc/)', 'instagram.com/reel/DSabc/'),
  ('https://www.instagram.com/reel/DSabc/ 🎀', 'https://www.instagram.com/reel/DSabc/'),
  ('https://www.instagram.com/reel/DSabc/🎀', 'https://www.instagram.com/reel/DSabc/'),
  ('Check out this video! https://vt.tiktok.com/ZSp78UXcC/ This post is shared via TikTok.', 'https://vt.tiktok.com/ZSp78UXcC/'),
  ('https://www.instagram.com/justin.moves/', null),
  ('https://instagram.com/one?igsh=zz', null),
  ('https://www.instagram.com/one/reels/', null),
  ('https://www.instagram.com/stories/one/3512345678/', null),
  ('https://www.instagram.com/explore/tags/reformer/', null),
  ('https://www.instagram.com/reel/', null),
  ('https://www.instagram.com/', null),
  ('https://www.tiktok.com/@one', null),
  ('https://tiktok.com/@bea/1', null),
  ('https://evil.com/instagram.com/reel/a', null),
  ('https://instagram.com.evil.com/reel/a', null),
  ('https://evil.com/vt.tiktok.com/x', null),
  ('https://vt.tiktok.com.evil.com/x', null),
  ('https://notinstagram.com/reel/a', null),
  ('https://linktr.ee/one', null),
  ('https://www.youtube.com/watch?v=1', null),
  ('https://www.facebook.com/share/r/abc123/', null),
  ('https://www.instagram.com/reel/AAA/ https://www.instagram.com/p/BBB/', null),
  ('https://www.instagram.com/reel/AAA/https://www.instagram.com/p/BBB/', null),
  ('https://www.instagram.com/reel/AAA/?igsh=xwww.instagram.com/p/BBB/', null),
  ('instagram.com/reel/AAA and instagram.com/reel/BBB', null),
  ('https://linktr.ee/one https://www.instagram.com/reel/AAA/', null),
  ('https://evil.com/?u=https://www.instagram.com/reel/a', null),
  ('DSabc123', null),
  ('my reel', null),
  ('', null);
-- LINKS END

do $$
declare r record; n int := 0;
begin
  for r in select * from t134n loop
    if creator_link_clean(r.pasted) is distinct from r.want or creator_link_ok(r.pasted) is distinct from (r.want is not null) then
      raise exception 'BAD  [%] expected %, got %', r.pasted, coalesce(r.want, 'refused'), coalesce(creator_link_clean(r.pasted), 'refused');
    end if;
    n := n + 1;
  end loop;
  raise notice 'PASS  1 every link in the list reads as expected  (got %)', n;
  if creator_link_clean(null) is not null or creator_link_ok(null) is distinct from false then
    raise exception 'BAD  null is refused, as false and never null'; end if;
  raise notice 'PASS  2 an empty link is refused  (got false)';
  -- Characters a copied link can carry unseen, and lines.
  if creator_link_clean(U&'\200B\FEFFhttps://www.instagram.com/reel/a/\200B') is distinct from 'https://www.instagram.com/reel/a/'
     or creator_link_clean(U&'My reel\00A0https://www.instagram.com/reel/a/\00A0') is distinct from 'https://www.instagram.com/reel/a/'
     or creator_link_clean(E'My reel\nhttps://www.instagram.com/reel/a/\n') is distinct from 'https://www.instagram.com/reel/a/' then
    raise exception 'BAD  hidden characters and lines around a link are trimmed'; end if;
  raise notice 'PASS  3 hidden characters and lines around a link are trimmed  (got true)';
  if has_function_privilege('anon', 'creator_link_clean(text)', 'execute')
     or has_function_privilege('authenticated', 'creator_link_clean(text)', 'execute')
     or has_function_privilege('authenticated', 'creator_link_ok(text)', 'execute') then
    raise exception 'BAD  the link helpers stay internal'; end if;
  raise notice 'PASS  4 the link helpers stay internal  (got true)';
end $$;
