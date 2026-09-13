import { describe, test, expect } from 'bun:test'
import { Leader } from '/app/components/sync/runtime/leader.js'

const tick = (ms = 0) => new Promise((resolve) => setTimeout(resolve, ms))

// A stand-in for navigator.locks, which happy-dom does not implement. It is null there, and
// `typeof null` is "object" — so a naive presence check passes and `.request` throws TypeError.
// That is why the lock manager is injected rather than read off navigator.
function fakeLocks() {
  const held = new Map()
  const queued = new Map()

  return {
    held,
    // Both real signatures: request(name, callback) and request(name, options, callback).
    async request(name, optionsOrCallback, maybeCallback) {
      const callback = maybeCallback ?? optionsOrCallback
      const signal = maybeCallback ? optionsOrCallback?.signal : undefined

      if (held.has(name)) {
        // Queue behind the current holder, the way the real API does. An abort while queued both
        // rejects *and leaves the queue* — leaving a dead resolver in it would mean the next
        // release wakes nobody, which is a different wedge from the one under test.
        let wake
        const waited = new Promise((resolve, reject) => {
          wake = resolve
          signal?.addEventListener('abort', () => {
            queued.set(name, (queued.get(name) ?? []).filter((fn) => fn !== wake))
            reject(new Error('AbortError'))
          })
        })
        queued.set(name, [...(queued.get(name) ?? []), wake])
        await waited
      }

      const promise = callback()
      held.set(name, promise)
      await promise
      held.delete(name)

      const next = queued.get(name)?.shift()
      next?.()
      return undefined
    }
  }
}

