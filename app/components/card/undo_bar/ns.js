// The Undo offered for a few seconds after a move, close or reopen. The countdown is the timer's
// CSS animation, which pauses while the pointer or focus is on the bar, so reading it or tabbing
// to its button never loses it; when the animation ends, the bar leaves. Once its Undo is sent it
// stays until the page it posts to replaces it.
const LEAVE_FALLBACK_MS = 400

class CardUndo extends HTMLElement {
  // On the element rather than its children, which the parser has not added yet when it connects.
  // Both events bubble.
  connectedCallback() {
    this.addEventListener('animationend', event => {
      if (event.target.dataset.target === 'timer') this.leave()
    })
    this.addEventListener('submit', () => this.send())
  }

  send() {
    this.sent = true
    this.dataset.sending = 'true'
    for (const button of this.querySelectorAll('button')) button.disabled = true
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
