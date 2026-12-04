"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import Link from "next/link";
import { Field, Notice, buttonClass, inputClass } from "@/components/ui";
import {
  FIELDS, PLAN_TYPE_HINT, PLAN_TYPE_LABEL, VISIBILITY_LABEL,
  fromCents, type PlanType,
} from "@/lib/plans";
import { createPlan, updatePlan, type PlanFormState } from "./actions";

export type PlanDraft = {
  id?: string;
  name: string;
  description: string | null;
  type: PlanType;
  price_cents: number | null;
  visibility: string;
  status: string;
  signup_fee_cents: number;
  billing_interval: string | null;
  billing_interval_count: number;
  credits: number | null;
  credits_per_period: number | null;
  validity_days: number | null;
  commitment_months: number;
  cancellation_notice_days: number;
  freeze_allowed: boolean;
  max_freeze_days: number | null;
  // Decision 124: what a member is offered before a cancel goes through.
  rescue_offer?: string | null;
  booking_window_days: number | null;
  max_bookings_per_day: number | null;
  restrictions: { class_type_ids?: string[] } | null;
  counts_for_conversion: boolean;
  private_pack?: boolean;
  private_session_type_id?: string | null;
  group_size: number | null;
  group_book_within_days: number;
  max_active_members: number | null;
  /** Decision 24 (a): the most ever sold, null = no cap. */
  max_sold?: number | null;
  /** Decision 132: the sale window as the form shows it ("2026-12-15T09:00", studio time), "" = none. */
  sale_starts_local?: string;
  sale_ends_local?: string;
  show_remaining_below: number | null;
  on_limit_reached: string;
  peak_allowance: number | null;
  peak_allowance_period: string;
};

/**
 * A form section is a heading and a rule, not a box. Four bordered white
 * panels stacked down a page is the card-per-thing kit the brief rules out,
 * and the grouping reads perfectly well from a line.
 */
function Section({ title, note, children }: { title: string; note?: string; children: React.ReactNode }) {
  return (
    <section>
      <h2 className="border-b border-line pb-1.5 text-[14px] font-medium leading-5 text-ink">{title}</h2>
      {note && <p className="mt-1.5 text-[12px] leading-4 text-ink-3">{note}</p>}
      <div className="mt-4 space-y-4">{children}</div>
    </section>
  );
}

function Submit({ label }: { label: string }) {
  const { pending } = useFormStatus();
  return <button className={buttonClass} disabled={pending}>{pending ? "Saving…" : label}</button>;
}

const num = (v: number | null | undefined) => (v === null || v === undefined ? "" : String(v));

