/**
 * Decision 152, build 5 — what goes into a shared Wrapped image.
 *
 * Pure: the slide on screen in, the slide to draw as an image out. The player
 * draws what this returns inside a 1080 by 1920 frame with no progress bars,
 * no buttons, no tap zones and no countdown, so "what may be shared" is
 * decided and tested here, never in the component.
 *
 *   the usual spot, the offer, "Book your January" and the short version's
 *   last slide   are shared as the summary card: a personal offer, its timer
 *                and the member's plan never appear in an image.
 *   the goal     is shared with the chosen goal and its yearly total, without
 *                the plan or its button.
 *   the summary  loses its two buttons.
 *   the rest     are shared as they are.
 *
 * The only person named on an image is the member's own first name; a coach's
 * name is the studio's own.
 */

/** Slides that are never drawn as they are: the summary card goes out instead. */
// Build 6: a coach's regulars are members' names and are never drawn into an
// image; the next-class slide goes out as the summary card too.
export const SHARE_AS_SUMMARY = ["spot", "offerEnd", "bookEnd", "shortClose", "regulars", "coachNext"];

const noButtons = (summary) => ({ ...summary, book: "", replay: "" });

/**
 * @param {object} slide          the slide on screen (lib/wrapped-slides.mjs)
 * @param {object|null} summary   the deck's shareSummary
 * @param {{goal?: number}} [pick] the goal the member has chosen on the goal slide
 * @returns {object|null} the slide to draw, or null when there is nothing to share
 */
export function shareSlideFor(slide, summary, pick = {}) {
  if (!slide) return null;
  if (SHARE_AS_SUMMARY.includes(slide.kind) || slide.kind === "summary" || slide.kind === "coachSummary") {
    return summary ? noButtons(summary) : null;
  }
  if (slide.kind === "goal") {
    const k = Number.isInteger(pick.goal) ? pick.goal : slide.selected;
    const o = slide.options[k] ?? slide.options[0];
    if (!o) return summary ? noButtons(summary) : null;
    return {
      ...slide, selected: 0, button: "", fitLabel: "",
      options: [{ perWeek: o.perWeek, label: o.label, total: o.total, planName: null, href: null }],
    };
  }
  // Build 6: a coach's goal goes out with the goal they chose and its target,
  // without the other two goals, the minus and plus or the button.
  if (slide.kind === "coachGoal") {
    const k = Number.isInteger(pick.goal) ? pick.goal : slide.selected;
    const o = slide.options[k] ?? slide.options[0];
    if (!o) return summary ? noButtons(summary) : null;
    const target = Number.isInteger(pick.target) && pick.target > 0 ? pick.target : o.target;
    return { ...slide, selected: 0, button: "", options: [{ ...o, target }] };
  }
  return slide;
}

/**
 * Build 6: the foot of a coach's shared image. The same handle line, and the
 * coach's own booking line with the studio's link.
 */
export function coachShareFooter({ handle, copy, coach }) {
  const h = cleanHandle(handle);
  const link = linkWords(copy?.share?.link);
  const name = String(coach ?? "").trim();
  return {
    handle: h ? `@${h}` : null,
    bookLine: link && name
      ? String(copy.coach.share.bookAt).replace("{coach}", name).replace("{link}", link)
      : link ? String(copy.share.bookAt).replace("{link}", link) : null,
  };
}

