import { describe, test, expect, beforeEach } from 'bun:test'
import '/app/components/card/undo_bar/ns.js'

const render = () => {
  document.body.innerHTML = `
    <card-undo role="status">
      <p>Moved to Open.</p>
      <form action="/cards/1/undo" method="post"><button type="submit">Undo</button></form>
      <span data-target="timer"></span>
    </card-undo>
  `
  return document.querySelector('card-undo')
}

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
})
