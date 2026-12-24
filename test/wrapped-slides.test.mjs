import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  buildWrappedSlides, wrappedHomeWords, wrappedTitle, shortPlanName, seasonWords, typeParts, shortDate, hour12, ordinal,
  wrappedEnding, dayDate, monthAfter,
} from "../lib/wrapped-slides.mjs";
import { offerCodeFor, offersIn, isWrappedCode, isOfferCode, betterOfTwo, wrappedOfferNote } from "../lib/offer-code.mjs";
import { WRAPPED_COPY, fill } from "../lib/wrapped-copy.mjs";

// Decision 152, build 2. Made-up people only: no real member appears in a test.
const SEASON = { id: "s1", name: "RPC Wrapped: Season One", starts_on: "2026-11-09", ends_on: "2026-12-31", status: "draft" };
const TYPES = [
  { name: "REFORMER POWER", burn_rate: 5 }, { name: "REFORMER FLOW", burn_rate: 2 },
  { name: "REFORMER SCULPT", burn_rate: 3 }, { name: "REFORMER BURN", burn_rate: 4 },
  { name: "OPEN STUDIO", burn_rate: null },
];
const FULL = {
  kind: "member", season: SEASON, version: "full", totals: { eligible_members: 40 },
  figures: {
    first_name: "Maxi", last_name: "One", classes: 13, minutes: 650,
    first_class_date: "2026-11-09", first_class_time: "11:00", first_class_type: "REFORMER FLOW", first_class_coach: "Ana",
    day_one_number: 10, favourite_type: "REFORMER FLOW", favourite_type_count: 8, flames: 33,
    coach_1: "Ben", coach_1_id: "c2", coach_1_classes: 5, coach_2: "Ana", coach_2_id: "c1", coach_2_classes: 3,
    coach_3: "Cy", coach_3_id: "c3", coach_3_classes: 1,
    most_active_weekday: "Friday", most_active_dow: 5, most_active_hour: 11,
    persona: "The Morning Mover", persona_band: 2, longest_weekly_streak: 7, streak_alive: true,
    top_percent: 1, founding_badge: true,
    spot_occurrence_id: "o1", spot_date: "2027-01-08", spot_time: "11:00", spot_type: "REFORMER POWER", spot_coach: "Ben", spot_spaces_left: 6,
    paid_plan_name: "10-Class Pack", paid_plan_ends: "2027-01-10",
  },
};
const SHORT = {
  kind: "member", season: SEASON, version: "short", totals: { eligible_members: 40 },
  figures: {
    first_name: "Solo", last_name: "Two", classes: 1, minutes: 50,
    first_class_date: "2026-12-01", first_class_time: "18:00", first_class_type: "REFORMER SCULPT", first_class_coach: "Ana",
    day_one_number: 31, favourite_type: "REFORMER SCULPT", favourite_type_count: 1, flames: 3,
    coach_1: "Ana", coach_1_id: "c1", coach_1_classes: 1, coach_2: null, coach_3: null,
    most_active_weekday: "Tuesday", most_active_hour: 18, persona: "The After-Work Stretcher",
    longest_weekly_streak: 1, streak_alive: false, top_percent: null, founding_badge: false,
    spot_occurrence_id: "o2", spot_date: "2027-01-05", spot_time: "18:00",
  },
};
// Build 3. What my_wrapped_selling returns: the goal mapping, the offer, bring a friend.
const SELLING = {
  goal: [
    { per_week: 1, total: 52, plan_id: "p10", plan_name: "10-Class Pack" },
    { per_week: 2, total: 104, plan_id: "pm", plan_name: "8 Classes Monthly" },
    { per_week: 3, total: 156, plan_id: null, plan_name: null },
  ],
  offer: { pct: 15, plans: ["5-Class Pack", "10-Class Pack"], plan_ids: ["p5", "p10"], started: true, live: true,
           used: false, expires_at: "2027-01-04T03:00:00+00:00" },
  friend: false, now: "2027-01-01T03:00:00+00:00",
};
const NO_PLAN = { paid_plan_name: null, paid_plan_ends: null };
const COACHES = { c1: { face: "https://example.com/ana.jpg" }, c2: { face: null }, c3: {} };
const kinds = (v) => v.slides.map((s) => s.kind);
const build = (card, extra = {}) => buildWrappedSlides({ card, studioName: "Reform Collective", types: TYPES, coaches: COACHES, ...extra });
const withFigures = (card, f) => ({ ...card, figures: { ...card.figures, ...f } });

test("the full version: every slide of the sample up to the thank-you, then the outro and the summary", () => {
  const v = build(FULL);
  assert.equal(v.version, "full");
  // Build 3: the usual spot and the ending sit between the thank-you and the outro.
  assert.deepEqual(kinds(v), ["intro", "classes", "minutes", "first", "favourite", "burn", "coaches",
    "topCoach", "persona", "streak", "thanks", "spot", "offerEnd", "outro", "summary"]);
});

