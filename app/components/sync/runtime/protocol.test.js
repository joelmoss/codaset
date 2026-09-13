import { describe, test, expect } from 'bun:test'
import { headsIn, isHeads, subscriptionKey } from '/app/components/sync/runtime/protocol.js'

describe('message shapes', () => {
  test('tells the subscribe transmit from a write signal', () => {
    expect(isHeads({ type: 'heads', heads: {} })).toBe(true)
    // `type` on a signal is the record's polymorphic name, not a message kind.
    expect(isHeads({ type: 'Card', stream: 'cards:org:a', head: '1-0' })).toBe(false)
  })

  test('normalises both shapes to stream => id', () => {
    expect(headsIn({ type: 'heads', heads: { 'cards:org:a': '1-0' } })).toEqual({
      'cards:org:a': '1-0'
    })
    expect(headsIn({ type: 'Card', stream: 'cards:org:a', head: '2-0' })).toEqual({
      'cards:org:a': '2-0'
    })
    expect(headsIn({})).toEqual({})
  })
})

describe('subscriptionKey', () => {
  test('key order does not make two tabs think they are alone', () => {
    expect(subscriptionKey({ channel: 'Sync::CardChannel', id: '7' })).toBe(
      subscriptionKey({ id: '7', channel: 'Sync::CardChannel' })
    )
  })

  test('different subscriptions get different keys, which is what keeps them apart', () => {
    const board = subscriptionKey({ channel: 'Sync::BoardChannel' })
    expect(board).not.toBe(subscriptionKey({ channel: 'Sync::CardChannel', id: '7' }))
    expect(subscriptionKey({ channel: 'Sync::CardChannel', id: '7' })).not.toBe(
      subscriptionKey({ channel: 'Sync::CardChannel', id: '8' })
    )
  })

  test('missing params are a key, not a crash', () => {
    expect(subscriptionKey(undefined)).toBe(subscriptionKey({}))
  })
})
