// Ember Crypt's pixel art: one 20-color palette, the sprites (with an
// all-white copy of each for hit flashes) and the crypt's floor plan.
import type { PixelArt, Tilemap } from "swiftjsx";

/** The palette. Cool stone and shadow, warm embers: the player's fire always pops. */
export const C = {
  k: "#0b0a12", // ink
  d: "#17122a", // deep shadow
  f: "#211936", // floor
  g: "#2a2145", // floor light
  h: "#3a2e5e", // stone
  s: "#574887", // stone light
  t: "#8577bb", // stone edge
  w: "#f6eedd", // bone
  o: "#ff8a2a", // ember
  y: "#ffd84a", // flame
  r: "#ec3c55", // blood red
  R: "#8f1d3c", // dark red
  p: "#ff70b0", // pink
  m: "#9b5de5", // violet
  q: "#55299a", // deep violet
  l: "#86e35d", // slime
  n: "#2c9156", // slime shadow
  c: "#59d3f2", // keeper cyan
  b: "#2a68b0", // keeper blue
  e: "#ffffff",
} as const;

/** A color in the palette (or with alpha). */
export type Hex = `#${string}`;

const ALL: Record<string, Hex> = Object.fromEntries([..."kdfghstwoyrRpmqlncbe"].map((k) => [k, C[k as keyof typeof C]]));

const art: Record<string, string[][]> = {
  // The keeper: a hooded lantern-bearer with glowing eyes (faces right).
  keeper: [
    ["...cc...", "..cccc..", ".ckykyc.", ".ckkkkc.", "bccccccb", ".bccccb.", ".cc..cc.", ".bb..bb."],
    ["...cc...", "..cccc..", ".ckykyc.", ".ckkkkc.", "bccccccb", ".bccccb.", "..cccc..", "..b..b.."],
  ],
  // Slimes hop at you.
  slime: [
    ["........", "...ll...", ".llllll.", "llleelll", "lllkklll", "llllllll", "nlllllln", ".nnnnnn."],
    ["........", "........", "..llll..", ".lleell.", "lllkklll", "llllllll", "nlllllln", "nnnnnnnn"],
  ],
  // Gazers float at a distance and spit orbs (the pupil is drawn on top, looking at you).
  gazer: [
    ["q......q", "qq.pp.qq", ".qppppq.", ".pwwwwp.", ".pwwwwp.", ".pwwwwp.", "..pppp..", "...pp..."],
    ["........", "q..pp..q", "qqppppqq", ".pwwwwp.", ".pwwwwp.", ".pwwwwp.", "..pppp..", "...pp..."],
  ],
  // Brutes are big and slow and burst into three mites.
  brute: [
    ["...mmmm...", ".mmmmmmmm.", "mmtmmmmmmm", "mtmmmmmmmm", "mmmeemeemm", "mmmkkmkkmm", "mmmmmmmmmm", "mmmkwkwkmm", ".mmmmmmmm.", "..qqqqqq.."],
    ["..........", "...mmmm...", ".mmmmmmmm.", "mtmmmmmmmm", "mmmeemeemm", "mmmkkmkkmm", "mmmmmmmmmm", "mmmkwkwkmm", "mmmmmmmmmm", ".qqqqqqqq."],
  ],
  mite: [
    ["..mm..", ".mmmm.", "mekmek", "mmmmmm", ".q..q."],
    ["......", ".mmmm.", "mekmek", "mmmmmm", "q.qq.q"],
  ],
  // Bats circle, wind up and dash.
  bat: [
    ["r......r", "rr.RR.rr", ".rrrrrr.", "..RyyR..", "...RR...", "........"],
    ["........", "...RR...", "rrrrrrrr", "r.RyyR.r", "...RR...", "........"],
  ],
  // Pickups.
  heart: [[".rr.rr.", "rerrrrr", "rrrrrrr", ".rrrrr.", "..rrr..", "...r..."]],
  trident: [[".c.c.c.", ".c.c.c.", ".ccccc.", "...c...", "...c...", "..bcb..", "...b..."]],
  bolt: [["....yy.", "...yy..", "..yyy..", ".yyyyy.", "...yy..", "..yy...", ".yo...."]],
  nova: [["...e...", "..eye..", "eyyoyye", ".eyoye.", "..yey..", ".ey.ye.", "e.....e"]],
  // A brazier's flame (sits on the pillars).
  flame: [
    ["...y....", "..yy.y..", "..yoyy..", ".yoooy..", ".yorroy.", "..oRRo..", "........", "........"],
    ["....y...", "..y.yy..", "..yyoy..", "..yooyy.", ".yorroy.", "..oRRo..", "........", "........"],
    ["...y....", "...yy...", "..yoyy..", ".yyooy..", ".yorroy.", "..oRRo..", "........", "........"],
  ],
  // Little heart for the HUD.
  hp: [[".r.r.", "rrrrr", "rrrrr", ".rrr.", "..r.."]],
  hpEmpty: [[".h.h.", "hdhdh", "hdddh", ".hdh.", "..h.."]],
  // The floor and walls.
  floor: [["fffffffd", "fffffffd", "fffffffd", "fffffffd", "fffffffd", "fffffffd", "fffffffd", "dddddddd"]],
  slab: [["gggggggd", "gffffffd", "gffffffd", "gffffffd", "gffffffd", "gffffffd", "gffffffd", "dddddddd"]],
  crack: [["fffffffd", "fffdfffd", "ffffdffd", "fffdfffd", "ffdfdffd", "fdffffdd", "fffffffd", "dddddddd"]],
  moss: [["fffffffd", "fffffffd", "fnfffffd", "fnnffffd", "fffffffd", "fffffnfd", "ffffnnnd", "dddddddd"]],
  bones: [["fffffffd", "fffffffd", "fffffffd", "ffhhhffd", "fhfffhfd", "fffffffd", "fffffffd", "dddddddd"]],
  brick: [["tsssktss", "hhhhkhhh", "hhhhkhhh", "kkkkkkkk", "sktsssss", "hkhhhhhh", "hkhhhhhh", "kkkkkkkk"]],
  face: [["hhhhkhhh", "dhhhkhhd", "kkkkkkkk", "ddkddddd", "dkkddkdd", "kkkkkkkk", "dddddddd", "kkkkkkkk"]],
  pillarTL: [["kkkkkkkk", "kttttttt", "ktssssss", "ktsdkkkk", "ktsdkkkk", "ktssdddd", "ksssssss", "khhhhhhh"]],
  pillarTR: [["kkkkkkkk", "ttttttsk", "sssssshk", "kkkkdshk", "kkkkdshk", "ddddsshk", "sssssshk", "hhhhhhhk"]],
  pillarBL: [["kdhhkhhh", "kdhhkhhh", "kkkkkkkk", "kdhhhhhk", "kdhhhhhk", "kkkkkkkk", "kddddddd", "kkkkkkkk"]],
  pillarBR: [["hhkhhhdk", "hhkhhhdk", "kkkkkkkk", "hhhhhhdk", "hhhhhhdk", "kkkkkkkk", "dddddddk", "kkkkkkkk"]],
};

