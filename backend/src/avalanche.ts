// Avalanche bulletins of the Tatras (EAWS CAAML v6 JSON) – the same files the app reads:
// Slovakia: HZS Stredisko lavínovej prevencie (static.laviny.sk), Poland: TOPR (static.avalanche.report).

export type Provider = "hzs" | "topr";
export const providers: Provider[] = ["hzs", "topr"];

const regions: Record<Provider, string[]> = { hzs: ["SK-01", "SK-02", "SK-03"], topr: ["PL-12"] };

export function bulletinURL(p: Provider, day: string): string {
  return p === "topr"
    ? `https://static.avalanche.report/eaws_bulletins/${day}/${day}-PL-12.json`
    : `https://static.laviny.sk/bulletins/${day}/${day}_SK_sk_CAAMLv6_2022.json`;
}

export interface Bulletin {
  id: string;
  published: number; // ms
  from: number;
  to: number;
  regions: string[];
  /** highest danger level: 1–5, 0 = no snow, -1 = no rating */
  level: number;
}

const levels: Record<string, number> = { low: 1, moderate: 2, considerable: 3, high: 4, very_high: 5, no_snow: 0, no_rating: -1 };

/** Tatra bulletins of one CAAML document */
export function parse(doc: unknown, p: Provider): Bulletin[] {
  const list = (doc as { bulletins?: unknown[] })?.bulletins;
  if (!Array.isArray(list)) return [];
  const out: Bulletin[] = [];
  for (const raw of list) {
    const b = raw as Record<string, any>;
    const regs = (Array.isArray(b.regions) ? b.regions : []).map((r: any) => String(r?.regionID ?? "")).filter((r: string) => regions[p].includes(r));
    const from = caamlTime(b.validTime?.startTime), to = caamlTime(b.validTime?.endTime);
    if (regs.length === 0 || from === null || to === null) continue;
    const ratings = Array.isArray(b.dangerRatings) ? b.dangerRatings : [];
    const level = Math.max(-1, ...ratings.map((r: any) => levels[String(r?.mainValue ?? "")] ?? -1));
    out.push({ id: String(b.bulletinID ?? `${p}-${from}`), published: caamlTime(b.publicationTime) ?? from, from, to, regions: regs, level });
  }
  return out;
}

/** CAAML times: with a zone (HZS) or without one (TOPR: local time in Poland) */
export function caamlTime(s: unknown): number | null {
  if (typeof s !== "string" || s.length < 16) return null;
  if (/[zZ]$|[+-]\d\d:?\d\d$/.test(s)) {
    const t = Date.parse(s);
    return Number.isNaN(t) ? null : t;
  }
  const m = s.match(/^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d)(?::(\d\d))?/);
  if (!m) return null;
  return zonedToUTC(+m[1]!, +m[2]!, +m[3]!, +m[4]!, +m[5]!, +(m[6] ?? 0), "Europe/Warsaw");
}

/** wall-clock time in a zone → epoch ms */
export function zonedToUTC(y: number, mo: number, d: number, h: number, mi: number, s: number, zone: string): number {
  const guess = Date.UTC(y, mo - 1, d, h, mi, s);
  const first = guess - offset(guess, zone);
  return guess - offset(first, zone);
}

function offset(t: number, zone: string): number {
  const p = local(t, zone);
  return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) - Math.floor(t / 1000) * 1000;
}

export interface LocalTime {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
  second: number;
}

export function local(t: number, zone: string): LocalTime {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: zone, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date(t));
  const get = (type: string) => Number(parts.find((x) => x.type === type)?.value ?? 0);
  return { year: get("year"), month: get("month"), day: get("day"), hour: get("hour"), minute: get("minute"), second: get("second") };
}

export function ymd(t: number, zone: string): string {
  const p = local(t, zone);
  return `${p.year}-${String(p.month).padStart(2, "0")}-${String(p.day).padStart(2, "0")}`;
}

/** the files to read now: today and tomorrow in Poland / Slovakia */
export function days(now: number): string[] {
  return [ymd(now, "Europe/Warsaw"), ymd(now + 86_400_000, "Europe/Warsaw")];
}

/** the bulletins valid now – per region the newest one – and their highest level (null = none valid) */
export function currentLevel(list: Bulletin[], now: number): number | null {
  const valid = list.filter((b) => b.from <= now && now < b.to);
  if (valid.length === 0) return null;
  let max = -1;
  for (const region of new Set(valid.flatMap((b) => b.regions))) {
    const newest = valid.filter((b) => b.regions.includes(region)).sort((a, b) => b.published - a.published)[0]!;
    max = Math.max(max, newest.level);
  }
  return max;
}

/** the newest publication: its time, the day it is for and its highest level */
export function newestPublication(list: Bulletin[]): { published: number; from: number; level: number } | null {
  if (list.length === 0) return null;
  const published = Math.max(...list.map((b) => b.published));
  const batch = list.filter((b) => b.published === published);
  return { published, from: Math.min(...batch.map((b) => b.from)), level: Math.max(...batch.map((b) => b.level)) };
}

/** both days' files of a provider (a missing file = no bulletin yet) */
export async function fetchBulletins(p: Provider, now: number, fetcher: typeof fetch): Promise<Bulletin[]> {
  const out: Bulletin[] = [];
  for (const day of days(now)) {
    const res = await fetcher(bulletinURL(p, day), { headers: { "User-Agent": "tatry-api (avalanche notifications)" } });
    if (res.status === 404) continue;
    if (!res.ok) throw new Error(`${p} ${day}: HTTP ${res.status}`);
    out.push(...parse(await res.json(), p));
  }
  const seen = new Set<string>();
  return out.filter((b) => (seen.has(b.id + b.published) ? false : (seen.add(b.id + b.published), true)));
}
