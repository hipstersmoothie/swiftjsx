# Vision: tiny apps you vibe into existence and share

*Written 2026-12-14, at the end of the session that built SwiftJSX. This is the plan going
forward; `README.md` and `TODO.md` still describe the engine as it is today.*

## The idea

SwiftJSX started as "write SwiftUI apps in React". It works: real React in JavaScriptCore,
rendered as native SwiftUI, with worklets, charts, maps, lists that scroll 100k rows at
120 fps, Fast Refresh to a device, and seventeen example apps plus a Bluesky client to prove it.

But it isn't really a library people will adopt to ship App Store apps. What it **is** is a
toolkit for something else:

> **An iOS app where you talk to an agent, and it builds you a tiny app, right there on your
> phone.** The tiny app is just a small JavaScript program written against SwiftJSX, so it
> can be saved, shared with friends, remixed, and loaded instantly, with no App Store, no
> Xcode, no install. Because it renders as real SwiftUI, it looks and feels native. And it
> can reach into the OS: widgets, notifications, Shortcuts, Control Center, Live Activities.

**It's for normal people.** No Mac, no developer setup, no server of ours in the loop:
install the app, add an API key for any model provider, describe what you want. The agent, the compiler and the
running app all live on the phone.

Identity and sharing come from **AT Protocol**, as **gadg.at**: you log in with your
Bluesky / atproto account, your gadgets live in your own PDS in permissioned "spaces"
shared with the people you pick, and a share link (`https://gadg.at/...`) opens the gadget
for them, or lets them ask you for access.

What that changes about SwiftJSX:

- **The author is an agent, not a developer.** Optimize for a model writing one small app
  correctly on the first or second try: a strict, typed, well-documented surface; errors
  that say exactly what to change; docs written for the model to read.
- **Apps are guests.** Today a bundle owns the process. In the host, many untrusted apps
  each run in their own sandbox, with storage, permissions and lifetime that the host
  controls.
- **The `native` backend is not for guests.** Raw Objective-C access is perfect for us and
  wrong for code a stranger shared. Guests get a curated, permissioned API instead.
- **The build runs on the phone.** Today's build is esbuild (a native Node binary) plus
  Babel. Babel and its plugins are plain JavaScript and can run in JavaScriptCore; esbuild
  can't, so it gets replaced (below).

## The pieces

```
 ┌──────────────────────────── Host app (iOS) ─────────────────────────────┐
 │  Chat + live preview · Library · Share / Install sheet                   │
 │                                                                          │
 │  Host JS (privileged, SwiftJSX)        Compiler JSContext                │
 │  ┌──────────────────────────┐  TSX ┌──────────────────────────────┐      │
 │  │ Agent harness            │─────▶│ Babel: TS+JSX, React Compiler,│      │
 │  │ (provider adapters over  │◀─────│ worklets, refresh; tiny linker│      │
 │  │  the engine's fetch)     │bundle└──────────────────────────────┘      │
 │  └───────┬──────────────────┘                                            │
 │          │ hot update, errors, logs, screenshots, view tree              │
 │  ┌───────▼──────┐ ┌──────────────┐   one JSXRuntime per guest,           │
 │  │ guest app A  │ │ guest app B  │   policy enforced in Swift            │
 │  └──────────────┘ └──────────────┘                                       │
 │  Extensions: Widgets · Controls · Live Activities · App Intents · Share  │
 └───────┬──────────────────────────────────────────┬───────────────────────┘
         │ any model provider (user's key)          │ atproto OAuth, records, blobs
         ▼                                          ▼
   OpenAI-compatible · Anthropic ·       User's PDS: at.gadg.gadget records
   Gemini · on-device                    in spaces (source + preview blobs)
```

### 1. The engine (this repo's `SwiftJSX`)

Stays the core. Hosting guests (milestone 0) is done:

- **One runtime per guest:** `JSXRuntime(guest: GuestPolicy)`. Each guest gets its own
  JS thread, VM and context; its localStorage and AsyncStorage live under the policy's
  `storageDirectory`; its notifications are namespaced (`<appID>/` identifiers and
  categories, tagged in `userInfo`) so it sees, lists and cancels only its own, and taps
  route to it (or `GuestNotifications.onResponse` asks the host to open it). Keep-awake
  and portal windows are per runtime too. Shared on purpose: the image cache, fonts
  (registered per process), the fetch `URLSession`.
- **Guest policy, enforced in Swift** (`GuestPolicy.swift`): granted capabilities
  (`notifications`, `location`, `clipboard` reads; haptics, speech, share sheet, clipboard
  writes and keep-awake are free), network hosts (`*.example.com` patterns, for fetch,
  XHR, WebSocket, redirects, `<Image src>`, fonts and notification attachments; `file:` is
  never allowed), and `openURL` (none / web pages / any). Refusals reject the JS promise
  with a message that says what to add to `manifest.json`. No `native` backend, no badge.
- **Teardown:** `close()` stops timers, fetches, sockets (and their URLSession), speech,
  location, worklet display links and the JS thread, and releases the runtime. 50
  open/close cycles: threads and footprint back to baseline (tested).
- **Containment:** an uncaught error is that guest's red box. A guest stuck in a loop is
  stopped after its `hangTimeout` (10 s by default), and `forceQuit()` stops one at once,
  through JavaScriptCore's execution time limit. That function
  (`JSContextGroupSetExecutionTimeLimit`) is exported but not in the public headers, so
  it's looked up at runtime: fine for TestFlight, a question for App Review (see risks).
  Each guest's VM is created on its own JS thread: JSC runs a VM's GC timers where it
  was made, and on main they froze the host while a guest looped.
- **Headless render to a tree:** `JSXRuntime.renderHeadless(app:guest:)` returns a
  `ViewTreeNode` (Codable). Widgets, Live Activities and share previews build on it.
- **Capture for the agent:** `viewTree().outline()` (types, text, props, handlers, and
  frames when the runtime `recordsFrames`), `screenshot()` (PNG of the window the app
  is in, sheets included) and `renderImage(size:)` (offscreen, for previews).

### 2. The compiler, on the phone

Built in M1: the `SwiftJSXCompiler` library (`GuestCompiler`, `TypeChecker`), from
`host/compiler` and `host/typecheck`. On a Mac, `cli/bundler.mjs` still builds with esbuild
and Babel. On the phone:

- **A compiler JSContext** on its own thread runs Babel with the TypeScript, JSX and module
  transforms, the React Compiler, the worklets plugin and react-refresh (`compiler.js`,
  3.3 MB, from `npm run build`).
- **A tiny linker replaces esbuild.** Each file becomes a module function; relative
  imports resolve within the app; `react`, `swiftjsx` and the preinstalled libraries
  resolve to the runtime's copies. Imports that won't resolve are build errors at
  `file:line`, with the fix ("Import from \"date-fns\" instead of \"date-fns/format\"").
- **No npm on the phone.** The preinstalled libraries ship in the runtime, one file each,
  loaded the first time an app imports one (`cli/libraries.mjs`): zustand (+ middleware),
  TanStack Query, date-fns, valibot, immer, nanoid and jotai (valibot rather than zod:
  see Decisions). The agent's reference lists them.
- **Incremental and hot, in place.** The compiler caches each file's output, so an edit
  recompiles only the changed files and relinks. Development bundles keep their modules
  between runs: a hot update re-runs only the changed modules, stopping at modules that
  export only components (as Metro does), and React Refresh swaps them. Module state in
  unchanged files (a store, a query cache) survives an edit; `hot.dispose` is per module.
- **Errors map to `file:line:column`, with a code frame:** parse errors, unresolvable
  imports and React Compiler bail-outs (warnings at the line that breaks a rule) from the
  build; type errors from the checker; runtime errors through per-module Babel source
  maps decoded in Swift (`JSXRuntime.symbolicate`).
- **TypeScript type checking, on the phone.** Types are the agent's best feedback: a
  wrong prop or a missing field is caught before anything runs, with the exact fix in the
  message. `TypeChecker` keeps a TypeScript 6 language service warm in a third JSContext.
  It loads only what guests can use: the ES2023 libs (no DOM), React's types, SwiftJSX's
  `.d.ts` and the preinstalled libraries' types. That's 3.3 MB: the exact files
  TypeScript reads, found at build time. After an edit it re-checks the changed files
  and every file that imports them. Checks run beside the hot reload rather than
  blocking it: the preview updates at once, and the diagnostics go back to the agent
  (the `typecheck` tool, and after every edit). Warm it when the create screen opens;
  close it when it closes. Dev-mode prop validation in the engine (naming the prop and
  what it accepts) still catches what slips through at runtime.
