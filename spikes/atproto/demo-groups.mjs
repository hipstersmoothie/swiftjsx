// A demo atmosphere group on the local dev network (dev-network.mjs must be running), for
// trying groups in the host app. The local PDS isn't a group host, so an account stands in
// for the group: it makes the group's spaces with the baseline member policy and writes its
// profile the way the reference host does (fyi.opensocial.profile, with a banner). Alice and
// Bob are members, Bob an admin; gadg.at's space is set up in it.
//
//   node demo-groups.mjs [network base] [banner.png] [avatar.png]
//   (default http://127.0.0.1:2585; pictures optional)
import { readFileSync } from 'node:fs'

const base = process.argv[2] ?? 'http://127.0.0.1:2585'
const [bannerPath, avatarPath] = process.argv.slice(3)
const config = await (await fetch(`${base}/config`)).json()
const [alice, bob] = config.accounts

async function xrpc(pds, method, { token, body, query, bytes, mime } = {}) {
  const url = new URL(`/xrpc/${method}`, pds)
  for (const [k, v] of Object.entries(query ?? {})) url.searchParams.set(k, v)
  const headers = {}
  if (token) headers.authorization = `Bearer ${token}`
  if (body) headers['content-type'] = 'application/json'
  if (bytes) headers['content-type'] = mime
  const res = await fetch(url, { method: body || bytes ? 'POST' : 'GET', headers, body: body ? JSON.stringify(body) : bytes })
  const text = await res.text()
  const json = text ? JSON.parse(text) : {}
  if (!res.ok) throw Object.assign(new Error(`${method}: ${res.status} ${text}`), { name: json.error })
  return json
}

async function session(account) {
  const out = await xrpc(account.pds, 'com.atproto.server.createSession', { body: { identifier: account.handle, password: account.password } })
  return { ...account, token: out.accessJwt }
}

// The group's account (made once).
const handle = 'bookclub.test'
const password = 'hunter2-bookclub'
const pds = config.pdses[0]
try {
  await xrpc(pds, 'com.atproto.server.createAccount', { body: { handle, email: 'bookclub@example.com', password } })
} catch (e) {
  if (!/already taken|HandleNotAvailable/.test(e.message)) throw e
}
const group = await session({ handle, password, pds })
const did = (await xrpc(pds, 'com.atproto.identity.resolveHandle', { query: { handle } })).did

async function space(type) {
  try {
    await xrpc(pds, 'com.atproto.space.createSpace', { token: group.token, body: { spaceType: type, skey: 'self', policy: { $type: 'com.atproto.memberspace.policy' } } })
  } catch (e) {
    if (e.name !== 'SpaceAlreadyExists') throw e
  }
  return `at:space/${did}/${type}/self`
}
const meta = await space('fyi.opensocial.meta')
const members = await space('fyi.opensocial.members')
const gadgets = await space('at.gadg.space')
for (const [s, write] of [[meta, false], [members, true], [gadgets, true]]) {
  await xrpc(pds, 'com.atproto.memberspace.putMembers', {
    token: group.token, body: { space: s, members: [alice.did, bob.did].map((d) => ({ did: d, read: true, write })) },
  })
}

const blob = async (path) => path && (await xrpc(pds, 'com.atproto.repo.uploadBlob', { token: group.token, bytes: readFileSync(path), mime: 'image/png' })).blob
const put = (token, repo, s, collection, rkey, record) =>
  xrpc(repo === did ? pds : config.accounts.find((a) => a.did === repo).pds, 'com.atproto.space.putRecord', {
    token, body: { space: s, repo, collection, rkey, record: { $type: collection, ...record }, validate: false },
  })
const now = new Date().toISOString()
const profile = {
  displayName: 'Tuesday Night Book Club',
  description: 'One novel a month, read slowly, argued about over tea. We meet the last Tuesday of every month.',
  joinPolicy: 'invite',
  topics: [{ topic: 'books' }, { topic: 'literary fiction' }, { topic: 'tea' }],
  location: { $type: 'community.lexicon.location.address', locality: 'Portland', region: 'OR', country: 'US' },
  online: true,
  url: 'https://example.com/bookclub',
  createdAt: now,
}
const banner = await blob(bannerPath)
const avatar = await blob(avatarPath)
if (banner) profile.banner = banner
if (avatar) profile.avatar = avatar
await put(group.token, did, meta, 'fyi.opensocial.profile', 'self', profile)
await put(group.token, did, members, 'fyi.opensocial.membership', alice.did, { roles: ['member'], createdAt: now })
await put(group.token, did, members, 'fyi.opensocial.membership', bob.did, { roles: ['admin', 'member'], createdAt: now })
for (const member of [alice, bob]) {
  const s = await session(member)
  await put(s.token, member.did, members, 'fyi.opensocial.acceptance', 'self', { createdAt: now })
}
console.log(JSON.stringify({ group: did, handle, meta, members, gadgets }))
