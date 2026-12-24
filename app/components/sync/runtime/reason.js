// Says why a write the page made was refused, through the app's own toast. <pui-flash> shows an
// alert whenever its attribute is set, so it is cleared first to show one reason twice in a row.
export function showReason(reason) {
  const flash = document.querySelector('pui-flash')
  if (!flash || !reason) return
  flash.removeAttribute('data-flash-alert')
  flash.dataset.flashAlert = reason
}

// The sentence a command was refused with, or null. Commands answer 422 with plain text; a stale
// session is a 422 too, but its body is an error page nobody should be shown.
export async function refusalReason(response) {
  if (response.status !== 422) return null
  const type = response.headers?.get('content-type') ?? 'text/plain'
  return type.startsWith('text/plain') ? response.text() : null
}
