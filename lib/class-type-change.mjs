// Decision 42 (c): change class type for this class only. The pure words of the
// popup card, in a .mjs so `node --test` (test/class-type-change.test.mjs)
// reaches them with no bundler. The database (change_occurrence_type) decides;
// these only say it.

/** The confirmation line for a class with bookings. */
export function typeConfirmLine(booked, className) {
  const n = Number(booked) || 0;
  return `${n} booked. They will get a short note that the class is now ${className}.`;
}

/**
 * Decision 42 (c) 3: the members whose plan would not cover the new type, named
 * before the manager confirms. Null when there are none. Bookings are kept.
 */
export function uncoveredLine(names, className) {
  const list = (names ?? []).filter(Boolean);
  if (list.length === 0) return null;
  const who = list.length === 1 ? list[0]
    : `${list.slice(0, -1).join(", ")} and ${list[list.length - 1]}`;
  const one = list.length === 1;
  return `${who}: their ${one ? "plan does" : "plans do"} not cover ${className}. `
    + `${one ? "Their booking is" : "Their bookings are"} kept.`;
}

/** The line after a change. */
export function typeChangedLine(className, notified) {
  const n = Number(notified) || 0;
  if (n === 0) return `This class is now ${className}.`;
  return `This class is now ${className}. ${n} booked ${n === 1 ? "member was" : "members were"} told.`;
}

/** The card shows only for a class that has not started and is not cancelled or private. */
export function canChangeType({ cancelled, isPrivate, startsAtMs }, nowMs = Date.now()) {
  return !cancelled && !isPrivate && typeof startsAtMs === "number" && startsAtMs > nowMs;
}
