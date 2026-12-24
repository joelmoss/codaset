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

// The page to open when a write needs a person to confirm it first, or null.
export const confirmPage = (response) => response.headers?.get('x-confirm-page') ?? null

// Opens it, with the way back to this page. An object so that a test can stand in for `open`.
export const confirming = {
  open(page) {
    const url = new URL(page, location.href)
    url.searchParams.set('return_to', location.pathname + location.search)
    location.assign(url)
  }
}
