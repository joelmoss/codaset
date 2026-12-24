import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

const PAUSE = 250

WebComponent.register(
  class extends WebComponent {
    static componentName = 'project-form'
    static actions = { input: ['suggest', 'typed'], change: ['settled'] }

    disconnectedCallback() {
      this.cancel()
      super.disconnectedCallback?.()
    }

    // The person's own code, rather than none or the last one offered.
    get chosen() {
      const code = this.$codeTarget.value
      return code !== '' && code !== this.offered
    }

    typed() {
      this.cancel()
    }

    // Leaving the code blank hands it back to the name. Not while they are still in the field, where
    // it would land in the middle of their typing.
    settled() {
      this.suggest()
    }

    suggest() {
      if (this.chosen || !this.dataset.suggestUrl) return
      this.cancel()
      // The last one was for another name. Blank, a form sent early gets the server's choice.
      this.$codeTarget.value = ''
      this.timer = setTimeout(() => this.fetchCode(), PAUSE)
    }

    async fetchCode() {
      const name = this.$nameTarget.value.trim()
      if (!name) return
      const request = (this.request = new AbortController())
      try {
        const url = `${this.dataset.suggestUrl}?${new URLSearchParams({ name })}`
        const response = await fetch(url, { signal: request.signal })
        const code = response.ok ? await response.text() : ''
        if (!request.signal.aborted && code) this.$codeTarget.value = this.offered = code
      } catch {
        // Aborted by more typing, or offline. The server chooses a code left blank.
      }
    }

    cancel() {
      clearTimeout(this.timer)
      this.request?.abort()
    }
  }
)
