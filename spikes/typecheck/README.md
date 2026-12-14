# Spike: type checking on the phone

Can the agent type-check a guest app on an iPhone, inside JavaScriptCore with no JIT?
This runs a TypeScript language service in a JSContext over an in-memory file system
holding only what guests can use, checks three of `examples/apps`, then edits a file and
re-checks it.

```sh
cd spikes/typecheck && npm install && node build.mjs      # build/typescript.js, build/fs.json
swiftc -O Host.swift main.swift -o build/bench \
  && codesign -f -s - --entitlements allow-jit.entitlements build/bench
build/bench .                      # macOS, JIT on
JSC_useJIT=false build/bench .     # macOS, no JIT (like any iOS app's JSContext)
cd ios && xcodegen && xcodebuild … DEVELOPMENT_TEAM=<team> build   # iPhone; BENCH lines,
                                                                  # also Documents/bench.log
```

- **TypeScript 6.0.3**, the last TypeScript written in JavaScript. TypeScript 7 (the
  repo's `tsc`) is native Go and can't run in JSC.
- **`build/fs.json`** (3,123 files, 5.9 MB) holds:
  - the closure of `lib.es2023` + `lib.es2023.intl` (no DOM: SwiftJSX's `.d.ts` declares
    the web APIs it has);
  - SwiftJSX's `dist/types`, with the native SDK namespace stubbed, since guests don't get it;
  - `@types/react` and csstype;
  - the preinstalled libraries' types (zustand, TanStack Query, date-fns, zod, immer,
    nanoid, jotai);
  - the apps under `/app/<name>/`.

  Options are the repo's `tsconfig.json`: strict, `react-jsx`, Bundler resolution,
  `skipLibCheck`.
- **On the Mac,** JSC has a JIT only if the process is signed with
  `com.apple.security.cs.allow-jit`. That's why the bench is re-signed. Unsigned, it runs
  in the interpreter whatever `JSC_useJIT` says.
- **"Edited file"** means appending an export to the app's largest file, then getting the
  syntactic and semantic diagnostics for that file (median of 5). "Whole app" is every
  file's diagnostics after the same kind of edit. "Type error" means inserting
  `const x: number = "…"` and confirming it's reported at the right line.
- **Footprint** is `phys_footprint`, measured after a full GC.

## Results (2026-12-14)

All three apps type-check clean (0 diagnostics), and an injected error is reported at the
right `file:line` every time.

**iPhone 15 Pro Max, iOS 27, Release, no JIT:**

| | hacker-news (4 files, 337 lines) | calculator (8 files, 1,216 lines) | recipes (18 files, 2,571 lines) |
|---|---|---|---|
| First check | **1.34 s** (cold: libs, React and SwiftJSX types parsed and bound) | 1.18 s | 3.19 s |
| Re-check the edited file | **153 ms** (App.tsx, 112 lines) | 68 ms (engine.ts, 300 lines) | 263 ms (CookingMode.tsx, 401 lines) |
| Re-check the whole app after an edit | 216 ms | 292 ms | 1.86 s |
| Footprint with the service open | 130 MB | 72 MB | 284 MB |

The first-check rows for calculator and recipes come after hacker-news, so the lib
source files are already parsed: the document registry is shared across apps. The type
checker itself is rebuilt for each app.

Loading `typescript.js` (8.7 MB) takes 82–172 ms and brings the footprint from 15 MB to
65 MB. Reading `fs.json` takes 44–47 ms. So the one-time cold start for the first app is
about 1.5 s. Every number above is for the third app in a run, after the first two.

**Mac (Apple M5), same bench:**

| | JIT on | `JSC_useJIT=false` | iPhone (no JIT) |
|---|---|---|---|
| Load typescript.js | 65 ms | 66 ms | 82–172 ms |
| hacker-news first check (cold) | 294 ms | 1,122 ms | 1,338 ms |
| hacker-news edited file | 30 ms | 131 ms | 153 ms |
| hacker-news whole app | 42 ms | 181 ms | 216 ms |
| calculator edited file / whole app | 9.5 / 44 ms | 52 / 251 ms | 68 / 292 ms |
| recipes first check | 349 ms | 2,932 ms | 3,188 ms |
| recipes edited file / whole app | 33 / 208 ms | 220 / 1,450 ms | 263 / 1,860 ms |
| Footprint after recipes | 1,210 MB | 294 MB | 284 MB |

## What it means

- **Fast enough, by a wide margin.** The target was "under a few seconds warm for a
  300-line app". The phone re-checks an edited file in 70–260 ms and a whole 1,200-line
  app in 0.3 s. The cold start (~1.5 s for load plus first check) can run in the
  background when the create screen opens, the same as the compiler.
- **The JIT is worth about 4–8x.** Without it, the Mac is only ~1.2x faster than the
  phone. `JSC_useJIT=false` on a Mac is a good stand-in for the device.
- **Re-checking only the edited file isn't enough.** It misses errors in the files that
  import it. Re-checking the edited file and its importers, or the whole app for apps of
  a few thousand lines, still fits easily: 1.9 s for the 2,571-line app on the phone.
- **Memory:** 70–280 MB with the service open, which is fine for a foreground app.
  - It grows with the app. Recipes is the largest example and peaked at 284 MB.
  - Dispose the service when leaving the create screen.
  - With the JIT on, the Mac's footprint reaches 1.2 GB. That's a JIT-mode heap effect,
    not a guide to the phone.
- **One trap for the real host:** module resolution asks `directoryExists("…/react/")`
  with a trailing slash (for `import "./"` in React's `jsx-runtime.d.ts`). If the virtual
  file system doesn't handle it, `key` is quietly rejected on every component.
- **Pinned to TypeScript 6.** TypeScript 7 is native-only. Staying on the JS-based
  6.0.x is fine for checking guest code. If later TypeScript features matter, the options
  are a WebAssembly build, which runs in JSC's interpreter on iOS (unmeasured), or
  accepting the gap.
