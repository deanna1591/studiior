import type { Deliverable } from "./creator-status";
export type StaffAddRow = {
  id: string; campaign_id: string; campaign_name: string; name: string; instagram_handle: string | null;
  status: string; round: string | null; session_day: string | null; post_due: string | null; insights_due: string | null;
  post_day: string | null; selection_date: string | null; deliverables?: string[] | null;
  insights_step?: boolean;
  post?: Deliverable | null; insights?: Deliverable | null;
};
export type NumberKey = "views" | "reach" | "likes" | "saves" | "shares";
export type Numbers = Record<NumberKey, number | null>;
export type PostFields = { reel_url: string | null; post_url: string | null; posted_on: string; story_path?: string | null };
export type StaffAddFields = { post?: PostFields; insights?: Numbers & { paths: string[] } };
export type StaffAddForm = {
  reel: string; feed: string; postedOn: string; storyPicked: boolean; nums: Record<NumberKey, string>; shots: number; shotsChanged: boolean;
};
export const NUMBER_KEYS: NumberKey[];
export function staffAddParts(row: StaffAddRow): { post: boolean; insights: boolean };
export function staffAddLine(row: StaffAddRow, today: string): string;
export function staffOwes(row: StaffAddRow): boolean;
export function staffAddStart(row: StaffAddRow, today: string): { reel: string; feed: string; postedOn: string; nums: Record<NumberKey, string> };
export function staffAddCheck(row: StaffAddRow, form: StaffAddForm, today: string):
  { ok: false; message: string } | { ok: true; post: PostFields | null; insights: Numbers | null };
