// Decision 128: push notifications, the Node half.
//
//   1. The dispatch signature matches the SQL push_sign byte for byte.
//   2. The route refuses an unsigned, wrongly signed, stale or other-studio
//      call with 401 and reaches no provider.
//   3. A signed call sends through mocked APNs and FCM; a dead-token answer is
//      reported dead (the database then revokes it); missing credentials say
//      "not configured".
//   4. Every push type opens the right member screen in the app.
//
// Providers are mocked completely; no network.

import { test } from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";
import { readFileSync, existsSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  deriveDispatchKey, signDispatch, verifyDispatch, pushContent, pushBody, sendItems,
  apnsDead, fcmDead, PUSH_TEMPLATES,
} from "../lib/push.mjs";
import { dispatchResponse } from "../lib/push-dispatch.mjs";
import { resolveDeepLink, memberOrigin } from "../native/lib/shell.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const read = (p) => readFileSync(join(root, p), "utf8");
const studio = JSON.parse(read("native/studio.json"));
const origin = memberOrigin(studio);

const MASTER = Buffer.alloc(32, 7).toString("base64");
const STUDIO = "12800000-0000-4000-8000-000000000001";
const OTHER = "12800000-0000-4000-8000-000000000002";
const NOW = 1764720000 * 1000;
const OCC = "0e908fb4-f3ec-4ca4-bd57-3f425129d842";

// ------------------------------------------------------------ 1. signature

test("push_sign vector: Node and SQL agree (test/push_test.sql pins the same hex)", () => {
  assert.equal(signDispatch("ab".repeat(32), 1764720000, '{"a": 1, "b": "é"}'),
    "511c7fa62d39953588e3994d7ef09a5416ada333aa203bfd508e8c4a9ab4ebe9");
});

test("the dispatch key is per studio and refuses a key that is not 32 bytes", () => {
  const a = deriveDispatchKey(MASTER, STUDIO);
  assert.match(a, /^[0-9a-f]{64}$/);
  assert.notEqual(a, deriveDispatchKey(MASTER, OTHER));
  assert.equal(a, deriveDispatchKey(MASTER, STUDIO.toUpperCase()));
  assert.throws(() => deriveDispatchKey("", STUDIO));
  assert.throws(() => deriveDispatchKey(Buffer.alloc(16).toString("base64"), STUDIO));
});

// --------------------------------------------------------------- 2. the route

function mockTransport(answers = {}) {
  const calls = { apns: [], oauth: 0, fcm: [] };
  return {
    calls,
    apns: async (token, headers, body) => { calls.apns.push({ token, headers, body }); return answers.apns?.(token) ?? { status: 200 }; },
    oauth: async () => { calls.oauth++; if (answers.oauthFail) throw new Error("no"); return "access"; },
    fcm: async (url, headers, body) => { calls.fcm.push({ url, headers, body }); return answers.fcm?.(JSON.parse(body).message.token) ?? { status: 200, body: { name: "x" } }; },
  };
}

const { privateKey: ecKey } = crypto.generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const { privateKey: rsaKey } = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
const ENV = {
  INTEGRATIONS_ENCRYPTION_KEY: MASTER,
  APNS_KEY_P8: ecKey.export({ type: "pkcs8", format: "pem" }),
  APNS_KEY_ID: "KEYID12345",
  APNS_TEAM_ID: "4K92SXJUZT",
  FCM_SERVICE_ACCOUNT_JSON: JSON.stringify({
    project_id: "studiior-test", client_email: "push@studiior-test.iam.gserviceaccount.com",
    private_key: rsaKey.export({ type: "pkcs8", format: "pem" }),
  }),
};

