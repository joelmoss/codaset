// One channel subscription per browser instead of one per tab. Wired into `<sync-stream>` and
// `<sync-presence>`.
//
// Ten tabs on the same board used to mean ten `BoardChannel` subscriptions, and every write
// delivered ten times. Electing one tab to hold the subscription and fanning its messages out over
// `BroadcastChannel` collapses that to one of each.
//
// ## Sockets, once presence followed too
//
// Action Cable connects lazily — `ensureActiveConnection` fires from `subscriptions.add` and
// nowhere else — so a tab that subscribes to nothing opens no WebSocket. Presence was the last
// thing keeping one open in every duplicate tab; now a follower holds no subscriptions at all and
// costs no socket.
//
// That makes presence count browsers rather than tabs, which is the truer answer anyway: the
// roster already de-duplicates by user, so the stack renders identically. And the heartbeat is
// Action Cable's server-side `periodically`, not a client timer, so a backgrounded leader cannot
// let anyone age out of a room while a visible tab is open.
//
// ## Refetches, once fragments were shared
//
// A leader publishes the fragment it rendered, and a follower takes it when the URL matches rather
// than asking the server for a byte-identical answer. Ten tabs on one board, one fetch.
//
// That does not weaken sequencer.js's ordering rule, which is about never adopting an id for
// content this tab did not render: `heads` and `html` travel together in a pushed fragment exactly
// as they do out of a fetch, and the sequencer still morphs before it adopts. The URL check is
// what makes the HTML the right HTML — same browser already means same viewer, and two board tabs
// on different phases share a leader while needing different fragments. A mismatch, a silent
// leader, a dead one: all fall back to fetching, which is the path that was always there.
//
// ## Election is per subscription, not per browser
//
// The lock name carries the subscription params (`protocol.js#subscriptionKey`). A browser-wide
// leader would hold whichever subscription it happened to need and leave a tab on a different page
// hearing signals that were never its own — silently, because a signal naming an unknown stream is
// indistinguishable from one naming a stream that moved. Ten board tabs elect one leader; a card
// tab is its own group of one; the two never meet.
//
// ## Why handover needs no protocol
//
// The obvious worry is the leader's tab closing mid-flight: who replays what the followers missed?
// Nobody, and nothing needs to. Gap detection already covers it — a tab compares the id it holds
// against the id it is told about, and any mismatch refetches. A follower that misses messages
// while the lock changes hands notices on the next one it does get, and the periodic reconcile
// catches even total silence. So handover is just "some other tab takes the lock".
//
// The exception is a tab that arrives *after* the last broadcast. Gap detection covers everything
// that happens while you are listening; it cannot cover what happened before you were. A follower
// holds no subscription to ask with, so a new tab in a quiet room would render nothing, forever.
// Hence `hello`: a starting tab asks, and a leader repeats the last thing it published. Only the
// last — these are current-state messages, so a backlog would be a queue of things already wrong.
//
// **Opt in with `replay: true`, and only where a follower has no other source.** Presence does:
// its roster exists nowhere but the channel. `<sync-stream>` does NOT, and must not — a new tab
// renders fresh server HTML on load, so a replayed fragment can only ever be older than what it
// already has, and applying one would move the page backwards for no gain.
//
// ## The API seam
//
// `navigator.locks.request(name, callback)` holds the lock for as long as the callback's promise is
// unresolved, and releases it when the tab dies — no heartbeat, no TTL, no stale-lock sweeping. It
// is exactly the primitive this needs and the reason there is no election algorithm here.
//
// Both `navigator.locks` and `BroadcastChannel` are injectable, because under happy-dom
// `navigator.locks` is **null** — and `typeof null` is `"object"`, so the naive presence check
// passes and `.request` then throws `TypeError`. `BroadcastChannel` is fully implemented there,
// including cross-instance delivery, so it is left alone by default.
const DEFAULT_CHANNEL = 'codaset.sync'

// Envelope kinds. Messages are wrapped so a new tab's "catch me up" cannot be mistaken for a
// payload, which matters because payloads are whatever the caller publishes.
const MESSAGE = 'message'
const HELLO = 'hello'

export class Leader {
  #channel = null
  #released = null
  #isLeader = false
  #controller = null
  #generation = 0
  #last = null

