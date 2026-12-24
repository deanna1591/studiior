/**
 * Decision 152, build 2 — the member Wrapped as a list of slides.
 *
 * Pure: a card from my_wrapped / wrapped_preview in, the slides in order out,
 * every line already worded (lib/wrapped-copy.mjs). The page only draws what
 * this returns, so "which slides, in which order, and which are skipped" is
 * decided and tested here, never in the component.
 *
 * Full version (2 or more classes): intro, classes, minutes, first class,
 * class of the season, burn, top coaches, #1 coach, persona, streak, thank you,
 * outro, summary. Short version (exactly 1): intro, first class, first coach,
 * a closing slide with the way to booking.
 *
 * A slide whose figure is missing is left out: the streak slide under 2 weeks,
 * both coach slides when no class had a coach. The coach podium shows the
 * coaches there are (1, 2 or 3).
 *
 * Build 3 adds the selling slides, between the thank you and the outro, from
 * the card plus `selling` (my_wrapped_selling / wrapped_preview_selling):
 *   usual spot   only when the card has the class; one tap into its class page
 *   goal         1, 2 or 3 classes a week, the yearly total, and the mapped plan
 *                only when the database says a member can buy it
 *   the ending   no active paid plan: start with a pack, with the offer;
 *                a paid plan ending within 14 days of the season end: renew,
 *                with the offer; any other active paid plan: book next month,
 *                and "bring a friend" only when `selling.friend` is true.
 * The short version's last slide is the comeback: the usual spot and the offer.
 * The offer ticket is shown only while the offer is live (not used, not ended).
 * Build 5 (Share): the result also carries `shareSummary`, the summary card an
 * image is made from when the slide on screen must not be shared as it is
 * (lib/wrapped-share.mjs). The full version's is its own summary slide; the
 * short version, which has no summary slide, gets one built here.
 */
import { WRAPPED_COPY, fill } from "./wrapped-copy.mjs";

const MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** "2026-11-09" -> "9 Nov". A plain date, never through a time zone. */
export function shortDate(iso) {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(iso ?? ""));
  if (!m) return "";
  return `${Number(m[3])} ${MON[Number(m[2]) - 1]}`;
}

/** "11:00" -> "11 AM", "18:30" -> "6:30 PM". Also takes a bare hour (11). */
export function hour12(t) {
  if (t == null || t === "") return "";
  const [h, min] = String(t).includes(":") ? String(t).split(":").map(Number) : [Number(t), 0];
  if (!Number.isFinite(h)) return "";
  const k = h % 12 || 12;
  return `${k}${min ? ":" + String(min).padStart(2, "0") : ""} ${h < 12 ? "AM" : "PM"}`;
}

/** 1 -> "1st", 22 -> "22nd", 113 -> "113th". */
export function ordinal(n) {
  const v = Number(n);
  const s = ["th", "st", "nd", "rd"];
  const m = v % 100;
  return v + (s[(m - 20) % 10] || s[m] || s[0]);
}

const title = (s) => String(s ?? "").toLowerCase().replace(/(^|[\s-])(\p{L})/gu, (_, a, b) => a + b.toUpperCase());

/**
 * A class type's name in two parts: "REFORMER FLOW" -> label "REFORMER", name
 * "Flow", full "Reformer Flow". A one-word type has no label.
 */
export function typeParts(typeName) {
  const words = String(typeName ?? "").trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return { label: "", name: "", full: "", key: "" };
  const label = words.length > 1 ? words[0].toUpperCase() : "";
  const name = title(words.length > 1 ? words.slice(1).join(" ") : words[0]);
  return { label, name, full: title(words.join(" ")), key: name.toLowerCase() };
}

/** "RPC Wrapped: Season One" -> brand "RPC", season "Season One". */
export function seasonWords(seasonName, studioName) {
  const m = /^(.*?)\s*\bwrapped\b\s*[:\-–]?\s*(.*)$/i.exec(String(seasonName ?? "").trim());
  const brand = (m?.[1] ?? "").trim() || String(studioName ?? "").trim();
  const season = (m?.[2] ?? "").trim() || String(seasonName ?? "").trim();
  return { brand, season };
}

const year = (iso) => Number(String(iso ?? "").slice(0, 4)) || null;

const DAY = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTH = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
  "October", "November", "December"];
const ymd = (iso) => {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(iso ?? ""));
  return m ? Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : null;
};

/** "2027-01-04" -> "Mon 4 Jan". A plain date: the weekday is the calendar's, no time zone. */
export function dayDate(iso) {
  const t = ymd(iso);
  return t == null ? "" : `${DAY[new Date(t).getUTCDay()]} ${shortDate(iso)}`;
}

