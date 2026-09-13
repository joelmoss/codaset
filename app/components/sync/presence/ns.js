// <sync-presence> — the avatar stack.
//
// The one place in this design that receives HTML over the wire instead of a signal. Presence
// changes on every tab open, close, sleep and wake, so routing it through the signal path would
// make one person opening a tab trigger a full refetch in every other browser on the page.
//
// The fragment is viewer-independent by construction — that is what makes broadcasting it safe —
// so the one viewer-dependent thing, "which of these is me", is stamped here.
import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { subscribe } from '/app/components/sync/runtime/socket.js'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'sync-presence'

    connectedCallback() {
      super.connectedCallback()

      const room = this.getAttribute('room')
      if (!room) return

      this.subscription = subscribe(
        { channel: 'Sync::PresenceChannel', room },
        {
          received: (data) => {
            if (data?.type !== 'presence') return
            this.innerHTML = data.html
            this.markSelf()
          }
        }
      )
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      this.subscription?.unsubscribe()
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
