"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import CreateOnSlot, { type SlotDraft } from "@/app/staff/schedule/create-slot";
import { coreNote, extraIdea, extraTitle, extraWhy, type ExtraClass } from "@/lib/retention-groups";

type Sheet = Omit<Parameters<typeof CreateOnSlot>[0], "draft" | "onDone" | "onCancel">;

/**
 * Decision 106 (b): slots that keep running full, each with one extra class.
 * The button opens the Schedule's own Add class sheet, filled in. Nothing is
 * created until it is approved there.
 */
export default function WantedSection({ rows, sheet, timeFormat }: { rows: ExtraClass[]; sheet: Sheet | null; timeFormat: "12h" | "24h" }) {
  const router = useRouter();
  const [open, setOpen] = useState<SlotDraft | null>(null);
  const suggest = (r: ExtraClass) => {
    const s = r.suggestion!;
    setOpen({
      view: "week", dateKey: s.date, timeHHMM: s.time, weekday: s.dow % 7, slotMinutes: s.minutes, instructorId: null, instructorName: null,
      suggested: { classTypeId: r.class_type_id, instructorId: s.instructor_id, capacity: s.capacity, tier: s.tier,
                   note: `${extraTitle(r, timeFormat)}: ${extraWhy(r)} Change anything you like. Nothing is added until you press the button below.`, coreNote: coreNote(s) },
    });
  };
  return (
    <section className="mb-7" data-testid="wanted">
      <h2 className="text-[13px] font-semibold text-ink">Classes members want more of</h2>
      <p className="mb-1 text-[12px] text-ink-3">Full in at least 2 of the last 4 weeks, with launch week and closed weeks left out.</p>
      {rows.length === 0 ? (
        <p className="text-[13px] text-ink-2">No class has run full often enough to add another.</p>
      ) : (
        <ul>
          {rows.map((r) => (
            <li key={`${r.dow}-${r.slot_time}-${r.class_type_id}`} className="flex flex-wrap items-start justify-between gap-2 border-b border-line py-2.5" data-testid="wanted-row">
              <div className="min-w-0 flex-1 basis-72 text-[13px] leading-[19px]">
                <p className="font-medium text-ink">{extraTitle(r, timeFormat)}</p>
                <p className="text-[12.5px] text-ink-2">{extraWhy(r)}</p>
                <p className="text-[12.5px] text-ink-2">{extraIdea(r, timeFormat)}</p>
              </div>
              {r.suggestion && sheet && (
                <button type="button" onClick={() => suggest(r)}
                  className="shrink-0 rounded border border-line-2 px-2.5 py-1 text-[12.5px] font-medium text-ink hover:bg-paper">
                  Add this class
                </button>
              )}
            </li>
          ))}
        </ul>
      )}
      {open && sheet && (
        <CreateOnSlot {...sheet} draft={open} onCancel={() => setOpen(null)} onDone={() => { setOpen(null); router.refresh(); }} />
      )}
    </section>
  );
}
