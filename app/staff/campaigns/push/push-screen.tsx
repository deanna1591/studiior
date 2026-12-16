"use client";

import { useEffect, useMemo, useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { fromStudioWall } from "@/lib/tz";
import {
  AUDIENCES, LINKS, TITLE_MAX, BODY_MAX, QUIET_LINE, DAY_FULL_SENTENCE,
  countChars, validateBroadcast, statusLabel,
} from "@/lib/push-broadcast";
import { appIconSrc } from "@/lib/app-banner";
import { lockScreen } from "@/lib/lock-screen";
import { previewBroadcast, sendBroadcast, cancelBroadcast, type Audience, type Preview } from "./actions";

export type HistoryRow = {
  id: string; title: string; body: string; link_kind: string; link_url: string; link_plan_id: string | null;
  audience: Audience; audience_label: string; send_at: string; quiet_shifted: boolean; status: string;
  scheduled_count: number; sent: number; delivered: number; failed: number; tapped: number; skipped: number;
  created_at: string;
};

const input =
  "w-full rounded border border-line-2 bg-surface px-2.5 py-2 text-[13px] leading-[18px] text-ink " +
  "placeholder:text-ink-3 focus:border-lime-text focus:outline-none";
const quiet = "rounded border border-line-2 bg-surface px-3 py-2 text-[13px] font-medium text-ink hover:bg-paper disabled:opacity-50";
const solid = "rounded bg-ink px-3.5 py-2 text-[13px] font-medium text-paper hover:bg-ink-2 disabled:opacity-45";

function when(iso: string, tz: string) {
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: tz, weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: true,
  }).format(new Date(iso));
}

function customPath(url: string, origin: string) {
  return url.startsWith(origin) ? url.slice(origin.length) || "/" : url;
}

