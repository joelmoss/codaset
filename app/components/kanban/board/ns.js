import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { beginWrite, syncFetch } from '/app/components/sync/runtime/writes.js'

WebComponent.register(
  class extends WebComponent {
    static componentName = 'kanban-board'
    static actions = {
      dragstart: ['onDragStart'],
      dragover: ['onDragOver'],
      drop: ['onDrop'],
      dragend: ['onDragEnd']
    }

    onDragStart(event, card) {
      event.dataTransfer.setData('text/plain', card.dataset.cardId)
      event.dataTransfer.effectAllowed = 'move'
      card.dataset.dragging = 'true'
    }

    onDragOver(event, column) {
      event.preventDefault()
      event.dataTransfer.dropEffect = 'move'
      column.dataset.over = 'true'
    }

    onDragEnd(event, card) {
      delete card.dataset.dragging
      this.$$('kanban-column[data-over]').forEach((c) => {
        delete c.dataset.over
      })
    }

    async onDrop(event, column) {
      event.preventDefault()
      const cardId = event.dataTransfer.getData('text/plain')
      const card = this.$(`[data-card-id="${cardId}"]`)
      if (!card) return

      const fromState = card.dataset.cardState
      const toState = column.dataset.state
      delete column.dataset.over
      if (fromState === toState) return

      const dropzone = column.querySelector('[data-target="dropzone"]')
      const originalParent = card.parentElement
      dropzone.prepend(card)
      card.dataset.cardState = toState

      // The barrier spans the optimistic move AND its revert, not just the request. A sync morph
      // landing in that window would replace the board with the server's view — which still has
      // the card in its old column — and leave the references below pointing at nodes that are no
      // longer in the document, so the revert would silently do nothing.
      const write = beginWrite()

      // Critical: any failure (server error, fetch reject, network drop) must revert.
      // If we let an exception escape, the optimistic move sticks despite no save.
      let ok = false
      try {
        ok = await this.patchCard(cardId, toState)
      } catch {
        ok = false
      } finally {
        if (!ok) this.revert(cardId, originalParent, fromState)
        // Released only after the revert, so the two can never interleave.
        write.done()
      }
    }

    // Both nodes are re-resolved rather than trusted. The barrier makes a morph during the await
    // unlikely, not impossible — it is bounded by a timeout — and a morph swaps these elements for
    // new ones, leaving the captured pair detached. Prepending into a detached parent would not
    // fail: the card would simply disappear from the board, which is worse than not reverting.
    //
    // The id lookup is the reliable path (Components::Kanban::Board gives every node one). The
    // isConnected check is the fallback for markup without ids, and rejects a stale reference for
    // the same reason.
    revert(cardId, originalParent, fromState) {
      const card = this.$(`[data-card-id="${cardId}"]`)
      if (!card) return

      const byId = originalParent?.id ? this.$(`#${CSS.escape(originalParent.id)}`) : null
      const parent = byId ?? (originalParent?.isConnected ? originalParent : null)
      if (!parent) return

      parent.prepend(card)
      card.dataset.cardState = fromState
    }

    async patchCard(id, state) {
      const body = new URLSearchParams()
      body.set('card[state]', state)

      // Form-encoded body; syncFetch supplies Accept: text/html (application/json is a 406 here,
      // and */* leaves respond_with unable to pick a format) plus X-Sync-Request, which is what
      // makes the controller answer 204 instead of a 303 this would then follow — downloading a
      // whole card page per drag only to discard it.
      const response = await syncFetch(`/cards/${id}`, {
        method: 'PATCH',
        body: body.toString(),
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' }
      })
      return response.ok
    }
  }
)
