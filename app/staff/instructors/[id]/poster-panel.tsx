"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import ShrinkImageInput from "@/components/shrink-image-input";
import { saveCoachPoster, removeCoachPoster, type PosterState } from "../actions";

function Save({ label }: { label: string }) {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : label}</button>;
}

/**
 * Decision 152 (11), build 4 — the coach's Wrapped poster, beside their photo.
 *
 * A portrait image (4 wide by 5 tall) shown on a member's "Your #1 coach"
 * slide, in Pink or Silver. With no poster the slide shows the coach's photo
 * as a large face card, so nothing here is required.
 */
export default function PosterPanel({
  instructorId, name, posterUrl, style,
}: { instructorId: string; name: string; posterUrl: string | null; style: "pink" | "silver" }) {
  const [state, action] = useFormState<PosterState, FormData>(saveCoachPoster, null);
  const [removed, removeAction] = useFormState<PosterState, FormData>(removeCoachPoster, null);
  const note = state ?? removed;
  return (
    <div className="mt-2 rounded border border-line bg-surface p-4" data-testid="wrapped-poster-panel">
      {note && <Notice kind={note.ok ? "ok" : "error"}>{note.message}</Notice>}
      <div className="flex gap-4">
        <div className="h-[125px] w-[100px] shrink-0 overflow-hidden rounded-lg border border-line bg-paper">
          {posterUrl
            // eslint-disable-next-line @next/next/no-img-element
            ? <img src={posterUrl} alt={`${name}'s Wrapped poster`} className="h-full w-full object-cover" data-testid="wrapped-poster-current" />
            : <div className="flex h-full items-center justify-center px-2 text-center text-[11px] leading-[15px] text-ink-3">No poster. Wrapped shows the face card.</div>}
        </div>
        <form action={action} className="min-w-0 flex-1 space-y-3">
          <input type="hidden" name="instructor_id" value={instructorId} />
          <label className="block">
            <span className="mb-1 block text-[13px] font-medium text-ink">Poster image</span>
            <ShrinkImageInput name="poster" accept="image/png,image/jpeg,image/webp" maxPx={1350} mode="fit"
              className="block w-full text-[13px] file:mr-3 file:rounded file:border-0 file:bg-ink file:px-3 file:py-1.5 file:text-[13px] file:text-paper" />
            <span className="mt-1 block text-[11px] leading-[15px] text-ink-3">
              Portrait, 4 wide by 5 tall (for example 1080 by 1350). JPEG, PNG or WebP.
            </span>
          </label>
          <fieldset>
            <legend className="mb-1 block text-[13px] font-medium text-ink">Style on the slide</legend>
            <label className="mr-4 inline-flex items-center gap-1.5 text-[14px] text-ink">
              <input type="radio" name="style" value="pink" defaultChecked={style !== "silver"} /> Pink
            </label>
            <label className="inline-flex items-center gap-1.5 text-[14px] text-ink">
              <input type="radio" name="style" value="silver" defaultChecked={style === "silver"} /> Silver
            </label>
          </fieldset>
          <Save label="Save poster and style" />
        </form>
      </div>
      {posterUrl && (
        <form action={removeAction} className="mt-3">
          <input type="hidden" name="instructor_id" value={instructorId} />
          <button className="text-[13px] text-ink-2 underline underline-offset-4">Remove the poster</button>
        </form>
      )}
    </div>
  );
}
