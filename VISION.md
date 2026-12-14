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

Stays the core. Work needed to host guests (milestone 0):

- **One runtime per guest.** `JSXRuntime.load(app:sourceURL:)` already takes source as a
  string. But some services assume one runtime per process: `NotificationHub.shared.attach`,
  the AsyncStorage folder (`Files.swift`, keyed by the bundle identifier) and
  `localStorage.json` (`WebHost.swift`). Every per-app resource needs a per-guest root.
- **A guest policy.** A `GuestPolicy` (or similar) handed to the runtime: which
  capabilities this app was granted (network, location, notifications, haptics are free…),
  its storage root, its notification namespace, whether `openURL` may leave the app. The
  Swift side enforces it; JS just gets a rejection with a clear message.
- **Clean teardown.** Closing an app frees its context, timers, sockets, URLSession tasks,
  display links and worklet context. Test: open and close 50 apps, memory returns to baseline.
- **Containment.** A guest's uncaught error or infinite loop never takes the host down.
  JS already runs on its own thread, so the host UI stays live; a "force quit" abandons the
  guest's thread and context.
- **Headless render to a tree.** Render a component once and get the op tree as data, no
  window. Widgets, Live Activities and share previews all need this.
- **Capture for the agent.** A screenshot of a running guest (as an image the model can
  see) and a compact dump of its view tree (types, text, frames, accessibility labels).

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
- **TypeScript type checking, on the phone.** Types are the agent's best feedback: a
  wrong prop or a missing field is caught before anything runs, with the exact fix in the
  message. A third JSContext keeps a TypeScript language service warm, so after an edit
  only the changed file is re-checked. It loads only what guests can use: a small ES lib (no
  DOM), React's types, SwiftJSX's `.d.ts`, and the preinstalled libraries' types. Checks
  run beside the hot reload rather than blocking it: the preview updates at once, and the
  diagnostics go back to the agent (the `typecheck` tool, and after every edit). Dev-mode
  prop validation in the engine (naming the prop and what it accepts) still catches what
  slips through at runtime.
