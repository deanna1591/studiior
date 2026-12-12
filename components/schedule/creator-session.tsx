"use client";

import { useState } from "react";
import { setCreatorSession, type CreatorSessionInfo } from "@/app/staff/creators/actions";
import { SWITCH_OFF_CONFIRM_LABEL, SWITCH_OFF_KEEP_LABEL } from "@/lib/creator-switch-off";
import { usePopupSwitch } from "@/components/schedule/use-popup-switch";
import { creatorOutcome } from "@/lib/popup-switch";

/**
 * Decision 134: the "Creator session" switch in the Schedule class popup. Shown
 * only when the studio has a campaign that is not closed. On: the class is
 * hidden from members, the public timetable and the embed, and only that
 * campaign's tryout credit books it. Allowed only on a class with no bookings;
 * switching back only while no creator is booked. Owners and managers only
 * (the database decides). Tier, roster, reminders and coach pay are unchanged.
 */
/** Decision 134 (a): the card's line while the class is a creator session. */
export function creatorSessionLine(c: { name: string; minimum: number } | undefined): string {
  const n = c?.minimum ?? 2;
  return `For ${c?.name ?? "Creator Collab"} creators only, as a flex class: it runs when ${n} ${n === 1 ? "creator books" : "creators book"} by the flex cut-off. Hidden from members, the public timetable and the embed. Coach pay as for any flex class.`;
}

/**
 * Decision 126 (c): the card's state arrives with the popup's one read (the
 * panel passes `info` in) instead of a call of its own. The switch ticks at
 * once and tells the panel and the calendar at the same moment; a refusal, or
 * the database asking first (134 (k)), puts everything back.
 */
export default function CreatorSessionCard({ occurrenceId, info, hidden, onChange, onState }: {
  occurrenceId: string;
  info: NonNullable<CreatorSessionInfo>;
  /** Whether the class is hidden from members now, to put back on a refusal. */
  hidden: boolean;
  onChange?: (hidden: boolean) => void;
  /** Tells the panel whether this class is a creator session (after a switch). */
  onState?: (on: boolean) => void;
}) {
  // The switch's value is the campaign the class belongs to, or null.
  const sw = usePopupSwitch<string | null>(info.creator_campaign_id);
  const [pick, setPick] = useState<string>(
    info.creator_campaign_id ?? info.campaigns.find((c) => c.status !== "closed")?.id ?? "");

  if (info.is_private) return null;
  const on = !!sw.shown;
  const pending = sw.pending;
  const choices = info.campaigns.filter((c) => c.status !== "closed" || c.id === sw.shown);

  function flip(next: boolean, confirm = false) {
    if (sw.pending) return;
    const target = next ? pick : null;
    const hiddenBefore = hidden;
    sw.run(target, async () => creatorOutcome(await setCreatorSession(occurrenceId, target, confirm)), {
      optimistic: (v) => { onChange?.(!!v); onState?.(!!v); },
      // A creator session is hidden; switching one off shows the class again.
      settled: (v) => { onChange?.(!!v); onState?.(!!v); },
      rollback: (v) => { onChange?.(hiddenBefore); onState?.(!!v); },
    });
  }
  const msg = sw.message ? { ok: !sw.error, text: sw.message } : null;
  const warn = sw.confirm;

  return (
    <section className="mt-3 rounded border border-line bg-surface px-3.5 py-3">
      {msg && <p className={`mb-2 text-[12.5px] ${msg.ok ? "text-ink-3" : "text-coral"}`}>{msg.text}</p>}
      <label className="flex items-center justify-between gap-3">
        <span className="text-[13px] font-medium leading-[19px] text-ink">Creator session</span>
        <input type="checkbox" className="h-4 w-4" checked={on} disabled={pending || (!on && (info.bookings > 0 || !pick || !info.flex_enabled))}
               onChange={(e) => flip(e.target.checked)} />
      </label>
      {warn && (
        <div className="mt-2 rounded border-l-2 border-coral bg-coral-tint px-3 py-2" role="alertdialog" aria-label="Cancel this class?">
          <p className="text-[12px] leading-[18px] text-ink">{warn}</p>
          <div className="mt-2 flex flex-wrap gap-2">
            <button type="button" disabled={pending} onClick={() => flip(false, true)}
              className="rounded-full border border-line px-3 py-1 text-[12px] font-medium text-ink disabled:opacity-50">
              {SWITCH_OFF_CONFIRM_LABEL}
            </button>
            <button type="button" autoFocus disabled={pending} onClick={() => sw.dismiss()}
              className="rounded-full px-3 py-1 text-[12px] font-semibold disabled:opacity-50"
              style={{ background: "var(--ink)", color: "var(--surface)" }}>
              {SWITCH_OFF_KEEP_LABEL}
            </button>
          </div>
        </div>
      )}
      {!on && choices.length > 1 && (
        <select value={pick} onChange={(e) => setPick(e.target.value)}
                className="mt-2 w-full rounded border border-line-2 bg-surface px-2 py-1.5 text-[12.5px]">
          {choices.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
        </select>
      )}
      <p className="mt-2 text-[12px] leading-[18px] text-ink-3">
        {on
          ? creatorSessionLine(choices.find((c) => c.id === sw.shown))
          : info.bookings > 0
            ? "This class has bookings. A creator session must start empty."
            : !info.flex_enabled
              ? "Creator sessions run as flex classes. Turn on Flex classes in Settings first."
              : "Hide this class from members and open it to Creator Collab creators only, as a flex class."}
      </p>
    </section>
  );
}
