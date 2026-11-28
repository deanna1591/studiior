export type ListBookRoute = "free" | "book" | "checkout";
export function listBookRoute(input?: {
  freeRow?: boolean;
  covered?: boolean;
  deskPayAvailable?: boolean;
  atUnpaidCap?: boolean;
}): ListBookRoute;
export const PAY_ONLINE_REASONS: string[];
export function needsPayOnline(reason: string | null | undefined): boolean;
export const PAY_ONLINE_LABEL: string;