- **Risk and spike:** speed without a JIT. Targets on a recent iPhone, for a 300-line
  app: compile under ~2 s per edit; type check under a few seconds warm, with the cold
  start (loading `typescript.js` and the `.d.ts` files) paid once, in the background, when
  the create screen opens. If Babel is too slow, use Sucrase for TS/JSX while iterating
  and run the React Compiler only when the user keeps or shares the app. If the checker is
  too slow, trim the libs, check only on demand, or snapshot a warmed-up program.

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
  `typecheck`; `run` (hot-update the preview); `logs` and `errors`; `screenshot` (an image of the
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
- **Apps live in a space in the author's PDS, never in public.** We never store anyone's
  apps, and nothing about an app goes in the public repo. Publishing uploads the bundle,
  source and preview as blobs and writes the `<ns>.app` record that references them,
  both into an **atproto space** (permissioned data). The record keeps the blobs alive: a
  PDS deletes unreferenced blobs after a grace period. Spaces went to public beta on
  2026-12-01 and are enabled across the network, Bluesky's PDSes included.
- **Who can see an app:** the space's members, and nobody else.
  - The author's account is the space authority. Members are DIDs, so "share with…" is a
    picker over the people you follow (or typed handles), and the host calls `putMembers`.
  - One space per audience (say "Friends", "Family", or one just for a small group) rather
    than one per app by default, since a space grants read access all-or-nothing. A new app
    can start in a private space with only its author.
  - *Reading* is all from the phone: the reader's PDS issues a short-lived delegation token;
    the host exchanges it with the space host (`authorizeSpaceSync`) for a credential; then
    `getRecord` and `space.getBlob` straight from the author's PDS. There's no relay for
    spaces, so the host keeps its own copy of what it has installed and polls for updates.
  - *Caveats to design around:* spaces control access but don't encrypt, so the author's
    PDS operator can read them. Restricting a space to *our* app needs a client attestation
    key, which wants a server, so we don't restrict by app. **Test early:** that a blob
    referenced only from a space record is *not* served by the public
    `com.atproto.sync.getBlob`, including between `uploadBlob` and the space write. If it
    is, apps aren't private, and we'd encrypt blobs with a key kept in the space record.
- **Sharing:** `https://<domain>/app/<did>/<space>/<rkey>`, a universal link into the host.
  The link alone grants nothing: if you're a member, the app installs; if not, the host
  sends an access request that the author approves in their app (our own invite flow;
  spaces don't have one). The fallback web page is static and shows no app details, just
  "open in the app". Installs pin a CID; a new version shows up as "update available"
  and never changes silently.
- **Remix:** "Remix" opens a create chat seeded with the app's source; the result records
  `forkedFrom`.
- **Discovery:** only through spaces you're in: the host lists the apps in every space
  you're a member of ("Shared with you"), plus links. No public catalog or AppView.
- **App data:** local and per-app by default. Shared data (a group shopping list, a
  leaderboard) goes through one host API (`useShared(...)` or so). Public data: records in
  the user's repo. Private or group data: records in a space, the same machinery as
  shared apps (a group shopping list is a space whose members are the group).

### 7. Reaching into the OS

Every one of these is something the manifest asks for and the user grants per app.

| Surface | How |
|---|---|
| Widgets | One widget extension with an `AppIntentConfiguration`: pick an app and one of its widgets. The extension runs the guest's `widgets.<name>.timeline()` and renders it headless to a tree; a static subset of `NodeView` draws it. Buttons map to App Intents that call the guest's handler. **Spike first:** widget extensions have a tight memory limit (about 30 MB); if JSC + React doesn't fit, the host app renders timelines ahead of time into the App Group and the extension only draws trees. |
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
  client metadata, share-link fallback page) are the only hosting. Apps are never public:
  they live in spaces.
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

- **Compile and type-check time on the phone** without a JIT (spike in M0; Sucrase and
  on-demand checking as fallbacks).
- **Widget memory** with a JS engine inside the extension (spike in M0).
- **The API key hurdle** for normal users (open question 2).
- **App Review** (above): the biggest unknown for the App Store, none for TestFlight.
- **Spaces are new** (public beta since 2026-12-01): expect API changes, and verify blob
  privacy and the invite flow early in M4. They aren't encrypted; say so where users pick
  who can see an app.
- **Agent quality** on long-tail APIs: the model-facing SDK reference and the screenshot /
  view-tree feedback are the levers; measure with an eval set of app prompts once M3 works.
- **Guest misbehaviour:** spam, scams and abuse in shared apps. Report/hide in the host,
  atproto labelers for moderation, and a CID blocklist the host checks.

## Milestones

Each ends with something to show on a phone, with no Mac involved from M3 on.

| | Milestone | Done when |
|---|---|---|
| **M0** | **Engine hosts guests + spikes** | Several runtimes in one process, each with its own storage, notification namespace and policy; native off for guests; clean teardown (50 open/close cycles back to baseline); a guest's crash or hang never takes the host down; headless render to a tree; screenshot and view-tree capture. Spikes measured on a device: Babel + React Compiler compile time and TypeScript check time (cold and warm) in JSC, and JSC + runtime memory in a widget extension. |
| **M1** | **Compiler on the phone** | A TSX workspace (several files) compiles in the compiler context to a bundle that runs as a guest; an edit to one file hot-updates the running guest; the warm TypeScript checker re-checks it alongside; parse, type and runtime errors come back as `file:line`. |
| **M2** | **Host app shell** | `Apps/Host`: library grid of example apps repackaged as mini-apps, launch and close each, a create screen with chat and live preview (no agent yet: edits come from a test script). |
| **M3** | **Agent on the phone** | Paste a key, describe an app, and it appears and changes live in the preview; the agent sees screenshots and errors and fixes them; snapshots and undo; token/cost display. |
| **M4** | **atproto** | Log in; publish into a space in your PDS (record and blobs), shared with chosen people; share link with access requests; "Shared with you"; install with a permissions sheet; updates; remix. |
| **M5** | **OS surfaces** | Widgets first, then App Intents, Control Center, Live Activities, Spotlight, share extension. |
| **M6** | **Shared data** | Apps with data shared among friends, in atproto spaces. |
| **M7** | **Hardening** | Moderation, reporting, abuse limits, App Store readiness. |

## Next session

M0, then M1. Concretely:

1. **Compile-time spike first** (it's the riskiest assumption): run standalone Babel with
   the TypeScript/JSX transforms, the React Compiler, `cli/worklets-plugin.mjs` and
   react-refresh in a JSContext on a device or simulator, compile one of `examples/apps`,
   and report times (cold and per edit). Try Sucrase for comparison. Then the same for
   type checking: a TypeScript language service in a JSContext with only the guest libs
   (small ES lib, React, SwiftJSX's `.d.ts`), cold start and warm re-check after an edit.
2. Audit the engine for process-wide singletons and per-bundle paths (notifications,
   AsyncStorage, localStorage, files, fonts, URL handling, haptics/speech/locator
   ownership; the image cache is fine to share) and make each per-runtime.
3. Add the guest policy and enforce it at the Swift boundaries (`Services.swift`,
   `WebHost.swift`, `OpenURL.swift`, `Media.swift`'s location).
4. Teardown and containment, with Swift tests that run two guests side by side, kill one,
   and check the other and memory.
5. Headless render to a serializable tree; screenshot and view-tree capture of a guest.
6. A widget extension spike measuring JSC + `runtime.production.js` under its memory limit.
7. Then M1: the compiler context, the linker, the warm type checker, hot updates and
   `file:line` errors.
