// Small helpers shared by the handlers.

import { createRemoteJWKSet, type JWTVerifyGetKey } from "jose";

/** What the handlers need from outside – replaced by local keys / fakes in the tests. */
export interface Deps {
  appleKeys: JWTVerifyGetKey;
  googleKeys: JWTVerifyGetKey;
  fetch: typeof fetch;
  now: () => number;
}

export const liveDeps: Deps = {
  // jose caches the fetched key sets (a cache, not request state)
  appleKeys: createRemoteJWKSet(new URL("https://appleid.apple.com/auth/keys")),
  googleKeys: createRemoteJWKSet(new URL("https://www.googleapis.com/oauth2/v3/certs")),
  fetch: (input, init) => fetch(input, init),
  now: () => Date.now(),
};

export const DAY = 86_400_000;

export class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
  ) {
    super(code);
  }
}

export function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

/** Reads a JSON object body of at most `max` bytes (streamed, so a huge body is never buffered). */
export async function readJSON(request: Request, max: number): Promise<Record<string, unknown>> {
  const declared = Number(request.headers.get("Content-Length") ?? "0");
  if (declared > max) throw new HttpError(413, "too_large");
  if (!request.body) throw new HttpError(400, "invalid_json");
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) {
      await reader.cancel();
      throw new HttpError(413, "too_large");
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const c of chunks) {
    bytes.set(c, offset);
    offset += c.byteLength;
  }
  try {
    const value: unknown = JSON.parse(new TextDecoder().decode(bytes));
    if (typeof value !== "object" || value === null || Array.isArray(value)) throw new Error("not an object");
    return value as Record<string, unknown>;
  } catch {
    throw new HttpError(400, "invalid_json");
  }
}

export function str(v: unknown, max: number): string {
  if (typeof v !== "string" || v.length === 0 || v.length > max) throw new HttpError(400, "invalid_request");
  return v;
}

export function int(v: unknown): number {
  if (typeof v !== "number" || !Number.isSafeInteger(v) || v < 0) throw new HttpError(400, "invalid_request");
  return v;
}

/** comma separated config value → list */
export function list(v: string): string[] {
  return String(v)
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
}

export async function limit(limiter: RateLimit | undefined, key: string): Promise<void> {
  if (!limiter) return;
  const { success } = await limiter.limit({ key });
  if (!success) throw new HttpError(429, "too_many_requests");
}

export function clientIP(request: Request): string {
  return request.headers.get("CF-Connecting-IP") ?? "unknown";
}

export async function sha256hex(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function base64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function logError(message: string, e: unknown): void {
  console.error(JSON.stringify({ message, error: e instanceof Error ? e.message : String(e) }));
}

/** Languages of the app – e-mails are sent in the one the app asks for. */
export type Lang = "cs" | "sk" | "pl";

export function lang(v: unknown): Lang {
  return v === "sk" || v === "pl" ? v : "cs";
}
