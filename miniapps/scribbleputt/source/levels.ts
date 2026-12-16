// The holes, drawn on a 360 × 540 page. Each teaches one thing, then the
// next one twists it.
import type { Level, Pt } from "./physics";

const rect = (x0: number, y0: number, x1: number, y1: number): Pt[] => [[x0, y0], [x1, y0], [x1, y1], [x0, y1]];

/** A wobbly ink blot around (cx, cy). */
function blot(cx: number, cy: number, rx: number, ry: number, seed: number): Pt[] {
  const pts: Pt[] = [];
  const n = 18;
  for (let i = 0; i < n; i++) {
    const a = (i / n) * Math.PI * 2;
    const k = 1 + 0.13 * Math.sin(a * 3 + seed) + 0.07 * Math.sin(a * 5 + seed * 2.3);
    pts.push([Math.round(cx + Math.cos(a) * rx * k), Math.round(cy + Math.sin(a) * ry * k)]);
  }
  return pts;
}

/** A rounded-ish sand patch. */
function patch(cx: number, cy: number, rx: number, ry: number, seed: number): Pt[] {
  const pts: Pt[] = [];
  const n = 16;
  for (let i = 0; i < n; i++) {
    const a = (i / n) * Math.PI * 2;
    const k = 1 + 0.06 * Math.sin(a * 2 + seed);
    pts.push([Math.round(cx + Math.cos(a) * rx * k), Math.round(cy + Math.sin(a) * ry * k)]);
  }
  return pts;
}

const base = { sand: [], water: [], bumpers: [], boosts: [], portals: [], movers: [], spinners: [], demo: [] };

export const LEVELS: Level[] = [
  {
    ...base,
    name: "Hello, Pencil",
    tip: "Drag back anywhere, then let go",
    par: 1,
    walls: [rect(110, 40, 250, 510)],
    ball: [180, 450],
    hole: [180, 110],
  },
  {
    ...base,
    name: "Round the Bend",
    tip: "Walls bounce. Use them!",
    par: 2,
    walls: [[[40, 510], [160, 510], [160, 200], [320, 200], [320, 40], [40, 40]]],
    ball: [100, 455],
    hole: [270, 120],
  },
  {
    ...base,
    name: "Ink Spill",
    tip: "Blots are wet: a splash costs a stroke",
    par: 2,
    walls: [rect(50, 40, 310, 510)],
    water: [blot(170, 280, 92, 62, 1.3)],
    ball: [180, 455],
    hole: [180, 100],
  },
  {
    ...base,
    name: "Sandbox",
    tip: "Sand is slow going. Hit it harder",
    par: 2,
    walls: [rect(50, 40, 310, 510), rect(50, 300, 200, 318)],
    sand: [patch(230, 230, 105, 48, 0.5), patch(110, 440, 50, 34, 2)],
    ball: [90, 455],
    hole: [110, 100],
  },
  {
    ...base,
    name: "Boing!",
    demo: [[3.979, 0.75]],
    tip: "Bumpers kick back",
    par: 2,
    walls: [rect(40, 40, 320, 510), rect(95, 262, 265, 284)],
    bumpers: [[80, 170, 16], [280, 170, 16], [180, 380, 14]],
    ball: [180, 460],
    hole: [180, 120],
  },
  {
    ...base,
    name: "Zoom Lane",
    tip: "Arrows give you a push",
    par: 2,
    walls: [[[40, 510], [140, 510], [140, 170], [220, 170], [220, 510], [320, 510], [320, 40], [40, 40]]],
    sand: [patch(90, 300, 42, 70, 1)],
    boosts: [[90, 105, 0], [270, 105, 90], [90, 420, -90]],
    ball: [90, 470],
    hole: [270, 460],
  },
  {
    ...base,
    name: "The Eraser",
    tip: "Erasers wait for no one. Time it",
    par: 2,
    walls: [rect(50, 40, 310, 510), rect(50, 262, 150, 280), rect(210, 262, 310, 280)],
    movers: [{ w: 70, h: 26, from: [100, 225], to: [260, 225], period: 3.2 }],
    ball: [180, 455],
    hole: [180, 105],
  },
  {
    ...base,
    name: "Pencil Mill",
    tip: "Wait for the gap",
    par: 2,
    walls: [[[110, 510], [250, 510], [250, 320], [300, 290], [300, 220], [250, 190], [250, 40], [110, 40], [110, 190], [60, 220], [60, 290], [110, 320]]],
    spinners: [{ x: 180, y: 255, len: 92, speed: 1.6 }],
    ball: [180, 460],
    hole: [180, 95],
  },
  {
    ...base,
    name: "Wormholes",
    demo: [[1.806, 0.75]],
    tip: "Swirls are linked. In one, out the other",
    par: 2,
    walls: [rect(40, 40, 320, 510), [[190, 40], [206, 40], [206, 196], [320, 196], [320, 212], [190, 212]]],
    portals: [[100, 300, 262, 160]],
    sand: [patch(110, 120, 60, 50, 3)],
    ball: [180, 460],
    hole: [262, 88],
  },
  {
    ...base,
    name: "Zig Zag",
    demo: [[5.995, 1], [5.733, 1], [0, 0.85]],
    tip: "Bank shots save strokes",
    par: 3,
    walls: [rect(40, 40, 320, 510), rect(40, 385, 250, 401), rect(110, 263, 320, 279), rect(40, 141, 250, 157)],
    ball: [80, 460],
    hole: [80, 95],
  },
  {
    ...base,
    name: "Doodle Pinball",
    demo: [[1.466, 1]],
    tip: "A little chaos never hurt",
    par: 2,
    walls: [[[60, 510], [300, 510], [300, 130], [250, 40], [110, 40], [60, 130]]],
    water: [blot(105, 330, 32, 40, 4), blot(255, 330, 32, 40, 0.2)],
    bumpers: [[180, 260, 15], [130, 190, 13], [230, 190, 13], [180, 380, 12]],
    boosts: [[180, 470, -90]],
    ball: [120, 470],
    hole: [180, 80],
  },
  {
    ...base,
    name: "Rush Hour",
    tip: "Two erasers. One gap",
    par: 3,
    walls: [rect(40, 40, 320, 510)],
    movers: [
      { w: 120, h: 22, from: [100, 350], to: [260, 350], period: 2.6 },
      { w: 120, h: 22, from: [260, 200], to: [100, 200], period: 3.4 },
    ],
    sand: [patch(180, 275, 140, 28, 1.7)],
    ball: [180, 465],
    hole: [180, 85],
  },
  {
    ...base,
    name: "Final Exam",
    tip: "Everything you learned. Good luck!",
    par: 3,
    walls: [rect(40, 40, 320, 510), rect(40, 300, 230, 316), [[180, 40], [196, 40], [196, 170], [320, 170], [320, 186], [180, 186]]],
    water: [blot(260, 380, 40, 32, 2.2)],
    spinners: [{ x: 110, y: 200, len: 55, speed: -2.0 }],
    portals: [[285, 250, 258, 110]],
    bumpers: [[90, 420, 13]],
    boosts: [[275, 450, -90]],
    ball: [90, 470],
    hole: [290, 75],
  },
];