export default function PlanForm({
  draft, classTypes, currency, activeMemberships, mode, seatCaps, taken, peakHours, conversionOn, maxRoomCapacity,
  privateTypes = [], timeZone,
}: {
  /** Decision 132: the studio's zone, named under the sale window fields. */
  timeZone?: string;
  /** Decision 116(d): the studio's private session types, by their own names. */
  privateTypes?: { id: string; name: string; people: number }[];
  draft: PlanDraft;
  classTypes: { id: string; name: string }[];
  currency: string;
  activeMemberships: number;
  mode: "create" | "edit";
  /** Decision 76: the studio's largest room capacity — the ceiling the group
   *  size field offers (a group fills one class, so it cannot exceed a room). */
  maxRoomCapacity: number;
  /** Decision 24's switch. Off, and this form must show NO TRACE of places. */
  seatCaps: boolean;
  /** How many hold this plan right now — from plan_seats_taken(), never recounted here. */
  taken: number | null;
  /** Decision 24's peak switch. Off, and this form must show no trace of peak hours. */
  peakHours: boolean;
  /** Decision 22/31's conversion switch. Off, and this form shows no conversion field. */
  conversionOn: boolean;
}) {
  const [state, action] = useFormState<PlanFormState, FormData>(
    mode === "create" ? createPlan : updatePlan,
    null,
  );
  const [type, setType] = useState<PlanType>(draft.type);
  const [cap, setCap] = useState<string>(num(draft.max_active_members));
  // Migration 104's CHECK: only an unlimited recurring plan may carry an
  // allowance. The form says why rather than offering a field that would be
  // refused at save.
  const unlimitedRecurring = type === "recurring" && draft.credits_per_period === null;
  const f = FIELDS[type];
  const selected = new Set(draft.restrictions?.class_type_ids ?? []);

  return (
    <form action={action} className="max-w-2xl space-y-4">
      {state && <Notice kind="error">{state.error}</Notice>}
      {draft.id && <input type="hidden" name="id" value={draft.id} />}
      <input type="hidden" name="status" value={draft.status} />

      {mode === "edit" && (
        <div className="rounded border border-amber bg-amber-tint px-3 py-2.5 text-sm text-ink">
          <p className="font-medium">
            {activeMemberships === 0
              ? "No members are on this plan."
              : `${activeMemberships} member${activeMemberships === 1 ? " is" : "s are"} on this plan.`}
          </p>
          <p className="mt-1 text-[13px] leading-relaxed">
            Editing does <strong>not</strong> reprice them. A membership keeps
            the price it was bought at, so a change here only affects people who
            buy from now on. The same goes for credits, validity and commitment
            terms: existing members keep what they signed up to.
            {" "}What <em>does</em> apply immediately to everyone on this plan are the
            booking overrides — window and daily limit — because those are read
            live at booking time.
          </p>
        </div>
      )}

      <Section title="Identity">
        <Field label="Name">
          <input name="name" required defaultValue={draft.name} className={inputClass}
                 placeholder="Unlimited Monthly" />
        </Field>
        <Field label="Description">
          <textarea name="description" rows={2} defaultValue={draft.description ?? ""}
                    className={inputClass} placeholder="What a member is buying." />
        </Field>
        <Field label="Type">
          <select name="type" value={type} className={inputClass}
                  onChange={(e) => setType(e.target.value as PlanType)}>
            {(Object.keys(PLAN_TYPE_LABEL) as PlanType[]).map((t) => (
              <option key={t} value={t}>{PLAN_TYPE_LABEL[t]}</option>
            ))}
          </select>
          <p className="mt-1 text-xs text-ink-3">{PLAN_TYPE_HINT[type]}</p>
        </Field>
        <Field label="Visibility">
          <select name="visibility" defaultValue={draft.visibility} className={inputClass}>
            {Object.entries(VISIBILITY_LABEL).map(([v, label]) => (
              <option key={v} value={v}>{label}</option>
            ))}
          </select>
        </Field>
        {/* Decision 132: the sale window. Outside it members and guests cannot buy;
            staff still can, and memberships already bought are never affected. */}
        <div className="grid grid-cols-2 gap-3">
          <Field label="On sale from">
            <input name="sale_starts_at" type="datetime-local" defaultValue={draft.sale_starts_local ?? ""}
                   className={inputClass} data-testid="sale-starts" />
          </Field>
          <Field label="On sale until">
            <input name="sale_ends_at" type="datetime-local" defaultValue={draft.sale_ends_local ?? ""}
                   className={inputClass} data-testid="sale-ends" />
          </Field>
        </div>
        <p className="-mt-2 text-xs text-ink-3">
          Optional{timeZone ? `, in studio time (${timeZone})` : ""}. Outside these dates members and guests can&apos;t buy
          this plan; staff still can, and anyone who already has it keeps it.
        </p>
      </Section>

      <Section title="Money" note={`All amounts in ${currency}, the studio's currency.`}>
        <div className="grid grid-cols-2 gap-3">
          <Field label={`Price (${currency})`}>
            <input name="price" required inputMode="decimal"
                   defaultValue={draft.price_cents === null ? "" : fromCents(draft.price_cents)}
                   className={inputClass} placeholder="2800.00" />
          </Field>
          <Field label={`Signup fee (${currency})`}>
            <input name="signup_fee" inputMode="decimal"
                   defaultValue={fromCents(draft.signup_fee_cents)} className={inputClass} />
          </Field>
        </div>
        {f.billing ? (
          <div className="grid grid-cols-2 gap-3">
            <Field label="Bills every">
              <input name="billing_interval_count" type="number" min={1}
                     defaultValue={draft.billing_interval_count} className={inputClass} />
            </Field>
            <Field label="Interval">
              <select name="billing_interval" defaultValue={draft.billing_interval ?? "month"}
                      className={inputClass}>
                <option value="week">week(s)</option>
                <option value="month">month(s)</option>
                <option value="quarter">quarter(s)</option>
                <option value="year">year(s)</option>
              </select>
            </Field>
          </div>
        ) : (
          <p className="text-xs text-ink-3">
            A {PLAN_TYPE_LABEL[type].toLowerCase()} is bought once, so there is no billing schedule.
          </p>
        )}
      </Section>

      {/* Decision 76: a group (Barkada) package — N people, one class together,
          booked within a window. Shown only for the group type. */}
      {type === "group" && (
        <Section title="Group" note="One price for a group who come to one class together.">
          <div className="grid grid-cols-2 gap-3">
            <Field label="Group size (people)">
              <input name="group_size" type="number" min={2} max={maxRoomCapacity || undefined}
                     defaultValue={num(draft.group_size) || "2"} className={inputClass} placeholder="6" />
              <p className="mt-1 text-xs text-ink-3">
                2 or more. The buyer picks any class with at least this many free seats.
                {maxRoomCapacity > 0 && <> Your largest room holds {maxRoomCapacity}.</>}
              </p>
            </Field>
            <Field label="Book within (days)">
              <input name="group_book_within_days" type="number" min={1} max={365}
                     defaultValue={draft.group_book_within_days || 30} className={inputClass} placeholder="30" />
              <p className="mt-1 text-xs text-ink-3">
                How long after buying they have to pick a class. An unbooked group expires then.
              </p>
            </Field>
          </div>
        </Section>
      )}

      <Section title="What it buys">
        {f.creditsPerPeriod && (
          <Field label="Classes per period">
            <input name="credits_per_period" type="number" min={0}
                   defaultValue={num(draft.credits_per_period)} className={inputClass}
                   placeholder="Leave empty for unlimited" />
            <p className="mt-1 text-xs text-ink-3">
              Empty means unlimited. An allowance resets each billing period and does
              not roll over.
            </p>
          </Field>
        )}
        {f.credits && type === "drop_in" ? (
          // Decision 12 amendment: a drop-in is exactly one class. Locked.
          <Field label="Classes included">
            <input name="credits" type="number" value={1} readOnly
                   className={`${inputClass} bg-paper text-ink-2`} aria-readonly />
            <p className="mt-1 text-xs text-ink-3">A drop-in is one class.</p>
          </Field>
        ) : f.credits ? (
          <Field label="Classes included">
            {/* A trial is usually a few classes; default to 1 when unset so it
                can never activate as unlimited (Decision 12 amendment). */}
            <input name="credits" type="number" min={1}
                   defaultValue={num(draft.credits) || (type === "trial" ? "1" : "")}
                   className={inputClass} placeholder={type === "trial" ? "1" : "10"} />
          </Field>
        ) : null}
        {type === "class_pack" && (
          // Decision 116: a private pack is spent only at the private booking
          // step (1:1 sessions), never on a group class.
          <Field label="Private pack for">
            <select name="private_session_type_id" className={inputClass}
                    defaultValue={draft.private_pack ? (draft.private_session_type_id ?? privateTypes.find((t) => t.people === 1)?.id ?? "") : ""}>
              <option value="">Not a private pack</option>
              {privateTypes.map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}
            </select>
            <p className="mt-1 text-xs text-ink-3">
              Members redeem these credits when they book that kind of private session, never on a group class or another session type.
            </p>
          </Field>
        )}
        {f.validity && (
          <Field label="Valid for (days)">
            <input name="validity_days" type="number" min={1} defaultValue={num(draft.validity_days)}
                   className={inputClass} placeholder="180" />
            <p className="mt-1 text-xs text-ink-3">
              Counted from the day they buy. Credits cannot be used after they expire.
            </p>
          </Field>
        )}
        <fieldset>
          <legend className="mb-1 block text-sm font-medium text-ink">
            Class types this plan covers
          </legend>
          <p className="mb-2 text-xs text-ink-3">
            Select none and this plan covers everything. Select some and members
            on it can only book those, and are turned away from the rest.
          </p>
          <div className="space-y-1.5">
            {classTypes.map((ct) => (
              <label key={ct.id} className="flex items-center gap-2 text-sm">
                <input type="checkbox" name="class_type_ids" value={ct.id}
                       defaultChecked={selected.has(ct.id)} />
                {ct.name}
              </label>
            ))}
            {classTypes.length === 0 && (
              <p className="text-sm text-ink-3">No class types yet.</p>
            )}
          </div>
        </fieldset>
      </Section>

      <Section
        title="Commitment"
        note={f.commitment ? undefined : `Commitment and freeze terms apply to recurring plans. A ${PLAN_TYPE_LABEL[type].toLowerCase()} has none.`}
      >
        {f.commitment && (
          <div className="grid grid-cols-2 gap-3">
            <Field label="Minimum commitment (months)">
              <input name="commitment_months" type="number" min={0}
                     defaultValue={draft.commitment_months} className={inputClass} />
            </Field>
            <Field label="Cancellation notice (days)">
              <input name="cancellation_notice_days" type="number" min={0}
                     defaultValue={draft.cancellation_notice_days} className={inputClass} />
            </Field>
          </div>
        )}
        {f.freeze && (
          <div className="grid grid-cols-2 gap-3">
            <Field label="Freezing">
              <label className="flex items-center gap-2 pt-2 text-sm">
                <input type="checkbox" name="freeze_allowed" defaultChecked={draft.freeze_allowed} />
                Members may request a freeze
              </label>
            </Field>
            <Field label="Max freeze days (total)">
              <input name="max_freeze_days" type="number" min={0}
                     defaultValue={num(draft.max_freeze_days)} className={inputClass}
                     placeholder="No cap" />
            </Field>
            {draft.type === "recurring" && (
              <Field label="When a member cancels, offer">
                <select name="rescue_offer" defaultValue={draft.rescue_offer ?? "free_class"} className={inputClass}>
                  <option value="free_class">A free class on their next renewal</option>
                  <option value="freeze">A freeze instead (keeps their place and price)</option>
                </select>
              </Field>
            )}
          </div>
        )}
        <div className="grid grid-cols-2 gap-3">
          <Field label="Booking window (days)">
            <input name="booking_window_days" type="number" min={0}
                   defaultValue={num(draft.booking_window_days)} className={inputClass}
                   placeholder="Studio default" />
          </Field>
          <Field label="Max bookings per day">
            <input name="max_bookings_per_day" type="number" min={0}
                   defaultValue={num(draft.max_bookings_per_day)} className={inputClass}
                   placeholder="Studio default" />
          </Field>
        </div>
        <p className="text-xs text-ink-3">
          Both override the studio setting for members on this plan, and unlike price
          they take effect immediately for everyone.
        </p>
      </Section>

      {peakHours && (
        <Section
          title="Peak hours"
          note={
            unlimitedRecurring
              ? "How many of this studio's peak classes this plan may book. Leave it empty for no limit."
              : undefined
          }
        >
          {unlimitedRecurring ? (
            <div className="grid grid-cols-2 gap-3">
              <Field label="Peak classes allowed">
                <input name="peak_allowance" type="number" min={0}
                       defaultValue={num(draft.peak_allowance)}
                       className={inputClass} placeholder="No limit" />
                <p className="mt-1 text-xs text-ink-3">
                  Nought means this plan may not book peak classes at all, which is
                  not the same as no limit.
                </p>
              </Field>
              <Field label="Per">
                <select name="peak_allowance_period"
                        defaultValue={draft.peak_allowance_period} className={inputClass}>
                  <option value="week">week</option>
                  <option value="month">month</option>
                </select>
                <p className="mt-1 text-xs text-ink-3">
                  A fixed week, from whichever day your week starts on — not a
                  rolling seven days.
                </p>
              </Field>
            </div>
          ) : (
            <p className="text-xs text-ink-3">
              A peak limit only applies to a plan with unlimited classes. This one
              already includes a set number, and that number is its limit — a
              missed class costs a class, so a second penalty on top would charge
              twice for it.
            </p>
          )}
        </Section>
      )}

      {/* Decision 22/31: which purchases earn the instructor the conversion
          bonus. Shown only while the studio runs the bonus (all_off = no trace). */}
      {conversionOn && (
        <Section title="Conversion bonus">
          <Field label="Qualifying purchase">
            <label className="flex items-center gap-2 pt-2 text-sm">
              <input type="checkbox" name="counts_for_conversion" defaultChecked={draft.counts_for_conversion} />
              Buying this plan counts toward the conversion bonus
            </label>
            <p className="mt-1 text-xs text-ink-3">
              When a new member buys this plan within the window, the instructor of their
              first-ever class earns the bonus. Leave off for plans that should not qualify
              (a drop-in, say).
            </p>
          </Field>
        </Section>
      )}

      <Section
        title="Maximum sold"
        note="The most of this plan you will ever sell. Leave it empty for no cap. Refunded sales do not count, and a checkout in progress holds a place."
      >
        <Field label="Maximum sold">
          <input name="max_sold" type="number" min={1} defaultValue={num(draft.max_sold ?? null)}
                 className={inputClass} placeholder="No cap" />
          <p className="mt-1 text-xs text-ink-3">When it is reached the plan shows Sold out and cannot be bought. You can raise it any time.</p>
        </Field>
      </Section>

      {seatCaps && (
        <Section
          title="Places"
          note="How many members may hold this plan at once. Leave it empty and there is no limit, which is how every plan starts."
        >
          <div className="grid grid-cols-2 gap-3">
            <Field label="Limit to">
              <input name="max_active_members" type="number" min={1} value={cap}
                     onChange={(e) => setCap(e.target.value)}
                     className={inputClass} placeholder="No limit" />
              <p className="mt-1 text-xs text-ink-3">members at a time</p>
            </Field>
            {cap !== "" && (
              <Field label="Say how many are left when">
                <input name="show_remaining_below" type="number" min={1}
                       defaultValue={num(draft.show_remaining_below)}
                       className={inputClass} placeholder="Never say" />
                <p className="mt-1 text-xs text-ink-3">
                  or fewer places remain. Empty and the number is never shown.
                </p>
              </Field>
            )}
          </div>

          {cap !== "" && (
            <Field label="When it is full">
              <select name="on_limit_reached" defaultValue={draft.on_limit_reached}
                      className={inputClass}>
                <option value="hide">Hide it from members</option>
                <option value="staff_only">Leave it sellable at the desk only</option>
              </select>
              <p className="mt-1 text-xs text-ink-3">
                Either way the desk is stopped from selling past the limit — this
                is only what a member sees.
              </p>
            </Field>
          )}

          {mode === "edit" && taken !== null && cap !== "" && Number(cap) < taken && (
            <div className="rounded border border-coral bg-coral-tint px-3 py-2.5 text-[13px] leading-[19px] text-ink">
              <span className="num">{taken}</span> member{taken === 1 ? " holds" : "s hold"} this
              plan already, which is more than a limit of <span className="num">{cap}</span>.
              Nobody is removed and nobody is repriced — the plan simply sells to
              nobody else until enough places come free.
            </div>
          )}

          <p className="text-xs text-ink-3">
            A member who cancels frees their place and buys at whatever the plan
            costs on the day they come back. A member who freezes keeps their
            place and their price — that is what freezing is.
          </p>
        </Section>
      )}

      <div className="flex items-center gap-4">
        <Submit label={mode === "create" ? "Create plan" : "Save changes"} />
        <Link href="/plans" className="text-sm text-ink-2 underline underline-offset-4">
          Cancel
        </Link>
      </div>
    </form>
  );
}
