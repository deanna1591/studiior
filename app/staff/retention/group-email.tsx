"use client";

import { useEffect, useRef, useState, useTransition } from "react";
import { accentSolid } from "@/lib/accent-pair";
import EmailComposer from "@/components/staff/email-composer";
import { FALLBACK_NOTE, type Fallback } from "@/lib/action-drafts";
import { GROUPS, recipients, type GroupKey, type Person } from "@/lib/retention-groups";
import { openGroupEmail, sendGroupEmail, testGroupEmail } from "./group-actions";

/**
 * Decision 106 (b): "Email selected". The draft is written when this opens.
 * Nothing is saved or sent until Approve and send, which needs a test of the
 * text as it stands.
 */
export default function GroupEmail({ group, memberIds, studioName, onClose, onSent }: {
  group: GroupKey; memberIds: string[]; studioName: string; onClose: () => void; onSent: (sentence: string) => void;
}) {
  const [people, setPeople] = useState<Person[] | null>(null);
  const [subject, setSubject] = useState("");
  const [body, setBody] = useState("");
  const [by, setBy] = useState<{ ai: boolean; fallback: Fallback | null }>({ ai: false, fallback: null });
  const [tested, setTested] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [pending, start] = useTransition();
  // One id per opening, so a second tap is the same email and not another one.
  const id = useRef<string | null>(null);
  const asked = useRef(false);

  useEffect(() => {
    if (asked.current) return;
    asked.current = true;
    id.current = crypto.randomUUID();
    openGroupEmail(group, memberIds).then((r) => {
      if (!r.ok) { setProblem(r.message); return; }
      setSubject(r.subject); setBody(r.body); setBy({ ai: r.ai, fallback: r.fallback }); setPeople(r.people);
    }).catch(() => setProblem("The draft could not be written. Close this and try again."));
  }, [group, memberIds]);

  const r = people ? recipients(people) : null;
  const text = `${subject}\n${body}`;
  const ready = tested === text;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4" role="dialog" aria-modal="true" aria-label={`Email ${GROUPS[group].title}`}>
      <button aria-label="Close" className="absolute inset-0 bg-black/25" onClick={onClose} />
      <div className="relative max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-xl bg-surface p-4 shadow-xl" data-testid="group-email">
        <div className="mb-2 flex items-center justify-between">
          <h3 className="text-[14px] font-semibold text-ink">{GROUPS[group].title}</h3>
          <button onClick={onClose} className="text-ink-3 hover:text-ink" aria-label="Close">✕</button>
        </div>
        {!r && !problem && <p className="py-6 text-[13px] text-ink-2" role="status">Writing the draft…</p>}
        {r && (
          <div className="mb-3 rounded border border-line px-3 py-2 text-[13px] leading-[19px] text-ink" data-testid="group-recipients">
            <details>
              <summary className="cursor-pointer font-medium">{r.line}</summary>
              <p className="mt-1 max-h-32 overflow-y-auto text-[12.5px] text-ink-2">{r.to.map((p) => p.name).join(", ")}</p>
            </details>
            {r.out.length > 0 && (
              <details className="mt-1">
                <summary className="cursor-pointer text-ink-2">{r.out.length} will not: {r.reasons.map((x) => `${x.who.length} ${x.reason}`).join(", ")}</summary>
                <ul className="mt-1 max-h-32 space-y-1 overflow-y-auto text-[12.5px] text-ink-2">
                  {r.reasons.map((x) => <li key={x.reason}><span className="text-ink">{x.reason}:</span> {x.who.map((p) => p.name).join(", ")}</li>)}
                </ul>
              </details>
            )}
          </div>
        )}
        {r && r.to.length > 0 && (
          <>
            <p className="mb-2 text-[12.5px] text-ink-2">
              {by.ai ? "Written by AI. Read it through before you send it." : by.fallback ? FALLBACK_NOTE[by.fallback] : null}
            </p>
            <EmailComposer subject={subject} onSubject={setSubject} body={body} onBody={setBody} studioName={studioName}
              onSendTest={async () => {
                const t = await testGroupEmail(subject, body);
                if (!t.ok) return { error: t.message };
                setTested(text);
                return { sentence: t.sentence };
              }}
              actions={
                <button type="button" disabled={pending || !ready || !id.current} style={accentSolid()}
                  onClick={() => start(async () => {
                    setProblem(null);
                    const s = await sendGroupEmail(id.current!, group, memberIds, subject, body, by.ai, by.fallback);
                    if (s.ok) onSent(s.sentence); else setProblem(s.message);
                  })}
                  className="rounded-md px-3 py-1.5 text-[13px] font-medium disabled:opacity-50">
                  {pending ? "Sending…" : `Approve and send to ${r.to.length}`}
                </button>
              } />
            {!ready && <p className="mt-2 text-[12px] text-ink-3">Send yourself a test of this text first. Nothing goes to members until you approve.</p>}
          </>
        )}
        {problem && <p className="mt-2 text-[12.5px] text-ink" role="alert">{problem}</p>}
      </div>
    </div>
  );
}
