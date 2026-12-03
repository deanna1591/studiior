"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { connectPush, sendTestPush, type PushPanelState } from "./push-actions";

export type PushDelivery = {
  at: string; event: string; status: string; reason: string | null; platform: string; who: string;
};

const EVENT_LABEL: Record<string, string> = {
  booking_confirmed: "Booked", flex_booking_pending: "Booked", flex_booking_confirmed: "Class confirmed",
  free_booking_confirmed: "Class confirmed", class_cancelled: "Class cancelled",
  flex_booking_not_confirmed: "Class cancelled", waitlist_offer: "Place opened",
  class_reminder: "Reminder", credit_expiry: "Plan ends soon", membership_expiring: "Plan ends soon",
  plan_purchased: "Payment received", product_order_paid: "Payment received",
  message_to_studio: "New message", website_message_to_studio: "New website message",
  push_test: "Test push",
};

function Submit({ idle, busy }: { idle: string; busy: string }) {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? busy : idle}</button>;
}

/** Decision 128 part 5: the Push notifications panel on Settings → Store apps. */
export default function PushPanel({
  isOwner, connected, devices, deliveries, timeZone,
}: {
  isOwner: boolean; connected: boolean; devices: number; deliveries: PushDelivery[]; timeZone: string;
}) {
  const [connectState, connect] = useFormState<PushPanelState, FormData>(connectPush, null);
  const [testState, test] = useFormState<PushPanelState, FormData>(sendTestPush, null);
  const fmt = new Intl.DateTimeFormat("en-GB", {
    timeZone, day: "numeric", month: "short", hour: "2-digit", minute: "2-digit",
  });

  return (
    <div className="mt-6 max-w-2xl rounded border border-line bg-surface px-3.5 py-3">
      <div className="flex items-center justify-between gap-3">
        <p className="text-[13px] font-medium text-ink">Push notifications</p>
        <span className="shrink-0 rounded-full px-2 py-0.5 text-[11px] font-medium"
              style={connected
                ? { background: "var(--accent-chip)", color: "var(--ink)" }
                : { background: "var(--line)", color: "var(--ink-2)" }}>
          {connected ? "Connected" : "Not connected"}
        </span>
      </div>
      <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
        Members who install your app and allow notifications get a push for bookings, changes,
        reminders, expiring plans and payments, alongside the email. You get one for member and
        website messages. {devices} {devices === 1 ? "phone is" : "phones are"} signed up.
      </p>

      {isOwner ? (
        <div className="mt-3 flex flex-wrap items-start gap-2">
          <form action={connect}>
            <Submit idle={connected ? "Reconnect push notifications" : "Connect push notifications"} busy="Connecting…" />
          </form>
          {connected && (
            <form action={test}>
              <Submit idle="Send a test push to my devices" busy="Sending…" />
            </form>
          )}
        </div>
      ) : (
        <p className="mt-2 text-[12px] text-ink-3">Only the studio owner can connect push notifications.</p>
      )}
      {connectState && <div className="mt-2"><Notice kind={connectState.ok ? "ok" : "error"}>{connectState.message}</Notice></div>}
      {testState && <div className="mt-2"><Notice kind={testState.ok ? "ok" : "error"}>{testState.message}</Notice></div>}

      <p className="mt-4 text-[12px] font-medium text-ink-2">Recent deliveries</p>
      {deliveries.length === 0 ? (
        <p className="mt-1 text-[12px] text-ink-3">None yet.</p>
      ) : (
        <ul className="mt-1 divide-y divide-line">
          {deliveries.map((d, i) => (
            <li key={i} className="flex items-center justify-between gap-3 py-1.5 text-[12px]">
              <span className="min-w-0 truncate text-ink-2">
                {fmt.format(new Date(d.at))} · {EVENT_LABEL[d.event] ?? d.event} · {d.who} ·{" "}
                {d.platform === "ios" ? "iPhone" : "Android"}
              </span>
              <span className="shrink-0 text-ink-3">
                {d.status}{d.reason ? `: ${d.reason}` : ""}
              </span>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
