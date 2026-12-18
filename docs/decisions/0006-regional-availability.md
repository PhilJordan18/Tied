# 0006 — Regional availability and languages

**Status:** Decided by Philippe on 2026-12-17, on [#30](https://github.com/PhilJordan18/Tied/issues/30).
**Used first by:** [#35](https://github.com/PhilJordan18/Tied/issues/35) (regional offers and languages), [#72](https://github.com/PhilJordan18/Tied/issues/72) (data contract).

## Context

Tied shows where a title can be watched in a member's country, and in which audio and subtitle languages, only as far as the data is verified. The evidence is in [catalog/regional-availability.md](../catalog/regional-availability.md), investigation #30: Canada and France, sampled on *Haikyu!!*, *86* and *I Want to Eat Your Pancreas*, on 2026-12-16.

## Decision

- **Source:** TMDB `watch/providers`, server-side, with **JustWatch credited**.
- **Granularity:** per season or per film. A part that inherits its season's state says so.
- **Three distinct states:** available, confirmed unavailable, unknown. An API absence is unknown.
- **Languages:** audio and subtitles are shown only at the level actually verified.
- **Movie of the Night is deferred.** No new provider account for M1.
- **France:** API results only. Everything else stays unknown.
- **No new contractual consent** without Philippe's agreement. Crunchyroll's updated terms stay pending.
- **Hand readings** are kept only where justified: FR, EN and original languages, as dated evidence.

## Consequences

- An offer is stored with its scope (work or season), country, provider, offer type, state, source and fetch date. Its languages are stored with the level they were verified at.
- TMDB rows are refreshed or removed within 6 months. The evidence in the investigation document expires on **2027-06-16**, tracked in [#117](https://github.com/PhilJordan18/Tied/issues/117), owned by Philippe.
- In practice, languages are mostly unknown in M1.

## Still unknown

Offers per part, how long each offer lasts, the JustWatch Terms of Use, and every language in France.
