import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { buildWrappedSlides } from "../lib/wrapped-slides.mjs";
import { WRAPPED_COPY } from "../lib/wrapped-copy.mjs";
import {
  SHARE_AS_SUMMARY, shareSlideFor, shareFooter, shareFileName, pickWrappedShareMode, shareTexts, cleanHandle, linkWords,
  shadowAsFilter,
} from "../lib/wrapped-share.mjs";

// Decision 152, build 5. Made-up people only: no real member appears in a test.
const SEASON = { id: "s1", name: "RPC Wrapped: Season One", starts_on: "2026-11-09", ends_on: "2026-12-31", status: "draft" };
const TYPES = [{ name: "REFORMER POWER", burn_rate: 5 }, { name: "REFORMER FLOW", burn_rate: 2 }];
// The last names are planted: they must never reach an image.
const FULL = {
  kind: "member", season: SEASON, version: "full", totals: { eligible_members: 40 },
  figures: {
    first_name: "Maxi", last_name: "Zzyzxlast", classes: 13, minutes: 650,
    first_class_date: "2026-11-09", first_class_time: "11:00", first_class_type: "REFORMER FLOW", first_class_coach: "Ana",
    day_one_number: 10, favourite_type: "REFORMER FLOW", favourite_type_count: 8, flames: 33,
    coach_1: "Ben", coach_1_id: "c2", coach_1_classes: 5, coach_2: "Ana", coach_2_id: "c1", coach_2_classes: 3,
    coach_3: "Cy", coach_3_id: "c3", coach_3_classes: 1,
    most_active_weekday: "Friday", most_active_dow: 5, most_active_hour: 11,
    persona: "The Morning Mover", persona_band: 2, longest_weekly_streak: 7, streak_alive: true,
    top_percent: 1, founding_badge: true,
    spot_occurrence_id: "o1", spot_date: "2027-01-08", spot_time: "11:00", spot_type: "REFORMER POWER", spot_coach: "Ben", spot_spaces_left: 6,
    paid_plan_name: "10-Class Pack", paid_plan_ends: "2027-03-10",
  },
};
const SHORT = {
  kind: "member", season: SEASON, version: "short", totals: { eligible_members: 40 },
  figures: {
    first_name: "Solo", last_name: "Qwertylast", classes: 1, minutes: 50,
    first_class_date: "2026-12-01", first_class_time: "18:00", first_class_type: "REFORMER SCULPT", first_class_coach: "Ana",
    day_one_number: 31, favourite_type: "REFORMER SCULPT", favourite_type_count: 1, flames: 3,
    coach_1: "Ana", coach_1_id: "c1", coach_1_classes: 1, coach_2: null, coach_3: null,
    most_active_weekday: "Tuesday", most_active_hour: 18, persona: "The After-Work Stretcher",
    longest_weekly_streak: 1, streak_alive: false, top_percent: null, founding_badge: false,
    spot_occurrence_id: "o2", spot_date: "2027-01-05", spot_time: "18:00", spot_type: "REFORMER SCULPT", spot_coach: "Ana", spot_spaces_left: 2,
  },
};
const SELLING = {
  goal: [
    { per_week: 1, total: 52, plan_id: "p10", plan_name: "10-Class Pack" },
    { per_week: 2, total: 104, plan_id: "pm", plan_name: "8 Classes Monthly" },
    { per_week: 3, total: 156, plan_id: null, plan_name: null },
  ],
  offer: { pct: 15, plans: ["5-Class Pack", "10-Class Pack"], plan_ids: ["p5", "p10"], started: true, live: true,
           used: false, expires_at: "2027-01-04T03:00:00+00:00" },
  friend: true, now: "2027-01-01T03:00:00+00:00",
};
const COACHES = { c1: { face: "https://example.com/ana.jpg" }, c2: { face: null, poster: "https://example.com/ben.jpg" }, c3: {} };
const build = (card, extra = {}) => buildWrappedSlides({ card, studioName: "Reform Collective", types: TYPES, coaches: COACHES, selling: SELLING, ...extra });
const withFigures = (card, f) => ({ ...card, figures: { ...card.figures, ...f } });

