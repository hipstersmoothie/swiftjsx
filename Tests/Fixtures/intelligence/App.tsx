import { useEffect, useState } from "react";
import { Text, VStack, ai, recognizeText, scanBarcodes } from "swiftjsx";

declare const IMAGE: string;

export default function App() {
  const [lines, setLines] = useState<string[]>([]);
  const log = (line: string) => setLines((all) => [...all, line]);
  useEffect(() => {
    (async () => {
      const text = await recognizeText((globalThis as any).TEST_IMAGE);
      log("text " + text.map((t) => t.text).join(" / "));
      const codes = await scanBarcodes((globalThis as any).TEST_IMAGE);
      log("codes " + codes.map((c) => c.type + ":" + c.value).join(" / "));
      try {
        await recognizeText("https://elsewhere.test/a.png");
      } catch (e: any) {
        log("refused " + e.message);
      }
      const availability = await ai.availability();
      log("ai " + availability);
      try {
        let streamed = 0;
        const reply = await ai.generate("Reply with just the word: banana", { temperature: 0, onText: () => streamed++ });
        log("reply " + reply.toLowerCase() + " streamed " + (streamed > 0));
        const thing = await ai.generateObject<{ fruit: string; count: number }>(
          "A fruit and how many of it fit in a bowl",
          { type: "object", properties: { fruit: { type: "string", enum: ["apple", "pear"] }, count: { type: "integer" } } },
        );
        log("object " + typeof thing.fruit + " " + typeof thing.count + " " + ["apple", "pear"].includes(thing.fruit));
      } catch (e: any) {
        log("ai error " + e.message);
      }
      log("done");
    })();
  }, []);
  return <VStack>{lines.map((line) => <Text key={line}>{line}</Text>)}</VStack>;
}
