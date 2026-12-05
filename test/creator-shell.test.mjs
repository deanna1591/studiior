// Decision 134 (f): a creator-only account lives in a creator shell (lib/creator-shell.mjs).
// Runs with zero deps:  node --test test/creator-shell.test.mjs
//
//  - the tab set per shell: creator (3), prize (4), member (the five, untouched);
//  - the route guard: what each shell keeps and what goes to /creator;
//  - the cold start: "/" opens /creator in both creator shells;
//  - Account keeps Your details, Message the studio and Emails;
//  - the Intro Offer card's sentence comes from the plan;
//  - the Home card line for a creator with a real plan.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  shellOf, tabsFor, shellRedirect, accountRowAllowed, upsellLine, creatorHomeLine, CREATOR_TABS, PRIZE_TABS,
} from "../lib/creator-shell.mjs";

test("the tab set per shell", () => {
  assert.deepEqual(tabsFor("creator").map((t) => t.label), ["Creator", "Check in", "Account"]);
  assert.deepEqual(tabsFor("prize").map((t) => t.label), ["Creator", "Book", "Check in", "Account"]);
  assert.deepEqual(tabsFor("creator").map((t) => t.href), ["/creator", "/check-in", "/account"]);
  assert.equal(tabsFor("member"), null);
  assert.equal(tabsFor(null), null);
  assert.equal(tabsFor("something else"), null);
  assert.equal(shellOf(undefined), "member");
  assert.ok(CREATOR_TABS.every((t) => PRIZE_TABS.some((p) => p.href === t.href)));
});

test("the member shell never redirects", () => {
  for (const p of ["/", "/book", "/history", "/account", "/creator", "/purchases"]) assert.equal(shellRedirect("member", p), null, p);
  assert.equal(shellRedirect(null, "/history"), null);
});

test("the creator shell keeps its own routes and sends the rest to /creator", () => {
  for (const p of ["/creator", "/check-in", "/checkin/rpc-door", "/account", "/account/profile", "/account/delete",
                   "/messages", "/settings", "/waiver", "/buy/plan-1", "/buy/plan-1/paid"]) {
    assert.equal(shellRedirect("creator", p), null, p);
  }
  for (const p of ["/", "/book", "/history", "/account/plan", "/account/pay", "/purchases", "/class/abc", "/shop",
                   "/challenges", "/account/classes", "/creatorx"]) {
    assert.equal(shellRedirect("creator", p), "/creator", p);
  }
});

test("the prize shell adds Book and what booking needs; Home and History still go", () => {
  for (const p of ["/book", "/book/private", "/class/abc", "/account/classes", "/creator", "/check-in"]) {
    assert.equal(shellRedirect("prize", p), null, p);
  }
  for (const p of ["/", "/history", "/account/pay", "/purchases"]) assert.equal(shellRedirect("prize", p), "/creator", p);
});

test("the cold start: Home ('/') opens /creator in both creator shells", () => {
  assert.equal(shellRedirect("creator", "/"), "/creator");
  assert.equal(shellRedirect("prize", "/?paid=1"), "/creator");
});

test("Account in the creator shells keeps Your details, Message the studio and Emails", () => {
  const all = ["/account/classes", "/account/plan", "/account/redeem", "/messages", "/purchases", "/account/pay", "/account/profile", "/settings"];
  assert.deepEqual(all.filter((h) => accountRowAllowed("creator", h)), ["/messages", "/account/profile", "/settings"]);
  assert.deepEqual(all.filter((h) => accountRowAllowed("prize", h)), ["/messages", "/account/profile", "/settings"]);
  assert.deepEqual(all.filter((h) => accountRowAllowed("member", h)), all);
});

test("the Intro Offer card's sentence comes from the plan", () => {
  assert.equal(upsellLine({ plan_id: "p", name: "Intro Offer", credits: 3, validity_days: 14 }),
    "Loved your class? Our Intro Offer gives you 3 classes in 14 days");
  assert.equal(upsellLine({ plan_id: "p", name: "Single", credits: 1, validity_days: 1 }), "Loved your class? Our Single gives you 1 class in 1 day");
  assert.equal(upsellLine({ plan_id: "p", name: "Unlimited", credits: null, validity_days: null }), "Loved your class? Our Unlimited gives you classes");
  assert.equal(upsellLine(null), null);
});

test("the Home card: the next session or the next due item, whichever is sooner", () => {
  const tz = "Asia/Manila";
  const now = "2026-12-05T02:00:00Z";
  const booked = { booking: { status: "booked", starts_at: "2026-12-12T02:00:00Z" }, progress: { status: "booked", today: "2026-12-05" } };
  assert.equal(creatorHomeLine(booked, tz, now), "Your creator session, Sat 12 Dec at 10:00");
  const postDue = { booking: { status: "attended", starts_at: "2026-12-01T02:00:00Z" },
                    progress: { status: "post_due", today: "2026-12-05", post_due: "2026-12-08" } };
  assert.equal(creatorHomeLine(postDue, tz, now), "Your post is due Tue 8 Dec");
  const ins = { booking: null, progress: { status: "insights_due", today: "2026-12-05", insights_due: "2026-12-09" } };
  assert.equal(creatorHomeLine(ins, tz, now), "Your insights are due Wed 9 Dec");
  assert.equal(creatorHomeLine(null, tz, now), null);
});

test("the wiring: memberScreen guards, MemberShell and the cached frame draw the shell's tabs", () => {
  const read = (p) => readFileSync(new URL(p, import.meta.url), "utf8");
  assert.match(read("../lib/member.ts"), /shellRedirect\(creatorShell, headers\(\)\.get\(PATH_HEADER\)\)/);
  assert.match(read("../middleware.ts"), /forwarded\.set\(PATH_HEADER, request\.nextUrl\.pathname\)/);
  assert.match(read("../components/member/shell.tsx"), /tabs=\{tabsFor\(creatorShell\)/);
  assert.match(read("../components/member/cached-book.tsx"), /tabs=\{tabsFor\(shell\.creatorShell\)/);
});
