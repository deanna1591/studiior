"use client";

import { useEffect, useMemo, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import EmailComposer from "@/components/staff/email-composer";
import RemindPreview from "./remind-preview";
import { buttonQuietClass } from "@/components/ui";
import {
  AUDIENCES, MESSAGE_TOKENS, REMIND_ALL_LABEL, audienceLabel, confirmLines, fillOpenSessions,
  pickMonth, previewFill, type AudienceCount,
} from "@/lib/creator-open";
import {
  creatorAudience, saveCreatorMessage, sendCreatorMessage, testCreatorMessage,
  type MessageContext, type MessageDraft,
} from "../actions";

export type Draft = { id: string; subject: string; body: string; audience: string; applicant_ids: string[];
                      push_line: string | null; month: string | null; updated_at: string };
export type Sent = { id: string; subject: string; body: string; audience: string; push_line: string | null; month: string | null;
                     sent_at: string; sent: number; skipped: number; delivered: number; failed: number };
export type History = { drafts: Draft[]; sent: Sent[] };

/**
 * Decisions 134 (l) and 134 (m): "Remind all", and "Email creators" with its
 * audience, preview with a real creator's values, test, confirm sheet, optional
 * push, drafts and history. Every action calls a function that checks owner or
 * manager itself.
 */
const monthLabel = (iso: string) =>
  new Intl.DateTimeFormat("en-GB", { month: "long", timeZone: "UTC" }).format(new Date(`${iso.slice(0, 10)}T00:00:00Z`));

export default function Outreach({ campaignId, studioName, timeZone, picked, owing, alreadyToday, context, history }: {
  campaignId: string; studioName: string; timeZone: string; picked: string[];
  owing: number; alreadyToday: number; context: MessageContext; history: History;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [note, setNote] = useState<{ ok: boolean; text: string } | null>(null);
  const [open, setOpen] = useState(false);
  const first = history.drafts[0] ?? null;
  const [id, setId] = useState<string | null>(first?.id ?? null);
  const [subject, setSubject] = useState(first?.subject ?? "");
  const [body, setBody] = useState(first?.body ?? "");
  const [audience, setAudience] = useState(first?.audience ?? "not_booked");
  const [pushOn, setPushOn] = useState(!!first?.push_line);
  const [pushLine, setPushLine] = useState(first?.push_line ?? "");
  const [count, setCount] = useState<AudienceCount | null>(null);
  // Step 69b: Remind all opens the same preview as the round page; it sends nothing itself.
  const [previewOpen, setPreviewOpen] = useState(false);
  // Step 69a: the month the email is about; only months open with creator seats left.
  const [month, setMonth] = useState<string | null>(pickMonth(first?.month, context.months, context.month_start));
  const chosen = context.months.find((m) => m.month_start === month) ?? null;
  const [confirming, setConfirming] = useState(false);
  const pickedKey = picked.join(",");

  useEffect(() => {
    if (!open) return;
    let live = true;
    setCount(null);
    creatorAudience(campaignId, audience, picked).then((r) => { if (live) setCount("error" in r ? null : r); });
    return () => { live = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, audience, pickedKey, campaignId]);

  const draft = (): MessageDraft => ({
    id, subject, body, audience, applicantIds: audience === "ticked" ? picked : [],
    pushLine: pushOn ? pushLine.trim() : "", month,
  });
  const load = (m: { subject: string; body: string; audience: string; push_line: string | null; month: string | null }, draftId: string | null) => {
    setId(draftId); setSubject(m.subject); setBody(m.body); setAudience(m.audience);
    setMonth(pickMonth(m.month, context.months, context.month_start));
    setPushOn(!!m.push_line); setPushLine(m.push_line ?? ""); setOpen(true); setConfirming(false); setNote(null);
  };

  // The preview shows a real creator's values (part 4).
  const vals = useMemo(() => ({
    first_name: count?.sample_first_name ?? "there", campaign_name: context.campaign_name ?? "",
    month: chosen?.month ?? "", seats_left: chosen?.seats_left ?? "", creator_link: context.creator_link,
    post_link: context.post_link, insights_link: context.insights_link, fix_link: context.fix_link,
  }), [count, context, chosen]);
  const noMonth = !chosen;
  const limit = context.sends_today >= 3;
  const fmt = (iso: string) => new Intl.DateTimeFormat("en-GB", {
    timeZone, day: "numeric", month: "short", hour: "numeric", minute: "2-digit",
  }).format(new Date(iso));

  return (
    <div className="mb-3 rounded border border-line p-3" data-testid="creator-outreach">
      <div className="flex flex-wrap items-center gap-2">
        <button type="button" className={buttonQuietClass} disabled={pending || owing === 0} data-testid="remind-all"
          onClick={() => setPreviewOpen(true)}>
          {REMIND_ALL_LABEL} <span className="num">({owing})</span>
        </button>
        <button type="button" className={buttonQuietClass} onClick={() => setOpen(!open)} data-testid="email-creators">
          {open ? "Close the email" : "Email creators"}
        </button>
        <span className="text-[12px] text-ink-3">
          {owing === 0 ? "Nobody owes a post, insights or a fix right now." : `${owing} owe a post, insights or a fix.`}
        </span>
        {note && <span className={`text-[12.5px] ${note.ok ? "text-ink-2" : "text-coral"}`} data-testid="outreach-note">{note.text}</span>}
      </div>
      {previewOpen && (
        <RemindPreview campaignId={campaignId} ids={null} timeZone={timeZone} onClose={() => setPreviewOpen(false)}
          onDone={(text, ok) => { setNote({ ok, text }); setPreviewOpen(false); }} />
      )}

      {open && (
        <div className="mt-3 border-t border-line pt-3">
          <EmailComposer
            subject={subject} onSubject={setSubject} body={body} onBody={setBody} studioName={studioName}
            previewSubject={previewFill(subject, vals)}
            previewBody={previewFill(fillOpenSessions(body, chosen?.sessions ?? []), vals)}
            subjectPlaceholder="What creators will see first"
            onSendTest={async () => {
              const r = await testCreatorMessage(campaignId, draft());
              if ("error" in r) return { error: r.error };
              if (r.id) setId(r.id);
              return { sentence: r.sentence };
            }}
            previewFooter={
              <p className="mt-6 border-t border-line pt-3 text-[12px] leading-4 text-ink-3">
                You are receiving this because you applied to {context.campaign_name} at {studioName}.{" "}
                <span className="underline">Unsubscribe</span>
              </p>
            }
            actions={
              <>
                <button type="button" disabled={pending} className={buttonQuietClass}
                  onClick={() => start(async () => {
                    const r = await saveCreatorMessage(campaignId, draft());
                    if ("error" in r) return setNote({ ok: false, text: r.error });
                    if (r.id) setId(r.id);
                    setNote({ ok: true, text: r.sentence ?? "Draft saved." });
                    router.refresh();
                  })}>
                  Save draft
                </button>
                <button type="button" disabled={pending || !count || count.count === 0 || noMonth || limit}
                  onClick={() => setConfirming(true)} data-testid="email-send"
                  className="rounded bg-ink px-3 py-2 text-[13px] font-medium text-paper hover:bg-ink-2 disabled:opacity-50">
                  Send
                </button>
              </>
            }
          >
            <fieldset className="mt-5 rounded border border-line p-3">
              <legend className="px-1 text-[12px] font-medium text-ink-2">Who it goes to</legend>
              <div className="space-y-1.5">
                {AUDIENCES.map((a) => (
                  <label key={a.key} className="flex items-start gap-2 text-[13px] text-ink">
                    <input type="radio" name="creator-audience" className="mt-1" checked={audience === a.key}
                           onChange={() => setAudience(a.key)} />
                    <span>{a.label}{a.key === "ticked" && <span className="num"> ({picked.length})</span>}
                      <span className="block text-[11.5px] text-ink-3">{a.hint}</span></span>
                  </label>
                ))}
              </div>
              <p className="mt-3 text-[13px] leading-5 text-ink" data-testid="audience-count">
                {count === null ? "Counting…" : <>Will go to <span className="num font-semibold">{count.count}</span>{" "}
                  {count.count === 1 ? "creator" : "creators"}.
                  {count.unsubscribed > 0 && <> {count.unsubscribed} unsubscribed.</>}
                  {count.emailed_today > 0 && <> {count.emailed_today} already emailed today.</>}</>}
              </p>
              <p className="mt-1 text-[12px] text-ink-3">
                Withdrawn and not-selected creators are left out unless you tick them. Only applicants of this
                campaign can be reached.
              </p>
            </fieldset>

            <label className="mt-3 block text-[13px] text-ink">
              <span className="block text-[11px] text-ink-3">Month</span>
              <select value={month ?? ""} onChange={(e) => setMonth(e.target.value || null)} data-testid="email-month"
                className="mt-1 rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink">
                {context.months.length === 0 && <option value="">No month open</option>}
                {context.months.map((m) => (
                  <option key={m.month_start} value={m.month_start}>
                    {m.month}: {m.seats_left} creator {m.seats_left === 1 ? "seat" : "seats"} left
                  </option>
                ))}
              </select>
            </label>

            <div className="mt-3 rounded border border-line p-3 text-[12.5px] text-ink-2">
              <p>Tokens: {MESSAGE_TOKENS.join(" ")}</p>
              <p className="mt-1">A button: [Book my session]({"{creator_link}"}){"{button}"} on its own line.</p>
              <p className="mt-1" data-testid="open-month">
                {chosen
                  ? `${chosen.month}: ${chosen.sessions.length} ${chosen.sessions.length === 1 ? "session" : "sessions"} with seats, ${chosen.seats_left} creator ${chosen.seats_left === 1 ? "seat" : "seats"} left.`
                  : "No creator sessions are open for booking."}
              </p>
              {limit && <p className="mt-1 text-coral">Three creator emails have gone out today. The next one can go tomorrow.</p>}
            </div>

            <label className="mt-3 flex items-center gap-2 text-[13px] text-ink">
              <input type="checkbox" checked={pushOn} onChange={(e) => setPushOn(e.target.checked)} />
              Also send a push to creators who have the app
            </label>
            {pushOn && (
              <input value={pushLine} onChange={(e) => setPushLine(e.target.value.slice(0, 140))}
                placeholder="A short line for the phone" aria-label="Push line"
                className="mt-1 w-full rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink" />
            )}

            {confirming && count && (
              <div className="mt-3 rounded border border-ink p-3" role="dialog" aria-label="Confirm send" data-testid="confirm-sheet">
                {confirmLines(count, { audience, push: pushOn && !!pushLine.trim(), month: chosen?.month }).map((l) => (
                  <p key={l} className="text-[13px] text-ink">{l}</p>
                ))}
                <div className="mt-2 flex gap-2">
                  <button type="button" disabled={pending}
                    className="rounded bg-ink px-3 py-2 text-[13px] font-medium text-paper disabled:opacity-50"
                    onClick={() => start(async () => {
                      const r = await sendCreatorMessage(campaignId, draft());
                      setConfirming(false);
                      if ("error" in r) return setNote({ ok: false, text: r.error });
                      setNote({ ok: true, text: r.sentence ?? "Sent." });
                      setId(null); setOpen(false);
                      router.refresh();
                    })}>
                    Send now
                  </button>
                  <button type="button" className={buttonQuietClass} onClick={() => setConfirming(false)}>Not yet</button>
                </div>
              </div>
            )}
          </EmailComposer>
        </div>
      )}

      {(history.drafts.length > 0 || history.sent.length > 0) && (
        <div className="mt-3 border-t border-line pt-2" data-testid="creator-message-history">
          <p className="text-[12px] uppercase tracking-wide text-ink-3">Emails to creators</p>
          <ul className="divide-y divide-line">
            {history.drafts.map((d) => (
              <li key={d.id} className="flex flex-wrap items-center justify-between gap-2 py-1.5 text-[13px]">
                <span><span className="text-ink-3">Draft · {audienceLabel(d.audience)}{d.month ? ` · ${monthLabel(d.month)}` : ""} · </span>{d.subject || "No subject"}</span>
                <button type="button" className="text-[12.5px] underline underline-offset-2" onClick={() => load(d, d.id)}>Open</button>
              </li>
            ))}
            {history.sent.map((m) => (
              <li key={m.id} className="flex flex-wrap items-center justify-between gap-2 py-1.5 text-[13px]">
                <span>
                  <span className="text-ink-3">{fmt(m.sent_at)} · {audienceLabel(m.audience)}{m.month ? ` · ${monthLabel(m.month)} sessions` : ""} · </span>{m.subject}
                  <span className="block text-[12px] text-ink-2">
                    <span className="num">{m.sent}</span> sent · <span className="num">{m.delivered}</span> delivered · <span className="num">{m.skipped}</span> skipped
                    {m.failed > 0 && <> · <span className="num">{m.failed}</span> not delivered</>}
                  </span>
                </span>
                <button type="button" className="text-[12.5px] underline underline-offset-2" onClick={() => load(m, null)}>Use again</button>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}
