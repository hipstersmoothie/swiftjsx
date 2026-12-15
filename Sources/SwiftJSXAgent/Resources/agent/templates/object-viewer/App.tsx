import { useState } from "react";
import { VStack, HStack, Text, Picker, Toggle, Circle, Scene3D, Group, Box, Sphere, Cylinder, Cone, Light } from "swiftjsx";

// A product-style viewer: a small sculpture on a turntable that you can orbit
// and zoom. To show a real model instead, replace the Group with
// <Model src="https://…/thing.usdz" fit={0.6} /> and add its host to the manifest's "network".
const finishes = [
  { name: "Copper", color: "#c56a3a", metallic: 1, roughness: 0.25 },
  { name: "Matte", color: "#e2e8f0", metallic: 0, roughness: 0.9 },
  { name: "Glossy", color: "#2563eb", metallic: 0, roughness: 0.1, clearcoat: 1 },
  { name: "Gold", color: "#eab308", metallic: 1, roughness: 0.15 },
] as const;
const lighting = ["studio", "sunset", "day", "night"] as const;

export default function App() {
  const [finish, setFinish] = useState(0);
  const [environment, setEnvironment] = useState<(typeof lighting)[number]>("studio");
  const [spin, setSpin] = useState(true);
  const material = finishes[finish];
  return (
    <VStack spacing={0} background="#0f172a">
      <Scene3D camera={{ position: [0, 0.5, 1.6], target: [0, 0.25, 0] }} controls="orbit" environment={environment}
        background="environment" autoRotate={spin ? 18 : 0} frame={{ maxWidth: Infinity, maxHeight: Infinity }}>
        <Group position={[0, 0, 0]}>
          <Cylinder height={0.04} radius={0.35} position={[0, 0.02, 0]} material={{ color: "#1e293b", roughness: 0.6 }} />
          <Sphere radius={0.14} position={[0, 0.48, 0]} material={material} />
          <Box size={[0.22, 0.22, 0.22]} cornerRadius={0.03} position={[0, 0.2, 0]} rotation={[0, 45, 0]} material={material} />
          <Cone height={0.12} radius={0.06} position={[0, 0.66, 0]} material={{ ...material, emissive: material.color, emissiveIntensity: 0.2 }} />
        </Group>
        <Light type="directional" position={[1, 2, 1.5]} intensity={2500} castsShadow />
      </Scene3D>
      <VStack spacing={12} padding={16} background="ultraThinMaterial">
        <HStack spacing={14}>
          {finishes.map((f, i) => (
            <Circle key={f.name} fill={f.color} frame={{ width: 34, height: 34 }}
              border={{ color: i === finish ? "white" : "clear", width: 3 }} onTapGesture={() => setFinish(i)}
              accessibilityLabel={f.name} />
          ))}
        </HStack>
        <Text font="headline" foregroundStyle="white">{material.name}</Text>
        <Picker value={environment} onChange={(v) => setEnvironment(v as (typeof lighting)[number])} pickerStyle="segmented"
          options={lighting.map((l) => ({ value: l, label: l[0].toUpperCase() + l.slice(1) }))} />
        <Toggle label="Turntable" value={spin} onChange={setSpin} />
      </VStack>
    </VStack>
  );
}
