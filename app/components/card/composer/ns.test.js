import { beforeEach, describe, expect, test } from 'bun:test'
import '/app/components/card/composer/ns.js'

// The parts of Components::Card::Composer the script works on. Ada is in both organisations; the
// Acme roadmap uses Delivery beside its default, Simple, and the site the other way round. A child's
// form names the workflow it starts with, its parent's.
const render = ({ chosen, unsaved } = {}) => {
  const page = document.createElement('template')
  page.innerHTML = `
    <card-composer ${unsaved ? 'data-unsaved' : ''}>
      <form data-target="form">
        <select data-target="place" on-change="move">
          <option value="ACME:ROAD" data-organisation-id="ACME" data-project-id="ROAD" data-workflow-id="SIMPLE" selected>Roadmap</option>
          <option value="ACME:SITE" data-organisation-id="ACME" data-project-id="SITE" data-workflow-id="DELIVERY">Site</option>
          <option value="ACME:" data-organisation-id="ACME" data-workflow-id="SIMPLE">Acme, no project</option>
          <option value="GLOBEX:" data-organisation-id="GLOBEX" data-workflow-id="KANBAN">Globex, no project</option>
        </select>
        <button type="button" data-target="expand" on-click="expand"></button>
        <textarea name="card[title]" data-target="title" on-input="joinLines"></textarea>
        <input type="checkbox" name="another" value="1">
        <select data-target="assignee">
          <option value="">Unassigned</option>
          <option value="ADA" data-organisation-id="ACME">You</option>
          <option value="GRACE" data-organisation-id="ACME">Grace</option>
          <option value="ADA" data-organisation-id="GLOBEX" hidden disabled>You</option>
        </select>
        <span data-target="workflowPill">
          <select data-target="workflow" on-change="choose" ${chosen ? `data-chosen="${chosen}"` : ''}>
            <option value="">Simple</option>
            <option value="SIMPLE" data-organisation-id="ACME" data-project-ids="ROAD SITE" data-status="To do" data-colour="blue" hidden disabled>Simple</option>
            <option value="DELIVERY" data-organisation-id="ACME" data-project-ids="ROAD SITE" data-status="Backlog" data-colour="grey">Delivery</option>
            <option value="BUGS" data-organisation-id="ACME" data-project-ids="" data-status="New" data-colour="red" hidden disabled>Bugs</option>
            <option value="KANBAN" data-organisation-id="GLOBEX" data-project-ids="" data-status="Ideas" data-colour="teal" hidden disabled>Kanban</option>
          </select>
        </span>
        <span data-target="dot"></span><strong data-target="status"></strong>
        <button type="submit" data-target="submit">Create card</button>
      </form>
    </card-composer>
    <form id="discard" data-discards></form>
  `
  // happy-dom doesn't read `selected`.
  page.content.querySelector('[data-target="place"]').value = 'ACME:ROAD'
  document.body.replaceChildren(page.content)
}

const target = name => document.querySelector(`[data-target="${name}"]`)
const pick = (name, value) => {
  target(name).value = value
  target(name).dispatchEvent(new Event('change', { bubbles: true }))
}
const offered = name => [...target(name).options].map(it => it.textContent)

