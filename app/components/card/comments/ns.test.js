import { describe, test, expect, beforeEach, mock } from 'bun:test'
import '/app/components/card/comments/ns.js'

const render = () => {
  document.body.innerHTML = `
    <card-comments>
      <details id="comment_1_edit">
        <summary>Edit</summary>
        <form id="comment_1_edit_form" action="/cards/1/comments/1" method="post">
          <textarea id="comment_1_body" name="comment[body]" data-comment-field>Before</textarea>
          <button type="submit">Save</button>
          <button type="reset">Cancel</button>
        </form>
      </details>
      <form id="new_comment" action="/cards/1/comments" method="post">
        <textarea id="new_comment_body" name="comment[body]" data-comment-field></textarea>
        <button type="submit">Comment</button>
      </form>
    </card-comments>
  `
  return document.querySelector('card-comments')
}

const key = (target, init) =>
  target.dispatchEvent(new KeyboardEvent('keydown', { bubbles: true, cancelable: true, ...init }))

describe('card-comments', () => {
  beforeEach(() => {
    document.body.innerHTML = ''
  })

  test('⌘ Enter and Ctrl Enter send the form being typed in; Enter alone does not', () => {
    render()
    const form = document.getElementById('new_comment')
    form.requestSubmit = mock()
    const field = document.getElementById('new_comment_body')

    key(field, { key: 'Enter' })
    expect(form.requestSubmit).not.toHaveBeenCalled()

    key(field, { key: 'Enter', metaKey: true })
    key(field, { key: 'Enter', ctrlKey: true })
    expect(form.requestSubmit).toHaveBeenCalledTimes(2)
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
