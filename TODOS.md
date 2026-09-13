# TODOS

Outstanding work captured during planning. Pull from this list before starting a new
focused PR; cross items off when shipped.

Organised by component, then by priority (P0 at the top). P0 blocks the next release, P1 should
land this cycle, P2 is important once P0/P1 are clear, P3 waits on adoption or usage data, P4 is
someday.

## Cards

## Sync

### Server-authored DOM ops as a fast path

**What:** For writes whose effect on the DOM is known and small — a card moving column, a counter
changing — broadcast the operation itself rather than a signal, and let the client apply it without
refetching.

**Why:** `PER_COLUMN_LIMIT` is the argument. A card moving into a full column pushes one out, and
the client cannot know which without asking. But most writes are not that, and for those the
refetch is a whole rendered board to move one node.

**Pros:** Removes the refetch from the common path entirely. The stream already stores a payload
per entry, so the transport exists.

**Cons:** Two code paths that must agree about what a write does to a page, and the failure mode
when they disagree is a board that looks right and is wrong. Every op needs a matching "and if you
cannot apply it, refetch" fallback, which is the current behaviour anyway — so the fast path has to
be clearly worth its own existence.

**Context:** Deferred, not excluded, in the sync plan. `Sync::Buffer::Entry#payload` already carries
`type`, `id`, `operation` and `actor_id`.

**Effort:** L
**Priority:** P4
**Depends on:** Evidence that refetch volume is actually a problem — the client-side floor
(`Sequencer#minIntervalMs`) took the measured worst case from ten refetches to four.

**Status (reviewed, not started).** The gate is further away than when this was written, not
closer. Shared fragments now mean N tabs in one browser cost one fetch between them rather than N,
on top of the floor already taking ten to four. Building a second code path that must agree with
the first — where the failure mode is a board that looks right and is wrong — against a gate that
keeps receding is the wrong trade. Revisit if refetch volume shows up in a real profile, which
needs production traffic that does not exist yet.

### Fractional indexing for manual card order

**What:** When cards become manually orderable within a column, store a fractional position rather
than an integer rank, so an insert touches one row.

**Why:** The board orders by `created_at: :desc` today, so there is no ordering to conflict over.
The moment there is, integer ranks mean a drag rewrites every row below the insertion point — which
is both a wide write and a guaranteed conflict between two people dragging at once.

**Pros:** An insert is one row and one signal. Two concurrent inserts in the same place produce
different keys rather than a lost update.

**Cons:** Keys grow under repeated inserts at the same point and need occasional rebalancing. Adds
a column and a comparison rule.

**Context:** `CardsController#kanban_columns_for` orders by `created_at: :desc`. Nothing manual
exists yet, so this is a note for whoever adds it, not work to schedule.

**Effort:** M
**Priority:** P4
**Depends on:** Manual ordering being a feature at all.

**Status (reviewed, not started).** Still a note rather than work, and deliberately so. There is no
manual ordering to make fractional — the board orders by `created_at: :desc` — so building this
would mean inventing the feature it is advice about. It stays here for whoever adds that feature,
which is what it was written to be.

## Models

## Completed

### Scope `CardsController#collection` to cards visible to the current user

Shipped. `collection` is `Card.visible_to(Current.user)`, and `Card.visible_to` is the scope the
whole sync layer's stream naming is derived from — `Sync::Streams` is written as its exact dual and
tested against it directly, so a card is published to precisely the people the scope would let read
it. The orphan case the entry called a product decision was settled as creator-or-assignee.

### The `type` x `state` graph hazard

Shipped as T20 of the real-time sync work. Each card type has its own state graph, so changing type
could leave a card in a state its new workflow had no entry for — every permitted-set lookup then
returned empty and the card became permanently immovable, with nothing raised or logged.
`Card#type_supports_state` rejects the change while the type is actually moving.

### Extending sync to organisations and projects

Shipped as T19. Both are `Syncable` and signal on streams of their own (`org:<id>`, `project:<id>`)
rather than fanning out through the cards they contain — an organisation with ten thousand cards
would otherwise pay ten thousand stream entries to change one word.

### Remove the N+1 on `current_state` in card lists

Done. `ModelConcerns::Stateful` gained a `with_current_state` scope that LEFT JOINs the most-recent
transition and selects it as `preloaded_current_state`, and `current_state` reads that alias when a
relation selected one. `ControllerConcerns::CardTabs` adds the scope, so the dashboard and the
org/project card lists render in a fixed number of queries.

The Kanban's `kanban_state` alias was renamed to the same constant and `Kanban::Board` now reads
`current_state` like everything else, so there is one alias and one reader rather than two.

