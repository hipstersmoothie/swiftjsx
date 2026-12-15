# gadg.at: the static site

Everything gadg.at needs to serve. There's no server: these are static files, and none
of them say anything about anyone's gadgets.

| URL | File | Why |
|---|---|---|
| `https://gadg.at/oauth/client-metadata.json` | `oauth/client-metadata.json` | The app's atproto OAuth client id. Every PDS fetches it when someone logs in, so **login on real accounts doesn't work until it's live.** |
| `https://gadg.at/.well-known/apple-app-site-association` | `.well-known/apple-app-site-association` | Universal links: share links open the app. |
| `https://gadg.at/did:…/<space key>/<record key>` | `share.html` (a rewrite, not a redirect) | A share link opened without the app: "open this on an iPhone with gadg.at". It never shows anything about the gadget. |
| `https://gadg.at/` | `index.html` | A placeholder home page. |

## Deploying

Any static host works if it can do these four things:

1. Serve on `https://gadg.at` itself, not only `www.gadg.at`, with no redirects for the two
   files above. Apple fetches the association file from `https://gadg.at/.well-known/...`
   and doesn't follow redirects.
2. Serve both JSON files (the association file has no extension) with
   `Content-Type: application/json`.
3. Rewrite every path that starts with `/did:` to `share.html`, keeping the URL.
4. Include the dot-folder `.well-known/` (some tools skip dotfiles by default).

On Netlify or Cloudflare Pages, deploy this folder as it is: `_headers` and `_redirects`
already cover 2 and 3. On GitHub Pages, 2 and 3 aren't possible, so it won't do.

To check after deploying:

```sh
curl -sI https://gadg.at/.well-known/apple-app-site-association | grep -i content-type   # application/json
curl -s https://gadg.at/oauth/client-metadata.json | jq .client_id                       # "https://gadg.at/oauth/client-metadata.json"
curl -s https://gadg.at/did:plc:abc/3n4o4/3n4o5 | grep -c "shared a gadget"              # 1
```

## What's in them

- **OAuth client:** a public native client (no secret): PAR, PKCE and DPoP, redirect
  `at.gadg:/oauth/callback` (the client id's domain reversed, as atproto requires). Scopes:
  `blob:*/*` to upload; `at.gadg.space` spaces: everything in the user's own, read in
  others'; `at.gadg.inbox`: read and manage the user's own, leave notices in others'.
  Changing the scopes later makes everyone approve again.
- **App IDs** in the association file: `PP9G8NL7E7.dev.swiftjsx.host` (today's bundle id) and
  `PP9G8NL7E7.at.gadg.app` (if the app moves to a gadg.at bundle id). Only `/did:*/*/*`
  paths open the app.

## Optional

- **Lexicon resolution:** the `at.gadg.*` lexicons are in `lexicons/at/gadg/`. To publish them
  the atproto way, add a DNS TXT record `_lexicon.gadg.at` with `did=<the DID of an account
  that holds them as com.atproto.lexicon.schema records>`. Login doesn't need it, as long as
  every `space:` scope in the client metadata names a `collection=`. A space scope without one
  makes the PDS's sign-in page look the space type's lexicon up, and refuse the login
  ("Unable to retrieve space declarations") if it can't. Published lexicons would let the
  sign-in page show the space's title; that's the only thing they'd add today.