/** The month after a date, by name: "2026-12-31" -> "January". */
export function monthAfter(iso) {
  const m = /^(\d{4})-(\d{2})/.exec(String(iso ?? ""));
  return m ? MONTH[Number(m[2]) % 12] : "";
}

/**
 * Which ending a member gets (Decision 152, build 3):
 *   comeback  exactly 1 class (the short version)
 *   start     no active paid plan
 *   renew     an active paid plan that ends within 14 days of the season end
 *   book      any other active paid plan (credits left, or unlimited)
 * Build 4: a plan that renews by itself (extras.plan_renews) is never asked to
 * renew. Its date is only its next renewal, so it gets "book".
 */
export function wrappedEnding(card, extras = null) {
  const f = card?.figures ?? {};
  if ((Number(f.classes) || 0) < 2) return "comeback";
  if (!f.paid_plan_name) return "start";
  if (extras?.plan_renews === true) return "book";
  const ends = ymd(f.paid_plan_ends), seasonEnd = ymd(card?.season?.ends_on);
  if (ends != null && seasonEnd != null && ends <= seasonEnd + 14 * 86400000) return "renew";
  return "book";
}

/** "5-Class Pack", "10-Class Pack" -> "5-Class Pack and 10-Class Pack". */
function listNames(names, and) {
  const n = (names ?? []).filter(Boolean);
  if (n.length <= 1) return n[0] ?? "";
  return `${n.slice(0, -1).join(", ")} ${and} ${n[n.length - 1]}`;
}

/**
 * @param {object} input
 * @param {object} input.card        a member card (kind 'member') from the readers
 * @param {string} [input.studioName]
 * @param {{name: string, burn_rate: number|null}[]} [input.types] the studio's class types
 * @param {Record<string, {face?: string|null, poster?: string|null, silver?: boolean}>} [input.coaches] by instructor id
 * @param {object} [input.copy]
 * @param {object|null} [input.selling] my_wrapped_selling / wrapped_preview_selling: { goal, offer, friend, now }
 * @param {string|null} [input.spotFace] the usual-spot coach's photo
 * @param {{plans: string, book: string, classPage: (id: string) => string}} [input.links]
 * @param {object|null} [input.extras] my_wrapped_extras / wrapped_preview_extras: the season's own
 *   thank-you text and signed name, each coach's poster and style, and plan_renews
 */
