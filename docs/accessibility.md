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
| **Where the focus goes.** Never lost. After a deletion, it goes to the next line, then to the list; after more is loaded, to the first new line; after an error, where the person can correct or try again. A button that is disabled while it works cannot keep the focus: it goes back to the field before it, or the screen gives it back. | each screen | [room_playlist_test.dart](../test/features/rooms/room_playlist_test.dart), [room_history_test.dart](../test/features/history/room_history_test.dart), [sign_in_screen_test.dart](../test/features/auth/sign_in_screen_test.dart), [name_screen_test.dart](../test/features/name/name_screen_test.dart) |
| **No drag needed.** What is reordered by dragging can also be moved with buttons and with the keyboard. | [room_order.dart](../lib/features/rooms/room_order.dart) | [room_order_test.dart](../test/features/rooms/room_order_test.dart) |
| **Announcements.** Loading, an error, and the result of an action are read out once, without moving the focus. | [state_views.dart](../lib/components/state_views.dart), `ButtonStatus` in [big_form.dart](../lib/components/big_form.dart) | [components_test.dart](../test/components/components_test.dart) |
| **Large text.** At 200 % on a window 320 wide, nothing overflows and every action can be reached. Four texts do not follow all the way: a letter on a disc of fixed size, an episode number in its square, the largest headings (up to 150 %, so that no word is split) and the name of the page a back link leads to, which may end in "…". The first two and the last say it in full to a screen reader. | every screen | the two of the first line, then the test of each screen |
| **Contrast.** 4.5 to 1 for text and 3 to 1 for an outline that carries a state, in the seven modes. | [tied_tokens.dart](../lib/theme/tied_tokens.dart) | [contrast_test.dart](../test/theme/contrast_test.dart) |
| **Not by colour alone.** A state is also a shape or a word: a tick, a ring, a dashed outline. | [availability_tag.dart](../lib/components/availability_tag.dart), [member_avatars.dart](../lib/components/member_avatars.dart) | [components_test.dart](../test/components/components_test.dart) |
| **Less motion.** When the person asks for it, what moves is at its place at once. | each animation | [room_order_test.dart](../test/features/rooms/room_order_test.dart), [room_history_test.dart](../test/features/history/room_history_test.dart), [sign_in_screen_test.dart](../test/features/auth/sign_in_screen_test.dart) |

## Known gaps

- **"Confirmer la séance"** does not follow this page everywhere: [#222](https://github.com/PhilJordan18/Tied/issues/222).
- **Going back** does not find the control that opened the page: the next Tab starts at the top of the page. [#226](https://github.com/PhilJordan18/Tied/issues/226).
- **Pull to refresh** on the rooms, a room and its past sessions has no button of its own.
- **Search results** are dimmed under 4.5 to 1 while the next search runs. They come back with its answer.

## What the automatic tests do not see

- **`textContrastGuideline` reads only a text that is drawn as it is named.** Titles in capitals, navigation and rows read as one sentence are skipped without a word. [contrast_test.dart](../test/theme/contrast_test.dart) computes every pair of the theme from the colours, in the seven modes; a colour a screen picks for itself is not in it.
- **`textContrastGuideline` is not run on [availability_tag.dart](../lib/components/availability_tag.dart).** It reads the colours from the pixels, and the letters of a tag are too small to show their full colour: it finds 2.9 where the pair is above 4.5. [contrast_test.dart](../test/theme/contrast_test.dart) computes that pair from the colours. No other guideline is left out for a shared component.
- **`androidTapTargetGuideline` skips what touches the edge of the window**, such as the bottom bar. `touchProblems` in [touch.dart](../test/support/touch.dart) measures those too, and the overlaps.
- **A test runs as an Android phone unless it says otherwise.** Material draws its controls smaller in a browser on a computer; the theme says no, and [accessibility_test.dart](../test/components/accessibility_test.dart) checks four platforms.
- An ellipsis is not an overflow: no test reports it. Neither does `touchProblems` see what is hidden from screen readers.
- The pages are opened with sample data, in their first state, without sheets, errors or later steps.
- Nothing here replaces a person with a screen reader. The journeys below do, and the audit before the release is [#83](https://github.com/PhilJordan18/Tied/issues/83).

## Journeys

| Journey | By | Build | Result |
|---|---|---|---|
| Keyboard only | not done yet | | |
| VoiceOver on an iPhone | not done yet | | |
