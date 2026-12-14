# AGENTS.md

Instructions for any coding agent working in this repository, and the one place they live. Agents
that read `AGENTS.md` read this file directly; Claude Code reads it through `CLAUDE.md`, which
only imports it. Keep `CLAUDE.md` as that one import line.

**When you are corrected, or learn a rule that will matter again, propose an edit to this file**
(or a `Codaset/*` cop, when a tool can check the rule) rather than keeping it in an agent's
private memory. A rule only some agents can see is a rule the others break.

## Commands

**`bin/dev` is the development entrypoint — use it in place of `bin/rails` for everything.** It
starts the checkout's own native `redis-server` on `tmp/redis.sock` (needs `brew install redis`;
no Docker), exports `REDIS_URL`, and loads `.env.local` before exec'ing `bin/rails` with whatever
you passed. A `REDIS_URL` in the shell or an env file overrides it. Skip it and Action
Cable, Sidekiq and `Sync::Store` fall back to `localhost:6379` — a *different* Redis than the
server — so broadcasts go nowhere, silently. `bin/rails` warns when you bypass it.

| Task | Command |
| --- | --- |
| Install + prepare DB + start dev server | `bin/setup` |
| Start dev server (Rails + Caddy HTTPS via `rails_caddy_dev`) | `bin/dev` |
| Rails console / runner / migrations | `bin/dev console` / `bin/dev runner '…'` / `bin/dev db:migrate` |
| Run full test suite | `bin/dev test` |
| Run JS tests | `bun test` |
| Run system tests (two real browsers) | `bin/dev test:system` |
| Run a single file | `bin/dev test test/models/concerns/stateful_test.rb` |
| Run a single test by name | `bin/dev test path/to/file.rb -n /pattern/` |
| Lint | `bin/rubocop` |
| Auto-correct lint | `bin/rubocop -A` |
| Security: gem audit | `bin/bundler-audit` |
| Security: code analysis | `bin/brakeman` |
| Full CI (setup + rubocop + audits + tests + seed replant) | `bin/ci` |
| Reset + reseed DB | `bin/dev db:reset` / `bin/dev db:seed:replant` |
| Export real tickets for the seeds | `bin/dev seeds:export` (sources in `db/seeds/sources.yml`) |
| Standalone Sidekiq worker (production shape; not needed in dev) | `bin/jobs` |

