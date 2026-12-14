# Spike: compiling on the phone

Can the build run on an iPhone, inside JavaScriptCore with no JIT? This runs the
same per-file Babel passes `cli/bundler.mjs` runs (worklet marking, React
Compiler, worklets, React Refresh) plus the TypeScript, JSX and ES-module
transforms esbuild does today, in a JSContext, then links the modules with a
tiny linker (`link()` in `compiler.mjs`) instead of esbuild's bundler.

```sh
cd spikes/compiler && npm install && node build.mjs     # build/compiler.js, sucrase.js, apps.json
swiftc -O BenchHost.swift main.swift -o build/bench && build/bench .   # macOS
cd ios && xcodegen && xcodebuild … DEVELOPMENT_TEAM=<team> build      # iPhone; prints BENCH lines
```

- `compiler.mjs`: `compileFile(source, filename, { dev, compiler })`, `link(modules, entry)`,
  `compileApp(files, entry)`. Bundled with esbuild for JSC with small shims for the Node
  built-ins Babel touches (`shims/`); the worklets plugin's esbuild call becomes Babel's
  TypeScript transform.
- `sucrase.mjs`: Sucrase (TypeScript, JSX, imports; no React Compiler, Refresh or worklets).
- `bench.js`: the measurements, run by `BenchHost.swift` (macOS CLI and the iOS app).

## Results (2026-12-14)

iPhone 15 Pro Max, iOS 27, Release build, JS on a background thread. No JIT (as for any
app's JSContext). Example apps from `examples/apps`, development mode (Refresh + dev JSX).
"Edit" = recompile the app's largest file and relink, median of 5.

| App | Files, lines | Full build | Edit (largest file) | Without React Compiler: full / edit | Sucrase: full / edit |
|---|---|---|---|---|---|
| hacker-news | 4 files, 337 lines | 637 ms cold, 532 ms warm | **214 ms** (App.tsx, 112 lines) | 124 / 45 ms | 18 / 4 ms |
| calculator | 8, 1216 | 1061 ms | **116 ms** (engine.ts, 300) | 325 / 65 ms | 59 / 18 ms |
| game2048 (worklets) | 7, 1248 | 1547 ms | **478 ms** (Board.tsx, 234) | 422 / 134 ms | 51 / 9 ms |
| recipes | 18, 2571 | 3522 ms | **784 ms** (CookingMode.tsx, 401) | 840 / 135 ms | 129 / 17 ms |

- Loading the compiler (3.5 MB minified: Babel core, the React Compiler, the TS/JSX/CJS
  transforms, Refresh, worklets) takes **163 ms** on the phone; Sucrase (202 KB) 7 ms.
- The React Compiler is about 60% of the time; the final pass (Refresh + TS + JSX +
  modules) most of the rest; the worklet passes ~10% in apps that use them.
- Mac (M-series, also no JIT: system JavaScriptCore in a plain process runs in the
  interpreter here) is about 1.3x faster than the phone; `JSC_useJIT` made no difference.
- Memory (Mac): both compilers loaded +29 MB; after building all four apps 41 MB total
  for the process.
- Output works: the calculator, compiled in JSC and linked by `link()`, renders in a
  `JSXRuntime` (144 nodes, no errors). The others need zustand / TanStack Query, which
  aren't in the runtime yet (M1's preinstalled libraries); their bundles all parse.

**Verdict:** well inside the target (< 2 s per edit for a 300-line app): a typical edit is
0.1–0.5 s on the phone, a whole 300-line app 0.6 s cold. Babel with the React Compiler is
fine for the edit loop; Sucrase isn't needed. Remaining levers if needed: skip the React
Compiler while the agent iterates (4–5x faster) and run it on keep/share, cache per-file
output by content hash, and compile on a background JSContext while the preview runs.
