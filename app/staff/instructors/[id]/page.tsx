import { notFound } from "next/navigation";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, NavLink, SectionLabel } from "@/components/ui";
import ArchiveControls from "@/app/staff/archive-form";
import InstructorForm from "../form";
import PhotoUpload from "@/components/instructor/photo-upload";
import { uploadInstructorPhoto, removeInstructorPhoto } from "../actions";
import RatePanel, { type RateVersion, type StandardCard } from "./rate-panel";
import LoginPanel from "./login-panel";
import BudgetPanel from "./budget-panel";
import PosterPanel from "./poster-panel";
import { availabilityLine, type SubmissionStatus } from "@/lib/availability-line";
import { standingCoverage } from "@/lib/availability-standing";

export const dynamic = "force-dynamic";

export default async function EditInstructor({ params }: { params: { id: string } }) {
  const screen = await staffScreen("/instructors");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Instructors">
        <Denied what="Managing instructors" role={ctx.role} />
      </AppShell>
    );
  }
  const { data: i } = await supabase.from("instructors")
    .select("id, display_name, bio, avatar_url, color, certifications, staff_id, status, core_classes_per_week, wrapped_poster_url, wrapped_style")
    .eq("id", params.id).maybeSingle();
  if (!i) notFound();
  const certs = Array.isArray(i.certifications) ? (i.certifications as string[]) : [];

  // The Pay section only exists for a studio that runs payroll (Decision 22) —
  // a studio paying in its own books sees nothing of it.
  const [{ data: usesPayroll }, { data: versions }, { count: activeCount }, { data: cycle },
         { data: standard }, { data: roomRows }] = await Promise.all([
    supabase.rpc("studio_uses_payroll", { p_studio_id: ctx.studioId }),
    supabase.from("instructor_rate_versions")
      .select("effective_from, base_rate_cents, per_head_rate_cents, per_head_threshold, full_house_bonus_cents, full_house_total_cents, private_rate_cents, duo_rate_cents, trio_rate_cents, pay_tier")
      .eq("instructor_id", params.id).order("effective_from", { ascending: false }),
    supabase.from("instructors").select("id", { count: "exact", head: true })
      .eq("studio_id", ctx.studioId).eq("status", "active"),
    // Decision 46: the collected month's availability state for this instructor.
    supabase.rpc("availability_cycle", { p_studio_id: ctx.studioId }),
    // Decision 75 (n): the studio's standard card pre-fills "Set a new rate",
    // and the largest room is the head count a full house is read at.
    supabase.rpc("studio_standard_rate", { p_studio_id: ctx.studioId }),
    supabase.from("rooms").select("capacity").eq("studio_id", ctx.studioId).eq("status", "active"),
  ]);
  const fullHouseAt = Math.max(0, ...((roomRows ?? []) as { capacity: number | null }[]).map((r) => r.capacity ?? 0)) || 6;
  // Decision 46 follow-up: same line as the Instructors list, same helper — a
  // standing pattern (entered admin-side, no submission) is not "nothing yet".
  const cyc = cycle as {
    period_start?: string; period_end?: string;
    instructors?: { instructor_id: string; status: string }[];
  } | null;
  const cStatus = (cyc?.instructors ?? [])
    .find((r) => r.instructor_id === params.id)?.status;
  const periodStart = cyc?.period_start ?? "";
  const periodEnd = cyc?.period_end ?? "";
  const monthLabel = periodStart
    ? new Intl.DateTimeFormat("en-GB", { month: "long", year: "numeric", timeZone: "UTC" })
        .format(new Date(`${periodStart}T12:00:00Z`))
    : "";
  const standing = (periodStart && periodEnd)
    ? (await standingCoverage(supabase, ctx.studioId, periodStart, periodEnd)).get(params.id) ?? null
    : null;
  const availabilityLineView = availabilityLine({
    submissionStatus: (cStatus ?? "none") as SubmissionStatus, monthLabel, standing, instructorId: params.id,
  });
  // Decision 64: the app-login line. Load the linked staff row (if any) for the
  // email + when they signed in. instructors.staff_id is nulled on removal, so a
  // set staff_id is a live login or a pending invite.
  let login: { email: string; signedInLabel: string | null } | null = null;
  if (i.staff_id) {
    const { data: ss } = await supabase.from("studio_staff")
      .select("email, user_id, joined_at, status").eq("id", i.staff_id).maybeSingle();
    if (ss && ss.status !== "removed") {
      login = {
        email: ss.email,
        signedInLabel: ss.user_id && ss.joined_at
          ? new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: ctx.timeZone })
              .format(new Date(ss.joined_at))
          : null,
      };
    }
  }

  const payrollOn = usesPayroll === true;
  const history = (versions ?? []) as RateVersion[];
  const today = new Date().toISOString().slice(0, 10);
  const tomorrow = new Date(Date.now() + 86400000).toISOString().slice(0, 10);
  // The latest version is what the screen shows and what "copy to all" sends —
  // a rate a studio has just set to start tomorrow is on file even though it is
  // not yet in force. "No rate" means there are genuinely no versions.
  const current = history[0] ?? null;

  return (
    <AppShell {...shell} title={i.display_name} actions={<><NavLink href={`/instructors/${i.id}/availability`}>Availability &amp; commitment</NavLink>{" "}<NavLink href="/instructors">Back to instructors</NavLink></>}>
      <p className="mb-1 text-[13px] leading-[20px] text-ink-2">{i.status}</p>
      <p className="mb-5 text-[13px] leading-[20px] text-ink-2">
        {availabilityLineView.text}{" "}
        <NavLink href={availabilityLineView.href}>{availabilityLineView.linkLabel}</NavLink>
      </p>
      <div className="mb-5 max-w-md">
        <SectionLabel>Photo</SectionLabel>
        <div className="mt-2">
          <PhotoUpload
            variant="staff"
            name={i.display_name}
            currentUrl={i.avatar_url}
            upload={async (fd) => { "use server"; return uploadInstructorPhoto(i.id, fd); }}
            remove={async () => { "use server"; return removeInstructorPhoto(i.id); }}
          />
        </div>
      </div>
      {isManagerUp(ctx.role) && (
        <div className="mb-5 max-w-md">
          <SectionLabel>Wrapped poster</SectionLabel>
          <PosterPanel instructorId={i.id} name={i.display_name} posterUrl={i.wrapped_poster_url ?? null}
                       style={i.wrapped_style === "silver" ? "silver" : "pink"} />
        </div>
      )}
      <InstructorForm mode="edit" draft={{
        id: i.id, display_name: i.display_name, bio: i.bio, avatar_url: i.avatar_url,
        color: i.color, certifications: certs, status: i.status, hasLogin: login != null }} />

      {i.status === "active" && (
        <LoginPanel instructorId={i.id} email={login?.email ?? null} login={login} />
      )}

      {i.status === "active" && (
        <div className="mt-8">
          <SectionLabel>Growth budget</SectionLabel>
          <BudgetPanel instructorId={i.id} current={i.core_classes_per_week ?? null} />
        </div>
      )}

      {payrollOn && (
        <div className="mt-8">
          <SectionLabel>Pay</SectionLabel>
          <div className="mt-3">
            <RatePanel instructorId={i.id} currency={ctx.currency} current={current}
                       history={history} activeCount={activeCount ?? 0} tomorrow={tomorrow} today={today}
                       standard={(standard ?? null) as StandardCard | null} fullHouseAt={fullHouseAt} />
          </div>
        </div>
      )}

      <ArchiveControls kind="instructor" id={i.id} archived={i.status !== "active"} />
    </AppShell>
  );
}
