const root = document.documentElement
const themePicker = document.querySelector('[data-theme-picker]')

if (themePicker) {
  themePicker.value = root.dataset.theme || ''
  themePicker.addEventListener('change', (event) => {
    const value = event.target.value
    if (value) root.dataset.theme = value
    else delete root.dataset.theme
  })
}

document.addEventListener('click', (event) => {
  const trigger = event.target.closest('[data-action]')
  if (!trigger) return

  const action = trigger.dataset.action

  if (action === 'noop') {
    event.preventDefault()
    return
  }

  if (action === 'open-modal' || action === 'close-modal') {
    const target = document.getElementById(trigger.dataset.target)
    if (!target) return
    if (action === 'open-modal') target.showModal()
    else target.close()
  }
})

document.addEventListener('submit', (event) => {
  if (event.target.matches('[data-action="noop"]')) event.preventDefault()
})
