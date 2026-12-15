// Drawing: a PencilKit canvas on a sheet of paper, with a tool shelf (pens,
// colors, width, paper) underneath. Done saves the drawing and a JPEG of it.
import { useRef, useState } from "react";
import {
  Screen, ToolbarItem, VStack, HStack, ZStack, Text, Image, Button, Slider, ScrollView, Circle, ColorPicker, Menu,
  DrawingCanvas, filterImage, useNavigation, haptic, celebrate, toast, type HostInstance, type DrawingTool, type ColorValue,
} from "swiftjsx";
import { PAPERS, TOOLS, INKS, useSketches, type Sketch } from "./store";

export function Editor({ sketch, title }: { sketch?: Sketch; title: string }) {
  const nav = useNavigation();
  const { save } = useSketches();
  const canvas = useRef<HostInstance>(null);
  const [paperId, setPaperId] = useState(sketch?.paper ?? "cream");
  const paper = PAPERS.find((p) => p.id === paperId) ?? PAPERS[0];
  const [tool, setTool] = useState<DrawingTool>({ type: "pen", color: paper.ink, width: 4 });
  const [strokes, setStrokes] = useState(0);
  const [saving, setSaving] = useState(false);
  const [custom, setCustom] = useState<string>("#0d9488");

  const pick = (type: NonNullable<DrawingTool["type"]>) => {
    const preset = TOOLS.find((t) => t.type === type);
    setTool({ ...tool, type, width: preset?.width ?? tool.width });
    haptic("selection");
  };
  const ink = (color: ColorValue) => {
    setTool({ ...tool, type: tool.type === "eraser" ? "pen" : tool.type, color });
    haptic("selection");
  };

  const done = async () => {
    if (!canvas.current || saving) return;
    if (strokes === 0 && !sketch) {
      nav.pop();
      return;
    }
    setSaving(true);
    try {
      const [drawing, png] = await Promise.all([canvas.current.getDrawing(), canvas.current.exportDrawing({ background: paper.color as string })]);
      if (!png) {
        nav.pop();
        return;
      }
      // A JPEG copy keeps storage small (the PNG is several times bigger).
      const jpeg = await filterImage(png.uri, [{ type: "adjust" }], { maxSize: 1200, format: "jpeg" });
      const now = Date.now();
      save({ id: sketch?.id ?? `sk-${now}`, title, drawing, image: jpeg.uri, paper: paper.id, createdAt: sketch?.createdAt ?? now, updatedAt: now });
      haptic("success");
      if (!sketch) celebrate("confetti", { emoji: "🎨" });
      else toast("Saved", { systemImage: "checkmark" });
      nav.pop();
    } catch (e: any) {
      toast(String(e?.message ?? e), { systemImage: "exclamationmark.triangle" });
    }
    setSaving(false);
  };

  return (
    <Screen title={title} titleDisplayMode="inline" background="systemGroupedBackground">
      <VStack spacing={12} padding={{ horizontal: 12, bottom: 8 }}>
        <ZStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} background={paper.color} cornerRadius={20}
          shadow={{ radius: 12, y: 4, color: "black/15" }}>
          <DrawingCanvas ref={canvas} tool={tool} drawing={sketch?.drawing} frame={{ maxWidth: "infinity", maxHeight: "infinity" }}
            onChange={(e) => setStrokes(e.strokes)} />
        </ZStack>

        <VStack spacing={12} padding={12} background="secondarySystemGroupedBackground" cornerRadius={22}>
          <HStack spacing={6}>
            {TOOLS.map((t) => {
              const on = tool.type === t.type;
              return (
                <Button key={t.type} onPress={() => pick(t.type)} pressedScale={0.9} accessibilityLabel={t.name}>
                  <Image systemName={t.icon} font="title3" foregroundStyle={on ? "white" : "primary"}
                    frame={{ width: 42, height: 42 }} background={on ? "orange" : "tertiarySystemFill"} cornerRadius={12}
                    offset={{ y: on ? -3 : 0 }} animation="snappy" />
                </Button>
              );
            })}
          </HStack>
          <ScrollView axis="horizontal" showsIndicators={false}>
            <HStack spacing={10} padding={{ vertical: 2, horizontal: 2 }}>
              {INKS.map((color) => {
                const on = tool.type !== "eraser" && tool.color === color;
                return (
                  <Circle key={String(color)} fill={color} stroke={on ? "orange" : "separator"} lineWidth={on ? 3 : 1}
                    frame={{ width: 30, height: 30 }} scale={on ? 1.15 : 1} animation="snappy" onTapGesture={() => ink(color)} />
                );
              })}
              <ColorPicker value={custom} onChange={(hex) => { setCustom(hex); ink(hex as ColorValue); }} />
            </HStack>
          </ScrollView>
          <HStack spacing={10}>
            <Circle fill={tool.type === "eraser" ? "secondary" : tool.color ?? "black"}
              frame={{ width: Math.max(4, Math.min(tool.width ?? 6, 28)), height: Math.max(4, Math.min(tool.width ?? 6, 28)) }} />
            <Slider value={tool.width ?? 6} min={1} max={40} step={1} onChange={(width) => setTool({ ...tool, width })} tint="orange" />
            <Menu title={paper.name} systemImage="doc.richtext">
              {PAPERS.map((p) => (
                <Button key={p.id} title={p.name} systemImage={p.id === paperId ? "checkmark" : "circle.fill"}
                  onPress={() => {
                    setPaperId(p.id);
                    if (tool.color === paper.ink) setTool({ ...tool, color: p.ink });
                  }} />
              ))}
            </Menu>
          </HStack>
        </VStack>
      </VStack>
      <ToolbarItem placement="topBarTrailing">
        <HStack spacing={14}>
          <Button title="Undo" systemImage="arrow.uturn.backward" onPress={() => void canvas.current?.undo()} />
          <Button title="Redo" systemImage="arrow.uturn.forward" onPress={() => void canvas.current?.redo()} />
        </HStack>
      </ToolbarItem>
      <ToolbarItem placement="confirmationAction">
        <Button title={saving ? "Saving…" : "Done"} disabled={saving} onPress={done} />
      </ToolbarItem>
    </Screen>
  );
}
