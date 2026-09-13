import { describe, test, expect, beforeEach } from 'bun:test'
import {
  beginWrite,
  pendingWrites,
  settled,
  syncFetch
} from '/app/components/sync/runtime/writes.js'

const tick = (ms = 0) => new Promise((resolve) => setTimeout(resolve, ms))

beforeEach(() => {
  // Drain any write a previous test left open.
  delete globalThis[Symbol.for('codaset.sync.pendingWrites')]
})

describe('the write barrier', () => {
  test('settled() resolves immediately when nothing is in flight', async () => {
    let resolved = false
    settled().then(() => {
      resolved = true
    })
    await tick()
    expect(resolved).toBe(true)
  })

  test('settled() waits for a pending write', async () => {
    const write = beginWrite()
    let resolved = false
    settled().then(() => {
      resolved = true
    })

    await tick(5)
    expect(resolved).toBe(false)
    expect(pendingWrites()).toBe(1)

    write.done()
    await tick()
    expect(resolved).toBe(true)
    expect(pendingWrites()).toBe(0)
  })

  test('waits for the last of several concurrent writes', async () => {
    const a = beginWrite()
    const b = beginWrite()
    let resolved = false
    settled().then(() => {
      resolved = true
    })

    a.done()
    await tick(5)
    expect(resolved).toBe(false)

    b.done()
    await tick()
    expect(resolved).toBe(true)
  })

  test('done() is idempotent, so a finally plus an early return cannot go negative', () => {
    const write = beginWrite()
    write.done()
    write.done()
    expect(pendingWrites()).toBe(0)
  })

  test('a write that never settles releases the barrier on the timeout', async () => {
    beginWrite() // never done
    let resolved = false
    settled({ timeoutMs: 10 }).then(() => {
      resolved = true
    })

    await tick(5)
    expect(resolved).toBe(false)
    await tick(20)
    // Sync blocked forever is a worse failure than one refetch racing a slow write.
    expect(resolved).toBe(true)
  })

  test('is shared across module copies, so the writer and the waiter agree', () => {
    const write = beginWrite()
    // Proscenium bundles per entrypoint: <kanban-board> writes, <sync-stream> waits, and they can
    // hold different copies of this module. The Symbol.for slot is what makes them one counter.
    expect(globalThis[Symbol.for('codaset.sync.pendingWrites')].count).toBe(1)
    write.done()
  })
})

describe('syncFetch', () => {
  test('sends the headers this app needs and does not follow redirects', async () => {
    const calls = []
    globalThis.fetch = async (url, options) => {
      calls.push([url, options])
      return { ok: true, status: 204 }
    }

    await syncFetch('/cards/1', { method: 'PATCH', body: 'card%5Bstate%5D=dev%3Adone' })

    const [url, options] = calls[0]
    expect(url).toBe('/cards/1')
    expect(options.method).toBe('PATCH')
    expect(options.credentials).toBe('same-origin')
    expect(options.headers.Accept).toBe('text/html')
    expect(options.headers['X-Sync-Request']).toBe('1')
    expect(options.headers['X-CSRF-Token']).toBe('TEST_TOKEN')
    expect(options.redirect).toBeUndefined()
  })

  test('does not hold the barrier itself', async () => {
    // The window a morph must miss is the optimistic change and its revert, which is wider than
    // the request. Releasing when the response lands would let a morph in just before the revert.
    globalThis.fetch = async () => ({ ok: true, status: 204 })
    const inFlight = syncFetch('/cards/1', { method: 'PATCH' })
    expect(pendingWrites()).toBe(0)
    await inFlight
  })
})
