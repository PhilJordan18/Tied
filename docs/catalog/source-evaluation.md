# Catalog source evaluation

Investigation [#29](https://github.com/PhilJordan18/Tied/issues/29).
- Terms read and AniList probes run on 2026-12-03.
- TMDB API probes, Wikidata check and AniList replay run on 2026-12-16.

This document is a **recommendation**, not a decision; Philippe records the choice of source on #29.

The terms of each source are paraphrased from its own pages. This is not legal advice. When a right is not stated explicitly, it is marked `unknown` rather than read in Tied's favour.

[#31](https://github.com/PhilJordan18/Tied/issues/31) will define these terms; here they are only working terms: *work*, *season/part*, *episode*, *special*, *sequel*.

## Question and usage scenarios

The question: which source can Tied use to feed its catalog, which fields may it keep, and for how long?

| Scenario | Description |
|---|---|
| **A: current** | Personal use, free, among friends and family. No advertising, no subscription. |
| **B: future** | A subscription or advertising. Kept only for its implications: monetisation is still an open decision. |
| **C: distribution** | A free listing on the App Store and Google Play. |

## 1. Sources examined

| Source | Role | What was examined |
|---|---|---|
| [TMDB](https://www.themoviedb.org) | Main candidate | Terms in full, and API probes on the three titles |
| [AniList](https://anilist.co) | Candidate | Terms in full, and API probes. **Excluded by its terms** (§3.2) |
| [Jikan](https://jikan.moe) / [MyAnimeList](https://myanimelist.net) | Candidates | Terms of both in full. Jikan probes not run: its API could not be reached (§7). The official MAL API was not probed, because no client ID was requested for this batch. |
| [Wikidata](https://www.wikidata.org) | Targeted query only | Licence, and one query to fill a concrete gap: sequel links and cross-identifiers (§2.4) |
| Kitsu, AniDB, TheTVDB | Secondary | Terms only |
| `anime-offline-database`, `Fribb/anime-lists` | Identifier cross-references, for #31 | Licence only |

## 2. Observed results

Only structural fields are shown here. The raw responses stayed in a session scratch directory outside every Git worktree (§8). The commands are in §9.

### 2.1 TMDB: API v3, read token sent in a header, 2026-12-16

#### Haikyu!!: TV `60863`

- One work, with numbered seasons. Seasons are separate objects with their own ids:

| Season | Season id | Episodes |
|---|---|---|
| 0, specials | `82370` | 9 |
| 1 | `60937` | 25 |
| 2 | `71126` | 25 |
| 3 | `76038` | 10 |
| 4, "To The Top" | `120031` | 25 |

- **Every episode has its own id.** Season 1, episodes 5 to 10:

| Episode | 5 | 6 | 7 | 8 | 9 | 10 |
|---|---|---|---|---|---|---|
| Id | `986236` | `986234` | `986235` | `986233` | `986232` | `986230` |

  These ids are **not in episode order**, so order comes from `episode_number`, never from the id. Episode 6 (`986234`) also carries `imdb_id` `tt4461876` and `tvdb_id` `4874275`.
- **Part break.** The two parts of season 4 form one season of 25 episodes. Episode 13 is marked `episode_type: mid_season`, and the air date jumps from 2020-04-04 to 2020-10-03. The other values seen are `standard` and `finale`.
- **Specials.** Season 0 mixes the OVAs (Lev, VS Akaten, Riku vs Kuu 1–2) with short extras. Its episode 9 has no air date.
- **Films.** They are separate `movie` entries:
  - films 1–4 (`347183`, `347186`, `461762`, `461763`). AniList classifies films 1 and 2 as recap films (`SUMMARY`);
  - the 2024 film `1012201`, which belongs to collection `1012210` ("ハイキュー!! FINAL") together with `1012199` and `1753529`.

  **No field links the series to its films.**
- **Episode groups.** One group of type "Story Arcs".
- **Titles.**
  - `fr-FR` gives the French titles of seasons and episodes.
  - 15 alternative titles (JP, US, KR, RU, VN).
  - French translation: "Haikyu!!".
  - The French film titles are distinct, for example "HAIKYÛ !! La Guerre des Poubelles".
- **External ids.** IMDb, TVDB and Wikidata `Q67144604`.
- **Poster.** `poster_path` is served from `https://image.tmdb.org/t/p/` in sizes from `w92` to `original`.

#### 86: TV `100565`

- Season 1 (`145370`) has **23 episodes**, numbered continuously:
  - episode 11 (`2817899`) is `mid_season`;
  - episode 12 (`2817900`, aired 2021-10-03) starts part 2;
  - episode 23 is `finale`.
- Season 0 has 5 specials.
- **Episode groups.** There are 4, contributed by users:
  - "Seasons" (type 6) recreates the parts: "Season 1" = 1×1–1×11 and "Season 2" = 1×12–1×23;
  - the other three are viewing or absolute orders.

#### I Want to Eat Your Pancreas: movie `504253`

- Runtime 108 min, released 2018-09-01, genres Animation, Drama, Romance. No collection.
- **French title**: "Je veux manger ton pancréas". It is the title in `fr-FR` and the FR translation.
- 20 alternative titles, among them romaji variants.
- External ids: IMDb `tt7236034`, Wikidata `Q56421709`.

#### Animated film and live-action adaptation

- Searching "Je veux manger ton pancréas" or "Kimi no Suizou wo Tabetai" in `fr-FR` returns **2 results**:
  - `504253`, the 2018 animated film, genres include Animation (`16`);
  - `449132`, the 2017 live-action film, Drama and Romance, 115 min, IMDb `tt6078840`.
- Both have **the same `original_title`**. Only genre `16` (Animation) and the date tell them apart.

#### Searches and headers

- Searching "Haikyu" (TV) returns `60863` first. Searching "86" (TV) returns `100565` first among 20 results.
- Searching "Haikyu" (movie) returns 21 results, mixing animated films with stage plays (genre Drama, no Animation).
- Response headers: `cache-control: public, max-age=5122`. No rate-limit headers.

### 2.2 AniList: GraphQL API, no key

Probes run on 2026-12-03, replayed on 2026-12-16 with identical results.

| Title | Entries (`id`, `format`, `episodes`) | Shape |
|---|---|---|
| *Haikyu!!* | S1 `20464` TV 25 → S2 `20992` 25 → S3 `21698` 10 → OVA `111790` → S4 `106625` 13 → `113538` 12. Specials and OVAs: `20884`, `21348`. Recap films `21120` and `21244` (relation `SUMMARY`). Films `98885` and `153658`. | **One entry per season or part**, chained by `SEQUEL`/`PREQUEL` |
| *86* | `116589` TV 11 → `SEQUEL` `131586` TV 12 | Part 2 **restarts at 1** |
| *I Want to Eat Your Pancreas* | `99750` MOVIE, 1 episode, 108 min | One unit |

Episode level:
- **No episode object.** For `20464`, `airingSchedule` is empty and `streamingEpisodes` holds one unrelated item.
- **Data error:** the `streamingEpisodes` of `131586` repeat part 1's titles.

Titles: the French film title appears only among the synonyms, and an exact search for it returns 0 results.

Rate limit: the response header `x-ratelimit-limit: 30` shows the "degraded" limit.

### 2.3 Jikan / MyAnimeList

**Not probed.** Every TCP connection to `api.jikan.moe` timed out:
- on 2026-12-03 from 19:10 UTC;
- again on 2026-12-16.

Meanwhile `jikan.moe` and `myanimelist.net` were reachable.

The MAL ids known so far come from AniList's `idMal` field and from Wikidata, not from MAL itself:

| Entry | MAL id |
|---|---|
| *Haikyu!!* S1, S2, S3 | `20583`, `28891`, `32935` |
| *Haikyu!!* S4 parts 1 and 2 | `38883`, `40776` |
| *86* parts 1 and 2 | `41457`, `48569` |
| *I Want to Eat Your Pancreas* | `36098` |

### 2.4 Wikidata: targeted query, 2026-12-16

The gap it was queried for: TMDB does not link a series to its films, and AniList, which has these links, is excluded.

What came back:
- *Haikyu!!* (`Q67144604`) points to TMDB TV `60863`. It has four season items (`Q97182002`, `Q97304394`, `Q97304395`, `Q97304396`). Each one carries its MAL and AniList ids; the "To the Top" item carries both MAL ids, `38883` and `40776`.
- No item carries a "follows" or "followed by" link, so **the sequel gap remains**.
- The film (`Q56421709`) carries TMDB `504253`, MAL `36098`, AniList `99750` and AniDB `13363`.

Wikidata is therefore useful for cross-identifiers (#31), but incomplete.

### 2.5 Haikyu!! episodes 5 to 10, for the 6–9 gap of #1

| Source | "Episode 6" | Own episode id |
|---|---|---|
| TMDB | (`60863`, season `1`, episode `6`) | **Yes: `986234`.** Ids for 5–10 in §2.1. |
| AniList | (`20464`, `6`) | No |
| MAL / Jikan | (`20583`, `6`) | Not verified (§7) |

## 3. Rights read

Each page was read on the date given. Its own "last updated" date is shown where the page has one.

### 3.1 TMDB, read on 2026-12-03, key clauses checked again on the page

Pages:
- [API Terms of Use](https://www.themoviedb.org/api-terms-of-use), "last updated on October 20, 2023"
- [Terms of Use](https://www.themoviedb.org/terms-of-use), 2024-05-10
- [FAQ](https://developer.themoviedb.org/docs/faq)
- [Rate limiting](https://developer.themoviedb.org/docs/rate-limiting)
- [Authentication](https://developer.themoviedb.org/docs/authentication-application)
- [Logos & attribution](https://www.themoviedb.org/about/logos-attribution)
- [API for Business](https://www.themoviedb.org/api-for-business)

| Topic | What the terms say |
|---|---|
| Non-commercial use | Free, provided TMDB is credited as the source (FAQ). The FAQ calls a project commercial when its main purpose is revenue for its owner. |
| Commercial use | Needs a separate written agreement, possibly with fees, at a price that is not published. Charging users is named as commercial. Revenue earned "directly or indirectly" is commercial, which reaches advertising; but in-app ads are not named, so **ads are ambiguous and lean commercial**. TMDB alone decides. |
| App stores | Silent. |
| Attribution | The approved TMDB logo, unmodified, less prominent than Tied's own marks, plus a notice that Tied uses TMDB but is not endorsed or certified by it. The API terms say "prominent"; the FAQ says "About/Credits". This is **ambiguous**, so both are applied. |
| Cache | **No information obtained through the API may be cached for longer than 6 months** (§1.C). All TMDB content, cached content included, must be purged when the licence ends (§1.D). |
| Derivatives | "Derivatives" of TMDB content are prohibited. Whether a normalised record counts as one is **ambiguous**. |
| Images | The documented use is hot-linking from `image.tmdb.org`. Copying them is covered by the 6-month cap and is otherwise **ambiguous**. TMDB claims no ownership of images. Using them as an image host for banners or ad graphics is prohibited. |
| Quotas | Roughly 40 requests per second, subject to change. No published quota. |
| Key | Sent as a bearer token in a header, or as `api_key`. The terms say nothing on keeping it secret, but they prohibit sublicensing access. **Ambiguous**, so the key stays server-side (#32). |
| Redistribution | Selling or sublicensing content is prohibited, and so are AI training datasets. Showing data to Tied's own users is not addressed. |
| Termination | At any time, for any reason; content must then be deleted promptly. No SLA. |

### 3.2 AniList, read on 2026-12-03

Pages:
- [API Terms of Use](https://docs.anilist.co/guide/terms-of-use). Its wording was last changed on 2026-08-18 in [`AniList/docs@03281c0`](https://github.com/AniList/docs/commit/03281c0).
- [Rate limiting](https://docs.anilist.co/guide/rate-limiting)

| Topic | What the terms say |
|---|---|
| **Competing services** | **Prohibited**: the API may not be used in competing services of the same nature, explicitly including anime list or tracker services, for both user data **and media data**. The change of 2026-08-18 removed the earlier exception for services that synced with AniList accounts. |
| Storage | The API may not be used as a backup or data store. Hoarding and mass collection are prohibited. |
| Commercial use | Free below $150 of monthly revenue, a licence above that. This does not lift the competing-services rule. |
| Rate limit | 90 requests per minute, currently 30 (degraded), plus a burst limiter. Raises are not granted for now. |

### 3.3 Jikan and MyAnimeList, read on 2026-12-03

Pages:
- The Jikan OpenAPI description, in [`jikan-me/jikan-rest`](https://github.com/jikan-me/jikan-rest) (file updated 2026-05-08). The code is MIT-licensed. The `jikan.moe/terms` page that the description links to returns 404.
- [MAL API License and Developer Agreement](https://myanimelist.net/static/apiagreement.html), last modified 2019-08-08.
- [MAL Terms of Use](https://myanimelist.net/about/terms_of_use), updated 2026-10-16.

| Topic | What the terms say |
|---|---|
| Nature of Jikan | Unofficial, built by scraping MAL, not affiliated with MAL. Responsibility is left to the user. |
| Jikan limits | 60 requests per minute and 3 per second, unlimited per day. Responses are cached 24 h on Jikan's side. |
| MAL Terms on scraping | Scraping and data extraction need prior written consent. Content may not be aggregated for use elsewhere. The licence is for personal, non-commercial use. Data obtained through Jikan therefore comes from a practice that MAL's terms reject, so **Jikan is not usable for the product**. |
| MAL API: commercial | Free apps are non-commercial. Ads are tolerated only if they do not disrupt the user experience. Subscriptions, paid apps and tiered offers are commercial and need written authorisation. Adding ads or switching to commercial is a "major upgrade" that MAL may review and refuse. |
| MAL API: obligations | <ul><li>A client ID that is neither shared nor exposed.</li><li>Notify MAL at release; MAL may review the app.</li><li>No scraping. No redistribution or alteration of content.</li><li>Delete data within 24 h of a request, and every copy on termination.</li></ul>The agreement is silent on cache duration, images and attribution. Its only limit is "no unreasonable burden". |

### 3.4 Wikidata, read on 2026-12-16

[Wikidata:Licensing](https://www.wikidata.org/wiki/Wikidata:Licensing): all structured data is in the public domain under **CC0**, with no attribution or duration constraint. The text of other namespaces is under CC BY-SA 4.0 and is not used here.

### 3.5 Secondary sources: terms only, read on 2026-12-03

| Source | What the terms say | Verdict |
|---|---|---|
| Kitsu ([Terms](https://kitsu.app/terms), version 1.0, 2016-12-01) | Commercial use of Kitsu content is prohibited, and so is any copy or derivative outside Kitsu's services without written consent. No API-specific terms were found. | Excluded without written permission |
| AniDB ([wiki](https://wiki.anidb.net/API)) | The page was behind a bot check and was not read. | `unknown` |
| TheTVDB ([API information](https://thetvdb.com/api-information), [ToS](https://thetvdb.com/tos) of 2020-10-23) | Commercial use is possible on contact, at a price that is not published. Attribution with a link is required. Images are not licensed through the API. Silent on cache. | Not needed |
| [`anime-offline-database`](https://github.com/manami-project/anime-offline-database) | ODbL 1.0 + DbCL 1.0. The repository was archived on 2026-07-04. | Input for #31 |
| [`Fribb/anime-lists`](https://github.com/Fribb/anime-lists) | No licence is stated. | Not usable without the author's permission |

## 4. Confirmed, unknown, allowed to store

### 4.1 Confirmed

Each item has its link and date in §3.

- **AniList** forbids tracker apps, media data included.
- **TMDB:**
  - free for non-commercial use with attribution;
  - cache of 6 months at most;
  - purge when the licence ends;
  - a commercial agreement is needed for paid use.
- **MAL:**
  - its terms reject scraping, which is how Jikan gets its data;
  - through its official API, free apps are non-commercial and subscriptions need written authorisation.
- **Kitsu** forbids commercial use.
- **Wikidata** is CC0.

### 4.2 Unknown

- **TMDB:**
  - whether in-app ads count as commercial use;
  - the commercial price;
  - whether a free store listing changes anything;
  - whether a normalised record counts as a "derivative";
  - whether keeping a **TMDB id that has not been refreshed** for more than 6 months counts as cache. This matters for #31 and #72;
  - whether posters may be copied to Tied's own storage;
  - whether the key must be kept secret;
  - how stable episode ids are over time: none was seen to change, but the terms promise nothing.
- **MAL API:**
  - cache duration;
  - use of images;
  - attribution;
  - what its "internal business purposes" wording covers;
  - the actual data. **Not probed**: Jikan was unreachable and no client ID was requested.
- **AniDB:** everything.
- **Jikan:** its own terms page is missing.

### 4.3 Allowed to store

A field is listed here only if a clause permits it.

| Source | Field | Duration | Condition |
|---|---|---|---|
| TMDB | Any information obtained through the API: ids of works, seasons and episodes, numbering, `episode_type`, dates, runtime, titles, `poster_path` | **6 months at most**, then refresh or delete. **Exception decided by Philippe** (2026-12-23, question 5 of [#32](https://github.com/PhilJordan18/Tied/issues/32#issuecomment-8004631891)): Tied's own numbers and ordinals of a work stay after a purge, because recorded progress depends on them; TMDB ids, titles, dates, runtime and poster are deleted. | Non-commercial use (scenario A). TMDB attribution shown. Purged if the licence ends. |
| TMDB | Image files | `unknown` | Hot-link `image.tmdb.org` until clarified |
| Wikidata | Structured data: cross-ids, labels | No limit (CC0) | None |
| AniList | Any | **Not allowed** | Excluded as a tracker |
| Jikan | Any | **Not allowed** | Data obtained by scraping MAL |
| MAL API | Any | `unknown` | Free app only. Deletion within 24 h of a request. Client ID server-side. |
| Kitsu | Any | **Not allowed** | Without written permission |

## 5. Fields needed by #32, #33 and #34

Each cell gives **R**, whether the source returned the field, and **S**, whether it may be stored.

| Field | Needed by | TMDB | MAL API | Wikidata |
|---|---|---|---|---|
| Stable work id | #32, #34 | R: yes · S: ≤ 6 months | R: not verified · S: `unknown` | R: TMDB/MAL/AniList ids · S: yes (CC0) |
| Type (film / series / special) | #33, #34 | R: yes (`movie`/`tv`, season 0) · S: ≤ 6 months | R: not verified · S: `unknown` | R: yes (`P31`) · S: yes |
| Seasons / parts | #34 | R: seasons yes, parts through `mid_season` and episode groups · S: ≤ 6 months | R: not verified (one entry per part, according to AniList/Wikidata) · S: `unknown` | R: season items, incomplete · S: yes |
| Episode number and order | #34, #1 | R: yes (`episode_number`) · S: ≤ 6 months | R: not verified · S: `unknown` | R: no |
| Episode's own id | #31, #72 | R: **yes** · S: ≤ 6 months | R: not verified · S: `unknown` | R: no |
| Specials | #34 | R: yes (season 0, incomplete) · S: ≤ 6 months | R: not verified · S: `unknown` | R: no |
| Sequel / related links | #34 | R: **no** (film collection only) · S: — | R: not verified · S: `unknown` | R: **no** for *Haikyu!!* · S: yes |
| French title | #33 | R: yes (`fr-FR`, translations) · S: ≤ 6 months | R: not verified · S: `unknown` | R: partial · S: yes |
| Alternative titles | #33 | R: yes · S: ≤ 6 months | R: not verified · S: `unknown` | R: partial · S: yes |
| Animated film vs live action | #33 | R: yes (genre `16`, date) · S: ≤ 6 months | R: not verified · S: `unknown` | R: yes (`P31`) · S: yes |
| Poster | #33, #34 | R: yes (`poster_path`) · S: path ≤ 6 months, file `unknown` | R: not verified · S: `unknown` | R: no |
| Attribution data | #32, #33 | Logo and notice required | No clause | None required |

## 6. Recommendation and fallback

### Recommendation

**For scenario A, TMDB is the only catalog source, called server-side (#32), with Wikidata as a complement for cross-identifiers.**

TMDB is the only candidate that:
- allows a free tracker today;
- sets a known cache limit;
- gives every episode its own id;
- has French titles;
- separates animated films from live-action adaptations.

Conditions:
1. **Tied's identifiers are internal** and independent of providers (Philippe's architectural direction). TMDB ids are kept only as a mapping that is **refreshed or deleted within 6 months**. Each mapping records the date it was last fetched. A viewing or a progress record never depends on a TMDB id that has not been refreshed.
2. #32's cache stores only the fields in §4.3 and refreshes them within 6 months. What cannot be refreshed in time is deleted at `fetched_at` + 6 months − 3 days, except Tied's numbers and ordinals (question 5 of #32).
3. Posters are hot-linked from `image.tmdb.org`.
4. The TMDB logo and notice are shown in the app and in "About/Credits".
5. The token stays server-side.
6. **Parts.** TMDB merges a season's parts. #31 uses `mid_season` (and an episode group if one exists) to recreate them. Ranges are computed in Tied's own ordering.
7. **Search.** It filters series and films by type and by genre `16` (Animation), to exclude live-action adaptations and stage plays.
8. **Sequels.** No source that may be stored provides them for *Haikyu!!*. #31 decides between links curated by Tied, Wikidata where it is filled in, or a sequel display deferred until then.

### Fallback

The fallback is **the official MyAnimeList API**, not Jikan, and only for a free app.

Before it can be used:
- request a client ID, kept server-side;
- notify MAL at release;
- get written clarification on cache duration and images;
- run probes, which have not been done.

It takes over if TMDB refuses or ends the licence. It costs nothing. Its risk is that MAL reviews the app and refuses it.

### Scenarios B and C

| Scenario | Implications |
|---|---|
| **Subscription** | Needs a written TMDB commercial agreement, at a price that is not published. Under MAL's terms, it would also be commercial and need authorisation. Ask both **before** launch. |
| **Advertising** | Ambiguous for TMDB: ask TMDB first. For MAL, a "major upgrade" subject to review. |
| **Free store distribution** | Not addressed by TMDB, nor by MAL beyond "free apps". Nothing in either text excludes it. |

### Excluded

- AniList: tracker clause.
- Jikan: scraping.
- Kitsu: no commercial use and no copying outside Kitsu.
- `Fribb/anime-lists`: no licence.

## 7. Pending and limits

- **Jikan / MAL.** `api.jikan.moe` could not be reached. Replay when it is back:
  - `GET /v4/anime/{20583,41457,48569,36098}/full`
  - `GET /v4/anime/{id}/episodes`
  - `GET /v4/anime/{id}/relations`

  Even then, Jikan stays excluded by MAL's terms. Its results would only enrich the #31 comparison.
- **Official MAL API.** Not probed (no client ID). Needed only if the fallback is activated.
- **AniDB.** Its terms could not be read (bot check).
- **TMDB episode-id stability.** Not measurable within this investigation. Re-check the episode ids of §2.1 during #32.

## 8. Evidence kept in this repository

Only identifiers, entry types, episode counts, dates and title strings are committed here: the minimum needed to replay and check the comparison. No synopsis, image or full response is committed.

Under §4.3 these are themselves stored data:
- **TMDB:** these fields are to be refreshed or removed within 6 months, that is before **2027-06-16**, by the card that maintains this document. The first TMDB data observed was the website check of 2026-12-03, so the earliest of these values should be refreshed by **2027-06-03**.
- **AniList:** they are kept only as cited comparison evidence, not as a catalog, and can be removed on request.
- **Wikidata:** CC0, no constraint.

The raw responses stayed in a session scratch directory outside every Git worktree. That directory was cleared between the two days of work, so the AniList probes were replayed on 2026-12-16.

## 9. Replay

The commands send a generic user agent. They contain no personal data and no key value.

TMDB. The token is read from a file outside the repository, sent as a header, and never shown:

```bash
TMDB_TOKEN="$(cat ~/.config/tied/tmdb-read-token)"
curl -s -H "Authorization: Bearer $TMDB_TOKEN" 'https://api.themoviedb.org/3/tv/60863/season/1?language=fr-FR'
curl -s -H "Authorization: Bearer $TMDB_TOKEN" 'https://api.themoviedb.org/3/tv/100565/season/1?language=fr-FR'
curl -s -H "Authorization: Bearer $TMDB_TOKEN" 'https://api.themoviedb.org/3/search/movie?query=Kimi%20no%20Suizou%20wo%20Tabetai&language=fr-FR'
unset TMDB_TOKEN
```

AniList, without a key:

```bash
curl -s https://graphql.anilist.co -H 'Content-Type: application/json' \
  --data '{"query":"query{Media(id:131586){id idMal format episodes relations{edges{relationType node{id format episodes}}}}}"}'
```

Wikidata, without a key:

```bash
curl -s 'https://www.wikidata.org/w/api.php?action=wbgetentities&ids=Q97304396&props=claims&format=json'
```

Jikan, once it can be reached:

```bash
curl -s https://api.jikan.moe/v4/anime/20583/episodes
```
