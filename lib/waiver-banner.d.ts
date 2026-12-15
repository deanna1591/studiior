export const WAIVER_BANNER_TEXT: string;
export const WAIVER_BANNER_BUTTON: string;
export function showWaiverBanner(o?: { waiverNeeded?: boolean; bare?: boolean; onWaiverPage?: boolean }): boolean;
export function waiverHref(pathname: string, search?: string): string;
export function waiverReturnWords(next: string | null | undefined): { link: string; going: string };
