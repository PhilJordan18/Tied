// Catalog access layer of #32. Slice 1: a server-side proxy to TMDB that
// stores nothing. Slice 2: `import`, which turns a title into Tied rows.
// Contract: docs/catalog/access-layer.md.

import { Failure, STATUS, type Upstream, upstream } from "../_catalog/tmdb.ts";
import { importRef, type Ref, type Rpc } from "../_catalog/import.ts";
export { UPSTREAM_TIMEOUT_MS } from "../_catalog/tmdb.ts";

export type Deps = Upstream & {
  log?: (line: string) => void;
  /** SQL calls with the service role. Every request asks it whether the
   * caller's account is active, so nothing is served without it. */
  rpc?: Rpc;
  /** Tests only. */
  now?: () => Date;
  importBudgetMs?: number;
};

/** The whole `import` answers within 5 s on the server, so the client's 8 s
 * still leaves room for one retry (plan §2). */
export const IMPORT_BUDGET_MS = 5000;
/** An airing work opened from Tied is read again after a day (plan §4). */
const AIRING_REFRESH_MS = 24 * 3600 * 1000;
const MAX_BODY = 1024;

const IMAGES = "https://image.tmdb.org/t/p/w342";
// Title languages, not countries: TMDB has no fr-CA titles and falls back to
// the original (observed 2026-12-22). Country belongs to availability (#35).
const LANGUAGES = new Set(["en-US", "fr-FR"]);
const MAX_QUERY = 100;
const ANIMATION_GENRE = 16;

export const ATTRIBUTION = {
  source: "TMDB",
  notice:
    "This product uses the TMDB API but is not endorsed or certified by TMDB.",
  link: "https://www.themoviedb.org",
  logo_rules: "https://www.themoviedb.org/about/logos-attribution",
} as const;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Expose-Headers": "retry-after",
};

function json(body: unknown, status: number, extra: HeadersInit = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json", ...extra },
  });
}

function failure(f: Failure) {
  const extra: Record<string, string> = { "Cache-Control": "no-store" };
  if (f.retryAfter) extra["Retry-After"] = f.retryAfter;
  return json({ error: { code: f.code } }, STATUS[f.code], extra);
}

const ACCOUNT_ID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The caller's account id, or null. The signature is checked by the Supabase
 * gateway (`verify_jwt`, on by default); the legacy anonymous key passes that
 * check, so the role must be `authenticated` here (QA condition 1). */
function caller(req: Request): string | null {
  const auth = req.headers.get("authorization") ?? "";
  const m = /^Bearer ([\w-]+)\.([\w-]+)\.([\w-]+)$/.exec(auth);
  if (!m) return null;
  try {
    const b64 = m[2].replace(/-/g, "+").replace(/_/g, "/");
    const claims = JSON.parse(
      atob(b64.padEnd(Math.ceil(b64.length / 4) * 4, "=")),
    );
    // Anonymous sign-ins also carry role=authenticated; an expired token is
    // refused even if the gateway's check is ever turned off.
    const signedIn = claims?.role === "authenticated" &&
      claims?.is_anonymous !== true &&
      typeof claims?.exp === "number" && claims.exp * 1000 > Date.now();
    if (!signedIn || typeof claims?.sub !== "string") return null;
    return ACCOUNT_ID.test(claims.sub) ? claims.sub : null;
  } catch {
    return null;
  }
}

/** #183: someone blocked loses the catalog at their next request, not when
 * their token ends. Only an exact `true` lets the request through; no answer
 * is a refusal that never signs anyone out (QA conditions 1 and 7). */
async function checkActive(rpc: Rpc, account: string): Promise<void> {
  let active: unknown;
  try {
    active = await rpc("is_active_account", { p_account_id: account });
  } catch {
    throw new Failure("upstream_unavailable");
  }
  if (active === false) throw new Failure("unauthenticated");
  if (active !== true) throw new Failure("upstream_unavailable");
}

type Op =
  | { op: "search"; query: string; language: string }
  | { op: "work"; kind: "tv" | "movie"; id: string; language: string }
  | { op: "season"; id: string; season: number; language: string };

