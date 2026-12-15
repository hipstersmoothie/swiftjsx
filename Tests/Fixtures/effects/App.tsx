import { useEffect, useState } from "react";
import {
  VStack, Text, MeshGradient, useDeviceMotion, useAnimatedStyle, playHaptics,
} from "swiftjsx";

export default function App() {
  const motion = useDeviceMotion();
  const [taps, setTaps] = useState(0);
  const [haptics, setHaptics] = useState("pending");
  const card = useAnimatedStyle(() => ({
    rotateY: motion.value.tilt.x * 18,
    rotateX: -motion.value.tilt.y * 18,
    effect: [{ type: "holographic", tilt: motion.value.tilt }, { type: "ripple", trigger: taps }],
  }));
  useEffect(() => {
    playHaptics("nope" as any).then(() => setHaptics("played"), (e) => setHaptics(String(e.message ?? e)));
  }, []);
  return (
    <VStack>
      <VStack animatedStyle={card} perspective={1.2} frame={{ width: 240, height: 340 }} cornerRadius={20}
        background="indigo" onTapGesture={() => setTaps(taps + 1)}>
        <Text>Card</Text>
      </VStack>
      <MeshGradient columns={3} rows={3} colors={["purple", "pink", "orange"]} animated frame={{ height: 120 }} />
      <Text effect={{ type: "glow", color: "cyan", pulse: true }}>Glow</Text>
      <Text>{`haptics: ${haptics}`}</Text>
    </VStack>
  );
}
