import { useEffect } from "react";
import { VStack, Text, Scene3D, Box, Sphere, Plane, Text3D, Light, Particles, Cylinder, useSharedValue, useAnimatedStyle, withRepeat, withTiming } from "swiftjsx";

export default function App() {
  const spin = useSharedValue(0);
  useEffect(() => { spin.value = withRepeat(withTiming(360, { duration: 4, easing: "linear" }), -1); }, []);
  const spinning = useAnimatedStyle(() => ({ rotation: [0, spin.value, 0] } as any));
  return (
    <VStack spacing={0} background="#101018">
      <Text font="headline" foregroundStyle="white" padding={12}>3D test</Text>
      <Scene3D camera={{ position: [0, 1.4, 3.2], target: [0, 0.4, 0] }} environment="studio" frame={{ maxWidth: Infinity, maxHeight: Infinity }}>
        <Plane size={[4, 4]} material={{ color: "#8899aa", roughness: 0.8 }} physics="static" />
        <Box size={0.6} position={[-0.8, 0.3, 0]} cornerRadius={0.06} material={{ color: "orange", roughness: 0.3 }} animatedStyle={spinning} />
        <Sphere radius={0.3} position={[0.8, 1.6, 0]} material={{ color: "#44aaff", metallic: 1, roughness: 0.1 }} physics={{ mode: "dynamic", restitution: 0.8 }} />
        <Cylinder height={0.5} radius={0.2} position={[0, 0.25, -0.6]} material={{ color: "#2c2", emissive: "#2c2", emissiveIntensity: 0.3 }} />
        <Text3D text="gadg.at" size={0.25} depth={0.06} position={[0, 1.2, -0.5]} material={{ color: "white", metallic: 0.8, roughness: 0.2 }} />
        <Light type="directional" position={[2, 4, 2]} intensity={3000} castsShadow />
        <Particles preset="confetti" position={[0, 2, 0]} />
      </Scene3D>
    </VStack>
  );
}
