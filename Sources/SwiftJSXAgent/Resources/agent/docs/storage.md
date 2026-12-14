# Saving data

Three ways, all kept per app on the phone:

1. `usePersistentState(key, initial)`: like useState, saved across launches. Best for small apps.
2. zustand with `persist`: a store shared by many components.
3. `localStorage` (synchronous strings) or `AsyncStorage` (promises).

```tsx
import { create } from "zustand";
import { persist, createJSONStorage } from "zustand/middleware";
import { Navigator, Screen, List, Text, Button, ToolbarItem } from "swiftjsx";

type Entry = { id: string; at: number };
type Store = { entries: Entry[]; add: () => void; clear: () => void };

const useStore = create<Store>()(
  persist(
    (set) => ({
      entries: [],
      add: () => set((s) => ({ entries: [{ id: crypto.randomUUID(), at: Date.now() }, ...s.entries] })),
      clear: () => set({ entries: [] }),
    }),
    { name: "entries", storage: createJSONStorage(() => localStorage) },
  ),
);

export default function App() {
  const entries = useStore((s) => s.entries);
  const add = useStore((s) => s.add);
  return (
    <Navigator>
      <Screen title="Log">
        <List>
          {entries.map((e) => <Text key={e.id} date={new Date(e.at)} dateStyle="ago" />)}
        </List>
        <ToolbarItem placement="primaryAction">
          <Button title="Add" systemImage="plus" onPress={add} />
        </ToolbarItem>
      </Screen>
    </Navigator>
  );
}
```

- Put a store in its own file (store.ts) and import it where it's needed.
- Dates: store numbers (`Date.now()`), not Date objects.
