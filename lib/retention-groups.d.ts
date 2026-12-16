export type GroupKey = "often" | "unconverted" | "drifting" | "at_risk" | "expiring" | "lapsed" | "ending";
export const GROUPS: Record<GroupKey, { title: string; who: string; offer: string; ask: string }>;
export const GROUP_KEYS: GroupKey[];
export function groupAction(key: GroupKey): { title: string; do_it: { kind: string; audience: string } };
export type Person = { id: string; name: string; reason: string | null };
export function recipients(list: Person[] | null | undefined): { to: Person[]; out: Person[]; line: string; reasons: { reason: string; who: Person[] }[] };
export type ExtraClass = {
  dow: number; slot_time: string; class_type_id: string; class_name: string; coach: string | null;
  weeks_full: number; weeks_counted: number; waited: number; last_full: string; next_at: string;
  suggestion: {
    date: string; dow: number; day_name: string; time: string; instructor_id: string; coach: string; minutes: number; capacity: number;
    tier: "core" | "flex"; core_held: number; core_budget: number; week_classes: number;
  } | null;
};
type Format = "12h" | "24h";
export function wallTime(hm: string, format?: Format): string;
export function extraTitle(r: ExtraClass, format?: Format): string;
export function extraWhy(r: ExtraClass): string;
export function extraIdea(r: ExtraClass, format?: Format): string;
export function coreNote(s: NonNullable<ExtraClass["suggestion"]>): string;
