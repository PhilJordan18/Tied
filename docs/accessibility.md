# Accessibility baseline

What every screen of Tied respects, and what proves it. Sizes and colours have one home, [tokens.md](design/tokens.md); the look of each component is in [notes.md](design/notes.md). This page does not repeat them.

A new screen starts from the shared components and the theme, adds its address to [pages_accessibility_test.dart](../test/app/pages_accessibility_test.dart), and tests what it shows later (dialogs, errors, an empty list) in its own test.

## Rules

| Rule | Carried by | Proved by |
|---|---|---|
| **Touch.** At least 48 × 48 to touch, on every platform, whatever is drawn. Two areas never overlap. | [tied_theme.dart](../lib/theme/tied_theme.dart) for Material's buttons; a component that is not one sets its own size | [accessibility_test.dart](../test/components/accessibility_test.dart), [pages_accessibility_test.dart](../test/app/pages_accessibility_test.dart) |
| **Names.** Everything that can be touched has a name, in French and in English. An icon alone has one too. A field is its own node: it does not cover the button under it. | the texts of [lib/l10n](../lib/l10n) | the same two |
| **Visible focus.** With the keyboard, the control in use has the ring of the design. A tap shows none. | [tied_focus_ring.dart](../lib/theme/tied_focus_ring.dart) | [adaptive_shell_test.dart](../test/app/adaptive_shell_test.dart) |
| **Order.** Tab follows the page: the profile button, the page, then the bar. A group of choices is one stop, and the arrows move in it. A page that is not on screen has no stop. | [adaptive_shell.dart](../lib/app/adaptive_shell.dart), [tied_choice_group.dart](../lib/theme/tied_choice_group.dart) | [tied_app_test.dart](../test/app/tied_app_test.dart) |
| **After a change of page.** The next Tab enters the page, Shift+Tab goes to the profile button before it. A page that takes the focus by itself keeps it; a destination of the bar keeps it too. An open sheet holds the focus, then gives it back. | [adaptive_shell.dart](../lib/app/adaptive_shell.dart) | [focus_order_test.dart](../test/app/focus_order_test.dart) |
| **Going back.** With the keyboard, the focus is on the control that opened the page, or on the search result that was opened. With a finger, a mouse or a screen reader, no control takes the focus on the way back. | [adaptive_shell.dart](../lib/app/adaptive_shell.dart), [title_search_screen.dart](../lib/features/search/title_search_screen.dart) | [focus_back_test.dart](../test/app/focus_back_test.dart), [home_back_test.dart](../test/app/home_back_test.dart), [title_search_screen_test.dart](../test/features/search/title_search_screen_test.dart) |
| **Where the focus goes.** Never lost. After a deletion, it goes to the next line, then to the list; after more is loaded, to the first new line; after an error, where the person can correct or try again. A button that is disabled while it works cannot keep the focus: it goes back to the field before it, or the screen gives it back. A list read again without being asked takes it from nobody. | each screen | [room_playlist_test.dart](../test/features/rooms/room_playlist_test.dart), [two_moves_test.dart](../test/features/rooms/two_moves_test.dart), [room_history_test.dart](../test/features/history/room_history_test.dart), [sign_in_screen_test.dart](../test/features/auth/sign_in_screen_test.dart), [name_screen_test.dart](../test/features/name/name_screen_test.dart) |
| **One press.** Enter or Space, held, presses a button, a row or a box once: its repeats never press the control that has the focus next. Enter, held, submits a field once. | [tied_app.dart](../lib/app/tied_app.dart) | [held_key_test.dart](../test/app/held_key_test.dart) |
| **No drag needed.** What is reordered by dragging can also be moved with buttons and with the keyboard. | [room_order.dart](../lib/features/rooms/room_order.dart) | [room_order_test.dart](../test/features/rooms/room_order_test.dart) |
| **Announcements.** Loading, an error, and the result of an action are read out once, without moving the focus. | [state_views.dart](../lib/components/state_views.dart), `ButtonStatus` in [big_form.dart](../lib/components/big_form.dart) | [components_test.dart](../test/components/components_test.dart) |
| **Large text.** At 200 % on a window 320 wide, nothing overflows and every action can be reached. Four texts do not follow all the way: a letter on a disc of fixed size, an episode number in its square, the largest headings (up to 150 %, so that no word is split) and the name of the page a back link leads to, which may end in "…". The first two and the last say it in full to a screen reader. | every screen | the two of the first line, then the test of each screen |
| **Contrast.** 4.5 to 1 for text and 3 to 1 for an outline that carries a state, in the seven modes. | [tied_tokens.dart](../lib/theme/tied_tokens.dart) | [contrast_test.dart](../test/theme/contrast_test.dart) |
| **Not by colour alone.** A state is also a shape or a word: a tick, a ring, a dashed outline. | [availability_tag.dart](../lib/components/availability_tag.dart), [member_avatars.dart](../lib/components/member_avatars.dart) | [components_test.dart](../test/components/components_test.dart) |
| **Less motion.** When the person asks for it, what moves is at its place at once. | each animation | [room_order_test.dart](../test/features/rooms/room_order_test.dart), [room_history_test.dart](../test/features/history/room_history_test.dart), [sign_in_screen_test.dart](../test/features/auth/sign_in_screen_test.dart) |

