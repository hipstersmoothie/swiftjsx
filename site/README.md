# gadg.at: the static site

Everything gadg.at serves: static files. No app logic runs there and it keeps no data.

The public gadget pages (`/gadgets` and `/<did>/<rkey>`) list what people chose to share with
**everyone**, but the site still has no server and no copy of any of it: the visitor's browser
asks the relay which accounts have public `at.gadg.gadget` records, then reads them (and their
pictures) straight from each author's own PDS. Gadgets shared with people or groups live in
spaces, which the relay doesn't list and these pages can't read.

**Deploy the public gadget pages together with the app version that can publish and open
public gadgets** (the association file below sends `/<did>/<rkey>` links to the app; an older
app can't open them).

Served from `public/` by Caddy (`Caddyfile`, `Dockerfile`) on Railway.

| URL | File | Why |
|---|---|---|
| `https://gadg.at/oauth/client-metadata.json` | `public/oauth/client-metadata.json` | The app's atproto OAuth client id. Every PDS fetches it when someone logs in. |
| `https://gadg.at/.well-known/apple-app-site-association` | `public/.well-known/apple-app-site-association` | Universal links: share links open the app. |
| `https://gadg.at/did:…/<group>/<record key>` | `public/share.html` (a rewrite, not a redirect) | A share link opened without the app: "open this on an iPhone with gadg.at". It never shows anything about the gadget. |
| `https://gadg.at/did:…/<record key>` | `public/gadget.html` (a rewrite) | A **public** gadget's page: the record `at://<did>/at.gadg.gadget/<rkey>` read from the author's PDS by the browser (`com.atproto.repo.getRecord`): picture, name, author, what it can do, Open in gadg.at (`at.gadg://gadget/<did>/<rkey>`, since Safari keeps same-site taps on gadg.at links in the browser), the App Store, Report. Checks the blocklist. |
| `https://gadg.at/gadgets` | `public/gadgets.html` (a rewrite) | Browse public gadgets, newest first, with search. The browser asks the relay (`com.atproto.sync.listReposByCollection?collection=at.gadg.gadget` on relay1.us-east.bsky.network, falling back to lightrail.microcosm.blue) which accounts have one, then lists each account's records from its PDS (at most 1000 accounts, 50 gadgets each), drops what's on the blocklist, and names authors through Bluesky's public AppView. Cached in the tab's sessionStorage for 5 minutes. On localhost only, `?repos=<did>,<did>&plc=<url>` skips the relay and uses a local PLC (the dev network). |
| `https://gadg.at/gadgets.js`, `gadgets.css`, `fredoka.woff2` | `public/…` | What the two public gadget pages share: reading and checking records, the look, and the Fredoka font (the home page keeps its own inlined copy, so it stays one file). |
| `https://gadg.at/join/<gadget id>#<ticket>` | `public/join.html` (a rewrite) | A multiplayer invite. With universal links on, the app opens it; otherwise the page's button hands it to `at.gadg://join/<gadget id>#<ticket>`. The ticket stays in the fragment, which browsers never send. |
| `https://gadg.at/homescreen#id=…&name=…&color=…&icon=…` | `public/homescreen.html` (a rewrite), `public/homescreen-sw.js` | A gadget's own Home Screen icon. The app's Add to Home Screen opens it in Safari with the gadget's id, name, color and icon (a base64 PNG) in the fragment, which browsers never send: the page sets the icon and name for Safari's Add to Home Screen and says how. Added, it opens as a web app that shows the gadget's splash and hands over to `at.gadg://open/<id>?from=home` (no prompt), again each time it comes back; the service worker keeps the page so it opens offline after the first launch. Without the app it says to get it. Both are `Cache-Control: no-cache`, so fixes reach icons already added. Not in the association file: it has to open in Safari, not the app. |
| `https://gadg.at/blocklist.json` | `public/blocklist.json` | Gadgets taken down for everyone: record CIDs, source blob CIDs and author DIDs. The app fetches it every few hours (keeping its last copy offline) and won't show, install, update or open what's on it; the public gadget pages leave it out of the list and show "taken down" on its page. To take something down, add it here and redeploy. |
| `https://gadg.at/` | `public/index.html` | The marketing page: one self-contained file (styles, scripts and the Fredoka font inlined; it loads nothing else). The phone demo is a web imitation of five gadgets. Further down, one of them (water) is shown everywhere it goes: widgets, Control Center, Siri, the Dynamic Island and the `at.gadg.record` it writes, all sharing one count; keep that record's shape in step with `lexicons/at/gadg/record.json`. |
| `https://gadg.at/privacy` | `public/privacy.html` (a rewrite) | The privacy policy: what stays on the phone and what goes where (AI providers, the user's PDS, n0's relays, this site). App Store Connect and the app's Settings link it. |
| `https://gadg.at/support` | `public/support.html` (a rewrite) | Help and the support address (support@gadg.at): AI keys, accounts, deleting data, reporting a gadget. App Store Connect's support URL. |
| `https://gadg.at/guides` | `public/guides.html` (a rewrite) | The guides for people who use gadg.at. |
| `https://gadg.at/guides/<name>` | `public/guides/<name>.html` (a rewrite) | One guide: `first-gadget`, `connect-ai`, `home-screen`, `sharing`, `your-data`, `standalone`. Plain HTML on `/gadgets.css` and `/guides/guides.css`; the pictures in `guides/img` are screenshots of the app at 640 px wide. A new one also needs a card in `guides.html` and a place in the "Next guide" chain. **`/guides/standalone` is linked from the app's Export as an App and from every project exported with it: don't move it**, and deploy it before or with the app version that has the export. |
| `https://gadg.at/og.png` | `public/og.png` | The link-preview picture the home page names (1200×630). |

## Hosting

- **Railway:** project "gadg.at" (`c30c39d0-4552-4f83-9dde-619e9ac7d3d2`) in Andrew's
  personal workspace, service `site`, environment `production`, port 8080. The image is
  `Dockerfile`: Caddy serving `public/` with `Caddyfile`, which sets `application/json` on
  both JSON files, CORS on the client metadata, and the `/did:`, `/join/`, `/gadgets`, `/guides`, `/homescreen`, `/privacy` and `/support` rewrites. No redirects (but `/guides/` to `/guides`).
- **DNS** (at marque.at): `@` CNAME `6v90vvrv.up.railway.app` (flattened), plus Railway's
  `_railway-verify` TXT.
- Apple's CDN caches the association file
  (`https://app-site-association.cdn-apple.com/a/v1/gadg.at`); a change can take a while
  to reach phones.

## Deploying

From this folder:

```sh
railway link --project c30c39d0-4552-4f83-9dde-619e9ac7d3d2 --service site --environment production   # once
railway up --service site --detach
```

To try the image first: `docker build -t gadgat-site . && docker run --rm -p 8080:8080 gadgat-site`.

After deploying:

```sh
curl -sI https://gadg.at/.well-known/apple-app-site-association | grep -iE "^HTTP|content-type"   # 200, application/json
curl -sI https://gadg.at/oauth/client-metadata.json | grep -iE "^HTTP|content-type|access-control" # 200, application/json, *
curl -s https://gadg.at/oauth/client-metadata.json | jq .client_id                               # "https://gadg.at/oauth/client-metadata.json"
curl -s https://gadg.at/did:plc:abc123/friends/3kxyz | grep -c "shared a gadget"                 # 1
curl -s https://gadg.at/did:plc:abc123/3kxyz | grep -c "gadgets.js"                               # 1 (a public gadget's page)
curl -s https://gadg.at/gadgets | grep -c "Public gadgets"                                         # 2 or more
curl -sI https://gadg.at/gadgets.js | grep -iE "^HTTP|content-type"                               # 200, text/javascript
curl -s https://gadg.at/guides/standalone | grep -c "Leave with your gadget"                       # 1 or more
curl -s https://gadg.at/join/some.gadget | grep -c "invited to join"                              # 1
curl -sI https://gadg.at/homescreen | grep -iE "^HTTP|cache-control"                              # 200, no-cache
curl -s https://gadg.at/homescreen | grep -c "apple-mobile-web-app-capable"                       # 1
curl -sI https://gadg.at/homescreen-sw.js | grep -iE "^HTTP|content-type"                         # 200, text/javascript
curl -sI https://gadg.at/blocklist.json | grep -iE "^HTTP|content-type"                           # 200, application/json
curl -s https://gadg.at/.well-known/apple-app-site-association | jq -r '.applinks.details[0].components[]["/"]'  # /did:*/*/*, /did:*/* and /join/*
```

Anywhere else, the server needs the same three things: `application/json` for both JSON
files (the association file has no extension), the `/did:` rewrites keeping the URL (two segments → `gadget.html`, three → `share.html`), and no
redirects on `https://gadg.at` itself (Apple doesn't follow them).

## What's in them

- **OAuth client:** a public native client (no secret): PAR, PKCE and DPoP, redirect
  `at.gadg:/oauth/callback` (the client id's domain reversed, as atproto requires). Scopes:
  `blob:*/*` to upload; `at.gadg.space` spaces: everything in the user's own, read in
  others'; `at.gadg.inbox`: read and manage the user's own, leave notices in others'.
  Changing the scopes later makes everyone approve again. The scope in
  `public/oauth/client-metadata.json` must match `OAuthClient.gadgatScope` in `Sources/SwiftJSXAtproto/OAuth.swift`.
- **App ID** in the association file: `PP9G8NL7E7.at.gadg.app` (team ID and the host app's
  bundle ID). Only `/did:*/*/*` (share links), `/did:*/*` (public gadget links; `*` also spans
  slashes, so it covers share links too) and `/join/*` (multiplayer invites) paths open the app.

## Optional

- **Lexicon resolution (done 2026-12-15):** the `at.gadg.*` lexicons in `lexicons/at/gadg/`
  are published as `com.atproto.lexicon.schema` records in **@gadg.at**
  (`did:plc:e3khvvtmc5lyxtsnc7adkhz6`, a bsky.social account), and the DNS TXT record
  `_lexicon.gadg.at` is `did=did:plc:e3khvvtmc5lyxtsnc7adkhz6`. The handle comes from
  `public/.well-known/atproto-did`. After editing a lexicon, run
  `GADGAT_APP_PASSWORD=… node lexicons/publish.mjs` (an app password of @gadg.at; it skips
  unchanged ones). `at.gadg.access` is the permission set for `include:at.gadg.access`: the
  six `space:at.gadg.*` scopes. A space scope without `collection=` makes the PDS's sign-in
  page look the space type's lexicon up, which now works too.
