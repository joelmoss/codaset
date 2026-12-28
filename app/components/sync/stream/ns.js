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

// How long a follower waits for the leader's fragment before fetching its own.
//
// This is the entire safety mechanism for sharing fragments, and it is deliberately the *existing*
// path rather than new machinery: a follower that hears nothing simply fetches, exactly as it did
// before. No liveness protocol, no timeout bookkeeping, nothing to starve on if the leader's fetch
// fails or its tab dies mid-flight. The cost of a miss is this much added latency, paid only by a
// tab that is by definition not the one in front of you.
const FRAGMENT_GRACE_MS = 150

// Marks a leader's rendered fragment on the BroadcastChannel, so it is never confused with a
// channel signal. `heads` messages use 'heads' and write signals use the record's polymorphic name,
// neither of which this can collide with.
const FRAGMENT = 'sync-fragment'

// The streams Sync::BoardChannel derives from the viewer's memberships (Sync::Streams.for_user).
const BOARD_PREFIX = 'cards:org:'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'sync-stream'

    connectedCallback() {
      super.connectedCallback()

      this.sequencer = new Sequencer({
        heads: this.json('heads'),
        // Forwards the options too. Dropping them here is invisible — `fetchFragment` defaults
        // them and carries on — and it silently turned every reconcile back into an ordinary run.
        fetchFragment: (signal, options) => this.fetchFragment(signal, options),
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

          // Hand the render to the other tabs, but only once it has demonstrably worked here. A
          // fragment published before the morph would be one this tab could not use itself, which
          // is not something to recommend to anybody else.
          //
          // A no-op on a follower, since `publish` is. Carries the URL so a tab on a different
          // phase can tell it is not for them.
          this.leader?.publish({
            type: FRAGMENT, url: this.refetchUrl().href, release: this.release, heads, html
          })
        },
        onStatus: (status) => {
          this.dataset.syncStatus = status
          if (status === 'gone') {
            // Other pages may still use this channel. Release the lock as well as
            // the subscription, or withdraw from the queue if this tab is following.
            this.leader?.stop()
            const notice = this.querySelector('#sync-status-gone')
            if (notice) this.replaceChildren(notice)
          }
          this.dispatch(':status', { detail: { status } })
        },
        onOutdated: () => {
          if (!hasUnsent()) this.reloadPage()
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
        onMessage: (data) => this.receiveFromLeader(data),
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
      this.addEventListener('sync:refresh', this.onRefresh)
      this.addEventListener('click', this.onClick)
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
      this.removeEventListener('sync:refresh', this.onRefresh)
      this.removeEventListener('click', this.onClick)
      document.removeEventListener('visibilitychange', this.onVisibilityChange)
      this.leader?.stop()
      this.subscription?.unsubscribe()
      this.sequencer?.stop()
      this.stopWatchingDirty?.()
    }

    onRefresh = () => this.sequencer?.resync()

    onClick = (event) => {
      if (event.target.closest('#sync-status-outdated button')) this.reloadPage()
    }

    // At the address the page is refetched from, where that is not the one it is at: a bare /cards
    // is whichever project was looked at last, in any tab, and a refused form's answers a POST.
    reloadPage() {
      const url = new URL(this.getAttribute('url') ?? location.href, location.href)
      if (url.pathname + url.search === location.pathname + location.search) location.reload()
      else location.replace(url)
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
        rejected: () => {
          this.sequencer.resync()
          this.leader.publish({ type: 'rejected' })
        },
        received: (data) => {
          this.observeSignal(data)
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

    // Either the channel's own message, or a fragment the leader already fetched. The two are told
    // apart by shape rather than by who sent them, so a follower cannot be handed one for the other.
    receiveFromLeader(data) {
      if (data?.type === FRAGMENT) {
        this.acceptPushedFragment(data)
        return
      }

      this.observeSignal(data)
    }

    observeSignal(data) {
      // A revoked membership can disappear from the reconnect heads entirely. Only organisation
      // board heads can tell: the board channel streams nothing else, so a page's `project:` head
      // is never in the transmit, and its absence says nothing about access.
      const heads = headsIn(data)
      if (data?.type === 'rejected' || (data?.type === 'heads' &&
          Object.keys(this.json('heads')).some((name) => name.startsWith(BOARD_PREFIX) &&
            !(name in heads)))) {
        this.sequencer?.resync()
        return
      }
      this.sequencer?.observe(heads)
    }

    // **Why accepting another tab's HTML does not break the ordering rule.**
    //
    // sequencer.js rests on never adopting an id for content this tab did not render. A pushed
    // fragment does not break that: `heads` and `html` travel together exactly as they do out of a
    // fetch, and the sequencer still morphs before it adopts. The id is still the one stamped on
    // the HTML that actually landed.
    //
    // What has to be checked is that the HTML is the HTML *this* tab would have asked for. Same
    // browser means same session and same viewer, so the only thing left is the URL — and two board
    // tabs on different phases share a subscription, and therefore a leader, while needing entirely
    // different fragments. A mismatch is dropped and the tab fetches for itself.
    //
    // **The URL check routes; it does not authenticate.** BroadcastChannel is scoped to the
    // ORIGIN, not to this app, so the real trust boundary is "who can run script on this origin" —
    // and a script in another tab, which normally cannot touch this DOM at all, can reach it here.
    // That is fine while every route on the origin is this app: `/demo` and `/letter_thief` are
    // both `Rails.env.development?` in config/routes.rb, and nothing else serves foreign content.
    //
    // It stops being fine the day this origin serves user-supplied or third-party script. If you
    // are adding such a route, this path needs a real authenticity check first — and note that a
    // shared token would have to travel over this same channel to reach followers, so it would
    // have to come from the server, not from the leader.
    acceptPushedFragment(data) {
      if (data.url !== this.refetchUrl().href) return
      // A tab opened since a deploy. This one fetches for itself, and finds that out.
      if (data.release !== this.release) return

      this.pushed?.(data)
    }

    // The build this page came from. A morph never touches the host, so it stays the page's own.
    get release() { return this.getAttribute('release') }

    refetchUrl() {
      const url = new URL(this.getAttribute('url') ?? location.href, location.href)
      url.searchParams.set('sync_fragment', '1')
      return url
    }

    // Resolves with the leader's fragment if one arrives within the grace window, otherwise null.
    // Never rejects: a miss is an ordinary outcome, not a failure.
    waitForPushedFragment(signal) {
      // A listener added to an already-aborted signal never fires. `Sequencer#run` aborts the
      // previous controller synchronously before starting the next run, so a superseded call still
      // suspended at `await settled()` arrives here with a dead signal — and would then arm
      // `this.pushed`, clobbering the live run's handler and costing it the fragment it was waiting
      // for. Nothing is coming for a run nobody is waiting on.
      if (signal.aborted) return Promise.resolve(null)

      return new Promise((resolve) => {
        const done = (value) => {
          clearTimeout(timer)
          this.pushed = null
          signal.removeEventListener('abort', abort)
          resolve(value)
        }
        const abort = () => done(null)
        const timer = setTimeout(() => done(null), FRAGMENT_GRACE_MS)

        this.pushed = (data) => done({ status: 'ok', heads: data.heads, html: data.html })
        signal.addEventListener('abort', abort, { once: true })
      })
    }

    async fetchFragment(signal, { authoritative = false } = {}) {
      // Wait for this tab's own optimistic writes to settle before asking the server anything.
      // Fetching mid-drag would return a board that still has the card in its old column and morph
      // it back under the cursor. Waiting rather than skipping is what makes it converge: the
      // fetch that eventually runs sees the state after our own write, so one round trip fixes
      // everything. The sequencer's debounce means a burst of signals during a drag is still one
      // fetch on the other side of this.
      //
      // Ahead of the shared-fragment wait, not after it, and the consequence is deliberate: a
      // fragment broadcast while this tab has a write pending is NOT captured, because the tab is
      // not listening yet. That looks like a missed optimisation and is the opposite — a fragment
      // the leader rendered before our write landed would morph our own change back out from under
      // us, which is precisely what the barrier exists to prevent. Missing it costs one fetch;
      // taking it would cost the user their drag.
      await settled()

      // A follower takes the leader's copy when there is one. The leader never waits — nothing is
      // coming — so `pushed` is only ever armed on a tab that holds no subscription.
      //
      // Except on a reconcile. That run exists to catch a write whose signal never arrived, and
      // another tab is no more likely to have heard that signal than this one, so accepting its
      // copy would answer the question with the same silence that raised it.
      if (!authoritative && !this.leader?.isLeader) {
        const pushed = await this.waitForPushedFragment(signal)
        if (pushed) return pushed
      }

      const url = this.refetchUrl()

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
      if (root.getAttribute('release') !== this.release) return { status: 'outdated' }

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

// Whether reloading the page would lose something: a field that is not as the server rendered it,
// a form given back unsaved (Components::Card::Composer), or an open dialog, somebody's task. The
// whole document, because a reload is of all of it. The Markdown editor writes to its textarea.
function hasUnsent() {
  if (document.querySelector('dialog[open], [data-unsaved]')) return true

  return [...document.querySelectorAll('input, textarea, select')].some((field) => {
    if (field.type === 'hidden') return false
    if (field.type === 'checkbox' || field.type === 'radio') {
      return field.checked !== field.defaultChecked
    }
    if (field.localName !== 'select') return field.value !== field.defaultValue

    // With nothing marked selected, a list starts on its first option.
    const options = [...field.options]
    return options.some((option) => option.defaultSelected)
      ? options.some((option) => option.selected !== option.defaultSelected)
      : field.selectedIndex > 0
  })
}
