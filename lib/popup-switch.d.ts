export type SwitchState<T> = {
  shown: T; saved: T; pending: boolean; message: string | null; error: boolean; confirm: string | null;
};
export type SwitchOutcome<T> =
  | { kind: "ok"; value?: T; message?: string | null }
  | { kind: "confirm"; message: string }
  | { kind: "refused"; message?: string };
export const REFUSED: string;
export function switchInit<T>(value: T): SwitchState<T>;
export function switchBegin<T>(s: SwitchState<T>, next: T): SwitchState<T>;
export function switchSettle<T>(s: SwitchState<T>, outcome: SwitchOutcome<T> | null | undefined): SwitchState<T>;
export function switchDismiss<T>(s: SwitchState<T>): SwitchState<T>;
export function visibilityOutcome(res: { ok: true; hidden: boolean } | { ok: false; message: string } | null): SwitchOutcome<boolean>;
export function alwaysRunsOutcome(res: { ok: boolean; message: string } | null): SwitchOutcome<boolean>;
export function dayTierOutcome(res: { ok: boolean; message: string; confirm?: boolean } | null): SwitchOutcome<boolean>;
export function creatorOutcome(res: { ok: boolean; message: string; confirm?: boolean } | null): SwitchOutcome<string | null>;
export type FreeFirstShape = { override: "open" | "closed" | null; effectiveOpen: boolean; rulesOpen: boolean; reason: string | null };
export function freeFirstOutcome(
  res: { ok: true; effectiveOpen: boolean; override: "open" | "closed" | null; why: string } | { ok: false; message: string } | null,
  before: FreeFirstShape): SwitchOutcome<FreeFirstShape>;
export function freeFirstOptimistic(before: FreeFirstShape, value: "open" | "closed" | null): FreeFirstShape;