- **Measured with the real classes (`spikes/m1-device`):** iPhone 15 Pro Max, no JIT.
  - **Compiler:** loads in 0.15 s. It builds a 342-line app in 0.7 s and a 2,572-line
    one in 3.8 s. An edit to the largest file rebuilds in 0.14–0.83 s; a small component
    in 36–46 ms.
  - **Type checker:** warms up in 1.05 s. The first check of an app takes 0.4–1.8 s.
    A re-check after an edit, with importers, takes 0.17–0.86 s; after a small component
    edit, 52–63 ms.
  - **Memory:** 37–44 MB with the compiler loaded, 40–52 MB with the checker open, and
    22 MB once it's closed.
  - **Live:** compiled on the phone, hacker-news and recipes ran as guests and
    hot-updated with their state intact.
  - **Earlier spikes** with the same toolchain: `spikes/compiler` (Babel vs Sucrase,
    with and without the React Compiler) and `spikes/typecheck` (with the JIT on and
    off: the JIT would make it 4–8x faster).
  - **Cached on disk** (`GuestCompiler(cacheDirectory:)`): compiled files and whole builds,
    keyed by their source and the compiler, so reopening an unchanged app skips the
    compiler entirely and an edited one recompiles only what changed since any session.

### 3. The mini-app format

A mini-app is a package of a few small files:

| File | What |
|---|---|
| `manifest.json` | id, name, icon (SF Symbol + color, or an image), description, `sdkVersion`, requested capabilities, declared widgets / intents / controls, `forkedFrom` |
| `app.js` | the compiled bundle (React and SwiftJSX come from the host's runtime, so this is tiny) |
| `source/` | the TSX the agent wrote, so anyone can remix it |
| `preview.png` | a screenshot for share cards |

As built (M2, `Sources/SwiftJSXHost`, the 17 packages in `miniapps/`): `manifest.json` has
`id`, `name`, `version`, `description`, `sdkVersion`, `icon` (`symbol` + `color`, or
`image`), `main` (the file whose default export is the app), `permissions`
(`notifications`, `location`, `clipboard`), `network` (hosts, `*.` wildcards), `openURL`
(`web`, `any`, `none`) and `forkedFrom`. `MiniAppManifest.problems()` explains what's wrong
in words the agent can act on, and `policy(storageDirectory:)` is the `GuestPolicy` the
runtime enforces. The host generates the entry that renders `main`'s default export. As
M4 settled it, there's no `app.js` in a package: every phone compiles `source/` (then
caches the build on disk by content), so a gadget can't carry code that differs from what
it shows; the preview picture is published only if the author chooses to.

The host ships the runtime for each supported `sdkVersion`; a bundle names the one it was
built against. Since compiling happens on the phone, the host can also recompile `source/`
for a newer runtime. The entry point exports more than an `App`: `widgets`, `intents`,
`controls`, so the host can find each OS surface without running the whole app.

### 4. The host app

An iOS app (XcodeGen like `Apps/iOS`, new target, say `Apps/Host`) with:

- **Create:** a chat with a live preview of the app being built. The user can tap through
  it while the agent works. Every agent turn snapshots the workspace, so "go back to how it
  was" is one tap.
- **Library:** your apps and installed apps, as a grid of icons. Tap to launch full-screen
  with a host-owned way out (swipe down or a small close affordance).
- **Share / install:** a link opens the host, shows the card and the permissions the app
  asks for, and installs on confirm.
- **Settings:** model providers and keys, the builder and helper models, usage (tokens
  and estimated cost per app: built, in the Agent settings), atproto account.

As built (M2, `Apps/Host`): the library is a grid of the bundled examples and the user's
own apps; tapping one builds it (from the on-disk cache after the first time) and opens it
in its own guest runtime in a sheet, so swiping down is the way out and ends it. A long
press offers Edit (your apps), Remix (a copy of an example, with `forkedFrom`) and Delete.
The create screen is a conversation like Messages: the gadget's icon and name at the top
(tapping it opens Problems, View Tree with a screenshot button, and Files), the live app
as a shrunk phone above the chat (it opens full screen), and a composer that plays
scripted turns (`ScriptStep`) when no agent is set up. Its logic is `EditSession` in `SwiftJSXHost`, tested by `swift test`.
These first screens are SwiftUI; moving them to SwiftJSX is still the plan.

The host's own screens are written in SwiftJSX (a privileged "system app", the only one
allowed the `native` backend). It's the best dogfooding there is, and chat, library and
settings are exactly the kind of UI the toolkit is good at. The launcher, sandboxing and
extensions are Swift.

### 5. The agent, on the phone, on any model

The agent isn't tied to one provider. The user brings a key for whichever model they want,
from frontier models to the cheapest ones, and it should still produce working apps. The
harness is built so that **the feedback loop does the heavy lifting, not the model**:
type errors, compile errors, runtime errors and screenshots catch and point at mistakes,
so a cheaper model needs more turns, not more intelligence.

- **Harness:** our own tool loop with its own neutral format for messages, tool calls and
  results; providers sit behind adapters. Built in Swift (`SwiftJSXAgent`), not in the
  host's JS as first planned: its tools, `EditSession`, the Keychain, `URLSession`
  streaming and the screens around it are all Swift (see Decisions).
