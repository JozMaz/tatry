import { createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { decodeProtectedHeader, exportPKCS8, generateKeyPair, jwtVerify } from "jose";
import { beforeAll, beforeEach, describe, expect, it } from "vitest";
import { handle } from "../src/app";
import { caamlTime, currentLevel, newestPublication, parse } from "../src/avalanche";
import { avalancheLevelMessage, bulletinMessage, checkAndNotify, closureEndMessage, closureStartMessage } from "../src/notify";
import type { Deps } from "../src/util";

// local time in Slovakia / Poland in November = UTC+1
const at = (iso: string) => Date.parse(iso);

function caaml(published: string, from: string, to: string, regions: string[], level: string) {
  return {
    bulletins: [
      {
        bulletinID: `b-${published}`,
        publicationTime: published,
        validTime: { startTime: from, endTime: to },
        regions: regions.map((r) => ({ regionID: r, name: r })),
        dangerRatings: [{ mainValue: level }, { mainValue: "low" }],
      },
    ],
  };
}

let publicKey: CryptoKey;
let testEnv: Env;
const pushes: { host: string; token: string; headers: Record<string, string>; body: any }[] = [];
let files: Record<string, unknown> = {};
let clock = at("2026-11-13T10:00:00Z");
let apnsAnswer: { status: number; reason?: string } = { status: 200 };

const deps: Deps = {
  appleKeys: async () => {
    throw new Error("not used");
  },
  googleKeys: async () => {
    throw new Error("not used");
  },
  now: () => clock,
  fetch: async (input, init) => {
    const url = new URL(String(input));
    if (url.hostname.endsWith("push.apple.com")) {
      pushes.push({ host: url.hostname, token: url.pathname.split("/").pop()!, headers: init?.headers as Record<string, string>, body: JSON.parse(String(init?.body)) });
      return apnsAnswer.status === 200 ? new Response(null, { status: 200 }) : Response.json({ reason: apnsAnswer.reason }, { status: apnsAnswer.status });
    }
    const doc = files[url.toString()];
    return doc ? Response.json(doc) : new Response("not found", { status: 404 });
  },
};

beforeAll(async () => {
  const keys = await generateKeyPair("ES256", { extractable: true });
  publicKey = keys.publicKey;
  testEnv = { ...env, APNS_PRIVATE_KEY: await exportPKCS8(keys.privateKey) } as Env;
});

beforeEach(async () => {
  pushes.length = 0;
  files = {};
  apnsAnswer = { status: 200 };
  await env.DB.batch([env.DB.prepare("DELETE FROM devices"), env.DB.prepare("DELETE FROM notify_state")]);
});

let ip = 0;
async function call(method: string, path: string, body: unknown) {
  const ctx = createExecutionContext();
  const res = await handle(
    new Request(`https://api.test${path}`, { method, headers: { "Content-Type": "application/json", "CF-Connecting-IP": `10.9.0.${++ip % 250}` }, body: JSON.stringify(body) }),
    testEnv,
    ctx,
    deps,
  );
  await waitOnExecutionContext(ctx);
  return { status: res.status, body: res.status === 204 ? null : await res.json() };
}

const token = (n: number) => n.toString(16).padStart(64, "0");
const allOn = { avalancheLevel: true, avalancheBulletin: true, closures: true };

describe("avalanche bulletins", () => {
  it("reads the Slovak file (times with a zone) and the Polish one (Polish local time)", () => {
    expect(caamlTime("2026-11-13T16:00:00Z")).toBe(at("2026-11-13T16:00:00Z"));
    expect(caamlTime("2026-11-13T17:00:00")).toBe(at("2026-11-13T16:00:00Z")); // CET
    expect(caamlTime("2026-07-01T17:00")).toBe(at("2026-07-01T15:00:00Z")); // CEST

    const hzs = parse(caaml("2026-11-12T16:00:00Z", "2026-11-12T16:00:00Z", "2026-11-13T16:00:00Z", ["SK-02", "SK-05"], "moderate"), "hzs");
    expect(hzs).toHaveLength(1);
    expect(hzs[0]).toMatchObject({ regions: ["SK-02"], level: 2 });
    // another Slovak range only → not the Tatras
    expect(parse(caaml("2026-11-12T16:00:00Z", "2026-11-12T16:00:00Z", "2026-11-13T16:00:00Z", ["SK-05"], "high"), "hzs")).toHaveLength(0);
  });

  it("takes the newest valid bulletin per region and the newest publication", () => {
    const old = parse(caaml("2026-11-12T16:00:00Z", "2026-11-12T16:00:00Z", "2026-11-13T16:00:00Z", ["SK-01"], "considerable"), "hzs");
    const update = parse(caaml("2026-11-13T07:00:00Z", "2026-11-13T07:00:00Z", "2026-11-13T16:00:00Z", ["SK-01"], "moderate"), "hzs");
    const now = at("2026-11-13T10:00:00Z");
    expect(currentLevel([...old, ...update], now)).toBe(2);
    expect(currentLevel(old, at("2026-11-14T10:00:00Z"))).toBeNull();
    expect(newestPublication([...old, ...update])).toMatchObject({ level: 2, published: at("2026-11-13T07:00:00Z") });
  });
});

describe("devices", () => {
  it("registers, updates and forgets a device", async () => {
    expect((await call("PUT", "/v1/devices", { token: token(1), environment: "sandbox", lang: "sk", topics: { avalancheLevel: true } })).status).toBe(204);
    expect(await env.DB.prepare("SELECT lang, avalanche_level, closures FROM devices").first()).toEqual({ lang: "sk", avalanche_level: 1, closures: 0 });
    await call("PUT", "/v1/devices", { token: token(1), environment: "sandbox", lang: "sk", topics: { closures: true } });
    expect(await env.DB.prepare("SELECT avalanche_level, closures FROM devices").first()).toEqual({ avalanche_level: 0, closures: 1 });
    await call("PUT", "/v1/devices", { token: token(1), environment: "sandbox", lang: "sk", topics: {} });
    expect(await env.DB.prepare("SELECT COUNT(*) AS n FROM devices").first("n")).toBe(0);
    expect((await call("PUT", "/v1/devices", { token: "nope", topics: allOn })).body).toEqual({ error: "invalid_token" });
  });

  it("sends a test notification signed with the APNs key", async () => {
    expect((await call("POST", "/v1/devices/test", { token: token(2), environment: "sandbox", lang: "cs" })).status).toBe(204);
    const p = pushes[0]!;
    expect(p.host).toBe("api.sandbox.push.apple.com");
    expect(p.headers["apns-topic"]).toBe("app.tatry.Tatry");
    expect(p.body.aps.alert.title).toBe("Upozornění fungují");
    const jwt = p.headers.authorization!.replace("bearer ", "");
    expect(decodeProtectedHeader(jwt)).toMatchObject({ alg: "ES256", kid: "APNSKEY123" });
    await jwtVerify(jwt, publicKey, { issuer: "N55SYW5XMC" });

    apnsAnswer = { status: 400, reason: "BadDeviceToken" };
    expect((await call("POST", "/v1/devices/test", { token: token(2), environment: "production", lang: "cs" })).body).toEqual({ error: "push_token_invalid" });
    expect(pushes[1]!.host).toBe("api.push.apple.com");
  });
});

describe("the scheduled check", () => {
  const hzsToday = "https://static.laviny.sk/bulletins/2026-11-13/2026-11-13_SK_sk_CAAMLv6_2022.json";
  const hzsTomorrow = "https://static.laviny.sk/bulletins/2026-11-14/2026-11-14_SK_sk_CAAMLv6_2022.json";

  it("announces a changed level and a new bulletin – only to who wants it, never on the first run or at night", async () => {
    await call("PUT", "/v1/devices", { token: token(10), environment: "sandbox", lang: "cs", topics: { avalancheLevel: true } });
    await call("PUT", "/v1/devices", { token: token(11), environment: "sandbox", lang: "pl", topics: { avalancheBulletin: true } });
    await call("PUT", "/v1/devices", { token: token(12), environment: "sandbox", lang: "sk", topics: { closures: true } });

    files[hzsToday] = caaml("2026-11-12T16:00:00Z", "2026-11-12T16:00:00Z", "2026-11-13T16:00:00Z", ["SK-01"], "moderate");
    clock = at("2026-11-13T10:00:00Z");
    await checkAndNotify(testEnv, deps);
    expect(pushes).toHaveLength(0); // first run: only remembers

    // the evening bulletin for tomorrow
    files[hzsTomorrow] = caaml("2026-11-13T16:30:00Z", "2026-11-13T16:00:00Z", "2026-11-14T16:00:00Z", ["SK-01", "SK-02"], "considerable");
    clock = at("2026-11-13T17:00:00Z"); // 18:00 local
    await checkAndNotify(testEnv, deps);
    expect(pushes.map((p) => p.token).sort()).toEqual([token(10), token(11)]); // not token(12) – closures only
    const bulletin = pushes.find((p) => p.token === token(11))!;
    expect(bulletin.body.aps.alert.title).toBe("Nowa prognoza lawinowa – HZS (strona słowacka)");
    expect(bulletin.body.aps.alert.body).toMatch(/^Sobota, 14\.11.*najwyżej stopień 3 – znaczny/i);
    const level = pushes.find((p) => p.token === token(10))!;
    expect(level.body.aps.alert).toEqual({ title: "Lavinové nebezpečí: stupeň 3 – značné", body: "Na slovenské straně Tater platí stupeň 3 – značné (předtím 2 – mírné)." });
    expect(level.headers["apns-collapse-id"]).toBe("aval-level-hzs");

    // at night nothing, in the morning nothing new
    pushes.length = 0;
    files[hzsTomorrow] = caaml("2026-11-13T22:00:00Z", "2026-11-13T22:00:00Z", "2026-11-14T16:00:00Z", ["SK-01"], "high");
    clock = at("2026-11-13T23:00:00Z"); // midnight local
    await checkAndNotify(testEnv, deps);
    expect(pushes).toHaveLength(0);
    clock = at("2026-11-14T06:15:00Z"); // 7:15 local – the night's update is announced now
    files[hzsToday] = files[hzsTomorrow];
    await checkAndNotify(testEnv, deps);
    expect(pushes.map((p) => p.body.aps.alert.title).sort()).toEqual(["Lavinové nebezpečí: stupeň 4 – vysoké", "Zaktualizowana prognoza lawinowa – HZS (strona słowacka)"]);
    pushes.length = 0;
    await checkAndNotify(testEnv, deps);
    expect(pushes).toHaveLength(0);
  });

  it("announces the winter closure the evening before and its end in the morning, once", async () => {
    await call("PUT", "/v1/devices", { token: token(20), environment: "sandbox", lang: "cs", topics: { closures: true } });
    await call("PUT", "/v1/devices", { token: token(21), environment: "sandbox", lang: "cs", topics: { avalancheLevel: true } });

    clock = at("2026-10-31T16:00:00Z"); // 17:00 local – too early
    await checkAndNotify(testEnv, deps);
    expect(pushes).toHaveLength(0);
    clock = at("2026-10-31T17:30:00Z"); // 18:30
    await checkAndNotify(testEnv, deps);
    expect(pushes.map((p) => p.token)).toEqual([token(20)]);
    expect(pushes[0]!.body.aps.alert).toEqual({
      title: "Zítra začíná zimní uzávěra chodníků",
      body: "Na slovenské i polské straně budou vybrané chodníky zavřené do 31. května, některé do 30. dubna. V mapě jsou označené.",
    });
    await checkAndNotify(testEnv, deps);
    expect(pushes).toHaveLength(1);

    pushes.length = 0;
    clock = at("2027-06-01T06:30:00Z"); // 8:30 local (CEST)
    await checkAndNotify(testEnv, deps);
    expect(pushes.map((p) => p.body.aps.alert.title)).toEqual(["Zimní uzávěra chodníků skončila"]);
  });

  it("forgets a device Apple no longer knows", async () => {
    await call("PUT", "/v1/devices", { token: token(30), environment: "sandbox", lang: "cs", topics: { closures: true } });
    apnsAnswer = { status: 410, reason: "Unregistered" };
    clock = at("2026-11-30T17:30:00Z"); // 18:30 – the Polish closure starts tomorrow
    await checkAndNotify(testEnv, deps);
    expect(pushes[0]!.body.aps.alert.body).toContain("Na polské straně");
    expect(await env.DB.prepare("SELECT COUNT(*) AS n FROM devices").first("n")).toBe(0);
  });
});

describe("texts", () => {
  it("are in all three languages", () => {
    expect(avalancheLevelMessage("sk", "topr", 3, null).body).toBe("Na poľskej strane Tatier platí stupeň 3 – zvýšené.");
    expect(bulletinMessage("cs", "hzs", at("2026-11-14T12:00:00Z"), 2, false).body).toBe("Sobota 14. 11.: nejvýše stupeň 2 – mírné. Ťukni pro celou předpověď.");
    expect(closureStartMessage("sk", "SK", ["05-31"], 2026).body).toBe("Na slovenskej strane budú vybrané chodníky zatvorené do 31. mája. V mape sú označené.");
    expect(closureEndMessage("pl", "PL").title).toBe("Zimowe zamknięcie szlaków się skończyło");
  });
});
