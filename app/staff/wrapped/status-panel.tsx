"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Notice, buttonClass, buttonQuietClass } from "@/components/ui";
import { setWrappedStatus, sendWrappedTest, type WrappedState } from "./actions";

export type StatusCounts = {
  members: number; coaches: number; email: number; push: number;
  emailed: number; pushed: number; held: number; offers_started: number;
};

const people = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;

/**
 * Decision 152, build 4 — Publish, Pause and Resume, each behind a step that
 * says exactly what will happen and to how many people, and the test email.
 *
 * Before the season's last day has passed, publishing takes two confirmations
 * and only the owner can give them; the database refuses anything else.
 */
export default function StatusPanel({
  seasonId, seasonName, status, endsLabel, beforeEnd, isOwner, counts, testEmail,
}: {
  seasonId: string; seasonName: string; status: string; endsLabel: string;
  beforeEnd: boolean; isOwner: boolean; counts: StatusCounts; testEmail: string | null;
}) {
  const router = useRouter();
  const [step, setStep] = useState<null | "publish" | "publish2" | "pause" | "resume">(null);
  const [note, setNote] = useState<WrappedState>(null);
  const [busy, start] = useTransition();

  const run = (action: "publish" | "pause" | "resume", confirmEarly = false) => start(async () => {
    const r = await setWrappedStatus(seasonId, action, confirmEarly);
    setNote(r); setStep(null);
    if (r?.ok) router.refresh();
  });
  const test = () => start(async () => { setNote(await sendWrappedTest(seasonId)); });

  const members = people(counts.members, "eligible member", "eligible members");
  const publishWhat = (
    <>
      <p><b>{members}</b> will see the Home banner, the What&rsquo;s on card and their Wrapped straight away.</p>
      <p className="mt-1">One email goes to <b>{people(counts.email, "member", "members")}</b> (eligible, with marketing consent).</p>
      <p className="mt-1">One push goes to <b>{people(counts.push, "member", "members")}</b> (eligible, with push on and Offers and news switched on). In quiet hours it waits until 8:00.</p>
      <p className="mt-1">Each person is told once for this season. Pausing and resuming never sends it again.</p>
      <p className="mt-1">Staff logins and test accounts get nothing.</p>
    </>
  );

  return (
    <div className="max-w-2xl rounded-xl border border-line bg-surface p-4" data-testid="wrapped-status-panel">
      {note && <Notice kind={note.ok ? "ok" : "error"}>{note.message}</Notice>}

      {step === null && (
        <div className="flex flex-wrap items-center gap-3">
          {status === "draft" && (
            <button className={buttonClass} disabled={busy} onClick={() => { setNote(null); setStep("publish"); }} data-testid="wrapped-publish">
              Publish…
            </button>
          )}
          {status === "published" && (
            <button className={buttonQuietClass} disabled={busy} onClick={() => { setNote(null); setStep("pause"); }} data-testid="wrapped-pause">
              Pause…
            </button>
          )}
          {status === "paused" && (
            <button className={buttonClass} disabled={busy} onClick={() => { setNote(null); setStep("resume"); }} data-testid="wrapped-resume">
              Resume…
            </button>
          )}
          <button className={buttonQuietClass} disabled={busy || !testEmail} onClick={test} data-testid="wrapped-test-email">
            {busy ? "Working…" : "Send me a test email"}
          </button>
          <span className="text-[12px] leading-[16px] text-ink-3">
            {testEmail
              ? `The test goes only to ${testEmail}. It is the real email with your own name.`
              : "There is no email on file for your staff login."}
          </span>
        </div>
      )}

      {step === "publish" && beforeEnd && !isOwner && (
        <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-confirm">
          <p className="font-semibold">The season has not ended yet.</p>
          <p className="mt-1">It runs until {endsLabel}. Only the owner can publish before then, after confirming twice.</p>
          <div className="mt-3"><button className={buttonQuietClass} onClick={() => setStep(null)}>Back</button></div>
        </div>
      )}

      {step === "publish" && beforeEnd && isOwner && (
        <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-confirm">
          <p className="font-semibold">Publish {seasonName} before the season ends?</p>
          <p className="mt-1">The season runs until {endsLabel}. If you publish now, classes checked in after today still change members&rsquo; figures, and the email names the number as it stands today.</p>
          <div className="mt-2">{publishWhat}</div>
          <div className="mt-3 flex flex-wrap gap-3">
            <button className={buttonQuietClass} onClick={() => setStep("publish2")} data-testid="wrapped-confirm-early">Publish early…</button>
            <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
          </div>
        </div>
      )}

      {step === "publish2" && (
        <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-confirm">
          <p className="font-semibold">Confirm a second time: publish before {endsLabel}?</p>
          <p className="mt-1">This cannot be unsent. {people(counts.email, "email", "emails")} and {people(counts.push, "push", "pushes")} go out now.</p>
          <div className="mt-3 flex flex-wrap gap-3">
            <button className={buttonClass} disabled={busy} onClick={() => run("publish", true)} data-testid="wrapped-confirm-yes">
              {busy ? "Publishing…" : `Yes, publish early to ${members}`}
            </button>
            <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
          </div>
        </div>
      )}

      {step === "publish" && !beforeEnd && (
        <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-confirm">
          <p className="font-semibold">Publish {seasonName}?</p>
          <div className="mt-1">{publishWhat}</div>
          <p className="mt-1">An email or a push cannot be unsent.</p>
          <div className="mt-3 flex flex-wrap gap-3">
            <button className={buttonClass} disabled={busy} onClick={() => run("publish")} data-testid="wrapped-confirm-yes">
              {busy ? "Publishing…" : `Yes, publish to ${members}`}
            </button>
            <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
          </div>
        </div>
      )}

      {step === "pause" && (
        <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-confirm">
          <p className="font-semibold">Pause {seasonName}?</p>
          <p className="mt-1">The Home banner, the What&rsquo;s on card and the Wrapped page disappear for all <b>{members}</b> at once.</p>
          <p className="mt-1">{people(counts.offers_started, "offer already started keeps", "offers already started keep")} running to its own end.</p>
          <p className="mt-1">Emails and pushes already sent stay sent. Any still waiting to leave are held and go when you resume.</p>
          <div className="mt-3 flex flex-wrap gap-3">
            <button className={buttonClass} disabled={busy} onClick={() => run("pause")} data-testid="wrapped-confirm-yes">
              {busy ? "Pausing…" : `Yes, hide it from ${members}`}
            </button>
            <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
          </div>
        </div>
      )}

      {step === "resume" && (
        <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-confirm">
          <p className="font-semibold">Resume {seasonName}?</p>
          <p className="mt-1">The Home banner, the What&rsquo;s on card and the Wrapped page come back for <b>{members}</b>.</p>
          <p className="mt-1">Nobody gets a second email or push. {people(counts.held, "held message that never left goes", "held messages that never left go")} now.</p>
          <div className="mt-3 flex flex-wrap gap-3">
            <button className={buttonClass} disabled={busy} onClick={() => run("resume")} data-testid="wrapped-confirm-yes">
              {busy ? "Resuming…" : `Yes, show it to ${members} again`}
            </button>
            <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
          </div>
        </div>
      )}
    </div>
  );
}