// Three decks that between them hold every kind of slide there is.
const BOOK = build(FULL);                                                             // ends on "Book your January"
const START = build(withFigures(FULL, { paid_plan_name: null, paid_plan_ends: null })); // ends on the offer
const ONE = build(SHORT);                                                             // the short version
const DECKS = [BOOK, START, ONE];
const ALL_KINDS = ["intro", "classes", "minutes", "first", "favourite", "burn", "coaches", "topCoach", "persona", "streak",
  "thanks", "spot", "goal", "offerEnd", "bookEnd", "outro", "summary", "firstCoach", "shortClose"];
// Words that belong to a button, a countdown or a personal offer.
const NEVER = [
  WRAPPED_COPY.summary.book, WRAPPED_COPY.summary.replay, WRAPPED_COPY.short.book, WRAPPED_COPY.spot.book,
  WRAPPED_COPY.goal.button, WRAPPED_COPY.offer.plans, WRAPPED_COPY.offer.endsIn, WRAPPED_COPY.offer.ended,
  WRAPPED_COPY.offer.label, "% off", "Claim my", "10-Class Pack", "5-Class Pack", "8 Classes Monthly", "spots left",
];
const each = (fn) => { for (const d of DECKS) for (const s of d.slides) fn(s, d); };

test("the three decks hold every kind of slide", () => {
  const seen = new Set();
  each((s) => seen.add(s.kind));
  assert.deepEqual([...seen].sort(), [...ALL_KINDS].sort());
});

test("every kind of slide gives an image to share", () => {
  each((s, d) => {
    const out = shareSlideFor(s, d.shareSummary);
    assert.ok(out, `${s.kind} gives a slide to draw`);
    assert.ok(typeof out.kind === "string" && typeof out.bg === "string", `${s.kind} can be drawn`);
  });
});

test("a slide that is not personal is shared as it is", () => {
  const same = ["intro", "classes", "minutes", "first", "favourite", "burn", "coaches", "topCoach", "persona", "streak",
    "thanks", "outro", "firstCoach"];
  each((s, d) => { if (same.includes(s.kind)) assert.equal(shareSlideFor(s, d.shareSummary), s, s.kind); });
});

test("the offer slide and the usual spot slide share the summary card", () => {
  const spot = START.slides.find((s) => s.kind === "spot");
  const offer = START.slides.find((s) => s.kind === "offerEnd");
  assert.ok(spot && offer && offer.ticket, "the deck really has a spot slide and an offer slide with a ticket");
  for (const s of [spot, offer]) {
    const out = shareSlideFor(s, START.shareSummary);
    assert.equal(out.kind, "summary");
    assert.equal(out.name, "Maxi");
    assert.deepEqual(out.cells, START.shareSummary.cells);
    assert.equal(out.ticket, undefined);
    assert.equal(out.spot, undefined);
  }
});

test("every closing slide that names a plan or an offer shares the summary card too", () => {
  // build 6 added the two coach slides that share the coach's summary card
  assert.deepEqual(SHARE_AS_SUMMARY, ["spot", "offerEnd", "bookEnd", "shortClose", "regulars", "coachNext"]);
  each((s, d) => {
    if (SHARE_AS_SUMMARY.includes(s.kind)) assert.equal(shareSlideFor(s, d.shareSummary).kind, "summary", s.kind);
  });
});

test("no button, no countdown, no offer and no plan is on any image", () => {
  each((s, d) => {
    const texts = shareTexts(shareSlideFor(s, d.shareSummary));
    for (const t of texts) {
      for (const bad of NEVER) assert.ok(!t.includes(bad), `${s.kind}: "${t}" must not hold "${bad}"`);
      assert.ok(!/\d\d:\d\d:\d\d/.test(t), `${s.kind}: no countdown`);
    }
    const out = shareSlideFor(s, d.shareSummary);
    assert.ok(!("ticket" in out) || out.ticket == null, `${s.kind}: no ticket`);
    assert.ok(!("href" in out) || out.kind === "goal" || out.href == null || s === out, `${s.kind}: nothing to tap`);
  });
});

test("the summary card is shared without its two buttons", () => {
  const sum = BOOK.slides.find((s) => s.kind === "summary");
  assert.ok(sum.book && sum.replay, "on screen it has both");
  const out = shareSlideFor(sum, BOOK.shareSummary);
  assert.equal(out.book, "");
  assert.equal(out.replay, "");
  assert.deepEqual(out.cells, sum.cells);
  assert.equal(sum.book, WRAPPED_COPY.summary.book, "the slide on screen is not changed");
});

