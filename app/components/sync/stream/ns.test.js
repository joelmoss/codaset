import { describe, test, expect, beforeEach, afterEach, jest } from 'bun:test'
import { adapters } from '@rails/actioncable'
import { consumer, resetConsumer } from '/app/components/sync/runtime/socket.js'
import { beginWrite } from '/app/components/sync/runtime/writes.js'
import '/app/components/sync/stream/ns.js'
import { advance as tick } from '/test/fake_clock.js'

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

const IDENTIFIER = JSON.stringify({ channel: 'Sync::BoardChannel' })

// `document.visibilityState` is a getter with no setter, so it has to be redefined rather than
// assigned. Configurable, so each test can put it back.
const visibility = (state) =>
  Object.defineProperty(document, 'visibilityState', { value: state, configurable: true })

// The refetch response: the element on its own, exactly what Views::Layouts::Bare produces.
function fragment(heads, inner, stamp = '2026-09-13T11:30:00Z') {
  return (
    `<sync-stream subscription='${IDENTIFIER}' heads='${JSON.stringify(heads)}'>` +
    statusMarkup(stamp) +
    inner +
    '</sync-stream>'
  )
}

let fetches
let respond

// What Components::Sync::Stream renders. Present in the page AND in every fragment, which is what
// makes the last-synced time maintain itself: a morph brings a fresh one, and while the connection
// is down no morph arrives.
const statusMarkup = (stamp) =>
  `<p id="sync-status-offline">Last updated <time datetime="${stamp}">${stamp}</time></p>` +
  '<p id="sync-status-gone">deleted</p>'

const STATUS_MARKUP = statusMarkup('2026-09-13T10:00:00Z')

function render(heads) {
  document.body.innerHTML =
    `<sync-stream subscription='${IDENTIFIER}' heads='${JSON.stringify(heads)}'>` +
    STATUS_MARKUP +
    '<article id="card-1">before</article>' +
    '</sync-stream>'
  return document.querySelector('sync-stream')
}

beforeEach(() => {
  jest.useFakeTimers()
  delete globalThis[Symbol.for('codaset.sync.pendingWrites')]
  FakeWebSocket.instances = []
  adapters.WebSocket = FakeWebSocket
  resetConsumer()

  fetches = []
  respond = async () => ({
    ok: true,
    status: 200,
    redirected: false,
    text: async () => fragment({ 'cards:org:a': '2-0' }, '<article id="card-1">after</article>')
  })
  globalThis.fetch = async (url, options) => {
    fetches.push(String(url))
    return respond(url, options)
  }
})

afterEach(() => {
  document.body.innerHTML = ''
  resetConsumer()
  jest.useRealTimers()
})

