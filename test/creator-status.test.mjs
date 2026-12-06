// Decision 134 (b): lib/creator-status.mjs against the SQL. The status
// fixtures below are the same timeline test/creator_deliverables_test.sql
// walks through creator_status_run, and each (moment, status) pair is checked
// to be in that file, so the two cannot drift apart silently. Also the link
// rule (same regex as creator_link_ok), the status line and closed line, the
// CSV, the 1 MB quality step-down, and no em dashes in the new copy.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  STATUSES, STATUS_LABEL, creatorProgress, statusLine, closedLine, creatorLinkOk, CREATOR_LINK, CREATOR_LINK_PARTS,
  BAD_LINK, creatorCsv, CSV_HEADERS, shortDay, selectionDate,
} from "../lib/creator-status.mjs";
import { STATUS_LABEL as TABLE_LABEL } from "../lib/creator.mjs";
import { stepDownToBytes, UPLOAD_MAX_BYTES, QUALITY_STEPS } from "../lib/image-shrink.mjs";

const TZ = "Asia/Manila";
const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const SQL = src("test/creator_deliverables_test.sql");
const MIG = src("supabase/migrations/20260833980000_decision134b_creator_deliverables.sql");
const MIG_C = src("supabase/migrations/20260834000000_decision134c_creator_winners.sql");
const MIG_J = src("supabase/migrations/20260834090000_decision134j_creator_reminders.sql");
/** A Manila wall-clock time as an instant (Manila is UTC+8, no DST). */
const at = (local) => new Date(`${local.replace(" ", "T")}:00+08:00`).toISOString();

// The SQL suite's creator two: session 28 Jan 2026 10:00, post in 3 Feb 15:00,
// insights in 11 Feb 10:00, posting and insights 7 days, selection day 5.
const BASE = { posting_days: 7, insights_days: 7, selection_day: 5, invited: true, signed_in: true };
const SESSION = at("2026-01-28 10:00");
const POST = at("2026-02-03 15:00");
const INS = at("2026-02-11 10:00");
const TIMELINE = [
  // [moment, what is in, expected status]
  ["2026-01-28 18:00", {}, "attended"],
  ["2026-01-29 00:05", {}, "post_due"],
  ["2026-02-04 23:59", {}, "post_due"],
  ["2026-02-05 00:01", {}, "overdue_post"],
  ["2026-02-03 18:00", { post: true }, "posted"],
  ["2026-02-04 08:00", { post: true }, "insights_due"],
  ["2026-02-10 23:00", { post: true }, "insights_due"],
  ["2026-02-11 09:00", { post: true }, "overdue_insights"],
  ["2026-02-11 11:00", { post: true, ins: true }, "insights_in"],
];

test("every status in order, matching the SQL suite's timeline", () => {
  for (const [moment, has, want] of TIMELINE) {
    const p = creatorProgress({ ...BASE, attended_at: SESSION, post_submitted_at: has.post ? POST : null,
                                insights_submitted_at: has.ins ? INS : null }, at(moment), TZ);
    assert.equal(p.status, want, moment);
    assert.ok(SQL.includes(`creator_status_run(:A2, t134b_at('${moment}')), '${want}')`),
      `the SQL suite asserts ${want} at ${moment}`);
  }
});

test("due days in studio time, across the month boundary, and the lock", () => {
  const p = creatorProgress({ ...BASE, attended_at: SESSION }, at("2026-01-29 09:00"), TZ);
  assert.equal(p.post_due, "2026-02-04");
  assert.ok(SQL.includes(`t134b_at('2026-01-29 09:00')) ->> 'post_due', '2026-02-04'`));
  const q = creatorProgress({ ...BASE, attended_at: SESSION, post_submitted_at: POST }, at("2026-02-04 08:00"), TZ);
  assert.equal(q.insights_due, "2026-02-10");
  assert.equal(q.selection_date, "2026-02-05");
  assert.equal(creatorProgress({ ...BASE, attended_at: SESSION }, at("2026-02-04 23:59"), TZ).locked, false);
  assert.equal(creatorProgress({ ...BASE, attended_at: SESSION }, at("2026-02-05 00:00"), TZ).locked, true);
  // 07:00 on 28 Feb in Manila is 27 Feb in UTC: the studio day counts.
  const late = creatorProgress({ ...BASE, attended_at: at("2026-02-28 07:00") }, at("2026-02-28 09:00"), TZ);
  assert.deepEqual([late.session_day, late.post_due, late.selection_date], ["2026-02-28", "2026-03-07", "2026-03-05"]);
  assert.ok(SQL.includes("'2026-02-28/2026-03-07/2026-03-05'"));
  assert.equal(selectionDate("2026-12-19", 5), "2027-01-05");
});

