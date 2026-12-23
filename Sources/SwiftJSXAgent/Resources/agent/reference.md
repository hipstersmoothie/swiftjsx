SwiftJSX is React for native iOS: components from "swiftjsx" become SwiftUI views. Hooks, context and state work exactly as in React. The React Compiler memoizes for you: don't write useMemo, useCallback or memo.

## An app

The app's data is records of types declared in the manifest (set_manifest `data`), kept with `useCollection`: saved on the phone, synced to the person's atproto account. Here the manifest has:

```json
{ "data": { "item": { "type": "object", "required": ["title", "done"], "properties": { "title": { "type": "string", "maxLength": 200 }, "done": { "type": "boolean" } } } } }
```

```tsx
import { useState } from "react";
import { Navigator, Screen, List, Section, Text, Button, ToolbarItem, TextField, HStack, Image, Spacer, useCollection } from "swiftjsx";

export default function App() {
  const items = useCollection("item");
  const [draft, setDraft] = useState("");
  const add = () => {
    if (!draft.trim()) return;
    items.add({ title: draft.trim(), done: false });
    setDraft("");
  };
  return (
    <Navigator>
      <Screen title="Shopping">
        <List>
          <Section>
            <TextField value={draft} onChange={setDraft} placeholder="Add an item" onSubmit={add} submitLabel="done" />
          </Section>
          <Section header="To buy" onDelete={(indices) => indices.forEach((i) => items.remove(items.items[i].id))}>
            {items.items.map((item) => (
              <Button key={item.id} onPress={() => items.update(item.id, { done: !item.value.done })}>
                <HStack>
                  <Image systemName={item.value.done ? "checkmark.circle.fill" : "circle"} foregroundStyle={item.value.done ? "green" : "secondary"} />
                  <Text strikethrough={item.value.done}>{item.value.title}</Text>
                  <Spacer />
                </HStack>
              </Button>
            ))}
          </Section>
        </List>
        <ToolbarItem placement="primaryAction">
          <Button title="Clear" systemImage="trash" onPress={() => items.items.forEach((x) => items.remove(x.id))} />
        </ToolbarItem>
      </Screen>
    </Navigator>
  );
}
```

## Layout and modifiers

- A `Screen` doesn't scroll by itself: content that could be taller than a small phone (a board and a keyboard, a long card) goes in a `ScrollView`, or gets `titleDisplayMode="inline"` and sizes that fit.
- `VStack`, `HStack` (`spacing`, `alignment`), `ZStack`, `Spacer`, `Divider`, `ScrollView` (`axis`), `LazyVStack`, `LazyVGrid` (`columns={2}` or `{ minimum: 100 }`), `Grid`.
- Modifiers are props on any view, applied in this order: `padding` (number or `{ horizontal, vertical, top… }`), `frame` (`{ width, height, maxWidth: "infinity", alignment }`), `background`, `cornerRadius`, `border` (`{ color, width }`), `shadow` (`{ radius, y }`), `opacity`, `offset`, `scale`, `rotation`.
- Text: `<Text font="title" fontWeight="bold" foregroundStyle="secondary" lineLimit={2} textAlignment="center" monospacedDigit>`. Fonts: largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2, or `{ size, weight, design: "rounded" }`.
- Colors: names ("blue", "red/20" for 20% opacity), hex ("#ff9500"), system ("systemBackground", "secondarySystemBackground", "label", "secondaryLabel", "separator"), styles ("primary", "secondary", "tertiary"), `{ light, dark }`. Gradients: `{ gradient: ["#0e4272", "#14609b"] }`, shades of one color (`type: "radial"`, `start`/`end`). A color passed through your own component's props is typed `ColorValue` (`import { type ColorValue } from "swiftjsx"`), not `string`. So are colors kept in a constant: `const COLORS: ColorValue[] = ["#ff9500", "teal"]`, `const moods: { emoji: string; color: ColorValue }[] = […]`.
- Images: `<Image systemName="star.fill" font="title" foregroundStyle="yellow" />` (any SF Symbol), `<Image src="https://…" contentMode="fill" frame={{ width: 60, height: 60 }} cornerRadius={8} />`.
- Shapes: `<Circle fill="blue" frame={{ width: 20, height: 20 }} />`, `RoundedRectangle` (`cornerRadius`), `Capsule`, `Rectangle`, with `fill`, `stroke`, `lineWidth`, `trim` (progress rings).

## How it looks

