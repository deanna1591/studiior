import { notFound } from "next/navigation";
import { staffScreen } from "@/lib/screen";
import { isManagerUp } from "@/lib/auth";
import { AppShell, Denied } from "@/components/ui";

export const dynamic = "force-dynamic";

type EmailPreview = {
  kind: "member" | "coach"; template_key: string; name: string; will_send: boolean;
  subject: string; html: string; text: string; offer_box: boolean; lines: string[];
};

/**
 * Decision 152, build 6b: the Wrapped email one chosen member or coach would
 * be sent, for an owner or manager. wrapped_email_preview builds it from the
 * same template, the same figures and the same renderer as the real send, and
 * writes nothing. Nothing is sent from this page.
 */
export default async function WrappedEmailPreview({
  searchParams,
}: { searchParams: { season?: string; kind?: string; id?: string } }) {
  const screen = await staffScreen("/wrapped");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Wrapped email preview">
        <Denied what="The Wrapped email preview" role={ctx.role} />
      </AppShell>
    );
  }

  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const kind = searchParams.kind === "coach" ? "coach" : searchParams.kind === "member" ? "member" : null;
  if (!kind || !uuid.test(searchParams.season ?? "") || !uuid.test(searchParams.id ?? "")) notFound();

  const { data, error } = await supabase.rpc("wrapped_email_preview", {
    p_season_id: searchParams.season!, p_kind: kind, p_subject_id: searchParams.id!,
  });
  const p = (data ?? null) as unknown as EmailPreview | null;
  if (error || !p || typeof p.html !== "string") notFound();

  const which = p.template_key === "wrapped_ready_first"
    ? "the first-class email (exactly 1 class)"
    : p.template_key === "wrapped_coach_ready" ? "the coach email" : "the member email (2 or more classes)";
  const doc = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><base target="_blank"></head><body style="margin:0">${p.html}</body></html>`;

  return (
    <AppShell {...shell} title="Wrapped email preview">
      <p className="mb-3 text-[13px] text-ink-2"><a className="underline" href="/wrapped">Back to Wrapped</a></p>
      <p className="max-w-2xl rounded-xl border border-line bg-surface px-4 py-3 text-[14px] leading-[22px] text-ink" data-testid="wrapped-email-note">
        This is exactly what {p.name} would receive: {which}. Nothing is sent from this page.
        {p.will_send
          ? ""
          : kind === "coach"
            ? " This coach would not be emailed: they have no login with an email, or the coach email is switched off."
            : " This member would not be emailed: they have not agreed to marketing emails, have no email, or the email is switched off."}
        {kind === "member"
          ? p.offer_box
            ? " They will see the offer ticket, so the email carries the dark offer box."
            : " They will not see the offer ticket, so the email has no offer box."
          : ""}
      </p>
      <dl className="mb-4 mt-4 max-w-2xl text-[14px] leading-[22px] text-ink" data-testid="wrapped-email-subject">
        <dt className="text-[12px] font-semibold uppercase tracking-wide text-ink-3">Subject</dt>
        <dd>{p.subject}</dd>
      </dl>
      <iframe title="The email" srcDoc={doc} sandbox="allow-popups"
              className="h-[1180px] w-full max-w-[640px] rounded-xl border border-line bg-white" data-testid="wrapped-email-frame" />
      <details className="mt-6 max-w-2xl">
        <summary className="cursor-pointer text-[14px] font-semibold text-ink">The plain-text version</summary>
        <pre className="mt-2 whitespace-pre-wrap rounded-xl border border-line bg-surface p-4 text-[13px] leading-[20px] text-ink" data-testid="wrapped-email-text">{p.text}</pre>
      </details>
      <p className="mt-4 max-w-2xl text-[13px] leading-[20px] text-ink-2">
        The covered lines are bars only: the answers are not in the email. A line is left out when that person&apos;s Wrapped does not have it.
      </p>
    </AppShell>
  );
}
