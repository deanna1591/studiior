export const SWITCH_OFF_WARNING: string;
export const SWITCH_OFF_CONFIRM_LABEL: string;
export const SWITCH_OFF_KEEP_LABEL: string;
export function creatorSwitchOutcome(
  res: { ok?: boolean; reason?: string; decided?: string } | null | undefined,
  on: boolean,
): { ok: boolean; confirm: boolean; cancelled: boolean; message: string };
