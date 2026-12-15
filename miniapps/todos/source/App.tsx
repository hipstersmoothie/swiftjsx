// A todo app: lists and smart lists, filters, search, swipe actions, context
// menus, due dates, and everything persisted with zustand + localStorage.
import { useState } from "react";
import {
  Navigator, useNavigation, useToday, format, withAnimation, Screen, ToolbarItem, List, Section, HStack, Text, Image, IconTile, Label,
  Button, Spacer, SwipeActions, Alert, ContentUnavailable, useSearchableItems, useOpenedItem, type Color,
} from "swiftjsx";
import { useTodos, useLists, deleteList, inScope, matchesSearch, smartLists, sortTodos, INBOX, type Scope, type TodoList } from "./store";
import { TodosScreen } from "./TodosScreen";
import { TodoRow } from "./TodoRow";
import { NewListSheet } from "./NewListSheet";
import { TodoDetail } from "./TodoDetail";

export function TodosApp() {
  return (
    <Navigator>
      <HomeScreen />
    </Navigator>
  );
}

function HomeScreen() {
  const nav = useNavigation();
  const today = useToday();
  const lists = useLists();
  const todos = useTodos();
  const [search, setSearch] = useState("");
  const [scope, setScope] = useState<SearchScope>("all");
  const [addingList, setAddingList] = useState(false);
  // The alert keeps showing the list's name while it animates away, so the
  // list and the "presented" flag are separate state.
  const [deleting, setDeleting] = useState<TodoList | null>(null);
  const [confirmingDelete, setConfirmingDelete] = useState(false);

  // Open todos in Spotlight; opening one there shows it here.
  useSearchableItems(
    todos.filter((t) => !t.done).map((t) => ({
      id: t.id,
      title: t.title,
      subtitle: [lists.find((l) => l.id === t.listId)?.name, t.due ? `due ${format.relativeDay(t.due)}` : null].filter(Boolean).join(" · "),
      keywords: t.notes ? [t.notes] : [],
    })),
  );
  useOpenedItem((id) => nav.push(<TodoDetail id={id} />));

  const remaining = (scope: Scope) => todos.filter((t) => !t.done && inScope(t, scope, today)).length;
  const open = (scope: Scope) => nav.push(<TodosScreen scope={scope} />);
  const deletingCount = todos.filter((t) => t.listId === deleting?.id).length;

  return (
    <Screen
      title="Todos"
      searchText={search}
      onSearchTextChange={setSearch}
      searchPrompt="Search all todos"
      searchScopes={SEARCH_SCOPES}
      searchScope={scope}
      onSearchScopeChange={(value) => setScope(value as SearchScope)}
      // Until something's typed: jump to a list's todos by name.
      searchSuggestions={search ? [] : lists.map((list) => ({ title: list.name, systemImage: "list.bullet" }))}
      onSearchActiveChange={(active) => !active && setScope("all")}
    >
      <ToolbarItem placement="primaryAction">
        <Button onPress={() => setAddingList(true)} accessibilityLabel="Add list">
          <Image systemName="folder.badge.plus" />
        </Button>
      </ToolbarItem>

      {search.trim() ? (
        <SearchResults query={search.trim()} scope={scope} today={today} />
      ) : (
        <List>
          <Section>
            {smartLists.map((smart) => (
              <ListRow
                key={smart.name}
                name={smart.name}
                icon={smart.icon}
                color={smart.color}
                count={remaining(smart.scope)}
                onPress={() => open(smart.scope)}
              />
            ))}
          </Section>
          <Section header="My Lists">
            {lists.map((list) => {
              const scope: Scope = { kind: "list", listId: list.id };
              return (
                <ListRow
                  key={list.id}
                  name={list.name}
                  icon={list.icon}
                  color={list.color}
                  count={remaining(scope)}
                  onPress={() => open(scope)}
                  onDelete={
                    list.id === INBOX
                      ? undefined
                      : () => {
                          setDeleting(list);
                          setConfirmingDelete(true);
                        }
                  }
                />
              );
            })}
          </Section>
        </List>
      )}

      <NewListSheet isPresented={addingList} onClose={() => setAddingList(false)} />
      <Alert
        isPresented={confirmingDelete}
        onDismiss={() => setConfirmingDelete(false)}
        title={`Delete “${deleting?.name}”?`}
        message={deletingCount ? `This also deletes its ${format.count(deletingCount, { one: "# todo", other: "# todos" })}.` : undefined}
      >
        <Button title="Delete" role="destructive" onPress={() => deleting && withAnimation("snappy", () => deleteList(deleting.id))} />
        <Button title="Cancel" role="cancel" onPress={() => {}} />
      </Alert>
    </Screen>
  );
}

function ListRow({ name, icon, color, count, onPress, onDelete }: {
  name: string;
  icon: string;
  color: Color;
  count: number;
  onPress(): void;
  onDelete?: () => void;
}) {
  return (
    <Button onPress={onPress} accessibilityLabel={name} accessibilityValue={`${count} remaining`} accessibilityIdentifier="list-row">
      <HStack spacing={12}>
        <IconTile systemImage={icon} color={color} size={30} shape="circle" font="subheadline" fontWeight="semibold" />
        <Text foregroundStyle="primary">{name}</Text>
        <Spacer />
        <Text foregroundStyle="secondary" monospacedDigit animation="snappy">{count}</Text>
        <Image systemName="chevron.right" font="footnote" fontWeight="semibold" foregroundStyle="tertiary" />
      </HStack>
      {/* Not role="destructive": that removes the row right away, before the alert confirms. */}
      {onDelete ? (
        <SwipeActions edge="trailing">
          <Button tint="red" onPress={onDelete}>
            <Label title="Delete" systemImage="trash" />
          </Button>
        </SwipeActions>
      ) : null}
    </Button>
  );
}

/** Todos in every list matching `query`, grouped by list. */
type SearchScope = "all" | "open" | "done";
const SEARCH_SCOPES: { value: SearchScope; label: string }[] = [
  { value: "all", label: "All" },
  { value: "open", label: "Open" },
  { value: "done", label: "Done" },
];

function SearchResults({ query, scope, today }: { query: string; scope: SearchScope; today: number }) {
  const lists = useLists();
  const todos = useTodos();
  const q = query.toLowerCase();
  const inSearchScope = (done: boolean) => scope === "all" || (scope === "done") === done;
  const groups = lists
    .map((list) => ({
      list,
      // A list's own name matches all of its todos (picking a suggestion).
      todos: sortTodos(todos.filter((t) => t.listId === list.id && inSearchScope(t.done) && (matchesSearch(t, q) || list.name.toLowerCase() === q))),
    }))
    .filter((group) => group.todos.length);

  return (
    <List>
      {groups.length ? (
        groups.map(({ list, todos }) => (
          <Section key={list.id} header={list.name}>
            {todos.map((todo) => (
              <TodoRow key={todo.id} todo={todo} today={today} />
            ))}
          </Section>
        ))
      ) : (
        <Section>
          <ContentUnavailable search={query} />
        </Section>
      )}
    </List>
  );
}

// The mini-app's root component (the host renders it), and its widgets.
export default TodosApp;
export { widgets } from "./Widgets";
export { actions, shareTarget } from "./Actions";
