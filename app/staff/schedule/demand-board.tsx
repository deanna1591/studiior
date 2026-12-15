"use client";

import { useEffect, useMemo, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { hideCoreNote, coreCostNote } from "@/lib/class-plan";
import { formatMoney } from "@/lib/format-money";
import {
  DOW, RULE_LABEL, TINT_LABEL, ACTION_LABEL, hourLabel, slotLabel, tintLevel, ruleSentence, stripItems,
  outcomeLine, actionsFor, pushPrefill, doneLabel, doneSummary, doneLine, doneActions,
  atTarget, appliedThisWeek, initialTicks, splitClasses, alsoLabel, actionButtonLabel, SERIES_NOTE,
  seriesTickLabel, lateFlexLine, hiddenUntilLine, withUnhide, tierWord, alwaysRunLine,
  type DemandLayer, type DemandSlot, type DemandAction, type TintLevel, type DemandRule,
  type DemandClass, type DemandSlotClasses,
} from "@/lib/demand";
import { demandAct, loadSlotClasses } from "./demand-actions";
import { buttonClass, buttonQuietClass } from "@/components/ui";

const TINT_BG: Record<TintLevel, string> = {
  none: "var(--surface)",
  empty: "var(--coral-tint)",
  low: "var(--amber-tint)",
  mid: "color-mix(in srgb, var(--lime-tint) 45%, var(--surface))",
  fills: "var(--lime-tint)",
  high: "var(--lime)",
};
const BADGE: Record<DemandRule, { bg: string; fg: string }> = {
  make_core: { bg: "var(--lime-text)", fg: "var(--paper)" },
  promote: { bg: "var(--amber-deep)", fg: "var(--paper)" },
  flex_it: { bg: "var(--coral-deep)", fg: "var(--paper)" },
  consolidate: { bg: "var(--ink-2)", fg: "var(--paper)" },
};

function weekLabel(d: string) {
  return new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: "UTC" })
    .format(new Date(`${d}T00:00:00Z`));
}