test("before the session: the stored decisions first, then booked, no-show, signed in, invited, imported", () => {
  const now = at("2026-01-20 10:00");
  const s = (a) => creatorProgress({ posting_days: 7, insights_days: 7, selection_day: 5, ...a }, now, TZ).status;
  assert.equal(s({}), "imported");
  assert.equal(s({ invited: true }), "invited");
  assert.equal(s({ invited: true, signed_in: true }), "signed_in");
  assert.equal(s({ invited: true, signed_in: true, live: true }), "booked");
  // Decision 134 (j): a late cancel and a no-show read apart; no-show wins.
  assert.equal(s({ invited: true, signed_in: true, missed: true }), "late_cancelled");
  assert.equal(s({ invited: true, signed_in: true, missed: true, no_show: true }), "no_show");
  assert.equal(s({ invited: true, live: true, missed: true }), "booked");
  assert.equal(s({ decision: "not_selected", attended_at: SESSION }), "not_selected");
  assert.equal(s({ decision: "withdrawn", live: true }), "withdrawn");
  // Decision 134 (c): a stored winner with no prize yet reads winner (as the SQL suite).
  assert.equal(s({ decision: "winner", attended_at: SESSION, post_submitted_at: POST, insights_submitted_at: INS }), "winner");
});

test("twenty statuses, each labelled, the table uses the same labels", () => {
  // Decision 134 (b)'s fourteen, Decision 134 (c)'s five winner statuses and 134 (j)'s late cancel.
  assert.equal(STATUSES.length, 20);
  for (const k of STATUSES) assert.ok(STATUS_LABEL[k], k);
  assert.equal(TABLE_LABEL, STATUS_LABEL);
  // The migration's derived set is exactly these.
  for (const k of STATUSES) assert.ok(MIG.includes(`'${k}'`) || MIG_C.includes(`'${k}'`) || MIG_J.includes(`then '${k}'`), `the SQL returns ${k}`);
});

test("the status line and the closed line", () => {
  const base = { post_due: "2026-12-19", insights_due: "2026-12-26", selection_date: "2027-01-05" };
  assert.equal(statusLine({ ...base, status: "invited" }), "Book your session");
  assert.equal(statusLine({ ...base, status: "post_due" }), "Post due Sat 19 Dec");
  assert.equal(statusLine({ ...base, status: "attended" }), "Post due Sat 19 Dec");
  assert.equal(statusLine({ ...base, status: "overdue_post" }), "Post overdue since Sat 19 Dec");
  assert.equal(statusLine({ ...base, status: "insights_due" }), "Insights due Sat 26 Dec");
  assert.equal(statusLine({ ...base, status: "insights_in" }), "Insights in. Winners are chosen on 5 Jan.");
  assert.equal(statusLine(null), "Book your session");
  assert.equal(shortDay("2026-12-19"), "Sat 19 Dec");
  assert.equal(closedLine({ locked: true, session_day: "2026-12-12", selection_date: "2027-01-05" }),
    "Submissions for December closed on 5 January.");
  assert.equal(closedLine({ locked: false, session_day: "2026-12-12", selection_date: "2027-01-05" }), null);
  // The same closed line the database raises.
  assert.ok(MIG.includes("raise exception 'Submissions for % closed on %.'"));
});

