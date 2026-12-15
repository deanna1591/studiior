// Decision 146: the owner's pay overview. Every figure comes from pay_overview()
// and pay_period_totals(); this file only names months, picks chart colours and
// words the notes. Node-tested.

// Eight colours checked for colour-blind separation, in this order on white.
export const COACH_COLOURS = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"];
export const OTHER_COLOUR = "#a8a29e";
export const OTHER_NAME = "Other coaches";

/** "December 2026" (or "Dec" when short) from a YYYY-MM-DD month start. */
export function monthName(iso, short = false) {
  return new Intl.DateTimeFormat("en-GB", short ? { month: "short", timeZone: "UTC" } : { month: "long", year: "numeric", timeZone: "UTC" })
    .format(new Date(`${iso}T00:00:00Z`));
}

/**
 * The coaches drawn in the chart. The eight highest paid get a colour each, and
 * the colour goes by the coach's id, so a coach keeps their colour when the
 * order of pay changes. Anyone else is drawn as "Other coaches".
 */
export function chartCoaches(rows) {
  const by = new Map();
  for (const r of rows ?? []) {
    const c = by.get(r.instructor_id) ?? { id: r.instructor_id, name: r.name, total: 0 };
    c.total += r.total_cents;
    by.set(r.instructor_id, c);
  }
  const top = [...by.values()].filter((c) => c.total > 0)
    .sort((a, b) => b.total - a.total || (a.id < b.id ? -1 : 1));
  const shown = top.slice(0, COACH_COLOURS.length)
    .sort((a, b) => (a.id < b.id ? -1 : 1))
    .map((c, i) => ({ id: c.id, name: c.name, colour: COACH_COLOURS[i] }));
  return { shown, hasOther: top.length > shown.length };
}

/** One bar per month: its parts in the legend's order, adding up to the total. */
export function chartBars(months, rows) {
  const { shown, hasOther } = chartCoaches(rows);
  const ids = new Set(shown.map((c) => c.id));
  const bars = (months ?? []).map((m) => {
    const mine = (rows ?? []).filter((r) => r.month === m.month);
    const parts = shown
      .map((c) => ({ ...c, cents: mine.find((r) => r.instructor_id === c.id)?.total_cents ?? 0 }))
      .filter((p) => p.cents !== 0);
    const other = mine.filter((r) => !ids.has(r.instructor_id)).reduce((n, r) => n + r.total_cents, 0);
    if (other !== 0) parts.push({ id: "other", name: OTHER_NAME, colour: OTHER_COLOUR, cents: other });
    return { month: m.month, total: m.total_cents, parts };
  });
  const legend = hasOther ? [...shown, { id: "other", name: OTHER_NAME, colour: OTHER_COLOUR }] : shown;
  return { bars, legend, max: Math.max(0, ...bars.map((b) => b.total)) };
}

/** The change from last month, or why there is none to show. */
export function changeFrom(nowCents, beforeCents) {
  const diff = nowCents - beforeCents;
  const pct = beforeCents > 0 ? Math.round((100 * diff) / beforeCents) : null;
  return { diff, pct, word: diff > 0 ? "more" : diff < 0 ? "less" : "same" };
}

const classes = (n) => `${n} class${n === 1 ? "" : "es"}`;

/** What the projection rests on, in words. */
export function projectionNotes(p) {
  const out = [`${classes(p.classes)} still scheduled, ${p.expected_paid} of them paid as they stand today. Empty flex classes count as nothing until someone books.`];
  if (p.no_coach > 0) out.push(`${classes(p.no_coach)} with no coach ${p.no_coach === 1 ? "is" : "are"} left out.`);
  if (p.no_rate > 0) out.push(`${classes(p.no_rate)} with no pay rate on file ${p.no_rate === 1 ? "is" : "are"} left out.`);
  return out;
}

/** A coach's line on the period page: "5 taught · 2 holding fees". */
export function coachCounts(c) {
  const parts = [`${c.taught} ${c.taught === 1 ? "class" : "classes"} taught`];
  if (c.holding > 0) parts.push(`${c.holding} holding fee${c.holding === 1 ? "" : "s"}`);
  return parts.join(" · ");
}
