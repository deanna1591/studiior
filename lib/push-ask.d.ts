export const ASK_AGAIN_MS: number;
export function shouldAsk(bookings: number, now: number, notNow: string | null, off: boolean): boolean;
export const COACH_ASK_LINE: string;
export function isCoachPage(pathname: string): boolean;
export function shouldAskCoach(a: { coach: boolean; pathname: string; now: number; notNow: string | null; off: boolean }): boolean;
