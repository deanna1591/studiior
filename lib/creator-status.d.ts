import type { ReelScore } from "./creator-points";
export type CreatorStatus =
  | "imported" | "invited" | "signed_in" | "booked" | "attended" | "late_cancelled" | "no_show"
  | "post_due" | "posted" | "insights_due" | "insights_in"
  | "overdue_post" | "overdue_insights"
  | "winner" | "winner_reel_due" | "winner_reel_in" | "winner_overdue" | "prize_ended"
  | "not_selected" | "withdrawn";
export const STATUSES: CreatorStatus[];
export const STATUS_LABEL: Record<string, string>;
export const STATUS_TONE: Record<string, "late" | "done">;
export type Visit = {
  id: string; booking_id: string; class_day: string; class_name: string | null; due_on: string;
  reel_url: string | null; submitted_at: string | null; state: "in" | "due" | "overdue";
};
export type Prize = {
  membership_id: string; credits_left: number; valid_until: string | null; used_up: boolean;
  class_ahead: boolean; withdrawn: boolean;
};
export type Upload = { id: string; kind: "story" | "insight"; path: string; bytes: number };
export type Deliverable = {
  id: string; reel_url?: string | null; post_url?: string | null;
  views?: number | null; reach?: number | null; likes?: number | null; saves?: number | null; shares?: number | null;
  first_submitted_at: string | null; updated_at: string; fix_note: string | null; fix_requested_at: string | null;
  uploads: Upload[]; added_by_studio?: boolean;
};
export type Progress = {
  status: CreatorStatus; today: string; session_day: string | null; post_due: string | null;
  post_day: string | null; insights_due: string | null; selection_date: string | null; locked: boolean;
  insights_step?: boolean;  // Decision 134 (p): false in a links-only round
  deliverables?: string[]; post?: Deliverable | null; insights?: Deliverable | null;
  round?: string | null; carried_from?: string | null; prize?: Prize | null; visits?: Visit[];
};
export function addDays(ymd: string, n: number): string;
export function studioDay(iso: string, timeZone: string): string;
export function selectionDate(sessionDay: string, selectionDayOfMonth?: number): string;
export function monthOf(ymd: string): string;
export function addMonths(month: string, n: number): string;
export function roundOf(a: { decision?: string | null; decision_round?: string | null; round_override?: string | null;
  session_day?: string | null }, closedRounds?: string[]): string | null;
export function prizeStatus(prize: { used_up?: boolean; withdrawn?: boolean } | null,
  visits: { due_on: string; reel_in: boolean }[], today: string): CreatorStatus;
export function creatorProgress(a: {
  decision?: string | null; attended_at?: string | null; post_submitted_at?: string | null;
  insights_submitted_at?: string | null; live?: boolean; missed?: boolean; signed_in?: boolean; invited?: boolean;
  posting_days?: number; insights_days?: number; selection_day?: number;
  decision_round?: string | null; round_override?: string | null; round_override_from?: string | null;
  closed_rounds?: string[]; prize?: { used_up?: boolean; withdrawn?: boolean } | null;
  visits?: { due_on: string; reel_in: boolean }[];
}, now: string, timeZone: string): Progress;
export function shortDay(ymd: string): string;
export function dayShortMonth(ymd: string): string;
export function longMonth(ymd: string): string;
export function dayLongMonth(ymd: string): string;
export function nextReelDue(visits: { reel_url: string | null; due_on: string }[] | undefined, today: string): string | null;
export function runningLine(p: Partial<Progress> | null | undefined): string | null;
export function statusLine(p: Partial<Progress> | null | undefined): string;
export function closedLine(p: Partial<Progress> | null | undefined): string | null;
export const DELIVERABLE_LABEL: Record<string, string>;
export const CSV_HEADERS: string[];
export function creatorCsv(rows: {
  name: string; email: string | null; instagram_handle: string | null; follower_count: number | null;
  status: string; session_starts_at: string | null;
  deliverables?: { post?: Deliverable | null; insights?: Deliverable | null } | null;
}[], timeZone: string): string;
export type LeaderboardRow = {
  id: string; name: string; email: string | null; instagram_handle: string | null; follower_count: number | null;
  member_id: string | null; list: "winner" | "eligible" | "not_eligible" | "moved_on"; status: CreatorStatus;
  ineligible_reason: string | null; score: number | null; note: string | null; scored_at: string | null;
  views: number | null; reach: number | null; likes: number | null; saves: number | null; shares: number | null;
  reel_url: string | null; post_url: string | null; first_submitted_at: string | null; insights_at: string | null;
  round_override: string | null; round_override_from: string | null;
  prize_withdrawn_at: string | null; prize_withdrawn_note: string | null;
  prize: Prize | null; visits: Visit[];
  // Decision 134 (p): the automatic rank.
  place: number | null; points: number | null; reel: ReelScore | null; suggested: boolean;
};
export function compareLeaderboard(a: Partial<LeaderboardRow>, b: Partial<LeaderboardRow>): number;
export function sortLeaderboard<T extends Partial<LeaderboardRow>>(rows: T[]): T[];
export const LIST_LABEL: Record<string, string>;
export const LEADERBOARD_HEADERS: string[];
export function leaderboardCsv(rows: Partial<LeaderboardRow>[], timeZone: string): string;
