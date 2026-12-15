import { useEffect, useState } from "react";
import { Text, VStack, playSound, playNotes, preloadSounds, useMicrophone, music } from "swiftjsx";

export default function App() {
  const [lines, setLines] = useState<string[]>([]);
  const log = (line: string) => setLines((all) => [...all, line]);
  const mic = useMicrophone();
  useEffect(() => {
    (async () => {
      log("coin " + (await playSound("coin", { pitch: 1.2 }).finished));
      log("notes " + (await playNotes([{ note: "C5" }, { note: "E5", time: 0.05 }, { note: "kick", instrument: "drums", time: 0.1 }], { duration: 0.1 }).finished));
      const loop = playSound("rain", { loop: true, volume: 0.1 });
      setTimeout(() => loop.stop(), 100);
      log("loop " + (await loop.finished));
      const failed = await preloadSounds(["pop", "kazoo", "https://elsewhere.test/a.mp3"]);
      log("failed " + failed.map((f) => f.source + ": " + f.error).join(" | "));
      try {
        await music.play("ocean", { volume: 0.2, fade: 0.1 });
        await music.stop({ fade: 0 });
        log("music ok");
      } catch (e: any) {
        log("music " + e.message);
      }
    })();
  }, []);
  return (
    <VStack>
      {lines.map((line) => <Text key={line}>{line}</Text>)}
      {mic.error && <Text>mic: {mic.error}</Text>}
    </VStack>
  );
}
