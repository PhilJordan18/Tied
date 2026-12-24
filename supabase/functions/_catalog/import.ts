// #32 slice 2: a TMDB title becomes Tied rows, through one SQL call that only
// the service role may make (plan revision 6, issue #32). TMDB is read here;
// ordinals, mappings and every renumbering rule live in `catalog_import_work`.

import { Failure, type Upstream, upstream } from "./tmdb.ts";

// deno-lint-ignore no-explicit-any
type Json = any;

export type Ref = { kind: "tv" | "movie"; id: string };

/** TMDB allows 20 items per `append_to_response`; one goes to translations. */
const APPEND = 20;
export const MAX_SEASONS = 60;
export const MAX_EPISODES = 3000;

const seasonKey = (n: number) => `season/${n}`;
const hasEpisodes = (s: Json) => Array.isArray(s?.episodes);
const str = (v: unknown) => (typeof v === "string" && v ? v : null);
/** The SQL function refuses a blank title or one over 500 characters: a TMDB
 * editing mistake becomes "no title" here instead of a refused import. */
const MAX_TITLE = 500;
const title = (v: unknown) => {
  const t = str(v)?.trim();
  return t && t.length <= MAX_TITLE ? t : null;
};
/** Same pattern as the SQL check: a poster is a file name, never an address. */
const poster = (v: unknown) => {
  const p = str(v);
  return p && /^\/[A-Za-z0-9._-]{1,100}$/.test(p) ? p : null;
};
const int = (v: unknown) => (Number.isInteger(v) ? v as number : null);

/** Reads a title in as few requests as possible (plan §2). */
export async function read(get: (path: string) => Promise<Json>, ref: Ref) {
  if (ref.kind === "movie") {
    const work = await get(
      `/movie/${ref.id}?language=en-US&append_to_response=translations`,
    );
    if (work?.adult === true) throw new Failure("not_found");
    return { work, seasons: new Map<number, Json>() };
  }
  const first = Array.from({ length: APPEND - 1 }, (_, n) => n);
  const work = await get(
    `/tv/${ref.id}?language=en-US&append_to_response=translations,${
      first.map(seasonKey).join(",")
    }`,
  );
  if (work?.adult === true) throw new Failure("not_found");
  const listed: number[] = (work?.seasons ?? [])
    .map((s: Json) => s?.season_number)
    .filter((n: unknown) => Number.isInteger(n) && (n as number) >= 0);
  if (
    listed.length > MAX_SEASONS ||
    (int(work?.number_of_episodes) ?? 0) > MAX_EPISODES
  ) {
    throw new Failure("too_large");
  }

  const seasons = new Map<number, Json>();
  // A season without its episode list (an error object, say) is not taken:
  // it is read on its own, and the import fails if it is still not there.
  const take = (b: Json) => {
    for (const n of listed) {
      if (hasEpisodes(b?.[seasonKey(n)])) seasons.set(n, b[seasonKey(n)]);
    }
  };
  const one = async (n: number) => {
    const s = await get(`/tv/${ref.id}/season/${n}?language=en-US`);
    if (!hasEpisodes(s)) throw new Failure("upstream_unavailable");
    seasons.set(n, s);
  };
  take(work);

  // Seasons the first request did not ask for go 20 per request, together.
  // A season it asked for but did not get means `season/N` was not honoured
  // (undocumented): those are read one by one.
  const asked = new Set(first);
  const later = listed.filter((n) => !seasons.has(n) && !asked.has(n));
  const chunks: number[][] = [];
  for (let i = 0; i < later.length; i += APPEND) {
    chunks.push(later.slice(i, i + APPEND));
  }
  await Promise.all([
    ...chunks.map(async (c) =>
      take(
        await get(
          `/tv/${ref.id}?language=en-US&append_to_response=${
            c.map(seasonKey).join(",")
          }`,
        ),
      )
    ),
    ...listed.filter((n) => !seasons.has(n) && asked.has(n)).map(one),
  ]);
  await Promise.all(listed.filter((n) => !seasons.has(n)).map(one));
  return { work, seasons };
}

