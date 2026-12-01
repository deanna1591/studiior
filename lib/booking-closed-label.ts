import { fmtTime } from "@/lib/time";
import { bookingClosed, bookingClosedLine } from "@/lib/booking-closed";

/** Decision 100 (c) (2): "Booking closed at {time}" in studio time when a class
 *  is inside the booking cut-off now, else null (a cut-off of 0 never shows). */
export function bookingClosedLabelFor(
  startsAt: string, cutoffMin: number | null | undefined, timeZone: string, timeFormat: "12h" | "24h",
  nowMs: number = Date.now(),
): string | null {
  const r = bookingClosed({ startsMs: new Date(startsAt).getTime(), cutoffMin, nowMs });
  if (!r.closed || r.closesMs == null) return null;
  return bookingClosedLine(fmtTime(new Date(r.closesMs).toISOString(), timeZone, timeFormat));
}
