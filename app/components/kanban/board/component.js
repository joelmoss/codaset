import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'

// Drag events (dragstart/dragover/drop/dragend) aren't in the WebComponent actions whitelist,
// so we wire them manually here. We still lean on the WebComponent base for $()/$$() and target
// proxies elsewhere in the file.
WebComponent.register(
  class extends WebComponent {
    static componentName = 'kanban-board'

    connectedCallback() {
      super.connectedCallback()
      this.addEventListener('dragstart', this)
      this.addEventListener('dragover', this)
      this.addEventListener('drop', this)
      this.addEventListener('dragend', this)
    }

    handleEvent(event) {
      switch (event.type) {
        case 'dragstart':
          return this.onDragStart(event)
        case 'dragover':
          return this.onDragOver(event)
        case 'drop':
          return this.onDrop(event)
        case 'dragend':
          return this.onDragEnd(event)
      }
    }

    onDragStart(event) {
      const card = event.target.closest('[data-card-id]')
      if (!card) return
      event.dataTransfer.setData('text/plain', card.dataset.cardId)
      event.dataTransfer.effectAllowed = 'move'
      card.dataset.dragging = 'true'
    }

    onDragOver(event) {
      const column = event.target.closest('kanban-column')
      if (!column) return
      event.preventDefault()
      event.dataTransfer.dropEffect = 'move'
      column.dataset.over = 'true'
    }

    onDragEnd(event) {
      const card = event.target.closest('[data-card-id]')
      if (card) delete card.dataset.dragging
      this.$$('kanban-column[data-over]').forEach((c) => {
        delete c.dataset.over
      })
    }

    async onDrop(event) {
      event.preventDefault()
      const column = event.target.closest('kanban-column')
      const cardId = event.dataTransfer.getData('text/plain')
      const card = this.$(`[data-card-id="${cardId}"]`)
      if (!column || !card) return

      const fromState = card.dataset.cardState
      const toState = column.dataset.state
      delete column.dataset.over
      if (fromState === toState) return

      const dropzone = column.querySelector('[data-target="dropzone"]')
      const originalParent = card.parentElement
      dropzone.prepend(card)
      card.dataset.cardState = toState

      // Critical: any failure (server error, fetch reject, network drop) must revert.
      // If we let an exception escape, the optimistic move sticks despite no save.
      let ok = false
      try {
        ok = await this.patchCard(cardId, toState)
      } catch {
        ok = false
      }

      if (!ok) {
        originalParent.prepend(card)
        card.dataset.cardState = fromState
      }
    }

    async patchCard(id, state) {
      const token = document.querySelector('meta[name="csrf-token"]')?.content
      const body = new URLSearchParams()
      body.set('card[state]', state)

      // Form-encoded body + Accept: text/html so the controller's HTML
      // responder handles the request (it redirects on success). Sending
      // Accept: application/json yields 406 because no JSON renderer is
      // registered; sending Accept: */* yields ActionController::UnknownFormat
      // because the format ends up ambiguous to respond_with.
      const response = await fetch(`/cards/${id}`, {
        method: 'PATCH',
        credentials: 'same-origin',
        redirect: 'follow',
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          Accept: 'text/html',
          'X-CSRF-Token': token ?? '',
          'X-Requested-With': 'XMLHttpRequest'
        },
        body: body.toString()
      })
      return response.ok || response.redirected
    }
  }
)
