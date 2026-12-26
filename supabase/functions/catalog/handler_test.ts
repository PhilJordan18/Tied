// Mocked upstream: no network, no real token. No imports, so the tests also
// run in a container without network access.
import { ATTRIBUTION, createHandler, UPSTREAM_TIMEOUT_MS } from "./handler.ts";

const TOKEN = "test-token-6f1d2c9a";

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
const SERVICE = jwt({ role: "service_role", exp: EXP });
const GUEST = jwt({ role: "authenticated", is_anonymous: true, exp: EXP });
const EXPIRED = jwt({ role: "authenticated", exp: EXP - 7200 });

type Call = { url: string; auth: string | null; redirect?: string };

/** What `is_active_account` answers in a test; every other SQL call is null. */
type Answer = () => Promise<unknown>;
const YES: Answer = () => Promise.resolve(true);
function accountCheck(answer: Answer, seen: unknown[] = []) {
  return (fn: string, args: Record<string, unknown>) => {
    if (fn !== "is_active_account") return Promise.resolve(null);
    seen.push(args);
    // deno-lint-ignore no-explicit-any
    return answer() as Promise<any>;
  };
}

function setup(
  reply: (url: string) => Response | Promise<Response> = () => ok({}),
  answer: Answer = YES,
) {
  const calls: Call[] = [];
  const logs: string[] = [];
  const checked: unknown[] = [];
  const handler = createHandler({
    token: TOKEN,
    rpc: accountCheck(answer, checked),
    log: (l) => logs.push(l),
    fetch: ((input: string, init?: RequestInit) => {
      calls.push({
        url: input,
        auth: new Headers(init?.headers).get("authorization"),
        redirect: init?.redirect,
      });
      return Promise.resolve(reply(input));
    }) as typeof fetch,
  });
  const get = (query: string, auth: string | null = USER) =>
    handler(
      new Request(`http://local/catalog?${query}`, {
        headers: auth ? { authorization: auth } : {},
      }),
    );
  return { calls, logs, get, handler, checked };
}

function ok(
  body: unknown,
  headers: HeadersInit = { "cache-control": "public, max-age=5122" },
) {
  return new Response(JSON.stringify(body), { status: 200, headers });
}

async function body(res: Response) {
  return JSON.parse(await res.text());
}

Deno.test("search: projection, attribution, private cache within TMDB's max-age", async () => {
  const t = setup(() =>
    ok({
      results: [
        {
          media_type: "tv",
          id: 60863,
          name: "Haikyu!!",
          original_name: "ハイキュー!!",
          first_air_date: "2014-04-06",
          genre_ids: [16, 18],
          poster_path: "/p.jpg",
          overview: "not returned",
        },
        {
          media_type: "movie",
          id: 449132,
          title: "Let Me Eat Your Pancreas",
          original_title: "x",
          release_date: "2017-07-28",
          genre_ids: [18],
        },
        { media_type: "person", id: 1, name: "someone" },
      ],
    })
  );
  const res = await t.get("op=search&query=haikyu&language=fr-FR");
  eq(res.status, 200);
  eq(res.headers.get("cache-control"), "private, max-age=5122");
  eq(res.headers.get("access-control-allow-origin"), "*");
  const b = await body(res);
  eq(b.attribution, ATTRIBUTION);
  eq(b.data.results.length, 2, "people are dropped");
  eq(b.data.results[0], {
    ref: { provider: "tmdb", kind: "tv", id: "60863" },
    kind: "series",
    title: "Haikyu!!",
    original_title: "ハイキュー!!",
    date: "2014-04-06",
    animation: true,
    poster_url: "https://image.tmdb.org/t/p/w342/p.jpg",
  });
  eq(b.data.results[1].animation, false, "live action is told apart");
  eq(b.data.results[1].poster_url, null);
  eq(
    t.calls[0].url,
    "https://api.themoviedb.org/3/search/multi?query=haikyu&include_adult=false&language=fr-FR",
  );
  eq(t.calls[0].auth, `Bearer ${TOKEN}`, "token only in the header");
  eq(t.calls[0].redirect, "error", "the token never follows a redirect");
});

