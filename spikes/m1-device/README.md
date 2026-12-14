# M1 on the phone

The M1 classes (`GuestCompiler` and `TypeChecker` from `SwiftJSXCompiler`), timed on an
iPhone and shown working there. Unlike `spikes/compiler` and `spikes/typecheck`, this
runs the real code from the package.

```sh
cd spikes/m1-device && xcodegen && xcodebuild … DEVELOPMENT_TEAM=<team> build
xcrun devicectl device process launch --console … dev.swiftjsx.m1bench                 # Bench: BENCH lines
xcrun devicectl device process launch --console … dev.swiftjsx.m1bench --live recipes  # Live, by itself
```

The app has two tabs:

- **Bench** builds hacker-news, calculator and recipes, then edits each one's largest
  file five times. It then type-checks each app and re-checks it after the same edits.
  The log is saved to `Documents/bench.log`.
- **Live** compiles an example app on the phone and runs it as a guest, with network
  access to its API host only. **Edit** changes a component (a banner above the app);
  that rebuilds, hot-updates the running app and type-checks it. With `--live <app>` it
  does all of this by itself and saves `live.log`, `live-before.png` and
  `live-after.png`.

## Results (2026-12-14, iPhone 15 Pro Max, iOS 27, Release, no JIT)

**Compiler**, development mode (React Compiler, Refresh and source maps). Loading it
takes 146 ms.

| App | Files, lines | First build | Edit the largest file (median of 5) |
|---|---|---|---|
| hacker-news | 5 files, 342 lines | 0.71 s | 243 ms (App.tsx) |
| calculator | 9 files, 1,221 lines | 1.22 s | 141 ms (engine.ts) |
| recipes | 19 files, 2,572 lines | 3.77 s | 829 ms (CookingMode.tsx) |

- Linking takes 2–13 ms.
- Source maps add about 10% over the spike (hacker-news edit: 243 ms vs 214).

**Type checker.** Warming it up takes 1.05 s: loading TypeScript and the guest types,
then checking a small file that imports React and SwiftJSX.

| App | First check (after warm-up) | Re-check after editing the largest file, with its importers |
|---|---|---|
| hacker-news | 0.48 s | 174 ms (2 of 5 files) |
| calculator | 0.38 s | 290 ms (6 of 9 files) |
| recipes | 1.84 s | 855 ms (13 of 19 files) |

**Memory.** The footprint was:

| Point in the run | Footprint |
|---|---|
| Before anything | 11 MB |
| Compiler loaded | 37 MB |
| After all builds | 44 MB |
| Type checker open | 39–52 MB |
| After closing it | 22 MB |

In the spike, the language service held 70–280 MB. Here TypeScript is minified and
loads 3.3 MB of type files instead of 5.9 MB.

**Live, on the phone:**

| App | First build | First check | Edit to `Shell.tsx`: rebuild + hot update | Re-check after the edit |
|---|---|---|---|---|
| hacker-news | 0.99 s | 0.48 s | 36 ms | 52 ms (2 files) |
| recipes | 4.3 s (20 files) | 1.8 s | 46 ms | 63 ms |

- **Hacker News:** it loaded live stories from `hn.algolia.com`. After the edit, the
  banner appeared and the loaded stories stayed: TanStack Query's cache lives in
  `App.tsx`, which didn't re-run.
- **Recipes:** it ran with valibot and TanStack Query from the runtime's preinstalled
  copies.
- **Errors:** none in either app.

## Takeaways

- **The edit loop is fast:** tens of milliseconds for a small component, under a second
  for a 400-line screen, with the type check alongside.
- **A big app's first build is the slow part:** 4.3 s for recipes, the largest example.
  The fix is caching compiled files on disk between sessions (by content hash). The
  compiler's per-file cache already has the right shape for it.
