import { describe, test, expect, beforeEach } from 'bun:test'
import '/app/views/cards/edit.js'

// The parts of Views::Cards::Edit the script works on. The confirmation's <sync-stream> lives in
// the closed dialog, so its own "gone" banner is invisible until somebody opens it.
const render = () => {
  document.body.innerHTML = `
    <main>
      <p id="card-gone" role="alert" hidden data-message="Gone (rendered)."></p>
      <form id="card-form"><input name="title"></form>
      <button type="button" commandfor="delete-card">Delete card</button>
      <dialog id="delete-card">
        <sync-stream></sync-stream>
        <form method="dialog"><button type="submit">Cancel</button></form>
        <button type="submit" form="confirm-delete">Delete permanently</button>
      </dialog>
    </main>
  `
}

const status = (status, target = document.querySelector('sync-stream')) => {
  target.dispatchEvent(new CustomEvent('sync-stream:status', { bubbles: true, detail: { status } }))
}

const trigger = () => document.querySelector('[commandfor="delete-card"]')
const deleteButton = () => document.querySelector('[form="confirm-delete"]')
const notice = () => document.getElementById('card-gone')

describe('card edit page', () => {
  beforeEach(render)

  test('a deleted or inaccessible card shows a visible notice outside the dialog', () => {
    status('gone')

    expect(notice().hidden).toBe(false)
    // Written in on reveal, so the alert is announced rather than sitting silently in the page.
    expect(notice().textContent).toBe('Gone (rendered).')
  })

  test('a deleted or inaccessible card leaves no delete button to press', () => {
    status('gone')

    expect(trigger().hidden).toBe(true)
    expect(deleteButton().hidden).toBe(true)
  })

  test('an open dialog keeps focus on something that still works', () => {
    const dialog = document.getElementById('delete-card')
    dialog.setAttribute('open', '')
    deleteButton().focus()

    status('gone')

    expect(document.activeElement.textContent).toBe('Cancel')
  })

  test('other statuses change nothing', () => {
    status('offline')

    expect(notice().hidden).toBe(true)
    expect(trigger().hidden).toBe(false)
    expect(deleteButton().hidden).toBe(false)
  })
})
