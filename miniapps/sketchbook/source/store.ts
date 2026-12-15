// Sketches, kept on this phone (usePersistentState). Each keeps its PencilKit
// drawing (to keep editing) and a JPEG of it (thumbnails, looks, exports).
import { usePersistentState, type ColorValue, type DrawingTool } from "swiftjsx";

export type Sketch = {
  id: string;
  title: string;
  /** PencilKit's drawing, from `getDrawing()`. */
  drawing: string;
  /** A JPEG `data:` URL of it on its paper. */
  image: string;
  paper: string;
  createdAt: number;
  updatedAt: number;
};

const MAX = 30;

export function useSketches() {
  const [sketches, setSketches] = usePersistentState<Sketch[]>("sketches", []);
  return {
    sketches,
    save(sketch: Sketch) {
      setSketches((all) => [sketch, ...all.filter((s) => s.id !== sketch.id)].slice(0, MAX));
    },
    remove(id: string) {
      setSketches((all) => all.filter((s) => s.id !== id));
    },
  };
}

export const PAPERS: { id: string; name: string; color: ColorValue; ink: ColorValue }[] = [
  { id: "white", name: "White", color: "#ffffff", ink: "#111827" },
  { id: "cream", name: "Cream", color: "#fdf6e3", ink: "#3f2d20" },
  { id: "kraft", name: "Kraft", color: "#d9b98c", ink: "#3b2a1a" },
  { id: "chalk", name: "Chalk", color: "#1f2937", ink: "#f9fafb" },
];

export const TOOLS: { type: NonNullable<DrawingTool["type"]>; name: string; icon: string; width: number }[] = [
  { type: "pen", name: "Pen", icon: "pencil.tip", width: 4 },
  { type: "pencil", name: "Pencil", icon: "pencil", width: 5 },
  { type: "marker", name: "Marker", icon: "highlighter", width: 14 },
  { type: "fountainPen", name: "Fountain pen", icon: "pencil.line", width: 5 },
  { type: "watercolor", name: "Watercolor", icon: "paintbrush", width: 18 },
  { type: "crayon", name: "Crayon", icon: "scribble", width: 12 },
  { type: "eraser", name: "Eraser", icon: "eraser", width: 20 },
];

export const INKS: ColorValue[] = ["#111827", "#ef4444", "#f97316", "#facc15", "#22c55e", "#0ea5e9", "#6366f1", "#ec4899", "#ffffff"];

const PROMPTS = [
  "A cat wearing a tiny hat", "Your breakfast, from above", "A house for a snail", "The view from your window",
  "A robot watering plants", "Your shoe, very carefully", "A monster who is shy", "A cloud shaped like an animal",
  "The best sandwich ever", "A lighthouse at night", "A cactus with a secret", "Your favorite mug",
  "A whale in a bathtub", "Three things on your desk", "A tree in four seasons", "A rocket made of fruit",
];

/** A prompt for the day (the same all day), or the next one. */
export function prompt(offset = 0): string {
  const day = Math.floor(Date.now() / 86_400_000);
  return PROMPTS[(day + offset) % PROMPTS.length];
}
