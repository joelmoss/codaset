# CLAUDE.md

This file provides shared guidance to Claude Code and Codex when working in this repository.
Claude Code reads it directly; Codex is directed here by `AGENTS.md`. Keep shared project
instructions in this file so both agents use the same guidance.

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
| Standalone Sidekiq worker (production shape; not needed in dev) | `bin/jobs` |

`bin/setup` accepts `--reset` (drop+recreate DB) and `--skip-server` (don't `exec bin/dev` after).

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

**System tests are out of `bin/ci` on purpose** (`config/ci.rb` has the step commented, with the
reason). They drive two real Chromium browsers over a real WebSocket, so they set
`CABLE_ADAPTER=async` — `config/cable.yml`'s `test` adapter records broadcasts for
`assert_broadcasts` and does not deliver them — run unparallelised, and use
`use_transactional_tests = false`, because the Puma thread serving the browser cannot see the
test's transaction. The `playwright` npm devDependency and the `playwright-ruby-client` gem are
pinned to matching versions, currently 1.64: the gem drives the CLI and the CLI decides which
Chromium build it wants. Bump both together, then run
`./node_modules/.bin/playwright install chromium` — a skew between them fails at driver launch, and
a missing browser build fails on the first `visit`.

Dev mail is intercepted by `letter_thief` and viewable at `/letter_thief`. A demo route mounts at
`/demo` in development only.

## Health Stack

- lint: bin/rubocop
- audit: bin/bundler-audit
- rails: bin/dev test
- js: bun test

`/verify` and `/ship` also run a test lane, set by `.gstack/pregate.json` as it stands on master.
gstack cannot follow Rails autoloading, and under a policy any file with no lane fails, so each
path there maps to `test/models/card_test.rb` just to give it a lane. `.gstack/always-run.json`
then widens any selection to every test, system tests included; `bin/pregate-test` runs them. Map
new top-level paths there. `.gstack/.gitignore` ignores everything, so new files need `git add -f`.

## Secret scanning

`.gstack-redact-allowlist` holds the fake Redis stream-id milliseconds used throughout the sync
tests and docs (`1757000000000`, `1757000000001`). A thirteen-digit run is E.164 phone-shaped and
credit-card-shaped, so `gstack-redact` reports every one of them as MEDIUM PII — eleven false
positives across five files, and more with every sync change. The file is newline-delimited exact
strings with **no comment support**: every non-empty line is a literal span to suppress.

```
grep -rhE "1757[0-9]{9,}" app test docs | gstack-redact --allowlist .gstack-redact-allowlist
```

**The pre-push hook does not read it.** `gstack-redact-prepush` calls the engine with
`{ repoVisibility: "private" }` and nothing else, and the only config key is `redact_prepush_hook`
(on/off), so its MEDIUM count still includes these. That is non-blocking — the hook only blocks on
HIGH — but it means "2 MEDIUM findings" on a sync push is expected noise, not something to chase.
Add new fake ids to the allowlist file so the manual scan stays honest.

## Stack

* **Ruby 4.0.3 / Rails 8.1.3 / PostgreSQL.** Schema defaults all primary keys to UUID v7
  (`uuidv7()` Postgres function). The default is applied by
  `config/initializers/uuid_v7_defaults.rb`, which patches `SchemaStatements#create_table` /
  `add_reference` so migrations don't have to repeat `id: :uuid, default: -> { "uuidv7()" }`.
* **Sidekiq + Redis** for background jobs (`config.active_job.queue_adapter = :sidekiq` in
  production; run a worker locally with `bin/jobs`). Action Cable uses `async` in development and
  `redis` in production. Cache is `:memory_store` in dev, `:null_store` in test — no Solid
  adapters. Single Postgres DB per environment.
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
  takes projects, pipelines and a board like any other; what it cannot do is be renamed, be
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

A host whose state has **more than one dimension** overrides `transition_attributes` with the
extra columns; they are written on the transition row and compared against the current one, so a
change to any of them counts as a move even when `to_state` is unchanged. `clear_pending_transition_state`
is the matching seam for clearing whatever bookkeeping that reads from. `record_transition!` writes
a row *without* consulting the graph, for system actions that must succeed regardless — draining a
deleted pipeline, resetting a card whose project changed.

**Every lane in a multi-dimensional graph must reach itself.** `transition_to!` re-checks the graph,
so without the self-edges a move that changes only the second dimension raises `InvalidTransition`.

### Card workflow

See `WORKFLOW.md`. A card's position is a **pipeline** (a row owned by a Project, editable) plus a
**lane** (fixed: `triage`, `todo`, `doing`, `done`, `paused`), stored as `transitions.pipeline_id` +
`transitions.to_state`. `triage` means no pipeline, both ways. Nothing is terminal — closing is what
finishes a card, and it is orthogonal to position: a closed card keeps its pipeline and lane, and
reopening restores them. Card type gates nothing.

The board shows **one project's** workflow, because a set of pipelines only exists in that scope.
Deleting a pipeline drains its cards to `triage` and archives it; rows are never destroyed, because
history references them.

### CRUD controllers

`ControllerConcerns::Crud` provides a generic `index`/`show`/`new`/`create`/`edit`/`update`/
`destroy` set wired through the `responders` gem. Concrete controllers (e.g. `CardsController`)
just declare `creatable_params`/`updatable_params` and `collection`. `params[:validate_only]`
short-circuits create/update for client-side validation flows.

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

## Conventions

These are enforced by `.rubocop.yml` (`TargetRubyVersion: 4.0`, `Max: 100`). Read the file —
deviations from defaults matter:

* **Every Ruby file starts with `# frozen_string_literal: true`.** The
  `Style/FrozenStringLiteralComment` cop is enabled with `EnforcedStyle: always`, so a file
  missing the magic comment is an offense — all 84 Ruby files carry it. The separate
  `StringLiteralsFrozenByDefault: true` in `AllCops` is about `.freeze` calls rather than the
  comment: `'plain'.freeze` is redundant (`Style/RedundantFreeze`), but an interpolated constant
  still needs it — `Style/MutableConstant` fires on `X = "#{Y}/z"`.
* **Disabled syntax** (`Style/DisableSyntax`): no `unless`, no `and`/`or`/`not` keywords, no
  numbered block parameters (`_1`, `_2`). Use `if` (with restructured/negated conditions or a
  positively-named flag), `&&`/`||`/`!`, and named block params or the `it` shorthand.
* **Modern Ruby syntax is the project style** — endless method definitions (`def foo = bar`),
  hash value shorthand (`{ user:, role: }`), pattern matching where it clarifies. Card and the
  Stateful concern are reference examples.
* **Phlex views use block element methods** — `div { ... }`, `h1 { card.title }`, not `tag.div(...)`.
* **Comments wrap to ~99 chars**, not 80. Match the code line-length budget.
* **Documentation cop is off**, but module/class docstrings are still expected on non-trivial
  shared infrastructure (see Stateful for the bar).
* **Metrics cop is off** — long methods are tolerated when they read well.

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
