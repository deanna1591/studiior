export type DemandRule = "make_core" | "promote" | "flex_it" | "consolidate";
export type DemandAction = "make_core" | "switch_flex" | "hide" | "unhide" | "push";
export type TintLevel = "none" | "empty" | "low" | "mid" | "fills" | "high";
export type TimeFormat = "12h" | "24h";

export type DemandEvidence = {
  n_weeks?: number; flex3?: number; core_empty_paid?: number; zero_weeks?: number; waitlist?: number;
  wanted?: number; wanted_by?: { waitlist?: number; checkout?: number; open?: number; refused?: number };
  avg_booked?: number; free_seats?: number; next_tier?: string | null; holding_week_cents?: number | null;
  merge_into?: { hr: number; type_name: string; avg_booked: number } | null; flex_min?: number;
};
export type DemandWeek = {
  week: string; booked: number; capacity: number; tier: string; coaches: string[]; ran: number; n_classes: number;
  holding_cents: number; holding_empty: number; waitlist: number; checkout: number; open: number; refused: number;
};
export type DemandSlot = {
  dow: number; hr: number; type_key: string; type_name: string; avg_booked: number | null;
  weeks: DemandWeek[];
  launch: { week: string; booked: number; tier: string; capacity: number } | null;
  next: {
    occurrence_id: string; starts_at: string; series_id: string | null; instructor_id: string | null;
    coach: string | null; capacity: number; booked: number; tier: string | null;
    budget: { budget: number; used: number } | null;
    series_days?: number[] | null;
    hidden?: boolean; hidden_until?: string | null;
  } | null;
  rule: DemandRule | null; evidence: DemandEvidence | null;
  done: { action: DemandAction; at: string } | null;
  done_all?: { action: DemandAction; at: string }[];
};
export type DemandDone = {
  action: DemandAction; rule: DemandRule | null; at: string; who: string | null;
  count?: number | null; first?: string | null; last?: string | null;
  slot: { dow: number; hr: number; type_key: string; type_name: string };
};
export type DemandStrip = {
  week: string; is_launch: boolean | null; bookings: number; bookings_prev: number; prev_is_launch: boolean;
  has_prev: boolean; wanted: number; wanted_signals: number; flex_lost_1: number; holding_cents: number;
  holding_classes: number; ran: number; scheduled: number; busiest: { dow: number; hr: number; booked: number } | null;
};
export type DemandOutcome = {
  at: string; action: DemandAction; rule: DemandRule | null;
  slot: { dow: number; hr: number; type_key: string; type_name: string };
  ready: boolean; before: number | null; after: number | null;
  count?: number | null; first?: string | null; last?: string | null;
};
export type DemandLayer = {
  week: string; last_week: string; launch_week: string | null; timezone: string;
  computed_at: string | null; roll_up_ms: number | null; signals_from: string | null; signals_ready: boolean;
  strip: DemandStrip; slots: DemandSlot[];
  actions: { dow: number; hr: number; type_key: string; type_name: string; rule: DemandRule;
             evidence: DemandEvidence; next_occurrence_id: string | null; next_starts_at: string | null }[];
  done_this_week?: DemandDone[];
  outcomes: DemandOutcome[];
};

export function promoteOnly(layer: DemandLayer): DemandLayer;
export const DOW: string[];
export const DOW_LONG: string[];
export const RULES: DemandRule[];
export const RULE_LABEL: Record<DemandRule, string>;
export const TINT_LABEL: Record<TintLevel, string>;
export const ACTION_LABEL: Record<DemandAction, string>;
export function hourLabel(hr: number, format?: TimeFormat): string;
export function slotLabel(slot: { dow: number; hr: number; type_name?: string }, format?: TimeFormat): string;
export function tintLevel(avg: number | null | undefined): TintLevel;
export function ruleSentence(rule: DemandRule | null, ev: DemandEvidence | null,
  opts?: { money?: (cents: number) => string; format?: TimeFormat }): string;
export function stripItems(strip: DemandStrip | null,
  opts?: { signalsReady?: boolean; money?: (cents: number) => string; format?: TimeFormat }):
  { key: string; label: string; value: string; sub: string | null }[];
export function outcomeLine(o: DemandOutcome): string;
export function actionsFor(rule: DemandRule | null, nextTier: string | null | undefined): DemandAction[];
export function pushPrefill(slot: { dow: number; hr: number; type_name?: string },
  opts?: { format?: TimeFormat; freeSeats?: number | null }): { title: string; body: string; link: string };
export function shortDate(at: string, tz?: string): string;
export function doneLabel(at: string, tz?: string): string;
export function doneSummary(n: number): string | null;
export function doneLine(d: DemandDone, opts?: { format?: TimeFormat; tz?: string }): string;
export function doneActions(slot: DemandSlot | null | undefined): { action: DemandAction; at: string }[];
export function seriesScopeNote(slot: { dow: number; hr: number }, seriesDays: number[] | null | undefined,
  format?: TimeFormat): string | null;

export type DemandClass = {
  occurrence_id: string; starts_at: string; date: string; dow: number; hr: number; own: boolean;
  coach: string | null; instructor_id: string | null; booked: number; paid: number; capacity: number;
  tier: string | null; hidden: boolean; late_flex: boolean;
};
export type DemandSlotClasses = {
  occurrence_id: string; timezone: string; week: string; flex_min: number;
  slot: { dow: number; hr: number; type_key: string; type_name: string };
  series_id: string | null; series_days: number[]; one_weekday: boolean; series_tier: string | null;
  series_from: string | null; classes: DemandClass[];
  applied: Partial<Record<DemandAction, string[]>>; done_whole_slot: DemandAction[];
};
export function slotHref(s: { dow: number; hr: number; type_key: string }): string;
export function atTarget(c: DemandClass, action: DemandAction): boolean;
export function appliedThisWeek(c: DemandClass, action: DemandAction, applied: DemandSlotClasses["applied"] | null | undefined): boolean;
export function tickable(c: DemandClass, action: DemandAction, applied: DemandSlotClasses["applied"] | null | undefined): boolean;
export function initialTicks(classes: DemandClass[], action: DemandAction, applied: DemandSlotClasses["applied"] | null | undefined): string[];
export function splitClasses(classes: DemandClass[], opts?: { today?: string; weeks?: number }):
  { main: DemandClass[]; more: DemandClass[]; also: DemandClass[] };
export function alsoLabel(also: DemandClass[]): string | null;
export function actionButtonLabel(action: DemandAction, n: number): string;
export const SERIES_NOTE: string;
export function seriesTickLabel(seriesFrom: string, tz?: string): string;
export function lateFlexLine(booked: number, money?: (cents: number) => string): string;
export function appliedPhrase(action: DemandAction, count: number | null | undefined, first?: string | null, last?: string | null): string;
export function hiddenUntilLine(next: DemandSlot["next"] | null | undefined, tz?: string): string | null;
export function withUnhide(actions: DemandAction[], classes: DemandClass[] | null | undefined): DemandAction[];

export function tierWord(tier: string | null | undefined, guaranteesOn: boolean): string;
export function alwaysRunLine(coach: string, n: number): string;
