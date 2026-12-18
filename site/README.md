# gadg.at: the static site

Everything gadg.at serves: static files, none of which say anything about anyone's gadgets.
No app logic runs there.

Served from `public/` by Caddy (`Caddyfile`, `Dockerfile`) on Railway.

| URL | File | Why |
|---|---|---|
| `https://gadg.at/oauth/client-metadata.json` | `public/oauth/client-metadata.json` | The app's atproto OAuth client id. Every PDS fetches it when someone logs in. |
| `https://gadg.at/.well-known/apple-app-site-association` | `public/.well-known/apple-app-site-association` | Universal links: share links open the app. |
| `https://gadg.at/did:…/<group>/<record key>` | `public/share.html` (a rewrite, not a redirect) | A share link opened without the app: "open this on an iPhone with gadg.at". It never shows anything about the gadget. |
| `https://gadg.at/join/<gadget id>#<ticket>` | `public/join.html` (a rewrite) | A multiplayer invite. With universal links on, the app opens it; otherwise the page's button hands it to `at.gadg://join/<gadget id>#<ticket>`. The ticket stays in the fragment, which browsers never send. |
| `https://gadg.at/blocklist.json` | `public/blocklist.json` | Gadgets taken down for everyone: record CIDs, source blob CIDs and author DIDs. The app fetches it every few hours (keeping its last copy offline) and won't show, install, update or open what's on it. To take something down, add it here and redeploy. |
| `https://gadg.at/` | `public/index.html` | The marketing page: one self-contained file (styles, scripts and the Fredoka font inlined; it loads nothing else). The phone demo is a web imitation of five gadgets. Further down, one of them (water) is shown everywhere it goes: widgets, Control Center, Siri, the Dynamic Island and the `at.gadg.record` it writes, all sharing one count; keep that record's shape in step with `lexicons/at/gadg/record.json`. |
| `https://gadg.at/privacy` | `public/privacy.html` (a rewrite) | The privacy policy: what stays on the phone and what goes where (AI providers, the user's PDS, n0's relays, this site). App Store Connect and the app's Settings link it. |
| `https://gadg.at/support` | `public/support.html` (a rewrite) | Help and the support address (support@gadg.at): AI keys, accounts, deleting data, reporting a gadget. App Store Connect's support URL. |
| `https://gadg.at/og.png` | `public/og.png` | The link-preview picture the home page names (1200×630). |

## Hosting

- **Railway:** project "gadg.at" (`c30c39d0-4552-4f83-9dde-619e9ac7d3d2`) in Andrew's
  personal workspace, service `site`, environment `production`, port 8080. The image is
  `Dockerfile`: Caddy serving `public/` with `Caddyfile`, which sets `application/json` on
  both JSON files, CORS on the client metadata, and the `/did:` and `/join/` rewrites. No redirects.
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
curl -s https://gadg.at/join/some.gadget | grep -c "invited to join"                              # 1
curl -sI https://gadg.at/blocklist.json | grep -iE "^HTTP|content-type"                           # 200, application/json
curl -s https://gadg.at/.well-known/apple-app-site-association | jq -r '.applinks.details[0].components[]["/"]'  # /did:*/*/* and /join/*
```

Anywhere else, the server needs the same three things: `application/json` for both JSON
files (the association file has no extension), the `/did:` rewrite keeping the URL, and no
redirects on `https://gadg.at` itself (Apple doesn't follow them).

## What's in them

- **OAuth client:** a public native client (no secret): PAR, PKCE and DPoP, redirect
  `at.gadg:/oauth/callback` (the client id's domain reversed, as atproto requires). Scopes:
  `blob:*/*` to upload; `at.gadg.space` spaces: everything in the user's own, read in
  others'; `at.gadg.inbox`: read and manage the user's own, leave notices in others'.
  Changing the scopes later makes everyone approve again. The scope in
  `public/oauth/client-metadata.json` must match `OAuthClient.gadgatScope` in `Sources/SwiftJSXAtproto/OAuth.swift`.
- **App ID** in the association file: `PP9G8NL7E7.at.gadg.app` (team ID and the host app's
  bundle ID). Only `/did:*/*/*` (share links) and `/join/*` (multiplayer invites) paths open the app.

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
