// Decision 134 (f), amended by 134 (g): two sides, one account (lib/creator-shell.mjs).
// Runs with zero deps:  node --test test/creator-shell.test.mjs
//
//  - the tab set per side: creator (3), member (the five, untouched); no prize shell;
//  - no route guard (the cold start lives in lib/app-area.mjs, test/app-area.test.mjs);
//  - the creator side's Account keeps Your details, Message the studio and Emails;
//  - the switch entry per side;
//  - the Intro Offer card's sentence comes from the plan;
//  - the Home card line for a creator with a real plan.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  tabsFor, accountRowAllowed, sideSwitch, upsellLine, creatorHomeLine, CREATOR_TABS,
} from "../lib/creator-shell.mjs";

test("the tab set per side: creator (3), member (the five, untouched); the prize shell is retired", () => {
  assert.deepEqual(tabsFor("creator").map((t) => t.label), ["Creator", "Check in", "Account"]);
  assert.deepEqual(tabsFor("creator").map((t) => t.href), ["/creator", "/check-in", "/account"]);
  assert.equal(tabsFor("member"), null);
  assert.equal(tabsFor("prize"), null);
  assert.equal(tabsFor(null), null);
  assert.equal(CREATOR_TABS.length, 3);
});

test("Account rows: the creator side keeps details, messages and emails; the member side keeps all", () => {
  const all = ["/account/classes", "/account/plan", "/account/redeem", "/shop", "/account/orders", "/messages",
               "/purchases", "/account/pay", "/account/profile", "/settings", "/creator"];
  assert.deepEqual(all.filter((h) => accountRowAllowed("creator", h)), ["/messages", "/account/profile", "/settings"]);
  assert.deepEqual(all.filter((h) => accountRowAllowed("member", h)), all);
});

test("the switch entry: Switch to member on the creator side, Switch to creator on the member side, none without a creator side", () => {
  assert.deepEqual(sideSwitch("creator", true), { href: "/?area=member", label: "Switch to member", sub: "Book classes, your plan and your history" });
  assert.equal(sideSwitch("member", true).label, "Switch to creator");
  assert.equal(sideSwitch("member", true).href, "/creator?area=creator");
  assert.equal(sideSwitch("member", false), null);
  assert.equal(sideSwitch("creator", false), null);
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
  const ins = { booking: null, progress: { status: "posted", today: "2026-12-05", selection_date: "2027-01-05" } };
  assert.equal(creatorHomeLine(ins, tz, now), "Post in. Winners are chosen on 5 Jan.");
  assert.equal(creatorHomeLine(null, tz, now), null);
});

test("the wiring: no route guard; MemberShell draws the side's tabs; Book is always the member side", () => {
  const read = (p) => readFileSync(new URL(p, import.meta.url), "utf8");
  assert.doesNotMatch(read("../lib/member.ts"), /shellRedirect/);
  assert.match(read("../lib/member.ts"), /currentSide\(hasCreator\)/);
  assert.match(read("../middleware.ts"), /forwarded\.set\(PATH_HEADER, request\.nextUrl\.pathname\)/);
  assert.match(read("../components/member/shell.tsx"), /tabs=\{tabsFor\(side\)/);
  assert.doesNotMatch(read("../components/member/cached-book.tsx"), /tabsFor/);
  assert.match(read("../app/member/account/page.tsx"), /sideSwitch\(side, hasCreator\)/);
  assert.match(read("../app/member/page.tsx"), /homeColdStart\(/);
  assert.match(read("../app/member/page.tsx"), /data-testid="creator-upsell"/);
  assert.match(read("../app/member/creator/creator-view.tsx"), /Not part of the creator programme/);
});