An app made of rows uses `List` and `Form`. An app about one thing gets a designed screen: `<Stage theme="ocean" scene="waves" level={0.4}>` (a backdrop, colors and a column for its children) with `<BigNumber value label />`, `<Tally value total symbol="drop" />`, `<RoundButton systemImage="plus" label="Add" onPress />` and `<Pill label systemImage />`. `<Backdrop theme scene level />` is the same behind a widget or a list. Themes, scenes, an example and "Make it shine": docs "design".

Any background, yours or a widget's:

- One color: flat, or two or three close shades of it from top to bottom. Never a blend of different colors (purple into orange, blue into pink), also not for a sunset: `theme="sunset"` is already right, and `themes.sunset.background` is its gradient for a widget.
- On a dark one, `<Navigator colorScheme="dark" tint={theme.highlight}>`: without it the title is black and the buttons are blue. A screen with a `Stage` often needs no Navigator or title at all.
- Quieter text on a theme is `useTheme().secondary` (inside a Stage) or `theme.secondary`, not "secondary": the system's gray is too faint on a color.
- White text only on deep colors. On yellow, light green or pastels, write in a dark color.
- Cards in a column are all as wide: `frame={{ maxWidth: "infinity" }}` on each.

## Lists and forms

- `<List>` (`listStyle`: insetGrouped default, plain) and `<Form>` hold `<Section header="…" footer="…">` with rows. Any view is a row; a `Button` row is tappable. Its text and symbols are the accent color ("Add a trip"), so when the row is *content* (a checklist item, a contact) give the Button `tint="primary"`.
- `onDelete={(indices) => …}` on a List or Section: swipe to delete. `<SwipeActions><Button title="Pin" systemImage="pin" tint="orange" onPress={…} /></SwipeActions>` and `<ContextMenu>` as a row's children.
- `onRefresh={async () => …}` on List/ScrollView: pull to refresh.
- `<NavigationRow title systemImage iconColor value onPress />`: a settings-style row with a chevron.
- `<VirtualList data={rows} renderItem={(row, i) => …} />` for thousands of rows.
- `<ContentUnavailable systemImage="tray" title="No items" description="…" />` for empty states.

## Controls

`Button` (`title`, `systemImage`, `onPress`, `role="destructive"`, `buttonStyle="borderedProminent"`, or children as the label), `TextField` (`value`, `onChange`, `placeholder`, `keyboardType: "decimal" | "number" | "email"…`, `onSubmit`, `axis="vertical"` for multi-line), `TextEditor`, `Toggle` (`value`, `onChange`, `label`), `Stepper` (`value`, `onChange`, `min`, `max`, `step`, `label`), `Slider` (`value`, `onChange`, `min`, `max`, `step`), `Picker` (`value`, `onChange`, `options={[{ value, label }]}`, `pickerStyle="segmented" | "menu" | "wheel"`), `DatePicker` (`value: Date`, `onChange`, `label`, `min`, `max`, `components="date" | "hourAndMinute"`), `ColorPicker` (hex), `Menu`, `ProgressView` (`value` 0…1), `ShareLink` (`text` or `url`).

## Navigation and presentation

- `<Navigator>` around the root `<Screen title="…">`. Push with `const nav = useNavigation(); nav.push(<DetailScreen id={id} />)`, `nav.pop()`. A pushed component returns its own `<Screen title>`.
- `<Screen>` takes `searchText` + `onSearchTextChange` (a search field), `titleDisplayMode="inline"`, and `<ToolbarItem placement="primaryAction" | "cancellationAction" | "confirmationAction" | "bottomBar">` children.
- Tabs: `<TabView><Tab title="Today" systemImage="sun.max"><Navigator>…</Navigator></Tab>…</TabView>`.
- `<Sheet isPresented={open} onDismiss={() => setOpen(false)} detents={["medium", "large"]}>…</Sheet>` (put a `Navigator` + `Screen` inside for a title and buttons). `<Alert isPresented title message onDismiss>` with `Button` children; `<ConfirmationDialog>` the same.
- `toast("Saved", { systemImage: "checkmark" })` for a quick message.

## State, data and time

