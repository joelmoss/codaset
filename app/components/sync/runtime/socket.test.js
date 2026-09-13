import { describe, test, expect, beforeEach, afterEach } from 'bun:test'
import { adapters } from '@rails/actioncable'
import { consumer, resetConsumer, subscribe } from '/app/components/sync/runtime/socket.js'

class FakeWebSocket {
  static instances = []
  static CONNECTING = 0
  static OPEN = 1
  static CLOSING = 2
  static CLOSED = 3

  constructor(url, protocols) {
    this.url = url
    this.protocols = protocols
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
}

beforeEach(() => {
  FakeWebSocket.instances = []
  adapters.WebSocket = FakeWebSocket
  resetConsumer()
})

afterEach(() => resetConsumer())

describe('socket', () => {
  test('one consumer per tab, shared across module copies', () => {
    // Proscenium bundles per entrypoint, so two sideloaded components can each hold their own copy
    // of this module. A module-level `let` would then be two singletons — two WebSockets, two
    // ConnectionMonitors. The Symbol.for slot is what makes them one.
    expect(consumer()).toBe(consumer())
    expect(globalThis[Symbol.for('codaset.sync.consumer')]).toBe(consumer())
  })

  test('defaults to the /cable mount path', () => {
    subscribe({ channel: 'Sync::BoardChannel' }, {})

    const socket = FakeWebSocket.instances.at(-1)
    // Only the path is asserted. `createWebSocketURL` absolutises against `location` and swaps
    // http(s) for ws(s), but happy-dom's document sits at about:blank, so there is nothing to
    // resolve against here and it passes the path through unchanged.
    expect(socket.url.endsWith('/cable')).toBe(true)
  })

  test('subscribe returns a subscription that receives messages', () => {
    const got = []
    subscribe({ channel: 'Sync::BoardChannel' }, { received: (data) => got.push(data) })

    const socket = FakeWebSocket.instances.at(-1)
    const identifier = JSON.stringify({ channel: 'Sync::BoardChannel' })
    socket.onmessage({ data: JSON.stringify({ type: 'welcome' }) })
    socket.onmessage({ data: JSON.stringify({ type: 'confirm_subscription', identifier }) })
    socket.onmessage({
      data: JSON.stringify({ identifier, message: { type: 'heads', heads: { a: '1-0' } } })
    })

    expect(got).toEqual([{ type: 'heads', heads: { a: '1-0' } }])
  })
})
