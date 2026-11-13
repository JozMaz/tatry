// Accounts: Sign in with Apple, Google, or e-mail + password (verified by a 6-digit code from an e-mail).
//
// One account per e-mail: signing in with Apple / Google whose verified e-mail belongs to an existing
// verified account signs into that account. An unverified registration never gets linked (otherwise
// someone could register a stranger's address first and wait for the owner to sign in with Google).

import { scrypt, timingSafeEqual } from "node:crypto";
import { importPKCS8, jwtVerify, SignJWT, type JWTVerifyGetKey } from "jose";
import { codeMail, sendMail, type CodeKind } from "./mail";
import { base64url, DAY, HttpError, lang, list, logError, readJSON, sha256hex, str, type Deps } from "./util";

export type Provider = "apple" | "google" | "email";

export interface SignInResult {
  token: string;
  userId: string;
  provider: Provider;
  email: string | null;
  created: boolean;
}

const CODE_TTL = 15 * 60_000;
const CODE_ATTEMPTS = 5;
const CODE_COOLDOWN = 60_000; // a new code at most once a minute
const SESSION_IDLE = 365 * DAY;

// MARK: - Apple / Google

/** body: { identityToken, authorizationCode?, nonce } – nonce is the raw value whose SHA-256 (hex) the app put into the Apple request */
export async function signInApple(request: Request, env: Env, ctx: ExecutionContext, deps: Deps): Promise<SignInResult> {
  const body = await readJSON(request, 64_000);
  const identityToken = str(body.identityToken, 8_000);
  const nonce = str(body.nonce, 200);
  const code = body.authorizationCode === undefined ? undefined : str(body.authorizationCode, 2_000);

  const audiences = list(env.APPLE_CLIENT_IDS);
  const claims = await verifyToken(identityToken, deps.appleKeys, { issuer: "https://appleid.apple.com", audience: audiences, now: deps.now() });
  if (claims.nonce !== (await sha256hex(nonce))) throw new HttpError(401, "invalid_token");
  const clientId = [claims.aud].flat().find((a) => a !== undefined && audiences.includes(a));

  const result = await signInWithProvider("apple", claims.sub, claims.verifiedEmail, env, deps);
  if (code && clientId) {
    // keep Apple's refresh token: deleting the account has to revoke the sign-in with it
    ctx.waitUntil(storeAppleRefreshToken(claims.sub, clientId, code, env, deps));
  }
  return result;
}

/** body: { idToken, nonce } – the ID token of the app's Google OAuth client, requested with that nonce */
export async function signInGoogle(request: Request, env: Env, deps: Deps): Promise<SignInResult> {
  const audiences = list(env.GOOGLE_CLIENT_IDS);
  if (audiences.length === 0) throw new HttpError(503, "google_not_configured");
  const body = await readJSON(request, 64_000);
  const idToken = str(body.idToken, 8_000);
  const nonce = str(body.nonce, 200);
  const claims = await verifyToken(idToken, deps.googleKeys, {
    issuer: ["https://accounts.google.com", "accounts.google.com"],
    audience: audiences,
    now: deps.now(),
  });
  if (claims.nonce !== nonce) throw new HttpError(401, "invalid_token");
  return signInWithProvider("google", claims.sub, claims.verifiedEmail, env, deps);
}

async function verifyToken(
  token: string,
  keys: JWTVerifyGetKey,
  o: { issuer: string | string[]; audience: string[]; now: number },
): Promise<{ sub: string; aud?: string | string[]; nonce?: unknown; verifiedEmail: string | null }> {
  if (o.audience.length === 0) throw new HttpError(503, "not_configured");
  try {
    const { payload } = await jwtVerify(token, keys, { issuer: o.issuer, audience: o.audience, currentDate: new Date(o.now), algorithms: ["RS256"] });
    if (typeof payload.sub !== "string" || payload.sub.length === 0) throw new Error("no subject");
    // Apple sends email_verified as "true", Google as true
    const verified = payload.email_verified === true || payload.email_verified === "true";
    const email = verified && typeof payload.email === "string" ? normalizeEmail(payload.email) : null;
    return { sub: payload.sub, aud: payload.aud, nonce: payload.nonce, verifiedEmail: email };
  } catch {
    throw new HttpError(401, "invalid_token");
  }
}

