# __NAME__: notes for coding agents

An iOS app exported from gadg.at. The app itself is TypeScript and React in `Gadget/source`, run by
SwiftJSX (React rendering to SwiftUI views, in JavaScriptCore). The Swift around it is small.

- The app's root component is the default export of `Gadget/source/__MAIN__`.
- Import components, hooks and services from `"swiftjsx"` and hooks from `"react"`. There's no DOM,
  no React Native and no npm: only what SwiftJSX bundles.
- Reference: __ENGINE__/Sources/SwiftJSXAgent/Resources/agent/reference.md, and one page per topic in
  __ENGINE__/Sources/SwiftJSXAgent/Resources/agent/docs. Ignore what they say about the create
  screen's own tools.
- There's no build step for the TypeScript. The app compiles `Gadget/source` on the device at first
  launch; compile errors show on its launch screen. To check a change, build and run:
  `xcodebuild -project __PROJECT__.xcodeproj -scheme __PROJECT__ -destination 'platform=iOS Simulator,name=<iPhone>' build`

`Gadget/manifest.json` is enforced at run time:

- `network` lists the only hosts it may reach, and `permissions` what it may ask for. Adding a
  permission also needs its reason in `Support/App-Info.plist` (`NSCameraUsageDescription`…), and
  `health` the HealthKit capability.
- `widgets`, `actions`, `toggles` and `liveActivities` each have an export of the same name in
  `__MAIN__`, and a Swift type in `Widgets/Widgets.swift` or `App/Actions.swift`. Add or remove one
  in all three places. A widget's looks are only in the TypeScript.
- Don't change `id`: it names the folder the app's data is in.

`MyData/` and `Records.json`, if they're here, are the owner's own data. Never commit or publish them.
