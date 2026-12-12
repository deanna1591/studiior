"use client";

import { setVisibility } from "@/app/staff/roster/actions";
import { usePopupSwitch } from "@/components/schedule/use-popup-switch";
import { visibilityOutcome } from "@/lib/popup-switch";

/**
 * Decision 91 — the "Visible to members" switch in the Schedule class popup. On
 * by default. Off takes the class off the member side (Book tab, public
 * timetable, nudges, new bookings) without cancelling it; a member already
 * booked keeps it. Owners and managers only (the DB is the boundary). Switching
 * OFF a core class confirms with the line that it still runs and pays the
 * instructor, before anything is sent.
 *
 * Decision 126 (c): the switch ticks at once and onChange tells the calendar at
 * the same moment, so the "Hidden" chip follows; a refusal puts both back and
 * shows the sentence. The popup stays open across a change.
 */
export default function VisibilityCard({ occurrenceId, hidden: initialHidden, isCore, onChange }: {
  occurrenceId: string;
  hidden: boolean;
  isCore: boolean;
  onChange?: (hidden: boolean) => void;
}) {
  // The switch's value is "visible".
  const sw = usePopupSwitch<boolean>(!initialHidden);
  const visible = sw.shown;
  const hidden = !visible;

  return (
    <section className="mt-4 rounded border border-line bg-surface px-3.5 py-3">
      {sw.error && sw.message && <p className="mb-2 text-[12.5px] text-coral">{sw.message}</p>}
      <label className="flex items-center justify-between gap-3">
        <span className="text-[13px] font-medium leading-[19px] text-ink">Visible to members</span>
        <input
          type="checkbox"
          checked={visible}
          className="h-4 w-4"
          onChange={(e) => {
            if (sw.pending) return;
            const next = e.target.checked;
            // Switching OFF a core class: confirm with the line that it still
            // runs and pays the instructor (Decision 91).
            if (!next && isCore &&
                !window.confirm("This class is core. It will still run and pay the instructor even if nobody books.")) {
              return;
            }
            const fd = new FormData();
            fd.set("occurrence_id", occurrenceId);
            fd.set("visible", next ? "1" : "0");
            sw.run(next, async () => visibilityOutcome(await setVisibility(null, fd)), {
              optimistic: (v) => onChange?.(!v),
              rollback: (v) => onChange?.(!v),
              settled: (v) => onChange?.(!v),
            });
          }}
        />
      </label>
      {hidden ? (
        <p className="mt-2 text-[12px] leading-[18px] text-ink-3">
          Off the member app, the public timetable and new bookings. Members already
          booked keep their spot and still see it.
        </p>
      ) : isCore ? (
        <p className="mt-2 text-[12px] leading-[18px] text-ink-3">
          This class is core. It will still run and pay the instructor even if nobody books.
        </p>
      ) : null}
    </section>
  );
}
