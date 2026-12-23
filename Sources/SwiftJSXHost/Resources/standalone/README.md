# __NAME__

This is __NAME__ as an app of its own. You made it in gadg.at, and it doesn't need gadg.at any
more: the code in this folder is yours to run, change, publish or give away.

## Put it on your iPhone

You need a Mac with Xcode 26 or newer (free, from the Mac App Store) and an Apple Account.

1. Open `__PROJECT__.xcodeproj`. If Xcode asks whether you trust it, choose **Trust and Open**. It
   downloads the engine the first time, which takes a minute.
2. In Xcode's settings, under **Apple Accounts**, add your Apple Account.
3. Click **__PROJECT__** at the top of the list on the left. __SIGN__
4. Connect your iPhone, choose it at the top of the window, and press **Run** (the ▶ button).
   The first time, your iPhone asks you to turn on Developer Mode (Settings, Privacy & Security)
   and to trust your account (Settings, General, VPN & Device Management).

With a free account, an app stays on your iPhone for 7 days; press Run again for 7 more. In the
Apple Developer Program (99 USD a year) it lasts a year, and you can put it on TestFlight and the
App Store.

If Xcode says the bundle ID isn't available, change `APP_ID` in `App.xcconfig` to one of your own,
like `com.yourname.app`, and run it again.

## What's here

- `Gadget/` is the app: `manifest.json` says what it's called and what it may do, and `source/` is
  its code (start at `source/__MAIN__`). Change it, press Run, and you see the change.
- `App/`, `Widgets/` and `Shared/` are the little Swift around it. The icon is in
  `App/Assets.xcassets`.
- `App.xcconfig` has its ID and version, and `Support/` its Info.plists.
- `AGENTS.md` tells a coding agent (Claude Code, Codex, Cursor) how all this works, if you want to
  keep building it by asking.

## Your data

__DATA__

## What it can't do here

__BEHIND__

## The engine

SwiftJSX runs the code in `Gadget/`. It's open source (MIT), and this project uses the exact
version your gadget was made with: __ENGINE__. Fork it if you want a copy that's yours too.

More, with pictures: https://gadg.at/guides/standalone
