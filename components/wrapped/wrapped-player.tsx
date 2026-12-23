"use client";

import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode, type RefObject } from "react";
import type { WrappedBg, WrappedCoach, WrappedSlide, WrappedSpot, WrappedTicket } from "@/lib/wrapped-slides";
import type { WrappedCopy } from "@/lib/wrapped-copy";
import { shareSlideFor, shareFileName } from "@/lib/wrapped-share";
import { stepCoachGoal } from "@/lib/wrapped-coach-slides";
import WrappedShareSheet from "./wrapped-share";
import "./wrapped.css";

/**
 * Decision 152, build 2 — the member Wrapped, full screen.
 *
 * Draws the slides lib/wrapped-slides.mjs built, and nothing else: no figure
 * and no wording is decided here. Tap the right side for the next slide, the
 * left for the one before, hold to pause; the bars at the top fill as a slide
 * plays and it moves on by itself, except on a slide that waits (the summary).
 *
 * Only the slide on screen is in the page, so a phone animates one slide's
 * decor at a time. The glossy lettering is one SVG filter; when the first
 * second of frames shows the phone cannot keep up, the same letters are drawn
 * with a lighter method (.wr-lite) and stay that way. Reduced motion: no
 * count-up, no confetti, no auto-advance.
 *
 * Build 5: Share. A button at the top of every slide and "Share now" on the
 * summary card. The image is not a screenshot: the slide lib/wrapped-share.mjs
 * allows is drawn again in a 9:16 frame of its own (ShareFrame) with no bars,
 * no buttons, no tap zones and no countdown, plus the studio's logo, handle
 * and "Book at" line, and that frame is what becomes the 1080 by 1920 image.
 */

const DESIGN_W = 430;
const DUR = 5200;
const BG: Record<WrappedBg, string> = {
  hot: "linear-gradient(160deg,#F0127A,#FF5FA8 55%,#FFB8D8)",
  bub: "linear-gradient(170deg,#FBD3E4,#FFF0F7)",
  plum: "linear-gradient(170deg,#3B1223,#7a2450)",
  sil: "linear-gradient(170deg,#E7E8F1,#CFD2E0)",
  white: "#fff",
};
type DecTone = "pink" | "hot" | "dark" | "silverd";
const DEC: Record<DecTone, [string, string, string]> = {
  pink: ["#F0127A", "rgba(240,18,122,.55)", "#FF8FCF"],
  hot: ["#fff", "rgba(255,255,255,.7)", "#FFD1EA"],
  dark: ["#FF8FCF", "rgba(255,143,207,.6)", "#F0127A"],
  silverd: ["#23252E", "rgba(35,37,46,.5)", "#8E93A6"],
};
const DEC_OF: Record<WrappedBg, DecTone | null> = { hot: "hot", bub: "pink", plum: "dark", sil: "silverd", white: null };
const STAR = "M12 0C13 8 16 11 24 12 16 13 13 16 12 24 11 16 8 13 0 12 8 11 11 8 12 0Z";

export type WrappedPlayerProps = {
  slides: WrappedSlide[];
  /** The short brand ("RPC"): the watermark behind a slide and the logo's fallback. */
  brand: string;
  logoUrl: string | null;
  /** Where the close button goes. */
  exitHref: string;
  /** The booking page. Null in the staff preview, where the button only explains itself. */
  bookHref: string | null;
  previewNote?: string;
  labels: { close: string; previous: string; next: string };
  /** The studio's uploaded serif, when it has one: a short-lived link to the private file. */
  serifUrl?: string | null;
  /** Its italic, when the studio uploaded one. */
  serifItalicUrl?: string | null;
  /**
   * The member's first open (a server action). It starts their offer once and
   * returns its stored end with the server's clock. Never passed in the staff
   * preview, so a preview starts nothing.
   */
  onOpen?: () => Promise<{ expiresAt: string | null; now: string | null } | null>;
  /**
   * Build 6: the coach saves their goal (a server action). Not passed in the
   * staff preview, where the button only explains itself and nothing is saved.
   */
  onSaveGoal?: (kind: string, target: number) => Promise<boolean>;
  /** Build 5: what Share needs. Without it there is no Share button. */
  share?: {
    /** The summary card that goes out in place of a slide that is never shared. */
    summary: WrappedSlide;
    /** "@handle", or null when the studio has none: the line is left out. */
    handle: string | null;
    /** "Book at ...", or null. */
    bookLine: string | null;
    /** The season's words, for the image's file name. */
    season: string;
    labels: WrappedCopy["share"];
  } | null;
};

/** The offer's real end, and how far this phone's clock is from the server's. */
type OfferClock = { endsMs: number; offsetMs: number };

function useReducedMotion() {
  const [reduced, setReduced] = useState(false);
  useEffect(() => {
    const q = window.matchMedia("(prefers-reduced-motion: reduce)");
    const on = () => setReduced(q.matches);
    on();
    q.addEventListener("change", on);
    return () => q.removeEventListener("change", on);
  }, []);
  return reduced;
}

/** The glossy lettering. Two copies of the text: the outline (lite only) and the fill. */
function Gloss({ children, size, tone, style, countTo, still }: {
  children?: ReactNode; size: number; tone?: "white" | "silver"; style?: CSSProperties;
  /** Count up to this number instead of showing children. */
  countTo?: number; still?: boolean;
}) {
  const fill = useRef<HTMLSpanElement>(null);
  const outline = useRef<HTMLSpanElement>(null);
  useEffect(() => {
    if (countTo == null) return;
    const set = (v: number) => {
      if (fill.current) fill.current.textContent = String(v);
      if (outline.current) outline.current.textContent = String(v);
    };
    if (still) { set(countTo); return; }
    set(0);
    let raf = 0;
    const wait = window.setTimeout(() => {
      const st = performance.now();
      let last = -1;
      const step = (x: number) => {
        const p = Math.min(1, (x - st) / 1400);
        const v = Math.round(countTo * (1 - Math.pow(1 - p, 3)));
        // Only touch the letters when the number changes: each change repaints the gloss.
        if (v !== last) { set(v); last = v; }
        if (p < 1) raf = requestAnimationFrame(step);
      };
      raf = requestAnimationFrame(step);
    }, 400);
    return () => { window.clearTimeout(wait); cancelAnimationFrame(raf); };
  }, [countTo, still]);
  const text = countTo != null ? String(countTo) : children;
  return (
    <span className={`wr-gloss${tone ? ` wr-${tone}` : ""}`} style={{ ["--sz" as string]: `${size}px`, ...style }}>
      <span className="wr-gloss-o" aria-hidden ref={outline}>{text}</span>
      <span className="wr-gloss-f" ref={fill}>{text}</span>
    </span>
  );
}

