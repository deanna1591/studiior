// Step 38: Decision 128 (b), ask for push on first open.
// Runs with zero deps:  node --test test/push-first-ask.test.mjs
//
//  - the first-open sheet decision: never asked, allowed, denied, Not now within
//    30 days, after 30 days, Not now twice, the switch off, another sheet on
//    screen this launch, each side's first screen and line;
//  - one Not now record per side, whichever sheet set it (legacy records count
//    as one);
//  - the denied state: iOS button, Android steps, unknown platforms and Android
//    12 and earlier (always "granted") never see it;
//  - the wiring: the hold markers, the cards on the three first screens, the
//    switch's denied copy.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  shouldAskFirst, shouldAsk, shouldAskCoach, nextNotNow, readNotNow, canPrompt, firstScreenKind, deniedHelp,
  androidSteps, FIRST_LINES, DENIED_LINE, IOS_SETTINGS_URL, ASK_AGAIN_MS,
} from "../lib/push-ask.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const now = Date.UTC(2026, 11, 6, 2);
const day = 24 * 60 * 60 * 1000;
const base = { pathname: "/", coach: false, perm: "prompt", notNow: null, coachNotNow: null, off: false, held: false, now };

test("the lines, as recorded", () => {
  assert.equal(FIRST_LINES.member, "Get a ping when your class is confirmed, when a spot opens, and when your plan is about to run out");
  assert.equal(FIRST_LINES.coach, "Get a ping when a class is confirmed or your schedule changes");
  assert.equal(FIRST_LINES.creator, "Get a ping when your session is confirmed and when your post or insights are due");
  assert.equal(DENIED_LINE, "Notifications are off for this app. Turn them on in your phone's Settings");
  assert.equal(IOS_SETTINGS_URL, "app-settings:");
});

test("never asked: the first screen of each side asks, nothing else does", () => {
  assert.equal(shouldAskFirst(base), "member");
  assert.equal(shouldAskFirst({ ...base, pathname: "/creator" }), "creator");
  assert.equal(shouldAskFirst({ ...base, pathname: "/instructor", coach: true }), "coach");
  assert.equal(shouldAskFirst({ ...base, pathname: "/instructor", coach: false }), null, "not a coach of this studio");
  for (const p of ["/book", "/account", "/creator/abc", "/instructor/me", "/class/x"]) {
    assert.equal(shouldAskFirst({ ...base, pathname: p, coach: true }), null, p);
  }
  // Android 13+ after one refusal may still ask.
  assert.equal(shouldAskFirst({ ...base, perm: "prompt-with-rationale" }), "member");
});

test("allowed, denied or unknown: no sheet", () => {
  for (const perm of ["granted", "denied", null, undefined]) {
    assert.equal(shouldAskFirst({ ...base, perm }), null, String(perm));
  }
  assert.equal(canPrompt("prompt"), true);
  assert.equal(canPrompt("granted"), false);
});

test("Not now: 30 days, then once more, then never", () => {
  const first = nextNotNow(null, now - 10 * day, 0);
  assert.deepEqual(readNotNow(first), { at: now - 10 * day, count: 1, bookings: 0 });
  assert.equal(shouldAskFirst({ ...base, notNow: first }), null, "within 30 days");
  const old = nextNotNow(null, now - ASK_AGAIN_MS, 0);
  assert.equal(shouldAskFirst({ ...base, notNow: old }), "member", "after 30 days, once more");
  const second = nextNotNow(old, now - 400 * day, 2);
  assert.equal(readNotNow(second).count, 2);
  assert.equal(shouldAskFirst({ ...base, notNow: second }), null, "after a second Not now, never");
  // A record from before 128 (b) has no count: one Not now.
  const legacy = JSON.stringify({ at: now - 40 * day, bookings: 1 });
  assert.equal(readNotNow(legacy).count, 1);
  assert.equal(shouldAskFirst({ ...base, notNow: legacy }), "member");
  assert.equal(readNotNow(nextNotNow(legacy, now, 1)).count, 2);
  assert.equal(readNotNow("not json"), null);
});

