import { describe, test, expect, beforeAll, beforeEach } from 'bun:test'
import { GlobalRegistrator } from '@happy-dom/global-registrator'

beforeAll(async () => {
  GlobalRegistrator.register()
  globalThis.proscenium = { env: { RAILS_ENV: 'test' } }
  await import('./component.js')
})

// Mirrors what the Phlex template emits — the server renders disabled state on the project
// select when no org is selected, and hidden+disabled on options whose org doesn't match.
const render = ({ org = '', project = '' } = {}) => {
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
    </card-form-selectors>
  `
  return {
    org: document.querySelector('[data-target="organisation"]'),
    project: document.querySelector('[data-target="project"]')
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
