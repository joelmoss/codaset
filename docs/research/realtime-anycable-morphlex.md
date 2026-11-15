# Two possible upgrades to real-time sync: AnyCable and Morphlex

Checked on **2026-11-14** against primary sources only: the projects' own docs and source on GitHub, the npm registry and rubygems. Facts about Codaset come from the repo. I mark each claim as **read** (a source says it), **experiment** (I ran it), or **inferred** (my reasoning, not stated by a source).

## 0. Decision (2026-11-15)

**Morphlex adopted** in place of Idiomorph, after an audit found every form field has a `name` or
`id` (the docs search field was the one exception, fixed in `052a083`). Kept every existing morph
policy on Morphlex's hooks; added `preserveChanges`. JS tests, the two-browser system tests and a
real-browser check (a changed, unfocused select survived a live update) pass. AnyCable: no action.

## 1. Verdicts and recommendation

| Question | Verdict | One-line reason |
| --- | --- | --- |
| AnyCable reliable streams replacing our Redis stream-id machinery | **Don't adopt for this purpose** | Its offsets are allocated inside the Go server, after our commit. They never reach the Rails render path, so they cannot be the `heads` stamped on a fragment. What it replays is signals, and our recovery replays nothing. |
| AnyCable as a pure transport swap (scale/ops) | **Not now; revisit only if Action Cable's connection cost bites** | A new Go process, and `LockChannel` uses channel instance variables, which AnyCable does not support. The Redis-backed history that would suit multi-node is Pro. |
| Morphlex in place of idiomorph 0.8 | **Test further, behind a flag; no swap yet** | In real Chromium it keeps typed values and open `<details>`/`<dialog>` with no callbacks at all (`preserveChanges`), which idiomorph does not. It does not remove the need for our `aria-expanded`/`style` policy. It is 4x the size, and 2.0.0 is five weeks old. |

Short version:

- Our design was built so that the transport only has to deliver a hint. Correctness comes from "the client holds an id that came from a fragment it rendered, and anything different triggers a refetch". A better transport cannot improve that and AnyCable's offsets cannot take its place.
- Morphlex is a real improvement in how much user state a morph keeps, and it removes about half of our `keepAttribute`/`keepNode`/dirty-tracking code. The gaps it does not fill (client-owned attributes) are the ones that took the most work. The package is too young, and its defaults differ in ways that need an app-level test pass first.

## 2. Question 1: AnyCable

### 2.1 What it is today

