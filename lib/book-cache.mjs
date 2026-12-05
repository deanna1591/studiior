// Decision 126 (b): the Book list kept on the phone, so a tap on Book paints at
// once and the fresh list replaces it when it arrives.
//
// Stored in localStorage (the offline timetable's storage, Decision 127 part 5),
// one entry per studio and member, with the member's last_action (the class
// sheet cache key, Decision 126 item 3). It survives a relaunch. It is dropped
// on any booking made in the app (the studiior:member-changed event), on sign-
// out, and when a different member (or studio) signs in on this phone.
//
// Only what the list paints is kept: the class, its time, the coach, the chip
// state and the member's own booking state. No payment data (no fee owed, no
// checkout or booking ids) and nothing personal. The header's name and photo
// are never stored (they come from memory, see components/member/cached-book).
//
// Pure: storage and the clock are passed in, so test/book-cache.test.mjs drives
// it with fakes.

export const BOOK_CACHE_PREFIX = "studiior.book.v1:";
export const BOOK_CACHE_WHO = "studiior.book.who";

/** The storage key for one studio and member. */
export function bookCacheKey(studioId, memberId) {
  return `${BOOK_CACHE_PREFIX}${studioId}:${memberId}`;
}

// The row fields a cached paint may carry. Anything else is dropped.
const ROW_FIELDS = [
  "id", "classTypeId", "instructorId", "startsAt", "endsAt", "name", "href",
  "startLabel", "endLabel", "durationLabel", "instructor", "room",
  "capacity", "bookedCount", "waitlistCount", "spaces", "heldSeats",
  "imageFocusX", "imageFocusY", "isPeak", "alwaysRuns", "flexState",
  "base", "bookingStatus", "checkedIn", "flexPending", "pendingLabel",
  "waitlistPosition", "waitlistEnabled", "confirmLast", "peakCancelNote",
  "opensOn", "closedLine", "selfCheckinAvailable",
];

/** One row, reduced to what the cached paint shows. */
export function slimRow(row) {
  const out = {};
  for (const k of ROW_FIELDS) if (row[k] !== undefined) out[k] = row[k];
  return out;
}

/** One day's bundle, its rows slimmed. */
export function slimBundle(bundle) {
  if (!bundle) return null;
  return {
    offset: bundle.offset,
    rows: (bundle.rows ?? []).map(slimRow),
    peakLine: bundle.peakLine ?? null,
    closed: bundle.closed ?? null,
    draftMonthLabel: bundle.draftMonthLabel ?? null,
    draftThroughText: bundle.draftThroughText ?? null,
    nextClass: bundle.nextClass ?? null,
  };
}

/** The studio-local calendar date (YYYY-MM-DD) of an instant. */
export function zonedDayKey(ms, timeZone) {
  const p = new Intl.DateTimeFormat("en-CA", {
    timeZone, year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(new Date(ms));
  const get = (t) => p.find((x) => x.type === t)?.value ?? "";
  return `${get("year")}-${get("month")}-${get("day")}`;
}

/**
 * Save the list the page showed. `entry` is
 * { studioId, memberId, version, timeZone, savedAt, view } where `view` is the
 * paint data (the selected day's bundle and the strip). Writes the entry and
 * the who pointer; a different member's entries are cleared first.
 */
export function saveBookCache(storage, entry) {
  if (!storage || !entry?.studioId || !entry?.memberId) return false;
  guardMember(storage, entry.studioId, entry.memberId);
  const value = {
    v: 1,
    studioId: entry.studioId,
    memberId: entry.memberId,
    version: entry.version == null ? "" : String(entry.version),
    timeZone: entry.timeZone,
    dayKey: zonedDayKey(entry.savedAt, entry.timeZone),
    view: { ...entry.view, bundle: slimBundle(entry.view?.bundle) },
  };
  try {
    storage.setItem(bookCacheKey(entry.studioId, entry.memberId), JSON.stringify(value));
    storage.setItem(BOOK_CACHE_WHO, JSON.stringify({ studioId: entry.studioId, memberId: entry.memberId }));
    return true;
  } catch {
    return false;
  }
}

/**
 * The cached list to paint now, or null. Null when nothing is saved, the entry
 * is unreadable, or it was saved on an earlier studio-local day (its "today",
 * past and booking-window lines would be wrong).
 */
export function readBookCache(storage, nowMs) {
  if (!storage) return null;
  try {
    const who = JSON.parse(storage.getItem(BOOK_CACHE_WHO) || "null");
    if (!who?.studioId || !who?.memberId) return null;
    const e = JSON.parse(storage.getItem(bookCacheKey(who.studioId, who.memberId)) || "null");
    if (!e || e.v !== 1 || !e.view?.bundle) return null;
    if (e.studioId !== who.studioId || e.memberId !== who.memberId) return null;
    if (e.dayKey !== zonedDayKey(nowMs, e.timeZone)) return null;
    return e;
  } catch {
    return null;
  }
}

/** Every Book entry and the who pointer, gone. */
export function clearBookCache(storage) {
  if (!storage) return;
  try {
    const keys = [];
    for (let i = 0; i < storage.length; i++) {
      const k = storage.key(i);
      if (k && (k.startsWith(BOOK_CACHE_PREFIX) || k === BOOK_CACHE_WHO)) keys.push(k);
    }
    for (const k of keys) storage.removeItem(k);
  } catch {
    /* storage unavailable: nothing to clear */
  }
}

/** A different member or studio on this phone: drop everything first. */
export function guardMember(storage, studioId, memberId) {
  if (!storage) return false;
  try {
    const who = JSON.parse(storage.getItem(BOOK_CACHE_WHO) || "null");
    if (who && (who.studioId !== studioId || who.memberId !== memberId)) {
      clearBookCache(storage);
      return true;
    }
  } catch {
    clearBookCache(storage);
    return true;
  }
  return false;
}

/** The fresh list's last_action moved: the saved entry is out of date. */
export function dropIfVersionMoved(storage, studioId, memberId, version) {
  if (!storage) return false;
  try {
    const e = JSON.parse(storage.getItem(bookCacheKey(studioId, memberId)) || "null");
    const v = version == null ? "" : String(version);
    if (e && e.version !== v) {
      storage.removeItem(bookCacheKey(studioId, memberId));
      return true;
    }
  } catch {
    /* unreadable: leave it, readBookCache rejects it */
  }
  return false;
}

/**
 * The coach and class photo lookup (member_book_list.photos) applied to rows:
 * each row gets coachAvatar from its instructor and imageUrl from its class
 * type, unless it already carries them.
 */
export function applyPhotos(rows, photos) {
  if (!photos) return rows;
  const coaches = photos.coaches ?? {};
  const types = photos.class_types ?? {};
  return rows.map((r) => ({
    ...r,
    coachAvatar: r.coachAvatar ?? (r.instructorId ? coaches[r.instructorId] ?? null : null),
    imageUrl: r.imageUrl ?? (r.classTypeId ? types[r.classTypeId] ?? null : null),
  }));
}