Guarded by `HomeControllerTest#test_the_dashboard_costs_the_same_number_of_queries...`, which
asserts the shape (same count at 1 card and at 5) rather than a fixed number.

### Convert remaining model-validation messages to locale keys

Already done — the entry's premise ("other models likely still inline strings") was a guess, and
verifying it found nothing to sweep. Every `errors.add` in `app/` passes a symbol:

- `Card#type` `:unsupported_state`, `#organisation_id` `:unauthorised`,
  `#project` `:requires_organisation` / `:organisation_mismatch`
- `Stateful#state` `:unreachable`
- `Crud` `:moved_by_someone_else`

All six resolve in `config/locales/en.yml`. No inline flash message strings (the only `flash[]`
writes are a development-only OTP code), and no `message:` options anywhere in `app/`.

### Project scoping on the Kanban (`?project_id=`)

Done, as D2 chose: optional, with the global board still the default. `?project_id=` narrows
`board_scope`; the picker in the nav lists every project in the viewer's organisations and marks
the current one. Phase links carry the filter, so switching phase does not widen the board behind
you.

An unknown or forbidden id falls back to the whole board rather than 404ing — the parameter is a
filter, and a deleted project or a stale bookmark should not cost someone their board. The picker
shows "All projects" as current in that case, so the page still says what it is showing.

Links rather than a `<select>`, matching the phase nav above it and needing no JavaScript. A
select plus an auto-submitting form is the right shape once one organisation carries more projects
than fit on a row; nothing does yet.

### One WebSocket per browser, not one per tab

Done, by routing `<sync-presence>` through leader election rather than the SharedWorker the entry
offered as the alternative. Two facts settled the fork:

- Action Cable connects lazily. `ensureActiveConnection` fires from `subscriptions.add` and nowhere
  else, so a tab that subscribes to nothing opens no WebSocket. `<sync-stream>` was already a
  follower in duplicate tabs; presence was the only thing still holding a socket open in each.
- The entry's stated Con — "presence is per-connection by design" — does not bite. The roster
  de-duplicates by user, so counting browsers instead of tabs renders identically, and the
  heartbeat is server-side `periodically`, so a backgrounded leader cannot let anyone age out.

The one thing it did need beyond wiring: a tab that opens *after* the last broadcast holds no
subscription to ask with, so `Leader` gained a `hello`/replay of its last message. Gap detection
covers everything after you start listening; nothing covered what happened before.

Verified in real Chromium, two tabs in one browser context: the second renders the roster, two
locks are held (board and presence, one each), and the roster still says one person.

### Share one fetched fragment across tabs

Done. The leader publishes the fragment it rendered; a follower takes it when the URL matches
instead of asking the server for a byte-identical answer.

The entry asked for the ordering argument to be re-made rather than assumed, so: sequencer.js's
rule is that an id is only ever adopted for content this tab actually rendered. A pushed fragment
keeps that — `heads` and `html` travel together exactly as they do out of a fetch, and the
sequencer still morphs before it adopts. What needed checking was that the HTML is the HTML this
tab would have asked for. Same browser already means same session and same viewer, so the URL is
the only variable left, and two board tabs on different phases share a subscription (and therefore
a leader) while needing entirely different fragments. Mismatches are dropped.

The fallback is the existing path rather than new machinery: a follower waits 150ms for a fragment
and otherwise fetches. A silent leader, a failed fetch, a tab that died mid-flight all land in the
same place, so there is nothing to starve on and no liveness protocol to get wrong. A leader also
publishes only after its own morph succeeded, so it never recommends a render it could not use.

### Soft-lock UI for fields someone else is editing

Done. `Sync::Lock` (the expiring-set primitive presence uses), `Sync::LockChannel`, and a
`<sync-locks>` element that claims a field on focus, releases it on blur, refreshes while you stay
in it, and marks the labels of fields other people hold.

The entry's own Con was that a lock is decoration and decoration has to earn its complexity. It
earns it on the row of the conflict table nothing else covers: baseline diffing already protects
two people editing *different* fields, and has nothing to say when they want the same one. That
still resolves last-write-wins — this only makes it visible first.

Advisory throughout, exactly as the entry demanded. No controller consults a lock, nothing is
disabled, no submit is blocked, and the marker sits on the label rather than the control so it
cannot read as "you may not type here".

Keyed on the person rather than the connection, so a second tab never locks you out of a field you
already hold. A closing tab releases everything it held instead of waiting out the TTL, because a
closed tab blurs nothing and a stale lock is worse than no lock.
