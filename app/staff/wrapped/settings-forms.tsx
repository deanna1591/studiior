"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Field, Notice, buttonQuietClass, inputClass } from "@/components/ui";
import { saveWrappedSettings, saveWrappedFont, removeWrappedFont, type WrappedState } from "./actions";

export type AdminPlan = { id: string; name: string; active: boolean; buyable: boolean };
export type AdminSeason = {
  id: string; thanks_body: string | null; thanks_from: string | null;
  offer_pct: number | null; offer_hours: number | null; offer_plan_ids: string[];
  goal_plan_1: string | null; goal_plan_2: string | null; goal_plan_3: string | null;
  badge_plan_ids: string[];
};

function Save({ label = "Save" }: { label?: string }) {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : label}</button>;
}

function Group({
  title, about, group, seasonId, children, testid,
}: { title: string; about: string; group: string; seasonId: string; children: React.ReactNode; testid: string }) {
  const [state, action] = useFormState<WrappedState, FormData>(saveWrappedSettings, null);
  return (
    <form action={action} className="rounded-xl border border-line bg-surface p-4" data-testid={testid}>
      <input type="hidden" name="season_id" value={seasonId} />
      <input type="hidden" name="group" value={group} />
      <p className="text-[15px] font-semibold leading-[22px] text-ink">{title}</p>
      <p className="mb-3 mt-0.5 text-[12px] leading-[17px] text-ink-3">{about}</p>
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
      <div className="space-y-3">{children}</div>
      <div className="mt-3"><Save /></div>
    </form>
  );
}

const check = "inline-flex items-center gap-2 text-[14px] leading-[20px] text-ink";

/**
 * Decision 152, build 4 — the season's settings, one group per form, each
 * saved by wrapped_save_settings with an audit row. A change here never moves
 * an offer a member has already started (the offer keeps its own copy).
 */
export function SettingsForms({
  season, plans, defaultThanks, defaultFrom,
}: { season: AdminSeason; plans: AdminPlan[]; defaultThanks: string; defaultFrom: string }) {
  const active = plans.filter((p) => p.active);
  // Goal mapping: only plans a member can buy are offered. One already saved
  // stays listed, marked, so saving the form does not silently drop it.
  const goalOptions = (saved: string | null) =>
    plans.filter((p) => p.buyable || p.id === saved);
  const goal = (n: 1 | 2 | 3, saved: string | null) => (
    <Field label={`${n} ${n === 1 ? "class" : "classes"} a week`}>
      <select name={`goal_plan_${n}`} defaultValue={saved ?? ""} className={inputClass}>
        <option value="">No plan (show the total only)</option>
        {goalOptions(saved).map((p) => (
          <option key={p.id} value={p.id}>{p.name}{p.buyable ? "" : " (members cannot buy this now)"}</option>
        ))}
      </select>
    </Field>
  );
  return (
    <div className="grid max-w-2xl gap-4">
      <Group title="Thank-you slide" group="thanks" seasonId={season.id} testid="wrapped-set-thanks"
             about="The note members read near the end, and the name it is signed with. Leave either empty to use the wording shown in grey. {brand} is replaced by your season's brand name.">
        <Field label="Thank-you text" hint="Up to 600 characters.">
          <textarea name="thanks_body" rows={4} maxLength={600} defaultValue={season.thanks_body ?? ""}
                    placeholder={defaultThanks} className={inputClass} />
        </Field>
        <Field label="Signed name">
          <input name="thanks_from" maxLength={80} defaultValue={season.thanks_from ?? ""}
                 placeholder={defaultFrom} className={inputClass} />
        </Field>
      </Group>

      <Group title="Wrapped offer" group="offer" seasonId={season.id} testid="wrapped-set-offer"
             about="A percent off the chosen plans, starting when a member first opens their Wrapped and lasting the hours below. One use per member. Clear the percent to have no offer. An offer already started keeps its own percent, plans and end.">
        <div className="grid grid-cols-2 gap-3">
          <Field label="Percent off">
            <input name="offer_pct" type="number" min={1} max={100} step={1} defaultValue={season.offer_pct ?? ""} className={inputClass} />
          </Field>
          <Field label="Hours it lasts">
            <input name="offer_hours" type="number" min={1} max={720} step={1} defaultValue={season.offer_hours ?? ""} className={inputClass} />
          </Field>
        </div>
        <fieldset>
          <legend className="mb-1.5 block text-[13px] font-medium leading-[18px] text-ink">Plans the offer applies to</legend>
          <div className="grid gap-1.5">
            {plans.filter((p) => p.active || season.offer_plan_ids.includes(p.id)).map((p) => (
              <label key={p.id} className={check}>
                <input type="checkbox" name="offer_plan_ids" value={p.id} defaultChecked={season.offer_plan_ids.includes(p.id)} />
                <span>
                  {p.name}{p.active ? "" : " (not active)"}
                  {/* Build 6c: a ticked plan that is not on sale online is left out of the offer. */}
                  {season.offer_plan_ids.includes(p.id) && !p.buyable && (
                    <span className="block text-[12px] leading-4 text-coral-deep" data-testid="wrapped-offer-plan-warning">
                      Cannot be bought online now, so it is left out of the offer.
                    </span>
                  )}
                </span>
              </label>
            ))}
          </div>
        </fieldset>
      </Group>

      <Group title="Goal slide: which plan fits each goal" group="goal" seasonId={season.id} testid="wrapped-set-goal"
             about={`On "What's your goal?" a member picks 1, 2 or 3 classes a week and sees the plan you choose here. Only plans a member can buy today are listed.`}>
        {goal(1, season.goal_plan_1)}
        {goal(2, season.goal_plan_2)}
        {goal(3, season.goal_plan_3)}
      </Group>

      <Group title="Founding badge plan" group="badge" seasonId={season.id} testid="wrapped-set-badge"
             about="A member who holds or held one of these plans gets the Founding Member badge on their first class slide. Tick none for no badge.">
        <div className="grid gap-1.5">
          {(active.length ? plans.filter((p) => p.active || season.badge_plan_ids.includes(p.id)) : plans).map((p) => (
            <label key={p.id} className={check}>
              <input type="checkbox" name="badge_plan_ids" value={p.id} defaultChecked={season.badge_plan_ids.includes(p.id)} />
              {p.name}{p.active ? "" : " (not active)"}
            </label>
          ))}
        </div>
      </Group>
    </div>
  );
}

