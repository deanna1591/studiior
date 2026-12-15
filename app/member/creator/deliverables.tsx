"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import { LINK_PLACEHOLDER } from "@/lib/creator";
import { createClient } from "@/lib/supabase/client";
import { prepareCreatorShot } from "@/lib/browser-image";
import {
  DELIVERABLE_LABEL, closedLine, shortDay, studioDay,
  type Deliverable, type Progress,
} from "@/lib/creator-status";
import { badLinkLine, creatorLinkClean } from "@/lib/creator-link";
import { submitInsights, submitPost } from "./actions";

const BUCKET = "creator-uploads";
const NUMBERS = [
  ["views", "Views"], ["reach", "Reach"], ["likes", "Likes"], ["saves", "Saves"], ["shares", "Shares"],
] as const;
type NumKey = (typeof NUMBERS)[number][0];

type Common = {
  applicantId: string; studioId: string; campaignId: string; progress: Progress;
  thumbs: Record<string, string>; timeZone: string;
};

/** Upload one screenshot into the creator's own folder; returns its path. */
async function uploadShot(file: File, { studioId, campaignId, applicantId }: Common, kind: string): Promise<string> {
  let prepared: File;
  try {
    prepared = await prepareCreatorShot(file);
  } catch {
    throw new Error("That picture could not be read. Please take a screenshot (PNG or JPEG) and try again.");
  }
  const path = `${studioId}/${campaignId}/${applicantId}/${kind}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}.jpg`;
  const up = await createClient().storage.from(BUCKET).upload(path, prepared, { upsert: false, contentType: "image/jpeg" });
  if (up.error) throw new Error("That screenshot did not upload. Try again.");
  return path;
}

function Button({ busy, children }: { busy: boolean; children: React.ReactNode }) {
  return (
    <button type="submit" disabled={busy}
      className="m-tap m-press inline-flex items-center justify-center rounded-full px-5 text-[14px] font-bold disabled:opacity-60"
      style={accentSolid()}>
      {busy ? "One moment…" : children}
    </button>
  );
}

function Thumb({ url, label, onRemove }: { url?: string; label: string; onRemove?: () => void }) {
  return (
    <span className="relative inline-block">
      {url ? (
        <a href={url} target="_blank" rel="noopener noreferrer">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={url} alt={label} className="h-24 w-16 rounded-md border border-line object-cover" />
        </a>
      ) : (
        <span className="m-micro flex h-24 w-16 items-center justify-center rounded-md border border-line text-ink-3">New</span>
      )}
      {onRemove && (
        <button type="button" onClick={onRemove} aria-label={`Remove ${label}`}
          className="absolute -right-2 -top-2 h-6 w-6 rounded-full border border-line-2 bg-surface text-[13px] leading-none text-ink">×</button>
      )}
    </span>
  );
}

function FixNote({ d }: { d: Deliverable | null | undefined }) {
  if (!d?.fix_note) return null;
  return (
    <div className="mt-2 rounded-lg border border-line-2 px-3 py-2" data-testid="creator-fix-note">
      <p className="m-sub font-semibold text-ink">The studio asked for a small fix</p>
      <p className="m-sub whitespace-pre-line text-ink-2">{d.fix_note}</p>
    </div>
  );
}

const fieldClass = "m-tap w-full rounded-lg border border-line-2 bg-surface px-3 text-[15px] text-ink";

