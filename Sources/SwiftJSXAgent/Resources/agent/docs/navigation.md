# Navigation

A `Navigator` holds a stack of screens. Each screen returns a `<Screen title>`; push one with `useNavigation()`.

```tsx
import { Navigator, Screen, List, NavigationRow, Text, VStack, Button, ToolbarItem, useNavigation } from "swiftjsx";

const PLANETS = ["Mercury", "Venus", "Earth", "Mars"];

function PlanetScreen({ name }: { name: string }) {
  const nav = useNavigation();
  return (
    <Screen title={name}>
      <VStack spacing={12} padding={24}>
        <Text font="largeTitle">{name}</Text>
        <Button title="Back to the list" onPress={() => nav.pop()} />
      </VStack>
    </Screen>
  );
}

function PlanetList() {
  const nav = useNavigation();
  return (
    <Screen title="Planets">
      <List>
        {PLANETS.map((name) => (
          <NavigationRow key={name} onPress={() => nav.push(<PlanetScreen name={name} />)}>
            <Text>{name}</Text>
          </NavigationRow>
        ))}
      </List>
      <ToolbarItem placement="primaryAction">
        <Button title="Random" systemImage="dice" onPress={() => nav.push(<PlanetScreen name={PLANETS[Math.floor(Math.random() * PLANETS.length)]} />)} />
      </ToolbarItem>
    </Screen>
  );
}

export default function App() {
  return (
    <Navigator>
      <PlanetList />
    </Navigator>
  );
}
```

- `useNavigation()` works in any component inside the Navigator: `push(element)`, `pop()`, `popToRoot()`, `replace(element)`.
- Tabs: `<TabView>` with `<Tab title systemImage>` children, each holding its own `<Navigator>`.
- Sheets for creating or editing something: see the `presentation` topic.