function frenchTitle(work: Json, field: "name" | "title") {
  const all: Json[] = work?.translations?.translations ?? [];
  const fr = all.find((t) => t?.iso_639_1 === "fr" && t?.iso_3166_1 === "FR") ??
    all.find((t) => t?.iso_639_1 === "fr");
  return title(fr?.data?.[field]);
}

const byNumber = (season: Json): Json[] =>
  [...(season?.episodes ?? [])]
    // TMDB sometimes numbers an extra 0; Tied numbers start at 1, so it is
    // left out, like an unaired episode (agreed with Infrastructure, #32).
    .filter((e) => Number.isInteger(e?.episode_number) && e.episode_number >= 1)
    .sort((a, b) => a.episode_number - b.episode_number);

/** The payload `catalog_import_work` takes (plan, "Contract"). Only aired
 * episodes; an undated regular episode only when a later one has aired. */
export function toPayload(
  ref: Ref,
  work: Json,
  seasons: Map<number, Json>,
  now: Date,
) {
  const today = now.toISOString().slice(0, 10);
  const aired = (d: unknown) => str(d) !== null && (d as string) <= today;
  const head = {
    provider: "tmdb",
    external_kind: ref.kind,
    external_id: ref.id,
    fetched_at: now.toISOString(),
  };

  if (ref.kind === "movie") {
    const name = title(work?.title) ?? title(work?.original_title);
    // Not released yet: there is nothing to watch, so nothing to import.
    if (!name || !aired(work?.release_date)) throw new Failure("not_found");
    return {
      ...head,
      work: {
        kind: "film",
        title: name,
        title_fr: frenchTitle(work, "title"),
        original_title: title(work?.original_title),
        first_date: work.release_date,
        poster_path: poster(work?.poster_path),
        airing: false,
      },
      segments: [],
      episodes: [{
        kind: "film",
        runtime_minutes: int(work?.runtime),
        air_date: work.release_date,
      }],
    };
  }

  const name = title(work?.name) ?? title(work?.original_name);
  if (!name) throw new Failure("not_found");
  const numbers = [...seasons.keys()].sort((a, b) => a - b);
  // A season's own answer carries `_id`, not its TMDB id (seen 2026-12-24):
  // the id comes from the series' list of seasons.
  const seasonId = (n: number) => {
    const id = (work?.seasons ?? []).find((s: Json) => s?.season_number === n)
      ?.id;
    if (!Number.isInteger(id)) throw new Failure("upstream_unavailable");
    return String(id);
  };

  // Walk the regular episodes backwards: an undated one is kept only when a
  // later one has aired (plan §6.3).
  const regular = numbers.filter((n) => n > 0).flatMap((n) =>
    byNumber(seasons.get(n))
  );
  const kept = new Set<Json>();
  let laterAired = false;
  for (let i = regular.length - 1; i >= 0; i--) {
    const d = regular[i].air_date;
    if (aired(d)) {
      kept.add(regular[i]);
      laterAired = true;
    } else if (str(d) === null && laterAired) kept.add(regular[i]);
  }

  const segments: Json[] = [];
  const episodes: Json[] = [];
  const episode = (
    e: Json,
    kind: string,
    season: number,
    part: number | null,
  ) =>
    episodes.push({
      external_id: String(e.id),
      kind,
      season_number: season,
      part_number: part,
      episode_number: e.episode_number,
      air_date: str(e.air_date),
      runtime_minutes: int(e.runtime),
    });

  for (const n of numbers) {
    const season = seasons.get(n);
    if (n === 0) {
      // TMDB reorders season 0: specials are never split and never undated.
      const specials = byNumber(season).filter((e) => aired(e.air_date));
      if (!specials.length) continue;
      segments.push({
        season_number: 0,
        part_number: null,
        external_id: seasonId(0),
      });
      for (const e of specials) episode(e, "special", 0, null);
      continue;
    }
    const eps = byNumber(season).filter((e) => kept.has(e));
    if (!eps.length) continue;
    // A `mid_season` episode ends its part; the next part exists only once an
    // episode follows it.
    let part = 1;
    const parts = eps.map((e) => {
      const p = part;
      if (e.episode_type === "mid_season") part++;
      return p;
    });
    const count = parts[parts.length - 1];
    for (let p = 1; p <= count; p++) {
      segments.push({
        season_number: n,
        part_number: count > 1 ? p : null,
        // `external_mappings` is unique: only part 1 carries the season.
        ...(p === 1 ? { external_id: seasonId(n) } : {}),
      });
    }
    eps.forEach((e, i) =>
      episode(e, "regular", n, count > 1 ? parts[i] : null)
    );
  }
  if (episodes.length > MAX_EPISODES) throw new Failure("too_large");

  return {
    ...head,
    work: {
      kind: "series",
      title: name,
      title_fr: frenchTitle(work, "name"),
      original_title: title(work?.original_name),
      first_date: str(work?.first_air_date),
      poster_path: poster(work?.poster_path),
      airing: work?.in_production === true ||
        !["Ended", "Canceled"].includes(work?.status),
    },
    segments,
    episodes,
  };
}

