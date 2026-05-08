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
