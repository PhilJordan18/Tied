# Design tokens: the seven appearance modes

Single reference for the colour values of Tied's seven appearance modes, from the merge of this file into `dev` on. It replaces the values posted earlier as a comment on [#5](https://github.com/PhilJordan18/Tied/issues/5). Screens and rules: [handoff.md](handoff.md) and [notes.md](notes.md).

**Decision validated by Philippe (2026-12-01).** Seven modes, all dark. First launch uses **Noir et blanc**. The six others are chosen in the appearance selector, and Noir et blanc can be chosen again at any time. All seven are part of the Flutter delivery. A light mode is neither designed nor decided.

Role names are proposals; align them with the token naming settled in #5.

## Roles that change with the mode

| Mode (FR · EN) | `background` | `surface` | `onSurface` | `onSurfaceMuted` | `accent` | `onAccent` | `outline` |
|---|---|---|---|---|---|---|---|
| Noir et blanc · Black and white (default) | `#0B0B0C` | `#18181B` | `#F5F3F0` | `#ADADB3` | `#FFFFFF` | `#0B0B0C` | `#3A3A40` |
| Minuit · Midnight | `#0A0F1F` | `#141B33` | `#EEF2FF` | `#A3ADC8` | `#7FB2FF` | `#0A0F1F` | `#2C3658` |
| Améthyste · Amethyst | `#100B1C` | `#1D1530` | `#F3EEFF` | `#B3A7CC` | `#C9A2FF` | `#160D26` | `#3A2D58` |
| Forêt · Forest | `#0B1410` | `#15221B` | `#EEF5EF` | `#A4B8AB` | `#8EE3A8` | `#08130D` | `#2A4034` |
| Encre · Ink | `#0B0B0C` | `#18181B` | `#F5F3F0` | `#ADADB3` | `#FF7A66` | `#1A0906` | `#3A3A40` |
| Cacao · Cocoa | `#17100D` | `#2A1D17` | `#FFF7F4` | `#D2B8AE` | `#F7A8C4` | `#2A1016` | `#4A362C` |
| Or · Gold | `#0C0B09` | `#1A1814` | `#F5F1E8` | `#B0AA9C` | `#D9B45B` | `#151005` | `#3B362B` |

`outline` is the colour of card outlines, episode cells, chips and dividers. It was not in the table posted on #5; the values are the ones used in the mock-ups.

## Avatars

| | Other members: fill | Other members: initials | The viewer |
|---|---|---|---|
| Noir et blanc | `#3A3A40` | `#F5F3F0` | `accent` fill, `onAccent` initials |
| The six other modes | `#D9D5CC` | `#14151A` | `accent` fill, `onAccent` initials |

In Noir et blanc the accent is white, so the other members' avatars take a dark fill with light initials and the viewer stays distinct. A member who was absent is drawn with a dashed outline and no fill.

## Roles that do not change

| Role | Value | Use |
|---|---|---|
| `error` | `#FF6B81` | Error text and icons |
| `success` | `#7BD88F` | Saved confirmation |

No warning colour is defined: no screen uses one. Poster tiles keep their own colours in every mode.

## Type, shape and spacing

Identical in every mode.

- Titles and labels: Barlow Condensed, weights 600 to 800, uppercase, letter-spacing 0.02 em. Text: DM Sans, weights 400 to 700.
- Sizes used in the mock-ups: screen title 34, section title 20, row title 15, body 14, muted text 12, resume pill 22.
- Radii: buttons and fields 12, cards and rows 14, hero 20, pills and chips fully rounded.
- Targets: buttons 48 high (44 for the small size), episode cells 48, icon buttons 44. Sizes are logical pixels and describe what is drawn, the same on every platform; the area to touch is at least 48 × 48 ([accessibility.md](../accessibility.md)).
- Focus: 3 px ring in the accent, 2 px offset.
- Spacing: 4, 8, 12, 16, 24. The page gutter is 16. Added with the Flutter theme (#5), from the mock-ups.

## Rules that hold across modes

- The accent is the only brand colour: primary button, resume pill, active destination, the viewer's own avatar. Everything else is neutral, because posters bring the colour.
- In Noir et blanc a primary action is told apart by its fill, not its hue.
- States are never carried by colour alone: seen, selected, missed and not-seen episodes differ by fill and outline; known, unknown and unavailable offers differ by shape and wording.

## To verify in the app

Not established by the mock-ups:

- WCAG AA contrast for each of the seven sets, including muted text on `surface` and `onAccent` on `accent`. The values were chosen for it but not measured in Flutter.
- Non-text contrast of at least 3:1 for every outline that carries a state (episode cells, dashed chips and cards, selected row, field). If `outline` does not reach it, those outlines take `onSurfaceMuted` and `outline` stays for dividers.
- A golden or widget test rendering one reference screen in the seven modes. The visual reference is the board "Reference screen in the seven modes": [1](screens/modes-1.png), [2](screens/modes-2.png), [3](screens/modes-3.png), [4](screens/modes-4.png), [5](screens/modes-5.png), [6](screens/modes-6.png), [7](screens/modes-7.png).
- The chosen mode applied before the first frame after a relaunch.

## Open

- #5 still describes "light and dark modes". Its scope and criteria should read "the seven modes".
- Where the chosen mode is stored (device, or a profile field in the #72 contract) is undecided.
