"use client";

import { Fragment, useMemo, useState } from "react";
import { useFormState } from "react-dom";
import { buttonQuietClass, inputClass } from "@/components/ui";
import { STATUS_LABEL, dayMonth, monthName } from "@/lib/creator";
import { bulkAction, updateApplicant } from "../actions";

export type ApplicantRow = {
  id: string; name: string; email: string | null; instagram_handle: string | null; instagram_raw: string | null;
  follower_count: number | null; sample_link: string | null; collab_style: string | null; notes: string | null;
  applied_at: string | null; needs_review: boolean; review_reason: string | null; invited_at: string | null;
  invite_count: number; decision: string | null; decision_round: string | null;
  eligibility_override: boolean | null; eligibility_reason: string | null; eligible: boolean;
  booking_status: string | null; session_starts_at: string | null; session_name: string | null;
  round: string | null; posting_due: string | null; deliverables: unknown; average_score: number | null;
  status: string;
};

type Col = { key: string; label: string; value: (r: ApplicantRow) => string | number | null };

/**
 * Decision 134: every applicant, filterable and sortable by any column, with
 * bulk invite, re-send, not selected and withdraw. Status, round, session and
 * deadlines are derived (booked, attended and no-show come from the roster);
 * deliverables and score arrive with Builds B and C.
 */
export default function ApplicantTable({ campaignId, rows, timeZone }: {
  campaignId: string; rows: ApplicantRow[]; timeZone: string;
}) {
  const [q, setQ] = useState("");
  const [status, setStatus] = useState("");
  const [reviewOnly, setReviewOnly] = useState(false);
  const [sort, setSort] = useState<{ key: string; dir: 1 | -1 }>({ key: "applied", dir: -1 });
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [open, setOpen] = useState<string | null>(null);
  const [res, action] = useFormState(bulkAction, null);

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
    { key: "deliverables", label: "Deliverables", value: () => null },
    { key: "score", label: "Avg score", value: (r) => r.average_score },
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

  const toggle = (id: string) => setPicked((s) => { const n = new Set(s); if (n.has(id)) n.delete(id); else n.add(id); return n; });
  const allShown = shown.length > 0 && shown.every((r) => picked.has(r.id));

  return (
    <div>
      <div className="mb-2 flex flex-wrap items-center gap-2">
        <input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, email, handle, pitch"
               className={`${inputClass} max-w-[280px]`} />
        <select value={status} onChange={(e) => setStatus(e.target.value)} className={`${inputClass} max-w-[170px]`}>
          <option value="">Every status</option>
          {Object.entries(STATUS_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
        <label className="flex items-center gap-1.5 text-[13px] text-ink-2">
          <input type="checkbox" checked={reviewOnly} onChange={(e) => setReviewOnly(e.target.checked)} /> Needs review
        </label>
        <span className="text-[12px] text-ink-3">{shown.length} of {rows.length}</span>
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
                <tr className="border-b border-line align-top">
                  <td className="py-2 pr-2"><input type="checkbox" aria-label={`Tick ${r.name}`} checked={picked.has(r.id)} onChange={() => toggle(r.id)} /></td>
                  <td className="py-2 pr-3">
                    <button type="button" onClick={() => setOpen(open === r.id ? null : r.id)} className="text-left font-medium text-ink underline decoration-line-2 underline-offset-4">
                      {r.name || "No name"}
                    </button>
                    <span className="block text-[11.5px] text-ink-3">{r.email ?? "no email"}</span>
                  </td>
                  <td className="py-2 pr-3">{r.instagram_handle ?? <span className="text-ink-3">{r.instagram_raw ?? "none"}</span>}</td>
                  <td className="num py-2 pr-3">{r.follower_count?.toLocaleString("en-US") ?? "–"}</td>
                  <td className="py-2 pr-3">
                    {STATUS_LABEL[r.status] ?? r.status}
                    {!r.eligible && !["winner", "not_selected", "withdrawn"].includes(r.status) && <span className="block text-[11px] text-ink-3">Not eligible</span>}
                    {r.eligibility_override != null && <span className="block text-[11px] text-ink-3">Override: {r.eligibility_reason}</span>}
                  </td>
                  <td className="py-2 pr-3">{r.round ? monthName(r.round) : "–"}</td>
                  <td className="py-2 pr-3">{r.session_starts_at ? <>{r.session_name}<span className="block text-[11.5px] text-ink-3">{fmtTime(r.session_starts_at)}</span></> : "–"}</td>
                  <td className="py-2 pr-3">{r.posting_due ? dayMonth(r.posting_due) : "–"}</td>
                  <td className="py-2 pr-3 text-ink-3">None yet</td>
                  <td className="py-2 pr-3 text-ink-3">None yet</td>
                  <td className="py-2 pr-3">{r.needs_review ? <span className="font-medium text-coral">{r.review_reason ?? "Review"}</span> : ""}</td>
                  <td className="py-2 pr-3 text-ink-2">{r.applied_at ? new Intl.DateTimeFormat("en-GB", { timeZone, day: "numeric", month: "short" }).format(new Date(r.applied_at)) : "–"}</td>
                </tr>
                {open === r.id && (
                  <tr className="border-b border-line bg-paper">
                    <td colSpan={cols.length + 1} className="px-3 py-3"><EditRow campaignId={campaignId} r={r} /></td>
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

function EditRow({ campaignId, r }: { campaignId: string; r: ApplicantRow }) {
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
        {r.collab_style && <p>Collab style: {r.collab_style}</p>}
        {r.notes && <p className="whitespace-pre-line">Pitch: {r.notes}</p>}
        {r.invited_at && <p>Invited {new Date(r.invited_at).toLocaleDateString("en-GB")} ({r.invite_count} {r.invite_count === 1 ? "email" : "emails"})</p>}
      </div>
      <div className="flex items-center gap-2 sm:col-span-3">
        <button type="submit" className={buttonQuietClass}>Save</button>
        {res && <span className={`text-[12px] ${res.ok ? "text-ink-3" : "text-coral"}`}>{res.message}</span>}
      </div>
    </form>
  );
}
