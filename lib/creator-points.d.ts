// Types for lib/creator-points.mjs (Decision 134 (p)).
export type PointKey = "views" | "likes" | "comments" | "shares" | "reposts";
export type PostNumbers = Record<PointKey, number | null>;
export type Parts = Partial<Record<"instagram" | "facebook", Partial<Record<PointKey, number | null>>>>;
export type Reading = PostNumbers & { read_at: string; source: "reader" | "backup" | "studio"; parts: Parts };
export type ReelScore = {
  post_key: string; posted_at: string | null; posted_known: boolean; day7_at: string | null;
  points: number | null; basis: "day7" | "final" | "so_far" | null; used: Reading | null;
  filled: PointKey[]; missing: PointKey[]; latest: Reading | null; last_failed_at: string | null;
  cant_read: boolean; post_cant_read: boolean;
};
export type RoundReads = {
  final_read_on: string; suggest_open: boolean; insights_step: boolean; next_read_on: string | null; reading_now: boolean;
  can_read_now: boolean; read_now_used: boolean;
  last_read: { kind: string; status: "running" | "done" | "failed"; note: string | null; at: string } | null;
};
export const NUMBERS_LINE: string;
export const FORMULA_LINE: string;
export const RULE_LINES: string[];
export const NUMBER_KEYS: PointKey[];
export const NUMBER_LABEL: Record<PointKey, string>;
export function creatorPoints(n: Partial<PostNumbers> | null | undefined): number | null;
export function numberText(v: number | null | undefined): string;
export function pointsText(v: number | null | undefined): string;
export function readTime(iso: string, timeZone: string): string;
export function basisLine(reel: ReelScore | null | undefined, timeZone: string): string | null;
export function gapLine(reel: ReelScore | null | undefined): string | null;
export function partsText(parts: Parts | null | undefined, key: PointKey): string | null;
export function readsLine(round: RoundReads, timeZone: string, dayText: (ymd: string) => string): string;
export function reasonNeeded(rows: { id: string; list: string; place: number | null }[], pickedIds: Iterable<string>, winnersPerRound: number): boolean;
export function typedNumbers(raw: Partial<Record<PointKey, string>>): { ok: false; message: string } | { ok: true; numbers: PostNumbers };
