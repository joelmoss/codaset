// Decides when the DOM is out of date and fetches the replacement.
//
// The whole sync design reduces to one comparison. The server stamps every rendered fragment with
// the stream head ids it was built from, and broadcasts a new head id after every write. If the id
// the client holds is not the id the server just named, this client's HTML predates that write.
//
//   signal head === held head   →  nothing to do, drop it
//   signal head !== held head   →  refetch, and adopt whatever the server stamps on the answer
//
// **Both directions refetch, deliberately.** A *newer* id is the ordinary case. A *lower* id is
// ambiguous — a flushed Redis restarting its sequence, or a delayed delivery overtaken by one
// already applied — and there is no way to tell them apart from here. Both resolve the same way:
// go and ask, adopt the server's answer. Making the core rule direction-blind means it cannot be
// wedged by a clock, a restart or a reordering — and it is why nothing here ranks two ids. The
// id-comparison helpers this design started with were deleted once the rule stopped needing them.
//
// **The held id only ever comes from a rendered fragment**, never from a signal. Adopt an id off
// the wire and a refetch that then fails leaves the client holding an id newer than its own DOM:
// it believes it is current, and nothing will ever tell it otherwise. That is the single failure
// mode in this design with no self-correcting path — see the ordering argument in
// app/controllers/concerns/sync_fragment.rb.
//
//                     signal / heads transmit
//                              │
//                              ▼
//                    id === held stream id ?
//                       ╱               ╲
//                    yes                 no          (newer OR lower — both refetch)
//                     │                   │
//                   drop              debounce 60ms
//                                     + 500ms floor           ← burst rationing
//                                         │
//                                  await pending writes       ← the drag barrier
//                                         │
//                                    one fetch in flight
//                                    (AbortController, newest wins)
//                                         │
//                      ┌──────────────────┼──────────────────┐
//                     ok                 404             redirect/401
//                      │                  │                   │
//                morph, and only          gone             signed out
//                then adopt heads      (terminal)            reload
//                from the FRAGMENT
//                (another release's is not applied: `onOutdated` reloads the page, or can't yet)
//                      │
//                 throw ⇒ backoff, 'offline' after 3, keep retrying
//
// The held id is written only by the `ok` branch, from the fragment itself, and only once that
// fragment is on the page. Every other arrow either leaves it alone or stops. A morph that throws
// takes the same backoff path as a fetch that throws, because a fragment that did not land is not
// a fragment that arrived.
export class Sequencer {
  #held = new Map()
  #timer = null
  #controller = null
  #token = 0
  #failures = 0
  #status = 'live'
  #stopped = false
  #lastRunAt = 0
  #authoritative = false

  // `fetchFragment(signal)` resolves to one of:
  //   { status: 'ok', heads: { stream: id }, html }  — the authoritative replacement
  //   { status: 'gone' }                             — 404; the thing this page shows is deleted
  //   { status: 'signed-out' }                       — the session ended mid-flight
  //   { status: 'outdated' }                         — the answer is from another release
  // Anything thrown is treated as a transport failure and retried. Keeping HTTP knowledge out of
  // here is what lets the ordering logic be tested without a network.
  constructor({
    heads = {},
    fetchFragment,
    onFragment,
    onStatus = () => {},
    onSignedOut = () => globalThis.location?.reload(),
    onOutdated = () => globalThis.location?.reload(),
    onError = () => {},
    debounceMs = 60,
    minIntervalMs = 500,
    retryBaseMs = 250,
    retryMaxMs = 30_000,
    offlineAfter = 3
  }) {
    this.adopt(heads)
    this.fetchFragment = fetchFragment
    this.onFragment = onFragment
    this.onStatus = onStatus
    this.onSignedOut = onSignedOut
    this.onOutdated = onOutdated
    this.onError = onError
    this.debounceMs = debounceMs
    this.minIntervalMs = minIntervalMs
    this.retryBaseMs = retryBaseMs
    this.retryMaxMs = retryMaxMs
    this.offlineAfter = offlineAfter
  }

  get status() {
    return this.#status
  }

