"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { accentSolid } from "@/lib/accent-pair";
import {
  offerHeadline, optionsIntro, noOptionLine, helpAction, cancelledHeadline, cancelledIntro, optionDetail,
  type FlexOffer, type FlexOption,
} from "@/lib/flex-nudge";
import { flexOffer, flexMove, flexOpened } from "@/app/member/flex-actions";

/**
 * Decision 154 — the flex rescue offer on one booking. It says how many more
 * the class needs and when it is decided, then up to three classes that will
 * run, each with "Move me". Nothing moves until that tap. It re-reads itself
 * every 60 seconds and goes away when the class is decided.
 *
 * `compact` is the Home card: the line and one link to the full offer.
 */
export default function FlexOfferCard({
  bookingId, initial, source = "app", targetId = null, compact = false, record = true,
}: {
  bookingId: string;
  initial: FlexOffer;
  source?: "email" | "push" | "app";
  targetId?: string | null;
  compact?: boolean;
  record?: boolean;
}) {
  const [offer, setOffer] = useState<FlexOffer>(initial);
  const [busy, setBusy] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  const opened = useRef(false);

  // The funnel: the member opened the offer (not the compact Home card).
  useEffect(() => {
    if (compact || !record || opened.current || !offer.show || offer.cancelled) return;
    opened.current = true;
    void flexOpened(bookingId, source);
  }, [bookingId, source, compact, record, offer.show, offer.cancelled]);

  // Live: read again every 60 seconds while the screen is open.
  useEffect(() => {
    if (done) return;
    const t = setInterval(() => {
      if (document.visibilityState !== "visible") return;
      void flexOffer(bookingId).then((o) => setOffer(o));
    }, 60000);
    return () => clearInterval(t);
  }, [bookingId, done]);

  if (done) {
    return (
      <div className="m-card mb-4 p-4" style={{ background: "var(--accent-chip)" }}>
        <p className="m-body font-medium text-ink">{done}</p>
        <Link href="/" className="m-sub mt-2 inline-block text-ink-2 underline underline-offset-2">Back to Home</Link>
      </div>
    );
  }
  if (!offer.show) return null;

  const options: FlexOption[] = offer.options ?? [];
  const ordered = targetId
    ? [...options].sort((a, b) => (a.occurrence_id === targetId ? -1 : 0) - (b.occurrence_id === targetId ? -1 : 0))
    : options;

  if (compact) {
    return (
      <div className="m-card mb-4 p-4">
        <p className="m-body font-medium text-ink">
          {offer.cancelled ? cancelledHeadline(offer) : offerHeadline(offer)}
        </p>
        <Link href={`/move?booking=${encodeURIComponent(bookingId)}&from=app`}
              className="m-sub mt-2 inline-block text-ink underline underline-offset-2">
          {offer.cancelled
            ? (options.length > 0 ? "See classes that will run" : "See the schedule")
            : (options.length > 0 ? "See classes you can move to" : "See how to help it run")}
        </Link>
      </div>
    );
  }

  async function move(target: string) {
    setBusy(target); setNote(null);
    const r = await flexMove(bookingId, target);
    setBusy(null);
    // The class page of the new class says "You're in" and shows the booking.
    if (r.ok) { setDone(r.message); window.location.assign(`/class/${target}?moved=1`); return; }
    setNote(r.message);
    if (r.options) setOffer((o) => ({ ...o, options: r.options }));
    else void flexOffer(bookingId).then((o) => setOffer(o));
  }

  async function share(url: string) {
    try {
      if (navigator.share) { await navigator.share({ url }); return; }
      await navigator.clipboard.writeText(url); setCopied(true);
    } catch { /* the member closed the share sheet */ }
  }

  const help = helpAction(offer);

  return (
    <div className="m-card mb-4 p-4">
      <p className="m-body font-medium text-ink">
        {offer.cancelled ? cancelledHeadline(offer) : offerHeadline(offer)}
      </p>

      {note && <p className="m-sub mt-2 text-ink" role="status">{note}</p>}

      <p className="m-sub mt-2 text-ink-2">
        {offer.cancelled
          ? cancelledIntro(options.length)
          : options.length > 0
            ? optionsIntro({ count: options.length, seat_words: offer.seat_words })
            : noOptionLine(offer)}
      </p>

      {ordered.length > 0 && (
        <div className="mt-3 space-y-3">
          {ordered.map((c) => (
            <div key={c.occurrence_id} className="rounded-2xl border border-line p-3.5">
              {c.label && <p className="m-micro font-semibold text-ink-2">{c.label}</p>}
              <p className="m-body font-semibold text-ink">{c.name}</p>
              <p className="m-sub mt-0.5 text-ink-2">{optionDetail(c)}</p>
              {offer.cancelled ? (
                <Link href={`/class/${c.occurrence_id}`} style={accentSolid()}
                      className="m-tap m-press mt-3 inline-flex items-center rounded-full px-4 text-[13px] font-bold">
                  Book this class
                </Link>
              ) : (
                <button type="button" onClick={() => move(c.occurrence_id)} disabled={busy !== null}
                        style={accentSolid()}
                        className="m-tap m-press mt-3 inline-flex items-center rounded-full px-4 text-[13px] font-bold disabled:opacity-60">
                  {busy === c.occurrence_id ? "Moving you…" : "Move me"}
                </button>
              )}
            </div>
          ))}
        </div>
      )}

      {!offer.cancelled && options.length === 0 && (
        help.kind === "friend" ? (
          <Link href={`/class/${offer.occurrence_id ?? ""}`} style={accentSolid()}
                className="m-tap m-press mt-3 inline-flex items-center rounded-full px-4 text-[13px] font-bold">
            {help.label}
          </Link>
        ) : (
          <button type="button" onClick={() => share(help.url)} style={accentSolid()}
                  className="m-tap m-press mt-3 inline-flex items-center rounded-full px-4 text-[13px] font-bold">
            {copied ? "Link copied" : help.label}
          </button>
        )
      )}

      {offer.cancelled && options.length === 0 && (
        <Link href="/book" className="m-sub mt-2 inline-block text-ink underline underline-offset-2">
          See the schedule
        </Link>
      )}
    </div>
  );
}
