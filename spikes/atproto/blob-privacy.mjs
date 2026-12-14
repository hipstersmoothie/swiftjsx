// Blob privacy in spaces, against a local dev network (PLC + 2 PDSes).
import { TestNetworkNoAppView } from '@atproto/dev-env'
import { P256Keypair } from '@atproto/crypto'
import { createSpaceSigHeaders } from '@atproto/space'

const net = await TestNetworkNoAppView.create({ extraPdses: 1 })
const pdsA = net.pds.url, pdsB = net.extraPdses[0].url
const log = (...a) => console.log(...a)
async function xrpc(base, method, { params, body, headers = {}, raw, httpMethod } = {}) {
  const url = new URL(`/xrpc/${method}`, base)
  for (const [k, v] of Object.entries(params ?? {})) url.searchParams.set(k, v)
  const init = { method: httpMethod ?? (body !== undefined || raw ? 'POST' : 'GET'), headers: { ...headers } }
  if (raw) { init.body = raw; init.headers['content-type'] = 'application/octet-stream' }
  else if (body !== undefined) { init.body = JSON.stringify(body); init.headers['content-type'] = 'application/json' }
  const res = await fetch(url, { ...init, redirect: 'manual' })
  const type = res.headers.get('content-type') ?? ''
  const buf = Buffer.from(await res.arrayBuffer())
  const data = type.includes('json') && buf.length ? JSON.parse(buf.toString()) : buf
  return { status: res.status, data }
}
async function account(base, handle) {
  const r = await xrpc(base, 'com.atproto.server.createAccount', { body: { handle, email: `${handle}@example.com`, password: 'hunter2' } })
  if (r.status !== 200) throw new Error(JSON.stringify(r.data))
  return { did: r.data.did, base, headers: { authorization: `Bearer ${r.data.accessJwt}` } }
}
const show = (r) => r.status + ' ' + (Buffer.isBuffer(r.data) ? `${r.data.length} bytes` : JSON.stringify(r.data).slice(0, 160))
const results = []
function check(name, ok, detail) { results.push([ok, name]); log(`${ok ? 'OK  ' : 'FAIL'} ${name}: ${detail}`) }

