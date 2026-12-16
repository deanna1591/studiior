// Decision 149: the "Do it now" drafts and the words on "This week's actions".
// Mocked AI answers only; nothing here calls anybody.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  EMOJIS, FALLBACK_NOTE, PUSH_BODY_MAX, PUSH_TITLE_MAX, audienceFilter, breakEven, codeDraft, dayInWords, draftRequest, gainText, PAGES, plansInWords, readDraft, resultLine, signOff, tidy, typed, writtenDraft,
} from "../lib/action-drafts.mjs";
import { aiRunResponse, meteredCall } from "../lib/ai.mjs";
import { ticksBetween } from "../lib/charts.mjs";
import { renderBody } from "../lib/email-body.mjs";

const RPC = { name: "Reform Collective", slug: "reformcollective", voice: "Warm and short.", classes: ["REFORMER BURN"] };
const OTHER = { name: "Barre Room", slug: "barre", voice: null, classes: [] };
const ACTION = { title: "Invite 34 first-timers back for ₱1,800", why: "34 people came", do_it: { kind: "email", audience: "free_only" } };
const money = (c) => `₱${(c / 100).toLocaleString("en-GB")}`;
const j = JSON.stringify;
const house = (t) => {
  assert.ok(!/[—–]/.test(t), `dash in: ${t}`);
  for (const e of t.match(/\p{Extended_Pictographic}\p{Emoji_Modifier}?/gu) ?? []) assert.ok(EMOJIS.includes(e), `emoji ${e}`);
  assert.ok(!/[0-9₱%]/.test(t), `figure in: ${t}`);
};

test("an email comes out in the studio's shape, whatever the AI put round it", () => {
  const d = readDraft("email", "Here: " + j({
    subject: "we saved you a spot — come back 🚀", button: "plans", button_label: "See the plans",
    paragraphs: ["Hi there,", "It was lovely to meet you — truly 🎉✨", "Come again when you are ready 🎀", "See you soon!", "RPC Studio"],
  }), RPC);
  assert.equal(d.subject, "{first_name}, we saved you a spot, come back");
  assert.equal(d.body, "Hi {first_name},\n\nIt was lovely to meet you, truly ✨\n\nCome again when you are ready 🎀\n\n[See the plans]({plans_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio");
  house(d.body); house(d.subject);
  assert.ok(renderBody(d.body, { accent: "{accent}" }).html.includes("{plans_url}"));
});

test("a typed price, percent, date, offer or link is refused", () => {
  const ok = { subject: "come back", paragraphs: ["We would love to see you."], button: "book", button_label: "Book a class" };
  assert.ok(readDraft("email", j(ok), RPC));
  for (const bad of ["Packs are ₱4,750.", "Take ten percent off.", "Only 3 left.", "A free class for you.", "Use this discount.", "Go to https://x.example now.", "Book [here](x)."])
    assert.equal(readDraft("email", j({ ...ok, paragraphs: [bad] }), RPC), null, bad);
  assert.equal(readDraft("email", j({ ...ok, subject: "20 off" }), RPC), null);
  assert.equal(readDraft("email", "no json", RPC), null);
  assert.equal(readDraft("email", j({ subject: "x" }), RPC), null);
  assert.ok(typed("₱500") && typed("fifty") && !typed("This week"));
});

test("a push fits the phone and has no emoji; a caption keeps only the studio's", () => {
  assert.deepEqual(readDraft("push", j({ title: "Room this week 🎀", body: "Pick a class — save your spot.", link: "elsewhere" }), RPC),
    { title: "Room this week", body: "Pick a class, save your spot.", link: "book" });
  assert.equal(readDraft("push", j({ title: "x".repeat(PUSH_TITLE_MAX + 1), body: "b", link: "book" }), RPC), null);
  assert.equal(readDraft("push", j({ title: "t", body: "x".repeat(PUSH_BODY_MAX + 1), link: "book" }), RPC), null);
  const c = readDraft("post", j({ caption: "New week 🌸 new burn 🔥\nCome strong 💪🏻\nSoft too 💗 and shiny ✨ and more 🎀\n#pilates" }), RPC).caption;
  assert.equal(c, "New week new burn 🔥\nCome strong 💪🏻\nSoft too 💗 and shiny and more\n#pilates");
  house(c);
});

