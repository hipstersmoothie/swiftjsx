// A night-candy look: glossy tiles that climb a hue ramp (mint → sky → violet →
// pink → coral → gold) and start to glow from 128, on a deep indigo board.
// One dark theme in both modes, so the tiles always pop.
import type { AnimationSpec, Color, ColorValue, Fill } from "swiftjsx";

export const palette = {
  page: "#120F2A",
  board: "#FFFFFF14",
  cell: "#FFFFFF0D",
  text: "#F4F1FF",
  subtext: "#A79FD6",
  scoreBox: "#FFFFFF17",
  scoreLabel: "#B9B0F0",
  button: "#7C5CFF",
  buttonPressed: "#6A4AF0",
  buttonText: "#FFFFFF",
  gain: "#FFE27A",
} satisfies Record<string, ColorValue>;

/** Behind everything: a deep night with a violet glow at the top. */
export const PAGE_FILL: Fill = { gradient: ["#2A1E6B", "#120F2A", "#0B0920"], start: "top", end: "bottom" };

type TileStyle = { background: Color; top: Color; edge: Color; foreground: Color; glow: number };

const tile = (top: Color, background: Color, edge: Color, glow = 0, foreground: Color = "#FFFFFF"): TileStyle => ({ top, background, edge, foreground, glow });

const tiles: Record<number, TileStyle> = {
  2: tile("#E9FFF7", "#C9F5E6", "#8FD9C0", 0, "#2D5B50"),
  4: tile("#D9F3FF", "#B6E6FF", "#7FC3E8", 0, "#244C66"),
  8: tile("#7FE0D0", "#3CC6B2", "#20947F"),
  16: tile("#6FC4FF", "#3A9BFF", "#246BC7"),
  32: tile("#9C8CFF", "#7563FF", "#4E3DD1"),
  64: tile("#C78BFF", "#A35BFF", "#7433D6"),
  128: tile("#FF8FD8", "#FF5DBE", "#D1338F", 0.3),
  256: tile("#FF9AA0", "#FF6673", "#D13C4A", 0.4),
  512: tile("#FFB582", "#FF8A47", "#D6602A", 0.5),
  1024: tile("#FFD87A", "#FFC03D", "#D6941A", 0.6),
  2048: tile("#FFF2A8", "#FFD93D", "#E0A800", 0.8, "#6B4A00"),
};
const SUPER: TileStyle = tile("#5B5B7A", "#2E2E48", "#14142A", 0.6);

export const tileStyle = (value: number): TileStyle => tiles[value] ?? SUPER;

/** Font size for a tile's number: smaller as it gets more digits (55 / 45 / 35 / 30 px at 107 px in the original). */
export function tileFontSize(value: number, cell: number): number {
  const digits = String(value).length;
  const ratio = digits <= 2 ? 0.5 : digits === 3 ? 0.42 : digits === 4 ? 0.33 : digits === 5 ? 0.27 : 0.22;
  return Math.max(9, Math.round(cell * ratio));
}

/** Board geometry for a square `side` points wide with `size` × `size` cells. */
export function boardGeometry(side: number, size: number) {
  const gap = side * (size <= 4 ? 0.03 : size === 5 ? 0.026 : 0.022);
  const cell = Math.max(0, (side - gap * (size + 1)) / size);
  return {
    gap,
    cell,
    radius: Math.max(4, cell * 0.16),
    /** Top-leading corner of row/column `i`. */
    origin: (i: number) => gap + i * (cell + gap),
  };
}
export type BoardGeometry = ReturnType<typeof boardGeometry>;

// MARK: Motion (seconds). Close to the original: 100 ms slides, then the
// new tiles appear and merged tiles pop.

/** Tiles sliding to their new cells. A spring, so a swipe mid-slide retargets smoothly. */
export const SLIDE: AnimationSpec = { type: "spring", duration: 0.14, bounce: 0 };
/** When the ghosts of a merge are dropped (after the slide). Milliseconds. */
export const SETTLE_MS = 150;
/** Milliseconds between a tile's frame and its face going in (see Board.tsx). */
export const FACE_DELAY_MS = 30;
/** A spawned tile fading and growing in, after the slide (counting FACE_DELAY_MS). */
export const APPEAR: AnimationSpec = { type: "easeOut", duration: 0.2, delay: 0.07 };
/** A merged tile growing in past full size and settling back: the "pop". */
export const POP: AnimationSpec = { type: "spring", duration: 0.28, bounce: 0.5, delay: 0.05 };
/** Tiles leaving (ghosts under their merged tile, a finished game's tiles). */
export const VANISH: AnimationSpec = { type: "easeOut", duration: 0.15 };
/** Win / game over cards, after a beat. */
export const OVERLAY: AnimationSpec = { type: "easeInOut", duration: 0.35, delay: 0.25 };
