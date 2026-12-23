# Agent eval

Eighteen app prompts (`prompts.json`) that the agent builds from a blank app. The runner,
`swift run AgentEval`, uses the same harness as the phone: `EditSession`, the compiler,
the type checker and `Agent`. It runs on a Mac with a real model:

```sh
ANTHROPIC_API_KEY=… swift run AgentEval --model claude-opus-5-6 --budget 5
OPENROUTER_API_KEY=… swift run AgentEval --openrouter deepseek/deepseek-v4.1-flash --only todo,dice
```

An app **passes** when all of these hold:

- The agent finished on its own: no guardrail stopped it.
- It builds, type-checks and runs with no errors (warnings are fine).
- It changed from the blank app.
- The screen has what the prompt implies, like a text field for the converter or "london" for the weather.
- For a widget prompt: the manifest declares a widget, every declared size renders, the
  widget shows what's asked, and its button's action runs (in scratch storage).
- For a Siri prompt: there's a Shortcuts action that takes text, and run with the
  prompt's input (in scratch storage) it says something.
- For a data prompt (todo, habit-streaks, expenses, countdown, siri-shopping): the
  manifest declares data types (or a lexicon it writes) and the app uses `useCollection`.
- For `bluesky-posts`: `app.bsky.feed.post` is in the manifest's lexicons and posts load
  from the network (the runner is signed out, like a new user; public records need no
  account).
- For the 3D and device prompts, the APIs the prompt implies:
  - `dice-3d`: a `Scene3D` and physics.
  - `ar-plant`: a `Scene3D` with an `ar` prop (a toggle that starts off counts) and the camera permission.
  - `holo-card`: the holographic effect, `useDeviceMotion` and the Bluesky profile.
  - `photo-journal`: `pickPhoto(s)` and data in `useCollection`.
  - `steps`: `health.*` and the health permission.

The checks are loose on purpose: they catch broken or missing apps, not ugly ones.
Results, with each app's files and transcript, go to `results/` (not committed).

## Chats, 2026-12-23

`chats.json` has ten longer conversations: a first request, then the follow-ups a person
would send ("add a widget", "it looks boring"). `--prompts` picks the file. Each app's
files, screenshots and `chat.md` (what was said, every tool call, what it cost) go in
`results/`. Read `chat.md`: that's where the friction shows. The run stops at `--budget`
dollars, and before an OpenRouter balance's last `--keep` (0.25).

```sh
OPENROUTER_API_KEY=… swift run AgentEval --prompts evals/agent/chats.json \
  --openrouter anthropic/claude-haiku-5.5 --only plants,mood --budget 0.10
```

| | Passed | Cost per chat |
|---|---|---|
| Claude Haiku 5.5 (OpenRouter) | 10/10 | about $0.01 |
| Claude Opus 5.5 | 2/2 (ski-trip, word-game) | $0.20, $0.60 |
| Claude Opus 5.6 | 2/2 (reading-list, packing) | $0.40, $0.40 |
| DeepSeek V4.1 Flash | 1/2 (mood ran out of budget) | $0.07 |

Opus ran only four chats, to save money, and the runs weren't all on the same harness:
fixes went in between them. What the chats led to: `use_preview` finds views by their
words, plain text fields in lists, readable labels on pale buttons, tall screens that start
at the top, `ShareLink` with a title and style, sound that carries on with the phone locked, and
docs on location and on what a locked phone can do.

A second pass, on backgrounds (Haiku 4 chats, then 3, all passed, about $0.09): the rule
"backgrounds stay in one color" was only in docs "design", which golden-hour never opened, so
it drew purple into orange under a black title. In the reference, which every request has, it
took: both re-runs used the sunset theme. It also showed that a `Button` with only a
`systemImage` drew nothing (fixed in the kit).

## Results, 2026-12-15: 3D, 2.5D and device APIs

Five new prompts after `<Scene3D>`, the effects and the device APIs landed (docs topics "3d",
"effects", "device"; templates `object-viewer`, `physics-toy`). The gallery is in
`gallery/out/3d/` when generated: `make_gallery.py` with the two runs below.

| | Claude Opus 5.5 | DeepSeek V4.1 Flash |
|---|---|---|
| First run | **5/5**, $1.02 ($0.20 per app) | 2/5, $0.14 |
| After the fixes (below) | | the 3 failures re-run: **3/3**, $0.05 |