- **Adapters:**
  - *OpenAI-compatible chat completions:* one adapter covers OpenAI, OpenRouter (one key,
    hundreds of models), Groq, Together, DeepSeek, Mistral, Fireworks, and local servers
    (Ollama, LM Studio) by base URL.
  - *Anthropic Messages API* over HTTP (there's no Swift SDK): prompt caching, effort,
    server-side refusal fallbacks and thinking blocks replayed unchanged matter enough for
    cost and quality to be worth a native adapter.
  - *Google Gemini*, native (built, `GeminiProvider`: `streamGenerateContent` over SSE,
    thought signatures kept and replayed with their parts, tools as plain JSON Schema
    (`parametersJsonSchema`), screenshots inside tool results (`functionResponse.parts`),
    `thinkingLevel` from the preset's effort, the implicit cache counted as cache reads).
    Presets: Gemini 4 Hydrogen, Gemini 4 Neon, Gemini 3.8 Flash. Tested against canned
    streams only; a live eval waits for Andrew's go (about $0.40–0.80).
  - *Apple's on-device Foundation Models*: free and offline, but small (8k tokens on
    iOS/macOS 27). Built as a provider (`OnDeviceProvider`, text only) and used as the
    helper, not the builder: the reference alone is a few thousand tokens.
  - Adding a provider means writing one adapter: request/response mapping, streaming, tool
    calls, usage and errors.
- **Capabilities, per model:** context size, native tool calling, vision, prompt caching,
  streaming, price per token. The harness adapts to them: no vision means the `view_tree`
  text dump instead of screenshots; no reliable native tool calling means a text protocol
  (tool calls as tagged blocks in the reply, parsed leniently and re-asked on a bad parse);
  a small context means the compact reference and more lookups. Known models ship with
  presets; anything else gets conservative defaults the user can change.
- **Built for weak models:**
  - *A small core reference* (a few thousand tokens: the components and patterns most apps
    need) in the system prompt, plus a `docs(topic)` tool for the rest of the SDK. That
    keeps small contexts working, and caching cheap where it exists.
  - *Whole-file writes* for small files: cheap models botch search/replace edits. Keep
    the files the agent writes small, with a soft limit per file.
  - *Starter templates* (list + detail, tracker, form, timer, canvas game, dashboard): the
    agent picks one and fills it in instead of starting from nothing. A template can bring
    widgets, actions and Live Activities (`daily-goal`, which is the Water example file for file).
  - *Looks* (`js/shine.tsx`, docs "design"): ten themes, moving backdrops (`<Stage>`,
    `<Backdrop>`) and the big pieces on them, so an app about one thing is designed by
    default and costs few tokens. "Make it shine" in the create chat (`ShineSheet.swift`)
    sends a look as the person's message; the agent restyles the app and keeps what it does.
  - *Short, specific errors*: one error at a time, with the fix spelled out, rather than
    a wall of diagnostics.
  - *Guardrails in the loop:* limits on turns and tokens per request, stopping when the
    same error repeats, and asking the user rather than flailing.
  - *Telling it when to stop* (as built, from the eval): cheap models polish a working app
    until they run out of steps. Once it has built clean for 4 steps, the tool result says
    to stop if it does what was asked; 3 screenshots per request; a sentence of plan, then
    every file of a change in one reply; at most 8 docs lookups before the first edit.
    DeepSeek V4.1 Flash went from 8/10 to 10/10 (twice), at fewer calls and $0.007 an app.
- **Model roles:** a *builder* model (the user's main choice) and an optional cheap
  *helper* model for small jobs. As built: the helper is Apple's on-device model by
  default (free; Settings can pick Claude Haiku or Gemini Flash, or turn it off). It names
  a new app (name, SF Symbol, color, description) from the first request while the builder
  works, applied when the request ends unless the builder named it first, and offers three
  ideas for what to ask next under the composer. On a Mac with Apple Intelligence it named
  "track my water" Water Tracker (drop.fill) in a few seconds. Condensing long histories
  stays with the builder: its summary reuses the cached conversation, and 8k tokens is far
  too small for it.
- **Tools, all local:** list/read/write files in the app's workspace; `compile`;
  `typecheck`; `run` (hot-update the preview); `logs` and `errors`; `screenshot` (an image of
  the preview, vision models only); `view_tree`; `docs`; `ask_user` (a question in the
  chat, with choices); `set_manifest` (name, icon, capabilities, widgets).
- **Measured per model:** the eval set of app prompts runs against every model with a
  preset, and settings show how well each does ("great", "good", "experimental") and what
  a typical app costs on it. As built: a badge in the model list ("Best results" for
  Claude Opus 5.5, "Good and cheap" for DeepSeek V4.1 Flash) and rated models listed first.
  `--agent-eval` runs the same eval in the host on a phone.
- **Long sessions:** before a request, a conversation past half the context (at most 120k
  tokens, since every call resends it) is replaced by the model's own summary of it. The
  files are the real state and go with every request. The summary call reuses the cached
  prefix. Eliding old output stays as the fallback within a request.
- **The chat is kept with the app:** saved with the app on Save (`chats/<id>.json`), and as
  a draft (app and chat) after every request, so a killed app picks up where it was.
  Close throws the draft away. Screenshots aren't kept; undo still reaches earlier turns.
- **Keys:** one per provider, in the Keychain, sent only to that provider's endpoint. v1:
  pick a provider, follow a short guided flow to create a key in an in-app browser, paste
  it. OpenRouter is a good first suggestion for normal users: one account, every model.
  As built: the steps for each provider, its key page in an in-app Safari sheet, and a
  system Paste button (no clipboard prompt) that saves the key.

### 6. AT Protocol, without a server

The product is **gadg.at**, and its tiny apps are **gadgets** (in the UI; the code still
says mini-app). Built in M4: `Sources/SwiftJSXAtproto` (OAuth, identity, spaces, gadgets)
and the host's account, publish, share and install screens. Tested against two local PDSes
(`spikes/atproto/dev-network.mjs`); not yet against real accounts.

- **Login:** atproto OAuth as a public native client, from the phone: PAR, PKCE (S256),
  DPoP (ES256) with nonce retries, the issuer checked against the account's PDS, tokens
  refreshed in place. The session (tokens and the DPoP key) is in the Keychain. The
  client metadata is a static file, `https://gadg.at/oauth/client-metadata.json`
  (`site/`, deployed). Redirect: `at.gadg:/oauth/callback`, through
  `ASWebAuthenticationSession`.
  - Every `space:` scope names its `collection=`. A space scope without one makes the PDS's
    sign-in page resolve the space type's lexicon and refuse the login if it can't, so the
    at.gadg lexicons don't have to be published for login to work.
- **Lexicons** (`lexicons/at/gadg/`): `at.gadg.gadget` (manifest fields, a `source` blob,
  an optional `preview` blob, `forkedFrom` as a {uri, cid} ref), `at.gadg.notice`, and the
  space types `at.gadg.space` (an audience) and `at.gadg.inbox`. **Built** (2026-12-15):
  `at.gadg.install` records in the user's own library space
  (`at:space/<did>/at.gadg.data/~library`), so their other phones offer what they installed
  (in "Shared with You"; deleting a gadget drops it); and likes as a `#like` kind of notice
  in the author's inbox, which only the author reads (a long press shows "3 people like
  this"), since gadgets aren't public. Both fit the scopes users already grant, so nobody
  re-consents (tested with the deployed client on the local PDSes).
- **Gadgets live in a space in the author's PDS, never in public.** Publishing uploads the
  source (`{"files": {path: text}}`) and preview as blobs and writes the record that
  references them into an `at.gadg.space`. **There's no compiled bundle**: the installing
  phone compiles the source, as it does for its own apps, so a record can't carry code
  that differs from what it shows.
  - **Blob privacy, tested first (24/24, `spikes/atproto`):** a blob referenced only from a
    space record is not served by the public `com.atproto.sync.getBlob`, before or after
    the space write, to anyone (the owner included), and leaves no trace in `listBlobs` or
    the repo export. Members on another PDS read it with a signed space credential. Tested
    on the reference PDS (`@atproto/pds` 0.7.1); worth repeating on Bluesky's.
- **Who can see a gadget:** the members of its space (an "audience", called a group in the
  UI: "Friends", "Family"), and nobody else. One space per audience, since a space grants
  read access all-or-nothing.
  - *Reading* is all from the phone: a delegation token from the reader's PDS, exchanged
    with the author's PDS (`authorizeSpaceSync`) for a credential, then `listRecords` and
    `space.getBlob` with RFC 9421-signed requests. Blobs are checked against their CID.
  - *Caveats:* spaces control access but don't encrypt, so the author's PDS operator can
    read them (the host says so where you pick who sees a gadget). We don't restrict
    spaces to our app (that needs a client attestation key, which wants a server).
- **The inbox, without a server:** each user has `at:space/<did>/at.gadg.inbox/self`, a
  space anyone may write to (in their own repo) and only the owner reads. It carries
  "shared with you" notices and access requests. A notice's author is the repo it's in,
  vouched for by their PDS. A notice proves nothing about access: "Shared with you" lists
  only what the user can actually read. Spam: the owner can remove a writer, but they're
  back if they write again, so the host also keeps its own blocklist.
  - *Someone new to gadg.at:* a notice written before their inbox exists isn't seen. The
    sender's PDS tells the inbox's host about a new writer once, at write time, and that's
    dropped while the inbox doesn't exist; the sender can't tell (a missing space and one
    you can't read look alike). The next notice registers them and brings the earlier ones,
    so publishing re-notifies everyone in the group, "Shared with you" also re-reads the
    groups of gadgets you installed, and the link works for members regardless.
- **Sharing:** `https://gadg.at/<did>/<group>/<rkey>`, a universal link into the host.
  The link alone grants nothing: a member installs; anyone else gets "Ask for Access",
  which leaves a request in the author's inbox, and "Let In" adds them and notifies them.
  The fallback web page is static and shows no details.
- **Choosing people:** by handle, or from the accounts you follow (read from Bluesky's
  public AppView, which needs no login or extra scope).
- **Preview picture:** the host keeps a picture of each of your gadgets from the last time
  you opened it. Publishing it is off by default and shows the picture first, since it
  shows your own data.
- **Install:** a sheet shows who made it, its picture and what it may do (capabilities, network hosts),
  then the host downloads, checks and compiles it. An installed gadget's id (which names
  its storage) comes from its link (`gadg.<did>.<group>.<rkey>`), never from the author's
  manifest, so a gadget can't claim another app's data. Source paths and sizes are
  checked. Installs pin the record's CID; a new CID shows as "update available", through
  the same sheet, and never applies silently.
- **Remix:** opens a create chat seeded with the gadget's source; publishing it records
  `forkedFrom` (the version it came from).
- **Discovery:** only through spaces you're in, plus links. No public catalog or AppView.
  There's no push for spaces: the host re-reads the inbox and installed gadgets on launch
  and on pull-to-refresh.
- **App data:** in spaces by default, local-first (§8).

### 7. Reaching into the OS

Every one of these is something the manifest asks for and the user grants per app.

| Surface | How |
|---|---|
| Widgets | **Built (M5), rendered ahead of time.** A gadget declares `widgets` in manifest.json (id, title, families) and exports them from `main` (`export const widgets = { today: { render, timeline? } }`). The host app runs each timeline in the gadget's own sandbox (its storage and hosts) and renders every entry headless to a `ViewTreeNode` (`WidgetRenderer`), then writes the timelines to the App Group (`WidgetShelf`) after launch, when a gadget closes, is saved or installed, and reloads WidgetKit. The extension (`Apps/Host/Widgets`) is one `AppIntentConfiguration` widget ("Gadget": pick a gadget's widget) that only decodes trees and draws them with the engine's own `NodeView` (`StaticTreeView`); it never starts JavaScriptCore, so its memory doesn't depend on JSC's. **Anything a widget can't draw is drawn ahead of time** (`WidgetStills.swift`): canvases as recorded commands, views with a shader `effect` as pictures (light and dark; iOS refuses a whole widget with a Metal shader in it, so a tree without a runtime never uses one), network photos made small. `background` draws to the edges and `margins: false` takes the contents there. Pictures need the GPU, so a render in the background keeps the last ones and the rest are drawn when the app opens. A tap opens the gadget. **Buttons** (`<WidgetButton intent={{ action, args }}>`, with the action exported next to `render`) are drawn as `Button(intent:)` with a `LiveActivityIntent`, so they run in the app's process (launched in the background if needed): the app runs the action in the gadget's sandbox, saves its storage, renders its widgets again and reloads them (simulator: about 5 s from tap to the new widget, 0.2 s of it the action). **Background refresh:** when the app goes to the background it asks iOS (`BGAppRefreshTask`) to wake it when the first timeline runs out, between 15 min and an hour later (`WidgetShelf.nextRefresh`); woken, it renders every gadget's widgets again (0.67 s for Todos in the simulator) and schedules the next. iOS decides when it really runs, so a widget whose content changes at a known time should put that time in its timeline (Todos has an entry at midnight). The simulator can't schedule these; still to check on the phone. |
| Notifications | Already in the engine; namespace identifiers per app and route taps to it. |
| App Intents / Shortcuts / Siri | **Built (M5).** A gadget declares `actions` in manifest.json (id, title, optional text or number input) and exports them from `main` (`export const actions = defineActions({ add: (title) => "Added …" })`). The host app has two static intents over `AppEntity`s from the library: "Open Gadget" and "Run Gadget Action" (an action entity per declared action, plus the input), with App Shortcuts phrases ("Run ${action} in gadg.at") refreshed when the library changes. Running one builds and runs the action headless in the gadget's sandbox (`ActionRunner`, 0.24 s in the simulator with a cached build), saves its storage, returns what it said to Shortcuts/Siri, redraws its widgets, and restarts the gadget if it's open. The agent declares and tries them (`run_action`); eval prompt `siri-shopping` passes on Opus and DeepSeek. Not yet tried through Siri or the Shortcuts app (needs the phone). |
| Control Center | **Built (M5), buttons.** One configurable control ("Gadget Action", in the widget extension) that runs a gadget's Shortcuts action with no input, chosen when it's added (the app lists those actions in the App Group). Its intent runs in the app (a `LiveActivityIntent`, like widget buttons). A UI test adds it in the simulator and sees Todos' "What's Due Today" offered; tapping it is still to try on the phone. **Toggles:** a gadget declares `toggles` (id, title, symbol) and exports `defineToggles({ water: { get, set } })`; a second control ("Gadget Toggle") shows one as a switch. The host reads every toggle headless after a gadget closes, saves or acts (`ToggleRunner`, 0.11 s) and writes the states to the App Group; flipping one runs `set` in the app (a `SetValueIntent` that's also a `LiveActivityIntent`), saves, redraws widgets and writes the new state. Habits has "Drank Water Today" (simulator: `--toggle habits water on`, 0.19 s). Flipping it from Control Center is still to try on the phone. |
| Live Activities | **Built (M5).** A gadget declares `liveActivities` (id, title) and exports how each looks (`defineLiveActivities({ timer: { render, compactLeading?, compactTrailing?, minimal? } })`); it calls `startLiveActivity`/`updateLiveActivity`/`endLiveActivity` (`runningLiveActivities()` after a restart), which go to the host. The host renders every place headless in the gadget's sandbox (`LiveActivityRenderer`), compacts the trees and zlib-packs them into the ActivityKit content state, under a 3.2 KB budget of ActivityKit's 4 KB (or start fails and says why). The widget extension only draws them (Lock Screen and Dynamic Island). Recipes shows its kitchen timers: 764 bytes packed (3.4 KB as JSON); in the simulator 1.9 s for the first draw (compile), 0.57 s with the build cached. Countdowns are `<Text date dateStyle="timer">`, which ticks on its own. Updates come only from the app while it runs (push updates would need a server: later, if ever). The headless simulator can't show the Lock Screen, so it's checked by ActivityKit accepting it plus a picture of the trees; to see on the phone. |
| Home Screen | No real icons for guests; widgets and Shortcuts are the way onto the Home Screen. |
| Spotlight | **Built (M5), gadgets.** Every gadget in the library is indexed (`GadgetEntity` as an `IndexedEntity`, re-indexed when the library changes), found by name and description; opening a result runs "Open Gadget" (an `OpenIntent`). Checked in the simulator by querying the app's index (`--spotlight Hacker` finds Hacker News); opening one from Spotlight is still to try on the phone. **Items inside gadgets:** `useSearchableItems([{ id, title, subtitle?, keywords? }])` replaces the gadget's items in the phone's index (at most 500, `CSSearchableItem`s in a per-gadget domain, removed with the gadget); picking one opens the gadget and calls its `useOpenedItem(id => …)`. Todos indexes its open todos and opens a todo's details (tested headless; opening from real Spotlight is to try on the phone). |
| Share extension | **Built (M5).** A gadget declares `shareTarget` (title, accepts `text`/`url`) and exports `shareTarget = defineShareTarget(({ url, text, title }) => …)`. The share extension (`Apps/Host/Share`, text, web URLs and pages) lists the gadgets that take that kind of item (from the App Group) and queues the item in the App Group; it never runs JS. The app hands queued items to the gadget headless (`ShareRunner`, 0.17 s) at launch, when it comes to the foreground, and in the background refresh, then saves and redraws widgets. So a share lands the next time gadg.at runs, not at once. Todos takes links and text into its Inbox; a UI test shares a link from the simulator's share sheet and finds it in Todos. |
| Background | **Built.** A gadget declares `"background": { "minutes": 15…1440 }` and exports `background = defineBackground(async () => …)`. The host runs due handlers headless in the gadget's sandbox in the same `BGAppRefreshTask` as widget timelines (soonest due first, 8 s each, 20 s in all), saves storage and redraws widgets; the refresh is scheduled for the earlier of the widgets' and the handlers' due times. iOS decides when it really runs. The install sheet says how often it may run. `--background <id>` runs one in the simulator. |
| Camera, photos, contacts, calendar, health | **Built, system pickers first.** `pickPhotos` (PHPicker), `pickContact` (the contact picker) and `addEvent` (the event editor) need no permission: the user picks. Behind manifest permissions, shown in the install sheet and refused by the runtime otherwise: `camera` (`takePhoto`, `<CameraView>` with `ref.capturePhoto()`, and AR), `photos` (`savePhoto`), `contacts` (`getContacts`, the whole address book), `calendar` (`getEvents`), `health` (`health.total/daily/samples/workouts` for steps, distance, energy, heart rate, sleep, workouts; `health.save` for water and similar). Photos come back as JPEG data URLs, sized down. HealthKit needs its capability on the App ID (Next session). |
| 3D and 2.5D | **Built.** `<Scene3D>` is RealityKit as JSX (react-three-fiber in spirit): Box, Sphere, Plane, Cylinder, Cone, Text3D, Model (USDZ by URL, under the network policy), Group, Light, Particles (confetti, sparkles, fire, fireworks, snow…); PBR materials; physics with `applyImpulse` on refs; taps and drags on entities; orbit or turntable controls (our own orbit: RealityKit's built-in one put the camera inside the scene); lighting presets as generated image-based light; entities animated every frame by worklets; `ar` mode on the camera permission (where there's no AR, the simulator or a Mac, it shows as 3D framed around its contents). For ordinary views: `rotateX`/`rotateY` with `perspective`, `useDeviceMotion()` (CoreMotion into a shared value, read by worklets in the same frame), the `effect` prop with built-in Metal shaders (holographic, ripple, wave, noise, pixelate, chromatic, shine, plus glow), `<MeshGradient>` and `playHaptics` (Core Haptics patterns). Shaders are precompiled per SDK (`scripts/build-shaders.sh`); gadgets can't bring shader source, because SwiftUI only loads precompiled libraries and crashes on a runtime-compiled one. Simulator: 50 physics bodies, three particle emitters and an animated entity at 60 fps on the main thread, 117 MB for the whole app; the effects page at 59 fps once its shaders are compiled (first use hitches). Widgets show a still picture of a scene, rendered offscreen with `RealityRenderer` when the timeline is rendered (physics doesn't run in it); Live Activities don't (their 4 KB budget has no room for an image). |
| Sound | **Built.** Built-in effects, instruments and ambient beds are synthesized on the phone (no files, no network): `playSound("coin")`, `playNotes([...], { instrument })`, `useMusic("rain")`. Sounds and music from https URLs follow the network policy. Behind permissions: `microphone` (`useMicrophone()`: level, pitch and note in a shared value; `useRecorder()` to m4a data URLs) and `speech` (`useSpeechRecognition()`, on the phone where it can). The audio session mixes with other apps until a gadget listens. |
| On-device intelligence | **Built, free and offline.** `ai.generate` / `ai.generateObject` (JSON in a schema) / `ai.chat` on Apple's on-device language model (Foundation Models), streaming, with `useAIAvailability()` saying why it can't run (Apple Intelligence off, still downloading, an older phone). Vision on images: `recognizeText`, `scanBarcodes`, `classifyImage`, `detectFaces`, `removeBackground` (subject cutouts as PNG data URLs). No permission: nothing leaves the phone. |
| 2D games | **Built.** `<Scene2D>` is SpriteKit as JSX: sprites from emoji, SF Symbols, images or shapes; labels; particle presets; groups; physics with sensors and `onContact`; draggable and thrown sprites; a following camera; `push`/`setVelocity`/`getState` on refs. Widgets get a still, rendered offscreen with `SKRenderer`. |
| Making things | **Built.** `<DrawingCanvas>` (PencilKit: Apple Pencil or a finger, the system tool picker, undo, export as PNG, saved drawings), `filterImage` (Core Image looks and adjustments), `pickFile`/`pickFiles` (text, a PDF's text, data URLs) and `exportFile` (the system's save sheet). |
| Motion polish | **Built.** `celebrate()` bursts over everything; `<ParticleView>` layers over views (presets and emoji particles); hero transitions between two views with `matchedId`; animated text (`textEffect`: wave, shimmer, typewriter…); `<Lottie>` from https URLs (lottie-spm 4.6.1, the prebuilt xcframework). |
| Multiplayer | **Built on iroh, not yet tried between two phones.** `useRoom()` puts phones running the same gadget in a room, peer to peer and encrypted (QUIC); `useSharedState(room, key, initial)` is state everyone shares (the latest write wins, and newcomers get it from the others); `room.send` and `useRoomMessages` carry moments; `room.peers` is presence. Behind the `multiplayer` permission. A room is an iroh-gossip topic made from the gadget's id and the room's secret, so an invite for one gadget can't open another's rooms; messages are signed by the sender's key. Invites are `https://gadg.at/join/<gadget>#<ticket>`: the ticket (the room's secret and the inviter's addresses, IPs included) stays in the fragment, so gadg.at never sees it, and the join page hands it to the app (`at.gadg://join/…`). Nothing is stored anywhere, so a room exists while someone is in it. Rust: our own uniffi crate (`Native/gadgetnet`, iroh 1.7, iroh-gossip 0.103), built into an xcframework by `scripts/build-gadgetnet.sh` (without it, rooms say multiplayer isn't built in). It is its own product, `SwiftJSXMultiplayer`, so only the app carries it: +11.7 MB to the app binary; the widget and share extensions stay at 7.6 MB. When phones can't connect directly, traffic goes through n0's public relays (encrypted end to end); that touches open question 3, and self-hosting `iroh-relay` is the way to own it. Foreground only: iOS suspends the sockets in the background. |

