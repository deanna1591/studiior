export function nativeShell<T = unknown>(win: unknown): T | null;
export function isNativeShell(win: unknown): boolean;
export function showInstallHint(s: { native: boolean; dismissed: boolean; standalone: boolean }): boolean;
