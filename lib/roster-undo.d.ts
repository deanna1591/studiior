export function coachCanUndoNoShow(
  member: { checked_in: boolean; booking_status: string } | null | undefined,
  classStarted: boolean,
  finalised: boolean,
): boolean;
