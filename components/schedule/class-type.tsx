"use client";

import { useState, useTransition } from "react";
import { changeClassType, type TypeOption } from "@/app/staff/schedule/type-actions";
import { typeConfirmLine, uncoveredLine, typeChangedLine } from "@/lib/class-type-change";

/**
 * Decision 42 (c): "Change class type for this class only" in the Schedule class
 * popup. Owners and managers (the database decides). The class's type and its
 * own name change and it is marked as an exception, so a later series edit
 * leaves it alone; series, coach, time, tier and bookings are untouched. A class
 * with bookings asks first, naming any booked member whose plan would not cover
 * the new type; bookings are kept either way and booked members get a short note.
 *
 * Decision 126 (c): the list of types arrives with the popup's one read (the
 * panel passes it in) instead of a call of its own, and a change refreshes the
 * page once: the action already revalidates the Schedule, so the fresh classes
 * come back with its answer and there is no second refresh.
 */
export default function ClassTypeCard({ occurrenceId, types }: {
  occurrenceId: string;
  types: { currentId: string | null; options: TypeOption[] } | { error: string };
}) {
  const failed = "error" in types;
  const options: TypeOption[] | null = failed ? null : types.options;
  const [currentId, setCurrentId] = useState<string | null>(failed ? null : types.currentId);
  const [pick, setPick] = useState(failed ? "" : types.currentId ?? "");
  const [ask, setAsk] = useState<{ booked: number; uncovered: string[]; className: string } | null>(null);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(failed ? { ok: false, text: types.error } : null);
  const [pending, start] = useTransition();

  const go = (confirmed: boolean) => start(async () => {
    setMsg(null);
    const r = await changeClassType(occurrenceId, pick, confirmed);
    if (r.ok) {
      setAsk(null);
      if (r.changed) {
        setCurrentId(pick);
        setMsg({ ok: true, text: typeChangedLine(r.className, r.notified) });
      }
    } else if (r.needsConfirm) {
      setAsk({ booked: r.booked, uncovered: r.uncovered, className: r.className });
    } else {
      setMsg({ ok: false, text: r.message });
    }
  });

  if (!options) {
    return msg ? <section className="mt-4 rounded border border-line bg-surface px-3.5 py-3"
                          data-testid="class-type-card"><p className="text-[12.5px] text-coral">{msg.text}</p></section> : null;
  }
  const unchanged = !pick || pick === currentId;
  const lateLine = ask ? uncoveredLine(ask.uncovered, ask.className) : null;
  return (
    <section className="mt-4 rounded border border-line bg-surface px-3.5 py-3" data-testid="class-type-card">
      <label className="block">
        <span className="text-[13px] font-medium leading-[19px] text-ink">Change class type for this class only</span>
        <select value={pick} disabled={pending || !!ask} aria-label="Class type"
                onChange={(e) => { setPick(e.target.value); setMsg(null); }}
                className="mt-1.5 h-9 w-full rounded border border-line bg-surface px-2 text-[13px] text-ink">
          {options.map((t) => (
            <option key={t.id} value={t.id}>{t.name}{t.id === currentId ? " (current)" : ""}</option>
          ))}
        </select>
      </label>
      <p className="mt-1.5 text-[12px] leading-[18px] text-ink-3">
        The series, the coach, the time and the bookings stay as they are. Later series edits leave this class alone.
      </p>
      {!ask && (
        <button type="button" onClick={() => go(false)} disabled={pending || unchanged} data-testid="class-type-change"
                className="mt-2.5 rounded bg-ink px-3 py-1.5 text-[12.5px] font-medium text-surface disabled:opacity-40">
          {pending ? "Changing…" : "Change type"}
        </button>
      )}
      {ask && (
        <div className="mt-2.5 rounded border-l-2 border-coral bg-coral-tint px-3 py-2" data-testid="class-type-confirm">
          <p className="text-[12.5px] leading-[18px] text-ink">{typeConfirmLine(ask.booked, ask.className)}</p>
          {lateLine && <p className="mt-1 text-[12.5px] leading-[18px] text-ink" data-testid="class-type-uncovered">{lateLine}</p>}
          <div className="mt-2 flex gap-2">
            <button type="button" autoFocus disabled={pending} onClick={() => setAsk(null)}
                    className="rounded border border-line px-3 py-1.5 text-[12.5px] text-ink">Keep {options.find((t) => t.id === currentId)?.name ?? "it"}</button>
            <button type="button" disabled={pending} onClick={() => go(true)} data-testid="class-type-confirm-go"
                    className="rounded bg-ink px-3 py-1.5 text-[12.5px] font-medium text-surface">
              {pending ? "Changing…" : `Change to ${ask.className}`}
            </button>
          </div>
        </div>
      )}
      {msg && <p className={`mt-2 text-[12.5px] ${msg.ok ? "text-ink-2" : "text-coral"}`} role="status">{msg.text}</p>}
    </section>
  );
}
