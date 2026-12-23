import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  buildWrappedSlides, wrappedHomeWords, seasonWords, typeParts, shortDate, hour12, ordinal,
} from "../lib/wrapped-slides.mjs";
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
const COACHES = { c1: { face: "https://example.com/ana.jpg" }, c2: { face: null }, c3: {} };
const kinds = (v) => v.slides.map((s) => s.kind);
const build = (card, extra = {}) => buildWrappedSlides({ card, studioName: "Reform Collective", types: TYPES, coaches: COACHES, ...extra });
const withFigures = (card, f) => ({ ...card, figures: { ...card.figures, ...f } });

test("the full version: every slide of the sample up to the thank-you, then the outro and the summary", () => {
  const v = build(FULL);
  assert.equal(v.version, "full");
  assert.deepEqual(kinds(v), ["intro", "classes", "minutes", "first", "favourite", "burn", "coaches",
    "topCoach", "persona", "streak", "thanks", "outro", "summary"]);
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

test("only the last slide waits; the rest move on by themselves", () => {
  for (const v of [build(FULL), build(SHORT)]) {
    assert.deepEqual(v.slides.map((s) => s.hold === true), v.slides.map((_, k) => k === v.slides.length - 1));
  }
});

test("build 2 has no selling slide and no Share: nothing for the usual spot, the goal, the offer or sharing", () => {
  for (const v of [build(FULL), build(SHORT)]) {
    const all = JSON.stringify(v);
    for (const word of ["Share", "15%", "goal", "Claim", "spot", "Save your reformer", "See this plan", "2027-01-08", "10-Class Pack"]) {
      assert.ok(!all.includes(word), `the slides mention "${word}"`);
    }
    for (const s of v.slides) assert.ok(!["spot", "goal", "offer", "pack", "share"].includes(s.kind));
  }
  const player = readFileSync(new URL("../components/wrapped/wrapped-player.tsx", import.meta.url), "utf8");
  assert.ok(!/share/i.test(player), "the player has a Share control");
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
  assert.equal(w.banner, "Your RPC Wrapped: Season One is here");
  assert.equal(w.cardTitle, "RPC Wrapped: Season One");
  assert.equal(w.cardButton, "Open my Wrapped");
  // Draft, paused, not eligible, a staff login: my_wrapped returns null, so nothing is drawn.
  assert.equal(wrappedHomeWords(null), null);
  assert.equal(wrappedHomeWords(undefined), null);
  assert.equal(wrappedHomeWords({ kind: "coach", season: SEASON }), null);
});

test("Home asks my_wrapped and draws the line and the card only from its answer", () => {
  const home = readFileSync(new URL("../app/member/page.tsx", import.meta.url), "utf8");
  assert.ok(home.includes('supabase.rpc("my_wrapped", { p_studio_id: ctx.studioId })'));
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
