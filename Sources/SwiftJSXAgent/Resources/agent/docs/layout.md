# Layout and style

```tsx
import { ScrollView, VStack, HStack, ZStack, Text, Image, Spacer, RoundedRectangle, LazyVGrid } from "swiftjsx";

const items = ["Coffee", "Tea", "Juice", "Water", "Soda", "Milk"];

export default function App() {
  return (
    <ScrollView>
      <VStack alignment="leading" spacing={16} padding={16}>
        <HStack spacing={12} padding={16} background={{ gradient: ["indigo", "purple"] }} cornerRadius={20} shadow={{ radius: 8, y: 4 }}>
          <Image systemName="cup.and.saucer.fill" font="largeTitle" foregroundStyle="white" />
          <VStack alignment="leading" spacing={2}>
            <Text font="headline" foregroundStyle="white">Good morning</Text>
            <Text font="subheadline" foregroundStyle="white/80">3 drinks today</Text>
          </VStack>
          <Spacer />
        </HStack>
        <LazyVGrid columns={{ minimum: 100 }} spacing={12}>
          {items.map((item) => (
            <ZStack key={item} frame={{ height: 80 }}>
              <RoundedRectangle cornerRadius={14} fill="secondarySystemBackground" />
              <Text font="headline">{item}</Text>
            </ZStack>
          ))}
        </LazyVGrid>
      </VStack>
    </ScrollView>
  );
}
```

- Order of modifiers: padding (inside), frame, background, cornerRadius, border, shadow, opacity.
- `frame={{ maxWidth: "infinity" }}` fills the width; `Spacer` pushes things apart in a stack.
- Dark mode works automatically with system colors ("label", "secondaryLabel", "systemBackground", "secondarySystemBackground").
- Safe areas are handled for you; `ignoresSafeArea` on a background to bleed under the bars.
