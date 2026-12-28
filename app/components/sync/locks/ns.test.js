import { describe, test, expect, beforeEach, afterEach } from 'bun:test'
import { adapters } from '@rails/actioncable'
import { consumer, resetConsumer } from '/app/components/sync/runtime/socket.js'
import '/app/components/sync/locks/ns.js'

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

const CARD = '11111111-1111-7111-8111-111111111111'
const ME = 'me-0000'
const THEM = 'them-000'
const tick = (ms = 0) => new Promise((resolve) => setTimeout(resolve, ms))

const socket = () => FakeWebSocket.instances.at(-1)
const identifier = { channel: 'Sync::LockChannel', card_id: CARD }

const deliver = (message) =>
  socket()?.emit({ identifier: JSON.stringify(identifier), message })

// Only this element's meta tag, never `document.head.innerHTML = …`: the shared csrf-token meta
// installed once per test process belongs to everyone.
function setCurrentUser(id) {
  document.querySelector('meta[name="current-user-id"]')?.remove()
  if (!id) return

  const meta = document.createElement('meta')
  meta.name = 'current-user-id'
  meta.content = id
  document.head.appendChild(meta)
}

function render({ card = CARD, me = ME } = {}) {
  setCurrentUser(me)
  document.body.innerHTML = `
    <sync-locks ${card ? `card="${card}"` : ''} refresh-ms="30">
      <label for="card_title">Title</label>
      <input id="card_title" name="card[title]">
      <label for="card_description">Description</label>
      <textarea id="card_description" name="card[description]"></textarea>
    </sync-locks>`
  return document.querySelector('sync-locks')
}

const label = (host, id) => host.querySelector(`label[for="${id}"]`)
const performed = () => socket().sent.filter((frame) => frame.command === 'message')
  .map((frame) => JSON.parse(frame.data))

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

