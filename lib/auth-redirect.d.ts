// Types for lib/auth-redirect.mjs (the runtime is ESM JS so `node --test` can
// import it without a TypeScript loader; see the .mjs header).
export function safeNext(next: string | null | undefined): string;
export function buildAuthCallback(memberOrigin: string, next: string | null | undefined): string;
export function confirmDestination(
  sessionOk: boolean,
  claimReason: string | null | undefined,
  next: string | null | undefined,
): string;
export function isCoachNext(next: unknown): boolean;
export function coachReturn(next: unknown): string;
export function memberReturn(path: unknown, search?: unknown): string;
export function memberLoginTarget(path: unknown, search?: unknown): string;
export function isWrappedNext(next: unknown): boolean;