/** The two filters behind the glossy lettering. Drawn once in the page and once inside a shared image. */
function GlossDefs() {
  return (
    <svg width="0" height="0" style={{ position: "absolute" }} aria-hidden>
      <defs>
        <filter id="wr-inflate" x="-15%" y="-25%" width="130%" height="150%" colorInterpolationFilters="sRGB">
          <feGaussianBlur in="SourceAlpha" stdDeviation="3.2" result="b" />
          <feSpecularLighting in="b" surfaceScale="7" specularConstant="1.25" specularExponent="26" lightingColor="#ffffff" result="sp">
            <feDistantLight azimuth="232" elevation="52" />
          </feSpecularLighting>
          <feComposite in="sp" in2="SourceAlpha" operator="in" result="sp2" />
          <feComposite in="SourceGraphic" in2="sp2" operator="arithmetic" k1="0" k2="1" k3="1" k4="0" result="lit" />
          <feMorphology in="SourceAlpha" operator="dilate" radius="3" result="d" />
          <feFlood floodColor="#ffffff" />
          <feComposite in2="d" operator="in" result="ol" />
          <feMerge><feMergeNode in="ol" /><feMergeNode in="lit" /></feMerge>
        </filter>
        <filter id="wr-inflateD" x="-15%" y="-25%" width="130%" height="150%" colorInterpolationFilters="sRGB">
          <feGaussianBlur in="SourceAlpha" stdDeviation="3.2" result="b" />
          <feSpecularLighting in="b" surfaceScale="6" specularConstant=".9" specularExponent="24" lightingColor="#FFD1EA" result="sp">
            <feDistantLight azimuth="52" elevation="40" />
          </feSpecularLighting>
          <feComposite in="sp" in2="SourceAlpha" operator="in" result="sp2" />
          <feComposite in="SourceGraphic" in2="sp2" operator="arithmetic" k1="0" k2="1" k3=".55" k4="0" result="lit" />
          <feMorphology in="SourceAlpha" operator="dilate" radius="3" result="d" />
          <feFlood floodColor="#4A1A2C" />
          <feComposite in2="d" operator="in" result="ol" />
          <feMerge><feMergeNode in="ol" /><feMergeNode in="lit" /></feMerge>
        </filter>
      </defs>
    </svg>
  );
}

/**
 * Confetti for a shared image: the same pieces, standing still, in places that
 * are the same every time (an image has no falling).
 */
function StillConfetti() {
  const C = ["#F0127A", "#FF8FCF", "#fff", "#F7D24E", "#4A1A2C", "#C9CCDA"];
  let seed = 7;
  const rnd = () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };
  const bits = Array.from({ length: 30 }, (_, k) => ({
    // Down the two sides only, clear of the words in the middle and the lines at the foot.
    left: `${k % 2 ? 1 + rnd() * 15 : 84 + rnd() * 13}%`, top: `${5 + rnd() * 70}%`, background: C[k % C.length],
    width: 6 + rnd() * 8, height: 8 + rnd() * 10, transform: `rotate(${Math.round(rnd() * 360)}deg)`,
    borderRadius: k % 3 ? 2 : "50%",
  }));
  return <>{bits.map((st, k) => <i key={k} className="wr-cf wr-cf-still" style={st} aria-hidden />)}</>;
}

/**
 * Build 5 — one slide drawn for sharing: 432 by 768 here, 1080 by 1920 as an
 * image. No progress bars, no close button, no tap zones, no buttons and no
 * countdown; the logo at the top, the handle and the "Book at" line at the
 * foot. Everything in it stands still at its final state.
 */
function ShareFrame({ s, brand, logoUrl, handle, bookLine, lite, frameRef }: {
  s: WrappedSlide; brand: string; logoUrl: string | null; handle: string | null; bookLine: string | null;
  lite: boolean; frameRef: RefObject<HTMLDivElement>;
}) {
  const tone = DEC_OF[s.bg];
  const nothing = () => {};
  return (
    <div className="wr-shareholder" aria-hidden>
      <div className={`wr-shareframe${s.dark ? " wr-dk" : " wr-lt"}${lite ? " wr-lite" : ""}`} ref={frameRef}
           data-testid="wrapped-share-frame" data-slide={s.kind} style={{ background: BG[s.bg] }}>
        <GlossDefs />
        <div className="wr-top">
          {logoUrl
            // eslint-disable-next-line @next/next/no-img-element
            ? <img src={logoUrl} alt={brand} />
            : <span className="wr-brand">{brand}</span>}
        </div>
        <section className="wr-s">
          {tone && <Decor tone={tone} brand={brand} />}
          <SlideBody s={s} still bookHref={null} offerClock={null} onReplay={nothing} onPreviewBook={nothing} />
          {s.confetti && <StillConfetti />}
        </section>
        {(handle || bookLine) && (
          <div className="wr-sharefoot" data-testid="wrapped-share-foot">
            {handle && <b>{handle}</b>}
            {bookLine && <span>{bookLine}</span>}
          </div>
        )}
      </div>
    </div>
  );
}

function Decor({ tone, brand }: { tone: DecTone; brand: string }) {
  const c = DEC[tone];
  const star = (x: number, y: number, s: number, col: string, d: number) => (
    <svg className="wr-star" style={{ left: `${x}%`, top: `${y}%`, width: s, height: s, animationDelay: `${d}s` }} viewBox="0 0 24 24" aria-hidden>
      <path d={STAR} fill={col} />
    </svg>
  );
  return (
    <div className={`wr-dec wr-${tone}`} aria-hidden>
      <i className="wr-orb wr-o1" /><i className="wr-orb wr-o2" />
      <div className="wr-mark">{brand}</div>
      <i className="wr-ring" style={{ borderColor: c[1] }} />
      {star(80, 9, 30, c[0], 0)}{star(6, 62, 22, c[0], .8)}{star(88, 70, 14, c[2], 1.4)}{star(14, 16, 12, c[2], .4)}
      <svg className="wr-heart" style={{ left: "40%", top: "86%" }} viewBox="0 0 60 60" fill="none">
        <path d="M30 44C13 33 9 22 16 16c6-5 12 0 14 6 2-6 8-11 14-6 7 6 3 17-14 28Zm0 0c-7 6-13 9-21 11" stroke={c[0]} strokeWidth="2.5" strokeLinecap="round" />
      </svg>
      <i className="wr-chk" style={{ ["--c" as string]: c[0] }} />
    </div>
  );
}

function Ribbon({ text, style }: { text: string; style: CSSProperties }) {
  return <div className="wr-rib" style={style} aria-hidden><span>{`✦ ${text} `.repeat(12)}</span></div>;
}

function Confetti() {
  // Made after mount, so the server and the browser never disagree on a random number.
  const [bits, setBits] = useState<CSSProperties[]>([]);
  useEffect(() => {
    const C = ["#F0127A", "#FF8FCF", "#fff", "#F7D24E", "#4A1A2C", "#C9CCDA"];
    setBits(Array.from({ length: 34 }, (_, k) => ({
      left: `${Math.random() * 100}%`, background: C[k % C.length],
      width: 6 + Math.random() * 8, height: 8 + Math.random() * 10,
      animationDelay: `${Math.random() * .9}s`, animationDuration: `${2.2 + Math.random() * 1.6}s`,
      borderRadius: k % 3 ? 2 : "50%",
    })));
  }, []);
  return <>{bits.map((s, k) => <i key={k} className="wr-cf" style={s} aria-hidden />)}</>;
}

function Face({ coach, size }: { coach: Pick<WrappedCoach, "name" | "face">; size: number }) {
  return coach.face
    // eslint-disable-next-line @next/next/no-img-element
    ? <img className="wr-av" src={coach.face} alt={coach.name} style={{ width: size, height: size }} />
    : <span className="wr-av" style={{ width: size, height: size }} aria-label={coach.name}>{(coach.name || "?")[0]}</span>;
}

