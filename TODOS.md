# TODOs

Outstanding work captured during planning. Pull from this list before starting a new
focused PR; cross items off when shipped.

## Scope `CardsController#collection` to cards visible to the current user

**What:** Replace `def collection = Card.all` with a query that limits cards to those
the current user is authorised to see and act on.

**Why:** Today any authenticated user with an org membership can `show`, `edit`,
`update`, or `destroy` any card in the database. The Kanban makes the PATCH path
routine — every drag hits it — so the latent gap is more reachable.

**Pros:** Closes a real authorisation hole; makes all CRUD actions safe-by-construction;
controller tests in `cards_controller_test.rb` can then assert "user A cannot move
user B's card."

**Cons:** Forces a visibility-rule decision: "cards in projects in orgs I'm a member
of" + how to handle cards with no project (orphans). That's a product call.

**Context:** `Card belongs_to :project, optional: true`; `Project belongs_to
:organisation`; users have many `OrganisationMembership`. Suggested rule:
`Card.where(project_id: Current.user.projects).or(Card.where(project_id: nil))` —
the orphan case still needs a product call (likely creator-only).

**Depends on:** A product decision on orphan-card visibility.

**Source:** `/plan-eng-review` decision D4 (deferred from kanban PR).

## Project scoping on the Kanban (`?project_id=`)

**What:** Add an optional `?project_id=` parameter to `/cards` that filters the Kanban
to one project, plus a project picker in the nav.

**Why:** With more than ~3 active projects, a global board mixes cards across contexts
and becomes hard to act on. Linear, Jira, GitHub Projects all scope by project for the
same reason.

**Pros:** Familiar UX; backwards-compatible; pairs naturally with the auth-scoping TODO
above.

**Cons:** Need a "default project" UX so /cards without `?project_id=` still does
something sensible (probably: pick the user's most-recent project or land on a picker).

**Context:** D2 considered "require project_id; redirect /cards to last-used project"
and "optional with global default" — picked the latter for v1 and deferred to revisit
post-launch with usage data.

**Depends on:** Ideally lands after the auth-scoping TODO so visibility and project
filtering land in coordinated shape.

**Source:** `/plan-eng-review` decision D2 (deferred from kanban PR).

## Remove the N+1 on `current_state` in card lists

**What:** Card lists (`Components::Card::List#render_state_badge`, `Views::Cards::Show`) call
`current_state` per card, firing one `transitions` query each. Apply the same SQL alias the Kanban
already uses to fetch the most-recent state in the list query.

**Why:** Pre-existing N+1 (one transition lookup per row). Low urgency today because lists are
small, but it grows with the dashboard.

**Pros:** Removes the per-row query; the home dashboard and any card list render in a fixed number
of queries.

**Cons:** Needs a `select(... transitions.to_state AS ...)` alias on the list scope plus a reader
the badge can use, mirroring the Kanban path. Some care so `current_state`'s `initial_state`
fallback (no transitions yet) still works.

**Context:** The Kanban already solves this — see `CardsController#kanban_columns_for` aliasing
`transitions.to_state AS kanban_state` and `Kanban::Board` reading `card.kanban_state`. This change
did NOT worsen the N+1; it just leaves it where it was.

**Source:** `/plan-eng-review` TODO-1 (deferred from the per-type workflows PR).

## Convert remaining model-validation messages to locale keys

**What:** Sweep the app's model validations so every `errors.add` uses a symbol key backed by
`config/locales/en.yml`, not an inline string. The per-type workflows PR converted only the files
it touched (`Stateful#unreachable`, `Card`'s `project` messages); other models likely still inline
strings.

**Why:** House rule — error/flash messages live in locale files, and tests assert keys not text.
The codebase is currently inconsistent (some keys, some inline strings).

**Pros:** Full consistency; one place to edit/translate messages; tests assert keys.

**Cons:** App-wide grep + test updates across files unrelated to any single feature; needs en.yml
entries for each.

**Context:** Deliberately scoped to touched files in the workflows PR (decision D6) to avoid a
half-done sweep. `Card#organisation_id` already uses `:unauthorised`; follow that pattern.

**Source:** `/plan-eng-review` TODO-2 (deferred from the per-type workflows PR).
