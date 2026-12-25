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
| **Where the focus goes.** Never lost. After a deletion, it goes to the next line, then to the list; after more is loaded, to the first new line; after an error, it stays where the person can correct or try again. | each screen | [room_playlist_test.dart](../test/features/rooms/room_playlist_test.dart), [room_history_test.dart](../test/features/history/room_history_test.dart), [sign_in_screen_test.dart](../test/features/auth/sign_in_screen_test.dart) |
| **No drag needed.** What can be dragged can also be done with buttons and with the keyboard. | [room_order.dart](../lib/features/rooms/room_order.dart) | [room_order_test.dart](../test/features/rooms/room_order_test.dart) |
| **Announcements.** Loading, an error, and the result of an action are read out once, without moving the focus. | [state_views.dart](../lib/components/state_views.dart), `ButtonStatus` in [big_form.dart](../lib/components/big_form.dart) | [components_test.dart](../test/components/components_test.dart) |
| **Large text.** At 200 % on a window 320 wide, nothing is cut, no word is split and every action can be reached. Only a letter on a disc of fixed size does not follow, and its label says it. | every screen | the two of the first line, then the test of each screen |
| **Contrast.** 4.5 to 1 for text and 3 to 1 for an outline that carries a state, in the seven modes. | [tied_tokens.dart](../lib/theme/tied_tokens.dart) | [contrast_test.dart](../test/theme/contrast_test.dart) |
| **Not by colour alone.** A state is also a shape or a word: a tick, a ring, a dashed outline. | [availability_tag.dart](../lib/components/availability_tag.dart), [member_avatars.dart](../lib/components/member_avatars.dart) | [components_test.dart](../test/components/components_test.dart) |
| **Less motion.** When the person asks for it, what moves is at its place at once. | each animation | [room_order_test.dart](../test/features/rooms/room_order_test.dart), [room_history_test.dart](../test/features/history/room_history_test.dart), [sign_in_screen_test.dart](../test/features/auth/sign_in_screen_test.dart) |

## What the automatic tests do not see

- **`textContrastGuideline` is not run on [availability_tag.dart](../lib/components/availability_tag.dart).** It reads the colours from the pixels, and the letters of a tag are too small to show their full colour: it finds 2.9 where the pair is above 4.5. [contrast_test.dart](../test/theme/contrast_test.dart) computes that pair from the colours. It is the only guideline not applied to a shared component.
- **`androidTapTargetGuideline` skips what touches the edge of the window**, such as the bottom bar. `touchProblems` in [touch.dart](../test/support/touch.dart) measures those too, and the overlaps.
- **A test runs as an Android phone unless it says otherwise.** Material draws its controls smaller in a browser on a computer; the theme says no, and [accessibility_test.dart](../test/components/accessibility_test.dart) checks four platforms.
- The pages are opened with sample data, in their first state, with no poster behind a text.
- Nothing here replaces a person with a screen reader. The journeys below do, and the audit before the release is [#83](https://github.com/PhilJordan18/Tied/issues/83).

## Journeys

| Journey | By | Build | Result |
|---|---|---|---|
| Keyboard only | not done yet | | |
| VoiceOver on an iPhone | not done yet | | |