/** The poster when the coach has one, else a large face card, else their initial. */
function Poster({ coach, label }: { coach: WrappedCoach; label: string }) {
  if (coach.poster) {
    return (
      <div className={`wr-poster wr-pop${coach.silver ? " wr-poster-sil" : ""}`} data-poster data-style={coach.silver ? "silver" : "pink"}>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={coach.poster} alt={label} />
      </div>
    );
  }
  if (coach.face) {
    return (
      <div className="wr-poster wr-pop" data-face-card>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={coach.face} alt={label} />
        <div className="wr-cap">{label}</div>
      </div>
    );
  }
  return (
    <div className="wr-poster wr-none wr-pop" data-face-card>
      <Gloss size={90}>{(coach.name || "?")[0]}</Gloss>
      <b>{label}</b>
    </div>
  );
}

function Odometer({ value, still }: { value: number; still: boolean }) {
  const digits = String(value).split("").map(Number);
  const [go, setGo] = useState(still);
  useEffect(() => {
    if (still) { setGo(true); return; }
    const t = window.setTimeout(() => setGo(true), 300);
    return () => window.clearTimeout(t);
  }, [still]);
  return (
    <div className="wr-pop wr-odo" aria-label={String(value)}>
      {digits.map((d, k) => (
        <div key={k} aria-hidden>
          <div className="wr-col" style={{ transform: go ? `translateY(-${d * 70}px)` : "none" }}>
            {[0, 1, 2, 3, 4, 5, 6, 7, 8, 9].map((x) => <div key={x}>{x}</div>)}
          </div>
        </div>
      ))}
    </div>
  );
}

const two = (n: number) => String(n).padStart(2, "0");
const hms = (ms: number) => {
  const r = Math.max(0, Math.floor(ms / 1000));
  return `${two(Math.floor(r / 3600))}:${two(Math.floor((r % 3600) / 60))}:${two(r % 60)}`;
};

/**
 * The offer ticket and its countdown. The time shown is the stored end minus
 * the server's clock (the phone's own clock is only used to tick), so it
 * matches the real expiry. In the staff preview it is a sample counting down
 * from the season's hours. Until the real end is known the clock line is not
 * shown at all: no deadline is ever invented.
 */
function Ticket({ ticket, clock }: { ticket: WrappedTicket; clock: OfferClock | null }) {
  const [left, setLeft] = useState<number | null>(null);
  useEffect(() => {
    let end: number | null = null, offset = 0;
    if (ticket.sampleSeconds != null) end = Date.now() + ticket.sampleSeconds * 1000;
    else if (clock) { end = clock.endsMs; offset = clock.offsetMs; }
    else if (ticket.expiresAt && ticket.serverNow) {
      end = Date.parse(ticket.expiresAt);
      offset = Date.parse(ticket.serverNow) - Date.now();
    }
    if (end == null || Number.isNaN(end)) { setLeft(null); return; }
    const tick = () => setLeft((end as number) - (Date.now() + offset));
    tick();
    const id = window.setInterval(tick, 500);
    return () => window.clearInterval(id);
  }, [ticket.sampleSeconds, ticket.expiresAt, ticket.serverNow, clock]);
  return (
    <div className="wr-up wr-d3 wr-ticket" data-testid="wrapped-ticket">
      <div className="wr-mono" style={{ color: "var(--wr-lp)" }}>{ticket.label}</div>
      <div style={{ margin: "2px 0" }}><Gloss size={64}>{ticket.off}</Gloss></div>
      <p style={{ fontWeight: 800 }}>{ticket.plans}</p>
      {left != null && (left > 0
        ? <p className="wr-clock">{ticket.endsIn} <b className="wr-timer" data-testid="wrapped-timer">{hms(left)}</b></p>
        : <p className="wr-clock">{ticket.ended}</p>)}
    </div>
  );
}

/** The usual-spot class: the coach's face, the day and time, the class, the spaces left. */
function SpotBox({ spot }: { spot: WrappedSpot }) {
  return (
    <div className="wr-up wr-d2 wr-box wr-tilt" data-testid="wrapped-spot">
      <div className="wr-mini">
        <Face coach={spot.coach} size={54} />
        <div style={{ textAlign: "left" }}>
          <div className="wr-fat" style={{ fontSize: 26, lineHeight: 1.05, color: "var(--wr-pl)" }}>{spot.when}</div>
          <p style={{ fontWeight: 700, fontSize: 14 }}>{spot.classLine}</p>
        </div>
      </div>
      {spot.spaces && <p className="wr-tag wr-pulse" style={{ marginTop: 10 }}>{spot.spaces}</p>}
    </div>
  );
}

/** "What's your goal?": 1, 2 or 3 a week, the yearly total and the plan that fits. */
function GoalBody({ s, cta, onPick }: {
  s: Extract<WrappedSlide, { kind: "goal" }>;
  cta: (label: string, style: CSSProperties, href: string) => ReactNode;
  /** Tells the player which goal is chosen, so a shared image shows that one. */
  onPick?: (k: number) => void;
}) {
  const [k, setKRaw] = useState(s.selected);
  const setK = (j: number) => { setKRaw(j); onPick?.(j); };
  const o = s.options[k] ?? s.options[0];
  return (<>
    <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-lp)" }}>{s.eyebrow}</div>
    <p className="wr-up wr-d2 wr-script" style={{ color: "#fff", ["--sz" as string]: "34px", lineHeight: 1.1, marginTop: 6 }}>{s.lead}</p>
    <div className="wr-goal wr-up wr-d3" role="group" aria-label={s.lead}>
      {s.options.map((x, j) => (
        <button type="button" key={x.perWeek} className={j === k ? "wr-sel" : undefined} aria-pressed={j === k}
                onClick={() => setK(j)}>{x.label}</button>
      ))}
    </div>
    <div className="wr-up wr-d4 wr-box" style={{ marginTop: 14 }} data-testid="wrapped-goal">
      <div style={{ lineHeight: 1 }}><Gloss size={86} key={o.total}>{String(o.total)}</Gloss></div>
      <p style={{ fontWeight: 800 }}>{s.totalLabel}</p>
      {o.planName && <p style={{ marginTop: 6, fontSize: 13 }}>{s.fitLabel} <b>{o.planName}</b></p>}
    </div>
    {o.planName && o.href && (
      <div className="wr-btns wr-up wr-d5">{cta(s.button, { background: "var(--wr-pk)", color: "#fff" }, o.href)}</div>
    )}
  </>);
}

/**
 * Build 6 — the coach's goal: full houses, first-timers or classes, with a
 * target they move with minus and plus, and a button that saves it. Inside a
 * shared image there is one goal, no minus or plus and no button.
 */
