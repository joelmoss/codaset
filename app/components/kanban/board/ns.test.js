import { describe, test, expect, beforeEach, mock, spyOn } from 'bun:test'
import '/app/components/kanban/board/ns.js'

// Card::LANE_GRAPH verbatim. Bare lanes, not `pipeline:lane` — the pipeline is the board's, not
// the card's, so it appears nowhere in these attributes. A fixture in a shape the server cannot
// render passes while proving nothing; cards_controller_test asserts the real attribute against
// the real constant, and this has to agree with it.
const LANE_GRAPH = JSON.stringify({
  triage: ['triage', 'todo', 'doing', 'done'],
  todo: ['triage', 'todo', 'doing', 'done'],
  doing: ['triage', 'todo', 'doing', 'done', 'paused'],
  done: ['triage', 'todo', 'doing', 'done'],
  paused: ['doing', 'paused']
})

const renderBoard = () => {
  document.body.innerHTML = `
    <kanban-board data-lane-graph='${LANE_GRAPH}'>
      <kanban-column data-state="todo" on-dragover="onDragOver" on-drop="onDrop">
        <header><h2>todo</h2><span>1</span></header>
        <div data-target="dropzone">
          <article data-card-id="A" data-card-state="todo" draggable="true"
                   on-dragstart="onDragStart" on-dragend="onDragEnd">
            <h3>Card A</h3>
          </article>
        </div>
      </kanban-column>
      <kanban-column data-state="doing" on-dragover="onDragOver" on-drop="onDrop">
        <header><h2>doing</h2><span>0</span></header>
        <div data-target="dropzone"></div>
      </kanban-column>
      <kanban-column data-state="paused" on-dragover="onDragOver" on-drop="onDrop">
        <header><h2>paused</h2><span>0</span></header>
        <div data-target="dropzone"></div>
      </kanban-column>
    </kanban-board>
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

  test('drop into a different column moves the card and PATCHes the new state', async () => {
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
    expect(opts.body).toBe('card%5Bstate%5D=doing&before_card_id=')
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

  // The graph (Card::LANE_GRAPH) refuses todo -> paused. Without the gate the drop was offered,
  // the card moved optimistically, the PATCH came back a bodiless 422 and it snapped back
  // silently. Refusing preventDefault is what makes the browser say "not allowed" instead.
  test('a column outside the card lane graph is not a drop target', async () => {
    const fetchMock = mock(async () => ({ ok: true, status: 204 }))
    globalThis.fetch = fetchMock

    const { todoCol, pausedCol, cardA } = renderBoard()
    const dt = makeDataTransfer()
    fireEvent(cardA, 'dragstart', dt)
    const over = fireEvent(pausedCol, 'dragover', dt)

    expect(over.defaultPrevented).toBe(false)
    expect(pausedCol.dataset.over).toBeUndefined()
    expect(pausedCol.querySelector('[data-insert]')).toBeFalsy()

    // drop cannot fire without preventDefault, so the card never leaves its column.
    fireEvent(cardA, 'dragend', dt)
    expect(todoCol.querySelector('[data-card-id="A"]')).toBeTruthy()
    expect(cardA.dataset.cardState).toBe('todo')
    expect(fetchMock).not.toHaveBeenCalled()
  })

  // Leaving a legal column for a forbidden one must not strand the indicator behind.
  test('moving onto a forbidden column clears the previous column indicator', async () => {
    const { doingCol, pausedCol, cardA } = renderBoard()
    const dt = makeDataTransfer()
    fireEvent(cardA, 'dragstart', dt)
    fireEvent(doingCol, 'dragover', dt)
    expect(doingCol.dataset.over).toBe('true')

    fireEvent(pausedCol, 'dragover', dt)
    expect(doingCol.dataset.over).toBeUndefined()
    expect(pausedCol.dataset.over).toBeUndefined()
  })

  // The gate reads the graph off the BOARD and keys it on `data-card-state`, which onDrop moves
  // optimistically. A per-card copy of the card's own row would still describe `todo` here, and
  // this legal todo -> doing -> paused sequence would be refused on its second leg.
  test('the gate follows an optimistic move rather than the lane left behind', async () => {
    globalThis.fetch = mock(async () => ({ ok: true, status: 204 }))

    const { doingCol, pausedCol, cardA } = renderBoard()
    performDrag(cardA, doingCol)
    await flushPromises()
    expect(cardA.dataset.cardState).toBe('doing')

    const dt = makeDataTransfer()
    fireEvent(cardA, 'dragstart', dt)
    const over = fireEvent(pausedCol, 'dragover', dt)

    expect(over.defaultPrevented).toBe(true)
    expect(pausedCol.dataset.over).toBe('true')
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
