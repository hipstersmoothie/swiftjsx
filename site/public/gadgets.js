// Public gadgets, read straight from the network by the visitor's browser. gadg.at runs no
// server for this: the relay says which accounts have `at.gadg.gadget` records in their
// public repos, and each account's own PDS serves its records and pictures.
//
// Only public records are ever read here. Gadgets shared with people or groups live in
// spaces, which need a member's credential; the relay doesn't list them.

export const COLLECTION = 'at.gadg.gadget'
const RELAYS = ['https://relay1.us-east.bsky.network', 'https://lightrail.microcosm.blue']
const APPVIEW = 'https://public.api.bsky.app'
const MAX_REPOS = 1000
const PER_AUTHOR = 50

// Local testing only (localhost): `?repos=did1,did2&plc=http://127.0.0.1:PORT` reads those
// accounts through a local PLC instead of asking the relay. Elsewhere the parameters are
// ignored, so a link can't point visitors at a made-up directory.
const local = ['localhost', '127.0.0.1'].includes(location.hostname)
const params = new URLSearchParams(location.search)
const PLC = (local && params.get('plc')) || 'https://plc.directory'
const LOCAL_REPOS = local ? (params.get('repos') || '').split(',').filter(isDID) : []
export const overridden = LOCAL_REPOS.length > 0 || PLC !== 'https://plc.directory'

export function isDID(s) { return /^did:(plc:[a-z2-7]{24}|web:[A-Za-z0-9.%-]+)$/.test(s) }
export function isRkey(s) { return /^[A-Za-z0-9._:~-]{1,512}$/.test(s) && s !== '.' && s !== '..' }

async function json(url, { timeout = 12000 } = {}) {
  const ctl = new AbortController()
  const timer = setTimeout(() => ctl.abort(), timeout)
  try {
    const res = await fetch(url, { signal: ctl.signal, headers: { accept: 'application/json' } })
    if (!res.ok) { const e = new Error(`${res.status} from ${new URL(url).host}`); e.status = res.status; throw e }
    return await res.json()
  } finally { clearTimeout(timer) }
}

function xrpc(base, method, query) {
  const url = new URL(`/xrpc/${method}`, base)
  for (const [k, v] of Object.entries(query)) for (const one of [v].flat()) if (one != null) url.searchParams.append(k, one)
  return url.href
}

// MARK: Identity

const docs = new Map()
export function didDoc(did) {
  if (!docs.has(did)) {
    const url = did.startsWith('did:plc:')
      ? `${PLC.replace(/\/$/, '')}/${did}`
      : `https://${decodeURIComponent(did.slice('did:web:'.length).split(':')[0])}/.well-known/did.json`
    docs.set(did, json(url).then(doc => { if (doc.id !== did) throw new Error('DID document mismatch'); return doc }))
  }
  return docs.get(did)
}

