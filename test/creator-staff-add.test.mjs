// Decision 134 (o): the checks behind the staff "Add for them" form, and where it shows.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { staffAddCheck, staffAddLine, staffAddOpen, staffAddStart, staffOwes } from "../lib/creator-staff-add.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const T = "2026-12-15";
const row = { deliverables: ["reel", "feed_post", "story"], session_day: "2026-12-08", post_due: T, post: null };
const form = { reel: "https://www.instagram.com/reel/a/", feed: "https://www.instagram.com/one", postedOn: T, storyPicked: false };
const postIn = (by) => ({ ...row, post_day: "2026-12-10",
  post: { first_submitted_at: "2026-12-10T04:00:00Z", updated_at: "2026-12-10T04:00:00Z", reel_url: form.reel, post_url: form.feed, added_by_studio: by, uploads: [] } });

test("the post: a profile link is fine, the story is optional, today by default", () => {
  assert.equal(staffAddStart(row, T).postedOn, T);
  assert.deepEqual(staffAddCheck(row, form, T), { ok: true,
    post: { reel_url: form.reel, post_url: form.feed, posted_on: T } });
});

test("what stops a save", () => {
  const no = (f, r = row) => staffAddCheck(r, { ...form, ...f }, T).message;
  assert.equal(no({ feed: " " }), "Add every link before you save.");
  assert.match(no({ reel: "my reel" }), /^Your Reel link doesn't look right/);
  assert.equal(no({ postedOn: "2026-12-16" }), "Posted on cannot be in the future.");
  assert.match(no({ postedOn: "2026-12-07" }), /^Posted on cannot be before their session on /);
  assert.equal(no({ postedOn: "" }), "Choose the day it was posted.");
});

test("only what changed is sent, and never over the creator's own", () => {
  const same = { ...form, postedOn: "2026-12-10" };
  assert.equal(staffAddCheck(postIn(true), same, T).message, "Nothing has changed yet.");
  assert.equal(staffAddCheck(postIn(true), { ...same, reel: "https://x.com/a" }, T).post.reel_url, "https://x.com/a");
  assert.equal(staffAddOpen(postIn(true)), true);
  assert.equal(staffAddOpen(postIn(false)), false);
  assert.equal(staffAddCheck(postIn(false), { ...same, reel: "https://x.com/a" }, T).ok, false);
});

test("what each row says", () => {
  assert.match(staffAddLine(row, T), /^Post due /);
  assert.match(staffAddLine(row, "2026-12-16"), /^Post overdue since /);
  assert.equal(staffAddLine(postIn(true), T), "Added by the studio");
  assert.equal(staffOwes(row), true);
  assert.equal(staffOwes(postIn(true)), false, "the post is all there is to add");
});

test("the form holds the links, the story and Posted on, and no insights", () => {
  const f = src("app/staff/creators/staff-add.tsx");
  for (const x of ["DELIVERABLE_LABEL.reel", "DELIVERABLE_LABEL.feed_post", "(optional)", 'label="Posted on"']) assert.ok(f.includes(x), x);
  for (const p of ["app/staff/creators/staff-add.tsx", "lib/creator-staff-add.mjs", "app/member/creator/deliverables.tsx",
    "app/member/creator/actions.ts", "app/member/creator/open-at.tsx", "app/staff/creators/[id]/outreach.tsx",
    "app/staff/creators/[id]/round/[month]/round-remind.tsx", "app/staff/creators/page.tsx", "lib/push-ask.mjs", "lib/creator-remind.mjs",
    "lib/creator-shell.mjs", "lib/creator.mjs"]) {
    assert.doesNotMatch(src(p), /insight/i, p);
  }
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

test("the suite cancels waiting insights reminders with the migration's own statement", () => {
  const suite = src("test/creator_no_insights_test.sql");
  const stmt = suite.split("-- cancel:start\n")[1].split("\n-- cancel:end")[0];
  assert.ok(stmt.startsWith("with gone as (") && src("supabase/migrations/20260834440000_decision134p_no_insights.sql").includes(stmt));
});