`bin/setup` accepts `--reset` (drop+recreate DB) and `--skip-server` (don't `exec bin/dev` after).

**Seeds come in two sets** (`db/seeds.rb`): a made-up set shaped for QA (`db/seeds/synthetic.rb`),
and a real set of tickets exported from real projects, one gitignored JSON file per source in
`db/seeds/real/`, loaded by `Seeds::Source`. `db:seed` loads both and skips a source with no file,
so CI and fresh clones get the made-up set alone; `SEEDS=synthetic` or `SEEDS=real` picks one.

**Background jobs need no second process in development.** Sidekiq runs embedded inside Puma
(`config/puma.rb`), and development uses the `:sidekiq` queue adapter like production does, so
`bin/dev` alone gives you the real adapter. `bin/jobs` is for production, where jobs and requests
scale separately.

`bin/ci` calls `env WIP=1 bin/rails test` rather than `bin/dev test`: CI has no `.env.local` and no
Redis, and the suite needs neither of those (Action Cable uses the `test` adapter and `Sync::Store`
the memory adapter) — but it **does** need `WIP`, because the whole authenticated app is behind
`if ENV.key?('WIP')` in `routes.rb`. Without it every route helper is undefined and the run dies
with ~100 NoMethodErrors that read like a broken app rather than a missing flag.

Locally, prefer `bin/dev test`, which supplies `WIP` from `.env.local` — Dotenv skips that file in
the test environment, so a bare `bin/rails test` misses it.

**In a sandbox that blocks Unix sockets**, two things fail with errors that read like something
else:

- Parallel tests open a DRb socket per worker and abort with `Operation not permitted -
  connect(2)`. Run with `PARALLEL_WORKERS=1 bin/dev test`.
- `bun test` boots the Proscenium daemon, which binds `tmp/proscenium/<dir>/d.sock`. Blocked, it
  fails as "the proscenium daemon exited with status 1 before its socket accepted a connection",
  which looks like a broken Rails boot and is not. Run `bun test` outside the sandbox.

**System tests are out of `bin/ci` on purpose** (`config/ci.rb` has the step commented, with the
reason). They drive two real Chromium browsers over a real WebSocket, so they set
`CABLE_ADAPTER=async` — `config/cable.yml`'s `test` adapter records broadcasts for
`assert_broadcasts` and does not deliver them — run unparallelised, and use
`use_transactional_tests = false`, because the Puma thread serving the browser cannot see the
test's transaction. The `playwright` npm devDependency and the `playwright-ruby-client` gem are
pinned to matching versions, currently 1.65: the gem drives the CLI and the CLI decides which
Chromium build it wants. Bump both together, then run
`./node_modules/.bin/playwright install chromium` — a skew between them fails at driver launch, and
a missing browser build fails on the first `visit`.

**A system test run that dies before its teardown poisons the test database.** Nothing rolls back,
so cleanup is the `teardown` in `test/application_system_test_case.rb`; a run that is interrupted
or crashes leaves stray rows behind. Every later test class then errors at fixture load with
`Foreign key violations found in your fixture data`, including classes you did not touch. It is
not your change: run `RAILS_ENV=test bin/rails db:test:prepare` and run the tests again.

Dev mail is intercepted by `letter_thief` and viewable at `/letter_thief`. A demo route mounts at
`/demo` in development only.

**Using the dev app in a browser.** `rails_caddy_dev` names the host after the checkout's
directory: the main checkout serves `https://codaset.localhost`, and a worktree serves
`https://<worktree-dir>.localhost`, with its own `public/` files. To sign in, enter a seed user's
email (such as `margaret.hamilton@codaset.dev`) at `/session/new`; development prefills the
6-digit pass code, so submit it yourself rather than asking for help. Do this only on `*.localhost`
with seed accounts. On the maintainer's machine, a dev server an agent starts cannot reach the
database until Postgres.app's permission dialog is approved: every DB-backed page fails with
"Postgres.app failed to verify 'trust' authentication" until then, so ask for that approval first.
`.claude/launch.json` holds only the main checkout's entry; a worktree preview needs a temporary
one.

**Every deploy must run `bin/rails workflows:sync_templates`, after migrations.** Editing a
definition in `Workflow::Template` changes no workflow by itself: the task applies each definition
to Codaset's template workflow as a new version, which every organisation's linked copy is then
offered, and does nothing when they already match, so it is safe to run on every deploy.
`bin/docker-entrypoint` runs it after `db:prepare`, and the seeds run it. Production deploys
through Hatchbox (CI's `deploy` job calls its webhook), and this repo holds no release step for it
— only `.hatchbox/pre-build`, which installs JS dependencies before the build — so the task has
to be added on the Hatchbox side, to run after migrations.

## Health Stack

- lint: bin/rubocop
- audit: bin/bundler-audit

## Stack

* **Ruby 4 / Rails 8.1 / PostgreSQL** (exact versions in `.ruby-version` and `Gemfile.lock`).
  Schema defaults all primary keys to UUID v7 (`uuidv7()` Postgres function). The default is
  applied by `config/initializers/uuid_v7_defaults.rb`, which patches
  `SchemaStatements#create_table` / `add_reference` so migrations don't have to repeat
  `id: :uuid, default: -> { "uuidv7()" }`.
* **Sidekiq + Redis** for background jobs, with the `:sidekiq` queue adapter in development and
  production: embedded in Puma in development, a separate `bin/jobs` worker in production. Action
  Cable uses `redis` in development and production, and the `test` adapter in tests. Cache is
  `:memory_store` in dev, `:null_store` in test — no Solid adapters. Single Postgres DB per
  environment.
* **Phlex + Phlexible** for views. **No ERB.** Views are Ruby classes in `app/views/<controller>/`,
  and controllers auto-render via `Phlexible::Rails::ActionController::ImplicitRender`. Reusable UI
  lives under `app/components/<component>/`. `layout false` is set globally on
  `ApplicationController`; layout composition is handled by `Phlexible::Rails::AutoLayout`.
* **Proscenium** for assets, with sideloaded CSS modules. Bundling is JS-side via **bun**.
  Components follow a **zeitwerk nsfile convention**: each component lives in
  `app/components/<namespace>/<name>/` and colocates `ns.rb`, `ns.module.css`, `ns.js`, and
  `ns.test.js`. The directory itself is the namespace, so the Ruby class is `Components::Foo::Bar`
  (no `::Component` suffix) and render calls look like `render Components::Card::List.new(...)`.
* **Auth is passwordless** — magic link + 6-digit OTP, delivered via mailer
  (`OneTimePasscode.generate_for`). Sessions live in `sessions` table. `Current.session` /
  `Current.user` are `ActiveSupport::CurrentAttributes`. The `Authentication` concern is included
  in `ApplicationController`; controllers opt out with `allow_unauthenticated_access`.
* **Every user owns an organisation** — `User` creates a `personal` `Organisation` and its
  membership on create, so there is no such thing as a user with no organisation, and no such
  thing as a card without one (`cards.organisation_id` is `NOT NULL`). A personal organisation
  takes projects, workflows and a board like any other; what it cannot do is be renamed, be
  destroyed, or have its `personal` flag changed. A card's organisation is fixed at creation —
  cards move between the projects of their own organisation, never between organisations.
* **Tests** — minitest + maxitest, parallelized at the worker count. `with_model` for throwaway
  models (use it when testing concerns), plain Rails YAML fixtures in `test/fixtures/` (loaded via
  `fixtures :all`). Capybara is available for system tests.

## Architecture

### Domain model

`User` ↔ `OrganisationMembership` ↔ `Organisation` → `Project` → `Card`. Membership is enforced as
a controller-level redirect, not at the model layer. Cards optionally belong to a project.

### Stateful concern (event-sourced state machine)

`app/models/concerns/stateful.rb` adds a state machine that **doesn't store state on the model
row**. Every transition is appended to the polymorphic `transitions` table; the row flagged
`most_recent: true` defines `current_state`, falling back to `initial_state` when no transitions
exist. Read its module-level docs before using or extending it — the design intent (audit trail,
frozen graph, `:any` wildcard, opaque `metadata` jsonb) is documented inline.

A host whose graph or starting state depends on the record overrides `resolved_state_graph` and
`initial_state` (Card builds both from its workflow). `record_transition!` writes a row *without*
consulting the graph, for system actions that must succeed regardless — moving a card whose project
changed onto a workflow it can be on. `record_initial_transition!` writes a record's first row from
its own `after_create`, without the lock that would reload it mid-save.

### Card workflow

See `WORKFLOW.md` for behaviour, `CONTEXT.md` for the words, and ADR 0004 for why. A card's position
is one **status** of a **workflow** owned by its organisation, stored as the status id in
`transitions.to_state`; every card records its starting status when created. Each status has one of
five fixed **categories** (`triage`, `not_started`, `in_progress`, `waiting`, `done`) and may sit in
a **stage**, which only groups. Closing is orthogonal to position: a closed card keeps its status
and records an **outcome** of its workflow, and reopening changes nothing else. Card type gates
nothing.

A project uses one or more workflows and a card is on exactly one of them; a card with no project
is on one of its organisation's. A board shows one workflow; the project Overview shows its open
cards in five columns, one per category.

**Whether a move is allowed is `Workflow::Rules`' to say, and nothing else decides it.** Restricted
movement, entry rules (roles, an assignee) and card limits are judged there, on the server, and
every move, close, reopen, relocation, assignment and undo goes through a command in
`app/commands/` that asks (ADR 0003). Stateful's own graph only checks "a live status of this
card's workflow", so never write a position with `state=` or `transition_to!` from a controller.
Statuses, outcomes, roles and workflows are archived, never destroyed, because history references
them.

### CRUD controllers

`ControllerConcerns::Crud` provides a generic `index`/`show`/`new`/`create`/`edit`/`update`/
`destroy` set wired through the `responders` gem. Concrete controllers (e.g. `ProjectsController`)
just declare `creatable_params`/`updatable_params` and `collection`. `params[:validate_only]`
short-circuits create/update for client-side validation flows. `CardsController` keeps Crud's
`update` for its responses only: a saved card is written by its commands (`app/commands/card/`,
ADR 0003), the form's fields by `Card::Edit`.

### View resolution

`ApplicationController#phlex_view_path` maps `controller_path/action_name` → `views/.../action`,
so `cards#index` renders `Views::Cards::Index`. View classes inherit from `Views::Application`,
which mixes in Proscenium asset sideloading + CSS modules + Phlexible's auto-layout. Controller
instance variables flow into views via `Phlexible::Rails::ControllerVariables` + the
`controller_variable :name` declaration in the view class.

### Real-time sync

Read `docs/realtime-sync-plan.md` before changing anything under `app/components/sync/`,
`app/models/sync/` or `app/channels/sync/` — the design intent is documented there and in the file
headers, and most of it is load-bearing rather than stylistic.

The shape in one paragraph: a write appends to a Redis stream and broadcasts a tiny **signal**, and
every client refetches **its own** render of the same action with `sync_fragment=1` and morphs it in.
Nothing broadcasts HTML except the lock roster, which is viewer-independent by construction. The one invariant everything rests on: a client adopts a stream
id only from a fragment it actually rendered, and only after the morph succeeded.

Per-browser rather than per-tab, via `runtime/leader.js` and the Web Locks API: one tab holds each
channel subscription and fans messages out over `BroadcastChannel`, and publishes the fragment it
rendered so followers on the same URL do not refetch. A duplicate tab therefore holds no
subscription and opens no WebSocket at all. Election is keyed on the subscription params, so a board
tab and a card tab never share a leader.

`Sync::Lock` and `<sync-locks>` mark fields somebody else is editing. **Advisory only** — no
controller consults a lock, nothing is disabled, and the marker sits on the label rather than the
control so it cannot read as "you may not type here".

## Coding standards

Mechanical rules are RuboCop cops, not prose: `.rubocop.yml` (`TargetRubyVersion: 4.0`, line
length `Max: 100`) and the project's own `Codaset/*` cops in `lib/rubocop/cop/codaset/`. Run
`bin/rubocop` and it will tell you about them; an inline disable of one of those cops needs a
reason a reviewer agrees with. The cops most likely to surprise you:

- Every Ruby file starts with `# frozen_string_literal: true`. `'plain'.freeze` is still
  redundant, but an interpolated constant needs `.freeze` (`Style/MutableConstant`).
- No `unless`, no `and`/`or`/`not`, and no numbered block parameters (`Style/DisableSyntax`). Use
  `if` with a positively named flag or a restructured condition, `&&`/`||`/`!`, and named block
  parameters or `it`.
- In Phlex, element methods (`div { ... }`), not `tag.div`; one bare `<<~_` heredoc for prose, not
  stacked `plain` calls; a symbol key for `errors.add`, not a string.

The rest of this section is the judgement calls a reviewer applies to a diff.

### Ruby

- **Modern Ruby where it improves the code**: endless methods (`def foo = bar`) for one-expression
  readers and predicates, hash value shorthand (`{ user:, role: }`), anonymous argument and block
  forwarding, and pattern matching where it says more than nested conditionals. Card and the
  Stateful concern are reference examples. Don't squeeze a multi-statement method onto one line to
  make it endless.
- **Comments fill the line length.** Wrap comments and docstrings at about 99 characters, as code
  is, not at 80. Leave code examples inside comments as they are.
- **Docstrings on shared infrastructure.** The Documentation cop is off, but a non-trivial shared
  module or class still gets a module-level docstring; Stateful sets the bar.
- **Long methods are fine when they read well.** The Metrics cops are off.

### Writes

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

### Messages and tests

- **Messages live in `config/locales/en.yml`**: flash notices and alerts, refusal reasons, warnings,
  validation errors and mailer subjects, referred to by key. Add the locale entry first.
- **Tests assert the key, not the wording**: `result.reason`, `result.warnings`, `errors.added?`,
  or `I18n.t(key)` for a flash. A test that pins a sentence breaks on a copy edit and proves
  nothing about behaviour.
- **Test behaviour where it lives.** A dependency's own suite covers its behaviour; this app
  tests only its wiring, one test per integration point.

### Views and CSS

- **Rails helpers through `view_context`**: `view_context.card_path(card)`, not `helpers.foo` and
  not an include of a value-returning `Phlex::Rails::Helpers::*` module (the
  `Codaset/PhlexRailsHelpersInclude` cop lists the output helpers that are allowed).
- **Don't coin `pui-*` names.** `pui-` is Proscenium UI's namespace. Selecting the custom elements
  it defines (`pui-dropdown-container`) is fine; inventing a `pui-*` class is not. Use a CSS module
  class, or select the existing element by attribute or role for content that escapes the
  component, such as a popover.
- **CSS nesting** where it helps: collapse a repeated descendant prefix, and group a component's
  states, variants and `@media` overrides under `&`. Independent sibling classes stay flat, since
  they style different elements. A nesting refactor keeps selectors and source order equivalent.

## Agent skills

Configuration the `mattpocock-skills` engineering skills read. Written by `/setup-matt-pocock-skills`;
edit the files under `docs/agents/` directly rather than re-running it.

### Issue tracker

GitHub Issues on `joelmoss/codaset`, via the `gh` CLI. See `docs/agents/issue-tracker.md`.

Note `TODOS.md` is a separate, older convention and stays as it is: it holds deferred work in a
What/Why/Pros/Cons/Effort/Priority format, and `docs/realtime-sync-plan.md` instructs deferred sync
items to be written there. Agent-facing tickets go to GitHub; that file is the human backlog.

### Triage labels

The five canonical roles, each label string equal to its name. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `CONTEXT.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
