import { describe, test, expect, beforeEach, afterEach } from 'bun:test'
import { adapters } from '@rails/actioncable'
import { resetConsumer } from '/app/components/sync/runtime/socket.js'
import '/app/components/sync/presence/ns.js'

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

  emit(obj) {
    this.onmessage?.({ data: JSON.stringify(obj) })
  }
}

const ROOM = 'cards:org:acme'
const tick = (ms = 0) => new Promise((resolve) => setTimeout(resolve, ms))

const socket = () => FakeWebSocket.instances.at(-1)

// The frames Action Cable itself expects around a message, so `received` actually fires.
function deliver(identifier, message) {
  socket()?.emit({ identifier: JSON.stringify(identifier), message })
}

// Adds ONLY this element, never `document.head.innerHTML = …`. bun-setup.js installs a shared
// csrf-token meta once for the whole run, and clobbering the head takes it out for every test file
// that happens to run after this one — which is a failure in writes.test.js and kanban/board, in
// CI, depending on file order. Green locally, red on the runner, nothing to do with either file.
function setCurrentUser(id) {
  document.querySelector('meta[name="current-user-id"]')?.remove()
  if (!id) return

  const meta = document.createElement('meta')
  meta.name = 'current-user-id'
  meta.content = id
  document.head.appendChild(meta)
}

function render({ room = ROOM, me = null } = {}) {
  setCurrentUser(me)
  document.body.innerHTML = room
    ? `<sync-presence room="${room}"></sync-presence>`
    : '<sync-presence></sync-presence>'
  return document.querySelector('sync-presence')
}

const stack = (...ids) =>
  `<div>${ids.map((id) => `<span data-user-id="${id}">AB</span>`).join('')}</div>`

beforeEach(() => {
  FakeWebSocket.instances = []
  adapters.WebSocket = FakeWebSocket
  resetConsumer()
})

afterEach(() => {
  document.body.innerHTML = ''
  setCurrentUser(null)
  resetConsumer()
})

describe('<sync-presence>', () => {
  test('subscribes to the room named on the attribute', async () => {
    render()
    await tick(10)

    const subscribe = socket().sent.find((frame) => frame.command === 'subscribe')
    expect(JSON.parse(subscribe.identifier)).toEqual({
      channel: 'Sync::PresenceChannel',
      room: ROOM
    })
  })

  test('no room attribute means no subscription, not a subscription to nothing', async () => {
    // An empty room would be rejected by the channel anyway, but asking is still a round trip and
    // a rejection to reason about later.
    render({ room: null })
    await tick(10)

    expect(FakeWebSocket.instances.length).toBe(0)
  })

  test('renders the roster it is sent', async () => {
    const element = render()
    await tick(10)

    deliver({ channel: 'Sync::PresenceChannel', room: ROOM },
            { type: 'presence', html: stack('u1', 'u2') })
    await tick()

    expect(element.querySelectorAll('[data-user-id]').length).toBe(2)
  })

  test('ignores a message that is not a presence roster', async () => {
    // The channel is presence-only today, but the guard is what keeps a future message type from
    // blanking the stack.
    const element = render()
    await tick(10)
    deliver({ channel: 'Sync::PresenceChannel', room: ROOM },
            { type: 'presence', html: stack('u1') })
    await tick()

    deliver({ channel: 'Sync::PresenceChannel', room: ROOM }, { type: 'something-else' })
    await tick()

    expect(element.querySelectorAll('[data-user-id]').length).toBe(1)
  })

  test('marks which avatar is the viewer, since the broadcast cannot', async () => {
    // The one viewer-dependent thing about the stack, and the reason the fragment itself can stay
    // viewer-independent and be broadcast as HTML at all.
    const element = render({ me: 'u2' })
    await tick(10)

    deliver({ channel: 'Sync::PresenceChannel', room: ROOM },
            { type: 'presence', html: stack('u1', 'u2') })
    await tick()

    expect(element.querySelector('[data-user-id="u2"]').hasAttribute('data-self')).toBe(true)
    expect(element.querySelector('[data-user-id="u1"]').hasAttribute('data-self')).toBe(false)
  })

  test('no current-user meta tag marks nobody, rather than throwing', async () => {
    const element = render({ me: null })
    await tick(10)

    deliver({ channel: 'Sync::PresenceChannel', room: ROOM },
            { type: 'presence', html: stack('u1') })
    await tick()

    expect(element.querySelectorAll('[data-self]').length).toBe(0)
  })

  test('unsubscribes when it leaves the page', async () => {
    const element = render()
    await tick(10)

    element.remove()
    await tick()

    expect(socket().sent.some((frame) => frame.command === 'unsubscribe')).toBe(true)
  })
})
