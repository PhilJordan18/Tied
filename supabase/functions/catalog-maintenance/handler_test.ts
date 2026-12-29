// `catalog-maintenance` (#32 slice 2): mocked TMDB and SQL, counted. No
// network, no real secret.
import { createMaintenance, HEADER } from "./handler.ts";
import { DbRefusal, type Rpc } from "../_catalog/import.ts";

const TOKEN = "test-token-6f1d2c9a";
const SECRET = "s".repeat(16) + "-maintenance-secret-test-0123456789";
const NOW = new Date("2026-12-23T16:00:00Z");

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

// deno-lint-ignore no-explicit-any
type Json = any;

const film = (id: number) => ({
  id,
  title: `Film ${id}`,
  release_date: "2018-09-01",
  runtime: 100,
  translations: { translations: [] },
});

const due = (n: number) => ({
  work_id: `00000000-0000-4000-8000-00000000000${n}`,
  provider: "tmdb",
  external_kind: "movie",
  external_id: String(400000 + n),
  refresh_due_at: "2026-12-01T00:00:00Z",
});

function setup(
  opts: {
    secret?: string;
    importReply?: (payload: Json) => Promise<Json>;
    tmdb404?: string;
    tmdb429?: string;
    openIssues?: Json[];
    refreshBudgetMs?: number;
    dueFails?: boolean;
    /** The works listed; by default three, past their 5 months. */
    works?: Json[];
  } = {},
) {
  const order: string[] = [];
  const sql: Array<{ fn: string; args: Json }> = [];
  const tmdbCalls: string[] = [];
  const logs: string[] = [];
  const rpc: Rpc = (fn, args) => {
    order.push(fn);
    sql.push({ fn, args });
    switch (fn) {
      case "catalog_due_works":
        return opts.dueFails
          ? Promise.reject(new DbRefusal("unreachable"))
          : Promise.resolve(opts.works ?? [due(1), due(2), due(3)]);
      case "catalog_import_work":
        return opts.importReply?.(args.payload) ??
          Promise.resolve({ work_id: "w", created: false });
      case "catalog_purge_expired":
        return Promise.resolve(2);
      case "catalog_open_issues":
        return Promise.resolve(opts.openIssues ?? []);
      default:
        return Promise.resolve(null);
    }
  };
  const handler = createMaintenance({
    token: TOKEN,
    secret: opts.secret ?? SECRET,
    rpc,
    log: (l) => logs.push(l),
    now: () => NOW,
    refreshBudgetMs: opts.refreshBudgetMs,
    fetch: ((input: string) => {
      tmdbCalls.push(input);
      const id = /\/movie\/(\d+)/.exec(input)?.[1] ?? "";
      return Promise.resolve(
        id === opts.tmdb429
          ? new Response("{}", { status: 429 })
          : id === opts.tmdb404
          ? new Response("{}", { status: 404 })
          : new Response(JSON.stringify(film(Number(id))), { status: 200 }),
      );
    }) as unknown as typeof fetch,
  });
  const call = (headers: Record<string, string>, method = "POST") =>
    handler(
      new Request("http://local/catalog-maintenance", { method, headers }),
    );
  return { order, sql, tmdbCalls, logs, call };
}

Deno.test("refused before any work without the exact secret header", async () => {
  const t = setup();
  const attempts: Record<string, string>[] = [
    {},
    { authorization: jwt({ role: "authenticated", sub: "u1", exp: EXP }) },
    { authorization: jwt({ role: "anon", exp: EXP }) },
    { authorization: jwt({ role: "service_role", exp: EXP }) },
    { [HEADER]: "" },
    { [HEADER]: SECRET.slice(0, -1) },
    { [HEADER]: SECRET + "x" },
  ];
  for (const headers of attempts) {
    const res = await t.call(headers);
    eq(res.status, 401, JSON.stringify(headers).slice(0, 40));
    eq(await res.json(), { error: { code: "unauthenticated" } });
  }
  eq(t.sql.length + t.tmdbCalls.length, 0, "no work done");
});

