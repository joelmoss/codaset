// Older browsers have native dialogs but no declarative invoker commands.
if (!('commandForElement' in HTMLButtonElement.prototype)) {
  for (const trigger of document.querySelectorAll('[data-grant] [command="show-modal"]')) {
    trigger.addEventListener('click', () => {
      document.getElementById(trigger.getAttribute('commandfor')).showModal()
    })
  }
}