function body(items, studioId = STUDIO) {
  return JSON.stringify({ studio_id: studioId, origin, bundle_id: studio.appId, items });
}
function signedRequest(raw, { studioId = STUDIO, ts = NOW / 1000, keyStudio = studioId, sig } = {}) {
  const key = deriveDispatchKey(MASTER, keyStudio);
  return new Request("https://app.studiior.com/api/push/dispatch", {
    method: "POST", body: raw,
    headers: {
      "content-type": "application/json",
      "x-studiior-studio": studioId,
      "x-studiior-timestamp": String(ts),
      "x-studiior-signature": sig ?? signDispatch(key, ts, raw),
    },
  });
}
const ITEMS = [
  { id: "d1", platform: "ios", token: "apns-good", template: "booking_confirmed",
    subject: "You're booked — Reformer Flow", links: { manage_link: `${origin}/class/${OCC}` }, collapse: "c1" },
  { id: "d2", platform: "android", token: "fcm-good", template: "plan_purchased",
    subject: "Payment received for 10 Class Pack", links: {}, collapse: "c2" },
];

async function run(req, transport, env = ENV) {
  const logs = [];
  const res = await dispatchResponse(req, { env, transport, now: NOW, log: (l) => logs.push(l) });
  return { res, json: await res.json(), logs };
}

test("the route refuses every unauthenticated call with 401 and sends nothing", async () => {
  const raw = body(ITEMS);
  const cases = [
    ["unsigned", new Request("https://x/api/push/dispatch", { method: "POST", body: raw })],
    ["wrong signature", signedRequest(raw, { sig: "0".repeat(64) })],
    ["stale", signedRequest(raw, { ts: NOW / 1000 - 600 })],
    ["another studio's key", signedRequest(raw, { keyStudio: OTHER })],
    ["body for another studio", signedRequest(body(ITEMS, OTHER))],
    ["tampered body", (() => { const r = signedRequest(raw); return new Request(r.url, { method: "POST", headers: r.headers, body: raw.replace("good", "evil") }); })()],
  ];
  for (const [label, req] of cases) {
    const t = mockTransport();
    const { res, json, logs } = await run(req, t);
    assert.equal(res.status, 401, label);
    assert.deepEqual(json, { error: "unauthorised" }, label);
    assert.equal(t.calls.apns.length + t.calls.fcm.length + t.calls.oauth, 0, `${label}: no provider called`);
    assert.match(logs[0], /^push dispatch 401: /, label);
    assert.ok(!logs[0].includes(MASTER), `${label}: no secret logged`);
  }
  // No master key in the env at all is a refusal too.
  const { res } = await run(signedRequest(raw), mockTransport(), { ...ENV, INTEGRATIONS_ENCRYPTION_KEY: undefined });
  assert.equal(res.status, 401);
});

test("a signed call sends to APNs and FCM and answers one result per device", async () => {
  const t = mockTransport();
  const { res, json } = await run(signedRequest(body(ITEMS)), t);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("cache-control"), "no-store");
  assert.deepEqual(json.results, [{ id: "d1", ok: true }, { id: "d2", ok: true }]);

  const a = t.calls.apns[0];
  assert.equal(a.token, "apns-good");
  assert.equal(a.headers["apns-topic"], studio.appId);
  assert.equal(a.headers["apns-push-type"], "alert");
  assert.match(a.headers.authorization, /^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
  const ap = JSON.parse(a.body);
  assert.deepEqual(ap.aps.alert, { title: "You're booked", body: "You're booked: Reformer Flow" });
  assert.equal(ap.url, `${origin}/class/${OCC}`);

  assert.equal(t.calls.oauth, 1);
  const f = JSON.parse(t.calls.fcm[0].body).message;
  assert.match(t.calls.fcm[0].url, /projects\/studiior-test\/messages:send$/);
  assert.equal(f.token, "fcm-good");
  assert.equal(f.notification.title, "Payment received");
  assert.equal(f.data.url, `${origin}/account`);
  assert.equal(f.android.collapse_key, "c2");
});