  constructor({
    name = DEFAULT_CHANNEL,
    locks = globalThis.navigator?.locks,
    channelFactory = (channelName) => new BroadcastChannel(channelName),
    onMessage = () => {},
    onElected = () => {},
    onDemoted = () => {},
    replay = false
  } = {}) {
    this.name = name
    this.locks = locks
    this.channelFactory = channelFactory
    this.onMessage = onMessage
    this.onElected = onElected
    this.onDemoted = onDemoted
    this.replay = replay
  }

  get isLeader() {
    return this.#isLeader
  }

  // Starts listening, and stands for election. Returns immediately: leadership arrives later, via
  // onElected, if and when the lock becomes available.
  start() {
    // Bumped on every start and every stop, and captured by the election callback below. See
    // `stop()` for what it is defending against.
    const generation = ++this.#generation

    this.#channel = this.channelFactory(this.name)
    this.#channel.onmessage = (event) => {
      const { kind, payload } = event.data ?? {}

      // A tab that arrives after the last broadcast has missed it, and it holds no subscription of
      // its own to ask with — that is the whole point of following. So it says hello, and the
      // leader repeats the last thing it published.
      //
      // This is not a substitute for gap detection, which still covers everything that happens
      // *after* a tab is listening. It covers the one moment gap detection cannot: before.
      if (kind === HELLO) {
        if (this.replay && this.#isLeader && this.#last !== null) this.#send(this.#last)
        return
      }

      // A leader ignores its own fan-out. BroadcastChannel does not deliver to the sender, but a
      // future tab that both leads and follows would otherwise loop.
      if (!this.#isLeader) this.onMessage(payload)
    }

    // Said unconditionally. Election is asynchronous, so a tab does not yet know whether it is
    // about to lead; a leader receives no answer because BroadcastChannel skips the sender, and an
    // empty room is answered by nobody. Either way it costs one message.
    this.#channel.postMessage({ kind: HELLO })

    // No lock manager means every tab acts alone — which is exactly today's behaviour, so the
    // degraded path is the one already in production. Never a reason to fail.
    //
    // "Alone" is spelled as *being your own leader*, not as having no leader. Callers do the work
    // in `onElected`, so a tab that is nobody's leader would sit there holding no subscription and
    // never hear anything: the fallback has to elect, or it is not a fallback. Every tab electing
    // itself is safe — each publishes into the channel and each ignores what it receives, because
    // a leader ignores fan-out.
    if (!this.locks?.request) {
      this.#isLeader = true
      this.onElected()
      return this
    }

    // An AbortSignal is the only way to withdraw a request that is still *queued*. Without it a
    // tab that stops while waiting stays in the queue, is handed the lock whenever the holder
    // leaves, and then holds it forever — because nothing is left alive to release it. Every live
    // tab queued behind that corpse waits on it permanently.
    this.#controller = new AbortController()

    this.locks
      .request(this.name, { signal: this.#controller.signal }, () => {
        // What the signal cannot cover: a lock manager that ignores it, and the gap between the
        // browser choosing this request and `stop()` running. Returning undefined here releases
        // the lock immediately, which is what a dead tab should do with it.
        if (generation !== this.#generation) return undefined

        this.#isLeader = true
        this.onElected()
        // Held until this promise settles, which is when `stop()` is called or the tab dies. The
        // browser releases it on death with no help from us: no heartbeat, no TTL, no sweeping.
        return new Promise((resolve) => {
          this.#released = resolve
        })
      })
      .catch(() => {
        // A rejected request means no leadership, not an error worth surfacing: the tab simply
        // carries on as a follower, or alone.
        this.#isLeader = false
      })

    return this
  }

  // Leader-side: hand a message to every other tab. A no-op for a follower, so callers do not have
  // to branch on leadership.
  //
  // The last message is remembered so a tab that opens later can be caught up. Only the last one:
  // these are current-state messages — a roster, a set of heads — where the newest supersedes
  // everything before it, so a backlog would be a queue of things already wrong.
  publish(message) {
    if (!this.#isLeader) return false

    if (this.replay) this.#last = message
    this.#send(message)
    return true
  }

  #send(payload) {
    this.#channel?.postMessage({ kind: MESSAGE, payload })
  }

  stop() {
    // Invalidates any election still in flight. `#released` only exists once the lock has been
    // *granted*, so it is no help at all to a follower that is still queued — and a follower is
    // the common case, since there is only ever one leader.
    this.#generation += 1

    if (this.#isLeader) {
      this.#isLeader = false
      this.onDemoted()
    }

    this.#released?.()
    this.#released = null
    this.#last = null
    this.#controller?.abort()
    this.#controller = null
    this.#channel?.close()
    this.#channel = null
  }
}
