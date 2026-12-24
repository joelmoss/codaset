import { confirmPage, openConfirmPage, refusalReason } from '/app/components/sync/runtime/reason.js'
import { syncFetch } from '/app/components/sync/runtime/writes.js'

// The Undo offered for a few seconds after a move, relocation, close, reopen or change of
// parent. The countdown is the timer's CSS animation, which pauses while the pointer or focus is on
// the bar, so reading it or tabbing to its button never loses it; when the animation ends, the bar
// leaves.
//
// On the card page its form posts and the page it redirects to replaces the bar, so once its Undo
// is sent it stays until then. On a board (`data-remote`) there is no page to go to: the Undo is a
// sync write, like the drop it takes back, and every open board refetches the card back into
// place off the signal. The bar then leaves, with "Undone." or the server's reason as a toast; an
// Undo that never reached the server stays to be tried again.
const LEAVE_FALLBACK_MS = 400

class CardUndo extends HTMLElement {
  // On the element rather than its children, which the parser has not added yet when it connects.
  // Both events bubble.
  connectedCallback() {
    this.addEventListener('animationend', event => {
      if (event.target.dataset.target === 'timer') this.leave()
    })
    this.addEventListener('submit', event => {
      if (this.hasAttribute('data-remote')) {
        event.preventDefault()
        this.sendRemote(event.target)
      } else this.send()
    })
  }

  send() {
    this.sent = true
    this.dataset.sending = 'true'
    for (const button of this.querySelectorAll('button')) button.disabled = true
  }

  async sendRemote(form) {
    if (this.sent) return
    this.send()

    let response
    try {
      response = await syncFetch(form.getAttribute('action'), {
        method: 'PATCH',
        body: new URLSearchParams(new FormData(form)).toString(),
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' }
      })
    } catch {
      this.retry()
      return
    }

    if (response.ok) this.toast('flashNotice', this.dataset.undone)
    else if (confirmPage(response)) return openConfirmPage(confirmPage(response))
    else {
      const reason = await refusalReason(response)
      if (reason === null) return this.retry()

      this.toast('flashAlert', reason)
    }

    this.sent = false
    this.leave()
  }

  retry() {
    this.sent = false
    delete this.dataset.sending
    for (const button of this.querySelectorAll('button')) button.disabled = false
  }

  // Through the app's own toast, as the board shows a refused drop: <pui-flash> shows a message
  // whenever its attribute is set, so it is cleared first to show the same one twice in a row.
  toast(key, message) {
    const flash = document.querySelector('pui-flash')
    if (!flash || !message) return

    const attribute = key === 'flashNotice' ? 'data-flash-notice' : 'data-flash-alert'
    flash.removeAttribute(attribute)
    flash.dataset[key] = message
  }

  leave() {
    if (this.sent || this.dataset.leaving) return

    this.dataset.leaving = 'true'
    // Gone when its exit transition ends, or shortly after when there is none to wait for.
    const remove = () => this.remove()
    this.addEventListener('transitionend', remove, { once: true })
    setTimeout(remove, LEAVE_FALLBACK_MS)
  }
}

!customElements.get('card-undo') && customElements.define('card-undo', CardUndo)
