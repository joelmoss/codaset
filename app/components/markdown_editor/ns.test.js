import { beforeEach, describe, expect, mock, test } from 'bun:test'
import '/app/components/markdown_editor/ns.js'

// The parts of Components::MarkdownEditor the script works on.
const render = ({ lazy = false, value = 'Before', required = false } = {}) => {
  const page = document.createElement('template')
  page.innerHTML = `
    <form>
      <label for="body">Say something</label>
      <markdown-editor ${lazy ? 'data-lazy="true"' : ''} data-field-name="card[description]">
        <div role="toolbar" data-target="toolbar">
          <button type="button" data-command="bold" data-key="B" aria-label="Bold" tabindex="0"></button>
          <button type="button" data-command="link" data-key="K" aria-label="Link" tabindex="-1"></button>
        </div>
        <div data-target="link" hidden>
          <input data-target="address">
          <button type="button" data-target="apply"></button>
          <button type="button" data-target="remove"></button>
        </div>
        <div data-target="text" hidden></div>
        <textarea id="body" name="card[description]" data-target="field" ${required ? 'required' : ''}>${value}</textarea>
        <p data-target="error" hidden></p>
      </markdown-editor>
    </form>
  `
  document.body.replaceChildren(page.content)
  return document.querySelector('markdown-editor')
}

const field = () => document.getElementById('body')
const text = () => document.querySelector('[contenteditable=true]')
const until = async check => {
  for (let i = 0; i < 200 && !check(); i++) await Bun.sleep(5)
  expect(check()).toBeTruthy()
}
const started = () => until(() => field().hidden && text())
const key = (target, init) => {
  const event = new KeyboardEvent('keydown', { bubbles: true, cancelable: true, ...init })
  target.dispatchEvent(event)
  return event
}

describe('markdown-editor', () => {
  beforeEach(() => document.body.replaceChildren())

  test('takes the place of the textarea, named by its label', async () => {
    render({ value: '**Before**' })
    await started()

    expect(text().querySelector('strong').textContent).toBe('Before')
    expect(text().getAttribute('aria-label')).toBe('Say something')
    expect(field().value).toBe('**Before**')
  })

  test('a lazy one leaves the textarea alone until it is focused, then takes the caret over', async () => {
    const element = render({ lazy: true })
    await Bun.sleep(30)
    expect(field().hidden).toBe(false)
    // An untouched field still follows a live update.
    expect(element.hasAttribute('data-sync-preserve')).toBe(false)

    field().focus()
    field().value = 'Typed while it loaded'
    await started()

    expect(text().textContent).toBe('Typed while it loaded')
    expect(element.hasAttribute('data-sync-preserve')).toBe(true)
  })

  test('the caret keeps its place, and focus never leaves the field, as the editor takes over', async () => {
    const element = render({ lazy: true, value: '**Before** after' })
    const left = mock()
    element.addEventListener('focusout', event => {
      if (!element.contains(event.relatedTarget)) left()
    })
    field().focus()
    field().setSelectionRange(11, 16)
    await started()

    expect(getSelection().toString()).toBe('after')
    expect(left).not.toHaveBeenCalled()
  })

  test.each([
    ['codaset.app', 'https://codaset.app'],
    ['codaset.app:8080/a', 'https://codaset.app:8080/a'],
    ['localhost:3000/cards', 'http://localhost:3000/cards'],
    ['ada@codaset.app', 'mailto:ada@codaset.app'],
    ['mailto:ada@codaset.app', 'mailto:ada@codaset.app'],
    ['tel:12345', 'tel:12345'],
    ['/cards', '/cards']
  ])('%s is a link to %s', async (typed, href) => {
    const element = render({ value: '' })
    await started()
    element.querySelector('[data-command=link]').click()
    const address = element.querySelector('[data-target=address]')
    address.value = typed
    // Accepting a conversion in Safari, which is not Apply.
    key(address, { key: 'Enter', keyCode: 229 })
    expect(text().querySelector('a')).toBeNull()

    key(address, { key: 'Enter' })

    expect(text().querySelector('a').getAttribute('href')).toBe(href)
  })

  test('a reset goes back to the textarea as the server gave it', async () => {
    const element = render()
    await started()
    field().value = 'Changed'

    field().form.reset()

    expect([field().hidden, field().value]).toEqual([false, 'Before'])
    expect(text()).toBeNull()
    expect(element.hasAttribute('data-sync-preserve')).toBe(false)
  })

  test('⌘ Enter and Ctrl Enter send the form, before or after it has started', async () => {
    render({ lazy: true })
    const send = field().form.requestSubmit = mock()

    key(field(), { key: 'Enter' })
    expect(send).not.toHaveBeenCalled()
    key(field(), { key: 'Enter', metaKey: true })
    expect(send).toHaveBeenCalledTimes(1)

    field().focus()
    await started()
    key(text(), { key: 'Enter', ctrlKey: true })
    expect(send).toHaveBeenCalledTimes(2)
  })

  test('an empty required field says so, where the browser cannot point at it', async () => {
    const element = render({ value: '', required: true })
    await started()

    const event = new Event('invalid', { cancelable: true })
    field().dispatchEvent(event)

    expect(event.defaultPrevented).toBe(true)
    expect(element.querySelector('[data-target=error]').hidden).toBe(false)
  })

  test('the arrows move along the toolbar, which is one stop for Tab', async () => {
    render()
    await started()
    const [bold, link] = document.querySelectorAll('[data-command]')
    bold.focus()

    key(bold, { key: 'ArrowRight' })
    expect(document.activeElement).toBe(link)
    expect([bold.tabIndex, link.tabIndex]).toEqual([-1, 0])
    key(link, { key: 'ArrowRight' })
    expect(document.activeElement).toBe(bold)
  })

  test('Escape in the link bar closes the bar and nothing around it', async () => {
    const element = render()
    await started()
    const outer = mock()
    document.body.addEventListener('keydown', outer, { once: true })
    element.querySelector('[data-command=link]').click()
    const address = element.querySelector('[data-target=address]')
    expect(element.querySelector('[data-target=link]').hidden).toBe(false)

    key(address, { key: 'Escape' })

    expect(element.querySelector('[data-target=link]').hidden).toBe(true)
    expect(outer).not.toHaveBeenCalled()
    document.body.removeEventListener('keydown', outer)
  })
})