test("the short version, for exactly one class: four slides, ending on the way to booking", () => {
  const v = build(SHORT);
  assert.equal(v.version, "short");
  assert.deepEqual(kinds(v), ["intro", "first", "firstCoach", "shortClose"]);
  assert.equal(v.slides[0].line, "You were part of RPC's very first season.");
  assert.equal(v.slides[2].minutes, "50 minutes on the reformer");
  assert.equal(v.slides[2].flames, "3 flames burned");
  assert.equal(v.slides[2].coach.name, "Ana");
  assert.equal(v.slides[3].book, "Book my second class");
});

test("the version follows the class count, never the label on the card", () => {
  assert.equal(build(withFigures(FULL, { classes: 2 })).version, "full");
  assert.equal(build({ ...SHORT, version: "full" }).version, "short");
});

test("no card, a coach card or zero classes: nothing to draw", () => {
  assert.equal(build(null), null);
  assert.equal(build({ kind: "coach", season: SEASON, figures: { classes_taught: 9 } }), null);
  assert.equal(build(withFigures(FULL, { classes: 0 })), null);
  assert.equal(build({ kind: "member", season: SEASON }), null);
});

test("the streak slide is left out under 2 weeks", () => {
  assert.ok(!kinds(build(withFigures(FULL, { longest_weekly_streak: 1 }))).includes("streak"));
  assert.ok(!kinds(build(withFigures(FULL, { longest_weekly_streak: null }))).includes("streak"));
  assert.ok(kinds(build(withFigures(FULL, { longest_weekly_streak: 2 }))).includes("streak"));
  // The summary still shows the streak, in the singular.
  const sum = build(withFigures(FULL, { longest_weekly_streak: 1 })).slides.at(-1);
  assert.equal(sum.cells.find((c) => c.label === "best streak").value, "1 wk");
});

test("the streak line says whether it is still alive", () => {
  const streak = (f) => build(withFigures(FULL, f)).slides.find((s) => s.kind === "streak");
  assert.equal(streak({ streak_alive: true }).line, "And it is still alive. Keep it going in January.");
  assert.equal(streak({ streak_alive: false }).line, "Your best run of the season.");
});

test("fewer than 3 coaches: the podium shows the coaches there are", () => {
  const two = build(withFigures(FULL, { coach_3: null, coach_3_id: null, coach_3_classes: null }));
  const podium2 = two.slides.find((s) => s.kind === "coaches");
  assert.deepEqual(podium2.coaches.map((c) => [c.name, c.rank]), [["Ben", 1], ["Ana", 2]]);
  assert.equal(podium2.lead, "Your top coaches");
  const one = build(withFigures(FULL, { coach_2: null, coach_2_id: null, coach_3: null, coach_3_id: null }));
  const podium1 = one.slides.find((s) => s.kind === "coaches");
  assert.deepEqual(podium1.coaches.map((c) => c.name), ["Ben"]);
  assert.equal(podium1.lead, "Your top coach");
  assert.ok(kinds(one).includes("topCoach"));
});

test("no coach on any class: both coach slides are left out", () => {
  const none = build(withFigures(FULL, { coach_1: null, coach_1_id: null, coach_2: null, coach_3: null }));
  assert.ok(!kinds(none).includes("coaches"));
  assert.ok(!kinds(none).includes("topCoach"));
  assert.equal(none.slides.at(-1).coach, null);
  const short = build(withFigures(SHORT, { coach_1: null, coach_1_id: null }));
  assert.deepEqual(kinds(short), ["intro", "first", "firstCoach", "shortClose"]);
  assert.equal(short.slides[2].coach, null);
  assert.equal(short.slides[2].eyebrow, null);
});

test("Top X% shows only when the card carries it", () => {
  const cls = (f) => build(withFigures(FULL, f)).slides.find((s) => s.kind === "classes");
  assert.equal(cls({ top_percent: 12 }).topPercent, 12);
  assert.equal(cls({ top_percent: null }).topPercent, null);
  assert.equal(cls({ top_percent: null }).noTop, "Every one of them counted.");
  assert.equal(cls({}).topTail, "of RPC members");
});

test("the Founding badge shows only for a badge holder", () => {
  const first = (f) => build(withFigures(FULL, f)).slides.find((s) => s.kind === "first");
  assert.equal(first({ founding_badge: true }).founding, "✦ FOUNDING MEMBER ✦");
  assert.equal(first({ founding_badge: false }).founding, null);
  assert.equal(first({}).dayOneLine, "The 10th person to ever train at RPC");
  assert.equal(first({}).line, "Reformer Flow · with Ana");
  assert.equal(first({}).date, "9 Nov");
});