export default function PushScreen({
  studioName, slug, timeZone, plans, audiences, history, initial, prefill = null,
}: {
  studioName: string;
  slug: string;
  timeZone: string;
  plans: { id: string; name: string; onSale: boolean }[];
  audiences: { id: string; name: string }[];
  history: HistoryRow[];
  initial: Preview | null;
  /** Decision 137: "Send a push" from the Demand layer opens this prefilled.
   *  Nothing sends until the owner presses Send. */
  prefill?: { title: string; body: string; link: string; note?: string | null } | null;
}) {
  const router = useRouter();
  const [title, setTitle] = useState(prefill?.title ?? "");
  const [body, setBody] = useState(prefill?.body ?? "");
  const [linkKind, setLinkKind] = useState(prefill?.link ?? "home");
  const [buyPlan, setBuyPlan] = useState("");
  const [custom, setCustom] = useState("");
  const [aud, setAud] = useState<Audience>({ kind: "everyone" });
  const [mode, setMode] = useState<"now" | "later">("now");
  const [date, setDate] = useState("");
  const [time, setTime] = useState("");
  const [preview, setPreview] = useState<Preview | null>(initial);
  const [confirm, setConfirm] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();
  const top = useRef<HTMLDivElement>(null);

  const origin = preview?.origin ?? initial?.origin ?? "";
  const onSale = plans.filter((p) => p.onSale);
  const sendAt = useMemo(() => {
    if (mode === "now" || !date || !time) return null;
    const [y, m, d] = date.split("-").map(Number);
    const [hh, mm] = time.split(":").map(Number);
    return fromStudioWall(new Date(y, m - 1, d, hh, mm, 0), timeZone).toISOString();
  }, [mode, date, time, timeZone]);
  const linkValue = linkKind === "buy" ? buyPlan : linkKind === "custom" ? custom : null;
  const v = validateBroadcast({ title, body, linkKind, linkValue }, origin, onSale.map((p) => p.id));
  const audReady = !((aud.kind === "campaign" || aud.kind === "plan") && !aud.id);

  // The live count (and quiet hours, and the day's limit) follow the audience and time.
  useEffect(() => {
    if (!audReady) return;
    let live = true;
    const t = setTimeout(async () => {
      const r = await previewBroadcast(aud, sendAt);
      if (!live) return;
      if ("error" in r) setErr(r.error); else { setPreview(r); setErr(null); }
    }, 250);
    return () => { live = false; clearTimeout(t); };
  }, [aud, sendAt, audReady]);

  const hint = AUDIENCES.find((a) => a.kind === aud.kind)?.hint;
  const canReview = v.ok && audReady && (mode === "now" || !!sendAt) && !!preview && !preview.day_full;

  function duplicate(h: HistoryRow) {
    setTitle(h.title);
    setBody(h.body);
    setLinkKind(h.link_kind);
    setBuyPlan(h.link_kind === "buy" ? h.link_plan_id ?? "" : "");
    setCustom(h.link_kind === "custom" ? h.link_url : "");
    setAud(h.audience);
    setMode("now");
    setMsg(null);
    top.current?.scrollIntoView({ behavior: "smooth" });
  }

  function send() {
    startTransition(async () => {
      setErr(null);
      const r = await sendBroadcast({ title, body, linkKind, linkValue, audience: aud, sendAt }, origin, onSale.map((p) => p.id));
      setConfirm(false);
      if ("error" in r) { setErr(r.error); return; }
      setMsg(r.status === "sent"
        ? `Sent to ${r.sent} ${r.sent === 1 ? "member" : "members"}${r.skipped ? `, ${r.skipped} skipped` : ""}.`
        : `Scheduled for ${when(r.sendAt, timeZone)}.`);
      setTitle(""); setBody(""); setLinkKind("home"); setBuyPlan(""); setCustom(""); setMode("now"); setDate(""); setTime("");
      router.refresh();
    });
  }

  const titleLeft = TITLE_MAX - countChars(title.trim());
  const bodyLeft = BODY_MAX - countChars(body.trim());

  return (
    <div ref={top} className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_320px]">
      <div className="space-y-5">
        <p className="text-[13px] leading-[19px] text-ink-2">
          A short push to members who have push on and agreed to news. No email goes with it, and members can turn these off without losing their booking pushes.
        </p>

        <section className="rounded border border-line bg-surface px-4 py-4">
          <h2 className="text-[15px] font-semibold text-ink">Write it</h2>
          {prefill?.note && <p className="mt-1 text-[12px] leading-[17px] text-ink-2" data-testid="draft-note">{prefill.note}</p>}
          <label className="mt-3 block">
            <span className="mb-1.5 flex justify-between text-[13px] font-medium text-ink">
              Title <span className={`font-normal ${titleLeft < 0 ? "text-coral" : "text-ink-3"}`}>{titleLeft} left</span>
            </span>
            <input value={title} onChange={(e) => setTitle(e.target.value)} className={input} placeholder="Saturday is open" />
          </label>
          <label className="mt-3 block">
            <span className="mb-1.5 flex justify-between text-[13px] font-medium text-ink">
              Message <span className={`font-normal ${bodyLeft < 0 ? "text-coral" : "text-ink-3"}`}>{bodyLeft} left</span>
            </span>
            <textarea value={body} onChange={(e) => setBody(e.target.value)} rows={3} className={input}
              placeholder="Two spots left in the 9:00 Reformer. See you there!" />
          </label>
          {v.warnings.map((w) => <p key={w} className="mt-2 rounded bg-amber-tint px-2 py-1 text-[12px] text-ink">{w}</p>)}

          <label className="mt-3 block">
            <span className="mb-1.5 block text-[13px] font-medium text-ink">When they tap it</span>
            <select value={linkKind} onChange={(e) => setLinkKind(e.target.value)} className={input}>
              {LINKS.map((l) => <option key={l.kind} value={l.kind}>{l.label}</option>)}
            </select>
          </label>
          {linkKind === "buy" && (
            <select value={buyPlan} onChange={(e) => setBuyPlan(e.target.value)} className={`${input} mt-2`}>
              <option value="">Pick a plan on sale</option>
              {onSale.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
            </select>
          )}
          {linkKind === "custom" && (
            <input value={custom} onChange={(e) => setCustom(e.target.value)} className={`${input} mt-2`}
              placeholder={`${origin}/challenges`} />
          )}
          {(title || body) && v.errors.link && <p className="mt-2 text-[12px] text-coral">{v.errors.link}</p>}
        </section>

        <section className="rounded border border-line bg-surface px-4 py-4">
          <h2 className="text-[15px] font-semibold text-ink">Who gets it</h2>
          <div className="mt-2 space-y-1.5">
            {AUDIENCES.map((a) => (
              <label key={a.kind} className="flex items-center gap-2 text-[13px] text-ink">
                <input type="radio" name="aud" checked={aud.kind === a.kind}
                  onChange={() => setAud({ kind: a.kind, id: a.kind === "campaign" ? audiences[0]?.id ?? null : a.kind === "plan" ? plans[0]?.id ?? null : null })} />
                {a.label}
              </label>
            ))}
          </div>
          {aud.kind === "campaign" && (
            audiences.length ? (
              <select value={aud.id ?? ""} onChange={(e) => setAud({ kind: "campaign", id: e.target.value })} className={`${input} mt-2`}>
                {audiences.map((a) => <option key={a.id} value={a.id}>{a.name}</option>)}
              </select>
            ) : <p className="mt-2 text-[12px] text-ink-3">No weekly-campaign audiences yet.</p>
          )}
          {aud.kind === "plan" && (
            <select value={aud.id ?? ""} onChange={(e) => setAud({ kind: "plan", id: e.target.value })} className={`${input} mt-2`}>
              {plans.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
            </select>
          )}
          {hint && <p className="mt-2 text-[12px] text-ink-3">{hint}</p>}
          <p className="mt-3 text-[13px] text-ink">
            <span className="font-semibold">{audReady ? preview?.count ?? "…" : "…"}</span>{" "}
            {preview?.count === 1 ? "member" : "members"} with push on and news allowed
          </p>
        </section>

        <section className="rounded border border-line bg-surface px-4 py-4">
          <h2 className="text-[15px] font-semibold text-ink">When</h2>
          <div className="mt-2 flex flex-wrap gap-4 text-[13px] text-ink">
            <label className="flex items-center gap-2"><input type="radio" checked={mode === "now"} onChange={() => setMode("now")} /> Send now</label>
            <label className="flex items-center gap-2"><input type="radio" checked={mode === "later"} onChange={() => setMode("later")} /> Schedule</label>
          </div>
          {mode === "later" && (
            <div className="mt-2 flex flex-wrap gap-3">
              <input type="date" value={date} onChange={(e) => setDate(e.target.value)} className="rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink" />
              <input type="time" value={time} onChange={(e) => setTime(e.target.value)} className="rounded border border-line-2 bg-surface px-2 py-1.5 text-[13px] text-ink" />
              <span className="self-center text-[11px] text-ink-3">{timeZone}</span>
            </div>
          )}
          <p className="mt-2 text-[12px] text-ink-3">Quiet hours are 9:00 pm to 8:00 am. A push in them goes at 8:00 am. At most 3 a day, and one per member in 24 hours.</p>
          {preview?.quiet && <p className="mt-2 text-[12px] text-ink">{mode === "now" ? QUIET_LINE : `This will go at ${when(preview.send_at, timeZone)}.`}</p>}
          {preview?.day_full && <p className="mt-2 text-[12px] text-coral">{DAY_FULL_SENTENCE}</p>}
        </section>

        <div className="flex flex-wrap items-center gap-3">
          <button type="button" className={solid} disabled={!canReview || pending} onClick={() => { setMsg(null); setConfirm(true); }}>
            Review and {mode === "now" ? "send" : "schedule"}
          </button>
          {msg && <span className="text-[13px] text-ink">{msg}</span>}
          {err && <span className="text-[13px] text-coral">{err}</span>}
        </div>

        <History rows={history} timeZone={timeZone} origin={origin} onDuplicate={duplicate} />
      </div>

      <aside className="lg:sticky lg:top-6 lg:self-start">
        <p className="mb-2 text-[12px] font-medium text-ink-3">Preview</p>
        <Phone studioName={studioName} icon={iconFor(slug, origin)} title={title.trim() || "Your title"} body={body.trim() || "Your message"} timeZone={timeZone} />
      </aside>

      {confirm && preview && (
        <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/40 p-4 sm:items-center" role="dialog" aria-modal="true">
          <div className="w-full max-w-md rounded-lg bg-surface p-5 shadow-xl">
            <h2 className="text-[16px] font-semibold text-ink">{mode === "now" && !preview.quiet ? "Send this push?" : "Schedule this push?"}</h2>
            <dl className="mt-3 space-y-2 text-[13px]">
              <div><dt className="text-ink-3">Title</dt><dd className="text-ink">{v.values.title}</dd></div>
              <div><dt className="text-ink-3">Message</dt><dd className="text-ink">{v.values.body}</dd></div>
              <div><dt className="text-ink-3">Opens</dt><dd className="text-ink">{LINKS.find((l) => l.kind === linkKind)?.label}{linkKind === "custom" ? `: ${customPath(custom, origin)}` : linkKind === "buy" ? `: ${onSale.find((p) => p.id === buyPlan)?.name ?? ""}` : ""}</dd></div>
              <div><dt className="text-ink-3">Who</dt><dd className="text-ink">{preview.label}, {preview.count} {preview.count === 1 ? "member" : "members"}</dd></div>
              <div><dt className="text-ink-3">When</dt><dd className="text-ink">{mode === "now" && !preview.quiet ? "Now" : when(preview.send_at, timeZone)}</dd></div>
            </dl>
            {preview.quiet && mode === "now" && <p className="mt-3 text-[13px] text-ink">{QUIET_LINE}</p>}
            {v.warnings.map((w) => <p key={w} className="mt-2 rounded bg-amber-tint px-2 py-1 text-[12px] text-ink">{w}</p>)}
            <div className="mt-5 flex gap-2">
              <button type="button" className={solid} disabled={pending} onClick={send}>
                {mode === "now" && !preview.quiet ? "Send now" : "Schedule"}
              </button>
              <button type="button" className={quiet} disabled={pending} onClick={() => setConfirm(false)}>Back</button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

// The studio's app icon, as the store banner shows it: the shipped store icon
// when there is one, else the studio's generated icon from its member host
// (the /icon route resolves the studio by host, so it cannot be read here).
function iconFor(slug: string, origin: string) {
  const src = appIconSrc(slug);
  return src.startsWith("/icon/") ? (origin ? `${origin}${src}` : null) : src;
}

function Phone({ studioName, icon, title, body, timeZone }: {
  studioName: string; icon: string | null; title: string; body: string; timeZone: string;
}) {
  // Audit wording fixes, 7 Dec (8): today's date and the time now, studio time.
  // Read after mount (and each minute), so the server render never disagrees.
  const [lock, setLock] = useState<{ date: string; time: string } | null>(null);
  useEffect(() => {
    const tick = () => setLock(lockScreen(new Date(), timeZone));
    tick();
    const t = setInterval(tick, 30_000);
    return () => clearInterval(t);
  }, [timeZone]);
  return (
    <div className="mx-auto w-[280px] rounded-[38px] border-[10px] border-[#1d1d1f] bg-gradient-to-b from-[#3b4a6b] via-[#6b5a7a] to-[#c99a84] px-3 pb-10 pt-6 shadow-lg">
      <p className="text-center text-[12px] font-medium text-white/80" data-testid="push-lock-date">{lock?.date ?? "\u00a0"}</p>
      <p className="text-center text-[56px] font-semibold leading-[60px] tracking-tight text-white" data-testid="push-lock-time">{lock?.time ?? "\u00a0"}</p>
      <div className="mt-8 rounded-2xl bg-white/80 px-3 py-2.5 backdrop-blur">
        <div className="flex items-center gap-2">
          {icon ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={icon} alt="" width={20} height={20} className="h-5 w-5 rounded-[5px] object-cover" />
          ) : (
            <span className="flex h-5 w-5 items-center justify-center rounded-md bg-ink text-[10px] font-bold text-paper">{studioName.slice(0, 1)}</span>
          )}
          <span className="flex-1 truncate text-[11px] font-medium uppercase tracking-wide text-[#3c3c43]">{studioName}</span>
          <span className="text-[11px] text-[#3c3c43]/70">now</span>
        </div>
        <p className="mt-1.5 break-words text-[13px] font-semibold leading-[17px] text-black">{title}</p>
        <p className="break-words text-[13px] leading-[17px] text-black">{body}</p>
      </div>
    </div>
  );
}

function History({ rows, timeZone, origin, onDuplicate }: {
  rows: HistoryRow[]; timeZone: string; origin: string; onDuplicate: (h: HistoryRow) => void;
}) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  const [err, setErr] = useState<string | null>(null);
  return (
    <section>
      <h2 className="text-[15px] font-semibold text-ink">Sent and scheduled</h2>
      {err && <p className="mt-2 text-[13px] text-coral">{err}</p>}
      {rows.length === 0 ? (
        <p className="mt-2 text-[13px] text-ink-3">No pushes yet.</p>
      ) : (
        <ul className="mt-2 space-y-3">
          {rows.map((h) => (
            <li key={h.id} className="rounded border border-line bg-surface px-3.5 py-3">
              <div className="flex flex-wrap items-baseline justify-between gap-2">
                <p className="text-[14px] font-semibold text-ink">{h.title}</p>
                <span className={`rounded-full px-2 py-0.5 text-[11px] ${h.status === "cancelled" ? "bg-line text-ink-3" : h.status === "scheduled" ? "bg-amber-tint text-ink" : "bg-lime-tint text-ink"}`}>
                  {statusLabel(h.status)}
                </span>
              </div>
              <p className="mt-0.5 text-[13px] text-ink-2">{h.body}</p>
              <p className="mt-1 text-[12px] text-ink-3">
                {h.audience_label} · {when(h.send_at, timeZone)}{h.quiet_shifted ? " (moved out of quiet hours)" : ""} · opens {customPath(h.link_url, origin)}
              </p>
              {h.status === "scheduled" || h.status === "cancelled" ? (
                <p className="mt-2 text-[12px] text-ink-2"><span className="font-semibold text-ink">{h.scheduled_count}</span> {h.status === "scheduled" ? "in the audience now" : "were in the audience"}</p>
              ) : (
                <div className="mt-2 flex flex-wrap gap-x-5 gap-y-1 text-[12px] text-ink-2">
                  <span><span className="font-semibold text-ink">{h.sent}</span> sent</span>
                  <span><span className="font-semibold text-ink">{h.delivered}</span> delivered</span>
                  <span><span className="font-semibold text-ink">{h.failed}</span> failed</span>
                  <span><span className="font-semibold text-ink">{h.tapped}</span> tapped</span>
                  <span><span className="font-semibold text-ink">{h.skipped}</span> skipped</span>
                </div>
              )}
              <div className="mt-2.5 flex gap-2">
                <button type="button" className={quiet} onClick={() => onDuplicate(h)}>Duplicate</button>
                {h.status === "scheduled" && (
                  <button type="button" className={quiet} disabled={pending}
                    onClick={() => startTransition(async () => {
                      setErr(null);
                      const r = await cancelBroadcast(h.id);
                      if ("error" in r) setErr(r.error); else router.refresh();
                    })}>
                    Cancel
                  </button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
      <p className="mt-3 text-[11px] leading-[15px] text-ink-3">
        Delivered means Apple or Google accepted it for the phone; neither says it was seen. Tapped counts each member once. Skipped means they had a push in the last 24 hours or no longer qualified when it went.
      </p>
    </section>
  );
}
