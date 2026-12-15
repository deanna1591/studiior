import type { Deliverable } from "./creator-status";
export type StaffAddRow = {
  id: string; campaign_id: string; campaign_name: string; name: string; instagram_handle: string | null;
  status: string; round: string | null; session_day: string | null; post_due: string | null;
  post_day: string | null; selection_date: string | null; deliverables?: string[] | null;
  post?: Deliverable | null;
};
export type PostFields = { reel_url: string | null; post_url: string | null; posted_on: string; story_path?: string | null };
export type StaffAddFields = { post?: PostFields };
export type StaffAddForm = {
  reel: string; feed: string; postedOn: string; storyPicked: boolean;
};
export function staffAddOpen(row: StaffAddRow): boolean;
export function staffAddLine(row: StaffAddRow, today: string): string;
export function staffOwes(row: StaffAddRow): boolean;
export function staffAddStart(row: StaffAddRow, today: string): { reel: string; feed: string; postedOn: string };
export function staffAddCheck(row: StaffAddRow, form: StaffAddForm, today: string):
  { ok: false; message: string } | { ok: true; post: PostFields | null };
