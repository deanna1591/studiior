"use client";

/**
 * Decision 128: the member app's side of push, inside the native shell only.
 * The remote member site runs in the Capacitor webview, which exposes the
 * native plugins on window.Capacitor; in a browser or the installed PWA none of
 * this exists and every helper here is a no-op.
 */

import { nativeShell } from "@/lib/native-shell";
import { splitTap } from "@/lib/push-broadcast";

export {
  shouldAsk, ASK_AGAIN_MS, shouldAskCoach, COACH_ASK_LINE, shouldAskFirst, nextNotNow, FIRST_LINES,
  deniedHelp, DENIED_LINE, IOS_SETTINGS_URL, androidSteps,
} from "@/lib/push-ask";

type Listener = { remove(): Promise<void> | void };
export type PushPlugin = {
  checkPermissions(): Promise<{ receive: "granted" | "denied" | "prompt" | "prompt-with-rationale" }>;
  requestPermissions(): Promise<{ receive: "granted" | "denied" | "prompt" | "prompt-with-rationale" }>;
  register(): Promise<void>;
  addListener(event: "registration", fn: (t: { value: string }) => void): Promise<Listener>;
  addListener(event: "registrationError", fn: (e: unknown) => void): Promise<Listener>;
  addListener(
    event: "pushNotificationActionPerformed",
    fn: (a: { notification: { data?: Record<string, unknown> } }) => void,
  ): Promise<Listener>;
};
type Cap = {
  isNativePlatform?: () => boolean;
  getPlatform?: () => string;
  Plugins?: { PushNotifications?: PushPlugin; App?: { getInfo(): Promise<{ version: string }> } };
};

// Decision 127 (a): the one shell check, shared with the install hints.
function cap(): Cap | null {
  if (typeof window === "undefined") return null;
  return nativeShell<Cap>(window);
}

export function pushPlugin(): PushPlugin | null {
  return cap()?.Plugins?.PushNotifications ?? null;
}

export function nativePlatform(): "ios" | "android" | null {
  const p = cap()?.getPlatform?.();
  return p === "ios" || p === "android" ? p : null;
}

export async function appVersion(): Promise<string> {
  try {
    return (await cap()?.Plugins?.App?.getInfo())?.version ?? "";
  } catch {
    return "";
  }
}

// Device-local memory. The token is this phone's; "off" is the Profile switch;
// "notnow" is the sheet's dismissal ({ at, bookings }).
export const KEY_TOKEN = "studiior.push.token";
export const KEY_OFF = "studiior.push.off";
export const KEY_NOTNOW = "studiior.push.notnow";
export const KEY_COACH_NOTNOW = "studiior.push.coachnotnow"; // Decision 128 (a)

// Decision 128 (b): another sheet (the phone number, the waiver card, the coach
// intro) was on screen during this launch, so push waits for the next open.
// sessionStorage lasts one launch of the app.
export const KEY_HELD = "studiior.push.held";
export const HOLD_SELECTOR = "[data-push-hold]";
export function heldThisLaunch(doc: Document): boolean {
  let held = false;
  try { held = sessionStorage.getItem(KEY_HELD) === "1"; } catch { /* nothing remembered */ }
  if (doc.querySelector(HOLD_SELECTOR)) {
    held = true;
    try { sessionStorage.setItem(KEY_HELD, "1"); } catch { /* nothing remembered */ }
  }
  return held;
}
export function store(key: string, value: string | null) {
  try {
    if (value == null) localStorage.removeItem(key); else localStorage.setItem(key, value);
  } catch { /* private mode: nothing remembered */ }
}
export function recall(key: string): string | null {
  try { return localStorage.getItem(key); } catch { return null; }
}

/** Where a tapped push goes: the member host stays in the app; anything else
 *  (a staff reply link) opens in the browser. Only https is followed. */
export function openPushUrl(raw: unknown) {
  if (typeof raw !== "string") return;
  let u: URL;
  try { u = new URL(raw); } catch { return; }
  if (u.protocol !== "https:") return;
  if (u.host === window.location.host) window.location.assign(u.toString());
  else window.open(u.toString(), "_blank");
}

/** Decision 135: a broadcast's link carries its id (?pb=). The tap is recorded
 *  for the member's own row first (briefly, never blocking the open), then the
 *  link opens without the id. Booking pushes carry none and open as before. */
export async function openPushTap(raw: unknown, record: (id: string) => Promise<void>) {
  if (typeof raw !== "string") return;
  const { url, id } = splitTap(raw);
  if (id) {
    await Promise.race([record(id).catch(() => {}), new Promise((r) => setTimeout(r, 1500))]);
  }
  openPushUrl(url);
}

/** Called before sign-out: this phone stops receiving the signed-out person's
 *  pushes. Safe outside the app. */
export function currentToken(): string | null {
  return pushPlugin() ? recall(KEY_TOKEN) : null;
}
