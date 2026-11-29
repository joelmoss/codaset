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
