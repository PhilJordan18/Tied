# Design hand-off

Maps every screen of the Claude Design hand-off to a journey and to the issue that implements it, lists the gaps, and traces the [#1](https://github.com/PhilJordan18/Tied/issues/1) acceptance scenario to screens. Deliverable of [#3](https://github.com/PhilJordan18/Tied/issues/3).

- Rules written on each board: [notes.md](notes.md).
- Colour values of the seven modes: [tokens.md](tokens.md).
- Exported screens: [`screens/`](screens/), one PNG per frame.

Dated 2026-12-01. The issue text remains the reference for scope; if an issue changes after that date, check its row here.

## Source and version

| | |
|---|---|
| Source | Claude Design canvas "Tied — design canvas" |
| Pinned version | 38, id `1796152424-a0cf` |
| Access | Private. The canvas opens for Philippe only. This repository does not depend on it: the screens are exported in [`screens/`](screens/) and the rules are copied in [notes.md](notes.md). |
| Link, for Philippe | <https://claude.ai/artifact/RFdbjBp1mDocyPLGe91UaY> |

The exports and the notes were produced from the pinned version. If the canvas changes, this file, the notes and the exports are updated in the same pull request and the version is re-pinned.

The canvas also holds a page of personal exploration that is outside this delivery.

### Boards at the pinned version

| Canvas page | Board | Title on the canvas | Fidelity | Exported |
|---|---|---|---|---|
| Carte et wireframes | `Main` | 01 · Carte de navigation | Wireframe | [whole board](screens/wf-navigation-map.png) |
| Carte et wireframes | `Scenario` | 02 · Scénario de référence Haikyu!! | Wireframe | [whole board](screens/wf-scenario.png) |
| Carte et wireframes | `Adaptation` | 03 · Règles d'adaptation | Wireframe | [whole board](screens/wf-adaptation.png) |
| Carte et wireframes | `WF1-Accueil` | P1 · Accueil et bibliothèque | Wireframe | [whole board](screens/wf-p1-home.png) |
| Carte et wireframes | `WF2-Invitation` | P2 · Comptes et invitations | Wireframe | [whole board](screens/wf-p2-invitation.png) |
| Carte et wireframes | `WF3-Decouverte` | P3 · Découverte et fiche | Wireframe | [whole board](screens/wf-p3-discovery.png) |
| Carte et wireframes | `WF4-Pays-langues` | P4 · Pays et langues | Wireframe | [whole board](screens/wf-p4-countries.png) |
| Carte et wireframes | `WF5-Playlist` | P5 · Salon et playlist | Wireframe | [whole board](screens/wf-p5-playlist.png) |
| Carte et wireframes | `WF6-Seance` | P6 · Confirmation d'une séance (prioritaire) | Wireframe | [whole board](screens/wf-p6-session.png) |
| Carte et wireframes | `WF7-Historique` | P7 · Historique, rewatch et notes | Wireframe | [whole board](screens/wf-p7-history.png) |
| Carte et wireframes | `WF8-Membres-archives` | P8 · Membres et archives | Wireframe | [whole board](screens/wf-p8-members.png) |
| Directions visuelles | `DirA-Fil` | Direction A · Le fil | Exploration, not retained | no |
| Directions visuelles | `DirB-Affiche` | Direction B · L'affiche | Exploration, superseded | no |
| Directions visuelles | `DirB-Palettes` | Direction B · cinq palettes | Exploration, superseded | no |
| Directions visuelles | `DirB-Modes` | Direction B · mode par défaut et sélecteur | Exploration, superseded | no |
| Livraison 2 · haute fidélité | `HF-Modes` | L2 · Écran de référence dans les sept modes | High fidelity | 7 frames |
| Livraison 2 · haute fidélité | `HF-Apparence` | L2 · Apparence, sélecteur de mode | High fidelity, interactive | 2 frames |
| Livraison 2 · haute fidélité | `HF-Accueil` | L2 · Accueil, premier lancement, bureau | High fidelity | 3 frames |
| Livraison 2 · haute fidélité | `HF-Seance` | L2 · Confirmation de séance Haikyu!! | High fidelity | 4 frames |
| Livraison 2 · haute fidélité | `HF-Salon` | L2 · Salon et playlist | High fidelity | 6 frames |
| Livraison 2 · haute fidélité | `HF-Invitation` | L2 · Invitation | High fidelity | 4 frames |
| Livraison 2 · haute fidélité | `HF-Fiche` | L2 · Découverte et fiche 86 | High fidelity | 4 frames |
| Livraison 2 · haute fidélité | `HF-Pays` | L2 · Pays et langues | High fidelity | 5 frames |
| Livraison 2 · haute fidélité | `HF-Historique` | L2 · Historique, rewatch et notes | High fidelity | 6 frames |
| Livraison 2 · haute fidélité | `HF-Membres` | L2 · Membres et archives | High fidelity | 5 frames |
| Livraison 2 · haute fidélité | `HF-SeanceEtats` | L2 · Séance : enregistrement, erreur, correction | High fidelity | 5 frames |
| Livraison 2 · haute fidélité | `HF-Composants` | L2 · Composants | High fidelity | 12 blocks |
| Livraison 2 · haute fidélité | `Proto-Haikyu` | L2 · Prototype cliquable Haikyu!! | Prototype, interactive | no |
| Livraison 2 · haute fidélité | `HF-Rattrapage` | L2 · Haikyu!! S5 et S6 : l'écart reste, rattrapage en solo | High fidelity | 4 frames |

A board opens on the canvas at `https://claude.ai/artifact/RFdbjBp1mDocyPLGe91UaY#artboard-<Board>`.

## Decisions validated by Philippe

- Visual direction **B « L'affiche »**: dark, poster-led, one accent, Barlow Condensed with DM Sans.
- **Seven appearance modes**, all part of the Flutter delivery. First launch uses **Noir et blanc · Black and white**. Minuit, Améthyste, Forêt, Encre, Cacao and Or are chosen in the appearance selector, and Noir et blanc can be chosen again at any time. Values: [tokens.md](tokens.md).
- First launch opens on a **real search field**, not a button leading to one.
- The profile screen is titled with the person's **display name**, not "Moi · Me". It opens from the avatar.

Where a high-fidelity frame and a wireframe differ, the high-fidelity frame wins. The wireframes remain the reference only for the states listed under [Still wireframe only](#still-wireframe-only).

## Journeys

Every high-fidelity frame is 390 wide unless a width is given. Frame numbers are the ones written on the boards.

### Navigation and shell

Wireframes only: [navigation map](screens/wf-navigation-map.png) and [adaptation rules](screens/wf-adaptation.png). Four destinations in the bar (Accueil · Home, Salons · Rooms, Découvrir · Discover, Ma liste · My list); the profile opens from the avatar; cross-cutting flows are confirming a session, catching up and proposing a title. The adaptation board gives the rule per width class with Home at 320, 390, 720 and 1280. The high-fidelity bar and rail are in [Home](#home-and-library) frames 1 and 3 and in [component 12](notes.md#components).

Issues: #4 (shell and adaptive navigation), #9 (routes and deep links), #10 (targets, keyboard, focus).

### Home and library

Board `HF-Accueil`. Rules: [notes](notes.md#home-first-launch-desktop).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Home for Phil, who missed 6–9: room resume point and personal reminder together | [home-1.png](screens/home-1.png) | #22, #23, #24 |
| 2 | First launch with the real search field and the two doors (create a room, paste a link) | [home-2.png](screens/home-2.png) | #22, #16, #17 |
| 3 | Home at 1280: rail, and the playlist of the hero room on the right | [home-3.png](screens/home-3.png) | #22, #4 |

Wireframe [P1](screens/wf-p1-home.png) also carries: the three signals with their actions (#23), offline and loading, My list with a long title and a missing poster (#21), dropping a title (#26), the rewatch reminders row (#25). The first-launch field hands its query to Discover search (#33); #33 does not mention first launch, so the field belongs to #22.

### Accounts and invitation

Board `HF-Invitation`. Rules: [notes](notes.md#invitation).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Invitation link opened on the web, signed out (Noah) | [invitation-1.png](screens/invitation-1.png) | #17, #9 |
| 2 | Sign-in, only when needed. **Replaced in the app**: see [Sign-in and logo](notes.md#sign-in-and-logo) | [invitation-2.png](screens/invitation-2.png) | #14, #17 |
| 3 | Arrival in the room after sign-in | [invitation-3.png](screens/invitation-3.png) | #17, #19 |
| 4 | Expired or revoked link: one message that reveals nothing about the room | [invitation-4.png](screens/invitation-4.png) | #18 |

Creating a room and its link (#16) is drawn in wireframe [P2](screens/wf-p2-invitation.png) and, for the link card, in [Members](#members-and-archives) frame 1. The "already a member" case of #18 is wireframe only.

### Discovery and title page

Board `HF-Fiche`. Rules: [notes](notes.md#discovery-and-title-page-86).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Search by an alternative title | [title-1.png](screens/title-1.png) | #33 |
| 2 | Title page of 86, top of the page | [title-2.png](screens/title-2.png) | #34 |
| 3 | Title page, structure of the work | [title-3.png](screens/title-3.png) | #34 |
| 4 | Propose to a room, as a sheet | [title-4.png](screens/title-4.png) | #38, #27 |

Adding to My list from the title page belongs to #21. Wireframe: [P3](screens/wf-p3-discovery.png).

### Countries and languages

Board `HF-Pays`. Rules: [notes](notes.md#countries-and-languages).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Profile screen: interface language, appearance, viewing country, audio, subtitles | [countries-1.png](screens/countries-1.png) | #15 |
| 2 | Known offer | [countries-2.png](screens/countries-2.png) | #35 |
| 3 | Offer known, languages unknown | [countries-3.png](screens/countries-3.png) | #35 |
| 4 | No offer in the country, and "no information for this country", side by side | [countries-4.png](screens/countries-4.png) | #35, #36 |
| 5 | International room: one row per member | [countries-5.png](screens/countries-5.png) | #35 |

Wireframe: [P4](screens/wf-p4-countries.png).

### Room and playlist

Board `HF-Salon`. Rules: [notes](notes.md#room-and-playlist).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Room with its playlist, orderable in place | [room-1.png](screens/room-1.png) | #40, #38, #19 |
| 2 | Reorder by dragging | [room-2.png](screens/room-2.png) | #39 |
| 3 | Reorder without dragging: the handle opens a four-item menu | [room-3.png](screens/room-3.png) | #39 |
| 4 | Alternate, with a preview before applying | [room-4.png](screens/room-4.png) | #42, #43 |
| 5 | Frozen sequence; new proposals go after it | [room-5.png](screens/room-5.png) | #44 |
| 6 | Room at 1280: current title fixed on the left, list on the right | [room-6.png](screens/room-6.png) | #39, #40, #4 |

Shuffle (#43) shares the preview pattern of frame 4 and has no frame of its own. #41 (concurrent reorders) has no screen by nature; one rule applies: the title in progress keeps its place and the list shows the server order after a conflict. Wireframe [P5](screens/wf-p5-playlist.png) carries the states not redrawn: empty playlist, single title, withdrawn title, start next, dropped by the room, failed reorder.

### Session confirmation

Boards `HF-Seance` and `HF-SeanceEtats`. Rules: [session](notes.md#session-confirmation-haikyu), [states](notes.md#session-saving-error-correction).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | How far: tapping 9 selects 6–9 from the room marker (Lina) | [session-1.png](screens/session-1.png) | #47 |
| 2 | Who was there: Phil unchecked, consequence written in place | [session-2.png](screens/session-2.png) | #47 |
| 3 | Session saved: room resumes at 10 | [session-3.png](screens/session-3.png) | #46, #48 |
| 4 | The same room for Phil, the absent member | [session-4.png](screens/session-4.png) | #52, #24 |

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Adjust the range with steppers, without dragging | [session-states-1.png](screens/session-states-1.png) | #47 |
| 2 | Saving: the screen stays in place | [session-states-2.png](screens/session-states-2.png) | #46 |
| 3 | Not saved yet, connection lost: the draft is kept | [session-states-3.png](screens/session-states-3.png) | #50, #76 |
| 4 | Retry succeeded: one line added, no duplicate | [session-states-4.png](screens/session-states-4.png) | #50 |
| 5 | Correction: 6–8 instead of 6–9 | [session-states-5.png](screens/session-states-5.png) | #51 |

Wireframe [P6](screens/wf-p6-session.png) also carries a film (finished or stopped partway), a single episode, and 320 px at 200 % text.

### Catch-up and solo viewing

Boards `HF-Seance` (frame 4) and `HF-Rattrapage`. Rules: [notes](notes.md#haikyu-steps-s5-and-s6-the-gap-stays-solo-catch-up).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | S5: session for episode 10 saved with Phil present; room resumes at 11 | [catch-up-1.png](screens/catch-up-1.png) | #48 |
| 2 | S5: Phil still has 6–9 to catch up | [catch-up-2.png](screens/catch-up-2.png) | #52, #24 |
| 3 | S6: Phil records 6 and 7 as watched alone | [catch-up-3.png](screens/catch-up-3.png) | #49 |
| 4 | S6: reminder becomes 8–9; the room session list is unchanged | [catch-up-4.png](screens/catch-up-4.png) | #52, #49, #48 |

The reference scenario as five wireframe steps: [scenario](screens/wf-scenario.png).

### History, rewatch and ratings

Board `HF-Historique`. Rules: [notes](notes.md#history-rewatch-and-ratings).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | The rating of an earlier solo viewing, beside the room viewing with its gap. The list itself is now frame 6 | [history-1.png](screens/history-1.png) | #55 |
| 2 | Rate one viewing | [history-2.png](screens/history-2.png) | #55 |
| 3 | Room ratings: average with its number of voters | [history-3.png](screens/history-3.png) | #56, #57 |
| 4 | « Recommencer »: the page of the title, alone before the end, and the warning in a room. Replaces the frame of the board | [history-4.png](screens/history-4.png) | #53 |
| 5 | « À revoir » pin on a title, and its list in « Ma liste ». Replaces the frame of the board | [history-5.png](screens/history-5.png) | #25 |
| 6 | « Mes visionnages », and the page of the title during a second viewing | [history-6.png](screens/history-6.png) | #53 |

Wireframe: [P7](screens/wf-p7-history.png).

### Members and archives

Board `HF-Membres`. Rules: [notes](notes.md#members-and-archives).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Members, creator view: remove a member, invitation link | [members-1.png](screens/members-1.png) | #58, #16 |
| 2 | Archive request pending, in the room | [members-2.png](screens/members-2.png) | #60 |
| 3 | Another member accepts or declines; both buttons weigh the same | [members-3.png](screens/members-3.png) | #60 |
| 4 | Read-only archive | [members-4.png](screens/members-4.png) | #61 |
| 5 | Leave the room: what is kept, lost, and kept by the room | [members-5.png](screens/members-5.png) | #59 |

These frames draw assumptions while #67 is open; #63, #64 and #66 are decided (see [notes.md](notes.md)). Wireframe: [P8](screens/wf-p8-members.png).

### Appearance

Boards `HF-Apparence` and `HF-Modes`. Rules: [selector](notes.md#appearance-selector), [seven modes](notes.md#reference-screen-in-the-seven-modes), values in [tokens.md](tokens.md).

| Frame | Shows | Image | Issues |
|---|---|---|---|
| 1 | Selector: radio list of the seven modes, with a live preview | [appearance-1.png](screens/appearance-1.png) | #5 |
| 2 | A room after choosing Cacao | [appearance-2.png](screens/appearance-2.png) | #5 |

The same Home in the seven modes: [1](screens/modes-1.png), [2](screens/modes-2.png), [3](screens/modes-3.png), [4](screens/modes-4.png), [5](screens/modes-5.png), [6](screens/modes-6.png), [7](screens/modes-7.png) (#5). No issue carries the selector interaction: see [gaps](#gaps-and-contradictions-for-philippe).

### Components and states

Board `HF-Composants`, twelve families, each with anatomy, states, rules and FR · EN labels: [notes](notes.md#components).

Button [1](screens/components-1.png) · icon button, handle, menu [2](screens/components-2.png) · avatar and stack [3](screens/components-3.png) · resume markers [4](screens/components-4.png) · episode grid [5](screens/components-5.png) · title row [6](screens/components-6.png) · poster tile and hero [7](screens/components-7.png) · field [8](screens/components-8.png) · chip and tag [9](screens/components-9.png) · card and states [10](screens/components-10.png) · choice rows [11](screens/components-11.png) · navigation [12](screens/components-12.png).

Issues: #6 (shared components and states), #5 (tokens), #8 (FR and EN labels, listed at the end of each board's notes), #10 (targets, focus, names for assistive tech), #11 (screens built on fixtures are checked against these frames).

## States

| State | Where it is drawn |
|---|---|
| Empty | First launch ([home-2](screens/home-2.png)); empty card ([components-10](screens/components-10.png)) |
| Loading | Poster and text skeletons ([components-7](screens/components-7.png), [components-10](screens/components-10.png)); session saving ([session-states-2](screens/session-states-2.png)) |
| Error and its action (retry only where it helps: [rule](notes.md#10-carte-et-états--card-and-states)) | Session not saved, then saved once ([session-states-3](screens/session-states-3.png), [session-states-4](screens/session-states-4.png)); error card with retry ([components-10](screens/components-10.png)) |
| Offline | Wireframe only ([P1](screens/wf-p1-home.png)). The app cannot know that the device is offline: it says that Tied cannot be reached (#76). The session draft kept on the device is drawn ([session-states-3](screens/session-states-3.png)) |
| Unknown availability | [countries-3](screens/countries-3.png), [countries-4](screens/countries-4.png), [countries-5](screens/countries-5.png); dashed chip ([components-9](screens/components-9.png)) |
| Confirmed unavailable | [countries-4](screens/countries-4.png), never merged with unknown |
| Expired or revoked invitation | [invitation-4](screens/invitation-4.png) |
| Read-only archive | [members-4](screens/members-4.png) |
| Permission denied | Not drawn as a screen. The closest pattern is [invitation-4](screens/invitation-4.png); the screen and wording for a removed member are to design |

### Still wireframe only

- Film finished or stopped partway; single episode ([P6](screens/wf-p6-session.png)).
- 320 px at 200 % text ([P6](screens/wf-p6-session.png), [adaptation](screens/wf-adaptation.png)).
- A session corrected by someone else meanwhile ([P6](screens/wf-p6-session.png)).
- Invitation opened by someone who is already a member ([P2](screens/wf-p2-invitation.png)).
- Offline Home ([P1](screens/wf-p1-home.png)).
- Playlist: empty, single title, withdrawn title, start next, dropped by the room, failed reorder ([P5](screens/wf-p5-playlist.png)).

### Not drawn

- Confirmation dialogs for "Remove a member" and "Delete session".
- Notification list and unread indicator (#62).
- Wording of a catch-up reminder for a non-contiguous gap (for example 7 and 9).
- The three members' individual progress one by one at step S1.

## Acceptance scenario #1 traced to screens

| Step | Board · frame | Image | State |
|---|---|---|---|
| S1 — three members have watched 1–5 | `HF-Seance` · 1 (1–5 seen); `HF-Seance` · 3 (session line "Ép. 1–5 · Lina, Noah, Phil") | [session-1](screens/session-1.png), [session-3](screens/session-3.png) | Drawn for the room. The three individual progress views are not drawn one by one |
| S2 — two members confirm 6–9 | `HF-Seance` · 1 to 3 | [session-1](screens/session-1.png), [session-2](screens/session-2.png), [session-3](screens/session-3.png) | Drawn |
| S3 — the room resumes at 10 | `HF-Seance` · 3 and 4; `HF-Accueil` · 1 | [session-3](screens/session-3.png), [session-4](screens/session-4.png), [home-1](screens/home-1.png) | Drawn |
| S4 — the absent member has *Catch up* 6–9, not a *Rewatch reminder* | `HF-Seance` · 4; `HF-Accueil` · 1. The « À revoir » pin, on a title, is a different object: `HF-Historique` · 5 | [session-4](screens/session-4.png), [home-1](screens/home-1.png), [history-5](screens/history-5.png) | Drawn |
| S5 — the absent member attends 10; the gap 6–9 is preserved | `HF-Rattrapage` · 1 and 2 | [catch-up-1](screens/catch-up-1.png), [catch-up-2](screens/catch-up-2.png) | Drawn |
| S6 — 6 and 7 watched solo; the reminder becomes 8–9; room history unchanged | `HF-Rattrapage` · 3 and 4 | [catch-up-3](screens/catch-up-3.png), [catch-up-4](screens/catch-up-4.png) | Drawn |
| S7 — an earlier complete viewing and its rating stay accessible | `HF-Historique` · 1 and 6 | [history-1](screens/history-1.png), [history-6](screens/history-6.png) | Drawn |

Issues: #1 (scenario), #80 (integration test), with #46, #48, #49, #52, #24, #25, #53 and #55 for the steps.

### Prototype

Board `Proto-Haikyu`: two phones sharing one state, Lina's and Phil's. It is opened with Play on the canvas. **Status: to verify at acceptance.** The design session has not run the current build in Play mode.

It demonstrates:

- Lina confirms Haikyu!! 6–9 in two taps, unchecks Phil and reads the consequence for him before confirming.
- One confirmation moves the room marker from 6 to 10 on both phones while Phil keeps the gap: "Reprise · épisode 10" and "Pour toi · 6 à 9 à rattraper" together.
- The other outcome: with Phil checked, both phones read episode 10.

It does not demonstrate, to verify in the integrated app:

- Atomic save of the session, attendee progress and room marker (#46); retry without a duplicate (#50); the update reaching the absent member's device (#48, #73).
- Partial catch-up (#52, #49): the prototype's "Rattraper" marks 6–9 in one tap, a shortcut. Steps S5 and S6 are static frames, not in the prototype.
- Keyboard order, screen-reader announcements, 200 % text (#10, #83); real posters and catalogue data (#29, #11); the appearance mode kept across a relaunch.
- Only the scenario's taps are wired. Nothing is saved or sent.

## Simulated data

People (Phil, Lina, Noah), rooms (« Les Corbeaux », « Nous deux »), services A, B and C, offers, dates, ratings and averages are invented. Titles and episode counts are illustrative, not catalogue data. Posters are flat colour tiles. In high fidelity Haikyu!! is "proposed by Lina" and the queue is Frieren, Kaguya-sama, Mob Psycho 100; wireframes P5 and P8 still say Noah.

## Gaps and contradictions for Philippe

Contradictions with a written contract or issue:

1. **#5 says "light and dark modes".** The validated decision is seven dark modes. Its scope and criteria should read "the seven modes".
2. **Country wording.** [product.md](../product.md) lists "the member's real country" among the four independent values. The profile screen calls it "Pays de visionnage · Viewing country" and states that it is neither nationality nor language. One of the two wordings should be aligned.

Gaps, with no issue or no screen:

3. **No issue carries the appearance selector.** #15 is the closest. Where the mode is stored (device, or a profile field in #72) is undecided; this is a need to raise with the #72 contract owner.
4. **#62 in-app notifications.** The archive request is drawn as a banner inside the room ([members-2](screens/members-2.png), [members-3](screens/members-3.png)). The notification list and the unread indicator are not drawn.
5. **#41 concurrent reorders** has no screen; a rule only (see [Room and playlist](#room-and-playlist)).
6. **Posters.** Direction B relies on posters. No issue mentions posters or images; #29 and #32 are the nearest.

Raised by the accessibility and FR/EN review of this hand-off (read-only, on the text of these files):

7. **Decided on 2027-01-01: the action is "Recommencer · Start again"** (#53), and the pin stays "À revoir · To rewatch". [product.md](../product.md) still names the new viewing "Rewatch" in both languages; its owner aligns it in the code slice.
8. **Core strings have no English counterpart yet**: "Reprise · épisode 10", "Pour toi · 6 à 9 à rattraper", "Tu es à jour", ranges ("6 à 9"), lists ("4 et 7") and counts ("2 sur 3"). They belong to #8, with a range format per interface language.
9. **Outlines that carry a state** (episode cells, dashed chips and cards, selected row) use the `outline` role, which may not reach 3:1 against the background. To measure in the app (#5, #10); if it fails, those outlines take `onSurfaceMuted`.
10. **Dashed outline is used for several meanings**: unknown offer, absent member, missed episode, proposals after a frozen sequence. Each needs its text equivalent (#6, #10).
11. Smaller label differences between boards (article in "Leave room" and "Join the room", "Créateur du salon" in the masculine, "Dégeler" for a frozen sequence) are left to the FR/EN pass (#8, #82).

Assumptions drawn, to confirm:

12. **Members and archives** draws assumptions for #67, and its frames are redrawn if decided otherwise. #63, #64, #65 (who may unfreeze) and #66 are decided.
13. **"Vérifié pour 1 membre sur 3"** on the international room view counts only members whose languages are known; the wireframe counted 2. The counting rule needs a product answer (#35).
14. Default attendees follow the previous session (#47). Any attendee of a session, and the room creator, may correct it (#51). The first answer to an archive request decides (#60). Episodes confirmed before someone joined are not theirs to catch up (#52). The viewing country is visible to room members by default (#15).

## Issue index

Section and frames for each mapped issue. The design-reference comment on each issue links here.

| Issue | Section | Frames |
|---|---|---|
| #1 | [Acceptance scenario #1 traced to screens](#acceptance-scenario-1-traced-to-screens) | trace table |
| #4 | [Navigation and shell](#navigation-and-shell) | wf-navigation-map, wf-adaptation, home-1, home-3, room-6 |
| #5 | [Appearance](#appearance), [tokens.md](tokens.md) | appearance-1, appearance-2, modes-1 to modes-7 |
| #6 | [Components and states](#components-and-states), [States](#states) | components-1 to components-12 |
| #8 | [Components and states](#components-and-states) | FR · EN labels at the end of each board's notes |
| #9 | [Navigation and shell](#navigation-and-shell), [Accounts and invitation](#accounts-and-invitation) | wf-navigation-map, invitation-1 |
| #10 | [Components and states](#components-and-states), [Navigation and shell](#navigation-and-shell) | components-1 to components-12, room-3, wf-adaptation |
| #11 | [Simulated data](#simulated-data) | all frames |
| #14 | [Accounts and invitation](#accounts-and-invitation) | invitation-2 |
| #15 | [Countries and languages](#countries-and-languages) | countries-1 |
| #16 | [Accounts and invitation](#accounts-and-invitation) | wf-p2-invitation, members-1, home-2 |
| #17 | [Accounts and invitation](#accounts-and-invitation) | invitation-1 to invitation-3 |
| #18 | [Accounts and invitation](#accounts-and-invitation) | invitation-4, wf-p2-invitation |
| #19 | [Room and playlist](#room-and-playlist) | room-1, invitation-3 |
| #21 | [Home and library](#home-and-library) | wf-p1-home |
| #22 | [Home and library](#home-and-library) | home-1 to home-3 |
| #23 | [Home and library](#home-and-library) | home-1, wf-p1-home |
| #24 | [Catch-up and solo viewing](#catch-up-and-solo-viewing) | session-4, home-1, catch-up-2, catch-up-4 |
| #25 | [History, rewatch and ratings](#history-rewatch-and-ratings) | history-5, wf-p1-home |
| #26 | [Home and library](#home-and-library) | wf-p1-home |
| #27 | [Discovery and title page](#discovery-and-title-page) | title-4 |
| #33 | [Discovery and title page](#discovery-and-title-page) | title-1 |
| #34 | [Discovery and title page](#discovery-and-title-page) | title-2, title-3 |
| #35 | [Countries and languages](#countries-and-languages) | countries-2 to countries-5 |
| #36 | [Countries and languages](#countries-and-languages) | countries-4 |
| #38 | [Room and playlist](#room-and-playlist), [Discovery and title page](#discovery-and-title-page) | room-1, title-4 |
| #39 | [Room and playlist](#room-and-playlist) | room-2, room-3, room-6 |
| #40 | [Room and playlist](#room-and-playlist) | room-1, room-6 |
| #42 | [Room and playlist](#room-and-playlist) | room-4 |
| #43 | [Room and playlist](#room-and-playlist) | room-4 (shared preview pattern) |
| #44 | [Room and playlist](#room-and-playlist) | room-5 |
| #46 | [Session confirmation](#session-confirmation) | session-3, session-states-2 |
| #47 | [Session confirmation](#session-confirmation) | session-1, session-2, session-states-1, wf-p6-session |
| #48 | [Session confirmation](#session-confirmation), [Catch-up and solo viewing](#catch-up-and-solo-viewing) | session-3, catch-up-1, catch-up-4 |
| #49 | [Catch-up and solo viewing](#catch-up-and-solo-viewing) | catch-up-3, catch-up-4 |
| #50 | [Session confirmation](#session-confirmation) | session-states-3, session-states-4 |
| #51 | [Session confirmation](#session-confirmation) | session-states-5 |
| #52 | [Catch-up and solo viewing](#catch-up-and-solo-viewing) | session-4, catch-up-2, catch-up-4 |
| #53 | [History, rewatch and ratings](#history-rewatch-and-ratings) | history-4, history-6 |
| #55 | [History, rewatch and ratings](#history-rewatch-and-ratings) | history-1, history-2 |
| #56 | [History, rewatch and ratings](#history-rewatch-and-ratings) | history-3 |
| #57 | [History, rewatch and ratings](#history-rewatch-and-ratings) | history-3 |
| #58 | [Members and archives](#members-and-archives) | members-1 |
| #59 | [Members and archives](#members-and-archives) | members-5 |
| #60 | [Members and archives](#members-and-archives) | members-2, members-3 |
| #61 | [Members and archives](#members-and-archives) | members-4 |
| #76 | [Session confirmation](#session-confirmation) | session-states-3, session-states-4, components-10 |
| #80 | [Acceptance scenario #1 traced to screens](#acceptance-scenario-1-traced-to-screens) | trace table |

Without a design reference: #41 (no screen) and #62 (gap).
