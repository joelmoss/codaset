import { afterEach, beforeEach, describe, expect, test } from 'bun:test'
import { createEditor } from '/app/components/markdown_editor/engine.js'

let editor, root, latest

const open = async markdown => {
  root = document.createElement('div')
  document.body.append(root)
  latest = markdown
  editor = await createEditor({
    root, markdown, attributes: {}, onChange: text => { latest = text }, onSelect: () => {}
  })
}

// What the editor writes for this text once something else in it has changed, so that it is written
// afresh rather than answered as it was given.
const rewritten = async markdown => {
  await open(`${markdown}\n\nEnd`)
  editor.focus()
  editor.run('heading')
  expect(latest).toEndWith('\n\n## End')
  return latest.slice(0, -'\n\n## End'.length)
}

afterEach(async () => {
  await editor?.destroy()
  editor = null
})

describe('the Markdown it writes', () => {
  test('is what it was given, to the letter, until the text changes', async () => {
    const given = '*  odd   bullet\n*  another\n\n\n\nA __bold__ one  \nnext\n\nEnd'
    await open(given)
    editor.focus()

    editor.run('heading')
    expect(latest).not.toBe(given)
    editor.run('heading')
    expect(latest).toBe(given)
  })

  test.each([
    ['a table', '| a | b |\n| - | - |\n| 1 | 2 |'],
    ['tasks', '- [ ] one\n- [x] two'],
    ['a nested list', '1. one\n   - inner\n2. two'],
    ['code', '```ruby\nputs 1\n\n  puts 2\n```'],
    ['a quote', '> said\n>\n> twice'],
    ['a rule', 'above\n\n---\n\nbelow'],
    ['HTML, which is shown as text', 'a <br /> tag'],
    ['an image', '![A plan](https://x.test/plan.png)'],
    // Components::Markdown shows each on a line of its own.
    ['single new lines', 'one\ntwo'],
    ['a bare address', 'See https://x.test/_a_b*c?utm_source=z&d=1 for more'],
    ['an email address', 'Ask a.b@x.test today'],
    ['a site without its scheme', 'See www.x.test/a_b today'],
    ['a named link', 'See [the plan](https://x.test/a_b)']
  ])('keeps %s', async (_, markdown) => {
    expect(await rewritten(markdown)).toBe(markdown)
  })

  test('a break typed with two spaces or a backslash becomes a plain new line', async () => {
    expect(await rewritten('one  \ntwo\\\nthree')).toBe('one\ntwo\nthree')
  })

  test('is empty when there is nothing to read', async () => {
    await open('End')
    editor.setMarkdown('')

    expect(latest).toBe('')
  })
})

describe('what it shows', () => {
  test('headings two levels down, as the card page has them, with no id to clash with its own', async () => {
    await open('# Comments')

    expect(root.querySelector('h3').textContent).toBe('Comments')
    expect(root.querySelector('#comments')).toBeNull()
  })

  test('an image by its name, never loaded', async () => {
    await open('![A plan](https://x.test/plan.png)')

    expect(root.querySelector('img[src]')).toBeNull()
    expect(root.querySelector('[data-image]').textContent).toBe('A plan')
  })

  test('a task as a checkbox that ticks it', async () => {
    await open('- [ ] one\n- [x] two')
    const [one, two] = root.querySelectorAll('input[type=checkbox]')
    expect([one.checked, two.checked]).toEqual([false, true])

    one.checked = true
    one.dispatchEvent(new Event('change', { bubbles: true }))

    expect(latest).toBe('- [x] one\n- [x] two')
  })
})

describe('the commands', () => {
  beforeEach(() => open('word'))

  test.each([
    ['heading', '## word'],
    ['bullets', '- word'],
    ['numbers', '1. word'],
    ['tasks', '- [ ] word'],
    ['quote', '> word'],
    ['code_block', '```\nword\n```']
  ])('%s goes on and off', (command, markdown) => {
    editor.focus()
    editor.run(command)
    expect(latest).toBe(markdown)
    expect(editor.format()[command]).toBe(true)

    editor.run(command)
    expect(latest).toBe('word')
    expect(editor.format()[command]).toBe(false)
  })

  test('a list changes kind where it stands', () => {
    editor.focus()
    editor.run('bullets')
    editor.run('tasks')
    expect(latest).toBe('- [ ] word')
    editor.run('numbers')
    expect(latest).toBe('1. word')
  })

  test('a link that could run something is refused', () => {
    editor.focus()

    expect(editor.run('link', 'javascript:alert(1)')).toBe(false)
    expect(latest).toBe('word')
  })
})
