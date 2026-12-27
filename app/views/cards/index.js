// The filters menu closes on Escape, or when a click or the focus lands outside it, as the
// dashboard's does. Looked up each time: a morph can replace it.
const openMenu = () => document.querySelector('#board-filters[open]')

const closeOutside = ({ target }) => {
  const menu = openMenu()
  if (menu && !menu.contains(target)) menu.open = false
}

document.addEventListener('click', closeOutside)
document.addEventListener('focusin', closeOutside)
document.addEventListener('keydown', event => {
  const menu = openMenu()
  if (event.key !== 'Escape' || event.defaultPrevented || !menu) return
  menu.open = false
  menu.querySelector('summary').focus()
})
