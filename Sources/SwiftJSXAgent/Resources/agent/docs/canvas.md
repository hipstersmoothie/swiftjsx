# Canvas

`<Canvas draw>` draws like the web's 2D canvas. `draw` runs on the main thread (it's a worklet automatically), redraws when its size or the shared values it reads change, and every frame with `continuous` (then its third argument is the time in seconds).

```tsx
import { Canvas, VStack, Text, useSharedValue, withSpring } from "swiftjsx";

export default function App() {
  const radius = useSharedValue(40);
  return (
    <VStack spacing={12} padding={16}>
      <Text font="headline">Tap the canvas</Text>
      <Canvas
        frame={{ height: 300 }}
        onTapGesture={() => radius.set(withSpring(radius.get() > 60 ? 40 : 100))}
        draw={(ctx, { width, height }) => {
          ctx.fillStyle = "systemBackground";
          ctx.fillRect(0, 0, width, height);
          ctx.fillStyle = "orange";
          ctx.circle(width / 2, height / 2, radius.get());
          ctx.fill();
        }}
      />
    </VStack>
  );
}
```

- Context: `fillStyle`, `strokeStyle`, `lineWidth`, `font`, `textAlign`, `beginPath`, `moveTo`, `lineTo`, `arc`, `circle`, `rect`, `roundRect`, `fill`, `stroke`, `fillRect`, `fillText`, `drawImage(sfSymbolOrURL, x, y, w, h)`, `save`/`restore`, `translate`/`rotate`/`scale`.
- Game state the draw function reads goes in shared values (`useSharedValue`), not React state: set them from React (`x.set(withSpring(…))`), read them in draw (`x.get()`). Plain constants are fine; draw can't call your other functions unless they start with a "worklet" directive.
- `onTapGesture={(point) => …}` gives where the canvas was tapped; `onLayout={(size) => …}` its size. The `canvas-game` template puts these together.
- For simple grid games (tic-tac-toe, memory, 2048), plain views in a `LazyVGrid` with React state are easier than a canvas.
