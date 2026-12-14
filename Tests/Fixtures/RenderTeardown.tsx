import { useState } from "react";
import { render, Navigator, Screen, List, Section, ScrollView, VStack, Text, TextField, Button, ToolbarItem } from "swiftjsx";

// Views with appear effects inside AppKit/UIKit-backed containers (lists,
// scroll views, text fields): what crashed SwiftUI when an ImageRenderer
// that drew them was released.
function App() {
  const [seen, setSeen] = useState(0);
  const [text, setText] = useState("");
  return (
    <Navigator>
      <Screen title="Cards">
        <List>
          <Section header="Words">
            {["uno", "dos", "tres"].map((w) => (
              <Text key={w} onAppear={() => setSeen((n) => n + 1)} onDisappear={() => {}}>{w}</Text>
            ))}
            <TextField value={text} onChange={setText} placeholder="Type" autoFocus />
          </Section>
        </List>
        <ScrollView>
          <VStack onAppear={() => {}}>
            <Text transition="scale">seen {seen}</Text>
          </VStack>
        </ScrollView>
        <ToolbarItem placement="primaryAction">
          <Button title="Flip" onPress={() => {}} />
        </ToolbarItem>
      </Screen>
    </Navigator>
  );
}

render(<App />);
