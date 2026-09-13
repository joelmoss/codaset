// One Action Cable consumer per tab.
//
// The consumer is latched on `globalThis` rather than held in a module-level `let`. Proscenium
// bundles per entrypoint, so two sideloaded components on one page can each get their own copy of
// this module — and a module-level singleton would then be two singletons, i.e. two WebSockets,
// two ConnectionMonitors and two sets of every subscription. `Symbol.for` shares one slot across
// every copy of the module in the realm.
//
// Everything else here is @rails/actioncable (pinned 8.1.301, byte-identical to the JS the
// actioncable-8.1.3.1 gem ships). It already provides stale detection at two missed 3s server
// pings, reconnect backoff with jitter, reopen on visibilitychange, and re-subscribe-everything on
// reconnect. test/../runtime/actioncable_contract.test.js pins those behaviours so a version bump
// fails there rather than in production as "sync quietly stopped".
import { createConsumer } from '@rails/actioncable'

const CONSUMER = Symbol.for('codaset.sync.consumer')

// `createConsumer()` with no argument resolves to INTERNAL.default_mount_path ('/cable') and
// `createWebSocketURL` makes it absolute against `location`, picking wss:// on an https page. No
// meta tag and no configuration needed, as long as the server stays on the default mount path.
export function consumer() {
  globalThis[CONSUMER] ??= createConsumer()
  return globalThis[CONSUMER]
}

// Subscribes and returns the Subscription. Callers unsubscribe in disconnectedCallback — a morph
// that removes and reinserts an element must not leave the old subscription behind.
export function subscribe(params, handlers) {
  return consumer().subscriptions.create(params, handlers)
}

// Tests only: drops the latched consumer so the next `consumer()` builds a fresh one against
// whatever `adapters.WebSocket` currently is.
export function resetConsumer() {
  const existing = globalThis[CONSUMER]
  if (existing) existing.disconnect()
  delete globalThis[CONSUMER]
}
