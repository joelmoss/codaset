import { describe, test, expect } from 'bun:test'
import { Sequencer } from '/app/components/sync/runtime/sequencer.js'

const tick = (ms = 0) => new Promise((resolve) => setTimeout(resolve, ms))

// debounceMs 0 keeps the coalescing behaviour (a pending timer is still a pending timer) while
// letting a test await a single macrotask instead of a real 60ms.
function build(overrides = {}) {
  const calls = []
  const statuses = []
  const fragments = []

  const sequencer = new Sequencer({
    heads: { 'cards:org:a': '1-0' },
    debounceMs: 0,
    minIntervalMs: 0,
    retryBaseMs: 0,
    fetchFragment: async () => {
      calls.push(Date.now())
      return { status: 'ok', heads: { 'cards:org:a': '2-0' }, html: '<p>new</p>' }
    },
    onFragment: (result) => fragments.push(result),
    onStatus: (status) => statuses.push(status),
    onSignedOut: () => statuses.push('signed-out'),
    ...overrides
  })

  return { sequencer, calls, statuses, fragments }
}

describe('Sequencer', () => {
  test('drops a signal naming the id it already holds', async () => {
    const { sequencer, calls } = build()

    expect(sequencer.observe({ 'cards:org:a': '1-0' })).toBe(false)
    await tick()
    expect(calls.length).toBe(0)
  })

  test('refetches on a newer id', async () => {
    const { sequencer, calls, fragments } = build()

    expect(sequencer.observe({ 'cards:org:a': '2-0' })).toBe(true)
    await tick()
    expect(calls.length).toBe(1)
    expect(fragments[0].html).toBe('<p>new</p>')
  })

  test('refetches on a LOWER id too — a flushed Redis must not wedge the page', async () => {
    // The ambiguous case: a lower id is either a Redis restart or a delayed delivery, and there is
    // no way to tell from here. Both resolve identically — ask the server, adopt its answer.
    const { sequencer, calls } = build({ heads: { 'cards:org:a': '9-0' } })

    expect(sequencer.observe({ 'cards:org:a': '2-0' })).toBe(true)
    await tick()
    expect(calls.length).toBe(1)
  })

  test('a stream it has never seen is unknown, so it refetches', async () => {
    const { sequencer, calls } = build()

    sequencer.observe({ 'cards:user:me': '5-0' })
    await tick()
    expect(calls.length).toBe(1)
  })

  test('adopts heads only from the fetched fragment, never from a signal', async () => {
    const { sequencer } = build({
      fetchFragment: async () => ({ status: 'ok', heads: { 'cards:org:a': '3-0' }, html: '' })
    })

    sequencer.observe({ 'cards:org:a': '99-0' })
    // Still holding the rendered id while the fetch is in flight. Adopting '99-0' here and then
    // failing the fetch would leave the client believing it is current forever.
    expect(sequencer.heads['cards:org:a']).toBe('1-0')

    // tick(10), not tick(): the heads are adopted after the fragment has been applied, which is
    // one more turn of the loop than it used to be.
    await tick(10)
    expect(sequencer.heads['cards:org:a']).toBe('3-0')
  })

  test('coalesces a burst of signals into one fetch', async () => {
    const { sequencer, calls } = build()

    for (let i = 2; i < 12; i++) sequencer.observe({ 'cards:org:a': `${i}-0` })
    await tick()
    expect(calls.length).toBe(1)
  })

  test('retries after a transport failure and reports offline on the third', async () => {
    let attempts = 0
    const { sequencer, statuses } = build({
      fetchFragment: async () => {
        attempts += 1
        throw new Error('network down')
      }
    })

    sequencer.observe({ 'cards:org:a': '2-0' })
    await tick(10)
    sequencer.stop()

    expect(attempts).toBeGreaterThanOrEqual(3)
    expect(statuses).toContain('offline')
  })

  test('a morph that throws is a failure, not an update — heads stay put', async () => {
    // The one failure with no self-correcting path. Adopt the heads before the fragment is on the
    // page and a morph that throws leaves this client claiming ids for a DOM it never rendered:
    // every later signal names those ids, compares equal, and is dropped forever.
    const { sequencer, statuses } = build({
      onFragment: async () => {
        throw new Error('idiomorph blew up')
      }
    })

    sequencer.observe({ 'cards:org:a': '2-0' })
    await tick(10)
    sequencer.stop()

    expect(sequencer.heads['cards:org:a']).toBe('1-0')
    expect(sequencer.status).not.toBe('live')
    expect(statuses).toContain('offline')
  })

  test('a failed morph retries itself until the fragment lands', async () => {
    let fetches = 0
    let attempts = 0
    const { sequencer } = build({
      fetchFragment: async () => {
        fetches += 1
        return { status: 'ok', heads: { 'cards:org:a': '2-0' }, html: '' }
      },
      onFragment: async () => {
        attempts += 1
        if (attempts === 1) throw new Error('first morph blew up')
      }
    })

    sequencer.observe({ 'cards:org:a': '2-0' })
    await tick(10)
    sequencer.stop()

    // The backoff refetched of its own accord: nothing signalled twice.
    expect(fetches).toBeGreaterThanOrEqual(2)
    expect(sequencer.heads['cards:org:a']).toBe('2-0')
    expect(sequencer.status).toBe('live')
  })

  test('recovers to live after a failure', async () => {
    let attempts = 0
    const { sequencer, statuses } = build({
      fetchFragment: async () => {
        attempts += 1
        if (attempts === 1) throw new Error('blip')
        return { status: 'ok', heads: { 'cards:org:a': '2-0' }, html: '' }
      }
    })

    sequencer.observe({ 'cards:org:a': '2-0' })
    await tick(10)
    expect(sequencer.status).toBe('live')
    expect(statuses.at(-1)).toBe('live')
  })

  test('a 404 is terminal, not offline', async () => {
    const { sequencer, statuses, calls } = build({
      fetchFragment: async () => {
        calls.push(1)
        return { status: 'gone' }
      }
    })

    sequencer.observe({ 'cards:org:a': '2-0' })
    await tick(10)

    expect(sequencer.status).toBe('gone')
    expect(statuses).toContain('gone')
    expect(statuses).not.toContain('offline')

    // Terminal: further signals do nothing.
    sequencer.observe({ 'cards:org:a': '3-0' })
    await tick(10)
    expect(calls.length).toBe(1)
  })

  test('a signed-out response stops and hands off', async () => {
    const { sequencer, statuses } = build({
      fetchFragment: async () => ({ status: 'signed-out' })
    })

    sequencer.observe({ 'cards:org:a': '2-0' })
    await tick()
    expect(statuses).toContain('signed-out')
  })

  test('stop() cancels a pending refetch', async () => {
    const { sequencer, calls } = build()

    sequencer.observe({ 'cards:org:a': '2-0' })
    sequencer.stop()
    await tick(10)
    expect(calls.length).toBe(0)
  })

  test('rations a sustained burst without delaying the first update', async () => {
    // Measured: ten writes 150ms apart produced ten refetches on a watching tab, because a 60ms
    // debounce never engages at human drag speed. The floor is what bounds that.
    const { sequencer, calls } = build({ debounceMs: 5, minIntervalMs: 120 })

    sequencer.observe({ 'cards:org:a': '2-0' })
    await tick(30)
    // First one is not rationed: a single update still has to feel instant.
    expect(calls.length).toBe(1)

    for (let i = 3; i < 8; i++) {
      sequencer.observe({ 'cards:org:a': `${i}-0` })
      await tick(30)
    }

    // Five more signals across 150ms would have been five more fetches without the floor.
    expect(calls.length).toBeLessThan(4)

    // The trailing edge still fires, so the final state arrives — later, not never.
    await tick(200)
    expect(sequencer.heads['cards:org:a']).toBe('2-0')
  })

  test('resync() fetches without a signal — for a commit whose XADD never landed', async () => {
    const { sequencer, calls } = build()

    sequencer.resync()
    await tick()
    expect(calls.length).toBe(1)
  })
})
