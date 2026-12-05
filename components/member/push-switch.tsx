"use client";

import { useEffect, useState } from "react";
import IconChip from "@/components/member/icon-chip";
import { pushPlugin, store, recall, KEY_TOKEN, KEY_OFF } from "@/lib/push-native";
import { revokePushToken, setPushOffers } from "@/app/member/push-actions";
import { usePushDenied, DeniedHelp } from "@/components/member/push-denied";

/**
 * Decision 128 part 3: Profile's "Push notifications" switch, for this phone.
 * Only inside the native app. On asks the system if needed and registers (the
 * bridge's registration listener sends the token); off revokes this phone's
 * token and stops it re-registering on launch.
 *
 * Decision 135: under it, "Offers and news" (the studio's push broadcasts), on
 * by default, shown while push is on. Stored on the member row, so it holds on
 * every device; booking pushes are unaffected.
 *
 * Decision 128 (b): when the phone refused notifications, the switch says so
 * and offers Open Settings (iOS) or the written steps (Android).
 */
export default function PushSwitch({ offersOn = true, appName = "this app" }: { offersOn?: boolean; appName?: string }) {
  const denied = usePushDenied();
  const [shown, setShown] = useState(false);
  const [on, setOn] = useState(false);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  const [offers, setOffers] = useState(offersOn);
  const [offersBusy, setOffersBusy] = useState(false);

  useEffect(() => {
    const plugin = pushPlugin();
    if (!plugin) return;
    setShown(true);
    plugin.checkPermissions()
      .then((p) => setOn(p.receive === "granted" && recall(KEY_OFF) !== "1"))
      .catch(() => setOn(false));
  }, []);

  if (!shown) return null;

  const toggle = async () => {
    const plugin = pushPlugin();
    if (!plugin || busy) return;
    setBusy(true);
    setNote(null);
    try {
      if (on) {
        store(KEY_OFF, "1");
        const token = recall(KEY_TOKEN);
        if (token) await revokePushToken(token).catch(() => false);
        store(KEY_TOKEN, null);
        setOn(false);
      } else {
        store(KEY_OFF, null);
        let p = await plugin.checkPermissions();
        if (p.receive !== "granted" && p.receive !== "denied") p = await plugin.requestPermissions();
        if (p.receive === "granted") {
          await plugin.register();
          setOn(true);
        } else {
          // Decision 128 (b): the denied copy and its Settings help replace the note.
          await denied.check();
          if (p.receive !== "denied") setNote("Notifications are off for this app in your phone's Settings. Turn them on there first.");
        }
      }
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="m-card mt-4 p-5">
      <div className="flex items-center justify-between gap-3">
        <p className="flex items-center gap-2.5">
          <IconChip name="bell" />
          <span className="m-body font-medium text-ink">Push notifications</span>
        </p>
        <button type="button" role="switch" aria-checked={on} aria-label="Push notifications"
                onClick={toggle} disabled={busy}
                className={`relative h-7 w-12 shrink-0 rounded-full transition-colors disabled:opacity-60 ${on ? "bg-ink" : "bg-line-2"}`}>
          <span className={`absolute top-0.5 h-6 w-6 rounded-full bg-surface shadow transition-all ${on ? "left-[22px]" : "left-0.5"}`} />
        </button>
      </div>
      <p className="m-meta mt-1.5 text-ink-3">
        On this phone: your bookings, changes, reminders and payments. Your emails come either way.
      </p>
      {note && <p className="m-meta mt-2 text-ink-2">{note}</p>}
      {denied.help && !on && (
        <div className="mt-3" data-testid="push-denied-switch">
          <DeniedHelp help={denied.help} appName={appName} />
        </div>
      )}
      {on && (
        <div className="mt-4 border-t border-line pt-4">
          <div className="flex items-center justify-between gap-3">
            <span className="m-body font-medium text-ink">Offers and news</span>
            <button type="button" role="switch" aria-checked={offers} aria-label="Offers and news"
                    disabled={offersBusy}
                    onClick={async () => {
                      const next = !offers;
                      setOffersBusy(true);
                      setOffers(next);
                      if (!(await setPushOffers(next).catch(() => false))) setOffers(!next);
                      setOffersBusy(false);
                    }}
                    className={`relative h-7 w-12 shrink-0 rounded-full transition-colors disabled:opacity-60 ${offers ? "bg-ink" : "bg-line-2"}`}>
              <span className={`absolute top-0.5 h-6 w-6 rounded-full bg-surface shadow transition-all ${offers ? "left-[22px]" : "left-0.5"}`} />
            </button>
          </div>
          <p className="m-meta mt-1.5 text-ink-3">
            Now and then the studio sends a short push about classes and offers. Booking pushes come either way.
          </p>
        </div>
      )}
    </div>
  );
}
