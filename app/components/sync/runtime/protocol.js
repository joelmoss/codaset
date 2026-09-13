// Pure functions over the sync wire format. No DOM, no network — everything here is a value in,
// a value out, which is why it is the one file the rest of the runtime can be tested against.
//
// Two message shapes arrive on a channel:
//
//   { type: 'heads', heads: { 'cards:org:abc': '1757000000000-0', ... } }   on subscribe
//   { type: 'Card', id: '...', operation: 'update', actor_id: '...',        on every write
//     stream: 'cards:org:abc', head: '1757000000000-7' }
//
// Note the collision: `type` is 'heads' on the first and the record's polymorphic name on the
// second (Sync::Buffer::Entry#payload builds it from `record.class.polymorphic_name`). The server
// is right to send the model name — it is the useful thing for a future DOM-ops path — so the
// branch is encoded here, once, rather than spread across callers. A model actually named `Heads`
// would break it; there isn't one, and `isHeads` is the only place that would need to change.

export const HEADS = 'heads'

export function isHeads(data) {
  return data?.type === HEADS
}

// Normalises either message into `{ stream: id }`, so the sequencer has one code path.
export function headsIn(data) {
  if (isHeads(data)) return data.heads ?? {}
  if (data?.stream) return { [data.stream]: data.head ?? null }
  return {}
}

// Redis stream ids are `<milliseconds>-<sequence>`, and both halves are numbers, so a string
// compare is wrong in a way that only shows up under load: '1757000000000-10' sorts BEFORE
// '1757000000000-2'. Ten writes inside one millisecond is an ordinary drag sequence.
//
// Both halves are compared as Numbers. The millisecond half stays exact until the year 285000,
// and the sequence half only counts entries within a single millisecond.
//
// Returns -1, 0 or 1. A null/undefined id sorts before everything, which makes "no id held yet"
// compare as older than any real id.
export function compareIds(a, b) {
  if (a === b) return 0
  if (a == null) return -1
  if (b == null) return 1

  const [aMs, aSeq] = parseId(a)
  const [bMs, bSeq] = parseId(b)

  if (aMs !== bMs) return aMs < bMs ? -1 : 1
  if (aSeq !== bSeq) return aSeq < bSeq ? -1 : 1
  return 0
}

function parseId(id) {
  const dash = String(id).indexOf('-')
  if (dash === -1) return [Number(id) || 0, 0]
  return [Number(id.slice(0, dash)) || 0, Number(id.slice(dash + 1)) || 0]
}

// A stable key for one subscription's params, used to scope leader election.
//
// Election has to be per-subscription, not per-browser. A board tab and a card tab want different
// messages, so a single browser-wide leader would hold whichever subscription it happened to need
// and leave the other tab hearing signals that were never its own — silently, because a signal for
// someone else's stream looks exactly like one for a stream you have never seen.
//
// Keying the lock on the params instead means each distinct subscription elects its own leader:
// ten board tabs share one, a card tab is its own group of one, and the two never meet.
//
// Keys are sorted, so `{ channel, id }` and `{ id, channel }` are the same subscription rather than
// two groups that each think they are alone.
export function subscriptionKey(params) {
  const source = params ?? {}
  return JSON.stringify(Object.keys(source).sort().map((key) => [key, source[key]]))
}
