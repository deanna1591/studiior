export type PlanLabel = "earning" | "even" | "losing" | "idle" | "early";
export type PlanSlotRow = {
  dow: number; hr: number; type_key: string; type_name: string; n_weeks: number; sched: number; ran: number; seats: number;
  free_seats: number; new_people: number; income_cents: number; pay_cents: number; holding_cents: number; costed: number;
  per_class_cents: number | null; per_month_cents: number; label: PlanLabel;
};
export type PlanMoveSlot = {
  dow: number; hr: number; type_key: string; type_name: string; n_weeks?: number; empty_weeks?: number | null; booked?: number | null;
  free_seats?: number | null; window_ran?: number; window_seats?: number;
};
export type PlanMove = {
  rank: number; kind: "swap" | "move" | "type"; key: string; gain_cents: number; a: PlanMoveSlot; b: PlanMoveSlot;
  first: string; last: string; count: number; dates: string[];
};
export type PlanDone = { at: string; kind: "swap" | "move" | "type"; a: PlanMoveSlot; b: PlanMoveSlot; count: number; first: string; last: string; who: string | null };
export type ClassPlan = {
  currency: string; week: string; from: string | null; to: string | null; holding_fee_cents: number;
  totals: { weeks: number; slots: number; sched: number; ran: number; seats: number; free_seats: number; new_people: number;
            income_cents: number; pay_cents: number; holding_cents: number };
  slots: PlanSlotRow[]; moves: PlanMove[]; coming: { week: string; classes: number; core: number }[]; done: PlanDone[];
};
type F = "12h" | "24h";
type Money = (cents: number) => string;
export const PLAN_LABEL: Record<PlanLabel, string>;
export function typeWords(name: string | null | undefined): string;
export function planSlot(slot: { dow: number; hr: number; type_name: string }, format?: F): string;
export function planDate(d: string | null | undefined): string;
export function moveTitle(m: Pick<PlanMove, "kind" | "a" | "b">, format?: F): string;
export function moveReason(m: PlanMove, o?: { money?: Money; format?: F; holding?: number }): string;
export function moveScope(m: PlanMove, from?: string | null): string;
export function moveTells(m: Pick<PlanMove, "kind">): string;
export function moveButton(m: Pick<PlanMove, "kind">): string;
export function planDone(d: PlanDone, format?: F): string;
export function slotLine(s: PlanSlotRow): string;
export function comingLine(weeks: ClassPlan["coming"]): string | null;
export function hideCoreNote(money: Money, holding: number): string;
export function coreCostNote(money: Money, holding: number): string;
