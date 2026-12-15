"use client";

import GrowthSuggestion, { type ScheduleGrowth } from "@/components/schedule/growth-suggestion";
import { useEffect, useState, useTransition } from "react";
import { republishShift, openShift, setAlwaysRuns, setDayTier } from "@/app/staff/roster/actions";
import { classPopup, type ClassPopup, type CurrentStaffing } from "@/app/staff/schedule/actions";
import { usePopupSwitch } from "@/components/schedule/use-popup-switch";
import { alwaysRunsOutcome, dayTierOutcome } from "@/lib/popup-switch";
import { assignOccurrencesForPeriod, cancelOccurrencesForPeriod, studioCancelPrivate } from "@/app/staff/schedule/actions";
import RunAnyway from "@/components/staff/run-anyway";
import type { AssignCandidate } from "@/lib/assign";
import FreeFirstCard, { type FreeFirstCardState } from "@/components/schedule/free-first";
import VisibilityCard from "@/components/schedule/visibility";
import CreatorSessionCard from "@/components/schedule/creator-session";
import ClassTypeCard from "@/components/schedule/class-type";
import { canChangeType } from "@/lib/class-type-change";

export type BlockFacts = {
  id: string;
  title: string;
  when: string;
  /** The clicked class's studio-local weekday ("Thursday"), for scope labels. */
  weekday: string;
  instructorId: string | null;
  instructorName: string | null;
  bookedCount: number;
  capacity: number;
  waitlistCount: number;
  staffing: "assigned" | "open" | "pending_approval";
  pendingApplications: number;
  /** Decision 47: a cancelled class keeps showing; its panel is read-only. */
  cancelled?: boolean;
  cancellationCause?: string | null;
  cancellationReason?: string | null;
  /** Decision 30 amendment (b) follow-up: the per-class free-first state (from
   *  schedule_range's effective_free_first), for the "Open to first-timers"
   *  card. Null when the studio does not use free first classes. */
  freeFirst?: FreeFirstCardState | null;
  /** Decision 91: hidden from the member side (set_occurrence_visibility). */
  hidden?: boolean;
  /** Decision 116: a private session (always hidden; cancelled with the private tools). */
  isPrivate?: boolean;
  /** Decision 106(a): the live growth suggestion for this class. */
  growth?: ScheduleGrowth | null;
  /** Decision 91: whether this class is core, for the hide-confirm warning. */
  isCore?: boolean;
  /** Decision 21 amendment: the effective tier ('core'|'flex'|'always'), for the
   *  "Runs regardless of bookings" switch (shown only on a flex or always class). */
  tier?: string | null;
  /** Decision 21 amendment: the class is committed (decided) — locks the switch. */
  committed?: boolean;
  /** Decision 21 amendment: the class start, in ms — locks the switch once past. */
  startsAtMs?: number;
  /** Decision 21 amendment: the studio runs guarantees or flex, so the tier and
   *  the "Runs regardless" switch are relevant. */
  showTier?: boolean;
  /** Decision 147 part 4: "As core it costs ₱400 even if nobody comes." */
  coreCost?: string | null;
};

/**
 * The staffing control, inline over the calendar block (Decision 42a). Assign or
 * unassign an instructor for a SCOPE — just this class, every week this month,
 * or until a date — without leaving the week. Every occurrence is written
 * through the single-occurrence path (assign_occurrences_for_period →
 * reassign_occurrence / move_occurrence), so Decision 38's confirmation request,
 * the double-booking constraints and the audit all apply; a clash is skipped and
 * named. The series template is never touched. "Unassigned" at the top of the
 * dropdown opens the class as a shift (Decision 17).
 *
 * A bottom SHEET below 768, a floating PANEL at 768+; both over a backdrop that
 * closes on click or Escape.
 */
