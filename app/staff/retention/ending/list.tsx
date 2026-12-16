"use client";

import Link from "next/link";
import { useState, useTransition } from "react";
import { buttonClass, buttonQuietClass, inputClass } from "@/components/ui";
import { FALLBACK_NOTE, type Fallback } from "@/lib/action-drafts";
import { planDate } from "@/lib/class-plan";
import GroupEmail from "../group-email";
import { writeWhatsapp } from "./actions";

export type EndingRow = {
  id: string; member_id: string; first_name: string; plan: string; ends_on: string; left: number | null;
  phone: string | null; email: string | null; next: "has_next" | "renews" | null;
};
const NEXT = { has_next: "Already has another plan", renews: "Renews by itself" } as const;

export default function EndingList({ rows, studioName }: { rows: EndingRow[]; studioName: string }) {
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [mail, setMail] = useState<string[] | null>(null);
  const [flash, setFlash] = useState<string | null>(null);
  const [text, setText] = useState<string | null>(null);
  const [by, setBy] = useState<{ ai: boolean; fallback: Fallback | null } | null>(null);
  const [copied, setCopied] = useState<{ id: string; ok: boolean } | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [writing, start] = useTransition();

  const all = [...new Set(rows.filter((r) => !r.next).map((r) => r.member_id))];
  const everyone = all.length > 0 && all.every((id) => picked.has(id));
  const tick = (id: string, v: boolean) => setPicked((p) => { const n = new Set(p); if (v) n.add(id); else n.delete(id); return n; });
  const copy = async (r: EndingRow) => {
    try { await navigator.clipboard.writeText((text ?? "").replaceAll("{first_name}", r.first_name)); setCopied({ id: r.id, ok: true }); }
    catch { setCopied({ id: r.id, ok: false }); }
  };
  const write = () => start(async () => {
    setProblem(null); setCopied(null);
    const r = await writeWhatsapp().catch(() => ({ ok: false as const, message: "The message could not be written. Try again." }));
    if (!r.ok) { setProblem(r.message); return; }
    setText(r.text); setBy({ ai: r.ai, fallback: r.fallback });
  });

  return (
    <div className="max-w-3xl" data-testid="plans-ending">
      <section className="mb-5 rounded border border-line bg-surface p-3.5" data-testid="whatsapp">
        <label htmlFor="whatsapp-text" className="block text-[13px] font-semibold text-ink">WhatsApp message</label>
        {text === null ? (
          <>
            <p className="mt-0.5 text-[12px] leading-[17px] text-ink-2">One message for everyone, with your best offer. You check it, then copy it with each person&rsquo;s name.</p>
            <button type="button" disabled={writing} onClick={write} className={`${buttonQuietClass} mt-2`} data-testid="write-whatsapp">{writing ? "Writing the message…" : "Write the WhatsApp message"}</button>
          </>
        ) : (
          <>
            <p className="mt-0.5 text-[12px] leading-[17px] text-ink-2">{by?.ai ? "Written by AI. Read it through and change what you like." : by?.fallback ? FALLBACK_NOTE[by.fallback] : null} Each copy has the person&rsquo;s own name. The app does not send it.</p>
            <textarea id="whatsapp-text" rows={10} value={text} onChange={(e) => { setText(e.target.value); setCopied(null); }} className={`${inputClass} mt-2 w-full`} />
            <button type="button" disabled={writing} onClick={write} className={`${buttonQuietClass} mt-2`}>{writing ? "Writing the message…" : "Write another"}</button>
          </>
        )}
        {problem && <p className="mt-2 text-[13px] text-coral" role="alert">{problem}</p>}
      </section>

      {flash && (
        <p className="mb-3 rounded-md border border-line px-3 py-2 text-[13px] text-ink-2" role="status">
          {flash} It is in <Link href="/campaigns" className="underline underline-offset-4">Campaigns</Link>, under One-off emails.
        </p>
      )}
      <div className="flex min-h-[36px] flex-wrap items-center gap-3 text-[13px] text-ink-2">
        <label className="flex items-center gap-2"><input type="checkbox" checked={everyone} disabled={all.length === 0} onChange={() => setPicked(everyone ? new Set() : new Set(all))} />Select all</label>
        <button type="button" disabled={picked.size === 0} onClick={() => setMail([...picked])} className={`${buttonClass} ml-auto`}>Email selected ({picked.size})</button>
      </div>
      <ul className="border-t border-line">
        {rows.map((r) => (
          <li key={r.id} className="flex flex-wrap items-start gap-x-3 gap-y-2 border-b border-line py-3" data-testid="ending-row">
            <input type="checkbox" checked={picked.has(r.member_id)} aria-label={`Select ${r.first_name}`} onChange={(e) => tick(r.member_id, e.target.checked)} className="mt-1" />
            <div className="min-w-0 flex-1 basis-48">
              <p className="text-[14px] leading-5"><Link href={`/members/${r.member_id}`} className="font-medium text-ink hover:underline">{r.first_name}</Link>{" "}
                <span className="text-ink-2">{r.plan}, ends {planDate(r.ends_on)}</span></p>
              <p className="mt-0.5 text-[12.5px] leading-[18px] text-ink-2">
                {r.left != null && `${r.left} ${r.left === 1 ? "class" : "classes"} left`}{r.left != null && r.next && " · "}{r.next && NEXT[r.next]}
              </p>
              <p className="mt-0.5 flex flex-wrap gap-x-3 text-[12.5px] leading-[18px]">
                {r.phone && <a href={`tel:${r.phone.replace(/[^\d+]/g, "")}`} className="text-lime-text underline-offset-4 hover:underline">{r.phone}</a>}
                {r.email && <a href={`mailto:${r.email}`} className="break-all text-lime-text underline-offset-4 hover:underline">{r.email}</a>}
              </p>
            </div>
            <div className="text-right">
              <button type="button" disabled={text === null} onClick={() => copy(r)} title={text === null ? "Write the message first" : undefined} className={buttonQuietClass} data-testid="copy-whatsapp">
                {copied?.id === r.id && copied.ok ? "Copied" : "Copy WhatsApp message"}
              </button>
              {copied?.id === r.id && !copied.ok && <p className="mt-1 text-[12px] text-ink-2" role="status">Select the text and copy it yourself.</p>}
            </div>
          </li>
        ))}
      </ul>
      {mail && <GroupEmail group="ending" memberIds={mail} studioName={studioName} onClose={() => setMail(null)} onSent={(s) => { setMail(null); setPicked(new Set()); setFlash(s); }} />}
    </div>
  );
}
