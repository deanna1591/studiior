export function guestPassesPayload(fd: FormData): { guest_passes_enabled: boolean };
export function friendSettingsCopy(feeCents: number | null | undefined, currency: string): { heading: string; label: string; sentence: string; help: string };
export function friendSavedMessage(on: boolean): string;
export const FRIEND_FEATURE_LABEL: string;
export function firstClassChip(seat: { broughtBy?: string | null; hasPass?: boolean; passHostId?: string | null }): string | null;
