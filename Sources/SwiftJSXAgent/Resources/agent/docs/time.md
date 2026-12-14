# Time, timers and dates

```tsx
import { useState } from "react";
import { VStack, HStack, Text, Button, useNow, useKeepAwake, format } from "swiftjsx";

export default function App() {
  const [startedAt, setStartedAt] = useState<number | null>(null);
  const [elapsed, setElapsed] = useState(0);
  // Re-renders every second while running.
  const now = useNow("second", { active: startedAt != null });
  useKeepAwake();
  const total = elapsed + (startedAt != null ? (now - startedAt) / 1000 : 0);
  return (
    <VStack spacing={24} padding={24}>
      <Text font={{ size: 64, weight: "light", design: "rounded" }} monospacedDigit>{format.duration(Math.floor(total))}</Text>
      <HStack spacing={16}>
        <Button title={startedAt != null ? "Pause" : "Start"} buttonStyle="borderedProminent" onPress={() => {
          if (startedAt != null) { setElapsed(total); setStartedAt(null); } else { setStartedAt(Date.now()); }
        }} />
        <Button title="Reset" onPress={() => { setStartedAt(null); setElapsed(0); }} />
      </HStack>
    </VStack>
  );
}
```

- `useNow("second" | "minute" | ms, { active })` returns Date.now() and re-renders on that beat.
- `<Text date={d} dateStyle="timer" />` counts by itself with no re-renders; also "relative", "time", "date", "ago".
- `useToday()` is midnight today and updates when the day changes.
- `format.duration(seconds)` "1:05:09"; `format.relativeDay(date)` "Today", "Friday"; date-fns for date math (`addDays`, `differenceInDays`, `format`).
- Store times as numbers (ms since 1970).
