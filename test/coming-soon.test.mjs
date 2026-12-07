// Decision 132 (a): the Coming soon card's .ics, Google link, "Starts" line
// and the timer's flip; and the Decision 131 note (Payment method on How you
// pay). Run: node --test test/coming-soon.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  buildIcs, googleCalendarUrl, startsLine, windowState, msToNextFlip, foldLine, icsText, planEvent,
  icsFileName, reminderPath, ADD_TO_CALENDAR, ADD_TO_GOOGLE,
} from "../lib/plan-ics.mjs";

const read = (f) => readFileSync(new URL(`../${f}`, import.meta.url), "utf8");

// The 12.12 plan as hosted has it: midnight to 23:59, 12 Dec, Manila (UTC+8).
const PLAN = {
  id: "9c7feb36-0efc-443b-9b41-eb88ebd978c1",
  name: "12 Classes for the Price of 10",
  badge: "⚡ 12.12 Flash Deal",
  description: "💗 12.12 FLASH SALE, today only! \r\nGet 12 reformer classes for the price of 10.",
  sale_starts_at: "2026-12-11T16:00:00+00:00",
  sale_ends_at: "2026-12-12T15:59:00+00:00",
};
const STUDIO = { name: "Reform Collective", app_banner_name: "RPC", timezone: "Asia/Manila", time_format: "12h" };
const ORIGIN = "https://reformcollective.studiior.app";
const HOST = "reformcollective.studiior.app";
const NOW = Date.parse("2026-12-04T21:00:00Z");

const ics = buildIcs(PLAN, STUDIO, { origin: ORIGIN, host: HOST, now: NOW });
const unfolded = ics.replace(/\r\n /g, "");
const prop = (name) => unfolded.split("\r\n").filter((l) => l.startsWith(name));

test("the .ics has the Manila window in UTC, PUBLISH and the plan's UID", () => {
  assert.ok(ics.startsWith("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"));
  assert.ok(ics.endsWith("END:VCALENDAR\r\n"));
  assert.deepEqual(prop("METHOD:"), ["METHOD:PUBLISH"]);
  assert.deepEqual(prop("DTSTART:"), ["DTSTART:20261211T160000Z"]);
  assert.deepEqual(prop("DTEND:"), ["DTEND:20261212T155900Z"]);
  assert.deepEqual(prop("UID:"), [`UID:${PLAN.id}@${HOST}`]);
  assert.deepEqual(prop("DTSTAMP:"), ["DTSTAMP:20261204T210000Z"]);
  assert.deepEqual(prop("URL:"), [`URL:${ORIGIN}/buy/${PLAN.id}`]);
});

test("the summary is badge, short name, plan name and the description's first line", () => {
  assert.deepEqual(prop("SUMMARY:"),
    ["SUMMARY:⚡ 12.12 Flash Deal RPC 12 Classes for the Price of 10: 💗 12.12 FLASH SALE\\, today only!"]);
  const bare = planEvent({ ...PLAN, badge: null, description: null }, { ...STUDIO, app_banner_name: null }, ORIGIN);
  assert.equal(bare.title, "Reform Collective 12 Classes for the Price of 10");
});

test("three alarms: 15 minutes before the start, at the start, 4 hours before the end", () => {
  assert.equal((ics.match(/BEGIN:VALARM/g) ?? []).length, 3);
  assert.deepEqual(prop("TRIGGER"), [
    "TRIGGER;RELATED=START:-PT15M", "TRIGGER;RELATED=START:PT0S", "TRIGGER;RELATED=END:-PT4H",
  ]);
  for (const block of ics.split("BEGIN:VALARM").slice(1)) {
    assert.match(block, /ACTION:DISPLAY\r\n/);
    assert.match(block, /DESCRIPTION:/);
  }
});

test("the description carries the buy link and Ends {time}, folded to spec", () => {
  assert.deepEqual(prop("DESCRIPTION:").slice(0, 1), [`DESCRIPTION:${ORIGIN}/buy/${PLAN.id}\\nEnds 11:59 PM`]);
  const enc = new TextEncoder();
  const dec = new TextDecoder("utf-8", { fatal: true });
  for (const line of ics.split("\r\n")) {
    const bytes = enc.encode(line);
    assert.ok(bytes.length <= 75, `${bytes.length} octets: ${line}`);
    dec.decode(bytes); // throws if a fold split a character
  }
  assert.ok(/\r\n [^\r]/.test(ics), "long lines are folded with CRLF and one space");
  assert.ok(!/(?<!\r)\n/.test(ics), "every line ends in CRLF");
});

test("folding keeps emoji whole and unfolds to the original", () => {
  const long = `SUMMARY:${"💗⚡ ".repeat(40)}`;
  const folded = foldLine(long);
  assert.equal(folded.replace(/\r\n /g, ""), long);
  for (const l of folded.split("\r\n")) assert.ok(new TextEncoder().encode(l).length <= 75);
  assert.equal(icsText("a;b,c\\d\r\ne"), "a\\;b\\,c\\\\d\\ne");
});

