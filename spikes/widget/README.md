# Spike: SwiftJSX inside a widget extension

Does JavaScriptCore + the production runtime + a headless render fit in a
WidgetKit extension's memory limit (about 30 MB)? `Shared/Measure.swift`
measures it stage by stage (`phys_footprint`, and `os_proc_available_memory()`
for the headroom the process really has). The app runs it at launch and prints
`WIDGETSPIKE` lines; the large widget runs it in the extension and draws the
numbers.

```sh
node build.mjs                      # build/widget-app.js: WidgetApp.tsx, production bundle (1.8 KB)
xcodegen && xcodebuild -project WidgetSpike.xcodeproj -scheme WidgetSpike -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath .build DEVELOPMENT_TEAM=<team> build
xcrun devicectl device install app --device <udid> .build/Build/Products/Release-iphoneos/WidgetSpike.app
xcrun devicectl device process launch --console --device <udid> dev.swiftjsx.widgetspike | grep WIDGETSPIKE
```

Then add the "SwiftJSX memory spike" widget (large) to the Home Screen: it shows the
same stages measured inside the extension, with the extension's real limit.

## Results (2026-12-14, iPhone 15 Pro Max, iOS 27, Release)

**In the app process** (same code the extension runs):

| Stage | Footprint | Delta |
|---|---|---|
| baseline (SwiftUI app) | 10.6 MB | |
| a JSContext | 13.1 MB | +2.5 |
| + `runtime.production.js` (233 KB, 34 ms) | 15.1 MB | +2.0 |
| a guest `JSXRuntime` (own JS thread + VM, worklet VM, app events) | 17.4 MB | +2.3 |
| headless render of `WidgetApp.tsx` (91 ms, 3 rows) | 23.9 MB | +6.5 |
| after `close()` | 25.0 MB | (pages kept by the allocator) |

So SwiftJSX costs **about 13 MB** on top of the process for a small widget
render. The extension binary is 5.7 MB (1.9 MB __TEXT), mostly clean pages.

**In the extension:** pending: it needs the widget on a Home Screen (see above).
A bare SwiftUI widget extension usually starts around 8–12 MB, which would put a
render at roughly 21–25 MB against a ~30 MB limit: likely fits, with little room.

Ways to make room if it doesn't (or to leave headroom):
- A widget-specific runtime: no worklet VM, no JS thread (`.main` threading), no
  AppEvents/NWPathMonitor. Saves most of the 2.3 MB "JSXRuntime" step.
- One context per timeline reload, released right after (the render is 91 ms).
- Fallback from VISION.md: the host app renders timelines ahead of time into the
  App Group and the extension only draws `ViewTreeNode`s (no JSC in the extension).
