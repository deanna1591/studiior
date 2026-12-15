// Decision 112 (a): the New email button and the one-off emails on Campaigns.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { groupCampaigns, situationLabel, sentStats, SITUATION_LABEL, AFTER_DAYS } from "../lib/campaign-oneoff.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("the three lists: drafts newest first, scheduled soonest first, sent newest first; cancelled not listed", () => {
  const rows = [
    { id: "d1", status: "draft", updated_at: "2026-12-10T00:00:00Z" },
    { id: "d2", status: "draft", updated_at: "2026-12-12T00:00:00Z" },
    { id: "s1", status: "scheduled", scheduled_for: "2026-12-20T00:00:00Z" },
    { id: "s2", status: "scheduled", scheduled_for: "2026-12-18T00:00:00Z" },
    { id: "x1", status: "sent", sent_at: "2026-12-01T00:00:00Z" },
    { id: "x2", status: "sending", sent_at: "2026-12-14T00:00:00Z" },
    { id: "c1", status: "cancelled" },
  ];
  const g = groupCampaigns(rows);
  assert.deepEqual(g.drafts.map((r) => r.id), ["d2", "d1"]);
  assert.deepEqual(g.scheduled.map((r) => r.id), ["s2", "s1"]);
  assert.deepEqual(g.sent.map((r) => r.id), ["x2", "x1"]);
});

test("the situation reads as the composer names it", () => {
  assert.equal(situationLabel({ situation: "lapsed" }), "Lapsed: no class in 21 days");
  assert.equal(situationLabel({ situation: "never_booked" }), "Signed up, never booked");
  assert.equal(situationLabel({ situation: "unfinished_checkout" }), "Started a checkout, did not finish");
  assert.equal(situationLabel({ plan_state: "expired" }), "Filtered");
  assert.equal(situationLabel({}), "Everyone who said yes to news");
  const ed = src("app/staff/campaigns/editor.tsx");
  for (const [k, v] of Object.entries(SITUATION_LABEL)) assert.ok(ed.includes(`["${k}", "${v}"]`), k);
});

test("sent counts: sent, delivered, booked and bought after within 14 days, recipients only, once each", () => {
  const c = { sent_at: "2026-12-01T02:00:00Z" };
  const r = [
    { member_id: "a", status: "delivered" }, { member_id: "b", status: "sent" },
    { member_id: "c", status: "failed" }, { member_id: "d", status: "scheduled" },
  ];
  const b = [
    { member_id: "a", booked_at: "2026-12-02T00:00:00Z" }, { member_id: "a", booked_at: "2026-12-03T00:00:00Z" },
    { member_id: "b", booked_at: "2026-11-30T00:00:00Z" },              // before the send
    { member_id: "c", booked_at: "2026-12-16T00:00:00Z" },              // 14 days and 22 h: outside
    { member_id: "z", booked_at: "2026-12-02T00:00:00Z" },              // not a recipient
  ];
  const p = [{ member_id: "b", paid_at: "2026-12-15T01:59:00Z" }, { member_id: "z", paid_at: "2026-12-02T00:00:00Z" }];
  assert.equal(AFTER_DAYS, 14);
  assert.deepEqual(sentStats(c, r, b, p), { sent: 2, delivered: 1, booked: 1, bought: 1 });
});

test("the Campaigns page: a New email button to /campaigns/new, the lists, owners and managers only", () => {
  const pg = src("app/staff/campaigns/page.tsx");
  assert.match(pg, /href="\/campaigns\/new"[^>]*data-testid="new-email"/);
  assert.match(pg, />\s*New email\s*</);
  assert.match(pg, /<OneOffLists/);
  // the page refuses front desk and coaches before reading anything
  assert.ok(pg.indexOf("if (!isManagerUp(ctx.role))") < pg.indexOf("Promise.all"));
  assert.match(src("app/staff/campaigns/new/page.tsx"), /if \(!isManagerUp\(ctx\.role\)\)/);
  assert.match(pg, /\.neq\("status", "cancelled"\)/);
});

test("the lists: Continue and Delete on drafts, Cancel on scheduled, View and the counts on sent", () => {
  const l = src("app/staff/campaigns/oneoff-lists.tsx");
  for (const s of ["One-off emails", "Drafts", "Scheduled", "Sent", "Continue", "Delete", "Cancel", "View",
                   "Booked after", "Bought after", "Delivered", "Opens are not tracked", "within 14 days"]) assert.ok(l.includes(s), s);
  assert.match(l, /confirm\("Delete this draft\? This cannot be undone\."\)/);
  assert.match(l, /confirm\("Cancel this scheduled email\? Nobody will get it\."\)/);
});

test("Delete removes a draft only and checks a row was removed", () => {
  const a = src("app/staff/campaigns/actions.ts");
  const fn = a.slice(a.indexOf("export async function deleteDraft"), a.indexOf("/** Duplicate any campaign"));
  assert.match(fn, /\.delete\(\)\.eq\("id", id\)\.eq\("status", "draft"\)\.select\("id"\)/);
  assert.match(fn, /if \(!data\?\.length\) return \{ error:/);
});

test("the automatic campaigns are untouched", () => {
  const pg = src("app/staff/campaigns/page.tsx");
  for (const s of ['supabase.rpc("campaign_preview"', 'supabase.rpc("campaign_results"', "campaign_audiences"]) assert.ok(pg.includes(s), s);
});
