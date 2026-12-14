# AGENTS.md

Instructions for any coding agent in this repository. `CLAUDE.md` is a symlink to this file, so
every agent reads the same rules. When you are corrected, or learn a rule that will matter again,
propose an edit here (or a `Codaset/*` cop, when a tool can check the rule) rather than keeping it
in an agent's private memory.

## Commands

**Use `bin/dev` in place of `bin/rails` for everything.** It starts the checkout's own
`redis-server` on `tmp/redis.sock` (`brew install redis`), exports `REDIS_URL` and loads
`.env.local`, then runs `bin/rails` with your arguments. Without it, Action Cable, Sidekiq and
`Sync::Store` fall back to `localhost:6379`, a different Redis from the server's, and broadcasts
silently go nowhere.

| Task | Command |
| --- | --- |
| Install and start (`--reset` recreates the DB) | `bin/setup` |
| Dev server (Rails + Caddy HTTPS) | `bin/dev` |
| Console / runner / migrations | `bin/dev console` / `bin/dev runner '…'` / `bin/dev db:migrate` |
| Tests: all / one file / by name | `bin/dev test` / `bin/dev test file.rb` / `… -n /name/` |
| JS tests | `bun test` |
| System tests (two real browsers) | `bin/dev test:system` |
| Lint, with fixes | `bin/rubocop -A` |
| Security | `bin/bundler-audit`, `bin/brakeman` |
| Everything CI runs | `bin/ci` |
| Reset and reseed the DB | `bin/dev db:reset` / `bin/dev db:seed:replant` |
| Export real tickets for the seeds | `bin/dev seeds:export` (sources in `db/seeds/sources.yml`) |

**Seeds**: a made-up QA set plus exported real tickets (gitignored, in `db/seeds/real/`).
`SEEDS=synthetic` or `SEEDS=real` loads only one; see `db/seeds.rb`.

### Tests

- **The app's routes exist only when `WIP` is set** (`config/routes.rb`). `bin/dev test` gets it
  from `.env.local`; a bare `bin/rails test` does not, because Dotenv skips that file in tests, and
  dies with about 100 `NoMethodError`s on route helpers. `bin/ci` sets `WIP=1` itself.
- **In a sandbox that blocks Unix sockets**, run `PARALLEL_WORKERS=1 bin/dev test`: parallel
  workers talk over DRb sockets and abort with `Operation not permitted - connect(2)`. Run
  `bun test` outside the sandbox: it fails with "the proscenium daemon exited with status 1",
  which looks like a broken Rails boot and is not.
- **System tests are not in `bin/ci`**; `test/application_system_test_case.rb` explains their
  setup. When bumping Playwright, bump the npm package and the gem together (see the Gemfile).
- **If a system test run dies before its teardown**, every later test class fails at fixture load
  with `Foreign key violations found in your fixture data`. It is not your change: run
  `RAILS_ENV=test bin/rails db:test:prepare`.

### The dev app in a browser

- The main checkout serves `https://codaset.localhost`, a worktree `https://<dir>.localhost`.
- Sign in yourself there with a seed email (`margaret.hamilton@codaset.dev`) at `/session/new`;
  development prefills the pass code. Never do this with a real account or host.
- On the maintainer's machine, a dev server an agent starts cannot reach the database until
  Postgres.app's permission dialog is approved ("Postgres.app failed to verify 'trust'
  authentication"). Ask for that approval first.
- Mail is caught at `/letter_thief`; `/demo` exists in development only.

**An edit to `Workflow::Template` reaches workflows only through `bin/rails
workflows:sync_templates`**, which every deploy runs after migrations (`.hatchbox/post-deploy`).

## Stack

- **Ruby 4, Rails 8.1, PostgreSQL** (exact versions in `.ruby-version` and `Gemfile.lock`).
  Primary keys default to UUID v7 through `config/initializers/uuid_v7_defaults.rb`, so
  migrations don't repeat `id: :uuid`.
- **Sidekiq and Redis** for jobs: inside Puma in development, so `bin/dev` is the only process,
  and a separate `bin/jobs` in production. Action Cable uses Redis, and its `test` adapter in
  tests. The cache is `:memory_store` in development, `:null_store` in tests and Solid Cache in
  production.
- **Phlex views, no ERB.** `cards#index` renders `Views::Cards::Index`; a view reads controller
  instance variables it declares with `controller_variable :name`. Reusable UI lives in
  `app/components/`.
- **Proscenium** for assets, bundled by bun, with CSS modules. A component is a directory,
  `app/components/<namespace>/<name>/`, holding `ns.rb`, `ns.module.css`, `ns.js` and
  `ns.test.js`; the directory is the class, so it renders as `Components::Card::List.new(...)`.
- **Passwordless sign-in**: a magic link and a 6-digit code (`OneTimePasscode`). `Current.user`
  and `Current.session` hold the request's user; a controller opts out with
  `allow_unauthenticated_access`.
