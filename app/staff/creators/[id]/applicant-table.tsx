"use client";

import { Fragment, useEffect, useMemo, useState } from "react";
import { useFormState } from "react-dom";
import { buttonQuietClass, inputClass } from "@/components/ui";
import { dayMonth, linkChip, monthName, studioDayMonth } from "@/lib/creator";
import { STATUSES, STATUS_LABEL, STATUS_TONE, creatorCsv, type Deliverable } from "@/lib/creator-status";
import { bulkAction, requestFix, updateApplicant, type MessageContext } from "../actions";
import RemindPreview from "./remind-preview";
import { OWES_LABEL, REMIND_LABEL, lastRemindedLine } from "@/lib/creator-open";
import Outreach, { type History } from "./outreach";

/** Decision 134 (l): what a creator owes and when they were last reminded. */
export type RemindRow = { id: string; owes: string | null; last_reminded_at: string | null; reminded_today: boolean };
export type RemindState = { rows: RemindRow[]; owing: number; already_today: number };

export type ApplicantRow = {
  id: string; name: string; email: string | null; instagram_handle: string | null; instagram_raw: string | null;
  follower_count: number | null; sample_link: string | null; collab_style: string | null; notes: string | null;
  applied_at: string | null; needs_review: boolean; review_reason: string | null; invited_at: string | null;
  invite_count: number; decision: string | null; decision_round: string | null;
  eligibility_override: boolean | null; eligibility_reason: string | null; eligible: boolean;
  booking_status: string | null; session_starts_at: string | null; session_name: string | null;
  round: string | null; posting_due: string | null; average_score: number | null;
  insights_step?: boolean;  // Decision 134 (p)
  // Decision 134 (b): due days, the lock and what is in.
  insights_due: string | null; selection_date: string | null; locked: boolean;
  deliverables: { post: Deliverable | null; insights: Deliverable | null } | null;
  status: string;
};

type Col = { key: string; label: string; value: (r: ApplicantRow) => string | number | null };

/**
 * Decision 134: every applicant, filterable and sortable by any column, with
 * bulk invite, re-send, not selected and withdraw. Status, round, session and
 * deadlines are derived (booked, attended and no-show come from the roster);
 * deliverables come from the creator page (Build B); the rank is on the round page (134 (p)).
 */