Deno.test("a short or missing configured secret refuses everyone", async () => {
  for (const secret of ["", "too-short"]) {
    const t = setup({ secret });
    eq((await t.call({ [HEADER]: secret })).status, 401);
    eq(t.sql.length, 0);
    eq(t.logs, ["catalog-maintenance misconfigured"]);
  }
});

Deno.test("refresh first, then purge; answers counts and Tied ids only", async () => {
  const t = setup();
  const res = await t.call({ [HEADER]: SECRET });
  eq(res.status, 200);
  eq(await res.json(), {
    data: { refreshed: 3, stopped: [], cut: null, purged: 2, issues: [] },
  });
  eq(t.order, [
    "catalog_due_works",
    "catalog_import_work",
    "catalog_import_work",
    "catalog_import_work",
    "catalog_purge_expired",
    "catalog_open_issues",
  ]);
  eq(t.sql[0].args, { limit: 25 });
  eq(t.tmdbCalls.length, 3);
});

Deno.test("a stopped refresh is recorded in a second call, and the others go on", async () => {
  const t = setup({
    tmdb404: "400002",
    importReply: (p) =>
      p.external_id === "400003"
        ? Promise.reject(new DbRefusal("catalog_renumbered"))
        : Promise.resolve({ work_id: "w", created: false }),
  });
  const res = await t.call({ [HEADER]: SECRET });
  const body = await res.json();
  eq(body.data.refreshed, 1);
  eq(body.data.stopped, [
    { work_id: due(2).work_id, reason: "not_found" },
    { work_id: due(3).work_id, reason: "renumbered" },
  ]);
  eq(
    t.sql.filter((c) => c.fn === "catalog_record_issue").map((c) => c.args),
    [
      {
        work_id: due(2).work_id,
        reason: "not_found",
        refresh_due_at: "2026-12-01T00:00:00Z",
      },
      {
        work_id: due(3).work_id,
        reason: "renumbered",
        refresh_due_at: "2026-12-01T00:00:00Z",
      },
    ],
  );
  eq(t.order.at(-2), "catalog_purge_expired", "the purge still runs");
});

Deno.test("a locked work with a different structure is reported", async () => {
  const t = setup({
    importReply: () =>
      Promise.resolve({
        work_id: "w",
        created: false,
        locked_difference: true,
      }),
  });
  const body = await (await t.call({ [HEADER]: SECRET })).json();
  eq(body.data.stopped.length, 3);
  eq(body.data.stopped[0].reason, "locked_difference");
  eq(t.sql.some((c) => c.fn === "catalog_record_issue"), false);
});

Deno.test("no secret, token or TMDB value in the answer or the log", async () => {
  const t = setup();
  const text = await (await t.call({ [HEADER]: SECRET })).text();
  const all = text + t.logs.join("\n");
  for (const s of [SECRET, TOKEN, "400001", "Film 400001"]) {
    eq(all.includes(s), false, s);
  }
  eq(t.logs, [
    "catalog-maintenance due=3 refreshed=3 stopped=0 cut=null purged=2 open=0",
  ]);
});

Deno.test("a renumbering the SQL function recorded needs no second call", async () => {
  const t = setup({
    importReply: (p) =>
      Promise.resolve(
        p.external_id === "400001"
          ? { work_id: "w", created: false, renumbered: true }
          : { work_id: "w", created: false },
      ),
  });
  const body = await (await t.call({ [HEADER]: SECRET })).json();
  eq(body.data.refreshed, 2);
  eq(body.data.stopped, [{ work_id: due(1).work_id, reason: "renumbered" }]);
  eq(t.sql.some((c) => c.fn === "catalog_record_issue"), false);
});

Deno.test("catalog_record_issue answers 204 with no body", async () => {
  const { postgrest } = await import("../_catalog/import.ts");
  const rpc = postgrest(
    "http://db.local",
    "k",
    (() =>
      Promise.resolve(
        new Response(null, { status: 204 }),
      )) as unknown as typeof fetch,
  );
  eq(await rpc("catalog_record_issue", {}), null);
});