/** A call to a SQL function. Throws `DbRefusal` with the refusal's code. */
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<Json>;

export class DbRefusal extends Error {
  constructor(readonly code: string) {
    super(code);
  }
}

const DB_TIMEOUT_MS = 2000;

/** Through PostgREST, with the service role key from the function's own
 * environment. The key is never in an answer or a log. */
export function postgrest(url: string, key: string, f: typeof fetch): Rpc {
  return async (fn, args) => {
    let res: Response;
    try {
      res = await f(`${url}/rest/v1/rpc/${fn}`, {
        method: "POST",
        headers: {
          apikey: key,
          Authorization: `Bearer ${key}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(args),
        signal: AbortSignal.timeout(DB_TIMEOUT_MS),
        // The service role key must never follow a redirect.
        redirect: "error",
      });
    } catch {
      throw new DbRefusal("unreachable");
    }
    const body = await res.json().catch(() => null);
    // Each refusal's message starts with its code (plan, "Refusals").
    if (!res.ok) {
      throw new DbRefusal(
        /^[a-z_]+/.exec(String(body?.message ?? ""))?.[0] ?? "error",
      );
    }
    return body;
  };
}

export type ImportResult = {
  work_id: string;
  created: boolean;
  locked_difference?: boolean;
  /** A known work TMDB renumbered: nothing was written, the issue is
   * recorded by the SQL function, and the stored work opens (plan rev. 7). */
  renumbered?: boolean;
};

/** Reads the title and writes it in one transaction. Answers in the
 * function's own codes. */
export async function importRef(
  deps: Upstream & { rpc: Rpc },
  ref: Ref,
  now: Date,
  /** Epoch ms after which nothing may be written: a write that could still
   * commit after the caller got `upstream_timeout` is not started. */
  deadline?: number,
): Promise<ImportResult> {
  const { work, seasons } = await read(
    async (path) => (await upstream(deps, path)).body,
    ref,
  );
  const payload = toPayload(ref, work, seasons, now);
  if (deadline !== undefined && deadline - Date.now() < DB_TIMEOUT_MS) {
    throw new Failure("upstream_timeout");
  }
  try {
    const r = await deps.rpc("catalog_import_work", { payload });
    if (typeof r?.work_id !== "string") throw new DbRefusal("error");
    return r;
  } catch (e) {
    const code = e instanceof DbRefusal ? e.code : "error";
    // A renumbering waits for Philippe: the work is known but cannot change.
    if (code === "catalog_renumbered") throw new Failure("under_review");
    // A payload the database refuses is a defect here, not the caller's.
    if (code === "catalog_payload_invalid") throw new Failure("misconfigured");
    throw new Failure("upstream_unavailable");
  }
}
