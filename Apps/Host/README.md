# Host

The iOS host app (M2 in `VISION.md`): a library of mini-apps, each run in its own
sandboxed guest runtime, and a create screen where an app is built on the phone.

```sh
npm install && npm run build          # at the repo root: runtime, compiler, type checker
cd Apps/Host && xcodegen generate
open Host.xcodeproj                   # set your team to run on a device
```

- **Library:** the examples in `miniapps/` (bundled as resources, compiled on the phone
  the first time each is opened, then from the on-disk build cache) and your own apps.
  Tap to open in a sheet; swipe down to close, which ends the app's runtime. Long-press
  for Edit, Remix or Delete.
- **Create (+):** the live preview, then Chat / Problems / View Tree / Files. The
  composer plays the scripted tip splitter (`ScriptStep.tipSplitter`) one turn at a time
  (or ▶ for all). Turn 3 leaves a type error on purpose, and turn 4 fixes it. Save
  adds the app to the library.

Everything except the SwiftUI lives in `SwiftJSXHost` and is covered by `swift test`
(`MiniAppTests`, `EditSessionTests`).

## Measuring on a device

Launch arguments run the app by themselves and write `Documents/host.log` (and HOST
lines on the console) plus screenshots:

```sh
xcrun devicectl device process launch --device <udid> --terminate-existing dev.swiftjsx.host \
  --open todos hacker-news recipes --create-demo --cycle 40
xcrun devicectl device copy from --device <udid> --domain-type appDataContainer \
  --domain-identifier dev.swiftjsx.host --source Documents/host.log --destination host.log
```

- `--open <name>…`: opens each example twice (the second time from the build cache).
- `--create-demo`: plays the whole script, a screenshot per turn, and saves the app.
- `--cycle <n>`: opens and closes examples n times, with memory before and after.

iPhone 15 Pro Max (no JIT), first run:

| | |
|---|---|
| Open todos / hacker-news / recipes, first time (compile) | 1.6 s / 0.73 s / 3.5 s to first render |
| Open again (build cache) | 0.15 s / 0.05 s / 0.13 s |
| Create screen: blank app running | 0.25 s after opening |
| Each scripted turn (build + hot update + type check) | 0.16–0.22 s (build 79–138 ms, check 71–80 ms) |
| Memory | 25 MB at launch; 57–87 MB with a small app open, 262 MB with recipes (images); 164–198 MB in the create screen; ~90–100 MB after closing |
| 40 open/close cycles | 25 s; 98 → 115 MB (no steady growth) |
