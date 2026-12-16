export const SITUATION_LABEL: Record<string, string>;
export function situationLabel(audience: unknown, picked?: string | null): string;
export type OneOffRow = {
  id: string; subject: string; status: string; audience: unknown;
  updated_at: string | null; scheduled_for: string | null; sent_at: string | null; recipient_count: number | null;
};
export function groupCampaigns<T extends { status: string; updated_at?: string | null; scheduled_for?: string | null; sent_at?: string | null }>(
  rows: T[] | null | undefined): { drafts: T[]; scheduled: T[]; sent: T[] };
export const AFTER_DAYS: number;
export function sentStats(
  campaign: { sent_at?: string | null; scheduled_for?: string | null },
  recipients: { member_id: string; status: string | null }[],
  bookings: { member_id: string; booked_at: string | null }[],
  payments: { member_id: string; paid_at: string | null }[],
): { sent: number; delivered: number; booked: number; bought: number };
