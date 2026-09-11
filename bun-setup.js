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