export async function pdsOf(did) {
  const doc = await didDoc(did)
  const service = (doc.service || []).find(s => s.id === '#atproto_pds' || s.id === `${did}#atproto_pds`)
  const endpoint = service && typeof service.serviceEndpoint === 'string' ? service.serviceEndpoint : null
  if (!endpoint || !/^https?:\/\//.test(endpoint)) throw new Error('No PDS for ' + did)
  if (!local && endpoint.startsWith('http:')) throw new Error('No HTTPS PDS for ' + did)
  return endpoint.replace(/\/$/, '')
}

/** Display names, handles and pictures: Bluesky's AppView (handles there are verified). On
 *  the local network (no AppView) the DID document's claimed handle stands in. */
export async function profiles(dids) {
  const out = new Map()
  const list = [...new Set(dids)]
  if (!overridden) {
    for (let i = 0; i < list.length; i += 25) {
      try {
        const res = await json(xrpc(APPVIEW, 'app.bsky.actor.getProfiles', { actors: list.slice(i, i + 25) }))
        for (const p of res.profiles || []) {
          out.set(p.did, { handle: p.handle && p.handle !== 'handle.invalid' ? p.handle : null, name: p.displayName || null, avatar: p.avatar || null })
        }
      } catch { /* names are a nicety */ }
    }
  }
  await pool(list.filter(d => !out.has(d)), 6, async did => {
    if (!overridden) return out.set(did, { handle: null, name: null, avatar: null })
    try {
      const aka = ((await didDoc(did)).alsoKnownAs || []).find(a => a.startsWith('at://'))
      out.set(did, { handle: aka ? aka.slice(5) : null, name: null, avatar: null })
    } catch { out.set(did, { handle: null, name: null, avatar: null }) }
  })
  return out
}

export function authorName(did, p) { return p?.name || (p?.handle ? '@' + p.handle : shortDID(did)) }
export function shortDID(did) { return did.length > 22 ? did.slice(0, 16) + '…' + did.slice(-4) : did }

// MARK: Records

/** A record from someone's repo, checked enough to show: the fields we use, typed and
 *  bounded. Returns null for anything that isn't a gadget. */
export function gadget(did, pds, rkey, cid, value) {
  if (!value || typeof value !== 'object' || value.$type !== COLLECTION) return null
  const str = (v, max) => typeof v === 'string' && v.trim() ? v.slice(0, max) : null
  const strs = (v, max, each) => Array.isArray(v) ? v.filter(x => typeof x === 'string').slice(0, max).map(x => x.slice(0, each)) : []
  const name = str(value.name, 100)
  if (!name) return null
  const blob = b => b && typeof b === 'object' && b.ref && typeof b.ref.$link === 'string' ? { cid: b.ref.$link, mime: b.mimeType } : null
  const preview = blob(value.preview)
  const created = Date.parse(value.createdAt)
  return {
    did, pds, rkey, cid,
    link: `/${did}/${rkey}`,
    name,
    description: str(value.description, 1000),
    version: str(value.version, 40),
    icon: { symbol: str(value.icon?.symbol, 100), color: str(value.icon?.color, 40) },
    preview: preview && /^image\/(jpeg|png)$/.test(preview.mime || '')
      ? xrpc(pds, 'com.atproto.sync.getBlob', { did, cid: preview.cid }) : null,
    source: blob(value.source)?.cid || null,
    permissions: strs(value.permissions, 50, 64),
    network: strs(value.network, 50, 253),
    widgets: Array.isArray(value.widgets) ? value.widgets.slice(0, 8).filter(w => w && typeof w.title === 'string')
      .map(w => ({ title: w.title.slice(0, 100), families: strs(w.families, 3, 16) })) : [],
    actions: Array.isArray(value.actions) ? value.actions.slice(0, 16).filter(a => a && typeof a.title === 'string')
      .map(a => ({ title: a.title.slice(0, 100) })) : [],
    lexicons: value.lexicons && typeof value.lexicons === 'object' && !Array.isArray(value.lexicons)
      ? Object.entries(value.lexicons).filter(([k, v]) => typeof v === 'string' && /^[a-zA-Z0-9.-]{3,317}$/.test(k)).slice(0, 30) : [],
    remix: !!value.forkedFrom,
    // Newest first, but a date in the future doesn't keep a gadget on top.
    createdAt: Number.isFinite(created) ? Math.min(created, Date.now()) : 0,
  }
}

export async function getGadget(did, rkey) {
  const pds = await pdsOf(did)
  const res = await json(xrpc(pds, 'com.atproto.repo.getRecord', { repo: did, collection: COLLECTION, rkey }))
  return gadget(did, pds, rkey, res.cid, res.value)
}

async function gadgetsOf(did) {
  const pds = await pdsOf(did)
  const out = []
  let cursor
  do {
    const res = await json(xrpc(pds, 'com.atproto.repo.listRecords', { repo: did, collection: COLLECTION, limit: 100, cursor }))
    for (const r of res.records || []) {
      const rkey = typeof r.uri === 'string' ? r.uri.split('/').pop() : null
      const g = rkey && isRkey(rkey) ? gadget(did, pds, rkey, r.cid, r.value) : null
      if (g) out.push(g)
    }
    cursor = res.cursor
  } while (cursor && out.length < PER_AUTHOR)
  return out.slice(0, PER_AUTHOR)
}

/** The accounts with public gadgets, from the first relay that answers. */
async function reposWithGadgets(progress) {
  if (LOCAL_REPOS.length) return LOCAL_REPOS
  let lastError
  for (const relay of RELAYS) {
    try {
      const dids = []
      let cursor
      do {
        const res = await json(xrpc(relay, 'com.atproto.sync.listReposByCollection', { collection: COLLECTION, limit: 500, cursor }))
        for (const r of res.repos || []) if (isDID(r.did)) dids.push(r.did)
        cursor = res.cursor
        progress?.(dids.length)
      } while (cursor && dids.length < MAX_REPOS)
      return [...new Set(dids)].slice(0, MAX_REPOS)
    } catch (e) { lastError = e }
  }
  throw lastError
}

// MARK: Takedowns

let blocklistPromise
/** gadg.at's takedown list: record CIDs, source blob CIDs and author DIDs. */
export function blocklist() {
  blocklistPromise ??= json('/blocklist.json').then(b => ({
    cids: new Set(b.cids || []), sources: new Set(b.sources || []), authors: new Set(b.authors || []),
  }))
  return blocklistPromise
}
export function blocked(list, g) { return list.authors.has(g.did) || list.cids.has(g.cid) || (g.source && list.sources.has(g.source)) }

// MARK: Everything

const CACHE_KEY = 'gadgat.public.v1' + (overridden ? ':' + LOCAL_REPOS.join(',') + PLC : '')
const CACHE_MS = 5 * 60 * 1000

/** Every public gadget, newest first, with its author's profile. `progress(text)` narrates. */
export async function allGadgets({ progress, fresh = false } = {}) {
  if (!fresh) {
    try {
      const cached = JSON.parse(sessionStorage.getItem(CACHE_KEY) || 'null')
      if (cached && Date.now() - cached.at < CACHE_MS) return cached
    } catch { /* no cache */ }
  }
  const list = await blocklist().catch(() => ({ cids: new Set(), sources: new Set(), authors: new Set() }))
  progress?.('Asking the network who has public gadgets…')
  const repos = (await reposWithGadgets(n => progress?.(`Found ${n} account${n === 1 ? '' : 's'}…`))).filter(d => !list.authors.has(d))
  let done = 0, gadgets = []
  await pool(repos, 8, async did => {
    try { gadgets.push(...await gadgetsOf(did)) } catch { /* that PDS is down or gone */ }
    done++
    progress?.(`Reading ${done} of ${repos.length} account${repos.length === 1 ? '' : 's'}…`)
  })
  gadgets = gadgets.filter(g => !blocked(list, g)).sort((a, b) => b.createdAt - a.createdAt)
  const people = Object.fromEntries(await profiles(gadgets.map(g => g.did)))
  const result = { at: Date.now(), gadgets, people }
  try { sessionStorage.setItem(CACHE_KEY, JSON.stringify(result)) } catch { /* full */ }
  return result
}

export async function pool(items, size, fn) {
  let i = 0
  await Promise.all(Array.from({ length: Math.min(size, items.length) }, async () => {
    while (i < items.length) await fn(items[i++])
  }))
}

// MARK: Showing them

const COLORS = {
  red: '#FF453A', orange: '#FF9F1C', yellow: '#FFD23F', green: '#34C759', mint: '#00C7BE', teal: '#2EC4B6',
  cyan: '#32ADE6', blue: '#4C8DFF', indigo: '#5856D6', purple: '#A78BFA', pink: '#FF5C8A', brown: '#A2845E',
  gray: '#8E8E93', black: '#2C2C2E', lime: '#B8E24A',
}
/** A manifest color (a name or #rrggbb) as CSS, and whether ink on it should be light. */
export function color(name) {
  const hex = COLORS[(name || '').toLowerCase()] || (/^#[0-9a-fA-F]{6}$/.test(name || '') ? name : COLORS.blue)
  const [r, g, b] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
  return { css: hex, dark: 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.45 }
}

export function initial(name) { return [...name.trim()][0]?.toUpperCase() || '✦' }

/** An element, with text set safely (record fields never go through innerHTML). */
export function el(tag, attrs = {}, ...kids) {
  const node = document.createElement(tag)
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue
    if (k === 'class') node.className = v
    else if (k === 'style') Object.assign(node.style, v)
    else if (k.startsWith('--')) node.style.setProperty(k, v)
    else node.setAttribute(k, v === true ? '' : v)
  }
  for (const kid of kids.flat()) if (kid != null && kid !== false) node.append(kid)
  return node
}

/** The picture, or a tile in the gadget's color with its initial. */
export function shot(g, { eager = false } = {}) {
  const c = color(g.icon.color)
  const tile = el('div', { class: 'letter', '--c': c.css, 'aria-hidden': 'true' },
    el('span', { style: c.dark ? { color: '#fff' } : {} }, initial(g.name)))
  const box = el('div', { class: 'shot' }, tile)
  if (g.preview) {
    const img = el('img', { src: g.preview, alt: `${g.name}, as it looks`, loading: eager ? 'eager' : 'lazy', decoding: 'async' })
    img.addEventListener('load', () => tile.remove())
    img.addEventListener('error', () => img.remove())
    box.prepend(img)
  }
  return box
}

const PERMISSIONS = {
  notifications: 'Send you notifications',
  location: 'See your location while it’s open',
  clipboard: 'Read your clipboard',
  camera: 'Use the camera',
  photos: 'Save pictures to your photo library',
  contacts: 'Read all your contacts',
  calendar: 'Read your calendar',
  health: 'Read and save Health data',
  microphone: 'Use the microphone',
  speech: 'Listen to what you say and turn it into text',
  multiplayer: 'Connect to other people’s phones in shared rooms',
}
const RECORD_NAMES = {
  'app.bsky.feed.post': 'Bluesky posts', 'app.bsky.feed.like': 'Bluesky likes', 'app.bsky.feed.repost': 'Bluesky reposts',
  'app.bsky.graph.follow': 'Bluesky follows', 'app.bsky.actor.profile': 'Bluesky profiles',
  'community.lexicon.calendar.event': 'calendar events', 'community.lexicon.calendar.rsvp': 'calendar RSVPs',
}
const recordName = nsid => RECORD_NAMES[nsid] || `${nsid} records`

/** What it can do, as the app's install sheet says it: [emoji, text]. */
export function abilities(g) {
  const out = []
  for (const p of g.permissions) out.push(['✋', PERMISSIONS[p] || `Use “${p}”`])
  for (const host of g.network) out.push(['🌐', `Go online to ${host}`])
  for (const [nsid, access] of g.lexicons) {
    if (access === 'read') out.push(['👀', `Read public ${recordName(nsid)}`])
    else if (access === 'write') out.push(['🗂️', `Keep ${recordName(nsid)} in its private storage`])
    else if (access === 'publish') out.push(['📣', `Publish ${recordName(nsid)} as you, only if you turn it on`])
  }
  if (!g.permissions.length && !g.network.length) out.unshift(['🔒', 'Nothing: it stays on your phone and can’t go online'])
  for (const w of g.widgets) out.push(['🧩', `Home Screen widget: ${w.title}${w.families.length ? ` (${w.families.join(', ')})` : ''}`])
  for (const a of g.actions) out.push(['🎙️', `Siri and Shortcuts: “${a.title}”`])
  return out
}

export function when(ms) {
  if (!ms) return null
  return new Date(ms).toLocaleDateString(undefined, { year: 'numeric', month: 'short', day: 'numeric' })
}
