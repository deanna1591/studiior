import Link from "next/link";
import { staffScreen } from "@/lib/screen";
import { isDeskUp } from "@/lib/auth";
import { AppShell, Denied, Empty, Notice, buttonClass, buttonQuietClass } from "@/components/ui";
import { fmtDayLabel, fmtTime } from "@/lib/time";
import { decideStudentId, deleteStudentPhotos } from "./actions";

export const dynamic = "force-dynamic";

type Waiting = {
  id: string; member_id: string; name: string; school: string | null;
  /** Build 5 (8 (e)): the school the AI read from the ID, when it read one. */
  school_read?: string | null;
  reason: "ai_unsure" | "ai_unavailable" | "ai_cap" | null;
  photo_path: string | null; uploaded_at: string;
};
type List = { waiting: Waiting[]; to_delete: number; on: boolean };

const WHY: Record<string, string> = {
  ai_unsure: "The AI check was not sure",
  ai_unavailable: "The AI check was not available",
  ai_cap: "The monthly AI limit was reached",
};

/**
 * Decision 151, build 2 — STUDENT IDS. The IDs the AI check could not settle,
 * oldest first: look at the photo, then one tap to approve or reject.
 *
 * FRONT DESK and up. Opening this page is also the clean-up (5 (b), 5 (f)): any
 * photo that has a result, or has waited 7 days, is deleted from storage here,
 * with this person's own session. The count at the top is what is still
 * waiting to be deleted after that, which should read zero.
 */
export default async function StudentIdsPage() {
  const screen = await staffScreen("/student-ids");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isDeskUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Student IDs">
        <Denied what="student IDs" role={ctx.role} />
      </AppShell>
    );
  }

  // The clean-up first, so the list and the count below are what is left.
  const { data: stale } = await supabase.rpc("student_checks_tidy", { p_studio_id: ctx.studioId });
  const stalePaths = Array.isArray(stale) ? (stale as string[]) : [];
  if (stalePaths.length > 0) await deleteStudentPhotos(ctx.studioId, stalePaths);

  const { data, error } = await supabase.rpc("student_checks_list", { p_studio_id: ctx.studioId });
  const list = (data ?? { waiting: [], to_delete: 0, on: false }) as unknown as List;

  // Short signed links, made with this person's session. Nothing is public.
  const paths = list.waiting.map((w) => w.photo_path).filter((p): p is string => !!p);
  const { data: signed } = paths.length
    ? await supabase.storage.from("student-ids").createSignedUrls(paths, 300)
    : { data: [] as { path: string | null; signedUrl: string }[] };
  const urlOf = new Map((signed ?? []).map((s) => [s.path ?? "", s.signedUrl]));

  return (
    <AppShell {...shell} title="Student IDs">
      {error && <Notice kind="error">We could not load the list. Please refresh.</Notice>}
      <p className="mb-4 max-w-2xl text-[13px] leading-[20px] text-ink-2">
        Student IDs the automatic check could not settle. Look at the photo, then approve or reject.
        The photo is deleted as soon as you decide. A student who is not verified shows
        &ldquo;Check ID at desk&rdquo; on the class list.
      </p>
      <p className="mb-5 text-[13px] leading-[20px] text-ink" data-testid="student-photos-waiting">
        Photos waiting to be deleted: <span className="num font-semibold">{list.to_delete}</span>
        {list.to_delete > 0 && (
          <span className="text-ink-3"> · refresh this page to try again</span>
        )}
      </p>

      {list.waiting.length === 0 ? (
        <Empty>
          {list.on ? "No student IDs are waiting for you." : "Bestie Pass is off, and no student IDs are waiting."}
        </Empty>
      ) : (
        <ul className="grid max-w-4xl gap-4 sm:grid-cols-2" data-testid="student-waiting">
          {list.waiting.map((w) => {
            const url = w.photo_path ? urlOf.get(w.photo_path) : null;
            return (
              <li key={w.id} className="rounded border border-line bg-surface p-3.5">
                <div className="flex items-baseline justify-between gap-3">
                  <Link href={`/members/${w.member_id}`}
                        className="text-[14px] font-medium leading-5 text-ink underline decoration-line-2 underline-offset-4 hover:decoration-ink">
                    {w.name || "Member"}
                  </Link>
                  <span className="num shrink-0 text-[12px] leading-4 text-ink-3">
                    {fmtDayLabel(w.uploaded_at, ctx.timeZone)} {fmtTime(w.uploaded_at, ctx.timeZone, ctx.timeFormat)}
                  </span>
                </div>
                <p className="mt-0.5 text-[12px] leading-[18px] text-ink-2">
                  {w.school ? `School chosen: ${w.school}` : "No school chosen"}
                  {" · "}
                  <span data-testid="student-school-read">
                    {w.school_read ? `School on the ID (read by the AI): ${w.school_read}` : "The AI did not read a school from the ID"}
                  </span>
                  {w.reason ? ` · ${WHY[w.reason] ?? ""}` : ""}
                </p>
                {url ? (
                  <a href={url} target="_blank" rel="noreferrer" className="mt-2 block">
                    {/* eslint-disable-next-line @next/next/no-img-element */}
                    <img src={url} alt={`Student ID sent by ${w.name || "this member"}`}
                         className="max-h-72 w-full rounded border border-line object-contain" />
                  </a>
                ) : (
                  <p className="mt-2 text-[12px] leading-[18px] text-ink-3">The photo could not be opened. Refresh to try again.</p>
                )}
                <p className="mt-2 text-[12px] leading-[18px] text-ink-3">
                  Check the name matches <span className="text-ink">{w.name || "the member"}</span> and the ID has not expired.
                </p>
                <div className="mt-3 flex gap-2">
                  <form action={decideStudentId}>
                    <input type="hidden" name="check_id" value={w.id} />
                    <input type="hidden" name="decision" value="approve" />
                    <button className={buttonClass} data-testid="student-approve">Approve</button>
                  </form>
                  <form action={decideStudentId}>
                    <input type="hidden" name="check_id" value={w.id} />
                    <input type="hidden" name="decision" value="reject" />
                    <button className={buttonQuietClass} data-testid="student-reject">Reject</button>
                  </form>
                </div>
              </li>
            );
          })}
        </ul>
      )}
    </AppShell>
  );
}
