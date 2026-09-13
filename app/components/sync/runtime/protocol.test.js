import { describe, test, expect } from 'bun:test'
import { compareIds, headsIn, isHeads , subscriptionKey } from '/app/components/sync/runtime/protocol.js'

describe('compareIds', () => {
  test('orders by sequence numerically, not lexically', () => {
    // The reason this function exists. A string compare puts '-10' before '-2', and ten writes
    // inside one millisecond is an ordinary drag sequence.
    expect('1757000000000-10' < '1757000000000-2').toBe(true)
    expect(compareIds('1757000000000-10', '1757000000000-2')).toBe(1)
  })

  test('orders by millisecond first', () => {
    expect(compareIds('1757000000001-0', '1757000000000-99')).toBe(1)
    expect(compareIds('1757000000000-99', '1757000000001-0')).toBe(-1)
  })

  test('equal ids compare equal', () => {
    expect(compareIds('1757000000000-7', '1757000000000-7')).toBe(0)
  })

  test('a missing id sorts before every real one', () => {
    expect(compareIds(null, '1757000000000-0')).toBe(-1)
    expect(compareIds('1757000000000-0', undefined)).toBe(1)
    expect(compareIds(null, null)).toBe(0)
  })
})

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