test("the written drafts follow the same rules", () => {
  for (const studio of [RPC, OTHER]) {
    for (const audience of ["everyone", "free_only", "lapsed", "expired", "expiring", "never_booked", "unfinished_checkout"]) {
      const d = writtenDraft("email", { title: "", do_it: { audience } }, studio);
      house(d.subject); house(d.body);
      assert.ok(d.subject.startsWith("{first_name}, "));
      assert.ok(d.body.endsWith(`\n\n${signOff(studio).join("\n\n")}`));
      assert.ok(!/[^\n]\n[^\n]/.test(d.body), "a blank line between paragraphs");
    }
    const p = writtenDraft("push", ACTION, studio);
    assert.ok(p.title.length <= PUSH_TITLE_MAX && p.body.length <= PUSH_BODY_MAX); house(p.title + p.body);
    house(writtenDraft("post", ACTION, studio).caption);
  }
  assert.deepEqual(signOff(RPC), ["See you at the reformer!🎀", "RPC Studio"]);
  assert.deepEqual(signOff(OTHER), ["See you soon!", "Barre Room"]);
});

test("what the AI is asked holds the rules and no figure of the studio's", () => {
  for (const k of ["email", "push", "post"]) {
    const r = draftRequest(k, ACTION, RPC), all = r.system + r.messages[0].content;
    assert.ok(!/34|1,800|₱/.test(all), "the owner's figures do not travel");
    assert.match(r.system, /Never write a number, a price/);
    assert.match(r.system, /No em dashes/);
    assert.equal(r.output_config.format.schema.additionalProperties, false);
  }
  assert.match(draftRequest("email", ACTION, RPC).messages[0].content, /came for a free class/);
});

test("the audience, the code form and the pages", () => {
  assert.deepEqual([audienceFilter("lapsed"), audienceFilter("free_only"), audienceFilter("everyone"), audienceFilter("x")], [{ situation: "lapsed" }, { plan_state: "free_only" }, {}, {}]);
  const c = codeDraft("2026-12-25", [{ id: "a", type: "class_pack", visibility: "public" }, { id: "b", type: "class_pack", visibility: "hidden" }, { id: "c", type: "recurring", visibility: "public" }, { id: "d", type: "class_pack", visibility: "public", private_pack: true }]);
  assert.deepEqual([c.starts_on, c.ends_on, c.plan_ids, c.name], ["2026-12-25", "2027-01-07", ["a"], "December test"]);
  const sql = readFileSync(new URL("../supabase/migrations/20260834510000_decision149_weekly_actions.sql", import.meta.url), "utf8");
  for (const p of Object.keys(PAGES)) assert.ok(sql.includes(`\n  ${p} (`), `the review is told about ${p}`);
});

test("gains, break-even and results in words", () => {
  assert.equal(gainText(0, 180000, money), "₱0 to ₱1,800 a month");
  assert.equal(gainText(520000, 520000, money), "about ₱5,200 a month");
  assert.equal(gainText(null, null, money), null);
  assert.match(breakEven({ base_cents: -3000000, low_cents: 50000, high_cents: 180000 }, money), /a loss of ₱30,000 a month.*at best ₱28,200 a month is still missing/);
  assert.match(breakEven({ base_cents: -100000, low_cents: 50000, high_cents: 180000 }, money), /at best covers the loss/);
  assert.match(breakEven({ base_cents: -100000, low_cents: 0, high_cents: 0 }, money), /ideas to test/);
  const day = (d) => d, r = { before_cents: 0, after_cents: 1, change_cents: -70000, from: "a", to: "b", n: 30, enough: true };
  assert.equal(resultLine({ low_cents: 0, high_cents: 180000, result: r }, money, day), "Predicted ₱0 to ₱1,800 a month. Changed by −₱700 a month, a to b against the 4 weeks before.");
  assert.equal(resultLine({ low_cents: null, high_cents: null, result: { ...r, enough: false } }, money, day), "No figure was predicted. Too few to tell yet.");
  assert.equal(resultLine({ low_cents: null, high_cents: null, result: null, check_on: "c" }, money, day), "No figure was predicted. Checked on c.");
});

test("the scale holds a loss and zero", () => {
  assert.deepEqual(ticksBetween(-30000, -12000), [-30000, -20000, -10000, 0]);
  for (const [a, b] of [[-3251400, -3000000], [-100, 900], [0, 0], [5, 10]]) {
    const t = ticksBetween(a, b); assert.ok(t.includes(0) && t[0] <= Math.min(0, a) && t[t.length - 1] >= Math.max(0, b));
  }
});

