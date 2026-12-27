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

// As a browser does it, with `html` beside the plain text when what was copied had some.
const paste = (text, html = '') => {
  const event = new Event('paste', { bubbles: true, cancelable: true })
  event.clipboardData = {
    files: [], items: [], types: ['text/plain', 'text/html'],
    getData: type => (type === 'text/html' ? html : text)
  }
  root.querySelector('[contenteditable=true]').dispatchEvent(event)
}
const select = (markdown, words) => {
  const start = markdown.indexOf(words)
  editor.focusAt(markdown, start, start + words.length)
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
    ['a named link', 'See [the plan](https://x.test/a_b)'],
    ['an address with brackets of its own', 'See https://x.test/Plan_(old) today'],
    ['a link shown as code', '[`https://x.test`](https://x.test)'],
    ['an address with a space in it', '[https://x.test/my file](<https://x.test/my file>)'],
    ['an address that ends in a full stop', '<https://x.test/Inc.>']
  ])('keeps %s', async (_, markdown) => {
    expect(await rewritten(markdown)).toBe(markdown)
  })

  test('a break typed with two spaces or a backslash becomes a plain new line', async () => {
    expect(await rewritten('one  \ntwo\\\nthree')).toBe('one\ntwo\nthree')
  })

  test('leaves out the spaces at the ends of a line, which would be written as codes', async () => {
    await open('')
    paste('', '<p>See <a href="https://x.test/a">https://x.test/a</a> </p><p> </p><p>one <br> two </p>')

    expect(latest).toBe('See https://x.test/a\n\none\ntwo')
  })

  test("a break in a pasted table's cell doesn't split its row", async () => {
    await open('')
    paste('', '<table><tr><th>h</th><th>i</th></tr><tr><td>a <br>b</td><td>c<br><br>d</td></tr></table>')

    expect(latest).toContain('| a b')
    expect(latest.split('\n')).toHaveLength(3)
  })

  test('a break at the end of pasted bold text goes after it', async () => {
    await open('')
    paste('', '<p><b>One<br></b>Two <i><br>three</i></p>')

    expect(latest).toBe('**One**\nTwo\n*three*')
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

  test.each(['bold', 'italic', 'strike', 'code'])('%s shows as on before anything is typed', command => {
    editor.focus()
    editor.run(command)
    expect(editor.format()[command]).toBe(true)
    editor.run(command)
    expect(editor.format()[command]).toBe(false)
  })

  test('a list waiting for its first word is something, though there is nothing to read', () => {
    editor.setMarkdown('')
    expect(editor.isUntouched()).toBe(true)

    editor.run('bullets')
    expect([latest, editor.isUntouched()]).toEqual(['', false])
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

describe('an address pasted', () => {
  test.each([
    ['over words links them', 'See the plan', 'the plan', 'See [the plan](https://new.test/b)'],
    ['over another address takes its place', 'See https://old.test/a now', 'https://old.test/a',
     'See https://new.test/b now'],
    ['over a site without its scheme does too', 'See www.old.test now', 'www.old.test',
     'See https://new.test/b now'],
    ['over an address and the space after it keeps the space', 'See https://old.test/a now',
     'https://old.test/a ', 'See https://new.test/b now'],
    ['over code is code', '```\ncurl https://old.test/a\n```', 'https://old.test/a',
     '```\ncurl https://new.test/b\n```']
  ])('%s', async (_, markdown, words, written) => {
    await open(markdown)
    select(markdown, words)
    paste('https://new.test/b')

    expect(latest).toBe(written)
  })
})

describe('the caret, given its place in the Markdown', () => {
  test('is before the full stop after a link, not past the one in its address', async () => {
    const markdown = '[Go](https://x.test).'
    await open(markdown)
    const offset = markdown.length - 1
    editor.focusAt(markdown, offset, offset)
    paste('X')

    expect(root.textContent).toBe('GoX.')
  })

  test.each([
    ['in a word', 'one t|wo', 'one tXwo'],
    ['after a mark', '**one** t|wo', '**one** tXwo'],
    ['at the end of a paragraph', 'one|\n\ntwo', 'oneX\n\ntwo'],
    ['at the start of the next', 'one\n\n|two', 'one\n\nXtwo'],
    ['at the start of a line', 'one\n|two', 'one\nXtwo'],
    ['in a list', '- one\n- t|wo', '- one\n- tXwo'],
    ['after a named link', '[a](https://x.test/b) b|c', '[a](https://x.test/b) bXc'],
    ['past letters its address has too', '[Go](https://x.test) te|st', '[Go](https://x.test) teXst'],
    ['past an image named with the same letters', '![test](https://x.test/a) te|st', '![test](https://x.test/a) teXst'],
    ['past a number the marker has too', '1. 1|0 apples', '1. 1X0 apples'],
    ['past letters the language has too', '```ruby\nru|n\n```', '```ruby\nruXn\n```'],
    ['past an email address', 'a@x.test [Go](https://x.test) te|st', 'a@x.test [Go](https://x.test) teXst'],
    ['at the end', 'one\n\ntwo|', 'one\n\ntwoX']
  ])('is %s', async (_, marked, written) => {
    const markdown = marked.replace('|', '')
    await open(markdown)
    const offset = marked.indexOf('|')
    editor.focusAt(markdown, offset, offset)
    paste('X')

    expect(latest).toBe(written)
  })
})
