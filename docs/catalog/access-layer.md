# Catalog access layer

Contract of the Supabase Edge Function `catalog`, [#32](https://github.com/PhilJordan18/Tied/issues/32), slice 1. Code: `supabase/functions/catalog/`.

The function is the only path from the app to TMDB ([decision 0005](../decisions/0005-catalog-source.md)). It keeps the TMDB read token on the server and returns a small projection with the TMDB credit.

**Slice 1 stores nothing.** Persistence into the tables of #72, with Tied ids and the 6-month refresh, is slice 2.

## Call

`GET {SUPABASE_URL}/functions/v1/catalog?op=…`, with `Authorization: Bearer <access token of a signed-in user>`.

| `op` | Parameters | Returns |
|---|---|---|
| `search` | `query` (1 to 100 characters), `language` | Series and films matching the query; people are dropped |
| `work` | `kind` (`tv` or `movie`), `id`, `language` | A series with its seasons, or a film |
| `season` | `id` (the series), `season` (0 to 999; 0 = specials), `language` | The episodes of that season, with their `type` |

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
| `unauthenticated` | 401 | No user session: missing token, the anonymous key, an anonymous sign-in or an expired token | `authExpired` |
| `not_found` | 404 | TMDB has no such id | `notFound` |
| `quota_exceeded` | 429 | TMDB rate limit. `Retry-After` is passed on when it is a number of seconds. | `tooManyRequests`, never retried automatically |
| `misconfigured` | 500 | The function has no TMDB token | `server` |
| `upstream_unavailable` | 503 | TMDB 5xx, network failure, a redirect, or TMDB refusing the server's token (401 or 403), which must not read as "sign in again" | `server` |
| `upstream_timeout` | 504 | TMDB did not send its full answer within 2.5 s: headers and body share one deadline | `server` |

**Time and retries**, agreed on [#76](https://github.com/PhilJordan18/Tied/issues/76#issuecomment-7938599618): one upstream attempt and no server-side retry; the client's `withRetry` owns retries within its 8 s budget. With a 2.5 s timeout per attempt and waits of 0.5 s and 2 s, three full attempts would take 10 s: so the 8 s budget allows one complete retry, and the second retry is cut after about 0.5 s. This is accepted (QA & Integration, 2026-12-22); lowering the timeout to 1.8 s would be needed for three complete attempts.

## Access and caching

- **Signed-in users only.** The Supabase gateway checks the token's signature (`verify_jwt`, declared in `supabase/config.jsonc`). The function then requires `role = authenticated`, not an anonymous sign-in (`is_anonymous`), and an unexpired `exp`: the anonymous key also passes the gateway, and so does the service role, which is refused here too.
- **`verify_jwt` must never be turned off for this function**, and it must not be deployed with `--no-verify-jwt`. The function reads the claims but does not check the signature itself: without the gateway, a forged token would be accepted. `tied-dev` already publishes an ES256 signing key; the local gateway accepts a real ES256 session and refuses a forged one (QA & Integration, 2026-12-22). The same forged tokens are to be replayed on `tied-dev` after deployment.
- **CORS** headers are on every response, errors and the `OPTIONS` preflight included, so the web app can call it.
- **`Cache-Control: private, max-age=<TMDB's own max-age>`** on success, and `no-store` on errors or when TMDB gives no `max-age`. Nothing is cached by shared caches, and nothing for longer than TMDB allows.

## Running it locally

The token stays in a file outside the repository, never in a command line or a log.

```bash
npx --yes supabase@3.4.0 start
npx --yes supabase@3.4.0 functions serve catalog --env-file <file outside the repo with TMDB_READ_TOKEN=…>
```

Call it with the access token of a test user of the local stack.

Tests, with a mocked TMDB and no network:

```bash
docker run --rm --network none -v "$PWD/supabase/functions:/fn" -w /fn --entrypoint deno denoland/deno:2.1.4 test .
```

The same image runs `fmt --check .`, `lint .` and `check catalog/index.ts`; the tests need no permission. The version is in `supabase/functions/.dvmrc`, which CI reads (#75). Deno 2.1.4 is the version the local Edge Runtime reports (`supabase-edge-runtime-1.79.5`).

## Known limits

- **Search reads TMDB's first page only** (20 results), in TMDB's order. The app (#33) lists animated works first, then the others under "Hors animation · Not animated"; `animation` = false does not prove live action. TMDB does not say which alternative title matched, so the app shows the original title whenever it differs, and nothing more.

- **No per-user rate limit.** Every signed-in account shares the one TMDB token. If one account loops, every user gets `quota_exceeded`. To be set before sign-up opens beyond the test group: a limit per user, or a cache that serves repeated searches (slice 2).

**Not deployed.** Slice 1 is local only. Philippe sets the secret and deploys the function on `tied-dev` himself, after the merge.
