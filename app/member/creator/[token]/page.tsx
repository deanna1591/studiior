import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { currentUserId } from "@/lib/auth";
import { currentSlug } from "@/lib/tenant";
import { buyStudio } from "@/lib/buy-plans";
import LinkForm from "./link-form";
import SignOutAndRetry from "./sign-out";
import { creatorPath, openValue } from "@/lib/creator-open";

export const dynamic = "force-dynamic";

const WHY: Record<string, string> = {
  other_email: "This invitation was sent to a different email from the one you are signed in with.",
  other_login: "This invitation belongs to another account at this studio.",
  closed: "This Creator Collab campaign has closed, so the link no longer works.",
  unknown: "We do not recognise this link.",
};

/**
 * Decision 134: the invite link, {member host}/creator/{token}. Signed in, it
 * binds the link to the login (creator_claim, authenticated) and goes to
 * /creator. Not signed in, it asks for the invited email and sends Supabase's
 * one-tap sign-in link, which comes back here. Before sign-in nothing is read
 * but the studio name (studio_by_slug, the existing pre-login reader).
 */
export default async function CreatorInvite({ params, searchParams }: {
  params: { token: string }; searchParams?: { open?: string | string[] };
}) {
  // Decision 134 (m) part 12: "Book my session" for a creator who never signed
  // in comes through here and lands on the session list.
  const open = openValue(searchParams?.open);
  const token = String(params.token ?? "").replace(/[^0-9a-f]/g, "").slice(0, 64);
  const uid = await currentUserId();
  const studio = currentSlug() ? await buyStudio() : null;
  const studioName = studio?.app_banner_name || studio?.name || "the studio";

  if (uid) {
    const supabase = createClient();
    const { data } = await supabase.rpc("creator_claim", { p_token: token });
    const r = data as { ok: boolean; reason?: string } | null;
    if (r?.ok) redirect(creatorPath(open));
    const reason = r?.reason ?? "unknown";
    return (
      <main className="mx-auto max-w-lg px-5 py-10">
        <h1 className="m-head text-[24px] leading-8 text-ink">Creator Collab</h1>
        <p className="m-body mt-3 text-ink-2">{WHY[reason] ?? WHY.unknown}</p>
        {(reason === "other_email" || reason === "other_login") && <SignOutAndRetry token={token} />}
        {(reason === "closed" || reason === "unknown") && (
          <p className="m-sub mt-3 text-ink-3">Ask {studioName} to send you a new invitation.</p>
        )}
      </main>
    );
  }

  return (
    <main className="mx-auto max-w-lg px-5 py-10">
      <p className="m-micro uppercase tracking-wide text-ink-3">{studioName}</p>
      <h1 className="m-head mt-1 text-[24px] leading-8 text-ink">Your Creator Collab invitation</h1>
      <p className="m-body mt-3 text-ink-2">
        You are invited to a free class to create content with us. We will email you a link that signs you
        in, with no password, and takes you to your creator page: the sessions you can book, what to do
        next and by when.
      </p>
      <LinkForm token={token} open={open} />
    </main>
  );
}