  get heads() {
    return Object.fromEntries(this.#held)
  }

  // Takes the ids a freshly rendered fragment was built from. The only writer of #held.
  adopt(heads) {
    for (const [stream, id] of Object.entries(heads ?? {})) this.#held.set(stream, id ?? null)
  }

  // Takes any channel message — the `heads` transmit on subscribe or a per-write signal — and
  // refetches if any named stream has moved off the id we hold.
  //
  // The subscribe transmit is why no `reconnected` branch is needed anywhere: every connection,
  // first or fiftieth, opens by naming the current heads, and a gap opened while disconnected
  // shows up as an ordinary mismatch.
  observe(heads) {
    if (this.#stopped) return false

    const stale = Object.entries(heads ?? {}).some(
      ([stream, id]) => this.#held.get(stream) !== id
    )
    if (stale) this.#schedule(this.debounceMs)
    return stale
  }

  // Unconditional resync. The periodic reconcile (T15) and any "I might have missed something"
  // path calls this; it exists because a commit whose XADD never landed produces no signal at all,
  // so no transport can surface it.
  resync() {
    if (this.#stopped) return

    // Marks the next run as one that must reach the server. A reconcile exists precisely because a
    // commit whose XADD never landed produces no signal at all, so nothing on the wire can be
    // trusted to reveal it — including anything another tab is willing to hand over. A reconcile
    // satisfied from a cache is not a reconcile.
    this.#authoritative = true
    this.#schedule(0)
  }

  stop() {
    this.#stopped = true
    clearTimeout(this.#timer)
    this.#timer = null
    this.#controller?.abort()
    this.#controller = null
  }

  // Debounce plus a floor between fetches — a throttle, not a longer debounce.
  //
  // Measured against a live server: ten writes 150ms apart, which is about as fast as a person can
  // drag, produced ten refetches on a watching tab. The 60ms debounce never engages at that speed,
  // because human-paced writes are further apart than the window. Multiply by the number of people
  // watching and one person rearranging a board is a request storm for everyone else.
  //
  // Raising the debounce to 500ms would fix the volume and make every *single* update feel 500ms
  // late, which is most of the updates. The floor separates the two: the first fetch still goes
  // out in 60ms, and only a sustained burst gets rationed. The trailing edge always fires, so the
  // final state still arrives — later, not never.
  #schedule(delay) {
    // Coalescing: the pending timer is left alone rather than restarted. Restarting it would let a
    // fast enough stream of writes postpone the refetch indefinitely.
    if (this.#timer !== null) return

    const sinceLast = Date.now() - this.#lastRunAt
    const floor = Math.max(0, this.minIntervalMs - sinceLast)

    this.#timer = setTimeout(() => {
      this.#timer = null
      this.#run()
    }, Math.max(delay, floor))
  }

  async #run() {
    if (this.#stopped) return

    // Newest wins. The in-flight request is abandoned rather than awaited: its answer is stamped
    // with older heads by definition, and applying it after the newer one would move the DOM
    // backwards.
    this.#controller?.abort()
    const controller = new AbortController()
    this.#controller = controller
    const token = ++this.#token
    this.#lastRunAt = Date.now()

    // Stays 'offline' across retries rather than flickering back to 'syncing' each attempt.
    if (this.#status === 'live') this.#setStatus('syncing')

    // Consumed here rather than in `resync`, so a reconcile coalesced with a signal-driven run
    // still forces that run to the server. Erring toward one honest fetch.
    const authoritative = this.#authoritative
    this.#authoritative = false

    let result
    try {
      result = await this.fetchFragment(controller.signal, { authoritative })
    } catch (error) {
      if (token !== this.#token) return // superseded; an abort is not a failure
      this.#fail(error)
      return
    }

    if (token !== this.#token || this.#stopped) return

    if (result?.status === 'signed-out') {
      this.stop()
      this.onSignedOut()
      return
    }

    if (result?.status === 'gone') {
      this.stop()
      this.#status = 'gone'
      this.onStatus('gone')
      return
    }

    // Not terminal. The heads are left alone, so the next signal or reconcile asks again, and the
    // page is reloaded once there is nothing on it to lose.
    if (result?.status === 'outdated') {
      this.#failures = 0
      this.#setStatus('outdated')
      this.onOutdated()
      return
    }

    // Applied first, adopted second, and the order is the whole point. Adopting the heads before
    // the fragment is on the page means a morph that throws leaves this client holding ids for a
    // DOM it never rendered: every later signal names those same ids, compares equal, and is
    // dropped. No retry, no error, no way back — the failure mode the header warns about, reached
    // from the one branch that is supposed to be safe.
    try {
      await this.onFragment?.(result)
    } catch (error) {
      if (token !== this.#token) return
      this.#fail(error)
      return
    }

    // Re-checked after the await. onFragment is asynchronous, so a newer run can have started and
    // finished while this morph was in flight, and its heads must not be overwritten by an older
    // fragment's.
    if (token !== this.#token || this.#stopped) return

    this.#failures = 0
    this.adopt(result.heads)
    this.#setStatus('live')
  }

  #fail(error) {
    this.#failures += 1
    if (this.#failures >= this.offlineAfter) this.#setStatus('offline')

    // Keep retrying past the offline threshold. Going quiet is what turns a thirty-second network
    // blip into a page that never updates again until someone reloads it.
    const delay = Math.min(this.retryBaseMs * 2 ** (this.#failures - 1), this.retryMaxMs)
    this.#schedule(delay)

    this.onError?.(error)
  }

  #setStatus(status) {
    if (status === this.#status) return
    this.#status = status
    this.onStatus(status)
  }
}