export function buildWrappedSlides({
  card, studioName = "", types = [], coaches = {}, copy = WRAPPED_COPY, selling = null, spotFace = null,
  links = { plans: "/account/plan", book: "/book", classPage: (id) => `/class/${id}` },
  extras = null,
}) {
  if (!card || card.kind !== "member" || !card.figures) return null;
  const f = card.figures;
  const classes = Number(f.classes) || 0;
  if (classes < 1) return null;
  const version = classes >= 2 ? "full" : "short";

  const { brand, season } = seasonWords(card.season?.name, studioName);
  const endYear = year(card.season?.ends_on);
  const tok = {
    brand, season: season.toUpperCase(), name: card.season?.name ?? "",
    year: endYear ?? "", nextYear: endYear ? endYear + 1 : "",
    start: `${shortDate(card.season?.starts_on)} ${year(card.season?.starts_on) ?? ""}`.trim().toUpperCase(),
  };
  const say = (line, extra) => fill(line, { ...tok, ...extra });
  const first = String(f.first_name ?? "").trim() || "you";

  const burnOf = (typeName) => {
    const t = types.find((x) => String(x.name ?? "").trim().toLowerCase() === String(typeName ?? "").trim().toLowerCase());
    return Math.max(0, Number(t?.burn_rate) || 0);
  };
  // Build 4: the poster and the Pink or Silver choice are the studio's own
  // settings per coach (extras.coaches); the face is the coach's photo.
  const coach = (id, name, n) => {
    const c = (id && coaches[id]) || {};
    const x = (id && extras?.coaches?.[id]) || {};
    return { id: id ?? null, name: name ?? "", classes: Number(n) || 0,
             face: c.face ?? null, poster: x.poster ?? c.poster ?? null,
             silver: x.silver === true || c.silver === true };
  };
  const top = [
    f.coach_1 ? coach(f.coach_1_id, f.coach_1, f.coach_1_classes) : null,
    f.coach_2 ? coach(f.coach_2_id, f.coach_2, f.coach_2_classes) : null,
    f.coach_3 ? coach(f.coach_3_id, f.coach_3, f.coach_3_classes) : null,
  ].filter(Boolean);
  const classWord = (n) => (Number(n) === 1 ? copy.coaches.classOne : copy.coaches.classMany);

  const intro = (line) => ({
    kind: "intro", bg: "hot", dark: true, confetti: true,
    eyebrow: say(copy.intro.eyebrow).toUpperCase(),
    ribbonTop: say(copy.intro.ribbonTop).toUpperCase(),
    ribbonBottom: say(copy.intro.ribbonBottom).toUpperCase(),
    hey: copy.intro.hey, name: first, line: say(line),
  });
  const firstType = typeParts(f.first_class_type);
  const firstSlide = {
    kind: "first", bg: "plum", dark: true,
    eyebrow: copy.first.eyebrow,
    date: shortDate(f.first_class_date),
    line: f.first_class_coach
      ? say(copy.first.withCoach, { type: firstType.full, coach: f.first_class_coach })
      : firstType.full,
    dayOneLabel: copy.first.dayOne,
    dayOne: Number(f.day_one_number) || null,
    dayOneLine: say(copy.first.dayOneLine, { ordinal: ordinal(f.day_one_number) }),
    founding: f.founding_badge === true ? copy.first.founding : null,
  };

  // ---- the selling pieces (build 3) ----
  const nextMonth = monthAfter(card.season?.ends_on);
  const offer = selling?.offer && selling.offer.live === true && !selling.offer.used ? selling.offer : null;
  const ticket = offer ? {
    label: copy.offer.label,
    off: say(copy.offer.off, { pct: offer.pct }),
    // Build 6c: the database names what the offer covers, a renewing plan as
    // its first payment. Older answers carry the plan names only.
    plans: offer.covers || listNames(offer.plans, copy.offer.and),
    endsIn: copy.offer.endsIn, ended: copy.offer.ended,
    expiresAt: offer.expires_at ?? null,
    serverNow: selling?.now ?? null,
    sampleSeconds: offer.sample === true ? (Number(offer.hours) || 0) * 3600 : null,
  } : null;
  const spotType = typeParts(f.spot_type);
  const spot = f.spot_occurrence_id && f.spot_date ? {
    when: [dayDate(f.spot_date), hour12(f.spot_time)].filter(Boolean).join(" · "),
    classLine: f.spot_coach
      ? say(copy.spot.classLine, { type: spotType.full, coach: f.spot_coach })
      : say(copy.spot.classLineNoCoach, { type: spotType.full }),
    coach: { name: f.spot_coach ?? "", face: spotFace ?? null },
    spaces: f.spot_spaces_left == null ? null
      : say(Number(f.spot_spaces_left) === 1 ? copy.spot.spotsOne : copy.spot.spots, { spaces: Number(f.spot_spaces_left) }),
    href: links.classPage(f.spot_occurrence_id),
  } : null;

  if (version === "short") {
    const flames = Number(f.flames) || 0;
    const slides = [intro(copy.intro.short), firstSlide];
    slides.push({
      kind: "firstCoach", bg: top[0]?.silver ? "sil" : "bub",
      eyebrow: top[0] ? copy.short.coachEyebrow : null,
      coach: top[0] ?? null,
      coachLabel: top[0] ? say(copy.topCoach.coach, { coach: top[0].name }) : null,
      minutes: say(copy.short.minutes, { minutes: Number(f.minutes) || 0 }),
      flames: flames > 0 ? say(flames === 1 ? copy.short.flamesOne : copy.short.flames, { flames }) : null,
      flameCount: Math.min(5, flames),
      line: copy.short.line,
    });
    // The comeback: the usual spot when there is one, and the offer while it is live.
    slides.push({
      kind: "shortClose", bg: "bub", hold: true,
      lead: copy.short.closeLead, book: copy.short.book, replay: copy.short.replay,
      spot, ticket, href: spot ? spot.href : links.book,
    });
    // Build 5: the short version's summary card, for sharing only.
    const shareSummary = {
      kind: "summary", bg: "hot", dark: true, hold: true,
      eyebrow: say(copy.summary.eyebrow).toUpperCase(), name: first,
      cells: [
        { value: String(classes), label: copy.share.shortClass },
        { value: String(Number(f.minutes) || 0), label: copy.summary.minutes },
        { value: shortDate(f.first_class_date), label: copy.share.shortFirst },
        { value: `${flames} 🔥`, label: copy.summary.flames },
      ],
      coach: top[0] ?? null, coachLabel: copy.share.shortCoach,
      foot: f.day_one_number != null ? say(copy.summary.dayOne, { number: f.day_one_number }) : "",
      book: copy.short.book, replay: copy.short.replay,
    };
    return { version, brand, season, slides, shareSummary };
  }

  const fav = typeParts(f.favourite_type);
  const persona = copy.persona.personas[f.persona] ?? { emoji: copy.persona.fallbackEmoji, line: "" };
  const streak = Number(f.longest_weekly_streak) || 0;
  const legend = types
    .filter((t) => Number(t.burn_rate) > 0)
    .map((t) => ({ name: typeParts(t.name).name, burn: Number(t.burn_rate) }))
    .sort((a, b) => a.burn - b.burn || a.name.localeCompare(b.name))
    .map((t) => `${t.name} ${t.burn}`);

  const slides = [
    intro(copy.intro.full),
    {
      kind: "classes", bg: "bub", confetti: true,
      eyebrow: say(copy.classes.eyebrow).toUpperCase(),
      count: classes, tag: copy.classes.tag,
      topPercent: f.top_percent == null ? null : Number(f.top_percent),
      topLead: copy.classes.topLead, topTail: say(copy.classes.topTail), noTop: copy.classes.noTop,
    },
    {
      kind: "minutes", bg: "sil",
      lead: copy.minutes.lead, minutes: Number(f.minutes) || 0,
      label: copy.minutes.label, line: copy.minutes.line,
    },
    firstSlide,
    {
      kind: "favourite", bg: "hot", dark: true,
      eyebrow: copy.favourite.eyebrow,
      label: fav.label, name: fav.name, burn: Math.min(5, burnOf(f.favourite_type)),
      count: Number(f.favourite_type_count) || 0,
      line: say(copy.favourite.line, { classes, type: fav.name }),
      typeLine: copy.favourite.typeLines[fav.key] ?? null,
    },
    {
      kind: "burn", bg: "plum", dark: true,
      eyebrow: copy.burn.eyebrow, flames: Number(f.flames) || 0, tag: copy.burn.tag,
      legend: legend.length ? `${legend.join(" · ")} ${copy.burn.perClass}` : null,
    },
  ];
  if (top.length > 0) {
    slides.push({
      kind: "coaches", bg: "bub",
      lead: top.length > 1 ? copy.coaches.many : copy.coaches.one,
      coaches: top.map((c, k) => ({ ...c, rank: k + 1, label: `${c.classes} ${classWord(c.classes)}` })),
    });
    slides.push({
      kind: "topCoach", bg: top[0].silver ? "sil" : "bub", confetti: true,
      eyebrow: copy.topCoach.eyebrow, coach: top[0],
      coachLabel: say(copy.topCoach.coach, { coach: top[0].name }),
      together: `${classWord(top[0].classes)} ${copy.topCoach.together}`,
    });
  }
  slides.push({
    kind: "persona", bg: "plum", dark: true,
    eyebrow: say(copy.persona.eyebrow).toUpperCase(),
    persona: f.persona ?? "", emoji: persona.emoji, line: persona.line,
    regular: `${hour12(f.most_active_hour).replace(" ", "")} ${copy.persona.regular}`,
    dayLabel: copy.persona.day, day: f.most_active_weekday ?? "",
    timeLabel: copy.persona.time, time: hour12(f.most_active_hour),
  });
  if (streak >= 2) {
    slides.push({
      kind: "streak", bg: "white", confetti: true,
      watermark: copy.streak.watermark, weeks: streak, tag: copy.streak.tag,
      line: f.streak_alive === true ? copy.streak.alive : copy.streak.best,
    });
  }
  slides.push({
    kind: "thanks", bg: "bub",
    lead: copy.thanks.lead, signoff: copy.thanks.signoff,
    // Build 4: the studio's own thank-you text and signed name when it has saved them.
    body: say(String(extras?.thanks_body ?? "").trim() || copy.thanks.body),
    from: say(String(extras?.thanks_from ?? "").trim() || copy.thanks.from),
  });
  if (spot) {
    slides.push({
      kind: "spot", bg: "bub", hold: true,
      eyebrow: copy.spot.eyebrow, lead: copy.spot.lead, spot,
      line: say(f.spot_exact === false ? copy.spot.nearest : copy.spot.exact,
                { weekday: f.most_active_weekday ?? "", time: hour12(f.most_active_hour) }),
      book: copy.spot.book, href: spot.href,
    });
  }
  const goals = Array.isArray(selling?.goal) ? selling.goal : [];
  if (goals.length > 0) {
    const options = goals.map((g) => ({
      perWeek: Number(g.per_week), label: say(copy.goal.option, { n: g.per_week }),
      total: Number(g.total) || 0,
      // Build 6c: the name without trailing text in brackets; the button opens
      // the plans page at that plan, or the list when it cannot be bought.
      planName: g.plan_id ? shortPlanName(g.plan_name) : null,
      href: g.plan_id ? `${links.plans}#plan-${g.plan_id}` : links.plans,
      button: g.plan_id ? copy.goal.button : copy.goal.buttonList,
    }));
    slides.push({
      kind: "goal", bg: "plum", dark: true, hold: true,
      eyebrow: say(copy.goal.eyebrow), lead: copy.goal.lead, options,
      selected: Math.max(0, options.findIndex((o) => o.perWeek === 2)),
      totalLabel: copy.goal.total, fitLabel: copy.goal.fit, button: copy.goal.button,
    });
  }
  const ending = wrappedEnding(card, extras);
  if (ending === "book") {
    slides.push({
      kind: "bookEnd", bg: "bub", hold: true,
      eyebrow: say(copy.bookEnd.eyebrow, { plan: String(f.paid_plan_name).toUpperCase() }),
      lead: copy.bookEnd.lead.map((l) => say(l, { month: nextMonth })),
      line: [copy.bookEnd.line, selling?.friend === true ? copy.bookEnd.friend : null].filter(Boolean).join(" "),
      book: say(copy.bookEnd.book, { month: nextMonth }), href: links.book,
    });
  } else {
    slides.push({
      kind: "offerEnd", bg: "bub", hold: true, mode: ending,
      lead: ending === "renew"
        ? say(copy.offer.renewLead, { plan: f.paid_plan_name, date: shortDate(f.paid_plan_ends) })
        : say(copy.offer.startLead),
      line: ending === "renew" ? copy.offer.renewLine : copy.offer.startLine,
      ticket,
      button: ticket ? say(copy.offer.claim, { pct: offer.pct }) : copy.offer.plans,
      href: links.plans,
    });
  }
  slides.push({
    kind: "outro", bg: "hot", dark: true, confetti: true,
    lead: copy.outro.lead, name: first, line: say(copy.outro.line), last: copy.outro.last,
  });
  const summary = {
    kind: "summary", bg: "hot", dark: true, hold: true,
    eyebrow: say(copy.summary.eyebrow).toUpperCase(), name: first,
    cells: [
      { value: String(classes), label: copy.summary.classes },
      { value: String(Number(f.minutes) || 0), label: copy.summary.minutes },
      { value: fav.name, label: copy.summary.favourite },
      { value: `${Number(f.flames) || 0} 🔥`, label: copy.summary.flames },
      { value: `${streak} ${streak > 1 ? copy.summary.weeks : copy.summary.week}`, label: copy.summary.streak },
    ],
    coach: top[0] ?? null, coachLabel: copy.summary.coach,
    foot: [f.persona ? `${f.persona} ${persona.emoji}` : null,
           f.day_one_number != null ? say(copy.summary.dayOne, { number: f.day_one_number }) : null]
      .filter(Boolean).join(" · "),
    book: copy.summary.book, replay: copy.summary.replay,
  };
  slides.push(summary);
  return { version, brand, season, slides, shareSummary: summary };
}