## Known gaps

- **Enter held in a field, on a keyboard connected to an iPhone or an iPad**, may submit it again: iOS does not tell the app that a key repeats ([#232](https://github.com/PhilJordan18/Tied/issues/232)).
- **Going back** does not find three controls, and the next Tab enters the page: "Create a room", built again with the list; a related title, on the page of a title; and the search field, when Enter in it opened the title. Nor the control of another tab, when the page to type a name came in between. Coming back from a room no longer open finds nothing either: the line that opened it leaves the list with the session that waited ([#50](https://github.com/PhilJordan18/Tied/issues/50)).
- **"Send the session", once it worked,** gives way to "Confirm the session", a new button: the focus is lost ([#50](https://github.com/PhilJordan18/Tied/issues/50)).
- **The back button of the browser, clicked with the mouse,** cannot be told from a key: the control that opened the page with the keyboard has its ring again.
- **Pull to refresh** on the rooms, a room and its past sessions has no button of its own.
- **Search results** are dimmed under 4.5 to 1 while the next search runs. They come back with its answer.

## What the automatic tests do not see

- **`textContrastGuideline` is not used.** It guesses the colours from the pixels, skips titles in capitals without a word, and finds 1.5 on Linux for a small text that is above 4.5. `readingProblems` in [readable.dart](../test/support/readable.dart) takes the colour the text was given, and the ground around it. It does not see icons, text faded by an `Opacity`, or text over a poster. [contrast_test.dart](../test/theme/contrast_test.dart) computes every pair of the theme, in the seven modes.
- **`androidTapTargetGuideline` skips what touches the edge of the window**, such as the bottom bar. `touchProblems` in [touch.dart](../test/support/touch.dart) measures those too, and the overlaps.
- **A test runs as an Android phone unless it says otherwise.** Material draws its controls smaller in a browser on a computer; the theme says no, and [accessibility_test.dart](../test/components/accessibility_test.dart) checks four platforms.
- An ellipsis is not an overflow: no test reports it. Neither does `touchProblems` see what is hidden from screen readers.
- The pages are opened with sample data, in their first state, without sheets, errors or later steps.
- Nothing here replaces a person with a screen reader. The journeys below do, and the audit before the release is [#83](https://github.com/PhilJordan18/Tied/issues/83).

## Journeys

| Journey | By | Build | Result |
|---|---|---|---|
| Keyboard only | Agent session (Claude), 2026-12-26 | `641bbc1`, web release on sample data, Chromium, 1280 × 800, English | Done from end to end without a mouse; see below |
| VoiceOver on an iPhone | not done yet | | |

### Keyboard, 2026-12-26

Rooms, a room, propose a title from the search, "I watched it", start a title, confirm an evening with one person absent, past sessions, change the appearance, sign out, sign in. Back and forward of the browser behave like the links. Shift+Tab was sent by a script, because the test tool does not press Shift itself.

| Seen | State |
|---|---|
| The ring could not be seen on the chosen episode of "I watched it" | fixed in [#10](https://github.com/PhilJordan18/Tied/issues/10), after this build |
| After "Start", the next Tab went back to the top of the page | fixed in #10, after this build |
| Ticking a person in "Confirm the session" moved the focus to the person before; no ring on the arrows and the people | fixed in [#222](https://github.com/PhilJordan18/Tied/issues/222) |
| "Who was there?" opens with the focus on "Confirm session", below the people: a second Enter confirms without them being read | fixed in [#228](https://github.com/PhilJordan18/Tied/issues/228) |
