// Types for the plain-ESM lib/coach-month.mjs (Decision 139 (b)).

export type PublicationRow =
  | { opened_early?: boolean | null; coaches_told_at?: string | null }
  | null | undefined;

export function coachesPending(pub: PublicationRow): boolean;
export function availabilityPublishedLock(pub: PublicationRow): boolean;
export function monthClosedSentence(monthName: string): string;
export function monthKeyInZone(iso: string, timeZone: string): string;
export function monthNameOf(monthKey: string): string;
export function hideClosedMonths<T extends { id: string; starts_at: string }>(
  open: T[], closedMonthKeys: string[], appliedIds: Set<string>, timeZone: string,
): T[];
