import { useState } from "react";
import {
  VStack, HStack, Text, Button, Canvas, Spacer, useSharedValue, withSpring, haptic, usePersistentState,
} from "swiftjsx";

// Tap the dot before it shrinks away. The draw function runs on the main thread
// (every frame, with `continuous`) and reads shared values; the game logic runs
// in React and moves the dot by setting them.
export default function App() {
  const [score, setScore] = useState(0);
  const [best, setBest] = usePersistentState("best", 0);
  const [size, setSize] = useState({ width: 1, height: 1 });
  // Where the dot is, as fractions of the canvas, and its radius.
  const x = useSharedValue(0.5);
  const y = useSharedValue(0.5);
  const radius = useSharedValue(40);

  const tap = (point: { x: number; y: number }) => {
    const dx = point.x - x.get() * size.width;
    const dy = point.y - y.get() * size.height;
    if (Math.hypot(dx, dy) <= radius.get() + 8) {
      haptic("light");
      const next = score + 1;
      setScore(next);
      if (next > best) setBest(next);
      x.set(withSpring(0.15 + Math.random() * 0.7));
      y.set(withSpring(0.15 + Math.random() * 0.7));
      radius.set(withSpring(Math.max(14, 40 - next * 1.5)));
    } else {
      haptic("error");
      setScore(0);
      radius.set(withSpring(40));
    }
  };

  return (
    <VStack spacing={12} padding={16}>
      <HStack>
        <Text font="title2" fontWeight="bold" monospacedDigit>Score {score}</Text>
        <Spacer />
        <Text foregroundStyle="secondary" monospacedDigit>Best {best}</Text>
      </HStack>
      <Canvas
        continuous
        frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
        cornerRadius={16}
        onLayout={setSize}
        onTapGesture={tap}
        draw={(ctx, { width, height }, time) => {
          ctx.fillStyle = "secondarySystemBackground";
          ctx.fillRect(0, 0, width, height);
          const cx = x.get() * width;
          const cy = y.get() * height;
          // A pulsing ring around the dot.
          ctx.strokeStyle = "orange";
          ctx.lineWidth = 2;
          ctx.beginPath();
          ctx.arc(cx, cy, radius.get() + 6 + Math.sin(time * 6) * 3, 0, Math.PI * 2);
          ctx.stroke();
          ctx.fillStyle = "orange";
          ctx.beginPath();
          ctx.arc(cx, cy, radius.get(), 0, Math.PI * 2);
          ctx.fill();
        }}
      />
      <Button title="Reset" onPress={() => { setScore(0); radius.set(withSpring(40)); }} />
    </VStack>
  );
}
