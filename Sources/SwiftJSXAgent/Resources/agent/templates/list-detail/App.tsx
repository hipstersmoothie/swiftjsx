import { useState } from "react";
import {
  Navigator, Screen, List, Section, Button, ToolbarItem, TextField, Form, Sheet,
  ContentUnavailable, NavigationRow, useNavigation, useCollection,
} from "swiftjsx";

// Items are records of the "item" type in manifest.json's "data": saved on the phone
// and synced to the person's atproto account when they're signed in.

function DetailScreen({ id }: { id: string }) {
  const items = useCollection("item");
  const item = items.get(id);
  if (!item) return <Screen title="Gone"><ContentUnavailable systemImage="questionmark" title="This item was deleted" /></Screen>;
  return (
    <Screen title={item.value.title}>
      <Form>
        <Section header="Title">
          <TextField value={item.value.title} onChange={(title) => items.update(id, { title })} placeholder="Title" />
        </Section>
        <Section header="Notes">
          <TextField value={item.value.notes ?? ""} onChange={(notes) => items.update(id, { notes })} placeholder="Notes" axis="vertical" />
        </Section>
      </Form>
    </Screen>
  );
}

function ItemList() {
  const nav = useNavigation();
  const items = useCollection("item");
  const [adding, setAdding] = useState(false);
  const [draft, setDraft] = useState("");
  const newestFirst = [...items.items].reverse();
  const add = () => {
    if (!draft.trim()) return;
    items.add({ title: draft.trim(), createdAt: new Date().toISOString() });
    setDraft("");
    setAdding(false);
  };
  return (
    <Screen title="Items">
      {newestFirst.length === 0 ? (
        <ContentUnavailable systemImage="tray" title="No items yet" description="Tap + to add one." />
      ) : (
        <List>
          <Section onDelete={(indices) => indices.forEach((i) => items.remove(newestFirst[i].id))}>
            {newestFirst.map((item) => (
              <NavigationRow key={item.id} title={item.value.title} onPress={() => nav.push(<DetailScreen id={item.id} />)} />
            ))}
          </Section>
        </List>
      )}
      <ToolbarItem placement="primaryAction">
        <Button title="Add" systemImage="plus" onPress={() => setAdding(true)} />
      </ToolbarItem>
      <Sheet isPresented={adding} onDismiss={() => setAdding(false)} detents={["medium"]}>
        <Navigator>
          <Screen title="New Item" titleDisplayMode="inline">
            <Form>
              <TextField value={draft} onChange={setDraft} placeholder="Title" onSubmit={add} />
            </Form>
            <ToolbarItem placement="cancellationAction">
              <Button title="Cancel" onPress={() => setAdding(false)} />
            </ToolbarItem>
            <ToolbarItem placement="confirmationAction">
              <Button title="Add" onPress={add} />
            </ToolbarItem>
          </Screen>
        </Navigator>
      </Sheet>
    </Screen>
  );
}

export default function App() {
  return (
    <Navigator>
      <ItemList />
    </Navigator>
  );
}
