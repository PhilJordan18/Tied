// `import` (#32 slice 2): mocked TMDB and mocked SQL call, counted. No
// network, no real token, no real key.
import { createHandler, IMPORT_BUDGET_MS } from "./handler.ts";
import {
  DbRefusal,
  postgrest,
  type Rpc,
  toPayload,
} from "../_catalog/import.ts";
import { Failure } from "../_catalog/tmdb.ts";

const TOKEN = "test-token-6f1d2c9a";
const SERVICE_KEY = "service-key-should-never-leak-3b7e";
const NOW = new Date("2026-12-23T16:00:00Z");
const WORK = "0b6f7f0e-4f4e-4c8a-9a51-2f7b8f0c1d2e";

function eq(actual: unknown, expected: unknown, what = "") {
  const a = JSON.stringify(actual), e = JSON.stringify(expected);
  if (a !== e) throw new Error(`${what}\n  actual:   ${a}\n  expected: ${e}`);
}

function jwt(claims: Record<string, unknown>) {
  const b64 = (o: unknown) =>
    btoa(JSON.stringify(o)).replace(/=+$/, "").replace(/\+/g, "-").replace(
      /\//g,
      "_",
    );
  return `Bearer ${b64({ alg: "HS256" })}.${b64(claims)}.c2ln`;
}
const EXP = Math.floor(Date.now() / 1000) + 3600;
const ACCOUNT = "6f1d2c9a-0000-4000-8000-000000000001";
const USER = jwt({ role: "authenticated", sub: ACCOUNT, exp: EXP });
const ANON = jwt({ role: "anon", exp: EXP });

// deno-lint-ignore no-explicit-any
type Json = any;

const ep = (id: number, n: number, date: string | null, type = "standard") => ({
  id,
  episode_number: n,
  air_date: date,
  episode_type: type,
  runtime: 24,
});

/** *86*: season 1 in two parts at episode 11, two specials, one unaired. */
function eightySix(): Json {
  return {
    id: 100001,
    name: "86 EIGHTY-SIX",
    original_name: "86 original",
    first_air_date: "2021-04-11",
    poster_path: "/placeholder.jpg",
    status: "Ended",
    in_production: false,
    adult: false,
    number_of_episodes: 23,
    seasons: [{ season_number: 0, id: 200000 }, {
      season_number: 1,
      id: 200001,
    }],
    translations: {
      translations: [
        { iso_639_1: "fr", iso_3166_1: "CA", data: { name: "Mauvais pays" } },
        {
          iso_639_1: "fr",
          iso_3166_1: "FR",
          data: { name: "86 : version fr" },
        },
      ],
    },
    // As TMDB sends them: a season's own answer has `_id`, not `id`.
    "season/0": {
      _id: "5f0000000000000000000000",
      episodes: [ep(300901, 2, "2099-01-01"), ep(300900, 1, "2021-07-01")],
    },
    "season/1": {
      _id: "5f0000000000000000000001",
      episodes: Array.from(
        { length: 23 },
        (_, i) =>
          ep(
            300001 + i,
            i + 1,
            "2021-05-01",
            i === 10 ? "mid_season" : "standard",
          ),
      ),
    },
  };
}

/** A series with [count] seasons of one aired episode each. */
function longSeries(count: number): Json {
  const w: Json = {
    id: 100002,
    name: "Long",
    status: "Returning Series",
    in_production: true,
    seasons: Array.from(
      { length: count },
      (_, i) => ({ season_number: i + 1, id: 210000 + i }),
    ),
    number_of_episodes: count,
  };
  for (let n = 1; n <= count; n++) {
    w[`season/${n}`] = {
      id: 210000 + n - 1,
      episodes: [ep(310000 + n, 1, "2020-01-01")],
    };
  }
  return w;
}

type Tmdb = {
  works: Record<string, Json>;
  /** TMDB honours `season/N` in append_to_response (undocumented). */
  honoursAppend?: boolean;
  fail?: (path: string) => Response | null;
  delayMs?: number;
};

