"use client";

import { useMemo, useState, useTransition } from "react";
import { buttonClass, buttonQuietClass, inputClass, SectionLabel } from "@/components/ui";
import {
  STATUS_LABEL, STATUS_TONE, leaderboardCsv, sortLeaderboard, studioDay, type LeaderboardRow,
} from "@/lib/creator-status";
import { dayMonth, monthName } from "@/lib/creator";
import { confirmWinners, scoreCreator, withdrawPrize } from "../../../actions";

export type Board = {
  campaign: {
    id: string; name: string; winners_per_round: number; prize_classes: number; prize_validity_days: number;
    posting_days: number; selection_day: number; rubric: string[]; not_selected_line: string | null;
  };
  timezone: string; today: string;
  round: { month: string; selection_date: string; next_round: string; closed_at: string | null; can_confirm: boolean };
};

const n = (v: number | null | undefined) => (v == null ? "" : v.toLocaleString("en-US"));

/**
 * Decision 134 (c): the leaderboard, the score control (1 to 5 and a private
 * note, the rubric headings as a reminder), tick-and-confirm with a
 * confirmation sheet, Withdraw prize, and the CSV.
 */
export default function RoundBoard({ board, rows, campaignId }: { board: Board; rows: LeaderboardRow[]; campaignId: string }) {
  const { round, campaign: c, timezone: tz } = board;
  const sorted = useMemo(() => sortLeaderboard(rows), [rows]);
  const by = (l: LeaderboardRow["list"]) => sorted.filter((r) => r.list === l);
  const winners = by("winner"), eligible = by("eligible"), notYet = by("not_eligible"), moved = by("moved_on");
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [scoring, setScoring] = useState<string | null>(null);
  const [sheet, setSheet] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; message: string } | null>(null);
  const [pending, start] = useTransition();
  const canPick = round.can_confirm && !round.closed_at;
  const max = c.winners_per_round;

  const toggle = (id: string) => setPicked((s) => {
    const x = new Set(s);
    if (x.has(id)) x.delete(id); else if (x.size < max) x.add(id);
    return x;
  });
  const chosen = eligible.filter((r) => picked.has(r.id));
  const others = [...eligible.filter((r) => !picked.has(r.id)), ...notYet];
  const mailed = eligible.filter((r) => !picked.has(r.id)).length;

  const day = (iso: string | null) => (iso ? dayMonth(studioDay(iso, tz)) : "");
  const chip = (status: string) => (
    <span className={`text-[12px] ${STATUS_TONE[status] === "late" ? "text-coral" : STATUS_TONE[status] === "done" ? "text-lime-text" : "text-ink-2"}`}>
      {STATUS_LABEL[status] ?? status}
    </span>
  );
  const links = (r: LeaderboardRow) => (
    <span className="flex flex-col gap-0.5">
      {r.reel_url && <a href={r.reel_url} target="_blank" rel="noreferrer" className="text-[12px] underline underline-offset-2">Reel</a>}
      {r.post_url && <a href={r.post_url} target="_blank" rel="noreferrer" className="text-[12px] underline underline-offset-2">Feed post</a>}
    </span>
  );

  return (
    <div data-testid="creator-round">
      {msg && <p className={`mb-3 text-[13px] ${msg.ok ? "text-ink-2" : "text-coral"}`} role="status">{msg.message}</p>}

      {winners.length > 0 && (
        <>
          <SectionLabel>Winners</SectionLabel>
          <div className="space-y-2" data-testid="round-winners">
            {winners.map((w) => <WinnerCard key={w.id} w={w} tz={tz} campaignId={campaignId} round={round.month} />)}
          </div>
        </>
      )}

      <div className="mt-4 flex flex-wrap items-center justify-between gap-2">
        <SectionLabel>Leaderboard</SectionLabel>
        <button type="button" className={buttonQuietClass} onClick={() => downloadCsv(rows, tz, round.month)}>Export CSV</button>
      </div>
      <p className="mb-2 text-[12.5px] text-ink-3">
        Creators with their insights in. Not scored yet first, then score, reach, views and the earliest post.
      </p>
      {eligible.length === 0 ? (
        <p className="rounded border border-line px-3 py-3 text-[13px] text-ink-2">
          {round.closed_at
            ? `This round is closed. Everyone not picked moved on, listed under Moved on below.`
            : "Nobody has sent their insights for this round yet."}
        </p>
      ) : (
        <div className="overflow-x-auto rounded border border-line" data-testid="leaderboard">
          <table className="w-full min-w-[880px] text-left text-[13px]">
            <thead className="border-b border-line bg-paper text-[11.5px] uppercase tracking-wide text-ink-3">
              <tr>
                {canPick && <th className="px-2 py-2" aria-label="Pick" />}
                <th className="px-2 py-2">Name</th><th className="px-2 py-2">Status</th><th className="px-2 py-2">Score</th>
                <th className="px-2 py-2 text-right">Reach</th><th className="px-2 py-2 text-right">Views</th>
                <th className="px-2 py-2 text-right">Likes</th><th className="px-2 py-2 text-right">Saves</th>
                <th className="px-2 py-2 text-right">Shares</th><th className="px-2 py-2">Post</th><th className="px-2 py-2">First in</th>
              </tr>
            </thead>
            <tbody>
              {eligible.map((r) => (
                <FragmentRow key={r.id} r={r} canPick={canPick} picked={picked.has(r.id)} full={picked.size >= max}
                  onPick={() => toggle(r.id)} scoring={scoring === r.id}
                  onScore={() => setScoring(scoring === r.id ? null : r.id)} chip={chip} links={links} day={day}
                  closed={!!round.closed_at} rubric={c.rubric} campaignId={campaignId} round={round.month}
                  onSaved={() => setScoring(null)} />
              ))}
            </tbody>
          </table>
        </div>
      )}

      {canPick && (
        <div className="sticky bottom-0 mt-3 flex flex-wrap items-center gap-3 border-t border-line bg-surface py-3" data-testid="confirm-bar">
          <span className="text-[13px] text-ink-2"><span className="num font-semibold text-ink">{picked.size}</span> of {max} ticked</span>
          <button type="button" className={buttonClass} disabled={pending} onClick={() => setSheet(true)}>Confirm winners</button>
        </div>
      )}

      <SectionLabel>Not eligible yet</SectionLabel>
      {notYet.length === 0 ? (
        <p className="text-[13px] text-ink-3">Nobody.</p>
      ) : (
        <ul className="divide-y divide-line rounded border border-line" data-testid="not-eligible">
          {notYet.map((r) => (
            <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-[13px]">
              <span><span className="font-medium text-ink">{r.name}</span> <span className="text-ink-3">{r.instagram_handle}</span></span>
              <span className="text-right">{r.ineligible_reason ? <span className="text-[12px] text-ink-2">{r.ineligible_reason}</span> : chip(r.status)}</span>
            </li>
          ))}
        </ul>
      )}

      {moved.length > 0 && (
        <>
          <SectionLabel>Moved on</SectionLabel>
          <ul className="divide-y divide-line rounded border border-line">
            {moved.map((r) => (
              <li key={r.id} className="flex items-center justify-between gap-2 px-3 py-2 text-[13px]">
                <span className="text-ink">{r.name}</span>
                <span className="text-[12px] text-ink-2">
                  {r.round_override ? `In the ${monthName(r.round_override)} round` : STATUS_LABEL[r.status] ?? r.status}
                </span>
              </li>
            ))}
          </ul>
        </>
      )}

      {sheet && (
        <div className="fixed inset-0 z-50 flex items-end justify-center sm:items-center" role="dialog" aria-modal="true" data-testid="confirm-sheet">
          <button aria-label="Close" onClick={() => setSheet(false)} className="absolute inset-0 bg-black/40" />
          <div className="relative flex max-h-[85vh] w-full max-w-lg flex-col overflow-hidden rounded-t-2xl bg-surface shadow-xl sm:rounded-2xl">
            <div className="flex items-center justify-between border-b border-line px-4 py-3">
              <p className="text-[15px] font-semibold text-ink">Confirm the {monthName(round.month)} winners</p>
              <button onClick={() => setSheet(false)} className="text-[13px] text-ink-2">Close</button>
            </div>
            <div className="flex-1 space-y-3 overflow-y-auto px-4 py-4 text-[13.5px] text-ink">
              {chosen.length === 0 ? (
                <p>No winners this round.</p>
              ) : (
                <div>
                  <p className="font-medium">{chosen.length === 1 ? "The winner" : `The ${chosen.length} winners`}</p>
                  <ul className="mt-1 list-disc pl-5">{chosen.map((r) => <li key={r.id}>{r.name} <span className="text-ink-3">{r.instagram_handle}</span></li>)}</ul>
                  <p className="mt-1 text-ink-2">
                    Each gets {c.prize_classes} classes, valid {c.prize_validity_days} days from today, and the winner email.
                  </p>
                </div>
              )}
              <p className="text-ink-2">
                {others.length === 0 ? "Nobody else is in this round." : (
                  <>
                    {others.length} {others.length === 1 ? "creator moves" : "creators move"} to {monthName(round.next_round)}.
                    {" "}{mailed > 0 ? `${mailed} who sent their insights ${mailed === 1 ? "gets" : "get"} the "still in the running" email` : "Nobody gets the \"still in the running\" email"}
                    {others.length - mailed > 0 ? `; ${others.length - mailed} not yet eligible move on with no email.` : "."}
                  </>
                )}
              </p>
              {mailed > 0 && c.not_selected_line && <p className="text-[12.5px] text-ink-3">Their email includes: {c.not_selected_line}</p>}
              <p className="text-[12.5px] text-ink-3">The round closes and cannot be reopened.</p>
            </div>
            <div className="flex justify-end gap-2 border-t border-line px-4 py-3">
              <button type="button" className={buttonQuietClass} onClick={() => setSheet(false)}>Back</button>
              <button type="button" className={buttonClass} disabled={pending} data-testid="confirm-final"
                onClick={() => start(async () => {
                  const res = await confirmWinners(campaignId, round.month, chosen.map((r) => r.id));
                  setMsg(res);
                  setSheet(false);
                  if (res?.ok) setPicked(new Set());
                })}>
                {pending ? "Confirming…" : `Confirm ${chosen.length === 0 ? "no winners" : chosen.length === 1 ? "1 winner" : `${chosen.length} winners`}`}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function FragmentRow({ r, canPick, picked, full, onPick, scoring, onScore, chip, links, day, closed, rubric, campaignId, round, onSaved }: {
  r: LeaderboardRow; canPick: boolean; picked: boolean; full: boolean; onPick: () => void; scoring: boolean; onScore: () => void;
  chip: (s: string) => React.ReactNode; links: (r: LeaderboardRow) => React.ReactNode; day: (iso: string | null) => string;
  closed: boolean; rubric: string[]; campaignId: string; round: string; onSaved: () => void;
}) {
  const cols = canPick ? 11 : 10;
  return (
    <>
      <tr className="border-b border-line align-top last:border-0">
        {canPick && (
          <td className="px-2 py-2">
            <input type="checkbox" checked={picked} disabled={!picked && full} onChange={onPick} aria-label={`Pick ${r.name}`} />
          </td>
        )}
        <td className="px-2 py-2"><span className="block font-medium text-ink">{r.name}</span><span className="text-[12px] text-ink-3">{r.instagram_handle}</span></td>
        <td className="px-2 py-2">{chip(r.status)}</td>
        <td className="px-2 py-2">
          <button type="button" onClick={onScore} disabled={closed}
            className="rounded border border-line-2 px-2 py-0.5 text-[12.5px] text-ink disabled:opacity-60" data-testid="score-button">
            {r.score == null ? "Not scored yet" : <span className="num font-semibold">{r.score}</span>}
          </button>
          {r.note && <span className="mt-0.5 block max-w-[160px] truncate text-[11.5px] text-ink-3" title={r.note}>{r.note}</span>}
        </td>
        <td className="num px-2 py-2 text-right">{n(r.reach)}</td>
        <td className="num px-2 py-2 text-right">{n(r.views)}</td>
        <td className="num px-2 py-2 text-right">{n(r.likes)}</td>
        <td className="num px-2 py-2 text-right">{n(r.saves)}</td>
        <td className="num px-2 py-2 text-right">{n(r.shares)}</td>
        <td className="px-2 py-2">{links(r)}</td>
        <td className="px-2 py-2 text-[12px] text-ink-2">{day(r.first_submitted_at)}</td>
      </tr>
      {scoring && (
        <tr className="border-b border-line bg-paper">
          <td colSpan={cols} className="px-3 py-3">
            <ScoreForm r={r} rubric={rubric} campaignId={campaignId} round={round} onSaved={onSaved} />
          </td>
        </tr>
      )}
    </>
  );
}

/** One score from 1 to 5 and a private note. The rubric headings are a reminder only. */
function ScoreForm({ r, rubric, campaignId, round, onSaved }: {
  r: LeaderboardRow; rubric: string[]; campaignId: string; round: string; onSaved: () => void;
}) {
  const [score, setScore] = useState<number | null>(r.score);
  const [note, setNote] = useState(r.note ?? "");
  const [res, setRes] = useState<{ ok: boolean; message: string } | null>(null);
  const [pending, start] = useTransition();
  return (
    <div className="flex flex-wrap gap-6" data-testid="score-form">
      <div>
        <p className="text-[12px] text-ink-3">Score for {r.name}</p>
        <div className="mt-1 flex gap-1" role="radiogroup" aria-label="Score">
          {[1, 2, 3, 4, 5].map((v) => (
            <button key={v} type="button" role="radio" aria-checked={score === v} onClick={() => setScore(v)}
              className={`h-8 w-8 rounded border text-[13px] ${score === v ? "border-ink bg-ink text-paper" : "border-line-2 bg-surface text-ink"}`}>
              {v}
            </button>
          ))}
        </div>
        <textarea value={note} onChange={(e) => setNote(e.target.value)} rows={2} maxLength={2000}
          placeholder="Private note (never shown to the creator)" className={`${inputClass} mt-2 w-[320px] max-w-full`} />
        <div className="mt-2 flex items-center gap-2">
          <button type="button" className={buttonClass} disabled={pending || score == null}
            onClick={() => start(async () => {
              const out = await scoreCreator(campaignId, r.id, round, score as number, note);
              setRes(out);
              if (out?.ok) onSaved();
            })}>
            {pending ? "Saving…" : "Save score"}
          </button>
          {res && !res.ok && <span className="text-[12.5px] text-coral">{res.message}</span>}
        </div>
      </div>
      {rubric.length > 0 && (
        <div className="text-[12.5px] text-ink-2" data-testid="rubric-reminder">
          <p className="text-[12px] text-ink-3">Think about</p>
          <ul className="mt-1 list-disc pl-4">{rubric.map((h) => <li key={h}>{h}</li>)}</ul>
        </div>
      )}
    </div>
  );
}

/** A winner: the prize, each visit and its Reel, and Withdraw prize. */
function WinnerCard({ w, tz, campaignId, round }: { w: LeaderboardRow; tz: string; campaignId: string; round: string }) {
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState("");
  const [res, setRes] = useState<{ ok: boolean; message: string } | null>(null);
  const [pending, start] = useTransition();
  const p = w.prize;
  return (
    <div className="rounded border border-line bg-surface px-4 py-3" data-testid="winner-card">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="text-[14px] font-semibold text-ink">{w.name} <span className="font-normal text-ink-3">{w.instagram_handle}</span></p>
          <p className="text-[12.5px] text-ink-2">
            {STATUS_LABEL[w.status] ?? w.status}
            {p && !w.prize_withdrawn_at && <> · {p.credits_left} {p.credits_left === 1 ? "class" : "classes"} left{p.valid_until ? `, valid until ${dayMonth(p.valid_until)}` : ""}</>}
            {w.score != null && <> · scored {w.score}</>}
          </p>
          {w.prize_withdrawn_at && (
            <p className="mt-0.5 text-[12.5px] text-coral">Prize withdrawn {dayMonth(studioDay(w.prize_withdrawn_at, tz))}: {w.prize_withdrawn_note}</p>
          )}
        </div>
        {p && !w.prize_withdrawn_at && !open && (
          <button type="button" className={buttonQuietClass} onClick={() => setOpen(true)}>Withdraw prize</button>
        )}
      </div>
      {w.visits.length > 0 ? (
        <ul className="mt-2 divide-y divide-line text-[12.5px]" data-testid="winner-visits">
          {w.visits.map((v) => (
            <li key={v.id} className="flex flex-wrap items-center justify-between gap-2 py-1.5">
              <span className="text-ink">{v.class_name ?? "Class"} on {dayMonth(v.class_day)}</span>
              <span className={v.state === "overdue" ? "text-coral" : "text-ink-2"}>
                {v.reel_url ? <a href={v.reel_url} target="_blank" rel="noreferrer" className="underline underline-offset-2">Reel in</a>
                  : v.state === "overdue" ? `Reel overdue since ${dayMonth(v.due_on)}` : `Reel due ${dayMonth(v.due_on)}`}
              </span>
            </li>
          ))}
        </ul>
      ) : (
        <p className="mt-1 text-[12.5px] text-ink-3">No prize visits yet.</p>
      )}
      {open && (
        <div className="mt-3 border-t border-line pt-3">
          <p className="text-[12.5px] text-ink-2">The prize ends now and unused classes are taken back. Classes already booked stay booked. The creator is emailed this note.</p>
          <textarea value={note} onChange={(e) => setNote(e.target.value)} rows={3} maxLength={1000}
            placeholder="A note for the creator" className={`${inputClass} mt-2`} />
          <div className="mt-2 flex items-center gap-2">
            <button type="button" className={buttonClass} disabled={pending || !note.trim()}
              onClick={() => start(async () => { const out = await withdrawPrize(campaignId, round, w.id, note); setRes(out); if (out?.ok) setOpen(false); })}>
              {pending ? "Withdrawing…" : "Withdraw prize"}
            </button>
            <button type="button" className={buttonQuietClass} onClick={() => setOpen(false)}>Cancel</button>
            {res && !res.ok && <span className="text-[12.5px] text-coral">{res.message}</span>}
          </div>
        </div>
      )}
      {res?.ok && <p className="mt-2 text-[12.5px] text-ink-2">{res.message}</p>}
    </div>
  );
}

function downloadCsv(rows: LeaderboardRow[], tz: string, month: string) {
  const blob = new Blob([leaderboardCsv(rows, tz)], { type: "text/csv;charset=utf-8" });
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = `creators-round-${month.slice(0, 7)}.csv`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

