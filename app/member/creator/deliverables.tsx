"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import { LINK_PLACEHOLDER } from "@/lib/creator";
import { ProfileHint, SHOT_ACCEPT, SHOT_UNREADABLE, Thumb, uploadShot } from "@/components/creator-parts";
import {
  DELIVERABLE_LABEL, closedLine, shortDay,
  type Deliverable, type Progress,
} from "@/lib/creator-status";
import { badLinkLine, creatorLinkClean } from "@/lib/creator-link";
import { submitPost } from "./actions";

type Common = {
  applicantId: string; studioId: string; campaignId: string; progress: Progress;
  thumbs: Record<string, string>; timeZone: string;
};

function Button({ busy, children }: { busy: boolean; children: React.ReactNode }) {
  return (
    <button type="submit" disabled={busy}
      className="m-tap m-press inline-flex items-center justify-center rounded-full px-5 text-[14px] font-bold disabled:opacity-60"
      style={accentSolid()}>
      {busy ? "One moment…" : children}
    </button>
  );
}

/** Decision 134 (o): the studio added this for them; they can still replace it. */
function AddedByStudio() {
  return <p className="m-sub mt-1 text-ink-3" data-testid="added-by-studio">Added by the studio</p>;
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
      {post?.added_by_studio && <AddedByStudio />}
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
              <ProfileHint value={reel} />
            </label>
          )}
          {list.includes("feed_post") && (
            <label className="block">
              <span className="m-sub mb-1.5 block font-medium text-ink">{DELIVERABLE_LABEL.feed_post}</span>
              <input value={feed} onChange={(e) => setFeed(e.target.value)} inputMode="url" autoComplete="off"
                     placeholder={LINK_PLACEHOLDER} className={fieldClass} />
              <ProfileHint value={feed} />
            </label>
          )}
          {list.includes("story") && (
            <div>
              <span className="m-sub mb-1.5 block font-medium text-ink">{DELIVERABLE_LABEL.story} (optional)</span>
              <div className="flex items-center gap-3">
                {(file || story) && <Thumb file={file} url={story ? thumbs[story.path] : undefined} label="Story screenshot"
                                          onUnreadable={() => { setFile(null); setMsg({ ok: false, text: SHOT_UNREADABLE }); }} />}
                <label className="m-sub cursor-pointer text-ink underline underline-offset-4">
                  {file || story ? "Choose another" : "Choose a screenshot"}
                  <input type="file" accept={SHOT_ACCEPT} className="sr-only"
                         onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ""; if (f) { setMsg(null); setFile(f); } }} />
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
