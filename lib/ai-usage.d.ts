// Types for lib/ai-usage.mjs (Decision 150).
export type AiUsage = {
  cap_cents: number; spent_micros: number; calls: number; month: string;
  resumes_on: string; paused: boolean; can_change: boolean;
};
export function usageLine(u: AiUsage | null): { text: string; note: string | null; paused: boolean } | null;
export const CAP_MESSAGE: string;
export function capCents(v: unknown): number | null;