export default function ApplicantTable({ campaignId, rows, timeZone, thumbs = {}, highlight = null,
                                         remind, context, history, studioName }: {
  campaignId: string; rows: ApplicantRow[]; timeZone: string; thumbs?: Record<string, string>;
  // Decisions 134 (l) and (m): reminders, and the email composer with its history.
  remind: RemindState; context: MessageContext; history: History; studioName: string;
  // Decision 134 (e): the creator just added by hand.
  highlight?: string | null;
}) {
  const [q, setQ] = useState("");
  const [status, setStatus] = useState("");
  const [reviewOnly, setReviewOnly] = useState(false);
  const [sort, setSort] = useState<{ key: string; dir: 1 | -1 }>({ key: "applied", dir: -1 });
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [open, setOpen] = useState<string | null>(null);
  const [res, action] = useFormState(bulkAction, null);
  // Audit wording fixes, 7 Dec (6): once a bulk action (Invite and the rest)
  // has gone through, the rows untick, so the next press starts clean.
  useEffect(() => { if (res?.ok) setPicked(new Set()); }, [res]);
  const remindBy = useMemo(() => new Map(remind.rows.map((x) => [x.id, x])), [remind]);
  const [reminded, setReminded] = useState<Record<string, string>>({});
  const [reminding, setReminding] = useState<string | null>(null);
  // Step 69b: Remind opens the preview; the send happens there.
  const remindOne = (rowId: string) => setReminding(rowId);

  const fmtTime = (iso: string) => new Intl.DateTimeFormat("en-GB", {
    timeZone, weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit",
  }).format(new Date(iso));

  const cols: Col[] = [
    { key: "name", label: "Name", value: (r) => r.name.toLowerCase() },
    { key: "handle", label: "Instagram", value: (r) => r.instagram_handle ?? "" },
    { key: "followers", label: "Followers", value: (r) => r.follower_count },
    { key: "status", label: "Status", value: (r) => r.status },
    { key: "round", label: "Round", value: (r) => r.round },
    { key: "session", label: "Session", value: (r) => r.session_starts_at },
    { key: "deadline", label: "Post by", value: (r) => r.posting_due },
    { key: "deliverables", label: "Deliverables", value: (r) => deliverablesText(r) },
    { key: "review", label: "Review", value: (r) => (r.needs_review ? 1 : 0) },
    { key: "applied", label: "Applied", value: (r) => r.applied_at },
  ];

  const shown = useMemo(() => {
    const needle = q.trim().toLowerCase();
    const col = cols.find((c) => c.key === sort.key) ?? cols[0];
    return rows
      .filter((r) => !status || r.status === status)
      .filter((r) => !reviewOnly || r.needs_review)
      .filter((r) => !needle || [r.name, r.email, r.instagram_handle, r.collab_style, r.notes]
        .some((v) => (v ?? "").toLowerCase().includes(needle)))
      .sort((a, b) => {
        const va = col.value(a), vb = col.value(b);
        if (va == null && vb == null) return 0;
        if (va == null) return 1;
        if (vb == null) return -1;
        return (va < vb ? -1 : va > vb ? 1 : 0) * sort.dir;
      });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [rows, q, status, reviewOnly, sort]);

  const counts = useMemo(() => {
    const c: Record<string, number> = {};
    for (const r of rows) c[r.status] = (c[r.status] ?? 0) + 1;
    return c;
  }, [rows]);

  const toggle = (id: string) => setPicked((s) => { const n = new Set(s); if (n.has(id)) n.delete(id); else n.add(id); return n; });
  const allShown = shown.length > 0 && shown.every((r) => picked.has(r.id));

  return (
    <div>
      <Outreach campaignId={campaignId} studioName={studioName} timeZone={timeZone} picked={Array.from(picked)}
                owing={remind.owing} alreadyToday={remind.already_today} context={context} history={history} />
      {reminding && (
        <RemindPreview campaignId={campaignId} ids={[reminding]} timeZone={timeZone} onClose={() => setReminding(null)}
          onDone={(text) => { setReminded((m) => ({ ...m, [reminding]: text })); setReminding(null); }} />
      )}
      {/* Decision 134 (b): a filter for each status, with its count. */}
      <div className="mb-2 flex flex-wrap gap-1.5" data-testid="creator-status-filters">
        {[["", "Every status", rows.length] as const, ...STATUSES.map((k) => [k, STATUS_LABEL[k], counts[k] ?? 0] as const)]
          .filter(([k, , n]) => k === "" || n > 0 || status === k)
          .map(([k, label, n]) => (
            <button key={k || "all"} type="button" onClick={() => setStatus(k)}
              className={`rounded-full border px-2.5 py-1 text-[12px] ${status === k ? "border-ink bg-ink text-paper" : "border-line-2 text-ink-2"}`}>
              {label} <span className="num">{n}</span>
            </button>
          ))}
      </div>
      <div className="mb-2 flex flex-wrap items-center gap-2">
        <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, email, handle, pitch"
               className={`${inputClass} max-w-[280px]`} />
        <label className="flex items-center gap-1.5 text-[13px] text-ink-2">
          <input type="checkbox" checked={reviewOnly} onChange={(e) => setReviewOnly(e.target.checked)} /> Needs review
        </label>
        <span className="text-[12px] text-ink-3">{shown.length} of {rows.length}</span>
        <button type="button" className={buttonQuietClass} onClick={() => downloadCsv(shown, timeZone)}>Export CSV</button>
      </div>

      <form action={action} className="mb-2 flex flex-wrap items-center gap-2">
        <input type="hidden" name="campaign_id" value={campaignId} />
        {Array.from(picked).map((id) => <input key={id} type="hidden" name="applicant_id" value={id} />)}
        <span className="text-[12.5px] text-ink-2">{picked.size} ticked</span>
        <button type="submit" name="action" value="invite" className={buttonQuietClass} disabled={picked.size === 0}>Invite</button>
        <button type="submit" name="action" value="resend" className={buttonQuietClass} disabled={picked.size === 0}>Re-send invite</button>
        <button type="submit" name="action" value="not_selected" className={buttonQuietClass} disabled={picked.size === 0}>Mark not selected</button>
        <button type="submit" name="action" value="withdrawn" className={buttonQuietClass} disabled={picked.size === 0}
          onClick={(e) => { if (!window.confirm("Withdraw the ticked applicants? An unused free class ends.")) e.preventDefault(); }}>
          Withdraw
        </button>
        {res && <span className={`text-[12.5px] ${res.ok ? "text-ink-2" : "text-coral"}`}>{res.message}</span>}
        {res?.skipped && res.skipped.length > 0 && (
          <span className="w-full text-[12px] text-ink-3">
            Skipped: {res.skipped.map((s) => `${s.name || "no name"} (${s.reason})`).join(", ")}
          </span>
        )}
      </form>

      <div className="overflow-x-auto">
        <table className="w-full min-w-[1000px] text-left text-[13px]">
          <thead>
            <tr className="border-b border-line text-[11.5px] uppercase tracking-wide text-ink-3">
              <th className="py-2 pr-2">
                <input type="checkbox" aria-label="Tick every row shown" checked={allShown}
                  onChange={() => setPicked((s) => {
                    const n = new Set(s);
                    if (allShown) shown.forEach((r) => n.delete(r.id)); else shown.forEach((r) => n.add(r.id));
                    return n;
                  })} />
              </th>
              {cols.map((c) => (
                <th key={c.key} className="py-2 pr-3 font-medium">
                  <button type="button" className="uppercase tracking-wide"
                    onClick={() => setSort((s) => ({ key: c.key, dir: s.key === c.key ? (s.dir === 1 ? -1 : 1) : 1 }))}>
                    {c.label}{sort.key === c.key ? (sort.dir === 1 ? " ↑" : " ↓") : ""}
                  </button>
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {shown.map((r) => (
              <Fragment key={r.id}>
                <tr className={`border-b border-line align-top${r.id === highlight ? " bg-lime-tint" : ""}`}
                    data-highlight={r.id === highlight ? "true" : undefined}>
                  <td className="py-2 pr-2"><input type="checkbox" aria-label={`Tick ${r.name}`} checked={picked.has(r.id)} onChange={() => toggle(r.id)} /></td>
                  <td className="py-2 pr-3">
                    <button type="button" onClick={() => setOpen(open === r.id ? null : r.id)} className="text-left font-medium text-ink underline decoration-line-2 underline-offset-4">
                      {r.name || "No name"}
                    </button>
                    <span className="block text-[11.5px] text-ink-3">{r.email ?? "no email"}</span>
                  </td>
                  <td className="py-2 pr-3"><InstagramCell handle={r.instagram_handle} raw={r.instagram_raw} /></td>
                  <td className="num py-2 pr-3">{r.follower_count?.toLocaleString("en-US") ?? "–"}</td>
                  <td className="py-2 pr-3">
                    <StatusChip status={r.status} />
                    {r.decision === "winner" && <span className="block text-[11px] text-ink-3">Winner</span>}
                    {!r.eligible && !["not_selected", "withdrawn"].includes(r.status) && r.decision !== "winner" && <span className="block text-[11px] text-ink-3">Not eligible</span>}
                    {r.eligibility_override != null && <span className="block text-[11px] text-ink-3">Override: {r.eligibility_reason}</span>}
                    {/* Decision 134 (l): only a creator who attended and owes something can be reminded. */}
                    {remindBy.get(r.id)?.owes && (
                      <span className="mt-1 block text-[11.5px] text-ink-2" data-testid="remind-cell">
                        {OWES_LABEL[remindBy.get(r.id)!.owes as string]}
                        {reminded[r.id] ? <span className="block text-ink-3">{reminded[r.id]}</span> : (
                          <button type="button" disabled={reminding === r.id}
                            onClick={() => remindOne(r.id)}
                            className="ml-1.5 underline underline-offset-2 disabled:no-underline disabled:opacity-60">
                            {remindBy.get(r.id)!.reminded_today ? "Reminded today" : REMIND_LABEL}
                          </button>
                        )}
                      </span>
                    )}
                    {remindBy.get(r.id)?.last_reminded_at && (
                      <span className="block text-[11px] text-ink-3" data-testid="last-reminded">
                        {lastRemindedLine(remindBy.get(r.id)!.last_reminded_at, timeZone)}
                      </span>
                    )}
                  </td>
                  <td className="py-2 pr-3">{r.round ? monthName(r.round) : "–"}</td>
                  <td className="py-2 pr-3">{r.session_starts_at ? <>{r.session_name}<span className="block text-[11.5px] text-ink-3">{fmtTime(r.session_starts_at)}</span></> : "–"}</td>
                  <td className="py-2 pr-3">{r.posting_due ? dayMonth(r.posting_due) : "–"}</td>
                  <td className="py-2 pr-3 text-ink-2">{deliverablesText(r) ?? <span className="text-ink-3">None yet</span>}</td>
                  <td className="py-2 pr-3 text-ink-3">None yet</td>
                  {/* Decision 134 (i): the note is informational, ordinary text, never a blocker. */}
                  <td className="py-2 pr-3 text-[12px] text-ink-2" data-testid="review-note">{r.needs_review ? (r.review_reason ?? "Review") : ""}</td>
                  <td className="py-2 pr-3 text-ink-2">{r.applied_at ? new Intl.DateTimeFormat("en-GB", { timeZone, day: "numeric", month: "short" }).format(new Date(r.applied_at)) : "–"}</td>
                </tr>
                {open === r.id && (
                  <tr className="border-b border-line bg-paper">
                    <td colSpan={cols.length + 1} className="space-y-4 px-3 py-3">
                      <DeliverablesPanel campaignId={campaignId} r={r} thumbs={thumbs} fmtTime={fmtTime} />
                      <EditRow campaignId={campaignId} r={r} timeZone={timeZone} />
                    </td>
                  </tr>
                )}
              </Fragment>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

/**
 * Decision 134 (i): a TikTok or other link is shown as given with a chip
 * (TikTok / Link); a clean handle shows as before.
 */
function InstagramCell({ handle, raw }: { handle: string | null; raw: string | null }) {
  const chip = linkChip(raw);
  if (!chip) return handle ? <>{handle}</> : <span className="text-ink-3">{raw ?? "none"}</span>;
  return (
    <span className="block max-w-[220px]">
      <span className="break-all text-[12.5px] text-ink">{raw}</span>
      <span data-testid="link-chip"
            className="ml-1.5 inline-block rounded-full border border-line-2 px-2 py-[1px] align-middle text-[11px] font-semibold text-ink-2">
        {chip}
      </span>
      {handle && <span className="block text-[11.5px] text-ink-3">{handle}</span>}
    </span>
  );
}

function EditRow({ campaignId, r, timeZone }: { campaignId: string; r: ApplicantRow; timeZone: string }) {
  const [res, action] = useFormState(updateApplicant, null);
  const [elig, setElig] = useState(r.eligibility_override == null ? "auto" : r.eligibility_override ? "on" : "off");
  return (
    <form action={action} className="grid gap-3 sm:grid-cols-3">
      <input type="hidden" name="campaign_id" value={campaignId} />
      <input type="hidden" name="applicant_id" value={r.id} />
      <label className="text-[12.5px]">Name<input name="name" defaultValue={r.name} className={inputClass} /></label>
      <label className="text-[12.5px]">Email<input name="email" defaultValue={r.email ?? ""} className={inputClass} /></label>
      <label className="text-[12.5px]">Instagram<input name="instagram_handle" defaultValue={r.instagram_handle ?? ""} placeholder="@handle" className={inputClass} /></label>
      <label className="text-[12.5px]">Followers<input name="follower_count" type="number" min={0} defaultValue={r.follower_count ?? ""} className={inputClass} /></label>
      <label className="text-[12.5px]">Needs review
        <select name="needs_review" defaultValue={r.needs_review ? "1" : "0"} className={inputClass}>
          <option value="0">No</option><option value="1">Yes</option>
        </select>
      </label>
      <label className="text-[12.5px]">Eligibility
        <select name="eligibility" value={elig} onChange={(e) => setElig(e.target.value)} className={inputClass}>
          <option value="auto">Automatic ({r.eligible && r.eligibility_override == null ? "eligible" : "by the rules"})</option>
          <option value="on">Override: eligible</option>
          <option value="off">Override: not eligible</option>
        </select>
      </label>
      {elig !== "auto" && (
        <label className="text-[12.5px] sm:col-span-3">Reason for the override
          <input name="eligibility_reason" defaultValue={r.eligibility_reason ?? ""} required className={inputClass} />
        </label>
      )}
      <div className="text-[12px] text-ink-2 sm:col-span-3">
        {r.sample_link && <p>Sample: <a href={r.sample_link} target="_blank" rel="noopener noreferrer" className="underline">{r.sample_link}</a></p>}
        {r.collab_style && <p>Collab type: {r.collab_style}</p>}
        {r.notes && <p className="whitespace-pre-line">Pitch: {r.notes}</p>}
        {r.invited_at && <p>Invited {studioDayMonth(r.invited_at, timeZone)} ({r.invite_count} {r.invite_count === 1 ? "email" : "emails"})</p>}
      </div>
      <div className="flex items-center gap-2 sm:col-span-3">
        <button type="submit" className={buttonQuietClass}>Save</button>
        {/* Decision 134 (f): the creator's own page, read only, for support. */}
        {r.invited_at && (
          <a href={`/creators/${campaignId}/preview/${r.id}`} className="text-[12.5px] text-ink underline underline-offset-4"
             data-testid="preview-as-creator">Preview as creator</a>
        )}
        {res && <span className={`text-[12px] ${res.ok ? "text-ink-3" : "text-coral"}`}>{res.message}</span>}
      </div>
    </form>
  );
}

/** "Post, insights" / "Post" / null: what is in. */
function deliverablesText(r: ApplicantRow): string | null {
  const post = !!r.deliverables?.post?.first_submitted_at;
  const ins = !!r.deliverables?.insights?.first_submitted_at;
  if (post && ins) return "Post, insights";
  if (post) return "Post";
  return null;
}

function StatusChip({ status }: { status: string }) {
  const tone = STATUS_TONE[status];
  return (
    <span data-testid="creator-status-chip"
      className={`inline-block rounded-full px-2 py-0.5 text-[11.5px] font-medium ${
        tone === "late" ? "bg-coral/10 text-coral" : tone === "done" ? "bg-ink text-paper" : "bg-line text-ink"}`}>
      {STATUS_LABEL[status] ?? status}
    </span>
  );
}

function downloadCsv(rows: ApplicantRow[], timeZone: string) {
  const blob = new Blob([creatorCsv(rows, timeZone)], { type: "text/csv;charset=utf-8" });
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = `creators-${new Date().toISOString().slice(0, 10)}.csv`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

/**
 * Decision 134 (b): the applicant's post and insights. Links open in a new tab,
 * screenshots as thumbnails (full size on tap, signed links), the numbers, the
 * submitted and updated times, any fix note, and "Needs a fix".
 */
function DeliverablesPanel({ campaignId, r, thumbs, fmtTime }: {
  campaignId: string; r: ApplicantRow; thumbs: Record<string, string>; fmtTime: (iso: string) => string;
}) {
  const post = r.deliverables?.post ?? null;
  const ins = r.deliverables?.insights ?? null;
  const times = (d: Deliverable) => (
    <p className="text-[11.5px] text-ink-3">
      Sent {d.first_submitted_at ? fmtTime(d.first_submitted_at) : "–"}
      {d.first_submitted_at && d.updated_at && d.updated_at !== d.first_submitted_at && <> · updated {fmtTime(d.updated_at)}</>}
      {d.added_by_studio && <> · <span className="text-ink-2" data-testid="added-by-studio">Added by the studio</span></>}
    </p>
  );
  const shot = (path: string, label: string) => (
    <a key={path} href={thumbs[path]} target="_blank" rel="noopener noreferrer" title={label}>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      {thumbs[path] ? <img src={thumbs[path]} alt={label} className="h-28 w-[72px] rounded border border-line object-cover" />
        : <span className="flex h-28 w-[72px] items-center justify-center rounded border border-line text-[11px] text-ink-3">{label}</span>}
    </a>
  );
  return (
    <div className="grid gap-4 sm:grid-cols-2" data-testid="creator-panel">
      <div>
        <p className="text-[12px] font-semibold uppercase tracking-wide text-ink-3">Post{r.posting_due ? ` · due ${dayMonth(r.posting_due)}` : ""}</p>
        {post?.first_submitted_at ? (
          <div className="mt-1 space-y-1 text-[13px]">
            {post.reel_url && <p>Reel: <a href={post.reel_url} target="_blank" rel="noopener noreferrer" className="break-all underline">{post.reel_url}</a></p>}
            {post.post_url && <p>Feed post: <a href={post.post_url} target="_blank" rel="noopener noreferrer" className="break-all underline">{post.post_url}</a></p>}
            <div className="flex gap-2">{post.uploads.map((u) => shot(u.path, "Story"))}</div>
            {times(post)}
            {post.fix_note && <p className="text-[12px] text-coral">Fix asked {post.fix_requested_at ? fmtTime(post.fix_requested_at) : ""}: {post.fix_note}</p>}
            <FixForm campaignId={campaignId} applicantId={r.id} kind="post" />
          </div>
        ) : <p className="mt-1 text-[13px] text-ink-3">Nothing yet.</p>}
      </div>
      {(r.insights_step !== false || ins?.first_submitted_at) && <div>
        <p className="text-[12px] font-semibold uppercase tracking-wide text-ink-3">Insights{r.insights_due ? ` · due ${dayMonth(r.insights_due)}` : ""}</p>
        {ins?.first_submitted_at ? (
          <div className="mt-1 space-y-1 text-[13px]">
            <div className="flex flex-wrap gap-2">{ins.uploads.map((u, i) => shot(u.path, `Insights ${i + 1}`))}</div>
            <p className="num text-ink-2">
              {([["views", "Views"], ["reach", "Reach"], ["likes", "Likes"], ["saves", "Saves"], ["shares", "Shares"]] as const)
                .map(([k, label]) => `${label} ${ins[k] != null ? Number(ins[k]).toLocaleString("en-US") : "–"}`).join(" · ")}
            </p>
            {times(ins)}
            {ins.fix_note && <p className="text-[12px] text-coral">Fix asked {ins.fix_requested_at ? fmtTime(ins.fix_requested_at) : ""}: {ins.fix_note}</p>}
            {r.insights_step !== false && <FixForm campaignId={campaignId} applicantId={r.id} kind="insights" />}
          </div>
        ) : <p className="mt-1 text-[13px] text-ink-3">Nothing yet.</p>}
      </div>}
      {r.selection_date && (
        <p className="text-[12px] text-ink-3 sm:col-span-2">
          {r.locked ? `Locked since ${dayMonth(r.selection_date)}.` : `The creator can edit until ${dayMonth(r.selection_date)}.`}
        </p>
      )}
    </div>
  );
}

function FixForm({ campaignId, applicantId, kind }: { campaignId: string; applicantId: string; kind: "post" | "insights" }) {
  const [open, setOpen] = useState(false);
  const [res, action] = useFormState(requestFix, null);
  if (!open) {
    return <button type="button" className="text-[12.5px] text-ink underline underline-offset-4" onClick={() => setOpen(true)}>Needs a fix</button>;
  }
  return (
    <form action={action} className="space-y-1.5">
      <input type="hidden" name="campaign_id" value={campaignId} />
      <input type="hidden" name="applicant_id" value={applicantId} />
      <input type="hidden" name="kind" value={kind} />
      <textarea name="note" required maxLength={1000} rows={2} placeholder="What needs fixing? The creator gets this by email."
                className={inputClass} />
      <div className="flex items-center gap-2">
        <button type="submit" className={buttonQuietClass}>Send</button>
        <button type="button" className="text-[12.5px] text-ink-3 underline" onClick={() => setOpen(false)}>Cancel</button>
        {res && <span className={`text-[12px] ${res.ok ? "text-ink-2" : "text-coral"}`}>{res.message}</span>}
      </div>
    </form>
  );
}
