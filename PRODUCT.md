# Product

## Register

product

## Users

Solo developers and small engineering teams who adopt Codaset as their **only** project-management and bug-tracking tool. Full-time inhabitants — they live in it daily, not visitors who drop in to triage. Their context is mid-task: between commits, during a standup, while pairing, while breaking down a feature. The interface has to disappear into the work, never demand attention for itself.

## Product Purpose

Codaset replaces fragmented PM tooling — issue tracker plus kanban plus docs plus status tool — with one focused surface. Cards move through an event-sourced workflow (triage → plan → dev → qa → closed) with a complete audit trail by default, so state is never lost and history is always recoverable. Success looks like: a small team runs their entire engineering operation through Codaset and never thinks about the tool itself.

## Brand Personality

Compact, clear, fresh. Linear in feel — quiet by default, generous with whitespace, density when density helps, color reserved for moments that matter. The tone is direct and engineer-literate: no marketing voice in the product, no "Awesome!" microcopy, no exclamation points. Confidence without ceremony.

## Anti-references

- **Jira-bloat**: nested screens, settings sprawl, modal-on-modal flows, anything that hides simple actions behind workflow configuration.
- **Asana-color-overload**: rainbow tags, gradient pills, every status a different hue. Color carries meaning here, not decoration.
- **Generic SaaS-cream**: rounded cream cards on rounded cream cards, soft pastel illustrations, "AI made that" hero blocks. The current Codaset chrome is already pleasingly close to neutral — keep it that way.
- **Slack/Notion emoji-everywhere**: this is a tool for engineering work, not a chat surface. Iconography over emoji.

## Design Principles

1. **Built for full-time inhabitants.** Optimise for the thousandth interaction, not the first. Affordances that delight on day one but tax you on day fifty are a tax. Keyboard-first, low chrome, no celebratory animation on routine actions.
2. **Density without noise.** Show enough to act on the next card without scrolling. Achieve density through restraint — fewer borders, fewer separators, tighter type rhythm — not by cramming pixels.
3. **The theme belongs to the user.** Codaset ships five themes (default, sepia, ocean, contrast, solarized) plus explicit light/dark overrides. Every component must read correctly across all of them. Never hardcode a hue; always consume tokens.
4. **History is never lost.** The event-sourced workflow means every state change is recoverable. UI mirrors that posture: no destructive defaults, no auto-discard, undo paths visible. Confidence to act fast comes from knowing nothing is final until you confirm it.
5. **Quiet surface, loud signals.** 95% of the interface stays low-contrast and unobtrusive so the 5% that needs attention — a blocked card, a failing check, an active selection — reads instantly. Resist the urge to highlight everything; the highlight only works against a quiet background.

## Accessibility & Inclusion

- **WCAG AA** is the baseline; the bundled `contrast` theme indicates the project will accept stricter targets where users opt in. Body text and UI text must clear AA against every shipped theme.
- **Color is never the only signal.** State changes and selection use shape, weight, position, or text alongside hue.
- **Reduced motion** must be respected — `prefers-reduced-motion: reduce` should disable any non-essential transition or animation.
- **Color-scheme honesty.** `color-scheme` is set on every theme so the OS can render form controls correctly; do not paper over native focus rings or scrollbars without an equally accessible replacement.
- **Keyboard parity.** Every interaction available via mouse must work via keyboard, including dropdowns, dialogs, and drag-drop affordances. Focus rings must remain visible across all themes.
