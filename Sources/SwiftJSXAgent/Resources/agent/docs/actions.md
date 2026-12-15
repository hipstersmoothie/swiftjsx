# Shortcuts and Siri actions

An app can offer actions that the person runs from Shortcuts or by asking Siri ("Add a todo with gadg.at"), without opening the app. Two parts:

1. Declare each one with set_manifest: `actions: [{ id: "add", title: "Add a Todo", input_title: "Title", input_type: "text" }, { id: "today", title: "What's Due Today" }]`.
2. Export them from App.tsx (or a file it re-exports, `export { actions } from "./Actions"`), keyed by the same ids:

```ts
import { defineActions } from "swiftjsx";
import { useTodos, addTodo } from "./store";

export const actions = defineActions({
  // Gets the input (a string, or a number for input_type "number").
  add: (title: string) => {
    addTodo(title.trim());
    return `Added “${title.trim()}”.`;
  },
  // No input: just answers.
  today: () => {
    const open = useTodos.getState().todos.filter((t) => !t.done);
    return open.length === 0 ? "Nothing left to do." : `${open.length} to do: ${open.map((t) => t.title).join(", ")}.`;
  },
});
```

- An action runs in the app's sandbox with its saved data, then stops. Read and change data through a persisted store (zustand `persist`, read with `useStore.getState()`), `localStorage` or `AsyncStorage`, never component state: no component is on screen.
- Return a short sentence: Shortcuts shows it and Siri says it. It may be async (fetch from a declared host).
- After an action changes data, the app's widgets are drawn again.
- Try each one with run_action (it uses the preview's data, and restarts the preview).
