# 0007 — Catalog model

**Status:** Decided by Philippe on 2026-12-17, on [#31](https://github.com/PhilJordan18/Tied/issues/31).
**Used first by:** [#72](https://github.com/PhilJordan18/Tied/issues/72) (data contract), [#46](https://github.com/PhilJordan18/Tied/issues/46), [#49](https://github.com/PhilJordan18/Tied/issues/49), [#52](https://github.com/PhilJordan18/Tied/issues/52), [#34](https://github.com/PhilJordan18/Tied/issues/34).

## Context

Progress, ranges and gaps must stay correct while sources number seasons, parts and episodes differently. The model and its executable cases are in [catalog/model.md](../catalog/model.md), investigation #31, with tests under `test/catalog/`.

## Decision

The **ten invariants** of `model.md` §7 are accepted:
- Tied-owned ids;
- one work per series, with identifiable seasons and parts;
- a film is a one-unit work;
- ordinals within a work, with specials outside them;
- progress per viewing;
- a refreshable external mapping;
- typed, verified relations.

Philippe completed them with these decisions:
- **A solo catch-up** is its own viewing, explicitly attached to the member's viewing in the room.
- **Each new collective viewing** of a work in a room is a new, independent cycle. Earlier cycles, progress and ratings are kept.
- **One active collective cycle** per (room, work) in M1.
- **No retroactive catch-up** for sessions held before a member joined.
- **Other viewings never count.** Earlier viewings and other rooms' viewings never reduce a gap automatically.
- **Relations between works** are owned by Philippe, and verified and dated on every addition or correction.
- **The structure taken from TMDB** follows the 6-month refresh as a precaution. Tied ids and history stay independent of it.

## Consequences

- `model.md` §7 now lists 12 invariants. #72 turns them into `docs/contracts/data.md` and its constraints.
- #52's gap criterion no longer counts episodes "seen in any context". It counts only the cycle viewing and the solo viewings attached to it.
- TMDB ids quoted in `model.md` expire with the other TMDB evidence on 2027-06-16 ([#117](https://github.com/PhilJordan18/Tied/issues/117)).

## Still unknown

The long-term stability of TMDB episode ids. The model keeps progress independent of it.
