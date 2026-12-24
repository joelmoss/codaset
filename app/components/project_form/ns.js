import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

const PAUSE = 250

WebComponent.register(
  class extends WebComponent {
    static componentName = 'project-form'
    static actions = { input: ['suggest', 'typed'] }

    disconnectedCallback() {
      this.cancel()
      super.disconnectedCallback?.()
    }

    // The person's own code, rather than none or the last one offered.
    get chosen() {
      const code = this.$codeTarget.value
      return code !== '' && code !== this.offered
    }

    // Clearing the code hands it back to the name.
    typed() {
      this.cancel()
      this.suggest()
    }

    suggest() {
      if (this.chosen || !this.dataset.suggestUrl) return
      this.cancel()
      this.timer = setTimeout(() => this.fetchCode(), PAUSE)
    }

    async fetchCode() {
      const name = this.$nameTarget.value.trim()
      if (!name) {
        this.$codeTarget.value = ''
        return
      }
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
