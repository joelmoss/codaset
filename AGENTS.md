Use `bin/dev` for Rails, including `bin/dev test`.
Pass only changed Ruby files to `bin/rubocop -A`. Run `bun test` for the code you touch.

Use a command when a write needs rules, locks, history or protection from concurrent edits.
An ordinary save is enough for a simple create or rename.

Read the relevant reference: [workflow](WORKFLOW.md), [sync](docs/sync.md), [design](DESIGN.md)
or [local setup](README.md). [Decisions](docs/adr/) explain the tradeoffs.

## Agent skills

### Issue tracker

Use GitHub Issues by default. See `docs/agents/issue-tracker.md`.

### Triage labels

Use the five canonical triage labels. See `docs/agents/triage-labels.md`.

### Domain docs

Single context with a root glossary and ADRs. See `docs/agents/domain.md`.
