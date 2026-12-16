// Sproutling's pixel art: one fixed palette, hand-made sprites and tiles.
// Each string is a row; each character a palette color ("." is see-through).
import type { ColorValue, PixelArt } from "swiftjsx";

/** The palette, shared by every sprite and tile. */
export const PAL: Record<string, ColorValue> = {
  k: "#17111f", // ink (outlines)
  n: "#2e2547", // night
  v: "#4c3e70", // violet
  l: "#8b79b9", // lilac
  g: "#2b6a48", // forest
  G: "#4fae55", // leaf
  y: "#a9e060", // lime
  c: "#fff3d6", // cream
  w: "#ffffff",
  r: "#d8433d", // red
  o: "#f28a2e", // orange
  Y: "#ffd447", // yellow
  b: "#6e4129", // bark
  B: "#b0713d", // tan
  d: "#3e2a22", // soil
  s: "#2f6fbf", // blue
  S: "#86cdf2", // sky
  p: "#f59cbf", // pink
  m: "#5d5a7a", // stone
  M: "#8d8aa8", // light stone
};

// Pip, the hero: a seedling with two leaves. 10×13, facing right.
// 0–1 idle (breathing), 2–4 run, 5 jump, 6 fall, 7 hurt.
/** Rows written with spaces between pixels (easier to count); the spaces go. */
const grid = (rows: string[]) => rows.map((r) => r.replace(/ /g, ""));

const LEAVES = grid([
  ". k k . . . . k k .",
  "k y G k . . k G y k",
  "k G G g k k g G G k",
  ". k k g G G g k k .",
  ". . . k G g k . . .",
]);
const LEAVES_DROOP = grid([
  ". . . . . . . . . .",
  "k k k . . . . k k k",
  "y G G k k k k G G y",
  "k k k g G G g k k k",
  ". . . k G g k . . .",
]);
const LEAVES_UP = grid([
  ". . k k . . k k . .",
  ". k y G k k G y k .",
  ". k G g k k g G k .",
  ". . k g G G g k . .",
  ". . . k G g k . . .",
]);
const BODY = grid([
  ". . k k k k k k . .",
  ". k Y Y o o o o k .",
  "k Y Y o o o o o o k",
  "k Y o o o k o k o k",
  "k o o o o k o k r k",
  "k o o o p o o o p k",
  ". k o o o o o r k .",
]);
const BODY_BLINK = grid([
  ". . k k k k k k . .",
  ". k Y Y o o o o k .",
  "k Y Y o o o o o o k",
  "k Y o o o o o o o k",
  "k o o o o k o k r k",
  "k o o o p o o o p k",
  ". k o o o o o r k .",
]);
const BODY_OUCH = grid([
  ". . k k k k k k . .",
  ". k Y Y o o o o k .",
  "k Y o o k o k o o k",
  "k Y o o o k o o o k",
  "k o o o k o k o r k",
  "k o o o o k k o r k",
  ". k o o o o o r k .",
]);
const FEET = {
  idle: grid([". . k k . . k k . ."]),
  apart: grid([". k k . . . . k k ."]),
  pass: grid([". . . k k k k . . ."]),
  stride: grid([". . k k . . . k k ."]),
  tuck: grid([". . . . k k k k . ."]),
};

export const PIP = {
  palette: PAL,
  frames: [
    [...LEAVES, ...BODY, ...FEET.idle],
    [...LEAVES_DROOP, ...BODY_BLINK, ...FEET.idle],
    [...LEAVES, ...BODY, ...FEET.apart],
    [...LEAVES_DROOP, ...BODY, ...FEET.pass],
    [...LEAVES, ...BODY, ...FEET.stride],
    [...LEAVES_DROOP, ...BODY, ...FEET.tuck],
    [...LEAVES_UP, ...BODY, ...FEET.apart],
    [...LEAVES_UP, ...BODY_OUCH, ...FEET.apart],
  ],
};

