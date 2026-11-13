// Sync of saved routes. The apps keep their routes on the device; with an account they push the
// changed ones and pull the changes made on the user's other devices.

import { HttpError, int, readJSON, str, type Deps } from "./util";

export const limits = {
  body: 4_000_000, // bytes of one request
  changes: 100, // routes pushed in one request (the app sends more in rounds)
  routeBytes: 256_000, // JSON of one route (an imported GPX track has ≤ 400 points ≈ 60 kB)
  routes: 5_000, // routes (incl. deleted ones) of one user
  page: 200, // routes returned in one response
  pageBytes: 4_000_000,
};

export interface RouteOut {
  id: string;
  updatedAt: number;
  deleted: boolean;
  data: unknown;
}

interface RouteRow {
  id: string;
  updated_at: number;
  deleted: number;
  data: string | null;
  rev: number;
}

/**
 * body: { cursor: number, changes: [{ id, updatedAt, deleted?, data? }] }
 * 1. applies the changes – a change wins only if it is newer than what the server has (last writer wins);
 * 2. returns every route changed after `cursor` plus the server's version of each change that lost.
 * Response: { cursor, more, routes } – call again with the new cursor while `more` is true.
 */
export async function syncRoutes(userId: string, request: Request, env: Env, deps: Deps): Promise<{ cursor: number; more: boolean; routes: RouteOut[] }> {
  const body = await readJSON(request, limits.body);
  const cursor = body.cursor === undefined ? 0 : int(body.cursor);
  const raw = body.changes === undefined ? [] : body.changes;
  if (!Array.isArray(raw) || raw.length > limits.changes) throw new HttpError(400, "invalid_changes");

  const now = deps.now();
  const changes = raw.map((c: unknown) => {
    if (typeof c !== "object" || c === null) throw new HttpError(400, "invalid_changes");
    const r = c as Record<string, unknown>;
    const id = str(r.id, 36).toLowerCase();
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(id)) throw new HttpError(400, "invalid_id");
    // a clock far in the future would make the change win forever
    const updatedAt = Math.min(int(r.updatedAt), now + 5 * 60_000);
    const deleted = r.deleted === true;
    let data: string | null = null;
    if (!deleted) {
      if (typeof r.data !== "object" || r.data === null || Array.isArray(r.data)) throw new HttpError(400, "invalid_data");
      data = JSON.stringify(r.data);
      if (data.length > limits.routeBytes) throw new HttpError(413, "route_too_large");
    }
    return { id, updatedAt, deleted, data };
  });
  if (new Set(changes.map((c) => c.id)).size !== changes.length) throw new HttpError(400, "duplicate_id");

  let lostRows: RouteRow[] = [];
  if (changes.length > 0) {
    const stored = (await env.DB.prepare("SELECT COUNT(*) AS n FROM routes WHERE user_id = ?").bind(userId).first<number>("n")) ?? 0;
    if (stored + changes.filter((c) => !c.deleted).length > limits.routes) throw new HttpError(413, "too_many_routes");

    const nextRev = "(SELECT COALESCE(MAX(rev), 0) + 1 FROM routes WHERE user_id = ?1)";
    const statements = changes.map((c) =>
      c.deleted
        ? // a delete of a route the server never had is ignored
          env.DB.prepare(`UPDATE routes SET deleted = 1, data = NULL, updated_at = ?3, rev = ${nextRev} WHERE user_id = ?1 AND id = ?2 AND updated_at < ?3`).bind(
            userId,
            c.id,
            c.updatedAt,
          )
        : env.DB.prepare(
            `INSERT INTO routes (user_id, id, updated_at, deleted, data, rev) VALUES (?1, ?2, ?3, 0, ?4, ${nextRev})
             ON CONFLICT (user_id, id) DO UPDATE SET updated_at = excluded.updated_at, deleted = 0, data = excluded.data, rev = excluded.rev
             WHERE excluded.updated_at > routes.updated_at`,
          ).bind(userId, c.id, c.updatedAt, c.data),
    );
    const results = await env.DB.batch(statements); // one transaction, statements in order
    const lost = changes.filter((_, i) => (results[i]?.meta.changes ?? 0) === 0).map((c) => c.id);
    lostRows = await rowsByID(userId, lost, env);
  }

  const page = await env.DB.prepare("SELECT id, updated_at, deleted, data, rev FROM routes WHERE user_id = ? AND rev > ? ORDER BY rev LIMIT ?")
    .bind(userId, cursor, limits.page + 1)
    .all<RouteRow>();
  let more = page.results.length > limits.page;
  const kept: RouteRow[] = [];
  let bytes = 0;
  for (const r of page.results.slice(0, limits.page)) {
    bytes += r.data?.length ?? 0;
    if (kept.length > 0 && bytes > limits.pageBytes) {
      more = true;
      break;
    }
    kept.push(r);
  }
  const next = kept.at(-1)?.rev ?? cursor;
  const seen = new Set(kept.map((r) => r.id));
  const routes = [...kept, ...lostRows.filter((r) => !seen.has(r.id))].map(
    (r): RouteOut => ({ id: r.id, updatedAt: r.updated_at, deleted: r.deleted === 1, data: r.data === null ? null : JSON.parse(r.data) }),
  );
  return { cursor: next, more, routes };
}

/** D1 allows 100 bound parameters per query → in chunks */
async function rowsByID(userId: string, ids: string[], env: Env): Promise<RouteRow[]> {
  const out: RouteRow[] = [];
  for (let i = 0; i < ids.length; i += 90) {
    const chunk = ids.slice(i, i + 90);
    const res = await env.DB.prepare(`SELECT id, updated_at, deleted, data, rev FROM routes WHERE user_id = ? AND id IN (${chunk.map(() => "?").join(",")})`)
      .bind(userId, ...chunk)
      .all<RouteRow>();
    out.push(...res.results);
  }
  return out;
}
