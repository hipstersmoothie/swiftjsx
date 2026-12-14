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
install the app, add an API key, describe what you want. The agent, the compiler and the
running app all live on the phone.

Identity and sharing come from **AT Protocol**: you log in with your Bluesky / atproto
account, your apps live in your own repo as records, a share link is an AT URI, and
private or group data can live in atproto's permissioned "spaces" when they're available.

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
 │  │ (@anthropic-ai/sdk over  │◀─────│ worklets, refresh; tiny linker│      │
 │  │  the engine's fetch)     │bundle└──────────────────────────────┘      │
 │  └───────┬──────────────────┘                                            │
 │          │ hot update, errors, logs, screenshots, view tree              │
 │  ┌───────▼──────┐ ┌──────────────┐   one JSXRuntime per guest,           │
 │  │ guest app A  │ │ guest app B  │   policy enforced in Swift            │
 │  └──────────────┘ └──────────────┘                                       │
 │  Extensions: Widgets · Controls · Live Activities · App Intents · Share  │
 └───────┬──────────────────────────────────────────┬───────────────────────┘
         │ Messages API (user's key)                │ atproto OAuth, records, blobs
         ▼                                          ▼
   api.anthropic.com                     User's PDS: <ns>.app records
                                         (bundle + source + preview blobs)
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

`cli/bundler.mjs` today: esbuild resolves imports, strips TypeScript, transforms JSX and
bundles to an IIFE; Babel runs the React Compiler, the worklets plugin
(`cli/worklets-plugin.mjs`) and react-refresh per file. On the phone:

- **A compiler JSContext** in the host loads a standalone Babel build plus those plugins:
  TypeScript and JSX transforms, React Compiler, worklets, react-refresh.
- **A tiny linker replaces esbuild.** Each file becomes a module function; only relative
  imports, plus `react`, `swiftjsx` and the preinstalled libraries, which resolve to the
  runtime (as they already do for `react` and `swiftjsx`). No minifying needed.
- **No npm on the phone.** A curated set of libraries ships inside the host's runtime, the
  ones already tested here (zustand, jotai, date-fns, zod, immer, nanoid…), and the agent's
  reference lists them.
- **Incremental and hot.** An edit recompiles one file and hot-updates the running guest
  in place, using the mechanism that already re-runs `app.js` and calls
  `performReactRefresh()`. State survives edits, as with Fast Refresh today.
- **Errors map to `file:line`** in the agent's workspace: parse errors, React Compiler
  bail-outs (as rules to fix, not warnings) and runtime errors with source positions.
- **No type checking at first.** `tsc` in JSC without a JIT is likely too heavy. Lean on
  parse errors, the React Compiler's diagnostics, and dev-mode prop validation in the
  engine that names the prop and what it accepts. Measure `tsc` later.
- **Compile time (measured, `spikes/compiler`):** on an iPhone 15 Pro Max with no JIT, the
  full Babel pipeline (React Compiler, worklets, Refresh, TS, JSX, modules) loads in
  163 ms (3.5 MB), builds a 337-line app in 0.64 s cold, and recompiles an edited file in
  0.1–0.5 s (0.8 s for a 400-line file). Well under the ~2 s target, so Babel it is.
  The React Compiler is ~60% of it; skipping it while iterating is a 4–5x lever if ever
  needed. Sucrase (10–40x faster) isn't needed. An app compiled this way runs in
  `JSXRuntime` as is.

### 3. The mini-app format

A mini-app is a package of a few small files:

| File | What |
|---|---|
| `manifest.json` | id, name, icon (SF Symbol + color, or an image), description, `sdkVersion`, requested capabilities, declared widgets / intents / controls, `forkedFrom` |
| `app.js` | the compiled bundle (React and SwiftJSX come from the host's runtime, so this is tiny) |
| `source/` | the TSX the agent wrote, so anyone can remix it |
| `preview.png` | a screenshot for share cards |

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
- **Settings:** API key, usage (tokens and estimated cost per app), atproto account.

The host's own screens are written in SwiftJSX (a privileged "system app", the only one
allowed the `native` backend). It's the best dogfooding there is, and chat, library and
settings are exactly the kind of UI the toolkit is good at. The launcher, sandboxing and
extensions are Swift.

### 5. The agent, on the phone

- **Harness:** our own tool loop on the Messages API, written in TypeScript and running in
  the host's privileged JS, using the official `@anthropic-ai/sdk` over the engine's
  `fetch` and streams. First check that the SDK runs in JSC (it should: fetch, streaming
  bodies, `TextDecoderStream` and `AbortController` are all there).
- **Model:** `claude-opus-5-5`, adaptive thinking, streaming. Prompt-cache the big
  system prompt (the SDK reference): it's the user's money, and caching is the biggest
  saving. Enable the API's server-side refusal fallback. Show tokens and estimated cost.
- **Tools, all local:** list/read/write/edit files in the app's workspace; `compile`;
  `run` (hot-update the preview); `logs` and `errors`; `screenshot` (an image of the
  preview); `view_tree`; `ask_user` (a question in the chat, with choices);
  `set_manifest` (name, icon, capabilities, widgets).
- **What it reads:** an SDK reference written for models, generated from the `.d.ts` files
  plus the README's feature list and Gotchas; a few of the example apps as patterns; the
  React Compiler bail-out list as rules.
- **The key:** stored in the Keychain; it never goes anywhere but `api.anthropic.com`.
  v1 is a guided flow: open the Claude Console in an in-app browser, create a key, paste.
  That's still a hurdle for normal users; see the open questions.

### 6. AT Protocol, without a server

- **Login:** atproto OAuth (PAR + DPoP) as a public native client, straight from the phone.
  The only hosting needed is the client metadata JSON at an https URL: a static file.
- **Lexicons:** under a namespace we own (needs a domain). `<ns>.app` is the published app
  (manifest fields, plus blobs for the bundle, source and preview, plus `forkedFrom` as a
  strong ref). Later: `<ns>.install`, `<ns>.like`.
- **Sharing:** `https://<domain>/app/<did>/<rkey>`, a universal link into the host with a
  static web fallback page (it can fetch the record from the PDS in the browser and show the
  card). Installs pin a CID; a new version shows up as "update available" and never
  changes silently.
- **Remix:** "Remix" opens a create chat seeded with the app's source; the result records
  `forkedFrom`.
- **Discovery:** by links, and by listing the `<ns>.app` records of people you follow, from
  their PDSes. An AppView that indexes the firehose is optional and later.
- **App data:** local and per-app by default. Shared data (a group shopping list, a
  leaderboard) goes through one host API (`useShared(...)` or so). Public data: records in
  the user's repo. Private or group data: atproto permissioned data ("spaces"). **Research
  its status first**; until it's usable, private shared data is out of scope rather than
  a server of ours.

### 7. Reaching into the OS

Every one of these is something the manifest asks for and the user grants per app.

| Surface | How |
|---|---|
| Widgets | One widget extension with an `AppIntentConfiguration`: pick an app and one of its widgets. The extension runs the guest's `widgets.<name>.timeline()` and renders it headless to a tree; a static subset of `NodeView` draws it. Buttons map to App Intents that call the guest's handler. Widget extensions have a tight memory limit (about 30 MB). Measured (`spikes/widget`, in the app process): a widget-sized render costs about 13 MB (context 2.5, runtime 2, JSXRuntime 2.3, render 6.5 MB, 91 ms), so it likely fits next to the extension's own ~10 MB, with little room. To confirm inside the extension; a widget runtime without the worklet VM and JS thread saves some. Fallback: the host app renders timelines ahead of time into the App Group and the extension only draws trees. |
| Notifications | Already in the engine; namespace identifiers per app and route taps to it. |
| App Intents / Shortcuts / Siri | Static intents ("Open app", "Run action") with `AppEntity`s for installed apps and the actions each declares. |
| Control Center | A configurable `ControlWidget`: toggle or button bound to a guest action. |
| Live Activities | ActivityKit, rendered from a headless tree; updated by the app. (Push updates would need a server: later, if ever.) |
| Home Screen | No real icons for guests; widgets and Shortcuts are the way onto the Home Screen. |
| Spotlight | Index installed apps (and content they declare) with Core Spotlight. |
| Share extension | "Send to…" any app that declares the types it accepts. |
| Background | `BGTaskScheduler` refresh calling a guest's `background` handler, within iOS's limits. |
| Camera, photos, contacts, calendar, health | New curated engine APIs as apps need them, each behind a permission. |

## Decisions

- **Everything on the phone.** Creating, compiling, running and sharing need only the host
  app, the user's API key and their atproto account. Static files on our domain (OAuth
  client metadata, share-link fallback page) are the only hosting.
- **Our own agent harness on the Messages API**, not a hosted agent service.
- **Guests never get `native`.** Only the host's own UI does.
- **Monorepo.** The engine stays in `Sources/SwiftJSX`. Add a Swift target for hosting
  guests (runtime pool, policy, package store) that the app and its extensions share;
  `Apps/Host` for the app and extensions; `host/` for the host's own TypeScript (agent
  harness, compiler, screens); `miniapps/` for packaged first-party apps (converted from
  `examples/apps`); `lexicons/`. `Apps/iOS` stays as the engine's own test bed. The Mac
  dev loop (`swiftjsx dev`, Fast Refresh) stays for building the platform itself.

