import WebComponent from '@rubygems/proscenium-ui/lib/proscenium/ui/web_component'
import { beginWrite, syncFetch } from '/app/components/sync/runtime/writes.js'
import { showReason } from '/app/components/sync/runtime/reason.js'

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

    // One after another, so quick presses each count. The row is found again when its turn comes,
    // because a refresh may have replaced it.
    onStep(event) {
      event.preventDefault()
      const button = event.submitter
      if (!button) return
      const { id } = button
      const { direction } = button.dataset
      this.steps = (this.steps ?? Promise.resolve()).then(() => this.step(id, direction))
    }

    async step(buttonId, direction) {
      const row = document.getElementById(buttonId)?.closest('[data-child-id]')
      if (!row || !this.contains(row)) return
      const before = direction === 'up'
        ? row.previousElementSibling
        : row.nextElementSibling?.nextElementSibling ?? null
      // Already at that end.
      if (direction === 'up' ? !before : !row.nextElementSibling) return

      await this.place(row, before, buttonId)
    }

    // ── Dragging ────────────────────────────────────────────────────────────────────────────────

    onGrab(event, handle) {
      if (event.button !== 0 || this.drag || this.saving) return
      event.preventDefault()

      const row = handle.closest('[data-child-id]')
      const listeners = new AbortController()
      // Held for the whole drag, so a refresh cannot replace the row under the pointer.
      this.drag = {
        row, listeners, pointerId: event.pointerId, y: event.clientY,
        startY: event.clientY + scrollY, write: beginWrite()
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
        const { y } = this.drag
        const past = y < SCROLL_EDGE ? y - SCROLL_EDGE : Math.max(0, y - innerHeight + SCROLL_EDGE)
        if (past) {
          scrollBy(0, past / 4)
          this.follow(y)
        }
        requestAnimationFrame(step)
      }
      requestAnimationFrame(step)
    }

    drop() {
      const { row } = this.drag
      const before = this.destination()
      const moved = before !== row.nextElementSibling
      // Take the next barrier before letting go of this one, so no refresh lands in between.
      const placed = moved ? this.place(row, before) : null
      this.endDrag()
      return placed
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

    async place(row, before, focusId) {
      const nextId = row.nextElementSibling?.id
      const write = beginWrite()
      this.saving = true
      let saved = { ok: false, reason: this.dataset.failed }
      try {
        this.move(row, before, focusId)
        saved = await this.save(row)
      } catch {
        // Offline, or it took too long. Said below, like any other failure.
      } finally {
        // Found again by id: the barrier is bounded, so after a long wait a refresh may have put
        // new rows in place of these.
        const current = document.getElementById(row.id)
        if (!saved.ok && current) {
          this.move(current, nextId ? document.getElementById(nextId) : null, focusId)
        }
        this.saving = false
        write.done()
      }

      if (saved.ok) {
        this.markLanded(row)
        const position = this.rows.findIndex(({ id }) => id === row.id) + 1
        this.announce(this.dataset.moved
          .replace('{position}', position)
          .replace('{total}', this.rows.length)
          .replace('{title}', () => row.dataset.title))
      } else {
        showReason(saved.reason)
        // A lost response can still follow a saved write, so read the order again either way.
        this.dispatchEvent(new CustomEvent('sync:refresh', { bubbles: true }))
      }
    }

    // `moveBefore` keeps the focus and `insertBefore` does not, so the focus is put back.
    move(row, before, focusId) {
      const list = this.$listTarget
      if (list.moveBefore) list.moveBefore(row, before)
      else list.insertBefore(row, before)

      const rows = this.rows
      rows.forEach((each, index) => {
        this.setEnd(each, 'up', index === 0)
        this.setEnd(each, 'down', index === rows.length - 1)
      })
      if (!focusId) return
      row.scrollIntoView({ block: 'nearest' })
      document.getElementById(focusId)?.focus({ preventScroll: true })
    }

    setEnd(row, direction, atEnd) {
      const button = row.querySelector(`[data-direction="${direction}"]`)
      if (atEnd) button?.setAttribute('aria-disabled', 'true')
      else button?.removeAttribute('aria-disabled')
    }

    async save(row) {
      const body = new URLSearchParams()
      const after = row.previousElementSibling
      if (after) body.set('after_card_id', after.dataset.childId)
      else body.set('before_card_id', row.nextElementSibling.dataset.childId)

      const url = row.querySelector('[data-direction]').getAttribute('formaction')
      const response = await syncFetch(url, {
        method: 'PATCH',
        body: body.toString(),
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        signal: AbortSignal.timeout(SAVE_TIMEOUT_MS)
      })
      if (response.ok) return { ok: true }

      const refused = response.status === 422
      return { ok: false, reason: refused ? await response.text() : this.dataset.failed }
    }

    // morph.js keeps the attribute through the refresh this move causes.
    markLanded(row) {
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