/** "@Reform.Pilates/" or a profile link -> "reform.pilates"; nothing -> null. */
export function cleanHandle(raw) {
  const h = String(raw ?? "").trim()
    .replace(/^https?:\/\/(www\.)?instagram\.com\//i, "").replace(/^@+/, "").replace(/[/?#].*$/, "").trim();
  return h === "" ? null : h;
}

/** "https://www.example.com/#book" -> "example.com/#book"; "https://example.com/" -> "example.com". */
export function linkWords(url) {
  const u = String(url ?? "").trim().replace(/^https?:\/\//i, "").replace(/^www\./i, "").replace(/\/+$/, "");
  return u.replace(/\/(#|\?)/, "/$1");
}

/**
 * The two lines at the foot of an image. With no handle set that line is
 * simply left out; with no link the "Book at" line is.
 */
export function shareFooter({ handle, copy }) {
  const h = cleanHandle(handle);
  const link = linkWords(copy?.share?.link);
  return {
    handle: h ? `@${h}` : null,
    bookLine: link ? String(copy.share.bookAt).replace("{link}", link) : null,
  };
}

/** "RPC", "Season One", "topCoach" -> "rpc-wrapped-season-one-topcoach.png". */
export function shareFileName(brand, season, kind) {
  const slug = (s) => String(s ?? "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
  return [slug(brand), "wrapped", slug(season), slug(kind)].filter(Boolean).join("-") + ".png";
}

/**
 * How the image leaves the phone:
 *   "share"     the system share sheet takes the file (Web Share with files)
 *   "download"  it cannot, so the image is downloaded and the member is told
 *               to add it to their story
 *   "show"      inside the store app's own browser view, where neither works:
 *               the image is shown to press and hold
 * A missing navigator, a missing share or canShare, or a canShare that throws
 * all mean the file cannot be shared.
 */
export function pickWrappedShareMode({ nav, file, native = false }) {
  let can = false;
  if (nav && typeof nav.share === "function" && typeof nav.canShare === "function") {
    try { can = !!file && nav.canShare({ files: [file] }) === true; } catch { can = false; }
  }
  if (can) return "share";
  return native ? "show" : "download";
}

/** Every piece of text on a share slide, for the tests: no button, no timer, no other person. */
export function shareTexts(slide) {
  const out = [];
  const walk = (v, key) => {
    if (v == null) return;
    if (typeof v === "string") { if (!/^(href|face|poster|bg|kind|id)$/.test(key ?? "")) out.push(v); return; }
    if (typeof v === "number" || typeof v === "boolean") return;
    if (Array.isArray(v)) { v.forEach((x) => walk(x, key)); return; }
    if (typeof v === "object") for (const [k, x] of Object.entries(v)) walk(x, k);
  };
  walk(slide, null);
  return out;
}

/**
 * Safari's engine draws a box shadow in the wrong place when a page is turned
 * into an image (seen on the iPhone simulator, 23 Dec 2026: every shadow came
 * out as a stray dark block to the right). A drop shadow is drawn correctly,
 * so on that engine each outer shadow is swapped for the same shadow as a
 * filter while the image is made. Takes the computed box-shadow text
 * ("rgb(74, 26, 44) 0px 5px 0px 0px, ...") and gives back the filter text, or
 * "" when there is nothing to draw. Inset shadows and spread-only rings have no
 * drop-shadow twin and are left out.
 */
export function shadowAsFilter(boxShadow) {
  const text = String(boxShadow ?? "").trim();
  if (!text || text === "none") return "";
  const parts = [];
  let depth = 0, cur = "";
  for (const ch of text) {
    if (ch === "(") depth += 1;
    if (ch === ")") depth -= 1;
    if (ch === "," && depth === 0) { parts.push(cur.trim()); cur = ""; } else cur += ch;
  }
  if (cur.trim()) parts.push(cur.trim());
  const out = [];
  for (const p of parts) {
    if (/\binset\b/.test(p)) continue;
    const m = p.match(/^(rgba?\([^)]*\)|#[0-9a-f]+|[a-z]+)\s+(-?[\d.]+px)\s+(-?[\d.]+px)\s+([\d.]+px)(?:\s+(-?[\d.]+)px)?$/i);
    if (!m) continue;
    if (m[5] != null && Number(m[5]) !== 0) continue;
    out.push(`drop-shadow(${m[2]} ${m[3]} ${m[4]} ${m[1]})`);
  }
  // Kept in the order written: the hard edge first, then the soft shadow
  // under both. The other way round the hard edge would repeat the blur.
  return out.join(" ");
}