Deno.test("work and season: series, film, episodes with their type", async () => {
  const t = setup((url) =>
    url.includes("/tv/100565/season/1")
      ? ok({
        id: 145370,
        season_number: 1,
        episodes: [{
          id: 2817899,
          episode_number: 11,
          name: "x",
          air_date: "2021-06-19",
          runtime: 24,
          episode_type: "mid_season",
        }],
      })
      : url.includes("/movie/")
      ? ok({
        id: 504253,
        title: "I Want to Eat Your Pancreas",
        original_title: "x",
        release_date: "2018-09-01",
        runtime: 108,
        genres: [{ id: 16 }],
      })
      : ok({
        id: 60863,
        name: "Haikyu!!",
        original_name: "x",
        genres: [{ id: 16 }],
        seasons: [{
          id: 82370,
          season_number: 0,
          name: "Specials",
          episode_count: 9,
          air_date: null,
        }],
      })
  );
  const tv = (await body(await t.get("op=work&kind=tv&id=60863"))).data;
  eq(tv.kind, "series");
  eq(tv.seasons[0], {
    ref: { provider: "tmdb", kind: "season", id: "82370" },
    number: 0,
    title: "Specials",
    episode_count: 9,
    date: null,
  });
  const film = (await body(await t.get("op=work&kind=movie&id=504253"))).data;
  eq([film.kind, film.runtime, film.animation], ["film", 108, true]);
  const season = (await body(await t.get("op=season&id=100565&season=1"))).data;
  eq(season.episodes[0], {
    ref: { provider: "tmdb", kind: "episode", id: "2817899" },
    number: 11,
    title: "x",
    date: "2021-06-19",
    runtime: 24,
    type: "mid_season",
  });
});

Deno.test("signed-in callers only: missing, malformed and anonymous tokens get 401", async () => {
  const t = setup();
  for (
    const auth of [
      null,
      "Bearer nope",
      ANON,
      SERVICE,
      GUEST,
      EXPIRED,
      "Basic abc",
    ]
  ) {
    const res = await t.get("op=search&query=x", auth);
    eq(res.status, 401, `auth=${auth}`);
    eq((await body(res)).error.code, "unauthenticated");
  }
  eq(t.calls.length, 0, "no upstream call without a signed-in caller");
});

Deno.test("invalid input is refused before any upstream call", async () => {
  const t = setup();
  const bad = [
    "op=search&query=",
    `op=search&query=${"a".repeat(101)}`,
    "op=search&query=x&language=de-DE",
    "op=search&query=x&language=fr-CA",
    "op=work&kind=person&id=1",
    "op=work&kind=tv&id=1/../../account",
    "op=work&kind=tv&id=0",
    "op=season&id=60863&season=-1",
    "op=season&id=60863&season=1&language=fr-FR%26api_key%3Dx",
    "op=delete",
    "",
  ];
  for (const q of bad) {
    const res = await t.get(q);
    eq(res.status, 400, q);
    eq((await body(res)).error.code, "invalid_request", q);
  }
  eq(t.calls.length, 0, "no TMDB address was built");
  const post = await t.handler(
    new Request("http://local/catalog?op=search&query=x", {
      method: "POST",
      headers: { authorization: USER },
    }),
  );
  eq(post.status, 400);
});

Deno.test("search query is encoded, never spliced into the path", async () => {
  const t = setup(() => ok({ results: [] }));
  await t.get(`op=search&query=${encodeURIComponent("a&api_key=x/../")}`);
  eq(
    t.calls[0].url,
    "https://api.themoviedb.org/3/search/multi?query=a%26api_key%3Dx%2F..%2F&include_adult=false&language=en-US",
  );
});

Deno.test("upstream errors map to typed codes, with CORS and no-store", async () => {
  const cases: [
    () => Response | Promise<Response>,
    number,
    string,
    string | null,
  ][] = [
    [() => new Response("{}", { status: 404 }), 404, "not_found", null],
    [
      () =>
        new Response("{}", { status: 429, headers: { "retry-after": "3" } }),
      429,
      "quota_exceeded",
      "3",
    ],
    [
      () =>
        new Response("{}", {
          status: 429,
          headers: { "retry-after": "Wed, x" },
        }),
      429,
      "quota_exceeded",
      null,
    ],
    // TMDB refusing the server's token is a Tied fault, never "sign in again".
    [
      () => new Response("{}", { status: 401 }),
      503,
      "upstream_unavailable",
      null,
    ],
    [
      () => new Response("{}", { status: 403 }),
      503,
      "upstream_unavailable",
      null,
    ],
    [
      () => new Response("boom", { status: 502 }),
      503,
      "upstream_unavailable",
      null,
    ],
    [
      () => Promise.reject(new TypeError("network")),
      503,
      "upstream_unavailable",
      null,
    ],
    [
      () => Promise.reject(new DOMException("t", "TimeoutError")),
      504,
      "upstream_timeout",
      null,
    ],
  ];
  for (const [reply, status, code, retryAfter] of cases) {
    const t = setup(reply);
    const res = await t.get("op=work&kind=tv&id=60863");
    eq([res.status, (await body(res)).error.code], [status, code]);
    eq(res.headers.get("retry-after"), retryAfter, code);
    eq(res.headers.get("cache-control"), "no-store", code);
    eq(res.headers.get("access-control-allow-origin"), "*", code);
    eq(t.calls.length, 1, `${code}: one attempt, no server-side retry`);
  }
});