const white: Record<string, Hex> = Object.fromEntries([..."kdfghstwoyrRpmqlncbe"].map((k) => [k, "#ffffff"]));

/** Every sprite, plus `<name>_w`: the same frames in solid white (hit flashes). */
export const SPRITES: Record<string, PixelArt> = {};
for (const [name, frames] of Object.entries(art)) {
  SPRITES[name] = { palette: ALL, frames };
  SPRITES[name + "_w"] = { palette: white, frames };
}

// The crypt: 20 × 24 tiles of 8 px (160 × 192). Walls all round (the top
// band holds the HUD), a wall face under the top wall, and four brazier pillars.
export const COLS = 20;
export const ROWS = 24;
/** Pillars as [x, y, w, h] in pixels. */
export const PILLARS: [number, number, number, number][] = [
  [32, 56, 16, 16], [112, 56, 16, 16], [32, 128, 16, 16], [112, 128, 16, 16],
];
/** Where things may walk: inside the walls. */
export const ARENA = { left: 8, top: 16, right: 152, bottom: 184 };

function floorRows(): string[] {
  const rows: string[] = [];
  let seed = 7;
  const rand = () => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff);
  for (let r = 0; r < ROWS; r++) {
    let row = "";
    for (let c = 0; c < COLS; c++) {
      if (r === 0 || r === ROWS - 1 || c === 0 || c === COLS - 1) row += "#";
      else if (r === 1) row += "=";
      else {
        const v = rand();
        row += v < 0.72 ? "." : v < 0.86 ? "s" : v < 0.93 ? "x" : v < 0.97 ? "m" : "b";
      }
    }
    rows.push(row);
  }
  for (const [x, y] of PILLARS) {
    const c = x / 8, r = y / 8;
    const put = (rr: number, cc: number, ch: string) => (rows[rr] = rows[rr].slice(0, cc) + ch + rows[rr].slice(cc + 1));
    put(r, c, "1"); put(r, c + 1, "2"); put(r + 1, c, "3"); put(r + 1, c + 1, "4");
  }
  return rows;
}

export const TILEMAPS: Record<string, Tilemap> = {
  crypt: {
    tileSize: 8,
    tiles: floorRows(),
    legend: {
      "#": "brick", "=": "face", ".": "floor", s: "slab", x: "crack", m: "moss", b: "bones",
      "1": "pillarTL", "2": "pillarTR", "3": "pillarBL", "4": "pillarBR",
    },
  },
};
