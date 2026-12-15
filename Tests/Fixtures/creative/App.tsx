import { useEffect, useState } from "react";
import { Text, VStack, filterImage, DrawingCanvas } from "swiftjsx";

export default function App() {
  const [lines, setLines] = useState<string[]>([]);
  const log = (line: string) => setLines((all) => [...all, line]);
  useEffect(() => {
    (async () => {
      const image = (globalThis as any).TEST_IMAGE as string;
      const out = await filterImage(image, [{ type: "mono" }, { type: "vignette", amount: 0.8 }, { type: "adjust", contrast: 1.2, warmth: 0.3 }], { maxSize: 400 });
      log(`filtered ${out.width}x${out.height} ${out.uri.slice(0, 22)}`);
      const all = ["noir", "chrome", "fade", "sepia", "blur", "pixelate", "comic", "bloom", "posterize", "grain", "edges", "hue"] as const;
      let ok = 0;
      for (const type of all) {
        try { await filterImage(image, [{ type }], { maxSize: 200 }); ok++; } catch (e: any) { log(type + " " + e.message); }
      }
      log(`all ${ok}/${all.length}`);
      try {
        await filterImage(image, [{ type: "sparkle" } as any]);
      } catch (e: any) {
        log("unknown " + e.message);
      }
      log("done");
    })();
  }, []);
  return (
    <VStack>
      <DrawingCanvas frame={{ width: 200, height: 200 }} tool={{ type: "marker", color: "red" }} />
      {lines.map((line) => <Text key={line}>{line}</Text>)}
    </VStack>
  );
}
