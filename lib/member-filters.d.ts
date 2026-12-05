export const LINK_FILTER_LABEL: Record<string, string>;
export const UNKNOWN_FILTER: string;
export function filterFromParams(params: { filter?: string | null; band?: string | null } | null | undefined): string;
export function filterChip(
  filter: string, filterKnown: boolean | null | undefined, total: number | null | undefined,
): { label: string; count: number | null; unknown: boolean } | null;