export default function DemandBoard({ layer, currency, timeFormat, initialSlot, guaranteesOn = false, holdingFee = 0 }: {
  layer: DemandLayer; currency: string; timeFormat: "12h" | "24h";
  /** Audit wording fixes, 7 Dec (7): the studio's guarantees switch. */
  guaranteesOn?: boolean;
  /** Decision 147: what an empty core class pays the coach. */
  holdingFee?: number;
  /** 137 (b) 10: the Growth list opens the board on a slot's sheet ("dow-hr-type_key"). */
  initialSlot?: string | null;
}) {
  const money = (c: number) => formatMoney(c, currency);
  // Decision 137 (a): the sheet follows the slot in the latest layer, not the
  // copy it opened with, so a refresh after a press reaches it.
  const [openKey, setOpenKey] = useState<string | null>(initialSlot ?? null);
  const [showDone, setShowDone] = useState(false);
  const keyOf = (s: { dow: number; hr: number; type_key: string }) => `${s.dow}-${s.hr}-${s.type_key}`;
  const open = openKey ? layer.slots.find((s) => keyOf(s) === openKey) ?? null : null;
  const setOpen = (s: DemandSlot | null) => setOpenKey(s ? keyOf(s) : null);
  const done = layer.done_this_week ?? [];
  const tz = layer.timezone;

  const hours = useMemo(() => Array.from(new Set(layer.slots.map((s) => s.hr))).sort((a, b) => a - b), [layer.slots]);
  const byCell = useMemo(() => {
    const m = new Map<string, DemandSlot[]>();
    for (const s of layer.slots) {
      const k = `${s.dow}-${s.hr}`;
      m.set(k, [...(m.get(k) ?? []), s]);
    }
    return m;
  }, [layer.slots]);
  const strip = stripItems(layer.strip, { signalsReady: layer.signals_ready, money, format: timeFormat });
  const findSlot = (dow: number, hr: number, key: string) =>
    layer.slots.find((s) => s.dow === dow && s.hr === hr && s.type_key === key) ?? null;

  return (
    <section data-testid="demand-layer" className="space-y-5">
      <div>
        <p className="text-[13px] leading-[19px] text-ink-2">
          Week of {weekLabel(layer.strip.week)}
          {layer.strip.is_launch ? " (launch week)" : ""}. Each slot is a weekday, an hour and a class type, judged on
          its last 4 weeks with classes{layer.launch_week ? `; launch week (${weekLabel(layer.launch_week)}) is shown apart and never counted` : ""}.
          Nothing changes until you tap.
        </p>
      </div>

      <div className="flex flex-col gap-5 xl:flex-row xl:items-start">
        <div className="min-w-0 flex-1">
          <div data-testid="demand-strip" className="grid grid-cols-2 gap-2 sm:grid-cols-3">
            {strip.map((it) => (
              <div key={it.key} className="rounded border border-line bg-surface px-3 py-2.5">
                <p className="text-[11px] uppercase tracking-[0.06em] text-ink-3">{it.label}</p>
                <p className="mt-1 text-[20px] font-semibold leading-[24px] text-ink">{it.value}</p>
                {it.sub && <p className="mt-0.5 text-[12px] leading-[16px] text-ink-2">{it.sub}</p>}
              </div>
            ))}
          </div>

        </div>
        <aside className="w-full shrink-0 space-y-4 xl:w-96" data-testid="demand-actions">
          <div>
            <h2 className="text-[13px] font-semibold text-ink">Classes to promote</h2>
            {layer.actions.length === 0 ? (
              <p className="mt-1 text-[13px] text-ink-2">No class to promote this week. Core, flex, move and type suggestions are on the Growth page.</p>
            ) : (
              <ul className="mt-2 space-y-1.5">
                {layer.actions.map((a) => {
                  const s = findSlot(a.dow, a.hr, a.type_key);
                  return (
                    <li key={`${a.dow}-${a.hr}-${a.type_key}`}>
                      <button type="button" onClick={() => s && setOpen(s)}
                              className="w-full rounded border border-line bg-surface px-2.5 py-2 text-left hover:border-ink-3">
                        <span className="mr-1.5 inline-block rounded-sm px-1 text-[10px] font-semibold uppercase leading-[15px]"
                              style={{ background: BADGE[a.rule].bg, color: BADGE[a.rule].fg }}>{RULE_LABEL[a.rule]}</span>
                        <span className="text-[13px] text-ink">{slotLabel(a, timeFormat)}</span>
                      </button>
                    </li>
                  );
                })}
              </ul>
            )}
            {done.length > 0 && (
              <div className="mt-2" data-testid="demand-done">
                <button type="button" onClick={() => setShowDone((v) => !v)} aria-expanded={showDone}
                        className="text-[13px] text-lime-text underline-offset-4 hover:underline">
                  {doneSummary(done.length)}
                </button>
                {showDone && (
                  <ul className="mt-1.5 space-y-1 text-[12px] leading-[17px] text-ink-2">
                    {done.map((d, i) => {
                      const s = findSlot(d.slot.dow, d.slot.hr, d.slot.type_key);
                      return (
                        <li key={i}>
                          {s ? (
                            <button type="button" onClick={() => setOpen(s)} className="text-left hover:text-ink">
                              {doneLine(d, { format: timeFormat, tz })}
                            </button>
                          ) : doneLine(d, { format: timeFormat, tz })}
                        </li>
                      );
                    })}
                  </ul>
                )}
              </div>
            )}
          </div>
          {layer.outcomes.length > 0 && (
            <div>
              <h2 className="text-[13px] font-semibold text-ink">Outcomes</h2>
              <ul className="mt-2 space-y-1.5 text-[12px] leading-[17px] text-ink-2">
                {layer.outcomes.map((o, i) => (
                  <li key={i}><span className="text-ink">{slotLabel(o.slot, timeFormat)}</span>. {outcomeLine(o)}</li>
                ))}
              </ul>
            </div>
          )}
        </aside>
      </div>

      <div>
        <div className="overflow-x-auto">
          <table className="w-full min-w-[760px] table-fixed border-separate border-spacing-1" data-testid="demand-grid">
            <thead>
              <tr>
                <th className="w-16" />
                {DOW.slice(1).map((d) => (
                  <th key={d} className="px-1 pb-1 text-left text-[12px] font-medium text-ink-2">{d}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {hours.map((hr) => (
                <tr key={hr}>
                  <td className="pr-2 align-top text-[12px] leading-[28px] text-ink-3">{hourLabel(hr, timeFormat)}</td>
                  {[1, 2, 3, 4, 5, 6, 7].map((dow) => (
                    <td key={dow} className="align-top">
                      <div className="flex flex-col gap-1">
                        {(byCell.get(`${dow}-${hr}`) ?? []).map((s) => {
                          const tint = tintLevel(s.avg_booked);
                          return (
                            <button
                              key={s.type_key}
                              type="button"
                              onClick={() => setOpen(s)}
                              data-rule={s.rule ?? ""}
                              title={`${slotLabel(s, timeFormat)}: ${TINT_LABEL[tint]}`}
                              className="w-full rounded border border-line px-1.5 py-1 text-left hover:border-ink-3"
                              style={{ background: TINT_BG[tint] }}
                            >
                              <span className="block truncate text-[12px] font-medium leading-[16px] text-ink">{s.type_name}</span>
                              <span className="flex items-center justify-between gap-1 text-[11px] leading-[14px] text-ink-2">
                                <span>{s.avg_booked === null ? "no weeks" : `avg ${s.avg_booked}`}</span>
                                {s.next?.tier && <span className="text-ink-3">{tierWord(s.next.tier, guaranteesOn)}</span>}
                              </span>
                              {s.rule && (
                                <span className="mt-1 inline-block rounded-sm px-1 text-[10px] font-semibold uppercase leading-[15px] tracking-[0.04em]"
                                      style={{ background: s.done ? "var(--line-2)" : BADGE[s.rule].bg, color: s.done ? "var(--ink-2)" : BADGE[s.rule].fg }}>
                                  {s.done ? `Done: ${ACTION_LABEL[s.done.action]}` : RULE_LABEL[s.rule]}
                                </span>
                              )}
                            </button>
                          );
                        })}
                      </div>
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
          <div className="mt-2 flex flex-wrap gap-3 text-[11px] text-ink-2">
            {(["empty", "low", "mid", "fills", "high"] as TintLevel[]).map((t) => (
              <span key={t} className="inline-flex items-center gap-1">
                <span className="inline-block h-3 w-3 rounded-sm border border-line" style={{ background: TINT_BG[t] }} />
                {TINT_LABEL[t]}
              </span>
            ))}
          </div>
        </div>

      </div>

      {open && (
        <SlotSheet key={openKey ?? ""} slot={open} tz={tz} money={money} timeFormat={timeFormat} guaranteesOn={guaranteesOn} holdingFee={holdingFee} onClose={() => setOpen(null)} />
      )}
    </section>
  );
}

type TierAction = "make_core" | "switch_flex" | "hide" | "unhide";

function SlotSheet({ slot, tz, money, timeFormat, guaranteesOn, holdingFee, onClose }: {
  slot: DemandSlot; tz: string; money: (c: number) => string; timeFormat: "12h" | "24h"; guaranteesOn: boolean; holdingFee: number; onClose: () => void;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [confirmFlex, setConfirmFlex] = useState(false);
  // Decision 137 (a) part 4: a press shows Done at once, before the refresh lands.
  const [doneNow, setDoneNow] = useState<Partial<Record<DemandAction, string>>>({});
  const doneAt: Partial<Record<DemandAction, string>> = { ...doneNow };
  for (const d of doneActions(slot)) doneAt[d.action] = doneAt[d.action] ?? d.at;
  useEffect(() => {
    const k = (e: KeyboardEvent) => { if (e.key === "Escape") onClose(); };
    window.addEventListener("keydown", k);
    return () => window.removeEventListener("keydown", k);
  }, [onClose]);

  const next = slot.next;
  const budget = next?.budget ?? null;
  const overBudget = !!budget && next?.tier !== "core" && next?.tier !== "always" && budget.used + 1 > budget.budget;
  const holding = slot.evidence?.holding_week_cents
    ?? Math.max(0, ...slot.weeks.filter((w) => w.holding_empty > 0).map((w) => w.holding_cents));
  const [data, setData] = useState<DemandSlotClasses | null>(null);
  // Decision 137 (c): a slot whose next class is hidden (every class in the next
  // three weeks is) is done: it says until when, and offers Unhide only. A slot
  // with some hidden classes later on offers Unhide beside its usual actions.
  const hiddenUntil = hiddenUntilLine(next, tz);
  const actions: DemandAction[] = !next ? []
    : next.hidden ? ["unhide"]
    : withUnhide(actionsFor(slot.rule, next.tier), data?.classes);
  // Decision 137 (b): the tier actions show the classes they will change.
  const tierActions = actions.filter((a): a is TierAction => a !== "push");
  const [chosen, setChosen] = useState<DemandAction | null>(tierActions[0] ?? null);
  const [loadErr, setLoadErr] = useState<string | null>(null);
  const [ticks, setTicks] = useState<Set<string>>(new Set());
  const [showMore, setShowMore] = useState(false);
  const [showAlso, setShowAlso] = useState(false);
  const [setSeries, setSetSeries] = useState(true);
  const occId = next?.occurrence_id ?? null;

  async function reload(action: DemandAction | null) {
    if (!occId) return;
    const r = await loadSlotClasses(occId);
    if (!r.ok) { setLoadErr(r.message); return; }
    setLoadErr(null);
    setData(r.data);
    setTicks(new Set(action && action !== "push" ? initialTicks(r.data.classes, action, r.data.applied) : []));
  }
  useEffect(() => { void reload(chosen); }, [occId]); // eslint-disable-line react-hooks/exhaustive-deps

  function choose(a: DemandAction) {
    setChosen(a); setConfirmFlex(false); setMsg(null);
    if (data) setTicks(new Set(initialTicks(data.classes, a, data.applied)));
  }
  function toggle(id: string) {
    setTicks((t) => { const n = new Set(t); if (n.has(id)) n.delete(id); else n.add(id); return n; });
  }

  const today = new Intl.DateTimeFormat("en-CA", { year: "numeric", month: "2-digit", day: "2-digit", timeZone: tz }).format(new Date());
  const groups = splitClasses(data?.classes ?? [], { today, weeks: 8 });
  const legacyDone = !!chosen && (data?.done_whole_slot ?? []).includes(chosen);
  const isTier = chosen === "make_core" || chosen === "switch_flex" || chosen === "hide" || chosen === "unhide";
  const n = ticks.size;
  const visibility = chosen === "hide" || chosen === "unhide";
  const showNote = isTier && !visibility && !!data?.series_id && !data.one_weekday;
  const showSeriesTick = isTier && !visibility && !!data?.one_weekday && !!data.series_from;
  // Done once the slot's own classes have nothing left to change and nothing is ticked;
  // ticking a class on another weekday brings the count back.
  const allDone = isTier && !!data && !legacyDone && n === 0 && !!doneAt[chosen]
    && initialTicks(data.classes, chosen, data.applied).length === 0;

  function pressPush() {
    if (!next) return;
    setMsg(null);
    start(async () => {
      const push = pushPrefill(slot, { format: timeFormat, freeSeats: next.capacity - next.booked });
      const r = await demandAct({ occurrenceId: next.occurrence_id, action: "push", scope: "class", push });
      if (r.ok || ("already" in r && r.already)) setDoneNow((d) => ({ ...d, push: new Date().toISOString() }));
      if (r.ok && r.pushHref) { router.push(r.pushHref); return; }
      setMsg({ ok: r.ok, text: r.message });
    });
  }

  function pressTier(confirmCancel = false) {
    if (!next || !isTier || n === 0) return;
    const action = chosen;
    if (action === "hide" && !window.confirm(`Hide ${n === 1 ? "this class" : `these ${n} classes`} from members? Anyone already booked keeps their seat.`)) return;
    setMsg(null);
    start(async () => {
      const r = await demandAct({
        occurrenceId: next.occurrence_id, action, scope: "class", confirmCancel,
        occurrenceIds: Array.from(ticks), setSeries: showSeriesTick && setSeries,
      });
      if (r.ok || ("already" in r && r.already)) setDoneNow((d) => ({ ...d, [action]: new Date().toISOString() }));
      if (r.ok) setConfirmFlex(false);
      if (!r.ok && r.confirm) setConfirmFlex(true);
      setMsg({ ok: r.ok, text: r.message });
      if (r.ok || ("already" in r && r.already)) { await reload(action); router.refresh(); }
    });
  }

  const dayFmt = new Intl.DateTimeFormat("en-GB", { weekday: "short", day: "numeric", month: "short", timeZone: tz });
  const timeFmt = new Intl.DateTimeFormat("en-GB", { hour: "numeric", minute: "2-digit", hour12: timeFormat === "12h", timeZone: tz });
  const classWord = (c: DemandClass) => (c.hidden ? "hidden" : tierWord(c.tier, guaranteesOn));

  function row(c: DemandClass) {
    const action = chosen as TierAction;
    const there = atTarget(c, action);
    const applied = !there && appliedThisWeek(c, action, data?.applied);
    const can = !there && !applied && !legacyDone;
    const on = can && ticks.has(c.occurrence_id);
    const when = `${dayFmt.format(new Date(c.starts_at))}, ${timeFmt.format(new Date(c.starts_at)).replace(" ", " ").toLowerCase()}`;
    return (
      <li key={c.occurrence_id} data-testid="demand-class" data-greyed={can ? undefined : "true"}
          className={can ? "" : "opacity-50"}>
        <label className={`flex items-start gap-2 py-1 ${can ? "cursor-pointer" : "cursor-not-allowed"}`}>
          <input type="checkbox" className="mt-[3px]" checked={on} disabled={!can || pending}
                 onChange={() => toggle(c.occurrence_id)} />
          <span className="min-w-0 flex-1 text-[13px] leading-[18px] text-ink">
            {when}{c.coach ? `, ${c.coach}` : ""}
            <span className="text-ink-2">. {c.booked} booked, {classWord(c)}
              {there ? (action === "make_core" && tierWord(c.tier, guaranteesOn) === "always runs" ? ". It always runs"
                : `. Already ${action === "make_core" ? "core" : action === "switch_flex" ? "flex" : action === "unhide" ? "visible" : "hidden"}`) : ""}
              {applied ? ". Done this week" : ""}.</span>
            {on && action === "switch_flex" && c.late_flex && (
              <span className="mt-0.5 block text-[12px] leading-[17px] text-coral-deep" data-testid="demand-late">
                {lateFlexLine(c.booked, money)}
              </span>
            )}
          </span>
        </label>
      </li>
    );
  }

  const tierLabel: Record<TierAction, string> = { make_core: "Make core", switch_flex: "Switch to flex", hide: "Hide", unhide: "Unhide" };

  return (
    <div className="fixed inset-0 z-50 flex justify-end bg-black/20" onClick={onClose}>
      <div role="dialog" aria-label={slotLabel(slot, timeFormat)} data-testid="demand-sheet"
           className="h-full w-full max-w-[440px] overflow-y-auto bg-surface p-5 shadow-xl"
           onClick={(e) => e.stopPropagation()}>
        <div className="flex items-start justify-between gap-3">
          <div>
            <p className="text-[11px] uppercase tracking-[0.06em] text-ink-3">{slot.rule ? RULE_LABEL[slot.rule] : "Slot"}</p>
            <h2 className="text-[17px] font-semibold leading-[22px] text-ink">{slotLabel(slot, timeFormat)}</h2>
          </div>
          <button type="button" onClick={onClose} className="text-[13px] text-ink-2 hover:text-ink">Close</button>
        </div>

        {slot.rule ? (
          <p className="mt-3 text-[14px] leading-[20px] text-ink">{ruleSentence(slot.rule, slot.evidence, { money, format: timeFormat })}</p>
        ) : (
          <p className="mt-3 text-[14px] leading-[20px] text-ink-2">No change suggested for this slot this week.</p>
        )}
        {hiddenUntil && (
          <p className="mt-2 text-[13px] font-medium text-ink" data-testid="demand-hidden-until">{hiddenUntil}.</p>
        )}
        {Object.keys(doneAt).length > 0 && (
          <p className="mt-2 text-[13px] text-lime-text">
            Done this week: {(Object.keys(doneAt) as DemandAction[]).map((a) => ACTION_LABEL[a]).join(", ")}.
          </p>
        )}

        <h3 className="mt-5 text-[12px] font-semibold uppercase tracking-[0.06em] text-ink-3">The last {slot.weeks.length} weeks with classes</h3>
        <ul className="mt-1.5 space-y-1 text-[13px] leading-[18px] text-ink">
          {slot.weeks.map((w) => {
            const extra = [
              w.holding_empty > 0 ? `holding fee ${money(w.holding_cents)} for nobody` : null,
              w.ran === 0 && w.n_classes > 0 ? "did not run" : null,
              w.waitlist ? `${w.waitlist} on the waitlist` : null,
              w.checkout ? `${w.checkout} left a checkout` : null,
              w.open ? `${w.open} opened, did not book` : null,
              w.refused ? `${w.refused} could not book` : null,
            ].filter(Boolean);
            return (
              <li key={w.week}>
                <span className="text-ink-2">Week of {weekLabel(w.week)}:</span> {w.booked} of {w.capacity} booked, {tierWord(w.tier, guaranteesOn)}
                {w.coaches.length ? `, ${w.coaches.join(" and ")}` : ""}{extra.length ? `; ${extra.join("; ")}` : ""}.
              </li>
            );
          })}
          {slot.weeks.length === 0 && <li className="text-ink-2">No weeks yet.</li>}
          {slot.launch && (
            <li className="text-ink-2">Launch week ({weekLabel(slot.launch.week)}): {slot.launch.booked} of {slot.launch.capacity} booked, shown apart and not counted.</li>
          )}
        </ul>

        {next && (
          <>
            {budget && next.coach && (guaranteesOn ? (
              <p className="mt-4 text-[13px] leading-[18px] text-ink" data-testid="demand-budget">
                {next.coach} holds {budget.used} of {budget.budget} core {budget.budget === 1 ? "class" : "classes"} the week of the next class
                {budget.used >= budget.budget ? ", none left" : `, ${budget.budget - budget.used} left`}.
              </p>
            ) : (
              // Audit wording fixes, 7 Dec (7): with guarantees off there is no
              // core budget, only the always-run classes the coach has.
              <p className="mt-4 text-[13px] leading-[18px] text-ink" data-testid="demand-budget">
                {alwaysRunLine(next.coach, budget.used)}
              </p>
            ))}
            {(guaranteesOn || next.tier === "flex") && (
              <p className="mt-1 text-[13px] leading-[18px] text-ink" data-testid="demand-holding">
                {next.tier === "flex"
                  ? "Flex: it runs only when it reaches its minimum, and pays no holding fee."
                  : holding > 0
                    ? `Core: if it does not run, the coach is paid the ${money(holding)} holding fee.`
                    : "Core: if it does not run, the coach is paid the holding fee."}
              </p>
            )}
            {chosen === "hide" && (next.tier === "core" || next.tier === "always") && (
              <p className="mt-2 border-l-[3px] bg-amber-tint px-2.5 py-1.5 text-[13px] text-ink" style={{ borderLeftColor: "var(--amber)" }} data-testid="demand-hide-note">
                {hideCoreNote(money, holdingFee)}
              </p>
            )}
            {chosen === "make_core" && (
              <p className="mt-2 border-l-[3px] bg-amber-tint px-2.5 py-1.5 text-[13px] text-ink" style={{ borderLeftColor: "var(--amber)" }} data-testid="demand-core-note">
                {coreCostNote(money, holdingFee)}
              </p>
            )}
            {overBudget && chosen === "make_core" && (
              <p className="mt-2 border-l-[3px] bg-amber-tint px-2.5 py-1.5 text-[13px] text-ink" style={{ borderLeftColor: "var(--amber)" }}>
                Making the next class core takes {next.coach} past their budget. Raise it on their profile first.
              </p>
            )}

            {tierActions.length > 1 && (
              <div className="mt-4 flex flex-wrap gap-1.5" role="tablist" data-testid="demand-choose">
                {tierActions.map((a) => (
                  <button key={a} type="button" role="tab" aria-selected={chosen === a} onClick={() => choose(a)}
                          className={`rounded-full border px-3 py-1 text-[13px] ${chosen === a ? "border-ink bg-ink text-paper" : "border-line text-ink-2 hover:border-ink-3"}`}>
                    {tierLabel[a]}
                  </button>
                ))}
              </div>
            )}

            {isTier && (
              <div className="mt-3" data-testid="demand-classes">
                <h3 className="text-[12px] font-semibold uppercase tracking-[0.06em] text-ink-3">Classes this changes</h3>
                {loadErr && <p className="mt-1.5 text-[13px] text-ink">{loadErr}</p>}
                {!data && !loadErr && <p className="mt-1.5 text-[13px] text-ink-2">Loading the classes.</p>}
                {data && (
                  <>
                    <ul className="mt-1">{groups.main.map(row)}</ul>
                    {groups.more.length > 0 && (showMore
                      ? <ul>{groups.more.map(row)}</ul>
                      : <button type="button" onClick={() => setShowMore(true)} className="mt-1 text-[13px] text-lime-text underline-offset-4 hover:underline">
                          Show more ({groups.more.length})
                        </button>)}
                    {groups.main.length === 0 && groups.more.length === 0 && (
                      <p className="mt-1.5 text-[13px] text-ink-2">No upcoming class in this slot can change.</p>
                    )}
                    {groups.also.length > 0 && (
                      <div className="mt-3" data-testid="demand-also">
                        <button type="button" onClick={() => setShowAlso((v) => !v)} aria-expanded={showAlso}
                                className="text-[13px] text-ink-2 hover:text-ink">
                          Also in this series: {alsoLabel(groups.also)} {showAlso ? "▴" : "▾"}
                        </button>
                        {showAlso && <ul className="mt-1">{groups.also.map(row)}</ul>}
                      </div>
                    )}
                    {showNote && (
                      <p className="mt-3 text-[13px] leading-[18px] text-ink-2" data-testid="demand-series-note">{SERIES_NOTE}</p>
                    )}
                    {showSeriesTick && (
                      <label className="mt-3 flex items-start gap-2 text-[13px] leading-[18px] text-ink" data-testid="demand-series-tick">
                        <input type="checkbox" className="mt-[3px]" checked={setSeries} disabled={pending}
                               onChange={(e) => setSetSeries(e.target.checked)} />
                        <span>{seriesTickLabel(data.series_from as string, tz)}</span>
                      </label>
                    )}
                  </>
                )}
              </div>
            )}

            <div className="mt-4 flex flex-wrap gap-2">
              {isTier && (
                <button type="button" data-testid="demand-apply" data-done={allDone || legacyDone ? "true" : undefined}
                        disabled={pending || n === 0 || legacyDone || !data}
                        onClick={() => pressTier()} className={allDone || legacyDone ? buttonQuietClass : buttonClass}>
                  {(allDone || legacyDone) && doneAt[chosen] ? doneLabel(doneAt[chosen] as string, tz) : actionButtonLabel(chosen, n)}
                </button>
              )}
              {confirmFlex && chosen === "switch_flex" && (
                <button type="button" disabled={pending} onClick={() => pressTier(true)} className={buttonQuietClass}>
                  Switch and cancel
                </button>
              )}
              {actions.includes("push") && (
                <button type="button" data-done={doneAt.push ? "true" : undefined} disabled={pending || !!doneAt.push}
                        onClick={pressPush} className={tierActions.length === 0 && !doneAt.push ? buttonClass : buttonQuietClass}>
                  {doneAt.push ? doneLabel(doneAt.push, tz) : "Send a push"}
                </button>
              )}
            </div>
            <p className="mt-2 text-[12px] leading-[17px] text-ink-2">
              Nothing applies on its own. Each tap is logged with these numbers, and four weeks on this sheet shows bookings before against after.
            </p>
          </>
        )}
        {!next && <p className="mt-5 text-[13px] text-ink-2">No class in this slot in the next three weeks, so there is nothing to act on.</p>}
        {msg && (
          <p className={`mt-3 text-[13px] ${msg.ok ? "text-lime-text" : "text-ink"}`} role="status">{msg.text}</p>
        )}
      </div>
    </div>
  );
}
