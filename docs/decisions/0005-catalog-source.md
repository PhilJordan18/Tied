# 0005 — Catalog source

**Status:** Decided by Philippe on 2026-12-16, on [#29](https://github.com/PhilJordan18/Tied/issues/29#issuecomment-7762723850).
**Used first by:**
- [#32](https://github.com/PhilJordan18/Tied/issues/32) (catalog access layer)
- [#33](https://github.com/PhilJordan18/Tied/issues/33) (search)
- [#34](https://github.com/PhilJordan18/Tied/issues/34) (title detail)
- [#31](https://github.com/PhilJordan18/Tied/issues/31) (catalog model)

## Context

Tied needs anime metadata: works, seasons and parts, episodes, specials, films, titles in several languages, and posters. The source must be usable lawfully in a tracker app, and Tied must know which fields it may keep and for how long.

The evidence is in [catalog/source-evaluation.md](../catalog/source-evaluation.md), investigation #29:
- terms read on 2026-12-03;
- API probes on *Haikyu!!*, *86* and *I Want to Eat Your Pancreas*, run on 2026-12-03 and 2026-12-16.

## Options

| Option | Verdict |
|---|---|
| TMDB | **Retained as the only metadata source.** Free for non-commercial use with attribution. Cache of 6 months at most. Every episode has its own id. French titles. Films and series are separate types. |
| Wikidata | **Retained as a complement for cross-identifiers.** CC0, but incomplete. |
| Official MyAnimeList API | **Potential fallback, not proven.** No client ID and no probe yet. Its terms say nothing on cache duration or images. |
| AniList | **Excluded.** Since 2026-08-18, its API terms forbid tracker apps, media data included. |
| Jikan | **Excluded.** Its data comes from scraping MyAnimeList, which MyAnimeList's terms reject. |
| Kitsu, AniDB, TheTVDB | Not retained: terms exclude the use, could not be read, or add nothing. See §3.5 of the evaluation. |

## Decision

- TMDB is the main and only metadata source for M1.
- Wikidata complements it for identifier cross-references.
- The official MyAnimeList API is a potential fallback, subject to the outstanding checks: client ID, probes, written clarification on cache and images.
- AniList and Jikan are excluded.
- Tied identifiers are internal and independent of any provider. External ids are kept only as a mapping.
- Protected APIs are called server-side only. The TMDB token never reaches the client.

## Consequences

- **#32.**
  - The cache keeps only the fields allowed in §4.3 of the evaluation, each with its fetch date. Everything is refreshed or deleted within 6 months, and purged if the TMDB licence ends.
  - Posters are hot-linked from `image.tmdb.org`.
  - The TMDB logo and notice are shown.
- **#31 and #72.** Progress references Tied ids only. TMDB ids live in a mapping with a "last fetched" date, under the same 6-month rule.
- **Monetisation.** A subscription, and probably advertising, would need a written TMDB commercial agreement, at a price that is not published. Monetisation is still an open decision.

## Retention deadlines

TMDB values are cited as evidence in §8 of the evaluation. **Owner: Philippe**, since 2026-12-17, tracked in [#117](https://github.com/PhilJordan18/Tied/issues/117). The record first named the Catalogue session.

| Values observed on | Refresh or remove by |
|---|---|
| 2026-12-03 | **2027-06-03** |
| 2026-12-16 | **2027-06-16** |

## Still unknown

All are listed in §4.2 of the evaluation:
- whether in-app advertising counts as commercial for TMDB;
- the price of a TMDB commercial agreement;
- whether keeping a TMDB id that has not been refreshed counts as cache;
- storage of poster files;
- how stable TMDB episode ids are over time.