/** Decision 134 (b): "Your post", every item on the campaign's list. */
export function PostSection(props: Common & { startOpen?: boolean }) {
  const { progress: p, thumbs } = props;
  const router = useRouter();
  const list = p.deliverables ?? ["reel", "feed_post"];
  const post = p.post ?? null;
  const sent = !!post?.first_submitted_at;
  const story = post?.uploads.find((u) => u.kind === "story") ?? null;
  const locked = p.locked;
  // Decision 134 (l) part 6: a link that opens at this form opens it for editing.
  const [editing, setEditing] = useState(!sent || (!!props.startOpen && !p.locked));
  const [reel, setReel] = useState(post?.reel_url ?? "");
  const [feed, setFeed] = useState(post?.post_url ?? "");
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    setMsg(null);
    for (const [k, v] of [["reel", reel], ["feed_post", feed]] as const) {
      if (!list.includes(k)) continue;
      if (!v.trim()) return setMsg({ ok: false, text: "Add every link before you submit." });
      if (!creatorLinkClean(v)) return setMsg({ ok: false, text: badLinkLine(k) });
    }
    if (list.includes("story") && !file && !story) {
      return setMsg({ ok: false, text: "Add a screenshot of your story before you submit." });
    }
    setBusy(true);
    try {
      const storyPath = list.includes("story") && file ? await uploadShot(file, props, "story") : null;
      const res = await submitPost(props.applicantId, list.includes("reel") ? creatorLinkClean(reel) : null,
                                   list.includes("feed_post") ? creatorLinkClean(feed) : null, storyPath);
      setMsg(res ? { ok: res.ok, text: res.message } : null);
      if (res?.ok) { setEditing(false); setFile(null); router.refresh(); }
    } catch (err) {
      setMsg({ ok: false, text: err instanceof Error ? err.message : "That could not be saved. Try again." });
    } finally {
      setBusy(false);
    }
  }

  const due = sent ? `Sent ${shortDay(p.post_day ?? p.today)}`
    : p.post_due ? (p.status === "overdue_post" ? `Overdue since ${shortDay(p.post_due)}` : `Due ${shortDay(p.post_due)}`) : null;

  return (
    <section className="m-card p-5" data-testid="creator-post">
      <p className="m-micro uppercase tracking-wide text-ink-3">Your post</p>
      {due && <p className="m-body mt-1 font-semibold text-ink">{due}</p>}
      {locked && <p className="m-sub mt-1 text-ink-2" data-testid="creator-closed">{closedLine(p)}</p>}
      <FixNote d={post} />
      {sent && (!editing || locked) ? (
        <div className="mt-3 space-y-2">
          {list.includes("reel") && post?.reel_url && (
            <p className="m-sub"><span className="text-ink-3">Reel </span>
              <a href={post.reel_url} target="_blank" rel="noopener noreferrer" className="break-all text-ink underline underline-offset-4">{post.reel_url}</a></p>
          )}
          {list.includes("feed_post") && post?.post_url && (
            <p className="m-sub"><span className="text-ink-3">Feed post </span>
              <a href={post.post_url} target="_blank" rel="noopener noreferrer" className="break-all text-ink underline underline-offset-4">{post.post_url}</a></p>
          )}
          {list.includes("story") && story && <Thumb url={thumbs[story.path]} label="Story screenshot" />}
          {!locked && (
            <button type="button" onClick={() => setEditing(true)} className="m-sub block text-ink underline underline-offset-4">Edit</button>
          )}
        </div>
      ) : !locked ? (
        <form onSubmit={onSubmit} className="mt-3 space-y-3">
          {list.includes("reel") && (
            <label className="block">
              <span className="m-sub mb-1.5 block font-medium text-ink">{DELIVERABLE_LABEL.reel}</span>
              <input value={reel} onChange={(e) => setReel(e.target.value)} inputMode="url" autoComplete="off"
                     placeholder={LINK_PLACEHOLDER} className={fieldClass} />
            </label>
          )}
          {list.includes("feed_post") && (
            <label className="block">
              <span className="m-sub mb-1.5 block font-medium text-ink">{DELIVERABLE_LABEL.feed_post}</span>
              <input value={feed} onChange={(e) => setFeed(e.target.value)} inputMode="url" autoComplete="off"
                     placeholder={LINK_PLACEHOLDER} className={fieldClass} />
            </label>
          )}
          {list.includes("story") && (
            <div>
              <span className="m-sub mb-1.5 block font-medium text-ink">{DELIVERABLE_LABEL.story}</span>
              <div className="flex items-center gap-3">
                {(file || story) && <Thumb url={file ? undefined : story ? thumbs[story.path] : undefined} label="Story screenshot" />}
                <label className="m-sub cursor-pointer text-ink underline underline-offset-4">
                  {file || story ? "Choose another" : "Choose a screenshot"}
                  <input type="file" accept="image/jpeg,image/png,image/webp,image/heic,image/heif" className="sr-only"
                         onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
                </label>
              </div>
            </div>
          )}
          <div className="flex items-center gap-3">
            <Button busy={busy}>{sent ? "Save" : "Submit"}</Button>
            {sent && <button type="button" onClick={() => setEditing(false)} className="m-sub text-ink-2 underline underline-offset-4">Cancel</button>}
          </div>
        </form>
      ) : null}
      {msg && <p className={`m-sub mt-2 ${msg.ok ? "text-ink-2" : "text-coral"}`} role="status">{msg.text}</p>}
    </section>
  );
}

type Shot = { path: string | null; file: File | null; key: string };

