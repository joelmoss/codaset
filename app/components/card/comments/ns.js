// A card's comments (Components::Card::Comments). The forms post and the page comes back without
// this; it only smooths them:
//
// - ⌘ Enter, or Ctrl Enter, sends the form being typed in. Enter alone is a new line, which a
//   comment in markdown needs, so no IME check is needed: the modifier is never an IME's confirm.
// - Opening Edit puts the caret at the end of the text; Cancel or Escape puts the text back and
//   closes it, returning focus to Edit.
// - A sent form's buttons stand down until the page comes back, so a second click posts nothing
//   twice. A page the browser brings back from its back/forward cache has them standing down
//   still, so they are stood up again then.
// - Escape while an IME is composing is the IME's, to cancel the conversion, never the edit's.
//
// Listeners sit on the element rather than its children, so a comment that arrives in a morph is
// covered without binding anything.
const IS_MAC = /mac|iphone|ipad/i.test(navigator.userAgentData?.platform ?? navigator.platform)

class CardComments extends HTMLElement {
  connectedCallback() {
    this.addEventListener('keydown', this.onKeydown)
    this.addEventListener('submit', this.onSubmit)
    this.addEventListener('reset', this.onReset)
    // `toggle` does not bubble, so it is caught on the way down.
    this.addEventListener('toggle', this.onToggle, true)
    window.addEventListener('pageshow', this.onPageshow)

    if (!IS_MAC) {
      for (const hint of this.querySelectorAll('[data-other]')) hint.textContent = hint.dataset.other
    }
  }

  disconnectedCallback() {
    this.removeEventListener('keydown', this.onKeydown)
    this.removeEventListener('submit', this.onSubmit)
    this.removeEventListener('reset', this.onReset)
    this.removeEventListener('toggle', this.onToggle, true)
    window.removeEventListener('pageshow', this.onPageshow)
  }

  onKeydown = event => {
    const field = event.target.closest?.('[data-comment-field]')
    if (!field) return

    if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) {
      event.preventDefault()
      field.form.requestSubmit()
    } else if (event.key === 'Escape' && field.closest('details[open]')) {
      // keyCode 229 too: Safari has ended the composition by the time the key reaches here.
      if (event.isComposing || event.keyCode === 229) return

      event.preventDefault()
      field.form.reset()
    }
  }

  // Validation has passed by the time `submit` fires, so the page is on its way.
  onSubmit = event => {
    const form = event.target
    if (form.dataset.sending) {
      event.preventDefault()
      return
    }

    form.dataset.sending = 'true'
    // The delete form is hidden, and its button lives in the edit form beside it: `form` names
    // the delete form, so the edit form is found by where the button sits.
    const owner = event.submitter?.closest('form') ?? form
    owner.dataset.sending = 'true'
  }

  onPageshow = event => {
    if (!event.persisted) return

    for (const form of this.querySelectorAll('form[data-sending]')) delete form.dataset.sending
  }

  onReset = event => {
    const details = event.target.closest('details')
    if (!details) return

    details.open = false
    details.querySelector('summary')?.focus()
  }

  onToggle = event => {
    const details = event.target
    if (!(details instanceof HTMLDetailsElement) || !details.open) return

    const field = details.querySelector('[data-comment-field]')
    if (!field) return

    field.focus()
    field.setSelectionRange(field.value.length, field.value.length)
  }
}

!customElements.get('card-comments') && customElements.define('card-comments', CardComments)
