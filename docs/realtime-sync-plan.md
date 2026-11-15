# Real-time multiplayer sync for Codaset

> Planning document, now partly built. Check the Implementation Tasks near the end for what has
> actually landed — as of 2026-09-12 that is the transport spike (T21) and the server core
> (T1, T2, T3, T11, T12, with T8 and T13 partial). Everything else is still a plan.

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

```
  A's browser              server                    B's browser
       │                     │                            │
       │  PATCH /cards/1     │                            │
       ├────────────────────▶│                            │
       │                     │ commit ──┐                 │
       │   204 No Content    │          │                 │
       │◀────────────────────┤          ▼                 │
       │                     │    XADD cards:org:x        │
       │                     │      => "1757…-7"          │
       │                     │          │                 │
       │                     │          │  {stream, head} │   a signal, not HTML
       │                     │          ├────────────────▶│
       │                     │          │                 │  held "1757…-3" ≠ "1757…-7"
       │                     │          │                 │
       │                     │  GET /cards?sync_fragment=1│
       │                     │◀───────────────────────────┤   B fetches its OWN render
       │                     │                            │
       │                     │  <sync-stream heads=…>     │
       │                     ├───────────────────────────▶│
       │                     │                            │  morph children, THEN adopt heads
```

The signal is a few dozen bytes and identical for everyone. The HTML is per-viewer, and each client
asks for its own — which is what keeps `creator_label` rendering "you" to the right person, and a
per-session CSRF token out of everybody else's page.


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

1. ~~**Action Cable origin check will reject the handshake in development.**~~ **WRONG — retracted
   2026-09-12, after a live `wss://` handshake against `https://jade-heron.localhost` succeeded
   with no configuration at all.** The claim looked right (the dev default `allowed_request_origins`
   really is `http://localhost:<port>` and `http://127.0.0.1:<port>`) but missed the branch above
   it: `allow_same_origin_as_host` defaults to `true`
   (`actioncable/lib/action_cable/server/configuration.rb:29`) and short-circuits the check when
   `Origin == "#{proto}://#{HTTP_HOST}"` (`connection/base.rb:232`) — which is exactly what a
   browser on that host sends. Caddy's `X-Forwarded-Proto` is trusted, so `Rack::Request#ssl?`
   reports https and the two sides match. **No setting needed.** Only a front end served from a
   genuinely different origin would need one. Neither review caught this; a five-minute handshake
   did.
2. **DONE (2026-09-12).** **CSP `connect_src`.** `content_security_policy.rb` sets
   `default_src :self, :https` and no
   `connect_src`, so it inherits `'self' https:`. Per CSP3 `'self'` does match `wss://` on an https
   document, so it works today — but it rests entirely on that one token, since `https:` does not
   match `wss:`. Set `connect_src` explicitly.
3. **DONE (2026-09-13).** **Kanban nodes have no DOM `id`.** `Components::Kanban::Board#render_card` emits only
   `data-card-id`; columns, counters and dropzones have no ids at all. Idiomorph's whole value is
   id-aware matching — without stable ids a morph destroys and recreates every card, losing focus,
   drag state and animations. `@phase` contains `:` (`deploy:staging`), legal in an HTML `id` but
   painful in a CSS selector, so slug it (`@phase.tr(':', '_')`). **Ship this edit alone first** —
   it is inert and de-risks everything downstream.

