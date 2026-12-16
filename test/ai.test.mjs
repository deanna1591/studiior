// Decision 150: the one AI helper, with a mocked AI. Nothing here reaches the network.
//   node --test test/ai.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { callAi, aiRunResponse, meteredCall, guessTokens } from "../lib/ai.mjs";
import { usageLine, capCents } from "../lib/ai-usage.mjs";
import { deriveDispatchKey, signDispatch } from "../lib/push.mjs";

const MASTER = Buffer.alloc(32, 7).toString("base64");
const STUDIO = "15000000-0000-0000-0073-000000000001";
const KEY = "test-key-never-real";
const env = { ANTHROPIC_API_KEY: KEY, INTEGRATIONS_ENCRYPTION_KEY: MASTER };
const NOW = 1_790_000_000_000;
const MESSAGE = {
  id: "msg_1", type: "message", role: "assistant", model: "claude-haiku-5-5", stop_reason: "end_turn", stop_sequence: null,
  content: [{ type: "thinking", thinking: "", signature: "s" }, { type: "text", text: '{"text":"Packs carried the month."}' }],
  usage: { input_tokens: 900, output_tokens: 260 },
};
const reply = (status, body) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const mock = (answer) => {
  const calls = [];
  const f = async (url, init) => {
    calls.push({ url: String(url), headers: Object.fromEntries(new Headers(init.headers)), body: init.body ? JSON.parse(init.body) : null });
    return answer(String(url), calls.length);
  };
  return { f, calls };
};
const ASK = { model: "claude-haiku-5-5", max_tokens: 4000, system: "Write one sentence.", messages: [{ role: "user", content: "{}" }], output_config: { effort: "medium" } };
const signed = (body, { ts = Math.floor(NOW / 1000), key } = {}) => {
  const raw = JSON.stringify({ studio_id: STUDIO, items: [], ...body });
  return new Request("https://app.example/api/ai/run", {
    method: "POST", body: raw,
    headers: { "x-studiior-studio": STUDIO, "x-studiior-timestamp": String(ts), "x-studiior-signature": signDispatch(key ?? deriveDispatchKey(MASTER, STUDIO), String(ts), raw) },
  });
};
const run = async (req, f, e = env) => {
  const lines = [];
  const res = await aiRunResponse(req, { env: e, now: NOW, fetch: f, log: (l) => lines.push(l) });
  return { status: res.status, text: await res.text(), lines };
};

test("a signed timed call answers with the AI's message as it came", async () => {
  const { f, calls } = mock(() => reply(200, MESSAGE));
  const r = await run(signed({ purpose: "narrative", request: ASK }), f);
  assert.equal(r.status, 200);
  const out = JSON.parse(r.text);
  assert.deepEqual([out.content[1].text, out.stop_reason, out.usage.output_tokens], [MESSAGE.content[1].text, "end_turn", 260]);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, "https://api.anthropic.com/v1/messages");
  assert.equal(calls[0].headers.authorization, `Bearer ${KEY}`);
  assert.deepEqual(calls[0].body, ASK, "the request is passed on unchanged");
});

test("the weekly review may carry its numbers as a tool result and the answer's shape; nothing else may", async () => {
  const REVIEW = { ...ASK, model: "claude-opus-5-5", output_config: { effort: "medium", format: { type: "json_schema", schema: {} } },
    tools: [{ name: "studio_numbers", description: "d", input_schema: { type: "object" } }], tool_choice: { type: "none" } };
  const one = mock(() => reply(200, MESSAGE)), two = mock(() => reply(200, MESSAGE));
  assert.equal((await run(signed({ purpose: "review", request: REVIEW }), one.f)).status, 200);
  assert.deepEqual(one.calls[0].body, REVIEW);
  await run(signed({ purpose: "narrative", request: REVIEW }), two.f);
  assert.deepEqual([two.calls[0].body.tools, two.calls[0].body.output_config], [undefined, { effort: "medium" }]);
});

test("unsigned, wrongly signed, stale or of another purpose: 401 and no call", async () => {
  const { f, calls } = mock(() => reply(200, MESSAGE));
  for (const req of [
    new Request("https://app.example/api/ai/run", { method: "POST", body: "{}" }),
    signed({ purpose: "narrative", request: ASK }, { key: "ab".repeat(32) }),
    signed({ purpose: "narrative", request: ASK }, { ts: Math.floor(NOW / 1000) - 3600 }),
    signed({ purpose: "creator_read", request: ASK }),
  ]) assert.equal((await run(req, f)).status, 401);
  assert.equal(calls.length, 0);
});

test("the key is never answered or logged, whatever goes wrong", async () => {
  const bad = [() => reply(401, { type: "error", error: { type: "authentication_error", message: `bad key ${KEY}` } }),
    () => reply(404, { type: "error", error: { type: "not_found_error", message: "model" } }), () => { throw new Error(`socket ${KEY}`); }];
  const codes = [];
  for (const a of bad) {
    const r = await run(signed({ purpose: "narrative", request: ASK }), mock(a).f);
    assert.equal(r.status, 502);
    assert.ok(!r.text.includes(KEY) && !r.lines.join().includes(KEY));
    codes.push(JSON.parse(r.text).error);
  }
  assert.deepEqual(codes, ["ai_401", "model_not_available", "no_answer"]);
  const none = await run(signed({ purpose: "narrative", request: ASK }), mock(() => reply(200, MESSAGE)).f, { INTEGRATIONS_ENCRYPTION_KEY: MASTER });
  assert.deepEqual([none.status, none.text], [503, '{"error":"not_configured"}']);
});

