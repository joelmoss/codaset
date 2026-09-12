# Real-time multiplayer sync for Codaset

> Planning document — no code has been written against it yet. Nothing here is load-bearing until
> Phase 0 and the two spikes under "Known unknowns" are done.

## Context

Codaset is a classic server-rendered MPA: Phlex views, no ERB, no Turbo, no Stimulus, full page
loads for every navigation and form submit. The only dynamic interaction in the whole app is the
Kanban drag-and-drop, which optimistically moves a card in the DOM, `fetch`-PATCHes `/cards/:id`,
**discards the response**, and reverts on failure.

So two people using the board today see divergent worlds. Alice drags a card; Bob's board still
shows it in the old column until he reloads. Worse, the edit form submits *every* attribute, so Bob
saving a stale form silently clobbers Alice's concurrent edit of a different field — a real,
reachable data-loss bug, not a theoretical one.

The goal: any change by any user is reflected everywhere, for everyone, immediately — without
turning the app into an SPA.

**Is Action Cable enough?** As a transport, yes — and it is better suited than the obvious
alternatives (see below). What it does not give us is **at-least-once delivery, ordering, replay
after reconnect, or any conflict story**. A message dropped while a laptop is asleep leaves a client
silently wrong forever, and that is the failure mode people notice. Four things go on top:

1. a **monotonic id per stream**, so a client can detect that it missed something;
2. **idempotent, convergent application**, so applying twice or out of order is harmless;
3. **re-fetching authoritative server-rendered HTML** as the universal reconciliation path;
4. a **write-side conflict policy** chosen per data class.

### Why not htmx, Datastar, or SSE

Considered seriously; rejected for reasons specific to this stack, not on taste.

- **Datastar** is the closest off-the-shelf fit — server-driven, HTML over the wire, morphing built
  in, ~10KB, explicitly "let the server do the work". Its strict-CSP bundles remove the
  `unsafe-eval` problem. But its model is one long-lived SSE stream per page, and SSE is capped at
  **~6 connections per origin over HTTP/1.1**, which is brutal for a user with several tabs. It also
  pushes per connection, so every change re-renders once per viewer.
- **htmx** would give declarative swaps and an SSE extension with `Last-Event-ID` replay, but it
  wants to own forms and links app-wide, displacing the existing `proscenium-ui` `WebComponent`
  idiom. htmx 4.0 shipped in August 2026 while npm `latest` stays on 2.x until early 2027, so
  adopting now also means picking a lane.
- **SSE generally.** The often-repeated "SSE dies at N viewers on Rails" is really a property of
  `ActionController::Live`, which parks a thread per live request. Action Cable does not have that
  problem: it hijacks the socket after the 101 and runs every connection on one nio4r event loop,
  with a small worker pool only for processing messages. **A held WebSocket costs no Puma thread.**
  Falcon would solve the same problem from the other direction, but `isolation_level = :fiber`
  touches `ActiveSupport::CurrentAttributes` — which is this app's entire auth story via
  `Current.session` — and sits awkwardly beside Sidekiq. Not worth it for this feature.

**But SSE's best idea is worth stealing**: `Last-Event-ID`. That is adopted below, via Redis
Streams, over the transport we already have.

None of these frameworks addresses the conflict model, presence, or the stale-form clobber. Those
are ours under every option.

## The central design decision: broadcast signals, not HTML

The server never ships state diffs or rendered fragments. It broadcasts a tiny signal —
*"stream `cards:org:abc` is now at id `1757...-0`"* — and every client that cares re-fetches its own
authoritative HTML and morphs it into the DOM.

This buys a disproportionate amount:

- **One code path** serves live updates, reconnect recovery, gap recovery and tab wake-up.
- **Viewer-dependent rendering stays correct for free.** `Views::Cards::Show#creator_label` renders
  `'you'` when `user == Current.user`; `Card.visible_to` scopes differ per user; and
  `render_state_action` embeds `view_context.form_authenticity_token`, which is per-session and so
  can *never* be broadcast to anyone. Each client rendering as itself sidesteps all of it.
- **It dodges an unverified Proscenium risk entirely.** Broadcasting pre-rendered HTML would mean
  rendering Phlex components off-request, and it is not confirmed that
  `Proscenium::Phlex::CssModules` produces the same hashed class names outside a request. Since all
  HTML here comes from a real request, the question never arises.