test("a provider's dead-token answer is reported dead; other errors are not", async () => {
  const t = mockTransport({
    apns: (tok) => tok === "apns-gone" ? { status: 410, reason: "Unregistered" }
      : tok === "apns-bad" ? { status: 400, reason: "BadDeviceToken" }
      : { status: 429, reason: "TooManyRequests" },
    fcm: (tok) => tok === "fcm-gone"
      ? { status: 404, body: { error: { status: "NOT_FOUND", details: [{ errorCode: "UNREGISTERED" }] } } }
      : { status: 503, body: { error: { status: "UNAVAILABLE" } } },
  });
  const items = [
    { ...ITEMS[0], id: "a", token: "apns-gone" },
    { ...ITEMS[0], id: "b", token: "apns-bad" },
    { ...ITEMS[0], id: "c", token: "apns-busy" },
    { ...ITEMS[1], id: "d", token: "fcm-gone" },
    { ...ITEMS[1], id: "e", token: "fcm-down" },
  ];
  const { json } = await run(signedRequest(body(items)), t);
  const by = Object.fromEntries(json.results.map((r) => [r.id, r]));
  assert.equal(by.a.dead, true); assert.equal(by.a.reason, "APNs 410 Unregistered");
  assert.equal(by.b.dead, true);
  assert.equal(by.c.dead, false); assert.equal(by.c.ok, false);
  assert.equal(by.d.dead, true); assert.equal(by.d.reason, "FCM 404 UNREGISTERED");
  assert.equal(by.e.dead, false);
  assert.equal(apnsDead(400, "PayloadTooLarge"), false);
  assert.equal(fcmDead(400, { error: { status: "INVALID_ARGUMENT" } }), false);
});

test("missing provider credentials answer not configured, and send nothing", async () => {
  const t = mockTransport();
  const { json } = await run(signedRequest(body(ITEMS)), t,
    { INTEGRATIONS_ENCRYPTION_KEY: MASTER });
  assert.deepEqual(json.results, [
    { id: "d1", ok: false, reason: "not configured" },
    { id: "d2", ok: false, reason: "not configured" },
  ]);
  assert.equal(t.calls.apns.length + t.calls.fcm.length + t.calls.oauth, 0);
});

test("FCM auth failing fails the Android items once, without retrying per item", async () => {
  const t = mockTransport({ oauthFail: true });
  const items = [{ ...ITEMS[1], id: "x" }, { ...ITEMS[1], id: "y" }];
  const { json } = await run(signedRequest(body(items)), t);
  assert.ok(json.results.every((r) => !r.ok && r.reason === "FCM auth failed"));
  assert.ok(t.calls.oauth >= 1 && t.calls.fcm.length === 0);
});

// --------------------------------------------------------- 4. deep links

// The member screen a path lands on (the same walk as test/native-shell).
function routeFor(path) {
  const p = path.split("?")[0].replace(/\/$/, "") || "/";
  if (p === "/") return "app/member/page.tsx";
  let dir = "app/member";
  for (const s of p.split("/").filter(Boolean)) {
    if (existsSync(join(root, dir, s))) { dir = join(dir, s); continue; }
    const dyn = ["[id]", "[token]", "[slug]", "[plan]"].find((d) => existsSync(join(root, dir, d)));
    if (!dyn) return null;
    dir = join(dir, dyn);
  }
  for (const f of ["page.tsx", "route.ts"]) if (existsSync(join(root, dir, f))) return join(dir, f);
  return null;
}

