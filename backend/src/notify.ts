// Notifications the user chose in the app (all off by default):
// - avalanche danger level changed (HZS for the Slovak side, TOPR for the Polish side)
// - a new avalanche bulletin was published
// - seasonal trail closures start (the evening before) / end (that morning)
// Checked every 15 minutes (cron). Nothing is sent 22:00–7:00 – changes are announced in the morning.

import { currentLevel, fetchBulletins, local, newestPublication, providers, type Provider } from "./avalanche";
import closuresData from "./closures.json";
import { sendPush, pushConfigured, type Message } from "./push";
import { HttpError, lang, logError, readJSON, str, type Deps, type Lang } from "./util";

const ZONE = "Europe/Bratislava";
const DAY = 86_400_000;

export type Topic = "avalanche_level" | "avalanche_bulletin" | "closures";

// MARK: - Devices

/** body: { token, platform, environment, lang, topics: { avalancheLevel, avalancheBulletin, closures } } – all off = forget the device */
export async function registerDevice(request: Request, env: Env, deps: Deps): Promise<void> {
  const body = await readJSON(request, 4_000);
  const token = parseToken(body.token);
  const environment = body.environment === "production" ? "production" : "sandbox";
  const t = (body.topics ?? {}) as Record<string, unknown>;
  const on = { level: t.avalancheLevel === true, bulletin: t.avalancheBulletin === true, closures: t.closures === true };
  if (!on.level && !on.bulletin && !on.closures) {
    await env.DB.prepare("DELETE FROM devices WHERE token = ?").bind(token).run();
    return;
  }
  const now = deps.now();
  await env.DB.prepare(
    `INSERT INTO devices (token, platform, environment, lang, avalanche_level, avalanche_bulletin, closures, created_at, updated_at)
     VALUES (?1, 'ios', ?2, ?3, ?4, ?5, ?6, ?7, ?7)
     ON CONFLICT (token) DO UPDATE SET environment = excluded.environment, lang = excluded.lang, avalanche_level = excluded.avalanche_level,
       avalanche_bulletin = excluded.avalanche_bulletin, closures = excluded.closures, updated_at = excluded.updated_at`,
  )
    .bind(token, environment, lang(body.lang), on.level ? 1 : 0, on.bulletin ? 1 : 0, on.closures ? 1 : 0, now)
    .run();
}

/** body: { token, environment, lang } – one test notification to this device (to try the setup) */
export async function sendTest(request: Request, env: Env, deps: Deps): Promise<void> {
  if (!pushConfigured(env)) throw new HttpError(503, "push_not_configured");
  const body = await readJSON(request, 4_000);
  const device = { token: parseToken(body.token), environment: body.environment === "production" ? "production" : "sandbox" };
  const l = lang(body.lang);
  const result = await sendPush(device, { ...texts[l].test, kind: "test" }, env, deps);
  if (result !== "sent") throw new HttpError(502, result === "gone" ? "push_token_invalid" : "push_failed");
}

function parseToken(v: unknown): string {
  const token = str(v, 200).toLowerCase();
  if (!/^[0-9a-f]{32,200}$/.test(token)) throw new HttpError(400, "invalid_token");
  return token;
}

// MARK: - The scheduled check

export async function checkAndNotify(env: Env, deps: Deps): Promise<void> {
  if (!pushConfigured(env)) return;
  const now = deps.now();
  const t = local(now, ZONE);
  if (t.hour < 7 || t.hour >= 22) return; // night: keep the state, announce in the morning

  for (const p of providers) {
    try {
      await checkAvalanche(p, now, env, deps);
    } catch (e) {
      logError(`avalanche check ${p}`, e);
    }
  }
  try {
    await checkClosures(now, env, deps);
  } catch (e) {
    logError("closures check", e);
  }
}