Deno.test("the answer lists every open issue, those of members' openings too", async () => {
  const member = {
    work_id: "00000000-0000-4000-8000-000000000009",
    reason: "renumbered",
    refresh_due_at: "2027-05-01T00:00:00Z",
    purge_at: "2027-05-28T00:00:00Z",
    detected_at: "2026-12-20T10:00:00Z",
  };
  const t = setup({ openIssues: [member] });
  const body = await (await t.call({ [HEADER]: SECRET })).json();
  eq(body.data.stopped, []);
  eq(body.data.issues, [member], "not refreshed by this run, still listed");
});

Deno.test("TMDB's quota stops the refreshes, records nothing, and the purge still runs", async () => {
  const t = setup({ tmdb429: "400002" });
  const body = await (await t.call({ [HEADER]: SECRET })).json();
  eq(body.data.cut, "quota");
  eq(body.data.refreshed, 1);
  eq(body.data.stopped, [], "the quota is no work's fault");
  eq(t.tmdbCalls.length, 2, "work 3 is not tried");
  eq(t.sql.some((c) => c.fn === "catalog_record_issue"), false);
  eq(t.order.includes("catalog_purge_expired"), true);
});

Deno.test("refreshes stop at their time budget, and the purge still runs", async () => {
  const t = setup({ refreshBudgetMs: 0 });
  const body = await (await t.call({ [HEADER]: SECRET })).json();
  eq(body.data.cut, "time");
  eq(body.data.refreshed, 0);
  eq(t.tmdbCalls.length, 0);
  eq(t.order, [
    "catalog_due_works",
    "catalog_purge_expired",
    "catalog_open_issues",
  ]);
});

Deno.test("an airing work read before its 5 months: a passing failure opens no issue", async () => {
  const airing = (n: number) => ({
    ...due(n),
    refresh_due_at: "2027-05-01T00:00:00Z",
  });
  const t = setup({
    works: [due(1), ...[2, 3, 4, 5, 6].map(airing)],
    tmdb404: "400003",
    importReply: (p) =>
      ["400001", "400002"].includes(p.external_id)
        ? Promise.reject(new DbRefusal("unreachable"))
        : p.external_id === "400004"
        ? Promise.reject(new DbRefusal("catalog_renumbered"))
        : p.external_id === "400005"
        ? Promise.reject(new DbRefusal("catalog_payload_invalid"))
        : Promise.resolve({ work_id: "w", created: false }),
  });
  const body = await (await t.call({ [HEADER]: SECRET })).json();
  eq(body.data.refreshed, 1, "the others go on");
  eq(body.data.stopped.map((s: Json) => s.reason), [
    "upstream",
    "upstream",
    "not_found",
    "renumbered",
    "upstream",
  ], "the answer still says every one");
  eq(
    t.sql.filter((c) => c.fn === "catalog_record_issue").map((c) => [
      c.args.work_id,
      c.args.reason,
    ]),
    [
      [due(1).work_id, "upstream"],
      [due(3).work_id, "not_found"],
      [due(4).work_id, "renumbered"],
      [due(5).work_id, "upstream"],
    ],
    "due by the limit, unknown at TMDB, renumbered, refused by the database: recorded as before",
  );
});

Deno.test("airing works use up all the time, and the purge still runs", async () => {
  const t = setup({
    works: [1, 2, 3].map((n) => ({
      ...due(n),
      refresh_due_at: "2027-05-01T00:00:00Z",
    })),
    refreshBudgetMs: 20,
    importReply: () =>
      new Promise((r) =>
        setTimeout(() => r({ work_id: "w", created: false }), 40)
      ),
  });
  const body = await (await t.call({ [HEADER]: SECRET })).json();
  eq([body.data.cut, body.data.refreshed], ["time", 1]);
  eq(body.data.purged, 2);
});

Deno.test("the purge runs even when the due list cannot be read", async () => {
  const t = setup({ dueFails: true });
  const res = await t.call({ [HEADER]: SECRET });
  eq(res.status, 503);
  eq(await res.json(), {
    error: { code: "upstream_unavailable" },
    purged: 2,
  });
  eq(t.order.includes("catalog_purge_expired"), true);
  eq(t.tmdbCalls.length, 0);
});