async function signInWithProvider(provider: "apple" | "google", subject: string, email: string | null, env: Env, deps: Deps): Promise<SignInResult> {
  const now = deps.now();
  const findIdentity = env.DB.prepare("SELECT user_id FROM identities WHERE provider = ? AND subject = ?").bind(provider, subject);
  let userId = await findIdentity.first<string>("user_id");
  let created = false;

  if (!userId) {
    const owner = email
      ? await env.DB.prepare("SELECT id, email_verified FROM users WHERE email = ?").bind(email).first<{ id: string; email_verified: number }>()
      : null;
    const addIdentity = (uid: string) =>
      env.DB.prepare("INSERT INTO identities (provider, subject, user_id, created_at) VALUES (?, ?, ?, ?)").bind(provider, subject, uid, now);
    try {
      if (owner && owner.email_verified === 1) {
        await addIdentity(owner.id).run();
        userId = owner.id;
      } else {
        const id = crypto.randomUUID();
        await env.DB.batch([
          // an unverified registration of the same address is dropped – it never had a session or data
          ...(owner ? [env.DB.prepare("DELETE FROM email_codes WHERE user_id = ?").bind(owner.id), env.DB.prepare("DELETE FROM users WHERE id = ?").bind(owner.id)] : []),
          env.DB.prepare("INSERT INTO users (id, email, email_verified, created_at) VALUES (?, ?, ?, ?)").bind(id, email, email ? 1 : 0, now),
          addIdentity(id),
        ]);
        userId = id;
        created = true;
      }
    } catch {
      // the same identity signed in twice at once – the other request created it (the batch rolled back)
      userId = await findIdentity.first<string>("user_id");
      if (!userId) throw new Error("could not create user");
      created = false;
    }
  }
  const user = await env.DB.prepare("SELECT email FROM users WHERE id = ?").bind(userId).first<{ email: string | null }>();
  return { ...(await openSession(userId, env, deps)), provider, email: user?.email ?? null, created };
}

// MARK: - E-mail + password

/** body: { email, password, lang } → 202, a code is on its way (the account works once the code is entered) */
export async function register(request: Request, env: Env, deps: Deps): Promise<{ status: "code_sent" }> {
  const body = await readJSON(request, 16_000);
  const email = parseEmail(body.email);
  const password = parsePassword(body.password);
  const now = deps.now();
  const hash = await hashPassword(password);

  const owner = await env.DB.prepare("SELECT id, email_verified FROM users WHERE email = ?").bind(email).first<{ id: string; email_verified: number }>();
  let userId: string;
  if (owner?.email_verified === 1) {
    throw new HttpError(409, "email_taken");
  } else if (owner) {
    // registering again before verifying: the new password counts
    await env.DB.prepare("UPDATE users SET password_hash = ? WHERE id = ?").bind(hash, owner.id).run();
    userId = owner.id;
  } else {
    userId = crypto.randomUUID();
    try {
      await env.DB.prepare("INSERT INTO users (id, email, email_verified, password_hash, created_at) VALUES (?, ?, 0, ?, ?)").bind(userId, email, hash, now).run();
    } catch {
      throw new HttpError(409, "email_taken"); // registered at the same moment
    }
  }
  await sendCode(userId, email, "verify", lang(body.lang), request, env, deps);
  return { status: "code_sent" };
}

/** body: { email, code } → signed in */
export async function verifyEmail(request: Request, env: Env, deps: Deps): Promise<SignInResult> {
  const body = await readJSON(request, 4_000);
  const email = parseEmail(body.email);
  const user = await env.DB.prepare("SELECT id, email_verified FROM users WHERE email = ?").bind(email).first<{ id: string; email_verified: number }>();
  if (!user) throw new HttpError(400, "invalid_code");
  if (user.email_verified === 1) {
    // e.g. the code was already used (a second tap, another device) – "expired" would be misleading
    const pending = await env.DB.prepare("SELECT 1 AS x FROM email_codes WHERE user_id = ? AND purpose = 'verify'").bind(user.id).first("x");
    if (!pending) throw new HttpError(409, "already_verified");
  }
  await checkCode(user.id, "verify", body.code, env, deps);
  await env.DB.prepare("UPDATE users SET email_verified = 1 WHERE id = ?").bind(user.id).run();
  return { ...(await openSession(user.id, env, deps)), provider: "email", email, created: true };
}

