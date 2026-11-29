import { describe, test, expect, beforeEach, afterEach, mock } from 'bun:test'
import '/app/views/workflows/show.js'

// The page renders its fallback messages from the locale file into these data attributes; the
// values here are stand-ins, so the assertions prove the script reads them rather than its own.
const render = () => {
  document.body.innerHTML = `
    <workflow-editor data-failed="Failed (locale)." data-offline="Offline (locale).">
      <p data-notice hidden></p>
      <form data-edit="rename_status" action="/workflows/1/edits" method="post">
        <input name="name" value="Parked">
      </form>
    </workflow-editor>
  `
  return document.querySelector('workflow-editor')
}

const submit = editor => {
  editor.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true, bubbles: true }))
}

const flushPromises = () => new Promise(resolve => setTimeout(resolve, 0))
const notice = editor => editor.querySelector('[data-notice]')

describe('workflow-editor', () => {
  const originalFetch = globalThis.fetch

  beforeEach(() => {
    document.body.innerHTML = ''
  })

  afterEach(() => {
    globalThis.fetch = originalFetch
  })

  test('shows the refusal the server sent', async () => {
    globalThis.fetch = mock(async () => ({
      ok: false,
      json: async () => ({ ok: false, message: 'That name is taken.' })
    }))
    const editor = render()

    submit(editor)
    await flushPromises()

    expect(notice(editor).textContent).toBe('That name is taken.')
    expect(notice(editor).dataset.kind).toBe('error')
    expect(notice(editor).hidden).toBe(false)
  })

  test('falls back to its failure message when the response carries none', async () => {
    globalThis.fetch = mock(async () => ({
      ok: false,
      json: async () => { throw new SyntaxError('not JSON') }
    }))
    const editor = render()

    submit(editor)
    await flushPromises()

    expect(notice(editor).textContent).toBe('Failed (locale).')
    expect(notice(editor).dataset.kind).toBe('error')
  })

  test('shows its offline message when the request never arrives', async () => {
    globalThis.fetch = mock(async () => { throw new TypeError('Failed to fetch') })
    const editor = render()

    submit(editor)
    await flushPromises()

    expect(notice(editor).textContent).toBe('Offline (locale).')
    expect(notice(editor).dataset.kind).toBe('error')
  })
})
