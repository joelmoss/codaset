// The workflow editor's forms, submitted in the background. Each form posts one command; on
// success the page asks its <sync-stream> to refetch its own render and morph it in, so focus,
// scroll and open popovers survive, and a refusal or warning shows in the notice line instead of a
// reload. Without this script every form still works as a plain POST and redirect.
//
// Text inputs and selects marked `data-autosubmit` submit on change. A category change that
// would change what cards mean asks first (`data-confirm`), and puts the old value back if not; so
// does a form marked `data-confirm`, such as Detach.
//
// The failure messages for a refusal with no message and for a dropped connection come from the
// locale file, rendered onto this element as `data-failed` and `data-offline`.

import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { beginWrite, syncFetch } from '/app/components/sync/runtime/writes.js'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'workflow-editor'

    connectedCallback() {
      super.connectedCallback()
      this.onSubmit = this.onSubmit.bind(this)
      this.onChange = this.onChange.bind(this)
      this.addEventListener('submit', this.onSubmit)
      this.addEventListener('change', this.onChange)
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      this.removeEventListener('submit', this.onSubmit)
      this.removeEventListener('change', this.onChange)
    }

    onChange(event) {
      const field = event.target
      if (!field.matches?.('[data-autosubmit]')) return

      if (field.dataset.confirm && !window.confirm(field.dataset.confirm)) {
        field.value = [...field.options].find((option) => option.defaultSelected)?.value ?? ''
        return
      }
      field.form?.requestSubmit()
    }

    async onSubmit(event) {
      const form = event.target
      if (!form.matches('form[data-edit]')) return

      event.preventDefault()
      if (form.dataset.confirm && !window.confirm(form.dataset.confirm)) return

      const body = new FormData(form)
      if (event.submitter?.name) body.set(event.submitter.name, event.submitter.value)

      const write = beginWrite()
      form.setAttribute('aria-busy', 'true')
      try {
        const response = await syncFetch(form.action, {
          body,
          headers: { Accept: 'application/json' }
        })
        const result = await response.json().catch(() => ({ ok: response.ok }))
        if (result.ok) {
          form.closest('[popover]')?.hidePopover?.()
          this.notify((result.warnings || []).join(' '), 'warning')
        } else {
          this.notify(result.message || this.dataset.failed, 'error')
        }
      } catch {
        this.notify(this.dataset.offline, 'error')
      } finally {
        form.removeAttribute('aria-busy')
        write.done()
        // Refetch either way: a refusal puts the field back to what the server holds.
        this.querySelector('sync-stream')?.dispatchEvent(new CustomEvent('sync:refresh'))
      }
    }

    notify(text, kind) {
      const notice = this.querySelector('[data-notice]')
      if (!notice) return

      notice.textContent = text
      notice.dataset.kind = kind
      notice.hidden = !text
      clearTimeout(this.noticeTimer)
      if (text) this.noticeTimer = setTimeout(() => { notice.hidden = true }, 8000)
    }
  }
)
