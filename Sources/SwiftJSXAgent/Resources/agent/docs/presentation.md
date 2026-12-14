# Sheets, alerts and toasts

```tsx
import { useState } from "react";
import { Navigator, Screen, Form, Section, TextField, Button, ToolbarItem, Sheet, Alert, Text, toast } from "swiftjsx";

export default function App() {
  const [names, setNames] = useState<string[]>([]);
  const [adding, setAdding] = useState(false);
  const [draft, setDraft] = useState("");
  const [confirmClear, setConfirmClear] = useState(false);
  return (
    <Navigator>
      <Screen title="Guests">
        <Form>
          <Section>
            {names.map((n) => <Text key={n}>{n}</Text>)}
          </Section>
          <Button title="Clear all" role="destructive" onPress={() => setConfirmClear(true)} />
        </Form>
        <ToolbarItem placement="primaryAction">
          <Button title="Add" systemImage="plus" onPress={() => setAdding(true)} />
        </ToolbarItem>
        <Sheet isPresented={adding} onDismiss={() => setAdding(false)} detents={["medium"]}>
          <Navigator>
            <Screen title="New Guest" titleDisplayMode="inline">
              <Form>
                <TextField value={draft} onChange={setDraft} placeholder="Name" autoFocus />
              </Form>
              <ToolbarItem placement="cancellationAction">
                <Button title="Cancel" onPress={() => setAdding(false)} />
              </ToolbarItem>
              <ToolbarItem placement="confirmationAction">
                <Button title="Add" onPress={() => { setNames([...names, draft]); setDraft(""); setAdding(false); toast("Added", { systemImage: "checkmark" }); }} />
              </ToolbarItem>
            </Screen>
          </Navigator>
        </Sheet>
        <Alert isPresented={confirmClear} onDismiss={() => setConfirmClear(false)} title="Clear the list?" message="This can't be undone.">
          <Button title="Clear" role="destructive" onPress={() => setNames([])} />
          <Button title="Cancel" role="cancel" onPress={() => {}} />
        </Alert>
      </Screen>
    </Navigator>
  );
}
```

- `Sheet` also takes `item` (shown while it's not null) and a function child: `<Sheet item={editing} onDismiss={() => setEditing(null)}>{(todo) => <EditTodo todo={todo} />}</Sheet>`.
- `ConfirmationDialog` works like `Alert` (an action sheet).
