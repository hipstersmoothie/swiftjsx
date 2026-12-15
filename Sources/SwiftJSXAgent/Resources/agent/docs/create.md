# Drawing, photo filters and files

## Drawing (Apple Pencil or finger)

```tsx
import { useRef, useState } from "react";
import { VStack, HStack, Button, DrawingCanvas, savePhoto, type HostInstance, type DrawingTool } from "swiftjsx";

export default function App() {
  const canvas = useRef<HostInstance>(null);
  const [tool, setTool] = useState<DrawingTool>({ type: "marker", color: "#ef4444", width: 8 });
  return (
    <VStack spacing={12} padding={16}>
      <DrawingCanvas ref={canvas} tool={tool} frame={{ maxWidth: "infinity", height: 420 }} background="white" cornerRadius={16} />
      <HStack spacing={10}>
        {(["#ef4444", "#3b82f6", "#22c55e", "#111827"] as const).map((color) => (
          <Button key={color} title="●" foregroundStyle={color} onPress={() => setTool({ ...tool, type: "marker", color })} />
        ))}
        <Button title="Eraser" systemImage="eraser" onPress={() => setTool({ type: "eraser" })} />
        <Button title="Undo" systemImage="arrow.uturn.backward" onPress={() => canvas.current?.undo()} />
        <Button title="Save" systemImage="square.and.arrow.down" onPress={async () => {
          const png = await canvas.current?.exportDrawing({ background: "white" });
          if (png) await savePhoto(png.uri);   // "photos" permission
        }} />
      </HStack>
    </VStack>
  );
}
```

- The `tool` types are "pen", "pencil", "marker", "monoline", "fountainPen", "watercolor", "crayon" and "eraser", each with `color` and `width`. Or set `toolPicker` to show Apple's own palette. `ruler` shows a ruler. `fingerDrawing={false}` limits drawing to Apple Pencil.
- Ref methods: `exportDrawing({ background, crop })` returns a PNG `{ uri }`; there are also `clearDrawing()`, `undo()` and `redo()`. `getDrawing()` returns a string. Save it (records, storage) and pass it back as `drawing` to keep editing later. `onChange({ strokes })` fires after each stroke.
- Use it for sketchbooks, signatures, coloring pages (an `<Image>` behind a transparent canvas in a ZStack), handwriting games and annotating a photo.

## Photo filters

`await filterImage(uri, [{ type: "noir" }, { type: "vignette", amount: 0.7 }])` returns a new `{ uri, width, height }` (JPEG). The filters apply in order:
- Looks: mono, noir, chrome, fade, instant, process, tonal, transfer, sepia, comic, thermal, xray, invert.
- With an `amount` from 0 to 1: vignette, blur, sharpen, pixelate, crystallize, bloom, posterize, vibrance, hue, grain, edges.
- `{ type: "adjust", brightness, contrast, saturation, exposure, warmth }`.

The input can come from `pickPhoto()`, `takePhoto()`, a drawing export, or an https image in `network`. It runs in well under a second. For live previews of several looks, filter at `{ maxSize: 300 }` for thumbnails and use full size for the final. Save with `savePhoto(uri)` or share with `share({ url: uri })`.

## Files

- `await pickFile({ types: ["pdf", "csv", "json", "text", "image", "any"] })` returns `{ name, type, size, text?, pages?, uri? }` or null. Text files arrive as `text`. PDFs come with their `text` (summarize them with `ai.generate`, docs "intelligence"). Anything else is a `data:` URL in `uri`. `pickFiles({ multiple: true })` returns several. Files are up to 10 MB, and no permission is needed.
- `await exportFile({ name: "scores.csv", text })` (or `{ name, uri }` for a data: URL) saves where the person chooses and returns "saved" or "cancelled". To hand something to another app, use `share`.
