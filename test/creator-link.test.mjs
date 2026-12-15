// Decision 134 (n): creator links accept every real Instagram and TikTok link.
// One definition: lib/creator-link.mjs. The database carries the same patterns
// (compared here character for character) and reads the same list of links
// (test/creator_links_test.sql). Also: the named refusals and the screenshots.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  CREATOR_LINK_PARTS, LINK_INVISIBLE, LINK_LEAD, LINK_LIKE, LINK_TAIL, LINK_TWO, badLinkLine, creatorLinkClean, creatorLinkOk,
} from "../lib/creator-link.mjs";
import { decodePicture } from "../lib/image-shrink.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const MIG = src("supabase/migrations/20260834400000_decision134n_creator_links.sql");
const FORM = src("app/member/creator/deliverables.tsx");
const PRIZE = src("app/member/creator/prize.tsx");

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
  const fn = MIG.slice(MIG.indexOf("FUNCTION public.creator_link_clean"), MIG.indexOf("FUNCTION public.creator_link_ok"));
  for (const p of [`'[${LINK_INVISIBLE}]'`, `'${LINK_LEAD}'`, `'${LINK_LIKE}'`, `'${LINK_TAIL}'`, `'${LINK_TWO}'`]) assert.ok(fn.includes(p), p);
  let at = fn.indexOf("~* ('^(https?://)?('");
  assert.ok(at > 0);
  CREATOR_LINK_PARTS.forEach((part, i) => {
    const found = fn.indexOf(`'${i === 0 ? "" : "|"}${part}'`, at);
    assert.ok(found > at, part);
    at = found;
  });
  assert.ok(fn.indexOf("')/?([?#].*)?$'", at) > at);
  assert.equal(fn.match(/^ {4}\|\| '.*instagram|^ {4}\|\| '.*tiktok/gm).length, CREATOR_LINK_PARTS.length, "and no others");
});

test("a refusal names the field and shows an example, the same in the form and the database", () => {
  assert.equal(badLinkLine("reel"),
    "Your Reel link doesn't look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.");
  assert.equal(badLinkLine("feed_post"),
    "Your feed post link doesn't look right. Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.");
  const q = (s) => `'${s.replaceAll("'", "''")}'`;
  assert.equal(MIG.split(q(badLinkLine("reel"))).length - 1, 2, "the post and the prize Reel");
  assert.equal(MIG.split(q(badLinkLine("feed_post"))).length - 1, 1);
  assert.ok(FORM.includes("if (!creatorLinkClean(v)) return setMsg({ ok: false, text: badLinkLine(k) });"));
  assert.ok(PRIZE.includes('if (!link) return setMsg({ ok: false, text: badLinkLine("reel") });'));
  for (const s of [FORM, PRIZE, MIG]) assert.ok(!/look like an Instagram/.test(s));
});

test("screenshots: PNG, JPEG, WebP, HEIC and HEIF can be chosen, and an unreadable one says what to do", () => {
  for (const t of ["image/jpeg", "image/png", "image/webp", "image/heic", "image/heif"]) {
    assert.equal(FORM.split(`accept="image/jpeg,image/png,image/webp,image/heic,image/heif"`).length - 1, 2, t);
  }
  assert.ok(FORM.includes("Please take a screenshot (PNG or JPEG) and try again."));
  assert.ok(FORM.includes('contentType: "image/jpeg"'), "whatever was chosen leaves the phone as JPEG");
  assert.match(src("lib/image-shrink.mjs"), /const bmp = await decodePicture\(file\);/);
});

test("a picture is read by the browser's decoder, then through an image, then given up on", async () => {
  const a = { width: 1, height: 1 }, b = { width: 2, height: 2 };
  const no = async () => { throw new Error("cannot"); };
  assert.equal(await decodePicture({}, { bitmap: async () => a, image: no }), a);
  assert.equal(await decodePicture({}, { bitmap: no, image: async () => b }), b);
  await assert.rejects(decodePicture({}, { bitmap: no, image: no }));
});
