// Decision 134 (n): creator links, as amended: any web link.
// One definition: lib/creator-link.mjs. The database carries the same patterns
// (compared here character for character) and reads the same list of links
// (test/creator_links_test.sql). Also: the named refusals and the screenshots.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  LINK_BARE, LINK_INVISIBLE, LINK_LEAD, LINK_TAIL, LINK_TAIL_BRACKET, LINK_WEB, PROFILE_HINT,
  badLinkLine, creatorLinkClean, creatorLinkOk, looksLikeProfile,
} from "../lib/creator-link.mjs";
import { decodePicture } from "../lib/image-shrink.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const MIG = src("supabase/migrations/20260834420000_decision134n_o_any_link_staff_add.sql");
const PRIZE_MIG = src("supabase/migrations/20260834400000_decision134n_creator_links.sql");
const FORM = src("app/member/creator/deliverables.tsx");
const PRIZE = src("app/member/creator/prize.tsx");
const PARTS = src("components/creator-parts.tsx");

test("every link in the shared list reads the same as in the database", () => {
  const sql = src("test/creator_links_test.sql");
  const block = sql.slice(sql.indexOf("-- LINKS START"), sql.indexOf("-- LINKS END"));
  const rows = [...block.matchAll(/^ {2}\('((?:[^']|'')*)', (?:'((?:[^']|'')*)'|null)\)/gm)];
  assert.equal(rows.length, block.split("\n").filter((l) => l.startsWith("  (")).length);
  assert.ok(rows.length > 50);
  for (const [, pasted, want] of rows) {
    assert.equal(creatorLinkClean(pasted), want ?? null, pasted);
    assert.equal(creatorLinkOk(pasted), want != null, pasted);
  }
  assert.ok(rows.some((r) => r[2] === undefined) && rows.some((r) => r[2] !== undefined));
});

test("hidden characters and lines around a link are trimmed; nothing is refused, not an error", () => {
  const link = "https://www.instagram.com/reel/a/";
  assert.equal(creatorLinkClean(`\u200B\uFEFF${link}\u200B`), link);
  assert.equal(creatorLinkClean(`My reel\u00A0${link}\u00A0`), link);
  assert.equal(creatorLinkClean(`My reel\n${link}\n`), link);
  assert.equal(creatorLinkClean(null), null);
  assert.equal(creatorLinkClean(undefined), null);
});

test("the database carries the same patterns, character for character", () => {
  const at = MIG.indexOf("FUNCTION public.creator_link_clean");
  const fn = MIG.slice(at, MIG.indexOf("$function$;", at));
  for (const p of [`'[${LINK_INVISIBLE}]'`, `'${LINK_LEAD}'`, `'${LINK_BARE}'`, `'${LINK_WEB}'`, `'${LINK_TAIL}'`, `'${LINK_TAIL_BRACKET}'`]) {
    assert.ok(fn.includes(p), p);
  }
});

test("a profile link is accepted, with a gentle hint; a post link has none", () => {
  for (const l of ["https://www.instagram.com/justin.moves?jplx=d2abc", "https://www.instagram.com/justin.moves/", "instagram.com/one/",
    "https://m.instagram.com/one#x", "https://www.instagram.com/one/reels/", "https://www.tiktok.com/@one", "tiktok.com/@one.two/?lang=en"]) {
    assert.ok(creatorLinkOk(l), l);
    assert.equal(looksLikeProfile(l), true, l);
  }
  for (const l of ["https://www.instagram.com/share/IlcrMTqia", "https://www.instagram.com/reel/a/", "https://www.instagram.com/one/p/abc/",
    "https://www.instagram.com/p/abc", "https://www.instagram.com/stories/one/35/", "https://www.instagram.com/", "https://vt.tiktok.com/ZSp/",
    "https://www.tiktok.com/@one/video/1", "https://linktr.ee/one", "https://evil.com/instagram.com/one", "", null, "my reel"]) {
    assert.equal(looksLikeProfile(l), false, String(l));
  }
  assert.equal(PROFILE_HINT, "This looks like your profile. A link to the post helps us find it faster.");
  // Under every creator link field, and never part of what stops a submit.
  assert.equal(FORM.split("<ProfileHint ").length - 1, 2);
  assert.equal(PRIZE.split("<ProfileHint ").length - 1, 1);
  for (const s of [FORM, PRIZE]) assert.ok(!s.includes("looksLikeProfile"));
});

test("a refusal names the field and shows an example, the same in the form and the database", () => {
  assert.equal(badLinkLine("reel"),
    "Your Reel link doesn't look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.");
  assert.equal(badLinkLine("feed_post"),
    "Your feed post link doesn't look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.");
  const q = (s) => `'${s.replaceAll("'", "''")}'`;
  assert.equal(MIG.split(q(badLinkLine("reel"))).length - 1, 1, "the post");
  assert.equal(PRIZE_MIG.split(q(badLinkLine("reel"))).length - 1, 2, "the prize Reel, not re-issued since");
  assert.equal(MIG.split(q(badLinkLine("feed_post"))).length - 1, 1);
  assert.ok(FORM.includes("if (!creatorLinkClean(v)) return setMsg({ ok: false, text: badLinkLine(k) });"));
  assert.ok(PRIZE.includes('if (!link) return setMsg({ ok: false, text: badLinkLine("reel") });'));
  for (const s of [FORM, PRIZE, MIG]) assert.ok(!/look like an Instagram/.test(s));
});

test("screenshots: the chosen picture is shown, and an unreadable one says what to do", () => {
  for (const t of ["image/jpeg", "image/png", "image/webp", "image/heic", "image/heif"]) assert.match(PARTS, new RegExp(`SHOT_ACCEPT = ".*${t}`), t);
  const STAFF = src("app/staff/creators/staff-add.tsx");
  for (const f of [FORM, STAFF]) {
    assert.equal(f.split("accept={SHOT_ACCEPT}").length - 1, 1);
    assert.equal(f.split("onUnreadable={").length - 1, 1, "the picker says so and stays usable");
    assert.ok(!f.includes(">New<"));
  }
  assert.ok(PARTS.includes("That picture could not be read. Please take a screenshot (PNG or JPEG) and try again."));
  assert.ok(PARTS.includes("URL.createObjectURL(file)") && PARTS.includes("URL.revokeObjectURL(u)") && PARTS.includes("onError={onUnreadable}"));
  assert.ok(PARTS.includes('contentType: "image/jpeg"'), "whatever was chosen leaves the phone as JPEG");
  assert.match(src("lib/image-shrink.mjs"), /const bmp = await decodePicture\(file\);/);
});

test("a picture is read by the browser's decoder, then through an image, then given up on", async () => {
  const a = { width: 1, height: 1 }, b = { width: 2, height: 2 };
  const no = async () => { throw new Error("cannot"); };
  assert.equal(await decodePicture({}, { bitmap: async () => a, image: no }), a);
  assert.equal(await decodePicture({}, { bitmap: no, image: async () => b }), b);
  await assert.rejects(decodePicture({}, { bitmap: no, image: no }));
});
