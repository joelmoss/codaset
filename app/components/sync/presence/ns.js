// <sync-presence> — the avatar stack.
//
// The one place in this design that receives HTML over the wire instead of a signal. Presence
// changes on every tab open, close, sleep and wake, so routing it through the signal path would
// make one person opening a tab trigger a full refetch in every other browser on the page.
//
// The fragment is viewer-independent by construction — that is what makes broadcasting it safe —
// so the one viewer-dependent thing, "which of these is me", is stamped here.
//
// ## The trust boundary on the follower path
//
// A follower sets `innerHTML` from a message the leader fans out, and BroadcastChannel is scoped to
// the ORIGIN rather than to this app. So the real boundary is "who can run script on this origin":
// a script in another tab, which normally cannot touch this DOM at all, can reach it through the
// channel. Fine while every route here is this app — `/demo` and `/letter_thief` are both
// `Rails.env.development?` — and not fine the day the origin serves user-supplied or third-party
// script. There is no useful check to add short of a server-issued secret, because anything the
// leader could send to prove itself travels over the same channel an attacker is already reading.
// See the matching note in app/components/sync/stream/ns.js.
import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { subscribe } from '/app/components/sync/runtime/socket.js'
import { Leader } from '/app/components/sync/runtime/leader.js'
import { subscriptionKey } from '/app/components/sync/runtime/protocol.js'

// Namespaced away from <sync-stream>'s elections, which are keyed on their own subscription
// params. A board tab holds an election per organisation room here and one for the board channel
// there, and they must not collide.
const LEADER_PREFIX = 'codaset.presence:'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'sync-presence'

    connectedCallback() {
      super.connectedCallback()

      const room = this.getAttribute('room')
      if (!room) return

      this.params = { channel: 'Sync::PresenceChannel', room }

      // One subscription per browser per room, not one per tab — and here that is the difference
      // between a tab opening a WebSocket and opening nothing at all. Action Cable connects lazily,
      // on the first `subscriptions.create`, so a tab whose <sync-stream> is already a follower and
      // whose presence is too holds no subscriptions and therefore no socket. Presence was the last
      // thing keeping one open in every duplicate tab.
      //
      // Counting browsers rather than tabs is also the truer answer to "who is here": the roster
      // already de-duplicates by user, so the stack looks identical either way.
      //
      // The heartbeat is Action Cable's server-side `periodically`, not a client timer, so a
      // backgrounded leader cannot let anyone age out of the room while a visible tab is open.
      this.leader = new Leader({
        name: LEADER_PREFIX + subscriptionKey(this.params),
        // Replay on, unlike <sync-stream>: a roster exists nowhere but this channel, so a tab that
        // opens into a quiet room has no other way to learn who is here.
        replay: true,
        onMessage: (data) => this.apply(data),
        onElected: () => this.subscribeToRoom(),
        onDemoted: () => {
          this.subscription?.unsubscribe()
          this.subscription = null
        }
      })
      this.leader.start()

      document.addEventListener('visibilitychange', this.onVisibilityChange)
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      document.removeEventListener('visibilitychange', this.onVisibilityChange)
      this.leader?.stop()
      this.subscription?.unsubscribe()
    }

    // Same hazard as <sync-stream>, same answer. If the hidden leader's socket dies, the server
    // drops it from the room and everyone else watches this person leave — while a visible tab in
    // the same browser sits there showing a roster nothing will ever correct, because the lock is
    // still held by the tab that died quietly. Hand it to a visible tab instead.
    onVisibilityChange = () => {
      if (document.visibilityState !== 'hidden') return
      if (!this.leader?.isLeader) return

      this.leader.stop()
      this.leader.start()
    }

    subscribeToRoom() {
      this.subscription?.unsubscribe()
      this.subscription = subscribe(this.params, {
        received: (data) => {
          this.apply(data)
          // Raw, so a follower sees exactly what the channel sent and the filtering below happens
          // once per tab rather than being something the leader decided on its behalf.
          this.leader.publish(data)
        }
      })
    }

    apply(data) {
      if (data?.type !== 'presence') return

      this.innerHTML = data.html
      this.markSelf()
    }

    // No morph: the stack is a handful of spans with no user state in them, nothing is focusable
    // and nothing is being typed into. Idiomorph here would buy a diff nobody can perceive.
    markSelf() {
      const me = document.querySelector('meta[name="current-user-id"]')?.content
      if (!me) return

      this.querySelector(`[data-user-id="${CSS.escape(me)}"]`)?.setAttribute('data-self', '')
    }
  }
)