## Open questions (for Andrew)

1. **Name and domain.** Needed for the lexicon namespace, universal links and the OAuth
   client metadata URL.
2. **API keys vs. normal users.** Pasting a Console key is a developer-ish step. Options:
   keep it (power users first), or later offer an in-app subscription through a thin proxy
   that only meters and forwards requests (the agent loop still runs on the phone). That
   proxy would be the one server, for billing only.
3. **Network policy for guests.** Open `fetch` (simplest, more exfiltration risk) or hosts
   declared in the manifest and shown at install (recommended).
4. **Distribution.** TestFlight first is assumed. For the App Store, guideline 4.7 allows
   HTML5/JavaScript mini apps but (4.7.2) not exposing native platform APIs to them without
   Apple's permission, and we render natively from JSC, not in a web view. Read the
   current text and expect a conversation with Apple before submitting.

## Risks

- **Widget memory** with a JS engine inside the extension: ~13 MB measured in an app
  process; still to confirm inside an extension (`spikes/widget`, add the large widget).
- **A non-public JSC function** stops runaway guests (`JSContextGroupSetExecutionTimeLimit`,
  looked up at runtime). Without it a hung guest can only be abandoned (its thread keeps
  spinning). Part of the App Review question.
- **The API key hurdle** for normal users (open question 2).
- **App Review** (above): the biggest unknown for the App Store, none for TestFlight.
- **Permissioned data in atproto** may not be ready: shared private data waits for it.
- **Agent quality** on long-tail APIs: the model-facing SDK reference and the screenshot /
  view-tree feedback are the levers; measure with an eval set of app prompts once M3 works.
