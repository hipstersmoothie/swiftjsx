// Game APIs: a frame callback, a canvas game loop (update + draw) with pixel
// art and the pixel font, game input and chiptune sounds from worklets.
import { useState } from "react";
import {
  render, VStack, Text, Button, Canvas, useSharedValue, useFrameCallback, useAnimatedReaction, useGamepad, runOnJS, playSfx,
} from "swiftjsx";

const SPRITES = { hero: { palette: "arcade", frames: [[".8.", "888", "8.8"], ["888", ".8.", "8.8"]] } };
// A helper that calls itself, and two that call each other.
function fact(n: number): number {
  "worklet";
  return n <= 1 ? 1 : n * fact(n - 1);
}
function isEven(n: number): boolean {
  "worklet";
  return n === 0 ? true : isOdd(n - 1);
}
function isOdd(n: number): boolean {
  "worklet";
  return n === 0 ? false : isEven(n - 1);
}
const TILES = { level: { tileSize: 8, legend: { "#": "#ab5236" }, tiles: ["....", "####"] } };

function App() {
  const [log, setLog] = useState("none");
  const [press, setPress] = useState("none");
  const frames = useSharedValue(0);
  const game = useSharedValue({ steps: 0, time: 0, x: 0 });
  const pad = useGamepad({ onPress: (button) => setPress("pressed " + button) });
  const [moved, setMoved] = useState("still");
  const pos = useSharedValue({ x: 0 });
  // Changed in place by the frame callback: the reaction still sees it.
  useAnimatedReaction(() => pos.value.x >= 5, (far, was) => { if (far && !was) runOnJS(setMoved)("moved " + pos.value.x); });
  const loop = useFrameCallback((f) => {
    frames.value = frames.value + 1;
    if (pos.value.x < 5) pos.value.x += 1;
    if (frames.value === 10) runOnJS(setLog)("frames 10 dt " + (f.dt > 0 && f.dt <= 0.05));
  });
  return (
    <VStack>
      <Text>{log}</Text>
      <Text>{press}</Text>
      <Text>{moved}</Text>
      <Button title="stop" onPress={() => loop.setActive(false)} />
      <Canvas
        accessibilityIdentifier="game"
        resolution={[64, 48]}
        sprites={SPRITES}
        tilemaps={TILES}
        update={(dt) => {
          game.value.steps += 1;
          game.value.time += dt;
          game.value.x += pad.value.x;
          if (game.value.steps === 3) playSfx({ wave: "square", from: 440, to: 880, duration: 0.05, volume: 0 });
        }}
        draw={(ctx, size) => {
          ctx.drawTilemap("level", 0, 0);
          ctx.drawSprite("hero", game.value.x, 4, { frame: 1, flipX: true });
          ctx.font = "8px pixel";
          ctx.textShadow = "#000";
          ctx.fillText("HI " + game.value.steps, 1, 30);
          ctx.fillText("F " + fact(5) + " " + isEven(4), 1, 40);
          ctx.roughness = 2;
          ctx.strokeRect(0, 0, size.width, size.height);
        }}
      />
    </VStack>
  );
}

render(<App />);
