// Shortcuts and Siri actions (declared in manifest.json): the phone runs them
// in the background, with the app's own data.
import { defineActions } from "swiftjsx";
import { startOfToday } from "date-fns";
import { useTodos, addTodo, inScope, sortTodos } from "./store";

export const actions = defineActions({
  add: (title: string) => {
    const trimmed = String(title ?? "").trim();
    if (!trimmed) return "Nothing to add.";
    addTodo(trimmed, { kind: "list", listId: "inbox" }, startOfToday().getTime());
    return `Added “${trimmed}” to the Inbox.`;
  },
  today: () => {
    const today = startOfToday().getTime();
    const due = sortTodos(useTodos.getState().todos.filter((t) => !t.done && inScope(t, { kind: "today" }, today)));
    if (due.length === 0) return "Nothing due today.";
    return `${due.length} due today: ${due.map((t) => t.title).join(", ")}.`;
  },
});
