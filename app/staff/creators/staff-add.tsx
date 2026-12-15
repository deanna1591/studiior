"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Field, buttonClass, buttonQuietClass, inputClass } from "@/components/ui";
import { ProfileHint, SHOT_ACCEPT, SHOT_UNREADABLE, Thumb, uploadShot } from "@/components/creator-parts";
import { LINK_PLACEHOLDER } from "@/lib/creator";
import { DELIVERABLE_LABEL, shortDay } from "@/lib/creator-status";
import {
  staffAddCheck, staffAddLine, staffAddParts, staffAddStart, staffOwes,
  type NumberKey, type StaffAddFields, type StaffAddRow,
} from "@/lib/creator-staff-add";
import { staffAddDeliverables } from "./actions";

const NUMBERS: [NumberKey, string][] = [["views", "Views"], ["reach", "Reach"], ["likes", "Likes"], ["saves", "Saves"], ["shares", "Shares"]];

/** Decision 134 (o): "Add for them" beside each creator who owes a post or insights. */
export default function StaffAdd({ rows, today, studioId, thumbs }: {
  rows: StaffAddRow[]; today: string; studioId: string; thumbs: Record<string, string>;
}) {
  const [open, setOpen] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  return (
    <section className="mb-5" data-testid="staff-add">
      <h2 className="mb-2 text-[12px] font-semibold uppercase tracking-wide text-ink-3">Add a post or insights for a creator</h2>
      {note && <p className="mb-2 text-[13px] text-ink-2" role="status">{note}</p>}
      {rows.length === 0 ? (
        <p className="text-[13px] text-ink-3">Nobody who attended owes anything right now.</p>
      ) : (
        <ul className="divide-y divide-line rounded border border-line">
          {rows.map((r) => (
            <li key={r.id} className="px-3 py-2" data-testid="staff-add-row">
              <div className="flex flex-wrap items-center justify-between gap-2 text-[13px]">
                <span>
                  <span className="font-medium text-ink">{r.name}</span>
                  {r.instagram_handle && <span className="text-ink-3"> · {r.instagram_handle}</span>}
                  <span className="block text-[12px] text-ink-3">
                    {r.session_day ? `Session ${shortDay(r.session_day)} · ` : ""}{staffAddLine(r, today)}
                  </span>
                </span>
                <button type="button" className={buttonQuietClass} aria-expanded={open === r.id}
                  onClick={() => { setNote(null); setOpen(open === r.id ? null : r.id); }}>
                  {open === r.id ? "Close" : staffOwes(r) ? "Add for them" : "Edit"}
                </button>
              </div>
              {open === r.id && (
                <AddForm row={r} today={today} studioId={studioId} thumbs={thumbs}
                  onSaved={() => { setOpen(null); setNote(`Saved for ${r.name.split(" ")[0]}.`); }} />
              )}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

type Shot = { key: string; path: string | null; file: File | null };

function AddForm({ row, today, studioId, thumbs, onSaved }: {
  row: StaffAddRow; today: string; studioId: string; thumbs: Record<string, string>; onSaved: () => void;
}) {
  const router = useRouter();
  const parts = staffAddParts(row);
  const list = row.deliverables ?? ["reel", "feed_post"];
  const start = staffAddStart(row, today);
  const saved = (row.insights?.uploads ?? []).map((u) => ({ key: u.path, path: u.path, file: null }) as Shot);
  const story = row.post?.uploads.find((u) => u.kind === "story") ?? null;
  const [reel, setReel] = useState(start.reel);
  const [feed, setFeed] = useState(start.feed);
  const [postedOn, setPostedOn] = useState(start.postedOn);
  const [file, setFile] = useState<File | null>(null);
  const [nums, setNums] = useState(start.nums);
  const [shots, setShots] = useState<Shot[]>(saved);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  async function save(e: React.FormEvent) {
    e.preventDefault();
    setErr(null);
    const shotsChanged = shots.map((s) => s.key).join("|") !== saved.map((s) => s.key).join("|");
    const c = staffAddCheck(row, { reel, feed, postedOn, storyPicked: !!file, nums, shots: shots.length, shotsChanged }, today);
    if (!c.ok) return setErr(c.message);
    setBusy(true);
    try {
      const where = { studioId, campaignId: row.campaign_id, applicantId: row.id };
      const fields: StaffAddFields = {};
      if (c.post) fields.post = { ...c.post, story_path: file && list.includes("story") ? await uploadShot(file, where, "story") : null };
      if (c.insights) {
        const paths: string[] = [];
        for (const s of shots) paths.push(s.path ?? await uploadShot(s.file as File, where, "insight"));
        fields.insights = { ...c.insights, paths };
      }
      const res = await staffAddDeliverables(row.id, fields);
      if (!res?.ok) return setErr(res?.message ?? "That could not be saved. Try again.");
      onSaved();
      router.refresh();
    } catch (x) {
      setErr(x instanceof Error ? x.message : "That could not be saved. Try again.");
    } finally {
      setBusy(false);
    }
  }

  const link = (label: string, value: string, set: (v: string) => void) => (
    <Field label={label}>
      <input value={value} onChange={(e) => set(e.target.value)} inputMode="url" autoComplete="off"
             placeholder={LINK_PLACEHOLDER} className={inputClass} />
      <ProfileHint value={value} staff />
    </Field>
  );

  return (
    <form onSubmit={save} className="mt-3 grid gap-5 border-t border-line pt-3 sm:grid-cols-2" data-testid="staff-add-form">
      {parts.post ? (
        <div className="space-y-3">
          <p className="text-[12px] font-semibold uppercase tracking-wide text-ink-3">Post</p>
          {list.includes("reel") && link(DELIVERABLE_LABEL.reel, reel, setReel)}
          {list.includes("feed_post") && link(DELIVERABLE_LABEL.feed_post, feed, setFeed)}
          {list.includes("story") && (
            <div>
              <span className="mb-1.5 block text-[13px] font-medium leading-[18px] text-ink">{DELIVERABLE_LABEL.story} (optional)</span>
              <div className="flex items-center gap-3">
                {(file || story) && (
                  <Thumb file={file} url={story ? thumbs[story.path] : undefined} label="Story screenshot"
                         onUnreadable={() => { setFile(null); setErr(SHOT_UNREADABLE); }} />
                )}
                <label className="cursor-pointer text-[13px] text-ink underline underline-offset-4">
                  {file || story ? "Choose another" : "Choose a screenshot"}
                  <input type="file" accept={SHOT_ACCEPT} className="sr-only"
                         onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ""; if (f) { setErr(null); setFile(f); } }} />
                </label>
              </div>
            </div>
          )}
          <Field label="Posted on" hint={row.insights_step === false ? "The day the post went up." : "The day the post went up. Their insights are due from this day."}>
            <input type="date" value={postedOn} min={row.session_day ?? undefined} max={today} required
                   onChange={(e) => setPostedOn(e.target.value)} className={inputClass} />
          </Field>
        </div>
      ) : (
        <p className="text-[13px] text-ink-3">They sent their post themselves. Use Needs a fix to ask for a change.</p>
      )}
      {parts.insights ? (
        <div className="space-y-3">
          <p className="text-[12px] font-semibold uppercase tracking-wide text-ink-3">
            Insights{!row.post?.first_submitted_at ? " (if you have them)" : ""}
          </p>
          <div className="flex flex-wrap items-center gap-3">
            {shots.map((s, i) => (
              <Thumb key={s.key} file={s.file} url={s.path ? thumbs[s.path] : undefined} label={`Insights screenshot ${i + 1}`}
                     onUnreadable={() => { setShots((all) => all.filter((x) => x.key !== s.key)); setErr(SHOT_UNREADABLE); }}
                     onRemove={() => setShots((all) => all.filter((x) => x.key !== s.key))} />
            ))}
            {shots.length < 4 && (
              <label className="cursor-pointer text-[13px] text-ink underline underline-offset-4">
                {shots.length ? "Add another" : "Choose screenshots"}
                <input type="file" multiple accept={SHOT_ACCEPT} className="sr-only"
                       onChange={(e) => {
                         const picked = Array.from(e.target.files ?? []).map((f, i) => ({ path: null, file: f, key: `${Date.now()}-${i}-${f.name}` }));
                         e.target.value = "";
                         setErr(null);
                         setShots((s) => [...s, ...picked].slice(0, 4));
                       }} />
              </label>
            )}
          </div>
          <div className="grid grid-cols-3 gap-2">
            {NUMBERS.map(([k, label]) => (
              <Field key={k} label={label}>
                <input value={nums[k]} onChange={(e) => setNums((n) => ({ ...n, [k]: e.target.value }))} inputMode="numeric" className={inputClass} />
              </Field>
            ))}
          </div>
        </div>
      ) : row.insights_step === false ? null : (
        <p className="text-[13px] text-ink-3">They sent their insights themselves. Use Needs a fix to ask for a change.</p>
      )}
      <div className="flex flex-wrap items-center gap-3 sm:col-span-2">
        <button type="submit" disabled={busy} className={buttonClass}>{busy ? "Saving…" : "Save"}</button>
        {err && <span className="text-[13px] text-coral" role="alert">{err}</span>}
      </div>
    </form>
  );
}