test("no member name other than the member's own first name is on any image", () => {
  each((s, d) => {
    const own = d === ONE ? "Solo" : "Maxi";
    const texts = shareTexts(shareSlideFor(s, d.shareSummary)).join(" | ");
    assert.ok(!/Zzyzxlast|Qwertylast/.test(texts), `${s.kind}: no last name`);
    // The only people named are the member and the studio's own coaches and signer.
    const people = new Set(["Maxi", "Solo", "Ben", "Ana", "Cy", "Deanna"]);
    people.delete(own === "Maxi" ? "Solo" : "Maxi");
    assert.ok(!texts.includes(own === "Maxi" ? "Solo" : "Maxi"), `${s.kind}: nobody else's name`);
  });
  const sum = shareSlideFor(BOOK.slides.at(-1), BOOK.shareSummary);
  assert.equal(sum.name, "Maxi");
});

test("the goal slide is shared with the chosen goal and its total, without the plan", () => {
  const goal = BOOK.slides.find((s) => s.kind === "goal");
  const dflt = shareSlideFor(goal, BOOK.shareSummary);
  assert.equal(dflt.kind, "goal");
  assert.equal(dflt.options.length, 1);
  assert.equal(dflt.options[0].total, 104, "the goal shown first is 2 a week");
  const one = shareSlideFor(goal, BOOK.shareSummary, { goal: 0 });
  assert.equal(one.options[0].total, 52);
  assert.equal(one.options[0].perWeek, 1);
  for (const o of [dflt, one]) {
    assert.equal(o.options[0].planName, null);
    assert.equal(o.options[0].href, null);
    assert.equal(o.button, "");
  }
  assert.equal(goal.options.length, 3, "the slide on screen keeps its three choices");
});

test("the short version has a summary card of its own", () => {
  assert.ok(!ONE.slides.some((s) => s.kind === "summary"), "it has no summary slide");
  const sum = ONE.shareSummary;
  assert.equal(sum.kind, "summary");
  assert.equal(sum.name, "Solo");
  assert.deepEqual(sum.cells.map((c) => `${c.value} ${c.label}`), ["1 class", "50 minutes", "1 Dec first class", "3 🔥 flames burned"]);
  assert.equal(sum.coach.name, "Ana");
  assert.equal(sum.coachLabel, "first coach");
  assert.equal(sum.foot, "Day One #31");
  const last = ONE.slides.at(-1);
  assert.equal(last.kind, "shortClose");
  assert.ok(last.ticket && last.spot, "on screen the last slide has the spot and the offer");
  const out = shareSlideFor(last, sum);
  assert.equal(out.kind, "summary");
  assert.equal(out.book, "");
});

test("the full version's summary card is its own summary slide", () => {
  assert.equal(BOOK.shareSummary, BOOK.slides.at(-1));
});

test("the foot of the image: the handle when one is set, and the Book at line", () => {
  assert.deepEqual(shareFooter({ handle: "reform.demo", copy: WRAPPED_COPY }),
    { handle: "@reform.demo", bookLine: "Book at reformpilatescollective.com/#book" });
  assert.equal(shareFooter({ handle: "@@reform.demo", copy: WRAPPED_COPY }).handle, "@reform.demo");
  assert.equal(shareFooter({ handle: "https://www.instagram.com/reform.demo/", copy: WRAPPED_COPY }).handle, "@reform.demo");
  // With no handle set the line is simply left out; the Book at line stays.
  for (const none of [null, undefined, "", "   ", "@"]) {
    const f = shareFooter({ handle: none, copy: WRAPPED_COPY });
    assert.equal(f.handle, null);
    assert.equal(f.bookLine, "Book at reformpilatescollective.com/#book");
  }
  assert.equal(shareFooter({ handle: "x", copy: { share: { bookAt: "Book at {link}", link: "" } } }).bookLine, null);
  assert.equal(cleanHandle("  @a.b  "), "a.b");
  assert.equal(linkWords("https://www.example.com/"), "example.com");
  assert.equal(WRAPPED_COPY.share.link, "https://www.reformpilatescollective.com/#book", "the link of Decision 152, point 9");
});

