"use client";

import { useEffect, useState, useTransition } from "react";
import Link from "next/link";
import { accentSolid } from "@/lib/accent-pair";
import { StateChip } from "@/components/state-chip";
import EmailComposer from "@/components/staff/email-composer";
import { CAP_MESSAGE as AI_CAP_MESSAGE } from "@/lib/ai-usage";
import { outcomeLine } from "@/lib/retention";
import RetentionPanel, { type PanelRow } from "@/components/staff/retention-panel";
import type { GrowthNudge } from "@/lib/dashboard";
import { GROUPS, type GroupKey } from "@/lib/retention-groups";
import GroupEmail from "./group-email";
import { prefillBulk, sendBulk, sendTest, draftRetentionBulk } from "./actions";

export type RetentionRow = {
  section: "unconverted" | "drifting" | "at_risk" | "expiring" | "lapsed";
  member_id: string;
  member_name: string;
  phone: string | null;
  class_label: string;
  days_since: number;
  instructor_name: string | null;
  offer_label: string | null;
  plan_name: string | null;
  date_label: string | null;
  reason: string | null;
  task_id: string | null;
  task_status: string | null;
  suggested_message: string | null;
  last_contact_at: string | null;
  last_contact_method: string | null;
  outcome: string | null;
  outcome_days: number | null;
  email_bounced?: boolean;
};

const SITUATION: Record<RetentionRow["section"], PanelRow["situation"]> = {
  unconverted: "unconverted", at_risk: "at_risk", drifting: "drifting",
  expiring: "expiring", lapsed: "lapsed",
};

function secondary(r: RetentionRow): string {
  switch (r.section) {
    case "unconverted":
      return `Free class ${r.class_label} · ${r.days_since} day${r.days_since === 1 ? "" : "s"} ago`
        + (r.instructor_name ? ` · ${r.instructor_name}` : "");
    case "at_risk":
    case "drifting":
      return r.reason ?? "—";
    case "expiring":
      return `${r.plan_name ?? "Plan"} · ends ${r.date_label ?? "—"}`;
    case "lapsed":
      return `${r.plan_name ?? "Plan"} · ended ${r.date_label ?? "—"}`;
  }
}

function Copy({ value, children }: { value: string; children: React.ReactNode }) {
  const [done, setDone] = useState(false);
  return (
    <button type="button"
      onClick={async () => { try { await navigator.clipboard.writeText(value); setDone(true); setTimeout(() => setDone(false), 1500); } catch {} }}
      className="rounded border border-line-2 px-2 py-0.5 text-[12px] text-ink-2 hover:text-ink">
      {done ? "Copied" : children}
    </button>
  );
}

const Tick = ({ name, checked, onCheck }: { name: string; checked: boolean; onCheck: (v: boolean) => void }) => (
  <input type="checkbox" checked={checked} aria-label={`Select ${name}`} onChange={(e) => onCheck(e.target.checked)} className="mt-1" />
);

function Row({ r, checked, onCheck, onOpen }: {
  r: RetentionRow; checked: boolean;
  onCheck: (v: boolean) => void; onOpen: () => void;
}) {
  const out = outcomeLine({
    method: r.last_contact_method, contactedAt: r.last_contact_at,
    outcome: r.outcome, outcomeDays: r.outcome_days,
  });
  return (
    <>
      <Tick name={r.member_name} checked={checked} onCheck={onCheck} />
      <button onClick={onOpen} className="min-w-0 flex-1 text-left">
        <div className="flex items-center gap-2">
          <span className="font-medium text-ink">{r.member_name}</span>
          {r.task_status && <StateChip state={r.task_status === "contacted" ? "contacted" : "open"} />}
          {r.email_bounced && <StateChip state="email_bounced" />}
        </div>
        <div className="mt-0.5 truncate text-[12.5px] text-ink-2">{secondary(r)}</div>
        {out && <div className="mt-0.5 text-[12px] text-ink-3">{out}</div>}
      </button>
    </>
  );
}

