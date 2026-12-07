// Types for the pure Decision 122 helper in lib/plan-breakdown.mjs.

export type LivePlanRow = {
  membership_id: string;
  plan_id: string;
  plan_name: string;
  plan_type: string;
  status: string;
  credits_remaining: number | null;
  unlimited: boolean;
  expires_on: string | null;
  renews_on: string | null;
  frozen: boolean;
  freeze_end: string | null;
  usable: boolean;
  used_first: boolean;
  position: number;
  complimentary: boolean;
  auto_renew: boolean;
  price_cents: number;
  currency: string;
  billing_interval: string | null;
  created_at: string;
  [k: string]: unknown;
};

export type BreakdownRow<T extends LivePlanRow = LivePlanRow> = T & {
  classesLabel: string;
  dateLabel: string;
  usedFirst: boolean;
};

export function shortDate(iso: string | null | undefined, todayIso?: string | null): string;
export function planDateLabel(row: LivePlanRow, todayIso?: string | null): string;
export function planClassesLabel(row: LivePlanRow): string;
export function withoutPlans<T extends LivePlanRow>(
  breakdown: { rows: BreakdownRow<T>[]; total: number; unlimited: boolean; totalLabel: string; hasPlans: boolean },
  planIds: string[] | null | undefined,
  todayIso?: string | null,
): { rows: BreakdownRow<T>[]; total: number; unlimited: boolean; totalLabel: string; hasPlans: boolean };
export function planBreakdown<T extends LivePlanRow>(
  rows: T[] | null | undefined,
  todayIso?: string | null,
): { rows: BreakdownRow<T>[]; total: number; unlimited: boolean; totalLabel: string; hasPlans: boolean };