/** The account check of #183 says yes; every other call goes to [rpc]. */
function active(rpc: Rpc): Rpc {
  return (fn, args) =>
    fn === "is_active_account" ? Promise.resolve(true) : rpc(fn, args);
}

function setup(tmdb: Tmdb, rpc?: Rpc | null) {
  const calls: string[] = [];
  const logs: string[] = [];
  const sql: Array<{ fn: string; args: Json }> = [];
  const defaultRpc: Rpc = (fn, args) => {
    sql.push({ fn, args });
    if (fn === "catalog_import_work") {
      return Promise.resolve({ work_id: WORK, created: true });
    }
    return Promise.resolve(null);
  };
  const fetchTmdb = async (input: string) => {
    const url = new URL(input);
    const path = url.pathname.replace(/^\/3/, "");
    calls.push(path + url.search);
    if (tmdb.delayMs) await new Promise((r) => setTimeout(r, tmdb.delayMs));
    const failed = tmdb.fail?.(path + url.search);
    if (failed) return failed;
    const season = /^\/tv\/(\d+)\/season\/(\d+)$/.exec(path);
    if (season) {
      const s = tmdb.works[season[1]]?.[`season/${season[2]}`];
      return s ? ok(s) : new Response("{}", { status: 404 });
    }
    const m = /^\/(tv|movie)\/(\d+)$/.exec(path);
    const w = m && tmdb.works[m[2]];
    if (!w) return new Response("{}", { status: 404 });
    const append = (url.searchParams.get("append_to_response") ?? "").split(
      ",",
    );
    const body: Json = {};
    for (const [k, v] of Object.entries(w)) {
      if (!k.startsWith("season/")) body[k] = v;
      else if (tmdb.honoursAppend !== false && append.includes(k)) body[k] = v;
    }
    return ok(body);
  };
  const handler = createHandler({
    token: TOKEN,
    log: (l) => logs.push(l),
    fetch: fetchTmdb as unknown as typeof fetch,
    rpc: rpc === null ? undefined : active(rpc ?? defaultRpc),
    now: () => NOW,
  });
  const post = (body: unknown, auth: string | null = USER, op = "import") =>
    handler(
      new Request(`http://local/catalog?op=${op}`, {
        method: "POST",
        headers: auth ? { authorization: auth } : {},
        body: typeof body === "string" ? body : JSON.stringify(body),
      }),
    );
  return { calls, logs, sql, post, handler };
}

const ok = (b: unknown) => new Response(JSON.stringify(b), { status: 200 });
const tv = (id: string) => ({ ref: { provider: "tmdb", kind: "tv", id } });
const read = async (res: Response) => JSON.parse(await res.text());
const payloadOf = (t: { sql: Array<{ fn: string; args: Json }> }) =>
  t.sql.find((c) => c.fn === "catalog_import_work")?.args.payload;

Deno.test("86: one request, season 1 in two parts, aired specials only", async () => {
  const t = setup({ works: { "100001": eightySix() } });
  const res = await t.post(tv("100001"));
  eq(res.status, 200);
  eq(
    await read(res),
    { data: { work_id: WORK } },
    "no created: it would tell who opened what",
  );
  eq(t.calls.length, 1, "one TMDB request");
  eq(
    t.calls[0].includes("append_to_response=translations,season/0,"),
    true,
  );
  const p = payloadOf(t);
  eq(p.external_kind, "tv");
  eq(p.fetched_at, NOW.toISOString());
  eq(p.work, {
    kind: "series",
    title: "86 EIGHTY-SIX",
    title_fr: "86 : version fr",
    original_title: "86 original",
    first_date: "2021-04-11",
    poster_path: "/placeholder.jpg",
    airing: false,
  });
  eq(p.segments, [
    { season_number: 0, part_number: null, external_id: "200000" },
    { season_number: 1, part_number: 1, external_id: "200001" },
    { season_number: 1, part_number: 2 },
  ]);
  const regular = p.episodes.filter((e: Json) => e.kind === "regular");
  eq(regular.length, 23);
  eq(regular[10].part_number, 1, "episode 11 ends part 1");
  eq(regular[11].part_number, 2, "episode 12 starts part 2");
  eq(regular[11].episode_number, 12, "numbers run on across parts");
  eq(
    p.episodes.filter((e: Json) => e.kind === "special").map((e: Json) =>
      e.external_id
    ),
    ["300900"],
    "the unaired special is left out",
  );
  eq("ordinal" in p.episodes[0], false, "ordinals are the database's");
});