### 8. Data on atproto (M6)

Andrew's direction (2026-12-15): gadgets store their data in atproto spaces by default,
can use existing lexicons, sign-in is easy, and sharing runs on spaces. The design:

- **Local-first.** A gadget reads and writes a local store in the host (in its own
  storage directory) synchronously, so it works signed out and offline. Signed in, the
  host syncs that store to the user's PDS: pending writes are pushed, and other writers'
  records are pulled and merged, on open, after writes (debounced), on foreground and on
  pull-to-refresh. Signing in later uploads what's there. Gadgets never see tokens: the
  host makes every atproto call and decides which records a gadget may touch.
- **One data space per gadget:** `at:space/<me>/at.gadg.data/<gadget key>`, not one
  personal space for everything. `space.listRecords` can't filter within a collection,
  so with one space, syncing a gadget would mean listing every gadget's records. A
  space per gadget also makes deleting a gadget's data one call, and makes sharing a
  gadget's data the same code path (its data is a space either way, personal or group).
  It costs nothing in credentials: the owner reads their own repo in their own space
  with their session, and one scope (`space:at.gadg.data?authority=self&collection=*`)
  covers all of them.
- **Generic records for a gadget's own data:** collection `at.gadg.record`, rkey = the
  item's id (a TID made on the phone), `{ type, value, updatedAt, deleted? }`. The gadget
  declares its types in manifest.json (`data: { todo: <lexicon object def> }`), in
  lexicon syntax so one validator and one TypeScript generator cover both our records and
  real lexicons. The host validates every write; the declarations generate a `.d.ts` in
  the workspace, so the on-phone checker catches wrong shapes. The agent writes them.
