// Contract test on @rails/actioncable, pinned at 8.1.301 (byte-identical to what the
// actioncable-8.1.3.1 gem ships). It pins the specific library behaviours the sync layer
// depends on, so a version bump that changes any of them fails here rather than in
// production as "sync silently stopped".
//
// Move this beside the sync runtime once app/components/sync/runtime/ exists.
import { describe, test, expect, beforeEach } from 'bun:test'
import { createConsumer, adapters } from '@rails/actioncable'

class FakeWebSocket {
  static instances = []
  // Connection#getState() reflects over these constants on adapters.WebSocket to turn a
  // readyState number back into a name, so a fake has to carry all four.
  static CONNECTING = 0
  static OPEN = 1
  static CLOSING = 2
  static CLOSED = 3

  constructor(url, protocols) {
    this.url = url
    this.protocols = protocols
    // The negotiated subprotocol. Connection#isProtocolSupported() gates every inbound
    // message on this, so without it the client silently drops everything.
    this.protocol = protocols[0]
    this.readyState = FakeWebSocket.OPEN
    this.sent = []
    FakeWebSocket.instances.push(this)
    queueMicrotask(() => this.onopen?.({}))
  }

  send(frame) {
    this.sent.push(JSON.parse(frame))
  }

  close() {
    this.readyState = 3
    this.onclose?.({})
  }

  // Test helpers
  emit(obj) {
    this.onmessage?.({ data: JSON.stringify(obj) })
  }

  get commands() {
    return this.sent.map((f) => f.command)
  }

  get subscribedIdentifiers() {
    return this.sent.filter((f) => f.command === 'subscribe').map((f) => f.identifier)
  }
}

const ID = JSON.stringify({ channel: 'SyncChannel', stream: 'cards:org:abc' })

describe('@rails/actioncable against Rails 8.1.3.1', () => {
  beforeEach(() => {
    FakeWebSocket.instances = []
    // adapters.WebSocket is the library's own injection seam — it captures the global at
    // import time, so patching globalThis here would be too late. This is the DI point the
    // hand-rolled client was going to reinvent as an options bag.
    adapters.WebSocket = FakeWebSocket
  })

  test('negotiates the subprotocols the Rails 8.1 server expects', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    consumer.subscriptions.create({ channel: 'SyncChannel', stream: 'cards:org:abc' }, {})

    const socket = FakeWebSocket.instances.at(-1)
    expect(socket.protocols).toContain('actioncable-v1-json')
    expect(socket.protocols).toContain('actioncable-unsupported')
    expect(socket.url).toBe('ws://test.localhost/cable')
  })

  test('sends subscribe after welcome, and reports connected on confirmation', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    const seen = []
    consumer.subscriptions.create(
      { channel: 'SyncChannel', stream: 'cards:org:abc' },
      { connected: (opts) => seen.push(opts) }
    )

    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    expect(socket.subscribedIdentifiers).toContain(ID)

    socket.emit({ type: 'confirm_subscription', identifier: ID })
    expect(seen).toEqual([{ reconnected: false }])
  })

  test('re-subscribes EVERY subscription after a reconnect', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    const ids = ['cards:org:a', 'cards:org:b', 'cards:user:me']
    ids.forEach((stream) => consumer.subscriptions.create({ channel: 'SyncChannel', stream }, {}))

    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    // create() already sends a subscribe, and welcome's reload() sends them all again, so the
    // absolute count is belt-and-braces. What matters is the delta on a reconnect.
    const before = socket.subscribedIdentifiers.length

    // A second welcome is what a reconnect looks like on the wire.
    socket.emit({ type: 'welcome' })
    const resent = socket.subscribedIdentifiers.slice(before)
    expect(resent.length).toBe(3)
    ids.forEach((stream) => {
      expect(resent).toContain(JSON.stringify({ channel: 'SyncChannel', stream }))
    })
  })

  test('flags reconnected:true so the sequencer knows to resync', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    const seen = []
    consumer.subscriptions.create(
      { channel: 'SyncChannel', stream: 'cards:org:abc' },
      { connected: (opts) => seen.push(opts) }
    )

    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: ID })

    // Drop and come back.
    socket.close()
    consumer.connection.monitor.reconnectAttempts = 1
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: ID })

    expect(seen.at(-1)).toEqual({ reconnected: true })
  })

  test('rejection surfaces to the subscription', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    let rejected = false
    consumer.subscriptions.create(
      { channel: 'SyncChannel', stream: 'cards:org:nope' },
      { rejected: () => { rejected = true } }
    )

    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      type: 'reject_subscription',
      identifier: JSON.stringify({ channel: 'SyncChannel', stream: 'cards:org:nope' })
    })
    expect(rejected).toBe(true)
  })

  // ApplicationCable refuses a subscription during a dataset replacement by closing for a
  // reconnect, because a rejected subscription is forgotten and never subscribed again.
  test('a disconnect with reconnect keeps retrying; a rejection is never retried', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    const kept = JSON.stringify({ channel: 'SyncChannel', stream: 'cards:org:kept' })
    const refused = JSON.stringify({ channel: 'SyncChannel', stream: 'cards:org:refused' })
    consumer.subscriptions.create(JSON.parse(kept), {})
    consumer.subscriptions.create(JSON.parse(refused), {})
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'reject_subscription', identifier: refused })

    socket.emit({ type: 'disconnect', reason: 'server_restart', reconnect: true })
    const monitor = consumer.connection.monitor
    expect(monitor.isRunning()).toBe(true)
    // The monitor's next poll, without waiting out its backoff.
    monitor.pingedAt = monitor.disconnectedAt = Date.now() - 60_000
    monitor.reconnectIfStale()
    const reopened = FakeWebSocket.instances.at(-1)
    expect(reopened).not.toBe(socket)
    reopened.emit({ type: 'welcome' })
    expect(reopened.subscribedIdentifiers).toEqual([kept])

    reopened.emit({ type: 'disconnect', reason: 'unauthorized', reconnect: false })
    expect(monitor.isRunning()).toBe(false)
  })

  test('stale threshold is two missed server pings', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    // A consumer does not open until something needs it.
    consumer.subscriptions.create({ channel: 'SyncChannel', stream: 'cards:org:abc' }, {})
    const monitor = consumer.connection.monitor
    // Server::Connections::BEAT_INTERVAL is 3s; the client wants two missed beats.
    expect(monitor.constructor.staleThreshold).toBe(6)

    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    monitor.pingedAt = Date.now() - 10_000
    expect(monitor.connectionIsStale()).toBe(true)

    monitor.recordMessage()
    expect(monitor.connectionIsStale()).toBe(false)
  })

  test('payload messages reach the subscription received handler', () => {
    const consumer = createConsumer('ws://test.localhost/cable')
    const got = []
    consumer.subscriptions.create(
      { channel: 'SyncChannel', stream: 'cards:org:abc' },
      { received: (data) => got.push(data) }
    )

    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: ID })
    socket.emit({ identifier: ID, message: { stream: 'cards:org:abc', head: '1757000000000-7' } })

    expect(got).toEqual([{ stream: 'cards:org:abc', head: '1757000000000-7' }])
  })
})