export default function BlockPanel({
  facts, canManage, rosterHref, confirmationsOn = false, freeFirstEnabled = false,
  onAssigned, onUnassigned, onFreeFirstChange, onVisibilityChange, onTierChange, onClose,
}: {
  facts: BlockFacts;
  canManage: boolean;
  rosterHref: string;
  // Decision 58: the studio's assignment_confirmations. When off there is no ask
  // to suppress, so the "already confirmed" bypass tick is not shown.
  confirmationsOn?: boolean;
  // Decision 30 amendment (b) follow-up: the studio's free_first_class_enabled.
  // The "Open to first-timers" card is shown only when on.
  freeFirstEnabled?: boolean;
  onAssigned: (instructorId: string, instructorName: string) => void;
  onUnassigned: () => void;
  onFreeFirstChange?: (s: FreeFirstCardState) => void;
  onVisibilityChange?: (hidden: boolean) => void;
  /** Decision 126 (c): a tier switch ticked ('always' | 'core' | 'flex'), or
   *  null when the server refused and the block goes back to what it was. */
  onTierChange?: (tier: string | null) => void;
  onClose: () => void;
}) {
  const [candidates, setCandidates] = useState<AssignCandidate[] | null>(null);
  // The occurrence's current staffing, fetched with the candidates so the header
  // and the dropdown read the SAME row. Until it lands, fall back to the click
  // snapshot so nothing is blank.
  const [live, setLive] = useState<CurrentStaffing | null>(null);
  // Decision 46: under the switch, a not-available entry reads "(not available)".
  const [requiresAvail, setRequiresAvail] = useState(false);
  // Decision 134: while the class is a creator session its visibility is fixed
  // (hidden), so the Visible card is not offered; the creator card says why.
  const [creatorOn, setCreatorOn] = useState<{ id: string; on: boolean } | null>(null);
  // Decision 126 (c): everything the popup reads when it opens, from ONE call
  // (the coach list, the current staffing, the creator card, the class types).
  const [popup, setPopup] = useState<{ id: string; data: ClassPopup } | null>(null);
  const loaded = popup?.id === facts.id ? popup.data : null;
  const isCreator = creatorOn?.id === facts.id && creatorOn.on;
  const eff = {
    instructorId: live ? live.instructorId : facts.instructorId,
    instructorName: live ? live.instructorName : facts.instructorName,
    staffing: live ? live.staffing : facts.staffing,
    bookedCount: live ? live.bookedCount : facts.bookedCount,
    capacity: live ? live.capacity : facts.capacity,
    waitlistCount: live ? live.waitlistCount : facts.waitlistCount,
  };
  const assigned = eff.staffing === "assigned";
  const [loadError, setLoadError] = useState<string | null>(null);
  const [who, setWho] = useState("");                    // "" nothing, "__open" unassign, else instructor id
  const [scope, setScope] = useState<"one" | "month" | "until">("one");
  const [until, setUntil] = useState("");
  const [confirmed, setConfirmed] = useState(true);      // Decision 38 bypass, ticked by default
  const [showAll, setShowAll] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [pending, start] = useTransition();

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  useEffect(() => {
    if (!canManage) return;
    let alive = true;
    classPopup(facts.id).then((r) => {
      if (!alive) return;
      if ("error" in r) setLoadError(r.error);
      else {
        setCandidates(r.candidates); setLive(r.current); setRequiresAvail(r.requiresAvailability);
        setPopup({ id: facts.id, data: r });
        setCreatorOn({ id: facts.id, on: !!r.creator?.creator_campaign_id });
      }
    });
    return () => { alive = false; };
  }, [facts.id, canManage]);

  // 42a amendment (b): the current instructor is INCLUDED and defaulted to, so a
  // scope can be applied to the same person without re-choosing them. They lead
  // "Qualified and available", labelled "(current)".
  const choices = candidates ?? [];
  const current = choices.find((c) => c.id === eff.instructorId) ?? null;
  const others = choices.filter((c) => c.id !== eff.instructorId);
  const primary = others.filter((c) => c.qualified && c.free);
  const rest = others.filter((c) => !(c.qualified && c.free));
  // Default the dropdown to the current instructor once the candidates arrive.
  useEffect(() => {
    if (candidates && assigned && eff.instructorId && who === "") setWho(eff.instructorId);
  }, [candidates, assigned, eff.instructorId, who]);
  useEffect(() => {
    if (candidates && !assigned && primary.length === 0 && rest.length > 0) setShowAll(true);
  }, [candidates, assigned, primary.length, rest.length]);
  const sameAsCurrent = assigned && who === eff.instructorId;
  const wd = facts.weekday ? `${facts.weekday}s` : "classes";
  const buttonText = who === "__open"
    ? "Unassign"
    : sameAsCurrent
      ? (scope === "month" ? `Apply to ${wd} this month` : scope === "until" ? "Apply until…" : "Assign")
      : "Assign";
  const buttonDisabled = pending || (sameAsCurrent && scope === "one");

  const label = (c: AssignCandidate) => {
    const bits: string[] = [];
    if (!c.qualified) bits.push("not down to teach this");
    // Under Decision 46's switch, "not available" is a real state (no hours on
    // file is unavailable); otherwise it is the softer "outside the hours".
    if (!c.free) bits.push(requiresAvail ? "not available" : "outside the hours they gave us");
    return bits.length ? ` — ${bits.join(", ")}` : "";
  };

  const unassigning = who === "__open";
  const submit = () => {
    if (!who) { setMsg({ ok: false, text: "Pick an instructor, or Unassigned." }); return; }
    if (scope === "until" && !until) { setMsg({ ok: false, text: "Pick a date to assign until." }); return; }
    const fd = new FormData();
    fd.set("occurrence_id", facts.id);
    fd.set("instructor_id", unassigning ? "" : who);
    fd.set("scope", scope);
    if (scope === "until") fd.set("until", until);
    if (confirmed && !unassigning && confirmationsOn) fd.set("confirmed", "on");
    setMsg(null);
    start(async () => {
      const r = await assignOccurrencesForPeriod(null, fd);
      if (r?.ok) {
        setMsg({ ok: true, text: r.message });
        if (unassigning) onUnassigned();
        else {
          const name = choices.find((c) => c.id === who)?.display_name ?? "them";
          onAssigned(who, name);
        }
      } else {
        setMsg({ ok: false, text: r?.message ?? "That could not be done." });
      }
    });
  };

  const doRepublish = () => {
    const fd = new FormData();
    fd.set("occurrence_id", facts.id);
    setMsg(null);
    start(async () => {
      const r = await republishShift(null, fd);
      if (r) setMsg({ ok: r.ok, text: r.message });
    });
  };

  const ScopeRadio = ({ value, children }: { value: "one" | "month" | "until"; children: React.ReactNode }) => (
    <label className="flex items-center gap-1.5 text-[12.5px] text-ink">
      <input type="radio" name="scope" checked={scope === value} onChange={() => setScope(value)} />
      {children}
    </label>
  );

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center md:items-center"
         role="dialog" aria-modal="true" aria-label={facts.title}>
      <button aria-label="Close" onClick={onClose} className="absolute inset-0 bg-black/30" />
      <div className="relative w-full max-h-[85vh] overflow-y-auto rounded-t-2xl border border-line
                      bg-surface p-4 shadow-xl md:w-[400px] md:rounded-2xl">
        <div className="mx-auto mb-2 h-1 w-9 rounded-full bg-line-2 md:hidden" aria-hidden />

        <div className="flex items-start justify-between gap-3">
          <div className="min-w-0">
            <p className="truncate text-[15px] font-semibold leading-5 text-ink">{facts.title}</p>
            <p className="num mt-0.5 text-[12.5px] leading-[18px] text-ink-2">{facts.when}</p>
            {facts.hidden && (
              <span className="mt-1.5 inline-flex items-center rounded-full border border-line bg-paper px-2 py-0.5 text-[11px] font-semibold leading-4 text-ink-2">
                Hidden
              </span>
            )}
          </div>
          <button onClick={onClose} className="shrink-0 rounded-lg px-2 py-1 text-[12px] text-ink-3 hover:text-ink">
            Close
          </button>
        </div>

        {facts.cancelled ? (
          <div className="mt-2 border-l-[3px] bg-coral-tint px-3 py-2 text-[13px] leading-[19px] text-ink"
               style={{ borderLeftColor: "var(--coral)" }} role="status">
            <p className="font-medium">This class is cancelled — {causeLabel(facts.cancellationCause)}.</p>
            {facts.cancellationReason && <p className="mt-0.5 text-ink-2">“{facts.cancellationReason}”</p>}
            <p className="mt-0.5 text-ink-2">It stays on the schedule so the gap is visible.</p>
            {canManage && facts.cancellationCause === "unmet_minimum" && (facts.startsAtMs ?? 0) > Date.now() && (
              <RunAnyway occurrenceId={facts.id} className="mt-2" />
            )}
          </div>
        ) : (
          <p className="mt-2 text-[13px] leading-[19px] text-ink-2">
            {assigned
              ? <>{eff.instructorName ?? "An instructor"} is teaching it.</>
              : <span className="font-medium text-ink">Nobody is teaching it.</span>}
            {" · "}
            <span className="num text-ink">{eff.bookedCount}/{eff.capacity}</span> booked
            {eff.waitlistCount > 0 && <> · <span className="num">+{eff.waitlistCount}</span> waiting</>}
            {facts.pendingApplications > 0 && <> · <span className="num">{facts.pendingApplications}</span> applied</>}
          </p>
        )}

        {canManage && !facts.cancelled && facts.growth && (
          <GrowthSuggestion growth={facts.growth} coach={facts.instructorName?.split(" ")[0] ?? null}
                            budget={facts.growth.budget ?? null} />
        )}

        {canManage && !facts.cancelled && !facts.isPrivate && (
          <div className="mt-3 border-t border-line pt-3">
            {msg && (
              <p className={`mb-2 text-[12.5px] leading-[18px] ${msg.ok ? "text-ink-2" : "text-coral-deep"}`}>
                {msg.text}
              </p>
            )}
            {loadError ? (
              <p className="text-[12.5px] leading-[18px] text-coral-deep">{loadError}</p>
            ) : candidates === null ? (
              <p className="text-[12.5px] leading-[18px] text-ink-3">Finding who could teach it…</p>
            ) : (
              <>
                <select value={who} onChange={(e) => setWho(e.target.value)} aria-label="Assign to"
                        className="w-full rounded-lg border border-line-2 bg-paper px-2.5 py-1.5 text-[13px] text-ink">
                  {!assigned && <option value="">Assign someone…</option>}
                  <option value="__open">Unassigned — open it as a shift</option>
                  {/* The current instructor always appears and is defaulted to,
                      even when the candidate list is empty — so a scope can be
                      applied to them without re-choosing (42a amendment b). */}
                  {(current || primary.length > 0 || (assigned && eff.instructorId)) && (
                    <optgroup label="Qualified and available">
                      {current
                        ? <option key={current.id} value={current.id}>{current.display_name} (current)</option>
                        : assigned && eff.instructorId
                          ? <option key={eff.instructorId} value={eff.instructorId}>{eff.instructorName ?? "The instructor"} (current)</option>
                          : null}
                      {primary.map((c) => <option key={c.id} value={c.id}>{c.display_name}</option>)}
                    </optgroup>
                  )}
                  {showAll && rest.length > 0 && (
                    <optgroup label="Everyone else">
                      {rest.map((c) => <option key={c.id} value={c.id}>{c.display_name}{label(c)}</option>)}
                    </optgroup>
                  )}
                </select>
                {!showAll && rest.length > 0 && (
                  <button type="button" onClick={() => setShowAll(true)}
                          className="mt-1.5 text-[12px] text-ink-3 underline underline-offset-4 hover:text-ink">
                    Show all {choices.length}
                  </button>
                )}

                {/* Scope — just this class, the month, or until a date. */}
                <div className="mt-3 flex flex-wrap items-center gap-x-4 gap-y-1.5">
                  <ScopeRadio value="one">Just this class</ScopeRadio>
                  <ScopeRadio value="month">Every {facts.weekday || "week"} this month</ScopeRadio>
                  <ScopeRadio value="until">Until…</ScopeRadio>
                  {scope === "until" && (
                    <input type="date" value={until} onChange={(e) => setUntil(e.target.value)}
                           aria-label="Assign until"
                           className="num rounded-lg border border-line-2 bg-paper px-2 py-1 text-[12.5px] text-ink" />
                  )}
                </div>

                {/* Decision 38 bypass — ticked by default, hidden when
                    unassigning or when the studio has confirmations off. */}
                {!unassigning && confirmationsOn && (
                  <label className="mt-2.5 flex items-start gap-2 text-[12.5px] leading-[18px] text-ink-2">
                    <input type="checkbox" checked={confirmed} onChange={(e) => setConfirmed(e.target.checked)} className="mt-0.5" />
                    <span>Already confirmed with the instructor — don&rsquo;t ask them</span>
                  </label>
                )}

                <div className="mt-3 flex items-center gap-2">
                  <button onClick={submit} disabled={buttonDisabled}
                          className="rounded-lg bg-lime px-3 py-1.5 text-[13px] font-medium text-ink disabled:opacity-60">
                    {pending ? "…" : buttonText}
                  </button>
                  {!assigned && (
                    <button onClick={doRepublish} disabled={pending}
                            className="rounded-lg border border-line-2 bg-surface px-3 py-1.5 text-[12.5px] text-ink-2 disabled:opacity-60">
                      Email qualified instructors again
                    </button>
                  )}
                </div>

                {/* The deliberate "take off + tell them why" path (Decision 17),
                    for a single class — kept beside the scope control. */}
                {assigned && <OpenAsShift occurrenceId={facts.id} instructorName={eff.instructorName}
                                          onDone={onUnassigned} onMsg={setMsg} pending={pending} start={start} />}
              </>
            )}
          </div>
        )}

        {/* Decision 30 amendment (b) follow-up: "Open to first-timers" for this
            class, between "Or open it as a shift" and "Open the full roster".
            Front desk and up; hidden when the studio does not use free first
            classes. The popup stays open across a change. */}
        {canManage && freeFirstEnabled && !facts.cancelled && facts.freeFirst && (
          <FreeFirstCard occurrenceId={facts.id} initial={facts.freeFirst} onChange={onFreeFirstChange} />
        )}

        {/* Decision 21 amendment: "Runs regardless of bookings" for a flex class.
            Shown on a flex or already-always class when the studio runs flex or
            guarantees; locked once the class is decided or has started. */}
        {/* Decision 134 (a): not on a creator session, which is always flex. */}
        {canManage && !facts.cancelled && facts.showTier && !isCreator
          && (facts.tier === "flex" || facts.tier === "always") && (
          <AlwaysRunsCard occurrenceId={facts.id} onTierChange={onTierChange}
                          on={facts.tier === "always"}
                          coreCost={facts.coreCost}
                          locked={!!facts.committed || (facts.startsAtMs != null && facts.startsAtMs <= Date.now())} />
        )}

        {/* Decision 21(b): the day tier switch (core today / flex today). Shown on
            any schedulable class when the studio runs flex or guarantees. */}
        {canManage && !facts.cancelled && facts.showTier && !isCreator
          && !(facts.committed || (facts.startsAtMs != null && facts.startsAtMs <= Date.now())) && (
          <DayTierCard occurrenceId={facts.id} isCore={!!facts.isCore} coreCost={facts.coreCost} onTierChange={onTierChange} />
        )}

        {/* Decision 91: take this class off the member side without cancelling. */}
        {canManage && !facts.cancelled && !facts.isPrivate && !isCreator && (
          <VisibilityCard occurrenceId={facts.id} hidden={!!facts.hidden}
                          isCore={!!facts.isCore} onChange={onVisibilityChange} />
        )}

        {/* Decision 134: a creator session (shows only when the studio has a campaign). */}
        {canManage && !facts.cancelled && !facts.isPrivate && loaded?.creator && (
          <CreatorSessionCard occurrenceId={facts.id} info={loaded.creator} hidden={!!facts.hidden}
                              onChange={onVisibilityChange}
                              onState={(on) => setCreatorOn({ id: facts.id, on })} />
        )}

        {/* Decision 42 (c): change class type for this class only (scheduled, not started). */}
        {canManage && canChangeType({ cancelled: facts.cancelled, isPrivate: facts.isPrivate, startsAtMs: facts.startsAtMs }) && (
          loaded ? <ClassTypeCard occurrenceId={facts.id} types={loaded.classType} />
            : loadError ? <ClassTypeCard occurrenceId={facts.id} types={{ error: "This class could not be read." }} />
            : null
        )}

        <div className="mt-3 border-t border-line pt-3">
          <a href={rosterHref} className="text-[13px] text-ink underline decoration-line-2 underline-offset-4 hover:decoration-ink">
            Open the full roster →
          </a>
        </div>

        {/* Decision 47: cancel this class (or the rest of its weekday this month). */}
        {canManage && !facts.cancelled && !facts.isPrivate && (
          <CancelClass facts={{ ...facts, instructorId: eff.instructorId, bookedCount: eff.bookedCount }}
                       onCancelled={onUnassigned} onClose={onClose} />
        )}
        {canManage && !facts.cancelled && facts.isPrivate && (
          <CancelPrivate occurrenceId={facts.id} onDone={onClose} />
        )}
      </div>
    </div>
  );
}

