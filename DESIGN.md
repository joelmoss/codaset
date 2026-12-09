# Design

Codaset has one visual style, and every page uses it: the app and the sign-in pages. New pages
start from what is here; they do not invent a second look. Its sources are `lib/themes/tokens.css`, `lib/themes/elements.css` and
`app/views/layouts/`.

## The style

- **Colour** comes only from tokens in `lib/themes/tokens.css`, defined with `light-dark()` so the
  OS preference wins unless a page forces `data-theme`. Hex and rgb literals live in that file and
  nowhere else, except where CSS cannot reach: the static error pages in `public/`, the mailer
  layout and mailer views, the `theme-color` meta values in `Layouts::Base` (`THEME_COLOURS` and
  `FOREST`), and `rake favicons`. Each copies the values it uses; keep them in step. The mark's five colours are tokens too
  (`--forest`, `--mint`, `--cream`, `--mist`, `--fern`), fixed in both schemes.
  - The palette is the mark's (see Brand below). The greys stay close to neutral, warm in light
    mode to sit with Cream, so green is kept for the mark, links, focus rings and the current
    selection.
  - Surfaces `--bg-0` (page) to `--bg-4`; hairlines `--line-1` to `--line-3`; text `--text-1`
    (primary) to `--text-4`. Secondary text is `--text-2`; `--text-3` is too faint for body text.
  - `--accent` (Forest in light mode, Mint in dark) for links, focus rings and the current
    selection, with `--on-accent` for text on it. `--accent-button` is the default button, a
    neutral ink fill rather than the accent. Nothing else may be the accent's green: card types
    have their own `--type-*` tokens, and the status greens lean toward grass so the accent never
    reads as "done".
  - `--danger` for destructive actions, with `--on-danger` for text on it (white in light mode,
    near-black in dark mode, both above 6:1).
- **Type**: Inter Variable (`--font-sans`), `--font-mono` for code.
- **Shape**: `--radius` (6px), `--space` (1rem), `--measure` (65ch).
- **Elements are classless.** `elements.css` styles plain HTML by element selector. Variations are
  attributes, never utility classes:
  - `button[data-variant="danger"]`: destructive actions, and only in the place the choice is made
    (a confirmation dialog), not on every row.
  - `button[data-variant="quiet"]`: outlined secondary button.
  - `a[data-variant-button]`: a link that looks like a button.
  - `form[data-as="link"]` / `button[data-as="link"]`: a `button_to` that reads as a link.
  - `<dialog>`: native modal, opened with `showModal()`; focus starts on the safe choice.
  - Buttons are at least 44px tall on touch screens.
- **Layouts** (`app/views/layouts/`):
  - `Layouts::Sessions`: one-step pages (sign-in, a code, a result). A centred column at least one
    screen tall, the Codaset mark beside the content; below 600px the mark (40px) sits above it.
  - `Layouts::Application`: the app, with the site header (behind the WIP gate).
- **Component and view CSS** is a CSS module next to the Ruby file (`show.module.css`), used as
  `class: :@name` in Phlex; plain `.css` next to a layout or page is global to it.
- **Copy** is utility language: say what happened and the one next step. Statuses never claim more
  than is true (say "cutting off", not "cut off", until it is done).

## Brand

The mark is a hand of three cards, the front one carrying a single pip.

| Name | Hex | Use |
| --- | --- | --- |
| Forest | `#0e5c48` | The mark and the accent on light backgrounds; the landing page and app icon tile |
| Mint | `#5fd0a8` | The mark and the accent on dark backgrounds |
| Cream | `#f4efe4` | The front card on Forest; text on the accent in light mode |
| Mist | `#9fd4bf` | The middle card on Forest; secondary text on Forest |
| Fern | `#5aa98c` | The back card on Forest |

- `public/images/mark.svg` switches between Forest and Mint by its own media query, so as an
  `<img>` it follows the OS, not a forced `data-theme`.
- `public/images/mark-on-forest.svg` is the hand in its fixed on-Forest tones, for pages that are
  Forest in both schemes (the landing page).
- `rake favicons` reads `mark.svg` and writes `icon.svg` (a copy), `mark-on-forest.svg`, the ICO
  and every PNG icon. Edit `mark.svg`, never the files it writes.
- The landing page (`Views::Pages::LandingPage`) is the one page that is Forest itself: the hand
  and the name, with no theme switch.
