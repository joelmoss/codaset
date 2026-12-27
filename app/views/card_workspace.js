import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-dashboard'

    connectedCallback() {
      super.connectedCallback()
      this.listeners = new AbortController()
      const { signal } = this.listeners
      this.views = this.querySelector('#card-views')
      this.filters = this.querySelector('#card-filters')
      this.summary = this.querySelector('#place-summary')
      this.narrow = matchMedia('(width < 980px)')
      this.adapt()
      this.narrow.addEventListener('change', this.adapt, { signal })
      document.addEventListener('click', this.closeOutside, { signal })
      document.addEventListener('focusin', this.closeOutside, { signal })
      this.addEventListener('keydown', this.onKeyDown, { signal })
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      this.listeners.abort()
    }

    adapt = () => {
      this.views.open = !this.narrow.matches
      if (this.summary) this.summary.open = !this.narrow.matches
    }

    closeOutside = ({ target }) => {
      if (this.filters.open && !this.filters.contains(target)) this.filters.open = false
      if (this.narrow.matches && !this.views.contains(target)) this.views.open = false
    }

    onKeyDown = event => {
      if (event.key !== 'Escape' || event.defaultPrevented) return
      const menu = event.target.closest('details[open]')
      if (menu !== this.filters && !(this.narrow.matches && menu === this.views)) return
      menu.open = false
      menu.querySelector('summary').focus()
    }
  }
)
