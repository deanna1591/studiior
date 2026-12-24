/**
 * Decision 152, build 6 — the coach Wrapped as a list of slides.
 *
 * Pure, the twin of lib/wrapped-slides.mjs: a coach card from my_coach_wrapped
 * / wrapped_preview in, the slides in order out, every line already worded
 * (lib/wrapped-copy.mjs, the `coach` part). The page only draws what this
 * returns, so "which slides, in which order, and which are left out" is decided
 * and tested here.
 *
 * In order: intro, classes taught (with covers picked up), members taught and
 * spots filled, minutes taught, first class at the studio, signature class,
 * flames lit, biggest class (reformers filled out of that class's capacity),
 * regulars, first-timers welcomed (came back, bought a pack), coach persona,
 * longest weekly teaching streak, thank you, the next class, the goal, the
 * poster outro, the summary card.
 *
 * Left out cleanly: the covers sticker when there are none, regulars when the
 * coach has none, first-timers when there were none, the streak under 2 weeks,
 * the next-class slide when the coach has no class coming.
 *
 * Never here: pay or earnings, any ranking of coaches, cancelled classes or
 * classes that ran empty. The builder reads only the fields it names below, so
 * a figure it does not name can never reach a slide.
 *
 * The regulars are members' first names. They are on the regulars slide only,
 * which is never drawn into a shared image (lib/wrapped-share.mjs).
 */
import { WRAPPED_COPY, fill } from "./wrapped-copy.mjs";
import { shortDate, hour12, typeParts, seasonWords, dayDate, wrappedTitle } from "./wrapped-slides.mjs";

const MONTH = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
  "October", "November", "December"];
const monthOf = (iso) => {
  const m = /^(\d{4})-(\d{2})/.exec(String(iso ?? ""));
  return m ? MONTH[Number(m[2]) - 1] ?? "" : "";
};
const year = (iso) => Number(String(iso ?? "").slice(0, 4)) || null;
const num = (v) => Number(v) || 0;

/** The three goals a coach can pick, with the sample's starting targets. */
export const COACH_GOALS = [
  { kind: "full_houses", start: 10 },
  { kind: "first_timers", start: 50 },
  { kind: "classes", start: 150 },
];
export const COACH_GOAL_MIN = 1;
export const COACH_GOAL_MAX = 9999;
/** How far one tap of minus or plus moves each goal. */
export const COACH_GOAL_STEP = { full_houses: 1, first_timers: 5, classes: 10 };

/** One tap of minus (-1) or plus (+1), kept inside what the database accepts. */
export function stepCoachGoal(kind, target, dir) {
  const step = COACH_GOAL_STEP[kind] ?? 1;
  const cur = Number(target) || 0;
  // Minus from 10 by 5 gives 5; from 5 it gives 1, never 0.
  const next = dir < 0 ? (cur - step < COACH_GOAL_MIN ? COACH_GOAL_MIN : cur - step) : cur + step;
  return Math.max(COACH_GOAL_MIN, Math.min(COACH_GOAL_MAX, next));
}

/**
 * @param {object} input
 * @param {object} input.card      a coach card (kind 'coach') from my_coach_wrapped / wrapped_preview
 * @param {string} [input.studioName]
 * @param {{name: string, burn_rate: number|null}[]} [input.types] the studio's class types
 * @param {object|null} [input.extras] my_coach_wrapped_extras / wrapped_coach_preview_extras:
 *   { coach: { name, first_name, photo, poster, silver }, thanks_from, goal, next_capacity }
 * @param {object} [input.copy]
 */
