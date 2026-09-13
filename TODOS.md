# TODOS

Outstanding work captured during planning. Pull from this list before starting a new
focused PR; cross items off when shipped.

Organised by component, then by priority (P0 at the top). P0 blocks the next release, P1 should
land this cycle, P2 is important once P0/P1 are clear, P3 waits on adoption or usage data, P4 is
someday.

## Cards

### Remove the N+1 on `current_state` in card lists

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

**Effort:** S
**Priority:** P3
**Depends on:** None

**Source:** `/plan-eng-review` TODO-1 (deferred from the per-type workflows PR).

### Project scoping on the Kanban (`?project_id=`)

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

**Effort:** M
**Priority:** P3
**Depends on:** Ideally lands after the auth-scoping TODO so visibility and project
filtering land in coordinated shape.

**Source:** `/plan-eng-review` decision D2 (deferred from kanban PR).

## Sync

### One WebSocket per browser, not one per tab

**What:** Route `<sync-presence>` through leader election too, or move the Action Cable consumer
into a `SharedWorker`, so a browser opens one socket rather than one per tab.

**Why:** Leader election shipped for `<sync-stream>`, which collapsed ten `BoardChannel`
subscriptions to one — but `<sync-presence>` still subscribes from every tab, so every tab still
opens a WebSocket. The socket count is untouched.

**Pros:** The remaining win is the one people notice on a laptop battery. `Leader` is already built,
tested and in production use, so the presence route is the same wiring again.

**Cons:** Presence is per-connection *by design* — that is what makes a closed tab leave the room —
so a leader holding one presence connection for five tabs changes what presence means, not just how
it is plumbed. The roster dedupes by user, so the visible stack would not change, but the heartbeat
and `unsubscribed` semantics would. A `SharedWorker` avoids that entirely and is the bigger change.

**Context:** `app/components/sync/runtime/leader.js` documents both non-wins in its header.

**Effort:** M
**Priority:** P3
**Depends on:** None.

**Source:** Leader-tab election PR, "What this does not collapse".

### Share one fetched fragment across tabs

**What:** Let the leader fetch the fragment once and hand the HTML to followers, instead of every
tab fetching its own.

**Why:** Ten tabs on a board still means ten refetches and ten renders per write. The leader already
knows when to fetch; the followers are all the same viewer on the same URL, so they are asking the
server for a byte-identical answer.

**Pros:** The largest remaining multiplier, and the one that costs the *server* rather than the
client.

**Cons:** Only sound when the tabs share a URL and a viewer, so it needs a key on both and a
fallback to self-fetching when they differ. It also changes the sequencer's contract — heads
currently come off a fragment this tab parsed, and the whole ordering argument in `sequencer.js`
rests on never adopting an id the tab did not render itself. Trusting another tab's HTML is exactly
the thing that file argues against, so this needs the argument re-made rather than assumed.

**Effort:** M
**Priority:** P3
**Depends on:** None.

**Source:** Leader-tab election PR, "What this does not collapse".

### Soft-lock UI for fields someone else is editing

**What:** Claim a short-TTL lock per card field (`sync:lock:card:<uuid>`, holder keyed on user id,
not connection) while someone has it focused, and show that in the UI on other people's screens.

**Why:** Field-level baseline diffing already stops two people editing *different* fields from
clobbering each other. It cannot help when they edit the *same* field — that resolves last-write-
wins, silently. A lock makes the collision visible before it happens.

**Pros:** The store already has the expiring-set primitive presence uses
(`Sync::Store#mark`/`#members`/`#forget`), so this is a model plus some UI. Keyed on user id rather
than connection, so a second tab never locks out the first.

**Cons:** **Advisory only — the server must never reject a write to a claimed field.** Locks expire
and connections die silently, and a rejected write in an MPA means a 422 re-render: a cure worse
than the disease. Which makes the lock decoration, and decoration needs to earn its complexity.

**Context:** Protecting what you are *currently typing* is `data-sync-preserve` in
`app/components/sync/runtime/morph.js`, and that works whether or not a lock exists. The lock only
buys advance warning.

**Effort:** M
**Priority:** P3
**Depends on:** Presence (shipped).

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

## Models

### Convert remaining model-validation messages to locale keys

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

**Effort:** M
**Priority:** P3
**Depends on:** None

**Source:** `/plan-eng-review` TODO-2 (deferred from the per-type workflows PR).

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
