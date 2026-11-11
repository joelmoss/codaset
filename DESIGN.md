# Design

Codaset has two visual styles, and every page uses one of them. New pages start from what is here;
they do not invent a third look.

| Style | Where | Source |
|---|---|---|
| **Codaset app** | The app, sign-in pages, account pages (Workroom access) | `lib/themes/tokens.css`, `lib/themes/elements.css`, `app/views/layouts/` |
| **Workroom** | `/workroom` and pages for people who arrive from Workroom and expect it (`/install/{owner}`) | `app/views/pages/workroom.css` |

**Choosing between them: who reads the page.** A page that belongs to someone's Codaset account uses
the app style, even when it is about Workroom. A public page read by someone who was sent from
Workroom (an org admin installing the Workroom GitHub App) uses the Workroom style, so they
recognise what they were told about.

## Codaset app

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
  - `Layouts::Docs`: the Workroom docs (`/workroom/docs`, `WorkroomDocs`). The app style, because
    long reading needs it (and light and dark), branded with Workroom's square logo and
    `--workroom-yellow`, which is only ever a fill (the Nightly badge, the current page's marker)
    with `--on-workroom-yellow` on it. Its own light/dark choice sets `data-theme`. Page text is
    about 15px (the app's is 13px) and links use `--link`, which reads as text on the light page.
- **Component and view CSS** is a CSS module next to the Ruby file (`show.module.css`), used as
  `class: :@name` in Phlex; plain `.css` next to a layout or page is global to it.
- **Copy** is utility language: say what happened and the one next step. Statuses never claim more
  than is true (say "cutting off", not "cut off", until it is done).

## Workroom

- Black page with a faint grid, a 2px frame, and a broadcast header with the Workroom square mark
  (`Pages::Workroom::BrandMark`); footer credit "Workroom by Codaset".
- **Type**: Barlow Condensed Bold (`--font-display`) for headings and buttons, uppercase on
  buttons; Share Tech Mono for body text.
- **Colour**: `--yellow` for headings and the primary button, `--cyan` for selection and accents,
  `--muted` for secondary text, `--white` for body text; `--red`, `--green`, `--blue`,
  `--magenta` for the signal motifs.
- **Pieces**: `.hero`, `.hero-copy`, `.button` (square, 3px border), `.button-primary` (yellow),
  `.philosophy` (a reading section on the page column), `.platform-note` (small uppercase note), `.codaset-credit`.
- A page that reuses the style imports it (`@import "./workroom.css";`) and adds only what it
  needs.

## Logos

- Codaset: `public/images/mark.svg` (favicons are generated from it by `rake favicons`).
- Workroom: `Pages::Workroom::BrandMark` (SVG) and `public/images/workroom-logo.png` (wordmark,
  348×100). The Workroom GitHub App's logo is `public/images/workroom-app-logo.png`, a 512×512
  export of the BrandMark (yellow on black).
