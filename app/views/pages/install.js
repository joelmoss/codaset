// Copy link: copies this page's URL and says so for two seconds. Where the clipboard is not
// available, the URL appears in a selectable field instead.
const button = document.querySelector('[data-copy-link]')

if (button) {
  const status = document.querySelector('.copied')
  const fallback = document.querySelector('.copy-fallback')

  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(window.location.href)
      button.textContent = 'Link copied'
      status.textContent = 'Link copied'
      setTimeout(() => {
        button.textContent = 'Copy link'
        status.textContent = ''
      }, 2000)
    } catch {
      fallback.hidden = false
      fallback.select()
      status.textContent = 'Copy it from here'
    }
  })
}