export function buildCoachWrappedSlides({ card, studioName = "", types = [], extras = null, copy = WRAPPED_COPY }) {
  if (!card || card.kind !== "coach" || !card.figures) return null;
  const f = card.figures;
  const classes = num(f.classes_taught);
  if (classes < 1) return null;
  const c = copy.coach;

  const { brand, season } = seasonWords(card.season?.name, studioName);
  const endYear = year(card.season?.ends_on);
  const tok = {
    brand, season: season.toUpperCase(), name: card.season?.name ?? "",
    year: endYear ?? "", nextYear: endYear ? endYear + 1 : "",
    start: `${shortDate(card.season?.starts_on)} ${year(card.season?.starts_on) ?? ""}`.trim().toUpperCase(),
  };
  const say = (line, extra) => fill(line, { ...tok, ...extra });

  const name = String(extras?.coach?.name ?? f.coach ?? "").trim() || "Coach";
  const first = String(extras?.coach?.first_name ?? "").trim() || name.split(/\s+/)[0];
  const silver = extras?.coach?.silver === true;
  const face = extras?.coach?.photo ?? null;
  const own = silver ? "sil" : "bub";
  const me = { id: f.instructor_id ?? null, name: first, classes, face, poster: extras?.coach?.poster ?? null, silver };

  const burnOf = (typeName) => {
    const t = types.find((x) => String(x.name ?? "").trim().toLowerCase() === String(typeName ?? "").trim().toLowerCase());
    return Math.max(0, Number(t?.burn_rate) || 0);
  };
  const legend = types
    .filter((t) => Number(t.burn_rate) > 0)
    .map((t) => ({ name: typeParts(t.name).name, burn: Number(t.burn_rate) }))
    .sort((a, b) => a.burn - b.burn || a.name.localeCompare(b.name))
    .map((t) => `${t.name} ${t.burn}`);

  const covers = num(f.covers_taken);
  const members = num(f.unique_members);
  const sig = typeParts(f.signature_type);
  const firstType = typeParts(f.first_class_type);
  const bigType = typeParts(f.biggest_class_type);
  const big = num(f.biggest_class_size);
  const cap = num(f.biggest_class_capacity);
  const streak = num(f.longest_weekly_streak);
  const welcomed = num(f.first_timers_welcomed);
  const persona = copy.persona.personas[f.persona] ?? { emoji: copy.persona.fallbackEmoji, line: "" };

  const slides = [
    {
      kind: "intro", bg: "hot", dark: true, confetti: true,
      eyebrow: say(c.intro.eyebrow).toUpperCase(),
      ribbonTop: say(c.intro.ribbonTop).toUpperCase(),
      ribbonBottom: say(c.intro.ribbonBottom).toUpperCase(),
      hey: c.intro.hey, name: first, line: say(c.intro.line),
    },
    {
      kind: "coachNumber", bg: own, confetti: true,
      eyebrow: say(c.classes.eyebrow).toUpperCase(),
      count: classes, size: classes > 9 ? 170 : 200, tag: classes === 1 ? c.classes.tagOne : c.classes.tag, lines: [],
      stickers: covers > 0 ? [{ value: covers, label: covers === 1 ? c.classes.coverOne : c.classes.covers }] : [],
    },
    {
      kind: "coachNumber", bg: "plum", dark: true,
      eyebrow: c.members.eyebrow,
      count: members, size: 150, tag: members === 1 ? c.members.tagOne : c.members.tag,
      lines: [say(num(f.checkins_total) === 1 ? c.members.lineOne : c.members.line, { checkins: num(f.checkins_total) })],
      stickers: [],
    },
    {
      kind: "minutes", bg: "sil",
      lead: c.minutes.lead, minutes: num(f.minutes_taught), label: c.minutes.label, line: c.minutes.line,
    },
    {
      kind: "coachDate", bg: "plum", dark: true,
      eyebrow: say(c.first.eyebrow).toUpperCase(),
      date: shortDate(f.first_class_date),
      line: say(c.first.line, { type: firstType.full, time: hour12(f.first_class_time) }),
      sub: say(c.first.sub), dots: null, sticker: null,
    },
    {
      kind: "favourite", bg: "hot", dark: true,
      eyebrow: c.signature.eyebrow,
      label: sig.label, name: sig.name, burn: Math.min(5, burnOf(f.signature_type)),
      count: num(f.signature_type_count),
      line: say(classes === 1 ? c.signature.lineOne : c.signature.line, { classes, type: sig.name }),
      typeLine: null,
    },
    {
      kind: "burn", bg: "plum", dark: true,
      eyebrow: c.flames.eyebrow, flames: num(f.flames_lit), tag: c.flames.tag,
      legend: legend.length ? `${legend.join(" · ")} ${c.flames.perPerson}` : null,
    },
    {
      kind: "coachDate", bg: own, confetti: true,
      eyebrow: c.biggest.eyebrow,
      date: shortDate(f.biggest_class_date),
      line: say(c.biggest.line, { type: bigType.full, time: hour12(f.biggest_class_time) }),
      sub: null,
      // The reformers of that class, one mark each, filled as far as people came.
      dots: cap > 0 && cap <= 12 ? { filled: Math.min(big, cap), total: cap } : null,
      sticker: cap > 0 ? { value: big, label: say(c.biggest.filled, { capacity: cap }) } : null,
    },
  ];

  const regulars = [[f.regular_1, f.regular_1_classes], [f.regular_2, f.regular_2_classes], [f.regular_3, f.regular_3_classes]]
    .filter((r) => String(r[0] ?? "").trim() !== "");
  if (regulars.length > 0) {
    slides.push({
      kind: "regulars", bg: "bub",
      lead: c.regulars.lead,
      rows: regulars.map((r) => ({ name: String(r[0]).trim(), label: say(c.regulars.classes, { n: num(r[1]) }) })),
      note: c.regulars.note,
    });
  }
  if (welcomed > 0) {
    slides.push({
      kind: "coachNumber", bg: "hot", dark: true, confetti: true,
      eyebrow: c.firstTimers.eyebrow,
      count: welcomed, size: 170, tag: null,
      lines: (welcomed === 1 ? c.firstTimers.lineOne : c.firstTimers.line).map((l) => say(l)),
      // Build 6c: a sticker with nothing to say is left out, so nothing reads "0 bought".
      stickers: [
        { value: num(f.first_timers_returned), label: c.firstTimers.returned },
        { value: num(f.first_timers_bought), label: c.firstTimers.bought },
      ].filter((x) => x.value > 0),
    });
  }
  slides.push({
    kind: "persona", bg: "plum", dark: true,
    eyebrow: c.persona.eyebrow,
    persona: f.persona ?? "", emoji: persona.emoji, line: "",
    regular: `${String(f.busiest_weekday ?? "").toUpperCase()} ${c.persona.regular}`.trim(),
    dayLabel: c.persona.day, day: f.busiest_weekday ?? "",
    timeLabel: c.persona.time, time: hour12(f.busiest_hour),
  });
  if (streak >= 2) {
    slides.push({
      kind: "streak", bg: "white", confetti: true,
      watermark: c.streak.watermark, weeks: streak, tag: c.streak.tag, line: c.streak.line,
    });
  }
  slides.push({
    kind: "thanks", bg: "bub",
    lead: c.thanks.lead, signoff: c.thanks.signoff, body: say(c.thanks.body),
    from: say(String(extras?.thanks_from ?? "").trim() || c.thanks.from),
  });
  if (f.next_occurrence_id && f.next_class_date) {
    const booked = num(f.next_class_booked);
    const open = num(extras?.next_capacity);
    slides.push({
      kind: "coachNext", bg: "bub", hold: true,
      eyebrow: say(c.next.eyebrow, { month: monthOf(f.next_class_date) }).toUpperCase(),
      lead: c.next.lead,
      when: [dayDate(f.next_class_date), hour12(f.next_class_time)].filter(Boolean).join(" · "),
      classLine: typeParts(f.next_class_type).full,
      coach: { name: first, face },
      tag: booked > 0 ? say(c.next.booked, { n: booked }) : open > 0 ? say(c.next.open, { n: open }) : null,
      line: c.next.line, button: c.next.button,
    });
  }
  const saved = extras?.goal && COACH_GOALS.some((g) => g.kind === extras.goal.kind) ? extras.goal : null;
  const words = {
    full_houses: [c.goal.fullHouses, c.goal.fullHousesLine],
    first_timers: [c.goal.firstTimers, c.goal.firstTimersLine],
    classes: [c.goal.classes, c.goal.classesLine],
  };
  const options = COACH_GOALS.map((g) => ({
    kind: g.kind, label: words[g.kind][0], line: say(words[g.kind][1]),
    target: saved && saved.kind === g.kind && num(saved.target) >= COACH_GOAL_MIN ? num(saved.target) : g.start,
  }));
  slides.push({
    kind: "coachGoal", bg: "plum", dark: true, hold: true,
    eyebrow: say(c.goal.eyebrow), lead: c.goal.lead, options,
    // The saved goal when there is one, else first-timers, as the sample opens.
    selected: Math.max(0, options.findIndex((o) => o.kind === (saved?.kind ?? "first_timers"))),
    savedKind: saved?.kind ?? null,
    note: c.goal.note, button: c.goal.button,
    saving: c.goal.saving, saved: c.goal.saved, failed: c.goal.failed, less: c.goal.less, more: c.goal.more,
  });
  slides.push({
    kind: "coachOutro", bg: own, confetti: true,
    lead: c.outro.lead, coach: me, coachLabel: say(c.outro.coach, { coach: first }), line: say(c.outro.line),
  });
  const summary = {
    kind: "coachSummary", bg: "hot", dark: true, hold: true,
    eyebrow: say(c.summary.eyebrow).toUpperCase(),
    coach: { name: first, face },
    cells: [
      { value: String(classes), label: classes === 1 ? c.summary.classesOne : c.summary.classes },
      { value: String(members), label: members === 1 ? c.summary.membersOne : c.summary.members },
      { value: String(num(f.minutes_taught)), label: c.summary.minutes },
      { value: `${num(f.flames_lit)} 🔥`, label: c.summary.flames },
      { value: sig.name, label: c.summary.signature },
      { value: String(welcomed), label: welcomed === 1 ? c.summary.firstTimersOne : c.summary.firstTimers },
    ],
    foot: f.persona ? `${f.persona} ${persona.emoji}` : "",
    book: say(c.summary.book, { coach: first }), bookHref: copy.share.link, replay: c.summary.replay,
  };
  slides.push(summary);
  return { version: "coach", brand, season, coach: first, slides, shareSummary: summary };
}

/** The line on the coach app's home, worded for one season. */
export function coachWrappedHomeWords(home, copy = WRAPPED_COPY, studioName = "") {
  if (!home || home.kind !== "coach" || !home.season?.name) return null;
  return {
    // Build 6c: the same sentence the member banner shows.
    banner: wrappedTitle(home, studioName, copy) ?? home.season.name,
    bannerOpen: copy.coach.home.bannerOpen,
  };
}
