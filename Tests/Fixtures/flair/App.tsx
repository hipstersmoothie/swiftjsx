import { useEffect, useState } from "react";
import { Text, VStack, ZStack, ParticleView, Lottie, celebrate, withAnimation } from "swiftjsx";

export default function App() {
  const [error, setError] = useState("");
  const [open, setOpen] = useState(false);
  useEffect(() => {
    celebrate("confetti", { emoji: "🎉" });
    setTimeout(() => withAnimation("spring", () => setOpen(true)), 50);
  }, []);
  return (
    <VStack>
      <ZStack frame={{ width: 200, height: 200 }}>
        <Text textEffect={{ type: "wave" }}>Hello</Text>
        <ParticleView preset="snow" frame={{ width: 200, height: 200 }} />
      </ZStack>
      {open ? <Text matchedId="card">Open</Text> : <Text matchedId="card">Closed</Text>}
      <Lottie src="https://elsewhere.test/a.json" frame={{ width: 100, height: 100 }} onError={setError} />
      <Text>{"lottie " + error}</Text>
    </VStack>
  );
}
