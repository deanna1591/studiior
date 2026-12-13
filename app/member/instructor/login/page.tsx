import { createServerClient } from "@supabase/ssr";
import Link from "next/link";
import type { Database } from "@/lib/database.types";
import { currentSlug } from "@/lib/tenant";
import { themeVars, neutralAccent, type PresetKey } from "@/lib/theme";
import LoginForm from "./form";
import { coachReturn } from "@/lib/auth-redirect";

export const dynamic = "force-dynamic";

/**
 * The instructor sign-in.
 *
 * Its own screen rather than the member one, because the two land in different
 * places and a single form that guessed would sometimes guess wrong. Branded
 * as the studio through the same pre-login lookup the member login uses.
 */
export default async function InstructorLogin({
  searchParams,
}: {
  searchParams: { reset?: string; next?: string };
}) {
  const slug = currentSlug();
  const anon = createServerClient<Database>(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    { cookies: { getAll: () => [], setAll: () => {} } },
  );
  const { data } = await anon.rpc("studio_by_slug", { p_slug: slug ?? "" });
  const studio = (Array.isArray(data) ? data[0] : data) as
    { name?: string; accent_color?: string | null; theme_preset?: string | null } | null;

  const preset = (studio?.theme_preset ?? "warm") as PresetKey;
  const vars = themeVars(
    preset, studio?.accent_color ?? neutralAccent(preset),
  ) as React.CSSProperties;

  return (
    <div className="m-page min-h-screen" style={vars}>
      <main className="mx-auto max-w-lg px-4 py-12">
        <p className="m-sub text-ink-3">{studio?.name ?? "Studio"}</p>
        <h1 className="m-head mt-1 text-[24px] leading-8 text-ink">Instructors</h1>
        <p className="m-sub mt-2 text-ink-2">
          Your week, your rosters, cover, availability and what you are owed.
        </p>
        {/* Decision 84: a finished reset returns here with ?reset=1. */}
        {searchParams?.reset && (
          <p className="m-sub mt-3 text-ink" role="status"
             style={{ borderLeft: "3px solid var(--lime-text)", paddingLeft: 8 }}>
            Password updated. Sign in with your new password.
          </p>
        )}
        {/* Decision 140 part 10: a coach who followed a link returns to it. */}
        <LoginForm next={coachReturn(searchParams?.next)} />
        {/* Decision 84 — forgot password, carrying the instructor role. */}
        <Link href="/forgot?role=instructor" className="m-micro mt-4 block text-center text-ink-3 underline underline-offset-4">
          Forgot your password?
        </Link>
        {/* The mirror of the member login's cross-link (Deanna, 30 Sep). */}
        <Link href="/login" className="m-micro mt-3 block text-center text-ink-3 underline underline-offset-4">
          Member? Sign in here
        </Link>
      </main>
    </div>
  );
}
