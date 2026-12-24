import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { beginWrite, syncFetch } from '/app/components/sync/runtime/writes.js'
import { refusalReason, showReason } from '/app/components/sync/runtime/reason.js'

const SAVE_TIMEOUT_MS = 15_000
// Long enough for a screen reader to finish with the refocused button before the news.
const ANNOUNCE_DELAY_MS = 500
const SCROLL_EDGE = 64

// Reorders a parent's children: a row dragged by its handle, or moved one place by its buttons.
//
// Either way the row moves at once and the write follows, with sync held off until it settles
// (writes.js). A refusal puts the row back, says why, and refetches the order as it now is.
WebComponent.register(
  class extends WebComponent {
    static componentName = 'card-children'
    static actions = { submit: ['onStep'] }

    // Not one of the events WebComponent offers as an action.
    connectedCallback() {
      super.connectedCallback?.()
      this.connection = new AbortController()
      this.addEventListener('pointerdown', (event) => {
        const handle = event.target.closest('[data-handle]')
        if (handle) this.onGrab(event, handle)
      }, { signal: this.connection.signal })
    }

    disconnectedCallback() {
      super.disconnectedCallback?.()
      this.connection.abort()
      this.endDrag()
      clearTimeout(this.announcement)
    }

    get rows() {
      return [...this.$listTarget.children]
    }

    // ── Buttons ─────────────────────────────────────────────────────────────────────────────────

    // The row is found again when its turn comes, because a refresh may have replaced it.
    onStep(event) {
      event.preventDefault()
      const button = event.submitter
      if (!button) return
      const { id } = button
      const { direction } = button.dataset
      this.enqueue(() => this.step(id, direction))
    }

    async step(buttonId, direction) {
      const row = document.getElementById(buttonId)?.closest('[data-child-id]')
      if (!row || !this.contains(row)) return
      const up = direction === 'up'
      const neighbour = up ? row.previousElementSibling : row.nextElementSibling
      // Already at that end.
      if (!neighbour) return

      // Saved beside the neighbour it passed, which is what the person saw it pass.
      const anchor = { [up ? 'before' : 'after']: neighbour.dataset.childId }
      await this.place(row, up ? neighbour : neighbour.nextElementSibling, anchor, buttonId)
    }

    // One write after another, however they were made, so the last one made is the last one saved.
    // Sync is held off until the queue is empty: a refresh between two of them would show an order
    // the next is about to change, and that one would take its neighbour from it.
    enqueue(write) {
      this.barrier ??= beginWrite()
      this.waiting = (this.waiting ?? 0) + 1
      const run = async () => {
        try {
          await write()
        } finally {
          this.waiting -= 1
          if (this.waiting === 0) {
            this.barrier.done()
            this.barrier = null
          }
        }
      }
      // The first runs at once, so a dropped row lands where it was let go.
      // One that throws must not stop those after it.
      const turn = this.waiting === 1 ? run() : this.queue.then(run)
      this.queue = turn.catch((error) => console.error(error))
    }

    // ── Dragging ────────────────────────────────────────────────────────────────────────────────

    onGrab(event, handle) {
      if (event.button !== 0 || this.drag || this.waiting) return
      event.preventDefault()

      const row = handle.closest('[data-child-id]')
      const listeners = new AbortController()
      // Held for the whole drag, so a refresh cannot replace the row under the pointer.
      this.drag = {
        row, listeners, pointerId: event.pointerId, y: event.clientY,
        startY: event.clientY + scrollY, write: beginWrite(),
        // Fixed now, because a row dragged past the end makes the page longer.
        maxScroll: document.documentElement.scrollHeight - innerHeight
      }
      handle.setPointerCapture?.(event.pointerId)
      row.dataset.dragging = 'true'

      const { signal } = listeners
      const mine = (listener) => (e) => e.pointerId === this.drag?.pointerId && listener(e)
      document.addEventListener('pointermove', mine((e) => this.follow(e.clientY)), { signal })
      document.addEventListener('pointerup', mine(() => this.drop()), { signal })
      document.addEventListener('pointercancel', mine(() => this.endDrag()), { signal })
      document.addEventListener('keydown', (e) => {
        if (e.key !== 'Escape') return
        e.preventDefault()
        this.endDrag()
        this.announce(this.dataset.cancelled)
      }, { signal })
      this.scrollWhileAtEdge()
    }

    follow(y) {
      const { row, startY } = this.drag
      this.drag.y = y
      row.style.translate = `0 ${y + scrollY - startY}px`
      this.clearMarker()
      const before = this.destination()
      if (before === row.nextElementSibling) return
      if (before) before.dataset.insert = 'before'
      else this.$listTarget.lastElementChild.dataset.insert = 'after'
    }

    // The row it would go before, or null for the end. The dragged row's own slot counts as the
    // place it already is.
    destination() {
      const { row, y } = this.drag
      return this.rows.find((other) => {
        if (other === row) return false
        const { top, height } = other.getBoundingClientRect()
        return y < top + height / 2
      }) ?? null
    }

    // A long list runs off the screen, and a captured pointer cannot scroll it.
    scrollWhileAtEdge() {
      const step = () => {
        if (!this.drag) return
        const { y, maxScroll } = this.drag
        const past = y < SCROLL_EDGE ? y - SCROLL_EDGE : Math.max(0, y - innerHeight + SCROLL_EDGE)
        const top = Math.min(maxScroll, Math.max(0, scrollY + past / 4))
        if (past && top !== scrollY) {
          scrollTo(0, top)
          this.follow(y)
        }
        requestAnimationFrame(step)
      }
      requestAnimationFrame(step)
    }

    drop() {
      const { row } = this.drag
      const before = this.destination()
      const last = this.rows.filter((other) => other !== row).at(-1)
      const anchor = before ? { before: before.dataset.childId } : { after: last.dataset.childId }
      // Its barrier is taken before the drag's is let go, so no refresh lands in between.
      if (before !== row.nextElementSibling) this.enqueue(() => this.place(row, before, anchor))
      this.endDrag()
    }

    endDrag() {
      if (!this.drag) return
      const { row, listeners, write } = this.drag
      this.drag = null
      listeners.abort()
      delete row.dataset.dragging
      row.style.translate = ''
      this.clearMarker()
      write.done()
    }

    clearMarker() {
      this.$$('[data-insert]').forEach((row) => delete row.dataset.insert)
    }

    // ── Saving ──────────────────────────────────────────────────────────────────────────────────

    async place(row, before, anchor, focusId) {
      const nextId = row.nextElementSibling?.id
      let saved = { ok: false, reason: this.dataset.failed }
      try {
        this.move(row, before, focusId)
        saved = await this.save(row, anchor)
      } catch {
        // Offline, or it took too long. Said below, like any other failure.
      }

      // Found again by id, and only in this list: the barrier is bounded, so after a long wait a
      // refresh may have replaced these rows, or the whole list.
      const current = this.rows.find(({ id }) => id === row.id)
      if (saved.ok) {
        if (current) this.markLanded(current)
        this.announce(this.dataset.moved
          .replace('{position}', this.rows.indexOf(current) + 1)
          .replace('{total}', this.rows.length)
          .replace('{title}', () => row.dataset.title))
        return
      }

      if (current && this.isConnected) {
        this.move(current, this.rows.find(({ id }) => id === nextId) ?? null, focusId)
      }
      showReason(saved.reason)
      // A lost response can still follow a saved write, so read the order again either way.
      this.dispatchEvent(new CustomEvent('sync:refresh', { bubbles: true }))
    }

    // `insertBefore` drops the focus, which `moveBefore` keeps, so it is put back. Not if the
    // person has moved on from the button while the write was waiting.
    move(row, before, focusId) {
      const focused = focusId && document.activeElement?.id === focusId
      const list = this.$listTarget
      if (list.moveBefore) list.moveBefore(row, before)
      else list.insertBefore(row, before)

      const rows = this.rows
      rows.forEach((each, index) => {
        this.setEnd(each, 'up', index === 0)
        this.setEnd(each, 'down', index === rows.length - 1)
      })
      if (!focused) return
      row.scrollIntoView({ block: 'nearest' })
      document.getElementById(focusId)?.focus({ preventScroll: true })
    }

    setEnd(row, direction, atEnd) {
      const button = row.querySelector(`[data-direction="${direction}"]`)
      if (atEnd) button?.setAttribute('aria-disabled', 'true')
      else button?.removeAttribute('aria-disabled')
    }

    async save(row, { before, after }) {
      const body = new URLSearchParams(
        before ? { before_card_id: before } : { after_card_id: after }
      )
      const url = row.querySelector('[data-direction]').getAttribute('formaction')
      const response = await syncFetch(url, {
        method: 'PATCH',
        body: body.toString(),
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        signal: AbortSignal.timeout(SAVE_TIMEOUT_MS)
      })
      if (response.ok) return { ok: true }

      return { ok: false, reason: await refusalReason(response) ?? this.dataset.failed }
    }

    // morph.js keeps the attribute through the refresh this move causes.
    // Removed and set again with a reflow between, which restarts it for a second move.
    markLanded(row) {
      delete row.dataset.landed
      void row.offsetWidth
      row.dataset.landed = 'true'
      const clear = () => delete row.dataset.landed
      row.addEventListener('animationend', clear, { once: true })
      row.addEventListener('animationcancel', clear, { once: true })
    }

    // Emptied first, so moving the same card again is announced again.
    announce(message) {
      clearTimeout(this.announcement)
      this.$statusTarget.textContent = ''
      this.announcement = setTimeout(() => {
        this.$statusTarget.textContent = message
      }, ANNOUNCE_DELAY_MS)
    }
  }
)