// Beetlebop: a shelled walker you can stomp. 10×8, faces left. 0–1 walk, 2 squashed.
export const BEETLE = {
  palette: PAL,
  frames: [
    [
      "...kkkk...",
      "..kvlllk..",
      ".kvvvllvk.",
      "kkvvvvvvvk",
      "wkkvvvvvvk",
      "kkkkkkkkkk",
      ".k.k..k.k.",
      "k..k.k..k.",
    ],
    [
      "...kkkk...",
      "..kvlllk..",
      ".kvvvllvk.",
      "kkvvvvvvvk",
      "wkkvvvvvvk",
      "kkkkkkkkkk",
      "..k.kk.k..",
      ".k..k..k..",
    ],
    [
      "..........",
      "..........",
      "..........",
      "..........",
      "..kkkkkk..",
      ".kvllllvk.",
      "kkvvvvvvkk",
      "kkkkkkkkkk",
    ],
  ],
};

// Thistle: a spiky walker. Don't stomp it. 10×10. 0–1 walk.
export const THISTLE = {
  palette: PAL,
  frames: [
    [
      "k..k..k..k",
      ".kpkkkkpk.",
      "kkplllllpk",
      ".klwkllwkk",
      "kkllkllkk.",
      ".kllllllk.",
      "kkvllllvkk",
      ".kkvvvvkk.",
      "k.kk..kk.k",
      "..k....k..",
    ],
    [
      ".k..k..k..",
      "kkpkkkkpkk",
      ".kplllllpk",
      "kklwkllwk.",
      ".kllkllkkk",
      "kkllllllk.",
      ".kvllllvkk",
      "kkkvvvvkk.",
      "..kk..kk..",
      ".k......k.",
    ],
  ],
};

// Dusk moth: flutters in loops. Stompable. 12×9. 0–1 flap.
export const MOTH = {
  palette: PAL,
  frames: [
    [
      "kk........kk",
      "kpk..kk..kpk",
      "kppkkYYkkppk",
      "kpcpkkkkpcpk",
      ".kppkwwkppk.",
      "..kkkkkkkk..",
      ".....kk.....",
      "............",
      "............",
    ],
    [
      "............",
      "............",
      ".....kk.....",
      "..kkkYYkkk..",
      ".kppkkkkppk.",
      "kpcpkwwkpcpk",
      "kpppkkkkpppk",
      "kppk.kk.kppk",
      "kkk......kkk",
    ],
  ],
};

// A sun seed: the collectible. 7×8, four spin frames.
export const SEED = {
  palette: PAL,
  frames: [
    ["...k...", "..kYk..", ".kYwYk.", "kYwYYok", "kYYYYok", ".kYYok.", "..kok..", "...k..."],
    ["...k...", "..kYk..", "..kwYk.", ".kYYok.", ".kYYok.", "..kYok.", "..kok..", "...k..."],
    ["...k...", "...k...", "...Yk..", "...Yk..", "...ok..", "...ok..", "...k...", "...k..."],
    ["...k...", "..kYk..", ".kYwk..", ".kYYok.", ".kYYok.", ".kYok..", "..kok..", "...k..."],
  ],
};

// An extra life. 8×7, two frames (a beat).
export const HEART = {
  palette: PAL,
  frames: [
    [".kk.kk..", "kprkrrk.", "kpwrrrk.", "krrrrrk.", ".krrrk..", "..krk...", "...k...."],
    ["........", ".kk.kk..", "kpwkrrk.", "krrrrrk.", ".krrrk..", "..krk...", "...k...."],
  ],
};

// A spring: 0 resting, 1 sprung. 8×8.
export const SPRING = {
  palette: PAL,
  frames: [
    grid([
      ". . . . . . . .",
      ". . . . . . . .",
      "k k k k k k k k",
      "k r w r r r r k",
      "k k k k k k k k",
      ". k M M M M k .",
      ". k m m m m k .",
      "k k k k k k k k",
    ]),
    grid([
      "k k k k k k k k",
      "k r w r r r r k",
      "k k k k k k k k",
      ". . k M M k . .",
      ". . k m m k . .",
      ". k M M M M k .",
      ". k m m m m k .",
      "k k k k k k k k",
    ]),
  ],
};