Deno.test("only aired episodes; an undated one only before an aired one", () => {
  const w = eightySix();
  const s1 = w["season/1"].episodes;
  s1[2].air_date = null; // before aired ones: kept, undated
  s1[21].air_date = "2026-12-24"; // tomorrow: left out
  s1[22].air_date = null; // nothing aired after it: left out
  const p = toPayload(
    { kind: "tv", id: "100001" },
    w,
    new Map([[1, w["season/1"]]]),
    NOW,
  );
  const numbers = p.episodes.map((e: Json) => e.episode_number);
  eq(numbers.length, 21);
  eq(numbers.includes(3), true);
  eq(p.episodes[2].air_date, null);
  eq(numbers.includes(22) || numbers.includes(23), false);
});

Deno.test("a break appears only once an episode follows it", () => {
  const w = eightySix();
  w["season/1"].episodes = w["season/1"].episodes.slice(0, 11);
  const p = toPayload(
    { kind: "tv", id: "100001" },
    w,
    new Map([[1, w["season/1"]]]),
    NOW,
  );
  eq(p.segments, [{
    season_number: 1,
    part_number: null,
    external_id: "200001",
  }]);
  eq(p.episodes.every((e: Json) => e.part_number === null), true);
});

Deno.test("more than 19 seasons: one more request for the next 20, together", async () => {
  const t = setup({ works: { "100002": longSeries(25) } });
  const res = await t.post(tv("100002"));
  eq(res.status, 200);
  eq(t.calls.length, 2);
  eq(
    t.calls[1].endsWith(
      "append_to_response=season/19,season/20,season/21,season/22,season/23,season/24,season/25",
    ),
    true,
    t.calls[1],
  );
  eq(payloadOf(t).segments.length, 25);
  eq(payloadOf(t).work.airing, true);
});

Deno.test("season/N not honoured: each season is read on its own", async () => {
  const t = setup({ works: { "100001": eightySix() }, honoursAppend: false });
  eq((await t.post(tv("100001"))).status, 200);
  eq(t.calls.slice(1).sort(), [
    "/tv/100001/season/0?language=en-US",
    "/tv/100001/season/1?language=en-US",
  ]);
  eq(payloadOf(t).episodes.length, 24);
});

Deno.test("a failure on the last season writes nothing", async () => {
  const t = setup({
    works: { "100002": longSeries(25) },
    fail: (p) =>
      p.includes("season/19,") ? new Response("{}", { status: 503 }) : null,
  });
  const res = await t.post(tv("100002"));
  eq(res.status, 503);
  eq(await read(res), { error: { code: "upstream_unavailable" } });
  eq(t.sql.length, 0, "no SQL call");
});

Deno.test("the whole import answers within 5 s", async () => {
  eq(IMPORT_BUDGET_MS, 5000);
  const calls: string[] = [];
  const handler = createHandler({
    token: TOKEN,
    log: () => {},
    fetch: (() => new Promise(() => {})) as unknown as typeof fetch,
    rpc: active((fn) => {
      calls.push(fn);
      return Promise.resolve(null);
    }),
    now: () => NOW,
    importBudgetMs: 30,
    timeoutMs: 10_000,
  });
  const started = Date.now();
  const res = await handler(
    new Request("http://local/catalog?op=import", {
      method: "POST",
      headers: { authorization: USER },
      body: JSON.stringify(tv("100001")),
    }),
  );
  eq(res.status, 504);
  eq(Date.now() - started < 1000, true, "the budget, not the request deadline");
  eq(calls, [], "nothing written");
});

