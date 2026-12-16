"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState, useTransition } from "react";
import { buttonClass, buttonQuietClass } from "@/components/ui";
import { allowAgain, doItNow, markDone, refreshReview, skipAction, type ListResult } from "@/app/staff/action-list-actions";
import { EFFORT, KIND, doTarget, gainText, pageFor, type OwnerAction } from "@/lib/action-drafts";
import { planDate } from "@/lib/class-plan";
import { formatMoney } from "@/lib/format-money";

const SURE = { low: "Low confidence", medium: "Medium confidence", high: "High confidence" } as const;
const REASONS: [string | null, string][] = [["not_now", "Not now"], ["tried", "Tried it"], ["not_us", "Does not suit us"], [null, "No reason"]];
const WRITING: Record<string, string> = { email: "Writing the email…", push: "Writing the push…", post: "Writing the caption…" };

function Action({ a, money }: { a: OwnerAction; money: (c: number) => string }) {
  const [skip, setSkip] = useState(false);
  const [busy, setBusy] = useState<"do" | "done" | "skip" | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [pending, start] = useTransition();
  const router = useRouter();
  const kind = a.do_it?.kind ?? "";
  const target = doTarget(a);
  const lower = (s: string) => s.replace(/^./, (c) => c.toLowerCase());
  const gain = gainText(a.low_cents, a.high_cents, money);
  const run = (what: typeof busy, fn: () => Promise<ListResult | undefined>) => start(async () => {
    setBusy(what); setErr(null);
    // A failed call says so here: a button that does nothing looks broken.
    const r = await fn().catch((): ListResult => ({ ok: false, message: "That did not open. Check the connection and try again." }));
    if (r?.ok && r.to) { router.push(r.to); return; }   // stays on "Opening" until the page is there
    if (r && !r.ok) setErr(r.message);
    setBusy(null);
  });
  return (
    <li className="panel p-4" data-testid="owner-action">
      <div className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-1">
        <h3 className="min-w-0 flex-1 basis-64 text-[15px] font-semibold leading-[21px] text-ink">{a.title}</h3>
        {gain
          ? <p className="text-[13px] leading-[19px] text-ink"><span className="num font-medium">{gain}</span><span className="text-ink-2"> · {SURE[a.confidence ?? "low"]}</span></p>
          : <p className="text-[13px] leading-[19px] text-ink-2">An idea, no figure yet</p>}
      </div>
      <p className="mt-1 max-w-[76ch] text-[13px] leading-[19px] text-ink-2">{a.why}</p>
      <p className="mt-2 text-[12px] leading-[17px] text-ink-2">
        {KIND[a.kind]} · {EFFORT[a.effort]} · <span style={a.late ? { color: "var(--coral)" } : undefined}>{a.late ? "was due" : "by"} {planDate(a.due_on)}</span>
        {a.carried && " · from an earlier week"}{gain && a.basis && ` · based on ${a.basis}`}
      </p>
      <details className="mt-2" open={target.does === "steps"} data-testid="action-steps">
        <summary className="cursor-pointer text-[13px] leading-[18px] text-lime-text">How to do it</summary>
        <ol className="mt-1.5 list-decimal space-y-1.5 pl-5 text-[13px] leading-[19px] text-ink">
          {a.steps.map((s, i) => <li key={i}>{s.text}{" "}<Link href={pageFor(s.page)[0]} className="whitespace-nowrap text-lime-text underline-offset-4 hover:underline">{pageFor(s.page)[1]}</Link></li>)}
        </ol>
      </details>
      <div className="mt-3 flex flex-wrap items-center gap-2">
        {target.does === "open" && <Link href={target.href} className={buttonClass} data-testid="do-it-now">Do it now: {lower(target.label)}</Link>}
        {target.does === "draft" && (
          <button type="button" disabled={pending || busy === "do"} className={buttonClass} data-testid="do-it-now" onClick={() => run("do", () => doItNow(a.id))}>
            {busy === "do" ? WRITING[a.drafted ? "" : kind] ?? "Opening…" : `Do it now: ${a.drafted ? "open the draft" : lower(target.label)}`}
          </button>
        )}
        <button type="button" disabled={pending} className={buttonQuietClass} data-testid="action-done" onClick={() => run("done", () => markDone(a.id))}>{busy === "done" ? "Saving…" : "Done"}</button>
        <button type="button" disabled={pending} className={buttonQuietClass} aria-expanded={skip} onClick={() => setSkip((v) => !v)}>{busy === "skip" ? "Saving…" : "Skip"}</button>
      </div>
      {skip && (
        <div className="mt-2 rounded border border-line bg-paper p-2.5">
          <p className="text-[13px] leading-[18px] text-ink">Why? It stays away for 8 weeks. &ldquo;Does not suit us&rdquo; keeps it away until you allow it again.</p>
          <div className="mt-2 flex flex-wrap gap-2">
            {REASONS.map(([v, l]) => <button key={l} type="button" disabled={pending} className={buttonQuietClass} onClick={() => run("skip", () => skipAction(a.id, v))}>{l}</button>)}
          </div>
        </div>
      )}
      {err && <p className="mt-2 text-[13px] text-coral" role="status">{err}</p>}
    </li>
  );
}

export default function ActionList({ actions, currency }: { actions: OwnerAction[]; currency: string }) {
  const money = (c: number) => formatMoney(c, currency);
  return <ul className="space-y-2">{actions.map((a) => <Action key={a.id} a={a} money={money} />)}</ul>;
}

/** Once a day. While the review is being written the page looks again by itself. */
export function RefreshReview({ can, pending }: { can: boolean; pending: boolean }) {
  const router = useRouter();
  const [busy, start] = useTransition();
  const [said, setSaid] = useState<string | null>(null);
  useEffect(() => {
    if (!pending) return;
    let n = 0;
    const t = setInterval(() => { if (++n > 40) clearInterval(t); else router.refresh(); }, 15_000);
    return () => clearInterval(t);
  }, [pending, router]);
  return (
    <div className="text-right">
      {pending ? <p className="text-[12px] leading-[17px] text-ink-2" role="status">The review is being written. This list updates by itself in a few minutes.</p>
        : can ? (
          <button type="button" disabled={busy} className={buttonQuietClass} data-testid="refresh-review"
            onClick={() => start(async () => { const r = await refreshReview(); setSaid(r.message ?? null); })}>{busy ? "Starting…" : "Review again"}</button>
        ) : <p className="text-[12px] leading-[17px] text-ink-2">Reviewed today. It can run again tomorrow.</p>}
      {said && !pending && <p className="mt-1 max-w-[40ch] text-[12px] leading-[17px] text-ink-2" role="status">{said}</p>}
    </div>
  );
}

export function AllowAgain({ id }: { id: string }) {
  const [busy, start] = useTransition();
  return <button type="button" disabled={busy} className="shrink-0 text-lime-text underline-offset-4 hover:underline" onClick={() => start(async () => { await allowAgain(id); })}>{busy ? "…" : "Allow again"}</button>;
}