test("one record per side, whichever sheet set it", () => {
  // A member who said Not now to the first-open sheet gets the after-booking
  // second chance after 30 days and a new booking, and that counts as the second.
  const rec = nextNotNow(null, now - 31 * day, 1);
  assert.equal(shouldAsk(2, now, rec, false), true);
  assert.equal(shouldAsk(2, now, nextNotNow(rec, now, 2), false), false);
  // The creator side shares the member record; the coach side has its own.
  assert.equal(shouldAskFirst({ ...base, pathname: "/creator", notNow: nextNotNow(null, now, 0) }), null);
  assert.equal(shouldAskFirst({ ...base, pathname: "/instructor", coach: true, notNow: nextNotNow(null, now, 0) }), "coach");
  assert.equal(shouldAskFirst({ ...base, pathname: "/instructor", coach: true, coachNotNow: nextNotNow(null, now, 0) }), null);
  // The coach second chance after one Not now and 30 days, never after two.
  const c1 = nextNotNow(null, now - 31 * day, 0);
  assert.equal(shouldAskCoach({ coach: true, pathname: "/instructor/schedule", now, notNow: c1, off: false }), true);
  assert.equal(shouldAskCoach({ coach: true, pathname: "/instructor/schedule", now, notNow: nextNotNow(c1, now - 31 * day, 0), off: false }), false);
});

test("the switch off or another sheet on screen this launch: no sheet", () => {
  assert.equal(shouldAskFirst({ ...base, off: true }), null);
  assert.equal(shouldAskFirst({ ...base, held: true }), null, "phone sheet or waiver card first");
});

test("first screens", () => {
  assert.equal(firstScreenKind("/"), "member");
  assert.equal(firstScreenKind("/creator"), "creator");
  assert.equal(firstScreenKind("/instructor"), "coach");
  assert.equal(firstScreenKind("/instructor/login"), null);
});

test("denied: iOS button, Android steps, nothing otherwise", () => {
  assert.equal(deniedHelp("denied", "ios"), "ios");
  assert.equal(deniedHelp("denied", "android"), "android");
  assert.equal(deniedHelp("denied", null), null);
  // Android 12 and earlier always report granted, so never see it.
  assert.equal(deniedHelp("granted", "android"), null);
  assert.equal(deniedHelp("prompt", "ios"), null);
  assert.equal(androidSteps("RPC Pilates Studio"),
    "Open Settings, then Apps, then RPC Pilates Studio, then Notifications, and turn them on.");
});

test("the wiring", () => {
  const bridge = read("components/member/push-bridge.tsx");
  assert.ok(bridge.includes("heldThisLaunch(document)"), "the bridge holds for another sheet");
  assert.ok(bridge.includes("nextNotNow(recall(key)"), "one record per side");
  assert.ok(read("lib/push-native.ts").includes('"[data-push-hold]"'));
  assert.ok(read("components/member/phone-sheet.tsx").includes("data-push-hold"), "Decision 94 phone sheet");
  assert.equal((read("components/member/waiver-banner.tsx").match(/data-push-hold/g) || []).length, 2, "both waiver cards");
  assert.ok(read("components/instructor/intro-cards.tsx").includes("data-push-hold"), "the coach intro");
  for (const p of ["app/member/page.tsx", "app/member/creator/page.tsx", "app/member/instructor/page.tsx"]) {
    assert.ok(read(p).includes("<PushDeniedCard appName="), p);
  }
  const sw = read("components/member/push-switch.tsx");
  assert.ok(sw.includes("<DeniedHelp help={denied.help}"));
  const card = read("components/member/push-denied.tsx");
  assert.ok(card.includes("window.location.href = IOS_SETTINGS_URL"));
  assert.ok(card.includes('"visibilitychange"'), "re-checks on return from Settings");
});