function causeLabel(cause?: string | null): string {
  switch (cause) {
    case "no_instructor": return "no instructor was available";
    case "studio_fault": return "the studio's own reason";
    case "force_majeure": return "beyond anyone's control";
    case "unmet_minimum": return "it did not reach its minimum";
    case "closure": return "the studio was closed";
    default: return "cancelled";
  }
}

/**
 * Decision 21 amendment — "Runs regardless of bookings". A manager flips a flex
 * class to run regardless (guarantee_tier = always) or back to flex (null). The
 * flex flag and minimum are never touched. Locked once the class is decided or
 * has started; the card then reads "Decided at the cut-off".
 */
function AlwaysRunsCard({ occurrenceId, on, locked, coreCost, onTierChange }: {
  occurrenceId: string; on: boolean; locked: boolean; coreCost?: string | null;
  onTierChange?: (tier: string | null) => void;
}) {
  // Decision 126 (c): ticks at once; a refusal unticks it and says why.
  const sw = usePopupSwitch<boolean>(on);
  const cur = sw.shown, pending = sw.pending, msg = sw.message, err = sw.error;
  function toggle(next: boolean) {
    const fd = new FormData();
    fd.set("occurrence_id", occurrenceId);
    fd.set("on", next ? "1" : "0");
    sw.run(next, async () => alwaysRunsOutcome(await setAlwaysRuns(null, fd)), {
      optimistic: (v) => onTierChange?.(v ? "always" : "flex"),
      rollback: () => onTierChange?.(null),
    });
  }
  return (
    <div className="mt-3 border-t border-line pt-3">
      <p className="text-[13px] font-medium text-ink">Runs regardless of bookings</p>
      <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
        The class runs and the instructor is paid even if nobody books.{!on && coreCost ? ` ${coreCost.replace(/^As core it/, "It")}` : ""}
      </p>
      {locked ? (
        <p className="mt-2 text-[12px] text-ink-2">Decided at the cut-off.</p>
      ) : (
        <label className="mt-2 flex cursor-pointer items-center gap-2">
          <input type="checkbox" checked={cur} disabled={pending}
                 onChange={(e) => toggle(e.target.checked)} />
          <span className="text-[13px] text-ink">{cur ? "On" : "Off"}</span>
          {pending && <span className="text-[12px] text-ink-3">Saving…</span>}
        </label>
      )}
      {msg && (
        <p className="mt-1.5 text-[12px]" style={{ color: err ? "var(--coral-deep)" : "var(--ink-2)" }}>
          {msg}
        </p>
      )}
    </div>
  );
}

