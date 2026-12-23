type StorageLike = { getItem(key: string): string | null; setItem(key: string, value: string): void };
export function bannerKey(seasonId: string | null | undefined): string;
export function bannerDismissed(storage: StorageLike | null | undefined, seasonId: string | null | undefined): boolean;
export function dismissBanner(storage: StorageLike | null | undefined, seasonId: string | null | undefined): boolean;
