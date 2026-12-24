import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  buildCoachWrappedSlides, COACH_GOALS, COACH_GOAL_STEP, stepCoachGoal, coachWrappedHomeWords,
} from "../lib/wrapped-coach-slides.mjs";
import { wrappedHomeWords } from "../lib/wrapped-slides.mjs";
import { WRAPPED_COPY } from "../lib/wrapped-copy.mjs";
import { SHARE_AS_SUMMARY, shareSlideFor, coachShareFooter } from "../lib/wrapped-share.mjs";

// Decision 152, build 6. Made-up people only: no real coach or member appears in a test.
const SEASON = { id: "s1", name: "RPC Wrapped: Season One", starts_on: "2026-11-09", ends_on: "2026-12-31", status: "draft" };
const TYPES = [{ name: "REFORMER POWER", burn_rate: 5 }, { name: "REFORMER FLOW", burn_rate: 2 }];
// The regulars' names are planted: they must never reach a shared image.
const MANY = {
  kind: "coach", season: SEASON,
  figures: {
    instructor_id: "c1", coach: "Ana Made", classes_taught: 26, covers_taken: 2, unique_members: 19, checkins_total: 52,
    minutes_taught: 1300, first_class_date: "2026-11-09", first_class_time: "07:00", first_class_type: "REFORMER FLOW",
    signature_type: "REFORMER FLOW", signature_type_count: 20, flames_lit: 104,
    biggest_class_date: "2026-11-20", biggest_class_time: "18:00", biggest_class_type: "REFORMER POWER",
    biggest_class_size: 6, biggest_class_capacity: 6, full_houses: 3,
    regular_1: "Zzyzxone Q.", regular_1_classes: 6, regular_2: "Qwertytwo", regular_2_classes: 5,
    regular_3: "Plughthree", regular_3_classes: 5,
    first_timers_welcomed: 4, first_timers_returned: 3, first_timers_bought: 2,
    persona: "The Early Riser", persona_band: 1, busiest_weekday: "Wednesday", busiest_dow: 3, busiest_hour: 7,
    longest_weekly_streak: 6,
    next_occurrence_id: "o1", next_class_date: "2027-01-01", next_class_time: "07:00", next_class_type: "REFORMER FLOW",
    next_class_booked: 2,
  },
};
const FEW = {
  kind: "coach", season: SEASON,
  figures: {
    instructor_id: "c9", coach: "Maximiliana Longname", classes_taught: 1, covers_taken: 0, unique_members: 1, checkins_total: 1,
    minutes_taught: 50, first_class_date: "2026-12-10", first_class_time: "09:00", first_class_type: "REFORMER POWER",
    signature_type: "REFORMER POWER", signature_type_count: 1, flames_lit: 5,
    biggest_class_date: "2026-12-10", biggest_class_time: "09:00", biggest_class_type: "REFORMER POWER",
    biggest_class_size: 1, biggest_class_capacity: 6, full_houses: 0,
    regular_1: null, regular_2: null, regular_3: null,
    first_timers_welcomed: 0, first_timers_returned: 0, first_timers_bought: 0,
    persona: "The Morning Mover", persona_band: 2, busiest_weekday: "Thursday", busiest_dow: 4, busiest_hour: 9,
    longest_weekly_streak: 1, next_occurrence_id: null, next_class_date: null,
  },
};
const EXTRAS = {
  coach: { id: "c1", name: "Ana Made", first_name: "Ana", photo: "https://example.com/ana.jpg", poster: "https://example.com/ana-poster.jpg", silver: false },
  studio_name: "Reform Collective", thanks_from: "Dee, RPC Studio", goal: null, next_capacity: 8,
};
const build = (card, extras = EXTRAS) => buildCoachWrappedSlides({ card, studioName: "Reform Collective", types: TYPES, extras });
const kinds = (deck) => deck.slides.map((s) => s.kind);
const words = (x) => JSON.stringify(x);

test("a coach with many classes gets every slide, in the reference order", () => {
  const deck = build(MANY);
  assert.equal(deck.version, "coach");
  assert.deepEqual(kinds(deck), [
    "intro", "coachNumber", "coachNumber", "minutes", "coachDate", "favourite", "burn", "coachDate",
    "regulars", "coachNumber", "persona", "streak", "thanks", "coachNext", "coachGoal", "coachOutro", "coachSummary",
  ]);
});

test("slides are left out cleanly when their figure is missing", () => {
  const deck = build(FEW, { ...EXTRAS, coach: { id: "c9", name: "Maximiliana Longname", first_name: "Maximiliana" } });
  assert.deepEqual(kinds(deck), [
    "intro", "coachNumber", "coachNumber", "minutes", "coachDate", "favourite", "burn", "coachDate",
    "persona", "thanks", "coachGoal", "coachOutro", "coachSummary",
  ]);
  // no regulars, no first-timers, a streak of 1 and no next class: four slides fewer, and no gap left behind
  assert.ok(!kinds(deck).includes("regulars"));
  assert.ok(!kinds(deck).includes("streak"));
  assert.ok(!kinds(deck).includes("coachNext"));
  assert.ok(!words(deck).includes("undefined") && !words(deck).includes("null class"));
});

