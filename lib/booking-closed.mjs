// Decision 100 (c) (2): members see the booking cut-off before they tap. One
// pure rule for the Book list, the week view and the class page; no I/O.
//
// Inside booking_cutoff_minutes before the start (and before the start itself)
// booking is closed; a cut-off of 0 (or none) never closes anything here, the
// class start does that on its own.
export const BOOKING_CLOSED_LABEL = "Booking closed";

export function bookingClosed({ startsMs, cutoffMin, nowMs = Date.now() }) {
  const cut = Number(cutoffMin) || 0;
  if (cut <= 0 || !Number.isFinite(startsMs)) return { closed: false, closesMs: null };
  const closesMs = startsMs - cut * 60000;
  return { closed: nowMs >= closesMs && nowMs < startsMs, closesMs };
}

/** The line beside the disabled button, the time already in the studio clock. */
export function bookingClosedLine(timeLabel) {
  return `Booking closed at ${timeLabel}`;
}