Deno.test("an adult title is answered as unknown, series or film", async () => {
  const w = eightySix();
  w.adult = true;
  const film = {
    id: 400009,
    title: "Adult film",
    release_date: "2018-09-01",
    adult: true,
  };
  const t = setup({ works: { "100001": w, "400009": film } });
  for (
    const ref of [tv("100001").ref, { ...tv("400009").ref, kind: "movie" }]
  ) {
    const res = await t.post({ ref });
    eq(res.status, 404, ref.kind);
    eq(await read(res), { error: { code: "not_found" } });
  }
  eq(t.sql.length, 0);
});

Deno.test("too many seasons or episodes: too_large, before reading seasons", async () => {
  const t = setup({ works: { "100002": longSeries(61) } });
  const res = await t.post(tv("100002"));
  eq(res.status, 422);
  eq(await read(res), { error: { code: "too_large" } });
  eq(t.calls.length, 1);
});

Deno.test("a film is one unit; an unreleased film is not imported", async () => {
  const film = {
    id: 400001,
    title: "Example film",
    original_title: "Example original",
    release_date: "2018-09-01",
    runtime: 108,
    adult: false,
    translations: { translations: [] },
  };
  const t = setup({ works: { "400001": film } });
  const res = await t.post({
    ref: { provider: "tmdb", kind: "movie", id: "400001" },
  });
  eq(res.status, 200);
  eq(t.calls, ["/movie/400001?language=en-US&append_to_response=translations"]);
  const p = payloadOf(t);
  eq(p.segments, []);
  eq(p.episodes, [{
    kind: "film",
    runtime_minutes: 108,
    air_date: "2018-09-01",
  }]);
  eq(p.work.title_fr, null);

  const later = setup({
    works: { "400001": { ...film, release_date: "2027-03-01" } },
  });
  eq(
    (await later.post({
      ref: { provider: "tmdb", kind: "movie", id: "400001" },
    })).status,
    404,
  );
  eq(later.sql.length, 0);
});

Deno.test("SQL refusals: a renumbering is under review, nothing else leaks", async () => {
  for (
    const [code, status, answer] of [
      ["catalog_renumbered", 409, "under_review"],
      ["catalog_payload_invalid", 500, "misconfigured"],
      ["unreachable", 503, "upstream_unavailable"],
    ] as const
  ) {
    const t = setup(
      { works: { "100001": eightySix() } },
      () => Promise.reject(new DbRefusal(code)),
    );
    const res = await t.post(tv("100001"));
    eq(res.status, status, code);
    eq(await read(res), { error: { code: answer } });
  }
});

Deno.test("by Tied work id: the reference is read on the server", async () => {
  const refRow = (over: Json) => (fn: string) =>
    Promise.resolve(
      fn === "catalog_work_ref"
        ? [{
          provider: "tmdb",
          external_kind: "tv",
          external_id: "100001",
          fetched_at: "2026-12-22T10:00:00Z",
          airing: true,
          ...over,
        }]
        : { work_id: WORK, created: false },
    );
  // Airing, read more than a day ago: read again.
  let t = setup({ works: { "100001": eightySix() } }, refRow({}));
  let res = await t.post({ work_id: WORK });
  eq(res.status, 200);
  eq(await read(res), { data: { work_id: WORK } });
  eq(t.calls.length, 1);
  // Read today, finished, or purged: no TMDB request.
  for (
    const over of [{ fetched_at: "2026-12-23T08:00:00Z" }, { airing: false }]
  ) {
    t = setup({ works: {} }, refRow(over));
    res = await t.post({ work_id: WORK });
    eq(res.status, 200);
    eq(t.calls.length, 0);
  }
  t = setup({ works: {} }, () => Promise.resolve([]));
  eq((await t.post({ work_id: WORK })).status, 200);
  // The database is down: the client keeps the stored title (plan §6.1).
  t = setup({ works: {} }, () => Promise.reject(new DbRefusal("unreachable")));
  eq((await t.post({ work_id: WORK })).status, 503);
});