function CoachGoalBody({ s, onPick, onSave, onPreview }: {
  s: Extract<WrappedSlide, { kind: "coachGoal" }>;
  /** Tells the player which goal and target are chosen, so a shared image shows them. */
  onPick?: (k: number, target: number) => void;
  onSave?: (kind: string, target: number) => Promise<boolean>;
  onPreview: () => void;
}) {
  const [k, setK] = useState(s.selected);
  const [targets, setTargets] = useState(() => s.options.map((o) => o.target));
  const [state, setState] = useState<"idle" | "saving" | "saved" | "failed">("idle");
  const o = s.options[k] ?? s.options[0];
  const target = targets[k] ?? o.target;
  const one = s.options.length === 1;
  const pick = (j: number, t: number) => { setState("idle"); onPick?.(j, t); };
  const choose = (j: number) => { setK(j); pick(j, targets[j] ?? s.options[j].target); };
  const move = (dir: number) => {
    const t = stepCoachGoal(o.kind, target, dir);
    setTargets((cur) => cur.map((x, j) => (j === k ? t : x)));
    pick(k, t);
  };
  const save = async () => {
    if (!onSave) { onPreview(); return; }
    setState("saving");
    let ok = false;
    try { ok = await onSave(o.kind, target); } catch { ok = false; }
    setState(ok ? "saved" : "failed");
  };
  return (<>
    <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-lp)" }}>{s.eyebrow}</div>
    <p className="wr-up wr-d2 wr-script" style={{ color: "#fff", ["--sz" as string]: "34px", lineHeight: 1.1, marginTop: 6 }}>{s.lead}</p>
    <div className="wr-goal wr-up wr-d3" role="group" aria-label={s.lead}>
      {s.options.map((x, j) => (
        <button type="button" key={x.kind} className={j === k ? "wr-sel" : undefined} aria-pressed={j === k}
                onClick={() => choose(j)}>{x.label}</button>
      ))}
    </div>
    <div className="wr-up wr-d4 wr-box" style={{ marginTop: 14 }} data-testid="wrapped-coach-goal" data-kind={o.kind} data-target={target}>
      <div className="wr-step">
        {!one && <button type="button" aria-label={s.less} onClick={() => move(-1)} data-testid="wrapped-goal-less">−</button>}
        <div style={{ lineHeight: 1 }}><Gloss size={target > 999 ? 64 : 86} key={`${o.kind}-${target}`}>{String(target)}</Gloss></div>
        {!one && <button type="button" aria-label={s.more} onClick={() => move(1)} data-testid="wrapped-goal-more">+</button>}
      </div>
      <p style={{ fontWeight: 800 }}>{o.line}</p>
      <p style={{ marginTop: 6, fontSize: 13 }}>{s.note}</p>
    </div>
    {s.button && (<>
      <div className="wr-btns wr-up wr-d5">
        <button type="button" className="wr-cta" style={{ background: "var(--wr-pk)", color: "#fff" }}
                disabled={state === "saving"} onClick={save} data-testid="wrapped-goal-save">
          {state === "saving" ? s.saving : state === "saved" ? `${s.saved} ✓` : s.button}
        </button>
      </div>
      {state === "failed" && <p className="wr-up" role="alert" style={{ color: "#fff", fontSize: 13, marginTop: 8, fontWeight: 700 }}>{s.failed}</p>}
    </>)}
  </>);
}

