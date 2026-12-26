# Pulse design rules

The look chosen on 26 December 2026: **Cinema, with subtle glass and a hint of each title's color.** Pictures 5 to 9 in `proposals` show it. Pictures 0 to 4 are earlier options. The pictures use real anime artwork, so they stay out of this public repo.

## The idea

1. **The artwork leads.** Home and title pages open with one large picture, a big title and one main button.
2. **Glass sits on top of artwork only.** Use it for the bottom menu, round buttons, panels and the player's source list. Plain lists and poster grids have no glass of their own.
3. **Color comes from the title.** The lower part of the screen takes a soft tint from the artwork. It should be noticed only when you switch titles.

## Colors

| Use | Dark | Light |
|---|---|---|
| Background | `#121715` | `#f8f4ee` |
| Text | `#f4f3ef` | `#1b1a18` |
| Main button | `#f6f4ee` with `#141414` text | `#1b1a18` with white text |
| Glass | text color at 11%, 22 blur | `#fffdf9` at 60%, 22 blur |
| Glass edge | white at 12% | white at 70% |
| Tint strength | about 44%, fading out | about 18%, fading out |

- Darken the tint taken from artwork until normal text reaches a contrast of 4.5 to 1. In the light theme, make it paler instead.
- If the artwork is gray or missing, use the plain background with no tint.
- The main button never takes the tint. It is always the strongest thing on screen.

## Type

Mona Sans. Title 39 to 40, page heading 32, section heading 19 to 20, item name 15.5, detail 14. Nothing smaller than 12, and 12 only inside episode tiles. Follow the phone's text size setting: when text is large, tiles become a list.

## Layout

- Side margin 20 for text, 14 for glass panels.
- Corners: panels 24 to 26, tiles 15, posters 12, buttons fully round.
- Bottom menu: Home, Browse, Library, Downloads.
- Everything tappable is at least 48 by 48.
- Up to about 24 episodes show as numbered tiles. Longer shows are grouped, for example 1 to 24.

## Motion

- Opening a title: its poster grows into the big picture, about 300 ms.
- Changing title on Home: picture and tint fade together, about 400 ms.
- Panels follow the finger and can be thrown closed.
- With reduced motion on, use short fades only.

## Keeping it smooth

- Save the tint as a color with each title. Do not blur the full background live.
- Use live blur on at most two areas at a time, and none while a long list scrolls behind a large panel.
- On older phones, or with battery saver on, glass becomes a solid panel in the same color.

## Words

Short and plain. Say what happens: "Resume episode 5", "9 minutes left", "Ready without internet".
