import { describe, test, expect, beforeEach, mock, spyOn } from 'bun:test'
import '/app/components/kanban/board/ns.js'

const renderBoard = () => {
  document.body.innerHTML = `
    <kanban-board>
      <kanban-column data-state="dev:todo" on-dragover="onDragOver" on-drop="onDrop">
        <header><h2>todo</h2><span>1</span></header>
        <div data-target="dropzone">
          <article data-card-id="A" data-card-state="dev:todo" draggable="true"
                   on-dragstart="onDragStart" on-dragend="onDragEnd">
            <h3>Card A</h3>
          </article>
        </div>
      </kanban-column>
      <kanban-column data-state="dev:doing" on-dragover="onDragOver" on-drop="onDrop">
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

const fireEvent = (target, type, dataTransfer, clientY = 0) => {
  const event = new Event(type, { bubbles: true, cancelable: true })
  Object.defineProperty(event, 'dataTransfer', { value: dataTransfer, configurable: true })
  Object.defineProperty(event, 'clientY', { value: clientY })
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
    const fetchMock = mock(async () => ({ ok: true, status: 204 }))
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
    // What makes the controller answer 204. Without it the 303 is followed and every drag
    // downloads the whole cards#show page.
    expect(opts.headers['X-Sync-Request']).toBe('1')
    // Nothing to follow any more, and following was what paid for that download.
    expect(opts.redirect).toBeUndefined()
    // Body is URL-encoded form data (Rails CRUD path expects form params, not JSON)
    expect(opts.body).toBe('card%5Bstate%5D=dev%3Adoing&before_card_id=')
  })

  test('PATCH returning !ok reverts the card to the original column', async () => {
    globalThis.fetch = mock(async () => ({ ok: false, status: 422 }))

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
    const fetchMock = mock(async () => ({ ok: true, status: 204 }))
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

for (const sameLane of [true, false]) {
  for (const y of [5, 25, 50]) {
    test(`insert at ${y} in ${sameLane ? 'same' : 'another'} lane`, async () => {
      const { todoCol, doingCol, cardA } = renderBoard()
      const column = sameLane ? todoCol : doingCol
      const zone = column.querySelector('[data-target="dropzone"]')
      for (const [index, id] of ['B', 'C'].entries()) {
        const card = cardA.cloneNode(true)
        card.dataset.cardId = id
        card.dataset.cardState = column.dataset.state
        card.getBoundingClientRect = () => ({ top: index * 20, height: 20 })
        zone.append(card)
      }
      globalThis.fetch = mock(async () => ({ ok: true, status: 204 }))
      const dt = makeDataTransfer()
      fireEvent(cardA, 'dragstart', dt)
      fireEvent(column, 'dragover', dt, y)
      fireEvent(column, 'drop', dt, y)
      fireEvent(cardA, 'dragend', dt)
      await flushPromises()
      const expected = y === 5 ? ['A', 'B', 'C'] : y === 25 ? ['B', 'A', 'C'] : ['B', 'C', 'A']
      expect([...zone.children].map((card) => card.dataset.cardId)).toEqual(expected)
      if (!sameLane || y !== 5) {
        const body = new URLSearchParams(globalThis.fetch.mock.calls[0][1].body)
        expect(body.get('before_card_id')).toBe(y === 5 ? 'B' : y === 25 ? 'C' : '')
        expect(body.get('after_card_id')).toBe(y === 50 ? 'C' : null)
      }
    })
  }
}

test('failed reorder restores the exact original slot', async () => {
  const { todoCol, cardA } = renderBoard()
  const zone = cardA.parentElement
  for (const id of ['B', 'C']) {
    const card = cardA.cloneNode(true)
    card.dataset.cardId = id
    zone.append(card)
  }
  const cardB = zone.children[1]
  globalThis.fetch = mock(async () => ({ ok: false, status: 422 }))
  performDrag(cardB, todoCol)
  await flushPromises()
  expect([...zone.children].map((card) => card.dataset.cardId)).toEqual(['A', 'B', 'C'])
})


test('a stalled save aborts, restores the card and allows another drag', async () => {
  const { board, todoCol, doingCol, cardA } = renderBoard()
  let expire
  const refresh = mock(() => {
    expect(globalThis[Symbol.for('codaset.sync.pendingWrites')].count).toBe(0)
  })
  board.addEventListener('sync:refresh', refresh)
  const realSetTimeout = globalThis.setTimeout
  const timer = spyOn(globalThis, 'setTimeout').mockImplementation((callback, delay, ...args) => {
    if (delay === 15_000) {
      expire = callback
      return realSetTimeout(() => {}, 60_000)
    }
    return realSetTimeout(callback, delay, ...args)
  })
  let signal
  globalThis.fetch = mock((url, options) => {
    signal = options.signal
    return new Promise((resolve, reject) => {
      signal.addEventListener('abort', () => reject(new DOMException('Timed out', 'AbortError')))
    })
  })
  try {
    performDrag(cardA, doingCol)
    expect(board.saving).toBe(true)
    expire()
    await flushPromises()
    expect(signal.aborted).toBe(true)
    expect(refresh).toHaveBeenCalledTimes(1)
    expect(board.saving).toBe(false)
    expect(cardA.parentElement).toBe(todoCol.querySelector('[data-target="dropzone"]'))
    globalThis.fetch = mock(async () => ({ ok: true, status: 204 }))
    performDrag(cardA, doingCol)
    await flushPromises()
    expect(cardA.dataset.cardState).toBe('dev:doing')
  } finally {
    timer.mockRestore()
  }
})

test('a failed optimistic DOM move releases saving and the write barrier', async () => {
  const { board, doingCol, cardA } = renderBoard()
  const zone = doingCol.querySelector('[data-target="dropzone"]')
  const insertion = spyOn(zone, 'insertBefore').mockImplementation(() => { throw new Error('Detached') })
  globalThis.fetch = mock(async () => ({ ok: true, status: 204 }))
  try {
    performDrag(cardA, doingCol)
    await flushPromises()
    expect(board.saving).toBe(false)
    expect(globalThis[Symbol.for('codaset.sync.pendingWrites')].count).toBe(0)
    expect(globalThis.fetch).not.toHaveBeenCalled()
  } finally {
    insertion.mockRestore()
  }
})
