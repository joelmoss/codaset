// One socket per browser instead of one per tab. **Written, tested, and deliberately unwired.**
//
// Ten tabs on the same board today means ten WebSockets, ten subscriptions and ten refetches per
// write. Electing one tab to hold the socket and fanning its messages out over `BroadcastChannel`
// collapses that to one of each. Worth having; not worth enabling before anything demands it, and
// the whole point of writing it now is that the design had to be checked against real APIs rather
// than assumed.
//
// ## Why handover needs no protocol
//
// The obvious worry is the leader's tab closing mid-flight: who replays what the followers missed?
// Nobody, and nothing needs to. Gap detection already covers it — a tab compares the id it holds
// against the id it is told about, and any mismatch refetches. A follower that misses messages
// while the lock changes hands notices on the next one it does get, and the periodic reconcile
// catches even total silence. So handover is just "some other tab takes the lock".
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

export class Leader {
  #channel = null
  #released = null
  #isLeader = false

  constructor({
    name = DEFAULT_CHANNEL,
    locks = globalThis.navigator?.locks,
    channelFactory = (channelName) => new BroadcastChannel(channelName),
    onMessage = () => {},
    onElected = () => {},
    onDemoted = () => {}
  } = {}) {
    this.name = name
    this.locks = locks
    this.channelFactory = channelFactory
    this.onMessage = onMessage
    this.onElected = onElected
    this.onDemoted = onDemoted
  }

  get isLeader() {
    return this.#isLeader
  }

  // Starts listening, and stands for election. Returns immediately: leadership arrives later, via
  // onElected, if and when the lock becomes available.
  start() {
    this.#channel = this.channelFactory(this.name)
    this.#channel.onmessage = (event) => {
      // A leader ignores its own fan-out. BroadcastChannel does not deliver to the sender, but a
      // future tab that both leads and follows would otherwise loop.
      if (!this.#isLeader) this.onMessage(event.data)
    }

    // No lock manager means every tab acts alone — which is exactly today's behaviour, so the
    // degraded path is the one already in production. Never a reason to fail.
    if (!this.locks?.request) return this

    this.locks
      .request(this.name, () => {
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
  publish(message) {
    if (!this.#isLeader) return false

    this.#channel?.postMessage(message)
    return true
  }

  stop() {
    if (this.#isLeader) {
      this.#isLeader = false
      this.onDemoted()
    }

    this.#released?.()
    this.#released = null
    this.#channel?.close()
    this.#channel = null
  }
}
