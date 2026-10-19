import { describe, expect, test } from 'bun:test'
import { buildIndex, excerpt, search } from './docs_search.js'

const sections = [
  { url: '/workroom/docs/guides/prepare-a-project#run-a-setup-script', page: 'Prepare a project',
    heading: 'Run a setup script', text: 'A setup script runs inside every new workroom.' },
  { url: '/workroom/docs/guides/prepare-a-project#set-a-run-command', page: 'Prepare a project',
    heading: 'Set a run command', text: 'A run command is what you run most, such as npm run dev.' },
  { url: '/workroom/docs/remote/boxd', page: 'boxd', heading: null,
    text: 'boxd is a cloud service that runs each workroom on a machine of its own.' },
]

describe('search', () => {
  const index = buildIndex(sections)

  test('lands on the heading that matched', () => {
    expect(search(index, 'setup script')[0].url).toBe(
      '/workroom/docs/guides/prepare-a-project#run-a-setup-script')
  })

  test('finds a page by a prefix of a word', () => {
    expect(search(index, 'clou')[0].url).toBe('/workroom/docs/remote/boxd')
  })

  test('forgives a typo', () => {
    expect(search(index, 'comand')[0].heading).toBe('Set a run command')
  })

  test('returns nothing for a blank query', () => {
    expect(search(index, '   ')).toEqual([])
  })
})

describe('excerpt', () => {
  test('starts near the first match', () => {
    const text = `${'x '.repeat(100)}needle here`
    expect(excerpt(text, ['needle'])).toStartWith('…')
    expect(excerpt(text, ['needle'])).toContain('needle here')
  })
})