- **Tests**: minitest with maxitest, YAML fixtures, and `with_model` for testing concerns.

## Architecture

`CONTEXT.md` defines the domain's words, `WORKFLOW.md` describes how the card workflow behaves,
and `docs/adr/` records why. Read the ones that touch your change.

**Domain.** `User` ↔ `OrganisationMembership` ↔ `Organisation` → `Project` → `Card`. Every user
owns a personal organisation, created with them, which cannot be renamed or destroyed. Every card
belongs to one organisation, fixed at creation, and optionally to one of its projects. Access is
enforced by looking records up through `Current.user.organisations`, so another organisation's
record is a 404.

**A card's position is a status of a workflow** owned by its organisation, and is event-sourced
(`app/models/concerns/stateful.rb`; read its docs first): each move appends to `transitions`, and
the `most_recent` row is current. `record_transition!` skips the graph check, for system moves
only. Closing is separate from position: a closed card keeps its status and records an outcome.

**Only `Workflow::Rules` decides whether a move is allowed**, on the server (ADR 0003). Every move,
close, reopen, relocation, assignment and undo goes through a command in `app/commands/card/` that
asks it; never set a position with `state=` or `transition_to!` from a controller. Statuses,
outcomes, roles and workflows are archived, never destroyed, because history refers to them.

**Controllers** get the REST actions from `ControllerConcerns::Crud` and declare `collection`,
`creatable_params` and `updatable_params`; `params[:validate_only]` validates without saving.

**Real-time sync.** Read `docs/realtime-sync-plan.md` before changing anything under
`app/{components,models,channels}/sync/`. A write broadcasts a small signal, and each client
refetches its own render of the page (`sync_fragment=1`) and morphs it in. The invariant: a client
adopts a stream id only from a fragment it rendered, and only after the morph succeeded. Field
locks (`Sync::Lock`, `<sync-locks>`) are advisory only.

## Coding standards

Run `bin/rubocop -A` before you finish. RuboCop and the project's `Codaset/*` cops
(`lib/rubocop/cop/codaset/`) enforce the mechanical rules, and disabling one inline needs a reason
a reviewer accepts. The one agents trip over most: no `unless`, no `and`/`or`/`not`, and no
numbered block parameters. Use `if` with a positively named condition, `&&`/`||`/`!`, and named
parameters or `it`. The rest of this section is judgement a reviewer applies.

### Ruby

- **Modern Ruby where it reads better**: hash value shorthand, pattern matching over nested
  conditionals, endless methods for one-expression methods only.
- **Comments fill the line length**, about 99 characters, not 80.
- **A non-trivial shared module or class gets a docstring**; Stateful sets the bar.

### Writes

- **Use a command when a write needs more than a save**: when it must check workflow rules, take
  locks, record history, or change only some fields of a record others may be editing. A command
  is one `ApplicationCommand` per action, in `app/commands/`, and changes only the fields it names.
  Creating a record or renaming a simple one, such as a project, is an ordinary save through Crud.
- **Every write that touches a card joins the one lock order** (ADR 0005): workflows → projects →
  statuses → cards, by id, through `lock_in_order!`. Ask of each new write path:
  - What can change between its read and its write? It re-reads under the locks, not before them.
  - Does it change a card's position, closure or project? It goes through the transition write or
    a `CardEvent`, so `history_seq` moves and a stale Undo is refused.
  - Does an association option (`dependent: :nullify`, `:delete_all`) write card rows for it? Make
    the write a command and have the association restrict, as `Project`'s `has_many :cards` does.
- **`Card::Move#renumber` writes sibling cards without their row locks**, which is safe only while
  every writer of a column holds its status lock first. A new path that writes `board_position`
  must hold it too.
- **A new write reaches the right real-time streams**: the pages that show what it changed hear
  about it through a stream they already subscribe to.

### Messages and views

- **Messages live in `config/locales/en.yml`**, referred to by key (flashes, refusal reasons,
  warnings, validation errors, mailer subjects). Tests assert the key, not the wording.
- **Call Rails helpers through `view_context`** (`view_context.card_path(card)`), not `helpers`.
- **Don't coin `pui-*` names**: `pui-` belongs to Proscenium UI. Selecting its custom elements
  (`pui-dropdown-container`) is fine; use a CSS module class for your own.
- **Nest CSS where it helps**: group a component's states, variants and `@media` overrides under
  `&`. Keep independent sibling classes flat.

## Agent skills

The `mattpocock-skills` engineering skills read their settings from `docs/agents/`: issues go to
GitHub Issues on `joelmoss/codaset` via `gh` (`issue-tracker.md`), triage labels are in
`triage-labels.md`, and domain docs are `CONTEXT.md` and `docs/adr/` (`domain.md`). `TODOS.md` is
the older backlog for people; `docs/realtime-sync-plan.md` sends deferred sync work there.
