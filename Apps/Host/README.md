# Host

The iOS host app (M2 and M3 in `VISION.md`): a library of mini-apps, each run in its own
sandboxed guest runtime, and a create screen where an app is built on the phone.

```sh
npm install && npm run build          # at the repo root: runtime, compiler, type checker
cd Apps/Host && xcodegen generate
open Host.xcodeproj                   # set your team to run on a device
```

- **Library:** gadg.at's look from the site (`Brand.swift`: the cream, or plum at night, dotted
  page, ink-outlined "stickers" on hard shadows that sink when pressed, the sparkle mark,
  rounded type). From the top: **Jump Back In** (recently opened gadgets, each as its screen
  last looked: `Recents.swift`), Shared with You, Groups, **My Gadgets** (or "Make your
  first gadget"), From Friends, and **Made with gadg.at**, the examples in `miniapps/` as
  cards with a picture of their first screen (bundled as resources, compiled on the phone
  the first time each is opened, then from the on-disk build cache).
  - Tapping one grows it out of its icon or card (a zoom transition) into its splash, its
    glyph on its color, until it runs. Over it, a bar: Close, its name, and ⋯ (Edit or Remix,
    Share…, Share Link, Like, Report). Swiping down also closes it, ending its runtime.
    Long-press in the library for the same, Delete, and a preview of its screen.
  - **Full screen:** ⋯ → Full Screen takes the bar and the status bar away, leaving a small
    button beside the Dynamic Island: a tap leaves full screen, holding it shows Close and
    the rest. The gadget opens that way next time. A gadget can open full screen
    (`"fullScreen": true` in its manifest) or go in and out itself (`useFullScreen()`); the
    person's choice wins. **Account → Open Gadgets Full Screen** opens every gadget as a
    full-screen page (bar kept) instead of a sheet. The gadget is drawn in one hosting
    controller (`GadgetStage.swift`) that moves between the sheet and full screen, so a
    game or a video carries on through the switch.
  - **Add to Home Screen** (⋯, or long-press in the library; `HomeScreen.swift`): the gadget
    gets an icon of its own on the Home Screen, with its name, that opens straight into it as a
    full-screen page, like an app. iOS lets no app add an icon, but Safari does: a sheet says
    what will happen, then Safari opens `https://gadg.at/homescreen#id=…&name=…&color=…&icon=…`
    (Safari even when another browser is the default: `x-safari-https:`), which says how
    (⋯ → Share → View More → Add to Home Screen → Add). Added, it's a web app whose page hands
    straight to `at.gadg://open/<id>?from=home` (no prompt): about 1 s from the tap to the
    gadget with gadg.at in the background, 1.3 s from a cold start, in the simulator. The
    gadget, its name and its icon (a 180 px PNG drawn here) are all in the fragment, which
    browsers never send, so gadg.at's server never learns which gadget it is.
  - **Standalone:** opened from its icon, the gadget is the whole app (`Library.standalone`,
    `AppRoot` in `HomeScreen.swift`): the app's root instead of the library, edge to edge, with
    no bar, no corner control and nothing to swipe away. From a cold start nothing else is
    drawn first: the app delegate sees the link when the scene is new, and when it's restored
    (the link comes after the first frame) the library waits until the app is active. Back in
    front some other way (gadg.at's own icon, the app switcher: iOS doesn't say which), the
    gadget gets its bar back, so the library is never out of reach; its icon again takes the
    bar away. Another gadget's icon swaps it; a widget, Siri or a gadg.at link closes it onto
    the library. The create screen, open, keeps its work: the icon does nothing then.
  - The gallery's pictures are in `Assets.xcassets/ExampleShots` (light and dark), taken
    by `scripts/example-shots.sh <simulator udid> [example…]`: each example run fresh,
    with no data. Bluesky, Odd One Out and Pokédex have none and show their icon's art
    (real people's posts, a multiplayer error in builds without it, and a franchise's artwork).
- **First launch:** three pages (make it, use it, share it), then signing in, or Not Now.
  `--welcome <page>` shows them.
- **Account (your picture once you're signed in):** sign-in, requests, groups, and the
  AI model.
- **Connect an AI** (`AgentSetup.swift`): making a gadget without a key opens it. OpenRouter or
  Claude in a few steps (open the site, paste the key, which a free request checks:
  `KeyCheck.swift`), another provider, or a scripted demo first (`ScriptStep.demo`).
  `--setup [provider] [--connected]` shows it, `--demo` plays the demo.
- **AI Model (in Account):**
  - Providers: OpenRouter (its public model catalog, with prices), Anthropic (the Claude presets), OpenAI, or any OpenAI-compatible server by base URL.
  - Keys go in the Keychain, one per provider.
- **Create (+):** a conversation like Messages, with the live app as a shrunk phone above it (the corner button opens it full screen), or beside it where there's room (iPad and Mac, below). The gadget's name at the top opens Problems / View Tree / Files.
  The agent keeps building when you leave the app: on iOS 26 each request is a
  continued-processing task (`BackgroundBuild.swift`, `at.gadg.app.build.*`), shown in a Live
  Activity with what it's doing and how far along it is, where it can be stopped. Earlier
  iOS gets UIKit's half minute. The Simulator has no BGTaskScheduler, so try it on a phone.
  - With a model and key set up, you describe the app and the agent builds it. The chat shows its replies, what it did, the build status after each edit, and choices when it asks you something.
  - Stop cancels the agent; Undo, on the last request's line in the chat (like Undo Send), puts the app back to how it was before it.
  - Under the chat: tokens and cost for this session and for the app.
  - `--demo-agent` plays the scripted tip splitter (`ScriptStep.tipSplitter`), with a type error on purpose in turn 3 that turn 4 fixes; `--new` with it opens the create screen.
  - Save adds the app to the library.

## iPad and Mac

One app for all three. On Apple silicon Macs it's the iPad app ("Designed for iPad"), so what's
done for an iPad is done for a Mac. Layouts go by the room there is, not by the device
(`Device.swift` has the few things that do go by it: the words "phone", "iPad" and "Mac", and
no Add to Home Screen on a Mac).

- **Create, side by side** (`CreateLayout.swift`, `Workspace.swift`): from 700 points wide, the
  chat is a pane beside the live gadget; narrower, it's under it, as on a phone. It's one
  layout, so the gadget carries on when a window is resized. One bar runs across the top, its
  parts over the panes they're about: the gadget's name and whether it's saved; what it's shown
  as (iPhone or iPad, with that device's size class), restart and full screen; the code and
  Save. The lines between panes drag, and their widths are kept. Before anything's said, the
  chat's pane has ideas to start from (`StartPanel`); the model and the cost are under the
  message box. The agent is told the gadget will be used in wide windows too (`Editor.roomNote`).
- **Code** (`CodePanel.swift`): a third pane from 1100 points, a sheet below that. Files are tabs,
  in color with line numbers, and can be selected, copied and searched (⌘F). It's for reading:
  changes are asked for in the chat.
- **Gadgets** open as a page (`presentationSizing(.page)`), so they get columns where they have
  them (Notes). The library's cards are bigger, and as many to a row as fit.
- **Keyboard:** Return sends, Shift-Return is a new line, and the message box keeps the
  keyboard. ⌘N new gadget, ⌘S save, ⌘, account, ⌥⌘I code and problems, ⇧⌘F full screen, ⌘R
  restart the gadget (in Create, too), ⌘. stop building, Escape closes a gadget or leaves full screen. They're in
  the menu bar (`HostCommands`).
- **One window:** the open gadget and the create screen belong to the app (`Library.shared`), so
  a second window would fight the first over them (`UIApplicationSupportsMultipleScenes`).

`scripts/mac.sh [arguments…]` builds it and runs it on this Mac; with `SHOTS=<folder>` and
`--shots <seconds…>` it saves pictures of the window (they come out of the app itself, so it
needs no Screen Recording permission). `--demo-agent --edit <gadget id>` opens Create on a gadget. The iPad's UI tests skip themselves on a phone:

```sh
xcodebuild test -project Host.xcodeproj -scheme Host \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' -only-testing:HostUITests/PadUITests
```

Everything except the SwiftUI lives in `SwiftJSXHost` and `SwiftJSXAgent`, covered by
`swift test` (`MiniAppTests`, `EditSessionTests`, `AgentTests`, `ProviderTests`).

## gadg.at (atproto)

The account button signs in with an atproto handle (the browser sheet is the user's PDS),
through the client metadata at `https://gadg.at/oauth/client-metadata.json`. Then:

- **Share…** (long-press one of your gadgets; `ShareSheet.swift`): first where it's shared
  now (each with its link, and Stop Sharing), then one place to share it next, and one
  button. Sharing again where it already is updates it at the same link.
  - **Everyone:** an `at.gadg.gadget` record in the user's public repo, listed on
    gadg.at/gadgets. Link `https://gadg.at/<did>/<rkey>`; anyone can install it, signed in or
    not, and each copy keeps its own data. The first time asks to sign in again for
    `repo:at.gadg.gadget` (`OAuthClient.gadgatPublicGadgetScope`), so plain sign-in never
    asks to write publicly.
  - **People I Choose:** one of the user's lists (a space, "Friends"); add people by handle
    (checked as they're added) or from who they follow. They get a notice and the gadget
    shows under **Shared with You**. The link (`https://gadg.at/<did>/<list>/<rkey>`) lets
    anyone else ask to be added.
  - **An atmosphere group** they're in that has gadg.at set up.
  - The picture is a fresh copy run with no data; the last one is reused.
- **Account:** requests to let in, who's in each group, sign out.
- **Gadget data** syncs to a space per gadget in your PDS once you're signed in (before
  that it stays on the phone, and moves up on sign-in). Publishing with **Share its data
  with the group** moves it to a group space everyone in the group writes.
- **First launch** offers sign-in once ("Not Now" skips it; a link makes a Bluesky account).
- Installing shows what a gadget may do first, including its data and lexicons; a gadget
  that publishes (Bluesky posts, likes, follows) gets a toggle, off by default, and turning
  it on signs in again to add that scope; an update (a new record CID) gets the same
  sheet and a badge, never a silent change. **Remix** copies it into a new gadget of yours.

**Without real accounts**, against two local PDSes (`spikes/atproto`, `node dev-network.mjs 2585`),
in a Debug build in the simulator (one account at a time; each run signs in as the one given):

```sh
ARGS="--atproto-dev http://127.0.0.1:2585"
xcrun simctl launch booted at.gadg.app $ARGS --atproto-login alice.test hunter2-alice.test --publish todos Friends bob.test2
xcrun simctl launch --terminate-running-process booted at.gadg.app $ARGS --atproto-login carol.test hunter2-carol.test --request-access <link>
xcrun simctl launch --terminate-running-process booted at.gadg.app $ARGS --atproto-login alice.test hunter2-alice.test --approve-requests --account
xcrun simctl launch --terminate-running-process booted at.gadg.app $ARGS --atproto-login bob.test2 hunter2-bob.test2 --install-shared
```

Public gadgets: `--publish-public todos` publishes one for everyone (signing in again for the
scope) and reads it back with no account; without `--atproto-login`, `--open-link <url>` and
`--install-link <url>` run signed out. (In zsh, `$ARGS` doesn't split: write the flags out.)
The share sheet's UI test (`HostUITests/PublishUITests.swift`) shares with a person on a list,
then with everyone, then stops sharing with everyone:

```sh
TEST_RUNNER_GADGAT_DEV_NETWORK=http://127.0.0.1:2585 xcodebuild test -project Host.xcodeproj -scheme Host \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:HostUITests/PublishUITests
```

**Atmosphere groups:** with `node demo-groups.mjs http://127.0.0.1:2585` run on the dev network, alice.test
is in two groups, and she and bob have profiles with pictures (read from their PDSes, as there's no AppView). `--show-groups` opens the first group's page (`gadgat-groups.png`,
`gadgat-group.png`); `--publish-group todos` publishes Todos into it with its data shared:

```sh
xcrun simctl launch --terminate-running-process booted at.gadg.app $ARGS --atproto-login alice.test hunter2-alice.test --publish-group todos --show-groups
```

**The examples past their first screen** (`HostUITests/ExamplesUITests.swift`): Beat Pad
edits the grid and plays, Starfall plays a round to "Play again", Sketchbook draws, saves,
opens the sketch and its Looks. Screenshots are attachments, and PNGs in `TEST_RUNNER_SHOTS`
when it's set. About 80 s:

```sh
TEST_RUNNER_SHOTS=/tmp/example-shots xcodebuild test -project Host.xcodeproj -scheme Host \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:HostUITests/ExamplesUITests
```

**The browser sign-in sheet** has a UI test (`HostUITests/SignInTests.swift`) that signs in
as a person would: Account, the handle, the system's "Continue", the PDS's own sign-in and
consent pages in the sheet, and the `at.gadg:` callback. It uses gadg.at's real client (the
local PDS fetches `https://gadg.at/oauth/client-metadata.json`), so it needs the internet too.
It's skipped without the variable; about 25 s:

```sh
TEST_RUNNER_GADGAT_DEV_NETWORK=http://127.0.0.1:2585 xcodebuild test -project Host.xcodeproj \
  -scheme Host -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Each writes `Documents/host.log` and screenshots (`gadgat-*.png`). Measured in the
simulator: sign-in plus the first refresh 0.8 s, publish 3.4 s (a new group, blob, record,
notice), install 40–60 ms after the sheet.

**Universal links** need the App ID to have Associated Domains (and, since
`Host.entitlements` also carries the widgets' App Group, `group.gadgat.app`); then build
with `GADGAT_ENTITLEMENTS=Host.entitlements` (off by default so device builds sign with
the team's wildcard profile).

## Widgets

Gadgets' widgets are rendered by the app ahead of time and drawn by the widget extension
(`Widgets/`, one configurable widget, "Any Gadget") with no JavaScript; see VISION.md §7. They
meet in the App Group `group.gadgat.app` (`widgets/index.json`, a timeline file per
widget and size, and `extension.json`, the extension's own memory).

iOS lists kinds of widget, not gadgets, so there's one entry and it asks which gadget as it's
added (`promptsForUserConfiguration`); people add one for each gadget they want. The list has
all of the person's gadgets: one that designed no widget shows its icon (`WidgetShelf.Item.tile`,
`Shared/GadgetTile.swift`), and so does a size none of a gadget's widgets come in. ⋯ > Add Widget
(`AddWidgetSheet`, or `--add-widget <gadget id>`) shows how.

- Simulator builds always have the App Group (the simulator doesn't check provisioning).
- Device builds have it once the App IDs do: build with
  `GADGAT_ENTITLEMENTS=Host.entitlements GADGAT_WIDGET_ENTITLEMENTS=Widgets/Widgets.entitlements GADGAT_SHARE_ENTITLEMENTS=Share/Share.entitlements`.
  Until then the widget draws a bundled sample (the Todos widget) with its memory in red.
- `--widgets` logs how long the timelines took and what the extension reported.
- `WidgetUITests/testEachWidgetAsksForItsGadget` adds two widgets with a different gadget each
  (`TEST_RUNNER_GADGAT_WIDGET_GADGET=<name>`).
- `HostUITests/WidgetUITests` adds the widget to the simulator's Home Screen through
  SpringBoard (`TEST_RUNNER_GADGAT_WIDGET_TEST=1`; it edits the Home Screen), and taps a
  todo's circle in it: the count drops from 3 to 2 about 5 s after the tap, with the app
  launched in the background for it (the action itself 0.19 s, redrawing Todos' widgets
  0.76 s; the rest is the launch and WidgetKit). `--reset-app <id>` clears a gadget's data
  at launch.

Widget buttons: a gadget's widget uses `<WidgetButton intent={{ action, args }}>` and
exports the action next to `render` (`widgets.today.actions.complete`). The extension
draws it as `Button(intent: WidgetButtonIntent)` (`Shared/`, compiled into both targets);
as a `LiveActivityIntent` it runs in the app's process, which runs the action in the
gadget's sandbox (`WidgetRenderer.perform`), saves its storage, renders the gadget's
widgets again and reloads them.

On the iPhone 15 Pro Max (Release) the extension uses **10.6 MB, peak 12.5 MB**, drawing
the Todos widget; the limit is about 30 MB. In the simulator: the three Todos timelines
render in 0.69 s (cached build), and the extension uses 28.7 MB before drawing and 29.1 MB
after; a plain widget extension already uses 18.2 MB there (simulator footprints run
high).

## Export as an App

Leaving gadg.at: ⋯ > Export as an App… (`ExportAppSheet`, or `--export-app <gadget id>`) hands
over a zip with an Xcode project that runs the gadget as an app of its own. It's there for the
person's own gadgets and the ready-made ones; someone else's has to be remixed first.

- `StandaloneExport` (SwiftJSXHost) writes the project: the gadget, a little generated Swift
  (its widgets, toggles, Shortcuts actions), the icon, Info.plists (a purpose for
  every permission, since the engine's code refers to them all), a README and an AGENTS.md. `XcodeProject` writes the `.xcodeproj`, so nobody needs
  XcodeGen. `leavesBehind(_:)` says what needs gadg.at and won't work there.
- The project's Swift is small because the rest is in two products of this package:
  `SwiftJSXStandalone` (the app) and `SwiftJSXStandaloneWidgets` (its widget extension).
  **Their public API, and the package's name and URL, are what exported apps build against.**
- **The engine comes from GitHub at the commit the app was built from** (`SWIFTJSX_REVISION`,
  set by `scripts/testflight.sh`, which won't upload a commit that isn't on GitHub). Upload from
  `main`: a commit that only a deleted or squashed branch had can disappear, and then the
  projects exported by that version no longer build. Debug builds follow `main`.
- Include My Data adds `MyData/` (left out of Release builds) and `Records.json`.
- `scripts/check-standalone.sh [gadget…]` exports gadgets and builds them in Release against this
  checkout. Run it after changing any of the above.
- The app and every exported README link https://gadg.at/guides/standalone
  (`site/public/guides/standalone.html`). Keep that page there and in step with the sheet.

## Measuring on a device

Launch arguments run the app by themselves and write `Documents/host.log` (and HOST
lines on the console) plus screenshots:

```sh
xcrun devicectl device process launch --device <udid> --terminate-existing at.gadg.app \
  --open todos hacker-news recipes --create-demo --cycle 40
xcrun devicectl device copy from --device <udid> --domain-type appDataContainer \
  --domain-identifier at.gadg.app --source Documents/host.log --destination host.log
```

- `--open <name>…`: opens each example twice (the second time from the build cache).
- `--create-demo`: plays the whole script, a screenshot per turn, and saves the app.
- `--cycle <n>`: opens and closes examples n times, with memory before and after.
- `--agent-demo`: the same script played as a model (`DemoProvider`) through the real
  agent loop and chat, with a screenshot per turn. No network, no cost.
- `--agent <prompt>`: the model from Settings builds an app from the prompt. The log has
  the outcome, model calls, tokens, cost, problems and the transcript.
- `--agent-eval [id…]`: the agent eval (`evals/agent/prompts.json`, bundled) with the
  model from Settings: PASS/FAIL, calls, time, cost and peak memory per app, graded as
  `swift run AgentEval` grades it. Add `--agent-model openrouter:<id>` (or
  `anthropic:<preset>`) with the key in `SWIFTJSX_AGENT_KEY` to set the agent up first.
- `--settings`: opens the agent settings at the end (for a screenshot).
- `--widgets`: waits for the widget timelines, then logs their render time and the
  widget extension's memory (add the gadg.at widget first).
- `--run-action <gadget id> <action> [input]`: runs a gadget's Shortcuts action the way
  "Run Gadget Action" does, and logs what it said.
- `--spotlight <words>`: logs which of the app's Spotlight items match.
- `--home-screen <gadget id> [open]`: makes the gadget's Home Screen page link (its icon drawn
  as a PNG) and logs how long it took and how long the link is; `open` then opens it, as
  Continue in Safari does. `--site <url>` (Debug) uses another copy of the page.
  `HostUITests/HomeScreenUITests` adds Water to the simulator's Home Screen the way a person
  would and opens it from the icon: alone, from a cold start, in the background, open over the
  library and from the library, and with its bar back after gadg.at's own icon
  (`TEST_RUNNER_GADGAT_HOME_SCREEN_TEST=1`; it edits the Home Screen). About 4 minutes, then 2
  more to take the icon off again (each tap while the
  Home Screen jiggles waits out XCTest's 60 s for animations to end;
  `TEST_RUNNER_GADGAT_HOME_SCREEN_KEEP=1` leaves it, and `testOpenTheIcon` just taps it).
  Until gadg.at serves `/homescreen`, give it a local copy over https:

  ```sh
  openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 7 -subj /CN=localhost \
    -addext subjectAltName=DNS:localhost -addext basicConstraints=critical,CA:TRUE
  xcrun simctl keychain <udid> add-root-cert cert.pem
  # serve site/public over https on :8767, with /homescreen → homescreen.html, then:
  TEST_RUNNER_GADGAT_HOME_SCREEN_TEST=1 TEST_RUNNER_GADGAT_SITE=https://localhost:8767/homescreen \
    xcodebuild test -project Host.xcodeproj -scheme Host -destination 'id=<udid>' -only-testing:HostUITests/HomeScreenUITests
  ```

  Not /home, nor plain http: in the Simulator, `openURL` stalls for a minute on a URL whose
  path is `/home` (it issues a sandbox extension for the path, and /home is an automount on a
  Mac), and there's no `x-safari-http:`.
- `--live-activity <gadget id> <activity> <props JSON>`: starts a gadget's Live Activity
  the way the gadget would (`"@in:N"` in the props means N seconds from now), logs its
  packed size and render time, and saves a picture of every place to
  `Documents/live-activity.png` (the headless simulator can't show the Lock Screen).
- `--share <gadget id> <url or text>`: queues an item as the share extension would and
  hands it to the gadget. `--share-sheet <url>` opens the system share sheet on a link
  (`HostUITests/ShareUITests` picks gadg.at and Todos in it, then finds the link in
  Todos' Inbox).
- `--toggle <gadget id> <toggle> on|off`: flips a gadget's Control Center toggle as the
  control would, and logs the new state.
- `--gallery …`: screenshots for `evals/agent/gallery/make_gallery.py`; a
  `seed-data.json` next to the app (`{ "<type>": [{ "id"?, "value" }] }`) is put in its
  data store first. Each app's main-thread frame rate, hitches and memory go to the log.
- `--background <gadget id>`: runs the gadget's background handler now, as the
  background refresh would, and logs what happened.
- `--background-refresh`: runs what the background refresh task runs (every widget
  again, then schedules the next) and logs how long it took. The simulator can't
  schedule the real task (`BGTaskSchedulerErrorDomain` 1); on the phone, background the
  app, pause it in Xcode and run
  `e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"at.gadg.app.widgets.refresh"]`.

iPhone 15 Pro Max (no JIT), first run:

| | |
|---|---|
| Open todos / hacker-news / recipes, first time (compile) | 1.6 s / 0.73 s / 3.5 s to first render |
| Open again (build cache) | 0.15 s / 0.05 s / 0.13 s |
| Create screen: blank app running | 0.25 s after opening |
| Each scripted turn (build + hot update + type check) | 0.16–0.22 s (build 79–138 ms, check 71–80 ms) |
| Memory | 25 MB at launch; 57–87 MB with a small app open, 262 MB with recipes (images); 164–198 MB in the create screen; ~90–100 MB after closing |
| 40 open/close cycles | 25 s; 98 → 115 MB (no steady growth) |
| 200 cycles (`--cycle 200`, logs malloc, threads, runtimes still alive) | flat: 75 MB after each collection, 179 MB before one; closed runtimes freed; 10 threads |

## Privacy manifests

The app and both extensions carry a `PrivacyInfo.xcprivacy` (App Store Connect rejects
uploads, TestFlight ones too, that use required-reason APIs without one). They declare
no tracking, no collected data, and two API reasons: UserDefaults for the app's own
settings (`CA92.1`) and file timestamps of files in the container and App Group
(`C617.1`). When code changes, check a Release build for new required-reason symbols:

```sh
cd build/device/Build/Products/Release-iphoneos
for b in Host.app/Host Host.app/PlugIns/Widgets.appex/Widgets Host.app/PlugIns/Share.appex/Share; do nm -u "$b"; done | grep -E \
  '_(f?l?stat|fstatat|getattrlist\w*|mach_absolute_time|f?statv?fs)$|UserDefaults|systemUptime|ModificationDate|CreationDate|VolumeAvailable|SystemFree|activeInputModes'
```

Lottie ships its own manifest. iroh's Rust code adds only `fstat` (file sizes, covered
by `C617.1`). Release builds don't allow plain http to the local network
(`NSAllowsLocalNetworking` is Debug only), so a custom provider on a Mac (Ollama, LM
Studio) works from Debug builds only for now; allowing it in Release would also open
local http to guests that declare such hosts, which is the guest network policy's call.

## TestFlight

`scripts/testflight.sh` archives the app with its extensions and capabilities (App Group,
Associated Domains, HealthKit) for team PP9G8NL7E7 and uploads it; the build number is the
time (UTC), so each run is a new build of `MARKETING_VERSION`. Once, before the first run:

1. Sign Xcode in to an account on the team (Xcode > Settings > Accounts), or make an App
   Store Connect API key with Admin access and pass it as `ASC_KEY_PATH` (the .p8),
   `ASC_KEY_ID` and `ASC_ISSUER_ID`. Automatic signing then registers the three App IDs,
   turns their capabilities on and makes the distribution certificate and profiles.
2. `scripts/testflight.sh --archive` (registers `at.gadg.app` and the extensions).
3. In App Store Connect: Apps > + > New App, iOS, name gadg.at, bundle ID `at.gadg.app`.
4. `scripts/testflight.sh`. After processing (5–30 min) the build is in TestFlight; answer
   the export compliance question there (the app uses HTTPS and iroh's QUIC/TLS, standard
   encryption) and add internal testers. External testers need Beta App Review.

The icon is gadg.at's grid mark (three gadgets and a fourth being made), `brand/out/logo-mark.png` from `node brand/build.mjs`, flattened (no alpha).
