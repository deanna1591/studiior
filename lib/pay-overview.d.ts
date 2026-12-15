export type OverviewMonth = {
  month: string; total_cents: number; paid_classes: number; average_cents: number | null;
  ran_cents: number; holding_cents: number; private_cents: number; other_cents: number;
};
export type OverviewRow = {
  month: string; instructor_id: string; name: string; total_cents: number; paid_classes: number; average_cents: number | null;
};
export type Projection = {
  classes: number; expected_paid: number; no_coach: number; no_rate: number; remaining_cents: number; projected_cents: number;
};
export type Share = {
  month: string; pay_cents: number; income_cents: number; pct: number | null; sources: { label: string; cents: number }[];
};
export type PayOverview = {
  currency: string; this_month: string; today: string;
  months: OverviewMonth[]; rows: OverviewRow[]; projection: Projection; share: Share[];
};
export type PeriodTotals = {
  currency: string; total_cents: number; paid_classes: number; average_cents: number | null;
  coaches: { instructor_id: string; total_cents: number; paid_classes: number; taught: number; holding: number; average_cents: number | null }[];
};
export type LegendItem = { id: string; name: string; colour: string };
export type Bar = { month: string; total: number; parts: (LegendItem & { cents: number })[] };
export const COACH_COLOURS: string[];
export const OTHER_COLOUR: string;
export const OTHER_NAME: string;
export function monthName(iso: string, short?: boolean): string;
export function chartCoaches(rows: OverviewRow[]): { shown: LegendItem[]; hasOther: boolean };
export function chartBars(months: OverviewMonth[], rows: OverviewRow[]): { bars: Bar[]; legend: LegendItem[]; max: number };
export function changeFrom(nowCents: number, beforeCents: number): { diff: number; pct: number | null; word: "more" | "less" | "same" };
export function projectionNotes(p: Projection): string[];
export function coachCounts(c: { taught: number; holding: number }): string;
