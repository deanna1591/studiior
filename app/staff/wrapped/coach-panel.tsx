"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Notice, buttonClass, buttonQuietClass } from "@/components/ui";
import { setCoachWrappedStatus, sendCoachWrappedTest, type WrappedState } from "./actions";

export type CoachRow = { id: string; name: string; classes: number; email_ok: boolean; push_ok: boolean };
export type CoachAdmin = {
  coach_status: string; coach_published_at: string | null; coach_paused_at: string | null;
  before_end: boolean; is_owner: boolean; coaches: CoachRow[];
  counts: { emailed: number; pushed: number; held: number; goals: number };
  test_email: string | null;
};

const people = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;
const STATUS: Record<string, { word: string; line: string }> = {
  draft: { word: "Draft", line: "No coach can see it yet." },
  published: { word: "Published to coaches", line: "Eligible coaches can see it." },
  paused: { word: "Paused for coaches", line: "No coach can see it." },
};

/**
 * Decision 152, build 6 — the Coaches block: the coach version's own state,
 * Publish to coaches, Pause and Resume, each behind a step that says exactly
 * what will happen and to how many coaches, the coach test email, and the
 * list to preview as any eligible coach.
 *
 * It is separate from the member block above: nothing here shows, hides or
 * sends anything to a member. Before the season's last day has passed,
 * publishing takes two confirmations and only the owner can give them; the
 * database refuses anything else.
 */
