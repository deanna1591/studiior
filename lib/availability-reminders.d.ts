export const STATUS_LABEL: Record<string, string>;
export function statusLabel(state: string): string;
export const REMINDER_SENTENCE: string;
export function coachWord(n: number): string;
export function remindLabel(n: number): string;
export function remindConfirm(n: number, month: string): string;
export function remindToast(n: number): string;
export function validPeriod(p: unknown): p is string;
export function coachFormPath(period: string | null | undefined): string;
export function statusDetail(
  coach: { state_at?: string | null; last_reminded_at?: string | null; has_login?: boolean } | null | undefined,
  fmt: (iso: string) => string,
): string;
