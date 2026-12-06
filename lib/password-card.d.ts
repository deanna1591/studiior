export const LINK_METHODS: string[];
export const LATER_KEY: string;
export const PASSWORD_MIN: number;
export const REAUTH_LINE: string;
export const SHORT_LINE: string;
export const LINK_SENT: string;
export const LINK_EMAIL: string;
export function openedByLink(amr: unknown): boolean;
export function hasPasswordMark(meta: unknown): boolean;
export function showPasswordCard(a: { amr: unknown; meta: unknown; later: boolean }): boolean;
export function passwordProblem(pw: unknown): string | null;
export function saveOutcome(error: { code?: string; message?: string } | null | undefined):
  { done: true } | { done: false; line: string };
export function linkRequest(email: unknown): { error: string } | { email: string };