- **Existing lexicons.** A gadget declares the collections it uses (`lexicons` in
  manifest.json, each read or write, writes private unless marked public). Private writes
  of a real lexicon (a `community.lexicon.calendar.event`) go into the gadget's data
  space; reading public records (anyone's repo, e.g. "my latest Bluesky posts") needs no
  login. The host resolves each schema (`com.atproto.lexicon.resolveLexicon`, or the
  `_lexicon` DNS TXT record and the authority's `com.atproto.lexicon.schema` record),
  caches it, validates against it and generates its `.d.ts`. Common ones (`app.bsky.*`,
  `community.lexicon.*`) are bundled. The agent gets tools to find lexicons (by keyword,
  through a discovery service such as Lexicon Garden or UFOs' collection stats, if solid)
  and resolve them by NSID.
- **Public writes** (posting to Bluesky) are the only writes outside spaces. The install
  sheet says so in plain words ("Can post to Bluesky as you"), and the user grants it per
  gadget.
- **Auth and scopes.** A PDS accepts only scope strings listed verbatim in the client
  metadata (`@atproto/oauth-provider`: `declaredScopes.includes(scope)`), so nothing is
  decided at runtime beyond that list. The metadata lists the base scopes (gadgets, inbox,
  data spaces) plus a menu of public-write scopes: Bluesky posts, likes and follows
  (`repo:app.bsky.feed.post?action=create&action=delete` and the like;
  `LexiconAccess.publishable`). No `repo:*` fallback: adding a collection to the menu is a
  metadata redeploy we control, and a manifest asking to publish anything else is an error
  the agent sees. Sign-in asks for the base only. Granting a gadget a public write (a
  toggle on the install sheet, off by default) steps up: the host signs in again asking
  for the base plus every granted public scope, so the PDS's consent page shows the new
  one, and the session is replaced. The host still limits each gadget to its own grant.
  Sign-in is offered once at first launch (a sheet with "Not Now") but never required;
  people without an account get a "Create a Bluesky account" link. Permission sets
  (`include:`) would make the consent page friendlier. gadg.at's lexicons are published
  (2026-12-15: the account @gadg.at, `did:plc:e3khvvtmc5lyxtsnc7adkhz6`, and the
  `_lexicon.gadg.at` TXT record; `lexicons/publish.mjs`), including the set
  `at.gadg.access` (the six `space:at.gadg.*` scopes). The app still asks for raw scopes;
  switching over changes `gadgatBaseScope` and the metadata.
- **Sharing a gadget with its data:** the data moves to a group data space
  (`at:space/<author>/at.gadg.data/<group>.<rkey>`) whose members are the group, with
  write access. Each member writes into their own repo in that space, and the gadget sees
  the merge. **Editing, v1: last writer wins, per item.** An item is its rkey across all
  writers; anyone edits it by writing their version under the same rkey; the newest
  `updatedAt` wins (ties by DID); deletes are tombstones, since you can't delete someone
  else's record. Own-records-only would be simpler, but then nobody could tick off an
  item on a shared shopping list that someone else added. Clock skew can reorder
  near-simultaneous edits; fine for v1.
- **`usePersistentState` stays** for local-only state (UI preferences, drafts), but it's
  no longer what the agent reaches for first.

**As built** (2026-12-15): `useCollection`/`collection`, `useSyncStatus`, `syncNow`,
`usePublicRecords`/`listPublicRecords`, `publishRecord`/`unpublishRecord` (js/data.ts)
over `GadgetDataStore` (SwiftJSXHost: local store, LWW merge, validation, the generated
`gadget-data.d.ts`) and `DataSync` (SwiftJSXAtproto: the data spaces, group data spaces,
public records, publish with grants). Lexicons resolve through `_lexicon` DNS, then Lexicon
Garden's `resolveLexicon`; 20 common ones are bundled. Search is Lexicon Garden's
`search_lexicons` (results are third-party text, quoted to the agent as data). The host
syncs gadget data with the signed-in account, shows data and lexicon lines on the install
sheet ("Publish Bluesky posts as you, for anyone to see" as a toggle), and has "Share its
data with the group" when publishing. The agent declares `data` and `lexicons` with
set_manifest, has `find_lexicons` and `resolve_lexicon`, a "data" docs topic, and
templates (list-detail, tracker) that use `useCollection`. Tested on the local PDS
(`GadgetDataNetworkTests`) and, read-only, against public Bluesky records
(`PublicRecordsInternetTests`).

Unknowns, not testable on a local PDS (Andrew's call: no real accounts): Bluesky's PDS
limits on spaces (how many per account, records per space, rate limits on
`space.listRecords`), and whether bsky.social enables spaces at all yet. Spaces aren't
encrypted: the PDS operator can read gadget data; the account sheet says so.

**Atmosphere groups** (2026-12-15). [Atmosphere Groups](https://atmospheregroups.org)
(beta) is a proposed standard for groups on atproto that work across apps: a group is its
own DID on a group host, with permissioned spaces under it. Its `meta` space says how to
present it, its `members` space who's in it (a `membership` from the group, a
`confirmation` from each member), and each app gets spaces of its own. A group's gadgets
are for its members only: a book club makes a reading tracker, and everyone in the club
shares its data.

- **Two namespaces.** The standard's lexicons are `org.atgrp.*`; the reference host
  (opensocial.fyi, the only one running) still uses `fyi.opensocial.*` from an earlier
  draft. Both are read, the standard's first. The standard's `about` has a name, picture,
  description and website, and **no banner**; the reference host's `profile` adds a banner,
  topics, a location, "online" and links, which the group page shows when they're there.
  A group without a banner gets a gradient in a color from its DID.
- **Finding them:** the user's PDS lists the `members` spaces they have a repo in
  (`listSpaces`); that includes groups they've left, so each is confirmed by getting a read
  credential. The library shows a Groups row; a group's page shows its banner, picture,
  name, description, topics, location and links, its gadgets, and its members.
- **gadg.at in a group:** one space, `at:space/<group>/at.gadg.space/self`, with members
  allowed to read and write. Members publish gadgets into it from their own repos (the
  link names the author: `https://gadg.at/<group>/self/<rkey>?by=<did>`), and a gadget
  shared with its data keeps that data in the same space, in its own part
  (`<space>#<author>.<rkey>`, record keys prefixed `<partition>~`). One space means one
  setup step per group instead of one per gadget; a record can't point at another
  gadget's part. Membership, and so access, is the group's: someone who joins gets every
  gadget and its data, someone who leaves loses them, with nothing to update in gadg.at.
- **Setting it up takes an admin**, acting as the group: the standard does that with an
  OAuth session for the group account, which gadg.at can't get yet, and the reference host
  through its own console. The group page tells an admin what to create and others to ask
  one. Doing it from the app (the reference host's `createSpace` with service auth, or
  the group OAuth flow) is a follow-up.
- **A gadget knows its group:** `useGroup()` (name, description, topics, members with
  handle, display name, picture, admin and "me"), null outside a group. The host fills it
  in from the roster when the gadget is made for, published to or installed from a group,
  and again on each refresh; it's kept with the gadget's data. Someone whose profile
  couldn't be looked up this time keeps what the gadget had.
- **Members' faces:** names and pictures come from their public Bluesky profiles: the
  AppView (`getProfiles`, 25 at a time, its small thumbnails), or for anyone it doesn't
  know, and on the dev network, their own `app.bsky.actor.profile/self` and its blob from
  their PDS, checked against its CID (`Profiles`). The host makes each picture a 132 px
  square JPEG (about 4 KB, cached on disk by its URL) and hands it to gadgets as a `data:`
  URL. That settles open question 3 for pictures: a gadget needs no host in its manifest,
  the CDN never learns who opened which gadget, and the picture is there offline and in
  widgets (`<Image>` decodes a small `data:` URL at once, so widgets, which never load
  images, draw it). The group page shows members' faces and names, each gadget's author,
  and a few faces on each group's card.
- **Making a gadget for a group:** "Make a Gadget for <group>" on its page opens the
  create screen with the group's name, description and topics given to the agent (as data)
  and its data kept in `useCollection`; Save offers to publish it to the group, data shared.
- **Sign-in scopes** add reading groups' `meta` and `members` spaces (both namespaces) and
  writing in any `at.gadg.space`; a session from before asks to sign in again.
- **Spaces versions:** some hosts name the credential exchange `getSpaceCredential` and the
  writer list `listRepos`, and write space refs as `at://<did>/space/<type>/<skey>`; the
  client falls back to those. Our local PDS (`@atproto/pds` 0.7.1) uses the other names.

Tested on the local PDS with an account standing in for a group (`GroupNetworkTests`;
`spikes/atproto/demo-groups.mjs` makes a demo book club with a banner for the simulator).
**Not tested against a real group host** (no real accounts): the reference host's spaces
build, its `org.atgrp.policy`, and whether a member's PDS lists group spaces the same way.

## Decisions

- **Everything on the phone.** Creating, compiling, running and sharing need only the host
  app, the user's API key and their atproto account. Static files on our domain (OAuth
  client metadata, share-link fallback page) are the only hosting. Apps are never public:
  they live in spaces.
- **Our own agent harness, provider-agnostic**, not a hosted agent service and not tied
  to one model vendor.
- **The harness is Swift, not host JS** (M3). Everything it drives is Swift (the edit
  session, compiler and checker wrappers, Keychain, networking, the create screen), so
  a JS harness would have added a bridge for every tool call and stream. Reversible: the
  neutral message and tool types are small, if the host's own UI moves to SwiftJSX
  and wants the loop in JS.
- **gadg.at publishes source, not bundles.** The installing phone compiles it, so what a
  record shows is what runs, and there's one artifact to check.
- **Guests never get `native`.** Only the host's own UI does.
- **Valibot, not zod, as the preinstalled schema library** (for size and load time:
  85 KB against 563 KB, ~1 ms to load in JSC without a JIT against ~10 ms). Reversible:
  zod could come back as another preinstalled library, loaded only by apps that import it.
- **Monorepo.** The engine stays in `Sources/SwiftJSX`. Add a Swift target for hosting
  guests (runtime pool, policy, package store) that the app and its extensions share;
  `Apps/Host` for the app and extensions; `host/` for the host's own TypeScript (agent
  harness, compiler, screens); `miniapps/` for packaged first-party apps (converted from
  `examples/apps`); `lexicons/`. `Apps/iOS` stays as the engine's own test bed. The Mac
  dev loop (`swiftjsx dev`, Fast Refresh) stays for building the platform itself.

## Open questions (for Andrew)

1. **Name and domain.** *Answered:* **gadg.at** (lexicons `at.gadg.*`, client metadata
   and universal links on gadg.at). Tiny apps are "gadgets".
2. **API keys vs. normal users.** Creating and pasting a provider key is a developer-ish
   step, even with OpenRouter making it one account for every model. Options: keep it
   (power users first), or later offer an in-app subscription through a thin proxy
   that only meters and forwards requests (the agent loop still runs on the phone). That
   proxy would be the one server, for billing only.
3. **Network policy for guests.** Open `fetch` (simplest, more exfiltration risk) or hosts
   declared in the manifest and shown at install (recommended).
4. **Distribution.** TestFlight first is assumed. For the App Store, guideline 4.7 allows
   HTML5/JavaScript mini apps but (4.7.2) not exposing native platform APIs to them without
   Apple's permission, and we render natively from JSC, not in a web view. Read the
   current text and expect a conversation with Apple before submitting.

## Risks

- **Pinned to TypeScript 6** (the npm alias `typescript6`), the last JS-based TypeScript:
  checking time is measured and fine (above), but TypeScript 7 is native-only. If guests need
  newer language features, the options are a WebAssembly build (unmeasured, and JSC on
  iOS interprets WebAssembly) or living with the gap.
- **Host memory after closing apps** stays ~50–65 MB above launch on the phone (27 MB at
  launch, 92 MB right after opening and closing three apps, 79 MB 10 s later). **Not a
  leak** (200-cycle rerun, 2026-12-14): every closed runtime is freed (at most the last
  one or two are still alive when sampled), threads stay at 10, and footprint at the same
  point of JSC's collection cycle is flat from cycle 40 to 180 (75 MB, or 179 MB just
  before a collection). The earlier "100 → 136 MB" was two samples at different points
  of that cycle. What remains is JSC/malloc keeping freed pages: malloc has 418 MB
  allocated but only 40 MB in use after a collection. Worth trimming (a malloc pressure
  relief after closing) before widgets and extensions share the budget. **Tried**
  (2026-12-15): closing a runtime now calls `malloc_zone_pressure_relief` two seconds
  later (`MemoryTrim`). On a Mac it gives back nothing (36 MB "allocated" vs 3 MB in use
  are already-returned pages), so the 418 MB figure may be address space, not memory;
  measure `phys_footprint` on the phone before and after to know.
- **Widget extension memory: settled.** Widgets don't run JavaScript (the host renders
  them ahead of time); the extension links SwiftJSX only to draw trees. On the iPhone 15
  Pro Max (Release) it uses **10.6 MB, peak 12.5 MB**, drawing the Todos widget, against
  a limit of about 30 MB. The simulator overstates it: 28.7 MB before drawing and 29.1 MB
  after there, where a plain-`Text` widget extension already uses 18.2 MB (dyld-dirtied
  pages a device's shared cache avoids). If widgets ever need more room, the drawing code
  (NodeView and friends) can move to a module without JavaScriptCore.
- **A non-public JSC function** stops runaway guests (`JSContextGroupSetExecutionTimeLimit`,
  looked up at runtime). Without it a hung guest can only be abandoned (its thread keeps
  spinning). Part of the App Review question.
- **The API key hurdle** for normal users (open question 2).
- **App Review** (above): the biggest unknown for the App Store, none for TestFlight.
- **Spaces are new** (public beta since 2026-12-01): expect API changes. Blob privacy and
  the invite flow work on the reference PDS (M4); not yet tried on Bluesky's PDSes. They
  aren't encrypted, and the host says so where users pick who sees a gadget.
- **Agent quality**, especially on cheap models: the compact reference, templates, typed
  feedback and the text tool protocol are the levers; measure every preset model with the
  eval set (`swift run AgentEval`), and be honest in settings about which ones work.
- **Context trimming vs. preserved thinking:** when a conversation passes 60% of the
  model's context, the harness elides old tool output and drops old thinking blocks.
  Anthropic's newest models check that replayed history wasn't edited; with 1M-token
  contexts this is rare. Long sessions now start a fresh conversation from a summary
  between requests, which sidesteps it.
- **Guest misbehaviour:** spam, scams and abuse in shared apps. **Built** (2026-12-15):
  hide a shared gadget or block its author (a long press in "Shared with You"; blocking
  also drops their access requests), and gadg.at's takedown list
  (`https://gadg.at/blocklist.json`: record CIDs, source blob CIDs, author DIDs), which the
  host checks before it shows, installs, updates or opens a shared gadget, cached for
  offline. Taking something down is editing that file and redeploying the site. Anyone
  can write to an inbox, so reading one is bounded: blocked and taken-down senders
  aren't asked at all (their PDS never hears from the phone), at most 50 notices per
  sender, eight senders at a time.
  **Not built:** reporting, and atproto labelers. Both need someone to receive reports
  (a gadg.at moderation account or labeler service): Andrew's call.

## Milestones

Each ends with something to show on a phone, with no Mac involved from M3 on.

| | Milestone | Done when |
|---|---|---|
| **M0** | **Engine hosts guests + spikes** | Several runtimes in one process, each with its own storage, notification namespace and policy; native off for guests; clean teardown (50 open/close cycles back to baseline); a guest's crash or hang never takes the host down; headless render to a tree; screenshot and view-tree capture. Spikes measured on a device: Babel + React Compiler compile time and TypeScript check time (cold and warm) in JSC, and JSC + runtime memory in a widget extension. |
| **M1** | **Compiler on the phone** | A TSX workspace (several files) compiles in the compiler context to a bundle that runs as a guest; an edit to one file hot-updates the running guest; the warm TypeScript checker re-checks it alongside; parse, type and runtime errors come back as `file:line`. |
| **M2** | **Host app shell** | `Apps/Host`: library grid of example apps repackaged as mini-apps, launch and close each, a create screen with chat and live preview (no agent yet: edits come from a test script). |
| **M3** | **Agent on the phone** | Pick a provider and paste a key, describe an app, and it appears and changes live in the preview; the agent sees errors (and screenshots, on vision models) and fixes them; snapshots and undo; token/cost display. Works through the OpenAI-compatible and Anthropic adapters, and the eval set shows how a frontier model and a cheap model compare. |
| **M4** | **atproto** | Log in; publish into a space in your PDS (record and blobs), shared with chosen people; share link with access requests; "Shared with you"; install with a permissions sheet; updates; remix. |
| **M5** | **OS surfaces** | Widgets first, then App Intents, Control Center, Live Activities, Spotlight, share extension. |
| **M6** | **Data on atproto** | Gadgets keep their data in spaces by default (local-first, synced when signed in), declare their own record types and use existing lexicons with types in the workspace, sign in once with scopes stepped up per gadget, and share data with a group (§8). Done before the rest of M5. |
| **M7** | **Hardening** | Moderation, reporting, abuse limits, App Store readiness. |

## Next session

M0 is done except confirming widget memory inside the extension (add the "SwiftJSX
memory spike" widget from `spikes/widget`; it draws its own numbers). M1, M2 and M3 are
done (eval numbers in `evals/agent/README.md`).

M4 (atproto, as gadg.at) is built and tested end to end on two local PDSes: in
`swift test` (`GADGAT_DEV_NETWORK`, see `spikes/atproto/README.md`) and in the host in the
simulator (`--atproto-dev`): sign in, publish, share, "Shared with you", ask for access,
let in, install with the permissions sheet, open, update by CID, remix, take down.

M6 (data on atproto, §8) is built: gadget data in spaces by default, local-first; types
from the manifest; existing lexicons (bundled, DNS, Lexicon Garden); publish grants with a
step-up from a menu (Bluesky posts, likes, follows); sharing with data through a group
data space; first-launch sign-in. The agent reaches for `useCollection` first and has
`find_lexicons`/`resolve_lexicon`; eval: Opus 6/6 on the data prompts, DeepSeek 10/13, and the 3 failures
passed on a re-run after two fixes (`evals/agent/README.md`).

Next:

0. **M6 follow-ups:** switch to the permission set `include:at.gadg.access`. Tested live
   on 2026-12-15 (`spikes/atproto/live-include-test.mjs`, the test client
   `gadg.at/oauth/test-client-metadata.json`, signed in as @gadg.at): bsky.social resolves
   the set and grants its six space scopes, and `listSpaces` works on Bluesky's PDS (403
   `ScopeMissingError` for a space type that isn't granted). The token's `scope` comes back
   **expanded and normalized**, not as `include:`: `authority=self` becomes the user's DID,
   and the default actions are left out (`space:at.gadg.space?authority=*&collection=*`). So
   `scopeCoversGroups`, which compares strings verbatim, needs to compare parsed scopes
   before the switch. The local dev network also needs its own copy of the lexicons
   (its PDS resolves DIDs on its own PLC; `cfg.lexicon.didAuthority` can point it to a local account); the example mini-apps (Todos and others)
   now use `useCollection` (done); Bluesky's PDS limits
   on spaces are unknown (§8) until spaces are tried on a real PDS.
1. **M4 testing stays on a local PDS** with test accounts (Andrew's call), including gadg.at's
   deployed OAuth client (`oauthLoginWithTheDeployedClient`: the local PDS fetches the real
   client metadata) and the in-app browser sheet (`HostUITests`: the PDS's own pages in
   `ASWebAuthenticationSession`, then the `at.gadg:` callback). New-gadget badges and
   previews taken from a fresh copy (empty storage) are done.
2. **Capabilities, needs Andrew.** Xcode on this Mac has no Apple account signed in, so
   `-allowProvisioningUpdates` can't add capabilities. In the developer portal (or after
   signing Xcode in to team PP9G8NL7E7): Associated Domains on `at.gadg.app` (universal
   links), and the App Group `group.gadgat.app` on `at.gadg.app` and
   `at.gadg.app.widgets` (widgets with real data on a device), and **HealthKit** on
   `at.gadg.app` (the entitlements already ask for it; gadgets with the `health`
   permission need it). Then build with
   `GADGAT_ENTITLEMENTS=Host.entitlements GADGAT_WIDGET_ENTITLEMENTS=Widgets/Widgets.entitlements`.
3. **On the phone: done** (2026-12-14). Agent eval 10/10 with DeepSeek for $0.064, peak
   212 MB (`evals/agent/README.md`); the retained-memory rerun (Risks); widget extension
   10.6 MB (Risks). The JSC-inside-an-extension spike (`spikes/widget`) is moot: widgets
   don't run JS. The old "SwiftJSX" app (`dev.swiftjsx.host`) and the spike apps can be
   deleted from the phone.
4. **M5 so far** (2026-12-15): widget buttons (`<WidgetButton intent>`, run in the app),
   background refresh of timelines (`BGAppRefreshTask`), the agent writing widgets
   (docs, `defineWidgets`, `render_widget`, eval prompt `water`), Shortcuts and Siri
   actions (`actions` in the manifest, `defineActions`, "Run Gadget Action", eval prompt
   `siri-shopping`), a Control Center control that runs an action, and Spotlight for
   gadgets. Retained memory after closing apps is allocator retention, not a leak
   (Risks).
5. **M5 rest, built** (2026-12-15): Live Activities (Recipes' timers), Spotlight for items
   inside gadgets (Todos), the share extension (Todos' Inbox) and Control Center toggles
   (Habits' water), all in §7. The agent declares them with `set_manifest` and has docs
   topics for each. The example mini-apps use `useCollection` (M6 follow-up done).
   **Then** (2026-12-15) the missing OS pieces and 3D: a gadget's `background` handler;
   photos, camera, contacts, calendar and Health (system pickers free, the rest behind
   permissions); `<Scene3D>` on RealityKit with physics, particles, AR and widget
   snapshots; 2.5D for ordinary views (tilts, `useDeviceMotion`, Metal shader effects,
   `<MeshGradient>`, `playHaptics`). The agent has docs topics "device", "background",
   "3d" and "effects", templates `object-viewer` and `physics-toy`, and eval prompts
   `dice-3d`, `ar-plant`, `holo-card`, `photo-journal` and `steps` (§7,
   `evals/agent/README.md`).
   **Then** (2026-12-15) what expressive gadgets were missing: sound (synthesized
   effects, instruments, music, the microphone, speech to text), on-device intelligence
   (Apple's language model and Vision), 2D games on SpriteKit, making things (PencilKit,
   Core Image filters, files), motion polish (celebrations, particle layers, hero
   transitions, animated text, Lottie) and multiplayer rooms over iroh (§7). Docs topics
   "audio", "intelligence", "games", "create", "motion" and "multiplayer"; templates
   `arcade-2d` and `play-together`. Eval prompts for each (`drum-machine`, `dinner-ai`,
   `flappy`, `sketchpad`, `streak`, `tap-race`): DeepSeek 6/6 after steering games to
   Scene2D.
6. **On the phone, when Andrew's around** (after the App Group is on, for the first three):
   tap a widget button; let a background refresh happen (or trigger it from Xcode, see
   `Apps/Host/README.md`); add the Control Center control and tap it; run "Run Gadget
   Action" from Shortcuts and by asking Siri ("Run What's Due Today in gadg.at"); search
   for a gadget in Spotlight and open it; start a Recipes timer and see it on the Lock
   Screen and in the Dynamic Island; search for a todo and open it; share a link from
   Safari to Todos; add the "Gadget Toggle" control for Habits and flip it.
   For the new pieces:
   - Run a background handler (`--background <id>`, or let iOS do it).
   - Pick a photo, a contact and an event, and take a photo with `<CameraView>`.
   - Read today's steps once HealthKit is on.
   - Open the `physics-toy` and `object-viewer` templates and watch frame rate and memory (50 bodies with particles ran at 60 fps in the simulator).
   - Place the AR plant on a desk.
   - Tilt the holographic card.
   - Feel the haptic presets.
   - Play sounds and notes; check a tuner with `useMicrophone` and dictation with `useSpeechRecognition`.
   - Run `ai.generate` on a phone with Apple Intelligence (an iPhone 15 Pro or later), and `removeBackground` on a photo.
   - Draw with a finger (and Apple Pencil on an iPad) in `<DrawingCanvas>`.
   - **Multiplayer on two phones:** open the `play-together` template, share the invite by Messages, tap it on the other phone, play a game. Try it on the same Wi-Fi and with one phone on cellular (then traffic may go through n0's relays).
   - **Beat Pad's frame rate.** In the simulator it runs at 13–16 fps; every other example runs at 60. It is the animated `<MeshGradient>` behind the 96-cell step grid: either alone runs at 60. The app's main thread is idle more than half the time and waits on the simulator's GPU forwarding (`RB::SurfacePool::wait_image_queue`). Capping the gradient at 30 fps, giving it its own layer, dropping materials, shadows, animations or text in the cells changed nothing. Measure it with `--gallery` on the phone; if it's slow there too, the fix is in the runtime, not in Beat Pad.
7. **M7 so far:** privacy manifests for the app and both extensions (required-reason
   APIs audited from the Release binaries, `Apps/Host/README.md`) and the Local Network
   usage string (multiplayer on the same Wi-Fi); bounded inbox reads (Risks). Release builds still refuse plain http
   to the local network, so local model servers (Ollama, LM Studio) only work from Debug
   builds; opening that in Release also opens it to guests (open question 3).
8. **Atmosphere groups** (2026-12-15, §8): a group's page (banner, picture, name, topics,
   location, links, gadgets, members), "Make a Gadget for <group>", and publishing into a
   group with its data shared, all tested on the local PDS with a stand-in group. Next: try
   it against the reference host (opensocial.fyi) with a test group once Andrew is OK with
   that, and set up the group's gadg.at space from the app instead of the host's console.
   **Gadgets see their group** (done, 2026-12-15): `useGroup()` gives its name, topics and
   members (handles, Bluesky display names, admins, which one is me), live and kept with
   the gadget's data for offline and widgets; the agent has docs "groups"; the Book Club
   example uses it (whose pick, everyone's progress, RSVPs). **Members' pictures** (done,
   2026-12-15): on the group page and in `useGroup()` as small `data:` URLs (no network
   for the gadget, there offline and in widgets); the Book Club shows them.
