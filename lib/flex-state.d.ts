export function flexStateChip(a: {
  flex: boolean; status: string; cancellationCause?: string | null; committed: boolean;
  reachedMinimum: boolean; paid: number; unpaid: number; minimum: number | null;
}): { kind: "count" | "running" | "not_running" | "none"; text: string };
export function cancellationCauseLabel(cause: string | null | undefined): string | null;
export type MemberChip = { label: string; tone: "core" | "confirmed" | "togo" | "open" | "scarce"; anim: string | null };
export function memberFlexChip(a: {
  tier: string | null | undefined; paid: number | null | undefined; min: number | null | undefined;
  reached?: boolean | null; committed?: boolean | null; bookBy?: string | null; isPrivate?: boolean; hidden?: boolean; short?: boolean;
}): MemberChip | null;
export function memberClassChip(a: {
  tier: string | null | undefined; paid?: number | null; min?: number | null;
  reached?: boolean | null; committed?: boolean | null; bookBy?: string | null; spots?: number | null;
  isPrivate?: boolean; hidden?: boolean; short?: boolean;
}): MemberChip | null;
