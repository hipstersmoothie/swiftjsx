# Making it look good

**Start calm and bright.** Apps for planning, lists and people (events, a shopping list, a club, a ledger) start on the system background with one accent color, the system fonts and no moving backdrop: what the person sees first should look like a good Apple app, not a poster. The themes and scenes below are for an app about one thing, or when the person asks for a look.

- Text on a colored fill sets its own `foregroundStyle` (a dark button gets light text): it doesn't inherit a readable color. After each build you're told about text that's hard to read.
- A button that's a colored bar: `<Button buttonStyle="plain" padding={{ vertical: 14 }} frame={{ maxWidth: "infinity" }} background={accent} cornerRadius={14}><Text foregroundStyle="white" fontWeight="semibold">Plan a dinner</Text></Button>`, or simply `buttonStyle="borderedProminent"` with `controlSize="large"`.
- An empty screen is `ContentUnavailable` (an SF Symbol, a sentence, one button), not a 3D scene.

## Forms and sheets

A sheet that adds or edits something is a `Navigator` > `Screen` (title, Cancel and Save in `ToolbarItem`s) > `Form`, in the default style:

- One `Section` per group, with a `header` saying what it's for ("When", "Where"). Fields are `TextField`s with a `placeholder`; a longer note is `TextEditor`. No borders, no boxes, no custom backgrounds behind fields.
- A date is a `DatePicker` with a `label` in its own row (it lines up with the rest); a whole screen for picking one uses `datePickerStyle="graphical"`.
- Save is disabled until it's valid, and closes the sheet; its `onPress` adds the record once (`setSaving(true)` first, so a second tap does nothing).
- `<Sheet>` goes beside the screen's content, not inside a row.

A tool made of rows (a shopping list, settings, a ledger) uses `List` and `Form`, with one accent color. An app about **one thing** (a count, a habit, a mood, a timer, days since something) gets a screen of its own, like an app you'd pay for. `Stage` does most of it:

```tsx
import { Stage, BigNumber, Tally, RoundButton, Pill, Spacer, haptic, celebrate, usePersistentState } from "swiftjsx";

export default function App() {
  const [pages, setPages] = usePersistentState("pages", 12);
  const read = () => {
    haptic("medium");
    setPages(pages + 1);
    if (pages + 1 === 20) celebrate();
  };
  return (
    <Stage theme="sunset" scene="hills" level={pages / 20} spacing={18}>
      <Pill systemImage="flame.fill" label="4 days in a row" />
      <Spacer />
      <BigNumber value={pages} label="of 20 pages" />
      <Tally value={Math.floor(pages / 4)} total={5} symbol="book" />
      <Spacer />
      <RoundButton systemImage="plus" label="Read a page" onPress={read} />
    </Stage>
  );
}
```

- `<Stage theme scene level>`: the whole screen, with a backdrop to the edges, a column for its children in the safe area (`spacing`, `alignment`, `padding`), and the text color and theme for everything inside.
- `theme`: "ocean", "sunset", "forest", "midnight", "ember", "candy", "mono" (light text on deep colors), "lavender", "lemon", "mint" (dark text on pale ones). Change one with a spread: `theme={{ ...themes.ocean, highlight: "#f472b6" }}`. `useTheme()` inside a Stage (or `themes.ocean` anywhere) gives its colors for your own views: `text`, `secondary`, `accent` (the main button) and `ink` (on it), `highlight` (the one thing to notice), `glass` and `row` (see-through cards and list rows), `number`, `shape`, `soft`.
- `scene`: "waves" (water as high as `level`), "hills" (a sun as high as `level`), "stars", "bubbles", "rain", "snow" (more with `level`), "glow" (still, with a soft light from above, the default), "plain". `level` is 0…1 and springs when it changes: let it show how far along the person is. `still` stops the motion (changes of `level` still spring).
- **Backgrounds stay in one color.** A theme is three shades of one color, top to bottom. For your own, do the same: `{ gradient: ["#0a2747", "#0e4272", "#14609b"] }`, or one flat color. Blue into purple into orange, colors that change from left to right, and `MeshGradient` behind text all look muddy.
- `BigNumber` (`value` a number or text like "$420", `label`, `size`), `Tally` (a row of SF Symbols that fill in), `RoundButton` (`quiet` for the small ones beside it), `Pill` (a status, or a second action with `onPress`).
- `<Backdrop theme scene level />` alone goes behind anything. As a widget's `background` it's the same picture as the app's: `background: ({ date }) => <Backdrop theme="ocean" scene="waves" level={…} />`. In the widget use `<BigNumber theme="ocean" size={56} …>` and `<RoundButton theme="ocean" size={42} intent={{ action: "add" }} …>`. The `daily-goal` template has all of it.

## A list that shines

An app made of rows (or with several screens) keeps its `Navigator`, titles and list, with a `Backdrop` behind each screen's list:

```json
{ "data": { "item": { "type": "object", "required": ["title", "done"], "properties": { "title": { "type": "string", "maxLength": 200 }, "done": { "type": "boolean" } } } } }
```

