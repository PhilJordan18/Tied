# Catalog access layer

Contract of the Supabase Edge Functions `catalog` and `catalog-maintenance`, [#32](https://github.com/PhilJordan18/Tied/issues/32), slices 1 and 2. Code: `supabase/functions/catalog/`, `supabase/functions/catalog-maintenance/`, and `supabase/functions/_catalog/` for what they share.

The function is the only path from the app to TMDB ([decision 0005](../decisions/0005-catalog-source.md)). It keeps the TMDB read token on the server and returns a small projection with the TMDB credit.

**Slice 1 stores nothing.** Slice 2 adds `import`, which saves a title into the tables of #72 with Tied ids, and `catalog-maintenance`, which keeps those rows within 6 months. The SQL side (`catalog_import_work` and five other functions, `service_role` only) is the migration Infrastructure writes; its rules are in [the slice 2 plan, revision 6](https://github.com/PhilJordan18/Tied/issues/32#issuecomment-8000195930).

## Call

`GET {SUPABASE_URL}/functions/v1/catalog?op=…`, with `Authorization: Bearer <access token of a signed-in user>`.

| `op` | Parameters | Returns |
|---|---|---|
| `search` | `query` (1 to 100 characters), `language` | Series and films matching the query; people are dropped |
| `work` | `kind` (`tv` or `movie`), `id`, `language` | A series with its seasons, or a film |
| `season` | `id` (the series), `season` (0 to 999; 0 = specials), `language` | The episodes of that season, with their `type` |

### `import` (slice 2)

`POST {SUPABASE_URL}/functions/v1/catalog?op=import`, same token, with one of these bodies (1 KB at most, no other key):

| Body | Does |
|---|---|
| `{ "ref": { "provider": "tmdb", "kind": "tv" \| "movie", "id": "…" } }` | Reads TMDB, then saves the title of a search result, or brings it up to date when it is due, and returns its Tied id. TMDB is read on every call; the SQL function writes only when the work is new or due. Importing a known title returns the same id. |
| `{ "work_id": "<uuid>" }` | For a work opened from Tied: reads it again only when it is airing and was read more than 24 hours ago. The daily call uses 20 hours, because its two runs are a little less than a day apart; here nothing asks for less than a day. The TMDB reference is read on the server; otherwise the same id comes back without a TMDB request. |

Answer: `{ "data": { "work_id": "<uuid>" } }`, `Cache-Control: no-store`. Nothing says whether the title was new: that would tell a member what someone else had opened. It is idempotent, so the client's `withRetry` may retry it.

- **Reads:** a series is one request, `append_to_response=translations,season/0,…,season/18` (TMDB allows 20 items). Further seasons go 20 per request, together. A season TMDB leaves out of the answer, or sends without its episode list, is read on its own, which covers `season/N` not being honoured (it is not documented); if it still has no episode list, the import fails and writes nothing. A film is one request.
- **Only aired episodes**, as of the import date in UTC. An undated regular episode is kept only when a later one has aired. An episode TMDB numbers 0 is left out: Tied numbers start at 1. A season is split into parts at its `mid_season` episodes; a part exists only once an episode follows the break.
- **Titles:** English in `title`, French from `translations` (France first) in `title_fr`, and the original.
- **All or nothing, within 5 s:** any failed TMDB request writes nothing; past 5 s on the server the answer is `upstream_timeout`. The write is not started when less than its own 2 s are left, so nothing commits after that answer.
- **Refused:** an adult title or a film not yet released is `not_found`; more than 60 seasons or 3,000 episodes is `too_large`.

`language` is the **language of titles**: `en-US` (default) or `fr-FR`. It is not a country. TMDB has no `fr-CA` titles and falls back to the original title (observed on 2026-12-22), so `fr-CA` is refused. A viewing country belongs to availability (#35).

`id` and `season` are digits only. Every parameter is checked before any TMDB address is built; a bad one returns `invalid_request` and TMDB is never called.

## Response

```json
{
  "data": { ... },
  "attribution": {
    "source": "TMDB",
    "notice": "This product uses the TMDB API but is not endorsed or certified by TMDB.",
    "link": "https://www.themoviedb.org",
    "logo_rules": "https://www.themoviedb.org/about/logos-attribution"
  }
}
```

The app shows the credit wherever this data appears, and in About/Credits, with the approved TMDB logo bundled in the app, following `logo_rules` (`source-evaluation.md` §3.1).

### Fields

| Operation | Fields of `data` |
|---|---|
| `search` | `results[]`: `ref`, `kind` (`series` or `film`), `title`, `original_title`, `date`, `animation`, `poster_url` |
| `work`, series | `ref`, `kind`, `title`, `original_title`, `date`, `animation`, `poster_url`, `seasons[]` (`ref`, `number`, `title`, `episode_count`, `date`) |
| `work`, film | `ref`, `kind`, `title`, `original_title`, `date`, `runtime`, `animation`, `poster_url` |
| `season` | `ref`, `number`, `episodes[]` (`ref`, `number`, `title`, `date`, `runtime`, `type`) |

- **`ref`** is `{ "provider": "tmdb", "kind": "tv" | "movie" | "season" | "episode", "id": "…" }`. It is **opaque and provisional**: the app may send it back to this function, but it never shows it, never stores it as an identity, and never treats it as a Tied id. Slice 2 replaces it with Tied ids (`model.md` §6).
- **`animation`** is `true` when TMDB lists the Animation genre. It tells apart the animated film `504253` from the live-action film `449132` (#29).
- **`type`** is TMDB's `episode_type` (`standard`, `mid_season`, `finale`, …). It helps place a part boundary; it is not a Tied episode kind.
- **`poster_url`** is a hot link to `image.tmdb.org`. No image is copied.
- An absent value is `null`. No synopsis, cast or rating is returned.

Every field is in `source-evaluation.md` §4.3 (*allowed to store*, 6 months at most). Slice 1 stores none of them.

## Errors

`{ "error": { "code": "…" } }`. **The client relies on the HTTP status, not on the body, for 401:** an expired or forged token is refused by the Supabase gateway before the function runs, with the gateway's own body (`{"code":"UNAUTHORIZED_…"}`). No upstream body, header or token is ever echoed. Upstream calls refuse redirects, so the token never goes to another host.

| Code | HTTP | Cause | Client kind (#76) |
|---|---|---|---|
| `invalid_request` | 400 | Bad or missing parameter, wrong method | `refused` |
| `unauthenticated` | 401 | No user session: missing token, the anonymous key, an anonymous sign-in, an expired token, a token without an account id, or an account that is blocked or deleted (#183) | `authExpired` |
| `not_found` | 404 | TMDB has no such id; for `import`, also an adult title or a film not yet released | `notFound` |
| `under_review` | 409 | `import`: a `catalog_renumbered` refusal reached the function. Since plan revision 7 the SQL function returns the stored work instead, so this is a fallback | `refused` |
| `too_large` | 422 | `import`: more than 60 seasons or 3,000 episodes | `refused` |
| `quota_exceeded` | 429 | TMDB rate limit. `Retry-After` is passed on when it is a number of seconds. | `tooManyRequests`, never retried automatically |
| `misconfigured` | 500 | The function has no TMDB token, no service role in its environment, or, for `import`, a payload the database refuses (a defect here) | `server` |
| `upstream_unavailable` | 503 | TMDB 5xx, network failure, a redirect, or TMDB refusing the server's token (401 or 403), which must not read as "sign in again" | `server` |
| `upstream_timeout` | 504 | TMDB did not send its full answer within 2.5 s: headers and body share one deadline. For `import`, also the whole operation past 5 s | `server` |

For `import`, `upstream_unavailable` also covers the database being unreachable.

**Time and retries**, agreed on [#76](https://github.com/PhilJordan18/Tied/issues/76#issuecomment-7938599618): one upstream attempt and no server-side retry; the client's `withRetry` owns retries within its 8 s budget. With a 2.5 s timeout per attempt and waits of 0.5 s and 2 s, three full attempts would take 10 s: so the 8 s budget allows one complete retry, and the second retry is cut after about 0.5 s. This is accepted (QA & Integration, 2026-12-22); lowering the timeout to 1.8 s would be needed for three complete attempts.

## Access and caching

- **Signed-in users only.** The Supabase gateway checks the token's signature (`verify_jwt`, declared in `supabase/config.jsonc`). The function then requires `role = authenticated`, not an anonymous sign-in (`is_anonymous`), and an unexpired `exp`: the anonymous key also passes the gateway, and so does the service role, which is refused here too.
- **`verify_jwt` must never be turned off for this function**, and it must not be deployed with `--no-verify-jwt`. The function reads the claims but does not check the signature itself: without the gateway, a forged token would be accepted. `tied-dev` already publishes an ES256 signing key; the local gateway accepts a real ES256 session and refuses a forged one (QA & Integration, 2026-12-22). The same forged tokens are to be replayed on `tied-dev` after deployment.
- **The account is active (#183).** Before any operation, the function asks `is_active_account(p_account_id)` with the token's `sub`, through PostgREST with the service role (2 s at most). Only an exact `true` lets the request through, before any call to TMDB. `false` (blocked or deleted) gives `401 unauthenticated`, so someone blocked loses the catalog at their next request rather than when their token ends. Any other answer, an error or a timeout gives `503 upstream_unavailable`: a slow database never signs anyone out. For `import`, the check counts in the 5 s. The function must not go online before the migration of #183's first slice, which creates `is_active_account`: every request would then answer 503.

- **The service role key** is read from the function's environment (`SUPABASE_SERVICE_ROLE_KEY`, set by Supabase) and used only to call the SQL functions through PostgREST. It is never in an answer or a log, and the client never gets it.
- **CORS** headers are on every response, errors and the `OPTIONS` preflight included, so the web app can call it.
- **`Cache-Control: private, max-age=<TMDB's own max-age>`** on success, and `no-store` on errors or when TMDB gives no `max-age`. Nothing is cached by shared caches, and nothing for longer than TMDB allows.

## `catalog-maintenance` (slice 2)

Keeps every TMDB-derived row within 6 months of its fetch (`model.md` §6). Not for users.

- **Who may call it:** the gateway's JWT check is **off** for this function only (`supabase/config.jsonc`). The function requires the header `x-tied-maintenance` equal to the secret `CATALOG_MAINTENANCE_SECRET` (its own random value, 32 characters or more), compared in constant time. Anything else gets 401 before any work: a user's JWT, the anonymous key, the service role, a forged token, a missing or wrong header. A missing or short secret on the server refuses everyone.
- **Call:** `POST …/functions/v1/catalog-maintenance?limit=25` (1 to 100).
- **Refresh first, within 60 s:** refreshes stop at 60 s, or at TMDB's first `quota_exceeded` (nothing recorded, the rest stays due), so the purge always runs; `cut` says which (`time`, `quota` or `null`). The works listed by `catalog_due_works` are imported again, one after the other: those past 5 months first (works with an open issue last), then, in the places left, the airing works somebody watches, fetched more than 20 hours ago (#23). So one run reads 25 airing works at most, fewer when TMDB is slow; the others wait for the next day, the oldest fetch first.
- **A refresh that stops** writes nothing and is recorded in `catalog_refresh_issues`: by the SQL function itself for `renumbered` (also when a member opens the title) and `locked_difference`, by a second call (`catalog_record_issue`) for `not_found` (TMDB 404) and `upstream`. A work has one open issue at most. A passing failure (TMDB or the database does not answer) of an airing work that is not past its 5 months opens no issue: it is in this run's `stopped`, and tried again the next day. It keeps its place, first among the airing works, so 25 lasting failures would hold back the others. Only an import that wrote the payload closes an issue. Philippe reads that table in Supabase Studio.
- **The purge runs in every case** where the database answers: after a TMDB failure, a quota stop, the time limit, or a due list that cannot be read (then the answer is 503, with `purged`).
- **Purge second:** `catalog_purge_expired()` removes what is past `fetched_at` + 6 months − 3 days. A purged work keeps its Tied id, numbers and progress, and shows « Titre inconnu · Unknown title ».
- **Answer:** `{ "data": { "refreshed": n, "stopped": [{ "work_id", "reason" }], "cut": "time" | "quota" | null, "purged": n, "issues": [...] } }`. `stopped` is this run's; `issues` is every open issue (`catalog_open_issues()`), those recorded by a member's opening included. The log holds counts only, never a TMDB value.

Operator command, for a run by hand. The daily call is set on the hosted project together with the functions ([web-hosting.md](../web-hosting.md), step 6). The header is kept in a file outside the repository, mode 600, holding one line `x-tied-maintenance: <secret>`. It is never typed, and never passed in curl's arguments, which other processes on the machine can read:

```bash
curl -sS -X POST "$SUPABASE_URL/functions/v1/catalog-maintenance" -H @"<header file outside the repo>"
```

**Re-attaching a purged work by hand:** `catalog_relink_work(work_id, payload)`, `service_role` only, in the SQL editor. It works only while nobody has searched and opened the same title again: after that, the TMDB id belongs to the new work and the function refuses. Nothing merges two works.

## Running it locally

The token stays in a file outside the repository, never in a command line or a log.

```bash
npx --yes supabase@3.4.0 start
npx --yes supabase@3.4.0 functions serve --env-file <file outside the repo with TMDB_READ_TOKEN=… and CATALOG_MAINTENANCE_SECRET=…>
```

Call it with the access token of a test user of the local stack.

Tests, with a mocked TMDB and no network:

```bash
docker run --rm --network none -v "$PWD/supabase/functions:/fn" -w /fn --entrypoint deno denoland/deno:2.1.4 test .
```

The same image runs `fmt --check .`, `lint .` and `check catalog/index.ts catalog-maintenance/index.ts`; the tests need no permission. The version is in `supabase/functions/.dvmrc`, which CI reads (#75). Deno 2.1.4 is the version the local Edge Runtime reports (`supabase-edge-runtime-1.79.5`).

## Known limits

- **Search reads TMDB's first page only** (20 results), in TMDB's order. The app (#33) lists animated works first, then the others under "Hors animation · Not animated"; `animation` = false does not prove live action. TMDB does not say which alternative title matched, so the app shows the original title whenever it differs, and nothing more.

- **No per-user rate limit.** Every signed-in account shares the one TMDB token. If one account loops, every user gets `quota_exceeded`. To be set before sign-up opens beyond the test group: a limit per user, or a cache that serves repeated searches (slice 2).

- **Any signed-in user can trigger an import**, which costs one to a few TMDB requests. Accepted for the test group (#32 plan); a per-user limit is required before sign-up opens.
- **A renumbered work** opens as stored, and its new episodes stop arriving until Philippe resolves the issue. If it is airing, each opening reads TMDB again meanwhile (accepted; to take with the per-user limit).

**Deployed on `tied-dev`** with #175, migration first, then both functions and the daily call of `catalog-maintenance` (04:17 UTC); later updates of `catalog` follow #183. The comments of those issues say which version is online. `import` and `catalog-maintenance` still go together, and only once the slice 2 migration is in place.

**Conditions to deploy `import` on `tied-dev`** (permissions review of #170):
- **a schedule calls `catalog-maintenance` at least daily**, set up at the same time, not later: the 3-day margin before 6 months assumes it;
- **if the schedule uses `pg_cron` with `pg_net`,** the secret goes in Vault, never in the job's command text;
- **the SQL functions check every payload value** (types, lengths, dates, ids) and refuse with `catalog_payload_invalid`: TMDB data is editable by anyone with a TMDB account;
- **imports of the same title are serialised** by the SQL function (advisory lock on the reference, plan §Contract). Philippe sets the secret and deploys the function on `tied-dev` himself, after the merge.
