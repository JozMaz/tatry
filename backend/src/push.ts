// Apple Push Notification service. The provider token is an ES256 JWT signed with the APNs key
// (Apple Developer → Keys); APNs wants HTTP/2, which the deployed Worker gets from Cloudflare's
// proxy (not in `wrangler dev`).

import { importPKCS8, SignJWT } from "jose";
import { logError, type Deps } from "./util";

export interface Message {
  title: string;
  body: string;
  /** what the app opens when the notification is tapped */
  kind: "avalanche" | "closures" | "test";
  /** a newer message with the same id replaces the older one on the phone */
  collapseId?: string;
}

export interface Device {
  token: string;
  environment: string;
}

// a cache, not request state: Apple wants the same token reused for up to an hour
let cached: { jwt: string; at: number; keyId: string } | null = null;

async function providerToken(env: Env, deps: Deps, fresh = false): Promise<string> {
  const now = deps.now();
  if (!fresh && cached && cached.keyId === env.APNS_KEY_ID && now - cached.at < 45 * 60_000) return cached.jwt;
  const key = await importPKCS8(env.APNS_PRIVATE_KEY.replace(/\\n/g, "\n"), "ES256");
  const jwt = await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: env.APNS_KEY_ID })
    .setIssuer(env.APPLE_TEAM_ID)
    .setIssuedAt(Math.floor(now / 1000))
    .sign(key);
  cached = { jwt, at: now, keyId: env.APNS_KEY_ID };
  return jwt;
}

export function pushConfigured(env: Env): boolean {
  return Boolean(env.APNS_KEY_ID && env.APNS_PRIVATE_KEY);
}

/** "sent" | "gone" (the token is no longer valid – forget the device) | "failed" */
export async function sendPush(device: Device, m: Message, env: Env, deps: Deps): Promise<"sent" | "gone" | "failed"> {
  const host = device.environment === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com";
  const body = JSON.stringify({
    aps: { alert: { title: m.title, body: m.body }, sound: "default", "thread-id": m.kind },
    kind: m.kind,
  });
  for (let attempt = 0; attempt < 2; attempt++) {
    const headers: Record<string, string> = {
      authorization: `bearer ${await providerToken(env, deps, attempt > 0)}`,
      "apns-topic": env.APNS_TOPIC,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "content-type": "application/json",
    };
    if (m.collapseId) headers["apns-collapse-id"] = m.collapseId;
    const res = await deps.fetch(`https://${host}/3/device/${device.token}`, { method: "POST", headers, body });
    if (res.ok) return "sent";
    const reason = ((await res.json().catch(() => ({}))) as { reason?: string }).reason ?? "";
    if (res.status === 410 || reason === "BadDeviceToken" || reason === "DeviceTokenNotForTopic" || reason === "Unregistered") return "gone";
    if (res.status === 403 && reason === "ExpiredProviderToken" && attempt === 0) continue;
    logError("apns failed", `HTTP ${res.status} ${reason}`);
    return "failed";
  }
  return "failed";
}
