// Decision 125: the website chat widget's validation, its sentences, the
// measured button colours, and that the embed carries the module verbatim.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  CHAT_MAX, chatValidate, chatSuccessLines, chatFailureLine, chatButtonColors, chatRatio, chatRgb,
} from "../lib/chat-widget.mjs";
import { chatBlock, refreshChat, configureChat } from "../scripts/build-embed.mjs";

const good = { firstName: "Nina", email: "nina@example.com", phone: "", message: "Do you have beginner classes?" };

test("a complete message passes and is trimmed", () => {
  const v = chatValidate({ ...good, firstName: "  Nina ", message: " Hi " });
  assert.equal(v.ok, true);
  assert.deepEqual(v.errors, {});
  assert.equal(v.value.firstName, "Nina");
  assert.equal(v.value.message, "Hi");
});

test("each required field refuses with its sentence", () => {
  assert.equal(chatValidate({ ...good, firstName: "" }).errors.firstName, "Please add your first name.");
  assert.equal(chatValidate({ ...good, email: "nina@" }).errors.email, "Please check your email address.");
  assert.equal(chatValidate({ ...good, email: "" }).errors.email, "Please check your email address.");
  assert.equal(chatValidate({ ...good, message: "   " }).errors.message, "Please write a message.");
  assert.equal(chatValidate({ ...good, message: "x".repeat(CHAT_MAX + 1) }).errors.message,
    "Keep your message to 2000 characters or fewer.");
  assert.equal(chatValidate({ ...good, message: "x".repeat(CHAT_MAX) }).ok, true);
});

test("phone is optional, and checked only when given", () => {
  assert.equal(chatValidate({ ...good, phone: "" }).ok, true);
  assert.equal(chatValidate({ ...good, phone: "+63 917 123 4567" }).ok, true);
  assert.equal(chatValidate({ ...good, phone: "call me" }).errors.phone, "Please check your phone number.");
});

test("the success and failure sentences", () => {
  assert.deepEqual(chatSuccessLines("Nina", false),
    ["Thanks, Nina! We've got your message and will reply by email."]);
  assert.deepEqual(chatSuccessLines("Nina", true),
    ["Thanks, Nina! We've got your message and will reply by email.", "You can also see our reply in the app."]);
  assert.equal(chatFailureLine("rpcstudiomanila@gmail.com"),
    "That didn't send. Please try again or email rpcstudiomanila@gmail.com.");
  assert.equal(chatFailureLine(""), "That didn't send. Please try again.");
});

test("the button text clears 4.5:1 on Reform's accents and on the extremes", () => {
  for (const accent of ["#F2BFCD", "#B85C38", "#BEF738", "#1E3A8A", "#FFFFFF", "#000000", "#E9D400", "nonsense"]) {
    const c = chatButtonColors(accent);
    const r = chatRatio(chatRgb(c.fill), chatRgb(c.ink));
    assert.ok(r >= 4.5, `${accent}: ${c.fill} / ${c.ink} = ${r.toFixed(2)}`);
  }
  // Reform's pale pink keeps its own colour with dark text rather than being darkened.
  assert.deepEqual(chatButtonColors("#F2BFCD"), { fill: "#F2BFCD", ink: "#161311" });
});

test("the embed carries lib/chat-widget.mjs verbatim, and configures one studio", () => {
  const html = readFileSync(new URL("../embed/chat-embed.html", import.meta.url), "utf8");
  assert.ok(html.includes(chatBlock()), "embed/chat-embed.html is stale: run node scripts/build-embed.mjs");
  assert.equal(refreshChat(html), html);
  const copy = configureChat(html, { url: "https://x.supabase.co", key: "sb_publishable_abc", slug: "reformcollective",
                                     contact: "studio@example.com", position: "left" });
  assert.ok(copy.includes('var SUPABASE_URL      = "https://x.supabase.co";'));
  assert.ok(copy.includes('var SUPABASE_ANON_KEY = "sb_publishable_abc";'));
  assert.ok(copy.includes('var STUDIO_SLUG       = "reformcollective";'));
  assert.ok(copy.includes('var CONTACT_EMAIL     = "studio@example.com";'));
  assert.ok(copy.includes('var POSITION          = "left";'));
  assert.ok(!/studiior\.com|Studiior/.test(copy.slice(copy.indexOf("<script>"))),
    "no Studiior branding inside the widget script");
  assert.ok(!/<script\s+src=/i.test(copy), "no third-party script");
});

test("the Settings copy of the embed is the embed", async () => {
  const html = readFileSync(new URL("../embed/chat-embed.html", import.meta.url), "utf8");
  const ts = readFileSync(new URL("../lib/chat-embed-html.ts", import.meta.url), "utf8");
  const { chatEmbedModule } = await import("../scripts/build-embed.mjs");
  assert.equal(ts, chatEmbedModule(html), "lib/chat-embed-html.ts is stale: run node scripts/build-embed.mjs");
});