export default function CoachPanel({
  seasonId, seasonName, endsLabel, admin,
}: { seasonId: string; seasonName: string; endsLabel: string; admin: CoachAdmin }) {
  const router = useRouter();
  const [step, setStep] = useState<null | "publish" | "publish2" | "pause" | "resume">(null);
  const [note, setNote] = useState<WrappedState>(null);
  const [busy, start] = useTransition();

  const run = (action: "publish" | "pause" | "resume", confirmEarly = false) => start(async () => {
    const r = await setCoachWrappedStatus(seasonId, action, confirmEarly);
    setNote(r); setStep(null);
    if (r?.ok) router.refresh();
  });
  const test = () => start(async () => { setNote(await sendCoachWrappedTest(seasonId)); });

  const status = admin.coach_status;
  const st = STATUS[status] ?? { word: status, line: "" };
  const n = admin.coaches.length;
  const emails = admin.coaches.filter((c) => c.email_ok).length;
  const pushes = admin.coaches.filter((c) => c.push_ok).length;
  const coaches = people(n, "eligible coach", "eligible coaches");
  const c = admin.counts;
  const told = status !== "draft"
    ? ` Told so far: ${c.emailed} by email, ${c.pushed} by push${c.held ? `, ${c.held} held` : ""}.`
    : "";
  const publishWhat = (
    <>
      <p><b>{coaches}</b> will see the banner on the coach app&rsquo;s home and their own Wrapped straight away.</p>
      <p className="mt-1">One email goes to <b>{people(emails, "coach", "coaches")}</b> (eligible, with a coach login).</p>
      <p className="mt-1">One push goes to <b>{people(pushes, "coach", "coaches")}</b> (eligible, with notifications on). In quiet hours it waits until 8:00.</p>
      <p className="mt-1">Each coach is told once for this season. Pausing and resuming never sends it again.</p>
      <p className="mt-1">Members are not told anything and see nothing new.</p>
    </>
  );

  return (
    <div className="max-w-2xl" data-testid="wrapped-coach-panel">
      <p className="mb-1 text-[13px] leading-[20px] text-ink-2" data-testid="wrapped-coach-status">
        <b className="text-ink">{st.word}.</b> {st.line}{told}
      </p>
      <p className="mb-3 text-[13px] leading-[20px] text-ink-2" data-testid="wrapped-coach-counts">
        <b className="text-ink">{n}</b> eligible {n === 1 ? "coach" : "coaches"}: a coach with 1 or more classes with a checked-in member in the season.
        This is separate from the member version: publishing one never publishes the other.
        {c.goals > 0 ? ` ${people(c.goals, "coach has", "coaches have")} set a goal.` : ""}
      </p>

      <div className="rounded-xl border border-line bg-surface p-4">
        {note && <Notice kind={note.ok ? "ok" : "error"}>{note.message}</Notice>}

        {step === null && (
          <div className="flex flex-wrap items-center gap-3">
            {status === "draft" && (
              <button className={buttonClass} disabled={busy || n === 0} onClick={() => { setNote(null); setStep("publish"); }} data-testid="wrapped-coach-publish">
                Publish to coaches…
              </button>
            )}
            {status === "published" && (
              <button className={buttonQuietClass} disabled={busy} onClick={() => { setNote(null); setStep("pause"); }} data-testid="wrapped-coach-pause">
                Pause for coaches…
              </button>
            )}
            {status === "paused" && (
              <button className={buttonClass} disabled={busy} onClick={() => { setNote(null); setStep("resume"); }} data-testid="wrapped-coach-resume">
                Resume for coaches…
              </button>
            )}
            <button className={buttonQuietClass} disabled={busy || !admin.test_email} onClick={test} data-testid="wrapped-coach-test-email">
              {busy ? "Working…" : "Send me a test email"}
            </button>
            <span className="text-[12px] leading-[16px] text-ink-3">
              {admin.test_email
                ? `The test goes only to ${admin.test_email}. It is the coach email with sample figures.`
                : "There is no email on file for your staff login."}
            </span>
          </div>
        )}

        {step === "publish" && admin.before_end && !admin.is_owner && (
          <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-coach-confirm">
            <p className="font-semibold">The season has not ended yet.</p>
            <p className="mt-1">It runs until {endsLabel}. Only the owner can publish before then, after confirming twice.</p>
            <div className="mt-3"><button className={buttonQuietClass} onClick={() => setStep(null)}>Back</button></div>
          </div>
        )}

        {step === "publish" && admin.before_end && admin.is_owner && (
          <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-coach-confirm">
            <p className="font-semibold">Publish {seasonName} to coaches before the season ends?</p>
            <p className="mt-1">The season runs until {endsLabel}. If you publish now, classes taught after today still change coaches&rsquo; figures, and the email names the numbers as they stand today.</p>
            <div className="mt-2">{publishWhat}</div>
            <div className="mt-3 flex flex-wrap gap-3">
              <button className={buttonQuietClass} onClick={() => setStep("publish2")} data-testid="wrapped-coach-confirm-early">Publish early…</button>
              <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
            </div>
          </div>
        )}

        {step === "publish2" && (
          <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-coach-confirm">
            <p className="font-semibold">Confirm a second time: publish to coaches before {endsLabel}?</p>
            <p className="mt-1">This cannot be unsent. {people(emails, "email", "emails")} and {people(pushes, "push", "pushes")} go out now, to coaches only.</p>
            <div className="mt-3 flex flex-wrap gap-3">
              <button className={buttonClass} disabled={busy} onClick={() => run("publish", true)} data-testid="wrapped-coach-confirm-yes">
                {busy ? "Publishing…" : `Yes, publish early to ${coaches}`}
              </button>
              <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
            </div>
          </div>
        )}

        {step === "publish" && !admin.before_end && (
          <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-coach-confirm">
            <p className="font-semibold">Publish {seasonName} to coaches?</p>
            <div className="mt-1">{publishWhat}</div>
            <p className="mt-1">An email or a push cannot be unsent.</p>
            <div className="mt-3 flex flex-wrap gap-3">
              <button className={buttonClass} disabled={busy} onClick={() => run("publish")} data-testid="wrapped-coach-confirm-yes">
                {busy ? "Publishing…" : `Yes, publish to ${coaches}`}
              </button>
              <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
            </div>
          </div>
        )}

        {step === "pause" && (
          <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-coach-confirm">
            <p className="font-semibold">Pause {seasonName} for coaches?</p>
            <p className="mt-1">The banner on the coach app&rsquo;s home and the coach Wrapped page disappear for all <b>{coaches}</b> at once.</p>
            <p className="mt-1">A goal a coach already saved is kept.</p>
            <p className="mt-1">Any coach already told is never told again. Resume sends only the messages Pause held back.</p>
            <p className="mt-1">The member version is not touched.</p>
            <div className="mt-3 flex flex-wrap gap-3">
              <button className={buttonClass} disabled={busy} onClick={() => run("pause")} data-testid="wrapped-coach-confirm-yes">
                {busy ? "Pausing…" : `Yes, hide it from ${coaches}`}
              </button>
              <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
            </div>
          </div>
        )}

        {step === "resume" && (
          <div className="text-[14px] leading-[21px] text-ink" data-testid="wrapped-coach-confirm">
            <p className="font-semibold">Resume {seasonName} for coaches?</p>
            <p className="mt-1">The banner and the coach Wrapped page come back for <b>{coaches}</b>.</p>
            <p className="mt-1">No coach gets a second email or push. {people(c.held, "held message that never left goes", "held messages that never left go")} now.</p>
            <div className="mt-3 flex flex-wrap gap-3">
              <button className={buttonClass} disabled={busy} onClick={() => run("resume")} data-testid="wrapped-coach-confirm-yes">
                {busy ? "Resuming…" : `Yes, show it to ${coaches} again`}
              </button>
              <button className={buttonQuietClass} onClick={() => setStep(null)}>Cancel</button>
            </div>
          </div>
        )}
      </div>

      <p className="mb-2 mt-4 text-[13px] leading-[20px] text-ink-2">
        Pick a coach to open their Wrapped exactly as they would see it, whatever the status. Their regulars are shown here for your review; they never appear on a shared image. Nothing is saved or sent from a preview. "Preview the email" shows the email that coach would receive.
      </p>
      {n === 0
        ? <p className="text-[14px] text-ink-2">No coach is eligible yet.</p>
        : (
          <ul className="max-w-xl divide-y divide-line overflow-hidden rounded-xl border border-line bg-surface" data-testid="wrapped-coach-picker">
            {admin.coaches.map((x) => (
              <li key={x.id} className="flex items-center">
                <a href={`/wrapped/coach/${x.id}?season=${seasonId}`} className="flex min-w-0 flex-1 items-center justify-between gap-3 px-4 py-3">
                  <span className="min-w-0 truncate text-[15px] text-ink">{x.name}</span>
                  <span className="shrink-0 text-[13px] text-ink-2">
                    {x.classes} {x.classes === 1 ? "class" : "classes"}
                    {x.email_ok ? "" : " · no login, no email"}
                  </span>
                </a>
                {/* Build 6b: the email this coach would be sent. Nothing is sent. */}
                <a href={`/wrapped/email?season=${seasonId}&kind=coach&id=${x.id}`}
                   className="shrink-0 border-l border-line px-3 py-3 text-[13px] text-ink underline" data-testid="wrapped-coach-email-link">
                  Preview the email
                </a>
              </li>
            ))}
          </ul>
        )}
      <p className="mt-3 text-[13px] leading-[20px] text-ink-2">
        The coach email and push are templates you can edit:{" "}
        <a className="underline" href="/settings/templates/wrapped_coach_ready">the coach email</a> and{" "}
        <a className="underline" href="/settings/templates/wrapped_coach_ready_push">the coach push</a>.
      </p>
    </div>
  );
}
