// Shortcuts and Siri actions (declared in manifest.json): the phone runs them
// in the background, with the app's own data.
import { defineActions, defineShareTarget } from "swiftjsx";
import { startOfToday } from "date-fns";
import { allTodos, addTodo, updateTodo, inScope, sortTodos } from "./store";

export const actions = defineActions({
  add: (title: string) => {
    const trimmed = String(title ?? "").trim();
    if (!trimmed) return "Nothing to add.";
    addTodo(trimmed, { kind: "list", listId: "inbox" }, startOfToday().getTime());
    return `Added “${trimmed}” to the Inbox.`;
  },
  today: () => {
    const today = startOfToday().getTime();
    const due = sortTodos(allTodos().filter((t) => !t.done && inScope(t, { kind: "today" }, today)));
    if (due.length === 0) return "Nothing due today.";
    return `${due.length} due today: ${due.map((t) => t.title).join(", ")}.`;
  },
});

// "Send to…" from the share sheet (manifest.json "shareTarget"): a page or a
// bit of text becomes an Inbox todo, with the link in its notes.
export const shareTarget = defineShareTarget(({ text, url, title }) => {
  const name = (title || text || url || "").trim().split("\n")[0].slice(0, 200);
  if (!name) return "Nothing to add.";
  const id = addTodo(name, { kind: "list", listId: "inbox" }, startOfToday().getTime());
  const notes = [text && text.trim() !== name ? text.trim() : null, url].filter(Boolean).join("\n");
  if (notes) updateTodo(id, { notes });
  return `Added “${name}” to the Inbox.`;
});
