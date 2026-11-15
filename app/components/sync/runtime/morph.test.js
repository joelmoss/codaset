import { describe, test, expect, beforeEach } from 'bun:test'
import { morph, watchDirty } from '/app/components/sync/runtime/morph.js'

// happy-dom has no startViewTransition, so every morph here takes the synchronous path — which is
// also the path a browser without the API takes. The transition wrapper is checked by its absence
// not throwing.
const host = () => document.getElementById('host')

beforeEach(() => {
  document.body.innerHTML = '<div id="host"></div>'
})

describe('morph', () => {
  test('morphs children and never replaces the host', async () => {
    const before = host()
    before.innerHTML = '<p id="a">old</p>'

    await morph(before, '<p id="a">new</p>')

    // Same element object: morphStyle innerHTML is what stops <sync-stream> tearing down its own
    // socket mid-morph.
    expect(host()).toBe(before)
    expect(host().innerHTML).toBe('<p id="a">new</p>')
  })

  test('keeps the same node when ids match, so a move is a move', async () => {
    host().innerHTML = '<div id="col1"><article id="card-1">A</article></div><div id="col2"></div>'
    const card = document.getElementById('card-1')

    await morph(host(), '<div id="col1"></div><div id="col2"><article id="card-1">A</article></div>')

    // Same element instance in the new column. Without ids the morph destroys and recreates it,
    // which is what loses focus, drag state and running transitions.
    expect(document.getElementById('card-1')).toBe(card)
    expect(card.parentElement.id).toBe('col2')
  })

  test('leaves [data-sync-preserve] alone', async () => {
    host().innerHTML = '<p id="keep" data-sync-preserve>mine</p>'

    await morph(host(), '<p id="keep" data-sync-preserve>theirs</p>')

    expect(document.getElementById('keep').textContent).toBe('mine')
  })

  test('never removes an open dialog', async () => {
    host().innerHTML = '<dialog id="d" open>busy</dialog><p id="p">x</p>'

    await morph(host(), '<p id="p">y</p>')

    expect(document.getElementById('d')).not.toBeNull()
    expect(document.getElementById('p').textContent).toBe('y')
  })

  test('does not morph `open` shut on a details someone expanded', async () => {
    host().innerHTML = '<details id="d" open><summary>s</summary>body</details>'

    await morph(host(), '<details id="d"><summary>s</summary>body</details>')

    expect(document.getElementById('d').hasAttribute('open')).toBe(true)
  })

  // The drop that paints this ring is the same write that triggers the refetch morphing it in,
  // so a morph that stripped the attribute would kill the highlight on the only path it has.
  test('keeps the landed ring on a card the server does not render it on', async () => {
    host().innerHTML = '<div id="c" data-card-id="1" data-landed="true">card</div>'

    await morph(host(), '<div id="c" data-card-id="1">card</div>')

    expect(document.getElementById('c').dataset.landed).toBe('true')
  })

  // A dropdown's JS opens it by setting attributes the server always renders closed, or never
  // renders at all. The element names those attributes, and the morph leaves them alone.
  describe('[data-sync-client-attrs]', () => {
    test('keeps a listed attribute the server renders with another value', async () => {
      host().innerHTML =
        '<button id="b" aria-expanded="true" data-sync-client-attrs="aria-expanded">x</button>'

      await morph(
        host(),
        '<button id="b" aria-expanded="false" data-sync-client-attrs="aria-expanded">x</button>'
      )

      expect(document.getElementById('b').getAttribute('aria-expanded')).toBe('true')
    })

    test('keeps a listed attribute the server does not render', async () => {
      host().innerHTML = '<menu id="m" style="top: 10px" data-sync-client-attrs="style"></menu>'

      await morph(host(), '<menu id="m" data-sync-client-attrs="style"></menu>')

      expect(document.getElementById('m').getAttribute('style')).toBe('top: 10px')
    })

    test('keeps every attribute in a space-separated list', async () => {
      host().innerHTML =
        '<div id="d" aria-hidden="false" style="left: 4px" ' +
        'data-sync-client-attrs="aria-hidden style">x</div>'

      await morph(host(), '<div id="d" aria-hidden="true" data-sync-client-attrs="aria-hidden style">x</div>')

      const div = document.getElementById('d')
      expect(div.getAttribute('aria-hidden')).toBe('false')
      expect(div.getAttribute('style')).toBe('left: 4px')
    })

    test('still morphs attributes it does not list, and the content', async () => {
      host().innerHTML =
        '<button id="b" aria-expanded="true" title="old" data-sync-client-attrs="aria-expanded">old</button>'

      await morph(
        host(),
        '<button id="b" aria-expanded="false" title="new" data-sync-client-attrs="aria-expanded">new</button>'
      )

      const button = document.getElementById('b')
      expect(button.getAttribute('title')).toBe('new')
      expect(button.textContent).toBe('new')
    })

    test('does not protect an attribute on an element without the list', async () => {
      host().innerHTML = '<button id="b" aria-expanded="true">x</button>'

      await morph(host(), '<button id="b" aria-expanded="false">x</button>')

      expect(document.getElementById('b').getAttribute('aria-expanded')).toBe('false')
    })
  })

  // Morphlex's `preserveChanges`: a control whose value differs from what was rendered keeps it,
  // with or without focus and without the `data-sync-dirty` marker, as long as it has a name or id.
  test('keeps a value typed into a named field that no longer has focus', async () => {
    host().innerHTML = '<form id="f"><input id="t" name="title" value="server"></form>'
    document.getElementById('t').value = 'typed'

    await morph(host(), '<form id="f"><input id="t" name="title" value="server, updated"></form>')

    expect(document.getElementById('t').value).toBe('typed')
  })

  test('still updates a named field nobody has changed', async () => {
    host().innerHTML = '<form id="f"><input id="t" name="title" value="server"></form>'

    await morph(host(), '<form id="f"><input id="t" name="title" value="server, updated"></form>')

    expect(document.getElementById('t').value).toBe('server, updated')
  })

  test('leaves a dirty field untouched', async () => {
    host().innerHTML = '<form id="f"><input id="t" value="typed" data-sync-dirty></form>'

    await morph(host(), '<form id="f"><input id="t" value="server"></form>')

    expect(document.getElementById('t').getAttribute('value')).toBe('typed')
  })
})

describe('watchDirty', () => {
  test('marks a field on input and clears the form on submit', () => {
    host().innerHTML = '<form id="f"><input id="t"></form>'
    const stop = watchDirty(host())
    const field = document.getElementById('t')

    field.dispatchEvent(new Event('input', { bubbles: true }))
    expect(field.hasAttribute('data-sync-dirty')).toBe(true)

    document.getElementById('f').dispatchEvent(new Event('submit', { bubbles: true }))
    expect(field.hasAttribute('data-sync-dirty')).toBe(false)

    stop()
    field.dispatchEvent(new Event('input', { bubbles: true }))
    expect(field.hasAttribute('data-sync-dirty')).toBe(false)
  })

  test('a field typed into survives a morph, and stops surviving once submitted', async () => {
    host().innerHTML = '<form id="f"><input id="t" value="a"></form>'
    watchDirty(host())
    const field = document.getElementById('t')

    field.dispatchEvent(new Event('input', { bubbles: true }))
    await morph(host(), '<form id="f"><input id="t" value="server"></form>')
    expect(document.getElementById('t').getAttribute('value')).toBe('a')

    document.getElementById('f').dispatchEvent(new Event('submit', { bubbles: true }))
    await morph(host(), '<form id="f"><input id="t" value="server"></form>')
    expect(document.getElementById('t').getAttribute('value')).toBe('server')
  })
})
