// Types for lib/ai.mjs (Decision 150).
import type Anthropic from "@anthropic-ai/sdk";
type Env = { ANTHROPIC_API_KEY?: string; INTEGRATIONS_ENCRYPTION_KEY?: string };
export type AiResult =
  | { ok: true; message: Anthropic.Message; model?: string }
  | { ok: false; error: string; status: number; detail?: string; resumesOn?: string | null };
export function callAi(o: { env: Env; request: object; timeoutMs?: number; fetch?: typeof fetch }): Promise<AiResult>;
export function listModels(o: { env: Env; fetch?: typeof fetch }): Promise<string[]>;
export function guessTokens(request: object): number;
export function meteredCall(o: {
  rpc: (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: unknown }>;
  env: Env; studioId: string; feature: string; request: object; fetch?: typeof fetch;
}): Promise<AiResult>;
export function aiRunResponse(req: Request, o: { env: Env; now: number; fetch?: typeof fetch; log: (line: string) => void }): Promise<Response>;