- The app's data: `useCollection(type)` over types in the manifest's `data` (docs "data"): `items` (`{ id, value, mine, author }`), `add`, `put(id, value)`, `update(id, change)`, `remove(id)`. Schema field types are string (`format: "datetime"` for dates), integer (no floats: cents), boolean, array, object.
- Data other atproto apps share (Bluesky posts, calendar events…): declare the lexicon in the manifest's `lexicons`, then `usePublicRecords(nsid, { repo })`, `useCollection(nsid)` or `publishRecord(nsid, value)`. find_lexicons and resolve_lexicon look them up (docs "data").
- Small things only this phone needs (a view setting, a best score): `usePersistentState(key, initial)`, `localStorage`, or zustand with `persist`.
- `fetch` (hosts must be in the manifest's network list), `AbortController`, `crypto.randomUUID()`, `setTimeout`/`setInterval`.
- Time: `useNow("second")` re-renders every second (timers, clocks); `useToday()` is midnight today **as a number** (ms, like `Date.now()`: helpers take `number`, or `new Date(today)`); `<Text date={d} dateStyle="timer" | "relative" | "time" | "ago" />` updates itself. date-fns for date math.
- `format.number(n)`, `format.currency(n, "USD")`, `format.percent(x)`, `format.duration(seconds)`, `format.relativeDay(date)`.
- Charts: `<Chart frame={{ height: 200 }}>{data.map((d) => <BarMark key={d.day} x={d.day} y={d.value} foregroundStyle="blue" />)}</Chart>`; also `LineMark`, `AreaMark`, `PointMark`, `RuleMark`.

## Motion and device

- `withAnimation("spring", () => setOpen(true))` animates the changes; `animation="spring"` on a view animates its own changes; `transition="opacity" | "scale" | "slide"` when a view appears or disappears.
- Gestures: `onTapGesture`, `onLongPress`, `onDrag` (`e.translation`), `onDragEnd`.
- `haptic("success" | "light" | "selection")`, `openURL(url)`, `navigator.clipboard` (permission "clipboard"), `notifications.schedule({ title, body, seconds })` (permission "notifications"), `speech.speak(text)`, `useKeepAwake()`.
- `<Canvas draw={(ctx, size, time) => …} />`: 2D drawing like the web canvas, for custom graphics, charts and generative art (see docs "canvas"). For a game with moving things that collide (birds and pipes, balls, enemies), use `Scene2D` instead (docs "games"): it has sprites, physics, collisions and a game loop built in. A canvas `update={(dt) => …}` loop with `resolution={160}` suits shooters and 8-bit or vector games where you draw everything (docs "canvas").

## Kit

`Avatar` (`name`, `src`), `IconTile` (`systemImage`, `color`), `Chip` (`label`, `selected`, `onPress`), `Badge` (`value`), `ProgressRing` (`value` 0…1), `Pager` with `PageIndicator`.

## Widgets and Shortcuts

Home Screen widgets (with timelines and buttons) are declared in the manifest and exported from App.tsx as `widgets`: read docs "widgets" first (it has a whole one to start from: a ring, rows you tap, a week of bars). Shortcuts and Siri actions likewise, as `actions`: see docs "actions". Also: Live Activities ("activities"), the share sheet ("share"), Control Center toggles ("toggles"), Spotlight ("spotlight"), background work ("background").

Photos, the camera, contacts, the calendar and Health: docs "device" (the system pickers need no permission). Where the person is: docs "location". What gadg.at itself does for the person (sharing with people, using a gadget together, Home Screen icons): docs "gadgat".

2D games (sprites with emoji or pixel art, tile levels, steerable characters, physics, collisions, a following camera, particles, shake, and how to make a game feel good): docs "games". 8-bit pixel art, palettes, the pixel font and CRT looks: docs "pixel". A game loop on a canvas (`update`, low-res `resolution`, sprites, hand-drawn strokes): docs "canvas". Game input (`useGamepad`, `<VirtualPad>`, keyboard, controllers) is in docs "games". 3D scenes (RealityKit: shapes, models, physics, particles, AR): docs "3d". Tilted cards, device-motion parallax, shader effects (holographic, ripple, glow…), mesh gradients and haptic patterns: docs "effects". Sound effects, notes and instruments, music and ambience, the microphone (level, pitch, recording) and speech to text: docs "audio". On-device AI (Apple's free, offline language model: text, JSON in a schema, chat) and Vision on photos (text, barcodes, labels, faces, background removal): docs "intelligence". Drawing with Apple Pencil or a finger, photo filters, and opening and saving files: docs "create". Confetti and celebrations, particle layers over views, hero transitions between two views (`matchedId`), animated text (`textEffect`) and Lottie animations: docs "motion". Live rooms with other phones (play together, shared state, invites, presence; permission "multiplayer"): docs "multiplayer". Apps for an atmosphere group (a book club, a team): `useGroup()` gives its name and members, and which one is this phone's user: docs "groups".

Call the docs tool with a topic or any name above for the details.