// A checkpoint sprout: 0 bare stake, 1–2 a leaf banner waving. 8×16.
export const STAKE = {
  palette: PAL,
  frames: [
    [
      "..kk....", ".kBBk...", ".kbBk...", "..kBk...", "..kBk...", "..kBk...", "..kBk...", "..kBk...",
      "..kBk...", "..kBk...", "..kBk...", "..kBk...", "..kBk...", ".kkbkk..", ".kbBbk..", "kkkkkkk.",
    ],
    [
      "..kk....", ".kBBkkkk", ".kbBkyGk", "..kBkGGG", "..kBkGgk", "..kBkkk.", "..kBk...", "..kBk...",
      "..kBk...", "..kBk...", "..kBk...", "..kBk...", "..kBk...", ".kkbkk..", ".kbBbk..", "kkkkkkk.",
    ],
    [
      "..kk....", ".kBBkkk.", ".kbBkyGk", "..kBkGGk", "..kBkgGk", "..kBkkGk", "..kBk.k.", "..kBk...",
      "..kBk...", "..kBk...", "..kBk...", "..kBk...", "..kBk...", ".kkbkk..", ".kbBbk..", "kkkkkkk.",
    ],
  ],
};

// The goal: a great flower that blooms when Pip reaches it. 16×24. 0 bud, 1 opening, 2 bloomed.
const STEM = [
  ".......kk.......",
  "......kgGk......",
  ".kkk..kgGk..kkk.",
  "kyGGk.kgGk.kGGyk",
  "kGGGgkkgGkkgGGGk",
  ".kgggGkgGkGgggk.",
  "..kkkkkgGkkkkk..",
  "......kgGk......",
  "......kgGk......",
  ".....kkkkkk.....",
  "....kbBBBBbk....",
  "...kkkkkkkkkk...",
];
export const BLOOM = {
  palette: PAL,
  frames: [
    [
      "................", "................", "................", "................",
      "................", "......kkkk......", ".....kpppGk.....", "....kpppGGGk....",
      "....kppGGgGk....", "....kpGGgGgk....", ".....kGGggk.....", "......kkkk......",
      ...STEM,
    ],
    [
      "................", "................", "................", ".....kk..kk.....",
      "....kppkkppk....", "...kpppkkpppk...", "...kppkYYkppk...", "..kppkYYYYkppk..",
      "...kpkYYYYkpk...", "....kGkkkkGk....", ".....kGGGGk.....", "......kkkk......",
      ...STEM,
    ],
    [
      "......kkkk......", ".....kppppk.....", "..kk.kpwppk.kk..", ".kppkkppppkkppk.",
      "kppwpkkkkkkpwppk", "kpppkYYYYYYkpppk", ".kkkYYcYYYYYkkk.", "kpppkYYYYYokpppk",
      "kppppkYYYook.ppk", ".kppkkkookkkppk.", "..kkkppppppkkk..", "......kppk......",
      ...STEM,
    ],
  ],
};

// A drifting cloud (parallax). 24×9.
export const CLOUD = {
  palette: { w: "#ffffff", c: "#d7ecf7", s: "#a9d3ec" } as Record<string, ColorValue>,
  pixels: [
    ".........wwww...........",
    ".......wwwwwwww.........",
    "...wwwwwwwwwwwww.ww.....",
    "..wwwwwwwwwwwwwwwwwwww..",
    ".wwwwwwwwwwwwwwwwwwwwww.",
    "wwwwwwwwwwwwwwwwwwwwwwww",
    "cwwwwwcwwwwwwwwwcwwwwwwc",
    ".cccccscccccccccsccccc..",
    "...sss...ssssss...ss....",
  ],
};