function SlideBody({ s, still, bookHref, onReplay, onPreviewBook, offerClock, onGoalPick, onShare, shareLabel, onCoachGoalPick, onSaveGoal }: {
  s: WrappedSlide; still: boolean; bookHref: string | null;
  onReplay: () => void; onPreviewBook: () => void; offerClock: OfferClock | null;
  onGoalPick?: (k: number) => void;
  /** Build 5: "Share now" on the summary card. Not passed inside a shared image. */
  onShare?: () => void; shareLabel?: string;
  onCoachGoalPick?: (k: number, target: number) => void;
  onSaveGoal?: (kind: string, target: number) => Promise<boolean>;
}) {
  // A way on from a slide. In the staff preview (no booking page) every one of
  // them only explains itself: nothing is booked, bought or started.
  const cta = (label: string, style: CSSProperties, href: string) => bookHref
    ? <a className="wr-cta" href={href} style={style}>{label}</a>
    : <button type="button" className="wr-cta" style={style} onClick={onPreviewBook}>{label}</button>;
  const book = (label: string, style: CSSProperties) => cta(label, style, bookHref ?? "");
  const pink: CSSProperties = { background: "var(--wr-pk)", color: "#fff" };
  const nameSize = (n: string) => (n.length > 8 ? 58 : 76);

  switch (s.kind) {
    case "intro":
      return (<>
        <Ribbon text={s.ribbonTop} style={{ top: 92, transform: "rotate(-8deg)" }} />
        <div className="wr-up wr-d1 wr-mono" style={{ color: "#fff" }}>{s.eyebrow}</div>
        <h1 className="wr-up wr-d2 wr-script" style={{ color: "#fff", ["--sz" as string]: "30px", marginTop: 6 }}>{s.hey}</h1>
        <div className="wr-pop" style={{ lineHeight: 1 }}><Gloss tone="white" size={nameSize(s.name)}>{s.name}</Gloss></div>
        <p className="wr-up wr-d3" style={{ color: "#fff", fontWeight: 800, marginTop: 14 }}>{s.line}</p>
        <Ribbon text={s.ribbonBottom} style={{ bottom: 104, transform: "rotate(6deg)", background: "#fff", color: "var(--wr-pk)" }} />
      </>);
    case "classes":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-pk)" }}>{s.eyebrow}</div>
        <div className="wr-pop" style={{ lineHeight: .95, marginTop: 4 }}>
          <Gloss size={s.count > 9 ? 170 : 200} countTo={s.count} still={still} />
        </div>
        <div className="wr-up wr-d2"><span className="wr-tag wr-big2">{s.tag}</span></div>
        {s.topPercent != null
          ? <div className="wr-up wr-d3 wr-sticker" data-testid="wrapped-top">{s.topLead}<b>{s.topPercent}%</b>{s.topTail}</div>
          : <p className="wr-up wr-d3" style={{ marginTop: 14, fontWeight: 800 }}>{s.noTop}</p>}
      </>);
    case "minutes":
      return (<>
        <div className="wr-up wr-d1 wr-script" style={{ ["--sz" as string]: "40px", color: "#23252E" }}>{s.lead}</div>
        <Odometer value={s.minutes} still={still} />
        <div className="wr-up wr-d2 wr-fat" style={{ fontSize: 30, color: "#23252E", lineHeight: 1.05 }}>
          {s.label.map((l, k) => <span key={k}>{k > 0 && <br />}{l}</span>)}
        </div>
        <p className="wr-up wr-d3" style={{ marginTop: 12, fontWeight: 700, color: "#23252E" }}>{s.line}</p>
      </>);
    case "first":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-lp)" }}>{s.eyebrow}</div>
        <div className="wr-pop" style={{ lineHeight: 1, margin: "10px 0" }}><Gloss size={80}>{s.date}</Gloss></div>
        <p className="wr-up wr-d3" style={{ color: "#fff", fontWeight: 800, fontSize: 17 }}>{s.line}</p>
        {s.dayOne != null && (
          <div className="wr-up wr-d4 wr-badge">
            <div className="wr-mono" style={{ color: "var(--wr-lp)" }}>{s.dayOneLabel}</div>
            <div><Gloss size={66}>#{s.dayOne}</Gloss></div>
            <div style={{ fontSize: 13, fontWeight: 700 }}>{s.dayOneLine}</div>
            {s.founding && <div className="wr-gold" data-testid="wrapped-founding">{s.founding}</div>}
          </div>
        )}
      </>);
    case "favourite":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "#fff" }}>{s.eyebrow}</div>
        <div className="wr-pop wr-disc">
          {s.label && <div className="wr-mono" style={{ color: "var(--wr-pk)" }}>{s.label}</div>}
          <div style={{ lineHeight: 1.1 }}><Gloss size={s.name.length > 5 ? 64 : 78}>{s.name}</Gloss></div>
          {s.burn > 0 && <div style={{ fontSize: 26 }}>{"🔥".repeat(s.burn)}</div>}
        </div>
        <p className="wr-up wr-d2" style={{ fontWeight: 800, fontSize: 18, color: "#fff" }}>
          <span className="wr-chip">{s.count}</span> {s.line}
        </p>
        {s.typeLine && <p className="wr-up wr-d3" style={{ fontSize: 14, color: "#fff", fontWeight: 700 }}>{s.typeLine}</p>}
      </>);
    case "burn":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-lp)" }}>{s.eyebrow}</div>
        <div className="wr-flame" aria-hidden>🔥</div>
        <div className="wr-up wr-d2" style={{ lineHeight: 1 }}><Gloss size={120} countTo={s.flames} still={still} /></div>
        <div className="wr-up wr-d3"><span className="wr-tag wr-big2">{s.tag}</span></div>
        {s.legend && <p className="wr-up wr-d4" style={{ color: "#fff", fontWeight: 700, marginTop: 12, fontSize: 13 }}>{s.legend}</p>}
      </>);
    case "coaches": {
      // The podium: second, first, third, as far as there are coaches.
      const order = s.coaches.length === 3 ? [1, 0, 2] : s.coaches.length === 2 ? [1, 0] : [0];
      const hs = [92, 70, 56], sz = [84, 70, 64];
      return (<>
        <div className="wr-up wr-d1 wr-script wr-pkstroke" style={{ ["--sz" as string]: "38px" }}>{s.lead}</div>
        <div className="wr-pod" data-testid="wrapped-podium">
          {order.map((k) => {
            const c = s.coaches[k];
            return (
              <div key={c.rank} data-rank={c.rank} style={{ height: `${hs[k]}%` }}>
                <Face coach={c} size={sz[k]} />
                <b className="wr-fat" style={{ marginTop: 6, fontSize: 17 }}>{c.name}</b>
                <small>{c.label}</small>
                <em aria-hidden>{c.rank}</em>
              </div>
            );
          })}
        </div>
      </>);
    }
    case "topCoach":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-pl)" }}>{s.eyebrow}</div>
        <Poster coach={s.coach} label={s.coachLabel} />
        <div className="wr-up wr-d2 wr-sticker" style={{ marginTop: -18 }}><b>{s.coach.classes}</b>{s.together}</div>
      </>);
    case "persona":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-lp)" }}>{s.eyebrow}</div>
        <div className="wr-card">
          <div className="wr-in">
            <div className="wr-f" aria-hidden><Gloss tone="white" size={90}>?</Gloss></div>
            <div className="wr-b">
              <div style={{ fontSize: 64 }} aria-hidden>{s.emoji}</div>
              <div className="wr-fat" style={{ fontSize: 27, lineHeight: 1.05, padding: "0 10px", color: "var(--wr-pl)" }}>{s.persona}</div>
              <div className="wr-mono" style={{ color: "var(--wr-pk)", marginTop: 8 }}>{s.regular}</div>
            </div>
          </div>
        </div>
        <p className="wr-up wr-d4" style={{ color: "#fff", fontWeight: 800 }}>
          {s.dayLabel} <span style={{ color: "var(--wr-lp)" }}>{s.day}</span> · {s.timeLabel} <span style={{ color: "var(--wr-lp)" }}>{s.time}</span>
        </p>
        {s.line && <p className="wr-up wr-d5" style={{ color: "#fff", fontSize: 13, opacity: .9, marginTop: 6 }}>{s.line}</p>}
      </>);
    case "streak":
      return (<>
        <div className="wr-wm" aria-hidden>{`${s.watermark} `.repeat(17)}</div>
        <div className="wr-flame wr-big3">🔥<span><Gloss tone="white" size={104}>{s.weeks}</Gloss></span></div>
        <div className="wr-up wr-d2"><span className="wr-tag wr-big2">{s.tag}</span></div>
        <p className="wr-up wr-d3" style={{ marginTop: 12, fontWeight: 800 }}>{s.line}</p>
      </>);
    case "thanks":
      return (<>
        <div className="wr-up wr-d1 wr-script wr-pkstroke" style={{ ["--sz" as string]: "34px" }}>{s.lead}</div>
        <div className="wr-up wr-d2 wr-note">
          <p style={{ fontSize: 15 }}>{s.body}</p>
          <p className="wr-script" style={{ marginTop: 12, color: "var(--wr-pk)", ["--sz" as string]: "24px" }}>{s.signoff}</p>
          <p style={{ fontSize: 13, fontWeight: 800 }}>{s.from}</p>
        </div>
      </>);
    case "outro":
      return (<>
        <div className="wr-up wr-d1 wr-script" style={{ color: "#fff", ["--sz" as string]: "36px" }}>{s.lead}</div>
        <div className="wr-pop" style={{ lineHeight: 1.05 }}><Gloss tone="white" size={nameSize(s.name)}>{s.name}</Gloss></div>
        <p className="wr-up wr-d2" style={{ color: "#fff", marginTop: 12, fontWeight: 800 }}>{s.line}</p>
        <p className="wr-up wr-d3" style={{ color: "#fff", marginTop: 4 }}>{s.last}</p>
      </>);
    case "summary":
      return (<>
        <div className="wr-sum wr-up wr-d1" data-testid="wrapped-summary">
          <i className="wr-chk" style={{ ["--c" as string]: "#F0127A", position: "absolute", right: 16, top: 18 }} aria-hidden />
          <div className="wr-mono" style={{ color: "var(--wr-pk)", textAlign: "left" }}>{s.eyebrow}</div>
          <div style={{ textAlign: "left", lineHeight: 1.15 }}><Gloss size={44}>{s.name}</Gloss></div>
          <div className="wr-g">
            {s.cells.map((c) => <div key={c.label}><b>{c.value}</b><small>{c.label}</small></div>)}
            {s.coach && (
              <div className="wr-tc">
                <Face coach={s.coach} size={40} />
                <span><b>{s.coach.name}</b><small>{s.coachLabel}</small></span>
              </div>
            )}
          </div>
          {s.foot && <div className="wr-script" style={{ marginTop: 10, color: "var(--wr-pk)", ["--sz" as string]: "19px" }}>{s.foot}</div>}
        </div>
        {(s.book || onShare) && (
          <div className="wr-btns wr-up wr-d2">
            {s.book && book(s.book, { background: "#fff", color: "var(--wr-pk)" })}
            {onShare && shareLabel && (
              <button type="button" className="wr-cta" data-testid="wrapped-share-now"
                      style={{ background: "var(--wr-pl)", color: "#fff", borderColor: "#fff" }} onClick={onShare}>{shareLabel}</button>
            )}
          </div>
        )}
        {s.replay && <button type="button" className="wr-replay wr-up wr-d3" style={{ color: "#fff" }} onClick={onReplay}>{s.replay}</button>}
      </>);
    case "firstCoach":
      return (<>
        {s.eyebrow && <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-pk)" }}>{s.eyebrow}</div>}
        {s.coach && s.coachLabel && <Poster coach={s.coach} label={s.coachLabel} />}
        <p className="wr-up wr-d2 wr-fat" style={{ fontSize: 24, lineHeight: 1.1, marginTop: 12 }}>{s.minutes}</p>
        {s.flames && <p className="wr-up wr-d3" style={{ fontWeight: 800, marginTop: 6, whiteSpace: "nowrap" }}>{s.flames} {"🔥".repeat(s.flameCount)}</p>}
        <p className="wr-up wr-d4" style={{ marginTop: 4, fontSize: 14 }}>{s.line}</p>
      </>);
    case "shortClose":
      return (<>
        <div className="wr-up wr-d1 wr-script wr-pkstroke" style={{ ["--sz" as string]: "36px", lineHeight: 1.05 }}>
          {s.lead.map((l, k) => <span key={k}>{k > 0 && <br />}{l}</span>)}
        </div>
        {s.spot && <SpotBox spot={s.spot} />}
        {s.ticket && <Ticket ticket={s.ticket} clock={offerClock} />}
        <div className="wr-btns wr-up wr-d4">{cta(s.book, pink, s.href)}</div>
        <button type="button" className="wr-replay wr-up wr-d5" onClick={onReplay}>{s.replay}</button>
      </>);
    case "spot":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-pk)" }}>{s.eyebrow}</div>
        <div className="wr-up wr-d1 wr-script wr-pkstroke" style={{ ["--sz" as string]: "36px", lineHeight: 1.05, marginTop: 4 }}>{s.lead}</div>
        <SpotBox spot={s.spot} />
        <p className="wr-up wr-d3" style={{ marginTop: 12, fontWeight: 800 }}>{s.line}</p>
        <div className="wr-btns wr-up wr-d4">{cta(s.book, pink, s.href)}</div>
      </>);
    case "goal":
      return <GoalBody s={s} cta={cta} onPick={onGoalPick} />;
    case "offerEnd":
      return (<>
        <div className="wr-up wr-d1 wr-script wr-pkstroke" style={{ ["--sz" as string]: "34px", lineHeight: 1.05 }}>{s.lead}</div>
        <p className="wr-up wr-d2" style={{ marginTop: 8, fontWeight: 800 }}>{s.line}</p>
        {s.ticket && <Ticket ticket={s.ticket} clock={offerClock} />}
        <div className="wr-btns wr-up wr-d4">{cta(s.button, pink, s.href)}</div>
      </>);
    case "bookEnd":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-pk)" }}>{s.eyebrow}</div>
        <p className="wr-up wr-d2 wr-script wr-pkstroke" style={{ ["--sz" as string]: "38px", lineHeight: 1.05, marginTop: 8 }}>
          {s.lead.map((l, k) => <span key={k}>{k > 0 && <br />}{l}</span>)}
        </p>
        <p className="wr-up wr-d3" style={{ marginTop: 12, fontWeight: 800 }}>{s.line}</p>
        <div className="wr-btns wr-up wr-d4">{cta(s.book, pink, s.href)}</div>
      </>);
    // ---- Build 6: the coach version ----
    case "coachNumber": {
      const hot = s.bg === "hot";
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: hot ? "#fff" : s.dark ? "var(--wr-lp)" : "var(--wr-pl)" }}>{s.eyebrow}</div>
        <div className="wr-pop" style={{ lineHeight: s.tag ? .95 : 1, marginTop: 4 }}>
          <Gloss size={s.size} tone={hot ? "white" : undefined} countTo={s.count} still={still} />
        </div>
        {s.tag && <div className="wr-up wr-d2"><span className="wr-tag wr-big2">{s.tag}</span></div>}
        {s.lines.length > 0 && (
          <p className="wr-up wr-d3" style={{ fontWeight: 800, marginTop: s.tag ? 14 : 6, fontSize: s.tag ? undefined : 17, color: s.dark ? "#fff" : undefined }}>
            {s.lines.map((l, k) => <span key={k}>{k > 0 && <br />}{l}</span>)}
          </p>
        )}
        {s.stickers.length === 1 && (
          <div className="wr-up wr-d3 wr-sticker" data-testid="wrapped-coach-sticker"><b>{s.stickers[0].value}</b>{s.stickers[0].label}</div>
        )}
        {s.stickers.length > 1 && (
          <div className="wr-up wr-d3" style={{ display: "flex", gap: 8, marginTop: 14, justifyContent: "center", flexWrap: "wrap" }}>
            {s.stickers.map((x, k) => (
              <span key={x.label} className="wr-sticker" style={{ marginTop: 0, ["--r" as string]: k % 2 ? "rotate(2deg)" : undefined }}>
                <b>{x.value}</b>{x.label}
              </span>
            ))}
          </div>
        )}
      </>);
    }
    case "coachDate":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: s.dark ? "var(--wr-lp)" : "var(--wr-pl)" }}>{s.eyebrow}</div>
        <div className="wr-pop" style={{ lineHeight: 1.05, margin: s.dark ? "10px 0" : "6px 0 0" }}><Gloss size={s.dark ? 80 : 76}>{s.date}</Gloss></div>
        <p className="wr-up wr-d2" style={{ fontWeight: 800, fontSize: 17, color: s.dark ? "#fff" : undefined }}>{s.line}</p>
        {s.sub && <p className="wr-up wr-d4" style={{ color: s.dark ? "#fff" : undefined, marginTop: 10, fontSize: 14, opacity: .9 }}>{s.sub}</p>}
        {s.dots && (
          <div className="wr-up wr-d3 wr-reformers" data-testid="wrapped-reformers" aria-hidden>
            {Array.from({ length: s.dots.total }, (_, k) => (
              <i key={k} className={k < s.dots!.filled ? "wr-on" : undefined}
                 style={s.dots!.total > 6 ? { width: 26, height: 44, borderRadius: 9 } : undefined} />
            ))}
          </div>
        )}
        {s.sticker && <div className="wr-up wr-d4 wr-sticker"><b>{s.sticker.value}</b>{s.sticker.label}</div>}
      </>);
    case "regulars":
      return (<>
        <div className="wr-up wr-d1 wr-script wr-pkstroke" style={{ ["--sz" as string]: "38px" }}>{s.lead}</div>
        <div className="wr-regs" data-testid="wrapped-regulars">
          {s.rows.map((r, k) => (
            <div key={k} className={`wr-up wr-d${k + 2} wr-box wr-regrow`}>
              <span className="wr-av" style={{ width: 46, height: 46 }} aria-hidden>{(r.name || "?")[0]}</span>
              <b className="wr-fat" style={{ fontSize: 22, flex: 1, textAlign: "left" }}>{r.name}</b>
              <span className="wr-tag">{r.label}</span>
            </div>
          ))}
        </div>
        <p className="wr-up wr-d5" style={{ marginTop: 14, fontSize: 12.5 }}>{s.note}</p>
      </>);
    case "coachNext":
      return (<>
        <div className="wr-up wr-d1 wr-mono" style={{ color: "var(--wr-pk)" }}>{s.eyebrow}</div>
        <div className="wr-up wr-d1 wr-script wr-pkstroke" style={{ ["--sz" as string]: "36px", lineHeight: 1.05, marginTop: 4 }}>{s.lead}</div>
        <div className="wr-up wr-d2 wr-box wr-tilt" data-testid="wrapped-coach-next">
          <div className="wr-mini">
            <Face coach={s.coach} size={54} />
            <div style={{ textAlign: "left" }}>
              <div className="wr-fat" style={{ fontSize: 26, lineHeight: 1.05, color: "var(--wr-pl)" }}>{s.when}</div>
              <p style={{ fontWeight: 700, fontSize: 14 }}>{s.classLine}</p>
            </div>
          </div>
          {s.tag && <p className="wr-tag wr-pulse" style={{ marginTop: 10 }}>{s.tag}</p>}
        </div>
        <p className="wr-up wr-d3" style={{ marginTop: 12, fontWeight: 800 }}>{s.line}</p>
        {onShare && (
          <div className="wr-btns wr-up wr-d4">
            <button type="button" className="wr-cta" style={pink} onClick={onShare} data-testid="wrapped-share-classes">{s.button}</button>
          </div>
        )}
      </>);
    case "coachGoal":
      return <CoachGoalBody s={s} onPick={onCoachGoalPick} onSave={onSaveGoal} onPreview={onPreviewBook} />;
    case "coachOutro":
      return (<>
        <div className="wr-up wr-d1 wr-script" style={{ ["--sz" as string]: "34px", color: "var(--wr-pl)" }}>{s.lead}</div>
        <Poster coach={s.coach} label={s.coachLabel} />
        <p className="wr-up wr-d2" style={{ marginTop: 14, fontWeight: 800 }}>{s.line}</p>
      </>);
    case "coachSummary":
      return (<>
        <div className="wr-sum wr-up wr-d1" data-testid="wrapped-summary">
          <i className="wr-chk" style={{ ["--c" as string]: "#F0127A", position: "absolute", right: 16, top: 18 }} aria-hidden />
          <div className="wr-mono" style={{ color: "var(--wr-pk)", textAlign: "left" }}>{s.eyebrow}</div>
          <div className="wr-mini" style={{ justifyContent: "flex-start", marginTop: 4 }}>
            <Face coach={s.coach} size={58} />
            <div style={{ lineHeight: 1.15 }}><Gloss size={s.coach.name.length > 9 ? 32 : 40}>{s.coach.name}</Gloss></div>
          </div>
          <div className="wr-g">
            {s.cells.map((c) => <div key={c.label}><b>{c.value}</b><small>{c.label}</small></div>)}
          </div>
          {s.foot && <div className="wr-script" style={{ marginTop: 10, color: "var(--wr-pk)", ["--sz" as string]: "19px" }}>{s.foot}</div>}
        </div>
        {(s.book || onShare) && (
          <div className="wr-btns wr-up wr-d2">
            {s.book && (bookHref
              ? <a className="wr-cta" href={s.bookHref} target="_blank" rel="noopener noreferrer" data-testid="wrapped-book-coach"
                   style={{ background: "#fff", color: "var(--wr-pk)" }}>{s.book}</a>
              : <button type="button" className="wr-cta" style={{ background: "#fff", color: "var(--wr-pk)" }} onClick={onPreviewBook}>{s.book}</button>)}
            {onShare && shareLabel && (
              <button type="button" className="wr-cta" data-testid="wrapped-share-now"
                      style={{ background: "var(--wr-pl)", color: "#fff", borderColor: "#fff" }} onClick={onShare}>{shareLabel}</button>
            )}
          </div>
        )}
        {s.replay && <button type="button" className="wr-replay wr-up wr-d3" style={{ color: "#fff" }} onClick={onReplay}>{s.replay}</button>}
      </>);
  }
}

