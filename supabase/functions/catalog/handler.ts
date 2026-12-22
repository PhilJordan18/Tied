// Catalog access layer, slice 1 of #32: a server-side proxy to TMDB that
// stores nothing. Contract: docs/catalog/access-layer.md.

export type Deps = {
  fetch: typeof fetch;
  token: string | undefined;
  log?: (line: string) => void;
  /** Tests only; the default is the budget agreed on #76. */
  timeoutMs?: number;
};

const TMDB = "https://api.themoviedb.org/3";
const IMAGES = "https://image.tmdb.org/t/p/w342";
// Agreed with #76: one attempt, the client owns retries within its 8 s budget.
export const UPSTREAM_TIMEOUT_MS = 2500;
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
  "Access-Control-Allow-Methods": "GET, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Expose-Headers": "retry-after",
};

type Code =
  | "invalid_request"
  | "unauthenticated"
  | "not_found"
  | "quota_exceeded"
  | "upstream_unavailable"
  | "upstream_timeout"
  | "misconfigured";

const STATUS: Record<Code, number> = {
  invalid_request: 400,
  unauthenticated: 401,
  not_found: 404,
  quota_exceeded: 429,
  upstream_unavailable: 503,
  upstream_timeout: 504,
  misconfigured: 500,
};

class Failure extends Error {
  constructor(readonly code: Code, readonly retryAfter?: string) {
    super(code);
  }
}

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

/** Reads the role claim. The signature is checked by the Supabase gateway
 * (`verify_jwt`, on by default); the legacy anonymous key passes that check,
 * so the role must be `authenticated` here (QA condition 1). */
function isAuthenticated(req: Request): boolean {
  const auth = req.headers.get("authorization") ?? "";
  const m = /^Bearer ([\w-]+)\.([\w-]+)\.([\w-]+)$/.exec(auth);
  if (!m) return false;
  try {
    const b64 = m[2].replace(/-/g, "+").replace(/_/g, "/");
    const claims = JSON.parse(
      atob(b64.padEnd(Math.ceil(b64.length / 4) * 4, "=")),
    );
    // Anonymous sign-ins also carry role=authenticated; an expired token is
    // refused even if the gateway's check is ever turned off.
    return claims?.role === "authenticated" && claims?.is_anonymous !== true &&
      typeof claims?.exp === "number" && claims.exp * 1000 > Date.now();
  } catch {
    return false;
  }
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

async function upstream(deps: Deps, path: string) {
  // One deadline for the headers and the body (#76 budget).
  const signal = AbortSignal.timeout(deps.timeoutMs ?? UPSTREAM_TIMEOUT_MS);
  try {
    const res = await deps.fetch(TMDB + path, {
      headers: {
        Authorization: `Bearer ${deps.token}`,
        Accept: "application/json",
      },
      signal,
      // Never let the bearer token follow a redirect.
      redirect: "error",
    });
    if (res.status === 404) throw new Failure("not_found");
    if (res.status === 429) {
      const after = res.headers.get("retry-after") ?? "";
      throw new Failure(
        "quota_exceeded",
        /^\d{1,6}$/.test(after) ? after : undefined,
      );
    }
    if (!res.ok) throw new Failure("upstream_unavailable");
    const maxAge = Number(
      /max-age=(\d+)/.exec(res.headers.get("cache-control") ?? "")?.[1] ?? 0,
    );
    return { body: await res.json(), maxAge };
  } catch (e) {
    if (e instanceof Failure) throw e;
    const name = (e as Error)?.name;
    throw new Failure(
      name === "TimeoutError" || name === "AbortError" || signal.aborted
        ? "upstream_timeout"
        : "upstream_unavailable",
    );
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

export function createHandler(deps: Deps) {
  const log = deps.log ?? ((line: string) => console.log(line));
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS });
    }
    let op = "-";
    try {
      if (req.method !== "GET") throw new Failure("invalid_request");
      if (!isAuthenticated(req)) throw new Failure("unauthenticated");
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
