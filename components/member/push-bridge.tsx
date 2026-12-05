"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { usePathname } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import {
  pushPlugin, nativePlatform, appVersion, shouldAsk, shouldAskCoach, shouldAskFirst, nextNotNow, openPushTap,
  store, recall, heldThisLaunch, KEY_TOKEN, KEY_OFF, KEY_NOTNOW, KEY_COACH_NOTNOW, FIRST_LINES,
} from "@/lib/push-native";
import { pushState, registerPushToken, recordBroadcastTap } from "@/app/member/push-actions";

/**
 * Decision 128 part 3, inside the native app only (renders nothing elsewhere).
 *
 *  - Registers this phone's push token while signed in, on every launch and on
 *    refresh, when the system permission is already granted. Never prompts.
 *  - Decision 128 (b): the first screen after sign-in (Home, /creator,
 *    /instructor) asks once; Not now waits 30 days, a second Not now ends it.
 *    The after-booking and coach-page asks are a second chance only.
 *  - A tapped push opens its link: the member host in the app, anything else
 *    (a staff reply link) in the browser.
 */
export default function PushBridge() {
  const pathname = usePathname();
  // Decision 128 (a): "coach" when asked on the coach side, else the member ask.
  const [ask, setAsk] = useState<{ bookings: number; kind: "member" | "coach" | "creator" } | null>(null);
  const ready = useRef(false);

  // Listeners once per page load. The tap listener is added first so a cold
  // start from a push (the plugin retains that event) is handled.
  useEffect(() => {
    const plugin = pushPlugin();
    if (!plugin || ready.current) return;
    ready.current = true;
    const subs: Promise<{ remove(): unknown }>[] = [
      plugin.addListener("pushNotificationActionPerformed", (a) => { void openPushTap(a?.notification?.data?.url, recordBroadcastTap); }),
      plugin.addListener("registration", async (t) => {
        const platform = nativePlatform();
        if (!platform || !t?.value || recall(KEY_OFF)) return;
        if (await registerPushToken(platform, t.value, await appVersion())) store(KEY_TOKEN, t.value);
      }),
      plugin.addListener("registrationError", () => { /* the switch shows off; nothing else to do */ }),
    ];
    return () => { subs.forEach((s) => s.then((l) => l.remove()).catch(() => {})); ready.current = false; };
  }, []);

  const check = useCallback(async () => {
    const plugin = pushPlugin();
    if (!plugin) return;
    const state = await pushState().catch(() => null);
    if (!state) return; // signed out
    const perm = await plugin.checkPermissions().catch(() => null);
    const off = recall(KEY_OFF) === "1";
    if (perm?.receive === "granted") {
      if (!off) await plugin.register().catch(() => {});
      setAsk(null);
      return;
    }
    if (perm?.receive === "denied") { setAsk(null); return; }
    const path = window.location.pathname;
    const now = Date.now();
    // Decision 128 (b): one sheet at a time. The phone sheet, the waiver card or
    // the coach intro on screen during this launch means push waits for the next open.
    if (heldThisLaunch(document)) { setAsk(null); return; }
    // Decision 128 (b): the first ask, on the first screen after sign-in.
    const first = shouldAskFirst({ pathname: path, coach: state.coach, perm: perm?.receive, notNow: recall(KEY_NOTNOW),
                                   coachNotNow: recall(KEY_COACH_NOTNOW), off, held: false, now });
    if (first) { setAsk({ bookings: state.bookings, kind: first }); return; }
    // The 128 and 128 (a) asks: a second chance only, after a first Not now.
    if (shouldAskCoach({ coach: state.coach, pathname: path, now, notNow: recall(KEY_COACH_NOTNOW), off })) {
      setAsk({ bookings: state.bookings, kind: "coach" });
      return;
    }
    setAsk(!path.startsWith("/instructor") && shouldAsk(state.bookings, now, recall(KEY_NOTNOW), off)
      ? { bookings: state.bookings, kind: "member" } : null);
  }, []);

  useEffect(() => { void check(); }, [pathname, check]);
  useEffect(() => {
    const on = () => { void check(); };
    window.addEventListener("studiior:member-changed", on);
    return () => window.removeEventListener("studiior:member-changed", on);
  }, [check]);

  if (!ask) return null;

  const turnOn = async () => {
    const plugin = pushPlugin();
    setAsk(null);
    if (!plugin) return;
    store(KEY_OFF, null);
    const p = await plugin.requestPermissions().catch(() => null);
    if (p?.receive === "granted") await plugin.register().catch(() => {});
    else remember();
  };
  // One Not now record per side, whichever sheet set it (Decision 128 (b)).
  const remember = () => {
    const key = ask.kind === "coach" ? KEY_COACH_NOTNOW : KEY_NOTNOW;
    store(key, nextNotNow(recall(key), Date.now(), ask.bookings));
  };
  const notNow = () => { remember(); setAsk(null); };

  return (
    <div className="fixed inset-x-0 bottom-0 z-[60] px-3 pb-[max(12px,env(safe-area-inset-bottom))]"
         role="dialog" aria-label="Allow notifications" data-testid="push-ask">
      <div className="m-card mx-auto max-w-md p-5 shadow-lg">
        <p className="m-body text-ink">
          {FIRST_LINES[ask.kind]}
        </p>
        <div className="mt-4 flex gap-2">
          <button type="button" onClick={notNow}
                  className="m-action flex-1 rounded-xl border border-line-2 bg-surface text-[16px] font-medium text-ink">
            Not now
          </button>
          <button type="button" onClick={turnOn} style={accentSolid()}
                  className="m-action flex-1 rounded-xl text-[16px] font-semibold">
            Allow notifications
          </button>
        </div>
      </div>
    </div>
  );
}
