import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { beginWrite, syncFetch } from '/app/components/sync/runtime/writes.js'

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

    // The lane graph is the server's — Card::LANE_GRAPH, rendered onto the board as
    // `data-lane-graph`. A column this card cannot legally reach gets NO preventDefault, so the
    // browser draws the not-allowed cursor and `drop` never fires. That is the explanation a
    // bodiless 422 could never give: the graph refuses paused → todo, the drag used to be offered
    // anyway, and the card snapped back saying nothing.
    //
    // Keyed on `data-card-state`, which onDrop moves optimistically — so a second drag straight
    // after a first consults the row the card is now in, not the one it came from.
    //
    // Indicators are cleared BEFORE the gate, so dragging off a legal column onto a forbidden one
    // leaves no insertion line lit behind on the column just left.
    onDragOver(event, column) {
      if (!this.draggedCard || this.saving) return
      this.clearIndicators()

      // Parsed once, and a failure is cached as null rather than retried: `??=` would re-throw on
      // every dragover, ~60 a second while the pointer moves.
      //
      // **Fails open.** This gate only duplicates a check the server already enforces, so a
      // missing or malformed attribute must fall through to the drop, the 422 and the snap-back —
      // the behaviour that existed before the gate. Throwing here would skip `preventDefault()`,
      // and a column accepts a drop ONLY when that runs, so one bad attribute would silently kill
      // dragging on the whole board. Reachable: a morph pulls a fragment rendered by an older
      // server, with no `data-lane-graph` on it, into this bundle mid-deploy.
      if (this.laneGraph === undefined) {
        try {
          this.laneGraph = JSON.parse(this.dataset.laneGraph)
        } catch {
          this.laneGraph = null
        }
      }
      if (this.laneGraph &&
          !this.laneGraph[this.draggedCard.dataset.cardState]?.includes(column.dataset.state)) {
        return
      }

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
    }

    async onDrop(event, column) {
      event.preventDefault()
      const cardId = event.dataTransfer.getData('text/plain')
      const card = this.$(`[data-card-id="${cardId}"]`)
      if (!card || card !== this.draggedCard || this.saving) return

      const fromState = card.dataset.cardState
      const toState = column.dataset.state
      this.clearIndicators()
      const before = this.insertionTarget(column, event.clientY, card)

      const dropzone = column.querySelector('[data-target="dropzone"]')
      const originalParent = card.parentElement
      const originalNextId = card.nextElementSibling?.dataset.cardId
      if (originalParent === dropzone && card.nextElementSibling === before) return
      // Anchor the visible bottom, not the end of a lane that may have hidden cards.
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
      try {
        dropzone.insertBefore(card, before)
        card.dataset.cardState = toState
        this.markLanded(card)
        ok = await this.patchCard(cardId, toState, before?.dataset.cardId, after?.dataset.cardId)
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

    // A drop can move a card by very little — a reorder inside one lane, or into a column the eye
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
      body.set('card[state]', state)
      body.set('before_card_id', beforeId ?? '')
      if (afterId) body.set('after_card_id', afterId)

      // Form-encoded body; syncFetch supplies Accept: text/html (application/json is a 406 here,
      // and */* leaves respond_with unable to pick a format) plus X-Sync-Request, which is what
      // makes the controller answer 204 instead of a 303 this would then follow — downloading a
      // whole card page per drag only to discard it.
      const controller = new AbortController()
      const timeout = setTimeout(() => controller.abort(), SAVE_TIMEOUT_MS)
      try {
        const response = await syncFetch(`/cards/${id}`, {
          method: 'PATCH',
          body: body.toString(),
          headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
          signal: controller.signal
        })
        return response.ok
      } finally {
        clearTimeout(timeout)
      }
    }
  }
)
