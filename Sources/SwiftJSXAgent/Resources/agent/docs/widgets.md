# Home Screen widgets

An app can have widgets the person adds to their Home Screen. Make it a designed object, not a list of labels: it sits on someone's Home Screen next to apps by professional designers. Give it the app's own look: a background to the edges, one big thing to read, a picture or a drawing.

Two parts:

1. Declare each one with set_manifest: `widgets: [{ id: "today", title: "Today", families: ["small", "medium"] }]`.
2. Export them from App.tsx (or a file it re-exports, `export { widgets } from "./Widgets"`), keyed by the same ids:

The app keeps a "day" record per day (manifest `data`: `"day": { "type": "object", "required": ["glasses"], "properties": { "glasses": { "type": "integer", "minimum": 0 } } }`), its id the date ("2026-12-14"):

```tsx
import { VStack, HStack, ZStack, Text, Image, Spacer, Canvas, MeshGradient, WidgetButton, defineWidgets, useCollection, collection, type WidgetProps } from "swiftjsx";
import { format, startOfTomorrow } from "date-fns";

export const dayId = (date: Date) => format(date, "yyyy-MM-dd");
const GOAL = 8;

export function addGlass() {
  const days = collection("day");
  const id = dayId(new Date());
  days.put(id, { glasses: (days.get(id)?.value.glasses ?? 0) + 1 });
}

// The same records the app shows (saved, so the widget has the person's data).
const useGlasses = (date: Date) => useCollection("day").get(dayId(date))?.value.glasses ?? 0;

function TodayWidget({ date }: WidgetProps) {
  const glasses = useGlasses(date);
  return (
    <VStack alignment="leading" spacing={2} colorScheme="dark" frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}>
      <Text font={{ size: 46, weight: "black", design: "rounded" }} foregroundStyle={{ gradient: ["#ffffff", "#bae6fd"] }}>{glasses}</Text>
      <Text font="caption" bold foregroundStyle="white/80">{`of ${GOAL} glasses`}</Text>
      <Spacer />
      <HStack>
        <Image systemName="drop.fill" font="title3" foregroundStyle="white" effect={{ type: "glow", color: "#7dd3fc", radius: 8 }} />
        <Spacer />
        <WidgetButton intent={{ action: "add" }} buttonStyle="plain">
          <Image systemName="plus" fontWeight="bold" foregroundStyle="#0c4a6e" padding={10} background="white" cornerRadius={20} />
        </WidgetButton>
      </HStack>
    </VStack>
  );
}

// Behind it, to the edges: the glass fills up with the day.
function Water({ date }: WidgetProps) {
  const level = Math.min(useGlasses(date) / GOAL, 1);
  return (
    <ZStack>
      <ZStack effect={{ type: "noise", amount: 0.08 }}>
        <MeshGradient colors={["#082f49", "#0c4a6e", "#1e1b4b", "#075985", "#0369a1", "#312e81"]} />
      </ZStack>
      <Canvas draw={(ctx, size) => {
        const top = size.height * (1 - level * 0.8);
        ctx.fillStyle = "#38bdf8/55";
        ctx.beginPath();
        ctx.moveTo(0, size.height);
        for (let x = 0; x < size.width + 4; x += 4) ctx.lineTo(x, top + Math.sin(x / 22) * 5);
        ctx.lineTo(size.width + 4, size.height);
        ctx.fill();
      }} />
    </ZStack>
  );
}

export const widgets = defineWidgets({
  today: {
    render: TodayWidget,
    background: Water,
    // The count starts over at midnight: an entry then.
    timeline: ({ now }) => [{ date: now }, { date: startOfTomorrow() }],
    actions: { add: () => addGlass() },
  },
});
```

What it can be made of:

- `background`: what's behind it, to the widget's edges. A color or gradient (`background: { gradient: ["#f97316", "#be185d"] }`), or a function like `render` that draws anything. Without it, plain white or black. On a dark or colorful one, put `colorScheme="dark"` on the content so "secondary" text and symbols are light.
- `margins: false`: `render` draws to the edges too (a photo or a scene that fills the widget); pad the text yourself.
- `MeshGradient`, gradients on text, shapes and backgrounds, `blur`, `shadow`, `rotateX` / `rotateY` tilt, any font design and weight, `PixelText`, SF Symbols, emoji.
- `<Backdrop theme="ocean" scene="waves" level={0.4} />` as the `background`, with `BigNumber`, `Tally`, `Pill` and `RoundButton` (with an `intent`) on it: a designed widget in a few lines (docs "design"). Give each one the `theme`.
- `<Canvas draw>`: charts, rings, scenes, pixel art, generated patterns. It's drawn once, with `time` 0. A function `draw` calls needs `"worklet"` as its first line.
- `effect` (docs "effects"): all of them, as a still picture of one moment. Put it on a background, a shape or an image, not around text that changes often or a WidgetButton (a view with a button or a ticking date inside is drawn without its effect; "glow" works anywhere).
- `<Image src>`: photos, from hosts in the manifest's `network` or `data:` URLs (up to 8, made smaller). `<Scene3D>` and `<Scene2D>`: a still picture.
- `<Text date={end} dateStyle="timer" />` counts by itself; nothing else moves.

How it works, and what follows from it:

- The phone renders the widget ahead of time, in the app's sandbox with its saved data, and the widget shows the result. No JavaScript runs while it's on screen: state that changes later, timers, animations, `textEffect`, scrolling, lists, text fields and `onPress` don't work in a widget. Read the app's data with `useCollection` (or `usePersistentState`, localStorage) synchronously during render.
- `render` gets `{ family, width, height, now, date }` (`WidgetProps`). Use `date` (the entry's), not `new Date()`, for anything that depends on the day or time.
- `timeline` returns up to 24 entries `{ date, props? }`, each shown from its date until the next. Give one for every time the content should change (midnight, each hour of a schedule). Without it there's one entry, for now. It is drawn again after the app's data changes and when the last entry is due.
- Buttons: `<WidgetButton intent={{ action: "name", args: { id } }}>` runs `actions.name(args)` in the app (args are strings, numbers and booleans), which must save its change to storage; the widget is then drawn again. Other buttons do nothing in a widget.
- Sizes (points): small about 170×170, medium 364×170, large 364×382. Fill it with `frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}`; the phone adds margins of about 16 (not with `margins: false`). Keep text short (`lineLimit={1}`) and show fewer rows in smaller families.
- A tap anywhere else on the widget opens the app.
- After writing one, call render_widget for each family and look at the picture: is it one a person would want on their Home Screen? Is all the text readable on the background?
