// Types for the pure Decision 124 helper in lib/plan-change.mjs.
export const REASON_CHIPS: string[];
export function daysBetween(a: string, b: string): number;
export function addDaysIso(iso: string, n: number): string;
export function shortDay(iso: string | null | undefined, todayIso?: string | null): string;
export function longDay(iso: string | null | undefined): string;
export function periodWord(interval: string | null | undefined): string;
export function chargeNote(a: { start: string; ret: string; renewsOn: string; price: string; todayIso?: string | null }):
  { days: number; paidLeft: number; newRenewsOn: string; lines: string[] };
export function freezeProblem(a: { start: string; ret: string; maxDays: number; earliest: string; latest: string; nextAllowed?: string | null }): string | null;
export function planChangeEligible(a: { planType: string | null | undefined; complimentary: boolean; privatePack: boolean; status: string }): boolean;
export function cancelledLine(endIso: string, todayIso?: string | null): string;
export function endsAsAskedLine(endIso: string, todayIso?: string | null): string;
export function switchLine(startIso: string, planName: string, todayIso?: string | null): string;
export function frozenLine(retIso: string): string;
export function foundingLine(cap: number | null | undefined): string | null;
export const REFUSALS: Record<string, string>;
export function refusalSentence(reason: string | null | undefined): string;