const CLASS = { manage_link: `${origin}/class/${OCC}`, occurrence_id: OCC };
const MEMBER_LINKS = {
  booking_confirmed: [CLASS, "app/member/class/[id]/page.tsx"],
  flex_booking_pending: [CLASS, "app/member/class/[id]/page.tsx"],
  flex_booking_confirmed: [CLASS, "app/member/class/[id]/page.tsx"],
  free_booking_confirmed: [CLASS, "app/member/class/[id]/page.tsx"],
  waitlist_offer: [CLASS, "app/member/class/[id]/page.tsx"],
  class_reminder: [CLASS, "app/member/class/[id]/page.tsx"],
  class_cancelled: [CLASS, "app/member/book/page.tsx"],
  // Decision 42 (c): a changed class type opens the class.
  class_type_changed: [{ ...CLASS, push_body: "Your 7:00 AM class on Tuesday 8 December is now Reformer Burn." }, "app/member/class/[id]/page.tsx"],
  flex_booking_not_confirmed: [CLASS, "app/member/book/page.tsx"],
  join_released: [CLASS, "app/member/book/page.tsx"],
  credit_expiry: [{ plan_name: "10 Class Pack" }, "app/member/account/page.tsx"],
  membership_expiring: [{ plan_name: "Monthly" }, "app/member/account/page.tsx"],
  plan_purchased: [{ plan_name: "Monthly" }, "app/member/account/page.tsx"],
  auto_renew_reminder: [{}, "app/member/account/plan/page.tsx"],
  auto_renew_ended: [{}, "app/member/account/plan/page.tsx"],
  auto_renew_failed: [{}, "app/member/account/pay/page.tsx"],
  auto_renew_invite: [{}, "app/member/account/pay/page.tsx"],
  product_order_paid: [{}, "app/member/account/page.tsx"],
  push_test: [{}, "app/member/page.tsx"],
  instructor_late_flex_on: [{ occurrence_id: OCC }, "app/member/instructor/schedule/page.tsx"],
  instructor_late_flex_off: [{ occurrence_id: OCC }, "app/member/instructor/schedule/page.tsx"],
  instructor_late_flex_back_on: [{ occurrence_id: OCC }, "app/member/instructor/schedule/page.tsx"],
  // Decision 134 (a): the creator notices open the creator page.
  creator_session_pending: [{ occurrence_id: OCC, push_body: "You're booked for 10:00 AM on Sunday 6 December." }, "app/member/creator/page.tsx"],
  creator_session_not_running: [{ occurrence_id: OCC }, "app/member/creator/page.tsx"],
  // Decision 134 (b): deliverables, reminders and receipts open it too.
  creator_post_reminder: [{ push_body: "Your post is due today." }, "app/member/creator/page.tsx"],
  creator_insights_reminder: [{ push_body: "Your insights are due on Saturday 19 December." }, "app/member/creator/page.tsx"],
  creator_post_received: [{ push_body: "Thank you, we have your post." }, "app/member/creator/page.tsx"],
  creator_insights_received: [{ push_body: "Thank you, we have your insights." }, "app/member/creator/page.tsx"],
  creator_post_in: [{ push_body: "Thank you, we have your post. That is everything we need from you." }, "app/member/creator/page.tsx"],
  creator_deliverable_added: [{ push_body: "We've added your post for you. Thank you!" }, "app/member/creator/page.tsx"],
  creator_fix_requested: [{ push_body: "The studio asked for a small fix to your post." }, "app/member/creator/page.tsx"],
  // Decision 134 (m): the optional push of a staff-written creator email.
  creator_message: [{ push_body: "January sessions are open" }, "app/member/creator/page.tsx"],
  // Decision 134 (c): winners, staying in the running, a withdrawn prize.
  creator_winner: [{ push_body: "You're one of our December creators! Your prize is ready to book." }, "app/member/creator/page.tsx"],
  creator_not_selected: [{ push_body: "Thank you for December. You're still in the running for January." }, "app/member/creator/page.tsx"],
  creator_prize_withdrawn: [{ push_body: "A note from the studio about your December creator prize." }, "app/member/creator/page.tsx"],
  // Decision 134 (j): the creator reminder and confirmation open it too.
  creator_session_reminder: [{ occurrence_id: OCC, push_body: "Your creator session is tomorrow at 9:00 AM." }, "app/member/creator/page.tsx"],
  creator_session_confirmed: [{ occurrence_id: OCC, push_body: "Your creator session at 9:00 AM on Tuesday 8 December is going ahead." }, "app/member/creator/page.tsx"],  // Decision 140: the availability reminder opens the coach's form.
  availability_due: [{ push_body: "Please send your January availability by 20 December." }, "app/member/instructor/availability/page.tsx"],
  // Decision 142: the first class offer and its reminder open My plan.
  first_class_offer: [{ push_body: "Thank you for your first class! 15% off the Intro Offer, class packs and memberships until Thursday 17 Dec at 12:00." }, "app/member/account/plan/page.tsx"],
  first_class_offer_reminder: [{ push_body: "Your first class offer ends Thursday 17 Dec at 12:00." }, "app/member/account/plan/page.tsx"],
};

