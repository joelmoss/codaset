import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { beginWrite, syncFetch } from '/app/components/sync/runtime/writes.js'
import { refusalReason, showReason } from '/app/components/sync/runtime/reason.js'
import '/app/components/card/undo_bar/ns.js'

const SAVE_TIMEOUT_MS = 15_000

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
      if (this.saving) {
        event.preventDefault()
        return
      }
      this.draggedCard = card
      event.dataTransfer.setData('text/plain', card.dataset.cardId)
      event.dataTransfer.effectAllowed = 'move'
      card.dataset.dragging = 'true'
      this.markRefused(card)
    }

    // The moves this card may not make, as the server rendered them for this viewer (ADR 0003):
    // the card names refused statuses by an index into the board's reasons. A card limit is the
    // one rule read off the column instead, because it depends on what the column holds now —
    // its true total, which a truncated column still carries. The card's own column is a reorder
    // and never refused. Each refused column carries its reason, which greys it out and is what
    // it says while the card is over it.
    markRefused(card) {
      const reasons = JSON.parse(this.dataset.reasons || '[]')
      const refused = JSON.parse(card.dataset.refused || '{}')
      for (const column of this.$$('kanban-column')) {
        if (column.dataset.state === card.dataset.cardState) continue
        const index = refused[column.dataset.state]
        const reason = index === undefined ? this.limitRefusal(column) : reasons[index]
        if (reason) column.dataset.refused = reason
      }
    }

    limitRefusal(column) {
      const limit = Number(column.dataset.cardLimit)
      if (!limit || column.dataset.limitBlocks !== 'true') return null
      return Number(column.dataset.total) >= limit ? column.dataset.limitReason : null
    }

    clearRefused() {
      this.$$('kanban-column[data-refused]').forEach((column) => delete column.dataset.refused)
      this.refusedOver = null
    }

    // The bar the move answered with (Components::Card::UndoBar), the same one the card page shows
    // after a move. Outside the board's <sync-stream>, which the refetch this move signals morphs,
    // and in place of any earlier bar, whose Undo this move may already have made stale.
    showUndo(html) {
      const template = document.createElement('template')
      template.innerHTML = html.trim()
      const bar = template.content.querySelector('card-undo')
      if (!bar) return

      document.querySelectorAll('card-undo').forEach((earlier) => earlier.remove())
      const stream = this.closest('sync-stream')
      ;(stream?.parentElement ?? document.body).append(bar)
    }

    insertionTarget(column, y, card) {
      return [...column.querySelectorAll('[data-card-id]')].find((candidate) => {
        if (candidate === card) return false
        const rect = candidate.getBoundingClientRect()
        return y < rect.top + rect.height / 2
      }) ?? null
    }

    clearIndicators() {
      this.$$('kanban-column[data-over]').forEach((c) => delete c.dataset.over)
      this.$$('[data-insert]').forEach((c) => delete c.dataset.insert)
    }

    // A refused column skips `preventDefault()`, so the browser draws the not-allowed cursor and
    // `drop` never fires: the refusal costs no request. Releasing there shows the reason.
    onDragOver(event, column) {
      if (!this.draggedCard || this.saving) return
      this.clearIndicators()

      if (column.dataset.refused) {
        column.dataset.over = 'refused'
        this.refusedOver = column
        return
      }
      this.refusedOver = null

      event.preventDefault()
      event.dataTransfer.dropEffect = 'move'
      column.dataset.over = 'true'
      const before = this.insertionTarget(column, event.clientY, this.draggedCard)
      if (before) before.dataset.insert = 'before'
      else {
        const cards = [...column.querySelectorAll('[data-card-id]')]
          .filter((card) => card !== this.draggedCard)
        const last = cards.at(-1)
        if (last) last.dataset.insert = 'after'
      }
    }

    onDragEnd(event, card) {
      delete card.dataset.dragging
      this.draggedCard = null
      this.clearIndicators()
      showReason(this.refusedOver?.dataset.refused)
      this.clearRefused()
    }

    async onDrop(event, column) {
      event.preventDefault()
      const cardId = event.dataTransfer.getData('text/plain')
      const card = this.$(`[data-card-id="${cardId}"]`)
      if (!card || card !== this.draggedCard || this.saving) return
      if (column.dataset.refused) {
        showReason(column.dataset.refused)
        this.clearIndicators()
        this.clearRefused()
        return
      }
      this.clearRefused()

      const fromState = card.dataset.cardState
      const toState = column.dataset.state
      this.clearIndicators()
      const before = this.insertionTarget(column, event.clientY, card)

      const dropzone = column.querySelector('[data-target="dropzone"]')
      const originalParent = card.parentElement
      const originalNextId = card.nextElementSibling?.dataset.cardId
      if (originalParent === dropzone && card.nextElementSibling === before) return
      // Anchor the visible bottom, not the end of a column that may have hidden cards.
      const after = before ? null : [...dropzone.querySelectorAll('[data-card-id]')]
        .filter((candidate) => candidate !== card).at(-1)

      // The barrier spans the optimistic move AND its revert, not just the request. A sync morph
      // landing in that window would replace the board with the server's view — which still has
      // the card in its old column — and leave the references below pointing at nodes that are no
      // longer in the document, so the revert would silently do nothing.
      const write = beginWrite()
      this.saving = true

      // Critical: any failure (server error, fetch reject, network drop) must revert.
      // If we let an exception escape, the optimistic move sticks despite no save.
      let ok = false
      let confirmPage = null
      try {
        dropzone.insertBefore(card, before)
        card.dataset.cardState = toState
        this.markLanded(card)
        const result =
          await this.patchCard(cardId, toState, before?.dataset.cardId, after?.dataset.cardId)
        ok = result.ok
        confirmPage = result.confirmPage
        // Somebody else's change got there first: the server's reason, from the same rules.
        if (!ok && !confirmPage) showReason(result.reason)
        else if (result.undoBar) this.showUndo(result.undoBar)
      } catch {
        ok = false
      } finally {
        try {
          if (!ok) this.revert(cardId, originalParent, fromState, originalNextId)
        } finally {
          // Released after the revert, including when a detached DOM makes the revert fail.
          this.saving = false
          write.done()
          // A failed response can still follow a committed write. Re-read after the rollback,
          // even if sync already adopted that commit while its response was stalled.
          if (!ok) this.dispatchEvent(new CustomEvent('sync:refresh', { bubbles: true }))
        }
      }
      // The card is back where it was. The page asks, and moves it from there if the answer is yes.
      if (confirmPage) this.visit(confirmPage)
    }

    visit(page) {
      const url = new URL(page, location.href)
      url.searchParams.set('return_to', location.pathname + location.search)
      location.assign(url)
    }

    // Both nodes are re-resolved rather than trusted. The barrier makes a morph during the await
    // unlikely, not impossible — it is bounded by a timeout — and a morph swaps these elements for
    // new ones, leaving the captured pair detached. Inserting into a detached parent would not
    // fail: the card would simply disappear from the board, which is worse than not reverting.
    //
    // The id lookup is the reliable path (Components::Kanban::Board gives every node one). The
    // isConnected check is the fallback for markup without ids, and rejects a stale reference for
    // the same reason.
    revert(cardId, originalParent, fromState, originalNextId) {
      const card = this.$(`[data-card-id="${cardId}"]`)
      if (!card) return
      delete card.dataset.landed

      const byId = originalParent?.id ? this.$(`#${CSS.escape(originalParent.id)}`) : null
      const parent = byId ?? (originalParent?.isConnected ? originalParent : null)
      if (!parent) return

      const next = [...parent.children].find((node) => node.dataset.cardId === originalNextId)
      parent.insertBefore(card, next ?? null)
      card.dataset.cardState = fromState
    }

    // A drop can move a card by very little — a reorder inside one column, or into one the eye
    // was not on — and the cursor is the last place anyone looks afterwards. So the card says where
    // it landed itself.
    //
    // Removing the attribute before setting it, with a reflow between, is what restarts the
    // animation when the same card is dropped twice: re-setting an attribute the element already
    // has changes nothing, and the second drop would land silently. The listeners then clear it,
    // so no timer here has to agree with a duration in the stylesheet.
    //
    // `animationcancel` as well as `animationend`, because `revert` deletes the attribute to call
    // off a rejected move — that cancels the animation, `animationend` never fires, and a
    // once-only listener would sit on the card for the life of the page.
    //
    // The attribute survives the refetch this drop triggers because morph.js keeps it; see
    // `keepAttribute` there for why that is the morph's business rather than ours.
    markLanded(card) {
      delete card.dataset.landed
      void card.offsetWidth
      card.dataset.landed = 'true'

      const clear = () => {
        delete card.dataset.landed
        card.removeEventListener('animationend', clear)
        card.removeEventListener('animationcancel', clear)
      }
      card.addEventListener('animationend', clear)
      card.addEventListener('animationcancel', clear)
    }

    async patchCard(id, state, beforeId, afterId) {
      const body = new URLSearchParams()
      body.set('status_id', state)
      body.set('before_card_id', beforeId ?? '')
      if (afterId) body.set('after_card_id', afterId)

      // Form-encoded body; syncFetch supplies Accept: text/html (application/json is a 406 here,
      // and */* leaves respond_with unable to pick a format) plus X-Sync-Request, which is what
      // makes the controller answer the undo bar, or 204, instead of a 303 this would then
      // follow — downloading a whole card page per drag only to discard it.
      const controller = new AbortController()
      const timeout = setTimeout(() => controller.abort(), SAVE_TIMEOUT_MS)
      try {
        const response = await syncFetch(`/cards/${id}/move`, {
          method: 'PATCH',
          body: body.toString(),
          headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
          signal: controller.signal
        })
        const hasBody = typeof response.text === 'function'
        // A move answers with its undo bar; a reorder, which there is nothing to undo, with 204.
        const undoBar = response.ok && response.status !== 204 && hasBody
          ? await response.text()
          : null
        return {
          ok: response.ok,
          reason: hasBody ? await refusalReason(response) : null,
          confirmPage: response.headers?.get('x-confirm-page') ?? null,
          undoBar
        }
      } finally {
        clearTimeout(timeout)
      }
    }
  }
)