Deno.test("import: input checked, signed-in users only, POST in CORS", async () => {
  const t = setup({ works: { "100001": eightySix() } });
  for (
    const bad of [
      "",
      "not json",
      "[]",
      { ref: { provider: "tmdb", kind: "tv", id: "0" } },
      { ref: { provider: "tmdb", kind: "person", id: "1" } },
      { ref: { provider: "mal", kind: "tv", id: "1" } },
      { ref: { provider: "tmdb", kind: "tv", id: "1", extra: 1 } },
      { ...tv("100001"), work_id: WORK },
      { work_id: "not-a-uuid" },
      { ref: { provider: "tmdb", kind: "tv", id: "1".repeat(2000) } },
    ]
  ) {
    eq((await t.post(bad)).status, 400, JSON.stringify(bad).slice(0, 60));
  }
  eq((await t.post(tv("100001"), null)).status, 401);
  eq((await t.post(tv("100001"), ANON)).status, 401);
  eq((await t.post(tv("100001"), USER, "search")).status, 400);
  eq(t.calls.length, 0, "no TMDB request for a refused call");
  const pre = await t.handler(
    new Request("http://local/catalog", { method: "OPTIONS" }),
  );
  eq(pre.headers.get("access-control-allow-methods"), "GET, POST, OPTIONS");
});

Deno.test("import without the service role in the environment: misconfigured", async () => {
  const t = setup({ works: { "100001": eightySix() } }, null);
  eq((await t.post(tv("100001"))).status, 500);
  eq(t.calls.length, 0);
});

Deno.test("no secret in any answer or log", async () => {
  const t = setup({ works: { "100001": eightySix() } });
  const answers = [
    await (await t.post(tv("100001"))).text(),
    await (await t.post(tv("999"))).text(),
    await (await t.post("bad")).text(),
  ];
  const all = answers.join("\n") + t.logs.join("\n");
  for (const secret of [TOKEN, SERVICE_KEY, "300001", "100001"]) {
    eq(all.includes(secret), false, secret);
  }
  eq(t.logs.includes("catalog import 200"), true);
});

Deno.test("the SQL call: service role key in headers only, refusal code read", async () => {
  const seen: Array<
    { url: string; headers: Headers; body: string; redirect?: string }
  > = [];
  const reply =
    (status: number, body: unknown) => (input: string, init?: RequestInit) => {
      seen.push({
        url: input,
        headers: new Headers(init?.headers),
        body: String(init?.body),
        redirect: init?.redirect,
      });
      return Promise.resolve(new Response(JSON.stringify(body), { status }));
    };
  const okRpc = postgrest(
    "http://db.local",
    SERVICE_KEY,
    reply(200, { work_id: WORK, created: true }) as unknown as typeof fetch,
  );
  eq(await okRpc("catalog_import_work", { payload: { a: 1 } }), {
    work_id: WORK,
    created: true,
  });
  eq(seen[0].url, "http://db.local/rest/v1/rpc/catalog_import_work");
  eq(seen[0].headers.get("apikey"), SERVICE_KEY);
  eq(seen[0].redirect, "error", "the key never follows a redirect");
  eq(seen[0].body.includes(SERVICE_KEY), false);

  const refused = postgrest(
    "http://db.local",
    SERVICE_KEY,
    reply(400, {
      code: "P0001",
      message: "catalog_renumbered: episode 12 would move",
    }) as unknown as typeof fetch,
  );
  let code = "";
  try {
    await refused("catalog_import_work", {});
  } catch (e) {
    code = (e as DbRefusal).code;
  }
  eq(code, "catalog_renumbered");
});

Deno.test("a renumbered known work opens as stored (plan revision 7)", async () => {
  const t = setup(
    { works: { "100001": eightySix() } },
    () => Promise.resolve({ work_id: WORK, created: false, renumbered: true }),
  );
  const res = await t.post(tv("100001"));
  eq(res.status, 200);
  eq(await read(res), { data: { work_id: WORK } });
});

