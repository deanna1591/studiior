import Link from "next/link";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { Icon } from "@/components/member/icons";
import { fmtTime } from "@/lib/time";
import { formatMoney } from "@/lib/format-money";
import { groupByStudioDay } from "@/lib/schedule-order";
import { BestieForm, ShareLink, PayDifferenceForm, CancelGroupForm, type BestieDay } from "./forms";
import {
  bestieMoneyLines, bestieTag, bestieAuthLinks, BESTIE_SIGNED_OUT, BESTIE_NOT_ON, BESTIE_TAG_COOKIE,
  bestiePayButton, bestieHeadsupLines,
  type BestieMoney,
} from "@/lib/bestie";
import { cookies } from "next/headers";
import { currentUserId } from "@/lib/auth";
import { buyStudio } from "@/lib/buy-plans";
import BuyFrame from "../buy/frame";
import FlyerTag from "./flyer-tag";
import { accentSolid } from "@/lib/accent-pair";
import { StudentIdStep } from "./student-step";
import { studentStepDone, type StudentStatus } from "@/lib/student-id-words";

export const dynamic = "force-dynamic";

type Offer = {
  on: boolean; currency?: string; price_pair_cents?: number; price_group_cents?: number;
  regular_cents?: number | null; ends_on?: string | null; waiver_ok?: boolean; online?: boolean;
  credit_cents?: number;
  classes?: { id: string; name: string; starts_at: string; instructor: string; free: number }[];
};
type Group = {
  id: string; status: string; class_name: string; starts_at: string; class_when: string;
  occurrence_id: string; group_size: number; amount_cents: number; currency: string;
  share_url: string | null; seats_left: number; claimed: { name: string; is_host: boolean }[];
};

/**
 * Decision 151, build 1 — the Bestie Pass page. Prices, pick a class, pick a
 * group size, pay for everyone in one checkout. The host's paid groups sit on
 * top with their share link. The classes arrive ordered by start then id from
 * bestie_offer and are grouped by studio day through lib/schedule-order.mjs.
 */
