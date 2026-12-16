type F = "12h" | "24h";
type Money = (cents: number) => string;
export type OverviewSpan = {
  from: string; to: string; open_days: number; income_cents: number; pay_cents: number; received_cents: number; signups: number;
  paying: number; intro: number; paid_of: number; paid_n: number; stay_of: number; stay_n: number;
};
export type WeekFlags = { week: string; launch: boolean; running: boolean; holiday: boolean };
export type OwnerWeek = WeekFlags & {
  income_cents: number; pay_cents: number; received_cents: number; signups: number; new: number; active: number; lapsed: number;
  paying: number; paid_of: number; paid_n: number; stay_of: number; stay_n: number;
};
export type Funnel = { from: string; signed: number; booked: number; came: number; bought: number; again: number; bought_not_came: number };
export type PlanMonth = { month: string; total_cents: number };
export type PlanRow = { month: string; key: string; name: string; cents: number; n: number };
export type OwnerOverview = {
  state: "ok" | "empty"; currency: string; today: string; opened_on: string | null; stay_from: string; more: boolean; all: boolean;
  now: OverviewSpan; before: OverviewSpan; weeks: OwnerWeek[]; funnel: Funnel; months: PlanMonth[]; plans: PlanRow[];
};
export type HourCell = {
  dow: number; hr: number; types: string[]; sched: number; ran: number; seats: number; free_seats: number; costed: number;
  income_cents: number; pay_cents: number; booked: number; capacity: number; n_weeks: number; label: "earning" | "even" | "losing" | "idle" | "early";
};
export type OverviewSlot = {
  dow: number; hr: number; type_name: string; net_cents: number; income_cents: number; pay_cents: number; ran: number; sched: number; seats: number; free_seats: number;
};
export type ClassWeek = WeekFlags & { sched: number; ran: number; cancelled: number; coming: number; booked: number };
export type ClassOverview = {
  state: "ok" | "empty"; currency: string; today: string; opened_on: string | null; more: boolean; all: boolean; from: string | null; to: string | null;
  n_weeks: number; hours: HourCell[]; best: OverviewSlot[]; worst: OverviewSlot[]; weeks: ClassWeek[];
};
export type OverviewCard = {
  key: string; label: string; value: string; sub: string; change: string | null; tone?: "loss" | "profit"; trend: (number | null)[];
};
export type Bar = { key: string; total: number; parts: { id: string; name: string; colour: string; value: number }[] };
export const MIN_FOR_RATE: number;
export const MIN_OPEN_DAYS: number;
export function dayName(d: string | null | undefined): string;
export function addDays(d: string, k: number): string;
export function shortMoney(cents: number, money: Money): string;
export function weekNote(w: WeekFlags): string | null;
export function spokenWeeks<T extends WeekFlags>(weeks: T[]): T[];
export function comparison(o: Pick<OwnerOverview, "before">): { ok: boolean; span: string; why: string | null };
export function cards(o: OwnerOverview, money: Money): OverviewCard[];
export function weeklySentence(weeks: OwnerWeek[], money: Money): string;
export function funnelSteps(f: Funnel): { key: string; label: string; n: number; share: number; from: number | null; rate: number | null }[];
export function funnelSentence(f: Funnel): string;
export function membersSentence(weeks: OwnerWeek[]): string;
export function planShort(name: string | null | undefined): string;
export function planBars(months: PlanMonth[], rows: PlanRow[]): { bars: Bar[]; legend: { id: string; name: string; colour: string }[] };
export function plansSentence(months: PlanMonth[], rows: PlanRow[], money: Money): string;
export function heatSentence(o: ClassOverview): string;
export function hourFacts(h: HourCell, money: Money): string[];
export function slotsSentence(o: ClassOverview, money: Money, format?: F): string;
export function bookingsSentence(weeks: ClassWeek[]): string;
export function ranSentence(weeks: ClassWeek[]): string;