Deno.test("a season without its episode list is read alone, then fails the import", async () => {
  // Appended season 1 comes back as an error object: read on its own.
  const w = eightySix();
  const good = w["season/1"];
  w["season/1"] = { success: false, status_code: 34 };
  const t = setup({
    works: { "100001": { ...w } },
    honoursAppend: true,
  });
  const fixed = setup({
    works: { "100001": w },
    fail: (p) =>
      p.startsWith("/tv/100001/season/1")
        ? new Response(JSON.stringify(good), { status: 200 })
        : null,
  });
  eq((await fixed.post(tv("100001"))).status, 200);
  eq(fixed.calls.includes("/tv/100001/season/1?language=en-US"), true);
  eq(
    payloadOf(fixed).episodes.filter((e: Json) => e.kind === "regular").length,
    23,
  );

  // Still without episodes on its own: nothing is written.
  const res = await t.post(tv("100001"));
  eq(res.status, 503);
  eq(t.sql.length, 0);
});

Deno.test("an episode numbered 0 is left out", () => {
  const w = eightySix();
  w["season/1"].episodes.unshift(ep(309999, 0, "2021-04-01"));
  w["season/0"].episodes.push(ep(309998, 0, "2021-04-01"));
  const p = toPayload(
    { kind: "tv", id: "100001" },
    w,
    new Map([[0, w["season/0"]], [1, w["season/1"]]]),
    NOW,
  );
  eq(p.episodes.some((e: Json) => e.episode_number === 0), false);
  eq(p.episodes.length, 24);
});

Deno.test("no write starts when it could commit after the 5 s answer", async () => {
  const sql: string[] = [];
  const handler = createHandler({
    token: TOKEN,
    log: () => {},
    fetch: (() =>
      Promise.resolve(
        ok({ ...eightySix(), seasons: [] }),
      )) as unknown as typeof fetch,
    rpc: active((fn) => {
      sql.push(fn);
      return Promise.resolve({ work_id: WORK, created: true });
    }),
    now: () => NOW,
    // Less than the SQL call's own 2 s is left once TMDB has answered.
    importBudgetMs: 1500,
  });
  const res = await handler(
    new Request("http://local/catalog?op=import", {
      method: "POST",
      headers: { authorization: USER },
      body: JSON.stringify(tv("100001")),
    }),
  );
  eq(res.status, 504);
  eq(sql, [], "the write is not started");
});

Deno.test("titles are trimmed; a blank or over-long one is no title", () => {
  const w = eightySix();
  w.name = "   ";
  w.original_name = "  86 original  ";
  w.translations.translations[1].data.name = "x".repeat(501);
  const p = toPayload(
    { kind: "tv", id: "100001" },
    w,
    new Map([[1, w["season/1"]]]),
    NOW,
  );
  eq(p.work.title, "86 original", "falls back to the original title");
  eq(p.work.original_title, "86 original");
  eq(p.work.title_fr, null, "an over-long French title is no title");
});

Deno.test("a poster path outside the SQL pattern is no poster", () => {
  const p = (path: unknown) => {
    const w = eightySix();
    w.poster_path = path;
    return toPayload(
      { kind: "tv", id: "100001" },
      w,
      new Map([[1, w["season/1"]]]),
      NOW,
    ).work.poster_path;
  };
  eq(p("/abc_D-1.jpg"), "/abc_D-1.jpg");
  for (
    const bad of [
      "https://x.test/a.jpg",
      "/a/b.jpg",
      "/a b.jpg",
      "/" + "x".repeat(101),
      7,
    ]
  ) {
    eq(p(bad), null, String(bad));
  }
});

Deno.test("a season missing from the series' list fails, writing nothing", () => {
  const w = eightySix();
  w.seasons = [{ season_number: 0, id: 200000 }];
  let code = "";
  try {
    toPayload(
      { kind: "tv", id: "100001" },
      w,
      new Map([[1, w["season/1"]]]),
      NOW,
    );
  } catch (e) {
    code = (e as Failure).code;
  }
  eq(code, "upstream_unavailable");
});
