# Data contract

Infrastructure owns this contract. [#72](https://github.com/PhilJordan18/Tied/issues/72) delivers this document first, then versioned SQL and pgTAP tests after the contract merges. The starting point is dev at `b597004`. [Product contracts](../product.md), the [catalog model](../catalog/model.md) and the recorded decisions on [#30](https://github.com/PhilJordan18/Tied/issues/30#issuecomment-7825165307) and [#31](https://github.com/PhilJordan18/Tied/issues/31#issuecomment-7825165703) define the behavior. Fixture identifiers and coverage are provisional.

## Entities and invariants

| Entity | Identity and constraints |
| --- | --- |
| Profile | One application profile per Auth user ID. Public display fields and private preferences are separate read surfaces. Foreign keys to a profile use non-cascading deletion. The account feature owns a controlled deletion operation and decides removal or anonymisation per surface. Until that operation exists, deletion is refused, including deletion through Auth that would remove the profile or strand its references. |
| Room | Stable room ID and creator profile. Archive state makes the room read-only. Creator succession and archive workflows follow their own cards. |
| Membership | Stable ID per admission, room ID, member ID, start and nullable end timestamps. One open membership per room and member. End must follow start. Leaving or removal closes the membership and revokes room access. Rejoining creates a new admission. |
| Invitation | Room, issuer, expiry, lifecycle state and recorded acceptance when present. Accept atomically with membership creation and prevent reuse. The token format and recipient binding are provisional pending #13/#17. Store only a token hash. Lookup is by token through a controlled server operation callable by an authenticated user, with no direct table reads and no anonymous lookup in this version. A valid lookup returns room name, issuer display name, expiry and state. Unknown, expired, revoked and used tokens share one generic unavailable response. Token format and recipient binding remain provisional for #13/#17. |
| Work | Stable Tied ID for each series, film or adaptation. Provider changes never replace that ID. |
| Segment | Stable Tied ID and owning work. Unique season/part, including the no-part case. A season has either one unpartitioned segment or numbered parts. |
| Episode | Stable Tied ID, work, kind and optional segment. Episode and segment must agree on work. Unique non-null ordinal per work, null only for specials. Regular episode number is unique per work and season across parts. A film has exactly one film unit at ordinal 1. A series has zero film units. |
| External mapping | Unique provider/kind/external ID and at most one mapping per Tied entity/provider/kind. Record source and fetch time. Refresh or remove TMDB mappings and TMDB-derived structure within six months. Keep editorial provenance separate and preserve Tied identities and ledger rows when a mapping disappears. Catalogue owns refresh tracking in #117. |
| Editorial relation | Unique directed (from, to, type), distinct works, `verified_at` required. Sequel graph is acyclic and prequel is derived. Philippe owns additions and corrections. |
| Playlist entry | Stable ID, owning room/work, proposer and position. Preserve attribution when membership ends. Reordering is atomic per room. |
| Collective cycle | Stable ID and owning room/work. One active cycle per room/work, enforced by a partial unique index on open rows. Closing the current cycle and creating its successor is one transaction. Old cycles keep sessions, viewings, coverage and stable references for ratings. |
| Watch session | Cycle, room/work and occurrence timestamp, with unique participating memberships and a set of non-special episodes of that work. Session, episode rows, attendees and coverage writes commit atomically. Same confirmation key and payload returns the existing result. A conflicting payload fails. Use room-scoped unique confirmation keys and serialize lifecycle changes with writes to the active cycle. |
| Viewing | Stable ID, owner, work and context. A room viewing references an admission and cycle and is unique per admission/cycle. The first attendance or linked catch-up operation creates it atomically if absent, including for a member who has never attended. Concurrent operations reuse the same row. Composite keys enforce shared room and work. Solo and rewatch viewings have independent coverage. An S6 solo viewing has a foreign key to its exact target room viewing, with the same owner/work. Creation requires active admission and cycle. No chains, self-links or retargeting. |
| Episode coverage | Unique viewing/episode, same work on both sides. Attendee coverage belongs to their room viewing. Personal coverage remains attached to its original viewing across catalog refresh, removal, rejoin and a new cycle. |

Enforce cross-row invariants through constraints or transactional writes backed by locking where uniqueness or concurrency requires it. Store immutable IDs in sessions, viewing history and downstream rating references. Provider IDs, episode labels and ordinal changes never drive cascading deletion. Keep rating tables, archiving workflows and notifications in their feature cards.

## Progress and history

- The room resume point is derived from the greatest eligible confirmed ordinal in the active cycle, plus one when a next episode exists. A missing earlier episode does not move the resume point backwards. Sessions 1–5 then 7 resume at 8.
- Catch-up starts with confirmed eligible episodes from the active cycle in sessions held on or after the current membership start. Subtract the member's coverage for that membership/cycle plus solo coverage explicitly linked to that viewing. Specials are excluded from ranges, resume and catch-up. Earlier viewings, unlinked solo, other rooms and prior memberships contribute zero coverage to the current gap.
- Example: Phil joins cycle A at 18:00 and leaves at 20:00. Phil rejoins the same cycle at 21:00 with a new membership and room viewing. A session at 20:30 adds no gap to the new membership. A session at 21:00 is eligible. The previous coverage and its rating references remain on the old viewing. Phil's room access during the interval is revoked.
- Starting cycle B in the same room and work gives members fresh progress and zero inherited coverage. Cycle A stays historical. A linked solo catch-up remains attached to cycle A's exact viewing.

## Read and write contract for #73

All client access to new tables is closed by default until #73. The table describes intended authorization. All writes validate the actor and references server-side.

| Surface | Intended readers | Intended writers |
| --- | --- | --- |
| Profile | Owner reads private profile. Room peers see only the display projection needed in their room. | Owner updates editable fields. Account service provisions the profile. |
| Room / membership | A person can read their own admissions, open or closed. Active room members can read the minimum closed-admission attribution needed for past sessions and playlist entries. Any room-scoped read checks an open membership at query time. Former members keep their own history only. | Creator manages admission and removal. Non-creators may leave themselves. The creator cannot end their own membership outside succession. A removed member rejoins only through a new invitation. |
| Invitation | Creator manages room invitations. An authenticated token holder sees the valid-token projection defined above. | Creator creates and revokes. The acceptance operation verifies Auth, eligibility, expiry and one-time use. |
| Catalog / mappings / editorial relations | Client catalog projection for authenticated consumers. Raw mappings are internal to approved catalog operations. | Catalogue service refreshes provider data. Philippe owns verified editorial relations. |
| Playlist | Active room members, including historical proposer display attribution only where needed. Former members have no access. | Active members submit proposals through the scoped operation. Room management enforces ordering and frozen-list policy. |
| Collective cycle | Active room members can see room cycles subject to archive and history access. Former members have no room-cycle access. | Room creator starts a rewatch or closes a cycle through a server-authorized transaction. Ordinary members and former members cannot manage cycles. Any delegated authority requires an explicit product decision in #73. |
| Watch session / attendance | Active room members may read historical room sessions, including sessions held before their current admission. This historical access does not make them eligible for catch-up. Former attendees appear only by stored display attribution needed for the session. Former members lose room-session access. | The session confirmation operation checks active membership, selected cycle, attendee admissions and the work before committing. |
| Viewing / coverage | Owner reads their own history. Active room members see the authorized room progress projection for the selected cycle, comprising only that cycle’s viewing and its linked solo coverage. Creator status gives no extra access to personal viewings. | Owner writes their solo viewing and permitted S6 link. Room attendance coverage is written by the confirmation transaction. |

## Alignment with the #7 client interfaces

| Current client model | Contract and follow-up |
| --- | --- |
| Special represented as a related title | #7 aligns to an episode kind for specials attached to a work. A separately catalogued work keeps its own identity. |
| Season number, first episode and count | #7 aligns to segments with optional parts and stable IDs. |
| Sessions and viewings have no cycle | #7 aligns both room models to cycle identity. |
| `watchedSolo` stored on the room viewing | #7 aligns to separate solo viewings linked to the exact room viewing. |
| Rating embedded in a viewing | Rating persistence remains in #53/#55, keyed by viewing ID. |
| Rewatch reminder type | Persistence remains in #24/#25. |

## Regional availability interface for #35

Record an offer by season or film, country, provider and offer type. If a part inherits season availability, expose that granularity explicitly. Keep `available`, `unavailable_confirmed` and `unknown` distinct. Missing evidence is unknown. Include source, fetch time and verified granularity. Audio and subtitle languages are independent and shown only at the level verified. TMDB watch/providers is the source, with JustWatch attribution and a six-month refresh policy. #35 owns these tables, migrations, tests and ingestion.

## SQL acceptance for the second PR

Use synthetic records in the disposable `tied-test` workdir. Keep one operator on that stack. Replay the migrations twice from empty and run pgTAP via the pinned CLI after checking local project ID, ports and absence of a remote link. Coordinate CI integration with #75.

| Test | Expected result |
| --- | --- |
| S1–S5 | Sessions 6–9 and 10 move room resume to 10 then 11. Phil's gap stays 6–9 after attending 10. |
| S6 | Separate linked solo viewing records 6 and 7. Phil's gap becomes 8–9 and room resume stays 11. An unlinked solo viewing does not reduce the gap. |
| S7 and room isolation | Earlier completed, unrelated solo and another room's viewings leave the gap intact. Attachments across members or works and retargeting are rejected. |
| Cycle lifecycle | Starting a second cycle preserves first-cycle data and starts new progress. Competing starts cannot create two active cycles. A new catch-up link to a closed cycle fails. |
| Join and rejoin boundary | Before-start sessions produce no catch-up. Equal timestamp is eligible. Rejoin uses a new membership/viewing, preserves historical coverage and excludes prior membership coverage from the new gap. |
| Confirmation retries | Same key and payload returns one record with one set of attendance/coverage. Conflicting payload and cross-work episode or attendee links fail. |
| Catalog integrity | Test film/series rules, duplicates, specials, sequel cycles, verified dates and mapping deletion with progress preserved. |
| Roles and history | Deny direct reads/writes to anon and authenticated roles before #73. Use privileged test setup to verify membership removal preserves personal viewing and coverage. Rating reference preservation is exercised when rating tables land. |