| Prompt | Opus calls / cost | DeepSeek calls / cost |
|---|---|---|
| dice-3d | 12 / $0.377 | 14 / $0.019 (re-run) |
| ar-plant | 6 / $0.189 | 19 / $0.019 (re-run) |
| holo-card | 11 / $0.215 | 9 / $0.009 (re-run) |
| photo-journal | 9 / $0.174 | 10 / $0.005 |
| steps | 6 / $0.061 | 12 / $0.005 |

DeepSeek's first-run failures showed gaps in the harness, now fixed:
- The Mac runner has no window, so RealityKit never ran in the preview. Physics didn't move, `getTransform()` resolved null (its app crashed on that) and `applyImpulse` never resolved. DeepSeek spent its 30 steps working that out.
- Now `getTransform` falls back to the declared transform and `applyImpulse` resolves.
- The windowless screenshot draws 3D scenes as stills, and says that physics doesn't run there.
- The `ar-plant` check now counts an AR toggle that starts off.

The 13 older prompts with DeepSeek after these changes: 12/13, $0.14. Its `water` app
invented APIs (`useCollectionDays`, `notifications.request`) and never built; it passed in
the run below, so cheap models are uneven there, as with `bluesky-posts` before. Opus
wasn't re-run on the 13 (it was 13/13 just before; a re-run is about $1.20).

## Results, 2026-12-15: all 13 prompts, after the example mini-apps moved to `useCollection`

Both models on every prompt with the current harness (the gallery,
`gallery/make_gallery.py`, compares these two runs side by side).

| | Claude Opus 5.5 | DeepSeek V4.1 Flash |
|---|---|---|
| Passed | **13/13** | **12/13** |
| Cost | $1.21 ($0.093 per app) | $0.109 ($0.0084 per app) |

| Prompt | Opus calls / cost | DeepSeek calls / cost |
|---|---|---|
| tip-calculator | 7 / $0.137 | 8 / $0.005 |
| todo | 2 / $0.034 | 4 / $0.002 |
| habit-streaks | 5 / $0.093 | 9 / $0.007 |
| pomodoro | 7 / $0.096 | 11 / $0.012 |
| unit-converter | 2 / $0.038 | 7 / $0.002 |
| flashcards | 5 / $0.074 | 17 / $0.017 |
| expenses | 6 / $0.116 | 23 / $0.023 |
| dice | 6 / $0.113 | 8 / $0.006 |
| weather | 5 / $0.115 | 6 / $0.004 |
| countdown | 3 / $0.064 | 10 / $0.006 |
| bluesky-posts | 5 / $0.070 | 13 / $0.008 **fail** |
| water | 8 / $0.194 | 16 / $0.011 |
| siri-shopping | 5 / $0.065 | 9 / $0.003 |

DeepSeek's `bluesky-posts` failure: it built a working feed, but by calling Bluesky's
public AppView (`getAuthorFeed` on `public.api.bsky.app`, declared as a network host)
with `fetch` and TanStack Query, instead of declaring `app.bsky.feed.post` and reading
the records through the host. The grader asks for the lexicon path, so it fails. It
passed in the earlier M6 run; cheap models are uneven here.

## Results, 2026-12-15: data on atproto (M6)

After the switch to `useCollection` by default (docs, templates, system prompt, the
`find_lexicons` and `resolve_lexicon` tools) and the new `bluesky-posts` prompt.

| | Claude Opus 5.5 | DeepSeek V4.1 Flash |
|---|---|---|
| Prompts run | the 6 data prompts | all 13 |
| First run | **6/6**, $0.54 ($0.09 per app) | 10/13, $0.15 |
| After two fixes (below) | | the 3 failures re-run: **3/3**, $0.03 |

| Prompt | Opus calls / cost | DeepSeek calls / cost |
|---|---|---|
| todo | 2 / $0.077 | 4 / $0.002 |
| habit-streaks | 5 / $0.074 | 15 / $0.010 |
| expenses | 7 / $0.142 | 26 / $0.016 |
| countdown | 3 / $0.065 | 14 / $0.011 |
| siri-shopping | 7 / $0.078 | 12 / $0.004 (re-run) |
| bluesky-posts | 6 / $0.102 | 14 / $0.010 |

What the failures found:

- **A validator bug:** integer fields rejected 0 and 1 (in Swift an `NSNumber` 0 or 1
  casts to `Bool`). DeepSeek's flashcards concluded "integer fields are being rejected"
  and ran out of steps; its water widget's "remove" action failed. Fixed, with a test;
  both passed on the re-run.