test("a creator push body is its own sentence; others keep the subject", () => {
  const s = "You're booked for 10:00 AM on Sunday 6 December. We're waiting for a few more creators to join and will confirm by 8:00 PM on Saturday 5 December.";
  const own = pushContent({ template: "creator_session_pending", subject: "You're booked for 10:00 AM on Sunday 6 December", links: { push_body: s } }, origin);
  assert.equal(own.body, s);
  assert.equal(own.title, "You're booked");
  assert.equal(own.url, `${origin}/creator`);
  const not = pushContent({ template: "creator_session_not_running", subject: "x", links: { push_body: "Not enough creators joined 10:00 AM on Sunday 6 December, so it will not run this time. Your free class is still yours, so pick another session." } }, origin);
  assert.equal(not.title, "Session not running");
  assert.match(not.body, /^Not enough creators joined/);
  assert.equal(not.url, `${origin}/creator`);
  const plain = pushContent({ template: "flex_booking_pending", subject: "You're booked for Reformer — we'll confirm by Fri 8 PM", links: {} }, origin);
  assert.equal(plain.body, "You're booked for Reformer: we'll confirm by Fri 8 PM");
});

test("every member push type opens its screen inside the app", () => {
  for (const t of PUSH_TEMPLATES.filter((k) => !k.endsWith("_to_studio"))) {
    assert.ok(MEMBER_LINKS[t], `${t} has a deep-link case`);
  }
  for (const [t, [links, screen]] of Object.entries(MEMBER_LINKS)) {
    const { url, title } = pushContent({ template: t, subject: "x", links }, origin);
    const inApp = resolveDeepLink(url, studio);
    assert.equal(inApp, url, `${t}: the shell takes ${url} in`);
    assert.equal(routeFor(new URL(inApp).pathname), screen, t);
    assert.ok(title && title !== "Update", t);
  }
});

test("class pushes fall back to /class/<id>, then /book; a foreign manage link is ignored", () => {
  const u = (links) => pushContent({ template: "class_reminder", subject: "", links }, origin).url;
  assert.equal(u({ occurrence_id: OCC }), `${origin}/class/${OCC}`);
  assert.equal(u({}), `${origin}/book`);
  assert.equal(u({ manage_link: "https://evil.example/class/x" }), `${origin}/book`);
  assert.equal(u({ manage_link: `http://${new URL(origin).host}/class/${OCC}` }), `${origin}/book`);
});

test("staff message pushes open the https reply link (in the browser, not the member app)", () => {
  for (const t of ["message_to_studio", "website_message_to_studio"]) {
    const { url } = pushContent({ template: t, subject: "", links: { reply_url: "https://app.studiior.com/messages/abc" } }, origin);
    assert.equal(url, "https://app.studiior.com/messages/abc");
    assert.equal(resolveDeepLink(url, studio), null, `${t} is not taken into the member app`);
    assert.equal(pushContent({ template: t, subject: "", links: { reply_url: "javascript:alert(1)" } }, origin).url, `${origin}/`);
  }
});

test("push bodies: a spaced em dash becomes a colon, an empty subject falls back to the title", () => {
  assert.equal(pushBody("Class cancelled — Reformer Flow, Tue 7:00"), "Class cancelled: Reformer Flow, Tue 7:00");
  assert.equal(pushBody("A—B"), "A, B");
  assert.equal(pushContent({ template: "waitlist_offer", subject: null, links: {} }, origin).body, "A place has opened");
});