/** Decision 134 (b): "Your insights", open once the post is in. */
export function InsightsSection(props: Common & { startOpen?: boolean }) {
  const { progress: p, thumbs } = props;
  const router = useRouter();
  const ins = p.insights ?? null;
  const sent = !!ins?.first_submitted_at;
  const locked = p.locked;
  // Decision 134 (l) part 6: a link that opens at this form opens it for editing.
  const [editing, setEditing] = useState(!sent || (!!props.startOpen && !p.locked));
  const [shots, setShots] = useState<Shot[]>(
    (ins?.uploads ?? []).map((u) => ({ path: u.path, file: null, key: u.path })));
  const [nums, setNums] = useState<Record<NumKey, string>>({
    views: ins?.views?.toString() ?? "", reach: ins?.reach?.toString() ?? "", likes: ins?.likes?.toString() ?? "",
    saves: ins?.saves?.toString() ?? "", shares: ins?.shares?.toString() ?? "",
  });
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  function add(files: FileList | null) {
    if (!files) return;
    // Copy now: the caller clears the input right after, which empties this live FileList
    // before React runs the updater below.
    const picked = Array.from(files).map((f, i) => ({ path: null, file: f, key: `${Date.now()}-${i}-${f.name}` }));
    setShots((s) => [...s, ...picked].slice(0, 4));
  }

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    setMsg(null);
    if (shots.length < 1) return setMsg({ ok: false, text: "Add at least one screenshot of your insights." });
    const parsed: Record<NumKey, number | null> = { views: null, reach: null, likes: null, saves: null, shares: null };
    for (const [k] of NUMBERS) {
      const raw = nums[k].replace(/[,\s]/g, "");
      if (!raw) continue;
      const n = Number(raw);
      if (!Number.isInteger(n) || n < 0) return setMsg({ ok: false, text: "Numbers are whole numbers, 0 or more." });
      parsed[k] = n;
    }
    setBusy(true);
    try {
      const paths: string[] = [];
      for (const s of shots) paths.push(s.path ?? await uploadShot(s.file as File, props, "insight"));
      const res = await submitInsights(props.applicantId, paths, parsed);
      setMsg(res ? { ok: res.ok, text: res.message } : null);
      if (res?.ok) { setEditing(false); router.refresh(); }
    } catch (err) {
      setMsg({ ok: false, text: err instanceof Error ? err.message : "That could not be saved. Try again." });
    } finally {
      setBusy(false);
    }
  }

  const due = sent ? `Sent ${shortDay(ins?.first_submitted_at ? studioDay(ins.first_submitted_at, props.timeZone) : p.today)}`
    : p.insights_due ? (p.status === "overdue_insights" ? `Overdue since ${shortDay(p.insights_due)}` : `Due ${shortDay(p.insights_due)}`) : null;

  return (
    <section className="m-card p-5" data-testid="creator-insights">
      <p className="m-micro uppercase tracking-wide text-ink-3">Your insights</p>
      {due && <p className="m-body mt-1 font-semibold text-ink">{due}</p>}
      {!sent && !locked && (
        <p className="m-sub mt-1 text-ink-2">Give your post a few days, then add screenshots of its insights (up to 4) and the numbers if you have them.</p>
      )}
      {locked && <p className="m-sub mt-1 text-ink-2">{closedLine(p)}</p>}
      <FixNote d={ins} />
      {sent && (!editing || locked) ? (
        <div className="mt-3 space-y-3">
          <div className="flex flex-wrap gap-3">
            {(ins?.uploads ?? []).map((u, i) => <Thumb key={u.id} url={thumbs[u.path]} label={`Insights screenshot ${i + 1}`} />)}
          </div>
          <dl className="grid grid-cols-3 gap-2">
            {NUMBERS.map(([k, label]) => (
              <div key={k}><dt className="m-micro text-ink-3">{label}</dt>
                <dd className="m-body text-ink">{ins?.[k] != null ? Number(ins[k]).toLocaleString("en-US") : "–"}</dd></div>
            ))}
          </dl>
          {!locked && <button type="button" onClick={() => setEditing(true)} className="m-sub text-ink underline underline-offset-4">Edit</button>}
        </div>
      ) : !locked ? (
        <form onSubmit={onSubmit} className="mt-3 space-y-3">
          <div className="flex flex-wrap items-center gap-3">
            {shots.map((s, i) => (
              <Thumb key={s.key} url={s.path ? thumbs[s.path] : undefined} label={`Insights screenshot ${i + 1}`}
                     onRemove={() => setShots((all) => all.filter((x) => x.key !== s.key))} />
            ))}
            {shots.length < 4 && (
              <label className="m-sub cursor-pointer text-ink underline underline-offset-4">
                {shots.length ? "Add another" : "Choose screenshots"}
                <input type="file" multiple accept="image/jpeg,image/png,image/webp,image/heic,image/heif" className="sr-only"
                       onChange={(e) => { add(e.target.files); e.target.value = ""; }} />
              </label>
            )}
          </div>
          <div className="grid grid-cols-3 gap-2">
            {NUMBERS.map(([k, label]) => (
              <label key={k} className="block">
                <span className="m-micro mb-1 block text-ink-2">{label}</span>
                <input value={nums[k]} onChange={(e) => setNums((n) => ({ ...n, [k]: e.target.value }))} inputMode="numeric"
                       className="m-tap w-full rounded-lg border border-line-2 bg-surface px-2 text-[15px] text-ink" />
              </label>
            ))}
          </div>
          <div className="flex items-center gap-3">
            <Button busy={busy}>{sent ? "Save" : "Submit"}</Button>
            {sent && <button type="button" onClick={() => setEditing(false)} className="m-sub text-ink-2 underline underline-offset-4">Cancel</button>}
          </div>
        </form>
      ) : null}
      {msg && <p className={`m-sub mt-2 ${msg.ok ? "text-ink-2" : "text-coral"}`} role="status">{msg.text}</p>}
    </section>
  );
}
