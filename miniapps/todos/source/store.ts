// Lists and todos are records of the "list" and "todo" types in manifest.json's
// "data", kept with useCollection: saved on the phone right away and synced to the
// person's atproto account when they're signed in. Components read them through
// the hooks below, which turn records into the shapes the screens use.
import { useCollection, collection, type Color, type Item, type GadgetData } from "swiftjsx";
import { addDays, startOfDay, startOfToday } from "date-fns";

export type TodoList = { id: string; name: string; color: Color; icon: string };

export type Todo = {
  id: string;
  listId: string;
  title: string;
  notes: string;
  done: boolean;
  /** When it was marked done (ms), or null. */
  doneAt: number | null;
  flagged: boolean;
  /** Start of the day it's due (ms), or null. */
  due: number | null;
  createdAt: number;
};

/** What a todo screen shows: one list, or a smart list across all of them. */
export type Scope = { kind: "list"; listId: string } | { kind: "today" | "flagged" | "all" };

export const INBOX = "inbox";

export const smartLists: { scope: Scope; name: string; icon: string; color: Color }[] = [
  { scope: { kind: "today" }, name: "Today", icon: "calendar", color: "blue" },
  { scope: { kind: "flagged" }, name: "Flagged", icon: "flag.fill", color: "orange" },
  { scope: { kind: "all" }, name: "All", icon: "tray.2.fill", color: "gray" },
];

// MARK: Records ↔ the app's shapes

type TodoRecord = GadgetData["todo"];

function toTodo(item: Item<TodoRecord>): Todo {
  const v = item.value;
  return {
    id: item.id,
    listId: v.listId,
    title: v.title,
    notes: v.notes ?? "",
    done: v.done,
    doneAt: v.done && v.doneAt ? new Date(v.doneAt).getTime() : null,
    flagged: v.flagged,
    due: v.due ? startOfDay(new Date(v.due)).getTime() : null,
    createdAt: new Date(v.createdAt).getTime(),
  };
}

function toRecord(todo: Omit<Todo, "id">): TodoRecord {
  const { due, doneAt, createdAt, ...rest } = todo;
  return { ...rest, createdAt: new Date(createdAt).toISOString(), ...(due === null ? {} : { due: new Date(due).toISOString() }), ...(doneAt === null ? {} : { doneAt: new Date(doneAt).toISOString() }) };
}

const toList = (item: Item<GadgetData["list"]>): TodoList => ({ id: item.id, ...item.value, color: item.value.color as Color });

/** Newest first (the screens sort open todos above done ones, keeping this order). */
const newestFirst = (todos: Todo[]) => todos.sort((a, b) => b.createdAt - a.createdAt);

export function useTodos(): Todo[] {
  return newestFirst(useCollection("todo").items.map(toTodo));
}

export function useLists(): TodoList[] {
  return useCollection("list").items.map(toList);
}

/** The todos outside a component (Shortcuts actions). */
export function allTodos(): Todo[] {
  return newestFirst(collection("todo").items.map(toTodo));
}

// MARK: First launch

// The first launch's lists and todos, with fixed ids: the widget's buttons name
// todos by id, and a second device that seeds too merges into the same records.
function seed() {
  if (collection("list").items.length > 0 || localStorage.getItem("seeded")) return;
  localStorage.setItem("seeded", "1");
  const lists = collection("list");
  lists.put(INBOX, { name: "Inbox", color: "cyan", icon: "tray.fill" });
  lists.put("work", { name: "Work", color: "indigo", icon: "briefcase.fill" });
  lists.put("personal", { name: "Personal", color: "green", icon: "house.fill" });
  const day = (n: number) => addDays(startOfToday(), n).getTime();
  const starters: [string, string, Partial<Todo>][] = [
    [INBOX, "Swipe right to flag, left to delete", { due: day(0) }],
    [INBOX, "Long-press a todo for more actions", {}],
    ["work", "Review pull requests", { due: day(-1), flagged: true }],
    ["work", "Prepare the sprint demo", { due: day(1) }],
    ["work", "Update the roadmap", { done: true }],
    ["personal", "Buy groceries", { due: day(0), notes: "Milk, eggs, coffee" }],
    ["personal", "Book a dentist appointment", { due: day(5) }],
    ["personal", "Call Mom", { flagged: true }],
    ["personal", "Water the plants", { done: true }],
  ];
  const now = Date.now();
  starters.forEach(([listId, title, extra], i) => {
    // Older first, so the list shows them in this order (newest first).
    const todo = { listId, title, notes: "", done: false, doneAt: null, flagged: false, due: null, createdAt: now - i * 1000, ...extra };
    collection("todo").put(`starter-${i + 1}`, toRecord(todo));
  });
}
seed();

// MARK: Changes

/** Adds a todo; returns its id. */
export function addTodo(title: string, scope: Scope, today: number): string {
  // Smart lists add to the Inbox, set up so the new todo shows where it was added.
  return collection("todo").add(
    toRecord({
      listId: scope.kind === "list" ? scope.listId : INBOX,
      title,
      notes: "",
      done: false,
      doneAt: null,
      flagged: scope.kind === "flagged",
      due: scope.kind === "today" ? today : null,
      createdAt: Date.now(),
    }),
  );
}

export function updateTodo(id: string, changes: Partial<Omit<Todo, "id">>) {
  const todos = collection("todo");
  const item = todos.get(id);
  const when = changes.done === undefined ? {} : { doneAt: changes.done ? Date.now() : null };
  if (item) todos.put(id, toRecord({ ...toTodo(item), ...when, ...changes }));
}

export function deleteTodos(ids: string[]) {
  const todos = collection("todo");
  ids.forEach((id) => todos.remove(id));
}

export function addList(list: Omit<TodoList, "id">) {
  collection("list").add(list);
}

export function deleteList(id: string) {
  collection("list").remove(id);
  const todos = collection("todo");
  todos.items.filter((t) => t.value.listId === id).forEach((t) => todos.remove(t.id));
}

// MARK: Queries

export function inScope(todo: Todo, scope: Scope, today: number): boolean {
  switch (scope.kind) {
    case "list":
      return todo.listId === scope.listId;
    case "today":
      // Overdue todos stay in Today until they're done.
      return todo.due !== null && (todo.due === today || (todo.due < today && !todo.done));
    case "flagged":
      return todo.flagged;
    case "all":
      return true;
  }
}

export function scopeName(scope: Scope, lists: TodoList[]): string {
  if (scope.kind === "list") return lists.find((l) => l.id === scope.listId)?.name ?? "List";
  return smartLists.find((s) => s.scope.kind === scope.kind)!.name;
}

/** `query` is already trimmed and lowercased. */
export const matchesSearch = (todo: Todo, query: string) =>
  !query || todo.title.toLowerCase().includes(query) || todo.notes.toLowerCase().includes(query);

/** Open todos first, newest first within each group (the sort is stable). */
export const sortTodos = (todos: Todo[]) => [...todos].sort((a, b) => Number(a.done) - Number(b.done));
