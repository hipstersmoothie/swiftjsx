import { useRef, useState } from "react";
import { VStack, HStack, Text, Button, Spacer, Scene3D, Box, Sphere, Plane, Light, Particles, playHaptics, haptic, type HostInstance, type Color } from "swiftjsx";

// Drop blocks and balls onto a table; flick one to throw it; clear with confetti.
type Thing = { id: number; kind: "box" | "ball"; x: number; z: number; color: Color };
const colors: Color[] = ["#f97316", "#22c55e", "#3b82f6", "#e11d48", "#a855f7", "#eab308"];

function Body({ thing }: { thing: Thing }) {
  const ref = useRef<HostInstance>(null);
  const common = {
    ref,
    position: [thing.x, 1.6, thing.z] as [number, number, number],
    material: { color: thing.color, roughness: 0.35 },
    // A flick throws it: finger speed (points/s) becomes a push.
    onDragEnd: (e: { velocityX: number; velocityY: number }) => {
      ref.current?.applyImpulse([e.velocityX / 2500, 0.6, e.velocityY / 2500]);
      haptic("light");
    },
    onTap: () => ref.current?.applyImpulse([0, 1.2, 0]),
  };
  return thing.kind === "box"
    ? <Box {...common} size={0.2} cornerRadius={0.02} physics={{ mode: "dynamic", restitution: 0.3, mass: 1 }} />
    : <Sphere {...common} radius={0.11} physics={{ mode: "dynamic", restitution: 0.75, mass: 0.6 }} />;
}

// A few to start with, dropped from above.
const start: Thing[] = [-0.5, -0.2, 0.1, 0.4, -0.35, 0.25].map((x, i) => ({
  id: i, kind: i % 2 === 0 ? "box" : "ball", x, z: (i % 3 - 1) * 0.25, color: colors[i % colors.length],
}));

export default function App() {
  const [things, setThings] = useState<Thing[]>(start);
  const [party, setParty] = useState(0);
  const [dropped, setDropped] = useState(start.length);
  const drop = (kind: Thing["kind"]) => {
    haptic("soft");
    const thing = { id: dropped, kind, x: (Math.random() - 0.5) * 0.8, z: (Math.random() - 0.5) * 0.6, color: colors[dropped % colors.length] };
    setDropped(dropped + 1);
    setThings((list) => [...list, thing].slice(-40));
  };
  return (
    <VStack spacing={0} background="#0b1020">
      <Scene3D camera={{ position: [0, 2.2, 2.6], target: [0, 0.1, 0] }} controls="none" environment="studio"
        frame={{ maxWidth: Infinity, maxHeight: Infinity }}>
        <Plane size={[1.8, 1.3]} cornerRadius={0.08} material={{ color: "#475569", roughness: 0.8 }} physics="static" />
        {things.map((t) => <Body key={t.id} thing={t} />)}
        <Light type="directional" position={[1.5, 3, 2]} intensity={3000} castsShadow />
        <Particles preset="confetti" position={[0, 1.8, 0]} emitting={false} burst={party} count={80} />
      </Scene3D>
      <HStack spacing={12} padding={16}>
        <Button title="Block" systemImage="cube.fill" buttonStyle="borderedProminent" onPress={() => drop("box")} />
        <Button title="Ball" systemImage="circle.fill" buttonStyle="borderedProminent" onPress={() => drop("ball")} />
        <Spacer />
        <Text foregroundStyle="white" monospacedDigit>{things.length}</Text>
        <Button title="Clear" systemImage="sparkles" onPress={() => { setThings([]); setParty(party + 1); void playHaptics("levelUp"); }} />
      </HStack>
    </VStack>
  );
}