test("burn rates and class names come from the studio's class types", () => {
  const v = build(FULL);
  const fav = v.slides.find((s) => s.kind === "favourite");
  assert.deepEqual([fav.label, fav.name, fav.burn, fav.count], ["REFORMER", "Flow", 2, 8]);
  assert.equal(fav.line, "of your 13 classes were Flow.");
  assert.equal(fav.typeLine, "Smooth, steady, and stronger than it looks.");
  const burn = v.slides.find((s) => s.kind === "burn");
  assert.equal(burn.flames, 33);
  assert.equal(burn.legend, "Flow 2 · Sculpt 3 · Burn 4 · Power 5 per class");
  // A studio with no burn rates set shows no per-class line and no flames beside the type.
  const bare = build(FULL, { types: [] });
  assert.equal(bare.slides.find((s) => s.kind === "burn").legend, null);
  assert.equal(bare.slides.find((s) => s.kind === "favourite").burn, 0);
});

test("coach photos: the face from the existing photo, a poster only when one exists", () => {
  const v = build(FULL, { coaches: { c2: { face: "https://example.com/ben.jpg", poster: "https://example.com/ben-poster.jpg", silver: true } } });
  const top = v.slides.find((s) => s.kind === "topCoach");
  assert.equal(top.coach.poster, "https://example.com/ben-poster.jpg");
  assert.equal(top.bg, "sil");
  const plain = build(FULL).slides.find((s) => s.kind === "topCoach");
  assert.equal(plain.coach.poster, null);
  assert.equal(plain.coach.face, null);
  assert.equal(plain.bg, "bub");
  assert.equal(plain.together, "classes together");
  assert.equal(build(FULL).slides.find((s) => s.kind === "coaches").coaches[1].face, "https://example.com/ana.jpg");
});

test("persona, summary and the season's own words", () => {
  const v = build(FULL);
  const p = v.slides.find((s) => s.kind === "persona");
  assert.deepEqual([p.persona, p.emoji, p.regular, p.day, p.time], ["The Morning Mover", "☀️", "11AM REGULAR", "Friday", "11 AM"]);
  assert.equal(p.eyebrow, "SO, WHAT'S YOUR RPC PERSONA?");
  const intro = v.slides[0];
  assert.deepEqual([intro.eyebrow, intro.ribbonTop, intro.name], ["RPC WRAPPED", "SEASON ONE 2026", "Maxi"]);
  assert.equal(v.slides[1].eyebrow, "SEASON ONE · SINCE 9 NOV 2026");
  const sum = v.slides.at(-1);
  assert.equal(sum.eyebrow, "RPC WRAPPED · SEASON ONE");
  assert.deepEqual(sum.cells.map((c) => c.value), ["13", "650", "Flow", "33 🔥", "7 wks"]);
  assert.equal(sum.foot, "The Morning Mover ☀️ · Day One #10");
  assert.equal(sum.book, "Book a class");
  assert.equal(v.slides.find((s) => s.kind === "outro").line, "Here's to an even stronger 2027.");
});

test("the selling slides and the last slide wait for a tap; the rest move on by themselves", () => {
  const waits = ["spot", "goal", "offerEnd", "bookEnd", "summary", "shortClose"];
  for (const v of [build(FULL, { selling: SELLING }), build(SHORT, { selling: SELLING })]) {
    for (const s of v.slides) assert.equal(s.hold === true, waits.includes(s.kind), s.kind);
    assert.equal(v.slides[v.slides.length - 1].hold, true);
  }
});

test("Share arrived in build 5: the slides carry no Share wording, the player has the control", () => {
  for (const v of [build(FULL, { selling: SELLING }), build(SHORT, { selling: SELLING })]) {
    // The button wording lives in the copy file, never on a slide.
    assert.ok(!/share/i.test(JSON.stringify(v.slides)));
    assert.equal(v.shareSummary.kind, "summary", "each version has a summary card to share");
  }
  const player = readFileSync(new URL("../components/wrapped/wrapped-player.tsx", import.meta.url), "utf8");
  assert.match(player, /data-testid="wrapped-share"/);
  assert.match(player, /data-testid="wrapped-share-now"/);
});

test("wording lives in one place: the player and the pages type no slide wording of their own", () => {
  const player = readFileSync(new URL("../components/wrapped/wrapped-player.tsx", import.meta.url), "utf8");
  for (const line of ["classes completed", "Book a class", "WHERE IT ALL BEGAN", "Look at you go", "flames burned", "DAY ONE"]) {
    assert.ok(!player.includes(line), `the player types "${line}"`);
    assert.ok(JSON.stringify(WRAPPED_COPY).includes(line));
  }
});

