# Design notes for implementation

Text copy of the "Notes for implementation" written on each high-fidelity board of the design canvas, so that the rules are readable without access to the canvas. Journeys, issue mapping and open points are in [handoff.md](handoff.md); colour values are in [tokens.md](tokens.md).

- Frame captions are quoted as they appear on the boards, in French. Notes are in English.
- Every screen is drawn in Noir et blanc, the first-launch mode, unless the frame says otherwise.
- People, rooms, services, offers, dates and ratings are simulated. See "Simulated data" in the hand-off.
- Issue numbers in the notes are the ones the design session mapped; the issue text remains the reference for scope.
- In English labels, "session" is the short form of "Watch session" ([product.md](../product.md)) and is used where the room context is on screen. A sign-in session is called "sign-in".
- French strings in the app take a narrow no-break space before ? ! : ; and inside « », and the typographic apostrophe; the strings quoted here use plain spaces and straight apostrophes. Uppercase titles are applied at render time with the locale, accents kept; stored strings and accessibility labels stay in sentence case.
- Sizes are logical pixels. Screen-reader phrases quoted in the notes describe what is heard; selected state and position come from semantics, not from the label text.

## Home, first launch, desktop

Canvas board `HF-Accueil` — « L2 · Accueil, premier lancement, bureau ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Accueil · 390 · vue de Phil, absent du 6 à 9 | [home-1.png](screens/home-1.png) |
| 2 | Premier lancement · 390 · vrai champ de recherche | [home-2.png](screens/home-2.png) |
| 3 | Accueil · 1280 · la playlist du salon reste visible à droite | [home-3.png](screens/home-3.png) |

1. **Same data in the three frames.** Room marker "Reprise · épisode 10" and personal marker "Pour toi · 6 à 9 à rattraper" are two facts shown together: Phil can watch 10 with the room and still be missing 6–9.
2. **1280.** Labelled rail replaces the bottom bar; the right pane holds the playlist of the hero's room, so the next title is visible while the current one stays on screen. Below 840 the pane disappears and the playlist lives in the room screen.
3. **First launch.** The field is a real search input, not auto-focused. Typing opens Discover with the query kept. Replaced by frame 1 as soon as one session exists.
4. **Posters.** Flat tiles stand in for posters. A missing poster shows initials on a neutral tile (last playlist row), and a long title wraps to two lines.

## Invitation

Canvas board `HF-Invitation` — « L2 · Invitation ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Ouverture du lien · web, non connecté · vue de Noah | [invitation-1.png](screens/invitation-1.png) |
| 2 | Connexion · seulement si nécessaire | [invitation-2.png](screens/invitation-2.png) |
| 3 | Arrivée dans le salon · vue de Noah | [invitation-3.png](screens/invitation-3.png) |
| 4 | Lien expiré ou révoqué · un seul message | [invitation-4.png](screens/invitation-4.png) |

