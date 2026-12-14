import { useState } from "react";
import {
  Navigator, Screen, List, Section, Button, ToolbarItem, TextField, Form, Sheet,
  ContentUnavailable, NavigationRow, useNavigation, usePersistentState,
} from "swiftjsx";
import { type Item, newItem } from "./model";

function DetailScreen({ id }: { id: string }) {
  const [items, setItems] = usePersistentState<Item[]>("items", []);
  const item = items.find((x) => x.id === id);
  if (!item) return <Screen title="Gone"><ContentUnavailable systemImage="questionmark" title="This item was deleted" /></Screen>;
  const update = (patch: Partial<Item>) => setItems(items.map((x) => (x.id === id ? { ...x, ...patch } : x)));
  return (
    <Screen title={item.title}>
      <Form>
        <Section header="Title">
          <TextField value={item.title} onChange={(title) => update({ title })} placeholder="Title" />
        </Section>
        <Section header="Notes">
          <TextField value={item.notes} onChange={(notes) => update({ notes })} placeholder="Notes" axis="vertical" />
        </Section>
      </Form>
    </Screen>
  );
}

function ItemList() {
  const nav = useNavigation();
  const [items, setItems] = usePersistentState<Item[]>("items", []);
  const [adding, setAdding] = useState(false);
  const [draft, setDraft] = useState("");
  const add = () => {
    if (!draft.trim()) return;
    setItems([newItem(draft.trim()), ...items]);
    setDraft("");
    setAdding(false);
  };
  return (
    <Screen title="Items">
      {items.length === 0 ? (
        <ContentUnavailable systemImage="tray" title="No items yet" description="Tap + to add one." />
      ) : (
        <List>
          <Section onDelete={(indices) => setItems(items.filter((_, i) => !indices.includes(i)))}>
            {items.map((item) => (
              <NavigationRow key={item.id} title={item.title} onPress={() => nav.push(<DetailScreen id={item.id} />)} />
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