function BulkComposer({
  studioId, studioName, aiDrafts, situation, memberIds, onClose, onDone,
}: {
  studioId: string; studioName: string; aiDrafts: boolean; situation: PanelRow["situation"];
  memberIds: string[]; onClose: () => void; onDone: (sentence: string) => void;
}) {
  const [subject, setSubject] = useState("");
  const [body, setBody] = useState("");
  const [ready, setReady] = useState(false);
  const [tested, setTested] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  const [drafting, setDrafting] = useState(false);
  const [pending, start] = useTransition();

  // Pre-fill once, keeping placeholders so each member is rendered at send time.
  if (!ready) {
    prefillBulk(studioId, situation).then((t) => { setSubject(t.subject); setBody(t.body); setReady(true); });
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4" role="dialog" aria-modal="true">
      <button aria-label="Close" className="absolute inset-0 bg-black/25" onClick={onClose} />
      <div className="relative max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-xl bg-surface p-4 shadow-xl">
        <div className="mb-2 flex items-center justify-between">
          <h3 className="text-[14px] font-semibold text-ink">Email {memberIds.length} member{memberIds.length === 1 ? "" : "s"}</h3>
          <button onClick={onClose} className="text-ink-3 hover:text-ink" aria-label="Close">✕</button>
        </div>
        <p className="mb-2 text-[12px] text-ink-3">
          One email each, rendered with that member&rsquo;s own details. Send a test first.
        </p>
        <EmailComposer
          subject={subject} onSubject={setSubject} body={body} onBody={setBody} studioName={studioName}
          onSendTest={async () => {
            const r = await sendTest(studioId, subject, body);
            if (r.ok) { setTested(true); return { sentence: `Sent a test to ${r.to}.` }; }
            return { error: r.error ?? "Could not send the test." };
          }}
          actions={
            <>
              <button disabled={pending || !tested}
                title={tested ? "" : "Send a test first"}
                onClick={() => start(async () => {
                  const r = await sendBulk(studioId, memberIds, situation, subject, body);
                  if ((r as any).error) { setNote((r as any).error); return; }
                  onDone(`Emailed ${r.sent}. ${r.skipped.length ? `${r.skipped.length} skipped.` : ""}`);
                })}
                className="rounded-md px-3 py-1.5 text-[13px] font-medium disabled:opacity-50"
                style={accentSolid()}>
                {pending ? "Sending…" : `Send to ${memberIds.length}`}
              </button>
              {aiDrafts && (
                <button type="button" disabled={drafting || !ready}
                  onClick={async () => {
                    setDrafting(true); setNote(null); setTested(false);
                    const r = await draftRetentionBulk(studioId, situation, subject, body);
                    setDrafting(false);
                    if (r.ok && r.subject != null && r.body != null) { setSubject(r.subject); setBody(r.body); }
                    else setNote(r.reason === "not_configured" ? "AI drafts aren't configured on this platform yet."
                               : r.reason === "ai_cap" ? AI_CAP_MESSAGE
                               : r.reason === "cap" ? "This month's AI draft limit is reached."
                               : "The AI draft couldn't be written — try again.");
                  }}
                  className="rounded-md border border-line-2 px-3 py-1.5 text-[13px] text-ink-2 hover:text-ink">
                  {drafting ? "Drafting…" : "Draft with AI"}
                </button>
              )}
            </>
          }
        />
        {aiDrafts && (
          <p className="mt-1.5 text-[12px] text-ink-3">
            Written by AI in your voice, keeping each member&rsquo;s placeholders — read it before you send.
          </p>
        )}
        {note && <p className="mt-2 text-[12.5px] text-ink-2">{note}</p>}
      </div>
    </div>
  );
}

/** One person's line in a group, whichever list they come from. */
type Line = { id: string; row: (checked: boolean, onCheck: (v: boolean) => void) => React.ReactNode };

/**
 * Decision 106 (b): one group, closed until it is opened. Owners and managers
 * send the group's email from here. A front desk with retention tasks keeps its
 * own email, 50 people at a time.
 */
function Group({ group, lines, manager, studioId, studioName, aiDrafts, onDone }: {
  group: GroupKey; lines: Line[]; manager: boolean; studioId: string; studioName: string; aiDrafts: boolean;
  onDone: (sentence: string, listed: boolean) => void;
}) {
  const [open, setOpen] = useState(false);
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [mail, setMail] = useState<string[] | null>(null);
  const most = manager ? Infinity : 50;

  // Decision 86: the id is the group, so the dashboard's at-risk card lands on
  // /retention#at_risk, and the group it names opens.
  useEffect(() => {
    const named = () => { if (window.location.hash === `#${group}`) { setOpen(true); document.getElementById(group)?.scrollIntoView(); } };
    named();
    window.addEventListener("hashchange", named);
    return () => window.removeEventListener("hashchange", named);
  }, [group]);

  if (lines.length === 0) return null;
  const all = lines.slice(0, most === Infinity ? undefined : most).map((l) => l.id);
  const everyone = all.every((id) => picked.has(id));
  const tick = (id: string, v: boolean) => setPicked((p) => {
    const n = new Set(p);
    if (v) n.add(id); else n.delete(id);
    return n.size > most ? p : n;
  });
  const done = (s: string) => { setMail(null); setPicked(new Set()); onDone(s, manager); };

  return (
    <section id={group} className="scroll-mt-20 border-b border-line" data-testid={`group-${group}`}>
      <h3>
        <button type="button" aria-expanded={open} onClick={() => setOpen((o) => !o)}
          className="flex w-full items-center justify-between gap-3 py-3 text-left text-[13px]">
          <span className="font-semibold text-ink">{GROUPS[group].title}</span>
          <span className="flex items-center gap-2 text-ink-2">
            <span className="num" data-testid="group-count">{lines.length}</span>
            <span aria-hidden className={`inline-block text-[10px] transition-transform ${open ? "rotate-180" : ""}`}>▼</span>
          </span>
        </button>
      </h3>
      {open && (
        <div className="pb-4">
          <div className="flex min-h-[30px] flex-wrap items-center gap-3 text-[12.5px] text-ink-2">
            <label className="flex items-center gap-2">
              <input type="checkbox" checked={everyone} onChange={() => setPicked(everyone ? new Set() : new Set(all))} />
              Select all{lines.length > all.length ? ` (first ${all.length})` : ""}
            </label>
            {picked.size > 0 && (
              <button type="button" onClick={() => setMail([...picked])}
                className="ml-auto rounded border border-line-2 px-2.5 py-1 text-[12.5px] font-medium text-ink hover:bg-paper">
                Email selected ({picked.size})
              </button>
            )}
          </div>
          <ul>{lines.map((l) => <li key={l.id} className="flex items-start gap-2 border-b border-line py-2.5 last:border-b-0">{l.row(picked.has(l.id), (v) => tick(l.id, v))}</li>)}</ul>
        </div>
      )}
      {mail && manager && <GroupEmail group={group} memberIds={mail} studioName={studioName} onClose={() => setMail(null)} onSent={done} />}
      {mail && !manager && group !== "often" && group !== "ending" && (
        <BulkComposer studioId={studioId} studioName={studioName} aiDrafts={aiDrafts} situation={SITUATION[group]}
          memberIds={mail} onClose={() => setMail(null)} onDone={done} />
      )}
    </section>
  );
}

