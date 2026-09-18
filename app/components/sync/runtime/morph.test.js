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

    // Same element instance in the new column. Without ids Idiomorph destroys and recreates it,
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
