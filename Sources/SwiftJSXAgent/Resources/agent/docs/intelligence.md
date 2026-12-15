# On-device AI and Vision

Apple's on-device language model is free, private and works offline: no API key and no permission. It needs an iPhone with Apple Intelligence turned on, so **always check `ai.availability()` first and show something sensible otherwise** (a hint to turn it on, or the app without the AI part).

```tsx
import { useState } from "react";
import { VStack, Text, TextField, Button, ai, useAIAvailability } from "swiftjsx";

export default function App() {
  const availability = useAIAvailability();
  const [idea, setIdea] = useState("");
  const [answer, setAnswer] = useState("");
  const [busy, setBusy] = useState(false);
  if (availability && availability !== "available") {
    return <Text padding={20}>{availability === "turnedOff" ? "Turn on Apple Intelligence in Settings to use this." : "This needs an iPhone with Apple Intelligence."}</Text>;
  }
  return (
    <VStack spacing={12} padding={20}>
      <TextField placeholder="What are you cooking?" value={idea} onChangeText={setIdea} />
      <Button title="Suggest" disabled={busy || !idea} onPress={async () => {
        setBusy(true);
        try {
          await ai.generate(`Suggest a twist on ${idea}.`, {
            instructions: "You are a playful chef. Two sentences, no lists.",
            onText: setAnswer,            // streams the answer as it's written
          });
        } catch (e: any) { setAnswer(e.message); }
        setBusy(false);
      }} />
      <Text>{answer}</Text>
    </VStack>
  );
}
```

- `ai.generate(prompt, { instructions, temperature, maxTokens, onText })` returns the answer. With `onText`, the text shows up as it's written.
- `ai.generateObject(prompt, schema)` returns JSON in exactly your shape (the model can't break it). Use it to fill UI: quiz questions, tags, a plan, a pet's mood.
  ```ts
  const quiz = await ai.generateObject<{ questions: { q: string; choices: string[]; answer: number }[] }>(
    "Three easy questions about the ocean",
    { type: "object", properties: { questions: { type: "array", maxItems: 3, items: { type: "object", properties: {
      q: { type: "string" }, choices: { type: "array", items: { type: "string" }, minItems: 3, maxItems: 3 }, answer: { type: "integer", description: "index of the right choice" } } } } } });
  ```
  Schemas support object (`properties`, `required`), array (`items`, `minItems`, `maxItems`), string (with `enum` for fixed choices), number, integer, boolean, and `description` to guide each field.
- `const chat = ai.chat({ instructions })`, then `await chat.send(text, { onText })`, remembers the conversation. Use it for a talking pet, a tutor, or a game master. `chat.close()` when done.
- It's a small model: great at short writing, rewriting, summarizing, classifying, extracting and playful replies. It's weak at facts and math, so don't use it for news or as an encyclopedia. About 4,000 words fit in one conversation.
- It can decline sensitive topics (it rejects with a message): show the message.
- Errors reject with a readable `message`. Always catch.

## Vision on images (no permission)

Pass a photo's `uri` (from `pickPhoto()`, `takePhoto()` or `capturePhoto()`) or an https image whose host is in `network`:

- `await recognizeText(uri)` returns `[{ text, confidence, box }]`, the lines in reading order (receipts, notes, signs). Pair it with `ai.generateObject` to pull out fields.
- `await scanBarcodes(uri)` returns `[{ value, type: "qr" | "ean13" | …, box }]`.
- `await classifyImage(uri)` returns `[{ label: "dog", confidence }]`, most likely first.
- `await detectFaces(uri)` returns `[{ box }]`, with no identities.
- `await removeBackground(uri)` returns `{ uri, width, height }`: the subject as a transparent PNG (stickers). Phone only; it rejects in the simulator.

`box` is `{ x, y, width, height }` from 0 to 1 of the image, with the origin at the top left. To draw a highlight over an image shown at size W×H, use `x * W`, `y * H` and so on.
