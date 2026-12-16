#!/usr/bin/env node
// Publishes lexicons/at/gadg/*.json as com.atproto.lexicon.schema records in the
// @gadg.at account (did:plc:e3khvvtmc5lyxtsnc7adkhz6), rkey = the NSID. Resolution
// also needs the DNS TXT record `_lexicon.gadg.at` = `did=<that DID>`.
//
//   GADGAT_APP_PASSWORD=xxxx-xxxx-xxxx-xxxx node lexicons/publish.mjs [--dry-run]
//
// Unchanged schemas are skipped, so it's safe to run after every lexicon edit.
import { readdirSync, readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const DID = 'did:plc:e3khvvtmc5lyxtsnc7adkhz6'
const dir = join(dirname(fileURLToPath(import.meta.url)), 'at', 'gadg')
const dryRun = process.argv.includes('--dry-run')

const docs = readdirSync(dir).filter((f) => f.endsWith('.json')).sort()
  .map((f) => JSON.parse(readFileSync(join(dir, f), 'utf8')))
for (const doc of docs) {
  if (doc.lexicon !== 1 || !doc.id?.startsWith('at.gadg.')) throw new Error(`not an at.gadg lexicon: ${doc.id}`)
}

const plc = await (await fetch(`https://plc.directory/${DID}`)).json()
const pds = plc.service.find((s) => s.id === '#atproto_pds').serviceEndpoint

async function xrpc(method, nsid, { body, params, token } = {}) {
  const url = new URL(`/xrpc/${nsid}`, pds)
  for (const [k, v] of Object.entries(params ?? {})) url.searchParams.set(k, v)
  const res = await fetch(url, {
    method,
    headers: { ...(body && { 'content-type': 'application/json' }), ...(token && { authorization: `Bearer ${token}` }) },
    body: body && JSON.stringify(body),
  })
  const json = await res.json().catch(() => ({}))
  return { ok: res.ok, status: res.status, json }
}

// The PDS stores records as DAG-CBOR, which reorders keys, so compare canonically.
const canonical = (v) => Array.isArray(v) ? v.map(canonical)
  : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, canonical(v[k])])) : v
const same = (a, b) => JSON.stringify(canonical(a)) === JSON.stringify(canonical(b))
let token
for (const doc of docs) {
  const existing = await xrpc('GET', 'com.atproto.repo.getRecord', {
    params: { repo: DID, collection: 'com.atproto.lexicon.schema', rkey: doc.id },
  })
  const record = { $type: 'com.atproto.lexicon.schema', ...doc }
  if (existing.ok && same(existing.json.value, record)) {
    console.log(`  unchanged  ${doc.id}`)
    continue
  }
  if (dryRun) {
    console.log(`  would put  ${doc.id}`)
    continue
  }
  if (!token) {
    const password = process.env.GADGAT_APP_PASSWORD
    if (!password) throw new Error('GADGAT_APP_PASSWORD is not set')
    const session = await xrpc('POST', 'com.atproto.server.createSession', { body: { identifier: DID, password } })
    if (!session.ok) throw new Error(`sign-in failed: ${session.status} ${JSON.stringify(session.json)}`)
    token = session.json.accessJwt
  }
  const put = await xrpc('POST', 'com.atproto.repo.putRecord', {
    token,
    body: { repo: DID, collection: 'com.atproto.lexicon.schema', rkey: doc.id, record, validate: false },
  })
  if (!put.ok) throw new Error(`${doc.id}: ${put.status} ${JSON.stringify(put.json)}`)
  console.log(`  published  ${doc.id}  ${put.json.uri}`)
}
