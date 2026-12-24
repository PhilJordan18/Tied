# Hosting the web app

Study of [#77](https://github.com/PhilJordan18/Tied/issues/77). Vendor pages read on 2026-12-22 and 2026-12-23; prices and features change, read them again before paying. A trial site without a backend was put on Railway on 2026-12-24 ([#175](https://github.com/PhilJordan18/Tied/issues/175)); what it proved is marked **trial** below. **No site uses `tied-dev` yet.**

**Decision by Philippe, 2026-12-23** ([#77](https://github.com/PhilJordan18/Tied/issues/77#issuecomment-8007502358)): the site on **Railway**, as a static website, with **`tied-dev`** as its database for the trial with friends, at `tied.nexusvault.dev`.

## Why Railway

The study first leaned towards Cloudflare Workers, for its price and because it keeps no log of static files. Philippe already pays for Railway Pro, which removes the price difference, and the invitation token no longer reaches any host. Cloudflare stays the alternative: the same build and the same `_headers` work there.

| | Railway, static website | Cloudflare Workers, static files |
|---|---|---|
| Price of the site | [$0](https://docs.railway.com/pricing/plans) on top of the plan | [$0, static requests free and unlimited](https://developers.cloudflare.com/workers/static-assets/billing-and-limitations/) |
| Custom domain | Included in Pro. A CNAME and a TXT record, [wherever the DNS is](https://docs.railway.com/networking/domains/working-with-domains) | Included; the domain must [be on Cloudflare](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/) |
| Log of the paths asked | [HTTP log with path and IP address](https://docs.railway.com/observability/railql/data-sources), [30 days on Pro](https://docs.railway.com/observability/logs). **Trial**: no visit shown for a static website, neither in the dashboard nor by `railway logs --http`. What Railway keeps on its side is not stated | [No Worker log](https://developers.cloudflare.com/workers/observability/logs/workers-logs/) for static files |
| Path that is not a file | [`web/_redirects`](../web/_redirects), status 200 (**trial**) | [`index.html`, status 200](https://developers.cloudflare.com/workers/static-assets/routing/single-page-application/) |
| Cache by default | Everything is checked again at each visit (**trial**), `assets/` included | Everything is checked again at each visit |
| Going back | Previous deployment, from the dashboard (**trial**) | Previous version, from the dashboard |
| Upload of a folder built here | [`railway up <folder>`](https://docs.railway.com/cli/up); served as it is (**trial**) | Yes |

## What is ready

| File | Role |
|---|---|
| [`tool/ci/web_publication.py`](../tool/ci/web_publication.py) | Checks the values, builds, checks the result. Publishes nothing |
| [`web/_headers`](../web/_headers) | Security headers, copied into the build. The command fills in the Supabase address |
| [`web/_redirects`](../web/_redirects) | Sends every address that is not a file to `index.html` |

```bash
python3 tool/ci/web_publication.py config/supabase.<name>.json
```

### What the command refuses

- **Values**: `TIED_DATA_SOURCE` is not `supabase`; `SUPABASE_URL` is not the `https` address of a public host; the key is not a public one; `TIED_PUBLIC_ADDRESS`, if given, is not a public `https` address; a name it does not know is present. This is the control that [record 0004](decisions/0004-dependency-injection.md) asked of #77.
- **Result**: no `SUPABASE_URL` in it; an `sb_secret_` key; a signed token whose role is not `anon`, which covers older `service_role` keys and the TMDB read token; `_headers` or `_redirects` missing; the sample data of `lib/data/fixtures/`, which only a build on `fixtures` keeps; the description of the Flutter template.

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

**Known limit**: a missing file gets `index.html` with status 200, not 404. A tab left open during a publication could receive a page instead of a file; reloading fixes it. Railway keeps that answer in its own cache, but a new version replaces it: checked in the trial with a file asked before it existed.

## Invitation links

The token travels after the `#`: `/invite#<token>` ([study](https://github.com/PhilJordan18/Tied/issues/77#issuecomment-7963642609), coded in [#163](https://github.com/PhilJordan18/Tied/pull/163)). A browser does not send that part, so no host can log it.

On the web, a link starts with the address the site is served from. A phone uses `TIED_PUBLIC_ADDRESS`: set it to the public address in the builds made for phones. **If the address changes, links already sent stop working.**

## Supabase

- Sign-in uses a code typed in the app, so it needs no redirect address. `Site URL` should still be the public address, since Supabase offers it to e-mail templates; the redirect list can stay empty.
- **`tied-dev` serves the trial.** Both free places of Philippe's account are taken, so there is no separate project for now. Its test data is removed before friends come, development stays on the local stacks and in CI, and a migration reaches it only once tested, after an export by hand.
- Before opening Tied to more people: a paid Supabase plan, for its backups and because it is never paused.

## Cost

| | At rest | A few friends | First thing to pay |
|---|---|---|---|
| Site, on the Railway Pro plan already paid | $0 more | $0 more | None at our size |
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
| Railway serves the uploaded files unchanged, compressed, over HTTPS | Confirmed in the trial, file by file. It adds one file, `Caddyfile`: a standard setting, without a secret |
| `_headers` also applies to the `index.html` sent for a deep address | Confirmed in the trial |
| The final domain and its certificate | **Unknown** until part 3 |
| Requests to Supabase under the policy | **Unknown** with a hosted project; its address is allowed |
| Safari and Firefox | **Not tried** |

## Going online, step by step

Followed in [#175](https://github.com/PhilJordan18/Tied/issues/175). **Every step is Philippe's**: he signs in and enters the keys himself. Each part needs its own GO.

**The rule that comes first**: sign-in and sign-up already work on `tied-dev`, with or without tables. A site built with its values is therefore open to any visitor. No such site goes online before sign-up is **closed and proved closed** with `signup-check.sh` ([procedure](https://github.com/PhilJordan18/Tied/issues/175#issuecomment-8042121832)), and the proof is made again before every upload.

The parts are done in this order. Parts 1, 2 and 3 are slices 2, 3 and 4 of the plan in #175.

### 1. Try the upload, at Railway's own address

Railway gives a public address [as soon as the first upload](https://docs.railway.com/websites). This trial has **no backend**: nobody can sign in or create an account from it.

1. Write `config/supabase.trial.json` with an address that cannot exist (`https://trial.invalid`), a made-up public key and `"TIED_DATA_SOURCE": "supabase"`. **No value of `tied-dev`.** Git ignores this file.
2. `python3 tool/ci/web_publication.py config/supabase.trial.json`, and read "Ready in build/web".
3. In Railway, create an empty project `tied`. Do not connect the GitHub repository: Railway would build the site itself, without our check.
4. `railway login`, `railway link`, then:

   ```bash
   railway up build/web --path-as-root --no-gitignore --website --environment production
   ```

5. In the service settings: *Website type* = Static site; **Output directory** and *Fallback file* empty. With `dist` as output directory, the deployment fails and the earlier version stays online. Settings apply to the next upload: add `--service <name>` to it, or a second service may be created.
6. Settings → Networking → *Generate Domain*, then check the address:
   - `curl -sI https://<address>/rooms/x` answers 200 with the four headers;
   - the `main.dart.<hash>.js` it serves has the same name as in `build/web`: nothing was built again;
   - a file of `assets/` has a hash in its name if its `Cache-Control` lasts a year. `--web-content-hash` puts one in all of them today; a file without it would stay old after an update;
   - `/me/appearance` opens after a reload.

**If Railway builds something or drops a header, stop here.** The other way is to run our command inside Railway's build. No invitation is sent from this address: links stop working when it changes.

### 2. `tied-dev`

Prepared with Infrastructure and Catalogue, in its own GO. In this order:

1. **Close sign-up, and prove it** with `signup-check.sh`. During the trial, only the people Philippe adds can sign in. Each is added **with the address already confirmed**, never with Supabase's invitation, which sends a link and leaves the address refused ([tried locally](https://github.com/PhilJordan18/Tied/issues/175#issuecomment-8037884538)).
2. **Read its state**: applied migrations, accounts, GitHub integration. *Deploy to production* was [off](https://github.com/PhilJordan18/Tied/issues/71#issuecomment-7322013393); turned on, it would apply migrations by itself at each merge into `main`.
3. **Export**, kept outside the repository since it holds personal data, and restored once in a disposable local database: an export nobody has restored is not a backup.
4. **Remove the test data**, from a list of accounts and rows that Philippe has read and accepted.
5. **Migrations** of `dev`, the one of [#172](https://github.com/PhilJordan18/Tied/pull/172) included.
6. **Functions**, only after the migrations: `catalog` and `catalog-maintenance` together, with the secrets `TMDB_READ_TOKEN` and `CATALOG_MAINTENANCE_SECRET`, and **a daily call of `catalog-maintenance` set up at the same time**. `import` may not go online without it: see the [conditions](catalog/access-layer.md).
7. **Checks**: `catalog` refuses a forged token, the public key alone and a call without a session; `catalog-maintenance` refuses a wrong secret and answers 200 once with the right one; a removed member reads nothing.

### 3. The site on `tied-dev`, at the final address

Only once part 2 is complete.

1. Run `signup-check.sh` again. Then build with the address and public key of `tied-dev`, and upload that build. **The same two steps, in that order, at every later upload.**
2. Service → Settings → Networking → *+ Custom Domain*, and type `tied.nexusvault.dev`. Railway shows two records: a CNAME and a TXT.
3. In Cloudflare, `nexusvault.dev` → DNS → Records, add both exactly as shown, with the CNAME on **DNS only** (grey cloud). Railway then makes the certificate itself, and the encryption mode of the whole domain is left alone. Turning the proxy on needs the mode [Full for the domain](https://docs.railway.com/networking/domains/working-with-domains).
4. Wait for the green check: often minutes, up to 72 hours.
5. In Supabase, set `Site URL` to this address. In the builds made for phones, set `TIED_PUBLIC_ADDRESS`.
6. Remove the address generated in part 1.

### 4. Check, and go back

Sign in, create a room, open its invitation from another device, look for any log of visits. Tell the friends that Railway may keep paths and IP addresses. To go back: Deployments → the previous one → *Rollback*. The database does not go back with it.
