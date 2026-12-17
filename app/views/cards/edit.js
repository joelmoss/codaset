// Browsers with native dialog support but no invoker commands.
if (!('commandForElement' in HTMLButtonElement.prototype)) {
  document.querySelector('[commandfor="delete-card"]')?.addEventListener('click', () => {
    document.getElementById('delete-card').showModal()
  })
}

// The delete confirmation's <sync-stream> lives in the dialog, so when the card is deleted or
// access is lost its own banner only shows to someone who opens it. Say so on the page, and take
// away the delete buttons, whose form now points at a card that is not there.
document.addEventListener('sync-stream:status', (event) => {
  if (event.detail?.status !== 'gone') return
  if (!event.target.closest?.('#delete-card')) return

  const notice = document.getElementById('card-gone')
  if (notice) {
    notice.hidden = false
    // Written on reveal: a live region announces a change to its content, not its appearance.
    notice.textContent = notice.dataset.message
  }

  const remove = document.querySelector('[form="confirm-delete"]')
  const lostFocus = remove && document.activeElement === remove
  document.querySelector('[commandfor="delete-card"]')?.setAttribute('hidden', '')
  remove?.setAttribute('hidden', '')
  if (lostFocus) document.querySelector('#delete-card form[method="dialog"] button')?.focus()
})