/** Every input is checked before any TMDB address is built (QA condition 3). */
export function parse(url: URL): Op {
  const p = url.searchParams;
  const language = p.get("language") ?? "en-US";
  if (!LANGUAGES.has(language)) throw new Failure("invalid_request");
  const id = p.get("id") ?? "";
  const validId = /^[1-9][0-9]{0,9}$/.test(id);
  switch (p.get("op")) {
    case "search": {
      const query = (p.get("query") ?? "").trim();
      if (!query || query.length > MAX_QUERY) {
        throw new Failure("invalid_request");
      }
      return { op: "search", query, language };
    }
    case "work": {
      const kind = p.get("kind");
      if ((kind !== "tv" && kind !== "movie") || !validId) {
        throw new Failure("invalid_request");
      }
      return { op: "work", kind, id, language };
    }
    case "season": {
      const s = p.get("season") ?? "";
      if (!validId || !/^(0|[1-9][0-9]{0,2})$/.test(s)) {
        throw new Failure("invalid_request");
      }
      return { op: "season", id, season: Number(s), language };
    }
    default:
      throw new Failure("invalid_request");
  }
}

function upstreamPath(o: Op): string {
  const lang = `language=${o.language}`;
  switch (o.op) {
    case "search":
      return `/search/multi?query=${
        encodeURIComponent(o.query)
      }&include_adult=false&${lang}`;
    case "work":
      return `/${o.kind}/${o.id}?${lang}`;
    case "season":
      return `/tv/${o.id}/season/${o.season}?${lang}`;
  }
}

// TMDB ids are opaque and provisional (QA condition 5): never a Tied id.
const ref = (kind: string, id: unknown) => ({
  provider: "tmdb",
  kind,
  id: String(id),
});
const poster = (
  path: unknown,
) => (typeof path === "string" && path ? IMAGES + path : null);
const str = (v: unknown) => (typeof v === "string" && v ? v : null);

// deno-lint-ignore no-explicit-any
type Json = any;

export function project(o: Op, b: Json) {
  switch (o.op) {
    case "search":
      return {
        results: (b.results ?? [])
          .filter((r: Json) =>
            r.media_type === "tv" || r.media_type === "movie"
          )
          .map((r: Json) => ({
            ref: ref(r.media_type, r.id),
            kind: r.media_type === "tv" ? "series" : "film",
            title: str(r.name ?? r.title),
            original_title: str(r.original_name ?? r.original_title),
            date: str(r.first_air_date ?? r.release_date),
            animation: (r.genre_ids ?? []).includes(ANIMATION_GENRE),
            poster_url: poster(r.poster_path),
          })),
      };
    case "work":
      return o.kind === "tv"
        ? {
          ref: ref("tv", b.id),
          kind: "series",
          title: str(b.name),
          original_title: str(b.original_name),
          date: str(b.first_air_date),
          animation: (b.genres ?? []).some((g: Json) =>
            g.id === ANIMATION_GENRE
          ),
          poster_url: poster(b.poster_path),
          seasons: (b.seasons ?? []).map((s: Json) => ({
            ref: ref("season", s.id),
            number: s.season_number,
            title: str(s.name),
            episode_count: s.episode_count,
            date: str(s.air_date),
          })),
        }
        : {
          ref: ref("movie", b.id),
          kind: "film",
          title: str(b.title),
          original_title: str(b.original_title),
          date: str(b.release_date),
          runtime: typeof b.runtime === "number" ? b.runtime : null,
          animation: (b.genres ?? []).some((g: Json) =>
            g.id === ANIMATION_GENRE
          ),
          poster_url: poster(b.poster_path),
        };
    case "season":
      return {
        ref: ref("season", b.id),
        number: b.season_number,
        episodes: (b.episodes ?? []).map((e: Json) => ({
          ref: ref("episode", e.id),
          number: e.episode_number,
          title: str(e.name),
          date: str(e.air_date),
          runtime: typeof e.runtime === "number" ? e.runtime : null,
          type: str(e.episode_type),
        })),
      };
  }
}

type Import = { by: "ref"; ref: Ref } | { by: "work"; workId: string };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** `{ "ref": { "provider": "tmdb", "kind", "id" } }` or `{ "work_id" }`,
 * nothing else. */
