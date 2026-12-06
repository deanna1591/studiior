export type CheckInAnswer = { ok: boolean; reason?: string; message?: string; already?: boolean; distance_m?: number } | null | undefined;
export const SELF_SENTENCES: Record<string, string>;
export const SELF_FALLBACK: string;
export const NOT_BOOKED: string;
export const NOT_RECORDED: string;
export const WAIVER: string;
export function staffRefusal(res: CheckInAnswer, firstName?: string | null): string;
export function selfRefusal(res: CheckInAnswer): string;
export function refused(res: CheckInAnswer): boolean;