/** The Home banner line and the What's on card, worded for one season. */
/** A plan name without trailing text in brackets: "Founding Unlimited (first 20 only)" reads "Founding Unlimited". */
export function shortPlanName(name) {
  const full = String(name ?? "").trim();
  const short = full.replace(/(\s*\([^()]*\))+\s*$/, "").trim();
  return short || full || null;
}

/**
 * Build 6c: the one Wrapped sentence, "Your 2026 Wrapped with RPC is here 🎀".
 * The database writes it (wrapped_title_run) and the home answers carry it as
 * `title`; this builds the same sentence from the season when it is missing.
 * @param {{title?: string|null, season?: {name?: string|null, ends_on?: string|null}|null}|null|undefined} home
 * @param {string} [studioName]
 */
export function wrappedTitle(home, studioName = "", copy = WRAPPED_COPY) {
  const given = String(home?.title ?? "").trim();
  if (given) return given;
  const { brand } = seasonWords(home?.season?.name, studioName);
  const y = year(home?.season?.ends_on);
  if (!brand || !y) return null;
  return fill(copy.home.title, { year: y, brand });
}

export function wrappedHomeWords(card, copy = WRAPPED_COPY, studioName = "") {
  if (!card || card.kind !== "member" || !card.season?.name) return null;
  const title = wrappedTitle(card, studioName, copy) ?? card.season.name;
  return {
    banner: title,
    bannerOpen: copy.home.bannerOpen,
    cardTitle: title,
    cardBody: copy.home.cardBody,
    cardButton: copy.home.cardButton,
  };
}
