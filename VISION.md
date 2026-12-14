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
   OpenAI-compatible · Anthropic ·       User's PDS: <ns>.app records
   Gemini · on-device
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
  - **Next lever:** a big app's first build (4 s) is the slow part. Cache compiled files
    on disk by content hash between sessions.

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
runtime enforces. The host generates the entry that renders `main`'s default export; the
bundle isn't stored yet (it's rebuilt from `source/`, then cached on disk by content), so
`app.js` and `preview.png` arrive with publishing (M4).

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
  and estimated cost per app), atproto account.

As built (M2, `Apps/Host`): the library is a grid of the bundled examples and the user's
own apps; tapping one builds it (from the on-disk cache after the first time) and opens it
in its own guest runtime in a sheet, so swiping down is the way out and ends it. A long
press offers Edit (your apps), Remix (a copy of an example, with `forkedFrom`) and Delete.
The create screen is the live preview above a panel (Chat, Problems, View Tree with a
screenshot button, Files) and a composer that plays scripted turns (`ScriptStep`) until
the agent arrives. Its logic is `EditSession` in `SwiftJSXHost`, tested by `swift test`.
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
  - *Google Gemini*, native.
  - *Apple's on-device Foundation Models* (via a Swift bridge): free and offline, but small.
    Probably not for building apps; good for side jobs like naming an app, picking an icon
    or summarizing a change.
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
    agent picks one and fills it in instead of starting from nothing.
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
  *helper* model for small jobs (names, icons, summaries, condensing long histories).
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
  client metadata, share-link fallback page) are the only hosting. Apps are never public:
  they live in spaces.
- **Our own agent harness, provider-agnostic**, not a hosted agent service and not tied
  to one model vendor.
- **The harness is Swift, not host JS** (M3). Everything it drives is Swift (the edit
  session, compiler and checker wrappers, Keychain, networking, the create screen), so
  a JS harness would have added a bridge for every tool call and stream. Reversible: the
  neutral message and tool types are small, if the host's own UI moves to SwiftJSX
  and wants the loop in JS.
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

1. **Name and domain.** Needed for the lexicon namespace, universal links and the OAuth
   client metadata URL.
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
- **Host memory after closing apps** stays ~65 MB above launch on the phone (25 MB at
  launch, ~90 MB after opening and closing three apps), and doesn't grow over 40 open/close
  cycles (98 → 115 MB, with swings while JSC collects). Per-guest image caches (M2) didn't
  change it much, so it's likely JSC/malloc keeping freed pages; worth a closer look before
  widgets and extensions share the budget.
- **Widget memory** with a JS engine inside the extension: ~13 MB measured in an app
  process; still to confirm inside an extension (`spikes/widget`, add the large widget).
- **A non-public JSC function** stops runaway guests (`JSContextGroupSetExecutionTimeLimit`,
  looked up at runtime). Without it a hung guest can only be abandoned (its thread keeps
  spinning). Part of the App Review question.
- **The API key hurdle** for normal users (open question 2).
- **App Review** (above): the biggest unknown for the App Store, none for TestFlight.
- **Spaces are new** (public beta since 2026-12-01): expect API changes, and verify blob
  privacy and the invite flow early in M4. They aren't encrypted; say so where users pick
  who can see an app.
- **Agent quality**, especially on cheap models: the compact reference, templates, typed
  feedback and the text tool protocol are the levers; measure every preset model with the
  eval set (`swift run AgentEval`), and be honest in settings about which ones work.
- **Context trimming vs. preserved thinking:** when a conversation passes 60% of the
  model's context, the harness elides old tool output and drops old thinking blocks.
  Anthropic's newest models check that replayed history wasn't edited; with 1M-token
  contexts this is rare. Long sessions now start a fresh conversation from a summary
  between requests, which sidesteps it.
- **Guest misbehaviour:** spam, scams and abuse in shared apps. Report/hide in the host,
  atproto labelers for moderation, and a CID blocklist the host checks.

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
| **M6** | **Shared data** | Apps with data shared among friends, in atproto spaces. |
| **M7** | **Hardening** | Moderation, reporting, abuse limits, App Store readiness. |

## Next session

M0 is done except confirming widget memory inside the extension (add the "SwiftJSX
memory spike" widget from `spikes/widget`; it draws its own numbers). M1, M2 and M3 are
done, with M3's polish:

- **The eval:** both models pass 10/10 on the Mac, in the same harness as the phone.
  Claude Opus 5.5 costs $0.08 an app. DeepSeek V4.1 Flash (OpenRouter) now costs $0.007
  an app at a median of 9.5 calls, after the stop, screenshot, plan and docs changes in §5.
  Numbers are in `evals/agent/README.md`.
- **Chat:** it's kept with each app, and a draft survives a killed app.
- **Long sessions:** compacted into a summary between requests.
- **Settings:** a guided key flow (in-app browser, Paste) and eval ratings in the model list.

Next:

1. **On the phone, with it unlocked:** `--agent-model openrouter:deepseek/deepseek-v4.1-flash
   --agent-eval` (about $0.10). It gives pass/fail and peak memory per app with the agent,
   compiler and checker open; the simulator peaked at 348 MB, but it has a JIT and the
   phone doesn't. Then `--open todos hacker-news recipes --cycle 40` for the retained-memory
   rerun.
2. **Then M4, atproto,** once open question 1 (name/domain) settles the lexicon namespace
   and OAuth client metadata:
   - Log in.
   - Publish into a space in your PDS (record and blobs), shared with chosen people.
   - Share links with access requests, "Shared with you", install with a permissions sheet.
   - Updates and remix.