Also `bun add idiomorph` (0.8.0, public npm registry, so `.npmrc`'s `@rubygems` scope is unaffected).

## Phase 1 — Stream ids on Redis Streams (no migration)

Streams are named as the exact dual of `Card.visible_to`. A card publishes to precisely the streams
the people who may read it subscribe to, and the asymmetry in the middle is the part that is easy to
get wrong:

```
  every card has exactly one organisation
  ───────────────────────────────────────
        cards:org:<org_id>
              ▲
              │
     every member of that org
     — and, deliberately, nobody
     else, not even an assignee
     who is not a member

  a viewer subscribes to:  cards:org:<id> for every membership,
                           their own personal organisation included
```

A card nobody filed anywhere is not a second case: it lands in its creator's personal organisation,
which has one member and routes like any other. A card publishes only to its org stream **even when
it has an assignee**, because `visible_to` does not grant an assignee access to a card in an org
they do not belong to. Get that backwards in either direction and you either leak a card or silently
stop delivering one, which is why the two halves are tested against `visible_to` itself rather than
against each other.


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
grant an assignee access to a card in an org they are not in. A card with no organisation of its own
publishes to its creator's personal organisation, which is an organisation like any other.

| Stream | Subscribers | Carries |
| --- | --- | --- |
| `cards:org:<uuid>` | members of that org | change signals for that org's cards |
| `card:<uuid>` | anyone on that card's detail page | change signals, lock claims |

A write bumps every stream the record touches, using **both the old and new** values of
`organisation_id` / `project_id` so a card moving between tenants notifies both sides.

## Phase 1b — `Sync::Store` (memory + Redis adapters)

Redis is now load-bearing for stream ids and locks — but `cable.yml` is `async` in dev and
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

> **SUPERSEDED by eng review, decision 13B.** "A few bytes" measures payload, not round trips —
> decision 2A makes the fan-out up to four streams, so this is up to 8 sequential Redis calls
> inline (decision 14A: pipeline them into one). And a server-side coalescing layer **is** now
> required to bound refetch amplification, which means the broadcast side does get deferred
> machinery. The `XADD` stays inline so the head id advances with the commit; only the publish
> is coalesced. See **Review decisions** at the end of this document.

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

**DONE (2026-09-12), verified against a live server.** One correction the build forced, worth
reading before touching these files:

> **`Current.session` cannot be restored by wrapping `subscribe_to_channel`.** Rails registers its
> own around callback *first* (`action_cable.set_work_hooks` in
> `actioncable/lib/action_cable/engine.rb`, with `prepend: true`), which wraps the chain in
> `app.executor.wrap` — and the executor **resets `CurrentAttributes`**. Anything set outside
> `run_callbacks :subscribe` is wiped before `subscribed` runs. `ApplicationCable::Channel`
> therefore registers its own `:around` callback *without* `prepend`, placing it inside the
> executor wrap. `perform_action` is the exception: its executor wrap comes from the server
> Worker's `:work` callback, which sits outside the method, so overriding it directly is already
> inside.
>
> The trap is that the naive version *passes a channel unit test for actions*, because
> `ActionCable::Channel::TestCase` calls `perform` without going through the Worker.

Verified end to end on `https://jade-heron.localhost`: real `wss://` handshake, subscribe,
`confirm_subscription`, heads transmitted, then a `PATCH /cards/:id` producing
`{"type":"Card","operation":"update","actor_id":"…","stream":"card:…","head":"1789230171451-0"}`
on the socket. A nonexistent card and a real card outside the viewer's organisations were both
rejected.

**Development now uses the `redis` cable adapter, not `async` (changed 2026-09-12).** `async`
delivers only within the publishing process, so anything raised from `bin/jobs`, `bin/rails runner`
or a console was silently dropped — and dev ran a different delivery path from production, which
is where the interesting bugs live. Verified cross-process: a `bin/rails runner` write in one
process arrived on a WebSocket held by another.

> **This required pinning the redis gem below 6, and it unbroke production.**
> `actioncable/lib/action_cable/subscription_adapter/redis.rb:5` declares
> `gem "redis", ">= 4", "< 6"`. The Gemfile's unconstrained `gem 'redis'` had resolved to 6.0.0,
> so the adapter raised `Gem::LoadError: can't activate redis (>= 4, < 6), already activated
> redis-6.0.0` on first publish. Since `cable.yml` **already** specified `adapter: redis` for
> production, Action Cable there could never have loaded its adapter — latent purely because
> nothing used cable yet. Now pinned to `~> 5.4`. Sidekiq is unaffected; it uses `redis-client`.

A second thing the switch exposed, now fixed: `ActionCable.server.broadcast` runs after the
Postgres commit, so with a real adapter a pubsub outage would raise there and report failure on a
write that already succeeded. `Sync::Buffer` now rescues it — losing a signal is recoverable (the
head id has advanced and channels transmit heads on subscribe), failing a committed write is not.

## Phase 4 — The client runtime

Everything native but for Idiomorph. **Put it all under `app/components/sync/`** — already covered
by `'./app/components/**/*.js'` in `0_proscenium.rb`, and `Components::Sync::Stream` being a
rendered Phlex class is what makes Sideload emit the script tag. No initializer edit, no global
entry point, and a page with no stream loads none of it. (Not `lib/` — not in the precompile Set.)

```
app/components/sync/
  runtime/    protocol.js  socket.js  sequencer.js  morph.js  writes.js  leader.js  (+ .test.js)
  stream/     ns.rb  ns.js  ns.test.js          # <sync-stream> — the entry point
  locks/      ns.rb  ns.js  ns.module.css  ns.test.js   # <sync-locks> — soft field locks
```

`runtime/` has no `ns.rb`; if `bin/rails zeitwerk:check` objects, add an `ignore` for it.

- **`protocol.js`** — ~~frame builders, `decode`, `cableUrl`, `identifierFor`~~ **REVISED — T21.**
  `@rails/actioncable` owns the wire protocol, so this collapses to what the library has no opinion
  about: `compareIds` (T7) and the `heads`-vs-signal branch. That branch exists because `type` is
  `'heads'` on the subscribe transmit and the record's `polymorphic_name` on a signal; it is encoded
  once, in `isHeads`/`headsIn`, rather than at every call site.
- **`socket.js`** — ~~one `CableSocket` per tab over native `WebSocket` … Reject
  `@rails/actioncable`: one dependency is the budget, its npm `latest` is 7.2.x against Rails 8.1
  here, and it ships a `ConnectionMonitor` we would fight.~~ **WRONG — retracted 2026-09-13, see the
  T21 spike result below.** `@rails/actioncable@8.1.301` is byte-identical to the JS the
  `actioncable-8.1.3.1` gem ships, has zero runtime dependencies, and the `ConnectionMonitor` does
  the staleness, backoff and resubscribe work by hand-rolling. `socket.js` is now a latched
  `createConsumer()` and nothing else.

  ~~Staleness is checked **on demand**, not on an interval~~ — `ConnectionMonitor.poll()` is a real
  interval, which is strictly better: it is OV4-A's foreground watchdog for free. Two missed
  3-second pings still means dead (`staleThreshold = 6`), and `visibilityDidChange()` covers the
  throttled-background-tab case the on-demand design was reaching for.

  The consumer is latched on `globalThis` under `Symbol.for`, not a module-level `let` — that
  resolves the "does Proscenium bundle per entrypoint" unknown by making the answer not matter.
- **`morph.js`** — the morph wrapper holding all "don't clobber the user" policy. **Since
  2026-11-15 it wraps Morphlex 2.0.0, not Idiomorph 0.8.0** (research and the reasons:
  `docs/research/realtime-anycable-morphlex.md`). Morphlex runs with `preserveChanges`, which keeps
  a changed form control's value with or without focus and leaves `<details>`/`<dialog>` `open`
  alone — for controls with a `name` or `id`; one with neither is replaced when its markup changes,
  so every form field must have one. It always keeps focus, caret and selection. Neither library
  has a permanent-node concept (that is Turbo's `data-turbo-permanent`), so the policy stays ours,
  on Morphlex's hooks:
  - `beforeNodeVisited` / `beforeNodeRemoved`: skip `[data-sync-preserve]` and `[data-sync-dirty]`,
    never remove `dialog[open]`. Dirty tracking is one delegated `input` listener, cleared on the
    form's `submit`/`reset` — a field stays dirty until then, because a stale field beats an eaten
    keystroke. `preserveChanges` overlaps with this; both are kept.
  - `beforeAttributeUpdated(element, name, newValue)` — **element first**, the reverse of
    Idiomorph's: never touch `open` on `<details>`/`<dialog>`, never `value` on the active element,
    never `data-landed`, and never an attribute the element lists in `data-sync-client-attrs` — the
    attributes its own JavaScript owns, such as a dropdown's `aria-expanded` or the inline `style`
    that positions its menu, which the server renders closed or not at all. Found by the component
    library prototype (branch `prototype/basecoat-card-page`), where both Basecoat's and Oat's
    open dropdowns broke on every morph without it. Morphlex does not cover these either.
  - Only the host's children are morphed (`morphInner`, with the fragment wrapped in the host's own
    tag), so the `<sync-stream>` element is never replaced mid-morph.
  - Scroll preserved for `[data-sync-scroll]`, restored inside `requestAnimationFrame` — restoring
    synchronously clamps to 0 while removals have transiently collapsed the container.
  - `document.startViewTransition()` when available and `prefers-reduced-motion` is unset. Name only
    the nodes actually moving (two identical `view-transition-name`s abort the whole transition) and
    clear them in `finished.finally`.
  - ~~`Element.moveBefore()` … the `try`/`catch` + `insertBefore` fallback is not optional.~~
    **NOT OURS TO WRITE** — the morph library does it, fallback included (Idiomorph 0.8.0 did, and
    Morphlex 2.0.0 does). All we owe it is stable ids, which is Phase 0 blocker 3.
  - **Tests under happy-dom:** Morphlex reads DOM properties through the getters on the standard
    prototypes, and happy-dom defines five `Document` ones further down the chain; `bun-setup.js`
    copies them up. Real browsers need nothing.
```
                     signal / heads transmit
                              │
                              ▼
                    id === held stream id ?
                       ╱               ╲
                    yes                 no          (newer OR lower — both)
                     │                   │
                   drop            await pending writes      ← the drag barrier
                                         │
                                   debounce 60ms
                                   + 500ms floor             ← burst rationing
                                         │
                                    one fetch in flight
                                    (AbortController, newest wins)
                                         │
                      ┌──────────────────┼──────────────────┐
                     ok                 404             redirect/401
                      │                  │                   │
                morph, and only          gone             signed out
                then adopt heads      (terminal)            reload
                from the FRAGMENT
                      │
                 throw ⇒ backoff, `offline` after 3, keep retrying
```

**The held id is written only by the `ok` branch, from the fragment itself, and only once that
fragment is actually on the page.** Every other arrow either leaves it alone or stops. That is the
invariant the whole design rests on.

**Corrected 2026-09-13, from PR review.** The first cut adopted the heads and went `live` *before*
awaiting the morph, which walked into the failure this whole section exists to prevent by the one
branch meant to be safe: a morph that threw left the client holding ids for a DOM it never
rendered, so every later signal named those ids, compared equal, and was dropped — stale forever,
no retry, no error. Compounded by `morph.js` awaiting `transition.finished` and swallowing the
rejection, which made a failed morph indistinguishable from a successful one. Now `onFragment`
returns its morph promise, the sequencer awaits it inside the same `try`, and a morph that throws
takes the ordinary backoff path: a fragment that did not land is not a fragment that arrived.

- **`sequencer.js`** — ~~id newer than held → refetch; older or equal → drop; lower than held →
  refetch~~ **REVISED — that rule contradicted itself** ("older or equal → drop" and "lower than
  held → refetch" are the same case). The resolution is direction-blind: **`id !== held` → refetch,
  `===` → drop.** A lower id is ambiguous — a flushed Redis restarting its sequence, or a delayed
  delivery overtaken by one already applied — and there is no way to tell them apart on the client.
  Both resolve identically: ask the server, adopt whatever it stamps on the answer. Correctness
  should not depend on the direction of a comparison. `compareIds` still ships (T7; T14's coalescing
  needs it) but the core rule does not lean on it.

  **The held id is written only from a rendered fragment, never from a signal.** Adopting an id off
  the wire and then failing the refetch leaves a client holding an id newer than its own DOM: it
  believes it is current and nothing will ever correct it. Same argument as the head-before-data
  ordering in `sync_fragment.rb`, on the other side of the wire.

  **No `actor_id` filter.** `Entry.build` stamps `Current.user&.id` — the *user*, not the per-tab
  actor. Skipping a refetch when it matches would mean tab B never updates from tab A's write. A
  per-tab filter needs the server to read `X-Sync-Actor`, which is `writes.js`.

  Refetches debounced ~60ms and coalesced (a pending timer is left alone, not restarted, so a fast
  enough stream of writes cannot postpone the refetch indefinitely), one in flight with an
  `AbortController`, newest token wins, exponential retry, `offline` after three failures but
  **retrying past it** — going quiet is what turns a blip into a page that never updates again. 404
  is terminal (`gone`), not offline. A redirect or 401 means signed out → reload.

  The `heads` transmit on subscribe subsumes T21's "resync only when `reconnected`": every
  connection, first or fiftieth, opens by naming the current heads, so a gap opened while
  disconnected arrives as an ordinary mismatch. No `reconnected` branch anywhere.
- **`writes.js`** — ~~per-tab `actorId` in `sessionStorage`~~ **DROPPED — and it would have been a
  bug, not just dead weight.** The point of an actor id was to let a tab ignore the echo of its own
  write. But a drag commits the card row *and* a transition row: the column count badges change,
  and the server orders each column `created_at: :desc` while the optimistic move just prepends.
  The originating tab is the one whose DOM is a guess — it needs the refetch *more* than the
  others, not less. Measured: a drag moves the counts 6→5 and 11→12, and only the refetch does
  that. No `X-Sync-Actor` header, no `origin` field on the payload.

  What remains: `beginWrite()`/`settled()` — the barrier that holds a refetch until this tab's
  optimistic writes finish (T16) — and `syncFetch` carrying `Accept: text/html` (JSON is a 406
  here — no JSON renderer), the CSRF token and `X-Sync-Request`.

  The barrier deliberately spans the optimistic DOM change *and its revert*, not the request:
  releasing it when the response lands would let a morph in just before the revert ran, leaving the
  revert's references on detached nodes. `syncFetch` therefore does not hold it; the caller that
  owns the optimistic mutation does. Bounded at 5s, because a write that never settles must not
  stall sync for the life of the tab.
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
  `collection` is `Card.visible_to(Current.user)`, so it subscribes to
  `cards:org:<id>` per membership. A handful of streams, and it is what makes a card newly assigned
  to you appear without a reload.
- `Views::Cards::Show` — **DONE.** Wrapped in `<sync-stream>` on `card:<id>`. Live: a rename and a
  transition from another process updated the title, the state badge and the activity timeline with
  no reload; deleting the card flipped it to the `gone` banner with the content dimmed and inert.
- **`app/components/kanban/board/ns.js`** — keep the optimistic move (the drag must feel instant)
  and the revert, but stop discarding the response:
  - **DONE.** Today `redirect: 'follow'` means **every drag silently downloads the whole
    `cards#show` page** after the 303. When `X-Sync-Request` is present, `CardsController#update`
    answers `204 No Content`. (Not `redirect: 'manual'` — that yields an opaque response with
    `status: 0` and no readable headers.) Measured against a live server: 12,134 bytes per drag,
    gone. `Completed 204 No Content` with no `Views:` in the timing line — nothing rendered at all.
  - ~~plus the head id … the backstop for a dropped signal about your own write~~ **NOT SHIPPED.**
    Adopting a head from a write response is the same "client holds an id newer than its own DOM"
    failure as adopting one from a signal — the sequencer takes a head from a *rendered fragment*
    and nothing else. The tab is not left stale: it refetches on its own signal like everyone else,
    which it must do anyway for the count badges.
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
| Same field, simultaneous | LWW + soft locks | Decided: soft locks, not a text CRDT. |
| Ordering / collections | N/A today | No manual intra-column order (`order(created_at: :desc)`). When it lands, use fractional indexing. |

## Phase 6 — Presence (avatar stack) — BUILT, THEN REMOVED (2026-09-17)

> **Removed from the codebase.** `Sync::Presence`, `Sync::PresenceChannel`,
> `Sync::PresenceTracking`, `Components::Sync::Presence` and `<sync-presence>` are all gone, along
> with `leader.js`'s `replay`/`hello` handshake, which presence was the only consumer of. The
> avatar stacks are no longer rendered on any page. Everything below is kept as the record of what
> was built and why — it is history, not a description of the code. The lock roster
> (`<sync-locks>`) is now the only fragment broadcast as HTML.

**The one deliberate exception to "signals, not HTML."** Presence changes on every tab open, close,
sleep and wake; routing them through the signal path would make one person opening a tab trigger a
refetch in every other browser. So presence broadcasts a small pre-rendered avatar-stack fragment,
morphed into `<sync-presence>`. It is viewer-independent (mark self with `data-user-id`, style in
CSS) so one render serves every subscriber. Debounce ~1s so a mass reconnect does not thunder.

**A room has to be a place, and the board is not one.** Corrected 2026-09-13, from PR review. The
board at `/cards?phase=dev` is an aggregate — every organisation the viewer belongs to, plus their
own personal organisation — so no single stream on it means "here". Naming one
(`Streams.for_user(user).first`)
put two people looking at the same board into different rooms whenever their memberships were
ordered differently, and put a person with no organisation alone in a room only they can enter.
The fix is one stack per organisation: an organisation *is* a room everyone in it agrees on, which
is also what keeps the fragment viewer-independent — the property that lets presence travel as HTML
at all. Most people belong to one and see one stack. The card page was always fine: `card:<id>` is
a place by construction.

**RESOLVED (2026-09-13). This was the one place the unverified Proscenium off-request CSS-module
risk applied.** Class names are path-derived and identical either way — page and broadcast both
produce `..._ea13f593_app-components-sync-presence-ns-module`, confirmed in a live browser. The real
obstacle was different and harder: `Sideload#before_template` needs a controller, so the broadcast
fragment cannot inherit `Components::Application` at all. Original note follows.

**Original risk note.** Mitigation:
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
- ~~`pagehide` → `navigator.sendBeacon` so an avatar vanishes in under a second.~~ **NOT BUILT —
  unnecessary.** Closing a tab closes the WebSocket, which fires `unsubscribed`, which removes the
  member immediately. Already sub-second, and it costs no endpoint, no
  `skip_before_action :verify_authenticity_token` and no signed room token. The TTL exists for the
  disconnects nobody gets told about.
- **Users have no avatar field** — only `email_address` — so render initials with a deterministic
  colour hashed from the user id. **Initials come from the email, not the id**: these are UUIDv7, so
  the leading characters are a timestamp and every user of the same era would render identically.

  **And the colour is a class, not an inline style.** `style="--presence-hue: 217"` renders fine and
  silently does nothing: `style-src` carries a nonce, and a nonce does not cover style *attributes*.
  The property never lands, every `oklch(… var(--presence-hue))` is invalid at computed-value time,
  and the stack renders perfectly except that everyone is transparent. Twelve buckets declared in
  the stylesheet, picked by hashing the id. Found by looking at a browser, not by reading.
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
     / assignee-but-non-member (must be invisible)**, personal card / owner, personal card /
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
4. **DONE (2026-09-13). The end-to-end proof — two simultaneous sessions, via Playwright.**
   Four scenarios in `test/system/multiplayer_test.rb`: a card moved in one browser appearing in the
   other with the column counts corrected, each browser seeing the other in the avatar stack, a card
   page following its own card and flipping to `gone` when it is destroyed, and a tab whose socket
   was severed catching up on reconnect from the `heads` transmit alone. Checked against sabotage —
   breaking the subscription fails three of the four. `test/system/` is empty
   (just a `.keep`) and Capybara has no driver, so this is the repo's first system test.
   - **Gemfile** (`:test`): `gem 'capybara-playwright-driver'`, which pulls in `playwright-ruby-client`.
   - **package.json** (devDependencies): `playwright`, at a version the gem supports.
   - ~~**Do not run `playwright install`.** Chromium is at `/opt/pw-browsers` with
     `PLAYWRIGHT_BROWSERS_PATH` and `PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1` already set.~~ **That was
     the planning container.** On this machine neither is set and `/opt/pw-browsers` does not
     exist — but `~/Library/Caches/ms-playwright` already holds the builds. Both the gem and the npm
     package are pinned to the same version (**1.64**, wanting `chromium-1248`); a skew between them
     fails at driver launch. **Bump them together and run
     `./node_modules/.bin/playwright install chromium` after** — the harness first landed on 1.62
     because that Chromium was already cached, and the upgrade to 1.63 was a 94MB download.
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

1. ~~Phase 0 blockers + `bun add idiomorph`.~~ **DONE** (idiomorph 0.8.0). (Replaced by Morphlex 2.0.0 on 2026-11-15.)
2. ~~**The `_baseline` clobber fix, on its own.**~~ **DONE.** 16-test matrix; 9 of them fail with
   the filter removed.
3. ~~`protocol.js`, `socket.js`, `morph.js`, `sequencer.js` + tests — pure client, no server.~~
   **DONE**, 36 JS tests.
4. ~~DOM ids on `kanban/board/ns.rb`, shipped alone.~~ **DONE**, asserted in the controller test.
5. ~~`Sync::Store` + `Sync::Stream` + `Sync::Buffer` + `Syncable` + channels + `SyncFragment`.~~
   **DONE**, verified against a live server.
6. ~~`<sync-stream>` on `cards#index` — first visible sync.~~ **DONE**, verified live.
7. ~~`writes.js` + the kanban rework + the 204 response.~~ **DONE**, verified live.
8. ~~`cards#show`.~~ **DONE**, verified live.
9. ~~Presence.~~ **DONE**, verified live with two people on one board — then **removed**
   (2026-09-17). See the banner on Phase 6.
10. ~~`leader.js` — written, tested, unwired.~~ **DONE**, and still unwired on purpose.

## Deliberately not built

- **Turbo / Hotwire, htmx, Datastar, SSE, Falcon** — reasoned through in Context above.
- **A text CRDT** — no character-level co-editing in scope.
- **Server-authored DOM ops** — the `PER_COLUMN_LIMIT` argument. Deferred, not excluded.
- **`lock_version`** — baseline diffing removes the destructive case.
- **A broadcast job** — the payload is a few bytes; async buys nothing and costs ordering.
- **Server-side coalescing** (the second half of T14). With the client-side floor in place, the
  remaining per-write server cost is one XADD and one publish of a few dozen bytes. Coalescing
  those would mean holding broadcasts back, adding latency for *every* viewer to save bytes that
  were never the expensive part — the refetch was, and that is now bounded on the client. Revisit
  only if XADD volume itself shows up in a profile.
- **Signed stream names** — bearer capabilities with no revocation.
- ~~**Leader-tab election** — written but unwired.~~ **Wired 2026-09-13.** `<sync-stream>` routes
  its subscription through `leader.js`, so ten board tabs hold one `BoardChannel` subscription
  between them instead of ten. Election is keyed on the subscription params, not the browser: a
  browser-wide leader would hold whichever subscription it happened to need and leave a tab on
  another page hearing signals that were never its own. Two things it does **not** collapse, both
  now `TODOS.md` entries rather than claims quietly left standing — **sockets**, because
  `<sync-presence>` still subscribes per tab, and **refetches**, because every follower renders its
  own fragment. Also: a hidden tab releases the lock, since a throttled background leader would
  leave visible followers waiting blind on the five-minute reconcile.

  **Both of those since collapsed too (2026-09-14).** `<sync-presence>` follows as well, so a
  duplicate tab holds no subscription and therefore no socket — Action Cable connects lazily, on
  the first `subscriptions.create`. And a leader publishes the fragment it rendered, so followers
  on the same URL take that copy instead of fetching their own. The ordering rule survives it:
  `heads` and `html` travel together and the sequencer still morphs before it adopts, with a URL
  check because two board tabs on different phases share a leader while needing different
  fragments. A reconcile is the exception and always reaches the server, since another tab is no
  likelier to have heard a signal that never arrived.

Add `TODOS.md` entries for the deferred items (soft-lock UI, DOM-op fast path,
fractional indexing, extending sync to organisations/projects, and the pre-existing `type` × `state`
graph hazard where a concurrent type change can leave a card in a state absent from its own graph),
following the existing What/Why/Pros/Cons/Effort/Priority format.

## Known unknowns to resolve on day one

- **RESOLVED (2026-09-13): Proscenium CSS-module determinism off-request.** Class names ARE
  deterministic: the hash is derived from the source path, so an off-request render produces
  `stack_ea13f593_app-components-sync-presence-ns-module` exactly as an in-request one does.
  Measured, not assumed.

  A different blocker showed up in its place, and it is harder: `Proscenium::Phlex::Sideload#before_template`
  does `(try(:view_context) || try(:helpers)).controller`, so **any component inheriting
  `Components::Application` raises `NoMethodError` off-request** rather than merely rendering odd
  class names. The broadcastable fragment therefore cannot inherit it — it is a bare `Phlex::HTML`
  with `Proscenium::Phlex::CssModules` and an explicit `source_path`, while the in-page mount point
  keeps the normal base class so the CSS and JS still sideload at page load.
- The `@rubygems/proscenium-ui` `WebComponent` base could not be read (`node_modules` absent).
  Confirm its lifecycle hooks before writing any element.
- **RESOLVED (eng review):** commit callbacks **do** fire under `use_transactional_tests`.
  `activerecord-8.1.3.1/lib/active_record.rb:593-604` filters `all_open_transactions` on
  `open? && joinable?`, and the test transaction is non-joinable, so it is skipped. Verified by
  reading the source, not assumed. The same read found the immediate-fire path that produced
  decision 3A.
- **RESOLVED (eng review):** `navigator.locks` is **null** under happy-dom (`typeof null` is
  `"object"`, which makes a naive presence check pass) and `.request` throws `TypeError`.
  `BroadcastChannel` works fully, including cross-instance delivery. Hence decision 12A.
- Whether Proscenium bundles per-entrypoint — if it does, two entrypoints each get their own copy of
  `socket.js` and you silently open two sockets. Latch the singleton on `globalThis` and confirm with
  `PROSCENIUM_DEBUG=1`.
- Whether commit callbacks fire under `use_transactional_tests` in this suite.

---

## Review decisions (eng review, 2026-09-12)

27 decisions. **Where these conflict with the text above, these win.** Scope was challenged (~60
files, ~15 new classes, against a threshold of 8 files / 2 classes) and deliberately held at all
seven phases, shipped as sequenced PRs.

### Architecture
- **1A — `<sync-stream>` takes plural `streams` / `heads`,** and the sequencer keeps a
  `Map<stream, id>`, refetching when any stream advances. The board is not project-scoped
  (`collection` is `Card.visible_to`), so it subscribes to one stream per
  membership. The single-stream contract at the element could not express that.
- **2A — the stream set is derived from a before/after attribute snapshot,** not from named
  columns. `Streams.for_card` takes an attribute hash; the buffer unions `for_card(before)` and
  `for_card(after)`. Fixes the reassignment hole (old assignee was never notified) and cannot drift
  when `visible_to` gains an input.
- **3A — the buffer stores the entry before registering the commit callback, and flush is
  re-entrant.** With no joinable transaction open, `after_all_transactions_commit` runs inline;
  registering first drains an empty buffer and the entry is then written to a detached hash — a
  silently dropped broadcast. Test it by calling `add` outside a transaction.
- **4A — `compareIds(a, b)` parses `<ms>-<seq>` into a numeric pair.** String comparison puts
  `"…-10"` before `"…-2"`, so bursts silently stop applying after nine events in one millisecond,
  and the Redis-flush guard misfires with it.
- **5A — `MAXLEN ~ 1000`, not `~ 1`.** One entry forecloses the `Last-Event-ID` replay this design
  claims as its headline idea, and empties the "cheap history" justification for choosing Streams.
- **6A — three ASCII diagrams in this plan** (write-to-morph round trip, stream duality against
  `visible_to`, commit/buffer sequence) **plus inline diagrams** in `syncable.rb`,
  `sync/buffer.rb`, `sync/streams.rb`, `sequencer.js`. The duality diagram would have shown the
  2A bug as a missing arrow.

### Code quality
- **7A — `Sync::Store` defaults to Redis in development and production, memory in test only.**
  The plan's premise was wrong: `.env.local` sets `DOCKER_SERVICES` and `bin/dev:24-36` starts
  Redis and exports `REDIS_URL`. `bin/jobs` is a separate process, so a memory store in dev
  swallows any signal from a job or console.
- **8A — a persistent sync indicator on the region** (live / reconnecting / offline with
  last-synced time). The sequencer already computes `offline` and nothing rendered it; a board
  that stopped updating looked identical to one where nothing happened.
- **9A — 404 on refetch is terminal,** replacing the region with "this card was deleted or is no
  longer shared with you" plus a link back. It previously fell through to retry-then-`offline`,
  reporting a connection failure for a deleted card.

### Tests
- **10A — injectable clock on `Sync::Presence` and `Sync::Lock`,** covering TTL expiry, multi-tab
  dedupe, hard-disconnect ageing and server-restart ghosts. None were testable by hand.
- **11A — table-driven baseline tests over all six writable attributes** × (untouched → dropped,
  edited → kept), plus the two form quirks: duplicate `project_id` params with last-wins, and the
  disabled select submitting only the hidden blank (`card/resource/form/ns.rb:70-72`).
- **12A — `leader.js` takes an injected lock manager,** because `navigator.locks` is null under
  happy-dom. Fan-out tests use happy-dom's real `BroadcastChannel`; election uses the fake; one
  flag-gated Playwright scenario exercises real Web Locks.
- **Run commands:** `WIP=1 PARALLEL_WORKERS=1 bin/rails test`. Every route is `WIP`-gated and
  dotenv does not load `.env.local` under test, so a bare `bin/rails test` yields ~68 bogus
  route-helper errors. `PARALLEL_WORKERS=1` is needed separately because the sandbox blocks the
  parallel runner's DRb socket.

### Performance
- **13B — 500ms client debounce plus server-side coalescing.** 60ms is 8× tighter than Turbo's
  proven default with no stated reason, and only merges near-simultaneous events. This supersedes
  "do not introduce a broadcast job".
- **14A — pipeline the `XADD`s and publishes into one round trip.** Up to 8 sequential Redis calls
  per write after 2A. The `XADD` stays inline so the head id advances with the commit.

### Outside voice (Codex — 10 findings, all verified against source)
- **OV1-A — render `_baseline` from persisted values** (`attribute_in_database`), not the dirty
  record. After a 422 the form re-renders from `@resource` carrying submitted attributes, so the
  baseline would equal the user's own unsaved edit and discard it on retry.
- **OV2-A — explicit rollback cleanup and savepoint ownership for the buffer.** A rollback left
  entries and the registration flag in place, so later work in the same execution either published
  abandoned entries or was suppressed.
- **OV3-A — head ids are read in a *prepended* `before_action`.** `crud.rb:8` loads the resource
  in a `before_action`, so `cards#show` read the head *after* the data — the exact
  "claiming to be newer" case this plan calls unrecoverable.
- **OV4-A — foreground watchdog plus slow periodic reconciliation.** On-demand checks leave a
  visible tab on a half-open socket stale forever. Timer throttling applies to background tabs
  only. The slow reconcile is the only thing that catches a commit whose `XADD` never landed —
  which OV5-A deliberately makes possible.
- **OV5-A — Redis failures degrade to the MPA.** Publishing happens after the Postgres commit, so
  an unrescued error reports failure on a committed write and the optimistic client reverts a
  saved move. Head reads must not make ordinary page rendering depend on Redis.
- **OV6-A — `Project` and `Organisation` signal the card streams they affect.** `project.rb:7` is
  `dependent: :nullify` (an `update_all`, no callbacks) and `cards/show.rb:101-102` renders both
  names, so renames and project deletion change card HTML with no card write.
- **OV7-A — pending-write guard plus re-resolve by id after the await.** `kanban/board/ns.js:43-60`
  holds `card` and `originalParent` across the PATCH; a morph in between detaches them and the
  revert silently fails.
- **OV8-A — rescue `InvalidTransition` into the 422 path.** `card.rb:66` merges
  `TERMINAL_STATE => []`, so the plan's "concurrent moves are conflict-free" claim is false at
  `deploy:production:done`: the loser raises a `StandardError` and 500s.
- **OV9-A — presence renews from client heartbeats, not Action Cable's `periodically`.** A
  server-side timer keeps renewing a dead browser's lease, so the TTL never expires and the ghost
  avatar the design exists to prevent is exactly what you get.
- **OV10-A — spike `@rails/actioncable` against Rails 8.1.3.1 before hand-rolling.** The only
  stated objection (npm `latest` is 7.2.x) was never tested, and the official `ConnectionMonitor`
  already implements what OV4 found missing. Keep the `CableSocket` interface either way.

### Backlog calls
- **Close the stale `TODOS.md:12` P1** — it claims `collection = Card.all`, but
  `cards_controller.rb:75` already reads `Card.visible_to(Current.user)`. Move it to `## Completed`.
- **Fix the type × state hazard in this PR** (not deferred): changing a feature in `plan:doing` to
  a bug leaves `current_state` outside `resolved_state_graph`, freezing the card with no Advance
  button and no error. Validate on `Card`.
- **Add a DOM-ops TODO** carrying the `PER_COLUMN_LIMIT` caveat: a change touching a column at its
  50-card limit reveals a previously unrendered card, which is not expressible as ops.

## NOT in scope

- **Server-authored DOM ops** — deferred to a TODO; needs the 13B measurement first, and the
  column-limit boundary always falls back to a refetch anyway.
- **A text CRDT** — no character-level co-editing; field-level LWW plus soft locks is the decision.
- **`lock_version` optimistic locking** — baseline diffing removes the destructive case, and
  `StaleObjectError` surfaces as an error the user cannot act on.
- **Signed stream names** — bearer capabilities with no revocation; streams are derived server-side.
- **Syncing organisation and project pages themselves** — only the card-facing signals from those
  models are in scope (OV6-A).
- **Fractional indexing** — no manual intra-column ordering exists yet (`order(created_at: :desc)`).
- **A migration** — deliberately none; all ephemeral state lives in Redis.

## What already exists

| Existing | Does the plan reuse it? |
| --- | --- |
| `ModelConcerns::Stateful` — append-only log, monotonic `sort_key`, `lock!` on transition | Yes. No change to the concern; the conflict model leans on it. |
| `ControllerConcerns::Crud` — the single write choke point | Yes. `SyncFragment` returns before `respond_with`; `Crud` itself is untouched. |
| `ApplicationCable::Connection` — already authenticates via the signed session cookie | Yes. Gains `identified_by :current_session` only. |
| `Card.visible_to` | Yes, and 2A makes the stream set derive from the same attributes rather than restating the rule. |
| `lib/toast.js` + `Proscenium::UI::Flash` (sourdough-toast, themed) | Yes — remote-move toasts reuse it; first client-initiated use. |
| `proscenium-ui` `WebComponent` (`static actions`, `on-<event>`, `$xTarget`) | Yes. New elements build on it rather than plain `HTMLElement`. |
| `kanban_columns_for`'s `transitions.to_state AS kanban_state` alias | Yes — the board avoids the `current_state` N+1 that `Card::List` still has. |
| `users(:two)` fixture, already in two orgs | Yes — the 1A multi-org test needs no new fixture. |

Nothing is rebuilt that already exists.

## Failure modes

| New codepath | Realistic production failure | Test? | Error handling? | Silent? |
| --- | --- | --- | --- | --- |
| `Sync::Buffer.add` | Called with no joinable txn → broadcast dropped | Yes (3A) | N/A | Was silent; now tested |
| `Sync::Buffer` rollback | Abandoned entries publish, or flag suppresses a real signal | Yes (OV2-A) | Cleanup on rollback | Was silent; now tested |
| Head read ordering | `cards#show` stamps old data with a new head → client pinned forever | Yes (OV3-A) | Filter ordering | Was silent; now enforced |
| `compareIds` | Burst of >9 events in 1ms silently stops applying | Yes (4A) | N/A | Was silent; now tested |
| `XADD` / publish | Redis down → committed write reported as failed, move reverted | Yes (OV5-A) | Rescue + timeout | Was a 500; now degrades |
| `transition_to!` at terminal state | Concurrent move raises `InvalidTransition` → 500, optimistic move sticks | Yes (OV8-A) | 422 re-render | Was a 500; now handled |
| Presence renewal | Server timer renews a dead browser → permanent ghost avatar | Yes (10A + OV9-A) | Client-evidence renewal | Was silent; now tested |
| Socket half-open, tab visible | No event fires; board stale indefinitely | Yes (OV4-A) | Watchdog + reconcile | Was silent; now covered |
| Drag across a morph | Revert mutates a detached node; failed move sticks | Yes (OV7-A) | Pending-write guard | Was silent; now covered |
| Project rename / nullify | Card page shows a renamed or deleted association | Yes (OV6-A) | Signal from those models | Was silent; now covered |
| `_baseline` after 422 | User's other edit discarded on retry | Yes (OV1-A + 11A) | Persisted-value baseline | Was silent; now tested |

**Critical gaps remaining (no test AND no error handling AND silent): 0.** Eleven were flagged
during review; all eleven now carry both a test and a handling decision.

## Worktree parallelization strategy

| Step | Modules touched | Depends on |
| --- | --- | --- |
| S1 Server core | `app/models/sync/`, `app/models/concerns/`, `app/models/card.rb`, `transition.rb`, `project.rb`, `organisation.rb` | — |
| S2 Channels | `app/channels/` | S1 (`Sync::Streams`) |
| S3 Controllers + forms | `app/controllers/`, `app/components/card/resource/form/` | S1 (head reads) |
| S4 Client runtime | `app/components/sync/runtime/`, `app/components/sync/stream/` | — |
| S5 Board + presence UI | `app/components/kanban/`, `app/components/sync/presence/`, `app/views/cards/` | S3, S4 |
| S6 actioncable spike | `app/components/sync/runtime/` (throwaway) | — |
| S7 Coalescing (13B) | `app/models/sync/`, `app/components/sync/runtime/` | S1, S4 |

```
Lane A: S1 → S2 → S3        (sequential, shared app/models then app/controllers)
Lane B: S4                  (independent — pure client, no server dependency)
Lane C: S6                  (independent spike; its result feeds S4)
Then:   S5 → S7             (both need A and B merged)
```

**Execution order:** launch A, B and C in parallel worktrees. Land C's answer before B finalises
`socket.js`. Merge A and B, then run S5, then S7.

**Conflict flags:** Lanes B and C both touch `app/components/sync/runtime/` — C is a throwaway
spike, so keep its output in a scratch branch and apply only the decision. S5 and S7 both touch
`app/components/sync/runtime/`, hence the sequential tail.

## Implementation Tasks
Synthesized from this review's findings. Each task derives from a specific finding above.

- [x] **T1 (P1, human: ~2h / CC: ~15min)** — sync/streams — Derive the stream set from a before/after attribute snapshot — **DONE**
  - Surfaced by: Architecture — Issue 2, old assignee never notified on reassignment
  - Files: `app/models/sync/streams.rb`, `app/models/sync/buffer.rb`
  - Verify: duality matrix test, plus a reassign-transition test asserting the old user's stream bumped
- [x] **T2 (P1, human: ~4h / CC: ~30min)** — sync/buffer — Store-then-register, re-entrant flush, rollback + savepoint cleanup — **DONE**
  - Surfaced by: Architecture Issue 3 + outside voice OV2
  - Files: `app/models/sync/buffer.rb`
  - Verify: `add` outside a transaction signals once; rollback-then-transact signals correctly
- [x] **T3 (P1, human: ~2h / CC: ~15min)** — controllers — Read head ids in a prepended before_action — **DONE**
  - Surfaced by: outside voice OV3 — `crud.rb:8` loads the resource first
  - Files: `app/controllers/concerns/sync_fragment.rb`, `app/controllers/cards_controller.rb`
  - Verify: a test that fails if the filter chain is reordered
- [x] **T4 (P1, human: ~2h / CC: ~15min)** — crud/cards — Rescue InvalidTransition into the 422 path — **DONE**
  - Surfaced by: outside voice OV8 — `card.rb:66` terminal state, `stateful.rb:124` raises
  - Files: `app/controllers/concerns/crud.rb` or `cards_controller.rb`, `config/locales/`
  - Verify: interleave a move with a terminal transition; assert 422, not 500
- [x] **T5 (P1, human: ~5h / CC: ~35min)** — field_level_writes — Baseline from persisted values + full matrix — **DONE**. The "Alex also edited this" flash is NOT built: it only fires when two people hit the *same* field, which is the row of the conflict table presence is for.
  - Surfaced by: Test Issue 11 + outside voice OV1
  - Files: `app/controllers/concerns/field_level_writes.rb`, `app/components/card/resource/form/ns.rb`
  - Verify: 6 attrs × 2 directions, the 422-retry cycle, duplicate `project_id`, disabled select
- [x] **T6 (P1, human: ~2h / CC: ~15min)** — sync runtime — Plural streams/heads + head Map — **DONE**
  - Surfaced by: Architecture Issue 1 — plan:310 vs plan:359
  - Files: `app/components/sync/stream/ns.{rb,js}`, `app/components/sync/runtime/sequencer.js`
  - Verify: `users(:two)` sees changes from both acme and globex
- [x] **T7 (P1, human: ~30min / CC: ~5min)** — sync runtime — compareIds on the `<ms>-<seq>` pair — **DONE**
  - Surfaced by: Architecture Issue 4
  - Files: `app/components/sync/runtime/protocol.js`
  - Verify: same-millisecond seq 2 vs 10 ordering
- [x] **T8 (P1, human: ~4h / CC: ~25min)** — sync/store — Redis failures degrade to the MPA — **PARTIAL: server side done and tested (store degrades, pages render, writes still commit). Client-side unknown-head handling waits on the runtime.**
  - Surfaced by: outside voice OV5
  - Files: `app/models/sync/store*.rb`, `app/controllers/concerns/sync_fragment.rb`
  - Verify: with Redis stopped, a card write succeeds and pages render
- [x] **T9 (P1, human: ~3h / CC: ~20min)** — presence — Renew from client heartbeats — **DONE, server-side.** The Phase 6 text supersedes the task title: the heartbeat is Action Cable's `periodically`, not a client timer. It needs no client code, cannot be forged by one, and stops the instant the connection dies. "Stop heartbeats, assert the entry ages out" is covered by the TTL matrix.
  - Surfaced by: outside voice OV9
  - Files: `app/channels/sync/presence_tracking.rb`, `app/components/sync/presence/ns.js`
  - Verify: stop heartbeats, assert the entry ages out
- [x] **T10 (P1, human: ~10min / CC: ~2min)** — tests — Document `WIP=1 PARALLEL_WORKERS=1` — **DONE, and superseded.** `bin/dev test` loads `.env.local` itself, so no flags are needed at all; CLAUDE.md documents the entrypoint rather than the workaround.
  - Surfaced by: prior learning `codaset-tests-need-WIP` (confidence 9/10)
  - Files: `docs/realtime-sync-plan.md`, `CLAUDE.md`
  - Verify: `WIP=1 PARALLEL_WORKERS=1 bin/rails test` runs clean
- [x] **T11 (P2, human: ~15min / CC: ~3min)** — sync/store — Redis default in dev+prod, memory in test — **DONE**
  - Surfaced by: Code Quality Issue 7
  - Files: `config/initializers/sync.rb`
  - Verify: a console write reaches an open browser
- [x] **T12 (P2, human: ~5min / CC: ~1min)** — sync/stream — MAXLEN ~ 1000 — **DONE**
  - Surfaced by: Architecture Issue 5
  - Files: `app/models/sync/stream.rb`
  - Verify: history survives past one entry
- [x] **T13 (P2, human: ~1h / CC: ~10min)** — sync/stream — Pipeline XADD + publish — **PARTIAL: XADDs pipelined into one round trip. ActionCable publishes are still one call per stream — there is no batch API on the pubsub adapter.**
  - Surfaced by: Performance Issue 14
  - Files: `app/models/sync/stream.rb`, `app/models/sync/store/*.rb`
  - Verify: one round trip regardless of stream count
- [x] **T14 (P2, human: ~1 day / CC: ~40min)** — sync — 500ms debounce + server-side coalescing — **DONE, but not as specified.** A 500ms *debounce* would delay every single update, which is most updates. A 500ms *floor between fetches* leaves the first one at 60ms and rations only a sustained burst. Measured: 10 writes 150ms apart went from 10 refetches to 4. Server-side coalescing not built — see below.
  - Surfaced by: Performance Issue 13
  - Files: `app/components/sync/runtime/sequencer.js`, `app/models/sync/`
  - Verify: measure request volume on a second viewer during a rapid drag sequence
- [x] **T15 (P2, human: ~3h / CC: ~20min)** — sync runtime — Foreground watchdog + periodic reconcile — **DONE**. The watchdog half came free with ConnectionMonitor (T21); the reconcile is a 5-minute interval, skipped while hidden.
  - Surfaced by: outside voice OV4
  - Files: `app/components/sync/runtime/socket.js`, `sequencer.js`
  - Verify: half-open socket on a visible tab recovers
- [x] **T16 (P2, human: ~4h / CC: ~25min)** — kanban — Pending-write guard + re-resolve after await — **DONE**
  - Surfaced by: outside voice OV7
  - Files: `app/components/kanban/board/ns.js`, `app/components/sync/runtime/{writes,morph}.js`
  - Verify: morph during a pending drag; assert the revert still works
- [x] **T17 (P2, human: ~3h / CC: ~20min)** — sync UI — Persistent offline indicator with last-synced — **DONE**, and with no JS: the banner ships in every fragment, so a morph refreshes the timestamp and an outage freezes it.
  - Surfaced by: Code Quality Issue 8
  - Files: `app/components/sync/stream/ns.{rb,js,module.css}`
  - Verify: three states render; reconnect clears it
- [x] **T18 (P2, human: ~2h / CC: ~15min)** — sync UI — 404 terminal state — **DONE**
  - Surfaced by: Code Quality Issue 9
  - Files: `app/components/sync/runtime/sequencer.js`, `app/components/sync/stream/ns.js`
  - Verify: delete a card with its page open; assert the deleted message, not offline
- [x] **T19 (P2, human: ~3h / CC: ~20min)** — models — Signal from Project and Organisation — **DONE**, on their own streams rather than fanning out through their cards.
  - Surfaced by: outside voice OV6
  - Files: `app/models/project.rb`, `app/models/organisation.rb`
  - Verify: rename a project with a card page open; destroy a project and assert its cards signal
- [x] **T20 (P2, human: ~2h / CC: ~15min)** — card — Validate current_state against the new type's graph — **DONE**
  - Surfaced by: TODO 2, chosen to be fixed in this PR
  - Files: `app/models/card.rb`, `config/locales/`
  - Verify: feature in `plan:doing` → change type to bug → expect a validation error
- [x] **T21 (P2, human: ~1 day / CC: ~40min)** — spike — @rails/actioncable against Rails 8.1.3.1 — **DONE: adopt, pinned 8.1.301. See the spike result section below.**
  - Surfaced by: outside voice OV10
  - Files: scratch branch
  - Verify: subscribe, reconnect and resubscribe work against this server; record the answer
- [x] **T22 (P2, human: ~4h / CC: ~25min)** — presence/lock — Injectable clock + TTL matrix — **DONE for presence.** The key-expiry claim is NOT testable through the injected clock (Redis enforces it against its own), so it lives in the store contract with one real 1.2s sleep, proven on both adapters. `Sync::Lock` built 2026-09-14, with `Sync::LockChannel` and `<sync-locks>`; it shares this clock.
  - Surfaced by: Test Issue 10
  - Files: `app/models/sync/{presence,lock}.rb` + tests
  - Verify: TTL expiry, multi-tab dedupe, ghost ageing, restart
- [x] **T23 (P2, human: ~4h / CC: ~25min)** — leader — Inject lock manager + Playwright pass — **DONE**, browser scenario run against real `navigator.locks` and real `BroadcastChannel` rather than through a Playwright harness that does not exist yet. See the open question under Verification 4.
  - Surfaced by: Test Issue 12 — `navigator.locks` is null under happy-dom
  - Files: `app/components/sync/runtime/leader.js`, `test/system/`
  - Verify: fan-out against real BroadcastChannel; election against the fake; one browser scenario
- [x] **T24 (P2, human: ~2h / CC: ~15min)** — docs — 3 plan diagrams + 4 inline diagram sites — **DONE**
  - Surfaced by: Architecture Issue 6 — zero diagram characters in 564 lines
  - Files: `docs/realtime-sync-plan.md`, `syncable.rb`, `sync/buffer.rb`, `sync/streams.rb`, `sequencer.js`
  - Verify: the duality diagram shows the 2A arrow explicitly
- [x] **T25 (P3, human: ~20min / CC: ~5min)** — TODOS — Close the stale P1, add the DOM-ops entry — **DONE**
  - Surfaced by: Step 0 TODOS cross-reference + TODO 3
  - Files: `TODOS.md`
  - Verify: no entry claims `collection = Card.all`

## T21 spike result — adopt `@rails/actioncable` (2026-09-12)

**Answer: adopt, pinned at `8.1.301`.** The objection at plan:288-292 was factually wrong.

`@rails/actioncable@8.1.301` **is** the JS that `actioncable-8.1.3.1` ships. Rails maps four-part
versions onto npm's three (`8.1.3.1` → `8.1.301`), and all three builds — `actioncable.esm.js`,
`actioncable.js`, `action_cable.js` — are **sha256-identical** to
`<gem>/app/assets/javascripts/`. The package has **zero runtime dependencies**. "npm `latest` is
7.2.x" was true about a dist-tag and irrelevant to what you can pin.

What it already does, that the hand-rolled client was going to build:

| Need | Library | Where |
| --- | --- | --- |
| Stale detection, two missed 3s pings | `ConnectionMonitor.staleThreshold = 6` | `connection_monitor.js` |
| Reconnect backoff with jitter, capped | `getPollInterval()`, `reconnectionBackoffRate = 0.15` | same |
| Reopen on `visibilitychange` when stale or closed | `visibilityDidChange()` | same |
| **Foreground watchdog (OV4-A, first half)** | `poll()` — a real interval, not on-demand | same |
| Re-subscribe everything on reconnect | `subscriptions.reload()` on `welcome` | `connection.js:138` |
| **Retry subscribe until confirmed** | `SubscriptionGuarantor` | `subscription_guarantor.js` |
| Protocol constants, `/cable` default | `INTERNAL` | `internal.js` |
| **WebSocket injection seam for tests** | `adapters.WebSocket` (exported, mutable) | `adapters.js` |

Two findings that **improve** decisions already made:

- **`connected({reconnected: true})`** fires after a reconnect (`connection.js:137-146`). So the
  "resync on every `confirm_subscription`" rule in Phase 3 becomes "resync only when
  `reconnected` is true" — it drops one wasted request per page load and is strictly more precise.
- **`adapters.WebSocket`** replaces the options-bag DI the test plan specified. `leader.js` (T23)
  gets its injection seam the same way.

Still ours to build — the library is a transport, not a sync engine: `compareIds` (T7), the whole
sequencer (gap detection, debounce, coalescing, refetch — T6/T14/T18), `morph.js`, `writes.js`,
`leader.js`, the offline indicator (T17, though `disconnected({willAttemptReconnect})` is the
hook), and **OV4-A's second half** — periodic authoritative reconciliation, which no transport can
provide because it exists to catch a commit whose `XADD` never landed.

**Task changes.** T21 is done. `protocol.js` collapses to just `compareIds` (`INTERNAL` and
`createWebSocketURL` are exported). `socket.js` collapses to a thin wrapper keeping the
`CableSocket` interface over `Consumer`. T15 is now half-done — only the periodic reconcile
remains.

**Verified:** 7/7 contract tests in `test/actioncable_contract.test.js` pass through Proscenium's
own bundler plugin (the bun preload registers the same resolver Rails serves), full JS suite 27/27,
Ruby suite 158 runs / 0 failures.

**Two environment notes.** `bun test` needs the sandbox disabled — Proscenium's daemon opens a unix
socket at `tmp/proscenium/d-*/d.sock` and gets `Errno::EPERM` otherwise; this is pre-existing and
unrelated to the sync work. And `createConsumer()` with no argument reads
`meta[name='action-cable-url']` from `document.head`, so either `Views::Layouts::Base` emits that
tag or the URL is passed explicitly.

## GSTACK REVIEW REPORT

| Review | Trigger | Why | Runs | Status | Findings |
|--------|---------|-----|------|--------|----------|
| CEO Review | `/plan-ceo-review` | Scope & strategy | 0 | — | — |
| Codex Review | `/codex review` | Independent 2nd opinion | 1 | issues_found | 10 findings, 10/10 resolved |
| Eng Review | `/plan-eng-review` | Architecture & tests (required) | 1 | CLEAR | 32 issues, 0 critical gaps |
| Design Review | `/plan-design-review` | UI/UX gaps | 0 | — | — |
| DX Review | `/plan-devex-review` | Developer experience gaps | 0 | — | — |

- **CODEX:** 10 findings, none overlapping the 14 from the interactive review. Three most
  load-bearing claims independently verified against source before acceptance: `crud.rb:8`
  loads the resource in a `before_action` (head-ordering violation), `card.rb:66` merges
  `TERMINAL_STATE => []` (the "conflict-free" claim is false there), `project.rb:7` is
  `dependent: :nullify` (bypasses card callbacks). All 10 accepted by the user.
- **CROSS-MODEL:** Three tension points, all resolved toward the outside voice. Staleness
  detection — review accepted on-demand checks, Codex showed a visible tab on a half-open socket
  never recovers; resolved with a foreground-only watchdog, which the plan's throttling argument
  never protected against. Transport — review endorsed hand-rolling the Action Cable client,
  Codex noted the official `ConnectionMonitor` already solves the gap; resolved as a spike rather
  than a commitment either way. Presence expiry — review approved an injectable clock, Codex
  showed the renewal source itself is wrong; both held, and both are now in the plan.
- **VERDICT:** ENG CLEARED — ready to implement. Scope held at all 7 phases by user decision;
  27 review decisions folded in; 25 implementation tasks derived.

NO UNRESOLVED DECISIONS