async function checkAvalanche(p: Provider, now: number, env: Env, deps: Deps): Promise<void> {
  const list = await fetchBulletins(p, now, deps.fetch);

  // the level valid now
  const level = currentLevel(list, now);
  const levelKey = `aval:${p}:level`;
  const before = await getState<{ level: number | null }>(levelKey, env);
  if (!before) {
    await setState(levelKey, { level }, now, env); // first run: remember, do not announce
  } else if (level !== before.level) {
    await setState(levelKey, { level }, now, env);
    if (level !== null && level >= 1) {
      await notify("avalanche_level", (l) => avalancheLevelMessage(l, p, level, before.level), env, deps);
    }
  }

  // a new publication
  const newest = newestPublication(list);
  const pubKey = `aval:${p}:published`;
  const seen = await getState<{ published: number; day: string }>(pubKey, env);
  if (newest && (!seen || newest.published > seen.published)) {
    const day = ymdLocal(newest.from + 12 * 3_600_000); // a bulletin for "the 14th" may start at 17:00 on the 13th
    await setState(pubKey, { published: newest.published, day }, now, env);
    if (seen && newest.level >= 0) {
      const updated = seen.day === day;
      await notify("avalanche_bulletin", (l) => bulletinMessage(l, p, newest.from + 12 * 3_600_000, newest.level, updated), env, deps);
    }
  }
}

interface Period {
  start: string; // MM-DD
  end: string;
  segments: Record<string, number>;
}
const periods = closuresData as Period[];

async function checkClosures(now: number, env: Env, deps: Deps): Promise<void> {
  const t = local(now, ZONE);
  const md = (ms: number) => {
    const x = local(ms, ZONE);
    return `${String(x.month).padStart(2, "0")}-${String(x.day).padStart(2, "0")}`;
  };
  // the evening before the start
  if (t.hour >= 18) {
    const tomorrow = md(now + DAY);
    const starting = periods.filter((p) => p.start === tomorrow);
    const key = `closure:start:${tomorrow}:${t.year}`;
    if (starting.length > 0 && !(await getState(key, env))) {
      await setState(key, true, now, env);
      const ends = [...new Set(starting.map((p) => p.end))].sort((a, b) => endOrder(b) - endOrder(a));
      await notify("closures", (l) => closureStartMessage(l, sides(starting), ends, t.year), env, deps);
    }
  }
  // the morning after the end
  if (t.hour >= 8) {
    const yesterday = md(now - DAY);
    const ended = periods.filter((p) => p.end === yesterday);
    const key = `closure:end:${yesterday}:${t.year}`;
    if (ended.length > 0 && !(await getState(key, env))) {
      await setState(key, true, now, env);
      await notify("closures", (l) => closureEndMessage(l, sides(ended)), env, deps);
    }
  }
}

/** a closure that ends in spring ends "later" than one in autumn would – order ends within the season */
function endOrder(md: string): number {
  const [m, d] = md.split("-").map(Number) as [number, number];
  return (m < 8 ? m + 12 : m) * 100 + d;
}

function sides(list: Period[]): "SK" | "PL" | "both" {
  const sk = list.some((p) => (p.segments.SK ?? 0) > 0), pl = list.some((p) => (p.segments.PL ?? 0) > 0);
  return sk && pl ? "both" : pl ? "PL" : "SK";
}

// MARK: - Sending

const columns: Record<Topic, string> = { avalanche_level: "avalanche_level", avalanche_bulletin: "avalanche_bulletin", closures: "closures" };

async function notify(topic: Topic, message: (l: Lang) => Message, env: Env, deps: Deps): Promise<void> {
  const rows = await env.DB.prepare(`SELECT token, environment, lang FROM devices WHERE ${columns[topic]} = 1`).all<{ token: string; environment: string; lang: string }>();
  const gone: string[] = [];
  const queue = [...rows.results];
  const worker = async () => {
    for (let d = queue.shift(); d; d = queue.shift()) {
      const r = await sendPush(d, message(lang(d.lang)), env, deps);
      if (r === "gone") gone.push(d.token);
    }
  };
  await Promise.all(Array.from({ length: Math.min(8, queue.length) }, worker));
  for (const token of gone) await env.DB.prepare("DELETE FROM devices WHERE token = ?").bind(token).run();
  console.log(JSON.stringify({ message: "notified", topic, devices: rows.results.length, gone: gone.length }));
}

