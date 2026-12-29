"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass, inputClass } from "@/components/ui";
import { saveGuarantees, applyFlexMinimum, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

function Num({ name, label, value, min, max, suffix, w = "w-24", req = true, placeholder }: {
  name: string; label: string; value: number | string; min?: number; max?: number;
  suffix?: string; w?: string; req?: boolean; placeholder?: string;
}) {
  return (
    <label className="text-[13px] leading-[20px] text-ink-2">
      <span className="mb-1 block">{label}</span>
      <span className="flex items-baseline gap-1.5">
        <input name={name} type="number" min={min} max={max} step="any" required={req}
               defaultValue={value} placeholder={placeholder} className={`${inputClass} ${w}`} />
        {suffix && <span className="text-[12px] text-ink-3">{suffix}</span>}
      </span>
    </label>
  );
}

/**
 * Decision 22's two switches and the settings each one gates.
 *
 * TWO SWITCHES, NOT ONE, and the panel has to show that: `flex_enabled` governs
 * flex and `guarantees_enabled` governs core, so a studio already running flex
 * neither breaks nor silently acquires core evaluation on every other class.
 * Each tier's settings are only shown when its own switch is on — a number that
 * does nothing is worse than one that is missing.
 */
export default function GuaranteesPanel({ s, currency, mismatch = 0 }: {
  s: {
    guarantees_enabled: boolean; flex_enabled: boolean;
    core_min_bookings: number; core_cutoff_hours: number; core_unmet_pay_pct: number | null;
    core_unmet_pay_cents: number | null;
    flex_min_bookings: number; flex_deadline_mode: string; flex_deadline_time: string;
    flex_deadline_hours: number; flex_unmet_pay_cents: number;
    flex_standby_pay_cents: number; flex_rescue_hours_before: number;
    flex_nudge_enabled: boolean; flex_nudge_hour: number;
    adjacency_minutes: number;
  };
  currency: string;
  /** Decision 21(c): future flex classes whose minimum differs from the setting. */
  mismatch?: number;
}) {
  const [state, action] = useFormState<PlainState, FormData>(saveGuarantees, null);
  const [applyState, applyAction] = useFormState<PlainState, FormData>(applyFlexMinimum, null);
  const [core, setCore] = useState(s.guarantees_enabled);
  const [flex, setFlex] = useState(s.flex_enabled);
  const [mode, setMode] = useState(s.flex_deadline_mode ?? "previous_day_at");

  return (
    <form action={action} className="max-w-2xl">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}

      <p className="mb-4 max-w-[62ch] text-[13px] leading-[20px] text-ink-2">
        A guarantee decides whether a class runs when few people book it, and what
        the instructor is owed when it does not. Both switches are off until you
        turn them on, and with both off nothing is evaluated and nothing is owed —
        which is how the studio works today.
      </p>

      {/* CORE */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="guarantees_enabled" defaultChecked={s.guarantees_enabled}
                 onChange={(e) => setCore(e.currentTarget.checked)} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Core classes</span> — a class runs if it
            reaches its minimum by the cutoff. If it does not, it does not run and
            the instructor is paid a holding rate.
            <span className="block text-[12px] leading-[18px] text-ink-3">
              This is the default tier, so turning it on affects every class that
              is not marked flex or always.
            </span>
          </span>
        </label>
        {core && (
          <div className="mt-3 flex flex-wrap items-end gap-4 border-t border-line pt-3">
            <Num name="core_min_bookings" label="Runs at" value={s.core_min_bookings}
                 min={0} max={99} suffix="bookings or more" />
            <Num name="core_cutoff_hours" label="Decided" value={s.core_cutoff_hours}
                 min={0} max={336} suffix="hours before the class" />
            <Num name="core_unmet_pay_pct" label="If it does not run, pay"
                 value={s.core_unmet_pay_pct ?? ""} min={0} max={100} suffix="% of base"
                 req={false} placeholder="—" />
            <label className="text-[13px] leading-[20px] text-ink-2">
              <span className="mb-1 block">or a flat amount</span>
              <span className="inline-flex items-center gap-1.5">
                <input name="core_unmet_pay_flat" type="number" min={0} step="any"
                       defaultValue={s.core_unmet_pay_cents == null ? "" : s.core_unmet_pay_cents / 100}
                       placeholder="—"
                       className="w-24 rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink" />
                <span className="text-[12px] text-ink-3">{currency} a class</span>
              </span>
            </label>
            <p className="w-full max-w-[58ch] text-[12px] leading-[18px] text-ink-3">
              Counted back from each class, deliberately: it mirrors the
              cancellation window, and by then the headcount is effectively final.
              Set a percentage of base, a flat amount, or both — a flat amount
              wins where you set one, so &ldquo;pay 400 regardless&rdquo; needs no
              percentage. Set at least one; leaving both blank is the one thing
              this will not save.
            </p>
          </div>
        )}
      </div>

      {/* FLEX */}
      <div className="mt-3 rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="flex_enabled" defaultChecked={s.flex_enabled}
                 onChange={(e) => setFlex(e.currentTarget.checked)} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Flex classes</span> — a slot you only run
            if enough people book. If it does not reach its minimum there is no
            obligation and, unless you set one below, no pay.
            <span className="block text-[12px] leading-[18px] text-ink-3">
              Only classes you mark flex on the series. Members are never told a
              class might not run.
            </span>
          </span>
        </label>
        {flex && (
          <div className="mt-3 flex flex-wrap items-end gap-4 border-t border-line pt-3">
            <div>
              <Num name="flex_min_bookings" label="Runs at" value={s.flex_min_bookings}
                   min={0} max={99} suffix="bookings or more" />
              {/* Decision 21(c): the setting applies to new classes; this applies it
                  to the future flex classes that still carry another minimum. */}
              <p className="mt-1 max-w-[40ch] text-[12px] leading-[18px] text-ink-2">
                Applies to new classes.{mismatch > 0 && <> <span className="num">{mismatch}</span> future flex{" "}
                {mismatch === 1 ? "class still carries" : "classes still carry"} a different minimum.</>}
              </p>
              {mismatch > 0 && (
                <div className="mt-1.5">
                  <button formAction={applyAction} className={buttonQuietClass}>
                    Apply to all future flex classes
                  </button>
                  {applyState && <p className="mt-1 text-[12px] text-ink-2">{applyState.message}</p>}
                </div>
              )}
            </div>
            <label className="text-[13px] leading-[20px] text-ink-2">
              <span className="mb-1 block">Decided</span>
              <select name="flex_deadline_mode" defaultValue={mode}
                      onChange={(e) => setMode(e.currentTarget.value)}
                      className={inputClass}>
                <option value="previous_day_at">at a set time the evening before</option>
                <option value="hours_before">a number of hours before each class</option>
              </select>
            </label>
            {mode === "previous_day_at" ? (
              <label className="text-[13px] leading-[20px] text-ink-2">
                <span className="mb-1 block">at</span>
                <input name="flex_deadline_time" type="time" required
                       defaultValue={(s.flex_deadline_time ?? "20:00").slice(0, 5)}
                       className={`${inputClass} w-32`} />
              </label>
            ) : (
              <Num name="flex_deadline_hours" label="hours before"
                   value={s.flex_deadline_hours} min={0} max={336} />
            )}
            <Num name="flex_unmet_pay" label="If it does not run, pay"
                 value={(s.flex_unmet_pay_cents / 100).toFixed(2)} min={0} suffix={currency} w="w-28" />
            <Num name="flex_standby_pay" label="Standby, if the slot stands alone"
                 value={(s.flex_standby_pay_cents / 100).toFixed(2)} min={0} suffix={currency} w="w-28" />
            <Num name="flex_rescue_hours_before" label="Rescue email, hours before the cut-off"
                 value={s.flex_rescue_hours_before} min={0} max={72} />
            <p className="w-full max-w-[62ch] text-[12px] leading-[18px] text-ink-3">
              Decision 95. A booking in a flex class still under its minimum gets
              a move offer 2 days before, and a last call this many hours before
              the cut-off, to a core class that is already going ahead.
            </p>
            <div className="w-full">
              <label className="flex items-start gap-2 text-[13px] leading-[19px] text-ink">
                <input type="checkbox" name="flex_nudge_enabled" defaultChecked={s.flex_nudge_enabled}
                       className="mt-0.5" data-testid="flex-nudge-switch" />
                <span>Offer a move when a flex class may not run</span>
              </label>
            </div>
            <label className="block">
              <span className="mb-1 block text-[12px] font-medium text-ink-2">Hour to send it, the day before class</span>
              <select name="flex_nudge_hour" defaultValue={String(s.flex_nudge_hour)}
                      className="h-9 w-32 rounded-md border border-line bg-surface px-2 text-[13px] text-ink">
                {Array.from({ length: 24 }, (_, h) => (
                  <option key={h} value={h}>
                    {h === 0 ? "12 midnight" : h < 12 ? `${h} AM` : h === 12 ? "12 noon" : `${h - 12} PM`}
                  </option>
                ))}
              </select>
            </label>
            <p className="w-full max-w-[62ch] text-[12px] leading-[18px] text-ink-3">
              Decision 154. With this on, each member booked in a flex class
              that is still short gets one email the day before, at this hour,
              with up to three classes that will run and a one tap move. The
              same offer shows on their booking in the app until the class is
              decided. It replaces the two rescue emails above.
            </p>
            <p className="w-full max-w-[62ch] text-[12px] leading-[18px] text-ink-3">
              A fixed time so an instructor can plan a whole day at once, and it
              holds across a clock change — 20:00 stays 20:00. Standby is paid only
              when the slot has nothing else of theirs near it: a flex class beside
              another of their classes costs them nothing extra, one on its own
              cost them the trip.
            </p>
          </div>
        )}
        {/* Hidden so the mode's unused half still posts a value and the column
            keeps whatever it had, rather than being reset to a default. */}
        {flex && mode === "previous_day_at" && (
          <input type="hidden" name="flex_deadline_hours" value={s.flex_deadline_hours} />
        )}
        {flex && mode === "hours_before" && (
          <input type="hidden" name="flex_deadline_time"
                 value={(s.flex_deadline_time ?? "20:00").slice(0, 5)} />
        )}
      </div>

      {/* Values that must post even when a tier's panel is collapsed, or the
          update would write NaN over a setting the studio had chosen. */}
      {!core && (
        <>
          <input type="hidden" name="core_min_bookings" value={s.core_min_bookings} />
          <input type="hidden" name="core_cutoff_hours" value={s.core_cutoff_hours} />
          <input type="hidden" name="core_unmet_pay_pct" value={s.core_unmet_pay_pct ?? ""} />
          {/* Post the flat too, or collapsing the panel would null a flat fee the
              studio had set — the same wipe the other hidden fields prevent. */}
          <input type="hidden" name="core_unmet_pay_flat"
                 value={s.core_unmet_pay_cents == null ? "" : s.core_unmet_pay_cents / 100} />
        </>
      )}
      {!flex && (
        <>
          <input type="hidden" name="flex_min_bookings" value={s.flex_min_bookings} />
          <input type="hidden" name="flex_rescue_hours_before" value={s.flex_rescue_hours_before} />
          {s.flex_nudge_enabled && <input type="hidden" name="flex_nudge_enabled" value="on" />}
          <input type="hidden" name="flex_nudge_hour" value={s.flex_nudge_hour} />
          <input type="hidden" name="flex_deadline_mode" value={s.flex_deadline_mode ?? "previous_day_at"} />
          <input type="hidden" name="flex_deadline_time" value={(s.flex_deadline_time ?? "20:00").slice(0, 5)} />
          <input type="hidden" name="flex_deadline_hours" value={s.flex_deadline_hours} />
          <input type="hidden" name="flex_unmet_pay" value={(s.flex_unmet_pay_cents / 100).toFixed(2)} />
          <input type="hidden" name="flex_standby_pay" value={(s.flex_standby_pay_cents / 100).toFixed(2)} />
        </>
      )}

      <div className="mt-4 flex flex-wrap items-end gap-4">
        <Num name="adjacency_minutes" label="A slot stands alone if nothing else of theirs is within"
             value={s.adjacency_minutes} min={0} max={1440} suffix="minutes" />
        <Save />
      </div>
    </form>
  );
}
