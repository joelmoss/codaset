// Bun test preload — runs once per test process before any test file is parsed. Registers
// happy-dom so individual test files don't double-register, and so that node_modules is cached
// before Proscenium's plugin (the next preload in bunfig.toml) claims every uncached module.

import { GlobalRegistrator } from '@happy-dom/global-registrator'

GlobalRegistrator.register()

// Kanban board's ns.js reads the csrf-token meta on PATCH; harmless for other tests, so we add
// it for everyone here.
const meta = document.createElement('meta')
meta.name = 'csrf-token'
meta.content = 'TEST_TOKEN'
document.head.append(meta)

// Morphlex (app/components/sync/runtime/morph.js) reads DOM properties through the getters on the
// standard prototypes, e.g. `Object.getOwnPropertyDescriptor(Document.prototype, 'body').get`, so
// a page script cannot shadow them. happy-dom defines these five further down the chain instead,
// so the lookup comes back undefined and every morph throws. Copy each one up to where a browser
// has it. Test environment only; real browsers already match.
for (const key of ['documentElement', 'head', 'body', 'activeElement', 'implementation']) {
  if (Object.getOwnPropertyDescriptor(Document.prototype, key)?.get) continue

  for (let proto = Object.getPrototypeOf(document); proto; proto = Object.getPrototypeOf(proto)) {
    const descriptor = Object.getOwnPropertyDescriptor(proto, key)
    if (descriptor?.get) {
      Object.defineProperty(Document.prototype, key, descriptor)
      break
    }
  }
}
