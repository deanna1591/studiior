// Decision 139 (b): a month opened early, coaches not yet told.
//
// One rule, used by the coach availability page, the coach open-classes screen
// and the staff app's Open shifts screen. The database is the boundary
// (month_coaches_pending in submit_availability, instructor_open_classes,
// apply_for_shift, accept_cover, cover_available_to); this only decides what a
// screen shows. Plain ESM so node --test can read it.

/** True for a schedule_publications row opened early whose coaches are not told. */
export function coachesPending(pub) {
  return !!pub && pub.opened_early === true && !pub.coaches_told_at;
}

/**
 * Decision 46's lock on the coach availability form. A published month is
 * locked, except (139 (b) part 10) a month opened early with coaches not yet
 * told, which is treated as not published for availability only.
 */
export function availabilityPublishedLock(pub) {
  return !!pub && !coachesPending(pub);
}

/** The refusal sentence, the same words the database raises. */
export function monthClosedSentence(monthName) {
  return `${monthName}'s classes open to coaches soon. You will get your schedule by email.`;
}

/** "YYYY-MM-01" for an instant, in the studio's zone. */
export function monthKeyInZone(iso, timeZone) {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone, year: "numeric", month: "2-digit",
  }).formatToParts(new Date(iso));
  const y = parts.find((p) => p.type === "year")?.value;
  const m = parts.find((p) => p.type === "month")?.value;
  return `${y}-${m}-01`;
}

/** "January" for a "YYYY-MM-01" month key. */
export function monthNameOf(monthKey) {
  return new Intl.DateTimeFormat("en-GB", { month: "long", timeZone: "UTC" })
    .format(new Date(`${monthKey}T00:00:00Z`));
}

/**
 * The staff app's Open shifts list for a coach: classes in a closed month are
 * left out, except one the coach has already asked for (applications already
 * made stay as they are, part 2).
 */
export function hideClosedMonths(open, closedMonthKeys, appliedIds, timeZone) {
  const closed = new Set(closedMonthKeys);
  if (closed.size === 0) return open;
  return open.filter((o) =>
    appliedIds.has(o.id) || !closed.has(monthKeyInZone(o.starts_at, timeZone)));
}
