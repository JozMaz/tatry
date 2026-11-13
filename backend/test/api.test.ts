import { createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { createLocalJWKSet, exportJWK, exportPKCS8, generateKeyPair, jwtVerify, SignJWT } from "jose";
import { beforeAll, describe, expect, it } from "vitest";
import { handle } from "../src/app";
import { appleClientSecret, passwordProblems } from "../src/auth";
import { codeMail } from "../src/mail";
import { sha256hex, type Deps } from "../src/util";

// Apple and Google are replaced by local key pairs, Resend by a list of "sent" e-mails
let appleKey: CryptoKey, googleKey: CryptoKey;
let deps: Deps;
const sent: { to: string[]; subject: string; text: string; html: string; attachments: { path: string; content_id: string }[] }[] = [];
let clock = Date.UTC(2026, 10, 13, 9, 0, 0);

beforeAll(async () => {
  const apple = await generateKeyPair("RS256");
  const google = await generateKeyPair("RS256");
  appleKey = apple.privateKey;
  googleKey = google.privateKey;
  deps = {
    appleKeys: createLocalJWKSet({ keys: [{ ...(await exportJWK(apple.publicKey)), kid: "apple-test", alg: "RS256" }] }),
    googleKeys: createLocalJWKSet({ keys: [{ ...(await exportJWK(google.publicKey)), kid: "google-test", alg: "RS256" }] }),
    fetch: async (input, init) => {
      if (String(input) === "https://api.resend.com/emails") {
        sent.push(JSON.parse(String(init?.body)));
        return Response.json({ id: "test" });
      }
      throw new Error(`unexpected fetch ${String(input)}`);
    },
    now: () => clock,
  };
});

let ip = 0;
async function call(method: string, path: string, body?: unknown, token?: string): Promise<{ status: number; body: any }> {
  const headers: Record<string, string> = { "CF-Connecting-IP": `10.0.${Math.floor(++ip / 250)}.${ip % 250}` };
  if (body !== undefined) headers["Content-Type"] = "application/json";
  if (token) headers.Authorization = `Bearer ${token}`;
  const ctx = createExecutionContext();
  const res = await handle(new Request(`https://api.test${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }), env, ctx, deps);
  await waitOnExecutionContext(ctx);
  return { status: res.status, body: res.status === 204 ? null : await res.json() };
}

async function appleToken(sub: string, nonce: string, o: { aud?: string; email?: string; exp?: number } = {}) {
  return new SignJWT({ nonce: await sha256hex(nonce), ...(o.email ? { email: o.email, email_verified: "true" } : {}) })
    .setProtectedHeader({ alg: "RS256", kid: "apple-test" })
    .setIssuer("https://appleid.apple.com")
    .setAudience(o.aud ?? "app.tatry.Tatry")
    .setSubject(sub)
    .setIssuedAt(Math.floor(clock / 1000))
    .setExpirationTime(o.exp ?? Math.floor(clock / 1000) + 600)
    .sign(appleKey);
}

async function googleToken(sub: string, nonce: string, email?: string) {
  return new SignJWT({ nonce, ...(email ? { email, email_verified: true } : {}) })
    .setProtectedHeader({ alg: "RS256", kid: "google-test" })
    .setIssuer("https://accounts.google.com")
    .setAudience("test-google-client")
    .setSubject(sub)
    .setIssuedAt(Math.floor(clock / 1000))
    .setExpirationTime(Math.floor(clock / 1000) + 600)
    .sign(googleKey);
}

function lastCode(to: string): string {
  const mail = [...sent].reverse().find((m) => m.to[0] === to);
  const m = mail?.text.match(/(\d{3}) (\d{3})/);
  if (!m) throw new Error(`no code for ${to}`);
  return m[1]! + m[2]!;
}

async function registered(email: string, password = "Horolezec1"): Promise<string> {
  expect((await call("POST", "/v1/auth/register", { email, password, lang: "cs" })).status).toBe(202);
  const res = await call("POST", "/v1/auth/verify", { email, code: lastCode(email) });
  expect(res.status).toBe(200);
  return res.body.token;
}

describe("Sign in with Apple", () => {
  it("creates the account once and signs into it again", async () => {
    const first = await call("POST", "/v1/auth/apple", { identityToken: await appleToken("apple-1", "n1", { email: "a1@privaterelay.appleid.com" }), nonce: "n1" });
    expect(first.status).toBe(200);
    expect(first.body).toMatchObject({ provider: "apple", created: true, email: "a1@privaterelay.appleid.com" });
    const again = await call("POST", "/v1/auth/apple", { identityToken: await appleToken("apple-1", "n2"), nonce: "n2" });
    expect(again.body).toMatchObject({ userId: first.body.userId, created: false });
    const me = await call("GET", "/v1/me", undefined, again.body.token);
    expect(me.body).toMatchObject({ userId: first.body.userId, providers: ["apple"], routes: 0 });
  });

  it("refuses a token of another app, with another nonce or expired", async () => {
    const other = await call("POST", "/v1/auth/apple", { identityToken: await appleToken("apple-2", "n", { aud: "com.example.other" }), nonce: "n" });
    expect(other).toEqual({ status: 401, body: { error: "invalid_token" } });
    const nonce = await call("POST", "/v1/auth/apple", { identityToken: await appleToken("apple-2", "n"), nonce: "different" });
    expect(nonce.status).toBe(401);
    const expired = await call("POST", "/v1/auth/apple", { identityToken: await appleToken("apple-2", "n", { exp: Math.floor(clock / 1000) - 60 }), nonce: "n" });
    expect(expired.status).toBe(401);
    const forged = (await appleToken("apple-2", "n")).replace(/\.[^.]+$/, ".AAAA");
    expect((await call("POST", "/v1/auth/apple", { identityToken: forged, nonce: "n" })).status).toBe(401);
  });
});

describe("E-mail + password", () => {
  it("checks the password rules", () => {
    expect(passwordProblems("horolezec")).toEqual(["uppercase", "digit"]);
    expect(passwordProblems("Kr1v")).toEqual(["length"]);
    expect(passwordProblems("Štít2655x")).toEqual([]); // a Czech capital letter counts too
  });

  it("works only after the code from the e-mail", async () => {
    const email = "Jana.Novakova@Example.com ";
    expect((await call("POST", "/v1/auth/register", { email, password: "kratke1" })).body).toEqual({ error: "weak_password" });
    expect((await call("POST", "/v1/auth/register", { email, password: "Horolezec1", lang: "sk" })).status).toBe(202);
    const mail = sent.at(-1)!;
    expect(mail.to).toEqual(["jana.novakova@example.com"]);
    expect(mail.subject).toBe("Taternik – overovací kód"); // the code only inside the message
    expect(mail.html).toContain("cid:taternik-skyline");
    expect(mail.attachments.map((a) => [a.path, a.content_id])).toEqual([
      ["https://api.test/mail/icon.png", "taternik-icon"],
      ["https://api.test/mail/skyline.png", "taternik-skyline"],
    ]);

    const before = await call("POST", "/v1/auth/login", { email, password: "Horolezec1" });
    expect(before).toEqual({ status: 403, body: { error: "email_not_verified" } });
    expect((await call("POST", "/v1/auth/verify", { email, code: "000000" === lastCode("jana.novakova@example.com") ? "111111" : "000000" })).status).toBe(400);
    const ok = await call("POST", "/v1/auth/verify", { email, code: lastCode("jana.novakova@example.com") });
    expect(ok.body).toMatchObject({ provider: "email", email: "jana.novakova@example.com", created: true });
    // the same code once more (a second tap) – not "expired", the address is verified
    expect((await call("POST", "/v1/auth/verify", { email, code: lastCode("jana.novakova@example.com") })).body).toEqual({ error: "already_verified" });

    expect((await call("POST", "/v1/auth/login", { email, password: "horolezec1" })).status).toBe(401);
    expect((await call("POST", "/v1/auth/login", { email: "jana.novakova@example.com", password: "Horolezec1" })).status).toBe(200);
    expect((await call("POST", "/v1/auth/login", { email: "nikdo@example.com", password: "Horolezec1" })).body).toEqual({ error: "invalid_credentials" });
    expect((await call("POST", "/v1/auth/register", { email, password: "Horolezec2" })).body).toEqual({ error: "email_taken" });
  });

  it("allows only a few guesses of the code", async () => {
    const email = "hadac@example.com";
    await call("POST", "/v1/auth/register", { email, password: "Horolezec1" });
    const code = lastCode(email);
    const wrong = code === "123456" ? "654321" : "123456";
    for (let i = 0; i < 5; i++) expect((await call("POST", "/v1/auth/verify", { email, code: wrong })).status).toBe(400);
    expect((await call("POST", "/v1/auth/verify", { email, code })).body).toEqual({ error: "too_many_attempts" });
    // a new code after a minute
    clock += 61_000;
    expect((await call("POST", "/v1/auth/resend", { email })).status).toBe(202);
    expect(lastCode(email)).not.toBe(undefined);
    expect((await call("POST", "/v1/auth/verify", { email, code: lastCode(email) })).status).toBe(200);
  });

  it("codes expire after 15 minutes", async () => {
    const email = "pomaly@example.com";
    await call("POST", "/v1/auth/register", { email, password: "Horolezec1" });
    clock += 16 * 60_000;
    expect((await call("POST", "/v1/auth/verify", { email, code: lastCode(email) })).body).toEqual({ error: "code_expired" });
  });

  it("sets a new password with a code and signs out the other devices", async () => {
    const email = "zapomnetliva@example.com";
    const oldSession = await registered(email);
    clock += 61_000;
    expect((await call("POST", "/v1/auth/password/forgot", { email, lang: "pl" })).status).toBe(202);
    expect(sent.at(-1)!.subject).toBe("Taternik – kod do zmiany hasła");
    expect((await call("POST", "/v1/auth/password/reset", { email, code: lastCode(email), password: "slabe" })).body).toEqual({ error: "weak_password" });
    const reset = await call("POST", "/v1/auth/password/reset", { email, code: lastCode(email), password: "NoveHeslo7" });
    expect(reset.status).toBe(200);
    expect((await call("GET", "/v1/me", undefined, oldSession)).status).toBe(401);
    expect((await call("GET", "/v1/me", undefined, reset.body.token)).status).toBe(200);
    expect((await call("POST", "/v1/auth/login", { email, password: "Horolezec1" })).status).toBe(401);
    expect((await call("POST", "/v1/auth/login", { email, password: "NoveHeslo7" })).status).toBe(200);
    // an unknown address gets the same answer and no e-mail
    const count = sent.length;
    expect((await call("POST", "/v1/auth/password/forgot", { email: "neznamy@example.com" })).status).toBe(202);
    expect(sent.length).toBe(count);
  });
});

describe("one account per e-mail", () => {
  it("Google with the e-mail of a verified account signs into it", async () => {
    const token = await registered("spolecny@example.com");
    const me = await call("GET", "/v1/me", undefined, token);
    const g = await call("POST", "/v1/auth/google", { idToken: await googleToken("google-1", "gn", "Spolecny@example.com"), nonce: "gn" });
    expect(g.body).toMatchObject({ userId: me.body.userId, provider: "google", created: false });
    expect((await call("GET", "/v1/me", undefined, g.body.token)).body.providers).toEqual(["email", "google"]);
  });

  it("an unverified registration is never joined – the owner signing in with Google takes the address", async () => {
    await call("POST", "/v1/auth/register", { email: "obet@example.com", password: "Utocnik1x" });
    const g = await call("POST", "/v1/auth/google", { idToken: await googleToken("google-2", "gn", "obet@example.com"), nonce: "gn" });
    expect(g.body).toMatchObject({ created: true, email: "obet@example.com" });
    expect((await call("POST", "/v1/auth/login", { email: "obet@example.com", password: "Utocnik1x" })).status).toBe(401);
  });
});

describe("route sync", () => {
  const id = "6F1C2B9E-4D3A-4C8B-9E2F-1A2B3C4D5E6F";
  const route = (name: string) => ({ v: 1, name, createdAt: 1, allowUnmarked: false, outAndBack: false, points: [{ lat: 49.18, lon: 20.09 }] });

  it("carries changes between two devices, the newer change wins", async () => {
    const a = (await call("POST", "/v1/auth/apple", { identityToken: await appleToken("sync-1", "s1"), nonce: "s1" })).body.token;
    const b = (await call("POST", "/v1/auth/apple", { identityToken: await appleToken("sync-1", "s2"), nonce: "s2" })).body.token;

    const pushed = await call("POST", "/v1/routes/sync", { cursor: 0, changes: [{ id, updatedAt: 1000, data: route("Rysy") }] }, a);
    expect(pushed.body.routes).toEqual([{ id: id.toLowerCase(), updatedAt: 1000, deleted: false, data: route("Rysy") }]);
    const cursorA = pushed.body.cursor;

    const pulled = await call("POST", "/v1/routes/sync", { cursor: 0 }, b);
    expect(pulled.body.routes.map((r: any) => r.data.name)).toEqual(["Rysy"]);
    const renamed = await call("POST", "/v1/routes/sync", { cursor: pulled.body.cursor, changes: [{ id, updatedAt: 2000, data: route("Rysy z Popradského plesa") }] }, b);
    const cursorB = renamed.body.cursor;

    // A edited it offline earlier – loses, and gets the newer version back
    const stale = await call("POST", "/v1/routes/sync", { cursor: cursorA, changes: [{ id, updatedAt: 1500, data: route("Rysy (stará)") }] }, a);
    expect(stale.body.routes).toEqual([{ id: id.toLowerCase(), updatedAt: 2000, deleted: false, data: route("Rysy z Popradského plesa") }]);

    const deleted = await call("POST", "/v1/routes/sync", { cursor: stale.body.cursor, changes: [{ id, updatedAt: 3000, deleted: true }] }, a);
    expect(deleted.body.routes).toEqual([{ id: id.toLowerCase(), updatedAt: 3000, deleted: true, data: null }]);
    const seen = await call("POST", "/v1/routes/sync", { cursor: cursorB }, b);
    expect(seen.body.routes).toEqual([{ id: id.toLowerCase(), updatedAt: 3000, deleted: true, data: null }]);

    // nobody else sees them
    const stranger = (await call("POST", "/v1/auth/apple", { identityToken: await appleToken("sync-2", "s3"), nonce: "s3" })).body.token;
    expect((await call("POST", "/v1/routes/sync", { cursor: 0 }, stranger)).body).toEqual({ cursor: 0, more: false, routes: [] });
  });

  it("pages through many routes", async () => {
    const t = (await call("POST", "/v1/auth/apple", { identityToken: await appleToken("sync-3", "p"), nonce: "p" })).body.token;
    for (let round = 0; round < 3; round++) {
      const changes = Array.from({ length: 100 }, (_, i) => ({ id: crypto.randomUUID(), updatedAt: 1000 + i, data: route(`T${round}-${i}`) }));
      expect((await call("POST", "/v1/routes/sync", { cursor: 0, changes }, t)).status).toBe(200);
    }
    const first = await call("POST", "/v1/routes/sync", { cursor: 0 }, t);
    expect(first.body.routes.length).toBe(200);
    expect(first.body.more).toBe(true);
    const second = await call("POST", "/v1/routes/sync", { cursor: first.body.cursor }, t);
    expect(second.body.routes.length).toBe(100);
    expect(second.body.more).toBe(false);
  });

  it("refuses bad input and unknown sessions", async () => {
    const t = (await call("POST", "/v1/auth/apple", { identityToken: await appleToken("sync-4", "x"), nonce: "x" })).body.token;
    expect((await call("POST", "/v1/routes/sync", { changes: [{ id: "nope", updatedAt: 1, data: {} }] }, t)).body).toEqual({ error: "invalid_id" });
    const huge = { ...route("x"), points: Array.from({ length: 9000 }, () => ({ lat: 49.123456, lon: 20.123456, name: "bod" })) };
    expect((await call("POST", "/v1/routes/sync", { changes: [{ id: crypto.randomUUID(), updatedAt: 1, data: huge }] }, t)).status).toBe(413);
    expect((await call("POST", "/v1/routes/sync", { cursor: 0 }, "x".repeat(43))).status).toBe(401);
    expect((await call("POST", "/v1/routes/sync", { cursor: 0 })).status).toBe(401);
  });
});

describe("account", () => {
  it("deleting removes the account with all its routes, logout ends the session", async () => {
    const t = await registered("smazat@example.com");
    await call("POST", "/v1/routes/sync", { changes: [{ id: crypto.randomUUID(), updatedAt: 1, data: { v: 1, name: "x" } }] }, t);
    const userId = (await call("GET", "/v1/me", undefined, t)).body.userId;
    expect((await call("DELETE", "/v1/account", undefined, t)).status).toBe(204);
    expect((await call("GET", "/v1/me", undefined, t)).status).toBe(401);
    for (const table of ["users WHERE id", "routes WHERE user_id", "sessions WHERE user_id", "identities WHERE user_id"]) {
      expect(await env.DB.prepare(`SELECT COUNT(*) AS n FROM ${table} = ?`).bind(userId).first("n")).toBe(0);
    }
    // the address is free again
    expect((await call("POST", "/v1/auth/register", { email: "smazat@example.com", password: "Horolezec1" })).status).toBe(202);

    const other = await registered("odhlasit@example.com");
    expect((await call("POST", "/v1/auth/logout", undefined, other)).status).toBe(204);
    expect((await call("GET", "/v1/me", undefined, other)).status).toBe(401);
  });

  it("signs the client secret for Apple with the Sign in with Apple key", async () => {
    const { privateKey, publicKey } = await generateKeyPair("ES256", { extractable: true });
    const pem = await exportPKCS8(privateKey);
    const secret = await appleClientSecret("app.tatry.Tatry", { APPLE_TEAM_ID: "TEAM123456", APPLE_KEY_ID: "KEY1234567", APPLE_PRIVATE_KEY: pem.replace(/\n/g, "\\n") }, { now: () => clock });
    const { payload, protectedHeader } = await jwtVerify(secret, publicKey, { audience: "https://appleid.apple.com", issuer: "TEAM123456", currentDate: new Date(clock) });
    expect(payload.sub).toBe("app.tatry.Tatry");
    expect(protectedHeader).toMatchObject({ alg: "ES256", kid: "KEY1234567" });
  });
});

describe("e-mail template", () => {
  it("is in the app's language and shows the code only inside", () => {
    const m = codeMail("x@example.com", "verify", "042913", "cs", "https://api.example");
    expect(m.subject).toBe("Taternik – ověřovací kód");
    expect(m.html).toContain('lang="cs"');
    expect(m.html).toContain("Ověř svůj e-mail");
    expect(m.html).toContain("042 913");
    expect(m.html).toContain('src="cid:taternik-icon"');
    expect(m.attachments[0]).toMatchObject({ path: "https://api.example/mail/icon.png", content_id: "taternik-icon", content_type: "image/png" });
    // what a phone shows in the notification: the subject and the start of the message – no code there
    const preview = m.html.match(/<div style="display:none[^>]*>([\s\S]*?)<\/div>/)![1]!.replace(/&[#\w]+;/g, ""); // without the invisible filler
    expect(preview).toContain("Dokonči registraci v appce Taternik.");
    expect(preview).not.toMatch(/\d{3}/);
    const firstLines = m.text.split("\n").slice(0, 5).join("\n");
    expect(firstLines).not.toContain("042");
    expect(m.text).toContain("Tvůj kód:\n\n    042 913");
  });
});