async function getState<T>(key: string, env: Env): Promise<T | null> {
  const v = await env.DB.prepare("SELECT value FROM notify_state WHERE key = ?").bind(key).first<string>("value");
  return v === null ? null : (JSON.parse(v) as T);
}

async function setState(key: string, value: unknown, now: number, env: Env): Promise<void> {
  await env.DB.prepare("INSERT INTO notify_state (key, value, updated_at) VALUES (?, ?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at")
    .bind(key, JSON.stringify(value), now)
    .run();
}

function ymdLocal(ms: number): string {
  const x = local(ms, ZONE);
  return `${x.year}-${x.month}-${x.day}`;
}

// MARK: - Texts (cs / sk / pl – the names of the levels as in the app)

const levelNames: Record<Lang, string[]> = {
  cs: ["bez sněhu", "nízké", "mírné", "značné", "vysoké", "velmi vysoké"],
  sk: ["bez snehu", "nízke", "mierne", "zvýšené", "vysoké", "veľmi vysoké"],
  pl: ["brak śniegu", "niski", "umiarkowany", "znaczny", "wysoki", "bardzo wysoki"],
};
const sideName: Record<Lang, Record<Provider, string>> = {
  cs: { hzs: "slovenské straně", topr: "polské straně" },
  sk: { hzs: "slovenskej strane", topr: "poľskej strane" },
  pl: { hzs: "słowackiej stronie", topr: "polskiej stronie" },
};
const providerName: Record<Lang, Record<Provider, string>> = {
  cs: { hzs: "HZS (slovenská strana)", topr: "TOPR (polská strana)" },
  sk: { hzs: "HZS (slovenská strana)", topr: "TOPR (poľská strana)" },
  pl: { hzs: "HZS (strona słowacka)", topr: "TOPR (strona polska)" },
};

function lv(l: Lang, n: number): string {
  return n >= 1 ? `${n} – ${levelNames[l][n]}` : levelNames[l][0]!;
}

export function avalancheLevelMessage(l: Lang, p: Provider, level: number, before: number | null): Message {
  const prev = before !== null && before >= 0 ? lv(l, before) : null;
  const m = {
    cs: { title: `Lavinové nebezpečí: stupeň ${lv(l, level)}`, body: `Na ${sideName.cs[p]} Tater platí stupeň ${lv(l, level)}${prev ? ` (předtím ${prev})` : ""}.` },
    sk: { title: `Lavínové nebezpečenstvo: stupeň ${lv(l, level)}`, body: `Na ${sideName.sk[p]} Tatier platí stupeň ${lv(l, level)}${prev ? ` (predtým ${prev})` : ""}.` },
    pl: { title: `Zagrożenie lawinowe: stopień ${lv(l, level)}`, body: `Po ${sideName.pl[p]} Tatr obowiązuje stopień ${lv(l, level)}${prev ? ` (wcześniej ${prev})` : ""}.` },
  }[l];
  return { ...m, kind: "avalanche", collapseId: `aval-level-${p}` };
}

export function bulletinMessage(l: Lang, p: Provider, dayMs: number, level: number, updated: boolean): Message {
  const day = new Intl.DateTimeFormat(l, { weekday: "long", day: "numeric", month: "numeric", timeZone: ZONE }).format(new Date(dayMs));
  const Day = day.charAt(0).toUpperCase() + day.slice(1);
  const m = {
    cs: { title: `${updated ? "Aktualizovaná" : "Nová"} lavinová předpověď – ${providerName.cs[p]}`, body: `${Day}: ${level >= 1 ? `nejvýše stupeň ${lv(l, level)}` : lv(l, level)}. Ťukni pro celou předpověď.` },
    sk: { title: `${updated ? "Aktualizovaná" : "Nová"} lavínová predpoveď – ${providerName.sk[p]}`, body: `${Day}: ${level >= 1 ? `najviac stupeň ${lv(l, level)}` : lv(l, level)}. Ťukni pre celú predpoveď.` },
    pl: { title: `${updated ? "Zaktualizowana" : "Nowa"} prognoza lawinowa – ${providerName.pl[p]}`, body: `${Day}: ${level >= 1 ? `najwyżej stopień ${lv(l, level)}` : lv(l, level)}. Dotknij, aby zobaczyć całą prognozę.` },
  }[l];
  return { ...m, kind: "avalanche", collapseId: `aval-bulletin-${p}` };
}

