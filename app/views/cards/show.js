import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-detail'

    connectedCallback() {
      super.connectedCallback()
      this.listeners = new AbortController()
      const { signal } = this.listeners
      this.narrow = matchMedia('(width < 820px)')
      this.sections = this.querySelector('#card-sections')
      this.menu = this.querySelector('#link-cards')
      this.adapt()
      this.narrow.addEventListener('change', this.adapt, { signal })
      document.addEventListener('click', this.onClick, { signal })
      document.addEventListener('focusin', this.closeMenuOutside, { signal })
      this.addEventListener('keydown', this.onKeyDown, { signal })
      document.addEventListener('scroll', this.highlightSection, { passive: true, signal })
      window.addEventListener('hashchange', this.highlightSection, { signal })

      // The first or last link of a kind adds or removes both the section and its jump link.
      this.linksChanged = new MutationObserver(this.readSections)
      this.linksChanged.observe(this.closest('sync-stream'), { attributeFilter: ['heads'] })
      this.resized = new ResizeObserver(this.highlightSection)
      this.resized.observe(this)
      this.readSections()
    }

    disconnectedCallback() {
      super.disconnectedCallback()
      this.listeners.abort()
      this.linksChanged.disconnect()
      this.resized.disconnect()
    }

    adapt = () => {
      this.querySelector('#card-summary').open = !this.narrow.matches
      this.sections.open = !this.narrow.matches
    }

    readSections = () => {
      this.links = [...this.sections.querySelectorAll('a')]
      this.targets = this.links.map(link => document.getElementById(link.hash.slice(1)))
      this.highlightSection()
    }

    highlightSection = () => {
      // Short sections can share the last screen. Keep the requested one highlighted when
      // there isn't enough page left to bring it to the top.
      const end = window.scrollY + innerHeight >= document.documentElement.scrollHeight - 1
      const line = (this.narrow.matches ? this.sections.querySelector('summary').offsetHeight : 0) +
        Math.max(48, innerHeight * 0.1)
      let index = this.targets.findLastIndex(target => target.getBoundingClientRect().top <= line)
      if (end) {
        const requested = this.links.findIndex(link => link.hash === location.hash)
        if (requested >= 0 && this.targets[requested].getBoundingClientRect().top >= 0) {
          index = requested
        } else if (window.scrollY > 0) {
          index = this.links.length - 1
        }
      }
      const link = this.links[Math.max(0, index)]
      if (this.selected === link && link.hasAttribute('aria-current')) return
      this.selected?.removeAttribute('aria-current')
      this.selected = link
      link.setAttribute('aria-current', 'location')
      this.sections.querySelector('[data-current-section]').textContent = link.querySelector('span').textContent
    }

    closeMenuOutside = event => {
      if (this.menu.open && !this.menu.contains(event.target)) this.menu.open = false
    }

    onClick = event => {
      this.closeMenuOutside(event)
      if (!this.contains(event.target)) return
      const button = event.target.closest('button[data-copy]')
      if (button) this.copy(button)
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
      if (this.narrow.matches && event.target.closest('#card-sections a')) this.sections.open = false
    }

    onKeyDown = event => {
      if (event.key !== 'Escape') return
      const details = event.target.closest('#card-sections[open], #link-cards[open], #card-panel-actions[open]')
      if (!details) return
      details.open = false
      details.querySelector('summary').focus()
    }

    async copy(button) {
      const status = button.nextElementSibling
      clearTimeout(status.timeout)
      try {
        await navigator.clipboard.writeText(button.dataset.copy)
        status.textContent = 'Copied'
        status.timeout = setTimeout(() => { status.textContent = '' }, 2000)
      } catch {
        status.textContent = `Copy manually: ${button.dataset.copy}`
      }
    }
  }
)