test("how the image leaves the phone: share, download, or shown inside the store app", () => {
  const file = { name: "x.png" };
  const can = { share: async () => {}, canShare: (d) => Array.isArray(d.files) && d.files.length === 1 };
  assert.equal(pickWrappedShareMode({ nav: can, file }), "share");
  assert.equal(pickWrappedShareMode({ nav: can, file, native: true }), "share", "a store app that can share, shares");
  // The fallback: nothing to share with, or files refused.
  assert.equal(pickWrappedShareMode({ nav: null, file }), "download");
  assert.equal(pickWrappedShareMode({ nav: {}, file }), "download");
  assert.equal(pickWrappedShareMode({ nav: { share: async () => {} }, file }), "download", "share without canShare cannot be trusted with a file");
  assert.equal(pickWrappedShareMode({ nav: { share: async () => {}, canShare: () => false }, file }), "download");
  assert.equal(pickWrappedShareMode({ nav: { share: async () => {}, canShare: () => { throw new Error("no"); } }, file }), "download");
  assert.equal(pickWrappedShareMode({ nav: can, file: null }), "download");
  // Inside the store app's own browser view a download does nothing: the image is shown instead.
  assert.equal(pickWrappedShareMode({ nav: {}, file, native: true }), "show");
  assert.equal(pickWrappedShareMode({ nav: { share: async () => {}, canShare: () => false }, file, native: true }), "show");
});

test("the file name says what it is", () => {
  assert.equal(shareFileName("RPC", "Season One", "topCoach"), "rpc-wrapped-season-one-topcoach.png");
  assert.equal(shareFileName("RPC", "Season One", "summary"), "rpc-wrapped-season-one-summary.png");
  assert.equal(shareFileName("", "", "summary"), "wrapped-summary.png");
});

test("the share wording has no em dash and the image frame hides what can be tapped", () => {
  for (const v of Object.values(WRAPPED_COPY.share)) assert.ok(!String(v).includes("—"), String(v));
  const css = readFileSync(new URL("../components/wrapped/wrapped.css", import.meta.url), "utf8");
  assert.match(css, /\.wr-shareframe \.wr-btns, \.wr-shareframe \.wr-replay, \.wr-shareframe \.wr-cta \{ display: none; \}/);
  const player = readFileSync(new URL("../components/wrapped/wrapped-player.tsx", import.meta.url), "utf8");
  const frame = player.slice(player.indexOf("function ShareFrame("), player.indexOf("function Decor("));
  // The frame draws no progress bars, no close button, no tap zones and gives the slide no clock.
  for (const no of ["wr-bars", "wr-close", "wr-tap", "wr-sharebtn"]) assert.ok(!frame.includes(no), `the frame has no ${no}`);
  assert.match(frame, /offerClock=\{null\}/);
  assert.match(frame, /data-testid="wrapped-share-foot"/);
});

test("on Safari each outer shadow becomes the same shadow as a filter", () => {
  assert.equal(shadowAsFilter("none"), "");
  assert.equal(shadowAsFilter(""), "");
  assert.equal(shadowAsFilter(null), "");
  assert.equal(shadowAsFilter("rgb(74, 26, 44) 0px 5px 0px 0px"), "drop-shadow(0px 5px 0px rgb(74, 26, 44))");
  // Two shadows keep their order: the hard edge, then the soft one.
  assert.equal(shadowAsFilter("rgb(74, 26, 44) 0px 10px 0px 0px, rgba(74, 26, 44, 0.4) 0px 30px 50px 0px"),
    "drop-shadow(0px 10px 0px rgb(74, 26, 44)) drop-shadow(0px 30px 50px rgba(74, 26, 44, 0.4))");
  // No twin as a filter: an inset shadow and a ring made of spread alone.
  assert.equal(shadowAsFilter("rgb(240, 18, 122) 0px 0px 0px 3px inset"), "");
  assert.equal(shadowAsFilter("rgba(255, 255, 255, 0.08) 0px 0px 0px 6px, rgba(0, 0, 0, 0.6) 0px 30px 80px 0px"),
    "drop-shadow(0px 30px 80px rgba(0, 0, 0, 0.6))");
  assert.equal(shadowAsFilter("something else entirely"), "");
  // The image maker uses it, and puts every shadow back afterwards.
  const sheet = readFileSync(new URL("../components/wrapped/wrapped-share.tsx", import.meta.url), "utf8");
  assert.match(sheet, /const undo = webkit \? shadowsAsFilters\(node\)/);
  assert.match(sheet, /finally \{ undo\(\); \}/);
});