export function parseImport(text: string): Import {
  if (text.length > MAX_BODY) throw new Failure("invalid_request");
  let b: Record<string, unknown>;
  try {
    b = JSON.parse(text);
  } catch {
    throw new Failure("invalid_request");
  }
  const keys = b && typeof b === "object" ? Object.keys(b) : [];
  if (keys.length !== 1) throw new Failure("invalid_request");
  if (keys[0] === "work_id") {
    if (typeof b.work_id !== "string" || !UUID.test(b.work_id)) {
      throw new Failure("invalid_request");
    }
    return { by: "work", workId: b.work_id };
  }
  // deno-lint-ignore no-explicit-any
  const r = b.ref as any;
  if (
    keys[0] !== "ref" || !r || typeof r !== "object" ||
    Object.keys(r).length !== 3 || r.provider !== "tmdb" ||
    (r.kind !== "tv" && r.kind !== "movie") ||
    typeof r.id !== "string" || !/^[1-9][0-9]{0,9}$/.test(r.id)
  ) {
    throw new Failure("invalid_request");
  }
  return { by: "ref", ref: { kind: r.kind, id: r.id } };
}

async function runImport(
  deps: Deps & { rpc: Rpc },
  o: Import,
  deadline: number,
) {
  const now = deps.now?.() ?? new Date();
  if (o.by === "ref") return await importRef(deps, o.ref, now, deadline);
  // By Tied work id: the reference is read on the server, since clients
  // cannot read mappings (plan §6.1).
  let row;
  try {
    const r = await deps.rpc("catalog_work_ref", { work_id: o.workId });
    row = Array.isArray(r) ? r[0] : r;
  } catch {
    throw new Failure("upstream_unavailable");
  }
  const kind = row?.external_kind ?? row?.kind;
  const fresh = Date.parse(row?.fetched_at) > now.getTime() - AIRING_REFRESH_MS;
  // Purged, finished or read today: the stored work is what there is.
  if (
    !row || row.airing !== true || fresh ||
    (kind !== "tv" && kind !== "movie") || typeof row.external_id !== "string"
  ) {
    return { work_id: o.workId, created: false };
  }
  return await importRef(
    deps,
    { kind, id: row.external_id },
    now,
    deadline,
  );
}

function withinBudget<T>(ms: number, work: Promise<T>): Promise<T> {
  let timer: number | undefined;
  const late = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new Failure("upstream_timeout")), ms);
  });
  return Promise.race([work, late]).finally(() => clearTimeout(timer));
}

export function createHandler(deps: Deps) {
  const log = deps.log ?? ((line: string) => console.log(line));
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS });
    }
    let op = "-";
    // The account check counts in the time an import is given (QA condition 2).
    const started = Date.now();
    try {
      if (req.method !== "GET" && req.method !== "POST") {
        throw new Failure("invalid_request");
      }
      const account = caller(req);
      if (!account) throw new Failure("unauthenticated");
      if (!deps.rpc) throw new Failure("misconfigured");
      await checkActive(deps.rpc, account);
      if (req.method === "POST") {
        op = "import";
        if (new URL(req.url).searchParams.get("op") !== "import") {
          throw new Failure("invalid_request");
        }
        const o = parseImport(await req.text());
        if (!deps.token) throw new Failure("misconfigured");
        const rpc = deps.rpc;
        const deadline = started + (deps.importBudgetMs ?? IMPORT_BUDGET_MS);
        const r = await withinBudget(
          Math.max(0, deadline - Date.now()),
          runImport({ ...deps, rpc }, o, deadline),
        );
        log(`catalog import 200`);
        // Only the id: `created` would tell whether someone else opened it.
        return json({ data: { work_id: r.work_id } }, 200, {
          "Cache-Control": "no-store",
        });
      }
      const o = parse(new URL(req.url));
      op = o.op;
      if (!deps.token) throw new Failure("misconfigured");
      const { body, maxAge } = await upstream(deps, upstreamPath(o));
      log(`catalog ${op} 200`);
      // Never cached longer than TMDB allows, and only by this caller (QA condition 6).
      const cache = maxAge > 0 ? `private, max-age=${maxAge}` : "no-store";
      return json({ data: project(o, body), attribution: ATTRIBUTION }, 200, {
        "Cache-Control": cache,
      });
    } catch (e) {
      const f = e instanceof Failure ? e : new Failure("upstream_unavailable");
      // Codes only: never the token, a header or an upstream body.
      log(`catalog ${op} ${STATUS[f.code]} ${f.code}`);
      return failure(f);
    }
  };
}
