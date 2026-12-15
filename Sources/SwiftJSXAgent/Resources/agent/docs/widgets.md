# Home Screen widgets

An app can have widgets the person adds to their Home Screen. Two parts:

1. Declare each one with set_manifest: `widgets: [{ id: "today", title: "Today", families: ["small", "medium"] }]`.
2. Export them from App.tsx (or a file it re-exports, `export { widgets } from "./Widgets"`), keyed by the same ids:

The app keeps a "day" record per day (manifest `data`: `"day": { "type": "object", "required": ["glasses"], "properties": { "glasses": { "type": "integer", "minimum": 0 } } }`), its id the date ("2026-12-14"):

```tsx
import { VStack, HStack, Text, Image, Spacer, WidgetButton, defineWidgets, useCollection, collection, type WidgetProps } from "swiftjsx";
import { format, startOfTomorrow } from "date-fns";

export const dayId = (date: Date) => format(date, "yyyy-MM-dd");

export function addGlass() {
  const days = collection("day");
  const id = dayId(new Date());
  days.put(id, { glasses: (days.get(id)?.value.glasses ?? 0) + 1 });
}

function TodayWidget({ family, date }: WidgetProps) {
  // The same records the app shows (saved, so the widget has the person's data).
  const glasses = useCollection("day").get(dayId(date))?.value.glasses ?? 0;
  return (
    <VStack alignment="leading" spacing={6} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}>
      <HStack>
        <Image systemName="drop.fill" foregroundStyle="blue" />
        <Text font="headline">Water</Text>
      </HStack>
      <Spacer />
      <Text font={{ size: 40, weight: "bold", design: "rounded" }}>{glasses}</Text>
      <HStack>
        <Text font="caption" foregroundStyle="secondary">of 8 glasses</Text>
        <Spacer />
        <WidgetButton intent={{ action: "add" }} buttonStyle="borderedProminent" tint="blue">
          <Image systemName="plus" />
        </WidgetButton>
      </HStack>
    </VStack>
  );
}

export const widgets = defineWidgets({
  today: {
    render: TodayWidget,
    // The count starts over at midnight: an entry then.
    timeline: ({ now }) => [{ date: now }, { date: startOfTomorrow() }],
    actions: { add: () => addGlass() },
  },
});
```

How it works, and what follows from it:

- The phone renders the widget ahead of time, in the app's sandbox with its saved data, and the widget shows the result. No JavaScript runs while it's on screen: state that changes later, effects, timers, animations, scrolling, lists, text fields and `onPress` don't work in a widget. Read the app's data with `useCollection` (or `usePersistentState`, localStorage) synchronously during render.
- `render` gets `{ family, width, height, now, date }` (`WidgetProps`). Use `date` (the entry's), not `new Date()`, for anything that depends on the day or time.
- `timeline` returns up to 24 entries `{ date, props? }`, each shown from its date until the next. Give one for every time the content should change (midnight, each hour of a schedule). Without it there's one entry, for now. It is drawn again after the app's data changes and when the last entry is due.
- Buttons: `<WidgetButton intent={{ action: "name", args: { id } }}>` runs `actions.name(args)` in the app (args are strings, numbers and booleans), which must save its change to storage; the widget is then drawn again. Other buttons do nothing in a widget.
- Sizes (points): small about 170×170, medium 364×170, large 364×382. Fill it with `frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}`; the phone adds the background and margins. Keep text short (`lineLimit={1}`) and show fewer rows in smaller families.
- A tap anywhere else on the widget opens the app.
- After writing one, call render_widget for each family to see what it shows.
