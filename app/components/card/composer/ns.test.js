import { beforeEach, describe, expect, test } from 'bun:test'
import '/app/components/card/composer/ns.js'

// The parts of Components::Card::Composer the script works on. Ada is in both organisations; the
// Acme roadmap uses Delivery beside its default, Simple.
const render = () => {
  const page = document.createElement('template')
  page.innerHTML = `
    <card-composer>
      <form data-target="form">
        <select data-target="place" on-change="move">
          <option value="ACME:ROAD" data-organisation-id="ACME" data-project-id="ROAD" data-workflow-id="SIMPLE" selected>Roadmap</option>
          <option value="ACME:" data-organisation-id="ACME" data-workflow-id="SIMPLE">Acme, no project</option>
          <option value="GLOBEX:" data-organisation-id="GLOBEX" data-workflow-id="KANBAN">Globex, no project</option>
        </select>
        <button type="button" data-target="expand" on-click="expand"></button>
        <textarea data-target="title" on-input="joinLines"></textarea>
        <select data-target="assignee">
          <option value="">Unassigned</option>
          <option value="ADA" data-organisation-id="ACME">You</option>
          <option value="GRACE" data-organisation-id="ACME">Grace</option>
          <option value="ADA" data-organisation-id="GLOBEX" hidden disabled>You</option>
        </select>
        <span data-target="workflowPill">
          <select data-target="workflow" on-change="show">
            <option value="">Simple</option>
            <option value="SIMPLE" data-organisation-id="ACME" data-project-ids="ROAD" data-status="To do" data-colour="blue" hidden disabled>Simple</option>
            <option value="DELIVERY" data-organisation-id="ACME" data-project-ids="ROAD" data-status="Backlog" data-colour="grey">Delivery</option>
            <option value="BUGS" data-organisation-id="ACME" data-project-ids="" data-status="New" data-colour="red" hidden disabled>Bugs</option>
            <option value="KANBAN" data-organisation-id="GLOBEX" data-project-ids="" data-status="Ideas" data-colour="teal" hidden disabled>Kanban</option>
          </select>
        </span>
        <span data-target="dot"></span><strong data-target="status"></strong>
        <button type="submit" data-target="submit">Create card</button>
      </form>
    </card-composer>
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
  beforeEach(render)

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

  test('a title pasted over several lines is one', () => {
    target('title').value = 'One \n two\nthree'
    target('title').dispatchEvent(new Event('input', { bubbles: true }))

    expect(target('title').value).toBe('One two three')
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
})
