import { describe, test, expect, beforeEach } from 'bun:test'
import '/app/views/cards/relocation.js'

// What Views::Cards::Relocation renders for a card in status "s1" of its own project.
const render = ({ sameProject = true, disabled = true } = {}) => {
  document.body.innerHTML = `
    <form data-relocation-preview data-current-status="s1" data-same-project="${sameProject}"
          action="/cards/1/relocate" method="post">
      <select name="status_id">
        <option value="s1" data-label="doing" data-colour="blue" ${disabled ? 'selected' : ''}>Doing</option>
        <option value="s2" data-label="done" data-colour="green" ${disabled ? '' : 'selected'}>Done</option>
      </select>
      <p data-relocation-summary aria-live="polite" aria-atomic="true">
        <span data-colour="blue">doing</span> → <span data-relocation-to data-colour="${disabled ? 'blue' : 'green'}">${disabled ? 'doing' : 'done'}</span>
        in Printing, on Simple to-do
      </p>
      <p id="relocation-unchanged" ${disabled ? '' : 'hidden'}>This is where the card is now.</p>
      <button type="submit" ${disabled ? 'aria-disabled="true" aria-describedby="relocation-unchanged"' : ''}>
        Move card
      </button>
    </form>
  `
}

const form = () => document.querySelector('form')
const button = () => form().querySelector('button')
const hint = () => document.getElementById('relocation-unchanged')

const choose = (value) => {
  const select = form().querySelector('select')
  select.value = value
  select.dispatchEvent(new Event('change', { bubbles: true }))
}

const submit = () => {
  const event = new Event('submit', { bubbles: true, cancelable: true })
  form().dispatchEvent(event)
  return event
}

describe('relocation preview', () => {
  beforeEach(() => render())

  test('holds back a submit that would move the card to where it is', () => {
    expect(submit().defaultPrevented).toBe(true)
  })

  test('another status lifts the hold and its explanation', () => {
    choose('s2')

    expect(button().hasAttribute('aria-disabled')).toBe(false)
    expect(button().hasAttribute('aria-describedby')).toBe(false)
    expect(hint().hidden).toBe(true)
    expect(submit().defaultPrevented).toBe(false)
  })

  test('going back to the current status holds it again', () => {
    choose('s2')
    choose('s1')

    expect(button().getAttribute('aria-disabled')).toBe('true')
    expect(button().getAttribute('aria-describedby')).toBe('relocation-unchanged')
    expect(hint().hidden).toBe(false)
    expect(submit().defaultPrevented).toBe(true)
  })

  test('another status redraws where the card lands', () => {
    choose('s2')

    const to = form().querySelector('[data-relocation-to]')
    expect(to.textContent).toBe('done')
    expect(to.dataset.colour).toBe('green')
  })

  test('re-choosing the shown status leaves the line, and so the live region, untouched', () => {
    const to = form().querySelector('[data-relocation-to]')
    const text = to.firstChild

    choose('s1')

    expect(to.firstChild).toBe(text)
    expect(to.textContent).toBe('doing')
  })

  test('in another project the current status is still a move', () => {
    render({ sameProject: false, disabled: false })
    choose('s1')

    expect(button().hasAttribute('aria-disabled')).toBe(false)
    expect(submit().defaultPrevented).toBe(false)
  })
})
