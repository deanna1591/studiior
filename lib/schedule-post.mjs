// Decision 93 slice 2 — pure helpers for Schedule posts. These shape the
// grouped data schedule_post_data returns (days -> classes) into a caption, a
// month grid and the client-side core-only toggle, and pick the date range for
// each mode. No DOM, no network — node-testable, mirrored by the SQL side.

/** A date string 'YYYY-MM-DD' -> a UTC Date at noon (DST-safe arithmetic). */
function parse(iso) {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d, 12, 0, 0));
}
/** A UTC Date -> 'YYYY-MM-DD'. */
function iso(dt) {
  return dt.toISOString().slice(0, 10);
}
function addDays(isoDate, n) {
  const dt = parse(isoDate);
  dt.setUTCDate(dt.getUTCDate() + n);
  return iso(dt);
}
/** Monday of the week containing isoDate (Mon-based week). */
function mondayOf(isoDate) {
  const dt = parse(isoDate);
  const dow = dt.getUTCDay();            // 0=Sun..6=Sat
  const back = (dow + 6) % 7;            // days since Monday
  return addDays(isoDate, -back);
}

export const MODES = ["day", "week", "month"];
export const FORMATS = ["square", "story"];

/** The default date for a mode: tomorrow (day), next Monday (week), the 1st of
 *  next month (month). `todayIso` is the studio-local today. */
export function defaultDate(mode, todayIso) {
  if (mode === "day") return addDays(todayIso, 1);
  if (mode === "week") return addDays(mondayOf(todayIso), 7);
  // month -> first day of next month
  const dt = parse(todayIso);
  return iso(new Date(Date.UTC(dt.getUTCFullYear(), dt.getUTCMonth() + 1, 1, 12)));
}

/** The {from, to} date range a mode asks schedule_post_data for. */
export function rangeFor(mode, isoDate) {
  if (mode === "day") return { from: isoDate, to: isoDate };
  if (mode === "week") {
    const from = mondayOf(isoDate);
    return { from, to: addDays(from, 6) };
  }
  // month
  const dt = parse(isoDate);
  const first = iso(new Date(Date.UTC(dt.getUTCFullYear(), dt.getUTCMonth(), 1, 12)));
  const last = iso(new Date(Date.UTC(dt.getUTCFullYear(), dt.getUTCMonth() + 1, 0, 12)));
  return { from: first, to: last };
}

/** Core-only defaults ON while the studio's flex minimum is above 1. */
export function coreOnlyDefault(flexMin) {
  return Number(flexMin) > 1;
}

/** Keep only core classes when coreOnly; drop any day left with none. The data
 *  the RPC returns carries every class with its tier, so the toggle is instant. */
export function filterDays(days, coreOnly) {
  const list = Array.isArray(days) ? days : [];
  if (!coreOnly) return list;
  return list
    .map((d) => ({ ...d, classes: (d.classes ?? []).filter((c) => c.tier === "core") }))
    .filter((d) => d.classes.length > 0)
    .map((d) => ({ ...d, count: d.classes.length }));
}

/** The "spots left" suffix for one class: "3 spots left", "1 spot left", or
 *  "Full" when none (capacity minus live seats, floored at 0 by the RPC). */
export function spotsLabel(n) {
  const s = Number(n);
  if (!Number.isFinite(s) || s <= 0) return "Full";
  return `${s} ${s === 1 ? "spot" : "spots"} left`;
}

/** A class line: "7:00 AM Reformer Flow with Ada" (coach optional). The time is
 *  the studio-clock string the RPC returns (fmt_clock); never an em dash. With
 *  showSpots, a " · 3 spots left" / " · Full" suffix is appended. */
export function classLine(c, { showSpots = false } = {}) {
  const base = c.coach ? `${c.time} ${c.name} with ${c.coach}` : `${c.time} ${c.name}`;
  return showSpots ? `${base} · ${spotsLabel(c.spots_left)}` : base;
}

