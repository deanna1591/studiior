"use client";

import { useCallback, useEffect, useState } from "react";
import { accentSolid } from "@/lib/accent-pair";
import {
  pushPlugin, nativePlatform, recall, KEY_OFF, deniedHelp, DENIED_LINE, IOS_SETTINGS_URL, androidSteps,
} from "@/lib/push-native";

/**
 * Decision 128 (b) part 4: the phone refused notifications. Inside the store app
 * only, and only when the system says "denied" (Android 12 and earlier never
 * do). iOS gets a button that opens this app's own Settings page through the
 * app-settings: address (the shell hands it to the system); Android on the 1.1.0
 * shell gets the written steps. Re-checks when the app comes back to the front,
 * and goes away (registering this phone) once notifications are on.
 */
export function usePushDenied() {
  const [help, setHelp] = useState<"ios" | "android" | null>(null);
  const check = useCallback(async () => {
    const plugin = pushPlugin();
    if (!plugin) return;
    const p = await plugin.checkPermissions().catch(() => null);
    const next = deniedHelp(p?.receive, nativePlatform());
    setHelp(next);
    if (p?.receive === "granted" && recall(KEY_OFF) !== "1") await plugin.register().catch(() => {});
  }, []);
  useEffect(() => {
    void check();
    const on = () => { if (document.visibilityState === "visible") void check(); };
    document.addEventListener("visibilitychange", on);
    return () => document.removeEventListener("visibilitychange", on);
  }, [check]);
  return { help, check };
}

export function DeniedHelp({ help, appName }: { help: "ios" | "android"; appName: string }) {
  return (
    <>
      <p className="m-body text-ink">{DENIED_LINE}</p>
      {help === "ios" ? (
        <button type="button" style={accentSolid()}
                onClick={() => { window.location.href = IOS_SETTINGS_URL; }}
                className="m-tap m-press mt-3 inline-flex rounded-full px-4 py-2.5 text-[13px] font-bold">
          Open Settings
        </button>
      ) : (
        <p className="m-meta mt-1.5 text-ink-2">{androidSteps(appName)}</p>
      )}
    </>
  );
}

export default function PushDeniedCard({ appName }: { appName: string }) {
  const { help } = usePushDenied();
  if (!help) return null;
  return (
    <div className="m-card mb-4 p-4" data-testid="push-denied">
      <DeniedHelp help={help} appName={appName} />
    </div>
  );
}
