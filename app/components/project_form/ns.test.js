import { afterEach, beforeEach, describe, expect, jest, mock, test } from 'bun:test'
import '/app/components/project_form/ns.js'
import { advance } from '/test/fake_clock.js'

const pause = () => advance(300)
const realFetch = globalThis.fetch

const render = (code = '') => {
  document.body.innerHTML = `
    <project-form data-suggest-url="/projects/suggested-code">
      <input name="name" data-target="name" on-input="suggest">
      <input name="code" data-target="code" on-input="typed" on-change="settled" value="${code}">
    </project-form>`
  return ['name', 'code'].map(name => document.querySelector(`[name="${name}"]`))
}

const type = (input, value) => {
  input.value = value
  input.dispatchEvent(new Event('input', { bubbles: true }))
}

describe('project-form', () => {
  beforeEach(() => {
    jest.useFakeTimers()
    globalThis.fetch = mock(async url => ({
      ok: true,
      text: async () => new URL(url, location.href).searchParams.get('name').slice(0, 4).toUpperCase()
    }))
  })
  afterEach(() => {
    globalThis.fetch = realFetch
    jest.useRealTimers()
  })

  test('the code follows the name, asking once typing stops', async () => {
    const [name, code] = render()
    type(name, 'Cod')
    type(name, 'Codaset')
    await pause()

    expect(code.value).toBe('CODA')
    expect(fetch).toHaveBeenCalledTimes(1)
  })

  test('a form sent before the new code arrives has none, not the last name’s', async () => {
    const [name, code] = render()
    type(name, 'Codaset')
    await pause()
    type(name, 'Hue')
    expect(code.value).toBe('')
  })

  test('leaves a code the person typed, until they leave it blank', async () => {
    const [name, code] = render()
    type(name, 'Codaset')
    type(code, 'CDS')
    await pause()
    expect(code.value).toBe('CDS')

    type(code, '')
    await pause()
    expect(code.value).toBe('')
    code.dispatchEvent(new Event('change', { bubbles: true }))
    await pause()
    expect(code.value).toBe('CODA')
  })

  test('leaves the code a refused form came back with', async () => {
    const [name, code] = render('TAKEN')
    type(name, 'Hue')
    await pause()
    expect(code.value).toBe('TAKEN')
  })
})
