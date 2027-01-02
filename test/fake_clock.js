// Moves Bun's fake clock along, letting promises, fetches and messages land on the way as they
// would in real time. For a test that has called `jest.useFakeTimers()`.

import { jest } from 'bun:test'

// Small enough that work one timer starts can set another inside the same wait.
const STEP_MS = 5

// Bun fakes setTimeout and Bun.sleep, so awaiting either would hang. setImmediate stays real, and
// turning the event loop is what delivers a BroadcastChannel message.
const turn = () => new Promise((resolve) => setImmediate(resolve))

export async function advance(ms = 0) {
  await turn()
  for (let left = ms; left > 0; left -= STEP_MS) {
    jest.advanceTimersByTime(Math.min(STEP_MS, left))
    await turn()
  }
}
