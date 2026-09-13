// <sync-stream> — the only thing that wires the sync runtime to a page.
//
// It subscribes to the channel named in its `subscription` attribute, hands every message to a
// Sequencer seeded with the heads the markup was rendered from, and morphs in whatever the
// sequencer fetches. Nothing else on the page knows sync exists.
//
// The refetch is the same action that rendered the page, with `sync_fragment=1` added: the server
// returns this element on its own, stamped with fresh heads. One definition of what the region
// shows, used for both the initial render and every update — a separate refetch endpoint would be
// a second definition, and the two would drift.
import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { subscribe } from '/app/components/sync/runtime/socket.js'
import { Sequencer } from '/app/components/sync/runtime/sequencer.js'
import { morph, watchDirty } from '/app/components/sync/runtime/morph.js'
import { headsIn, subscriptionKey } from '/app/components/sync/runtime/protocol.js'
import { Leader } from '/app/components/sync/runtime/leader.js'
import { settled } from '/app/components/sync/runtime/writes.js'

// How often to ask the server anyway, regardless of signals. Long enough that an idle board costs
// one request every few minutes, short enough that a dropped XADD is a nuisance rather than a bug
// report. Overridable per element so a test does not have to wait five minutes.
const RECONCILE_MS = 5 * 60 * 1000

