export type ImportRow = {
  line: number; name: string; email: string | null; instagram_handle: string | null; instagram_raw: string | null;
  follower_count: number | null; sample_link: string | null; collab_style: string | null; notes: string | null;
  applied_at: string | null; needs_review: boolean; review_reason: string | null;
};
export type ImportReport = {
  rows: ImportRow[];
  duplicates: { line: number; name: string; kept_line: number; by: "email" | "handle" }[];
  review: { line: number; name: string; reason: string | null }[];
  total: number;
};
export function parseCsvText(text: string): string[][];
export const IMPORT_FIELDS: { key: string; label: string; headers: string[] }[];
export const IGNORED_HEADERS: string[];
export function autoMap(headers: string[]): Record<string, number>;
export function normaliseHandle(raw: string | null | undefined): { handle: string | null; flag: string | null };
export function isValidEmail(e: string | null | undefined): boolean;
export function linkChip(raw: string | null | undefined): "TikTok" | "Link" | null;
export function buildImport(table: string[][], mapping: Record<string, number>): ImportReport;
export function monthName(ymd: string): string;
export function dayMonth(ymd: string): string;
export function addDays(ymd: string, n: number): string;
export function localDate(iso: string, timeZone: string): string;
export type Round = { month: string; cap: number; taken: number; opens_on: string };
export function roundView(rounds: Round[], today: string): { months: string[]; lines: string[] };
export type CreatorStep = { key: string; label: string; done: boolean; when: string | null };
export function creatorSteps(c: {
  booking: { status: string; starts_at: string } | null;
  posting_days?: number; insights_days?: number; selection_day?: number; links_only_from?: string | null;
  deliverables?: string[] | null;
  progress?: { post_day?: string | null; insights_due?: string | null; insights_step?: boolean;
               round?: string | null; selection_date?: string | null;
               post?: { first_submitted_at: string | null } | null;
               insights?: { first_submitted_at: string | null } | null } | null;
}, timeZone: string): CreatorStep[];
export function ordinal(n: number): string;
export function deliverablesNames(list: string[] | null | undefined): string;
export function deliverablesWords(list: string[] | null | undefined): string;
export function winnersWords(n: number | null | undefined): string;
export const LINK_PLACEHOLDER: string;
export function studioDayMonth(iso: string, timeZone: string): string;
export function roundsSinceStart<T extends { month: string }>(rounds: T[] | null | undefined, createdAt: string | null | undefined, timeZone: string): T[];
export const STATUS_LABEL: Record<string, string>;
export const CREATOR_REASONS: Record<string, string>;
export function creatorSessionState(a: { confirmed: boolean; waitingFor: number | null }): string | null;
export const CANCEL_CLOSED: string;
export function sessionCancel(booking: { status: string; cancel_by?: string | null } | null | undefined, nowIso: string):
  { canCancel: boolean; closed: boolean; cancelBy: string | null } | null;
export const ADD_CREATOR_SENTENCES: { name: string; handle: string; email: string; followers: string };
export type AddCreatorFields = {
  name: string; instagram_handle: string | null; email: string;
  sample_link: string | null; collab_style: string | null; notes: string | null; follower_count: string | null;
};
export function validateAddCreator(f: Record<string, unknown>): {
  ok: boolean; values: AddCreatorFields; errors: Partial<Record<keyof AddCreatorFields, string>>;
};