/**
 * Decision 21(b) — the day tier switch. Two one-tap buttons: make this class
 * run regardless of bookings (core today) or run only if it reaches its minimum
 * (flex today). The DB saves the original and a flip back restores it, so the
 * buttons are symmetric and the SQL decides flip-vs-restore.
 */
export function DayTierCard({ occurrenceId, isCore, coreCost, onTierChange }: {
  occurrenceId: string; isCore: boolean; coreCost?: string | null;
  onTierChange?: (tier: string | null) => void;
}) {
  // Decision 126 (c): the button ticks at once. A refusal, or the database
  // asking first (Decision 21 (h): the switch would cancel the class), puts it
  // back; nothing has changed until "Switch and cancel" is pressed.
  const sw = usePopupSwitch<boolean>(isCore);
  const core = sw.shown, pending = sw.pending, msg = sw.message, err = sw.error;
  const confirm = sw.confirm;
  const setConfirm = (_: null) => sw.dismiss();
  function set(tier: "core" | "flex", confirmCancel = false) {
    const fd = new FormData();
    fd.set("occurrence_id", occurrenceId);
    fd.set("tier", tier);
    if (confirmCancel) fd.set("confirm_cancel", "1");
    sw.run(tier === "core", async () => dayTierOutcome(await setDayTier(null, fd)), {
      optimistic: (v) => onTierChange?.(v ? "core" : "flex"),
      rollback: () => onTierChange?.(null),
    });
  }
  return (
    <div className="mt-3 border-t border-line pt-3">
      <p className="text-[13px] font-medium text-ink">Just for this class</p>
      <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
        Core runs regardless of bookings. Flex runs only if it reaches its minimum.
      </p>
      {/* Decision 147 part 4: said before the press, not after. */}
      {!core && coreCost && (
        <p className="mt-1 text-[12px] font-medium leading-[18px] text-ink" data-testid="core-cost">{coreCost}</p>
      )}
      <div className="mt-2 flex gap-2">
        <button type="button" disabled={pending || core} onClick={() => set("core")}
          className="rounded-full border border-line px-3 py-1 text-[12px] font-medium disabled:opacity-50"
          style={core ? { background: "var(--accent-chip)", color: "var(--ink)" } : undefined}>
          Core today
        </button>
        <button type="button" disabled={pending || !core} onClick={() => set("flex")}
          className="rounded-full border border-line px-3 py-1 text-[12px] font-medium disabled:opacity-50"
          style={!core ? { background: "var(--accent-chip)", color: "var(--ink)" } : undefined}>
          Flex today
        </button>
        {pending && <span className="self-center text-[12px] text-ink-3">Saving…</span>}
      </div>
      {confirm && (
        <div className="mt-2 rounded border-l-2 border-coral bg-coral-tint px-3 py-2">
          <p className="text-[12px] leading-[18px] text-ink">{confirm}</p>
          <div className="mt-2 flex gap-2">
            <button type="button" autoFocus disabled={pending} onClick={() => setConfirm(null)}
              className="rounded-full px-3 py-1 text-[12px] font-semibold disabled:opacity-50"
              style={{ background: "var(--ink)", color: "var(--surface)" }}>
              Keep as core
            </button>
            <button type="button" disabled={pending} onClick={() => set("flex", true)}
              className="rounded-full border border-line px-3 py-1 text-[12px] font-medium text-ink disabled:opacity-50">
              Switch and cancel
            </button>
          </div>
        </div>
      )}
      {msg && (
        <p className="mt-1.5 text-[12px]" style={{ color: err ? "var(--coral-deep)" : "var(--ink-2)" }}>{msg}</p>
      )}
    </div>
  );
}

