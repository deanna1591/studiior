// Decision 149 (3): the "Do it now" drafts. Pure, so a node test pins the rules.
// The AI writes the sentences; this puts them together, so the subject, the
// paragraphs and the sign-off are always the studio's. It refuses a typed figure.
// The written draft is for when the AI cannot answer. Nothing here sends anything.
import { imageLine } from "./email-body.mjs";
import { STYLE, cleanVoice, factLines, hurry, signOffs, soft, untrue } from "./draft-style.mjs";

/** The only emojis a draft may hold. */
export const EMOJIS = ["🎀", "💪🏻", "✨", "🔥", "💗"];
export const PUSH_TITLE_MAX = 50, PUSH_BODY_MAX = 150;

/** How a studio ends a member email: two lines with a blank line between. */
const SIGN_OFF = { reformcollective: ["See you at the reformer!🎀", "RPC Studio"] };
export const signOff = (studio) => SIGN_OFF[studio.slug] ?? ["See you soon!", studio.name];
const says = (studio) => signOff(studio)[1];

const WHO = {
  everyone: "members who said yes to news",
  free_only: "people who came for a free class and have not bought anything yet",
  lapsed: "people who used to come and have stopped",
  never_booked: "people who signed up and never booked a class",
  unfinished_checkout: "people who started to buy and did not finish",
  expiring: "members whose plan ends soon",
  expired: "people whose plan has ended",
  drifting: "members who have been coming to class less often",
};
/** The campaign filter for an audience, as the Campaigns editor keeps it. */
export function audienceFilter(a) {
  if (["lapsed", "never_booked", "unfinished_checkout"].includes(a)) return { situation: a };
  if (["free_only", "expiring", "expired"].includes(a)) return { plan_state: a };
  return {};
}

const obj = (properties) => ({ type: "object", additionalProperties: false, required: Object.keys(properties), properties });
const str = { type: "string" };
const SCHEMA = {
  email: obj({ subject: str, paragraphs: { type: "array", items: str }, button: { type: "string", enum: ["book", "plans"] }, button_label: str }),
  push: obj({ title: str, body: str, link: { type: "string", enum: ["home", "book", "buy"] } }),
  post: obj({ caption: str }),
  whatsapp: obj({ paragraphs: { type: "array", items: str }, button: { type: "string", enum: ["book", "plans"] }, button_label: str }),
};
const ASK = {
  email: `Write a short email to these people.
- subject: the words after the person's first name and a comma, which the app adds itself. Start with a small letter unless it is a name. Under 8 words, with the benefit first. One emoji is welcome.
- paragraphs: two to four short paragraphs, under 90 words in all. No greeting and no sign-off: the app adds both.
- button: book if the next step is booking a class, plans if it is choosing a plan. button_label: two to four words.`,
  push: `Write one phone push to members.
- title: under ${PUSH_TITLE_MAX - 8} characters. body: one sentence, under ${PUSH_BODY_MAX - 20} characters.
- link: where the tap goes: book for classes, buy for plans, home otherwise.`,
  post: `Write one Instagram caption to go with a picture of this week's timetable. Two to four short lines, the first one the benefit, ending with how to book: the link in bio. At most three hashtags, on the last line.`,
  whatsapp: `Write one WhatsApp message that the owner sends by hand to one of these people.
- paragraphs: one to three very short paragraphs, under 60 words in all. No greeting, no link and no sign-off: the app adds all three.
- button: book if the next step is booking a class, plans if it is choosing a plan. button_label: the two to four words that stand before the link.`,
};

