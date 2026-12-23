# gadg.at in App Store Connect

What to fill in, ready to paste. Character limits are App Store Connect's.

## App information

| Field | Value |
|---|---|
| Name (30) | `gadg.at` |
| Subtitle (30) | `Say it. Your iPhone builds it.` |
| Bundle ID | `at.gadg.app` |
| SKU | `gadgat-ios` |
| Primary category | Productivity |
| Secondary category | Entertainment |
| Privacy policy URL | https://gadg.at/privacy |
| Support URL | https://gadg.at/support |
| Marketing URL | https://gadg.at |
| Copyright | 2026 gadg.at |

## App Store listing (version 1.0)

**Promotional text (170)**

> Describe a small app and your iPhone builds it: a habit tracker, a drum machine, a party
> game, a Home Screen widget. Then share it with friends.

**Keywords (100):** `app maker,ai,widget,mini apps,no code,builder,shortcuts,games,tracker,bluesky,custom`

**Description**

```
gadg.at makes small apps, called gadgets, from what you describe. Ask for a habit tracker, a drum machine, a party game or a widget for your Home Screen, and your iPhone builds it while you watch. Then ask for changes until it's right.

READY TO PLAY
Beat Pad, Starfall, Sketchbook, Lens, Recipes, Todos, Odd One Out and more come with the app and work without any setup.

MAKE YOUR OWN
Bring an AI key from Anthropic, OpenAI, Google or OpenRouter, tap +, and say what you want. Your requests go straight from your phone to the provider you pick.

HOME SCREEN AND SHORTCUTS
Gadgets can have widgets and Shortcuts actions, like any app.

SHARE AND PLAY TOGETHER
Sign in with a Bluesky account to share a gadget by link. Friends nearby can play together, phone to phone.

YOU DECIDE WHAT A GADGET CAN DO
Before a gadget opens, it lists every permission it wants (camera, location, Health, contacts) and every website it talks to. It gets nothing you didn't allow.

PRIVATE BY DESIGN
gadg.at doesn't collect your data: no analytics, no ads, no tracking.
```

**Screenshots.** App Store Connect's iPhone slot is "iPhone with Dynamic Island (medium
display)", 1206 x 2622 (it turned down 6.9" 1320 x 2868), so take them on an iPhone 17 Pro Max
simulator and scale down with `sips -z 2622 1206`. Six, light mode, status bar at 9:41: the
library (Jump Back In full), "Make me a tip calculator" and a change in progress
(`--agent-demo`'s `agent-demo-1.png` and `agent-demo-3-working.png`), Beat Pad playing,
Starfall mid-round, Sketchbook drawing. `HostUITests/AppStoreShotsUITests` takes the library
and gadget ones (run it with `-configuration Release`: Release builds leave out the Pokédex
example, Nintendo's trademark, guideline 5.2.1).

iPad 13" (2064 x 2752, iPad Pro 13-inch simulator): the library from the same test, and
Beat Pad, Starfall and Recipes from `--open <name>` (`simctl io screenshot` a few seconds in;
the test's taps are placed for iPhone).

**Availability:** free; every country or region except China mainland (it would need an
AIGC declaration and a security assessment).

## TestFlight

**Beta app description**

> gadg.at makes small apps ("gadgets") from what you describe: a habit tracker, a drum
> machine, a party game, a widget for your Home Screen. They run right on your iPhone, and
> you can share them with friends. Bring an AI key (Anthropic, OpenAI, Google or
> OpenRouter) to make your own; the gadgets that come with it work without one.

**Feedback email:** support@gadg.at

**What to test**

> - Open the gadgets that come with it: Beat Pad, Starfall, Lens, Sketchbook, Recipes,
>   Todos, and the rest. Do they open quickly and feel right?
> - Add an AI key (Account > AI Model) and ask for something new. Then ask for changes.
> - Add a gadget's widget to your Home Screen, or run one of its actions from Shortcuts.
> - Sign in with a Bluesky account, share a gadget with a friend, and open their link.
> - With a friend nearby, open Odd One Out on both phones and play a round.
> Tell us what broke, what was slow, and what you wished it could make.

## Beta App Review (external testers only)

**Sign-in:** not required. Leave "Sign-in required" off.

**Review notes**

> gadg.at is a mini-app platform (guideline 4.7). Each gadget is JavaScript and JSX, run in
> JavaScriptCore inside the app; it can't change the app itself, reach private APIs, or use
> anything (camera, Health, contacts, location, the internet) unless the user allows it in
> the install sheet, which lists every permission and every internet site it uses. Gadgets
> come with the app or are shared between people by link (stored in the sharer's atproto
> account). Shared gadgets can be reported (Report… emails support@gadg.at), hidden, and
> their authors blocked; gadg.at's takedown list (https://gadg.at/blocklist.json) stops a
> gadget from opening for everyone.
>
> No sign-in is needed. On first launch, tap Skip, then Not Now. To try it: open any gadget
> under "Made with gadg.at" in the library. Making a new gadget (+) uses the person's own AI
> key (Account > AI Model), so none is included; the bundled gadgets show what the app
> runs.
>
> Background audio: gadgets can play sound that goes on with the phone locked (white noise,
> rain, a meditation). To hear it, open Beat Pad, scroll to Room Tone, tap Rain and lock the
> phone: it keeps playing. Tap Dry to stop it.

Decided (Dec 2026): no reviewer key; review runs on the bundled gadgets. The same notes go
in the version's App Review Information. Contact: Andrew Lisowski, support@gadg.at
(forwarded by ImprovMX; MX at marque.at).

## Export compliance

The app uses HTTPS (Apple's) and iroh's QUIC/TLS (rustls, standard algorithms) for
multiplayer: standard encryption, not only Apple's. Decided (Dec 2026): it uses encryption
and is exempt as mass-market standard encryption, so project.yml sets
`INFOPLIST_KEY_ITSAppUsesNonExemptEncryption: NO` and App Store Connect doesn't ask per
build. Revisit if the app ever adds non-standard cryptography.

## App Privacy (the "nutrition label")

Recommended answer: **Data Not Collected.** The developer has no server that receives
user data, no analytics, no ads, no tracking. Requests to AI providers go from the phone to
the provider the user picked, with the user's own key; data synced to atproto goes to the
user's own account. Both are the user sending their data to services they chose, not
collection by the app's developer. Revisit this if gadg.at ever runs a proxy, analytics or
crash reporting.

## Age rating

User-generated content (shared gadgets): Yes. Unrestricted web access: No (gadgets only
reach the sites they list). Everything else: None. Expect 13+ (shared content).

## Before external testing or App Review

- **Reporting** (guideline 1.2) is in: touch and hold a shared or installed gadget for
  Report… (an email with its link to support@gadg.at), Hide and Block. Someone has to read
  support@gadg.at and add takedowns to site/public/blocklist.json.
- **Health data and the network** (guideline 5.1.3): a gadget allowed to read Health that
  also lists internet sites could send Health data there. The privacy policy says so; App
  Review may want the runtime to refuse network access to gadgets with the Health
  permission (open question 3 in VISION).
- **Screenshots:** App Review needs 6.9" iPhone screenshots (1320 × 2868); TestFlight doesn't.
