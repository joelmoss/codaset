// Throwaway dashboard comparison: bun app/views/home/prototype.ts
if (process.env.NODE_ENV === 'production') throw Error('Local prototype only')
const assets = new Map([
  ['/', 'app/views/home/prototype.html'],
  ['/tokens.css', 'lib/themes/tokens.css'],
  ['/elements.css', 'lib/themes/elements.css'],
  ['/mark.svg', 'public/images/mark.svg'],
  ['/fonts/InterVariable.woff2', 'public/fonts/InterVariable.woff2']
])
Bun.serve({
  hostname: '127.0.0.1', port: 4135,
  fetch(request) {
    const file = assets.get(new URL(request.url).pathname)
    return file ? new Response(Bun.file(file)) : new Response(null, {status:404})
  }
})