// ---- 149 (a): the studio's best fitting offer. The app picks it and owns its
// figures: the AI writes a marker, and offerFill puts the code, the percent, the
// date and the plans in.
/** "Thursday, 31 December", with the year only when it is not this one. */
export function dayInWords(d, year) {
  const t = new Date(`${d}T00:00:00Z`);
  const words = new Intl.DateTimeFormat("en-GB", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" }).format(t).replace(/^(\w+) /, "$1, ");
  return t.getUTCFullYear() === (year ?? t.getUTCFullYear()) ? words : `${words} ${t.getUTCFullYear()}`;
}
/** "31 Dec", for a subject line. */
export function dayShort(d, year) {
  const t = new Date(`${d}T00:00:00Z`), f = new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: "UTC" }).format(t);
  return t.getUTCFullYear() === (year ?? t.getUTCFullYear()) ? f : `${f} ${t.getUTCFullYear()}`;
}
const orList = (l) => (l.length < 2 ? l.join("") : `${l.slice(0, -1).join(", ")} or ${l[l.length - 1]}`);
/** "the Intro Offer, any class pack or any membership". */
export function plansInWords(plans) {
  const some = { class_pack: "selected class packs", recurring: "selected memberships", drop_in: "a single class", trial: "our trial offers" };
  const all = { class_pack: "any class pack", recurring: "any membership", drop_in: "a single class" };
  return orList(["trial", "class_pack", "recurring", "drop_in"].flatMap((type) => {
    const of = (plans ?? []).filter((p) => p.type === type), on = of.filter((p) => p.covered);
    if (!on.length) return [];
    if (all[type] && on.length === of.length) return [all[type]];
    return on.length <= 2 ? on.map((p) => `the ${String(p.name).replace(/\s*[\u2014\u2013]\s*/g, ", ").replace(/[[\]{}*]/g, "").trim()}`) : [some[type]];
  }));
}
/** Its figures, as words the app puts in. */
export const offerFacts = (o) => ({ ...(o.code ? { code: o.code } : {}), percent: `${o.pct}%`, until: dayInWords(o.ends_on, o.year), ends: dayShort(o.ends_on, o.year), plans: plansInWords(o.plans) });
/** The app's own sentence, for when the AI leaves something out or cannot write. */
const offerLine = (o, kind) =>
  o.code ? (kind === "push" ? "Use [code] for [percent] off until [until]." : "Use the code [code] for [percent] off [plans]. It is valid until [until].")
    : kind === "push" ? "[percent] off until [until], no code needed." : "Until [until] you get [percent] off [plans]. No code needed.";
const MARKER = /\[(code|percent|until|ends|plans|places)\]/g;
/** `bold` is the mark round the code: ** in an email, * on WhatsApp. */
function offerFill(t, o, facts, bold) {
  const f = { ...(o ? offerFacts(o) : {}), ...(facts?.places ? { places: facts.places } : {}) };
  return t.replace(/\*\*\s*(\[[a-z]+\])\s*\*\*/g, "$1").replace(/(\[percent\])\s*%/g, "$1")
    .replace(MARKER, (m, k) => (f[k] === undefined ? m : k === "code" && bold ? `${bold}${f[k]}${bold}` : f[k]));
}
const hasDay = (t) => /\[(until|ends)\]/.test(t);
/** The parts of an offer a text must hold. Plans may be left out. */
const holdsOffer = (t, o) => t.includes("[percent]") && hasDay(t) && (!o.code || t.includes("[code]"));
/** 149 (b): with an offer the subject says what they get and by when. */
const offerSubject = (s, o) => (!o || (s.includes("[percent]") && hasDay(s)) ? s : "your [percent] off ends [ends] ✨");
/** The saved ticket, tappable, to the booking page. */
const offerImage = (o) => {
  const l = o?.code && o.image_url ? imageLine(o.image_url, `${o.pct}% off with code ${o.code}`, "book") : null;
  return l?.line ?? null;
};
function offerAsk(kind, o) {
  const f = offerFacts(o);
  return `There is an offer to include${o.code ? ", a discount code" : ": the price drops by itself, with no code"}. Build the text around it naturally, and say it once. Put these markers where the words go, and the app fills them in:
${o.code ? `- [code]: the code to type at checkout.\n` : ""}- [percent]: how much is off, so write "[percent] off".
- [until]: the last day it works, as a weekday and a date, so write "until [until]".
${kind === "email" ? `- [ends]: the same day, short. The subject must hold it and the percent, like this: "your [percent] off ends [ends] ✨".\n` : ""}${kind === "push" ? "" : `- [plans]: what it is for. It reads "${f.plans.replace(/\d+/g, "#")}".\n`}Use ${o.code ? "[code], [percent] and [until]" : "[percent] and [until]"}${kind === "email" || kind === "whatsapp" ? " in one paragraph of their own" : ""}. Add no other condition or promise.`;
}

