import { describe, test, expect, beforeEach, mock } from 'bun:test'
import { pendingWrites, settled } from '/app/components/sync/runtime/writes.js'
import '/app/components/card/children/ns.js'

const row = (id, index, total) => `
  <li id="child-${id}" data-child-id="${id}" data-title="Card ${id}">
    <span data-handle>⠿</span>
    <button type="submit" form="reorder-children" id="move-up-${id}" data-direction="up"
            formaction="/cards/P/children/${id}/reorder" ${index === 0 ? 'aria-disabled="true"' : ''}></button>
    <button type="submit" form="reorder-children" id="move-down-${id}" data-direction="down"
            formaction="/cards/P/children/${id}/reorder" ${index === total - 1 ? 'aria-disabled="true"' : ''}></button>
  </li>`

const render = (ids = ['A', 'B', 'C']) => {
  document.body.innerHTML = `
    <sync-stream>
      <card-children data-moved="{position} of {total}: {title}" data-failed="Not saved."
                     data-cancelled="Cancelled.">
        <form id="reorder-children" on-submit="onStep"></form>
        <ol data-target="list">${ids.map((id, i) => row(id, i, ids.length)).join('')}</ol>
        <p data-target="status"></p>
      </card-children>
    </sync-stream>
    <pui-flash></pui-flash>`
}

const order = () => [...document.querySelectorAll('li')].map((li) => li.dataset.childId).join('')
const press = (id) => {
  const event = new Event('submit', { bubbles: true, cancelable: true })
  Object.defineProperty(event, 'submitter', { value: document.getElementById(id) })
  document.querySelector('form').dispatchEvent(event)
}
const settle = (ms = 20) => new Promise((resolve) => setTimeout(resolve, ms))
const flash = () => document.querySelector('pui-flash').dataset.flashAlert

describe('card-children', () => {
  let calls
  const answer = (response) => {
    calls = []
    globalThis.fetch = mock(async (url, { body }) => {
      calls.push([url, body])
      return typeof response === 'function' ? response() : response
    })
  }

  beforeEach(() => {
    render()
    answer({ ok: true, status: 204 })
  })

  test('quick presses each move the card one place, in turn', async () => {
    press('move-down-A')
    press('move-down-A')
    await settle()

    expect(order()).toBe('BCA')
    expect(calls).toEqual([
      ['/cards/P/children/A/reorder', 'after_card_id=B'],
      ['/cards/P/children/A/reorder', 'after_card_id=C']
    ])
    expect(document.getElementById('move-down-A').getAttribute('aria-disabled')).toBe('true')
    expect(document.getElementById('move-up-B').getAttribute('aria-disabled')).toBe('true')
    expect(document.getElementById('move-up-A').hasAttribute('aria-disabled')).toBe(false)
  })

  test('up is saved before the card it passed, whoever is above that one', async () => {
    press('move-up-C')
    await settle()
    expect(calls).toEqual([['/cards/P/children/C/reorder', 'before_card_id=B']])
  })

  test('sync is held off until the last of several presses is saved', async () => {
    const held = []
    answer(() => {
      held.push(pendingWrites())
      return { ok: true, status: 204 }
    })
    press('move-down-A')
    press('move-down-A')
    let settledAt
    settled().then(() => { settledAt = calls.length })
    await settle()

    expect(held).toEqual([1, 1])
    expect(settledAt).toBe(2)
    expect(pendingWrites()).toBe(0)
  })

  test('the focus stays where the person has moved it', async () => {
    document.body.insertAdjacentHTML('beforeend', '<textarea></textarea>')
    document.getElementById('move-down-A').focus()
    press('move-down-A')
    press('move-down-A')
    document.querySelector('textarea').focus()
    await settle()

    expect(order()).toBe('BCA')
    expect(document.activeElement.localName).toBe('textarea')
  })

  test('an error page is not shown as a reason, and later presses still work', async () => {
    const headers = new Headers({ 'content-type': 'text/html; charset=utf-8' })
    answer({ ok: false, status: 422, headers, text: async () => '<!doctype html>' })
    press('move-down-A')
    await settle()
    expect(flash()).toBe('Not saved.')

    answer({ ok: true, status: 204 })
    press('move-down-A')
    await settle()
    expect(order()).toBe('BAC')
  })

  test('a list replaced during the write is left alone, and sync is released', async () => {
    answer(async () => {
      document.querySelector('card-children').remove()
      return { ok: false, status: 422, text: async () => 'It has moved.' }
    })
    press('move-down-A')
    await settle()

    expect(flash()).toBe('It has moved.')
    expect(pendingWrites()).toBe(0)
  })

  test('a press at the end writes nothing', async () => {
    press('move-up-A')
    press('move-down-C')
    await settle()
    expect(order()).toBe('ABC')
    expect(calls).toEqual([])
  })

  test('the new place is announced once it is saved', async () => {
    press('move-down-A')
    await settle(600)
    expect(document.querySelector('[data-target="status"]').textContent).toBe('2 of 3: Card A')
  })

  test('a refusal puts the card back, says why and asks for the order again', async () => {
    answer({ ok: false, status: 422, text: async () => 'It has moved.' })
    const refresh = mock(() => {})
    document.querySelector('sync-stream').addEventListener('sync:refresh', refresh)
    press('move-down-A')
    await settle()

    expect(order()).toBe('ABC')
    expect(flash()).toBe('It has moved.')
    expect(refresh).toHaveBeenCalledTimes(1)
  })

  test('a failed request puts the card back, and the next press still works', async () => {
    answer(() => { throw new TypeError('offline') })
    press('move-down-A')
    await settle()
    expect(order()).toBe('ABC')
    expect(flash()).toBe('Not saved.')

    answer({ ok: true, status: 204 })
    press('move-down-A')
    await settle()
    expect(order()).toBe('BAC')
  })
})
