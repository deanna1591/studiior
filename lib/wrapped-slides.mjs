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
 * The selling slides (usual spot, goal, offer) are build 3 and Share is build 5.
 * Neither is built here and no slide carries a button for them.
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

/**
 * @param {object} input
 * @param {object} input.card        a member card (kind 'member') from the readers
 * @param {string} [input.studioName]
 * @param {{name: string, burn_rate: number|null}[]} [input.types] the studio's class types
 * @param {Record<string, {face?: string|null, poster?: string|null, silver?: boolean}>} [input.coaches] by instructor id
 * @param {object} [input.copy]
 */
export function buildWrappedSlides({ card, studioName = "", types = [], coaches = {}, copy = WRAPPED_COPY }) {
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
  const coach = (id, name, n) => {
    const c = (id && coaches[id]) || {};
    return { id: id ?? null, name: name ?? "", classes: Number(n) || 0,
             face: c.face ?? null, poster: c.poster ?? null, silver: c.silver === true };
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

  if (version === "short") {
    const flames = Number(f.flames) || 0;
    const slides = [intro(copy.intro.short), firstSlide];
    slides.push({
      kind: "firstCoach", bg: "bub",
      eyebrow: top[0] ? copy.short.coachEyebrow : null,
      coach: top[0] ?? null,
      coachLabel: top[0] ? say(copy.topCoach.coach, { coach: top[0].name }) : null,
      minutes: say(copy.short.minutes, { minutes: Number(f.minutes) || 0 }),
      flames: flames > 0 ? say(flames === 1 ? copy.short.flamesOne : copy.short.flames, { flames }) : null,
      flameCount: Math.min(5, flames),
      line: copy.short.line,
    });
    slides.push({
      kind: "shortClose", bg: "bub", hold: true,
      lead: copy.short.closeLead, book: copy.short.book, replay: copy.short.replay,
    });
    return { version, brand, season, slides };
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
    lead: copy.thanks.lead, body: say(copy.thanks.body), signoff: copy.thanks.signoff, from: say(copy.thanks.from),
  });
  slides.push({
    kind: "outro", bg: "hot", dark: true, confetti: true,
    lead: copy.outro.lead, name: first, line: say(copy.outro.line), last: copy.outro.last,
  });
  slides.push({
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
  });
  return { version, brand, season, slides };
}

/** The Home banner line and the What's on card, worded for one season. */
export function wrappedHomeWords(card, copy = WRAPPED_COPY) {
  if (!card || card.kind !== "member" || !card.season?.name) return null;
  const tok = { name: card.season.name };
  return {
    banner: fill(copy.home.banner, tok),
    bannerOpen: copy.home.bannerOpen,
    cardTitle: fill(copy.home.cardTitle, tok),
    cardBody: copy.home.cardBody,
    cardButton: copy.home.cardButton,
  };
}
