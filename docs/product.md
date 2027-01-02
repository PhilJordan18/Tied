# Product contracts

Shared between design, data and implementation. Change these through an issue, not in passing.

## Promise and scope

“What are we watching together, and where do we pick up?” Tied covers discovery, organisation and tracking of anime watched solo, as a couple, with family or with friends. The video is watched on an external service.

Out of scope: video streaming, Teleparty-style synchronisation, manual import of platform histories.

## Vocabulary

| French | English | Meaning |
|---|---|---|
| Salon | Room | A group of members who watch together. One creator. A member can belong to several rooms. |
| Playlist | Playlist | The room's ordered list of proposed titles, each with its author. |
| Séance | Watch session | One confirmed viewing by the room: a film, one episode or a range, with the list of attendees. |
| À rattraper | Catch up | Episodes the room watched in a session a member did not attend. Derived from data. |
| À revoir | To rewatch | A voluntary pin a member sets for themselves on a whole title. Creates no viewing. |
| Visionnage | Viewing | One time a member watches a title, alone or in a room, with its own context, progress and rating. Each member numbers their own. |
| Recommencer | Start again | Opens a new viewing of a title. The earlier viewing is kept. |

*Catch up* and *To rewatch* are never merged.

## Invariants

- Room progress and individual progress are separate facts. The room resume point follows room sessions; a member's progress follows their own viewings.
- Confirming a session is one action that records the shared session and a viewing for each attendee, atomically. Replaying it after a network failure creates no duplicate.
- Attending a later session does not close an earlier gap.
- A title a member explicitly dropped stops producing resume reminders for that member.
- Ratings are individual and per viewing context. A room average is always shown with its number of voters.
- The room creator manages invitations and members. A removed member loses room access; leaving or removal preserves the person's own history.
- Archiving a room with several members requires the creator's request and the agreement of at least one other member, with an in-app notification and the possibility to refuse or cancel. An archive is read-only.
- Interface language (FR/EN), the member's real country, audio language and subtitle language are four independent values.
- For regional offers, *unknown* and *confirmed unavailable* are different states. Catalog metadata, a regional offer and the languages of that offer are three separate things. Each country is represented by its own verified data.

## Acceptance scenario

Tracked in [#1](https://github.com/PhilJordan18/Tied/issues/1).

Three members have watched *Haikyu!!* up to episode 5. Two of them confirm a session covering episodes 6–9. The room resumes at 10. The third member must catch up 6–9. If they watch 10 with the group, the 6–9 gap remains. If they then catch up 6 and 7 alone, their reminder becomes 8–9. A member's earlier complete viewing and its rating stay accessible.

## Workstreams

| # | Workstream | Parent issue |
|---|---|---|
| 1 | Design and navigation | [#2](https://github.com/PhilJordan18/Tied/issues/2) |
| 2 | Accounts and invitations | [#12](https://github.com/PhilJordan18/Tied/issues/12) |
| 3 | Home and library | [#20](https://github.com/PhilJordan18/Tied/issues/20) |
| 4 | Catalog | [#28](https://github.com/PhilJordan18/Tied/issues/28) |
| 5 | Collaborative playlist | [#37](https://github.com/PhilJordan18/Tied/issues/37) |
| 6 | Watch sessions and progress | [#45](https://github.com/PhilJordan18/Tied/issues/45) |
| 7 | Ratings and room life | [#54](https://github.com/PhilJordan18/Tied/issues/54) |
| 8 | Foundations and delivery | [#68](https://github.com/PhilJordan18/Tied/issues/68) |
