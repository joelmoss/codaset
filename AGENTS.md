Use `bin/dev` for Rails, including `bin/dev test`. While you work, run `bin/check --changed <paths>`
with the paths you changed: it corrects their style and runs the tests likely to notice. Before you
commit, run `bin/check` once: it runs every check and test suite in turn.
To look at a page, use `bin/dev shot <path>`, which signs in and needs no server. Don't script a
sign-in of your own.
System tests need Playwright's browser: `node_modules/.bin/playwright install chromium`.

Use a command when a write needs rules, locks, history or protection from concurrent edits.
An ordinary save is enough for a simple create or rename.

Read the relevant reference: [workflow](WORKFLOW.md), [sync](docs/sync.md), [design](DESIGN.md)
or [local setup](README.md). [Decisions](docs/adr/) explain the tradeoffs.

## Agent skills

### Issue tracker

Codaset is the only tracker: cards such as `CODA-12`, through the `codaset` CLI. Before you read, create,
claim or close one, or name one in a commit or pull request, read `docs/agents/issue-tracker.md`.
Merging a pull request doesn't close its card: close each one it names, as that file describes.

### Triage labels

Statuses and types stand in for labels. See `docs/agents/triage-labels.md`.

### Domain docs

Before exploring domain behaviour, follow `docs/agents/domain.md`.