/** A compact day label for the month caption: "Tuesday 1 Dec" -> "Tue 1 Dec". */
function shortDayLabel(label) {
  const parts = String(label ?? "").trim().split(/\s+/);
  if (parts.length) parts[0] = parts[0].slice(0, 3);
  return parts.join(" ");
}

/** The plain-text caption. Day/week: each day's classes under its label, blank
 *  line between days (coach mode STARTS with the coach's name), then the hashtag
 *  line. Month: one line per day with classes ("Tue 1 Dec · 16 classes"), a
 *  blank line, then "Full schedule on the app" and the hashtags. Empty when there
 *  is nothing to post. */
export function captionText({ days, hashtags, coachFirst, mode, showSpots = false } = {}) {
  const list = Array.isArray(days) ? days : [];
  const tags = (hashtags ?? "").trim();

  if (mode === "month") {
    const lines = list
      .filter((d) => (d.classes ?? []).length > 0)
      .map((d) => {
        const n = d.classes.length;
        return `${shortDayLabel(d.label)} · ${n} ${n === 1 ? "class" : "classes"}`;
      });
    if (!lines.length) return tags;
    let out = `${lines.join("\n")}\n\nFull schedule on the app`;
    if (tags) out += `\n${tags}`;
    return out;
  }

  const blocks = list
    .filter((d) => (d.classes ?? []).length > 0)
    .map((d) => [d.label, ...d.classes.map((c) => classLine(c, { showSpots }))].join("\n"));
  let body = blocks.join("\n\n");
  const coach = (coachFirst ?? "").trim();
  if (body && coach) body = `${coach}'s classes\n\n${body}`;
  if (!body) return tags;
  return tags ? `${body}\n\n${tags}` : body;
}

/** The month calendar grid: rows of 7 cells (Mon..Sun), as many rows as the
 *  month needs (5 or 6). `monthStart` is 'YYYY-MM-01'; `days` carries the class
 *  counts (the RPC returns only days WITH classes, so the grid is built from the
 *  month and looks each day up). A leading/trailing out-of-month cell is blank; an
 *  in-month day with no classes carries count 0; `core` marks a day with >=1 core
 *  class (the ✦). Coach mode and core-only come through pre-filtered in `days`. */
