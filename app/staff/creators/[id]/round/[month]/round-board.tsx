"use client";

import { useEffect, useMemo, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { buttonClass, buttonQuietClass, inputClass, SectionLabel } from "@/components/ui";
import {
  STATUS_LABEL, STATUS_TONE, leaderboardCsv, sortLeaderboard, studioDay, type LeaderboardRow,
} from "@/lib/creator-status";
import { dayMonth, monthName } from "@/lib/creator";
import {
  NUMBERS_LINE, NUMBER_KEYS, NUMBER_LABEL, RULE_LINES, basisLine, gapLine, numberText, partsText, pointsText, readTime, readsLine,
  reasonNeeded, type RoundReads,
} from "@/lib/creator-points";
import { confirmWinners, enterNumbers, readNumbersNow, withdrawPrize } from "../../../actions";

export type Board = {
  campaign: {
    id: string; name: string; winners_per_round: number; prize_classes: number; prize_validity_days: number;
    posting_days: number; selection_day: number; not_selected_line: string | null;
  };
  timezone: string; today: string;
  round: { month: string; selection_date: string; next_round: string; closed_at: string | null; can_confirm: boolean } & RoundReads;
};

/**
 * Decision 134 (c) and (p): the leaderboard ranked by engagement points, with the
 * numbers behind each rank and the reading they came from; Read now; numbers
 * typed in by hand; the suggested winner confirmed with one tap, or somebody
 * else ticked with a short reason; Withdraw prize, and the CSV.
 */
export default function RoundBoard({ board, rows, campaignId }: { board: Board; rows: LeaderboardRow[]; campaignId: string }) {
  const { round, campaign: c, timezone: tz } = board;
  const sorted = useMemo(() => sortLeaderboard(rows), [rows]);
  const by = (l: LeaderboardRow["list"]) => sorted.filter((r) => r.list === l);
  const winners = by("winner"), eligible = by("eligible"), notYet = by("not_eligible"), moved = by("moved_on");
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [opened, setOpened] = useState<string | null>(null);
  const [reason, setReason] = useState("");
  const router = useRouter();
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
  const suggested = eligible.filter((r) => r.suggested);
  const needsReason = reasonNeeded(eligible, picked, max);

  // While a read is under way the numbers arrive on their own.
  useEffect(() => {
    if (!round.reading_now) return;
    const t = setInterval(() => router.refresh(), 20000);
    return () => clearInterval(t);
  }, [round.reading_now, router]);

  const confirm = (ids: string[], why: string) => start(async () => {
    const res = await confirmWinners(campaignId, round.month, ids, why);
    setMsg(res);
    if (res?.ok) { setSheet(false); setPicked(new Set()); setReason(""); }
  });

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
      <div className="mb-3 rounded border border-line bg-paper px-3 py-2.5 text-[12.5px] text-ink-2" data-testid="ranking-rule">
        <p>{NUMBERS_LINE}</p>
        {RULE_LINES.map((l) => <p key={l} className="mt-1">{l}</p>)}
      </div>
      {!round.closed_at && (
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2 text-[12.5px]" data-testid="round-reads">
          <span className={round.last_read?.status === "failed" && !round.reading_now ? "text-coral" : "text-ink-2"}>{readsLine(round, tz, dayMonth)}</span>
          <span className="flex items-center gap-2">
            {round.read_now_used && !round.reading_now && <span className="text-ink-3">Read now was used today.</span>}
            <button type="button" className={buttonQuietClass} disabled={pending || !round.can_read_now} data-testid="read-now"
              title="Reads the public numbers now. Once a day."
              onClick={() => start(async () => { setMsg(await readNumbersNow(campaignId, round.month)); })}>
              {round.reading_now ? "Reading…" : "Read now"}
            </button>
          </span>
        </div>
      )}
      {suggested.length > 0 && (
        <div className="mb-3 rounded border border-ink px-4 py-3" data-testid="suggested-winner">
          <p className="text-[12px] uppercase tracking-wide text-ink-3">Suggested {suggested.length === 1 ? "winner" : "winners"}</p>
          {suggested.map((r) => (
            <p key={r.id} className="text-[15px] font-semibold text-ink">
              {r.name} <span className="font-normal text-ink-2">{pointsText(r.points)} points</span>
            </p>
          ))}
          {canPick ? (
            <>
              <p className="mt-1 text-[12.5px] text-ink-2">
                Confirming gives {suggested.length === 1 ? "them" : "each"} {c.prize_classes} classes, valid {c.prize_validity_days} days, and sends the winner
                email. The other {eligible.length - suggested.length + notYet.length} move to {monthName(round.next_round)}
                {eligible.length > suggested.length ? `, and ${eligible.length - suggested.length} with a Reel in get the "still in the running" email` : ""}.
                The round closes and cannot be reopened.
              </p>
              <button type="button" className={`${buttonClass} mt-2`} disabled={pending} data-testid="confirm-suggested"
                onClick={() => confirm(suggested.map((r) => r.id), "")}>
                {pending ? "Confirming…" : suggested.length === 1 ? `Confirm ${suggested[0].name}` : `Confirm ${suggested.length} winners`}
              </button>
              <p className="mt-1.5 text-[12.5px] text-ink-3">To choose somebody else, tick them below and say why.</p>
            </>
          ) : <p className="mt-1 text-[12.5px] text-ink-2">You can confirm from {dayMonth(round.selection_date)}. Nothing is sent before then.</p>}
        </div>
      )}
      {eligible.length === 0 ? (
        <p className="rounded border border-line px-3 py-3 text-[13px] text-ink-2">
          {round.closed_at
            ? `This round is closed. Everyone not picked moved on, listed under Moved on below.`
            : "Nobody has sent a Reel link for this round yet."}
        </p>
      ) : (
        <div className="overflow-x-auto rounded border border-line" data-testid="leaderboard">
          <table className="w-full min-w-[980px] text-left text-[13px]">
            <thead className="border-b border-line bg-paper text-[11.5px] uppercase tracking-wide text-ink-3">
              <tr>
                {canPick && <th className="px-2 py-2" aria-label="Pick" />}
                <th className="px-2 py-2 text-right">Rank</th><th className="px-2 py-2">Name</th><th className="px-2 py-2 text-right">Points</th>
                {NUMBER_KEYS.map((k) => <th key={k} className="px-2 py-2 text-right">{NUMBER_LABEL[k]}</th>)}
                <th className="px-2 py-2">Reading used</th><th className="px-2 py-2">Post</th><th className="px-2 py-2" aria-label="More" />
              </tr>
            </thead>
            <tbody>
              {eligible.map((r) => (
                <RankRow key={r.id} r={r} tz={tz} canPick={canPick} picked={picked.has(r.id)} full={picked.size >= max}
                  onPick={() => toggle(r.id)} open={opened === r.id} onOpen={() => setOpened(opened === r.id ? null : r.id)}
                  chip={chip} links={links} day={day} closed={!!round.closed_at} campaignId={campaignId} round={round.month} />
              ))}
            </tbody>
          </table>
        </div>
      )}

      {canPick && (
        <div className="sticky bottom-0 mt-3 flex flex-wrap items-center gap-3 border-t border-line bg-surface py-3" data-testid="confirm-bar">
          <span className="text-[13px] text-ink-2"><span className="num font-semibold text-ink">{picked.size}</span> of {max} ticked</span>
          <button type="button" className={buttonClass} disabled={pending} onClick={() => setSheet(true)}>Confirm this choice</button>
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
                    {" "}{mailed > 0 ? `${mailed} who sent a Reel ${mailed === 1 ? "gets" : "get"} the "still in the running" email` : "Nobody gets the \"still in the running\" email"}
                    {others.length - mailed > 0 ? `; ${others.length - mailed} not yet eligible move on with no email.` : "."}
                  </>
                )}
              </p>
              {mailed > 0 && c.not_selected_line && <p className="text-[12.5px] text-ink-3">Their email includes: {c.not_selected_line}</p>}
              {needsReason && (
                <label className="block text-[13px] font-medium">Why not the suggested {max === 1 ? "winner" : "winners"}?
                  <input value={reason} onChange={(e) => setReason(e.target.value)} maxLength={300} className={inputClass}
                    data-testid="override-reason" placeholder="A few words, kept on record" />
                </label>
              )}
              <p className="text-[12.5px] text-ink-3">The round closes and cannot be reopened.</p>
              {msg && !msg.ok && <p className="text-[12.5px] text-coral" role="alert">{msg.message}</p>}
            </div>
            <div className="flex justify-end gap-2 border-t border-line px-4 py-3">
              <button type="button" className={buttonQuietClass} onClick={() => setSheet(false)}>Back</button>
              <button type="button" className={buttonClass} disabled={pending || (needsReason && !reason.trim())} data-testid="confirm-final"
                onClick={() => confirm(chosen.map((r) => r.id), needsReason ? reason : "")}>
                {pending ? "Confirming…" : `Confirm ${chosen.length === 0 ? "no winners" : chosen.length === 1 ? "1 winner" : `${chosen.length} winners`}`}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

/** One creator in the ranking, and under "Numbers" what is behind the points. */
function RankRow({ r, tz, canPick, picked, full, onPick, open, onOpen, chip, links, day, closed, campaignId, round }: {
  r: LeaderboardRow; tz: string; canPick: boolean; picked: boolean; full: boolean; onPick: () => void; open: boolean; onOpen: () => void;
  chip: (s: string) => React.ReactNode; links: (r: LeaderboardRow) => React.ReactNode; day: (iso: string | null) => string;
  closed: boolean; campaignId: string; round: string;
}) {
  const reel = r.reel;
  const used = reel?.used ?? null, latest = reel?.latest ?? null;
  const gap = gapLine(reel);
  return (
    <>
      <tr className="border-b border-line align-top last:border-0" data-testid="rank-row">
        {canPick && (
          <td className="px-2 py-2">
            <input type="checkbox" checked={picked} disabled={!picked && full} onChange={onPick} aria-label={`Pick ${r.name}`} />
          </td>
        )}
        <td className="num px-2 py-2 text-right font-semibold text-ink">{r.place ?? "–"}</td>
        <td className="px-2 py-2">
          <span className="block font-medium text-ink">{r.name}</span><span className="block text-[12px] text-ink-3">{r.instagram_handle}</span>
          {r.suggested && <span className="block text-[12px] font-semibold text-lime-text">Suggested winner</span>}
          {reel?.cant_read && <span className="block text-[12px] text-coral" data-testid="cant-read">Can&apos;t read this link</span>}
          {reel?.post_cant_read && !reel.cant_read && <span className="block text-[12px] text-coral">Can&apos;t read the feed post link</span>}
        </td>
        <td className="num px-2 py-2 text-right font-semibold text-ink">{pointsText(r.points)}</td>
        {NUMBER_KEYS.map((k) => (
          <td key={k} className={`num px-2 py-2 text-right ${used && used[k] == null ? "text-[11.5px] text-ink-3" : ""}`}>{used ? numberText(used[k]) : ""}</td>
        ))}
        <td className="whitespace-nowrap px-2 py-2 text-[12px] text-ink-2">{basisLine(reel, tz) ?? "None yet"}</td>
        <td className="px-2 py-2">{links(r)}</td>
        <td className="px-2 py-2"><button type="button" onClick={onOpen} aria-expanded={open} className="text-[12.5px] underline underline-offset-2">Numbers</button></td>
      </tr>
      {open && (
        <tr className="border-b border-line bg-paper">
          <td colSpan={canPick ? 12 : 11} className="px-3 py-3 text-[12.5px] text-ink-2" data-testid="rank-detail">
            <p>{chip(r.status)}</p>
            <p className="mt-1">
              {reel?.posted_at ? `${reel.posted_known ? "Posted" : "Post sent"} ${readTime(reel.posted_at, tz)}.` : ""}
              {reel?.day7_at ? ` Day 7 is ${readTime(reel.day7_at, tz)}.` : ""} First sent to the studio {day(r.first_submitted_at)}.
            </p>
            {gap && <p className="mt-1">{gap}</p>}
            {used && NUMBER_KEYS.filter((k) => partsText(used.parts, k)).map((k) => (
              <p key={k} className="mt-1">{NUMBER_LABEL[k]}: {partsText(used.parts, k)}</p>
            ))}
            {latest && (
              <p className="mt-2 text-ink" data-testid="latest-numbers">
                Latest numbers: {NUMBER_KEYS.map((k) => `${NUMBER_LABEL[k]} ${numberText(latest[k]).replace("Not", "not")}`).join(" · ")}.
                {" "}{latest.source === "studio" ? "Entered by the studio" : "Read"} {readTime(latest.read_at, tz)}.
              </p>
            )}
            {reel?.last_failed_at && <p className="mt-1 text-coral">The link could not be read {readTime(reel.last_failed_at, tz)}.</p>}
            {reel?.cant_read && <p className="mt-1">Check that the post is public, or ask for a new link with Needs a fix on the campaign page.</p>}
            {!closed && <TypeNumbers r={r} campaignId={campaignId} round={round} />}
          </td>
        </tr>
      )}
    </>
  );
}

/** Decision 134 (p) part 7: the numbers typed in by hand, marked "Entered by the studio". */
function TypeNumbers({ r, campaignId, round }: { r: LeaderboardRow; campaignId: string; round: string }) {
  const [v, setV] = useState<Record<string, string>>({});
  const [res, setRes] = useState<{ ok: boolean; message: string } | null>(null);
  const [pending, start] = useTransition();
  return (
    <div className="mt-3 border-t border-line pt-3" data-testid="type-numbers">
      <p className="text-[12px] text-ink-3">Type the numbers for {r.name}&apos;s Reel. Leave a box empty when you can&apos;t see that number.</p>
      <div className="mt-1 flex flex-wrap items-end gap-2">
        {NUMBER_KEYS.map((k) => (
          <label key={k} className="w-24 text-[12px] text-ink-2">{NUMBER_LABEL[k]}
            <input inputMode="numeric" value={v[k] ?? ""} onChange={(e) => setV((x) => ({ ...x, [k]: e.target.value }))} className={inputClass} />
          </label>
        ))}
        <button type="button" className={buttonQuietClass} disabled={pending}
          onClick={() => start(async () => { const out = await enterNumbers(campaignId, round, r.id, v); setRes(out); if (out?.ok) setV({}); })}>
          {pending ? "Saving…" : "Save numbers"}
        </button>
      </div>
      {res && <p className={`mt-1 ${res.ok ? "text-ink-2" : "text-coral"}`} role="status">{res.message}</p>}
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
            {w.points != null && <> · {pointsText(w.points)} points</>}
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

