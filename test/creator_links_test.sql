-- =============================================================================
-- Steps 74 and 76: Decision 134 (n) as amended, creator links accept any http or
-- https web link; only an empty field or text with no link is refused. The link list below is the one list: test/creator-link.test.mjs
-- reads it from this file and runs it through lib/creator-link.mjs, so the form
-- and the database answer alike. Needs no fixtures.
-- =============================================================================
\set ON_ERROR_STOP on
set client_min_messages to notice;
-- Decision 134 (p): this suite covers the rounds with an insights step, whatever
-- today is. The links-only rounds are in test/creator_numbers_test.sql.
alter table creator_campaigns alter column links_only_from set default date '2099-01-01';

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
  ('https://www.instagram.com/justin.moves/', 'https://www.instagram.com/justin.moves/'),
  ('https://www.instagram.com/justin.moves?jplx=d2abc&igsh=x1==', 'https://www.instagram.com/justin.moves?jplx=d2abc&igsh=x1=='),
  ('https://instagram.com/one?igsh=zz', 'https://instagram.com/one?igsh=zz'),
  ('https://www.instagram.com/share/IlcrMTqia', 'https://www.instagram.com/share/IlcrMTqia'),
  ('https://www.instagram.com/stories/one/3512345678/', 'https://www.instagram.com/stories/one/3512345678/'),
  ('https://www.instagram.com/explore/tags/reformer/', 'https://www.instagram.com/explore/tags/reformer/'),
  ('https://www.instagram.com/', 'https://www.instagram.com/'),
  ('https://www.tiktok.com/@one', 'https://www.tiktok.com/@one'),
  ('https://linktr.ee/one', 'https://linktr.ee/one'),
  ('https://linktr.ee', 'https://linktr.ee'),
  ('https://www.youtube.com/watch?v=1', 'https://www.youtube.com/watch?v=1'),
  ('https://www.facebook.com/share/r/abc123/', 'https://www.facebook.com/share/r/abc123/'),
  ('http://example.com', 'http://example.com'),
  ('http://example.com:8080/a/b?c=d#e', 'http://example.com:8080/a/b?c=d#e'),
  ('https://photos.app.goo.gl/AbC123', 'https://photos.app.goo.gl/AbC123'),
  ('https://en.wikipedia.org/wiki/Reformer_(Pilates)', 'https://en.wikipedia.org/wiki/Reformer_(Pilates)'),
  ('linktr.ee/one', 'linktr.ee/one'),
  ('https://drive.google.com/file/d/1A-b_c/view?usp=sharing', 'https://drive.google.com/file/d/1A-b_c/view?usp=sharing'),
  ('  https://linktr.ee/one  ', 'https://linktr.ee/one'),
  ('Here it is (https://linktr.ee/one).', 'https://linktr.ee/one'),
  ('https://www.instagram.com/reel/AAA/ https://www.instagram.com/p/BBB/', 'https://www.instagram.com/reel/AAA/'),
  ('instagram.com/reel/AAA and instagram.com/reel/BBB', 'instagram.com/reel/AAA'),
  ('https://linktr.ee/one https://www.instagram.com/reel/AAA/', 'https://linktr.ee/one'),
  ('DSabc123', null),
  ('my reel', null),
  ('@justin.moves', null),
  ('https://', null),
  ('https:// instagram', null),
  ('https://localhost/reel', null),
  ('ftp://example.com/reel', null),
  ('javascript:alert(1)', null),
  ('one@example.com', null),
  ('   ', null),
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