// Tiles, 8×8. T grass top, D/E dirt, U/V/W cave stone, X crate, P plank (one-way), A spikes, decor.
export const TILES: Record<string, PixelArt> = {
  T: { palette: PAL, pixels: ["yyyyyyyy", "GyGGyGGy", "GGgGGGgG", "gGdgGgdg", "dgBdgdBd", "BdbBdbbB", "bBbbBbdb", "bbdbbBbb"] },
  D: { palette: PAL, pixels: ["bbBbbdbb", "bdbbbbBb", "Bbbdbbbb", "bbbbBbdb", "dbBbbbbb", "bbbbdbBb", "bBbbbbbd", "bbdbBbbb"] },
  E: { palette: PAL, pixels: ["bbbbbdbb", "bbMMbbBb", "bMMmmbbb", "bdmmdbdb", "bbddbbbb", "bbbbbbBb", "bBbdbbbb", "bbbbbbbd"] },
  U: { palette: PAL, pixels: ["yGyGGyGy", "GgGmgGgM", "gMmmmgMm", "mMmvmMmm", "mmvmmmvm", "Mmmmmmmm", "mvmmMmvm", "mmmvmmmm"] },
  V: { palette: PAL, pixels: ["mmvmmmmm", "mMmmmvmm", "mmmmMmmv", "vmmmmmmm", "mmmvmmMm", "mMmmmmmm", "mmmmvmmm", "vmMmmmmv"] },
  W: { palette: PAL, pixels: ["mmmmvmmm", "vmMmmmmm", "mmmmmMmv", "mmvmmmmm", "Mmmmmvmm", "mmmmmmmm", "mvmMmmmv", "mmmmmmmm"] },
  // A stone ceiling edge (exposed below).
  Q: { palette: PAL, pixels: ["mmvmmmmm", "mMmmmvmm", "mmmmMmmv", "vmmmmmmm", "mmmvmmMm", "vmmvmvmv", "kvkkvkkv", "k.k.k..k"] },
  X: { palette: PAL, pixels: ["kkkkkkkk", "kBBBBBBk", "kBbbbbBk", "kBbBBbBk", "kBbBBbBk", "kBbbbbBk", "kBBBBBBk", "kkkkkkkk"] },
  P: { palette: PAL, pixels: ["kkkkkkkk", "BBcBBBBc", "bBbbBbbB", "kkkkkkkk", ".kb..bk.", "..k..k..", "........", "........"] },
  A: { palette: PAL, pixels: grid([
    ". . . . . . . .",
    ". k . . . k . .",
    ". c k . . c k .",
    "k c M k k c M k",
    "k c M k k c M k",
    "c M M m c M M m",
    "k k k k k k k k",
    "v m v m v m v m",
  ]) },
  // Decor (no collision).
  t: { palette: PAL, pixels: ["........", "........", "........", "........", "...G....", ".G.y.G..", ".yGyGy.G", "GyGGyGyG"] },
  f: { palette: PAL, pixels: ["........", "..kk....", ".kYYk...", ".kYrk...", "..kk....", "...g.G..", "..Gg.g..", "...gG..."] },
  q: { palette: PAL, pixels: ["........", "........", "..kkkk..", ".krwrrk.", "kkrrrwrk", ".kkkkkk.", "...cck..", "..kcck.."] },
  c: { palette: PAL, pixels: ["........", "....k...", "...kSk..", "...kck..", "..kSSk..", ".kkSckk.", "kSkSSkSk", "kSSkkSck"] },
  b: { palette: PAL, pixels: ["........", "........", "...kkk..", "..kGGyk.", ".kGgGGGk", "kGgGGgGk", "kgGgGgGk", "kggggggk"] },
};

/** Every sprite, by name (the Canvas `sprites` prop). */
export const SPRITES: Record<string, PixelArt> = {
  pip: PIP,
  beetle: BEETLE,
  thistle: THISTLE,
  moth: MOTH,
  seed: SEED,
  heart: HEART,
  spring: SPRING,
  stake: STAKE,
  bloom: BLOOM,
  cloud: CLOUD,
  ...Object.fromEntries(Object.entries(TILES).map(([k, v]) => ["tile" + k, v])),
};
