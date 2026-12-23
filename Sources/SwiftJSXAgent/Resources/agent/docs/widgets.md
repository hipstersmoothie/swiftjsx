# Home Screen widgets

An app can have widgets the person adds to their Home Screen. Make it a designed object, not a list of labels: it sits on someone's Home Screen next to apps by professional designers. Give it the app's own look: a background to the edges, one big thing to read, a picture or a drawing.

A good one has all three of these. An icon with a title and a sentence has none of them:

- **The person's data, drawn**: a ring for progress, bars for a week, a curve for a trend, squares for a streak, a photo. Not only a number in a line of text.
- **Something to do**: a `WidgetButton` for what they do most (check it off, add one, flip the card, next). Make the thing itself the button: the row's circle, the ring.
- **A layout for each size**: small is one drawing with one number. Medium adds what to tap. Large adds history. Never the same rows with more space around them.

Two parts:

1. Declare each one with set_manifest: `widgets: [{ id: "today", title: "Today", families: ["small", "medium"] }]`.
2. Export them from App.tsx (or a file it re-exports, `export { widgets } from "./Widgets"`), keyed by the same ids:

The app keeps a "day" record per day (manifest `data`: `"day": { "type": "object", "required": ["glasses"], "properties": { "glasses": { "type": "integer", "minimum": 0 } } }`), its id the date ("2026-12-14"):

```tsx
import { VStack, HStack, ZStack, Text, Image, Spacer, Canvas, Rectangle, WidgetButton, defineWidgets, useCollection, collection, type WidgetProps } from "swiftjsx";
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
        <Rectangle fill={{ gradient: ["#0a2747", "#0e4272", "#14609b"] }} />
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

A whole one with all three sizes, for things that come due (plants, chores, medicine). The manifest's `data` has `"thing": { "type": "object", "required": ["name", "every", "done"], "properties": { "name": { "type": "string" }, "every": { "type": "integer" }, "done": { "type": "array", "items": { "type": "string" } } } }`, where `done` is the days it was done:

```tsx
import { VStack, HStack, ZStack, Text, Image, Spacer, Circle, RoundedRectangle, WidgetButton, defineWidgets, useCollection, collection, type WidgetProps } from "swiftjsx";
import { addDays, differenceInCalendarDays, format, parseISO, startOfTomorrow } from "date-fns";

const key = (date: Date) => format(date, "yyyy-MM-dd");
const ACCENT = "#7ee0a1";
const font = (size: number, weight: "semibold" | "bold" | "black" = "bold") => ({ size, weight, design: "rounded" }) as const;

function useDay(date: Date) {
  const all = useCollection("thing").items.map(({ id, value }) => {
    const last = [...value.done].sort().at(-1);
    const left = last ? value.every - differenceInCalendarDays(date, parseISO(last)) : 0;
    return { id, name: value.name, done: value.done, left, today: last === key(date) };
  });
  // Today's: still due first, then the ones done today, so a tap shows its check.
  const list = all.filter((t) => t.left <= 0 || t.today).sort((a, b) => Number(a.today) - Number(b.today) || a.left - b.left);
  const next = all.filter((t) => t.left > 0).sort((a, b) => a.left - b.left)[0];
  return { all, list, next, done: list.filter((t) => t.today).length };
}

function Ring({ fraction, size, children }: { fraction: number; size: number; children?: React.ReactNode }) {
  const width = size * 0.13;
  const frame = { width: size - width, height: size - width };
  return (
    <ZStack frame={{ width: size, height: size }}>
      <Circle stroke="white/15" lineWidth={width} frame={frame} />
      {fraction > 0 ? <Circle stroke={ACCENT} lineWidth={width} trim={[0, fraction]} rotation={-90} frame={frame} /> : null}
      {children}
    </ZStack>
  );
}

