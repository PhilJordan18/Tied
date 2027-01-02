# Decisions

Recorded decisions are in [decisions/](decisions/README.md), one record each. The tables below list what is still open: each line names the issue where the decision is prepared and what must wait for it. Accepted decisions are recorded on their issue or in a record, then reflected in the README.

## Recorded

| Topic | Decision | Record |
|---|---|---|
| Routing | `go_router`, path URLs on web | [0001](decisions/0001-routing.md) |
| Localisation tooling | `flutter_localizations`, `gen_l10n`, ARB files in FR and EN | [0002](decisions/0002-localisation.md) |
| State management | Riverpod 3, hand-written providers | [0003](decisions/0003-state-management.md) |
| Dependency injection and build-time values | Riverpod providers; `TIED_DATA_SOURCE` next to the Supabase values, explicit in `release` builds | [0004](decisions/0004-dependency-injection.md) |
| Catalog source | TMDB only for metadata, Wikidata for cross-ids, official MyAnimeList API as an unproven fallback; AniList and Jikan excluded; internal Tied ids; protected APIs server-side. Retention deadlines 2027-06-03 and 2027-06-16, owned by Philippe ([#117](https://github.com/PhilJordan18/Tied/issues/117)) | [0005](decisions/0005-catalog-source.md) |
| Regional availability | TMDB `watch/providers` with JustWatch credited; per season or film; available, confirmed unavailable, unknown; languages only at the verified level; no new provider account in M1 | [0006](decisions/0006-regional-availability.md) |
| Catalog model | Ten invariants of `catalog/model.md` plus: separate attached solo catch-up, one active collective cycle per room and work, no retroactive catch-up, relations owned by Philippe, TMDB structure refreshed within 6 months | [0007](decisions/0007-catalog-model.md) |
| Sign-in method | One-time code sent by e-mail and typed in the app; signing up and signing in are the same step. No return link, so no session is ever read from an address. The session is kept on the device until sign-out or until the server ends it; on iOS and Android in the secure store of the phone, never in plain text for a new sign-in, and not carried to another phone; in a browser, in its storage ([#128](https://github.com/PhilJordan18/Tied/issues/128)) | [investigation](auth/sign-in-investigation.md), [#14](https://github.com/PhilJordan18/Tied/issues/14#issuecomment-7856472217) |
| Private catalog calls | Supabase Edge Functions in TypeScript, `catalog` and `catalog-maintenance`: the only path from Tied to TMDB, whose token stays on the server | [access-layer.md](catalog/access-layer.md), [#32](https://github.com/PhilJordan18/Tied/issues/32) |
| Database host | Supabase: the CLI with Docker for the local and disposable stacks, `tied-dev` for shared development. Neon only if a concrete Supabase constraint is written down; none has been | [#71](https://github.com/PhilJordan18/Tied/issues/71) |
| Flutter Web hosting | Railway, static website, for a trial with friends on `tied-dev`; only a build accepted by `tool/ci/web_publication.py` is published | [web-hosting.md](web-hosting.md), [#77](https://github.com/PhilJordan18/Tied/issues/77) |
| Creator succession | A creator who leaves chooses a member; otherwise the member who has been there longest takes over. An inactive creator is not covered by this decision | [#63](https://github.com/PhilJordan18/Tied/issues/63#issuecomment-8045812844) |
| Closing a room | Someone alone in their room who leaves closes it. They keep what they watched; the room is not erased, and nobody can open it any more | [#64](https://github.com/PhilJordan18/Tied/issues/64#issuecomment-8161878435) |
| Frozen sequence | Any member unfreezes it, and the others see who did. While it is frozen, only the person who proposed a title and the person who runs the room today can remove it. The title in progress cannot be removed | [#65](https://github.com/PhilJordan18/Tied/issues/65#issuecomment-8162738976) |
| Reading an archived room | Only the people who were members when it was archived. Those who had left before keep their own history. A room closed by the last person in it (#64) stays shut for everybody, that person included | [#66](https://github.com/PhilJordan18/Tied/issues/66#issuecomment-8162739491) |
| Archiving a room | Asked by whoever runs the room; the first answer of another member decides, and the person who asked is told of a refusal, not by whom. Someone alone archives at once and keeps reading. An archive is final. Anyone may leave it, the person who ran it included, with no one to choose; the others still read it (#61) | [#60](https://github.com/PhilJordan18/Tied/issues/60#issuecomment-8171267729) |
| Deleted account | What the person did in a room stays, without their name; their personal history is deleted. By default, until the rest of #67 is decided, someone who leaves or is removed keeps their name there | [#67](https://github.com/PhilJordan18/Tied/issues/67#issuecomment-8045812408) |
| Notifications | Kept 90 days, read or not. This decides nothing else of #67 | [#62](https://github.com/PhilJordan18/Tied/issues/62#issuecomment-8162676421) |
| Why to come back to a title | Home says it when new episodes came out, or when nothing was watched for 21 days, with how long it has been ("Il y a 3 semaines"), never "En suspens". Rows with new episodes come first; the main card never changes. A room that has moved on to another title is told nothing | [#23](https://github.com/PhilJordan18/Tied/issues/23#issuecomment-8170187611) |
| Solo card of a title | It counts only what the person watches alone. Continued with a room, it can still say "Il y a 3 semaines" | [#23](https://github.com/PhilJordan18/Tied/issues/23#issuecomment-8172530133) |
| Last opened room | Not remembered. The app opens on Home, which shows first the title watched most recently, with its room | [#19](https://github.com/PhilJordan18/Tied/issues/19#issuecomment-8172559155) |
| Correcting a session | By the people who attended it and the person who runs the room today. Every current member sees who corrected it and what changed. The history of someone who left never changes, and they stay in the session. A title finished by mistake does not reopen by itself. An episode taken out in the middle is missing for nobody | [#51](https://github.com/PhilJordan18/Tied/issues/51#issuecomment-8166392626) |
| Deleting a session | By the people who may correct it, for good: it can only be entered again, with the date of that day. Every current member sees who deleted it, when and what it was; nobody is notified. An evening kept on a phone and sent again after the deletion is not saved: « Cette séance a été supprimée du salon ». Someone who left keeps it in their own history | [#256](https://github.com/PhilJordan18/Tied/issues/256#issuecomment-8171201385) |

Source layout and ownership of shared files: [decisions/README.md](decisions/README.md#shared-conventions).

## Open

Nothing below is decided.

### Product arbitrations (owner: Philippe)

| Question | Blocks only | Issue |
|---|---|---|
| Whether the ratings of someone who left count in the room average, and how long anything is kept (notifications excepted) | The room average ([#56](https://github.com/PhilJordan18/Tied/issues/56)); account deletion | [#67](https://github.com/PhilJordan18/Tied/issues/67) |

The rest of the backlog can move forward while these are open.
