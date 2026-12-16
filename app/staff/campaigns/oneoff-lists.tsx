"use client";

import Link from "next/link";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { deleteDraft, cancelCampaign } from "./actions";

export type DraftItem = { id: string; subject: string; situation: string; edited: string; ai?: boolean };
export type ScheduledItem = { id: string; subject: string; situation: string; sendAt: string };
export type SentItem = {
  id: string; subject: string; situation: string; date: string;
  sent: number; delivered: number; booked: number; bought: number;
};

const th = "px-2 py-1.5 text-left text-[11px] font-medium text-ink-3";
const td = "px-2 py-1.5 text-[13px] text-ink";
const link = "text-[13px] text-ink underline decoration-line-2 underline-offset-4 hover:decoration-ink";
const subj = (s: string) => (s.trim() ? s : "(no subject yet)");

/**
 * Decision 112 (a): the one-off emails under the automatic campaigns. Drafts
 * (Continue, Delete), scheduled (Cancel) and sent (counts, View). Delete and
 * Cancel ask first.
 */
export default function OneOffLists({ drafts, scheduled, sent }: {
  drafts: DraftItem[]; scheduled: ScheduledItem[]; sent: SentItem[];
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<string | null>(null);
  const act = (fn: () => Promise<{ ok: true; sentence?: string } | { error: string }>) =>
    start(async () => {
      const r = await fn();
      setMsg("error" in r ? r.error : r.sentence ?? "Done.");
      router.refresh();
    });

  return (
    <section className="mt-8" data-testid="oneoff-emails">
      <h2 className="text-[15px] font-semibold text-ink">One-off emails</h2>
      {msg && <p className="mt-2 text-[13px] text-ink-2" role="status">{msg}</p>}

      <h3 className="mt-4 text-[13px] font-medium text-ink">Drafts</h3>
      {drafts.length === 0 ? <p className="mt-1 text-[13px] text-ink-3">No drafts.</p> : (
        <table className="mt-1 w-full max-w-3xl border-collapse">
          <thead><tr><th className={th}>Subject</th><th className={th}>Situation</th><th className={th}>Last edited</th><th className={th} /></tr></thead>
          <tbody className="divide-y divide-line">
            {drafts.map((d) => (
              <tr key={d.id}>
                <td className={td}>{subj(d.subject)}{d.ai && <span className="ml-2 text-[12px] text-ink-2">Drafted by AI</span>}</td>
                <td className={td}>{d.situation}</td>
                <td className={td}>{d.edited}</td>
                <td className={`${td} whitespace-nowrap text-right`}>
                  <Link href={`/campaigns/${d.id}`} className={link}>Continue</Link>{" · "}
                  <button type="button" disabled={pending} className={link}
                    onClick={() => { if (confirm("Delete this draft? This cannot be undone.")) act(() => deleteDraft(d.id)); }}>
                    Delete
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      <h3 className="mt-5 text-[13px] font-medium text-ink">Scheduled</h3>
      {scheduled.length === 0 ? <p className="mt-1 text-[13px] text-ink-3">Nothing scheduled.</p> : (
        <table className="mt-1 w-full max-w-3xl border-collapse">
          <thead><tr><th className={th}>Subject</th><th className={th}>Situation</th><th className={th}>Sends</th><th className={th} /></tr></thead>
          <tbody className="divide-y divide-line">
            {scheduled.map((d) => (
              <tr key={d.id}>
                <td className={td}>{subj(d.subject)}</td>
                <td className={td}>{d.situation}</td>
                <td className={td}>{d.sendAt}</td>
                <td className={`${td} whitespace-nowrap text-right`}>
                  <Link href={`/campaigns/${d.id}`} className={link}>View</Link>{" · "}
                  <button type="button" disabled={pending} className={link}
                    onClick={() => { if (confirm("Cancel this scheduled email? Nobody will get it.")) act(() => cancelCampaign(d.id)); }}>
                    Cancel
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      <h3 className="mt-5 text-[13px] font-medium text-ink">Sent</h3>
      {sent.length === 0 ? <p className="mt-1 text-[13px] text-ink-3">Nothing sent yet.</p> : (
        <>
          <table className="mt-1 w-full max-w-4xl border-collapse">
            <thead><tr>
              <th className={th}>Subject</th><th className={th}>Date</th><th className={th}>Situation</th>
              <th className={th}>Sent</th><th className={th}>Delivered</th>
              <th className={th}>Booked after</th><th className={th}>Bought after</th><th className={th} />
            </tr></thead>
            <tbody className="divide-y divide-line">
              {sent.map((d) => (
                <tr key={d.id}>
                  <td className={td}>{subj(d.subject)}</td>
                  <td className={td}>{d.date}</td>
                  <td className={td}>{d.situation}</td>
                  <td className={`${td} num`}>{d.sent}</td>
                  <td className={`${td} num`}>{d.delivered}</td>
                  <td className={`${td} num`}>{d.booked}</td>
                  <td className={`${td} num`}>{d.bought}</td>
                  <td className={`${td} text-right`}><Link href={`/campaigns/${d.id}`} className={link}>View</Link></td>
                </tr>
              ))}
            </tbody>
          </table>
          <p className="mt-1 text-[12px] text-ink-3">Booked and bought after count within 14 days of the send. Opens are not tracked.</p>
        </>
      )}
    </section>
  );
}
