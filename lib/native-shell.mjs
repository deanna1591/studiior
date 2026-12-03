// Decision 127 (a): is this page running inside the native shell (Capacitor)?
// Pure, so the rule is unit-tested; the push code (lib/push-native.ts) and every
// install hint call it, so the two can never disagree. Display mode is NOT used:
// the Capacitor webview reports "browser", the same as a plain tab.

/** The Capacitor object when the page runs in the native app, else null. */
export function nativeShell(win) {
  const c = win?.Capacitor;
  try {
    return c && typeof c.isNativePlatform === "function" && c.isNativePlatform() === true ? c : null;
  } catch {
    return null;
  }
}

/** True only inside the native app. */
export function isNativeShell(win) {
  return nativeShell(win) !== null;
}

/**
 * Whether an "Add to home screen" hint may show. Never inside the native app,
 * whether or not it was dismissed; on the web, only while not dismissed and not
 * already running as an installed (standalone) app.
 */
export function showInstallHint({ native, dismissed, standalone }) {
  if (native) return false;
  return !dismissed && !standalone;
}
