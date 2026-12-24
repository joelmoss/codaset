// Says why a write the page made was refused, through the app's own toast. <pui-flash> shows an
// alert whenever its attribute is set, so it is cleared first to show one reason twice in a row.
export function showReason(reason) {
  const flash = document.querySelector('pui-flash')
  if (!flash || !reason) return
  flash.removeAttribute('data-flash-alert')
  flash.dataset.flashAlert = reason
}
