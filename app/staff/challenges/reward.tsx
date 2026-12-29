"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { saveChallengeReward, giveOrTakeBackReward, type RewardState } from "./actions";

const field = "w-full rounded-lg border border-line-2 bg-surface px-3 py-2 text-[14px] text-ink";
const lbl = "block text-[12px] font-semibold text-ink-2 mb-1";

function Save({ children }: { children: string }) {
  const { pending } = useFormStatus();
  return (
    <button disabled={pending}
            className="rounded-full bg-ink px-4 py-2 text-[13px] font-semibold text-surface disabled:opacity-60">
      {pending ? "Saving…" : children}
    </button>
  );
}

function Note({ state }: { state: RewardState }) {
  if (!state) return null;
  return (
    <p role="status"
       className={`mt-2 border-l-[3px] px-3 py-2 text-[13px] text-ink ${state.ok ? "border-lime bg-lime-tint" : "border-coral bg-coral-tint"}`}>
      {state.message}
    </p>
  );
}

/**
 * Decision 153 (7): the "Automatic reward" panel on the challenge page. Open
 * until the first reward is given, then locked and says so.
 */
export function RewardPanel({
  challengeId, kind, classes, firstDay, lastDay, locked, suggestFirst, suggestLast, startError,
}: {
  challengeId: string; kind: string; classes: number; firstDay: string | null; lastDay: string | null;
  locked: boolean; suggestFirst: string; suggestLast: string; startError?: string | null;
}) {
  const [state, action] = useFormState<RewardState, FormData>(saveChallengeReward, null);
  const [k, setK] = useState(kind);

  if (locked) {
    return (
      <p className="text-[13px] text-ink-2">
        A reward has already been given for this challenge, so the automatic reward can no longer be changed.
      </p>
    );
  }
  return (
    <form action={action}>
      <input type="hidden" name="challenge_id" value={challengeId} />
      {startError && !state && (
        <p className="mb-2 border-l-[3px] border-coral bg-coral-tint px-3 py-2 text-[13px] text-ink">
          The challenge was created, but the reward was not saved: {startError}
        </p>
      )}
      <label className={lbl} htmlFor="panel_reward_kind">Reward type</label>
      <select id="panel_reward_kind" name="reward_kind" value={k} onChange={(e) => setK(e.target.value)}
              className={`${field} sm:max-w-xs`}>
        <option value="text">Text only</option>
        <option value="free_class">Free class</option>
      </select>
      {k === "free_class" && (
        <>
          <div className="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-3">
            <div><label className={lbl} htmlFor="panel_reward_classes">How many classes</label>
              <input id="panel_reward_classes" name="reward_classes" type="number" min={1} max={10}
                     defaultValue={classes || 1} required className={`${field} num`} /></div>
            <div><label className={lbl} htmlFor="panel_reward_first">Can be used from</label>
              <input id="panel_reward_first" name="reward_first_day" type="date" required
                     defaultValue={firstDay ?? suggestFirst} className={`${field} num`} /></div>
            <div><label className={lbl} htmlFor="panel_reward_last">Can be used until</label>
              <input id="panel_reward_last" name="reward_last_day" type="date" required
                     defaultValue={lastDay ?? suggestLast} className={`${field} num`} /></div>
          </div>
          <p className="mt-2 text-[12px] text-ink-3">
            Every member who completes the challenge gets the free class on the first day, with no step
            from you. Members who have already completed it are included. It books any group class,
            takes no payment, and must be booked by the last day. Once the first reward is given,
            this can no longer be changed.
          </p>
        </>
      )}
      {k !== "free_class" && (
        <p className="mt-2 text-[12px] text-ink-3">
          Text only. You fulfil the reward yourself. Nothing is put on a member&rsquo;s account.
        </p>
      )}
      <div className="mt-3"><Save>Save reward</Save></div>
      <Note state={state} />
    </form>
  );
}

/**
 * Decision 153 (6): "Give reward" or "Take back" beside one member, with the
 * reason asked for in place. Both are manager-up and audited in SQL.
 */
export function RewardAction({
  challengeId, memberId, what, early,
}: {
  challengeId: string; memberId: string; what: "give" | "take_back"; early: boolean;
}) {
  const [open, setOpen] = useState(false);
  const [state, action] = useFormState<RewardState, FormData>(giveOrTakeBackReward, null);
  const label = what === "give" ? "Give reward" : "Take back";

  if (state?.ok) return <span className="text-[12px] text-ink-2">{state.message}</span>;
  if (!open) {
    return (
      <button type="button" onClick={() => setOpen(true)}
              className="text-[12px] font-semibold text-ink underline underline-offset-4">
        {label}
      </button>
    );
  }
  return (
    <form action={action} className="mt-2 w-full">
      <input type="hidden" name="challenge_id" value={challengeId} />
      <input type="hidden" name="member_id" value={memberId} />
      <input type="hidden" name="what" value={what} />
      <label className={lbl} htmlFor={`reason-${what}-${memberId}`}>
        {what === "give" ? "Why are you giving it by hand?" : "Why are you taking it back?"}
      </label>
      <input id={`reason-${what}-${memberId}`} name="reason" required maxLength={200} className={field}
             placeholder={what === "give" ? "e.g. Missed one class through injury" : "e.g. Given to the wrong member"} />
      <p className="mt-1 text-[11px] text-ink-3">
        {what === "give"
          ? early
            ? "It goes on their account now and can be used from today, before the first day you set."
            : "It goes on their account now and can be used from today until the last day."
          : "Their free class is removed. It cannot be taken back once a class is booked with it."}
      </p>
      <div className="mt-2 flex items-center gap-3">
        <Save>{label}</Save>
        <button type="button" onClick={() => setOpen(false)} className="text-[12px] text-ink-2 underline underline-offset-4">
          Cancel
        </button>
      </div>
      <Note state={state} />
    </form>
  );
}