test("a streak shows only from 2 weeks", () => {
  const two = build({ ...MANY, figures: { ...MANY.figures, longest_weekly_streak: 2 } });
  const one = build({ ...MANY, figures: { ...MANY.figures, longest_weekly_streak: 1 } });
  assert.ok(kinds(two).includes("streak"));
  assert.ok(!kinds(one).includes("streak"));
});

test("one class and one member are worded in the singular", () => {
  const deck = build(FEW);
  const text = words(deck);
  assert.ok(text.includes("class taught") && !text.includes("1 classes"));
  assert.ok(text.includes("member taught"));
  assert.ok(text.includes("of your 1 class was"));
  const sum = deck.shareSummary;
  assert.ok(sum.cells.some((s) => s.label === "class taught"));
  assert.ok(sum.cells.some((s) => s.label === "member taught"));
});

test("no pay figure, no ranking and no cancelled or empty class reaches a slide", () => {
  for (const card of [MANY, FEW]) {
    const text = words(build(card)).toLowerCase();
    for (const bad of ["₱", "php", "pay", "earn", "salary", "rank", "cancel", "empty", "holding fee"]) {
      assert.ok(!text.includes(bad), `"${bad}" must not appear`);
    }
  }
});

test("the biggest class is shown as reformers filled of its capacity", () => {
  const big = build(MANY).slides.filter((s) => s.kind === "coachDate")[1];
  assert.equal(big.dots.filled, 6);
  assert.equal(big.dots.total, 6);
  assert.equal(big.sticker.value, 6);
  assert.ok(/OF 6 REFORMERS FILLED/i.test(big.sticker.label));
});

test("Pink or Silver follows the coach's own choice", () => {
  const pink = build(MANY).slides;
  const silver = build(MANY, { ...EXTRAS, coach: { ...EXTRAS.coach, silver: true } }).slides;
  assert.equal(pink[1].bg, "bub");
  assert.equal(silver[1].bg, "sil");
  assert.equal(pink.find((s) => s.kind === "coachOutro").bg, "bub");
  assert.equal(silver.find((s) => s.kind === "coachOutro").bg, "sil");
});

test("the outro uses the poster, else the large face card", () => {
  const withPoster = build(MANY).slides.find((s) => s.kind === "coachOutro");
  assert.equal(withPoster.coach.poster, "https://example.com/ana-poster.jpg");
  const noPoster = build(MANY, { ...EXTRAS, coach: { ...EXTRAS.coach, poster: null } }).slides.find((s) => s.kind === "coachOutro");
  assert.equal(noPoster.coach.poster, null);
  assert.equal(noPoster.coach.face, "https://example.com/ana.jpg");
});

test("regulars are on the coach's own slide only, and never on a shared image", () => {
  const deck = build(MANY);
  const reg = deck.slides.find((s) => s.kind === "regulars");
  assert.deepEqual(reg.rows.map((r) => r.name), ["Zzyzxone Q.", "Qwertytwo", "Plughthree"]);
  assert.ok(SHARE_AS_SUMMARY.includes("regulars"));
  for (const slide of deck.slides) {
    const shared = shareSlideFor(slide, deck.shareSummary, { kind: "classes", target: 150 });
    const text = words(shared);
    for (const name of ["Zzyzxone", "Qwertytwo", "Plughthree"]) {
      assert.ok(!text.includes(name), `${slide.kind}: a member name on a shared image`);
    }
  }
  assert.equal(shareSlideFor(reg, deck.shareSummary).kind, "coachSummary");
  assert.ok(!words(deck.shareSummary).includes("Zzyzxone"));
});

test("the next-class slide shares the summary card", () => {
  const deck = build(MANY);
  const next = deck.slides.find((s) => s.kind === "coachNext");
  assert.equal(shareSlideFor(next, deck.shareSummary).kind, "coachSummary");
});

test("the shared image carries Book with Coach {name} and the link", () => {
  const copy = { ...WRAPPED_COPY, share: { ...WRAPPED_COPY.share, link: "https://example.com/#book" } };
  const foot = coachShareFooter({ handle: "@reform.demo", copy, coach: "Ana" });
  assert.equal(foot.handle, "@reform.demo");
  assert.equal(foot.bookLine, "Book with Coach Ana at example.com/#book");
  // the real link is the studio's own, the one the member images carry
  assert.ok(coachShareFooter({ handle: null, copy: WRAPPED_COPY, coach: "Ana" }).bookLine.startsWith("Book with Coach Ana at "));
});

