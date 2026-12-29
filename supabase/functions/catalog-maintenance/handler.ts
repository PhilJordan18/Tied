// #32 slice 2: keeps the catalog within TMDB's 6 months (plan §4). Refresh
// first, at 5 months; purge only at fetched_at + 6 months − 3 days, which the
// SQL function decides. Called by a schedule, never by a user: the gateway's
// JWT check is off for this function, and a secret header is required.

import { Failure, type Upstream } from "../_catalog/tmdb.ts";
import { importRef, type Ref, type Rpc } from "../_catalog/import.ts";

export type Deps = Upstream & {
  rpc: Rpc | undefined;
  /** `CATALOG_MAINTENANCE_SECRET`: its own random value, 32 bytes or more. */
  secret: string | undefined;
  log?: (line: string) => void;
  now?: () => Date;
  /** Tests only; the default leaves the purge time to run. */
  refreshBudgetMs?: number;
};

/** Refreshes stop after this, so the purge always runs (QA on #170). */
export const REFRESH_BUDGET_MS = 60_000;

export const HEADER = "x-tied-maintenance";
const MIN_SECRET = 32;
const DEFAULT_LIMIT = 25;
const MAX_LIMIT = 100;

const digest = async (s: string) =>
  new Uint8Array(
    await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)),
  );

/** Compares digests in constant time, so neither length nor content leaks. */
async function sameSecret(given: string | null, secret: string | undefined) {
  if (!secret || secret.length < MIN_SECRET || given === null) return false;
  const [a, b] = await Promise.all([digest(given), digest(secret)]);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

const json = (body: unknown, status: number) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  });

type Issue = { work_id: string; reason: string };

/** The `catalog_refresh_issues` reason for a refresh that failed. */
function reason(e: unknown) {
  const code = e instanceof Failure ? e.code : "";
  if (code === "under_review") return "renumbered";
  if (code === "not_found") return "not_found";
  return "upstream";
}

export function createMaintenance(deps: Deps) {
  const log = deps.log ?? ((line: string) => console.log(line));
  return async (req: Request): Promise<Response> => {
    // Before any work: a user's JWT, the anonymous key or a forged token are
    // all just a missing or wrong header here.
    if (!(await sameSecret(req.headers.get(HEADER), deps.secret))) {
      if (!deps.secret || deps.secret.length < MIN_SECRET) {
        log("catalog-maintenance misconfigured");
      }
      return json({ error: { code: "unauthenticated" } }, 401);
    }
    if (req.method !== "POST") {
      return json({ error: { code: "invalid_request" } }, 400);
    }
    if (!deps.token || !deps.rpc) {
      log("catalog-maintenance misconfigured");
      return json({ error: { code: "misconfigured" } }, 500);
    }
    const rpc = deps.rpc;
    const asked = Number(new URL(req.url).searchParams.get("limit"));
    const limit = Number.isInteger(asked) && asked > 0
      ? Math.min(asked, MAX_LIMIT)
      : DEFAULT_LIMIT;
    const now = deps.now?.() ?? new Date();

    let due: Array<Record<string, unknown>> = [];
    // Without the list, nothing is refreshed, but the purge still runs.
    let dueFailed = false;
    try {
      due = (await rpc("catalog_due_works", { limit })) ?? [];
    } catch {
      dueFailed = true;
      log("catalog-maintenance due failed");
    }

    let refreshed = 0;
    // Why refreshes stopped before the end of the list, if they did.
    let cut: "time" | "quota" | null = null;
    const started = Date.now();
    const budget = deps.refreshBudgetMs ?? REFRESH_BUDGET_MS;
    // This run's stops; the answer lists every open issue (QA, revision 7).
    const stopped: Issue[] = [];
    // One after the other: a schedule has time, TMDB's quota does not.
    for (const row of due) {
      if (Date.now() - started >= budget) {
        cut = "time";
        break;
      }
      const workId = String(row.work_id);
      const kind = row.external_kind ?? row.kind;
      if (kind !== "tv" && kind !== "movie") continue;
      const ref: Ref = { kind, id: String(row.external_id) };
      try {
        const r = await importRef({ ...deps, rpc }, ref, now);
        refreshed++;
        if (r.renumbered) {
          // Already recorded in the same transaction: no second call.
          refreshed--;
          stopped.push({ work_id: workId, reason: "renumbered" });
        } else if (r.locked_difference) {
          stopped.push({ work_id: workId, reason: "locked_difference" });
        }
      } catch (e) {
        // TMDB's quota is everyone's: stop, record nothing, the rest stays due.
        if (e instanceof Failure && e.code === "quota_exceeded") {
          cut = "quota";
          break;
        }
        const why = reason(e);
        stopped.push({ work_id: workId, reason: why });
        // An airing title read before its 5 months is tried again tomorrow: a
        // passing failure opens no issue, the answer's `stopped` still says it.
        if (
          e instanceof Failure && e.code.startsWith("upstream_") &&
          Date.parse(String(row.refresh_due_at)) > now.getTime()
        ) continue;
        // The refusal rolled the import back; the issue is its own call.
        try {
          await rpc("catalog_record_issue", {
            work_id: workId,
            reason: why,
            refresh_due_at: row.refresh_due_at,
          });
        } catch {
          log("catalog-maintenance record_issue failed");
        }
      }
    }

    let purged: number;
    try {
      purged = Number(await rpc("catalog_purge_expired", {}));
    } catch {
      log("catalog-maintenance purge 503");
      return json({ error: { code: "upstream_unavailable" } }, 503);
    }
    // Every open issue, including those a member's opening recorded: an
    // airing work renumbered long before its 5 months shows only here.
    let issues: unknown[];
    try {
      issues = (await rpc("catalog_open_issues", {})) ?? [];
    } catch {
      log("catalog-maintenance open_issues 503");
      return json({ error: { code: "upstream_unavailable" } }, 503);
    }
    // Counts and Tied ids only: no TMDB value in the log.
    log(
      `catalog-maintenance due=${due.length} refreshed=${refreshed} stopped=${stopped.length} cut=${cut} purged=${purged} open=${issues.length}`,
    );
    if (dueFailed) {
      return json({ error: { code: "upstream_unavailable" }, purged }, 503);
    }
    return json({ data: { refreshed, stopped, cut, purged, issues } }, 200);
  };
}