- **Guest misbehaviour:** spam, scams and abuse in shared apps. Report/hide in the host,
  atproto labelers for moderation, and a CID blocklist the host checks.

## Milestones

Each ends with something to show on a phone, with no Mac involved from M3 on.

| | Milestone | Done when |
|---|---|---|
| **M0** | **Engine hosts guests + spikes** | Several runtimes in one process, each with its own storage, notification namespace and policy; native off for guests; clean teardown (50 open/close cycles back to baseline); a guest's crash or hang never takes the host down; headless render to a tree; screenshot and view-tree capture. Spikes measured on a device: Babel + React Compiler compile time in JSC, and JSC + runtime memory in a widget extension. |
| **M1** | **Compiler on the phone** | A TSX workspace (several files) compiles in the compiler context to a bundle that runs as a guest; an edit to one file hot-updates the running guest; errors come back as `file:line`. |
| **M2** | **Host app shell** | `Apps/Host`: library grid of example apps repackaged as mini-apps, launch and close each, a create screen with chat and live preview (no agent yet: edits come from a test script). |
| **M3** | **Agent on the phone** | Paste a key, describe an app, and it appears and changes live in the preview; the agent sees screenshots and errors and fixes them; snapshots and undo; token/cost display. |
| **M4** | **atproto** | Log in; publish to your repo; share link; install from a link with a permissions sheet; updates; remix. |
| **M5** | **OS surfaces** | Widgets first, then App Intents, Control Center, Live Activities, Spotlight, share extension. |
| **M6** | **Shared data** | Apps with data shared among friends, on atproto. |
| **M7** | **Hardening** | Moderation, reporting, abuse limits, App Store readiness. |

## Next session

M0 is done except confirming widget memory inside the extension (add the "SwiftJSX
memory spike" widget from `spikes/widget`; it draws its own numbers). Next is M1, the
compiler on the phone, starting from `spikes/compiler`:

1. Move the spike's compiler into the repo proper (`host/compiler/`): built by
   `npm run build` into a resource the host loads into its own JSContext, with tests
   that compile fixtures in JSC and run them as guests.
2. Preinstalled libraries in the runtime (zustand + middleware, TanStack Query, date-fns,
   zod, immer, nanoid, jotai) as `__swiftjsx_modules` entries, so the other example apps
   run when compiled on the phone.
3. Incremental builds: cache each file's output by content hash, relink, and hot-update
   the running guest (`hotUpdate` + `performReactRefresh()`), keeping state.
4. Errors as `file:line`: Babel parse errors with code frames, React Compiler bail-outs
   as rules, and runtime errors mapped back through per-module line offsets (or source
   maps).
5. Then M2: `manifest.json`, the example apps as mini-apps, `Apps/Host` with a library
   grid launching each in its own guest runtime.