describe('<sync-locks>', () => {
  test('subscribes to the card it is given', async () => {
    render()
    await tick(10)

    const subscribe = socket().sent.find((frame) => frame.command === 'subscribe')
    expect(JSON.parse(subscribe.identifier)).toEqual(identifier)
  })

  test('no card attribute means no subscription — an unsaved card locks nothing', async () => {
    render({ card: null })
    await tick(10)

    expect(FakeWebSocket.instances.length).toBe(0)
  })

  test('focusing a field claims it', async () => {
    const host = render()
    await tick(10)

    host.querySelector('#card_title').focus()
    await tick()

    expect(performed()).toContainEqual({ action: 'claim', field: 'title' })
  })

  test('formatted text claims the field it is written to, and so do its buttons', async () => {
    const host = render()
    host.insertAdjacentHTML('beforeend', `
      <div data-field-name="card[description]"><button id="bold"></button><p id="text" tabindex="0"></p></div>`)
    await tick()

    document.getElementById('text').dispatchEvent(new Event('focusin', { bubbles: true }))
    document.getElementById('bold').dispatchEvent(new Event('focusin', { bubbles: true }))

    expect(performed()).toEqual([{ field: 'description', action: 'claim' }])
  })

  test('moving between the parts of a field keeps it, and leaving them releases it', async () => {
    const host = render()
    host.insertAdjacentHTML('beforeend', `
      <div data-field-name="card[description]"><button id="bold"></button><button id="link"></button></div>`)
    await tick()

    document.getElementById('bold').focus()
    document.getElementById('link').focus()
    await tick()
    expect(performed()).toEqual([{ field: 'description', action: 'claim' }])

    document.getElementById('link').blur()
    await tick()
    expect(performed().at(-1)).toEqual({ field: 'description', action: 'release' })
  })

  test('blurring releases it', async () => {
    const host = render()
    await tick(10)

    host.querySelector('#card_title').focus()
    host.querySelector('#card_title').blur()
    await tick()

    expect(performed()).toContainEqual({ action: 'release', field: 'title' })
  })

  test('a field somebody else holds is marked', async () => {
    const host = render()
    await tick(10)

    deliver({ type: 'locks', fields: { title: THEM } })
    await tick()

    expect(label(host, 'card_title').hasAttribute('data-sync-locked')).toBe(true)
    expect(label(host, 'card_description').hasAttribute('data-sync-locked')).toBe(false)
  })

  test('your own hold is never marked — you know you are in that field', async () => {
    // Otherwise every field you touched would look contested to you.
    const host = render()
    await tick(10)

    deliver({ type: 'locks', fields: { title: ME } })
    await tick()

    expect(label(host, 'card_title').hasAttribute('data-sync-locked')).toBe(false)
  })

  test('a released field stops being marked', async () => {
    const host = render()
    await tick(10)
    deliver({ type: 'locks', fields: { title: THEM } })
    await tick()

    deliver({ type: 'locks', fields: {} })
    await tick()

    expect(label(host, 'card_title').hasAttribute('data-sync-locked')).toBe(false)
  })

  test("marks a group of radios by its legend, not one choice's label", async () => {
    const host = render()
    const group = document.createElement('fieldset')
    group.innerHTML = `<legend>Type</legend>
      <label><input type="radio" name="card[type]" value="bug">Bug</label>`
    host.append(group)
    await tick(10)
    deliver({ type: 'locks', fields: { type: THEM } })
    await tick(10)

    const marked = [...host.querySelectorAll('[data-sync-locked]')].map(it => it.localName)
    expect(marked).toEqual(['legend'])
  })

  test('marks the label, never the control', async () => {
    // An attribute on the input invites styling that reads as disabled, and the lock is advisory:
    // you may type in the field regardless. Implying otherwise would be a lie about what happens.
    const host = render()
    await tick(10)

    deliver({ type: 'locks', fields: { title: THEM } })
    await tick()

    expect(host.querySelector('#card_title').hasAttribute('data-sync-locked')).toBe(false)
  })

  test('a message that is not a lock roster changes nothing', async () => {
    const host = render()
    await tick(10)
    deliver({ type: 'locks', fields: { title: THEM } })
    await tick()

    deliver({ type: 'something-else' })
    await tick()

    expect(label(host, 'card_title').hasAttribute('data-sync-locked')).toBe(true)
  })

  test('no current-user meta marks everything rather than throwing', async () => {
    // Degrades toward showing more, not toward a broken page.
    const host = render({ me: null })
    await tick(10)

    deliver({ type: 'locks', fields: { title: THEM } })
    await tick()

    expect(label(host, 'card_title').hasAttribute('data-sync-locked')).toBe(true)
  })

  // During a dataset replacement the server refuses a subscription by closing the socket for a
  // reconnect rather than rejecting it: a reset that rolls back leaves the session valid, and a
  // rejected subscription is never retried.
  test('a socket closed for a reconnect subscribes again and resumes marking', async () => {
    const host = render()
    await tick(10)
    const first = socket()
    first.emit({ type: 'welcome' })
    first.emit({ type: 'disconnect', reason: 'server_restart', reconnect: true })

    expect(first.readyState).toBe(FakeWebSocket.CLOSED)
    const monitor = consumer().connection.monitor
    expect(monitor.isRunning()).toBe(true)
    // The monitor's next poll, without waiting out its backoff.
    monitor.pingedAt = monitor.disconnectedAt = Date.now() - 60_000
    monitor.reconnectIfStale()
    await tick(10)

    const second = socket()
    expect(second).not.toBe(first)
    second.emit({ type: 'welcome' })
    expect(second.sent.filter((frame) => frame.command === 'subscribe')
      .map((frame) => JSON.parse(frame.identifier))).toContainEqual(identifier)
    second.emit({ type: 'confirm_subscription', identifier: JSON.stringify(identifier) })
    deliver({ type: 'locks', fields: { title: THEM } })

    expect(label(host, 'card_title').hasAttribute('data-sync-locked')).toBe(true)
  })

  test('unsubscribes on disconnect, which is what frees everything it held', async () => {
    const host = render()
    await tick(10)

    host.remove()
    await tick()

    expect(socket().sent.some((frame) => frame.command === 'unsubscribe')).toBe(true)
  })

  test('a field you stay in is re-claimed, so it never lapses under you', async () => {
    // The reason the timer exists. The TTL has to be short or an abandoned field stays busy long
    // after its editor left, and a short TTL means a field you are still sitting in would lapse
    // while you think. Nothing else in this file would notice if the interval stopped running.
    const host = render()
    await tick(10)

    host.querySelector('#card_title').focus()
    await tick(110)

    const claims = performed().filter((m) => m.action === 'claim' && m.field === 'title')
    expect(claims.length).toBeGreaterThan(1)
  })

  test('blurring stops the refreshing, rather than holding a field nobody is in', async () => {
    const host = render()
    await tick(10)
    host.querySelector('#card_title').focus()
    await tick(50)

    host.querySelector('#card_title').blur()
    const after = performed().length
    await tick(110)

    expect(performed().length).toBe(after)
  })

  test('leaving the page stops the refreshing too', async () => {
    const host = render()
    await tick(10)
    host.querySelector('#card_title').focus()
    await tick(50)

    host.remove()
    const after = performed().length
    await tick(110)

    expect(performed().length).toBe(after)
  })
})
