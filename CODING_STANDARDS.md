# Coding standards

The judgement calls a reviewer applies to a diff. Mechanical rules are RuboCop cops instead
(`.rubocop.yml`, and the `Codaset/*` cops in `lib/rubocop/cop/codaset/`): an inline disable of
one of those cops needs a reason a reviewer agrees with.

## Writes

- **Every write is a command** (ADR 0003): one `ApplicationCommand` per action, changing only the
  fields it names. A controller that saves a model from `params` is a finding.
- **Every write that touches a card joins the one lock order** (ADR 0005): workflows → projects →
  statuses → cards, by id, through `lock_in_order!` / `LockOrder`. Ask of each new write path:
  - What can change between its read and its write? It re-reads under the locks, not before them.
  - Does it change a card's position, closure or project? It goes through the transition write or
    a `CardEvent`, so `history_seq` moves and a stale Undo is refused.
  - Does a Rails association option write card rows for it — `dependent: :nullify`,
    `dependent: :delete_all`? Those are bulk writes no cop sees, past the locks and the history.
    Make the write a command and have the association restrict, as `Project`'s `has_many :cards`
    does for Projects::Destroy.
- **`Card::Move#renumber` writes sibling cards without their row locks.** That is safe only while
  every writer of a column holds its status lock first. A new path that writes `board_position`
  must hold it too.
- **A new write reaches the right real-time streams** (docs/realtime-sync-plan.md): the pages
  that render what it changed must hear it, through a stream they already subscribe to.

## Messages and tests

- **Messages live in `config/locales/en.yml`**: flash notices and alerts, refusal reasons, warnings
  and validation errors, referred to by key.
- **Tests assert the key, not the wording**: `result.reason`, `result.warnings`, `errors.added?`,
  or `I18n.t(key)` for a flash. A test that pins a sentence breaks on a copy edit and proves
  nothing about behaviour.
- **Test behaviour where it lives.** A dependency's own suite covers its behaviour; this app
  tests only its wiring, one test per integration point.

## Views and CSS

- **Phlex prose**: consecutive `plain` calls with no element between them collapse into one
  heredoc.
- **CSS nesting** where it groups a component's states and variants under `&`; independent
  sibling classes stay flat.
