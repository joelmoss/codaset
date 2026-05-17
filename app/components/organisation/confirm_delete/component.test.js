import { describe, test, expect, beforeAll, beforeEach } from 'bun:test'

beforeAll(async () => {
  await import('./component.js')
})

const render = ({ expectedName = 'Acme' } = {}) => {
  document.body.innerHTML = `
    <organisation-confirm-delete data-expected-name="${expectedName}">
      <form action="/organisations/abc" method="post">
        <input type="text" data-target="input" on-input="toggle">
        <input type="submit" data-target="submit" value="Delete organisation" disabled>
      </form>
    </organisation-confirm-delete>
  `
  return {
    input: document.querySelector('[data-target="input"]'),
    submit: document.querySelector('[data-target="submit"]')
  }
}

const type = (el, value) => {
  el.value = value
  el.dispatchEvent(new Event('input', { bubbles: true }))
}

describe('organisation-confirm-delete', () => {
  beforeEach(() => {
    document.body.innerHTML = ''
  })

  test('submit starts disabled', () => {
    const { submit } = render()
    expect(submit.disabled).toBe(true)
  })

  test('submit enables when typed value matches expected name exactly', () => {
    const { input, submit } = render({ expectedName: 'Acme' })

    type(input, 'Acme')

    expect(submit.disabled).toBe(false)
  })

  test('submit stays disabled for partial matches', () => {
    const { input, submit } = render({ expectedName: 'Acme' })

    type(input, 'Acm')

    expect(submit.disabled).toBe(true)
  })

  test('submit re-disables when the value diverges after a match', () => {
    const { input, submit } = render({ expectedName: 'Acme' })

    type(input, 'Acme')
    expect(submit.disabled).toBe(false)

    type(input, 'Acme ')
    expect(submit.disabled).toBe(true)
  })

  test('match is case-sensitive', () => {
    const { input, submit } = render({ expectedName: 'Acme' })

    type(input, 'acme')

    expect(submit.disabled).toBe(true)
  })
})
