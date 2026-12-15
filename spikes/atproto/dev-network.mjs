// A local atproto network for gadg.at's Swift tests: PLC and two PDSes, three accounts,
// and a stand-in for the browser in OAuth logins. Nothing leaves this machine.
//
//   node dev-network.mjs [port]      (default 2585; Ctrl-C to stop)
//   GADGAT_DEV_NETWORK=http://127.0.0.1:2585 swift test --filter Atproto
//
// GET  /config     → { plc, pdses: [url], accounts: [{ handle, did, password, pds }] }
// POST /authorize  { url, identifier, password } → { redirect }: opens the authorize page,
//                  signs in and consents as a person would, and returns where the PDS sends
//                  the browser (the client's redirect URI with the code).
import { createServer } from 'node:http'
import { readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { request } from 'undici'

// The PDS sets its sign-in cookies `Secure`, and Safari won't keep those from plain-http
// localhost, so the real sign-in page (Host's UI test, the browser sheet in the simulator)
// fails with "Missing CSRF header". Real PDSes are HTTPS; for this local network only,
// drop the flag in the installed copy before it loads.
for (const [file, from, to] of [
  ['router/assets/csrf.js', 'secure: true,', 'secure: false,'],
  ['device/device-manager.js', 'secure: this.options.cookie.secure !== false,', 'secure: false,'],
]) {
  const path = fileURLToPath(new URL(`node_modules/@atproto/oauth-provider/dist/${file}`, import.meta.url))
  const text = readFileSync(path, 'utf8')
  if (text.includes(from)) writeFileSync(path, text.replace(from, to))
}
const { TestNetworkNoAppView } = await import('@atproto/dev-env')

const port = Number(process.argv[2] ?? 2585)
const net = await TestNetworkNoAppView.create({ extraPdses: 1 })
const pdses = [net.pds.url, net.extraPdses[0].url]

async function createAccount(pds, handle) {
  const password = 'hunter2-' + handle
  const res = await fetch(new URL('/xrpc/com.atproto.server.createAccount', pds), {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ handle, email: `${handle}@example.com`, password }),
  })
  const body = await res.json()
  if (!res.ok) throw new Error(JSON.stringify(body))
  return { handle, did: body.did, password, pds }
}
const accounts = [
  await createAccount(pdses[0], 'alice.test'),
  await createAccount(pdses[1], 'bob.test2'),
  await createAccount(pdses[0], 'carol.test'),
]

// The browser: cookies kept per login, CSRF token echoed, fetch-metadata headers set as a
// same-origin page would (undici, since fetch() won't send sec-fetch-*).
async function authorize({ url, identifier, password }) {
  const page = new URL(url)
  const jar = new Map()
  const keep = (headers) => {
    const set = headers['set-cookie']
    for (const c of [set ?? []].flat()) {
      const [pair] = c.split(';')
      const i = pair.indexOf('=')
      jar.set(pair.slice(0, i), pair.slice(i + 1))
    }
  }
  const cookie = () => [...jar].map(([k, v]) => `${k}=${v}`).join('; ')
  // Follow redirects as a browser would (the provider bounces through cookie checks).
  let at = page, nav, html
  for (let hops = 0; hops < 5; hops++) {
    nav = await request(at, {
      headers: { 'sec-fetch-mode': 'navigate', 'sec-fetch-site': hops ? 'same-origin' : 'none', 'sec-fetch-dest': 'document', accept: 'text/html', cookie: cookie() },
    })
    keep(nav.headers)
    html = await nav.body.text()
    if (nav.statusCode < 300 || nav.statusCode >= 400) break
    const next = new URL(nav.headers.location, at)
    // Leaving the provider: that's the client's redirect URI (an error, or no sign-in needed).
    if (next.origin !== page.origin) return { redirect: next.href }
    at = next
  }
  if (nav.statusCode !== 200) throw new Error(`authorize page: ${nav.statusCode} ${nav.headers.location ?? ''} ${html.slice(0, 300)}`)
  async function api(path, body) {
    const res = await request(`${at.origin}/@atproto/oauth-provider/~api${path}`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'sec-fetch-mode': 'same-origin',
        'sec-fetch-site': 'same-origin',
        'sec-fetch-dest': 'empty',
        origin: at.origin,
        referer: at.href,
        'x-csrf-token': jar.get('csrf-token') ?? '',
        cookie: cookie(),
      },
      body: JSON.stringify(body),
    })
    keep(res.headers)
    const json = await res.body.json()
    if (res.statusCode !== 200) throw new Error(`${path}: ${res.statusCode} ${JSON.stringify(json)}`)
    return json
  }
  const signedIn = await api('/sign-in', { locale: 'en', identifier, password, remember: true })
  const did = signedIn.account?.sub ?? signedIn.account?.did
  const consent = await api('/consent', { did })
  return { redirect: consent.url }
}

const server = createServer(async (req, res) => {
  const send = (status, body) => {
    res.writeHead(status, { 'content-type': 'application/json' })
    res.end(JSON.stringify(body))
  }
  try {
    if (req.method === 'GET' && req.url === '/config') {
      return send(200, { plc: net.plc.url, pdses, accounts })
    }
    if (req.method === 'POST' && req.url === '/authorize') {
      let text = ''
      for await (const chunk of req) text += chunk
      return send(200, await authorize(JSON.parse(text)))
    }
    send(404, { error: 'not found' })
  } catch (err) {
    send(500, { error: String(err?.message ?? err) })
  }
})
server.listen(port, '127.0.0.1', () => {
  console.log(`dev network: http://127.0.0.1:${port}  (PLC ${net.plc.url}, PDSes ${pdses.join(', ')})`)
  for (const a of accounts) console.log(`  ${a.handle}  ${a.did}  on ${a.pds}`)
})
const stop = async () => {
  server.close()
  await net.close()
  process.exit(0)
}
process.on('SIGINT', stop)
process.on('SIGTERM', stop)
