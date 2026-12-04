// Decision 131: the automatic-renewal charge route, the Xendit request bodies
// (save session, checkout that saves, charge on a saved token) and the
// member and staff wording. Run: node --test test/auto-renew.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import ts from "typescript";
import { chargeResponse } from "../lib/auto-renew-charge.mjs";
import { deriveDispatchKey, signDispatch } from "../lib/push.mjs";
import {
  methodLabel, methodWord, renewsLine, failingLine, lastChargeLine, shortDate,
  SAVE_BOX_LABEL, REMOVE_CONFIRM, INVITE_LINE, NO_METHOD_LINE,
} from "../lib/auto-renew.mjs";

// lib/xendit.ts has no imports: transpile it once so node 20 can load it.
const src = readFileSync(new URL("../lib/xendit.ts", import.meta.url), "utf8");
const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText;
const dir = mkdtempSync(join(tmpdir(), "xendit-"));
writeFileSync(join(dir, "xendit.mjs"), js);
const X = await import(join(dir, "xendit.mjs"));

const MASTER = Buffer.alloc(32, 7).toString("base64");
const STUDIO = "c1310000-0000-0000-0000-000000000001";
const PID = "c1310000-0000-0000-0000-0000000aaa01";
const NOW = Date.parse("2026-12-04T04:00:00Z");

function signed(body, { studio = STUDIO, ts = Math.floor(NOW / 1000), key } = {}) {
  const raw = JSON.stringify(body);
  const k = key ?? deriveDispatchKey(MASTER, studio);
  return new Request("https://app.studiior.com/api/xendit/charge", {
    method: "POST", body: raw,
    headers: { "x-studiior-studio": studio, "x-studiior-timestamp": String(ts), "x-studiior-signature": signDispatch(k, String(ts), raw) },
  });
}
const batch = (items, extra = {}) => ({ studio_id: STUDIO, purpose: "charge", ciphertext: "v1.x", items, ...extra });
const item = { id: PID, token_id: "pt-1", channel: "CARDS", amount_cents: 450000, currency: "PHP", description: "Unlimited renewal" };

function deps(chargeImpl) {
  const calls = [];
  return {
    calls,
    opts: {
      env: { INTEGRATIONS_ENCRYPTION_KEY: MASTER }, now: NOW, log: () => {},
      decrypt: (c) => { if (c !== "v1.x") throw new Error("bad"); return "xnd_secret"; },
      charge: async (secret, input) => { calls.push({ secret, input }); return chargeImpl(input); },
    },
  };
}

test("a signed charge batch charges the saved token once and answers per purchase", async () => {
  const { calls, opts } = deps(() => ({ ok: true, data: { payment_request_id: "pr-1", status: "SUCCEEDED", latest_payment_id: "py-1" } }));
  const res = await chargeResponse(signed(batch([item])), opts);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.deepEqual(body.results, [{ id: PID, ok: true, status: "SUCCEEDED", payment_request_id: "pr-1", payment_id: "py-1", failure_code: null }]);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].secret, "xnd_secret");
  assert.equal(calls[0].input.referenceId, PID);
  assert.equal(calls[0].input.tokenId, "pt-1");
  assert.equal(calls[0].input.amountCents, 450000);
});

test("a declined charge answers FAILED with Xendit's code", async () => {
  const { opts } = deps(() => ({ ok: false, error: { status: 400, code: "CARD_DECLINED", message: "declined" } }));
  const body = await (await chargeResponse(signed(batch([item])), opts)).json();
  assert.equal(body.results[0].ok, false);
  assert.equal(body.results[0].status, "FAILED");
  assert.equal(body.results[0].failure_code, "CARD_DECLINED");
});

test("unsigned, wrongly signed, stale, another studio's, or a push batch: 401, nothing charged", async () => {
  const { calls, opts } = deps(() => ({ ok: true, data: { payment_request_id: "x", status: "SUCCEEDED" } }));
  const raw = JSON.stringify(batch([item]));
  const cases = [
    new Request("https://x/api/xendit/charge", { method: "POST", body: raw }),
    signed(batch([item]), { key: "00".repeat(32) }),
    signed(batch([item]), { ts: Math.floor(NOW / 1000) - 600 }),
    signed({ ...batch([item]), studio_id: "c1310000-0000-0000-0000-000000000002" }),
    signed({ studio_id: STUDIO, items: [item] }),                       // a push batch: no purpose
    signed(batch([item], { purpose: "push" })),
  ];
  for (const req of cases) assert.equal((await chargeResponse(req, opts)).status, 401);
  assert.equal(calls.length, 0);
});

test("a bad item or an unreadable key charges nothing", async () => {
  const { calls, opts } = deps(() => ({ ok: true, data: { payment_request_id: "x", status: "SUCCEEDED" } }));
  const bad = await (await chargeResponse(signed(batch([{ ...item, id: "not-a-uuid" }, { ...item, amount_cents: 0 }])), opts)).json();
  assert.deepEqual(bad.results.map((r) => r.ok), [false, false]);
  const nokey = await (await chargeResponse(signed(batch([item], { ciphertext: "v1.other" })), opts)).json();
  assert.equal(nokey.results[0].error, "key unreadable");
  assert.equal(calls.length, 0);
});

