# Hosting the web app

Study of [#77](https://github.com/PhilJordan18/Tied/issues/77). Vendor pages read on 2026-12-22 and 2026-12-23; prices and features change, read them again before paying. **Nothing is deployed**: no account was opened, no service created.

**Recommendation: Cloudflare Workers, static files only.** Railway is the alternative, and works with the same build. The decision is Philippe's.

## Why Cloudflare

| | Cloudflare Workers, static files | Railway, static website |
|---|---|---|
| Price of the site | [$0, static requests free and unlimited](https://developers.cloudflare.com/workers/static-assets/billing-and-limitations/) | [$0](https://docs.railway.com/pricing/plans) |
| Custom domain | Included. The domain must [be on Cloudflare](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/); `nexusvault.dev` is (public DNS lookup) | Free plan: 0 in the [price table](https://railway.com/pricing), 1 in the [guide](https://docs.railway.com/websites). Hobby, $5 a month: 2 |
| Log of the paths asked | [No Worker log](https://developers.cloudflare.com/workers/observability/logs/workers-logs/) for static files. Traffic by path is for [paid plans](https://developers.cloudflare.com/analytics/account-and-zone-analytics/zone-analytics/) | [HTTP log with path and IP address](https://docs.railway.com/observability/railql/data-sources), 3 to 30 days by plan. Not stated for static websites; no way found to turn it off |
| Path that is not a file | [`index.html`, status 200](https://developers.cloudflare.com/workers/static-assets/routing/single-page-application/) | [Setting "Fallback file"](https://docs.railway.com/websites) = `index.html` |
| Response headers | [`_headers`](https://developers.cloudflare.com/workers/static-assets/headers/) | `_headers`, same form for our single rule |
| Cache by default | Everything is checked again at each visit | One year for files in `assets/`, checked again for the rest |
| Going back | [Previous version, from the dashboard or `wrangler rollback`](https://developers.cloudflare.com/workers/configuration/versions-and-deployments/rollbacks/) | Previous deployment, from the dashboard |
| Upload of a folder built here | `wrangler deploy` | Not described: `railway up --website` builds the project itself, which would go round our check |

The two points that decide: the path log, and publishing exactly the folder that was checked. Cloudflare itself [advises Workers rather than Pages](https://developers.cloudflare.com/pages/) for new sites.

## What is ready

| File | Role |
|---|---|
| [`tool/ci/web_publication.py`](../tool/ci/web_publication.py) | Checks the values, builds, checks the result. Publishes nothing |
| [`web/_headers`](../web/_headers) | Security headers, copied into the build. The command fills in the Supabase address |
| [`wrangler.jsonc`](../wrangler.jsonc) | Cloudflare: which folder, and `index.html` for any path that is not a file |

```bash
python3 tool/ci/web_publication.py config/supabase.<name>.json
```

### What the command refuses

- **Values**: `TIED_DATA_SOURCE` is not `supabase`; `SUPABASE_URL` is not the `https` address of a public host; the key is not a public one; `TIED_PUBLIC_ADDRESS`, if given, is not a public `https` address; a name it does not know is present. This is the control that [record 0004](decisions/0004-dependency-injection.md) asked of #77.
- **Result**: no `SUPABASE_URL` in it; an `sb_secret_` key; a signed token whose role is not `anon`, which covers older `service_role` keys and the TMDB read token; `_headers` missing.

It starts by deleting the earlier `build/web` and always makes a new release build, so after a refusal there is nothing left to publish. It names the problem, never the value.

**Limits.** Nothing stops a person from uploading another folder by hand: the rule is to publish only what this command has just made. TMDB's short key has no shape that can be recognised in a build; the list of known names, each with its own form, is what stops it.

### Headers

| Header | Why |
|---|---|
| `Referrer-Policy: no-referrer` | Other sites never learn which page a person came from |
| `X-Robots-Tag: noindex` | The trial stays out of search engines. To be listed later, remove this line and publish again |
| `X-Content-Type-Options: nosniff` | A file is never read as another type |
| `Content-Security-Policy` | The page only loads and contacts what is listed below, and cannot be shown inside another site |

### What the app contacts

| Address | When | What it learns |
|---|---|---|
| The site itself | Always. The drawing engine is served from here too, not from Google's CDN (`--no-web-resources-cdn`) | IP address, and the address asked, room identifiers included. Never an invitation token |
| The Supabase project | Sign-in and data | IP address, account and content |
| `fonts.gstatic.com` (Google) | Only when a character is missing from our fonts, for example a Japanese title | IP address, and which group of characters |
| `image.tmdb.org` | Posters, once screens show them | IP address, and which poster |

The privacy text ([#85](https://github.com/PhilJordan18/Tied/issues/85)) has to name all four. Adding another service later means adding it to `web/_headers`, or the browser blocks it.

### Cache

`--web-content-hash` puts a hash in the names of `main.dart.*.js` and of every file under `assets/`: a new version has new names. `index.html`, `flutter_bootstrap.js` and `canvaskit/` keep theirs and must be checked again at each visit. Both hosts do that by default, so `_headers` says nothing about the cache.

**Known limit**: a missing file gets `index.html` with status 200, not 404. A tab left open during a publication could receive a page instead of a file; reloading fixes it.

## Invitation links

The token travels after the `#`: `/invite#<token>` ([study](https://github.com/PhilJordan18/Tied/issues/77#issuecomment-7963642609), coded in [#163](https://github.com/PhilJordan18/Tied/pull/163)). A browser does not send that part, so no host can log it.

On the web, a link starts with the address the site is served from. A phone uses `TIED_PUBLIC_ADDRESS`: set it to the public address in the builds made for phones. **If the address changes, links already sent stop working.**

## Supabase

- Sign-in uses a code typed in the app, so it needs no redirect address. `Site URL` should still be the public address, since Supabase offers it to e-mail templates; the redirect list can stay empty.
- **Recommendation: a separate project for the public site**, not `tied-dev`: test data and real people do not mix, and a migration can be tried before it reaches them. The free plan allows [two active projects](https://supabase.com/pricing). It needs its own migrations, functions, e-mail templates and sending key.

## Cost

| | At rest | A few friends | First thing to pay |
|---|---|---|---|
| Site, Cloudflare | $0 | $0 | None at our size |
| Site, Railway | $0 | $0, or $5 a month for the domain | Hobby |
| [Supabase](https://supabase.com/pricing) | $0 | $0: 500 MB of database, 5 GB of traffic a month | Pro, from $25 a month, about $10 more for a second project |
| [Resend](https://resend.com/docs/knowledge-base/account-quotas-and-limits), sign-in codes | $0 | $0: 100 e-mails a day, 3,000 a month | $20 a month |

A first visit downloads about 3.5 MB compressed, of which 2.1 MB is the drawing engine; the next ones only check that nothing changed.

- **Pause.** A free Supabase project is [paused after about a week with too little activity](https://supabase.com/docs/guides/platform/free-project-pausing), with an e-mail a week before. The site opens, but nobody can sign in. It can be resumed from the dashboard, data included, for one year.
- **No backup** on the free plan: acceptable for a trial if people are told, not for a launch.
- **Sign-in e-mails**: [30 an hour](https://supabase.com/docs/guides/auth/rate-limits) by default with our own sender, which can be raised. An e-mail beyond a limit is lost, not delayed.

## Confirmed and unknown

| Claim | Status |
|---|---|
| The app opens on a deep address, with the headers above and no blocked request | Confirmed on this Mac, in the built-in browser, with a local server that applies `_headers` |
| The server receives no invitation token | Confirmed in that server's log |
| Japanese text and a TMDB poster are shown under the policy, and another site's image is blocked | Confirmed with a test page built with the same options |
| Real headers, compression, certificate, domain and logs of the host | **Unknown** until a real deployment |
| `_headers` also applies to the `index.html` sent for a deep address | **Unknown**: the documentation does not say. First thing to check |
| Requests to Supabase under the policy | **Unknown** with a hosted project; its address is allowed |
| Safari and Firefox | **Not tried** |

## Going online, step by step

Draft of a card that does not exist yet: #85 excludes a public deployment. **Every step is Philippe's.** He creates the accounts and enters the keys himself.

1. Decide: the host, the address (for example `tied.nexusvault.dev`), and the Supabase project.
2. Supabase: create the project, apply the migrations and the `catalog` function, set the TMDB token as a function secret, the sender and the e-mail templates, and `Site URL`.
3. Write `config/supabase.<name>.json` with the project's address, its public key, `"TIED_DATA_SOURCE": "supabase"` and the public address. Git ignores this file.
4. Run `python3 tool/ci/web_publication.py config/supabase.<name>.json` and read "Ready in build/web".
5. Sign in to Cloudflare with `npx wrangler login`. In `wrangler.jsonc`, add `"routes": [{ "pattern": "<address>", "custom_domain": true }]`: the address and its certificate are created by the publication. Without this line the site has no public address: the `workers.dev` one is closed on purpose.
6. Publish: `npx wrangler deploy`.
7. Check: the site opens; reload `/me/appearance`; `curl -sI https://<address>/rooms/x` shows the four headers; sign in; open an invitation from another device; look at the Cloudflare dashboard for any path log.
8. To go back: Workers & Pages → `tied` → Deployments → Rollback. The database does not go back with it.