- **Docs that taught the old way:** the actions and widgets examples used a zustand store,
  so DeepSeek's siri-shopping app kept its list there. Both examples now use
  `collection()`/`useCollection`; the re-run passed. `run_action` also now warns when an
  action gets an input its manifest entry doesn't declare.

## Results, 2026-12-14

Both models were run on the Mac. Each model call has up to 30 steps.

| | Claude Opus 5.5 (Anthropic) | DeepSeek V4.1 Flash (OpenRouter) |
|---|---|---|
| Passed | **10/10** | **8/10** |
| Cost, all ten | $0.77 | $0.10 |
| Per app | $0.077 | $0.010 |
| Model calls per app | 2–8 (median 4.5) | 7–30 (median 17) |
| Time per app | 11–33 s | 27–206 s |
| Tokens per app, in / out | 13–68k / 1.3–3.6k | 42–406k / 4–27k |

Per app (calls, then dollars):

| App | Opus 5.5 | DeepSeek V4.1 Flash |
|---|---|---|
| tip-calculator | 4 calls, $0.079 | 11 calls, $0.007 |
| todo | 2 calls, $0.037 | 17 calls, $0.007 |
| habit-streaks | 4 calls, $0.078 | 23 calls, $0.008 |
| pomodoro | 8 calls, $0.094 | **fail**: 30 calls (step limit), $0.012 |
| unit-converter | 2 calls, $0.038 | 20 calls, $0.015 |
| flashcards | 5 calls, $0.097 | 17 calls, $0.019 |
| expenses | 6 calls, $0.112 | 16 calls, $0.010 |
| dice | 6 calls, $0.096 | 7 calls, $0.003 |
| weather | 3 calls, $0.079 | 10 calls, $0.006 |
| countdown | 2 calls, $0.063 | **fail**: 30 calls (step limit), $0.017 |

- **Caching:** it works on both. Opus read 88% of its input tokens from Anthropic's cache (70–92% per app). DeepSeek through OpenRouter had 92% cached automatically (79–96% per app).
- **DeepSeek's two failures:** both ended at the step limit with apps that worked. They built, type-checked and ran, and the checks for what's on screen passed. The model kept polishing with screenshots instead of stopping.
- **Earlier DeepSeek runs:** 7/10 and 7/10 before the harness fixes below, and 6/10 on one run.
- **Same model, different runs:** single runs of the same model vary by a prompt or two.

## What the eval found in the harness (fixed)

- **Stale type errors:** a file that imported one the agent hadn't written yet kept its
  "Cannot find module" error after the agent wrote it. The checker didn't re-check
  importers of new files. The repeated-problem guardrail then stopped a model that had
  done the right thing.
- **Lost exports:** cheap models lose track of what their own files export. A "has no
  exported member" error now lists what that file does export.
- **Warnings counted as errors:** a React Compiler "skipped memoization" warning was
  reported as a problem.
- **A host crash:** taking a screenshot of a guest offscreen (`renderImage`) could take the whole process
  down (a SwiftUI fatal error when the renderer was released). It happened in 2 of 3 full DeepSeek runs; none since the fix.

## Cheap models stop when the app works (2026-12-14, later)

Four harness changes, each re-measured on DeepSeek V4.1 Flash:

- **Stopping:** once the app has built with no errors for 4 steps, the last tool result
  says to stop if it does what was asked. With 2 calls left in the request, it says so.
- **Screenshots:** at most 3 per request; the 4th says to finish or use `view_tree`.
- **Planning:** the instructions ask for a sentence of plan (files and their exports)
  before the first edit, then every file of a change in one reply.
- **Docs before the first edit:** the plan step alone sent DeepSeek reading the SDK
  (45 docs lookups before writing a line on expenses, 444k input tokens). Lookups are now
  capped at 8 until the first edit; after that they're free again.

| DeepSeek V4.1 Flash | Before | Stop, screenshot cap, plan | Plus the docs cap |
|---|---|---|---|
| Passed | 8/10 | **10/10** | **10/10** |
| Model calls per app | 7–30 (median 17) | 7–26 (median 9) | 6–16 (median 9.5) |
| Cost, all ten | $0.102 | $0.108 | **$0.073** |
| Per app | $0.010 | $0.011 | $0.007 |
| Slowest app | 206 s | 207 s | 78 s |

