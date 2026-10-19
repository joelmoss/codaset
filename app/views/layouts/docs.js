// The Workroom docs' behaviour: search (⌘K or /), the light/dark choice, the sidebar on small
// screens and copy buttons.
import { buildIndex, search } from './docs_search.js'

const root = document.documentElement

// --- Search ---

const dialog = document.querySelector('[data-docs-search]')
const input = dialog?.querySelector('[data-docs-search-input]')
const list = dialog?.querySelector('[data-docs-search-results]')
let indexPromise
let results = []
let selected = 0

const loadIndex = () => {
  indexPromise ||= fetch('/workroom/docs/search.json')
    .then((response) => response.json())
    .then(buildIndex)
    .catch((error) => {
      indexPromise = null
      throw error
    })
  return indexPromise
}

const openSearch = () => {
  if (!dialog || dialog.open) return
  loadIndex()
  dialog.showModal()
  input.select()
}

const render = () => {
  list.replaceChildren(...results.map((result, i) => {
    const item = document.createElement('li')
    item.role = 'option'
    item.id = `docs-search-result-${i}`
    item.ariaSelected = String(i === selected)
    const link = document.createElement('a')
    link.href = result.url
    const title = document.createElement('strong')
    title.textContent = result.heading ? `${result.page} › ${result.heading}` : result.page
    const excerpt = document.createElement('span')
    excerpt.textContent = result.excerpt
    link.append(title, excerpt)
    item.append(link)
    return item
  }))
  if (input.value.trim() && !results.length) {
    const empty = document.createElement('li')
    empty.className = 'search-empty'
    empty.textContent = `Nothing matches “${input.value.trim()}”.`
    list.append(empty)
  }
  input.setAttribute('aria-activedescendant', results.length ? `docs-search-result-${selected}` : '')
}

if (dialog) {
  input.addEventListener('input', async () => {
    const query = input.value
    const index = await loadIndex()
    if (query !== input.value) return // a later keystroke owns the list
    results = search(index, query)
    selected = 0
    render()
  })

  input.addEventListener('keydown', (event) => {
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault()
      if (!results.length) return
      selected = (selected + (event.key === 'ArrowDown' ? 1 : -1) + results.length) % results.length
      render()
      list.children[selected]?.scrollIntoView({ block: 'nearest' })
    } else if (event.key === 'Enter' && results[selected]) {
      event.preventDefault()
      dialog.close()
      window.location.href = results[selected].url
    }
  })

  // A click on the backdrop (the dialog element itself, outside its content) closes it, and so does
  // following a result: one on this page only changes the hash, which would leave the dialog open.
  dialog.addEventListener('click', (event) => {
    if (event.target === dialog || event.target.closest('a')) dialog.close()
  })
}

document.querySelectorAll('[data-docs-search-open]').forEach((button) => {
  button.addEventListener('click', openSearch)
})

document.addEventListener('keydown', (event) => {
  const typing = event.target.closest?.('input, textarea, select, [contenteditable]')
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
    event.preventDefault()
    openSearch()
  } else if (event.key === '/' && !typing && !event.metaKey && !event.ctrlKey && !event.altKey) {
    event.preventDefault()
    openSearch()
  }
})

// --- Light, dark or auto ---

// One button cycles Auto → Light → Dark; CSS shows the icon for the current one.
const THEMES = { '': 'Auto', light: 'Light', dark: 'Dark' }
const themeButton = document.querySelector('[data-docs-theme]')
if (themeButton) {
  const label = () => {
    const name = `Theme: ${THEMES[root.dataset.theme || '']}`
    themeButton.setAttribute('aria-label', name)
    themeButton.title = name
  }
  label()
  themeButton.addEventListener('click', () => {
    const order = Object.keys(THEMES)
    const theme = order[(order.indexOf(root.dataset.theme || '') + 1) % order.length]
    if (theme) root.dataset.theme = theme
    else delete root.dataset.theme
    label()
    try {
      if (theme) localStorage.setItem('docs-theme', theme)
      else localStorage.removeItem('docs-theme')
    } catch {
      // Storage refused (a private window): the choice lasts for this page only.
    }
  })
}