- **Server**: AnyCable is a Go WebSocket/SSE server. The repo `anycable/anycable-go` is **archived**; the server now lives in `anycable/anycable` ("Realtime server for reliable two-way communication to power-up any backend", MIT). Latest release **v1.6.21, 2026-11-13**, with commits the same day. Source: <https://github.com/anycable/anycable> (GitHub API: `pushed_at` 2026-11-13, `archived: false`); <https://github.com/anycable/anycable-go> (`archived: true`, last release v1.5.6, 2024-10-21).
- **Ruby side**: `anycable` gem 1.6.4 (2026-04-02) and `anycable-rails` 1.6.2 (2026-04-02), both MIT. <https://rubygems.org/gems/anycable>, <https://rubygems.org/gems/anycable-rails>.
- **JS client**: `anycable/anycable-client`; npm `@anycable/web` 1.1.1 (2026-01-28), `@anycable/core` 1.1.7 (2026-08-14), MIT. <https://www.npmjs.com/package/@anycable/web>, <https://www.npmjs.com/package/@anycable/core>.
- **Editions**: the README names the OSS server (MIT) plus [Pro](https://docs.anycable.io/pro) and a [managed offering](https://plus.anycable.io) (<https://github.com/anycable/anycable/blob/main/Readme.md>). The Pro page lists, among other things, "Multi-node streams history", adaptive RPC concurrency, binary formats, long polling and lower memory per connection (<https://docs.anycable.io/pro>). It states no price. The page itself says nothing about what AnyCable+ is beyond the editions comparison; I did not chase that further.
- **Maintenance**: very active; the 1.6.x line ships roughly every few weeks (CHANGELOG: 1.6.17 on 2026-09-24, 1.6.18 on 2026-10-09, 1.6.19 on 2026-10-15, 1.6.20 on 2026-10-21, 1.6.21 on 2026-11-13) <https://github.com/anycable/anycable/blob/main/CHANGELOG.md>.

### 2.2 Reliable streams: what is actually guaranteed

All of this is from the docs and server source in `anycable/anycable` (main).

- **Claim**: the docs say reliable streams take delivery "from **at-most-once** to **at-least-once** and even **exactly-once**" (<https://github.com/anycable/anycable/blob/main/docs/reliable_streams.md>). The page does not explain the mechanism, and I found no ordering guarantee stated in the docs. I did read the in-memory broker source: it assigns a per-stream, increasing integer `offset` on each broadcast (`memstream.add`, `offset++`) and replays entries in offset order (`filterByOffset` in `broker/memory.go`). So per-stream order within one broker process is read from code; a cluster-wide ordering statement is not something I found.
- **Where offsets come from**: the broker registers each broadcast when it reaches the server and stamps `msg.Epoch` and `msg.Offset` (`Memory.HandleBroadcast`, `broker/memory.go`). A client receives `{"message":…, "stream_id":…, "offset":N, "epoch":"…"}` (sequence diagram in <https://github.com/anycable/anycable/blob/main/docs/broker.md>).
- **Epoch**: for the in-memory broker the epoch is a random 4-character id generated at process start (`NewMemoryBroker`: `nanoid.Nanoid(4)`). A restart changes it. `HistoryFrom` returns an error "unknown epoch" when the client's epoch differs, so every client's history request fails after a restart. This is read from `broker/memory.go`. The docs say the same in plainer words: "Since the data is stored in memory, it's getting lost during restarts."
- **How much history**: global defaults `--history_limit` 100 messages per stream and `--history_ttl` 300 s; `--sessions_ttl` 300 s. Settings are global, per-stream is "planned" (reliable_streams.md). The page calls it a "hot cache" that "is not intended to be used as a long-term storage".
- **What happens when history is exceeded**: the server answers the history request with a `reject_history` message and sends **no partial replay**; any error in `retreiveHistory` rejects the whole request (`Node.History` in `node/node.go`). The offset-too-old check is `ms.low > offset` and errors with "requested offset couldn't be found". The JS client turns this into an `info` event of type `history_not_found`, and the client README says the application should "fallback to a full state reset (e.g., a browser page reload)" (<https://github.com/anycable/anycable-client/blob/master/README.md>, "Handling history retrieval failures").
- **Backends**: memory (default, single node only); NATS JetStream (labelled "experimental"; needs at least 3 nodes for a cluster); Redis, which the docs mark as **Pro**: "AnyCable Pro comes with a Redis-based broker adapter" (reliable_streams.md). A Redis stream there is expired as a whole by `history_ttl`, not per message. So the OSS multi-node options are the experimental NATS one or none.
- **Requirements on the Rails side**: with a broker you "MUST configure a compatible broadcasting adapter (currently, `http` and `redisx`)". The broker registers each message once, and "when legacy adapters are used, enabling a broker has no effect" (broker.md). A pub/sub adapter is needed to fan out in a cluster.

### 2.3 Client side

- Reliable streams need the **AnyCable JS client** with the `actioncable-v1-ext-json` protocol: "Finally, at the client-side, you MUST use the AnyCable JS client" (reliable_streams.md). `@rails/actioncable`, which `socket.js` wraps today, cannot request history. The client offers an `@rails/actioncable`-shaped compatibility API (README section "Action Cable compatibility mode"), so the swap in `socket.js` is small in code terms. I did not test it against `actioncable_contract.test.js`, which pins `@rails/actioncable`'s stale-detection and reconnect behaviour; those pins would have to be rewritten.
- **How the client tracks position** (read from `packages/core/action_cable_ext/index.js`): `trackStreamPosition` stores `{epoch, offset}` per stream in memory, called while **parsing the incoming message**, before any application handler runs. The server has no per-client acknowledgement command. On reconnect with a restored session the client sends a `history` command with its stored positions; on a fresh subscribe it sends `history: {since, streams}`, where `since` defaults to the client start time (README: "By default, we use the current time").
- **What this means for our invariant ("adopt only after the morph succeeded")**: AnyCable's position is advanced on receipt, so the offset is not gated on application success. A message that arrives and whose handler then fails is never redelivered by AnyCable. That is precisely the failure mode our `Sequencer` is built around (header of `sequencer.js`). It follows that the application would still need its own "only adopt after morph" bookkeeping; AnyCable's offset could not be it. (Inference from the code above, not a statement in the docs.)
- **Leader-tab model**: positions live in the protocol object of whichever tab holds the cable, so they are per leader and lost on a leader handoff (inferred; the code keeps them as instance fields and nothing persists them). This is not a conflict as such: a new leader subscribes fresh and our `heads` transmit covers the gap, as it does today. But it means AnyCable's history would not give followers any continuity across a handoff either.

### 2.4 Rails compatibility and deployment

- **API**: anycable-rails supports `stream_from`, `transmit`-style channel actions, connection identifiers, parameterised subscriptions and broadcasting. Its compatibility table marks **custom stream callbacks** and **periodical timers** as unsupported, and "Subscription Instance Variables" as supported only through a separate `state_attr_accessor` mechanism (<https://github.com/anycable/anycable-rails/blob/master/docs/compatibility.md>). I did not find `transmit` listed in that table, and I did not verify it either way. **Check before relying on it**; our subscribe-time `heads` message depends on it. (Inferred: `BoardChannel` and `CardChannel` use only `stream_from` and `transmit`.)
- **Concrete incompatibility in our code**: `app/channels/sync/lock_channel.rb` keeps `@card_id`, `@held` and `@connection_id` on the channel instance. AnyCable's compatibility doc says plain instance variables are not supported ("Channel instance variables are not supported in AnyCable. Use state_attr_accessor instead."). So `LockChannel` needs a rewrite. In addition, reliable_streams.md warns that when a session is restored "no callbacks are invoked in the main application", so `unsubscribed`-driven lock cleanup would not run for a restored session unless `sessions_ttl` is set to 0.
- **RPC**: channels run in the Rails process via RPC, either gRPC (default; the `anycable` gem ships a gRPC server) or HTTP RPC mounted into the Rack app (`--rpc_host=http://localhost:3000/_anycable`), which "is a good alternative if you don't want to deal with separate gRPC servers" (<https://github.com/anycable/anycable/blob/main/docs/rpc.md>). HTTP RPC must be protected with a shared secret. Alternatives that avoid RPC for Rails code: signed streams (`$pubsub`) and JWT identification (<https://github.com/anycable/anycable/blob/main/docs/signed_streams.md>). Using them would move stream authorisation out of `CardChannel`/`BoardChannel`, which today derive the stream list from `Card.visible_to`. We would have to sign per-viewer stream tokens in the page, which is a larger change than a transport swap.
- **Broadcasts from Sidekiq/Puma**: with the `http` broadcast adapter anything that can reach `POST /_broadcast` can publish; that works from any process (broadcasting.md). Our write path already publishes from the commit hook, not from Sidekiq.
- **Extra process**: one more Go binary to deploy and monitor (plus the gRPC server process if gRPC is chosen). Today Action Cable runs inside Puma and Sidekiq is embedded, so this reverses a deliberate simplicity choice in `CLAUDE.md`.
- **Scale and performance**: the only numbers I found on a primary source are on the Pro page (about 18 KB per idle connection for Pro vs about 34 KB for OSS in a Node.js benchmark, <https://docs.anycable.io/pro>). That is the vendor's own benchmark, I did not reproduce it, and Action Cable's per-connection cost is not stated there. I make no scale claim for Codaset.

### 2.5 Mapping: our guarantee to AnyCable's equivalent

| Our guarantee or mechanism | AnyCable equivalent | Keep or replace |
| --- | --- | --- |
| **Monotonic per-stream id from `XADD`**, allocated after commit, *before* the page's data is read and stamped on every fragment (`SyncFragment`, `Sync::Store::Redis#head`) | Per-stream `offset`, allocated by the AnyCable broker when the broadcast arrives (`Memory.HandleBroadcast`). Not readable from Rails at render time. | **Keep.** The head must be readable in the Rails request that renders the HTML, before the query. An AnyCable offset is not available there (inferred from the architecture; no documented API lets Rails read a stream's current offset). |
| **Head adopted only from a rendered fragment, only after a successful morph** (`Sequencer#adopt`) | Offset recorded on **receipt**, in the protocol parser, with no server-side acknowledgement. | **Keep.** AnyCable's tracking does not fit; it advances on receipt, not on application success. |
| **Gap detection on a signal**: `held !== signalled` triggers a refetch, in either direction | Offsets are only comparable within one `epoch`; an epoch change is a rejection, not a comparison. | **Keep.** Our rule is direction-blind on purpose, so it survives Redis flushes and restarts without a protocol for it. |
| **Catch-up after reconnect**: the subscribe `heads` transmit mismatches the held head, so one refetch runs (`CardChannel#subscribed`) | History replay: the server resends missed *messages* from the hot cache, or `reject_history` if too old or the epoch changed. | **Keep ours.** Replaying N signals to cause one refetch is strictly worse than one comparison and one refetch. Ours has no window: it works after any outage length, AnyCable's stops at 100 messages or 300 s. |
| **Redis Streams retention** (`MAXLEN ~ 1000`; only the latest id is ever read) | `history_limit` 100 / `history_ttl` 300 s; Redis broker is Pro. | **Keep.** Ours is cheaper to run and is not Pro-gated. |
| **Delivery of the signal itself** (at-most-once Action Cable broadcast) | At-least-once with history (read from docs; not independently tested). | **Could replace**, but we do not need it: a lost signal is healed by the next subscribe or the reconcile (`Sequencer#resync`). The plan already accepts that. |
| **Per-viewer authorisation via `Card.visible_to` in `subscribed`** | RPC mode keeps channel classes (instance-variable caveat). Signed streams/JWT replace them. | **Keep** `Card.visible_to`; it is a security property, not a transport detail. |
| **Leader tab (Web Locks + BroadcastChannel)** | Nothing equivalent; the client has no cross-tab sharing in the files I read. | **Keep.** Independent of the server. |
| **Locks roster (`LockChannel`)** | Presence exists in AnyCable (broker has presence; Redis-backed presence needs Redis 7.4+, per reliable_streams.md). | Out of scope here; note that `LockChannel` needs a rewrite for AnyCable regardless. |

**Net**: AnyCable's history could in principle replace the "missed signal" healing path, but that path is already covered, more cheaply and with no window, by the subscribe-time `heads` transmit and the reconcile. Adopting it would add a process, a client swap, a channel rewrite and (for multi-node history) a Pro licence, and the part of our design that actually carries correctness would stay.

If the real motivation is connection cost or memory at high concurrency, that is a separate decision from reliability; evaluate it with a load test on our own traffic, not by assuming the reliability story justifies it.

## 3. Question 2: Morphlex

### 3.1 What it is

- **Author / repo**: Joel Drapper; <https://github.com/yippee-fun/morphlex> (earlier README images live under `phlex-ruby/morphlex`). MIT. npm `morphlex`, latest **2.0.0 (2026-10-13)**, created 2024-02-24 (<https://registry.npmjs.org/morphlex>). Last push 2026-10-17; 215 stars (GitHub API); not archived.
- **Churn**: 1.0.1 (Nov 2025) through 1.4.0 (Mar 2026) and then a 2.0.0 whose release notes say "This is a big release. The API is the same ... But a lot of behaviour has changed. Form state now behaves the same way every time ..." (<https://github.com/yippee-fun/morphlex/releases/tag/2.0.0>). That is five weeks old, with a documented behaviour change in the exact area we care about.
- **Size**: `dist/morphlex.min.js` is 50,039 bytes, **16,810 bytes gzipped** (`gzip -9`, my measurement, 2.0.0). idiomorph 0.8.0 `dist/idiomorph.min.js` is 10,587 bytes, **3,789 bytes gzipped**. So roughly 4.4x larger. The source is 4,562 lines of TypeScript (`src/morphlex.ts`).
- **API**: `morph`, `morphInner`, `morphDocument`; string or node targets (README, <https://github.com/yippee-fun/morphlex/blob/main/README.md>). `morphInner(from, to)` needs both elements to have the same tag name, and a string target "must contain exactly one element". So our `innerHTML` style becomes `morphInner(host, '<sync-stream>…</sync-stream>')`, a small wrapper change.
- **Self-reported comparison**: the README claims it passes 32/33 of its own scenarios against seven other morphers, idiomorph 21/33. That is the author's own test set, written for his library, so treat it as a description of what Morphlex does and not as an independent benchmark. It also says the suite runs only in real browsers, with 100% coverage and fuzzers.

### 3.2 Matching algorithm vs idiomorph 0.8.0

Both read from source/README.

- **Idiomorph 0.8.0** (`node_modules/idiomorph/dist/idiomorph.esm.js`): matches children with id sets (the set of ids inside an element's subtree, built bottom-up), plus a "soft match" (same tag, no conflicting ids) with look-ahead that aborts after two future soft matches "to reduce churn" (lines ~396-451). Uses `moveBefore` where present, with fallback (lines ~601-620). Focus: `restoreFocus` re-focuses the active input/textarea by id and restores its selection; `ignoreActiveValue` skips attribute sync on the active element (lines ~213-241, ~833-851). Form values: `syncInputValue` and `syncBooleanAttribute` for `checked`/`disabled`/`selected`. There is **no** special handling of `<details>`/`<dialog>` `open` that I could find in the file (my grep for `details`/`dialog` returned nothing).
- **Morphlex 2.0.0**: pairs children in a fixed order (README "How matching works"): identical node; element differing only by user form changes; same `id`; contains a shared `id`; with `preserveChanges`, a changed checkbox/radio/option by the choice it makes; same non-empty `name`/`href`/`src`; finally same tag when neither has an id or a non-empty name and neither is a form control. Then it moves the fewest nodes using a longest-increasing-subsequence (README: "Morphlex finds the longest increasing subsequence") and `moveBefore` when the browser has it. Elements with a unique `id` can **move across parents** (idiomorph does this too, via its pantry/`persistentIds`). A form control without `id` or `name` is **replaced** if any of its markup changes, losing value and focus; that is deliberate ("so what the user typed into one field never turns up in another").
- **Focus**: Morphlex always keeps focus, caret and selection when the focused element moves, even across parents, and has a fallback for browsers without `moveBefore`. There is no option to turn this off or on; idiomorph has `restoreFocus` and `ignoreActiveValue`.
- **Custom elements**: Morphlex treats form-associated custom elements as form controls (needs `id`/`name`) and replaces an element if its `is` attribute differs. `<template>` content is replaced wholesale. Neither library knows about our `data-sync-*` markers.

### 3.3 Our callbacks vs Morphlex hooks

| Today (`morph.js`, idiomorph) | Morphlex 2.0.0 equivalent | Note |
| --- | --- | --- |
| `beforeNodeMorphed(node)` returns false to skip (`keepNode`) | `beforeNodeVisited(fromNode, toNode)` | Equivalent. Morphlex does not call it for nodes already identical. |
| `beforeNodeRemoved(node)` | `beforeNodeRemoved(node)` | Equivalent. |
| `beforeAttributeUpdated(name, element, type)` (`keepAttribute`) | `beforeAttributeUpdated(element, name, newValue)` | **Argument order differs** (element first); `newValue` null means removal. Same policy, ported by swapping arguments. |
| `ignoreActiveValue: true` | Built in: with `preserveChanges`, a touched control keeps its value, focused or not. | Subsumed. |
| `restoreFocus: true` | Built in, always on. | Subsumed. |
| `keepAttribute` rule for `open` on `details, dialog` | Built in with `preserveChanges`. | Subsumed. |
| `data-sync-dirty` + `watchDirty` (`keepNode` skips dirty fields) | Built in with `preserveChanges` for inputs with an `id` or `name`. | Subsumed for those; not for nameless controls (see experiment a3). |
| `data-landed`, `data-sync-client-attrs` attribute rules | `beforeAttributeUpdated` | **Still ours.** Morphlex has no mechanism for attributes only client JS sets. |
| `data-sync-preserve`, open `dialog[open]` node veto | `beforeNodeVisited` / `beforeNodeRemoved` | Still ours (`dialog[open]` is also covered by `preserveChanges`). |
| `morphStyle: 'innerHTML'` | `morphInner(host, '<sync-stream>…</sync-stream>')` | Same intent; host element kept. |
| (no equivalent) | `morphlex-clobber` attribute in the new markup to force a server overwrite | New capability; useful for a form reset after submit. |

### 3.4 Experiment: real Chromium, four configurations

**This is my experiment**, not a Morphlex or idiomorph claim. Chromium 156.0.8078.4 via the repo's `playwright-core`, `moveBefore` supported; idiomorph 0.8.0 and morphlex 2.0.0 from npm. Each case builds a host, applies the user/client state, then morphs to markup that does not mention that state. The script is at `/private/tmp/claude-501/-Users-joelmoss-dev-codaset/a9b5ea0f-5701-4083-bda2-423b72c224a4/scratchpad/ml/exp/run.mjs`; it is a scratch file, not committed.

Columns: **ID-ours** is idiomorph with our `CONFIG` flags (`ignoreActiveValue`, `restoreFocus`) but **no callbacks**, which isolates what the library does on its own. **ID-bare** is idiomorph defaults. **ML-off** is Morphlex `preserveChanges: false`. **ML-on** is Morphlex `preserveChanges: true`. "Kept" means the user/client state survived.

| Case | ID-ours | ID-bare | ML-off | ML-on |
| --- | --- | --- | --- | --- |
| a1 focused input, typed "hello", has `id`+`name` (value; focus; caret) | value kept, focus kept, caret kept | value lost, focus kept | value lost, focus kept | **all kept** |
| a2 typed input, not focused | **lost** | lost | lost | **kept** |
| a3 focused input, no `id`/`name`, a class changes | kept (value, focus) | value lost | **replaced: value and focus lost** | **replaced: value and focus lost** |
| b1 user-opened `<details>` | closed | closed | closed | **stays open** |
| b2 open `<dialog>` (via `show()`) | closed | closed | closed | **stays open** |
| c1 client-set `aria-expanded` | stripped | stripped | stripped | **stripped** |
| c2 client-set inline `style` | stripped | stripped | stripped | **stripped** |
| c3 client-set `open` on a custom element | stripped | stripped | stripped | **stripped** |
| c4 popover opened with `showPopover()` | stays open | stays open | stays open | stays open |
| c5 our `data-sync-client-attrs` policy ported to a hook (idiomorph hook vs Morphlex hook) | kept | n/a | n/a | kept (both) |
| d1 card with id moves between two lists (node identity) | same node, new parent | n/a | n/a | same node, new parent |

What this says, labelled as inference from the table:

- **(a) Typed input**: Morphlex with `preserveChanges` keeps the value both while focused and after blur, with no callbacks and no marker attribute. Idiomorph with our flags protects only the focused input; the unfocused case is what `data-sync-dirty` exists for. Morphlex does it natively, **if** the control has an `id` or `name`.
- **(a3) The catch**: for a control with neither, Morphlex replaces it on any markup change and the user loses typed text and focus. Idiomorph with `ignoreActiveValue` did not. Rails form helpers emit `name`, but any hand-written Phlex `input` without `name` or `id` would hit this. This needs an audit of the Phlex views before a swap.
- **(b) `<details>`/`<dialog>`**: Morphlex with `preserveChanges` keeps them open natively; idiomorph needs our `keepAttribute` rule. A small win.
- **(c) Client-owned attributes**: **no gain**. `aria-expanded`, inline `style` and a component's `open` attribute are all stripped by Morphlex just as by idiomorph, in every mode, because the server does not render them. Morphlex's README names `beforeAttributeUpdated` as the mechanism for this ("This can be useful for preserving UI state that your backend does not track"), which is what we already do. Our `data-sync-client-attrs` rule ports one-for-one (case c5: both kept `aria-expanded` and `style`).
- **(d) Moves**: both keep node identity for an id'd card moved between lists.
- **Limits of the experiment**: one browser engine (Chromium, with `moveBefore`); simple fixtures, not the real Kanban board or the Basecoat/Oat dropdown components; no Firefox/WebKit (Morphlex's README says its own CI covers all three, which I did not re-verify); nothing about view transitions or performance. Case d1 does not test whether either library minimises DOM operations.

### 3.5 What we would lose or have to re-check

- A real behavioural trade: nameless/id-less form controls are replaced rather than preserved (a3). Idiomorph preserves them under `ignoreActiveValue`.
- Argument order of `beforeAttributeUpdated` differs; a straight port of `keepAttribute` with the arguments unswapped would silently match nothing. (Our `morph.test.js` would catch it if it exercises the callback; inferred.)
- `preserveChanges` has a documented limitation: "once a control's value has been set by script, including by Morphlex during a morph without `preserveChanges`, the browser treats it as changed" (README). Mixed use of both modes in one page would hide this.
- 2.0.0's behaviour change is recent, and Morphlex was `1.x` until Mar 2026. Pin the exact version and re-run the tests on each bump.
- Bundle: +13 KB gzipped on the sync runtime.

## 4. Suggested next steps (in order of value for cost)

1. **Morphlex, spike only**: put `morph.js` behind a `?morph=morphlex` switch (the prototype branch already does this kind of thing for component variants), run the existing `morph.test.js` against it, and audit Phlex views for controls without `id`/`name`. Decide after that. Not before.
2. **Keep the client-attrs rule regardless.** It is the only mechanism that covers category (c) under either library.
3. **AnyCable**: no action. If scale is a real worry, measure Action Cable's connection cost on our own workload first. If AnyCable is later chosen for scale, treat the head/sequencer design as untouched and budget for `LockChannel`'s instance variables and the JS client swap.

## Sources

AnyCable
- Reliable streams: <https://github.com/anycable/anycable/blob/main/docs/reliable_streams.md>
- Broker deep dive: <https://github.com/anycable/anycable/blob/main/docs/broker.md>
- Broadcasting: <https://github.com/anycable/anycable/blob/main/docs/broadcasting.md>
- RPC: <https://github.com/anycable/anycable/blob/main/docs/rpc.md>
- Signed streams: <https://github.com/anycable/anycable/blob/main/docs/signed_streams.md>
- Durable Streams (HTTP read API, not used here): <https://github.com/anycable/anycable/blob/main/docs/durable_streams.md>
- Broker source (epoch, offsets, history): <https://github.com/anycable/anycable/blob/main/broker/memory.go>
- History request handling (`reject_history`): <https://github.com/anycable/anycable/blob/main/node/node.go>
- Changelog (v1.6.21): <https://github.com/anycable/anycable/blob/main/CHANGELOG.md>
- Readme (editions, MIT): <https://github.com/anycable/anycable/blob/main/Readme.md>
- Archived predecessor: <https://github.com/anycable/anycable-go>
- Pro features: <https://docs.anycable.io/pro>
- Rails compatibility table: <https://github.com/anycable/anycable-rails/blob/master/docs/compatibility.md>
- anycable-rails getting started: <https://github.com/anycable/anycable-rails/blob/master/docs/getting_started.md>
- JS client README: <https://github.com/anycable/anycable-client/blob/master/README.md>
- JS client extended protocol source: <https://github.com/anycable/anycable-client/blob/master/packages/core/action_cable_ext/index.js>
- Packages: <https://rubygems.org/gems/anycable>, <https://rubygems.org/gems/anycable-rails>, <https://www.npmjs.com/package/@anycable/web>, <https://www.npmjs.com/package/@anycable/core>

Morphlex / idiomorph
- Morphlex repo and README: <https://github.com/yippee-fun/morphlex>, <https://github.com/yippee-fun/morphlex/blob/main/README.md>
- Morphlex 2.0.0 release: <https://github.com/yippee-fun/morphlex/releases/tag/2.0.0>
- Morphlex on npm: <https://registry.npmjs.org/morphlex>
- Morphlex source as installed (`morphlex@2.0.0`, `src/morphlex.ts`, `dist/morphlex.js`)
- Idiomorph repo: <https://github.com/bigskysoftware/idiomorph> (v0.8.0, 2026-09-05); source as installed in `node_modules/idiomorph/dist/idiomorph.esm.js`

Codaset (local)
- `docs/realtime-sync-plan.md`; `app/components/sync/runtime/{morph,sequencer,socket,protocol}.js`; `app/models/sync/store/redis.rb`; `app/channels/sync/{board,card,lock}_channel.rb`; `app/controllers/concerns/sync_fragment.rb`
- Experiment script: `/private/tmp/claude-501/-Users-joelmoss-dev-codaset/a9b5ea0f-5701-4083-bda2-423b72c224a4/scratchpad/ml/exp/run.mjs`
