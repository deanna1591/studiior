// Decision 134 (o): the checks behind the staff "Add for them" form, and where it shows.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { staffAddCheck, staffAddLine, staffAddParts, staffAddStart, staffOwes } from "../lib/creator-staff-add.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const T = "2026-12-15";
const none = { views: "", reach: "", likes: "", saves: "", shares: "" };
const row = { deliverables: ["reel", "feed_post", "story"], session_day: "2026-12-08", post_due: T, post: null, insights: null };
const form = { reel: "https://www.instagram.com/reel/a/", feed: "https://www.instagram.com/one", postedOn: T, storyPicked: false, nums: none, shots: 0, shotsChanged: false };
const postIn = (by) => ({ ...row, post_day: "2026-12-10", insights_due: "2026-12-17",
  post: { first_submitted_at: "2026-12-10T04:00:00Z", updated_at: "2026-12-10T04:00:00Z", reel_url: form.reel, post_url: form.feed, added_by_studio: by, uploads: [] } });

test("the post: a profile link is fine, the story is optional, today by default", () => {
  assert.equal(staffAddStart(row, T).postedOn, T);
  assert.deepEqual(staffAddCheck(row, form, T), { ok: true, insights: null,
    post: { reel_url: form.reel, post_url: form.feed, posted_on: T } });
});

test("what stops a save", () => {
  const no = (f, r = row) => staffAddCheck(r, { ...form, ...f }, T).message;
  assert.equal(no({ feed: " " }), "Add every link before you save.");
  assert.match(no({ reel: "my reel" }), /^Your Reel link doesn't look right/);
  assert.equal(no({ postedOn: "2026-12-16" }), "Posted on cannot be in the future.");
  assert.match(no({ postedOn: "2026-12-07" }), /^Posted on cannot be before their session on /);
  assert.equal(no({ postedOn: "" }), "Choose the day it was posted.");
  assert.equal(no({ nums: { ...none, views: "5" } }), "Add at least one screenshot of their insights.");
  assert.equal(no({ nums: { ...none, views: "5.5" }, shots: 1, shotsChanged: true }), "Numbers are whole numbers, 0 or more.");
});

test("only what changed is sent, and never over the creator's own", () => {
  const same = { ...form, postedOn: "2026-12-10" };
  const shots = { shots: 1, shotsChanged: true, nums: { ...none, views: "1,200" } };
  assert.equal(staffAddCheck(postIn(true), same, T).message, "Nothing has changed yet.");
  const ins = staffAddCheck(postIn(true), { ...same, ...shots }, T);
  assert.equal(ins.post, null);
  assert.equal(ins.insights.views, 1200);
  assert.equal(ins.insights.likes, null);
  assert.deepEqual(staffAddParts(postIn(false)), { post: false, insights: true });
  assert.equal(staffAddCheck(postIn(false), { ...same, reel: "https://x.com/a", ...shots }, T).post, null);
});

test("what each row says", () => {
  assert.match(staffAddLine(row, T), /^Post due /);
  assert.match(staffAddLine(row, "2026-12-16"), /^Post overdue since /);
  assert.match(staffAddLine(postIn(true), T), /^Insights due /);
  const done = { ...postIn(true), insights: { first_submitted_at: "x", added_by_studio: true } };
  assert.equal(staffAddLine(done, T), "Added by the studio");
  assert.equal(staffOwes(row), true);
  assert.equal(staffOwes(done), false);
});

test("front desk sees the add list on both pages and nothing that is the manager's", () => {
  for (const p of ["app/staff/creators/page.tsx", "app/staff/creators/[id]/round/[month]/page.tsx"]) {
    const s = src(p);
    const desk = s.indexOf('if (ctx.role === "front_desk")');
    assert.ok(desk > 0, p);
    assert.ok(desk < s.indexOf("supabase.rpc(") || !s.includes("supabase.rpc("), "returns before any manager read");
    assert.equal(s.split("<StaffAddSection").length - 1, p.includes("[month]") ? 1 : 2);
  }
  assert.match(src("app/staff/creators/[id]/page.tsx"), /if \(!isManagerUp\(ctx\.role\)\)/);
  assert.match(src("lib/nav.ts"), /: desk \? \[\{ href: "\/creators", label: "Creators" \}\] : \[\]/);
  for (const p of ["app/member/creator/deliverables.tsx", "app/staff/creators/[id]/applicant-table.tsx"]) assert.ok(src(p).includes("Added by the studio"));
});
