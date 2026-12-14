# Animation and gestures

```tsx
import { useState } from "react";
import { VStack, Circle, Text, Button, withAnimation, haptic } from "swiftjsx";

export default function App() {
  const [big, setBig] = useState(false);
  const [shown, setShown] = useState(true);
  return (
    <VStack spacing={24} padding={24}>
      <Circle fill={big ? "orange" : "blue"} frame={{ width: big ? 160 : 80, height: big ? 160 : 80 }} animation="bouncy"
        onTapGesture={() => { haptic("light"); setBig(!big); }} />
      {shown ? <Text font="title" transition="scale">Hello</Text> : null}
      <Button title="Toggle" onPress={() => withAnimation("spring", () => setShown(!shown))} />
    </VStack>
  );
}
```

- `animation` on a view animates changes to its own props; `withAnimation(curve, fn)` animates everything `fn` changes.
- Curves: "spring", "bouncy", "snappy", "smooth", "easeInOut", "linear", or `{ type: "spring", duration: 0.4, bounce: 0.3 }`.
- `transition`: "opacity", "scale", "slide", "move", "push", "blur" (when a view appears or disappears inside withAnimation).
- Gestures: `onTapGesture={(point) => …}` (where it was tapped), `onDoubleTap`, `onLongPress`, `onDrag={(e) => e.translation}`, `onDragEnd`. `onLayout={(size) => …}` reports a view's size.
- For drags that follow the finger every frame, use shared values and worklets (see `canvas`).
