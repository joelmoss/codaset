import { describe, test, expect, beforeEach } from 'bun:test'
import '/app/components/card/resource/form/ns.js'

// Mirrors what the Phlex template emits — the server renders disabled state on the project
// select when no org is selected, and hidden+disabled on options whose org doesn't match.
const render = ({ org = '', project = '', assignee = '' } = {}) => {
  const projectDisabledAttr = org === '' ? 'disabled' : ''
  const optionAttrs = (optOrg) =>
    org !== '' && optOrg === org ? '' : 'hidden disabled'

  document.body.innerHTML = `
    <card-form-selectors>
      <select data-target="organisation" on-change="applyOrgFilter" name="card[organisation_id]">
        <option value="" ${org === '' ? 'selected' : ''}>No organisation</option>
        <option value="ORG_A" ${org === 'ORG_A' ? 'selected' : ''}>Acme</option>
        <option value="ORG_B" ${org === 'ORG_B' ? 'selected' : ''}>Globex</option>
      </select>
      <select data-target="project" name="card[project_id]" ${projectDisabledAttr}>
        <option value="" ${project === '' ? 'selected' : ''}>No project</option>
        <option value="P_A1" data-organisation-id="ORG_A" ${optionAttrs('ORG_A')}
                ${project === 'P_A1' ? 'selected' : ''}>Acme One</option>
        <option value="P_A2" data-organisation-id="ORG_A" ${optionAttrs('ORG_A')}
                ${project === 'P_A2' ? 'selected' : ''}>Acme Two</option>
        <option value="P_B1" data-organisation-id="ORG_B" ${optionAttrs('ORG_B')}
                ${project === 'P_B1' ? 'selected' : ''}>Globex One</option>
      </select>
      <select data-target="assignee" name="card[assignee_id]">
        <option value="" ${assignee === '' ? 'selected' : ''}>Unassigned</option>
        <option value="U_A1" data-organisation-id="ORG_A" ${optionAttrs('ORG_A')}
                ${assignee === 'U_A1' ? 'selected' : ''}>ada@acme.test</option>
        <option value="U_B1" data-organisation-id="ORG_B" ${optionAttrs('ORG_B')}
                ${assignee === 'U_B1' ? 'selected' : ''}>grace@globex.test</option>
      </select>
    </card-form-selectors>
  `
  return {
    org: document.querySelector('[data-target="organisation"]'),
    project: document.querySelector('[data-target="project"]'),
    assignee: document.querySelector('[data-target="assignee"]')
  }
}

const fireChange = (el) => el.dispatchEvent(new Event('change', { bubbles: true }))

const visibleProjectOptions = (project) =>
  Array.from(project.querySelectorAll('option[data-organisation-id]'))
    .filter((o) => !o.hidden)
    .map((o) => o.value)

describe('card-form-selectors', () => {
  beforeEach(() => {
    document.body.innerHTML = ''
  })

  test('server-rendered initial state: no org -> project disabled, no options visible', () => {
    const { project } = render()

    expect(project.disabled).toBe(true)
    expect(visibleProjectOptions(project)).toEqual([])
  })

  test('server-rendered initial state: org pre-selected -> only that org’s options visible', () => {
    const { project } = render({ org: 'ORG_A' })

    expect(project.disabled).toBe(false)
    expect(visibleProjectOptions(project)).toEqual(['P_A1', 'P_A2'])
  })

  test('changing org updates the visible project options and resets a now-invalid choice', () => {
    const { org, project } = render({ org: 'ORG_A', project: 'P_A1' })

    expect(project.value).toBe('P_A1')

    org.value = 'ORG_B'
    fireChange(org)

    expect(visibleProjectOptions(project)).toEqual(['P_B1'])
    // P_A1 belongs to ORG_A, so switching to ORG_B must clear it.
    expect(project.value).toBe('')
  })

  test('clearing org disables project select and clears any selection', () => {
    const { org, project } = render({ org: 'ORG_A', project: 'P_A2' })

    org.value = ''
    fireChange(org)

    expect(project.disabled).toBe(true)
    expect(project.value).toBe('')
    expect(visibleProjectOptions(project)).toEqual([])
  })

  test('keeps the selected project when it still belongs to the chosen org', () => {
    const { org, project } = render({ org: 'ORG_A', project: 'P_A1' })

    // Re-fire change to the same org; selection must survive.
    org.value = 'ORG_A'
    fireChange(org)

    expect(project.value).toBe('P_A1')
  })
})

test('switching organisation re-filters the assignee list', () => {
  const { org, assignee } = render({ org: 'ORG_A', assignee: 'U_A1' })

  org.value = 'ORG_B'
  fireChange(org)

  const acme = assignee.querySelector('[value="U_A1"]')
  const globex = assignee.querySelector('[value="U_B1"]')

  expect(acme.hidden).toBe(true)
  expect(globex.hidden).toBe(false)
  expect(assignee.value).toBe('')
})

// An orphan card may be assigned to anyone — Card's assignee validation only constrains a card
// that has an organisation. So clearing the org opens the list rather than disabling it, which is
// the opposite of what the project select does.
test('clearing the organisation opens the assignee list rather than disabling it', () => {
  const { org, assignee, project } = render({ org: 'ORG_A', assignee: 'U_A1' })

  org.value = ''
  fireChange(org)

  expect(assignee.disabled).toBe(false)
  expect(assignee.querySelector('[value="U_A1"]').hidden).toBe(false)
  expect(project.disabled).toBe(true)
})
