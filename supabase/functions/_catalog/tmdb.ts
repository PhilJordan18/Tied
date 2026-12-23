// Shared by `catalog` and `catalog-maintenance`: the answer codes and the one
// way to call TMDB. Contract: docs/catalog/access-layer.md.

export type Code =
  | "invalid_request"
  | "unauthenticated"
  | "not_found"
  | "under_review"
  | "too_large"
  | "quota_exceeded"
  | "upstream_unavailable"
  | "upstream_timeout"
  | "misconfigured";

export const STATUS: Record<Code, number> = {
  invalid_request: 400,
  unauthenticated: 401,
  not_found: 404,
  under_review: 409,
  too_large: 422,
  quota_exceeded: 429,
  upstream_unavailable: 503,
  upstream_timeout: 504,
  misconfigured: 500,
};

export class Failure extends Error {
  constructor(readonly code: Code, readonly retryAfter?: string) {
    super(code);
  }
}

const TMDB = "https://api.themoviedb.org/3";
// Agreed with #76: one attempt, the client owns retries within its 8 s budget.
export const UPSTREAM_TIMEOUT_MS = 2500;

export type Upstream = {
  fetch: typeof fetch;
  token: string | undefined;
  /** Tests only; the default is the budget agreed on #76. */
  timeoutMs?: number;
};

export async function upstream(deps: Upstream, path: string) {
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