test("the Home line and card are worded from the season, and only for a member card", () => {
  const w = wrappedHomeWords(FULL);
  // Build 6c: one sentence, the year from the season, the brand from its name.
  assert.equal(w.banner, "Your 2026 Wrapped with RPC is here 🎀");
  assert.equal(w.cardTitle, w.banner);
  assert.equal(wrappedHomeWords({ ...FULL, title: "Your 2031 Wrapped with Test is here 🎀" }).banner, "Your 2031 Wrapped with Test is here 🎀");
  assert.equal(wrappedTitle({ season: { name: "Year in Review", ends_on: "2027-01-03" } }, "Reform Collective"),
    "Your 2027 Wrapped with Reform Collective is here 🎀");
  assert.equal(w.cardButton, "Open my Wrapped");
  // Draft, paused, not eligible, a staff login: my_wrapped returns null, so nothing is drawn.
  assert.equal(wrappedHomeWords(null), null);
  assert.equal(wrappedHomeWords(undefined), null);
  assert.equal(wrappedHomeWords({ kind: "coach", season: SEASON }), null);
});

test("Home asks the cheap check (my_wrapped_home), never the full card, and draws only from its answer", () => {
  const home = readFileSync(new URL("../app/member/page.tsx", import.meta.url), "utf8");
  assert.ok(home.includes('supabase.rpc("my_wrapped_home", { p_studio_id: ctx.studioId })'));
  assert.ok(!home.includes('rpc("my_wrapped",'), "Home runs the whole-studio calculation");
  assert.ok(home.includes("const wrapped = wrappedHomeWords("));
  assert.equal(home.match(/\{wrapped && \(/g).length, 2);
  const page = readFileSync(new URL("../app/member/wrapped/page.tsx", import.meta.url), "utf8");
  assert.ok(page.includes('supabase.rpc("my_wrapped"'));
  assert.ok(page.includes('if (!view) redirect("/")'));
  assert.ok(!page.includes("wrapped_preview"));
});

test("the staff preview reads only through the two guarded functions", () => {
  const list = readFileSync(new URL("../app/staff/wrapped/page.tsx", import.meta.url), "utf8");
  const one = readFileSync(new URL("../app/staff/wrapped/[member]/page.tsx", import.meta.url), "utf8");
  assert.ok(list.includes('supabase.rpc("wrapped_eligible_members"'));
  assert.ok(one.includes('supabase.rpc("wrapped_preview"'));
  for (const src of [list, one]) assert.ok(src.includes("if (!isManagerUp(ctx.role))"));
});

test("the small helpers", () => {
  assert.deepEqual(seasonWords("RPC Wrapped: Season One", "Reform Collective"), { brand: "RPC", season: "Season One" });
  assert.deepEqual(seasonWords("Wrapped 2027", "Calm Yoga"), { brand: "Calm Yoga", season: "2027" });
  assert.deepEqual(seasonWords("Year in review", "Calm Yoga"), { brand: "Calm Yoga", season: "Year in review" });
  assert.deepEqual(typeParts("REFORMER FLOW"), { label: "REFORMER", name: "Flow", full: "Reformer Flow", key: "flow" });
  assert.deepEqual(typeParts("Yoga"), { label: "", name: "Yoga", full: "Yoga", key: "yoga" });
  assert.equal(shortDate("2026-11-09"), "9 Nov");
  assert.equal(shortDate(null), "");
  assert.deepEqual([hour12("11:00"), hour12("18:30"), hour12(0), hour12(12), hour12(null)], ["11 AM", "6:30 PM", "12 AM", "12 PM", ""]);
  assert.deepEqual([1, 2, 3, 4, 11, 12, 13, 21, 22, 101, 113].map(ordinal),
    ["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "101st", "113th"]);
  assert.equal(fill("{a} and {missing}.", { a: "x" }), "x and .");
});

// ---- Build 3: the selling slides ------------------------------------------------

test("which ending: 1 class comeback, no paid plan start, ending within 14 days renew, otherwise book", () => {
  assert.equal(wrappedEnding(SHORT), "comeback");
  assert.equal(wrappedEnding(withFigures(FULL, NO_PLAN)), "start");
  assert.equal(wrappedEnding(withFigures(FULL, { paid_plan_ends: "2026-12-20" })), "renew");
  assert.equal(wrappedEnding(withFigures(FULL, { paid_plan_ends: "2027-01-14" })), "renew"); // the 14th day
  assert.equal(wrappedEnding(withFigures(FULL, { paid_plan_ends: "2027-01-15" })), "book");
  assert.equal(wrappedEnding(withFigures(FULL, { paid_plan_ends: null })), "book");           // unlimited, no end
  assert.equal(wrappedEnding(withFigures(SHORT, { paid_plan_name: "10-Class Pack" })), "comeback");
});

test("order: thank-you, usual spot, goal, the ending, then the outro and the summary", () => {
  const v = build(withFigures(FULL, NO_PLAN), { selling: SELLING });
  assert.deepEqual(kinds(v).slice(-6), ["thanks", "spot", "goal", "offerEnd", "outro", "summary"]);
});

test("usual spot: the real class, coach, spaces and one tap into its class page", () => {
  const v = build(FULL, { selling: SELLING, spotFace: "https://example.com/ben.jpg" });
  const s = v.slides.find((x) => x.kind === "spot");
  assert.equal(s.eyebrow, "YOUR USUAL SPOT IS OPEN");
  assert.equal(s.spot.when, "Fri 8 Jan · 11 AM");
  assert.equal(s.spot.classLine, "Reformer Power with Ben");
  assert.equal(s.spot.coach.face, "https://example.com/ben.jpg");
  assert.equal(s.spot.spaces, "6 spots left");
  assert.equal(s.line, "Your Friday 11 AM is waiting.");
  assert.equal(s.href, "/class/o1");
  const one = build(withFigures(FULL, { spot_spaces_left: 1 }), { selling: SELLING }).slides.find((x) => x.kind === "spot");
  assert.equal(one.spot.spaces, "1 spot left");
  const near = build(withFigures(FULL, { spot_exact: false }), { selling: SELLING }).slides.find((x) => x.kind === "spot");
  assert.equal(near.line, "The closest class to your Friday 11 AM.");
});

test("usual spot is left out when the member has no such class", () => {
  const v = build(withFigures(FULL, { spot_occurrence_id: null, spot_date: null }), { selling: SELLING });
  assert.ok(!kinds(v).includes("spot"));
  assert.ok(kinds(v).includes("goal"));
});

test("goal: 1, 2 or 3 a week, the yearly total, and a plan button only for a plan a member can buy", () => {
  const g = build(FULL, { selling: SELLING }).slides.find((x) => x.kind === "goal");
  assert.equal(g.eyebrow, "YOUR 2027 GOAL");
  assert.deepEqual(g.options.map((o) => o.label), ["1× a week", "2× a week", "3× a week"]);
  assert.deepEqual(g.options.map((o) => o.total), [52, 104, 156]);
  assert.deepEqual(g.options.map((o) => o.planName), ["10-Class Pack", "8 Classes Monthly", null]);
  // Build 6c: the button opens the plans page at that plan, or the list when there is none to buy.
  assert.deepEqual(g.options.map((o) => o.href), ["/account/plan#plan-p10", "/account/plan#plan-pm", "/account/plan"]);
  assert.deepEqual(g.options.map((o) => o.button), ["See this plan", "See this plan", "See plans"]);
  assert.equal(g.options[g.selected].perWeek, 2);
});

test("goal is left out when there is no selling data (and nothing breaks)", () => {
  assert.ok(!kinds(build(FULL)).includes("goal"));
  assert.ok(!kinds(build(FULL, { selling: { goal: [], offer: null } })).includes("goal"));
});

test("no active paid plan: start with a pack, with the offer ticket and its real end", () => {
  const e = build(withFigures(FULL, NO_PLAN), { selling: SELLING }).slides.find((x) => x.kind === "offerEnd");
  assert.equal(e.mode, "start");
  assert.equal(e.lead, "Start 2027 with a pack");
  assert.equal(e.ticket.off, "15% off");
  assert.equal(e.ticket.plans, "5-Class Pack and 10-Class Pack");
  assert.equal(e.ticket.expiresAt, "2027-01-04T03:00:00+00:00");
  assert.equal(e.ticket.serverNow, "2027-01-01T03:00:00+00:00");
  assert.equal(e.ticket.sampleSeconds, null);
  assert.equal(e.button, "Claim my 15%");
  assert.equal(e.href, "/account/plan");
});

test("a plan ending within 14 days of the season end: renew, with the offer", () => {
  const e = build(FULL, { selling: SELLING }).slides.find((x) => x.kind === "offerEnd");
  assert.equal(e.mode, "renew");
  assert.equal(e.lead, "Your 10-Class Pack ends 10 Jan");
  assert.equal(e.line, "Keep your season going.");
  assert.ok(e.ticket);
});

test("an active paid plan: book next month, and bring a friend only when the plan really includes one", () => {
  const card = withFigures(FULL, { paid_plan_ends: "2027-03-01" });
  const without = build(card, { selling: SELLING }).slides.find((x) => x.kind === "bookEnd");
  assert.equal(without.eyebrow, "YOU HAVE A 10-CLASS PACK");
  assert.deepEqual(without.lead, ["Book your January", "before it fills"]);
  assert.equal(without.book, "Book January");
  assert.equal(without.href, "/book");
  assert.ok(!/friend/i.test(without.line));
  const withFriend = build(card, { selling: { ...SELLING, friend: true } }).slides.find((x) => x.kind === "bookEnd");
  assert.ok(/bring a friend/.test(withFriend.line));
  assert.ok(!kinds(build(card, { selling: SELLING })).includes("offerEnd"));
});

test("comeback: the short version's last slide carries the usual spot and the offer", () => {
  const v = build(withFigures(SHORT, { spot_type: "REFORMER FLOW", spot_coach: "Ana", spot_spaces_left: 2 }), { selling: SELLING });
  assert.deepEqual(kinds(v), ["intro", "first", "firstCoach", "shortClose"]);
  const c = v.slides[3];
  assert.equal(c.spot.when, "Tue 5 Jan · 6 PM");
  assert.equal(c.ticket.off, "15% off");
  assert.equal(c.href, "/class/o2");
  const noSpot = build(withFigures(SHORT, { spot_occurrence_id: null }), { selling: SELLING }).slides[3];
  assert.equal(noSpot.spot, null);
  assert.equal(noSpot.href, "/book");
});

test("the ticket shows only while the offer is live: not when used, ended, or not set", () => {
  const card = withFigures(FULL, NO_PLAN);
  for (const offer of [null, { ...SELLING.offer, used: true, live: false }, { ...SELLING.offer, live: false }]) {
    const e = build(card, { selling: { ...SELLING, offer } }).slides.find((x) => x.kind === "offerEnd");
    assert.equal(e.ticket, null);
    assert.equal(e.button, "See plans");
    assert.ok(!JSON.stringify(e).includes("15%"));
  }
});

test("the staff preview's ticket is a sample countdown with no stored end", () => {
  const sample = { pct: 15, plans: ["5-Class Pack", "10-Class Pack"], plan_ids: ["p5", "p10"], hours: 72, sample: true, started: false, live: true };
  const e = build(withFigures(FULL, NO_PLAN), { selling: { ...SELLING, offer: sample } }).slides.find((x) => x.kind === "offerEnd");
  assert.equal(e.ticket.sampleSeconds, 72 * 3600);
  assert.equal(e.ticket.expiresAt, null);
});

test("an offer not yet started (before the first open) shows the ticket with no end until the open returns one", () => {
  const pending = { pct: 15, plans: ["5-Class Pack"], plan_ids: ["p5"], hours: 72, started: false, live: true };
  const e = build(withFigures(FULL, NO_PLAN), { selling: { ...SELLING, offer: pending } }).slides.find((x) => x.kind === "offerEnd");
  assert.equal(e.ticket.expiresAt, null);
  assert.equal(e.ticket.sampleSeconds, null);
  assert.equal(e.ticket.plans, "5-Class Pack");
});

test("dates in the selling slides are plain calendar dates", () => {
  assert.equal(dayDate("2027-01-04"), "Mon 4 Jan");
  assert.equal(dayDate(""), "");
  assert.equal(monthAfter("2026-12-31"), "January");
  assert.equal(monthAfter("2027-06-30"), "July");
});

// ---- Build 3: which offer code goes on a plan (the database's answer, read) ------

const FIRST = { code: "FIRST-A", plan_ids: ["pi", "p10", "pm"], offer_line: "10% off class packs", ends_label: "Mon 4 Jan at 3:00 PM" };
const WRAP = { code: "WRAP-B", plan_ids: ["p5", "p10"], offer_line: "15% off the 5-Class Pack", source: "wrapped" };
const BOTH = { ...FIRST, plan_ids: ["p10", "p5", "pi", "pm"], plan_codes: { p5: "WRAP-B", p10: "WRAP-B", pi: "FIRST-A", pm: "FIRST-A" }, more: [WRAP] };

test("a first class offer alone is read exactly as before", () => {
  assert.equal(offerCodeFor(FIRST, "p10"), "FIRST-A");
  assert.equal(offerCodeFor(FIRST, "p5"), null);
  assert.equal(offerCodeFor(null, "p5"), null);
  assert.equal(isWrappedCode(FIRST, "FIRST-A"), false);
  assert.deepEqual(offersIn(FIRST).map((o) => o.code), ["FIRST-A"]);
});

test("a Wrapped offer alone covers its own plans", () => {
  assert.equal(offerCodeFor(WRAP, "p5"), "WRAP-B");
  assert.equal(offerCodeFor(WRAP, "pm"), null);
  assert.equal(isWrappedCode(WRAP, "WRAP-B"), true);
});

test("both live: each plan takes the code the database chose for it", () => {
  assert.equal(offerCodeFor(BOTH, "p5"), "WRAP-B");
  assert.equal(offerCodeFor(BOTH, "p10"), "WRAP-B");
  assert.equal(offerCodeFor(BOTH, "pm"), "FIRST-A");
  assert.equal(offerCodeFor(BOTH, "other"), null);
  assert.deepEqual(offersIn(BOTH).map((o) => o.code), ["FIRST-A", "WRAP-B"]);
  assert.equal(isWrappedCode(BOTH, "WRAP-B"), true);
  assert.equal(isWrappedCode(BOTH, "FIRST-A"), false);
  assert.equal(isOfferCode(BOTH, "FIRST-A"), true);
  assert.equal(isOfferCode(BOTH, "TYPED"), false);
});

test("a typed code against the offer: the lower price stays, a tie keeps the offer", () => {
  const p = (priceCents, applied = true) => ({ ok: true, applied, priceCents });
  assert.equal(betterOfTwo(p(403800), p(427500)), "offer");
  assert.equal(betterOfTwo(p(403800), p(356300)), "typed");
  assert.equal(betterOfTwo(p(403800), p(403800)), "offer");
  assert.equal(betterOfTwo(p(403800), { ok: false, applied: false, priceCents: null }), "offer");
  assert.equal(betterOfTwo(p(403800, false), p(356300)), "typed");   // a sale already beat the offer
  assert.equal(betterOfTwo(null, null), "none");
});

// ---------------------------------------------------------------- build 4
test("build 4: a plan that renews by itself is never given the renew ending", () => {
  const soon = withFigures(FULL, { paid_plan_name: "8 Classes Monthly", paid_plan_ends: "2027-01-05" });
  // by hand, ending inside 14 days of the season end: asked to renew (build 3)
  assert.equal(wrappedEnding(soon), "renew");
  assert.equal(wrappedEnding(soon, { plan_renews: false }), "renew");
  // renewing by itself: its date is only the next renewal, so "Book your January"
  assert.equal(wrappedEnding(soon, { plan_renews: true }), "book");
  const v = buildWrappedSlides({ card: soon, types: TYPES, extras: { plan_renews: true } });
  const kinds = v.slides.map((s) => s.kind);
  assert.ok(kinds.includes("bookEnd"), "the book ending is shown");
  assert.ok(!kinds.includes("offerEnd"), "no renew slide");
  const end = v.slides.find((s) => s.kind === "bookEnd");
  assert.deepEqual(end.lead, ["Book your January", "before it fills"]);
  // it never overrides the other two endings
  assert.equal(wrappedEnding(withFigures(FULL, { paid_plan_name: null }), { plan_renews: true }), "start");
  assert.equal(wrappedEnding(SHORT, { plan_renews: true }), "comeback");
});

test("build 4: the studio's own thank-you text and signed name replace the default, tokens still filled", () => {
  const plain = buildWrappedSlides({ card: FULL, types: TYPES }).slides.find((s) => s.kind === "thanks");
  assert.equal(plain.body, fill(WRAPPED_COPY.thanks.body, { brand: "RPC" }));
  const own = buildWrappedSlides({
    card: FULL, types: TYPES, extras: { thanks_body: "  Thank you from all of us at {brand}.  ", thanks_from: "Dee, {brand} Studio" },
  }).slides.find((s) => s.kind === "thanks");
  assert.equal(own.body, "Thank you from all of us at RPC.");
  assert.equal(own.from, "Dee, RPC Studio");
  assert.equal(own.signoff, WRAPPED_COPY.thanks.signoff);
  // an empty setting keeps the default
  const empty = buildWrappedSlides({ card: FULL, types: TYPES, extras: { thanks_body: "   ", thanks_from: null } })
    .slides.find((s) => s.kind === "thanks");
  assert.equal(empty.body, plain.body);
  assert.equal(empty.from, plain.from);
});

test("build 4: the #1 coach slide uses the poster in the chosen style, else the face card", () => {
  const faces = { c2: { face: "https://example.com/ben.jpg" }, c1: { face: "https://example.com/ana.jpg" } };
  const none = buildWrappedSlides({ card: FULL, types: TYPES, coaches: faces }).slides.find((s) => s.kind === "topCoach");
  assert.equal(none.coach.poster, null);
  assert.equal(none.coach.face, "https://example.com/ben.jpg");
  assert.equal(none.bg, "bub");
  const pink = buildWrappedSlides({
    card: FULL, types: TYPES, coaches: faces, extras: { coaches: { c2: { poster: "https://example.com/ben-poster.jpg", silver: false } } },
  }).slides.find((s) => s.kind === "topCoach");
  assert.equal(pink.coach.poster, "https://example.com/ben-poster.jpg");
  assert.equal(pink.coach.silver, false);
  assert.equal(pink.bg, "bub");
  const silver = buildWrappedSlides({
    card: FULL, types: TYPES, coaches: faces, extras: { coaches: { c2: { poster: "https://example.com/ben-poster.jpg", silver: true } } },
  }).slides.find((s) => s.kind === "topCoach");
  assert.equal(silver.coach.silver, true);
  assert.equal(silver.bg, "sil");
  // a poster for another coach changes nothing on the #1 slide
  const other = buildWrappedSlides({
    card: FULL, types: TYPES, coaches: faces, extras: { coaches: { c1: { poster: "https://example.com/ana-poster.jpg", silver: true } } },
  }).slides.find((s) => s.kind === "topCoach");
  assert.equal(other.coach.poster, null);
  assert.equal(other.bg, "bub");
});

test("build 4: the short version's first-coach slide uses the poster and style too", () => {
  const plain = buildWrappedSlides({ card: SHORT, types: TYPES, coaches: { c1: { face: "https://example.com/ana.jpg" } } })
    .slides.find((s) => s.kind === "firstCoach");
  assert.equal(plain.coach.poster, null);
  assert.equal(plain.bg, "bub");
  const withPoster = buildWrappedSlides({
    card: SHORT, types: TYPES, coaches: { c1: { face: "https://example.com/ana.jpg" } },
    extras: { coaches: { c1: { poster: "https://example.com/ana-poster.jpg", silver: true } } },
  }).slides.find((s) => s.kind === "firstCoach");
  assert.equal(withPoster.coach.poster, "https://example.com/ana-poster.jpg");
  assert.equal(withPoster.coach.silver, true);
  assert.equal(withPoster.bg, "sil");
});

// ---- Build 6c ---------------------------------------------------------------
test("build 6c: Best fit shows the plan name without trailing bracket text", () => {
  assert.equal(shortPlanName("Founding Unlimited (Limited to the first 20 founding members only)"), "Founding Unlimited");
  assert.equal(shortPlanName("10-Class Pack"), "10-Class Pack");
  assert.equal(shortPlanName("Pack (A) (B)"), "Pack");
  assert.equal(shortPlanName("(Only brackets)"), "(Only brackets)");
  assert.equal(shortPlanName("Duo (2 pax) Pack"), "Duo (2 pax) Pack");
  assert.equal(shortPlanName(null), null);
  const selling = { ...SELLING, goal: [{ per_week: 2, total: 104, plan_id: "fu", plan_name: "Founding Unlimited (Limited to the first 20 founding members only)" }] };
  const g = build(FULL, { selling }).slides.find((x) => x.kind === "goal");
  assert.equal(g.options[0].planName, "Founding Unlimited");
  assert.equal(g.options[0].href, "/account/plan#plan-fu");
});

test("build 6c: the ticket says what the database says the offer covers", () => {
  const selling = { ...SELLING, offer: { ...SELLING.offer, covers: "the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly" } };
  const e = build(withFigures(FULL, NO_PLAN), { selling }).slides.find((x) => x.kind === "offerEnd");
  assert.equal(e.ticket.off, "15% off");
  assert.equal(e.ticket.plans, "the 5-Class Pack and 10-Class Pack, and your first month of 8 Classes Monthly");
  // no offer in the answer (nothing can be bought online): no ticket anywhere
  const none = build(withFigures(FULL, NO_PLAN), { selling: { ...SELLING, offer: null } });
  assert.ok(none.slides.every((x) => !x.ticket));
});

test("build 6c: the line under an applied Wrapped code says first month for a plan that renews", () => {
  const offer = { source: "wrapped", code: "WRAP-AAAA", pct: 15, plan_ids: ["p10", "pm"] };
  assert.equal(wrappedOfferNote(offer, "WRAP-AAAA", { name: "8 Classes Monthly", type: "recurring", billing_interval: "month", billing_interval_count: 1 }),
    "Your Wrapped offer: 15% off your first month of 8 Classes Monthly. After that it renews at the usual price.");
  assert.equal(wrappedOfferNote(offer, "WRAP-AAAA", { name: "Quarterly", type: "recurring", billing_interval: "month", billing_interval_count: 3 }),
    "Your Wrapped offer: 15% off your first payment of Quarterly. After that it renews at the usual price.");
  assert.equal(wrappedOfferNote(offer, "WRAP-AAAA", { name: "10-Class Pack", type: "class_pack" }), "Your Wrapped offer: 15% off the 10-Class Pack.");
  // any other code, a first class offer, no offer: no line
  assert.equal(wrappedOfferNote(offer, "OTHER", { name: "10-Class Pack", type: "class_pack" }), null);
  assert.equal(wrappedOfferNote({ source: "first_class", code: "FC-1", pct: 20 }, "FC-1", { name: "10-Class Pack", type: "class_pack" }), null);
  assert.equal(wrappedOfferNote(null, null, { name: "10-Class Pack", type: "class_pack" }), null);
});

test("build 6c: the banner wraps and is never cut off; plan cards can be opened by id; staff see the warning", () => {
  const banner = readFileSync(new URL("../components/member/wrapped-banner.tsx", import.meta.url), "utf8");
  assert.ok(!/truncate/.test(banner.replace(/\/\*[\s\S]*?\*\//g, "")));
  const plans = readFileSync(new URL("../app/member/account/plan/page.tsx", import.meta.url), "utf8");
  assert.match(plans, /id=\{`plan-\$\{p\.id\}`\}/);
  const staff = readFileSync(new URL("../app/staff/wrapped/settings-forms.tsx", import.meta.url), "utf8");
  assert.match(staff, /Cannot be bought online now, so it is left out of the offer\./);
  for (const f of ["../lib/wrapped-copy.mjs", "../lib/offer-code.mjs"]) {
    assert.ok(!readFileSync(new URL(f, import.meta.url), "utf8").split("\n").some((l) => /"[^"]*\u2014[^"]*"/.test(l)), f);
  }
});
