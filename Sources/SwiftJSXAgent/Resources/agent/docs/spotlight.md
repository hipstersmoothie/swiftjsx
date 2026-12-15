# Spotlight (search from the Home Screen)

The app can put its own things (each todo, each note, each recipe) in the phone's search, and open the right screen when one is picked:

```tsx
import { useSearchableItems, useOpenedItem, useNavigation, useCollection } from "swiftjsx";

function Home() {
  const nav = useNavigation();
  const notes = useCollection("note").items;
  // Replaces the app's items whenever the list changes (at most 500).
  useSearchableItems(notes.map((n) => ({ id: n.id, title: n.value.title, subtitle: n.value.folder, keywords: [n.value.body.slice(0, 80)] })));
  // Picked in Spotlight: show it (at launch, or while the app is open).
  useOpenedItem((id) => nav.push(<NoteScreen id={id} />));
  …
}
```

- No manifest entry needed. Only this phone's search sees the items, and they go away when the app is deleted.
- Put it in a screen that's always mounted (the root screen), and index what someone would search for: titles, not every field.
