"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveBestie, type PlainState } from "./actions";
import { bestieHourLabel } from "@/lib/bestie";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

const field = "mt-1 w-full rounded border border-line bg-surface px-3 py-2 text-[13px] text-ink";

/**
 * Decision 151, build 1: Bestie Pass. Off by default. The two dates are the
 * dates a pass can be bought (the class itself may be later, 4 (i)). Prices are
 * entered in whole units and are per student.
 */
export default function BestiePassPanel({
  enabled, startsOn, endsOn, price2Major, price3Major, verifyUntil, currency, schools, headsupHour,
}: {
  enabled: boolean; startsOn: string | null; endsOn: string | null;
  price2Major: number; price3Major: number; verifyUntil: string | null; currency: string;
  schools: string[]; headsupHour: number;
}) {
  const [state, action] = useFormState<PlainState, FormData>(saveBestie, null);
  return (
    <form action={action} className="max-w-2xl">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5 text-[13px] leading-[19px] text-ink">
          <input type="checkbox" name="bestie_enabled" defaultChecked={enabled} className="mt-0.5" />
          <span>
            <span className="font-medium">Sell Bestie Pass</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              Students book one class together, 2 to 6 of them. One student pays for the whole group
              online and shares a link so each bestie claims a seat. Shown in the member app only while
              this is on and today is inside the dates below.
            </span>
          </span>
        </label>

        <div className="mt-3 grid gap-3 sm:grid-cols-2">
          <label className="block text-[13px] text-ink">
            <span className="font-medium">First day on sale</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">Leave empty to start as soon as it is on.</span>
            <input name="bestie_starts_on" type="date" defaultValue={startsOn ?? ""} className={field} />
          </label>
          <label className="block text-[13px] text-ink">
            <span className="font-medium">Last day on sale</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">Leave empty for no end date. The class itself may be later.</span>
            <input name="bestie_ends_on" type="date" defaultValue={endsOn ?? ""} className={field} />
          </label>
          <label className="block text-[13px] text-ink">
            <span className="font-medium">Price for 2 students ({currency})</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">Per student, whole units.</span>
            <input name="bestie_price_2" type="number" min={1} step={1} required defaultValue={price2Major} className={field} />
          </label>
          <label className="block text-[13px] text-ink">
            <span className="font-medium">Price for 3 to 6 students ({currency})</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">Per student, whole units.</span>
            <input name="bestie_price_3plus" type="number" min={1} step={1} required defaultValue={price3Major} className={field} />
          </label>
          <label className="block text-[13px] text-ink">
            <span className="font-medium">Student verification valid until</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              For now every Bestie seat shows &ldquo;Check ID at desk&rdquo; on the class list.
            </span>
            <input name="bestie_verify_until" type="date" defaultValue={verifyUntil ?? ""} className={field} />
          </label>
          {/* Build 6 (9 (g)): when the host is told what the cut-off will do. */}
          <label className="block text-[13px] text-ink">
            <span className="font-medium">Heads-up hour</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              The day before class, at this hour, the host gets one email if a seat is still unclaimed.
            </span>
            <select name="bestie_headsup_hour" defaultValue={String(headsupHour)} className={field}
                    data-testid="bestie-headsup-hour">
              {Array.from({ length: 24 }).map((_, h) => (
                <option key={h} value={h}>{bestieHourLabel(h)}</option>
              ))}
            </select>
          </label>
        </div>

        {/* Build 5 (8 (a)): the school list for the Student ID step. */}
        <label className="mt-3 block text-[13px] text-ink">
          <span className="font-medium">Schools</span>
          <span className="block text-[12px] leading-[18px] text-ink-3">
            One school per line. Students pick their school from this list, in this order, with
            &ldquo;Other&rdquo; always last so they can type a school that is not here. Leave empty
            and students type their school instead.
          </span>
          <textarea name="bestie_schools" rows={6} defaultValue={schools.join("\n")}
                    placeholder={"One school per line"} data-testid="bestie-schools"
                    className={field} />
        </label>

        <p className="mt-3 text-[12px] leading-[18px] text-ink-3">
          Changing a price never changes a group that has already paid.
        </p>
        <div className="mt-3"><Save /></div>
      </div>
    </form>
  );
}