export default function WrappedPlayer({
  slides, brand, logoUrl, exitHref, bookHref, previewNote, labels, serifUrl, serifItalicUrl, onOpen, share = null,
  onSaveGoal,
}: WrappedPlayerProps) {
  const [offerClock, setOfferClock] = useState<OfferClock | null>(null);
  // The first open. Called once the page is really on screen (never by a
  // prefetch), it starts the member's offer once and brings back its stored
  // end. The server's clock is read against the middle of the round trip.
  const opened = useRef(false);
  useEffect(() => {
    if (!onOpen || opened.current) return;
    opened.current = true;
    const t0 = Date.now();
    onOpen().then((r) => {
      const t1 = Date.now();
      if (!r || !r.expiresAt || !r.now) return;
      const ends = Date.parse(r.expiresAt), now = Date.parse(r.now);
      if (Number.isNaN(ends) || Number.isNaN(now)) return;
      setOfferClock({ endsMs: ends, offsetMs: now - (t0 + t1) / 2 });
    }).catch(() => { /* no end known: the ticket shows no clock */ });
  }, [onOpen]);
  const [i, setI] = useState(0);
  const [run, setRun] = useState(0); // bumps on replay, so slide 0 plays again
  const [lite, setLite] = useState(false);
  const [toast, setToast] = useState(false);
  const [fit, setFit] = useState<{ scale: number; height: number } | null>(null);
  const reduced = useReducedMotion();
  const fitRef = useRef<HTMLDivElement>(null);
  const bars = useRef<(HTMLElement | null)[]>([]);
  const clock = useRef({ t0: 0, paused: false, pausedAt: 0, heldLong: false, locked: false });
  // Build 5: the slide being shared (already the one allowed in an image), and
  // the goal chosen on the goal slide, so its image shows that goal.
  const [sharing, setSharing] = useState<WrappedSlide | null>(null);
  const goalPick = useRef<number | undefined>(undefined);
  const goalTarget = useRef<number | undefined>(undefined);
  const frameRef = useRef<HTMLDivElement>(null);
  const last = slides.length - 1;
  const s = slides[Math.min(i, last)];

  const show = useCallback((k: number) => {
    setI((cur) => {
      const next = Math.max(0, Math.min(last, k));
      return next === cur ? cur : next;
    });
  }, [last]);

  // Fit the 430px canvas to the stage.
  useLayoutEffect(() => {
    const el = fitRef.current;
    if (!el) return;
    const measure = () => {
      const w = el.clientWidth, h = el.clientHeight;
      if (w > 0 && h > 0) setFit({ scale: w / DESIGN_W, height: h / (w / DESIGN_W) });
    };
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  // Is the phone keeping up with the glossy lettering? Watch the first frames.
  useEffect(() => {
    const asked = new URLSearchParams(window.location.search).get("gloss");
    if (asked === "lite") { setLite(true); return; }
    if (asked === "full") return;
    let raf = 0, prev = 0, slow = 0, n = 0;
    const step = (x: number) => {
      if (prev) { n += 1; if (x - prev > 34) slow += 1; }
      prev = x;
      if (n < 90) raf = requestAnimationFrame(step);
      else if (slow / n > 0.3) setLite(true);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
  }, []);

  // A new slide: its bar starts empty, the ones before are full.
  useEffect(() => {
    // 0 means "not started": the clock starts on the slide's first drawn frame,
    // so a page that loads in the background does not use up its first slide.
    clock.current.t0 = 0;
    goalPick.current = undefined;
    goalTarget.current = undefined;
    bars.current.forEach((b, j) => { if (b) b.style.transform = `scaleX(${j < i ? 1 : 0})`; });
  }, [i, run]);

  // The clock: fill this slide's bar, then move on (never off a slide that waits).
  useEffect(() => {
    if (reduced) {
      const b = bars.current[i];
      if (b) b.style.transform = "scaleX(1)";
      return;
    }
    let raf = 0;
    const tick = (x: number) => {
      const c = clock.current;
      if (!c.paused) {
        if (!c.t0) c.t0 = x;
        const p = (x - c.t0) / DUR;
        const b = bars.current[i];
        if (b) b.style.transform = `scaleX(${Math.max(0, Math.min(1, p))})`;
        if (p >= 1 && i < last && !s.hold) { setI(i + 1); return; }
      }
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [i, run, last, s.hold, reduced]);

  // Hold to pause; a long hold is not also a tap.
  useEffect(() => {
    const resume = (tap: boolean) => {
      const c = clock.current;
      // While the share sheet is open the slide stays paused, whatever is tapped.
      if (!c.paused || c.locked) return;
      const held = performance.now() - c.pausedAt;
      if (c.t0) c.t0 += held;
      c.paused = false;
      c.heldLong = tap && held > 350;
    };
    const up = () => resume(true);
    // The app going to the background pauses the slide too.
    const seen = () => {
      if (document.hidden) { const c = clock.current; if (!c.paused) { c.paused = true; c.pausedAt = performance.now(); } }
      else resume(false);
    };
    window.addEventListener("pointerup", up);
    window.addEventListener("pointercancel", up);
    document.addEventListener("visibilitychange", seen);
    return () => {
      window.removeEventListener("pointerup", up);
      window.removeEventListener("pointercancel", up);
      document.removeEventListener("visibilitychange", seen);
    };
  }, []);
  const down = () => {
    const c = clock.current;
    if (c.locked) return;
    c.paused = true; c.pausedAt = performance.now(); c.heldLong = false;
  };

  // Share: pause the slide for as long as the sheet is open, then carry on.
  const openShare = () => {
    if (!share) return;
    const target = shareSlideFor(s, share.summary, { goal: goalPick.current, target: goalTarget.current });
    if (!target) return;
    const c = clock.current;
    if (!c.paused) { c.paused = true; c.pausedAt = performance.now(); }
    c.locked = true; c.heldLong = false;
    setSharing(target);
  };
  const closeShare = useCallback(() => {
    const c = clock.current;
    c.locked = false;
    if (c.paused) { if (c.t0) c.t0 += performance.now() - c.pausedAt; c.paused = false; }
    c.heldLong = false;
    setSharing(null);
  }, []);
  const tap = (dir: 1 | -1) => () => {
    if (clock.current.heldLong) { clock.current.heldLong = false; return; }
    show(i + dir);
  };

  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      if (clock.current.locked) return;
      if (e.key === "ArrowRight") show(i + 1);
      else if (e.key === "ArrowLeft") show(i - 1);
      else if (e.key === "Escape") window.location.assign(exitHref);
    };
    window.addEventListener("keydown", key);
    return () => window.removeEventListener("keydown", key);
  }, [i, show, exitHref]);

  const replay = () => { setI(0); setRun((r) => r + 1); };
  const previewBook = () => { setToast(true); window.setTimeout(() => setToast(false), 2400); };

  const tone = DEC_OF[s.bg];
  // The studio's own serif, loaded only here. With an italic file the two are
  // one family; with only one file the browser slants it where italic is asked.
  const serif = useMemo(() => {
    const face = (url: string, style: string) =>
      `@font-face{font-family:'WrStudioSerif';src:url(${JSON.stringify(url)});font-style:${style};font-display:swap}`;
    const rules = [serifUrl ? face(serifUrl, "normal") : null, serifItalicUrl ? face(serifItalicUrl, "italic") : null]
      .filter(Boolean);
    return rules.length ? rules.join("") : null;
  }, [serifUrl, serifItalicUrl]);

  return (
    <div className={`wr-root${lite ? " wr-lite" : ""}${s.dark ? " wr-dk" : ""}`} data-testid="wrapped"
         data-slide={s.kind} data-index={i} data-count={slides.length} data-gloss={lite ? "lite" : "full"}
         style={serif ? { ["--wr-studio-serif" as string]: "'WrStudioSerif'" } : undefined}>
      {serif && <style>{serif}</style>}
      <GlossDefs />

      <div className="wr-stage" style={{ background: BG[s.bg] }} onPointerDown={down}>
        <div className="wr-fit" ref={fitRef}>
          <div className="wr-canvas"
               style={fit ? { height: fit.height, transform: `scale(${fit.scale})` } : { height: "100%", visibility: "hidden" }}>
            <div className="wr-bars" aria-hidden>
              {slides.map((_, j) => <i key={j}><b ref={(el) => { bars.current[j] = el; }} /></i>)}
            </div>
            <div className="wr-top">
              {logoUrl
                // eslint-disable-next-line @next/next/no-img-element
                ? <img src={logoUrl} alt={brand} />
                : <span className="wr-brand">{brand}</span>}
              <span className="wr-acts">
                {share && (
                  <button type="button" className="wr-sharebtn" onClick={openShare} data-testid="wrapped-share">
                    <svg viewBox="0 0 24 24" width="14" height="14" aria-hidden fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round">
                      <path d="M12 15V3m0 0L7.5 7.5M12 3l4.5 4.5M5 12v7a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-7" />
                    </svg>
                    {share.labels.button}
                  </button>
                )}
                <a className="wr-close" href={exitHref} aria-label={labels.close}>✕</a>
              </span>
            </div>

            <button type="button" className="wr-tap wr-l" aria-label={labels.previous} onClick={tap(-1)} />
            <button type="button" className="wr-tap wr-r" aria-label={labels.next} onClick={tap(1)} />

            <section className="wr-s" key={`${run}-${i}`} aria-live="polite">
              {tone && <Decor tone={tone} brand={brand} />}
              <SlideBody s={s} still={reduced} bookHref={bookHref} offerClock={offerClock}
                         onReplay={replay} onPreviewBook={previewBook}
                         onGoalPick={(k) => { goalPick.current = k; }}
                         onCoachGoalPick={(k, t) => { goalPick.current = k; goalTarget.current = t; }}
                         onSaveGoal={onSaveGoal}
                         onShare={share ? openShare : undefined} shareLabel={share?.labels.now} />
              {s.confetti && !reduced && <Confetti />}
            </section>

            {toast && previewNote && <div className="wr-toast" role="status">{previewNote}</div>}

            {share && sharing && (
              <WrappedShareSheet frameRef={frameRef} labels={share.labels} onClose={closeShare}
                                 fileName={shareFileName(brand, share.season, sharing.kind)} />
            )}
          </div>
        </div>
      </div>
      {share && sharing && (
        <ShareFrame s={sharing} brand={brand} logoUrl={logoUrl} handle={share.handle} bookLine={share.bookLine}
                    lite={lite} frameRef={frameRef} />
      )}
    </div>
  );
}
