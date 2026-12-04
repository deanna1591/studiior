// Types for lib/auto-renew.mjs (Decision 131).
export type SavedMethod = { channel?: string | null; brand?: string | null; last4?: string | null } | null;
export type AutoRenewMembership = {
  id: string; plan_name: string; auto_renew: boolean; renews_on: string | null;
  amount_cents: number | null; currency: string; status: string; cancelling: boolean;
  failing: boolean; blocked: boolean; next_try: string | null; pending: boolean;
};
export type MyAutoRenew = {
  enabled: boolean; checkout_save: boolean; method: SavedMethod; relink: boolean;
  invite_open: boolean; memberships: AutoRenewMembership[];
};
export type StaffAutoRenewMembership = {
  id: string; plan_name: string; auto_renew: boolean; next_charge_on: string | null;
  amount_cents: number | null; currency: string; status: string; attempts: number; blocked: boolean;
  last_charge_at: string | null; last_charge_ok: boolean | null; last_charge_note: string | null;
  last_amount_cents: number | null; pending: boolean;
};
export const SAVE_BOX_LABEL: string;
export const REMOVE_CONFIRM: string;
export const INVITE_LINE: string;
export const NO_METHOD_LINE: string;
export function shortDate(iso: string | null | undefined): string;
export function methodLabel(m: SavedMethod): string;
export function methodWord(m: SavedMethod): string;
export function renewsLine(dateIso: string | null | undefined, amount: string | null | undefined): string;
export function failingLine(ms: { blocked?: boolean; failing?: boolean; next_try?: string | null } | null, method: SavedMethod): string;
export function lastChargeLine(
  ms: { last_charge_at?: string | null; last_charge_ok?: boolean | null; last_charge_note?: string | null;
        last_amount_cents?: number | null; amount_cents?: number | null; currency?: string; blocked?: boolean;
        next_charge_on?: string | null } | null,
  tzDate: (iso: string) => string,
  fmt: (cents: number | null | undefined, currency?: string) => string,
): string;