describe('<sync-stream>', () => {
  test('a failed optimistic write refreshes authoritative HTML even with an adopted head', async () => {
    const host = render({ 'cards:org:a': '2-0' })
    const card = host.querySelector('#card-1')
    // A PATCH committed and its head was adopted, then its stalled response timed out and the
    // board rolled back locally. An ordinary signal with the same head would now be ignored.
    card.textContent = 'rolled back after timeout'
    card.dispatchEvent(new CustomEvent('sync:refresh', { bubbles: true }))
    await tick(120)

    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
    expect(JSON.parse(host.getAttribute('heads'))).toEqual({ 'cards:org:a': '2-0' })
  })

  describe('when the answer comes from another release', () => {
    const { reload } = location
    let reloads

    beforeEach(() => {
      reloads = 0
      location.reload = () => { reloads += 1 }
      respond = async () => ({
        ok: true,
        status: 200,
        redirected: false,
        text: async () => fragment({ 'cards:org:a': '2-0' }, '<article id="card-1">after</article>')
          .replace('<sync-stream', '<sync-stream release="new"')
      })
    })
    afterEach(() => { location.reload = reload })

    const stale = () => {
      const host = render({ 'cards:org:a': '1-0' })
      host.setAttribute('release', 'old')
      return host
    }

    test('reloads the page rather than morphing in markup its stylesheets do not know', async () => {
      const host = stale()
      host.dispatchEvent(new CustomEvent('sync:refresh'))
      await tick(120)

      expect(reloads).toBe(1)
      expect(host.querySelector('#card-1').textContent).toBe('before')
      expect(JSON.parse(host.getAttribute('heads'))).toEqual({ 'cards:org:a': '1-0' })
    })

    test('takes nothing from a leader opened since, and finds out for itself', async () => {
      const host = stale()
      Object.defineProperty(host.leader, 'isLeader', { value: false, configurable: true })
      host.sequencer.observe({ 'cards:org:a': '2-0' })
      await tick(80)
      host.receiveFromLeader({
        type: 'sync-fragment',
        release: 'new',
        url: host.refetchUrl().href,
        heads: { 'cards:org:a': '2-0' },
        html: '<article id="card-1">from the leader</article>'
      })
      await tick(250)

      expect(host.querySelector('#card-1').textContent).toBe('before')
      expect(reloads).toBe(1)
    })

    test('leaves a page with something unsent alone, and reloads it once there is not', async () => {
      const host = stale()
      document.body.insertAdjacentHTML('beforeend', '<textarea name="body"></textarea>')
      const draft = document.querySelector('textarea')
      draft.value = 'Half a comment'
      host.dispatchEvent(new CustomEvent('sync:refresh'))
      await tick(120)

      expect(reloads).toBe(0)
      expect(host.dataset.syncStatus).toBe('outdated')
      expect(host.querySelector('#card-1').textContent).toBe('before')

      draft.value = ''
      host.dispatchEvent(new CustomEvent('sync:refresh'))
      await tick(700)
      expect(reloads).toBe(1)
    })
  })

  test('publishes its status attribute from the moment it connects', () => {
    const host = render({ 'cards:org:a': '1-0' })

    // Not only on the first change: 'live' is the starting state, so a page where nothing goes
    // wrong would otherwise never carry the attribute the offline indicator styles off.
    expect(host.dataset.syncStatus).toBe('live')
  })

  test('writes the fetched heads back onto the attribute', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })
    await tick(120)

    // A morph replaces children only, so nothing else would ever update this. Left alone it keeps
    // claiming whatever the page first rendered with.
    expect(JSON.parse(host.getAttribute('heads'))).toEqual({ 'cards:org:a': '2-0' })
  })

  test('subscribes to the channel named in its attribute', () => {
    render({ 'cards:org:a': '1-0' })

    const socket = FakeWebSocket.instances.at(-1)
    expect(socket.sent.some((f) => f.command === 'subscribe' && f.identifier === IDENTIFIER)).toBe(
      true
    )
  })

  test('a signal naming a new head refetches and morphs the children in', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: IDENTIFIER })

    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'Card', id: 'x', operation: 'update', stream: 'cards:org:a', head: '2-0' }
    })
    await tick(120)

    expect(fetches.at(-1)).toContain('sync_fragment=1')
    expect(host.querySelector('#card-1').textContent).toBe('after')
    // Never the host itself: replacing it would tear down the socket driving the morph.
    expect(document.querySelector('sync-stream')).toBe(host)
  })

  test('a signal naming the head it already holds fetches nothing', async () => {
    render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: IDENTIFIER })

    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'Card', id: 'x', operation: 'update', stream: 'cards:org:a', head: '1-0' }
    })
    await tick(120)

    expect(fetches.length).toBe(0)
  })

  test('the heads transmit on subscribe is enough to catch up a gap', async () => {
    // No `reconnected` branch anywhere: every connection opens by naming the current heads, so a
    // write that landed while this tab was disconnected shows up as an ordinary mismatch.
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '7-0' } }
    })
    await tick(120)

    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
  })

  // During a dataset replacement the server refuses a subscription by closing the socket for a
  // reconnect rather than rejecting it, so a reset that rolls back leaves the stream live
  // instead of falling back to the reconcile timer.
  test('a socket closed for a reconnect subscribes again and catches up', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    const first = FakeWebSocket.instances.at(-1)
    first.emit({ type: 'welcome' })
    first.emit({ type: 'disconnect', reason: 'server_restart', reconnect: true })

    expect(first.readyState).toBe(FakeWebSocket.CLOSED)
    const monitor = consumer().connection.monitor
    expect(monitor.isRunning()).toBe(true)
    // The monitor's next poll, without waiting out its backoff.
    monitor.pingedAt = monitor.disconnectedAt = Date.now() - 60_000
    monitor.reconnectIfStale()
    await tick(10)

    const second = FakeWebSocket.instances.at(-1)
    expect(second).not.toBe(first)
    second.emit({ type: 'welcome' })
    expect(second.sent.some((f) => f.command === 'subscribe' && f.identifier === IDENTIFIER))
      .toBe(true)
    second.emit({ type: 'confirm_subscription', identifier: IDENTIFIER })
    second.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '7-0' } }
    })
    await tick(120)

    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
  })

  test('adopts the heads stamped on the fetched fragment', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })
    await tick(120)

    // Now at '2-0'. A repeat of the same signal must be a no-op.
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'Card', stream: 'cards:org:a', head: '2-0' }
    })
    await tick(120)
    expect(fetches.length).toBe(1)
    expect(host.dataset.syncStatus).toBe('live')
  })

  test('losing a subscribed organisation while disconnected clears its private fragment', async () => {
    respond = async () => ({ status: 404 })
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ identifier: IDENTIFIER, message: { type: 'heads', heads: {} } })
    await tick(120)

    expect(host.dataset.syncStatus).toBe('gone')
    expect(host.querySelector('#card-1')).toBeNull()
  })

  // The board channel streams only organisation boards. A project page also records the project
  // its render read, and that head never arrives in the transmit, so its absence is no revocation.
  test('a project head missing from the heads transmit fetches nothing', async () => {
    render({ 'cards:org:a': '1-0', 'project:p': '3-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ identifier: IDENTIFIER, message: { type: 'heads', heads: { 'cards:org:a': '1-0' } } })
    await tick(120)

    expect(fetches.length).toBe(0)
  })

  test('a 404 is terminal and reported as gone, not offline', async () => {
    respond = async () => ({ ok: false, status: 404, redirected: false, text: async () => '' })

    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })
    await tick(120)

    expect(host.dataset.syncStatus).toBe('gone')
  })

  test('a revoked workflow hands its board subscription to the open dashboard', async () => {
    // happy-dom has no Web Locks. Queue each subscription behind its current holder.
    const locks = new Map()
    Object.defineProperty(navigator, 'locks', {
      configurable: true,
      value: {
        request(name, options, acquire) {
          const held = (locks.get(name) ?? Promise.resolve()).then(acquire)
          locks.set(name, held)
          return held
        }
      }
    })
    try {
      const workflow = render({ 'cards:org:a': '1-0' })
      workflow.setAttribute('url', 'https://example.test/workflows/1')
      const dashboard = workflow.cloneNode(true)
      dashboard.setAttribute('url', 'https://example.test/')
      document.body.append(dashboard)
      await tick()
      expect(workflow.leader.isLeader).toBe(true)
      expect(dashboard.leader.isLeader).toBe(false)

      const accessible = respond
      respond = (url) => String(url).includes('/workflows/') ? { status: 404 } : accessible()
      workflow.dispatchEvent(new Event('sync:refresh'))
      await tick(30)
      expect(workflow.dataset.syncStatus).toBe('gone')

      signal()
      await tick(120)
      expect(dashboard.querySelector('#card-1').textContent).toBe('after')
    } finally {
      delete navigator.locks
    }
  })

  test('holds the refetch until this tab\'s own optimistic write settles (T16)', async () => {
    // A drag moves the card locally, then PATCHes. Refetching inside that window returns a board
    // that still has the card in its old column and morphs it back under the cursor.
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })

    const write = beginWrite()
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })
    await tick(120)
    expect(fetches.length).toBe(0)

    write.done()
    await tick(120)
    // One fetch, on the far side of the barrier, seeing the state after our own write.
    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
  })

  test('a burst of signals during a drag still costs one fetch', async () => {
    render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })

    const write = beginWrite()
    for (let i = 2; i < 12; i++) {
      socket.emit({ identifier: IDENTIFIER, message: { type: 'Card', stream: 'cards:org:a', head: `${i}-0` } })
    }
    await tick(50)
    write.done()
    await tick(120)

    expect(fetches.length).toBe(1)
  })

  test('a successful morph brings a fresh last-synced time with it', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    const stamp = () => host.querySelector('#sync-status-offline time').getAttribute('datetime')

    // Server-rendered, so it is right before any JS runs — which matters because a custom element
    // upgraded mid-parse runs connectedCallback with no children at all.
    expect(stamp()).toBe('2026-09-13T10:00:00Z')

    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })
    await tick(120)

    // No clock, no timer, no JS: the banner is in the fragment, so the morph updates it.
    expect(stamp()).toBe('2026-09-13T11:30:00Z')
  })

  test('the last-synced time stops moving while the connection is down', async () => {
    respond = async () => {
      throw new Error('network down')
    }

    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })
    await tick(400)

    // Exactly the behaviour "last updated" needs, and it falls out of no fragment arriving.
    expect(host.querySelector('#sync-status-offline time').getAttribute('datetime')).toBe(
      '2026-09-13T10:00:00Z'
    )
  })

  test('reports offline after repeated failures, then live again on recovery', async () => {
    let attempts = 0
    respond = async () => {
      attempts += 1
      if (attempts <= 3) throw new Error('network down')
      return {
        ok: true,
        status: 200,
        redirected: false,
        text: async () => fragment({ 'cards:org:a': '2-0' }, '<article id="card-1">after</article>')
      }
    }

    // The sequence, not a sample at some moment: backoff timings would make a sampled assertion a
    // race against the retry schedule.
    const seen = []
    document.addEventListener('sync-stream:status', (event) => seen.push(event.detail.status))

    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })

    await tick(3000)

    expect(seen).toContain('offline')
    // Kept retrying past the threshold. Going quiet is what turns a thirty-second blip into a page
    // that never updates again until someone reloads it.
    expect(seen.at(-1)).toBe('live')
    expect(host.dataset.syncStatus).toBe('live')
    expect(host.querySelector('#card-1').textContent).toBe('after')
  }, 10_000)

  test('re-subscribes when the set of streams it depends on changes', async () => {
    // Move a card to another project and its page now depends on that project's name instead of
    // the old one's. The subscription params never change — the channel derives the streams from
    // the card — so the head keys are the only place that shows up.
    const host = render({ 'card:1': '1-0', 'project:old': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: IDENTIFIER })

    const before = socket.sent.filter((f) => f.command === 'subscribe').length

    respond = async () => ({
      ok: true,
      status: 200,
      redirected: false,
      text: async () =>
        fragment({ 'card:1': '2-0', 'project:new': '1-0' }, '<article id="card-1">after</article>')
    })
    socket.emit({ identifier: IDENTIFIER, message: { type: 'Card', stream: 'card:1', head: '2-0' } })
    await tick(120)

    expect(socket.sent.some((f) => f.command === 'unsubscribe')).toBe(true)
    expect(socket.sent.filter((f) => f.command === 'subscribe').length).toBeGreaterThan(before)
    expect(Object.keys(JSON.parse(host.getAttribute('heads')))).toEqual(['card:1', 'project:new'])
  })

  test('does not re-subscribe when the streams are unchanged', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: IDENTIFIER })

    const before = socket.sent.filter((f) => f.command === 'subscribe').length
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '2-0' } }
    })
    await tick(120)

    // Tearing the socket down on every ordinary update would mean a resubscribe per drag.
    expect(socket.sent.filter((f) => f.command === 'subscribe').length).toBe(before)
    expect(host.querySelector('#card-1').textContent).toBe('after')
  })

  test('reconciles on a timer even when no signal ever arrives', async () => {
    // The failure no transport can surface: a commit whose XADD never landed produces no signal,
    // so a perfectly healthy socket delivers nothing and both sides think they agree.
    document.body.innerHTML =
      `<sync-stream reconcile-ms="30" subscription='${IDENTIFIER}' heads='{"cards:org:a":"1-0"}'>` +
      STATUS_MARKUP +
      '<article id="card-1">before</article>' +
      '</sync-stream>'
    const host = document.querySelector('sync-stream')
    FakeWebSocket.instances.at(-1).emit({ type: 'welcome' })

    await tick(120)

    expect(fetches.length).toBeGreaterThan(0)
    expect(host.querySelector('#card-1').textContent).toBe('after')
    host.remove()
  })

  test('stops reconciling once removed', async () => {
    document.body.innerHTML =
      `<sync-stream reconcile-ms="20" subscription='${IDENTIFIER}' heads='{"cards:org:a":"1-0"}'>` +
      STATUS_MARKUP +
      '<article id="card-1">before</article>' +
      '</sync-stream>'
    const host = document.querySelector('sync-stream')
    host.remove()

    await tick(120)
    // A leaked interval would keep a removed element fetching for the life of the page.
    expect(fetches.length).toBe(0)
  })

  test('unsubscribes and stops when removed from the document', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })

    host.remove()
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'heads', heads: { 'cards:org:a': '9-0' } }
    })
    await tick(120)

    expect(fetches.length).toBe(0)
    expect(socket.sent.some((f) => f.command === 'unsubscribe')).toBe(true)
  })

  // The lifecycle handlers. Each one is a path the surrounding comments call easy to forget, and
  // each is invisible when it breaks: the page keeps looking live and silently stops updating.

  test('a restored bfcache page resyncs rather than trusting its stale head', async () => {
    const element = render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0

    window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true }))
    await tick(10)

    expect(fetches.length).toBe(1)
    expect(element.isConnected).toBe(true)
  })

  test('a page restored WITHOUT bfcache does not refetch — it was freshly rendered', async () => {
    render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0

    window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: false }))
    await tick(10)

    expect(fetches.length).toBe(0)
  })

  test('coming back online resyncs', async () => {
    render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0

    window.dispatchEvent(new Event('online'))
    await tick(10)

    expect(fetches.length).toBe(1)
  })

  test('a leader that gets hidden drops the lock so a visible tab can take over', async () => {
    // A hidden tab makes a bad leader: browsers throttle its timers, so its ConnectionMonitor
    // takes minutes rather than seconds to notice a dead socket while every visible follower waits
    // blind behind it.
    const element = render({ 'cards:org:a': '1-0' })
    await tick(10)

    const calls = []
    element.leader.stop = () => calls.push('stop')
    element.leader.start = () => calls.push('start')

    visibility('hidden')
    document.dispatchEvent(new Event('visibilitychange'))

    expect(calls).toEqual(['stop', 'start'])
  })

  test('a follower that gets hidden holds no lock, so it does nothing', async () => {
    const element = render({ 'cards:org:a': '1-0' })
    await tick(10)

    const calls = []
    element.leader.stop = () => calls.push('stop')
    element.leader.start = () => calls.push('start')
    Object.defineProperty(element.leader, 'isLeader', { value: false, configurable: true })

    visibility('hidden')
    document.dispatchEvent(new Event('visibilitychange'))

    expect(calls).toEqual([])
  })

  test('becoming visible again is not a reason to drop the lock', async () => {
    const element = render({ 'cards:org:a': '1-0' })
    await tick(10)

    const calls = []
    element.leader.stop = () => calls.push('stop')
    element.leader.start = () => calls.push('start')

    visibility('visible')
    document.dispatchEvent(new Event('visibilitychange'))

    expect(calls).toEqual([])
  })

  // --- Shared fragments -------------------------------------------------------------------------
  //
  // Ten tabs on one board used to mean ten fetches and ten renders per write. A follower takes the
  // leader's copy when the URL matches, and falls back to fetching when anything at all goes wrong.

  const follow = (element) =>
    Object.defineProperty(element.leader, 'isLeader', { value: false, configurable: true })

  const signal = (head = '2-0') => {
    const socket = FakeWebSocket.instances.at(-1)
    socket.emit({ type: 'welcome' })
    socket.emit({ type: 'confirm_subscription', identifier: IDENTIFIER })
    socket.emit({
      identifier: IDENTIFIER,
      message: { type: 'Card', id: 'x', operation: 'update', stream: 'cards:org:a', head }
    })
  }

  test('a follower applies the leader fragment instead of fetching its own', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0
    follow(host)

    signal()
    // After the 60ms debounce, so the fetch is running and listening; inside the 150ms grace.
    await tick(80)
    host.receiveFromLeader({
      type: 'sync-fragment',
      release: host.release,
      url: host.refetchUrl().href,
      heads: { 'cards:org:a': '2-0' },
      html: '<article id="card-1">from the leader</article>'
    })
    await tick(60)

    expect(fetches.length).toBe(0)
    expect(host.querySelector('#card-1').textContent).toBe('from the leader')
    // The id still comes off the content that actually landed, which is the whole ordering rule.
    expect(host.sequencer.heads['cards:org:a']).toBe('2-0')
  })

  test('a fragment for a different URL is ignored, and the tab fetches for itself', async () => {
    // Two board tabs on different phases share a subscription, and therefore a leader, while
    // needing completely different fragments. Applying one to the other would show the qa board
    // to someone looking at dev.
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0
    follow(host)

    signal()
    await tick(80)
    host.receiveFromLeader({
      type: 'sync-fragment',
      release: host.release,
      url: 'https://example.test/cards?phase=qa&sync_fragment=1',
      heads: { 'cards:org:a': '9-9' },
      html: '<article id="card-1">the wrong board</article>'
    })
    await tick(250)

    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
    expect(host.sequencer.heads['cards:org:a']).not.toBe('9-9')
  })

  test('a follower that is sent nothing still fetches, so a dead leader cannot starve it', async () => {
    // The entire fallback: no liveness protocol, just the path that was always there.
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0
    follow(host)

    signal()
    await tick(250)

    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
  })

  test('a leader publishes its fragment, and only after the morph has worked', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)

    // The leader fans out raw channel signals too — that is the pre-existing path, and a follower
    // needs them to know when to look. Only the fragments are new.
    const published = []
    host.leader.publish = (message) => published.push(message)

    signal()
    await tick(120)

    const fragments = published.filter((message) => message.type === 'sync-fragment')
    expect(fragments.length).toBe(1)
    expect(fragments[0].heads).toEqual({ 'cards:org:a': '2-0' })
    expect(fragments[0].url).toBe(host.refetchUrl().href)
    // Published after it landed here, so nothing is recommended that this tab could not use.
    expect(host.querySelector('#card-1').textContent).toBe('after')
  })

  test('a leader publishes nothing when its own morph throws', async () => {
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)

    const published = []
    host.leader.publish = (message) => published.push(message)
    respond = async () => ({
      ok: true,
      status: 200,
      redirected: false,
      text: async () => '<p>no sync-stream here</p>'
    })

    signal()
    await tick(120)

    // The signal is still fanned out; the render is not, because there was none.
    expect(published.filter((message) => message.type === 'sync-fragment')).toEqual([])
  })

  test('a follower mid-drag ignores a fragment that predates its own write', async () => {
    // `settled()` runs BEFORE the shared-fragment wait, so a fragment broadcast while this tab has
    // a write pending is not captured — the tab is not listening yet. That is the right outcome
    // rather than a missed optimisation: a fragment rendered before our write landed would morph
    // our own change back out from under us, exactly what the drag barrier exists to prevent.
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0
    follow(host)

    const write = beginWrite()
    signal()
    await tick(80)

    host.receiveFromLeader({
      type: 'sync-fragment',
      release: host.release,
      url: host.refetchUrl().href,
      heads: { 'cards:org:a': '2-0' },
      html: '<article id="card-1">stale, from before our write</article>'
    })
    await tick(20)
    expect(host.querySelector('#card-1').textContent).toBe('before')

    write.done()
    await tick(250)

    // Fetched fresh on the other side of the barrier instead of taking the stale copy.
    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
  })

  test('a superseded follower fetch does not surface as an error', async () => {
    // Aborting resolves the fragment wait with null and falls through to fetch() with an
    // already-aborted signal. That rejects, and the sequencer's token check swallows it because
    // the run is superseded — so a burst must not report offline or log.
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)
    follow(host)

    const statuses = []
    host.addEventListener('sync-stream:status', (event) => statuses.push(event.detail.status))

    signal('2-0')
    await tick(5)
    signal('3-0')
    await tick(300)

    expect(statuses).not.toContain('offline')
    expect(host.sequencer.status).toBe('live')
  })

  test('a reconcile goes to the server, never to another tab', async () => {
    // The one run that exists because a write's signal may never have arrived at all. Another tab
    // is no likelier to have heard that signal than this one, so taking its copy would answer the
    // question with the same silence that raised it.
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0
    follow(host)

    host.sequencer.resync()
    await tick(5)
    host.receiveFromLeader({
      type: 'sync-fragment',
      release: host.release,
      url: host.refetchUrl().href,
      heads: { 'cards:org:a': '9-9' },
      html: '<article id="card-1">from a tab that heard no more than we did</article>'
    })
    await tick(700)

    expect(fetches.length).toBe(1)
    expect(host.querySelector('#card-1').textContent).toBe('after')
    expect(host.sequencer.heads['cards:org:a']).toBe('2-0')
  })

  test('an ordinary follower run still prefers the leader copy', async () => {
    // The bypass is scoped to reconciles; it must not have turned sharing off everywhere.
    const host = render({ 'cards:org:a': '1-0' })
    await tick(10)
    fetches.length = 0
    follow(host)

    signal()
    await tick(80)
    host.receiveFromLeader({
      type: 'sync-fragment',
      release: host.release,
      url: host.refetchUrl().href,
      heads: { 'cards:org:a': '2-0' },
      html: '<article id="card-1">shared</article>'
    })
    await tick(60)

    expect(fetches.length).toBe(0)
    expect(host.querySelector('#card-1').textContent).toBe('shared')
  })
})
