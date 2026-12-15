import { useRef, useState } from "react";
import { Text, VStack, Scene2D, Sprite, Shape2D, Label2D, Particles2D, Group2D, type HostInstance } from "swiftjsx";

export default function App() {
  const [hits, setHits] = useState<string[]>([]);
  const [state, setState] = useState("");
  const ball = useRef<HostInstance>(null);
  return (
    <VStack>
      <Scene2D frame={{ width: 300, height: 400 }} bounds="walls" background="#0f172a">
        <Sprite ref={ball} name="ball" emoji="🏀" size={40} position={[150, 60]} physics={{ mode: "dynamic", bounce: 0.3 }}
          onContact={(other) => {
            if (other.name && !hits.includes(other.name)) setHits([...hits, other.name]);
            if (other.name === "floor") void ball.current?.getState().then((s) => setState(s ? `y ${Math.round(s.position[1])}` : "none"));
          }} />
        <Shape2D name="floor" shape="rect" size={[260, 20]} cornerRadius={6} position={[150, 300]} color="#22c55e" physics="static" />
        <Sprite name="star" systemImage="star.fill" color="yellow" size={30} position={[150, 200]} physics={{ mode: "static", sensor: true }} />
        <Group2D position={[40, 40]}>
          <Label2D text="Score 0" fontSize={18} color="white" />
          <Shape2D shape="polygon" points={[[0, -10], [10, 10], [-10, 10]]} size={20} position={[0, 30]} color="orange" />
        </Group2D>
        <Particles2D preset="sparkles" position={[150, 200]} />
      </Scene2D>
      <Text>{"hits " + hits.join(",")}</Text>
      <Text>{"state " + state}</Text>
    </VStack>
  );
}
