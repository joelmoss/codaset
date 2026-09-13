// Writes the page makes itself, and the barrier that keeps them from fighting the morph.
//
// ## The barrier
//
// A drag moves the card optimistically, then PATCHes. In the window between those two, this tab's
// DOM deliberately disagrees with the server — and a signal from anyone's write lands the morph
// right on top of it, snatching the card out from under the cursor and stranding the revert's
// references on nodes no longer in the document.
//
// So a refetch waits for every pending write to settle first. Waiting rather than skipping is what
// makes it correct: the fetch that eventually runs sees the server state *after* this tab's own
// write, so one fetch converges everything. The sequencer already debounces and coalesces, so a
// burst of signals during a 400ms drag becomes exactly one fetch on the other side of the barrier.
//
// Bounded, because a write that never settles must not stall sync for the life of the tab.
//
// ## No actor id
//
// An earlier design had each tab stamp `X-Sync-Actor` so it could ignore the echo of its own
// write. That is wrong here, not merely unnecessary. A drag commits the card row and a transition
// row: the column count badges change, and the server orders each column by `created_at: :desc`
// while the optimistic move just prepends. The originating tab is precisely the one whose DOM is
// a guess — it needs the refetch more than the others do, not less.
const PENDING = Symbol.for('codaset.sync.pendingWrites')
const SETTLE_TIMEOUT_MS = 5_000

// Latched on globalThis for the same reason the Action Cable consumer is: Proscenium bundles per
// entrypoint, and the writer (<kanban-board>) and the waiter (<sync-stream>) are different ones.
function state() {
  globalThis[PENDING] ??= { count: 0, waiters: [] }
  return globalThis[PENDING]
}

// Marks a write in flight. Call `done()` in a `finally` — a throw that skipped it would hold the
// barrier closed until the timeout on every subsequent refetch.
export function beginWrite() {
  const pending = state()
  pending.count += 1
  let finished = false

  return {
    done() {
      if (finished) return
      finished = true
      pending.count -= 1
      if (pending.count > 0) return

      const waiters = pending.waiters.splice(0)
      waiters.forEach((resolve) => resolve())
    }
  }
}

export function pendingWrites() {
  return state().count
}

// Resolves once nothing is in flight, or after the timeout. Never rejects: a refetch blocked
// forever is a worse failure than a refetch that races one slow write, and the next signal brings
// another one anyway.
export function settled({ timeoutMs = SETTLE_TIMEOUT_MS } = {}) {
  const pending = state()
  if (pending.count === 0) return Promise.resolve()

  return new Promise((resolve) => {
    const timer = setTimeout(() => {
      const index = pending.waiters.indexOf(wake)
      if (index !== -1) pending.waiters.splice(index, 1)
      resolve()
    }, timeoutMs)

    function wake() {
      clearTimeout(timer)
      resolve()
    }

    pending.waiters.push(wake)
  })
}

// One place that knows how this app wants a write shaped.
//
// `Accept: text/html` because there is no JSON renderer here — application/json is a 406, and
// */* leaves respond_with unable to pick a format at all.
//
// `X-Sync-Request` tells the controller the caller is a sync client that will refetch its own
// fragment, so it can answer `204 No Content` instead of the usual 303. Without it every drag
// silently downloads a whole card page it then throws away.
//
// No `redirect: 'follow'`: with the 204 there is nothing to follow, and following was what paid
// for that download.
//
// It deliberately does NOT call `beginWrite` itself. The window a morph must not land in is the
// optimistic DOM change and its revert, which is wider than the request — releasing the barrier
// when the response arrives would let a morph in just before the revert ran. Whoever owns the
// optimistic mutation owns the barrier.
export function syncFetch(url, { method = 'POST', body, headers = {} } = {}) {
  return fetch(url, {
    method,
    body,
    credentials: 'same-origin',
    headers: {
      Accept: 'text/html',
      'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]')?.content ?? '',
      'X-Requested-With': 'XMLHttpRequest',
      'X-Sync-Request': '1',
      ...headers
    }
  })
}
