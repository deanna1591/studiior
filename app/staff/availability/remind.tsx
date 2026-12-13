"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { remindCoaches } from "../my/actions";
import { remindConfirm, remindLabel, remindToast } from "@/lib/availability-reminders";

/**
 * Decision 140 parts 1 and 4: "Remind coaches" and "Copy link".
 *
 * The count on the button is who the reminder would reach right now (no
 * submission, a draft or changes requested, with a login, not already reminded
 * today), so the studio sees it before sending. The database decides again at
 * the press; the toast says how many it actually reached.
 */
export default function RemindCoaches({ period, month, count, link, canRemind }: {
  period: string; month: string; count: number; link: string; canRemind: boolean;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  return (
    <div className="mb-5" data-testid="remind-coaches">
      <div className="flex flex-wrap items-center gap-2">
        <button type="button" disabled={pending || !canRemind || count === 0}
                className="rounded-lg bg-ink px-3.5 py-2 text-[13px] font-medium text-surface disabled:opacity-50"
                onClick={() => {
                  if (!window.confirm(remindConfirm(count, month))) return;
                  setError(null);
                  start(async () => {
                    const r = await remindCoaches(period);
                    if (!r.ok) { setError(r.message); return; }
                    window.dispatchEvent(new CustomEvent("studiior:toast", { detail: remindToast(r.sent) }));
                    router.refresh();
                  });
                }}>
          {pending ? "Sending…" : remindLabel(count)}
        </button>
        <button type="button"
                className="rounded-lg border border-line-2 px-3 py-2 text-[13px] text-ink-2"
                onClick={async () => {
                  try {
                    await navigator.clipboard.writeText(link);
                    setCopied(true);
                    window.setTimeout(() => setCopied(false), 2500);
                  } catch {
                    window.prompt("Copy this link", link);
                  }
                }}>
          {copied ? "Link copied" : "Copy link"}
        </button>
      </div>
      {error && (
        <p className="mt-2 text-[13px] leading-[19px] text-ink" role="alert"
           style={{ borderLeft: "3px solid var(--coral)", paddingLeft: 8 }}>
          {error}
        </p>
      )}
    </div>
  );
}
