export function boxTicked(fd: FormData): boolean;
export function marketingMetadata(fd: FormData, slug: string | null): { marketing_opt_in?: boolean; marketing_studio?: string };
export function finishBoxDefault(meta: Record<string, unknown> | null | undefined, slug: string | null): boolean;
export function showMarketingSheet(a: { ask: boolean; hasPhone: boolean; needsWaiver: boolean }): boolean;
