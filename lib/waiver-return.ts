/**
 * Decision 144 (2): the screen a sign in progress goes back to. Once signed, the
 * page refreshes and its "You've signed" card replaces the form, often before the
 * form's own return step runs, so the card finishes it (waiver-return.tsx). Kept
 * in memory and used once: opening the waiver later, already signed, never sends
 * anyone anywhere.
 */
let signingFor: string | null = null;

export function rememberSigning(next: string | null) { signingFor = next; }
export function isSigningFor(next: string) { return signingFor === next; }
export function takeSigning() { const n = signingFor; signingFor = null; return n; }