Claude Opus 5.5 with all four changes: **10/10** again, $0.80 for the ten ($0.080 an app,
against $0.077 before), 2–8 calls per app (median 3.5, against 4.5). The changes cost the
frontier model nothing measurable.

**On the phone's harness:** `--agent-eval` runs the same prompts in the host app
(`Apps/Host`), graded by the same code (`EvalPrompt`). In the simulator, DeepSeek passed
tip-calculator (4 calls) and dice (5 calls) for $0.005.

**On the phone** (iPhone 15 Pro Max, no JIT, Release build, 2026-12-14): DeepSeek V4.1
Flash passed **10/10** for $0.064 in total. Memory peaked at 212 MB (habit-streaks); the
app went from 38 MB before the eval to 74 MB after.

| App | Calls | Time | Cost | Peak memory |
|---|---|---|---|---|
| tip-calculator | 3 | 12.9 s | $0.0021 | 146 MB |
| todo | 5 | 10.0 s | $0.0021 | 87 MB |
| habit-streaks | 8 | 26.6 s | $0.0051 | 212 MB |
| pomodoro | 6 | 21.3 s | $0.0032 | 103 MB |
| unit-converter | 7 | 50.2 s | $0.0153 | 85 MB |
| flashcards | 4 | 13.4 s | $0.0023 | 107 MB |
| expenses | 16 | 58.2 s | $0.0107 | 113 MB |
| dice | 9 | 56.9 s | $0.0072 | 108 MB |
| weather | 5 | 12.9 s | $0.0043 | 114 MB |
| countdown | 10 | 58.8 s | $0.0116 | 110 MB |

## A widget prompt (2026-12-15)

`water`: "Track how many glasses of water I drink each day, with a goal of 8, and a Home
Screen widget that shows today's count with a button to add a glass." The agent got a
`widgets` docs topic, `widgets` in `set_manifest` and a `render_widget` tool.

| | Calls | Time | Cost | |
|---|---|---|---|---|
| Claude Opus 5.5 | 8 | 39 s | $0.188 | pass |
| DeepSeek V4.1 Flash, first run | 29 | 132 s | $0.034 | pass, after fighting a harness bug |
| DeepSeek V4.1 Flash, after the fix | 17 | 60 s | $0.012 | pass |

The bug: DeepSeek put its widget in `Widgets.tsx` and re-exported it from `App.tsx`
(as the docs suggest); the next edit to `Widgets.tsx` crashed the preview. A hot update
re-runs a module on the same exports object, and Babel defines re-exports as
non-configurable getters. Development bundles now define them configurable (a test covers
it). DeepSeek still reads 8 docs pages before its first edit on this prompt.

## A Shortcuts prompt (2026-12-15)

`siri-shopping`: "A shopping list. I also want to add items by asking Siri, without
opening the app." The agent got an `actions` docs topic, `actions` in `set_manifest` and
a `run_action` tool.

| | Calls | Time | Cost | |
|---|---|---|---|---|
| Claude Opus 5.5 | 7 | 25 s | $0.118 | pass |
| DeepSeek V4.1 Flash | 12 | 22 s | $0.005 | pass |

## Prompts for sound, AI, Scene2D, drawing, motion and multiplayer (2026-12-15)

One prompt each for the six runtime features added together. Each checks that the source
uses the feature's API, not just that the app runs.

| Prompt | Checks the source for | DeepSeek V4.1 Flash | Calls | Cost |
|---|---|---|---|---|
| drum-machine | `playSound` or `playNotes` | pass | 13 | $0.024 |
| dinner-ai | `ai.generateObject`/`generate`/`chat` and an availability check | pass | 7 | $0.004 |
| flappy | `Scene2D` | fail, then pass | 14, 12 | $0.021, $0.015 |
| sketchpad | `DrawingCanvas` and `exportDrawing` | pass | 21 | $0.013 |
| streak | `celebrate` | pass | 13 | $0.008 |
| tap-race | `useRoom` and `useSharedState` or `room.send` (permission multiplayer) | pass | 29 | $0.045 |

flappy failed the first time because the agent built it on `<Canvas>`: the reference
called Canvas "for games", and the canvas-game template's summary didn't say when to use
arcade-2d. Now the reference sends games with things that collide to `Scene2D`, and the
two templates' summaries say which is which. The re-run used Scene2D. Opus wasn't run on
these (about $1.20).

Spend so far, all live runs: about $7.75 of the $10 approved.
