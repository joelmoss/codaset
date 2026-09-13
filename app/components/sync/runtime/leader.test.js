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
    async request(name, callback) {
      if (held.has(name)) {
        // Queue behind the current holder, the way the real API does.
        await new Promise((resolve) => {
          queued.set(name, [...(queued.get(name) ?? []), resolve])
        })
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

  test('no lock manager means every tab acts alone, which is todays behaviour', async () => {
    // The degraded path is the one already in production, so this can never be a reason to fail.
    // happy-dom reaches it for real: navigator.locks is null there.
    const a = new Leader({ locks: undefined }).start()
    const b = new Leader({ locks: null }).start()

    await tick()
    expect(a.isLeader).toBe(false)
    expect(b.isLeader).toBe(false)

    a.stop()
    b.stop()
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
})