// Lock names are per-subscription, so this only namespaces them away from anything else on the
// origin using the Web Locks API.
const LEADER_PREFIX = 'codaset.sync:'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'sync-stream'

    connectedCallback() {
      super.connectedCallback()

      this.sequencer = new Sequencer({
        heads: this.json('heads'),
        fetchFragment: (signal) => this.fetchFragment(signal),
        // Returns the morph promise. The sequencer awaits it and only then adopts the heads, so a
        // morph that throws is retried instead of being recorded as applied.
        onFragment: async ({ heads, html }) => {
          // The set of streams a page depends on changes with its content: move a card to another
          // project and it now depends on that project's name instead of the old one's. The
          // subscription *params* never change — the channel derives the streams from the card, so
          // the client cannot name one — which means the head keys are the only place that change
          // shows up. Re-subscribing makes the server re-derive; the socket is otherwise fixed at
          // page load, and the card would keep listening to the project it left until a reload.
          if (this.streamsChanged(heads)) this.resubscribe(this.json('subscription'))

          await morph(this, html)

          // The attribute is written back as well as the sequencer's own map. The map is what
          // drives the comparison, but a morph only ever replaces this element's children, so
          // without this the attribute keeps saying whatever the page was first rendered with —
          // and a stale id sitting in the DOM is a trap for the next person to read it.
          //
          // After the morph, not before: an attribute naming heads the page never managed to
          // render is the same lie the sequencer is careful not to tell itself.
          this.setAttribute('heads', JSON.stringify(heads))
        },
        onStatus: (status) => {
          this.dataset.syncStatus = status
          this.dispatch(':status', { detail: { status } })
        },
        onError: (error) => console.warn('[sync-stream]', error)
      })

      // Published up front, not only on the first change. 'live' is the sequencer's starting
      // state, so nothing would ever set the attribute on a page where nothing goes wrong — and
      // the offline indicator styles off it.
      this.dataset.syncStatus = this.sequencer.status

      this.stopWatchingDirty = watchDirty(this)

      // One tab per browser holds the channel subscription for a given set of params; the rest
      // listen to its fan-out over BroadcastChannel. Handover needs no protocol — see leader.js.
      //
      // Constructed and assigned before `start()`, because the no-lock-manager fallback elects
      // synchronously, and `onElected` reads `this.leader`.
      this.leader = new Leader({
        name: LEADER_PREFIX + subscriptionKey(this.json('subscription')),
        onMessage: (data) => this.sequencer?.observe(headsIn(data)),
        onElected: () => this.resubscribe(this.json('subscription')),
        onDemoted: () => {
          this.subscription?.unsubscribe()
          this.subscription = null
        }
      })
      this.leader.start()

      // The one people forget. A back-navigation restores the page from bfcache with a dead socket
      // and a stale head: it looks live and never updates again. Closing on pagehide is also what
      // keeps the page bfcache-eligible in the first place.
      window.addEventListener('pageshow', this.onPageShow)
      window.addEventListener('online', this.onOnline)
      document.addEventListener('visibilitychange', this.onVisibilityChange)

      // Periodic reconciliation. `ConnectionMonitor` already handles the transport half of OV4 —
      // it polls on a real interval, detects two missed 3s pings as stale, and reopens on
      // visibilitychange. This is the half no transport can provide: a commit whose XADD never
      // landed produces no signal at all, so a perfectly healthy socket delivers nothing and both
      // sides think they agree. Only asking anyway finds it.
      //
      // Cheap because it goes through the sequencer: if the heads match, the answer is one
      // conditional fetch and no morph. Skipped while hidden — a background tab has nothing to
      // reconcile for, and the visibilitychange handler covers coming back.
      const every = Number(this.getAttribute('reconcile-ms')) || RECONCILE_MS
      this.reconcileTimer = setInterval(() => {
        if (document.visibilityState === 'visible') this.sequencer?.resync()
      }, every)
    }

    disconnectedCallback() {
      super.disconnectedCallback()

      clearInterval(this.reconcileTimer)
      window.removeEventListener('pageshow', this.onPageShow)
      window.removeEventListener('online', this.onOnline)
      document.removeEventListener('visibilitychange', this.onVisibilityChange)
      this.leader?.stop()
      this.subscription?.unsubscribe()
      this.sequencer?.stop()
      this.stopWatchingDirty?.()
    }

    onPageShow = (event) => {
      if (event.persisted) this.sequencer?.resync()
    }

    onOnline = () => this.sequencer?.resync()

    // A hidden tab makes a bad leader. Browsers throttle background timers, so its
    // ConnectionMonitor takes minutes rather than a few seconds to notice a dead socket — and
    // under this design every visible follower is then waiting blind behind it, with only the
    // five-minute reconcile to save them. Before this, each tab held its own socket and noticed
    // for itself.
    //
    // So: drop the lock on hide and re-queue for it. A visible tab waiting behind us takes over;
    // if every tab is hidden we get it straight back, having cost one resubscribe and the heads
    // transmit that follows it.
    onVisibilityChange = () => {
      if (document.visibilityState !== 'hidden') return
      if (!this.leader?.isLeader) return

      this.leader.stop()
      this.leader.start()
    }

    streamsChanged(heads) {
      const held = Object.keys(this.json('heads')).sort().join('\u0000')
      return held !== Object.keys(heads ?? {}).sort().join('\u0000')
    }

    // Both messages a channel sends — the `heads` transmit on subscribe and a per-write signal —
    // normalise to the same stream-to-id map, so there is one code path and no `reconnected`
    // branch: every connection opens by naming the current heads, and a gap opened while
    // disconnected arrives as an ordinary mismatch.
    // Only the leader holds a consumer subscription, so only the leader re-derives one. A
    // follower's head keys change for exactly the same reason the leader's do, and the leader is
    // looking at the same fragment — so it re-subscribes on its own behalf and everybody's.
    resubscribe(params) {
      if (!this.leader?.isLeader) return

      this.subscription?.unsubscribe()
      this.subscription = subscribe(params, {
        received: (data) => {
          this.sequencer.observe(headsIn(data))
          // Raw, not normalised. `headsIn` runs at both ends so there is one wire shape rather
          // than two, and a follower cannot be handed something the channel never sent.
          this.leader.publish(data)
        }
      })
    }

    json(name) {
      try {
        return JSON.parse(this.getAttribute(name) ?? '{}')
      } catch {
        return {}
      }
    }

    async fetchFragment(signal) {
      // Wait for this tab's own optimistic writes to settle before asking the server anything.
      // Fetching mid-drag would return a board that still has the card in its old column and morph
      // it back under the cursor. Waiting rather than skipping is what makes it converge: the
      // fetch that eventually runs sees the state after our own write, so one round trip fixes
      // everything. The sequencer's debounce means a burst of signals during a drag is still one
      // fetch on the other side of this.
      await settled()

      const url = new URL(this.getAttribute('url') ?? location.href, location.href)
      url.searchParams.set('sync_fragment', '1')

      const response = await fetch(url, {
        signal,
        credentials: 'same-origin',
        redirect: 'follow',
        // Accept: text/html because there is no JSON renderer in this app — application/json is a
        // 406 and */* leaves respond_with unable to pick a format at all.
        headers: { Accept: 'text/html', 'X-Requested-With': 'XMLHttpRequest' }
      })

      // The thing this page shows is gone. Terminal, and specifically not "offline" — retrying a
      // 404 forever while telling the user their network is down is the wrong story twice.
      if (response.status === 404) return { status: 'gone' }

      // Authentication redirects to the sign-in page, so a followed redirect on what should be a
      // same-page refetch means the session ended.
      if (response.status === 401 || response.redirected) return { status: 'signed-out' }

      if (!response.ok) throw new Error(`sync refetch: HTTP ${response.status}`)

      const doc = new DOMParser().parseFromString(await response.text(), 'text/html')
      const root = doc.querySelector(this.constructor.componentName)
      if (!root) throw new Error('sync refetch: response contained no <sync-stream>')

      // Heads come off the parsed response, not off the wire. The fragment and the ids it is
      // stamped with travel together, so the client can never hold an id newer than its own DOM.
      return {
        status: 'ok',
        heads: JSON.parse(root.getAttribute('heads') ?? '{}'),
        html: root.innerHTML
      }
    }
  }
)
