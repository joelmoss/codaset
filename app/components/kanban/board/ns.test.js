import { describe, test, expect, beforeEach, mock, spyOn } from 'bun:test'
import '/app/components/kanban/board/ns.js'
import { confirming } from '/app/components/sync/runtime/reason.js'

// Column states are status ids on the server; any opaque string stands in for one here.
const renderBoard = () => {
  document.body.innerHTML = `
    <kanban-board data-reasons='["Not from here.","Assign someone first."]'>
      <kanban-column data-state="todo" on-dragover="onDragOver" on-drop="onDrop">
        <header><h2>todo</h2><span>1</span></header>
        <div data-target="dropzone">
          <article data-card-id="A" data-card-state="todo" data-refused='{"paused":0}' draggable="true"
                   on-dragstart="onDragStart" on-dragend="onDragEnd">
            <h3>Card A</h3>
          </article>
        </div>
      </kanban-column>
      <kanban-column data-state="doing" data-total="0" on-dragover="onDragOver" on-drop="onDrop">
        <header><h2>doing</h2><span>0</span></header>
        <div data-target="dropzone"></div>
      </kanban-column>
      <kanban-column data-state="paused" on-dragover="onDragOver" on-drop="onDrop">
        <header><h2>paused</h2><span>0</span></header>
        <div data-target="dropzone"></div>
      </kanban-column>
    </kanban-board>
    <pui-flash></pui-flash>
  `
  return {
    board: document.querySelector('kanban-board'),
    todoCol: document.querySelector('[data-state="todo"]'),
    doingCol: document.querySelector('[data-state="doing"]'),
    pausedCol: document.querySelector('[data-state="paused"]'),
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

  test('drop into a different column moves the card and calls the move command', async () => {
    const fetchMock = mock(async () => ({ ok: true, status: 204 }))
    globalThis.fetch = fetchMock

    const { todoCol, doingCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()

    expect(doingCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(todoCol.querySelector('[data-card-id="A"]')).toBeFalsy()
    expect(cardA.dataset.cardState).toBe('doing')

    expect(fetchMock).toHaveBeenCalledTimes(1)
    const [url, opts] = fetchMock.mock.calls[0]
    expect(url).toBe('/cards/A/move')
    expect(opts.method).toBe('PATCH')
    expect(opts.headers['X-CSRF-Token']).toBe('TEST_TOKEN')
    expect(opts.headers['Content-Type']).toBe('application/x-www-form-urlencoded')
    expect(opts.headers['Accept']).toBe('text/html')
    expect(opts.headers['X-Requested-With']).toBe('XMLHttpRequest')
    // What makes the controller answer the undo bar, or 204. Without it the 303 is followed and
    // every drag downloads the whole cards#show page.
    expect(opts.headers['X-Sync-Request']).toBe('1')
    // Nothing to follow any more, and following was what paid for that download.
    expect(opts.redirect).toBeUndefined()
    // Body is URL-encoded form data: the move command's parameters, not JSON
    expect(opts.body).toBe('status_id=doing&before_card_id=')
  })

  test('a landed card is marked so the eye can find it', async () => {
    globalThis.fetch = mock(async () => ({ ok: true, status: 204 }))

    const { doingCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()

    expect(cardA.dataset.landed).toBe('true')
  })

  test('a reverted card is not marked as landed', async () => {
    globalThis.fetch = mock(async () => ({ ok: false, status: 422 }))

    const { doingCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()

    expect(cardA.dataset.landed).toBeUndefined()
  })

  test('PATCH returning !ok reverts the card to the original column', async () => {
    globalThis.fetch = mock(async () => ({ ok: false, status: 422 }))

    const { todoCol, doingCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()

    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(doingCol.querySelector('[data-card-id="A"]')).toBeFalsy()
    expect(cardA.dataset.cardState).toBe('todo')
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
    expect(cardA.dataset.cardState).toBe('todo')
  })

  test('drop into the same column is a no-op (no fetch, no DOM move)', async () => {
    const fetchMock = mock(async () => ({ ok: true, status: 204 }))
    globalThis.fetch = fetchMock

    const { todoCol, cardA } = renderBoard()
    performDrag(cardA, todoCol)
    await flushPromises()

    expect(fetchMock).toHaveBeenCalledTimes(0)
    expect(cardA.dataset.cardState).toBe('todo')
    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
  })

  // The server renders each card's refused statuses (ADR 0003); the board only reads them.
  test('dragging a card greys out the columns it may not enter, each with its reason', () => {
    const { todoCol, doingCol, pausedCol, cardA } = renderBoard()
    fireEvent(cardA, 'dragstart', makeDataTransfer())

    expect(pausedCol.dataset.refused).toBe('Not from here.')
    expect(doingCol.dataset.refused).toBeUndefined()
    expect(todoCol.dataset.refused).toBeUndefined()
  })

  test('a refused column is no drop target, and says why while the card is over it', () => {
    const { doingCol, pausedCol, cardA } = renderBoard()
    const dt = makeDataTransfer()
    fireEvent(cardA, 'dragstart', dt)

    expect(fireEvent(doingCol, 'dragover', dt).defaultPrevented).toBe(true)
    expect(doingCol.dataset.over).toBe('true')

    expect(fireEvent(pausedCol, 'dragover', dt).defaultPrevented).toBe(false)
    expect(pausedCol.dataset.over).toBe('refused')
    expect(doingCol.dataset.over).toBeUndefined()
  })

  test('releasing over a refused column sends nothing and shows the reason', async () => {
    const fetchMock = mock(async () => ({ ok: true, status: 204 }))
    globalThis.fetch = fetchMock
    const { todoCol, pausedCol, cardA } = renderBoard()

    // A drop event cannot normally reach a refused column; one that does is refused all the same.
    performDrag(cardA, pausedCol)
    await flushPromises()

    expect(fetchMock).toHaveBeenCalledTimes(0)
    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(document.querySelector('pui-flash').dataset.flashAlert).toBe('Not from here.')
    expect(pausedCol.dataset.refused).toBeUndefined()
  })

  test('a full column whose limit blocks refuses with the limit reason; one that warns does not', () => {
    const { doingCol, pausedCol, cardA } = renderBoard()
    Object.assign(doingCol.dataset, { total: '2', cardLimit: '2', limitBlocks: 'true',
                                      limitReason: 'Doing is at its limit of 2.' })
    Object.assign(pausedCol.dataset, { total: '2', cardLimit: '2', limitReason: 'Unused.' })
    cardA.dataset.refused = '{}'
    fireEvent(cardA, 'dragstart', makeDataTransfer())

    expect(doingCol.dataset.refused).toBe('Doing is at its limit of 2.')
    expect(pausedCol.dataset.refused).toBeUndefined()
  })

  test('a move the server refuses goes back, and the server reason shows', async () => {
    globalThis.fetch = mock(async () => ({
      ok: false, status: 422, text: async () => 'Someone got there first.'
    }))
    const { todoCol, doingCol, cardA } = renderBoard()

    performDrag(cardA, doingCol)
    await flushPromises()

    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(document.querySelector('pui-flash').dataset.flashAlert).toBe('Someone got there first.')
  })

  test('a move that needs confirming goes back and opens the page that asks', async () => {
    globalThis.fetch = mock(async () => ({
      ok: false,
      status: 422,
      headers: new Headers({ 'x-confirm-page': '/cards/A/confirmation?perform=move' }),
      text: async () => 'One child is open.'
    }))
    const { todoCol, doingCol, cardA } = renderBoard()
    const open = spyOn(confirming, 'open').mockImplementation(() => {})

    performDrag(cardA, doingCol)
    await flushPromises()

    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(open).toHaveBeenCalledWith('/cards/A/confirmation?perform=move')
    open.mockRestore()
    expect(document.querySelector('pui-flash')?.dataset.flashAlert).toBeUndefined()
  })

  test('a move the server answers with its undo bar shows the bar outside the board', async () => {
    const bar = '<card-undo data-remote="true"><p>Moved to doing.</p></card-undo>'
    globalThis.fetch = mock(async () => ({ ok: true, status: 200, text: async () => bar }))
    const { board, doingCol, cardA } = renderBoard()
    document.body.insertAdjacentHTML('beforeend', '<card-undo><p>An earlier one.</p></card-undo>')

    performDrag(cardA, doingCol)
    await flushPromises()

    const bars = document.querySelectorAll('card-undo')
    expect(bars.length).toBe(1)
    expect(bars[0].textContent).toBe('Moved to doing.')
    expect(board.contains(bars[0])).toBe(false)
    expect(doingCol.querySelector('[data-card-id="A"]')).toBeTruthy()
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
    expect(document.querySelector('[data-refused]:not(article)')).toBeNull()
  })
})

for (const sameColumn of [true, false]) {
  for (const y of [5, 25, 50]) {
    test(`insert at ${y} in ${sameColumn ? 'same' : 'another'} column`, async () => {
      const { todoCol, doingCol, cardA } = renderBoard()
      const column = sameColumn ? todoCol : doingCol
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
      if (!sameColumn || y !== 5) {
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
    expect(cardA.dataset.cardState).toBe('doing')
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
