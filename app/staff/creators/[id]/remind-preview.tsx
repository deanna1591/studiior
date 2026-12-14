"use client";

import { useEffect, useState, useTransition } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { buttonClass, buttonQuietClass } from "@/components/ui";
import { previewSummary, sendLabel, step, templateHref, TEMPLATE_LABEL, dueLine, type Preview } from "@/lib/creator-remind";
import { previewReminders, remindCreators } from "../actions";

/**
 * Decision 134 (l) part 13 (Step 69b): Remind and Remind selected open this
 * first. It shows the exact email each ticked creator would get, with previous
 * and next, who gets which reminder and who is skipped. Nothing is sent until
 * "Send {n} reminders"; that sends only to the creators listed to get one.
 */
export default function RemindPreview({ campaignId, ids, timeZone, onClose, onDone }: {
  campaignId: string; ids: string[] | null; timeZone: string;
  onClose: () => void; onDone: (message: string, ok: boolean) => void;
}) {
  const router = useRouter();
  const [preview, setPreview] = useState<Preview | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [i, setI] = useState(0);
  const [pending, start] = useTransition();

  useEffect(() => {
    let live = true;
    previewReminders(campaignId, ids).then((r) => {
      if (!live) return;
      if (r.ok) setPreview(r.preview); else setError(r.message);
    });
    return () => { live = false; };
  }, [campaignId, ids]);

  const sum = previewSummary(preview);
  const cur = sum.send[i] ?? null;

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center sm:items-center" role="dialog" aria-modal="true" data-testid="remind-preview">
      <button aria-label="Close" onClick={onClose} className="absolute inset-0 bg-black/40" />
      <div className="relative flex max-h-[92vh] w-full max-w-2xl flex-col overflow-hidden rounded-t-2xl bg-surface shadow-xl sm:rounded-2xl">
        <div className="flex items-center justify-between border-b border-line px-4 py-3">
          <p className="text-[15px] font-semibold text-ink">Check the reminders</p>
          <button onClick={onClose} className="text-[13px] text-ink-2">Close</button>
        </div>
        <div className="flex-1 space-y-3 overflow-y-auto px-4 py-4 text-[13.5px] text-ink">
          {error && <p className="text-coral" role="status">{error}</p>}
          {!preview && !error && <p className="text-ink-3">Loading the reminders…</p>}
          {preview && (
            <>
              {cur ? (
                <div data-testid="remind-preview-email">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <p className="text-[12.5px] text-ink-2">
                      <span className="font-medium text-ink">{cur.first_name}</span> · {TEMPLATE_LABEL[cur.template_key ?? ""] ?? cur.template_key}
                      {dueLine(cur, timeZone) ? ` · ${dueLine(cur, timeZone)}` : ""}
                    </p>
                    <span className="flex items-center gap-2 text-[12.5px]">
                      <button type="button" className={buttonQuietClass} disabled={i === 0} onClick={() => setI(step(i, -1, sum.send.length))}>Previous</button>
                      <span className="num text-ink-3">{i + 1} of {sum.send.length}</span>
                      <button type="button" className={buttonQuietClass} disabled={i >= sum.send.length - 1} onClick={() => setI(step(i, 1, sum.send.length))}>Next</button>
                    </span>
                  </div>
                  <p className="mt-2 text-[13px]"><span className="text-ink-3">Subject: </span>{cur.subject}</p>
                  <iframe title={`Reminder to ${cur.first_name}`} srcDoc={cur.html ?? ""} sandbox=""
                          className="mt-2 h-[380px] w-full rounded border border-line bg-white" />
                  <p className="mt-1 text-[12px] text-ink-3">
                    The wording is the {TEMPLATE_LABEL[cur.template_key ?? ""] ?? "reminder"} template.{" "}
                    <Link href={templateHref(cur.template_key ?? "")} className="underline underline-offset-2">Edit the template</Link>
                  </p>
                </div>
              ) : (
                <p className="text-ink-2">Nobody here can be reminded right now.</p>
              )}

              <div className="rounded border border-line p-3 text-[12.5px]" data-testid="remind-preview-list">
                {sum.byTemplate.map((g) => (
                  <p key={g.key}><span className="font-medium text-ink">{g.label}</span>: {g.names.join(", ")}</p>
                ))}
                {sum.skipped.length > 0 && (
                  <div className="mt-2 text-ink-2" data-testid="remind-preview-skipped">
                    <p className="text-ink-3">Skipped</p>
                    {sum.skipped.map((s) => <p key={s.id}>{s.first_name}: {s.why}</p>)}
                  </div>
                )}
              </div>
            </>
          )}
        </div>
        <div className="flex items-center justify-end gap-2 border-t border-line px-4 py-3">
          <button type="button" className={buttonQuietClass} onClick={onClose}>Cancel</button>
          <button type="button" className={buttonClass} data-testid="remind-send"
            disabled={pending || !preview || sum.sendIds.length === 0}
            onClick={() => start(async () => {
              const r = await remindCreators(campaignId, sum.sendIds);
              onDone(r?.message ?? "", !!r?.ok);
              router.refresh();
            })}>
            {sendLabel(sum.sendIds.length)}
          </button>
        </div>
      </div>
    </div>
  );
}
