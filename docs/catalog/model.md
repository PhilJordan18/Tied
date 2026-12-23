# Catalog model

Investigation [#31](https://github.com/PhilJordan18/Tied/issues/31), 2026-12-16.

**Decided.** Philippe accepted this model and its ten invariants on 2026-12-17 ([decision on #31](https://github.com/PhilJordan18/Tied/issues/31), [record 0007](../decisions/0007-catalog-model.md)), with the additions of §4 and §7. Infrastructure owns [#72](https://github.com/PhilJordan18/Tied/issues/72) and turns §7 into `docs/contracts/data.md`, which does not exist yet; this card does not create or edit it.

**Executable specification.** The rules below are checked by [`test/catalog/catalog_progress_rules_test.dart`](../../test/catalog/catalog_progress_rules_test.dart), against a reference model in [`test/catalog/catalog_reference_model.dart`](../../test/catalog/catalog_reference_model.dart). The reference model lives under `test/`: it is a specification, not app code. The implementations of #72, #46, #48, #49 and #52 must pass the same cases.

## 1. Decisions this model applies

**On the catalog source**, decided by Philippe on [#29](https://github.com/PhilJordan18/Tied/issues/29#issuecomment-7762723850) and recorded in [decision 0005](../decisions/0005-catalog-source.md):
- TMDB is the only metadata source, with Wikidata as a complement for cross-ids;
- Tied identifiers are internal and independent of providers.

**On this card**, given by Philippe in the Catalogue session on 2026-12-16:
- *Haikyu!!* is **one work**, whose seasons and parts stay individually identifiable;
- films, adaptations and distinct works each have their own identity;
- sequel links are **curated by Tied**, limited to verified relations. An unknown relation stays unknown;
- **recorded progress survives** any renumbering or the disappearance of an external mapping;
- the tests are committed.

**On 2026-12-17**, Philippe completed them; see §4 rules 5 to 8 and §7 invariants 7, 11 and 12.

## 2. Terms

These definitions apply to Tied. They replace the working terms used in #29.

| Term | Definition |
|---|---|
| **Work** | What a room puts in its queue and what a member rates. It is either a **series**, all its seasons and parts included, or a **film**. An adaptation, a live-action version or a spin-off is a separate work. |
| **Segment** | An ordered block of a work: a **season**, or a **part** of a season when the season aired in several blocks. Each segment has its own id. Specials form their own segment (season 0). |
| **Episode** | A unit of a work: **regular** (in the numbered sequence), **special** (outside the sequence) or **film** (the single unit of a film). |
| **Number** | The number shown to members: episode *n* of its season. It **runs continuously across the parts of a season**. *86* part 2 starts at episode 12, as on TMDB. |
| **Ordinal** | The position of a regular episode in the whole work: 1, 2, 3… across seasons. It orders ranges, the room marker and gaps. Specials have none. |
| **Relation** | A typed, verified link between two works, curated by Tied. |

## 3. Entities and identity

| Entity | Identity | Key fields | Rules |
|---|---|---|---|
| Work | Tied id | kind: `series` or `film` | Never derived from a provider id. |
| Segment | Tied id | work, season number, part (null when the season is a single block), specials flag | Unique on (work, season, part). |
| Episode | Tied id | work, segment, kind, number, ordinal | Regular and film units have an ordinal; specials do not. Unique on (work, ordinal). A film holds exactly one unit, of kind `film`, ordinal 1. A series holds no `film` unit. |
| Viewing (defined by #46 and #53, shown here for the catch-up rule) | Tied id | person, work, room (null outside any room), coverage, rating | Progress is stored here. A rewatch is a new viewing. See §4. |
| Relation | (from, to, type) | type, verified date | See §5. |
| External reference | (provider, external id) | Tied entity, fetched date | See §6. Progress never references it. |

A **film** is shaped like a one-episode work. A session or a viewing therefore references a film exactly as it references an episode. Whether a film was stopped partway is a property of the viewing (#46), not of the catalog.

## 4. Ordering and the range rule

1. **Order comes from the ordinal**, never from a provider id. TMDB episode ids are not in episode order (#29 §2.1).
2. **A range is a set of episodes of one work.** It never spans two works and never contains a special. It is shown as runs of consecutive ordinals, for example "6 à 9" or "7 et 9". A run may cross a part or season boundary, such as *86* 10–12 or *Haikyu!!* S1E25 → S2E1. Formatting by language belongs to #8.
3. **Room marker** = the first regular episode whose ordinal is above the highest ordinal confirmed in that room's sessions. It is the first episode if nothing is confirmed, and none when the work is finished. Specials never move it.
4. **Progress belongs to a viewing, not to a member.** A viewing is one person's pass through a work, with its own coverage (a set of Tied episode ids) and its own rating. A rewatch is a new viewing, and the earlier one is kept (`docs/product.md`). A member can therefore hold several viewings of one work: Phil's complete 2021 solo viewing and his viewing for the room.
5. **Cycles.** Each collective viewing of a work in a room is a **cycle**. A new collective viewing of the same work starts a new, independent cycle. Earlier cycles, their progress and their ratings are kept. In M1 there is **one active collective cycle per (room, work)**.
6. **Catch-up in a room** = the episodes confirmed in the sessions of the room's **active cycle**, held since the member joined, minus the coverage of the member's viewing in that cycle and of the solo catch-up viewings attached to it. It is a **set, not a counter**: attending a later session never closes an earlier gap.
7. **A solo catch-up (S6) is its own viewing.** It is recorded separately and **explicitly attached** to the member's viewing in the room's cycle. Only an attached viewing counts. Earlier viewings and other rooms' viewings **never** reduce a gap automatically.
8. **No retroactive catch-up.** Episodes confirmed before the member joined are not theirs to catch up.

### Worked example: scenario #1 on *Haikyu!!*

Each step is checked by the test `S1–S6`.

| Step | Event | Room marker | Phil's catch-up |
|---|---|---|---|
| S1 | Lina, Noah and Phil each have 1–5 | — | — |
| S2 | Session 6–9, Lina and Noah attend | — | — |
| S3 | | **10** | 6–9 |
| S4 | | 10 | **6–9** (one run) |
| S5 | Session 10, all three attend; Phil records 10 | **11** | **6–9 still** |
| S6 | Phil watches 6 and 7 alone | 11 (unchanged) | **8–9** |

Other cases checked:
- with 6 and 8 watched, the reminder is **7 and 9** (two runs);
- a newcomer has no gap for sessions held before they joined.

**S7**, checked by the test `S7`: Phil's complete 2021 solo viewing, rated 9/10, stays as it was. His room catch-up is still 6–9, then 8–9 after S6. A viewing for another room does not close it either. The rating itself belongs to #53 and #55.

### Worked example: the change of part in *86*

- One work, season 1, with part 1 = episodes 1–11 and part 2 = episodes 12–23.
- A session 10–12 is **one range**, across parts 1, 1 and 2.
- The marker then shows episode 13, part 2.

Checked by the `86: change of part` tests.

## 5. Specials, films and curated relations

- **Specials** are recorded like any episode, but they have no ordinal. They are never counted in a range, a marker or a catch-up.
- **Recap episodes** numbered by the source within a season stay regular episodes, because they belong to the numbering. Only unnumbered extras are specials.
- **Recap films and stand-alone films** are separate works, related to the series where verified.
- **Relation types** needed by #34:

| Type | Direction | Example |
|---|---|---|
| `sequel` | A is followed by B. `prequel` is derived as its inverse and never stored. | *Haikyu!!* → *Haikyu!! The Dumpster Battle* (2024 film) |
| `side_story` | A has a side story B | OVA released as a separate work |
| `recap_film` | A is summarised by film B | *Haikyu!!* films 1 and 2 |
| `alternative_version` | A and B adapt the same source | anime film `504253` ↔ live-action film `449132` |
| `spin_off` | B is derived from A | — |

Rules:
- Only **verified** relations are stored, each with the date it was verified and its evidence. An absent relation reads as **unknown**, never as "none" (#34 shows it as unknown).
- No self-link, no duplicate, no `sequel` loop.

Checked by the `curated relations` tests.

**Who curates.** No source that Tied may store provides these links: TMDB has none, and Wikidata has none for *Haikyu!!* (#29 §2.4). **Philippe owns them** (decision of 2026-12-17). Each one is verified and dated whenever it is added or corrected.

## 6. Mapping to sources

An **external reference** links a Tied work, segment or episode to a provider id. It holds:
- provider: `tmdb`, `wikidata`, or later `mal` if the fallback is activated;
- the external kind: `tv`, `movie`, `season`, `episode`, `item`;
- the external id;
- the Tied entity;
- the date it was fetched.

| Rule | Detail |
|---|---|
| One provider id → one Tied entity | Unique on (provider, kind, external id). One Tied entity has at most one id per provider and kind. |
| TMDB rows: 6 months | Refreshed or deleted within 6 months of their fetch date (TMDB API terms §1.C), and purged if the licence ends (§1.D). |
| Wikidata rows: no limit | CC0. |
| AniList, Jikan | Never stored (#29). |
| Renumbering | When a provider renumbers or re-identifies an episode, only the reference changes. The Tied id, number, ordinal and every recorded progress stay as they are. A change the mapping cannot place is flagged for review, never applied silently. |
| Disappearance | When a provider drops an episode or a work, the reference is deleted. The Tied entity and its progress remain. |
| Segments | A Tied segment maps to a TMDB season plus an episode range. *86* part 2 = TMDB season `145370`, episodes 12–23. **Only part 1 carries the season's mapping**, since a provider id maps to one Tied entity; later parts are found by (work, season, part) and dated by that mapping (#32 slice 2). A TMDB episode group may help find a part's boundary, together with `episode_type: mid_season` (#29 §2.1). |

Checked by the `external mapping` tests.

### Mapping of the three investigation titles

Observed through the TMDB API on 2026-12-16 (#29 §2.1).

| Tied entity (illustrative) | TMDB | Wikidata |
|---|---|---|
| Work *Haikyu!!* | tv `60863` | `Q67144604` |
| Segment S1 | season `60937` | `Q97182002` |
| Segment S4 part 1 | season `120031`, episodes 1–13 | `Q97304396` (both parts) |
| Segment S4 part 2 | (found through part 1: same season, episodes 14–25) | `Q97304396` (both parts) |
| Episodes S1E5 → S1E10 | `986236`, `986234`, `986235`, `986233`, `986232`, `986230` | — |
| Work *86* | tv `100565` | — (not queried) |
| Segment part 1 | season `145370`, episodes 1–11 | — |
| Segment part 2 | (found through part 1: same season, episodes 12–23) | — |
| Work *I Want to Eat Your Pancreas* (anime) | movie `504253` | `Q56421709` |
| Work *Let Me Eat Your Pancreas* (live action) | movie `449132` | — |
| Work *Haikyu!! The Dumpster Battle* | movie `1012201` | — |

**These TMDB ids are themselves stored data.** They must be refreshed or removed by **2027-06-16**, the same deadline and the same owner (the Catalogue session) as [`source-evaluation.md`](source-evaluation.md) §8 and decision 0005 ([#111](https://github.com/PhilJordan18/Tied/pull/111)). The tests use placeholder ids only.

### Cross-reference lists

| List | Licence | Use |
|---|---|---|
| Wikidata | CC0 | Usable, but incomplete |
| [`anime-offline-database`](https://github.com/manami-project/anime-offline-database) | ODbL 1.0 + DbCL 1.0, archived on 2026-07-04 | Not evaluated in depth. Share-alike would apply to any database derived from it. |
| [`Fribb/anime-lists`](https://github.com/Fribb/anime-lists) | No licence stated | Not usable |

## 7. Invariants for #72

This list is for Infrastructure. Each item can become a constraint or a database test.

1. Every work, segment and episode has a **Tied id** that never changes and is never derived from a provider id.
2. Viewings, sessions, progress, ratings and reminders reference **Tied ids only**. No foreign key points to an external reference.
3. Segment: unique (work, season, part). A season is either a single segment with no part, or parts 1…n.
4. Episode:
   - unique (work, ordinal) when the ordinal is not null;
   - ordinal null ⇔ kind `special`;
   - number unique within (work, season) for regular episodes.
5. A film work holds exactly one episode, of kind `film`, ordinal 1. A series holds no `film` unit.
6. A range or a session covers episodes of **one** work. Specials are recorded but excluded from ranges, the marker and the catch-up.
7. The room marker and the catch-up are **derived** (§4), never stored as counters. Progress is stored **per viewing**, not per member. A room's catch-up = the confirmed episodes of its active cycle since joining, minus the coverage of the member's viewing in that cycle and of the solo viewings explicitly attached to it. No other viewing reduces it. The constraint and its test belong on whatever builds that coverage.
8. External reference: unique (provider, kind, external id). At most one per (Tied entity, provider, kind). It carries `fetched_at`. TMDB rows are refreshed or deleted before 6 months. AniList and Jikan rows never exist.
9. Deleting an external reference never deletes or changes a Tied entity or a recorded episode.
10. Relation:
    - unique (from, to, type), from ≠ to;
    - `sequel` acyclic, `prequel` never stored;
    - a verified date is required;
    - no row means unknown.
11. Viewing cycle (added 2026-12-17): at most **one active collective cycle per (room, work)**. A new collective viewing of a finished work opens a new cycle, and earlier cycles stay. A solo catch-up viewing carries a foreign key to the cycle viewing it serves.
12. The catalog structure taken from TMDB (numbers, ordinals, existence of episodes) is refreshed within 6 months while TMDB answers. **A work that cannot be refreshed in time keeps its Tied ids, numbers and ordinals**: recorded progress depends on them (Philippe, 2026-12-23, question 5 of [#32](https://github.com/PhilJordan18/Tied/issues/32#issuecomment-8004631891)). Its TMDB values go: title (shown « Titre inconnu · Unknown title »), French and original titles, dates, runtime, poster, and every TMDB id. Tied ids and recorded history never depend on TMDB.

## 8. Confirmed, unknown, allowed to store

### 8.1 Confirmed

- Each TMDB episode has its own id, and those ids are not in episode order.
- TMDB merges a season's parts and marks the break with `mid_season`.
- Specials are in season 0.
- TMDB has no series→film link, and neither does Wikidata for *Haikyu!!*.

Evidence: #29 §2.1 and §2.4, observed 2026-12-16.

- The progression rules of §4 and the invariants of §7 hold on the reference model: 26 tests pass.
- Four deliberate breaks are each caught: a counter-style catch-up, counting specials, counting every viewing of the member instead of the cycle's viewing (S7), and counting a solo viewing that is not attached to the cycle (S6, 2026-12-17).

### 8.2 Unknown

- **Stability of TMDB episode ids over time.** It cannot be measured within this card. §6 makes progress independent of it.
- **Whether a catalog structure derived from TMDB counts as "TMDB information"** under the 6-month rule. It stays legally unclear, but Philippe decided on 2026-12-17 to **treat it as if it does**: it is refreshed within 6 months (invariant 12). On 2026-12-23 ([#32](https://github.com/PhilJordan18/Tied/issues/32#issuecomment-8004631891), question 5) he decided that **numbers and ordinals stay after a purge**, since recorded progress depends on them; only the TMDB values listed in invariant 12 go. If the licence ends, Tied keeps its ids and every recorded progress, and rebuilds the rest from another source.

Decided on 2026-12-17 and no longer unknown: who curates relations (Philippe; invariant 10 requires a verified date), how a solo catch-up attaches (a separate, attached viewing), the joining rule (no retroactive catch-up), and rewatches in a room (a new cycle).

### 8.3 Allowed to store

| Data | Duration | Condition |
|---|---|---|
| Tied ids, segments, numbers, ordinals, kinds | Permanent. Refreshed from TMDB within 6 months while it answers; kept after a purge (invariant 12, question 5 of #32). | — |
| TMDB external references and TMDB fields | 6 months at most, then refresh or delete | Non-commercial use, attribution shown (decision 0005) |
| Wikidata references | No limit | CC0 |
| Curated relations | Permanent | Verified, dated, with their evidence |
| AniList, Jikan | Not allowed | Excluded (#29) |

## 9. Replay

```bash
flutter test test/catalog/catalog_progress_rules_test.dart
```