test("a draft past the cap makes no call; under it the answer's shape is kept", async () => {
  let calls = 0, body;
  const fetch = async (_u, o) => { calls++; body = JSON.parse(o.body); return new Response(j({ id: "m", type: "message", role: "assistant", model: "claude-sonnet-5-5", content: [{ type: "text", text: "{}" }], stop_reason: "end_turn", usage: { input_tokens: 5, output_tokens: 5 } }), { status: 200, headers: { "content-type": "application/json" } }); };
  const go = (gate) => meteredCall({ rpc: async (fn) => ({ data: fn === "ai_call_begin" ? gate : null, error: null }), env: { ANTHROPIC_API_KEY: "k" }, studioId: "s", feature: "action_draft", request: draftRequest("push", ACTION, RPC), fetch });
  assert.equal((await go({ ok: false, reason: "ai_cap" })).error, "ai_cap");
  assert.equal(calls, 0);
  assert.ok((await go({ ok: true, id: "1", model: "claude-sonnet-5-5", max_tokens: 100, effort: "low", timeout_ms: 5000 })).ok);
  assert.equal(body.output_config.effort, "low");
  assert.equal(body.output_config.format.type, "json_schema");
});

// ---- 149 (a): the studio's active offer in a draft --------------------------------------
const PLANS = [["Intro Offer", "trial"], ["5-Class Pack", "class_pack"], ["10-Class Pack", "class_pack"], ["8 Classes Monthly", "recurring"], ["Single Drop-in", "drop_in"]];
const offer = (o = {}) => ({ id: "b", kind: "code", code: "COMEBACK15", pct: 15, ends_on: "2026-12-31", year: 2026, image_url: "https://cdn.example.com/ticket%20%281%29.png",
  plans: PLANS.map(([name, type]) => ({ name, type, covered: type !== "drop_in" })), ...o });
const SALE = offer({ kind: "promotion", code: null, pct: 20, image_url: null });
const WORDS = "the Intro Offer, any class pack or any membership";
const IMAGE = "[![15% off with code COMEBACK15](https://cdn.example.com/ticket%20%281%29.png)]({book_url})";
const mail = (paragraphs, more = {}) => j({ subject: "your next class is waiting", paragraphs, button: "plans", button_label: "See the plans", ...more });

test("an email carries the code in bold, the date in words and the ticket above it", () => {
  const d = readDraft("email", mail(["It was lovely to meet you 🎀", "Use **[code]** for [percent] off [plans] until [until].", "Come as you are."]), RPC, offer());
  assert.equal(d.body, `Hi {first_name},\n\nIt was lovely to meet you 🎀\n\n${IMAGE}\n\nUse **COMEBACK15** for 15% off ${WORDS} until Thursday, 31 December.\n\nCome as you are.\n\n[See the plans]({plans_url}){button}\n\nSee you at the reformer!🎀\n\nRPC Studio`);
  const html = renderBody(d.body, { accent: "{accent}" }).html;
  assert.match(html, /<a href="\{book_url\}"[^>]*><img src="https:\/\/cdn\.example\.com\/ticket%20%281%29\.png"/);
  assert.ok(html.includes("<strong>COMEBACK15</strong>"));
  assert.equal(readDraft("email", mail(["Hello again.", "Take [percent]% off with [code] until [until]."], { subject: "[percent] off for you" }), RPC, offer()).subject, "{first_name}, 15% off for you");
});

test("an offer the AI leaves out, or half out, is put in by the app", () => {
  const line = `Use the code **COMEBACK15** for 15% off ${WORDS}. It is valid until Thursday, 31 December.`;
  for (const paras of [["So good to meet you.", "Come again."], ["So good to meet you.", "You get [percent] off."]]) {
    const b = readDraft("email", mail(paras), RPC, offer()).body;
    assert.ok(b.includes(`So good to meet you.\n\n${IMAGE}\n\n${line}\n\n`), b);
    assert.ok(!/\[(code|percent|until|plans)\]/.test(b));
  }
});

test("the image line needs a saved https link, and a promotion has no code", () => {
  for (const image_url of [null, "", "http://cdn.example.com/a.png", "javascript:alert(1)", 'https://a.example/x.png"><b>'])
    assert.ok(!writtenDraft("email", ACTION, RPC, offer({ image_url })).body.includes("!["), String(image_url));
  const b = writtenDraft("email", ACTION, RPC, SALE).body;
  assert.ok(b.includes(`Until Thursday, 31 December you get 20% off ${WORDS}. No code needed.`) && !b.includes("!["));
  assert.equal(readDraft("email", mail(["Use [code] for [percent] off until [until]."]), RPC, SALE), null, "a code that does not exist");
});

test("with no fitting offer there is no code and no marker gets through", () => {
  assert.equal(readDraft("email", mail(["Use [code] now."]), RPC, null), null);
  assert.ok(!/%|code/i.test(writtenDraft("email", ACTION, RPC, null).body));
  assert.deepEqual(writtenDraft("email", ACTION, RPC, null), writtenDraft("email", ACTION, RPC));
  assert.match(draftRequest("email", ACTION, RPC, null).system, /no discount, no gift/);
});