describe('Leader', () => {
  test('the first tab to ask becomes leader', async () => {
    const locks = fakeLocks()
    let elected = false
    const leader = new Leader({ locks, onElected: () => (elected = true) }).start()

    await tick()
    expect(elected).toBe(true)
    expect(leader.isLeader).toBe(true)
    leader.stop()
  })

  test('a second tab waits rather than competing', async () => {
    const locks = fakeLocks()
    const first = new Leader({ locks }).start()
    await tick()

    const second = new Leader({ locks }).start()
    await tick()

    expect(first.isLeader).toBe(true)
    expect(second.isLeader).toBe(false)

    first.stop()
    second.stop()
  })

  test('leadership passes on when the holder stops', async () => {
    const locks = fakeLocks()
    const first = new Leader({ locks }).start()
    await tick()
    const second = new Leader({ locks }).start()
    await tick()

    first.stop()
    await tick(5)

    // Nothing is replayed and nothing needs to be: a follower that missed messages during the
    // handover detects the gap on the next id it sees and refetches. That is why there is no
    // handover protocol here.
    expect(second.isLeader).toBe(true)
    second.stop()
  })

  test('the leader fans messages out to followers', async () => {
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const seen = []

    const leader = new Leader({ locks, name }).start()
    await tick()
    const follower = new Leader({ locks, name, onMessage: (m) => seen.push(m) }).start()
    await tick()

    expect(leader.publish({ stream: 'cards:org:a', head: '2-0' })).toBe(true)
    await tick(20)

    // Real BroadcastChannel, which happy-dom implements fully including cross-instance delivery.
    expect(seen).toEqual([{ stream: 'cards:org:a', head: '2-0' }])

    leader.stop()
    follower.stop()
  })

  test('a follower publishing is a no-op, so callers need not branch', async () => {
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const leader = new Leader({ locks, name }).start()
    await tick()
    const follower = new Leader({ locks, name }).start()
    await tick()

    expect(follower.publish({ x: 1 })).toBe(false)

    leader.stop()
    follower.stop()
  })

  test('a leader ignores its own fan-out', async () => {
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const seen = []
    const leader = new Leader({ locks, name, onMessage: (m) => seen.push(m) }).start()
    await tick()

    leader.publish({ x: 1 })
    await tick(20)

    expect(seen).toEqual([])
    leader.stop()
  })

  test('no lock manager means every tab leads itself, which is todays behaviour', async () => {
    // The degraded path is the one already in production, so this can never be a reason to fail.
    // happy-dom reaches it for real: navigator.locks is null there.
    //
    // "Alone" has to mean *your own leader*, not *nobody's*: callers do their work in onElected, so
    // a tab that elected nobody would hold no subscription and hear nothing at all.
    const elected = []
    const a = new Leader({ locks: undefined, onElected: () => elected.push('a') }).start()
    const b = new Leader({ locks: null, onElected: () => elected.push('b') }).start()

    await tick()
    expect(a.isLeader).toBe(true)
    expect(b.isLeader).toBe(true)
    expect(elected).toEqual(['a', 'b'])

    a.stop()
    b.stop()
  })

  test('two subscriptions elect separately — a board tab never leads a card tab', async () => {
    // The reason the lock name carries the subscription params. One browser-wide leader would hold
    // whichever subscription it happened to need and leave the other tab hearing signals that were
    // never its own — silently, because a signal for a stream you do not know looks identical to
    // one for a stream that has moved.
    const locks = fakeLocks()
    const board = new Leader({ locks, name: 'codaset.sync:board' }).start()
    const card = new Leader({ locks, name: 'codaset.sync:card-7' }).start()

    await tick()
    expect(board.isLeader).toBe(true)
    expect(card.isLeader).toBe(true)

    board.stop()
    card.stop()
  })

  test('a follower promoted on handover is told to take over the subscription', async () => {
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const taken = []

    const first = new Leader({ locks, name, onElected: () => taken.push('first') }).start()
    await tick()
    const second = new Leader({ locks, name, onElected: () => taken.push('second') }).start()
    await tick()
    expect(taken).toEqual(['first'])

    first.stop()
    await tick(5)

    // onElected is the only thing that makes a tab subscribe, so handover is dead without it.
    expect(taken).toEqual(['first', 'second'])
    second.stop()
  })

  test('navigator.locks really is null under happy-dom', () => {
    // Recorded as a fact, not an assumption: `typeof null` is "object", so `typeof x === "object"`
    // passes and `.request` then throws TypeError. This is why the seam exists at all.
    expect(globalThis.navigator.locks ?? null).toBeNull()
  })

  test('stop() demotes and releases', async () => {
    const locks = fakeLocks()
    let demoted = false
    const leader = new Leader({ locks, onDemoted: () => (demoted = true) }).start()
    await tick()

    leader.stop()
    expect(demoted).toBe(true)
    expect(leader.isLeader).toBe(false)
    await tick(5)
    expect(locks.held.size).toBe(0)
  })

  test('a tab that stops while queued never takes the lock it is waiting for', async () => {
    // The leak: `#released` only exists once the lock is *granted*, so it does nothing for a
    // follower still in the queue. Left there, it is handed the lock when the holder leaves and
    // then holds it forever, because nothing is alive to release it — and every live tab queued
    // behind it waits permanently.
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const elected = []

    const first = new Leader({ locks, name, onElected: () => elected.push('first') }).start()
    await tick()

    const leaving = new Leader({ locks, name, onElected: () => elected.push('leaving') }).start()
    await tick()
    leaving.stop()

    const live = new Leader({ locks, name, onElected: () => elected.push('live') }).start()
    await tick()

    first.stop()
    await tick(10)

    expect(elected).toEqual(['first', 'live'])
    expect(live.isLeader).toBe(true)
    live.stop()
  })

  test('a tab that arrives late is caught up with the last message', async () => {
    // The one moment gap detection cannot cover. A follower holds no subscription of its own, so
    // without this it renders nothing until something else happens to change — which for a quiet
    // room is never.
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const seen = []

    const leader = new Leader({ locks, name, replay: true }).start()
    await tick()
    leader.publish({ roster: ['alice', 'bob'] })
    await tick(20)

    const latecomer = new Leader({ locks, name, replay: true, onMessage: (m) => seen.push(m) })
      .start()
    await tick(20)

    expect(seen).toEqual([{ roster: ['alice', 'bob'] }])

    leader.stop()
    latecomer.stop()
  })

  test('only the last message is replayed, never a backlog', async () => {
    // These are current-state messages: a roster, a set of heads. Replaying the ones before it
    // would be handing a new tab a queue of things that are already wrong.
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const seen = []

    const leader = new Leader({ locks, name, replay: true }).start()
    await tick()
    leader.publish({ n: 1 })
    leader.publish({ n: 2 })
    leader.publish({ n: 3 })
    await tick(20)

    const latecomer = new Leader({ locks, name, replay: true, onMessage: (m) => seen.push(m) })
      .start()
    await tick(20)

    expect(seen).toEqual([{ n: 3 }])

    leader.stop()
    latecomer.stop()
  })

  test('a room with no leader answers a latecomer with nothing, rather than hanging', async () => {
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const seen = []

    const alone = new Leader({ locks, name, onMessage: (m) => seen.push(m) }).start()
    await tick(20)

    expect(seen).toEqual([])
    expect(alone.isLeader).toBe(true)
    alone.stop()
  })

  test('replay is off by default, so a latecomer is told nothing it did not ask for', async () => {
    // `<sync-stream>` relies on this. A tab renders fresh server HTML on load, so a replayed
    // fragment can only ever be older than what it already has — applying one would walk the page
    // backwards for no gain. Presence opts in because its roster exists nowhere but the channel.
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const seen = []

    const leader = new Leader({ locks, name }).start()
    await tick()
    leader.publish({ heads: { 'cards:org:a': '2-0' } })
    await tick(20)

    const latecomer = new Leader({ locks, name, onMessage: (m) => seen.push(m) }).start()
    await tick(20)

    expect(seen).toEqual([])

    leader.stop()
    latecomer.stop()
  })

  test('a live publish still reaches an existing follower when replay is off', async () => {
    const locks = fakeLocks()
    const name = `codaset.sync.test.${Math.random()}`
    const seen = []

    const leader = new Leader({ locks, name }).start()
    await tick()
    const follower = new Leader({ locks, name, onMessage: (m) => seen.push(m) }).start()
    await tick()

    leader.publish({ heads: { 'cards:org:a': '2-0' } })
    await tick(20)

    expect(seen).toEqual([{ heads: { 'cards:org:a': '2-0' } }])

    leader.stop()
    follower.stop()
  })
})
