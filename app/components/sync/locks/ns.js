// <sync-locks> — "Alex is editing this" on the fields somebody else has focused.
//
// Claims a field on focus, releases it on blur, refreshes while you stay in it, and marks the
// fields other people hold. Everything it does is additive: no field is disabled, no submit is
// blocked, and a page whose socket never connects is the form exactly as the server rendered it.
//
// ## Why the refresh timer exists
//
// A lock ages out, because a closed laptop blurs nothing. The TTL has to be short or an abandoned
// field stays "busy" long after its editor left — and a short TTL means a field you are still
// sitting in would lapse while you think. So: re-claim on an interval, at a third of the TTL, for
// as long as the field has focus.
//
// ## Marking, and the one viewer-dependent bit
//
// The channel broadcasts `{ field: user_id }` — no names, no permissions — so one message serves
// every subscriber, which is the property that lets this roster travel as HTML at all. Which of
// those holders is *you* is decided here, off the `current-user-id` meta tag. Your own lock is
// never shown: you know you are in that field.
import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { subscribe } from '/app/components/sync/runtime/socket.js'

// A third of Sync::Lock::TTL. Two missed refreshes still leave the hold alive, which matters on a
// connection bad enough to drop one. Overridable per element so a test does not have to wait ten
// seconds to find out whether the thing this module exists for actually runs.
const REFRESH_MS = 10_000

// Rails names fields `card[title]`. The lock channel's allowlist is the bare attribute.
const FIELD = /^card\[([a-z_]+)\]$/

WebComponent.register(
  class extends WebComponent {
    static componentName = 'sync-locks'

    connectedCallback() {
      super.connectedCallback()

      const card = this.getAttribute('card')
      if (!card) return

      this.held = null
      this.refreshMs = Number(this.getAttribute('refresh-ms')) || REFRESH_MS
      this.subscription = subscribe(
        { channel: 'Sync::LockChannel', card_id: card },
        {
          received: (data) => {
            if (data?.type !== 'locks') return
            this.mark(data.fields ?? {})
          }
        }
      )

      // Delegated, and on the capture phase: focus and blur do not bubble. One pair of listeners
      // covers every field, including any the form grows later.
      this.addEventListener('focusin', this.onFocusIn)
      this.addEventListener('focusout', this.onFocusOut)
    }

    disconnectedCallback() {
      super.disconnectedCallback()

      this.removeEventListener('focusin', this.onFocusIn)
      this.removeEventListener('focusout', this.onFocusOut)
      clearInterval(this.refresh)
      // No explicit release: the channel drops everything this connection held when it
      // unsubscribes, which also covers the ways a tab leaves without telling anyone.
      this.subscription?.unsubscribe()
    }

    onFocusIn = (event) => {
      const field = this.fieldOf(event.target)
      if (!field || field === this.held) return

      this.claim(field)
    }

    onFocusOut = (event) => {
      const field = this.fieldOf(event.target)
      if (!field || field !== this.held) return
      // On to another part of the same field, such as from the text to one of its buttons.
      if (this.fieldOf(event.relatedTarget) === field) return

      clearInterval(this.refresh)
      this.held = null
      this.subscription?.perform('release', { field })
    }

    claim(field) {
      clearInterval(this.refresh)
      this.held = field
      this.subscription?.perform('claim', { field })
      this.refresh = setInterval(
        () => this.subscription?.perform('claim', { field }), this.refreshMs
      )
    }

    // Formatted text has no name of its own, so its editor says which field it writes
    // (Components::MarkdownEditor). Its buttons count as being in the field.
    fieldOf(element) {
      const name = element?.closest?.('[data-field-name]')?.dataset.fieldName ?? element?.name
      return name?.match(FIELD)?.[1] ?? null
    }

    // Marks the *label* rather than the control: an attribute on the input invites styling that
    // looks like the field is disabled, which is the one thing this must not imply.
    mark(fields) {
      const me = document.querySelector('meta[name="current-user-id"]')?.content

      this.querySelectorAll('[data-sync-locked]').forEach((element) => {
        element.removeAttribute('data-sync-locked')
      })

      for (const [field, holder] of Object.entries(fields)) {
        // Your own hold is not news to you, and marking it would make every field you touch look
        // contested.
        if (holder === me) continue

        this.labelFor(field)?.setAttribute('data-sync-locked', '')
      }
    }

    labelFor(field) {
      const control = this.querySelector(`[name="card[${CSS.escape(field)}]"]`)
      // Each radio's label names a choice. The field's name is the group's.
      if (control?.type === 'radio') return control.closest('fieldset')?.querySelector('legend')
      if (!control?.id) return null

      return this.querySelector(`label[for="${CSS.escape(control.id)}"]`)
    }
  }
)
