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
import { headsIn } from '/app/components/sync/runtime/protocol.js'
import { settled } from '/app/components/sync/runtime/writes.js'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'sync-stream'

    connectedCallback() {
      super.connectedCallback()

      this.sequencer = new Sequencer({
        heads: this.json('heads'),
        fetchFragment: (signal) => this.fetchFragment(signal),
        onFragment: ({ heads, html }) => {
          // The attribute is written back as well as the sequencer's own map. The map is what
          // drives the comparison, but a morph only ever replaces this element's children, so
          // without this the attribute keeps saying whatever the page was first rendered with —
          // and a stale id sitting in the DOM is a trap for the next person to read it.
          this.setAttribute('heads', JSON.stringify(heads))
          morph(this, html)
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

      // Both messages a channel sends — the `heads` transmit on subscribe and a per-write signal —
      // normalise to the same stream-to-id map, so there is one code path and no `reconnected`
      // branch: every connection opens by naming the current heads, and a gap opened while
      // disconnected arrives as an ordinary mismatch.
      this.subscription = subscribe(this.json('subscription'), {
        received: (data) => this.sequencer.observe(headsIn(data))
      })

      // The one people forget. A back-navigation restores the page from bfcache with a dead socket
      // and a stale head: it looks live and never updates again. Closing on pagehide is also what
      // keeps the page bfcache-eligible in the first place.
      window.addEventListener('pageshow', this.onPageShow)
      window.addEventListener('online', this.onOnline)
    }

    disconnectedCallback() {
      super.disconnectedCallback()

      window.removeEventListener('pageshow', this.onPageShow)
      window.removeEventListener('online', this.onOnline)
      this.subscription?.unsubscribe()
      this.sequencer?.stop()
      this.stopWatchingDirty?.()
    }

    onPageShow = (event) => {
      if (event.persisted) this.sequencer?.resync()
    }

    onOnline = () => this.sequencer?.resync()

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
