// "Remove…" opens its Mac's dialog as a modal: Escape cancels, focus starts on Cancel (its
// autofocus) and returns to the button when the dialog closes.
for (const opener of document.querySelectorAll('button[data-dialog]')) {
  const dialog = document.getElementById(opener.dataset.dialog)
  if (!dialog) continue

  opener.addEventListener('click', () => dialog.showModal())
  for (const closer of dialog.querySelectorAll('[data-close]')) {
    closer.addEventListener('click', () => dialog.close())
  }
}

// While a repository is checked, the button says so and cannot be pressed twice.
for (const form of document.querySelectorAll('form[data-check]')) {
  form.addEventListener('submit', () => {
    const button = form.querySelector('[data-submitting]')
    if (!button) return
    button.value = button.dataset.submitting
    button.disabled = true
  })
}
