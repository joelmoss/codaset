import { describe, test, expect, beforeAll, beforeEach, mock } from 'bun:test'
import { GlobalRegistrator } from '@happy-dom/global-registrator'

beforeAll(async () => {
  GlobalRegistrator.register()

  // proscenium-ui's web_component.js reads proscenium.env.RAILS_ENV at module
  // load to gate debug logging; stub it before importing.
  globalThis.proscenium = { env: { RAILS_ENV: 'test' } }

  const meta = document.createElement('meta')
  meta.name = 'csrf-token'
  meta.content = 'TEST_TOKEN'
  document.head.append(meta)

  await import('./component.js')
})

const renderBoard = () => {
  document.body.innerHTML = `
    <kanban-board>
      <kanban-column data-state="dev:todo">
        <header><h2>todo</h2><span>1</span></header>
        <div data-target="dropzone">
          <article data-card-id="A" data-card-state="dev:todo" draggable="true">
            <h3>Card A</h3>
          </article>
        </div>
      </kanban-column>
      <kanban-column data-state="dev:doing">
        <header><h2>doing</h2><span>0</span></header>
        <div data-target="dropzone"></div>
      </kanban-column>
    </kanban-board>
  `
  return {
    board: document.querySelector('kanban-board'),
    todoCol: document.querySelector('[data-state="dev:todo"]'),
    doingCol: document.querySelector('[data-state="dev:doing"]'),
    cardA: document.querySelector('[data-card-id="A"]')
  }
}

const makeDataTransfer = () => {
  const store = {}
  return {
    setData(key, value) {
      store[key] = String(value)
    },
    getData(key) {
      return store[key] || ''
    },
    effectAllowed: 'all',
    dropEffect: 'none'
  }
}

const fireEvent = (target, type, dataTransfer) => {
  const event = new Event(type, { bubbles: true, cancelable: true })
  Object.defineProperty(event, 'dataTransfer', { value: dataTransfer, configurable: true })
  target.dispatchEvent(event)
  return event
}

const performDrag = (card, dropTarget) => {
  const dt = makeDataTransfer()
  fireEvent(card, 'dragstart', dt)
  fireEvent(dropTarget, 'dragover', dt)
  fireEvent(dropTarget, 'drop', dt)
  fireEvent(card, 'dragend', dt)
}

const flushPromises = () => new Promise((resolve) => setTimeout(resolve, 0))

describe('kanban-board', () => {
  beforeEach(() => {
    renderBoard()
  })

  test('drop into a different column moves the card and PATCHes the new state', async () => {
    const fetchMock = mock(async () => ({ ok: true, redirected: false }))
    globalThis.fetch = fetchMock

    const { todoCol, doingCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()

    expect(doingCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(todoCol.querySelector('[data-card-id="A"]')).toBeFalsy()
    expect(cardA.dataset.cardState).toBe('dev:doing')

    expect(fetchMock).toHaveBeenCalledTimes(1)
    const [url, opts] = fetchMock.mock.calls[0]
    expect(url).toBe('/cards/A')
    expect(opts.method).toBe('PATCH')
    expect(opts.headers['X-CSRF-Token']).toBe('TEST_TOKEN')
    expect(opts.headers['Content-Type']).toBe('application/x-www-form-urlencoded')
    expect(opts.headers['Accept']).toBe('text/html')
    expect(opts.headers['X-Requested-With']).toBe('XMLHttpRequest')
    // Body is URL-encoded form data (Rails CRUD path expects form params, not JSON)
    expect(opts.body).toBe('card%5Bstate%5D=dev%3Adoing')
  })

  test('PATCH returning !ok reverts the card to the original column', async () => {
    globalThis.fetch = mock(async () => ({ ok: false, redirected: false, status: 422 }))

    const { todoCol, doingCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()

    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(doingCol.querySelector('[data-card-id="A"]')).toBeFalsy()
    expect(cardA.dataset.cardState).toBe('dev:todo')
  })

  test('fetch rejecting (network failure) reverts the card', async () => {
    globalThis.fetch = mock(async () => {
      throw new Error('offline')
    })

    const { todoCol, doingCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()

    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(doingCol.querySelector('[data-card-id="A"]')).toBeFalsy()
    expect(cardA.dataset.cardState).toBe('dev:todo')
  })

  test('drop into the same column is a no-op (no fetch, no DOM move)', async () => {
    const fetchMock = mock(async () => ({ ok: true }))
    globalThis.fetch = fetchMock

    const { todoCol, cardA } = renderBoard()
    performDrag(cardA, todoCol)
    await flushPromises()

    expect(fetchMock).toHaveBeenCalledTimes(0)
    expect(cardA.dataset.cardState).toBe('dev:todo')
    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
  })

  test('dragend clears dragging and over data attributes', async () => {
    const { doingCol, cardA } = renderBoard()
    const dt = makeDataTransfer()

    fireEvent(cardA, 'dragstart', dt)
    fireEvent(doingCol, 'dragover', dt)
    expect(cardA.dataset.dragging).toBe('true')
    expect(doingCol.dataset.over).toBe('true')

    fireEvent(cardA, 'dragend', dt)
    expect(cardA.dataset.dragging).toBeUndefined()
    expect(doingCol.dataset.over).toBeUndefined()
  })
})
