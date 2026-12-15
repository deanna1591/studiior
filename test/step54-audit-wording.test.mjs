// Step 54, audit wording fixes (7 Dec): the app-side items.
//   4  the creator page: deliverables from the list, "1 winner", Instagram or TikTok
//   5  Home: Coming up never shows a hidden class; Classes left leaves the campaign plans out
//   6  the Creators page: "6 Dec" in studio time, rounds from the campaign start,
//      one "Collab type", untick after Invite, no "in Build C"
//   7  Demand with guarantees off: "always runs", "{n} always-run classes"
//   8  the push preview's lock screen: today, now, in studio time
//  10  pay copy without the desk sentence; the reminder hint; the coach Me line web
//      only; checkout without "Continue to pay" when no provider is connected
// Run: node --test test/step54-audit-wording.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  deliverablesNames, deliverablesWords, winnersWords, LINK_PLACEHOLDER, studioDayMonth, roundsSinceStart, creatorSteps,
} from "../lib/creator.mjs";
import { withoutPlans, planBreakdown } from "../lib/plan-breakdown.mjs";
import { tierWord, alwaysRunLine } from "../lib/demand.mjs";
import { lockScreen } from "../lib/lock-screen.mjs";
import { reminderHint } from "../lib/settings-copy.mjs";
import { howYouPayCopy } from "../lib/pay-copy.mjs";

const read = (f) => readFileSync(new URL(`../${f}`, import.meta.url), "utf8");

test("4: the deliverables from the campaign's list, in its order", () => {
  assert.equal(deliverablesNames(["reel", "feed_post", "story"]), "Reel, feed post and story");
  assert.equal(deliverablesWords(["reel", "feed_post", "story"]), "a Reel, a feed post and a story");
  assert.equal(deliverablesWords(["story"]), "a story");
  assert.equal(deliverablesWords(null), "a Reel and a feed post");
  assert.equal(deliverablesNames([]), "Reel and feed post");
});

test("4: the step label is built from the list", () => {
  const steps = creatorSteps({ deliverables: ["reel", "feed_post", "story"] }, "Asia/Manila");
  assert.ok(JSON.stringify(steps).includes("Post your Reel and feed post"), "the story is optional");
});

test("4: the plural follows the count", () => {
  assert.equal(winnersWords(1), "1 winner");
  assert.equal(winnersWords(3), "3 winners");
  assert.equal(winnersWords(null), "3 winners");
});

test("4: links are Instagram or TikTok, on both link fields", () => {
  assert.equal(LINK_PLACEHOLDER, "An Instagram or TikTok link");
  for (const f of ["app/member/creator/deliverables.tsx", "app/member/creator/prize.tsx"]) {
    assert.ok(read(f).includes("LINK_PLACEHOLDER"), f);
  }
});

test("5: Home's Coming up never reads a hidden class", () => {
  const src = read("app/member/page.tsx");
  assert.ok(src.includes('.eq("hidden_from_members", false)'));
  assert.ok(src.includes('.eq("status", "scheduled")'));
});

test("5: Classes left leaves the campaign's plans out and redoes the total", () => {
  const today = "2026-12-07";
  const b = planBreakdown([
    { plan_id: "pack", position: 1, credits_remaining: 4, expires_on: "2026-12-30" },
    { plan_id: "tryout", position: 2, credits_remaining: 1, expires_on: "2026-12-30" },
    { plan_id: "prize", position: 3, credits_remaining: 3, expires_on: "2027-01-30" },
  ], today);
  assert.equal(b.total, 8);
  const t = withoutPlans(b, ["tryout", "prize"], today);
  assert.equal(t.total, 4);
  assert.deepEqual(t.rows.map((r) => r.plan_id), ["pack"]);
  assert.equal(withoutPlans(b, [], today), b);
  assert.equal(withoutPlans(planBreakdown([{ plan_id: "tryout", credits_remaining: 1 }], today), ["tryout"], today).hasPlans, false);
  assert.ok(read("app/member/page.tsx").includes("campaign_plan_ids"));
});

test("6: dates in studio time as \"6 Dec\"", () => {
  // 5 Dec 17:30 UTC is 6 Dec 01:30 in Manila.
  assert.equal(studioDayMonth("2026-12-05T17:30:00Z", "Asia/Manila"), "6 Dec");
  assert.equal(studioDayMonth("2026-12-05T17:30:00Z", "UTC"), "5 Dec");
});

