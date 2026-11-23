# Design

Codaset has one visual style, and every page uses it: the app, the sign-in pages, and the public
Workroom pages (`/workroom` and its docs). New pages start from what is here; they do not invent a
second look. Its sources are `lib/themes/tokens.css`, `lib/themes/elements.css` and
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
  - `Layouts::Docs`: the Workroom docs (`/workroom/docs`, `WorkroomDocs`), branded as a Workroom
    page (below). Its own light/dark choice sets `data-theme` and is stored as `docs-theme`. Page
    text is about 15px (the app's is 13px) and links use `--link`, which reads as text on the
    light page.
- **Workroom pages** are the same style, branded with Workroom's square logo
  (`workroom-app-logo.png`) and `--workroom-yellow`, which is only ever a fill (the download button,
  the headline's acronym, the Nightly badge, the current page's marker) with `--on-workroom-yellow`
  on it, or a wash of it behind text. Never yellow text: it does not read on the light page.
  - `/workroom` (`Views::Pages::Workroom`, on `Layouts::Base`): the landing page. Its CSS is
    `app/views/pages/workroom.css`. It forces no theme: it follows the OS, or the light/dark choice
    the reader made in the docs (`docs-theme`), and has no toggle of its own. Page text is about
    15px, like the docs. The one primary action is `a[data-variant-button][data-variant="download"]`
    (the yellow fill), scoped to that page. Footer credit "Workroom by Codaset", and Develop with
    Style's wordmark (`developed { with: style; }`, bold mono) with "style" on `--dws-pink`, which
    is also only ever a fill, with `--on-dws-pink` on it.
  - The **terminal band** (`.terminal-band`): a full-width dark run of feature rows for what
    only Workroom does (working side by side). It sets `color-scheme: dark`, so the same tokens
    resolve to their dark values inside it in either page theme; no new colours. One band per
    page, holding real captures of the app or diagrams of how it works (the helper map, the
    scroll-driven splits), never decoration. On `/workroom` it follows the hero, its heading the
    philosophy statement, led by persistent terminals: copy, what survives, and a map of a small
    helper on each machine a workroom runs on (the helper is the map's one yellow fill). The same
    terminal surface (`color-scheme: dark`, the same tokens) carries the typeset mock-ups of the app's
    output and the closing download card.
  - The band's two **full-width scenes** (the themes burst and the splits) share one head
    (`.scene-head`), centred over the picture: the title, a playful line if the scene has one, then
    the claim, a plain sentence of what only Workroom does. The claim is visible wherever there
    is room for it and a readable window: a picture never stands in for it. Only on a screen
    under 640px tall does the themes head stay for screen readers alone. It fades in once the
    window has formed, never over the burst.
  - The themes scene draws each theme in its own colours, parsed from the app's bundled theme
    files: the one place hex values appear outside `tokens.css`, because they are the captured
    themes, not the page's palette. Its blue rings and pill are Catppuccin Mocha's accent, as the
    app shows it.
  - **Copy** on the Workroom pages is plain and friendly: what you get, in a reader's words.
    Technical names (`workroom serve`, tmux, worktrees, cloud providers) belong in the docs.
  - **Lit rooms** behind the `/workroom` hero: a faint field of squares in the proportions of
    the 3x3 mark, a few lit in a wash of `--workroom-yellow` (paler on the light page). It is
    masked off the centred text column and fades out down the hero, and it is off below 48rem,
    where the margins are too narrow to keep it clear of the copy. The hero's only texture.
- **Component and view CSS** is a CSS module next to the Ruby file (`show.module.css`), used as
  `class: :@name` in Phlex; plain `.css` next to a layout or page is global to it.
- **Copy** is utility language: say what happened and the one next step. Statuses never claim more
  than is true (say "cutting off", not "cut off", until it is done).

## Logos

- Codaset: `public/images/mark.svg` (favicons are generated from it by `rake favicons`).
- Workroom: `public/images/workroom-app-logo.png`, the square mark (yellow on black, 512×512), used
  in the `/workroom` and docs headers. `public/images/workroom-logo.png` is the wordmark (348×100).
  `public/images/workroom-social.png` is the share image for `/workroom`.