try {
  const alice = await account(pdsA, 'alice.test')
  const bob = await account(pdsB, 'bob.test2')
  const carol = await account(pdsA, 'carol.test')
  log('alice', alice.did, 'bob', bob.did, '(on another PDS)', 'carol', carol.did)

  // 1. Upload: no record yet.
  const secret = Buffer.from('gadget bundle ' + Math.random())
  const up = await xrpc(pdsA, 'com.atproto.repo.uploadBlob', { raw: secret, headers: alice.headers })
  const blob = up.data.blob, cid = blob.ref.$link
  log('uploaded', cid)
  for (const [who, headers] of [['anyone', {}], ['bob', bob.headers], ['alice herself', alice.headers]]) {
    const r = await xrpc(pdsA, 'com.atproto.sync.getBlob', { params: { did: alice.did, cid }, headers })
    check(`public getBlob before any record (${who})`, r.status !== 200 && r.status !== 307, show(r))
  }
  const head = await xrpc(pdsA, 'com.atproto.sync.getBlob', { params: { did: alice.did, cid }, httpMethod: 'HEAD' })
  check('public getBlob HEAD before any record', head.status !== 200 && head.status !== 307, String(head.status))

  // 2. A members-only space with a record referencing the blob.
  const sp = await xrpc(pdsA, 'com.atproto.space.createSpace', { body: { spaceType: 'at.gadg.space', policy: { $type: 'com.atproto.memberspace.policy' } }, headers: alice.headers })
  const space = sp.data.space
  log('space', show(sp))
  const rec = await xrpc(pdsA, 'com.atproto.space.createRecord', { body: { space, repo: alice.did, collection: 'at.gadg.gadget', validate: false, record: { $type: 'at.gadg.gadget', name: 'Secret', bundle: blob, createdAt: new Date().toISOString() } }, headers: alice.headers })
  log('space record', show(rec))

  for (const [who, headers] of [['anyone', {}], ['bob', bob.headers]]) {
    const r = await xrpc(pdsA, 'com.atproto.sync.getBlob', { params: { did: alice.did, cid }, headers })
    check(`public getBlob after the space write (${who})`, r.status !== 200 && r.status !== 307, show(r))
  }
  const lb = await xrpc(pdsA, 'com.atproto.sync.listBlobs', { params: { did: alice.did } })
  check('public listBlobs leaves it out', !JSON.stringify(lb.data).includes(cid), show(lb))
  const lr = await xrpc(pdsA, 'com.atproto.repo.listRecords', { params: { repo: alice.did, collection: 'at.gadg.gadget' } })
  check('public listRecords has no gadget', (lr.data.records ?? []).length === 0, show(lr))
  const lc = await xrpc(pdsA, 'com.atproto.sync.getRepo', { params: { did: alice.did } })
  check('public repo export (CAR) has no trace of the blob', lc.status === 200 && !lc.data.toString('latin1').includes('Secret'), `${lc.status}, ${lc.data.length} bytes`)

  // 3. The owner reads it through the space.
  const own = await xrpc(pdsA, 'com.atproto.space.getBlob', { params: { space, repo: alice.did, cid }, headers: alice.headers })
  check('space getBlob as the owner', own.status === 200 && Buffer.compare(own.data, secret) === 0, show(own))
  const anon = await xrpc(pdsA, 'com.atproto.space.getBlob', { params: { space, repo: alice.did, cid } })
  check('space getBlob without auth is refused', anon.status !== 200, show(anon))
  const asBob = await xrpc(pdsA, 'com.atproto.space.getBlob', { params: { space, repo: alice.did, cid }, headers: bob.headers })
  check('space getBlob with a non-member session is refused', asBob.status !== 200, show(asBob))

  // 4. A member reads it: delegation token from their own PDS → credential from the space host.
  const pm = await xrpc(pdsA, 'com.atproto.memberspace.putMembers', { body: { space, members: [{ did: bob.did, read: true, write: false }] }, headers: alice.headers })
  log('putMembers', show(pm))
  async function credential(actor, target = space) {
    const tok = await xrpc(actor.base, 'com.atproto.space.getDelegationToken', { params: { space: target }, headers: actor.headers })
    const key = await P256Keypair.create()
    const auth = await xrpc(pdsA, 'com.atproto.space.authorizeSpaceSync', { body: { space: target, credentialKey: key.did(), delegationToken: tok.data.token } })
    return { auth, key }
  }
  const { auth: bobAuth, key: bobKey } = await credential(bob)
  check('member gets a credential', bobAuth.status === 200, show(bobAuth))
  if (bobAuth.status === 200) {
    const { headers } = await createSpaceSigHeaders({ authorization: `Atproto-Space-Credential ${bobAuth.data.credential}`, audience: alice.did, keypair: bobKey })
    const r = await xrpc(pdsA, 'com.atproto.space.getBlob', { params: { space, repo: alice.did, cid }, headers })
    check('member reads the blob with the credential', r.status === 200 && Buffer.compare(r.data, secret) === 0, show(r))
    const g = await xrpc(pdsA, 'com.atproto.space.getRecord', { params: { space, repo: alice.did, collection: 'at.gadg.gadget', rkey: rec.data.uri.split('/').pop() }, headers })
    log('(getRecord with a credential needs a MAC request:', show(g), '; listRecords does not)')
    const unsigned = await xrpc(pdsA, 'com.atproto.space.getBlob', { params: { space, repo: alice.did, cid }, headers: { authorization: `Atproto-Space-Credential ${bobAuth.data.credential}` } })
    check('the credential without its signature is refused', unsigned.status !== 200, show(unsigned))
    const ls = await xrpc(pdsA, 'com.atproto.space.listRecords', { params: { space, repo: alice.did, collection: 'at.gadg.gadget' }, headers })
    check('member lists the records', ls.status === 200, show(ls))
  }
  const { auth: carolAuth } = await credential(carol)
  check('a non-member gets no credential', carolAuth.status !== 200, show(carolAuth))

  // 4b. An inbox: anyone may write, only the owner reads (access requests, "shared with you").
  const ib = await xrpc(pdsA, 'com.atproto.space.createSpace', { body: { spaceType: 'at.gadg.inbox', skey: 'self', policy: { $type: 'com.atproto.memberspace.policy', publicWrite: true } }, headers: alice.headers })
  const inbox = ib.data.space
  log('inbox', show(ib))
  const note = await xrpc(pdsB, 'com.atproto.space.createRecord', { body: { space: inbox, repo: bob.did, collection: 'at.gadg.notice', validate: false, record: { $type: 'at.gadg.notice', kind: 'accessRequest', space, createdAt: new Date().toISOString() } }, headers: bob.headers })
  check('a non-member writes a notice into the inbox (from their own PDS)', note.status === 200, show(note))
  await new Promise((r) => setTimeout(r, 500))
  const own2 = await credential(alice, inbox)
  check('the owner gets a credential for her inbox', own2.auth.status === 200, show(own2.auth))
  if (own2.auth.status === 200) {
    const sig = async (aud) => (await createSpaceSigHeaders({ authorization: `Atproto-Space-Credential ${own2.auth.data.credential}`, audience: aud, keypair: own2.key })).headers
    const w = await xrpc(pdsA, 'com.atproto.space.listWriters', { params: { space: inbox }, headers: await sig(alice.did) })
    check('the owner lists the inbox writers', w.status === 200 && JSON.stringify(w.data).includes(bob.did), show(w))
    const n = await xrpc(pdsB, 'com.atproto.space.listRecords', { params: { space: inbox, repo: bob.did, collection: 'at.gadg.notice' }, headers: await sig(bob.did) })
    check("the owner reads the notice from the writer's PDS", n.status === 200 && JSON.stringify(n.data).includes('accessRequest'), show(n))
  }
  const peek = await credential(carol, inbox)
  check('someone else gets no credential for the inbox', peek.auth.status !== 200, show(peek.auth))
  const bobPeek = await credential(bob, inbox)
  check('a writer gets no credential to read the inbox', bobPeek.auth.status !== 200, show(bobPeek.auth))

  // 5. Removing the member.
  const rm = await xrpc(pdsA, 'com.atproto.memberspace.removeMembers', { body: { space, dids: [bob.did] }, headers: alice.headers })
  log('removeMembers', show(rm))
  const { auth: again } = await credential(bob)
  check('a removed member gets no new credential', again.status !== 200, show(again))
} catch (e) {
  console.error('probe failed:', e)
  results.push([false, 'probe ran'])
} finally {
  await net.close()
  const failed = results.filter(([ok]) => !ok)
  log(`\n${results.length - failed.length}/${results.length} checks passed`)
  process.exit(failed.length ? 1 : 0)
}