// --- The sidebar on small screens ---

const sidebarToggle = document.querySelector('[data-docs-sidebar-toggle]')
sidebarToggle?.addEventListener('click', () => {
  const open = sidebarToggle.getAttribute('aria-expanded') !== 'true'
  sidebarToggle.setAttribute('aria-expanded', String(open))
  root.toggleAttribute('data-docs-sidebar-open', open)
})

// Keep the sidebar's scroll across page loads. When that would hide the current page (a fresh
// visit, or arriving from Previous/Next or search), centre it instead.
const sidebar = document.getElementById('docs-sidebar')
if (sidebar) {
  try { sidebar.scrollTop = Number(sessionStorage.getItem('docs-sidebar-scroll')) } catch {}
  const current = sidebar.querySelector('[aria-current="page"]')?.getBoundingClientRect()
  const box = sidebar.getBoundingClientRect()
  if (current && (current.top < box.top || current.bottom > box.bottom)) {
    sidebar.scrollTop += current.top - box.top - sidebar.clientHeight / 2
  }

  window.addEventListener('pagehide', () => {
    try { sessionStorage.setItem('docs-sidebar-scroll', String(sidebar.scrollTop)) } catch {}
  })
}

// Remember which sidebar groups are collapsed; the layout's inline script closes them on the next
// page, except the one holding that page.
document.querySelectorAll('#docs-sidebar details').forEach((group) => {
  group.addEventListener('toggle', () => {
    const collapsed = [...document.querySelectorAll('#docs-sidebar details')]
      .filter((d) => !d.open).map((d) => d.dataset.docsNavGroup)
    try { localStorage.setItem('docs-nav-collapsed', JSON.stringify(collapsed)) } catch {}
  })
})

// --- On this page: mark the section being read ---

// The current section is the last heading scrolled past the header: the first one above that, and
// the last one at the bottom of the page, whose short final sections never reach the top.
const tocLinks = [...document.querySelectorAll('.docs-toc a')]
const headings = tocLinks.map((link) => document.getElementById(decodeURIComponent(link.hash.slice(1))))
if (tocLinks.length && !headings.includes(null)) {
  const markCurrent = () => {
    const line = parseFloat(getComputedStyle(root).scrollPaddingTop) + 1
    const atBottom = window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 2
    let index = atBottom ? headings.length - 1 : 0
    if (!atBottom) headings.forEach((heading, i) => { if (heading.getBoundingClientRect().top <= line) index = i })
    tocLinks.forEach((link, i) => {
      if (i === index) link.setAttribute('aria-current', 'true')
      else link.removeAttribute('aria-current')
    })
  }
  let queued = false
  const queue = () => {
    if (queued) return
    queued = true
    requestAnimationFrame(() => { queued = false; markCurrent() })
  }
  window.addEventListener('scroll', queue, { passive: true })
  window.addEventListener('resize', queue)
  markCurrent()
}

// --- Copy buttons ---

const copied = (button, label) => {
  button.textContent = 'Copied'
  setTimeout(() => { button.textContent = label }, 1500)
}

document.querySelectorAll('[data-docs-copy-page]').forEach((button) => {
  button.addEventListener('click', async () => {
    const response = await fetch(button.dataset.docsCopyPage)
    await navigator.clipboard.writeText(await response.text())
    copied(button, 'Copy page')
  })
})

document.querySelectorAll('.prose pre').forEach((pre) => {
  const button = document.createElement('button')
  button.type = 'button'
  button.className = 'copy-code'
  button.textContent = 'Copy'
  button.addEventListener('click', async () => {
    await navigator.clipboard.writeText(pre.querySelector('code')?.textContent ?? pre.textContent)
    copied(button, 'Copy')
  })
  pre.append(button)
})