function Due({ family, date }: WidgetProps) {
  const { all, list, next, done } = useDay(date);
  const left = list.length - done;
  const ring = (
    <Ring fraction={!all.length ? 0 : list.length ? done / list.length : 1} size={family === "small" ? 92 : 84}>
      {left > 0 ? <Text font={font(36, "black")}>{left}</Text> : <Image systemName={all.length ? "checkmark" : "plus"} font={font(30, "black")} foregroundStyle={ACCENT} />}
    </Ring>
  );
  const status = !all.length ? "Add your first" : left > 0 ? "due today" : next ? `Next in ${next.left}d` : "All done";
  if (family === "small") {
    return (
      <VStack spacing={10} colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
        {ring}
        <Text font={font(15)} lineLimit={1} minimumScaleFactor={0.8}>{status}</Text>
      </VStack>
    );
  }
  const rows = list.slice(0, family === "large" ? 4 : 3).map((t) => (
    <WidgetButton key={t.id} intent={{ action: "toggle", args: { id: t.id } }} buttonStyle="plain" accessibilityLabel={t.name}>
      <HStack spacing={9}>
        <Image systemName={t.today ? "checkmark.circle.fill" : "circle"} font={font(24, "semibold")} foregroundStyle={t.today ? ACCENT : "white/60"} />
        <Text font={font(16, "semibold")} lineLimit={1} opacity={t.today ? 0.55 : 1}>{t.name}</Text>
        <Spacer />
        {t.left < 0 ? <Text font={font(12)} foregroundStyle="#ffd27a" fixedSize>{`${-t.left}d late`}</Text> : null}
      </HStack>
    </WidgetButton>
  ));
  const top = (
    <HStack spacing={16}>
      {ring}
      <VStack alignment="leading" spacing={9} frame={{ maxWidth: "infinity", alignment: "leading" }}>
        {rows.length ? rows : <Text font={font(18)}>{status}</Text>}
      </VStack>
    </HStack>
  );
  if (family === "medium") return <VStack colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>{top}</VStack>;

  // Large: the last seven days too, from the records.
  const days = Array.from({ length: 7 }, (_, i) => addDays(date, i - 6));
  const counts = days.map((day) => all.filter((t) => t.done.includes(key(day))).length);
  const most = Math.max(1, ...counts);
  return (
    <VStack alignment="leading" spacing={14} colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}>
      {top}
      <Spacer />
      <Text font={font(13)} foregroundStyle="white/60">Done this week</Text>
      <HStack alignment="bottom" spacing={8}>
        {days.map((day, i) => (
          <VStack key={key(day)} spacing={5} frame={{ maxWidth: "infinity" }}>
            <RoundedRectangle cornerRadius={6} fill={i === 6 ? ACCENT : counts[i] ? `${ACCENT}/55` : "white/12"} frame={{ maxWidth: "infinity", height: 8 + (counts[i] / most) * 82 }} />
            <Text font={font(11)} opacity={i === 6 ? 1 : 0.55}>{format(day, "EEEEE")}</Text>
          </VStack>
        ))}
      </HStack>
    </VStack>
  );
}

export const widgets = defineWidgets({
  due: {
    render: Due,
    background: { gradient: ["#1c5a40", "#0f3527"] },
    timeline: ({ now }) => [{ date: now }, { date: startOfTomorrow() }],
    actions: {
      toggle: ({ id }: { id: string }) => {
        const thing = collection("thing").get(id)?.value;
        if (!thing) return;
        const today = key(new Date());
        const done = thing.done.includes(today) ? thing.done.filter((d) => d !== today) : [...thing.done, today];
        collection("thing").put(id, { ...thing, done });
      },
    },
  },
});
```

Start from the one that's closer to the app, and make it the app's: its colors (not this green, unless it's about plants), its drawing and words. When the app has a theme or an accent, the widget has the same, also after a restyle. Other drawings that read well at this size:

- A streak: seven small squares or dots for the week, brighter the more was done; months of them on a `Canvas`.
- A log (moods, sleep, spending): the last week or month as squares or dots in the app's own colors, and the choices as a row of buttons, so today's can be logged from the widget.
- Covers or photos (books, films, plants): two or three side by side with `<Image src>`, the current one large.
- A time (sunset, a deadline): a big `dateStyle="timer"`, over the day drawn as an arc or a bar with now marked on it.
- A trend (weight, mood, a temperature): a curve on a `Canvas`, with a dot and its number at today. `<Chart>` works too.
- A deck, a quote or a question: the card itself as one big WidgetButton that flips it or shows the next one, its side kept in storage.
- Something from the internet (weather, scores): `timeline` can be `async`. Fetch there with a short timeout, pass what `render` needs as `props`, and keep the last answer in localStorage for when there's no connection.

What it can be made of:

- `background`: what's behind it, to the widget's edges. A color or gradient (`background: { gradient: ["#0e4272", "#14609b"] }`, shades of one color), or a function like `render` that draws anything. Without it, plain white or black. On a dark or colorful one, put `colorScheme="dark"` on the content so "secondary" text and symbols are light.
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
- Sizes (points): small about 170×170, medium 364×170, large 364×382. Fill it with `frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}`; the phone adds margins of about 16 (not with `margins: false`). Inside the margins that leaves about 138×138, 332×138 and 332×350: add up your rows' heights. Keep text short (`lineLimit={1}`; `fixedSize` on a short label next to a long one, so it isn't cut) and show fewer rows in smaller families.
- With no data yet it still looks finished: the drawing empty, and a few words on how to start.
- A tap anywhere else on the widget opens the app.
- After writing one, call render_widget for each family and look at the picture: is it one a person would want on their Home Screen? Is their data drawn, and can they do something from it? Is anything cut off, or half of it empty? Is all the text readable on the background?