test("a save session charges nothing and offers only cards and Maya", () => {
  const b = X.buildSessionBody({ referenceId: PID, amountCents: 0, currency: "PHP", sessionType: "SAVE",
    successUrl: "https://s/ok", cancelUrl: "https://s/no" });
  assert.equal(b.session_type, "SAVE");
  assert.equal(b.amount, 0);
  assert.deepEqual(b.allowed_payment_channels, ["CARDS", "PAYMAYA"]);
  assert.equal(b.channel_properties.cards.card_on_file_type, "RECURRING");
  assert.ok(b.channel_properties.cards.recurring_configuration.recurring_expiry);
});

test("a checkout that saves forces the save; one that does not is unchanged", () => {
  const base = { referenceId: PID, amountCents: 450000, currency: "PHP", successUrl: "https://s/ok", cancelUrl: "https://s/no" };
  const saving = X.buildSessionBody({ ...base, saveMethod: true });
  assert.equal(saving.session_type, "PAY");
  assert.equal(saving.amount, 4500);
  assert.equal(saving.allow_save_payment_method, "FORCED");
  assert.equal(saving.channel_properties.cards.card_on_file_type, "RECURRING");
  const plain = X.buildSessionBody(base);
  assert.equal(plain.allow_save_payment_method, undefined);
  assert.equal(plain.channel_properties, undefined);
});

test("a renewal charge is a PAY request on the token, in pesos, keyed by our purchase", () => {
  const card = X.buildChargeBody({ referenceId: PID, tokenId: "pt-1", channel: "CARDS", amountCents: 450000, currency: "PHP" });
  assert.equal(card.reference_id, PID);
  assert.equal(card.type, "PAY");
  assert.equal(card.payment_token_id, "pt-1");
  assert.equal(card.request_amount, 4500);
  assert.equal(card.capture_method, "AUTOMATIC");
  assert.equal(card.channel_properties.card_on_file_type, "RECURRING");
  assert.equal(card.metadata.purchase_id, PID);
  const maya = X.buildChargeBody({ referenceId: PID, tokenId: "pt-2", channel: "PAYMAYA", amountCents: 450000, currency: "PHP" });
  assert.equal(maya.channel_properties, undefined);
});

test("a token shows brand and last four, never more", () => {
  assert.deepEqual(X.tokenDisplay({ payment_token_id: "t", channel_code: "CARDS",
    channel_properties: { card_details: { network: "VISA", masked_card_number: "411111XXXXXX4242" } } }),
    { channel: "CARDS", brand: "Visa", last4: "4242" });
  assert.deepEqual(X.tokenDisplay({ payment_token_id: "t", channel_code: "PAYMAYA" }), { channel: "PAYMAYA", brand: "Maya", last4: "" });
});

test("the member and staff wording", () => {
  assert.equal(SAVE_BOX_LABEL, "Save this method and renew automatically");
  assert.equal(REMOVE_CONFIRM, "Auto-renew will turn off. You'll renew by hand.");
  assert.equal(INVITE_LINE, "Switch on auto-renew so you never miss a class");
  assert.equal(NO_METHOD_LINE, "Add a payment method to renew automatically");
  assert.equal(methodLabel({ channel: "CARDS", brand: "Visa", last4: "4242" }), "Visa ending 4242");
  assert.equal(methodLabel({ channel: "PAYMAYA", brand: "Maya", last4: "4567" }), "Maya ending 4567");
  assert.equal(methodLabel({ channel: "CARDS", brand: null, last4: null }), "Card");
  assert.equal(methodWord({ channel: "PAYMAYA" }), "Maya account");
  assert.equal(methodWord({ channel: "CARDS" }), "card");
  assert.equal(shortDate("2026-12-25"), "25 Dec");
  assert.equal(renewsLine("2026-12-25", "₱4,500"), "Renews 25 Dec for ₱4,500");
  assert.equal(failingLine({ failing: true, next_try: "2026-12-27" }, { channel: "CARDS" }),
    "We could not charge your card. We'll try again 27 Dec. Update your payment method or pay now and your classes carry on.");
  assert.match(failingLine({ blocked: true }, null), /booking is paused/);
  assert.equal(failingLine({}, null), "");
  const tz = () => "25 Dec";
  const fmt = (c) => `₱${(c / 100).toLocaleString("en-US")}`;
  assert.equal(lastChargeLine({ last_charge_at: "x", last_charge_ok: true, last_amount_cents: 450000 }, tz, fmt), "Charged ₱4,500 on 25 Dec");
  assert.equal(lastChargeLine({ last_charge_at: "x", last_charge_ok: false, last_charge_note: "CARD_DECLINED", next_charge_on: "2026-12-30" }, tz, fmt),
    "Failed 25 Dec: card declined, next try 30 Dec");
  assert.equal(lastChargeLine(null, tz, fmt), "No automatic charge yet");
  for (const s of [SAVE_BOX_LABEL, REMOVE_CONFIRM, INVITE_LINE, NO_METHOD_LINE]) assert.ok(!s.includes("—"));
});