/**
 * The studio's own heading font, regular and italic. Stored privately, never
 * in the app's code, and loaded only inside Wrapped. The licence line is a
 * required tick: the browser will not send the form without it and the
 * database refuses a font without it.
 */
export function FontForm({ font }: { font: { regular: string | null; italic: string | null } | null }) {
  const [state, action] = useFormState<WrappedState, FormData>(saveWrappedFont, null);
  const [removed, removeAction] = useFormState<WrappedState, FormData>(removeWrappedFont, null);
  const note = state ?? removed;
  const has = Boolean(font?.regular || font?.italic);
  const file = "block w-full text-[13px] file:mr-3 file:rounded file:border-0 file:bg-ink file:px-3 file:py-1.5 file:text-[13px] file:text-paper";
  return (
    <div className="max-w-2xl rounded-xl border border-line bg-surface p-4" data-testid="wrapped-font">
      <p className="text-[15px] font-semibold leading-[22px] text-ink">Studio heading font</p>
      <p className="mb-3 mt-0.5 text-[12px] leading-[17px] text-ink-3">
        Your own serif for Wrapped headings, as woff2, otf or ttf, up to 2 MB each. It is stored privately
        and loads only inside Wrapped. With none uploaded, headings use Instrument Serif.
      </p>
      {note && <Notice kind={note.ok ? "ok" : "error"}>{note.message}</Notice>}
      <p className="mb-3 text-[13px] leading-[19px] text-ink-2" data-testid="wrapped-font-state">
        Regular: {font?.regular ? "uploaded" : "none"}. Italic: {font?.italic ? "uploaded" : "none"}.
      </p>
      <form action={action} className="space-y-3">
        <Field label="Regular">
          <input type="file" name="regular" accept=".woff2,.otf,.ttf" className={file} />
        </Field>
        <Field label="Italic">
          <input type="file" name="italic" accept=".woff2,.otf,.ttf" className={file} />
        </Field>
        <label className={check}>
          <input type="checkbox" name="licence" required data-testid="wrapped-font-licence" />
          I confirm our licence covers use in this app
        </label>
        <div><Save label="Upload font" /></div>
      </form>
      {has && (
        <form action={removeAction} className="mt-3">
          <button className="text-[13px] text-ink-2 underline underline-offset-4">Remove the font</button>
        </form>
      )}
    </div>
  );
}