export default async function BestiePass({ searchParams }: { searchParams?: { from?: string | string[] } }) {
  // Decision 151, build 4: the flyer tag, from the link or its backup cookie.
  const linkTag = bestieTag(searchParams?.from);
  const tag = linkTag ?? bestieTag(cookies().get(BESTIE_TAG_COOKIE)?.value);

  // 7 (g): signed out, the offer in words and the two ways in. No prices, and
  // nothing read beyond the studio's public name and logo.
  if (!(await currentUserId())) {
    const studio = await buyStudio();
    const links = bestieAuthLinks(tag);
    return (
      <BuyFrame studio={studio} title={BESTIE_SIGNED_OUT.title}>
        {linkTag && <FlyerTag />}
        <div className="m-card p-5" data-testid="bestie-signed-out">
          <p className="text-[16px] font-semibold leading-6 text-ink">{BESTIE_SIGNED_OUT.lead}</p>
          <ul className="mt-3 space-y-2">
            {BESTIE_SIGNED_OUT.points.map((p, i) => <li key={i} className="m-sub text-ink-2">{p}</li>)}
          </ul>
          <Link href={links.signup} data-testid="bestie-signup"
                className="m-press mt-4 block rounded-2xl px-4 py-3 text-center text-[16px] font-semibold"
                style={accentSolid()}>
            {BESTIE_SIGNED_OUT.signup}
          </Link>
          <Link href={links.login} data-testid="bestie-login"
                className="m-press mt-3 block text-center text-lime-text underline underline-offset-4">
            {BESTIE_SIGNED_OUT.login}
          </Link>
        </div>
      </BuyFrame>
    );
  }

  const { ctx, supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } =
    await memberScreen();
  const shell = { openOffers, memberName, avatarUrl, studioName, logoUrl, preset, accent };
  // Saved once per member; a repeat changes nothing. A hiccup here never blocks the page.
  if (tag) await supabase.rpc("bestie_note_source", { p_studio_id: ctx.studioId, p_tag: tag });

  const [{ data: offerRaw }, { data: groupsRaw }, { data: studentRaw }, { data: moneyRaw }, { data: schoolsRaw }] = await Promise.all([
    supabase.rpc("bestie_offer", { p_studio_id: ctx.studioId }),
    supabase.rpc("bestie_my_groups", { p_studio_id: ctx.studioId }),
    // Decision 151, build 2: the host's own student ID state.
    supabase.rpc("student_my_status", { p_studio_id: ctx.studioId }),
    // Decision 151, build 3: the cut-off, the settled price and what is owed.
    supabase.rpc("bestie_group_money", { p_studio_id: ctx.studioId }),
    // Build 5: the studio's school list for the dropdown. Empty means a text box.
    supabase.rpc("student_schools", { p_studio_id: ctx.studioId }),
  ]);
  const schools = Array.isArray(schoolsRaw) ? (schoolsRaw as unknown as string[]) : null;
  const moneyOf = new Map<string, BestieMoney>(
    ((Array.isArray(moneyRaw) ? moneyRaw : []) as unknown as BestieMoney[]).map((m) => [m.id, m]));
  const student = (studentRaw ?? null) as unknown as StudentStatus | null;
  const offer = (offerRaw ?? { on: false }) as unknown as Offer;
  const groups = ((groupsRaw ?? []) as unknown as Group[]);
  const currency = offer.currency ?? "PHP";

  const days: BestieDay[] = groupByStudioDay(offer.classes ?? [], { timeZone: ctx.timeZone, id: (c: { id: string }) => c.id })
    .map((d: { key: string; label: string; items: NonNullable<Offer["classes"]> }) => ({
      key: d.key, label: d.label,
      items: d.items.map((c) => ({
        id: c.id, name: c.name, instructor: c.instructor, free: c.free,
        time: fmtTime(c.starts_at, ctx.timeZone, ctx.timeFormat),
      })),
    }));

  const endsLabel = offer.ends_on
    ? new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "long", timeZone: "UTC" })
        .format(new Date(`${offer.ends_on}T00:00:00Z`))
    : null;

  const Back = (
    <Link href="/" className="m-sub m-press mb-3 inline-flex items-center gap-1 text-ink-2">
      <Icon name="chevron-left" size={16} /> Home
    </Link>
  );

  const MyGroups = groups.length > 0 && (
    <section className="mb-5 space-y-3">
      {groups.map((g) => (
        <div key={g.id} className="m-card p-4" data-testid="bestie-group">
          <p className="m-micro text-ink-3">Your Bestie group</p>
          <p className="mt-0.5 text-[15px] font-semibold leading-5 text-ink">{g.class_name}</p>
          <p className="m-sub text-ink-2"><span className="num">{g.class_when}</span></p>
          {g.status === "credited" ? (
            <p className="m-sub mt-2 text-ink-2">
              This class filled before your payment arrived, so your{" "}
              <span className="num">{formatMoney(g.amount_cents, g.currency)}</span> is on your account as studio credit.
            </p>
          ) : (
            <>
              <ul className="mt-2 divide-y divide-line">
                {g.claimed.map((c, i) => (
                  <li key={i} className="flex items-center justify-between py-2 text-[14px] text-ink">
                    <span>{c.name}</span>
                    <span className="m-micro text-ink-3">{c.is_host ? "You" : "Claimed"}</span>
                  </li>
                ))}
                {Array.from({ length: g.seats_left }).map((_, i) => (
                  <li key={`h${i}`} className="flex items-center justify-between py-2 text-[14px] text-ink-3">
                    <span>Seat held</span>
                    <span className="m-micro">Waiting for a bestie</span>
                  </li>
                ))}
              </ul>
              {g.share_url && g.seats_left > 0 && (
                <div className="mt-3">
                  <p className="m-micro mb-1 text-ink-3">Send this link to your besties</p>
                  <ShareLink url={g.share_url}
                             text={`Join my Bestie Pass class at ${studioName}: ${g.class_name}, ${g.class_when}. Claim your seat here:`} />
                </div>
              )}
              <p className="m-micro mt-2 text-ink-3">
                Each bestie signs in or creates an account, signs the waiver and claims a seat.
                Everyone brings a student ID. We check it at the front desk.
              </p>
              {/* Decision 151, build 3: the cut-off, the settled price, the difference. */}
              {(() => {
                const m = moneyOf.get(g.id);
                if (!m) return null;
                const fmt = (c: number) => formatMoney(c, g.currency);
                const heads = bestieHeadsupLines(m);
                return (
                  <div className="mt-3 border-t border-line pt-3" data-testid="bestie-money">
                    {/* Build 6 (9 (e)): the heads-up, with the same lines as the email. */}
                    {heads.length > 0 && (
                      <div className="mb-3 rounded-xl border border-line-2 p-3" data-testid="bestie-headsup">
                        <p className="text-[14px] font-semibold leading-5 text-ink">
                          What happens on {m.headsup?.cutoff_when} if nothing changes
                        </p>
                        {heads.map((line, i) => <p key={i} className="m-sub mt-1 text-ink-2">{line}</p>)}
                      </div>
                    )}
                    {bestieMoneyLines(m, fmt).map((line, i) => (
                      <p key={i} className={`m-sub ${i === 0 ? "text-ink" : "mt-1 text-ink-2"}`}>{line}</p>
                    ))}
                    {m.settled && m.owed_cents > 0 && m.can_pay && (
                      <PayDifferenceForm groupId={g.id} label={bestiePayButton(m, fmt)} />
                    )}
                    {m.can_cancel && <CancelGroupForm groupId={g.id} amountText={fmt(g.amount_cents)} />}
                  </div>
                );
              })()}
            </>
          )}
        </div>
      ))}
    </section>
  );

  if (!offer.on) {
    return (
      <MemberShell {...shell}>
        {Back}
        <h1 className="m-title mb-4 text-ink">Bestie Pass</h1>
        {MyGroups}
        {/* 7 (h): off, before the first day or after the last. Never an error. */}
        <div className="m-card p-5 text-center" data-testid="bestie-not-on">
          <p className="text-[16px] font-semibold text-ink">{BESTIE_NOT_ON.title}</p>
          <p className="m-sub mt-1 text-ink-2">{BESTIE_NOT_ON.body}</p>
          <Link href={BESTIE_NOT_ON.href} data-testid="bestie-book"
                className="m-press mt-4 inline-block rounded-2xl px-5 py-2.5 text-[15px] font-semibold"
                style={accentSolid()}>
            {BESTIE_NOT_ON.button}
          </Link>
        </div>
      </MemberShell>
    );
  }

  return (
    <MemberShell {...shell}>
      {Back}
      <h1 className="m-title mb-1 text-ink">Bestie Pass</h1>
      <p className="m-sub mb-4 text-ink-2">
        For students. Book one class together, 2 to 6 of you, and each of you pays less.
      </p>
      {MyGroups}

      <section className="m-card mb-4 p-4" data-testid="bestie-prices">
        <ul className="divide-y divide-line">
          <li className="flex items-baseline justify-between gap-3 py-2">
            <span className="text-[14px] text-ink">2 students</span>
            <span className="text-[14px] text-ink"><span className="num font-semibold">{formatMoney(offer.price_pair_cents ?? 0, currency)}</span> each</span>
          </li>
          <li className="flex items-baseline justify-between gap-3 py-2">
            <span className="text-[14px] text-ink">3 to 6 students</span>
            <span className="text-[14px] text-ink"><span className="num font-semibold">{formatMoney(offer.price_group_cents ?? 0, currency)}</span> each</span>
          </li>
          {offer.regular_cents ? (
            <li className="flex items-baseline justify-between gap-3 py-2">
              <span className="text-[14px] text-ink-3">Regular price</span>
              <span className="num text-[14px] text-ink-3 line-through" data-testid="bestie-regular">{formatMoney(offer.regular_cents, currency)}</span>
            </li>
          ) : null}
        </ul>
        <p className="m-micro mt-2 text-ink-3">
          Bestie Pass takes the place of the free first class. Please bring your student IDs.
          {endsLabel ? ` On sale until ${endsLabel}.` : ""}
        </p>
      </section>

      {!offer.online ? (
        <div className="m-card p-4">
          <p className="m-sub text-ink-2">Online payment isn&rsquo;t set up yet. Please ask at the front desk.</p>
        </div>
      ) : !offer.waiver_ok ? (
        <div className="m-card p-4">
          <p className="text-[15px] font-semibold text-ink">Sign the waiver first</p>
          <p className="m-sub mt-1 text-ink-2">You take the first seat in your group, so we need your waiver before you pay.</p>
          <Link href="/waiver" className="m-press mt-2 inline-block text-lime-text underline underline-offset-4">Sign the waiver</Link>
        </div>
      ) : (
        // Decision 151, 1 (e) and 5 (e): waiver, then the student ID, then pay.
        // Once a photo has been sent the host can pay at once, whatever the answer.
        <div className="space-y-4">
          {student && <StudentIdStep status={student} school={student.school ?? ""} schools={schools} />}
          {(!student || studentStepDone(student)) && (
            <BestieForm days={days} currency={currency} creditCents={offer.credit_cents ?? 0}
                        offer={{ price_pair_cents: offer.price_pair_cents, price_group_cents: offer.price_group_cents, regular_cents: offer.regular_cents }} />
          )}
        </div>
      )}
    </MemberShell>
  );
}
