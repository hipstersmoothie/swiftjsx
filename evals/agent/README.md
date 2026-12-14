# Agent eval

Ten app prompts (`prompts.json`) that the agent builds from a blank app. The runner,
`swift run AgentEval`, uses the same harness as the phone: `EditSession`, the compiler,
the type checker and `Agent`. It runs on a Mac with a real model:

```sh
ANTHROPIC_API_KEY=… swift run AgentEval --model claude-opus-5-5 --budget 5
OPENROUTER_API_KEY=… swift run AgentEval --openrouter deepseek/deepseek-v4.1-flash --only todo,dice
```

An app **passes** when all of these hold:

- The agent finished on its own: no guardrail stopped it.
- It builds, type-checks and runs with no errors (warnings are fine).
- It changed from the blank app.
- The screen has what the prompt implies, like a text field for the converter or "london" for the weather.

The checks are loose on purpose: they catch broken or missing apps, not ugly ones.
Results, with each app's files and transcript, go to `results/` (not committed).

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

## Next for cheap models

- **Stopping:** when it builds with no errors after a few polish rounds, tell the model to finish.
- **Screenshots:** cap them per request.
- **Planning:** a plan step (the files and what each exports) before the first edit, and writing every
  file of a change in one reply.