describe('card-composer', () => {
  beforeEach(() => render())

  test("a project offers its organisation's people and its own workflows, its default first", () => {
    expect(offered('assignee')).toEqual(['Unassigned', 'You', 'Grace'])
    expect(offered('workflow')).toEqual(['Simple', 'Delivery'])
    expect(target('status').textContent).toBe('To do')
  })

  test("no project offers every workflow of the organisation's", () => {
    pick('place', 'ACME:')

    expect(offered('workflow')).toEqual(['Simple', 'Delivery', 'Bugs'])
  })

  test('says where the card starts on the workflow picked', () => {
    pick('workflow', 'DELIVERY')

    expect(target('status').textContent).toBe('Backlog')
    expect(target('dot').dataset.colour).toBe('grey')
  })

  test("a new card follows each project's default until a workflow is picked", () => {
    pick('place', 'ACME:SITE')
    expect([target('workflow').value, target('status').textContent]).toEqual(['', 'Backlog'])

    pick('workflow', 'SIMPLE')
    pick('place', 'ACME:ROAD')
    pick('place', 'ACME:SITE')
    expect([target('workflow').value, target('status').textContent]).toEqual(['SIMPLE', 'To do'])
  })

  test("a child keeps its parent's workflow in every project that offers it", () => {
    render({ chosen: 'SIMPLE' })
    expect([target('workflow').value, target('status').textContent]).toEqual(['', 'To do'])

    pick('place', 'ACME:SITE')

    expect([target('workflow').value, target('status').textContent]).toEqual(['SIMPLE', 'To do'])
  })

  test('another organisation keeps a person in both, and drops what does not fit', () => {
    pick('assignee', 'ADA')
    pick('workflow', 'DELIVERY')
    pick('place', 'GLOBEX:')

    const you = target('assignee').options[target('assignee').selectedIndex]
    expect([you.dataset.organisationId, you.disabled]).toEqual(['GLOBEX', false])
    expect(target('workflow').value).toBe('')
    expect(target('status').textContent).toBe('Ideas')
    // Its default is the only one it has, so there is nothing to ask.
    expect(target('workflowPill').hidden).toBe(true)

    pick('assignee', 'ADA')
    pick('place', 'ACME:ROAD')
    pick('assignee', 'GRACE')
    pick('place', 'GLOBEX:')
    expect(target('assignee').value).toBe('')
  })

  test('a title pasted over several lines is one, with the caret after what was pasted', () => {
    target('title').value = 'One \n two\nthree and more'
    target('title').setSelectionRange(15, 15)
    target('title').dispatchEvent(new Event('input', { bubbles: true }))

    expect(target('title').value).toBe('One two three and more')
    expect(target('title').selectionStart).toBe('One two three'.length)
  })

  test('Enter that accepts a conversion in Safari stays in the title', () => {
    const enter = new KeyboardEvent('keydown', {
      key: 'Enter', keyCode: 229, bubbles: true, cancelable: true
    })
    target('title').dispatchEvent(enter)

    expect(enter.defaultPrevented).toBe(false)
  })

  test('a form already sent is not sent again, until the browser brings the page back', () => {
    const send = () => {
      const event = new Event('submit', { bubbles: true, cancelable: true })
      target('form').dispatchEvent(event)
      return !event.defaultPrevented
    }

    expect([send(), send()]).toEqual([true, false])
    window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true }))
    expect(send()).toBe(true)
  })

  describe('leaving', () => {
    const asks = () => {
      const event = new Event('beforeunload', { cancelable: true })
      window.dispatchEvent(event)
      return event.defaultPrevented
    }
    const submit = form => {
      form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true }))
    }

    test('asks only while something is changed', () => {
      expect(asks()).toBe(false)
      document.querySelector('[name="another"]').checked = true
      expect(asks()).toBe(false)

      target('title').value = 'Order paper'
      expect(asks()).toBe(true)

      target('title').value = ''
      expect(asks()).toBe(false)
    })

    test('does not ask as the form is sent, nor when the browser brings it back', () => {
      target('title').value = 'Order paper'
      submit(target('form'))
      expect(asks()).toBe(false)

      window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true }))
      expect(asks()).toBe(false)
      target('title').value = 'Order envelopes'
      expect(asks()).toBe(true)
    })

    test('does not ask when the card is being deleted', () => {
      target('title').value = 'Order paper'
      submit(document.getElementById('discard'))

      expect(asks()).toBe(false)
    })

    test('asks about what a refused save gave back, changed again or not', () => {
      render({ unsaved: true })

      expect(asks()).toBe(true)
    })
  })
})
