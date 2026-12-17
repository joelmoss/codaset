// The relocation page's project and workflow pickers redraw the page on change, so the statuses
// offered and the one preselected are always the server's answer. A new project drops the
// workflow it no longer offers. Without this script the "Show statuses" button does the same.
document.addEventListener('change', (event) => {
  const form = event.target.closest('form[data-relocation-choice]')
  if (!form) return

  if (event.target.name === 'project_id') {
    form.querySelector('[name="workflow_id"]')?.setAttribute('disabled', '')
  }
  form.requestSubmit()
})

// The move itself. Moving the card to the place it already is changes nothing, and
// Card::Relocate refuses it, so the page renders "Move card" aria-disabled with the reason. Picking
// another status lifts that; picking the card's own status again in its own project restores it.
document.addEventListener('change', (event) => {
  if (event.target.name !== 'status_id') return
  const form = event.target.closest('form[data-relocation-preview]')
  if (!form) return

  const unchanged = form.dataset.sameProject === 'true' &&
    event.target.value === form.dataset.currentStatus
  const button = form.querySelector('button[type="submit"]')
  const hint = document.getElementById('relocation-unchanged')

  // The line saying where the card lands. A new project or workflow redraws the page, so only the
  // status needs following here. Written only when it differs, so the polite live region speaks
  // once per real change rather than on every change event.
  const to = form.querySelector('[data-relocation-to]')
  const option = event.target.selectedOptions?.[0]
  if (to && option && to.textContent !== option.dataset.label) {
    to.textContent = option.dataset.label
    to.dataset.colour = option.dataset.colour
  }

  if (hint) hint.hidden = !unchanged
  if (unchanged) {
    button?.setAttribute('aria-disabled', 'true')
    button?.setAttribute('aria-describedby', 'relocation-unchanged')
  } else {
    button?.removeAttribute('aria-disabled')
    button?.removeAttribute('aria-describedby')
  }
})

document.addEventListener('submit', (event) => {
  const form = event.target.closest?.('form[data-relocation-preview]')
  if (form?.querySelector('button[type="submit"][aria-disabled="true"]')) event.preventDefault()
})
