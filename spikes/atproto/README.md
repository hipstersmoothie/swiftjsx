# Spike: are gadgets in a space private?

VISION.md §6 asks for this test before anything is built on spaces:

> A blob referenced only from a space record is *not* served by the public
> `com.atproto.sync.getBlob`, including between `uploadBlob` and the space write.

`blob-privacy.mjs` starts a local dev network (`@atproto/dev-env` 0.9.0: PLC and two
PDSes on `@atproto/pds` 0.7.1, the reference implementation as of 2026-12-14), with
Alice and Carol on one PDS and Bob on the other, and checks it end to end.

```sh
cd spikes/atproto && npm install && npm run probe   # Node 24
```

## Result: 24/24, private

| Check | Result |
|---|---|
| Public `sync.getBlob` right after `uploadBlob` (anonymous, another account, the owner) | `400 BlobNotFound` |
| The same, `HEAD` | `400` |
| Public `sync.getBlob` after the space record references it | `400 BlobNotFound` |
| Public `sync.listBlobs`, `repo.listRecords`, `sync.getRepo` (the CAR) | no trace of the blob or record |
| `space.getBlob` as the owner | the bytes |
| `space.getBlob` with no auth / a non-member's session | `401` / refused |
| A member (on another PDS): delegation token from their PDS → `authorizeSpaceSync` on the space host → signed `space.getBlob` and `space.listRecords` | the bytes and the record |
| The credential without its request signature | `401 BadSpaceSignature` |
| A non-member, and a member after `removeMembers`, asking for a credential | `SpaceNotFound` |

Why, in the code: the public `getBlob` and `listBlobs` only look at `record_blob`
(blobs referenced by public records). Space records are tracked in
`space_record_blob`, and a blob with no record at all is in neither.

Caveats:

- Content addressing: if the same bytes were also referenced by a *public* record,
  the public `getBlob` would serve them. Gadget sources aren't published publicly, so
  this doesn't arise, but never post a gadget's blobs anywhere public.
- Spaces control access; they don't encrypt. The author's PDS operator can read them.
- Tested against the reference PDS. Other PDS implementations should be checked once
  someone runs one.

## Also tested: an inbox, without a server

`listSpaces` returns only spaces you own or have written to, so nobody learns they
were added to a space, and spaces have no invite or access-request flow. A memberspace
policy with `publicWrite: true` and no members gives an inbox: anyone can write into it
(from their own PDS, into their own repo in that space), and only the owner can read it.

| Check | Result |
|---|---|
| Alice creates `at:space/<alice>/at.gadg.inbox/self` with `publicWrite` | ok |
| Bob (not a member, other PDS) writes an `at.gadg.notice` into it | ok |
| Alice gets a credential for her own inbox, `listWriters` shows Bob, she reads his notice from his PDS | ok |
| Carol, or Bob himself, asking for a credential to read the inbox | `SpaceNotFound` |

That carries both access requests and "shared with you" notices (VISION.md §6).

Also learned: `space.getRecord` with a credential requires a MAC request (`Accept-Signature`,
keyed to the repo host's `#atproto_kem` key); `space.listRecords` and `space.getBlob` don't.
Blobs are checked against their CID by the reader anyway.

## The dev network for the Swift tests

`dev-network.mjs` runs the same two local PDSes with three accounts (alice.test and carol.test
on one, bob.test2 on the other) and a small HTTP helper on 127.0.0.1:2585:

- `GET /config`: the PLC and PDS URLs and the accounts.
- `POST /authorize {url, identifier, password}`: plays the person at the PDS's sign-in page
  (cookies, CSRF, sign-in with "remember this device", consent) and returns where the PDS
  redirects, so the Swift OAuth client can finish the login with no browser.

```sh
cd spikes/atproto && npm install && node dev-network.mjs 2585
GADGAT_DEV_NETWORK=http://127.0.0.1:2585 swift test --filter AtprotoNetworkTests
```

Without `GADGAT_DEV_NETWORK` those tests are skipped, so a plain `swift test` needs no network.

`demo-groups.mjs` makes a demo Atmosphere group on that network for the host in the
simulator: bookclub.test as "Tuesday Night Book Club" (the reference host's
`fyi.opensocial.*` profile, with a banner, picture, topics, a location and a link), alice.test a
member and bob.test2 an admin, and its gadg.at space set up. Run it after `dev-network.mjs`
is up: `node demo-groups.mjs http://127.0.0.1:2585 [banner.jpg avatar.jpg]`.

Host's sign-in UI test uses the PDS's real sign-in page in Safari's sheet. The PDS marks its
sign-in cookies `Secure`, and Safari drops those from plain-http `localhost`; the page then
fails with "The data you submitted is invalid" (the server says "Missing CSRF header").
`dev-network.mjs` drops the flag in its installed `@atproto/oauth-provider` before loading it.
That's only for this local network: real PDSes are HTTPS.

Found on the way: the sign-in page looks up the lexicon of every space type a `space:` scope
names without a `collection=`, and refuses the login if it can't resolve it. Every gadg.at
space scope names its collection, so login works without the at.gadg lexicons being published.