/**
 * Decision 47 — cancel this class, or the rest of its studio-local weekday this
 * month. Goes through cancel_occurrences_for_period → cancel_occurrence, so
 * booked members get the §3.2 treatment and the instructor, if any, is told.
 */
/** Decision 116: the studio cancels a private — refund as credit, coach not paid. */
function CancelPrivate({ occurrenceId, onDone }: { occurrenceId: string; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("");
  const [msg, setMsg] = useState<{ ok: boolean; message: string } | null>(null);
  const [pending, start] = useTransition();
  return (
    <div className="mt-3 border-t border-line pt-3">
      {!open ? (
        <button type="button" onClick={() => setOpen(true)} className="text-[13px] text-ink underline underline-offset-4">
          Cancel this private
        </button>
      ) : (
        <div className="space-y-2">
          <p className="text-[13px] leading-[19px] text-ink-2">
            The client gets their payment back as account credit (or their pack credit) and can rebook
            free, or you can refund them from Payments. The coach is not paid.
          </p>
          <input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Reason (shown in the email)"
                 className="w-full rounded border border-line bg-surface px-3 py-2 text-[13px] text-ink" />
          <button type="button" disabled={pending}
            onClick={() => start(async () => { const r = await studioCancelPrivate(occurrenceId, reason); setMsg(r); if (r.ok) setTimeout(onDone, 1200); })}
            className="rounded px-3 py-1.5 text-[13px] font-semibold text-white" style={{ background: "var(--coral-deep)" }}>
            {pending ? "Cancelling…" : "Cancel the private"}
          </button>
          {msg && <p className="text-[13px] text-ink">{msg.message}</p>}
        </div>
      )}
    </div>
  );
}

function CancelClass({ facts, onCancelled, onClose }: {
  facts: BlockFacts; onCancelled: () => void; onClose: () => void;
}) {
  const [open, setOpen] = useState(false);
  const [cause, setCause] = useState<"no_instructor" | "studio_fault" | "force_majeure">(
    facts.instructorId ? "studio_fault" : "no_instructor");
  const [reason, setReason] = useState("");
  const [scope, setScope] = useState<"one" | "month">("one");
  const [msg, setMsg] = useState<string | null>(null);
  const [pending, start] = useTransition();
  const wd = facts.weekday ? `${facts.weekday}s` : "this weekday";
  // If the live staffing (which may arrive after mount) shows an instructor,
  // no_instructor is not a valid cause — move off it so a stale default cannot
  // be submitted against a now-staffed class (PT422).
  useEffect(() => {
    if (facts.instructorId && cause === "no_instructor") setCause("studio_fault");
  }, [facts.instructorId, cause]);

  const go = () => {
    const fd = new FormData();
    fd.set("occurrence_id", facts.id);
    fd.set("scope", scope);
    fd.set("cause", cause);
    if (reason.trim()) fd.set("reason", reason.trim());
    setMsg(null);
    start(async () => {
      const r = await cancelOccurrencesForPeriod(null, fd);
      if (r?.ok) { setMsg(r.message); onCancelled(); setTimeout(onClose, 900); }
      else setMsg(r?.message ?? "That could not be done.");
    });
  };

  return (
    <div className="mt-3 border-t border-line pt-3">
      {!open ? (
        <button type="button" onClick={() => setOpen(true)}
                className="text-[12.5px] text-coral-deep underline underline-offset-4 hover:opacity-80">
          Cancel this class
        </button>
      ) : (
        <div>
          <p className="text-[12.5px] font-medium text-ink">Why is it cancelled?</p>
          <div className="mt-1.5 flex flex-col gap-1">
            <label className="flex items-center gap-1.5 text-[12.5px] text-ink">
              <input type="radio" name="cancause" checked={cause === "no_instructor"}
                     onChange={() => setCause("no_instructor")} disabled={!!facts.instructorId} />
              No instructor available{facts.instructorId ? " (this class has one)" : ""}
            </label>
            <label className="flex items-center gap-1.5 text-[12.5px] text-ink">
              <input type="radio" name="cancause" checked={cause === "studio_fault"}
                     onChange={() => setCause("studio_fault")} />
              Studio&rsquo;s own reason
            </label>
            <label className="flex items-center gap-1.5 text-[12.5px] text-ink">
              <input type="radio" name="cancause" checked={cause === "force_majeure"}
                     onChange={() => setCause("force_majeure")} />
              Beyond anyone&rsquo;s control
            </label>
          </div>
          <input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="Add a note (optional)"
                 className="mt-2 w-full rounded-lg border border-line-2 bg-paper px-2.5 py-1.5 text-[13px] text-ink" />
          <div className="mt-2 flex flex-wrap items-center gap-x-4 gap-y-1.5">
            <label className="flex items-center gap-1.5 text-[12.5px] text-ink">
              <input type="radio" name="canscope" checked={scope === "one"} onChange={() => setScope("one")} />
              Just this class
            </label>
            <label className="flex items-center gap-1.5 text-[12.5px] text-ink">
              <input type="radio" name="canscope" checked={scope === "month"} onChange={() => setScope("month")} />
              Every {facts.weekday || "week"} this month
            </label>
          </div>
          {facts.bookedCount > 0 && (
            <p className="mt-2 text-[12px] leading-[17px] text-ink-2">
              {facts.bookedCount} {facts.bookedCount === 1 ? "member is" : "members are"} booked
              {scope === "month" ? ` across these ${wd}` : ""} — they&rsquo;ll get their credit back and an email.
            </p>
          )}
          {msg && <p className="mt-2 text-[12.5px] leading-[18px] text-ink-2">{msg}</p>}
          <div className="mt-2 flex items-center gap-2">
            <button onClick={go} disabled={pending}
                    className="rounded-lg border bg-coral-tint px-3 py-1.5 text-[12.5px] font-medium text-ink disabled:opacity-60"
                    style={{ borderColor: "var(--coral)" }}>
              {pending ? "…" : scope === "month" ? `Cancel these ${wd}` : "Cancel this class"}
            </button>
            <button type="button" onClick={() => { setOpen(false); setReason(""); }}
                    className="text-[12px] text-ink-3 hover:text-ink">Keep it</button>
          </div>
        </div>
      )}
    </div>
  );
}

function OpenAsShift({ occurrenceId, instructorName, onDone, onMsg, pending, start }: {
  occurrenceId: string; instructorName: string | null;
  onDone: () => void; onMsg: (m: { ok: boolean; text: string }) => void;
  pending: boolean; start: (cb: () => void) => void;
}) {
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("");
  const go = () => {
    if (!reason.trim()) { onMsg({ ok: false, text: "Say why — the instructor being taken off gets this." }); return; }
    const fd = new FormData();
    fd.set("occurrence_id", occurrenceId);
    fd.set("reason", reason.trim());
    start(async () => {
      const r = await openShift(null, fd);
      if (r?.ok) onDone(); else onMsg({ ok: false, text: r?.message ?? "That could not be done." });
    });
  };
  return (
    <div className="mt-3 border-t border-line pt-3">
      {!open ? (
        <button type="button" onClick={() => setOpen(true)}
                className="text-[12px] text-ink-3 underline underline-offset-4 hover:text-ink">
          Or open it as a shift and tell {instructorName ?? "them"} why
        </button>
      ) : (
        <div>
          <input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="e.g. off sick"
                 className="w-full rounded-lg border border-line-2 bg-paper px-2.5 py-1.5 text-[13px] text-ink" />
          <div className="mt-2 flex items-center gap-2">
            <button onClick={go} disabled={pending}
                    className="rounded-lg border bg-coral-tint px-3 py-1.5 text-[12.5px] font-medium text-ink disabled:opacity-60"
                    style={{ borderColor: "var(--coral)" }}>
              {pending ? "…" : "Open as a shift"}
            </button>
            <button type="button" onClick={() => { setOpen(false); setReason(""); }}
                    className="text-[12px] text-ink-3 hover:text-ink">Cancel</button>
          </div>
        </div>
      )}
    </div>
  );
}
