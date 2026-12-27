# Design

Start with plain elements and variants from `lib/themes/elements.css`. Use the shared tokens in
`lib/themes/tokens.css`. Check light and dark schemes, including forced themes.

- Reserve the Forest/Mint accent for the mark, links, focus and selection. Use neutral default
  buttons. Status greens must read differently from selection.
- Use `--text-2` for secondary body copy. `--text-3` is too faint. Pair danger and accent fills
  with their respective foreground tokens.
- Emphasise a destructive action where the user confirms it, not on every row. Focus the safe
  choice first in a native dialog. Aim for at least 44px touch targets.
- Text kept as Markdown is written in `Components::MarkdownEditor`, and shown by
  `Components::Markdown`. Change how one looks and the other should follow.
- Say what happened and give the next step. Distinguish an action in progress from a saved change.
- Edit `public/images/mark.svg`, then run `bin/dev favicons` to regenerate the derived assets.
  Check static errors, mail, theme metadata and icons when the palette changes.
