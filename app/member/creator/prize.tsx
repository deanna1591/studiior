"use client";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import { LINK_PLACEHOLDER } from "@/lib/creator";
import { ProfileHint } from "@/components/creator-parts";
import { badLinkLine, creatorLinkClean } from "@/lib/creator-link";
import { shortDay, type Progress, type Visit } from "@/lib/creator-status";
import { submitVisitReel } from "./actions";

const fieldClass = "m-tap w-full rounded-lg border border-line-2 bg-surface px-3 text-[15px] text-ink";

/**
 * Decision 134 (c): a winner's prize. Classes left, valid until, and Book a
 * class (ordinary classes, the same way members book). Hidden once the prize
 * has ended.
 */
export function PrizeSection({ progress: p }: { progress: Progress }) {
  const prize = p.prize;
  if (!prize || prize.withdrawn || p.status === "prize_ended") return null;
  const left = prize.credits_left;
  return (
    <section className="m-card p-5" data-testid="creator-prize">
      <p className="m-micro uppercase tracking-wide text-ink-3">Your prize</p>
      <p className="m-head mt-1 text-[18px] text-ink">
        {left} {left === 1 ? "class" : "classes"} left
      </p>
      {prize.valid_until && <p className="m-body text-ink-2">Valid until {shortDay(prize.valid_until)}</p>}
      <p className="m-sub mt-2 text-ink-2">
        After each class, post one Reel and add its link below.
      </p>
      {left > 0 && (
        <Link href="/book" className="m-tap m-press mt-3 inline-flex items-center justify-center rounded-full px-5 text-[14px] font-bold"
              style={accentSolid()}>
          Book a class
        </Link>
      )}
    </section>
  );
}

/** Decision 134 (c): one row per prize visit, with its due date and the Reel link. */
export function ReelsSection({ progress: p }: { progress: Progress }) {
  const visits = p.visits ?? [];
  if (!p.prize && visits.length === 0) return null;
  return (
    <section className="m-card p-5" data-testid="creator-reels">
      <p className="m-micro uppercase tracking-wide text-ink-3">Your Reels</p>
      {visits.length === 0 ? (
        <p className="m-sub mt-1 text-ink-2">After each class you take with your prize, its Reel shows here with the day it is due.</p>
      ) : (
        <ul className="mt-1 divide-y divide-line">
          {visits.map((v) => <VisitRow key={v.id} v={v} ended={!!p.prize?.withdrawn} />)}
        </ul>
      )}
    </section>
  );
}

function VisitRow({ v, ended }: { v: Visit; ended: boolean }) {
  const router = useRouter();
  const [editing, setEditing] = useState(!v.reel_url && !ended);
  const [url, setUrl] = useState(v.reel_url ?? "");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const state = v.reel_url ? "Reel in" : v.state === "overdue" ? `Overdue since ${shortDay(v.due_on)}` : `Due ${shortDay(v.due_on)}`;

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    setMsg(null);
    if (!url.trim()) return setMsg({ ok: false, text: "Add your Reel link." });
    const link = creatorLinkClean(url);
    if (!link) return setMsg({ ok: false, text: badLinkLine("reel") });
    setBusy(true);
    const res = await submitVisitReel(v.id, link);
    setBusy(false);
    setMsg(res ? { ok: res.ok, text: res.message } : null);
    if (res?.ok) { setEditing(false); router.refresh(); }
  }

  return (
    <li className="py-3" data-testid="creator-visit">
      <div className="flex items-start justify-between gap-3">
        <span>
          <span className="m-body block text-ink">{v.class_name ?? "Class"}</span>
          <span className="m-sub block text-ink-3">{shortDay(v.class_day)}</span>
        </span>
        <span className={`m-sub text-right font-semibold ${v.reel_url ? "text-ink-2" : v.state === "overdue" ? "text-coral" : "text-ink"}`}>{state}</span>
      </div>
      {v.reel_url && !editing && (
        <p className="m-sub mt-1">
          <a href={v.reel_url} target="_blank" rel="noopener noreferrer" className="text-ink underline underline-offset-4">Your Reel</a>
          {!ended && <button type="button" onClick={() => setEditing(true)} className="ml-3 text-ink-2 underline underline-offset-4">Change</button>}
        </p>
      )}
      {editing && (
        <form onSubmit={onSubmit} className="mt-2 space-y-2">
          <label className="m-sub block text-ink-2" htmlFor={`reel-${v.id}`}>Reel link</label>
          <input id={`reel-${v.id}`} value={url} onChange={(e) => setUrl(e.target.value)} inputMode="url"
                 placeholder={LINK_PLACEHOLDER} className={fieldClass} />
          <ProfileHint value={url} />
          <button type="submit" disabled={busy}
            className="m-tap m-press inline-flex items-center justify-center rounded-full px-5 text-[14px] font-bold disabled:opacity-60"
            style={accentSolid()}>
            {busy ? "One moment…" : "Add my Reel"}
          </button>
        </form>
      )}
      {msg && <p className={`m-sub mt-1 ${msg.ok ? "text-ink-2" : "text-coral"}`} role="status">{msg.text}</p>}
    </li>
  );
}