test("goal: three kinds, the approved starting numbers and steps, held between 1 and 9999", () => {
  assert.deepEqual(COACH_GOALS, [
    { kind: "full_houses", start: 10 }, { kind: "first_timers", start: 50 }, { kind: "classes", start: 150 },
  ]);
  assert.deepEqual(COACH_GOAL_STEP, { full_houses: 1, first_timers: 5, classes: 10 });
  assert.equal(stepCoachGoal("full_houses", 10, 1), 11);
  assert.equal(stepCoachGoal("first_timers", 50, 1), 55);
  assert.equal(stepCoachGoal("classes", 150, -1), 140);
  assert.equal(stepCoachGoal("full_houses", 1, -1), 1);
  assert.equal(stepCoachGoal("classes", 9999, 1), 9999);
});

test("a saved goal opens the goal slide on it", () => {
  const deck = build(MANY, { ...EXTRAS, goal: { kind: "classes", target: 160 } });
  const goal = deck.slides.find((s) => s.kind === "coachGoal");
  assert.equal(goal.savedKind, "classes");
  assert.equal(goal.options[goal.selected].kind, "classes");
  assert.equal(goal.options[goal.selected].target, 160);
  const fresh = build(MANY).slides.find((s) => s.kind === "coachGoal");
  assert.equal(fresh.savedKind, null);
  assert.deepEqual(fresh.options.map((o) => o.target), [10, 50, 150]);
});

test("the home banner shows only for a coach card, and its words fit a phone", () => {
  assert.equal(coachWrappedHomeWords(null), null);
  assert.equal(coachWrappedHomeWords({ kind: "member", season: SEASON }), null);
  // Build 6c: the coach banner is the member sentence, the database's when it is given.
  const w = coachWrappedHomeWords({ kind: "coach", season: SEASON });
  assert.equal(w.banner, "Your 2026 Wrapped with RPC is here 🎀");
  assert.equal(w.banner, wrappedHomeWords({ kind: "member", season: SEASON }).banner);
  assert.equal(coachWrappedHomeWords({ kind: "coach", season: SEASON, title: "Your 2031 Wrapped with Test is here 🎀" }).banner,
    "Your 2031 Wrapped with Test is here 🎀");
  assert.ok(!w.banner.includes("\u2014"));
});

test("build 6c: first-timers reads bought a pack, and a zero is left out", () => {
  const f = (card) => build(card).slides.find((x) => x.stickers && x.eyebrow === WRAPPED_COPY.coach.firstTimers.eyebrow);
  const many = f(MANY);
  assert.deepEqual(many.stickers, [{ value: 3, label: "came back" }, { value: 2, label: "bought a pack" }]);
  const one = f({ ...MANY, figures: { ...MANY.figures, first_timers_bought: 1 } });
  assert.deepEqual(one.stickers.at(-1), { value: 1, label: "bought a pack" });
  const none = f({ ...MANY, figures: { ...MANY.figures, first_timers_bought: 0 } });
  assert.deepEqual(none.stickers, [{ value: 3, label: "came back" }]);
  const neither = f({ ...MANY, figures: { ...MANY.figures, first_timers_bought: 0, first_timers_returned: 0 } });
  assert.deepEqual(neither.stickers, []);
  assert.ok(!JSON.stringify(none).includes("bought"));
  assert.ok(!JSON.stringify(build(MANY)).includes("bought a plan"));
});

test("build 6c: the coach notice reads the sentence it carries, and every caller passes the payload", () => {
  const lib = readFileSync(new URL("../lib/instructor-notify.ts", import.meta.url), "utf8");
  assert.match(lib, /payload\?\.wrapped_title/);
  for (const p of ["../app/member/instructor/page.tsx", "../app/member/instructor/notifications/page.tsx"]) {
    assert.match(readFileSync(new URL(p, import.meta.url), "utf8"), /notifLabel\(n\.template_key, n\.payload\)/);
  }
});

test("no card, or a member card, builds nothing", () => {
  assert.equal(buildCoachWrappedSlides({ card: null }), null);
  assert.equal(buildCoachWrappedSlides({ card: { kind: "member", season: SEASON, figures: {} } }), null);
});

test("no em dash in any coach wording", () => {
  assert.ok(!words(WRAPPED_COPY.coach).includes("\u2014"));
});

// Point 9: on the member podium a coach name on two lines must not push the
// class count over the rank digit. The digit is laid out in flow, under the
// count, so it can never sit behind it.
test("podium: the rank digit is in flow, below the class count", () => {
  const css = readFileSync(new URL("../components/wrapped/wrapped.css", import.meta.url), "utf8");
  const rule = css.match(/\.wr-pod em\s*\{[^}]*\}/)?.[0] ?? "";
  assert.ok(rule, "the podium digit rule exists");
  assert.ok(!/position:\s*absolute/.test(rule), "the digit is no longer laid over the column");
  assert.ok(/margin:\s*auto/.test(rule), "the digit sits at the foot of its column");
});
