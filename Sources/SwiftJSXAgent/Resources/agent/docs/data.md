# The app's data

Keep what the person makes or logs (todos, entries, expenses, notes) with `useCollection`. It saves on the phone right away, works offline and signed out, and syncs to the person's own atproto account when they sign in. If they share the app with its data, everyone in the group sees and edits the same items.

1. Declare each record type with set_manifest `data`: a name → a lexicon object schema.
2. Use it: `const todos = useCollection("todo")`. The types come from the manifest: a wrong field is a type error.

manifest.json (what set_manifest `data` writes):

```json
{
  "data": {
    "todo": {
      "type": "object",
      "required": ["title", "done", "createdAt"],
      "properties": {
        "title": { "type": "string", "maxLength": 300 },
        "done": { "type": "boolean" },
        "createdAt": { "type": "string", "format": "datetime" }
      }
    }
  }
}
```

```tsx
import { useState } from "react";
import { Navigator, Screen, List, Section, TextField, Button, HStack, Image, Text, Spacer, useCollection } from "swiftjsx";

export default function App() {
  const todos = useCollection("todo");
  const [draft, setDraft] = useState("");
  const add = () => {
    if (!draft.trim()) return;
    todos.add({ title: draft.trim(), done: false, createdAt: new Date().toISOString() });
    setDraft("");
  };
  return (
    <Navigator>
      <Screen title="Todos">
        <List>
          <Section>
            <TextField value={draft} onChange={setDraft} placeholder="New todo" onSubmit={add} />
          </Section>
          <Section onDelete={(indices) => indices.forEach((i) => todos.remove(todos.items[i].id))}>
            {todos.items.map((todo) => (
              <Button key={todo.id} onPress={() => todos.update(todo.id, { done: !todo.value.done })}>
                <HStack>
                  <Image systemName={todo.value.done ? "checkmark.circle.fill" : "circle"} />
                  <Text strikethrough={todo.value.done}>{todo.value.title}</Text>
                  <Spacer />
                </HStack>
              </Button>
            ))}
          </Section>
        </List>
      </Screen>
    </Navigator>
  );
}
```

- `items`: every item, oldest first. Each is `{ id, value, mine, author, updatedAt }`; read fields from `item.value`.
- `add(value)` returns the new id. `put(id, value)` creates or replaces an item with an id you choose: one-of-a-kind records (`put("settings", …)`) or one per day (`put("2026-12-14", …)`). `update(id, { field })`, `remove(id)`, `get(id)`.
- Schema types: `string` (`maxLength`, `format: "datetime"` for dates as ISO strings, `"uri"`, `enum`/`knownValues`), `integer` (`minimum`, `maximum`), `boolean`, `array` (`items`), `object` (`properties`), `ref` (`"#otherType"`). There are no floats: store money in cents and amounts in tenths.
- Don't store an id or a timestamp of the last change in the value: the item has them.
- Outside components (widgets, Shortcuts actions, event handlers): `collection("todo")`, same methods.
- Shared data: items from other group members have `mine: false` and `author` (their DID). The last edit of an item wins.
- `useSyncStatus()` (`state`: "local" when signed out, "synced", "syncing", "error") if the app wants to show it; it's optional. `syncNow()` for pull-to-refresh.
- usePersistentState is still fine for small view settings (a sort order, a game's best score) that don't need to sync.

# Data other apps share (lexicons)

atproto apps publish schemas called lexicons: Bluesky posts (`app.bsky.feed.post`), profiles (`app.bsky.actor.profile`), calendar events (`community.lexicon.calendar.event`) and many more. When the app's data is that kind of thing, use the existing lexicon instead of a type of your own. find_lexicons searches them by keywords; resolve_lexicon gives one's type.

Declare it with set_manifest `lexicons`, NSID → access:
- `"read"`: read anyone's public records of it with `usePublicRecords(nsid, { repo })`, where repo is a handle ("alice.bsky.social"), a DID, or "self" (the signed-in person). Reading another account's needs no sign-in.
- `"write"`: also keep the app's own private records of it with `useCollection(nsid)`.
- `"publish"`: also post public records as the person with `publishRecord(nsid, value)`. The person has to allow it when they get the app; until then it throws, so catch the error and show it.

```json
{ "lexicons": { "app.bsky.feed.post": "read" } }
```

```tsx
import { useState } from "react";
import { Navigator, Screen, List, Section, TextField, Text, VStack, ContentUnavailable, usePublicRecords } from "swiftjsx";

export default function App() {
  const [handle, setHandle] = useState("bsky.app");
  const { records, loading, error, refresh } = usePublicRecords("app.bsky.feed.post", { repo: handle, limit: 20 });
  return (
    <Navigator>
      <Screen title="Posts">
        <List onRefresh={async () => refresh()}>
          <Section>
            <TextField value={handle} onChange={setHandle} placeholder="Handle" keyboardType="url" />
          </Section>
          {error ? (
            <ContentUnavailable systemImage="exclamationmark.triangle" title="Couldn't load posts" description={error} />
          ) : (
            <Section header={loading ? "Loading…" : `${records.length} posts`}>
              {records.map((r) => (
                <VStack key={r.uri} alignment="leading" spacing={4}>
                  <Text>{r.value.text}</Text>
                  <Text date={new Date(r.value.createdAt)} dateStyle="ago" font="caption" foregroundStyle="secondary" />
                </VStack>
              ))}
            </Section>
          )}
        </List>
      </Screen>
    </Navigator>
  );
}
```

- Records come newest first as `{ uri, cid, value }`.
- No network hosts are needed in the manifest for these: the host app does the atproto calls.
