"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { usePathname } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import {
  pushPlugin, nativePlatform, appVersion, shouldAsk, shouldAskCoach, openPushTap, store, recall,
  KEY_TOKEN, KEY_OFF, KEY_NOTNOW, KEY_COACH_NOTNOW, COACH_ASK_LINE,
} from "@/lib/push-native";
import { pushState, registerPushToken, recordBroadcastTap } from "@/app/member/push-actions";

/**
 * Decision 128 part 3, inside the native app only (renders nothing elsewhere).
 *
 *  - Registers this phone's push token while signed in, on every launch and on
 *    refresh, when the system permission is already granted. Never prompts.
 *  - After the first booking, one sheet asks to turn notifications on.
 *  - A tapped push opens its link: the member host in the app, anything else
 *    (a staff reply link) in the browser.
 */
export default function PushBridge() {
  const pathname = usePathname();
  // Decision 128 (a): "coach" when asked on the coach side, else the member ask.
  const [ask, setAsk] = useState<{ bookings: number; kind: "member" | "coach" } | null>(null);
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
    if (shouldAskCoach({ coach: state.coach, pathname: path, now: Date.now(), notNow: recall(KEY_COACH_NOTNOW), off })) {
      setAsk({ bookings: state.bookings, kind: "coach" });
      return;
    }
    setAsk(!path.startsWith("/instructor") && shouldAsk(state.bookings, Date.now(), recall(KEY_NOTNOW), off)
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
  const remember = () => store(ask.kind === "coach" ? KEY_COACH_NOTNOW : KEY_NOTNOW,
    JSON.stringify({ at: Date.now(), bookings: ask.bookings }));
  const notNow = () => { remember(); setAsk(null); };

  return (
    <div className="fixed inset-x-0 bottom-0 z-[60] px-3 pb-[max(12px,env(safe-area-inset-bottom))]"
         role="dialog" aria-label="Turn on notifications">
      <div className="m-card mx-auto max-w-md p-5 shadow-lg">
        <p className="m-body text-ink">
          {ask.kind === "coach"
            ? COACH_ASK_LINE
            : "Turn on notifications so we can tell you when your class is confirmed, changed or about to start."}
        </p>
        <div className="mt-4 flex gap-2">
          <button type="button" onClick={notNow}
                  className="m-action flex-1 rounded-xl border border-line-2 bg-surface text-[16px] font-medium text-ink">
            Not now
          </button>
          <button type="button" onClick={turnOn} style={accentSolid()}
                  className="m-action flex-1 rounded-xl text-[16px] font-semibold">
            Turn on
          </button>
        </div>
      </div>
    </div>
  );
}
