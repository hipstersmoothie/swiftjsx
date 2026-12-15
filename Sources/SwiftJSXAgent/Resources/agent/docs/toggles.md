# Control Center toggles

An on/off state of the app ("Drank Water Today", "Focus Mode") that the person flips from Control Center or the Lock Screen without opening the app. Two parts:

1. Declare it with set_manifest: `toggles: [{ id: "water", title: "Drank Water Today", symbol: "drop.fill" }]`.
2. Export `get` and `set` from App.tsx (or a file it re-exports), keyed by the same id:

```ts
import { defineToggles, collection } from "swiftjsx";

const today = () => new Date().toISOString().slice(0, 10);

export const toggles = defineToggles({
  water: {
    get: () => collection("day").get(today())?.value.drank === true,
    set: (on) => collection("day").put(today(), { drank: on }),
  },
});
```

- Both run without showing the app, with its saved data: read and change it with `collection(type)` (docs "data"), never component state.
- `get` runs after the app closes and after a flip, so the control shows the saved state. `set` gets the new value.
