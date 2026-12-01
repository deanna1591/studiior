export const BOOKING_CLOSED_LABEL: string;
export function bookingClosed(o: { startsMs: number; cutoffMin: number | null | undefined; nowMs?: number }):
  { closed: boolean; closesMs: number | null };
export function bookingClosedLine(timeLabel: string): string;