/** The request for one draft. It holds the action and the studio, never a person. */
export function draftRequest(kind, action, studio, offer = null) {
  const system = `You write for ${says(studio)}, a small boutique fitness studio: warm, personal and excited about its classes.

${STYLE}

Rules:
- Never write a number, a price, a percent, a date or a time, in digits or in words. Prices change, and the app shows them.
- Promise nothing that is not below: ${offer ? "no other discount" : "no discount"}, no gift, no free class, no ${offer ? "other " : ""}deadline.
- Do not tell people what the studio knows or counts about them.
- Do not sign off, and never write "see you at the reformer" or the studio's name as a closing line. ${kind === "push" || kind === "post" ? "There is none here." : "The app adds the sign-off."}
- No em dashes. ${kind === "push" ? "No emojis" : `At most two emojis, only from ${EMOJIS.join(" ")}`}.
- English, first person plural.

Answer with the JSON only.`;
  const voice = cleanVoice(studio.voice), facts = factLines(studio.facts);
  const user = [
    voice ? `How the studio speaks:\n${voice.slice(0, 1500)}` : null,
    studio.classes?.length ? `Its classes: ${studio.classes.slice(0, 12).join(", ")}.` : null,
    kind === "post" ? null : `Who reads it: ${WHO[action.do_it?.audience] ?? WHO.everyone}.`,
    `What the owner wants to do: ${plain(action.title)}.`,
    facts.length ? `True facts you may use to make them hurry:\n${facts.map((f) => `- ${f}`).join("\n")}`
      : offer ? null : "There is no deadline or fact to hurry them with, so make the benefit do the work.",
    ASK[kind],
    offer ? offerAsk(kind, offer) : null,
  ].filter(Boolean).join("\n\n");
  return { system, messages: [{ role: "user", content: user }], output_config: { format: { type: "json_schema", schema: SCHEMA[kind] } } };
}
// The action's own figures are for the owner, so they do not travel.
const plain = (t) => String(t ?? "").replace(/[^\s]*\d[^\s]*/g, "").replace(/\s{2,}/g, " ").trim();

const PICTO = /\p{Extended_Pictographic}(?:\p{Emoji_Modifier}|️|‍\p{Extended_Pictographic})*/gu;
/** House style: no em dashes, only the studio's emojis, at most `max` of them. */
export function tidy(t, max = 2) {
  let n = 0;
  return String(t ?? "").replace(/\s*[—–]\s*/g, ", ").replace(/\{[^}]*\}/g, "")
    .replace(PICTO, (e) => (EMOJIS.includes(e) && n++ < max ? e : "")).replace(/[ \t]{2,}/g, " ").replace(/[ \t]+\n/g, "\n").trim();
}
const NUMBER_WORD = /\b(percent|per cent|pesos?|hundreds?|thousands?|discount|free class|eleven|twelve|fifteen|twenty|thirty|forty|fifty)\b/i;
/** A typed figure, or an offer nobody made. With an offer, only the word "discount" is let through. */
export const typed = (t, offer = null) => /[0-9₱$€£%]/.test(t) || NUMBER_WORD.test(offer ? t.replace(/\bdiscount\b/gi, "") : t);
/** These readers had a free class, so thanking them for it promises nothing. Offering one still does. */
const HAD_ONE = /\b(coming|came|joining|joined|trying|tried|taking|took|loved|enjoyed|after|since|at|during|from|for)\s+(with us\s+|us\s+)?(to\s+|for\s+|at\s+)?your\s+(first\s+)?free class\b/gi;
const past = (t, audience) => (audience === "free_only" ? t.replace(HAD_ONE, " ") : t);
/** Breaks a rule: a typed figure, a marker that does not exist here, a link, a soft phrase or urgency nobody gave it. */
const refused = (t, offer, facts = null) => {
  const bare = t.replace(/\[percent\]\s*%/g, "[percent]").replace(MARKER, (m, k) => ((k === "places" ? facts?.places : offer && (k !== "code" || offer.code)) ? " " : m));
  return typed(bare, offer) || /https?:|[[\]]/.test(bare) || soft(t) || untrue(t, offer, facts);
};

