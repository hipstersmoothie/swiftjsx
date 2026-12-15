// The board: a staggered field of planets, stars in the gaps between them, a
// vortex that swallows comets, and five cups along the floor. Plain data,
// laid out in scene points (y down).
export const WIDTH = 360;
export const HEIGHT = 580;
export const COMETS_PER_GAME = 10;

const PLANETS = ["🪐", "🌑", "🌕", "🌍", "🌗", "🌎", "🌒"];
const ROWS = 6;
const TOP = 130;
const GAP_Y = 56;
const GAP_X = 56;

export type Peg = { id: string; x: number; y: number; emoji: string };
export type Spot = { id: string; x: number; y: number };

export const PEGS: Peg[] = [];
/** Open spots between planets, where stars and the vortex go. */
const SPOTS: { x: number; y: number }[] = [];
for (let row = 0; row < ROWS; row++) {
  const odd = row % 2 === 1;
  const y = TOP + row * GAP_Y;
  const count = odd ? 5 : 6;
  for (let i = 0; i < count; i++) {
    const x = (odd ? 68 : 40) + i * GAP_X;
    PEGS.push({ id: `p${row}-${i}`, x, y, emoji: PLANETS[(row * 3 + i) % PLANETS.length] });
  }
  // The gaps in this row sit where the neighbouring rows have their planets.
  if (row > 0 && row < ROWS - 1) {
    const gaps = odd ? 6 : 5;
    for (let i = 0; i < gaps; i++) SPOTS.push({ x: (odd ? 40 : 68) + i * GAP_X, y });
  }
}

/** Points per cup, left to right: the middle is easy to hit, the edges aren't. */
export const CUPS = [100, 25, 10, 25, 100];
export const CUP_W = WIDTH / CUPS.length;
export const CUP_TOP = 520;

/** A new layout: six stars and one vortex in random open spots. */
export function layout(round: number): { stars: Spot[]; vortex: Spot } {
  const shuffled = [...SPOTS].sort(() => Math.random() - 0.5);
  const stars = shuffled.slice(0, 6).map((s, i) => ({ id: `s${round}-${i}`, x: s.x, y: s.y }));
  const v = shuffled[6];
  return { stars, vortex: { id: `v${round}`, x: v.x, y: v.y } };
}
