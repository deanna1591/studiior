export type CreatorStatus =
  | "imported" | "invited" | "signed_in" | "booked" | "attended" | "no_show"
  | "post_due" | "posted" | "insights_due" | "insights_in"
  | "overdue_post" | "overdue_insights" | "not_selected" | "withdrawn";
export const STATUSES: CreatorStatus[];
export const STATUS_LABEL: Record<string, string>;
export const STATUS_TONE: Record<string, "late" | "done">;
export type Upload = { id: string; kind: "story" | "insight"; path: string; bytes: number };
export type Deliverable = {
  id: string; reel_url?: string | null; post_url?: string | null;
  views?: number | null; reach?: number | null; likes?: number | null; saves?: number | null; shares?: number | null;
  first_submitted_at: string | null; updated_at: string; fix_note: string | null; fix_requested_at: string | null;
  uploads: Upload[];
};
export type Progress = {
  status: CreatorStatus; today: string; session_day: string | null; post_due: string | null;
  post_day: string | null; insights_due: string | null; selection_date: string | null; locked: boolean;
  deliverables?: string[]; post?: Deliverable | null; insights?: Deliverable | null;
};
export function addDays(ymd: string, n: number): string;
export function studioDay(iso: string, timeZone: string): string;
export function selectionDate(sessionDay: string, selectionDayOfMonth?: number): string;
export function creatorProgress(a: {
  decision?: string | null; attended_at?: string | null; post_submitted_at?: string | null;
  insights_submitted_at?: string | null; live?: boolean; missed?: boolean; signed_in?: boolean; invited?: boolean;
  posting_days?: number; insights_days?: number; selection_day?: number;
}, now: string, timeZone: string): Progress;
export function shortDay(ymd: string): string;
export function dayShortMonth(ymd: string): string;
export function longMonth(ymd: string): string;
export function dayLongMonth(ymd: string): string;
export function statusLine(p: Pick<Progress, "status" | "post_due" | "insights_due" | "selection_date"> | null | undefined): string;
export function closedLine(p: Pick<Progress, "locked" | "session_day" | "selection_date"> | null | undefined): string | null;
export const INSTAGRAM_LINK: RegExp;
export function instagramLinkOk(url: string | null | undefined): boolean;
export const BAD_LINK: string;
export const DELIVERABLE_LABEL: Record<string, string>;
export const CSV_HEADERS: string[];
export function creatorCsv(rows: {
  name: string; email: string | null; instagram_handle: string | null; follower_count: number | null;
  status: string; session_starts_at: string | null;
  deliverables?: { post?: Deliverable | null; insights?: Deliverable | null } | null;
}[], timeZone: string): string;
