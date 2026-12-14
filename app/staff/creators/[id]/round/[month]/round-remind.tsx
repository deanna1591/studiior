"use client";

import { useState } from "react";
import { buttonQuietClass } from "@/components/ui";
import { lastRemindedLine } from "@/lib/creator-open";
import { dueLine, owingInRound, remindSelectedLabel, tickAllWhoOwe, type RemindStateRow } from "@/lib/creator-remind";
import RemindPreview from "../../remind-preview";

/**
 * Decision 134 (l) part 13 (Step 69b): the round page is the main place to
 * remind. Each creator in this round who owes something, with what they owe,
 * a tick box and Remind; Tick all who owe and Remind selected above. Both open
 * the preview; nothing sends from here.
 */
export default function RoundRemind({ campaignId, roundRows, state, timeZone }: {
  campaignId: string; roundRows: { id: string; name: string }[];
  state: { rows: RemindStateRow[] } | null; timeZone: string;
}) {
  const rows = owingInRound(roundRows, state);
  const [ticked, setTicked] = useState<Set<string>>(new Set());
  const [open, setOpen] = useState<string[] | null>(null);
  const [note, setNote] = useState<{ ok: boolean; text: string } | null>(null);
  const all = rows.length > 0 && rows.every((r) => ticked.has(r.id));
  const flip = (id: string) => setTicked((s) => { const n = new Set(s); if (n.has(id)) n.delete(id); else n.add(id); return n; });

  return (
    <section className="mb-5" data-testid="round-remind">
      <h2 className="mb-2 text-[12px] font-semibold uppercase tracking-wide text-ink-3">Owes something</h2>
      {rows.length === 0 ? (
        <p className="text-[13px] text-ink-3">Nobody in this round owes a post, insights or a fix right now.</p>
      ) : (
        <>
          <div className="mb-2 flex flex-wrap items-center gap-3 text-[13px]">
            <label className="flex items-center gap-2">
              <input type="checkbox" checked={all} data-testid="tick-all-owe"
                onChange={() => setTicked(all ? new Set() : tickAllWhoOwe(rows))} />
              Tick all who owe
            </label>
            <button type="button" className={buttonQuietClass} disabled={ticked.size === 0} data-testid="remind-selected"
              onClick={() => setOpen([...ticked])}>
              {remindSelectedLabel(ticked.size)}
            </button>
            {note && <span className={`text-[12.5px] ${note.ok ? "text-ink-2" : "text-coral"}`} role="status">{note.text}</span>}
          </div>
          <ul className="divide-y divide-line rounded border border-line">
            {rows.map((r) => (
              <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-[13px]" data-testid="owe-row">
                <label className="flex items-center gap-2">
                  <input type="checkbox" checked={ticked.has(r.id)} onChange={() => flip(r.id)} aria-label={`Tick ${r.name}`} />
                  <span className="font-medium text-ink">{r.name}</span>
                </label>
                <span className="flex flex-wrap items-center gap-3 text-[12.5px]">
                  <span className={/overdue/.test(r.label ?? "") ? "text-coral" : "text-ink-2"}>{r.label}</span>
                  {dueLine(r, timeZone) && <span className="text-ink-3">{dueLine(r, timeZone)}</span>}
                  {r.last_reminded_at && <span className="text-ink-3">{lastRemindedLine(r.last_reminded_at, timeZone)}</span>}
                  <button type="button" className="underline underline-offset-2" onClick={() => setOpen([r.id])}>
                    {r.reminded_today ? "Reminded today" : "Remind"}
                  </button>
                </span>
              </li>
            ))}
          </ul>
        </>
      )}
      {open && (
        <RemindPreview campaignId={campaignId} ids={open} timeZone={timeZone} onClose={() => setOpen(null)}
          onDone={(text, ok) => { setNote({ ok, text }); setOpen(null); setTicked(new Set()); }} />
      )}
    </section>
  );
}