test("a window with no end lasts an hour and has no 4-hour alarm or Ends line", () => {
  const open = buildIcs({ ...PLAN, sale_ends_at: null }, STUDIO, { origin: ORIGIN, host: HOST, now: NOW })
    .replace(/\r\n /g, "");
  assert.match(open, /DTEND:20261211T170000Z/);
  assert.equal((open.match(/BEGIN:VALARM/g) ?? []).length, 2);
  assert.ok(!open.includes("RELATED=END"));
  assert.ok(!open.includes("Ends "));
});

test("the Google link carries the same dates, title and details", () => {
  const url = new URL(googleCalendarUrl(PLAN, STUDIO, ORIGIN));
  assert.equal(url.origin + url.pathname, "https://calendar.google.com/calendar/render");
  assert.equal(url.searchParams.get("action"), "TEMPLATE");
  assert.equal(url.searchParams.get("dates"), "20261211T160000Z/20261212T155900Z");
  assert.equal(url.searchParams.get("text"), planEvent(PLAN, STUDIO, ORIGIN).title);
  assert.equal(url.searchParams.get("details"), `${ORIGIN}/buy/${PLAN.id}\nEnds 11:59 PM`);
  assert.equal(url.searchParams.get("ctz"), "Asia/Manila");
});

test("the card's Starts line, labels and file name", () => {
  assert.equal(startsLine(PLAN.sale_starts_at, "Asia/Manila", "12h"), "Starts Saturday 12 Dec, 12:00 AM");
  assert.equal(startsLine(PLAN.sale_starts_at, "Asia/Manila", "24h"), "Starts Saturday 12 Dec, 00:00");
  assert.equal(ADD_TO_CALENDAR, "Add to my calendar");
  assert.equal(ADD_TO_GOOGLE, "Add to Google Calendar");
  assert.equal(icsFileName(PLAN, STUDIO), "rpc-12-classes-for-the-price-of-10.ics");
  assert.equal(reminderPath(PLAN.id), `/buy/${PLAN.id}/reminder.ics`);
});

test("the timer flips the card at the start minute and drops it at the end", () => {
  const start = Date.parse(PLAN.sale_starts_at);
  const end = Date.parse(PLAN.sale_ends_at);
  // A page open 90 seconds before the start waits exactly that long.
  const opened = start - 90_000;
  assert.equal(windowState(PLAN, opened), "before");
  const wait = msToNextFlip(PLAN, opened);
  assert.equal(wait, 90_000);
  assert.equal(windowState(PLAN, opened + wait), "on");
  assert.equal(windowState(PLAN, start - 1), "before");
  // From the start it waits for the end, then the card goes.
  assert.equal(msToNextFlip(PLAN, start), end - start);
  assert.equal(windowState(PLAN, end), "after");
  assert.equal(msToNextFlip(PLAN, end), null);
});

test("a plan with no window is always on and never flips", () => {
  const plain = { sale_starts_at: null, sale_ends_at: null };
  assert.equal(windowState(plain, NOW), "on");
  assert.equal(msToNextFlip(plain, NOW), null);
  const buy = read("app/member/buy/page.tsx");
  assert.match(buy, /if \(!p\.sale_starts_at && !p\.sale_ends_at\) return <li key=\{p\.id\}>\{live\}<\/li>;/);
  // Decision 88 (g): the page maps studio.listed through hideUsedIntro.
  assert.match(buy, /const listed = hideUsedIntro\(studio\.listed,/);
  assert.match(buy, /\{listed\.map/);
  assert.match(buy, /<SaleWindowSwitch[\s\S]*before=\{<ComingSoonCard/);
});

test("the .ics route reads studio_by_slug only and refuses anything not coming soon", () => {
  const route = read("app/member/buy/[plan]/reminder.ics/route.ts");
  assert.match(route, /buyStudio\(\)/);
  assert.match(route, /windowState\(plan\) !== "before"/);
  assert.match(route, /status: 404/);
  assert.match(route, /text\/calendar/);
  assert.ok(!/service_role|SERVICE_ROLE/.test(route));
});

test("Payment method renders on How you pay and not on Your details", () => {
  const pay = read("app/member/account/pay/page.tsx");
  const profile = read("app/member/account/profile/page.tsx");
  assert.match(pay, /<PaymentMethod method=\{ar\.method\}/);
  assert.ok(!profile.includes("<PaymentMethod"), "Your details no longer renders the section");
  assert.match(profile, /Payment method: see\{" "\}\s*<Link href="\/account\/pay#payment-method"[^>]*>How you pay<\/Link>/);
  for (const f of ["components/member/auto-renew-control.tsx", "components/member/auto-renew-invite.tsx",
                   "components/member/payment-method.tsx", "app/member/account/profile/method-actions.ts", "lib/push.mjs"]) {
    const src = read(f);
    assert.ok(!src.includes("/account/profile#payment-method") && !src.includes("/account/profile?saved"), f);
  }
});
