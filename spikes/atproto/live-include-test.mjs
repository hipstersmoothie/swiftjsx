#!/usr/bin/env node
// One live sign-in with the permission set include:at.gadg.access, through the test
// client https://gadg.at/oauth/test-client-metadata.json (a web client whose callback
// page does nothing), to see what a real PDS grants for it.
//
//   node live-include-test.mjs start <handle>       → prints the sign-in URL
//   node live-include-test.mjs finish <callback URL> → the granted scope, one read-only
//                                                       space call, then revokes the token
//
// State (PKCE verifier, DPoP key) is kept between the two in $TMPDIR. Nothing is written
// to the account. No dependencies: PAR, PKCE and DPoP with node:crypto.
import crypto from 'node:crypto'
import { readFileSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const CLIENT_ID = 'https://gadg.at/oauth/test-client-metadata.json'
const REDIRECT = 'https://gadg.at/oauth/test-callback.html'
const STATE_FILE = join(tmpdir(), 'gadgat-live-include-test.json')
const b64u = (buf) => Buffer.from(buf).toString('base64url')
const sha256 = (s) => crypto.createHash('sha256').update(s).digest()

async function json(url, init) {
  const res = await fetch(url, init)
  const body = await res.json().catch(() => ({}))
  return { res, body }
}

function dpopProof(key, jwk, htm, htu, { nonce, ath } = {}) {
  const header = { typ: 'dpop+jwt', alg: 'ES256', jwk }
  const payload = { jti: crypto.randomUUID(), htm, htu, iat: Math.floor(Date.now() / 1000), ...(nonce && { nonce }), ...(ath && { ath }) }
  const input = `${b64u(JSON.stringify(header))}.${b64u(JSON.stringify(payload))}`
  const sig = crypto.sign('sha256', Buffer.from(input), { key, dsaEncoding: 'ieee-p1363' })
  return `${input}.${b64u(sig)}`
}

// A DPoP request, retried once with the server's nonce.
async function dpopFetch(state, key, method, url, { form, token } = {}) {
  const htu = url.split('?')[0]
  for (let attempt = 0; attempt < 2; attempt++) {
    const headers = { DPoP: dpopProof(key, state.jwk, method, htu, { nonce: state.nonce, ath: token && b64u(sha256(token)) }) }
    if (form) headers['content-type'] = 'application/x-www-form-urlencoded'
    if (token) headers.authorization = `DPoP ${token}`
    const { res, body } = await json(url, { method, headers, body: form && new URLSearchParams(form) })
    const nonce = res.headers.get('dpop-nonce')
    if (nonce) state.nonce = nonce
    const wantsNonce = body.error === 'use_dpop_nonce' || (res.status === 401 && (res.headers.get('www-authenticate') ?? '').includes('use_dpop_nonce'))
    if (!wantsNonce) return { res, body }
  }
  throw new Error(`no DPoP nonce accepted at ${url}`)
}

async function resolve(handle) {
  const { body: { did } } = await json(`https://public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle?handle=${handle}`)
  const { body: doc } = await json(`https://plc.directory/${did}`)
  const pds = doc.service.find((s) => s.id === '#atproto_pds').serviceEndpoint
  const { body: pr } = await json(`${pds}/.well-known/oauth-protected-resource`)
  const { body: as } = await json(`${pr.authorization_servers[0]}/.well-known/oauth-authorization-server`)
  return { did, pds, as }
}

const [cmd, arg] = process.argv.slice(2)
if (cmd === 'start') {
  const { did, pds, as } = await resolve(arg)
  const { body: meta } = await json(CLIENT_ID)
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' })
  const { kty, crv, x, y } = publicKey.export({ format: 'jwk' })
  const verifier = b64u(crypto.randomBytes(32))
  const state = { did, pds, as, verifier, jwk: { kty, crv, x, y }, priv: privateKey.export({ format: 'jwk' }), scope: meta.scope, st: b64u(crypto.randomBytes(16)) }
  const { res, body } = await dpopFetch(state, privateKey, 'POST', as.pushed_authorization_request_endpoint, {
    form: {
      client_id: CLIENT_ID, redirect_uri: REDIRECT, response_type: 'code', scope: meta.scope, state: state.st,
      code_challenge: b64u(sha256(verifier)), code_challenge_method: 'S256', login_hint: arg,
    },
  })
  if (!res.ok) throw new Error(`PAR ${res.status}: ${JSON.stringify(body)}`)
  writeFileSync(STATE_FILE, JSON.stringify(state), { mode: 0o600 })
  console.log(`issuer ${as.issuer}, PDS ${pds}\nasked for: ${meta.scope}\n`)
  console.log(`${as.authorization_endpoint}?client_id=${encodeURIComponent(CLIENT_ID)}&request_uri=${encodeURIComponent(body.request_uri)}`)
} else if (cmd === 'finish') {
  const state = JSON.parse(readFileSync(STATE_FILE, 'utf8'))
  const key = crypto.createPrivateKey({ key: state.priv, format: 'jwk' })
  const cb = new URL(arg).searchParams
  if (cb.get('error')) throw new Error(`sign-in refused: ${cb.get('error')} ${cb.get('error_description') ?? ''}`)
  if (cb.get('state') !== state.st) throw new Error('state mismatch')
  if (cb.get('iss') && cb.get('iss') !== state.as.issuer) throw new Error(`issuer mismatch: ${cb.get('iss')}`)
  const { res, body: tok } = await dpopFetch(state, key, 'POST', state.as.token_endpoint, {
    form: { grant_type: 'authorization_code', code: cb.get('code'), redirect_uri: REDIRECT, code_verifier: state.verifier, client_id: CLIENT_ID },
  })
  if (!res.ok) throw new Error(`token ${res.status}: ${JSON.stringify(tok)}`)
  console.log(`signed in as ${tok.sub}\ngranted scope:\n  ${tok.scope.split(' ').join('\n  ')}\n`)

  // The PDS checks access against its own nonce, separate from the auth server's.
  const pdsState = { ...state, nonce: undefined }
  const url = `${state.pds}/xrpc/com.atproto.space.listSpaces?spaceType=at.gadg.data&limit=5`
  const r = await dpopFetch(pdsState, key, 'GET', url, { token: tok.access_token })
  console.log(`listSpaces(at.gadg.data): ${r.res.status} ${JSON.stringify(r.body).slice(0, 300)}`)
  const r2 = await dpopFetch(pdsState, key, 'GET', `${state.pds}/xrpc/com.atproto.space.listSpaces?spaceType=at.gadg.nope&limit=5`, { token: tok.access_token })
  console.log(`listSpaces(at.gadg.nope, not granted): ${r2.res.status} ${JSON.stringify(r2.body).slice(0, 200)}`)

  if (state.as.revocation_endpoint) {
    const rv = await dpopFetch(state, key, 'POST', state.as.revocation_endpoint, { form: { token: tok.refresh_token ?? tok.access_token, client_id: CLIENT_ID } })
    console.log(`\nrevoked: ${rv.res.status}`)
  }
  rmSync(STATE_FILE)
} else {
  console.log('usage: live-include-test.mjs start <handle> | finish <callback URL>')
}
