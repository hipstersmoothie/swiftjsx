# Vision: tiny apps you vibe into existence and share

*Written 2026-12-14, at the end of the session that built SwiftJSX. This is the plan going
forward; `README.md` and `TODO.md` still describe the engine as it is today.*

## The idea

SwiftJSX started as "write SwiftUI apps in React". It works: real React in JavaScriptCore,
rendered as native SwiftUI, with worklets, charts, maps, lists that scroll 100k rows at
120 fps, Fast Refresh to a device, and seventeen example apps plus a Bluesky client to prove it.

But it isn't really a library people will adopt to ship App Store apps. What it **is** is a
toolkit for something else:

> **An iOS app where you talk to an agent, and it builds you a tiny app.** The tiny app is
> just a small JavaScript program written against SwiftJSX, so it can be saved, shared with
> friends, remixed, and loaded instantly, with no App Store, no Xcode, no install. Because it
> renders as real SwiftUI, it looks and feels native. And it can reach into the OS:
> widgets, notifications, Shortcuts, Control Center, Live Activities.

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

## The pieces

```
 ┌──────────────── Host app (iOS) ──────────────────┐        ┌──── Agent service ─────┐
 │ Library · Chat with agent · Share/Install sheet  │◀──────▶│ Claude (claude-opus-5-5)│
 │ ┌─────────────┐ ┌─────────────┐                  │ device │ sandbox: swiftjsx build│
 │ │ guest app A │ │ guest app B │  one JSXRuntime  │ feed-  │ tools: write, typecheck,│
 │ │ (JSContext) │ │ (JSContext) │  per app, policy │ back   │ preview, publish        │
 │ └─────────────┘ └─────────────┘  enforced in Swift│        └───────────┬────────────┘
 │ Extensions: Widgets · Controls · Live Activities │                    │
 │ · App Intents · Share                            │                    │
 └──────────────────────┬───────────────────────────┘                    │
                        │ OAuth, records, blobs                          │
                        ▼                                                ▼
              User's PDS (atproto): <ns>.app records with bundle + source blobs
              AppView (later): indexes apps from the firehose for discovery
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

### 2. The mini-app format

A mini-app is a package of a few small files:

| File | What |
|---|---|
| `manifest.json` | id, name, icon (SF Symbol + color, or an image), description, `sdkVersion`, requested capabilities, declared widgets / intents / controls, `forkedFrom` |
| `app.js` | the production bundle (`swiftjsx build` output; React and SwiftJSX come from the host's runtime, so this is tiny) |
| `source/` | the TSX the agent wrote, so anyone can remix it |
| `preview.png` | a screenshot for share cards |

The host ships the runtime for each supported `sdkVersion`; a bundle names the one it was
built against. The entry point exports more than an `App`: `widgets`, `intents`,
`controls`, so the host can find each OS surface without running the whole app.

### 3. The host app

An iOS app (XcodeGen like `Apps/iOS`, new target, say `Apps/Host`) with:

- **Library:** your apps and installed apps, as a grid of icons. Tap to launch full-screen
  with a host-owned way out (swipe down or a small close affordance).
- **Chat:** describe an app, watch it appear and change live as the agent works (the device
  hot-reloads like `npm run dev` does today), then keep it, tweak it, or share it.
- **Share / install:** a link opens the host, shows the card and the permissions the app
  asks for, and installs on confirm.

Recommendation: write the host's own screens in SwiftJSX too (a privileged "system app",
the only one allowed the `native` backend). It's the best dogfooding there is, and the chat
and library are exactly the kind of UI the toolkit is good at. The launcher, sandboxing and
extensions are Swift.

### 4. The agent

- **Model:** `claude-opus-5-5`.
- **Where it runs:** recommended Anthropic's Managed Agents: Anthropic hosts the loop and a
  per-session container. The container gets Node and this repo's CLI (`swiftjsx build`,
  `tsc`), and our custom tools cover the device side. The alternative is our own server
  running a Messages API tool loop, if we want full control or cheaper hosting.
- **Tools:** write/edit files and build/typecheck (in the sandbox); `preview` (push the
  bundle to the user's phone); `device_feedback` (console output, the red-box error,
  a screenshot, a dump of the view tree); `publish`.
- **What it reads:** an SDK reference written for models, generated from the `.d.ts`
  files plus the README's feature list and Gotchas; a handful of the example apps as
  patterns; the React Compiler bail-out list as rules to follow.
- **Cheapest first step (M2a):** no backend at all. Run Claude Code against a
  `swiftjsx create`d workspace with `swiftjsx dev` serving it; the host app loads from the
  dev server (that already works over the LAN), and a small addition to the dev server
  sends logs, errors and screenshots back from the device. That proves the loop before we
  build any service.

### 5. AT Protocol

- **Login:** atproto OAuth (PAR + DPoP). Probably as a backend-for-frontend, since we need
  a service for the agent anyway; it also gets longer-lived sessions than a public native client.
- **Lexicons:** under a namespace we own (needs a domain; see the open questions).
  `<ns>.app` is the published app (manifest fields, plus blobs for the bundle, source and
  preview, plus `forkedFrom` as a strong ref). Later: `<ns>.install`, `<ns>.like`.
- **Sharing:** `https://<domain>/app/<did>/<rkey>`, a universal link into the host with a
  web page fallback (the card, "Get the app"). Installs pin a CID; a new version shows up
  as "update available" and never changes silently.
- **Remix:** "Remix" starts an agent session seeded with the app's source; the result
  records `forkedFrom`.
- **Discovery:** first by links and by listing the `<ns>.app` records of people you follow;
  later an AppView that indexes the collection from Jetstream.
