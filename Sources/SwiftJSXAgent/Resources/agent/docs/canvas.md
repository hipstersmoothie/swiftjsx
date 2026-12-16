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

## Games on a canvas

`update={(dt, size) => …}` is a game loop: it runs 60 times a second at a fixed step before each draw, so motion is smooth and the same on every phone. Keep the whole game in one shared value and change it in place; no React renders.

```tsx
const game = useSharedValue({ x: 80, y: 60, vx: 0, shots: [] as { x: number; y: number }[] });
const pad = useGamepad();
<Canvas resolution={[160, 240]} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} effect={{ type: "crt" }}
  sprites={{ ship: { palette: "arcade", pixels: ["..7..", ".777.", "77777"] } }}
  update={(dt) => {
    const g = game.value, p = pad.value;
    g.x += p.x * 90 * dt;
    if (p.a && g.shots.length < 5) { g.shots.push({ x: g.x, y: g.y }); playSound("shoot"); }
    for (const s of g.shots) s.y -= 200 * dt;
    g.shots = g.shots.filter((s) => s.y > -4);
  }}
  draw={(ctx, size) => {
    const g = game.value;
    ctx.fillStyle = "#1d2b53"; ctx.fillRect(0, 0, size.width, size.height);
    ctx.drawSprite("ship", g.x, g.y);
    ctx.fillStyle = "#ffec27"; for (const s of g.shots) ctx.fillRect(s.x, s.y, 1, 3);
    ctx.font = "8px pixel"; ctx.fillText("SCORE 0", 2, 9);
  }} />
```

- `resolution={160}` (a width) or `[160, 240]` draws at that many pixels, scaled up sharp and letterboxed: instant 8-bit. Coordinates are in those pixels. `pixelated={false}` keeps it smooth.
- `sprites` and `tilemaps` (PixelArt, docs "pixel") are drawn with `ctx.drawSprite(name, x, y, { frame, flipX, rotation, scale, alpha, anchor })` and `ctx.drawTilemap(name, x, y)`.
- `ctx.font = "8px pixel"` is the built-in pixel font (sizes in 8s stay crisp); `ctx.textShadow = "#000"` and `ctx.textOutline` help it read over action. Other text takes a family after the size: "20px rounded", "24px Marker Felt", "18px Noteworthy" (handwriting), "16px monospaced".
- Hand-drawn: `ctx.roughness = 1.5` makes every stroke and fill wobble like ink, `ctx.hachure = 6` fills with pencil hatching (`hachureAngle`), `ctx.sketchSeed` keeps the wobble steady between frames.
- From a worklet you can call `playSound`, `playSfx`, `playNote(s)` directly; tell React about events (score, game over) with `runOnJS(setScore)(n)`, not every frame. Helpers the worklets call need a "worklet" directive.
- Juice: offset the draw (`ctx.translate`) by a decaying random amount for screen shake, skip a few updates for hit-stop, flash white for a frame, and keep particles as a plain array in the game state. `paused` stops the update loop.