1. **This scene happens earlier than the Haikyu!! scenario:** the room has two members and resumes at episode 1. Same people and room.
2. **Frame 1 is public.** It shows only the room name, the inviter's display name, member names and the current title. No history, no ratings. Join continues on the web; the app is offered, never forced.
3. **The invitation stays on screen through sign-in** (frame 2 banner) and must survive email confirmation and a change of device. To verify in the integrated app.
4. **Sign-in is an e-mail code (#13, #14), and frame 2 is replaced** by the page described in [Sign-in and logo](#sign-in-and-logo). Its two buttons were placeholders. The invitation banner of frame 2 is not built yet (#17).
5. **Landing is the room**, not Home and not a tutorial. The welcome card leaves on first interaction.
6. **Assumption to confirm.** Episodes confirmed before someone joined are not "to catch up" for them; they may declare their own progress.
7. **Expired and revoked share one message** and show no room name, so an outsider learns nothing about the room.
8. **Already a member** (link opens the room directly, room list one level up) is still wireframe only: P2, frame 4.
9. **Maps to:** #16 create a room and link, #17 accept in browser or app and return after sign-in, #18 edge cases, #14 sign-in and persistent session, #9 deep links, #19 several rooms.
10. **FR · EN.** Phil t'invite dans « … » · Phil invites you to "…" — Rejoindre le salon · Join the room — Ouvrir dans l'app · Open in the app — Ce n'est pas pour moi · Not for me — Recevoir un code · Get a code — Ce lien n'est plus valable · This link is no longer valid.

## Sign-in and logo

No board: designed in the app for #14 and approved by Philippe on 2026-12-21. The code is the reference.

1. **The knot is Tied's logo:** two ribbons, one from the left and one from the top, tied together (`lib/components/tied_knot.dart`). It uses palette roles only, so it exists in the seven modes: accent for the ground, `onAccent` and `onSurface` for the ribbons. In Noir et blanc the second ribbon takes `onSurfaceMuted`, because the accent is white. App icon, favicon and launch screen are not made yet.
2. **A bare page.** The knot and the form, nothing else: beside each other with room for two panes, the knot above the form otherwise. No example, no promise, no provider button.
3. **The knot ties itself once** when the page opens (under 5 s), then answers what happens: a light runs along the ribbons during a request, a recoil on a refused code, a lock on success. The form can be used from the first frame. At rest nothing moves.
4. **Less motion:** read both `disableAnimations` and `reduceMotion`, because iOS sets only the second. The page is then finished at once.
5. **Motion never carries a state alone:** the button says it in words ("Vérification…"), and the error is written.

## Discovery and title page (86)

Canvas board `HF-Fiche` — « L2 · Découverte et fiche 86 ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Recherche · titre alternatif · vue de Phil | [title-1.png](screens/title-1.png) |
| 2 | Fiche 86 · haut de page | [title-2.png](screens/title-2.png) |
| 3 | Fiche 86 · structure de l'œuvre | [title-3.png](screens/title-3.png) |
| 4 | Proposer au salon · feuille | [title-4.png](screens/title-4.png) |

1. **Scenario.** Phil finished 86 alone in 2023 (8/10) and proposes it to « Nous deux ». That is why Home shows 86 as "Proposé" in that room.
2. **Two gestures stay distinct:** "Dans ma liste · In my list" is for me, "Proposer au salon · Propose to a room" is for us. The primary slot goes to Propose when the title is already in my list, to Add otherwise.
3. **Search** matches main, alternative and native titles, and says which alias matched. Format, year and size come first so a series is not mistaken for its specials or a film.
4. **"Aucun · None" and "Non renseigné · Unknown" are different answers** and are worded differently. The same rule applies to availability in P4.
5. **Specials, films and sequels** sit outside the numbered episodes and do not move progress.
6. **Assumption to confirm.** The proposer's earlier solo rating is hidden from the room until the room's own viewing is finished; only "already seen" is shown.
7. **Simulated.** Every catalogue fact here (counts, years, aliases, synopsis, "Eighty-Sixers") is mock data until the source is chosen (#29, #31). Posters are flat tiles.
8. **Still wireframe only:** no result, loading and search error (P3, frame 5); the "Où regarder · Where to watch" tab (P4).
9. **Maps to:** #33 search with alternative titles, #34 title detail and structure, #38 propose with its author, #27 propose an already-completed title, #21 my list.

## Countries and languages

Canvas board `HF-Pays` — « L2 · Pays et langues ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Quatre réglages distincts · profil · vue de Phil | [countries-1.png](screens/countries-1.png) |
| 2 | Offre connue · 86, au Canada | [countries-2.png](screens/countries-2.png) |
| 3 | Langues non renseignées · Frieren, au Canada | [countries-3.png](screens/countries-3.png) |
| 4 | Aucune offre, ou pays non couvert · deux réponses différentes | [countries-4.png](screens/countries-4.png) |
| 5 | Salon international · une ligne par membre | [countries-5.png](screens/countries-5.png) |

1. **Four independent values** (#15): interface language, viewing country, audio, subtitles. Changing one never changes another. Appearance sits beside interface language on the profile screen. Its title is the person's display name ("Phil"), not "Moi · Me"; the avatar opens it.
2. **Three states that must never be merged:** known offer (filled tag), unknown (dashed chip, muted text), confirmed unavailable (outlined card with a date). "No information for this country" is a fourth, separate answer about coverage. The difference is carried by shape and wording, not colour, so it holds in all seven modes.
3. **The verb follows the state:** "Ouvrir · Open" for a known offer, "Vérifier sur · Check on" when languages are unknown.
4. **Each country stands alone.** No regions. Looking at another country is a temporary view and does not change the setting.
5. **Room view.** One row per member with their own viewing country; no "available for the room" badge unless every row is known. The count here reads "1 sur 3": only Phil's row has verified languages. The wireframe said "2 sur 3" and counted Lina, whose languages are unknown; which of the two counts is the rule needs a product answer.
6. **Assumption to confirm.** Viewing country is shared with room members by default and can be turned off.
7. **Simulated.** Services A, B, C, dates and offers are fictitious; real coverage depends on #29, #30 and #36.
8. **Maps to:** #15 profile values, #35 regional offers and languages with unknown vs confirmed unavailable, #36 coverage per country, #6 "unknown" state.
9. **FR · EN.** Pays de visionnage · Viewing country — Offre connue · Known offer — Non renseigné · Unknown — Aucune offre au Sénégal · No offer in Senegal — Pas d'information pour ce pays · No information for this country — À vérifier · To check.

## Room and playlist

Canvas board `HF-Salon` — « L2 · Salon et playlist ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Salon · 390 · la playlist s'organise sur place | [room-1.png](screens/room-1.png) |
| 2 | Glisser · Kaguya-sama passe en premier | [room-2.png](screens/room-2.png) |
| 3 | Sans glisser · toucher la poignée ouvre un menu | [room-3.png](screens/room-3.png) |
| 4 | Alterner · aperçu avant d'appliquer | [room-4.png](screens/room-4.png) |
| 5 | Séquence figée · les ajouts vont à la suite | [room-5.png](screens/room-5.png) |
| 6 | Salon · 1280 · l'œuvre en cours reste à gauche pendant qu'on organise | [room-6.png](screens/room-6.png) |

**Notes for implementation · phone**

1. **Every row** carries position as a number, title, proposer by name and avatar. Order never depends on layout or colour.
2. **No separate Organise mode.** The list is always orderable in place: a drag handle at the end of each row, and three icon buttons in the section header (alternate, shuffle, freeze). Revised after Philippe's review: the earlier four-button panel under each row is gone.
3. **Drag (frame 2).** Press the handle and drag; the row lifts, the others dim, a bar shows the landing place, and the status line says the position. Applied on release, with Undo in a snackbar.
4. **Without dragging (frame 3).** Tapping the handle instead of dragging opens a four-item menu: Monter · Move up, Descendre · Move down, En premier · Move to top, En dernier · Move to bottom. With a keyboard, Enter on the handle opens the same menu, and Space picks the title up, as on desktop (note 3 below). Screen readers get the same four as custom actions. This is the accessible path required by #39 and it costs no space on screen.
5. **Icon buttons are 44 px with an accessible name and a tooltip** ("Alterner", "Mélanger", "Figer"). The lock is a toggle: filled in the accent when the sequence is frozen. From 840 px the same buttons show icon and label (frame 6).
6. **Alternate and Shuffle** never act at once: a before/after preview, then Apply. Rows that change say how ("Monte d'un rang").
7. **Frozen rows** swap the handle for a lock, named "Figé · Frozen" for assistive tech, and keep a solid outline. New proposals land under "À la suite · After the sequence", shown with a dashed outline.
8. **Decided (#65, 2026-12-28): variant A.** Any member may unfreeze, and the others see who did. While the sequence is frozen, only the person who proposed a title and the person who runs the room may remove it; the title in progress cannot be removed.
9. **States still in wireframe only:** empty playlist, single title, withdrawn title, start next, dropped by the room, failed reorder (P5, States column).
10. **Maps to:** #38 propose, #39 manual order with accessible move controls, #40 current title, #41 concurrent reorders, #42 alternate, #43 shuffle, #44 freeze.
11. **FR · EN.** À suivre · Up next — Déplacer · Move — Monter · Move up — Descendre · Move down — En premier · Move to top — En dernier · Move to bottom — Alterner · Alternate — Mélanger · Shuffle — Figer · Freeze — Dégeler · Unfreeze — À la suite · After the sequence.

**Notes for implementation · desktop**

1. **Left pane is fixed.** The title now watching, both markers and the session actions stay visible while the playlist is handled on the right. This is the phone's frame 1 split in two, not a different screen.
2. **Columns are states of one ordered list:** Séquence · Sequence, À la suite · After the sequence, Vus et abandonnés · Watched and dropped. Cards move within and between the first two.
3. **Keyboard.** Tab to a card. Space picks it up, arrows move it, Space or Enter drops it, Escape cancels. Enter on a card that is not picked up opens the move menu. Arrow keys never move a card that has not been picked up. The picked card shows the focus ring in the accent and a line of text; each step is announced.
4. **Same menu as on phone.** Every card also offers "Déplacer vers…" with the four actions plus "move to column".
5. **Widths.** 840–1199: the Done column collapses into a link under the board. Under 840: the phone list of frame 1.
6. **Simulated.** Titles, proposers, dates, the room average "8,0 · 2 sur 3" and the missing poster are invented.

## Session confirmation (Haikyu!!)

Canvas board `HF-Seance` — « L2 · Confirmation de séance Haikyu!! ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Jusqu'où ? · vue de Lina | [session-1.png](screens/session-1.png) |
| 2 | Qui était là ? · vue de Lina | [session-2.png](screens/session-2.png) |
| 3 | Séance enregistrée · vue de Lina | [session-3.png](screens/session-3.png) |
| 4 | Même salon · vue de Phil, l'absent | [session-4.png](screens/session-4.png) |

1. **Same people, room and episodes in the four frames.** Lina confirms 6–9 for Lina and Noah (frames 1–3); Phil opens the same room (frame 4).
2. **Two taps, not eight forms.** Tapping 9 selects 6–9 because the range starts at the room marker. Steppers behind "Ajuster · Adjust" are the non-drag path. Cells are 48 px toggle buttons; arrow keys move in the grid.
3. **Four cell states without relying on colour.** Seen: filled surface with a check. Selected or room marker: filled accent. Seen by the room but not by me: dashed outline. Not seen: plain outline. In Noir et blanc these stay distinct by fill and outline alone.
4. **Why "I watched 10" and "I am missing 8" are both true.** The room marker is the next episode after the highest one confirmed in a room session. Phil's progress is the set of episodes he recorded. The first moves with the group; the second only with him.
5. **Unchecking a member** states the consequence for that person in place, before confirmation.
6. **To verify in the integrated app.** Atomic save of session, attendee progress and room marker (#46); retry without duplicate (#50); saving, error, retry and correction states are on the board "L2 · Séance : enregistrement, erreur, correction".
7. **FR · EN.** Jusqu'où êtes-vous allés ? · How far did you get? — Qui était là ? · Who was there? — Confirmer la séance · Confirm session — Séance enregistrée · Session saved — À rattraper · Catch up — Reprise · Resume.

## Session: saving, error, correction

Canvas board `HF-SeanceEtats` — « L2 · Séance : enregistrement, erreur, correction ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Ajuster la plage · sans glisser · vue de Lina | [session-states-1.png](screens/session-states-1.png) |
| 2 | Enregistrement en cours · l'écran reste en place | [session-states-2.png](screens/session-states-2.png) |
| 3 | Pas encore enregistrée · connexion coupée | [session-states-3.png](screens/session-states-3.png) |
| 4 | Nouvel essai réussi · une seule ligne ajoutée | [session-states-4.png](screens/session-states-4.png) |
| 5 | Correction · 6 à 8 au lieu de 6 à 9 | [session-states-5.png](screens/session-states-5.png) |

1. **Continues the session board.** Same scene: Lina confirms Haikyu!! 6–9 for Lina and Noah in « Les Corbeaux ». Frame 2 follows "Confirmer la séance".
2. **Adjust (frame 1)** is the path with no drag and no grid: two steppers, 48 px round buttons, each change read aloud. "Un seul épisode · Single episode" records one episode and never moves the room marker backwards.
3. **Saving (frame 2).** No full-screen spinner. Inputs lock, the summary stays readable, the button carries the progress, and leaving is disabled until the request settles. After 8 seconds without an answer, go to frame 3.
4. **Error (frame 3)** names the state of the data, "not saved yet", not the technical cause. The draft survives closing the app; Home then shows "Séance à envoyer · Session to send" on the room (not drawn).
5. **Retry without a duplicate (#50).** The draft carries a client-generated key; retry sends the same key and the server answers with the existing session if the first write had succeeded. "Une seule fois · once" appears only after a retry, with the session list so the person sees one new row. To verify in the integrated app.
6. **Correction (frame 5)** edits the one session and never creates a second. Old and new values sit side by side; the removed episode returns to the plain-outline "not seen" state. Saving recomputes the room marker and each attendee's progress (#46). Delete asks for confirmation and says what moves back; that dialog is not drawn.
7. **Assumption to confirm.** Any attendee of a session, and the room creator, can correct it; the row keeps "corrigée par Lina".
8. **Still wireframe only:** film finished or stopped partway, 320 px at 200 % text, and the conflict where someone else corrected the session meanwhile (P6, frames 7, 9, 10).
9. **FR · EN.** Ajuster · Adjust — Du · From — Au · To — Valider la plage · Apply range — Enregistrement… · Saving… — Pas encore enregistrée · Not saved yet — Réessayer · Try again — Modifier la sélection · Change selection — Séance enregistrée, une seule fois · Session saved, once — Corriger la séance · Correct session — Enregistrer la correction · Save correction — Supprimer la séance · Delete session.

## Haikyu!! steps S5 and S6: the gap stays, solo catch-up

Canvas board `HF-Rattrapage` — « L2 · Haikyu!! S5 et S6 : l'écart reste, rattrapage en solo ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | S5 · Séance du 10 enregistrée · vue de Lina | [catch-up-1.png](screens/catch-up-1.png) |
| 2 | S5 · L'écart reste · vue de Phil | [catch-up-2.png](screens/catch-up-2.png) |
| 3 | S6 · Rattraper en solo · vue de Phil | [catch-up-3.png](screens/catch-up-3.png) |
| 4 | S6 · Il reste 8 à 9 · vue de Phil | [catch-up-4.png](screens/catch-up-4.png) |

1. **These four frames continue the session board.** Same room, people and title. Before frame 1: the room resumed at 10 and Phil had 6–9 to catch up.
2. **S5, frames 1 and 2.** Phil attends the session for episode 10. The room marker moves to 11 and episode 10 is seen by Phil. His reminder still reads 6–9: attending a later session does not close an earlier gap.
3. **S6, frames 3 and 4.** Phil records episodes 6 and 7 as watched alone. His reminder becomes 8–9. The room session list is identical before and after (compare frames 1 and 4), and the room marker stays at 11.
4. **A solo viewing is the person's own fact.** It is listed under "De ton côté · On your side", never among the room sessions, and no other member is asked to confirm it (#49).
5. **The solo sheet reuses the episode grid** of the session confirmation, without the attendee step. Episodes the room saw and Phil did not are dashed; tapping them selects them. The summary states what will remain.
6. **The reminder is a derived range, not a counter.** It lists the episodes confirmed in room sessions that the member has not recorded. With 6 and 8 watched it would read "7 et 9"; wording for non-contiguous gaps is still to write.
7. **To verify in the integrated app.** The room history is unchanged after a solo viewing; the reminder is recomputed from data (#49, #52); the same result on a second device.
8. **FR · EN.** Qu'as-tu rattrapé ? · What did you catch up on? — Pour toi seulement · Only for you — Enregistrer pour moi · Save for me — En solo · Solo — De ton côté · On your side — Rien ne change pour le salon · Nothing changes for the room.

## History, rewatch and ratings

Canvas board `HF-Historique` — « L2 · Historique, rewatch et notes ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Mes visionnages · Haikyu!! · vue de Phil. For the ratings only: the list is now frame 6 | [history-1.png](screens/history-1.png) |
| 2 | Noter un visionnage · 86, plus tard, après l'avoir revu à deux | [history-2.png](screens/history-2.png) |
| 3 | Notes du salon · moyenne avec son nombre de votants | [history-3.png](screens/history-3.png) |
| 4 | Recommencer · la fiche, seul avant la fin, en salon. Replaces the frame of the board (rule 10) | [history-4.png](screens/history-4.png) |
| 5 | Épingle « À revoir » · la page du titre et la liste. Replaces the frame of the board (rule 7) | [history-5.png](screens/history-5.png) |
| 6 | Mes visionnages · la liste, puis la fiche pendant un second visionnage (rule 10) | [history-6.png](screens/history-6.png) |

1. **Frame 1 closes the Haikyu!! scenario:** Phil's complete 2021 solo viewing and its 9/10 stay untouched beside his room viewing, which shows 10 seen and 6–9 still missing. Two viewings of one title, each with its own coverage and rating (#53, #55).
2. **Frames 2 and 3 happen later than the title page board:** there 86 is only proposed to « Nous deux »; here the two have finished it.
3. **Rating.** Ten labelled 48 px buttons in a radio group, no star dragging. Always skippable, editable later. The header names the viewing being rated.
4. **Room average** is never shown without its voter count, and says "x sur y" when someone has not voted. With one voter the label is "1 vote", not an average. Solo ratings are not mixed in (#56).
5. **The comparison line** is descriptive only: it never says "better" and computes no trend (#57).
6. **Decimal mark** follows the interface language: 8,5 in French, 8.5 in English.
7. **Starting a title again** creates a new viewing with empty coverage and no rating (rule 10). **"À revoir"** is a private pin on a title, never on an episode, and creates no viewing (#25). Frame 5 of the board is replaced by the "épingler un titre « À revoir »" row of the canvas (Philippe, 2026-12-31):
   - **Pinned on the page of the title only**: a bookmark hanging at the top right, with its name, empty or filled. Any title can be pinned, in "Ma liste" or not.
   - **Its own tab in "Ma liste"**, a ribbon with the bookmark and the count, under the five statuses: it is not a sixth one, and the shape keeps it apart from "À voir".
   - **A row** is the poster, the title and "Retirer", then "Annuler". By name, with no date, progress or status.
   - Pins that cannot be read leave the rest of the list usable. With pins and no title in the list, the page opens on "À revoir".
8. **Open decision.** Whether a departed member's rating still counts in the room average: #67.
9. **FR · EN.** Mes visionnages · My viewings — Ta note · Your rating — Plus tard · Later — Moyenne du salon · Room average — 2 votants sur 3 · 2 of 3 voters — Recommencer · Start again — Visionnage 2 · Viewing 2 — En solo · On your own — Un salon que tu as quitté · A room you left — À revoir · To rewatch — Retirer · Remove — Rien à revoir · Nothing to rewatch — Pas encore épinglé · Not pinned yet — Toujours épinglé · Still pinned.
10. **"Recommencer"** (#53), the "recommencer un titre" row of the canvas (Philippe, 2027-01-01). It replaces "Revoir", one word away from "À revoir":
    - **Alone.** On the page of the title, "J'ai regardé" becomes "Recommencer" when nothing is left to record. It opens the same page at episode 1, and nothing is recorded before the confirmation. Before the end, a sheet says first that the viewing stays where it is and can no longer be continued; its main button resumes it.
    - **In a room.** For the person who runs it, when the title is finished, or airing with the room up to date. The sheet says what is lost: the episodes to catch up for this title disappear for everyone, and the earlier sessions can no longer be corrected or deleted. There is no way back; the main button is "Pas maintenant".
    - **"Mes visionnages"** opens from "Visionnage N" on the page of the title. Latest on top, each with its count, its place, its dates, and the person's own gap while the room viewing is open. A room the person has left is never named, and nobody else is.
    - **The pin** is never removed by itself: after the start, "Garder « À revoir » ?" offers "Retirer", and no answer keeps it.

## Members and archives

Canvas board `HF-Membres` — « L2 · Membres et archives ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Membres · vue de Phil, créateur | [members-1.png](screens/members-1.png) |
| 2 | Demande en attente · vue de Phil | [members-2.png](screens/members-2.png) |
| 3 | Accepter ou refuser · vue de Lina | [members-3.png](screens/members-3.png) |
| 4 | Archive · lecture seule | [members-4.png](screens/members-4.png) |
| 5 | Quitter le salon · vue de Noah | [members-5.png](screens/members-5.png) |

1. **These screens draw assumptions, not decisions.** #67 retention and anonymisation is open; the frames follow the assumptions written in wireframe P8 and must be redrawn if Philippe decides otherwise. Decided since: whoever runs the room chooses who takes it over when they leave (#63), someone alone who leaves closes it (#64), and only those who were members when a room was archived read the archive (#66).
2. **Archiving is never unilateral** in a shared room: request, then another member's answer inside Tied (#60). While pending, the room works normally, and the first answer decides. Frame 3 is replaced by the archive rows of the canvas (Philippe, 2026-12-28 and 2026-12-29):
   - "Archiver le salon" sits above "Quitter le salon" on the Members page, for whoever runs the room. While a request waits it reads "Demande d'archivage envoyée" and leads to the room, where the card can cancel it.
   - "C'est définitif." is said before asking, before accepting and before archiving alone, never after. Accepting also says which episodes leave "À rattraper"; if they cannot be read, the question does not open.
   - The bar that holds the two ribbons is dashed while an agreement is missing, solid once nothing is.
   - Nothing is announced before the room has been read again. When nobody knows, the card says "à vérifier" and only the same thing can be sent again.
   - An evening not sent yet is said first, and looked up again when the last button is pressed. It is erased only once the room is archived.
   - Nobody is told who refused, nor why nobody can answer.
3. **Accept and Decline have equal weight**: neither is the filled primary button. Declining is sent at once; accepting opens a question that says what it does.
4. **Archive (frame 4)** is the live room with every action removed, not disabled, under a permanent banner giving the date and who agreed. The title is muted and the list has no handles or buttons (#61). Frame 4 is replaced by the archive rows of the canvas (Philippe, 2026-12-28 and 2026-12-29):
   - Three tabs, "Playlist · Séances · Membres". The address of the members page opens the last one. Nobody runs an archive: every line reads "Membre depuis …".
   - The band carries two ribbons that stop together at a bar. The same band marks the archives at the end of the Rooms tab.
   - What the server did not answer is not guessed: without the request, the line under the date is missing; without the sessions, a title is never said "Jamais commencé".
   - An evening kept on the phone reads "Séance pas enregistrée" only once the server has answered that it does not have it, and stays until the person erases it. Until then it is "Séance à envoyer".
   - "Quitter le salon" ends the Membres tab, the only action of an archive. Everyone gets the same question, the person who ran the room included: nobody is chosen to take over. It recalls the evening that was not saved, which goes with them.
5. **Leaving (frame 5).** "Rester · Stay" holds the primary slot so that the irreversible choice needs a deliberate tap. Leaving and being removed end in the same place; the person's own history is preserved (#58, #59). Frame 5 is replaced by the "Quitter le salon" row of the canvas (Philippe, 2026-12-28): the choice of who takes over, the session not sent yet, and two rare cases. The member who runs the room reads "Gère le salon · Runs the room", since they may not have created it.
6. **Remove a member** asks for confirmation and states what the person keeps and loses; that dialog is not drawn yet. Access is revoked server-side (#58).
7. **Changes from the wireframe.** Haikyu!! is "proposé par Lina" to match the invitation scene; in the archive it reads "arrêté à l'épisode 10" instead of "en cours".
8. **FR · EN.** Créateur du salon · Room creator — Retirer · Remove — Révoquer · Revoke — Archiver le salon · Archive room — Demande d'archivage envoyée · Archive request sent — Accepter · Accept — Refuser · Decline — Lecture seule · Read-only — Quitter le salon · Leave room — Rester · Stay.

## Appearance selector

Canvas board `HF-Apparence` — « L2 · Apparence, sélecteur de mode ».

| Frame | Caption on the board | Image |
|---|---|---|
| 1 | Sélecteur · cliquable : choisis un mode | [appearance-1.png](screens/appearance-1.png) |
| 2 | Cacao choisi · le salon suit le mode | [appearance-2.png](screens/appearance-2.png) |

1. **Decision (validated by Philippe).** Seven modes. First launch: Noir et blanc. The six others are chosen here and Noir et blanc can be chosen again at any time. Reached from the profile screen, which is titled with the display name ("Phil"), › Apparence · Appearance.
2. **Recognising the active mode.** Three cues that do not depend on colour alone: the radio is checked, the row has a 2 px outline, and the row shows the tag "Actif · Active". Screen reader: "Cacao, marron et rose, sélectionné, 6 sur 7".
3. **Previewing the others.** Each row carries a swatch of that mode's own background, surface and accent, whatever mode is active. Choosing a row applies it at once to the whole screen; the preview block at the top shows the pill, the two buttons and the avatars in that mode. There is no separate Apply step and nothing to undo: choosing another row is the way back.
4. **Control.** One radio group. Whole row is the target, 60 px high. Arrow keys move and select, Tab leaves the group. Focus ring uses the accent of the mode being shown.
5. **Persistence.** The choice survives a relaunch and applies before the first frame, so the app never flashes Noir et blanc first. Whether it is stored on the device or on the profile is a contract question to raise with the #72 contract owner.
6. **What a mode changes.** Six roles only: background, surface, text, muted text, accent, text on accent (values in [tokens.md](tokens.md); the avatar fill and the outline colour follow the mode as well). Posters, layout, type and semantic colours do not change.
7. **Noir et blanc special case.** Accent is white: other members' avatars switch to a dark fill with light initials so that "me" stays distinct.
8. **QA path.** Open in Noir et blanc → choose Cacao → Home → room (frame 2) still in Cacao → relaunch, still Cacao → choose Noir et blanc.
9. **FR · EN labels.** Noir et blanc · Black and white; Minuit · Midnight; Améthyste · Amethyst; Forêt · Forest; Encre · Ink; Cacao · Cocoa; Or · Gold; Actif · Active; Mode par défaut · Default mode.
10. **Simulated here.** Frame 1 is live: open the artboard with Play and choose a mode. Nothing is saved. Frame 2 is a static room screen, not the final room design.

## Reference screen in the seven modes

Canvas board `HF-Modes` — « L2 · Écran de référence dans les sept modes ».

The same Home screen, once per mode. Only the colour roles of [tokens.md](tokens.md) change.

| Frame | Mode | Image |
|---|---|---|
| 1 | Noir et blanc · Black and white (default) | [modes-1.png](screens/modes-1.png) |
| 2 | Minuit · Midnight | [modes-2.png](screens/modes-2.png) |
| 3 | Améthyste · Amethyst | [modes-3.png](screens/modes-3.png) |
| 4 | Forêt · Forest | [modes-4.png](screens/modes-4.png) |
| 5 | Encre · Ink | [modes-5.png](screens/modes-5.png) |
| 6 | Cacao · Cocoa | [modes-6.png](screens/modes-6.png) |
| 7 | Or · Gold | [modes-7.png](screens/modes-7.png) |

## Components

Canvas board `HF-Composants` — « L2 · Composants ».

### 1. Bouton · Button

![1 · Bouton · Button](screens/components-1.png)

- **Anatomy.** Label only, 14 px bold; 48 px high (44 px small), radius 12. Primary = filled accent; secondary = 2 px outline in text colour; text button = no outline, 44 px high. The area to touch is 48 px for all ([accessibility.md](../accessibility.md)).
- **States.** Default, focus (3 px accent ring, 2 px offset), disabled (dimmed, with the reason written beside it), busy (spinner plus a verb, never a spinner alone).
- **Rules.** One primary per screen. Where both choices weigh the same (accept or decline an archive), neither is primary. An irreversible choice never takes the primary slot.
- **Adapts.** Full width under 600 px when it is the screen's main action; labels wrap to two lines at 200 % text instead of truncating.

### 2. Bouton icône, poignée, menu · Icon button, handle, menu

![2 · Bouton icône, poignée, menu · Icon button, handle, menu](screens/components-2.png)

- **Anatomy.** 44 px square, 22 px line icon, always with an accessible name. From 840 px the toolbar shows icon plus label.
- **States.** Default, focus, pressed toggle (filled accent, announced as pressed), unavailable (removed for members without the right, not greyed).
- **Handle.** Drag to reorder. A tap, Enter or Space on the handle opens the menu, so every move works without dragging (#39). The new position is announced: "Frieren, position 2 sur 3".
- **FR · EN.** Alterner · Alternate — Mélanger · Shuffle — Figer la séquence · Freeze sequence — Monter · Move up — En premier · Move to top — En dernier · Move to bottom.

### 3. Avatar et pile · Avatar and stack

![3 · Avatar et pile · Avatar and stack](screens/components-3.png)

- **Anatomy.** Initial on a disc, 30 px (38 px for the account button). The ring takes the colour of the surface behind it so stacked discs separate.
- **States.** Me = filled accent. Other member = neutral fill. Absent, not answered or unknown = dashed outline, no fill. The dashed shape carries the meaning, not the colour.
- **Noir et blanc.** Accent is white, so other members switch to a dark fill with light initials and "me" stays distinct.
- **Rules.** The stack always ends with me. More than four members: three discs then "+2". Every stack has a text equivalent ("Lina, Noah, Phil").

### 4. Marqueurs de reprise · Resume markers

![4 · Marqueurs de reprise · Resume markers](screens/components-4.png)

- **Two facts, always shown together.** The pill is the room: the episode after the highest one confirmed in a room session. The line under it is the person: what they have not seen below that point.
- **States.** Up to date ("Tu es à jour"), to catch up (range or list: "6 à 9", "4 et 7"), solo title on hold ("En suspens · ép. 12"). No personal line for a title never started.
- **Sizes.** 22 px in the hero, 18 px in cards and lists. Never truncated: at 200 % text the pill wraps under the title.

### 5. Grille d'épisodes · Episode grid

![5 · Grille d'épisodes · Episode grid](screens/components-5.png)

- **Anatomy.** Six columns at 390 px, 48 px cells; four columns at 320 px or 200 % text; eight from 600 px. Seasons over 30 episodes get a row of tens above.
- **Four cell states, readable without colour.** Seen = filled surface plus check. Chosen or room marker = filled accent. Seen by the room but not by me = dashed outline. Not seen = plain outline.
- **Behaviour.** A tap sets the end of a range that starts at the room marker. Cells are toggle buttons named "Épisode 9, sélectionné"; arrow keys move, Space selects. The steppers are the path without the grid.

### 6. Ligne de titre · Title row

![6 · Ligne de titre · Title row](screens/components-6.png)

- **Anatomy.** Optional rank, poster 38 × 57 (2:3), title, one muted line (who proposed it, or its status), then one trailing element: handle, state tag or rating.
- **States.** In progress (accent outline plus tag), queued, frozen (lock in place of the handle), finished, dropped. Poster: the neutral tile with the initial while it loads, when there is none, when it fails and offline; the image fades in over it once (150 ms, none when already in memory or with reduced animations) (#204).
- **Rules.** Titles wrap to two lines and are never cut. A room rating always says how many members rated ("2 sur 3"). In an archive the trailing actions are removed, not disabled.

### 7. Tuile affiche et héros · Poster tile and hero

![7 · Tuile affiche et héros · Poster tile and hero](screens/components-7.png)

- **Anatomy.** Poster 2:3, one badge at most (top left), title and one context line under the image, outside it.
- **States.** Loaded; the tile is the loading state, and stays when there is no poster, when it fails and offline, with no skeleton and no layout shift. The image fades in once (150 ms, none when already in memory or with reduced animations), cropped to 2:3, never stretched (#204).
- **Room page (#204).** The poster of the title in progress, 104 × 156 on a phone and 180 × 270 from the rail layout, sits beside the title; to its right, 16 px away and 12 px apart: title and options, the resume pill, then "Confirmer la séance" or "Commencer …". The title gets smaller to stay on one line, down to 34 px, then wraps; a single word wider than the room goes below 34 rather than being cut. Beside the poster the pill keeps 12 px at its sides and its letters get smaller, down to 18 px, before taking two lines. Under 360 px of width or above a text scale of 1.3, the poster goes above at the same size. No poster: the neutral tile with the initial. "Séances passées" (#48) stays under it, full width.
- **Playlist rows (#204).** A 38 × 57 poster between the rank and the text, minimum height 68; above a text scale of 1.3 it leaves the row.
- **Posters.** TMDB posters (#29, #204); the flat colour tile stays as the placeholder.

### 8. Champ · Field

![8 · Champ · Field](screens/components-8.png)

- **Anatomy.** Visible label above, 52 px input with a 2 px outline, optional help or error line under it. The placeholder is an example, never the label.
- **States.** Empty, focus, filled, error (outline in the error colour, an icon and a sentence saying how to fix it), disabled.
- **Rules.** Not auto-focused on Home. Errors appear on leaving the field or on submit, and are tied to the input for screen readers. Search keeps the query when moving to Discover and matches original titles and aliases.

### 9. Pastille et étiquette · Chip and tag

![9 · Pastille et étiquette · Chip and tag](screens/components-9.png)

- **Chip** = something to tap: a tab, a filter, a setting's current value. 32 px high inside a 48 px target ([accessibility.md](../accessibility.md)). Selected = filled accent.
- **Tag** = a fact, never tappable. Filled = positive and verified; outlined = neutral.
- **Unknown is its own shape.** A dashed outline with muted text means "we do not know". It is never used for "no" or "unavailable", which are written in words on an outlined card with a date.
- **FR · EN.** Offre connue · Known offer — Non renseigné · Unknown — Actif · Active — Lecture seule · Read-only.

### 10. Carte et états · Card and states

![10 · Carte et états · Card and states](screens/components-10.png)

- **Three surfaces, three meanings.** Filled = content. Solid outline = a summary or a confirmed fact. Dashed outline = unknown, optional or not saved yet.
- **Empty.** Says what is missing and offers the one action that fills it. No illustration is required.
- **Loading.** Skeleton rows the size of the content; after 8 seconds, switch to the error state.
- **Error.** Names the state of the data before the cause, keeps what was typed, and offers one action. "Réessayer · Try again" only where it can help; an expired session offers "Se reconnecter · Sign in again", and something missing or refused offers a way out. Decided by Philippe on 2026-12-21; the board still shows "Réessayer" everywhere. The table by kind of error is in [lib/data/README.md](../../lib/data/README.md) (#6, #76).

### 11. Lignes de choix · Choice rows

![11 · Lignes de choix · Choice rows](screens/components-11.png)

- **Anatomy.** The whole row is the target, 60 px high: control, picture, name, optional consequence line.
- **Checkbox row** (several answers, attendees). Unchecking states the consequence for that person in the row, before anything is saved.
- **Radio row** (one answer, appearance mode). The active row has three cues: checked radio, 2 px outline, "Actif" tag. The choice applies at once; there is no Apply step.
- **Keyboard.** Space toggles a checkbox; arrows move and select inside a radio group; Tab leaves the group.

### 12. Navigation · Navigation

![12 · Navigation · Navigation](screens/components-12.png)

- **Destinations.** Hidden during the trial ([#175](https://github.com/PhilJordan18/Tied/issues/175)): Home and My list; the app opens on Rooms (`shownDestinations` in `lib/app/app_routes.dart`).
- **Four destinations,** always with a text label: Accueil · Home, Salons · Rooms, Découvrir · Discover, Ma liste · My list. The profile opens from the avatar and is titled with the person's display name.
- **Adapts.** Bottom bar under 600 px; labelled rail from 840 px, with the room playlist in a right pane on Home. Between the two, the bar stays and content is centred.
- **Current place** is marked by colour and by a bar (bottom nav) or a filled row (rail), and exposed as selected to assistive tech.
- **Width class with large text.** The thresholds 600, 840 and 1200 apply to the window width divided by the text scale, so large text falls back one class or more: a 720 window at 200 % uses the phone composition, and the rail appears at 1680 instead of 840. A text scale under 100 % does not promote a window. Added with the shell (#4), generalising the 720 case of the adaptation wireframe.
- **Bottom bar with long labels.** Labels are never cut. Four equal cells when each label fits a quarter of the bar; cells as wide as their labels when only their sum fits; two rows of two otherwise, and one destination per row at the largest accessibility sizes (tested to 310 % at 320 px). Beyond 200 % the rail grows with the text. The focus ring of a bar item is drawn inside the item, since the items touch the window edges. Added with the shell (#4).
- **Profile from the avatar.** On the profile and its pages no destination is current: the avatar carries a 2 px ring in `onSurfaceMuted`, distinct from the 3 px accent focus ring, and is exposed as selected. Until the display name exists the avatar shows a neutral mark and is named "Profil et réglages · Profile and settings". Not drawn on the board; added with the shell (#4).
- **Keyboard order.** Rail, then the page; or avatar, the page, then the bottom bar. Focus stays on a destination after it is opened, and on the same destination when the layout switches between bar and rail.
- **Language page.** Opened from the profile, next to Appearance, at `/me/language`: one radio group of three rows, "Suivre l'appareil · Follow the device" (with the language the device gives now), "Français" and "English", each language named in itself. Same rows, tag and keyboard behaviour as the appearance selector; applied at once, no Apply step. Not drawn on the board; added with localisation (#8).
- **Back** names its destination. Flows opened as a sheet (confirm a session, propose a title) close with "Fermer · Close" and return to where they were opened.
- **Invitation link.** The server gives it once, so it is shown nowhere in full: the page offers Copy, and Share on a phone, and says that it will not be shown again. A link that was ended or replaced meanwhile loses both buttons. Creating a second link asks first, since it ends the present one. Added with room creation (#16).
