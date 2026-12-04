// Decision 127 (b) and 128 (a): coaches in the app. The cold-start rule, the
// shell user agent, the no-member-row target, the switch, and the coach ask.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  AREA_COOKIE, areaForPath, areaFromQuery, coldStartTarget, isShellUserAgent, noMemberTarget, showAreaSwitch,
} from "../lib/app-area.mjs";
import { ASK_AGAIN_MS, COACH_ASK_LINE, isCoachPage, shouldAskCoach } from "../lib/push-ask.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const SHELL_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 StudiiorApp/1 (reformcollective)";
const SAFARI_UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 Version/18.1 Mobile/15E148 Safari/604.1";
const ANDROID_SHELL = "Mozilla/5.0 (Linux; Android 14; Pixel 8; wv) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36 StudiiorApp/1 (reformcollective)";

test("the shell user agent is recognised, a browser or PWA is not", () => {
  assert.equal(isShellUserAgent(SHELL_UA), true);
  assert.equal(isShellUserAgent(ANDROID_SHELL), true);
  assert.equal(isShellUserAgent(SAFARI_UA), false);
  assert.equal(isShellUserAgent(""), false);
  assert.equal(isShellUserAgent(null), false);
});

test("the area by path", () => {
  assert.equal(areaForPath("/instructor"), "coach");
  assert.equal(areaForPath("/instructor/schedule"), "coach");
  assert.equal(areaForPath("/instructor/roster/abc"), "coach");
  assert.equal(areaForPath("/"), "member");
  assert.equal(areaForPath("/book"), "member");
  assert.equal(areaForPath("/account/profile"), "member");
  for (const p of ["/login", "/signup", "/install", "/instructor/login", "/instructor/claim/x", "/instructor/install", "/auth/callback", "/icon/192", "/gift", "/buy"]) {
    assert.equal(areaForPath(p), null, p);
  }
});

test("a cold start in the shell opens the remembered side", () => {
  assert.equal(coldStartTarget({ path: "/", shell: true, area: "coach", signedIn: true }), "/instructor");
  assert.equal(coldStartTarget({ path: "/", shell: true, area: "coach", signedIn: false }), "/instructor/login");
  assert.equal(coldStartTarget({ path: "/", shell: true, area: "member", signedIn: true }), null);
  assert.equal(coldStartTarget({ path: "/", shell: true, area: null, signedIn: true }), null);
  // Only "/": a tapped push or email link opens its own page.
  assert.equal(coldStartTarget({ path: "/book", shell: true, area: "coach", signedIn: true }), null);
  // On the web nothing changes.
  assert.equal(coldStartTarget({ path: "/", shell: false, area: "coach", signedIn: true }), null);
});

test("a coach-only account never reaches /signup in the shell", () => {
  assert.equal(noMemberTarget({ shell: true, coach: true }), "/instructor");
  assert.equal(noMemberTarget({ shell: true, coach: false }), "/signup");
  assert.equal(noMemberTarget({ shell: false, coach: true }), "/signup");
});

test("the switch: in the shell, only for an account that is both", () => {
  assert.equal(showAreaSwitch({ shell: true, member: true, coach: true }), true);
  assert.equal(showAreaSwitch({ shell: true, member: true, coach: false }), false);
  assert.equal(showAreaSwitch({ shell: true, member: false, coach: true }), false);
  assert.equal(showAreaSwitch({ shell: false, member: true, coach: true }), false);
  assert.equal(areaFromQuery("coach"), "coach");
  assert.equal(areaFromQuery("member"), "member");
  assert.equal(areaFromQuery("admin"), null);
});

test("the coach ask: first /instructor visit, again after 30 days, never off", () => {
  const now = Date.UTC(2026, 11, 4);
  assert.equal(COACH_ASK_LINE, "Get a ping when a class is confirmed or your schedule changes");
  assert.equal(shouldAskCoach({ coach: true, pathname: "/instructor", now, notNow: null, off: false }), true);
  assert.equal(shouldAskCoach({ coach: true, pathname: "/", now, notNow: null, off: false }), false);
  assert.equal(shouldAskCoach({ coach: false, pathname: "/instructor", now, notNow: null, off: false }), false);
  assert.equal(shouldAskCoach({ coach: true, pathname: "/instructor/login", now, notNow: null, off: false }), false);
  assert.equal(shouldAskCoach({ coach: true, pathname: "/instructor", now, notNow: null, off: true }), false);
  const notNow = JSON.stringify({ at: now - 10 * 86400e3, bookings: 0 });
  assert.equal(shouldAskCoach({ coach: true, pathname: "/instructor", now, notNow, off: false }), false);
  const old = JSON.stringify({ at: now - ASK_AGAIN_MS, bookings: 0 });
  assert.equal(shouldAskCoach({ coach: true, pathname: "/instructor/me", now, notNow: old, off: false }), true);
  assert.equal(isCoachPage("/instructor/schedule"), true);
  assert.equal(isCoachPage("/instructors"), false);
});

test("the wiring uses the one rule everywhere", () => {
  const mw = src("middleware.ts");
  assert.match(mw, /isShellUserAgent\(/);
  assert.match(mw, /coldStartTarget\(/);
  assert.match(mw, /AREA_COOKIE/);
  assert.match(mw, /next-router-prefetch/);
  const member = src("lib/member.ts");
  assert.ok(member.indexOf("noMemberTarget(") > 0 && member.indexOf("isCoachHere()") > 0);
  assert.doesNotMatch(member, /redirect\(uid \? "\/signup" : "\/login"\)/);
  const signup = src("app/member/signup/page.tsx");
  assert.ok(signup.indexOf("inShell()") > 0 && signup.indexOf("inShell()") < signup.indexOf("Almost there</h1>"));
  assert.match(src("app/member/account/page.tsx"), /<AreaSwitch current="member" \/>/);
  const me = src("app/member/instructor/me/page.tsx");
  assert.match(me, /<AreaSwitch current="coach" \/>/);
  assert.match(me, /<PushSwitch \/>/);
  const sw = src("components/member/area-switch.tsx");
  assert.match(sw, /showAreaSwitch\(/);
  assert.match(sw, /if \(!shell\) return null/);
  const bridge = src("components/member/push-bridge.tsx");
  assert.match(bridge, /shouldAskCoach\(/);
  assert.match(bridge, /COACH_ASK_LINE/);
  assert.equal(AREA_COOKIE, "studiior_area");
});

test("the reopen form is wired on both sides", () => {
  const roster = src("app/member/instructor/roster/[id]/page.tsx");
  assert.match(roster, /cancellation_cause === "unmet_minimum"/);
  assert.match(roster, /reopenAt=/);
  assert.match(src("app/member/instructor/actions.ts"), /rpc\("reopen_for_walk_in"/);
  const staff = src("app/staff/roster/[occurrenceId]/page.tsx");
  assert.match(staff, /<ReopenWalkIn /);
  assert.match(src("app/staff/roster/actions.ts"), /rpc\("reopen_for_walk_in"/);
  for (const p of ["components/member/area-switch.tsx", "app/staff/roster/[occurrenceId]/reopen-walk-in.tsx", "lib/app-area.mjs"]) {
    assert.equal(src(p).includes("—"), false, p);
  }
});
