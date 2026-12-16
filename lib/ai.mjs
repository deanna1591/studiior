// Decision 150: every AI call in the app goes through here. Pure, so a node test
// drives it with a real Request and a mocked AI. No Next imports.
//
// The key comes from the server's environment, handed in by lib/ai-server.ts.
// It is never logged, answered or stored. Prompts and replies are not logged
// either: the usage log holds the feature, the model, the tokens and the cost.

import Anthropic from "@anthropic-ai/sdk";
import { verifyDispatch } from "./push.mjs";

const json = (status, obj) =>
  new Response(JSON.stringify(obj), {
    status, headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

const client = (key, fetch) =>
  // authToken null and a fixed address: nothing else in the environment is read.
  new Anthropic({ apiKey: key, authToken: null, baseURL: "https://api.anthropic.com", maxRetries: 1, logLevel: "off", ...(fetch ? { fetch } : {}) });

/** One call. { ok, message } or { ok: false, error, status, detail }. Never throws. */
export async function callAi({ env, request, timeoutMs = 45_000, fetch }) {
  const key = env?.ANTHROPIC_API_KEY;
  if (!key) return { ok: false, error: "not_configured", status: 503 };
  try {
    const message = await client(key, fetch).messages.create(request, {
      timeout: timeoutMs, signal: AbortSignal.timeout(timeoutMs),
    });
    return { ok: true, message };
  } catch (e) {
    const status = typeof e?.status === "number" ? e.status : 0;
    if (!status) {
      const late = /abort|timeout/i.test(`${e?.name ?? ""} ${e?.constructor?.name ?? ""} ${e?.message ?? ""}`);
      return { ok: false, error: late ? "timeout" : "no_answer", status: 0 };
    }
    const type = e?.error?.error?.type;
    return {
      ok: false, status,
      error: type === "not_found_error" ? "model_not_available" : `ai_${status}`,
      // Anthropic's own words about a bad request, for telling a photo from a typo. Never logged.
      detail: String(e?.error?.error?.message ?? "").slice(0, 300),
    };
  }
}

/** The models this key may use, names only. */
export async function listModels({ env, fetch }) {
  const key = env?.ANTHROPIC_API_KEY;
  if (!key) return [];
  const out = [];
  try {
    for await (const m of client(key, fetch).models.list({ limit: 100 }, { timeout: 15_000 })) out.push(m.id);
  } catch { /* the check says which ones it could read */ }
  return out;
}

/** A safe upper guess of the tokens going in: two characters a token, and a flat amount a picture or PDF. */
export function guessTokens(request) {
  let n = 200 + Math.ceil(String(request.system ?? "").length / 2);
  for (const m of request.messages ?? []) {
    for (const part of Array.isArray(m.content) ? m.content : [{ type: "text", text: String(m.content ?? "") }]) {
      n += part.type === "image" ? 5_000 : part.type === "document" ? 30_000 : Math.ceil(String(part.text ?? "").length / 2);
    }
  }
  return n;
}

const tokensIn = (u) => (u?.input_tokens ?? 0) + (u?.cache_read_input_tokens ?? 0) + (u?.cache_creation_input_tokens ?? 0);

/**
 * A call somebody asked for on a screen: cap checked first, then the call, then
 * the log. `rpc` is the signed-in person's own database session, so the guards
 * in ai_call_begin decide who may. Past the cap there is no call.
 */
export async function meteredCall({ rpc, env, studioId, feature, request, fetch }) {
  if (!env?.ANTHROPIC_API_KEY) return { ok: false, error: "not_configured", status: 503 };
  const { data: gate, error } = await rpc("ai_call_begin", {
    p_studio_id: studioId, p_feature: feature, p_input_tokens: guessTokens(request),
  });
  if (error || !gate) return { ok: false, error: "not_started", status: 0 };
  if (!gate.ok) return { ok: false, error: "ai_cap", status: 0, resumesOn: gate.resumes_on ?? null };
  const r = await callAi({
    env, fetch, timeoutMs: gate.timeout_ms,
    request: {
      ...request, model: gate.model, max_tokens: gate.max_tokens,
      ...(gate.effort || request.output_config ? { output_config: { ...request.output_config, ...(gate.effort ? { effort: gate.effort } : {}) } } : {}),
    },
  });
  const usage = r.ok ? r.message.usage : null;
  await rpc("ai_call_finish", {
    p_id: gate.id, p_ok: r.ok,
    p_input: usage ? tokensIn(usage) : null, p_output: usage ? usage.output_tokens : null,
    p_error: r.ok ? null : r.error,
  });
  return r.ok ? { ...r, model: gate.model } : r;
}

/**
 * /api/ai/run. The database's timed calls, signed with the studio's Decision 128
 * dispatch key and marked purpose "narrative", "review" or "check". A review
 * (Decision 149) may also carry a tool, its result and the shape of the answer. Answers with the AI's
 * message as it came, which is what the database's reader expects, or
 * { error } with a 502. Writes nothing to the database.
 */
export async function aiRunResponse(req, { env, now, fetch, log }) {
  const raw = await req.text();
  const v = verifyDispatch({ headers: req.headers, raw, now, masterB64: env.INTEGRATIONS_ENCRYPTION_KEY });
  if (!v.ok || !["narrative", "review", "check"].includes(v.body.purpose)) return json(401, { error: "not_signed" });
  const { purpose, request, timeout_ms: t } = v.body;
  if (!request?.model || !Number.isInteger(request.max_tokens) || !Array.isArray(request.messages)) {
    return json(400, { error: "bad_request" });
  }
  const review = purpose === "review";
  const oc = request.output_config ?? {};
  const shape = { ...(oc.effort ? { effort: oc.effort } : {}), ...(review && oc.format ? { format: oc.format } : {}) };
  const r = await callAi({
    env, fetch, timeoutMs: Math.min(Number(t) || 50_000, review ? 55_000 : 50_000),
    request: {
      model: request.model, max_tokens: request.max_tokens, messages: request.messages,
      ...(request.system ? { system: request.system } : {}),
      ...(Object.keys(shape).length ? { output_config: shape } : {}),
      ...(review && Array.isArray(request.tools) ? { tools: request.tools, tool_choice: { type: "none" } } : {}),
    },
  });
  if (!r.ok) {
    log(`[ai/run] ${purpose} failed: ${r.error}`);
    return json(r.error === "not_configured" ? 503 : 502, { error: r.error });
  }
  return json(200, purpose === "check" ? { ...r.message, models: await listModels({ env, fetch }) } : r.message);
}