test("a typed figure is still refused beside an offer", () => {
  for (const bad of ["Take 15% off with [code] until [until].", "Use COMEBACK15 for [percent] off until [until].", "Until 31 December, [percent] off with [code].", "A free class too with [code].", "[code] [percent] [until] [price]"])
    assert.equal(readDraft("email", mail([bad]), RPC, offer()), null, bad);
  assert.ok(readDraft("email", mail(["Your discount code is [code], [percent] off until [until]."]), RPC, offer()));
  assert.equal(readDraft("email", mail(["Come back."], { button_label: "Get [percent] off" }), RPC, offer()), null);
});

test("a push and a caption carry it as plain text, inside the limits", () => {
  const p = readDraft("push", j({ title: "[percent] off this week", body: "Use [code] until [until] and come move with us.", link: "book" }), RPC, offer());
  assert.deepEqual(p, { title: "15% off this week", body: "Use COMEBACK15 for 15% off until Thursday, 31 December.", link: "book" });
  const q = readDraft("push", j({ title: "Come back", body: "We saved you a spot.", link: "book" }), RPC, offer());
  assert.equal(q.body, "We saved you a spot. Use COMEBACK15 for 15% off until Thursday, 31 December.");
  assert.ok(q.body.length <= PUSH_BODY_MAX);
  for (const o of [offer({ code: "ABCDEFGHIJKLMNOPQRST", ends_on: "2027-09-30" }), SALE]) {
    const w = writtenDraft("push", ACTION, RPC, o); assert.ok(w && w.body.length <= PUSH_BODY_MAX && !w.body.includes("[")); }
  const c = readDraft("post", j({ caption: "New week ✨\nBook through the link in bio.\n#pilates" }), RPC, offer()).caption;
  assert.equal(c, `New week ✨\nBook through the link in bio.\nUse the code COMEBACK15 for 15% off ${WORDS}. It is valid until Thursday, 31 December.\n#pilates`);
  assert.ok(!c.includes("**"));
});

test("the AI is told about the offer without its figures, and the rules stay", () => {
  for (const k of ["email", "push", "post"]) {
    const r = draftRequest(k, ACTION, RPC, offer()), ask = r.messages[0].content;
    assert.ok(/\[code\]/.test(ask) && /\[percent\]/.test(ask) && /\[until\]/.test(ask));
    assert.ok(!/COMEBACK15|15%|31 December/.test(ask + r.system));
    assert.match(r.system, /Never write a number, a price/); assert.match(r.system, /no other discount, no gift/);
    assert.ok(!/\[code\]/.test(draftRequest(k, ACTION, RPC, SALE).messages[0].content));
  }
});

test("the date and the plans in words", () => {
  assert.equal(dayInWords("2026-12-31", 2026), "Thursday, 31 December");
  assert.equal(dayInWords("2027-01-07", 2026), "Thursday, 7 January 2027");
  assert.equal(plansInWords(offer().plans), WORDS);
  assert.equal(plansInWords(PLANS.map(([name, type]) => ({ name, type, covered: name === "5-Class Pack" }))), "the 5-Class Pack");
  for (const n of Object.values(FALLBACK_NOTE)) { assert.ok(/app's own text/.test(n)); assert.ok(!/[—–]/.test(n)); }
});

test("the first real answer (16 Dec 2026) is a draft: a class they had is not a promise", () => {
  const raw = mail(["Thanks for coming to your free class with us. Reformer is hard and fun, and we hope it felt that way for you too 💗",
    "If you'd like to keep going, here's a little something from us. Use code [code] at checkout for [percent] off [plans], until [until].",
    "No pressure at all. If you're ready, we'll be here. Kita-kits on the reformer!"], { subject: "we'd love to see you back on the reformer" });
  const d = readDraft("email", raw, RPC, offer({ image_url: null }), "free_only");
  assert.ok(d.body.includes("Thanks for coming to your free class with us.") && d.body.includes(`Use code **COMEBACK15** at checkout for 15% off ${WORDS}, until Thursday, 31 December.`));
  assert.equal(readDraft("email", raw, RPC, offer(), "lapsed"), null, "only for people who had one");
  for (const bad of ["Book your free class today.", "Your free class is waiting.", "Come for another free class.", "Thanks for coming. A free class for you.", "Claim your first free class."])
    assert.equal(readDraft("email", mail([bad]), RPC, null, "free_only"), null, bad);
});
