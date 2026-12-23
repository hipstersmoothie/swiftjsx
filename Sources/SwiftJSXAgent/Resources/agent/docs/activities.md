# Live Activities (Lock Screen and Dynamic Island)

For something going on right now that the person wants to glance at: a timer, a workout, a delivery, a game's score. Three parts:

1. Declare it with set_manifest: `live_activities: [{ id: "timer", title: "Cooking Timer" }]`.
2. Export how it looks from App.tsx (or a file it re-exports), keyed by the same id:

```tsx
import { HStack, VStack, Text, Image, Spacer, defineLiveActivities } from "swiftjsx";

type Props = { label: string; endsAt: number };

export const liveActivities = defineLiveActivities({
  timer: {
    // The Lock Screen banner (also the expanded Dynamic Island).
    render: ({ label, endsAt }: Props) => (
      <HStack spacing={10}>
        <Image systemName="timer" foregroundStyle="orange" font="title3" />
        <Text font="headline">{label}</Text>
        <Spacer />
        <Text date={endsAt} dateStyle="timer" monospacedDigit font="title3" />
      </HStack>
    ),
    // Optional: the Dynamic Island's halves and its small circle (default: the app's icon).
    compactTrailing: ({ endsAt }: Props) => <Text date={endsAt} dateStyle="timer" monospacedDigit />,
  },
});
```

3. Start, update and end it from the app (async; they fail if the person turned Live Activities off):

```ts
import { startLiveActivity, updateLiveActivity, endLiveActivity, runningLiveActivities } from "swiftjsx";

const id = await startLiveActivity("timer", { label: "Pasta", endsAt: Date.now() + 9 * 60_000 });
await updateLiveActivity(id, { label: "Pasta", endsAt: later });
await endLiveActivity(id);                      // or { props, dismiss: "now" }
runningLiveActivities();                         // [{ id, activity, props }] (after the app restarts)
```

- It's drawn ahead of time from its props, like a widget: no state, effects or animations. A countdown is `<Text date={ms} dateStyle="timer" />`, which ticks on its own; anything else changes only when you update it.
- Props are JSON (numbers for times). Keep the drawing small: it has to fit in 4 KB, or start fails and says so.
- On a locked phone the app is paused within seconds: its timers stop, so it can't call `updateLiveActivity` at the next round. What has to be right while it's locked goes in the props at the start: count down with `dateStyle="timer"` to the time that matters (the end of the whole workout, not only of this round) and update when the app is open again (`useEffect` on the state, and compute the round from the start time, never by counting ticks). Only a sound the person hears keeps it running (docs "audio", `background: true`). Don't promise more than that.
- Keep one activity per thing (store its id) and end it when the thing is over.
