# Open decisions

Nothing on this page is decided. Each line names the issue where the decision is prepared and what must wait for it. Accepted decisions are recorded on their issue and then reflected in the README.

## Technical

| Topic | Proposed | Decide before | Issue |
|---|---|---|---|
| Routing | `go_router` | App shell and deep links | [#70](https://github.com/PhilJordan18/Tied/issues/70) |
| Localisation tooling | `flutter_localizations`, `gen_l10n`, ARB files in FR and EN | First user-visible strings | [#70](https://github.com/PhilJordan18/Tied/issues/70) |
| State management and dependency injection | Open | Fixture layer and first feature | [#70](https://github.com/PhilJordan18/Tied/issues/70) |
| Sign-in method | Open | Sign-up and invitation acceptance | [#13](https://github.com/PhilJordan18/Tied/issues/13) |
| Catalog source | TMDB as first candidate; AniList, Jikan and others compared | Catalog access layer, search, title detail | [#29](https://github.com/PhilJordan18/Tied/issues/29) |
| Regional offers and languages | Depends on what sources can verify | Regional display | [#30](https://github.com/PhilJordan18/Tied/issues/30) |
| Catalog identifiers and episode model | Open | Initial data contract | [#31](https://github.com/PhilJordan18/Tied/issues/31) |
| Private catalog calls | Supabase Edge Function in TypeScript | Catalog access layer | [#32](https://github.com/PhilJordan18/Tied/issues/32) |
| Flutter Web hosting | Railway | Distribution preparation | [#77](https://github.com/PhilJordan18/Tied/issues/77) |
| Database host | Supabase. Neon is considered only if a concrete Supabase constraint is written down | — | [#71](https://github.com/PhilJordan18/Tied/issues/71) |

## Product arbitrations (owner: Philippe)

| Question | Blocks only | Issue |
|---|---|---|
| Creator succession | Creator leaving; who may request archiving afterwards | [#63](https://github.com/PhilJordan18/Tied/issues/63) |
| Closing a room with one member left | Archive request flow | [#64](https://github.com/PhilJordan18/Tied/issues/64) |
| Unfreeze and removal rights in a frozen sequence | Unfreeze / removal parts of the freeze feature | [#65](https://github.com/PhilJordan18/Tied/issues/65) |
| Archive access for former members | Read-only archive | [#66](https://github.com/PhilJordan18/Tied/issues/66) |
| Retention and anonymisation beyond existing guarantees | Departed members in averages and history; account deletion | [#67](https://github.com/PhilJordan18/Tied/issues/67) |

The rest of the backlog can move forward while these are open.
