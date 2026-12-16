#!/usr/bin/env node
// Sets @gadg.at's Bluesky profile: display name, description, avatar and banner
// (brand/out/, from build.mjs). Keeps the profile record's other fields.
//   GADGAT_APP_PASSWORD=… node brand/set-profile.mjs
import { readFileSync } from 'node:fs'

const DID = 'did:plc:e3khvvtmc5lyxtsnc7adkhz6'
const profile = {
  displayName: 'gadg.at',
  description: 'Say it. Your iPhone builds it. ✨\nTiny apps — gadgets — made by asking. Share them with friends, family or your book club and use them together: one list, one scoreboard, one plan. Only who you pick can see them.\nComing soon to the App Store · gadg.at',
}

const doc = await (await fetch(`https://plc.directory/${DID}`)).json()
const pds = doc.service.find((s) => s.id === '#atproto_pds').serviceEndpoint
const xrpc = async (nsid, init = {}, params) => {
  const url = new URL(`/xrpc/${nsid}`, pds)
  for (const [k, v] of Object.entries(params ?? {})) url.searchParams.set(k, v)
  const res = await fetch(url, init)
  const json = await res.json().catch(() => ({}))
  if (!res.ok && !(nsid === 'com.atproto.repo.getRecord' && res.status === 400)) throw new Error(`${nsid}: ${res.status} ${JSON.stringify(json)}`)
  return res.ok ? json : null
}

if ([...new Intl.Segmenter().segment(profile.description)].length > 256) throw new Error('description is over 256 graphemes')
const session = await xrpc('com.atproto.server.createSession', {
  method: 'POST', headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ identifier: DID, password: process.env.GADGAT_APP_PASSWORD }),
})
const auth = { authorization: `Bearer ${session.accessJwt}` }
const upload = async (file) => (await xrpc('com.atproto.repo.uploadBlob', {
  method: 'POST', headers: { ...auth, 'content-type': 'image/png' }, body: readFileSync(file),
})).blob

const existing = await xrpc('com.atproto.repo.getRecord', { headers: auth }, { repo: DID, collection: 'app.bsky.actor.profile', rkey: 'self' })
const record = {
  ...(existing?.value ?? {}),
  $type: 'app.bsky.actor.profile',
  ...profile,
  avatar: await upload('brand/out/avatar.png'),
  banner: await upload('brand/out/banner.png'),
}
const put = await xrpc('com.atproto.repo.putRecord', {
  method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
  body: JSON.stringify({ repo: DID, collection: 'app.bsky.actor.profile', rkey: 'self', record, ...(existing && { swapRecord: existing.cid }) }),
})
console.log('profile updated:', put.uri)
