export const LINK_FILTER_LABEL: Record<string, string>;
export const UNKNOWN_FILTER: string;
export const APP_FILTER_LABEL: Record<string, string>;
export function feeWaivedRows<R extends { id: string; reservation_fee_waived?: boolean | null }>(rows: R[] | null | undefined, testIds: string[] | null | undefined): R[];
export function filterFromParams(params: { filter?: string | null; band?: string | null; plan?: string | null } | null | undefined): string;
export function filterChip(
  filter: string, filterKnown: boolean | null | undefined, total: number | null | undefined,
): { label: string; count: number | null; unknown: boolean } | null;
