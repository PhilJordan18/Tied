# Catalog source evaluation

Investigation [#29](https://github.com/PhilJordan18/Tied/issues/29). Work done 2026-12-03, inside the two-day limit set on the card.

This document is a **recommendation**, not a decision. Philippe records the choice of source on #29. The terms of each source are paraphrased from its own pages; this is not legal advice. Wherever a right is not stated explicitly, it is marked `unknown` rather than read in Tied's favour.

These terms are used as working terms; [#31](https://github.com/PhilJordan18/Tied/issues/31) defines them: *work*, *season/part*, *episode*, *special*, *sequel*.

## Question and usage scenarios

Which source can Tied use to feed its catalog, which fields may it keep, and for how long?

The answer is evaluated for three scenarios. Monetisation is still an open decision.

| Scenario | Description |
|---|---|
| **A: M1** | Free product, no advertising (working assumption) |
| **B: later** | Subscription, or advertising |
| **C: distribution** | Free listing on the App Store and Google Play |

## 1. Sources examined

| Source | Role | Examined |
|---|---|---|
| [TMDB](https://www.themoviedb.org) | Main candidate | Terms in full. Structure seen on the public website. API probes pending a token ([§7](#7-pending)) |
| [AniList](https://anilist.co) | Candidate | Terms in full. API probes on the three titles |
| [Jikan](https://jikan.moe) / [MyAnimeList](https://myanimelist.net) | Candidate | Terms of Jikan and MAL in full. Probes not done: API unreachable ([§7](#7-pending)) |
| Kitsu, AniDB, TheTVDB | Secondary, terms only | Kitsu and TheTVDB read. AniDB unreachable (bot check) |
| `anime-offline-database`, `Fribb/anime-lists` | Identifier cross-references, for #31 | Licence only |

## 2. Observed results

These are structural fields only. The raw responses were kept outside every Git checkout and are not committed ([§8](#8-evidence-kept-in-this-repository)).

### 2.1 AniList: GraphQL API, no key, probed 2026-12-03 19:00–19:45 UTC

The queries are in [§9](#9-replay).

| Title | Entries returned (`id`, `format`, `episodes`) | Shape |
|---|---|---|
| *Haikyu!!* | S1 `20464` TV 25 · S2 `20992` TV 25 · S3 `21698` TV 10 · S4 `106625` TV 13 · S4 part 2 `113538` TV 12 · OVAs `20884`, `111790` · special `21348` · recap films `21120`, `21244` (relation `SUMMARY`) · films `98885`, `153658` | **One entry per season or part**, chained with `SEQUEL`/`PREQUEL`. An OVA sits between S3 and S4 in the chain. |
| *86* | `116589` TV 11 → `SEQUEL` `131586` TV 12 | Two entries. Part 2 numbering **restarts at 1**. |
| *I Want to Eat Your Pancreas* | `99750` MOVIE, `episodes: 1`, 108 min | One entry with one unit |

Episode level:
- **No episode object.** For S1 `20464`, `airingSchedule` is empty and `streamingEpisodes` holds one unrelated item, the 2024 film. An episode is identified only by (entry, number).
- **Data error.** The `streamingEpisodes` field of `131586` (*86* part 2) repeats part 1's 11 titles.

Other fields:
- **Titles:** `romaji`, `english`, `native` and `synonyms`. The French title of the film appears only among the synonyms. A search for the exact French string returned **0 results**.
- **Each entry also carries:**
  - its MAL id (`idMal`);
  - dates;
  - a cover image URL on `s4.anilist.co`;
  - `externalLinks`, which point to streaming sites (input for #30).
- **Rate limit:** the response header said `x-ratelimit-limit: 30`, which matches the "degraded" limit announced in the docs.

### 2.2 TMDB: public website, 2026-12-03 ~19:40 UTC (API pending)

| Title | Id | Shape |
|---|---|---|
| *Haikyu!!* | TV `60863` | **One entry with numbered seasons**: S1 25, S2 25, S3 10, S4 "TO THE TOP" 25 (AniList's two parts **merged**), season 0 "Specials" 9 |
| *86* | TV `100565` | Season 1 with **23 episodes**: the two parts are merged and part 2 continues at 12–23. Season 0 "Specials": 5 |
| *I Want to Eat Your Pancreas* | movie `504253` | `movie` type. The `fr-FR` page shows the French title "Je veux manger ton pancréas". 1h48. |
| Homonym | movie `449132` | *Let Me Eat Your Pancreas* (2017): the live-action film, with the **same native title**, classified Drama/Romance, not Animation |

### 2.3 Jikan / MyAnimeList

Not probed. `api.jikan.moe` timed out on every TCP connection from 19:10 UTC onwards; the log is in [§7](#7-pending). The MAL ids known so far come from AniList's `idMal` field: `20583`, `28891`, `32935`, `38883`, `40776` (*Haikyu!!* S1–S4 part 2), `41457` and `48569` (*86*), `36098` (film).

### 2.4 Haikyu!! episodes 5 to 10, for the 6–9 gap of #1

| Source | What identifies "episode 6" | Has its own episode id? |
|---|---|---|
| AniList | (`20464`, `6`) | No |
| TMDB | (`60863`, season `1`, episode `6`) | Pending ([§7](#7-pending)) |
| MAL / Jikan | (`20583`, episode `6`) | Pending ([§7](#7-pending)) |

## 3. Rights read

Each row gives the page and the date it was read (all on 2026-12-03), and its own "last updated" date where shown.

### 3.1 TMDB

Pages:
- [API Terms of Use](https://www.themoviedb.org/api-terms-of-use), updated 2023-10-20
- [Terms of Use](https://www.themoviedb.org/terms-of-use), updated 2024-05-10
- [FAQ](https://developer.themoviedb.org/docs/faq)
- [Rate limiting](https://developer.themoviedb.org/docs/rate-limiting)
- [Authentication](https://developer.themoviedb.org/docs/authentication-application)
- [Logos & attribution](https://www.themoviedb.org/about/logos-attribution)
- [API for Business](https://www.themoviedb.org/api-for-business)

| Topic | What the terms say |
|---|---|
| Non-commercial use | Free, provided TMDB is credited as the source (FAQ). |
| Commercial use | Requires a separate written agreement, which may involve fees; no price is published. Charging users is named as commercial. The revenue clause ("directly or indirectly") reaches advertising, but ads are only listed explicitly for websites, search engines and chatbots, so **in-app ads are ambiguous and lean commercial**. TMDB alone decides what is commercial. |
| App stores | Silent. |
| Attribution | The TMDB logo, from the approved set and unmodified, less prominent than Tied's own marks. Plus a notice that Tied uses TMDB but is not endorsed or certified by it. Placement is "prominent" in the API terms and "About/Credits" in the FAQ: **ambiguous**, so both are applied. |
| Cache | **At most 6 months** for any information obtained through the API (API terms §1.C). Everything must be purged when the licence ends (§1.D). |
| Derivatives | Making "derivatives" of TMDB content is prohibited. Whether a normalised record counts as one is **ambiguous**. |
| Images | Served from `image.tmdb.org`. Hot-linking is the documented use. Copying them to Tied's own storage falls under the 6-month cap and is otherwise **ambiguous**. TMDB claims no ownership of the images. Using them as banner or ad graphics is prohibited. |
| Quotas | Roughly 40 requests per second, which may change. No published quota. |
| Key | Sent as a bearer token in a header, or as `api_key`. The terms say nothing about keeping it secret, but sublicensing access is prohibited. **Ambiguous**, so it stays server-side (#32). |
| Redistribution | Selling or sublicensing content, and providing datasets for AI training, are prohibited. Showing data to Tied's own users is not addressed. |
| Termination | At any time, for any reason. Content must then be deleted promptly. No SLA. |

### 3.2 AniList

Pages:
- [API Terms of Use](https://docs.anilist.co/guide/terms-of-use). Wording last changed 2026-08-18 in commit [`AniList/docs@03281c0`](https://github.com/AniList/docs/commit/03281c0).
- [Rate limiting](https://docs.anilist.co/guide/rate-limiting)

| Topic | What the terms say |
|---|---|
| **Competing services** | **Prohibited**: use within competing services of the same nature, explicitly including anime list or tracker services, for user data **and media data**. The 2026-08-18 change removed the earlier exception for services that synced with AniList accounts. |
| Storage | Using the API as a backup or data store is prohibited. Hoarding and mass collection are prohibited. |
| Commercial use | Free below $150 of monthly revenue; a licence is needed above that. This does not lift the competing-services rule. |
| Rate limit | 90 requests per minute, currently 30 (degraded). Plus a burst limiter. No raises granted for now. |
| Key | None needed for public read queries. |

### 3.3 Jikan and MyAnimeList

Pages:
- Jikan OpenAPI description, in the [`jikan-me/jikan-rest`](https://github.com/jikan-me/jikan-rest) repository (file updated 2026-05-08). Its code is MIT-licensed.
- The `jikan.moe/terms` page that this description links to **returns 404**.
- [MAL API License and Developer Agreement](https://myanimelist.net/static/apiagreement.html), last modified 2019-08-08
- [MAL Terms of Use](https://myanimelist.net/about/terms_of_use), updated 2026-10-16

| Topic | What the terms say |
|---|---|
| Nature of Jikan | Unofficial. Built by scraping MAL. Not affiliated with MAL. Leaves responsibility to the user. |
| Jikan limits | 60 requests per minute, 3 per second, unlimited daily. Responses cached 24 hours on its side. |
| MAL Terms on scraping | Scraping and extracting data need prior written consent. Content may not be aggregated for use elsewhere. The licence is for personal, non-commercial use. Data obtained through Jikan therefore comes from a practice MAL's terms reject. **Treated as not usable for a product.** |
| MAL API: commercial | Free apps are non-commercial. Ads are tolerated only if they do not disrupt the user experience. Subscriptions, paid apps and tiered offers are commercial and need written authorisation. Adding ads or switching to commercial is a "major upgrade" that MAL may review and refuse. |
| MAL API: obligations | A client ID, which must not be shared and must be kept secure. Notify MAL at release; MAL may review the app. No data scraping. MAL content may not be redistributed or altered. Data must be deleted within 24 h of a request, and all copies on termination. Silent on cache duration, images and attribution. No numeric limit beyond "no unreasonable burden". |

### 3.4 Secondary sources: terms only

| Source | What the terms say | Verdict |
|---|---|---|
| Kitsu ([Terms](https://kitsu.app/terms), version 1.0, 2016-12-01) | Commercial use of Kitsu content is prohibited, and so is any copy or derivative outside Kitsu's own services without written consent. No API-specific terms found. | Excluded unless Kitsu gives written permission |
| AniDB ([wiki](https://wiki.anidb.net/API)) | Page behind a bot check; not read. | `unknown` |
| TheTVDB ([API information](https://thetvdb.com/api-information), [ToS](https://thetvdb.com/tos) dated 2020-10-23) | Commercial use is allowed on contact, price not published. Attribution with a link is required. Images are not licensed through the API. Silent on cache. | Not needed: no gap found that it alone fills |
| [`anime-offline-database`](https://github.com/manami-project/anime-offline-database) | ODbL 1.0 + DbCL 1.0. Repository archived on 2026-07-04; data published in its releases. | Input for #31 |
| [`Fribb/anime-lists`](https://github.com/Fribb/anime-lists) | No licence stated. | Cannot be used without the author's permission |

No targeted query was made on a secondary source: no concrete gap justified it.

## 4. Confirmed, unknown, allowed to store

### 4.1 Confirmed

Each item has its link and the date it was read in §3.
- AniList forbids tracker apps, media data included.
- TMDB: free for non-commercial use with attribution. Cache of at most 6 months. A commercial agreement is needed for paid use.
- MAL's terms reject scraping, which is how Jikan gets its data.
- MAL API: free apps are non-commercial; subscriptions need written authorisation.
- Kitsu forbids commercial use of its content.

### 4.2 Unknown

- **TMDB:**
  - whether in-app ads count as commercial;
  - commercial price;
  - whether a free store listing changes anything;
  - whether a normalised record is a "derivative";
  - whether **keeping TMDB ids for more than 6 months** counts as cache (it matters for #31 and #72);
  - whether posters may be copied to Tied's own storage;
  - whether the key must be kept secret.
- **MAL API:**
  - cache duration;
  - use of images;
  - attribution;
  - what the "internal business purposes" wording of §2(a) covers.
- **AniDB:** everything.
- **Jikan:** its own terms page is missing.

### 4.3 Allowed to store

A field is listed here only if a clause permits it. Being returned by a source is not enough.

| Source | Field | Duration | Condition |
|---|---|---|---|
| TMDB | Any information obtained through the API (ids, titles, numbering, dates, runtime, image paths) | **≤ 6 months**, then refresh or delete | Non-commercial use (scenario A). TMDB attribution shown. Deleted if the licence ends. |
| TMDB | Image files | `unknown` | Hot-link `image.tmdb.org` until clarified |
| AniList | Any | **Not allowed** | Excluded as a tracker |
| Jikan | Any | **Not allowed** | Data obtained by scraping MAL |
| MAL API | Any | `unknown` duration | Free app (scenario A). Deleted within 24 h of a request. Client ID stays server-side. |
| Kitsu | Any | **Not allowed** | Without written permission |

## 5. Fields needed by #32, #33 and #34

R = returned by the source. S = may be stored, with the limit.

| Field | Needed by | TMDB | MAL API | AniList (excluded) |
|---|---|---|---|---|
| Stable work id | #32, #34 | R: yes · S: ≤ 6 months | R: yes (`idMal` seen) · S: `unknown` | R: yes · S: no |
| Type (film / series / special) | #33, #34 | R: yes (`movie` vs `tv`, season 0) · S: ≤ 6 months | R: pending · S: `unknown` | R: yes · S: no |
| Seasons / parts | #34 | R: yes (numbered seasons, parts merged) · S: ≤ 6 months | R: pending (one entry per part) · S: `unknown` | R: yes (one entry per part) · S: no |
| Episode number and order | #34, #1 | R: yes · S: ≤ 6 months | R: pending · S: `unknown` | R: count only · S: no |
| Episode own id | #31, #72 | R: pending (API) · S: ≤ 6 months | R: pending · S: `unknown` | R: no |
| Specials | #34 | R: yes (season 0) · S: ≤ 6 months | R: pending (separate entries) · S: `unknown` | R: yes (separate entries) · S: no |
| Sequel / related links | #34 | R: `unknown` (no relation field seen) · S: — | R: pending · S: `unknown` | R: yes · S: no |
| French title | #33 | R: yes (`fr-FR`) · S: ≤ 6 months | R: pending · S: `unknown` | R: synonyms only · S: no |
| Alternative titles (romaji, native, English) | #33 | R: pending (API) · S: ≤ 6 months | R: pending · S: `unknown` | R: yes · S: no |
| Poster | #33, #34 | R: yes · S: hot-link; storage `unknown` | R: pending · S: `unknown` | R: yes · S: no |
| Attribution data | #32, #33 | Logo + notice, required | No clause | — |

## 6. Recommendation and fallback

**Recommendation for M1 (scenario A): TMDB as the only catalog source**, called server-side (#32).

- It is the only candidate whose terms allow a free tracker today with a known, explicit cache limit.
- It has French titles.
- It separates films from series cleanly.

Conditions:
1. Every stored TMDB field is refreshed or deleted within 6 months. #32's cache follows this.
2. Posters are hot-linked from `image.tmdb.org`.
3. The TMDB logo and notice are shown in the app and in "About/Credits".
4. The token stays server-side.
5. Tied owns its identifiers for works and episodes and keeps the TMDB ids as a refreshable mapping (#31). User progress must not depend on a TMDB id kept beyond 6 months without being refreshed.
6. Search disambiguates by type and the Animation genre, because of homonyms such as `449132`.

**Fallback: the official MyAnimeList API** (not Jikan), for a free app only.
- Before using it: create a client ID, kept server-side; notify MAL at release; get written clarification of cache duration and image use.
- It takes over if TMDB refuses or ends the licence, or if TMDB lacks the anime structure #31 needs.
- **Cost:** free. **Risk:** MAL may review the app and refuse it.

**Scenarios B and C:**
- **Subscription:** needs a written TMDB commercial agreement, price unknown, and would also make MAL commercial, which needs authorisation. Ask both **before** launching a subscription.
- **Advertising:** ambiguous for TMDB, so ask TMDB. For MAL, it is a "major upgrade" subject to review.
- **Free store distribution:** not addressed by TMDB, nor by MAL beyond "free apps". Nothing in either text excludes it.

**Excluded:** AniList (tracker clause), Jikan (scraping), Kitsu (no commercial use and no copying outside Kitsu).

## 7. Pending

- **TMDB API probes**, waiting for the read token. To replay:
  1. `search/tv` and `search/movie` for the three titles, in `fr-FR` and `en-US`;
  2. `tv/60863`, `tv/60863/season/1`, `tv/60863/season/1/episode/6`;
  3. `tv/100565/season/1`;
  4. `movie/504253` with `alternative_titles` and `translations`;
  5. any relation or collection endpoint, for sequels.
- **Jikan / MAL episode lists**: `api.jikan.moe` timed out from 2026-12-03 19:10 UTC.

## 8. Evidence kept in this repository

Only identifiers, entry types, episode counts, dates and title strings are committed here: the minimum needed to replay and check the comparison. Under §4.3, these are themselves stored data, and for AniList no storage is allowed. They are kept only as cited evidence of a comparison, not as a catalog, and they can be removed at the source's request.

The raw responses stayed in a session scratch directory outside every Git worktree. No synopsis, image or full response is committed.

## 9. Replay

The commands send a generic user agent and no personal information.

AniList, structure of one entry (no key):

```bash
curl -s https://graphql.anilist.co -H 'Content-Type: application/json' \
  --data '{"query":"query{Media(id:131586){id idMal format episodes relations{edges{relationType node{id format episodes}}}}}"}'
```

Jikan, once reachable (no key):

```bash
curl -s https://api.jikan.moe/v4/anime/20583/episodes
```

TMDB: the token is read from a file outside the repository, never typed in the command:

```bash
TMDB_TOKEN="$(cat /path/outside/repo/tmdb-read-token)"
curl -s -H "Authorization: Bearer $TMDB_TOKEN" 'https://api.themoviedb.org/3/tv/60863/season/1?language=fr-FR'
```
