// While the code is checked, the button says so and cannot be pressed twice.
for (const form of document.querySelectorAll('form')) {
  form.addEventListener('submit', () => {
    const button = form.querySelector('[data-submitting]')
    if (!button) return
    button.value = button.dataset.submitting
    button.disabled = true
  })
}
