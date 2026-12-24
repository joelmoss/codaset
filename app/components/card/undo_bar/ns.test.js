import { describe, test, expect, beforeEach, mock, spyOn } from 'bun:test'
import { confirming } from '/app/components/sync/runtime/reason.js'
import '/app/components/card/undo_bar/ns.js'

const render = ({ remote = false } = {}) => {
  const data = remote ? 'data-remote data-undone="Undone."' : ''
  document.body.innerHTML = `
    <card-undo role="status" ${data}>
      <p>Moved to Open.</p>
      <form action="/cards/1/undo" method="post">
        <input type="hidden" name="_method" value="patch">
        <input type="hidden" name="undo[action]" value="move">
        <button type="submit">Undo</button>
      </form>
      <span data-target="timer"></span>
    </card-undo>
    <pui-flash></pui-flash>
  `
  return document.querySelector('card-undo')
}

const submit = bar => {
  const event = new Event('submit', { cancelable: true, bubbles: true })
  bar.querySelector('form').dispatchEvent(event)
  return event
}

const flushPromises = () => new Promise(resolve => setTimeout(resolve, 0))
const flash = () => document.querySelector('pui-flash').dataset

describe('card-undo', () => {
  beforeEach(() => {
    document.body.innerHTML = ''
  })

  test('leaves once its countdown runs out', () => {
    const bar = render()

    bar.querySelector('[data-target="timer"]').dispatchEvent(new Event('animationend', { bubbles: true }))

    expect(bar.dataset.leaving).toBe('true')
    bar.dispatchEvent(new Event('transitionend'))
    expect(document.querySelector('card-undo')).toBeNull()
  })

  test('stays while its Undo is being sent', () => {
    const bar = render()
    const form = bar.querySelector('form')
    form.addEventListener('submit', event => event.preventDefault())

    form.dispatchEvent(new Event('submit', { cancelable: true, bubbles: true }))
    bar.querySelector('[data-target="timer"]').dispatchEvent(new Event('animationend', { bubbles: true }))

    expect(bar.dataset.leaving).toBeUndefined()
    expect(bar.querySelector('button').disabled).toBe(true)
  })

  describe('on a board (remote)', () => {
    test('an Undo that needs confirming opens the page that asks', async () => {
      const headers = new Headers({ 'x-confirm-page': '/cards/1/confirmation?perform=undo' })
      globalThis.fetch = mock(async () => ({ ok: false, status: 422, headers, text: async () => '' }))
      const open = spyOn(confirming, 'open').mockImplementation(() => {})

      submit(render({ remote: true }))
      await flushPromises()

      expect(open).toHaveBeenCalledWith('/cards/1/confirmation?perform=undo')
      open.mockRestore()
    })

    test('sends its Undo as a sync write and leaves with the notice, staying on the page', async () => {
      const fetchMock = mock(async () => ({ ok: true, status: 204 }))
      globalThis.fetch = fetchMock
      const bar = render({ remote: true })

      const event = submit(bar)
      await flushPromises()

      expect(event.defaultPrevented).toBe(true)
      const [url, opts] = fetchMock.mock.calls[0]
      expect(url).toEndWith('/cards/1/undo')
      expect(opts.method).toBe('PATCH')
      expect(opts.headers['X-Sync-Request']).toBe('1')
      expect(opts.body).toBe('_method=patch&undo%5Baction%5D=move')
      expect(flash().flashNotice).toBe('Undone.')
      expect(bar.dataset.leaving).toBe('true')
    })

    test('an Undo the server refuses shows its reason, and the bar leaves', async () => {
      globalThis.fetch = mock(async () => ({
        ok: false, status: 422, text: async () => 'Editing can’t go back to Drafting.'
      }))
      const bar = render({ remote: true })

      submit(bar)
      await flushPromises()

      expect(flash().flashAlert).toBe('Editing can’t go back to Drafting.')
      expect(bar.dataset.leaving).toBe('true')
    })

    test('an Undo that never reached the server can be tried again', async () => {
      globalThis.fetch = mock(async () => { throw new TypeError('offline') })
      const bar = render({ remote: true })

      submit(bar)
      await flushPromises()

      expect(bar.querySelector('button').disabled).toBe(false)
      expect(bar.dataset.sending).toBeUndefined()
      expect(bar.dataset.leaving).toBeUndefined()
    })
  })
})