function endText(l: Lang, md: string, year: number): string {
  const [m, d] = md.split("-").map(Number) as [number, number];
  const y = m < 8 ? year + 1 : year;
  return new Intl.DateTimeFormat(l, { day: "numeric", month: "long", timeZone: "UTC" }).format(new Date(Date.UTC(y, m - 1, d)));
}

const sidesText: Record<Lang, Record<"SK" | "PL" | "both", string>> = {
  cs: { SK: "slovenské", PL: "polské", both: "slovenské i polské" },
  sk: { SK: "slovenskej", PL: "poľskej", both: "slovenskej aj poľskej" },
  pl: { SK: "słowackiej", PL: "polskiej", both: "słowackiej i polskiej" },
};

export function closureStartMessage(l: Lang, s: "SK" | "PL" | "both", ends: string[], year: number): Message {
  const [last, ...earlier] = ends.map((e) => endText(l, e, year));
  const also = earlier.length > 0 ? earlier.join(", ") : null;
  const m = {
    cs: { title: "Zítra začíná zimní uzávěra chodníků", body: `Na ${sidesText.cs[s]} straně budou vybrané chodníky zavřené do ${last}${also ? `, některé do ${also}` : ""}. V mapě jsou označené.` },
    sk: { title: "Zajtra začína zimná uzávera chodníkov", body: `Na ${sidesText.sk[s]} strane budú vybrané chodníky zatvorené do ${last}${also ? `, niektoré do ${also}` : ""}. V mape sú označené.` },
    pl: { title: "Jutro zaczyna się zimowe zamknięcie szlaków", body: `Po ${sidesText.pl[s]} stronie wybrane szlaki będą zamknięte do ${last}${also ? `, niektóre do ${also}` : ""}. Na mapie są oznaczone.` },
  }[l];
  return { ...m, kind: "closures" };
}

export function closureEndMessage(l: Lang, s: "SK" | "PL" | "both"): Message {
  const m = {
    cs: { title: "Zimní uzávěra chodníků skončila", body: `Vybrané chodníky na ${sidesText.cs[s]} straně jsou od dneška otevřené. Před túrou si ověř aktuální stav u správy parku (TANAP, TPN).` },
    sk: { title: "Zimná uzávera chodníkov sa skončila", body: `Vybrané chodníky na ${sidesText.sk[s]} strane sú od dnes otvorené. Pred túrou si over aktuálny stav u správy parku (TANAP, TPN).` },
    pl: { title: "Zimowe zamknięcie szlaków się skończyło", body: `Wybrane szlaki po ${sidesText.pl[s]} stronie są od dziś otwarte. Przed wyjściem sprawdź aktualne komunikaty parku (TANAP, TPN).` },
  }[l];
  return { ...m, kind: "closures" };
}

const texts: Record<Lang, { test: { title: string; body: string } }> = {
  cs: { test: { title: "Upozornění fungují", body: "Takhle ti appka dá vědět o lavinách a uzávěrách chodníků." } },
  sk: { test: { title: "Upozornenia fungujú", body: "Takto ti aplikácia dá vedieť o lavínach a uzáverách chodníkov." } },
  pl: { test: { title: "Powiadomienia działają", body: "Tak aplikacja da ci znać o lawinach i zamknięciach szlaków." } },
};