- **Nothing heavy happens in the write path.** The payload is a few bytes, so publishing is inline
  in a commit hook — no Sidekiq job, and therefore no out-of-order-jobs problem.
- **Echo handling gets simple.** Re-fetching after your own write is idempotent and the morph is a
  no-op — and it is what surfaces server-side corrections (`strip_attributes` on the title, a
  concurrent move that beat yours) instead of leaving your optimistic guess on screen.

The alternative — the server authoring DOM ops (`move`, `upsert`, `remove`) per change — is faster
on the wire and materially harder to get right. `kanban_columns_for` caps each column at
`PER_COLUMN_LIMIT = 50` with a separate `total`, so a change to a column at its limit makes a
previously-invisible card visible. That is not expressible as ops; it falls back to a refetch
anyway, and forgetting the rule produces phantom-card bugs. **Start refetch-only.** Leave room in
the envelope for an `ops` array as a later, measured optimisation.

### What one change actually looks like

1. Alice drags a card to `dev:done`. The board moves it optimistically and PATCHes `/cards/:id`.
2. `Crud#update` → `card.save` → `Stateful`'s `after_save` appends the transition row → commit.
3. The commit hook `XADD`s to each affected stream and publishes `{stream, id, actor, request}`.
4. Bob's board holds an older id, sees a newer one, and schedules a refetch.
5. Bob's browser GETs the board fragment; Idiomorph merges it in under a view transition. His
   half-typed input and focus are untouched.
6. Alice refetches too — a no-op morph, unless the server corrected something.
7. Carla's laptop was asleep and missed the message. On wake, `visibilitychange` finds the socket
   stale and reconnects; `SyncChannel#subscribed` sends the stream's current last id, which is
   ahead of hers, so she refetches. **Same code path as steps 4–5.**

## Scope of this first cut

Build the complete layer; wire it to **cards only** — `cards#index` (Kanban) and `cards#show`.

Presence in v1 is the **"who's on this page" avatar stack only**. The soft-lock substrate is built
on the same store, but no per-field claim UI ships yet.

---

## Phase 0 — Three blockers, all small, all before anything else

Each silently breaks the feature and costs hours to diagnose.

1. **Action Cable origin check will reject the handshake in development.** `bin/dev` runs
   `rails_caddy_dev` — **https** on a `.localhost` host — while Rails' dev default
   `allowed_request_origins` is `[%r{http://localhost:\d+}, %r{http://127\.0\.0\.1:\d+}]` and
   `disable_request_forgery_protection` is commented out in `config/environments/development.rb`.
   The WS upgrade fails with "Request origin not allowed". Set `allowed_request_origins` to match
   the Caddy host.
2. **CSP `connect_src`.** `content_security_policy.rb` sets `default_src :self, :https` and no
   `connect_src`, so it inherits `'self' https:`. Per CSP3 `'self'` does match `wss://` on an https
   document, so it works today — but it rests entirely on that one token, since `https:` does not
   match `wss:`. Set `connect_src` explicitly.
3. **Kanban nodes have no DOM `id`.** `Components::Kanban::Board#render_card` emits only
   `data-card-id`; columns, counters and dropzones have no ids at all. Idiomorph's whole value is
   id-aware matching — without stable ids a morph destroys and recreates every card, losing focus,
   drag state and animations. `@phase` contains `:` (`deploy:staging`), legal in an HTML `id` but
   painful in a CSS selector, so slug it (`@phase.tr(':', '_')`). **Ship this edit alone first** —
   it is inert and de-risks everything downstream.

