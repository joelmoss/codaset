// Bun test preload — runs once per test process before any test file is parsed.
// Centralises happy-dom registration and the proscenium env stub so individual
// test files don't double-register and don't need to repeat boilerplate.

import { GlobalRegistrator } from '@happy-dom/global-registrator'

GlobalRegistrator.register()

// proscenium-ui's web_component.js reads `proscenium.env.RAILS_ENV` at module
// load to gate debug logging; the stub must be in place before any component
// import resolves.
globalThis.proscenium = { env: { RAILS_ENV: 'test' } }

// Kanban board's component.js reads the csrf-token meta on PATCH; harmless for
// other tests, so we add it for everyone here.
const meta = document.createElement('meta')
meta.name = 'csrf-token'
meta.content = 'TEST_TOKEN'
document.head.append(meta)