test("the link rule matches creator_link_ok (Decision 134 (i)): Instagram reel or post, TikTok video or share link", () => {
  for (const ok of ["https://www.instagram.com/reel/Abc_1-2/", "https://instagram.com/reels/XYZ", "instagram.com/reel/Abc_1-2/?igsh=xyz",
                    "http://www.instagram.com/p/DEF/?img_index=1", "https://www.instagram.com/p/def/", "  https://www.instagram.com/reel/a  ",
                    "https://www.tiktok.com/@kai.x_chan/video/7412345678901234567?lang=en", "tiktok.com/@one/video/1", "m.tiktok.com/@one/video/2/",
                    "https://vt.tiktok.com/ZSp78UXcC/", "vt.tiktok.com/ZSp7DvefL", "https://www.tiktok.com/t/ZT8abc/", "tiktok.com/t/ZT8abc"]) {
    assert.equal(creatorLinkOk(ok), true, ok);
  }
  for (const bad of ["https://www.tiktok.com/@one", "https://tiktok.com/@bea/1", "https://instagram.com/one", "https://www.instagram.com/stories/one/123",
                     "https://evil.com/instagram.com/reel/a", "https://instagram.com.evil.com/reel/a", "https://evil.com/vt.tiktok.com/x",
                     "https://vt.tiktok.com.evil.com/x", "https://linktr.ee/one", "https://www.youtube.com/watch?v=1", "", null]) {
    assert.equal(creatorLinkOk(bad), false, String(bad));
  }
  // The SQL builds the very same pattern from the same four parts, in order.
  const MIG_I = src("supabase/migrations/20260834080000_decision134i_review_tiktok.sql");
  const fn = MIG_I.slice(MIG_I.indexOf("FUNCTION public.creator_link_ok"));
  let at = fn.indexOf("~* ('^(https?://)?('");
  assert.ok(at > 0, "the SQL pattern starts the same way");
  CREATOR_LINK_PARTS.forEach((part, i) => {
    const lit = `'${i === 0 ? "" : "|"}${part}'`;
    const found = fn.indexOf(lit, at);
    assert.ok(found > at, `part ${i} in order: ${lit}`);
    at = found;
  });
  assert.ok(fn.indexOf("')/?([?#].*)?$'), false)", at) > at, "and ends the same way");
  assert.equal(CREATOR_LINK.source.replace(/\\\//g, "/"), `^(https?://)?(${CREATOR_LINK_PARTS.join("|")})/?([?#].*)?$`);
  assert.equal(BAD_LINK, "That doesn't look like an Instagram or TikTok link.");
  assert.equal(MIG_I.split("'That doesn''t look like an Instagram or TikTok link.'").length - 1, 2, "submit_post and the prize reel");
  assert.ok(!MIG_I.includes("'That doesn''t look like an Instagram link.'"));
  for (const f of ["app/member/creator/deliverables.tsx", "app/member/creator/prize.tsx"]) {
    const s = src(f);
    assert.ok(s.includes("if (!creatorLinkOk(") && s.includes("text: BAD_LINK"), f);
  }
});

test("the CSV: the agreed columns, the table as filtered, quoted where needed", () => {
  const rows = [{
    name: "One, Creator", email: "one@example.com", instagram_handle: "@one", follower_count: 4200, status: "insights_in",
    session_starts_at: "2026-12-12T01:00:00Z",
    deliverables: {
      post: { id: "p", reel_url: "https://www.instagram.com/reel/a/", post_url: "https://www.instagram.com/p/b/",
              first_submitted_at: "2026-12-14T03:00:00Z", updated_at: "2026-12-14T03:00:00Z", fix_note: null, fix_requested_at: null,
              uploads: [{ id: "u", kind: "story", path: "x/story.jpg", bytes: 1000 }] },
      insights: { id: "i", views: 1200, reach: 900, likes: 80, saves: 12, shares: 5,
                  first_submitted_at: "2026-12-20T16:30:00Z", updated_at: "2026-12-20T16:30:00Z", fix_note: null, fix_requested_at: null,
                  uploads: [{ id: "a", kind: "insight", path: "x/1.jpg", bytes: 1 }, { id: "b", kind: "insight", path: "x/2.jpg", bytes: 1 }] },
    },
  }, { name: "Two", email: null, instagram_handle: null, follower_count: null, status: "invited", session_starts_at: null, deliverables: null }];
  const lines = creatorCsv(rows, TZ).trimEnd().split("\r\n");
  assert.equal(lines[0], CSV_HEADERS.join(","));
  assert.deepEqual(CSV_HEADERS, ["Name", "Email", "Instagram", "Followers", "Status", "Session date", "Reel link", "Feed post link",
    "Story", "Insights screenshots", "Views", "Reach", "Likes", "Saves", "Shares", "Post submitted", "Insights submitted"]);
  assert.equal(lines[1], '"One, Creator",one@example.com,@one,4200,Insights in,2026-12-12,https://www.instagram.com/reel/a/,https://www.instagram.com/p/b/,yes,2,1200,900,80,12,5,2026-12-14,2026-12-21');
  assert.equal(lines[2], "Two,,,,Invited,,,,no,0,,,,,,,");
});

// A JPEG's size grows with its pixels and its quality. These bits-per-pixel
// are what a browser's JPEG encoder gives a busy, noisy phone screenshot
// (the hard case); a plain screenshot is far smaller.
const BPP = { 0.85: 6.0, 0.75: 4.8, 0.65: 4.0, 0.55: 3.4, 0.45: 2.9, 0.35: 2.4 };
const jpegModel = (w, h, bppScale = 1) => (quality, scale) =>
  ({ size: Math.round((w * scale) * (h * scale) * BPP[quality] * bppScale / 8) });

test("the quality step-down lands a large image under 1 MB", async () => {
  assert.equal(UPLOAD_MAX_BYTES, 1048576);
  assert.deepEqual(QUALITY_STEPS, [0.85, 0.75, 0.65, 0.55, 0.45, 0.35]);
  // 1600 x 1200 at 0.85 is about 1.4 MB: two steps down it fits.
  const r = await stepDownToBytes(jpegModel(1600, 1200));
  assert.ok(r.tried[0].size > UPLOAD_MAX_BYTES, "it starts over the limit");
  assert.equal(r.quality, 0.65);
  assert.equal(r.scale, 1);
  assert.ok(r.blob.size <= UPLOAD_MAX_BYTES);
  assert.deepEqual(r.tried.map((t) => t.quality), [0.85, 0.75, 0.65]);
  // A small screenshot is not touched beyond the first try.
  const small = await stepDownToBytes(jpegModel(750, 1334, 0.3));
  assert.deepEqual([small.quality, small.scale, small.tried.length], [0.85, 1, 1]);
  // Something huge runs out of qualities, then shrinks the size and starts again.
  const huge = await stepDownToBytes(jpegModel(1600, 1600, 3));
  assert.ok(huge.blob.size <= UPLOAD_MAX_BYTES);
  assert.ok(huge.scale < 1);
  assert.equal(huge.tried.filter((t) => t.scale === 1).length, QUALITY_STEPS.length);
  // Never returns something over the limit: an encoder that cannot get small throws.
  await assert.rejects(stepDownToBytes(() => ({ size: UPLOAD_MAX_BYTES + 1 })), /too_big/);
  // The browser path uses it, at 1600 px, for every creator screenshot.
  const img = src("lib/image-shrink.mjs");
  assert.match(img, /const \{ blob \} = await stepDownToBytes\(encode, \{ maxBytes \}\);/);
  assert.match(src("lib/browser-image.ts"), /shrinkUnderBytes\(file, \{ maxPx: CREATOR_SHOT_MAX_PX \}\)/);
  assert.match(src("app/member/creator/deliverables.tsx"), /prepared = await prepareCreatorShot\(file\);/);
  // And the bucket refuses anything bigger regardless.
  assert.ok(MIG.includes("values ('creator-uploads', 'creator-uploads', false, 1048576,"));
});

test("no em dashes in the new copy", () => {
  const texts = [...Object.values(STATUS_LABEL), BAD_LINK, statusLine({ status: "insights_in", selection_date: "2027-01-05" }),
                 closedLine({ locked: true, session_day: "2026-12-12", selection_date: "2027-01-05" })];
  for (const t of texts) assert.doesNotMatch(t, /—/);
  for (const f of ["app/member/creator/deliverables.tsx", "lib/creator-status.mjs"]) {
    assert.doesNotMatch(src(f), /—/, f);
  }
  const page = src("app/member/creator/creator-view.tsx");
  assert.match(page, /\{monthName\(m\)\} sessions will be posted soon\./);
  // The five emails: no em dash, Reform's sign-off.
  const emails = MIG.slice(MIG.indexOf("-- 6. The five creator emails"), MIG.indexOf("-- 7. Grants"));
  assert.doesNotMatch(emails, /—/);
  assert.equal((emails.match(/See you at the reformer!🎀\n\nRPC Studio/g) ?? []).length, 5);
});