Deno.test("no cache when TMDB gives no max-age", async () => {
  const t = setup(() => ok({ results: [] }, {}));
  eq(
    (await t.get("op=search&query=x")).headers.get("cache-control"),
    "no-store",
  );
});

Deno.test("OPTIONS preflight answers with CORS and no upstream call", async () => {
  const t = setup();
  const res = await t.handler(
    new Request("http://local/catalog", { method: "OPTIONS" }),
  );
  eq(res.status, 204);
  eq(
    res.headers.get("access-control-allow-headers"),
    "authorization, x-client-info, apikey, content-type",
  );
  eq(t.calls.length, 0);
});

Deno.test("missing token is a server misconfiguration, never an upstream call", async () => {
  const calls: string[] = [];
  const h = createHandler({
    token: undefined,
    rpc: accountCheck(YES),
    log: () => {},
    fetch:
      ((u: string) => (calls.push(u), Promise.resolve(ok({})))) as typeof fetch,
  });
  const res = await h(
    new Request("http://local/catalog?op=search&query=x", {
      headers: { authorization: USER },
    }),
  );
  eq([res.status, (await body(res)).error.code, calls.length], [
    500,
    "misconfigured",
    0,
  ]);
});

Deno.test("the token never appears in a response or a log line", async () => {
  const replies = [
    () => ok({ results: [{ media_type: "tv", id: 1, name: TOKEN }] }),
    () => new Response(`error with ${TOKEN}`, { status: 500 }),
    () => Promise.reject(new Error(`failed ${TOKEN}`)),
  ];
  for (const reply of replies) {
    const t = setup(reply);
    const res = await t.get("op=search&query=x");
    const text = await res.text() + JSON.stringify([...res.headers]);
    const leaked = res.status !== 200 && text.includes(TOKEN);
    eq(leaked, false, "error responses never echo upstream content");
    eq(t.logs.some((l) => l.includes(TOKEN)), false, "logs carry codes only");
  }
});

Deno.test("only TMDB is called", async () => {
  const t = setup(() => ok({ results: [] }));
  await t.get("op=search&query=x");
  await t.get("op=work&kind=movie&id=1");
  await t.get("op=season&id=1&season=2");
  eq(
    t.calls.every((c) => c.url.startsWith("https://api.themoviedb.org/3/")),
    true,
  );
});

// The deadline must cut both a fetch that never answers and a body that
// stalls after the headers (#76 budget, QA condition 4).
function abortable(init?: RequestInit) {
  const signal = init?.signal;
  if (!signal) throw new Error("no deadline signal passed to fetch");
  return signal;
}

async function withGuard<T>(p: Promise<T>): Promise<T> {
  let id = 0;
  const guard = new Promise<never>((_, reject) => {
    id = setTimeout(() => reject(new Error("deadline not applied")), 2000);
  });
  try {
    return await Promise.race([p, guard]);
  } finally {
    clearTimeout(id);
  }
}

for (
  const [name, fetchImpl] of [
    [
      "a fetch that never answers",
      (_u: string, init?: RequestInit) => {
        const signal = abortable(init);
        return new Promise<Response>((_, reject) =>
          signal.addEventListener("abort", () => reject(signal.reason))
        );
      },
    ],
    [
      "a body that stalls after the headers",
      (_u: string, init?: RequestInit) => {
        const signal = abortable(init);
        const body = new ReadableStream({
          start(c) {
            c.enqueue(new TextEncoder().encode('{"results":['));
            signal.addEventListener("abort", () => c.error(signal.reason));
          },
        });
        return Promise.resolve(new Response(body, { status: 200 }));
      },
    ],
  ] as const
) {
  Deno.test(`timeout: ${name} answers 504 upstream_timeout`, async () => {
    const h = createHandler({
      token: TOKEN,
      rpc: accountCheck(YES),
      log: () => {},
      timeoutMs: 30,
      fetch: fetchImpl as unknown as typeof fetch,
    });
    const res = await withGuard(h(
      new Request("http://local/catalog?op=search&query=x", {
        headers: { authorization: USER },
      }),
    ));
    eq([res.status, (await body(res)).error.code], [504, "upstream_timeout"]);
  });
}