export function monthGrid(days, monthStart) {
  const list = Array.isArray(days) ? days : [];
  const by = new Map();
  for (const d of list) {
    const classes = d.classes ?? [];
    if (!classes.length) continue;
    by.set(d.date, { count: classes.length, core: classes.some((c) => c.tier === "core") });
  }
  const [y, m] = String(monthStart ?? "").split("-").map(Number);   // m is 1-based
  if (!y || !m) return [];
  const daysInMonth = new Date(Date.UTC(y, m, 0, 12)).getUTCDate();
  const firstDow = new Date(Date.UTC(y, m - 1, 1, 12)).getUTCDay(); // 0=Sun..6=Sat
  const lead = (firstDow + 6) % 7;                                  // Mon-based leading blanks
  const blank = () => ({ date: null, day: null, count: 0, core: false, blank: true });
  const cells = [];
  for (let i = 0; i < lead; i++) cells.push(blank());
  for (let day = 1; day <= daysInMonth; day++) {
    const date = `${String(y).padStart(4, "0")}-${String(m).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
    const hit = by.get(date);
    cells.push({ date, day, count: hit ? hit.count : 0, core: hit ? hit.core : false, blank: false });
  }
  while (cells.length % 7 !== 0) cells.push(blank());
  const rows = [];
  for (let i = 0; i < cells.length; i += 7) rows.push(cells.slice(i, i + 7));
  return rows;
}

/** Total classes across a day list (for the empty-state check and the header). */
export function totalClasses(days) {
  return (Array.isArray(days) ? days : []).reduce((n, d) => n + (d.classes ?? []).length, 0);
}

// --- Auto-fit (slice 3) -----------------------------------------------------
// A square post (1080×1080) has a fixed body area after the header and footer.
// When the classes do not fit, the renderer shrinks the body in STEPS (font +
// gaps multiplied by `scale`) down to a floor; past the floor we SPLIT into
// "part 1 of 2" posts rather than clipping. These constants are a conservative
// row-height model (px at scale 1) shared by the helper and the renderer so the
// chosen scale and the drawn post agree; overflow:hidden + the split are the
// backstops if the estimate is slightly off. A story post (1920 tall) and the
// month grid never need it, so they always come back as a single page at 1.
export const FIT = {
  budget: 600,      // px of square body area (after header ~254 + footer ~54)
  floor: 0.72,      // smallest scale before splitting
  steps: [1, 0.9, 0.82, 0.76, 0.72],
  dayRow: 170,      // a Day-mode class card at scale 1 (incl. its gap)
  weekHeader: 42,   // a Week-mode day label (incl. margin)
  weekClass: 44,    // a Week-mode class line at scale 1
  weekGap: 24,      // between Week-mode day blocks
};

/** Estimated body height (px, scale 1) for a day list in a mode. */
export function bodyHeight(days, mode) {
  const list = Array.isArray(days) ? days : [];
  if (mode === "day") return (list[0]?.classes?.length ?? 0) * FIT.dayRow;
  // week: each day = header + its classes, with a gap between day blocks
  let h = 0;
  list.forEach((d, i) => {
    h += FIT.weekHeader + (d.classes?.length ?? 0) * FIT.weekClass;
    if (i > 0) h += FIT.weekGap;
  });
  return h;
}

/** The largest step scale at which `h1` fits the budget, else the floor with
 *  fits:false (the caller then splits). */
export function fitScale(h1) {
  for (const s of FIT.steps) if (h1 * s <= FIT.budget) return { scale: s, fits: true };
  return { scale: FIT.floor, fits: false };
}

/** Split a day list for a square when even the floor cannot hold it. Week packs
 *  WHOLE days (a day is never split across posts); Day chunks one day's classes.
 *  Returns an array of day-arrays, one per page. */
export function splitForSquare(days, mode) {
  const list = Array.isArray(days) ? days : [];
  const cap = FIT.budget / FIT.floor;   // max bodyHeight allowed at the floor
  if (mode === "day") {
    const day = list[0];
    if (!day) return [[]];
    const per = Math.max(1, Math.floor(cap / FIT.dayRow));
    const out = [];
    for (let i = 0; i < day.classes.length; i += per) {
      const slice = day.classes.slice(i, i + per);
      out.push([{ ...day, classes: slice, count: slice.length }]);
    }
    return out.length ? out : [[day]];
  }
  const pages = [];
  let cur = [];
  for (const d of list) {
    if (cur.length && bodyHeight([...cur, d], "week") > cap) { pages.push(cur); cur = [d]; }
    else cur = [...cur, d];
  }
  if (cur.length) pages.push(cur);
  return pages.length ? pages : [list];
}

/** The render plan: one or more pages, each with the days it shows, its scale,
 *  and its part number. A story post, the month grid and anything that fits come
 *  back as a single page; a dense square day/week auto-fits, then splits. */
export function fitPlan({ days, mode, format } = {}) {
  const list = Array.isArray(days) ? days : [];
  const single = (d, scale) => ({ pages: [{ days: d, part: 1, parts: 1, scale }] });
  if (format === "story" || mode === "month" || list.length === 0) return single(list, 1);
  const fit = fitScale(bodyHeight(list, mode));
  if (fit.fits) return single(list, fit.scale);
  const chunks = splitForSquare(list, mode);
  const parts = chunks.length;
  return { pages: chunks.map((d, i) => ({ days: d, part: i + 1, parts, scale: fitScale(bodyHeight(d, mode)).scale })) };
}

// --- Undo stack (slice 3) ---------------------------------------------------
// The edit history is a stack of specs with the base at index 0; each Claude
// edit pushes, Undo pops to the previous. Pure so the reducer is node-tested.

/** Push a spec onto the history. */
export function pushSpec(stack, spec) {
  return [...(Array.isArray(stack) ? stack : []), spec];
}

/** Step back one edit; returns the trimmed stack and its current (top) spec. */
export function undoStack(stack) {
  const s = Array.isArray(stack) ? stack : [];
  if (s.length <= 1) return { stack: s, current: s[0] ?? null };
  const next = s.slice(0, -1);
  return { stack: next, current: next[next.length - 1] };
}

/** True while there is an edit above the base to undo. */
export function canUndo(stack) {
  return Array.isArray(stack) && stack.length > 1;
}

// --- Editorial styles (amendment) -------------------------------------------
// Four styles the studio chooses between per post, each treating the timetable
// as an object (docs/post-design). The pure layer here is the headline parts,
// the short studio name, the receipt number, and a style-aware auto-fit that
// tightens rows then splits a dense DAY (week is a bounded 7-row/7-col summary
// and never splits; the month grid and a story post never split). Lock screen
// is day only. The renderer draws each layout from the brand spec.

export const POST_STYLES = ["guest_check", "times", "invitation", "lock_screen", "notes", "receipt", "timeline", "retro", "coach"];
export const STYLE_LABELS = {
  guest_check: "Guest Check", times: "The Times", invitation: "Invitation", lock_screen: "Lock screen",
  notes: "Notes", receipt: "Receipt", timeline: "Day planner", retro: "Y2K desktop", coach: "Coach diary",
};

/** The headline, split so the renderer can set the accent-italic word apart.
 *  All classes (the period as the title, capital first letter): "Wednesday's /
 *  This week's / December's" + accent "schedule". Coach mode: "Coach {First} "
 *  + accent period ("today" / "on Wednesday" / "this week" / "this month" /
 *  "in December"), with isToday / isCurrentMonth passed in. */
export function headlineParts({ mode, weekday, monthName, coachFirst, isToday = false, isCurrentMonth = false } = {}) {
  const c = (coachFirst ?? "").trim();
  if (c) {
    const lead = `Coach ${c} `;
    if (mode === "day") return { lead, accent: isToday ? "today" : `on ${weekday || "today"}` };
    if (mode === "month") return { lead, accent: isCurrentMonth ? "this month" : `in ${monthName || "this month"}` };
    return { lead, accent: "this week" };
  }
  const cap = (s) => (s ? s.charAt(0).toUpperCase() + s.slice(1) : s);
  if (mode === "day") return { lead: cap(`${weekday || "today"}'s `), accent: "schedule" };
  if (mode === "month") return { lead: cap(`${monthName || "this month"}'s `), accent: "schedule" };
  return { lead: "This week's ", accent: "schedule" };
}

/** The studio's short name for The Times masthead/headline — the first word. */
export function shortName(name) {
  const s = String(name ?? "").trim();
  return s.split(/\s+/)[0] || s;
}

/** A receipt number from a date: "N° 1109" (month+day), the Guest Check conceit. */
export function receiptNo(isoDate) {
  const [, mm, dd] = String(isoDate ?? "").split("-");
  return `N° ${mm ?? "01"}${dd ?? "01"}`;
}

// Per-style row models (px at scale 1, for a ~1080 square body). A DAY list
// tightens in STEPS down to the style floor, then SPLITS past it (whole classes
// kept, none lost). A WEEK is a bounded summary (guest_check/invitation: one row
// per day; times: a 7-col grid scaled to its tallest column) and never splits.
export const STYLE_FIT = {
  guest_check: { dayBudget: 450, dayRow: 54, weekBudget: 470, weekHeadingRow: 40, weekClassRow: 42, floor: 0.70, steps: [1, 0.9, 0.82, 0.76, 0.72, 0.70], weekKind: "classes" },
  times:       { dayBudget: 560, dayRow: 62, gridRow: 46, weekBudget: 560, floor: 0.68, steps: [1, 0.9, 0.82, 0.76, 0.72, 0.68], weekKind: "grid" },
  invitation:  { dayBudget: 540, dayRow: 54, weekBudget: 520, weekHeadingRow: 44, weekClassRow: 42, floor: 0.70, steps: [1, 0.9, 0.82, 0.76, 0.72, 0.70], weekKind: "classes" },
  lock_screen: { dayBudget: 760, dayRow: 98, floor: 0.70, steps: [1, 0.9, 0.84, 0.78, 0.74, 0.70], weekKind: "none" },
  // Decision 93 (d): the five v5 styles. Each carries its own Story row model
  // (the v5 story rows are taller, not just the same rows with more room).
  // Notes, Receipt and Y2K list every class on its own row (the day is on the
  // row, no heading); Coach diary has a heading per day; Day planner is day only.
  notes:    { dayBudget: 600, dayRow: 56, weekBudget: 600, weekHeadingRow: 0, weekClassRow: 56, floor: 0.72, steps: [1, 0.92, 0.84, 0.78, 0.72], weekKind: "classes",
              story: { dayBudget: 1240, dayRow: 76, weekBudget: 1240, weekHeadingRow: 0, weekClassRow: 76 } },
  receipt:  { dayBudget: 560, dayRow: 44, weekBudget: 560, weekHeadingRow: 0, weekClassRow: 44, floor: 0.75, steps: [1, 0.92, 0.85, 0.8, 0.75], weekKind: "classes",
              story: { dayBudget: 1200, dayRow: 62, weekBudget: 1200, weekHeadingRow: 0, weekClassRow: 62 } },
  timeline: { dayBudget: 800, dayRow: 120, floor: 0.75, steps: [1, 0.9, 0.82, 0.75], weekKind: "none",
              story: { dayBudget: 1300, dayRow: 192 } },
  retro:    { dayBudget: 600, dayRow: 40, weekBudget: 600, weekHeadingRow: 0, weekClassRow: 40, floor: 0.75, steps: [1, 0.92, 0.85, 0.8, 0.75], weekKind: "classes",
              story: { dayBudget: 940, dayRow: 60, weekBudget: 940, weekHeadingRow: 0, weekClassRow: 60 } },
  coach:    { dayBudget: 700, dayRow: 50, weekBudget: 700, weekHeadingRow: 64, weekClassRow: 50, floor: 0.75, steps: [1, 0.92, 0.85, 0.8, 0.75], weekKind: "classes",
              story: { dayBudget: 700, dayRow: 56, weekBudget: 700, weekHeadingRow: 70, weekClassRow: 56 } },
};

/** The five v5 styles (Decision 93 d). */
export const V5_STYLES = ["notes", "receipt", "timeline", "retro", "coach"];

/** Which modes a style offers. Lock screen and Day planner are Day only; the v5
 *  styles never offer Month (the Month grid stays on the first four styles). */
export function styleModes(style) {
  if (style === "lock_screen" || style === "timeline") return ["day"];
  if (V5_STYLES.includes(style)) return ["day", "week"];
  return ["day", "week", "month"];
}

/** Coach diary needs a coach; every other style works for all classes. */
export function styleNeedsCoach(style) {
  return style === "coach";
}

/** The icon for a class on the Day planner, from words in its name: flame for
 *  Burn, bolt for Power, leaf for Flow, sparkle for Sculpt, sun otherwise. */
export function classIcon(name) {
  const n = String(name ?? "").toLowerCase();
  if (/\bburn\b/.test(n)) return "flame";
  if (/\bpower\b/.test(n)) return "bolt";
  if (/\bflow\b/.test(n)) return "leaf";
  if (/\bsculpt\b/.test(n)) return "sparkle";
  return "sun";
}

/** A class's format word, lower case: the known keyword (burn, power, flow,
 *  sculpt), else the last word of its name that is not "reformer"/"class". */
export function classFormat(name) {
  const n = String(name ?? "").toLowerCase();
  for (const k of ["burn", "power", "flow", "sculpt"]) if (new RegExp(`\\b${k}\\b`).test(n)) return k;
  const words = n.split(/[^a-z0-9]+/).filter((w) => w && w !== "reformer" && w !== "class");
  return words[words.length - 1] || "class";
}

/** Minutes after midnight from a studio-clock string ("8:00 PM", "20:00"), or null. */
export function clockMinutes(t) {
  const m = /^\s*(\d{1,2}):(\d{2})\s*(AM|PM)?/i.exec(String(t ?? ""));
  if (!m) return null;
  let h = Number(m[1]) % (m[3] ? 12 : 24);
  if (m[3] && m[3].toUpperCase() === "PM") h += 12;
  return h * 60 + Number(m[2]);
}

const WEEKDAY_LINES = ["slow sunday", "new week, new me", "keep it going", "midweek reset", "almost there", "friday feeling", "weekend mode"];

/** The handwritten "dear diary" line for a day on the Coach diary: "last one" on
 *  the final day shown; else "{format} night" from the last class when it starts
 *  at 18:00 or later; else "early start" when the first class is before 9:00;
 *  else a short weekday line. Returned without the "dear diary, " lead. */
export function diaryLine(day, { isLast = false } = {}) {
  if (isLast) return "last one";
  const cls = (day?.classes ?? []);
  const last = cls[cls.length - 1];
  const lastMin = clockMinutes(last?.time);
  if (last && lastMin != null && lastMin >= 18 * 60) return `${classFormat(last.name)} night`;
  const firstMin = clockMinutes(cls[0]?.time);
  if (firstMin != null && firstMin < 9 * 60) return "early start";
  const dow = day?.date ? parse(day.date).getUTCDay() : 1;
  return WEEKDAY_LINES[dow];
}

/** The booking deadline line from the flex deadline settings:
 *  "book by 8:00 PM the night before" (previous_day_at), "book 12 hours before"
 *  (hours_before), or null when the studio has neither. */
export function bookingLine({ mode, time, hours } = {}) {
  if (mode === "previous_day_at" && time) return `book by ${time} the night before`;
  if (mode === "hours_before" && Number(hours) > 0) {
    const h = Number(hours);
    return `book ${h} ${h === 1 ? "hour" : "hours"} before`;
  }
  return null;
}

/** The flex reminder line for Y2K: "needs 2 by 8:00 PM the night before" or
 *  "needs 2, 12 hours before"; null when no flex minimum. */
export function flexReminder(flexMin, { mode, time, hours } = {}) {
  const n = Number(flexMin);
  if (!Number.isFinite(n) || n < 1) return null;
  if (mode === "previous_day_at" && time) return `needs ${Math.floor(n)} by ${time} the night before`;
  if (mode === "hours_before" && Number(hours) > 0) return `needs ${Math.floor(n)}, ${hours} ${Number(hours) === 1 ? "hour" : "hours"} before`;
  return `needs ${Math.floor(n)} to run`;
}

/** The Day planner tier chip, the member chip words without animation
 *  (Decision 22 (h)): "Always runs" for core/always; for flex, "Spots open" when
 *  nobody has paid yet (needs equals the minimum), "{n} more to go" otherwise,
 *  "✓ Class confirmed" once it has reached its minimum. */
export function tierChip(c, flexMin) {
  if (!c || c.tier !== "flex") return { text: "Always runs", kind: "core" };
  const n = Number(c.needs);
  if (!Number.isFinite(n) || n <= 0) return { text: "✓ Class confirmed", kind: "core" };
  return { text: n >= Number(flexMin) ? "Spots open" : `${n} more to go`, kind: "flex" };
}

/** The text drawn where a logo would go when none is uploaded: the studio name
 *  (set in the display serif). Null when there is a logo. */
export function logoFallback(logo, studioName) {
  return logo ? null : String(studioName ?? "").trim() || null;
}

/** The coach photo is always cover-fit and anchored to the top, so a face is
 *  never cut. Square: a column down the left; Story: across the top half. */
export function coachPhotoBox(format) {
  const base = { objectFit: "cover", objectPosition: "center top" };
  return format === "story"
    ? { ...base, left: 0, top: 0, width: 1080, height: 1000 }
    : { ...base, left: 0, top: 0, width: 400, height: 1080 };
}

/** A class name as Receipt and Y2K print it (as in the v5 designs): a leading
 *  "Reformer " dropped ("Reformer Burn" -> "Burn"); any other name unchanged. */
export function shortClass(name) {
  const s = String(name ?? "").trim();
  const t = s.replace(/^reformer\s+/i, "");
  return t || s;
}

/** The Y2K date: "01.12.26" from an ISO date. */
export function retroDate(isoDate) {
  const [y, m, d] = String(isoDate ?? "").split("-");
  return `${d ?? "01"}.${m ?? "01"}.${(y ?? "2026").slice(2)}`;
}

/** The Day planner week strip: the seven days (Mon..Sun) of the day's week,
 *  each { dow: "mon", day: 1, on: boolean }. */
export function weekStrip(isoDate) {
  const mon = mondayOf(isoDate);
  const names = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"];
  return names.map((dow, i) => {
    const d = addDays(mon, i);
    return { dow, day: Number(d.split("-")[2]), on: d === isoDate };
  });
}

/** The flattened per-class week rows a style renders in Week mode: one group per
 *  day (its label) with its classes carrying a tier icon, time, name and coach.
 *  In Coach mode the "with {coach}" is dropped (the whole post is one coach). */
export function weekRows(days, { coachMode = false } = {}) {
  return (Array.isArray(days) ? days : []).map((d) => ({
    label: d.label,
    classes: (d.classes || []).map((c) => ({
      icon: c.tier === "core" ? "✦" : "○",
      time: c.time,
      name: c.name,
      coach: coachMode ? "" : (c.coach ? `with ${c.coach}` : ""),
      spots_left: c.spots_left,
      needs: c.needs ?? null,
    })),
  }));
}

/** True iff any class on these days is not core (a flex class is on the page) —
 *  the "✦ = always runs" legend shows only then. */
export function anyFlex(days) {
  return (Array.isArray(days) ? days : []).some((d) => (d.classes || []).some((c) => c.tier !== "core"));
}

/** px of the per-class week body for a style: a heading per day + a row per class. */
function weekClassesHeight(list, p) {
  return list.reduce((n, d) => n + p.weekHeadingRow + (d.classes?.length ?? 0) * p.weekClassRow, 0);
}

/** The largest step at which `h` fits `budget`, else the floor with fits:false. */
export function stepFit(h, budget, steps, floor) {
  for (const s of steps) if (h * s <= budget) return { scale: s, fits: true };
  return { scale: floor, fits: false };
}

/** Title case for a class name on the Lock screen: "Reformer Sculpt", never all
 *  caps. Lowercases, then capitalises the first letter of each word. */
export function titleCase(s) {
  return String(s ?? "").toLowerCase().replace(/\b[a-z]/g, (ch) => ch.toUpperCase());
}

/** Drop a single leading zero from a clock string: "06:00" -> "6:00", while
 *  "12:00" and "7:00" are unchanged. Used for the lock-screen clock. */
export function stripLeadingZero(t) {
  return String(t ?? "").replace(/^0(?=\d)/, "");
}

/** The render plan for an editorial style: pages (each with its days, part and
 *  scale). The month grid is always one page. A story post gets 840 px more body
 *  room and splits like square past that (Week by whole days, Day by classes).
 *  Lock screen (day only) is fixed pages of 3 cards (square) / 5 (story), in time
 *  order, no scaling. The Times week is a grid that never splits. */
export function editorialPlan({ days, mode, format, style } = {}) {
  const list = Array.isArray(days) ? days : [];
  const base = STYLE_FIT[style] || STYLE_FIT.invitation;
  // A v5 style has its own Story row model; the first four add 840 px of room.
  const p = format === "story" && base.story ? { ...base, ...base.story } : base;
  const single = (d, scale) => ({ pages: [{ days: d, part: 1, parts: 1, scale }] });
  if (list.length === 0) return single(list, 1);
  if (mode === "month") return single(list, 1);           // month is always one page

  // A story post is taller: give every budget 840 px more room before splitting.
  const add = format === "story" && !base.story ? 840 : 0;

  // Lock screen (day only): fixed pages of N cards in time order, no scaling —
  // 3 per square page, 5 per story page.
  if (style === "lock_screen") {
    const day = list[0];
    if (!day || !(day.classes?.length)) return single(list, 1);
    const per = format === "story" ? 5 : 3;
    const chunks = [];
    for (let i = 0; i < day.classes.length; i += per) {
      const slice = day.classes.slice(i, i + per);
      chunks.push([{ ...day, classes: slice, count: slice.length }]);
    }
    const parts = chunks.length;
    return { pages: chunks.map((d, i) => ({ days: d, part: i + 1, parts, scale: 1 })) };
  }

  if (mode === "week") {
    const weekBudget = p.weekBudget + add;
    if (p.weekKind === "grid") {
      const maxCol = list.reduce((m, d) => Math.max(m, d.classes?.length ?? 0), 0);
      const h = 60 + maxCol * p.gridRow;      // the tallest column; the grid never splits
      return single(list, stepFit(h, weekBudget, p.steps, p.floor).scale);
    }
    // weekKind "classes": a heading per day + a row per class. Tighten in steps;
    // past the floor, split into parts by WHOLE DAYS (a day's classes stay together).
    const fit = stepFit(weekClassesHeight(list, p), weekBudget, p.steps, p.floor);
    if (fit.fits) return single(list, fit.scale);
    const cap = weekBudget / p.floor;
    const pages = [];
    let cur = [];
    for (const d of list) {
      const dH = p.weekHeadingRow + (d.classes?.length ?? 0) * p.weekClassRow;
      if (cur.length && weekClassesHeight(cur, p) + dH > cap) { pages.push(cur); cur = []; }
      cur.push(d);
    }
    if (cur.length) pages.push(cur);
    const parts = pages.length;
    return { pages: pages.map((dd, i) => ({ days: dd, part: i + 1, parts, scale: stepFit(weekClassesHeight(dd, p), weekBudget, p.steps, p.floor).scale })) };
  }

  // day: tighten in steps, then split the classes across parts.
  const dayBudget = p.dayBudget + add;
  const day = list[0];
  const n = day?.classes?.length ?? 0;
  const fit = stepFit(n * p.dayRow, dayBudget, p.steps, p.floor);
  if (fit.fits || !day) return single(list, fit.scale);
  const per = Math.max(1, Math.floor((dayBudget / p.floor) / p.dayRow));
  const pages = [];
  for (let i = 0; i < day.classes.length; i += per) {
    const slice = day.classes.slice(i, i + per);
    pages.push([{ ...day, classes: slice, count: slice.length }]);
  }
  const parts = pages.length;
  return { pages: pages.map((d, i) => ({ days: d, part: i + 1, parts, scale: stepFit(d[0].classes.length * p.dayRow, dayBudget, p.steps, p.floor).scale })) };
}

// Decision 22(f): the posts legend once a flex class is on the page, and the note
// on a flex row one booking short. flexMin is the studio's flex minimum (Settings
// → Guarantees); never a typed number, so with none the legend is left out.
export function flexLegend(flexMin) {
  const n = Number(flexMin);
  if (!Number.isFinite(n) || n < 1) return null;
  return `✦ always runs · ○ needs ${Math.floor(n)} to run`;
}

/** "1 more to go" on a flex class one booking short, else null (22 (h)). */
export function needsNote(c) {
  return c && c.needs === 1 ? "1 more to go" : null;
}