export default function RetentionBoard({
  rows, nudge, manager, studioId, studioName, aiDrafts, outcomes,
}: {
  rows: RetentionRow[]; nudge: GrowthNudge[]; manager: boolean; studioId: string; studioName: string; aiDrafts: boolean;
  outcomes: { contacted: number; came_back: number };
}) {
  const [open, setOpen] = useState<RetentionRow | null>(null);
  const [flash, setFlash] = useState<{ text: string; listed: boolean } | null>(null);
  // One line per person, so the count is people.
  const by = (s: RetentionRow["section"]): Line[] => {
    const seen = new Set<string>();
    return rows.filter((r) => r.section === s && !seen.has(r.member_id) && seen.add(r.member_id)).map((r) => ({
      id: r.member_id, row: (checked, onCheck) => <Row r={r} checked={checked} onCheck={onCheck} onOpen={() => setOpen(r)} />,
    }));
  };
  const often: Line[] = nudge.map((n) => ({
    id: n.member_id,
    row: (checked, onCheck) => (
      <>
        <Tick name={n.name} checked={checked} onCheck={onCheck} />
        <Link href={`/members/${n.member_id}`} className="text-[13px] font-medium text-ink hover:underline">{n.name}</Link>
        {n.last_visit && <span className="text-[12px] leading-5 text-ink-3">last in {n.last_visit}</span>}
        <span className="ml-auto flex items-center gap-2">
          {n.phone && <Copy value={n.phone}>{n.phone}</Copy>}
          {n.email && <Copy value={n.email}>Copy email</Copy>}
        </span>
      </>
    ),
  }));
  const groups: [GroupKey, Line[]][] = [
    ["often", often], ["unconverted", by("unconverted")], ["drifting", by("drifting")],
    ["at_risk", by("at_risk")], ["expiring", by("expiring")], ["lapsed", by("lapsed")],
  ];
  if (rows.length === 0 && nudge.length === 0) return <p id="act-on" className="scroll-mt-20 text-[13px] text-ink-2">Nothing needs chasing right now.</p>;

  const monthCount = outcomes.contacted > 0
    ? `This month: ${outcomes.contacted} contacted → ${outcomes.came_back} came back` : null;

  return (
    <section id="act-on" className="scroll-mt-20" data-testid="members-to-act-on">
      <h2 className="mb-1 text-[13px] font-semibold text-ink">Members to act on</h2>
      {monthCount && (
        <p className="mb-2 mt-1 inline-block rounded-md bg-paper px-3 py-1.5 text-[12.5px] text-ink-2">{monthCount}</p>
      )}
      {flash && (
        <p className="mb-2 rounded-md border border-line px-3 py-2 text-[13px] text-ink-2" role="status">
          {flash.text}{flash.listed && <> It is in <Link href="/campaigns" className="underline underline-offset-4">Campaigns</Link>, under One-off emails.</>}
        </p>
      )}
      {groups.map(([g, lines]) => (
        <Group key={g} group={g} lines={lines} manager={manager} studioId={studioId} studioName={studioName} aiDrafts={aiDrafts}
          onDone={(text, listed) => setFlash({ text, listed })} />
      ))}
      {open && (
        <RetentionPanel studioId={studioId} studioName={studioName} aiDrafts={aiDrafts}
          row={{
            member_id: open.member_id, situation: SITUATION[open.section],
            member_name: open.member_name, phone: open.phone,
            task_id: open.task_id, suggested_message: open.suggested_message,
          }}
          onClose={() => setOpen(null)} />
      )}
    </section>
  );
}
