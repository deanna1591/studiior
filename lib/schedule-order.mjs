// Decision 143: the one way a screen orders or groups dated rows. Pure, so
// `node --test` runs it (test/schedule-order.test.mjs).
//
// A sort key is a real timestamp, then the row's id. Never a time as written:
// "1:00 PM" sorts before "10:00 AM" as text. A day is the studio's own day,
// never a UTC date. SQL already orders these rows; a screen sorts again only
// after it filters or merges.

const ms = (v) => {
  const n = v instanceof Date ? v.getTime() : typeof v === "string" ? Date.parse(v) : NaN;
  return Number.isFinite(n) ? n : null;
};

/**
 * A new array in start order, ties broken by id. A row whose start cannot be
 * read is kept, after the others.
 * @param get.start row -> ISO timestamp with its offset; default row.starts_at
 * @param get.id    row -> a unique id; default occurrence_id, then id
 */
export function sortByStart(rows, get = {}) {
  const start = get.start ?? ((r) => r.starts_at);
  const id = get.id ?? ((r) => r.occurrence_id ?? r.id);
  return (rows ?? [])
    .map((r) => ({ r, t: ms(start(r)), k: String(id(r) ?? "") }))
    .sort((a, b) => {
      if (a.t !== b.t) return a.t === null ? 1 : b.t === null ? -1 : a.t - b.t;
      return a.k < b.k ? -1 : a.k > b.k ? 1 : 0;
    })
    .map((x) => x.r);
}

/**
 * The first row in start order that has not ended, or null. One in progress
 * counts. A row whose end cannot be read is judged by its start (143 (a)).
 * @param get.end row -> ISO timestamp with its offset; default row.ends_at
 */
export function nextClass(rows, now = new Date(), get = {}) {
  const start = get.start ?? ((r) => r.starts_at);
  const end = get.end ?? ((r) => r.ends_at);
  const t = ms(now);
  return sortByStart(rows, get).find((r) => (ms(end(r)) ?? ms(start(r)) ?? -Infinity) > t) ?? null;
}

/** YYYY-MM-DD of an instant in the studio's time zone, or null. */
export function studioDayKey(at, timeZone) {
  const t = ms(at);
  if (t === null) return null;
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-US", {
    timeZone, year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(new Date(t)).map((x) => [x.type, x.value]));
  return `${p.year}-${p.month}-${p.day}`;
}

/** "Today", "Tomorrow", then "Wed 16 Dec". Both arguments are YYYY-MM-DD. */
export function studioDayLabel(key, todayKey) {
  if (key === todayKey) return "Today";
  const day = (k) => Date.parse(`${k}T12:00:00Z`);
  if (day(key) - day(todayKey) === 86400000) return "Tomorrow";
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-GB", {
    timeZone: "UTC", weekday: "short", day: "numeric", month: "short",
  }).formatToParts(new Date(day(key))).map((x) => [x.type, x.value]));
  return `${p.weekday} ${p.day} ${p.month}`;
}

/**
 * Rows grouped by studio day, days and rows in start order.
 * @param opts.timeZone the studio's time zone, from its settings
 * @param opts.now      the moment "Today" is read from (a Date or ISO string)
 * @param opts.day      row -> the studio day SQL gave it, used only when the
 *                      row's start cannot be read, so no row is ever dropped
 * @returns [{ key, label, items }]
 */
export function groupByStudioDay(rows, opts) {
  const { timeZone, now = new Date(), day, ...get } = opts;
  const start = get.start ?? ((r) => r.starts_at);
  const today = studioDayKey(now, timeZone);
  const by = new Map();
  for (const r of sortByStart(rows, get)) {
    const key = studioDayKey(start(r), timeZone) ?? day?.(r) ?? "";
    if (!by.has(key)) by.set(key, []);
    by.get(key).push(r);
  }
  return [...by.entries()]
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([key, items]) => ({ key, label: key ? studioDayLabel(key, today) : "", items }));
}
