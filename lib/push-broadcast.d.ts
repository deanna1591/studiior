export const TITLE_MAX: number;
export const BODY_MAX: number;
export const LINK_SENTENCE: string;
export const EM_DASH_WARNING: string;
export const QUIET_LINE: string;
export const DAY_FULL_SENTENCE: string;
export const INSTRUCTORS_HINT: string;
export const TAP_PARAM: string;
export type AudienceKind = "everyone" | "active" | "no_plan" | "free_no_plan" | "campaign" | "plan" | "instructors";
export type LinkKind = "home" | "book" | "plan" | "buy" | "shop" | "messages" | "custom";
export const AUDIENCES: { kind: AudienceKind; label: string; hint?: string }[];
export const LINKS: { kind: LinkKind; label: string }[];
export function countChars(s: unknown): number;
export function broadcastLink(kind: string | null | undefined, value: unknown, origin: string, planIds?: string[] | null): string | null;
export function validateBroadcast(
  input: { title?: string; body?: string; linkKind?: string; linkValue?: string | null },
  origin: string,
  planIds?: string[] | null,
): {
  ok: boolean;
  errors: { title?: string; body?: string; link?: string };
  warnings: string[];
  values: { title: string; body: string; linkKind: string; linkValue: string | null; url: string | null };
};
export function withTap(url: string, id: unknown): string;
export function splitTap(raw: unknown): { url: string; id: string | null };
export function statusLabel(s: string): string;