```tsx
import { Navigator, Screen, ZStack, Backdrop, List, Section, TextField, Button, HStack, Text, Image, Spacer, themes, useCollection } from "swiftjsx";

const theme = themes.sunset;

export default function App() {
  const chores = useCollection("item");
  return (
    <Navigator colorScheme="dark" tint={theme.highlight}>
      <Screen title="Chores">
        <ZStack foregroundStyle={theme.text}>
          <Backdrop theme={theme} scene="stars" />
          <List scrollContentBackground="hidden">
            <Section header="To do" listRowBackground={theme.row}>
              {chores.items.map((c) => (
                <Button key={c.id} onPress={() => chores.update(c.id, { done: !c.value.done })}>
                  <HStack>
                    <Image systemName={c.value.done ? "checkmark.circle.fill" : "circle"} foregroundStyle={c.value.done ? theme.highlight : theme.secondary} />
                    <Text>{c.value.title}</Text>
                    <Spacer />
                  </HStack>
                </Button>
              ))}
            </Section>
          </List>
        </ZStack>
      </Screen>
    </Navigator>
  );
}
```

- `colorScheme` on the `Navigator` is the theme's `scheme` ("dark", or "light" for lavender, lemon and mint): it makes titles, placeholders and separators readable. A pushed screen gets its own ZStack and Backdrop.
- `listRowBackground={theme.row}` on each Section (or row) is dark or pale enough to read on; "clear" for a row that's a big number.
- Behind lists use the calm scenes: "stars", "glow", "snow", "bubbles" or "plain". "waves" and "hills" are for a screen with a hero.
- `theme.row` and `theme.glass` also suit your own cards in a ScrollView.

## Decide first

1. **The hero.** The one thing the person opens it for, huge. Everything else is small and quiet: three sizes of text at most, one font design.
2. **The world.** What is it about, and what could the whole screen be? Water that fills up, a sunrise after quitting smoking, a sky with the color of the hour. Pick the closest theme and scene, or draw your own (below).
3. **The moment.** What happens when they do the main thing: the number rolls, the water splashes, a haptic, `celebrate()` at the goal.

- An app that only counts (days since, a countdown) has no main button: show the number and a quiet `Pill` ("Since October 4") that opens a `Sheet` for its settings. Until it's set up, the screen is one sentence and one button.
- Skip `Navigator` on a single screen (gadg.at shows the app's name above it); history and settings go in a `Sheet`.
- The icon's color and the widgets match the theme. `set_manifest` icon_color takes names and hex: ocean "#0284c7", sunset "#be185d", forest "#15803d", midnight "#4338ca", ember "#b91c1c", candy "#c026d3", lavender "#8b5cf6", lemon "#f59e0b", mint "#14b8a6", mono "#3f3f46".

## "Make it shine"

When the person asks to make an app shine, or picks a look ("Make it shine with the Ocean look"), restyle the whole app: the main screen, its other screens, its widgets and the icon color. Keep every feature, title, word and the data as they are: no new record types, nothing taken out. Haptics, animations and a `celebrate()` at a goal it already has belong to it; new features don't. Read its files first. "Ocean", "Sunset" and so on are the themes above; "8-bit" is docs "pixel" (PixelText, pixel sprites, `effect={{ type: "crt" }}`); "hand-drawn" is docs "effects" ("sketch", "paper") and the canvas's `roughness`. An app made of rows stays a list ("A list that shines").

## Drawing your own world

```tsx
import { ZStack, VStack, Canvas, Rectangle, BigNumber, themes, useSharedValue, withSpring } from "swiftjsx";

const theme = themes.midnight;
const CRATER = "#eab308";

export default function App() {
  const size = useSharedValue(60);
  return (
    <ZStack colorScheme="dark">
      <Rectangle fill={{ gradient: theme.background }} ignoresSafeArea />
      <Canvas continuous ignoresSafeArea onTapGesture={() => size.set(withSpring(size.get() + 12))}
        draw={(ctx, { width, height }, time) => {
          ctx.fillStyle = theme.highlight;
          ctx.circle(width / 2, height * 0.25 + Math.sin(time) * 4, size.get());
          ctx.fill();
          ctx.fillStyle = CRATER;
          ctx.beginPath();
          ctx.circle(width / 2 + 14, height * 0.25 - 10, size.get() * 0.18);
          ctx.fill();
        }} />
      <VStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }}><BigNumber theme={theme} value={3} label="good nights" /></VStack>
    </ZStack>
  );
}
```

- Only the background views get `ignoresSafeArea`, not the root or the content (or buttons end up under the home indicator).
- `draw` can read constants of the file and your theme object. A function it calls needs `"worklet"` as its first line; then the app's Canvas and the widget's can share it.
- Colors in your own object need `as const` to type-check as colors.
- Text must read on every part of what's behind it, also when that has moved or filled up: white on deep colors, "white/70" at the faintest, a small `shadow` where something passes behind it.
- A `continuous` canvas draws every frame: a few hundred points at most.

What the person asks for (plain, simple, a color) wins over all of this.
