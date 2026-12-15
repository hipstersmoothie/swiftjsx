import { useEffect, useRef, useState } from "react";
import { VStack, HStack, Text, Button, Scene2D, Sprite, Label2D, Particles2D, playSound, haptic, type ColorValue } from "swiftjsx";

type Drop = { id: number; x: number; kind: "fruit" | "bomb"; emoji: string };
const FRUIT = ["🍎", "🍊", "🍋", "🍇", "🍓", "🍑"];
const WIDTH = 360, HEIGHT = 560;

export default function App() {
  const [drops, setDrops] = useState<Drop[]>([]);
  const [score, setScore] = useState(0);
  const [lives, setLives] = useState(3);
  const nextId = useRef(1);
  const [pop, setPop] = useState<{ x: number; y: number; n: number; color: ColorValue }>({ x: 0, y: 0, n: 0, color: "yellow" });
  const playing = lives > 0;

  // A new drop every 0.8 s while playing.
  useEffect(() => {
    if (!playing) return;
    const timer = setInterval(() => {
      const bomb = Math.random() < 0.2;
      const drop: Drop = {
        id: nextId.current++, x: 30 + Math.random() * (WIDTH - 60), kind: bomb ? "bomb" : "fruit",
        emoji: bomb ? "💣" : FRUIT[Math.floor(Math.random() * FRUIT.length)],
      };
      setDrops((all) => [...all.slice(-14), drop]);
    }, 800);
    return () => clearInterval(timer);
  }, [playing]);

  const caught = (drop: Drop, at: { x: number; y: number }) => {
    setDrops((all) => all.filter((d) => d.id !== drop.id));
    setPop({ x: at.x, y: at.y, n: pop.n + 1, color: drop.kind === "bomb" ? "orange" : "yellow" });
    if (drop.kind === "bomb") {
      playSound("explosion");
      haptic("error");
      setLives((l) => l - 1);
    } else {
      playSound("coin", { pitch: 0.9 + Math.random() * 0.3 });
      setScore((s) => s + 1);
    }
  };

  const restart = () => { setDrops([]); setScore(0); setLives(3); };

  return (
    <VStack spacing={12} padding={16} background="#0b1020" ignoresSafeArea>
      <HStack>
        <Text font="title2" fontWeight="bold" foregroundStyle="white">{"⭐️ " + score}</Text>
        <Text font="title2" foregroundStyle="white" frame={{ maxWidth: "infinity", alignment: "trailing" }}>{"❤️".repeat(Math.max(lives, 0))}</Text>
      </HStack>
      <Scene2D frame={{ width: WIDTH, height: HEIGHT }} cornerRadius={20} bounds="box" gravity={[0, 4]} paused={!playing}
        background={{ gradient: ["#1e3a8a", "#0b1020"] }}>
        {drops.map((drop) => (
          <Sprite key={drop.id} name={drop.kind} emoji={drop.emoji} size={40} position={[drop.x, -30]}
            physics={{ mode: "dynamic", sensor: true }}
            onContact={(other) => { if (other.name === "basket") caught(drop, other); }} />
        ))}
        <Sprite name="basket" emoji="🧺" size={64} position={[WIDTH / 2, HEIGHT - 50]} draggable
          physics={{ mode: "kinematic", gravity: false }} />
        {pop.n > 0 && <Particles2D key={pop.n} preset="explosion" color={pop.color} position={[pop.x, pop.y]} />}
        {!playing && <Label2D text="Game over" fontSize={40} color="white" position={[WIDTH / 2, HEIGHT / 2]} zIndex={10} />}
      </Scene2D>
      {!playing && <Button title="Play again" buttonStyle="borderedProminent" onPress={restart} />}
    </VStack>
  );
}