Deno.test("the default deadline is the 2.5 s agreed on #76", () => {
  eq(UPSTREAM_TIMEOUT_MS, 2500);
});

// #183, slice 2: the account is checked before any operation.

const IMPORT_BODY = JSON.stringify({
  ref: { provider: "tmdb", kind: "tv", id: "100001" },
});

const OPS = [
  ["GET", "op=search&query=x"],
  ["GET", "op=work&kind=tv&id=1"],
  ["GET", "op=season&id=1&season=1"],
  ["POST", "op=import"],
] as const;

function send(
  t: ReturnType<typeof setup>,
  [method, query]: readonly [string, string],
  auth = USER,
) {
  return t.handler(
    new Request(`http://local/catalog?${query}`, {
      method,
      headers: { authorization: auth },
      body: method === "POST"
        ? IMPORT_BODY
        : undefined,
    }),
  );
}

Deno.test("a blocked account gets 401 on every operation, before TMDB", async () => {
  for (const op of OPS) {
    const t = setup(() => ok({}), () => Promise.resolve(false));
    const res = await send(t, op);
    eq(
      [res.status, (await body(res)).error.code],
      [401, "unauthenticated"],
      op[1],
    );
    eq(t.calls.length, 0, `no TMDB call: ${op[1]}`);
    eq(
      t.checked,
      [{ p_account_id: ACCOUNT }],
      `asked about the caller: ${op[1]}`,
    );
  }
});

Deno.test("no clear answer about the account is 503, never a sign-out", async () => {
  const answers: Answer[] = [
    () => Promise.reject(new Error("unreachable")),
    () => Promise.resolve(null),
    () => Promise.resolve("true"),
    () => Promise.resolve([true]),
    () => Promise.resolve(1),
    () => Promise.resolve({ is_active_account: true }),
  ];
  for (const op of OPS) {
    for (const answer of answers) {
      const t = setup(() => ok({}), answer);
      const res = await send(t, op);
      eq(
        [res.status, (await body(res)).error.code],
        [503, "upstream_unavailable"],
        `${op[1]} ${answer}`,
      );
      eq(t.calls.length, 0, `no TMDB call: ${op[1]}`);
    }
  }
});

Deno.test("without the database helper nothing is served", async () => {
  const calls: string[] = [];
  const h = createHandler({
    token: TOKEN,
    log: () => {},
    fetch:
      ((u: string) => (calls.push(u), Promise.resolve(ok({})))) as typeof fetch,
  });
  const res = await h(
    new Request("http://local/catalog?op=search&query=x", {
      headers: { authorization: USER },
    }),
  );
  eq([res.status, (await body(res)).error.code, calls.length], [
    500,
    "misconfigured",
    0,
  ]);
});

Deno.test("a token without an account id gets 401, nothing is asked", async () => {
  for (
    const sub of [undefined, "", "u1", 42, `${ACCOUNT}' OR '1'='1`]
  ) {
    const t = setup();
    const res = await t.get(
      "op=search&query=x",
      jwt({ role: "authenticated", sub, exp: EXP }),
    );
    eq(res.status, 401, `sub=${sub}`);
    eq([t.checked.length, t.calls.length], [0, 0], `sub=${sub}`);
  }
});

Deno.test("the account id is never in a log line", async () => {
  for (
    const answer of [YES, () =>
      Promise.resolve(false), () =>
      Promise.resolve(null)]
  ) {
    const t = setup(() => ok({ results: [] }), answer);
    await t.get("op=search&query=x");
    eq(t.logs.length > 0, true);
    eq(t.logs.some((l) => l.includes(ACCOUNT)), false);
  }
});

Deno.test("the account check counts in the time an import is given", async () => {
  const h = createHandler({
    token: TOKEN,
    log: () => {},
    // TMDB never answers: only the budget ends the import.
    fetch: (() => new Promise(() => {})) as unknown as typeof fetch,
    rpc: accountCheck(() => new Promise((r) => setTimeout(() => r(true), 100))),
    importBudgetMs: 120,
  });
  const started = Date.now();
  const res = await h(
    new Request("http://local/catalog?op=import", {
      method: "POST",
      headers: { authorization: USER },
      body: IMPORT_BODY,
    }),
  );
  const took = Date.now() - started;
  eq([res.status, (await body(res)).error.code], [504, "upstream_timeout"]);
  // Counted apart, it would end after 220 ms.
  eq(took < 200, true, `took ${took} ms`);
});
