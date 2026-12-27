import { describe, test, expect, beforeEach } from 'bun:test'
import '/app/components/card/comments/ns.js'

// Components::MarkdownEditor's parts, which it needs if another file has defined it.
const editor = (id, value) => `
  <markdown-editor data-lazy="true">
    <div data-target="toolbar"></div>
    <div data-target="link" hidden></div>
    <div data-target="text" hidden></div>
    <textarea id="${id}" name="comment[body]" data-target="field">${value}</textarea>
    <p data-target="error" hidden></p>
  </markdown-editor>
`

const render = () => {
  const page = document.createElement('template')
  page.innerHTML = `
    <card-comments>
      <details id="comment_1_edit">
        <summary>Edit</summary>
        <form id="comment_1_edit_form" action="/cards/1/comments/1" method="post">
          ${editor('comment_1_body', 'Before')}
          <button type="submit">Save</button>
          <button type="reset">Cancel</button>
        </form>
      </details>
      <form id="new_comment" action="/cards/1/comments" method="post">
        ${editor('new_comment_body', '')}
        <button type="submit">Comment</button>
      </form>
    </card-comments>
  `
  document.body.replaceChildren(page.content)
  return document.querySelector('card-comments')
}

const key = (target, init) =>
  target.dispatchEvent(new KeyboardEvent('keydown', { bubbles: true, cancelable: true, ...init }))

describe('card-comments', () => {
  beforeEach(() => {
    document.body.innerHTML = ''
  })

  test('Escape in an edit puts the text back and closes it', () => {
    render()
    const details = document.getElementById('comment_1_edit')
    details.open = true
    const field = document.getElementById('comment_1_body')
    field.value = 'Changed'

    key(field, { key: 'Escape' })

    expect(field.value).toBe('Before')
    expect(details.open).toBe(false)
  })

  test('a form already sent is not sent again', () => {
    render()
    const form = document.getElementById('new_comment')
    const send = () => {
      const event = new Event('submit', { bubbles: true, cancelable: true })
      form.dispatchEvent(event)
      return event.defaultPrevented
    }

    expect(send()).toBe(false)
    expect(form.dataset.sending).toBe('true')
    expect(send()).toBe(true)
  })

  test("Delete's form is hidden, so the edit form it sits in stands down too", () => {
    render()
    const edit = document.getElementById('comment_1_edit_form')
    edit.insertAdjacentHTML('beforeend', '<button type="submit" form="comment_1_delete">Delete</button>')
    edit.insertAdjacentHTML('afterend', '<form id="comment_1_delete" hidden></form>')
    const remove = document.getElementById('comment_1_delete')
    const event = new Event('submit', { bubbles: true, cancelable: true })
    event.submitter = edit.querySelector('[form]')
    remove.dispatchEvent(event)

    expect([remove.dataset.sending, edit.dataset.sending]).toEqual(['true', 'true'])
  })

  test('Escape while an IME is composing cancels the conversion, not the edit', () => {
    render()
    const details = document.getElementById('comment_1_edit')
    details.open = true
    const field = document.getElementById('comment_1_body')
    field.value = 'かんじ'

    key(field, { key: 'Escape', isComposing: true })

    expect(field.value).toBe('かんじ')
    expect(details.open).toBe(true)
  })

  test('a page brought back from the back/forward cache can send again', () => {
    render()
    const form = document.getElementById('new_comment')
    form.dataset.sending = 'true'

    window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true }))

    expect(form.dataset.sending).toBeUndefined()
  })
})