- **App data:** local and per-app by default. Shared data (a group shopping list, a
  leaderboard) goes through one host API (`useShared(...)` or so), so the backing can
  change. Public data: records in the user's repo. Private or group data: atproto
  permissioned data ("spaces"). **Research its status first**; if it isn't usable yet,
  run a small sync service of our own keyed by DIDs behind the same API.

### 6. Reaching into the OS

Every one of these is something the manifest asks for and the user grants per app.

| Surface | How |
|---|---|
| Widgets | One widget extension with an `AppIntentConfiguration`: pick an app and one of its widgets. The extension runs the guest's `widgets.<name>.timeline()` and renders it headless to a tree; a static subset of `NodeView` draws it. Buttons map to App Intents that call the guest's handler. **Spike first:** widget extensions have a tight memory limit (about 30 MB); if JSC + React doesn't fit, the host app renders timelines ahead of time into the App Group and the extension only draws trees. |
| Notifications | Already in the engine; namespace identifiers per app and route taps to it. |
| App Intents / Shortcuts / Siri | Static intents ("Open app", "Run action") with `AppEntity`s for installed apps and the actions each declares. |
| Control Center | A configurable `ControlWidget`: toggle or button bound to a guest action. |
| Live Activities | ActivityKit, rendered from a headless tree; updated by the app or by push. |
| Home Screen | No real icons for guests; widgets and Shortcuts are the way onto the Home Screen. |
| Spotlight | Index installed apps (and content they declare) with Core Spotlight. |
| Share extension | "Send to…" any app that declares the types it accepts. |
| Background | `BGTaskScheduler` refresh calling a guest's `background` handler, within iOS's limits. |
| Camera, photos, contacts, calendar, health | New curated engine APIs as apps need them, each behind a permission. |

## Decisions and recommendations

- **Monorepo.** The engine stays in `Sources/SwiftJSX`. Add a Swift target for hosting
  guests (runtime pool, policy, package store) that the app and its extensions share;
  `Apps/Host` for the app and extensions; `miniapps/` for packaged first-party apps
  (converted from `examples/apps`); `agent/` for the service; `lexicons/`. `Apps/iOS`
  stays as the engine's own test bed.
- **Guests never get `native`.** Only the host's own UI does.
- **Build on the server, run on the phone.** esbuild and Babel (the React Compiler) don't
  run on iOS; the agent's sandbox builds. On-device builds aren't a goal.
- **Prove the loop before the platform.** M2a (local agent + device feedback) comes before
  any login, backend or sharing.

## Open questions (for Andrew)

1. **Name and domain.** Needed for the lexicon namespace, universal links and the OAuth
   client metadata URL.
2. **Who pays for the agent?** Per-user API keys, a subscription, or free while it's a
   friends-and-family TestFlight.
3. **Network policy for guests.** Open `fetch` (simplest, more exfiltration risk) or hosts
   declared in the manifest and shown at install (recommended).
4. **Distribution.** TestFlight first is assumed. For the App Store, guideline 4.7 allows
   HTML5/JavaScript mini apps but (4.7.2) not exposing native platform APIs to them without
   Apple's permission, and we render natively from JSC, not in a web view. Read the
   current text and expect a conversation with Apple before submitting.

## Risks

- **App Review** (above): the biggest unknown for the App Store, none for TestFlight.
- **Widget memory** with a JS engine inside the extension: spike in M0.
- **Permissioned data in atproto** may not be ready: keep shared data behind our own API.
- **Agent quality** on long-tail APIs: the model-facing SDK reference and the device
  feedback loop are the levers; measure with an eval set of app prompts once M2 works.
- **Guest misbehaviour:** spam, scams and abuse in shared apps. Report/hide in the host,
  atproto labelers for moderation, and a CID blocklist the host checks.

## Milestones

Each ends with something to show on a phone.

| | Milestone | Done when |
|---|---|---|
| **M0** | **Engine hosts guests** | Several runtimes in one process, each with its own storage, notification namespace and policy; native off for guests; clean teardown (50 open/close cycles back to baseline); a guest's crash or hang never takes the host down; headless render to a tree; widget-extension memory measured. |
| **M1** | **Host app shell** | `Apps/Host` on the simulator: a library grid of the example apps repackaged as mini-apps, launch and close each, install a package from a URL. |
| **M2a** | **Local agent loop** | Claude Code builds an app in a workspace; the phone shows it live; errors, logs and screenshots flow back from the device to the agent. |
| **M2b** | **Hosted agent + chat** | Chat in the host app drives a hosted agent (Managed Agents or our own loop); a new app appears without a Mac. |
| **M3** | **atproto** | Log in; publish to your repo; share link; install from a link with a permissions sheet; updates; remix. |
| **M4** | **OS surfaces** | Widgets first, then App Intents, Control Center, Live Activities, Spotlight, share extension. |
| **M5** | **Shared data** | Apps with data shared among friends (spaces, or our fallback). |
| **M6** | **Hardening** | Moderation, reporting, abuse limits, App Store readiness. |

## Next session

M0, then the start of M1. Concretely:

1. Audit the engine for process-wide singletons and per-bundle paths (notifications,
   AsyncStorage, localStorage, files, fonts, the image cache is fine to share, URL handling,
   haptics/speech/locator ownership) and make each per-runtime.
2. Add the guest policy and enforce it at the Swift boundaries (`Services.swift`,
   `WebHost.swift`, `OpenURL.swift`, `Media.swift`'s location).
3. Teardown and containment, with Swift tests that run two guests side by side, kill one,
   and check the other and memory.
4. Headless render of a component to a serializable tree.
5. A widget extension spike measuring JSC + `runtime.production.js` under its memory limit.
6. Define `manifest.json`, package two or three of `examples/apps` as mini-apps, and stand
   up `Apps/Host` with a library grid that launches them.
