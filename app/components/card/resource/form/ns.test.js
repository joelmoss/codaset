import { describe, test, expect, beforeEach } from 'bun:test'
import '/app/components/card/resource/form/ns.js'

// Mirrors what the Phlex template emits — hidden+disabled on options whose org doesn't match.
// Every card has an organisation, so the org select has no blank option.
const render = ({ org = 'ORG_A', project = '', assignee = '' } = {}) => {
  const optionAttrs = (optOrg) => (optOrg === org ? '' : 'hidden disabled')

  document.body.innerHTML = `
    <card-form-selectors>
      <select data-target="organisation" on-change="applyOrgFilter" name="card[organisation_id]">
        <option value="ORG_A" ${org === 'ORG_A' ? 'selected' : ''}>Acme</option>
        <option value="ORG_B" ${org === 'ORG_B' ? 'selected' : ''}>Globex</option>
      </select>
      <select data-target="project" name="card[project_id]">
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

  test('server-rendered initial state: only the selected org’s options are visible', () => {
    const { project } = render({ org: 'ORG_A' })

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

// A new card's workflow: one its project uses, or with no project one of its organisation's.
describe('card-form-selectors workflow choice', () => {
  const renderWithWorkflows = () => {
    document.body.innerHTML = `
      <card-form-selectors>
        <select data-target="organisation" on-change="applyOrgFilter">
          <option value="ORG_A" selected>Acme</option>
          <option value="ORG_B">Globex</option>
        </select>
        <select data-target="project" on-change="applyProjectFilter">
          <option value="">No project</option>
          <option value="P_A1" data-organisation-id="ORG_A">Acme One</option>
          <option value="P_B1" data-organisation-id="ORG_B">Globex One</option>
        </select>
        <select data-target="assignee"><option value="">Unassigned</option></select>
        <select data-target="workflow">
          <option value="">Default workflow</option>
          <option value="W_TRIAGE" data-organisation-id="ORG_A" data-project-ids="P_A1">
            Bug triage</option>
          <option value="W_DELIVERY" data-organisation-id="ORG_A" data-project-ids="P_A1">
            Delivery</option>
          <option value="W_SPARE" data-organisation-id="ORG_A" data-project-ids="">Spare</option>
          <option value="W_GLOBEX" data-organisation-id="ORG_B" data-project-ids="P_B1">
            Kanban</option>
        </select>
      </card-form-selectors>
    `
    return {
      org: document.querySelector('[data-target="organisation"]'),
      project: document.querySelector('[data-target="project"]'),
      workflow: document.querySelector('[data-target="workflow"]')
    }
  }

  const visibleWorkflows = (workflow) =>
    Array.from(workflow.querySelectorAll('option[data-organisation-id]'))
      .filter((o) => !o.hidden)
      .map((o) => o.value)

  beforeEach(() => {
    document.body.innerHTML = ''
  })

  test('a project offers only the workflows it uses', () => {
    const { project, workflow } = renderWithWorkflows()
    project.value = 'P_A1'
    fireChange(project)

    expect(visibleWorkflows(workflow)).toEqual(['W_TRIAGE', 'W_DELIVERY'])
  })

  test('no project offers every workflow of the organisation', () => {
    const { workflow, org } = renderWithWorkflows()
    fireChange(org)

    expect(visibleWorkflows(workflow)).toEqual(['W_TRIAGE', 'W_DELIVERY', 'W_SPARE'])
  })

  test('a choice the new project does not use falls back to its default', () => {
    const { project, workflow } = renderWithWorkflows()
    workflow.value = 'W_SPARE'
    project.value = 'P_A1'
    fireChange(project)

    expect(workflow.value).toBe('')
  })
})