/** body: { email, password, lang } → signed in; 403 email_not_verified (a new code is sent) */
export async function login(request: Request, env: Env, deps: Deps): Promise<SignInResult> {
  const body = await readJSON(request, 16_000);
  const email = parseEmail(body.email);
  const password = str(body.password, 200);
  const user = await env.DB.prepare("SELECT id, email_verified, password_hash FROM users WHERE email = ?")
    .bind(email)
    .first<{ id: string; email_verified: number; password_hash: string | null }>();
  // the same work whether the account exists or not – the answer time does not reveal registered addresses
  const ok = await checkPassword(password, user?.password_hash ?? DUMMY_HASH);
  if (!user || !user.password_hash || !ok) throw new HttpError(401, "invalid_credentials");
  if (user.email_verified !== 1) {
    await sendCode(user.id, email, "verify", lang(body.lang), request, env, deps);
    throw new HttpError(403, "email_not_verified");
  }
  return { ...(await openSession(user.id, env, deps)), provider: "email", email, created: false };
}

/** body: { email, lang } → 202 always (does not reveal whether the address is registered) */
export async function resendVerification(request: Request, env: Env, deps: Deps): Promise<{ status: "code_sent" }> {
  const body = await readJSON(request, 4_000);
  const email = parseEmail(body.email);
  const user = await env.DB.prepare("SELECT id FROM users WHERE email = ? AND email_verified = 0").bind(email).first<{ id: string }>();
  if (user) await sendCode(user.id, email, "verify", lang(body.lang), request, env, deps);
  return { status: "code_sent" };
}

/** body: { email, lang } → 202 always; a code for a new password goes to verified addresses */
export async function forgotPassword(request: Request, env: Env, deps: Deps): Promise<{ status: "code_sent" }> {
  const body = await readJSON(request, 4_000);
  const email = parseEmail(body.email);
  const user = await env.DB.prepare("SELECT id FROM users WHERE email = ? AND email_verified = 1").bind(email).first<{ id: string }>();
  if (user) await sendCode(user.id, email, "reset", lang(body.lang), request, env, deps);
  return { status: "code_sent" };
}

/** body: { email, code, password } → new password, other devices signed out, this one signed in */
export async function resetPassword(request: Request, env: Env, deps: Deps): Promise<SignInResult> {
  const body = await readJSON(request, 16_000);
  const email = parseEmail(body.email);
  const password = parsePassword(body.password);
  const user = await env.DB.prepare("SELECT id FROM users WHERE email = ? AND email_verified = 1").bind(email).first<{ id: string }>();
  if (!user) throw new HttpError(400, "invalid_code");
  await checkCode(user.id, "reset", body.code, env, deps);
  await env.DB.batch([
    env.DB.prepare("UPDATE users SET password_hash = ? WHERE id = ?").bind(await hashPassword(password), user.id),
    env.DB.prepare("DELETE FROM sessions WHERE user_id = ?").bind(user.id),
  ]);
  return { ...(await openSession(user.id, env, deps)), provider: "email", email, created: false };
}

export function normalizeEmail(s: string): string {
  return s.trim().toLowerCase();
}

function parseEmail(v: unknown): string {
  const email = normalizeEmail(str(v, 254));
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new HttpError(400, "invalid_email");
  return email;
}

/** at least 8 characters, one capital letter and one digit (the app checks the same before sending) */
export function passwordProblems(p: string): string[] {
  const problems: string[] = [];
  if ([...p].length < 8) problems.push("length");
  if (!/\p{Lu}/u.test(p)) problems.push("uppercase");
  if (!/\p{Nd}/u.test(p)) problems.push("digit");
  return problems;
}

function parsePassword(v: unknown): string {
  const p = str(v, 200);
  if (passwordProblems(p).length > 0) throw new HttpError(400, "weak_password");
  return p;
}

// MARK: - Codes from e-mails

async function sendCode(userId: string, email: string, kind: CodeKind, language: ReturnType<typeof lang>, request: Request, env: Env, deps: Deps): Promise<void> {
  const now = deps.now();
  const last = await env.DB.prepare("SELECT created_at FROM email_codes WHERE user_id = ? AND purpose = ?").bind(userId, kind).first<number>("created_at");
  if (last !== null && now - last < CODE_COOLDOWN) return; // the previous code (still valid) is on its way
  const code = sixDigits();
  await env.DB.prepare(
    `INSERT INTO email_codes (user_id, purpose, code_hash, expires_at, attempts, created_at) VALUES (?, ?, ?, ?, 0, ?)
     ON CONFLICT (user_id, purpose) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at, attempts = 0, created_at = excluded.created_at`,
  )
    .bind(userId, kind, await codeHash(userId, kind, code), now + CODE_TTL, now)
    .run();
  await sendMail(codeMail(email, kind, code, language, new URL(request.url).origin), env, deps);
}