Also `bun add idiomorph` (0.8.0, public npm registry, so `.npmrc`'s `@rubygems` scope is unaffected).

## Phase 1 — Stream ids on Redis Streams (no migration)

Each stream is a Redis Stream. Every synced write does one `XADD`, whose server-generated
`<ms>-<seq>` entry id **is** the version: monotonic per stream, time-ordered, allocated by Redis.

**The refetch is the replay**, so we never read stream history — only its latest id. Retention can
be `MAXLEN ~ 1`. (Keep the Stream rather than a plain `INCR` anyway: time-ordered ids and cheap
history are exactly what a later DOM-ops fast path would want.)

```ruby
Sync::Stream.append(names, payload)  # XADD per stream, returns { name => id }
Sync::Stream.head(name)              # XREVRANGE name + - COUNT 1  =>  id or nil
```

Two rules that carry the whole correctness story:

> **Read the head id *before* querying the data you are about to render.** Then a client's held id
> is never newer than the HTML it describes. Claiming to be older costs one redundant refetch;
> claiming to be newer makes a client permanently believe it is current, with no self-correction.
> That is the one silent, unrecoverable bug in this design. Comment it where it matters.

> **If the server's head id is *lower* than the client's held id, force a refetch.** That is a
> Redis flush or restart, and without the guard those clients would sit at a high-water mark
> forever and never update again.

**The durability trade versus a Postgres counter:** `XADD` runs after commit, so a crash in the
window between commit and `XADD` loses an event. The client then stays stale until its next
reconnect or the next change to that stream — both of which heal it, since the client resyncs on
every subscription confirmation. The same window exists under any at-most-once publish. Worth the
trade, because it means **this feature needs no migration at all** — no `stream_versions` table, no
`sync_version` column, no schema change. Authoritative state stays in Postgres and is re-read on
every refetch; everything ephemeral lives in the store.

**Stream names are the dual of `Card.visible_to`** — a card publishes to exactly the streams its
permitted viewers subscribe to. Note the asymmetry that makes it correct: a card **with** an org
publishes *only* to `cards:org:<id>`, even when it has an assignee, because `visible_to` does not
grant an assignee access to an org card in an org they are not in. An org-less card publishes to the
creator's and assignee's personal streams.

| Stream | Subscribers | Carries |
| --- | --- | --- |
| `cards:org:<uuid>` | members of that org | change signals for org cards |
| `cards:user:<uuid>` | that user | change signals for their org-less cards |
| `card:<uuid>` | anyone on that card's detail page | change signals, presence, lock claims |

A write bumps every stream the record touches, using **both the old and new** values of
`organisation_id` / `project_id` so a card moving between tenants notifies both sides.

## Phase 1b — `Sync::Store` (memory + Redis adapters)

Redis is now load-bearing for stream ids, presence and locks — but `cable.yml` is `async` in dev and
`test` in test, and the cache is `memory_store` / `null_store`, so **nothing in dev or test has
Redis today** (docker-compose provides it for Sidekiq, but the suite must not require it).

```
app/models/sync/store.rb          # adapter selection via config.x.sync.store
app/models/sync/store/redis.rb    # ConnectionPool over REDIS_URL
app/models/sync/store/memory.rb   # single-process; correct for dev (async cable) and deterministic in test
```

Default `:memory` outside production. Budget ~80 lines plus one shared contract test run against
both adapters. This is real work and it is the reason presence and locks are the second-most
expensive part of the plan.

## Phase 2 — The commit trigger

New `app/models/concerns/syncable.rb`, written to the bar set by `ModelConcerns::Stateful` (module
docstring explaining intent, endless defs, no `unless`/`and`/`or`).

The subtlety worth understanding before writing it: `card.update(title:, state:)` produces **two**
write events — the card row, and the transition row `Stateful` appends in its `after_save`. Both
want to signal; the card should signal once. And a bare `card.transition_to!('dev:done')` with no
card save produces *only* the second, so `Transition` must contribute a trigger too.

**Solution: buffer inside the transaction, flush on commit.**

- `Card` registers `after_save` / `after_destroy` that add to a per-execution buffer.
- `Transition` registers `after_create` that adds its `stateable` to the same buffer.
- The buffer registers `ActiveRecord.after_all_transactions_commit` once and flushes there.

Because entries are added *inside* the transaction and merge by record key, whichever contributor
fires first creates the entry and the other merges into it. Include-order between `Stateful` and
`Syncable` in `Card` becomes irrelevant, and rollback flushes nothing —
`after_all_transactions_commit` does not run on rollback. Test that explicitly.

Merge rules: stream set → union (so an org change signals both old and new regardless of which
contributor knew); operation → `destroy` > `create` > `update`; `actor_id` → first non-nil.

Publishing is inline: the payload is a few bytes, so `ActionCable.server.broadcast` is one Redis
publish. Explicitly **do not** introduce a broadcast job.

**Files:** `app/models/concerns/syncable.rb`, `app/models/sync/buffer.rb`, `app/models/sync/stream.rb`,
`app/models/card.rb`, `app/models/transition.rb`.

## Phase 3 — Channels

`app/channels/` holds only `application_cable/connection.rb` today. Add:

- `application_cable/channel.rb` — the missing base class.
- **`ApplicationCable::Connection`**: add `identified_by :current_session` alongside `current_user`.
  Channels must set `Current.session` before touching `Card.visible_to` or any model validation, or
  `Card#organisation_id_authorised_for_current_user` silently short-circuits on `Current.user.nil?`.
  Wrap channel callbacks in a `Current.set(session:)` helper on the base class.
- **`Sync::BoardChannel`** — **takes no stream parameters.** The client cannot ask for a stream; it
  asks to be connected and the server answers with exactly the streams this user's memberships
  entitle them to. Stream authorization becomes unforgeable by construction and is re-evaluated on
  every reconnect.
- **`Sync::CardChannel`** — `Card.visible_to(current_user).find_by(id:)`, `reject` on nil.

  Rejecting **signed stream names** (the Turbo approach) is deliberate: a signed name is a bearer
  capability with no revocation, so removing someone from an org leaves their issued token working
  for the life of the page. Server-side derivation costs one indexed query per page load.

  Accepted and documented: revocation mid-connection is not noticed until the next reconnect.

On `subscribed`, transmit each stream's head id. The client resyncs on confirmation, which closes
the render→connect gap — one cheap request per page load, and a whole class of race disappears.

## Phase 4 — The client runtime

Everything native but for Idiomorph. **Put it all under `app/components/sync/`** — already covered
by `'./app/components/**/*.js'` in `0_proscenium.rb`, and `Components::Sync::Stream` being a
rendered Phlex class is what makes Sideload emit the script tag. No initializer edit, no global
entry point, and a page with no stream loads none of it. (Not `lib/` — not in the precompile Set.)

```
app/components/sync/
  runtime/    protocol.js  socket.js  sequencer.js  morph.js  writes.js  leader.js  (+ .test.js)
  stream/     ns.rb  ns.js  ns.test.js          # <sync-stream> — the entry point
  presence/   ns.rb  ns.js  ns.module.css  ns.test.js
```

`runtime/` has no `ns.rb`; if `bin/rails zeitwerk:check` objects, add an `ignore` for it.

- **`protocol.js`** — pure functions over the Action Cable v1 JSON protocol: `cableUrl`,
  `identifierFor`, frame builders, `decode`, `backoffMs`. `identifier` is an opaque *string* the
  server echoes byte-for-byte, so build it once and index subscriptions by it.
- **`socket.js`** — one `CableSocket` per tab over native `WebSocket`, subprotocols
  `['actioncable-v1-json', 'actioncable-unsupported']`. Cookies ride the same-origin upgrade
  automatically, which is how the existing `Connection#connect` finds the session. Reject
  `@rails/actioncable`: one dependency is the budget, its npm `latest` is 7.2.x against Rails 8.1
  here, and it ships a `ConnectionMonitor` we would fight.

  Staleness is checked **on demand**, not on an interval — background tabs throttle timers to
  ≥1/min, exactly when the check matters. Two missed 3-second pings means dead.
- **`morph.js`** — the Idiomorph wrapper holding all "don't clobber the user" policy. Idiomorph has
  **no** built-in permanent-node concept (that is Turbo's `data-turbo-permanent`, implemented on
  these same callbacks), so `data-sync-preserve` is ours:
  - `beforeNodeMorphed`: skip `[data-sync-preserve]`, skip `[data-sync-dirty]`, skip a focused
    control. Dirty tracking is one delegated `input` listener, cleared on the form's
    `submit`/`reset` — a field stays dirty until then, because a stale field beats an eaten keystroke.
  - `beforeNodeRemoved`: never remove `dialog[open]`.
  - `beforeAttributeUpdated`: never touch `open` on `<details>`/`<dialog>`, never `value` on the
    active element. Plus Idiomorph's own `ignoreActiveValue` and `restoreFocus`.
  - Scroll preserved for `[data-sync-scroll]`, restored inside `requestAnimationFrame` — restoring
    synchronously clamps to 0 while removals have transiently collapsed the container.
  - `document.startViewTransition()` when available and `prefers-reduced-motion` is unset. Name only
    the nodes actually moving (two identical `view-transition-name`s abort the whole transition) and
    clear them in `finished.finally`.
  - `Element.moveBefore()` where supported (Chrome 133+) so a card moving between columns keeps
    focus and running transitions; it throws `HierarchyRequestError` on a connectedness mismatch, so
    the `try`/`catch` + `insertBefore` fallback is not optional.
- **`sequencer.js`** — id newer than held → refetch; older or equal → drop; **lower than held →
  refetch** (the Redis-flush guard). Refetches debounced ~60ms and coalesced, one in flight with an
  `AbortController`, newest token wins, exponential retry, `offline` after three failures. A
  redirect or 401 on the refetch means signed out → reload.
- **`writes.js`** — per-tab `actorId` in `sessionStorage`, `beginWrite()` → `{requestId, settled}`,
  and `syncFetch` carrying `Accept: text/html` (JSON is a 406 here — no JSON renderer), the CSRF
  token, `X-Sync-Actor` and `X-Sync-Request`.
- **`leader.js`** — `navigator.locks` leader election + `BroadcastChannel` fan-out, same four
  methods as `CableSocket` so enabling it later is one line. **Written and tested, left unwired.**
  Gap detection already makes handover safe: a tab that misses messages detects it and refetches, so
  no handover protocol is needed.

### The declarative contract

```html
<sync-stream stream="cards:org:abc" head="1757…-0" refetch-url="/cards?phase=dev&sync_fragment=1">
  …normal server-rendered markup…
</sync-stream>
```

A morph must never replace `<sync-stream>` itself — that would tear down its own socket mid-flight.
It morphs its children.

### Lifecycle events

`visibilitychange` (wake → check staleness → resync), `online`/`offline`, and — the ones people
forget — **`pageshow` with `persisted: true`** and `pagehide`. Without them a back-navigation
restores a page with a dead socket and a stale id: it looks live and never updates again. Closing
the socket on `pagehide` also keeps the page bfcache-eligible.

Build the elements on the existing `WebComponent` base from `@rubygems/proscenium-ui` that all four
current custom elements use. **`node_modules` is not installed in this checkout, so that base class
could not be read.** Run `bun install` and read `web_component.js` before writing any element, to
confirm lifecycle hook names and whether `static actions` binds in `connectedCallback` — and test
explicitly that a morph removing and reinserting `<kanban-board>` does not accumulate duplicate
listeners.

## Phase 5 — Wire up cards, and fix the clobber bug

### The refetch endpoint

Add `ControllerConcerns::SyncFragment` and opt each synced action in with one line:

```ruby
def index
  @phase = params[:phase].presence_in(PHASES) || 'dev'
  @head = Sync::Stream.head(...)          # BEFORE the query — see Phase 1
  @kanban_columns = kanban_columns_for(@phase)
  return render_sync_fragment(Components::Kanban::Board.new(...)) if sync_fragment?
  respond_with collection
end
```

`render_sync_fragment` renders one Phlex component with `layout false`, sets the head id header and
`Cache-Control: no-store`. It returns **before** `respond_with`, so **no change to
`ControllerConcerns::Crud` and none to `ApplicationResponder`**.

A separate `Sync::FragmentsController` with a key→builder registry was the other candidate and keeps
`CardsController` untouched — but it means a second place assembling `@kanban_columns`, and two
paths that must not drift. Reusing the real action's data-building is worth the three-line intrusion.

### Views and the board

- `Views::Cards::Index` — wrap the board in `<sync-stream>`. The board is **not** project-scoped:
  `collection` is `Card.visible_to(Current.user)`, so it subscribes to `cards:user:<id>` plus
  `cards:org:<id>` per membership. A handful of streams, and it is what makes a card newly assigned
  to you appear without a reload.
- `Views::Cards::Show` — wrap in `<sync-stream>` on `card:<id>`.
- **`app/components/kanban/board/ns.js`** — keep the optimistic move (the drag must feel instant)
  and the revert, but stop discarding the response:
  - Today `redirect: 'follow'` means **every drag silently downloads the whole `cards#show` page**
    after the 303. When `X-Sync-Request` is present, `CardsController#update` should answer
    `204 No Content` plus the head id. (Not `redirect: 'manual'` — that yields an opaque response
    with `status: 0` and no readable headers.)
  - That header is the backstop for a dropped signal about your *own* write — otherwise the tab that
    made the change is the one most likely to end up stale, which is absurd.
  - A failure reverts **and** resyncs: a 422 from a concurrent change means the local DOM is wrong
    in a way the client cannot infer.
  - Toast remote moves via the existing `lib/toast.js` (sourdough-toast, already themed in
    `lib/common.css`). First client-initiated use; today toasts only come from the Rails flash via
    `Proscenium::UI::Flash`.

### The clobber fix: three-way merge against a rendered baseline

This is the highest-value item in the plan and it is **independent of sync** — it fixes live data
loss with or without any of the above, and could ship first.

`Components::Card::Resource::Form` uses `form_with model: @card`, so it submits all six writable
attributes plus `state`, and `Crud#resource_for_update` assigns the lot. So:

- T0 — B opens the edit form (title = "Old")
- T1 — A changes the title to "New"
- T2 — B edits only the description and submits → B's form carries `title=Old`, and A's edit is gone

The form embeds the values it was rendered with under `_baseline`. On write, drop every submitted
value that still equals its baseline: **unchanged means "no opinion", not "set it to this."**

```ruby
# CardsController
def updatable_params = baseline_filtered(params.expect(card: [*writable_attrs, :state]))
```

`params.expect` already ignores `_baseline` since it is not in the permit list, so it is read
out-of-band via `params.dig`. A request with no `_baseline` behaves exactly as before.

**`state` gets the same protection for free** — and that case is worse than the title one today: B's
stale `state` select would silently revert A's transition *and append a real transition row to do
it.*

Server-side, so it works without JS. Watch `normalise` for the enum `type` string/integer split,
blank-string versus nil on `assignee_id`/`project_id`, and the `include_hidden` blank that
`render_project_select` emits before the select.

**No `lock_version`.** With baseline diffing, concurrent writes to different fields no longer
conflict at all — record-level locking would reject exactly those, pure false positives. It also
does not bump on `transition_to!`, so it is blind to the most common concurrent write on this model.
Instead, embed the head id in the form and, on a successful save from a stale one, flash *"Alex also
edited this card while you had it open. Your changes were saved on top."* Honest, no schema, no
rejection.

### The conflict model, stated plainly

| Data class | Policy | Why it is safe |
| --- | --- | --- |
| State / transitions | Append-only log, conflict-free | Concurrent moves serialise on `transition_to!`'s `lock!`; the second is legal because the graph is `:any`, so it wins and the loser sees it within ~100ms. Both survive in the audit trail with `actor_id`. Surface it as a toast, not an error. **No change to `Stateful`.** |
| Scalar fields | Field-level LWW via baseline diffing | Different-field edits stop colliding entirely. |
| Same field, simultaneous | LWW + presence | Decided: soft locks, not a text CRDT. |
| Ordering / collections | N/A today | No manual intra-column order (`order(created_at: :desc)`). When it lands, use fractional indexing. |

## Phase 6 — Presence (avatar stack)

**The one deliberate exception to "signals, not HTML."** Presence changes on every tab open, close,
sleep and wake; routing them through the signal path would make one person opening a tab trigger a
refetch in every other browser. So presence broadcasts a small pre-rendered avatar-stack fragment,
morphed into `<sync-presence>`. It is viewer-independent (mark self with `data-user-id`, style in
CSS) so one render serves every subscriber. Debounce ~1s so a mass reconnect does not thunder.

**This is the one place the unverified Proscenium off-request CSS-module risk applies.** Mitigation:
render `Components::Sync::PresenceStack` **empty at page load** so its CSS is sideloaded normally and
there is a mount point — and confirm off-request class names match in-request ones before building
on it. `ensure_loaded = :log` means a miss fails *silently* as unstyled HTML plus a log line nobody
reads.

- No separate channel — fold presence into the sync channels via `Sync::PresenceTracking`, and drive
  the heartbeat with Action Cable's own `periodically` rather than a client timer. It needs no client
  code, cannot be forged, and stops the instant the connection dies.
- Sorted set per room, member `"<user_id>:<connection_id>"`, score = last seen. Everything hard falls
  out of the score: multiple tabs are distinct members grouped by user for display; a hard
  disconnect never fires `unsubscribed` but ages out within one TTL; a server restart leaves ghosts
  that age out while live tabs re-register within 20s; and when the last tab leaves there is nobody
  to sweep, so the key's own expiry collects it.
- Broadcast the roster only when the *distinct user set* changes, not every tick.
- `pagehide` → `navigator.sendBeacon` so an avatar vanishes in under a second. `sendBeacon` cannot
  set a CSRF header, so that endpoint needs `skip_before_action :verify_authenticity_token` and must
  rely on the session cookie plus a signed room token.
- **Users have no avatar field** — only `email_address` — so render initials with a deterministic hue
  hashed from the user id.
- Locks reuse the same store (`sync:lock:card:<uuid>`, short TTL, holder keyed on **user_id not
  connection**, so a second tab never locks out the first). **Advisory only — the server never
  rejects a write to a claimed field.** Locks expire and connections die silently; a rejected write
  in an MPA means a 422 re-render, a cure worse than the disease. Protecting what you are currently
  typing is `data-sync-preserve`, and works whether or not a lock exists.

## Verification

1. `bin/rubocop` and `bin/ci` clean.
2. **Ruby tests**
   - **Streams are the dual of `visible_to`** — the highest-value test here. A matrix asserting
     `Streams.for_card(card) ∩ Streams.for_user(user)` is non-empty *exactly when*
     `Card.visible_to(user)` includes the card: org card / member, org card / non-member, **org card
     / assignee-but-non-member (must be invisible)**, orphan / creator, orphan / assignee, orphan /
     stranger. Get this wrong in either direction and you leak a card or silently stop delivering one.
   - Buffer: `card.update(title:, state:)` signals **exactly once**; a bare `transition_to!` signals
     once; a rolled-back transaction and a validation failure signal **zero**.
   - **Verify first** that commit callbacks fire under `use_transactional_tests = true`. Rails marks
     the test transaction `joinable: false` so they should, but prove it in one throwaway assertion
     before building the suite on it — gems are not installed in the planning container.
   - Channels with `ActionCable::Channel::TestCase` + `stub_connection`: a user with no memberships
     gets only their personal stream; `Sync::CardChannel` with a foreign card id
     `assert_reject_subscription`.
   - `Sync::Store` contract test run against **both** adapters; the Redis case skips unless
     `REDIS_URL` is set.
   - `CardsController`: `<sync-stream>` renders the right streams and head id; a `sync_fragment`
     request returns layout-less HTML plus the header; a PATCH with `X-Sync-Request` returns 204.
   - **The clobber test**: render edit, have another user change the title, PATCH with a `_baseline`
     title matching the old value and a changed description — assert the title survived. Then the
     same for `state`, asserting **no new transition row was appended**.
3. **JS tests** — `bun test`, following `app/components/kanban/board/ns.test.js` (happy-dom,
   `innerHTML` fixture, synthetic events). Give the runtime modules an options bag
   (`{WebSocketClass, now, random, fetch}`) defaulting to real globals — five lines, and it makes
   backoff, staleness and morphing deterministic with no mocking library.
   - `protocol` — url scheme, identifier stability, `decode` for every frame type and for garbage,
     backoff monotonicity/cap/jitter.
   - `socket` against a `FakeWebSocket` — **every subscription is re-sent after reconnect** (the bug
     that makes a board go silently dead after a deploy); `reconnect: false` stops permanently.
   - `sequencer` — newer applies, older/equal drop, **lower forces a refetch**, five gaps in 20ms
     produce one fetch, a superseded response is ignored, three failures emit `offline`.
   - `morph` — `data-sync-preserve` survives, a dirty field keeps its typed value, `<details open>`
     stays open, `dialog[open]` is not removed, **and a non-preserved sibling *is* updated** — the
     negative control proving the callbacks are not just blocking everything.
   - Two environment risks to check on day one: Idiomorph under happy-dom (it uses `<template>`,
     `createContextualFragment`, `insertAdjacentHTML`), and `idiomorph` resolution given
     `test/proscenium.preload.js`'s warning that the Proscenium plugin claims every uncached module
     — the fix, if needed, is `import 'idiomorph'` in `bun-setup.js`, as it already does for happy-dom.
4. **The end-to-end proof — two simultaneous sessions, via Playwright.** `test/system/` is empty
   (just a `.keep`) and Capybara has no driver, so this is the repo's first system test.
   - **Gemfile** (`:test`): `gem 'capybara-playwright-driver'`, which pulls in `playwright-ruby-client`.
   - **package.json** (devDependencies): `playwright`, at a version the gem supports.
   - **Do not run `playwright install`.** Chromium is at `/opt/pw-browsers` with
     `PLAYWRIGHT_BROWSERS_PATH` and `PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1` already set.
   - `test/application_system_test_case.rb` registering the driver with
     `playwright_cli_executable_path: './node_modules/.bin/playwright'`, `browser_type: :chromium`,
     `headless: true`, `driven_by :playwright`. Second browser via
     `Capybara::Session.new(:playwright, Capybara.app)`.

   Three gotchas that will otherwise cost hours:
   - **`cable.yml` uses the `test` adapter**, which exists to satisfy `assert_broadcasts` and does
     **not** deliver to real subscribers. Parameterise it — `adapter: <%= ENV.fetch('CABLE_ADAPTER',
     'test') %>` — and run system tests with `CABLE_ADAPTER=async`.
   - `parallelize(workers: :number_of_processors, threshold: 1)` plus two live browsers is a
     flakiness generator. Disable parallelisation for the system-test class, and keep system tests in
     `test:system`, out of `bin/ci`'s default path, until they are proven stable.
   - That class needs `use_transactional_tests = false` — the server thread cannot see the test's
     transaction.
5. **Manual**: `WIP=1 bin/dev` (the authenticated app is gated behind `ENV.key?('WIP')` in
   `routes.rb`), two browsers, drag in one and watch the other. Then throttle one offline, move cards
   in the other, come back online, and confirm it converges without a reload — the test that proves
   the id layer earns its keep. Repeat with a back-navigation to exercise bfcache.

## Build order

Each step is shippable; the early ones need no server work.

1. Phase 0 blockers + `bun add idiomorph`.
2. **The `_baseline` clobber fix, on its own.** Independent of everything else and the only item that
   fixes a bug users are hitting today.
3. `protocol.js`, `socket.js`, `morph.js`, `sequencer.js` + tests — pure client, no server.
4. DOM ids on `kanban/board/ns.rb`, shipped alone.
5. `Sync::Store` + `Sync::Stream` + `Sync::Buffer` + `Syncable` + channels + `SyncFragment`.
6. `<sync-stream>` on `cards#index` — first visible sync.
7. `writes.js` + the kanban rework + the 204 response.
8. `cards#show`.
9. Presence.
10. `leader.js` — written, tested, unwired.

## Deliberately not built

- **Turbo / Hotwire, htmx, Datastar, SSE, Falcon** — reasoned through in Context above.
- **A text CRDT** — no character-level co-editing in scope.
- **Server-authored DOM ops** — the `PER_COLUMN_LIMIT` argument. Deferred, not excluded.
- **`lock_version`** — baseline diffing removes the destructive case.
- **A broadcast job** — the payload is a few bytes; async buys nothing and costs ordering.
- **Signed stream names** — bearer capabilities with no revocation.
- **Leader-tab election** — written but unwired.

Add `TODOS.md` entries for the deferred items (soft-lock UI, leader-tab election, DOM-op fast path,
fractional indexing, extending sync to organisations/projects, and the pre-existing `type` × `state`
graph hazard where a concurrent type change can leave a card in a state absent from its own graph),
following the existing What/Why/Pros/Cons/Effort/Priority format.

## Known unknowns to resolve on day one

- **Proscenium CSS-module determinism off-request.** Only affects the presence fragment, but confirm
  before building it — a mismatch means dead class names and silent unstyled HTML.
- The `@rubygems/proscenium-ui` `WebComponent` base could not be read (`node_modules` absent).
  Confirm its lifecycle hooks before writing any element.
- Whether Proscenium bundles per-entrypoint — if it does, two entrypoints each get their own copy of
  `socket.js` and you silently open two sockets. Latch the singleton on `globalThis` and confirm with
  `PROSCENIUM_DEBUG=1`.
- Whether commit callbacks fire under `use_transactional_tests` in this suite.
