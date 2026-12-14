"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { didNotTeach, taughtBy } from "../actions";
import { DID_NOT_TEACH_LABEL, taughtByLabel } from "@/lib/pay-state";

/**
 * Decision 141 (4), (14): the manager's two exceptions on a class in an open
 * period. "Did not teach" pays nothing and needs a note. "Taught by {coach}"
 * moves the class and its pay line to that coach, on their rate card.
 */
export default function PayExceptions({ periodId, instructorId, classes, coaches }: {
  periodId: string; instructorId: string;
  classes: { id: string; label: string }[]; coaches: { id: string; name: string }[];
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [occ, setOcc] = useState("");
  const [note, setNote] = useState("");
  const [coach, setCoach] = useState("");
  const [msg, setMsg] = useState<string | null>(null);
  const [pending, start] = useTransition();
  if (classes.length === 0) return null;
  const others = coaches.filter((c) => c.id !== instructorId);
  const coachName = others.find((c) => c.id === coach)?.name ?? null;
  const done = (r: { ok: boolean; error?: string }, okText: string) => {
    if (!r.ok) { setMsg(r.error ?? "That could not be saved."); return; }
    setMsg(okText); setOcc(""); setNote(""); setCoach(""); router.refresh();
  };
  const field = "rounded border border-line-2 bg-surface px-2.5 py-1.5 text-[12.5px] text-ink";
  const btn = "rounded-full border border-line-2 bg-surface px-3 py-1 text-[12px] font-semibold text-ink disabled:opacity-60";
  if (!open) {
    return <button onClick={() => setOpen(true)} className="mt-3 text-[12px] text-ink-2 underline underline-offset-2" data-testid="pay-exceptions-open">Change who is paid for a class</button>;
  }
  return (
    <div className="mt-3 rounded border border-line bg-paper px-3 py-2.5" data-testid="pay-exceptions">
      <select value={occ} onChange={(e) => { setOcc(e.target.value); setMsg(null); }} className={`${field} w-full`} aria-label="Class">
        <option value="">Choose a class</option>
        {classes.map((c) => <option key={c.id} value={c.id}>{c.label}</option>)}
      </select>
      <div className="mt-2 flex flex-wrap items-center gap-2">
        <input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note (what happened)" className={`${field} min-w-[12rem] flex-1`} />
        <button disabled={pending || !occ || !note.trim()} className={btn}
          onClick={() => start(async () => done(await didNotTeach(occ, note, periodId), "Saved. That class pays nothing."))}>
          {DID_NOT_TEACH_LABEL}
        </button>
      </div>
      <div className="mt-2 flex flex-wrap items-center gap-2">
        <select value={coach} onChange={(e) => setCoach(e.target.value)} className={`${field} min-w-[12rem] flex-1`} aria-label="Coach who taught it">
          <option value="">Choose the coach who taught it</option>
          {others.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
        </select>
        <button disabled={pending || !occ || !coach} className={btn}
          onClick={() => start(async () => done(await taughtBy(occ, coach, periodId), "Saved. The class and its pay moved to that coach."))}>
          {taughtByLabel(coachName)}
        </button>
      </div>
      {msg && <p className="mt-2 text-[12px] text-ink-2">{msg}</p>}
    </div>
  );
}