async function checkCode(userId: string, kind: CodeKind, value: unknown, env: Env, deps: Deps): Promise<void> {
  const code = typeof value === "string" ? value.replace(/\s/g, "") : "";
  const row = await env.DB.prepare("SELECT code_hash, expires_at, attempts FROM email_codes WHERE user_id = ? AND purpose = ?")
    .bind(userId, kind)
    .first<{ code_hash: string; expires_at: number; attempts: number }>();
  if (!row || row.expires_at < deps.now()) throw new HttpError(400, "code_expired");
  if (row.attempts >= CODE_ATTEMPTS) throw new HttpError(429, "too_many_attempts");
  if (!/^\d{6}$/.test(code) || (await codeHash(userId, kind, code)) !== row.code_hash) {
    await env.DB.prepare("UPDATE email_codes SET attempts = attempts + 1 WHERE user_id = ? AND purpose = ?").bind(userId, kind).run();
    throw new HttpError(400, "invalid_code");
  }
  await env.DB.prepare("DELETE FROM email_codes WHERE user_id = ? AND purpose = ?").bind(userId, kind).run();
}

function codeHash(userId: string, kind: CodeKind, code: string): Promise<string> {
  return sha256hex(`${userId}:${kind}:${code}`);
}

/** uniform 000000–999999 (rejection sampling, no modulo bias) */
function sixDigits(): string {
  const buf = new Uint32Array(1);
  const max = Math.floor(0x1_0000_0000 / 1_000_000) * 1_000_000;
  for (;;) {
    crypto.getRandomValues(buf);
    if (buf[0]! < max) return String(buf[0]! % 1_000_000).padStart(6, "0");
  }
}

// MARK: - Passwords (scrypt, OWASP parameters that fit a Worker's memory: N = 2^14, r = 8, p = 5)

const SCRYPT = { N: 16_384, r: 8, p: 5, keylen: 32 };
const DUMMY_HASH = "scrypt$16384$8$5$AAAAAAAAAAAAAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";

function derive(password: string, salt: Uint8Array, N: number, r: number, p: number, keylen: number): Promise<Uint8Array> {
  return new Promise((resolve, reject) =>
    scrypt(password.normalize("NFC"), salt, keylen, { N, r, p, maxmem: 64 * 1024 * 1024 }, (e, key) => (e ? reject(e) : resolve(new Uint8Array(key)))),
  );
}

export async function hashPassword(password: string): Promise<string> {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const key = await derive(password, salt, SCRYPT.N, SCRYPT.r, SCRYPT.p, SCRYPT.keylen);
  return ["scrypt", SCRYPT.N, SCRYPT.r, SCRYPT.p, base64url(salt), base64url(key)].join("$");
}

export async function checkPassword(password: string, stored: string): Promise<boolean> {
  const [alg, n, r, p, salt, key] = stored.split("$");
  if (alg !== "scrypt" || !salt || !key) return false;
  const expected = fromBase64url(key);
  const actual = await derive(password, fromBase64url(salt), Number(n), Number(r), Number(p), expected.length);
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}

function fromBase64url(s: string): Uint8Array {
  const b = atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4));
  return Uint8Array.from(b, (c) => c.charCodeAt(0));
}

// MARK: - Sessions

async function openSession(userId: string, env: Env, deps: Deps): Promise<{ token: string; userId: string }> {
  const now = deps.now();
  const token = base64url(crypto.getRandomValues(new Uint8Array(32)));
  await env.DB.prepare("INSERT INTO sessions (token_hash, user_id, created_at, last_used) VALUES (?, ?, ?, ?)")
    .bind(await sha256hex(token), userId, now, now)
    .run();
  return { token, userId };
}