test("6: rounds before the campaign's start are hidden", () => {
  const rounds = [{ month: "2026-10-01" }, { month: "2026-11-01" }, { month: "2026-12-01" }, { month: "2027-01-01" }];
  // Created 4 Dec Manila time (3 Dec 20:00 UTC).
  assert.deepEqual(roundsSinceStart(rounds, "2026-12-03T20:00:00Z", "Asia/Manila").map((r) => r.month), ["2026-12-01", "2027-01-01"]);
  // 30 Nov 17:00 UTC is already 1 Dec in Manila.
  assert.deepEqual(roundsSinceStart(rounds, "2026-11-30T17:00:00Z", "Asia/Manila").map((r) => r.month), ["2026-12-01", "2027-01-01"]);
  assert.equal(roundsSinceStart(rounds, null, "Asia/Manila").length, 4);
});

test("6: the Creators page wording and the untick", () => {
  const table = read("app/staff/creators/[id]/applicant-table.tsx");
  assert.ok(table.includes("Collab type:"));
  assert.ok(table.includes("studioDayMonth"));
  assert.ok(/useEffect\(\(\) => \{ if \(res\?\.ok\) setPicked\(new Set\(\)\); \}, \[res\]\);/.test(table));
  const settings = read("app/staff/creators/[id]/settings-form.tsx");
  assert.ok(!settings.includes("in Build C"));
  assert.ok(read("app/staff/creators/[id]/page.tsx").includes("roundsSinceStart"));
});

test("7: with guarantees off a class always runs", () => {
  assert.equal(tierWord("core", false), "always runs");
  assert.equal(tierWord("always", true), "always runs");
  assert.equal(tierWord("flex", false), "flex");
  assert.equal(tierWord("core", true), "core");
  assert.equal(alwaysRunLine("Ada", 6), "Ada has 6 always-run classes the week of the next class.");
  assert.equal(alwaysRunLine("Ada", 1), "Ada has 1 always-run class the week of the next class.");
  const board = read("app/staff/schedule/demand-board.tsx");
  assert.ok(board.includes("tierWord("));
  assert.ok(board.includes("alwaysRunLine("));
  assert.ok(read("app/staff/schedule/demand-view.tsx").includes("guarantees_enabled"));
});

test("8: the push preview shows today and now, in studio time", () => {
  // 7 Dec 01:41 UTC is Monday 7 December 9:41 AM in Manila.
  assert.deepEqual(lockScreen(new Date("2026-12-07T01:41:00Z"), "Asia/Manila"), { date: "Monday 7 December", time: "9:41" });
  // and Sunday 6 December in London.
  assert.equal(lockScreen("2026-12-06T23:05:00Z", "Europe/London").date, "Sunday 6 December");
  assert.equal(lockScreen("2026-12-06T23:05:00Z", "Europe/London").time, "11:05");
  const src = read("app/staff/campaigns/push/push-screen.tsx");
  assert.ok(src.includes("lockScreen("));
  assert.ok(src.includes('data-testid="push-lock-date"'));
  assert.ok(!src.includes("Monday 1 December"));
});

test("10: the pay copy drops the desk sentence when the member cannot pay at the desk", () => {
  const on = howYouPayCopy({ providerConnected: true, studioName: "RPC Studio" });
  assert.ok(on.body.endsWith("You can also pay at the desk."));
  const off = howYouPayCopy({ providerConnected: true, studioName: "RPC Studio", deskPayAvailable: false });
  assert.ok(!off.body.includes("desk"));
  assert.ok(read("app/member/account/pay/page.tsx").includes("desk_pay_available"));
});

test("10: the reminder hint follows the studio's setting", () => {
  assert.equal(reminderHint(12), "12 hours before class, so you do not forget.");
  assert.equal(reminderHint(1), "1 hour before class, so you do not forget.");
  assert.equal(reminderHint(null), "12 hours before class, so you do not forget.");
  assert.ok(read("app/member/settings/page.tsx").includes('rpc("studio_reminder_hours"'));
  assert.ok(!read("app/member/settings/form.tsx").includes("The day before"));
});

test("10: the coach Me \"nothing to download\" line is web only", () => {
  const src = read("app/member/instructor/me/page.tsx");
  const i = src.indexOf("<WebOnlyHint>");
  assert.ok(i > 0 && src.indexOf("</WebOnlyHint>") > i);
});

test("10: checkout hides Continue to pay with no provider", () => {
  const body = read("app/member/checkout/[occurrenceId]/checkout-body.tsx");
  assert.ok(body.includes("{providerConnected && ("));
  assert.ok(body.includes("Paying online is not set up yet."));
  assert.ok(read("app/member/checkout/[occurrenceId]/page.tsx").includes("providerConnected={settings.xenditEnabled}"));
});
