# Design

Codaset has one visual style, and every page uses it: the app and the sign-in pages. New pages
start from what is here; they do not invent a second look. Its sources are `lib/themes/tokens.css`, `lib/themes/elements.css` and
`app/views/layouts/`.

## The style

- **Colour** comes only from tokens in `lib/themes/tokens.css`, defined with `light-dark()` so the
  OS preference wins unless a page forces `data-theme`. Hex and rgb literals live in that file and
  nowhere else.
  - Surfaces `--bg-0` (page) to `--bg-4`; hairlines `--line-1` to `--line-3`; text `--text-1`
    (primary) to `--text-4`. Secondary text is `--text-2`; `--text-3` is too faint for body text.
  - `--accent` (orange) for links and focus rings; `--accent-button` for the default button.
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

## Logos

- Codaset: `public/images/mark.svg` (favicons are generated from it by `rake favicons`).