export async function session(request: Request, env: Env, ctx: ExecutionContext, deps: Deps): Promise<{ userId: string; tokenHash: string }> {
  const header = request.headers.get("Authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
  if (token.length < 20 || token.length > 200) throw new HttpError(401, "unauthorized");
  // looked up by the hash – the stored value is never compared with the secret itself
  const tokenHash = await sha256hex(token);
  const row = await env.DB.prepare("SELECT user_id, last_used FROM sessions WHERE token_hash = ?").bind(tokenHash).first<{ user_id: string; last_used: number }>();
  if (!row) throw new HttpError(401, "unauthorized");
  const now = deps.now();
  if (now - row.last_used > SESSION_IDLE) {
    await env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(tokenHash).run();
    throw new HttpError(401, "unauthorized");
  }
  if (now - row.last_used > DAY) {
    ctx.waitUntil(env.DB.prepare("UPDATE sessions SET last_used = ? WHERE token_hash = ?").bind(now, tokenHash).run());
  }
  return { userId: row.user_id, tokenHash };
}

export async function me(userId: string, env: Env): Promise<{ userId: string; email: string | null; providers: Provider[]; routes: number }> {
  const user = await env.DB.prepare("SELECT email, password_hash FROM users WHERE id = ?").bind(userId).first<{ email: string | null; password_hash: string | null }>();
  const ids = await env.DB.prepare("SELECT provider FROM identities WHERE user_id = ? ORDER BY created_at").bind(userId).all<{ provider: "apple" | "google" }>();
  const routes = await env.DB.prepare("SELECT COUNT(*) AS n FROM routes WHERE user_id = ? AND deleted = 0").bind(userId).first<number>("n");
  const providers: Provider[] = [...(user?.password_hash ? (["email"] as const) : []), ...ids.results.map((r) => r.provider)];
  return { userId, email: user?.email ?? null, providers, routes: routes ?? 0 };
}

// MARK: - Account deletion

export async function deleteAccount(userId: string, env: Env, deps: Deps): Promise<void> {
  const apple = await env.DB.prepare("SELECT client_id, refresh_token FROM identities WHERE user_id = ? AND provider = 'apple' AND refresh_token IS NOT NULL")
    .bind(userId)
    .all<{ client_id: string; refresh_token: string }>();
  for (const a of apple.results) {
    // Apple requires revoking the sign-in when the account is deleted; a failure must not keep the data
    try {
      await appleRequest("revoke", a.client_id, { token: a.refresh_token, token_type_hint: "refresh_token" }, env, deps);
    } catch (e) {
      logError("apple revoke failed", e);
    }
  }
  await env.DB.batch([
    env.DB.prepare("DELETE FROM routes WHERE user_id = ?").bind(userId),
    env.DB.prepare("DELETE FROM sessions WHERE user_id = ?").bind(userId),
    env.DB.prepare("DELETE FROM email_codes WHERE user_id = ?").bind(userId),
    env.DB.prepare("DELETE FROM identities WHERE user_id = ?").bind(userId),
    env.DB.prepare("DELETE FROM users WHERE id = ?").bind(userId),
  ]);
}

// MARK: - Apple REST API (token exchange, revoke)

async function storeAppleRefreshToken(subject: string, clientId: string, code: string, env: Env, deps: Deps): Promise<void> {
  try {
    const res = await appleRequest("token", clientId, { code, grant_type: "authorization_code" }, env, deps);
    const refresh = (res as { refresh_token?: unknown }).refresh_token;
    if (typeof refresh !== "string") return;
    await env.DB.prepare("UPDATE identities SET refresh_token = ?, client_id = ? WHERE provider = 'apple' AND subject = ?").bind(refresh, clientId, subject).run();
  } catch (e) {
    logError("apple token exchange failed", e);
  }
}

async function appleRequest(path: "token" | "revoke", clientId: string, fields: Record<string, string>, env: Env, deps: Deps): Promise<unknown> {
  if (!env.APPLE_KEY_ID || !env.APPLE_PRIVATE_KEY) throw new Error("Sign in with Apple key is not configured");
  const form = new URLSearchParams({ client_id: clientId, client_secret: await appleClientSecret(clientId, env, deps), ...fields });
  const res = await deps.fetch(`https://appleid.apple.com/auth/${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: form,
  });
  if (!res.ok) throw new Error(`apple ${path}: HTTP ${res.status}`);
  return path === "token" ? res.json() : null;
}

/** The client secret Apple wants: a short-lived ES256 JWT signed with the Sign in with Apple key. */
export async function appleClientSecret(clientId: string, env: Pick<Env, "APPLE_TEAM_ID" | "APPLE_KEY_ID" | "APPLE_PRIVATE_KEY">, deps: Pick<Deps, "now">): Promise<string> {
  const key = await importPKCS8(env.APPLE_PRIVATE_KEY.replace(/\\n/g, "\n"), "ES256");
  const now = Math.floor(deps.now() / 1000);
  return new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: env.APPLE_KEY_ID })
    .setIssuer(env.APPLE_TEAM_ID)
    .setIssuedAt(now)
    .setExpirationTime(now + 300)
    .setAudience("https://appleid.apple.com")
    .setSubject(clientId)
    .sign(key);
}