test("only the helper reads the key, and nothing else calls the AI", () => {
  const files = (d) => readdirSync(d).flatMap((n) => { const p = `${d}/${n}`; return statSync(p).isDirectory() ? files(p) : [p]; });
  const src = ["app", "components", "lib"].flatMap((d) => files(new URL(`../${d}`, import.meta.url).pathname)).filter((p) => /\.(ts|tsx|mjs|js)$/.test(p));
  const having = (re) => src.filter((p) => re.test(readFileSync(p, "utf8"))).map((p) => p.split("/studiior-dev/").pop());
  assert.deepEqual(having(/process\.env\.ANTHROPIC/), ["lib/ai-server.ts"]);
  assert.deepEqual(having(/api\.anthropic\.com|new Anthropic\(/), ["lib/ai.mjs"]);
  assert.deepEqual(having(/["']claude-(opus|sonnet|haiku|fable)-/), [], "the model of each feature lives in ai_features");
  const client = src.filter((p) => /^["']use client["']/.test(readFileSync(p, "utf8")));
  assert.equal(client.filter((p) => /@\/lib\/ai("|'|-server)/.test(readFileSync(p, "utf8"))).length, 0, "no browser code loads the helper");
});

test("a screen call: cap first, then the call, then the log", async () => {
  const steps = [];
  const rpc = async (fn, args) => {
    steps.push([fn, args]);
    return { data: fn === "ai_call_begin" ? { ok: true, id: "g1", model: "claude-sonnet-5-5", max_tokens: 4000, effort: "low", timeout_ms: 25000 } : null, error: null };
  };
  const { f, calls } = mock(() => reply(200, MESSAGE));
  const r = await meteredCall({ rpc, env, studioId: STUDIO, feature: "retention_draft", request: { system: "s", messages: [{ role: "user", content: "hi" }] }, fetch: f });
  assert.ok(r.ok);
  assert.deepEqual([calls[0].body.model, calls[0].body.max_tokens, calls[0].body.output_config], ["claude-sonnet-5-5", 4000, { effort: "low" }]);
  assert.deepEqual(steps.map((s) => s[0]), ["ai_call_begin", "ai_call_finish"]);
  assert.deepEqual(steps[1][1], { p_id: "g1", p_ok: true, p_input: 900, p_output: 260, p_error: null });
});

test("past the cap there is no call, and a failure is logged", async () => {
  const { f, calls } = mock(() => reply(500, { type: "error", error: { type: "api_error", message: "x" } }));
  const capped = await meteredCall({ rpc: async () => ({ data: { ok: false, reason: "ai_cap", resumes_on: "2027-01-01" }, error: null }), env, studioId: STUDIO, feature: "post_edit", request: { messages: [] }, fetch: f });
  assert.deepEqual([capped.error, capped.resumesOn, calls.length], ["ai_cap", "2027-01-01", 0]);
  let last;
  const r = await meteredCall({ rpc: async (fn, a) => { last = a; return { data: { ok: true, id: "g2", model: "claude-sonnet-5-5", max_tokens: 10 }, error: null }; }, env, studioId: STUDIO, feature: "post_edit", request: { messages: [] }, fetch: f });
  assert.deepEqual([r.error, last.p_ok, last.p_error, last.p_input], ["ai_500", false, "ai_500", null]);
  assert.equal(calls.length, 2, "tried again once");
});

test("a slow AI is a timeout, not a hang", async () => {
  const f = (_u, init) => new Promise((_, no) => init.signal.addEventListener("abort", () => no(init.signal.reason ?? new Error("aborted"))));
  const keep = setTimeout(() => {}, 5000);
  const r = await callAi({ env, request: ASK, timeoutMs: 30, fetch: f });
  clearTimeout(keep);
  assert.equal(r.error, "timeout");
});

test("the check also lists the models the key may use", async () => {
  const { f } = mock((url) => url.includes("/v1/models")
    ? reply(200, { data: [{ id: "claude-opus-5-5", type: "model" }, { id: "claude-haiku-5-5", type: "model" }], has_more: false, first_id: null, last_id: null }) : reply(200, MESSAGE));
  const r = await run(signed({ purpose: "check", request: ASK }), f);
  assert.deepEqual(JSON.parse(r.text).models, ["claude-opus-5-5", "claude-haiku-5-5"]);
});

test("the guess is never under a real count", () => {
  assert.ok(guessTokens({ system: "a".repeat(1000), messages: [{ role: "user", content: "b".repeat(1000) }] }) >= 1200);
  assert.ok(guessTokens({ messages: [{ role: "user", content: [{ type: "image" }, { type: "document" }, { type: "text", text: "x" }] }] }) >= 35_000);
});

test("the line and its notes", () => {
  const u = { cap_cents: 2000, spent_micros: 1_234_567, calls: 41, month: "2026-12-01", resumes_on: "2027-01-01", paused: false, can_change: true };
  assert.deepEqual(usageLine(u), { text: "AI this month: $1.23 of $20.00 (41 calls)", note: null, paused: false });
  assert.equal(usageLine({ ...u, spent_micros: 0, calls: 0 }).text, "AI this month: $0.00 of $20.00 (0 calls)");
  assert.equal(usageLine({ ...u, spent_micros: 90, calls: 1 }).text, "AI this month: under $0.01 of $20.00 (1 call)");
  assert.equal(usageLine({ ...u, spent_micros: 16_000_000 }).note, "Over 80% of the cap is used.");
  assert.match(usageLine({ ...u, paused: true }).note, /^The cap is reached, so the app shows its own wording until 1 January\./);
  assert.match(usageLine({ ...u, cap_cents: 0, paused: true }).note, /^AI is turned off/);
  assert.equal(usageLine(null), null);
});

test("the cap a person types", () => {
  assert.deepEqual(["20", "$12.50", "0", "100", "100.01", "-1", "", "abc", "1.234"].map(capCents), [2000, 1250, 0, 10000, null, null, null, null, null]);
});
