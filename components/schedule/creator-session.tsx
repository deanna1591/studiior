"use client";

import { useEffect, useState, useTransition } from "react";
import { creatorSessionInfo, setCreatorSession, type CreatorSessionInfo } from "@/app/staff/creators/actions";
import { SWITCH_OFF_CONFIRM_LABEL, SWITCH_OFF_KEEP_LABEL } from "@/lib/creator-switch-off";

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

export default function CreatorSessionCard({ occurrenceId, onChange, onState }: {
  occurrenceId: string;
  onChange?: (hidden: boolean) => void;
  /** Tells the panel whether this class is a creator session (on load and after a switch). */
  onState?: (on: boolean) => void;
}) {
  const [info, setInfo] = useState<CreatorSessionInfo>(null);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [pending, start] = useTransition();
  const [pick, setPick] = useState<string>("");
  /** Decision 134 (k): the database asked before cancelling an empty, decided class. */
  const [warn, setWarn] = useState<string | null>(null);

  useEffect(() => {
    let live = true;
    creatorSessionInfo(occurrenceId).then((i) => {
      if (!live) return;
      setInfo(i);
      onState?.(!!i?.creator_campaign_id);
      setPick(i?.creator_campaign_id ?? i?.campaigns.find((c) => c.status !== "closed")?.id ?? "");
    });
    return () => { live = false; };
  }, [occurrenceId]);

  if (!info || info.is_private) return null;
  const on = !!info.creator_campaign_id;
  const choices = info.campaigns.filter((c) => c.status !== "closed" || c.id === info.creator_campaign_id);

  function flip(next: boolean, confirm = false) {
    start(async () => {
      const r = await setCreatorSession(occurrenceId, next ? pick : null, confirm);
      if (r?.confirm) {
        setMsg(null);
        setWarn(r.message);
        return;
      }
      setWarn(null);
      setMsg(r ? { ok: r.ok, text: r.message } : null);
      if (r?.ok) {
        setInfo((i) => (i ? { ...i, creator_campaign_id: next ? pick : null } : i));
        onChange?.(next);
        onState?.(next);
      }
    });
  }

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
            <button type="button" autoFocus disabled={pending} onClick={() => setWarn(null)}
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
          ? creatorSessionLine(choices.find((c) => c.id === info.creator_campaign_id))
          : info.bookings > 0
            ? "This class has bookings. A creator session must start empty."
            : !info.flex_enabled
              ? "Creator sessions run as flex classes. Turn on Flex classes in Settings first."
              : "Hide this class from members and open it to Creator Collab creators only, as a flex class."}
      </p>
    </section>
  );
}