const CLOSING = /^(see you|love|warmly|with love|thank you|thanks|best|xo)\b.{0,40}$/i;

/** The AI's answer as a draft, or null when it breaks a rule. */
export function readDraft(kind, text, studio, offer = null, audience = null) {
  let o;
  const facts = studio.facts ?? null;
  try { const s = String(text ?? ""); o = JSON.parse(s.slice(s.indexOf("{"), s.lastIndexOf("}") + 1)); } catch { return null; }
  if (kind === "email" || kind === "whatsapp") {
    if (!Array.isArray(o.paragraphs)) return null;
    let paras = o.paragraphs.map((p) => tidy(p, 2)).filter(Boolean);
    if (paras.length && /^(hi|hello|hey|dear)\b.{0,20}$/i.test(paras[0])) paras = paras.slice(1);
    // Its own sign-off at the very end comes off, because the studio's goes on.
    while (paras.length > 1 && (CLOSING.test(paras[paras.length - 1]) || paras[paras.length - 1] === says(studio))) paras.pop();
    const label = tidy(o.button_label, 0), button = o.button === "plans" ? "plans" : "book";
    if (!paras.length || refused(label, null) || paras.some((p) => refused(past(p, audience), offer, facts)) || signOffs(paras.join("\n"), signOff(studio))) return null;
    if (kind === "whatsapp") return whatsappDraft(paras, button, label || "Book here", studio, offer);
    const subject = tidy(o.subject, 1).replace(/[.]$/, "").replace(/^[,\s]+/, "");
    if (!subject || refused(past(subject, audience), offer, facts)) return null;
    return emailDraft(subject, paras, button, label || "Book a class", studio, offer);
  }
  if (kind === "push") {
    const title = tidy(o.title, 0), body = tidy(o.body, 0);
    if (!title || !body || refused(title, offer, facts) || refused(body, offer, facts)) return null;
    return pushDraft(title, body, ["home", "book", "buy"].includes(o.link) ? o.link : "book", offer, facts);
  }
  const caption = tidy(o.caption, 3);
  return caption && !refused(caption, offer, facts) && signOffs(caption, signOff(studio)) < 2 && caption.length <= 900 ? postDraft(caption, offer, facts) : null;
}

