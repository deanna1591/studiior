import Link from "next/link";
import { redirect } from "next/navigation";
import { memberScreen } from "@/lib/member";
import { currentUserId, getMemberContext } from "@/lib/auth";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import { formatMoney } from "@/lib/format-money";
import { bestieFreeFirstNote, bestieJoinPath } from "@/lib/bestie";
import { ClaimForm } from "../../forms";
import { StudentIdStep } from "../../student-step";
import { studentStepDone, type StudentStatus } from "@/lib/student-id-words";

export const dynamic = "force-dynamic";

type View = {
  found: boolean; class_name?: string; class_when?: string; host_name?: string | null;
  group_size?: number; seats_left?: number; open?: boolean; is_member?: boolean; waiver_ok?: boolean;
  mine?: boolean; already_booked?: boolean; free_first_count?: number; free_first_fee_cents?: number;
  currency?: string;
};

/**
 * Decision 151, build 1 — the share link. Nothing about the group is read
 * until the visitor is signed in: no session goes to sign-in, carrying this
 * path, and comes back here. Then the bestie signs the waiver and claims.
 * The rules all live in bestie_claim (3 (i), 3 (j)).
 */
export default async function BestieJoin({ params }: { params: { token: string } }) {
  const here = bestieJoinPath(params.token);
  // No session: sign in or sign up first, then come back. Nothing is shown.
  if (!(await currentUserId())) redirect(`/login?next=${encodeURIComponent(here)}`);
  // Signed in but not yet a member of this studio: finish the account, then come back.
  if (!(await getMemberContext())) redirect(`/signup?next=${encodeURIComponent(here)}`);

  const { supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } =
    await memberScreen();
  const shell = { openOffers, memberName, avatarUrl, studioName, logoUrl, preset, accent };

  const { data } = await supabase.rpc("bestie_group_view", { p_token: params.token });
  // Decision 151, build 2: this bestie's own student ID state.
  const ctx = await getMemberContext();
  const { data: studentRaw } = ctx
    ? await supabase.rpc("student_my_status", { p_studio_id: ctx.studioId })
    : { data: null };
  const student = (studentRaw ?? null) as unknown as StudentStatus | null;
  // Build 5: the studio's school list for the dropdown. Empty means a text box.
  const { data: schoolsRaw } = ctx
    ? await supabase.rpc("student_schools", { p_studio_id: ctx.studioId })
    : { data: null };
  const schools = Array.isArray(schoolsRaw) ? (schoolsRaw as unknown as string[]) : null;
  const v = (data ?? { found: false }) as unknown as View;

  const Back = (
    <Link href="/" className="m-sub m-press mb-3 inline-flex items-center gap-1 text-ink-2">
      <Icon name="chevron-left" size={16} /> Home
    </Link>
  );
  const Card = ({ title, body, href, label }: { title: string; body: string; href?: string; label?: string }) => (
    <div className="m-card p-5 text-center">
      <p className="text-[16px] font-semibold text-ink">{title}</p>
      <p className="m-sub mt-1 text-ink-2">{body}</p>
      {href && label && (
        <Link href={href} className="m-press mt-3 inline-block text-lime-text underline underline-offset-4">{label}</Link>
      )}
    </div>
  );

  if (!v.found) {
    return (
      <MemberShell {...shell}>
        {Back}
        <h1 className="m-title mb-4 text-ink">Bestie Pass</h1>
        <Card title="This link isn&rsquo;t working" body="Ask your host to send it again." href="/" label="Go home" />
      </MemberShell>
    );
  }

  const host = v.host_name || "Your host";
  const freeNote = bestieFreeFirstNote(
    v.free_first_count ?? 0,
    (v.free_first_fee_cents ?? 0) > 0 ? formatMoney(v.free_first_fee_cents ?? 0, v.currency ?? "PHP") : null,
  );

  return (
    <MemberShell {...shell}>
      {Back}
      <h1 className="m-title mb-1 text-ink">Bestie Pass</h1>
      <p className="m-sub mb-4 text-ink-2">{host} has a seat for you.</p>

      <section className="m-card mb-4 p-4" data-testid="bestie-join">
        <p className="text-[15px] font-semibold leading-5 text-ink">{v.class_name}</p>
        <p className="m-sub text-ink-2"><span className="num">{v.class_when}</span></p>
        <p className="m-micro mt-1 text-ink-3">
          A group of <span className="num">{v.group_size}</span> · <span className="num">{v.seats_left}</span>{" "}
          {v.seats_left === 1 ? "seat" : "seats"} left to claim
        </p>
      </section>

      {v.mine ? (
        <div className="space-y-3">
          <Card title="You&rsquo;re in"
                body={student?.verified ? "Your seat is booked. See you in class." : "Your seat is booked. Please bring your student ID, we check it at the front desk."}
                href="/" label="See your classes" />
          {student && <StudentIdStep status={student} school={student.school ?? ""} schools={schools} />}
        </div>
      ) : !v.open ? (
        <Card title="This class is closed" body="It has already started or is no longer running." />
      ) : v.already_booked ? (
        <Card title="You&rsquo;re already booked on this class" body="You don&rsquo;t need a Bestie seat for it." href="/" label="See your classes" />
      ) : (v.seats_left ?? 0) < 1 ? (
        <Card title="Every seat has been claimed" body={`Ask ${host} if there is room in another group.`} />
      ) : !v.waiver_ok ? (
        <div className="m-card p-5">
          <p className="text-[16px] font-semibold text-ink">Sign the waiver first</p>
          <p className="m-sub mt-1 text-ink-2">
            Everyone signs the studio waiver before claiming a seat. It takes a minute, then come back to this link.
          </p>
          <Link href="/waiver" className="m-press mt-3 inline-block text-lime-text underline underline-offset-4">
            Sign the waiver
          </Link>
        </div>
      ) : (
        <div className="space-y-3">
          <div className="m-card p-4">
            <p className="m-sub text-ink-2">
              Your seat is already paid for by {host}. Please bring your student ID, we check it at the front desk
              before class.
            </p>
            {freeNote && <p className="m-sub mt-2 text-ink" data-testid="bestie-free-note">{freeNote}</p>}
          </div>
          {/* 1 (e) and 5 (e): waiver, then the student ID, then claim. Once a
              photo has been sent they can claim at once, whatever the answer. */}
          {student && <StudentIdStep status={student} school={student.school ?? ""} schools={schools} />}
          {(!student || studentStepDone(student)) && <ClaimForm token={params.token} doneHref={here} />}
        </div>
      )}
    </MemberShell>
  );
}
