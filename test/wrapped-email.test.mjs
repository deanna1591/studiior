// Decision 152, build 6b: the Wrapped emails as a gift to unwrap. Made-up
// people only. Three things are held here: the composer draws the three gift
// blocks, the templates the migration stores are exactly what the composer
// writes (so a save on the Templates page changes nothing), and a covered line
// is in an email only when that Wrapped really has the slide.
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import { renderBody } from "../lib/email-body.mjs";
import { buildWrappedSlides } from "../lib/wrapped-slides.mjs";
import { buildCoachWrappedSlides } from "../lib/wrapped-coach-slides.mjs";

const BODY = `Hi {first_name},

::: gift
We'll give you one for free
{classes}
classes this season
:::

::: wrapped
The rest is still wrapped:
🔥 You burned {bar_flames} flames
💗 Your #1 coach is {bar_coach}
:::

::: surprise
**One more surprise.** It lasts {offer_hours} {offer_hours_word}.
:::

[Open my year-end Wrapped 🎀]({wrapped_url}){button}

Bye`;

test("the composer draws the figure box, one row per covered line, the dark box and the pill button", () => {
  const { html, text } = renderBody(BODY, { accent: "{accent}" });
  assert.equal((html.match(/<tr data-gift="line">/g) || []).length, 2);
  assert.equal((html.match(/data-gift="box"/g) || []).length, 1);
  assert.match(html, /font-size:64px[^>]*>\{classes\}<\/div>/);
  assert.match(html, /<strong>One more surprise\.<\/strong> It lasts \{offer_hours\} \{offer_hours_word\}\./);
  assert.match(html, /<a href="\{wrapped_url\}" style="[^"]*">Open my year-end Wrapped 🎀<\/a>/);
  assert.ok(!html.includes(":::"), "no marker in the HTML");
  assert.ok(!text.includes(":::"), "no marker in the plain text");
  assert.ok(!text.includes("**"), "no bold marks in the plain text");
  assert.match(text, /We'll give you one for free\n\{classes\}\nclasses this season/);
  assert.match(text, /The rest is still wrapped:\n🔥 You burned \{bar_flames\} flames\n💗 Your #1 coach is \{bar_coach\}/);
  assert.match(text, /Open my year-end Wrapped 🎀: \{wrapped_url\}/);
});

test("the label line of the covered list is a row of its own, never removable", () => {
  const { html } = renderBody(BODY, { accent: "{accent}" });
  const label = html.slice(0, html.indexOf('<tr data-gift="line">'));
  assert.match(label, /The rest is still wrapped:/);
});

test("an email with no gift block is drawn exactly as before", () => {
  const plain = "Hi {first_name},\n\n::: card\nA\nB\n:::\n\n[Go]({url}){button}\n\nBye";
  const { html, text } = renderBody(plain, { accent: "{accent}" });
  assert.ok(!html.includes("data-gift"));
  assert.ok(!html.includes("border-radius:999px"), "the ordinary button is not the pill");
  assert.match(text, /Go: \{url\}/);
});

// ---- the stored templates are the composer's own output
function stored() {
  const dir = new URL("../supabase/migrations/", import.meta.url);
  const f = fs.readdirSync(dir).find((x) => x.endsWith("_decision152_wrapped_6b.sql"));
  const sql = fs.readFileSync(new URL(f, dir), "utf8");
  const out = [];
  // each value is a standard SQL string: an apostrophe inside it is doubled
  const Q = "'((?:[^']|'')*)'";
  const un = (x) => x.replace(/''/g, "'");
  const shared = new RegExp(`update notification_templates\\n\\s+set subject = ${Q},\\n\\s+text_body = ${Q},\\n\\s+html_body = ${Q}\\n where key = '([a-z_]+)';`, "g");
  for (const m of sql.matchAll(shared)) out.push({ where: "shared", key: m[4], subject: un(m[1]), body: un(m[2]), html: un(m[3]) });
  const reform = new RegExp(`update notification_templates_overrides o\\n\\s+set subject = ${Q},\\n\\s+body = ${Q},\\n\\s+body_text = ${Q},\\n\\s+body_html = ${Q},[\\s\\S]*?o\\.key = '([a-z_]+)'`, "g");
  for (const m of sql.matchAll(reform)) out.push({ where: "reform", key: m[5], subject: un(m[1]), body: un(m[2]), text: un(m[3]), html: un(m[4]) });
  return out;
}
const UNSUB = /<p style="[^"]*"><a href="\{unsubscribe_url\}" style="[^"]*">Unsubscribe<\/a><\/p>/;

test("the migration stores six templates: three shared, three for Reform", () => {
  const t = stored();
  assert.deepEqual(t.map((x) => `${x.where}:${x.key}`).sort(), [
    "reform:wrapped_coach_ready", "reform:wrapped_ready", "reform:wrapped_ready_first",
    "shared:wrapped_coach_ready", "shared:wrapped_ready", "shared:wrapped_ready_first",
  ]);
});

test("each stored HTML is exactly what the Templates page would save from its body", () => {
  for (const t of stored()) {
    const r = renderBody(t.body, { accent: "{accent}" });
    const want = r.html.replace("<p>Unsubscribe: {unsubscribe_url}</p>", "UNSUB");
    assert.equal(t.html.replace(UNSUB, "UNSUB"), want, `${t.where}:${t.key} html`);
    if (t.text !== undefined) assert.equal(t.text, r.text, `${t.where}:${t.key} text`);
  }
});

test("voice: no em dash, the sign-offs, the subject, and no price typed in", () => {
  for (const t of stored()) {
    for (const s of [t.subject, t.body, t.html]) assert.ok(!s.includes("—"), `${t.where}:${t.key} has an em dash`);
    assert.ok(!/₱|PHP|\d+% off/.test(t.body), `${t.where}:${t.key} types a price or a percentage`);
    assert.ok(t.subject.startsWith("{first_name}, open your year-end Wrapped with "), t.subject);
    const member = t.key !== "wrapped_coach_ready";
    assert.equal(t.body.includes("::: surprise"), member, `${t.key}: only member emails carry the offer box`);
    assert.equal(t.body.includes("{unsubscribe_url}"), member);
    if (t.where === "reform") {
      assert.equal(t.subject, "{first_name}, open your year-end Wrapped with RPC 🎀");
      assert.match(t.body, member ? /\n\nSee you at the reformer!🎀\n\nRPC Studio\n/ : /\n\nThank you!\n\nRPC Studio$/);
    } else {
      assert.equal(t.subject, "{first_name}, open your year-end Wrapped with {studio_name}");
    }
  }
});

// ---- a covered line only where the Wrapped has that slide
const SEASON = { id: "s1", name: "Made-up Wrapped", starts_on: "2026-11-09", ends_on: "2026-12-31", status: "published" };
const kindsOf = (v) => v.slides.map((x) => x.kind);
const MEMBER = {
  first_name: "Maxi", last_name: "One", minutes: 650, first_class_date: "2026-11-09", first_class_time: "11:00",
  first_class_type: "FLOW", first_class_coach: "Quilla", day_one_number: 10, favourite_type: "FLOW", favourite_type_count: 8,
  flames: 33, coach_1: "Quilla", coach_1_id: "c1", coach_1_classes: 5, most_active_weekday: "Friday", most_active_dow: 5,
  most_active_hour: 11, persona: "The Morning Mover", persona_band: 2, longest_weekly_streak: 3, streak_alive: true, top_percent: 10,
};
const TYPES = [{ name: "FLOW", burn_rate: 3 }];

// The rule the SQL applies (wrapped_email_tokens_run), written once more here
// against the slides a member is really shown.
test("the short Wrapped (1 class) has no persona slide, so the first-class email gets no persona line", () => {
  const one = buildWrappedSlides({ card: { kind: "member", season: SEASON, figures: { ...MEMBER, classes: 1 } }, studioName: "Made-up Studio", types: TYPES });
  const many = buildWrappedSlides({ card: { kind: "member", season: SEASON, figures: { ...MEMBER, classes: 3 } }, studioName: "Made-up Studio", types: TYPES });
  assert.equal(one.version, "short");
  assert.ok(!kindsOf(one).includes("persona"), `short version: ${kindsOf(one)}`);
  assert.ok(kindsOf(many).includes("persona"), `full version: ${kindsOf(many)}`);
});

test("the coach Wrapped has a regulars slide only for a coach with a regular", () => {
  const fig = {
    instructor_id: "c1", coach: "Quilla Made", classes_taught: 4, unique_members: 5, checkins_total: 9, minutes_taught: 200,
    first_class_date: "2026-11-09", first_class_time: "07:00", first_class_type: "FLOW", signature_type: "FLOW",
    signature_type_count: 4, flames_lit: 12, persona: "The Early Riser", persona_band: 1,
  };
  const withR = buildCoachWrappedSlides({ card: { kind: "coach", season: SEASON, figures: { ...fig, regular_1: "Maxi", regular_1_classes: 3 } }, studioName: "Made-up Studio", types: TYPES });
  const noR = buildCoachWrappedSlides({ card: { kind: "coach", season: SEASON, figures: { ...fig, regular_1: null } }, studioName: "Made-up Studio", types: TYPES });
  assert.ok(kindsOf(withR).includes("regulars"), `${kindsOf(withR)}`);
  assert.ok(!kindsOf(noR).includes("regulars"), `${kindsOf(noR)}`);
  // members moved is a number slide, the signature class the favourite slide
  for (const k of ["coachNumber", "favourite", "persona"]) assert.ok(kindsOf(withR).includes(k), `coach slide ${k}: ${kindsOf(withR)}`);
});