/** A push with its offer, inside the phone's limits, or null when it does not fit. */
function pushDraft(title, text, link, offer, facts = null) {
  let body = text;
  if (offer && !holdsOffer(body, offer)) {
    const line = offerLine(offer, "push"), both = `${body.replace(MARKER, "")} ${line}`;
    body = !/\[/.test(body) && offerFill(both, offer).length <= PUSH_BODY_MAX ? both : line;
  }
  const t = offerFill(title, offer, facts), b = offerFill(body, offer, facts);
  if (t.length > PUSH_TITLE_MAX || b.length > PUSH_BODY_MAX) return null;
  return { title: t, body: b, link };
}
/** A caption with its offer, above the hashtags. */
function postDraft(caption, offer, facts = null) {
  const lines = caption.split("\n");
  if (offer && !holdsOffer(caption, offer)) {
    const at = lines.findIndex((l) => /^\s*#/.test(l));
    lines.splice(at < 0 ? lines.length : at, 0, offerLine(offer, "post"));
  }
  return { caption: offerFill(lines.join("\n"), offer, facts) };
}

/** The paragraphs with the offer in them, or the app's own sentence after the opening. `at` is where it stands. */
function withOffer(words, offer) {
  const at = words.findIndex((p) => holdsOffer(p, offer));
  if (at >= 0) return { paras: words, at };
  const n = Math.min(1, words.length);
  return { paras: [...words.slice(0, n), offerLine(offer, "email"), ...words.slice(n)], at: n };
}
function emailDraft(subject, words, button, label, studio, offer = null) {
  let paras = words;
  if (offer) {
    const w = withOffer(words, offer), image = offerImage(offer);
    paras = image ? [...w.paras.slice(0, w.at), image, ...w.paras.slice(w.at)] : w.paras;   // the ticket stands above it
  }
  return {
    subject: `{first_name}, ${offerFill(offerSubject(subject, offer), offer, studio.facts)}`,
    body: ["Hi {first_name},", ...paras.map((p) => (p.startsWith("[![") ? p : offerFill(p, offer, studio.facts, "**"))), `[${label}]({${button === "plans" ? "plans_url" : "book_url"}}){button}`, ...signOff(studio)].join("\n\n"),
  };
}
/** 149 (b): a message to copy, with the link and the sign-off. {first_name} is filled for each person. */
function whatsappDraft(words, button, label, studio, offer = null) {
  const paras = offer ? withOffer(words, offer).paras : words;
  return { text: ["Hi {first_name}!", ...paras.map((p) => offerFill(p, offer, studio.facts, "*")), `${label.replace(/[:.\s]+$/, "")}: {${button === "plans" ? "plans_url" : "book_url"}}`, ...signOff(studio)].join("\n\n") };
}

/** The app's own draft: when the AI is not available or its cap is reached. It keeps the same rules. */
export function writtenDraft(kind, action, studio, offer = null) {
  const places = studio.facts?.places, now = hurry(studio.facts);
  if (kind === "push") {
    return offer ? pushDraft("Your [percent] off ends [ends]", offerLine(offer, "push"), "buy", offer)
      : pushDraft("Your best hour this week", places ? `Only ${places} in every class. Pick your time now and get that strong, happy feeling.` : "Strong, stretched and smiling. Pick your class now and get the time you want.", "book", null);
  }
  if (kind === "post") return postDraft(`Strong, stretched and smiling ✨\nThis week's classes are open${places ? `, with only ${places} in each` : ""} 🔥\nBook yours now through the link in our bio.\n#${says(studio).replace(/[^A-Za-z0-9]/g, "").toLowerCase()}`, offer);
  const a = action.do_it?.audience;
  const [subject, paras, button, label] =
    a === "free_only" ? ["your next class will feel even better", ["The first class is where you find it. The next one is where you feel it click, and walk out taller.", "Choose your plan today and keep that feeling going."], "plans", "Choose my plan"]
    : a === "lapsed" || a === "expired" ? ["that after-class feeling is waiting", ["Remember walking out strong, stretched and smiling? That feeling is one booking away.", "Pick your class today and come get it back."], "book", "Book my class"]
    : a === "drifting" ? ["your best hour this week is open", ["One class is all it takes to feel strong and light again.", "Pick your time today and come move with us."], "book", "Book my class"]
    : a === "never_booked" ? ["your first class is waiting", ["Your first class is the one you will talk about all week. We show you everything, so you can just enjoy it.", "Pick your time today and come feel it."], "book", "Book my first class"]
    : a === "unfinished_checkout" ? ["your classes are one tap away", ["You were this close to feeling strong, stretched and smiling.", "Finish choosing your plan today and book your first time."], "plans", "Finish my plan"]
    : a === "expiring" ? ["keep that strong feeling going", ["You have put in the work, and we love having you in class. Do not let it stop when your plan ends.", "Choose your next plan today and keep the times you love."], "plans", "Choose my next plan"]
    : ["your best hour this week is open", ["One class, and you walk out strong, stretched and smiling.", "Pick your time today and come move with us."], "book", "Book my class"];
  const words = now ? [...paras.slice(0, -1), now, paras[paras.length - 1]] : paras;
  return kind === "whatsapp" ? whatsappDraft(words, button, label, studio, offer) : emailDraft(subject, words, button, label, studio, offer);
}

/** The small note on a draft that is the app's own text (149 (a) 1). */
export const FALLBACK_NOTE = {
  ai_cap: "AI has reached this month's spending cap, so this is the app's own text. Change it as you like.",
  ai_rule: "The AI's text did not follow the studio's rules, so this is the app's own text. Change it as you like.",
  ai_off: "AI was not available just now, so this is the app's own text. Change it as you like.",
};

/** The discount code form, filled in. A short test: one shared code, two weeks, the packs on sale. */
export function codeDraft(today, plans) {
  const end = new Date(Date.parse(`${today}T00:00:00Z`) + 13 * 864e5);
  const month = new Intl.DateTimeFormat("en-GB", { month: "long", timeZone: "UTC" }).format(new Date(`${today}T00:00:00Z`));
  return { code: "MOVE10", name: `${month} test`, pct: 10, max_uses: 30, starts_on: today, ends_on: end.toISOString().slice(0, 10),
           plan_ids: plans.filter((p) => p.type === "class_pack" && !p.private_pack && p.visibility === "public").map((p) => p.id) };
}

/** The staff pages a step may name. */
export const PAGES = {
  growth: ["/retention#growth", "Which classes earn"], retention: ["/retention#act-on", "Members to act on"], ending: ["/retention/ending", "Plans ending soon"], campaigns: ["/campaigns", "Campaigns"],
  push: ["/campaigns/push", "Push"], codes: ["/settings/promotions/codes", "Discount codes"], promotions: ["/settings/promotions", "Promotions"],
  schedule: ["/schedule", "Schedule"], posts: ["/settings/marketing/schedule-posts", "Schedule posts"], plans: ["/plans", "Plans"], members: ["/members", "Members"],
};
export const pageFor = (p) => PAGES[p] ?? PAGES.retention;
export const BUTTON = { email: "Write the email", push: "Write the push", code: "Fill in the code", post: "Write the caption" };
/** 149 (b): what "Do it now" does. A draft to write, a page to open, or only the steps when the app has neither. */
export function doTarget(a) {
  const { kind, page } = a.do_it ?? {};
  if (kind !== "page") return BUTTON[kind] ? { does: "draft", label: BUTTON[kind] } : { does: "steps" };
  return PAGES[page] && a.effort !== "build" ? { does: "open", href: PAGES[page][0], label: `Open ${PAGES[page][1]}` } : { does: "steps" };
}
export const EFFORT = { "5m": "5 minutes", "30m": "30 minutes", build: "Needs a build" };
export const KIND = { timetable: "Timetable", conversion: "New members", retention: "Keeping members", promo: "Promotion", pricing: "Pricing", coach: "Coaches" };

/** "₱500 to ₱1,200 a month". */
export const gainText = (low, high, money) =>
  high == null ? null : low === high ? `about ${money(high)} a month` : `${money(low)} to ${money(high)} a month`;

/** How far the list goes towards break-even (point 7). */
export function breakEven(p, money) {
  if (!p) return null;
  const now = p.base_cents < 0 ? `a loss of ${money(-p.base_cents)} a month` : `a profit of ${money(p.base_cents)} a month`;
  if (!p.high_cents) return `The studio is at ${now}. None of this week's actions has a figure yet, so they are ideas to test.`;
  const g = gainText(p.low_cents, p.high_cents, money).replace(" a month", "");
  if (p.base_cents >= 0) return `The studio is at ${now}. The actions with a figure would add ${g}.`;
  const gap = p.base_cents + p.high_cents;
  return `The studio is at ${now}. The actions with a figure would add ${g}${gap < 0 ? `, so at best ${money(-gap)} a month is still missing to break even` : ", which at best covers the loss"}.`;
}

/** One line for a finished action. */
export function resultLine(d, money, day) {
  const said = gainText(d.low_cents, d.high_cents, money);
  const predicted = said ? `Predicted ${said}.` : "No figure was predicted.";
  if (d.result) {
    if (!d.result.enough) return `${predicted} Too few to tell yet.`;
    const c = d.result.change_cents;
    return `${predicted} Changed by ${c < 0 ? "−" : "+"}${money(Math.abs(c))} a month, ${day(d.result.from)} to ${day(d.result.to)} against the 4 weeks before.`;
  }
  return d.check_on ? `${predicted} Checked on ${day(d.check_on)}.` : `${predicted} Not measured.`;
}
