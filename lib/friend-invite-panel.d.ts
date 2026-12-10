export function friendFeeDue(state: string | null | undefined): boolean;
export function friendSeatLive(s: { status?: string | null; classStatus?: string | null; startsAt?: string | null; now?: number }): boolean;
export function friendPanelShown(s: { hasFriendSeat: boolean; hasAccount: boolean; seatLive: boolean; feeDue: boolean }): boolean;
export function friendInvitePanel(p: {
  first?: string | null; host?: string | null; className?: string | null; dateLabel?: string | null;
  hasAccount: boolean; accountDateLabel?: string | null; feeText?: string | null; seatLive: boolean; feeDue: boolean;
}): { title: string; story: string; account: string; fee: string | null; showResend: boolean; resendLabel: string };
export function friendResendMessage(r: { ok?: boolean; email?: string; message?: string } | null | undefined): { ok: boolean; message: string };
